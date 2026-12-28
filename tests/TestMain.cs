using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using CreaIsland.Services;
using CreaIsland.UI;

namespace CreaIsland.Tests
{
    internal static class TestMain
    {
        private static int _failed, _total;

        [STAThread]
        private static int Main(string[] args)
        {
            Lang.Spanish = Environment.GetEnvironmentVariable("CREAISLAND_IDIOMA") != "en"; // las comprobaciones esperan textos en espanol
            if (args.Length == 7 && args[0] == "ventana") return FullscreenChecks.Window(args);
            if (args.Length >= 1 && args[0] == "cli") // consulta real al Claude Code instalado
            {
                if (args.Length > 1) // Wine no tiene explorer: esta ventana hace de escritorio
                {
                    var desk = new Window { Width = 50, Height = 50 };
                    desk.Show();
                    SetShellWindow(new System.Windows.Interop.WindowInteropHelper(desk).Handle);
                }
                Directory.CreateDirectory(AppPaths.DataDir);
                if (args.Length > 2) { ClaudeCli.OpenLogin(ClaudeCli.Install()); return 0; } // instalar + iniciar sesion
                AiQuotaReader.ClaudeReading r = ClaudeCli.ReadUsage();
                Console.WriteLine((ClaudeCli.Find() ?? "sin Claude Code") + " -> " + (r == null ? "sin datos" : "5h " + r.FiveUsed + "% usado, semana " + r.WeekUsed + "% usado"));
                return 0;
            }
            if (args.Length == 2 && args[0] == "url") // Wine no tiene explorer: esta ventana hace de escritorio
            {
                var desk = new Window { Width = 50, Height = 50 };
                desk.Show();
                SetShellWindow(new System.Windows.Interop.WindowInteropHelper(desk).Handle);
                CreaIsland.Native.UserProcess.OpenUrl(args[1]);
                return 0;
            }
            if (args.Length == 1 && args[0] == "grupo") return CreaIsland.Native.StorePackage.AllowFps() ? 0 : 1; // permiso de FPS de la version de la Store
            if (args.Length == 1 && args[0] == "etw") // FPS por ETW con los permisos de quien lo ejecuta
            {
                for (int i = 0; i < 6; i++)
                {
                    var fps = CreaIsland.Native.EtwFpsMonitor.ReadAllPidFps();
                    if (i > 0) Console.WriteLine(string.Join(" ", fps.Select(kv => kv.Key + ":" + kv.Value)));
                    System.Threading.Thread.Sleep(1000);
                }
                Console.WriteLine(CreaIsland.Native.EtwFpsMonitor.GetDiagSummary());
                CreaIsland.Native.EtwFpsMonitor.Stop();
                return 0;
            }
            if (args.Length == 2 && args[0] == "vivo") return Demo.Live(int.Parse(args[1]));
            if (args.Length == 2 && args[0] == "capturas") return Demo.Store(args[1]);
            if (args.Length == 2 && args[0] == "demo") return Demo.Run(args[1]);
            foreach (MethodInfo m in typeof(Checks).GetMethods(BindingFlags.Static | BindingFlags.Public))
            {
                try { m.Invoke(null, null); }
                catch (TargetInvocationException ex) { _failed++; Console.WriteLine("ERROR " + m.Name + ": " + ex.InnerException); }
            }
            FullscreenChecks.Run();
            Console.WriteLine((_total - _failed) + "/" + _total + " comprobaciones correctas");
            return _failed == 0 ? 0 : 1;
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")]
        private static extern bool SetShellWindow(IntPtr hwnd);

        public static void Eq(object expected, object actual, string what)
        {
            _total++;
            if (Equals(expected, actual)) return;
            _failed++;
            Console.WriteLine("FALLA " + what + ": esperado <" + expected + ">, obtenido <" + actual + ">");
        }
    }

    internal static class Checks
    {
        public static void Languages()
        {
            TestMain.Eq("x Siguiente y", Lang.Resolve("x @{Siguiente|Next} y"), "Interfaz en espanol");
            Lang.Spanish = false;
            try
            {
                TestMain.Eq("x Next y", Lang.Resolve("x @{Siguiente|Next} y"), "Interfaz en ingles");
                QuotaState q = Usage("Current session: 13% used - resets 4:10pm");
                TestMain.Eq("5h 87 soon", Rows(q), "Renovacion en ingles");
                TestMain.Eq("2 h ago", Claude(new AiQuotaReader.ClaudeReading { At = Now.AddHours(-2), FiveUsed = 1 }).Note, "Antiguedad en ingles");
            }
            finally { Lang.Spanish = true; }
        }

        private static QuotaState Apply(QuotaSummary s) { var q = new QuotaState(); s.ApplyTo(q, "x"); return q; }

        private static readonly DateTimeOffset Now = new DateTimeOffset(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);

        private static QuotaState Claude(AiQuotaReader.ClaudeReading r) { var q = new QuotaState(); if (r != null) r.ApplyTo(q, Now); return q; }
        private static string Rows(QuotaState q) { return string.Join("; ", q.Windows.Select(w => w.Label + " " + (w.Pct == null ? "--" : w.Pct + "") + (w.Reset.Length > 0 ? " " + w.Reset : ""))); }
        private static QuotaState Usage(string text) { return Claude(ClaudeCli.ParseUsage(text, Now)); }

        public static void ClaudeUsage()
        {
            var q = Usage("Current session: 13% used - resets 4:10pm\nCurrent week (all models): 80% used");
            TestMain.Eq(87, q.Percent, "Claude usa la ventana de 5h");
            TestMain.Eq(true, Rows(q).StartsWith("5h 87") && Rows(q).EndsWith("7d 20"), "Dos ventanas de uso: 5h primero");
            TestMain.Eq(false, q.Stale, "Dato en vivo");
            TestMain.Eq(99, Usage("Current session: 1% used").Percent, "1% usado deja 99%");
            TestMain.Eq(100, Usage("Current session: 0.4% used").Percent, "0.4% usado");
            TestMain.Eq(false, Usage("").Available, "Claude sin datos");
        }

        public static void ClaudeHistory()
        {
            Func<double, int, string> sample = (minutesAgo, used) => "{\"t\":" + Now.AddMinutes(-minutesAgo).ToUnixTimeMilliseconds() + ",\"u\":{\"fh\":" + used + ",\"sd\":11}}";
            Func<string, QuotaState> read = samples => Claude(AiQuotaReader.ParseClaudeHistory(Json.Parse("{\"samples\":[" + samples + "]}")));
            TestMain.Eq(75, read(sample(300, 10) + "," + sample(5, 25) + "," + sample(60, 1)).Percent, "Historial: usa la muestra mas reciente");
            QuotaState old = read(sample(120, 0));
            TestMain.Eq(true, old.Stale && old.Note == "hace 2 h", "Dato viejo queda avisado");
            old = read(sample(600, 0));
            TestMain.Eq(null, old.Percent, "Tras 5h no inventa 100%");
            TestMain.Eq("5h --; 7d 89", Rows(old), "5h sin dato vigente; la semana sigue valida");
            TestMain.Eq(Now, AiQuotaReader.ParseClaudeHistory(Json.Parse("{\"samples\":[{\"t\":" + Now.ToUnixTimeSeconds() + ",\"u\":{\"fh\":1}}]}")).At, "Epoch en segundos");
            TestMain.Eq(Now, AiQuotaReader.ParseClaudeHistory(Json.Parse("{\"samples\":[{\"t\":\"2026-01-01T12:00:00Z\",\"u\":{\"fh\":1}}]}")).At, "Fecha ISO");
        }

        public static void ClaudeCliUsage()
        {
            var at = new DateTimeOffset(2026, 12, 27, 14, 0, 0, TimeSpan.FromHours(-5));
            var r = ClaudeCli.ParseUsage("You are using your subscription\n\nCurrent session: 15% used \u00B7 resets 6:10pm (America/Lima)\nCurrent week (all models): 13% used \u00B7 resets Jan 2 at 3am (America/Lima)\nCurrent week (Sonnet only): 90% used", at);
            TestMain.Eq(15.0, r.FiveUsed, "claude /usage: 5 horas");
            TestMain.Eq(13.0, r.WeekUsed, "claude /usage: semana");
            TestMain.Eq("4h 10m", AiQuotaReader.FormatReset(r.FiveReset, at), "Renovacion en hora local");
            TestMain.Eq("5d 13h", AiQuotaReader.FormatReset(r.WeekReset, at), "Renovacion que cruza de anio");
            r = ClaudeCli.ParseUsage("Current session\n  \u2588\u2588  7% used\n  Resets 11pm (America/Lima)\n\nCurrent week (all models)\n  40% used", at);
            TestMain.Eq("7/40", r.FiveUsed + "/" + r.WeekUsed, "Formato en varias lineas");
            TestMain.Eq("9h 0m", AiQuotaReader.FormatReset(r.FiveReset, at), "Renovacion en otra linea");
            TestMain.Eq(null, ClaudeCli.ParseUsage("Not logged in \u00B7 Please run /login", at), "Sin sesion no inventa datos");
        }

        public static void ClaudeCliFolders()
        {
            string root = Path.Combine(Path.GetTempPath(), "creaisland-" + Guid.NewGuid().ToString("N")), local = Path.Combine(root, "Local");
            string bundle = Path.Combine(local, @"Packages\Claude_abc\LocalCache\Roaming\Claude\claude-code");
            foreach (string v in new[] { "2.1.9", "2.1.120" })
            {
                Directory.CreateDirectory(Path.Combine(bundle, v));
                File.WriteAllText(Path.Combine(bundle, v, "claude.exe"), "");
            }
            try
            {
                TestMain.Eq(Path.Combine(bundle, @"2.1.120\claude.exe"), ClaudeCli.Find(root, Path.Combine(root, "Roaming"), local, ""), "Usa la version mas nueva incluida en la app");
                string winget = Path.Combine(local, @"Microsoft\WinGet\Packages\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe");
                Directory.CreateDirectory(winget);
                File.WriteAllText(Path.Combine(winget, "claude.exe"), "");
                TestMain.Eq(Path.Combine(winget, "claude.exe"), ClaudeCli.Find(root, Path.Combine(root, "Roaming"), local, ""), "Instalado con winget sin enlace en Links");
                string bin = Path.Combine(root, @".local\bin");
                Directory.CreateDirectory(bin);
                File.WriteAllText(Path.Combine(bin, "claude.exe"), "");
                TestMain.Eq(Path.Combine(bin, "claude.exe"), ClaudeCli.Find(root, Path.Combine(root, "Roaming"), local, ""), "Prefiere Claude Code instalado");
            }
            finally { Directory.Delete(root, true); }
        }

        public static void ClaudeFolders()
        {
            string root = Path.Combine(Path.GetTempPath(), "creaisland-" + Guid.NewGuid().ToString("N")), local = Path.Combine(root, "Local");
            string msix = Path.Combine(local, @"Packages\Claude_abc\LocalCache");
            Directory.CreateDirectory(Path.Combine(msix, @"Roaming\Claude"));
            Directory.CreateDirectory(Path.Combine(msix, @"Local\Claude-Data\perfil"));
            try
            {
                var files = AiQuotaReader.ClaudeHistoryFiles(Path.Combine(root, "Roaming"), local).ToList();
                TestMain.Eq(true, files.Contains(Path.Combine(msix, @"Roaming\Claude\plan-usage-history.json")), "Carpeta de Claude MSIX");
                TestMain.Eq(3, files.Count, "Clasica, MSIX y perfil MSIX");
            }
            finally { Directory.Delete(root, true); }
        }

        public static void Gemini()
        {
            var a = Apply(AiQuotaReader.ParseAntigravitySummary(Json.Parse("{\"response\":{\"groups\":[{\"displayName\":\"Gemini\",\"buckets\":[{\"window\":\"weekly\",\"remaining\":{\"remainingFraction\":0.4}},{\"window\":\"5h\",\"remaining\":{\"remainingFraction\":0.9}}]},{\"displayName\":\"Otro\",\"buckets\":[{\"window\":\"5h\",\"remainingFraction\":0.1}]}]}}")));
            TestMain.Eq(90, a.Percent, "Antigravity 5h");
            var m = Apply(AiQuotaReader.ParseAntigravityModels(Json.Parse("{\"clientModelConfigs\":[{\"label\":\"Gemini 3 Pro\",\"quotaInfo\":{\"remainingFraction\":0.5}},{\"label\":\"Gemini 3 Flash Lite\",\"quotaInfo\":{\"remainingFraction\":0.01}},{\"label\":\"Gemini 3 Flash\",\"quotaInfo\":{\"remainingFraction\":0.8}}]}")));
            TestMain.Eq("Pro 50; Flash 80", Rows(m), "Modelos Antigravity");
            var none = Apply(AiQuotaReader.ParseAntigravityModels(Json.Parse("{\"clientModelConfigs\":[{\"label\":\"Gemini 3 Pro\",\"quotaInfo\":{\"remainingFraction\":0}}]}")));
            TestMain.Eq(0, none.Percent, "Gemini agotado");
        }

        public static void ResetTexts()
        {
            var now = new DateTimeOffset(2026, 1, 1, 0, 0, 0, TimeSpan.Zero);
            TestMain.Eq("2h 5m", AiQuotaReader.FormatReset("2026-01-01T02:05:00Z", now), "Reset en horas");
            TestMain.Eq("3d 1h", AiQuotaReader.FormatReset("2026-01-04T01:00:00+00:00", now), "Reset en dias");
            TestMain.Eq("pronto", AiQuotaReader.FormatReset("2025-12-31T23:00:00Z", now), "Reset pasado");
            TestMain.Eq("", AiQuotaReader.FormatReset("no es fecha", now), "Reset invalido");
        }

        public static void ConfigFile()
        {
            Config c = Config.Parse("{\r\n    \"Scale\":  1.15,\r\n    \"AlwaysVisible\":  true\r\n}"); // formato de la version PowerShell
            TestMain.Eq(1.15, c.Scale, "Escala");
            TestMain.Eq(true, c.AlwaysVisible, "Siempre visible");
            TestMain.Eq(1.15, Config.Parse(c.ToJson()).Scale, "Guardar y leer");
            TestMain.Eq(1.0, Config.Parse("{\"Scale\":9}").Scale, "Escala fuera de rango");
        }

        public static void Games()
        {
            var g = new GameFps();
            Func<string, string, bool> isGame = (n, p) => g.IsGame(new GameFps.Proc { Name = n, Path = p });
            TestMain.Eq(true, isGame("cs2", ""), "Juego conocido sin ruta");
            TestMain.Eq(true, isGame("hades", @"D:\SteamLibrary\steamapps\common\Hades\hades.exe"), "Juego de Steam");
            TestMain.Eq(false, isGame("steamwebhelper", @"C:\Steam\steamapps\common\x\steamwebhelper.exe"), "Overlay de Steam");
            TestMain.Eq(false, isGame("notepad", @"C:\Windows\notepad.exe"), "App normal");
            TestMain.Eq(100, g.Smooth(1, 100), "FPS inicial");
            TestMain.Eq(100, g.Smooth(1, 10), "Pico aislado ignorado");
            TestMain.Eq(68, g.Smooth(1, 10), "Caida sostenida aceptada");
            TestMain.Eq(60, g.Smooth(2, 60), "Otro juego reinicia");
        }

        public static void Texts()
        {
            TestMain.Eq("Spotify", MediaServiceFactory.FriendlySource("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify"), "Spotify");
            TestMain.Eq("vlc", MediaServiceFactory.FriendlySource(@"C:\VLC\vlc.exe"), "Nombre de exe");
            TestMain.Eq("WH-1000XM4", BluetoothBattery.CleanName("LE_WH-1000XM4 Hands-Free AG"), "Nombre Bluetooth");
            TestMain.Eq("3:05", IslandController.Time(TimeSpan.FromSeconds(185).Ticks), "Tiempo corto");
            TestMain.Eq("1:00:09", IslandController.Time(TimeSpan.FromSeconds(3609).Ticks), "Tiempo largo");
            TestMain.Eq(63, TrayMenu.Truncate(new string('a', 90), 63).Length, "Limite del tooltip");
        }

        public static void AccentColor()
        {
            var gray = Enumerable.Repeat((byte)120, 4096).ToArray();
            TestMain.Eq(Color.FromRgb(0xE4, 0xE4, 0xE7), Palette.Accent(gray), "Caratula gris: acento neutro");
            var red = new byte[4096];
            for (int i = 0; i < red.Length; i += 4) { red[i + 2] = 90; red[i + 3] = 255; }
            Color c = Palette.Accent(red);
            TestMain.Eq(true, c.R > c.G && c.R >= 200, "Caratula roja oscura: acento rojo legible");
        }

        public static void ArtQueries()
        {
            var q = AlbumArt.Queries(new MediaSnapshot { Source = "Spotify", Artist = "Queen", Title = "Radio Ga Ga (Official Video)" });
            TestMain.Eq("Queen Radio Ga Ga", q.FirstOrDefault(), "Busqueda limpia");
            Func<string, string, string, int> count = (src, app, artist) => AlbumArt.Queries(new MediaSnapshot { Source = src, AppId = app, Artist = artist, Title = "Algo privado" }).Count;
            TestMain.Eq(0, count("YouTube", "MSEdge", "Canal"), "Video de YouTube no sale a internet");
            TestMain.Eq(0, count("Chrome", "Chrome", "Sitio"), "Video del navegador no sale a internet");
            TestMain.Eq(0, count("vlc", "vlc.exe", "Alguien"), "Archivo de VLC no sale a internet");
            TestMain.Eq(0, count("YT Music", "MSEdge", "YT Music"), "Sin artista no hay busqueda");
            TestMain.Eq(2, count("App", "AppleInc.AppleMusicWin_x!App", "Queen"), "Apple Music si");
        }
    }

    /// <summary>La isla no debe asomar sobre un juego a pantalla completa. Usa ventanas reales de otro proceso.</summary>
    internal static class FullscreenChecks
    {
        public static int Window(string[] a)
        {
            var app = new Application();
            var w = new Window { WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.Manual, Left = int.Parse(a[1]), Top = int.Parse(a[2]), Width = int.Parse(a[3]), Height = int.Parse(a[4]), Topmost = a[5] == "1", ShowInTaskbar = true };
            w.Loaded += (s, e) => w.Activate();
            var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(int.Parse(a[6])) };
            t.Tick += (s, e) => app.Shutdown();
            t.Start();
            return app.Run(w);
        }

        private static System.Diagnostics.Process Open(int x, int y, int w, int h)
        {
            var p = System.Diagnostics.Process.Start(Assembly.GetExecutingAssembly().Location, "ventana " + x + " " + y + " " + w + " " + h + " 0 25");
            // Espera a que la ventana exista de verdad, no un tiempo fijo.
            for (int i = 0; i < 80 && p.MainWindowHandle == IntPtr.Zero; i++) { System.Threading.Thread.Sleep(100); p.Refresh(); }
            System.Threading.Thread.Sleep(700);
            return p;
        }

        public static void Run()
        {
            var mon = System.Windows.Forms.Screen.PrimaryScreen.Bounds;
            int cx = mon.Width / 2;
            Func<bool> below = () => Native.IslandWin32.IsFullscreenBelowIsland(mon.Left, mon.Top, mon.Right, mon.Bottom, cx - 230, cx + 230, 48);
            var opened = new List<System.Diagnostics.Process>();
            try
            {
                TestMain.Eq(false, below(), "Escritorio libre");
                opened.Add(Open(0, 0, mon.Width, mon.Height));
                TestMain.Eq(true, below(), "Juego a pantalla completa");
                opened.Add(Open(0, mon.Height - 300, 400, 300)); // el foco pasa a otra ventana que no tapa la zona de la isla
                TestMain.Eq(false, Native.IslandWin32.IsForegroundFullscreen(IntPtr.Zero, mon.Left, mon.Top, mon.Right, mon.Bottom), "El juego ya no es la ventana activa");
                TestMain.Eq(true, below(), "Juego sin foco: la isla sigue oculta");
                opened.Add(Open(cx - 400, 0, 800, 600)); // una ventana normal encima del juego
                TestMain.Eq(false, below(), "Ventana normal encima del juego");
            }
            finally { foreach (var p in opened) { if (!p.HasExited) p.Kill(); } }
        }
    }

    /// <summary>Reproductor simulado para ver la isla sin Windows Media.</summary>
    internal sealed class FakeMedia : IMediaService
    {
        public static bool Second;
        public static int Store; // 1 o 2: canciones y caratulas inventadas para la ficha de la Store
        private static bool _paused;

        public Task<MediaSnapshot> ReadAsync(Func<string, BitmapSource> cachedArt)
        {
            var s = new MediaSnapshot { HasSession = true, IsPlaying = !_paused, Source = "Spotify", Title = "Bohemian Rhapsody", Artist = "Queen", Album = "A Night at the Opera", HasTimeline = true, EndTicks = TimeSpan.FromSeconds(355).Ticks, PosTicks = TimeSpan.FromSeconds(140).Ticks, TrackKey = "demo" };
            var px = new byte[96 * 96 * 4];
            for (int i = 0; i < px.Length; i += 4) { px[i] = 180; px[i + 1] = (byte)(i / 192 % 256); px[i + 2] = 120; px[i + 3] = 255; }
            if (Second)
            {
                s.Title = "Ocarina"; s.Artist = "Airbag"; s.Album = "El Club de la Pelea II"; s.TrackKey = "demo2";
                for (int i = 0; i < px.Length; i += 4) { px[i] = 20; px[i + 1] = (byte)(i / 384 % 128); px[i + 2] = 200; }
            }
            if (Store > 0)
            {
                bool one = Store == 1;
                s.Source = "Media Player";
                s.Title = one ? Lang.T("Luces del puerto", "Harbor Lights") : Lang.T("Mañana de verano", "Summer Morning");
                s.Artist = one ? "Marea Azul" : "Los Faroles";
                s.Album = one ? Lang.T("Costa norte", "North Coast") : Lang.T("Ventanas", "Windows Open");
                s.TrackKey = "store" + Store;
                s.Thumb = Cover(one);
                return Task.FromResult(s);
            }
            s.Thumb = BitmapSource.Create(96, 96, 96, 96, PixelFormats.Bgra32, null, px, 96 * 4);
            s.Thumb.Freeze();
            return Task.FromResult(s);
        }
        private static BitmapSource Cover(bool night)
        {
            Func<byte, byte, byte, Color> c = Color.FromRgb;
            var v = new DrawingVisual();
            using (DrawingContext d = v.RenderOpen())
            {
                d.DrawRectangle(new LinearGradientBrush(night ? c(24, 40, 120) : c(255, 120, 60), night ? c(40, 190, 220) : c(255, 200, 90), 90), null, new Rect(0, 0, 300, 300));
                d.DrawEllipse(new SolidColorBrush(night ? c(235, 245, 255) : c(255, 245, 200)), null, new Point(night ? 205 : 150, night ? 90 : 135), night ? 32 : 52, night ? 32 : 52);
                for (int i = 0; i < 3; i++)
                {
                    byte k = (byte)(i * 22);
                    var g = new StreamGeometry();
                    using (StreamGeometryContext x = g.Open())
                    {
                        x.BeginFigure(new Point(0, 190 + i * 35), true, true);
                        x.BezierTo(new Point(90, 150 + i * 35), new Point(190, 240 + i * 35), new Point(300, 180 + i * 35), true, false);
                        x.LineTo(new Point(300, 300), true, false);
                        x.LineTo(new Point(0, 300), true, false);
                    }
                    d.DrawGeometry(new SolidColorBrush(night ? c((byte)(20 - i * 5), (byte)(80 - k), (byte)(140 - k)) : c((byte)(200 - k), (byte)(80 - k), (byte)(60 - i * 12))), null, g);
                }
            }
            var b = new RenderTargetBitmap(300, 300, 96, 96, PixelFormats.Pbgra32);
            b.Render(v);
            var o = new FormatConvertedBitmap(b, PixelFormats.Bgra32, null, 0);
            o.Freeze();
            return o;
        }
        public Task ToggleAsync() { _paused = !_paused; return Task.FromResult(0); }
        public Task NextAsync() { return Task.FromResult(0); }
        public Task PreviousAsync() { return Task.FromResult(0); }
        public Task SeekAsync(long ticks) { return Task.FromResult(0); }
        public Task SetRepeatAsync(bool track) { return Task.FromResult(0); }
    }

    internal static class Demo
    {
        private const BindingFlags Any = BindingFlags.Instance | BindingFlags.NonPublic;

        /// <summary>Isla real con musica simulada durante unos segundos, para probarla con el mouse.</summary>
        public static int Live(int seconds)
        {
            LibsAssemblyResolver.Register();
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            using (var island = new IslandController(new FakeMedia()))
            {
                island.Start();
                After(seconds, app.Shutdown);
                app.Run();
            }
            return 0;
        }

        public static int Run(string png)
        {
            LibsAssemblyResolver.Register();
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            using (var island = new IslandController(new FakeMedia()))
            {
                island.Start();
                After(5, () =>
                {
                    Set(island, "_hw", new HwState { CpuPct = 23, RamPct = 61, GpuPct = 78, CpuTempC = 58, GpuTempC = 64, Fps = 144, RamUsedGb = 19.5, RamTotalGb = 32, NetDownBps = 5.2e6, NetUpBps = 3e5 });
                    Set(island, "_ai", new AiState { UpdatedAt = "12:00", Gemini = new QuotaState { Available = true, Visible = true, Percent = 94, Source = "Antigravity", Windows = Two(94, "en 3h 20m", 99, "en 2d 6h") }, Claude = new QuotaState { Available = true, Visible = true, Percent = 85, Source = "Claude Code", Windows = Two(85, "en 4h 2m", 87, "en 2d 9h") } });
                    Call(island, "ShowBluetooth", new List<BtDevice> { new BtDevice { Name = "WH-1000XM4", Percent = 70 }, new BtDevice { Name = "MX Master 3", Percent = 15 } });
                    Call(island, "ShowHardware");
                    Call(island, "ShowAi");
                    Save(island, png.Replace(".png", "-compacta.png"));
                    Call(island, "Expand");
                });
                After(6.5, () =>
                {
                    Save(island, png);
                    FakeMedia.Second = true;
                    Set(island, "_ai", new AiState { Gemini = new QuotaState { Available = true, Visible = true, Percent = 100, Windows = Two(100, "en 4h 54m", 99, "en 2d 6h") }, Claude = new QuotaState { Available = true, Visible = true, Stale = true, Percent = 100, Note = "hace 55 min", Help = "x", Windows = Two(100, "", 89, "") } });
                    Call(island, "ShowAi");
                });
                After(10, () => { Save(island, png.Replace(".png", "-2.png")); Call(island, "Collapse"); });
                After(11, () => { Save(island, png.Replace(".png", "-3.png")); new FakeMedia().ToggleAsync(); });
                After(13, () => { Save(island, png.Replace(".png", "-4.png")); Call(island, "Expand"); });
                After(14, () => { Save(island, png.Replace(".png", "-5.png")); app.Shutdown(); });
                app.Run();
            }
            return 0;
        }

        /// <summary>Dibuja la isla con datos de ejemplo para la ficha de la Store (sin temperatura de CPU: ahi casi nunca esta).</summary>
        public static int Store(string folder)
        {
            LibsAssemblyResolver.Register();
            Directory.CreateDirectory(folder);
            FakeMedia.Store = 1;
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            using (var island = new IslandController(new FakeMedia()))
            {
                ((Config)typeof(IslandController).GetField("_config", Any).GetValue(island)).AlwaysVisible = true;
                island.Start();
                string t = Lang.T("en ", "in ");
                Action<int?> data = fps =>
                {
                    Set(island, "_hw", new HwState { CpuPct = 23, RamPct = 48, GpuPct = fps == null ? 12 : 71, Fps = fps, RamUsedGb = 7.7, RamTotalGb = 16, NetDownBps = 5.2e6, NetUpBps = 3e5 });
                    Set(island, "_ai", new AiState { UpdatedAt = "12:00", Gemini = new QuotaState { Available = true, Visible = true, Percent = 94, Source = "Antigravity", Windows = Two(94, t + "3h 20m", 88, t + "2d 6h") }, Claude = new QuotaState { Available = true, Visible = true, Percent = 72, Source = "Claude Code", Windows = Two(72, t + "4h 2m", 81, t + "3d 9h") } });
                    Call(island, "ShowBluetooth", new List<BtDevice> { new BtDevice { Name = Lang.T("Audífonos", "Headphones"), Percent = 80 }, new BtDevice { Name = "Mouse", Percent = 55 } });
                    Call(island, "ShowHardware");
                    Call(island, "ShowAi");
                };
                Action<string> shot = n => Save(island, Path.Combine(folder, n + ".png"));
                // Sin refrescos reales: pisarian los datos de ejemplo.
                After(3, () => { foreach (string f in new[] { "_hwBusy", "_btBusy", "_aiBusy" }) Set(island, f, true); });
                After(5, () => { data(null); });
                After(5.8, () => { data(null); shot("1"); Call(island, "Expand"); });
                After(8, () => { data(null); shot("2"); Call(island, "Collapse"); FakeMedia.Store = 2; });
                After(11, () => { data(144); });
                After(11.8, () =>
                {
                    data(144);
                    shot("3");
                    if (Zoom != 2) // para video: valores que cambian en la barra
                        foreach (var m in new[] { new[] { 27, 48, 74, 141 }, new[] { 31, 49, 78, 138 }, new[] { 29, 49, 76, 143 }, new[] { 34, 50, 81, 146 }, new[] { 30, 50, 79, 144 } })
                        {
                            Set(island, "_hw", new HwState { CpuPct = m[0], RamPct = m[1], GpuPct = m[2], Fps = m[3], RamUsedGb = 7.7, RamTotalGb = 16, NetDownBps = 5.2e6, NetUpBps = 3e5 });
                            Call(island, "ShowHardware");
                            shot("met" + m[3]);
                        }
                    data(144);
                    Call(island, "Expand");
                });
                After(14, () => { data(144); shot("4"); if (Zoom == 2) app.Shutdown(); else Call(island, "Collapse"); });
                if (Zoom != 2) // para video: la segunda cancion tambien sin juego
                {
                    After(17, () => { data(null); });
                    After(18, () => { data(null); shot("5"); Call(island, "Expand"); });
                    After(20.5, () => { data(null); shot("6"); Call(island, "Collapse"); });
                    After(22, () => { FakeMedia.Store = 1; });
                    After(24, () => { data(null); Call(island, "Expand"); });
                    After(26.5, () =>
                    {
                        // volumen: los mismos avisos que saca la rueda del mouse
                        for (int v = 38; v <= 50; v += 2) { data(null); Call(island, "ShowVolume", v, true); shot("vol" + v); }
                        app.Shutdown();
                    });
                }
                app.Run();
            }
            return 0;
        }

        private static List<QuotaWindow> Two(int five, string r5, int week, string r7)
        {
            return new List<QuotaWindow> { new QuotaWindow { Label = "5h", Pct = five, Reset = r5 }, new QuotaWindow { Label = "7d", Pct = week, Reset = r7 } };
        }

        private static void After(double seconds, Action a)
        {
            var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
            t.Tick += (s, e) => { t.Stop(); a(); };
            t.Start();
        }

        private static void Set(object o, string field, object value) { typeof(IslandController).GetField(field, Any).SetValue(o, value); }
        private static object Call(object o, string method, params object[] args) { return typeof(IslandController).GetMethod(method, Any).Invoke(o, args); }

        // CREAISLAND_ESCALA: pixeles por unidad; con mas de 2, sin ecualizador y con su sitio en el registro (el video lo anima).
        private static readonly int Zoom = Environment.GetEnvironmentVariable("CREAISLAND_ESCALA") == "5" ? 5 : 2;

        private static void Save(IslandController island, string png)
        {
            var w = (Window)typeof(IslandController).GetField("_window", Any).GetValue(island);
            var root = (FrameworkElement)w.Content;
            w.UpdateLayout();
            if (Zoom != 2)
                foreach (string n in new[] { "Eq1", "Eq2", "Eq3" })
                {
                    var b = (System.Windows.Controls.Border)typeof(IslandController).GetMethod("Find", Any).MakeGenericMethod(typeof(System.Windows.Controls.Border)).Invoke(island, new object[] { n });
                    Point p = ((UIElement)b.Parent).TranslatePoint(new Point(), root);
                    Vector o = VisualTreeHelper.GetOffset(b);
                    Console.WriteLine("eq " + Path.GetFileName(png) + " " + n + " " + (p.X + o.X) + " " + (p.Y + o.Y) + " " + b.ActualWidth + " " + b.ActualHeight + " " + b.Background + " " + b.RenderTransformOrigin);
                    b.Opacity = 0;
                }
            var bmp = new RenderTargetBitmap((int)(root.ActualWidth * Zoom) + 2, (int)(root.ActualHeight * Zoom) + 2, 96 * Zoom, 96 * Zoom, PixelFormats.Pbgra32);
            bmp.Render(root);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(bmp));
            using (var fs = File.Create(png)) enc.Save(fs);
            Console.WriteLine(png + " " + root.ActualWidth + "x" + root.ActualHeight + " en " + w.Left + "," + w.Top);
        }
    }
}
