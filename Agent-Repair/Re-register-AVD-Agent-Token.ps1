# Re-register AVD Agent (Token)
# Resets IsRegistered to 0, writes the pool's registration token, deletes the BootLoader key and restarts the boot loader. Fixes a host stuck transitioning, or one whose token expired, by re-registering it with its own pool: FleetCTRL supplies that pool's registration token in RegistrationToken. It does not move a host to another pool; use Move Host to Different Pool for that.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 60
#Execution Mode: serial

#Requires -RunAsAdministrator
param([Parameter(Mandatory)][string]$RegistrationToken)
$ErrorActionPreference = 'Stop'

$path = 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent'
Set-ItemProperty -Path $path -Name 'RegistrationToken' -Value $RegistrationToken -Force
Set-ItemProperty -Path $path -Name 'IsRegistered'      -Value 0                  -Force

Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\RDAgentBootLoader' -Recurse -Force -ErrorAction SilentlyContinue

Restart-Service -Name 'RDAgentBootLoader' -Force
Start-Sleep -Seconds 10

$reg = Get-ItemProperty -Path $path
@{
    success       = ($reg.IsRegistered -eq 1 -and [string]::IsNullOrEmpty($reg.RegistrationToken))
    is_registered = $reg.IsRegistered
    token_cleared = [string]::IsNullOrEmpty($reg.RegistrationToken)
} | ConvertTo-Json