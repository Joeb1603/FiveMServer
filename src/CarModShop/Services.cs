using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// Los Santos Customs' GTA Online pages (carmod_shop_core.sch DO_STAGE_LOSS_THEFT, DO_STAGE_SELL), added
    /// to the main page when pd_property sends what they show (pd_carmod:cs:services): "Loss/Theft Prevention"
    /// (Tracker, Full Coverage) and "Sell", in their alphabetical place among the main page's rows. Choices
    /// go to pd_property through the Lua side (pd_carmod:lua:service); the answer comes back as
    /// pd_carmod:cs:serviceResult with the pages' new state.
    /// </summary>
    public partial class ShopMenu
    {
        private const string SvcLtp = "svc:ltp", SvcSell = "svc:sell";
        private Row svcTracker, svcInsurance, svcSellRow;
        private bool trackerFitted, insuranceFitted, insuranceLocked, sellConfirming;
        private string sellBlocked;

        private static object Get(object d, string key)
        {
            var dict = d as IDictionary<string, object>;
            return dict != null && dict.ContainsKey(key) ? dict[key] : null;
        }

        private static int GetInt(object d, string key)
        {
            var v = Get(d, key);
            return v == null ? 0 : Convert.ToInt32(v, CultureInfo.InvariantCulture);
        }

        private static bool GetBool(object d, string key) => Get(d, key) is bool b && b;

        private void ReadServices(object state)
        {
            var tracker = Get(state, "tracker");
            var insurance = Get(state, "insurance");
            var sell = Get(state, "sell");
            svcTracker.Price = GetInt(tracker, "price");
            trackerFitted = GetBool(tracker, "fitted");
            svcInsurance.Price = GetInt(insurance, "price");
            insuranceFitted = GetBool(insurance, "fitted");
            insuranceLocked = GetBool(insurance, "locked");
            svcSellRow.Price = GetInt(sell, "price");
            sellBlocked = Get(sell, "blocked") as string;
        }

        private void OnServices(dynamic stateArg)
        {
            if (!open || shown.Count == 0) return;
            var root = shown[0];
            var ltp = new Page { Id = SvcLtp, Menu = "CMM_INSURANCE", Title = "CMOD_LTP", Cam = root.Page.Cam, Angle = root.Page.Angle,
                Z = root.Page.Z, Radius = root.Page.Radius, MinZ = root.Page.MinZ, MaxZ = root.Page.MaxZ,
                LookX = root.Page.LookX, LookY = root.Page.LookY, LookZ = root.Page.LookZ };
            var sell = new Page { Id = SvcSell, Menu = "CMM_SELL", Title = "CMOD_SEL_T", Cam = root.Page.Cam, Angle = root.Page.Angle,
                Z = root.Page.Z, Radius = root.Page.Radius, MinZ = root.Page.MinZ, MaxZ = root.Page.MaxZ,
                LookX = root.Page.LookX, LookY = root.Page.LookY, LookZ = root.Page.LookZ };
            svcTracker = new Row { Page = SvcLtp, Index = 0, Label = "CMOD_TRA_0" };
            svcInsurance = new Row { Page = SvcLtp, Index = 1, Label = "CMOD_INS_0" };
            sellConfirming = false;
            svcSellRow = new Row { Page = SvcSell, Index = 0, Label = "CMOD_SEL_0" };
            ltp.Rows.Add(svcTracker);
            ltp.Rows.Add(svcInsurance);
            sell.Rows.Add(svcSellRow);
            Catalog.Pages[SvcLtp] = ltp;
            Catalog.Pages[SvcSell] = sell;
            ReadServices(stateArg);
            // Their main page lists its rows by name: the two rows go in their place.
            Insert(root, new Row { Page = root.Page.Id, Index = -1, Label = "CMOD_MOD_LTP", Opens = SvcLtp }, "CMOD_MOD_90_D");
            Insert(root, new Row { Page = root.Page.Id, Index = -2, Label = "CMOD_MOD_SEL", Opens = SvcSell }, "CMOD_MOD_35_D");
        }

        private void Insert(Shown entry, Row row, string description)
        {
            string text = Catalog.Text(row.Label);
            int at = entry.Rows.FindIndex(r => r.Opens != null && string.Compare(Catalog.Text(r.Label), text, StringComparison.CurrentCultureIgnoreCase) > 0);
            if (at < 0) at = entry.Rows.Count;
            entry.Rows.Insert(at, row);
            int keep = entry.Menu.CurrentSelection;
            InsertItem(entry.Menu, at, new UIMenuItem(text, Catalog.Text(description)));
            entry.Menu.RefreshIndex();
            entry.Menu.CurrentSelection = keep >= at ? keep + 1 : keep;
        }

        private static bool IsService(Row row) => row.Page == SvcLtp || row.Page == SvcSell;

        /// <summary>The right-hand side of the service rows: their fitted icon, a lock, the price.</summary>
        private bool RefreshService(Row row, UIMenuItem item)
        {
            if (!IsService(row)) return false;
            if (row == svcTracker && trackerFitted || row == svcInsurance && insuranceFitted)
                item.SetRightBadge(UIMenuItem.BadgeStyle.Car);
            else if (row == svcInsurance && insuranceLocked)
            {
                item.SetRightLabel(Money(row.Price));
                item.SetRightBadge(UIMenuItem.BadgeStyle.Lock);
            }
            else if (row == svcSellRow && sellConfirming) item.SetRightLabel(Money(row.Price));
            else item.SetRightLabel(Money(row.Price));
            if (row == svcTracker) item.Description = Catalog.Text(IsThisModelABike((uint)GetEntityModel(veh)) ? "CMOD_MOD_33_D1" : "CMOD_MOD_33_D");
            else if (row == svcInsurance) item.Description = Catalog.Text("CMOD_MOD_32_D");
            return true;
        }

        /// <summary>The "are you sure?" of the Sell page is dropped when the player leaves it, as theirs is (their
        /// back goes to the main page, whose Sell row starts again without it).</summary>
        private void DropSellQuestion()
        {
            if (!sellConfirming) return;
            sellConfirming = false;
            foreach (var s in shown)
            {
                int at = s.Rows.IndexOf(svcSellRow);
                if (at >= 0 && at < s.Menu.MenuItems.Count) { s.Menu.MenuItems[at].Description = ""; s.Menu.UpdateDescription(); }
            }
        }

        /// <summary>Enter on a service row (their DO_STAGE_LOSS_THEFT / DO_STAGE_SELL on select).</summary>
        private void SelectService(Shown entry, int index, Row row)
        {
            var item = entry.Menu.MenuItems[index];
            if (row == svcTracker)
            {
                if (trackerFitted) { Notify(Catalog.Text("CMOD_HAVE_F")); return; }
                if (row.Price > cash + bank) { Notify(Catalog.Text("CMOD_AFF")); return; }
                Request("tracker");
            }
            else if (row == svcInsurance)
            {
                if (insuranceLocked) { Notify(Catalog.Text("CMOD_NOTRACK")); return; }
                if (insuranceFitted) { Notify(Catalog.Text("CMOD_HAVE_I")); return; }
                if (row.Price > cash + bank) { Notify(Catalog.Text("CMOD_AFF")); return; }
                Request("insure");
            }
            else if (row == svcSellRow)
            {
                if (!string.IsNullOrEmpty(sellBlocked)) { Notify(Catalog.Text(sellBlocked)); return; }
                if (!sellConfirming)
                {
                    // Their iControl 1: the description asks to confirm (Yes / No).
                    sellConfirming = true;
                    item.Description = Catalog.Text("CMOD_SEL_CONF");
                    entry.Menu.UpdateDescription();
                    PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                    return;
                }
                sellConfirming = false;
                Request("sell");
            }
        }

        private void Request(string what)
        {
            StartPending(null);
            PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            TriggerEvent("pd_carmod:lua:service", pending, what);
        }

        private void OnServiceResult(dynamic requestArg, dynamic okArg, dynamic labelArg, dynamic stateArg, dynamic cashArg, dynamic bankArg)
        {
            if (!Answered(requestArg)) return;
            if (cashArg != null) cash = Int(cashArg);
            if (bankArg != null) bank = Int(bankArg);
            string label = labelArg as string;
            if (!string.IsNullOrEmpty(label)) Notify(Catalog.Text(label));
            PlaySoundFrontend(-1, (bool)okArg ? "PURCHASE" : "ERROR",
                (bool)okArg ? "HUD_LIQUOR_STORE_SOUNDSET" : "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            if (stateArg != null && svcTracker != null) ReadServices(stateArg);
            foreach (var s in shown) Refresh(s);
        }
    }
}
