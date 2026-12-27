using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using CreaIsland.Native;

namespace CreaIsland.UI
{
    /// <summary>Icono y menu de la bandeja del sistema.</summary>
    internal sealed class TrayMenu : IDisposable
    {
        private static readonly Color Back = Color.FromArgb(24, 26, 32);
        private readonly NotifyIcon _tray = new NotifyIcon();
        private readonly ContextMenuStrip _menu = new ContextMenuStrip { BackColor = Back, ForeColor = Color.White, ShowImageMargin = false };
        private readonly Icon _playing = CreateIcon(true), _paused = CreateIcon(false);
        private readonly ToolStripMenuItem _track, _ai, _play, _toggle, _top, _onlineArt;
        private readonly List<ToolStripMenuItem> _sizes = new List<ToolStripMenuItem>();

        public event Action PlayPause, Next, Previous, ToggleIsland, ToggleAlwaysVisible, ToggleOnlineArt, Center, RefreshAi, ConnectClaude, Support, AllowFps, Exit;
        public event Action<double> ScaleSelected;

        public TrayMenu()
        {
            _menu.Renderer = new DarkRenderer();
            _track = Item(Lang.T("Sin reproducción", "Nothing playing"), null);
            _track.Enabled = false;
            _ai = Item(Lang.T("IA: ", "AI: ") + "Gemini -- | Claude --", null);
            _ai.Enabled = false;
            _menu.Items.Add(new ToolStripSeparator());
            _play = Item(Lang.T("Reproducir / Pausar", "Play / Pause"), () => PlayPause());
            Item(Lang.T("Siguiente", "Next"), () => Next());
            Item(Lang.T("Anterior", "Previous"), () => Previous());
            _menu.Items.Add(new ToolStripSeparator());
            _toggle = Item(Lang.T("Ocultar CreaIsland", "Hide CreaIsland"), () => ToggleIsland());
            _top = Item("", () => ToggleAlwaysVisible());
            var size = Item(Lang.T("Tamaño de la isla", "Island size"), null);
            size.DropDown.BackColor = Back;
            size.DropDown.ForeColor = Color.White;
            AddSize(size, Lang.T("Compacto (85%)", "Compact (85%)"), 0.85);
            AddSize(size, "Normal (100%)", 1.0);
            AddSize(size, Lang.T("Grande (115%)", "Large (115%)"), 1.15);
            AddSize(size, Lang.T("Extra grande (130%)", "Extra large (130%)"), 1.30);
            Item(Lang.T("Centrar arriba", "Center at top"), () => Center());
            Item(Lang.T("Actualizar cuotas de IA ahora", "Refresh AI usage now"), () => RefreshAi());
            Item(Lang.T("Conectar uso de Claude en vivo", "Connect live Claude usage"), () => ConnectClaude());
            _onlineArt = Item("", () => ToggleOnlineArt());
            _menu.Items.Add(new ToolStripSeparator());
            if (StorePackage.Active)
            {
                if (!StorePackage.CanMeasureFps()) Item(Lang.T("Mostrar FPS en juegos...", "Show FPS in games..."), () => AllowFps());
            }
            else Item(Lang.T("Apoyar CreaIsland \u2665", "Support CreaIsland \u2665"), () => Support());
            Item(Lang.T("Salir", "Exit"), () => Exit());

            _tray.ContextMenuStrip = _menu;
            _tray.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) ToggleIsland(); };
            SetTrack(null, null, false);
            _tray.Visible = true;
        }

        private ToolStripMenuItem Item(string text, Action click)
        {
            var i = new ToolStripMenuItem(text);
            if (click != null) i.Click += (s, e) => click();
            _menu.Items.Add(i);
            return i;
        }

        private void AddSize(ToolStripMenuItem parent, string text, double scale)
        {
            var i = new ToolStripMenuItem(text) { Tag = scale };
            i.Click += (s, e) => ScaleSelected(scale);
            parent.DropDownItems.Add(i);
            _sizes.Add(i);
        }

        public void SetTrack(string title, string artist, bool playing)
        {
            _tray.Icon = playing ? _playing : _paused;
            if (title == null)
            {
                _track.Text = Lang.T("Sin reproducción", "Nothing playing");
                _play.Text = Lang.T("Reproducir / Pausar", "Play / Pause");
                _tray.Text = "CreaIsland \u2014 " + Lang.T("Sin reproducción", "Nothing playing");
                return;
            }
            _track.Text = Truncate(title + " \u2014 " + artist, 48).Replace("&", "&&");
            _play.Text = playing ? Lang.T("Pausar", "Pause") : Lang.T("Reproducir", "Play");
            _tray.Text = Truncate("CreaIsland: " + title + " - " + artist, 63);
        }

        public void SetAiSummary(string text) { _ai.Text = text; }
        public void SetHidden(bool hidden) { _toggle.Text = hidden ? Lang.T("Mostrar CreaIsland", "Show CreaIsland") : Lang.T("Ocultar CreaIsland", "Hide CreaIsland"); }
        public void SetAlwaysVisible(string label, bool on) { _top.Text = label; _top.Checked = on; }
        public void SetOnlineArt(bool on) { _onlineArt.Text = on ? Lang.T("Carátulas de internet: activado", "Online album art: on") : Lang.T("Carátulas de internet: desactivado", "Online album art: off"); }
        public void SetScale(double scale) { foreach (var i in _sizes) i.Checked = Math.Abs((double)i.Tag - scale) < 0.01; }

        internal static string Truncate(string text, int max)
        {
            string s = text.Replace('\r', ' ').Replace('\n', ' ').Trim();
            return s.Length <= max ? s : s.Substring(0, max - 3) + "...";
        }

        private static Icon CreateIcon(bool playing)
        {
            using (var bmp = new Bitmap(32, 32))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                using (var png = typeof(TrayMenu).Assembly.GetManifestResourceStream("tray.png"))
                using (var panda = Image.FromStream(png))
                using (var back = new SolidBrush(Color.FromArgb(15, 17, 21)))
                using (var dot = new SolidBrush(Color.FromArgb(0, 255, 145)))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.Clear(Color.Transparent);
                    g.DrawImage(panda, 0, 0, 32, 32);
                    if (playing) // punto verde: hay musica sonando
                    {
                        g.FillEllipse(back, 19.5f, 19.5f, 12.5f, 12.5f);
                        g.FillEllipse(dot, 21.5f, 21.5f, 8.5f, 8.5f);
                    }
                }
                IntPtr h = bmp.GetHicon();
                try { using (Icon tmp = Icon.FromHandle(h)) return (Icon)tmp.Clone(); }
                finally { DestroyIcon(h); }
            }
        }

        /// <summary>Menu oscuro: el resaltado por defecto es claro y no deja leer el texto blanco.</summary>
        private sealed class DarkRenderer : ToolStripProfessionalRenderer
        {
            public DarkRenderer() : base(new DarkColors()) { RoundedEdges = false; }

            protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
            {
                e.ArrowColor = Color.White;
                base.OnRenderArrow(e);
            }
        }

        private sealed class DarkColors : ProfessionalColorTable
        {
            private static readonly Color Hover = Color.FromArgb(48, 51, 60), Line = Color.FromArgb(52, 55, 64);
            public override Color MenuItemSelected { get { return Hover; } }
            public override Color MenuItemBorder { get { return Hover; } }
            public override Color MenuBorder { get { return Line; } }
            public override Color ToolStripDropDownBackground { get { return Back; } }
            public override Color SeparatorDark { get { return Line; } }
            public override Color SeparatorLight { get { return Back; } }
        }

        [DllImport("user32.dll")]
        private static extern bool DestroyIcon(IntPtr handle);

        public void Dispose()
        {
            _tray.Visible = false;
            _tray.Dispose();
            _menu.Dispose();
            _playing.Dispose();
            _paused.Dispose();
        }
    }
}
