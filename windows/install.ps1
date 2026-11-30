# Installe msp pour l'utilisateur courant (sans droits administrateur).
$ErrorActionPreference = 'Stop'
$bin = Join-Path $env:LOCALAPPDATA 'msp\bin'
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'msp.ps1') (Join-Path $bin 'msp.ps1') -Force
Set-Content -Encoding ASCII (Join-Path $bin 'msp.cmd') '@powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0msp.ps1" %*'

$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($path -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($path.TrimEnd(';') + ';' + $bin), 'User')
    Write-Host "[msp] $bin ajoute au PATH utilisateur (rouvrez le terminal)."
}
Write-Host "[msp] installe. Essayez : msp status"
