-- What the map and the world show of the rules, as Rockstar's mission controller has it: a blip for each thing the
-- current rule is about, the delivery blip, the enemies' own blips, the dummy blips, the GPS route, and the markers at
-- locations and drop-offs. Which of them show, and how they look, comes with the mission (tools/heist/build.py: `blip`
-- of a ped, vehicle or object, `look` of a location, `dropLook` / `dropGps` of a rule, `dummyBlips`).

local L, MAX = Mission.LOGIC, Mission.MAX_RULES
local RED, GREEN, BLUE, YELLOW, BLUEDARK = 1, 2, 3, 5, 54
local SPRITE_PED, SPRITE_HELI, SPRITE_ENEMY_HELI = 270, 422, 353
local PRIORITY_HIGHEST, PRIORITY_OVER_CENTRE = 9, 13
local HUD_YELLOW, HUD_FRIENDLY = 12, 118
local MARKER_RANGE = 400.0
local FADE_PER_MS = 255 * 3.5 / 1000                 -- their locates fade in and out in about 0.3 s
local DEFAULT_NOTICE = 100.0
local DUFFEL = joaat('prop_cs_duffel_01')

-- (iRuleBitset, iRuleBitsetThree)
local HIDE_DROP_MARKER, TRACKIFY, HIDE_GPS_ON_SECONDARY = 25, 17, 27
local SEPARATE_VEHICLES, OVERRIDE_COLLECTION_TEXT, IGNORE_GPS_BLOCKING, STANDARD_MARKER, BLIP_AFTER_DELIVERY = 3, 5, 17, 26, 27
-- (a dummy blip's own)
local FROM_MIDPOINT, NOT_IN_VEHICLE, WITH_ROUTE = 4, 5, 6

local blips = {}                    -- key -> what it was made with, and its blip
local markers = {}                  -- key -> the marker, its alpha, and whether it is still wanted
local ai = {}                       -- ped index -> the ped the game blips by itself for us
local fought = {}                   -- ped index -> its own blip has shown (it has been in a fight)
local enemies = {}                  -- ped entity -> told to the game as an enemy
local names = {}                    -- key -> the last name a rule gave it (a thing keeps it over rules without one)
local gpsIgnored = false
local attempt                       -- the try (a retry is the same run) that `fought`, `enemies` and `names` are of

local function bit(n, b) return (n or 0) >> b & 1 == 1 end

RegisterNetEvent('pd_mission:client:where', function(sid, far)
    if M.state and M.state.sid == sid then M.where = far end
end)

-- ---- the moment, for the blips, the markers and the text ---------------------------------------------------------

local function midpoint(s, team, r)
    for _, v in ipairs(s.midpoints and s.midpoints[tostring(team)] or {}) do
        if v == r then return true end
    end
    return false
end

--- A crew member's ped here: a player by server id, a bot by its negative one.
local function actorPed(id)
    if id < 0 then return M.botPed(id) end
    local p = GetPlayerFromServerId(id)
    return p ~= -1 and GetPlayerPed(p) or nil
end

--- Is the crew losing the cops now (their CURRENT_OBJECTIVE_LOSE_COPS)? 'me' when it is the local player who is
--- wanted, 'team' when it is somebody else. While something is still to be collected, only once all of it is held.
local function losing(c)
    local w = c.team.wanted and c.team.wanted[c.r + 1]
    if not w or not w.lose then return nil end
    local mine = (LocalPlayer.state.pdWanted or 0) > 0
    if c.collecting and not bit(c.bits3, OVERRIDE_COLLECTION_TEXT) then
        if not (mine and (w.team or w.coop) and c.held >= c.wants) then return nil end
    elseif not c.collecting and w.atMid and not c.mid then
        return nil
    end
    if mine then return 'me' end
    return c.s.loseCops and 'team' or nil
end

--- What the local player is doing about the current rule, or nil while there is none:
--- carry (they have one of the things to deliver, or sit in it), with (they ride with who has), held / wants (how many of
--- them somebody has), waits (their vehicle waits for the rest to get in), enough (as many held as have to be), lose
--- (losing the cops), blocked (theirs takes every blip and marker of the rule away meanwhile).
function M.context()
    local s, m = M.state, M.mission
    if not s or s.phase ~= 'running' or not m then return nil end
    local team = m.teams[s.team + 1]
    if not team or not s.rule or s.rule < 0 or s.rule >= team.rules then return nil end
    local ped = PlayerPedId()
    local c = { s = s, m = m, t = s.team, r = s.rule, team = team, me = M.serverId(), ped = ped, at = GetEntityCoords(ped),
                veh = GetVehiclePedIsIn(ped, false), bits = team.ruleBits[s.rule + 1], bits3 = team.ruleBits3[s.rule + 1],
                mid = midpoint(s, s.team, s.rule), wants = 0, held = 0, crew = 0, name = team.blipName[s.rule + 1] }
    for _ in pairs(s.crew or {}) do c.crew = c.crew + 1 end
    for _ in pairs(s.bots or {}) do c.crew = c.crew + 1 end
    for _, ob in ipairs(s.objectives or {}) do
        if not ob.done and (ob.logic == L.GET_AND_DELIVER or (ob.logic == L.GO_TO and ob.kind == 'vehicles')) then
            c.wants = c.wants + 1
            if ob.logic == L.GET_AND_DELIVER then c.deliver = ob.kind end
            local h = s.held and s.held[ob.kind .. ob.i]
            if h then
                -- Theirs (SHOULD_VEHICLE_COUNT_AS_HELD_FOR_TEAM): one still waiting for the crew isn't held yet, so whoever
                -- is missing is told to get in; nor is one that only has to be got into.
                if ob.logic == L.GET_AND_DELIVER and not h.waits then c.held = c.held + 1 end
                for _, id in ipairs(h.who) do
                    if id == c.me then
                        c.carry, c.waits = true, c.waits or h.waits
                    elseif c.veh ~= 0 and ob.kind ~= 'vehicles' then
                        local p = actorPed(id)
                        local thing = ob.kind == 'peds' and M.entity('peds', ob.i)
                        if p and GetVehiclePedIsIn(p, false) == c.veh or thing and GetVehiclePedIsIn(thing, false) == c.veh then c.with = true end
                    end
                end
            end
        end
    end
    local needed = math.min(team.needed and team.needed[c.r + 1] or 1, c.wants)
    c.enough = needed <= 1 or c.held >= needed
    c.collecting = c.deliver ~= nil and not c.carry
    c.lose = losing(c)
    c.bounds = M.bounds                               -- on the wrong side of the mission area (client/bounds.lua)
    c.chased = s.chase ~= nil and s.chase.lose == true          -- nothing goes on until the gang after them is gone
    c.blocked = c.bounds ~= nil or c.chased or c.lose ~= nil and not (c.collecting and bit(c.bits3, OVERRIDE_COLLECTION_TEXT))
    return c
end

--- Where a thing of the mission is: its entity, or where the server says it is while it is too far off for this game to
--- have it, or (before either is known) where it was placed.
local function placeOf(kind, i, d)
    local e = M.entity(kind, i)
    if e then return e, GetEntityCoords(e) end
    local w = M.where and M.where[kind .. i]
    return nil, w and Mission.vec(w) or Mission.vec(d.pos), w ~= nil
end

M.placeOf = placeOf

--- Is it blipped on this rule whatever its own objective is (their iBlipOverrideStartRule / EndRule)?
local function inRules(c, b)
    local w = b.rules and b.rules[c.t + 1]
    if not w then return false end
    local from, to = w[1], w[2]
    if from ~= -1 and (c.r < from or c.r == from and bit(b.fromMid, c.t) and not c.mid) then return false end
    return to == -1 or c.r < to or c.r == to and not (bit(b.toMid, c.t) and c.mid)
end

local function inLocation(c, d) return Mission.inShape(d, c.at) end
M.inLocation = inLocation

--- As far in as a go-to asks of this player: at one with a second, smaller ring (the Pacific Standard's bank doors) that
--- is within it. Theirs: the text and the marker still send them on in till then, only after that they wait for the rest.
local function arrivedAt(c, d)
    return inLocation(c, d) and (not d.second or #(c.at - Mission.vec(d.pos)) <= d.second)
end
M.arrivedAt = arrivedAt

--- In the vehicle the location wants its team in (none for most)?
local function inNeeded(c, d)
    local model = d.look.vehicle and d.look.vehicle[c.t + 1] or 0
    return model == 0 or c.veh ~= 0 and GetEntityModel(c.veh) == model
end
M.inNeededVehicle = inNeeded

-- ---- which blips -------------------------------------------------------------------------------------------------

local function named(key, name)
    if name and name ~= '' then names[key] = name end
    return names[key]
end

local function locationBlips(c, want)
    for _, ob in ipairs(c.s.objectives or {}) do
        if ob.kind == 'locations' and not ob.done and not c.blocked then
            local d, key = c.m.locations[ob.i + 1], 'locations' .. ob.i
            local look = d.look
            if ob.places then                        -- the heist apartment: the leader's front doors
                for n, at in ipairs(ob.places) do
                    want[key .. '_' .. n] = { pos = Mission.vec(at), colour = YELLOW, route = 2, priority = PRIORITY_HIGHEST, name = named(key, c.name) }
                end
            elseif not look.off and inNeeded(c, d) then
                local pos, inside = Mission.vec(d.pos), (ob.logic == L.GO_TO and arrivedAt or inLocation)(c, d)
                local cut = look.cut or 0
                local away = ob.logic ~= L.LEAVE_LOCATION and cut >= 0 and #(c.at - pos) > cut
                if not (inside and (look.offInside or ob.logic == L.GO_TO)) then
                    want[key] = { pos = pos, colour = look.colour or YELLOW, route = away and 2 or nil, priority = PRIORITY_HIGHEST, name = named(key, c.name) }
                end
                if ob.logic == L.CAPTURE and not look.noArea then
                    want[key .. '_area'] = { pos = pos, radius = (d.radius or 3.0) + 0.0, colour = look.colour or YELLOW, alpha = 150 }
                end
            end
        end
    end
end

local function vehicleBlips(c, want, blipped)
    local rule = {}
    for _, ob in ipairs(c.s.objectives or {}) do
        if ob.kind == 'vehicles' then rule[ob.i] = ob end
    end
    for n, d in ipairs(c.m.vehicles) do
        local i, b = n - 1, d.blip
        local ob = rule[i]
        local forced = inRules(c, b)
        if (ob or forced) and c.s.net.vehicles[tostring(i)] then
            local e, pos, told = placeOf('vehicles', i, d)
            local h = c.s.held and c.s.held['vehicles' .. i]
            local colour
            if ob and not c.blocked and not b.off and not bit(c.bits, TRACKIFY) and (not ob.done or bit(c.bits3, BLIP_AFTER_DELIVERY))
               and not (bit(c.bits3, SEPARATE_VEHICLES) and h) then
                colour = ob.logic == L.KILL and RED or BLUEDARK
            elseif forced and (e or told) then
                colour = BLUEDARK
            end
            if e and (c.veh == e or not IsVehicleDriveable(e, false)) then colour = nil end
            if b.range and #(c.at - pos) > b.range then colour = nil end
            if colour then
                want['vehicles' .. i] = { e = e, pos = pos, colour = b.colour or colour, sprite = b.sprite, scale = b.scale or 1.2, height = b.height,
                                          route = b.route and 3 or nil, second = h ~= nil, name = named('vehicles' .. i, ob and c.name) }
                if e then blipped[e] = true end
            end
        end
    end
end

--- A ped's own blip (their biPedBlip), or nil: red for one to kill, blue for one to reach or bring, and for the rules the
--- mission blips it on anyway blue for a friend and red for an enemy.
local function pedColour(c, i, d, ob, dist)
    local b = d.blip
    if b.ai or (b.near and b.notice and dist > b.notice) or (b.range and dist > b.range) or (b.combat and not fought[i]) then return nil end
    if b.cop and (LocalPlayer.state.pdWanted or 0) > 0 then return nil end      -- (the game blips the police itself then)
    if ob and not ob.done and not c.blocked and (not b.off or ob.logic == L.CROWD_CONTROL) then
        return ob.logic == L.KILL and RED or BLUE
    end
    if inRules(c, b) then return (d.relation[c.t + 1] or 2) >= 2 and BLUE or RED end
    local chain = d.chain[c.t + 1]
    if b.follow and chain and chain[1] and c.r >= chain[1][1] and c.r <= chain[#chain][1] then return BLUE end
end

local function dropAi(i)
    local ped = ai[i]
    if ped and DoesEntityExist(ped) then SetPedHasAiBlip(ped, false) end
    ai[i] = nil
end

--- The game's own enemy blips: up while the ped is in a fight or within its notice range, and gone again after (or up
--- all the time for one the rule is about).
local function aiBlip(c, i, d, ped, wanted, blipped)
    local b, veh = d.blip, GetVehiclePedIsIn(ped, false)
    local on = (d.relation[c.t + 1] or 2) < 2 and (not b.off or wanted) and not b.noAi
               and not (b.cop and (LocalPlayer.state.pdWanted or 0) > 0) and (b.ai or veh == 0 or not blipped[veh])
    if ai[i] and (not on or ai[i] ~= ped) then dropAi(i) end
    if not on then return end
    if not ai[i] then
        ai[i] = ped
        SetPedHasAiBlip(ped, true)
        SetPedAiBlipGangId(ped, -1)
        SetPedAiBlipNoticeRange(ped, (b.notice or DEFAULT_NOTICE) + 0.0)
    end
    SetPedAiBlipForcedOn(ped, wanted and (not b.combat or fought[i] == true))
    SetPedAiBlipHasCone(ped, b.cone == true and not Entity(ped).state.pdAggro)
    for _, blip in ipairs({ GetAiBlip_2(ped), GetAiBlip(ped) }) do
        if blip and blip ~= 0 and DoesBlipExist(blip) then
            fought[i] = true
            SetBlipPriority(blip, PRIORITY_HIGHEST)
        end
    end
end

local function pedBlips(c, want, blipped)
    local rule = {}
    for _, ob in ipairs(c.s.objectives or {}) do
        if ob.kind == 'peds' then rule[ob.i] = ob end
    end
    for n, d in ipairs(c.m.peds) do
        local i, b, ob = n - 1, d.blip, rule[n - 1]
        local e, pos, told
        if c.s.net.peds[tostring(i)] then e, pos, told = placeOf('peds', i, d) end
        local alive = pos and not (e and IsPedDeadOrDying(e, true))
        local colour = alive and (e or told or ob) and pedColour(c, i, d, ob, #(c.at - pos))
        if colour then
            dropAi(i)
            local veh = e and GetVehiclePedIsIn(e, false) or 0
            local sprite = SPRITE_PED
            if b.solid or veh ~= 0 and not ob then
                local bag = veh ~= 0 and Entity(veh).state.pdMission
                local v = bag and bag.kind == 'vehicles' and c.m.vehicles[bag.i + 1]
                sprite = v and v.blip.sprite or nil
                if sprite == SPRITE_HELI and colour == RED then sprite = SPRITE_ENEMY_HELI end
            end
            local scale = b.scale or colour == BLUE and 1.0 or (sprite == SPRITE_PED or not sprite) and 0.85 or 1.0
            want['peds' .. i] = { e = e, pos = pos, colour = b.colour or colour, sprite = sprite, scale = scale, height = b.height, priority = PRIORITY_HIGHEST,
                                  alpha = veh ~= 0 and (veh == c.veh or blipped[veh]) and 0 or 255,
                                  cone = b.cone == true and e ~= nil and not Entity(e).state.pdAggro,
                                  name = named('peds' .. i, ob and c.name) or 'Enemy' }
            if want['peds' .. i].name == 'Enemy' and colour == BLUE then want['peds' .. i].name = nil end
        elseif e and alive then
            aiBlip(c, i, d, e, ob ~= nil and not ob.done or inRules(c, b), blipped)
        else
            dropAi(i)
        end
        if e and alive and not enemies[e] and (d.relation[c.t + 1] or 2) < 2 then
            enemies[e] = true
            SetPedAsEnemy(e, true)
        end
    end
end

local function objectBlips(c, want)
    for _, ob in ipairs(c.s.objectives or {}) do
        local d = ob.kind == 'objects' and c.m.objects[ob.i + 1]
        if d and not ob.done and not d.blip.off and not c.blocked then
            local b, by = d.blip, c.s.carried and c.s.carried[tostring(ob.i)]
            if by ~= c.me then
                local e, pos = placeOf('objects', ob.i, d)
                local duffel = e and GetEntityModel(e) == DUFFEL
                if by then                               -- carried: it lies hidden where it was picked up, so its carrier is blipped
                    local ped, far = actorPed(by), M.where and M.where['objects' .. ob.i]
                    if ped and DoesEntityExist(ped) then e, pos = ped, GetEntityCoords(ped)
                    elseif far then e, pos = nil, Mission.vec(far) end
                end
                want['objects' .. ob.i] = { e = e, pos = pos, colour = b.colour or ob.logic == L.KILL and RED or GREEN, scale = b.scale or 0.8,
                                            height = b.height, route = b.route and not by and 3 or nil, second = by ~= nil,
                                            flash = by ~= nil and not duffel, name = named('objects' .. ob.i, c.name) }
            end
        end
    end
end

--- Where the current drop-off is, one or more places (a leader's garages).
local function dropPlaces(c)
    local drop = c.s.drop
    if not drop then return {} end
    if drop.garages then
        local out = {}
        for n, g in ipairs(drop.garages) do out[n] = Mission.vec(g) end
        return out
    end
    if drop.type == Mission.DROP.AREA and drop.pos and drop.pos2 then return { (Mission.vec(drop.pos) + Mission.vec(drop.pos2)) / 2 } end
    return drop.pos and { Mission.vec(drop.pos) } or {}
end

-- Garages whose door faces the wrong way for a route straight to it: the route goes by a point first, and ends a bit
-- further off (their two buildings, MP_PROPERTY_BUILDING_2 and _4).
local GARAGE_VIA = { [2] = { at = vec3(-251.3913, -1006.3646, 28.0086), near = 35 }, [4] = { at = vec3(-914.8209, -486.2174, 35.5672), near = 45 } }

local function deliveryBlip(c, want)
    local drop = c.s.drop
    if not c.deliver or c.blocked or not drop or c.waits then return end
    local mine = c.carry or c.with
    if not mine and c.held < c.wants then return end
    local gps = c.team.dropGps[c.r + 1]
    local function route(pos, near)
        local stop = gps == 0 and near or gps
        if not mine or gps < 0 or stop > 0 and #(c.at - pos) <= stop then return nil end
        if bit(c.bits, HIDE_GPS_ON_SECONDARY) and c.held >= c.wants and c.veh ~= 0 and GetPedInVehicleSeat(c.veh, -1) ~= c.ped then return nil end
        return 1
    end
    if drop.type == Mission.DROP.VEHICLE then
        if not drop.vehicle or drop.vehicle < 0 then return end
        local d = c.m.vehicles[drop.vehicle + 1]
        local e, pos = placeOf('vehicles', drop.vehicle, d)
        want['vehicles' .. drop.vehicle] = nil
        if e and e == c.veh then return end
        want.drop = { e = e, pos = pos, colour = BLUEDARK, sprite = d.blip.sprite, scale = 1.2, priority = PRIORITY_OVER_CENTRE, height = true, route = route(pos),
                      alpha = mine and 255 or 150 }
        return
    end
    for n, pos in ipairs(dropPlaces(c)) do
        local via = drop.garages and GARAGE_VIA[drop.garages[n][4] or 0] or nil
        want['drop' .. n] = { pos = pos, colour = YELLOW, priority = PRIORITY_OVER_CENTRE, height = true, route = route(pos, via and via.near), via = via and via.at,
                              alpha = mine and 255 or 150 }
    end
end

local function dummyBlips(c, want)
    for n, d in ipairs(c.m.dummyBlips or {}) do
        local now = tonumber(c.s.rules and c.s.rules[tostring(d.team)] or -1)
        if bit(d.bits, c.t) and (d.rule == -2 or d.rule == now) and now < MAX
           and (not bit(d.bits, FROM_MIDPOINT) or midpoint(c.s, d.team, now)) and not (bit(d.bits, NOT_IN_VEHICLE) and c.veh ~= 0) then
            local pos = Mission.vec(d.home and c.s.home or d.pos)
            want['dummy' .. n] = { pos = pos, colour = d.colour, scale = d.scale, priority = PRIORITY_HIGHEST, route = bit(d.bits, WITH_ROUTE) and 4 or nil,
                                   name = d.name ~= '' and d.name or nil }
        end
    end
end

local HUD_ROUTE = 156               -- HUD_COLOUR_OBJECTIVE_ROUTE
local multiRoute                    -- the route by way of a point that is on the map

--- Only one route at a time: the delivery's first, then a location's, then the rest; the nearest of several, kept until
--- another is clearly nearer.
local function oneRoute(c, want)
    local best, bestRank, bestD
    for key, w in pairs(want) do
        if w.route then
            local dist = #(w.pos - c.at) * (blips[key] and blips[key].routed and 0.7 or 1.0)
            if not best or w.route < bestRank or w.route == bestRank and dist < bestD then best, bestRank, bestD = key, w.route, dist end
        end
    end
    for key, w in pairs(want) do
        w.multi = key == best and w.via ~= nil
        w.routed = key == best and not w.multi
    end
    local via = best and want[best].multi and want[best] or nil
    local at = via and ('%s %.1f %.1f'):format(best, via.pos.x, via.pos.y) or nil
    if at ~= multiRoute then
        if multiRoute then
            ClearGpsMultiRoute()
            SetGpsMultiRouteRender(false)
        end
        multiRoute = at
        if via then
            StartGpsMultiRoute(HUD_ROUTE, true, false)
            AddPointToGpsMultiRoute(via.via.x, via.via.y, via.via.z)
            AddPointToGpsMultiRoute(via.pos.x, via.pos.y, via.pos.z)
            SetGpsMultiRouteRender(true)
        end
    end
end

--- Where Quick GPS leads (their HINT_CAM_AND_QUICK_GPS_PROCESSING): the drop-off once it is on the map, else the
--- nearest thing of the rule that is. The focus camera (client/focus.lua) turns to the same; neither on a rule that
--- turns both off.
local function quickGps(c, want)
    if c.team.noFocus[c.r + 1] then return nil end
    local best, bestD, bestKey
    local function try(key)
        local w = want[key]
        local d = w and #(w.pos - c.at)
        if d and (not best or d < bestD) then best, bestD, bestKey = w, d, key end
    end
    if c.deliver and not c.blocked then
        for key in pairs(want) do if key:find('^drop') then try(key) end end
    end
    if best then return { pos = best.pos, drop = true, e = best.e, key = bestKey } end
    for key, w in pairs(want) do
        if not w.second and not w.radius then
            for _, ob in ipairs(c.s.objectives or {}) do
                local own = ob.kind .. ob.i
                if not ob.done and (key == own or key:sub(1, #own + 1) == own .. '_') then try(key) end
            end
        end
    end
    return best and { pos = best.pos, e = best.e, key = bestKey } or nil
end

-- ---- drawing them ------------------------------------------------------------------------------------------------

--- Give a blip the look it wants, only what changed: `have` is what it was given before.
local function dress(b, w, have)
    local function changed(k) return w[k] ~= have[k] end
    if changed('sprite') and (w.sprite or have.sprite) then SetBlipSprite(b, w.sprite or 1) end      -- (resets colour and scale)
    local sprite = changed('sprite')
    if w.radius == nil and (sprite or changed('scale')) then SetBlipScale(b, (w.scale or 1.0) + 0.0) end
    if sprite or changed('colour') then SetBlipColour(b, w.colour) end
    if sprite or changed('alpha') then SetBlipAlpha(b, w.alpha or 255) end
    if changed('priority') and w.priority then SetBlipPriority(b, w.priority) end
    if changed('height') then ShowHeightOnBlip(b, w.height == true) end
    if changed('second') then                                                                        -- a teammate has it
        if w.second then
            local red, green, blue = GetHudColour(HUD_FRIENDLY)
            SetBlipSecondaryColour(b, red, green, blue)
        end
        ShowOutlineIndicatorOnBlip(b, w.second == true)
    end
    if changed('flash') then SetBlipFlashes(b, w.flash == true) end
    if changed('short') then SetBlipAsShortRange(b, w.short == true) end
    if changed('cone') then Citizen.InvokeNative(0x13127EC3665E8EE1, b, w.cone == true, 11) end
    if (sprite or changed('name')) and w.name then
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(w.name)
        EndTextCommandSetBlipName(b)
    end
    if changed('routed') and (w.routed or have.routed) or w.routed and changed('colour') then
        SetBlipRoute(b, w.routed == true)
        if w.routed then SetBlipRouteColour(b, w.colour) end
    end
end

local function removeBlip(key)
    local have = blips[key]
    if have and DoesBlipExist(have.blip) then
        if have.routed then SetBlipRoute(have.blip, false) end
        RemoveBlip(have.blip)
    end
    blips[key] = nil
end

local function applyBlips(want)
    for key, have in pairs(blips) do
        local w = want[key]
        if not w or w.e ~= have.e or w.radius ~= have.radius or not DoesBlipExist(have.blip) then removeBlip(key) end
    end
    local n = 0
    for key, w in pairs(want) do
        local have = blips[key]
        if not have then
            w.blip = w.radius and AddBlipForRadius(w.pos.x, w.pos.y, w.pos.z, w.radius) or w.e and AddBlipForEntity(w.e)
                     or AddBlipForCoord(w.pos.x, w.pos.y, w.pos.z)
            dress(w.blip, w, {})
        else
            w.blip = have.blip
            if not w.e and #(w.pos - have.pos) > 0.5 then SetBlipCoords(w.blip, w.pos.x, w.pos.y, w.pos.z) end
            dress(w.blip, w, have)
        end
        blips[key] = w
        n = n + 1
    end
    M.blipCount = n
end

function M.refreshBlips(c)
    local want, blipped = {}, {}
    if M.state and M.state.attempt ~= attempt then                      -- a retry: everybody is made again
        attempt = M.state.attempt
        for i in pairs(ai) do dropAi(i) end
        fought, enemies, names, M.where = {}, {}, {}, nil
    end
    if c then
        locationBlips(c, want)
        vehicleBlips(c, want, blipped)
        pedBlips(c, want, blipped)
        objectBlips(c, want)
        deliveryBlip(c, want)
        dummyBlips(c, want)
        local back, short = M.boundsAt()
        if back then want.bounds = { pos = back, colour = YELLOW, priority = PRIORITY_HIGHEST, short = short } end
        oneRoute(c, want)
        M.quickGps = quickGps(c, want)
        if M.quickGps then M.quickGps.stage = ('%s.%s.%s'):format(c.s.attempt, c.r, c.mid and true or false) end
    else
        M.quickGps = nil
        oneRoute(nil, want)
        for i in pairs(ai) do dropAi(i) end
    end
    local ignore = c ~= nil and bit(c.bits3, IGNORE_GPS_BLOCKING)
    if ignore ~= gpsIgnored then
        gpsIgnored = ignore
        SetIgnoreNoGpsFlag(ignore)
    end
    applyBlips(want)
end

-- ---- the markers -------------------------------------------------------------------------------------------------

local CYLINDER, RING, BOX = 1, 6, 43

--- A drop-off marker's width (their GET_CORONA_SIZE_AND_HEIGHT).
local function dropSize(c, radius)
    local look = c.team.dropLook[c.r + 1]
    if look == 'hook' then return radius end
    if bit(c.bits3, STANDARD_MARKER) then return 0.6 end
    if look == 'small' then return math.min(math.max(radius / 10, 0.3), 1.0) end
    if look == 'exact' then return math.max(radius * 2, 0.3) end
    return math.min(math.max(radius / 5, 0.5), 5.0)
end

local function groundAt(p)
    local ok, z = GetWaterHeightNoWaves(p.x, p.y, p.z)
    if not ok then ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z, false) end
    return ok and vec3(p.x, p.y, z) or p
end

local function dropMarkers(c, want)
    local drop = c.s.drop
    if not c.deliver or not drop or not (c.carry or c.with) or not c.enough or c.waits or c.blocked or bit(c.bits, HIDE_DROP_MARKER) then return end
    local look, radius = c.team.dropLook[c.r + 1], (drop.radius or 3.0) + 0.0
    if drop.type == Mission.DROP.VEHICLE then
        local e = look == 'hook' and drop.vehicle and drop.vehicle >= 0 and M.entity('vehicles', drop.vehicle)
        if e then
            local p = GetOffsetFromEntityInWorldCoords(e, 0.0, 1.8, -6.0)
            local ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z, false)
            want.drop = { type = CYLINDER, pos = ok and vec3(p.x, p.y, z) or p, size = vec3(10.0, 10.0, 1.0) }
        end
        return
    end
    for n, pos in ipairs(dropPlaces(c)) do
        if #(c.at - pos) < MARKER_RANGE then
            local area = drop.type == Mission.DROP.AREA and not drop.garages
            if look == 'air' then
                want['drop' .. n] = { type = RING, pos = pos, size = vec3(8.0, 8.0, 8.0), alpha = 155 }
            elseif area and c.team.dropExact[c.r + 1] then
                local a, b = Mission.vec(drop.pos), Mission.vec(drop.pos2)
                want['drop' .. n] = { type = BOX, pos = groundAt(pos) - vec3(0.0, 0.0, 0.25), size = vec3(radius, #(a - b), 0.85),
                                      heading = GetHeadingFromVector_2d(b.x - a.x, b.y - a.y) }
            else
                local wide = dropSize(c, radius)
                want['drop' .. n] = { type = CYLINDER, pos = area and groundAt(pos) or pos, size = vec3(wide, wide, 1.0) }
            end
        end
    end
end

local function locationMarkers(c, want)
    if c.blocked then return end
    for _, ob in ipairs(c.s.objectives or {}) do
        if ob.kind == 'locations' and not ob.done then
            local d = c.m.locations[ob.i + 1]
            local look = d.look
            local size = vec3(look.size[1] + 0.0, look.size[1] + 0.0, look.size[2] + 0.0)
            if ob.places then
                for n, at in ipairs(ob.places) do want['loc' .. ob.i .. '_' .. n] = { type = CYLINDER, pos = Mission.vec(at), size = size } end
            elseif not look.bare and inNeeded(c, d) and (not arrivedAt(c, d) or (look.whole and look.whole[c.t + 1] or 0) == 0) then
                local pos = Mission.vec(d.pos) - vec3(0.0, 0.0, (look.depth or 0.0) + 0.0)
                want['loc' .. ob.i] = look.ring and { type = RING, pos = pos, size = vec3(8.0, 8.0, 8.0), alpha = 155 } or { type = CYLINDER, pos = pos, size = size }
            end
        end
    end
end

--- Which markers are wanted now; one that isn't any more fades out where it was.
function M.refreshMarkers(c)
    local want = {}
    if c then
        locationMarkers(c, want)
        dropMarkers(c, want)
    end
    for key, k in pairs(markers) do k.on = want[key] ~= nil end
    for key, w in pairs(want) do
        local k = markers[key]
        if k and #(k.pos - w.pos) > 5.0 then k = nil end                  -- (the next drop-off, under the same key)
        w.shown, w.on = k and k.shown or 0, true
        markers[key] = w
    end
end

--- Every frame.
function M.drawMarkers()
    local step = GetFrameTime() * 1000 * FADE_PER_MS
    local ped = PlayerPedId()
    for key, k in pairs(markers) do
        k.shown = k.on and math.min(255, k.shown + step) or k.shown - step
        if k.shown <= 0 and not k.on then
            markers[key] = nil
        elseif k.shown > 0 then
            local red, green, blue = GetHudColour(HUD_YELLOW)
            local alpha = math.floor(k.shown * (k.alpha or 255) / 255)
            local dir = vec3(0.0, 0.0, 0.0)
            if k.type == RING then                                       -- turned to whoever looks at it; upright but to a flyer
                local d = GetEntityCoords(ped) - k.pos
                if not IsPedInFlyingVehicle(ped) then d = vec3(d.x, d.y, 0.0) end
                if #d > 0.01 then dir = d / #d end
            end
            DrawMarker(k.type, k.pos.x, k.pos.y, k.pos.z, dir.x, dir.y, dir.z, 0.0, 0.0, (k.heading or 0.0) + 0.0,
                       k.size.x, k.size.y, k.size.z, red, green, blue, alpha, false, false, 2, false, nil, nil, false)
        end
    end
end

--- The run is over, or the rules stand still: nothing of it left on the map.
function M.clearBlips()
    for key in pairs(blips) do removeBlip(key) end
    for i in pairs(ai) do dropAi(i) end
    markers, fought, enemies, names = {}, {}, {}, {}
    M.blipCount, M.where, M.quickGps = 0, nil, nil
    oneRoute(nil, {})
    if gpsIgnored then
        gpsIgnored = false
        SetIgnoreNoGpsFlag(false)
    end
end

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then M.clearBlips() end end)

--- Dev: what the map and the world show now.
exports('devHud', function()
    local out = { text = M.hudText, blips = {}, markers = {}, ai = {} }
    for key, b in pairs(blips) do
        out.blips[key] = { sprite = GetBlipSprite(b.blip), colour = GetBlipColour(b.blip), alpha = GetBlipAlpha(b.blip), scale = b.scale or 1.0,
                           pos = b.pos, entity = b.e ~= nil, route = b.routed == true, name = b.name, second = b.second, flash = b.flash, cone = b.cone }
    end
    for key, k in pairs(markers) do out.markers[key] = { type = k.type, pos = k.pos, size = k.size, shown = math.floor(k.shown), on = k.on } end
    for i, ped in pairs(ai) do
        local b = DoesEntityExist(ped) and GetAiBlip_2(ped) or 0
        out.ai[tostring(i)] = b ~= 0 and DoesBlipExist(b) and true or false
    end
    local c = M.context()
    if c then out.now = { rule = c.r, carry = c.carry, with = c.with, held = c.held, wants = c.wants, waits = c.waits, lose = c.lose, blocked = c.blocked, bounds = c.bounds,
                                 bar = M.boundsBar() } end
    return out
end)

--- The Interaction Menu's Quick GPS on a run: what its row says (the drop-off, the rule's own name for its target, or
--- "Mission Objective"), or nil with nothing to go to.
exports('quickGps', function()
    local q = M.quickGps
    if not q or not M.mission or not M.state or not M.state.rule then return nil end
    local team = M.mission.teams[M.state.team + 1]
    local name = team and team.blipName and team.blipName[M.state.rule + 1] or ''
    return q.drop and M.label('PIM_QGPSDO', 'Drop Off') or name:find('%S') and name or M.label('PIM_QGPS1', 'Mission Objective')
end)

exports('setQuickGps', function()
    local q = M.quickGps
    if q then SetNewWaypoint(q.pos.x, q.pos.y) end
    return q ~= nil
end)
