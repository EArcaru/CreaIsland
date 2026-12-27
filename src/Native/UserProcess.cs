using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;

namespace CreaIsland.Native
{
    /// <summary>
    /// Abre programas del usuario sin heredar el administrador de la isla. Esos programas viven en carpetas
    /// que cualquiera puede modificar: ejecutarlos elevados regalaria permisos a un malware.
    /// </summary>
    internal static class UserProcess
    {
        /// <summary>Codigo de salida, o null si no termino a tiempo. Con timeoutMs=0 no espera y devuelve 0.</summary>
        public static int? Run(string commandLine, string directory, bool visible, int timeoutMs)
        {
            var si = new STARTUPINFO { dwFlags = STARTF_USESHOWWINDOW, wShowWindow = (short)(visible ? 1 : 0) };
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            int flags = visible ? CREATE_NEW_CONSOLE : CREATE_NO_WINDOW;
            var cmd = new StringBuilder(commandLine);
            PROCESS_INFORMATION pi;
            if (!IsElevated())
            {
                if (!CreateProcess(null, cmd, IntPtr.Zero, IntPtr.Zero, false, flags, IntPtr.Zero, directory, ref si, out pi)) throw new Win32Exception();
            }
            else
            {
                IntPtr token = DesktopUserToken();
                try
                {
                    if (!CreateProcessWithTokenW(token, 0, null, cmd, flags, IntPtr.Zero, directory, ref si, out pi)) throw new Win32Exception();
                }
                finally { CloseHandle(token); }
            }
            try
            {
                if (timeoutMs == 0) return 0;
                if (WaitForSingleObject(pi.hProcess, timeoutMs) != 0)
                {
                    TerminateProcess(pi.hProcess, 1);
                    return null;
                }
                int code;
                return GetExitCodeProcess(pi.hProcess, out code) ? code : (int?)null;
            }
            finally
            {
                CloseHandle(pi.hThread);
                CloseHandle(pi.hProcess);
            }
        }

        /// <summary>Abre una direccion en el navegador del usuario, sin elevarlo.</summary>
        public static void OpenUrl(string url)
        {
            string system = Environment.GetFolderPath(Environment.SpecialFolder.System);
            Run("\"" + System.IO.Path.Combine(system, "rundll32.exe") + "\" url.dll,FileProtocolHandler " + url, system, true, 0);
        }

        private static bool IsElevated()
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }

        // Token del escritorio (explorer.exe), que corre sin elevar. Si no esta disponible se falla: nunca se ejecuta elevado.
        private static IntPtr DesktopUserToken()
        {
            uint pid;
            GetWindowThreadProcessId(GetShellWindow(), out pid);
            if (pid == 0) throw new InvalidOperationException("El escritorio no esta disponible");
            IntPtr process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (process == IntPtr.Zero) throw new Win32Exception();
            IntPtr token = IntPtr.Zero;
            try
            {
                if (!OpenProcessToken(process, TOKEN_DUPLICATE, out token)) throw new Win32Exception();
                IntPtr primary;
                if (!DuplicateTokenEx(token, TOKEN_FOR_LAUNCH, IntPtr.Zero, 2, 1, out primary)) throw new Win32Exception();
                return primary;
            }
            finally
            {
                if (token != IntPtr.Zero) CloseHandle(token);
                CloseHandle(process);
            }
        }

        private const int STARTF_USESHOWWINDOW = 1, CREATE_NEW_CONSOLE = 0x10, CREATE_NO_WINDOW = 0x08000000;
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000, TOKEN_DUPLICATE = 2;
        private const uint TOKEN_FOR_LAUNCH = 0x1 | 0x2 | 0x8 | 0x80 | 0x100; // asignar, duplicar, consultar, ajustar

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb;
            public string lpReserved, lpDesktop, lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2;
            public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcess(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, int flags, IntPtr env, string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcessWithTokenW(IntPtr token, int logon, string app, StringBuilder cmd, int flags, IntPtr env, string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool DuplicateTokenEx(IntPtr token, uint access, IntPtr attributes, int level, int type, out IntPtr copy);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
        [DllImport("kernel32.dll")] private static extern int WaitForSingleObject(IntPtr handle, int ms);
        [DllImport("kernel32.dll")] private static extern bool TerminateProcess(IntPtr handle, int code);
        [DllImport("kernel32.dll")] private static extern bool GetExitCodeProcess(IntPtr handle, out int code);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
        [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    }
}
