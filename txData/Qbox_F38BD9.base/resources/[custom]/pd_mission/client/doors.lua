-- The mission's doors (their sSelectedDoor), set on each member's own client through the game's door system: a door
-- starts locked, swinging free or held at an open ratio, and changes when its team reaches its update rule (the
-- Fleeca bank: the front doors unlock when the crew may go in, the vault door swings open after the hack).
-- Every door added here is taken out of the door system again when the run ends.

local added = {}                    -- door index -> { id, key } (the state applied last)
local LOCKED, UNLOCKED = 1, 0
local SWING_DEGREES = 90.0          -- a plain object standing in for a door: a full open ratio is a quarter turn
local SWING_MS = 2500

--- A door's name in the door system. The same door listed twice (the prison's main gate, a vault door of the Pacific
--- Standard's: a second change for it) is one door there, as theirs (GET_NEW_DOOR_HASH): the later entry has the say.
local function idOf(i, d)
    for n, o in ipairs(M.mission.doors) do
        if o.model == d.model and #(vec3(o.pos[1], o.pos[2], o.pos[3]) - vec3(d.pos[1], d.pos[2], d.pos[3])) < 0.1 then i = n - 1 break end
    end
    return joaat(('pd_mission_door_%d'):format(i)), i
end

local LOCKED_THIS_FRAME = 4
local SLIDE_PER_SECOND = 0.6        -- the prison's gates (theirs: 0.02 a frame, at 30 of them)

--- A door held at an open ratio (their SET_REAL_DOOR_RATIO: at once, and locked there).
local function hold(id, ratio)
    DoorSystemSetOpenRatio(id, ratio, false, true)
    DoorSystemSetDoorState(id, LOCKED_THIS_FRAME, false, true)
end

local function apply(i, d, updated)
    local id, first = idOf(i, d)
    local key = updated and 'updated' or 'start'
    local have = added[i]
    if not have then
        if first == i then
            if IsDoorRegisteredWithSystem(id) then RemoveDoorFromSystem(id) end
            AddDoorToSystem(id, d.model, d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, false, false, false)
        end
        have = { id = id, first = first }
        added[i] = have
    end
    if have.key == key then
        -- (held there: the state it was forced into lasts a frame)
        if have.held and not have.sliding then
            have.held = nil
            if added[first].last == i then DoorSystemSetDoorState(id, LOCKED, false, false) end
        end
        return
    end
    have.key = key
    added[first].last = i
    local ratio = (updated and d.ratioUpdated or not updated and d.ratio or 0.0) + 0.0
    local free = updated and d.freeUpdated or (not updated and d.free)
    local n = updated and 2 or 1
    if d.rate and d.rate[n] ~= 0 then DoorSystemSetAutomaticRate(id, d.rate[n] + 0.0, false, false) end
    if d.reach and d.reach[n] ~= 0 then DoorSystemSetAutomaticDistance(id, d.reach[n] + 0.0, false, false) end
    if free then
        DoorSystemSetDoorState(id, UNLOCKED, false, false)
        DoorSystemSetHoldOpen(id, false)
    elseif updated and d.kind == 'slides' then
        have.sliding, have.held = true, true
        CreateThread(function()
            local at = (d.ratio or 0.0) + 0.0
            while added[i] == have and added[first].last == i and at ~= ratio do
                local step = SLIDE_PER_SECOND * math.min(0.1, GetFrameTime())
                at = at < ratio and math.min(ratio, at + step) or math.max(ratio, at - step)
                hold(id, at)
                Wait(0)
            end
            have.sliding = nil
        end)
    else
        hold(id, ratio)
        have.held = true
    end
    have.ratio = ratio
    if have.want == nil then have.want = not free and LOCKED or UNLOCKED end
end

-- ---- the doors they move by hand ---------------------------------------------------------------------------------

local VAULT_DICT, VAULT_ANIM, VAULT_TURN = 'anim@heists@fleeca_bank@bank_vault_door', 'bank_vault_door_opens', -80.0
local DECK_SHUT, DECK_OPEN = 105.0, -141.0
local DECK = { vec3(3077.915, -4705.912, 13.154), vec3(3047.710, -4713.944, 5.082), 62.75 }
local startedAt = 0                 -- the checkpoint this attempt began from

local function turn(have, obj, to)
    if math.abs(((GetEntityHeading(obj) - to + 540.0) % 360.0) - 180.0) > 1.0 then
        FreezeEntityPosition(obj, true)
        SetEntityRotation(obj, 0.0, 0.0, to, 2, true)
    end
    have.obj = obj
end

--- The vault opens (BANK_DOOR_ANIMATION_SYSTEM, PLAY_SOUND_FROM_VAULT_DOOR): its own animation, then left where it ended.
local function openVault(i, d, have, obj, quiet)
    have.opening = true
    CreateThread(function()
        RequestAnimDict(VAULT_DICT)
        local deadline = GetGameTimer() + 5000
        while (not HasAnimDictLoaded(VAULT_DICT) or not quiet and not RequestScriptAudioBank('vault_door', false)) and GetGameTimer() < deadline do Wait(0) end
        if added[i] ~= have or not DoesEntityExist(obj) then have.opening = nil return end
        if not quiet then
            PlaySoundFromCoord(-1, 'vault_unlock', d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 'dlc_heist_fleeca_bank_door_sounds', false, 0, false)
        end
        FreezeEntityPosition(obj, true)
        PlayEntityAnim(obj, VAULT_ANIM, VAULT_DICT, 4.0, false, true, false, 0.0, 8)
        ForceEntityAiAndAnimationUpdate(obj)
        deadline = GetGameTimer() + 30000
        while added[i] == have and DoesEntityExist(obj) and GetEntityAnimCurrentTime(obj, VAULT_DICT, VAULT_ANIM) < 1.0 and GetGameTimer() < deadline do Wait(0) end
        if DoesEntityExist(obj) then
            StopEntityAnim(obj, VAULT_ANIM, VAULT_DICT, -1000.0)
            if added[i] == have then SetEntityHeading(obj, have.heading + VAULT_TURN) end
            ForceEntityAiAndAnimationUpdate(obj)
        end
        RemoveAnimDict(VAULT_DICT)
        have.opening, have.opened = nil, true
    end)
end

local function byHand(i, d, updated)
    local have = added[i] or {}
    added[i] = have
    have.key = updated and 'updated' or 'start'
    if have.opening then return end
    local obj = GetClosestObjectOfType(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 1.0, d.model, false, false, false)
    if obj == 0 then return end
    have.heading = have.heading or GetEntityHeading(obj)
    if d.kind == 'vault' then
        have.obj = obj
        if not updated then return end
        -- (opened already, and the bank gone out of sight and back: the game made it anew, shut)
        if have.opened then turn(have, obj, have.heading + VAULT_TURN) return end
        openVault(i, d, have, obj, startedAt ~= 0)
    elseif d.kind == 'deck' then
        local me = PlayerPedId()
        if IsEntityInAngledArea(me, DECK[1].x, DECK[1].y, DECK[1].z, DECK[2].x, DECK[2].y, DECK[2].z, DECK[3], false, true, 0) then
            turn(have, obj, DECK_OPEN)
        elseif #(GetEntityCoords(me) - vec3(d.pos[1], d.pos[2], d.pos[3])) > 15.0 then
            turn(have, obj, DECK_SHUT)
        end
    else
        turn(have, obj, DECK_SHUT + (updated and d.ratioUpdated or not updated and d.ratio or 0.0) * 180.0)
    end
end

--- Any other of their doors that is a plain map object the door system doesn't move. Such an object is turned by hand: frozen, and swung to its open ratio of a
--- quarter turn over a couple of seconds. Its first heading is kept to put it back when the run ends.
local function swing(i, d)
    local have = added[i]
    if not have or have.system or have.last ~= i then return end        -- (one listed twice is a real door)
    local obj = GetClosestObjectOfType(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 1.5, d.model, false, false, false)
    if obj == 0 then have.seen = nil return end
    have.seen = have.seen or GetGameTimer()
    if have.system == nil then
        -- A real door takes the state it was given: told to lock, it reads locked a moment later. (Only a
        -- lock tells them apart; a door that never starts locked is left to the door system.)
        if have.want ~= LOCKED or GetGameTimer() - have.seen < 1500 then return end
        have.system = DoorSystemGetDoorState(have.id) ~= UNLOCKED
        if have.system then return end
    end
    have.obj = obj
    have.heading = have.heading or GetEntityHeading(obj)
    local target = (have.heading + (have.ratio or 0.0) * SWING_DEGREES) % 360.0
    if have.moving then return end
    if have.swungTo == target then
        -- (the place streamed out and in again: the game makes the object anew, shut)
        if math.abs(((GetEntityHeading(obj) - target + 540.0) % 360.0) - 180.0) > 2.0 then
            FreezeEntityPosition(obj, true)
            SetEntityHeading(obj, target)
        end
        return
    end
    have.swungTo, have.moving = target, true
    CreateThread(function()
        FreezeEntityPosition(obj, true)
        local from, t0 = GetEntityHeading(obj), GetGameTimer()
        local delta = ((target - from + 540.0) % 360.0) - 180.0
        while DoesEntityExist(obj) and GetGameTimer() - t0 < SWING_MS do
            SetEntityHeading(obj, (from + delta * ((GetGameTimer() - t0) / SWING_MS)) % 360.0)
            Wait(0)
        end
        if DoesEntityExist(obj) then SetEntityHeading(obj, target) end
        have.moving = nil
    end)
end

-- ---- the doors a minigame opens (their hack doors: INIT_HACK_DOORS, OPEN_HACK_DOOR) --------------------------------

-- Which way each goes and how fast (a full swing a second is 1.0; theirs is a step a frame, at 30 of them).
local CHEMICAL_GARAGE, BANK_VAULT, SHUTTER = 2, 1, 21
local MOVES = { [0] = { 0.98, 0.6 }, [BANK_VAULT] = { -0.8, 0.15 }, [CHEMICAL_GARAGE] = { 0.98, 0.3 }, [9] = { 0.98, 0.6 }, [19] = { -0.98, 0.6 },
                [20] = { 0.98, 0.3 }, [SHUTTER] = { 0.98, 0.3 }, [24] = { -0.98, 0.6 }, [25] = { 0.98, 0.6 } }
local OPEN_SOUND = { [BANK_VAULT] = { 'Vault', 'HACKING_DOOR_UNLOCK_SOUNDS' }, [SHUTTER] = { 'Destroy_Electrical_Panel', 'DLC_HEISTS_GENERIC_SOUNDS' } }
local PUSHED, PUSH_SPEED = 0.9, 1.5         -- a burnt gate pushed this far goes the rest of the way by itself
local linked = {}                           -- 'team:rule:id' -> { id, state, swapped, ... }

local function linkedShut(have, d)
    if have.swapped then
        RemoveModelSwap(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 3.0, d.model, d.burnt, false)
        have.swapped = nil
    end
    if have.sound then StopSound(have.sound) ReleaseSoundId(have.sound) have.sound = nil end
    DoorSystemSetOpenRatio(have.id, 0.0, false, false)
    DoorSystemSetDoorState(have.id, LOCKED, false, false)
end

--- It melts: the same gate with its lock burnt away.
local function linkedBurn(have, d)
    if have.swapped or not d.burnt then return end
    RequestModel(d.burnt)
    local deadline = GetGameTimer() + 3000
    while not HasModelLoaded(d.burnt) and GetGameTimer() < deadline do Wait(0) end
    if linked[have.key] ~= have or have.state == 'shut' or have.swapped then return end      -- (the run ended or began again meanwhile)
    CreateModelSwap(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 3.0, d.model, d.burnt, true)
    SetModelAsNoLongerNeeded(d.burnt)
    have.swapped = true
end

--- It opens: a free one is only unlocked, the others swing open by themselves, with their sounds.
local function linkedOpen(have, d, burnt)
    local move, id = MOVES[d.id] or { 0.98, 0.6 }, have.id
    local function going() return linked[have.key] == have and have.state == 'open' end
    local to, speed = move[1], move[2]
    local side = to < 0 and -1.0 or 1.0
    if d.free then
        if d.id == CHEMICAL_GARAGE then
            SetAmbientZoneState('AZ_DLC_HEIST_BIOLAB_GARAGE', true, true)
            SetScriptUpdateDoorAudio(id, true)
        end
        DoorSystemSetOpenRatio(id, d.id == CHEMICAL_GARAGE and 0.97 or 0.0, false, false)
        DoorSystemSetDoorState(id, UNLOCKED, false, true)
        if not burnt or d.id == 19 then return end
        while going() and DoorSystemGetOpenRatio(id) * side < PUSHED do Wait(50) end
        speed = PUSH_SPEED
    elseif OPEN_SOUND[d.id] then
        local deadline = GetGameTimer() + 3000
        while not RequestScriptAudioBank('Vault_Door', false) and GetGameTimer() < deadline do Wait(0) end
        if d.id == SHUTTER then
            have.sound = GetSoundId()
            PlaySoundFromCoord(have.sound, 'Garage_Door', d.pos[1], d.pos[2], d.pos[3] + 0.5, 'DLC_HEISTS_GENERIC_SOUNDS', false, 0, false)
        end
        PlaySoundFromCoord(-1, OPEN_SOUND[d.id][1], d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, OPEN_SOUND[d.id][2], false, 0, false)
    end
    local ratio = d.free and DoorSystemGetOpenRatio(id) or 0.0
    while going() and ratio * side < to * side do
        ratio = ratio + side * speed * math.min(0.1, GetFrameTime())
        hold(id, side * math.min(math.abs(ratio), math.abs(to)))
        Wait(0)
    end
    if have.sound then StopSound(have.sound) ReleaseSoundId(have.sound) have.sound = nil end
    if going() then
        DoorSystemSetOpenRatio(id, to, false, false)
        DoorSystemSetDoorState(id, LOCKED, false, true)
    end
end

local function linkedDoors(s)
    for t, team in ipairs(M.mission.teams) do
        for _, d in ipairs(team.linkedDoors or {}) do
            local key = ('%d:%d'):format(t - 1, d.rule)
            local slot = key .. ':' .. d.id
            local have = linked[slot]
            if not have then
                local id = joaat('pd_mission_linked_' .. slot)
                if IsDoorRegisteredWithSystem(id) then RemoveDoorFromSystem(id) end
                AddDoorToSystem(id, d.model, d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, false, false, false)
                have = { id = id, key = slot, d = d }
                linked[slot] = have
            end
            local rule = s.rules and s.rules[tostring(t - 1)]
            local open = rule ~= nil and rule > d.rule
            local burnt = s.burnt ~= nil and s.burnt[key] == true
            if open and not burnt then                      -- (a bot's charge, or a restart past it)
                for _, o in ipairs(M.mission.objects) do
                    local chain = o.thermal and o.chain[t] or {}
                    for _, entry in ipairs(chain) do burnt = burnt or entry[1] == d.rule end
                end
            end
            local state = open and 'open' or burnt and 'burnt' or 'shut'
            if have.state ~= state then
                have.state = state
                if state == 'shut' then
                    linkedShut(have, d)
                else
                    CreateThread(function()
                        if burnt then linkedBurn(have, d) end
                        if state == 'open' and have.state == 'open' then linkedOpen(have, d, burnt) end
                    end)
                end
            end
        end
    end
end

--- How far open the linked door by a place is (0 where there is none).
function M.linkedRatio(at)
    for _, have in pairs(linked) do
        if #(vec3(have.d.pos[1], have.d.pos[2], have.d.pos[3]) - at) < 3.0 then return DoorSystemGetOpenRatio(have.id) end
    end
    return 0.0
end

local function clear()
    for slot, have in pairs(linked) do
        linked[slot] = nil
        linkedShut(have, have.d)
        if IsDoorRegisteredWithSystem(have.id) then RemoveDoorFromSystem(have.id) end
    end
    for i, have in pairs(added) do
        if have.obj and have.heading and DoesEntityExist(have.obj) then SetEntityHeading(have.obj, have.heading) end
        if have.id and IsDoorRegisteredWithSystem(have.id) then RemoveDoorFromSystem(have.id) end
        added[i] = nil
    end
end

--- Its team has reached its rule (its midpoint, for some), and its delay is over. Once changed, it stays so.
local function changed(i, d, s)
    local have = added[i]
    if have and have.changed then return true end
    local rule = d.team and s.rules and s.rules[tostring(d.team)]
    if not have or not rule or rule < d.rule then return false end
    if d.mid and rule == d.rule then
        local reached = false
        for _, r in ipairs(s.midpoints and s.midpoints[tostring(d.team)] or {}) do reached = reached or r == rule end
        if not reached then return false end
    end
    have.since = have.since or GetGameTimer()
    have.changed = GetGameTimer() - have.since >= (d.delay or 0)
    return have.changed
end

CreateThread(function()
    local run
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission and M.mission.doors then
            local now = ('%s:%s'):format(s.sid, s.attempt or 1)
            if run ~= now then
                if next(added) or next(linked) then clear() end
                run, startedAt = now, s.retried and s.checkpoint or 0
            end
            for n, d in ipairs(M.mission.doors) do
                local updated = changed(n - 1, d, s)
                if d.kind == 'vault' or d.kind == 'carrier' or d.kind == 'deck' then
                    byHand(n - 1, d, updated)
                else
                    apply(n - 1, d, updated)
                    swing(n - 1, d)
                end
            end
            linkedDoors(s)
            Wait(400)
        else
            if next(added) or next(linked) then clear() end
            Wait(1000)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then clear() end
end)

exports('devDoors', function()
    local out = {}
    for i, have in pairs(added) do
        out[tostring(i)] = { key = have.key, state = have.id and DoorSystemGetDoorState(have.id), ratio = have.id and DoorSystemGetOpenRatio(have.id),
                             system = have.system, swungTo = have.swungTo, opened = have.opened, heading = have.obj and DoesEntityExist(have.obj) and GetEntityHeading(have.obj) }
    end
    for slot, have in pairs(linked) do
        out[slot] = { key = have.state, state = DoorSystemGetDoorState(have.id), ratio = DoorSystemGetOpenRatio(have.id), swapped = have.swapped }
    end
    return out
end)
