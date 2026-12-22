using System.Linq;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace PdShared
{
    /// <summary>
    /// What a shop says while its menu is up, the way Rockstar's shops say it: their SETUP_SHOP_INFO_LABEL /
    /// SET_CURRENT_MENU_ITEM_DESCRIPTION(label, 4000) put the text in the highlighted row's description for 4 s
    /// ("Item purchased.", "You cannot afford this item."), and moving to another row ends it. With no menu
    /// drawn it is GTA's help text for 4 s instead. Compiled into each shop's DLL (each csproj links this file);
    /// the shops' Lua sends `<resource>:cs:notice` (pd_core/shared/notice.lua).
    /// </summary>
    public static class MenuNotice
    {
        public const int DurationMs = 4000;

        private static MenuPool pool;
        private static UIMenu menu;
        private static UIMenuItem item;
        private static string before, shown;
        private static int until, shownAt;

        /// <summary>A notice is on a row's description now (what a shop draws under its menu waits).</summary>
        public static bool Showing => item != null;

        /// <summary>The text on the visible menu's highlighted row, or as help text when no menu is drawn.</summary>
        public static void Show(MenuPool menus, string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            Restore();
            pool = menus;
            UIMenu visible = Visible();
            if (visible == null || visible.MenuItems.Count == 0 || visible.CurrentSelection < 0
                || visible.CurrentSelection >= visible.MenuItems.Count)
            {
                Help(text);
                return;
            }
            menu = visible;
            item = visible.MenuItems[visible.CurrentSelection];
            before = item.Description;
            shown = text;
            item.Description = text;
            visible.UpdateDescription();
            shownAt = GetGameTimer();
            until = shownAt + DurationMs;
        }

        /// <summary>Every frame after ProcessMenus: the row gets its own description back after 4 s or once the
        /// highlight moves, the menu closes or another page shows.</summary>
        public static void Tick()
        {
            if (item == null) return;
            if (GetGameTimer() - shownAt < 1000 && Retarget()) return;
            bool moved = !menu.Visible || menu.CurrentSelection < 0 || menu.CurrentSelection >= menu.MenuItems.Count
                         || menu.MenuItems[menu.CurrentSelection] != item;
            if (moved || GetGameTimer() > until) { Restore(); return; }
            if (item.Description != shown && GetGameTimer() - shownAt < 1000)
            {
                // The shop rewrote the row just after the notice (a purchase refreshes its page): that text is
                // what comes back afterwards, the notice stays for its time. Later rewrites (LSC's sell row
                // asking to confirm) are the shop's own and win.
                before = item.Description;
                item.Description = shown;
                menu.UpdateDescription();
            }
        }

        private static UIMenu Visible() => pool?.ToList().FirstOrDefault(m => m.Visible);

        /// <summary>In the notice's first second the shop may rebuild the page it is on (a purchase adds or
        /// re-creates rows, the clothes shop's "No Jacket"): the notice moves to the row now highlighted.</summary>
        private static bool Retarget()
        {
            UIMenu visible = Visible();
            if (visible == null || visible.CurrentSelection < 0 || visible.CurrentSelection >= visible.MenuItems.Count)
                return false;
            UIMenuItem now = visible.MenuItems[visible.CurrentSelection];
            if (visible == menu && now == item) return false;
            if (visible == menu && menu.MenuItems.Contains(item)) return false;   // the player moved: not a rebuild
            string text = shown;
            int at = shownAt;
            if (item.Description == shown) item.Description = before;
            menu = visible;
            item = now;
            before = now.Description;
            shown = text;
            now.Description = text;
            visible.UpdateDescription();
            shownAt = at;
            return true;
        }

        /// <summary>Puts the row's description back now (a menu being rebuilt or closed).</summary>
        public static void Restore()
        {
            if (item == null) return;
            if (item.Description == shown) item.Description = before;   // a later rewrite by the shop stays
            if (menu.Visible) menu.UpdateDescription();
            item = null;
            menu = null;
        }

        /// <summary>GTA's help text (their PRINT_HELP), 4 s; split into 99-character pieces as the text
        /// component takes no more.</summary>
        public static void Help(string text)
        {
            BeginTextCommandDisplayHelp("STRING");
            for (int i = 0; i < text.Length; i += 99)
                AddTextComponentSubstringPlayerName(text.Substring(i, System.Math.Min(99, text.Length - i)));
            EndTextCommandDisplayHelp(0, false, true, DurationMs);
        }
    }
}
