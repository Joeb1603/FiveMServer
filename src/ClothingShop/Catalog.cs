using System;
using System.Collections.Generic;
using System.Globalization;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>One sellable colour of a garment (one row of data/catalog_&lt;sex&gt;.tsv).</summary>
    public class Item
    {
        public string Key;
        public bool IsProp;
        public int Slot, Drawable, Texture;
        public string Name, Menu, Group;
        public int Tier, Price, Flags;
        public int[] Torso, Decal, Under; // {drawable, texture} or null
        public Garment Garment;
    }

    /// <summary>All colours of one drawable: one menu row, left/right cycles the colours.</summary>
    public class Garment
    {
        public bool IsProp;
        public int Slot, Drawable;
        public string Menu, Group;
        public int Tier;
        public readonly List<Item> Items = new List<Item>();
    }

    public class Catalog
    {
        // Item.Flags bits (tools/clothing/build_catalog.py)
        public const int FlagStarter = 1, FlagBlocksChains = 2, FlagBlocksScarves = 4, FlagCoversWrists = 8;

        public string Sex, Version;
        public int Build;
        public readonly Dictionary<string, Item> ByKey = new Dictionary<string, Item>();
        public readonly List<Garment> Garments = new List<Garment>();
        private readonly Dictionary<long, Item> byPart = new Dictionary<long, Item>();

        // data/rules_<sex>.tsv: wrist class of each arms drawable, and which neck items are chains/scarves.
        public readonly Dictionary<int, string> ArmClass = new Dictionary<int, string>();
        private readonly Dictionary<long, string> neckKind = new Dictionary<long, string>();
        public int NeckNone;

        private static long PartKey(bool prop, int slot, int drawable, int texture) =>
            ((prop ? 100L : 0L) + slot) * 100000000L + drawable * 10000L + texture;

        /// <summary>The catalogue item for something the ped wears, or null (not sold, e.g. from vMenu).</summary>
        public Item Find(bool prop, int slot, int drawable, int texture)
        {
            Item item;
            return byPart.TryGetValue(PartKey(prop, slot, drawable, texture), out item) ? item : null;
        }

        /// <summary>"chain", "scarf" or "" for a neck item (component 7).</summary>
        public string NeckKind(int drawable, int texture)
        {
            string kind;
            return neckKind.TryGetValue(PartKey(false, 7, drawable, texture), out kind) ? kind : "";
        }

        private static readonly Dictionary<string, Catalog> cache = new Dictionary<string, Catalog>();

        /// <summary>The menus in shop order, and the groups inside each in display order.</summary>
        public static readonly string[] MenuOrder = { "Tops", "Pants", "Shoes", "Hats", "Glasses", "Accessories" };

        public static Catalog Get(string sex)
        {
            Catalog catalog;
            if (cache.TryGetValue(sex, out catalog)) return catalog;
            var text = LoadResourceFile(GetCurrentResourceName(), "data/catalog_" + sex + ".tsv");
            if (string.IsNullOrEmpty(text)) return null;
            catalog = Parse(sex, text);
            catalog.LoadRules(LoadResourceFile(GetCurrentResourceName(), "data/rules_" + sex + ".tsv") ?? "");
            cache[sex] = catalog;
            return catalog;
        }

        private static int[] Pair(string s)
        {
            if (string.IsNullOrEmpty(s)) return null;
            var parts = s.Split(':');
            return new[] { int.Parse(parts[0], CultureInfo.InvariantCulture), int.Parse(parts[1], CultureInfo.InvariantCulture) };
        }

        private static Catalog Parse(string sex, string text)
        {
            var catalog = new Catalog { Sex = sex };
            var garments = new Dictionary<string, Garment>();
            foreach (var raw in text.Split('\n'))
            {
                var line = raw.TrimEnd('\r');
                if (line.Length == 0) continue;
                if (line.StartsWith("#v1"))
                {
                    foreach (var part in line.Split(' '))
                    {
                        if (part.StartsWith("version=")) catalog.Version = part.Substring(8);
                        else if (part.StartsWith("build=")) catalog.Build = int.Parse(part.Substring(6), CultureInfo.InvariantCulture);
                    }
                    continue;
                }
                if (line[0] == '#') continue;

                // key kind slot drawable texture gxt name menu group tier price flags torso decal under collection localIndex
                var f = line.Split('\t');
                var item = new Item
                {
                    Key = f[0],
                    IsProp = f[1] == "p",
                    Slot = int.Parse(f[2], CultureInfo.InvariantCulture),
                    Drawable = int.Parse(f[3], CultureInfo.InvariantCulture),
                    Texture = int.Parse(f[4], CultureInfo.InvariantCulture),
                    Name = f[6],
                    Menu = f[7],
                    Group = f[8],
                    Tier = int.Parse(f[9], CultureInfo.InvariantCulture),
                    Price = int.Parse(f[10], CultureInfo.InvariantCulture),
                    Flags = int.Parse(f[11], CultureInfo.InvariantCulture),
                    Torso = Pair(f[12]),
                    Decal = Pair(f[13]),
                    Under = Pair(f[14]),
                };
                catalog.ByKey[item.Key] = item;
                catalog.byPart[PartKey(item.IsProp, item.Slot, item.Drawable, item.Texture)] = item;

                var gkey = f[1] + f[2] + "." + f[3];
                Garment garment;
                if (!garments.TryGetValue(gkey, out garment))
                {
                    garment = new Garment
                    {
                        IsProp = item.IsProp, Slot = item.Slot, Drawable = item.Drawable,
                        Menu = item.Menu, Group = item.Group, Tier = item.Tier,
                    };
                    garments[gkey] = garment;
                    catalog.Garments.Add(garment);
                }
                item.Garment = garment;
                garment.Items.Add(item);
            }
            foreach (var g in catalog.Garments) g.Items.Sort((a, b) => a.Texture.CompareTo(b.Texture));
            // Cheapest first inside a group, then by drawable so the order is stable.
            catalog.Garments.Sort((a, b) =>
            {
                int c = a.Items[0].Price.CompareTo(b.Items[0].Price);
                return c != 0 ? c : a.Drawable.CompareTo(b.Drawable);
            });
            return catalog;
        }

        private void LoadRules(string text)
        {
            foreach (var raw in text.Split('\n'))
            {
                var line = raw.TrimEnd('\r');
                if (line.Length == 0 || line[0] == '#') continue;
                var f = line.Split('\t');
                if (f[0] == "none" && f[1] == "neck") NeckNone = int.Parse(f[2], CultureInfo.InvariantCulture);
                else if (f[0] == "arms") ArmClass[int.Parse(f[1], CultureInfo.InvariantCulture)] = f[2];
                else if (f[0] == "neck")
                    neckKind[PartKey(false, 7, int.Parse(f[1], CultureInfo.InvariantCulture), int.Parse(f[2], CultureInfo.InvariantCulture))] = f[3];
            }
        }

        /// <summary>Groups of a menu in the order they first appear in the catalogue file's sorted rows.</summary>
        public List<string> GroupsOf(string menu, Func<Garment, bool> filter)
        {
            var groups = new List<string>();
            foreach (var g in Garments)
            {
                if (g.Menu != menu || !filter(g) || groups.Contains(g.Group)) continue;
                groups.Add(g.Group);
            }
            // "Other ..." groups last, the rest alphabetical.
            groups.Sort((a, b) =>
            {
                bool oa = a.StartsWith("Other"), ob = b.StartsWith("Other");
                if (oa != ob) return oa ? 1 : -1;
                return string.Compare(a, b, StringComparison.Ordinal);
            });
            return groups;
        }
    }
}
