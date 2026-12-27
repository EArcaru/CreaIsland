using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using CreaIsland.Native;
using CreaIsland.Services;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace CreaIsland.UI
{
    /// <summary>Ventana de la isla: posicion, expansion, ocultado y temporizadores. Los datos se pintan en los otros parciales.</summary>
    internal sealed partial class IslandController : IDisposable
    {
        private const double CollapsedHeight = 34.0;

        private readonly Config _config = Config.Load();
        private readonly Window _window;
        private readonly Border _pill, _panel;
        private readonly FrameworkElement _shell;
        private readonly ScaleTransform _rootScale, _pillScale;
        private readonly FrameworkElement _detail, _titleBox, _controls;
        private readonly double _titleWidth;
        private readonly Border _glow, _panelGlow;
        private readonly TrayMenu _tray = new TrayMenu();
        private readonly MenuItem _ctxAlwaysVisible;
        private readonly HardwareMonitor _hardware = new HardwareMonitor();
        private readonly WallpaperTint _tint = new WallpaperTint();
        private readonly List<DispatcherTimer> _timers = new List<DispatcherTimer>();
        private readonly DispatcherTimer _collapseTimer, _expandTimer, _volumeTimer;

        private IntPtr _hwnd, _lastForeground;
        private int _lastBelowCheck;
        private bool _fullscreenBelow;
        private Task _hwTask = Task.FromResult(0);
        private bool _expanded, _autoHidden, _hoverRevealed, _userHidden, _userDragged, _disposed;
        private bool _fitted, _hwBusy, _btBusy, _aiBusy, _tintBusy;
        private double _restTop = 8.0, _hideTop = -24.0, _expandedHeight = 136.0;

        public IslandController(IMediaService media)
        {
            _media = media;
            using (var xaml = new System.IO.StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("Island.xaml")))
                _window = (Window)XamlReader.Parse(Lang.Resolve(xaml.ReadToEnd()));
            _pill = Find<Border>("PillBorder");
            _rootScale = Find<ScaleTransform>("RootScale");
            _pillScale = Find<ScaleTransform>("PillScale");
            _detail = Find<FrameworkElement>("DetailPanel");
            _shell = Find<FrameworkElement>("Shell");
            _panel = Find<Border>("PanelBorder");
            _panelGlow = Find<Border>("PanelGlow");
            _controls = Find<FrameworkElement>("CompactControls");
            _titleBox = Find<FrameworkElement>("CompactTitleBox");
            _titleWidth = _titleBox.Width;
            _glow = Find<Border>("AccentGlow");
            FindDataControls();

            _collapseTimer = Timer(320, Collapse);
            _expandTimer = Timer(140, ExpandUnlessClicking);
            _volumeTimer = Timer(1500, () => { _volumeTimer.Stop(); _volOverlay.Visibility = Visibility.Collapsed; });

            _ctxAlwaysVisible = ContextItem("CtxAlwaysVisible");
            _ctxAlwaysVisible.Click += (s, e) => SetAlwaysVisible(_ctxAlwaysVisible.IsChecked, true);
            ContextItem("CtxCenter").Click += (s, e) => Recenter();
            ContextItem("CtxHide").Click += (s, e) => ToggleIsland();
            ContextItem("CtxExit").Click += (s, e) => Exit();

            _tray.ToggleIsland += ToggleIsland;
            _tray.ToggleAlwaysVisible += () => SetAlwaysVisible(!_config.AlwaysVisible, true);
            _tray.Center += Recenter;
            _tray.ScaleSelected += scale => SetScale(scale, true);
            _tray.RefreshAi += RefreshAi;
            _tray.SetOnlineArt(_config.OnlineArt);
            _tray.ToggleOnlineArt += () =>
            {
                _config.OnlineArt = !_config.OnlineArt;
                _config.Save();
                _tray.SetOnlineArt(_config.OnlineArt);
            };
            _tray.Exit += Exit;
            WireMediaEvents();
            WireWindowEvents();
        }

        public void Start()
        {
            SetScale(_config.Scale, false);
            SetAlwaysVisible(_config.AlwaysVisible, false);
            ShowMedia(MediaSnapshot.Empty);
            SetMediaVisible(false, true);
            ShowAi();
            ShowBluetooth(new List<BtDevice>());
            _window.Show();
            RefreshTint();
            RefreshMedia();
            SyncAiPresence();
            RefreshAi();
            RefreshHardware();
            RefreshBluetooth();

            Every(80, AutoHideTick);
            Every(1200, RefreshMedia);
            Every(2000, () => { RefreshHardware(); SyncAiPresence(); });
            Every(10000, RefreshTint);
            Every(15000, RefreshBluetooth);
            Every(60000, RefreshAi);
        }

        // ------------------------------------------------------------ Eventos de ventana

        private void WireWindowEvents()
        {
            _window.SourceInitialized += (s, e) =>
            {
                _hwnd = new WindowInteropHelper(_window).Handle;
                IslandWin32.HideFromAltTab(_hwnd);
                IslandWin32.DisableDwmWindowChrome(_hwnd);
            };
            _window.SizeChanged += (s, e) => { if (e.WidthChanged && !_userDragged) PlaceTopCenter(false); };
            _window.ContentRendered += (s, e) => { PlaceTopCenter(true); Log.Trace("Isla visible: hwnd=" + _hwnd + " left=" + _window.Left + " top=" + _window.Top + " ancho=" + _window.ActualWidth); };
            _window.Closed += (s, e) => Exit();
            SystemEvents.DisplaySettingsChanged += OnDisplayChanged;

            _shell.MouseEnter += (s, e) => { _collapseTimer.Stop(); if (!_expanded) _expandTimer.Start(); };
            _shell.MouseLeave += (s, e) => { _expandTimer.Stop(); _collapseTimer.Start(); };
            _pill.MouseLeftButtonDown += (s, e) =>
            {
                if (e.Handled || e.ButtonState != MouseButtonState.Pressed) return;
                _userDragged = true;
                _window.DragMove();
            };
            _window.PreviewMouseWheel += (s, e) =>
            {
                if (_autoHidden) return;
                e.Handled = true;
                ShowVolume(CoreAudioVolume.StepVolume(e.Delta > 0 ? 2 : -2), e.Delta > 0);
            };
        }

        private void OnDisplayChanged(object sender, EventArgs e)
        {
            _window.Dispatcher.BeginInvoke(new Action(() => { if (!_userDragged) PlaceTopCenter(!_autoHidden); }), DispatcherPriority.Loaded);
        }

        // ------------------------------------------------------------ Posicion y escala

        private void PlaceTopCenter(bool forceTop)
        {
            var wa = Forms.Screen.PrimaryScreen.WorkingArea;
            Matrix dpi = DeviceTransform();
            double top = wa.Top / dpi.M22;
            double width = _window.ActualWidth > 0 ? _window.ActualWidth : 460.0;
            _restTop = Math.Round(top + 8.0);
            _hideTop = Math.Round(top - 24.0);
            if (forceTop && !_autoHidden)
            {
                _window.BeginAnimation(Window.TopProperty, null);
                _window.Top = _restTop;
            }
            _window.Left = Math.Round(wa.Left / dpi.M11 + (wa.Width / dpi.M11 - width) / 2.0);
        }

        private Matrix DeviceTransform()
        {
            PresentationSource src = PresentationSource.FromVisual(_window);
            return src != null && src.CompositionTarget != null ? src.CompositionTarget.TransformToDevice : Matrix.Identity;
        }

        private void Recenter()
        {
            _userDragged = false;
            PlaceTopCenter(true);
        }

        private void RecenterLater()
        {
            if (_userDragged) return;
            _window.Dispatcher.BeginInvoke(new Action(() => PlaceTopCenter(!_autoHidden)), DispatcherPriority.Loaded);
        }

        private void SetScale(double scale, bool persist)
        {
            _config.Scale = scale;
            _rootScale.ScaleX = _rootScale.ScaleY = scale;
            _tray.SetScale(scale);
            _userDragged = false;
            RecenterLater();
            if (persist) _config.Save();
        }

        private void SetAlwaysVisible(bool on, bool persist)
        {
            _config.AlwaysVisible = on;
            string label = on ? Lang.T("\u2713 Siempre visible: activado", "\u2713 Always visible: on") : Lang.T("Siempre visible: desactivado", "Always visible: off");
            _tray.SetAlwaysVisible(label, on);
            _ctxAlwaysVisible.Header = label;
            _ctxAlwaysVisible.IsChecked = on;
            if (persist) _config.Save(); // el siguiente ciclo de AutoHideTick aplica el cambio
        }

        private void ToggleIsland()
        {
            _userHidden = _window.IsVisible;
            if (_userHidden) _window.Hide();
            else _window.Show(); // AutoHideTick decide si asoma: nunca encima de un juego
            _tray.SetHidden(_userHidden);
            UpdateEqualizer();
        }

        // ------------------------------------------------------------ Expandir / contraer

        // Sobre los botones de la barra no se abre: se podrian mover justo al hacer clic.
        private void ExpandUnlessClicking()
        {
            if (_controls.IsMouseOver) return;
            _expandTimer.Stop();
            Expand();
        }

        private void Expand()
        {
            _collapseTimer.Stop();
            if (_autoHidden || _expanded) return;
            _expanded = true;
            // Con el panel abierto los controles estan en la tarjeta; el titulo ocupa su lugar y la barra no cambia de ancho.
            _titleBox.Width = _titleWidth + _controls.ActualWidth;
            _controls.Visibility = Visibility.Collapsed;
            _panel.Visibility = Visibility.Visible;
            // Las barras miden su ancho real recien cuando el panel ya tiene layout.
            _window.Dispatcher.BeginInvoke(new Action(() => { ShowAi(); ShowHardware(); }), DispatcherPriority.Loaded);
            _fitted = false;
            FitExpanded();
            _panel.BeginAnimation(UIElement.OpacityProperty, Anim(1.0, 200, null));
        }

        private void Collapse()
        {
            _collapseTimer.Stop();
            if (!_expanded) return;
            _expanded = false;
            _controls.Visibility = Visibility.Visible;
            _titleBox.Width = _titleWidth;
            DoubleAnimation a = Anim(0.0, 170, new CubicEase { EasingMode = EasingMode.EaseInOut });
            a.Completed += (s, e) => { if (!_expanded) _panel.Visibility = Visibility.Collapsed; };
            _panel.BeginAnimation(FrameworkElement.HeightProperty, a);
            _panel.BeginAnimation(UIElement.OpacityProperty, Anim(0.0, 170, null));
        }

        /// <summary>El panel iguala el ancho de la barra y el alto sale del contenido real.</summary>
        private void UpdateExpandedHeight()
        {
            if (!_expanded) return;
            _window.Dispatcher.BeginInvoke(new Action(FitExpanded), DispatcherPriority.Loaded);
        }

        private void FitExpanded()
        {
            if (!_expanded) return;
            // Mientras esta abierto solo puede ensancharse: encoger lo sacaria de debajo del mouse.
            double open = _fitted ? _detail.Width : 400.0;
            _detail.Width = Math.Max(open, Math.Round(_pill.ActualWidth) - 22.0); // 10 de margen y 1 de borde por lado
            _window.UpdateLayout();
            double h = Math.Ceiling(_detail.DesiredSize.Height) + 2.0;
            double total = CollapsedHeight + _panel.Margin.Top + h;
            if (total == _expandedHeight && _fitted) return;
            _expandedHeight = total;
            _fitted = true;
            _panel.BeginAnimation(FrameworkElement.HeightProperty, Anim(h, 240, new CubicEase { EasingMode = EasingMode.EaseOut }));
        }

        // ------------------------------------------------------------ Ocultado inteligente

        private void AutoHideTick()
        {
            if (_userHidden || _hwnd == IntPtr.Zero) return;
            Matrix dpi = DeviceTransform();
            double width = _window.ActualWidth > 0 ? _window.ActualWidth : 460.0 * _config.Scale;
            int left = (int)Math.Floor(_window.Left * dpi.M11 - 6);
            int right = (int)Math.Ceiling((_window.Left + width) * dpi.M11 + 6);
            int top = (int)Math.Floor(_restTop * dpi.M22 - 6);
            int bottom = (int)Math.Ceiling((_restTop + CollapsedHeight * _config.Scale) * dpi.M22 + 6);
            var mon = Forms.Screen.FromPoint(new System.Drawing.Point((left + right) / 2, Math.Max(0, top + 10))).Bounds;

            // Pantalla completa: siempre oculta y sin reaccionar al mouse, incluso con "Siempre visible".
            AiQuotaReader.GameActive = IsFullscreen(mon, left, right, bottom);
            if (AiQuotaReader.GameActive)
            {
                _hoverRevealed = false;
                _pill.ContextMenu.IsOpen = false;
                SetAutoHidden(true);
                return;
            }
            // La isla no toma el foco, asi que WPF no se entera de los clics en otras ventanas.
            if (_pill.ContextMenu.IsOpen && IslandWin32.ClickedOutside()) _pill.ContextMenu.IsOpen = false;

            if (_config.AlwaysVisible || !IslandWin32.ShouldAutoHide(_hwnd, mon.Left, mon.Top, mon.Right, mon.Bottom, left, top, right, bottom))
            {
                _hoverRevealed = false;
                Reveal();
                return;
            }

            // Una ventana ocupa la franja superior: la isla solo asoma al tocar el borde de la pantalla.
            int[] cur = IslandWin32.GetCursorPosition();
            bool inColumn = cur[0] >= left - 12 && cur[0] <= right + 12 && cur[1] >= mon.Top;
            if (_autoHidden)
            {
                if (!inColumn || cur[1] > mon.Top + 12) return;
                _hoverRevealed = true;
                Reveal();
                return;
            }
            if (_hoverRevealed)
            {
                double h = _expanded ? _expandedHeight : CollapsedHeight;
                if ((inColumn && cur[1] <= (_restTop + h * _config.Scale) * dpi.M22 + 12) || _shell.IsMouseOver) { Reveal(); return; }
                _hoverRevealed = false;
            }
            SetAutoHidden(true);
        }

        private bool IsFullscreen(System.Drawing.Rectangle mon, int left, int right, int bottom)
        {
            if (IslandWin32.IsForegroundFullscreen(_hwnd, mon.Left, mon.Top, mon.Right, mon.Bottom)) return true;
            // Recorrer ventanas cuesta mas: al cambiar la ventana activa o cada 400 ms.
            IntPtr fg = IslandWin32.GetForegroundWindow();
            if (fg != _lastForeground || Environment.TickCount - _lastBelowCheck >= 400)
            {
                _lastForeground = fg;
                _lastBelowCheck = Environment.TickCount;
                _fullscreenBelow = IslandWin32.IsFullscreenBelowIsland(mon.Left, mon.Top, mon.Right, mon.Bottom, left, right, bottom);
            }
            return _fullscreenBelow;
        }

        private void Reveal()
        {
            SetAutoHidden(false);
            IslandWin32.AssertTopMost(_hwnd);
        }

        private void SetAutoHidden(bool hide)
        {
            if (_autoHidden == hide) return;
            _autoHidden = hide;
            _window.IsHitTestVisible = !hide;
            IslandWin32.SetClickThrough(_hwnd, hide);
            UpdateEqualizer();
            if (hide)
            {
                Collapse();
                var ease = new CubicEase { EasingMode = EasingMode.EaseIn };
                _window.BeginAnimation(Window.TopProperty, Anim(_hideTop, 120, ease));
                _window.BeginAnimation(UIElement.OpacityProperty, Anim(0.0, 120, ease));
                AnimatePill(Anim(0.86, 120, ease));
                return;
            }
            var back = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.2 };
            DoubleAnimation top = Anim(_restTop, 160, back);
            top.From = _hideTop;
            top.Completed += (s, e) =>
            {
                // Soltar la animacion: si no, retiene Top y la isla no se puede arrastrar en vertical.
                if (_autoHidden) return;
                _window.BeginAnimation(Window.TopProperty, null);
                _window.Top = _restTop;
            };
            _window.BeginAnimation(Window.TopProperty, top);
            DoubleAnimation sc = Anim(1.0, 160, back);
            sc.From = 0.86;
            AnimatePill(sc);
            _window.BeginAnimation(UIElement.OpacityProperty, Anim(1.0, 160, new CubicEase { EasingMode = EasingMode.EaseOut }));
        }

        private void AnimatePill(DoubleAnimation a)
        {
            _pillScale.BeginAnimation(ScaleTransform.ScaleXProperty, a);
            _pillScale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
        }

        // ------------------------------------------------------------ Refrescos en segundo plano

        private async void RefreshHardware()
        {
            if (_hwBusy) return;
            _hwBusy = true;
            try
            {
                Task<HwState> t = Task.Run(() => _hardware.Read());
                _hwTask = t;
                _hw = await t;
                if (!_disposed) ShowHardware();
            }
            catch (Exception ex) { Log.Once("Refresh.Hw", ex); }
            finally { _hwBusy = false; }
        }

        private async void RefreshBluetooth()
        {
            if (_btBusy) return;
            _btBusy = true;
            try
            {
                List<BtDevice> list = await Task.Run(() => BluetoothBattery.Read());
                if (!_disposed) ShowBluetooth(list);
            }
            catch (Exception ex) { Log.Once("Refresh.Bt", ex); }
            finally { _btBusy = false; }
        }

        private async void RefreshTint()
        {
            if (_tintBusy) return;
            _tintBusy = true;
            try
            {
                double[] c = await Task.Run(() => _tint.ReadIfChanged());
                if (c != null && !_disposed) ApplyTint(c);
            }
            catch (Exception ex) { Log.Once("Refresh.Tint", ex); }
            finally { _tintBusy = false; }
        }

        // Fondo negro carbon con ~12% del color del wallpaper y un borde superior con ~28%.
        private void ApplyTint(double[] c)
        {
            var bg = new SolidColorBrush(Color.FromArgb(0xDD, Mix(8, c[0], 0.12), Mix(8, c[1], 0.12), Mix(10, c[2], 0.12)));
            bg.Freeze();
            _pill.Background = _panel.Background = bg;
            var border = new LinearGradientBrush(
                Color.FromArgb(0x2E, Mix(255, c[0], 0.28), Mix(255, c[1], 0.28), Mix(255, c[2], 0.28)),
                Color.FromArgb(0x0F, 0xFF, 0xFF, 0xFF), 90.0);
            border.Freeze();
            _pill.BorderBrush = _panel.BorderBrush = border;
        }

        private static byte Mix(double basis, double tint, double ratio)
        {
            return (byte)Math.Max(0, Math.Min(255, Math.Round(basis * (1 - ratio) + tint * ratio)));
        }

        // ------------------------------------------------------------ Utilidades

        private T Find<T>(string name) where T : class
        {
            var c = _window.FindName(name) as T;
            if (c == null) throw new InvalidOperationException("Island.xaml: falta el control " + name);
            return c;
        }

        private MenuItem ContextItem(string name)
        {
            return _pill.ContextMenu.Items.OfType<MenuItem>().First(m => m.Name == name);
        }

        private static DoubleAnimation Anim(double to, int ms, IEasingFunction ease)
        {
            return new DoubleAnimation(to, new Duration(TimeSpan.FromMilliseconds(ms))) { EasingFunction = ease };
        }

        private DispatcherTimer Timer(int ms, Action tick)
        {
            var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(ms) };
            t.Tick += (s, e) => tick();
            _timers.Add(t);
            return t;
        }

        private void Every(int ms, Action tick) { Timer(ms, tick).Start(); }

        private static Visibility Show(bool visible) { return visible ? Visibility.Visible : Visibility.Collapsed; }

        private void Exit() { Application.Current.Shutdown(); }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            SystemEvents.DisplaySettingsChanged -= OnDisplayChanged;
            foreach (DispatcherTimer t in _timers) t.Stop();
            _tray.Dispose();
            // Solo cerrar el driver de sensores cuando la lectura en curso haya terminado.
            if (((IAsyncResult)_hwTask).AsyncWaitHandle.WaitOne(4000)) _hardware.Dispose();
        }
    }
}
