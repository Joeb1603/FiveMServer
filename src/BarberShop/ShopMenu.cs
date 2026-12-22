using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace BarberShop
{
    /// <summary>
    /// The barber's menu, as Rockstar's Online one (BUILD_NGMP_MAIN_MENU / BUILD_NGMP_MAKEUP_MENU /
    /// BUILD_NGMP_GENERIC_MENU and UPDATE_NGMP_SELECTION in hairdo_shop_core.sch). pd_barber's Lua
    /// (client/bridge.lua) opens it once the player is in the chair, and does everything that touches the server,
    /// the peds and the chair's animations.
    ///
    /// "CATEGORIES": Hairstyles, Beards, Eyebrows, Chest, Contacts, Face Paints, Makeup (what this body has;
    /// Makeup opens Blusher, Eye, Lipstick). Each list is their rows in their order: the price on the right, their
    /// scissors (hair) or makeup badge on what you have now, a star on rows not looked at yet. Highlighting a row
    /// shows it on the clone. Their colour bar under the menu: LT/RT change the colour, LB/RB the opacity, and on
    /// hairstyles X switches LB/RB to the highlight colour. Enter buys it (cash, then bank) and the barber gets to
    /// work; on what you already have (same colours) it is "already have". Backspace goes back; from the first
    /// page you get up.
    ///
    /// Events: Lua -> C#  pd_barber:cs:open / result / close / cam / dev
    ///         C# -> Lua  pd_barber:lua:opened / show / buy / notify / closed
    /// </summary>
    public class ShopMenu : BaseScript
    {
        private class Page
        {
            public MenuDef Def;
            public UIMenu Menu;
            public UIMenuItem Item;          // its row on the page above
            public List<Row> Rows;           // null on the main page and Makeup
            public List<Page> Children = new List<Page>();
        }

        private class Look
        {
            public int[] Hair = { 0, 0, 0, 0 };                      // drawable, texture, colour, highlight
            public Dictionary<int, float[]> Overlays = new Dictionary<int, float[]>();   // slot -> index, opacity, colour, colour2
            public int Eyes;
        }

        // Their controls (FRONTEND_CONTROL): LT/RT colour, LB/RB opacity or highlight, X highlights on/off.
        private const int LT = 207, RT = 208, LB = 205, RB = 206, X = 203;
        private const float OpacityMin = 0.15f, OpacityMax = 1.0f, OpacitySteps = 20f;   // their fMIN/fMAX_OPACITY_BLEND, /20

        private bool open, camPaused;
        private int clone;
        private Shop shop;
        private string sex = "m", who = "", banner = "";
        private int cash, bank;
        private MenuPool pool;
        private Page root;
        private readonly List<Page> pages = new List<Page>();
        private readonly ShopCamera camera = new ShopCamera();
        private readonly TintBar bar = new TintBar();
        private Look look = new Look();
        private HashSet<string> viewed = new HashSet<string>();
        private bool viewedDirty;
        private UIMenu lastMenu;
        private int lastSelection = -1;
        private int tint1 = -1, tint2 = -1;
        private float opacity = 1f;
        private bool editingHighlight;
        private bool dirty;
        private int pending, nextRequest = 1, pendingSince;
        private const int AnswerTimeout = 20000;
        /// <summary>No answer for a long while: the player may look on or get up (it stays blocked for buying: it may still come).</summary>
        private bool Stalled => pending != 0 && !camPaused && GetGameTimer() - pendingSince > AnswerTimeout;
        private int ownTint1 = -1, ownTint2 = -1;   // colours the player has that their bar doesn't offer (the creator's 64)
        private string notice = "";

        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);
        private static string Money(int v) => "$" + v.ToString("N0", CultureInfo.InvariantCulture);

        public ShopMenu()
        {
            EventHandlers["pd_barber:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_barber:cs:result"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnResult);
            EventHandlers["pd_barber:cs:close"] += new Action<dynamic>(how => Close(false));
            EventHandlers["pd_barber:cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(pool, t as string));
            EventHandlers["pd_barber:cs:cam"] += new Action<dynamic>(OnCam);
            EventHandlers["pd_barber:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["onResourceStop"] += new Action<string>(name =>
            {
                if (name == GetCurrentResourceName() && open) { camera.Stop(); bar.Release(); }
            });
            Exports.Add("csState", new Func<string>(DescribeState));
        }

        // ---- opening and closing -------------------------------------------------------------------

        private async void OnOpen(dynamic shopArg, dynamic cloneArg, dynamic versionArg, dynamic sexArg, dynamic lookArg,
            dynamic cashArg, dynamic bankArg, dynamic whoArg)
        {
            if (open) Close(false);
            try
            {
                Catalog.Load();
                if (Catalog.Version != (string)versionArg) { Opened(false, "The barber is out of date. Try again after a restart."); return; }
                if (!Catalog.Shops.TryGetValue(Int(shopArg), out shop)) { Opened(false, "Unknown barber."); return; }
                clone = Int(cloneArg);
                if (clone == 0 || !DoesEntityExist(clone)) { Opened(false, "The barber could not seat you."); return; }
                sex = (string)sexArg ?? "m";
                who = (string)whoArg ?? "";
                cash = Int(cashArg);
                bank = Int(bankArg);
                look = ReadLook((string)lookArg);
                LoadViewed();
                banner = shop.Banner;
                RequestStreamedTextureDict(banner, false);
                bar.Request();
                int deadline = GetGameTimer() + 3000;
                while ((!HasStreamedTextureDictLoaded(banner) || !bar.Loaded) && GetGameTimer() < deadline) await Delay(0);

                Build();
                camera.Start(shop);
                open = true;
                camPaused = false;
                lastMenu = null;
                lastSelection = -1;
                pending = 0;
                Tick += OnTick;
                Opened(true, "");
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_barber] open failed: " + e);
                camera.Stop();
                Opened(false, "The barber could not seat you.");
            }
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_barber:lua:opened", ok, reason);

        private void Close(bool byPlayer)
        {
            PdShared.MenuNotice.Restore();
            PdShared.ShopCash.Stop();
            if (!open) { camera.Stop(); return; }
            open = false;
            Tick -= OnTick;
            SaveViewed();
            if (pool != null) pool.CloseAllMenus();
            camera.Stop();
            bar.Hide();
            bar.Release();
            SetStreamedTextureDictAsNoLongerNeeded(banner);
            pending = 0;
            if (byPlayer) TriggerEvent("pd_barber:lua:closed");
        }

        /// <summary>Lua pauses the browse camera while their animated camera runs (a cut), and resumes it.</summary>
        private void OnCam(dynamic onArg)
        {
            if (!open) return;
            bool on = (bool)onArg;
            camPaused = !on;
            if (on) { camera.Start(shop); lastSelection = -1; }
            else { camera.Stop(); bar.Hide(); }
        }

        private static Look ReadLook(string text)
        {
            var l = new Look();
            foreach (var line in (text ?? "").Split('\n'))
            {
                var f = line.Split('\t');
                if (f[0] == "hair" && f.Length >= 5)
                    l.Hair = new[] { int.Parse(f[1]), int.Parse(f[2]), int.Parse(f[3]), int.Parse(f[4]) };
                else if (f[0] == "ov" && f.Length >= 6)
                    l.Overlays[int.Parse(f[1])] = new[] { float.Parse(f[2], CultureInfo.InvariantCulture), float.Parse(f[3], CultureInfo.InvariantCulture),
                                                          float.Parse(f[4], CultureInfo.InvariantCulture), float.Parse(f[5], CultureInfo.InvariantCulture) };
                else if (f[0] == "eyes" && f.Length >= 2)
                    l.Eyes = int.Parse(f[1]);
            }
            return l;
        }

        // ---- "new": kept per character on this machine, as their viewed stats -------------------------

        private string ViewedKey => "viewed:" + who;
        private static string ViewKey(Row r) => r.Menu + ":" + r.Label;

        private void LoadViewed()
        {
            viewed = new HashSet<string>((GetResourceKvpString(ViewedKey) ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries));
            viewedDirty = false;
        }

        private void SaveViewed()
        {
            if (!viewedDirty || string.IsNullOrEmpty(who)) return;
            SetResourceKvp(ViewedKey, string.Join(",", viewed));
            viewedDirty = false;
        }

        // ---- the pages -----------------------------------------------------------------------------

        private UIMenu NewMenu(string titleLabel)
        {
            string subtitle = Catalog.Text(titleLabel).ToUpperInvariant();
            var menu = new UIMenu("", subtitle, new System.Drawing.PointF(0, 0), banner, banner, false);
            if (menu.Subtitle != null) menu.Subtitle.Caption = subtitle;
            menu.MouseControlsEnabled = false;
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;
            menu.AddInstructionalButton(new InstructionalButton(IsInputDisabled(2) ? Control.CursorAccept : Control.FrontendRightAxisX, Catalog.Text("ITEM_MOV_CAM")));
            pool.Add(menu);
            return menu;
        }

        private Page MakePage(MenuDef def, UIMenu parent)
        {
            var page = new Page { Def = def, Menu = NewMenu(def.Title) };
            page.Item = new UIMenuItem(Catalog.Text(def.Option), "");
            parent.AddItem(page.Item);
            parent.BindMenuToItem(page.Menu, page.Item);
            return page;
        }

        private void Build()
        {
            pool = new MenuPool();
            pages.Clear();
            var main = Catalog.Menus.First(m => m.Parent == null);
            root = new Page { Def = main, Menu = NewMenu(main.Title) };
            foreach (var def in Catalog.Menus.Where(m => m.Parent == main.Name).OrderBy(m => m.Order))
            {
                var subs = Catalog.Menus.Where(m => m.Parent == def.Name).OrderBy(m => m.Order).ToList();
                if (subs.Count > 0)
                {
                    // Makeup: a page of its own lists (only those this body has).
                    var available = subs.Where(m => Catalog.RowsOf(sex, m.Name).Count > 0).ToList();
                    if (available.Count == 0) continue;
                    var group = MakePage(def, root.Menu);
                    root.Children.Add(group);
                    foreach (var sub in available)
                    {
                        var page = MakePage(sub, group.Menu);
                        Fill(page);
                        group.Children.Add(page);
                    }
                }
                else
                {
                    if (Catalog.RowsOf(sex, def.Name).Count == 0) continue;
                    var page = MakePage(def, root.Menu);
                    Fill(page);
                    root.Children.Add(page);
                }
            }
            RefreshAll();
            root.Menu.RefreshIndex();
            foreach (var p in pages) p.Menu.RefreshIndex();
            root.Menu.Visible = true;
        }

        private void Fill(Page page)
        {
            page.Rows = Catalog.RowsOf(sex, page.Def.Name);
            foreach (var r in page.Rows) page.Menu.AddItem(new UIMenuItem(Catalog.Text(r.Label), ""));
            // Their help keys for the colour bar: LT/RT colour, LB/RB opacity, X highlights (hairstyles).
            if (page.Rows.Any(r => r.Colour > 0))
            {
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendLt, ""));
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendRt, Catalog.Text(page.Def.Name == "HME_NGMP_HAIR" ? "ITEM_T_HCOL" : "ITEM_T_COL")));
            }
            if (page.Rows.Any(r => r.Opacity))
            {
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendLb, ""));
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendRb, Catalog.Text("ITEM_B_OPACITY")));
            }
            if (page.Rows.Any(r => r.Colour == 2))
            {
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendLb, ""));
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendRb, Catalog.Text("ITEM_B_HILI")));
                page.Menu.AddInstructionalButton(new InstructionalButton(Control.FrontendX, Catalog.Text("ITEM_X_HILI")));
            }
            var p = page;
            page.Menu.OnItemSelect += (sender, item, index) => Select(p, index);
            pages.Add(page);
        }

        private static bool HairBadge(string menu) =>
            menu == "HME_NGMP_HAIR" || menu == "HME_NGMP_BEARD" || menu == "HME_NGMP_EYEBROWS" || menu == "HME_NGMP_CHEST";

        /// <summary>Their row text: the price, their scissors/makeup badge on what you have now, a star on rows
        /// not looked at yet (the category's row above has the star while any of its rows has).</summary>
        private void RefreshAll()
        {
            foreach (var page in pages)
            {
                bool unseen = false;
                for (int i = 0; i < page.Rows.Count && i < page.Menu.MenuItems.Count; i++)
                {
                    var r = page.Rows[i];
                    var item = page.Menu.MenuItems[i];
                    item.SetRightBadge(UIMenuItem.BadgeStyle.None);
                    item.SetRightLabel("");
                    if (Has(r)) item.SetRightBadge(HairBadge(r.Menu) ? UIMenuItem.BadgeStyle.Barber : UIMenuItem.BadgeStyle.Makeup);
                    else item.SetRightLabel(Money(r.Price));
                    bool isNew = false;   // no "new" stars (Joe, 2026-11-17); theirs: !viewed.Contains(ViewKey(r))
                    item.SetLeftBadge(isNew ? UIMenuItem.BadgeStyle.Star : UIMenuItem.BadgeStyle.None);
                    unseen |= isNew;
                }
                page.Item.SetLeftBadge(unseen ? UIMenuItem.BadgeStyle.Star : UIMenuItem.BadgeStyle.None);
            }
            foreach (var group in root.Children.Where(g => g.Rows == null))
                group.Item.SetLeftBadge(group.Children.Any(c => c.Item.LeftBadge == UIMenuItem.BadgeStyle.Star)
                    ? UIMenuItem.BadgeStyle.Star : UIMenuItem.BadgeStyle.None);
        }

        // ---- what you have now -----------------------------------------------------------------------

        private float[] OverlayOf(int slot)
        {
            float[] o;
            return look.Overlays.TryGetValue(slot, out o) ? o : new[] { -1f, 1f, 0f, 0f };
        }

        /// <summary>Is this row (whatever its colours) what the player has now? (The badge.)</summary>
        private bool Has(Row r)
        {
            switch (r.Kind)
            {
                case "hair": return look.Hair[0] == r.A && look.Hair[1] == r.B;
                case "overlay": return (int)OverlayOf(r.A)[0] == r.B;
                case "eyes": return look.Eyes == r.A;
            }
            return false;
        }

        /// <summary>Their IS_NGMP_ITEM_AND_TINTS_CURRENT: the row and its colours and opacity are what you have.</summary>
        private bool Current(Row r)
        {
            if (!Has(r)) return false;
            if (r.Kind == "hair")
                return r.Colour == 0 || (look.Hair[2] == tint1 && (r.Colour < 2 || look.Hair[3] == tint2));
            if (r.Kind == "overlay")
            {
                if (r.B < 0) return true;
                var o = OverlayOf(r.A);
                if (r.Colour > 0 && (int)o[2] != tint1) return false;
                if (r.Opacity && Math.Abs(Snap(o[1]) - opacity) > 0.01f) return false;     // as shown: on the bar's own steps
            }
            return true;
        }

        /// <summary>The bar's colours for a list, with the player's own at the end where theirs leaves it out: their hair
        /// stays the colour it is until they pick another.</summary>
        private List<int> Palette(string menu)
        {
            var palette = new List<int>(Catalog.PaletteOf(sex, menu));
            if (palette.Count == 0) return palette;
            foreach (int own in new[] { ownTint1, ownTint2 }) if (own >= 0 && !palette.Contains(own)) palette.Add(own);
            return palette;
        }

        private static float Snap(float value)
        {
            float step = (OpacityMax - OpacityMin) / OpacitySteps;
            float n = (float)Math.Round((value - OpacityMin) / step);
            return Math.Max(OpacityMin, Math.Min(OpacityMax, OpacityMin + n * step));
        }

        /// <summary>Entering a list: the colours and opacity start from what you have (their GET_CURRENT_HAIRDO_ITEM).</summary>
        private void StartTints(Page page)
        {
            editingHighlight = false;
            ownTint1 = ownTint2 = -1;
            var first = page.Rows.FirstOrDefault(r => r.Kind == "overlay" && r.B >= 0) ?? page.Rows.FirstOrDefault();
            if (page.Def.Name == "HME_NGMP_HAIR") { tint1 = look.Hair[2]; tint2 = look.Hair[3]; opacity = 1f; }
            else if (first != null && first.Kind == "overlay")
            {
                var o = OverlayOf(first.A);
                tint1 = (int)o[2];
                tint2 = (int)o[3];
                opacity = o[0] >= 0 && o[1] > 0 ? Snap(o[1]) : 1f;
            }
            else { tint1 = tint2 = -1; opacity = 1f; }
            bool has = page.Def.Name == "HME_NGMP_HAIR" || (first != null && first.Kind == "overlay" && OverlayOf(first.A)[0] >= 0);
            if (has) { ownTint1 = tint1; ownTint2 = tint2; }
            var palette = Palette(page.Def.Name);
            if (palette.Count > 0)
            {
                if (!palette.Contains(tint1)) tint1 = palette[0];
                if (!palette.Contains(tint2)) tint2 = Highlight(tint1, palette);
            }
        }

        /// <summary>Their GET_DEFAULT_SECONDARY_TINT_FOR_BARBER, kept to the bar's colours.</summary>
        private static int Highlight(int colour, List<int> palette)
        {
            int h;
            if (!Catalog.Highlight.TryGetValue(colour, out h)) h = colour;
            return palette.Contains(h) ? h : colour;
        }

        // ---- choosing --------------------------------------------------------------------------------

        private Page VisiblePage() => pages.FirstOrDefault(p => p.Menu.Visible);
        private Page VisibleGroup() => root.Children.FirstOrDefault(g => g.Rows == null && g.Menu.Visible);

        private static string Message(string menu, int kind)
        {
            // HAIR_CUR_* "already have", HAIR_AFF_* "can't afford": 1 beard, 2 hairstyle, 3 makeup, 9 anything else.
            string which = menu == "HME_NGMP_BEARD" ? "1" : menu == "HME_NGMP_HAIR" ? "2"
                : menu.StartsWith("HME_NGMP_MAKEUP") || menu == "HME_NGMP_FACEPAINT" ? "3" : "9";
            return Catalog.Text((kind == 0 ? "HAIR_CUR_" : "HAIR_AFF_") + which);
        }

        private void Select(Page page, int index)
        {
            if (index < 0 || index >= page.Rows.Count) return;
            if (pending != 0) { if (Stalled) Notify("Your last purchase is still going through."); return; }
            var r = page.Rows[index];
            if (Current(r))
            {
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                Notify(Message(r.Menu, 0));
                return;
            }
            if (r.Price > cash + bank)
            {
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                Notify(Message(r.Menu, 1));
                return;
            }
            pending = nextRequest++;
            pendingSince = GetGameTimer();
            bar.Hide();
            TriggerEvent("pd_barber:lua:buy", pending, r.Menu, r.Option, r.Colour > 0 ? tint1 : -1, r.Colour == 2 ? tint2 : -1,
                r.Opacity ? opacity : r.Blend, r.Price, Catalog.Text(r.Label));
        }

        private void OnResult(dynamic requestArg, dynamic okArg, dynamic lookArg, dynamic cashArg, dynamic bankArg, dynamic messageArg)
        {
            if (!open || Int(requestArg) != pending) return;
            pending = 0;
            bool ok = (bool)okArg;
            int c = Int(cashArg), b = Int(bankArg);
            if (c >= 0) cash = c;
            if (b >= 0) bank = b;
            if (ok)
            {
                look = ReadLook((string)lookArg);
                RefreshAll();
            }
            else PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            lastSelection = -1;          // show the row again: what you have changed
            string message = (string)messageArg;
            if (!string.IsNullOrEmpty(message)) Notify(message);
        }

        private void Show(Page page, Row r)
        {
            if (r == null)
            {
                TriggerEvent("pd_barber:lua:show", page != null ? page.Def.Name : "", -1, -1, -1, 1.0);
                bar.Hide();
                return;
            }
            TriggerEvent("pd_barber:lua:show", r.Menu, r.Option, r.Colour > 0 ? tint1 : -1, r.Colour == 2 ? tint2 : -1,
                r.Opacity ? opacity : r.Blend);
            bar.Show(r, Palette(r.Menu), tint1, tint2, (opacity - OpacityMin) / (OpacityMax - OpacityMin), editingHighlight);
            if (viewed.Add(ViewKey(r))) { viewedDirty = true; dirty = true; }
        }

        /// <summary>Their LT/RT, LB/RB and X on a row with a colour bar.</summary>
        private bool Tints(Row r)
        {
            if (r == null || (r.Colour == 0 && !r.Opacity)) return false;
            var palette = Palette(r.Menu);
            bool changed = false;
            if (r.Colour > 0 && palette.Count > 0)
            {
                int step = IsDisabledControlJustPressed(2, RT) ? 1 : IsDisabledControlJustPressed(2, LT) ? -1 : 0;
                if (step != 0)
                {
                    int i = palette.IndexOf(tint1);
                    tint1 = palette[((i < 0 ? 0 : i + step) % palette.Count + palette.Count) % palette.Count];
                    if (r.Colour == 2 && !editingHighlight) tint2 = Highlight(tint1, palette);
                    changed = true;
                }
            }
            int bump = IsDisabledControlJustPressed(2, RB) ? 1 : IsDisabledControlJustPressed(2, LB) ? -1 : 0;
            if (bump != 0)
            {
                if (r.Colour == 2)
                {
                    if (editingHighlight && palette.Count > 0)
                    {
                        int i = palette.IndexOf(tint2);
                        tint2 = palette[((i < 0 ? 0 : i + bump) % palette.Count + palette.Count) % palette.Count];
                        changed = true;
                    }
                }
                else if (r.Opacity)
                {
                    opacity = Snap(opacity + bump * (OpacityMax - OpacityMin) / OpacitySteps);
                    changed = true;
                }
            }
            if (r.Colour == 2 && IsDisabledControlJustPressed(2, X))
            {
                editingHighlight = !editingHighlight;
                changed = true;
            }
            if (changed) PlaySoundFrontend(-1, "NAV_UP_DOWN", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            return changed;
        }

        // ---- every frame ---------------------------------------------------------------------------

        private async Task OnTick()
        {
            if (!open) return;
            if (!DoesEntityExist(clone)) { Close(true); return; }
            float dt = GetFrameTime();
            if ((pending != 0 && !Stalled) || camPaused)
            {
                DrawMoney();
                await Task.FromResult(0);
                return;                      // the barber is at work: no menu
            }
            foreach (int c in new[] { 1, 2, 24, 25, 68, 69, 70, 91, 92, 114, 257, 331, LT, RT, LB, RB, X }) DisableControlAction(0, c, true);
            foreach (int c in new[] { LT, RT, LB, RB, X }) DisableControlAction(2, c, true);
            pool.ProcessMenus();
            PdShared.MenuNotice.Tick();
            var page = VisiblePage();
            var group = VisibleGroup();
            UIMenu current = page != null ? page.Menu : group != null ? group.Menu : (root.Menu.Visible ? root.Menu : null);
            if (current == null)
            {
                if (pending == 0 || Stalled) Close(true);     // backed out of the first page: get up
                return;
            }
            int selection = current.CurrentSelection;
            var row = page != null && selection >= 0 && selection < page.Rows.Count ? page.Rows[selection] : null;
            bool changedPage = current != lastMenu;
            if (changedPage || selection != lastSelection)
            {
                lastMenu = current;
                lastSelection = selection;
                if (page != null)
                {
                    if (changedPage) StartTints(page);
                    if (row != null && Has(row) && row.Kind == "overlay")
                    {
                        var o = OverlayOf(row.A);
                        if (row.Colour > 0) tint1 = (int)o[2];
                        if (row.Opacity && o[1] > 0) opacity = Snap(o[1]);
                    }
                    Show(page, row);
                    if (dirty) { RefreshAll(); dirty = false; }
                }
                else
                {
                    Show(page, null);
                    if (changedPage) camera.Straighten();   // out of a list: the camera comes back round
                }
                camera.Zoomed(page != null && page.Def.Name != "HME_NGMP_CHEST");
            }
            else if (page != null && Tints(row)) Show(page, row);
            camera.Input(dt);
            camera.Update(dt);
            if (!PdShared.MenuNotice.Showing) DrawBar(current);      // a message stands where the bar is drawn
            DrawMoney();
            await Task.FromResult(0);
        }

        // NativeUI lays its menu out on a screen 1080 units high, pushed in from the corner by the safe zone:
        // banner 107, subtitle 37, rows 38 each (10 at most on screen), 431 wide.
        private void DrawBar(UIMenu menu)
        {
            float aspect = GetAspectRatio(false);
            float width = 1080f * aspect;
            double g = 10.0 - (Math.Round(GetSafeZoneSize(), 2) * 100.0 - 90.0);
            float safeY = (float)Math.Round(g * 5.4), safeX = (float)Math.Round(g * 5.4 * aspect);
            int rows = Math.Min(10, menu.MenuItems.Count);
            float bottom = (safeY + 144f + rows * 38f) / 1080f;
            bar.Draw((safeX + 431f / 2f) / width, bottom, 431f / width);
        }

        private void DrawMoney()
        {
            PdShared.ShopCash.Frame(cash, bank);   // the game's own display, as their shops (was our own text)
        }

        private void Notify(string text)
        {
            notice = text;
            TriggerEvent("pd_barber:lua:notify", text);
        }

        // ---- dev driver (tools/barber/menu.py through devexec) --------------------------------------

        private UIMenu VisibleMenu()
        {
            var page = VisiblePage();
            if (page != null) return page.Menu;
            var group = VisibleGroup();
            return group != null ? group.Menu : root.Menu;
        }

        private void OnDev(dynamic cmdArg, dynamic argArg)
        {
            if (!open) return;
            string cmd = (string)cmdArg, arg = argArg == null ? "" : Convert.ToString(argArg, CultureInfo.InvariantCulture);
            var menu = VisibleMenu();
            var page = VisiblePage();
            int count = menu.MenuItems.Count;
            int n = 1;
            if (!string.IsNullOrEmpty(arg)) int.TryParse(arg, NumberStyles.Integer, CultureInfo.InvariantCulture, out n);
            switch (cmd)
            {
                case "down":
                case "up":
                    if (count > 0) menu.CurrentSelection = ((menu.CurrentSelection + (cmd == "down" ? n : -n)) % count + count) % count;
                    break;
                case "row":
                    if (n >= 0 && n < count) menu.CurrentSelection = n;
                    break;
                case "find":
                    int found = menu.MenuItems.FindIndex(i => i.Text.IndexOf(arg, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (found >= 0) menu.CurrentSelection = found;
                    break;
                case "open":
                    // a list by their menu name (HME_NGMP_BEARD) or its text ("Beards", "Lipstick")
                    var target = pages.FirstOrDefault(p => p.Def.Name.Equals(arg, StringComparison.OrdinalIgnoreCase)
                        || p.Item.Text.IndexOf(arg, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (target != null)
                    {
                        foreach (var p in pages) p.Menu.Visible = false;
                        foreach (var gr in root.Children) gr.Menu.Visible = false;
                        root.Menu.Visible = false;
                        target.Menu.Visible = true;
                    }
                    break;
                case "select":
                    if (page != null) Select(page, menu.CurrentSelection);
                    else
                    {
                        var children = (VisibleGroup() ?? root).Children;
                        if (menu.CurrentSelection >= 0 && menu.CurrentSelection < children.Count)
                        {
                            menu.Visible = false;
                            children[menu.CurrentSelection].Menu.Visible = true;
                        }
                    }
                    break;
                case "back":
                    if (page != null || VisibleGroup() != null)
                    {
                        menu.Visible = false;
                        var parent = page != null ? root.Children.FirstOrDefault(gr => gr.Children.Contains(page)) : null;
                        (parent != null ? parent.Menu : root.Menu).Visible = true;
                    }
                    else Close(true);
                    break;
                case "colour":
                case "highlight":
                case "opacity":
                    var row = page != null && menu.CurrentSelection >= 0 && menu.CurrentSelection < page.Rows.Count ? page.Rows[menu.CurrentSelection] : null;
                    if (row == null) break;
                    var palette = Catalog.PaletteOf(sex, row.Menu);
                    if (cmd == "opacity") opacity = Snap(opacity + n * (OpacityMax - OpacityMin) / OpacitySteps);
                    else if (palette.Count > 0)
                    {
                        int at = palette.IndexOf(cmd == "colour" ? tint1 : tint2);
                        int next = palette[((at < 0 ? 0 : at + n) % palette.Count + palette.Count) % palette.Count];
                        if (cmd == "colour") { tint1 = next; if (row.Colour == 2 && !editingHighlight) tint2 = Highlight(tint1, palette); }
                        else { tint2 = next; editingHighlight = true; }
                    }
                    Show(page, row);
                    break;
                case "turn":
                    camera.Turn(float.Parse(arg, CultureInfo.InvariantCulture));
                    break;
            }
        }

        private string DescribeState()
        {
            var sb = new StringBuilder("{");
            sb.Append("\"open\":").Append(open ? "true" : "false").Append(",\"sex\":\"").Append(sex).Append('"');
            if (open)
            {
                var page = VisiblePage();
                var menu = VisibleMenu();
                sb.Append(",\"page\":\"").Append(page != null ? page.Def.Name : VisibleGroup() != null ? "HME_NGMP_MAKEUP" : "HME_NGMP_MAIN")
                  .Append("\",\"selection\":").Append(menu.CurrentSelection)
                  .Append(",\"tint1\":").Append(tint1).Append(",\"tint2\":").Append(tint2)
                  .Append(",\"opacity\":").Append(opacity.ToString("0.00", CultureInfo.InvariantCulture))
                  .Append(",\"editingHighlight\":").Append(editingHighlight ? "true" : "false")
                  .Append(",\"camera\":{\"heading\":").Append(camera.Heading.ToString("0.0", CultureInfo.InvariantCulture))
                  .Append(",\"lift\":").Append(camera.Lift.ToString("0.00", CultureInfo.InvariantCulture))
                  .Append(",\"fov\":").Append(camera.FovNow.ToString("0.0", CultureInfo.InvariantCulture))
                  .Append(",\"paused\":").Append(camPaused ? "true" : "false").Append("},\"rows\":[");
                for (int i = 0; i < menu.MenuItems.Count; i++)
                {
                    var item = menu.MenuItems[i];
                    if (i > 0) sb.Append(',');
                    sb.Append("{\"text\":\"").Append(Esc(item.Text)).Append('"');
                    if (page != null && i < page.Rows.Count)
                    {
                        var r = page.Rows[i];
                        sb.Append(",\"option\":").Append(r.Option).Append(",\"price\":").Append(r.Price)
                          .Append(",\"has\":").Append(Has(r) ? "true" : "false").Append(",\"kind\":\"").Append(r.Kind)
                          .Append("\",\"colour\":").Append(r.Colour).Append(",\"opacity\":").Append(r.Opacity ? "true" : "false");
                    }
                    sb.Append('}');
                }
                sb.Append(']');
            }
            sb.Append(",\"hair\":[").Append(string.Join(",", look.Hair)).Append(']')
              .Append(",\"cash\":").Append(cash).Append(",\"bank\":").Append(bank).Append(",\"pending\":").Append(pending)
              .Append(",\"notice\":\"").Append(Esc(notice)).Append("\"}");
            return sb.ToString();
        }

        private static string Esc(string s) => (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");
    }
}
