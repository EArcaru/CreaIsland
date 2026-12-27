using System;
using System.IO;
using System.Reflection;

namespace CreaIsland
{
    /// <summary>Resuelve desde .\libs las DLL de LibreHardwareMonitor, aceptando la version que haya.</summary>
    internal static class LibsAssemblyResolver
    {
        private const string WindowsRuntime = "System.Runtime.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089";

        public static void Register()
        {
            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                try
                {
                    string name = new AssemblyName(args.Name).Name;
                    // Se compila contra la 4.0.14.0 de NuGet; Windows trae la 4.0.0.0 en el GAC.
                    if (name == "System.Runtime.WindowsRuntime" && args.Name != WindowsRuntime) return Assembly.Load(WindowsRuntime);
                    string candidate = Path.Combine(AppPaths.LibsDir, name + ".dll");
                    if (File.Exists(candidate)) return Assembly.LoadFrom(candidate);
                }
                catch (Exception ex) { Log.Once("AssemblyResolve", ex); }
                return null;
            };
        }
    }
}
