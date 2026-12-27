using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using LibreHardwareMonitor.Hardware;

namespace CreaIsland.Services
{
    /// <summary>Unica clase que toca LibreHardwareMonitorLib: si la DLL falta, solo falla crear este lector.</summary>
    internal sealed class LhmReader : IDisposable
    {
        private const RegexOptions Ci = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
        private static readonly Regex CpuMain = new Regex("tctl|tdie|package", Ci);
        private static readonly Regex D3dLoad = new Regex(@"^d3d\s+(3d|video\s*decode|video\s*encode|compute)$", Ci);
        private static readonly Regex GpuTemp = new Regex(@"gpu core|gpu temp|\bgpu\b", Ci);
        private readonly Computer _computer;

        public LhmReader()
        {
            _computer = new Computer { IsCpuEnabled = true, IsMotherboardEnabled = true, IsGpuEnabled = true };
            _computer.Open();
        }

        public int? CpuTemperature()
        {
            double sum = 0;
            int count = 0;
            int? board = null;
            foreach (IHardware hw in _computer.Hardware)
            {
                bool cpu = hw.HardwareType == HardwareType.Cpu;
                if (!cpu && hw.HardwareType != HardwareType.Motherboard) continue;
                foreach (ISensor s in Sensors(hw))
                {
                    if (s.SensorType != SensorType.Temperature || s.Value == null) continue;
                    double v = s.Value.Value;
                    if (v <= 0 || v >= 125) continue;
                    if (cpu && CpuMain.IsMatch(s.Name)) return (int)Math.Round(v);
                    if (v <= 10) continue;
                    if (cpu) { sum += v; count++; }
                    else if (board == null && Regex.IsMatch(s.Name, @"\bcpu\b", Ci)) board = (int)Math.Round(v);
                }
            }
            return count > 0 ? (int)Math.Round(sum / count) : board;
        }

        public void Gpu(double? previous, out double? load, out int? temp)
        {
            double? core = null, d3d = null;
            temp = null;
            foreach (IHardware hw in _computer.Hardware)
            {
                if (!hw.HardwareType.ToString().StartsWith("Gpu", StringComparison.Ordinal)) continue;
                foreach (ISensor s in Sensors(hw))
                {
                    if (s.Value == null) continue;
                    double v = s.Value.Value;
                    if (s.SensorType == SensorType.Load && v >= 0 && v <= 100)
                    {
                        if (D3dLoad.IsMatch(s.Name)) { if (d3d == null || v > d3d) d3d = v; }
                        else if (core == null && s.Name.Equals("GPU Core", StringComparison.OrdinalIgnoreCase)) core = v;
                    }
                    else if (s.SensorType == SensorType.Temperature && temp == null && v > 10 && v < 125 && GpuTemp.IsMatch(s.Name))
                    {
                        temp = (int)Math.Round(v);
                    }
                }
            }
            load = d3d;
            if (load != null || core == null) return;
            // "GPU Core" a veces salta 0 <-> 100 de golpe: ese salto se descarta.
            double prev = previous ?? core.Value;
            bool spike = (core >= 99 && prev <= 15) || (core <= 1 && prev >= 85);
            if (!spike) load = core;
        }

        private static IEnumerable<ISensor> Sensors(IHardware hw)
        {
            hw.Update();
            foreach (ISensor s in hw.Sensors) yield return s;
            foreach (IHardware sub in hw.SubHardware)
            {
                sub.Update();
                foreach (ISensor s in sub.Sensors) yield return s;
            }
        }

        public void Dispose() { _computer.Close(); }
    }
}
