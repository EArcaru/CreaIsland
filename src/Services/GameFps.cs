using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Text.RegularExpressions;
using CreaIsland.Native;
using Microsoft.Win32;

namespace CreaIsland.Services
{
    /// <summary>
    /// FPS pasivos del juego activo (ETW, sin inyectar DLL ni abrir el proceso del juego).
    /// La sesion ETW solo existe mientras hay un juego con ventana abierta.
    /// </summary>
    internal sealed class GameFps
    {
        internal sealed class Proc
        {
            public string Name = "";
            public string Path = "";
        }

        private static readonly HashSet<string> Excluded = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "brave", "chrome", "msedge", "firefox", "opera", "discord", "obs64", "explorer", "dwm", "csrss",
            "powershell", "pwsh", "upc", "gamebar", "gamebarftserver", "exitlag"
        };
        private static readonly string[] ExcludedParts =
        {
            "leagueclient", "riotclient", "riot", "steam", "epicgames", "battlenet", "battle.net", "eaapp", "eadesktop",
            "ubisoft", "gog", "xbox", "blitz", "overwolf", "porofessor", "mobalytics", "webhelper", "webview", "cef",
            "crashhandler", "antigravity", "spotify", "electron", "exitlag", "gamebar"
        };
        private static readonly HashSet<string> KnownGames = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "league of legends", "valorant-win64-shipping", "wow", "wowclassic", "wowt", "cs2", "dota2",
            "fortniteclient-win64-shipping", "r5apex", "overwatch", "genshinimpact"
        };
        private static readonly Regex LibraryPath = new Regex(
            @"\\(SteamApps\\common|Riot Games\\League of Legends\\Game|Epic Games|XboxGames|World of Warcraft|MuOnline)\\",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);
        private static readonly Regex SystemPath = new Regex(
            @"^[A-Z]:\\Windows\\|\\AppData\\Local\\Programs\\", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private HashSet<string> _barPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private HashSet<string> _barNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private DateTime _barSync = DateTime.MinValue;
        private Dictionary<uint, Proc> _procs = new Dictionary<uint, Proc>();
        private DateTime _procSync = DateTime.MinValue;
        private DateTime _lastGame = DateTime.MinValue;
        private double? _ema;
        private uint _activePid;
        private bool _skippedOutlier, _diagLogged;
        private int _polls;

        private readonly bool _allowed = !StorePackage.Active || StorePackage.CanMeasureFps();

        public int? Read()
        {
            if (!_allowed) return null;
            DateTime now = DateTime.UtcNow;
            if ((now - _barSync).TotalSeconds >= 60) { _barSync = now; SyncGameBar(); }
            if ((now - _procSync).TotalSeconds >= 4) { _procSync = now; SyncProcesses(); }

            List<uint> games = _procs.Where(kv => IsGame(kv.Value) && IslandWin32.HasNonMinimizedWindow(kv.Key)).Select(kv => kv.Key).ToList();
            if (games.Count == 0)
            {
                // Al salir del juego el contador se oculta al instante; la sesion ETW se cierra a los 10 s.
                _ema = null;
                _activePid = 0;
                if ((now - _lastGame).TotalSeconds > 10) EtwFpsMonitor.Stop();
                return null;
            }
            _lastGame = now;

            Dictionary<uint, int> all = EtwFpsMonitor.ReadAllPidFps();
            uint fg = EtwFpsMonitor.GetForegroundPid();
            uint pid = 0;
            int fps = 0;
            string source = "";
            foreach (uint g in games)
            {
                int f;
                if (!all.TryGetValue(g, out f) || f <= 0) continue;
                if (g == fg) { pid = g; fps = f; source = "ETW-FG"; break; }
                if (f > fps) { pid = g; fps = f; source = "ETW-BG"; }
            }
            if (fps == 0 && !StorePackage.Active)
            {
                // Sin ETW (sin admin o juego protegido): ritmo de composicion de DWM.
                fps = EtwFpsMonitor.ReadDwmTimingFps();
                pid = games.Contains(fg) ? fg : games[0];
                source = "DWM-Timing";
            }
            if (!_diagLogged && (++_polls >= 3 || fps > 0))
            {
                _diagLogged = true;
                Log.Trace("FpsDiag: " + EtwFpsMonitor.GetDiagSummary() + " Fuente=" + source + " Fps=" + fps);
            }
            if (fps == 0) { _ema = null; _activePid = 0; return null; }
            return Smooth(pid, fps);
        }

        internal int Smooth(uint pid, double raw)
        {
            if (pid != _activePid) { _activePid = pid; _ema = null; }
            if (_ema == null) { _ema = raw; _skippedOutlier = false; }
            else
            {
                double cur = _ema.Value;
                bool outlier = cur >= 15.0 && (raw < cur * 0.35 || raw > cur * 2.2);
                if (outlier && !_skippedOutlier) _skippedOutlier = true; // un pico aislado se ignora; dos seguidos ya no
                else { _skippedOutlier = false; _ema = 0.35 * raw + 0.65 * cur; }
            }
            return (int)Math.Max(1, Math.Min(1000, Math.Round(_ema.Value)));
        }

        internal bool IsGame(Proc p)
        {
            if (string.IsNullOrEmpty(p.Name)) return false;
            if (KnownGames.Contains(p.Name)) return true;
            if (IsExcluded(p)) return false;
            return _barNames.Contains(p.Name) || (p.Path.Length > 0 && (_barPaths.Contains(p.Path) || LibraryPath.IsMatch(p.Path)));
        }

        private static bool IsExcluded(Proc p)
        {
            if (p.Path.Length > 0 && SystemPath.IsMatch(p.Path)) return true;
            if (Excluded.Contains(p.Name)) return true;
            if (p.Name.StartsWith("nvidia", StringComparison.OrdinalIgnoreCase) || p.Name.StartsWith("amd", StringComparison.OrdinalIgnoreCase)) return true;
            return ExcludedParts.Any(x => p.Name.IndexOf(x, StringComparison.OrdinalIgnoreCase) >= 0);
        }

        // Juegos registrados por la Game Bar de Windows.
        private void SyncGameBar()
        {
            var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (RegistryKey root = Registry.CurrentUser.OpenSubKey(@"System\GameConfigStore\Children"))
            {
                if (root != null)
                {
                    foreach (string sub in root.GetSubKeyNames())
                    {
                        using (RegistryKey k = root.OpenSubKey(sub))
                        {
                            string p = k == null ? null : k.GetValue("MatchedExeFullPath") as string;
                            if (string.IsNullOrWhiteSpace(p)) continue;
                            paths.Add(p.Trim());
                            names.Add(NameOf(p.Trim()));
                        }
                    }
                }
            }
            names.Remove("");
            _barPaths = paths;
            _barNames = names;
        }

        // Los nombres salen de una sola llamada al sistema. La ruta se pide por WMI (sin abrir handles
        // sobre procesos con anticheat) y solo cuando aparecen procesos nuevos.
        private void SyncProcesses()
        {
            var live = new Dictionary<uint, string>();
            foreach (Process p in Process.GetProcesses())
            {
                using (p) live[(uint)p.Id] = p.ProcessName;
            }
            bool changed = live.Any(kv => { Proc old; return !_procs.TryGetValue(kv.Key, out old) || !old.Name.Equals(kv.Value, StringComparison.OrdinalIgnoreCase); });
            var next = new Dictionary<uint, Proc>();
            foreach (KeyValuePair<uint, string> kv in live)
            {
                Proc old;
                next[kv.Key] = _procs.TryGetValue(kv.Key, out old) && old.Name.Equals(kv.Value, StringComparison.OrdinalIgnoreCase)
                    ? old : new Proc { Name = kv.Value };
            }
            _procs = next;
            if (!changed) return;
            using (var q = new ManagementObjectSearcher("SELECT ProcessId, ExecutablePath FROM Win32_Process"))
            using (ManagementObjectCollection rows = q.Get())
            {
                foreach (ManagementBaseObject o in rows)
                {
                    Proc p;
                    if (next.TryGetValue(Convert.ToUInt32(o["ProcessId"]), out p)) p.Path = o["ExecutablePath"] as string ?? "";
                }
            }
        }

        private static string NameOf(string path)
        {
            try { return Path.GetFileNameWithoutExtension(path); }
            catch (ArgumentException) { return ""; }
        }
    }
}
