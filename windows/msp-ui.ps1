# msp : panneau colle a la fenetre de l'appli Mullvad (Windows).
#
# Un onglet noir est accroche au bord de la fenetre Mullvad. Un clic ouvre le
# panneau a cote. Les deux suivent la fenetre (deplacement, reduction, masquage
# dans la zone de notification) : ils sont declares fenetres "possedees" par
# Mullvad et ecoutent ses evenements. Un clic ne prend pas le focus a Mullvad.
# Une icone msp dans la zone de notification ouvre le panneau seul.
param([switch]$Seul)
$ErrorActionPreference = 'Stop'

$mutex = New-Object Threading.Mutex($false, 'Local\msp-ui')
if (-not $mutex.WaitOne(0)) { exit }

$MspCmd = Join-Path (Join-Path $env:LOCALAPPDATA 'msp\bin') 'msp.cmd'
if (-not (Test-Path $MspCmd)) { $MspCmd = Join-Path $PSScriptRoot 'msp.cmd' }

$cs = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace MspUi {

public static class Nat {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    public delegate void WinEventProc(IntPtr hook, uint ev, IntPtr hwnd, int idObj, int idChild, uint thread, uint time);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out RECT r, int size);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr64(IntPtr h, int i, IntPtr v);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern int SetWindowLong32(IntPtr h, int i, int v);
    [DllImport("user32.dll")] public static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc cb, uint pid, uint tid, uint flags);
    [DllImport("user32.dll")] public static extern bool UnhookWinEvent(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    public static void SetOwner(IntPtr h, IntPtr owner) {
        if (IntPtr.Size == 8) SetWindowLongPtr64(h, -8, owner); else SetWindowLong32(h, -8, owner.ToInt32());
    }
    public static IntPtr Owner(IntPtr h) { return GetWindow(h, 4); }
}

// fenetre sans bordure, hors barre des taches, qui ne prend pas le focus
public class DockForm : Form {
    public DockForm() {
        FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
        BackColor = Color.Black; DoubleBuffered = true; Text = "msp";
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x80;           // WS_EX_TOOLWINDOW
            cp.ExStyle |= 0x08000000;     // WS_EX_NOACTIVATE
            return cp;
        }
    }
}

public static class App {
    static string mspCmd;
    static float S = 1f;
    static Color cBg = Color.Black, cFg = Color.FromArgb(230, 230, 230), cDim = Color.FromArgb(128, 128, 128);
    static Color cLine = Color.FromArgb(48, 48, 48), cHover = Color.FromArgb(26, 26, 26), cOn = Color.FromArgb(68, 173, 77);
    static Font fBase, fBold, fUnder, fHead, fTitle, fMono;

    static Control ui;
    public static DockForm tab, panel;
    public static IntPtr mv = IntPtr.Zero;
    static bool open = false, seul = false, tabLeft = true, tabHover = false;
    static Nat.WinEventProc hookProc;
    static IntPtr hook1 = IntPtr.Zero, hook2 = IntPtr.Zero;
    static System.Windows.Forms.Timer timer;
    static NotifyIcon tray;

    static Dictionary<string, object> etat;
    static DateTime lastEtat = DateTime.MinValue;
    static bool etatBusy = false;
    static string selProfil = null;

    static FlowLayoutPanel body, profRow, actRow;
    static Label lblVer, lblApp, lblProxy, lblTun, lblChk, lblMsg;
    static Button btnProxy, btnTun;
    static ListBox list;
    static string profSig = "", actSig = "";

    static int Px(int v) { return (int)Math.Round(v * S); }

    public static void Run(string cmd, bool startSeul) {
        try { if (!Nat.SetProcessDpiAwarenessContext(new IntPtr(-4))) Nat.SetProcessDPIAware(); }
        catch { try { Nat.SetProcessDPIAware(); } catch { } }
        Application.EnableVisualStyles();
        mspCmd = cmd;
        using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) S = g.DpiX / 96f;
        fBase = new Font("Segoe UI", 9f); fBold = new Font("Segoe UI Semibold", 9f); fUnder = new Font("Segoe UI Semibold", 9f, FontStyle.Underline);
        fHead = new Font("Segoe UI Semibold", 7.5f); fTitle = new Font("Segoe UI Semibold", 11f); fMono = new Font("Consolas", 8f);
        ui = new Control(); ui.CreateControl();
        hookProc = new Nat.WinEventProc(OnWinEvent);
        BuildTray();
        timer = new System.Windows.Forms.Timer(); timer.Interval = 1000;
        timer.Tick += delegate {
            try { Discover(); Sync(); if (PanelShown() && (DateTime.Now - lastEtat).TotalSeconds > 6) RefreshEtat(); } catch { }
        };
        timer.Start();
        Discover(); Sync(); RefreshEtat();
        if (startSeul) ShowSeul();
        Application.Run();
        Unhook();
        tray.Visible = false;
    }

    // ------------------------------------------------------------ fenetre Mullvad

    static void Discover() {
        if (mv != IntPtr.Zero && Nat.IsWindow(mv)) return;
        mv = IntPtr.Zero;
        HashSet<uint> pids = new HashSet<uint>();
        foreach (Process p in Process.GetProcessesByName("Mullvad VPN")) { pids.Add((uint)p.Id); p.Dispose(); }
        if (pids.Count == 0) { Unhook(); return; }
        IntPtr found = IntPtr.Zero;
        Nat.EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint pid; Nat.GetWindowThreadProcessId(h, out pid);
            if (!pids.Contains(pid) || Nat.Owner(h) != IntPtr.Zero) return true;
            StringBuilder t = new StringBuilder(128); Nat.GetWindowText(h, t, 128);
            StringBuilder c = new StringBuilder(128); Nat.GetClassName(h, c, 128);
            if (t.ToString() != "Mullvad VPN" || !c.ToString().StartsWith("Chrome_WidgetWin")) return true;
            found = h; return false;
        }, IntPtr.Zero);
        if (found == IntPtr.Zero) return;
        mv = found;
        uint wpid; Nat.GetWindowThreadProcessId(mv, out wpid);
        Unhook();
        // EVENT_OBJECT_DESTROY..LOCATIONCHANGE et MINIMIZESTART..MINIMIZEEND, pour ce processus seulement
        hook1 = Nat.SetWinEventHook(0x8001, 0x800B, IntPtr.Zero, hookProc, wpid, 0, 0);
        hook2 = Nat.SetWinEventHook(0x0016, 0x0017, IntPtr.Zero, hookProc, wpid, 0, 0);
    }

    static void Unhook() {
        if (hook1 != IntPtr.Zero) { Nat.UnhookWinEvent(hook1); hook1 = IntPtr.Zero; }
        if (hook2 != IntPtr.Zero) { Nat.UnhookWinEvent(hook2); hook2 = IntPtr.Zero; }
    }

    static void OnWinEvent(IntPtr hook, uint ev, IntPtr hwnd, int idObj, int idChild, uint thread, uint time) {
        if (hwnd != mv || idObj != 0) return;
        try {
            if (ev == 0x8001) { mv = IntPtr.Zero; Unhook(); }
            Sync();
        } catch { }
    }

    static Nat.RECT MvBounds() {
        Nat.RECT r;
        if (Nat.DwmGetWindowAttribute(mv, 9, out r, Marshal.SizeOf(typeof(Nat.RECT))) != 0) Nat.GetWindowRect(mv, out r);
        return r;
    }

    // ------------------------------------------------------------ placement

    static bool PanelShown() { return panel != null && !panel.IsDisposed && panel.Visible; }

    // Windows detruit les fenetres possedees quand Mullvad se ferme : on les recree
    static void EnsureForms() {
        if (tab == null || tab.IsDisposed) tab = BuildTab();
        if (panel == null || panel.IsDisposed) { profSig = ""; actSig = ""; panel = BuildPanel(); }
    }

    static void Place(Form f, Rectangle b, IntPtr owner) {
        IntPtr h = f.Handle;
        if (Nat.Owner(h) != owner) Nat.SetOwner(h, owner);
        if (f.Bounds != b) f.Bounds = b;
        if (!f.Visible) f.Show();
    }

    public static void Sync() {
        if (seul) return;
        bool vis = mv != IntPtr.Zero && Nat.IsWindow(mv) && Nat.IsWindowVisible(mv) && !Nat.IsIconic(mv);
        if (!vis) {
            if (tab != null && !tab.IsDisposed && tab.Visible) tab.Hide();
            if (PanelShown()) panel.Hide();
            return;
        }
        EnsureForms();
        Nat.RECT r = MvBounds();
        Rectangle wa = Screen.FromRectangle(Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom)).WorkingArea;
        int tw = Px(18), th = Px(78), pw = panel.Width;
        tabLeft = r.Left - pw - tw >= wa.Left;
        int mh = r.Bottom - r.Top;
        if (open) {
            int ph = Math.Max(mh, ContentHeight());
            int py = Math.Max(wa.Top, Math.Min(r.Top, wa.Bottom - ph));
            int px = tabLeft ? r.Left - pw : r.Right;
            Place(panel, new Rectangle(px, py, pw, ph), mv);
            Place(tab, new Rectangle(tabLeft ? px - tw : px + pw, r.Top + Px(30), tw, th), mv);
        } else {
            if (PanelShown()) panel.Hide();
            Place(tab, new Rectangle(tabLeft ? r.Left - tw : r.Right, r.Top + Px(30), tw, th), mv);
        }
        tab.Invalidate();
    }

    static int ContentHeight() { return body.PreferredSize.Height + Px(26); }

    public static void Toggle() {
        open = !open;
        Sync();
        if (open) RefreshEtat();
    }

    static void ShowSeul() {
        EnsureForms();
        seul = true;
        if (tab.Visible) tab.Hide();
        Rectangle wa = Screen.PrimaryScreen.WorkingArea;
        int ph = ContentHeight();
        Place(panel, new Rectangle(wa.Right - panel.Width - Px(12), wa.Bottom - ph - Px(12), panel.Width, ph), IntPtr.Zero);
        RefreshEtat();
    }

    static void ClosePanel() {
        if (seul) { seul = false; panel.Hide(); }
        else open = false;
        Sync();
    }

    // ------------------------------------------------------------ onglet

    static DockForm BuildTab() {
        DockForm f = new DockForm();
        f.Cursor = Cursors.Hand;
        f.Paint += delegate(object s, PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            g.Clear(tabHover ? cHover : cBg);
            using (Pen p = new Pen(cLine)) g.DrawRectangle(p, 0, 0, f.Width - 1, f.Height - 1);
            // filet vert cote Mullvad si le proxy ou le tunnel est actif
            if (Actif("proxy") || Actif("tunnel")) {
                using (Pen p = new Pen(cOn, Px(2))) {
                    int x = tabLeft ? f.Width - Px(2) : Px(1);
                    g.DrawLine(p, x, Px(6), x, f.Height - Px(6));
                }
            }
            GraphicsState st = g.Save();
            g.TranslateTransform(f.Width / 2f, f.Height / 2f);
            g.RotateTransform(-90);
            string t = open ? "fermer" : "msp";
            SizeF sz = g.MeasureString(t, fHead);
            using (Brush b = new SolidBrush(cFg)) g.DrawString(t, fHead, b, -sz.Width / 2, -sz.Height / 2);
            g.Restore(st);
        };
        f.MouseEnter += delegate { tabHover = true; f.Invalidate(); };
        f.MouseLeave += delegate { tabHover = false; f.Invalidate(); };
        f.MouseDown += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) Toggle(); };
        return f;
    }

    // ------------------------------------------------------------ panneau

    static Label L(string t, Font f, Color c) {
        Label l = new Label(); l.Text = t; l.Font = f; l.ForeColor = c; l.BackColor = cBg; l.AutoSize = true;
        l.Margin = new Padding(0);
        return l;
    }

    static Label Fixed(string t, int w, Color c) {
        Label l = L(t, fBase, c); l.AutoSize = false; l.Width = Px(w); l.Height = Px(24);
        l.TextAlign = ContentAlignment.MiddleLeft; l.AutoEllipsis = true;
        return l;
    }

    static Button B(string t, EventHandler click) {
        Button b = new Button(); b.Text = t; b.Font = fBase; b.ForeColor = cFg; b.BackColor = cBg;
        b.FlatStyle = FlatStyle.Flat; b.FlatAppearance.BorderColor = cLine;
        b.FlatAppearance.MouseOverBackColor = cHover; b.FlatAppearance.MouseDownBackColor = cLine;
        b.AutoSize = true; b.AutoSizeMode = AutoSizeMode.GrowAndShrink; b.Cursor = Cursors.Hand;
        b.Padding = new Padding(Px(3), 0, Px(3), 0); b.Margin = new Padding(0, 0, Px(5), Px(5));
        b.MinimumSize = new Size(0, Px(25)); b.UseVisualStyleBackColor = false; b.TabStop = false;
        b.Click += click;
        return b;
    }

    static FlowLayoutPanel Row() {
        FlowLayoutPanel r = new FlowLayoutPanel(); r.FlowDirection = FlowDirection.LeftToRight; r.WrapContents = false;
        r.AutoSize = true; r.AutoSizeMode = AutoSizeMode.GrowAndShrink; r.BackColor = cBg; r.Margin = new Padding(0, 0, 0, Px(4));
        return r;
    }

    static void Section(string t) {
        Label l = L(t.ToUpperInvariant(), fHead, cDim); l.Margin = new Padding(0, Px(12), 0, Px(5));
        body.Controls.Add(l);
    }

    static DockForm BuildPanel() {
        DockForm f = new DockForm();
        f.Width = Px(330);
        f.Paint += delegate(object s, PaintEventArgs e) { using (Pen p = new Pen(cLine)) e.Graphics.DrawRectangle(p, 0, 0, f.Width - 1, f.Height - 1); };
        f.Resize += delegate { f.Invalidate(); };
        body = new FlowLayoutPanel();
        body.FlowDirection = FlowDirection.TopDown; body.WrapContents = false; body.AutoSize = true;
        body.AutoSizeMode = AutoSizeMode.GrowAndShrink; body.BackColor = cBg;
        body.Location = new Point(Px(14), Px(12));
        body.MaximumSize = new Size(f.Width - Px(28), 0);
        f.Controls.Add(body);
        int inner = f.Width - Px(28);

        // en-tete : titre, version, fermeture
        TableLayoutPanel hdr = new TableLayoutPanel(); hdr.ColumnCount = 2; hdr.RowCount = 1; hdr.BackColor = cBg;
        hdr.Width = inner; hdr.Height = Px(26); hdr.Margin = new Padding(0);
        hdr.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); hdr.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        FlowLayoutPanel t = Row(); t.Margin = new Padding(0);
        t.Controls.Add(L("msp", fTitle, cFg));
        lblVer = L("", fBase, cDim); lblVer.Margin = new Padding(Px(4), Px(4), 0, 0); t.Controls.Add(lblVer);
        hdr.Controls.Add(t, 0, 0);
        Label x = L(((char)0xD7).ToString(), fTitle, cDim); x.Cursor = Cursors.Hand;
        x.Click += delegate { ClosePanel(); };
        x.MouseEnter += delegate { x.ForeColor = cFg; }; x.MouseLeave += delegate { x.ForeColor = cDim; };
        hdr.Controls.Add(x, 1, 0);
        body.Controls.Add(hdr);

        Section("Sorties");
        FlowLayoutPanel r1 = Row(); r1.Controls.Add(Fixed("Appli Mullvad", 98, cDim)); lblApp = Fixed("", 190, cFg); r1.Controls.Add(lblApp); body.Controls.Add(r1);
        FlowLayoutPanel r2 = Row(); r2.Controls.Add(Fixed("Proxy", 98, cDim)); lblProxy = Fixed("", 136, cFg); r2.Controls.Add(lblProxy);
        btnProxy = B("Activer", delegate { Sortie("proxy"); }); btnProxy.Margin = new Padding(0); r2.Controls.Add(btnProxy); body.Controls.Add(r2);
        FlowLayoutPanel r3 = Row(); r3.Controls.Add(Fixed("Tunnel WSL", 98, cDim)); lblTun = Fixed("", 136, cFg); r3.Controls.Add(lblTun);
        btnTun = B("Activer", delegate { Sortie("tunnel"); }); btnTun.Margin = new Padding(0); r3.Controls.Add(btnTun); body.Controls.Add(r3);

        Section("Ouvrir dans");
        profRow = new FlowLayoutPanel(); profRow.FlowDirection = FlowDirection.LeftToRight; profRow.WrapContents = true;
        profRow.AutoSize = true; profRow.MaximumSize = new Size(inner, 0); profRow.BackColor = cBg; profRow.Margin = new Padding(0, 0, 0, Px(6));
        body.Controls.Add(profRow);
        actRow = new FlowLayoutPanel(); actRow.FlowDirection = FlowDirection.LeftToRight; actRow.WrapContents = true;
        actRow.AutoSize = true; actRow.MaximumSize = new Size(inner, 0); actRow.BackColor = cBg; actRow.Margin = new Padding(0);
        body.Controls.Add(actRow);

        Section("Exclusions de l'appli Mullvad");
        list = new ListBox(); list.BackColor = cBg; list.ForeColor = cFg; list.Font = fBase; list.BorderStyle = BorderStyle.None;
        list.Width = inner; list.Height = Px(64); list.IntegralHeight = false; list.Margin = new Padding(0, 0, 0, Px(6));
        body.Controls.Add(list);
        FlowLayoutPanel r4 = Row();
        r4.Controls.Add(B("Ajouter...", delegate { AjouterExclusion(); }));
        r4.Controls.Add(B("Retirer", delegate { RetirerExclusion(); }));
        body.Controls.Add(r4);

        Section("Verification");
        FlowLayoutPanel r5 = Row(); r5.Controls.Add(B("Verifier les sorties", delegate { Verifier(); })); body.Controls.Add(r5);
        lblChk = L("", fMono, cDim); lblChk.MaximumSize = new Size(inner, 0); body.Controls.Add(lblChk);
        lblMsg = L("", fBase, cDim); lblMsg.MaximumSize = new Size(inner, 0); lblMsg.Margin = new Padding(0, Px(6), 0, 0); body.Controls.Add(lblMsg);

        f.Height = body.PreferredSize.Height + Px(26);
        f.HandleCreated += delegate { Render(); };
        return f;
    }

    // ------------------------------------------------------------ etat

    static object Get(object o, params string[] path) {
        foreach (string k in path) {
            Dictionary<string, object> d = o as Dictionary<string, object>;
            if (d == null || !d.ContainsKey(k)) return null;
            o = d[k];
        }
        return o;
    }
    static string Str(object o, params string[] path) { object v = Get(o, path); return v == null ? "" : v.ToString(); }
    static bool Actif(string sortie) { object v = Get(etat, sortie, "actif"); return v is bool && (bool)v; }

    static void RefreshEtat() {
        if (etatBusy) return;
        etatBusy = true;
        RunMsp("etat", null, delegate(int code, string o, string e) {
            etatBusy = false; lastEtat = DateTime.Now;
            try { etat = new JavaScriptSerializer().DeserializeObject(o.Trim()) as Dictionary<string, object>; } catch { }
            Render();
        });
    }

    static void Render() {
        if (tab != null && !tab.IsDisposed) tab.Invalidate();
        if (panel == null || panel.IsDisposed || lblApp == null) return;
        if (etat == null) { lblApp.Text = "..."; return; }
        lblVer.Text = Str(etat, "version");
        string app = Str(etat, "appli", "etat");
        Dictionary<string, string> fr = new Dictionary<string, string>();
        fr["connected"] = "connectee"; fr["disconnected"] = "deconnectee"; fr["connecting"] = "connexion...";
        fr["disconnecting"] = "deconnexion..."; fr["absente"] = "non installee"; fr["error"] = "erreur";
        lblApp.Text = fr.ContainsKey(app) ? fr[app] : app;
        lblApp.ForeColor = app == "connected" ? cOn : cFg;
        bool p = Actif("proxy"), t = Actif("tunnel");
        lblProxy.Text = p ? "actif " + Str(etat, "proxy", "relais") : "coupe"; lblProxy.ForeColor = p ? cOn : cFg;
        btnProxy.Text = p ? "Couper" : "Activer";
        string wsl = Str(etat, "tunnel", "wsl");
        lblTun.Text = t ? "actif " + Str(etat, "tunnel", "relais") : (wsl == "absent" ? "WSL absent" : (wsl == "arrete" ? "coupe (WSL arrete)" : "coupe"));
        lblTun.ForeColor = t ? cOn : cFg;
        btnTun.Text = t ? "Couper" : "Activer"; btnTun.Enabled = wsl != "absent";

        // profils
        object[] profs = Get(etat, "profils") as object[];
        if (profs == null) profs = new object[0];
        StringBuilder sig = new StringBuilder();
        foreach (object o in profs) sig.Append(Str(o, "nom")).Append('=').Append(Str(o, "mode")).Append(';');
        if (selProfil == null && profs.Length > 0) selProfil = Str(profs[0], "nom");
        string ps = sig.ToString() + "|" + selProfil;
        if (ps != profSig) {
            profSig = ps;
            profRow.Controls.Clear();
            foreach (object o in profs) {
                string nom = Str(o, "nom");
                bool sel = nom == selProfil;
                Label l = L(nom, sel ? fUnder : fBase, sel ? cFg : cDim);
                l.Cursor = Cursors.Hand; l.Margin = new Padding(0, 0, Px(12), Px(2));
                l.Click += delegate { selProfil = nom; Render(); };
                profRow.Controls.Add(l);
            }
        }
        string mode = ModeOf(selProfil);
        object[] lanc = Get(etat, "lanceurs") as object[];
        if (lanc == null) lanc = new object[0];
        StringBuilder asig = new StringBuilder(selProfil + "|" + mode + "|");
        foreach (object o in lanc) asig.Append(Str(o, "nom")).Append(';');
        if (asig.ToString() != actSig) {
            actSig = asig.ToString();
            actRow.Controls.Clear();
            actRow.Controls.Add(B("Terminal", delegate { Ouvrir("terminal", null); }));
            if (mode != "tunnel") actRow.Controls.Add(B("Navigateur", delegate { Ouvrir("navigateur", null); }));
            foreach (object o in lanc) {
                string cmd = Str(o, "commande");
                actRow.Controls.Add(B(Str(o, "nom"), delegate { Ouvrir("terminal", cmd); }));
            }
        }

        object[] ex = Get(etat, "appli", "exclusions") as object[];
        object selEx = list.SelectedItem;
        list.BeginUpdate(); list.Items.Clear();
        if (ex != null) foreach (object o in ex) list.Items.Add(o.ToString());
        list.EndUpdate();
        if (selEx != null && list.Items.Contains(selEx)) list.SelectedItem = selEx;

        ResizePanel();
    }

    static void ResizePanel() {
        if (!PanelShown()) return;
        if (seul) {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            int ph = ContentHeight();
            panel.Bounds = new Rectangle(wa.Right - panel.Width - Px(12), wa.Bottom - ph - Px(12), panel.Width, ph);
        } else Sync();
    }

    static string ModeOf(string nom) {
        object[] profs = Get(etat, "profils") as object[];
        if (profs != null) foreach (object o in profs) if (Str(o, "nom") == nom) return Str(o, "mode");
        return "";
    }

    // ------------------------------------------------------------ actions

    static bool BesoinCompte(string mode) {
        object c = Get(etat, "compte");
        if (c is bool && (bool)c) return false;
        if (mode == "proxy") return !Actif("proxy");
        if (mode == "tunnel") return !Actif("tunnel");
        return false;
    }

    static void Sortie(string sortie) {
        if (Actif(sortie)) { Lancer(sortie + " off", null); return; }
        string acc = null;
        if (BesoinCompte(sortie)) { acc = DemanderCompte(); if (acc == null) return; }
        Lancer(sortie + " on", acc);
    }

    static void Ouvrir(string quoi, string cmd) {
        if (selProfil == null) return;
        string acc = null;
        if (BesoinCompte(ModeOf(selProfil))) { acc = DemanderCompte(); if (acc == null) return; }
        string a = quoi + " " + Q(selProfil);
        if (cmd != null) a += " -- " + cmd;
        Lancer(a, acc);
    }

    static string Q(string s) { return s.IndexOf(' ') >= 0 ? "\"" + s + "\"" : s; }

    static void Lancer(string args, string stdin) {
        lblMsg.Text = "msp " + args + "...";
        RunMsp(args, stdin, delegate(int code, string o, string e) {
            string[] lines = e.Trim().Split('\n');
            lblMsg.Text = code == 0 ? "" : lines[lines.Length - 1].Trim();
            RefreshEtat();
        });
    }

    static void Verifier() {
        lblChk.Text = "verification...";
        ResizePanel();
        RunMsp("check", null, delegate(int code, string o, string e) {
            lblChk.Text = (o.Trim() + (e.Trim().Length > 0 ? "\n" + e.Trim() : "")).Trim();
            ResizePanel();
        });
    }

    static string MullvadExe() {
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Mullvad VPN\resources\mullvad.exe");
    }

    static void AjouterExclusion() {
        using (OpenFileDialog d = new OpenFileDialog()) {
            d.Filter = "Programmes (*.exe)|*.exe";
            if (d.ShowDialog() != DialogResult.OK) return;
            RunExe(MullvadExe(), "split-tunnel app add \"" + d.FileName + "\"");
            RefreshEtat();
        }
    }

    static void RetirerExclusion() {
        if (list.SelectedItem == null) return;
        RunExe(MullvadExe(), "split-tunnel app remove \"" + list.SelectedItem + "\"");
        RefreshEtat();
    }

    static void RunExe(string exe, string args) {
        try {
            ProcessStartInfo psi = new ProcessStartInfo(exe, args); psi.UseShellExecute = false; psi.CreateNoWindow = true;
            using (Process p = Process.Start(psi)) p.WaitForExit(10000);
        } catch (Exception ex) { lblMsg.Text = ex.Message; }
    }

    static void RunMsp(string args, string stdin, Action<int, string, string> done) {
        ThreadPool.QueueUserWorkItem(delegate {
            int code = -1; string o = "", e = "";
            try {
                ProcessStartInfo psi = new ProcessStartInfo(mspCmd, args);
                psi.UseShellExecute = false; psi.CreateNoWindow = true;
                psi.RedirectStandardInput = true; psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
                psi.EnvironmentVariables["MSP_QUIET"] = "1"; psi.EnvironmentVariables["MSP_UTF8"] = "1";
                using (Process p = Process.Start(psi)) {
                    if (stdin != null) p.StandardInput.WriteLine(stdin);
                    p.StandardInput.Close();
                    string err = "";
                    Thread t = new Thread(delegate() { err = p.StandardError.ReadToEnd(); }); t.Start();
                    o = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(); t.Join();
                    e = err; code = p.ExitCode;
                }
            } catch (Exception ex) { e = ex.Message; }
            try { ui.BeginInvoke((MethodInvoker)delegate { try { done(code, o, e); } catch { } }); } catch { }
        });
    }

    static string DemanderCompte() {
        using (Form f = new Form()) {
            f.Text = "msp"; f.BackColor = cBg; f.ForeColor = cFg; f.FormBorderStyle = FormBorderStyle.FixedToolWindow;
            f.StartPosition = FormStartPosition.CenterScreen; f.ClientSize = new Size(Px(300), Px(104)); f.TopMost = true;
            Label l = L("Numero de compte Mullvad (non enregistre)", fBase, cFg); l.Location = new Point(Px(12), Px(12)); f.Controls.Add(l);
            TextBox t = new TextBox(); t.UseSystemPasswordChar = true; t.Location = new Point(Px(12), Px(36)); t.Width = Px(276);
            t.BackColor = cHover; t.ForeColor = cFg; t.BorderStyle = BorderStyle.FixedSingle; f.Controls.Add(t);
            Button ok = B("OK", delegate { f.DialogResult = DialogResult.OK; f.Close(); }); ok.Location = new Point(Px(12), Px(68));
            f.Controls.Add(ok); f.AcceptButton = ok;
            if (f.ShowDialog() != DialogResult.OK) return null;
            string acc = new string(Array.FindAll(t.Text.ToCharArray(), char.IsDigit));
            return acc.Length >= 12 ? acc : null;
        }
    }

    // ------------------------------------------------------------ zone de notification

    static void BuildTray() {
        tray = new NotifyIcon();
        Bitmap bmp = new Bitmap(16, 16);
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.Clear(cBg); g.TextRenderingHint = TextRenderingHint.SingleBitPerPixelGridFit;
            using (Font f = new Font("Segoe UI Semibold", 9f, GraphicsUnit.Pixel)) using (Brush b = new SolidBrush(cFg))
                g.DrawString("m", f, b, 1, 1);
        }
        tray.Icon = Icon.FromHandle(bmp.GetHicon());
        tray.Text = "msp";
        ContextMenuStrip m = new ContextMenuStrip();
        m.Items.Add("Ouvrir", null, delegate { ShowSeul(); });
        m.Items.Add("Quitter", null, delegate { tray.Visible = false; Application.Exit(); });
        tray.ContextMenuStrip = m;
        tray.MouseClick += delegate(object s, MouseEventArgs e) {
            if (e.Button != MouseButtons.Left) return;
            if (seul && PanelShown()) ClosePanel(); else ShowSeul();
        };
        tray.Visible = true;
    }
}
}
'@

Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.Web.Extensions
[MspUi.App]::Run($MspCmd, [bool]$Seul)
$mutex.ReleaseMutex()
