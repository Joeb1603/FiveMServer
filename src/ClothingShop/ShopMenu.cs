using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>
    /// The clothing shop menu (GTA Online style, NativeUI like the character creator).
    /// pd_clothing's Lua (client/bridge.lua) opens it after moving the ped to the changing spot, and does
    /// everything that touches the server. This side owns the menu, the camera and the ped's clothes while
    /// the menu is open:
    ///   - scrolling previews the highlighted garment, left/right previews its colours;
    ///   - Enter wears an owned item, or asks Lua to buy it (server-validated) and wears it on success;
    ///   - leaving a list puts back what you are really wearing (the "committed" look).
    /// Events: Lua -> C#  pd_clothing:cs:open / buyResult / close / dev
    ///         C# -> Lua  pd_clothing:lua:opened / buy / dirty / closed
    /// </summary>
    public class ShopMenu : BaseScript
    {
        private class Row
        {
            public Garment Garment;      // null for "None" and placeholder rows
            public List<Item> Items;     // the colours shown (all for sale here, or owned ones in the wardrobe)
            public UIMenuListItem List;
            public UIMenuItem Plain;     // "None" / empty placeholder
            public int NoneSlot = -1;    // prop slot cleared by a "None" row
            public UIMenuItem Item => (UIMenuItem)List ?? Plain;
        }

        private class ListMenu
        {
            public UIMenu Menu;
            public string MenuName, Group; // Group null = the wardrobe list of a whole menu
            public bool Wardrobe;
            public int PropSlot = -1;      // offer "None" for this prop slot
            public ShopCamera.Shot Shot;
            public readonly List<Row> Rows = new List<Row>();
        }

        // ---- session state ----
        private bool open;
        private int tier, cash, bank;
        private string version, brand;
        private Catalog catalog;
        private HashSet<string> owned = new HashSet<string>();
        private Look committed;
        private readonly ShopCamera camera = new ShopCamera();
        private int pendingRequest, nextRequest;
        private Item pendingItem;

        // ---- menus ----
        private MenuPool pool;
        private UIMenu main;
        private readonly Dictionary<UIMenu, ListMenu> lists = new Dictionary<UIMenu, ListMenu>();
        private readonly Dictionary<UIMenu, ShopCamera.Shot> shots = new Dictionary<UIMenu, ShopCamera.Shot>();

        // ---- what the poll saw last frame ----
        private UIMenu lastMenu;
        private int lastSelection = -1, lastListIndex = -1;

        private static int Ped => PlayerPedId();

        public ShopMenu()
        {
            EventHandlers["pd_clothing:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_clothing:cs:buyResult"] += new Action<dynamic, dynamic, dynamic, dynamic>(OnBuyResult);
            EventHandlers["pd_clothing:cs:close"] += new Action<dynamic>(reason => Close(false));
            EventHandlers["pd_clothing:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["onResourceStop"] += new Action<string>(name =>
            {
                if (name == GetCurrentResourceName()) camera.Stop();
            });
            Exports.Add("csState", new Func<string>(DescribeState));
        }

        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);
        private static string Money(int v) => "$" + v.ToString("N0", CultureInfo.InvariantCulture);

        // =================================================================================================
        // Opening and closing
        // =================================================================================================

        private async void OnOpen(dynamic tierArg, dynamic brandArg, dynamic bannerArg, dynamic sexArg, dynamic versionArg,
            dynamic ownedArg, dynamic cashArg, dynamic bankArg, dynamic buildArg)
        {
            if (open) Close(false);
            try
            {
                tier = Int(tierArg);
                brand = (string)brandArg;
                string banner = (string)bannerArg;
                version = (string)versionArg;
                cash = Int(cashArg);
                bank = Int(bankArg);

                catalog = Catalog.Get((string)sexArg);
                if (catalog == null) { Opened(false, "The shop has no stock (catalogue missing)."); return; }
                if (catalog.Version != version) { Opened(false, "The shop stock is out of date. Try again after a restart."); return; }
                if (catalog.Build != Int(buildArg)) { Opened(false, "The shop stock was made for a different game build."); return; }

                owned = new HashSet<string>(((string)ownedArg ?? "").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries));

                RequestStreamedTextureDict(banner, false);
                int deadline = GetGameTimer() + 2000;
                while (!HasStreamedTextureDictLoaded(banner) && GetGameTimer() < deadline) await Delay(0);

                committed = Look.Capture(Ped);
                // Fix clashes the player walked in with (worn before the rules, or from vMenu); the
                // session saves the look when they leave, so it stays fixed.
                var clashes = committed.RemoveClashes(Ped, catalog);
                if (clashes.Count > 0) committed = Look.Capture(Ped);
                BuildMenus(banner);
                camera.Start(Ped, ShopCamera.Shot.Full);
                main.Visible = true;
                lastMenu = null;
                pendingRequest = 0;
                open = true;
                Tick += OnTick;
                Opened(true, "");
                if (clashes.Count > 0)
                {
                    TriggerEvent("pd_clothing:lua:dirty");
                    TriggerEvent("pd_clothing:lua:notify", "Took off your " + Look.Join(clashes) +
                        (clashes.Count == 1 ? ": it clashes" : ": they clash") + " with your top.");
                }
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_clothing] menu failed to open: " + e);
                camera.Stop();
                Opened(false, "The shop menu failed to open.");
            }
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_clothing:lua:opened", ok, reason);

        /// <summary>Closes the menu. `byPlayer` = the player backed out (tell Lua); otherwise Lua asked.</summary>
        private void Close(bool byPlayer)
        {
            if (!open) return;
            open = false;
            Tick -= OnTick;
            committed.Apply(Ped); // drop any preview
            pool.CloseAllMenus();
            camera.Stop();
            pendingRequest = 0;
            if (byPlayer) TriggerEvent("pd_clothing:lua:closed");
        }

        // =================================================================================================
        // Menu building
        // =================================================================================================

        private static ShopCamera.Shot ShotFor(string menu, string group)
        {
            switch (menu)
            {
                case "Tops": return ShopCamera.Shot.Upper;
                case "Pants": return ShopCamera.Shot.Lower;
                case "Shoes": return ShopCamera.Shot.Feet;
                case "Hats":
                case "Glasses": return ShopCamera.Shot.Head;
                case "Accessories": return group == "Earrings" ? ShopCamera.Shot.Head : group == null ? ShopCamera.Shot.Full : ShopCamera.Shot.Wrists;
                default: return ShopCamera.Shot.Full;
            }
        }

        private static int PropSlotOf(string menu, string group)
        {
            switch (menu)
            {
                case "Hats": return 0;
                case "Glasses": return 1;
                case "Accessories": return group == "Earrings" ? 2 : group == "Watches" ? 6 : group == "Bracelets" ? 7 : -1;
                default: return -1;
            }
        }

        private void Setup(UIMenu menu, string subtitle)
        {
            if (menu.Subtitle != null) menu.Subtitle.Caption = subtitle.ToUpperInvariant();
            menu.MouseControlsEnabled = false;
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;
            menu.AddInstructionalButton(new InstructionalButton(Control.FrontendRb, "")); // shown as one "Q E Rotate" pair
            menu.AddInstructionalButton(new InstructionalButton(Control.FrontendLb, "Rotate"));
        }

        private void BuildMenus(string banner)
        {
            pool = new MenuPool();
            lists.Clear();
            shots.Clear();

            main = new UIMenu("", brand.ToUpperInvariant(), new System.Drawing.PointF(0, 0), banner, banner, false);
            Setup(main, brand);
            pool.Add(main);
            shots[main] = ShopCamera.Shot.Full;

            Func<Garment, bool> forSale = g => g.Tier == tier;
            foreach (var menuName in Catalog.MenuOrder)
            {
                var groups = catalog.GroupsOf(menuName, forSale);
                if (groups.Count == 0) continue;
                if (groups.Count == 1)
                {
                    var only = pool.AddSubMenu(main, menuName, "Browse " + menuName.ToLowerInvariant() + ".");
                    FillList(NewList(only, menuName, groups[0], false), forSale);
                    continue;
                }
                var category = pool.AddSubMenu(main, menuName, "Browse " + menuName.ToLowerInvariant() + ".");
                Setup(category, menuName);
                shots[category] = ShotFor(menuName, null);
                foreach (var group in groups)
                {
                    var sub = pool.AddSubMenu(category, group, group + ".");
                    FillList(NewList(sub, menuName, group, false), forSale);
                }
            }

            var wardrobe = pool.AddSubMenu(main, "Wardrobe", "Clothes you own, from any shop. Free to wear.");
            Setup(wardrobe, "Wardrobe");
            shots[wardrobe] = ShopCamera.Shot.Full;
            foreach (var menuName in Catalog.MenuOrder)
            {
                var sub = pool.AddSubMenu(wardrobe, menuName, "Your " + menuName.ToLowerInvariant() + ".");
                NewList(sub, menuName, null, true); // filled each time it opens (ownership changes)
            }

            pool.RefreshIndex();
        }

        private ListMenu NewList(UIMenu menu, string menuName, string group, bool wardrobe)
        {
            Setup(menu, group ?? menuName);
            var list = new ListMenu
            {
                Menu = menu, MenuName = menuName, Group = group, Wardrobe = wardrobe,
                PropSlot = PropSlotOf(menuName, group), Shot = ShotFor(menuName, group),
            };
            if (wardrobe && menuName == "Accessories") list.PropSlot = -1; // three slots: no single "None" row
            lists[menu] = list;
            menu.OnListSelect += (sender, item, index) => OnSelect(list, item);
            menu.OnItemSelect += (sender, item, index) => { if (!(item is UIMenuListItem)) OnSelect(list, item); };
            return list;
        }

        private void FillList(ListMenu list, Func<Garment, bool> filter)
        {
            list.Menu.Clear();
            list.Rows.Clear();
            if (list.PropSlot >= 0)
            {
                var none = new UIMenuItem("None", "Take it off.");
                none.SetRightLabel("Free");
                list.Rows.Add(new Row { Plain = none, NoneSlot = list.PropSlot });
                list.Menu.AddItem(none);
            }
            foreach (var g in catalog.Garments)
            {
                if (g.Menu != list.MenuName || (list.Group != null && g.Group != list.Group) || !filter(g)) continue;
                var items = list.Wardrobe ? g.Items.Where(i => owned.Contains(i.Key)).ToList() : g.Items;
                if (items.Count == 0) continue;
                var row = new Row { Garment = g, Items = items };
                row.List = new UIMenuListItem(items[0].Name, Labels(items), 0, "");
                list.Rows.Add(row);
                list.Menu.AddItem(row.List);
                RefreshRow(row);
            }
            if (list.Rows.Count == 0)
            {
                var empty = new UIMenuItem("Nothing here yet", "Buy something in a shop first.") { Enabled = false };
                list.Rows.Add(new Row { Plain = empty });
                list.Menu.AddItem(empty);
            }
            list.Menu.RefreshIndex();
        }

        private List<dynamic> Labels(List<Item> items)
        {
            var labels = new List<dynamic>();
            foreach (var i in items) labels.Add(owned.Contains(i.Key) ? "Owned" : Money(i.Price));
            return labels;
        }

        /// <summary>Row text = the highlighted colour's name; badge if you're wearing it; price or "Owned".</summary>
        private void RefreshRow(Row row)
        {
            if (row.List == null)
            {
                if (row.NoneSlot >= 0)
                    row.Plain.SetLeftBadge(committed.PropEmpty(row.NoneSlot) ? UIMenuItem.BadgeStyle.Clothes : UIMenuItem.BadgeStyle.None);
                return;
            }
            int index = Math.Max(0, Math.Min(row.List.Index, row.Items.Count - 1));
            row.List.Items = Labels(row.Items);
            row.List.Index = index;
            var item = row.Items[index];
            row.List.Text = item.Name;
            bool wearing = committed.Wears(item);
            bool locked = Locked(item);
            row.List.SetLeftBadge(wearing ? UIMenuItem.BadgeStyle.Clothes : locked ? UIMenuItem.BadgeStyle.Lock : UIMenuItem.BadgeStyle.None);
            string colours = row.Items.Count > 1 ? "Colour " + (index + 1) + " of " + row.Items.Count + ". " : "";
            if (locked)
            {
                row.List.Description = "Your sleeves cover your wrists. Wear a top with shorter sleeves first.";
                return;
            }
            string action = wearing ? "You are wearing this." : owned.Contains(item.Key) ? "Owned. Select to wear." : "Select to buy for " + Money(item.Price) + ".";
            var off = wearing ? new List<string>() : committed.TakenOffBy(item, catalog);
            string takes = off.Count > 0 ? " Takes off your " + Look.Join(off) + "." : "";
            row.List.Description = colours + action + takes;
        }

        /// <summary>Watches and bracelets can't go on while the sleeves cover the wrists (they'd clip).</summary>
        private bool Locked(Item item) => item.IsProp && (item.Slot == 6 || item.Slot == 7) && committed.WristsCovered(catalog);

        /// <summary>
        /// Opening a list: highlight what you're wearing (row and colour). If that isn't sold here, the
        /// first garment, not "None" (previewing something new beats taking yours off).
        /// </summary>
        private void PositionOnWorn(ListMenu list)
        {
            int selection = list.Rows.Count > 1 && list.Rows[0].NoneSlot >= 0 && !committed.PropEmpty(list.Rows[0].NoneSlot) ? 1 : 0;
            for (int r = 0; r < list.Rows.Count; r++)
            {
                var row = list.Rows[r];
                if (row.NoneSlot >= 0 && committed.PropEmpty(row.NoneSlot)) { selection = r; break; }
                if (row.Garment == null || !committed.WearsGarment(row.Garment)) continue;
                int texture = committed.TextureOf(row.Garment);
                int index = row.Items.FindIndex(i => i.Texture == texture);
                if (index < 0) continue;
                row.List.Index = index;
                selection = r;
                break;
            }
            list.Menu.CurrentSelection = selection;
            foreach (var row in list.Rows) RefreshRow(row);
            list.Menu.UpdateDescription();
        }

        // =================================================================================================
        // Every frame
        // =================================================================================================

        private async Task OnTick()
        {
            if (!open) return;
            pool.ProcessMenus();
            DrawMoney();
            camera.Update(Ped);
            Poll();
            await Task.FromResult(0);
        }

        // Cash and bank at the top right, where GTA shows your money (the bottom right has the key hints).
        private void DrawMoney()
        {
            DrawRight(Money(cash), 0.015f, 7, 0.62f);
            DrawRight("BANK  " + Money(bank), 0.062f, 4, 0.42f);
        }

        private static void DrawRight(string text, float y, int font, float scale)
        {
            SetTextFont(font);
            SetTextScale(0f, scale);
            SetTextColour(255, 255, 255, 255);
            SetTextOutline();
            SetTextRightJustify(true);
            SetTextWrap(0f, 0.985f);
            BeginTextCommandDisplayText("STRING");
            AddTextComponentSubstringPlayerName(text);
            EndTextCommandDisplayText(0f, y);
        }

        private UIMenu VisibleMenu()
        {
            foreach (var m in pool.ToList()) if (m.Visible) return m;
            return null;
        }

        private Row CurrentRow(ListMenu list)
        {
            int sel = list.Menu.CurrentSelection;
            return sel >= 0 && sel < list.Rows.Count ? list.Rows[sel] : null;
        }

        /// <summary>
        /// Watches which menu is showing and what is highlighted, instead of relying on NativeUI's events
        /// (they differ between keyboard, pad and the dev driver). Any change re-previews.
        /// </summary>
        private void Poll()
        {
            var menu = VisibleMenu();
            if (menu == null)
            {
                if (pendingRequest != 0) { main.Visible = true; return; } // wait for the purchase to finish
                Close(true);
                return;
            }

            ListMenu list;
            lists.TryGetValue(menu, out list);
            if (menu != lastMenu)
            {
                lastMenu = menu;
                if (list != null)
                {
                    if (list.Wardrobe) FillList(list, g => true);
                    PositionOnWorn(list);
                    camera.SetShot(list.Shot);
                }
                else
                {
                    committed.Apply(Ped);
                    ShopCamera.Shot shot;
                    camera.SetShot(shots.TryGetValue(menu, out shot) ? shot : ShopCamera.Shot.Full);
                }
                lastSelection = -1;
            }
            if (list == null) return;

            var row = CurrentRow(list);
            int listIndex = row?.List?.Index ?? -1;
            if (menu.CurrentSelection == lastSelection && listIndex == lastListIndex) return;
            lastSelection = menu.CurrentSelection;
            lastListIndex = listIndex;
            if (row == null) return;
            if (row.List != null) RefreshRow(row);
            menu.UpdateDescription();
            Preview(row);
        }

        private void Preview(Row row)
        {
            committed.Apply(Ped);
            if (row.NoneSlot >= 0) ClearPedProp(Ped, row.NoneSlot);
            else if (row.List != null && !Locked(row.Items[row.List.Index])) Look.Wear(Ped, row.Items[row.List.Index], catalog);
        }

        // =================================================================================================
        // Wearing and buying
        // =================================================================================================

        private void OnSelect(ListMenu list, UIMenuItem selected)
        {
            if (!open) return;
            var row = list.Rows.FirstOrDefault(r => r.Item == selected);
            if (row == null || (row.Garment == null && row.NoneSlot < 0)) return;
            if (pendingRequest != 0) { PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", false); return; }

            if (row.NoneSlot >= 0)
            {
                committed.Apply(Ped);
                ClearPedProp(Ped, row.NoneSlot);
                Commit(list);
                return;
            }

            var item = row.Items[row.List.Index];
            if (committed.Wears(item)) return;
            if (Locked(item)) { PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", false); return; }
            if (owned.Contains(item.Key))
            {
                PutOn(item, list);
                return;
            }
            pendingItem = item;
            pendingRequest = ++nextRequest;
            TriggerEvent("pd_clothing:lua:buy", pendingRequest, item.Key, item.Price, item.Name);
        }

        private void OnBuyResult(dynamic reqArg, dynamic okArg, dynamic cashArg, dynamic bankArg)
        {
            int req = Int(reqArg);
            if (!open || req != pendingRequest) return;
            pendingRequest = 0;
            var item = pendingItem;
            pendingItem = null;
            if (cashArg != null && !(cashArg is bool)) cash = Int(cashArg);
            if (bankArg != null && !(bankArg is bool)) bank = Int(bankArg);

            if (!(bool)okArg)
            {
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", false);
                return;
            }
            PlaySoundFrontend(-1, "PURCHASE", "HUD_LIQUOR_STORE_SOUNDSET", false);
            owned.Add(item.Key);
            ListMenu list;
            lists.TryGetValue(VisibleMenu() ?? main, out list);
            PutOn(item, list);
        }

        /// <summary>Wears an item for real, and says what it took off with it (chain, watch...).</summary>
        private void PutOn(Item item, ListMenu list)
        {
            var off = committed.TakenOffBy(item, catalog);
            committed.Apply(Ped);
            Look.Wear(Ped, item, catalog);
            Commit(list);
            if (off.Count > 0) TriggerEvent("pd_clothing:lua:notify", "Took off your " + Look.Join(off) + " to go with this top.");
        }

        /// <summary>The ped's current clothes become "what you're wearing"; Lua saves them when you leave.</summary>
        private void Commit(ListMenu list)
        {
            committed = Look.Capture(Ped);
            TriggerEvent("pd_clothing:lua:dirty");
            if (list != null) { foreach (var row in list.Rows) RefreshRow(row); list.Menu.UpdateDescription(); }
            if (list != null) { var row = CurrentRow(list); if (row != null) Preview(row); }
        }

        // =================================================================================================
        // Dev driver (GTA ignores synthetic key presses, so devexec drives the menu through this)
        // =================================================================================================

        private void OnDev(dynamic cmdArg, dynamic arg)
        {
            if (!open) return;
            string cmd = (string)cmdArg;
            var menu = VisibleMenu();
            if (menu == null) return;
            int n = 1;
            if (arg != null) int.TryParse(Convert.ToString(arg, CultureInfo.InvariantCulture), out n);
            switch (cmd)
            {
                case "down": menu.CurrentSelection = (menu.CurrentSelection + n) % menu.MenuItems.Count; break;
                case "up": menu.CurrentSelection = ((menu.CurrentSelection - n) % menu.MenuItems.Count + menu.MenuItems.Count) % menu.MenuItems.Count; break;
                case "right": for (int i = 0; i < n; i++) menu.GoRight(); break;
                case "left": for (int i = 0; i < n; i++) menu.GoLeft(); break;
                case "row": menu.CurrentSelection = n; break;
                case "select": menu.SelectItem(); break;
                case "back": menu.GoBack(); break;
                case "open": // "Tops/Shirts": select items by their text, starting from the visible menu
                    foreach (var name in ((string)arg).Split('/'))
                    {
                        var m = VisibleMenu();
                        int idx = m.MenuItems.FindIndex(it => string.Equals(it.Text, name, StringComparison.OrdinalIgnoreCase));
                        if (idx < 0) { Debug.WriteLine("[pd_clothing] dev open: no item " + name); return; }
                        m.CurrentSelection = idx;
                        m.SelectItem();
                    }
                    break;
            }
        }

        private string DescribeState()
        {
            var sb = new StringBuilder();
            sb.Append("open=").Append(open);
            if (!open) return sb.ToString();
            var menu = VisibleMenu();
            sb.Append(" | menu=").Append(menu?.Subtitle.Caption ?? "-");
            if (menu != null && menu.CurrentSelection >= 0 && menu.CurrentSelection < menu.MenuItems.Count)
            {
                var it = menu.MenuItems[menu.CurrentSelection];
                sb.Append(" | sel=").Append(menu.CurrentSelection).Append('/').Append(menu.MenuItems.Count)
                  .Append(" | item=").Append(it.Text);
                var li = it as UIMenuListItem;
                if (li != null) sb.Append(" | value=").Append(li.Items[li.Index]);
                sb.Append(" | badge=").Append(it.LeftBadge).Append(" | desc=").Append(it.Description);
            }
            sb.Append(" | pending=").Append(pendingRequest).Append(" | cash=").Append(cash).Append(" bank=").Append(bank)
              .Append(" | owned=").Append(owned.Count).Append(" | cam=").Append(camera.Describe())
              .Append(" | wearing=").Append(committed.Describe());
            return sb.ToString();
        }
    }
}
