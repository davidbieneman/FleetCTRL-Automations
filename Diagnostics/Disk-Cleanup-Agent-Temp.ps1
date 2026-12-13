# Disk Cleanup (Agent Temp)
# Cleans temp files, CBS logs, and WU downloads. Fixes DownloadMsiException (Event ID 3277) caused by insufficient disk space for agent updates.
#Category: Diagnostics
#Run On: on_demand
#Timeout: 120
#Execution Mode: serial

#Requires -RunAsAdministrator
$ErrorActionPreference = 'SilentlyContinue'

# The folders whose files it deletes, subfolders included. It walks each one itself, never enters or deletes a
# reparse point (a junction or a symbolic link), and enters only a folder that SYSTEM, Administrators or
# TrustedInstaller own, checking each again just before it lists it. Any user signed in to this computer can make a
# folder in a temp folder and owns it, so they can rename it and put a junction at its name while the walk is inside
# it, and a delete by path would then remove, as SYSTEM, the files the junction points at; a folder another account
# owns is skipped with everything in it. A folder SYSTEM owns there cannot be renamed by a user, so its path cannot
# change under the walk. Folders are left in place.
$roots = @(
    $env:TEMP,
    (Join-Path $env:SystemRoot 'Temp'),
    (Join-Path $env:SystemRoot 'Logs\CBS'),
    (Join-Path $env:SystemDrive 'Windows\SoftwareDistribution\Download')
)

function Test-Reparse($item) {
    ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
}

# SYSTEM, Administrators or TrustedInstaller own the folder, read as a SID from its security descriptor's SDDL form
# so the Windows language does not matter. A folder whose owner cannot be read is not entered.
function Test-SystemOwned([string]$Path) {
    try { $sddl = (Get-Acl -LiteralPath $Path -ErrorAction Stop).Sddl } catch { return $false }
    $sddl -match '^O:(SY|BA|S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(G:|D:|S:|$)'
}

$freed = 0
$folders = New-Object System.Collections.Stack
foreach ($r in $roots) { $folders.Push($r) }
while ($folders.Count -gt 0) {
    $folder = Get-Item -LiteralPath $folders.Pop() -Force -ErrorAction SilentlyContinue
    if ($null -eq $folder -or -not $folder.PSIsContainer -or (Test-Reparse $folder) -or -not (Test-SystemOwned $folder.FullName)) { continue }
    foreach ($item in @(Get-ChildItem -LiteralPath $folder.FullName -Force -ErrorAction SilentlyContinue)) {
        if (Test-Reparse $item) { continue }
        if ($item.PSIsContainer) {
            $folders.Push($item.FullName)
            continue
        }
        $size = $item.Length
        Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $item.FullName)) { $freed += $size }
    }
}
@{ success = $true; freed_bytes = $freed; freed_mb = [math]::Round($freed/1MB, 1) } | ConvertTo-Json
