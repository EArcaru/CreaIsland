using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Text;
using Microsoft.Win32;

namespace CreaIsland.UI
{
    /// <summary>Color medio de la franja superior central del fondo de pantalla (donde vive la isla).</summary>
    internal sealed class WallpaperTint
    {
        private string _signature = "";

        /// <summary>Devuelve {r, g, b} solo si el fondo cambio; si no, null.</summary>
        public double[] ReadIfChanged()
        {
            string path = CurrentWallpaper();
            if (path.Length == 0) return null;
            var fi = new FileInfo(path);
            string sig = fi.FullName + "|" + fi.LastWriteTimeUtc.Ticks + "|" + fi.Length;
            if (sig == _signature) return null;
            _signature = sig;

            using (var ms = new MemoryStream(File.ReadAllBytes(path)))
            using (Image img = Image.FromStream(ms, false, false))
            using (var bmp = new Bitmap(160, 90))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.InterpolationMode = InterpolationMode.Bilinear;
                    g.DrawImage(img, 0, 0, 160, 90);
                }
                double r = 0, gr = 0, b = 0, total = 0;
                for (int y = 0; y <= 12; y += 2)
                {
                    for (int x = 48; x <= 112; x += 3)
                    {
                        Color c = bmp.GetPixel(x, y);
                        // Los pixeles saturados pesan un poco mas: definen el tinte real.
                        double w = 1.0 + (Math.Max(c.R, Math.Max(c.G, c.B)) - Math.Min(c.R, Math.Min(c.G, c.B))) / 255.0;
                        r += c.R * w; gr += c.G * w; b += c.B * w; total += w;
                    }
                }
                return new[] { r / total, gr / total, b / total };
            }
        }

        private static string CurrentWallpaper()
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
            {
                if (k != null)
                {
                    string wp = k.GetValue("WallPaper") as string;
                    if (!string.IsNullOrEmpty(wp) && File.Exists(wp)) return wp;
                    var cache = k.GetValue("TranscodedImageCache") as byte[];
                    if (cache != null && cache.Length > 26)
                    {
                        string p = Encoding.Unicode.GetString(cache, 24, cache.Length - 24);
                        int end = p.IndexOf('\0');
                        if (end > 0) p = p.Substring(0, end);
                        if (end != 0 && p.IndexOfAny(Path.GetInvalidPathChars()) < 0 && File.Exists(p)) return p;
                    }
                }
            }
            string fallback = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");
            return File.Exists(fallback) ? fallback : "";
        }
    }
}
