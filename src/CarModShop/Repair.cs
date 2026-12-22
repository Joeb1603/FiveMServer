using System;
using System.Collections.Generic;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// The mechanics' repair (carmod_shop_core.sch CMM_MAINTAIN): while the car needs repairing (Lua works out
    /// their GET_CARMOD_REPAIR_COST and sends it, pd_carmod:cs:repair) the main page gets their "Repair" row
    /// (CMOD_MOD_MNT) at the top with its price, and the rows their code hides while it is offered (Paint Job,
    /// Benny's upgrades and interior) come off until it is paid. Enter charges it (pd_carmod:lua:repair, answered
    /// with pd_carmod:cs:repairResult); CMOD_AFF_REP when it can't be paid, CMOD_REPAIED afterwards.
    /// </summary>
    public partial class ShopMenu
    {
        private Row repairRow;
        private int repairCost;
        private readonly List<KeyValuePair<Row, UIMenuItem>> repairHidden = new List<KeyValuePair<Row, UIMenuItem>>();

        /// <summary>Rows their DO_STAGE_MOD leaves out while CMM_MAINTAIN is available.</summary>
        private static bool HiddenWhileRepair(Row row)
        {
            if (row.Upgrade != null) return true;
            Page p;
            if (row.Opens == null || !Catalog.Pages.TryGetValue(row.Opens, out p) || p.Menu == null) return false;
            return p.Menu == "CMM_PAINT_JOB" || p.Menu.StartsWith("CMM_SUPERMOD") || p.Menu == "CMM_INTERIOR_GROUP"
                || p.Menu == "CMM_GOLD_PREP" || p.Menu == "CMM_GOLD_PREP2";
        }

        private void OnRepair(dynamic costArg, dynamic supermodArg)
        {
            if (!open || shown.Count == 0) return;
            repairCost = Int(costArg);
            var root = shown[0];
            if (repairCost > 0 && repairRow == null)
            {
                repairRow = new Row { Page = root.Page.Id, Index = -10, Label = "CMOD_MOD_MNT", Price = repairCost };
                // their hidden rows come off first (from the bottom, so the indexes stay right)
                repairHidden.Clear();
                for (int i = root.Rows.Count - 1; i >= 0; i--)
                {
                    if (!HiddenWhileRepair(root.Rows[i])) continue;
                    repairHidden.Insert(0, new KeyValuePair<Row, UIMenuItem>(root.Rows[i], root.Menu.MenuItems[i]));
                    root.Rows.RemoveAt(i);
                    root.Menu.RemoveItemAt(i);
                }
                root.Rows.Insert(0, repairRow);
                InsertItem(root.Menu, 0, new UIMenuItem(Catalog.Text("CMOD_MOD_MNT"), Catalog.Text("CMOD_REPAIR")));
                root.Menu.RefreshIndex();
                root.Menu.CurrentSelection = 0;
            }
            else if (repairRow != null)
            {
                if (repairCost <= 0) { RemoveRepairRow(); return; }      // what was broken has been replaced since
                repairRow.Price = repairCost;
            }
            Refresh(root);
        }

        /// <summary>The repair is paid (or nothing needs it): their row goes, the hidden rows come back.</summary>
        private void RemoveRepairRow()
        {
            if (repairRow == null || shown.Count == 0) return;
            var root = shown[0];
            int at = root.Rows.IndexOf(repairRow);
            if (at >= 0) { root.Rows.RemoveAt(at); root.Menu.RemoveItemAt(at); }
            for (int k = 0; k < repairHidden.Count; k++)
            {
                // Before the row that followed it (Loss/Theft Prevention and Sell may have come in since, in their
                // alphabetical places: Services.cs), else at the end.
                string text = Catalog.Text(repairHidden[k].Key.Label);
                int i = root.Rows.FindIndex(r => r.Index > repairHidden[k].Key.Index
                    || (r.Index < 0 && r.Opens != null && string.Compare(Catalog.Text(r.Label), text, StringComparison.CurrentCultureIgnoreCase) > 0));
                if (i < 0) i = root.Rows.Count;
                root.Rows.Insert(i, repairHidden[k].Key);
                root.Menu.MenuItems.Insert(i, repairHidden[k].Value);
            }
            repairHidden.Clear();
            repairRow = null;
            root.Menu.RefreshIndex();
            root.Menu.CurrentSelection = 0;
            Refresh(root);
        }

        /// <summary>A new row at a place in the list. NativeUI's AddItem is what gives an item its parent and offset
        /// (an item put straight into MenuItems drew blank when highlighted), so add it, then move it.</summary>
        private static void InsertItem(UIMenu menu, int at, UIMenuItem item)
        {
            menu.AddItem(item);
            menu.MenuItems.Remove(item);
            menu.MenuItems.Insert(at, item);
        }

        private bool RefreshRepair(Row row, UIMenuItem item)
        {
            if (row != repairRow) return false;
            item.SetRightLabel(Money(repairCost));
            return true;
        }

        private void SelectRepair()
        {
            if (repairCost > cash + bank)
            {
                Notify(Catalog.Text("CMOD_AFF_REP"));
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            StartPending(null);
            PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            TriggerEvent("pd_carmod:lua:repair", pending, repairCost);
        }

        private void OnRepairResult(dynamic requestArg, dynamic okArg, dynamic reasonArg, dynamic cashArg, dynamic bankArg)
        {
            if (!Answered(requestArg)) return;
            if (cashArg != null) cash = Int(cashArg);
            if (bankArg != null) bank = Int(bankArg);
            if ((bool)okArg)
            {
                PlaySoundFrontend(-1, "PURCHASE", "HUD_LIQUOR_STORE_SOUNDSET", true);
                RemoveRepairRow();
                Notify(Catalog.Text("CMOD_REPAIED"));
            }
            else
            {
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                string reason = reasonArg as string;
                if (!string.IsNullOrEmpty(reason)) Notify(reason.StartsWith("CMOD_") ? Catalog.Text(reason) : reason);
            }
        }
    }
}
