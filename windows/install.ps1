# Installe msp pour l'utilisateur courant (sans droits administrateur).
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$bin  = Join-Path $env:LOCALAPPDATA 'msp\bin'
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'msp.ps1') (Join-Path $bin 'msp.ps1') -Force
# PowerShell / cmd
Set-Content -Encoding ASCII (Join-Path $bin 'msp.cmd') '@powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0msp.ps1" %*'
# Git Bash (shell Bash de Claude Code) : fichier sans extension, fins de ligne LF
$sh = (Get-Content -Raw (Join-Path $PSScriptRoot 'msp.sh')) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $bin 'msp'), $sh)

$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($path -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($path.TrimEnd(';') + ';' + $bin), 'User')
    Write-Host "[msp] $bin ajoute au PATH utilisateur (rouvrez le terminal)."
}

# Skill Claude Code
$skill = Join-Path $env:USERPROFILE '.claude\skills\msp'
New-Item -ItemType Directory -Force $skill | Out-Null
Copy-Item (Join-Path $repo 'claude\skills\msp\SKILL.md') $skill -Force
Write-Host "[msp] skill Claude Code installe dans $skill"
Write-Host "[msp] installe. Essayez : msp status"
