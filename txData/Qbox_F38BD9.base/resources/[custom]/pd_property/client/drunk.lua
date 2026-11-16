-- Their drunk system (singleplayer/include/public/drunk_public.sch, scripts/Drunk/drunk.sc), for the local
-- player: the alcohol and weed hit counts the apartment activities read (Get_Peds_Drunk_Alcohol_Hit_Count /
-- _Weed_), and the hits they give (Player_Takes_Alcohol_Hit / Player_Takes_Weed_Hit):
--   * a hit adds to its count (alcohol at most 15, weed at most 10);
--   * each hit keeps the player drunk 20 s longer (three times that in a network game: 60 s); while drunk
--     the counts stay, once sober they are back to 0 (their drunk ped's entry is cleared).
-- The effects (the drunk walk, camera, time cycle) are applied by Drunk.effects (client/drunk.lua's thread).

Drunk = {}

local MAX_ALCOHOL = 15
local MAX_WEED = 10
local HIT_TIMEOUT = 20000          -- iCONST_ALCOHOL_HIT_TIMEOUT_msec / iCONST_WEED_HIT_TIMEOUT_msec
local NETWORK_FACTOR = 3           -- their NETWORK_IS_GAME_IN_PROGRESS(): *3

local state = { alcohol = 0, weed = 0, untilTime = 0, effect = nil }

function Drunk.alcohol() return state.alcohol end
function Drunk.weed() return state.weed end
function Drunk.isDrunk() return state.untilTime > GetGameTimer() end

local function hit(kind, cap, effect)
    local now = GetGameTimer()
    local timeout = HIT_TIMEOUT * NETWORK_FACTOR
    if state.untilTime <= now then
        state.untilTime = now + timeout             -- Make_Ped_Drunk
    else
        state.untilTime = state.untilTime + timeout  -- Extend_Overall_Drunk_Time
    end
    state[kind] = math.min(cap, state[kind] + 1)
    if effect then state.effect = effect end
    TriggerEvent('pd_property:client:drunkHit', kind, state.alcohol, state.weed)
end

--- Player_Takes_Alcohol_Hit.
function Drunk.alcoholHit() hit('alcohol', MAX_ALCOHOL, state.alcohol + 1 >= 2 and 'DRUNK' or nil) end
--- Player_Takes_Weed_Hit (SMOKING_EFFECT_STONED).
function Drunk.weedHit() hit('weed', MAX_WEED, 'STONED') end

function Drunk.sober()
    state.alcohol, state.weed, state.untilTime, state.effect = 0, 0, 0, nil
    TriggerEvent('pd_property:client:drunkHit', 'sober', 0, 0)
end

-- Sober again: the counts go.
CreateThread(function()
    while true do
        Wait(1000)
        if (state.alcohol > 0 or state.weed > 0) and state.untilTime <= GetGameTimer() then Drunk.sober() end
    end
end)

AddEventHandler('pd_core:client:respawned', function() Drunk.sober() end)

function Drunk.state()
    return { alcohol = state.alcohol, weed = state.weed, left = math.max(0, state.untilTime - GetGameTimer()),
             effect = state.effect }
end
