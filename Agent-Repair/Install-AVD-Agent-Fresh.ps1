# Install AVD Agent (Fresh)
# Installs the agent and boot loader on a VM that has neither, by Microsoft's steps: downloads the installers from Microsoft's links and checks they are signed by Microsoft before changing anything, installs the agent with the pool's registration token, which FleetCTRL supplies, then the boot loader, and restarts the VM. Success is IsRegistered 1 with the token blank, read before the restart; AVD's status confirms the host after it. A VM that already has an agent or boot loader is left as it is: run Diagnose AVD Agent to see what is installed, and Reinstall AVD Agent (Full) to replace it. Run it on a host pool, not on a Cloud PC or a Working Copy.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 600
#Execution Mode: serial

#Requires -RunAsAdministrator
param([string]$RegistrationToken)
# Install AVD Agent (Fresh): Microsoft's steps for registering a session host to a host pool from the command line
# (learn.microsoft.com/azure/virtual-desktop/add-session-hosts-host-pool, "Register session hosts to a host pool").
# FleetCTRL supplies RegistrationToken: the host pool's current registration token, or a new one valid for 4 hours.
# The VM must already be joined to Microsoft Entra ID or an Active Directory domain, and a Windows Server VM needs the
# Remote Desktop Session Host role first. A VM with any agent or boot loader version installed is left as it is.
# The installers come from Microsoft's links first and must be signed by Microsoft, so a failed download changes
# nothing. The agent is installed, checked by msiexec's exit code. The token never goes on msiexec's command line,
# which Windows records where process creation auditing is on: it is written to the agent's RDInfraAgent registry key
# with IsRegistered 0, as FleetCTRL's Re-register writes it, and then the boot loader is installed, checked by msiexec's
# exit code, which starts the agent with it. Success is Microsoft's check: IsRegistered 1 with RegistrationToken
# blank, read before the restart; AVD's status confirms the host after it. The VM then restarts, as Microsoft's steps
# end. The token is never printed.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$agentUrl = 'https://go.microsoft.com/fwlink/?linkid=2310011'
$bootLoaderUrl = 'https://go.microsoft.com/fwlink/?linkid=2311028'
$agentName = 'Remote Desktop Services Infrastructure Agent'
$bootLoaderName = 'Remote Desktop Agent Boot Loader'
$agentKey = 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent'
$uninstallKeys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
$msiDone = @(0, 3010)

$result = [ordered]@{
    success           = $false
    is_registered     = $null
    token_blank       = $null
    installed         = @()
    found             = @()
    failed            = @()
    restart_scheduled = $false
    remove_avd_entry  = $false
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

# 1. A VM that already has an agent or boot loader is left as it is.
$present = @(Get-AgentProduct)
if ($present.Count -gt 0) {
    foreach ($p in $present) { $result.found += ($p.DisplayName + ' ' + $p.DisplayVersion) }
    $result.note = 'An agent or boot loader is already installed, so nothing was changed. Run Reinstall AVD Agent (Full) to replace it.'
    Out-Result 1
}

# 2. Download and check the installers before anything is installed. They go into a new folder with a random name,
# which no user signed in to this computer can make first; a folder already there stops the run with nothing changed.
# It is made with rights for SYSTEM and Administrators alone, in one step, so no user can add a file or folder to it,
# even one who learns its name from its short name or from a log. The folder this run made is removed when the
# script ends.
$dir = Join-Path $env:TEMP ('FleetCTRL-AVDAgent-' + [guid]::NewGuid().ToString('N'))
$agentMsi = Join-Path $dir 'Microsoft.RDInfra.RDAgent.Installer.msi'
$bootLoaderMsi = Join-Path $dir 'Microsoft.RDInfra.RDAgentBootLoader.Installer.msi'
$made = $false
try {
    try {
        if (Test-Path -LiteralPath $dir) { throw "$dir already exists" }
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
            $who = New-Object System.Security.Principal.SecurityIdentifier $sid
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($who, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
        }
        [IO.Directory]::CreateDirectory($dir, $acl) | Out-Null
        $made = $true
    } catch {
        $result.note = 'The download folder could not be made, so nothing was changed. ' + $_.Exception.Message
        Out-Result 1
    }
    try {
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

    # 3. Install the agent, with no token on msiexec's command line, write the pool's token to the agent's registry key
    # with IsRegistered 0, as FleetCTRL's Re-register does, and then install the boot loader, which starts the agent.
    $code = Invoke-Msi ('/i "' + $agentMsi + '" /quiet /norestart')
    if ($msiDone -notcontains $code) {
        $result.failed += ($agentName + ' (install exit code ' + $code + ')')
        $result.note = 'The agent could not be installed, so the VM was not restarted. Check the Application event log for MsiInstaller events.'
        Out-Result 1
    }
    $result.installed += $agentName
    try {
        if (-not (Test-Path -Path $agentKey)) { New-Item -Path $agentKey -Force | Out-Null }
        Set-ItemProperty -Path $agentKey -Name 'IsRegistered' -Value 0 -ErrorAction Stop
        Set-ItemProperty -Path $agentKey -Name 'RegistrationToken' -Value $RegistrationToken -ErrorAction Stop
    } catch {
        $result.failed += 'the registration token could not be written to the RDInfraAgent registry key'
        $result.note = 'The agent was installed, but the registration token could not be written to its registry key, so the boot loader was not installed and the VM was not restarted. Run Reinstall AVD Agent (Full), or rebuild the host.'
        Out-Result 1
    }
    $code = Invoke-Msi ('/i "' + $bootLoaderMsi + '" /quiet /norestart')
    if ($msiDone -notcontains $code) {
        $result.failed += ($bootLoaderName + ' (install exit code ' + $code + ')')
        $result.note = 'The boot loader could not be installed, so the VM was not restarted. Run Reinstall AVD Agent (Full), or check the Application event log for MsiInstaller events.'
        Out-Result 1
    }
    $result.installed += $bootLoaderName

    # 4. Microsoft's check: IsRegistered 1 and RegistrationToken blank, read for up to three minutes before the restart.
    $registered = $false
    $reg = $null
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
    & shutdown.exe /r /t 60 /d p:4:1 /c 'FleetCTRL is restarting this VM to finish the AVD agent install.'
    $result.restart_scheduled = ($LASTEXITCODE -eq 0)
    if ($registered) {
        $result.note = 'The agent and boot loader were installed and the agent reads registered. The VM restarts in a minute; AVD reports the host Available after the restart.'
        Out-Result 0
    }
    # IsRegistered 0 after the reinstall: AVD refuses a new agent under a name its host pool still holds, and the
    # agent's identity on this VM is gone, so Run Automation removes the host's old entry from the host pool when this
    # answer asks for it; an Auto-Heal step leaves the entry to the ladder's Full Re-register. An agent that reads
    # IsRegistered 1 may have registered, so its entry is not touched.
    if ($null -eq $reg -or $reg.IsRegistered -ne 1) {
        $result.remove_avd_entry = $true
        $result.note = 'The agent and boot loader were installed, but the agent did not register within three minutes, which AVD does while its host pool holds the old entry of this host. Through Run Automation, FleetCTRL removes that entry, so the agent registers when the VM restarts in a minute, and the line after this answer says what FleetCTRL did; as an Auto-Heal step, the entry stays until the ladder''s Full Re-register removes it.'
        Out-Result 1
    }
    $result.note = 'The agent and boot loader were installed, but the agent did not read registered (IsRegistered 1 with the token blank) within three minutes. The VM restarts in a minute; if AVD does not report the host Available after the restart, rebuild the host.'
    Out-Result 1
} finally {
    if ($made) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
