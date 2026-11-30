-- Cash and bank as GTA Online shows them: the game's own figures in the top right corner, while the
-- multiplayer info key is held (INPUT_MULTIPLAYER_INFO, Z on a keyboard). The game draws them from the MP0
-- wallet and bank stats, which are kept equal to the character's money in qbx_core; a change to them makes the
-- game pop its cash up with the change ("-$1"), as Online does, which Joe is happy with (2026-11-28; the
-- pop-up he didn't want was ox_inventory's item box, off in ox.cfg).

local MULTIPLAYER_INFO = 20
local WALLET, BANK = joaat('MP0_WALLET_BALANCE'), joaat('BANK_BALANCE')

-- The first figures after loading in set the stats from nothing, and the game popped that up as earnings: joining
-- showed "+$814230" under the cash (2026-11-30). Online shows nothing on arrival: the cash, the bank and the change
-- pop-up stay hidden for a few seconds after the first figures (unless Z is held), while the game takes them in.
local QUIET_MS = 6000
local quietUntil, primed = 0, false

local function sync(money)
    money = money or (exports.qbx_core:GetPlayerData() or {}).money
    if not money then return end
    if not primed then
        primed = true
        quietUntil = GetGameTimer() + QUIET_MS
    end
    StatSetInt(WALLET, math.floor(money.cash or 0), true)
    StatSetInt(BANK, math.floor(money.bank or 0), true)
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    primed = false
    sync()
end)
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
        if not held and GetGameTimer() < quietUntil then
            HideHudComponentThisFrame(3)    -- HUD_CASH
            HideHudComponentThisFrame(4)    -- HUD_MP_CASH
            HideHudComponentThisFrame(5)    -- HUD_MP_MESSAGE: the "+$814230" line (not HUD_CASH_CHANGE, 13: measured
                                            -- with tools/fivem/snippets/cash_change_probe.lua)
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
