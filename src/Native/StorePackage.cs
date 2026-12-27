using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;

namespace CreaIsland.Native
{
    /// <summary>
    /// Version de Microsoft Store (MSIX). Corre siempre sin administrador: no usa el lector de sensores
    /// con driver y mide los FPS solo si el usuario esta en el grupo de registro de rendimiento.
    /// </summary>
    internal static class StorePackage
    {
        private const string PerformanceLogUsers = "S-1-5-32-559";

        public static readonly bool Active = Detect();

        private static bool Detect()
        {
            try
            {
                int length = 0;
                return GetCurrentPackageFullName(ref length, null) == ERROR_INSUFFICIENT_BUFFER;
            }
            catch (EntryPointNotFoundException) { return false; }
        }

        /// <summary>Windows permite sesiones ETW a administradores y a este grupo.</summary>
        public static bool CanMeasureFps()
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator)
                    || id.Groups != null && id.Groups.Any(g => g.Value == PerformanceLogUsers);
        }

        /// <summary>Agrega al usuario al grupo, con el permiso de administrador de Windows. Vale desde el proximo inicio de sesion.</summary>
        public static bool AllowFps()
        {
            string sid;
            using (WindowsIdentity id = WindowsIdentity.GetCurrent()) sid = id.User.Value;
            string script = "$ErrorActionPreference='Stop'; try { Add-LocalGroupMember -SID '" + PerformanceLogUsers + "' -Member '" + sid + "' }"
                + " catch [Microsoft.PowerShell.Commands.MemberExistsException] { } catch { exit 1 }; exit 0";
            var start = new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments = "-NoProfile -NonInteractive -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(script)),
                Verb = "runas",
                UseShellExecute = true,
                WindowStyle = ProcessWindowStyle.Hidden,
            };
            using (Process p = Process.Start(start))
                return p != null && p.WaitForExit(60000) && p.ExitCode == 0;
        }

        private const int ERROR_INSUFFICIENT_BUFFER = 122;

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetCurrentPackageFullName(ref int length, StringBuilder name);
    }
}
