<#
.SYNOPSIS
    msp : profils Mullvad par session (Windows).

.DESCRIPTION
    Lance un programme (par defaut : claude) dans un profil :
      vpn    = le trafic passe obligatoirement par le tunnel Mullvad
      direct = le programme et ses enfants sortent hors du tunnel (split tunneling)

    Sous Windows, Mullvad exclut les applications par CHEMIN d'executable.
    Deux sessions du meme programme partagent donc le meme chemin et ne peuvent
    pas etre separees. msp donne a chaque profil sa propre copie (lien dur si
    possible) de l'executable, dans %LOCALAPPDATA%\msp\profils\<profil>\, et
    n'exclut du tunnel que la copie du profil « direct ».

.EXAMPLE
    msp run vpn                 # claude dans le tunnel
    msp run direct              # claude hors tunnel
    msp run direct -- git push  # n'importe quelle commande
    msp check direct            # IP de sortie vue depuis le profil
    msp status
#>

$ErrorActionPreference = 'Stop'

$MspHome    = Join-Path $env:LOCALAPPDATA 'msp'
$ProfilsDir = Join-Path $MspHome 'profils'
$ConfDir    = Join-Path $env:APPDATA 'msp'
$ConfFile   = Join-Path $ConfDir 'profils.conf'
$CheckUrl   = 'https://am.i.mullvad.net/json'

# ---------------------------------------------------------------- utilitaires

function Write-Info([string]$m)   { Write-Host "[msp] $m" -ForegroundColor Cyan }
function Write-Warn2([string]$m)  { Write-Host "[msp] ATTENTION : $m" -ForegroundColor Yellow }
function Stop-Msp([string]$m)     { Write-Host "[msp] ERREUR : $m" -ForegroundColor Red; exit 1 }

function Get-MullvadExe {
    $c = Get-Command mullvad -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $p = Join-Path $env:ProgramFiles 'Mullvad VPN\resources\mullvad.exe'
    if (Test-Path $p) { return $p }
    Stop-Msp "CLI mullvad introuvable. Installez Mullvad VPN (https://mullvad.net)."
}

function Invoke-Mullvad {
    $exe = Get-MullvadExe
    $out = & $exe @args 2>&1
    return ($out | ForEach-Object { "$_" })
}

function Get-TunnelState {
    try {
        $json = (Invoke-Mullvad status --json) -join "`n"
        return (($json | ConvertFrom-Json).state).ToLower()
    } catch {
        $first = (Invoke-Mullvad status | Select-Object -First 1)
        return ("$first".Trim().Split(' ')[0]).ToLower()
    }
}

function Get-Exclusions {
    $lines = Invoke-Mullvad split-tunnel get
    $res = @(); $in = $false
    foreach ($l in $lines) {
        if ($l -match '^Excluded applications') { $in = $true; continue }
        if ($in -and $l.Trim()) { $res += $l.Trim() }
    }
    return $res
}

function Get-SplitTunnelOn {
    $l = Invoke-Mullvad split-tunnel get | Where-Object { $_ -match 'state' } | Select-Object -First 1
    return ("$l" -match ':\s*on')
}

function Test-SamePath([string]$a, [string]$b) {
    return ([IO.Path]::GetFullPath($a).TrimEnd('\') -ieq [IO.Path]::GetFullPath($b).TrimEnd('\'))
}

function Test-IsExcluded([string]$path) {
    foreach ($e in Get-Exclusions) { if (Test-SamePath $e $path) { return $true } }
    return $false
}

# ---------------------------------------------------------------- profils

function Initialize-Config {
    if (-not (Test-Path $ConfFile)) {
        New-Item -ItemType Directory -Force $ConfDir | Out-Null
        @(
            '# msp : un profil par ligne, "nom = mode"',
            '# mode vpn    : trafic force dans le tunnel Mullvad (refuse de lancer si Mullvad est coupe)',
            '# mode direct : programme et enfants exclus du tunnel',
            'vpn = vpn',
            'direct = direct'
        ) | Set-Content -Encoding UTF8 $ConfFile
    }
}

function Get-Profils {
    Initialize-Config
    $h = [ordered]@{}
    foreach ($l in Get-Content $ConfFile) {
        if ($l -match '^\s*#' -or -not $l.Trim()) { continue }
        if ($l -match '^\s*([A-Za-z0-9_.-]+)\s*=\s*(vpn|direct)\s*$') { $h[$Matches[1]] = $Matches[2] }
        else { Write-Warn2 "ligne ignoree dans ${ConfFile} : $l" }
    }
    return $h
}

function Get-Mode([string]$profil) {
    $p = Get-Profils
    if (-not $p.Contains($profil)) {
        Stop-Msp "profil inconnu : '$profil'. Profils : $(($p.Keys) -join ', ') (fichier : $ConfFile)"
    }
    return $p[$profil]
}

# ---------------------------------------------------------------- cible

# Trouve le vrai .exe derriere une commande (gere les lanceurs npm .ps1/.cmd).
# Retourne @{ Exe = chemin ; Prefix = arguments a ajouter devant }.
function Resolve-Target([string]$cmd) {
    if (Test-Path $cmd -PathType Leaf) { $src = (Resolve-Path $cmd).Path }
    else {
        $c = Get-Command $cmd -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandType -in 'Application', 'ExternalScript' } |
             Select-Object -First 1
        if (-not $c) {
            if ($cmd -ieq 'claude') {
                foreach ($p in @("$env:USERPROFILE\.local\bin\claude.exe",
                                 "$env:APPDATA\npm\node_modules\@anthropic-ai\claude-code\bin\claude.exe")) {
                    if (Test-Path $p) { return @{ Exe = $p; Prefix = @() } }
                }
            }
            Stop-Msp "commande introuvable : $cmd"
        }
        $src = $c.Source
    }

    $ext = [IO.Path]::GetExtension($src).ToLower()
    if ($ext -eq '.exe') { return @{ Exe = $src; Prefix = @() } }

    if ($ext -in '.ps1', '.cmd', '.bat') {
        $dir  = Split-Path $src -Parent
        $text = Get-Content $src -Raw
        # lanceur npm vers un binaire natif : "$basedir/.../x.exe" ou "%dp0%\...\x.exe"
        $m = [regex]::Match($text, '(?:\$basedir|%~?dp0%?)[\\/]+([^"''\s]+?\.exe)')
        if ($m.Success -and $m.Groups[1].Value -notmatch '(^|[\\/])node\.exe$') {
            $exe = Join-Path $dir ($m.Groups[1].Value -replace '/', '\')
            if (Test-Path $exe) { return @{ Exe = $exe; Prefix = @() } }
        }
        # lanceur npm vers un script JS : node.exe + chemin du script
        $j = [regex]::Match($text, '(?:\$basedir|%~?dp0%?)[\\/]+([^"''\s]+?\.(?:c|m)?js)')
        if ($j.Success) {
            $node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $node) { Stop-Msp "node.exe introuvable pour lancer $src" }
            $js = Join-Path $dir ($j.Groups[1].Value -replace '/', '\')
            return @{ Exe = $node.Source; Prefix = @($js) }
        }
    }
    Stop-Msp "impossible de trouver l'executable reel derriere $src (seuls les .exe autonomes et les lanceurs npm sont geres)"
}

# Place une copie de l'exe dans le dossier du profil. Un sous-dossier par version
# (taille + date) : une mise a jour du programme cree une nouvelle copie sans
# toucher a celle qu'utilise peut-etre une session deja ouverte.
function Sync-ProfileExe([string]$profil, [string]$src) {
    $fi    = Get-Item $src
    $stamp = '{0}-{1}' -f $fi.Length, $fi.LastWriteTimeUtc.Ticks
    $name  = [IO.Path]::GetFileNameWithoutExtension($src)
    $base  = Join-Path (Join-Path $ProfilsDir $profil) $name
    $dir   = Join-Path $base $stamp
    $dst   = Join-Path $dir $fi.Name

    if (-not (Test-Path $dst)) {
        New-Item -ItemType Directory -Force $dir | Out-Null
        try   { New-Item -ItemType HardLink -Path $dst -Target $src -ErrorAction Stop | Out-Null }
        catch { Copy-Item $src $dst }
        # anciennes versions : on retire ce qui n'est plus utilise
        Get-ChildItem $base -Directory | Where-Object { $_.Name -ne $stamp } | ForEach-Object {
            $old = Join-Path $_.FullName $fi.Name
            try {
                Remove-Item -Recurse -Force $_.FullName -ErrorAction Stop
                if (Test-IsExcluded $old) { Invoke-Mullvad split-tunnel app remove $old | Out-Null }
            } catch { }   # encore utilise par une session ouverte : on garde
        }
    }
    return $dst
}

# ---------------------------------------------------------------- garde-fous

function Get-ForeignExclusions {
    $root = [IO.Path]::GetFullPath($ProfilsDir).TrimEnd('\') + '\'
    return @(Get-Exclusions | Where-Object { -not ([IO.Path]::GetFullPath($_)).StartsWith($root, [StringComparison]::OrdinalIgnoreCase) })
}

function Assert-Vpn([switch]$Connect) {
    $state = Get-TunnelState
    if ($state -ne 'connected') {
        if ($Connect) {
            Write-Info "Mullvad est '$state', connexion..."
            Invoke-Mullvad connect --wait | Out-Null
            $state = Get-TunnelState
        }
        if ($state -ne 'connected') {
            Stop-Msp "Mullvad n'est pas connecte (etat : $state). Lancez 'mullvad connect' ou ajoutez --connecter. Rien n'est lance pour eviter une fuite hors VPN."
        }
    }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) {
        Write-Warn2 "ces programmes sont exclus du tunnel pour TOUT le poste. Lances depuis la session vpn, ils sortiront quand meme hors VPN :"
        $foreign | ForEach-Object { Write-Host "         $_" -ForegroundColor Yellow }
        Write-Host  "         -> 'msp nettoyer' pour les retirer (demande confirmation)." -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------- commandes

function Invoke-Run([string]$profil, [string[]]$rest) {
    $mode    = Get-Mode $profil
    $connect = $false
    if ($rest.Count -and $rest[0] -eq '--connecter') { $connect = $true; $rest = @($rest | Select-Object -Skip 1) }
    if ($rest.Count -and $rest[0] -eq '--') { $rest = @($rest | Select-Object -Skip 1) }
    if (-not $rest.Count) { $rest = @('claude') }

    if ($mode -eq 'vpn') { if ($connect) { Assert-Vpn -Connect } else { Assert-Vpn } }

    $t   = Resolve-Target $rest[0]
    $exe = Sync-ProfileExe $profil $t.Exe
    $arg = @($t.Prefix) + @($rest | Select-Object -Skip 1)

    if ($mode -eq 'vpn') {
        if (Test-IsExcluded $exe) { Invoke-Mullvad split-tunnel app remove $exe | Out-Null }
    } else {
        if (-not (Get-SplitTunnelOn)) { Invoke-Mullvad split-tunnel set on | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Invoke-Mullvad split-tunnel app add $exe | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Stop-Msp "Mullvad a refuse d'exclure $exe" }
    }

    $env:MSP_PROFIL = $profil
    $env:MSP_MODE   = $mode
    try { $Host.UI.RawUI.WindowTitle = "[$profil] $($rest[0])" } catch { }
    Write-Info "profil '$profil' ($mode) -> $exe"
    & $exe @arg
    exit $LASTEXITCODE
}

function Invoke-Check([string]$profil) {
    $mode = Get-Mode $profil
    # curl.exe du systeme, copie dans le profil, et lance via un cmd.exe du profil :
    # on verifie a la fois l'exclusion par chemin et l'heritage par les processus enfants.
    $cmd = Sync-ProfileExe $profil (Join-Path $env:SystemRoot 'System32\cmd.exe')
    if ($mode -eq 'direct') {
        if (-not (Get-SplitTunnelOn)) { Invoke-Mullvad split-tunnel set on | Out-Null }
        if (-not (Test-IsExcluded $cmd)) { Invoke-Mullvad split-tunnel app add $cmd | Out-Null }
    } elseif (Test-IsExcluded $cmd) { Invoke-Mullvad split-tunnel app remove $cmd | Out-Null }

    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $raw  = & $cmd /d /c "`"$curl`" -s --max-time 15 $CheckUrl"
    try { $j = ($raw -join '') | ConvertFrom-Json } catch { Stop-Msp "pas de reponse de $CheckUrl : $raw" }
    $via = if ($j.mullvad_exit_ip) { 'MULLVAD' } else { 'HORS MULLVAD' }
    Write-Host ("{0,-10} {1,-7} sortie {2,-15} {3}, {4}  => {5}" -f $profil, $mode, $j.ip, $j.city, $j.country, $via)
    $ok = ($mode -eq 'vpn' -and $j.mullvad_exit_ip) -or ($mode -eq 'direct' -and -not $j.mullvad_exit_ip)
    if (-not $ok) {
        if ($mode -eq 'direct' -and (Get-TunnelState) -ne 'connected') { Write-Info "Mullvad est coupe : tout sort en direct, test non significatif." }
        else { Write-Warn2 "le profil '$profil' ne sort PAS comme attendu." ; exit 2 }
    }
}

function Show-Status {
    Write-Host "Mullvad      : $(Get-TunnelState)"
    Write-Host "Split tunnel : $(if (Get-SplitTunnelOn) { 'actif' } else { 'inactif' })"
    Write-Host "Profils      : ($ConfFile)"
    $p = Get-Profils
    foreach ($k in $p.Keys) { Write-Host ("  {0,-12} {1}" -f $k, $p[$k]) }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) {
        Write-Host "Exclusions hors msp (valables pour tout le poste, y compris la session vpn) :" -ForegroundColor Yellow
        $foreign | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    }
}

function Invoke-Nettoyer {
    $foreign = Get-ForeignExclusions
    if (-not $foreign.Count) { Write-Info "aucune exclusion hors msp."; return }
    foreach ($e in $foreign) {
        $r = Read-Host "Retirer '$e' des exclusions Mullvad ? (o/N)"
        if ($r -match '^[oOyY]') { Invoke-Mullvad split-tunnel app remove $e | Out-Null; Write-Info "retire : $e" }
    }
}

function Invoke-Supprimer([string]$profil) {
    $dir = Join-Path $ProfilsDir $profil
    $root = [IO.Path]::GetFullPath($dir).TrimEnd('\') + '\'
    foreach ($e in Get-Exclusions) {
        if (([IO.Path]::GetFullPath($e)).StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
            Invoke-Mullvad split-tunnel app remove $e | Out-Null
        }
    }
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    Write-Info "copies et exclusions du profil '$profil' supprimees (le profil reste dans $ConfFile)."
}

function Show-Aide {
@"
msp : profils Mullvad par session

  msp run <profil> [--connecter] [-- commande args...]   lance (defaut : claude)
  msp check <profil>      IP de sortie vue depuis le profil
  msp status              etat Mullvad, profils, exclusions qui fuient
  msp list                profils definis
  msp nettoyer            retire (avec confirmation) les exclusions hors msp
  msp supprimer <profil>  retire les copies et exclusions d'un profil
  msp config              ouvre $ConfFile

Modes : vpn = force dans le tunnel (refuse si Mullvad est coupe)
        direct = programme et enfants hors du tunnel
"@ | Write-Host
}

# ---------------------------------------------------------------- entree

$verb = if ($args.Count) { "$($args[0])" } else { 'aide' }
$rest = @($args | Select-Object -Skip 1)
switch ($verb) {
    'run'       { if (-not $rest.Count) { Stop-Msp 'usage : msp run <profil> [-- commande]' }
                  Invoke-Run "$($rest[0])" @($rest | Select-Object -Skip 1 | ForEach-Object { "$_" }) }
    'check'     { if (-not $rest.Count) { foreach ($k in (Get-Profils).Keys) { Invoke-Check $k } } else { Invoke-Check "$($rest[0])" } }
    'status'    { Show-Status }
    'list'      { $p = Get-Profils; foreach ($k in $p.Keys) { Write-Host ("{0,-12} {1}" -f $k, $p[$k]) } }
    'nettoyer'  { Invoke-Nettoyer }
    'supprimer' { if (-not $rest.Count) { Stop-Msp 'usage : msp supprimer <profil>' }; Invoke-Supprimer "$($rest[0])" }
    'config'    { Initialize-Config; Start-Process notepad.exe $ConfFile }
    default     { Show-Aide }
}
