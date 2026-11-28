-- Cash and bank as GTA Online shows them: the game's own figures in the top right corner, while the
-- multiplayer info key is held (INPUT_MULTIPLAYER_INFO, Z on a keyboard). The game draws them from the MP0
-- wallet and bank stats, which are kept equal to the character's money in qbx_core; a change to them makes the
-- game pop its cash up with the change ("-$1"), as Online does, which Joe is happy with (2026-11-28; the
-- pop-up he didn't want was ox_inventory's item box, off in ox.cfg).

local MULTIPLAYER_INFO = 20
local WALLET, BANK = joaat('MP0_WALLET_BALANCE'), joaat('BANK_BALANCE')

local function sync(money)
    money = money or (exports.qbx_core:GetPlayerData() or {}).money
    if not money then return end
    StatSetInt(WALLET, math.floor(money.cash or 0), true)
    StatSetInt(BANK, math.floor(money.bank or 0), true)
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function() sync() end)
RegisterNetEvent('QBCore:Player:SetPlayerData', function(data) sync(data and data.money) end)
RegisterNetEvent('QBCore:Client:OnMoneyChange', function() sync() end)

CreateThread(function()
    sync()
    local shown = false
    while true do
        local held = IsControlPressed(0, MULTIPLAYER_INFO) and LocalPlayer.state.isLoggedIn and not IsPauseMenuActive()
        if held then
            if not shown then
                sync()
                SetMultiplayerWalletCash()
                SetMultiplayerBankCash()
                shown = true
            end
            ShowHudComponentThisFrame(3)   -- HUD_CASH
            ShowHudComponentThisFrame(4)   -- HUD_MP_CASH
        elseif shown then
            RemoveMultiplayerWalletCash()
            RemoveMultiplayerBankCash()
            shown = false
        end
        Wait(0)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    RemoveMultiplayerWalletCash()
    RemoveMultiplayerBankCash()
end)

-- Dev hook (devexec): what the game will show.
exports('devMoney', function()
    local _, cash = StatGetInt(WALLET, -1)
    local _, bank = StatGetInt(BANK, -1)
    return { cash = cash, bank = bank, shown = IsHudComponentActive(3) == 1 or IsHudComponentActive(4) == 1 }
end)
