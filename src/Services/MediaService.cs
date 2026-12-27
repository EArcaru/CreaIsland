using System;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;
using CreaIsland.Native;
using Windows.Foundation;
using Windows.Media;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace CreaIsland.Services
{
    internal sealed class MediaSnapshot
    {
        public static readonly MediaSnapshot Empty = new MediaSnapshot();
        public bool HasSession, IsPlaying, HasTimeline;
        public string AppId = "", Source = "", Title = "", Artist = "", Album = "", TrackKey = "";
        public BitmapSource Thumb;
        public long StartTicks, EndTicks, PosTicks;
    }

    internal interface IMediaService
    {
        /// <param name="cachedArt">Caratula ya conocida para una pista, o null.</param>
        Task<MediaSnapshot> ReadAsync(Func<string, BitmapSource> cachedArt);
        Task ToggleAsync();
        Task NextAsync();
        Task PreviousAsync();
        Task SeekAsync(long ticks);
        Task SetRepeatAsync(bool track);
    }

    /// <summary>Sustituto cuando Windows no ofrece la API multimedia (anterior a 1809): la isla sigue sin musica.</summary>
    internal sealed class NoMediaService : IMediaService
    {
        private static readonly Task Done = Task.FromResult(0);
        public Task<MediaSnapshot> ReadAsync(Func<string, BitmapSource> cachedArt) { return Task.FromResult(MediaSnapshot.Empty); }
        public Task ToggleAsync() { return Done; }
        public Task NextAsync() { return Done; }
        public Task PreviousAsync() { return Done; }
        public Task SeekAsync(long ticks) { return Done; }
        public Task SetRepeatAsync(bool track) { return Done; }
    }

    /// <summary>Crea el servicio nativo o su sustituto. Aparte, porque tocar MediaService ya exige los tipos WinRT.</summary>
    internal static class MediaServiceFactory
    {
        public static IMediaService Create()
        {
            try { return CreateNative(); }
            catch (Exception ex) { Log.Once("Media.Create", ex); return new NoMediaService(); }
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        private static IMediaService CreateNative() { return new MediaService(); }

        internal static string FriendlySource(string appId)
        {
            if (string.IsNullOrWhiteSpace(appId)) return "Multimedia";
            string low = appId.ToLowerInvariant();
            if (low.Contains("spotify")) return "Spotify";
            if (low.Contains("edge")) return "Edge";
            if (low.Contains("chrome")) return "Chrome";
            if (low.Contains("firefox")) return "Firefox";
            if (low.Contains("brave")) return "Brave";
            string[] parts = appId.Split('!', '\\');
            string clean = Regex.Replace(parts[parts.Length - 1], @"\.exe$", "", RegexOptions.IgnoreCase);
            return string.IsNullOrWhiteSpace(clean) ? "Multimedia" : clean;
        }
    }

    /// <summary>Sesion multimedia de Windows. Todo es asincrono: un reproductor lento nunca congela la isla.</summary>
    internal sealed class MediaService : IMediaService
    {
        private static readonly TimeSpan OpTimeout = TimeSpan.FromMilliseconds(1500);
        private static readonly Regex Preferred = new Regex("spotify|edge|chrome", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        private static readonly Regex Topic = new Regex(@"\s*-\s*Topic$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        private GlobalSystemMediaTransportControlsSessionManager _manager;

        public async Task<MediaSnapshot> ReadAsync(Func<string, BitmapSource> cachedArt)
        {
            GlobalSystemMediaTransportControlsSession session = await ActiveSessionAsync().ConfigureAwait(false);
            if (session == null) return MediaSnapshot.Empty;
            bool playing = Status(session) == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            var props = await Await(session.TryGetMediaPropertiesAsync()).ConfigureAwait(false);
            if (props == null || string.IsNullOrWhiteSpace(props.Title)) return MediaSnapshot.Empty;

            string source = MediaServiceFactory.FriendlySource(session.SourceAppUserModelId);
            string artist = string.IsNullOrWhiteSpace(props.Artist) ? source : props.Artist;
            if (source == "Edge" || source == "Chrome")
            {
                if (Topic.IsMatch(artist)) source = "YT Music";
                else
                {
                    string detected = IslandWin32.DetectBrowserMediaSource(source);
                    if (!string.IsNullOrWhiteSpace(detected)) source = detected;
                }
            }
            artist = Topic.Replace(artist, "").Trim();
            if (artist.Length == 0) artist = source;

            var snap = new MediaSnapshot
            {
                HasSession = true,
                IsPlaying = playing,
                AppId = session.SourceAppUserModelId ?? "",
                Source = source,
                Title = props.Title.Trim(),
                Artist = artist,
                Album = (props.AlbumTitle ?? "").Trim(),
            };
            snap.TrackKey = source + "|" + snap.Title + "|" + artist;
            snap.Thumb = cachedArt(snap.TrackKey);
            if (snap.Thumb == null && props.Thumbnail != null) snap.Thumb = await ThumbnailAsync(props.Thumbnail).ConfigureAwait(false);
            ReadTimeline(session, snap);
            return snap;
        }

        private static void ReadTimeline(GlobalSystemMediaTransportControlsSession session, MediaSnapshot snap)
        {
            try
            {
                var tl = session.GetTimelineProperties();
                if (tl == null || tl.EndTime <= tl.StartTime) return;
                long pos = tl.Position.Ticks;
                if (snap.IsPlaying && tl.LastUpdatedTime.Year > 2000)
                {
                    long elapsed = (DateTimeOffset.UtcNow - tl.LastUpdatedTime).Ticks;
                    if (elapsed > 0 && elapsed < TimeSpan.FromHours(6).Ticks) pos += elapsed;
                }
                snap.HasTimeline = true;
                snap.StartTicks = tl.StartTime.Ticks;
                snap.EndTicks = tl.EndTime.Ticks;
                snap.PosTicks = Math.Max(snap.StartTicks, Math.Min(snap.EndTicks, pos));
            }
            catch (Exception ex) { Log.Once("Media.Timeline", ex); }
        }

        public Task ToggleAsync() { return CommandAsync("Toggle", s => s.TryTogglePlayPauseAsync()); }
        public Task NextAsync() { return CommandAsync("Next", s => s.TrySkipNextAsync()); }
        public Task PreviousAsync() { return CommandAsync("Previous", s => s.TrySkipPreviousAsync()); }
        public Task SeekAsync(long ticks) { return CommandAsync("Seek", s => s.TryChangePlaybackPositionAsync(ticks)); }

        public Task SetRepeatAsync(bool track)
        {
            return CommandAsync("Repeat", s => s.TryChangeAutoRepeatModeAsync(track ? MediaPlaybackAutoRepeatMode.Track : MediaPlaybackAutoRepeatMode.None));
        }

        private async Task CommandAsync(string name, Func<GlobalSystemMediaTransportControlsSession, IAsyncOperation<bool>> command)
        {
            try
            {
                var session = await ActiveSessionAsync().ConfigureAwait(false);
                if (session != null) await Await(command(session)).ConfigureAwait(false);
            }
            catch (Exception ex) { Log.Once("Media." + name, ex); }
        }

        private async Task<GlobalSystemMediaTransportControlsSession> ActiveSessionAsync()
        {
            if (_manager == null) _manager = await Await(GlobalSystemMediaTransportControlsSessionManager.RequestAsync()).ConfigureAwait(false);
            if (_manager == null) return null;
            GlobalSystemMediaTransportControlsSession playing = null, paused = null;
            foreach (var s in _manager.GetSessions())
            {
                var st = Status(s);
                if (st != GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing &&
                    st != GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused) continue;
                bool target = Preferred.IsMatch(s.SourceAppUserModelId ?? "");
                if (st == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)
                {
                    if (target) return s;
                    if (playing == null) playing = s;
                }
                else if (target && paused == null) paused = s;
            }
            if (playing != null || paused != null) return playing ?? paused;
            var current = _manager.GetCurrentSession();
            var cst = Status(current);
            return cst == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing ||
                   cst == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused ? current : null;
        }

        private static GlobalSystemMediaTransportControlsSessionPlaybackStatus Status(GlobalSystemMediaTransportControlsSession s)
        {
            var info = s == null ? null : s.GetPlaybackInfo();
            return info == null ? GlobalSystemMediaTransportControlsSessionPlaybackStatus.Closed : info.PlaybackStatus;
        }

        private static async Task<BitmapSource> ThumbnailAsync(IRandomAccessStreamReference reference)
        {
            try
            {
                using (IRandomAccessStreamWithContentType stream = await Await(reference.OpenReadAsync()).ConfigureAwait(false))
                {
                    if (stream == null || stream.Size == 0 || stream.Size > 10 * 1024 * 1024) return null;
                    using (Stream input = stream.AsStreamForRead())
                    using (var ms = new MemoryStream())
                    using (var cts = new CancellationTokenSource(3000))
                    {
                        await input.CopyToAsync(ms, 65536, cts.Token).ConfigureAwait(false);
                        return AlbumArt.Decode(ms.ToArray());
                    }
                }
            }
            catch (Exception ex) { Log.Once("Media.Thumbnail", ex); return null; }
        }

        private static async Task<T> Await<T>(IAsyncOperation<T> op)
        {
            if (op == null) return default(T);
            using (var cts = new CancellationTokenSource(OpTimeout))
            {
                try { return await op.AsTask(cts.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) { return default(T); }
            }
        }
    }
}
