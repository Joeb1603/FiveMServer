using System;
using System.Collections.Generic;
using System.Globalization;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace PropertyMenu
{
    /// <summary>
    /// Rockstar's script menus for the apartments and garages (their menu_public.sch: SET_MENU_TITLE, then
    /// ADD_MENU_ITEM_TEXT rows with a right-hand text, rows greyed out when not selectable, a description),
    /// drawn with NativeUI. pd_property's Lua decides the rows and what a choice does (their SETUP_* and
    /// HANDLE_* procedures); this only draws and reports the player's keys.
    ///
    /// Events: Lua -> C#  <resource>:cs:menu (id, title, rows, index)  <resource>:cs:close  <resource>:cs:dev
    ///                    <resource>:cs:notice (text: the highlighted row's description for 4 s, as the shops'
    ///                    PDNotice; help text with no menu up)
    ///         C# -> Lua  <resource>:lua:menu (id, action, index)  action: select / back / hover
    /// </summary>
    public class ScriptMenu : BaseScript
    {
        private MenuPool pool;
        private UIMenu menu;
        private string id;
        private int lastIndex = -1;
        private bool open;

        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);
        // Events are named after the resource the DLL runs in (pd_property, pd_interaction), so each has its own.
        private static readonly string Res = GetCurrentResourceName();

        public ScriptMenu()
        {
            EventHandlers[Res + ":cs:menu"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnMenu);
            EventHandlers[Res + ":cs:close"] += new Action(Close);
            EventHandlers[Res + ":cs:dev"] += new Action<dynamic>(OnDev);
            EventHandlers[Res + ":cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(open ? pool : null, t as string));
            Exports.Add("menuState", new Func<string>(() => open && menu != null
                ? $"{id} {menu.CurrentSelection}/{menu.MenuItems.Count}" : "closed"));
        }

        private void OnMenu(dynamic idArg, dynamic titleArg, dynamic rowsArg, dynamic indexArg, dynamic noKeysArg)
        {
            var old = menu;
            menu = null;                       // so its close handler doesn't report a "back"
            if (old != null) old.Visible = false;
            PdShared.MenuNotice.Restore();
            // A pool for this menu alone: they were all kept in one, and it went through every menu ever opened each frame.
            pool = new MenuPool();
            id = (string)idArg;
            string title = ((string)titleArg ?? "").ToUpperInvariant();
            menu = new UIMenu(title, "", new System.Drawing.PointF(0, 0));
            // Their long titles ("SELECT VEHICLE POSITION") fit their banner: shrink ours to fit too.
            if (title.Length > 15) menu.Title.Scale = Math.Max(0.6f, 1.15f * 15f / title.Length);
            // Their menus take the mouse on PC (AM_MP_PROPERTY_INT.sc: SET_MOUSE_CURSOR_THIS_FRAME and
            // HANDLE_CURSOR_HIGHLIGHTED_MENU_ITEMS: a click moves the highlight, a click on the highlighted row
            // chooses it), which NativeUI's mouse controls do too. Off until 2026-11-28 (Joe: "can't move mouse when
            // on menu to leave apartment").
            menu.MouseControlsEnabled = true;
            // Their menu shows no help keys while the phone is up (CAN_MENU_BUTTONS_DISPLAY): a call's menus.
            if (noKeysArg is bool && (bool)noKeysArg) menu.DisableInstructionalButtons(true);
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;
            foreach (dynamic r in rowsArg)
            {
                IDictionary<string, object> row = r;
                string text = row.ContainsKey("text") ? (string)row["text"] : "";
                string desc = row.ContainsKey("desc") ? (string)row["desc"] : "";
                var item = new UIMenuItem(text, desc);
                if (row.ContainsKey("right") && !string.IsNullOrEmpty((string)row["right"])) item.SetRightLabel((string)row["right"]);
                if (row.ContainsKey("enabled") && !(bool)row["enabled"]) item.Enabled = false;
                if (row.ContainsKey("badge") && (string)row["badge"] == "tick") item.SetRightBadge(UIMenuItem.BadgeStyle.Tick);
                menu.AddItem(item);
            }
            menu.OnItemSelect += (sender, item, chosen) =>
            {
                if (item.Enabled) TriggerEvent(Res + ":lua:menu", id, "select", chosen);
            };
            menu.OnMenuClose += sender => { if (open && sender == menu) Back(); };
            pool.Add(menu);
            int index = Int(indexArg);
            menu.RefreshIndex();
            if (index >= 0 && index < menu.MenuItems.Count) menu.CurrentSelection = index;
            lastIndex = menu.CurrentSelection;
            menu.Visible = true;
            if (!open) { open = true; Tick += OnTick; }
        }

        /// <summary>The player backed out: the same clearing up as Close, then Lua is told.</summary>
        private void Back()
        {
            open = false;
            Tick -= OnTick;
            PdShared.MenuNotice.Restore();
            int at = menu.CurrentSelection;
            menu = null;
            TriggerEvent(Res + ":lua:menu", id, "back", at);
        }

        private void Close()
        {
            if (!open) return;
            open = false;
            Tick -= OnTick;
            PdShared.MenuNotice.Restore();
            var old = menu;
            menu = null;
            if (old != null) old.Visible = false;
        }

        private async System.Threading.Tasks.Task OnTick()
        {
            if (!open || menu == null) return;
            pool.ProcessMenus();
            if (!open) return;                  // backed out just now
            PdShared.MenuNotice.Tick();
            if (menu != null && menu.Visible && menu.CurrentSelection != lastIndex)
            {
                lastIndex = menu.CurrentSelection;
                TriggerEvent(Res + ":lua:menu", id, "hover", lastIndex);
            }
            await System.Threading.Tasks.Task.FromResult(0);
        }

        /// <summary>Dev driver: "up", "down", "select", "back", or a row number to highlight.</summary>
        private void OnDev(dynamic whatArg)
        {
            if (!open || menu == null) return;
            string what = (string)whatArg;
            int count = menu.MenuItems.Count;
            if (what == "down") menu.CurrentSelection = (menu.CurrentSelection + 1) % Math.Max(count, 1);
            else if (what == "up") menu.CurrentSelection = (menu.CurrentSelection - 1 + count) % Math.Max(count, 1);
            else if (what == "select")
            {
                var item = count > 0 ? menu.MenuItems[menu.CurrentSelection] : null;
                if (item != null && item.Enabled) TriggerEvent(Res + ":lua:menu", id, "select", menu.CurrentSelection);
            }
            else if (what == "back") { var m = menu; Back(); m.Visible = false; }
            else if (int.TryParse(what, out int row) && row >= 1 && row <= count) menu.CurrentSelection = row - 1;
        }
    }
}
