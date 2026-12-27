using System;
using System.Collections.Generic;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace CreaIsland.UI
{
    /// <summary>Colores e iconos vectoriales compartidos.</summary>
    internal static class Palette
    {
        public static readonly Brush Normal = B("#D4D4D8"), NormalBorder = B("#18FFFFFF");
        public static readonly Brush Text = B("#F8FAFC"), Muted = B("#A1A1AA");
        public static readonly Brush Amber = B("#F59E0B"), AmberBorder = B("#4DF59E0B");
        public static readonly Brush Red = B("#EF4444"), RedBorder = B("#4DEF4444");
        public static readonly Brush Track = B("#1FFFFFFF");
        public static readonly Brush LoopOff = B("#71717A"), LoopOn = B("#4B89FF"), LoopOnBack = B("#24008599");
        public static readonly FontFamily SmallFont = new FontFamily("Segoe UI Variable Small, Segoe UI");
        public static readonly Brush EnergyHigh = Gradient(Color.FromRgb(0x38, 0xBD, 0xF8), Color.FromRgb(0x34, 0xD3, 0x99)),
            ClaudeHigh = Gradient(Color.FromRgb(0xC9, 0x5F, 0x3F), Color.FromRgb(0xF0, 0xA0, 0x7C)); // terracota de Claude

        /// <summary>Barras de cuota: color del servicio &gt;30%, ambar 15-30%, rojo &lt;15%.</summary>
        public static Brush Energy(int remaining, Brush high) { return remaining < 15 ? Red : remaining <= 30 ? Amber : high; }

        public static readonly Geometry PlayIcon = G("M 4.9,3 L 4.9,13 L 13,8 Z"), PauseIcon = G("M 3.7,3.2 L 6.3,3.2 L 6.3,12.8 L 3.7,12.8 Z M 9.7,3.2 L 12.3,3.2 L 12.3,12.8 L 9.7,12.8 Z");
        private static readonly Color DefaultAccent = Color.FromRgb(0xE4, 0xE4, 0xE7);

        /// <summary>Color dominante de la caratula, aclarado para que se lea sobre negro. Gris claro si no hay color.</summary>
        public static Color Accent(BitmapSource image)
        {
            if (image == null) return DefaultAccent;
            var src = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
            int stride = src.PixelWidth * 4;
            var px = new byte[stride * src.PixelHeight];
            src.CopyPixels(px, stride, 0);
            return Accent(px);
        }

        internal static Color Accent(byte[] bgra)
        {
            double r = 0, g = 0, b = 0, total = 0;
            for (int i = 0; i + 3 < bgra.Length; i += 16) // uno de cada 4 pixeles basta
            {
                double max = Math.Max(bgra[i], Math.Max(bgra[i + 1], bgra[i + 2]));
                double min = Math.Min(bgra[i], Math.Min(bgra[i + 1], bgra[i + 2]));
                double w = (max - min) * (max - min) * bgra[i + 3]; // manda lo saturado, no el fondo gris
                b += bgra[i] * w; g += bgra[i + 1] * w; r += bgra[i + 2] * w; total += w;
            }
            if (total < 200.0 * 255 * (bgra.Length / 16)) return DefaultAccent; // practicamente en blanco y negro
            r /= total; g /= total; b /= total;
            double scale = 235.0 / Math.Max(1, Math.Max(r, Math.Max(g, b)));
            r *= scale; g *= scale; b *= scale;
            double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            double mix = lum >= 130 ? 0 : (130 - lum) / (255 - lum);
            return Color.FromRgb((byte)(r + (255 - r) * mix), (byte)(g + (255 - g) * mix), (byte)(b + (255 - b) * mix));
        }

        private static Geometry G(string data)
        {
            Geometry g = Geometry.Parse(data);
            g.Freeze();
            return g;
        }

        internal sealed class Platform
        {
            public Brush Back, Border, Fore;
            public Geometry Icon;
            public bool Outline;
        }

        public static readonly Platform Neutral = new Platform { Back = B("#CC121215"), Border = B("#1FFFFFFF"), Fore = B("#9CA3AF") };

        private static readonly Dictionary<string, Platform> Platforms = CreatePlatforms();

        public static Platform For(string source)
        {
            Platform p;
            return Platforms.TryGetValue(source, out p) ? p : Neutral;
        }

        private static Dictionary<string, Platform> CreatePlatforms()
        {
            var youtube = P("#24EF4444", "#55EF4444", "#EF4444", "M 7,5 L 20,12 L 7,19 Z");
            var spotify = P("#1A1DB954", "#1DB954", "#1DB954", "M 4.5,9.0 C 9.5,7.2 15.2,7.6 19.8,10.0 M 5.8,13.4 C 9.9,12.1 14.5,12.4 18.2,14.4 M 7.2,17.5 C 10.4,16.6 13.8,16.9 16.7,18.3");
            spotify.Outline = true;
            return new Dictionary<string, Platform>
            {
                { "Spotify", spotify },
                { "YT Music", youtube },
                { "YouTube", youtube },
                { "Disney+", P("#1A1D6CE0", "#1D6CE0", "#1D6CE0", "M 2.5,15.5 C 7.2,6.2 16.8,5.2 21.8,11.6 C 17.0,8.2 8.8,9.2 4.3,16.6 Z M 12.2,12.8 L 13.2,15.6 L 16.0,16.6 L 13.2,17.6 L 12.2,20.4 L 11.2,17.6 L 8.4,16.6 L 11.2,15.6 Z") },
                { "Netflix", P("#1AE50914", "#E50914", "#E50914", "M 6,3 L 10.2,3 L 14,13.5 L 14,3 L 18,3 L 18,21 L 13.8,21 L 10,10.5 L 10,21 L 6,21 Z") },
                { "Twitch", P("#1A9146FF", "#9146FF", "#9146FF", "F0 M 5,3 L 21,3 L 21,15 L 16.5,19.5 L 12.5,19.5 L 9.5,22 L 9.5,19.5 L 5,19.5 Z M 8,6 L 8,16.5 L 11.5,16.5 L 11.5,18.5 L 13.5,16.5 L 18,16.5 L 18,6 Z M 11.2,8.5 L 13,8.5 L 13,13.2 L 11.2,13.2 Z M 15.2,8.5 L 17,8.5 L 17,13.2 L 15.2,13.2 Z") },
                { "Kick", P("#1A53FC18", "#53FC18", "#53FC18", "M 4.5,3 L 10.5,3 L 10.5,8.5 L 14.5,3 L 20,3 L 20,7.5 L 16,12 L 20,16.5 L 20,21 L 14.5,21 L 10.5,15.5 L 10.5,21 L 4.5,21 Z") },
            };
        }

        private static Platform P(string back, string border, string fore, string icon)
        {
            return new Platform { Back = B(back), Border = B(border), Fore = B(fore), Icon = G(icon) };
        }

        private static Brush Gradient(Color from, Color to)
        {
            var b = new LinearGradientBrush(from, to, 0.0);
            b.Freeze();
            return b;
        }

        private static Brush B(string hex)
        {
            var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
            b.Freeze();
            return b;
        }
    }
}
