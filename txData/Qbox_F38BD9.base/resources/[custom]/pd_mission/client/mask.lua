-- The mask, put on quickly with one key as theirs (MAINTAIN_QUICK_EQUIP_MASK, net_mission_controler_public.sch): on the
-- rules that offer it, on the rule that asks for it (GET_MASKS), and from the dialogue line that brings it up; some lines
-- offer to take it off instead, and one rule offers the rebreather. The hand moves to the face by the kind of car and
-- seat, or on foot, and the mask is there when it gets there.
-- The mask is one heist mask for everybody. What was worn before is put back when the run ends.

local L = Mission.LOGIC
local MASK_SLOT, HAT = 1, 0
local MASK = { 37, 0 }                       -- the Scruffy Balaclava (the same numbers for both sexes)
local REBREATHER = { 36, 0 }                 -- DLC_MP_HEIST_M_BERD_1_0 and its _F_ (asked of the game: the same too)
local QUICK_MASK, QUICK_REBREATHER = 28, 24  -- ciBS_RULE2_QUICK_EQUIP_MASK, ciBS_RULE3_QUICK_EQUIP_REBREATHER
local KEY = 47                               -- INPUT_DETONATE, the key the game's own help names
local TAKEN = { 234, 47, 85, 81, 82, 58 }    -- what else that key and its pad button do (the radio, a thrown grenade)
local HELP_MS, FIRST_MS = 10000, 15000
local SEEN_KEY = 'pd_mission:maskSeen'
local CLIP_TIMEOUT = 2500
local STANDARD, LOW, TRUCK, VAN = 'standard_car', 'low_car', 'truck', 'van'
local SEATS = { [-1] = 'ds', [0] = 'ps', [1] = 'rds', [2] = 'rps' }
local CLIPSETS = {}
for kind, name in pairs({ [STANDARD] = 'std', [LOW] = 'low', [TRUCK] = 'truck', [VAN] = 'van' }) do
    CLIPSETS[joaat(('clipset@veh@%s@ds@base'):format(name))] = kind
    CLIPSETS[joaat(('clipset@veh@%s@ps@base'):format(name))] = kind
end
CLIPSETS[joaat('clipset@veh@std@rds@base')], CLIPSETS[joaat('clipset@veh@std@rps@base')] = STANDARD, STANDARD
CLIPSETS[joaat('clipset@veh@van@rds_rear@base')], CLIPSETS[joaat('clipset@veh@van@rps_rear@base')] = VAN, VAN

local before                                 -- what was worn before ours: { drawable, texture, hat, hat texture }
local reported                               -- what the server was last told
local asked                                  -- 'mask' or 'remove': a dialogue line brought it up on this try
local told                                   -- the offer whose help has been shown, and when
local busy = false                           -- the hand is on its way
local keyHeld = false

--- A dialogue line's word on the mask (client/dialogue.lua).
function M.askMask(what) asked = { run = M.state and ('%s:%s'):format(M.state.sid, M.state.attempt), what = what } end

local function wearing(ped) return GetPedDrawableVariation(ped, MASK_SLOT) > 0 end

local function has(ped, item) return GetPedDrawableVariation(ped, MASK_SLOT) == item[1] end

--- What is offered now: 'mask', 'rebreather' or 'remove', and whether the rule waits for it.
local function offer(s, ped)
    local team = M.mission.teams[s.team + 1]
    local r = s.rule
    if not r or r < 0 or r >= team.rules then return nil end
    for _, ob in ipairs(s.objectives or {}) do
        if ob.logic == L.GET_MASKS and ob.kind == 'playerRules' and not ob.done then
            return not wearing(ped) and 'mask' or nil, true
        end
    end
    if (team.ruleBits3[r + 1] or 0) >> QUICK_REBREATHER & 1 == 1 then return not has(ped, REBREATHER) and 'rebreather' or nil end
    local line = asked and asked.run == ('%s:%s'):format(s.sid, s.attempt) and asked.what
    if line == 'remove' then return before and wearing(ped) and 'remove' or nil end
    if line == 'mask' or (team.ruleBits2[r + 1] or 0) >> QUICK_MASK & 1 == 1 then return not wearing(ped) and 'mask' or nil end
end

--- Can the key be pressed now, or does something else have the player?
local function free(ped)
    if IsPauseMenuActive() or IsEntityDead(ped) or IsCutsceneActive() or M.inShots or M.hideText or not IsScreenFadedIn()
        or IsHudComponentActive(19) or IsPedBeingStunned(ped, 0) then return false end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() then return false end
    if IsPedInAnyVehicle(ped, true) and not IsPedSittingInAnyVehicle(ped) then return false end
    return not IsPedTakingOffHelmet(ped)
end

local function animFor(ped)
    if GetFollowPedCamViewMode() == 4 then return nil end
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then
        if IsEntityInAir(ped) or IsEntityInWater(ped) or GetEntitySpeed(ped) > 3.0 or IsPedRagdoll(ped) or IsPedClimbing(ped) then return nil end
        return 'mp_masks@on_foot'
    end
    if IsPedOnAnyBike(ped) or IsPedInAnyBoat(ped) or IsPedInAnyHeli(ped) or IsPedInAnyPlane(ped) or IsPedInAnySub(ped) or IsPedInAnyTrain(ped)
        or IsThisModelAQuadbike(GetEntityModel(veh)) then return nil end
    local seat
    for n in pairs(SEATS) do
        if GetPedInVehicleSeat(veh, n) == ped then seat = n end
    end
    if not seat then return nil end
    if GetEntityModel(veh) == joaat('bodhi2') then return ('mp_masks@%s@%s@'):format(seat > 0 and 'jeep' or VAN, SEATS[seat]) end
    -- GET_IN_VEHICLE_CLIPSET_HASH_FOR_SEAT
    local kind = CLIPSETS[Citizen.InvokeNative(0xA01BC64DD4BFBBAC, veh, seat, Citizen.ResultAsInteger())]
    return kind and ('mp_masks@%s@%s@'):format(kind, SEATS[seat]) or nil
end

local function wear(ped, what)
    if what == 'remove' then
        SetPedComponentVariation(ped, MASK_SLOT, before[1], before[2], 0)
        if before[3] >= 0 then SetPedPropIndex(ped, HAT, before[3], before[4], true) end
        before = nil
        return
    end
    before = before or { GetPedDrawableVariation(ped, MASK_SLOT), GetPedTextureVariation(ped, MASK_SLOT),
                         GetPedPropIndex(ped, HAT), GetPedPropTextureIndex(ped, HAT) }
    local item = what == 'rebreather' and REBREATHER or MASK
    ClearPedProp(ped, HAT)
    SetPedComponentVariation(ped, MASK_SLOT, item[1], item[2], 0)
    if what == 'rebreather' then SetPlayerUnderwaterTimeRemaining(PlayerId(), 100.0) end
end

local function put(ped, what)
    busy = true
    ClearHelp(true)
    PlaySoundFromEntity(-1, 'Put_On_Mask', ped, 'DLC_HEISTS_GENERIC_SOUNDS', true, 0)
    local dict = animFor(ped)
    if dict then
        RequestAnimDict(dict)
        local t = GetGameTimer()
        while not HasAnimDictLoaded(dict) and GetGameTimer() - t < 1000 do Wait(0) end
        if HasAnimDictLoaded(dict) and not IsEntityDead(ped) then
            TaskPlayAnim(ped, dict, 'put_on_mask', 8.0, -8.0, -1, 48, 0.0, false, false, false)
            t = GetGameTimer()
            while GetGameTimer() - t < CLIP_TIMEOUT and not HasAnimEventFired(ped, joaat('MASK')) and not IsEntityDead(ped) do
                if GetGameTimer() - t > 300 and not IsEntityPlayingAnim(ped, dict, 'put_on_mask', 3) then break end
                Wait(0)
            end
        end
        RemoveAnimDict(dict)
    end
    if M.state and ped == PlayerPedId() and (what ~= 'remove' or before) then wear(ped, what) end
    busy = false
end

local HELPS = { mask = 'HQE_MASK', rebreather = 'HQE_MASK2', remove = 'HQE_MASK3' }

local function prompt(s, what, needed)
    local key = ('%s:%s:%s:%s'):format(s.sid, s.attempt, s.rule, what)
    local first = what == 'mask' and GetResourceKvpInt(SEEN_KEY) == 0
    if told and told.key == key and not (needed and GetGameTimer() - told.at > FIRST_MS and not IsHelpMessageBeingDisplayed()) then return end
    if IsHelpMessageBeingDisplayed() then return end
    told = { key = key, at = GetGameTimer() }
    if first then SetResourceKvpInt(SEEN_KEY, 1) end
    BeginTextCommandDisplayHelp(first and 'HQE_MASK1' or HELPS[what])
    EndTextCommandDisplayHelp(0, false, true, first and FIRST_MS or HELP_MS)
end

--- Every frame of a run.
function M.maskTick(s, ped)
    local on = wearing(ped)
    if on ~= reported then
        reported = on
        TriggerServerEvent('pd_mission:server:mask', on)
    end
    if s.watch then return end
    local what, needed = offer(s, ped)
    if busy then
        DisableControlAction(0, 23, true)
        DisableControlAction(0, 75, true)
    end
    if not what and not busy and not keyHeld then return end
    for _, c in ipairs(TAKEN) do DisableControlAction(0, c, true) end
    keyHeld = IsDisabledControlPressed(0, KEY) and true or false       -- (still held: it does nothing else yet)
    if not what or busy or not free(ped) then return end
    prompt(s, what, needed)
    if IsDisabledControlJustPressed(0, KEY) then CreateThread(function() put(ped, what) end) end
end

function M.unmask()
    local ped = PlayerPedId()
    if before and DoesEntityExist(ped) then wear(ped, 'remove') end
    before, reported, asked, told = nil, nil, nil, nil
end

--- The run is between two tries: what is worn stays (a retry can start past the rule that asks for it).
function M.maskPause() reported, told = nil, nil end

function M.maskOn() return before ~= nil end

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then M.unmask() end end)

exports('devMask', function()
    local ped = PlayerPedId()
    return { before = before, asked = asked, told = told, busy = busy, wearing = GetPedDrawableVariation(ped, MASK_SLOT), anim = animFor(ped),
             offer = M.state and M.mission and M.state.phase == 'running' and offer(M.state, ped) or nil }
end)
