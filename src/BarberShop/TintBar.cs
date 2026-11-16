using System.Collections.Generic;
using static CitizenFX.Core.Native.API;

namespace BarberShop
{
    /// <summary>
    /// Their colour bar under the menu: the game's own COLOUR_SWITCHER_01 (colours and opacity) and _02 (hair
    /// highlights) scaleform movies, filled as their BUILD_NGMP_TINT_MENU fills them (SET_IS_PC, SET_TITLE with the
    /// opacity title, "Color (n of m)" and the opacity value, SET_DATA_SLOT per colour with its RGB,
    /// DISPLAY_VIEW, SET_HIGHLIGHT, SHOW_OPACITY) and drawn where theirs is: centred 0.255 below the menu's
    /// bottom, the menu's width, 0.5972 high.
    /// </summary>
    public class TintBar
    {
        private const float CentreYBelowMenu = 0.255f, Height = 0.5972f;   // their mpng_centreY_01 / mpng_height_01
        // Their menu's "final Y" is a little lower than NativeUI's last row: measured on a 1920x1080 screenshot,
        // the panel started 25 px above the last row's bottom; this puts it just below it.
        private const float BelowNativeUi = 0.03f;
        private int colours, highlights;
        private bool shown, highlightShown;

        public bool Loaded => colours != 0 && HasScaleformMovieLoaded(colours) && highlights != 0 && HasScaleformMovieLoaded(highlights);

        public void Request()
        {
            if (colours == 0) colours = RequestScaleformMovie("COLOUR_SWITCHER_01");
            if (highlights == 0) highlights = RequestScaleformMovie("COLOUR_SWITCHER_02");
        }

        public void Release()
        {
            if (colours != 0) SetScaleformMovieAsNoLongerNeeded(ref colours);
            if (highlights != 0) SetScaleformMovieAsNoLongerNeeded(ref highlights);
            colours = highlights = 0;
            shown = highlightShown = false;
        }

        public void Hide() { shown = highlightShown = false; }

        private static void Call(int movie, string method) { BeginScaleformMovieMethod(movie, method); EndScaleformMovieMethod(); }

        private static void Clear(int movie)
        {
            BeginScaleformMovieMethod(movie, "SET_IS_PC");
            ScaleformMovieMethodAddParamBool(IsInputDisabled(2));
            EndScaleformMovieMethod();
            Call(movie, "SET_DATA_SLOT_EMPTY");
            Call(movie, "SET_TITLE");
        }

        private static void Fill(int movie, string title, string colourLabel, int index, int count, float opacity,
            List<int> palette, bool hair)
        {
            BeginScaleformMovieMethod(movie, "SET_TITLE");
            ScaleformMovieMethodAddParamTextureNameString(title);
            if (index >= 0 && count > 0)
            {
                BeginTextCommandScaleformString(colourLabel);
                AddTextComponentInteger(index + 1);
                AddTextComponentInteger(count);
                EndTextCommandScaleformString();
            }
            if (opacity >= 0f) ScaleformMovieMethodAddParamFloat(opacity);
            EndScaleformMovieMethod();
            if (index < 0) return;
            for (int i = 0; i < palette.Count; i++)
            {
                int[] rgb;
                if (!(hair ? Catalog.HairRgb : Catalog.MakeupRgb).TryGetValue(palette[i], out rgb)) rgb = new[] { 0, 0, 0 };
                BeginScaleformMovieMethod(movie, "SET_DATA_SLOT");
                ScaleformMovieMethodAddParamInt(i);
                ScaleformMovieMethodAddParamInt(rgb[0]);
                ScaleformMovieMethodAddParamInt(rgb[1]);
                ScaleformMovieMethodAddParamInt(rgb[2]);
                EndScaleformMovieMethod();
            }
            Call(movie, "DISPLAY_VIEW");
            BeginScaleformMovieMethod(movie, "SET_HIGHLIGHT");
            ScaleformMovieMethodAddParamInt(index);
            EndScaleformMovieMethod();
        }

        /// <summary>
        /// Shows the bar for a row. `colour`: 0 none, 1 colour, 2 colour and highlight; `opacity` -1 = no opacity
        /// bar, else 0-1 of their range; `editingHighlight`: X switched the bumpers to the highlight.
        /// </summary>
        public void Show(Row row, List<int> palette, int tint1, int tint2, float opacity, bool editingHighlight)
        {
            if (!Loaded) return;
            bool hair = row.Menu == "HME_NGMP_HAIR" || row.Menu == "HME_NGMP_BEARD" || row.Menu == "HME_NGMP_CHEST" || row.Menu == "HME_NGMP_EYEBROWS";
            int index1 = row.Colour > 0 ? palette.IndexOf(tint1) : -1;
            if (row.Colour > 0 && index1 < 0) index1 = 0;
            string opacityTitle = row.Opacity ? Catalog.Text("FACE_OPAC") : "";
            float opacityValue = row.Opacity ? opacity * 100f : -1f;
            Clear(colours);
            Fill(colours, opacityTitle, "FACE_COLOUR", index1, row.Colour > 0 ? palette.Count : -1, opacityValue, palette, hair);
            if (!row.Opacity)
            {
                // Theirs: no opacity line -> SHOW_OPACITY(false, not editing the highlight).
                BeginScaleformMovieMethod(colours, "SHOW_OPACITY");
                ScaleformMovieMethodAddParamBool(false);
                ScaleformMovieMethodAddParamBool(!editingHighlight);
                EndScaleformMovieMethod();
            }
            shown = row.Colour > 0 || row.Opacity;
            highlightShown = row.Colour == 2 && editingHighlight;
            if (highlightShown)
            {
                int index2 = palette.IndexOf(tint2);
                if (index2 < 0) index2 = 0;
                Clear(highlights);
                Fill(highlights, "", "FACE_COLHILI", index2, palette.Count, -1f, palette, true);
            }
        }

        /// <summary>Every frame while shown: drawn below the menu, whose bottom is `menuBottom` (0-1 of the
        /// screen height), centred on it horizontally (`centreX`, `width`: 0-1 of the screen width).</summary>
        public void Draw(float centreX, float menuBottom, float width)
        {
            if (!shown || !Loaded) return;
            SetScriptGfxAlign(76, 84);   // left, top: their UI_ALIGN_LEFT, UI_ALIGN_TOP
            SetScriptGfxAlignParams(0f, 0f, 0f, 0f);
            DrawScaleformMovie(colours, centreX, menuBottom + BelowNativeUi + CentreYBelowMenu, width, Height, 255, 255, 255, 255, 0);
            if (highlightShown) DrawScaleformMovie(highlights, centreX, menuBottom + BelowNativeUi + CentreYBelowMenu, width, Height, 255, 255, 255, 255, 0);
            ResetScriptGfxAlign();
        }
    }
}
