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
        // Components: 3 arms, 4 legs, 6 feet, 7 neck, 8 under-layer, 10 decals, 11 top.
        // Props: 0 hat, 1 glasses, 2 ears, 6 watch, 7 bracelet.
        public static readonly int[] Components = { 3, 4, 6, 7, 8, 10, 11 };
        public static readonly int[] Props = { 0, 1, 2, 6, 7 };

        private readonly int[,] comp = new int[12, 3]; // drawable, texture, palette
        private readonly int[,] prop = new int[8, 2];  // drawable (-1 none), texture

        /// <summary>The hairstyle (component 2's drawable). Only read: some hats don't go over some hair.</summary>
        public int Hair { get; private set; }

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
            return look;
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
        /// Are the wrists covered (so a watch or bracelet would clip)? Gloves always cover them. A
        /// catalogue top says so itself; under a jacket the arms being worn decide (a cut over a T-shirt
        /// bares them, a coat doesn't); anything else goes by the arms too.
        /// </summary>
        public bool WristsCovered(Catalog c)
        {
            if (Gloved(c)) return true;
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
            var worn = Neck(c);
            var allowed = worn == null ? null : c.NeckAllowed(Top(c), comp[8, 0]);
            if (allowed != null)
            {
                int cut = c.NeckVersion(worn, allowed);
                if (cut >= 0) Set(7, cut, worn.Texture); else Set(7, c.NeckNone, 0);
            }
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
        }

        private Item Legs(Catalog c) => c.Find(false, 4, comp[4, 0], comp[4, 1]);

        /// <summary>False when the top and the trousers are a pair Rockstar's rules don't allow.</summary>
        public bool TopSuitsLegs(Catalog c) => c.TopSuitsLegs(Top(c), Legs(c));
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
            var look = Clone();
            if (item.IsProp)
            {
                look.prop[item.Slot, 0] = item.Drawable;
                look.prop[item.Slot, 1] = item.Texture;
                return look;
            }
            var top = Top(c);
            var gloves = Gloves(c);
            if (item.IsNeck)
            {
                // The cut for this top; with a top the shops don't sell, the item as it is sold.
                var allowed = c.NeckAllowed(top, comp[8, 0]);
                int cut = allowed == null ? item.Drawable : c.NeckVersion(item, allowed);
                if (cut < 0) return null;
                look.Set(7, cut, item.Texture);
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
                // Keep the shirt (or the bare chest) you had; otherwise the jacket's own default.
                var form = c.FormFor(Shirt(c), item);
                int arms;
                look.PutTopAlone(item);
                if (form != null) look.PutUnder(form, item, c);
                else if (BareUnderJacket(c) && c.TakesBare(item, out arms))
                {
                    look.Set(8, c.UnderNone, 0);
                    look.Set(3, arms, 0);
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
                if (!look.FitLegs(c))
                {
                    // New trousers win over the shoes: those go back to the plain pair everyone owns
                    // (low shoes go with anything). New shoes that don't suit the trousers don't go on.
                    var plain = c.Starter(6);
                    if (item.Slot != 4 || plain == null) return null;
                    look.Set(6, plain.Drawable, plain.Texture);
                    if (!look.FitLegs(c)) return null;
                }
                return look;
            }
            if (!item.IsGloves) look.KeepGloves(gloves, c);
            look.DropClashes(c);
            return look;
        }

        /// <summary>The gloves off: the bare arms they were a version of. Null when not wearing sold gloves.</summary>
        public Look WithoutGloves(Catalog c)
        {
            if (Gloves(c) == null) return null;
            var look = Clone();
            look.Set(3, c.BareArms(comp[3, 0]), 0);
            return look;
        }

        /// <summary>Nothing at the neck. Null when there is nothing there already.</summary>
        public Look WithoutNeck(Catalog c)
        {
            if (!NeckOn(c)) return null;
            var look = Clone();
            look.Set(7, c.NeckNone, 0);
            return look;
        }

        public Look WithoutProp(int slot)
        {
            var look = Clone();
            look.prop[slot, 0] = -1;
            return look;
        }

        /// <summary>The jacket off, leaving the shirt that was under it as the top. Null without such a shirt.</summary>
        public Look WithoutJacket(Catalog c)
        {
            var shirt = UnderForm(c)?.Owner;
            if (shirt == null || shirt.Slot != 11) return null;
            var look = Clone();
            look.PutTopAlone(shirt);
            look.KeepGloves(Gloves(c), c);
            look.DropClashes(c);
            return look;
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
            return look;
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
