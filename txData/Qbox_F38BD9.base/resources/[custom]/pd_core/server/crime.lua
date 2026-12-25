-- The one place where crimes are reported to the police (tools/robbery/OVERHAUL.md, section 3). Whatever saw the crime
-- decides when the police hear of it and how bad it is; what the police then do is decided here. For now that is the
-- wanted level (hidden, as always) with the police held back for a while; the police rework (ROADMAP.md, section 2)
-- replaces the inside, and will use where it was, who told them and what was seen, which are only kept until then.
--
--   id = exports.pd_core:reportCrime({
--       kind = 'robbery',
--       coords = vec3(...),          -- where the police should go
--       stars = { [src] = 2 },       -- how bad, per player involved
--       delay = 22,                  -- seconds before the police set off (0: they are on their way already)
--       by = 'alarm',                -- who told them: alarm, clerk, witness, shots, victim
--       seen = { [src] = { masked = true } },
--       id = id,                     -- an earlier report of the same crime, which has got worse
--   })
--
-- A report can't be taken back. Players on a heist run get nothing: a run has its own police.

local KEEP_MS = 30 * 60 * 1000      -- how long a report is remembered
local MAX_STARS = 5

local crimes = {}   -- id -> { kind, coords, by, at, stars = { src -> the most so far }, seen }
local lastId = 0

local function forgetOld(now)
    for id, crime in pairs(crimes) do
        if now - crime.at > KEEP_MS then crimes[id] = nil end
    end
end

local function report(what)
    if type(what) ~= 'table' or type(what.stars) ~= 'table' then error('reportCrime: a table with stars = { [player] = n } is needed', 2) end
    local now = GetGameTimer()
    local id = what.id
    local crime = id and crimes[id]
    if not crime then
        forgetOld(now)
        lastId = lastId + 1
        id = lastId
        crime = { kind = what.kind, by = what.by, stars = {}, seen = {} }
        crimes[id] = crime
    end
    crime.at, crime.coords = now, what.coords or crime.coords
    for src, seen in pairs(what.seen or {}) do crime.seen[src] = seen end

    local delay = math.max(0, tonumber(what.delay) or 0)
    for src, stars in pairs(what.stars) do
        stars = math.floor(math.min(MAX_STARS, tonumber(stars) or 0))
        if stars > 0 and GetPlayerPed(src) ~= 0 and Player(src).state.pdMission == nil then
            crime.stars[src] = math.max(crime.stars[src] or 0, stars)
            TriggerClientEvent('pd_core:client:wanted', src, stars, delay)
        end
    end
    return id
end
exports('reportCrime', report)

-- A player's id is never given to somebody else while the server runs, but what they did is over once they are gone.
AddEventHandler('playerDropped', function()
    local src = source
    for _, crime in pairs(crimes) do crime.stars[src], crime.seen[src] = nil, nil end
end)

--- Dev (server-side callers only, e.g. the dev bridge): the reports still remembered, by id.
exports('devCrimes', function()
    local out = {}
    for id, crime in pairs(crimes) do
        local stars = {}
        for src, n in pairs(crime.stars) do stars[tostring(src)] = n end
        out[tostring(id)] = { kind = crime.kind, by = crime.by, coords = crime.coords, stars = stars, ago = GetGameTimer() - crime.at }
    end
    return out
end)
