using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace GunShop
{
    /// <summary>
    /// Browsing an Ammu-Nation the way GTA does it. pd_guns' Lua (client/bridge.lua) opens this after the
    /// server let the player in, and does everything that touches the server. This side owns:
    ///   - the wall (Wall.cs): the guns on their hooks, the picked one floating out, turnable;
    ///   - the camera (ShopCamera.cs), eased to the section of wall being looked at;
    ///   - the menu: on the wall it is a single row that changes with the picked gun (arrow keys move
    ///     from gun to gun by Rockstar's neighbour table, not up and down a list); Enter buys, or on an
    ///     owned gun opens its list of ammo, attachments and tints, where scrolling shows each part on
    ///     the gun before it is bought;
    ///   - the description and stat bars under the row.
    /// Events: Lua -> C#  pd_guns:cs:open / result / close / dev
    ///         C# -> Lua  pd_guns:lua:opened / buy / equip / focus / closed
    /// </summary>
    public class ShopMenu : BaseScript
    {
        private const string Banner = "shopui_title_gunclub";
        private const string ShopSounds = "HUD_AMMO_SHOP_SOUNDSET";
        // Controls (frontend ones work on keyboard and pad alike).
        private const int KeyUp = 172, KeyDown = 173, KeyLeft = 174, KeyRight = 175;
        private const int ZoomTrigger = 207, ZoomButton = 203; // LT / Page Down, X / Space
        private const int TurnHold = 25;                        // right mouse button
        private const int StickX = 220, StickY = 221, LookX = 1, LookY = 2;
        private const float MaxPitch = 64f, MaxYaw = 35f;       // how far a gun can be turned (theirs)
        private const float ZoomFov = 0.6f;                     // field of view while zooming, as a share
        private const int RepeatFirstMs = 320, RepeatMs = 130;

        private enum RowKind { Ammo, Part, Tints, Tint }

        private class Row
        {
            public RowKind Kind;
            public Part Part;
            public Tint Tint;
            public UIMenuItem Item;
        }

        // ---- session state ----
        private bool open;
        private int openToken;
        private Shop shop;
        private Locate locate;
        private int cash, bank;
        private Owned owned = new Owned();
        private readonly Wall wall = new Wall();
        private readonly ShopCamera camera = new ShopCamera();
        private Slot current;
        private Vector3 turn;
        private bool devZoom;
        private int pendingRequest, nextRequest, pendingSince;
        private const int AnswerTimeout = 20000;
        /// <summary>No answer for a long while: the player may leave (it stays blocked for buying: it may still come).</summary>
        private bool Stalled => pendingRequest != 0 && GetGameTimer() - pendingSince > AnswerTimeout;
        private string pendingSound;

        // ---- menus ----
        private MenuPool pool;
        private UIMenu wallMenu, partsMenu, tintsMenu;
        private UIMenuItem wallItem;
        private readonly List<Row> partRows = new List<Row>();
        private readonly List<Row> tintRows = new List<Row>();
        private UIMenu lastMenu;
        private int lastSelection = -1;
        private List<Part> shownParts; // what the picked gun shows right now (a preview, or what is on it)
        private int heldKey, repeatAt;

        private static int Ped => PlayerPedId();
        private static int Int(dynamic v) => Convert.ToInt32(v, CultureInfo.InvariantCulture);
        private static string Money(int v) => "$" + v.ToString("N0", CultureInfo.InvariantCulture);
        private static string Full => Catalog.Text("GS_FULL", "FULL");

        public ShopMenu()
        {
            EventHandlers["pd_guns:cs:open"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic, dynamic>(OnOpen);
            EventHandlers["pd_guns:cs:result"] += new Action<dynamic, dynamic, dynamic, dynamic, dynamic>(OnResult);
            EventHandlers["pd_guns:cs:close"] += new Action<dynamic>(reason => Close(false));
            EventHandlers["pd_guns:cs:notice"] += new Action<dynamic>(t => PdShared.MenuNotice.Show(pool, t as string));
            EventHandlers["pd_guns:cs:dev"] += new Action<dynamic, dynamic>(OnDev);
            EventHandlers["onResourceStop"] += new Action<string>(name =>
            {
                if (name != GetCurrentResourceName()) return;
                wall.Stop();
                camera.Stop();
            });
            Exports.Add("csState", new Func<string>(DescribeState));
        }

        // =================================================================================================
        // Opening and closing
        // =================================================================================================

        private async void OnOpen(dynamic shopArg, dynamic locateArg, dynamic versionArg, dynamic ownedArg, dynamic cashArg, dynamic bankArg)
        {
            if (open) Close(false);
            int token = ++openToken;
            try
            {
                string error = Catalog.Load();
                if (error != null) { Opened(false, error); return; }
                if (Catalog.Version != (string)versionArg) { Opened(false, "The shop stock is out of date. Try again after a restart."); return; }
                if (!Catalog.Shops.TryGetValue(Int(shopArg), out shop) || !shop.Locates.TryGetValue(Int(locateArg), out locate))
                { Opened(false, "This shop has no wall."); return; }
                owned = Owned.Parse((string)ownedArg);
                cash = Int(cashArg);
                bank = Int(bankArg);
                current = shop.Slots[locate.Start];
                turn = Vector3.Zero;
                devZoom = false;
                nadeFull = false;
                nadeButtonShown = false;

                RequestStreamedTextureDict(Banner, false);
                RequestScriptAudioBank("HUD_AMMO_SHOP", false);
                wall.Start(shop, locate.Index, owned);
                // The picked gun has to be there before the screen fades in; the rest follow.
                int deadline = GetGameTimer() + 6000;
                while (GetGameTimer() < deadline && !(HasStreamedTextureDictLoaded(Banner) && wall.IsCreated(current)))
                {
                    wall.Update(0f, null, Vector3.Zero);
                    await Delay(0);
                    if (token != openToken) { wall.Stop(); return; } // closed while opening
                }

                camera.Start(current.CamPos, current.CamRot, current.Fov);
                BuildMenus();
                shownParts = owned.Equipped(current.Weapon);
                RefreshWallItem();
                wallMenu.Visible = true;
                lastMenu = wallMenu;
                lastSelection = -1;
                pendingRequest = 0;
                heldKey = 0;
                open = true;
                Tick += OnTick;
                Opened(true, "");
                Focus();
                SelectSound(current.Weapon);
            }
            catch (Exception e)
            {
                Debug.WriteLine("[pd_guns] open failed: " + e);
                wall.Stop();
                camera.Stop();
                Opened(false, "The shop could not be opened.");
            }
        }

        private void Opened(bool ok, string reason) => TriggerEvent("pd_guns:lua:opened", ok, reason);

        private void Close(bool byPlayer)
        {
            PdShared.MenuNotice.Restore();
            PdShared.ShopCash.Stop();
            openToken++;
            if (!open)
            {
                wall.Stop();
                camera.Stop();
                return;
            }
            open = false;
            Tick -= OnTick;
            pool.CloseAllMenus();
            pendingRequest = 0;
            // The player backed out: the wall and camera stay until Lua has faded out (it closes the menu again then).
            // Stopped here, the gameplay camera showed for half a second while the screen faded.
            if (byPlayer) { TriggerEvent("pd_guns:lua:closed"); return; }
            wall.Stop();
            camera.Stop();
        }

        // =================================================================================================
        // Menu building
        // =================================================================================================

        private UIMenu NewMenu(string subtitle)
        {
            var menu = new UIMenu("", subtitle, new System.Drawing.PointF(0, 0), Banner, Banner, false);
            if (menu.Subtitle != null) menu.Subtitle.Caption = subtitle;
            menu.MouseControlsEnabled = false;
            menu.MouseEdgeEnabled = false;
            menu.ResetCursorOnOpen = false;
            // NativeUI's "back" also listens to the cellphone and cursor cancel controls, which are the right
            // mouse button: holding it to turn a gun left the shop. Backspace / Esc only (frontend cancel).
            menu.ResetKey(UIMenu.MenuControls.Back);
            menu.SetKey(UIMenu.MenuControls.Back, Control.FrontendCancel);
            pool.Add(menu);
            return menu;
        }

        private void BuildMenus()
        {
            pool = new MenuPool();
            string title = locate.Kind == "armour" ? "BODY ARMOR" : Catalog.Text("GS_TITLE_0", "WEAPONS");
            wallMenu = NewMenu(title);
            wallItem = new UIMenuItem(" ", "");
            wallMenu.AddItem(wallItem);
            // The arrow keys walk the wall, not this one-row list.
            wallMenu.ResetKey(UIMenu.MenuControls.Up);
            wallMenu.ResetKey(UIMenu.MenuControls.Down);
            wallMenu.ResetKey(UIMenu.MenuControls.Left);
            wallMenu.ResetKey(UIMenu.MenuControls.Right);
            wallMenu.OnItemSelect += (sender, item, index) => OnWallSelect();
            zoomButton = new InstructionalButton(Control.FrontendX, "Zoom");
            wallMenu.AddInstructionalButton(zoomButton);
            wallMenu.AddInstructionalButton(new InstructionalButton(Control.Aim, "Turn"));

            partsMenu = NewMenu(Catalog.Text("GS_TITLE_2", "UPGRADES"));
            partsMenu.ParentMenu = wallMenu;
            partsMenu.OnItemSelect += (sender, item, index) => OnPartSelect(index);
            tintsMenu = NewMenu(Catalog.Text("WCT_SUB_TINT", "Tints").ToUpperInvariant());
            tintsMenu.ParentMenu = partsMenu;
            tintsMenu.OnItemSelect += (sender, item, index) => OnTintSelect(index);
            pool.RefreshIndex();
        }

        private bool HasExtras(Weapon w) => (w.AmmoPrice > 0 && w.AmmoCount > 0) || ChoosableParts(w).Any() || w.Tints.Count > 1;

        // A standard part with no alternative isn't a choice (most guns' only magazine).
        private static IEnumerable<Part> ChoosableParts(Weapon w) =>
            w.Parts.Where(p => !p.Default || w.Parts.Any(o => !o.Default && o.ModType == p.ModType));

        // Their "Full Ammo" (GS_BUY_AF): X / Space on the ammo row switches it with the single pack. The
        // price is the pack's times the packs it takes to fill up (their GET_AMMO_MULTIPLIER_FOR_FULL_AMMO,
        // story mode: at least one, the last one may overfill).
        private bool fullAmmo;
        private const int AmmoToggle = 203;   // FRONTEND_X: X on a pad, Space on a keyboard
        private InstructionalButton ammoButton;
        private bool ammoButtonShown;

        private int Packs(Weapon w)
        {
            int need = w.MaxAmmo - AmmoNow(w), packs = 1;
            while (need > w.AmmoCount) { packs++; need -= w.AmmoCount; }
            return packs;
        }
        private bool CanFill(Weapon w) => w.Kind != "petrol" && w.AmmoPrice > 0 && w.AmmoCount > 0;
        private int AmmoPrice(Weapon w) => w.AmmoPrice * (fullAmmo && CanFill(w) ? Packs(w) : 1);

        private int AmmoNow(Weapon w) => w.AmmoType == 0 ? 0 : GetPedAmmoByType(Ped, unchecked((int)w.AmmoType));

        /// <summary>The one row shown while walking the wall: the picked item, and its price or state.</summary>
        private void RefreshWallItem()
        {
            var w = current.Weapon;
            wallItem.Text = Catalog.Text(w.Label, w.Name);
            string right = Money(w.Price);
            var badge = UIMenuItem.BadgeStyle.None;
            switch (w.Kind)
            {
                case "armour":
                    if (GetPedArmour(Ped) >= w.Armour) right = Full;
                    break;
                case "nade":
                    if (AmmoNow(w) >= w.MaxAmmo) right = Full;
                    else if (nadeFull)
                    {
                        int count = w.MaxAmmo - AmmoNow(w);
                        wallItem.Text = Catalog.Text(w.Label, w.Name) + " x" + count.ToString(CultureInfo.InvariantCulture);
                        right = Money(w.Price * count);
                    }
                    break;
                case "parachute":
                    if (HasPedGotWeapon(Ped, w.Hash, false)) { right = ""; badge = UIMenuItem.BadgeStyle.Tick; }
                    break;
                default:
                    if (owned.Has(w)) { right = ""; badge = UIMenuItem.BadgeStyle.Tick; }
                    break;
            }
            if (w.Price == 0 && right == Money(0)) right = Catalog.Text("GS_FREE", "FREE");
            wallItem.SetRightLabel(right);
            wallItem.SetRightBadge(badge);
        }

        private void FillParts()
        {
            var w = current.Weapon;
            int keep = partsMenu.CurrentSelection;
            partsMenu.Clear();
            partRows.Clear();
            if (partsMenu.Subtitle != null)
                partsMenu.Subtitle.Caption = Catalog.Text("GS_TITLE_1", "~a~ UPGRADES").Replace("~a~", Catalog.Text(w.Label, w.Name).ToUpperInvariant());
            if (w.AmmoPrice > 0 && w.AmmoCount > 0)
            {
                string text = w.Kind == "petrol" ? "Refill"
                    : fullAmmo ? Catalog.Text("GS_BUY_AF", "Full Ammo") : "Rounds x" + w.AmmoCount.ToString(CultureInfo.InvariantCulture);
                var item = new UIMenuItem(text, w.Kind == "petrol" ? "Fill the can up." : "Ammunition for this weapon.");
                item.SetRightLabel(AmmoNow(w) >= w.MaxAmmo ? Full : Money(AmmoPrice(w)));
                item.SetLeftBadge(UIMenuItem.BadgeStyle.Ammo);
                AddRow(partsMenu, partRows, new Row { Kind = RowKind.Ammo, Item = item });
            }
            var equipped = owned.Equipped(w);
            foreach (var part in ChoosableParts(w))
            {
                var item = new UIMenuItem(Catalog.Text(part.Label, part.Text), Catalog.Text(part.Desc));
                if (equipped.Contains(part)) item.SetRightBadge(UIMenuItem.BadgeStyle.Tick);
                else if (!owned.HasPart(w, part)) item.SetRightLabel(part.Price == 0 ? Catalog.Text("GS_FREE", "FREE") : Money(part.Price));
                AddRow(partsMenu, partRows, new Row { Kind = RowKind.Part, Part = part, Item = item });
            }
            if (w.Tints.Count > 1)
            {
                var item = new UIMenuItem(Catalog.Text("WCT_SUB_TINT", "Tints"), "Change the finish of this weapon.");
                var tint = w.Tints.FirstOrDefault(t => t.Index == owned.TintOf(w));
                if (tint != null) item.SetRightLabel(Catalog.Text(tint.Label, tint.Text));
                AddRow(partsMenu, partRows, new Row { Kind = RowKind.Tints, Item = item });
            }
            partsMenu.RefreshIndex();
            if (partRows.Count > 0) partsMenu.CurrentSelection = Math.Max(0, Math.Min(keep, partRows.Count - 1));
            partsMenu.UpdateDescription(); // NativeUI only refreshes the description on its own key handling
            lastSelection = -1;
        }

        private void FillTints()
        {
            var w = current.Weapon;
            int keep = tintsMenu.CurrentSelection;
            tintsMenu.Clear();
            tintRows.Clear();
            int on = owned.TintOf(w);
            foreach (var tint in w.Tints)
            {
                var item = new UIMenuItem(Catalog.Text(tint.Label, tint.Text), "");
                if (tint.Index == on) item.SetRightBadge(UIMenuItem.BadgeStyle.Tick);
                else if (!owned.HasTint(w, tint.Index)) item.SetRightLabel(Money(tint.Price));
                AddRow(tintsMenu, tintRows, new Row { Kind = RowKind.Tint, Tint = tint, Item = item });
            }
            tintsMenu.RefreshIndex();
            if (tintRows.Count > 0) tintsMenu.CurrentSelection = Math.Max(0, Math.Min(keep, tintRows.Count - 1));
            tintsMenu.UpdateDescription();
            lastSelection = -1;
        }

        private static void AddRow(UIMenu menu, List<Row> rows, Row row)
        {
            rows.Add(row);
            menu.AddItem(row.Item);
        }

        // =================================================================================================
        // Every frame
        // =================================================================================================

        private async Task OnTick()
        {
            if (!open) return;
            float dt = GetFrameTime();
            var menu = VisibleMenu();
            bool onWall = menu == wallMenu;
            bool zoom = devZoom;
            if (onWall && pendingRequest == 0)
            {
                WalkTheWall();
                zoom = zoom || Pressed(ZoomTrigger) || (Pressed(ZoomButton) && !OnNade(menu));   // on a throwable that key switches one / max
            }
            if (menu != null) ReadTurn(dt);
            ToggleAmmo(menu);
            ToggleNades(menu);

            pool.ProcessMenus();
            PdShared.MenuNotice.Tick();
            wall.Update(dt, current, turn);
            // On the wall the camera only leans toward the picked gun; zooming, or working on a gun
            // in its list, looks straight at it.
            bool close = zoom || !onWall;
            camera.Target(close ? current.ClosePos : current.CamPos, close ? current.CloseRot : current.CamRot,
                (close ? current.CloseFov : current.Fov) * (close ? ZoomFov : 1f));
            camera.Update(dt);
            DrawMoney();
            DrawPanel(onWall);
            Poll();
            await Task.FromResult(0);
        }

        private static bool Pressed(int control) => IsControlPressed(0, control) || IsDisabledControlPressed(0, control);
        private static bool JustPressed(int control) => IsControlJustPressed(0, control) || IsDisabledControlJustPressed(0, control);

        /// <summary>Arrow keys / d-pad: to the neighbouring gun, repeating while held.</summary>
        private void WalkTheWall()
        {
            int[] keys = { KeyUp, KeyDown, KeyLeft, KeyRight };
            int now = GetGameTimer();
            for (int direction = 0; direction < 4; direction++)
            {
                int key = keys[direction];
                if (JustPressed(key))
                {
                    heldKey = key;
                    repeatAt = now + RepeatFirstMs;
                    Step(direction);
                    return;
                }
                if (heldKey == key)
                {
                    if (!Pressed(key)) heldKey = 0;
                    else if (now >= repeatAt)
                    {
                        repeatAt = now + RepeatMs;
                        Step(direction);
                    }
                    return;
                }
            }
        }

        private bool Step(int direction)
        {
            Slot next;
            int id = current.Nav[direction];
            if (id < 0 || !shop.Slots.TryGetValue(id, out next) || next.Locate != locate.Index) return false;
            Pick(next);
            return true;
        }

        private void Pick(Slot slot)
        {
            wall.Show(current, owned.Equipped(current.Weapon), owned.TintOf(current.Weapon));
            current = slot;
            nadeFull = false;          // each hook starts on one, as each gun's ammo row starts on the single pack
            turn = Vector3.Zero;
            shownParts = owned.Equipped(slot.Weapon);
            RefreshWallItem();
            SelectSound(slot.Weapon);
            Focus();
        }

        /// <summary>Tells Lua which gun is picked (the clerk looks at it and may comment).</summary>
        private void Focus()
        {
            var p = current.Pos;
            TriggerEvent("pd_guns:lua:focus", current.Weapon.Key, current.Group, p.X, p.Y, p.Z);
        }

        /// <summary>Turning the picked gun: the right stick, or the mouse while its right button is held.</summary>
        private void ReadTurn(float dt)
        {
            if (IsInputDisabled(2)) // keyboard and mouse
            {
                if (!Pressed(TurnHold)) return;
                turn.X = Clamp(turn.X + GetDisabledControlNormal(0, LookY) * 30f, MaxPitch);
                turn.Z = Clamp(turn.Z + GetDisabledControlNormal(0, LookX) * 30f, MaxYaw);
                return;
            }
            float x = GetDisabledControlNormal(0, StickX), y = GetDisabledControlNormal(0, StickY);
            if (Math.Abs(x) < 0.25f) x = 0f;
            if (Math.Abs(y) < 0.25f) y = 0f;
            turn = new Vector3(y * MaxPitch, 0f, x * MaxYaw);
        }

        private static float Clamp(float value, float limit) => Math.Max(-limit, Math.Min(limit, value));

        private UIMenu VisibleMenu()
        {
            if (wallMenu.Visible) return wallMenu;
            if (partsMenu.Visible) return partsMenu;
            if (tintsMenu.Visible) return tintsMenu;
            return null;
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
                if (pendingRequest != 0 && !Stalled) { (lastMenu ?? wallMenu).Visible = true; return; } // wait for the purchase to finish
                Close(true);
                return;
            }
            var w = current.Weapon;
            if (menu != lastMenu)
            {
                if (menu == wallMenu)
                {
                    shownParts = owned.Equipped(w);
                    wall.Show(current, shownParts, owned.TintOf(w));
                    RefreshWallItem();
                }
                else if (menu == partsMenu && lastMenu == tintsMenu) FillParts(); // the tint row names the tint
                lastMenu = menu;
                lastSelection = -1;
            }
            if (menu == wallMenu || menu.CurrentSelection == lastSelection) return;
            lastSelection = menu.CurrentSelection;

            var parts = owned.Equipped(w);
            int tint = owned.TintOf(w);
            if (menu == partsMenu && lastSelection >= 0 && lastSelection < partRows.Count && partRows[lastSelection].Kind == RowKind.Part)
            {
                var part = partRows[lastSelection].Part;
                parts.RemoveAll(p => p.ModType == part.ModType);
                parts.Add(part);
            }
            else if (menu == tintsMenu && lastSelection >= 0 && lastSelection < tintRows.Count)
            {
                tint = tintRows[lastSelection].Tint.Index;
            }
            shownParts = parts;
            wall.Show(current, parts, tint);
        }

        // =================================================================================================
        // Buying and fitting
        // =================================================================================================

        private void Refuse(string why = null)
        {
            PlaySoundFrontend(-1, "ERROR", ShopSounds, false);
            if (why != null) TriggerEvent("pd_guns:lua:notify", why);
        }

        /// <summary>X / Space on the ammo row switches between one pack and Full Ammo (their bToggleAmmo).</summary>
        private void ToggleAmmo(UIMenu menu)
        {
            int i = partsMenu.CurrentSelection;
            bool onAmmo = menu == partsMenu && i >= 0 && i < partRows.Count && partRows[i].Kind == RowKind.Ammo && CanFill(current.Weapon);
            if (ammoButton == null) ammoButton = new InstructionalButton(Control.FrontendX, Catalog.Text("ITEM_AMMO", "Toggle Ammo"));
            if (onAmmo != ammoButtonShown)
            {
                if (onAmmo) partsMenu.AddInstructionalButton(ammoButton); else partsMenu.RemoveInstructionalButton(ammoButton);
                ammoButtonShown = onAmmo;
            }
            if (!onAmmo || pendingRequest != 0) return;
            if (!IsDisabledControlJustPressed(2, AmmoToggle) && !IsControlJustPressed(2, AmmoToggle)) return;
            fullAmmo = !fullAmmo;
            PlaySoundFrontend(-1, "WEAPON_SELECT_OTHER", "HUD_AMMO_SHOP_SOUNDSET", false);
            FillParts();
            partsMenu.CurrentSelection = i;
            partsMenu.UpdateDescription();
        }

        // Ours (Joe, 2026-11-17: "option to buy max sticky bombs"): on a throwable's hook X / Space switches between
        // one and as many as you can carry, each at the single price (server: buyers.nadefull).
        private bool nadeFull;
        private InstructionalButton nadeButton, zoomButton;
        private bool nadeButtonShown;

        private bool OnNade(UIMenu menu) => menu == wallMenu && current != null && current.Weapon != null && current.Weapon.Kind == "nade";

        private void ToggleNades(UIMenu menu)
        {
            bool onNade = OnNade(menu);
            if (nadeButton == null) nadeButton = new InstructionalButton(Control.FrontendX, "Buy One / Max");
            if (onNade != nadeButtonShown)
            {
                if (onNade) { wallMenu.RemoveInstructionalButton(zoomButton); wallMenu.AddInstructionalButton(nadeButton); }
                else { wallMenu.RemoveInstructionalButton(nadeButton); wallMenu.AddInstructionalButton(zoomButton); }
                nadeButtonShown = onNade;
            }
            if (!onNade || pendingRequest != 0) return;
            if (!IsDisabledControlJustPressed(2, AmmoToggle) && !IsControlJustPressed(2, AmmoToggle)) return;
            nadeFull = !nadeFull;
            PlaySoundFrontend(-1, "WEAPON_SELECT_OTHER", "HUD_AMMO_SHOP_SOUNDSET", false);
            RefreshWallItem();
        }

        private void Buy(string kind, Weapon w, string sub, int price, string name, string sound)
        {
            if (pendingRequest != 0) return;
            if (price > cash && price > bank) { Refuse("You can't afford that."); return; }
            pendingRequest = ++nextRequest;
            pendingSince = GetGameTimer();
            pendingSound = sound;
            TriggerEvent("pd_guns:lua:buy", pendingRequest, kind, w.Key, sub, price, name);
        }

        private void Fit(Weapon w, string item, bool on)
        {
            if (pendingRequest != 0) return;
            pendingRequest = ++nextRequest;
            pendingSince = GetGameTimer();
            pendingSound = on ? "WEAPON_ATTACHMENT_EQUIP" : "WEAPON_ATTACHMENT_UNEQUIP";
            TriggerEvent("pd_guns:lua:equip", pendingRequest, w.Key, item, on);
        }

        private void OnWallSelect()
        {
            if (pendingRequest != 0) { if (Stalled) Refuse("Your last purchase is still going through."); return; }
            var w = current.Weapon;
            string name = Catalog.Text(w.Label, w.Name);
            switch (w.Kind)
            {
                case "armour":
                    if (GetPedArmour(Ped) >= w.Armour) Refuse("You are already wearing armor as good as that.");
                    else Buy("armour", w, "", w.Price, name, "WEAPON_PURCHASE");
                    return;
                case "nade":
                    if (AmmoNow(w) >= w.MaxAmmo) Refuse("You cannot carry any more of those.");
                    else if (nadeFull) Buy("nadefull", w, "", w.Price * (w.MaxAmmo - AmmoNow(w)), name, "WEAPON_AMMO_PURCHASE");
                    else Buy("weapon", w, "", w.Price, name, "WEAPON_AMMO_PURCHASE");
                    return;
                case "parachute":
                    if (HasPedGotWeapon(Ped, w.Hash, false)) Refuse("You already have a parachute.");
                    else Buy("weapon", w, "", w.Price, name, "WEAPON_PURCHASE");
                    return;
            }
            if (!owned.Has(w)) { Buy("weapon", w, "", w.Price, name, "WEAPON_PURCHASE"); return; }
            if (!HasExtras(w)) { Refuse("You already own this."); return; }
            fullAmmo = false;   // theirs starts on the single pack each time
            FillParts();
            partsMenu.CurrentSelection = 0;
            partsMenu.UpdateDescription();
            wallMenu.Visible = false;
            partsMenu.Visible = true;
        }

        private void OnPartSelect(int index)
        {
            if (pendingRequest != 0 || index < 0 || index >= partRows.Count) return;
            var w = current.Weapon;
            var row = partRows[index];
            if (row.Kind == RowKind.Ammo)
            {
                if (AmmoNow(w) >= w.MaxAmmo) Refuse("You cannot carry any more ammo for this.");
                else if (fullAmmo && CanFill(w)) Buy("ammofull", w, "", AmmoPrice(w), "full ammo", "WEAPON_AMMO_PURCHASE");
                else Buy("ammo", w, "", w.AmmoPrice, w.Kind == "petrol" ? "a refill" : "ammo", "WEAPON_AMMO_PURCHASE");
                return;
            }
            if (row.Kind == RowKind.Tints)
            {
                FillTints();
                int on = owned.TintOf(w);
                tintsMenu.CurrentSelection = Math.Max(0, tintRows.FindIndex(r => r.Tint.Index == on));
                tintsMenu.UpdateDescription();
                partsMenu.Visible = false;
                tintsMenu.Visible = true;
                return;
            }
            var part = row.Part;
            var equipped = owned.Equipped(w);
            bool isOn = equipped.Contains(part);
            if (part.Default)
            {
                // Back to the standard part: switch off whatever sits in its place.
                var other = equipped.FirstOrDefault(p => !p.Default && p.ModType == part.ModType);
                if (other != null) Fit(w, other.Name, false);
                return;
            }
            if (!owned.HasPart(w, part)) Buy("comp", w, part.Name, part.Price, Catalog.Text(part.Label, part.Text), "WEAPON_ATTACHMENT_EQUIP");
            else Fit(w, part.Name, !isOn);
        }

        private void OnTintSelect(int index)
        {
            if (pendingRequest != 0 || index < 0 || index >= tintRows.Count) return;
            var w = current.Weapon;
            var tint = tintRows[index].Tint;
            if (tint.Index == owned.TintOf(w)) return;
            if (owned.HasTint(w, tint.Index)) Fit(w, "tint:" + tint.Index.ToString(CultureInfo.InvariantCulture), true);
            else Buy("tint", w, tint.Index.ToString(CultureInfo.InvariantCulture), tint.Price, Catalog.Text(tint.Label, tint.Text), "WEAPON_ATTACHMENT_EQUIP");
        }

        private void OnResult(dynamic reqArg, dynamic okArg, dynamic ownedArg, dynamic cashArg, dynamic bankArg)
        {
            if (!open || Int(reqArg) != pendingRequest) return;
            pendingRequest = 0;
            if (!(bool)okArg)
            {
                PlaySoundFrontend(-1, "ERROR", ShopSounds, false); // Lua has said why
                return;
            }
            owned = Owned.Parse((string)ownedArg);
            if (Int(cashArg) >= 0) cash = Int(cashArg);
            if (Int(bankArg) >= 0) bank = Int(bankArg);
            if (pendingSound != null) PlaySoundFrontend(-1, pendingSound, ShopSounds, false);
            wall.Refresh(owned);
            shownParts = owned.Equipped(current.Weapon);
            RefreshWallItem();
            var menu = VisibleMenu();
            if (menu == partsMenu) FillParts();
            else if (menu == tintsMenu) FillTints();
        }

        // =================================================================================================
        // Sounds
        // =================================================================================================

        // The sound of picking an item up off the wall, by what it is (their table, by weapon group).
        private static void SelectSound(Weapon w)
        {
            string sound = "WEAPON_SELECT_OTHER";
            if (w.Kind == "armour") sound = "WEAPON_SELECT_ARMOR";
            else if (w.Kind == "parachute") sound = "WEAPON_SELECT_PARACHUTE";
            else if (w.Kind == "petrol") sound = "WEAPON_SELECT_FUEL_CAN";
            else if (w.Key == "WEAPON_KNIFE") sound = "WEAPON_SELECT_KNIFE";
            else if (w.Key == "WEAPON_NIGHTSTICK") sound = "WEAPON_SELECT_BATON";
            else if (w.Key == "WEAPON_RPG") sound = "WEAPON_SELECT_RPG_LAUNCHER";
            else if (w.Key == "WEAPON_GRENADELAUNCHER") sound = "WEAPON_SELECT_GRENADE_LAUNCHER";
            else if (w.Kind == "gun")
            {
                uint group = unchecked((uint)GetWeapontypeGroup(w.Hash));
                if (group == Joaat("GROUP_PISTOL")) sound = "WEAPON_SELECT_HANDGUN";
                else if (group == Joaat("GROUP_SHOTGUN")) sound = "WEAPON_SELECT_SHOTGUN";
                else if (group == Joaat("GROUP_RIFLE") || group == Joaat("GROUP_MG") || group == Joaat("GROUP_SMG") || group == Joaat("GROUP_SNIPER"))
                    sound = "WEAPON_SELECT_RIFLE";
            }
            PlaySoundFrontend(-1, sound, ShopSounds, false);
        }

        private static uint Joaat(string text) => unchecked((uint)GetHashKey(text));

        // =================================================================================================
        // Drawing: money, description, stat bars
        // =================================================================================================

        // NativeUI lays its menu out on a screen 1080 units high (and as wide as the aspect ratio makes
        // it), pushed in from the corner by the safe zone. The panel below uses the same units.
        private const float MenuWidth = 431f, RowHeight = 38f, FirstRowTop = 144f;
        private float screenWidth, safeX, safeY;

        private void Measure()
        {
            float aspect = GetAspectRatio(false);
            screenWidth = 1080f * aspect;
            double g = 10.0 - (Math.Round(GetSafeZoneSize(), 2) * 100.0 - 90.0);
            safeY = (float)Math.Round(g * 5.4);
            safeX = (float)Math.Round(g * 5.4 * aspect);
        }

        private void Rect(float x, float y, float w, float h, int r, int g, int b, int a) =>
            DrawRect((safeX + x + w / 2f) / screenWidth, (safeY + y + h / 2f) / 1080f, w / screenWidth, h / 1080f, r, g, b, a);

        private void StartText(float left, float right, float scale, bool rightAligned = false)
        {
            SetTextFont(0);
            SetTextScale(0f, scale);
            SetTextColour(255, 255, 255, 255);
            if (rightAligned) SetTextRightJustify(true);
            SetTextWrap((safeX + left) / screenWidth, (safeX + right) / screenWidth);
        }

        private static void TextBody(string label, string text)
        {
            if (label != null) return; // the label itself is the text entry
            // Free text goes in pieces of at most 99 characters.
            for (int at = 0; at < text.Length; at += 99)
                AddTextComponentSubstringPlayerName(text.Substring(at, Math.Min(99, text.Length - at)));
        }

        /// <summary>Draws wrapped text and returns how many lines it took. `label`: a game text label to
        /// draw as it is (any length, in the player's language); else `text`.</summary>
        private int Paragraph(string label, string text, float left, float top, float right, float scale)
        {
            if (label != null && !DoesTextLabelExist(label)) label = null;
            if (label == null && string.IsNullOrEmpty(text)) return 0;
            string entry = label ?? "CELL_EMAIL_BCON";
            StartText(left, right, scale);
            BeginTextCommandLineCount(entry);
            TextBody(label, text);
            int lines = EndTextCommandGetLineCount((safeX + left) / screenWidth, (safeY + top) / 1080f);
            StartText(left, right, scale);
            BeginTextCommandDisplayText(entry);
            TextBody(label, text);
            EndTextCommandDisplayText((safeX + left) / screenWidth, (safeY + top) / 1080f);
            return lines;
        }

        private void Line(string text, float x, float top, float scale, bool rightAligned = false)
        {
            StartText(rightAligned ? 0f : x, rightAligned ? x : x + MenuWidth, scale, rightAligned);
            BeginTextCommandDisplayText("STRING");
            AddTextComponentSubstringPlayerName(text);
            EndTextCommandDisplayText((safeX + x) / screenWidth, (safeY + top) / 1080f);
        }

        // Cash and bank at the top right, where GTA shows your money (the bottom right has the key hints).
        private void DrawMoney()
        {
            PdShared.ShopCash.Frame(cash, bank);   // the game's own display, as their shops (was our own text)
        }

        private static int StatWith(int value, IEnumerable<Part> parts, Func<Part, int> stat) =>
            Math.Max(0, Math.Min(100, value + parts.Sum(stat)));

        /// <summary>
        /// On the wall: the item's description and its stat bars, under the row. In a gun's list (where
        /// NativeUI shows the highlighted part's description under the rows): the bars beside the menu,
        /// with what the highlighted part would change in colour.
        /// </summary>
        private void DrawPanel(bool onWall)
        {
            var w = current.Weapon;
            Measure();
            bool bars = (w.Kind == "gun" || w.Kind == "melee" || w.Kind == "nade") && w.Damage + w.Speed + w.Accuracy + w.Range > 0;
            float left = onWall ? 0f : MenuWidth + 12f;
            float top = onWall ? FirstRowTop + RowHeight + 4f : 107f;
            float y = top;
            const float pad = 10f, lineHeight = 27f;
            if (onWall)
            {
                // Measure first (the background is drawn before the text it sits behind).
                int lines = CountLines(w.Desc, left + pad, y + 6f, left + MenuWidth - pad);
                float height = (lines > 0 ? lines * lineHeight + 14f : 0f) + (bars ? 4 * 30f + 12f : 0f);
                if (height <= 0f) return;
                Rect(left, y, MenuWidth, 4f, 0, 0, 0, 255);
                Rect(left, y + 4f, MenuWidth, height, 0, 0, 0, 170);
                y += 4f;
                if (lines > 0)
                {
                    Paragraph(w.Desc, null, left + pad, y + 6f, left + MenuWidth - pad, 0.35f);
                    y += lines * lineHeight + 14f;
                }
            }
            else
            {
                if (!bars) return;
                Rect(left, y, MenuWidth, 4 * 30f + 16f, 0, 0, 0, 170);
            }
            if (!bars) return;
            var now = owned.Equipped(w);
            var shown = shownParts ?? now;
            y += 6f;
            Bar("Damage", StatWith(w.Damage, now, p => p.Damage), StatWith(w.Damage, shown, p => p.Damage), left, y);
            Bar("Fire Rate", StatWith(w.Speed, now, p => p.Speed), StatWith(w.Speed, shown, p => p.Speed), left, y + 30f);
            Bar("Accuracy", StatWith(w.Accuracy, now, p => p.Accuracy), StatWith(w.Accuracy, shown, p => p.Accuracy), left, y + 60f);
            Bar("Range", StatWith(w.Range, now, p => p.Range), StatWith(w.Range, shown, p => p.Range), left, y + 90f);
        }

        private int CountLines(string label, float left, float top, float right)
        {
            if (label == null || !DoesTextLabelExist(label)) return 0;
            StartText(left, right, 0.35f);
            BeginTextCommandLineCount(label);
            return EndTextCommandGetLineCount((safeX + left) / screenWidth, (safeY + top) / 1080f);
        }

        /// <summary>One stat: its name and a bar. `now` is with the parts on the gun, `shown` with the
        /// part being looked at: the difference is blue for more, red for less.</summary>
        private void Bar(string name, int now, int shown, float left, float top)
        {
            const float barLeft = 170f, barWidth = MenuWidth - 170f - 12f, barHeight = 8f;
            Line(name, left + 10f, top - 2f, 0.33f);
            float x = left + barLeft, y = top + 10f;
            Rect(x, y, barWidth, barHeight, 255, 255, 255, 50);
            int low = Math.Min(now, shown), high = Math.Max(now, shown);
            Rect(x, y, barWidth * low / 100f, barHeight, 255, 255, 255, 255);
            if (high > low)
            {
                if (shown > now) Rect(x + barWidth * low / 100f, y, barWidth * (high - low) / 100f, barHeight, 93, 182, 229, 255);
                else Rect(x + barWidth * low / 100f, y, barWidth * (high - low) / 100f, barHeight, 224, 50, 50, 255);
            }
        }

        // =================================================================================================
        // Dev driver (GTA ignores synthetic key presses)
        // =================================================================================================

        private void OnDev(dynamic cmdArg, dynamic arg)
        {
            if (!open) return;
            string cmd = (string)cmdArg;
            string text = arg == null ? "" : Convert.ToString(arg, CultureInfo.InvariantCulture);
            var menu = VisibleMenu();
            if (menu == null) return;
            int direction = Array.IndexOf(new[] { "up", "down", "left", "right" }, cmd);
            if (direction >= 0)
            {
                int times = 1;
                int.TryParse(text, out times);
                for (int i = 0; i < Math.Max(1, times); i++)
                {
                    if (menu == wallMenu) Step(direction);
                    else if (direction < 2) // GoDown() does nothing in lists longer than 10 rows
                        menu.CurrentSelection = (menu.CurrentSelection + (direction == 0 ? menu.Size - 1 : 1)) % Math.Max(1, menu.Size);
                }
                if (menu != wallMenu) menu.UpdateDescription();
                return;
            }
            switch (cmd)
            {
                case "select": menu.SelectItem(); break;
                case "back": menu.GoBack(); break;
                case "zoom": devZoom = text == "1" || text == "on"; break;
                case "fullammo": fullAmmo = text == "1" || text == "on"; if (partsMenu.Visible) { int keepRow = partsMenu.CurrentSelection; FillParts(); partsMenu.CurrentSelection = keepRow; partsMenu.UpdateDescription(); } break;
                case "row":
                    int row;
                    if (int.TryParse(text, out row) && menu != wallMenu && row >= 0 && row < menu.Size)
                    {
                        menu.CurrentSelection = row;
                        menu.UpdateDescription();
                    }
                    break;
                case "goto":
                    var slot = shop.Slots.Values.FirstOrDefault(s => s.Locate == locate.Index && s.Weapon.Key == text);
                    if (slot != null && menu == wallMenu) Pick(slot);
                    break;
                case "turn":
                    var parts = text.Split(',');
                    float pitch, yaw;
                    if (parts.Length == 2 && float.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out pitch)
                        && float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out yaw))
                        turn = new Vector3(Clamp(pitch, MaxPitch), 0f, Clamp(yaw, MaxYaw));
                    break;
            }
        }

        private string DescribeState()
        {
            if (!open) return "closed";
            var menu = VisibleMenu();
            var sb = new StringBuilder();
            sb.Append("menu=").Append(menu == wallMenu ? "wall" : menu == partsMenu ? "parts" : menu == tintsMenu ? "tints" : "none");
            sb.Append(" slot=").Append(current.Group).Append('.').Append(current.Index).Append(" key=").Append(current.Weapon.Key);
            sb.Append(" row=[").Append(wallItem.Text).Append(" | ").Append(wallItem.RightLabel).Append(" | ").Append(wallItem.RightBadge).Append(']');
            sb.Append(" cash=").Append(cash).Append(" bank=").Append(bank).Append(" pending=").Append(pendingRequest);
            sb.Append(" made=").Append(wall.CreatedCount).Append('/').Append(wall.Count);
            sb.Append(" nav=").Append(string.Join(",", current.Nav));
            var rows = menu == partsMenu ? partRows : menu == tintsMenu ? tintRows : null;
            if (rows != null)
            {
                sb.Append(" sel=").Append(menu.CurrentSelection);
                for (int i = 0; i < rows.Count; i++)
                    sb.Append("\n  ").Append(i).Append(": ").Append(rows[i].Item.Text).Append(" | ").Append(rows[i].Item.RightLabel)
                        .Append(" | ").Append(rows[i].Item.RightBadge);
            }
            return sb.ToString();
        }
    }
}
