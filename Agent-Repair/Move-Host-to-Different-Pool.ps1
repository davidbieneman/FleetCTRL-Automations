# Move Host to Different Pool
# Moves a session host to another host pool without reimaging. FleetCTRL cannot run this move: it has no way to give the script the target pool's registration key. Run it on the VM from the Azure portal's Run command (RunPowerShellScript), with the target host pool's registration key typed as TargetRegistrationToken's default in param(). Without the key the script changes nothing.
#Category: Agent Repair
#Run On: on_demand
#Timeout: 60
#Execution Mode: serial

#Requires -RunAsAdministrator
param([string]$TargetRegistrationToken)
# Move Host to Different Pool: re-registers this session host with another host pool, without reimaging.
# It needs the TARGET pool's registration key in TargetRegistrationToken (Azure portal: the target host pool,
# Registration key). FleetCTRL cannot supply it: the script declares no parameters tag, so Run Automation asks for no
# value; FleetCTRL removes a script's param() block before it runs it, so a default typed there is dropped too; and
# FleetCTRL gives a script no token but the host's own pool's, and that only to a parameter named RegistrationToken,
# with which this script would re-register the host with the pool it is already in. So run it on the VM from the
# Azure portal's Run command (RunPowerShellScript), with the key typed as the parameter's default:
#     param([string]$TargetRegistrationToken = '<target pool registration key>')
# The parameter is not Mandatory, so a run without the key ends at once instead of waiting for input that a Run
# Command never gives; with no key nothing is changed. The key is never printed.
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($TargetRegistrationToken)) {
    @{
        success = $false
        note    = 'No target pool registration key was given, so nothing was changed. FleetCTRL cannot run this move. Run this script on the VM from the Azure portal''s Run command, with the target host pool''s registration key typed as TargetRegistrationToken''s default in param().'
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
