# Reinstall AVD Agent (Full)
# Microsoft's reinstall of the agent and boot loader: downloads the installers from Microsoft's links and checks they are signed by Microsoft before changing anything, uninstalls every installed agent and boot loader version, installs the latest with the pool's registration token, which FleetCTRL supplies, and restarts the VM. Success is IsRegistered 1 with the token blank, read before the restart; AVD's status confirms the host after it. The SxS network stack and the Geneva agent are left for the agent to update. Use when the agent is damaged or several versions are installed; run it on a host pool, not on a Cloud PC or a Working Copy.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 900
#Execution Mode: serial

#Requires -RunAsAdministrator
param([string]$RegistrationToken)
# Reinstall AVD Agent (Full): Microsoft's reinstall of the Azure Virtual Desktop Agent and its boot loader
# (learn.microsoft.com/troubleshoot/azure/virtual-desktop/troubleshoot-agent, "Your issue isn't listed here"). It
# removes the agent and the boot loader only; the SxS network stack and the Geneva agent are left for the agent to update.
# FleetCTRL supplies RegistrationToken: the host pool's current registration token, or a new one valid for 4 hours.
# The installers come from Microsoft's links first and must be signed by Microsoft, so a failed download changes
# nothing. Every installed agent and boot loader version is uninstalled, the latest are installed with the token, and
# success is Microsoft's check: IsRegistered 1 with RegistrationToken blank, read before the restart; AVD's status
# confirms the host after it. The VM then restarts, as Microsoft's steps end. The token is never printed.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$agentUrl = 'https://go.microsoft.com/fwlink/?linkid=2310011'
$bootLoaderUrl = 'https://go.microsoft.com/fwlink/?linkid=2311028'
$agentName = 'Remote Desktop Services Infrastructure Agent'
$bootLoaderName = 'Remote Desktop Agent Boot Loader'
$agentKey = 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent'
$uninstallKeys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
$msiDone = @(0, 1605, 1614, 3010)

$result = [ordered]@{
    success           = $false
    is_registered     = $null
    token_blank       = $null
    removed           = @()
    failed            = @()
    restart_scheduled = $false
    note              = ''
}

function Out-Result([int]$code) {
    $result | ConvertTo-Json -Depth 3
    exit $code
}

# The agent and boot loader products installed, every version, from the Uninstall keys.
function Get-AgentProduct {
    @(Get-ItemProperty -Path $uninstallKeys -ErrorAction SilentlyContinue | Where-Object {
            ($_.DisplayName -eq $agentName -or $_.DisplayName -eq $bootLoaderName) -and
            $_.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$'
        })
}

# Runs msiexec with the arguments and answers its exit code; a launch that fails answers -1.
function Invoke-Msi([string]$arguments) {
    try {
        (Start-Process -FilePath 'msiexec.exe' -ArgumentList $arguments -Wait -PassThru).ExitCode
    } catch {
        -1
    }
}

if ([string]::IsNullOrEmpty($RegistrationToken)) {
    $result.note = 'No registration token was given, so nothing was changed. Run this script on the host pool with Run Automation, which supplies the pool''s token.'
    Out-Result 1
}

# 1. Download and check the installers before anything is removed.
$dir = Join-Path $env:TEMP 'FleetCTRL-AVDAgent'
$agentMsi = Join-Path $dir 'Microsoft.RDInfra.RDAgent.Installer.msi'
$bootLoaderMsi = Join-Path $dir 'Microsoft.RDInfra.RDAgentBootLoader.Installer.msi'
try {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $agentUrl -OutFile $agentMsi -UseBasicParsing
    Invoke-WebRequest -Uri $bootLoaderUrl -OutFile $bootLoaderMsi -UseBasicParsing
} catch {
    $result.note = 'The installers could not be downloaded from Microsoft, so nothing was changed. The host must reach go.microsoft.com and the address it sends to. ' + $_.Exception.Message
    Out-Result 1
}
foreach ($msi in @($agentMsi, $bootLoaderMsi)) {
    $sig = Get-AuthenticodeSignature -FilePath $msi
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        $result.note = 'A downloaded installer is not signed by Microsoft, so nothing was changed.'
        Out-Result 1
    }
}

# 2. Stop the boot loader, which runs the agent, and uninstall every agent and boot loader version, one by one.
# Azure's VM Agent service, RdAgent, is not the AVD agent and is left running.
Stop-Service -Name 'RDAgentBootLoader' -Force -ErrorAction SilentlyContinue
foreach ($p in @(Get-AgentProduct)) {
    $code = Invoke-Msi ('/x ' + $p.PSChildName + ' /quiet /norestart')
    $entry = $p.DisplayName + ' ' + $p.DisplayVersion
    if ($msiDone -contains $code) {
        $result.removed += $entry
    } else {
        $result.failed += ($entry + ' (uninstall exit code ' + $code + ')')
    }
}
$left = @(Get-AgentProduct)
if ($left.Count -gt 0) {
    foreach ($p in $left) { $result.failed += ($p.DisplayName + ' ' + $p.DisplayVersion + ' is still installed') }
    Start-Service -Name 'RDAgentBootLoader' -ErrorAction SilentlyContinue
    $result.note = 'Not every agent or boot loader version could be uninstalled, so the agent was not reinstalled. Restart the VM and run this script again, or rebuild the host.'
    Out-Result 1
}
Remove-Item -Path $agentKey -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\RDAgentBootLoader' -Recurse -Force -ErrorAction SilentlyContinue

# 3. Install the agent with the pool's token, then the boot loader.
$code = Invoke-Msi ('/i "' + $agentMsi + '" /quiet /norestart REGISTRATIONTOKEN=' + $RegistrationToken)
if ($msiDone -notcontains $code) {
    $result.failed += ($agentName + ' (install exit code ' + $code + ')')
    $result.note = 'The agent could not be installed, so the VM was not restarted. Rebuild the host, or check the Application event log for MsiInstaller events.'
    Out-Result 1
}
$code = Invoke-Msi ('/i "' + $bootLoaderMsi + '" /quiet /norestart')
if ($msiDone -notcontains $code) {
    $result.failed += ($bootLoaderName + ' (install exit code ' + $code + ')')
    $result.note = 'The boot loader could not be installed, so the VM was not restarted. Rebuild the host, or check the Application event log for MsiInstaller events.'
    Out-Result 1
}

# 4. Microsoft's check: IsRegistered 1 and RegistrationToken blank, read for up to three minutes before the restart.
$registered = $false
for ($i = 0; $i -lt 18 -and -not $registered; $i++) {
    Start-Sleep -Seconds 10
    $reg = Get-ItemProperty -Path $agentKey -ErrorAction SilentlyContinue
    $registered = $null -ne $reg -and $reg.IsRegistered -eq 1 -and [string]::IsNullOrEmpty($reg.RegistrationToken)
}
if ($null -ne $reg) {
    $result.is_registered = $reg.IsRegistered
    $result.token_blank = [string]::IsNullOrEmpty($reg.RegistrationToken)
}
$result.success = $registered

# 5. Restart the VM, as Microsoft's steps end.
& shutdown.exe /r /t 60 /d p:4:1 /c 'FleetCTRL is restarting this VM to finish the AVD agent reinstall.'
$result.restart_scheduled = ($LASTEXITCODE -eq 0)
if ($registered) {
    $result.note = 'The agent and boot loader were reinstalled and the agent reads registered. The VM restarts in a minute; AVD reports the host Available after the restart.'
    Out-Result 0
}
$result.note = 'The agent and boot loader were reinstalled, but the agent did not read registered (IsRegistered 1 with the token blank) within three minutes. The VM restarts in a minute; if AVD does not report the host Available after the restart, rebuild the host.'
Out-Result 1
