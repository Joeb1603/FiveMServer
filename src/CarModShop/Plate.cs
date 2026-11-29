using System;
using CitizenFX.Core;
using NativeUI;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// Ours, not theirs (Joe's ask, 2026-11-28): the Plate page's last row takes the registration plate off
    /// ($500; the plate is left blank, as GTA has no way to hide the plate itself) or, on a car without one,
    /// refits the car's own registration (free). Highlighting "Remove Plate" shows the blank plate on the car,
    /// as every row previews. The server does the work (pd_carmod:plate) and saves it with the car.
    /// </summary>
    public partial class ShopMenu
    {
        private const string PlatePage = "pd:plate";
        private const int PlateRemovePrice = 500;
        private const string Blank = "        ";
        private Row plateRow;
        private string platePreviewText;                 // the plate while "Remove Plate" is previewed, to put back

        private bool PlateOff() => string.IsNullOrWhiteSpace(GetVehicleNumberPlateText(veh)) && platePreviewText == null;

        /// <summary>Their plate style page gets our row at the end.</summary>
        private void AddPlateRow(Shown entry)
        {
            if (entry.Page.Menu != "CMM_PLATES") return;
            AddTextEntry("PD_PLATE_OFF", "Remove Plate");
            AddTextEntry("PD_PLATE_ON", "Refit Plate");
            plateRow = new Row { Page = PlatePage, Index = 0, Label = "PD_PLATE_OFF" };
            entry.Rows.Add(plateRow);
        }

        private bool RefreshPlate(Row row, UIMenuItem item)
        {
            if (row != plateRow || plateRow == null) return false;
            bool off = PlateOff();
            row.Label = off ? "PD_PLATE_ON" : "PD_PLATE_OFF";
            row.Price = off ? 0 : PlateRemovePrice;
            item.Text = Catalog.Text(row.Label);
            item.SetRightLabel(off ? Catalog.Text("ITEM_FREE") : Money(row.Price));
            item.Description = off ? "Put the car's registration plate back on." : "Take the registration plate off. Nobody can read a blank plate.";
            return true;
        }

        /// <summary>Highlighting "Remove Plate" blanks the plate on the car; moving off puts it back.</summary>
        private void PreviewPlate(Row row)
        {
            if (row == plateRow && plateRow != null && !PlateOff())
            {
                if (platePreviewText == null) platePreviewText = GetVehicleNumberPlateText(veh);
                SetVehicleNumberPlateText(veh, Blank);
            }
            else UnpreviewPlate();
        }

        private void UnpreviewPlate()
        {
            if (platePreviewText == null) return;
            if (veh != 0 && DoesEntityExist(veh)) SetVehicleNumberPlateText(veh, platePreviewText);
            platePreviewText = null;
        }

        private void SelectPlate()
        {
            bool off = PlateOff();
            if (!off && PlateRemovePrice > cash + bank)
            {
                Notify("You can't afford that.");
                PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
                return;
            }
            pending = nextRequest++;
            pendingRow = null;
            TriggerEvent("pd_carmod:lua:plate", pending, off ? "refit" : "remove");
        }

        private void OnPlateResult(dynamic requestArg, dynamic okArg, dynamic messageArg, dynamic cashArg, dynamic bankArg)
        {
            if (!open || Int(requestArg) != pending) return;
            pending = 0;
            bool ok = (bool)okArg;
            if (cashArg != null) cash = Int(cashArg);
            if (bankArg != null) bank = Int(bankArg);
            if (ok)
            {
                // The server set the plate; ours shows it now (a blank stays blank, a refit is the registration).
                platePreviewText = null;
                PlaySoundFrontend(-1, "PURCHASE", "HUD_LIQUOR_STORE_SOUNDSET", true);
            }
            else PlaySoundFrontend(-1, "ERROR", "HUD_FRONTEND_DEFAULT_SOUNDSET", true);
            string message = messageArg as string;
            if (!string.IsNullOrEmpty(message)) Notify(message);
            foreach (var s in shown) Refresh(s);
        }
    }
}
