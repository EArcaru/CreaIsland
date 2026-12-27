using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Management;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text.RegularExpressions;
using CreaIsland.Native;

namespace CreaIsland.Services
{
    internal sealed class HwState
    {
        public int? CpuPct, RamPct, GpuPct, CpuTempC, GpuTempC, Fps;
        public double? RamUsedGb, RamTotalGb, NetDownBps, NetUpBps;
    }

    /// <summary>Telemetria del sistema. Read() se llama siempre desde un unico hilo de fondo a la vez.</summary>
    internal sealed class HardwareMonitor : IDisposable
    {
        private const RegexOptions Ci = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
        private static readonly Regex CpuTempName = new Regex(@"tctl|tdie|package|\bcpu\b", Ci);
        private static readonly Regex GpuTempName = new Regex(@"gpu core|gpu temp|\bgpu\b", Ci);
        private static readonly Regex GpuEngine = new Regex(@"engtype_(3D|VideoDecode|VideoEncode|Compute)(?:$|[^a-z])", Ci | RegexOptions.Compiled);
        private static readonly string[] SensorNamespaces = { @"root\LibreHardwareMonitor", @"root\OpenHardwareMonitor", @"root\HWiNFO" };

        private readonly Dictionary<string, DateTime> _retryAfter = new Dictionary<string, DateTime>();
        private readonly GameFps _game = new GameFps();
        private readonly bool _isAdmin = !StorePackage.Active && IsAdmin(); // la version de la Store no trae libs
        private LhmReader _lhm;
        private System.Threading.Tasks.Task<LhmReader> _lhmLoading;
        private bool _cpuDiagLogged;

        private ulong _prevIdle, _prevTotal;
        private long _prevRx, _prevTx;
        private DateTime _prevNet = DateTime.MinValue;
        private PerformanceCounterCategory _gpuCategory;
        private Dictionary<string, CounterSample> _prevGpu;
        private readonly Queue<double> _gpuHistory = new Queue<double>();
        private double? _gpuEma;

        public HwState Read()
        {
            var s = new HwState();
            Safe("CPU %", () => ReadCpu(s));
            Safe("RAM", () => ReadRam(s));
            if (_isAdmin && _lhm == null && Due("LHM"))
            {
                // Abrir los sensores tarda varios segundos: mientras tanto CPU, RAM y GPU ya se muestran.
                if (_lhmLoading == null) _lhmLoading = System.Threading.Tasks.Task.Run(() => new LhmReader());
                else if (_lhmLoading.IsCompleted)
                {
                    try { _lhm = _lhmLoading.Result; }
                    catch (Exception ex) { Log.Once("LHM", ex); Backoff("LHM", 300); }
                    _lhmLoading = null;
                }
            }
            Safe("CPU temp", () => ReadCpuTemp(s));
            Safe("GPU", () => ReadGpu(s));
            Safe("Red", () => ReadNetwork(s));
            Safe("FPS", () => s.Fps = _game.Read());
            return s;
        }

        // ------------------------------------------------------------ CPU / RAM

        private void ReadCpu(HwState s)
        {
            ulong idle, kernel, user;
            if (!GetSystemTimes(out idle, out kernel, out user)) return;
            ulong total = kernel + user; // "kernel" ya incluye el tiempo inactivo
            if (_prevTotal != 0 && total > _prevTotal)
                s.CpuPct = Pct(100.0 * (1.0 - (double)(idle - _prevIdle) / (total - _prevTotal)));
            _prevIdle = idle;
            _prevTotal = total;
        }

        private static void ReadRam(HwState s)
        {
            var m = new MEMORYSTATUSEX { Length = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)) };
            if (!GlobalMemoryStatusEx(ref m) || m.TotalPhys == 0) return;
            double used = m.TotalPhys - m.AvailPhys;
            s.RamPct = Pct(used / m.TotalPhys * 100.0);
            s.RamUsedGb = used / 1073741824.0;
            s.RamTotalGb = m.TotalPhys / 1073741824.0;
        }

        // ------------------------------------------------------------ Temperatura CPU: WMI -> LHM -> Windows

        private void ReadCpuTemp(HwState s)
        {
            string method = "WMI";
            s.CpuTempC = WmiSensorTemp(CpuTempName);
            if (s.CpuTempC == null && _lhm != null)
            {
                method = "LHM";
                Safe("LHM CPU", () => s.CpuTempC = _lhm.CpuTemperature());
            }
            if (s.CpuTempC == null && Due("ACPI"))
            {
                method = "ACPI";
                try { s.CpuTempC = AcpiTemp(); } catch (Exception ex) { Log.Once("ACPI", ex); }
                if (s.CpuTempC == null) Backoff("ACPI", 60);
            }
            if (s.CpuTempC == null && Due("ThermalZone"))
            {
                method = "ThermalZone";
                try { s.CpuTempC = ThermalZoneTemp(); } catch (Exception ex) { Log.Once("ThermalZone", ex); }
                if (s.CpuTempC == null) Backoff("ThermalZone", 60);
            }
            if (_cpuDiagLogged) return;
            _cpuDiagLogged = true;
            Log.Trace("CpuTempDiag: Admin=" + _isAdmin + " Method=" + (s.CpuTempC == null ? "None" : method) + " Result=" + s.CpuTempC);
        }

        private int? WmiSensorTemp(Regex name)
        {
            foreach (string ns in SensorNamespaces)
            {
                // Si el monitor externo no esta abierto no se vuelve a preguntar en cada ciclo.
                if (!Due(ns)) continue;
                try
                {
                    using (var q = new ManagementObjectSearcher(ns, "SELECT Name, Value FROM Sensor WHERE SensorType='Temperature'"))
                    using (ManagementObjectCollection rows = q.Get())
                    {
                        foreach (ManagementBaseObject o in rows)
                        {
                            double v = Convert.ToDouble(o["Value"]);
                            if (v > 10 && v < 125 && name.IsMatch(Convert.ToString(o["Name"]))) return (int)Math.Round(v);
                        }
                    }
                }
                catch (Exception) { Backoff(ns, 30); /* namespace inexistente: lo normal sin monitor externo */ }
            }
            return null;
        }

        private static int? AcpiTemp()
        {
            using (var q = new ManagementObjectSearcher(@"root\WMI", "SELECT CurrentTemperature FROM MSAcpi_ThermalZoneTemperature"))
            using (ManagementObjectCollection rows = q.Get())
            {
                foreach (ManagementBaseObject o in rows)
                {
                    double c = Convert.ToDouble(o["CurrentTemperature"]) / 10.0 - 273.15;
                    if (c > 10 && c < 125) return (int)Math.Round(c);
                }
            }
            return null;
        }

        private static int? ThermalZoneTemp()
        {
            if (!PerformanceCounterCategory.Exists("Thermal Zone Information")) return null;
            var cat = new PerformanceCounterCategory("Thermal Zone Information");
            foreach (string inst in cat.GetInstanceNames())
            {
                using (var c = new PerformanceCounter("Thermal Zone Information", "Temperature", inst, true))
                {
                    double v = c.NextValue();
                    if (v > 273.15) v -= 273.15;
                    if (v > 10 && v < 125) return (int)Math.Round(v);
                }
            }
            return null;
        }

        // ------------------------------------------------------------ GPU

        private void ReadGpu(HwState s)
        {
            int[] adl = AmdAdlReader.ReadGpuMetrics();
            if (adl[0] > 0 && adl[0] < 130) s.GpuTempC = adl[0];

            double? raw = null;
            if (Due("GPU Engine"))
            {
                try { raw = GpuFromCounters(); }
                catch (Exception ex) { Log.Once("GPU Engine", ex); _gpuCategory = null; Backoff("GPU Engine", 60); }
            }
            if (_lhm != null && (raw == null || s.GpuTempC == null))
            {
                Safe("LHM GPU", () =>
                {
                    double? load; int? temp;
                    _lhm.Gpu(_gpuEma, out load, out temp);
                    if (raw == null) raw = load;
                    if (s.GpuTempC == null) s.GpuTempC = temp;
                });
            }
            if (raw == null && adl[1] >= 0) raw = adl[1];
            if (s.GpuTempC == null) s.GpuTempC = WmiSensorTemp(GpuTempName);

            // Media de 3 lecturas + EMA 0.35 para amortiguar picos de un solo ciclo.
            if (raw != null)
            {
                _gpuHistory.Enqueue(raw.Value);
                while (_gpuHistory.Count > 3) _gpuHistory.Dequeue();
                double avg = _gpuHistory.Average();
                _gpuEma = _gpuEma == null ? avg : 0.35 * avg + 0.65 * _gpuEma.Value;
            }
            if (_gpuEma != null) s.GpuPct = Pct(_gpuEma.Value);
        }

        // Suma por tipo de motor y toma el maximo, igual que el Administrador de tareas (sin Copy).
        private double? GpuFromCounters()
        {
            if (_gpuCategory == null) _gpuCategory = new PerformanceCounterCategory("GPU Engine");
            InstanceDataCollection col = _gpuCategory.ReadCategory()["Utilization Percentage"];
            if (col == null) return null;
            var next = new Dictionary<string, CounterSample>();
            var totals = new Dictionary<string, double>();
            foreach (InstanceData d in col.Values)
            {
                Match m = GpuEngine.Match(d.InstanceName);
                if (!m.Success) continue;
                next[d.InstanceName] = d.Sample;
                CounterSample prev;
                if (_prevGpu == null || !_prevGpu.TryGetValue(d.InstanceName, out prev)) continue;
                string key = m.Groups[1].Value.ToLowerInvariant();
                double sum;
                totals.TryGetValue(key, out sum);
                totals[key] = sum + Math.Max(0.0, CounterSample.Calculate(prev, d.Sample));
            }
            _prevGpu = next;
            return totals.Count == 0 ? (double?)null : Math.Min(100.0, totals.Values.Max());
        }

        // ------------------------------------------------------------ Red

        private void ReadNetwork(HwState s)
        {
            long rx = 0, tx = 0;
            foreach (NetworkInterface n in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (n.OperationalStatus != OperationalStatus.Up || n.NetworkInterfaceType == NetworkInterfaceType.Loopback ||
                    n.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
                IPInterfaceStatistics st = n.GetIPStatistics();
                rx += st.BytesReceived;
                tx += st.BytesSent;
            }
            DateTime now = DateTime.UtcNow;
            double dt = (now - _prevNet).TotalSeconds;
            if (_prevNet != DateTime.MinValue && dt > 0.25)
            {
                s.NetDownBps = Math.Max(0.0, (rx - _prevRx) / dt);
                s.NetUpBps = Math.Max(0.0, (tx - _prevTx) / dt);
            }
            _prevRx = rx;
            _prevTx = tx;
            _prevNet = now;
        }

        // ------------------------------------------------------------ Utilidades

        private static int Pct(double v) { return (int)Math.Max(0, Math.Min(100, Math.Round(v))); }

        private static void Safe(string name, Action a)
        {
            try { a(); } catch (Exception ex) { Log.Once(name, ex); }
        }

        private bool Due(string key)
        {
            DateTime t;
            return !_retryAfter.TryGetValue(key, out t) || DateTime.UtcNow >= t;
        }

        private void Backoff(string key, int seconds) { _retryAfter[key] = DateTime.UtcNow.AddSeconds(seconds); }

        private static bool IsAdmin()
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }

        public void Dispose()
        {
            if (_lhm != null) Safe("LHM.Close", () => _lhm.Dispose());
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

        [StructLayout(LayoutKind.Sequential)]
        private struct MEMORYSTATUSEX
        {
            public uint Length, MemoryLoad;
            public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX status);
    }
}
