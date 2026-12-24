-- Trevor in Series A Funding: the only one in Rockstar's mission script with a part of his own (PROCESS_PED_ANIMATION's
-- PLAYER_TWO case). Behind cover he fidgets and mutters; two of his lines have him shout across the yard; in the van's
-- front seat he leans out and calls for a driver until there is one. The game that owns him has him do it; what he mutters
-- is heard in every game (`pdTrevorSays`).

local TREVOR = -1686040670                                  -- PLAYER_TWO
local COVER, VAN = 'anim@heists@narcotics@finale@trevor_cover_idles', 'anim@heists@narcotics@finale@ig_5_trevor_in_truck'
local FIRM, HOLD, LOOP = 8, 2, 1
local COVER_FLAGS = FIRM | HOLD | 262144 | 524288 | 16777216   -- kinematic, mover extraction, stops when he is shot
local NO_ARM_IK = 2                                         -- AIK_DISABLE_ARM_IK
local BUMPS = 32768 | 8192 | 16 | 16384
local SHELF, SHELF_AT = vec3(601.5997, -404.5632, 23.7372), vec3(0.5, 0.5, 1.0)

local IDLES = { A = 'idle_a', B = 'idle_b', C = 'idle_c', D = 'idle_d' }
local FIRST = { 'B', 'A', 'D', 'C' }                        -- once through in this order, then by chance
local CHANCE = { { 'A', 35 }, { 'D', 35 }, { 'C', 20 }, { 'B', 10 } }
local MUTTERS = {
    B = { block = 'NAFINAU', root = 'NAFIN_READY2' }, A = { block = 'FB3AUD', root = 'F3_WREN2', line = 1, story = true },
    D = { block = 'RBH2AUD', root = 'RBH2A_READYT', story = true }, C = { block = 'D2AAUD', root = 'DS2A_COMON2', story = true },
    later = { block = 'FB3AUD', root = 'F3_TTP_GRUNT', story = true },
}
local SHOUTS = { TREVOR_NARCFIN_VIGNETTE_01 = 'trevor_shout_vig_01', TREVOR_NARCFIN_VIGNETTE_02_L = 'trevor_shout_vig_02_',
                 TREVOR_NARCFIN_VIGNETTE_02_R = 'trevor_shout_vig_02_' }
-- in the van: his line, and how far into it he may settle back (SHOULD_TREVOR_BE_GIVEN_VAN_LEAN_OUT_IDLE)
local CALLS = {
    TREVOR_NARCFIN_VAN_WHOSDRIVINGME = { 'whos_driving_me', 0.9 }, TREVOR_NARCFIN_VAN_WEGOTTAGO = { 'we_gotta_go', 0.8 },
    TREVOR_NARCFIN_VAN_CEODONTDRIVEHIMSELF = { 'ceo_dont_drive_himself', 0.82 },
    TREVOR_NARCFIN_VAN_DONTKEEPMEWAITING = { 'dont_keep_me_waiting', 0.75 }, TREVOR_NARCFIN_VAN_AREWEGOING = { 'are_we_going', 0.75 },
}

local x                                                     -- what he is at: { key, n, last, wait, since, shout, over, leant, out }

local function loaded(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    return false
end

local function at(ped, dict, clip)
    return IsEntityPlayingAnim(ped, dict, clip, 3) and GetEntityAnimCurrentTime(ped, dict, clip) or nil
end

local function nextIdle()
    if x.n < #FIRST then return FIRST[x.n + 1] end
    local all = 0
    for _, c in ipairs(CHANCE) do if c[1] ~= x.last then all = all + c[2] end end
    local r = math.random() * all
    for _, c in ipairs(CHANCE) do
        if c[1] ~= x.last then
            r = r - c[2]
            if r <= 0 then return c[1] end
        end
    end
    return 'A'
end

local function backIntoCover(ped, clip)
    local p = GetEntityCoords(ped)
    local shelf = math.abs(p.x - SHELF.x) <= SHELF_AT.x and math.abs(p.y - SHELF.y) <= SHELF_AT.y and math.abs(p.z - SHELF.z) <= SHELF_AT.z
    local to = shelf and SHELF or p
    local second = clip == 'trevor_shout_vig_02_l' or clip == 'trevor_shout_vig_02_r'
    TaskPutPedDirectlyIntoCover(ped, to.x, to.y, to.z, -1, false, shelf and clip == 'trevor_shout_vig_01' and 0.5 or 0.0, second,
        clip == 'trevor_shout_vig_02_l', 0, false)
    ClearRagdollBlockingFlags(ped, BUMPS)
end

local function perform(ped, clip)
    SetRagdollBlockingFlags(ped, BUMPS)
    TaskPlayAnim(ped, COVER, clip, 8.0, -8.0, -1, COVER_FLAGS, 0.0, false, NO_ARM_IK, false)
    SetPedCanPeekInCover(ped, false)
    SetPedConfigFlag(ped, 211, true)                        -- PCF_ForcedToStayInCover
    SetPedConfigFlag(ped, 131, true)                        -- PCF_BlockPedFromTurningInCover
    SetPedConfigFlag(ped, 129, false)                       -- PCF_ForcePedToFaceLeftInCover
    SetPedConfigFlag(ped, 130, false)                       -- PCF_ForcePedToFaceRightInCover
    x.clip, x.since = clip, GetGameTimer()
end

--- Does his team have somebody to kill now?
local function killing(s)
    local r = s.rules[tostring(s.team)]
    for _, d in ipairs(M.mission.peds) do
        for _, c in ipairs(d.chain and d.chain[s.team + 1] or {}) do if c[1] == r and c[2] == 2 then return true end end
    end
    return false
end

--- In the middle of one of them: not to be sent back into cover yet (client/brain.lua).
function M.trevorBusy(ped) return x ~= nil and x.clip ~= nil and IsEntityPlayingAnim(ped, COVER, x.clip, 3) end

local function inCover(ped, s, line)
    local now = GetGameTimer()
    if x.clip then
        local t = at(ped, COVER, x.clip)
        if t and t >= 0.99 or not t and now - x.since > 1000 then
            if t then backIntoCover(ped, x.clip) else ClearRagdollBlockingFlags(ped, BUMPS) end
            x.clip, x.idleFrom, x.wait = nil, now, math.random(3000, 7000)
        end
        if x.clip and not (line and SHOUTS[line.anim] and not x.shout[line.root]) then return end
    end
    local ready = x.clip or IsPedInCover(ped, false) and not IsPedShooting(ped) and not IsPedAimingFromCover(ped)
    if line and SHOUTS[line.anim] and not x.shout[line.root] then
        if not ready or not loaded(COVER) then return end
        local clip = SHOUTS[line.anim]
        if clip:sub(-1) == '_' then clip = clip .. (IsPedInCoverFacingLeft(ped) and 'l' or 'r') end
        x.shout[line.root], x.over = true, true             -- (no more fidgeting after either)
        return perform(ped, clip)
    end
    if x.over then return end
    if not ready then x.idleFrom = now return end
    x.idleFrom = x.idleFrom or now
    if now - x.idleFrom < x.wait then return end
    if killing(s) then x.over = true return end
    if not loaded(COVER) then return end
    local which = nextIdle()
    Entity(ped).state:set('pdTrevorSays', { n = x.n + 1, w = x.n < #FIRST and which or 'later' }, true)
    x.n, x.last = x.n + 1, which
    perform(ped, IDLES[which])
end

--- His own way of sitting behind cover, while he faces right.
local COVER_SET = 'trevor_heist_cover_2h'
local function clipSet(ped)
    if not HasClipSetLoaded(COVER_SET) then return RequestClipSet(COVER_SET) end
    local right = IsPedInCover(ped, false) and not IsPedInCoverFacingLeft(ped)
    if right == (x.set == true) then return end
    x.set = right
    if right then
        Citizen.InvokeNative(0x9DBA107B4937F809, ped, COVER_SET)                    -- SET_PED_MOTION_IN_COVER_CLIPSET_OVERRIDE
    else
        Citizen.InvokeNative(0xC79196DCB36F6121, ped)                               -- CLEAR_PED_MOTION_IN_COVER_CLIPSET_OVERRIDE
    end
end

local function inVan(ped, veh, line)
    if x.out then return end
    if x.set then
        x.set = nil
        Citizen.InvokeNative(0xC79196DCB36F6121, ped)
        RemoveClipSet(COVER_SET)
    end
    if not loaded(VAN) then return end
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver ~= 0 and not IsPedDeadOrDying(driver, true) then
        x.out = true
        SetPedCombatAttributes(ped, 3, false)               -- CA_LEAVE_VEHICLES
        TaskPlayAnim(ped, VAN, 'outro', 4.0, -4.0, -1, FIRM, 0.0, false, false, false)
        SetPedInVehicleContext(ped, joaat('HEIST_NARCOTICS_TREVOR_MULE_FRONT_RIGHT'))
        SetBlockingOfNonTemporaryEvents(ped, false)
        return
    end
    local call = line and CALLS[line.anim]
    if call and x.said ~= line.root then
        x.said, x.call = line.root, call
        return TaskPlayAnim(ped, VAN, call[1], 4.0, -4.0, -1, 0, 0.0, false, false, false)
    end
    if GetVehicleDoorAngleRatio(veh, 1) >= 0.1 then return end
    local t = x.call and at(ped, VAN, x.call[1])
    if t and t < x.call[2] or at(ped, VAN, 'intro') or at(ped, VAN, 'base') then return end
    if not x.leant then
        x.leant, x.leantAt = true, GetGameTimer()
        local seq = OpenSequenceTask(0)
        TaskPlayAnim(0, VAN, 'intro', 4.0, -1000.0, -1, FIRM, 0.0, false, NO_ARM_IK, false)
        TaskPlayAnim(0, VAN, 'base', 1000.0, -4.0, -1, FIRM | LOOP, 0.0, false, false, false)
        CloseSequenceTask(seq)
        TaskPerformSequence(ped, seq)
        ClearSequenceTask(seq)
    elseif GetGameTimer() - x.leantAt > 1000 then
        TaskPlayAnim(ped, VAN, 'base', 4.0, -4.0, -1, FIRM | LOOP, 0.0, false, false, false)
    end
end

local function find()
    for i, d in ipairs(M.mission.peds) do if d.model == TREVOR then return i - 1, M.entity('peds', i - 1) end end
end

local heard = 0

CreateThread(function()
    while true do
        local s = M.state
        local i, ped
        if s and s.phase == 'running' and M.mission and s.rules then i, ped = find() end
        if ped and DoesEntityExist(ped) and not IsPedDeadOrDying(ped, true) then
            local key = ('%s:%s'):format(s.sid, s.attempt)
            local bag = Entity(ped).state
            local says = bag.pdTrevorSays
            if not x or x.key ~= key then
                x = { key = key, n = says and says.n or 0, wait = 2000, shout = {} }
                heard = says and says.n or 0
            end
            if says and says.n > heard then
                heard, x.n = says.n, math.max(x.n, says.n)
                if not IsScriptedConversationOngoing() then
                    local m = MUTTERS[says.w]
                    M.converse({ block = m.block, root = m.root, line = m.line, story = m.story, ped = i, voice = 'TREVOR', who = 'TREVOR' })
                end
            end
            if DoesEntityExist(ped) and NetworkHasControlOfEntity(ped) then
                local line = M.speaking()
                if line and line.ped ~= i then line = nil end
                local t = bag.pdMissionTask
                local veh = GetVehiclePedIsIn(ped, false)
                if veh ~= 0 then
                    if t and t.st == 'goto_target' then inVan(ped, veh, line) end
                elseif t and t.st == 'cover' then
                    SetPedResetFlag(ped, 71, true)          -- PRF_UseKinematicPhysics: nobody shoves him out of it
                    clipSet(ped)
                    inCover(ped, s, line)
                elseif x.clip then
                    x.clip = nil
                    ClearRagdollBlockingFlags(ped, BUMPS)
                end
            end
            Wait(IsPedInAnyVehicle(ped, false) and 100 or #(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId())) < 60.0 and 0 or 100)
        else
            if x and not s then x = nil RemoveAnimDict(COVER) RemoveAnimDict(VAN) end
            Wait(1000)
        end
    end
end)

exports('devTrevor', function()
    local _, ped = find()
    if not ped then return nil end
    local t = Entity(ped).state.pdMissionTask
    local p = GetEntityCoords(ped)
    return { x = x, st = t and t.st, cover = IsPedInCover(ped, false), at = { p.x, p.y, p.z }, clip = x and x.clip and at(ped, COVER, x.clip),
             base = at(ped, VAN, 'base'), intro = at(ped, VAN, 'intro'), outro = at(ped, VAN, 'outro'), says = Entity(ped).state.pdTrevorSays }
end)
