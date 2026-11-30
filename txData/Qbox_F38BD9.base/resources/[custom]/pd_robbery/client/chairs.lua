-- Ours: a chair where their scene starts the clerk is pushed out of the way as he gets there. Bob Mulét's
-- reception desk has an office chair (v_corp_offchair) 0.15 m from that spot: the hairdresser's walk stopped 0.4 m
-- short against it and their scene then put her there in one frame (2026-11-30). As the clerk comes within reach of
-- the spot, every client near the shop slides its own copy of the chair (a map object: each client has its own, and
-- each moves it the same way) 0.75 m clear, to the first side with floor and nothing in the way; it goes back when the
-- shop is put back (nobody is near then).

local DICT, SCENE_ANIM = 'mp_am_hold_up', 'holdup_victim_20s'
local IN_THE_WAY = 0.55     -- a chair this near the spot (across) is in the way
local PUSH_FROM = 1.1       -- the clerk this near the spot pushes it
local CLEAR = 0.75          -- how far from the spot it goes
local SLIDE_MS = 700

local pushed = {}   -- post id -> { { entity, from, heading } }

local function flat(v) return vec3(v.x, v.y, 0.0) end

local function sceneStart(post)
    local at = Rob.placement(post)
    if not at then return nil end
    if not HasAnimDictLoaded(DICT) then RequestAnimDict(DICT) return nil end
    return GetAnimInitialOffsetPosition(DICT, SCENE_ANIM, at.x, at.y, at.z, 0.0, 0.0, at.w, 0.0, 2), at
end

local function chairsAt(start)
    local out = {}
    for _, o in ipairs(GetGamePool('CObject')) do
        if not NetworkGetEntityIsNetworked(o) then
            local c = GetEntityCoords(o)
            if #(flat(c) - flat(start)) < IN_THE_WAY and math.abs(c.z - (start.z - 1.0)) < 1.0 then
                local name = (GetEntityArchetypeName(o) or ''):lower()
                if name:find('chair', 1, true) or name:find('stool', 1, true) then out[#out + 1] = o end
            end
        end
    end
    return out
end

--- Where the chair goes: CLEAR from the spot, away from the till first, then to the sides; floor under it at its own
--- height and nothing between.
local function freeSpot(chair, start, at)
    local c = GetEntityCoords(chair)
    local low = GetModelDimensions(GetEntityModel(chair))
    local base = c.z + low.z
    local away = flat(start) - flat(vec3(at.x, at.y, 0.0))
    if #away < 0.01 then return nil end
    away = away / #away
    for _, deg in ipairs({ 0, 90, -90, 45, -45, 135, -135 }) do
        local r = math.rad(deg)
        local d = vec3(away.x * math.cos(r) - away.y * math.sin(r), away.x * math.sin(r) + away.y * math.cos(r), 0.0)
        local to = vec3(start.x + d.x * CLEAR, start.y + d.y * CLEAR, c.z)
        local ray = StartExpensiveSynchronousShapeTestLosProbe(c.x, c.y, base + 0.3, to.x, to.y, base + 0.3, 1 | 16, chair, 7)
        local _, blocked = GetShapeTestResult(ray)
        local floorRay = StartExpensiveSynchronousShapeTestLosProbe(to.x, to.y, base + 0.4, to.x, to.y, base - 0.4, 1 | 16, chair, 7)
        local _, hasFloor, floorAt = GetShapeTestResult(floorRay)
        if blocked ~= 1 and hasFloor == 1 and math.abs(floorAt.z - base) < 0.12 then return to end
    end
    return nil
end

local function slide(entity, from, to)
    CreateThread(function()
        local t0 = GetGameTimer()
        while DoesEntityExist(entity) do
            local k = math.min((GetGameTimer() - t0) / SLIDE_MS, 1.0)
            local e = 1.0 - (1.0 - k) * (1.0 - k)      -- eased out: a shove that slows down
            SetEntityCoordsNoOffset(entity, from.x + (to.x - from.x) * e, from.y + (to.y - from.y) * e, from.z, false, false, false)
            if k >= 1.0 then return end
            Wait(0)
        end
    end)
end

local BUSY = { emptying = true, handsup = true, flee = true, attack = true, dead = true }

CreateThread(function()
    while true do
        local post, clerk = Rob.near()
        if post and pushed[post.id] and Rob.state(post).state == 'idle' then
            for _, p in ipairs(pushed[post.id]) do
                if DoesEntityExist(p.entity) then
                    SetEntityCoordsNoOffset(p.entity, p.from.x, p.from.y, p.from.z, false, false, false)
                    SetEntityHeading(p.entity, p.heading)
                end
            end
            pushed[post.id] = nil
        elseif post and clerk and not pushed[post.id] and not Rob.hasScene(post) and BUSY[Rob.state(post).state] then
            local start, at = sceneStart(post)
            if start and #(flat(GetEntityCoords(clerk)) - flat(start)) < PUSH_FROM then
                local list = {}
                for _, chair in ipairs(chairsAt(start)) do
                    local to = freeSpot(chair, start, at)
                    if to then
                        local from = GetEntityCoords(chair)
                        list[#list + 1] = { entity = chair, from = from, heading = GetEntityHeading(chair) }
                        slide(chair, from, to)
                    end
                end
                pushed[post.id] = list
            end
        end
        Wait(post and 50 or 1000)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, list in pairs(pushed) do
        for _, p in ipairs(list) do
            if DoesEntityExist(p.entity) then
                SetEntityCoordsNoOffset(p.entity, p.from.x, p.from.y, p.from.z, false, false, false)
                SetEntityHeading(p.entity, p.heading)
            end
        end
    end
end)

-- Dev: what this file sees at the near post (tools: the salon's chair).
exports('devChairs', function()
    local post, clerk = Rob.near()
    if not post then return false end
    local start, at = sceneStart(post)
    local out = { post = post.id, state = Rob.state(post).state, pushed = pushed[post.id] and #pushed[post.id] or nil,
        hasScene = Rob.hasScene(post), clerk = clerk ~= nil }
    if start then
        out.start = { start.x, start.y, start.z }
        out.clerkAway = clerk and #(flat(GetEntityCoords(clerk)) - flat(start)) or nil
        local chairs = chairsAt(start)
        out.chairs = #chairs
        for i, chair in ipairs(chairs) do
            local to = freeSpot(chair, start, at)
            out['to' .. i] = to and { to.x, to.y } or false
        end
    end
    return out
end)
