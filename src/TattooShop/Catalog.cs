using System;
using System.Collections.Generic;
using System.Globalization;
using static CitizenFX.Core.Native.API;

namespace TattooShop
{
    /// <summary>One tattoo, as Rockstar's menu lists it for one body (tools/tattoo/build.py).</summary>
    public class Tattoo
    {
        public string Key;          // "collection:preset" (unsigned hashes)
        public string Sex;          // m / f
        public int Row;             // their zone row (0-8)
        public int Order;           // their order within the row (newest first)
        public string Label;        // the game's text label
        public int Price;
        public string Group;        // their overlap group (TG_...)
        public bool Upgrade, Dlc;   // feed their overlap rule (see Catalog.Hides)
        public string Camera;       // the side their camera turns to: front, back, left, right, none
        public string Arm;          // their arm pose for it: left, right, -
    }

    public class Shop
    {
        public int Id;
        public string Name, Banner;
        public float BrowseX, BrowseY, BrowseZ, BrowseHeading;
    }

    /// <summary>pd_tattoo/data/*.tsv.</summary>
    public static class Catalog
    {
        public static string Version;
        public static readonly Dictionary<string, Tattoo> Tattoos = new Dictionary<string, Tattoo>();
        public static readonly Dictionary<int, Shop> Shops = new Dictionary<int, Shop>();
        public static readonly Dictionary<int, string> RowLabels = new Dictionary<int, string>();
        public static readonly Dictionary<string, string> Labels = new Dictionary<string, string>();
        private static readonly Dictionary<string, HashSet<string>> overlaps = new Dictionary<string, HashSet<string>>();
        public static int Fee;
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
                    Shops[I(f[1])] = new Shop { Id = I(f[1]), Name = f[4], Banner = f[5], BrowseX = F(f[26]), BrowseY = F(f[27]),
                                                BrowseZ = F(f[28]), BrowseHeading = F(f[29]) };
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/tattoos.tsv")))
            {
                if (f[0] != "tattoo") continue;
                Tattoos[f[1]] = new Tattoo
                {
                    Key = f[1], Sex = f[2], Row = I(f[3]), Order = I(f[4]), Label = f[5], Price = I(f[8]), Group = f[9],
                    Upgrade = f[10] == "1", Dlc = f[11] == "1", Camera = f[12], Arm = f[13],
                };
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/overlap.tsv")))
            {
                if (f[0] == "overlap") overlaps[f[1]] = new HashSet<string>(f[2].Split(','));
                else if (f[0] == "fee") Fee = I(f[1]);
                else if (f[0] == "menu") RowLabels[I(f[1])] = f[2];
            }
            foreach (var f in Lines(LoadResourceFile(resource, "data/labels.tsv")))
                if (f[0] == "label" && f.Length > 2) Labels[f[1]] = f[2];
            Loaded = true;
        }

        private static bool Overlap(Tattoo worn, Tattoo shown)
        {
            HashSet<string> set;
            return overlaps.TryGetValue(worn.Group, out set) && set.Contains(shown.Group);
        }

        /// <summary>Their ADD_TATTOOS_NO_OVERLAP while trying one on: a worn tattoo whose place overlaps the
        /// one shown is hidden.</summary>
        /// <summary>The Interaction Menu's Safe Tattoos (ours): off, nothing hides or takes off anything.</summary>
        public static bool Safe = true;

        public static bool Hides(Tattoo shown, Tattoo worn) =>
            Safe && worn != shown && Overlap(worn, shown) && (!worn.Dlc || worn.Upgrade);

        /// <summary>Their purchase: these worn tattoos come off (REMOVE_TATTOOS_IN_SAME_UPGRADE_GROUP too).
        /// The server works it out the same way (shared/data.lua).</summary>
        public static bool Removes(Tattoo bought, Tattoo worn) =>
            Safe && worn != bought && Overlap(worn, bought) && (bought.Upgrade || !worn.Dlc || worn.Upgrade);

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

        /// <summary>The game's text for a label (their text block is loaded while browsing), else our copy.</summary>
        public static string Text(string label, string number = null)
        {
            if (string.IsNullOrEmpty(label) || label == "-") return "";
            string text = DoesTextLabelExist(label) ? GetLabelText(label) : null;
            if (string.IsNullOrEmpty(text) || text == "NULL")
            {
                string kept;
                text = Labels.TryGetValue(label, out kept) && !string.IsNullOrEmpty(kept) ? kept : label;
            }
            if (number != null)
            {
                int at = text.IndexOf("~1~", StringComparison.Ordinal);
                if (at >= 0) text = text.Substring(0, at) + number + text.Substring(at + 3);
            }
            return text.Replace("~s~", "");
        }
    }
}
