-- The police on a run, per rule, for the local player: their PROCESS_WANTED_CHANGE_FOR_OBJECTIVE
-- (FM_Mission_Controller_Players.sch), in its order. The numbers are the rule's `wanted` in the mission data:
--   suppress       no police on this rule: at once if the player isn't wanted, else once the rule's delay is up
--   set/add/force  once the delay is up: up to that many stars, that many more or fewer, or that many whatever it was;
--                  never over the mission's own most (`police.max`)
--   atMid, aggro   ... and the delay only starts at the rule's midpoint / once an enemy has noticed the team on it.
--                  Until then the police stay as the rule before left them
--   fake           stars that bring no police (all of dispatch is off while they are on), with a midpoint and aggro of
--                  their own; real ones on top of them bring the police back. pdFakeWanted tells everybody which these
--                  are (Mission.wantedLevel): "Lose the Cops" doesn't wait for them
--   noHelis        no police helicopters
--   cantLose       the level can't be lost by hiding, and the police always know where the player is
-- A death doesn't lose the stars: they come back with the respawn, unless the mission says so (`police.clearOnDeath`).
-- Three or more of them for long enough make the police see worse. The Prison Break's alarm goes off with the first.
-- The stars stay hidden as everywhere on this server (so nothing asks the game to draw their fake ones over real ones);
-- "Lose the Cops" is the objective text when a rule needs it (the server decides, hud.lua shows it). pd_core holds the
-- max wanted level for us (its policeOverride).
-- Their WANTED_ON_FAIL (the Pacific Standard finale's team 2, rules 3 and 4) does nothing on those two: both suppress.

local held                          -- what pd_core holds for us ({ max, none }), or nil

local function override(max, none)
    held = max and { max, none } or nil
    if GetResourceState('pd_core') == 'started' then exports.pd_core:policeOverride(max, none) end
end

-- pd_core restarted in the middle of a run: it has forgotten.
AddEventHandler('onClientResourceStart', function(res)
    if res == 'pd_core' and held then SetTimeout(500, function() if held then override(held[1], held[2]) end end) end
end)

local function setWanted(level)
    local pid = PlayerId()
    if level <= 0 then
        ClearPlayerWantedLevel(pid)
    else
        SetPlayerWantedLevel(pid, level, false)
    end
    SetPlayerWantedLevelNow(pid, false)
end

-- ---- dispatch and the shared fake level ------------------------------------------------------------------------

local GROUND = { 1, 4, 7, 8, 9, 10, 13, 14 }     -- DT_POLICE_AUTOMOBILE, SWAT_AUTOMOBILE, the requests, road blocks, boats, army
local HELIS = { 2, 12 }                          -- DT_POLICE_HELICOPTER, DT_SWAT_HELICOPTER

local function service(list, on)
    for _, d in ipairs(list) do
        EnableDispatchService(d, on)
        BlockDispatchServiceResourceCreation(d, not on)
    end
end

local fakeShared, clearFakeAt = 0, nil

--- (Set before the stars and cleared after them, so nobody reads the one without the other; pd_core shares the level
--- itself every 250 ms.)
local CLEAR_FAKE_MS = 600
local function shareFake(level)
    clearFakeAt = nil
    if level == fakeShared then return end
    fakeShared = level
    LocalPlayer.state:set('pdFakeWanted', level, true)
end

-- ---- the state of this try --------------------------------------------------------------------------------------

local EASIER_MS = { easy = 45000, normal = 60000, hard = 120000 }

local T                              -- this try's, or nil off a run

local function dispatch(on, noHelis)
    T.dispatchOff = not on
    service(GROUND, on)
    service(HELIS, on and not noHelis)
end

local ALARM = 'PRISON_ALARMS'
local function alarm(on)
    if on then
        if IsAlarmPlaying(ALARM) or not PrepareAlarm(ALARM) then return end
        StartAlarm(ALARM, false)
    else
        StopAlarm(ALARM, true)
    end
    SetAmbientZoneState('AZ_COUNTRYSIDE_PRISON_01_ANNOUNCER_GENERAL', not on, true)
    SetAmbientZoneState('AZ_COUNTRYSIDE_PRISON_01_ANNOUNCER_ALARM', on, true)
end

--- Everything as the game has it: the end of the run, or of this try.
local function finish()
    if not T then return end
    if T.alarm then alarm(false) end
    dispatch(true, false)
    ResetWantedLevelDifficulty(PlayerId())
    override(nil)
    shareFake(0)
    T = nil
end

--- The real level: 0 while what the player has is the fake one.
function M.realWanted()
    local level = GetPlayerWantedLevel(PlayerId())
    return T and T.dispatchOff and level == T.fake and 0 or level
end

-- The areas that give a wanted level (their PROCESS_WANTED_BOUNDS, the rule's `bounds`): going in gives it, once each
-- time, unless in the vehicle that belongs there (dressed for it); in one that keeps it, it can't be lost.
local entered = {}                   -- "a" / "b" -> this rule's entry of it has been taken
local enteredRule
local keep = false                   -- in an area whose stars can't be lost, now

local function areaStars(w)
    local b, s = M.ruleBounds(), M.state
    local rule = s and ('%s:%s:%s'):format(s.sid, s.attempt, s.rule)
    if rule ~= enteredRule then enteredRule, entered = rule, {} end
    keep = false
    local ped = PlayerPedId()
    for _, k in ipairs({ 'a', 'b' }) do
        local area = b and b[k]
        if area and (area.stars or area.keep) and not (w and w.suppress) then       -- (no police on the rule: none here either)
            -- (one that moves with something is round where that is now, and gone with it)
            local with = area.follow and M.entity(area.follow[1], area.follow[2])
            local inside = not IsEntityDead(ped) and (not area.follow or with ~= nil)
                           and Mission.inShape(area, GetEntityCoords(ped), with and GetEntityCoords(with) or nil)
            local veh, stars, wanted = GetVehiclePedIsIn(ped, false), area.stars or 0, GetPlayerWantedLevel(PlayerId())
            -- (dressed for it: nobody is given a mission outfit here yet, so everybody counts as wearing theirs)
            local safe = area.safeOutfit ~= nil and not area.safeIn
                         or area.safeIn ~= nil and veh ~= 0 and GetEntityModel(veh) & 0xFFFFFFFF == area.safeIn & 0xFFFFFFFF
            if not inside then
                entered[k] = nil
            elseif not safe and (not entered[k] or area.keep) then
                entered[k] = true
                if wanted < stars then setWanted(stars) end
            end
            if inside and area.keep then keep = true end
        end
    end
end

-- ---- the rule's changes -----------------------------------------------------------------------------------------

--- Their fake level, given or repeated: over real stars it is only drawn, and the police come; else it is the player's
--- level, with nobody sent.
local function showFake(w, new)
    if new ~= 0 and (T.real > 0 or new > 0) then
        dispatch(true, w.noHelis)
        shareFake(0)
        return
    end
    local pid = PlayerId()
    if GetMaxWantedLevel() < T.fake then override(T.fake, held ~= nil and held[2]) end
    if T.fake > 0 then shareFake(T.fake) else clearFakeAt = GetGameTimer() + CLEAR_FAKE_MS end
    SetPlayerWantedLevelNoDrop(pid, T.fake, false)
    SetPlayerWantedLevelNow(pid, false)
    dispatch(false, w.noHelis)
end

--- The stars the rule gives, from what they are; nil when it leaves them alone.
local function given(w, most)
    local new
    if w.force > 0 then new = w.force
    elseif w.set == 0 then new = 0
    elseif w.set > 0 then new = math.max(T.real, w.set)
    elseif w.add > 0 then new = T.real >= w.add and T.real or T.real + w.add       -- (theirs: one who has that many keeps them)
    elseif w.add < 0 then new = T.real + w.add
    else return nil end
    return math.max(0, math.min(new, most))
end

local function police(s, w, key)
    local pid, now = PlayerId(), GetGameTimer()
    local mission = M.mission.police

    -- A death: the stars come back with the player.
    if IsEntityDead(PlayerPedId()) then
        T.dead = true
        return
    end
    if T.dead then
        if IsScreenFadedOut() then return end
        T.dead = false
        if T.kept > 0 and not mission.clearOnDeath and GetPlayerWantedLevel(pid) ~= T.kept then setWanted(T.kept) end
    else
        T.kept = T.dispatchOff and T.fake or T.real
    end

    -- What of the level is real.
    local level, swap = GetPlayerWantedLevel(pid), false
    if level ~= T.real then
        if T.dispatchOff then
            swap = level ~= T.fake
            T.real = swap and level or 0
        else
            swap = level == 0
            T.real = level
        end
    end

    if not w then return end

    -- Long enough at three stars or more: they see worse.
    if T.kept > 2 then
        T.easierAt = T.easierAt or now + (EASIER_MS[s.difficulty] or EASIER_MS.normal)
        if not T.easier and now > T.easierAt then
            T.easier = true
            SetWantedLevelDifficulty(pid, 0.0)
        end
    elseif T.easierAt then
        T.easierAt, T.easier = nil, nil
        ResetWantedLevelDifficulty(pid)
    end

    local mids = s.midpoints and s.midpoints[tostring(s.team)] or {}
    local function met(mid, aggro)
        if aggro and not s.noticed then return false end
        if not mid then return true end
        for _, r in ipairs(mids) do if r == s.rule then return true end end
        return false
    end

    -- The real stars.
    local new = -1
    if T.taken ~= key then
        service(HELIS, not w.noHelis)
        if met(w.atMid, w.aggro) then
            T.at = T.at or now
            local due = now - T.at > w.delay
            if w.suppress then
                if T.real == 0 or due then
                    T.taken, new = key, 0
                    override(0, true)
                    setWanted(0)
                end
            elseif due then
                T.taken = key
                override(mission.max)
                local n = given(w, mission.max)
                if n then
                    new = n
                    setWanted(n)
                    if n > 0 then T.rang = true end
                end
            end
            if T.taken == key then T.at = nil end
        else
            T.at = nil
        end
    end

    -- The fake ones.
    local shown = false
    if T.fakeTaken ~= key then
        local f = w.fake
        if not f and T.fake <= 0 then
            T.fakeTaken = key
        elseif met(f and f.mid, f and f.aggro) then
            T.fakeAt = T.fakeAt or now
            if now - T.fakeAt > w.delay then
                T.fakeTaken, T.fakeAt = key, nil
                T.fake = f and f.level or 0
                if T.fake > 0 then T.rang = true end
                showFake(w, new)
                shown = true
            end
        else
            T.fakeAt = nil
        end
    end
    if not shown and (swap or new ~= -1) and T.fake > 0 then showFake(w, new) end

    if T.rang and mission.alarm then
        T.alarm = true
        alarm(true)
    end
end

-- Every frame: what holds the level up, and no spike strips for who is wanted.
local RESET_NO_SPIKES = 425                      -- PRF_DisableSpikeStripRoadBlocks
CreateThread(function()
    while true do
        if T and not T.watch then
            local pid = PlayerId()
            local level = GetPlayerWantedLevel(pid)
            if keep or T.cantLose then
                Citizen.InvokeNative(0x4669B3ED80F24B4E, pid)          -- SUPPRESS_LOSING_WANTED_LEVEL_IF_HIDDEN_THIS_FRAME
            end
            if level > 0 and T.cantLose or T.dispatchOff and T.fake > 0 then ReportPoliceSpottedPlayer(pid) end
            if level > 0 and T.real > 0 then SetPedResetFlag(PlayerPedId(), RESET_NO_SPIKES, true) end
            Wait(0)
        else
            Wait(200)
        end
    end
end)

CreateThread(function()
    while true do
        local s = M.state
        local on = s and s.phase == 'running' and M.mission
        if not on then
            finish()
            keep = false
            Wait(250)
        else
            local try = ('%s:%s'):format(s.sid, s.attempt)
            if T and T.try ~= try then finish() end
            T = T or { try = try, real = 0, fake = 0, kept = 0 }
            if clearFakeAt and GetGameTimer() > clearFakeAt then shareFake(0) end
            if s.watch then
                -- A watcher (dev: bots alone, client/watch.lua) is no team's player: no stars, and none can come (found
                -- 2026-11-26: the Prison Break finale's team 0 rule 14 gives 5 stars, the watcher counted as team 0's
                -- took them, its "Lose the Cops" held the rule up for good, and the police it drew went for the bot it
                -- rode with)
                if not T.watch then
                    T.watch = true
                    override(0, false)
                    setWanted(0)
                end
                keep = false
            else
                local team = M.mission.teams[s.team + 1]
                local w = s.rule >= 0 and s.rule < team.rules and team.wanted[s.rule + 1] or nil
                T.cantLose = w ~= nil and w.cantLose
                police(s, w, ('%s:%s'):format(s.team, s.rule))
                areaStars(w)
            end
            Wait(200)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if T then finish() else override(nil) end
end)

exports('devPolice', function()
    return { try = T, keep = keep, held = held, fakeShared = fakeShared, wanted = GetPlayerWantedLevel(PlayerId()), max = GetMaxWantedLevel() }
end)
