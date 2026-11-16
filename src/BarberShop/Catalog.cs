using System;
using System.Collections.Generic;
using System.Globalization;
using static CitizenFX.Core.Native.API;

namespace BarberShop
{
    /// <summary>One of their menus (HAIRDO_MENU_ENUM): HME_NGMP_HAIR, HME_NGMP_MAKEUP_EYE...</summary>
    public class MenuDef
    {
        public string Name, Title, Option, Parent;
        public int Order;
    }

    /// <summary>One row of their menu for one body (tools/barber/build.py).</summary>
    public class Row
    {
        public string Sex, Menu, Label, Kind;   // kind: hair, overlay, eyes
        public int Option;                       // their option number
        public int A, B;                         // hair: drawable/texture; overlay: slot/index; eyes: colour
        public float Blend;
        public int Price;
        public int Colour;                       // their colour bar: 0 none, 1 colour, 2 colour and highlight
        public bool Opacity;                     // their opacity bar
        public int Ramp;                         // 1 hair colours, 2 makeup colours, 0 none
    }

    public class Shop
    {
        public int Id;
        public bool Salon;
        public string Name, Banner;
        public float LookX, LookY, LookZ, CamHeading, OffX, OffY, OffZ;
    }

    /// <summary>pd_barber/data/*.tsv.</summary>
    public static class Catalog
    {
        public static string Version;
        public static readonly Dictionary<int, Shop> Shops = new Dictionary<int, Shop>();
        public static readonly List<MenuDef> Menus = new List<MenuDef>();
        public static readonly Dictionary<string, Dictionary<string, List<Row>>> Rows = new Dictionary<string, Dictionary<string, List<Row>>>();
        public static readonly Dictionary<string, Dictionary<string, List<int>>> Palettes = new Dictionary<string, Dictionary<string, List<int>>>();
        public static readonly Dictionary<int, int[]> HairRgb = new Dictionary<int, int[]>();
        public static readonly Dictionary<int, int[]> MakeupRgb = new Dictionary<int, int[]>();
        public static readonly Dictionary<int, int> Highlight = new Dictionary<int, int>();
        public static readonly Dictionary<string, string> Labels = new Dictionary<string, string>();
        public static bool Loaded;

        private static float F(string s) => float.Parse(s, CultureInfo.InvariantCulture);
        private static int I(string s) => int.Parse(s, CultureInfo.InvariantCulture);

        public static void Load()
        {
            if (Loaded) return;
            string resource = GetCurrentResourceName();
            foreach (var f in Lines(LoadResourceFile(resource, "data/shops.tsv")))
            {
                if (f[0] == "version") Version = f[1];
                else if (f[0] == "shop")
                    Shops[I(f[1])] = new Shop
                    {
                        Id = I(f[1]), Salon = f[4] == "1", Name = f[5], Banner = f[6],
                        LookX = F(f[37]), LookY = F(f[38]), LookZ = F(f[39]), CamHeading = F(f[40]),
                        OffX = F(f[41]), OffY = F(f[42]), OffZ = F(f[43]),
                    };
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/menus.tsv")))
            {
                if (f[0] == "menu")
                    Menus.Add(new MenuDef { Name = f[1], Title = f[2], Option = f[3], Parent = f[4] == "-" ? null : f[4], Order = I(f[5]) });
                else if (f[0] == "row")
                {
                    var r = new Row
                    {
                        Sex = f[1], Menu = f[2], Option = I(f[3]), Label = f[4], Kind = f[5], A = I(f[6]), B = I(f[7]),
                        Blend = F(f[8]), Price = I(f[9]), Colour = I(f[10]), Opacity = f[11] == "1", Ramp = I(f[12]),
                    };
                    List<Row> list = For(Rows, r.Sex, r.Menu);
                    list.Add(r);
                }
                else if (f[0] == "palette")
                {
                    var list = For(Palettes, f[1], f[2]);
                    foreach (var t in f[3].Split(',')) list.Add(I(t));
                }
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/looks.tsv")))
            {
                if (f[0] == "hairrgb") HairRgb[I(f[1])] = new[] { I(f[2]), I(f[3]), I(f[4]) };
                else if (f[0] == "makeuprgb") MakeupRgb[I(f[1])] = new[] { I(f[2]), I(f[3]), I(f[4]) };
                else if (f[0] == "highlight") Highlight[I(f[1])] = I(f[2]);
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/labels.tsv")))
                if (f[0] == "label" && f.Length > 2) Labels[f[1]] = f[2];
            Loaded = true;
        }

        private static List<T> For<T>(Dictionary<string, Dictionary<string, List<T>>> table, string sex, string menu)
        {
            Dictionary<string, List<T>> bySex;
            if (!table.TryGetValue(sex, out bySex)) table[sex] = bySex = new Dictionary<string, List<T>>();
            List<T> list;
            if (!bySex.TryGetValue(menu, out list)) bySex[menu] = list = new List<T>();
            return list;
        }

        public static List<Row> RowsOf(string sex, string menu)
        {
            Dictionary<string, List<Row>> bySex;
            List<Row> list;
            return Rows.TryGetValue(sex, out bySex) && bySex.TryGetValue(menu, out list) ? list : new List<Row>();
        }

        public static List<int> PaletteOf(string sex, string menu)
        {
            Dictionary<string, List<int>> bySex;
            List<int> list;
            return Palettes.TryGetValue(sex, out bySex) && bySex.TryGetValue(menu, out list) ? list : new List<int>();
        }

        private static List<string[]> Lines(string text)
        {
            var lines = new List<string[]>();
            if (string.IsNullOrEmpty(text)) return lines;
            foreach (var line in text.Split('\n'))
            {
                var trimmed = line.TrimEnd('\r');
                if (trimmed.Length > 0) lines.Add(trimmed.Split('\t'));
            }
            return lines;
        }

        /// <summary>The game's text for a label (their text block is loaded in the chair), else our copy;
        /// ~1~ placeholders filled in order.</summary>
        public static string Text(string label, params string[] numbers)
        {
            if (string.IsNullOrEmpty(label) || label == "-") return "";
            string text = DoesTextLabelExist(label) ? GetLabelText(label) : null;
            if (string.IsNullOrEmpty(text) || text == "NULL")
            {
                string kept;
                text = Labels.TryGetValue(label, out kept) && !string.IsNullOrEmpty(kept) ? kept : label;
            }
            foreach (var number in numbers)
            {
                int at = text.IndexOf("~1~", StringComparison.Ordinal);
                if (at >= 0) text = text.Substring(0, at) + number + text.Substring(at + 3);
            }
            return text.Replace("~s~", "");
        }
    }
}
