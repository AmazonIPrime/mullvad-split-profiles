# msp : panneau noir colle a la fenetre de l'appli Mullvad (Windows).
# Lance par 'msp ui'. Une icone dans la zone de notification l'ouvre aussi seul.

param([switch]$Seul)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class MspWin {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@
[void][MspWin]::SetProcessDPIAware()
$g0 = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $S = $g0.DpiX / 96; $g0.Dispose()
function Get-Px([int]$v) { return [int]($v * $S) }
[Windows.Forms.Application]::EnableVisualStyles()

# une seule instance
$mutex = New-Object Threading.Mutex($false, 'Local\msp-ui')
if (-not $mutex.WaitOne(0)) { exit }

$MspCmd = Join-Path (Join-Path $env:LOCALAPPDATA 'msp\bin') 'msp.cmd'
if (-not (Test-Path $MspCmd)) { $MspCmd = Join-Path $PSScriptRoot 'msp.cmd' }
$MullvadExe = Join-Path $env:ProgramFiles 'Mullvad VPN\resources\mullvad.exe'

# ---------------------------------------------------------------- style

$cBg    = [Drawing.Color]::FromArgb(0, 0, 0)
$cFg    = [Drawing.Color]::FromArgb(230, 230, 230)
$cDim   = [Drawing.Color]::FromArgb(130, 130, 130)
$cLine  = [Drawing.Color]::FromArgb(45, 45, 45)
$cHover = [Drawing.Color]::FromArgb(28, 28, 28)
$cOn    = [Drawing.Color]::FromArgb(68, 173, 77)
$cOff   = [Drawing.Color]::FromArgb(227, 64, 57)
$fBase  = New-Object Drawing.Font('Segoe UI', 9)
$fHead  = New-Object Drawing.Font('Segoe UI Semibold', 8)
$fTitle = New-Object Drawing.Font('Segoe UI Semibold', 11)
$W = Get-Px 340

function New-Label([string]$t, $font = $fBase, $color = $cFg) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $t; $l.Font = $font; $l.ForeColor = $color; $l.BackColor = $cBg; $l.AutoSize = $true
    return $l
}

function New-Btn([string]$t, [scriptblock]$onClick) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $t; $b.Font = $fBase; $b.ForeColor = $cFg; $b.BackColor = $cBg
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderColor = $cLine; $b.FlatAppearance.MouseOverBackColor = $cHover
    $b.FlatAppearance.MouseDownBackColor = $cLine; $b.Cursor = 'Hand'; $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'
    $b.Padding = New-Object Windows.Forms.Padding(2, 0, 2, 0); $b.Margin = New-Object Windows.Forms.Padding(0, 0, 4, 0); $b.MinimumSize = New-Object Drawing.Size(0, (Get-Px 24))
    $b.Add_Click($onClick)
    return $b
}

function New-Row {
    $r = New-Object Windows.Forms.FlowLayoutPanel
    $r.FlowDirection = 'LeftToRight'; $r.WrapContents = $false; $r.AutoSize = $true; $r.BackColor = $cBg
    $r.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
    return $r
}

# ---------------------------------------------------------------- fenetre

$form = New-Object Windows.Forms.Form
$form.FormBorderStyle = 'None'; $form.BackColor = $cBg; $form.ForeColor = $cFg
$form.ShowInTaskbar = $false; $form.TopMost = $true; $form.StartPosition = 'Manual'
$form.Text = 'msp'
$form.Padding = New-Object Windows.Forms.Padding(14, 12, 14, 12)
$form.Add_Paint({ param($s, $e) $e.Graphics.DrawRectangle((New-Object Drawing.Pen($cLine)), 0, 0, $s.Width - 1, $s.Height - 1) })

$main = New-Object Windows.Forms.FlowLayoutPanel
$main.FlowDirection = 'TopDown'; $main.WrapContents = $false; $main.AutoSize = $true; $main.AutoSizeMode = 'GrowAndShrink'; $main.BackColor = $cBg
$main.MinimumSize = New-Object Drawing.Size(($W - (Get-Px 28)), 0)
$form.AutoSize = $true; $form.AutoSizeMode = 'GrowAndShrink'
$main.Location = New-Object Drawing.Point((Get-Px 14), (Get-Px 12))
$form.Controls.Add($main)

$hdr = New-Row
$hdr.Controls.Add((New-Label 'msp' $fTitle))
$lblVer = New-Label '' $fBase $cDim; $lblVer.Margin = New-Object Windows.Forms.Padding(4, 4, 0, 0)
$hdr.Controls.Add($lblVer)
$main.Controls.Add($hdr)

function Add-Section([string]$t) {
    $l = New-Label $t.ToUpper() $fHead $cDim
    $l.Margin = New-Object Windows.Forms.Padding(0, 10, 0, 4)
    $main.Controls.Add($l)
}

# --- sorties
function New-Fixed([string]$t, [int]$w, $color = $cDim) {
    $l = New-Label $t $fBase $color; $l.AutoSize = $false; $l.Width = $w; $l.Height = (Get-Px 24)
    $l.TextAlign = 'MiddleLeft'; $l.AutoEllipsis = $true
    return $l
}
Add-Section 'Sorties'
$rowApp = New-Row; $lblApp = New-Fixed '' (Get-Px 200) $cFg
$rowApp.Controls.Add((New-Fixed 'Appli Mullvad' (Get-Px 96))); $rowApp.Controls.Add($lblApp); $main.Controls.Add($rowApp)

$rowProxy = New-Row; $lblProxy = New-Fixed '' (Get-Px 140) $cFg
$btnProxy = New-Btn 'Activer' { if ($script:etat.proxy.actif) { Invoke-Msp @('proxy', 'off') } else { Invoke-Msp @('proxy', 'on') -Compte } }
$rowProxy.Controls.Add((New-Fixed 'Proxy' (Get-Px 96))); $rowProxy.Controls.Add($lblProxy); $rowProxy.Controls.Add($btnProxy); $main.Controls.Add($rowProxy)

$rowTun = New-Row; $lblTun = New-Fixed '' (Get-Px 140) $cFg
$btnTun = New-Btn 'Activer' { if ($script:etat.tunnel.actif) { Invoke-Msp @('tunnel', 'off') } else { Invoke-Msp @('tunnel', 'on') -Compte } }
$rowTun.Controls.Add((New-Fixed 'Tunnel WSL' (Get-Px 96))); $rowTun.Controls.Add($lblTun); $rowTun.Controls.Add($btnTun); $main.Controls.Add($rowTun)

# --- profils
Add-Section 'Ouvrir'
$profilsPanel = New-Object Windows.Forms.FlowLayoutPanel
$profilsPanel.FlowDirection = 'TopDown'; $profilsPanel.WrapContents = $false; $profilsPanel.AutoSize = $true; $profilsPanel.BackColor = $cBg
$main.Controls.Add($profilsPanel)
$script:profilsSig = ''

function Update-Profils($profils) {
    $sig = ($profils | ForEach-Object { "$($_.nom)=$($_.mode)" }) -join ';'
    if ($sig -eq $script:profilsSig) { return }
    $script:profilsSig = $sig
    $profilsPanel.Controls.Clear()
    foreach ($p in $profils) {
        $nom = $p.nom; $mode = $p.mode
        $r = New-Row; $r.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
        $n = New-Fixed $nom (Get-Px 64) $cFg
        $tip = New-Object Windows.Forms.ToolTip; $tip.SetToolTip($n, "mode $mode")
        $r.Controls.Add($n)
        $r.Controls.Add((New-Btn 'Terminal' ([scriptblock]::Create("Invoke-Msp @('terminal', '$nom') -Compte"))))
        $r.Controls.Add((New-Btn 'Claude' ([scriptblock]::Create("Invoke-Msp @('terminal', '$nom', '--', 'claude') -Compte"))))
        if ($mode -ne 'tunnel') { $r.Controls.Add((New-Btn 'Navigateur' ([scriptblock]::Create("Invoke-Msp @('navigateur', '$nom') -Compte")))) }
        $profilsPanel.Controls.Add($r)
    }
}

# --- exclusions de l'appli
Add-Section 'Exclusions de l''appli Mullvad'
$list = New-Object Windows.Forms.ListBox
$list.BackColor = $cBg; $list.ForeColor = $cFg; $list.Font = $fBase; $list.BorderStyle = 'None'
$list.Width = $W - (Get-Px 30); $list.Height = (Get-Px 76); $list.HorizontalScrollbar = $false
$main.Controls.Add($list)
$rowEx = New-Row
$rowEx.Controls.Add((New-Btn 'Ajouter...' {
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Filter = 'Programmes (*.exe)|*.exe'
    if ($d.ShowDialog($form) -eq 'OK') { & $MullvadExe split-tunnel app add $d.FileName | Out-Null; Update-Etat }
}))
$rowEx.Controls.Add((New-Btn 'Retirer' {
    if ($list.SelectedItem) { & $MullvadExe split-tunnel app remove "$($list.SelectedItem)" | Out-Null; Update-Etat }
}))
$main.Controls.Add($rowEx)

# --- verification
Add-Section 'Verification'
$rowChk = New-Row
$rowChk.Controls.Add((New-Btn 'Verifier les sorties' { Start-Check }))
$main.Controls.Add($rowChk)
$lblChk = New-Label '' $fBase $cDim
$lblChk.Font = New-Object Drawing.Font('Consolas', 8)
$main.Controls.Add($lblChk)
$lblMsg = New-Label '' $fBase $cDim
$lblMsg.MaximumSize = New-Object Drawing.Size(($W - (Get-Px 30)), 0)
$main.Controls.Add($lblMsg)

# ---------------------------------------------------------------- actions

$sync = [hashtable]::Synchronized(@{ etat = $null; stamp = 0; busy = $false; check = $null; checkStamp = 0 })
$script:etat = $null
$script:seen = 0; $script:seenChk = 0

function Update-Etat {
    if ($sync.busy) { return }
    $sync.busy = $true
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($cmd, $sync)
        try { $o = & $cmd etat 2>$null; $sync.etat = ($o -join '') } catch { }
        $sync.stamp++; $sync.busy = $false
    }).AddArgument($MspCmd).AddArgument($sync)
    [void]$ps.BeginInvoke()
}

function Start-Check {
    $lblChk.Text = 'verification...'
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($cmd, $sync)
        $env:MSP_QUIET = '1'
        try { $o = & $cmd check 2>&1 | ForEach-Object { "$_" }; $sync.check = ($o -join "`n") } catch { $sync.check = "$_" }
        $sync.checkStamp++
    }).AddArgument($MspCmd).AddArgument($sync)
    [void]$ps.BeginInvoke()
}

function Get-AccountIfNeeded {
    # l'appli Mullvad connectee a un compte fournit le numero ; sinon on le demande
    $l = & $MullvadExe account get 2>$null | Where-Object { $_ -match 'Mullvad account:\s*\d' }
    if ($l) { return $null }
    $f = New-Object Windows.Forms.Form
    $f.Text = 'msp'; $f.BackColor = $cBg; $f.ForeColor = $cFg; $f.FormBorderStyle = 'FixedToolWindow'
    $f.StartPosition = 'CenterScreen'; $f.Width = 320; $f.Height = 150; $f.TopMost = $true
    $l1 = New-Label 'Numero de compte Mullvad (non enregistre)'; $l1.Location = '12,12'; $f.Controls.Add($l1)
    $t = New-Object Windows.Forms.TextBox; $t.UseSystemPasswordChar = $true; $t.Location = '12,36'; $t.Width = 280
    $t.BackColor = $cHover; $t.ForeColor = $cFg; $t.BorderStyle = 'FixedSingle'; $f.Controls.Add($t)
    $ok = New-Btn 'OK' { $f.DialogResult = 'OK'; $f.Close() }; $ok.Location = '12,68'; $f.Controls.Add($ok); $f.AcceptButton = $ok
    if ($f.ShowDialog() -eq 'OK') { return ($t.Text -replace '\D', '') }
    return ''
}

function Invoke-Msp([string[]]$a, [switch]$Compte) {
    $acc = $null
    if ($Compte) { $acc = Get-AccountIfNeeded; if ($acc -eq '') { return } }
    $lblMsg.Text = "msp $($a -join ' ')..."
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $MspCmd
    $psi.Arguments = ($a | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    if ($acc) { $p.StandardInput.WriteLine($acc) }
    $p.StandardInput.Close()
    $script:lastProc = $p
}

# ---------------------------------------------------------------- rendu

function Show-Etat {
    $e = $script:etat
    if (-not $e) { return }
    $lblVer.Text = $e.version
    $app = $e.appli.etat
    $lblApp.Text = @{ connected = 'connectee'; disconnected = 'deconnectee'; connecting = 'connexion...'; absente = 'absente' }[$app]
    if (-not $lblApp.Text) { $lblApp.Text = $app }
    $lblApp.ForeColor = if ($app -eq 'connected') { $cOn } else { $cFg }
    if ($e.proxy.actif) { $lblProxy.Text = "actif $($e.proxy.relais)"; $lblProxy.ForeColor = $cOn; $btnProxy.Text = 'Couper' }
    else { $lblProxy.Text = 'coupe'; $lblProxy.ForeColor = $cFg; $btnProxy.Text = 'Activer' }
    if ($e.tunnel.actif) { $lblTun.Text = "actif $($e.tunnel.relais)"; $lblTun.ForeColor = $cOn; $btnTun.Text = 'Couper' }
    else { $lblTun.Text = "coupe ($($e.tunnel.distro))"; $lblTun.ForeColor = $cFg; $btnTun.Text = 'Activer' }
    Update-Profils $e.profils
    $sel = $list.SelectedItem
    $list.BeginUpdate(); $list.Items.Clear()
    foreach ($x in $e.appli.exclusions) { [void]$list.Items.Add($x) }
    $list.EndUpdate()
    if ($sel -and $list.Items.Contains($sel)) { $list.SelectedItem = $sel }
}

# ---------------------------------------------------------------- placement

function Get-MullvadWindow {
    $p = Get-Process 'Mullvad VPN' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    if (-not $p) { return $null }
    $h = $p.MainWindowHandle
    if (-not [MspWin]::IsWindowVisible($h) -or [MspWin]::IsIconic($h)) { return $null }
    $fg = [MspWin]::GetForegroundWindow()
    if ($fg -ne $h -and $fg -ne $form.Handle) { return $null }
    $r = New-Object MspWin+RECT
    [void][MspWin]::GetWindowRect($h, [ref]$r)
    return $r
}

$script:mode = 'auto'       # auto = suit Mullvad ; seul = ouvert depuis l'icone
$script:lostAt = $null

function Set-Docked($r) {
    $scr = [Windows.Forms.Screen]::FromPoint((New-Object Drawing.Point($r.Left, $r.Top))).WorkingArea
    $x = if ($r.Left - $form.Width - 6 -ge $scr.Left) { $r.Left - $form.Width - 6 } else { $r.Right + 6 }
    $y = [Math]::Max($scr.Top, [Math]::Min($r.Top, $scr.Bottom - $form.Height))
    $form.Location = New-Object Drawing.Point($x, $y)
}

function Set-Standalone {
    $scr = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = New-Object Drawing.Point(($scr.Right - $form.Width - 12), ($scr.Bottom - $form.Height - 12))
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 300
$tick = 0
$timer.Add_Tick({
    $script:tick++
    if ($sync.stamp -ne $script:seen) {
        $script:seen = $sync.stamp
        try { $script:etat = $sync.etat | ConvertFrom-Json; Show-Etat } catch { }
    }
    if ($sync.checkStamp -ne $script:seenChk) { $script:seenChk = $sync.checkStamp; $lblChk.Text = $sync.check }
    if ($script:lastProc -and $script:lastProc.HasExited) {
        $err = $script:lastProc.StandardError.ReadToEnd().Trim()
        $lblMsg.Text = if ($script:lastProc.ExitCode) { ($err -split "`n" | Select-Object -Last 1) } else { '' }
        $script:lastProc = $null
        Update-Etat
    }

    $r = Get-MullvadWindow
    if ($r) {
        $script:lostAt = $null
        if ($script:mode -eq 'auto') {
            Set-Docked $r
            if (-not $form.Visible) { $form.Show(); Update-Etat }
        }
    } elseif ($form.Visible -and $script:mode -eq 'auto') {
        # l'appli Mullvad se cache quand on clique ailleurs : on reste tant que le panneau a le focus
        if ($form.ContainsFocus -or $form.Bounds.Contains([Windows.Forms.Cursor]::Position)) { $script:lostAt = $null }
        elseif (-not $script:lostAt) { $script:lostAt = Get-Date }
        elseif (((Get-Date) - $script:lostAt).TotalMilliseconds -gt 1200) { $form.Hide(); $script:lostAt = $null }
    }
    if ($form.Visible -and ($script:tick % 17 -eq 0)) { Update-Etat }
})

# ---------------------------------------------------------------- icone

$icon = New-Object Windows.Forms.NotifyIcon
$bmp = New-Object Drawing.Bitmap 16, 16
$g = [Drawing.Graphics]::FromImage($bmp); $g.Clear($cBg)
$g.DrawString('m', (New-Object Drawing.Font('Segoe UI Semibold', 9)), (New-Object Drawing.SolidBrush($cFg)), -1, -1); $g.Dispose()
$icon.Icon = [Drawing.Icon]::FromHandle($bmp.GetHicon())
$icon.Text = 'msp'
$icon.Visible = $true
$menu = New-Object Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Ouvrir', $null, { $script:mode = 'seul'; Set-Standalone; $form.Show(); $form.Activate(); Update-Etat })
[void]$menu.Items.Add('Quitter', $null, { $icon.Visible = $false; $form.Close(); [Windows.Forms.Application]::Exit() })
$icon.ContextMenuStrip = $menu
$icon.Add_MouseClick({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    if ($form.Visible -and $script:mode -eq 'seul') { $form.Hide(); $script:mode = 'auto' }
    else { $script:mode = 'seul'; Set-Standalone; $form.Show(); $form.Activate(); Update-Etat }
})
$script:activated = $false
$form.Add_SizeChanged({ $form.Invalidate(); if ($script:mode -eq 'seul') { Set-Standalone } })
$form.Add_Activated({ $script:activated = $true })
$form.Add_Deactivate({ if ($script:mode -eq 'seul' -and $script:activated) { $form.Hide(); $script:mode = 'auto'; $script:activated = $false } })
$form.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Escape') { $form.Hide(); $script:mode = 'auto' } })
$form.KeyPreview = $true

Update-Etat
$timer.Start()
if ($Seul) { $script:mode = 'seul'; $form.Show(); Set-Standalone; $form.Activate() }
[Windows.Forms.Application]::Run()
$icon.Dispose()
$mutex.ReleaseMutex()
