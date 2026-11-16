using System;
using System.Collections.Generic;
using System.Globalization;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>One row of a page of Rockstar's car mod menu, as tools/carmod/crawl.py walked it.</summary>
    public class Row
    {
        public string Page;
        public int Index;
        public string Label;       // the game's text label (their row text)
        public string Right;       // the right-hand label their menu drew (ITEM_COST, ITEM_FREE...), or null
        public List<string> Numbers = new List<string>(); // the numbers their label is filled in with (~1~)
        public int Price;          // what their menu charged when the row was bought (0: nothing to buy)
        public string Opens;       // the page this row opens, or null
        public bool Locked;
        public float CamAngle, CamZ;
        public string Cam;         // their camera side for this row (MOD_CAM_FRONT, _REAR...), or null
        public Dictionary<string, int[]> Effect = new Dictionary<string, int[]>(); // key -> values (see build.py)
        public string EffectText;
        public string Upgrade;     // Benny's: the custom model this row turns the car into (effect up=<model>)
        public string Pose;        // what their code does to the car while this row is highlighted, or null: the page's
    }

    public class Page
    {
        public string Id, Menu, Title, Cam;
        public int Control, Group;
        public float Angle, Z, Radius, MinZ, MaxZ;
        public float LookX, LookY, LookZ;
        public string Pose;        // doors=4,5 raise=2:0.5 scenes=A,B: what their code does to the car on this page, or null
        public List<Row> Rows = new List<Row>();
    }

    /// <summary>pd_carmod/data/menus.tsv (Los Santos Customs), menus_bennys.tsv (Benny's) and labels.tsv
    /// (written by tools/carmod/build.py). Pages both kinds of shop have are one page (same id).</summary>
    public static class Catalog
    {
        public static string Version;
        public static readonly Dictionary<string, string> CarRoots = new Dictionary<string, string>();
        public static readonly Dictionary<string, Page> Pages = new Dictionary<string, Page>();
        public static readonly Dictionary<string, string> Labels = new Dictionary<string, string>();
        /// <summary>The shop's neon colours (the rows of their neon colour page), as "r,g,b".</summary>
        public static readonly HashSet<string> NeonColours = new HashSet<string>();
        public static bool Loaded;

        /// <summary>Their neon colour page (it only opens on a car with a neon kit: CMOD_NOKIT).</summary>
        public static bool IsNeonColourPage(Page page) => page.Menu == "CMM_LIGHTS_NEON" && page.Control == 2;

        private static float F(string s) => float.Parse(s, CultureInfo.InvariantCulture);
        private static int I(string s) => int.Parse(s, CultureInfo.InvariantCulture);
        private static string Opt(string s) => s == "-" ? null : s;

        public static void Load()
        {
            if (Loaded) return;
            string resource = GetCurrentResourceName();
            var filled = new HashSet<string>();      // pages already read from the other file
            foreach (var file in new[] { "data/menus.tsv", "data/menus_bennys.tsv" })
            {
                var fresh = new HashSet<string>();
                foreach (var f in Lines(LoadResourceFile(resource, file)))
                {
                    switch (f[0])
                    {
                        case "version": Version = f[1]; break;
                        case "car": if (f[2] != "-") CarRoots[f[1]] = f[2]; break;
                        case "page":
                            if (Pages.ContainsKey(f[1])) break;
                            Pages[f[1]] = new Page
                            {
                                Id = f[1], Menu = f[2], Control = I(f[3]), Group = I(f[4]), Title = f[5], Cam = f[6],
                                Angle = F(f[7]), Z = F(f[8]), Radius = F(f[9]), MinZ = F(f[10]), MaxZ = F(f[11]),
                                LookX = F(f[12]), LookY = F(f[13]), LookZ = F(f[14]), Pose = f.Length > 15 ? Opt(f[15]) : null,
                            };
                            fresh.Add(f[1]);
                            break;
                        case "row":
                            Page page;
                            if (!fresh.Contains(f[1]) || !Pages.TryGetValue(f[1], out page)) break;
                            var row = new Row
                            {
                                Page = f[1], Index = I(f[2]), Label = f[3], Right = Opt(f[4]), Price = I(f[6]), Opens = Opt(f[7]),
                                Locked = f[8] == "1", CamAngle = F(f[9]), CamZ = F(f[10]), EffectText = f[11],
                            };
                            if (f[5] != "-") row.Numbers.AddRange(f[5].Split(','));
                            if (f.Length > 12) row.Cam = Opt(f[12]);
                            if (f.Length > 13 && f[13] != "=") row.Pose = Opt(f[13]) ?? "";
                            if (f[11].StartsWith("up=")) row.Upgrade = f[11].Substring(3);
                            else row.Effect = ParseEffect(f[11]);
                            page.Rows.Add(row);
                            break;
                    }
                }
            }
            foreach (var page in Pages.Values)
            {
                if (!IsNeonColourPage(page)) continue;
                foreach (var row in page.Rows)
                {
                    int[] colour;
                    if (row.Effect.TryGetValue("nc", out colour)) NeonColours.Add(string.Join(",", colour));
                }
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/labels.tsv")))
                if (f[0] == "label" && f.Length > 2) Labels[f[1]] = f[2];
            Loaded = true;
        }

        public static Dictionary<string, int[]> ParseEffect(string text)
        {
            var effect = new Dictionary<string, int[]>();
            if (string.IsNullOrEmpty(text) || text == "-") return effect;
            foreach (var part in text.Split(' '))
            {
                int eq = part.IndexOf('=');
                if (eq <= 0) continue;
                string key = part.Substring(0, eq), value = part.Substring(eq + 1);
                if (value == "-") { effect[key] = new int[0]; continue; }
                var bits = value.Split(',');
                var numbers = new int[bits.Length];
                for (int i = 0; i < bits.Length; i++) numbers[i] = I(bits[i]);
                effect[key] = numbers;
            }
            return effect;
        }

        // A list, not an iterator: FiveM's script sandbox refuses `yield return`.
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

        /// <summary>The game's text for a label (their menu's own words), else the English the build kept.</summary>
        public static string Text(string label, IList<string> numbers = null)
        {
            if (string.IsNullOrEmpty(label) || label == "-") return "";
            string text = DoesTextLabelExist(label) ? GetLabelText(label) : null;
            if (string.IsNullOrEmpty(text) || text == "NULL")
            {
                string kept;
                text = Labels.TryGetValue(label, out kept) && !string.IsNullOrEmpty(kept) ? kept : label;
            }
            if (numbers != null)
            {
                foreach (var n in numbers)
                {
                    int at = text.IndexOf("~1~", StringComparison.Ordinal);
                    if (at < 0) break;
                    text = text.Substring(0, at) + n + text.Substring(at + 3);
                }
            }
            return text.Replace("~s~", "");
        }
    }
}
