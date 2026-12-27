using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;

namespace CreaIsland.Services
{
    /// <summary>Cache de caratulas y respaldo en iTunes Search. Se usa solo desde el hilo de la UI.</summary>
    internal sealed class AlbumArt
    {
        private static readonly HttpClient Web = CreateClient();
        private static readonly Regex TitleNoise = new Regex(
            @"\s*[\(\[](?:official|video|audio|lyric|lyrics|hd|4k|visualizer|remaster(?:ed)?|live|feat\.?[^\)\]]*)[^\)\]]*[\)\]]",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        private static readonly Regex NotAnArtist = new Regex(
            @"^(spotify|edge|chrome|firefox|brave|multimedia|youtube|youtube music|yt music)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        private static readonly Regex MusicApp = new Regex(
            @"spotify|yt music|apple\s?music|itunes|tidal|deezer|amazon\s?music|qobuz|foobar|musicbee|aimp|winamp|cider",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        private readonly Dictionary<string, BitmapSource> _cache = new Dictionary<string, BitmapSource>();
        private readonly HashSet<string> _tried = new HashSet<string>();
        private bool _busy;

        private static HttpClient CreateClient()
        {
            var c = new HttpClient { Timeout = TimeSpan.FromMilliseconds(3500) };
            c.DefaultRequestHeaders.UserAgent.ParseAdd("DynamicIslandMonitor/2.0");
            return c;
        }

        public BitmapSource Cached(string trackKey)
        {
            lock (_cache)
            {
                BitmapSource b;
                return _cache.TryGetValue(trackKey, out b) ? b : null;
            }
        }

        public void Store(string trackKey, BitmapSource image)
        {
            lock (_cache)
            {
                if (_cache.Count > 60) _cache.Clear();
                _cache[trackKey] = image;
            }
        }

        /// <summary>Busca la caratula en internet, una sola vez por pista. Devuelve null si no hay.</summary>
        public async Task<BitmapSource> LookupAsync(MediaSnapshot snap)
        {
            List<string> queries = Queries(snap);
            if (_busy || queries.Count == 0 || _tried.Contains(snap.TrackKey)) return null;
            if (_tried.Count > 100) _tried.Clear();
            _tried.Add(snap.TrackKey);
            _busy = true;
            try
            {
                foreach (string q in queries)
                {
                    byte[] bytes = await FetchAsync(q);
                    BitmapSource img = bytes == null ? null : Decode(bytes);
                    if (img == null) continue;
                    Store(snap.TrackKey, img);
                    return img;
                }
            }
            catch (Exception ex) { Log.Once("AlbumArt", ex); }
            finally { _busy = false; }
            return null;
        }

        internal static List<string> Queries(MediaSnapshot snap)
        {
            // Privacidad: solo musica con artista conocido sale a internet. Nunca titulos de videos del navegador.
            var list = new List<string>();
            if (!MusicApp.IsMatch(snap.Source) && !MusicApp.IsMatch(snap.AppId)) return list;
            if (string.IsNullOrWhiteSpace(snap.Artist) || NotAnArtist.IsMatch(snap.Artist)) return list;
            string title = TitleNoise.Replace(snap.Title, "").Trim();
            if (title.Length == 0) title = snap.Title.Trim();
            if (title.Length == 0) return list;
            list.Add(snap.Artist.Trim() + " " + title);
            list.Add(title);
            return list;
        }

        private static async Task<byte[]> FetchAsync(string query)
        {
            using (HttpResponseMessage resp = await Web.GetAsync("https://itunes.apple.com/search?term=" + Uri.EscapeDataString(query) + "&media=music&entity=song&limit=3").ConfigureAwait(false))
            {
                if (!resp.IsSuccessStatusCode) return null;
                object json = Json.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false));
                foreach (object item in Json.Items(Json.Get(json, "results")))
                {
                    string url = Json.Str(item, "artworkUrl100");
                    if (url.Length == 0) url = Json.Str(item, "artworkUrl60");
                    if (url.Length == 0) continue;
                    return await Web.GetByteArrayAsync(url.Replace("100x100bb", "200x200bb").Replace("60x60bb", "200x200bb")).ConfigureAwait(false);
                }
                return null;
            }
        }

        public static BitmapSource Decode(byte[] bytes)
        {
            if (bytes == null || bytes.Length < 64) return null;
            try
            {
                using (var ms = new MemoryStream(bytes))
                {
                    var bi = new BitmapImage();
                    bi.BeginInit();
                    bi.CacheOption = BitmapCacheOption.OnLoad;
                    bi.DecodePixelWidth = 96;
                    bi.StreamSource = ms;
                    bi.EndInit();
                    bi.Freeze();
                    return bi;
                }
            }
            catch (Exception ex) { Log.Once("AlbumArt.Decode", ex); return null; }
        }
    }
}
