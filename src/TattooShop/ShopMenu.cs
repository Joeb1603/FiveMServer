using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace TattooShop
{
    /// <summary>
    /// The tattoo parlour's menu, as Rockstar's (BUILD_TATTOO_SHOP_MENU / BROWSE_TATTOOS_AND_DRAW_HUD in
    /// tattoo_shop.sc). pd_tattoo's Lua (client/bridge.lua) opens it once the server let the player in, and
    /// does everything that touches the server or the clone ped.
    ///
    /// "BODY PARTS": their zone rows (Torso - Back, Back Full, Chest, Stomach, Head, arms, legs), each shown
    /// only when it has tattoos for this body, with a star while it holds tattoos not looked at yet. Each
    /// opens "TATTOOS": their list for that zone, newest first. A row shows the price, a tattoo badge when
    /// worn, or their re-application fee when bought before and taken off. Highlighting a row shows it on the
    /// clone (worn tattoos it overlaps are hidden, as theirs), turns the camera to its side and poses the
    /// arm. Enter buys it, puts it back on, or takes it off when worn. Backspace goes back; from the first
    /// page it leaves.
    ///
    /// Events: Lua -> C#  pd_tattoo:cs:open / result / close / dev
    ///         C# -> Lua  pd_tattoo:lua:opened / show / buy / remove / notify / closed
    /// </summary>
    public class ShopMenu : BaseScript
    {
        private class Zone
        {
            public int Row;
            public UIMenu Menu;
            public UIMenuItem Item;       // its row on the first page
            public List<Tattoo> Tattoos;
        }

        private const string Sounds = "HUD_FRONTEND_TATTOO_SHOP_SOUNDSET";

        private bool open;
        private int clone;
        private string sex = "m", who = "", banner = "";
        private int cash, bank;
        private MenuPool pool;
        private UIMenu root;
        private readonly List<Zone> zones = new List<Zone>();
        private readonly ShopCamera camera = new ShopCamera();
        private readonly HashSet<string> worn = new HashSet<string>();
        private readonly HashSet<string> off = new HashSet<string>();
        private HashSet<string> viewed = new HashSet<string>();
        private bool viewedDirty;
        private UIMenu lastMenu;
        private int lastSelection = -1;
        private Tattoo showing;
        private int pending, pendingSince;
        private const int AnswerTimeout = 20000;
        /// <summary>No answer for a long while: the player may leave (it stays blocked for buying: it may still come).</summary>
        private bool Stalled => pending != 0 && GetGameTimer() - pendingSince > AnswerTimeout;
        private int nextRequest = 1;
        private Tattoo pendingTattoo;
        private string notice = "";

        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);

        public ShopMenu()
        {
            EventHandlers["pd_tattoo:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_tattoo:cs:safe"] += new Action<dynamic>(on => Catalog.Safe = on == true);
            EventHandlers["pd_tattoo:cs:result"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnResult);
            EventHandlers["pd_tattoo:cs:close"] += new Action<dynamic>(how => Close(false));
            EventHandlers["pd_tattoo:cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(pool, t as string));
            EventHandlers["pd_tattoo:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["onResourceStop"] += new Action<string>(name =>
            {
                if (name == GetCurrentResourceName() && open) camera.Stop();
            });
            Exports.Add("csState", new Func<string>(DescribeState));
        }

        // ---- opening and closing -------------------------------------------------------------------

        private async void OnOpen(dynamic shopArg, dynamic cloneArg, dynamic versionArg, dynamic sexArg, dynamic ownedArg,
            dynamic cashArg, dynamic bankArg, dynamic whoArg)
        {
            if (open) Close(false);
            try
            {
                Catalog.Load();
                if (Catalog.Version != (string)versionArg) { Opened(false, "The parlour is out of date. Try again after a restart."); return; }
                Shop shop;
                if (!Catalog.Shops.TryGetValue(Int(shopArg), out shop)) { Opened(false, "Unknown parlour."); return; }
                clone = Int(cloneArg);
                if (clone == 0 || !DoesEntityExist(clone)) { Opened(false, "The parlour could not be opened."); return; }
                sex = (string)sexArg ?? "m";
                who = (string)whoArg ?? "";
                cash = Int(cashArg);
                bank = Int(bankArg);
                ReadOwned((string)ownedArg);
                LoadViewed();
                banner = shop.Banner;
                RequestStreamedTextureDict(banner, false);
                RequestScriptAudioBank("HUD_TATTOO_SHOP", false);
                int deadline = GetGameTimer() + 3000;
                while (!HasStreamedTextureDictLoaded(banner) && GetGameTimer() < deadline) await Delay(0);

                Build();
                camera.Zone("torso");
                camera.Start(GetEntityCoords(clone, false), GetEntityHeading(clone));
                open = true;
                lastMenu = null;
                lastSelection = -1;
                showing = null;
                pending = 0;
                Tick += OnTick;
                Opened(true, "");
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_tattoo] open failed: " + e);
                camera.Stop();
                Opened(false, "The parlour could not be opened.");
            }
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_tattoo:lua:opened", ok, reason);

        private void Close(bool byPlayer)
        {
            PdShared.MenuNotice.Restore();
            PdShared.ShopCash.Stop();
            if (!open) { camera.Stop(); return; }
            open = false;
            Tick -= OnTick;
            SaveViewed();
            if (pool != null) pool.CloseAllMenus();
            ReleaseNamedScriptAudioBank("HUD_TATTOO_SHOP");
            pending = 0;
            // The player backed out: the camera stays until Lua has faded out (it closes the menu again then, and the
            // camera goes). Stopped here, the gameplay camera showed for half a second while the screen faded.
            if (byPlayer) { TriggerEvent("pd_tattoo:lua:closed"); return; }
            camera.Stop();
        }

        private void ReadOwned(string text)
        {
            worn.Clear();
            off.Clear();
            foreach (var line in (text ?? "").Split('\n'))
            {
                var f = line.Split('\t');
                if (f.Length < 2) continue;
                if (f[0] == "w") worn.Add(f[1]);
                else if (f[0] == "o") off.Add(f[1]);
            }
        }

        // ---- "not looked at yet": kept per character on this machine, as their viewed flags ---------

        private string ViewedKey => "viewed:" + who;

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

        private UIMenu NewMenu(string subtitleLabel)
        {
            string subtitle = Catalog.Text(subtitleLabel).ToUpperInvariant();
            var menu = new UIMenu("", subtitle, new System.Drawing.PointF(0, 0), banner, banner, false);
            if (menu.Subtitle != null) menu.Subtitle.Caption = subtitle;
            menu.MouseControlsEnabled = false;
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;
            menu.AddInstructionalButton(new InstructionalButton(IsInputDisabled(2) ? Control.FrontendLs : Control.FrontendLt, Catalog.Text("ITEM_ZOOM")));
            menu.AddInstructionalButton(new InstructionalButton(IsInputDisabled(2) ? Control.CursorAccept : Control.FrontendRightAxisX, Catalog.Text("ITEM_MOV_CAM")));
            pool.Add(menu);
            return menu;
        }

        private void Build()
        {
            pool = new MenuPool();
            zones.Clear();
            root = NewMenu("TAT_TITLE_0");
            foreach (var group in Catalog.Tattoos.Values.Where(t => t.Sex == sex).GroupBy(t => t.Row).OrderBy(g => g.Key))
            {
                string label;
                if (!Catalog.RowLabels.TryGetValue(group.Key, out label)) continue;
                var zone = new Zone { Row = group.Key, Tattoos = group.OrderBy(t => t.Order).ToList() };
                zone.Item = new UIMenuItem(Catalog.Text(label), "");
                root.AddItem(zone.Item);
                zone.Menu = NewMenu("TAT_TITLE_1_0");
                foreach (var t in zone.Tattoos) zone.Menu.AddItem(new UIMenuItem(Catalog.Text(t.Label), ""));
                root.BindMenuToItem(zone.Menu, zone.Item);
                var z = zone;
                zone.Menu.OnItemSelect += (sender, item, index) => Select(z, index);
                zones.Add(zone);
            }
            if (zones.Count == 0) root.AddItem(new UIMenuItem(Catalog.Text("TAT_NONE"), ""));
            foreach (var zone in zones) Refresh(zone);
            root.RefreshIndex();
            foreach (var zone in zones) zone.Menu.RefreshIndex();
            root.Visible = true;
        }

        private int PriceOf(Tattoo t) => off.Contains(t.Key) ? Catalog.Fee : t.Price;

        /// <summary>Their row text: a tattoo badge on a worn tattoo, else the price (the fee for one bought
        /// before); a star on tattoos not looked at yet. The zone's row on the first page has the star while
        /// any of its tattoos has.</summary>
        private void Refresh(Zone zone)
        {
            bool unseen = false;
            for (int i = 0; i < zone.Tattoos.Count && i < zone.Menu.MenuItems.Count; i++)
            {
                var t = zone.Tattoos[i];
                var item = zone.Menu.MenuItems[i];
                item.SetRightBadge(UIMenuItem.BadgeStyle.None);
                item.SetRightLabel("");
                if (worn.Contains(t.Key)) item.SetRightBadge(UIMenuItem.BadgeStyle.Tatoo);
                else
                {
                    int price = PriceOf(t);
                    item.SetRightLabel(price > 0 ? Catalog.Text("ITEM_COST", price.ToString("N0", CultureInfo.InvariantCulture)) : Catalog.Text("ITEM_FREE"));
                }
                bool isNew = false;   // no "new" stars (Joe, 2026-11-17); theirs: !viewed.Contains(t.Key)
                item.SetLeftBadge(isNew ? UIMenuItem.BadgeStyle.Star : UIMenuItem.BadgeStyle.None);
                unseen |= isNew;
                item.Description = Description(t);
            }
            zone.Item.SetLeftBadge(unseen ? UIMenuItem.BadgeStyle.Star : UIMenuItem.BadgeStyle.None);
        }

        /// <summary>What Enter does here, in words: the worn tattoos a purchase takes off (their rule).</summary>
        private string Description(Tattoo t)
        {
            if (worn.Contains(t.Key)) return Catalog.Text("ITEM_REM") + ".";
            var gone = worn.Select(k => { Tattoo w; return Catalog.Tattoos.TryGetValue(k, out w) ? w : null; })
                .Where(w => w != null && Catalog.Removes(t, w)).Select(w => Catalog.Text(w.Label)).ToList();
            if (gone.Count == 0) return "";
            return "Replaces your " + string.Join(", ", gone) + ".";
        }

        private Zone VisibleZone() => zones.FirstOrDefault(z => z.Menu.Visible);

        private void Select(Zone zone, int index)
        {
            if (index < 0 || index >= zone.Tattoos.Count) return;
            if (pending != 0) { if (Stalled) Notify("Your last purchase is still going through."); return; }
            pendingSince = GetGameTimer();
            var t = zone.Tattoos[index];
            string name = Catalog.Text(t.Label);
            if (worn.Contains(t.Key))
            {
                pending = nextRequest++;
                pendingTattoo = t;
                TriggerEvent("pd_tattoo:lua:remove", pending, t.Key, name);
                return;
            }
            int price = PriceOf(t);
            if (price > cash + bank)
            {
                PlaySoundFrontend(-1, "ERROR", Sounds, true);
                Notify(Catalog.Text("TAT_AFF"));
                return;
            }
            pending = nextRequest++;
            pendingTattoo = t;
            TriggerEvent("pd_tattoo:lua:buy", pending, t.Key, price, name);
        }

        private void OnResult(dynamic requestArg, dynamic okArg, dynamic ownedArg, dynamic cashArg, dynamic bankArg, dynamic messageArg)
        {
            if (!open || Int(requestArg) != pending) return;
            pending = 0;
            bool ok = (bool)okArg;
            int c = Int(cashArg), b = Int(bankArg);
            if (c >= 0) cash = c;
            if (b >= 0) bank = b;
            var t = pendingTattoo;
            pendingTattoo = null;
            if (ok)
            {
                bool wasWorn = t != null && worn.Contains(t.Key);
                ReadOwned((string)ownedArg);
                if (wasWorn) PlaySoundFrontend(-1, "Tattooing_Oneshot_Remove", "TATTOOIST_SOUNDS", true);
                else
                {
                    PlaySoundFrontend(-1, "Tattooing_Oneshot", "TATTOOIST_SOUNDS", true);
                    PlaySoundFrontend(-1, "PURCHASE", Sounds, true);
                }
                foreach (var zone in zones) Refresh(zone);
                var visible = VisibleZone();
                if (visible != null) visible.Menu.UpdateDescription();
                lastSelection = -1;      // show the row again: what is worn changed
            }
            else
            {
                PlaySoundFrontend(-1, "ERROR", Sounds, true);
            }
            string message = (string)messageArg;
            if (!string.IsNullOrEmpty(message)) Notify(message);
        }

        // ---- what the clone shows ------------------------------------------------------------------

        private static string ZoneOf(int row)
        {
            switch (row)
            {
                case 4: return "head";
                case 5: case 6: return "arms";
                case 7: case 8: return "legs";
                default: return "torso";
            }
        }

        private void Show(Tattoo t, int row)
        {
            showing = t;
            camera.Zone(ZoneOf(row));
            var keys = new List<string>();
            foreach (var key in worn)
            {
                Tattoo w;
                if (!Catalog.Tattoos.TryGetValue(key, out w)) continue;
                if (t != null && Catalog.Hides(t, w)) continue;
                keys.Add(key);
            }
            if (t != null && !worn.Contains(t.Key)) keys.Add(t.Key);
            TriggerEvent("pd_tattoo:lua:show", string.Join(",", keys), t != null ? t.Arm : "-");
            if (t != null)
            {
                camera.Face(t.Camera);
                if (viewed.Add(t.Key)) viewedDirty = true;
            }
        }

        // ---- every frame ---------------------------------------------------------------------------

        private async Task OnTick()
        {
            if (!open) return;
            if (!DoesEntityExist(clone)) { Close(true); return; }
            float dt = GetFrameTime();
            pool.ProcessMenus();
            PdShared.MenuNotice.Tick();
            var zone = VisibleZone();
            UIMenu current = zone != null ? zone.Menu : (root.Visible ? root : null);
            if (current == null)
            {
                if (pending == 0 || Stalled) Close(true);     // backed out of the first page: leave the parlour
                else (lastMenu ?? root).Visible = true;       // wait for the answer
                return;
            }
            int selection = current.CurrentSelection;
            if (current != lastMenu || selection != lastSelection)
            {
                bool leftZone = lastMenu != null && lastMenu != root && current == root;
                lastMenu = current;
                lastSelection = selection;
                if (zone != null)
                {
                    var t = selection >= 0 && selection < zone.Tattoos.Count ? zone.Tattoos[selection] : null;
                    Show(t, zone.Row);
                    if (t != null && zone.Menu.MenuItems[selection].LeftBadge == UIMenuItem.BadgeStyle.Star) Refresh(zone);
                }
                else
                {
                    // The first page: what is worn, the camera on the highlighted zone (theirs moves down for legs).
                    int row = selection >= 0 && selection < zones.Count ? zones[selection].Row : 0;
                    if (leftZone || showing != null) Show(null, row);   // back from a tattoo: the clone wears what is worn
                    else camera.Zone(ZoneOf(row));
                    // Ours: out of a zone the camera comes back to the front (Joe, 2026-11-28: turned to the head's side
                    // or round by the player, it stayed turned after leaving it).
                    if (leftZone) camera.Face("front");
                    if (leftZone) foreach (var z in zones) Refresh(z);
                }
            }
            foreach (int c in new[] { 1, 2, 24, 25, 68, 69, 70, 91, 92, 114, 257, 331 }) DisableControlAction(0, c, true);
            camera.Input(dt);
            camera.Update(dt);
            DrawMoney();
            await Task.FromResult(0);
        }

        private void DrawMoney()
        {
            PdShared.ShopCash.Frame(cash, bank);   // the game's own display, as their shops (was our own text)
        }

        private void Notify(string text)
        {
            notice = text;
            TriggerEvent("pd_tattoo:lua:notify", text);
        }

        // ---- dev driver (tools/tattoo/menu.py through devexec) --------------------------------------

        private void OnDev(dynamic cmdArg, dynamic argArg)
        {
            if (!open) return;
            string cmd = (string)cmdArg, arg = argArg == null ? "" : Convert.ToString(argArg, CultureInfo.InvariantCulture);
            var zone = VisibleZone();
            UIMenu menu = zone != null ? zone.Menu : root;
            int count = menu.MenuItems.Count;
            switch (cmd)
            {
                case "down":
                case "up":
                    int steps = string.IsNullOrEmpty(arg) ? 1 : int.Parse(arg, CultureInfo.InvariantCulture);
                    if (count > 0) menu.CurrentSelection = ((menu.CurrentSelection + (cmd == "down" ? steps : -steps)) % count + count) % count;
                    break;
                case "row":
                    int target = int.Parse(arg, CultureInfo.InvariantCulture);
                    if (target >= 0 && target < count) menu.CurrentSelection = target;
                    break;
                case "find":
                    int found = menu.MenuItems.FindIndex(i => i.Text.IndexOf(arg, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (found >= 0) menu.CurrentSelection = found;
                    break;
                case "open":
                    // open a zone by its text ("Left Arm") or their row number
                    int row;
                    var z = int.TryParse(arg, out row) ? zones.FirstOrDefault(x => x.Row == row)
                        : zones.FirstOrDefault(x => x.Item.Text.IndexOf(arg, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (z != null)
                    {
                        foreach (var other in zones) other.Menu.Visible = false;
                        root.CurrentSelection = zones.IndexOf(z);
                        root.Visible = false;
                        z.Menu.Visible = true;
                    }
                    break;
                case "select":
                    if (zone != null) Select(zone, menu.CurrentSelection);
                    else if (menu.CurrentSelection >= 0 && menu.CurrentSelection < zones.Count)
                    {
                        root.Visible = false;
                        zones[menu.CurrentSelection].Menu.Visible = true;
                    }
                    break;
                case "back":
                    if (zone != null) { zone.Menu.Visible = false; root.Visible = true; }
                    else Close(true);
                    break;
                case "zoom":
                    camera.SetZoom(arg == "on");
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
                var zone = VisibleZone();
                UIMenu menu = zone != null ? zone.Menu : root;
                sb.Append(",\"page\":\"").Append(zone != null ? "zone" : "root").Append("\",\"zone\":").Append(zone != null ? zone.Row : -1)
                  .Append(",\"selection\":").Append(menu.CurrentSelection)
                  .Append(",\"description\":\"").Append(Esc(menu.MenuItems.Count > 0 && menu.CurrentSelection >= 0 ? menu.MenuItems[menu.CurrentSelection].Description : ""))
                  .Append("\",\"camera\":{\"side\":\"").Append(camera.Side).Append("\",\"heading\":").Append(camera.Heading.ToString("0.0", CultureInfo.InvariantCulture))
                  .Append(",\"turning\":").Append(camera.Turning ? "true" : "false").Append("},\"showing\":")
                  .Append(showing != null ? "\"" + showing.Key + "\"" : "null").Append(",\"rows\":[");
                for (int i = 0; i < menu.MenuItems.Count; i++)
                {
                    var item = menu.MenuItems[i];
                    if (i > 0) sb.Append(',');
                    sb.Append("{\"text\":\"").Append(Esc(item.Text)).Append('"');
                    if (zone != null && i < zone.Tattoos.Count)
                    {
                        var t = zone.Tattoos[i];
                        sb.Append(",\"key\":\"").Append(t.Key).Append("\",\"price\":").Append(PriceOf(t))
                          .Append(",\"worn\":").Append(worn.Contains(t.Key) ? "true" : "false")
                          .Append(",\"off\":").Append(off.Contains(t.Key) ? "true" : "false")
                          .Append(",\"camera\":\"").Append(t.Camera).Append("\",\"arm\":\"").Append(t.Arm).Append('"');
                    }
                    sb.Append('}');
                }
                sb.Append(']');
            }
            sb.Append(",\"worn\":[").Append(string.Join(",", worn.Select(k => "\"" + k + "\""))).Append(']')
              .Append(",\"cash\":").Append(cash).Append(",\"bank\":").Append(bank).Append(",\"pending\":").Append(pending)
              .Append(",\"notice\":\"").Append(Esc(notice)).Append("\"}");
            return sb.ToString();
        }

        private static string Esc(string s) => (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");
    }
}
