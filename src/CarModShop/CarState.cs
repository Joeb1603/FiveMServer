using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// The car's look in the effect keys of build.py (m11 = engine level, c0 = primary colour index, p1 =
    /// paint type... see tools/carmod/build.py). Read from the car, applied to the car, compared.
    /// </summary>
    public static class CarState
    {
        // Keys are applied in this order: wheel type before rims, paint type before colour indexes, the
        // colour indexes before the custom colours (a set index would show over them), the extra colours
        // (pearlescent, wheel colour) last, since setting the paint type puts its own pearlescent on.
        private static int Order(string key)
        {
            if (key == "wt") return 0;
            if (key == "p1" || key == "p2") return 1;
            if (key == "c0" || key == "c1") return 2;
            if (key == "cp" || key == "cs") return 3;
            if (key == "x0" || key == "x1") return 4;
            if (key.StartsWith("m")) return 5;
            if (key == "nd") return 7;           // after the neon colour it may keep
            return 6;
        }

        private static readonly string[] Paint = { "p1", "p2", "c0", "c1", "cp", "cs", "x0", "x1" };
        private static readonly string[] Neon = { "nc", "n0", "n1", "n2", "n3" };

        /// <summary>
        /// Every key a row's effect can change on the car, as well as its own ones: what a preview must
        /// note to put back. A paint row sets the paint type, which brings that paint's own pearlescent
        /// (their SET_VEHICLE_MOD_COLOR_1 takes a pearlescent): backing out of a gold metallic left the gold
        /// shine on a black car (Joe, 2026-11-28), because only the row's own keys were noted.
        /// </summary>
        public static HashSet<string> Related(IEnumerable<string> keys)
        {
            var all = new HashSet<string>();
            foreach (var key in keys)
            {
                if (Paint.Contains(key)) { all.UnionWith(Paint); continue; }
                if (key == "nc" || key == "nd" || (key.Length == 2 && key[0] == 'n' && char.IsDigit(key[1]))) { all.UnionWith(Neon); continue; }
                if (key == "wt" || key == "m23" || key == "m24" || key == "v23" || key == "v24")
                {
                    all.UnionWith(new[] { "wt", "m23", "m24", "v23", "v24", "x1" });
                    continue;
                }
                if (key == "xe" || key == "t22") { all.Add("xe"); all.Add("t22"); continue; }
                if (key == "sm" || key == "t20") { all.Add("sm"); all.Add("t20"); continue; }
                all.Add(key);
                int n;
                if ((key[0] == 'm' || key[0] == 'v') && int.TryParse(key.Substring(1), out n)) { all.Add("m" + n); all.Add("v" + n); }
            }
            return all;
        }

        // Their IS_VEHICLE_MOD_SAFE_TO_PRELOAD: the slots that are a model to stream (bumpers, skirts, exhaust,
        // chassis, grille, bonnet, wings, roof, spoiler, front wheels, the Benny's interior and body slots).
        private static readonly HashSet<int> Streamed = new HashSet<int> {
            1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 0, 23,
            25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47 };

        /// <summary>
        /// Asks the game to stream the parts this state would put on that aren't on the car now, as their
        /// preview does before it fits them (PRELOAD_VEHICLE_MOD, then HAS_PRELOAD_MODS_FINISHED). Fitting a
        /// part that isn't loaded leaves that part of the car missing until it is: the bonnet vanished for a
        /// frame on every change (Joe, 2026-11-28). True when something was asked for.
        /// </summary>
        public static bool Preload(int veh, Dictionary<string, int[]> state)
        {
            bool any = false;
            bool bike = IsThisModelABike((uint)GetEntityModel(veh));
            foreach (var pair in state)
            {
                int n;
                if (pair.Key.Length < 2 || pair.Key[0] != 'm' || !int.TryParse(pair.Key.Substring(1), out n)) continue;
                if (pair.Value.Length == 0 || pair.Value[0] < 0) continue;
                if (!Streamed.Contains(n) && !(n == 24 && bike)) continue;
                if (GetVehicleMod(veh, n) == pair.Value[0]) continue;
                PreloadVehicleMod(veh, n, pair.Value[0]);
                any = true;
            }
            return any;
        }

        /// <summary>The car's current value for a key (in the same shape as an effect's).</summary>
        public static int[] Read(int veh, string key)
        {
            int a = 0, b = 0, c = 0;
            switch (key)
            {
                case "c0": GetVehicleColours(veh, ref a, ref b); return new[] { a };
                case "c1": GetVehicleColours(veh, ref a, ref b); return new[] { b };
                case "x0": GetVehicleExtraColours(veh, ref a, ref b); return new[] { a };
                case "x1": GetVehicleExtraColours(veh, ref a, ref b); return new[] { b };
                case "p1": GetVehicleModColor_1(veh, ref a, ref b, ref c); return new[] { a, b, c };
                case "p2": GetVehicleModColor_2(veh, ref a, ref b); return new[] { a, b };
                case "cp":
                    if (!GetIsVehiclePrimaryColourCustom(veh)) return new int[0];
                    GetVehicleCustomPrimaryColour(veh, ref a, ref b, ref c); return new[] { a, b, c };
                case "cs":
                    if (!GetIsVehicleSecondaryColourCustom(veh)) return new int[0];
                    GetVehicleCustomSecondaryColour(veh, ref a, ref b, ref c); return new[] { a, b, c };
                // -1: never tinted. Theirs reads that as "None" (0) before it compares.
                case "tint": return new[] { Math.Max(0, GetVehicleWindowTint(veh)) };
                case "nc":
                case "nd": GetVehicleNeonLightsColour(veh, ref a, ref b, ref c); return new[] { a, b, c };
                case "sm": GetVehicleTyreSmokeColor(veh, ref a, ref b, ref c); return new[] { a, b, c };
                case "pl": return new[] { GetVehicleNumberPlateTextIndex(veh) };
                case "wt": return new[] { GetVehicleWheelType(veh) };
                case "lv": return new[] { GetVehicleLivery(veh) };
                case "lv2": return new[] { GetVehicleRoofLivery(veh) };
                case "xe": return new[] { Function.Call<int>((Hash)0x3DFF319A831E0CDB, veh) };
                case "in": return new[] { ReadColour(0x7D1464D472D32136, veh) };
                case "da": return new[] { ReadColour(0xB7635E80A5C31BFF, veh) };
                case "bp": return new[] { GetVehicleTyresCanBurst(veh) ? 1 : 0 };
            }
            int n;
            if (key.Length > 1 && int.TryParse(key.Substring(1), out n))
            {
                switch (key[0])
                {
                    case 'm': return new[] { GetVehicleMod(veh, n) };
                    case 'v': return new[] { GetVehicleModVariation(veh, n) ? 1 : 0 };
                    case 't': return new[] { IsToggleModOn(veh, n) ? 1 : 0 };
                    case 'n': return new[] { IsVehicleNeonLightEnabled(veh, n) ? 1 : 0 };
                    case 'e': return new[] { IsVehicleExtraTurnedOn(veh, n) ? 1 : 0 };
                }
            }
            return new int[0];
        }

        // Natives the old CitizenFX package has no name for: called by their PC hash
        // (xenon colour, interior colour = extra colour 5, dashboard colour = extra colour 6).
        private static int ReadColour(ulong hash, int veh)
        {
            var colour = new OutputArgument();
            Function.Call((Hash)hash, veh, colour);
            return colour.GetResult<int>();
        }

        /// <summary>Is any neon strip fitted (what is bought: a preview's backup counts first)?</summary>
        public static bool HasNeon(int veh, Dictionary<string, int[]> bought)
        {
            for (int i = 0; i < 4; i++)
            {
                int[] v;
                if (bought == null || !bought.TryGetValue("n" + i, out v)) v = Read(veh, "n" + i);
                if (v.Length > 0 && v[0] == 1) return true;
            }
            return false;
        }

        public static void Apply(int veh, Dictionary<string, int[]> effect)
        {
            SetVehicleModKit(veh, 0);
            int[] wt;
            // A new wheel type needs the rims fitted again, even at the same index (their MOD_WHEELS case).
            wheelTypeChanged = effect.TryGetValue("wt", out wt) && wt.Length > 0 && wt[0] != GetVehicleWheelType(veh);
            foreach (var pair in effect.OrderBy(p => Order(p.Key)))
                Set(veh, pair.Key, pair.Value, effect);
            wheelTypeChanged = false;
        }

        private static bool wheelTypeChanged;

        /// <summary>The keys of `state` whose value differs from the car now.</summary>
        public static Dictionary<string, int[]> Changes(int veh, Dictionary<string, int[]> state)
        {
            var changed = new Dictionary<string, int[]>();
            foreach (var pair in state)
                if (pair.Key == "nd" || !Read(veh, pair.Key).SequenceEqual(pair.Value)) changed[pair.Key] = pair.Value;
            return changed;
        }

        private static void Set(int veh, string key, int[] v, Dictionary<string, int[]> effect)
        {
            int a = 0, b = 0;
            switch (key)
            {
                case "c0": GetVehicleColours(veh, ref a, ref b); if (v.Length > 0) SetVehicleColours(veh, v[0], b); return;
                case "c1": GetVehicleColours(veh, ref a, ref b); if (v.Length > 0) SetVehicleColours(veh, a, v[0]); return;
                case "x0": GetVehicleExtraColours(veh, ref a, ref b); if (v.Length > 0) SetVehicleExtraColours(veh, v[0], b); return;
                case "x1": GetVehicleExtraColours(veh, ref a, ref b); if (v.Length > 0) SetVehicleExtraColours(veh, a, v[0]); return;
                case "p1": if (v.Length >= 3 && v[0] >= 0) SetVehicleModColor_1(veh, v[0], v[1], v[2]); return;
                case "p2": if (v.Length >= 2 && v[0] >= 0) SetVehicleModColor_2(veh, v[0], v[1]); return;
                case "cp":
                    if (v.Length >= 3) SetVehicleCustomPrimaryColour(veh, v[0], v[1], v[2]); else ClearVehicleCustomPrimaryColour(veh);
                    return;
                case "cs":
                    if (v.Length >= 3) SetVehicleCustomSecondaryColour(veh, v[0], v[1], v[2]); else ClearVehicleCustomSecondaryColour(veh);
                    return;
                case "tint": if (v.Length > 0) SetVehicleWindowTint(veh, v[0]); return;
                case "nc": if (v.Length >= 3) SetVehicleNeonLightsColour(veh, v[0], v[1], v[2]); return;
                case "nd":   // a layout row: their first colour, unless the car already has one of the shop's
                    if (v.Length < 3) return;
                    int r = 0, g = 0, bl = 0;
                    GetVehicleNeonLightsColour(veh, ref r, ref g, ref bl);
                    if (!Catalog.NeonColours.Contains(r + "," + g + "," + bl)) SetVehicleNeonLightsColour(veh, v[0], v[1], v[2]);
                    return;
                case "sm": if (v.Length >= 3) SetVehicleTyreSmokeColor(veh, v[0], v[1], v[2]); return;
                case "pl": if (v.Length > 0) SetVehicleNumberPlateTextIndex(veh, v[0]); return;
                case "wt": if (v.Length > 0) SetVehicleWheelType(veh, v[0]); return;
                case "lv": if (v.Length > 0) SetVehicleLivery(veh, v[0]); return;
                case "lv2": if (v.Length > 0) SetVehicleRoofLivery(veh, v[0]); return;
                case "xe": if (v.Length > 0) Function.Call((Hash)0xE41033B25D003A07, veh, v[0]); return;
                case "in": if (v.Length > 0) Function.Call((Hash)0xF40DD601A65F7F19, veh, v[0]); return;
                case "da": if (v.Length > 0) Function.Call((Hash)0x6089CDF6A57F326C, veh, v[0]); return;
                case "bp": if (v.Length > 0) SetVehicleTyresCanBurst(veh, v[0] == 1); return;
            }
            int n;
            if (v.Length == 0 || key.Length < 2 || !int.TryParse(key.Substring(1), out n)) return;
            switch (key[0])
            {
                case 'm':
                    int[] custom;
                    bool hasVariation = effect.TryGetValue("v" + n, out custom) && custom.Length > 0;
                    bool variation = hasVariation ? custom[0] == 1 : GetVehicleModVariation(veh, n);
                    // A part already on the car is left alone: fitting it again reloads it, and the car is
                    // drawn without it until it has (a preview puts back everything it noted, most of it
                    // unchanged). Their SET_CURRENT_VEHICLE_MOD only sets a mod that differs too.
                    bool rims = (n == 23 || n == 24) && wheelTypeChanged;
                    if (!rims && GetVehicleMod(veh, n) == v[0] && (v[0] < 0 || GetVehicleModVariation(veh, n) == variation)) return;
                    if (v[0] < 0) RemoveVehicleMod(veh, n); else SetVehicleMod(veh, n, v[0], variation);
                    return;
                case 'v':
                    if (GetVehicleMod(veh, n) < 0) return;            // no rim of this kind on: nothing to vary
                    if (!effect.ContainsKey("m" + n) && GetVehicleModVariation(veh, n) != (v[0] == 1))
                        SetVehicleMod(veh, n, GetVehicleMod(veh, n), v[0] == 1);
                    return;
                case 't': ToggleVehicleMod(veh, n, v[0] == 1); return;
                case 'n': SetVehicleNeonLightEnabled(veh, n, v[0] == 1); return;
                case 'e': SetVehicleExtra(veh, n, v[0] != 1); return;
            }
        }

        /// <summary>Does the car already have everything this effect would put on it?</summary>
        public static bool Has(int veh, Dictionary<string, int[]> effect, Dictionary<string, int[]> bought = null)
        {
            if (effect.Count == 0) return false;
            foreach (var pair in effect)
            {
                if (pair.Key == "nd") continue;                          // a layout row only keeps the colour
                // A paint row: its colour index says it (a car painted the ordinary way has no paint-list place).
                if (pair.Key == "p1" && effect.ContainsKey("c0")) continue;
                if (pair.Key == "p2" && effect.ContainsKey("c1")) continue;
                // Custom tyres are the rims' variation: a slot with no custom rim on it (a car has no rear one) has none.
                if (pair.Key == "v23" || pair.Key == "v24")
                {
                    string rim = "m" + pair.Key.Substring(1);
                    int[] fitted;
                    if (!effect.ContainsKey(rim))
                    {
                        if (bought == null || !bought.TryGetValue(rim, out fitted)) fitted = Read(veh, rim);
                        if (fitted.Length > 0 && fitted[0] < 0) continue;
                    }
                }
                // Their GET_TYRE_SMOKE_COLOUR_ENUM: a car without coloured smoke has white.
                if (pair.Key == "t20" || pair.Key == "sm")
                {
                    int[] on;
                    if (bought == null || !bought.TryGetValue("t20", out on)) on = Read(veh, "t20");
                    if (on.Length > 0 && on[0] == 0)
                    {
                        int[] smoke;
                        if (effect.TryGetValue("sm", out smoke) && smoke.All(c => c == 255)) continue;
                        return false;
                    }
                }
                int[] now;
                // While a preview is on the car, what was there before it is what is bought.
                if (bought == null || !bought.TryGetValue(pair.Key, out now)) now = Read(veh, pair.Key);
                if (pair.Key == "p1" || pair.Key == "p2")
                {
                    if (now.Length < 2 || pair.Value.Length < 2 || now[0] != pair.Value[0] || now[1] != pair.Value[1]) return false;
                    continue;
                }
                if (!now.SequenceEqual(pair.Value)) return false;
            }
            return true;
        }
    }
}
