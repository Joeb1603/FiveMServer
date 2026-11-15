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
        // Keys are applied in this order: wheel type before rims, paint type before colour indexes.
        private static int Order(string key)
        {
            if (key == "wt") return 0;
            if (key == "p1" || key == "p2") return 1;
            if (key == "cp" || key == "cs") return 2;
            if (key == "c0" || key == "c1") return 3;
            if (key == "x0" || key == "x1") return 4;
            if (key.StartsWith("m")) return 5;
            return 6;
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
                case "tint": return new[] { GetVehicleWindowTint(veh) };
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

        public static Dictionary<string, int[]> Snapshot(int veh, IEnumerable<string> keys)
        {
            var state = new Dictionary<string, int[]>();
            foreach (var key in keys) state[key] = Read(veh, key);
            return state;
        }

        public static void Apply(int veh, Dictionary<string, int[]> effect)
        {
            SetVehicleModKit(veh, 0);
            foreach (var pair in effect.OrderBy(p => Order(p.Key)))
                Set(veh, pair.Key, pair.Value, effect);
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
                    bool variation = effect.TryGetValue("v" + n, out custom) && custom.Length > 0 && custom[0] == 1;
                    if (v[0] < 0) RemoveVehicleMod(veh, n); else SetVehicleMod(veh, n, v[0], variation);
                    return;
                case 'v':
                    if (!effect.ContainsKey("m" + n)) SetVehicleMod(veh, n, GetVehicleMod(veh, n), v[0] == 1);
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
