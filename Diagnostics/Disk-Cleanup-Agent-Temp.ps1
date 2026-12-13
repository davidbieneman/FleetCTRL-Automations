# Disk Cleanup (Agent Temp)
# Cleans temp files, CBS logs, and WU downloads. Fixes DownloadMsiException (Event ID 3277) caused by insufficient disk space for agent updates.
#Category: Diagnostics
#Run On: on_demand
#Timeout: 120
#Execution Mode: serial

#Requires -RunAsAdministrator
$ErrorActionPreference = 'SilentlyContinue'

# The folders whose files it deletes, subfolders included. It walks each one itself and never enters or deletes a
# reparse point (a junction or a symbolic link), and checks each folder again just before it lists it: any user
# signed in to this computer can make a junction in a temp folder, and a delete that followed it would remove, as
# SYSTEM, the files it points at. Folders are left in place.
$roots = @(
    $env:TEMP,
    (Join-Path $env:SystemRoot 'Temp'),
    (Join-Path $env:SystemRoot 'Logs\CBS'),
    (Join-Path $env:SystemDrive 'Windows\SoftwareDistribution\Download')
)

function Test-Reparse($item) {
    ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
}

$freed = 0
$folders = New-Object System.Collections.Stack
foreach ($r in $roots) { $folders.Push($r) }
while ($folders.Count -gt 0) {
    $folder = Get-Item -LiteralPath $folders.Pop() -Force -ErrorAction SilentlyContinue
    if ($null -eq $folder -or -not $folder.PSIsContainer -or (Test-Reparse $folder)) { continue }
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
