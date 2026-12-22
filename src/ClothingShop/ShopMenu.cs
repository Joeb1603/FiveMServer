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
    /// What a choice does to the rest of the outfit (Look.With) is shown in the row's description first.
    /// Events: Lua -> C#  pd_clothing:cs:open / buyResult / close / dev
    ///         C# -> Lua  pd_clothing:lua:opened / buy / dirty / closed
    /// </summary>
    public class ShopMenu : BaseScript
    {
        private enum Special { None, NoProp, NoJacket, NoShirt, NoGloves, NoNeck, NoMask, Empty }

        private class Row
        {
            public Garment Garment;      // null for the special rows
            public List<Item> Items;     // the colours shown (all for sale here, or owned ones in the wardrobe)
            public UIMenuListItem List;
            public UIMenuItem Plain;     // special rows
            public Special Special;
            public int PropSlot = -1;    // prop slot cleared by a NoProp row
            public bool Wardrobe;        // in a wardrobe list (everything owned and free)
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
        // The apartment wardrobe (wardrobe_mp.sc): only owned clothes, free, plus Online's saved outfits.
        private bool wardrobeMode, paused;
        private UIMenu outfitsMenu, saveMenu;
        private const int OutfitSlots = 20;           // MAX_CUSTOM_OUTFIT_SLOTS_FOR_PLAYER
        private readonly string[] outfitNames = new string[OutfitSlots];
        private readonly List<int> outfitRows = new List<int>();
        private int confirmSlot = -1;
        private int tier, cash, bank;
        private string version, brand;
        private Catalog catalog;
        private HashSet<string> owned = new HashSet<string>();
        private Look committed;
        private readonly ShopCamera camera = new ShopCamera();
        private int pendingRequest, nextRequest, pendingSince;
        private const int AnswerTimeout = 20000;
        /// <summary>No answer for a long while: the player may leave (it stays blocked for buying: it may still come).</summary>
        private bool Stalled => pendingRequest != 0 && GetGameTimer() - pendingSince > AnswerTimeout;
        private UIMenu wardrobe;            // the shop's Wardrobe page, and how much was owned when its pages were made
        private int wardrobeOwned;
        private int deleteSlot = -1;        // the outfit asked about before it is deleted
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
            EventHandlers["pd_clothing:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_clothing:cs:outfits"] += new Action<dynamic>(arg => { ParseOutfits(arg); if (open && wardrobeMode) FillOutfits(); });
            EventHandlers["pd_clothing:cs:refresh"] += new Action(OnRefresh);
            EventHandlers["pd_clothing:cs:pause"] += new Action<dynamic>(arg => { paused = arg == true; });
            EventHandlers["pd_clothing:cs:buyResult"] += new Action<dynamic, dynamic, dynamic, dynamic>(OnBuyResult);
            EventHandlers["pd_clothing:cs:close"] += new Action<dynamic>(reason => Close(false));
            EventHandlers["pd_clothing:cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(pool, t as string));
            EventHandlers["pd_clothing:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["pd_clothing:cs:fix"] += new Action<dynamic, dynamic>(OnFix);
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
            dynamic ownedArg, dynamic cashArg, dynamic bankArg, dynamic buildArg, dynamic modeArg, dynamic outfitsArg)
        {
            if (open) Close(false);
            try
            {
                wardrobeMode = (modeArg as string) == "wardrobe";
                paused = false;
                confirmSlot = deleteSlot = -1;
                wardrobe = null;
                ParseOutfits(outfitsArg);
                tier = Int(tierArg);
                brand = (string)brandArg;
                string banner = (string)bannerArg;
                version = (string)versionArg;
                cash = Int(cashArg);
                bank = Int(bankArg);

                catalog = Catalog.Get((string)sexArg);
                if (catalog == null) { Opened(false, "The shop has no stock (catalogue missing)."); return; }
                if (catalog.Version != version || catalog.RulesVersion != version) { Opened(false, "The shop stock is out of date. Try again after a restart."); return; }
                if (catalog.Build != Int(buildArg)) { Opened(false, "The shop stock was made for a different game build."); return; }

                owned = new HashSet<string>(((string)ownedArg ?? "").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries));
                // Rockstar's equip code only swaps in an under-layer the player owns (a closed collar under a tie).
                catalog.IsOwned = i => owned.Contains(i.Key) || (i.Flags & Catalog.FlagStarter) != 0;

                if (!string.IsNullOrEmpty(banner))
                {
                    RequestStreamedTextureDict(banner, false);
                    int deadline = GetGameTimer() + 2000;
                    while (!HasStreamedTextureDictLoaded(banner) && GetGameTimer() < deadline) await Delay(0);
                }

                // Make the look the player walked in with right (worn before the rules, or from vMenu):
                // a top gets the arms and under-layer it was measured with, clashing accessories come
                // off. The session saves the look when they leave, so it stays fixed.
                var walkedIn = Look.Capture(Ped);
                committed = walkedIn.Normalized(catalog);
                // Rockstar's last top / under-jacket note lasts the whole session: kept here between
                // visits, and taken afresh when the top changed elsewhere (wardrobe, vMenu, a job).
                if (noteTop != null && System.Linq.Enumerable.SequenceEqual(noteTop, committed.TopPart)) committed.Last = note;
                else committed.NoteNow(catalog);
                var lost = walkedIn.Lost(committed, catalog);
                bool changed = !committed.Same(walkedIn);
                if (changed) committed.Apply(Ped);

                BuildMenus(banner);
                camera.Start(Ped, ShopCamera.Shot.Full);
                main.Visible = true;
                lastMenu = null;
                pendingRequest = 0;
                open = true;
                Tick += OnTick;
                Opened(true, "");
                if (changed) TriggerEvent("pd_clothing:lua:dirty");
                if (lost.Count > 0)
                    TriggerEvent("pd_clothing:lua:notify", "Took off your " + Look.Join(lost) +
                        (lost.Count == 1 ? ": it clashes" : ": they clash") + " with your top.");
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_clothing] menu failed to open: " + e);
                camera.Stop();
                Opened(false, "The shop menu failed to open.");
            }
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_clothing:lua:opened", ok, reason);

        /// <summary>
        /// Outside a shop (client/fix.lua, once after loading in): make the look the ped is wearing right
        /// the same way a shop does on entering, and tell Lua to save it if anything changed.
        /// </summary>
        private void OnFix(dynamic sexArg, dynamic buildArg)
        {
            if (open) return;
            try
            {
                var rules = Catalog.Get((string)sexArg);
                if (rules == null || rules.RulesVersion != rules.Version || rules.Build != Int(buildArg)) return;
                var worn = Look.Capture(Ped);
                var right = worn.Normalized(rules);
                if (right.Same(worn)) return;
                right.Apply(Ped);
                TriggerEvent("pd_clothing:lua:fixed", Look.Join(worn.Lost(right, rules)));
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_clothing] outfit check failed: " + e);
            }
        }

        /// <summary>Closes the menu. `byPlayer` = the player backed out (tell Lua); otherwise Lua asked.</summary>
        private void Close(bool byPlayer)
        {
            PdShared.MenuNotice.Restore();
            PdShared.ShopCash.Stop();
            // Lua closing after the player backed out: the screen is faded out now, the shop camera can go.
            if (!open) { camera.Stop(); return; }
            open = false;
            Tick -= OnTick;
            committed.Apply(Ped); // drop any preview
            pool.CloseAllMenus();
            pendingRequest = 0;
            // The player backed out: the camera stays until Lua has faded out (it closes the menu again then).
            // Stopped here, the gameplay camera showed the player in the changing area for half a second while the
            // screen faded (2026-11-30).
            if (byPlayer) { TriggerEvent("pd_clothing:lua:closed"); return; }
            camera.Stop();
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
                case "Masks":
                case "Glasses": return ShopCamera.Shot.Head;
                case "Accessories":
                    if (group == null) return ShopCamera.Shot.Full;
                    if (group == "Earrings") return ShopCamera.Shot.Head;
                    return IsNeckGroup(group) ? ShopCamera.Shot.Upper : ShopCamera.Shot.Wrists;
                default: return ShopCamera.Shot.Full;
            }
        }

        private static bool IsNeckGroup(string group) =>
            group == "Chains" || group == "Necklaces" || group == "Scarves" || group == "Ties";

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

        private bool ForSale(Garment g) => g.Tier == tier;

        private void BuildMenus(string banner)
        {
            pool = new MenuPool();
            lists.Clear();
            shots.Clear();
            if (wardrobeMode) { BuildWardrobe(); return; }

            main = new UIMenu("", brand.ToUpperInvariant(), new System.Drawing.PointF(0, 0), banner, banner, false);
            Setup(main, brand);
            pool.Add(main);
            shots[main] = ShopCamera.Shot.Full;

            foreach (var menuName in Catalog.MenuOrder)
            {
                var groups = catalog.GroupsOf(menuName, ForSale);
                if (groups.Count == 0) continue;
                if (groups.Count == 1)
                {
                    var only = pool.AddSubMenu(main, menuName, "Browse " + menuName.ToLowerInvariant() + ".");
                    FillList(NewList(only, menuName, groups[0], false));
                    continue;
                }
                var category = pool.AddSubMenu(main, menuName, "Browse " + menuName.ToLowerInvariant() + ".");
                Setup(category, menuName);
                shots[category] = ShotFor(menuName, null);
                foreach (var group in groups)
                {
                    var sub = pool.AddSubMenu(category, group, group + ".");
                    FillList(NewList(sub, menuName, group, false));
                }
            }

            wardrobe = pool.AddSubMenu(main, "Wardrobe", "Clothes you own, from any shop. Free to wear.");
            Setup(wardrobe, "Wardrobe");
            shots[wardrobe] = ShopCamera.Shot.Full;
            AddWardrobeMenus(wardrobe);
            wardrobeOwned = owned.Count;

            pool.RefreshIndex();
        }

        /// <summary>
        /// The owned clothes, menu by menu. A menu with several groups (Accessories: hats, glasses, watches...)
        /// gets one list per group you own something in, as the shop's own menus (feedback 2026-11-17: every
        /// accessory on one page). Lists are filled each time they open (ownership changes).
        /// </summary>
        private void AddWardrobeMenus(UIMenu parent)
        {
            foreach (var menuName in Catalog.MenuOrder)
            {
                var groups = catalog.GroupsOf(menuName, g => g.Items.Any(i => owned.Contains(i.Key)));
                if (groups.Count <= 1)
                {
                    var sub = pool.AddSubMenu(parent, menuName, "Your " + menuName.ToLowerInvariant() + ".");
                    NewList(sub, menuName, null, true);
                    continue;
                }
                var category = pool.AddSubMenu(parent, menuName, "Your " + menuName.ToLowerInvariant() + ".");
                Setup(category, menuName);
                shots[category] = ShotFor(menuName, null);
                foreach (var group in groups)
                {
                    var sub = pool.AddSubMenu(category, group, "Your " + group.ToLowerInvariant() + ".");
                    NewList(sub, menuName, group, true);
                }
            }
        }

        // ---- the apartment wardrobe -------------------------------------------------------------------

        /// <summary>Their wardrobe: the player's name as the header (INIT_PIM_MENU_HEADER), the outfits, then
        /// every menu of owned clothes.</summary>
        private void BuildWardrobe()
        {
            string name = GetPlayerName(PlayerId()) ?? "";
            main = new UIMenu(name, "WARDROBE");
            if (name.Length > 15) main.Title.Scale = Math.Max(0.5f, 1.15f * 15f / name.Length);   // as src/PropertyMenu
            Setup(main, "Wardrobe");
            pool.Add(main);
            shots[main] = ShopCamera.Shot.Full;

            outfitsMenu = pool.AddSubMenu(main, "Outfits", "Your saved outfits.");
            Setup(outfitsMenu, "Outfits");
            shots[outfitsMenu] = ShopCamera.Shot.Full;
            outfitsMenu.OnItemSelect += (sender, item, index) =>
            {
                if (index < 0 || index >= outfitRows.Count || outfitRows[index] < 0) return;
                TriggerEvent("pd_clothing:lua:outfit", "wear", outfitRows[index], "");
            };

            saveMenu = pool.AddSubMenu(main, "Save Outfit", "Save what you are wearing as an outfit.");
            Setup(saveMenu, "Save Outfit");
            shots[saveMenu] = ShopCamera.Shot.Full;
            saveMenu.AddInstructionalButton(new InstructionalButton(Control.FrontendX, "Rename"));
            saveMenu.AddInstructionalButton(new InstructionalButton(Control.FrontendY, "Delete"));
            for (int i = 0; i < OutfitSlots; i++) saveMenu.AddItem(new UIMenuItem("", ""));
            saveMenu.OnItemSelect += (sender, item, index) => OnSaveSlot(index);
            FillOutfits();

            AddWardrobeMenus(main);
            pool.RefreshIndex();
        }

        private void ParseOutfits(dynamic arg)
        {
            for (int i = 0; i < OutfitSlots; i++) outfitNames[i] = null;
            foreach (var line in ((arg as string) ?? "").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                var parts = line.Split(new[] { '\t' }, 2);
                int slot;
                if (parts.Length == 2 && int.TryParse(parts[0], out slot) && slot >= 0 && slot < OutfitSlots) outfitNames[slot] = parts[1];
            }
        }

        private void FillOutfits()
        {
            if (outfitsMenu == null) return;
            int keep = outfitsMenu.CurrentSelection;
            outfitsMenu.Clear();
            outfitRows.Clear();
            for (int i = 0; i < OutfitSlots; i++)
            {
                if (outfitNames[i] == null) continue;
                outfitsMenu.AddItem(new UIMenuItem(outfitNames[i], "Put this outfit on."));
                outfitRows.Add(i);
            }
            if (outfitRows.Count == 0)
            {
                outfitsMenu.AddItem(new UIMenuItem("No outfits saved", "Save one in Save Outfit.") { Enabled = false });
                outfitRows.Add(-1);
            }
            outfitsMenu.CurrentSelection = Math.Max(0, Math.Min(keep, outfitsMenu.MenuItems.Count - 1));
            for (int i = 0; i < OutfitSlots; i++)
            {
                var item = saveMenu.MenuItems[i];
                item.Text = outfitNames[i] ?? "Empty";               // CSHOP_EMPTY
                item.Description = i == confirmSlot ? "Are you sure you want to overwrite this outfit?" // CSHOP_SLOT_CONF
                    : i == deleteSlot ? "Are you sure you want to delete this outfit?" // CSHOP_SLOT_REM
                    : outfitNames[i] == null ? "Save your outfit here." : "Save over this outfit.";
            }
            saveMenu.UpdateDescription();
        }

        /// <summary>Their save: an empty slot saves (Lua asks the name on the game's keyboard), a used one asks
        /// to confirm first.</summary>
        private void OnSaveSlot(int slot)
        {
            if (slot < 0 || slot >= OutfitSlots) return;
            if (deleteSlot == slot) { DeleteOutfit(slot); return; }
            if (outfitNames[slot] != null && confirmSlot != slot) { confirmSlot = slot; FillOutfits(); return; }
            confirmSlot = -1;
            FillOutfits();
            TriggerEvent("pd_clothing:lua:outfit", "save", slot, outfitNames[slot] ?? "");
        }

        private void DeleteOutfit(int slot)
        {
            deleteSlot = -1;
            FillOutfits();
            TriggerEvent("pd_clothing:lua:outfit", "delete", slot, outfitNames[slot] ?? "");
        }

        private void OutfitKeys()
        {
            if (saveMenu == null || !saveMenu.Visible)
            {
                if (confirmSlot >= 0 || deleteSlot >= 0) { confirmSlot = deleteSlot = -1; FillOutfits(); }
                return;
            }
            int slot = saveMenu.CurrentSelection;
            if ((confirmSlot >= 0 && confirmSlot != slot) || (deleteSlot >= 0 && deleteSlot != slot)) { confirmSlot = deleteSlot = -1; FillOutfits(); }
            if (slot < 0 || slot >= OutfitSlots || outfitNames[slot] == null) return;
            // NativeUI disables the controls while its menu is up, so a disabled press counts too: reading only
            // the enabled control never saw X, and Rename did nothing (feedback 2026-11-17).
            // Theirs asks before deleting too (SHOPFLAG_bSaveOutfitConfirmDelete): the key again, or Enter.
            if (Pressed(Control.FrontendY))
            {
                if (deleteSlot == slot) { DeleteOutfit(slot); return; }
                confirmSlot = -1;
                deleteSlot = slot;
                FillOutfits();
            }
            else if (Pressed(Control.FrontendX)) TriggerEvent("pd_clothing:lua:outfit", "rename", slot, outfitNames[slot]);
        }

        private static bool Pressed(Control c)
        {
            return IsControlJustPressed(2, (int)c) || IsDisabledControlJustPressed(2, (int)c);
        }

        /// <summary>An outfit was put on by Lua: take the look afresh (as on opening).</summary>
        private void OnRefresh()
        {
            if (!open) return;
            committed = Look.Capture(Ped).Normalized(catalog);
            committed.NoteNow(catalog);
            committed.Apply(Ped);
            lastMenu = null;
            TriggerEvent("pd_clothing:lua:dirty");
        }

        private ListMenu NewList(UIMenu menu, string menuName, string group, bool wardrobe)
        {
            Setup(menu, group ?? menuName);
            var list = new ListMenu
            {
                Menu = menu, MenuName = menuName, Group = group, Wardrobe = wardrobe,
                PropSlot = PropSlotOf(menuName, group), Shot = ShotFor(menuName, group),
            };
            if (wardrobe && menuName == "Accessories" && group == null) list.PropSlot = -1; // every slot: no single "None" row
            lists[menu] = list;
            menu.OnListSelect += (sender, item, index) => OnSelect(list, item);
            menu.OnItemSelect += (sender, item, index) => { if (!(item is UIMenuListItem)) OnSelect(list, item); };
            return list;
        }

        private Row AddSpecial(ListMenu list, Special special, string text, string description)
        {
            var item = new UIMenuItem(text, description);
            if (special != Special.Empty) item.SetRightLabel("Free");
            else item.Enabled = false;
            var row = new Row { Plain = item, Special = special };
            list.Rows.Add(row);
            list.Menu.AddItem(item);
            return row;
        }

        /// <summary>
        /// (Re)builds a list's rows. Lists of tops are rebuilt whenever they open or the outfit changes:
        /// their "No Jacket" and "Nothing Under It" rows depend on what you are wearing.
        /// </summary>
        private void FillList(ListMenu list)
        {
            list.Menu.Clear();
            list.Rows.Clear();
            var rows = new List<Row>();
            foreach (var g in catalog.Garments)
            {
                if (g.Menu != list.MenuName || (list.Group != null && g.Group != list.Group)) continue;
                if (!list.Wardrobe && !ForSale(g)) continue;
                var items = list.Wardrobe ? g.Items.Where(i => owned.Contains(i.Key)).ToList() : g.Items;
                if (items.Count == 0) continue;
                rows.Add(new Row { Garment = g, Items = items });
            }

            if (list.PropSlot >= 0)
                AddSpecial(list, Special.NoProp, "None", "Take it off.").PropSlot = list.PropSlot;
            if (list.MenuName == "Accessories" && list.Group == "Gloves")
                AddSpecial(list, Special.NoGloves, "None", "Take your gloves off.");
            if (list.MenuName == "Accessories" && list.Group != null && IsNeckGroup(list.Group))
                AddSpecial(list, Special.NoNeck, "None", "Wear nothing at your neck.");
            // Rockstar's mask menu has a "No Mask" row (the wardrobe's too, mask on or not: feedback 2026-11-17).
            if (list.MenuName == "Masks")
                AddSpecial(list, Special.NoMask, "None", "Take your mask off.");
            if (list.Wardrobe && list.MenuName == "Accessories" && list.Group == null && committed != null)
            {
                // One list for every kind of accessory: a way to take off each kind you have on.
                if (!committed.PropEmpty(6)) AddSpecial(list, Special.NoProp, "No Watch", "Take your watch off.").PropSlot = 6;
                if (!committed.PropEmpty(7)) AddSpecial(list, Special.NoProp, "No Bracelet", "Take your bracelet off.").PropSlot = 7;
                if (!committed.PropEmpty(2)) AddSpecial(list, Special.NoProp, "No Earrings", "Take your earrings off.").PropSlot = 2;
                if (committed.Gloves(catalog) != null) AddSpecial(list, Special.NoGloves, "No Gloves", "Take your gloves off.");
                if (committed.NeckOn(catalog)) AddSpecial(list, Special.NoNeck, "Nothing At The Neck", "Take off what you wear at your neck.");
            }
            if (list.MenuName == "Tops" && committed != null)
            {
                var top = committed.Top(catalog);
                int arms;
                // Rockstar's jacket lists have "No Jacket" whenever a jacket is worn: it brings out the last
                // top you wore, or the shirt under the jacket, or their plain top (Look.WithoutJacket).
                if (rows.Any(r => catalog.IsRockstarJacket(r.Items[0])) && catalog.IsRockstarJacket(top))
                {
                    var after = committed.WithoutJacket(catalog)?.Top(catalog);
                    AddSpecial(list, Special.NoJacket, "No Jacket", after != null
                        ? "Take your jacket off and wear the " + after.Name + "."
                        : "Take your jacket off.");
                }
                if (rows.Any(r => !r.Items[0].IsJacket && (r.Items[0].IsUnderOnly || catalog.HasForms(r.Items[0]))) &&
                    catalog.TakesBare(top, out arms))
                    AddSpecial(list, Special.NoShirt, "Nothing Under It", "Wear your jacket over a bare chest.");
            }
            foreach (var row in rows)
            {
                row.Wardrobe = list.Wardrobe;
                row.List = new UIMenuListItem(row.Items[0].Name, Labels(row.Items, row.Wardrobe), 0, "");
                list.Rows.Add(row);
                list.Menu.AddItem(row.List);
            }
            if (rows.Count == 0)
                AddSpecial(list, Special.Empty, "Nothing here yet", "Buy something in a shop first.");
            foreach (var row in list.Rows) RefreshRow(row);
            list.Menu.RefreshIndex();
        }

        private List<dynamic> Labels(List<Item> items, bool wardrobe)
        {
            var labels = new List<dynamic>();
            if (wardrobe)
            {
                // In the wardrobe everything is owned: the arrows go through the colours, so they say which
                // colour this is ("Owned" on every one made no sense: feedback 2026-11-17).
                for (int n = 0; n < items.Count; n++) labels.Add(items.Count > 1 ? (n + 1) + "/" + items.Count : "-");
                return labels;
            }
            foreach (var i in items) labels.Add(owned.Contains(i.Key) ? "Owned" : Money(i.Price));
            return labels;
        }

        /// <summary>The look a row would give, or null when it can't be worn as things are.</summary>
        private Look LookFor(Row row)
        {
            switch (row.Special)
            {
                case Special.NoProp: return committed.WithoutProp(row.PropSlot, catalog);
                case Special.NoJacket: return committed.WithoutJacket(catalog);
                case Special.NoShirt: return committed.BareUnderJacket(catalog) ? committed : committed.WithoutShirt(catalog);
                case Special.NoGloves: return committed.WithoutGloves(catalog) ?? committed;
                case Special.NoNeck: return committed.WithoutNeck(catalog) ?? committed;
                case Special.NoMask: return committed.WithoutMask(catalog) ?? committed;
                case Special.Empty: return null;
            }
            var item = row.Items[Math.Max(0, Math.Min(row.List.Index, row.Items.Count - 1))];
            return LockReason(item) != null ? null : committed.With(item, catalog);
        }

        /// <summary>Why an item can't go on right now, or null.</summary>
        private string LockReason(Item item) => committed.LockReason(item, catalog);

        /// <summary>Row text = the highlighted colour's name; badge if you're wearing it; price or "Owned".</summary>
        private void RefreshRow(Row row)
        {
            if (row.List == null)
            {
                bool on = (row.Special == Special.NoProp && committed.PropEmpty(row.PropSlot)) ||
                          (row.Special == Special.NoShirt && committed.BareUnderJacket(catalog)) ||
                          (row.Special == Special.NoGloves && !committed.Gloved(catalog)) ||
                          (row.Special == Special.NoNeck && !committed.NeckOn(catalog)) ||
                          (row.Special == Special.NoMask && !committed.MaskOn(catalog));
                row.Plain.SetLeftBadge(on ? UIMenuItem.BadgeStyle.Clothes : UIMenuItem.BadgeStyle.None);
                return;
            }
            int index = Math.Max(0, Math.Min(row.List.Index, row.Items.Count - 1));
            row.List.Items = Labels(row.Items, row.Wardrobe);
            row.List.Index = index;
            var item = row.Items[index];
            row.List.Text = item.Name;
            bool wearing = committed.Wears(item, catalog);
            string locked = wearing ? null : LockReason(item);
            row.List.SetLeftBadge(wearing ? UIMenuItem.BadgeStyle.Clothes : locked != null ? UIMenuItem.BadgeStyle.Lock : UIMenuItem.BadgeStyle.None);
            if (locked != null)
            {
                row.List.Description = locked;
                return;
            }
            string colours = row.Items.Count > 1 ? "Colour " + (index + 1) + " of " + row.Items.Count + ". " : "";
            string action = wearing ? "You are wearing this." : owned.Contains(item.Key) ? "Owned. Select to wear." : "Select to buy for " + Money(item.Price) + ".";
            row.List.Description = colours + action + (wearing ? "" : Effect(item));
        }

        /// <summary>What wearing an item would do to the rest of the outfit, as a sentence or two (or "").</summary>
        private string Effect(Item item)
        {
            var after = committed.With(item, catalog);
            if (after == null) return "";
            var text = new StringBuilder();
            var top = committed.Top(catalog);
            if (item.IsJacket)
            {
                var under = after.UnderForm(catalog)?.Owner;
                if (under != null)
                    text.Append(owned.Contains(under.Key) || committed.Wears(under, catalog)
                        ? " Goes over your " + under.Name + "." : " Comes with a " + under.Name + " under it.");
                else if (after.BareUnderJacket(catalog)) text.Append(" Worn over a bare chest.");
            }
            else if ((item.Slot == 11 || item.IsUnderOnly) && top != null && top.IsJacket && after.Top(catalog) == top)
                text.Append(" Goes under your jacket.");
            else if (item.IsNeck && top != null && top.IsJacket)
            {
                // Rockstar's equip code changes the shirt under the jacket for some neck items (a closed
                // collar under a tie, an open one under a loose tie).
                var before = committed.UnderForm(catalog);
                var now = after.UnderForm(catalog);
                if (now != null && now != before)
                    text.Append(" Puts your " + now.Owner.Name + " under your jacket" +
                                ((now.Flags & Catalog.FlagClosedCollar) != 0 ? ", buttoned up." :
                                 (now.Flags & Catalog.FlagOpenCollar) != 0 ? ", open at the collar." : "."));
            }
            var off = committed.Lost(after, catalog, item);
            if (off.Remove("shoes"))
            {
                var pair = after.Shoes(catalog);
                text.Append(pair == null || pair == catalog.Starter(6)
                    ? " Your shoes don't go with these: you'll be in your " + (pair?.Name ?? "plain shoes") + "."
                    : " Worn with the " + pair.Name + " in place of your shoes.");
            }
            if (off.Remove("top"))
                text.Append(" Your top doesn't go with these: you'll be in the " + after.Top(catalog).Name + ".");
            if (off.Count > 0) text.Append(" Takes off your " + Look.Join(off) + ".");
            return text.ToString();
        }

        /// <summary>
        /// Opening a list: highlight what you're wearing (row and colour). If that isn't sold here, the
        /// first garment, not a "None" row (previewing something new beats taking yours off).
        /// </summary>
        private void PositionOnWorn(ListMenu list)
        {
            int selection = list.Rows.FindIndex(r => r.Garment != null);
            if (selection < 0) selection = 0;
            for (int r = 0; r < list.Rows.Count; r++)
            {
                var row = list.Rows[r];
                if (row.Special == Special.NoProp && committed.PropEmpty(row.PropSlot)) { selection = r; break; }
                if (row.Special == Special.NoGloves && !committed.Gloved(catalog)) { selection = r; break; }
                if (row.Special == Special.NoNeck && !committed.NeckOn(catalog)) { selection = r; break; }
                if (row.Special == Special.NoMask && !committed.MaskOn(catalog)) { selection = r; break; }
                if (row.Garment == null) continue;
                var worn = committed.WornOf(row.Garment, catalog);
                int index = worn == null ? -1 : row.Items.IndexOf(worn);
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
            camera.Update(Ped);
            if (paused) return;                         // the game's keyboard is up (naming an outfit)
            pool.ProcessMenus();
            PdShared.MenuNotice.Tick();
            if (!wardrobeMode) DrawMoney();
            else OutfitKeys();
            Poll();
            await Task.FromResult(0);
        }

        // Cash and bank at the top right, where GTA shows your money (the bottom right has the key hints).
        private void DrawMoney()
        {
            PdShared.ShopCash.Frame(cash, bank);   // the game's own display, as their shops (was our own text)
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
                if (pendingRequest != 0 && !Stalled) { main.Visible = true; return; } // wait for the purchase to finish
                Close(true);
                return;
            }

            ListMenu list;
            lists.TryGetValue(menu, out list);
            if (menu != lastMenu)
            {
                lastMenu = menu;
                if (menu == wardrobe && owned.Count != wardrobeOwned)
                {
                    // Bought something since: a new kind of it has no page yet.
                    wardrobe.Clear();
                    AddWardrobeMenus(wardrobe);
                    wardrobe.RefreshIndex();
                    wardrobeOwned = owned.Count;
                }
                if (list != null)
                {
                    if (list.Wardrobe || list.MenuName == "Tops") FillList(list);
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

        private void Preview(Row row) => (LookFor(row) ?? committed).Apply(Ped);

        // =================================================================================================
        // Wearing and buying
        // =================================================================================================

        private static void Refuse() => PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", false);

        private void OnSelect(ListMenu list, UIMenuItem selected)
        {
            if (!open) return;
            var row = list.Rows.FirstOrDefault(r => r.Item == selected);
            if (row == null || row.Special == Special.Empty) return;
            if (pendingRequest != 0)
            {
                Refuse();
                if (Stalled) TriggerEvent("pd_clothing:lua:notify", "Your last purchase is still going through.");
                return;
            }

            if (row.Special != Special.None)
            {
                var look = LookFor(row);
                if (look == null) { Refuse(); return; }
                Commit(look, list, null);
                return;
            }

            var item = row.Items[row.List.Index];
            if (committed.Wears(item, catalog)) return;
            if (LockReason(item) != null) { Refuse(); return; }
            if (owned.Contains(item.Key))
            {
                PutOn(item, list);
                return;
            }
            pendingItem = item;
            pendingRequest = ++nextRequest;
            pendingSince = GetGameTimer();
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
                Refuse();
                return;
            }
            PlaySoundFrontend(-1, "PURCHASE", "HUD_LIQUOR_STORE_SOUNDSET", false);
            owned.Add(item.Key);
            ListMenu list;
            lists.TryGetValue(VisibleMenu() ?? main, out list);
            PutOn(item, list);
        }

        /// <summary>Wears an item for real, and says what it took off with it (chain, watch, jacket...).</summary>
        private void PutOn(Item item, ListMenu list)
        {
            var look = committed.With(item, catalog);
            if (look == null) { if (list != null) Rebuild(list, null); return; } // bought, but can't go on right now
            var off = committed.Lost(look, catalog, item);
            Commit(look, list, item);
            if (off.Count > 0) TriggerEvent("pd_clothing:lua:notify", "Took off your " + Look.Join(off) + " to go with it.");
        }

        /// <summary>A look becomes "what you're wearing"; Lua saves it when you leave.</summary>
        private static int[] note, noteTop;

        private void Commit(Look look, ListMenu list, Item worn)
        {
            committed = look;
            note = committed.Last;
            noteTop = committed.TopPart;
            committed.Apply(Ped);
            TriggerEvent("pd_clothing:lua:dirty");
            if (list != null) Rebuild(list, worn);
        }

        /// <summary>Refreshes a list after the outfit or ownership changed, staying on the same garment.</summary>
        private void Rebuild(ListMenu list, Item keep)
        {
            var current = CurrentRow(list);
            var garment = keep?.Garment ?? current?.Garment;
            int colour = current?.List?.Index ?? 0;
            int selection = list.Menu.CurrentSelection;
            if (list.Wardrobe || list.MenuName == "Tops") FillList(list);
            else foreach (var row in list.Rows) RefreshRow(row);

            int found = garment == null ? -1 : list.Rows.FindIndex(r => r.Garment == garment);
            if (found >= 0)
            {
                var row = list.Rows[found];
                int index = keep != null ? row.Items.IndexOf(keep) : colour;
                row.List.Index = Math.Max(0, Math.Min(index, row.Items.Count - 1));
                RefreshRow(row);
                selection = found;
            }
            list.Menu.CurrentSelection = Math.Max(0, Math.Min(selection, list.Rows.Count - 1));
            list.Menu.UpdateDescription();
            if (garment == null)
            {
                // A "none" row (No Jacket, No Hat...) was chosen: it may have gone from the list, and the row that
                // took its place must not be tried on until the player moves (it put the jacket straight back on).
                var now = CurrentRow(list);
                lastSelection = list.Menu.CurrentSelection;
                lastListIndex = now?.List?.Index ?? -1;
                return;
            }
            lastSelection = -1; // preview whatever is highlighted now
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
                case "find": // highlight the row whose text contains this (in the visible list)
                {
                    string wanted = ((string)arg).ToLowerInvariant();
                    ListMenu list;
                    if (!lists.TryGetValue(menu, out list)) return;
                    for (int r = 0; r < list.Rows.Count; r++)
                    {
                        var row = list.Rows[r];
                        int index = row.Items == null ? -1 : row.Items.FindIndex(i => i.Name.ToLowerInvariant().Contains(wanted));
                        if (index < 0 && !(row.Plain != null && row.Plain.Text.ToLowerInvariant().Contains(wanted))) continue;
                        if (index >= 0) row.List.Index = index;
                        menu.CurrentSelection = r;
                        return;
                    }
                    Debug.WriteLine("[pd_clothing] dev find: nothing matches " + wanted);
                    break;
                }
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
              .Append(" | wearing=").Append(committed.Describe())
              .Append(" | ped=").Append(Look.Capture(Ped).Describe());
            return sb.ToString();
        }
    }
}
