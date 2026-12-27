using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace CreaIsland
{
    /// <summary>Registro en %LOCALAPPDATA%\CreaIsland. Cada error se anota una vez por origen para no llenar el disco.</summary>
    internal static class Log
    {
        private static readonly object Gate = new object();
        private static readonly HashSet<string> Seen = new HashSet<string>();

        public static void Reset()
        {
            try
            {
                Directory.CreateDirectory(AppPaths.DataDir);
                File.Delete(AppPaths.StartupLog);
            }
            catch (Exception) { /* sin log no hay donde avisar */ }
        }

        public static void Trace(string message)
        {
            Append(AppPaths.StartupLog, DateTime.Now.ToString("HH:mm:ss.fff") + " " + message);
        }

        /// <summary>Error recuperable: se anota solo la primera vez que ocurre en cada origen.</summary>
        public static void Once(string source, Exception ex)
        {
            lock (Gate) { if (!Seen.Add(source)) return; }
            Trace("WARN " + source + ": " + ex.GetType().Name + ": " + ex.Message);
        }

        public static void Fatal(Exception ex)
        {
            Append(AppPaths.ErrorLog, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + ex);
        }

        private static void Append(string path, string line)
        {
            lock (Gate)
            {
                try { File.AppendAllText(path, line + Environment.NewLine, Encoding.UTF8); }
                catch (Exception) { /* sin log no hay donde avisar */ }
            }
        }
    }
}
