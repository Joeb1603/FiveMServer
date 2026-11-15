using System.Collections.Generic;
using System.IO;

// Stands in for the game's natives so the clothing menu's rules (src/ClothingShop/Catalog.cs and
// Look.cs) run outside the game: one pretend ped whose components and props are plain numbers, and
// resource files read from a folder.
namespace CitizenFX.Core.Native
{
    public static class API
    {
        public static string ResourceDir = ".";
        public static readonly int[,] Comp = new int[12, 3];
        public static readonly int[,] Prop = new int[10, 2];

        public static string GetCurrentResourceName() => "pd_clothing";

        public static string LoadResourceFile(string resource, string path)
        {
            var file = Path.Combine(ResourceDir, path);
            return File.Exists(file) ? File.ReadAllText(file) : null;
        }

        public static int GetPedDrawableVariation(int ped, int slot) => Comp[slot, 0];
        public static int GetPedTextureVariation(int ped, int slot) => Comp[slot, 1];
        public static int GetPedPaletteVariation(int ped, int slot) => Comp[slot, 2];
        public static int GetPedPropIndex(int ped, int slot) => Prop[slot, 0];
        public static int GetPedPropTextureIndex(int ped, int slot) => Prop[slot, 1];

        public static void SetPedComponentVariation(int ped, int slot, int drawable, int texture, int palette)
        {
            Comp[slot, 0] = drawable; Comp[slot, 1] = texture; Comp[slot, 2] = palette;
        }

        public static void SetPedPropIndex(int ped, int slot, int drawable, int texture, bool attach)
        {
            Prop[slot, 0] = drawable; Prop[slot, 1] = texture;
        }

        public static void ClearPedProp(int ped, int slot)
        {
            Prop[slot, 0] = -1; Prop[slot, 1] = -1;
        }

        public static void Reset()
        {
            for (int i = 0; i < 12; i++) { Comp[i, 0] = 0; Comp[i, 1] = 0; Comp[i, 2] = 0; }
            for (int i = 0; i < 10; i++) { Prop[i, 0] = -1; Prop[i, 1] = -1; }
        }
    }
}
