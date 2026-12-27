using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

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

        public event Action PlayPause, Next, Previous, ToggleIsland, ToggleAlwaysVisible, ToggleOnlineArt, Center, RefreshAi, Exit;
        public event Action<double> ScaleSelected;

        public TrayMenu()
        {
            _menu.Renderer = new DarkRenderer();
            _track = Item("Sin reproduccion", null);
            _track.Enabled = false;
            _ai = Item("IA: Gemini -- | Claude --", null);
            _ai.Enabled = false;
            _menu.Items.Add(new ToolStripSeparator());
            _play = Item("Play / Pausa", () => PlayPause());
            Item("Siguiente", () => Next());
            Item("Anterior", () => Previous());
            _menu.Items.Add(new ToolStripSeparator());
            _toggle = Item("Ocultar CreaIsland", () => ToggleIsland());
            _top = Item("", () => ToggleAlwaysVisible());
            var size = Item("Tama\u00F1o de la isla", null);
            size.DropDown.BackColor = Back;
            size.DropDown.ForeColor = Color.White;
            AddSize(size, "Compacto (85%)", 0.85);
            AddSize(size, "Normal (100%)", 1.0);
            AddSize(size, "Grande (115%)", 1.15);
            AddSize(size, "Extra Grande (130%)", 1.30);
            Item("Centrar arriba", () => Center());
            Item("Actualizar cuotas IA ahora", () => RefreshAi());
            _onlineArt = Item("", () => ToggleOnlineArt());
            _menu.Items.Add(new ToolStripSeparator());
            Item("Salir", () => Exit());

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
                _track.Text = "Sin reproduccion";
                _play.Text = "Play / Pausa";
                _tray.Text = "CreaIsland \u2014 Sin reproduccion";
                return;
            }
            _track.Text = Truncate(title + " \u2014 " + artist, 48).Replace("&", "&&");
            _play.Text = playing ? "Pausar" : "Reproducir";
            _tray.Text = Truncate("CreaIsland: " + title + " - " + artist, 63);
        }

        public void SetAiSummary(string text) { _ai.Text = text; }
        public void SetHidden(bool hidden) { _toggle.Text = hidden ? "Mostrar CreaIsland" : "Ocultar CreaIsland"; }
        public void SetAlwaysVisible(string label, bool on) { _top.Text = label; _top.Checked = on; }
        public void SetOnlineArt(bool on) { _onlineArt.Text = "Caratulas de internet: " + (on ? "Activado" : "Desactivado"); }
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
                using (var pill = new GraphicsPath())
                using (var bg = new SolidBrush(Color.FromArgb(15, 17, 21)))
                using (var border = new Pen(Color.FromArgb(145, 255, 255, 255), 1.15f))
                using (var c = new Pen(Color.FromArgb(248, 250, 252), 2.3f) { StartCap = LineCap.Round, EndCap = LineCap.Round })
                using (var dot = new SolidBrush(playing ? Color.FromArgb(29, 185, 84) : Color.FromArgb(56, 189, 248)))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.Clear(Color.Transparent);
                    pill.AddArc(1.5f, 6.5f, 19, 19, 90, 180);
                    pill.AddArc(11.5f, 6.5f, 19, 19, 270, 180);
                    pill.CloseFigure();
                    g.FillPath(bg, pill);
                    g.DrawPath(border, pill);
                    g.DrawArc(c, 7.2f, 11f, 10f, 10f, 45f, 270f);
                    g.FillEllipse(dot, 20.4f, 13.6f, 4.8f, 4.8f);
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
