-- The props placed about a mission that can be knocked about (Rockstar's dyno props: cones, barriers, gas bottles, crates):
-- shared by the crew, so they are made here. Everything else placed is each game's own (client/scenery.lua).

Scenery = {}

local function make(s, i, d)
    local all, attempt = s.loose, s.attempt or 1
    all[i] = { making = true }
    CreateThread(function()
        local p = Mission.vec(d.pos)
        local e = CreateObjectNoOffset(d.model, p.x, p.y, p.z, true, true, false)
        local t = GetGameTimer()
        while not DoesEntityExist(e) and GetGameTimer() - t < 3000 do Wait(0) end
        if not DoesEntityExist(e) then
            all[i] = { gone = true }
            return s:log('could not make loose prop %d (model %d)', i, d.model)
        end
        -- (the run ended or was started again meanwhile)
        if s.phase == 'closed' or s.loose ~= all or (s.attempt or 1) ~= attempt then return DeleteEntity(e) end
        SetEntityRoutingBucket(e, s.bucket)
        SetEntityOrphanMode(e, 2)
        if d.rot then
            SetEntityRotation(e, d.rot[1] + 0.0, d.rot[2] + 0.0, d.rot[3] + 0.0, 2, true)
        else
            SetEntityHeading(e, d.heading + 0.0)
        end
        if d.frozen then FreezeEntityPosition(e, true) end
        all[i] = { entity = e }
    end)
end

local function due(s, when)
    if not when then return true end
    for _, w in ipairs(when) do if Rules.reached(s, w[3], w[1], w[2]) then return true end end
    return false
end

local function over(s, d, e)
    local g = d.gone
    if not g or not Rules.cleanupDue(s, { cleanupTeam = g.team, cleanupRule = g.rule, cleanup = { mid = g.mid } }) then return false end
    if not g.range or not e then return true end
    for src in pairs(s.members) do
        if #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(e)) <= g.range then return false end
    end
    return true
end

--- Every tick: those whose rule has come are made, those whose rule has gone are taken away.
function Scenery.tick(s)
    local list = s.mission.scenery and s.mission.scenery.loose
    if not list or #list == 0 then return end
    s.loose = s.loose or {}
    for i, d in ipairs(list) do
        local x = s.loose[i]
        if not x then
            if over(s, d) then s.loose[i] = { gone = true } elseif due(s, d.when) then make(s, i, d) end
        elseif x.entity and over(s, d, DoesEntityExist(x.entity) and x.entity or nil) then
            if DoesEntityExist(x.entity) then DeleteEntity(x.entity) end
            s.loose[i] = { gone = true }
        end
    end
end

function Scenery.clear(s)
    for _, x in pairs(s.loose or {}) do
        if x.entity and DoesEntityExist(x.entity) then DeleteEntity(x.entity) end
    end
    s.loose = nil
end
