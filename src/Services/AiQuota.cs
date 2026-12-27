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
    /// <summary>Una ventana de uso (5h, 7d, Pro...). Pct es lo que queda libre; null = sin dato vigente.</summary>
    internal sealed class QuotaWindow
    {
        public string Label = "", Reset = "";
        public int? Pct;
    }

    internal sealed class QuotaState
    {
        public bool Available;
        public bool Visible;
        public int? Percent;
        /// <summary>El dato tiene mas de media hora: se muestra como aproximado.</summary>
        public bool Stale;
        public string Source = "Sin sesion";
        /// <summary>Mensaje cuando no hay ventanas que mostrar.</summary>
        public string Detail = "";
        /// <summary>Antiguedad del dato y como tenerlo al dia.</summary>
        public string Note = "", Help = "";
        public List<QuotaWindow> Windows = new List<QuotaWindow>();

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
        private readonly List<QuotaWindow> _windows = new List<QuotaWindow>();
        private int _min = 101;
        private int? _fiveHour;

        public void Add(string label, double remainingPct, string resetIso)
        {
            int pct = (int)Math.Max(0, Math.Min(100, Math.Round(remainingPct)));
            string reset = AiQuotaReader.FormatReset(resetIso, DateTimeOffset.Now);
            Insert(new QuotaWindow { Label = label, Pct = pct, Reset = reset.Length == 0 || reset == "pronto" ? reset : "en " + reset });
            if (label == "5h") _fiveHour = pct;
            if (pct < _min) _min = pct;
        }

        /// <summary>La ventana existe pero su dato ya no vale: se muestra "--", no un porcentaje falso.</summary>
        public void AddUnknown(string label) { Insert(new QuotaWindow { Label = label }); }

        private void Insert(QuotaWindow w) { _windows.Insert(w.Label == "5h" ? 0 : _windows.Count, w); }

        public bool ApplyTo(QuotaState state, string source)
        {
            if (_min > 100) return false;
            state.Available = true;
            state.Visible = true;
            state.Percent = _fiveHour ?? _min;
            state.Source = source;
            state.Detail = "";
            state.Windows = _windows;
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

        /// <summary>Uso de Claude en un momento dado, venga de la API o del historial de Claude Desktop.</summary>
        internal sealed class ClaudeReading
        {
            public DateTimeOffset At;
            public double? FiveUsed, WeekUsed; // porcentaje 0-100
            public string FiveReset = "", WeekReset = "", Source = "";

            public void ApplyTo(QuotaState state, DateTimeOffset now)
            {
                TimeSpan age = now - At;
                // Una ventana ya renovada no dice nada del uso actual: mejor "--" que un porcentaje falso.
                bool five = FiveUsed != null && age < TimeSpan.FromHours(5) && !Passed(FiveReset, now);
                bool week = WeekUsed != null && age < TimeSpan.FromDays(7) && !Passed(WeekReset, now);
                var sum = new QuotaSummary();
                if (five) sum.Add("5h", 100.0 - FiveUsed.Value, FiveReset);
                else if (FiveUsed != null) sum.AddUnknown("5h");
                if (week) sum.Add("7d", 100.0 - WeekUsed.Value, WeekReset);
                if (!sum.ApplyTo(state, Source))
                {
                    state.Detail = "Sin datos recientes de uso";
                    return;
                }
                if (FiveUsed != null && !five) state.Percent = null;
                state.Stale = age > TimeSpan.FromMinutes(30);
                if (state.Stale) state.Note = "hace " + Age(age);
            }

            private static bool Passed(string iso, DateTimeOffset now)
            {
                DateTimeOffset dt;
                return TryTime(iso, out dt) && dt <= now;
            }

            private static string Age(TimeSpan t)
            {
                return t.TotalMinutes < 60 ? (int)t.TotalMinutes + " min" : t.TotalHours < 48 ? (int)t.TotalHours + " h" : (int)t.TotalDays + " dias";
            }
        }

        private static ClaudeReading _claudeApi;
        private static DateTimeOffset _claudeApiNext, _claudeCliNext;
        /// <summary>Con un juego a pantalla completa no se abre ningun proceso.</summary>
        public static volatile bool GameActive;
        private static string _rejectedToken, _apiStatus = "", _lastTrace;

        private static async Task<QuotaState> ReadClaudeAsync()
        {
            var result = new QuotaState { Detail = "Claude inactivo" };
            if (!IsRunning("claude")) return result;
            result.Visible = true;
            result.Source = "Claude";

            bool official = false;
            try { official = ReadWithCli(); }
            catch (Exception ex) { Log.Once("Claude.Cli", ex); }
            try { if (!official) await PollClaudeApiAsync().ConfigureAwait(false); }
            catch (Exception ex) { _apiStatus = ex.GetType().Name; Log.Once("Claude.Api", ex); }

            // Gana siempre el dato mas nuevo, este donde este.
            ClaudeReading best = _claudeApi;
            foreach (string file in ClaudeHistoryFiles())
            {
                try
                {
                    if (!File.Exists(file)) continue;
                    ClaudeReading r = ParseClaudeHistory(Json.Parse(ReadShared(file)));
                    if (r != null && (best == null || r.At > best.At)) best = r;
                }
                catch (Exception ex) { Log.Once("Claude.History", ex); }
            }

            DateTimeOffset now = DateTimeOffset.Now;
            if (best == null) result.Detail = "Sin datos de uso todavia";
            else best.ApplyTo(result, now);
            if (result.Stale || best == null)
                result.Help = "Haz clic para conectar Claude y ver el uso en vivo.\nEstado: " + _apiStatus;
            string trace = "Claude: api=" + _apiStatus + "; dato=" + (best == null ? "ninguno" : best.Source + " de las " + best.At.ToLocalTime().ToString("dd/MM HH:mm"));
            if (trace != _lastTrace) { _lastTrace = trace; Log.Trace(trace); }
            return result;
        }

        // Consulta en vivo con la sesion de Claude Code. Solo lectura: nunca renueva ni modifica el token.
        private static async Task PollClaudeApiAsync()
        {
            DateTimeOffset now = DateTimeOffset.UtcNow;
            if (now < _claudeApiNext) return;
            string cred = CredentialsFile();
            if (!File.Exists(cred)) { _apiStatus = "sin sesion de Claude Code"; return; }
            object auth = Json.Get(Json.Parse(ReadShared(cred)), "claudeAiOauth");
            string token = Json.Str(auth, "accessToken");
            double expires = Json.Num(auth, "expiresAt") ?? 0;
            if (string.IsNullOrWhiteSpace(token)) { _apiStatus = "sin sesion de Claude Code"; return; }
            if (token == _rejectedToken || (expires > 0 && expires <= now.ToUnixTimeMilliseconds())) { _apiStatus = Expired; return; }

            _claudeApiNext = now.AddMinutes(3);
            var req = new HttpRequestMessage(HttpMethod.Get, "https://api.anthropic.com/api/oauth/usage");
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            req.Headers.Add("anthropic-beta", "oauth-2025-04-20");
            using (HttpResponseMessage resp = await Web.SendAsync(req).ConfigureAwait(false))
            {
                _apiStatus = ((int)resp.StatusCode).ToString();
                if (resp.IsSuccessStatusCode)
                {
                    ClaudeReading r = ParseClaudeUsage(Json.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false)), now);
                    if (r != null) _claudeApi = r;
                }
                else if ((int)resp.StatusCode == 401) { _rejectedToken = token; _apiStatus = Expired; }
                else if ((int)resp.StatusCode == 429)
                {
                    TimeSpan wait = resp.Headers.RetryAfter == null ? TimeSpan.Zero : resp.Headers.RetryAfter.Delta ?? TimeSpan.Zero;
                    _claudeApiNext = now + (wait > TimeSpan.FromMinutes(10) ? wait : TimeSpan.FromMinutes(10));
                }
            }
        }

        private const string Expired = "sesion de Claude Code expirada";

        private static bool _cliWorks;

        // Via oficial y preferida: Claude Code consulta el uso y renueva su propia sesion.
        // Devuelve false si no da el dato; entonces se usa la consulta directa.
        private static bool ReadWithCli()
        {
            if (!File.Exists(CredentialsFile())) { _cliWorks = false; _claudeCliNext = DateTimeOffset.MinValue; return false; }
            DateTimeOffset now = DateTimeOffset.UtcNow;
            if (GameActive || now < _claudeCliNext) return _cliWorks;
            _claudeCliNext = now.AddMinutes(5);
            ClaudeReading r = ClaudeCli.ReadUsage();
            _cliWorks = r != null;
            if (_cliWorks) { _claudeApi = r; _apiStatus = "claude /usage"; }
            return _cliWorks;
        }

        private static string CredentialsFile()
        {
            string dir = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
            if (string.IsNullOrWhiteSpace(dir)) dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude");
            return Path.Combine(dir, ".credentials.json");
        }

        internal static ClaudeReading ParseClaudeUsage(object json, DateTimeOffset at)
        {
            // "utilization" siempre es porcentaje 0-100: 1.0 significa 1%, no 100%.
            var r = new ClaudeReading
            {
                At = at,
                Source = "Claude Code",
                FiveUsed = Json.Num(json, "five_hour", "utilization"),
                WeekUsed = Json.Num(json, "seven_day", "utilization"),
                FiveReset = Json.Str(json, "five_hour", "resets_at"),
                WeekReset = Json.Str(json, "seven_day", "resets_at"),
            };
            return r.FiveUsed == null && r.WeekUsed == null ? null : r;
        }

        internal static ClaudeReading ParseClaudeHistory(object json)
        {
            ClaudeReading best = null;
            foreach (object sample in Json.Items(Json.Get(json, "samples")))
            {
                DateTimeOffset at;
                if (!TryTime(Json.Str(sample, "t"), out at) || (best != null && at <= best.At)) continue;
                double? five = Json.Num(sample, "u", "fh"), week = Json.Num(sample, "u", "sd");
                if (five != null || week != null) best = new ClaudeReading { At = at, FiveUsed = five, WeekUsed = week, Source = "Claude Desktop" };
            }
            return best;
        }

        /// <summary>Acepta epoch en segundos o milisegundos y fechas ISO.</summary>
        private static bool TryTime(string text, out DateTimeOffset time)
        {
            double n;
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            if (double.TryParse(text, System.Globalization.NumberStyles.Float, inv, out n))
            {
                if (n < 1e11) n *= 1000.0;
                time = DateTimeOffset.FromUnixTimeMilliseconds((long)Math.Max(0, Math.Min(n, 2.5e14)));
                return true;
            }
            return DateTimeOffset.TryParse(text, inv, System.Globalization.DateTimeStyles.AssumeUniversal, out time);
        }

        private static IEnumerable<string> ClaudeHistoryFiles()
        {
            string roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return ClaudeHistoryFiles(roaming, local);
        }

        internal static IEnumerable<string> ClaudeHistoryFiles(string roaming, string local)
        {
            const string name = "plan-usage-history.json";
            var roots = new List<string[]> { new[] { roaming, local } };
            // El instalador actual de Claude (MSIX) redirige sus datos a la carpeta del paquete.
            string packages = Path.Combine(local, "Packages");
            if (Directory.Exists(packages))
                foreach (string p in Directory.GetDirectories(packages, "Claude_*"))
                    roots.Add(new[] { Path.Combine(p, @"LocalCache\Roaming"), Path.Combine(p, @"LocalCache\Local") });
            foreach (string[] root in roots)
            {
                yield return Path.Combine(root[0], "Claude", name);
                string data = Path.Combine(root[1], "Claude-Data");
                if (!Directory.Exists(data)) continue;
                foreach (string dir in Directory.GetDirectories(data)) yield return Path.Combine(dir, name);
            }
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
