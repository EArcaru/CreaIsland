using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CreaIsland.Native
{
    internal static class AmdAdlReader {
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
            } catch (DllNotFoundException) { /* sin driver AMD */ } catch (Exception ex) { Log.Once("ADL.Init", ex); }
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
            } catch (Exception ex) { Log.Once("ADL.Read", ex); }
            return new int[] { tempC, gpuPct };
        }

        public static void Shutdown() {
            try { if (_adl2Ctx != IntPtr.Zero) { ADL2_Main_Control_Destroy(_adl2Ctx); _adl2Ctx = IntPtr.Zero; } } catch (Exception ex) { Log.Once("ADL.Shutdown", ex); }
            try { if (_adl1Ok) { ADL_Main_Control_Destroy(); _adl1Ok = false; } } catch (Exception ex) { Log.Once("ADL.Shutdown", ex); }
        }
    }
}
