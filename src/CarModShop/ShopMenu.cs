using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// Los Santos Customs' menu. pd_carmod's Lua (client/bridge.lua) opens it once the server let the car
    /// in, and does everything that touches the server. This side owns the pages (Rockstar's own, as
    /// tools/carmod/crawl.py walked them for this model), the preview of the highlighted row on the car,
    /// the camera, and the money shown.
    ///
    /// A page is a NativeUI menu; a row that opens a page opens it as a submenu, Backspace goes back, and
    /// backing out of the first page leaves the shop. Highlighting a row puts it on the car (what it
    /// changes is undone when the highlight moves on, the page closes or the shop is left); Enter buys it.
    ///
    /// Events: Lua -> C#  pd_carmod:cs:open / result / close / dev
    ///         C# -> Lua  pd_carmod:lua:opened / buy / closed
    /// </summary>
    public partial class ShopMenu : BaseScript
    {
        private class Shown
        {
            public Page Page;
            public UIMenu Menu;
            public List<Row> Rows;
        }

        private bool open;
        private int veh;
        private string model, rootId, banner, kind = "lsc";
        private Row confirming;                                  // Benny's upgrade row asked to confirm (their bConfirmSupermodUpgrade)
        private readonly Pose pose = new Pose();
        private int cash, bank;
        private MenuPool pool;
        private readonly List<Shown> shown = new List<Shown>();
        private readonly ShopCamera camera = new ShopCamera();
        private Shown lastShown;
        private int lastSelection = -1;
        private Row previewing;
        private Dictionary<string, int[]> backup;               // what the preview replaced, to put back
        private int pending;                                     // purchase request in flight (0: none)
        private int nextRequest = 1;
        private Row pendingRow;
        private int pendingSince, pendingTimeout;
        private readonly Dictionary<int, Row> late = new Dictionary<int, Row>();   // given up on, may still be bought
        private const int AnswerTimeout = 20000;                 // a request with no answer by then is given up
        private string notice = "";

        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);
        private static string Money(int v) => "$" + v.ToString("N0", CultureInfo.InvariantCulture);

        public ShopMenu()
        {
            EventHandlers["pd_carmod:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_carmod:cs:switch"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnSwitch);
            EventHandlers["pd_carmod:cs:result"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnResult);
            EventHandlers["pd_carmod:cs:close"] += new Action<dynamic>(reason => Close(false));
            EventHandlers["pd_carmod:cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(pool, t as string));
            EventHandlers["pd_carmod:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["pd_carmod:cs:services"] += new Action<dynamic>(OnServices);
            EventHandlers["pd_carmod:cs:repair"] += new Action<dynamic, dynamic>(OnRepair);
            EventHandlers["pd_carmod:cs:repairResult"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnRepairResult);
            EventHandlers["pd_carmod:cs:plateResult"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnPlateResult);
            EventHandlers["pd_carmod:cs:serviceResult"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnServiceResult);
            EventHandlers["onResourceStop"] += new Action<string>(name =>
            {
                if (name != GetCurrentResourceName()) return;
                if (open) { Unpreview(); pose.Clear(veh); camera.Stop(); }
            });
            Exports.Add("csState", new Func<string>(DescribeState));
        }

        // ---- opening and closing -------------------------------------------------------------------

        private async void OnOpen(dynamic netArg, dynamic modelArg, dynamic rootArg, dynamic versionArg, dynamic cashArg, dynamic bankArg, dynamic bannerArg, dynamic interiorArg, dynamic kindArg)
        {
            if (open) Close(false);
            try
            {
                Catalog.Load();
                if (Catalog.Version != (string)versionArg) { Opened(false, "The shop is out of date. Try again after a restart."); return; }
                veh = NetworkGetEntityFromNetworkId(Int(netArg));
                model = (string)modelArg;
                rootId = (string)rootArg;
                banner = (string)bannerArg;
                camera.Interior = (string)interiorArg ?? "";
                kind = (string)kindArg ?? "lsc";
                confirming = null;
                cash = Int(cashArg);
                bank = Int(bankArg);
                Page root;
                if (veh == 0 || !Catalog.Pages.TryGetValue(rootId ?? "", out root)) { Opened(false, "We can't work on this car."); return; }

                RequestStreamedTextureDict(banner, false);
                int deadline = GetGameTimer() + 3000;
                while (!HasStreamedTextureDictLoaded(banner) && GetGameTimer() < deadline) await Delay(0);

                SetVehicleModKit(veh, 0);
                pool = new MenuPool();
                shown.Clear(); repairRow = null; repairHidden.Clear();
                plateRow = null; platePreviewText = null;
                backup = null;
                previewing = null;
                pending = 0;
                late.Clear();
                lastShown = null;
                lastSelection = -1;
                Push(root, null);
                camera.Target(root.Cam, root.Angle, root.Z, root.Radius, new Vector3(root.LookX, root.LookY, root.LookZ), root.MinZ, root.MaxZ);
                camera.Start(veh);
                open = true;
                Tick += OnTick;
                Opened(true, "");
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_carmod] open failed: " + e);
                camera.Stop();
                Opened(false, "The shop could not be opened.");
            }
        }

        // ---- requests to the server ------------------------------------------------------------------

        private void StartPending(Row row, int timeout = AnswerTimeout)
        {
            pendingTimeout = timeout;
            pending = nextRequest++;
            pendingRow = row;
            pendingSince = GetGameTimer();
        }

        /// <summary>Is this the answer the menu waits for (then it no longer waits), or one it had given up on?
        /// The server did what it was asked either way, so a late one counts too.</summary>
        private bool Answered(dynamic requestArg)
        {
            if (late.Remove(Int(requestArg))) return open;
            if (!open || pending == 0 || Int(requestArg) != pending) return false;
            pending = 0;
            return true;
        }

        /// <summary>No answer came (it was lost on the way): the player can look on, or leave. Nothing more is sold until it does come, or the
        /// request fails for good (ox_lib gives up after 5 minutes: Carmod.ask answers no).</summary>
        private void GiveUpWaiting()
        {
            if (pending == 0 || GetGameTimer() - pendingSince < pendingTimeout) return;
            late[pending] = pendingRow;            // null for the services, the plate and the repair
            pending = 0;
            pendingRow = null;
            Notify("The shop is taking its time. You can wait, or leave.");
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_carmod:lua:opened", ok, reason);

        private void Close(bool byPlayer)
        {
            PdShared.MenuNotice.Restore();
            PdShared.ShopCash.Stop();
            if (!open) { camera.Stop(); return; }
            DropSellQuestion();
            open = false;
            Tick -= OnTick;
            Unpreview();
            pose.Clear(veh);
            if (pool != null) pool.CloseAllMenus();
            camera.Stop();
            shown.Clear(); repairRow = null; repairHidden.Clear();
            pending = 0;
            if (byPlayer) TriggerEvent("pd_carmod:lua:closed");
        }

        // ---- pages ---------------------------------------------------------------------------------

        private Shown Push(Page page, Shown parent)
        {
            var menu = new UIMenu("", Catalog.Text(page.Title).ToUpperInvariant(), new System.Drawing.PointF(0, 0), banner, banner, false);
            if (menu.Subtitle != null) menu.Subtitle.Caption = Catalog.Text(page.Title).ToUpperInvariant();
            menu.MouseControlsEnabled = false;
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;  // backing out lands on the row that opened the page, as theirs
            // Their help keys: zoom (Left Shift on a keyboard, LT on a pad); turning is a drag or the right stick.
            menu.AddInstructionalButton(new InstructionalButton(IsInputDisabled(2) ? Control.FrontendLs : Control.FrontendLt, "Zoom"));
            var entry = new Shown { Page = page, Menu = menu, Rows = page.Rows.ToList() };
            AddPlateRow(entry);
            foreach (var row in entry.Rows) menu.AddItem(new UIMenuItem(RowText(row), ""));
            Refresh(entry);
            menu.OnItemSelect += (sender, item, index) => Select(entry, index);
            pool.Add(menu);
            if (parent != null)
            {
                menu.ParentMenu = parent.Menu;
                parent.Menu.Visible = false;
            }
            shown.Add(entry);
            menu.Visible = true;
            // Open on the row that is on the car now, as theirs does.
            // Only this page: MenuPool.RefreshIndex would put every open page's highlight back on its first
            // row, and backing out has to land on the row that opened this one.
            menu.RefreshIndex();
            int fitted = entry.Rows.FindIndex(r => r.Opens == null && CarState.Has(veh, r.Effect, backup));
            if (fitted >= 0) menu.CurrentSelection = fitted;
            return entry;
        }

        private static string RowText(Row row) => Catalog.Text(row.Label, row.Numbers.Where(n => n.All(char.IsDigit) && n.Length < 4).ToList());

        /// <summary>Right-hand side of every row: the price, a car badge on what is fitted, a lock.</summary>
        private void Refresh(Shown entry)
        {
            for (int i = 0; i < entry.Rows.Count && i < entry.Menu.MenuItems.Count; i++)
            {
                var row = entry.Rows[i];
                var item = entry.Menu.MenuItems[i];
                item.SetRightBadge(UIMenuItem.BadgeStyle.None);
                item.SetRightLabel("");
                if (RefreshRepair(row, item)) continue;
                if (RefreshService(row, item)) continue;
                if (RefreshPlate(row, item)) continue;
                if (OpensWithRims(row))
                {
                    // Their Wheel Color and Tire Design are only available with custom wheels on (CMM_WHEELS_MAIN's builder).
                    bool ok = HasCustomWheels();
                    item.Enabled = ok;
                    item.Description = ok ? "" : "Fit custom wheels first.";
                    continue;
                }
                if (row.Locked) { item.SetRightBadge(UIMenuItem.BadgeStyle.Lock); continue; }
                if (row.Opens != null) continue;
                if (row.Upgrade != null)
                {
                    // Their upgrade rows: a car icon for the model the car already is, else the price.
                    if (row.Upgrade == model) item.SetRightBadge(UIMenuItem.BadgeStyle.Car);
                    else item.SetRightLabel(Money(row.Price));
                    continue;
                }
                if (CarState.Has(veh, row.Effect, backup)) item.SetRightBadge(UIMenuItem.BadgeStyle.Car);
                else item.SetRightLabel(row.Price > 0 ? Money(row.Price) : Catalog.Text("ITEM_FREE"));
            }
        }

        private Shown Visible() => shown.LastOrDefault(s => s.Menu.Visible);

        // Ours: their exhaust camera (SETUP_CARMOD_CAM's CMM_EXHAUST case) turns to the side only for the cars
        // they list (USE_SIDE_L_CAM_FOR_MUFFLER, USE_REAR_R_CAM_FOR_MUFFLER: those rows carry their own camera
        // from the crawl); every other car stays behind, where a side exit can't be seen (Joe, 2026-11-28). The
        // car gives no way to find the part (its exhaust bones stay where they are whatever exhaust is on), so
        // an exhaust its own name calls a side one gets what theirs gives their side-exit cars: the left side
        // camera (MOD_CAM_SIDE_L, no turn). A rear quarter was tried: on the Brigham, whose side exits are
        // behind the front wheels, it put them at the far end of the picture (recorded 2026-11-29).
        private const float SideExhaustAngle = 0f;

        private static bool IsSideExhaust(Row row, string cam)
        {
            if (row == null || cam != "MOD_CAM_REAR" || row.Effect.Count != 1 || !row.Effect.ContainsKey("m4")) return false;
            return RowText(row).IndexOf("side", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        // The crawl walked every car on its stock wheels, where their Wheel Color and Tire Design open nothing; with
        // custom wheels theirs open the wheel colour list and the tyre list, one page each, shared by every car.
        // (A few cars' own rows do open a tyre list: on stock wheels theirs is greyed out for them too.)
        private static bool OpensWithRims(Row row) =>
            row.Label == "CMOD_MOD_TYR1" || (row.Opens == null && row.Label == "CMOD_MOD_WCL");

        private bool HasCustomWheels() =>
            GetVehicleMod(veh, 23) != -1 || GetVehicleMod(veh, 24) != -1;        // MOD_WHEELS, MOD_REAR_WHEELS

        private static string RimsPage(Row row) =>
            Catalog.Pages.Where(p => row.Label == "CMOD_MOD_WCL" ? p.Value.Menu == "CMM_WHEEL_COL"
                    : p.Value.Menu == "CMM_WHEEL_ACCS" && p.Value.Control == 1)
                .Select(p => p.Key).OrderBy(k => k, StringComparer.Ordinal).FirstOrDefault();

        private void Select(Shown entry, int index)
        {
            if (index < 0 || index >= entry.Rows.Count || pending != 0) return;
            var row = entry.Rows[index];
            bool buys = row == repairRow || row == plateRow || IsService(row)
                || (!row.Locked && row.Opens == null && !OpensWithRims(row));
            if (buys && late.Count > 0)
            {
                // Asked again now, the first purchase could still go through and be paid for twice.
                Notify("Your last purchase is still going through.");
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            if (row == repairRow) { SelectRepair(); return; }
            if (IsService(row)) { SelectService(entry, index, row); return; }
            if (row == plateRow) { SelectPlate(); return; }
            if (row.Locked) { Notify("That isn't available."); return; }
            string opens = row.Opens;
            if (OpensWithRims(row))
            {
                if (!HasCustomWheels())
                {
                    Notify("Fit custom wheels first.");
                    PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                    return;
                }
                opens = RimsPage(row);
                if (opens == null) return;
            }
            if (opens != null)
            {
                Page next;
                if (!Catalog.Pages.TryGetValue(opens, out next)) return;
                if (Catalog.IsNeonColourPage(next) && !CarState.HasNeon(veh, backup))
                {
                    Notify(Catalog.Text("CMOD_NOKIT"));      // theirs: no colour without a neon kit
                    PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                    return;
                }
                Unpreview();
                // Their submenu replaces the one it was opened from; anything deeper is gone.
                int at = shown.IndexOf(entry);
                foreach (var gone in shown.Skip(at + 1).ToList()) { gone.Menu.Visible = false; shown.Remove(gone); }
                Push(next, entry);
                PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            if (row.Upgrade != null) { SelectUpgrade(entry, index, row); return; }
            if (CarState.Has(veh, row.Effect, backup)) { Notify("You already have this."); return; }
            int total = cash + bank;
            if (row.Price > total) { Notify("You can't afford that."); PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true); return; }
            StartPending(row);
            // The pearlescent the paint brought with it (see the server's withPearl): read off the preview.
            int pearl = -1;
            if (previewing == row && row.Effect.ContainsKey("p1")) pearl = CarState.Read(veh, "x0")[0];
            TriggerEvent("pd_carmod:lua:buy", pending, row.Page, row.Index, row.Price, pearl);
        }

        /// <summary>Their DO_STAGE_SUPERMOD on accept: the model the car already is (CMOD_HAVE), can't afford
        /// (their text), else the first press asks to confirm (CMOD_SMOD_CONF with the model's name) and the
        /// second upgrades.</summary>
        private void SelectUpgrade(Shown entry, int index, Row row)
        {
            var item = entry.Menu.MenuItems[index];
            if (row.Upgrade == model) { Notify(Catalog.Text("CMOD_HAVE")); return; }
            if (row.Price > cash + bank)
            {
                Notify(Catalog.Text("CMOD_AFF_SM"));
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            if (confirming != row)
            {
                confirming = row;
                item.Description = Catalog.Text("CMOD_SMOD_CONF").Replace("~a~", RowText(row));
                entry.Menu.UpdateDescription();
                PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            confirming = null;
            item.Description = "";
            StartPending(row, 60000);                              // the new car is made and dressed first
            TriggerEvent("pd_carmod:lua:upgrade", pending, row.Page, row.Index, row.Price);
        }

        /// <summary>The upgrade went through: the car is the new one, and the menu starts again from its main
        /// page (theirs goes back to CMM_MOD with the new car).</summary>
        private void OnSwitch(dynamic requestArg, dynamic netArg, dynamic modelArg, dynamic rootArg, dynamic cashArg, dynamic bankArg)
        {
            // Also when the menu had stopped waiting for it: the player sits in the new car by now, the old one goes.
            if (!Answered(requestArg)) return;
            pending = 0;
            pendingRow = null;
            cash = Int(cashArg);
            bank = Int(bankArg);
            Unpreview();
            pose.Clear(veh);
            veh = NetworkGetEntityFromNetworkId(Int(netArg));
            model = (string)modelArg;
            rootId = (string)rootArg;
            Page root;
            if (veh == 0 || rootId == null || !Catalog.Pages.TryGetValue(rootId, out root)) { Close(true); return; }
            pool.CloseAllMenus();
            shown.Clear(); repairRow = null; repairHidden.Clear();
            pool = new MenuPool();
            backup = null;
            previewing = null;
            lastShown = null;
            lastSelection = -1;
            Push(root, null);
            camera.Target(root.Cam, root.Angle, root.Z, root.Radius, new Vector3(root.LookX, root.LookY, root.LookZ), root.MinZ, root.MaxZ);
            camera.Start(veh);
            Notify(Catalog.Text("CMOD_SUPERMOD2"));
        }

        private void OnResult(dynamic requestArg, dynamic okArg, dynamic messageArg, dynamic cashArg, dynamic bankArg)
        {
            bool ok = (bool)okArg;
            Row row;
            int request = Int(requestArg);
            if (late.TryGetValue(request, out row))
            {
                // The answer to a purchase the menu had stopped waiting for: it was charged and recorded, so the
                // part goes on the car (also when the player has left the menu since).
                late.Remove(request);
                if (!ok || row == null) return;
                if (!open)
                {
                    if (DoesEntityExist(veh)) CarState.Apply(veh, row.Effect);
                    return;
                }
            }
            else
            {
                if (!Answered(requestArg)) return;
                row = pendingRow;
                pendingRow = null;
            }
            if (cashArg != null) cash = Int(cashArg);
            if (bankArg != null) bank = Int(bankArg);
            if (ok && row != null)
            {
                if (previewing != row) { Unpreview(); CarState.Apply(veh, row.Effect); }
                if (row.Effect.ContainsKey("bp"))      // theirs puts new tyres on (SET_VEHICLE_TYRE_FIXED on each)
                    for (int wheel = 0; wheel < 8; wheel++) SetVehicleTyreFixed(veh, wheel);
                backup = null;              // what is on the car now is bought: nothing to put back
                previewing = null;
                PlaySoundFrontend(-1, "PURCHASE", "HUD_LIQUOR_STORE_SOUNDSET", true);
                foreach (var s in shown) Refresh(s);
                lastSelection = -1;         // preview the same row again (it is the fitted one now)
            }
            string message = (string)messageArg;
            if (!string.IsNullOrEmpty(message)) Notify(message);
        }

        // ---- previews ------------------------------------------------------------------------------

        // A preview waiting for its parts to stream in (their bPreloadMods): the car keeps the last preview
        // until then, so no part is ever drawn missing.
        private Row loadingRow;
        private Dictionary<string, int[]> loadingBackup;
        private int loadingSince;
        private int hornAt, hornTime;                            // their bTriggerHorn: 150 ms after the horn is fitted
        private int hornUntil;                                   // player control is off until then (see StartHorn)
        private static readonly Dictionary<string, int[]> NoEffect = new Dictionary<string, int[]>();
        private const int PreloadTimeout = 3000;

        /// <summary>
        /// Puts the highlighted row on the car in one step, from the car as bought: what earlier previews
        /// changed goes back (every layer they touch, see CarState.Related) and the row's effect goes on,
        /// in the same frame, once the row's parts have streamed in. Nothing is taken off first and put
        /// back after, so a part that stays is never fitted again.
        /// </summary>
        private void Preview(Row row)
        {
            CancelLoading();
            var effect = row == null || row.Opens != null || row.Upgrade != null ? NoEffect : row.Effect;
            var noted = new Dictionary<string, int[]>();
            if (backup != null) foreach (var pair in backup) noted[pair.Key] = pair.Value;
            foreach (var key in CarState.Related(effect.Keys))
                if (!noted.ContainsKey(key)) noted[key] = CarState.Read(veh, key);
            var state = new Dictionary<string, int[]>(noted);
            foreach (var pair in effect) state[pair.Key] = pair.Value;
            ReleasePreloadMods(veh);
            if (CarState.Preload(veh, CarState.Changes(veh, state)))
            {
                loadingRow = row;
                loadingBackup = noted;
                loadingSince = GetGameTimer();
                return;
            }
            Fit(row, noted, effect);
        }

        /// <summary>
        /// What was noted goes back first, except what the row sets itself (so a part the row replaces is
        /// never fitted in between), then the row: a paint row's type then brings its own pearlescent over
        /// the noted one, as their preview shows it.
        /// </summary>
        private void Fit(Row row, Dictionary<string, int[]> noted, Dictionary<string, int[]> effect)
        {
            var restore = new Dictionary<string, int[]>();
            foreach (var pair in noted) if (!effect.ContainsKey(pair.Key)) restore[pair.Key] = pair.Value;
            CarState.Apply(veh, CarState.Changes(veh, restore));
            if (effect.Count > 0) CarState.Apply(veh, effect);
            bool on = effect.Count > 0;
            backup = on ? noted : null;
            previewing = on ? row : null;
            bool lights = false;
            hornAt = 0;
            StopHorn();
            foreach (var key in effect.Keys)
            {
                if (key.StartsWith("n") || key == "xe" || key == "t22") lights = true;          // see lights and neons
                if (key == "m14") { hornAt = GetGameTimer() + 150; hornTime = HornTime(effect[key].Length > 0 ? effect[key][0] : -1); }
            }
            SetVehicleLights(veh, lights ? 2 : 0);
        }

        /// <summary>
        /// The previewed horn, as theirs: START_VEHICLE_HORN for the horn's time. The car's driver is the
        /// player, and the player's input turns a scripted horn off the next frame (no horn pressed): every
        /// preview was cut to one frame, so nothing was heard (Joe, 2026-11-28). SET_HORN_PERMANENTLY_ON_TIME
        /// for the same time keeps it on over the player's input (measured: a 1 s horn sounds 1.5 s with its
        /// release, a 4.5 s one 5 s); with it alone nothing sounds. Player control off didn't help.
        /// </summary>
        private void StartHorn()
        {
            Function.Call((Hash)0x9D44FCCE98450843, veh, (float)hornTime);   // SET_HORN_PERMANENTLY_ON_TIME
            StartVehicleHorn(veh, hornTime, (uint)GetHashKey("HELDDOWN"), false);
            hornStarted = GetGameTimer();
            hornUntil = hornStarted + hornTime;
        }

        // The first horn of a visit went quiet after one frame, every time (its sound not loaded yet, it seems;
        // the same horn played in full when highlighted again: recorded 2026-11-29). A horn that has gone quiet
        // early is started once more.
        private int hornStarted;
        private bool hornRetried;

        /// <summary>A horn still sounding stops when the highlight moves on (theirs starts the next one).</summary>
        private void StopHorn()
        {
            if (hornUntil == 0) return;
            if (GetGameTimer() < hornUntil && veh != 0 && DoesEntityExist(veh))
            {
                Function.Call((Hash)0x9D44FCCE98450843, veh, 0f);
            }
            hornUntil = 0;
        }

        private void CancelLoading()
        {
            loadingRow = null;
            loadingBackup = null;
        }

        /// <summary>Every frame: fits a preview once its parts have loaded, and sounds a previewed horn.</summary>
        private void UpdatePreview()
        {
            if (loadingBackup != null && (HasPreloadModsFinished(veh) || GetGameTimer() - loadingSince > PreloadTimeout))
            {
                var row = loadingRow;
                var effect = row == null || row.Opens != null || row.Upgrade != null ? NoEffect : row.Effect;
                var noted = loadingBackup;
                CancelLoading();
                Fit(row, noted, effect);
            }
            if (hornAt != 0 && GetGameTimer() >= hornAt)
            {
                hornAt = 0;
                hornRetried = false;
                StartHorn();
            }
            int since = GetGameTimer() - hornStarted;
            if (hornUntil != 0 && !hornRetried && since > 50 && since < 500 && !IsHornActive(veh))
            {
                hornRetried = true;
                StartHorn();
            }
            if (hornUntil != 0 && GetGameTimer() >= hornUntil) StopHorn();
        }

        // Their preview length per horn (carmod_shop_core's SWITCH on CARMOD_HORN_ENUM, whose ordinal is the horn
        // mod index + 1; stock and the air horns 1 s). It used to be 1 s for every horn, which cut the musical
        // and the long horns short (feedback 2026-11-17).
        private static readonly int[] HornTimes = {
            1000,                                   // HORN_STOCK
            1960, 1790, 1990, 2400,                 // INDEP 1-4
            2000, 2000, 1500, 2500,                 // HIPSTER 1-4
            1000, 1000, 1000, 1000, 1000, 1000, 1000, 1000,   // BUSINESS2 scale C0..C1
            5500, 5500, 5500, 4500, 4500, 4500, 4500,         // BUSINESS1 1-7
            4000, 2500, 5000, 4000, 2500, 5000,     // LUXE 1-3 full, preview
            5500, 9500, 5500, 9500,                 // LOWRIDER 1-2 full, preview
            10500, 7000, 10500, 7000,               // HALLOWEEN 1-2 full, preview
            15000, 10000, 10000, 15000, 10000, 10000,  // XM15 1-3 full, preview
            1000, 1000, 1000,                       // TRUCK, COP, CLOWN
            3500, 5500, 4500, 4500, 4500,           // MUSICAL 1-5
            4500,                                   // SAD_TROMBONE
        };

        private static int HornTime(int modIndex)
        {
            int ordinal = modIndex + 1;
            return ordinal >= 0 && ordinal < HornTimes.Length ? HornTimes[ordinal] : 1000;
        }

        private void Unpreview()
        {
            UnpreviewPlate();
            CancelLoading();
            hornAt = 0;
            StopHorn();
            bool exists = veh != 0 && DoesEntityExist(veh);
            if (backup != null && exists) CarState.Apply(veh, CarState.Changes(veh, backup));
            backup = null;
            previewing = null;
            if (exists) { SetVehicleLights(veh, 0); ReleasePreloadMods(veh); }
        }

        // ---- every frame ---------------------------------------------------------------------------

        private async Task OnTick()
        {
            if (!open) return;
            if (!DoesEntityExist(veh)) { Close(true); return; }
            if (!NetworkHasControlOfEntity(veh)) NetworkRequestControlOfEntity(veh);
            float dt = GetFrameTime();
            pool.ProcessMenus();
            PdShared.MenuNotice.Tick();
            GiveUpWaiting();
            var current = Visible();
            if (current == null)
            {
                if (pending == 0) Close(true);     // backed out of the first page: leave the shop
                return;
            }
            // A page closed with Backspace: drop it (and undo its preview).
            while (shown.Count > 0 && shown.Last() != current && !shown.Last().Menu.Visible) shown.RemoveAt(shown.Count - 1);

            int selection = current.Menu.CurrentSelection;
            if (current != lastShown || selection != lastSelection)
            {
                lastShown = current;
                lastSelection = selection;
                var row = selection >= 0 && selection < current.Rows.Count ? current.Rows[selection] : null;
                if (confirming != null && confirming != row)
                {
                    // Moving off the row drops the question (theirs rebuilds the menu without it).
                    int at = current.Rows.IndexOf(confirming);
                    if (at >= 0) { current.Menu.MenuItems[at].Description = ""; current.Menu.UpdateDescription(); }
                    confirming = null;
                }
                if (row == null || row != svcSellRow) DropSellQuestion();
                Preview(row);
                PreviewPlate(row);
                var p = current.Page;
                pose.Set(veh, row != null && row.Pose != null ? row.Pose : p.Pose);
                bool rowCam = row != null && row.Cam != null;
                string cam = rowCam ? row.Cam : p.Cam;
                float angle = rowCam ? row.CamAngle : p.Angle;
                if (IsSideExhaust(row, cam)) { cam = "MOD_CAM_SIDE_L"; angle = SideExhaustAngle; }
                camera.Target(cam, angle, rowCam ? row.CamZ : p.Z, p.Radius,
                    new Vector3(p.LookX, p.LookY, p.LookZ), p.MinZ, p.MaxZ);
            }
            // The left mouse button drags the camera and Left Shift zooms: not the car's weapons or the
            // gameplay camera.
            UpdatePreview();
            foreach (int c in new[] { 1, 2, 21, 24, 25, 68, 69, 70, 91, 92, 114, 257, 331 }) DisableControlAction(0, c, true);
            camera.Input(dt);
            camera.Update(veh, dt);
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
            TriggerEvent("pd_carmod:lua:notify", text);
        }

        // ---- dev driver (tools/carmod/menu.py through devexec) --------------------------------------

        private void OnDev(dynamic cmdArg, dynamic argArg)
        {
            if (!open) return;
            string cmd = (string)cmdArg, arg = argArg == null ? "" : Convert.ToString(argArg, CultureInfo.InvariantCulture);
            var current = Visible();
            if (current == null) return;
            var menu = current.Menu;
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
                    int found = current.Rows.FindIndex(r => RowText(r).IndexOf(arg, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (found >= 0) menu.CurrentSelection = found;
                    break;
                case "select":
                    Select(current, menu.CurrentSelection);
                    break;
                case "back":
                    if (current.Menu.ParentMenu != null) { menu.Visible = false; current.Menu.ParentMenu.Visible = true; shown.Remove(current); Unpreview(); lastShown = null; }
                    else Close(true);
                    break;
                case "orbit":
                    camera.Orbit(float.Parse(arg, CultureInfo.InvariantCulture));
                    break;
            }
        }

        private string DescribeState()
        {
            var sb = new StringBuilder("{");
            sb.Append("\"open\":").Append(open ? "true" : "false").Append(",\"kind\":\"").Append(kind)
              .Append("\",\"model\":\"").Append(Esc(model)).Append("\",\"confirming\":").Append(confirming != null ? "true" : "false");
            var current = open ? Visible() : null;
            if (current != null)
            {
                sb.Append(",\"page\":\"").Append(current.Page.Id).Append("\",\"menu\":\"").Append(current.Page.Menu)
                  .Append("\",\"title\":\"").Append(Esc(Catalog.Text(current.Page.Title))).Append("\",\"selection\":")
                  .Append(current.Menu.CurrentSelection).Append(",\"depth\":").Append(shown.Count).Append(",\"rows\":[");
                for (int i = 0; i < current.Rows.Count; i++)
                {
                    var r = current.Rows[i];
                    if (i > 0) sb.Append(',');
                    sb.Append("{\"text\":\"").Append(Esc(RowText(r))).Append("\",\"price\":").Append(r.Price)
                      .Append(",\"opens\":").Append(r.Opens != null ? "true" : "false")
                      .Append(",\"upgrade\":").Append(r.Upgrade != null ? "\"" + r.Upgrade + "\"" : "null")
                      .Append(",\"fitted\":").Append(r.Opens == null && CarState.Has(veh, r.Effect, backup) ? "true" : "false").Append('}');
                }
                sb.Append(']');
            }
            sb.Append(",\"cash\":").Append(cash).Append(",\"bank\":").Append(bank).Append(",\"pending\":").Append(pending)
              .Append(",\"notice\":\"").Append(Esc(notice)).Append("\"}");
            return sb.ToString();
        }

        private static string Esc(string s) => (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");
    }
}
