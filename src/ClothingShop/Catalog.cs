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

    /// <summary>
    /// What Rockstar's equip code does to the under-layer when a neck item goes on that it doesn't let
    /// stay over it (a tie over an open collar): put on Free for anyone, else the first of Owned the
    /// player owns; Fallback = nothing fits, so the neck item can't stay on.
    /// </summary>
    public class NeckSwap
    {
        public int[] Free;
        public bool Fallback;
        public readonly List<int[]> Owned = new List<int[]>();
    }

    /// <summary>What goes at the neck with one outfit: what their shop offers, and what then stays on.</summary>
    public class NeckRule
    {
        public HashSet<long> Offered, Kept;
        public int Map;   // which swaps the offered-but-not-kept items take (0: none)
    }

    /// <summary>One row of Rockstar's equip-check refusals: these parts, when worn, can't stay when those go on.</summary>
    public class MixRefusal
    {
        public bool WornProp;
        public int WornSlot;
        public HashSet<long> Worn;
    }

    /// <summary>What Rockstar's equip code puts on in place of a worn item that refuses the new one:
    /// Sets {isProp, slot, drawable (-1 off), texture}, and the part its check goes on with (or null).</summary>
    public class ClashSwap
    {
        public readonly List<int[]> Sets = new List<int[]>();
        public int[] Altered;
        internal HashSet<long> Puts;     // the parts going on that this answer is for
    }

    /// <summary>A slot's "none" item, default outfit item, and the order their search goes through owned clothes in.</summary>
    public class SlotSearch
    {
        public int[] Dummy, Default;
        public readonly List<int[]> Order = new List<int[]>();
    }

    public class Catalog
    {
        // Item.Flags bits (tools/clothing/build_catalog.py)
        public const int FlagStarter = 1, FlagBlocksChains = 2, FlagBlocksScarves = 4, FlagCoversWrists = 8, FlagJacket = 16,
            FlagNoWristItems = 32; // Rockstar's shop greys out watches and bracelets under this top
        // Form.Flags bits
        public const int FlagClosedCollar = 64, FlagOpenCollar = 128;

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
        private readonly Dictionary<int, HashSet<long>> noHats = new Dictionary<int, HashSet<long>>();   // hair drawable -> hats their shop greys out
        private readonly HashSet<long> shrinkHats = new HashSet<long>();   // hats that put the hair-shrinking mask on
        public int[] Shrinker;                                             // that mask (component 1), or null
        // Gloves: a style (sold as its first drawable) has one arms drawable per bare arm shape.
        private readonly Dictionary<long, int> gloveFor = new Dictionary<long, int>();       // style drawable, bare arms -> glove drawable
        private readonly Dictionary<int, int> bareOf = new Dictionary<int, int>();           // glove drawable -> bare arms
        // Neckwear: the cuts of each item, and which neck drawables Rockstar's own shop would offer with
        // each top, or each jacket over each under-layer (outfits that allow the same things share a set).
        private readonly Dictionary<int, int[]> neckVersions = new Dictionary<int, int[]>();     // sold drawable -> every cut, itself first
        // Colour by colour (parts as PartKey): each closed top, and each jacket over each under-layer, has
        // the set their shop offers, the set their equip code lets stay on, and how the rest swap the
        // under-layer. Outfits that allow the same things share a set; jackets and under-layers that
        // behave alike share a group.
        private readonly Dictionary<int, HashSet<long>> neckSets = new Dictionary<int, HashSet<long>>();
        private readonly Dictionary<long, NeckRule> neckTop = new Dictionary<long, NeckRule>();     // closed top part -> rule
        private readonly Dictionary<long, int> neckJacket = new Dictionary<long, int>();            // jacket part -> group
        private readonly Dictionary<long, int> neckUnder = new Dictionary<long, int>();             // under-layer part -> group
        private readonly Dictionary<long, NeckRule> neckPair = new Dictionary<long, NeckRule>();    // jacket group, under group -> rule
        private readonly Dictionary<int, NeckSwap> neckSwaps = new Dictionary<int, NeckSwap>();
        private readonly Dictionary<int, List<int[]>> neckSwapMaps = new Dictionary<int, List<int[]>>(); // map -> {set, swap}...
        private static readonly HashSet<long> nothing = new HashSet<long>();
        private static readonly NeckRule nothingRule = new NeckRule { Offered = nothing, Kept = nothing };
        // Rockstar's equip check, pair by pair, where one side is an accessory: put-on part -> what can't stay.
        private readonly Dictionary<long, List<MixRefusal>> mixRefused = new Dictionary<long, List<MixRefusal>>();
        /// <summary>Does the player own this item (or get it free)? Set by the menu.</summary>
        public Func<Item, bool> IsOwned = item => (item.Flags & FlagStarter) != 0;
        public int NeckNone, UnderNone = 15;

        /// <summary>
        /// Ours (Joe, 2026-11-18): no ties or bowties over the unbuttoned office shirts (men's top 348, women's 366;
        /// Rockstar's neck rules allow them). Matched by name, so every colour counts.
        /// </summary>
        public bool TieBlockedBy(Item top) =>
            top != null && !top.IsProp && top.Slot == 11 && top.Name != null && top.Name.EndsWith("Office Unbuttoned");

        public static bool IsTie(Item neck) => neck != null && neck.Group == "Ties";
        private readonly HashSet<int> underBlanks = new HashSet<int>();   // other under-layers that show nothing
        public string RulesVersion;

        public static long PartKey(bool prop, int slot, int drawable, int texture) =>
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
        private readonly Dictionary<long, List<ClashSwap>> clashSwaps = new Dictionary<long, List<ClashSwap>>();
        // Their "none" rows (no hat... no mask) as the part going on: emptied slot (prop slots + 100) ->
        // worn part -> what their equip code does (no Sets: the player's own clothes, as for a clash).
        private readonly Dictionary<int, Dictionary<long, ClashSwap>> noneSwaps = new Dictionary<int, Dictionary<long, ClashSwap>>();
        private readonly Dictionary<string, HashSet<long>> isA = new Dictionary<string, HashSet<long>>();

        private readonly Dictionary<long, List<int[]>> maskProps = new Dictionary<long, List<int[]>>();
        private static readonly List<int[]> NoProps = new List<int[]>();

        private readonly Dictionary<long, List<int[]>> requisites = new Dictionary<long, List<int[]>>();

        /// <summary>What else their equip code puts on with this component: [slot, drawable, texture] ("req" rows).</summary>
        public List<int[]> Requisites(int slot, int d, int t)
        {
            List<int[]> parts;
            return requisites.TryGetValue(PartKey(false, slot, d, t), out parts) ? parts : NoProps;
        }

        /// <summary>The props a mask's data forces on with it: [anchor, drawable, texture] ("fprop" rows).</summary>
        public List<int[]> ForcedProps(int d, int t)
        {
            List<int[]> props;
            return maskProps.TryGetValue(PartKey(false, 1, d, t), out props) ? props : NoProps;
        }

        /// <summary>Does their test (hat, bikermask, earrings) pick out this part? See "isa" rows.</summary>
        public bool IsA(string test, bool isProp, int slot, int d, int t)
        {
            HashSet<long> parts;
            return d >= 0 && isA.TryGetValue(test, out parts) && parts.Contains(PartKey(isProp, slot, d, t));
        }

        /// <summary>The "none" of a slot as a part going on: a prop slot left empty, the bare mask slot.</summary>
        private static bool IsNonePart(bool isProp, int slot, int d, int t) => isProp ? d < 0 : slot == 1 && d == 0 && t == 0;

        private ClashSwap NoneSwap(bool wornProp, int wornSlot, int wd, int wt, bool putProp, int putSlot)
        {
            Dictionary<long, ClashSwap> byWorn;
            ClashSwap swap;
            return noneSwaps.TryGetValue((putProp ? 100 : 0) + putSlot, out byWorn) &&
                   byWorn.TryGetValue(PartKey(wornProp, wornSlot, wd, wt), out swap) ? swap : null;
        }

        /// <summary>"12:0-3,7 15:2" (drawable: colours and colour ranges) -> part keys.</summary>
        private static List<long> Ranges(string text, bool isProp, int slot)
        {
            var keys = new List<long>();
            foreach (var token in text.Split(' '))
            {
                if (token.Length == 0) continue;
                int colon = token.IndexOf(':');
                int d = Int(token.Substring(0, colon));
                foreach (var run in token.Substring(colon + 1).Split(','))
                {
                    int dash = run.IndexOf('-');
                    int from = Int(dash < 0 ? run : run.Substring(0, dash)), to = dash < 0 ? from : Int(run.Substring(dash + 1));
                    for (int t = from; t <= to; t++) keys.Add(PartKey(isProp, slot, d, t));
                }
            }
            return keys;
        }
        private readonly Dictionary<int, SlotSearch> slotSearch = new Dictionary<int, SlotSearch>();

        /// <summary>"c8:11:0" / "p6:-" -> {isProp 0|1, slot, drawable (-1: off), texture}.</summary>
        private static int[] SlotPart(string text)
        {
            var p = text.Split(':');
            bool isProp = p[0][0] == 'p';
            int slot = Int(p[0].Substring(1));
            if (p[1] == "-") return new[] { isProp ? 1 : 0, slot, -1, 0 };
            return new[] { isProp ? 1 : 0, slot, Int(p[1]), Int(p[2]) };
        }

        /// <summary>Does Rockstar's equip check refuse the worn part when the other one goes on?</summary>
        public bool Refuses(bool wornProp, int wornSlot, int wd, int wt, bool putProp, int putSlot, int pd, int pt)
        {
            if (wd < 0) return false;
            if (IsNonePart(putProp, putSlot, pd, pt) && NoneSwap(wornProp, wornSlot, wd, wt, putProp, putSlot) != null) return true;
            if (pd < 0) return false;
            List<MixRefusal> list;
            if (!mixRefused.TryGetValue(PartKey(putProp, putSlot, pd, pt), out list)) return false;
            long worn = PartKey(wornProp, wornSlot, wd, wt);
            foreach (var r in list)
                if (r.WornProp == wornProp && r.WornSlot == wornSlot && r.Worn.Contains(worn)) return true;
            return false;
        }

        /// <summary>Their own swap for that clash, or null (then: the "none" item, owned clothes, the default).</summary>
        public ClashSwap SwapOf(bool wornProp, int wornSlot, int wd, int wt, bool putProp, int putSlot, int pd, int pt)
        {
            if (IsNonePart(putProp, putSlot, pd, pt))
            {
                var none = NoneSwap(wornProp, wornSlot, wd, wt, putProp, putSlot);
                if (none != null) return none.Sets.Count > 0 ? none : null;
            }
            List<ClashSwap> answers;
            if (!clashSwaps.TryGetValue(PartKey(wornProp, wornSlot, wd, wt), out answers)) return null;
            long put = PartKey(putProp, putSlot, pd, pt);
            foreach (var swap in answers)
                if (swap.Puts.Contains(put)) return swap;
            return null;
        }

        public SlotSearch Search(int slot)
        {
            SlotSearch s;
            return slotSearch.TryGetValue(slot, out s) ? s : null;
        }

        /// <summary>Does the player own this part, as their equip code's search asks (arms are everyone's;
        /// an under-jacket cut is the shirt's; a neck cut is its style's)?</summary>
        public bool OwnsPart(int slot, int d, int t)
        {
            if (slot == 3 && Find(false, 3, d, t) == null) return true;
            if (slot == 8)
            {
                var form = FormAt(d, t);
                if (form != null) return form.Owner != null && IsOwned(form.Owner);
            }
            var item = Find(false, slot, d, t);
            return item != null && IsOwned(item);
        }

        /// <summary>Rockstar's "no top" item {top, arms, under-layer} (what their No Jacket row puts on with
        /// no shirt to bring out), and men's bare chest (when the trousers refuse that). Null if missing.</summary>
        public int[][] NoTop, BareTop;

        private readonly Dictionary<long, string> lastModes = new Dictionary<long, string>();
        private readonly HashSet<long> lastSkip = new HashSet<long>(), lastForget = new HashSet<long>();

        /// <summary>
        /// What Rockstar's shop controller notes as the last top or under-jacket item while this top is
        /// worn: "under" (the under-layer under this jacket), "keep" (nothing new), "top" (this top) or
        /// "clear". A top not in the table counts as "top".
        /// </summary>
        public string LastMode(int drawable, int texture)
        {
            string mode;
            return lastModes.TryGetValue(PartKey(false, 11, drawable, texture), out mode) ? mode : "top";
        }

        /// <summary>A jacket as Rockstar's shop sees it (IS_JBIB_COMPONENT_A_JACKET, kept as the last-item
        /// note mode): ours shows the under-layer; theirs also counts closed jackets and bombers. Their
        /// "No Jacket" row goes with it.</summary>
        public bool IsRockstarJacket(Item top)
        {
            if (top == null || top.IsProp || top.Slot != 11) return false;
            var mode = LastMode(top.Drawable, top.Texture);
            return top.IsJacket || mode == "under" || mode == "keep";
        }

        public bool LastSkips(int drawable, int texture) => lastSkip.Contains(PartKey(false, 8, drawable, texture));
        public bool LastForgets(int slot, int drawable, int texture) => lastForget.Contains(PartKey(false, slot, drawable, texture));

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
                // A cut their equip check refuses with the jacket (CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP) would be
                // swapped off by their combo check the moment it went on: the Charcoal T-shirt's cut under the Gray
                // Vest was, and with nothing else owned to put there the swap took the vest back off (Joe,
                // 2026-11-29: the T-shirt over the vest's points). Not a fit.
                if (Refuses(false, 8, form.Drawable, form.Texture, false, 11, jacket.Drawable, jacket.Texture)) continue;
                // Their pick first: the cut their rules name for a shirt, or for an under-layer sold on its
                // own the very cut chosen (their menu lists the one that suits the jacket and wears it as is).
                bool own = garment.IsUnderOnly && form.Drawable == garment.Drawable && form.Texture == garment.Texture;
                long rank = form.Drawable == theirs || own ? -1 : fit[1] > 0 ? fit[1] : int.MaxValue;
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

        public bool TopDrawableSuitsLegs(int top, int legs)
        {
            HashSet<int> bad;
            return !noLegs.TryGetValue(top, out bad) || !bad.Contains(legs);
        }

        /// <summary>False for a hat Rockstar's clothes shop greys out with this hairstyle (old helmets over braids).</summary>
        public bool HatSuitsHair(Item hat, int hair)
        {
            HashSet<long> bad;
            return hat == null || !noHats.TryGetValue(hair, out bad) || !bad.Contains(PartKey(true, 0, hat.Drawable, hat.Texture));
        }

        /// <summary>Does this hat put the hair-shrinking mask on while it is worn (Rockstar's SHRINK_HAIR hats)?</summary>
        public bool ShrinksHair(int drawable, int texture) => Shrinker != null && shrinkHats.Contains(PartKey(true, 0, drawable, texture));

        // ---- Rockstar's equip check (accessories) --------------------------------------------------------

        /// <summary>
        /// What can't stay on when this part goes on: the refusals listed for it (each a slot and the parts
        /// in it that refuse). Empty for a pair their check allows.
        /// </summary>
        public List<MixRefusal> Refusals(bool prop, int slot, int drawable, int texture)
        {
            List<MixRefusal> list;
            return mixRefused.TryGetValue(PartKey(prop, slot, drawable, texture), out list) ? list : noRefusals;
        }
        private static readonly List<MixRefusal> noRefusals = new List<MixRefusal>();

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
        /// What goes at the neck with a top (over an under-layer, for a jacket), colour by colour. Null for
        /// a top the shops don't sell: nothing is known about it.
        /// </summary>
        public NeckRule Neck(Item top, int underDrawable, int underTexture)
        {
            if (top == null) return null;
            NeckRule rule;
            if (top.IsJacket)
            {
                int jacket, under;
                if (IsBlankUnder(underDrawable)) { underDrawable = UnderNone; underTexture = 0; }
                if (!neckJacket.TryGetValue(PartKey(false, 11, top.Drawable, top.Texture), out jacket) ||
                    !neckUnder.TryGetValue(PartKey(false, 8, underDrawable, underTexture), out under) ||
                    !neckPair.TryGetValue(jacket * 100000L + under, out rule)) return nothingRule;
                return rule;
            }
            return neckTop.TryGetValue(PartKey(false, 11, top.Drawable, top.Texture), out rule) ? rule : nothingRule;
        }

        /// <summary>The cut of a neck item (in its colour) to wear, out of those in `allowed`; -1 if none of its cuts is.</summary>
        public int NeckVersion(Item item, HashSet<long> allowed)
        {
            int[] versions;
            if (item == null || allowed == null || !neckVersions.TryGetValue(item.Drawable, out versions)) return -1;
            foreach (int drawable in versions) if (allowed.Contains(PartKey(false, 7, drawable, item.Texture))) return drawable;
            return -1;
        }

        /// <summary>How their equip code changes the under-layer for this neck part under this rule, or null.</summary>
        public NeckSwap SwapFor(NeckRule rule, int drawable, int texture)
        {
            List<int[]> map;
            if (rule == null || rule.Map == 0 || !neckSwapMaps.TryGetValue(rule.Map, out map)) return null;
            long key = PartKey(false, 7, drawable, texture);
            foreach (var entry in map)
            {
                HashSet<long> members;
                NeckSwap swap;
                if (neckSets.TryGetValue(entry[0], out members) && members.Contains(key) && neckSwaps.TryGetValue(entry[1], out swap)) return swap;
            }
            return null;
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
        public static readonly string[] MenuOrder = { "Tops", "Pants", "Shoes", "Hats", "Glasses", "Accessories", "Masks" };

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
            var putLists = new Dictionary<string, HashSet<long>>();   // cswap rows share their put-on lists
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
                    case "nohat": // hair drawable, hat parts...
                    {
                        var bad = new HashSet<long>();
                        for (int i = 2; i < f.Length; i++) { var h = Pair(f[i]); bad.Add(PartKey(true, 0, h[0], h[1])); }
                        noHats[Int(f[1])] = bad;
                        break;
                    }
                    case "shrinker": // drawable, texture of the hair-shrinking mask
                        Shrinker = new[] { Int(f[1]), Int(f[2]) };
                        break;
                    case "shrink": // hat drawable, texture
                        shrinkHats.Add(PartKey(true, 0, Int(f[1]), Int(f[2])));
                        break;
                    case "nomix": // worn slot, put-on slot, worn parts, put-on parts (ranges: "12:0-3,7 15:2")
                    {
                        var refusal = new MixRefusal { WornProp = f[1][0] == 'p', WornSlot = Int(f[1].Substring(1)) };
                        refusal.Worn = new HashSet<long>(Ranges(f[3], refusal.WornProp, refusal.WornSlot));
                        bool putOnProp = f[2][0] == 'p';
                        int putOnSlot = Int(f[2].Substring(1));
                        foreach (long key in Ranges(f[4], putOnProp, putOnSlot))
                        {
                            List<MixRefusal> list;
                            if (!mixRefused.TryGetValue(key, out list)) mixRefused[key] = list = new List<MixRefusal>();
                            list.Add(refusal);
                        }
                        break;
                    }
                    case "lastmode": // top drawable, texture, under|keep|top|clear
                        lastModes[PartKey(false, 11, Int(f[1]), Int(f[2]))] = f[3];
                        break;
                    case "cswap": // worn slot, put-on slot, worn parts, put-on parts (ranges), sets, altered or -
                    {
                        bool wornProp = f[1][0] == 'p', putProp = f[2][0] == 'p';
                        int wornSlot = Int(f[1].Substring(1)), putSlot = Int(f[2].Substring(1));
                        HashSet<long> puts;
                        if (!putLists.TryGetValue(f[2] + "|" + f[4], out puts))
                            putLists[f[2] + "|" + f[4]] = puts = new HashSet<long>(Ranges(f[4], putProp, putSlot));
                        var swap = new ClashSwap { Puts = puts };
                        foreach (var set in f[5].Split(' ')) if (set.Length > 0) swap.Sets.Add(SlotPart(set));
                        if (f[6] != "-") swap.Altered = SlotPart(f[6]);
                        foreach (var worn in Ranges(f[3], wornProp, wornSlot))
                        {
                            List<ClashSwap> answers;
                            if (!clashSwaps.TryGetValue(worn, out answers)) clashSwaps[worn] = answers = new List<ClashSwap>();
                            answers.Add(swap);
                        }
                        break;
                    }
                    case "req": // slot, parts (ranges), slot:d:t...
                    {
                        var parts = new List<int[]>();
                        for (int i = 3; i < f.Length; i++) { var sp = SlotPart(f[i]); parts.Add(new[] { sp[1], sp[2], sp[3] }); }
                        foreach (var key in Ranges(f[2], false, Int(f[1].Substring(1)))) requisites[key] = parts;
                        break;
                    }
                    case "fprop": // masks (ranges), props slot:d:t...
                    {
                        var props = new List<int[]>();
                        for (int i = 2; i < f.Length; i++) { var sp = SlotPart(f[i]); props.Add(new[] { sp[1], sp[2], sp[3] }); }
                        foreach (var key in Ranges(f[1], false, 1)) maskProps[key] = props;
                        break;
                    }
                    case "isa": // test, slot, parts (ranges)
                    {
                        HashSet<long> parts;
                        if (!isA.TryGetValue(f[1], out parts)) isA[f[1]] = parts = new HashSet<long>();
                        foreach (var key in Ranges(f[3], f[2][0] == 'p', Int(f[2].Substring(1)))) parts.Add(key);
                        break;
                    }
                    case "cnone": // worn slot, emptied slot, worn parts (ranges), sets, altered or -
                    {
                        bool wornProp = f[1][0] == 'p', putProp = f[2][0] == 'p';
                        int wornSlot = Int(f[1].Substring(1)), putSlot = Int(f[2].Substring(1));
                        var swap = new ClashSwap();
                        foreach (var set in f[4].Split(' ')) if (set.Length > 0) swap.Sets.Add(SlotPart(set));
                        if (f[5] != "-") swap.Altered = SlotPart(f[5]);
                        Dictionary<long, ClashSwap> byWorn;
                        int key = (putProp ? 100 : 0) + putSlot;
                        if (!noneSwaps.TryGetValue(key, out byWorn)) noneSwaps[key] = byWorn = new Dictionary<long, ClashSwap>();
                        foreach (var worn in Ranges(f[3], wornProp, wornSlot)) byWorn[worn] = swap;
                        break;
                    }
                    case "cslot": // slot, dummy part or -, default part or -, order parts...
                    {
                        int slot = Int(f[1].Substring(1));
                        var info = new SlotSearch { Dummy = f[2] == "-" ? null : Pair(f[2]), Default = f[3] == "-" ? null : Pair(f[3]) };
                        for (int i = 4; i < f.Length; i++) info.Order.Add(Pair(f[i]));
                        slotSearch[slot] = info;
                        break;
                    }
                    case "notop": // plain|bare, top part, arms part, under-layer part
                    {
                        var parts = new[] { Pair(f[2]), Pair(f[3]), Pair(f[4]) };
                        if (f[1] == "plain") NoTop = parts; else BareTop = parts;
                        break;
                    }
                    case "lastskip": // under-layer parts...
                        for (int i = 1; i < f.Length; i++) { var h = Pair(f[i]); lastSkip.Add(PartKey(false, 8, h[0], h[1])); }
                        break;
                    case "lastforget": // slot, parts...
                    {
                        int slot = Int(f[1]);
                        for (int i = 2; i < f.Length; i++) { var h = Pair(f[i]); lastForget.Add(PartKey(false, slot, h[0], h[1])); }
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
                    case "nset": // id, neck parts...
                    {
                        var members = new HashSet<long>();
                        for (int i = 2; i < f.Length; i++) { var n = Pair(f[i]); members.Add(PartKey(false, 7, n[0], n[1])); }
                        neckSets[Int(f[1])] = members;
                        break;
                    }
                    case "nswap": // id, free part or -, fallback 0|1, owned parts...
                    {
                        var swap = new NeckSwap { Free = f[2] == "-" ? null : Pair(f[2]), Fallback = f[3] == "1" };
                        for (int i = 4; i < f.Length; i++) swap.Owned.Add(Pair(f[i]));
                        neckSwaps[Int(f[1])] = swap;
                        break;
                    }
                    case "nsmap": // id, set:swap...
                    {
                        var map = new List<int[]>();
                        for (int i = 2; i < f.Length; i++) map.Add(Pair(f[i]));
                        neckSwapMaps[Int(f[1])] = map;
                        break;
                    }
                    case "ntop": // top drawable, texture, offered set, kept set, swap map
                        neckTop[PartKey(false, 11, Int(f[1]), Int(f[2]))] = Rule(Int(f[3]), Int(f[4]), Int(f[5]));
                        break;
                    case "njacket": // jacket drawable, texture, group
                        neckJacket[PartKey(false, 11, Int(f[1]), Int(f[2]))] = Int(f[3]);
                        break;
                    case "nunder": // under-layer drawable, texture, group
                        neckUnder[PartKey(false, 8, Int(f[1]), Int(f[2]))] = Int(f[3]);
                        break;
                    case "npair": // jacket group, under-layer group, offered set, kept set, swap map
                        neckPair[Int(f[1]) * 100000L + Int(f[2])] = Rule(Int(f[3]), Int(f[4]), Int(f[5]));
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
            // Neck sets come after the rows that name them.
            foreach (var pending in pendingRules)
            {
                HashSet<long> offered, kept;
                pending.Key.Offered = pending.Value[0] != 0 && neckSets.TryGetValue(pending.Value[0], out offered) ? offered : nothing;
                pending.Key.Kept = pending.Value[1] != 0 && neckSets.TryGetValue(pending.Value[1], out kept) ? kept : nothing;
            }
            pendingRules.Clear();
        }

        private NeckRule Rule(int offered, int kept, int map)
        {
            var rule = new NeckRule { Map = map };
            pendingRules.Add(new KeyValuePair<NeckRule, int[]>(rule, new[] { offered, kept }));
            return rule;
        }
        private readonly List<KeyValuePair<NeckRule, int[]>> pendingRules = new List<KeyValuePair<NeckRule, int[]>>();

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
