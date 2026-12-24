-- What a mission's object can take, and the ones that only mark a place (their SET_UP_FMMC_OBJ_RC; tools/heist/build.py,
-- `ghost`, `proof`, `health` and `room`). Set by the game that owns it, again by the next owner.

local function isFrag(o) return Citizen.InvokeNative(0x0C112765300C7E1E, o) end   -- GET_IS_ENTITY_A_FRAG

local setUp = {}                                           -- object -> the attempt it was set up in

local function prepare(o, d)
    if d.ghost then
        SetEntityVisible(o, d.ghost == 'seen', false)
        SetEntityCollision(o, false, false)
    end
    if d.proof then
        SetEntityInvincible(o, true)
        SetEntityProofs(o, true, true, true, true, true, true, true, true)
        if isFrag(o) then SetDisableFragDamage(o, true) end
    elseif d.health then
        SetEntityHealth(o, d.health)
    end
    if d.room then                                         -- kept in this interior, loaded or not (RETAIN_ENTITY_IN_INTERIOR)
        local inside = GetInteriorAtCoordsWithTypehash(d.room[1], d.room[2], d.room[3], d.room[4])
        if inside ~= 0 and IsValidInterior(inside) then Citizen.InvokeNative(0x82EBB79E258FA2B7, o, inside) end
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            for i, d in ipairs(M.mission.objects or {}) do
                if d.ghost or d.proof or d.health or d.room then
                    local o = M.entity('objects', i - 1)
                    if o and NetworkHasControlOfEntity(o) then
                        -- (its health once: a new owner takes it as it is)
                        if not setUp[o] and not (d.health and Entity(o).state.pdHealthSet) then
                            prepare(o, d)
                            if d.health then Entity(o).state:set('pdHealthSet', true, true) end
                        end
                        setUp[o] = true
                    elseif o then
                        setUp[o] = nil
                    end
                end
            end
        elseif next(setUp) then
            setUp = {}
        end
        Wait(500)
    end
end)

-- ---- boxes to break open ---------------------------------------------------------------------------------------------

-- (their PROCESS_DESTRUCTIBLE_CRATES, CLIENT_MANAGE_FRAG_CRATE_PICKUPS: body armour, by the Pacific Standard's getaway bikes.
-- Whichever game sees it broken first is told to make the three; they are shared, first come first served)
local BOX_FLAGS = 1 << 0 | 1 << 3 | 1 << 4 | 1 << 13       -- PLACEMENT_FLAG_MAP, SNAP_TO_GROUND, ORIENT_TO_GROUND, ON_OBJECT
local seen, spilt = {}, {}                                 -- the boxes seen whole or told of; the pickups made here

RegisterNetEvent('pd_mission:client:crate', function(i, sid, attempt)
    local s, d = M.state, M.mission and M.mission.objects[i + 1]
    if not s or s.sid ~= sid or s.attempt ~= attempt or not d or not d.crate then return end
    local at, h = Mission.vec(d.pos), math.rad(d.heading + 0.0)
    for n = 0, 2 do
        local side = 0.5 - n * 0.5
        spilt[#spilt + 1] = CreateAmbientPickup(d.crate.pickup, at.x + math.cos(h) * side, at.y + math.sin(h) * side, at.z + 0.10,
                                                BOX_FLAGS, d.crate.amount, 0, true, true)
    end
end)

local function mopUp()
    for _, o in ipairs(spilt) do if DoesEntityExist(o) then DeleteEntity(o) end end
    seen, spilt = {}, {}
end

CreateThread(function()
    local key
    while true do
        local s = M.state
        local now = s and s.phase == 'running' and M.mission and M.runKey(s) or nil
        if now ~= key then
            key = now
            mopUp()
        end
        for i, d in ipairs(key and M.mission.objects or {}) do
            local o = d.crate and seen[i] ~= 'open' and M.entity('objects', i - 1)
            if o then
                if HasObjectBeenBroken(o) or IsEntityDead(o) then
                    if seen[i] then
                        seen[i] = 'open'
                        TriggerServerEvent('pd_mission:server:crate', i - 1)
                    end
                else
                    seen[i] = 'whole'
                end
            end
        end
        Wait(500)
    end
end)

-- ---- a briefcase in the hand -----------------------------------------------------------------------------------------

-- The prosecutors' lawyer (Wet Work; their ciPED_INV_Briefcase, SET_UP_FMMC_PED_RC): the case is each game's own copy, gone
-- in a car and at its death; the arm is the one that owns the ped's to pose. (Theirs masks the pose to the right arm, which
-- needs their TASK_SCRIPTED_ANIMATION: here it is the upper body's.)
local CASE, HAND = joaat('prop_ld_case_01'), 28422
local CARRY = { dict = 'weapons@misc@jerrycan@mp_male', clip = 'idle', flags = 1 | 8 | 16 | 32 | 1048576 }
local cases = {}                                           -- ped -> the case in its hand

local function carry(ped)
    if not cases[ped] then
        if not HasModelLoaded(CASE) then return RequestModel(CASE) end
        local at = GetEntityCoords(ped)
        local case = CreateObjectNoOffset(CASE, at.x, at.y, at.z, false, false, false)
        SetEntityLodDist(case, 500)
        AttachEntityToEntity(case, ped, GetPedBoneIndex(ped, HAND), 0.094, 0.020, -0.005, -92.24, 63.64, 150.24, true, true, false, false, 2, true)
        SetModelAsNoLongerNeeded(CASE)
        cases[ped] = case
    end
    local riding = IsPedInAnyVehicle(ped, false)
    SetEntityVisible(cases[ped], not riding, false)
    if not riding and NetworkHasControlOfEntity(ped) and not IsEntityPlayingAnim(ped, CARRY.dict, CARRY.clip, 3) then
        if not HasAnimDictLoaded(CARRY.dict) then return RequestAnimDict(CARRY.dict) end
        TaskPlayAnim(ped, CARRY.dict, CARRY.clip, 8.0, -4.0, -1, CARRY.flags, 0.0, false, false, false)
    end
end

local function dropCases(keep)
    for ped, case in pairs(cases) do
        if not keep[ped] then
            if DoesEntityExist(case) then DeleteEntity(case) end
            cases[ped] = nil
        end
    end
end

CreateThread(function()
    while true do
        local s, keep = M.state, {}
        if s and s.phase == 'running' and M.mission then
            for i, d in ipairs(M.mission.peds or {}) do
                local ped = d.briefcase and M.entity('peds', i - 1)
                if ped and not IsPedDeadOrDying(ped, true) then
                    keep[ped] = true
                    carry(ped)
                end
            end
        end
        dropCases(keep)
        Wait(250)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then
        dropCases({})
        mopUp()
    end
end)
