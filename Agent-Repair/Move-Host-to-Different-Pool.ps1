# Move Host to Different Pool
# Moves a session host between pools without reimaging, given the target pool's registration token, which the admin supplies in TargetRegistrationToken. FleetCTRL never fills TargetRegistrationToken: it supplies only the host's own pool's token, and only to a parameter named RegistrationToken. With no token the script changes nothing.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 60
#Execution Mode: serial

#Requires -RunAsAdministrator
param([string]$TargetRegistrationToken)
# Move Host to Different Pool: re-registers this session host with another host pool, without reimaging.
# The admin supplies TargetRegistrationToken: the TARGET pool's registration token, from the target host pool's
# Registration key in the Azure portal. FleetCTRL never fills it. FleetCTRL supplies a registration token only to a
# parameter named exactly RegistrationToken, and that token is the host's own pool's, with which this script would
# re-register the host with the pool it is already in. The parameter is not Mandatory, so a run without it ends at
# once instead of waiting for input that a Run Command never gives; with no token nothing is changed. The token is
# never printed.
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($TargetRegistrationToken)) {
    @{
        success = $false
        note    = 'No target pool registration token was given, so nothing was changed. Supply the target host pool''s registration token in TargetRegistrationToken; FleetCTRL does not supply it.'
    } | ConvertTo-Json
    exit 1
}

Stop-Service -Name 'RDAgentBootLoader' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'RdAgent' -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 3

$path = 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent'
Set-ItemProperty -Path $path -Name 'RegistrationToken' -Value $TargetRegistrationToken -Force
Set-ItemProperty -Path $path -Name 'IsRegistered'      -Value 0                        -Force

Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\RDAgentBootLoader' -Recurse -Force -ErrorAction SilentlyContinue

Start-Service -Name 'RdAgent' -ErrorAction Stop
Start-Sleep -Seconds 3
Start-Service -Name 'RDAgentBootLoader' -ErrorAction Stop
Start-Sleep -Seconds 10

$reg = Get-ItemProperty -Path $path
@{
    success       = ($reg.IsRegistered -eq 1 -and [string]::IsNullOrEmpty($reg.RegistrationToken))
    is_registered = $reg.IsRegistered
    token_cleared = [string]::IsNullOrEmpty($reg.RegistrationToken)
} | ConvertTo-Json
