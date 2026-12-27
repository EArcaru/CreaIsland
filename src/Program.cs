using System;
using System.Threading;
using System.Windows;
using CreaIsland.Native;
using CreaIsland.Services;
using CreaIsland.UI;

namespace CreaIsland
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            // Lo usa el instalador, sin elevar, para guardar la eleccion en el perfil del usuario.
            if (args.Length == 1 && args[0].StartsWith("--caratulas="))
            {
                Config cfg = Config.Load();
                cfg.OnlineArt = args[0] == "--caratulas=si";
                cfg.Save();
                return 0;
            }
            bool createdNew;
            try { using (Mutex.OpenExisting(@"Local\CustomAIMonitorDynamicIsland")) return 0; }
            catch (WaitHandleCannotBeOpenedException) { }
            catch (UnauthorizedAccessException) { return 0; } // la abrio la otra version, como administrador
            // Mismo nombre que la version PowerShell: nunca conviven las dos.
            using (var mutex = new Mutex(true, @"Local\CustomAIMonitorDynamicIsland", out createdNew))
            {
                if (!createdNew) return 0;
                Log.Reset();
                Log.Trace("Inicio v" + typeof(Program).Assembly.GetName().Version);
                LibsAssemblyResolver.Register();
                AppDomain.CurrentDomain.UnhandledException += (s, e) =>
                {
                    var ex = e.ExceptionObject as Exception;
                    if (ex != null) Log.Fatal(ex);
                };
                try
                {
                    var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                    app.DispatcherUnhandledException += (s, e) =>
                    {
                        // Un fallo puntual de un widget no debe tumbar la isla.
                        Log.Once("UI " + e.Exception.TargetSite, e.Exception);
                        e.Handled = true;
                    };
                    using (var island = new IslandController(MediaServiceFactory.Create()))
                    {
                        island.Start();
                        app.Run();
                    }
                    return 0;
                }
                catch (Exception ex)
                {
                    Log.Fatal(ex);
                    return 1;
                }
                finally
                {
                    AmdAdlReader.Shutdown();
                    EtwFpsMonitor.Stop();
                    mutex.ReleaseMutex();
                }
            }
        }
    }
}
