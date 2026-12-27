using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading.Tasks;

namespace CreaIsland.Services
{
    internal sealed class QuotaState
    {
        public bool Available;
        public bool Visible;
        public int? Percent;
        public string Source = "Sin sesion";
        public string Detail = "";

        public QuotaState Clone() { return (QuotaState)MemberwiseClone(); }
    }

    internal sealed class AiState
    {
        public QuotaState Gemini = new QuotaState { Source = "Gemini", Detail = "Antigravity inactivo" };
        public QuotaState Claude = new QuotaState { Source = "Claude", Detail = "Claude inactivo" };
        public string UpdatedAt = "--:--";
    }

    /// <summary>Acumula las ventanas de cuota (5h, 7d, Pro, Flash...) y las resume.</summary>
    internal sealed class QuotaSummary
    {
        private readonly List<string> _parts = new List<string>();
        private int _min = 101;
        private int? _fiveHour;

        public void Add(string label, double remainingPct, string resetIso)
        {
            int pct = (int)Math.Max(0, Math.Min(100, Math.Round(remainingPct)));
            string reset = AiQuotaReader.FormatReset(resetIso, DateTimeOffset.Now);
            _parts.Add(label + ": " + pct + "% disp." + (reset.Length > 0 ? " (rst " + reset + ")" : ""));
            if (label == "5h") _fiveHour = pct;
            if (pct < _min) _min = pct;
        }

        public bool ApplyTo(QuotaState state, string source)
        {
            if (_min > 100) return false;
            state.Available = true;
            state.Visible = true;
            state.Percent = _fiveHour ?? _min;
            state.Source = source;
            state.Detail = string.Join("  |  ", _parts);
            return true;
        }
    }

    /// <summary>Cuotas de Gemini y Claude, bajo demanda y de solo lectura.</summary>
    internal static class AiQuotaReader
    {
        private static readonly HttpClient Web = new HttpClient { Timeout = TimeSpan.FromSeconds(4) };
        private static readonly HttpClient Loopback = CreateLoopbackClient();

        private static HttpClient CreateLoopbackClient()
        {
            var handler = new WebRequestHandler();
            // El servidor local de Antigravity usa certificado autofirmado: solo se acepta en loopback.
            handler.ServerCertificateValidationCallback = (sender, cert, chain, errors) =>
            {
                if (errors == System.Net.Security.SslPolicyErrors.None) return true;
                var req = sender as System.Net.HttpWebRequest;
                return req != null && req.RequestUri.IsLoopback;
            };
            return new HttpClient(handler) { Timeout = TimeSpan.FromMilliseconds(900) };
        }

        public static bool IsRunning(string processName)
        {
            Process[] list = Process.GetProcessesByName(processName);
            foreach (Process p in list) p.Dispose();
            return list.Length > 0;
        }

        public static async Task<AiState> ReadAsync()
        {
            Task<QuotaState> gemini = ReadGeminiAsync();
            Task<QuotaState> claude = ReadClaudeAsync();
            return new AiState
            {
                Gemini = await gemini.ConfigureAwait(false),
                Claude = await claude.ConfigureAwait(false),
                UpdatedAt = DateTime.Now.ToString("HH:mm"),
            };
        }

        public static string FormatReset(string iso, DateTimeOffset now)
        {
            DateTimeOffset dt;
            if (string.IsNullOrWhiteSpace(iso) || !DateTimeOffset.TryParse(iso,
                System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal, out dt)) return "";
            TimeSpan diff = dt - now;
            if (diff.TotalMinutes <= 1) return "pronto";
            if (diff.TotalHours < 24) return (int)diff.TotalHours + "h " + diff.Minutes + "m";
            return (int)diff.TotalDays + "d " + diff.Hours + "h";
        }

        // ---------------------------------------------------------------- Gemini

        private static async Task<QuotaState> ReadGeminiAsync()
        {
            var result = new QuotaState { Detail = "Antigravity inactivo" };
            bool running = IsRunning("Antigravity");
            if (running)
            {
                result.Visible = true;
                result.Source = "Antigravity";
                result.Detail = "Consultando cuota...";
            }

            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            try
            {
                if (await ReadAntigravityAsync(Path.Combine(home, @".gemini\antigravity\daemon"), result).ConfigureAwait(false)) return result;
            }
            catch (Exception ex) { Log.Once("Gemini.Antigravity", ex); }

            if (!running) return result;
            try
            {
                string root = Environment.GetEnvironmentVariable("GEMINI_CLI_HOME");
                if (string.IsNullOrWhiteSpace(root)) root = home;
                await ReadGeminiCliAsync(Path.Combine(root, @".gemini\oauth_creds.json"), result).ConfigureAwait(false);
            }
            catch (Exception ex) { Log.Once("Gemini.Cli", ex); }
            return result;
        }

        private static async Task<bool> ReadAntigravityAsync(string daemonDir, QuotaState result)
        {
            if (!Directory.Exists(daemonDir)) return false;
            var hubs = new DirectoryInfo(daemonDir).GetFiles("hub_*.json").OrderByDescending(f => f.LastWriteTimeUtc).Take(6);
            foreach (FileInfo f in hubs)
            {
                object info;
                try { info = Json.Parse(ReadShared(f.FullName)); }
                catch (Exception ex) { Log.Once("Gemini.Hub", ex); continue; }
                string csrf = Json.Str(info, "csrfToken");
                if (string.IsNullOrWhiteSpace(csrf)) continue;

                foreach (string scheme in new[] { "https", "http" })
                {
                    double? port = Json.Num(info, scheme + "Port");
                    if (port == null || port < 1 || port > 65535) continue;
                    foreach (string method in new[] { "RetrieveUserQuotaSummary", "GetUserStatus", "GetCommandModelConfigs" })
                    {
                        try
                        {
                            var req = new HttpRequestMessage(HttpMethod.Post, scheme + "://127.0.0.1:" + (int)port +
                                "/exa.language_server_pb.LanguageServerService/" + method);
                            req.Headers.Add("X-Codeium-Csrf-Token", csrf);
                            req.Headers.Add("Connect-Protocol-Version", "1");
                            req.Content = JsonBody("{\"metadata\":{\"ideName\":\"antigravity\",\"extensionName\":\"antigravity\",\"locale\":\"en\",\"ideVersion\":\"unknown\"}}");
                            using (HttpResponseMessage resp = await Loopback.SendAsync(req).ConfigureAwait(false))
                            {
                                if (!resp.IsSuccessStatusCode) continue;
                                object json = Json.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false));
                                QuotaSummary sum = method == "RetrieveUserQuotaSummary" ? ParseAntigravitySummary(json) : ParseAntigravityModels(json);
                                if (sum.ApplyTo(result, "Antigravity")) return true;
                            }
                        }
                        catch (Exception ex) { Log.Once("Gemini." + method, ex); }
                    }
                }
            }
            return false;
        }

        internal static QuotaSummary ParseAntigravitySummary(object json)
        {
            var sum = new QuotaSummary();
            object groups = Json.Get(json, "response", "groups") ?? Json.Get(json, "groups");
            foreach (object g in Json.Items(groups))
            {
                if (Json.Str(g, "displayName").IndexOf("gemini", StringComparison.OrdinalIgnoreCase) < 0) continue;
                foreach (object b in Json.Items(Json.Get(g, "buckets")))
                {
                    double? rem = Json.Num(b, "remaining", "remainingFraction") ?? Json.Num(b, "remainingFraction");
                    if (rem == null) continue;
                    string win = Json.Str(b, "window");
                    if (string.IsNullOrWhiteSpace(win)) win = Json.Str(b, "bucketId");
                    string low = win.ToLowerInvariant();
                    string label = low.Contains("5h") ? "5h" : (low.Contains("week") || low.Contains("7d")) ? "7d" : win;
                    string reset = Json.Get(b, "remaining") != null ? Json.Str(b, "remaining", "resetTime") : Json.Str(b, "resetTime");
                    sum.Add(label, rem.Value * 100.0, reset);
                }
            }
            return sum;
        }

        internal static QuotaSummary ParseAntigravityModels(object json)
        {
            var sum = new QuotaSummary();
            object configs = Json.Get(json, "userStatus", "cascadeModelConfigData", "clientModelConfigs") ?? Json.Get(json, "clientModelConfigs");
            foreach (string fam in new[] { "Pro", "Flash" })
            {
                double? min = null;
                string reset = "";
                foreach (object m in Json.Items(configs))
                {
                    string lbl = (Json.Str(m, "label") + " " + Json.Str(m, "displayName")).ToLowerInvariant();
                    if (!lbl.Contains("gemini") || !lbl.Contains(fam.ToLowerInvariant()) || lbl.Contains("lite") || lbl.Contains("image")) continue;
                    double? r = Json.Num(m, "quotaInfo", "remainingFraction");
                    if (r == null || (min != null && r >= min)) continue;
                    min = r;
                    reset = Json.Str(m, "quotaInfo", "resetTime");
                }
                if (min != null) sum.Add(fam, min.Value * 100.0, reset);
            }
            return sum;
        }

        private static async Task ReadGeminiCliAsync(string credFile, QuotaState result)
        {
            if (!File.Exists(credFile)) return;
            object auth = Json.Parse(ReadShared(credFile));
            string tok = Json.Str(auth, "access_token");
            double exp = Json.Num(auth, "expiry_date") ?? 0;
            if (string.IsNullOrWhiteSpace(tok) || (exp != 0 && exp <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()))
            {
                result.Source = "Gemini CLI";
                result.Detail = "Sesion expirada (inicia sesion en Gemini CLI)";
                return;
            }
            object project = await PostGoogleAsync("loadCodeAssist", tok,
                "{\"metadata\":{\"ideType\":\"GEMINI_CLI\",\"pluginType\":\"GEMINI\"}}").ConfigureAwait(false);
            if (project == null) return;
            string pid = Json.Str(project, "cloudaicompanionProject");
            string body = pid.Length > 0
                ? new System.Web.Script.Serialization.JavaScriptSerializer().Serialize(new Dictionary<string, object> { { "project", pid } })
                : "{}";
            object quota = await PostGoogleAsync("retrieveUserQuota", tok, body).ConfigureAwait(false);
            if (quota != null) ParseGeminiCli(quota).ApplyTo(result, "Gemini CLI");
        }

        internal static QuotaSummary ParseGeminiCli(object quota)
        {
            var sum = new QuotaSummary();
            foreach (string fam in new[] { "Pro", "Flash" })
            {
                double? min = null;
                foreach (object b in Json.Items(Json.Get(quota, "buckets")))
                {
                    string mid = Json.Str(b, "modelId").ToLowerInvariant();
                    bool match = fam == "Pro" ? mid.Contains("pro") : mid.Contains("flash") && !mid.Contains("flash-lite");
                    double? r = Json.Num(b, "remainingFraction");
                    if (match && r != null && (min == null || r < min)) min = r;
                }
                if (min != null) sum.Add(fam, min.Value * 100.0, "");
            }
            return sum;
        }

        private static async Task<object> PostGoogleAsync(string method, string token, string body)
        {
            var req = new HttpRequestMessage(HttpMethod.Post, "https://cloudcode-pa.googleapis.com/v1internal:" + method);
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            req.Content = JsonBody(body);
            using (HttpResponseMessage resp = await Web.SendAsync(req).ConfigureAwait(false))
            {
                return resp.IsSuccessStatusCode ? Json.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false)) : null;
            }
        }

        // ---------------------------------------------------------------- Claude

        private static async Task<QuotaState> ReadClaudeAsync()
        {
            var result = new QuotaState { Detail = "Claude inactivo" };
            if (!IsRunning("claude")) return result;
            result.Visible = true;
            result.Source = "Claude";
            result.Detail = "Consultando cuota...";

            try
            {
                string dir = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
                if (string.IsNullOrWhiteSpace(dir)) dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude");
                string cred = Path.Combine(dir, ".credentials.json");
                if (File.Exists(cred))
                {
                    string tok = Json.Str(Json.Parse(ReadShared(cred)), "claudeAiOauth", "accessToken");
                    if (!string.IsNullOrWhiteSpace(tok) && await ReadClaudeApiAsync(tok, result).ConfigureAwait(false)) return result;
                }
            }
            catch (Exception ex) { Log.Once("Claude.Api", ex); }

            foreach (string file in ClaudeHistoryFiles())
            {
                try
                {
                    if (File.Exists(file) && ParseClaudeHistory(Json.Parse(ReadShared(file))).ApplyTo(result, "Claude Desktop")) return result;
                }
                catch (Exception ex) { Log.Once("Claude.History", ex); }
            }
            return result;
        }

        private static async Task<bool> ReadClaudeApiAsync(string token, QuotaState result)
        {
            var req = new HttpRequestMessage(HttpMethod.Get, "https://api.anthropic.com/api/oauth/usage");
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            req.Headers.Add("anthropic-beta", "oauth-2025-04-20");
            using (HttpResponseMessage resp = await Web.SendAsync(req).ConfigureAwait(false))
            {
                if (resp.IsSuccessStatusCode)
                    return ParseClaudeUsage(Json.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false))).ApplyTo(result, "Claude Code");
                if ((int)resp.StatusCode == 401)
                {
                    result.Source = "Claude Code";
                    result.Detail = "Sesion expirada (reautenticar)";
                }
                return false;
            }
        }

        internal static QuotaSummary ParseClaudeUsage(object json)
        {
            var sum = new QuotaSummary();
            foreach (var w in new[] { new[] { "seven_day", "7d" }, new[] { "five_hour", "5h" } })
            {
                double? used = Json.Num(json, w[0], "utilization");
                if (used == null) continue; // siempre es porcentaje 0-100: 1.0 significa 1%, no 100%
                sum.Add(w[1], 100.0 - used.Value, Json.Str(json, w[0], "resets_at"));
            }
            return sum;
        }

        internal static QuotaSummary ParseClaudeHistory(object json)
        {
            var sum = new QuotaSummary();
            object latest = Json.Items(Json.Get(json, "samples")).OrderByDescending(SampleTime, StringComparer.Ordinal).FirstOrDefault();
            double? week = Json.Num(latest, "u", "sd");
            double? five = Json.Num(latest, "u", "fh");
            if (week != null) sum.Add("7d", 100.0 - week.Value, "");
            if (five != null) sum.Add("5h", 100.0 - five.Value, "");
            return sum;
        }

        // "t" puede ser epoch numerico o fecha ISO; ambos quedan comparables como texto.
        private static string SampleTime(object sample)
        {
            double? n = Json.Num(sample, "t");
            return n != null ? n.Value.ToString("00000000000000000000.000", System.Globalization.CultureInfo.InvariantCulture) : Json.Str(sample, "t");
        }

        private static IEnumerable<string> ClaudeHistoryFiles()
        {
            const string name = "plan-usage-history.json";
            yield return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Claude", name);
            string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Claude-Data");
            if (!Directory.Exists(data)) yield break;
            foreach (string dir in Directory.GetDirectories(data)) yield return Path.Combine(dir, name);
        }

        private static StringContent JsonBody(string json) { return new StringContent(json, Encoding.UTF8, "application/json"); }

        // Otra app puede estar escribiendo el archivo: se abre sin bloquearla.
        private static string ReadShared(string path)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var r = new StreamReader(fs, Encoding.UTF8)) return r.ReadToEnd();
        }
    }
}
