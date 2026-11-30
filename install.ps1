# Installe ou met a jour msp pour l'utilisateur courant (Windows, sans droits administrateur).
#
#   En une ligne :  irm https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.ps1 | iex
#   Depuis le depot : powershell -ExecutionPolicy Bypass -File install.ps1
#
# Variable optionnelle : MSP_REF (branche ou tag a installer, defaut : main).

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$ref  = if ($env:MSP_REF) { $env:MSP_REF } else { 'main' }
$raw  = "https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/$ref"
$bin  = Join-Path $env:LOCALAPPDATA 'msp\bin'
$here = if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'windows\msp.ps1'))) { $PSScriptRoot } else { $null }

function Get-SourceFile([string]$rel, [string]$dst) {
    if ($here) { Copy-Item (Join-Path $here ($rel -replace '/', '\')) $dst -Force }
    else       { Invoke-WebRequest -UseBasicParsing "$raw/$rel" -OutFile $dst }
}

New-Item -ItemType Directory -Force $bin | Out-Null
Get-SourceFile 'windows/msp.ps1' (Join-Path $bin 'msp.ps1')
Get-SourceFile 'windows/msp.sh'  (Join-Path $bin 'msp')
# le lanceur Git Bash doit etre en fins de ligne LF
$p = Join-Path $bin 'msp'
[IO.File]::WriteAllText($p, ([IO.File]::ReadAllText($p) -replace "`r`n", "`n"))
# PowerShell et cmd
Set-Content -Encoding ASCII (Join-Path $bin 'msp.cmd') '@powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0msp.ps1" %*'

$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (-not $path) { $path = '' }
if (($path -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($path.TrimEnd(';') + ';' + $bin).TrimStart(';'), 'User')
    Write-Host "[msp] $bin ajoute au PATH utilisateur : rouvrez le terminal."
}
if (($env:Path -split ';') -notcontains $bin) { $env:Path = "$env:Path;$bin" }

# Skill Claude Code (si Claude Code est present)
$claude = Join-Path $env:USERPROFILE '.claude'
if (Test-Path $claude) {
    $skill = Join-Path $claude 'skills\msp'
    New-Item -ItemType Directory -Force $skill | Out-Null
    Get-SourceFile 'claude/skills/msp/SKILL.md' (Join-Path $skill 'SKILL.md')
    Write-Host "[msp] skill Claude Code installe : $skill"
}

$mv = Get-Command mullvad -ErrorAction SilentlyContinue
if (-not $mv -and -not (Test-Path (Join-Path $env:ProgramFiles 'Mullvad VPN\resources\mullvad.exe'))) {
    Write-Host "[msp] ATTENTION : Mullvad VPN n'est pas installe (https://mullvad.net/download)." -ForegroundColor Yellow
}
Write-Host "[msp] installe ($ref). Essayez : msp status    Desinstaller : msp desinstaller"
