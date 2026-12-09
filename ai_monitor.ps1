#requires -Version 5.1
<#
.SYNOPSIS
    Dynamic Island nativa para Windows 11 (WPF + WinRT Windows.Media.Control).
.DESCRIPTION
    Capsula compacta centrada en la parte superior del monitor principal con:
      - Caratula redondeada (32x32), titulo/artista y controles rapidos (Spotify / Edge / Chrome)
      - Indicadores de cuota/uso en tiempo real para Gemini (Antigravity / Gemini CLI) y Claude (Claude Code / Desktop)
      - Expansion suave al pasar el cursor (hover) con detalle completo
      - Icono en la bandeja del sistema con controles, modo TopMost y recentrado
    100% PowerShell + WinRT/WPF nativo, sin Python ni dependencias externas.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ScriptDir = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:StartupLogPath = Join-Path $script:ScriptDir 'startup.log'
$script:ErrorLogPath   = Join-Path $script:ScriptDir 'last_error.log'
$script:ConfigPath     = Join-Path $script:ScriptDir 'config.json'

function Read-IslandConfig {
    $scale = 1.0
    $alwaysVisible = $false
    if (Test-Path $script:ConfigPath) {
        try {
            $cfg = Get-Content -Path $script:ConfigPath -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($cfg -and $null -ne $cfg.Scale) {
                $v = [double]$cfg.Scale
                if ($v -ge 0.80 -and $v -le 1.35) { $scale = $v }
            }
            if ($cfg -and $null -ne $cfg.PSObject.Properties['AlwaysVisible']) {
                $alwaysVisible = [bool]$cfg.AlwaysVisible
            }
        } catch {}
    }
    return [PSCustomObject]@{ Scale = $scale; AlwaysVisible = $alwaysVisible }
}

function Save-IslandConfig {
    param(
        [double]$Scale = $script:UiScale,
        [bool]$AlwaysVisible = $script:AlwaysVisible
    )
    try {
        [PSCustomObject]@{ Scale = $Scale; AlwaysVisible = $AlwaysVisible } | ConvertTo-Json | Out-File -FilePath $script:ConfigPath -Encoding UTF8 -Force
    } catch {}
}

$script:InitConfig    = Read-IslandConfig
$script:UiScale       = $script:InitConfig.Scale
$script:AlwaysVisible = [bool]$script:InitConfig.AlwaysVisible

# Instancia unica por sesion de usuario (antes de limpiar startup.log)
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\CustomAIMonitorDynamicIsland', [ref]$createdNew)
if (-not $createdNew) {
    exit 0
}

function Write-Trace {
    param([string]$Msg)
    try {
        "$(Get-Date -Format 'HH:mm:ss.fff') $Msg" | Out-File -FilePath $script:StartupLogPath -Encoding UTF8 -Append
    } catch {}
}
Remove-Item -Path $script:StartupLogPath -Force -ErrorAction SilentlyContinue
Write-Trace '0:Start'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Runtime.WindowsRuntime

# Win32 helpers: ShowWindow (SW_SHOWNA), click-through (WS_EX_TRANSPARENT) y Smart Auto-Hide (EnumWindows)
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class IslandWin32 {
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
        int newStyle = (exStyle | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW;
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

    public static void DisableDwmWindowChrome(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) return;
        try {
            int cornerPref = DWMWCP_DONOTROUND;
            DwmSetWindowAttribute(hWnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));
            int borderColor = DWMWA_COLOR_NONE;
            DwmSetWindowAttribute(hWnd, DWMWA_BORDER_COLOR, ref borderColor, sizeof(int));
        } catch {}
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
                try { pids.Add((uint)p.Id); } catch {} finally { p.Dispose(); }
            }
        } catch { return ""; }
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

public static class AmdAdlReader {
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate IntPtr ADL_MAIN_MALLOC_CALLBACK(int size);

    [StructLayout(LayoutKind.Sequential)]
    private struct ADLTemperature {
        public int Size;
        public int Temperature;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ADLPMActivity {
        public int Size;
        public int EngineClock;
        public int MemoryClock;
        public int Vddc;
        public int ActivityPercent;
        public int CurrentPerformanceLevel;
        public int CurrentBusSpeed;
        public int CurrentBusLanes;
        public int MaximumBusLanes;
        public int Reserved;
    }

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL_Main_Control_Create(ADL_MAIN_MALLOC_CALLBACK callback, int enumConnectedAdapters);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL_Main_Control_Destroy();

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL_Adapter_NumberOfAdapters_Get(ref int numAdapters);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL_Overdrive5_Temperature_Get(int iAdapterIndex, int iThermalControllerIndex, ref ADLTemperature lpTemperature);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL_Overdrive5_CurrentActivity_Get(int iAdapterIndex, ref ADLPMActivity lpActivity);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL2_Main_Control_Create(ADL_MAIN_MALLOC_CALLBACK callback, int enumConnectedAdapters, out IntPtr context);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL2_Main_Control_Destroy(IntPtr context);

    [DllImport("atiadlxx.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int ADL2_OverdriveN_Temperature_Get(IntPtr context, int iAdapterIndex, int iTemperatureType, ref int iTemp);

    private static readonly ADL_MAIN_MALLOC_CALLBACK _alloc = (size) => Marshal.AllocHGlobal(size);
    private static bool _initialized = false;
    private static bool _adl1Ok = false;
    private static int _adapterIdx = -1;
    private static IntPtr _adl2Ctx = IntPtr.Zero;

    public static void Init() {
        if (_initialized) return;
        _initialized = true;
        try {
            if (ADL_Main_Control_Create(_alloc, 1) == 0) {
                _adl1Ok = true;
                int n = 0;
                ADL_Adapter_NumberOfAdapters_Get(ref n);
                for (int i = 0; i < n; i++) {
                    var t = new ADLTemperature { Size = Marshal.SizeOf(typeof(ADLTemperature)) };
                    if (ADL_Overdrive5_Temperature_Get(i, 0, ref t) == 0 && t.Temperature > 0) {
                        _adapterIdx = i;
                        break;
                    }
                }
            }
            if (_adapterIdx < 0) {
                IntPtr ctx;
                if (ADL2_Main_Control_Create(_alloc, 1, out ctx) == 0 && ctx != IntPtr.Zero) {
                    _adl2Ctx = ctx;
                    for (int i = 0; i < 8; i++) {
                        int t = 0;
                        if (ADL2_OverdriveN_Temperature_Get(_adl2Ctx, i, 1, ref t) == 0 && t > 0) {
                            _adapterIdx = i;
                            break;
                        }
                    }
                }
            }
        } catch {}
    }

    public static int[] ReadGpuMetrics() {
        // Returns [gpuTempC (-1 if N/A), gpuPercent (-1 if N/A)]
        int tempC = -1;
        int gpuPct = -1;
        try {
            if (!_initialized) Init();
            if (_adl1Ok && _adapterIdx >= 0) {
                var t = new ADLTemperature { Size = Marshal.SizeOf(typeof(ADLTemperature)) };
                if (ADL_Overdrive5_Temperature_Get(_adapterIdx, 0, ref t) == 0 && t.Temperature > 0) {
                    tempC = (int)Math.Round(t.Temperature / 1000.0);
                }
                var a = new ADLPMActivity { Size = Marshal.SizeOf(typeof(ADLPMActivity)) };
                if (ADL_Overdrive5_CurrentActivity_Get(_adapterIdx, ref a) == 0 && a.ActivityPercent >= 0 && a.ActivityPercent <= 100) {
                    gpuPct = a.ActivityPercent;
                }
            } else if (_adl2Ctx != IntPtr.Zero && _adapterIdx >= 0) {
                int t = 0;
                if (ADL2_OverdriveN_Temperature_Get(_adl2Ctx, _adapterIdx, 1, ref t) == 0 && t > 0) {
                    tempC = (t > 1000) ? (int)Math.Round(t / 1000.0) : t;
                }
            }
        } catch {}
        return new int[] { tempC, gpuPct };
    }

    public static void Shutdown() {
        try { if (_adl2Ctx != IntPtr.Zero) { ADL2_Main_Control_Destroy(_adl2Ctx); _adl2Ctx = IntPtr.Zero; } } catch {}
        try { if (_adl1Ok) { ADL_Main_Control_Destroy(); _adl1Ok = false; } } catch {}
    }
}

public static class EtwFpsMonitor {
    private const string SessionName = "CreaIslandFpsEtw";
    private const uint WNODE_FLAG_TRACED_GUID = 0x00020000;
    private const uint EVENT_TRACE_REAL_TIME_MODE = 0x00000100;
    private const uint EVENT_TRACE_CONTROL_STOP = 1;
    private const uint EVENT_CONTROL_CODE_ENABLE_PROVIDER = 1;
    private const byte TRACE_LEVEL_VERBOSE = 5;
    private const ulong KEYWORD_ALL = 0xFFFFFFFFFFFFFFFFUL;
    private const ulong KEYWORD_DWMCORE = 0x000200FFUL;
    private const uint PROCESS_TRACE_MODE_REAL_TIME = 0x00000100;
    private const uint PROCESS_TRACE_MODE_EVENT_RECORD = 0x10000000;
    private static readonly ulong INVALID_PROCESSTRACE_HANDLE = unchecked((ulong)-1);

    private static readonly Guid DxgiProviderGuid = new Guid("CA11C036-0102-4A2D-A6AD-F03CFED5D3C9");
    private static readonly Guid D3d9ProviderGuid = new Guid("783ACA0A-790E-4D7F-8451-AA850511C6B9");
    private static readonly Guid DwmCoreProviderGuid = new Guid("9E9BBA3C-2E38-40CB-99F4-9E8281425164");
    private static readonly int DxgiData1 = unchecked((int)0xCA11C036);
    private const int D3d9Data1 = 0x783ACA0A;
    private static readonly int DwmCoreData1 = unchecked((int)0x9E9BBA3C);

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate void EventRecordCallbackDelegate(IntPtr eventRecord);

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate bool BufferCallbackDelegate(IntPtr logfile);

    [StructLayout(LayoutKind.Sequential)]
    private struct WNODE_HEADER {
        public uint BufferSize;
        public uint ProviderId;
        public ulong HistoricalContext;
        public long TimeStamp;
        public Guid Guid;
        public uint ClientContext;
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct EVENT_TRACE_PROPERTIES {
        public WNODE_HEADER Wnode;
        public uint BufferSize;
        public uint MinimumBuffers;
        public uint MaximumBuffers;
        public uint MaximumFileSize;
        public uint LogFileMode;
        public uint FlushTimer;
        public uint EnableFlags;
        public int AgeLimit;
        public uint NumberOfBuffers;
        public uint FreeBuffers;
        public uint EventsLost;
        public uint BuffersWritten;
        public uint LogBuffersLost;
        public uint RealTimeBuffersLost;
        public IntPtr LoggerThreadId;
        public uint LogFileNameOffset;
        public uint LoggerNameOffset;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct EVENT_TRACE_HEADER {
        public ushort Size;
        public ushort FieldTypeFlags;
        public uint Version;
        public uint ThreadId;
        public uint ProcessId;
        public long TimeStamp;
        public Guid Guid;
        public uint KernelTime;
        public uint UserTime;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct EVENT_TRACE {
        public EVENT_TRACE_HEADER Header;
        public uint InstanceId;
        public uint ParentInstanceId;
        public Guid ParentGuid;
        public IntPtr MofData;
        public uint MofLength;
        public uint ClientContext;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SYSTEMTIME {
        public ushort wYear, wMonth, wDayOfWeek, wDay, wHour, wMinute, wSecond, wMilliseconds;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct TIME_ZONE_INFORMATION {
        public int Bias;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)]
        public short[] StandardName;
        public SYSTEMTIME StandardDate;
        public int StandardBias;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)]
        public short[] DaylightName;
        public SYSTEMTIME DaylightDate;
        public int DaylightBias;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct TRACE_LOGFILE_HEADER {
        public uint BufferSize;
        public uint Version;
        public uint ProviderVersion;
        public uint NumberOfProcessors;
        public long EndTime;
        public uint TimerResolution;
        public uint MaximumFileSize;
        public uint LogFileMode;
        public uint BuffersWritten;
        public Guid LogInstanceGuid;
        public IntPtr LoggerName;
        public IntPtr LogFileName;
        public TIME_ZONE_INFORMATION TimeZone;
        public long BootTime;
        public long PerfFreq;
        public long StartTime;
        public uint ReservedFlags;
        public uint BuffersLost;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct EVENT_TRACE_LOGFILEW {
        [MarshalAs(UnmanagedType.LPWStr)]
        public string LogFileName;
        [MarshalAs(UnmanagedType.LPWStr)]
        public string LoggerName;
        public long CurrentTime;
        public uint BuffersRead;
        public uint ProcessTraceMode;
        public EVENT_TRACE CurrentEvent;
        public TRACE_LOGFILE_HEADER LogfileHeader;
        public IntPtr BufferCallback;
        public uint BufferSize;
        public uint Filled;
        public uint EventsLost;
        public EventRecordCallbackDelegate EventRecordCallback;
        public uint IsKernelTrace;
        public IntPtr Context;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct UNSIGNED_RATIO {
        public uint uiNumerator;
        public uint uiDenominator;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct DWM_TIMING_INFO {
        public uint cbSize;
        public UNSIGNED_RATIO rateRefresh;
        public ulong qpcRefreshPeriod;
        public UNSIGNED_RATIO rateCompose;
        public ulong qpcVBlank;
        public ulong cRefresh;
        public uint cDXRefresh;
        public ulong qpcCompose;
        public ulong cFrame;
        public uint cDXPresent;
        public ulong cRefreshFrame;
        public ulong cFrameSubmitted;
        public uint cDXPresentSubmitted;
        public ulong cFrameConfirmed;
        public uint cDXPresentConfirmed;
        public ulong cRefreshConfirmed;
        public uint cDXRefreshConfirmed;
        public ulong cFramesLate;
        public ulong cFramesOutstanding;
        public ulong cFrameDisplayed;
        public ulong qpcFrameDisplayed;
        public ulong cRefreshFrameDisplayed;
        public ulong cFrameComplete;
        public ulong qpcFrameComplete;
        public ulong cFramePending;
        public ulong qpcFramePending;
        public ulong cFramesDisplayed;
        public ulong cFramesComplete;
        public ulong cFramesPending;
        public ulong cFramesAvailable;
        public ulong cFramesDropped;
        public ulong cFramesMissed;
        public ulong cRefreshNextDisplayed;
        public ulong cRefreshNextPresented;
        public ulong cRefreshesDisplayed;
        public ulong cRefreshesPresented;
        public ulong cRefreshStarted;
        public ulong cPixelsReceived;
        public ulong cPixelsDrawn;
        public ulong cBuffersEmpty;
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetCompositionTimingInfo(IntPtr hwnd, ref DWM_TIMING_INFO pTimingInfo);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    private static extern uint StartTraceW(out ulong sessionHandle, string sessionName, IntPtr properties);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    private static extern uint ControlTraceW(ulong sessionHandle, string sessionName, IntPtr properties, uint controlCode);

    [DllImport("advapi32.dll")]
    private static extern uint EnableTraceEx2(ulong sessionHandle, ref Guid providerId, uint controlCode, byte level, ulong matchAnyKeyword, ulong matchAllKeyword, uint timeout, IntPtr enableParameters);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    private static extern ulong OpenTraceW(IntPtr logfile);

    [DllImport("advapi32.dll")]
    private static extern uint ProcessTrace(ulong[] handleArray, uint handleCount, IntPtr startTime, IntPtr endTime);

    [DllImport("advapi32.dll")]
    private static extern uint CloseTrace(ulong traceHandle);

    private struct EventBatch {
        public int Count;
        public long FirstTs;
        public long LastTs;
    }

    private static readonly object _lock = new object();
    private static readonly Dictionary<uint, Dictionary<int, EventBatch>> _pidEventFrames = new Dictionary<uint, Dictionary<int, EventBatch>>();
    private static readonly HashSet<string> _desktopClasses = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "ApplicationManager_ImmersiveShellWindow"
    };
    private static bool _started = false;
    private static bool _running = false;
    private static bool _traceThreadDone = false;
    private static uint _lastStartRc = 0;
    private static uint _lastProcessRc = 0;
    private static long _bufferCallbacks = 0;
    private static long _totalCallbacks = 0;
    private static ulong _prevDwmFrame = 0;
    private static uint _prevDxPresent = 0;
    private static long _prevDwmTicks = 0;
    private static ulong _sessionHandle = 0;
    private static ulong _traceHandle = unchecked((ulong)-1);
    private static IntPtr _logfilePtr = IntPtr.Zero;
    private static IntPtr _loggerNamePtr = IntPtr.Zero;
    private static EventRecordCallbackDelegate _pinnedCallback = null;
    private static BufferCallbackDelegate _pinnedBufCallback = null;
    private static System.Threading.Thread _traceThread = null;
    private static readonly System.Diagnostics.Stopwatch _sw = System.Diagnostics.Stopwatch.StartNew();
    private static long _lastReadTicks = 0;
    private static readonly uint _ownPid = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;

    private static IntPtr AllocTraceProperties(out int totalSize) {
        int propsSize = Marshal.SizeOf(typeof(EVENT_TRACE_PROPERTIES));
        int nameBytes = (SessionName.Length + 2) * 2;
        totalSize = propsSize + nameBytes + 512;
        IntPtr ptr = Marshal.AllocHGlobal(totalSize);
        for (int i = 0; i < totalSize; i++) Marshal.WriteByte(ptr, i, 0);

        EVENT_TRACE_PROPERTIES props = new EVENT_TRACE_PROPERTIES();
        props.Wnode.BufferSize = (uint)totalSize;
        props.Wnode.ClientContext = 1;
        props.Wnode.Flags = WNODE_FLAG_TRACED_GUID;
        props.BufferSize = 64;
        props.MinimumBuffers = 2;
        props.MaximumBuffers = 16;
        props.LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
        props.FlushTimer = 1;
        props.LoggerNameOffset = (uint)propsSize;
        Marshal.StructureToPtr(props, ptr, false);
        return ptr;
    }

    private static void OnEventRecord(IntPtr recordPtr) {
        if (recordPtr == IntPtr.Zero) return;
        System.Threading.Interlocked.Increment(ref _totalCallbacks);
        try {
            int data1 = Marshal.ReadInt32(recordPtr, 24);
            ushort eventId = (ushort)Marshal.ReadInt16(recordPtr, 40);
            int provTag = 0;
            if (data1 == DxgiData1 && (eventId == 42 || eventId == 43 || eventId == 44 || eventId == 45 || eventId == 46 || eventId == 54 || eventId == 55 || eventId == 64 || eventId == 65)) {
                provTag = 1;
            } else if (data1 == DwmCoreData1 && (eventId == 15 || eventId == 16 || eventId == 45 || eventId == 46 || eventId == 61 || eventId == 62 || eventId == 63 || eventId == 65)) {
                provTag = 2;
            } else if (data1 == D3d9Data1 && eventId == 1) {
                provTag = 3;
            }
            if (provTag == 0) return;

            uint pid = (uint)Marshal.ReadInt32(recordPtr, 12);
            if (pid == 0 || pid == _ownPid) return;

            long evTs = Marshal.ReadInt64(recordPtr, 16);
            int key = (provTag << 16) | eventId;
            lock (_lock) {
                Dictionary<int, EventBatch> evMap;
                if (!_pidEventFrames.TryGetValue(pid, out evMap)) {
                    evMap = new Dictionary<int, EventBatch>();
                    _pidEventFrames[pid] = evMap;
                }
                EventBatch b;
                if (!evMap.TryGetValue(key, out b)) {
                    b.Count = 1;
                    b.FirstTs = evTs;
                    b.LastTs = evTs;
                } else {
                    b.Count++;
                    if (evTs > 0 && (b.FirstTs <= 0 || evTs < b.FirstTs)) b.FirstTs = evTs;
                    if (evTs > b.LastTs) b.LastTs = evTs;
                }
                evMap[key] = b;
            }
        } catch {}
    }

    private static bool OnBufferCallback(IntPtr logfilePtr) {
        System.Threading.Interlocked.Increment(ref _bufferCallbacks);
        return _running;
    }

    public static int ReadDwmTimingFps() {
        try {
            DWM_TIMING_INFO ti = new DWM_TIMING_INFO();
            ti.cbSize = (uint)Marshal.SizeOf(typeof(DWM_TIMING_INFO));
            if (DwmGetCompositionTimingInfo(IntPtr.Zero, ref ti) != 0) return 0;

            long nowTicks = _sw.ElapsedTicks;
            ulong curFrame = ti.cFrame;
            uint curDx = ti.cDXPresent;
            if (_prevDwmTicks == 0 || curFrame < _prevDwmFrame) {
                _prevDwmFrame = curFrame;
                _prevDxPresent = curDx;
                _prevDwmTicks = nowTicks;
                return 0;
            }
            double dtSec = (double)(nowTicks - _prevDwmTicks) / System.Diagnostics.Stopwatch.Frequency;
            if (dtSec < 0.25) return 0;
            ulong dFrames = curFrame - _prevDwmFrame;
            ulong dDx = (curDx >= _prevDxPresent) ? (ulong)(curDx - _prevDxPresent) : 0UL;
            ulong best = (dDx > dFrames) ? dDx : dFrames;
            _prevDwmFrame = curFrame;
            _prevDxPresent = curDx;
            _prevDwmTicks = nowTicks;
            int fps = (int)Math.Round(best / dtSec);
            return (fps > 0 && fps <= 1000) ? fps : 0;
        } catch {
            return 0;
        }
    }

    public static string GetDiagSummary() {
        return string.Format("Running={0} StartRc={1} Done={2} ProcRc={3} BufCB={4} Callbacks={5}", _running, _lastStartRc, _traceThreadDone, _lastProcessRc, System.Threading.Interlocked.Read(ref _bufferCallbacks), System.Threading.Interlocked.Read(ref _totalCallbacks));
    }

    public static void EnsureStarted() {
        if (_started) return;
        lock (_lock) {
            if (_started) return;
            _started = true;
        }
        try {
            int totalSize;
            IntPtr stopProps = AllocTraceProperties(out totalSize);
            try { ControlTraceW(0, SessionName, stopProps, EVENT_TRACE_CONTROL_STOP); } finally { Marshal.FreeHGlobal(stopProps); }

            IntPtr startProps = AllocTraceProperties(out totalSize);
            uint rc;
            try { rc = StartTraceW(out _sessionHandle, SessionName, startProps); } finally { Marshal.FreeHGlobal(startProps); }
            _lastStartRc = rc;
            if (rc != 0) return;

            Guid dxgi = DxgiProviderGuid;
            EnableTraceEx2(_sessionHandle, ref dxgi, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_VERBOSE, KEYWORD_ALL, 0, 0, IntPtr.Zero);
            Guid d3d9 = D3d9ProviderGuid;
            EnableTraceEx2(_sessionHandle, ref d3d9, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_VERBOSE, KEYWORD_ALL, 0, 0, IntPtr.Zero);
            Guid dwmCore = DwmCoreProviderGuid;
            EnableTraceEx2(_sessionHandle, ref dwmCore, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_VERBOSE, KEYWORD_DWMCORE, 0, 0, IntPtr.Zero);

            _pinnedCallback = new EventRecordCallbackDelegate(OnEventRecord);
            _pinnedBufCallback = new BufferCallbackDelegate(OnBufferCallback);
            IntPtr cbPtr = Marshal.GetFunctionPointerForDelegate(_pinnedCallback);
            IntPtr bufCbPtr = Marshal.GetFunctionPointerForDelegate(_pinnedBufCallback);

            // Buffer nativo exacto para EVENT_TRACE_LOGFILEW (x64 = 448 bytes; evita errores de marshaling con arrays internos nulos)
            int lfSize = (IntPtr.Size == 8) ? 448 : 424;
            _logfilePtr = Marshal.AllocHGlobal(lfSize);
            for (int i = 0; i < lfSize; i++) Marshal.WriteByte(_logfilePtr, i, 0);
            _loggerNamePtr = Marshal.StringToHGlobalUni(SessionName);

            int modeFlags = unchecked((int)(PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD));
            if (IntPtr.Size == 8) {
                Marshal.WriteIntPtr(_logfilePtr, 8, _loggerNamePtr);
                Marshal.WriteInt32(_logfilePtr, 28, modeFlags);
                Marshal.WriteIntPtr(_logfilePtr, 400, bufCbPtr);
                Marshal.WriteIntPtr(_logfilePtr, 424, cbPtr);
            } else {
                Marshal.WriteIntPtr(_logfilePtr, 4, _loggerNamePtr);
                Marshal.WriteInt32(_logfilePtr, 20, modeFlags);
                Marshal.WriteIntPtr(_logfilePtr, 396, bufCbPtr);
                Marshal.WriteIntPtr(_logfilePtr, 412, cbPtr);
            }

            _traceHandle = OpenTraceW(_logfilePtr);
            if (_traceHandle == INVALID_PROCESSTRACE_HANDLE) {
                Stop();
                return;
            }

            _running = true;
            _traceThreadDone = false;
            _lastReadTicks = _sw.ElapsedTicks;
            _traceThread = new System.Threading.Thread(() => {
                try {
                    ulong[] handles = new ulong[] { _traceHandle };
                    _lastProcessRc = ProcessTrace(handles, 1, IntPtr.Zero, IntPtr.Zero);
                } catch {} finally {
                    _traceThreadDone = true;
                }
            });
            _traceThread.IsBackground = true;
            _traceThread.Name = "CreaIslandEtwFps";
            _traceThread.Start();
        } catch {
            Stop();
        }
    }

    public static uint GetForegroundPid() {
        uint fgPid = 0;
        try {
            IntPtr fg = IslandWin32.GetForegroundWindow();
            if (fg != IntPtr.Zero && fg != IslandWin32.GetShellWindow() && fg != IslandWin32.GetDesktopWindow()) {
                StringBuilder sb = new StringBuilder(128);
                IslandWin32.GetClassName(fg, sb, sb.Capacity);
                if (!_desktopClasses.Contains(sb.ToString())) {
                    IslandWin32.GetWindowThreadProcessId(fg, out fgPid);
                }
            }
        } catch {}
        return fgPid;
    }

    public static Dictionary<uint, int> ReadAllPidFps() {
        var result = new Dictionary<uint, int>();
        EnsureStarted();
        if (!_running) return result;

        long nowTicks = _sw.ElapsedTicks;
        double dtSec = (double)(nowTicks - _lastReadTicks) / System.Diagnostics.Stopwatch.Frequency;
        if (dtSec < 0.25) return result;
        _lastReadTicks = nowTicks;

        Dictionary<uint, Dictionary<int, EventBatch>> snap = null;
        lock (_lock) {
            if (_pidEventFrames.Count > 0) {
                snap = new Dictionary<uint, Dictionary<int, EventBatch>>(_pidEventFrames);
                _pidEventFrames.Clear();
            }
        }
        if (snap == null) return result;

        double qpcFreq = (double)System.Diagnostics.Stopwatch.Frequency;
        foreach (var kv in snap) {
            if (kv.Key == 0 || kv.Key == _ownPid) continue;
            int bestFps = 0;
            foreach (EventBatch b in kv.Value.Values) {
                if (b.Count < 2) continue;
                int fps = 0;
                double spanSec = (b.LastTs > b.FirstTs && b.FirstTs > 0) ? ((double)(b.LastTs - b.FirstTs) / qpcFreq) : 0.0;
                if (spanSec >= 0.15 && spanSec <= 6.0) {
                    fps = (int)Math.Round((b.Count - 1) / spanSec);
                } else if (dtSec >= 0.25 && dtSec <= 6.0) {
                    fps = (int)Math.Round(b.Count / dtSec);
                }
                if (fps > bestFps && fps <= 1000) {
                    bestFps = fps;
                }
            }
            if (bestFps > 0) {
                result[kv.Key] = bestFps;
            }
        }
        return result;
    }

    public static int ReadForegroundFps() {
        var all = ReadAllPidFps();
        uint fgPid = GetForegroundPid();
        int fps;
        if (fgPid != 0 && all.TryGetValue(fgPid, out fps)) return fps;
        return 0;
    }

    public static void Stop() {
        _running = false;
        try {
            if (_traceHandle != INVALID_PROCESSTRACE_HANDLE) {
                CloseTrace(_traceHandle);
                _traceHandle = INVALID_PROCESSTRACE_HANDLE;
            }
        } catch {}
        try {
            int totalSize;
            IntPtr stopProps = AllocTraceProperties(out totalSize);
            try { ControlTraceW(_sessionHandle, SessionName, stopProps, EVENT_TRACE_CONTROL_STOP); } finally { Marshal.FreeHGlobal(stopProps); }
            _sessionHandle = 0;
        } catch {}
        try { if (_logfilePtr != IntPtr.Zero) { Marshal.FreeHGlobal(_logfilePtr); _logfilePtr = IntPtr.Zero; } } catch {}
        try { if (_loggerNamePtr != IntPtr.Zero) { Marshal.FreeHGlobal(_loggerNamePtr); _loggerNamePtr = IntPtr.Zero; } } catch {}
    }
}

public static class CoreAudioVolume {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumeratorComObject {}

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator {
        int NotImpl1();
        [PreserveSig]
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice {
        [PreserveSig]
        int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioEndpointVolume {
        int RegisterControlChangeNotify(IntPtr pNotify);
        int UnregisterControlChangeNotify(IntPtr pNotify);
        int GetChannelCount(out uint pnChannelCount);
        int SetMasterVolumeLevel(float fLevelDB, ref Guid pguidEventContext);
        int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
        int GetMasterVolumeLevel(out float pfLevelDB);
        int GetMasterVolumeLevelScalar(out float pfLevel);
        int SetChannelVolumeLevel(uint nChannel, float fLevelDB, ref Guid pguidEventContext);
        int SetChannelVolumeLevelScalar(uint nChannel, float fLevel, ref Guid pguidEventContext);
        int GetChannelVolumeLevel(uint nChannel, out float pfLevelDB);
        int GetChannelVolumeLevelScalar(uint nChannel, out float pfLevel);
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
        int GetMute(out bool pbMute);
    }

    [DllImport("user32.dll")]
    private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    private static IAudioEndpointVolume GetEndpoint() {
        var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
        IMMDevice dev;
        if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0 || dev == null) return null;
        Guid iid = typeof(IAudioEndpointVolume).GUID;
        object obj;
        if (dev.Activate(ref iid, 23, IntPtr.Zero, out obj) != 0 || obj == null) return null;
        return obj as IAudioEndpointVolume;
    }

    public static int StepVolume(int deltaPercent) {
        try {
            var ep = GetEndpoint();
            if (ep != null) {
                float cur = 0.0f;
                if (ep.GetMasterVolumeLevelScalar(out cur) == 0) {
                    int curPct = (int)Math.Round(cur * 100.0f);
                    int nextPct = Math.Max(0, Math.Min(100, curPct + deltaPercent));
                    Guid ctx = Guid.Empty;
                    if (deltaPercent > 0) {
                        bool isMuted;
                        if (ep.GetMute(out isMuted) == 0 && isMuted) {
                            ep.SetMute(false, ref ctx);
                        }
                    }
                    ep.SetMasterVolumeLevelScalar(nextPct / 100.0f, ref ctx);
                    return nextPct;
                }
            }
        } catch {}

        // Fallback via teclas multimedia VK_VOLUME_UP (0xAF) / VK_VOLUME_DOWN (0xAE)
        try {
            byte vk = (byte)(deltaPercent > 0 ? 0xAF : 0xAE);
            keybd_event(vk, 0, 0, UIntPtr.Zero);
            keybd_event(vk, 0, 2, UIntPtr.Zero);
        } catch {}
        return -1;
    }
}

public static class LibsAssemblyResolver {
    private static string _libsDir = "";
    private static bool _registered = false;

    public static void Register(string libsDir) {
        if (!string.IsNullOrEmpty(libsDir)) {
            _libsDir = libsDir;
        }
        if (_registered) return;
        _registered = true;
        AppDomain.CurrentDomain.AssemblyResolve += (sender, args) => {
            try {
                if (string.IsNullOrEmpty(_libsDir)) return null;
                string simpleName = new System.Reflection.AssemblyName(args.Name).Name;
                string candidate = System.IO.Path.Combine(_libsDir, simpleName + ".dll");
                if (System.IO.File.Exists(candidate)) {
                    return System.Reflection.Assembly.LoadFrom(candidate);
                }
            } catch {}
            return null;
        };
    }
}
"@

[LibsAssemblyResolver]::Register((Join-Path $script:ScriptDir 'libs'))

# Carga de tipos WinRT nativos
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSession, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionTimelineProperties, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.MediaPlaybackAutoRepeatMode, Windows.Media, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.DataReader, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.DataReaderLoadOperation, Windows.Storage.Streams, ContentType = WindowsRuntime]

# Helper para resolver IAsyncOperation<T> de WinRT desde PowerShell 5.1
$script:AsTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and
    $_.IsGenericMethod -and
    $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Invoke-WinRTAwait {
    param(
        [Parameter(Mandatory = $true)] $Operation,
        [Parameter(Mandatory = $true)] [Type] $ResultType,
        [int]$TimeoutMs = 1500
    )
    if ($null -eq $Operation) { return $null }
    try {
        $taskMethod = $script:AsTaskGeneric.MakeGenericMethod($ResultType)
        $task = $taskMethod.Invoke($null, @($Operation))
        if ($task.Wait($TimeoutMs) -and $task.IsCompleted -and -not $task.IsFaulted) {
            return $task.Result
        }
    } catch {}
    return $null
}

function Get-FriendlySourceName {
    param([string]$AppId)
    if ([string]::IsNullOrWhiteSpace($AppId)) { return 'Multimedia' }
    $lower = $AppId.ToLowerInvariant()
    if ($lower -like '*spotify*') { return 'Spotify' }
    if ($lower -like '*msedge*' -or $lower -like '*edge*') { return 'Edge' }
    if ($lower -like '*chrome*') { return 'Chrome' }
    if ($lower -like '*firefox*') { return 'Firefox' }
    if ($lower -like '*brave*') { return 'Brave' }
    $clean = ($AppId -split '[!\\]')[-1] -replace '\.exe$', ''
    if ([string]::IsNullOrWhiteSpace($clean)) { return 'Multimedia' }
    return $clean
}

function Format-Truncate {
    param(
        [string]$Text,
        [int]$MaxLength
    )
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $single = ($Text -replace '[\r\n]+', ' ').Trim()
    if ($single.Length -le $MaxLength) { return $single }
    if ($MaxLength -le 3) { return $single.Substring(0, $MaxLength) }
    return $single.Substring(0, $MaxLength - 3) + '...'
}

function New-CreaIslandBitmap {
    param(
        [bool]$IsPlaying = $false,
        [int]$Size = 32
    )
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $s = $Size / 32.0

    # Capsula horizontal en negro carbon (#0F1115) con borde fino blanco translucido
    $x = 1.5 * $s
    $y = 6.5 * $s
    $w = 29.0 * $s
    $h = 19.0 * $s
    $r = $h

    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc($x, $y, $r, $r, 90, 180)
    $path.AddArc($x + $w - $r, $y, $r, $r, 270, 180)
    $path.CloseFigure()

    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 15, 17, 21))
    $g.FillPath($bgBrush, $path)

    $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(145, 255, 255, 255), [Math]::Max(1.0, 1.15 * $s))
    $g.DrawPath($borderPen, $path)

    # Letra 'C' geometrica limpia en blanco puro
    $cPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 248, 250, 252), [Math]::Max(1.8, 2.3 * $s))
    $cPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $cPen.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round
    $cRect = New-Object System.Drawing.RectangleF((7.2 * $s), (11.0 * $s), (10.0 * $s), (10.0 * $s))
    $g.DrawArc($cPen, $cRect, 45.0, 270.0)

    # Punto indicador cian (#38BDF8) en reposo / verde (#1DB954) reproduciendo
    $dotColor = if ($IsPlaying) {
        [System.Drawing.Color]::FromArgb(255, 29, 185, 84)
    } else {
        [System.Drawing.Color]::FromArgb(255, 56, 189, 248)
    }
    $dotBrush = New-Object System.Drawing.SolidBrush($dotColor)
    $dotSize = 4.8 * $s
    $g.FillEllipse($dotBrush, (20.4 * $s), (13.6 * $s), $dotSize, $dotSize)

    $dotBrush.Dispose()
    $cPen.Dispose()
    $borderPen.Dispose()
    $bgBrush.Dispose()
    $path.Dispose()
    $g.Dispose()
    return $bmp
}

function New-TrayIcon {
    param([bool]$IsPlaying)
    $bmp = New-CreaIslandBitmap -IsPlaying $IsPlaying -Size 32
    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon).Clone()
    $bmp.Dispose()
    return $icon
}

# --- Multimedia WinRT ---
$script:SessionManager = $null
function Get-MediaManager {
    if ($null -eq $script:SessionManager) {
        try {
            $script:SessionManager = Invoke-WinRTAwait -Operation ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
        } catch {
            $script:SessionManager = $null
        }
    }
    return $script:SessionManager
}

function Get-ActiveMediaSession {
    $mgr = Get-MediaManager
    if ($null -eq $mgr) { return $null }
    try {
        $sessions = $mgr.GetSessions()
        $preferred = $null
        $fallback = $null

        foreach ($s in $sessions) {
            if ($null -eq $s) { continue }
            $info = $s.GetPlaybackInfo()
            $status = if ($info) { $info.PlaybackStatus.ToString() } else { '' }
            if ($status -ne 'Playing' -and $status -ne 'Paused') { continue }
            $appId = [string]$s.SourceAppUserModelId
            $isTarget = ($appId -match '(?i)spotify|msedge|edge|chrome')

            if ($status -eq 'Playing' -and $isTarget) { return $s }
            if ($status -eq 'Playing' -and $null -eq $preferred) { $preferred = $s }
            if ($isTarget -and $null -eq $fallback) { $fallback = $s }
        }
        if ($null -ne $preferred) { return $preferred }
        if ($null -ne $fallback) { return $fallback }
        $current = $mgr.GetCurrentSession()
        if ($null -ne $current) {
            $cInfo = $current.GetPlaybackInfo()
            $cStatus = if ($cInfo) { $cInfo.PlaybackStatus.ToString() } else { '' }
            if ($cStatus -eq 'Playing' -or $cStatus -eq 'Paused') { return $current }
        }
        return $null
    } catch {
        return $null
    }
}

function New-BitmapImageFromBytes {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -lt 16) { return $null }
    try {
        $ms = New-Object System.IO.MemoryStream(,$Bytes)
        try {
            $bi = New-Object System.Windows.Media.Imaging.BitmapImage
            $bi.BeginInit()
            $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bi.DecodePixelWidth = 96
            $bi.StreamSource = $ms
            $bi.EndInit()
            $bi.Freeze()
            return $bi
        } finally {
            $ms.Dispose()
        }
    } catch {
        return $null
    }
}

function Get-ThumbnailBitmapImage {
    param($ThumbRef)
    if ($null -eq $ThumbRef) { return $null }
    $winrtStream = $null
    $inputStream = $null
    $dataReader  = $null
    try {
        $winrtStream = Invoke-WinRTAwait -Operation ($ThumbRef.OpenReadAsync()) -ResultType ([Windows.Storage.Streams.IRandomAccessStreamWithContentType]) -TimeoutMs 1500
        if ($null -eq $winrtStream) { return $null }

        $streamSize = [uint64]$winrtStream.Size
        if ($streamSize -eq 0 -or $streamSize -gt 10485760) { return $null }

        $inputStream = $winrtStream.GetInputStreamAt(0)
        $dataReader  = New-Object Windows.Storage.Streams.DataReader($inputStream)
        $ms = New-Object System.IO.MemoryStream
        try {
            $remaining = [uint32]$streamSize
            while ($remaining -gt 0) {
                $chunkSize = [uint32][Math]::Min($remaining, 65536)
                $loaded = Invoke-WinRTAwait -Operation ($dataReader.LoadAsync($chunkSize)) -ResultType ([uint32]) -TimeoutMs 1500
                if ($null -eq $loaded -or $loaded -eq 0) { break }
                $buf = New-Object byte[] $loaded
                $dataReader.ReadBytes($buf)
                $ms.Write($buf, 0, $buf.Length)
                $remaining -= $loaded
            }
            if ($ms.Length -le 0) { return $null }
            return (New-BitmapImageFromBytes -Bytes $ms.ToArray())
        } finally {
            $ms.Dispose()
        }
    } catch {
        return $null
    } finally {
        if ($null -ne $dataReader) {
            try { $dataReader.DetachStream() } catch {}
            if ($dataReader -is [IDisposable]) { try { $dataReader.Dispose() } catch {} }
        }
        if ($null -ne $inputStream -and $inputStream -is [IDisposable]) { try { $inputStream.Dispose() } catch {} }
        if ($null -ne $winrtStream -and $winrtStream -is [IDisposable]) { try { $winrtStream.Dispose() } catch {} }
    }
}

# --- Cache en memoria y respaldo ligero de caratulas via iTunes Search API ---
$script:AlbumArtCache = @{}
$script:AlbumArtTried = @{}
$script:ArtRunspace = [RunspaceFactory]::CreateRunspace()
$script:ArtRunspace.Open()
$script:ArtJobPs = $null
$script:ArtJobHandle = $null
$script:ArtJobTrackKey = ''

$script:ArtFetchScript = {
    param([string]$TrackKey, [string]$Title, [string]$Artist)
    $ErrorActionPreference = 'SilentlyContinue'
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
    } catch {}
    Add-Type -AssemblyName System.Net.Http

    $cleanTitle = ($Title -replace '\s*[\(\[](?:official|video|audio|lyric|lyrics|hd|4k|visualizer|remaster(?:ed)?|live|feat\.?[^\)\]]*)[^\)\]]*[\)\]]', '').Trim()
    if ([string]::IsNullOrWhiteSpace($cleanTitle)) { $cleanTitle = $Title.Trim() }

    $cleanArtist = ($Artist -replace '\s*-\s*Topic$', '').Trim()
    if ($cleanArtist -match '^(?i)(spotify|edge|chrome|firefox|brave|multimedia|youtube|youtube music|sin sesion)$') {
        $cleanArtist = ''
    }

    $queries = @()
    if (-not [string]::IsNullOrWhiteSpace($cleanArtist) -and -not [string]::IsNullOrWhiteSpace($cleanTitle)) {
        $queries += "$cleanArtist $cleanTitle"
    }
    if (-not [string]::IsNullOrWhiteSpace($cleanTitle)) {
        $queries += $cleanTitle
    }

    $bytes = $null
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromMilliseconds(3500)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('DynamicIslandMonitor/1.0')
    try {
        foreach ($q in $queries) {
            $url = "https://itunes.apple.com/search?term=$([Uri]::EscapeDataString($q))&media=music&entity=song&limit=3"
            $resp = $client.GetAsync($url).GetAwaiter().GetResult()
            if (-not $resp.IsSuccessStatusCode) { continue }
            $jsonText = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $data = $jsonText | ConvertFrom-Json
            if ($data -and $data.results -and $data.results.Count -gt 0) {
                $artUrl = ''
                foreach ($item in $data.results) {
                    if ($item.artworkUrl100) { $artUrl = [string]$item.artworkUrl100; break }
                    if ($item.artworkUrl60)  { $artUrl = [string]$item.artworkUrl60; break }
                }
                if (-not [string]::IsNullOrWhiteSpace($artUrl)) {
                    $hiResUrl = $artUrl -replace '100x100bb', '200x200bb' -replace '60x60bb', '200x200bb'
                    $imgBytes = $client.GetByteArrayAsync($hiResUrl).GetAwaiter().GetResult()
                    if ($imgBytes -and $imgBytes.Length -gt 64) {
                        $bytes = $imgBytes
                        break
                    }
                }
            }
        }
    } catch {} finally {
        $client.Dispose()
    }

    return [PSCustomObject]@{
        TrackKey = $TrackKey
        Bytes    = $bytes
    }
}

function Start-AlbumArtFallback {
    param([string]$TrackKey, [string]$Title, [string]$Artist)
    if ([string]::IsNullOrWhiteSpace($TrackKey)) { return }
    if ($script:AlbumArtCache.ContainsKey($TrackKey)) { return }
    if ($script:AlbumArtTried.ContainsKey($TrackKey)) { return }
    if ($null -ne $script:ArtJobHandle) { return }
    if ([string]::IsNullOrWhiteSpace($Title) -or $Title -eq 'Sin titulo' -or $Title -eq 'Sin reproduccion') { return }

    if ($script:AlbumArtTried.Count -gt 100) { $script:AlbumArtTried.Clear() }
    $script:AlbumArtTried[$TrackKey] = $true

    try {
        $ps = [PowerShell]::Create()
        $ps.Runspace = $script:ArtRunspace
        [void]$ps.AddScript($script:ArtFetchScript).AddArgument($TrackKey).AddArgument($Title).AddArgument($Artist)
        $script:ArtJobPs = $ps
        $script:ArtJobTrackKey = $TrackKey
        $script:ArtJobHandle = $ps.BeginInvoke()
    } catch {
        $script:ArtJobPs = $null
        $script:ArtJobHandle = $null
        $script:ArtJobTrackKey = ''
    }
}

function Complete-AlbumArtFallbackIfReady {
    if ($null -eq $script:ArtJobHandle -or -not $script:ArtJobHandle.IsCompleted) { return $null }
    $result = $null
    try {
        $out = $script:ArtJobPs.EndInvoke($script:ArtJobHandle)
        if ($out -and $out.Count -gt 0) {
            $result = $out[0]
        }
    } catch {} finally {
        if ($script:ArtJobPs) { $script:ArtJobPs.Dispose() }
        $script:ArtJobPs = $null
        $script:ArtJobHandle = $null
        $script:ArtJobTrackKey = ''
    }

    if ($null -ne $result -and $null -ne $result.Bytes -and $result.Bytes.Length -gt 64) {
        $bi = New-BitmapImageFromBytes -Bytes $result.Bytes
        if ($null -ne $bi) {
            if ($script:AlbumArtCache.Count -gt 60) { $script:AlbumArtCache.Clear() }
            $script:AlbumArtCache[$result.TrackKey] = $bi
            return [PSCustomObject]@{ TrackKey = $result.TrackKey; Image = $bi }
        }
    }
    return $null
}

function Get-MediaSnapshot {
    param(
        [string]$PreviousTrackKey,
        [bool]$NeedThumb = $false
    )
    $session = Get-ActiveMediaSession
    if ($null -eq $session) {
        return [PSCustomObject]@{
            HasSession = $false
            IsPlaying  = $false
            Status     = 'En espera'
            Source     = 'Sin sesion'
            Title      = 'Sin reproduccion'
            Artist     = 'Spotify / YouTube Music'
            Album      = ''
            TrackKey   = ''
            ThumbImage = $null
        }
    }

    $source = Get-FriendlySourceName -AppId ([string]$session.SourceAppUserModelId)
    $statusStr = 'Pausado'
    $isPlaying = $false
    try {
        $pb = $session.GetPlaybackInfo()
        if ($pb -and $pb.PlaybackStatus.ToString() -eq 'Playing') {
            $isPlaying = $true
            $statusStr = 'Reproduciendo'
        } elseif ($pb) {
            $statusStr = $pb.PlaybackStatus.ToString()
        }
    } catch {}

    $title = ''
    $artist = ''
    $album = ''
    $thumbRef = $null
    try {
        $props = Invoke-WinRTAwait -Operation ($session.TryGetMediaPropertiesAsync()) -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        if ($props) {
            $title = [string]$props.Title
            $artist = [string]$props.Artist
            $album = [string]$props.AlbumTitle
            $thumbRef = $props.Thumbnail
        }
    } catch {}

    if ([string]::IsNullOrWhiteSpace($title) -or (-not $isPlaying -and $statusStr -ne 'Paused')) {
        return [PSCustomObject]@{
            HasSession = $false
            IsPlaying  = $false
            Status     = 'En espera'
            Source     = 'Sin sesion'
            Title      = 'Sin reproduccion'
            Artist     = 'Spotify / YouTube Music'
            Album      = ''
            TrackKey   = ''
            ThumbImage = $null
        }
    }
    if ([string]::IsNullOrWhiteSpace($artist)) { $artist = $source }

    # Deteccion precisa de YouTube Music / YouTube en Edge y Chrome
    if ($source -eq 'Edge' -or $source -eq 'Chrome') {
        if ($artist -match '(?i)\s*-\s*Topic$') {
            $source = 'YT Music'
        } else {
            try {
                $detected = [IslandWin32]::DetectBrowserMediaSource($source)
                if (-not [string]::IsNullOrWhiteSpace($detected)) {
                    $source = $detected
                }
            } catch {}
        }
    }

    $displayArtist = ($artist -replace '(?i)\s*-\s*Topic$', '').Trim()
    if ([string]::IsNullOrWhiteSpace($displayArtist)) { $displayArtist = $source }
    $trackKey = "$source|$($title.Trim())|$displayArtist"

    $thumbImg = $null
    if ($script:AlbumArtCache.ContainsKey($trackKey)) {
        $thumbImg = $script:AlbumArtCache[$trackKey]
    } elseif (($trackKey -ne $PreviousTrackKey -or $NeedThumb) -and $null -ne $thumbRef) {
        $thumbImg = Get-ThumbnailBitmapImage -ThumbRef $thumbRef
        if ($null -ne $thumbImg) {
            if ($script:AlbumArtCache.Count -gt 60) { $script:AlbumArtCache.Clear() }
            $script:AlbumArtCache[$trackKey] = $thumbImg
        }
    }

    $hasTimeline = $false
    $startTicks  = [int64]0
    $endTicks    = [int64]0
    $posTicks    = [int64]0
    try {
        $tl = $session.GetTimelineProperties()
        if ($null -ne $tl) {
            $sT = [int64]$tl.StartTime.Ticks
            $eT = [int64]$tl.EndTime.Ticks
            $pT = [int64]$tl.Position.Ticks
            if ($eT -gt $sT) {
                if ($isPlaying -and $tl.LastUpdatedTime -and $tl.LastUpdatedTime.Year -gt 2000) {
                    $elapsed = ([DateTimeOffset]::UtcNow - $tl.LastUpdatedTime).Ticks
                    if ($elapsed -gt 0 -and $elapsed -lt ([TimeSpan]::FromHours(6).Ticks)) {
                        $pT += $elapsed
                    }
                }
                if ($pT -lt $sT) { $pT = $sT }
                if ($pT -gt $eT) { $pT = $eT }
                $hasTimeline = $true
                $startTicks  = $sT
                $endTicks    = $eT
                $posTicks    = $pT
            }
        }
    } catch {}

    return [PSCustomObject]@{
        HasSession  = $true
        IsPlaying   = $isPlaying
        Status      = $statusStr
        Source      = $source
        Title       = $title.Trim()
        Artist      = $displayArtist
        Album       = $album.Trim()
        TrackKey    = $trackKey
        ThumbImage  = $thumbImg
        HasTimeline = $hasTimeline
        StartTicks  = $startTicks
        EndTicks    = $endTicks
        PosTicks    = $posTicks
    }
}

function Invoke-MediaSeek {
    param([int64]$PositionTicks)
    try {
        $session = Get-ActiveMediaSession
        if ($null -eq $session) { return }
        $null = Invoke-WinRTAwait -Operation ($session.TryChangePlaybackPositionAsync($PositionTicks)) -ResultType ([bool]) -TimeoutMs 1000
    } catch {}
}

function Set-NativeRepeatMode {
    param([ValidateSet('None', 'Track')][string]$Mode)
    try {
        $session = Get-ActiveMediaSession
        if ($null -eq $session) { return }
        $enumVal = [Windows.Media.MediaPlaybackAutoRepeatMode]::$Mode
        $null = Invoke-WinRTAwait -Operation ($session.TryChangeAutoRepeatModeAsync($enumVal)) -ResultType ([bool]) -TimeoutMs 800
    } catch {}
}

function Invoke-MediaCommand {
    param([ValidateSet('Toggle', 'Next', 'Previous')][string]$Action)
    $session = Get-ActiveMediaSession
    if ($null -eq $session) { return }
    try {
        switch ($Action) {
            'Toggle'   { $null = Invoke-WinRTAwait -Operation ($session.TryTogglePlayPauseAsync()) -ResultType ([bool]) }
            'Next'     { $null = Invoke-WinRTAwait -Operation ($session.TrySkipNextAsync()) -ResultType ([bool]) }
            'Previous' { $null = Invoke-WinRTAwait -Operation ($session.TrySkipPreviousAsync()) -ResultType ([bool]) }
        }
    } catch {}
}

# --- Lector de Cuotas IA en Segundo Plano (solo lectura, nunca bloquea la UI) ---
$script:AiPollScript = {
    $ErrorActionPreference = 'SilentlyContinue'
    Add-Type -AssemblyName System.Net.Http
    Add-Type -AssemblyName System.Net.Http.WebRequest

    function Format-ResetShort {
        param([string]$IsoTime)
        if ([string]::IsNullOrWhiteSpace($IsoTime)) { return '' }
        try {
            $dt = [DateTimeOffset]::Parse($IsoTime).ToLocalTime()
            $diff = $dt - [DateTimeOffset]::Now
            if ($diff.TotalMinutes -le 1) { return 'pronto' }
            if ($diff.TotalHours -lt 24) {
                return ("{0}h {1}m" -f [int][Math]::Floor($diff.TotalHours), $diff.Minutes)
            }
            return ("{0}d {1}h" -f [int][Math]::Floor($diff.TotalDays), $diff.Hours)
        } catch {
            return ''
        }
    }

    function New-HttpClientScoped {
        param([bool]$AllowLoopbackSelfSigned = $false, [int]$TimeoutMs = 4000)
        $handler = New-Object System.Net.Http.WebRequestHandler
        if ($AllowLoopbackSelfSigned) {
            $handler.ServerCertificateValidationCallback = {
                param($sender, $cert, $chain, $errors)
                if ($errors -eq [System.Net.Security.SslPolicyErrors]::None) { return $true }
                if ($sender -is [System.Net.HttpWebRequest] -and $sender.RequestUri.IsLoopback) { return $true }
                return $false
            }
        }
        $client = New-Object System.Net.Http.HttpClient($handler)
        $client.Timeout = [TimeSpan]::FromMilliseconds($TimeoutMs)
        return $client
    }

    # 1) GEMINI: Bajo demanda (solo si Antigravity.exe o servidor local Antigravity esta activo)
    function Read-GeminiQuota {
        $result = @{
            Available = $false
            Visible   = $false
            Percent   = $null
            Source    = 'Sin sesion'
            Detail    = 'Antigravity inactivo'
        }

        $agRunning = @(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue).Count -gt 0
        if ($agRunning) {
            $result.Visible = $true
            $result.Source  = 'Antigravity'
            $result.Detail  = 'Consultando cuota...'
        }

        $homeDir = $env:USERPROFILE
        # a) Antigravity local daemon
        $daemonDir = Join-Path $homeDir '.gemini\antigravity\daemon'
        if (Test-Path $daemonDir) {
            $hubFiles = Get-ChildItem -Path $daemonDir -Filter 'hub_*.json' -File |
                        Sort-Object LastWriteTime -Descending | Select-Object -First 6
            if ($hubFiles) {
                $loopClient = New-HttpClientScoped -AllowLoopbackSelfSigned $true -TimeoutMs 900
                try {
                    foreach ($f in $hubFiles) {
                        $raw = Get-Content -Path $f.FullName -Raw
                        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
                        $info = $raw | ConvertFrom-Json
                        $csrf = [string]$info.csrfToken
                        if ([string]::IsNullOrWhiteSpace($csrf)) { continue }

                        $endpoints = @()
                        if ($info.httpsPort) { $endpoints += ,@('https', [int]$info.httpsPort) }
                        if ($info.httpPort)  { $endpoints += ,@('http',  [int]$info.httpPort) }

                        foreach ($ep in $endpoints) {
                            $scheme = $ep[0]; $port = $ep[1]
                            if ($port -lt 1 -or $port -gt 65535) { continue }
                            foreach ($method in @('RetrieveUserQuotaSummary', 'GetUserStatus', 'GetCommandModelConfigs')) {
                                try {
                                    $uri = "${scheme}://127.0.0.1:${port}/exa.language_server_pb.LanguageServerService/${method}"
                                    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, $uri)
                                    $req.Headers.Add('X-Codeium-Csrf-Token', $csrf)
                                    $req.Headers.Add('Connect-Protocol-Version', '1')
                                    $req.Content = New-Object System.Net.Http.StringContent('{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en","ideVersion":"unknown"}}', [System.Text.Encoding]::UTF8, 'application/json')
                                    $resp = $loopClient.SendAsync($req).GetAwaiter().GetResult()
                                    if (-not $resp.IsSuccessStatusCode) { continue }
                                    $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                                    $json = $body | ConvertFrom-Json

                                    $parts = @()
                                    $minRemPct = 101
                                    $fiveHourPct = $null

                                    if ($method -eq 'RetrieveUserQuotaSummary') {
                                        $groups = if ($json.response -and $json.response.groups) { $json.response.groups } else { $json.groups }
                                        foreach ($g in $groups) {
                                            if (([string]$g.displayName).ToLowerInvariant() -notlike '*gemini*') { continue }
                                            foreach ($b in $g.buckets) {
                                                $rem = if ($b.remaining -and $null -ne $b.remaining.remainingFraction) { [double]$b.remaining.remainingFraction } elseif ($null -ne $b.remainingFraction) { [double]$b.remainingFraction } else { $null }
                                                if ($null -eq $rem) { continue }
                                                $remPct = [int][Math]::Round($rem * 100.0)
                                                $remPct = [Math]::Max(0, [Math]::Min(100, $remPct))
                                                $win = ([string]$b.window)
                                                if ([string]::IsNullOrWhiteSpace($win)) { $win = [string]$b.bucketId }
                                                $label = if ($win -match '5h') { '5h' } elseif ($win -match 'week|7d') { '7d' } else { $win }
                                                $rst = Format-ResetShort -IsoTime $(if ($b.remaining) { [string]$b.remaining.resetTime } else { [string]$b.resetTime })
                                                $parts += if ($rst) { "${label}: ${remPct}% disp. (rst ${rst})" } else { "${label}: ${remPct}% disp." }
                                                if ($label -eq '5h') { $fiveHourPct = $remPct }
                                                if ($remPct -lt $minRemPct) { $minRemPct = $remPct }
                                            }
                                        }
                                    } else {
                                        $configs = if ($json.userStatus -and $json.userStatus.cascadeModelConfigData) { $json.userStatus.cascadeModelConfigData.clientModelConfigs } else { $json.clientModelConfigs }
                                        foreach ($fam in @('Pro', 'Flash')) {
                                            $minRem = $null
                                            $rstIso = ''
                                            foreach ($m in $configs) {
                                                $lbl = ([string]$m.label + ' ' + [string]$m.displayName).ToLowerInvariant()
                                                if ($lbl -like '*gemini*' -and $lbl -like "*$($fam.ToLowerInvariant())*" -and $lbl -notlike '*lite*' -and $lbl -notlike '*image*') {
                                                    if ($m.quotaInfo -and $null -ne $m.quotaInfo.remainingFraction) {
                                                        $r = [double]$m.quotaInfo.remainingFraction
                                                        if ($null -eq $minRem -or $r -lt $minRem) {
                                                            $minRem = $r
                                                            $rstIso = [string]$m.quotaInfo.resetTime
                                                        }
                                                    }
                                                }
                                            }
                                            if ($null -ne $minRem) {
                                                $remPct = [int][Math]::Round($minRem * 100.0)
                                                $remPct = [Math]::Max(0, [Math]::Min(100, $remPct))
                                                $rst = Format-ResetShort -IsoTime $rstIso
                                                $parts += if ($rst) { "${fam}: ${remPct}% disp. (rst ${rst})" } else { "${fam}: ${remPct}% disp." }
                                                if ($remPct -lt $minRemPct) { $minRemPct = $remPct }
                                            }
                                        }
                                    }

                                    if ($minRemPct -le 100) {
                                        $compactPct = if ($null -ne $fiveHourPct) { $fiveHourPct } else { $minRemPct }
                                        $result.Available = $true
                                        $result.Visible = $true
                                        $result.Percent = $compactPct
                                        $result.Source = 'Antigravity'
                                        $result.Detail = ($parts -join '  |  ')
                                        return $result
                                    }
                                } catch {}
                            }
                        }
                    }
                } finally {
                    $loopClient.Dispose()
                }
            }
        }

        if (-not $agRunning) {
            return $result
        }

        # b) Gemini CLI fallback (~/.gemini/oauth_creds.json)
        $gemRoot = if (-not [string]::IsNullOrWhiteSpace($env:GEMINI_CLI_HOME)) { $env:GEMINI_CLI_HOME } else { $homeDir }
        $gemCred = Join-Path $gemRoot '.gemini\oauth_creds.json'
        if (Test-Path $gemCred) {
            try {
                $auth = Get-Content -Path $gemCred -Raw | ConvertFrom-Json
                $tok = [string]$auth.access_token
                $exp = if ($auth.expiry_date) { [int64]$auth.expiry_date } else { 0 }
                $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
                if (-not [string]::IsNullOrWhiteSpace($tok) -and ($exp -eq 0 -or $exp -gt $nowMs)) {
                    $client = New-HttpClientScoped -AllowLoopbackSelfSigned $false -TimeoutMs 4000
                    try {
                        $req1 = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, 'https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist')
                        $req1.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
                        $req1.Content = New-Object System.Net.Http.StringContent('{"metadata":{"ideType":"GEMINI_CLI","pluginType":"GEMINI"}}', [System.Text.Encoding]::UTF8, 'application/json')
                        $r1 = $client.SendAsync($req1).GetAwaiter().GetResult()
                        if ($r1.IsSuccessStatusCode) {
                            $pObj = ($r1.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
                            $qBody = if ($pObj.cloudaicompanionProject) { "{`"project`":`"$($pObj.cloudaicompanionProject)`"}" } else { '{}' }
                            $req2 = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, 'https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota')
                            $req2.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
                            $req2.Content = New-Object System.Net.Http.StringContent($qBody, [System.Text.Encoding]::UTF8, 'application/json')
                            $r2 = $client.SendAsync($req2).GetAwaiter().GetResult()
                            if ($r2.IsSuccessStatusCode) {
                                $qObj = ($r2.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
                                $parts = @(); $minRemPct = 101
                                foreach ($fam in @('Pro', 'Flash')) {
                                    $minRem = $null
                                    foreach ($b in $qObj.buckets) {
                                        $mid = ([string]$b.modelId).ToLowerInvariant()
                                        $match = if ($fam -eq 'Pro') { $mid -like '*pro*' } else { $mid -like '*flash*' -and $mid -notlike '*flash-lite*' }
                                        if ($match -and $null -ne $b.remainingFraction) {
                                            $r = [double]$b.remainingFraction
                                            if ($null -eq $minRem -or $r -lt $minRem) { $minRem = $r }
                                        }
                                    }
                                    if ($null -ne $minRem) {
                                        $remPct = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($minRem * 100.0)))
                                        $parts += "${fam}: ${remPct}% disp."
                                        if ($remPct -lt $minRemPct) { $minRemPct = $remPct }
                                    }
                                }
                                if ($minRemPct -le 100) {
                                    $result.Available = $true
                                    $result.Percent = $minRemPct
                                    $result.Source = 'Gemini CLI'
                                    $result.Detail = ($parts -join '  |  ')
                                    return $result
                                }
                            }
                        }
                    } finally {
                        $client.Dispose()
                    }
                } else {
                    $result.Source = 'Gemini CLI'
                    $result.Detail = 'Sesion expirada (inicia sesion en Gemini CLI)'
                }
            } catch {}
        }

        return $result
    }

    # 2) CLAUDE: Bajo demanda (solo si claude.exe esta en ejecucion)
    function Read-ClaudeQuota {
        $result = @{
            Available = $false
            Visible   = $false
            Percent   = $null
            Source    = 'Sin sesion'
            Detail    = 'Claude inactivo'
        }

        $claudeRunning = @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue).Count -gt 0
        if (-not $claudeRunning) {
            return $result
        }

        $result.Visible = $true
        $result.Source  = 'Claude'
        $result.Detail  = 'Consultando cuota...'

        $homeDir = $env:USERPROFILE
        $claudeDir = if (-not [string]::IsNullOrWhiteSpace($env:CLAUDE_CONFIG_DIR)) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $homeDir '.claude' }
        $credPath = Join-Path $claudeDir '.credentials.json'

        if (Test-Path $credPath) {
            $result.Visible = $true
            try {
                $cred = Get-Content -Path $credPath -Raw | ConvertFrom-Json
                $tok = if ($cred.claudeAiOauth) { [string]$cred.claudeAiOauth.accessToken } else { '' }
                if (-not [string]::IsNullOrWhiteSpace($tok)) {
                    $client = New-HttpClientScoped -AllowLoopbackSelfSigned $false -TimeoutMs 4000
                    try {
                        $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, 'https://api.anthropic.com/api/oauth/usage')
                        $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
                        $req.Headers.Add('anthropic-beta', 'oauth-2025-04-20')
                        $resp = $client.SendAsync($req).GetAwaiter().GetResult()
                        if ($resp.IsSuccessStatusCode) {
                            $json = ($resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
                            $parts = @(); $minRemPct = 101; $fiveHourPct = $null
                            foreach ($pair in @(@('seven_day', '7d'), @('five_hour', '5h'))) {
                                $k = $pair[0]; $lbl = $pair[1]
                                $entry = $json.$k
                                if ($entry -and $null -ne $entry.utilization) {
                                    $u = [double]$entry.utilization
                                    if ($u -le 1.0) { $u = $u * 100.0 }
                                    $used = [int][Math]::Round($u)
                                    $remPct = [Math]::Max(0, [Math]::Min(100, 100 - $used))
                                    $rst = Format-ResetShort -IsoTime ([string]$entry.resets_at)
                                    $parts += if ($rst) { "${lbl}: ${remPct}% disp. (rst ${rst})" } else { "${lbl}: ${remPct}% disp." }
                                    if ($lbl -eq '5h') { $fiveHourPct = $remPct }
                                    if ($remPct -lt $minRemPct) { $minRemPct = $remPct }
                                }
                            }
                            if ($minRemPct -le 100) {
                                $result.Available = $true
                                $result.Visible = $true
                                $result.Percent = if ($null -ne $fiveHourPct) { $fiveHourPct } else { $minRemPct }
                                $result.Source = 'Claude Code'
                                $result.Detail = ($parts -join '  |  ')
                                return $result
                            }
                        } elseif ([int]$resp.StatusCode -eq 401) {
                            $result.Source = 'Claude Code'
                            $result.Detail = 'Sesion expirada (reautenticar)'
                        }
                    } finally {
                        $client.Dispose()
                    }
                }
            } catch {}
        }

        # Fallback: Claude Desktop local plan-usage-history.json (solo lectura)
        $candidates = @(
            (Join-Path $env:APPDATA 'Claude\plan-usage-history.json')
        )
        $claudeData = Join-Path $env:LOCALAPPDATA 'Claude-Data'
        if (Test-Path $claudeData) {
            Get-ChildItem -Path $claudeData -Directory | ForEach-Object {
                $candidates += (Join-Path $_.FullName 'plan-usage-history.json')
            }
        }
        foreach ($p in $candidates) {
            if (-not (Test-Path $p)) { continue }
            try {
                $hist = Get-Content -Path $p -Raw | ConvertFrom-Json
                if ($hist.samples -and $hist.samples.Count -gt 0) {
                    $latest = $hist.samples | Sort-Object t -Descending | Select-Object -First 1
                    if ($latest -and $latest.u) {
                        $parts = @(); $minRemPct = 101; $fiveHourPct = $null
                        if ($null -ne $latest.u.sd) {
                            $v = [Math]::Max(0, [Math]::Min(100, 100 - [int][Math]::Round([double]$latest.u.sd)))
                            $parts += "7d: ${v}% disp."
                            if ($v -lt $minRemPct) { $minRemPct = $v }
                        }
                        if ($null -ne $latest.u.fh) {
                            $v = [Math]::Max(0, [Math]::Min(100, 100 - [int][Math]::Round([double]$latest.u.fh)))
                            $parts += "5h: ${v}% disp."
                            $fiveHourPct = $v
                            if ($v -lt $minRemPct) { $minRemPct = $v }
                        }
                        if ($minRemPct -le 100) {
                            $result.Available = $true
                            $result.Visible = $true
                            $result.Percent = if ($null -ne $fiveHourPct) { $fiveHourPct } else { $minRemPct }
                            $result.Source = 'Claude Desktop'
                            $result.Detail = ($parts -join '  |  ')
                            return $result
                        }
                    }
                }
            } catch {}
        }

        return $result
    }

    return [PSCustomObject]@{
        Gemini = Read-GeminiQuota
        Claude = Read-ClaudeQuota
        UpdatedAt = (Get-Date -Format 'HH:mm')
    }
}

$script:AiRunspace = [RunspaceFactory]::CreateRunspace()
$script:AiRunspace.Open()
$script:AiJobPs = $null
$script:AiJobHandle = $null
$script:AiState = [PSCustomObject]@{
    Gemini = @{ Available = $false; Visible = $false; Percent = $null; Source = 'Gemini'; Detail = 'Antigravity inactivo' }
    Claude = @{ Available = $false; Visible = $false; Percent = $null; Source = 'Claude'; Detail = 'Claude inactivo' }
    UpdatedAt = '--:--'
}
$script:LastValidGemini = $null
$script:LastValidClaude = $null

function Start-AiQuotaRefresh {
    if ($null -ne $script:AiJobHandle) { return }
    try {
        $ps = [PowerShell]::Create()
        $ps.Runspace = $script:AiRunspace
        [void]$ps.AddScript($script:AiPollScript)
        $script:AiJobPs = $ps
        $script:AiJobHandle = $ps.BeginInvoke()
    } catch {
        $script:AiJobPs = $null
        $script:AiJobHandle = $null
    }
}

function Complete-AiQuotaRefreshIfReady {
    if ($null -eq $script:AiJobHandle -or -not $script:AiJobHandle.IsCompleted) { return $false }
    try {
        $out = $script:AiJobPs.EndInvoke($script:AiJobHandle)
        if ($out -and $out.Count -gt 0) {
            $fresh = $out[0]

            # Cache en memoria del ultimo estado valido para Gemini (evita parpadeos a 0% o vacio ante timeouts/locks)
            if ($fresh.Gemini -and $fresh.Gemini.Available -and $null -ne $fresh.Gemini.Percent) {
                $script:LastValidGemini = @{
                    Available = $true
                    Percent   = [int]$fresh.Gemini.Percent
                    Source    = [string]$fresh.Gemini.Source
                    Detail    = [string]$fresh.Gemini.Detail
                }
            } elseif ($fresh.Gemini -and $fresh.Gemini.Visible -and $null -ne $script:LastValidGemini) {
                $fresh.Gemini.Available = $true
                $fresh.Gemini.Percent   = $script:LastValidGemini.Percent
                $fresh.Gemini.Source    = $script:LastValidGemini.Source
                $fresh.Gemini.Detail    = $script:LastValidGemini.Detail
            }

            # Cache en memoria del ultimo estado valido para Claude
            if ($fresh.Claude -and $fresh.Claude.Available -and $null -ne $fresh.Claude.Percent) {
                $script:LastValidClaude = @{
                    Available = $true
                    Percent   = [int]$fresh.Claude.Percent
                    Source    = [string]$fresh.Claude.Source
                    Detail    = [string]$fresh.Claude.Detail
                }
            } elseif ($fresh.Claude -and $fresh.Claude.Visible -and $null -ne $script:LastValidClaude) {
                $fresh.Claude.Available = $true
                $fresh.Claude.Percent   = $script:LastValidClaude.Percent
                $fresh.Claude.Source    = $script:LastValidClaude.Source
                $fresh.Claude.Detail    = $script:LastValidClaude.Detail
            }

            $script:AiState = $fresh
        }
    } catch {} finally {
        if ($script:AiJobPs) { $script:AiJobPs.Dispose() }
        $script:AiJobPs = $null
        $script:AiJobHandle = $null
    }
    return $true
}

# --- Telemetria de Hardware en Segundo Plano (cada 2s, nunca bloquea la UI) ---
$script:HwPollScript = {
    param([string]$ScriptDir, [string]$StartupLogPath)
    $ErrorActionPreference = 'SilentlyContinue'

    function Write-CpuDiagOnce {
        param([string]$Line)
        if ($script:CpuTempDiagLogged) { return }
        $script:CpuTempDiagLogged = $true
        if (-not [string]::IsNullOrWhiteSpace($StartupLogPath)) {
            try {
                "$(Get-Date -Format 'HH:mm:ss.fff') CpuTempDiag: $Line" | Out-File -FilePath $StartupLogPath -Encoding UTF8 -Append
            } catch {}
        }
    }

    function Get-CpuTemperature {
        param([string]$BaseDir)
        $temp = $null
        $diagMethod = 'None'
        $diagHw = ''
        $diagSensors = @()
        $diagErr = ''
        $isAdmin = $false
        try {
            $id = [Security.Principal.WindowsIdentity]::GetCurrent()
            $pr = New-Object Security.Principal.WindowsPrincipal($id)
            $isAdmin = $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        } catch {}

        try {
            # Nivel 1: Monitores externos ya presentes (WMI LibreHardwareMonitor / OpenHardwareMonitor / HWiNFO)
            foreach ($ns in @('root\LibreHardwareMonitor', 'root\OpenHardwareMonitor', 'root\HWiNFO')) {
                try {
                    $sensors = Get-CimInstance -Namespace $ns -ClassName Sensor -Filter "SensorType='Temperature'" -ErrorAction Stop
                    foreach ($s in $sensors) {
                        $n = [string]$s.Name
                        $v = [double]$s.Value
                        if ($v -le 10 -or $v -ge 125) { continue }
                        if ($n -match '(?i)core\s*\(tctl|tctl|tdie|cpu package|package|\bcpu\b') {
                            $temp = [int][Math]::Round($v)
                            Write-CpuDiagOnce "Admin=$isAdmin Method=WMI($ns) Sensor='$n=$temp'"
                            return $temp
                        }
                    }
                } catch {}
            }

            # Nivel 2: Libreria portable opcional (.\libs\LibreHardwareMonitorLib.dll) mantenida abierta en $script:LhmComputer
            if ($isAdmin) {
                $dllCandidates = @()
                if (-not [string]::IsNullOrWhiteSpace($BaseDir)) {
                    $dllCandidates += (Join-Path $BaseDir 'libs\LibreHardwareMonitorLib.dll')
                }
                if (Test-Path 'C:\JKM_FanDisp') {
                    $dllCandidates += 'C:\JKM_FanDisp\LibreHardwareMonitorLib.dll'
                }

                $dllPath = $dllCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
                if ($dllPath) {
                    try {
                        if ($null -eq $script:LhmComputer) {
                            $dllDir = Split-Path -Parent $dllPath
                            [LibsAssemblyResolver]::Register($dllDir)
                            Get-ChildItem -Path $dllDir -Filter '*.dll' -ErrorAction SilentlyContinue | ForEach-Object {
                                try { Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue } catch {}
                            }
                            [void][System.Reflection.Assembly]::LoadFrom($dllPath)
                            $comp = New-Object LibreHardwareMonitor.Hardware.Computer
                            $comp.IsCpuEnabled = $true
                            $comp.IsMotherboardEnabled = $true
                            $comp.IsGpuEnabled = $true
                            $comp.Open()
                            $script:LhmComputer = $comp
                        }
                        if ($null -ne $script:LhmComputer) {
                            $diagMethod = 'LHM'
                            $coreSum = 0.0
                            $coreCnt = 0
                            $mbCpuTemp = $null
                            foreach ($hw in $script:LhmComputer.Hardware) {
                                $ht = $hw.HardwareType.ToString()
                                if ($ht -ne 'Cpu' -and $ht -ne 'Motherboard') { continue }
                                if ($ht -eq 'Cpu') { $diagHw = [string]$hw.Name }
                                $hw.Update()
                                $allSensors = @()
                                if ($hw.Sensors) { $allSensors += $hw.Sensors }
                                if ($hw.SubHardware) {
                                    foreach ($sub in $hw.SubHardware) {
                                        try { $sub.Update() } catch {}
                                        if ($sub.Sensors) { $allSensors += $sub.Sensors }
                                    }
                                }
                                foreach ($s in $allSensors) {
                                    if ($s.SensorType.ToString() -ne 'Temperature' -or $null -eq $s.Value) { continue }
                                    $v = [double]$s.Value
                                    if ($ht -eq 'Cpu') {
                                        $diagSensors += "$($s.Name)=$([Math]::Round($v,1))"
                                        if ($v -le 0 -or $v -ge 125) { continue }
                                        if ([string]$s.Name -match '(?i)core\s*\(tctl|tctl|tdie|cpu package|package') {
                                            $temp = [int][Math]::Round($v)
                                            Write-CpuDiagOnce "Admin=$isAdmin Method=LHM HW='$diagHw' Sensors=[$($diagSensors -join '; ')] Result=$temp"
                                            return $temp
                                        }
                                        if ($v -gt 10) {
                                            $coreSum += $v
                                            $coreCnt++
                                        }
                                    } elseif ($ht -eq 'Motherboard' -and $v -gt 10 -and $v -lt 125) {
                                        if ([string]$s.Name -match '(?i)\bcpu\b' -and $null -eq $mbCpuTemp) {
                                            $mbCpuTemp = [int][Math]::Round($v)
                                        }
                                    }
                                }
                            }
                            if ($coreCnt -gt 0) {
                                $temp = [int][Math]::Round($coreSum / $coreCnt)
                                Write-CpuDiagOnce "Admin=$isAdmin Method=LHM-Avg HW='$diagHw' Sensors=[$($diagSensors -join '; ')] Result=$temp"
                                return $temp
                            }
                            if ($null -ne $mbCpuTemp) {
                                Write-CpuDiagOnce "Admin=$isAdmin Method=LHM-MB HW='$diagHw' Result=$mbCpuTemp"
                                return $mbCpuTemp
                            }
                            $pawnOk = $null -ne (Get-Service -Name 'PawnIO' -ErrorAction SilentlyContinue)
                            if (-not $pawnOk) {
                                $diagErr = 'Driver PawnIO no instalado (requerido por LHM 0.9.6 con HVCI; ejecuta Instalar.bat como Admin)'
                            }
                        }
                    } catch {
                        $diagMethod = 'LHM-Err'
                        $diagErr = $_.Exception.Message
                    }
                } else {
                    $diagErr = 'LibreHardwareMonitorLib.dll no encontrada'
                }
            }

            # Nivel 3: Sensor nativo de Windows (MSAcpi_ThermalZoneTemperature o Thermal Zone Information)
            try {
                $tz = Get-CimInstance -Namespace root\WMI -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
                if ($tz -and $tz.CurrentTemperature -gt 2732) {
                    $c = [Math]::Round(($tz.CurrentTemperature / 10.0) - 273.15)
                    if ($c -gt 10 -and $c -lt 125) {
                        $temp = [int]$c
                        Write-CpuDiagOnce "Admin=$isAdmin Method=ACPI Result=$temp"
                        return $temp
                    }
                }
            } catch {}

            try {
                $samples = (Get-Counter '\Thermal Zone Information(*)\Temperature' -ErrorAction Stop).CounterSamples
                foreach ($s in $samples) {
                    $raw = [double]$s.CookedValue
                    if ($raw -gt 273.15) { $raw = $raw - 273.15 }
                    if ($raw -gt 10 -and $raw -lt 125) {
                        $temp = [int][Math]::Round($raw)
                        Write-CpuDiagOnce "Admin=$isAdmin Method=ThermalCounter Result=$temp"
                        return $temp
                    }
                }
            } catch {}
        } catch {
            $diagErr = $_.Exception.Message
        }

        Write-CpuDiagOnce "Admin=$isAdmin Method=$diagMethod HW='$diagHw' Sensors=[$($diagSensors -join '; ')] Result=null Err='$diagErr'"
        return $temp
    }

    # Inicializar PerformanceCounter de CPU una sola vez dentro del Runspace
    if ($null -eq $script:CpuCounter) {
        try {
            $script:CpuCounter = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total')
            $null = $script:CpuCounter.NextValue()
        } catch { $script:CpuCounter = $null }
    }

    $cpuPct = $null
    if ($null -ne $script:CpuCounter) {
        try {
            $val = [double]$script:CpuCounter.NextValue()
            $cpuPct = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($val)))
        } catch {}
    }

    # RAM via Win32_OperatingSystem
    $ramPct = $null
    $ramUsedGb = $null
    $ramTotalGb = $null
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property TotalVisibleMemorySize, FreePhysicalMemory
        if ($os -and $os.TotalVisibleMemorySize -gt 0) {
            $totalKb = [double]$os.TotalVisibleMemorySize
            $freeKb  = [double]$os.FreePhysicalMemory
            $usedKb  = [Math]::Max(0.0, $totalKb - $freeKb)
            $ramPct     = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round(($usedKb / $totalKb) * 100.0)))
            $ramUsedGb  = [Math]::Round($usedKb / 1048576.0, 1)
            $ramTotalGb = [Math]::Round($totalKb / 1048576.0, 1)
        }
    } catch {}

    # Temperatura de CPU universal (cadena de 3 niveles; inicializa $script:LhmComputer si esta disponible)
    $cpuTempC = Get-CpuTemperature -BaseDir $ScriptDir

    # GPU % y Temperatura:
    #   1) Prioridad GPU %: PerformanceCounter persistentes ('GPU Engine' -> 'Utilization Percentage')
    #      filtrando solo motores reales de carga (3D, VideoDecode, VideoEncode, Compute; sin Copy),
    #      sumando por tipo de motor y tomando el maximo (identico al Administrador de tareas).
    #   2) Respaldo GPU %: LibreHardwareMonitorLib priorizando 'D3D 3D' (y evitando saltos binarios 0<->100 de 'GPU Core').
    #   3) Ultimo respaldo GPU % y temperatura: AMD ADL (atiadlxx.dll) + WMI.
    #   4) Suavizado exponencial (EMA alpha=0.35) + historial corto de 3 lecturas ($script:GpuHistory).
    $gpuTempC  = $null
    $rawGpuPct = $null
    $gpuPct    = $null
    $adlPct    = $null
    try {
        $adl = [AmdAdlReader]::ReadGpuMetrics()
        if ($adl -and $adl.Length -ge 2) {
            if ($adl[0] -gt 0 -and $adl[0] -lt 130) { $gpuTempC = [int]$adl[0] }
            if ($adl[1] -ge 0 -and $adl[1] -le 100) { $adlPct   = [int]$adl[1] }
        }
    } catch {}

    # Nivel 1 GPU %: Lectura persistente por categoria ('GPU Engine' -> 'Utilization Percentage')
    # usando ReadCategory() + CounterSample.Calculate() (~25ms por ciclo, excluyendo engtype_Copy)
    if ($null -eq $script:GpuEngineCategory) {
        try { $script:GpuEngineCategory = New-Object System.Diagnostics.PerformanceCounterCategory('GPU Engine') } catch {}
    }
    if ($null -ne $script:GpuEngineCategory) {
        try {
            $currCol = $script:GpuEngineCategory.ReadCategory()['Utilization Percentage']
            if ($null -ne $currCol) {
                $nextSamples = @{}
                $engineTotals = @{}
                foreach ($inst in $currCol.Keys) {
                    if ($inst -match '(?i)engtype_(3D|VideoDecode|VideoEncode|Compute)(?:$|[^a-z])') {
                        $engKey = $matches[1].ToLowerInvariant()
                        $currSample = $currCol[$inst].Sample
                        $nextSamples[$inst] = $currSample
                        if ($null -ne $script:PrevGpuSamples -and $script:PrevGpuSamples.ContainsKey($inst)) {
                            $v = [double][System.Diagnostics.CounterSample]::Calculate($script:PrevGpuSamples[$inst], $currSample)
                            if ($v -lt 0.0) { $v = 0.0 }
                            if (-not $engineTotals.ContainsKey($engKey)) { $engineTotals[$engKey] = 0.0 }
                            $engineTotals[$engKey] += $v
                        }
                    }
                }
                $script:PrevGpuSamples = $nextSamples
                if ($engineTotals.Count -gt 0) {
                    $maxEng = 0.0
                    foreach ($val in $engineTotals.Values) {
                        if ($val -gt $maxEng) { $maxEng = $val }
                    }
                    $rawGpuPct = [Math]::Max(0.0, [Math]::Min(100.0, $maxEng))
                }
            }
        } catch {}
    }

    # Nivel 2 GPU % (y temp respaldo): LibreHardwareMonitorLib (prioriza D3D 3D/Video/Compute; filtra saltos binarios de GPU Core)
    if ($null -ne $script:LhmComputer) {
        try {
            $lhmGpuCore = $null
            $lhmD3dMax  = $null
            foreach ($hw in $script:LhmComputer.Hardware) {
                $ht = $hw.HardwareType.ToString()
                if ($ht -notmatch '^Gpu') { continue }
                $hw.Update()
                $gpuSensors = @()
                if ($hw.Sensors) { $gpuSensors += $hw.Sensors }
                if ($hw.SubHardware) {
                    foreach ($sub in $hw.SubHardware) {
                        try { $sub.Update() } catch {}
                        if ($sub.Sensors) { $gpuSensors += $sub.Sensors }
                    }
                }
                foreach ($s in $gpuSensors) {
                    if ($null -eq $s.Value) { continue }
                    $st = $s.SensorType.ToString()
                    $sn = [string]$s.Name
                    $v  = [double]$s.Value
                    if ($st -eq 'Load' -and $v -ge 0 -and $v -le 100) {
                        if ($sn -match '(?i)^d3d\s+(3d|video\s*decode|video\s*encode|compute)$') {
                            if ($null -eq $lhmD3dMax -or $v -gt $lhmD3dMax) { $lhmD3dMax = $v }
                        } elseif ($sn -match '(?i)^gpu core$' -and $null -eq $lhmGpuCore) {
                            $lhmGpuCore = $v
                        }
                    } elseif ($st -eq 'Temperature' -and $null -eq $gpuTempC -and $v -gt 10 -and $v -lt 125) {
                        if ($sn -match '(?i)gpu core|gpu temp|\bgpu\b') {
                            $gpuTempC = [int][Math]::Round($v)
                        }
                    }
                }
            }
            if ($null -eq $rawGpuPct) {
                if ($null -ne $lhmD3dMax) {
                    $rawGpuPct = $lhmD3dMax
                } elseif ($null -ne $lhmGpuCore) {
                    $prevRef = if ($null -ne $script:GpuEma) { [double]$script:GpuEma } else { $lhmGpuCore }
                    $isBinarySpike = (($lhmGpuCore -ge 99.0 -and $prevRef -le 15.0) -or ($lhmGpuCore -le 1.0 -and $prevRef -ge 85.0))
                    if (-not $isBinarySpike) { $rawGpuPct = $lhmGpuCore }
                }
            }
        } catch {}
    }

    # Nivel 3 GPU %: respaldo AMD ADL si los niveles anteriores no devolvieron lectura
    if ($null -eq $rawGpuPct -and $null -ne $adlPct) {
        $rawGpuPct = [double]$adlPct
    }

    # Suavizado (historial de 3 lecturas + EMA alpha=0.35) para amortiguar picos de un solo tick
    if ($null -ne $rawGpuPct) {
        if ($null -eq $script:GpuHistory) { $script:GpuHistory = New-Object 'System.Collections.Generic.List[double]' }
        $script:GpuHistory.Add([double]$rawGpuPct)
        while ($script:GpuHistory.Count -gt 3) { $script:GpuHistory.RemoveAt(0) }

        $sumHist = 0.0
        foreach ($hVal in $script:GpuHistory) { $sumHist += $hVal }
        $avg3 = $sumHist / $script:GpuHistory.Count

        if ($null -eq $script:GpuEma) {
            $script:GpuEma = $avg3
        } else {
            $script:GpuEma = (0.35 * $avg3) + (0.65 * [double]$script:GpuEma)
        }
        $gpuPct = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($script:GpuEma)))
    } elseif ($null -ne $script:GpuEma) {
        $gpuPct = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($script:GpuEma)))
    }

    # Respaldo temperatura GPU via WMI si sigue nula
    if ($null -eq $gpuTempC) {
        foreach ($ns in @('root\LibreHardwareMonitor', 'root\OpenHardwareMonitor', 'root\HWiNFO')) {
            if ($null -ne $gpuTempC) { break }
            try {
                $sensors = Get-CimInstance -Namespace $ns -ClassName Sensor -Filter "SensorType='Temperature'" -ErrorAction Stop
                foreach ($s in $sensors) {
                    $v = [double]$s.Value
                    if ($v -gt 10 -and $v -lt 125 -and ([string]$s.Name -match '(?i)gpu core|gpu temp|\bgpu\b')) {
                        $gpuTempC = [int][Math]::Round($v)
                        break
                    }
                }
            } catch {}
        }
    }

    # Velocidad de Red en tiempo real (Get-NetAdapterStatistics entre ciclos)
    $netDownBps = $null
    $netUpBps   = $null
    try {
        $stats = Get-NetAdapterStatistics -ErrorAction SilentlyContinue
        if ($stats) {
            $rxTotal = [double]0
            $txTotal = [double]0
            foreach ($st in $stats) {
                $rxTotal += [double]$st.ReceivedBytes
                $txTotal += [double]$st.SentBytes
            }
            $nowUtc = [DateTime]::UtcNow
            if ($null -ne $script:PrevNetTime) {
                $dtSec = ($nowUtc - $script:PrevNetTime).TotalSeconds
                if ($dtSec -gt 0.25) {
                    $netDownBps = [Math]::Max(0.0, ($rxTotal - $script:PrevNetRx) / $dtSec)
                    $netUpBps   = [Math]::Max(0.0, ($txTotal - $script:PrevNetTx) / $dtSec)
                }
            }
            $script:PrevNetRx   = $rxTotal
            $script:PrevNetTx   = $txTotal
            $script:PrevNetTime = $nowUtc
        }
    } catch {}

    # Deteccion inteligente de juegos activos (Game Bar + rutas de bibliotecas + nombres protegidos por anticheat + render DXGI/D3D9 > 15 FPS, 100% pasiva)
    function Get-ActiveGameProcess {
        param($PidFpsDict)
        $nowUtc = [DateTime]::UtcNow

        # a) Cachear rutas y nombres de juegos registrados por Windows Game Bar cada 60s
        if ($null -eq $script:GameBarPaths -or ($nowUtc - $script:GameBarLastSync).TotalSeconds -ge 60.0) {
            $script:GameBarLastSync = $nowUtc
            $pathSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            $nameSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            try {
                $regRoot = 'HKCU:\System\GameConfigStore\Children'
                if (Test-Path $regRoot) {
                    Get-ChildItem -Path $regRoot -ErrorAction SilentlyContinue | ForEach-Object {
                        try {
                            $p = (Get-ItemProperty -Path $_.PSPath -Name 'MatchedExeFullPath' -ErrorAction SilentlyContinue).MatchedExeFullPath
                            if (-not [string]::IsNullOrWhiteSpace($p)) {
                                $pt = $p.Trim()
                                [void]$pathSet.Add($pt)
                                $bn = [System.IO.Path]::GetFileNameWithoutExtension($pt).ToLowerInvariant()
                                if (-not [string]::IsNullOrWhiteSpace($bn)) { [void]$nameSet.Add($bn) }
                            }
                        } catch {}
                    }
                }
            } catch {}
            $script:GameBarPaths = $pathSet
            $script:GameBarNames = $nameSet
        }

        # b) Cachear tabla de procesos activos via WMI (sin abrir handles invasivos sobre anticheat) cada 4s
        if ($null -eq $script:ProcPathMap -or ($nowUtc - $script:ProcMapLastSync).TotalSeconds -ge 4.0) {
            $script:ProcMapLastSync = $nowUtc
            $map = @{}
            try {
                Get-CimInstance -ClassName Win32_Process -Property ProcessId, Name, ExecutablePath -ErrorAction SilentlyContinue | ForEach-Object {
                    $pidKey = [uint32]$_.ProcessId
                    $exeName = if ($_.Name) { [System.IO.Path]::GetFileNameWithoutExtension([string]$_.Name).ToLowerInvariant() } else { '' }
                    $exePath = if ($_.ExecutablePath) { [string]$_.ExecutablePath } else { '' }
                    $map[$pidKey] = @{ Name = $exeName; Path = $exePath }
                }
            } catch {}
            $script:ProcPathMap = $map
        }

        $excludedExact = @(
            'brave', 'chrome', 'msedge', 'firefox', 'opera', 'discord', 'obs64',
            'explorer', 'dwm', 'csrss', 'powershell', 'pwsh', 'upc',
            'gamebar', 'gamebarftserver', 'exitlag'
        )
        $excludedPatterns = @(
            '*leagueclient*', '*riotclient*', '*riot*', '*steam*', '*epicgames*',
            '*battlenet*', '*battle.net*', '*eaapp*', '*eadesktop*', '*ubisoft*',
            '*gog*', '*xbox*', '*blitz*', '*overwolf*', '*porofessor*',
            '*mobalytics*', '*webhelper*', '*webview*', '*cef*',
            '*crashhandler*', '*antigravity*', '*spotify*', '*electron*',
            'nvidia*', 'amd*', '*exitlag*', '*gamebar*'
        )
        $knownGames = @(
            'league of legends', 'valorant-win64-shipping', 'wow', 'wowclassic', 'wowt',
            'cs2', 'dota2', 'fortniteclient-win64-shipping', 'r5apex', 'overwatch', 'genshinimpact'
        )
        $libPattern = '(?i)\\(Riot Games|Steam\\steamapps|Epic Games|Battle\.net|World of Warcraft|MuOnline)\\'

        function Test-IsExcludedProc {
            param([string]$ProcName, [string]$ProcPath = '')
            if (-not [string]::IsNullOrWhiteSpace($ProcName) -and ($knownGames -contains $ProcName)) { return $false }
            if (-not [string]::IsNullOrWhiteSpace($ProcPath)) {
                if ($ProcPath -match '(?i)^[A-Z]:\\Windows\\' -or $ProcPath -match '(?i)\\AppData\\Local\\Programs\\') {
                    return $true
                }
            }
            if ([string]::IsNullOrWhiteSpace($ProcName)) { return $true }
            if ($excludedExact -contains $ProcName) { return $true }
            foreach ($pat in $excludedPatterns) {
                if ($ProcName -like $pat) { return $true }
            }
            return $false
        }

        $fgPid = [uint32]0
        try { $fgPid = [EtwFpsMonitor]::GetForegroundPid() } catch {}

        $bestPid = [uint32]0
        $bestFps = 0
        $fgGameFps = 0
        $dwmFps = 0

        if ($null -ne $PidFpsDict -and $PidFpsDict.Count -gt 0) {
            foreach ($kv in $PidFpsDict.GetEnumerator()) {
                $procId = [uint32]$kv.Key
                $pFps = [int]$kv.Value
                if ($pFps -le 0) { continue }

                $info = if ($script:ProcPathMap.ContainsKey($procId)) { $script:ProcPathMap[$procId] } else { $null }
                $pName = if ($info) { $info.Name } else { '' }
                $pPath = if ($info) { $info.Path } else { '' }

                if ($pName -eq 'dwm') {
                    if ($pFps -gt $dwmFps) { $dwmFps = $pFps }
                    continue
                }
                if (Test-IsExcludedProc -ProcName $pName -ProcPath $pPath) { continue }

                $isKnownMatchExe = ($knownGames -contains $pName)
                $isRegisteredGame = ($pPath -and ($script:GameBarPaths.Contains($pPath) -or ($pPath -match $libPattern))) -or
                                    ($pName -and $script:GameBarNames.Contains($pName))
                $isGame = $isKnownMatchExe -or ($isRegisteredGame -and [IslandWin32]::HasNonMinimizedWindow($procId))

                if ($isGame) {
                    if ($procId -eq $fgPid) {
                        $fgGameFps = $pFps
                    }
                    if ($pFps -gt $bestFps) {
                        $bestFps = $pFps
                        $bestPid = $procId
                    }
                }
            }
        }

        if ($fgGameFps -gt 0) {
            return [PSCustomObject]@{ Pid = $fgPid; Fps = $fgGameFps; Source = 'Direct-FG' }
        }
        if ($bestFps -gt 0) {
            return [PSCustomObject]@{ Pid = $bestPid; Fps = $bestFps; Source = 'Direct-BG' }
        }

        # Fallback DX11 Flip-Model en ventana / modo sin Admin: si hay un juego activo sin minimizar cuyo PID directo dio 0 FPS, usar FPS de dwm.exe (ETW) o DwmGetCompositionTimingInfo (sin Admin)
        $dwmTimingFps = 0
        try { $dwmTimingFps = [EtwFpsMonitor]::ReadDwmTimingFps() } catch {}
        $script:LastDwmEtwFps    = $dwmFps
        $script:LastDwmTimingFps = $dwmTimingFps
        $fallbackFps = if ($dwmFps -gt 0) { $dwmFps } elseif ($dwmTimingFps -gt 0) { $dwmTimingFps } else { 0 }
        $fallbackSrc = if ($dwmFps -gt 0) { 'DWM-ETW' } else { 'DWM-Timing' }

        if ($fallbackFps -gt 0 -and $null -ne $script:ProcPathMap) {
            foreach ($entry in $script:ProcPathMap.GetEnumerator()) {
                $gPid  = [uint32]$entry.Key
                $gName = $entry.Value.Name
                $gPath = $entry.Value.Path
                if (Test-IsExcludedProc -ProcName $gName -ProcPath $gPath) { continue }
                $isKnownGame = ($gPath -and ($script:GameBarPaths.Contains($gPath) -or ($gPath -match $libPattern))) -or
                               ($gName -and ($script:GameBarNames.Contains($gName) -or ($knownGames -contains $gName)))
                if ($isKnownGame) {
                    if (($knownGames -contains $gName) -or [IslandWin32]::HasNonMinimizedWindow($gPid)) {
                        return [PSCustomObject]@{ Pid = $gPid; Fps = $fallbackFps; Source = $fallbackSrc }
                    }
                }
            }
        }
        return $null
    }

    # Contador de FPS pasivo y seguro via ETW nativo (timestamps QPC/Stopwatch) + suavizado EMA (0.35 nuevo + 0.65 anterior)
    $fps = $null
    $fpsErr = ''
    try {
        $pidFpsMap = [EtwFpsMonitor]::ReadAllPidFps()
        $activeGame = Get-ActiveGameProcess -PidFpsDict $pidFpsMap
        if ($null -ne $activeGame -and $activeGame.Fps -gt 0) {
            $script:FpsMissCount = 0
            if ($script:FpsActivePid -ne [uint32]$activeGame.Pid) {
                $script:FpsActivePid   = [uint32]$activeGame.Pid
                $script:FpsEma         = $null
                $script:FpsOutlierSkip = 0
            }
            $rawFps = [double]$activeGame.Fps
            if ($null -eq $script:FpsEma -or [double]$script:FpsEma -le 0.0) {
                $script:FpsEma = $rawFps
                $script:FpsOutlierSkip = 0
            } else {
                $emaCur = [double]$script:FpsEma
                $isOutlier = ($emaCur -ge 15.0) -and (($rawFps -lt ($emaCur * 0.35)) -or ($rawFps -gt ($emaCur * 2.2)))
                if ($isOutlier -and $script:FpsOutlierSkip -lt 1) {
                    $script:FpsOutlierSkip++
                } else {
                    $script:FpsOutlierSkip = 0
                    $script:FpsEma = (0.35 * $rawFps) + (0.65 * $emaCur)
                }
            }
            $fps = [int][Math]::Max(1, [Math]::Min(1000, [Math]::Round([double]$script:FpsEma)))
        } else {
            # Sin juego activo: reiniciar EMA de inmediato para ocultar CompactFpsGroup al instante
            $script:FpsEma         = 0.0
            $script:FpsActivePid   = [uint32]0
            $script:FpsMissCount   = 0
            $script:FpsOutlierSkip = 0
        }
        if ($null -eq $script:FpsPollCount) { $script:FpsPollCount = 0 }
        $script:FpsPollCount++
        if (-not $script:FpsDiagLogged -and ($script:FpsPollCount -ge 3 -or $null -ne $fps)) {
            $script:FpsDiagLogged = $true
            $etwDiag = [EtwFpsMonitor]::GetDiagSummary()
            $rawCount = if ($pidFpsMap) { $pidFpsMap.Count } else { 0 }
            $agTxt = if ($activeGame) { "Pid=$($activeGame.Pid) Fps=$($activeGame.Fps) Src=$($activeGame.Source)" } else { 'none' }
            if (-not [string]::IsNullOrWhiteSpace($StartupLogPath)) {
                "$(Get-Date -Format 'HH:mm:ss.fff') FpsDiag: $etwDiag RawPids=$rawCount DwmEtw=$($script:LastDwmEtwFps) DwmTiming=$($script:LastDwmTimingFps) ActiveGame=[$agTxt] Result=$fps" | Out-File -FilePath $StartupLogPath -Encoding UTF8 -Append
            }
        }
    } catch {
        $fpsErr = $_.Exception.Message
        if (-not $script:FpsDiagLogged -and -not [string]::IsNullOrWhiteSpace($StartupLogPath)) {
            $script:FpsDiagLogged = $true
            "$(Get-Date -Format 'HH:mm:ss.fff') FpsDiag: Err='$fpsErr'" | Out-File -FilePath $StartupLogPath -Encoding UTF8 -Append
        }
    }

    return [PSCustomObject]@{
        CpuPct     = $cpuPct
        RamPct     = $ramPct
        RamUsedGb  = $ramUsedGb
        RamTotalGb = $ramTotalGb
        GpuPct     = $gpuPct
        CpuTempC   = $cpuTempC
        GpuTempC   = $gpuTempC
        Fps        = $fps
        NetDownBps = $netDownBps
        NetUpBps   = $netUpBps
    }
}

$script:HwRunspace = [RunspaceFactory]::CreateRunspace()
$script:HwRunspace.Open()
$script:HwJobPs = $null
$script:HwJobHandle = $null
$script:HwState = [PSCustomObject]@{
    CpuPct     = $null
    RamPct     = $null
    RamUsedGb  = $null
    RamTotalGb = $null
    GpuPct     = $null
    CpuTempC   = $null
    GpuTempC   = $null
    Fps        = $null
    NetDownBps = $null
    NetUpBps   = $null
}

function Start-HardwareRefresh {
    if ($null -ne $script:HwJobHandle) { return }
    try {
        $ps = [PowerShell]::Create()
        $ps.Runspace = $script:HwRunspace
        [void]$ps.AddScript($script:HwPollScript).AddArgument($script:ScriptDir).AddArgument($script:StartupLogPath)
        $script:HwJobPs = $ps
        $script:HwJobHandle = $ps.BeginInvoke()
    } catch {
        $script:HwJobPs = $null
        $script:HwJobHandle = $null
    }
}

function Complete-HardwareRefreshIfReady {
    if ($null -eq $script:HwJobHandle -or -not $script:HwJobHandle.IsCompleted) { return $false }
    try {
        $out = $script:HwJobPs.EndInvoke($script:HwJobHandle)
        if ($out -and $out.Count -gt 0) {
            $script:HwState = $out[0]
        }
    } catch {} finally {
        if ($script:HwJobPs) { $script:HwJobPs.Dispose() }
        $script:HwJobPs = $null
        $script:HwJobHandle = $null
    }
    return $true
}

# --- Monitor nativo de Bateria Bluetooth en Segundo Plano (cada 15s, sin admin) ---
$script:BtPollScript = {
    $ErrorActionPreference = 'SilentlyContinue'
    $byName = @{}
    try {
        $allDevs = Get-PnpDevice -Status OK -ErrorAction SilentlyContinue | Where-Object {
            $_.Class -in @('Bluetooth', 'System', 'HIDClass', 'MEDIA') -or $_.InstanceId -match 'BTH|HID'
        }

        # 1) Detectar contenedores Bluetooth realmente conectados (padre/hermano IsConnected = True)
        $connectedContainers = @{}
        $containerNames = @{}
        foreach ($d in $allDevs) {
            if ($d.Class -eq 'Bluetooth' -or $d.InstanceId -match '^BTH(ENUM|LE)\\DEV_') {
                $conn = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName '{83DA6326-97A6-4088-9453-A1923F573B29} 15' -ErrorAction SilentlyContinue
                if ($conn -and $conn.Data -eq $true) {
                    $cont = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ContainerId' -ErrorAction SilentlyContinue
                    if ($cont -and $cont.Data) {
                        $cid = [string]$cont.Data
                        $connectedContainers[$cid] = $true
                        if (-not [string]::IsNullOrWhiteSpace($d.FriendlyName) -and -not $containerNames.ContainsKey($cid)) {
                            $containerNames[$cid] = [string]$d.FriendlyName
                        }
                    }
                }
            }
        }

        # 2) Buscar todos los nodos PnP que expongan {104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2
        foreach ($d in $allDevs) {
            $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2' -ErrorAction SilentlyContinue
            if ($null -eq $p -or $null -eq $p.Data) { continue }
            $pct = [int]$p.Data
            if ($pct -lt 0 -or $pct -gt 100) { continue }

            # Verificar que este nodo o su contenedor padre/hermano Bluetooth este conectado
            $isConn = $false
            $conn = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName '{83DA6326-97A6-4088-9453-A1923F573B29} 15' -ErrorAction SilentlyContinue
            if ($conn -and $conn.Data -eq $true) { $isConn = $true }

            $cid = ''
            $cont = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ContainerId' -ErrorAction SilentlyContinue
            if ($cont -and $cont.Data) {
                $cid = [string]$cont.Data
                if ($connectedContainers.ContainsKey($cid)) { $isConn = $true }
            }
            if (-not $isConn) { continue }

            $rawName = if ($cid -and $containerNames.ContainsKey($cid)) { $containerNames[$cid] } else { [string]$d.FriendlyName }
            if ([string]::IsNullOrWhiteSpace($rawName)) { $rawName = 'Dispositivo Bluetooth' }
            $cleanName = ($rawName -replace '(?i)\s*(Hands-Free\s*AG\s*Audio|Hands-Free\s*AG|Hands-Free|Stereo|Transporte\s*AVRCP|Avrcp\s*Transport|Battery\s*Service|GATT\s*Service)$', '').Trim()
            $cleanName = ($cleanName -replace '^(?i)LE_', '').Trim()
            if ([string]::IsNullOrWhiteSpace($cleanName)) { $cleanName = $rawName.Trim() }

            if (-not $byName.ContainsKey($cleanName) -or $pct -gt $byName[$cleanName]) {
                $byName[$cleanName] = $pct
            }
        }
    } catch {}

    $list = @()
    foreach ($k in ($byName.Keys | Sort-Object)) {
        $list += [PSCustomObject]@{
            Name    = $k
            Percent = [int]$byName[$k]
        }
    }
    return ,@($list)
}

$script:BtRunspace = [RunspaceFactory]::CreateRunspace()
$script:BtRunspace.Open()
$script:BtJobPs = $null
$script:BtJobHandle = $null
$script:BtDevices = @()

function Start-BluetoothRefresh {
    if ($null -ne $script:BtJobHandle) { return }
    try {
        $ps = [PowerShell]::Create()
        $ps.Runspace = $script:BtRunspace
        [void]$ps.AddScript($script:BtPollScript)
        $script:BtJobPs = $ps
        $script:BtJobHandle = $ps.BeginInvoke()
    } catch {
        $script:BtJobPs = $null
        $script:BtJobHandle = $null
    }
}

function Complete-BluetoothRefreshIfReady {
    if ($null -eq $script:BtJobHandle -or -not $script:BtJobHandle.IsCompleted) { return $false }
    try {
        $out = $script:BtJobPs.EndInvoke($script:BtJobHandle)
        if ($out -and $out.Count -gt 0 -and $null -ne $out[0]) {
            $script:BtDevices = @($out[0])
        } else {
            $script:BtDevices = @()
        }
    } catch {
        $script:BtDevices = @()
    } finally {
        if ($script:BtJobPs) { $script:BtJobPs.Dispose() }
        $script:BtJobPs = $null
        $script:BtJobHandle = $null
    }
    return $true
}

# --- Interfaz WPF: Dynamic Island Ultra-Fina (Negro Translucido estilo iOS) ---
$collapsedHeight = 34.0
$expandedHeight  = 238.0

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="CreaIsland"
        SizeToContent="WidthAndHeight"
        WindowStartupLocation="Manual"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        ResizeMode="NoResize"
        ShowInTaskbar="False"
        Topmost="True"
        TextOptions.TextFormattingMode="Ideal"
        TextOptions.TextRenderingMode="ClearType"
        UseLayoutRounding="True">
    <Window.Resources>
        <LinearGradientBrush x:Key="NeutralBorderBrush" StartPoint="0.5,0" EndPoint="0.5,1">
            <GradientStop Color="#24FFFFFF" Offset="0.0"/>
            <GradientStop Color="#0FFFFFFF" Offset="1.0"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="GemBarBrush" StartPoint="0,0.5" EndPoint="1,0.5">
            <GradientStop Color="#38BDF8" Offset="0.0"/>
            <GradientStop Color="#818CF8" Offset="1.0"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="CldBarBrush" StartPoint="0,0.5" EndPoint="1,0.5">
            <GradientStop Color="#FB7185" Offset="0.0"/>
            <GradientStop Color="#A78BFA" Offset="1.0"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="HwBarBrush" StartPoint="0,0.5" EndPoint="1,0.5">
            <GradientStop Color="#D4D4D8" Offset="0.0"/>
            <GradientStop Color="#F8FAFC" Offset="1.0"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="VolBarBrush" StartPoint="0,0.5" EndPoint="1,0.5">
            <GradientStop Color="#008599" Offset="0.0"/>
            <GradientStop Color="#4B89FF" Offset="1.0"/>
        </LinearGradientBrush>
        <Style x:Key="MediaBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#D4D4D8"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Width" Value="22"/>
            <Setter Property="Height" Value="22"/>
            <Setter Property="FontFamily" Value="Segoe UI Symbol"/>
            <Setter Property="FontSize" Value="10"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="11">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#22FFFFFF"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#36FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid x:Name="RootGrid" Margin="0">
        <Grid.LayoutTransform>
            <ScaleTransform x:Name="RootScale" ScaleX="1" ScaleY="1"/>
        </Grid.LayoutTransform>
        <Border x:Name="PillBorder"
                Height="34"
                VerticalAlignment="Top"
                HorizontalAlignment="Center"
                Background="#DD08080A"
                BorderBrush="{StaticResource NeutralBorderBrush}"
                BorderThickness="1"
                CornerRadius="17"
                RenderTransformOrigin="0.5,0.0"
                ClipToBounds="True">
            <Border.ContextMenu>
                <ContextMenu x:Name="IslandContextMenu" Background="#181A20" Foreground="#F8FAFC" BorderBrush="#2AFFFFFF" BorderThickness="1">
                    <MenuItem x:Name="CtxAlwaysVisible" Header="Siempre visible (Fijo): Desactivado" IsCheckable="True" IsChecked="False"/>
                    <Separator/>
                    <MenuItem x:Name="CtxCenter" Header="Centrar arriba"/>
                    <MenuItem x:Name="CtxHide" Header="Ocultar CreaIsland"/>
                    <MenuItem x:Name="CtxExit" Header="Salir"/>
                </ContextMenu>
            </Border.ContextMenu>
            <Border.RenderTransform>
                <ScaleTransform x:Name="PillScale" ScaleX="1" ScaleY="1"/>
            </Border.RenderTransform>

            <StackPanel Orientation="Vertical">
                <!-- FILA COMPACTA ULTRA-FINA (34px) + OVERLAY TEMPORAL DE VOLUMEN -->
                <Grid Height="32">
                <Grid Height="32" Margin="6,0,14,0" VerticalAlignment="Center">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <!-- Bloque multimedia compacto (oculto por defecto hasta detectar sesion activa; solo titulo/artista es flexible) -->
                    <Grid x:Name="CompactMediaSection" Grid.Column="0" VerticalAlignment="Center" Visibility="Collapsed" Opacity="0">
                        <Grid.LayoutTransform>
                            <ScaleTransform x:Name="CompactMediaScale" ScaleX="0" ScaleY="1"/>
                        </Grid.LayoutTransform>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>

                        <!-- Mini caratula 24x24 redondeada + badge vectorial de plataforma 12x12 -->
                        <Grid Grid.Column="0" Width="26" Height="26" VerticalAlignment="Center" ClipToBounds="False">
                            <Border Width="24" Height="24" CornerRadius="7" Background="#CC121215" BorderBrush="#1FFFFFFF" BorderThickness="0.6" HorizontalAlignment="Left" VerticalAlignment="Center" SnapsToDevicePixels="True">
                                <Grid Width="24" Height="24">
                                    <TextBlock x:Name="ArtFallback" Text="&#x266B;" Foreground="#9CA3AF" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    <Image x:Name="ArtImage" Width="24" Height="24" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality">
                                        <Image.Clip>
                                            <RectangleGeometry Rect="0,0,24,24" RadiusX="7" RadiusY="7"/>
                                        </Image.Clip>
                                    </Image>
                                </Grid>
                            </Border>
                            <Border x:Name="CompactPlatformBadge" Width="12" Height="12" CornerRadius="6" Background="#F008080A" BorderBrush="#33FFFFFF" BorderThickness="0.75" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed">
                                <Viewbox Width="8.5" Height="8.5" HorizontalAlignment="Center" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="CompactPlatformPath" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                            </Border>
                        </Grid>

                        <!-- Titulo / Artista compacto (unica columna flexible) -->
                        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="6,0,5,0" MaxWidth="130">
                            <TextBlock x:Name="CompactTitle" Text="Sin reproduccion" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="11.5" LineHeight="13" LineStackingStrategy="BlockLineHeight" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="CompactArtist" Text="Spotify / YouTube Music" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="10" LineHeight="11.5" LineStackingStrategy="BlockLineHeight" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>

                        <!-- Controles rapidos compactos + boton de bucle multi-estado -->
                        <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="BtnPrev" Style="{StaticResource MediaBtn}" Content="&#x23EE;"/>
                            <Button x:Name="BtnPlay" Style="{StaticResource MediaBtn}" Content="&#x25B6;" FontSize="11" Margin="1,0,1,0"/>
                            <Button x:Name="BtnNext" Style="{StaticResource MediaBtn}" Content="&#x23ED;"/>
                            <Button x:Name="BtnLoop" Style="{StaticResource MediaBtn}" Width="Auto" MinWidth="22" Padding="4,0" Margin="1,0,0,0" Foreground="#71717A" Content="&#x1F501;" FontSize="10" ToolTip="Bucle: Apagado"/>
                        </StackPanel>

                        <!-- Separador sutil -->
                        <Border Grid.Column="3" Width="1" Height="16" Background="#1FFFFFFF" VerticalAlignment="Center" Margin="5,0,6,0"/>
                    </Grid>

                    <!-- Telemetria ultra-compacta CPU / RAM / GPU -->
                    <Border x:Name="CompactHwPill" Grid.Column="1" CornerRadius="11" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" Padding="10,3,11,3" MinWidth="162" VerticalAlignment="Center" Margin="0">
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                            <TextBlock Text="CPU " Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" VerticalAlignment="Center"/>
                            <TextBlock x:Name="CompactCpuPct" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                            <TextBlock Text="  RAM " Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" VerticalAlignment="Center"/>
                            <TextBlock x:Name="CompactRamPct" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                            <TextBlock Text="  GPU " Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" VerticalAlignment="Center"/>
                            <TextBlock x:Name="CompactGpuPct" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                            <StackPanel x:Name="CompactFpsGroup" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
                                <TextBlock Text="  " FontSize="9" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CompactFpsVal" Text="0 FPS" Foreground="#34D399" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                            </StackPanel>
                        </StackPanel>
                    </Border>

                    <!-- Pildora compacta unificada de IA dual (✦ 94% | ✳ 80%, sin recortes) -->
                    <Border x:Name="CompactAiPill" Grid.Column="2" Visibility="Collapsed" Margin="5,0,0,0" CornerRadius="11" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" Padding="12,3,14,3" MinWidth="68" VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                            <StackPanel x:Name="CompactGemGroup" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
                                <Viewbox Width="11" Height="11" VerticalAlignment="Center" Margin="0,0,4,0">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M 12,1.5 C 12.6,7.8 16.2,11.4 22.5,12 C 16.2,12.6 12.6,16.2 12,22.5 C 11.4,16.2 7.8,12.6 1.5,12 C 7.8,11.4 11.4,7.8 12,1.5 Z" Fill="{StaticResource VolBarBrush}"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="CompactGeminiPct" Text="--" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" Padding="0,0,2,0" VerticalAlignment="Center"/>
                            </StackPanel>
                            <TextBlock x:Name="CompactAiSep" Text="|" Foreground="#52525B" FontFamily="Segoe UI Variable Small, Segoe UI" FontSize="9.5" Margin="6,0,6,0" VerticalAlignment="Center" Visibility="Collapsed"/>
                            <StackPanel x:Name="CompactCldGroup" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
                                <Viewbox Width="11" Height="11" VerticalAlignment="Center" Margin="0,0,4,0">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M 12,2.5 L 12,21.5 M 3.8,7.2 L 20.2,16.8 M 20.2,7.2 L 3.8,16.8 M 2.5,12 L 21.5,12" Stroke="#F59E0B" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="CompactClaudePct" Text="--" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" Padding="0,0,2,0" VerticalAlignment="Center"/>
                            </StackPanel>
                        </StackPanel>
                    </Border>

                    <!-- Mini pildora discreta de bateria Bluetooth (oculta si no hay dispositivos conectados) -->
                    <Border x:Name="CompactBtPill" Grid.Column="3" Visibility="Collapsed" Margin="5,0,0,0" CornerRadius="11" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" Padding="8,3,10,3" MinWidth="54" VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Viewbox Width="11" Height="11" VerticalAlignment="Center" Margin="0,0,4,0">
                                <Canvas Width="24" Height="24">
                                    <Path x:Name="CompactBtIcon" Data="M 4,13.5 A 8,8 0 0 1 20,13.5 M 4,13.5 L 4,17.5 C 4,19 5.1,20 6.5,20 L 7.5,20 L 7.5,13.5 Z M 20,13.5 L 20,17.5 C 20,19 18.9,20 17.5,20 L 16.5,20 L 16.5,13.5 Z" Stroke="#D4D4D8" StrokeThickness="2.1" Fill="Transparent" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="CompactBtPct" Text="--%" Foreground="#D4D4D8" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- Indicador contextual temporal de volumen (~1.5s al girar la rueda del mouse) -->
                <Border x:Name="CompactVolOverlay" Visibility="Collapsed" Background="#F208080A" CornerRadius="16" Padding="12,0" VerticalAlignment="Stretch" HorizontalAlignment="Stretch">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                        <Viewbox Width="12" Height="12" VerticalAlignment="Center" Margin="0,0,6,0">
                            <Canvas Width="24" Height="24">
                                <Path Data="M 4,9.5 L 8.5,9.5 L 14,5 L 14,19 L 8.5,14.5 L 4,14.5 Z" Fill="#4B89FF"/>
                                <Path Data="M 17,8.5 C 18.8,10.2 18.8,13.8 17,15.5 M 19.8,6.2 C 22.8,9.2 22.8,14.8 19.8,17.8" Stroke="#008599" StrokeThickness="2.0" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                            </Canvas>
                        </Viewbox>
                        <TextBlock Text="VOL" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" VerticalAlignment="Center" Margin="0,0,7,0"/>
                        <Border Width="96" Height="4.5" CornerRadius="2.25" Background="#27272A" VerticalAlignment="Center" ClipToBounds="True">
                            <Border x:Name="CompactVolBar" Width="0" HorizontalAlignment="Left" CornerRadius="2.25" Background="{StaticResource VolBarBrush}"/>
                        </Border>
                        <TextBlock x:Name="CompactVolPct" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="10" VerticalAlignment="Center" Margin="7,0,0,0" MinWidth="28" TextAlignment="Right"/>
                    </StackPanel>
                </Border>
                </Grid>

                <!-- PANEL EXPANDIBLE EN HOVER -->
                <Border x:Name="DetailPanel" Margin="10,2,10,9" Padding="0,8,0,0" BorderBrush="#1AFFFFFF" BorderThickness="0,1,0,0" MinWidth="360" MaxWidth="460" Visibility="Collapsed">
                    <StackPanel Orientation="Vertical">
                        <!-- Detalle completo de musica + barra de progreso interactiva (Seek) -->
                        <StackPanel x:Name="DetailMediaSection" Margin="0,0,0,8" Visibility="Collapsed">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <StackPanel Grid.Column="0" Margin="0,0,8,0">
                                    <TextBlock x:Name="DetailTitle" Text="Sin reproduccion activa" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="SemiBold" FontSize="12" TextTrimming="CharacterEllipsis"/>
                                    <TextBlock x:Name="DetailSub" Text="Abre Spotify o YouTube Music en Edge/Chrome" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="10" TextTrimming="CharacterEllipsis"/>
                                </StackPanel>
                                <Border x:Name="DetailSourceBadgeBorder" Grid.Column="1" CornerRadius="9" Background="#CC121215" BorderBrush="#1FFFFFFF" BorderThickness="0.75" Padding="7,2.5,8,2.5" VerticalAlignment="Center">
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <Viewbox x:Name="DetailPlatformIconBox" Width="12" Height="12" Margin="0,0,5,0" VerticalAlignment="Center" Visibility="Collapsed">
                                            <Canvas Width="24" Height="24">
                                                <Path x:Name="DetailPlatformPath" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock x:Name="DetailSourceBadge" Text="EN ESPERA" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" VerticalAlignment="Center"/>
                                    </StackPanel>
                                </Border>
                            </Grid>

                            <!-- Barra de progreso multimedia interactiva (clic para buscar posicion) -->
                            <Grid x:Name="DetailSeekRow" Margin="0,5,0,0" Visibility="Collapsed">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock x:Name="DetailPosText" Grid.Column="0" Text="0:00" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontSize="9" VerticalAlignment="Center" MinWidth="26"/>
                                <Grid x:Name="DetailSeekTrack" Grid.Column="1" Height="12" Margin="6,0,6,0" Background="Transparent" Cursor="Hand" VerticalAlignment="Center">
                                    <Border Height="4" CornerRadius="2" Background="#27272A" VerticalAlignment="Center" ClipToBounds="True">
                                        <Border x:Name="DetailSeekBar" Width="0" HorizontalAlignment="Left" CornerRadius="2" Background="#F8FAFC"/>
                                    </Border>
                                </Grid>
                                <TextBlock x:Name="DetailDurText" Grid.Column="2" Text="0:00" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontSize="9" VerticalAlignment="Center" MinWidth="26" TextAlignment="Right"/>
                            </Grid>
                        </StackPanel>

                        <!-- Desglose IA bajo demanda: oculto por defecto mientras Antigravity / Claude no esten activos -->
                        <Grid x:Name="DetailAiGrid" Visibility="Collapsed">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition x:Name="DetailGeminiCol" Width="*"/>
                                <ColumnDefinition x:Name="DetailClaudeSpacerCol" Width="0"/>
                                <ColumnDefinition x:Name="DetailClaudeCol" Width="Auto"/>
                            </Grid.ColumnDefinitions>

                            <!-- Tarjeta Gemini -->
                            <Border x:Name="DetailGeminiCard" Visibility="Collapsed" Grid.Column="0" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" CornerRadius="10" Padding="9,6">
                                <StackPanel>
                                    <Grid>
                                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
                                            <Viewbox Width="12" Height="12" Margin="0,0,5,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path Data="M 12,1.5 C 12.6,7.8 16.2,11.4 22.5,12 C 16.2,12.6 12.6,16.2 12,22.5 C 11.4,16.2 7.8,12.6 1.5,12 C 7.8,11.4 11.4,7.8 12,1.5 Z" Fill="{StaticResource GemBarBrush}"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="DetailGeminiTitle" Text="Gemini" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" VerticalAlignment="Center"/>
                                        </StackPanel>
                                        <TextBlock x:Name="DetailGeminiPct" Text="--" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" HorizontalAlignment="Right"/>
                                    </Grid>
                                    <Border x:Name="DetailGeminiTrack" Height="5" CornerRadius="2.5" Background="#27272A" Margin="0,4,0,4" ClipToBounds="True">
                                        <Border x:Name="DetailGeminiBar" Width="0" HorizontalAlignment="Left" CornerRadius="2.5" Background="{StaticResource GemBarBrush}"/>
                                    </Border>
                                    <TextBlock x:Name="DetailGeminiMeta" Text="Consultando cuota..." Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                                </StackPanel>
                            </Border>

                            <!-- Tarjeta Claude (oculta mientras claude.exe no este activo) -->
                            <Border x:Name="DetailClaudeCard" Grid.Column="2" Visibility="Collapsed" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" CornerRadius="10" Padding="9,6">
                                <StackPanel>
                                    <Grid>
                                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
                                            <Viewbox Width="12" Height="12" Margin="0,0,5,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path Data="M 12,2.5 L 12,21.5 M 3.8,7.2 L 20.2,16.8 M 20.2,7.2 L 3.8,16.8 M 2.5,12 L 21.5,12" Stroke="#D97757" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="DetailClaudeTitle" Text="Claude" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" VerticalAlignment="Center"/>
                                        </StackPanel>
                                        <TextBlock x:Name="DetailClaudePct" Text="--" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" HorizontalAlignment="Right"/>
                                    </Grid>
                                    <Border x:Name="DetailClaudeTrack" Height="5" CornerRadius="2.5" Background="#27272A" Margin="0,4,0,4" ClipToBounds="True">
                                        <Border x:Name="DetailClaudeBar" Width="0" HorizontalAlignment="Left" CornerRadius="2.5" Background="{StaticResource CldBarBrush}"/>
                                    </Border>
                                    <TextBlock x:Name="DetailClaudeMeta" Text="Listo para Claude Code / Anthropic" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                                </StackPanel>
                            </Border>
                        </Grid>

                        <!-- Tarjeta Sistema: CPU, RAM (GB), GPU (temperaturas y Red en encabezado) -->
                        <Border x:Name="DetailSystemCard" Margin="0,0,0,0" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" CornerRadius="10" Padding="9,6">
                            <StackPanel Grid.IsSharedSizeScope="True">
                                <Grid Margin="0,0,0,5">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="Sistema" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                    <TextBlock x:Name="DetailSystemTemps" Grid.Column="1" Text="" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9" HorizontalAlignment="Right" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                </Grid>

                                <!-- Fila CPU -->
                                <Grid Margin="0,0,0,4">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="30"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto" SharedSizeGroup="SysValCol"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="CPU" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                                    <Border x:Name="DetailCpuTrack" Grid.Column="1" Height="4" CornerRadius="2" Background="#27272A" VerticalAlignment="Center" Margin="4,0,8,0" ClipToBounds="True">
                                        <Border x:Name="DetailCpuBar" Width="0" HorizontalAlignment="Left" CornerRadius="2" Background="{StaticResource HwBarBrush}"/>
                                    </Border>
                                    <TextBlock x:Name="DetailCpuVal" Grid.Column="2" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" MinWidth="70" Padding="0,0,4,0" TextAlignment="Right" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,2,0"/>
                                </Grid>

                                <!-- Fila RAM -->
                                <Grid Margin="0,0,0,4">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="30"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto" SharedSizeGroup="SysValCol"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="RAM" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                                    <Border x:Name="DetailRamTrack" Grid.Column="1" Height="4" CornerRadius="2" Background="#27272A" VerticalAlignment="Center" Margin="4,0,8,0" ClipToBounds="True">
                                        <Border x:Name="DetailRamBar" Width="0" HorizontalAlignment="Left" CornerRadius="2" Background="{StaticResource HwBarBrush}"/>
                                    </Border>
                                    <TextBlock x:Name="DetailRamVal" Grid.Column="2" Text="-- / -- GB" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" MinWidth="70" Padding="0,0,4,0" TextAlignment="Right" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,2,0"/>
                                </Grid>

                                <!-- Fila GPU -->
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="30"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto" SharedSizeGroup="SysValCol"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="GPU" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" VerticalAlignment="Center"/>
                                    <Border x:Name="DetailGpuTrack" Grid.Column="1" Height="4" CornerRadius="2" Background="#27272A" VerticalAlignment="Center" Margin="4,0,8,0" ClipToBounds="True">
                                        <Border x:Name="DetailGpuBar" Width="0" HorizontalAlignment="Left" CornerRadius="2" Background="{StaticResource HwBarBrush}"/>
                                    </Border>
                                    <TextBlock x:Name="DetailGpuVal" Grid.Column="2" Text="--%" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" MinWidth="70" Padding="0,0,4,0" TextAlignment="Right" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,2,0"/>
                                </Grid>
                            </StackPanel>
                        </Border>

                        <!-- Tarjeta Dispositivos Bluetooth (oculta si no hay dispositivos conectados) -->
                        <Border x:Name="DetailBtCard" Visibility="Collapsed" Margin="0,7,0,0" Background="#CC121215" BorderBrush="#18FFFFFF" BorderThickness="0.75" CornerRadius="10" Padding="9,6">
                            <StackPanel>
                                <Grid Margin="0,0,0,5">
                                    <TextBlock Text="Dispositivos" Foreground="#F8FAFC" FontFamily="Segoe UI Variable Text, Segoe UI" FontWeight="SemiBold" FontSize="10.5" HorizontalAlignment="Left"/>
                                    <TextBlock x:Name="DetailBtCount" Text="" Foreground="#9CA3AF" FontFamily="Segoe UI Variable Small, Segoe UI" FontWeight="SemiBold" FontSize="9.5" HorizontalAlignment="Right"/>
                                </Grid>
                                <StackPanel x:Name="DetailBtList" Orientation="Vertical"/>
                            </StackPanel>
                        </Border>
                    </StackPanel>
                </Border>
            </StackPanel>
        </Border>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader($xaml)
Write-Trace '1:BeforeXamlLoad'
$window = [Windows.Markup.XamlReader]::Load($reader)
Write-Trace '2:AfterXamlLoad'

# Referencias a controles WPF
$rootGrid         = $window.FindName('RootGrid')
$rootScale        = $window.FindName('RootScale')
$pillBorder       = $window.FindName('PillBorder')
$pillScale        = $window.FindName('PillScale')
$ctxAlwaysVisible = $pillBorder.ContextMenu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] -and $_.Name -eq 'CtxAlwaysVisible' } | Select-Object -First 1
$ctxCenter        = $pillBorder.ContextMenu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] -and $_.Name -eq 'CtxCenter' } | Select-Object -First 1
$ctxHide          = $pillBorder.ContextMenu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] -and $_.Name -eq 'CtxHide' } | Select-Object -First 1
$ctxExit          = $pillBorder.ContextMenu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] -and $_.Name -eq 'CtxExit' } | Select-Object -First 1
$compactMediaSec  = $window.FindName('CompactMediaSection')
$compactMediaSc   = $window.FindName('CompactMediaScale')
$compactVolOver   = $window.FindName('CompactVolOverlay')
$compactVolBar    = $window.FindName('CompactVolBar')
$compactVolPct    = $window.FindName('CompactVolPct')
$detailPanel      = $window.FindName('DetailPanel')
$detailMediaSec   = $window.FindName('DetailMediaSection')
$detailSeekRow    = $window.FindName('DetailSeekRow')
$detailPosText    = $window.FindName('DetailPosText')
$detailSeekTrack  = $window.FindName('DetailSeekTrack')
$detailSeekBar    = $window.FindName('DetailSeekBar')
$detailDurText    = $window.FindName('DetailDurText')
$artImage         = $window.FindName('ArtImage')
$artFallback      = $window.FindName('ArtFallback')
$compactPlatBadge = $window.FindName('CompactPlatformBadge')
$compactPlatPath  = $window.FindName('CompactPlatformPath')
$compactTitle     = $window.FindName('CompactTitle')
$compactArtist    = $window.FindName('CompactArtist')
$btnPrev          = $window.FindName('BtnPrev')
$btnPlay          = $window.FindName('BtnPlay')
$btnNext          = $window.FindName('BtnNext')
$btnLoop          = $window.FindName('BtnLoop')
$compactCpuPct    = $window.FindName('CompactCpuPct')
$compactRamPct    = $window.FindName('CompactRamPct')
$compactGpuPct    = $window.FindName('CompactGpuPct')
$compactFpsGroup  = $window.FindName('CompactFpsGroup')
$compactFpsVal    = $window.FindName('CompactFpsVal')
$compactAiPill    = $window.FindName('CompactAiPill')
$compactGemGroup  = $window.FindName('CompactGemGroup')
$compactGemPct    = $window.FindName('CompactGeminiPct')
$compactAiSep     = $window.FindName('CompactAiSep')
$compactCldGroup  = $window.FindName('CompactCldGroup')
$compactCldPct    = $window.FindName('CompactClaudePct')
$detailTitle      = $window.FindName('DetailTitle')
$detailSub        = $window.FindName('DetailSub')
$detailSourceBdgB = $window.FindName('DetailSourceBadgeBorder')
$detailPlatBox    = $window.FindName('DetailPlatformIconBox')
$detailPlatPath   = $window.FindName('DetailPlatformPath')
$detailSourceBdg  = $window.FindName('DetailSourceBadge')
$detailAiGrid     = $window.FindName('DetailAiGrid')
$detailGemCol     = $window.FindName('DetailGeminiCol')
$detailGemCard    = $window.FindName('DetailGeminiCard')
$detailGemTitle   = $window.FindName('DetailGeminiTitle')
$detailGemPct     = $window.FindName('DetailGeminiPct')
$detailGemTrack   = $window.FindName('DetailGeminiTrack')
$detailGemBar     = $window.FindName('DetailGeminiBar')
$detailGemMeta    = $window.FindName('DetailGeminiMeta')
$detailCldSpacer  = $window.FindName('DetailClaudeSpacerCol')
$detailCldCol     = $window.FindName('DetailClaudeCol')
$detailCldCard    = $window.FindName('DetailClaudeCard')
$detailCldTitle   = $window.FindName('DetailClaudeTitle')
$detailCldPct     = $window.FindName('DetailClaudePct')
$detailCldTrack   = $window.FindName('DetailClaudeTrack')
$detailCldBar     = $window.FindName('DetailClaudeBar')
$detailCldMeta    = $window.FindName('DetailClaudeMeta')
$detailSysCard    = $window.FindName('DetailSystemCard')
$detailSysTemps   = $window.FindName('DetailSystemTemps')
$detailCpuTrack   = $window.FindName('DetailCpuTrack')
$detailCpuBar     = $window.FindName('DetailCpuBar')
$detailCpuVal     = $window.FindName('DetailCpuVal')
$detailRamTrack   = $window.FindName('DetailRamTrack')
$detailRamBar     = $window.FindName('DetailRamBar')
$detailRamVal     = $window.FindName('DetailRamVal')
$detailGpuTrack   = $window.FindName('DetailGpuTrack')
$detailGpuBar     = $window.FindName('DetailGpuBar')
$detailGpuVal     = $window.FindName('DetailGpuVal')
$compactBtPill    = $window.FindName('CompactBtPill')
$compactBtIcon    = $window.FindName('CompactBtIcon')
$compactBtPct     = $window.FindName('CompactBtPct')
$detailBtCard     = $window.FindName('DetailBtCard')
$detailBtCount    = $window.FindName('DetailBtCount')
$detailBtList     = $window.FindName('DetailBtList')

$script:BrushConverter = New-Object System.Windows.Media.BrushConverter
$script:BtNormalFg     = $script:BrushConverter.ConvertFromString('#D4D4D8')
$script:BtNormalBd     = $script:BrushConverter.ConvertFromString('#18FFFFFF')
$script:BtAmberFg      = $script:BrushConverter.ConvertFromString('#F59E0B')
$script:BtAmberBd      = $script:BrushConverter.ConvertFromString('#4DF59E0B')
$script:BtRedFg        = $script:BrushConverter.ConvertFromString('#EF4444')
$script:BtRedBd        = $script:BrushConverter.ConvertFromString('#4DEF4444')
$script:BtTrackBg      = $script:BrushConverter.ConvertFromString('#27272A')
$script:BtNameFg       = $script:BrushConverter.ConvertFromString('#D4D4D8')
$script:BtFontMain     = New-Object System.Windows.Media.FontFamily('Segoe UI Variable Small, Segoe UI')
$script:CurrentExpandedHeight = 136.0
$script:IsMediaVisible = $null
$script:LastAgProcState = $null
$script:LastCldProcState = $null
$script:LoopMode = 0 # 0=Apagado, 1=1 vez, 2=2 veces, 3=Infinito
$script:LastLoopSeekUtc = [DateTime]::MinValue
$script:LoopOffFg    = $script:BrushConverter.ConvertFromString('#71717A')
$script:LoopActiveFg = $script:BrushConverter.ConvertFromString('#4B89FF')
$script:LoopActiveBg = $script:BrushConverter.ConvertFromString('#24008599')
$script:SymLoopAll   = [char]::ConvertFromUtf32(0x1F501)
$script:SymLoopOne   = [char]::ConvertFromUtf32(0x1F502)
$script:SymInfinity  = [string][char]0x221E

function Update-LoopButtonUI {
    switch ($script:LoopMode) {
        1 {
            $btnLoop.Content    = "$($script:SymLoopOne) 1"
            $btnLoop.Foreground = $script:LoopActiveFg
            $btnLoop.Background = $script:LoopActiveBg
            $btnLoop.ToolTip    = 'Bucle: Repetir 1 vez'
        }
        2 {
            $btnLoop.Content    = "$($script:SymLoopOne) 2"
            $btnLoop.Foreground = $script:LoopActiveFg
            $btnLoop.Background = $script:LoopActiveBg
            $btnLoop.ToolTip    = 'Bucle: Repetir 2 veces'
        }
        3 {
            $btnLoop.Content    = "$($script:SymLoopAll) $($script:SymInfinity)"
            $btnLoop.Foreground = $script:LoopActiveFg
            $btnLoop.Background = $script:LoopActiveBg
            $btnLoop.ToolTip    = 'Bucle: Infinito'
        }
        default {
            $btnLoop.Content    = $script:SymLoopAll
            $btnLoop.Foreground = $script:LoopOffFg
            $btnLoop.Background = $script:BrushTransparent
            $btnLoop.ToolTip    = 'Bucle: Apagado'
        }
    }
}

function Update-ExpandedHeight {
    $mediaVisible = ($detailMediaSec.Visibility -eq [System.Windows.Visibility]::Visible)
    $seekVisible  = ($mediaVisible -and $detailSeekRow.Visibility -eq [System.Windows.Visibility]::Visible)
    $aiVisible    = ($detailAiGrid.Visibility -eq [System.Windows.Visibility]::Visible)
    $btCount      = @($script:BtDevices).Count
    $h = 136.0
    if ($mediaVisible) { $h += 40.0 }
    if ($seekVisible)  { $h += 18.0 }
    if ($aiVisible)    { $h += 66.0 }
    if ($btCount -gt 0) { $h += (36.0 + ($btCount * 19.0)) }
    $script:CurrentExpandedHeight = $h

    if ($script:IsExpanded) {
        $pillBorder.BeginAnimation([System.Windows.FrameworkElement]::HeightProperty, $null)
        $pillBorder.Height = $h
    }
}

function Format-MediaTime {
    param([int64]$Ticks)
    if ($Ticks -lt 0) { $Ticks = 0 }
    $ts = [TimeSpan]::FromTicks($Ticks)
    if ($ts.TotalHours -ge 1) {
        return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds)
    }
    return ('{0}:{1:00}' -f [int][Math]::Floor($ts.TotalMinutes), $ts.Seconds)
}

$script:TimelineHasData    = $false
$script:TimelineStartTicks = [int64]0
$script:TimelineEndTicks   = [int64]0
$script:TimelinePosTicks   = [int64]0

function Update-MediaSeekUI {
    param($Snap)
    $hadSeek = ($detailSeekRow.Visibility -eq [System.Windows.Visibility]::Visible)
    if ($null -eq $Snap -or -not $Snap.HasSession -or -not $Snap.HasTimeline -or $Snap.EndTicks -le $Snap.StartTicks) {
        $script:TimelineHasData = $false
        $detailSeekRow.Visibility = [System.Windows.Visibility]::Collapsed
        $detailSeekBar.Width = 0
        if ($hadSeek) { Update-ExpandedHeight }
        return
    }

    $script:TimelineHasData    = $true
    $script:TimelineStartTicks = [int64]$Snap.StartTicks
    $script:TimelineEndTicks   = [int64]$Snap.EndTicks
    $script:TimelinePosTicks   = [int64]$Snap.PosTicks

    $durTicks = [double]($script:TimelineEndTicks - $script:TimelineStartTicks)
    $relTicks = [double]($script:TimelinePosTicks - $script:TimelineStartTicks)
    $ratio    = [Math]::Max(0.0, [Math]::Min(1.0, ($relTicks / $durTicks)))

    $detailSeekRow.Visibility = [System.Windows.Visibility]::Visible
    $detailPosText.Text = Format-MediaTime -Ticks ([int64]$relTicks)
    $detailDurText.Text = Format-MediaTime -Ticks ([int64]$durTicks)

    $trackW = if ($detailSeekTrack.ActualWidth -gt 20) { $detailSeekTrack.ActualWidth } else { 250.0 }
    $detailSeekBar.Width = [Math]::Round($trackW * $ratio)

    if (-not $hadSeek) { Update-ExpandedHeight }
}

function Set-MediaSectionVisible {
    param(
        [bool]$Visible,
        [bool]$Immediate = $false
    )
    if ($script:IsMediaVisible -eq $Visible) { return }
    $script:IsMediaVisible = $Visible

    $compactMediaSc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $null)
    $compactMediaSec.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)

    if ($Visible) {
        $detailMediaSec.Visibility = [System.Windows.Visibility]::Visible
        $compactMediaSec.Visibility = [System.Windows.Visibility]::Visible
        if ($Immediate) {
            $compactMediaSc.ScaleX = 1.0
            $compactMediaSec.Opacity = 1.0
        } else {
            $ease = New-Object System.Windows.Media.Animation.CubicEase
            $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
            $scAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(220)))
            $scAnim.EasingFunction = $ease
            $opAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180)))
            $opAnim.EasingFunction = $ease
            $compactMediaSc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $scAnim)
            $compactMediaSec.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $opAnim)
        }
    } else {
        $detailMediaSec.Visibility = [System.Windows.Visibility]::Collapsed
        if ($Immediate) {
            $compactMediaSc.ScaleX = 0.0
            $compactMediaSec.Opacity = 0.0
            $compactMediaSec.Visibility = [System.Windows.Visibility]::Collapsed
        } else {
            $ease = New-Object System.Windows.Media.Animation.CubicEase
            $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseIn
            $scAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180)))
            $scAnim.EasingFunction = $ease
            $scAnim.Add_Completed({
                if (-not $script:IsMediaVisible) {
                    $compactMediaSec.Visibility = [System.Windows.Visibility]::Collapsed
                }
            })
            $opAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(140)))
            $opAnim.EasingFunction = $ease
            $compactMediaSc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $scAnim)
            $compactMediaSec.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $opAnim)
        }
    }
    Update-ExpandedHeight
}

# Pinceles dinamicos de energia restante para barras IA (>30% cian/verde, 15-30% ambar, <15% rojo)
$script:AiEnergyHighBrush = New-Object System.Windows.Media.LinearGradientBrush
$script:AiEnergyHighBrush.StartPoint = New-Object System.Windows.Point(0, 0.5)
$script:AiEnergyHighBrush.EndPoint   = New-Object System.Windows.Point(1, 0.5)
$script:AiEnergyHighBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromRgb(0x38, 0xBD, 0xF8), 0.0)))
$script:AiEnergyHighBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromRgb(0x34, 0xD3, 0x99), 1.0)))
$script:AiEnergyHighBrush.Freeze()

function Get-AiEnergyBrush {
    param([int]$RemainingPct)
    if ($RemainingPct -lt 15) { return $script:BtRedFg }
    if ($RemainingPct -le 30) { return $script:BtAmberFg }
    return $script:AiEnergyHighBrush
}
$script:BadgeNeutralBg = $script:BrushConverter.ConvertFromString('#CC121215')
$script:BadgeNeutralBd = $script:BrushConverter.ConvertFromString('#1FFFFFFF')
$script:BadgeNeutralFg = $script:BrushConverter.ConvertFromString('#9CA3AF')
$script:BadgeSpotifyBg = $script:BrushConverter.ConvertFromString('#1A1DB954')
$script:BadgeSpotifyBd = $script:BrushConverter.ConvertFromString('#1DB954')
$script:BadgeSpotifyFg = $script:BrushConverter.ConvertFromString('#1DB954')
$script:BadgeDisneyBg  = $script:BrushConverter.ConvertFromString('#1A1D6CE0')
$script:BadgeDisneyBd  = $script:BrushConverter.ConvertFromString('#1D6CE0')
$script:BadgeDisneyFg  = $script:BrushConverter.ConvertFromString('#1D6CE0')
$script:BadgeNetflixBg = $script:BrushConverter.ConvertFromString('#1AE50914')
$script:BadgeNetflixBd = $script:BrushConverter.ConvertFromString('#E50914')
$script:BadgeNetflixFg = $script:BrushConverter.ConvertFromString('#E50914')
$script:BadgeTwitchBg  = $script:BrushConverter.ConvertFromString('#1A9146FF')
$script:BadgeTwitchBd  = $script:BrushConverter.ConvertFromString('#9146FF')
$script:BadgeTwitchFg  = $script:BrushConverter.ConvertFromString('#9146FF')
$script:BadgeKickBg    = $script:BrushConverter.ConvertFromString('#1A53FC18')
$script:BadgeKickBd    = $script:BrushConverter.ConvertFromString('#53FC18')
$script:BadgeKickFg    = $script:BrushConverter.ConvertFromString('#53FC18')
$script:BadgeYtBg      = $script:BrushConverter.ConvertFromString('#24EF4444')
$script:BadgeYtBd      = $script:BrushConverter.ConvertFromString('#55EF4444')
$script:BadgeYtFg      = $script:BrushConverter.ConvertFromString('#EF4444')
$script:BrushTransparent = [System.Windows.Media.Brushes]::Transparent

# Geometrias vectoriales (24x24) para plataformas multimedia
$script:GeoSpotify = [System.Windows.Media.Geometry]::Parse('M 4.5,9.0 C 9.5,7.2 15.2,7.6 19.8,10.0 M 5.8,13.4 C 9.9,12.1 14.5,12.4 18.2,14.4 M 7.2,17.5 C 10.4,16.6 13.8,16.9 16.7,18.3')
$script:GeoYoutube = [System.Windows.Media.Geometry]::Parse('M 7,5 L 20,12 L 7,19 Z')
$script:GeoDisney  = [System.Windows.Media.Geometry]::Parse('M 2.5,15.5 C 7.2,6.2 16.8,5.2 21.8,11.6 C 17.0,8.2 8.8,9.2 4.3,16.6 Z M 12.2,12.8 L 13.2,15.6 L 16.0,16.6 L 13.2,17.6 L 12.2,20.4 L 11.2,17.6 L 8.4,16.6 L 11.2,15.6 Z')
$script:GeoNetflix = [System.Windows.Media.Geometry]::Parse('M 6,3 L 10.2,3 L 14,13.5 L 14,3 L 18,3 L 18,21 L 13.8,21 L 10,10.5 L 10,21 L 6,21 Z')
$script:GeoTwitch  = [System.Windows.Media.Geometry]::Parse('F0 M 5,3 L 21,3 L 21,15 L 16.5,19.5 L 12.5,19.5 L 9.5,22 L 9.5,19.5 L 5,19.5 Z M 8,6 L 8,16.5 L 11.5,16.5 L 11.5,18.5 L 13.5,16.5 L 18,16.5 L 18,6 Z M 11.2,8.5 L 13,8.5 L 13,13.2 L 11.2,13.2 Z M 15.2,8.5 L 17,8.5 L 17,13.2 L 15.2,13.2 Z')
$script:GeoKick    = [System.Windows.Media.Geometry]::Parse('M 4.5,3 L 10.5,3 L 10.5,8.5 L 14.5,3 L 20,3 L 20,7.5 L 16,12 L 20,16.5 L 20,21 L 14.5,21 L 10.5,15.5 L 10.5,21 L 4.5,21 Z')

function Set-PlatformVectorIcon {
    param([string]$Source)
    switch ($Source) {
        'Spotify' {
            $compactPlatPath.Data = $script:GeoSpotify
            $compactPlatPath.Fill = $script:BrushTransparent
            $compactPlatPath.Stroke = $script:BadgeSpotifyFg
            $compactPlatPath.StrokeThickness = 2.6
            $compactPlatBadge.BorderBrush = $script:BadgeSpotifyBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoSpotify
            $detailPlatPath.Fill = $script:BrushTransparent
            $detailPlatPath.Stroke = $script:BadgeSpotifyFg
            $detailPlatPath.StrokeThickness = 2.5
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        { $_ -eq 'YT Music' -or $_ -eq 'YouTube' } {
            $compactPlatPath.Data = $script:GeoYoutube
            $compactPlatPath.Fill = $script:BadgeYtFg
            $compactPlatPath.Stroke = $script:BrushTransparent
            $compactPlatPath.StrokeThickness = 0
            $compactPlatBadge.BorderBrush = $script:BadgeYtBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoYoutube
            $detailPlatPath.Fill = $script:BadgeYtFg
            $detailPlatPath.Stroke = $script:BrushTransparent
            $detailPlatPath.StrokeThickness = 0
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        'Disney+' {
            $compactPlatPath.Data = $script:GeoDisney
            $compactPlatPath.Fill = $script:BadgeDisneyFg
            $compactPlatPath.Stroke = $script:BrushTransparent
            $compactPlatPath.StrokeThickness = 0
            $compactPlatBadge.BorderBrush = $script:BadgeDisneyBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoDisney
            $detailPlatPath.Fill = $script:BadgeDisneyFg
            $detailPlatPath.Stroke = $script:BrushTransparent
            $detailPlatPath.StrokeThickness = 0
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        'Netflix' {
            $compactPlatPath.Data = $script:GeoNetflix
            $compactPlatPath.Fill = $script:BadgeNetflixFg
            $compactPlatPath.Stroke = $script:BrushTransparent
            $compactPlatPath.StrokeThickness = 0
            $compactPlatBadge.BorderBrush = $script:BadgeNetflixBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoNetflix
            $detailPlatPath.Fill = $script:BadgeNetflixFg
            $detailPlatPath.Stroke = $script:BrushTransparent
            $detailPlatPath.StrokeThickness = 0
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        'Twitch' {
            $compactPlatPath.Data = $script:GeoTwitch
            $compactPlatPath.Fill = $script:BadgeTwitchFg
            $compactPlatPath.Stroke = $script:BrushTransparent
            $compactPlatPath.StrokeThickness = 0
            $compactPlatBadge.BorderBrush = $script:BadgeTwitchBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoTwitch
            $detailPlatPath.Fill = $script:BadgeTwitchFg
            $detailPlatPath.Stroke = $script:BrushTransparent
            $detailPlatPath.StrokeThickness = 0
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        'Kick' {
            $compactPlatPath.Data = $script:GeoKick
            $compactPlatPath.Fill = $script:BadgeKickFg
            $compactPlatPath.Stroke = $script:BrushTransparent
            $compactPlatPath.StrokeThickness = 0
            $compactPlatBadge.BorderBrush = $script:BadgeKickBd
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Visible

            $detailPlatPath.Data = $script:GeoKick
            $detailPlatPath.Fill = $script:BadgeKickFg
            $detailPlatPath.Stroke = $script:BrushTransparent
            $detailPlatPath.StrokeThickness = 0
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Visible
        }
        default {
            $compactPlatBadge.Visibility = [System.Windows.Visibility]::Collapsed
            $detailPlatBox.Visibility = [System.Windows.Visibility]::Collapsed
        }
    }
}

# --- Cristal negro adaptativo (Adaptive Tint) segun la franja superior central del wallpaper ---
$script:LastWallpaperSig = ''

function Get-CurrentWallpaperPath {
    try {
        $reg = Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -ErrorAction SilentlyContinue
        if ($reg) {
            if ($reg.WallPaper -and (Test-Path $reg.WallPaper)) {
                return [string]$reg.WallPaper
            }
            if ($reg.TranscodedImageCache -and $reg.TranscodedImageCache.Length -gt 26) {
                [byte[]]$bytes = $reg.TranscodedImageCache
                $pathBytes = $bytes[24..($bytes.Length - 1)]
                $decoded = [System.Text.Encoding]::Unicode.GetString($pathBytes)
                $nullIdx = $decoded.IndexOf([char]0)
                if ($nullIdx -gt 0) { $decoded = $decoded.Substring(0, $nullIdx) }
                if (-not [string]::IsNullOrWhiteSpace($decoded) -and (Test-Path $decoded)) {
                    return $decoded
                }
            }
        }
    } catch {}
    $fallback = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper'
    if (Test-Path $fallback) { return $fallback }
    return ''
}

function Update-AdaptiveGlassTint {
    $wpPath = Get-CurrentWallpaperPath
    if ([string]::IsNullOrWhiteSpace($wpPath)) { return }
    try {
        $fi = Get-Item -LiteralPath $wpPath -ErrorAction Stop
        $sig = "$($fi.FullName)|$($fi.LastWriteTimeUtc.Ticks)|$($fi.Length)"
        if ($sig -eq $script:LastWallpaperSig) { return }
        $script:LastWallpaperSig = $sig

        $rawBytes = [System.IO.File]::ReadAllBytes($wpPath)
        $ms = New-Object System.IO.MemoryStream(,$rawBytes)
        $img = $null
        $bmp = $null
        try {
            $img = [System.Drawing.Image]::FromStream($ms, $false, $false)
            # Reducir a miniatura ligera para muestreo instantaneo (~1ms)
            $bmp = New-Object System.Drawing.Bitmap(160, 90)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Bilinear
            $g.DrawImage($img, 0, 0, 160, 90)
            $g.Dispose()

            # Franja superior central: X = 30%..70% (48..112), Y = 0%..13% (0..12)
            $sumR = 0.0; $sumG = 0.0; $sumB = 0.0; $weightSum = 0.0
            for ($y = 0; $y -le 12; $y += 2) {
                for ($x = 48; $x -le 112; $x += 3) {
                    $c = $bmp.GetPixel($x, $y)
                    $maxC = [Math]::Max($c.R, [Math]::Max($c.G, $c.B))
                    $minC = [Math]::Min($c.R, [Math]::Min($c.G, $c.B))
                    # Ponderar levemente pixeles con saturacion para capturar el tinte dominante real
                    $w = 1.0 + (($maxC - $minC) / 255.0)
                    $sumR += $c.R * $w
                    $sumG += $c.G * $w
                    $sumB += $c.B * $w
                    $weightSum += $w
                }
            }
            if ($weightSum -le 0) { return }

            $wpR = $sumR / $weightSum
            $wpG = $sumG / $weightSum
            $wpB = $sumB / $weightSum

            # Mezcla suave (~12%) sobre negro carbon #DD08080A
            $tintRatio = 0.12
            $bgR = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(8.0 * (1.0 - $tintRatio) + $wpR * $tintRatio)))
            $bgG = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(8.0 * (1.0 - $tintRatio) + $wpG * $tintRatio)))
            $bgB = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(10.0 * (1.0 - $tintRatio) + $wpB * $tintRatio)))

            $bgBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(0xDD, $bgR, $bgG, $bgB))
            $bgBrush.Freeze()
            $pillBorder.Background = $bgBrush

            # Borde superior de 1px con reflejo adaptativo muy sutil (~25% tinte sobre brillo neutro)
            $bdR = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(255.0 * 0.72 + $wpR * 0.28)))
            $bdG = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(255.0 * 0.72 + $wpG * 0.28)))
            $bdB = [byte][Math]::Max(0, [Math]::Min(255, [Math]::Round(255.0 * 0.72 + $wpB * 0.28)))

            $borderGrad = New-Object System.Windows.Media.LinearGradientBrush
            $borderGrad.StartPoint = New-Object System.Windows.Point(0.5, 0.0)
            $borderGrad.EndPoint   = New-Object System.Windows.Point(0.5, 1.0)
            $borderGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb(0x2E, $bdR, $bdG, $bdB), 0.0)))
            $borderGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb(0x0F, 0xFF, 0xFF, 0xFF), 1.0)))
            $borderGrad.Freeze()
            $pillBorder.BorderBrush = $borderGrad

            Write-Trace "Tint:WP=($([int]$wpR),$([int]$wpG),$([int]$wpB)) BG=($bgR,$bgG,$bgB)"
        } finally {
            if ($bmp) { $bmp.Dispose() }
            if ($img) { $img.Dispose() }
            $ms.Dispose()
        }
    } catch {}
}

# Helpers de escala DPI y centrado dinamico (compatible con SizeToContent="Width")
function Get-DpiScale {
    $scaleX = 1.0
    $scaleY = 1.0
    try {
        $src = [System.Windows.PresentationSource]::FromVisual($window)
        if ($src -and $src.CompositionTarget) {
            $scaleX = $src.CompositionTarget.TransformToDevice.M11
            $scaleY = $src.CompositionTarget.TransformToDevice.M22
        } else {
            $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
            $scaleX = $g.DpiX / 96.0
            $scaleY = $g.DpiY / 96.0
            $g.Dispose()
        }
    } catch {}
    if ($scaleX -le 0) { $scaleX = 1.0 }
    if ($scaleY -le 0) { $scaleY = 1.0 }
    return @($scaleX, $scaleY)
}

$script:UserDragged = $false
$script:OwnHwnd = [IntPtr]::Zero
$script:IsExpanded = $false
$script:IsAutoHidden = $false
$script:HoverRevealed = $false
$script:UserHidden = $false
$script:RestTopDip = 8.0
$script:HideTopDip = -24.0

function Set-IslandTopCenter {
    param([bool]$ForceTop = $true)
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $dpi = Get-DpiScale
    $scaleX = $dpi[0]; $scaleY = $dpi[1]

    $dipLeft  = $wa.Left  / $scaleX
    $dipTop   = $wa.Top   / $scaleY
    $dipWidth = $wa.Width / $scaleX

    $curW = $window.ActualWidth
    if ($curW -le 0 -or [double]::IsNaN($curW)) { $curW = 460.0 }

    $script:RestTopDip = [Math]::Round($dipTop + 8.0)
    $script:HideTopDip = [Math]::Round($dipTop - 24.0)

    if ($ForceTop -and -not $script:IsAutoHidden) {
        $window.BeginAnimation([System.Windows.Window]::TopProperty, $null)
        $window.Top = $script:RestTopDip
    }
    $window.Left = [Math]::Round($dipLeft + (($dipWidth - $curW) / 2.0))
}
Set-IslandTopCenter

$window.Add_SizeChanged({
    param($sender, $e)
    if ($e.WidthChanged -and -not $script:UserDragged) {
        Set-IslandTopCenter -ForceTop $false
    }
})

$window.Add_SourceInitialized({
    try {
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
        if ($hwnd -ne [IntPtr]::Zero) {
            $script:OwnHwnd = $hwnd
            [void][IslandWin32]::HideFromAltTab($hwnd)
            [void][IslandWin32]::DisableDwmWindowChrome($hwnd)
        }
    } catch {}
})

$ensureVisible = {
    Write-Trace '5:EnsureVisible'
    Set-IslandTopCenter
    try {
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
        $script:OwnHwnd = $hwnd
        Write-Trace "6:Hwnd=$hwnd Left=$($window.Left) Top=$($window.Top) W=$($window.ActualWidth)"
        if ($hwnd -ne [IntPtr]::Zero) {
            [void][IslandWin32]::HideFromAltTab($hwnd)
            [void][IslandWin32]::DisableDwmWindowChrome($hwnd)
            [void][IslandWin32]::ShowWindow($hwnd, [IslandWin32]::SW_SHOWNA)
        }
    } catch {
        Write-Trace "6:Err=$($_.Exception.Message)"
    }
}
$window.Add_Loaded($ensureVisible)
$window.Add_ContentRendered({
    [void]$window.Dispatcher.BeginInvoke([Action]$ensureVisible, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
})

# Arrastrable si el usuario quiere moverla (sin bloquear los botones ni la barra de seek)
$pillBorder.Add_MouseLeftButtonDown({
    param($sender, $e)
    if ($e.OriginalSource -is [System.Windows.Controls.Button]) { return }
    if ($e.Handled) { return }
    try {
        $script:UserDragged = $true
        $window.DragMove()
    } catch {}
})

# Seek interactivo al hacer clic en la barra de progreso multimedia
$detailSeekTrack.Add_MouseLeftButtonDown({
    param($sender, $e)
    $e.Handled = $true
    if (-not $script:TimelineHasData) { return }
    $trackW = $detailSeekTrack.ActualWidth
    if ($trackW -le 0) { return }
    $durTicks = $script:TimelineEndTicks - $script:TimelineStartTicks
    if ($durTicks -le 0) { return }

    $clickX = $e.GetPosition($detailSeekTrack).X
    $ratio  = [Math]::Max(0.0, [Math]::Min(1.0, ($clickX / $trackW)))
    $relTicks = [int64][Math]::Round($durTicks * $ratio)
    $targetTicks = $script:TimelineStartTicks + $relTicks

    $detailSeekBar.Width = [Math]::Round($trackW * $ratio)
    $detailPosText.Text  = Format-MediaTime -Ticks $relTicks
    $script:TimelinePosTicks = $targetTicks
    Invoke-MediaSeek -PositionTicks $targetTicks
})

# Control contextual de volumen maestro con la rueda del mouse (~1.5s HUD temporal)
$volHideTimer = New-Object System.Windows.Threading.DispatcherTimer
$volHideTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
$volHideTimer.Add_Tick({
    $volHideTimer.Stop()
    $compactVolOver.Visibility = [System.Windows.Visibility]::Collapsed
})

$window.Add_PreviewMouseWheel({
    param($sender, $e)
    if ($script:IsAutoHidden) { return }
    $e.Handled = $true
    $step = if ($e.Delta -gt 0) { 2 } else { -2 }
    $newVol = [CoreAudioVolume]::StepVolume($step)
    if ($newVol -ge 0) {
        $compactVolPct.Text  = "$newVol%"
        $compactVolBar.Width = [Math]::Round(96.0 * ($newVol / 100.0))
    } else {
        $compactVolPct.Text  = if ($step -gt 0) { '+' } else { '-' }
        $compactVolBar.Width = 48
    }
    $compactVolOver.Visibility = [System.Windows.Visibility]::Visible
    $volHideTimer.Stop()
    $volHideTimer.Start()
})

# Animacion suave Expand / Collapse en Hover
$collapseTimer = New-Object System.Windows.Threading.DispatcherTimer
$collapseTimer.Interval = [TimeSpan]::FromMilliseconds(320)

$expandIsland = {
    $collapseTimer.Stop()
    if ($script:IsAutoHidden -or $script:IsExpanded) { return }
    $script:IsExpanded = $true
    $targetH = $script:CurrentExpandedHeight
    $detailPanel.Visibility = [System.Windows.Visibility]::Visible
    [void]$window.Dispatcher.BeginInvoke([Action]{ & $updateAiUI; & $updateHwUI; & $updateBtUI }, [System.Windows.Threading.DispatcherPriority]::Loaded)

    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation($targetH, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180)))
    $anim.EasingFunction = $ease
    $pillBorder.BeginAnimation([System.Windows.FrameworkElement]::HeightProperty, $anim)
}

$collapseIsland = {
    $collapseTimer.Stop()
    if (-not $script:IsExpanded) { return }
    $script:IsExpanded = $false

    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseInOut
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation($collapsedHeight, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(170)))
    $anim.EasingFunction = $ease
    $anim.Add_Completed({
        if (-not $script:IsExpanded) {
            $detailPanel.Visibility = [System.Windows.Visibility]::Collapsed
        }
    })
    $pillBorder.BeginAnimation([System.Windows.FrameworkElement]::HeightProperty, $anim)
}

$collapseTimer.Add_Tick($collapseIsland)
$pillBorder.Add_MouseEnter($expandIsland)
$pillBorder.Add_MouseLeave({ $collapseTimer.Start() })

# --- Smart Auto-Hide ultra-agil (80ms, 120ms hide CubicEase EaseIn / 160ms show BackEase 0.2) ---
function Set-IslandAutoHidden {
    param([bool]$Hide)
    if ($script:IsAutoHidden -eq $Hide) { return }
    $script:IsAutoHidden = $Hide

    if ($Hide) {
        if ($script:IsExpanded) { & $collapseIsland }
        $window.IsHitTestVisible = $false
        if ($script:OwnHwnd -ne [IntPtr]::Zero) {
            [IslandWin32]::SetClickThrough($script:OwnHwnd, $true)
        }

        $easeIn = New-Object System.Windows.Media.Animation.CubicEase
        $easeIn.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseIn
        $durHide = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(120))

        $topAnim = New-Object System.Windows.Media.Animation.DoubleAnimation($script:HideTopDip, $durHide)
        $topAnim.EasingFunction = $easeIn
        $window.BeginAnimation([System.Windows.Window]::TopProperty, $topAnim)

        $opAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, $durHide)
        $opAnim.EasingFunction = $easeIn
        $window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $opAnim)

        $scAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(0.86, $durHide)
        $scAnim.EasingFunction = $easeIn
        $pillScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $scAnim)
        $pillScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $scAnim)
    } else {
        if ($script:OwnHwnd -ne [IntPtr]::Zero) {
            [IslandWin32]::SetClickThrough($script:OwnHwnd, $false)
        }
        $window.IsHitTestVisible = $true

        $backOut = New-Object System.Windows.Media.Animation.BackEase
        $backOut.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $backOut.Amplitude = 0.2
        $durShow = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(160))

        $topAnim = New-Object System.Windows.Media.Animation.DoubleAnimation($script:HideTopDip, $script:RestTopDip, $durShow)
        $topAnim.EasingFunction = $backOut
        $window.BeginAnimation([System.Windows.Window]::TopProperty, $topAnim)

        $scAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(0.86, 1.0, $durShow)
        $scAnim.EasingFunction = $backOut
        $pillScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $scAnim)
        $pillScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $scAnim)

        $opEase = New-Object System.Windows.Media.Animation.CubicEase
        $opEase.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $opAnim = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, $durShow)
        $opAnim.EasingFunction = $opEase
        $window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $opAnim)
    }
}

function Ensure-IslandTopMostVisible {
    if ($window.Visibility -ne [System.Windows.Visibility]::Visible) {
        $window.Visibility = [System.Windows.Visibility]::Visible
    }
    $wasHidden = $script:IsAutoHidden
    Set-IslandAutoHidden -Hide $false
    $window.Topmost = $true
    if (-not $wasHidden -and $window.Opacity -lt 0.99) {
        $window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $window.Opacity = 1.0
    }
    [void][IslandWin32]::AssertTopMost($script:OwnHwnd)
}

$autoHideTimer = New-Object System.Windows.Threading.DispatcherTimer
$autoHideTimer.Interval = [TimeSpan]::FromMilliseconds(80)
$autoHideTimer.Add_Tick({
    # Condicion A: ocultado manual por el usuario desde el menu
    if ($script:UserHidden) { return }
    if ($script:OwnHwnd -eq [IntPtr]::Zero) {
        try { $script:OwnHwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle } catch {}
    }
    if ($script:OwnHwnd -eq [IntPtr]::Zero) { return }

    try {
        $dpi = Get-DpiScale
        $scaleX = $dpi[0]; $scaleY = $dpi[1]

        $wDip = if ($window.ActualWidth -gt 0) { $window.ActualWidth } else { 460.0 * $script:UiScale }
        $pillLeftDip  = $window.Left
        $pillTopDip   = $script:RestTopDip
        $pillRightDip = $window.Left + $wDip
        $pillBotDip   = $pillTopDip + ($collapsedHeight * $script:UiScale)

        $iLeft  = [int][Math]::Floor(($pillLeftDip * $scaleX) - 6)
        $iTop   = [int][Math]::Floor(($pillTopDip * $scaleY) - 6)
        $iRight = [int][Math]::Ceiling(($pillRightDip * $scaleX) + 6)
        $iBot   = [int][Math]::Ceiling(($pillBotDip * $scaleY) + 6)

        $centerPt = New-Object System.Drawing.Point([int](($iLeft + $iRight) / 2), [int][Math]::Max(0, $iTop + 10))
        $mon = [System.Windows.Forms.Screen]::FromPoint($centerPt).Bounds

        # Condicion B: pantalla completa real (100% del monitor, bloquea hover)
        $isFullscreen = [IslandWin32]::IsForegroundFullscreen(
            $script:OwnHwnd,
            $mon.Left, $mon.Top, $mon.Right, $mon.Bottom
        )
        if ($isFullscreen) {
            $script:HoverRevealed = $false
            Set-IslandAutoHidden -Hide $true
            return
        }

        # Si AlwaysVisible esta activado: nunca se oculta (excepto Condicion A y B)
        if ($script:AlwaysVisible) {
            $script:HoverRevealed = $false
            Ensure-IslandTopMostVisible
            return
        }

        # Condicion C: ocultado inteligente solo si la ventana activa invade Y < 44px en el ancho centrado
        $shouldHide = [IslandWin32]::ShouldAutoHide(
            $script:OwnHwnd,
            $mon.Left, $mon.Top, $mon.Right, $mon.Bottom,
            $iLeft, $iTop, $iRight, $iBot
        )

        if ($shouldHide) {
            $pt = [IslandWin32]::GetCursorPosition()
            $cx = $pt[0]; $cy = $pt[1]
            $stripLeft  = $iLeft - 12
            $stripRight = $iRight + 12
            $inTopStrip = ($cx -ge $stripLeft -and $cx -le $stripRight -and $cy -ge $mon.Top -and $cy -le ($mon.Top + 12))

            if ($script:IsAutoHidden) {
                if ($inTopStrip) {
                    $script:HoverRevealed = $true
                    Ensure-IslandTopMostVisible
                }
            } elseif ($script:HoverRevealed) {
                $curHeightDip = if ($script:IsExpanded) { $script:CurrentExpandedHeight } else { $collapsedHeight }
                $curBotPx = [int][Math]::Ceiling((($script:RestTopDip + ($curHeightDip * $script:UiScale)) * $scaleY) + 12)
                $inIslandArea = ($cx -ge $stripLeft -and $cx -le $stripRight -and $cy -ge $mon.Top -and $cy -le $curBotPx)
                if (-not $inIslandArea -and -not $pillBorder.IsMouseOver) {
                    $script:HoverRevealed = $false
                    Set-IslandAutoHidden -Hide $true
                } else {
                    Ensure-IslandTopMostVisible
                }
            } else {
                Set-IslandAutoHidden -Hide $true
            }
        } else {
            $script:HoverRevealed = $false
            Ensure-IslandTopMostVisible
        }
    } catch {}
})

# --- Bandeja del Sistema (NotifyIcon) ---
$iconPlaying = New-TrayIcon -IsPlaying $true
$iconPaused  = New-TrayIcon -IsPlaying $false

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.BackColor = [System.Drawing.Color]::FromArgb(24, 26, 32)
$menu.ForeColor = [System.Drawing.Color]::White
$menu.ShowImageMargin = $false

$miTrack        = New-Object System.Windows.Forms.ToolStripMenuItem('Sin reproduccion')
$miTrack.Enabled = $false
$miAiSummary    = New-Object System.Windows.Forms.ToolStripMenuItem('IA: Gemini -- | Claude --')
$miAiSummary.Enabled = $false
$miSep1         = New-Object System.Windows.Forms.ToolStripSeparator
$miPlayPause    = New-Object System.Windows.Forms.ToolStripMenuItem('Play / Pausa')
$miNext         = New-Object System.Windows.Forms.ToolStripMenuItem('Siguiente')
$miPrev         = New-Object System.Windows.Forms.ToolStripMenuItem('Anterior')
$miSep2         = New-Object System.Windows.Forms.ToolStripSeparator
$miToggleIsland = New-Object System.Windows.Forms.ToolStripMenuItem('Ocultar CreaIsland')
$miTopMost      = New-Object System.Windows.Forms.ToolStripMenuItem('Siempre visible (Fijo): Desactivado')
$miTopMost.Checked = $script:AlwaysVisible
$miSizeMenu     = New-Object System.Windows.Forms.ToolStripMenuItem('Tama' + [char]0x00F1 + 'o de la isla')
$miSizeCompact  = New-Object System.Windows.Forms.ToolStripMenuItem('Compacto (85%)')
$miSizeNormal   = New-Object System.Windows.Forms.ToolStripMenuItem('Normal (100%)')
$miSizeLarge    = New-Object System.Windows.Forms.ToolStripMenuItem('Grande (115%)')
$miSizeXL       = New-Object System.Windows.Forms.ToolStripMenuItem('Extra Grande (130%)')
$miSizeCompact.Tag = 0.85
$miSizeNormal.Tag  = 1.0
$miSizeLarge.Tag   = 1.15
$miSizeXL.Tag      = 1.30
$script:SizeMenuItems = @($miSizeCompact, $miSizeNormal, $miSizeLarge, $miSizeXL)
$miSizeMenu.DropDownItems.AddRange($script:SizeMenuItems)
$miSizeMenu.DropDown.BackColor = [System.Drawing.Color]::FromArgb(24, 26, 32)
$miSizeMenu.DropDown.ForeColor = [System.Drawing.Color]::White
$miCenter       = New-Object System.Windows.Forms.ToolStripMenuItem('Centrar arriba')
$miRefreshAi    = New-Object System.Windows.Forms.ToolStripMenuItem('Actualizar cuotas IA ahora')
$miSep3         = New-Object System.Windows.Forms.ToolStripSeparator
$miExit         = New-Object System.Windows.Forms.ToolStripMenuItem('Salir')

function Set-IslandScale {
    param(
        [double]$Scale,
        [bool]$Persist = $true
    )
    $script:UiScale = $Scale
    $rootScale.ScaleX = $Scale
    $rootScale.ScaleY = $Scale

    foreach ($item in $script:SizeMenuItems) {
        $item.Checked = ([Math]::Abs(([double]$item.Tag) - $Scale) -lt 0.01)
    }

    $script:UserDragged = $false
    $window.UpdateLayout()
    Set-IslandTopCenter -ForceTop (-not $script:IsAutoHidden)
    [void]$window.Dispatcher.BeginInvoke([Action]{ Set-IslandTopCenter -ForceTop (-not $script:IsAutoHidden) }, [System.Windows.Threading.DispatcherPriority]::Loaded)

    if ($Persist) {
        Save-IslandConfig -Scale $Scale
    }
}

foreach ($item in $script:SizeMenuItems) {
    $item.Add_Click({
        param($sender, $e)
        Set-IslandScale -Scale ([double]$sender.Tag) -Persist $true
    })
}

$menu.Items.AddRange(@(
    $miTrack, $miAiSummary, $miSep1,
    $miPlayPause, $miNext, $miPrev, $miSep2,
    $miToggleIsland, $miTopMost, $miSizeMenu, $miCenter, $miRefreshAi, $miSep3, $miExit
))

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $iconPaused
$tray.Text = "CreaIsland $([char]0x2014) Sin reproduccion"
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

# --- Actualizacion de UI ---
$script:LastMediaKey = ''
$script:LastTrackKey = ''
$script:LastPlaying  = $null
$script:HasArtForCurrentTrack = $false

$updateMediaUI = {
    $needThumb = -not $script:HasArtForCurrentTrack
    $snap = Get-MediaSnapshot -PreviousTrackKey $script:LastTrackKey -NeedThumb $needThumb

    Set-MediaSectionVisible -Visible ([bool]$snap.HasSession) -Immediate ($null -eq $script:IsMediaVisible)
    Update-MediaSeekUI -Snap $snap

    # Logica de repeticion automatica por posicion (1 vez, 2 veces y respaldo universal de infinito)
    if ($script:LoopMode -gt 0 -and $snap.HasSession -and $snap.IsPlaying -and $snap.HasTimeline -and $snap.TrackKey -eq $script:LastTrackKey) {
        $durTicks = $snap.EndTicks - $snap.StartTicks
        if ($durTicks -gt ([TimeSpan]::FromSeconds(4).Ticks)) {
            $remSec = [TimeSpan]::FromTicks($snap.EndTicks - $snap.PosTicks).TotalSeconds
            $sinceLast = ([DateTime]::UtcNow - $script:LastLoopSeekUtc).TotalSeconds
            if ($remSec -le 1.5 -and $sinceLast -ge 3.5) {
                $script:LastLoopSeekUtc = [DateTime]::UtcNow
                Invoke-MediaSeek -PositionTicks $snap.StartTicks
                if ($script:LoopMode -eq 2) {
                    $script:LoopMode = 1
                    Update-LoopButtonUI
                } elseif ($script:LoopMode -eq 1) {
                    $script:LoopMode = 0
                    Update-LoopButtonUI
                }
            }
        }
    }

    # Si aun no tenemos caratula para la pista actual y WinRT acaba de entregarla o el cache la tiene, aplicarla
    if ($snap.TrackKey -eq $script:LastTrackKey -and -not $script:HasArtForCurrentTrack) {
        if ($null -ne $snap.ThumbImage) {
            $artImage.Source = $snap.ThumbImage
            $artFallback.Visibility = [System.Windows.Visibility]::Collapsed
            $script:HasArtForCurrentTrack = $true
        } elseif ($snap.HasSession) {
            Start-AlbumArtFallback -TrackKey $snap.TrackKey -Title $snap.Title -Artist $snap.Artist
        }
    }

    $mediaKey = "$($snap.IsPlaying)|$($snap.TrackKey)|$($snap.Album)"
    if ($mediaKey -eq $script:LastMediaKey) { return }
    $script:LastMediaKey = $mediaKey

    if ($snap.TrackKey -ne $script:LastTrackKey) {
        $hadPreviousTrack = -not [string]::IsNullOrWhiteSpace($script:LastTrackKey)
        $script:LastTrackKey = $snap.TrackKey
        if ($hadPreviousTrack -and $script:LoopMode -ne 0) {
            $script:LoopMode = 0
            Set-NativeRepeatMode -Mode 'None'
            Update-LoopButtonUI
        }
        $script:HasArtForCurrentTrack = $false
        if ($null -ne $snap.ThumbImage) {
            $artImage.Source = $snap.ThumbImage
            $artFallback.Visibility = [System.Windows.Visibility]::Collapsed
            $script:HasArtForCurrentTrack = $true
        } else {
            $artImage.Source = $null
            $artFallback.Visibility = [System.Windows.Visibility]::Visible
            if ($snap.HasSession) {
                Start-AlbumArtFallback -TrackKey $snap.TrackKey -Title $snap.Title -Artist $snap.Artist
            }
        }
    }

    if ($script:LastPlaying -ne $snap.IsPlaying) {
        $script:LastPlaying = $snap.IsPlaying
        $tray.Icon = if ($snap.IsPlaying) { $iconPlaying } else { $iconPaused }
    }

    $btnPlay.Content = if ($snap.IsPlaying) { [string][char]0x23F8 } else { [string][char]0x25B6 }

    if ($snap.HasSession) {
        $compactTitle.Text  = $snap.Title
        $compactArtist.Text = $snap.Artist
        $detailTitle.Text   = $snap.Title
        $detailSub.Text     = if ($snap.Album) { "$($snap.Artist) $([char]0x2022) $($snap.Album)" } else { $snap.Artist }
        $detailSourceBdg.Text = "$($snap.Source.ToUpperInvariant()) $([char]0x2022) $(if ($snap.IsPlaying) { 'PLAY' } else { 'PAUSA' })"
        Set-PlatformVectorIcon -Source $snap.Source
        if ($snap.Source -eq 'Spotify' -and $snap.IsPlaying) {
            $detailSourceBdgB.Background  = $script:BadgeSpotifyBg
            $detailSourceBdgB.BorderBrush = $script:BadgeSpotifyBd
            $detailSourceBdg.Foreground   = $script:BadgeSpotifyFg
        } elseif ($snap.Source -eq 'Disney+') {
            $detailSourceBdgB.Background  = $script:BadgeDisneyBg
            $detailSourceBdgB.BorderBrush = $script:BadgeDisneyBd
            $detailSourceBdg.Foreground   = $script:BadgeDisneyFg
        } elseif ($snap.Source -eq 'Netflix') {
            $detailSourceBdgB.Background  = $script:BadgeNetflixBg
            $detailSourceBdgB.BorderBrush = $script:BadgeNetflixBd
            $detailSourceBdg.Foreground   = $script:BadgeNetflixFg
        } elseif ($snap.Source -eq 'Twitch') {
            $detailSourceBdgB.Background  = $script:BadgeTwitchBg
            $detailSourceBdgB.BorderBrush = $script:BadgeTwitchBd
            $detailSourceBdg.Foreground   = $script:BadgeTwitchFg
        } elseif ($snap.Source -eq 'Kick') {
            $detailSourceBdgB.Background  = $script:BadgeKickBg
            $detailSourceBdgB.BorderBrush = $script:BadgeKickBd
            $detailSourceBdg.Foreground   = $script:BadgeKickFg
        } elseif ($snap.Source -eq 'YT Music' -or $snap.Source -eq 'YouTube') {
            $detailSourceBdgB.Background  = $script:BadgeYtBg
            $detailSourceBdgB.BorderBrush = $script:BadgeYtBd
            $detailSourceBdg.Foreground   = $script:BadgeYtFg
        } else {
            $detailSourceBdgB.Background  = $script:BadgeNeutralBg
            $detailSourceBdgB.BorderBrush = $script:BadgeNeutralBd
            $detailSourceBdg.Foreground   = $script:BadgeNeutralFg
        }

        $miTrack.Text = Format-Truncate -Text "$($snap.Title) $([char]0x2014) $($snap.Artist)" -MaxLength 48
        $miPlayPause.Text = if ($snap.IsPlaying) { 'Pausar' } else { 'Reproducir' }
        $tray.Text = Format-Truncate -Text "CreaIsland: $($snap.Title) - $($snap.Artist)" -MaxLength 63
    } else {
        $compactTitle.Text  = 'Sin reproduccion'
        $compactArtist.Text = 'Spotify / YouTube Music'
        $detailTitle.Text   = 'Sin reproduccion activa'
        $detailSub.Text     = 'Abre Spotify o YouTube Music en Edge/Chrome'
        $detailSourceBdg.Text = 'EN ESPERA'
        Set-PlatformVectorIcon -Source ''
        $detailSourceBdgB.Background  = $script:BadgeNeutralBg
        $detailSourceBdgB.BorderBrush = $script:BadgeNeutralBd
        $detailSourceBdg.Foreground   = $script:BadgeNeutralFg

        $miTrack.Text = 'Sin reproduccion'
        $miPlayPause.Text = 'Play / Pausa'
        $tray.Text = "CreaIsland $([char]0x2014) Sin reproduccion"
    }
}

$updateAiUI = {
    $gem = $script:AiState.Gemini
    $cld = $script:AiState.Claude

    $showGemini = $false
    if ($gem -and (($gem.ContainsKey('Visible') -and $gem.Visible) -or $gem.Available)) {
        $showGemini = $true
    }
    $showClaude = $false
    if ($cld -and (($cld.ContainsKey('Visible') -and $cld.Visible) -or $cld.Available)) {
        $showClaude = $true
    }

    $compactGemGroup.Visibility = if ($showGemini) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $compactCldGroup.Visibility = if ($showClaude) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $compactAiSep.Visibility    = if ($showGemini -and $showClaude) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $compactAiPill.Visibility   = if ($showGemini -or $showClaude)  { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    if ($showGemini -or $showClaude) {
        $detailAiGrid.Visibility = [System.Windows.Visibility]::Visible
        $detailSysCard.Margin    = New-Object System.Windows.Thickness(0, 7, 0, 0)
    } else {
        $detailAiGrid.Visibility = [System.Windows.Visibility]::Collapsed
        $detailSysCard.Margin    = New-Object System.Windows.Thickness(0, 0, 0, 0)
    }

    if ($showGemini -and $showClaude) {
        $detailGemCard.Visibility  = [System.Windows.Visibility]::Visible
        $detailCldCard.Visibility  = [System.Windows.Visibility]::Visible
        $detailGemCol.Width        = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $detailCldSpacer.Width     = [System.Windows.GridLength]::new(8)
        $detailCldCol.Width        = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $detailCldCard.Width       = [double]::NaN
    } elseif ($showGemini) {
        $detailGemCard.Visibility  = [System.Windows.Visibility]::Visible
        $detailCldCard.Visibility  = [System.Windows.Visibility]::Collapsed
        $detailGemCol.Width        = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $detailCldSpacer.Width     = [System.Windows.GridLength]::new(0)
        $detailCldCol.Width        = [System.Windows.GridLength]::new(0)
    } elseif ($showClaude) {
        $detailGemCard.Visibility  = [System.Windows.Visibility]::Collapsed
        $detailCldCard.Visibility  = [System.Windows.Visibility]::Visible
        $detailGemCol.Width        = [System.Windows.GridLength]::new(0)
        $detailCldSpacer.Width     = [System.Windows.GridLength]::new(0)
        $detailCldCol.Width        = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $detailCldCard.Width       = [double]::NaN
    } else {
        $detailGemCard.Visibility  = [System.Windows.Visibility]::Collapsed
        $detailCldCard.Visibility  = [System.Windows.Visibility]::Collapsed
        $detailCldSpacer.Width     = [System.Windows.GridLength]::new(0)
    }

    $gemDetailMaxW = if ($detailGemTrack.ActualWidth -gt 20) { $detailGemTrack.ActualWidth } elseif ($showClaude) { 165.0 } else { 320.0 }
    $cldDetailMaxW = if ($detailCldTrack.ActualWidth -gt 20) { $detailCldTrack.ActualWidth } elseif ($showGemini) { 165.0 } else { 320.0 }

    if ($showGemini -and $gem.Available -and $null -ne $gem.Percent) {
        $p = [Math]::Max(0, [Math]::Min(100, [int]$gem.Percent))
        $gBrush = Get-AiEnergyBrush -RemainingPct $p
        $compactGemPct.Text = "$p%"
        $detailGemPct.Text = "$p%"
        $detailGemBar.Width = [Math]::Round($gemDetailMaxW * ($p / 100.0))
        $detailGemBar.Background = $gBrush
        $detailGemTitle.Text = "Gemini ($($gem.Source))"
        $detailGemMeta.Text = $gem.Detail
    } else {
        $compactGemPct.Text = '--'
        $detailGemPct.Text = '--'
        $detailGemBar.Width = 0
        $detailGemTitle.Text = 'Gemini'
        $detailGemMeta.Text = [string]$gem.Detail
    }

    if ($showClaude -and $cld.Available -and $null -ne $cld.Percent) {
        $p = [Math]::Max(0, [Math]::Min(100, [int]$cld.Percent))
        $cBrush = Get-AiEnergyBrush -RemainingPct $p
        $compactCldPct.Text = "$p%"
        $detailCldPct.Text = "$p%"
        $detailCldBar.Width = [Math]::Round($cldDetailMaxW * ($p / 100.0))
        $detailCldBar.Background = $cBrush
        $detailCldTitle.Text = "Claude ($($cld.Source))"
        $detailCldMeta.Text = $cld.Detail
    } else {
        $compactCldPct.Text = '--'
        $detailCldPct.Text = '--'
        $detailCldBar.Width = 0
        $detailCldTitle.Text = 'Claude'
        $detailCldMeta.Text = [string]$cld.Detail
    }

    $aiParts = @()
    if ($showGemini) {
        $gTxt = if ($gem.Available) { "$($gem.Percent)%" } else { '--' }
        $aiParts += "Gemini $gTxt"
    }
    if ($showClaude) {
        $cTxt = if ($cld.Available) { "$($cld.Percent)%" } else { '--' }
        $aiParts += "Claude $cTxt"
    }
    if ($aiParts.Count -gt 0) {
        $miAiSummary.Text = "IA: $($aiParts -join ' | ') ($($script:AiState.UpdatedAt))"
    } else {
        $miAiSummary.Text = 'IA: Inactiva (bajo demanda)'
    }

    Update-ExpandedHeight
}

function Sync-AiProcessPresence {
    $agNow  = @(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue).Count -gt 0
    $cldNow = @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue).Count -gt 0

    $changed = $false
    $opened  = $false

    if ($script:LastAgProcState -ne $agNow) {
        $script:LastAgProcState = $agNow
        $changed = $true
        if ($agNow) {
            $script:AiState.Gemini.Visible = $true
            if ($null -ne $script:LastValidGemini) {
                $script:AiState.Gemini.Available = $true
                $script:AiState.Gemini.Percent   = $script:LastValidGemini.Percent
                $script:AiState.Gemini.Source    = $script:LastValidGemini.Source
                $script:AiState.Gemini.Detail    = $script:LastValidGemini.Detail
            }
            $opened = $true
        } else {
            $script:AiState.Gemini.Visible   = $false
            $script:AiState.Gemini.Available = $false
            $script:AiState.Gemini.Percent   = $null
        }
    }

    if ($script:LastCldProcState -ne $cldNow) {
        $script:LastCldProcState = $cldNow
        $changed = $true
        if ($cldNow) {
            $script:AiState.Claude.Visible = $true
            if ($null -ne $script:LastValidClaude) {
                $script:AiState.Claude.Available = $true
                $script:AiState.Claude.Percent   = $script:LastValidClaude.Percent
                $script:AiState.Claude.Source    = $script:LastValidClaude.Source
                $script:AiState.Claude.Detail    = $script:LastValidClaude.Detail
            }
            $opened = $true
        } else {
            $script:AiState.Claude.Visible   = $false
            $script:AiState.Claude.Available = $false
            $script:AiState.Claude.Percent   = $null
        }
    }

    if ($changed) {
        & $updateAiUI
        if (-not $script:UserDragged) {
            [void]$window.Dispatcher.BeginInvoke([Action]{ Set-IslandTopCenter -ForceTop (-not $script:IsAutoHidden) }, [System.Windows.Threading.DispatcherPriority]::Loaded)
        }
        if ($opened) {
            Start-AiQuotaRefresh
        }
    }
}

$updateHwUI = {
    $hw = $script:HwState
    $deg = [char]0x00B0
    $dot = [char]0x2022

    $cpuStr = if ($null -ne $hw.CpuPct) { "$($hw.CpuPct)%" } else { '--%' }
    $ramStr = if ($null -ne $hw.RamPct) { "$($hw.RamPct)%" } else { '--%' }
    $gpuStr = if ($null -ne $hw.GpuPct) { "$($hw.GpuPct)%" } else { '--%' }

    $compactCpuPct.Text = $cpuStr
    $compactRamPct.Text = $ramStr
    $compactGpuPct.Text = $gpuStr

    if ($null -ne $hw.Fps -and $hw.Fps -gt 0) {
        $compactFpsVal.Text         = "$($hw.Fps) FPS"
        $compactFpsGroup.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $compactFpsGroup.Visibility = [System.Windows.Visibility]::Collapsed
    }

    $downArrow = [char]0x2193
    $upArrow   = [char]0x2191
    $downTxt = if ($null -ne $hw.NetDownBps) {
        if ($hw.NetDownBps -ge 1048576.0) {
            '{0:0.0} MB/s' -f ($hw.NetDownBps / 1048576.0)
        } else {
            '{0:0} KB/s' -f ($hw.NetDownBps / 1024.0)
        }
    } else { '0 KB/s' }
    $upTxt = if ($null -ne $hw.NetUpBps) {
        if ($hw.NetUpBps -ge 1048576.0) {
            '{0:0.0} MB/s' -f ($hw.NetUpBps / 1048576.0)
        } else {
            '{0:0} KB/s' -f ($hw.NetUpBps / 1024.0)
        }
    } else { '0 KB/s' }

    $headerParts = @()
    if ($null -ne $hw.Fps -and $hw.Fps -gt 0) { $headerParts += "$($hw.Fps) FPS" }
    if ($null -ne $hw.CpuTempC) { $headerParts += "CPU $($hw.CpuTempC)${deg}C" }
    if ($null -ne $hw.GpuTempC) { $headerParts += "GPU $($hw.GpuTempC)${deg}C" }
    $headerParts += "$downArrow $downTxt $upArrow $upTxt"
    $detailSysTemps.Text = ($headerParts -join " $([char]0x00B7) ")

    $cpuW = if ($detailCpuTrack.ActualWidth -gt 20) { $detailCpuTrack.ActualWidth } else { 180.0 }
    $ramW = if ($detailRamTrack.ActualWidth -gt 20) { $detailRamTrack.ActualWidth } else { 180.0 }
    $gpuW = if ($detailGpuTrack.ActualWidth -gt 20) { $detailGpuTrack.ActualWidth } else { 180.0 }

    if ($null -ne $hw.CpuPct) {
        $detailCpuBar.Width = [Math]::Round($cpuW * ($hw.CpuPct / 100.0))
        $detailCpuVal.Text  = "$($hw.CpuPct)%"
    } else {
        $detailCpuBar.Width = 0
        $detailCpuVal.Text  = '--%'
    }

    if ($null -ne $hw.RamPct -and $null -ne $hw.RamUsedGb -and $null -ne $hw.RamTotalGb) {
        $detailRamBar.Width = [Math]::Round($ramW * ($hw.RamPct / 100.0))
        $usedFmt  = $hw.RamUsedGb.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
        $totalFmt = $hw.RamTotalGb.ToString('0', [System.Globalization.CultureInfo]::InvariantCulture)
        $detailRamVal.Text  = "${usedFmt} / ${totalFmt} GB"
    } else {
        $detailRamBar.Width = 0
        $detailRamVal.Text  = '-- / -- GB'
    }

    if ($null -ne $hw.GpuPct) {
        $detailGpuBar.Width = [Math]::Round($gpuW * ($hw.GpuPct / 100.0))
        $detailGpuVal.Text  = "$($hw.GpuPct)%"
    } else {
        $detailGpuBar.Width = 0
        $detailGpuVal.Text  = '--%'
    }
}

$updateBtUI = {
    $devs = @($script:BtDevices)
    if ($devs.Count -eq 0) {
        $compactBtPill.Visibility = [System.Windows.Visibility]::Collapsed
        $detailBtCard.Visibility  = [System.Windows.Visibility]::Collapsed
        $detailBtList.Children.Clear()
        Update-ExpandedHeight
        return
    }

    # Mostrar en la pildora compacta el nivel mas bajo entre los dispositivos conectados
    $minPct = 100
    foreach ($d in $devs) {
        if ($d.Percent -lt $minPct) { $minPct = $d.Percent }
    }

    $compactBtPct.Text = "$minPct%"
    if ($minPct -lt 10) {
        $compactBtPct.Foreground  = $script:BtRedFg
        $compactBtIcon.Stroke     = $script:BtRedFg
        $compactBtPill.BorderBrush = $script:BtRedBd
    } elseif ($minPct -lt 20) {
        $compactBtPct.Foreground  = $script:BtAmberFg
        $compactBtIcon.Stroke     = $script:BtAmberFg
        $compactBtPill.BorderBrush = $script:BtAmberBd
    } else {
        $compactBtPct.Foreground  = $script:BtNormalFg
        $compactBtIcon.Stroke     = $script:BtNormalFg
        $compactBtPill.BorderBrush = $script:BtNormalBd
    }
    $compactBtPill.Visibility = [System.Windows.Visibility]::Visible

    # Seccion expandida Dispositivos
    $detailBtCount.Text = if ($devs.Count -eq 1) { '1 conectado' } else { "$($devs.Count) conectados" }
    $detailBtList.Children.Clear()

    for ($i = 0; $i -lt $devs.Count; $i++) {
        $d = $devs[$i]
        $pct = [Math]::Max(0, [Math]::Min(100, [int]$d.Percent))
        $barFg = if ($pct -lt 10) { $script:BtRedFg } elseif ($pct -lt 20) { $script:BtAmberFg } else { $script:BtNormalFg }

        $row = New-Object System.Windows.Controls.Grid
        if ($i -lt ($devs.Count - 1)) { $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4) }

        $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::new(118)
        $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::new(34)
        $row.ColumnDefinitions.Add($c0)
        $row.ColumnDefinitions.Add($c1)
        $row.ColumnDefinitions.Add($c2)

        $tbName = New-Object System.Windows.Controls.TextBlock
        $tbName.Text = $d.Name
        $tbName.Foreground = $script:BtNameFg
        $tbName.FontFamily = $script:BtFontMain
        $tbName.FontSize = 9.5
        $tbName.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $tbName.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.Grid]::SetColumn($tbName, 0)

        $track = New-Object System.Windows.Controls.Border
        $track.Height = 4
        $track.CornerRadius = New-Object System.Windows.CornerRadius(2)
        $track.Background = $script:BtTrackBg
        $track.Margin = New-Object System.Windows.Thickness(6, 0, 6, 0)
        $track.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $track.ClipToBounds = $true

        $barGrid = New-Object System.Windows.Controls.Grid
        $bc0 = New-Object System.Windows.Controls.ColumnDefinition; $bc0.Width = [System.Windows.GridLength]::new([Math]::Max(0.01, $pct), [System.Windows.GridUnitType]::Star)
        $bc1 = New-Object System.Windows.Controls.ColumnDefinition; $bc1.Width = [System.Windows.GridLength]::new([Math]::Max(0.01, (100 - $pct)), [System.Windows.GridUnitType]::Star)
        $barGrid.ColumnDefinitions.Add($bc0)
        $barGrid.ColumnDefinitions.Add($bc1)

        $fill = New-Object System.Windows.Controls.Border
        $fill.CornerRadius = New-Object System.Windows.CornerRadius(2)
        $fill.Background = $barFg
        [System.Windows.Controls.Grid]::SetColumn($fill, 0)
        if ($pct -gt 0) { [void]$barGrid.Children.Add($fill) }
        $track.Child = $barGrid
        [System.Windows.Controls.Grid]::SetColumn($track, 1)

        $tbPct = New-Object System.Windows.Controls.TextBlock
        $tbPct.Text = "$pct%"
        $tbPct.Foreground = $barFg
        $tbPct.FontFamily = $script:BtFontMain
        $tbPct.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tbPct.FontSize = 9.5
        $tbPct.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
        $tbPct.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.Grid]::SetColumn($tbPct, 2)

        [void]$row.Children.Add($tbName)
        [void]$row.Children.Add($track)
        [void]$row.Children.Add($tbPct)
        [void]$detailBtList.Children.Add($row)
    }

    $detailBtCard.Visibility = [System.Windows.Visibility]::Visible
    Update-ExpandedHeight
}

# Eventos de controles
$btnPrev.Add_Click({ Invoke-MediaCommand -Action 'Previous'; & $updateMediaUI })
$btnPlay.Add_Click({ Invoke-MediaCommand -Action 'Toggle';   & $updateMediaUI })
$btnNext.Add_Click({ Invoke-MediaCommand -Action 'Next';     & $updateMediaUI })
$btnLoop.Add_Click({
    $script:LoopMode = ($script:LoopMode + 1) % 4
    $script:LastLoopSeekUtc = [DateTime]::MinValue
    if ($script:LoopMode -eq 3) {
        Set-NativeRepeatMode -Mode 'Track'
    } else {
        Set-NativeRepeatMode -Mode 'None'
    }
    Update-LoopButtonUI
})

$miPlayPause.Add_Click({ Invoke-MediaCommand -Action 'Toggle';   & $updateMediaUI })
$miNext.Add_Click({      Invoke-MediaCommand -Action 'Next';     & $updateMediaUI })
$miPrev.Add_Click({      Invoke-MediaCommand -Action 'Previous'; & $updateMediaUI })

$toggleIslandVisibility = {
    if ($window.Visibility -eq [System.Windows.Visibility]::Visible) {
        $script:UserHidden = $true
        $window.Hide()
        $miToggleIsland.Text = 'Mostrar CreaIsland'
    } else {
        $script:UserHidden = $false
        $window.Show()
        Set-IslandAutoHidden -Hide $false
        $miToggleIsland.Text = 'Ocultar CreaIsland'
    }
}
$miToggleIsland.Add_Click($toggleIslandVisibility)
$tray.Add_MouseClick({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        & $toggleIslandVisibility
    }
})

function Set-AlwaysVisibleMode {
    param(
        [bool]$Enabled,
        [bool]$Persist = $true
    )
    $script:AlwaysVisible = $Enabled
    $label = if ($Enabled) { "$([char]0x2713) Siempre visible (Fijo): Activado" } else { 'Siempre visible (Fijo): Desactivado' }
    $miTopMost.Text = $label
    $miTopMost.Checked = $Enabled
    if ($null -ne $ctxAlwaysVisible) {
        $ctxAlwaysVisible.Header = $label
        $ctxAlwaysVisible.IsChecked = $Enabled
    }
    if ($Enabled) {
        $window.Topmost = $true
        if (-not $script:UserHidden) {
            Set-IslandAutoHidden -Hide $false
            if ($script:OwnHwnd -ne [IntPtr]::Zero) {
                [void][IslandWin32]::AssertTopMost($script:OwnHwnd)
            }
        }
    }
    if ($Persist) {
        Save-IslandConfig -Scale $script:UiScale -AlwaysVisible $Enabled
    }
}
Set-AlwaysVisibleMode -Enabled $script:AlwaysVisible -Persist $false

$miTopMost.Add_Click({
    Set-AlwaysVisibleMode -Enabled (-not $script:AlwaysVisible) -Persist $true
})
if ($null -ne $ctxAlwaysVisible) {
    $ctxAlwaysVisible.Add_Click({
        Set-AlwaysVisibleMode -Enabled ([bool]$ctxAlwaysVisible.IsChecked) -Persist $true
    })
}
if ($null -ne $ctxCenter) {
    $ctxCenter.Add_Click({ $script:UserDragged = $false; Set-IslandTopCenter })
}
if ($null -ne $ctxHide) {
    $ctxHide.Add_Click($toggleIslandVisibility)
}
if ($null -ne $ctxExit) {
    $ctxExit.Add_Click({ $miExit.PerformClick() })
}
$miCenter.Add_Click({ $script:UserDragged = $false; Set-IslandTopCenter })
$miRefreshAi.Add_Click({ Start-AiQuotaRefresh })

# Timers WPF (UI fluida)
$script:WallpaperTickCount = 0
$mediaTimer = New-Object System.Windows.Threading.DispatcherTimer
$mediaTimer.Interval = [TimeSpan]::FromMilliseconds(1200)
$mediaTimer.Add_Tick({
    $artReady = Complete-AlbumArtFallbackIfReady
    if ($null -ne $artReady -and $artReady.TrackKey -eq $script:LastTrackKey) {
        $artImage.Source = $artReady.Image
        $artFallback.Visibility = [System.Windows.Visibility]::Collapsed
        $script:HasArtForCurrentTrack = $true
    }
    & $updateMediaUI
    if (Complete-AiQuotaRefreshIfReady) {
        & $updateAiUI
    }
    if (Complete-HardwareRefreshIfReady) {
        & $updateHwUI
    }
    if (Complete-BluetoothRefreshIfReady) {
        & $updateBtUI
    }
    $script:WallpaperTickCount++
    if ($script:WallpaperTickCount -ge 8) {
        $script:WallpaperTickCount = 0
        Update-AdaptiveGlassTint
    }
})

$hwTimer = New-Object System.Windows.Threading.DispatcherTimer
$hwTimer.Interval = [TimeSpan]::FromSeconds(2)
$hwTimer.Add_Tick({
    Start-HardwareRefresh
    Sync-AiProcessPresence
})

$btTimer = New-Object System.Windows.Threading.DispatcherTimer
$btTimer.Interval = [TimeSpan]::FromSeconds(15)
$btTimer.Add_Tick({ Start-BluetoothRefresh })

$aiTimer = New-Object System.Windows.Threading.DispatcherTimer
$aiTimer.Interval = [TimeSpan]::FromSeconds(60)
$aiTimer.Add_Tick({ Start-AiQuotaRefresh })

$miExit.Add_Click({
    $autoHideTimer.Stop()
    $volHideTimer.Stop()
    $hwTimer.Stop()
    $btTimer.Stop()
    $mediaTimer.Stop()
    $aiTimer.Stop()
    $collapseTimer.Stop()
    $tray.Visible = $false
    $tray.Dispose()
    $window.Close()
})

$window.Add_Closed({
    $autoHideTimer.Stop()
    $volHideTimer.Stop()
    $hwTimer.Stop()
    $btTimer.Stop()
    $mediaTimer.Stop()
    $aiTimer.Stop()
    $collapseTimer.Stop()
    if ($tray) { $tray.Visible = $false; $tray.Dispose() }
    if ($iconPlaying) { $iconPlaying.Dispose() }
    if ($iconPaused) { $iconPaused.Dispose() }
    if ($script:ArtJobPs) { try { $script:ArtJobPs.Dispose() } catch {} }
    if ($script:ArtRunspace) { try { $script:ArtRunspace.Close(); $script:ArtRunspace.Dispose() } catch {} }
    if ($script:HwJobPs) { try { $script:HwJobPs.Dispose() } catch {} }
    if ($script:HwRunspace) { try { $script:HwRunspace.Close(); $script:HwRunspace.Dispose() } catch {} }
    if ($script:BtJobPs) { try { $script:BtJobPs.Dispose() } catch {} }
    if ($script:BtRunspace) { try { $script:BtRunspace.Close(); $script:BtRunspace.Dispose() } catch {} }
    if ($script:AiJobPs) { try { $script:AiJobPs.Dispose() } catch {} }
    if ($script:AiRunspace) { try { $script:AiRunspace.Close(); $script:AiRunspace.Dispose() } catch {} }
    try { [AmdAdlReader]::Shutdown() } catch {}
    try { [EtwFpsMonitor]::Stop() } catch {}
    if ($mutex) { try { $mutex.ReleaseMutex(); $mutex.Dispose() } catch {} }
})

# Primera lectura y arranque
Set-IslandScale -Scale $script:UiScale -Persist $false
Update-AdaptiveGlassTint
Write-Trace '3:BeforeUpdateMediaUI'
& $updateMediaUI
Write-Trace '4:AfterUpdateMediaUI'
& $updateAiUI
& $updateHwUI
& $updateBtUI
Sync-AiProcessPresence
Start-AiQuotaRefresh
Start-HardwareRefresh
Start-BluetoothRefresh
$mediaTimer.Start()
$hwTimer.Start()
$btTimer.Start()
$aiTimer.Start()
$autoHideTimer.Start()

try {
    Write-Trace '4b:BeforeAppRun'
    $app = New-Object System.Windows.Application
    [void]$app.Run($window)
} catch {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $($_.Exception.ToString())" | Out-File -FilePath $script:ErrorLogPath -Encoding UTF8 -Append
    Write-Trace "ERR:$($_.Exception.Message)"
    throw
}
