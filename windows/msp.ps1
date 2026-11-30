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
$MspVersion = '1.0.0'
$RawBase    = 'https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles'

# ---------------------------------------------------------------- utilitaires

# messages sur stderr : stdout reste propre pour la sortie des commandes lancees
function Write-Err([string]$m)    { [Console]::Error.WriteLine($m) }
function Write-Info([string]$m)   { if (-not $env:MSP_QUIET) { Write-Err "[msp] $m" } }
function Write-Warn2([string]$m)  { Write-Err "[msp] ATTENTION : $m" }
function Stop-Msp([string]$m)     { Write-Err "[msp] ERREUR : $m"; exit 1 }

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

function Assert-Connected([bool]$Connect) {
    $state = Get-TunnelState
    if ($state -ne 'connected' -and $Connect) {
        Write-Info "Mullvad est '$state', connexion..."
        Invoke-Mullvad connect --wait | Out-Null
        $state = Get-TunnelState
    }
    if ($state -ne 'connected') {
        Stop-Msp "Mullvad n'est pas connecte (etat : $state). Lancez 'mullvad connect' ou ajoutez --connecter. Rien n'est lance pour eviter une fuite hors VPN."
    }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) {
        Write-Warn2 "programmes exclus du tunnel pour TOUT le poste (ils sortent hors VPN meme depuis un profil vpn) : $($foreign -join ' ; '). 'msp nettoyer' pour les retirer."
    }
}

# Met l'exe dans l'etat voulu par le profil (exclu ou non du tunnel).
function Set-ExeMode([string]$exe, [string]$mode) {
    if ($mode -eq 'vpn') {
        if (Test-IsExcluded $exe) { Invoke-Mullvad split-tunnel app remove $exe | Out-Null }
    } else {
        if (-not (Get-SplitTunnelOn)) { Invoke-Mullvad split-tunnel set on | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Invoke-Mullvad split-tunnel app add $exe | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Stop-Msp "Mullvad a refuse d'exclure $exe" }
    }
}

# cmd.exe propre au profil : lanceur des commandes ponctuelles et du test de
# sortie (les processus enfants heritent du profil).
function Get-ProfileShell([string]$profil, [string]$mode) {
    $cmd = Sync-ProfileExe $profil (Join-Path $env:SystemRoot 'System32\cmd.exe')
    Set-ExeMode $cmd $mode
    return $cmd
}

function Get-Egress([string]$shell) {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $raw  = & $shell /d /c "`"$curl`" -s --max-time 15 $CheckUrl"
    try { return (($raw -join '') | ConvertFrom-Json) } catch { return $null }
}

# Verifie depuis l'arbre de processus courant que le profil vpn sort bien par
# Mullvad. Attrape le cas ou msp est lance depuis une session 'direct'.
function Assert-VpnEgress([string]$profil) {
    if ($env:MSP_SKIP_EGRESS) { return }
    $j = Get-Egress (Get-ProfileShell $profil 'vpn')
    if (-not $j) { Stop-Msp "impossible de verifier la sortie ($CheckUrl injoignable). Rien n'est lance." }
    if (-not $j.mullvad_exit_ip) {
        Stop-Msp "la sortie n'est PAS Mullvad ($($j.ip)). Ce terminal est probablement lance depuis une session 'direct' (ses enfants restent hors tunnel). Ouvrez un terminal normal. Rien n'est lance."
    }
}

function Split-Opts([string[]]$rest) {
    $o = @{ Connect = $false; Cmd = @() }
    $i = 0
    while ($i -lt $rest.Count) {
        if ($rest[$i] -eq '--connecter') { $o.Connect = $true; $i++; continue }
        if ($rest[$i] -eq '--') { $i++ }
        break
    }
    if ($i -lt $rest.Count) { $o.Cmd = @($rest[$i..($rest.Count - 1)]) }
    return $o
}

function Set-ProfileEnv([string]$profil, [string]$mode) {
    $env:MSP_PROFIL = $profil
    $env:MSP_MODE   = $mode
}

# ---------------------------------------------------------------- commandes

# run : programme de longue duree (claude par defaut) avec sa propre copie d'exe.
function Invoke-Run([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $o    = Split-Opts $rest
    $cmd  = if ($o.Cmd.Count) { $o.Cmd } else { @('claude') }

    if ($mode -eq 'vpn') { Assert-Connected $o.Connect; Assert-VpnEgress $profil }

    $t   = Resolve-Target $cmd[0]
    $exe = Sync-ProfileExe $profil $t.Exe
    $arg = @($t.Prefix) + @($cmd | Select-Object -Skip 1)
    Set-ExeMode $exe $mode

    Set-ProfileEnv $profil $mode
    try { $Host.UI.RawUI.WindowTitle = "[$profil] $($cmd[0])" } catch { }
    Write-Info "profil '$profil' ($mode) -> $exe"
    & $exe @arg
    exit $LASTEXITCODE
}

function ConvertTo-CmdArg([string]$a) {
    if ($a -eq '') { return '""' }
    if ($a -notmatch '[\s"&|<>^()%!,;=]') { return $a }
    return '"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

# exec : commande ponctuelle (git, curl, python, npm...) lancee par le cmd.exe du
# profil. Marche pour tout programme, y compris ceux qui ne sont pas des .exe
# autonomes. Stdin/stdout/stderr et code de sortie transmis tels quels.
function Invoke-Exec([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $o    = Split-Opts $rest
    if (-not $o.Cmd.Count) { Stop-Msp 'usage : msp exec <profil> [--connecter] -- commande args' }

    if ($mode -eq 'vpn') { Assert-Connected $o.Connect; Assert-VpnEgress $profil }
    $shell = Get-ProfileShell $profil $mode

    Set-ProfileEnv $profil $mode
    $line = ($o.Cmd | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' '
    Write-Info "profil '$profil' ($mode) -> $line"
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName        = $shell
    $psi.Arguments       = '/d /s /c "' + $line + '"'
    $psi.UseShellExecute = $false
    $p = [Diagnostics.Process]::Start($psi)
    $p.WaitForExit()
    exit $p.ExitCode
}

function Invoke-Check([string]$profil) {
    $mode = Get-Mode $profil
    $j = Get-Egress (Get-ProfileShell $profil $mode)
    if (-not $j) { Stop-Msp "pas de reponse de $CheckUrl" }
    $via = if ($j.mullvad_exit_ip) { 'MULLVAD' } else { 'HORS MULLVAD' }
    [Console]::Out.WriteLine(("{0,-10} {1,-7} sortie {2,-15} {3}, {4}  => {5}" -f $profil, $mode, $j.ip, $j.city, $j.country, $via))
    $ok = ($mode -eq 'vpn' -and $j.mullvad_exit_ip) -or ($mode -eq 'direct' -and -not $j.mullvad_exit_ip)
    if ($mode -eq 'direct' -and (Get-TunnelState) -ne 'connected') { Write-Info "Mullvad est coupe : tout sort en direct, test non significatif." }
    if (-not $ok) { Write-Warn2 "le profil '$profil' ne sort PAS comme attendu." }
    return [bool]$ok
}

function Show-Status {
    "Mullvad      : $(Get-TunnelState)"
    "Split tunnel : $(if (Get-SplitTunnelOn) { 'actif' } else { 'inactif' })"
    "Session      : $(if ($env:MSP_PROFIL) { "$env:MSP_PROFIL ($env:MSP_MODE)" } else { 'lancee hors msp' })"
    "Profils      : ($ConfFile)"
    $p = Get-Profils
    foreach ($k in $p.Keys) { "  {0,-12} {1}" -f $k, $p[$k] }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) {
        "Exclusions hors msp (valables pour tout le poste, y compris les profils vpn) :"
        $foreign | ForEach-Object { "  $_" }
    }
}

function Invoke-Nettoyer([string[]]$rest) {
    $foreign = Get-ForeignExclusions
    if (-not $foreign.Count) { Write-Info "aucune exclusion hors msp."; return }
    $all = $rest -contains '--oui'
    foreach ($e in $foreign) {
        $r = if ($all) { 'o' } else { Read-Host "Retirer '$e' des exclusions Mullvad ? (o/N)" }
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

function Invoke-Maj {
    $ref = if ($env:MSP_REF) { $env:MSP_REF } else { 'main' }
    Write-Info "mise a jour depuis $RawBase/$ref ..."
    $tmp = Join-Path $env:TEMP 'msp-install.ps1'
    Invoke-WebRequest -UseBasicParsing "$RawBase/$ref/install.ps1" -OutFile $tmp
    & powershell -NoProfile -ExecutionPolicy Bypass -File $tmp
    Remove-Item $tmp -ErrorAction SilentlyContinue
}

function Invoke-Desinstaller {
    # exclusions Mullvad posees par msp, copies d'exe, lanceurs, PATH, skill, config
    $root = [IO.Path]::GetFullPath($ProfilsDir).TrimEnd('\') + '\'
    try {
        foreach ($e in Get-Exclusions) {
            if (([IO.Path]::GetFullPath($e)).StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
                Invoke-Mullvad split-tunnel app remove $e | Out-Null
            }
        }
    } catch { Write-Warn2 "exclusions Mullvad non retirees : $_" }
    $bin  = Join-Path $MspHome 'bin'
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($path) {
        $new = (($path -split ';') | Where-Object { $_ -and ($_.TrimEnd('\') -ine $bin) }) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $new, 'User')
    }
    $skill = Join-Path $env:USERPROFILE '.claude\skills\msp'
    foreach ($d in @($ProfilsDir, $ConfDir, $skill)) { if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue } }
    # le dossier bin contient ce script : suppression differee
    Start-Process -WindowStyle Hidden cmd.exe -ArgumentList "/d /c timeout /t 2 >nul & rmdir /s /q `"$MspHome`""
    Write-Info "msp desinstalle (exclusions, copies, PATH, skill et profils retires). Mullvad lui-meme n'est pas touche."
}

function Show-Aide {
@"
msp : profils Mullvad par session

  msp run  <profil> [--connecter] [-- programme args]   session longue (defaut : claude)
  msp exec <profil> [--connecter] -- commande args      commande ponctuelle (git, curl...)
  msp check [profil]      IP de sortie vue depuis le profil (tous si vide)
  msp status              etat Mullvad, profil de la session courante, fuites
  msp list                profils definis
  msp nettoyer [--oui]    retire les exclusions Mullvad hors msp (confirmation sauf --oui)
  msp supprimer <profil>  retire les copies et exclusions d'un profil
  msp config              ouvre $ConfFile
  msp maj                 met a jour msp depuis GitHub
  msp desinstaller        retire msp et tout ce qu'il a pose
  msp version

Modes : vpn    = force dans le tunnel (refuse si Mullvad coupe ou si la sortie n'est pas Mullvad)
        direct = programme et enfants hors du tunnel
Variables posees dans la session : MSP_PROFIL, MSP_MODE.  MSP_QUIET=1 coupe les messages [msp].
"@
}

# ---------------------------------------------------------------- entree

$verb = if ($args.Count) { "$($args[0])" } else { 'aide' }
$rest = @($args | Select-Object -Skip 1 | ForEach-Object { "$_" })
switch ($verb) {
    'run'       { if (-not $rest.Count) { Stop-Msp 'usage : msp run <profil> [-- programme]' }
                  Invoke-Run $rest[0] @($rest | Select-Object -Skip 1) }
    'exec'      { if (-not $rest.Count) { Stop-Msp 'usage : msp exec <profil> -- commande' }
                  Invoke-Exec $rest[0] @($rest | Select-Object -Skip 1) }
    'check'     { $ok = $true
                  $list = if ($rest.Count) { @($rest[0]) } else { @((Get-Profils).Keys) }
                  foreach ($k in $list) { if (-not (Invoke-Check $k)) { $ok = $false } }
                  if (-not $ok) { exit 2 } }
    'status'    { Show-Status }
    'list'      { $p = Get-Profils; foreach ($k in $p.Keys) { "{0,-12} {1}" -f $k, $p[$k] } }
    'nettoyer'  { Invoke-Nettoyer $rest }
    'supprimer' { if (-not $rest.Count) { Stop-Msp 'usage : msp supprimer <profil>' }; Invoke-Supprimer $rest[0] }
    'config'    { Initialize-Config; Start-Process notepad.exe $ConfFile }
    'maj'       { Invoke-Maj }
    'desinstaller' { Invoke-Desinstaller }
    'version'   { "msp $MspVersion" }
    default     { Show-Aide }
}
