<#
    msp : profils Mullvad par session (Windows).

    Modes :
      direct : hors Mullvad
      vpn    : via l'appli Mullvad connectee (refus si coupee)
      proxy  : tunnel WireGuard Mullvad propre a msp (wireproxy, SOCKS5/HTTP local).
               L'appli peut rester coupee : Windows sort en direct, seuls les
               programmes lances dans ce profil passent par Mullvad.
               Navigateur : sur. Terminal : seuls les outils qui respectent le proxy.
      tunnel : tunnel strict dans WSL (namespace reseau isole). Tout passe par
               Mullvad ou rien ne sort. Le reste de WSL et Docker ne sont pas touches.
#>

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$MspVersion = '2.1.0'
$MspHome    = Join-Path $env:LOCALAPPDATA 'msp'
$BinDir     = Join-Path $MspHome 'bin'
$ProfilsDir = Join-Path $MspHome 'profils'
$ProxyDir   = Join-Path $MspHome 'proxy'
$NavDir     = Join-Path $MspHome 'navigateurs'
$ConfDir    = Join-Path $env:APPDATA 'msp'
$ConfFile   = Join-Path $ConfDir 'profils.conf'
$RegFile    = Join-Path $ConfDir 'reglages.conf'
$CheckUrl   = 'https://am.i.mullvad.net/json'
# Tailscale reste joignable en direct depuis les profils proxy
$NoProxy    = 'localhost,127.0.0.1,::1,.ts.net,100.64.0.0/10,fd7a:115c:a1e0::/48'
$Api        = 'https://api.mullvad.net'
$RawBase    = 'https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles'

$WireproxyVersion = 'v1.1.3'
$WireproxyAssets  = @{
    'amd64' = @{ File = 'wireproxy_windows_amd64.tar.gz'; Sha = 'bce041ea9fe0f8a3351301dcbe29cdf6a523bb25cf9c62f17ebb5699a8051d0f' }
    '386'   = @{ File = 'wireproxy_windows_386.tar.gz';   Sha = '512bd0b724ef50125f00b6d7e978009caa359066ab7f777ae473f734278f326e' }
}

# ---------------------------------------------------------------- messages (stderr)

function Write-Err([string]$m)   { [Console]::Error.WriteLine($m) }
function Write-Info([string]$m)  { if (-not $env:MSP_QUIET) { Write-Err "[msp] $m" } }
function Write-Warn2([string]$m) { Write-Err "[msp] ATTENTION : $m" }
function Stop-Msp([string]$m)    { Write-Err "[msp] ERREUR : $m"; exit 1 }

# ---------------------------------------------------------------- appli Mullvad

function Get-MullvadExe {
    $c = Get-Command mullvad -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $p = Join-Path $env:ProgramFiles 'Mullvad VPN\resources\mullvad.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Invoke-Mullvad {
    $exe = Get-MullvadExe
    if (-not $exe) { Stop-Msp "appli Mullvad absente (https://mullvad.net/download)." }
    $out = & $exe @args 2>&1
    return ($out | ForEach-Object { "$_" })
}

function Get-AppState {
    if (-not (Get-MullvadExe)) { return 'absente' }
    try { return (((Invoke-Mullvad status --json) -join "`n" | ConvertFrom-Json).state).ToLower() }
    catch { return ("$(Invoke-Mullvad status | Select-Object -First 1)".Trim().Split(' ')[0]).ToLower() }
}

function Get-Exclusions {
    if (-not (Get-MullvadExe)) { return @() }
    $res = @(); $in = $false
    foreach ($l in Invoke-Mullvad split-tunnel get) {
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

# Tailscale doit toujours marcher : ses programmes sortent hors du tunnel de l'appli.
function Get-TailscaleExes {
    $d = Join-Path $env:ProgramFiles 'Tailscale'
    return @('tailscaled.exe', 'tailscale-ipn.exe', 'tailscale.exe' | ForEach-Object { Join-Path $d $_ } | Where-Object { Test-Path $_ })
}

function Set-TailscaleBypass {
    if ((Get-Reglage 'tailscale' 'on') -eq 'off' -or -not (Get-MullvadExe)) { return }
    $ts = Get-TailscaleExes
    if (-not $ts.Count) { return }
    if (-not (Get-SplitTunnelOn)) { Invoke-Mullvad split-tunnel set on | Out-Null }
    foreach ($e in $ts) { if (-not (Test-IsExcluded $e)) { Invoke-Mullvad split-tunnel app add $e | Out-Null } }
}

function Get-ForeignExclusions {
    $root = [IO.Path]::GetFullPath($MspHome).TrimEnd('\') + '\'
    $ts = Get-TailscaleExes
    return @(Get-Exclusions | Where-Object {
        $x = $_
        -not ([IO.Path]::GetFullPath($x)).StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and
        -not ($ts | Where-Object { Test-SamePath $_ $x })
    })
}

function Set-ExeMode([string]$exe, [string]$mode) {
    if (-not (Get-MullvadExe)) { return }
    if ($mode -eq 'direct') {
        if (-not (Get-SplitTunnelOn)) { Invoke-Mullvad split-tunnel set on | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Invoke-Mullvad split-tunnel app add $exe | Out-Null }
        if (-not (Test-IsExcluded $exe)) { Stop-Msp "Mullvad a refuse d'exclure $exe" }
    } elseif (Test-IsExcluded $exe) {
        Invoke-Mullvad split-tunnel app remove $exe | Out-Null
    }
}

# ---------------------------------------------------------------- profils et reglages

function Initialize-Config {
    New-Item -ItemType Directory -Force $ConfDir | Out-Null
    if (-not (Test-Path $ConfFile)) {
        @(
            '# msp : un profil par ligne, "nom = mode"',
            '# direct : hors Mullvad',
            '# vpn    : via l''appli Mullvad connectee',
            '# proxy  : tunnel msp, appli Mullvad coupee possible (navigateur, outils compatibles proxy)',
            '# tunnel : tunnel strict dans WSL, tout passe par Mullvad ou rien ne sort',
            'direct = direct',
            'vpn = vpn',
            'proxy = proxy',
            'strict = tunnel'
        ) | Set-Content -Encoding UTF8 $ConfFile
    }
    if (-not (Test-Path $RegFile)) {
        @(
            '# relais : vide = pays de l''IP actuelle ; sinon fr, fr-par, se-got-wg-001...',
            'relais =',
            '# distro WSL du tunnel strict (vide = distro par defaut)',
            'distro =',
            '# navigateur : firefox, chrome ou edge',
            'navigateur = firefox',
            '# lanceurs du panneau : "Nom=commande ; Nom2=commande2" (vide = detection des CLI LLM connues)',
            'lanceurs =',
            '# tailscale : on = Tailscale reste hors du tunnel de l''appli Mullvad',
            'tailscale = on',
            'port_socks = 25344',
            'port_http = 25345'
        ) | Set-Content -Encoding UTF8 $RegFile
    }
}

function Get-Profils {
    Initialize-Config
    $h = [ordered]@{}
    foreach ($l in Get-Content $ConfFile) {
        if ($l -match '^\s*#' -or -not $l.Trim()) { continue }
        if ($l -match '^\s*([A-Za-z0-9_.-]+)\s*=\s*(vpn|direct|proxy|tunnel)\s*$') { $h[$Matches[1]] = $Matches[2] }
        else { Write-Warn2 "ligne ignoree dans ${ConfFile} : $l" }
    }
    return $h
}

function Get-Mode([string]$profil) {
    $p = Get-Profils
    if ($p.Contains($profil)) { return $p[$profil] }
    if ($profil -in 'direct', 'vpn', 'proxy', 'tunnel') { return $profil }
    Stop-Msp "profil inconnu : '$profil'. Profils : $(($p.Keys) -join ', ') ($ConfFile)"
}

$LanceursConnus = [ordered]@{
    'Claude Code' = 'claude'; 'Codex' = 'codex'; 'Gemini' = 'gemini'; 'Aider' = 'aider'
    'OpenCode' = 'opencode'; 'Goose' = 'goose'; 'Copilot' = 'copilot'; 'Cursor' = 'cursor-agent'
}

# reglage "lanceurs = Nom=commande ; Nom2=commande2". Vide : detection des CLI connues.
function Get-Lanceurs {
    $v = Get-Reglage 'lanceurs'
    if ($v) {
        return @($v -split ';' | Where-Object { $_ -match '=' } | ForEach-Object {
            $k, $c = $_ -split '=', 2; [pscustomobject]@{ Nom = $k.Trim(); Commande = $c.Trim() } })
    }
    return @($LanceursConnus.Keys | Where-Object { Get-Command $LanceursConnus[$_] -ErrorAction SilentlyContinue } |
             ForEach-Object { [pscustomobject]@{ Nom = $_; Commande = $LanceursConnus[$_] } })
}

function Test-AppAccount {
    if (-not (Get-MullvadExe)) { return $false }
    return [bool](Invoke-Mullvad account get | Where-Object { $_ -match 'Mullvad account:\s*\d' })
}

function Get-Reglage([string]$cle, [string]$defaut = '') {
    Initialize-Config
    foreach ($l in Get-Content $RegFile) {
        if ($l -match "^\s*$([regex]::Escape($cle))\s*=\s*(.*?)\s*$") { if ($Matches[1]) { return $Matches[1] } }
    }
    return $defaut
}

# ---------------------------------------------------------------- cible (.exe reel)

function Resolve-Target([string]$cmd) {
    if (Test-Path $cmd -PathType Leaf) { $src = (Resolve-Path $cmd).Path }
    else {
        $c = Get-Command $cmd -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandType -in 'Application', 'ExternalScript' } | Select-Object -First 1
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
        $m = [regex]::Match($text, '(?:\$basedir|%~?dp0%?)[\\/]+([^"''\s]+?\.exe)')
        if ($m.Success -and $m.Groups[1].Value -notmatch '(^|[\\/])node\.exe$') {
            $exe = Join-Path $dir ($m.Groups[1].Value -replace '/', '\')
            if (Test-Path $exe) { return @{ Exe = $exe; Prefix = @() } }
        }
        $j = [regex]::Match($text, '(?:\$basedir|%~?dp0%?)[\\/]+([^"''\s]+?\.(?:c|m)?js)')
        if ($j.Success) {
            $node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $node) { Stop-Msp "node.exe introuvable pour lancer $src" }
            return @{ Exe = $node.Source; Prefix = @(Join-Path $dir ($j.Groups[1].Value -replace '/', '\')) }
        }
    }
    Stop-Msp "executable reel introuvable derriere $src : utilisez 'msp exec'."
}

# Copie (lien dur si possible) de l'exe propre au profil : Mullvad exclut par chemin.
function Sync-ProfileExe([string]$profil, [string]$src) {
    $fi    = Get-Item $src
    $stamp = '{0}-{1}' -f $fi.Length, $fi.LastWriteTimeUtc.Ticks
    $base  = Join-Path (Join-Path $ProfilsDir $profil) ([IO.Path]::GetFileNameWithoutExtension($src))
    $dir   = Join-Path $base $stamp
    $dst   = Join-Path $dir $fi.Name
    if (-not (Test-Path $dst)) {
        New-Item -ItemType Directory -Force $dir | Out-Null
        try   { New-Item -ItemType HardLink -Path $dst -Target $src -ErrorAction Stop | Out-Null }
        catch { Copy-Item $src $dst }
        Get-ChildItem $base -Directory | Where-Object { $_.Name -ne $stamp } | ForEach-Object {
            $old = Join-Path $_.FullName $fi.Name
            try {
                Remove-Item -Recurse -Force $_.FullName -ErrorAction Stop
                if (Test-IsExcluded $old) { Invoke-Mullvad split-tunnel app remove $old | Out-Null }
            } catch { }
        }
    }
    return $dst
}

function Get-ProfileShell([string]$profil, [string]$mode) {
    $cmd = Sync-ProfileExe $profil (Join-Path $env:SystemRoot 'System32\cmd.exe')
    Set-ExeMode $cmd $mode
    return $cmd
}

# ---------------------------------------------------------------- API Mullvad

function Get-MullvadAccount {
    if (Get-MullvadExe) {
        $l = Invoke-Mullvad account get | Where-Object { $_ -match 'Mullvad account:\s*([\d ]+)' } | Select-Object -First 1
        if ("$l" -match 'Mullvad account:\s*([\d ]+)') { return ($Matches[1] -replace '\D', '') }
    }
    if ([Console]::IsInputRedirected) {
        $acc = "$([Console]::In.ReadLine())" -replace '\D', ''
        if ($acc.Length -ge 12) { return $acc }
        Stop-Msp "numero de compte Mullvad requis (connectez l'appli Mullvad a un compte)."
    }
    $s = Read-Host -AsSecureString "Numero de compte Mullvad (non enregistre)"
    $acc = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)) -replace '\D', ''
    if ($acc.Length -lt 12) { Stop-Msp "numero de compte invalide." }
    return $acc
}

function Get-ApiToken([string]$acc) {
    try {
        $r = Invoke-RestMethod -Method Post "$Api/auth/v1/token" -ContentType 'application/json' -Body (@{ account_number = $acc } | ConvertTo-Json)
        return $r.access_token
    } catch { Stop-Msp "authentification Mullvad refusee (compte invalide ou expire ?)." }
}

function New-MullvadDevice([string]$pub) {
    $tok = Get-ApiToken (Get-MullvadAccount)
    try {
        return Invoke-RestMethod -Method Post "$Api/accounts/v1/devices" -Headers @{ Authorization = "Bearer $tok" } `
            -ContentType 'application/json' -Body (@{ pubkey = $pub; hijack_dns = $false } | ConvertTo-Json)
    } catch { Stop-Msp "creation de l'appareil Mullvad refusee (limite de 5 appareils ?) : $_" }
}

function Remove-MullvadDevice([string]$id) {
    try {
        $tok = Get-ApiToken (Get-MullvadAccount)
        Invoke-RestMethod -Method Delete "$Api/accounts/v1/devices/$id" -Headers @{ Authorization = "Bearer $tok" } | Out-Null
        return $true
    } catch { return $false }
}

function Get-Relay([string]$filtre) {
    $list = Invoke-RestMethod "$Api/public/relays/wireguard/v2"
    if (-not $filtre) {
        try {
            $country = (Invoke-RestMethod $CheckUrl -TimeoutSec 10).country
            $loc = $list.locations.PSObject.Properties | Where-Object { $_.Value.country -eq $country } | Select-Object -First 1
            if ($loc) { $filtre = $loc.Name.Split('-')[0] }
        } catch { }
    }
    $r = @($list.wireguard.relays | Where-Object { $_.active -and $_.hostname -like "$filtre*" })
    if (-not $r.Count) { Stop-Msp "aucun relais Mullvad actif pour '$filtre'." }
    return $r | Get-Random
}

# ---------------------------------------------------------------- cles WireGuard (X25519)

function New-WgPrivateKey {
    $b = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    $b[0] = $b[0] -band 248; $b[31] = ($b[31] -band 127) -bor 64
    return [Convert]::ToBase64String($b)
}

function Get-WgPublicKey([string]$privB64) {
    $k = [Convert]::FromBase64String($privB64)
    $k[0] = $k[0] -band 248; $k[31] = ($k[31] -band 127) -bor 64
    $p = [Numerics.BigInteger]::Pow(2, 255) - 19
    $a24 = [Numerics.BigInteger]121665
    $x1 = [Numerics.BigInteger]9
    $x2 = [Numerics.BigInteger]::One; $z2 = [Numerics.BigInteger]::Zero
    $x3 = [Numerics.BigInteger]9;     $z3 = [Numerics.BigInteger]::One
    $swap = 0
    for ($t = 254; $t -ge 0; $t--) {
        $kt = ($k[$t -shr 3] -shr ($t -band 7)) -band 1
        if ($swap -bxor $kt) { $tmp = $x2; $x2 = $x3; $x3 = $tmp; $tmp = $z2; $z2 = $z3; $z3 = $tmp }
        $swap = $kt
        $A  = ($x2 + $z2) % $p;              $AA = ($A * $A) % $p
        $B  = (($x2 - $z2) % $p + $p) % $p;  $BB = ($B * $B) % $p
        $E  = (($AA - $BB) % $p + $p) % $p
        $C  = ($x3 + $z3) % $p;              $D  = (($x3 - $z3) % $p + $p) % $p
        $DA = ($D * $A) % $p;                $CB = ($C * $B) % $p
        $s  = ($DA + $CB) % $p;              $x3 = ($s * $s) % $p
        $d  = (($DA - $CB) % $p + $p) % $p;  $z3 = ($x1 * (($d * $d) % $p)) % $p
        $x2 = ($AA * $BB) % $p
        $z2 = ($E * (($AA + ($a24 * $E) % $p) % $p)) % $p
    }
    if ($swap) { $x2 = $x3; $z2 = $z3 }
    $r = ($x2 * [Numerics.BigInteger]::ModPow($z2, $p - 2, $p)) % $p
    $bytes = $r.ToByteArray(); $out = New-Object byte[] 32
    [Array]::Copy($bytes, $out, [Math]::Min(32, $bytes.Length))
    return [Convert]::ToBase64String($out)
}

# ---------------------------------------------------------------- proxy (wireproxy)

$WpExe  = Join-Path $ProxyDir 'wireproxy.exe'
$WpConf = Join-Path $ProxyDir 'wireproxy.conf'
$WpDev  = Join-Path $ProxyDir 'appareil.json'
$WpPid  = Join-Path $ProxyDir 'pid'

function Protect-Dir([string]$d) {
    New-Item -ItemType Directory -Force $d | Out-Null
    & icacls $d /inheritance:r /grant:r "${env:USERNAME}:(OI)(CI)F" /grant:r "*S-1-5-18:(OI)(CI)F" 2>&1 | Out-Null
}

function Install-Wireproxy {
    $verFile = Join-Path $ProxyDir 'version'
    if ((Test-Path $WpExe) -and (Test-Path $verFile) -and ((Get-Content $verFile -Raw).Trim() -eq $WireproxyVersion)) { return }
    Protect-Dir $ProxyDir
    $arch = if ([Environment]::Is64BitOperatingSystem) { 'amd64' } else { '386' }
    $a = $WireproxyAssets[$arch]
    $tgz = Join-Path $ProxyDir $a.File
    Write-Info "telechargement de wireproxy $WireproxyVersion..."
    Invoke-WebRequest -UseBasicParsing "https://github.com/windtf/wireproxy/releases/download/$WireproxyVersion/$($a.File)" -OutFile $tgz
    if ((Get-FileHash $tgz -Algorithm SHA256).Hash -ne $a.Sha) { Remove-Item $tgz; Stop-Msp "empreinte SHA256 de wireproxy invalide, rien n'est installe." }
    & tar.exe -xzf $tgz -C $ProxyDir wireproxy.exe
    Remove-Item $tgz
    Set-Content $verFile $WireproxyVersion
}

function Get-ProxyDevice {
    if (Test-Path $WpDev) { return Get-Content $WpDev -Raw | ConvertFrom-Json }
    Protect-Dir $ProxyDir
    $priv = New-WgPrivateKey
    $d = New-MullvadDevice (Get-WgPublicKey $priv)
    $o = [pscustomobject]@{ id = $d.id; name = $d.name; address = $d.ipv4_address; key = $priv }
    $o | ConvertTo-Json | Set-Content -Encoding UTF8 $WpDev
    Write-Info "appareil Mullvad cree : $($d.name)"
    return $o
}

function Get-ProxyProcess {
    if (-not (Test-Path $WpPid)) { return $null }
    $p = Get-Process -Id ([int](Get-Content $WpPid -Raw)) -ErrorAction SilentlyContinue
    if ($p -and $p.Path -and (Test-SamePath $p.Path $WpExe)) { return $p }
    return $null
}

function Get-ProxyEnv {
    $socks = Get-Reglage 'port_socks' '25344'; $http = Get-Reglage 'port_http' '25345'
    $h = "http://127.0.0.1:$http"
    return [ordered]@{
        HTTP_PROXY = $h; HTTPS_PROXY = $h
        ALL_PROXY = "socks5h://127.0.0.1:$socks"
        NO_PROXY = $NoProxy
    }
}

function Get-ProxyEgress {
    $socks = Get-Reglage 'port_socks' '25344'
    $raw = & (Join-Path $env:SystemRoot 'System32\curl.exe') -s --max-time 15 --socks5-hostname "127.0.0.1:$socks" $CheckUrl
    try { return ($raw -join '') | ConvertFrom-Json } catch { return $null }
}

function Start-Proxy([string]$filtre) {
    Install-Wireproxy
    $dev = Get-ProxyDevice
    if (-not $filtre) { $filtre = Get-Reglage 'relais' }
    $r = Get-Relay $filtre
    Stop-Proxy -Silencieux
    $socks = Get-Reglage 'port_socks' '25344'; $http = Get-Reglage 'port_http' '25345'
    @(
        '[Interface]', "PrivateKey = $($dev.key)", "Address = $($dev.address)", 'DNS = 10.64.0.1', 'MTU = 1280', '',
        '[Peer]', "PublicKey = $($r.public_key)", "Endpoint = $($r.ipv4_addr_in):51820", 'AllowedIPs = 0.0.0.0/0', '',
        '[Socks5]', "BindAddress = 127.0.0.1:$socks", '',
        '[http]', "BindAddress = 127.0.0.1:$http"
    ) | Set-Content -Encoding ASCII $WpConf
    Set-Content (Join-Path $ProxyDir 'relais') $r.hostname
    # appli Mullvad connectee : wireproxy sort hors de son tunnel (pas de double tunnel)
    if ((Get-AppState) -eq 'connected') { Set-ExeMode $WpExe 'direct' }
    # lance via WMI : hors de l'arbre (et du job) du processus appelant
    $si = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ ShowWindow = [uint16]0 }
    $r0 = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
        CommandLine = "`"$WpExe`" -s -c `"$WpConf`""; CurrentDirectory = $ProxyDir; ProcessStartupInformation = $si }
    if ($r0.ReturnValue -ne 0) { Stop-Msp "lancement de wireproxy impossible ($($r0.ReturnValue))." }
    Set-Content $WpPid $r0.ProcessId
    $p = Get-Process -Id $r0.ProcessId -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 750
        if (-not $p -or $p.HasExited) { Stop-Msp "wireproxy s'est arrete (port $socks ou $http deja utilise ?)." }
        $j = Get-ProxyEgress
        if ($j -and $j.mullvad_exit_ip) { Write-Info "proxy actif : $($r.hostname), sortie $($j.ip)"; return }
    }
    Stop-Proxy -Silencieux
    Stop-Msp "le proxy ne sort pas par Mullvad (relais $($r.hostname)). 'msp proxy on' pour reessayer."
}

function Stop-Proxy([switch]$Silencieux) {
    $p = Get-ProxyProcess
    if ($p) { Stop-Process -Id $p.Id -Force }
    Remove-Item $WpPid -ErrorAction SilentlyContinue
    if (-not $Silencieux) { Write-Info "proxy coupe." }
}

function Assert-Proxy {
    if (-not (Get-ProxyProcess)) { Start-Proxy ''; return }
    $j = Get-ProxyEgress
    if (-not $j -or -not $j.mullvad_exit_ip) { Write-Info "proxy sans sortie Mullvad, redemarrage..."; Start-Proxy '' }
}

function Remove-Proxy {
    Stop-Proxy -Silencieux
    if (Test-Path $WpDev) {
        $d = Get-Content $WpDev -Raw | ConvertFrom-Json
        if (Remove-MullvadDevice $d.id) { Write-Info "appareil Mullvad supprime : $($d.name)" }
        else { Write-Warn2 "appareil $($d.name) a supprimer a la main sur mullvad.net." }
    }
    if (Test-Path $ProxyDir) { Remove-Item -Recurse -Force $ProxyDir }
}

# ---------------------------------------------------------------- tunnel strict (WSL)

function Get-WslRunning {
    $enc = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.Encoding]::Unicode
        return @(& wsl.exe -l --running -q 2>$null | ForEach-Object { "$_".Trim([char]0, ' ') } | Where-Object { $_ })
    } catch { return @() } finally { [Console]::OutputEncoding = $enc }
}

function Get-Distro {
    $d = Get-Reglage 'distro'
    if ($d) { return $d }
    $lx = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    $def = (Get-ItemProperty $lx -ErrorAction SilentlyContinue).DefaultDistribution
    if ($def) {
        $n = (Get-ItemProperty (Join-Path $lx $def) -ErrorAction SilentlyContinue).DistributionName
        if ($n -and $n -notlike 'docker-desktop*') { return $n }
    }
    $any = Get-ChildItem $lx -ErrorAction SilentlyContinue | ForEach-Object { (Get-ItemProperty $_.PSPath).DistributionName } |
           Where-Object { $_ -and $_ -notlike 'docker-desktop*' } | Select-Object -First 1
    if ($any) { return $any }
    Stop-Msp "aucune distribution WSL. Installez-en une : wsl --install -d Ubuntu"
}

function ConvertTo-WslPath([string]$p) {
    $f = [IO.Path]::GetFullPath($p)
    return '/mnt/' + $f.Substring(0, 1).ToLower() + ($f.Substring(2) -replace '\\', '/')
}

function Install-WslMsp([string]$distro) {
    $src = Join-Path $BinDir 'msp-linux'
    if (-not (Test-Path $src)) { $src = Join-Path (Split-Path $PSScriptRoot -Parent) 'linux\msp' }
    if (-not (Test-Path $src)) { Stop-Msp "script Linux de msp introuvable ($src)." }
    $v = (& wsl.exe -d $distro -u root -e sh -c '/usr/local/bin/msp version 2>/dev/null' 2>$null) -join ''
    if ($v -match [regex]::Escape($MspVersion)) { return }
    & wsl.exe -d $distro -u root -e install -m 755 (ConvertTo-WslPath $src) /usr/local/bin/msp
    if ($LASTEXITCODE) { Stop-Msp "installation de msp dans WSL ($distro) impossible." }
}

function Get-WslUser([string]$distro) {
    return ((& wsl.exe -d $distro -e id -un 2>$null) -join '').Trim()
}

function Test-WslTunnelConf([string]$distro) {
    & wsl.exe -d $distro -u root -e test -f /etc/msp/tunnel.conf 2>$null
    return ($LASTEXITCODE -eq 0)
}

# Lance msp (Linux) en root dans la distro, attache a la console (interactif).
# Si un appareil Mullvad doit etre cree, le numero de compte passe une fois sur
# stdin de 'msp tunnel on', jamais en argument ni sur disque.
function Invoke-WslMsp([string[]]$a, [switch]$Compte) {
    $distro = Get-Distro
    Install-WslMsp $distro
    $user = Get-WslUser $distro
    $pre = @('-d', $distro, '-u', 'root', '-e', 'env', "MSP_USER=$user") + $(if ($env:MSP_QUIET) { @('MSP_QUIET=1') } else { @() }) + @('/usr/local/bin/msp')
    $isOn = ($a.Count -ge 2 -and $a[0] -eq 'tunnel' -and $a[1] -in 'on', 'activer')
    if ($Compte -and -not (Test-WslTunnelConf $distro)) {
        $on = if ($isOn) { $a } else { @('tunnel', 'on') }
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = 'wsl.exe'; $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true
        $psi.Arguments = (($pre + $on) | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' '
        $p = [Diagnostics.Process]::Start($psi)
        $p.StandardInput.WriteLine((Get-MullvadAccount)); $p.StandardInput.Close()
        $p.WaitForExit()
        if ($isOn -or $p.ExitCode) { return $p.ExitCode }
    }
    return (Start-Inherited 'wsl.exe' ((($pre + $a) | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' '))
}

# ---------------------------------------------------------------- lancement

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

function Assert-AppVpn([string]$profil, [bool]$Connect) {
    $state = Get-AppState
    if ($state -eq 'absente') { Stop-Msp "appli Mullvad absente : utilisez un profil proxy ou tunnel." }
    Set-TailscaleBypass
    if ($state -ne 'connected' -and $Connect) { Write-Info "connexion de l'appli Mullvad..."; Invoke-Mullvad connect --wait | Out-Null; $state = Get-AppState }
    if ($state -ne 'connected') { Stop-Msp "l'appli Mullvad n'est pas connectee ($state). --connecter, ou un profil proxy / tunnel." }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) { Write-Warn2 "exclus du tunnel pour tout le poste : $($foreign -join ' ; '). 'msp nettoyer' pour les retirer." }
    # sortie reelle, depuis cet arbre de processus (attrape une session lancee depuis un profil direct)
    if (-not $env:MSP_SKIP_EGRESS) {
        $j = Get-ShellEgress (Get-ProfileShell $profil 'vpn')
        if (-not $j -or -not $j.mullvad_exit_ip) { Stop-Msp "la sortie n'est pas Mullvad ($($j.ip)) : terminal lance depuis un profil direct ? Rien n'est lance." }
    }
}

function Get-ShellEgress([string]$shell) {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $raw = & $shell /d /c "`"$curl`" -s --max-time 15 $CheckUrl"
    try { return ($raw -join '') | ConvertFrom-Json } catch { return $null }
}

function Set-ProfileEnv([string]$profil, [string]$mode) {
    $env:MSP_PROFIL = $profil; $env:MSP_MODE = $mode
}

function ConvertTo-CmdArg([string]$a) {
    if ($a -eq '') { return '""' }
    if ($a -notmatch '[\s"&|<>^()%!,;=]') { return $a }
    return '"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

function Start-Inherited([string]$file, [string]$arguments) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $file; $psi.Arguments = $arguments; $psi.UseShellExecute = $false
    $p = [Diagnostics.Process]::Start($psi)
    $p.WaitForExit()
    return $p.ExitCode
}

# run : programme de longue duree (defaut : shell)
function Invoke-Run([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $o = Split-Opts $rest
    if ($mode -eq 'tunnel') { exit (Invoke-WslMsp (@('run', $profil, '--') + $o.Cmd) -Compte) }

    if (-not $o.Cmd.Count) { Invoke-Exec $profil (@('--') + @('powershell.exe', '-NoLogo')) }
    $cmd = $o.Cmd
    $t = Resolve-Target $cmd[0]
    $arg = @($t.Prefix) + @($cmd | Select-Object -Skip 1)
    switch ($mode) {
        'vpn'    { Assert-AppVpn $profil $o.Connect; $exe = Sync-ProfileExe $profil $t.Exe; Set-ExeMode $exe 'vpn' }
        'direct' { $exe = Sync-ProfileExe $profil $t.Exe; Set-ExeMode $exe 'direct' }
        'proxy'  { Assert-Proxy; $exe = $t.Exe; $pe = Get-ProxyEnv; foreach ($k in $pe.Keys) { Set-Item "env:$k" $pe[$k] } }
    }
    Set-ProfileEnv $profil $mode
    try { $Host.UI.RawUI.WindowTitle = "[$profil] $($cmd[0])" } catch { }
    Write-Info "profil '$profil' ($mode) : $($cmd -join ' ')"
    & $exe @arg
    exit $LASTEXITCODE
}

# exec : commande ponctuelle, via un cmd.exe propre au profil
function Invoke-Exec([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $o = Split-Opts $rest
    if (-not $o.Cmd.Count) { Stop-Msp 'usage : msp exec <profil> -- commande args' }
    $ligne = $null
    if ($o.Cmd[0] -eq '--ligne') { $ligne = ($o.Cmd | Select-Object -Skip 1) -join ' ' }
    if ($mode -eq 'tunnel') {
        $c = if ($null -ne $ligne) { @('sh', '-c', $ligne) } else { $o.Cmd }
        exit (Invoke-WslMsp (@('run', $profil, '--') + $c) -Compte)
    }

    switch ($mode) {
        'vpn'    { Assert-AppVpn $profil $o.Connect; $shell = Get-ProfileShell $profil 'vpn' }
        'direct' { $shell = Get-ProfileShell $profil 'direct' }
        'proxy'  { Assert-Proxy; $shell = Join-Path $env:SystemRoot 'System32\cmd.exe'
                   $pe = Get-ProxyEnv; foreach ($k in $pe.Keys) { Set-Item "env:$k" $pe[$k] } }
    }
    Set-ProfileEnv $profil $mode
    # sortie en UTF-8 pour les programmes lances (client MCP, outils qui lisent la sortie)
    if ($env:MSP_UTF8) { try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { } }
    $line = if ($null -ne $ligne) { $ligne } else { ($o.Cmd | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' ' }
    Write-Info "profil '$profil' ($mode) : $line"
    exit (Start-Inherited $shell ('/d /s /c "' + $line + '"'))
}

# ---------------------------------------------------------------- fenetres

function Get-MspCmd { return (Join-Path $BinDir 'msp.cmd') }

function Open-Window([string]$title, [string]$exe, [string]$arguments) {
    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if ($wt) { Start-Process $wt.Source -ArgumentList "-w new --title `"$title`" `"$exe`" $arguments" }
    else     { Start-Process $exe -ArgumentList $arguments }
}

function Invoke-Terminal([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $extra = (@($rest | Where-Object { $_ -ne '--' }) | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' '
    if ($mode -eq 'tunnel') {
        $distro = Get-Distro; Install-WslMsp $distro
        if (-not (Test-WslTunnelConf $distro)) { [void](Invoke-WslMsp @('tunnel', 'on') -Compte) }
        $user = Get-WslUser $distro
        Open-Window "msp $profil" 'wsl.exe' "-d $distro -u root -e env MSP_USER=$user /usr/local/bin/msp run $profil -- $extra"
        return
    }
    $inner = if ($extra) { $extra } else { 'powershell.exe -NoLogo' }
    Open-Window "msp $profil" (Get-MspCmd) "exec $profil -- $inner"
}

# ---------------------------------------------------------------- navigateur

function Find-Browser([string]$nom) {
    $exe = @{ firefox = 'firefox.exe'; chrome = 'chrome.exe'; edge = 'msedge.exe' }[$nom]
    if (-not $exe) { Stop-Msp "navigateur inconnu : $nom (firefox, chrome, edge)" }
    foreach ($h in 'HKCU:', 'HKLM:') {
        $k = "$h\Software\Microsoft\Windows\CurrentVersion\App Paths\$exe"
        $v = (Get-ItemProperty $k -ErrorAction SilentlyContinue).'(default)'
        if ($v -and (Test-Path $v.Trim('"'))) { return $v.Trim('"') }
    }
    Stop-Msp "$nom introuvable."
}

function Invoke-Navigateur([string]$profil, [string[]]$rest) {
    $mode = Get-Mode $profil
    $nom = Get-Reglage 'navigateur' 'firefox'
    $url = 'https://am.i.mullvad.net'
    foreach ($a in $rest) { if ($a -in 'firefox', 'chrome', 'edge') { $nom = $a } elseif ($a -ne '--') { $url = $a } }
    if ($mode -eq 'tunnel') { Stop-Msp "navigateur en mode tunnel : lancez-le dans WSL (msp run $profil -- firefox) ou utilisez le profil proxy." }
    $exe = Find-Browser $nom
    $dir = Join-Path $NavDir "$nom-$profil"
    New-Item -ItemType Directory -Force $dir | Out-Null
    $socks = Get-Reglage 'port_socks' '25344'

    if ($nom -eq 'firefox') {
        $prefs = @(
            'user_pref("browser.shell.checkDefaultBrowser", false);',
            'user_pref("media.peerconnection.ice.default_address_only", true);'
        )
        if ($mode -eq 'proxy') {
            $prefs += @(
                'user_pref("network.proxy.type", 1);',
                'user_pref("network.proxy.socks", "127.0.0.1");',
                "user_pref(`"network.proxy.socks_port`", $socks);",
                'user_pref("network.proxy.socks_version", 5);',
                'user_pref("network.proxy.socks_remote_dns", true);',
                'user_pref("network.proxy.no_proxies_on", "localhost, 127.0.0.1, .ts.net, 100.64.0.0/10");',
                'user_pref("network.trr.mode", 5);',
                'user_pref("network.dns.disablePrefetch", true);',
                'user_pref("network.http.http3.enable", false);',
                'user_pref("media.peerconnection.enabled", false);'
            )
        } else { $prefs += 'user_pref("network.proxy.type", 0);' }
        $prefs | Set-Content -Encoding ASCII (Join-Path $dir 'user.js')
        $args2 = "-no-remote -new-instance -profile `"$dir`" `"$url`""
    } else {
        $args2 = "--user-data-dir=`"$dir`" --no-first-run --no-default-browser-check"
        if ($mode -eq 'proxy') {
            $args2 += " --proxy-server=`"socks5://127.0.0.1:$socks`" --proxy-bypass-list=`"<local>;*.ts.net;100.64.0.0/10`" --host-resolver-rules=`"MAP * ~NOTFOUND , EXCLUDE 127.0.0.1 , EXCLUDE *.ts.net`"" +
                      " --force-webrtc-ip-handling-policy=disable_non_proxied_udp --disable-quic"
        }
        $args2 += " `"$url`""
    }

    switch ($mode) {
        'proxy'  { Assert-Proxy; Start-Process $exe -ArgumentList $args2 }
        default  {
            if ($mode -eq 'vpn') { Assert-AppVpn $profil $false }
            $shell = Get-ProfileShell $profil $mode
            Start-Process $shell -ArgumentList ('/d /c start "" "' + $exe + '" ' + $args2) -WindowStyle Hidden
        }
    }
    Write-Info "$nom ($profil, $mode) : profil isole $dir"
}

# ---------------------------------------------------------------- etat

function Get-Etat([switch]$SansReseau) {
    $proxyOn = [bool](Get-ProxyProcess)
    $relaisProxy = if (Test-Path (Join-Path $ProxyDir 'relais')) { (Get-Content (Join-Path $ProxyDir 'relais') -Raw).Trim() } else { '' }
    $tun = [ordered]@{ actif = $false; relais = ''; distro = ''; wsl = 'absent' }
    try {
        $distro = Get-Distro; $tun.distro = $distro; $tun.wsl = 'arrete'
        if ((Get-WslRunning) -contains $distro) {
            $tun.wsl = 'demarre'
            $s = (& wsl.exe -d $distro -u root -e sh -c '/usr/local/bin/msp tunnel status 2>/dev/null' 2>$null) -join ' '
            if ($s -match 'actif') { $tun.actif = $true; if ($s -match '\(([^)]+)\)') { $tun.relais = $Matches[1] } }
        }
    } catch { }
    $p = Get-Profils
    return [ordered]@{
        version    = $MspVersion
        appli      = [ordered]@{ etat = (Get-AppState); exclusions = @(Get-Exclusions) }
        proxy      = [ordered]@{ actif = $proxyOn; relais = $relaisProxy; socks = (Get-Reglage 'port_socks' '25344'); http = (Get-Reglage 'port_http' '25345') }
        tunnel     = $tun
        profils    = @($p.Keys | ForEach-Object { [ordered]@{ nom = $_; mode = $p[$_] } })
        navigateur = (Get-Reglage 'navigateur' 'firefox')
        lanceurs   = @(Get-Lanceurs | ForEach-Object { [ordered]@{ nom = $_.Nom; commande = $_.Commande } })
        compte     = [bool](Test-AppAccount)
    }
}

function Show-Status {
    $e = Get-Etat
    "appli Mullvad : $($e.appli.etat)"
    "proxy         : $(if ($e.proxy.actif) { "actif ($($e.proxy.relais)), socks5 127.0.0.1:$($e.proxy.socks), http 127.0.0.1:$($e.proxy.http)" } else { 'coupe' })"
    "tunnel WSL    : $(if ($e.tunnel.actif) { "actif ($($e.tunnel.relais))" } else { 'coupe' }) [$($e.tunnel.distro)]"
    "session       : $(if ($env:MSP_PROFIL) { "$env:MSP_PROFIL ($env:MSP_MODE)" } else { 'hors msp' })"
    "profils       : $ConfFile"
    foreach ($x in $e.profils) { "  {0,-12} {1}" -f $x.nom, $x.mode }
    $foreign = Get-ForeignExclusions
    if ($foreign.Count) { "exclusions globales de l'appli (fuient en mode vpn) :"; $foreign | ForEach-Object { "  $_" } }
}

function Invoke-Check([string]$profil) {
    $mode = Get-Mode $profil
    $j = $null
    switch ($mode) {
        'tunnel' { return ((Invoke-WslMsp @('check', $profil)) -eq 0) }
        'proxy'  { if (Get-ProxyProcess) { $j = Get-ProxyEgress } }
        default  { $j = Get-ShellEgress (Get-ProfileShell $profil $mode) }
    }
    if (-not $j) { [Console]::Out.WriteLine(("{0,-10} {1,-7} aucune sortie" -f $profil, $mode)); return ($mode -eq 'proxy') }
    $via = if ($j.mullvad_exit_ip) { 'MULLVAD' } else { 'HORS MULLVAD' }
    [Console]::Out.WriteLine(("{0,-10} {1,-7} {2,-15} {3,-12} {4}" -f $profil, $mode, $j.ip, $j.city, $via))
    if ($mode -eq 'vpn' -and (Get-AppState) -ne 'connected') { return $true }
    $ok = if ($mode -eq 'direct') { -not $j.mullvad_exit_ip } else { [bool]$j.mullvad_exit_ip }
    if (-not $ok) { Write-Warn2 "le profil '$profil' ne sort pas comme attendu." }
    return $ok
}

# ---------------------------------------------------------------- maintenance

function Invoke-Nettoyer([string[]]$rest) {
    $foreign = Get-ForeignExclusions
    if (-not $foreign.Count) { Write-Info "aucune exclusion globale."; return }
    foreach ($e in $foreign) {
        $r = if ($rest -contains '--oui') { 'o' } else { Read-Host "Retirer '$e' des exclusions Mullvad ? (o/N)" }
        if ($r -match '^[oOyY]') { Invoke-Mullvad split-tunnel app remove $e | Out-Null; Write-Info "retire : $e" }
    }
}

function Remove-MspExclusions([string]$under) {
    if (-not (Get-MullvadExe)) { return }
    $root = [IO.Path]::GetFullPath($under).TrimEnd('\') + '\'
    foreach ($e in Get-Exclusions) {
        if (([IO.Path]::GetFullPath($e)).StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Invoke-Mullvad split-tunnel app remove $e | Out-Null }
    }
}

function Invoke-Maj {
    $ref = if ($env:MSP_REF) { $env:MSP_REF } else { 'main' }
    $tmp = Join-Path $env:TEMP 'msp-install.ps1'
    Invoke-WebRequest -UseBasicParsing "$RawBase/$ref/install.ps1" -OutFile $tmp
    & powershell -NoProfile -ExecutionPolicy Bypass -File $tmp
    Remove-Item $tmp -ErrorAction SilentlyContinue
}

function Invoke-Desinstaller {
    Remove-Proxy
    try {
        $distro = Get-Distro
        & wsl.exe -d $distro -u root -e test -x /usr/local/bin/msp 2>$null
        if ($LASTEXITCODE -eq 0) {
            [void](Invoke-WslMsp @('tunnel', 'oublier') -Compte)
            & wsl.exe -d $distro -u root -e rm -f /usr/local/bin/msp
        }
    } catch { }
    try { Remove-MspExclusions $MspHome } catch { }
    Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'msp-ui' -ErrorAction SilentlyContinue
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($path) { [Environment]::SetEnvironmentVariable('Path', ((($path -split ';') | Where-Object { $_ -and ($_.TrimEnd('\') -ine $BinDir) }) -join ';'), 'User') }
    foreach ($d in @($ProfilsDir, $NavDir, $ConfDir, (Join-Path $env:USERPROFILE '.claude\skills\msp'))) {
        if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
    }
    Start-Process -WindowStyle Hidden cmd.exe -ArgumentList "/d /c timeout /t 2 >nul & rmdir /s /q `"$MspHome`""
    Write-Info "msp desinstalle (appareils Mullvad crees par msp supprimes). L'appli Mullvad n'est pas touchee."
}

function Invoke-Ui([string[]]$rest) {
    $ui = Join-Path $BinDir 'msp-ui.ps1'
    if (-not (Test-Path $ui)) { $ui = Join-Path $PSScriptRoot 'msp-ui.ps1' }
    $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $line = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ui`""
    switch ("$($rest | Select-Object -First 1)") {
        'demarrage' {
            if ($rest -contains 'off') { Remove-ItemProperty $run -Name 'msp-ui' -ErrorAction SilentlyContinue; Write-Info "lancement au demarrage desactive." }
            else { Set-ItemProperty $run -Name 'msp-ui' -Value $line; Write-Info "lancement au demarrage active." }
        }
        default {
            $extra = if ($rest -contains 'seul') { ' -Seul' } else { '' }
            Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ui`"$extra"
        }
    }
}

# ---------------------------------------------------------------- serveur MCP (stdio)
# Protocole MCP (JSON-RPC 2.0, une ligne par message). Utilisable par tout client
# LLM compatible MCP. Chaque outil tourne dans un processus enfant : stdout ne
# transporte que du JSON-RPC, et l'enfant n'herite jamais du stdin du client.

$McpInstructions = 'msp choisit la sortie reseau de chaque commande. Profils : direct (IP reelle), vpn (appli Mullvad), proxy (tunnel msp, outils compatibles proxy), tunnel (strict, tout passe par Mullvad ou rien). Pour une cible a ne pas toucher depuis l''IP reelle : profil en mode tunnel. Pour un service qui bloque les VPN : direct. En cas d''echec reseau inattendu : msp_check.'

function Get-McpTools {
    $profil = @{ type = 'string'; description = 'nom du profil (voir msp_etat), ex. direct, proxy, strict' }
    return @(
        [ordered]@{ name = 'msp_etat'; description = 'Etat de msp : appli Mullvad, proxy, tunnel, profils et leurs modes.'
                    inputSchema = [ordered]@{ type = 'object'; properties = @{} } },
        [ordered]@{ name = 'msp_check'; description = 'IP de sortie reelle de chaque profil (ou d''un seul).'
                    inputSchema = [ordered]@{ type = 'object'; properties = @{ profil = $profil } } },
        [ordered]@{ name = 'msp_exec'; description = 'Execute une ligne de commande dans un profil et renvoie sortie et code de retour. Windows : cmd ; profil tunnel : sh dans WSL/Linux.'
                    inputSchema = [ordered]@{ type = 'object'; required = @('profil', 'commande')
                        properties = [ordered]@{ profil = $profil
                            commande = @{ type = 'string'; description = 'ligne de commande' }
                            delai = @{ type = 'integer'; description = 'secondes avant arret (defaut 120, max 1800)' } } } },
        [ordered]@{ name = 'msp_proxy'; description = 'Active ou coupe le proxy msp (tunnel Mullvad local).'
                    inputSchema = [ordered]@{ type = 'object'; required = @('action'); properties = @{ action = @{ type = 'string'; enum = @('on', 'off') } } } },
        [ordered]@{ name = 'msp_tunnel'; description = 'Active ou coupe le tunnel strict (WSL/Linux).'
                    inputSchema = [ordered]@{ type = 'object'; required = @('action'); properties = @{ action = @{ type = 'string'; enum = @('on', 'off') } } } }
    )
}

function Invoke-MspChild([string[]]$a, [int]$delai = 120) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" ' + (($a | ForEach-Object { ConvertTo-CmdArg "$_" }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['MSP_QUIET'] = '1'
    $psi.EnvironmentVariables['MSP_UTF8'] = '1'
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
    $fini = $p.WaitForExit([Math]::Min([Math]::Max($delai, 1), 1800) * 1000)
    if (-not $fini) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null; $p.WaitForExit(5000) | Out-Null }
    $o = $out.Result; $e = $err.Result
    $max = 100000
    if ($o.Length -gt $max) { $o = $o.Substring(0, $max) + "`n[... sortie tronquee]" }
    if ($e.Length -gt 20000) { $e = $e.Substring(0, 20000) + "`n[... tronque]" }
    $code = if ($fini) { $p.ExitCode } else { 124 }
    $txt = $o.TrimEnd()
    if ($e.Trim()) { $txt += "`n[stderr]`n" + $e.TrimEnd() }
    if (-not $fini) { $txt += "`n[arrete apres $delai s]" }
    return @{ texte = "$txt`n[code $code]".Trim(); erreur = ($code -ne 0) }
}

function Invoke-McpTool([string]$name, $a) {
    $g = { param($k) if ($a -and $a.PSObject.Properties[$k]) { "$($a.$k)" } else { '' } }
    switch ($name) {
        'msp_etat'   { return Invoke-MspChild @('etat') 60 }
        'msp_check'  { $p = & $g 'profil'; return Invoke-MspChild (@('check') + $(if ($p) { @($p) } else { @() })) 120 }
        'msp_exec'   {
            $p = & $g 'profil'; $c = & $g 'commande'; $d = & $g 'delai'
            if (-not $p -or -not $c) { return @{ texte = 'profil et commande requis'; erreur = $true } }
            $d = if ($d -match '^\d+$') { [int]$d } else { 120 }
            return Invoke-MspChild @('exec', $p, '--', '--ligne', $c) $d
        }
        'msp_proxy'  { $x = & $g 'action'; if ($x -notin 'on', 'off') { return @{ texte = 'action : on ou off'; erreur = $true } }; return Invoke-MspChild @('proxy', $x) 120 }
        'msp_tunnel' { $x = & $g 'action'; if ($x -notin 'on', 'off') { return @{ texte = 'action : on ou off'; erreur = $true } }; return Invoke-MspChild @('tunnel', $x) 180 }
        default      { return @{ texte = "outil inconnu : $name"; erreur = $true } }
    }
}

function Start-McpServer {
    $utf8 = New-Object Text.UTF8Encoding $false
    $in  = New-Object IO.StreamReader([Console]::OpenStandardInput(), $utf8)
    $out = New-Object IO.StreamWriter([Console]::OpenStandardOutput(), $utf8)
    $out.AutoFlush = $true; $out.NewLine = "`n"
    while ($null -ne ($line = $in.ReadLine())) {
        if (-not $line.Trim()) { continue }
        try { $req = $line | ConvertFrom-Json } catch { continue }
        $hasId = [bool]$req.PSObject.Properties['id']
        $res = $null; $err = $null
        try {
            switch ("$($req.method)") {
                'initialize' {
                    $v = if ($req.params -and $req.params.protocolVersion) { $req.params.protocolVersion } else { '2025-06-18' }
                    $res = [ordered]@{ protocolVersion = $v; capabilities = @{ tools = @{} }
                                       serverInfo = [ordered]@{ name = 'msp'; version = $MspVersion }; instructions = $McpInstructions }
                }
                'tools/list' { $res = @{ tools = @(Get-McpTools) } }
                'tools/call' {
                    $r = Invoke-McpTool "$($req.params.name)" $req.params.arguments
                    $res = [ordered]@{ content = @(@{ type = 'text'; text = $r.texte }); isError = [bool]$r.erreur }
                }
                'ping'       { $res = @{} }
                default      { if ($hasId) { $err = @{ code = -32601; message = "methode inconnue : $($req.method)" } } }
            }
        } catch { $err = @{ code = -32603; message = "$_" } }
        if (-not $hasId) { continue }
        $msg = [ordered]@{ jsonrpc = '2.0'; id = $req.id }
        if ($err) { $msg.error = $err } else { $msg.result = $res }
        $out.WriteLine(($msg | ConvertTo-Json -Depth 20 -Compress))
    }
}

function Show-McpConfig {
    $ps1 = Join-Path $BinDir 'msp.ps1'
    $cfg = [ordered]@{ mcpServers = [ordered]@{ msp = [ordered]@{
        command = 'powershell.exe'; args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ps1, 'mcp') } } }
    $cfg | ConvertTo-Json -Depth 6
}

function Show-Aide {
@"
msp $MspVersion

  msp run  <profil> [--connecter] [-- programme]   session (defaut : shell)
  msp exec <profil> -- commande args               commande ponctuelle
  msp exec <profil> -- --ligne "cmd1 && cmd2"      ligne de shell brute (cmd sous Windows, sh en tunnel)
  msp mcp [config]                                 serveur MCP (stdio) pour tout client LLM
  msp terminal <profil> [-- commande]              nouvelle fenetre de terminal
  msp navigateur <profil> [firefox|chrome|edge] [url]
  msp proxy  on [relais] | off | status | oublier
  msp tunnel on [relais] | off | status | oublier  (WSL)
  msp check [profil]
  msp status | etat
  msp ui [demarrage [off]]
  msp list | config | reglages | nettoyer [--oui] | maj | desinstaller | version

Modes : direct, vpn (appli Mullvad), proxy (tunnel msp), tunnel (strict, WSL)
"@
}

# ---------------------------------------------------------------- entree

$verb = if ($args.Count) { "$($args[0])" } else { 'aide' }
$rest = @($args | Select-Object -Skip 1 | ForEach-Object { "$_" })
$sub  = if ($rest.Count) { $rest[0] } else { '' }
switch ($verb) {
    'run'        { if (-not $rest.Count) { Stop-Msp 'usage : msp run <profil> [-- programme]' }; Invoke-Run $rest[0] @($rest | Select-Object -Skip 1) }
    'exec'       { if (-not $rest.Count) { Stop-Msp 'usage : msp exec <profil> -- commande' }; Invoke-Exec $rest[0] @($rest | Select-Object -Skip 1) }
    'terminal'   { $p = if ($rest.Count) { $rest[0] } else { 'proxy' }; Invoke-Terminal $p @($rest | Select-Object -Skip 1) }
    'navigateur' { $p = if ($rest.Count) { $rest[0] } else { 'proxy' }; Invoke-Navigateur $p @($rest | Select-Object -Skip 1) }
    'proxy'      { switch ($sub) {
                       { $_ -in 'on', 'activer' } { Start-Proxy "$($rest | Select-Object -Skip 1 -First 1)" }
                       { $_ -in 'off', 'couper' } { Stop-Proxy }
                       'oublier'                  { Remove-Proxy; Write-Info "proxy supprime." }
                       default { $e = Get-Etat; if ($e.proxy.actif) { "proxy : actif ($($e.proxy.relais))" } else { 'proxy : coupe' } }
                   } }
    'tunnel'     { $a = @('tunnel') + $rest; if (-not $rest.Count) { $a = @('tunnel', 'status') }
                   exit (Invoke-WslMsp $a -Compte:($sub -in 'on', 'activer')) }
    'check'      { $ok = $true
                   $list = if ($rest.Count) { @($rest[0]) } else { @((Get-Profils).Keys) }
                   foreach ($k in $list) { if (-not (Invoke-Check $k)) { $ok = $false } }
                   if (-not $ok) { exit 2 } }
    'status'     { Show-Status }
    'etat'       { Get-Etat | ConvertTo-Json -Depth 5 -Compress }
    'list'       { $p = Get-Profils; foreach ($k in $p.Keys) { "{0,-12} {1}" -f $k, $p[$k] } }
    'config'     { Initialize-Config; Start-Process notepad.exe $ConfFile }
    'reglages'   { Initialize-Config; Start-Process notepad.exe $RegFile }
    'nettoyer'   { Invoke-Nettoyer $rest }
    'tailscale'  { Set-TailscaleBypass; Write-Info "Tailscale hors du tunnel de l'appli : $((Get-TailscaleExes) -join ', ')" }
    'ui'         { Invoke-Ui $rest }
    'mcp'        { if ($sub -eq 'config') { Show-McpConfig } else { Start-McpServer } }
    'maj'        { Invoke-Maj }
    'desinstaller' { Invoke-Desinstaller }
    'version'    { "msp $MspVersion" }
    default      { Show-Aide }
}
