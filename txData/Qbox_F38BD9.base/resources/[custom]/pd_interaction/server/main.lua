-- The interaction menu's server side: Kill Yourself's healthcare cost and cooldown (their INIT_KILL_YOURSELF:
-- KILL_YOURSELF_COST_NORMAL $500 from cash, or what cash there is; tunable isuicidecooldown 5 minutes) and
-- IMPOUND_PV_ON_KILL_YOURSELF (pd_property: a wanted owner in their personal vehicle).

local COST = 500
local COOLDOWN = 300000
local nextKill = {}

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

lib.callback.register('pd_interaction:cash', function(src)
    return exports.qbx_core:GetMoney(src, 'cash') or 0
end)

lib.callback.register('pd_interaction:killYourself', function(src)
    local citizenid = citizenidOf(src)
    if not citizenid then return false end
    local now = GetGameTimer()
    if (nextKill[citizenid] or 0) > now then return false, nextKill[citizenid] - now end
    local ped = GetPlayerPed(src)
    if GetEntityHealth(ped) <= 0 then return false end
    if Player(src).state.pdProperty then return false end           -- IS_PLAYER_IN_PROPERTY
    if Player(src).state.pdMission then return false end            -- (not on a heist run: their missions have none)
    nextKill[citizenid] = now + COOLDOWN
    local cash = exports.qbx_core:GetMoney(src, 'cash') or 0
    local cost = math.min(COST, cash)                                -- NETWORK_CAN_SPEND_MONEY2: what there is
    if cost > 0 then exports.qbx_core:RemoveMoney(src, 'cash', cost, 'healthcare') end
    if GetResourceState('pd_property') == 'started' then exports.pd_property:impound(src) end
    return true, COOLDOWN, cost < COST                            -- bDoDamageEffect
end)
