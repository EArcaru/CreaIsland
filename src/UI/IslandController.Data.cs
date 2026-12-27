using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using CreaIsland.Services;

namespace CreaIsland.UI
{
    /// <summary>Pinta sistema, cuotas de IA, Bluetooth y volumen.</summary>
    internal sealed partial class IslandController
    {
        private TextBlock _cCpu, _cRam, _cGpu, _cFps, _network, _cpuNote, _ramNote, _gpuNote, _cGemPct, _cCldPct, _cBtPct, _btCountText, _volPct;
        private FrameworkElement _fpsGroup, _aiPill, _gemGroup, _cldGroup, _aiSep, _aiGrid, _volOverlay, _btCard, _sysCard;
        private ColumnDefinition _gemCol, _aiGap, _cldCol;
        private Border _btPill, _volBar;
        private Path _btIcon;
        private Panel _btList;
        private Gauge _gCpu, _gRam, _gGpu;
        private AiCard _gGem, _gCld;
        private int _btCount;
        private HwState _hw = new HwState();
        private AiState _ai = new AiState();
        private QuotaState _lastGemini, _lastClaude;
        private bool? _antigravityOn, _claudeOn;

        /// <summary>Barra + valor del panel expandido.</summary>
        private sealed class Gauge
        {
            public FrameworkElement Track;
            public Border Bar;
            public TextBlock Value;
            private double _to;
            private int? _pct;
            private bool _watching;

            public void Set(int? pct, string text, double fallbackWidth)
            {
                _pct = pct;
                Value.Text = text;
                if (!_watching)
                {
                    _watching = true;
                    Track.SizeChanged += (s, e) => Paint(e.NewSize.Width); // el panel cambia de ancho: la barra sigue siendo fiel
                }
                Paint(Track.ActualWidth > 20 ? Track.ActualWidth : fallbackWidth);
            }

            private void Paint(double w)
            {
                double to = _pct == null ? 0 : Math.Round(w * _pct.Value / 100.0);
                if (to != _to)
                {
                    _to = to;
                    Bar.BeginAnimation(FrameworkElement.WidthProperty, Anim(to, 350, new CubicEase { EasingMode = EasingMode.EaseOut }));
                }
            }
        }

        private void FindDataControls()
        {
            _cCpu = Find<TextBlock>("CompactCpuPct");
            _cRam = Find<TextBlock>("CompactRamPct");
            _cGpu = Find<TextBlock>("CompactGpuPct");
            _cFps = Find<TextBlock>("CompactFpsVal");
            _fpsGroup = Find<FrameworkElement>("CompactFpsGroup");
            _network = Find<TextBlock>("DetailNetwork");
            _cpuNote = Find<TextBlock>("DetailCpuNote");
            _ramNote = Find<TextBlock>("DetailRamNote");
            _gpuNote = Find<TextBlock>("DetailGpuNote");
            _sysCard = Find<FrameworkElement>("DetailSystemCard");
            _gCpu = SystemGauge("Cpu");
            _gRam = SystemGauge("Ram");
            _gGpu = SystemGauge("Gpu");

            _aiPill = Find<FrameworkElement>("CompactAiPill");
            _gemGroup = Find<FrameworkElement>("CompactGemGroup");
            _cldGroup = Find<FrameworkElement>("CompactCldGroup");
            _aiSep = Find<FrameworkElement>("CompactAiSep");
            _cGemPct = Find<TextBlock>("CompactGeminiPct");
            _cCldPct = Find<TextBlock>("CompactClaudePct");
            _aiGrid = Find<FrameworkElement>("DetailAiGrid");
            _gemCol = Find<ColumnDefinition>("DetailGeminiCol");
            _aiGap = Find<ColumnDefinition>("DetailClaudeSpacerCol");
            _cldCol = Find<ColumnDefinition>("DetailClaudeCol");
            _gGem = FindAiCard("Gemini");
            _gCld = FindAiCard("Claude");
            _gCld.Card.MouseLeftButtonDown += (s, e) =>
            {
                if (_ai.Claude.Help.Length == 0) return;
                e.Handled = true; // no arrastra la isla
                ConnectClaude();
            };
            _tray.ConnectClaude += ConnectClaude;
            _tray.Support += OpenSupport;
            _tray.AllowFps += AllowFps;

            _btPill = Find<Border>("CompactBtPill");
            _btIcon = Find<Path>("CompactBtIcon");
            _cBtPct = Find<TextBlock>("CompactBtPct");
            _btCard = Find<FrameworkElement>("DetailBtCard");
            _btCountText = Find<TextBlock>("DetailBtCount");
            _btList = Find<Panel>("DetailBtList");

            _volOverlay = Find<FrameworkElement>("CompactVolOverlay");
            _volBar = Find<Border>("CompactVolBar");
            _volPct = Find<TextBlock>("CompactVolPct");
        }

        private Gauge SystemGauge(string n)
        {
            return new Gauge { Track = Find<FrameworkElement>("Detail" + n + "Track"), Bar = Find<Border>("Detail" + n + "Bar"), Value = Find<TextBlock>("Detail" + n + "Val") };
        }

        /// <summary>Tarjeta de una IA: una barra por ventana de uso (5 horas y semana).</summary>
        private sealed class AiCard
        {
            public FrameworkElement Card;
            public TextBlock Note, Meta;
            public Gauge[] Gauges;
            public FrameworkElement[] Rows;
            public TextBlock[] Labels, Resets;
        }

        private AiCard FindAiCard(string n)
        {
            string p = "Detail" + n;
            return new AiCard
            {
                Card = Find<FrameworkElement>(p + "Card"),
                Note = Find<TextBlock>(p + "Note"),
                Meta = Find<TextBlock>(p + "Meta"),
                Rows = new[] { Find<FrameworkElement>(p + "Row1"), Find<FrameworkElement>(p + "Row2") },
                Labels = new[] { Find<TextBlock>(p + "Label1"), Find<TextBlock>(p + "Label2") },
                Resets = new[] { Find<TextBlock>(p + "Reset1"), Find<TextBlock>(p + "Reset2") },
                Gauges = new[] { AiGauge(p, 1), AiGauge(p, 2) },
            };
        }

        private Gauge AiGauge(string p, int i)
        {
            return new Gauge { Track = Find<FrameworkElement>(p + "Track" + i), Bar = Find<Border>(p + "Bar" + i), Value = Find<TextBlock>(p + "Val" + i) };
        }

        // ------------------------------------------------------------ Sistema

        private void ShowHardware()
        {
            HwState h = _hw;
            _cCpu.Text = PctText(h.CpuPct);
            _cRam.Text = PctText(h.RamPct);
            _cGpu.Text = PctText(h.GpuPct);
            bool fps = h.Fps > 0;
            _fpsGroup.Visibility = Show(fps);
            if (fps) _cFps.Text = h.Fps + " FPS";

            // Avisos solo cuando importan: CPU saturada o RAM casi llena. La GPU al 100% es normal jugando.
            _cCpu.Foreground = h.CpuPct >= 90 ? Palette.Amber : Palette.Text;
            _cRam.Foreground = h.RamPct >= 90 ? Palette.Amber : Palette.Text;
            ShowTemp(_cpuNote, h.CpuTempC);
            ShowTemp(_gpuNote, h.GpuTempC);
            _network.Text = (fps ? h.Fps + " FPS   \u00B7   " : "") + "\u2193 " + Speed(h.NetDownBps) + "   \u2191 " + Speed(h.NetUpBps);

            _gCpu.Set(h.CpuPct, PctText(h.CpuPct), 180);
            _gGpu.Set(h.GpuPct, PctText(h.GpuPct), 180);
            _gRam.Set(h.RamPct, PctText(h.RamPct), 180);
            _ramNote.Text = h.RamUsedGb == null ? "" : string.Format(CultureInfo.InvariantCulture, "{0:0.0} / {1:0} GB", h.RamUsedGb, h.RamTotalGb);
        }

        private static void ShowTemp(TextBlock note, int? c)
        {
            note.Text = c == null ? "" : c + "\u00B0C";
            note.Foreground = c >= 90 ? Palette.Red : c >= 80 ? Palette.Amber : Palette.Muted;
        }

        private static string PctText(int? v) { return v == null ? "--%" : v + "%"; }

        internal static string Speed(double? bps)
        {
            double v = bps ?? 0;
            return v >= 1048576.0 ? (v / 1048576.0).ToString("0.0") + " MB/s" : (v / 1024.0).ToString("0") + " KB/s";
        }

        // ------------------------------------------------------------ Cuotas de IA

        private async void RefreshAi()
        {
            if (_aiBusy) return;
            _aiBusy = true;
            try
            {
                AiState fresh = await System.Threading.Tasks.Task.Run(() => AiQuotaReader.ReadAsync());
                fresh.Gemini = KeepLastValid(fresh.Gemini, ref _lastGemini);
                fresh.Claude = KeepLastValid(fresh.Claude, ref _lastClaude);
                _ai = fresh;
                if (!_disposed) ShowAi();
            }
            catch (Exception ex) { Log.Once("Refresh.Ai", ex); }
            finally { _aiBusy = false; }
        }

        // Ante un timeout se mantiene el ultimo valor bueno en vez de parpadear a "--".
        private static QuotaState KeepLastValid(QuotaState fresh, ref QuotaState last)
        {
            if (fresh.Available) { last = fresh.Clone(); return fresh; }
            return fresh.Visible && last != null ? last.Clone() : fresh;
        }

        private void SyncAiPresence()
        {
            bool ag = AiQuotaReader.IsRunning("Antigravity");
            bool cld = AiQuotaReader.IsRunning("claude");
            if (ag == _antigravityOn && cld == _claudeOn) return;
            bool opened = (ag && _antigravityOn != true) || (cld && _claudeOn != true);
            if (ag != _antigravityOn) _ai.Gemini = Presence(ag, _lastGemini, _ai.Gemini);
            if (cld != _claudeOn) _ai.Claude = Presence(cld, _lastClaude, _ai.Claude);
            _antigravityOn = ag;
            _claudeOn = cld;
            ShowAi();
            RecenterLater();
            if (opened) RefreshAi();
        }

        // Una pagina del repositorio: los medios de apoyo cambian sin tener que actualizar la app.
        private static readonly string SupportUrl = "https://github.com/EArcaru/CreaIsland/blob/main/" + Lang.T("APOYAR.md", "SUPPORT.md");

        private static void OpenSupport()
        {
            try { CreaIsland.Native.UserProcess.OpenUrl(SupportUrl); }
            catch (Exception ex)
            {
                Log.Once("Support", ex);
                System.Windows.Forms.MessageBox.Show(SupportUrl, "CreaIsland");
            }
        }

        // Solo en la version de la Store: un permiso de Windows, una vez, para medir FPS sin abrirse como administrador.
        private static async void AllowFps()
        {
            if (System.Windows.Forms.MessageBox.Show(
                Lang.T("Para medir los FPS, Windows pide que tu usuario esté en el grupo \"Usuarios del registro de rendimiento\".\n\nSe pedirá permiso de administrador una sola vez. ¿Continuar?", "To measure FPS, Windows requires your user to be in the \"Performance Log Users\" group.\n\nAdministrator permission is needed only once. Continue?"),
                "CreaIsland", System.Windows.Forms.MessageBoxButtons.YesNo, System.Windows.Forms.MessageBoxIcon.Question) != System.Windows.Forms.DialogResult.Yes) return;
            bool ok = false;
            try { ok = await System.Threading.Tasks.Task.Run(() => CreaIsland.Native.StorePackage.AllowFps()); }
            catch (Exception ex) { Log.Once("AllowFps", ex); }
            System.Windows.Forms.MessageBox.Show(ok
                ? Lang.T("Listo. Cierra sesión en Windows y vuelve a entrar para ver los FPS.", "Done. Sign out of Windows and back in to see FPS.")
                : Lang.T("No se pudo dar el permiso. No se cambió nada en la isla.", "The permission could not be granted. Nothing changed in the island."), "CreaIsland");
        }

        private bool _connecting;

        private async void ConnectClaude()
        {
            if (_connecting) return;
            _connecting = true;
            try
            {
                string exe = ClaudeCli.Find();
                if (exe == null && CreaIsland.Native.StorePackage.Active) // la Store no permite instalar otros programas desde la app
                {
                    if (System.Windows.Forms.MessageBox.Show(
                        Lang.T("Para ver el uso de Claude en vivo hace falta Claude Code, el programa oficial de Anthropic.\n\n¿Abrir su página para instalarlo? Después vuelve a pulsar Conectar.", "Live Claude usage needs Claude Code, the official Anthropic app.\n\nOpen its page to install it? Then click Connect again."),
                        "CreaIsland", System.Windows.Forms.MessageBoxButtons.YesNo, System.Windows.Forms.MessageBoxIcon.Question) == System.Windows.Forms.DialogResult.Yes)
                        CreaIsland.Native.UserProcess.OpenUrl("https://code.claude.com/docs/en/setup");
                    return;
                }
                if (exe == null && System.Windows.Forms.MessageBox.Show(
                    Lang.T("Para ver el uso de Claude en vivo hace falta Claude Code, el programa oficial de Anthropic.\n\n¿Instalarlo ahora con winget e iniciar sesión?", "Live Claude usage needs Claude Code, the official Anthropic app.\n\nInstall it now with winget and sign in?"),
                    "CreaIsland", System.Windows.Forms.MessageBoxButtons.YesNo, System.Windows.Forms.MessageBoxIcon.Question) != System.Windows.Forms.DialogResult.Yes) return;
                if (exe == null) exe = await System.Threading.Tasks.Task.Run(() => ClaudeCli.Install());
                if (exe == null) throw new System.IO.FileNotFoundException("Claude Code no quedo instalado");
                ClaudeCli.OpenLogin(exe);
            }
            catch (Exception ex)
            {
                Log.Once("Claude.Connect", ex);
                System.Windows.Forms.MessageBox.Show(Lang.T("No se pudo abrir el inicio de sesión.\nAbre una terminal y ejecuta: claude auth login", "Could not open the sign-in.\nOpen a terminal and run: claude auth login"), "CreaIsland");
            }
            finally { _connecting = false; }
        }

        private static QuotaState Presence(bool on, QuotaState last, QuotaState current)
        {
            if (on && last != null) return last.Clone();
            QuotaState s = current.Clone();
            s.Visible = on;
            if (!on) { s.Available = false; s.Percent = null; }
            return s;
        }

        private void ShowAi()
        {
            bool gem = _ai.Gemini.Visible || _ai.Gemini.Available;
            bool cld = _ai.Claude.Visible || _ai.Claude.Available;
            _gemGroup.Visibility = _gGem.Card.Visibility = Show(gem);
            _cldGroup.Visibility = _gCld.Card.Visibility = Show(cld);
            _aiSep.Visibility = Show(gem && cld);
            _aiPill.Visibility = _aiGrid.Visibility = Show(gem || cld);
            _sysCard.Margin = new Thickness(0, gem || cld ? 7 : 0, 0, 0);
            _gemCol.Width = gem ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            _cldCol.Width = cld ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            _aiGap.Width = new GridLength(gem && cld ? 8 : 0);

            double fallback = gem && cld ? 165.0 : 320.0;
            ShowQuota(_ai.Gemini, _cGemPct, _gGem, fallback, Palette.EnergyHigh);
            ShowQuota(_ai.Claude, _cCldPct, _gCld, fallback, Palette.ClaudeHigh);

            var parts = new List<string>();
            if (gem) parts.Add("Gemini " + _cGemPct.Text);
            if (cld) parts.Add("Claude " + _cCldPct.Text);
            _tray.SetAiSummary(parts.Count == 0 ? Lang.T("IA: inactiva", "AI: inactive") : Lang.T("IA: ", "AI: ") + string.Join(" | ", parts) + " (" + _ai.UpdatedAt + ")");
            UpdateExpandedHeight();
        }

        private static void ShowQuota(QuotaState q, TextBlock compact, AiCard card, double fallback, Brush high)
        {
            string about = q.Stale ? "~" : "";
            int? pct = q.Available ? q.Percent : null;
            compact.Text = pct == null ? "--" : about + pct + "%";
            compact.Foreground = q.Stale ? Palette.Muted : Palette.Text;

            int count = q.Available ? Math.Min(card.Rows.Length, q.Windows.Count) : 0;
            for (int i = 0; i < card.Rows.Length; i++)
            {
                card.Rows[i].Visibility = Show(i < count);
                if (i >= count) continue;
                QuotaWindow w = q.Windows[i];
                card.Labels[i].Text = w.Label == "5h" ? Lang.T("5 horas", "5 hours") : w.Label == "7d" ? Lang.T("Semana", "Week") : w.Label;
                card.Resets[i].Text = w.Reset.Length == 0 ? "" : Lang.T("renueva ", "renews ") + w.Reset;
                card.Gauges[i].Set(w.Pct, w.Pct == null ? "--" : about + w.Pct + Lang.T("% libre", "% left"), fallback);
                if (w.Pct != null) card.Gauges[i].Bar.Background = q.Stale ? Palette.Muted : Palette.Energy(w.Pct.Value, high);
            }
            card.Note.Text = q.Help.Length == 0 ? q.Note : q.Note + (q.Note.Length > 0 ? " \u00B7 " : "") + Lang.T("Conectar", "Connect");
            card.Card.Cursor = q.Help.Length == 0 ? null : System.Windows.Input.Cursors.Hand;
            card.Meta.Text = q.Detail;
            card.Meta.Visibility = Show(count == 0);
            card.Card.ToolTip = q.Help.Length == 0 ? null : q.Help;
        }

        // ------------------------------------------------------------ Bluetooth

        private void ShowBluetooth(List<BtDevice> devices)
        {
            _btCount = devices.Count;
            _btPill.Visibility = _btCard.Visibility = Show(_btCount > 0);
            _btList.Children.Clear();
            if (_btCount > 0)
            {
                int min = devices.Min(d => d.Percent); // la pildora muestra el que esta mas bajo
                _cBtPct.Text = min + "%";
                _cBtPct.Foreground = _btIcon.Stroke = BatteryBrush(min);
                _btPill.BorderBrush = min < 10 ? Palette.RedBorder : min < 20 ? Palette.AmberBorder : Palette.NormalBorder;
                _btCountText.Text = _btCount == 1 ? Lang.T("1 conectado", "1 connected") : _btCount + Lang.T(" conectados", " connected");
                for (int i = 0; i < _btCount; i++) _btList.Children.Add(BatteryRow(devices[i], i == _btCount - 1));
            }
            UpdateExpandedHeight();
        }

        private static Brush BatteryBrush(int pct) { return pct < 10 ? Palette.Red : pct < 20 ? Palette.Amber : Palette.Normal; }

        private static UIElement BatteryRow(BtDevice d, bool last)
        {
            Brush brush = BatteryBrush(d.Percent);
            var row = new Grid { Margin = new Thickness(0, 0, 0, last ? 0 : 4) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(118) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });

            var name = new TextBlock { Text = d.Name, Foreground = Palette.Normal, FontFamily = Palette.SmallFont, FontSize = 9.5, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
            var bar = new Grid();
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(0.01, d.Percent), GridUnitType.Star) });
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(0.01, 100 - d.Percent), GridUnitType.Star) });
            if (d.Percent > 0) bar.Children.Add(new Border { CornerRadius = new CornerRadius(2), Background = brush });
            var track = new Border { Height = 4, CornerRadius = new CornerRadius(2), Background = Palette.Track, Margin = new Thickness(6, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center, ClipToBounds = true, Child = bar };
            var pct = new TextBlock { Text = d.Percent + "%", Foreground = brush, FontFamily = Palette.SmallFont, FontWeight = FontWeights.SemiBold, FontSize = 9.5, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(track, 1);
            Grid.SetColumn(pct, 2);
            row.Children.Add(name);
            row.Children.Add(track);
            row.Children.Add(pct);
            return row;
        }

        // ------------------------------------------------------------ Volumen

        private void ShowVolume(int pct, bool up)
        {
            _volPct.Text = pct >= 0 ? pct + "%" : up ? "+" : "-";
            _volBar.Width = pct >= 0 ? Math.Round(96.0 * pct / 100.0) : 48;
            _volOverlay.Visibility = Visibility.Visible;
            _volumeTimer.Stop();
            _volumeTimer.Start();
        }
    }
}
