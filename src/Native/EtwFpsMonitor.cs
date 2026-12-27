using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CreaIsland.Native
{
    internal static class EtwFpsMonitor {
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
        private static volatile bool _running = false;
        private static volatile bool _traceThreadDone = false;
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
            } catch (Exception ex) { Log.Once("Etw", ex); }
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
            } catch (Exception ex) {
                Log.Once("Dwm.Timing", ex);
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
                    } catch (Exception ex) { Log.Once("Etw.ProcessTrace", ex); } finally {
                        _traceThreadDone = true;
                    }
                });
                _traceThread.IsBackground = true;
                _traceThread.Name = "CreaIslandEtwFps";
                _traceThread.Start();
            } catch (Exception ex) {
                Log.Once("Etw.Start", ex);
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
            } catch (Exception ex) { Log.Once("Etw", ex); }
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

        /// <summary>Cierra la sesion. EnsureStarted() puede volver a abrirla despues.</summary>
        public static void Stop() {
            lock (_lock) { if (!_started) return; }
            _running = false;
            try {
                if (_traceHandle != INVALID_PROCESSTRACE_HANDLE) {
                    CloseTrace(_traceHandle);
                    _traceHandle = INVALID_PROCESSTRACE_HANDLE;
                }
                if (_sessionHandle != 0) {
                    int totalSize;
                    IntPtr stopProps = AllocTraceProperties(out totalSize);
                    try { ControlTraceW(_sessionHandle, SessionName, stopProps, EVENT_TRACE_CONTROL_STOP); } finally { Marshal.FreeHGlobal(stopProps); }
                    _sessionHandle = 0;
                }
            } catch (Exception ex) { Log.Once("Etw.Stop", ex); }

            // ProcessTrace usa estos buffers: solo se liberan cuando su hilo ya termino.
            bool finished = _traceThread == null || _traceThread.Join(3000);
            if (finished) {
                if (_logfilePtr != IntPtr.Zero) { Marshal.FreeHGlobal(_logfilePtr); _logfilePtr = IntPtr.Zero; }
                if (_loggerNamePtr != IntPtr.Zero) { Marshal.FreeHGlobal(_loggerNamePtr); _loggerNamePtr = IntPtr.Zero; }
            }
            _traceThread = null;
            lock (_lock) {
                _pidEventFrames.Clear();
                _started = false;
            }
        }
    }
}
