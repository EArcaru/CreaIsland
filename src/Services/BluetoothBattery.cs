using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace CreaIsland.Services
{
    internal sealed class BtDevice
    {
        public string Name;
        public int Percent;
    }

    /// <summary>Bateria de dispositivos Bluetooth conectados, leida de las propiedades PnP (cfgmgr32, sin admin).</summary>
    internal static class BluetoothBattery
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct DEVPROPKEY
        {
            public Guid Fmtid;
            public uint Pid;
            public DEVPROPKEY(string fmtid, uint pid) { Fmtid = new Guid(fmtid); Pid = pid; }
        }

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern int CM_Get_Device_ID_List_SizeW(out uint length, string filter, uint flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern int CM_Get_Device_ID_ListW(string filter, [Out] char[] buffer, uint length, uint flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern int CM_Locate_DevNodeW(out uint devInst, string deviceId, uint flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern int CM_Get_DevNode_PropertyW(uint devInst, ref DEVPROPKEY key, out uint type, [Out] byte[] buffer, ref uint size, uint flags);

        private const uint CM_GETIDLIST_FILTER_PRESENT = 0x100;
        private static readonly DEVPROPKEY KeyBattery = new DEVPROPKEY("104EA319-6EE2-4701-BD47-8DDBF425BBE5", 2);
        private static readonly DEVPROPKEY KeyConnected = new DEVPROPKEY("83DA6326-97A6-4088-9453-A1923F573B29", 15);
        private static readonly DEVPROPKEY KeyContainer = new DEVPROPKEY("8C7ED206-3F8A-4827-B3AB-AE9E1FAEFC6C", 2);
        private static readonly DEVPROPKEY KeyFriendlyName = new DEVPROPKEY("A45C254E-DF1C-4EFD-8020-67D146A850E0", 14);
        private static readonly DEVPROPKEY KeyDescription = new DEVPROPKEY("A45C254E-DF1C-4EFD-8020-67D146A850E0", 2);

        public static List<BtDevice> Read()
        {
            var withBattery = new List<KeyValuePair<uint, int>>();
            var connected = new Dictionary<Guid, string>();
            foreach (string id in PresentDeviceIds())
            {
                uint node;
                if (CM_Locate_DevNodeW(out node, id, 0) != 0) continue;
                byte[] pct = Property(node, KeyBattery);
                if (pct != null && pct.Length >= 1 && pct[0] <= 100) withBattery.Add(new KeyValuePair<uint, int>(node, pct[0]));

                if (!id.StartsWith("BTH", StringComparison.OrdinalIgnoreCase) || !IsConnected(node)) continue;
                Guid container = Container(node);
                string name = Name(node);
                if (container != Guid.Empty && (!connected.ContainsKey(container) || connected[container].Length == 0)) connected[container] = name;
            }

            var byName = new SortedDictionary<string, int>(StringComparer.CurrentCultureIgnoreCase);
            foreach (KeyValuePair<uint, int> d in withBattery)
            {
                string name;
                bool known = connected.TryGetValue(Container(d.Key), out name);
                if (!known && !IsConnected(d.Key)) continue;
                string clean = CleanName(string.IsNullOrWhiteSpace(name) ? Name(d.Key) : name);
                int prev;
                if (!byName.TryGetValue(clean, out prev) || d.Value > prev) byName[clean] = d.Value;
            }
            return byName.Select(kv => new BtDevice { Name = kv.Key, Percent = kv.Value }).ToList();
        }

        internal static string CleanName(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return Lang.T("Dispositivo Bluetooth", "Bluetooth device");
            string s = Regex.Replace(raw, @"\s*(Hands-Free\s*AG\s*Audio|Hands-Free\s*AG|Hands-Free|Stereo|Transporte\s*AVRCP|Avrcp\s*Transport|Battery\s*Service|GATT\s*Service)$", "", RegexOptions.IgnoreCase).Trim();
            s = Regex.Replace(s, "^LE_", "", RegexOptions.IgnoreCase).Trim();
            return s.Length > 0 ? s : raw.Trim();
        }

        private static IEnumerable<string> PresentDeviceIds()
        {
            uint len;
            if (CM_Get_Device_ID_List_SizeW(out len, null, CM_GETIDLIST_FILTER_PRESENT) != 0 || len == 0) return new string[0];
            len += 1024; // margen por si se conecta algo entre ambas llamadas
            var buf = new char[len];
            if (CM_Get_Device_ID_ListW(null, buf, len, CM_GETIDLIST_FILTER_PRESENT) != 0) return new string[0];
            return new string(buf).Split(new[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
        }

        private static byte[] Property(uint node, DEVPROPKEY key)
        {
            uint type, size = 512;
            var buf = new byte[size];
            if (CM_Get_DevNode_PropertyW(node, ref key, out type, buf, ref size, 0) != 0 || size == 0) return null;
            Array.Resize(ref buf, (int)size);
            return buf;
        }

        private static bool IsConnected(uint node)
        {
            byte[] b = Property(node, KeyConnected);
            return b != null && b[0] != 0;
        }

        private static Guid Container(uint node)
        {
            byte[] b = Property(node, KeyContainer);
            return b != null && b.Length == 16 ? new Guid(b) : Guid.Empty;
        }

        private static string Name(uint node)
        {
            byte[] b = Property(node, KeyFriendlyName) ?? Property(node, KeyDescription);
            return b == null ? "" : Encoding.Unicode.GetString(b).TrimEnd('\0');
        }
    }
}
