using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Web.Script.Serialization;

namespace CreaIsland
{
    /// <summary>Lectura tolerante de JSON: cualquier ruta ausente devuelve null / vacio.</summary>
    internal static class Json
    {
        public static object Parse(string text)
        {
            return new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 }.DeserializeObject(text);
        }

        public static object Get(object node, params string[] path)
        {
            foreach (string key in path)
            {
                var d = node as Dictionary<string, object>;
                if (d == null || !d.TryGetValue(key, out node)) return null;
            }
            return node;
        }

        public static IEnumerable<object> Items(object node)
        {
            var list = node as IEnumerable;
            if (list == null || node is string || node is Dictionary<string, object>) yield break;
            foreach (object o in list) yield return o;
        }

        public static string Str(object node, params string[] path)
        {
            return Convert.ToString(Get(node, path), CultureInfo.InvariantCulture) ?? "";
        }

        public static double? Num(object node, params string[] path)
        {
            object v = Get(node, path);
            if (v == null || v is bool) return null;
            double d;
            return double.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Float,
                CultureInfo.InvariantCulture, out d) ? d : (double?)null;
        }
    }
}
