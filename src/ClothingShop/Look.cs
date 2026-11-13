using System.Collections.Generic;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>
    /// The clothing slots the shop touches, captured from the ped and put back. The shop keeps one Look as
    /// "what you are really wearing" and previews on top of it; backing out restores it.
    /// </summary>
    public class Look
    {
        // Components: 3 arms, 4 legs, 6 feet, 7 neck, 8 under-layer, 10 decals, 11 top.
        // Props: 0 hat, 1 glasses, 2 ears, 6 watch, 7 bracelet.
        public static readonly int[] Components = { 3, 4, 6, 7, 8, 10, 11 };
        public static readonly int[] Props = { 0, 1, 2, 6, 7 };

        private readonly int[,] comp = new int[12, 3]; // drawable, texture, palette
        private readonly int[,] prop = new int[8, 2];  // drawable (-1 none), texture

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

        public bool Wears(Item item)
        {
            if (item.IsProp) return prop[item.Slot, 0] == item.Drawable && prop[item.Slot, 1] == item.Texture;
            return comp[item.Slot, 0] == item.Drawable && comp[item.Slot, 1] == item.Texture;
        }

        public bool WearsGarment(Garment g)
        {
            if (g.IsProp) return prop[g.Slot, 0] == g.Drawable;
            return comp[g.Slot, 0] == g.Drawable;
        }

        public int TextureOf(Garment g) => g.IsProp ? prop[g.Slot, 1] : comp[g.Slot, 1];

        public bool PropEmpty(int slot) => prop[slot, 0] < 0;

        public string Describe()
        {
            var parts = new System.Text.StringBuilder();
            foreach (var c in Components) parts.Append("c").Append(c).Append('=').Append(comp[c, 0]).Append(':').Append(comp[c, 1]).Append(' ');
            foreach (var p in Props) parts.Append("p").Append(p).Append('=').Append(prop[p, 0]).Append(':').Append(prop[p, 1]).Append(' ');
            return parts.ToString().TrimEnd();
        }

        // ---- accessory rules (data/rules_<sex>.tsv + the top's flags) ----------------------------------

        /// <summary>
        /// Do this look's sleeves cover the wrists (so a watch or bracelet would clip)? Uses the top's own
        /// flag when it is a catalogue item, otherwise the wrist class of the arms being worn.
        /// </summary>
        public bool WristsCovered(Catalog catalog)
        {
            var top = catalog.Find(false, 11, comp[11, 0], comp[11, 1]);
            if (top != null) return (top.Flags & Catalog.FlagCoversWrists) != 0;
            string arms;
            return catalog.ArmClass.TryGetValue(comp[3, 0], out arms) && arms == "covered";
        }

        /// <summary>
        /// Takes off whatever already clashes with the top being worn (put on before the rules existed,
        /// or with vMenu): a chain or scarf the top blocks, a watch or bracelet under long sleeves.
        /// Returns what came off, in words. Tops that aren't in the catalogue only get the wrist check.
        /// </summary>
        public List<string> RemoveClashes(int ped, Catalog catalog)
        {
            var off = new List<string>();
            var top = catalog.Find(false, 11, comp[11, 0], comp[11, 1]);
            int flags = top != null ? top.Flags : 0;
            string neck = catalog.NeckKind(comp[7, 0], comp[7, 1]);
            if ((neck == "chain" && (flags & Catalog.FlagBlocksChains) != 0) ||
                (neck == "scarf" && (flags & Catalog.FlagBlocksScarves) != 0))
            {
                off.Add(neck);
                SetPedComponentVariation(ped, 7, catalog.NeckNone, 0, 0);
            }
            if (WristsCovered(catalog))
            {
                if (prop[6, 0] >= 0) { off.Add("watch"); ClearPedProp(ped, 6); }
                if (prop[7, 0] >= 0) { off.Add("bracelet"); ClearPedProp(ped, 7); }
            }
            return off;
        }

        /// <summary>What putting this top on would take off this look, in words ("chain", "watch"...).</summary>
        public List<string> TakenOffBy(Item top, Catalog catalog)
        {
            var off = new List<string>();
            if (top.IsProp || top.Slot != 11) return off;
            string neck = catalog.NeckKind(comp[7, 0], comp[7, 1]);
            if (neck == "chain" && (top.Flags & Catalog.FlagBlocksChains) != 0) off.Add("chain");
            if (neck == "scarf" && (top.Flags & Catalog.FlagBlocksScarves) != 0) off.Add("scarf");
            if ((top.Flags & Catalog.FlagCoversWrists) != 0)
            {
                if (prop[6, 0] >= 0) off.Add("watch");
                if (prop[7, 0] >= 0) off.Add("bracelet");
            }
            string arms;
            if (catalog.ArmClass.TryGetValue(comp[3, 0], out arms) && arms == "glove") off.Add("gloves");
            return off;
        }

        /// <summary>
        /// Puts one catalogue item on the ped, with the hidden parts it needs (arms, under-layer, decal),
        /// and takes off whatever would clip with it (a top: chain, scarf, watch and bracelet).
        /// </summary>
        public static void Wear(int ped, Item item, Catalog catalog)
        {
            if (item.IsProp)
            {
                SetPedPropIndex(ped, item.Slot, item.Drawable, item.Texture, true);
                return;
            }
            SetPedComponentVariation(ped, item.Slot, item.Drawable, item.Texture, 0);
            if (item.Slot != 11) return;
            if (item.Torso != null) SetPedComponentVariation(ped, 3, item.Torso[0], item.Torso[1], 0);
            if (item.Under != null) SetPedComponentVariation(ped, 8, item.Under[0], item.Under[1], 0);
            if (item.Decal != null) SetPedComponentVariation(ped, 10, item.Decal[0], item.Decal[1], 0);
            else SetPedComponentVariation(ped, 10, 0, 0, 0);

            string neck = catalog.NeckKind(GetPedDrawableVariation(ped, 7), GetPedTextureVariation(ped, 7));
            if ((neck == "chain" && (item.Flags & Catalog.FlagBlocksChains) != 0) ||
                (neck == "scarf" && (item.Flags & Catalog.FlagBlocksScarves) != 0))
                SetPedComponentVariation(ped, 7, catalog.NeckNone, 0, 0);
            if ((item.Flags & Catalog.FlagCoversWrists) != 0)
            {
                ClearPedProp(ped, 6);
                ClearPedProp(ped, 7);
            }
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
