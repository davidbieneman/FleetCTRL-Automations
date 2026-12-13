# Wipe Agent State and Re-register
# Deletes both agent registry keys (RDInfraAgent and RDAgentBootLoader), writes the pool's registration token, which FleetCTRL supplies, and restarts the agent. Use when Re-register AVD Agent (Token) fails because a key is damaged. Success is IsRegistered 1 with the token blank, read for up to three minutes. With no token it changes nothing.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 300
#Execution Mode: serial

#Requires -RunAsAdministrator
param([string]$RegistrationToken)
# Wipe Agent State and Re-register: deletes the agent's registry keys and registers the host again with the pool's
# token, which FleetCTRL supplies in RegistrationToken. The parameter is not Mandatory, so a run without the token
# ends at once instead of waiting for input that a Run Command never gives; with no token nothing is changed, since
# the keys must not be deleted with nothing to register with. Success is Microsoft's check: IsRegistered 1 with
# RegistrationToken blank, read for up to three minutes; otherwise the script exits 1. The token is never printed.
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($RegistrationToken)) {
    @{
        success = $false
        note    = 'No registration token was given, so nothing was changed. Run this script on the host pool with Run Automation, which supplies the pool''s token.'
    } | ConvertTo-Json
    exit 1
}

Stop-Service -Name 'RDAgentBootLoader' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'RdAgent' -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 3

Remove-Item 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent'      -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'HKLM:\SOFTWARE\Microsoft\RDAgentBootLoader' -Recurse -Force -ErrorAction SilentlyContinue

New-Item -Path 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name 'RegistrationToken' -Value $RegistrationToken -Force
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name 'IsRegistered'      -Value 0                  -Force

Start-Service -Name 'RdAgent'
Start-Sleep -Seconds 3
Start-Service -Name 'RDAgentBootLoader'

# Microsoft's check: IsRegistered 1 and RegistrationToken blank, read for up to three minutes.
$registered = $false
$reg = $null
for ($i = 0; $i -lt 18 -and -not $registered; $i++) {
    Start-Sleep -Seconds 10
    $reg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -ErrorAction SilentlyContinue
    $registered = $null -ne $reg -and $reg.IsRegistered -eq 1 -and [string]::IsNullOrEmpty($reg.RegistrationToken)
}
@{
    success       = $registered
    is_registered = if ($null -ne $reg) { $reg.IsRegistered } else { $null }
    token_cleared = if ($null -ne $reg) { [string]::IsNullOrEmpty($reg.RegistrationToken) } else { $null }
} | ConvertTo-Json
if (-not $registered) { exit 1 }
