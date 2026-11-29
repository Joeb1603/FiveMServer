using System.Collections.Generic;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>
    /// The clothing slots the shop touches, as plain numbers: captured from the ped, changed here, put back.
    /// The shop keeps one Look as "what you are really wearing" (committed) and previews others on top of
    /// it; backing out puts the committed one back.
    ///
    /// Changing a garment is never just one slot. A top brings its arms, under-layer and decal; a jacket
    /// keeps the shirt you had on underneath it when that shirt has a cut that fits (and a shirt chosen
    /// while wearing a jacket goes under the jacket); gloves are arms too, so they are swapped for the
    /// same gloves on the new arm shape; and whatever can't be worn with the result (a chain over a
    /// zipped collar, a watch under long sleeves) comes off. With() works all that out on a copy, so
    /// the menu can show what a choice would do before it is made.
    /// </summary>
    public class Look
    {
        // Components: 1 mask (only for the hair-shrinking one some hats put on), 3 arms, 4 legs, 6 feet,
        // 7 neck, 8 under-layer, 10 decals, 11 top. Props: 0 hat, 1 glasses, 2 ears, 6 watch, 7 bracelet.
        public static readonly int[] Components = { 1, 3, 4, 6, 7, 8, 10, 11 };
        public static readonly int[] Props = { 0, 1, 2, 6, 7 };

        private readonly int[,] comp = new int[12, 3]; // drawable, texture, palette
        private readonly int[,] prop = new int[8, 2];  // drawable (-1 none), texture

        /// <summary>The hairstyle (component 2's drawable). Only read: some hats don't go over some hair.</summary>
        public int Hair { get; private set; }

        /// <summary>Why the last With() on this look came back null, when it says (else null).</summary>
        public string Why;

        /// <summary>
        /// Rockstar's shop controller's note of the last top or under-jacket item worn, {slot 11 or 8,
        /// drawable, texture}, or null: a jacket put on over a top with no cut for it gets this back
        /// under it, and "No Jacket" brings it back out. Every change below brings it up to date
        /// (NoteFrom), as their controller does after each change of top, previews included.
        /// </summary>
        public int[] Last;

        public static Look Capture(int ped)
        {
            var look = new Look();
            foreach (var c in Components)
            {
                look.comp[c, 0] = GetPedDrawableVariation(ped, c);
                look.comp[c, 1] = GetPedTextureVariation(ped, c);
                look.comp[c, 2] = GetPedPaletteVariation(ped, c);
            }
            foreach (var p in Props)
            {
                look.prop[p, 0] = GetPedPropIndex(ped, p);
                look.prop[p, 1] = GetPedPropTextureIndex(ped, p);
            }
            look.Hair = GetPedDrawableVariation(ped, 2);
            return look;
        }

        public void Apply(int ped)
        {
            foreach (var c in Components)
                SetPedComponentVariation(ped, c, comp[c, 0], comp[c, 1], comp[c, 2]);
            foreach (var p in Props)
            {
                if (prop[p, 0] < 0) ClearPedProp(ped, p);
                else SetPedPropIndex(ped, p, prop[p, 0], prop[p, 1], true);
            }
        }

        public Look Clone()
        {
            var look = new Look();
            System.Array.Copy(comp, look.comp, comp.Length);
            System.Array.Copy(prop, look.prop, prop.Length);
            look.Hair = Hair;
            look.Last = Last;
            return look;
        }

        /// <summary>
        /// Brings Last up to date after a change from `before` to this look, as Rockstar's shop
        /// controller does when the top or under-layer changes: under a jacket it notes the under-layer
        /// (not under a jacket-only top, which leaves the note alone), otherwise the top itself (a vest
        /// clears it); items it won't keep clear it too.
        /// </summary>
        private Look NoteFrom(Look before, Catalog c)
        {
            if (comp[11, 0] == before.comp[11, 0] && comp[11, 1] == before.comp[11, 1] &&
                comp[8, 0] == before.comp[8, 0] && comp[8, 1] == before.comp[8, 1])
                return this;
            switch (c.LastMode(comp[11, 0], comp[11, 1]))
            {
                case "under":
                    if (!c.LastSkips(comp[8, 0], comp[8, 1]))
                        Last = c.LastForgets(8, comp[8, 0], comp[8, 1]) ? null : new[] { 8, comp[8, 0], comp[8, 1] };
                    break;
                case "keep":
                    break;
                case "clear":
                    Last = null;
                    break;
                default:
                    Last = c.LastForgets(11, comp[11, 0], comp[11, 1]) ? null : new[] { 11, comp[11, 0], comp[11, 1] };
                    break;
            }
            return this;
        }

        /// <summary>Notes what is worn now, as their shop controller does when it sees a top it hadn't seen.</summary>
        public void NoteNow(Catalog c)
        {
            var before = Clone();
            before.comp[11, 0] = -1;
            NoteFrom(before, c);
        }

        /// <summary>The top drawable and texture worn (what the note was taken with).</summary>
        public int[] TopPart => new[] { comp[11, 0], comp[11, 1], comp[8, 0], comp[8, 1] };

        /// <summary>
        /// The cut of the noted item that goes under this jacket (their "last under-jacket item"): a
        /// noted top's cut for it; a noted under-layer's top's cut, or the under-layer itself when it
        /// is no cut of a top. Null when there is none (or our measurements refuse it).
        /// </summary>
        private Form LastCut(Item jacket, Catalog c)
        {
            if (Last == null) return null;
            if (Last[0] == 11) return c.FormFor(c.Find(false, 11, Last[1], Last[2]), jacket);
            var form = c.FormAt(Last[1], Last[2]);
            if (form == null) return null;
            if (form.Owner != null && form.Owner.Slot == 11) return c.FormFor(form.Owner, jacket);
            return c.FormAllowed(form, jacket) ? form : null;
        }

        public bool Same(Look other)
        {
            foreach (var c in Components)
                if (comp[c, 0] != other.comp[c, 0] || comp[c, 1] != other.comp[c, 1]) return false;
            foreach (var p in Props)
                if (prop[p, 0] != other.prop[p, 0] || (prop[p, 0] >= 0 && prop[p, 1] != other.prop[p, 1])) return false;
            return true;
        }

        private void Set(int slot, int drawable, int texture)
        {
            comp[slot, 0] = drawable;
            comp[slot, 1] = texture;
            comp[slot, 2] = 0;
        }

        private void Set(int slot, int[] pair) => Set(slot, pair[0], pair[1]);

        public bool PropEmpty(int slot) => prop[slot, 0] < 0;

        public string Describe()
        {
            var parts = new System.Text.StringBuilder();
            foreach (var c in Components) parts.Append("c").Append(c).Append('=').Append(comp[c, 0]).Append(':').Append(comp[c, 1]).Append(' ');
            foreach (var p in Props) parts.Append("p").Append(p).Append('=').Append(prop[p, 0]).Append(':').Append(prop[p, 1]).Append(' ');
            return parts.ToString().TrimEnd();
        }

        // ---- what the numbers mean ----------------------------------------------------------------------

        /// <summary>The catalogue top being worn, or null (not sold: from vMenu or an old save).</summary>
        public Item Top(Catalog c) => c.Find(false, 11, comp[11, 0], comp[11, 1]);

        /// <summary>The garment whose under-jacket cut is in the under-layer slot (when a jacket is worn), or null.</summary>
        public Form UnderForm(Catalog c)
        {
            var top = Top(c);
            return top != null && top.IsJacket ? c.FormAt(comp[8, 0], comp[8, 1]) : null;
        }

        /// <summary>"Your shirt": the garment under your jacket, or the top itself when it could go under one.</summary>
        public Item Shirt(Catalog c)
        {
            var top = Top(c);
            if (top == null) return null;
            if (top.IsJacket) return UnderForm(c)?.Owner;
            return c.HasForms(top) ? top : null;
        }

        /// <summary>A jacket worn over nothing.</summary>
        public bool BareUnderJacket(Catalog c)
        {
            var top = Top(c);
            return top != null && top.IsJacket && c.IsBlankUnder(comp[8, 0]);
        }

        /// <summary>The glove style (in its colour) being worn, or null. Gloves live in the arms slot.</summary>
        public Item Gloves(Catalog c) => c.Find(false, 3, comp[3, 0], comp[3, 1]);

        /// <summary>Wearing gloves of any kind, sold here or not.</summary>
        public bool Gloved(Catalog c)
        {
            string arms;
            return c.ArmClass.TryGetValue(comp[3, 0], out arms) && arms == "glove";
        }

        /// <summary>The neck item (in its colour) being worn, in whichever cut, or null.</summary>
        public Item Neck(Catalog c) => c.Find(false, 7, comp[7, 0], comp[7, 1]);

        public bool NeckOn(Catalog c) => comp[7, 0] != c.NeckNone;

        /// <summary>"chain", "scarf", "tie"... for what is at the neck, or "".</summary>
        public string NeckWord(Catalog c)
        {
            var neck = Neck(c);
            if (neck == null) return c.NeckKind(comp[7, 0], comp[7, 1]);
            switch (neck.Group)
            {
                case "Scarves": return "scarf";
                case "Ties": return "tie";
                case "Necklaces": return "necklace";
                default: return "chain";
            }
        }

        private static readonly string[] PropWords = { "hat", "glasses", "earrings", "", "", "", "watch", "bracelet" };

        /// <summary>A word for what is in a slot, for "takes off your ..." and "doesn't go with your ...".</summary>
        public string SlotWord(bool isProp, int slot, Catalog c)
        {
            if (isProp) return slot < PropWords.Length ? PropWords[slot] : "accessory";
            switch (slot)
            {
                case 3: return Gloved(c) ? "gloves" : "top";
                case 4: return "trousers";
                case 6: return "shoes";
                case 7: return NeckWord(c) != "" ? NeckWord(c) : "neckwear";
                case 8: return "shirt";
                default: return "top";
            }
        }

        private static bool IsAccessory(bool isProp, int slot) => isProp || slot == 7;

        public bool Wears(Item item, Catalog c)
        {
            if (item.IsProp) return prop[item.Slot, 0] == item.Drawable && prop[item.Slot, 1] == item.Texture;
            if (item.Slot == 11 && comp[11, 0] == item.Drawable && comp[11, 1] == item.Texture) return true;
            if (item.Slot == 11 || item.Slot == 8) return UnderForm(c)?.Owner == item;   // under your jacket
            return c.Find(false, item.Slot, comp[item.Slot, 0], comp[item.Slot, 1]) == item; // in either version
        }

        /// <summary>The colour of this garment being worn, or null.</summary>
        public Item WornOf(Garment g, Catalog c)
        {
            foreach (var item in g.Items) if (Wears(item, c)) return item;
            return null;
        }

        // ---- accessory rules (data/rules_<sex>.tsv + the top's flags) ----------------------------------

        /// <summary>Which neck items the top (and what is under it) rule out: FlagBlocksChains / FlagBlocksScarves.</summary>
        public int NeckFlags(Catalog c)
        {
            var top = Top(c);
            if (top == null) return 0;
            int flags = top.Flags;
            var form = UnderForm(c);
            if (form != null) flags |= form.Flags;
            return flags & (Catalog.FlagBlocksChains | Catalog.FlagBlocksScarves);
        }

        /// <summary>
        /// Are the wrists covered by sleeves (so a watch or bracelet would clip)? Our photo rule, on
        /// top of Rockstar's (FlagNoWristItems). A catalogue top says so itself; under a jacket the arms
        /// being worn decide (a cut over a T-shirt bares them, a coat doesn't); anything else goes by
        /// the arms too. Gloves don't count: Rockstar's shop keeps a watch over them.
        /// </summary>
        public bool WristsCovered(Catalog c)
        {
            var top = Top(c);
            string arms;
            c.ArmClass.TryGetValue(c.BareArms(comp[3, 0]), out arms);
            if (top == null) return arms == "covered";
            if (top.IsJacket) return arms != "bare";
            return (top.Flags & Catalog.FlagCoversWrists) != 0;
        }

        /// <summary>
        /// Takes off, in place, whatever can't be worn with the top: neckwear, watch, bracelet. A neck
        /// item the shops sell goes into the cut that suits the top (and what is under it), or comes
        /// off when it has none; anything else at the neck goes by the top's tags.
        /// </summary>
        private void DropClashes(Catalog c)
        {
            // Rockstar's equip code checks the neck item against the new top and under-layer: it keeps a
            // cut their check lets stay (the other cuts of a chain are tried, as their alternate
            // versions are), and takes it off otherwise.
            var worn = Neck(c);
            var rule = worn == null ? null : c.Neck(Top(c), comp[8, 0], comp[8, 1]);
            var allowed = rule?.Kept;
            if (allowed != null)
            {
                int cut = c.NeckVersion(worn, allowed);
                if (cut >= 0) Set(7, cut, worn.Texture); else Set(7, c.NeckNone, 0);
            }
            if (Catalog.IsTie(Neck(c)) && c.TieBlockedBy(Top(c))) Set(7, c.NeckNone, 0);   // ours: no tie on an open collar
            int flags = NeckFlags(c);
            string neck = c.NeckKind(comp[7, 0], comp[7, 1]);
            if (allowed == null &&
                ((neck == "chain" && (flags & Catalog.FlagBlocksChains) != 0) ||
                 (neck == "scarf" && (flags & Catalog.FlagBlocksScarves) != 0)))
                Set(7, c.NeckNone, 0);
            if (WristsCovered(c))
            {
                prop[6, 0] = -1;
                prop[7, 0] = -1;
            }
            FitShrinker(c);
        }

        /// <summary>The hair-shrinking mask on while a hat that wants it is worn, and off otherwise (as Rockstar's shop controller does).</summary>
        private void FitShrinker(Catalog c)
        {
            if (c.Shrinker == null) return;
            bool wants = prop[0, 0] >= 0 && c.ShrinksHair(prop[0, 0], prop[0, 1]);
            bool on = comp[1, 0] == c.Shrinker[0] && comp[1, 1] == c.Shrinker[1];
            if (wants && !on) Set(1, c.Shrinker);
            else if (!wants && on) Set(1, 0, 0);
        }

        // The order their combo check goes through the slots in: components by number, then the props.
        private static readonly int[][] CheckOrder =
        {
            new[] { 0, 1 }, new[] { 0, 3 }, new[] { 0, 4 }, new[] { 0, 6 }, new[] { 0, 7 }, new[] { 0, 8 }, new[] { 0, 10 }, new[] { 0, 11 },
            new[] { 1, 0 }, new[] { 1, 1 }, new[] { 1, 2 }, new[] { 1, 6 }, new[] { 1, 7 },
        };

        private int D(bool isProp, int slot) => isProp ? prop[slot, 0] : comp[slot, 0];
        private int T(bool isProp, int slot) => isProp ? prop[slot, 1] : comp[slot, 1];

        private void Put(bool isProp, int slot, int d, int t)
        {
            if (isProp) { prop[slot, 0] = d; prop[slot, 1] = d < 0 ? -1 : t; }
            else Set(slot, d, t);
        }

        /// <summary>
        /// Rockstar's combo check after a part went on (their FORCE_VALID_PED_COMPONENT_COMBO_FOR_ITEM_MP,
        /// as data): every other slot, in their order, whose part their equip check refuses with it gets
        /// their own swap for that pair, else the slot's "none" item if that is fine with it, else the
        /// first thing the player owns that is (in their order), else the default outfit's. The first
        /// thing changed is checked against the slots from its own on, and so on until nothing changes.
        /// Neck items against the top, under-layer and arms are left to the neck tables (DropClashes).
        /// </summary>
        private void Combo(bool isProp, int slot, Catalog c, bool accessoriesOnly = false)
        {
            // Ours: a top put on stays on. A later pass (the under-layer it changed, checked in turn) swapped the
            // chosen top itself for the first top you own (the Gray Vest over a Charcoal T-shirt came out as the
            // T-shirt over the crew T-shirt's cut, the vest's points through it: Joe, 2026-11-29). Their code run
            // on the same try-on keeps the vest (equip.py try). Shoes and the rest it does swap, as theirs does.
            bool keepTop = !isProp && slot == 11;
            int start = 0;
            for (int pass = 0; pass < 16; pass++)
            {
                int nd = D(isProp, slot), nt = T(isProp, slot);
                int[] changed = null;
                for (int i = start; i < CheckOrder.Length; i++)
                {
                    bool wp = CheckOrder[i][0] == 1;
                    int ws = CheckOrder[i][1];
                    if (wp == isProp && ws == slot) continue;
                    if (keepTop && pass > 0 && !wp && ws == 11) continue;
                    if (accessoriesOnly && !wp && ws != 1 && ws != 7) continue;
                    if (!c.Refuses(wp, ws, D(wp, ws), T(wp, ws), isProp, slot, nd, nt)) continue;
                    int[] put = null;
                    var swap = c.SwapOf(wp, ws, D(wp, ws), T(wp, ws), isProp, slot, nd, nt);
                    if (swap != null)
                    {
                        foreach (var set in swap.Sets) Put(set[0] == 1, set[1], set[2], set[3]);
                        put = swap.Altered ?? swap.Sets[0];
                    }
                    else if (wp)
                    {
                        Put(true, ws, -1, 0);       // props: their "none" entry always fits
                        put = new[] { 1, ws, -1, 0 };
                    }
                    else
                    {
                        var search = c.Search(ws);
                        int[] pick = null;
                        if (search != null && search.Dummy != null && !c.Refuses(false, ws, search.Dummy[0], search.Dummy[1], isProp, slot, nd, nt))
                            pick = search.Dummy;
                        if (pick == null && search != null)
                            foreach (var part in search.Order)
                                if (c.OwnsPart(ws, part[0], part[1]) && !c.Refuses(false, ws, part[0], part[1], isProp, slot, nd, nt)) { pick = part; break; }
                        if (pick == null && search != null) pick = search.Default;
                        if (pick == null) continue;
                        Set(ws, pick[0], pick[1]);
                        // Their equip code works the arms out again when the top or under-layer changes
                        // (here: the arms measured for the new pair).
                        if (ws == 8 || ws == 11) RefitArms(c);
                        put = new[] { 0, ws, pick[0], pick[1] };
                    }
                    if (changed == null) changed = put;
                }
                if (changed == null) return;
                isProp = changed[0] == 1;
                slot = changed[1];
                start = 0;
                for (int i = 0; i < CheckOrder.Length; i++)
                    if ((CheckOrder[i][0] == 1) == isProp && CheckOrder[i][1] == slot) { start = i; break; }
            }
        }

        /// <summary>The arms for the top and under-layer now worn (gloves kept in their version for them).</summary>
        private void RefitArms(Catalog c)
        {
            var top = Top(c);
            if (top == null) return;
            var gloves = Gloves(c);
            int arms;
            var form = c.FormAt(comp[8, 0], comp[8, 1]);
            if (top.IsJacket && form != null && c.Fits(top, form.Class, out arms)) Set(3, arms, 0);
            else if (top.IsJacket && c.IsBlankUnder(comp[8, 0]) && c.TakesBare(top, out arms)) Set(3, arms, 0);
            else if (top.Torso != null) Set(3, top.Torso);
            else return;
            if (gloves != null) KeepGloves(gloves, c);
        }

        /// <summary>
        /// Takes off the accessories (and masks) Rockstar's check refuses with each garment worn: the
        /// repair of a look someone walks in with. Garments aren't swapped there (their shop doesn't
        /// check what you walk in with).
        /// </summary>
        private void ComboAll(Catalog c)
        {
            foreach (var slot in Components) if (slot != 1 && slot != 7) Combo(false, slot, c, true);
        }

        private Item Legs(Catalog c) => c.Find(false, 4, comp[4, 0], comp[4, 1]);

        /// <summary>False when the top and the trousers are a pair Rockstar's rules don't allow.</summary>
        public bool TopSuitsLegs(Catalog c) => c.TopSuitsLegs(Top(c), Legs(c));

        /// <summary>Why an item can't go on over this look right now (the menu locks its row), or null.</summary>
        public string LockReason(Item item, Catalog c)
        {
            if (!item.IsProp && item.Slot == 6 && !Wears(item, c) && With(item, c) == null)
                return "These don't go with the trousers you are wearing.";
            // Trousers normally win over the shoes (which go back to the plain pair). A few go with neither
            // your shoes nor the plain pair: trousers cut for one kind of boot.
            if (!item.IsProp && item.Slot == 4 && !Wears(item, c) && With(item, c) == null)
                return "These need the boots that go with them. Put those on first.";
            if (item.IsProp && item.Slot == 0 && !c.HatSuitsHair(item, Hair))
                return "This doesn't fit over your hairstyle.";
            // Rockstar's equip check: a prop that a garment you wear refuses (their code would swap the garment).
            if (item.IsProp && !Wears(item, c) && With(item, c) == null)
                return Why ?? "This doesn't go with what you are wearing.";
            if (item.IsProp && (item.Slot == 6 || item.Slot == 7) && WristsCovered(c))
                return "Your sleeves cover your wrists. Wear a top with shorter sleeves first.";
            if (item.IsGloves && !Wears(item, c) && With(item, c) == null)
                return "These gloves aren't made for the top you are wearing.";
            if (item.IsNeck && !Wears(item, c) && With(item, c) == null)
                return Why ?? "This doesn't go with the top you are wearing.";
            if (item.IsUnderOnly && !Wears(item, c) && c.FormFor(item, Top(c)) == null)
            {
                var top = Top(c);
                return top != null && top.IsJacket
                    ? "This doesn't fit under the jacket you are wearing."
                    : "This is worn under a jacket. Put on a jacket that takes it first.";
            }
            // A top and trousers that aren't worn together (a tux jacket over jeans). Only a choice that
            // makes such a pair is refused: one you walked in with doesn't lock everything else.
            if (!item.IsProp && (item.Slot == 11 || item.Slot == 4) && !Wears(item, c) && TopSuitsLegs(c))
            {
                // Their menu greys out a tux jacket unless the trousers worn now are tux trousers (before
                // their try-on could swap the trousers to make it fit).
                if (item.Slot == 11 && !c.TopSuitsLegs(item, Legs(c)))
                    return "This doesn't go with the trousers you are wearing.";
                var after = With(item, c);
                if (after != null && !after.TopSuitsLegs(c))
                    return item.Slot == 4
                        ? "These don't go with the top you are wearing."
                        : "This doesn't go with the trousers you are wearing.";
            }
            return null;
        }
        private Item Shoes(Catalog c) => c.Find(false, 6, comp[6, 0], comp[6, 1]);

        /// <summary>
        /// Puts the trousers and shoes in the versions this pairing needs (boots cut down under a wide
        /// leg, trousers tucked into a tall boot). False if the two can't be worn together at all.
        /// Garments that aren't in the catalogue are left alone.
        /// </summary>
        private bool FitLegs(Catalog c)
        {
            var legs = Legs(c);
            var shoes = Shoes(c);
            if (legs == null || shoes == null) return true;
            int fit = c.LegFit(legs, shoes);
            if (fit < 0) return false;
            Set(4, c.Part(legs, (fit & 2) != 0));
            Set(6, c.Part(shoes, (fit & 1) != 0));
            return true;
        }

        /// <summary>
        /// What this look has on that `after` doesn't, in words ("jacket", "chain", "watch"...).
        /// `chosen` is the item whose choice led to `after`, if any (changing that slot isn't a loss).
        /// </summary>
        public List<string> Lost(Look after, Catalog c, Item chosen = null)
        {
            var off = new List<string>();
            // Shoes swapped for the plain pair because they don't go with the trousers.
            bool choseShoes = chosen != null && !chosen.IsProp && chosen.Slot == 6;
            if (!choseShoes && Shoes(c) != null && Shoes(c) != after.Shoes(c)) off.Add("shoes");
            var top = Top(c);
            var afterTop = after.Top(c);
            if (top != null && top.IsJacket && (afterTop == null || !afterTop.IsJacket)) off.Add("jacket");
            bool choseNeck = chosen != null && chosen.IsNeck;
            if (!choseNeck && NeckOn(c) && !after.NeckOn(c) && NeckWord(c) != "") off.Add(NeckWord(c));
            bool choseProp = chosen != null && chosen.IsProp;
            foreach (var p in new[] { 0, 1, 2 })
                if (prop[p, 0] >= 0 && after.prop[p, 0] < 0 && !(choseProp && chosen.Slot == p)) off.Add(PropWords[p]);
            if (prop[6, 0] >= 0 && after.prop[6, 0] < 0) off.Add("watch");
            if (prop[7, 0] >= 0 && after.prop[7, 0] < 0) off.Add("bracelet");
            string arms, afterArms;
            c.ArmClass.TryGetValue(comp[3, 0], out arms);
            c.ArmClass.TryGetValue(after.comp[3, 0], out afterArms);
            if (arms == "glove" && afterArms != "glove") off.Add("gloves");
            return off;
        }

        // ---- changes: each returns a new look, or null when it can't be done -----------------------------

        /// <summary>
        /// Puts a glove style back on over whatever arm shape the look has now (the changes below set
        /// bare arms). A style with no version for that shape stays off.
        /// </summary>
        private void KeepGloves(Item gloves, Catalog c)
        {
            int glove;
            if (gloves != null && c.Glove(gloves, c.BareArms(comp[3, 0]), out glove)) Set(3, glove, gloves.Texture);
        }

        private void PutUnder(Form form, Item jacket, Catalog c)
        {
            int arms;
            c.Fits(jacket, form.Class, out arms);
            Set(8, form.Drawable, form.Texture);
            Set(3, arms, 0);
        }

        /// <summary>
        /// Ours, on top of their combo check: a closed top keeps the under-layer its data forces, and a jacket
        /// over an under-layer our photos didn't measure as fitting
        /// it gets its own under-layer back (the one its data pairs it with), with the arms measured for that
        /// pair. Their check swaps in the first under-layer you own that their equip check takes, and the photos
        /// don't always agree: the Gray Vest over a Charcoal T-shirt came out over the crew T-shirt's cut, which
        /// pokes through the vest's points (Joe, 2026-11-29). True if it changed anything.
        /// </summary>
        private bool UnderFits(Catalog c)
        {
            var top = Top(c);
            if (top == null || top.Under == null) return false;
            if (!top.IsJacket)
            {
                // A closed top whose under-layer their check emptied gets the one its data forces back: the Fleece
                // Gilets' long-sleeved top went, and their arms (the data's, made for those sleeves) left the
                // shoulders and upper arms out. Rockstar's equip code works out bare arms for it (113) that our
                // photos never measured; the gilet over its own top was (holes.py tops).
                if (!c.IsBlankUnder(comp[8, 0]) || c.IsBlankUnder(top.Under[0])) return false;
                Set(8, top.Under);
                if (top.Torso != null) Set(3, top.Torso);
                return true;
            }
            var form = c.FormAt(comp[8, 0], comp[8, 1]);
            if (form != null && c.FormAllowed(form, top)) return false;
            int arms;
            if (form == null && c.IsBlankUnder(comp[8, 0]) && c.TakesBare(top, out arms)) return false;
            var own = c.FormAt(top.Under[0], top.Under[1]);
            if (own == null || (comp[8, 0] == own.Drawable && comp[8, 1] == own.Texture)) return false;
            PutUnder(own, top, c);
            return true;
        }

        private void PutTopAlone(Item top)
        {
            Set(11, top.Drawable, top.Texture);
            if (top.Torso != null) Set(3, top.Torso);
            if (top.Under != null) Set(8, top.Under);
            if (top.Decal != null) Set(10, top.Decal); else Set(10, 0, 0);
        }

        /// <summary>
        /// This look with one catalogue item put on, everything that goes with it set, and whatever it
        /// can't be worn with taken off. Null if the item can't go on as things are (an under-layer
        /// garment without a jacket that takes it).
        /// </summary>
        public Look With(Item item, Catalog c)
        {
            var look = WithItem(item, c);
            return look?.NoteFrom(this, c);
        }

        private Look WithItem(Item item, Catalog c)
        {
            Why = null;
            var look = Clone();
            if (item.IsProp)
            {
                // Rockstar's shop greys out watches and bracelets under a top its watch check refuses
                // (whatever is under it); our photos also rule them out where sleeves cover the wrist.
                if ((item.Slot == 6 || item.Slot == 7) && (Top(c) != null && (Top(c).Flags & Catalog.FlagNoWristItems) != 0 || WristsCovered(c)))
                {
                    Why = "Your sleeves cover your wrists.";
                    return null;
                }
                look.prop[item.Slot, 0] = item.Drawable;
                look.prop[item.Slot, 1] = item.Texture;
                look.Combo(true, item.Slot, c);
                look.FitShrinker(c);
                return look;
            }
            var top = Top(c);
            var gloves = Gloves(c);
            if (item.IsNeck)
            {
                if (!look.PutNeck(item, c)) { Why = look.Why; return null; }
                look.Combo(false, 7, c);
                return look;
            }
            if (item.IsGloves)
            {
                // The same style exists once per arm shape: the one for the arms this top needs.
                int glove;
                if (!c.Glove(item, c.BareArms(comp[3, 0]), out glove)) return null;
                look.Set(3, glove, item.Texture);
            }
            else if (item.IsUnderOnly)
            {
                var form = c.FormFor(item, top);
                if (form == null) return null;
                look.PutUnder(form, top, c);
            }
            else if (item.IsJacket)
            {
                // Keep the shirt (or the bare chest) you had; otherwise the jacket's own default. Rockstar's
                // equip code tries the last shirt its shop controller noted first when one jacket replaces
                // another, and after the shirt you wear otherwise.
                Form form;
                if (top != null && top.IsJacket && top.Drawable != item.Drawable)
                    form = LastCut(item, c) ?? c.FormFor(Shirt(c), item);
                else
                    form = c.FormFor(Shirt(c), item) ?? LastCut(item, c);
                int arms;
                look.PutTopAlone(item);
                if (form != null) look.PutUnder(form, item, c);
                else if (c.IsBlankUnder(comp[8, 0]) && c.TakesBare(item, out arms))
                {
                    // Nothing under what you wear now (a bare chest, or a T-shirt with nothing under it):
                    // their equip code leaves the empty under-layer, where the jacket goes over nothing.
                    look.Set(8, c.UnderNone, 0);
                    look.Set(3, arms, 0);
                }
                else
                {
                    // The jacket's own under-layer, with the arms measured for that pair.
                    var own = c.FormAt(look.comp[8, 0], look.comp[8, 1]);
                    if (own != null && c.FormAllowed(own, item)) look.PutUnder(own, item, c);
                }
            }
            else if (item.Slot == 11)
            {
                // A shirt chosen while wearing a jacket goes under the jacket, if it has a cut for it.
                var form = top != null && top.IsJacket ? c.FormFor(item, top) : null;
                if (form != null) look.PutUnder(form, top, c);
                else look.PutTopAlone(item);
            }
            else
            {
                look.Set(item.Slot, item.Drawable, item.Texture);
                // What its data forces on with it (trousers that come with their own boots).
                foreach (var r in c.Requisites(item.Slot, item.Drawable, item.Texture)) look.Set(r[0], r[1], r[2]);
                // A mask whose data forces props (a neck gaiter's cap) brings them, as their try-on does.
                if (item.Slot == 1)
                    foreach (var p in c.ForcedProps(item.Drawable, item.Texture)) { look.prop[p[0], 0] = p[1]; look.prop[p[0], 1] = p[2]; }
                look.Combo(false, item.Slot, c);
                // Our photos on top of their rules: the trousers and shoes in the versions measured clean
                // together, or not at all.
                if (!look.FitLegs(c))
                {
                    Why = item.Slot == 4 ? "These don't go with your shoes." : "These don't go with your trousers.";
                    return null;
                }
                return look;
            }
            if (!item.IsGloves) look.KeepGloves(gloves, c);
            look.DropClashes(c);
            // A shirt that went under the jacket: their check runs on the shirt's cut.
            bool under = item.IsUnderOnly || (!item.IsJacket && item.Slot == 11 && look.comp[11, 0] != item.Drawable);
            look.Combo(false, item.IsGloves ? 3 : under ? 8 : 11, c);
            if (!item.IsGloves && look.UnderFits(c)) look.KeepGloves(gloves, c);
            return look;
        }

        /// <summary>
        /// A neck item on, as Rockstar's shop and equip code put it on: in the cut their shop offers with
        /// this top and under-layer. Where their equip check doesn't then let it stay over the
        /// under-layer (a tie over an open collar, a loose tie over a buttoned one), their code changes
        /// the under-layer first: to the one it picks for anyone, else to the first in its list the
        /// player owns (here: that the jacket was also measured to take). False when nothing does, with
        /// Why set. With a top the shops don't sell, the item goes on as it is sold.
        /// </summary>
        private bool PutNeck(Item item, Catalog c)
        {
            var top = Top(c);
            if (Catalog.IsTie(item) && c.TieBlockedBy(top)) { Why = "Ties don't go with an unbuttoned collar."; return false; }
            var rule = c.Neck(top, comp[8, 0], comp[8, 1]);
            if (rule == null) { Set(7, item.Drawable, item.Texture); return true; }
            int cut = c.NeckVersion(item, rule.Offered);
            if (cut < 0) { Why = "This doesn't go with the top you are wearing."; return false; }
            if (!rule.Kept.Contains(Catalog.PartKey(false, 7, cut, item.Texture)))
            {
                var swap = c.SwapFor(rule, cut, item.Texture);
                Form under = null;
                if (swap != null && top.IsJacket)
                {
                    if (swap.Free != null) under = UsableUnder(c.FormAt(swap.Free[0], swap.Free[1]), top, c, false);
                    if (under == null)
                        foreach (var part in swap.Owned)
                            if ((under = UsableUnder(c.FormAt(part[0], part[1]), top, c, true)) != null) break;
                }
                if (under == null)
                {
                    Why = top.IsJacket ? "You don't own a shirt this goes over that fits under your jacket."
                                       : "This doesn't go with the top you are wearing.";
                    return false;
                }
                var gloves = Gloves(c);
                PutUnder(under, top, c);
                var after = c.Neck(top, comp[8, 0], comp[8, 1]);
                int kept = c.NeckVersion(item, after.Kept);
                if (kept < 0) { Why = "This doesn't go with the top you are wearing."; return false; }
                Set(7, kept, item.Texture);
                // The new shirt brings its own arms: gloves go back on them, and the wrist rule is checked again.
                KeepGloves(gloves, c);
                DropClashes(c);
                return true;
            }
            Set(7, cut, item.Texture);
            return true;
        }

        private static Form UsableUnder(Form form, Item jacket, Catalog c, bool mustOwn)
        {
            if (form == null || !c.FormAllowed(form, jacket)) return null;
            return !mustOwn || c.IsOwned(form.Owner) ? form : null;
        }

        /// <summary>The gloves off: the bare arms they were a version of. Null when not wearing sold gloves.</summary>
        public Look WithoutGloves(Catalog c)
        {
            if (Gloves(c) == null) return null;
            var look = Clone();
            look.Set(3, c.BareArms(comp[3, 0]), 0);
            return look;
        }

        /// <summary>Wearing a mask (anything in the mask slot but the hair-shrinker some hats put on).</summary>
        public bool MaskOn(Catalog c) => comp[1, 0] != 0 && !(c.Shrinker != null && comp[1, 0] == c.Shrinker[0] && comp[1, 1] == c.Shrinker[1]);

        /// <summary>Rockstar's "No Mask" row: the empty mask slot, and their combo check after it. Null without a mask on.</summary>
        public Look WithoutMask(Catalog c)
        {
            if (!MaskOn(c)) return null;
            var look = Clone();
            look.Set(1, 0, 0);
            look.Combo(false, 1, c);
            return look.NoteFrom(this, c);
        }

        /// <summary>Nothing at the neck. Null when there is nothing there already.</summary>
        public Look WithoutNeck(Catalog c)
        {
            if (!NeckOn(c)) return null;
            var look = Clone();
            look.Set(7, c.NeckNone, 0);
            return look;
        }

        /// <summary>
        /// A prop slot's "None" row, as their try-on does it: No Hat also takes off everything their
        /// IS_ITEM_A_HAT calls a hat in any slot, and a biker half-mask; No Earrings also earrings worn
        /// in the neck slot. Then their combo check runs with the slot empty (a mask made to go under a
        /// hat comes off with it).
        /// </summary>
        public Look WithoutProp(int slot, Catalog c)
        {
            var look = Clone();
            look.prop[slot, 0] = -1;
            look.prop[slot, 1] = -1;
            if (slot == 0)
            {
                foreach (var p in Props)
                    if (c.IsA("hat", true, p, prop[p, 0], prop[p, 1])) { look.prop[p, 0] = -1; look.prop[p, 1] = -1; }
                foreach (var s in Components)
                    if (c.IsA("hat", false, s, comp[s, 0], comp[s, 1]))
                    {
                        var none = c.Search(s)?.Dummy;
                        look.Set(s, none != null ? none[0] : 0, none != null ? none[1] : 0);
                    }
                if (c.IsA("bikermask", false, 1, comp[1, 0], comp[1, 1])) look.Set(1, 0, 0);
            }
            if (slot == 2 && c.IsA("earrings", false, 7, comp[7, 0], comp[7, 1])) look.Set(7, 0, 0);
            look.Combo(true, slot, c);
            return look;
        }

        /// <summary>
        /// Rockstar's "No Jacket" row: the last top their shop controller noted comes back out (or the
        /// top version of a noted under-layer); otherwise the top version of the shirt under the jacket;
        /// otherwise their "no top" item (men: the bare chest when the trousers refuse that one).
        /// </summary>
        public Look WithoutJacket(Catalog c)
        {
            var top = Top(c);
            if (!c.IsRockstarJacket(top)) return null;
            Item restore = null;
            if (Last != null && Last[0] == 11) restore = c.Find(false, 11, Last[1], Last[2]);
            else if (Last != null && Last[0] == 8)
            {
                var noted = c.FormAt(Last[1], Last[2]);
                if (noted != null && noted.Owner != null && noted.Owner.Slot == 11) restore = noted.Owner;
            }
            // Their "top version" of the men's empty under-layer is the bare chest (GET_JBIB_FROM_SPECIAL).
            bool bare = c.BareTop != null && restore == null &&
                        (Last != null && Last[0] == 8 ? Last[1] == c.UnderNone : comp[8, 0] == c.UnderNone);
            if (restore == null && !bare)
            {
                var under = UnderForm(c);
                if (under != null && under.Owner != null && under.Owner.Slot == 11) restore = under.Owner;
            }
            var look = Clone();
            if (restore != null) look.PutTopAlone(restore);
            else if (bare)
            {
                look.Set(11, c.BareTop[0]);
                look.Set(3, c.BareTop[1]);
                look.Set(8, c.BareTop[2]);
                look.Set(10, 0, 0);
            }
            else if (c.NoTop != null)
            {
                var parts = c.NoTop;
                if (c.BareTop != null && !c.TopDrawableSuitsLegs(parts[0][0], comp[4, 0])) parts = c.BareTop;
                look.Set(11, parts[0]);
                look.Set(3, parts[1]);
                look.Set(8, parts[2]);
                look.Set(10, 0, 0);
            }
            else return null;
            look.KeepGloves(Gloves(c), c);
            look.DropClashes(c);
            look.Combo(false, 11, c);   // their combo check runs on the top that comes out
            return look.NoteFrom(this, c);
        }

        /// <summary>The jacket over nothing. Null when it isn't a jacket that can be worn like that.</summary>
        public Look WithoutShirt(Catalog c)
        {
            var top = Top(c);
            int arms;
            if (!c.TakesBare(top, out arms) || BareUnderJacket(c)) return null;
            var look = Clone();
            look.Set(8, c.UnderNone, 0);
            look.Set(3, arms, 0);
            look.KeepGloves(Gloves(c), c);
            look.DropClashes(c);
            return look.NoteFrom(this, c);
        }

        /// <summary>
        /// This look made right: a catalogue top gets the arms, under-layer and decal it was measured
        /// with (a jacket keeps what is under it when that fits), and accessories that clash come off.
        /// Fixes what was put on before the rules existed, or with vMenu.
        /// </summary>
        public Look Normalized(Catalog c)
        {
            var look = Clone();
            var top = Top(c);
            if (top != null)
            {
                // What is under a jacket stays when that cut goes under it; otherwise the same garment in
                // a cut that does (an old save can have one that doesn't fit this jacket).
                var form = UnderForm(c);
                var cut = form == null ? null : c.FormAllowed(form, top) ? form : c.FormFor(form.Owner, top);
                int arms;
                if (cut != null) look.PutUnder(cut, top, c);
                else if (BareUnderJacket(c) && c.TakesBare(top, out arms)) look.Set(3, arms, 0);
                else look.PutTopAlone(top);
                if (top.Decal != null) look.Set(10, top.Decal); else look.Set(10, 0, 0);
            }
            if (!look.FitLegs(c))
            {
                var plain = c.Starter(6);
                if (plain != null) { look.Set(6, plain.Drawable, plain.Texture); look.FitLegs(c); }
            }
            look.KeepGloves(Gloves(c), c);
            look.DropClashes(c);
            look.ComboAll(c);
            foreach (var p in Props) look.Combo(true, p, c, true);
            return look;
        }

        /// <summary>"a", "a and b", "a, b and c".</summary>
        public static string Join(List<string> words)
        {
            if (words.Count == 0) return "";
            if (words.Count == 1) return words[0];
            return string.Join(", ", words.GetRange(0, words.Count - 1)) + " and " + words[words.Count - 1];
        }
    }
}
