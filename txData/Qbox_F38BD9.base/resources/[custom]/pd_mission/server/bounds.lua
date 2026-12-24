-- The mission area, as Rockstar's PROCESS_MISSION_BOUNDS: a rule can have an area its players have to stay in, or have
-- to be out of, by a countdown (the rule's `bounds` in the mission data, tools/heist/build.py), and no run goes beyond
-- the edge of the map. The server keeps the clock and fails the run when it is up; the player's own game is told, and
-- shows the countdown, the message and the way back (client/bounds.lua). Bots are left out: they go where the rules
-- send them, and one lost on the way would fail its players' run.

Bounds = {}

local MAP = { x = 7000.0, south = -7000.0, north = 8000.0, top = 2000.0, ms = 10000 }        -- (their map bounds)
local FOLLOW_MS = 1000               -- an area that moves with something: how often its middle is sent
local SCENE = Mission.LOGIC.SCRIPTED_CUTSCENE

local function offTheMap(p)
    return math.abs(p.x) > MAP.x or p.y < MAP.south or p.y > MAP.north or p.z > MAP.top
end

--- Is the team watching a cutscene now?
local function inScene(s, team)
    for _, ob in ipairs(Rules.objectivesFor(s, team)) do
        if ob.logic == SCENE then return true end
    end
    return false
end

--- Where the middle of an area is that moves with something (nil: that is gone, and the area with it), or false.
local function moving(s, area)
    if not area.follow then return false end
    local e = s:entity(area.follow[1], area.follow[2])
    return e and DoesEntityExist(e) and GetEntityCoords(e) or nil
end

--- Which areas a player is on the wrong side of: { a = 'play' | 'leave', b =, map = }, with their middles.
local function wrongSides(s, bd, b, p)
    local wrong, at, back = {}, {}, false
    for _, key in ipairs({ 'a', 'b' }) do
        local area = b and b[key]
        local centre = area and area.kind and moving(s, area)
        if centre ~= nil and area and area.kind then
            local inside = Mission.inShape(area, p, centre or nil)
            if area.kind == 'play' then
                if inside then bd.been[key], back = true, true
                elseif bd.been[key] or area.now then wrong[key] = 'play' end
            elseif inside then
                wrong[key] = 'leave'
            end
            at[key] = centre or nil
        end
    end
    if back then wrong = {} end                        -- (inside one area to stay in, the other doesn't count: theirs)
    if offTheMap(p) then wrong.map = 'play' end
    return wrong, at
end

--- Every tick of the rules. True when it failed the run.
function Bounds.tick(s)
    s.bounds = s.bounds or {}
    local now = GetGameTimer()
    for src, info in pairs(s.members) do
        local t, r, bd = info.team, s.rule[info.team] or -1, s.bounds[src]
        local key = ('%d:%d:%d'):format(s.attempt or 1, t, r)
        if not bd or bd.key ~= key then
            -- (on the way back when the rule changed: the countdown on their screen goes, and starts over if still out)
            bd = { key = key, been = {}, since = {}, told = bd and bd.told }
            s.bounds[src] = bd
        end
        local ped = GetPlayerPed(src)
        local wrong, at = {}, {}
        if not info.watch and not info.dead and ped ~= 0 and GetEntityHealth(ped) > 0 and r >= 0 and r < Mission.MAX_RULES and not inScene(s, t) then
            local b = s.mission.teams[t + 1].bounds[r + 1]
            wrong, at = wrongSides(s, bd, b, GetEntityCoords(ped))
            for _, k in ipairs({ 'a', 'b', 'map' }) do
                if wrong[k] then
                    local ms = k == 'map' and MAP.ms or b[k].ms or -1
                    bd.since[k] = bd.since[k] or now
                    if ms >= 0 and now - bd.since[k] > ms then
                        s:log('team %d rule %d: %s was %s for %d ms (%s)', t, r, s:actorName(src),
                              wrong[k] == 'leave' and 'in an area to leave' or 'out of the area', ms, k)
                        s.bounds = nil
                        Rules.fail(s, t, wrong[k] == 'leave' and 'LLVELOC' or 'LOOB')
                        return true
                    end
                else
                    bd.since[k] = nil
                end
            end
        else
            bd.since = {}
        end
        local which = wrong.a and 'a' or wrong.b and 'b' or wrong.map and 'map' or nil
        local told = which and ('%s %s %d'):format(key, which, bd.since[which])
        if told ~= bd.told or which and at[which] and now - (bd.sentAt or 0) > FOLLOW_MS then
            bd.told, bd.sentAt = told, now
            local ms = which and (which == 'map' and MAP.ms or s.mission.teams[t + 1].bounds[r + 1][which].ms or -1)
            local c = which and at[which]
            TriggerClientEvent('pd_mission:client:bounds', src, s.id, which and {
                which = which, side = wrong[which], rule = r, left = ms >= 0 and ms - (now - bd.since[which]) or nil, at = c and { c.x, c.y, c.z } } or nil)
        end
    end
    return false
end
