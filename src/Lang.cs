using System.Globalization;
using System.Text.RegularExpressions;

namespace CreaIsland
{
    /// <summary>Textos en el idioma de Windows: español si esta en español e ingles en cualquier otro caso.</summary>
    internal static class Lang
    {
        public static bool Spanish = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "es";

        public static string T(string es, string en) { return Spanish ? es : en; }

        /// <summary>Resuelve las marcas @{español|ingles} del XAML.</summary>
        public static string Resolve(string xaml)
        {
            return Regex.Replace(xaml, @"@\{([^|}]*)\|([^}]*)\}", m => m.Groups[Spanish ? 1 : 2].Value);
        }
    }
}
