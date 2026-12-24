-- Ours: the tills of every post, found in the map instead of listed by hand (Joe, 2026-11-28: "most the registers
-- still can't be manually robbed ... make a smart way of knowing. could even use regions"). pd_core's Regions
-- lists the map's till objects in the post's region (Rob.region); the one at the post's till spot is the clerk's,
-- the others can be emptied by hand during a hold-up.
--
-- A till that is opened stands in for the map's: Rockstar's scene till (p_till_01_s, the till with a drawer that
-- mp_am_hold_up's holdup_victim_20s_till opens) is made where the map's till is, and the map's is hidden on every
-- client while it is there (their CREATE_MODEL_HIDE).

local DICT = 'mp_am_hold_up'
local TILL_ANIM = 'holdup_victim_20s_till'
-- The drawer in their till anim: shut until 0.45, out at 0.48, out to the end (measured on screenshots with
-- tools/fivem/snippets/till_drawer_look.lua; the bones of an animated object read 0, so there is no number to read).
-- A scene that is stopped (the clerk's at 0.95, for his hands up) puts the till back as it was made, shut: an open
-- drawer is then held where their anim has it open (Rob.holdDrawer: a scene at DRAWER_HELD that doesn't run).
Rob.DRAWER_FROM, Rob.DRAWER_HELD = 0.44, 0.6
-- Their scene puts the till's root 0.1188 m above the scene's origin (their vTillPos, the anim's initial offset)
-- and makes the till 0.12 m below that (vTillPos - <<0, 0, 0.12>>): its bottom on the scene's origin. A map till
-- of another model is matched by its bottom (prop_till_01's origin is 0.12 m above its bottom, prop_till_03's on it).
local TILL_ROOT = 0.1188
local STAND_IN_ROOM = 0.2   -- a stand-in this near (across) a map till stands in for it

local found = {}        -- post id -> { till, ... }
local scannedAt = {}    -- post id -> when this client last looked

local function modelBottom(model)
    local low = GetModelDimensions(model)
    return low.z
end

-- Till models that stand together within this of each other are one register: the gas stations' LTD counters
-- have the old till (prop_till_01) on top of a card keypad (prop_till_03), 0.38 m apart. Their scene till hides
-- every till model within 0.5 m of it, as their CREATE_SHOP_TILL does (PROP_TILL_01, _02 and _03).
local SAME_REGISTER = 0.5
local PREFER = { [joaat('prop_till_01')] = 1, [joaat('prop_till_02')] = 2, [joaat('prop_till_01_dam')] = 3 }

-- Their scene till is deeper than the salon's slim till (prop_till_03): stood where that one is, its base came out
-- through the reception desk's front panel. Stood in for another model it goes this far back towards the clerk
-- (measured at the salon, 2026-11-29: 0.1 m clears the panel).
local SLIM_BACK = 0.18
local DEEP = { [joaat('prop_till_01')] = true, [joaat('prop_till_01_dam')] = true, [joaat('p_till_01_s')] = true }

local function register(t)
    local h = math.rad(t.heading)
    local back = DEEP[t.model] and 0.0 or SLIM_BACK
    local x, y = t.pos.x + math.sin(h) * back, t.pos.y - math.cos(h) * back
    return {
        key = Rob.tillKey(t.pos), pos = t.pos, heading = t.heading, model = t.model, entity = t.entity,
        -- where the scene till stands (`at`, the map till's height) and where their scene goes (`origin`)
        at = vec3(x, y, t.pos.z),
        origin = vec3(x, y, t.pos.z + modelBottom(t.model) + 0.12 - TILL_ROOT),
        yaw = t.heading - 180.0,
        parts = { { pos = t.pos, model = t.model, entity = t.entity } },
    }
end

-- ---- a till moved so their scene fits (ours) -------------------------------------------------------------------
-- Their scene stands the clerk about 1.1 m behind the till. Where the map stands a till closer than that to a wall
-- (the six barbers': at the back of a glass case, 0.8 m from the wall, 2026-11-29: "she disappeared then came back
-- inside the wall"), the post has a `side` and an `out` (metres to the till's right and out towards the customer,
-- along its counter; never turned: Joe, "rotating the till 90 degrees looks ridiculous"), measured by
-- tools/robbery/scene_fit.py. Every client near the shop hides the map's till and stands a copy of it there (below:
-- the shop looks that way from the start, so nothing jumps when the hold-up starts), and the scene, its scene till
-- and a robber's spot go by the copy.

local copies = {}       -- our moved tills (entity -> post id), left out of the tills of the map

local function move(post, till)
    if till.moved or not (post.side or post.out) then return end
    local h = math.rad(till.heading)
    local side, out = post.side or 0, post.out or 0
    local pos = vec3(till.pos.x + math.cos(h) * side - math.sin(h) * out, till.pos.y + math.sin(h) * side + math.cos(h) * out, till.pos.z)
    local moved = register({ pos = pos, heading = till.heading, model = till.model })
    till.moved = { pos = pos, heading = till.heading, model = till.model }
    till.mapOrigin = till.origin    -- where it would be (tools/robbery/scene_fit.py measures from there)
    till.at, till.origin = moved.at, moved.origin
    for _, part in ipairs(till.parts) do part.keepHidden = not part.copy end
    -- where a robber empties it by hand (Rob.tillSpot)
    post.workTill = vec4(moved.at.x, moved.at.y, post.till.z, till.heading)
end

--- Every till of the post's region, the clerk's first: { key, pos, heading, model, entity, main, origin, yaw,
--- parts }. `origin` / `yaw`: where Rockstar's scene goes for this till (its bottom; facing the clerk's way
--- round). `parts`: every map object of the register (itself included), hidden together.
--- Looked for again every 3 s: what turns up is added, nothing is dropped (right after a teleport the interior is
--- still streaming in, and the first look at gas station 20 found only its far till).
function Rob.tills(post)
    local list = found[post.id]
    local now = GetGameTimer()
    if list and now - (scannedAt[post.id] or 0) < 3000 then return list end
    scannedAt[post.id] = now
    list = list or {}
    local objects = {}
    for _, t in ipairs(Regions.tillsIn(Rob.region(post))) do
        if not copies[t.entity] then objects[#objects + 1] = t end     -- our moved till (below) isn't one of the map's
    end
    table.sort(objects, function(a, b) return (PREFER[a.model] or 9) < (PREFER[b.model] or 9) end)
    local added = false
    for _, t in ipairs(objects) do
        local key = Rob.tillKey(t.pos)
        local home
        for _, till in ipairs(list) do
            if math.sqrt((till.pos.x - t.pos.x) ^ 2 + (till.pos.y - t.pos.y) ^ 2) <= SAME_REGISTER then home = till break end
        end
        if not home then
            list[#list + 1] = register(t)
            added = true
        else
            local known = false
            for _, part in ipairs(home.parts) do
                if Rob.tillKey(part.pos) == key then known = true part.entity = t.entity end
            end
            if not known then
                home.parts[#home.parts + 1] = { pos = t.pos, model = t.model, entity = t.entity }
                -- the till proper turned up after the keypad under it: it is the register
                if (PREFER[t.model] or 9) < (PREFER[home.model] or 9) then
                    local better = register(t)
                    home.key, home.pos, home.heading, home.model, home.entity = better.key, better.pos, better.heading, better.model, better.entity
                    home.at, home.origin, home.yaw = better.at, better.origin, better.yaw
                    home.moved = nil
                end
                added = true
            end
        end
    end
    if added or not found[post.id] then
        -- The clerk's till first: of the tills by his till spot, the nearest.
        local t = post.till
        local function away(till) return math.sqrt((till.pos.x - t.x) ^ 2 + (till.pos.y - t.y) ^ 2) end
        for _, till in ipairs(list) do till.main = Rob.isMainTill(post, till.pos) end
        table.sort(list, function(a, b)
            if a.main ~= b.main then return a.main end
            return away(a) < away(b)
        end)
        for i = 2, #list do list[i].main = false end
    end
    if list[1] and list[1].main then move(post, list[1]) end
    found[post.id] = list
    return list
end

--- The till the clerk empties, if the map has one at this post (the three Ponsonbys have a card terminal).
function Rob.mainTill(post)
    local first = Rob.tills(post)[1]
    return first and first.main and first or nil
end

--- The scene till standing in for this map till, if there is one.
function Rob.standIn(till)
    local o = till.origin
    local entity = GetClosestObjectOfType(o.x, o.y, o.z, STAND_IN_ROOM + 0.3, joaat(Rob.models.till), false, false, false)
    if entity == 0 then return nil end
    local p = GetEntityCoords(entity)
    if math.sqrt((p.x - o.x) ^ 2 + (p.y - o.y) ^ 2) > STAND_IN_ROOM or math.abs(p.z - o.z) > 0.3 then return nil end
    return entity
end

--- Makes the scene till for a map till (networked, so everybody sees it; this client controls it). nil while
--- its model is loading.
function Rob.makeStandIn(till)
    local model = joaat(Rob.models.till)
    if not HasModelLoaded(model) then
        RequestModel(model)
        return nil
    end
    local o = till.origin
    local entity = CreateObject(model, o.x, o.y, o.z, true, true, false)
    SetEntityCoordsNoOffset(entity, o.x, o.y, o.z, false, false, false)
    SetEntityHeading(entity, till.heading + 0.0)
    FreezeEntityPosition(entity, true)
    -- The map's till goes on the same frame. Left to the watcher it went up to a quarter of a second later, and the
    -- two stood in each other meanwhile (Joe, 2026-12-12: "robbing one register glitched visually for a moment").
    Rob.hideTill(till)
    return entity
end

local function drawerScene(till, entity, from, rate)
    if not HasAnimDictLoaded(DICT) then RequestAnimDict(DICT) return false end
    local o = till.origin
    local scene = NetworkCreateSynchronisedScene(o.x, o.y, o.z, 0.0, 0.0, till.yaw + 0.0, 2, true, false, 1.0, from, rate)
    NetworkAddEntityToSynchronisedScene(entity, scene, DICT, TILL_ANIM, 1000.0, -1000.0, 1 | 8 | 128)
    NetworkStartSynchronisedScene(scene)
    return true
end

--- Springs the drawer of a scene till open: their till anim from just before the drawer moves, as a networked
--- scene so every client sees it (Rob.holdDrawer keeps it open once it ends). `entity` must be this client's.
function Rob.openDrawer(till, entity)
    return drawerScene(till, entity, Rob.DRAWER_FROM, 1.0)
end

--- Holds an open drawer open: their till anim at a point where the drawer is out, not running.
function Rob.holdDrawer(till, entity)
    return drawerScene(till, entity, Rob.DRAWER_HELD, 0.0)
end

-- ---- the tills we put where the map has none (the Ponsonbys' desk: `addTill`) -------------------------------------
-- A local object on every client near the shop, as pd_clothing's mask stall table: it is found by Rob.tills like a
-- till of the map (the region looks for any till that isn't networked).

local added = {}    -- post id -> the till object

--- Keeps a till of ours in its shop's interior: an object that isn't in the interior's list isn't drawn from inside
--- it, and ours are made from 40 m off. Asked again only while it isn't in there, five times at most
--- (each time takes it out of view for a frame, see Rob.retain).
local putInside = {}    -- entity -> how often it was put back without it taking
local function keepInside(entity, post)
    local c = post.clerk
    local interior = GetInteriorAtCoords(c.x, c.y, c.z)
    if interior == 0 or not IsInteriorReady(interior) then return end
    if GetInteriorFromEntity(entity) == interior then
        putInside[entity] = nil
        return
    end
    if (putInside[entity] or 0) >= 5 then return end
    putInside[entity] = (putInside[entity] or 0) + 1
    Rob.unretain(entity)
    Rob.retain(entity, post)
end

CreateThread(function()
    while true do
        local pos = GetEntityCoords(PlayerPedId())
        for id, post in pairs(Rob.posts) do
            if post.addTill then
                local near = #(pos - post.till.xyz) < 60.0
                if near and not (added[id] and DoesEntityExist(added[id])) then
                    local model = joaat(post.addTill)
                    RequestModel(model)
                    local deadline = GetGameTimer() + 5000
                    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
                    if HasModelLoaded(model) then
                        local t = post.till
                        local till = CreateObject(model, t.x, t.y, t.z, false, false, false)
                        SetEntityCoordsNoOffset(till, t.x, t.y, t.z, false, false, false)
                        SetEntityHeading(till, t.w + 0.0)
                        FreezeEntityPosition(till, true)
                        SetModelAsNoLongerNeeded(model)
                        added[id] = till
                    end
                elseif not near and added[id] then
                    if DoesEntityExist(added[id]) then DeleteObject(added[id]) end
                    putInside[added[id]] = nil
                    added[id] = nil
                end
                if added[id] and DoesEntityExist(added[id]) then keepInside(added[id], post) end
            end
        end
        Wait(1000)
    end
end)

-- Our moved tills (`side` / `out`, above): a local copy of the map's till on every client within 40 m, and the map's
-- hidden while it is there.
local movedCopy = {}    -- post id -> the copy
local hidden = {}   -- till key -> the till, while hidden here

-- The hide leaves script objects alone: CreateModelHide also hid our copy, 0.3 m along the same counter, so a barber's
-- counter stood empty (Joe, 2026-12-12: "a cash register disappeared"; seen at all six on 2026-12-24).
local function mapHide(till, on)
    for _, part in ipairs(till.parts) do
        if part.keepHidden then
            local p = part.pos
            if on then CreateModelHideExcludingScriptObjects(p.x, p.y, p.z, 0.2, part.model, true)
            else RemoveModelHide(p.x, p.y, p.z, 0.2, part.model, false) end
            if DoesEntityExist(part.entity) then SetEntityVisible(part.entity, not on, false) end
        end
    end
end

CreateThread(function()
    while true do
        local pos = GetEntityCoords(PlayerPedId())
        for id, post in pairs(Rob.posts) do
            if post.side or post.out then
                local near = #(pos - post.till.xyz) < 40.0
                local copy = movedCopy[id]
                if copy and not DoesEntityExist(copy) then      -- gone under us: its handle can be another object's next
                    copies[copy], movedCopy[id], putInside[copy] = nil, nil, nil
                    copy = nil
                    local main = Rob.mainTill(post)
                    if main and main.moved then mapHide(main, false) end    -- hidden again with the next copy
                end
                if near and not copy then
                    local main = Rob.mainTill(post)
                    local t = main and main.moved
                    if t then
                        RequestModel(t.model)
                        local deadline = GetGameTimer() + 5000
                        while not HasModelLoaded(t.model) and GetGameTimer() < deadline do Wait(0) end
                        if HasModelLoaded(t.model) then
                            copy = CreateObject(t.model, t.pos.x, t.pos.y, t.pos.z, false, false, false)
                            SetEntityCoordsNoOffset(copy, t.pos.x, t.pos.y, t.pos.z, false, false, false)
                            SetEntityHeading(copy, t.heading + 0.0)
                            FreezeEntityPosition(copy, true)
                            SetModelAsNoLongerNeeded(t.model)
                            copies[copy], movedCopy[id] = id, copy
                            local part
                            for _, p in ipairs(main.parts) do if p.copy then part = p end end
                            if not part then
                                part = { pos = t.pos, model = t.model, copy = true }
                                main.parts[#main.parts + 1] = part
                            end
                            part.entity = copy
                            mapHide(main, true)
                            -- a scene till standing in for it already (a hold-up on when this client came near)
                            if hidden[main.key] then SetEntityVisible(copy, false, false) end
                        end
                    end
                elseif not near and copy then
                    if DoesEntityExist(copy) then DeleteObject(copy) end
                    copies[copy], movedCopy[id], putInside[copy] = nil, nil, nil
                    local main = Rob.mainTill(post)
                    if main and main.moved then mapHide(main, false) end
                end
                copy = movedCopy[id]
                if copy and DoesEntityExist(copy) then keepInside(copy, post) end
            end
        end
        Wait(1000)
    end
end)

-- ---- every client near a post: the map's till hidden where a scene till stands in for it -----------------------

local function hide(till, on)
    for _, part in ipairs(till.parts) do
        local p = part.pos
        if part.copy then       -- our moved till: a script's object, shown and hidden as itself
            if DoesEntityExist(part.entity) then SetEntityVisible(part.entity, not on, false) end
        elseif on then
            CreateModelHide(p.x, p.y, p.z, 0.2, part.model, true)
            -- a till a script made (the mask stall's) isn't hidden by a model hide
            if DoesEntityExist(part.entity) then SetEntityVisible(part.entity, false, false) end
        elseif not part.keepHidden then       -- the map's till where we moved it from stays hidden
            RemoveModelHide(p.x, p.y, p.z, 0.2, part.model, false)
            if DoesEntityExist(part.entity) then SetEntityVisible(part.entity, true, false) end
        end
    end
    hidden[till.key] = on and till or nil
end

-- A till hidden as its scene till was made stays hidden this long whatever the watcher finds: the scene till isn't on
-- its spot until the scene starts, and at the stores the watcher took that for "no scene till", showed the map's
-- again and left the two in each other for its next 250 ms (33 frames at the Strawberry 24/7, 2026-12-24).
local HELD_MS = 1500
local heldUntil = {}    -- till key -> when the watcher may show it again

--- Hides the map's till now: a scene till was just made in its place.
function Rob.hideTill(till)
    heldUntil[till.key] = GetGameTimer() + HELD_MS
    if not hidden[till.key] then hide(till, true) end
end

-- The other players' games only learn of a scene till when it arrives: looked for every frame while a hold-up is on.
CreateThread(function()
    while true do
        local post = Rob.near()
        local state = post and Rob.state(post)
        if state and state.state ~= 'idle' and state.state ~= 'wary' then
            for _, till in ipairs(Rob.tills(post)) do
                if not hidden[till.key] and Rob.standIn(till) then hide(till, true) end
            end
            Wait(0)
        else
            Wait(100)
        end
    end
end)

--- Called by the post watcher (client/holdup.lua) a few times a second: hides a map till a scene till stands in
--- for, and (on the client that controls it) keeps an open drawer open once nothing animates it.
function Rob.hideStoodIn(post, state)
    local open = state and state.open or {}
    for _, till in ipairs(Rob.tills(post)) do
        local standIn = Rob.standIn(till)
        if standIn and not hidden[till.key] then hide(till, true)
        elseif not standIn and hidden[till.key] and GetGameTimer() > (heldUntil[till.key] or 0) then hide(till, false) end
        if standIn and open[till.main and 'main' or till.key] and NetworkHasControlOfEntity(standIn)
            and not IsEntityPlayingAnim(standIn, DICT, TILL_ANIM, 3) then
            Rob.holdDrawer(till, standIn)
        end
    end
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, till in pairs(hidden) do hide(till, false) end
    for id, copy in pairs(movedCopy) do
        if DoesEntityExist(copy) then DeleteObject(copy) end
        local main = Rob.mainTill(Rob.posts[id])
        if main and main.moved then mapHide(main, false) end
    end
    for _, till in pairs(added) do if DoesEntityExist(till) then DeleteObject(till) end end
end)

exports('devTills', function()
    local post = Rob.near()
    if not post then return false end
    local out = {}
    for _, t in ipairs(Rob.tills(post)) do
        out[#out + 1] = { key = t.key, main = t.main, heading = t.heading, model = t.model, standIn = Rob.standIn(t) ~= nil,
            hidden = hidden[t.key] ~= nil, origin = t.origin, mapOrigin = t.mapOrigin, parts = #t.parts }
    end
    return { post = post.id, tills = out }
end)
