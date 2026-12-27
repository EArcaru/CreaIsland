using System;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using CreaIsland.Services;

namespace CreaIsland.UI
{
    /// <summary>Seccion multimedia: pista, caratula, progreso, controles y bucle.</summary>
    internal sealed partial class IslandController
    {
        private readonly IMediaService _media;
        private readonly AlbumArt _art = new AlbumArt();
        private FrameworkElement _compactMedia, _mediaSection, _seekRow, _seekTrack, _artFallback, _detailPlatBox;
        private ScaleTransform _mediaScale;
        private Border _seekBar, _platBadge, _sourceBadge;
        private Path _platPath, _detailPlatPath;
        private TextBlock _posText, _durText, _cTitle, _cArtist, _dTitle, _dSub, _sourceText;
        private Image _artImage;
        private Button _btnPlay, _btnLoop;

        private MediaSnapshot _snap = MediaSnapshot.Empty;
        private bool _mediaVisible, _mediaBusy;
        private int _loop; // 0 = apagado, 1 = una vez, 2 = dos veces, 3 = infinito
        private DateTime _lastLoopSeek = DateTime.MinValue;

        private void WireMediaEvents()
        {
            _compactMedia = Find<FrameworkElement>("CompactMediaSection");
            _mediaScale = Find<ScaleTransform>("CompactMediaScale");
            _mediaSection = Find<FrameworkElement>("DetailMediaSection");
            _seekRow = Find<FrameworkElement>("DetailSeekRow");
            _seekTrack = Find<FrameworkElement>("DetailSeekTrack");
            _seekBar = Find<Border>("DetailSeekBar");
            _posText = Find<TextBlock>("DetailPosText");
            _durText = Find<TextBlock>("DetailDurText");
            _artImage = Find<Image>("ArtImage");
            _artFallback = Find<FrameworkElement>("ArtFallback");
            _platBadge = Find<Border>("CompactPlatformBadge");
            _platPath = Find<Path>("CompactPlatformPath");
            _detailPlatBox = Find<FrameworkElement>("DetailPlatformIconBox");
            _detailPlatPath = Find<Path>("DetailPlatformPath");
            _sourceBadge = Find<Border>("DetailSourceBadgeBorder");
            _sourceText = Find<TextBlock>("DetailSourceBadge");
            _cTitle = Find<TextBlock>("CompactTitle");
            _cArtist = Find<TextBlock>("CompactArtist");
            _dTitle = Find<TextBlock>("DetailTitle");
            _dSub = Find<TextBlock>("DetailSub");
            _btnPlay = Find<Button>("BtnPlay");
            _btnLoop = Find<Button>("BtnLoop");

            _btnPlay.Click += (s, e) => Command(_media.ToggleAsync);
            Find<Button>("BtnNext").Click += (s, e) => Command(_media.NextAsync);
            Find<Button>("BtnPrev").Click += (s, e) => Command(_media.PreviousAsync);
            _tray.PlayPause += () => Command(_media.ToggleAsync);
            _tray.Next += () => Command(_media.NextAsync);
            _tray.Previous += () => Command(_media.PreviousAsync);
            _btnLoop.Click += (s, e) => SetLoop((_loop + 1) % 4, true);
            _seekTrack.MouseLeftButtonDown += OnSeekClick;
        }

        private async void Command(Func<Task> action)
        {
            await action();
            RefreshMedia();
        }

        private async void RefreshMedia()
        {
            if (_mediaBusy) return;
            _mediaBusy = true;
            try
            {
                // En segundo plano: Windows y el reproductor pueden tardar en responder.
                MediaSnapshot snap = await Task.Run(() => _media.ReadAsync(_art.Cached));
                if (_disposed) return;
                if (snap.Thumb != null) _art.Store(snap.TrackKey, snap.Thumb);
                ShowMedia(snap);
                if (_config.OnlineArt && snap.HasSession && snap.Thumb == null) LookupArt(snap);
            }
            catch (Exception ex) { Log.Once("Refresh.Media", ex); }
            finally { _mediaBusy = false; }
        }

        private async void LookupArt(MediaSnapshot snap)
        {
            var img = await _art.LookupAsync(snap);
            if (img != null && snap.TrackKey == _snap.TrackKey && !_disposed) SetArt(img);
        }

        private void SetArt(ImageSource img)
        {
            _artImage.Source = img;
            _artFallback.Visibility = Show(img == null);
        }

        private void ShowMedia(MediaSnapshot snap)
        {
            MediaSnapshot old = _snap;
            _snap = snap;
            SetMediaVisible(snap.HasSession, false);
            ShowSeek(snap);
            RunLoop(snap, old);

            bool sameTrack = snap.TrackKey == old.TrackKey;
            if (!sameTrack && old.HasSession && _loop != 0) SetLoop(0, true);
            if (!sameTrack || (snap.Thumb != null && _artImage.Source != snap.Thumb)) SetArt(snap.Thumb);

            Palette.Platform p = Palette.For(snap.Source);
            // Spotify en pausa usa la insignia neutra, igual que antes; el icono se mantiene.
            Palette.Platform badge = snap.Source == "Spotify" && !snap.IsPlaying ? Palette.Neutral : p;
            _sourceBadge.Background = badge.Back;
            _sourceBadge.BorderBrush = badge.Border;
            _sourceText.Foreground = badge.Fore;
            _platBadge.Visibility = _detailPlatBox.Visibility = Show(p.Icon != null);
            _platBadge.BorderBrush = p.Border;
            DrawIcon(_platPath, p, 2.6);
            DrawIcon(_detailPlatPath, p, 2.5);

            if (!snap.HasSession)
            {
                _cTitle.Text = "Sin reproduccion";
                _cArtist.Text = "Spotify / YouTube Music";
                _dTitle.Text = "Sin reproduccion activa";
                _dSub.Text = "Abre Spotify o YouTube Music en Edge/Chrome";
                _sourceText.Text = "EN ESPERA";
                _tray.SetTrack(null, null, false);
                return;
            }
            _btnPlay.Content = snap.IsPlaying ? "\u23F8" : "\u25B6";
            _cTitle.Text = _dTitle.Text = snap.Title;
            _cArtist.Text = snap.Artist;
            _dSub.Text = snap.Album.Length > 0 ? snap.Artist + " \u2022 " + snap.Album : snap.Artist;
            _sourceText.Text = snap.Source.ToUpperInvariant() + " \u2022 " + (snap.IsPlaying ? "PLAY" : "PAUSA");
            if (!sameTrack || snap.IsPlaying != old.IsPlaying) _tray.SetTrack(snap.Title, snap.Artist, snap.IsPlaying);
        }

        private static void DrawIcon(Path path, Palette.Platform p, double stroke)
        {
            path.Data = p.Icon;
            path.Fill = p.Outline ? Brushes.Transparent : p.Fore;
            path.Stroke = p.Outline ? p.Fore : Brushes.Transparent;
            path.StrokeThickness = p.Outline ? stroke : 0;
        }

        private void SetMediaVisible(bool visible, bool immediate)
        {
            if (_mediaVisible == visible && !immediate) return;
            _mediaVisible = visible;
            _mediaSection.Visibility = Show(visible);
            if (visible) _compactMedia.Visibility = Visibility.Visible;
            double to = visible ? 1.0 : 0.0;
            if (immediate)
            {
                _mediaScale.ScaleX = to;
                _compactMedia.Opacity = to;
                _compactMedia.Visibility = Show(visible);
            }
            else
            {
                var ease = new CubicEase { EasingMode = visible ? EasingMode.EaseOut : EasingMode.EaseIn };
                DoubleAnimation sc = Anim(to, visible ? 220 : 180, ease);
                sc.Completed += (s, e) => { if (!_mediaVisible) _compactMedia.Visibility = Visibility.Collapsed; };
                _mediaScale.BeginAnimation(ScaleTransform.ScaleXProperty, sc);
                _compactMedia.BeginAnimation(UIElement.OpacityProperty, Anim(to, visible ? 180 : 140, ease));
            }
            UpdateExpandedHeight();
        }

        // ------------------------------------------------------------ Progreso

        private void ShowSeek(MediaSnapshot s)
        {
            _seekRow.Visibility = Show(s.HasTimeline);
            if (s.HasTimeline) PaintSeek(s.PosTicks - s.StartTicks, s.EndTicks - s.StartTicks);
            UpdateExpandedHeight();
        }

        private void PaintSeek(long pos, long duration)
        {
            double w = _seekTrack.ActualWidth > 20 ? _seekTrack.ActualWidth : 250.0;
            _seekBar.Width = Math.Round(w * Math.Max(0.0, Math.Min(1.0, (double)pos / duration)));
            _posText.Text = Time(pos);
            _durText.Text = Time(duration);
        }

        internal static string Time(long ticks)
        {
            TimeSpan t = TimeSpan.FromTicks(Math.Max(0, ticks));
            return t.TotalHours >= 1
                ? (int)t.TotalHours + ":" + t.Minutes.ToString("00") + ":" + t.Seconds.ToString("00")
                : (int)t.TotalMinutes + ":" + t.Seconds.ToString("00");
        }

        private void OnSeekClick(object sender, MouseButtonEventArgs e)
        {
            e.Handled = true;
            if (!_snap.HasTimeline || _seekTrack.ActualWidth <= 0) return;
            double ratio = Math.Max(0.0, Math.Min(1.0, e.GetPosition(_seekTrack).X / _seekTrack.ActualWidth));
            long duration = _snap.EndTicks - _snap.StartTicks;
            long pos = (long)(duration * ratio);
            PaintSeek(pos, duration);
            long target = _snap.StartTicks + pos;
            Command(() => _media.SeekAsync(target));
        }

        // ------------------------------------------------------------ Bucle

        private void SetLoop(int mode, bool native)
        {
            _loop = mode;
            _lastLoopSeek = DateTime.MinValue;
            if (native) Command(() => _media.SetRepeatAsync(mode == 3));
            bool on = mode > 0;
            _btnLoop.Foreground = on ? Palette.LoopOn : Palette.LoopOff;
            _btnLoop.Background = on ? Palette.LoopOnBack : Brushes.Transparent;
            _btnLoop.Content = mode == 3 ? "\U0001F501 \u221E" : on ? "\U0001F502 " + mode : "\U0001F501";
            _btnLoop.ToolTip = "Bucle: " + (mode == 3 ? "Infinito" : mode == 2 ? "Repetir 2 veces" : on ? "Repetir 1 vez" : "Apagado");
        }

        // Al llegar al final vuelve al inicio; tambien respalda el modo infinito si el reproductor no lo soporta.
        private void RunLoop(MediaSnapshot s, MediaSnapshot old)
        {
            if (_loop == 0 || !s.IsPlaying || !s.HasTimeline || s.TrackKey != old.TrackKey) return;
            if (s.EndTicks - s.StartTicks <= TimeSpan.FromSeconds(4).Ticks) return;
            if (TimeSpan.FromTicks(s.EndTicks - s.PosTicks).TotalSeconds > 1.5) return;
            if ((DateTime.UtcNow - _lastLoopSeek).TotalSeconds < 3.5) return;
            if (_loop < 3) SetLoop(_loop - 1, false);
            _lastLoopSeek = DateTime.UtcNow;
            long start = s.StartTicks;
            Command(() => _media.SeekAsync(start));
        }
    }
}
