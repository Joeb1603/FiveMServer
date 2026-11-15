using System;
using System.Collections.Generic;
using ClothingShop;
using static CitizenFX.Core.Native.API;

// The clothing menu's rules as a command-line filter, for tools/clothing/equipcheck.py. One request
// per line on stdin, one answer per line on stdout:
//
//   load <sex> <resource dir>          read data/catalog_<sex>.tsv and rules_<sex>.tsv
//   own * | own <slot:d:t> ...          what the player owns (* = everything)
//   try <outfit> | <choice> [| <note>]   the look after the choice: "ok <outfit> | <note>" or "lock <why>";
//                                       <note> is the last top / under-jacket note "11:d:t", "8:d:t" or "-"
//
// An outfit is "c3=1:0 c4=10:0 ... p0=2:0" (slots left out are 0:0, or no prop). A choice is a
// catalogue item "c11:4:0" / "p0:2:0", or a menu row without one: "none:p0" (no hat...), "none:c7"
// (no neck item), "nojacket", "noshirt" (a jacket over nothing), "nogloves".
public static class Program
{
    private static Catalog catalog;
    private static HashSet<string> owned;

    public static void Main()
    {
        string line;
        while ((line = Console.In.ReadLine()) != null)
        {
            try { Console.Out.WriteLine(Answer(line.Trim())); }
            catch (Exception e) { Console.Out.WriteLine("error " + e.GetType().Name + ": " + e.Message.Replace('\n', ' ')); }
            Console.Out.Flush();
        }
    }

    private static string Answer(string line)
    {
        if (line.StartsWith("load "))
        {
            var parts = line.Split(new[] { ' ' }, 3);
            ResourceDir = parts[2];
            catalog = Catalog.Get(parts[1]);
            if (catalog == null) return "error no catalogue";
            catalog.IsOwned = i => owned == null || owned.Contains(Key(i)) || (i.Flags & Catalog.FlagStarter) != 0;
            return "ok";
        }
        if (line.StartsWith("own "))
        {
            var rest = line.Substring(4).Trim();
            owned = rest == "*" ? null : new HashSet<string>(rest.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries));
            return "ok";
        }
        if (line.StartsWith("try "))
        {
            var halves = line.Substring(4).Split('|');
            Dress(halves[0]);
            var look = Look.Capture(0);
            look.Last = halves.Length > 2 ? Note(halves[2].Trim()) : null;
            var after = Choose(look, halves[1].Trim());
            if (after == null) return "lock " + (look.Why ?? "");
            return "ok " + Outfit(after) + " | " + (after.Last == null ? "-" : after.Last[0] + ":" + after.Last[1] + ":" + after.Last[2]);
        }
        return "error unknown request";
    }

    /// <summary>"11:d:t" / "8:d:t" / "-": the shop controller's last top / under-jacket note.</summary>
    private static int[] Note(string text)
    {
        if (text == "-" || text == "") return null;
        var p = text.Split(':');
        return new[] { int.Parse(p[0]), int.Parse(p[1]), int.Parse(p[2]) };
    }

    private static string Key(Item i) => (i.IsProp ? "p" : "c") + i.Slot + ":" + i.Drawable + ":" + i.Texture;

    private static Look Choose(Look look, string choice)
    {
        if (choice.StartsWith("none:p")) return look.WithoutProp(int.Parse(choice.Substring(6)), catalog);
        if (choice == "none:c7") return look.WithoutNeck(catalog);
        if (choice == "none:c1") return look.WithoutMask(catalog);
        if (choice == "nojacket") return look.WithoutJacket(catalog);
        if (choice == "noshirt") return look.WithoutShirt(catalog);
        if (choice == "nogloves") return look.WithoutGloves(catalog);
        var p = choice.Split(':');
        var item = catalog.Find(p[0][0] == 'p', int.Parse(p[0].Substring(1)), int.Parse(p[1]), int.Parse(p[2]));
        if (item == null) throw new Exception("not in the catalogue: " + choice);
        var why = look.LockReason(item, catalog);      // the menu's locked rows
        if (why != null) { look.Why = why; return null; }
        return look.With(item, catalog);
    }

    private static void Dress(string outfit)
    {
        Reset();
        foreach (var word in outfit.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
        {
            var kv = word.Split('=');
            var dt = kv[1].Split(':');
            int slot = int.Parse(kv[0].Substring(1)), d = int.Parse(dt[0]), t = int.Parse(dt[1]);
            if (kv[0][0] == 'c') SetPedComponentVariation(0, slot, d, t, 0);
            else SetPedPropIndex(0, slot, d, t, true);
        }
    }

    private static string Outfit(Look look)
    {
        look.Apply(0);
        var words = new List<string>();
        for (int c = 0; c < 12; c++) words.Add("c" + c + "=" + Comp[c, 0] + ":" + Comp[c, 1]);
        foreach (var p in Look.Props)
            if (Prop[p, 0] >= 0) words.Add("p" + p + "=" + Prop[p, 0] + ":" + Prop[p, 1]);
        return string.Join(" ", words);
    }
}
