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

        /// <summary>A top that shows what is worn under it (the Under column is only its default).</summary>
        public bool IsJacket => !IsProp && Slot == 11 && (Flags & Catalog.FlagJacket) != 0;
        /// <summary>An under-layer sold on its own (dress shirt, suit vest): only goes on under a jacket.</summary>
        public bool IsUnderOnly => !IsProp && Slot == 8;
        /// <summary>A glove style. Gloves live in the arms slot, one version per arm shape.</summary>
        public bool IsGloves => !IsProp && Slot == 3;
        /// <summary>A chain, necklace, scarf or tie. One item, several cuts: which is worn depends on the outfit.</summary>
        public bool IsNeck => !IsProp && Slot == 7;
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

    /// <summary>An under-jacket cut of a garment: what goes in the under-layer slot when it is worn under a jacket.</summary>
    public class Form
    {
        public int Drawable, Texture, Flags;
        public string Class;   // jackets take whole classes of under-layer (see tools/clothing/layering.py)
        public Item Owner;     // the shirt (a top) or under-only garment this is a cut of
    }

    public class Catalog
    {
        // Item.Flags bits (tools/clothing/build_catalog.py)
        public const int FlagStarter = 1, FlagBlocksChains = 2, FlagBlocksScarves = 4, FlagCoversWrists = 8, FlagJacket = 16;

        public string Sex, Version;
        public int Build;
        public readonly Dictionary<string, Item> ByKey = new Dictionary<string, Item>();
        public readonly List<Garment> Garments = new List<Garment>();
        private readonly Dictionary<long, Item> byPart = new Dictionary<long, Item>();

        // data/rules_<sex>.tsv: wrist class of each arms drawable, which neck items are chains/scarves,
        // and the measured jacket fits (which classes of under-layer a jacket takes, with which arms).
        public readonly Dictionary<int, string> ArmClass = new Dictionary<int, string>();
        private readonly Dictionary<long, string> neckKind = new Dictionary<long, string>();
        private readonly Dictionary<int, Dictionary<string, int[]>> jacketFits = new Dictionary<int, Dictionary<string, int[]>>(); // class -> {arms, visible}
        private readonly Dictionary<int, int> jacketBare = new Dictionary<int, int>();   // top drawable -> arms when nothing is under it
        private readonly Dictionary<string, List<Form>> formsOf = new Dictionary<string, List<Form>>();
        private readonly Dictionary<long, Form> formAt = new Dictionary<long, Form>();
        // Rockstar's own rules on top of the measurements: which shirts go under a jacket at all (with the
        // under-layer drawable they use), and which under-layers sold on their own pass their jacket check.
        private readonly Dictionary<int, Dictionary<int, int>> underShirts = new Dictionary<int, Dictionary<int, int>>();
        private readonly Dictionary<int, HashSet<int>> underCuts = new Dictionary<int, HashSet<int>>();
        // Trousers against shoes: the second version some have (tucked trousers, cut-down boots), and
        // which versions a pair is worn in (measured; pairs worn exactly as sold are not listed).
        private readonly Dictionary<long, int[]> secondOf = new Dictionary<long, int[]>();   // part -> {drawable, texture}
        private readonly Dictionary<long, string> legFit = new Dictionary<long, string>();   // trousers, shoe drawables -> 1|2|3|x
        private readonly Dictionary<int, HashSet<int>> noLegs = new Dictionary<int, HashSet<int>>();   // top drawable -> trousers it isn't worn with
        private readonly Dictionary<int, HashSet<int>> noHats = new Dictionary<int, HashSet<int>>();   // hair drawable -> hats that would clip
        // Gloves: a style (sold as its first drawable) has one arms drawable per bare arm shape.
        private readonly Dictionary<long, int> gloveFor = new Dictionary<long, int>();       // style drawable, bare arms -> glove drawable
        private readonly Dictionary<int, int> bareOf = new Dictionary<int, int>();           // glove drawable -> bare arms
        // Neckwear: the cuts of each item, and which neck drawables Rockstar's own shop would offer with
        // each top, or each jacket over each under-layer (outfits that allow the same things share a set).
        private readonly Dictionary<int, int[]> neckVersions = new Dictionary<int, int[]>();     // sold drawable -> every cut, itself first
        private readonly Dictionary<int, HashSet<int>> neckSets = new Dictionary<int, HashSet<int>>();
        private readonly Dictionary<int, int> neckTop = new Dictionary<int, int>();              // closed top drawable -> set
        private readonly Dictionary<int, int> neckJacket = new Dictionary<int, int>();           // jacket drawable -> group
        private readonly Dictionary<int, int> neckUnder = new Dictionary<int, int>();            // under-layer drawable -> group
        private readonly Dictionary<long, int> neckPair = new Dictionary<long, int>();           // jacket group, under group -> set
        private static readonly HashSet<int> nothing = new HashSet<int>();
        public int NeckNone, UnderNone = 15;
        private readonly HashSet<int> underBlanks = new HashSet<int>();   // other under-layers that show nothing
        public string RulesVersion;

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

        // ---- jackets and under-layers -------------------------------------------------------------------

        /// <summary>The garment cut that an under-layer drawable and texture is, or null.</summary>
        public Form FormAt(int drawable, int texture)
        {
            Form form;
            return formAt.TryGetValue(PartKey(false, 8, drawable, texture), out form) ? form : null;
        }

        /// <summary>Is this under-layer drawable one that shows nothing? (The game data uses several.)</summary>
        public bool IsBlankUnder(int drawable) => drawable == UnderNone || underBlanks.Contains(drawable);

        /// <summary>Can this garment be worn under some jacket at all?</summary>
        public bool HasForms(Item item) => item != null && formsOf.ContainsKey(item.Key);

        /// <summary>
        /// May this cut stay under this jacket? It has to fit, and Rockstar's rules have to let the garment
        /// (for an under-layer sold on its own: this very cut) under the jacket. FormFor picks the best cut;
        /// this only says a cut that is already there needn't change.
        /// </summary>
        public bool FormAllowed(Form form, Item jacket)
        {
            Dictionary<string, int[]> fits;
            if (form == null || jacket == null || !jacket.IsJacket) return false;
            if (!jacketFits.TryGetValue(jacket.Drawable, out fits) || !fits.ContainsKey(form.Class)) return false;
            Dictionary<int, int> shirts;
            HashSet<int> cuts;
            if (form.Owner.Slot == 11 && underShirts.TryGetValue(jacket.Drawable, out shirts) && !shirts.ContainsKey(form.Owner.Drawable)) return false;
            if (form.Owner.IsUnderOnly && underCuts.TryGetValue(jacket.Drawable, out cuts) && !cuts.Contains(form.Drawable)) return false;
            return true;
        }

        /// <summary>
        /// The cut of `garment` that goes under `jacket`, or null if none does: it has to fit (measured)
        /// and Rockstar's rules have to let that shirt under that jacket. When several cuts fit: the
        /// one their rules name, else the one that shows least of those that show (the cut made for
        /// closed jackets, under a closed jacket), and one that doesn't show at all last.
        /// </summary>
        public Form FormFor(Item garment, Item jacket)
        {
            List<Form> forms;
            Dictionary<string, int[]> fits;
            if (garment == null || jacket == null || !jacket.IsJacket) return null;
            if (!formsOf.TryGetValue(garment.Key, out forms) || !jacketFits.TryGetValue(jacket.Drawable, out fits)) return null;
            Dictionary<int, int> shirts;
            HashSet<int> cuts = null;
            int theirs = -1;
            if (garment.Slot == 11 && underShirts.TryGetValue(jacket.Drawable, out shirts) &&
                !shirts.TryGetValue(garment.Drawable, out theirs)) return null;
            bool checkCut = garment.IsUnderOnly && underCuts.TryGetValue(jacket.Drawable, out cuts);
            Form best = null;
            long bestRank = long.MaxValue;
            foreach (var form in forms)
            {
                int[] fit;
                if (!fits.TryGetValue(form.Class, out fit)) continue;
                if (checkCut && !cuts.Contains(form.Drawable)) continue;
                long rank = form.Drawable == theirs ? -1 : fit[1] > 0 ? fit[1] : int.MaxValue;
                if (rank >= bestRank) continue;
                best = form;
                bestRank = rank;
            }
            return best;
        }

        /// <summary>The arms that go with `jacket` over an under-layer of this class (the pair was measured to fit).</summary>
        public bool Fits(Item jacket, string formClass, out int arms)
        {
            arms = 0;
            Dictionary<string, int[]> fits;
            int[] fit;
            if (jacket == null || !jacketFits.TryGetValue(jacket.Drawable, out fits) || !fits.TryGetValue(formClass, out fit)) return false;
            arms = fit[0];
            return true;
        }

        /// <summary>Can `jacket` be worn over nothing (a bare chest), and with which arms?</summary>
        public bool TakesBare(Item jacket, out int arms)
        {
            arms = 0;
            return jacket != null && jacket.IsJacket && jacketBare.TryGetValue(jacket.Drawable, out arms);
        }

        // ---- trousers and shoes -------------------------------------------------------------------------

        /// <summary>
        /// How a pair of trousers and shoes is worn: 0 = both as sold, 1 = the second version of the
        /// shoes, 2 = the second version of the trousers, 3 = both, -1 = they can't be worn together.
        /// </summary>
        public int LegFit(Item legs, Item shoes)
        {
            string code;
            if (legs == null || shoes == null || !legFit.TryGetValue(legs.Drawable * 100000L + shoes.Drawable, out code)) return 0;
            return code == "x" ? -1 : Int(code);
        }

        /// <summary>False for a top and trousers that Rockstar's rules don't allow together (a tux jacket over jeans).</summary>
        public bool TopSuitsLegs(Item top, Item legs)
        {
            HashSet<int> bad;
            return top == null || legs == null || !noLegs.TryGetValue(top.Drawable, out bad) || !bad.Contains(legs.Drawable);
        }

        /// <summary>False for a hat Rockstar's rules keep off this hairstyle (a cap over a ponytail).</summary>
        public bool HatSuitsHair(Item hat, int hair)
        {
            HashSet<int> bad;
            return hat == null || !noHats.TryGetValue(hair, out bad) || !bad.Contains(hat.Drawable);
        }

        /// <summary>The drawable and texture to put on for an item: as sold, or its second version.</summary>
        public int[] Part(Item item, bool second)
        {
            int[] alt;
            if (second && secondOf.TryGetValue(PartKey(false, item.Slot, item.Drawable, item.Texture), out alt)) return alt;
            return new[] { item.Drawable, item.Texture };
        }

        // ---- gloves ---------------------------------------------------------------------------------------

        /// <summary>The bare arm shape under an arms drawable: itself, or what a glove is a version of.</summary>
        public int BareArms(int arms)
        {
            int bare;
            return bareOf.TryGetValue(arms, out bare) ? bare : arms;
        }

        /// <summary>The arms drawable that is this glove style on these bare arms; false if the style has none.</summary>
        public bool Glove(Item style, int bareArms, out int glove)
        {
            glove = 0;
            return style != null && gloveFor.TryGetValue(style.Drawable * 100000L + bareArms, out glove);
        }

        // ---- neckwear -------------------------------------------------------------------------------------

        /// <summary>
        /// The neck drawables that can be worn with a top (over an under-layer, for a jacket). Null for
        /// a top the shops don't sell: nothing is known about it.
        /// </summary>
        public HashSet<int> NeckAllowed(Item top, int underDrawable)
        {
            if (top == null) return null;
            int set;
            if (top.IsJacket)
            {
                int jacket, under;
                if (!neckJacket.TryGetValue(top.Drawable, out jacket) ||
                    !neckUnder.TryGetValue(IsBlankUnder(underDrawable) ? UnderNone : underDrawable, out under) ||
                    !neckPair.TryGetValue(jacket * 100000L + under, out set)) return nothing;
            }
            else if (!neckTop.TryGetValue(top.Drawable, out set)) return nothing;
            HashSet<int> allowed;
            return neckSets.TryGetValue(set, out allowed) ? allowed : nothing;
        }

        /// <summary>The cut of a neck item to wear, given what is allowed; -1 if none of its cuts is.</summary>
        public int NeckVersion(Item item, HashSet<int> allowed)
        {
            int[] versions;
            if (item == null || allowed == null || !neckVersions.TryGetValue(item.Drawable, out versions)) return -1;
            foreach (int drawable in versions) if (allowed.Contains(drawable)) return drawable;
            return -1;
        }

        /// <summary>The first starter item of a component slot (everyone owns those), or null.</summary>
        public Item Starter(int slot)
        {
            Item best = null;
            foreach (var item in ByKey.Values)
                if (!item.IsProp && item.Slot == slot && (item.Flags & FlagStarter) != 0 &&
                    (best == null || item.Drawable < best.Drawable)) best = item;
            return best;
        }

        // ---- loading ------------------------------------------------------------------------------------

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

        private static int Int(string s) => int.Parse(s, CultureInfo.InvariantCulture);

        private static int[] Pair(string s)
        {
            if (string.IsNullOrEmpty(s)) return null;
            var parts = s.Split(':');
            return new[] { Int(parts[0]), Int(parts[1]) };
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
                        else if (part.StartsWith("build=")) catalog.Build = Int(part.Substring(6));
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
                    Slot = Int(f[2]),
                    Drawable = Int(f[3]),
                    Texture = Int(f[4]),
                    Name = f[6],
                    Menu = f[7],
                    Group = f[8],
                    Tier = Int(f[9]),
                    Price = Int(f[10]),
                    Flags = Int(f[11]),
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
                if (line.Length == 0) continue;
                if (line.StartsWith("#v1"))
                {
                    foreach (var part in line.Split(' '))
                        if (part.StartsWith("version=")) RulesVersion = part.Substring(8);
                    continue;
                }
                if (line[0] == '#') continue;
                var f = line.Split('\t');
                switch (f[0])
                {
                    case "none":
                        if (f[1] == "neck") NeckNone = Int(f[2]);
                        else if (f[1] == "under") UnderNone = Int(f[2]);
                        break;
                    case "blank":
                        if (f[1] == "under") underBlanks.Add(Int(f[2]));
                        break;
                    case "arms":
                        ArmClass[Int(f[1])] = f[2];
                        break;
                    case "neck":
                        neckKind[PartKey(false, 7, Int(f[1]), Int(f[2]))] = f[3];
                        break;
                    case "jacket": // top drawable, class, arms, visible
                    {
                        Dictionary<string, int[]> fits;
                        if (!jacketFits.TryGetValue(Int(f[1]), out fits)) jacketFits[Int(f[1])] = fits = new Dictionary<string, int[]>();
                        fits[f[2]] = new[] { Int(f[3]), Int(f[4]) };
                        break;
                    }
                    case "bare": // top drawable, arms
                        jacketBare[Int(f[1])] = Int(f[2]);
                        break;
                    case "alt": // slot, drawable, texture, second version: drawable, texture
                    {
                        var sold = Find(false, Int(f[1]), Int(f[2]), Int(f[3]));
                        if (sold == null) break;
                        secondOf[PartKey(false, sold.Slot, sold.Drawable, sold.Texture)] = new[] { Int(f[4]), Int(f[5]) };
                        byPart[PartKey(false, sold.Slot, Int(f[4]), Int(f[5]))] = sold;   // wearing it = wearing the garment
                        break;
                    }
                    case "nohat": // hair drawable, hat drawables...
                    {
                        var bad = new HashSet<int>();
                        for (int i = 2; i < f.Length; i++) bad.Add(Int(f[i]));
                        noHats[Int(f[1])] = bad;
                        break;
                    }
                    case "nolegs": // top drawable, trousers drawables...
                    {
                        var bad = new HashSet<int>();
                        for (int i = 2; i < f.Length; i++) bad.Add(Int(f[i]));
                        noLegs[Int(f[1])] = bad;
                        break;
                    }
                    case "legfit": // trousers drawable, shoe drawable, 1|2|3|x
                        legFit[Int(f[1]) * 100000L + Int(f[2])] = f[3];
                        break;
                    case "ushirt": // jacket drawable, shirt top drawable:under-layer drawable...
                    {
                        var shirts = new Dictionary<int, int>();
                        for (int i = 2; i < f.Length; i++)
                        {
                            var pair = f[i].Split(':');
                            shirts[Int(pair[0])] = Int(pair[1]);
                        }
                        underShirts[Int(f[1])] = shirts;
                        break;
                    }
                    case "ucut": // jacket drawable, under-layer drawables...
                    {
                        var cuts = new HashSet<int>();
                        for (int i = 2; i < f.Length; i++) cuts.Add(Int(f[i]));
                        underCuts[Int(f[1])] = cuts;
                        break;
                    }
                    case "nver": // sold neck drawable, its other cuts...
                    {
                        var versions = new int[f.Length - 1];
                        for (int i = 1; i < f.Length; i++) versions[i - 1] = Int(f[i]);
                        neckVersions[versions[0]] = versions;
                        foreach (var g in Garments)   // wearing any cut = wearing the item, in that colour
                            if (!g.IsProp && g.Slot == 7 && g.Drawable == versions[0])
                                foreach (var colour in g.Items)
                                    foreach (int cut in versions) byPart[PartKey(false, 7, cut, colour.Texture)] = colour;
                        break;
                    }
                    case "nset": // id, neck drawables...
                    {
                        var members = new HashSet<int>();
                        for (int i = 2; i < f.Length; i++) members.Add(Int(f[i]));
                        neckSets[Int(f[1])] = members;
                        break;
                    }
                    case "ntop":
                        neckTop[Int(f[1])] = Int(f[2]);
                        break;
                    case "njacket":
                        neckJacket[Int(f[1])] = Int(f[2]);
                        break;
                    case "nunder":
                        neckUnder[Int(f[1])] = Int(f[2]);
                        break;
                    case "npair": // jacket group, under-layer group, set
                        neckPair[Int(f[1]) * 100000L + Int(f[2])] = Int(f[3]);
                        break;
                    case "glove": // style drawable, bare arms drawable, glove drawable
                    {
                        int style = Int(f[1]), bare = Int(f[2]), glove = Int(f[3]);
                        gloveFor[style * 100000L + bare] = glove;
                        bareOf[glove] = bare;
                        foreach (var g in Garments)   // wearing any version = wearing the style, in that colour
                            if (!g.IsProp && g.Slot == 3 && g.Drawable == style)
                                foreach (var colour in g.Items) byPart[PartKey(false, 3, glove, colour.Texture)] = colour;
                        break;
                    }
                    case "form": // under drawable, texture, class, flags, owner key
                    {
                        Item owner;
                        if (!ByKey.TryGetValue(f[5], out owner)) break;
                        var form = new Form { Drawable = Int(f[1]), Texture = Int(f[2]), Class = f[3], Flags = Int(f[4]), Owner = owner };
                        List<Form> forms;
                        if (!formsOf.TryGetValue(owner.Key, out forms)) formsOf[owner.Key] = forms = new List<Form>();
                        forms.Add(form);
                        // Two garments can share one under-layer cut; the first listed one names it.
                        long key = PartKey(false, 8, form.Drawable, form.Texture);
                        if (!formAt.ContainsKey(key)) formAt[key] = form;
                        break;
                    }
                }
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
