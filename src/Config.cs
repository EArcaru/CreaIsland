using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace CreaIsland
{
    internal static class AppPaths
    {
        public static readonly string AppDir = AppDomain.CurrentDomain.BaseDirectory;
        public static readonly string LibsDir = Path.Combine(AppDir, "libs");
        public static readonly string DataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CreaIsland");
        public static readonly string ConfigFile = Path.Combine(DataDir, "config.json");
        public static readonly string StartupLog = Path.Combine(DataDir, "startup.log");
        public static readonly string ErrorLog = Path.Combine(DataDir, "last_error.log");
    }

    /// <summary>Preferencias del usuario. Mismo config.json que usaba la version PowerShell.</summary>
    internal sealed class Config
    {
        public double Scale = 1.0;
        public bool AlwaysVisible;
        /// <summary>Buscar en iTunes la caratula de una cancion cuando el reproductor no la da.</summary>
        public bool OnlineArt = true;

        public static Config Load()
        {
            try
            {
                if (File.Exists(AppPaths.ConfigFile)) return Parse(File.ReadAllText(AppPaths.ConfigFile));
            }
            catch (Exception ex) { Log.Once("Config.Load", ex); }
            return new Config();
        }

        public static Config Parse(string json)
        {
            var cfg = new Config();
            var d = new JavaScriptSerializer().DeserializeObject(json) as Dictionary<string, object>;
            if (d == null) return cfg;
            object v;
            if (d.TryGetValue("Scale", out v) && v != null)
            {
                double s = Convert.ToDouble(v, CultureInfo.InvariantCulture);
                if (s >= 0.80 && s <= 1.35) cfg.Scale = s;
            }
            if (d.TryGetValue("AlwaysVisible", out v) && v is bool) cfg.AlwaysVisible = (bool)v;
            if (d.TryGetValue("OnlineArt", out v) && v is bool) cfg.OnlineArt = (bool)v;
            return cfg;
        }

        public string ToJson()
        {
            return new JavaScriptSerializer().Serialize(new Dictionary<string, object>
            {
                { "Scale", Scale },
                { "AlwaysVisible", AlwaysVisible },
                { "OnlineArt", OnlineArt },
            });
        }

        public void Save()
        {
            try
            {
                Directory.CreateDirectory(AppPaths.DataDir);
                File.WriteAllText(AppPaths.ConfigFile, ToJson(), new UTF8Encoding(false));
            }
            catch (Exception ex) { Log.Once("Config.Save", ex); }
        }
    }
}
