using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>
    /// The interaction menu's Style > Accessories (am_pi_menu_header.sch, PIM_UACCE): glasses, hats, masks,
    /// earrings, watches and bracelets the character owns, put on and taken off with the same try-on rules as
    /// the shops (Look.With / WithoutProp / WithoutMask). Lua asks (pd_clothing:cs:accessories /
    /// pd_clothing:cs:accessory) and is answered with pd_clothing:lua:accessories / pd_clothing:lua:accessory.
    /// </summary>
    public class Accessories : BaseScript
    {
        private class Group { public string Name, Menu, Sub; public bool Prop; public int Slot; }

        private static readonly Group[] Groups =
        {
            new Group { Name = "Glasses", Menu = "Glasses", Prop = true, Slot = 1 },     // PIM_TGLAS
            new Group { Name = "Hats", Menu = "Hats", Prop = true, Slot = 0 },           // PIM_THELM
            new Group { Name = "Masks", Menu = "Masks", Prop = false, Slot = 1 },        // PIM_TMASK
            new Group { Name = "Earrings", Menu = "Accessories", Sub = "Earrings", Prop = true, Slot = 2 },
            new Group { Name = "Watches", Menu = "Accessories", Sub = "Watches", Prop = true, Slot = 6 },
            new Group { Name = "Bracelets", Menu = "Accessories", Sub = "Bracelets", Prop = true, Slot = 7 },
        };

        public Accessories()
        {
            EventHandlers["pd_clothing:cs:accessories"] += new Action<dynamic, dynamic, dynamic, dynamic>(OnList);
            EventHandlers["pd_clothing:cs:accessory"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnWear);
        }

        private static int Ped => PlayerPedId();
        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);

        private static Catalog Load(dynamic sexArg, dynamic buildArg, dynamic ownedArg, out HashSet<string> owned)
        {
            owned = new HashSet<string>(((string)ownedArg ?? "").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries));
            var c = Catalog.Get((string)sexArg);
            if (c == null || c.RulesVersion != c.Version || c.Build != Int(buildArg)) return null;
            var set = owned;
            c.IsOwned = i => set.Contains(i.Key) || (i.Flags & Catalog.FlagStarter) != 0;
            return c;
        }

        private static bool InGroup(Item i, Group g) =>
            i.IsProp == g.Prop && i.Slot == g.Slot && i.Menu == g.Menu && (g.Sub == null || i.Group == g.Sub);

        /// <summary>Lines "group\tkey\tname" for each owned item, and "worn\tgroup\tkey" for what is on.</summary>
        private void OnList(dynamic reqArg, dynamic sexArg, dynamic buildArg, dynamic ownedArg)
        {
            var sb = new StringBuilder();
            try
            {
                HashSet<string> owned;
                Catalog c = Load(sexArg, buildArg, ownedArg, out owned);
                if (c != null)
                {
                    foreach (var g in Groups)
                    {
                        var items = c.ByKey.Values.Where(i => InGroup(i, g) && c.IsOwned(i))
                            .OrderBy(i => i.Drawable).ThenBy(i => i.Texture);
                        foreach (var i in items) sb.Append(g.Name).Append('\t').Append(i.Key).Append('\t').Append(i.Name).Append('\n');
                        int d = g.Prop ? GetPedPropIndex(Ped, g.Slot) : GetPedDrawableVariation(Ped, g.Slot);
                        int t = g.Prop ? GetPedPropTextureIndex(Ped, g.Slot) : GetPedTextureVariation(Ped, g.Slot);
                        var worn = d >= 0 ? c.Find(g.Prop, g.Slot, d, t) : null;
                        if (worn != null && InGroup(worn, g)) sb.Append("worn\t").Append(g.Name).Append('\t').Append(worn.Key).Append('\n');
                    }
                }
            }
            catch (Exception e) { Debug.WriteLine("[pd_clothing] accessories failed: " + e); }
            TriggerEvent("pd_clothing:lua:accessories", reqArg, sb.ToString());
        }

        /// <summary>Puts an owned accessory on (key) or takes a group's off ("none:Group"), by the shops' rules.</summary>
        private void OnWear(dynamic reqArg, dynamic sexArg, dynamic buildArg, dynamic ownedArg, dynamic keyArg)
        {
            bool ok = false;
            string message = "";
            try
            {
                HashSet<string> owned;
                Catalog c = Load(sexArg, buildArg, ownedArg, out owned);
                string key = (string)keyArg ?? "";
                var look = Look.Capture(Ped);
                Look next = null;
                if (c == null) message = "Your clothes could not be checked.";
                else if (key.StartsWith("none:"))
                {
                    var g = Groups.FirstOrDefault(x => x.Name == key.Substring(5));
                    if (g != null) next = g.Prop ? look.WithoutProp(g.Slot, c) : (look.WithoutMask(c) ?? look);
                }
                else
                {
                    Item item;
                    if (!c.ByKey.TryGetValue(key, out item) || !c.IsOwned(item)) message = "You don't own that.";
                    else
                    {
                        var reason = look.LockReason(item, c);
                        if (reason != null) message = reason;
                        else next = look.With(item, c);
                    }
                }
                if (next != null)
                {
                    next.Apply(Ped);
                    ok = true;
                }
            }
            catch (Exception e) { Debug.WriteLine("[pd_clothing] accessory failed: " + e); message = "That didn't work."; }
            TriggerEvent("pd_clothing:lua:accessory", reqArg, ok, message);
        }
    }
}
