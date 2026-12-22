-- Cash, bank and the expanded minimap as GTA Online's multiplayer info key gives them (INPUT_MULTIPLAYER_INFO, Z
-- on a keyboard, d-pad down on a pad), from freemode's MAINTAIN_DPADDOWN_CHECK, RUN_RADAR_MAP and
-- RUN_CASH_DISPLAYS (net_hud_displays.sch). Each press steps through their three states:
--   * first press: the cash and bank figures in the top right corner;
--   * second press: those and the big minimap (SET_BIGMAP_ACTIVE(TRUE, FALSE)), other players' names on their
--     blips for its first 4 s;
--   * third press: all off again.
-- 10 s after the last press it goes off by itself (DPAD_DOWN_DISPLAY_TIME), and it goes off at once while the
-- pause menu, the phone or a sniper scope is up (IS_DPADDOWN_ACTIVE). The feed is hidden while it shows. Joe,
-- 2026-11-28: "shouldn't z make the minimap bigger" (it only showed the cash while held until 2026-12-06).
-- The game draws the figures from the MP0 wallet and bank stats, which are kept equal to the character's money
-- in qbx_core; a change to them makes the game pop its cash up with the change ("-$1"), as Online does, which
-- Joe is happy with (2026-11-28; the pop-up he didn't want was ox_inventory's item box, off in ox.cfg).
-- Left out: their leaderboard and rank bar on the first press (no leaderboard here), and hiding the phone's
-- signifiers on the second (our phone has none).

local MULTIPLAYER_INFO = 20
local FRONTEND_CONTROL = 2
local DPAD_DOWN_DISPLAY_TIME = 10000
local NAMES_TIME = 4000
local NONE, SECOND = 0, 2            -- (FIRST, 1, between them)
local WALLET, BANK = joaat('MP0_WALLET_BALANCE'), joaat('BANK_BALANCE')

-- The first figures after loading in set the stats from nothing, and the game popped that up as earnings: joining
-- showed "+$814230" under the cash (2026-11-30). Online shows nothing on arrival: the cash, the bank and the change
-- pop-up stay hidden for a few seconds after the first figures (unless the figures are called up with Z), while the game takes them in.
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

local state, pressedAt = NONE, 0
local bigmap, names = false, false

local function phoneUp()
    local ok, up = pcall(function() return exports.pd_phone:onScreen() end)
    return ok and up
end

--- IS_DPADDOWN_ACTIVE, the parts that exist here.
local function allowed()
    return LocalPlayer.state.isLoggedIn and not IsPauseMenuActive() and not phoneUp()
        and not IsPlayerSwitchInProgress() and not NetworkIsInMpCutscene()
        and not (IsAimCamActive() and IsFirstPersonAimCamActive())   -- IS_AIMING_THROUGH_SNIPER_SCOPE
end

local function setBigmap(on)
    if bigmap ~= on then SetBigmapActive(on, false) bigmap = on end
end

local function setNames(on)
    if names ~= on then DisplayPlayerNameTagsOnBlips(on) names = on end
end

CreateThread(function()
    sync()
    local shown = false
    while true do
        local now = GetGameTimer()
        if not allowed() then
            state = NONE
        else
            if state ~= NONE and now - pressedAt > DPAD_DOWN_DISPLAY_TIME then state = NONE end
            if IsControlJustPressed(FRONTEND_CONTROL, MULTIPLAYER_INFO) then
                state = (state + 1) % 3
                -- Ours: on foot with the minimap hidden (minimap.lua's GPS rule) there is no big map to show:
                -- the cash and bank go on and off (Joe, 2026-12-09: "cash only").
                if state == SECOND and PD.minimapHidden and PD.minimapHidden() then state = NONE end
                pressedAt = now
            end
        end
        local up = state ~= NONE
        if up then
            if not shown then
                sync()
                shown = true
            end
            -- every frame: a shop closing takes the display away (src/Shared/ShopCash.cs)
            SetMultiplayerWalletCash()
            SetMultiplayerBankCash()
            ShowHudComponentThisFrame(3)   -- HUD_CASH
            ShowHudComponentThisFrame(4)   -- HUD_MP_CASH
            ThefeedHideThisFrame()         -- HIDE_HUD_COMPONENT_THIS_FRAME(NEW_HUD_FEED)
        elseif shown then
            RemoveMultiplayerWalletCash()
            RemoveMultiplayerBankCash()
            shown = false
        end
        setBigmap(state == SECOND)
        setNames(state == SECOND and now - pressedAt < NAMES_TIME)
        if not up and now < quietUntil then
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
    if bigmap then SetBigmapActive(false, false) end
    if names then DisplayPlayerNameTagsOnBlips(false) end
end)

-- Dev hook (devexec): what the game will show.
exports('devMoney', function()
    local _, cash = StatGetInt(WALLET, -1)
    local _, bank = StatGetInt(BANK, -1)
    return { cash = cash, bank = bank, shown = IsHudComponentActive(3) == 1 or IsHudComponentActive(4) == 1,
        state = state, bigmap = bigmap, names = names }
end)
