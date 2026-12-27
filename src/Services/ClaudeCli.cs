using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using CreaIsland.Native;

namespace CreaIsland.Services
{
    /// <summary>
    /// Claude Code oficial. "claude -p /usage" es un comando local: no usa el modelo ni gasta cuota, y Claude Code
    /// renueva su propia sesion al ejecutarlo. La isla nunca toca los tokens.
    /// </summary>
    internal static class ClaudeCli
    {
        public static string Find()
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return Find(home, Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Environment.GetEnvironmentVariable("PATH") ?? "");
        }

        internal static string Find(string home, string roaming, string local, string path)
        {
            var files = new List<string>
            {
                Path.Combine(home, @".local\bin\claude.exe"),
                Path.Combine(local, @"Microsoft\WinGet\Links\claude.exe"),
                Path.Combine(roaming, @"npm\claude.cmd"),
            };
            foreach (string dir in path.Split(';'))
            {
                // Rutas raras del PATH: se ignoran. WindowsApps contiene el alias de la app de escritorio, no Claude Code.
                if (dir.Trim().Length == 0 || dir.IndexOfAny(Path.GetInvalidPathChars()) >= 0 || dir.IndexOf("WindowsApps", StringComparison.OrdinalIgnoreCase) >= 0) continue;
                files.Add(Path.Combine(dir.Trim(), "claude.exe"));
                files.Add(Path.Combine(dir.Trim(), "claude.cmd"));
            }
            string found = files.FirstOrDefault(File.Exists);
            if (found != null) return found;

            // Copia que trae la app de escritorio (pestaña Code), en la instalacion clasica o MSIX.
            var roots = new List<string> { Path.Combine(roaming, @"Claude\claude-code") };
            string packages = Path.Combine(local, "Packages");
            if (Directory.Exists(packages))
                roots.AddRange(Directory.GetDirectories(packages, "Claude_*").Select(p => Path.Combine(p, @"LocalCache\Roaming\Claude\claude-code")));
            return roots.Where(Directory.Exists).SelectMany(Directory.GetDirectories)
                .Select(d => Path.Combine(d, "claude.exe")).Where(File.Exists)
                .OrderByDescending(f => { Version v; return Version.TryParse(Path.GetFileName(Path.GetDirectoryName(f)), out v) ? v : new Version(); })
                .FirstOrDefault();
        }

        /// <summary>Uso actual segun Claude Code, o null si no lo da (sin sesion, sin red...).</summary>
        public static AiQuotaReader.ClaudeReading ReadUsage()
        {
            string exe = Find();
            if (exe == null) return null;
            string output = Path.Combine(AppPaths.DataDir, "claude-usage.json");
            File.Delete(output);
            string cmd = Shell("/c", "\"" + exe + "\" -p \"/usage\" --output-format json --strict-mcp-config --no-session-persistence <nul >\"" + output + "\" 2>nul");
            int? code = UserProcess.Run(cmd, AppPaths.DataDir, false, 30000);
            if (code == null || !File.Exists(output)) return null;
            string text = Json.Str(Json.Parse(File.ReadAllText(output)), "result");
            File.Delete(output);
            return ParseUsage(text, DateTimeOffset.Now);
        }

        internal static AiQuotaReader.ClaudeReading ParseUsage(string text, DateTimeOffset now)
        {
            string fiveReset, weekReset;
            double? five = Window(text, @"Current session", now, out fiveReset);
            double? week = Window(text, @"Current week \(all models\)", now, out weekReset);
            if (five == null && week == null) return null;
            return new AiQuotaReader.ClaudeReading { At = now, Source = "Claude Code", FiveUsed = five, WeekUsed = week, FiveReset = fiveReset, WeekReset = weekReset };
        }

        private static double? Window(string text, string title, DateTimeOffset now, out string reset)
        {
            reset = "";
            Match m = Regex.Match(text ?? "", title + @"[^%]{0,80}?(\d+(?:\.\d+)?)\s*% used(?:[^\w\n]*\n?[^\w\n]*resets?\s+([^\n(]+))?", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
            if (!m.Success) return null;
            reset = ResetIso(m.Groups[2].Value, now);
            return double.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture);
        }

        // "6:10pm" o "Dec 28 at 3am", en hora local. Si no se entiende se omite.
        private static string ResetIso(string text, DateTimeOffset now)
        {
            string s = Regex.Replace(text.Replace(" at ", " ").Replace(",", ""), @"\s+", " ").Trim().ToUpperInvariant();
            DateTime t;
            var inv = CultureInfo.InvariantCulture;
            if (DateTime.TryParseExact(s, new[] { "htt", "h:mmtt" }, inv, DateTimeStyles.None, out t))
            {
                DateTime next = now.DateTime.Date + t.TimeOfDay;
                if (next <= now.DateTime) next = next.AddDays(1);
                return new DateTimeOffset(next, now.Offset).ToString("o", inv);
            }
            if (DateTime.TryParseExact(now.Year + " " + s, new[] { "yyyy MMM d htt", "yyyy MMM d h:mmtt" }, inv, DateTimeStyles.None, out t))
            {
                if (t < now.DateTime.AddDays(-30)) t = t.AddYears(1); // semana que cruza el fin de año
                return new DateTimeOffset(t, now.Offset).ToString("o", inv);
            }
            return "";
        }

        /// <summary>Abre una consola con el inicio de sesion oficial. Con exe null instala antes Claude Code con winget.</summary>
        public static void OpenLogin(string exe)
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string login = exe == null
                ? "winget install --id Anthropic.ClaudeCode --exact && \"%LOCALAPPDATA%\\Microsoft\\WinGet\\Links\\claude.exe\" auth login"
                : "\"" + exe + "\" auth login";
            UserProcess.Run(Shell("/k", "title Conectar Claude con CreaIsland & " + login), home, true, 0);
        }

        private static string Shell(string mode, string command)
        {
            return "\"" + Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe") + "\" /d /s " + mode + " \"" + command + "\"";
        }
    }
}
