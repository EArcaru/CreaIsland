using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CreaIsland.Native
{

    internal static class IslandWin32 {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        public static extern IntPtr GetShellWindow();

        [DllImport("user32.dll")]
        public static extern IntPtr GetDesktopWindow();

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern int GetWindowLong(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")]
        public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

        public const int SW_SHOWNA = 8;
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        public const uint SWP_NOSIZE = 0x0001;
        public const uint SWP_NOMOVE = 0x0002;
        public const uint SWP_NOACTIVATE = 0x0010;
        public const uint SWP_SHOWWINDOW = 0x0040;
        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TRANSPARENT = 0x00000020;
        private const int WS_EX_LAYERED = 0x00080000;
        private const int WS_EX_TOOLWINDOW = 0x00000080;
        private const int WS_EX_APPWINDOW = 0x00040000;
        private const int WS_EX_NOACTIVATE = 0x08000000;
        private const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        private const int DWMWA_CLOAKED = 14;
        private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        private const int DWMWCP_DONOTROUND = 1;
        private const int DWMWA_BORDER_COLOR = 34;
        private const int DWMWA_COLOR_NONE = unchecked((int)0xFFFFFFFE);
        private static readonly uint OwnProcessId = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;

        public static void AssertTopMost(IntPtr hWnd) {
            if (hWnd == IntPtr.Zero) return;
            SetWindowPos(hWnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }

        public static void HideFromAltTab(IntPtr hWnd) {
            if (hWnd == IntPtr.Zero) return;
            int exStyle = GetWindowLong(hWnd, GWL_EXSTYLE);
            // NOACTIVATE: un clic en la isla nunca le quita el foco a un juego.
            int newStyle = (exStyle | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE) & ~WS_EX_APPWINDOW;
            if (newStyle != exStyle) {
                SetWindowLong(hWnd, GWL_EXSTYLE, newStyle);
            }
        }

        public static int[] GetCursorPosition() {
            POINT pt;
            if (GetCursorPos(out pt)) {
                return new int[] { pt.X, pt.Y };
            }
            return new int[] { -10000, -10000 };
        }

        public static bool IsForegroundFullscreen(IntPtr ownHwnd, int monLeft, int monTop, int monRight, int monBottom) {
            IntPtr fg = GetForegroundWindow();
            if (fg == IntPtr.Zero || fg == ownHwnd) return false;
            if (fg == GetShellWindow() || fg == GetDesktopWindow()) return false;
            if (!IsWindowVisible(fg) || IsIconic(fg)) return false;

            uint fgPid = 0;
            GetWindowThreadProcessId(fg, out fgPid);
            if (fgPid == OwnProcessId) return false;

            int cloaked = 0;
            if (DwmGetWindowAttribute(fg, DWMWA_CLOAKED, out cloaked, Marshal.SizeOf(typeof(int))) == 0 && cloaked != 0) {
                return false;
            }

            StringBuilder sb = new StringBuilder(128);
            GetClassName(fg, sb, sb.Capacity);
            string cls = sb.ToString();
            if (IgnoredClasses.Contains(cls)) return false;

            RECT r;
            if (DwmGetWindowAttribute(fg, DWMWA_EXTENDED_FRAME_BOUNDS, out r, Marshal.SizeOf(typeof(RECT))) != 0) {
                if (!GetWindowRect(fg, out r)) return false;
            }

            int monW = monRight - monLeft;
            int monH = monBottom - monTop;
            int winW = r.Right - r.Left;
            int winH = r.Bottom - r.Top;

            // Condicion B: pantalla completa real (ancho y alto >= 100% del monitor, tolerancia 2px)
            return (winW >= monW - 2 && winH >= monH - 2 && r.Left <= monLeft + 2 && r.Top <= monTop + 2);
        }

        /// <summary>
        /// Hay una ventana a pantalla completa justo debajo de la isla, aunque no sea la activa
        /// (juego en este monitor y foco en Discord en el otro). Recorre las ventanas de arriba abajo:
        /// decide la primera real que ocupa la zona de la isla.
        /// </summary>
        public static bool IsFullscreenBelowIsland(int monLeft, int monTop, int monRight, int monBottom, int left, int right, int bottom) {
            bool fullscreen = false;
            EnumWindows((hWnd, lParam) => {
                if (!IsWindowVisible(hWnd) || IsIconic(hWnd)) return true;
                RECT r;
                if (!GetWindowRect(hWnd, out r)) return true;
                if (r.Left >= right || r.Right <= left || r.Top >= bottom || r.Bottom <= monTop) return true;

                // Overlays (NVIDIA, Discord, Steam) cubren la pantalla siempre: no cuentan.
                int ex = GetWindowLong(hWnd, GWL_EXSTYLE);
                if ((ex & (WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) != 0) return true;
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                if (pid == OwnProcessId) return true;
                int cloaked;
                if (DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, sizeof(int)) == 0 && cloaked != 0) return true;
                StringBuilder sb = new StringBuilder(128);
                GetClassName(hWnd, sb, sb.Capacity);
                if (IgnoredClasses.Contains(sb.ToString())) return true;

                fullscreen = r.Left <= monLeft + 2 && r.Top <= monTop + 2 && r.Right >= monRight - 2 && r.Bottom >= monBottom - 2;
                return false;
            }, IntPtr.Zero);
            return fullscreen;
        }

        /// <summary>Se pulso un boton del mouse fuera de las ventanas de este proceso.</summary>
        public static bool ClickedOutside() {
            bool pressed = (GetAsyncKeyState(1) | GetAsyncKeyState(2)) != 0; // incluye clics cortos entre dos consultas
            POINT p;
            if (!pressed || !GetCursorPos(out p)) return false;
            uint pid;
            GetWindowThreadProcessId(WindowFromPoint(p), out pid);
            return pid != OwnProcessId;
        }

        [DllImport("user32.dll")]
        private static extern short GetAsyncKeyState(int key);

        [DllImport("user32.dll")]
        private static extern IntPtr WindowFromPoint(POINT p);

        public static void DisableDwmWindowChrome(IntPtr hWnd) {
            if (hWnd == IntPtr.Zero) return;
            try {
                int cornerPref = DWMWCP_DONOTROUND;
                DwmSetWindowAttribute(hWnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));
                int borderColor = DWMWA_COLOR_NONE;
                DwmSetWindowAttribute(hWnd, DWMWA_BORDER_COLOR, ref borderColor, sizeof(int));
            } catch (Exception ex) { Log.Once("Dwm", ex); }
        }

        private static readonly HashSet<string> IgnoredClasses = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "Progman",
            "WorkerW",
            "Shell_TrayWnd",
            "Shell_SecondaryTrayWnd",
            "NotifyIconOverflowWindow",
            "TopLevelWindowForOverflowXamlIsland",
            "EdgeUiInputTopWndClass",
            "ApplicationManager_ImmersiveShellWindow",
            "ForegroundStaging",
            "MultitaskingViewFrame",
            "XamlExplorerHostIslandWindow",
            "SystemTray_Main",
            "TaskListThumbnailWnd",
            "Windows.UI.Core.CoreWindow",
            "PopupHost",
            "Shell_InputSwitchTopLevelWindow"
        };

        public static void SetClickThrough(IntPtr hWnd, bool enable) {
            if (hWnd == IntPtr.Zero) return;
            int exStyle = GetWindowLong(hWnd, GWL_EXSTYLE);
            int newStyle = enable ? (exStyle | WS_EX_TRANSPARENT) : (exStyle & ~WS_EX_TRANSPARENT);
            if (newStyle != exStyle) {
                SetWindowLong(hWnd, GWL_EXSTYLE, newStyle);
            }
        }

        public static bool ShouldAutoHide(
            IntPtr ownHwnd,
            int monLeft, int monTop, int monRight, int monBottom,
            int islandLeft, int islandTop, int islandRight, int islandBottom)
        {
            IntPtr fg = GetForegroundWindow();
            if (fg == IntPtr.Zero || fg == ownHwnd) return false;
            if (fg == GetShellWindow() || fg == GetDesktopWindow()) return false;
            if (!IsWindowVisible(fg) || IsIconic(fg)) return false;

            uint fgPid = 0;
            GetWindowThreadProcessId(fg, out fgPid);
            if (fgPid == OwnProcessId) return false;

            int cloaked = 0;
            if (DwmGetWindowAttribute(fg, DWMWA_CLOAKED, out cloaked, Marshal.SizeOf(typeof(int))) == 0 && cloaked != 0) {
                return false;
            }

            StringBuilder sb = new StringBuilder(128);
            GetClassName(fg, sb, sb.Capacity);
            string cls = sb.ToString();
            if (IgnoredClasses.Contains(cls)) return false;

            int exStyle = GetWindowLong(fg, GWL_EXSTYLE);
            if ((exStyle & WS_EX_TOOLWINDOW) != 0) return false;
            if ((exStyle & WS_EX_TRANSPARENT) != 0 && (exStyle & WS_EX_NOACTIVATE) != 0) return false;

            RECT r;
            if (DwmGetWindowAttribute(fg, DWMWA_EXTENDED_FRAME_BOUNDS, out r, Marshal.SizeOf(typeof(RECT))) != 0) {
                if (!GetWindowRect(fg, out r)) return false;
            }

            int w = r.Right - r.Left;
            int h = r.Bottom - r.Top;
            if (w < 40 || h < 20) return false;

            // Verificar que la ventana activa este en el mismo monitor que la isla
            if (r.Right <= monLeft || r.Left >= monRight || r.Bottom <= monTop || r.Top >= monBottom) {
                return false;
            }

            // Condicion C: solo oculta si la ventana activa intercepta verticalmente la franja superior Y < 44px en el ancho centrado de la isla
            int zoneTop = monTop;
            int zoneBottom = monTop + 44;
            if (r.Left < islandRight && r.Right > islandLeft && r.Top < zoneBottom && r.Bottom > zoneTop) {
                return true;
            }

            // Si el borde superior esta en Y >= 44px, la isla NO se oculta jamas
            return false;
        }

        public static bool HasNonMinimizedWindow(uint targetPid) {
            if (targetPid == 0) return false;
            bool found = false;
            EnumWindows((hWnd, lParam) => {
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                if (pid != targetPid) return true;
                if (!IsWindowVisible(hWnd) || IsIconic(hWnd)) return true;
                RECT r;
                if (!GetWindowRect(hWnd, out r)) return true;
                if ((r.Right - r.Left) >= 200 && (r.Bottom - r.Top) >= 150) {
                    found = true;
                    return false;
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        public static string DetectBrowserMediaSource(string browserName) {
            if (string.IsNullOrEmpty(browserName)) return "";
            string targetProc = browserName.IndexOf("edge", StringComparison.OrdinalIgnoreCase) >= 0 ? "msedge"
                              : browserName.IndexOf("chrome", StringComparison.OrdinalIgnoreCase) >= 0 ? "chrome"
                              : "";
            if (string.IsNullOrEmpty(targetProc)) return "";

            var pids = new HashSet<uint>();
            try {
                foreach (var p in System.Diagnostics.Process.GetProcessesByName(targetProc)) {
                    using (p) pids.Add((uint)p.Id);
                }
            } catch (Exception ex) { Log.Once("Browser", ex); return ""; }
            if (pids.Count == 0) return "";

            string matched = "";
            StringBuilder sb = new StringBuilder(512);

            EnumWindows((hWnd, lParam) => {
                if (!IsWindowVisible(hWnd)) return true;
                uint pid = 0;
                GetWindowThreadProcessId(hWnd, out pid);
                if (!pids.Contains(pid)) return true;

                sb.Clear();
                int len = GetWindowText(hWnd, sb, sb.Capacity);
                if (len <= 0) return true;
                string title = sb.ToString();

                if (title.IndexOf("YouTube Music", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("music.youtube.com", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "YT Music";
                    return false;
                }
                if (title.IndexOf("Disney+", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("disneyplus.com", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "Disney+";
                    return false;
                }
                if (title.IndexOf("Netflix", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("netflix.com", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "Netflix";
                    return false;
                }
                if (title.IndexOf("Twitch", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("twitch.tv", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "Twitch";
                    return false;
                }
                if (title.IndexOf("Kick", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("kick.com", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "Kick";
                    return false;
                }
                if (title.IndexOf("YouTube", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("youtube.com", StringComparison.OrdinalIgnoreCase) >= 0) {
                    matched = "YouTube";
                    return false;
                }
                if (string.IsNullOrEmpty(matched)) {
                    if (title.IndexOf("Prime Video", StringComparison.OrdinalIgnoreCase) >= 0) matched = "Prime Video";
                    else if (title.IndexOf("Spotify", StringComparison.OrdinalIgnoreCase) >= 0) matched = "Spotify";
                }
                return true;
            }, IntPtr.Zero);

            return matched;
        }
    }
}
