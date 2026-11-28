using static CitizenFX.Core.Native.API;

namespace PdShared
{
    /// <summary>
    /// The money in the corner while a shop is open, as Rockstar's shops show it (clothes_shop_core.sch /
    /// carmod_shop_core.sch "DISPLAY HUD COMPONENTS"): the game's own cash and bank display, SET_MULTIPLAYER_WALLET_CASH
    /// and SET_MULTIPLAYER_BANK_CASH with HUD_CASH, HUD_MP_CASH, HUD_MP_MESSAGE and HUD_CASH_CHANGE shown every frame.
    /// The game reads the MP0 wallet and bank stats, which are set to the shop's figures here (pd_core's money.lua
    /// does the same for Z). Until 2026-11-28 each shop drew its own white "$X / BANK $Y" text (Joe: "that's
    /// aftermarket"). Compiled into each shop's DLL.
    /// </summary>
    public static class ShopCash
    {
        private static bool shown;
        private static int lastCash = -1, lastBank = -1;

        /// <summary>Every frame while the shop's menu is up.</summary>
        public static void Frame(int cash, int bank)
        {
            if (!shown || cash != lastCash || bank != lastBank)
            {
                StatSetInt((uint)GetHashKey("MP0_WALLET_BALANCE"), cash, true);
                StatSetInt((uint)GetHashKey("BANK_BALANCE"), bank, true);
                lastCash = cash;
                lastBank = bank;
            }
            shown = true;
            SetMultiplayerWalletCash();
            SetMultiplayerBankCash();
            ShowHudComponentThisFrame(3);   // HUD_CASH
            ShowHudComponentThisFrame(4);   // HUD_MP_CASH
            ShowHudComponentThisFrame(5);   // HUD_MP_MESSAGE
            ShowHudComponentThisFrame(13);  // HUD_CASH_CHANGE
        }

        /// <summary>The shop closed: the display goes (pd_core's Z puts it back while held).</summary>
        public static void Stop()
        {
            if (!shown) return;
            shown = false;
            RemoveMultiplayerWalletCash();
            RemoveMultiplayerBankCash();
        }
    }
}
