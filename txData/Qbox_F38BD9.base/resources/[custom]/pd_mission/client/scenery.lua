-- What Rockstar placed about a mission: props, pickups, pieces of the map hidden, zones with no traffic or people, alarms,
-- flares, calmed water and the air defences (tools/heist/build.py, `scenery`). Each game makes its own, as theirs do; only
-- the props that can be knocked about are shared, and the server makes those (server/scenery.lua).

local TICK_MS = 250
local FRONTIER = 99999                               -- (a zone's end that never comes)
local WHOLE_Z = { -100.0, 500.0 }                    -- how far their boxes reach below and above
local STANDARD_CLIPS = 2

local built                                          -- what is there now: { key, props, pickups, zones, hidden, ... }

-- ---- the rules that bring something --------------------------------------------------------------------------------

local function past(s, team, rule)
    for _, r in ipairs(s.midpoints and s.midpoints[tostring(team)] or {}) do if r == rule then return true end end
    return false
end

--- As the server's Rules.reached: has this team got to this rule, by a spawn mode?
local function reached(s, team, rule, mode)
    local now = s.rules[tostring(team)] or -1
    if mode == Mission.SPAWN.ON then return rule <= now end
    if mode == Mission.SPAWN.ON_OBJECTIVE_ONLY then return rule == now end
    if mode == Mission.SPAWN.ON_COLLECTION then return rule < now or rule == now and past(s, team, rule) end
    if mode == Mission.SPAWN.OnImminentAggroFail then return s.aggro == true end
    return false
end

--- Any one of them is enough; none at all is from the start.
local function due(s, when)
    if not when or #when == 0 then return true end
    for _, w in ipairs(when) do if reached(s, w[1], w[2], w[3]) then return true end end
    return false
end

local function nobodyWithin(pos, range)
    for _, player in ipairs(GetActivePlayers()) do
        if #(GetEntityCoords(GetPlayerPed(player)) - pos) <= range then return false end
    end
    return true
end

--- Its clean-up rule has come (or that rule's midpoint), and nobody is near enough to see it go.
local function over(s, d)
    local g = d.gone
    if not g then return false end
    local now = s.rules[tostring(g.team)] or -1
    if g.mid and now == g.rule then
        if not past(s, g.team, g.rule) then return false end
    elseif now < g.rule then
        return false
    end
    return not g.range or nobodyWithin(Mission.vec(d.pos), g.range + 0.0)
end

local function loadModel(model)
    if not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local t = GetGameTimer()
    while not HasModelLoaded(model) and GetGameTimer() - t < 10000 do Wait(0) end
    return HasModelLoaded(model)
end

-- ---- props ----------------------------------------------------------------------------------------------------------

local CRATE, MONKEY = joaat('hei_prop_heist_apecrate'), joaat('a_c_rhesus')
local MONKEY_DICT, MONKEY_ANIMS = 'missfbi5ig_30monkeys', { 'monkey_a_idle', 'monkey_b_idle', 'monkey_c_idle' }

--- The monkeys of the Humane Labs' crates.
local function monkey(b, crate, i)
    RequestAnimDict(MONKEY_DICT)
    local t = GetGameTimer()
    while not HasAnimDictLoaded(MONKEY_DICT) and GetGameTimer() - t < 5000 do Wait(0) end
    if not loadModel(MONKEY) or built ~= b or not DoesEntityExist(crate) then return end
    local at, h = GetEntityCoords(crate), GetEntityHeading(crate)
    local ped = CreatePed(28, MONKEY, at.x, at.y, at.z + 0.7, h + 180.0, false, false)
    SetModelAsNoLongerNeeded(MONKEY)
    SetEntityCoordsNoOffset(ped, at.x, at.y, at.z + 0.7, false, false, false)
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskPlayAnim(ped, MONKEY_DICT, MONKEY_ANIMS[i % #MONKEY_ANIMS + 1], 8.0, -8.0, -1, 1, 0.0, false, false, false)
    b.peds[#b.peds + 1] = ped
end

local function makeProp(b, i, d)
    if not loadModel(d.model) then b.props[i] = false return end
    if built ~= b then return end
    local p = Mission.vec(d.pos)
    local o = CreateObject(d.model, p.x, p.y, p.z, false, false, true)
    SetModelAsNoLongerNeeded(d.model)
    if o == 0 then return end
    b.props[i] = o
    SetEntityCoords(o, p.x, p.y, p.z, false, false, false, true)
    if d.rot then
        SetEntityRotation(o, d.rot[1] + 0.0, d.rot[2] + 0.0, d.rot[3] + 0.0, 2, true)
    else
        SetEntityHeading(o, d.heading + 0.0)
    end
    if d.unseen then SetEntityVisible(o, false, false) end
    SetObjectTargettable(o, false)
    SetWaitForCollisionsBeforeProbe(o, true)
    if d.lod then SetEntityLodDist(o, math.floor(d.lod)) end
    if not d.loose then
        SetEntityInvincible(o, true)
        SetEntityProofs(o, true, true, true, true, true, false, false, false)
        FreezeEntityPosition(o, true)
        SetObjectAllowLowLodBuoyancy(o, true)
    end
    if d.model == CRATE then monkey(b, o, i) end
end

-- ---- alarms and flares ---------------------------------------------------------------------------------------------

local ALARM_SCENE = 'DLC_HEISTS_ALARM_INITIAL_BOOST_SCENE'
local FLARE_FX = 'scr_biolab_heist'

--- An alarm from its prop, over and over: its sound runs out and is played again.
local function alarm(b, s, i, d, o)
    local a = b.alarms[i]
    if not a then
        if not due(s, d.alarm.when) then return end
        a = { at = GetGameTimer() + d.alarm.delay }
        b.alarms[i] = a
    end
    if GetGameTimer() < a.at or a.done then return end
    if d.alarm.bank and not RequestScriptAudioBank(d.alarm.bank, false, -1) then return end
    if a.id and not HasSoundFinished(a.id) then return end
    if a.id and d.alarm.once then a.done = true return end
    a.id = a.id or GetSoundId()
    PlaySoundFromEntity(a.id, d.alarm.sound, o, d.alarm.set, false, 0)
    if not IsAudioSceneActive(ALARM_SCENE) then StartAudioScene(ALARM_SCENE) end
end

local function flare(b, s, i, d, o)
    if b.flares[i] or d.flare.rule > s.rule then return end
    if not HasNamedPtfxAssetLoaded(FLARE_FX) then return RequestNamedPtfxAsset(FLARE_FX) end
    UseParticleFxAsset(FLARE_FX)
    local fx = d.flare.underwater and 'scr_heist_biolab_flare_underwater' or 'scr_heist_biolab_flare'
    b.flares[i] = { fx = StartParticleFxLoopedOnEntity(fx, o, 0.0, 0.0, 0.12, 0.0, 0.0, 0.0, 1.0, false, false, false), id = GetSoundId() }
    PlaySoundFromEntity(b.flares[i].id, 'Flare', o, 'DLC_HEISTS_BIOLAB_FINALE_SOUNDS', false, 0)
    FreezeEntityPosition(o, true)
end

local function silence(list, i)
    local a = list[i]
    if not a then return end
    if a.fx then StopParticleFxLooped(a.fx, false) end
    if a.id then
        StopSound(a.id)
        ReleaseSoundId(a.id)
    end
    list[i] = nil
end

local function props(b, s)
    for i, d in ipairs(b.data.props) do
        local o = b.props[i]
        if o == nil then
            if over(s, d) then
                b.props[i] = false                   -- (gone for good, or never made)
            elseif due(s, d.when) then
                makeProp(b, i, d)
                if built ~= b then return end
            end
        elseif o and over(s, d) then
            silence(b.alarms, i)
            silence(b.flares, i)
            DeleteEntity(o)
            b.props[i] = false
        elseif o and DoesEntityExist(o) then
            if d.alarm then alarm(b, s, i, d, o) end
            if d.flare then flare(b, s, i, d, o) end
        end
    end
end

-- ---- pickups --------------------------------------------------------------------------------------------------------

local FLAG = { MAP = 1 << 0, FIXED = 1 << 1, REGENERATES = 1 << 2, SNAP = 1 << 3, ORIENT = 1 << 4, LOCAL = 1 << 5, UPRIGHT = 1 << 8,
               ROTATE = 1 << 9, IN_VEHICLE = 1 << 16 }
local GIVES = { [joaat('weapon_rpg')] = 5, [joaat('weapon_minigun')] = 200, [joaat('weapon_grenadelauncher')] = 10,
                [joaat('weapon_grenade')] = 8, [joaat('weapon_stickybomb')] = 8 }

--- Each player's own (LOCAL): theirs are shared, but come back in ten seconds, and a shared one is made twice over here.
local function makePickup(d)
    local flags = FLAG.MAP | FLAG.REGENERATES | FLAG.FIXED | FLAG.LOCAL
    if not d.still and not d.grounded then flags = flags | FLAG.ROTATE end
    if d.grounded then flags = flags | FLAG.SNAP | FLAG.ORIENT | FLAG.UPRIGHT end
    if d.inVehicle then flags = flags | FLAG.IN_VEHICLE end
    local clip = d.weapon ~= 0 and GetWeaponClipSize(d.weapon) or 0
    local ammo = d.ammo or d.clips > 0 and clip * d.clips or GIVES[d.weapon] or clip * STANDARD_CLIPS
    local p = Mission.vec(d.pos) + vec3(0.0, 0.0, d.exact and -0.025 or 0.10)
    local r = d.exact and Mission.vec(d.exact) or vec3(0.0, 360.0, 0.0)
    local pickup = CreatePickupRotate(d.type, p.x, p.y, p.z, r.x, r.y, r.z, flags, ammo, 2, false, 0)
    Citizen.InvokeNative(0x0596843B34B95CE5, pickup, 0.51)                -- SET_PICKUP_GLOW_OFFSET
    SetPickupRegenerationTime(pickup, d.wait)
    return pickup
end

local function pickupBlip(d)
    local blip = AddBlipForCoord(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0)
    SetBlipSprite(blip, d.sprite)
    ShowHeightOnBlip(blip, true)
    SetBlipScale(blip, 1.2)
    SetBlipAsShortRange(blip, true)
    SetBlipPriority(blip, 1)
    if d.colour then SetBlipColour(blip, d.colour) end
    return blip
end

local function dropPickup(b, i)
    local p = b.pickups[i]
    if not p then return end
    if p.blip then RemoveBlip(p.blip) end
    RemovePickup(p.pickup)
    b.pickups[i] = false
end

--- The parts Rockstar put on a gun lying there (PROCESS_WEAPON_ATTACHMENTS): on again each time it comes back.
local function dress(p, parts)
    local gun = GetPickupObject(p.pickup)
    if gun == 0 or not DoesEntityExist(gun) or not IsPickupWeaponObjectValid(gun) then return end
    for _, part in ipairs(parts) do
        if not HasWeaponGotWeaponComponent(gun, part) then
            local model = GetWeaponComponentTypeModel(part)
            RequestModel(model)
            if HasModelLoaded(model) then
                GiveWeaponComponentToWeaponObject(gun, part)
                SetModelAsNoLongerNeeded(model)
            end
        end
    end
end

local function pickups(b, s)
    for i, d in ipairs(b.data.pickups) do
        local p = b.pickups[i]
        if p == nil then
            if over(s, d) then b.pickups[i] = false
            elseif due(s, d.when) then b.pickups[i] = { pickup = makePickup(d) } end
        elseif p and over(s, d) then
            dropPickup(b, i)
        elseif p and d.parts then
            dress(p, d.parts)
        end
        if p and b.pickups[i] and d.sprite then
            -- (its blip goes while it is taken and comes back with it)
            local there = DoesPickupObjectExist(p.pickup)
            if there and not p.blip then
                p.blip = pickupBlip(d)
            elseif not there and p.blip then
                RemoveBlip(p.blip)
                p.blip = nil
            end
        end
    end
end

-- ---- zones ----------------------------------------------------------------------------------------------------------

local function zoneOn(s, z)
    for t = 0, #z.from - 1 do
        if t == s.team or z.everyone then
            local from, to, now = z.from[t + 1], z.to[t + 1], s.rules[tostring(t)] or -1
            if from ~= -2 and now >= 0 and (to >= FRONTIER or now < to) then
                if from == -1 or now > from or now == from and (not z.mid or past(s, t, from)) then return true end
            end
        end
    end
    return false
end

local function box(z)
    return z.min[1] + 0.0, z.min[2] + 0.0, z.min[3] + WHOLE_Z[1], z.max[1] + 0.0, z.max[2] + 0.0, z.max[3] + WHOLE_Z[2]
end

local function inBox(z, p)
    return p.x >= z.min[1] and p.x <= z.max[1] and p.y >= z.min[2] and p.y <= z.max[2]
        and p.z >= z.min[3] + WHOLE_Z[1] and p.z <= z.max[3] + WHOLE_Z[2]
end

--- The people and cars already in it go (their CLEAR_AREA_LEAVE_VEHICLE_HEALTH).
local function clearOut(z)
    local x, y = (z.min[1] + z.max[1]) / 2, (z.min[2] + z.max[2]) / 2
    local found, ground = GetGroundZFor_3dCoord(x, y, z.max[3] + 100.0, false)
    local r = #(vec2(z.max[1], z.max[2]) - vec2(z.min[1], z.min[2])) / 2
    ClearAreaLeaveVehicleHealth(x, y, found and ground or z.min[3] + 0.0, r, true, false, false, false)
end

--- The roads in a zone switched off to traffic, or back on. Not while bots are in the crew: a road that is off is no way
--- to GTA's driving at all, and the places are the ones the crew drives out of (found 2026-12-24: the Station's docks, and
--- Weed's sawmill and canyon, where the bots steered straight at a goal kilometres off, into walls, a gully and the sea;
--- seven cars out of seven, with any way of driving, and on their way within seconds with the roads on).
local function zoneRoads(z, on, off)
    if not z.roads or (on.roadsOff or false) == off then return end
    on.roadsOff = off
    local x1, y1, z1, x2, y2, z2 = box(z)
    if off then
        SetRoadsInArea(x1, y1, z1, x2, y2, z2, false, false)
    else
        SetRoadsBackToOriginal(x1, y1, z1, x2, y2, z2, false)
    end
end

local function openZone(s, z)
    local x1, y1, z1, x2, y2, z2 = box(z)
    local on = {}
    if z.kind == 'all' or z.kind == 'peds' or z.kind == 'vehicles' then
        local cars, people = s.world and s.world.cars or 1.0, s.world and s.world.peds or 1.0
        on.area = AddPopMultiplierArea(x1, y1, z1, x2, y2, z2, z.kind == 'vehicles' and people + 0.0 or 0.0, z.kind == 'peds' and cars + 0.0 or 0.0, true, false)
        on.scenarios = AddScenarioBlockingArea(x1, y1, z1, x2, y2, z2, false, true, z.kind ~= 'vehicles', z.kind ~= 'peds', 0)
        if z.kind ~= 'peds' then
            SetAllVehicleGeneratorsActiveInArea(x1, y1, z1, x2, y2, z2, false, false)
            on.generators = true
        end
        if not z.keep then clearOut(z) end
    elseif z.kind == 'cover' then
        AddCoverBlockingArea(x1, y1, z1, x2, y2, z2, false, false, true, true)
    elseif z.kind == 'gps' then
        on.gps = GetNextGpsDisabledZoneIndex()
        SetGpsDisabledZoneAtIndex(x1, y1, z1, x2, y2, z2, on.gps)
    elseif z.kind == 'water' and z.waves ~= 1 then
        on.quad = AddExtraCalmingQuad(x1, y1, x2, y2, z.waves + 0.0)
    end
    return on
end

local function closeZone(z, on)
    zoneRoads(z, on, false)
    local x1, y1, z1, x2, y2, z2 = box(z)
    if on.area and DoesPopMultiplierAreaExist(on.area) then RemovePopMultiplierArea(on.area, false) end
    if on.scenarios then RemoveScenarioBlockingArea(on.scenarios, false) end
    if on.generators then
        SetAllVehicleGeneratorsActiveInArea(x1, y1, z1, x2, y2, z2, true, false)
    end
    if z.kind == 'cover' then
        Citizen.InvokeNative(0x1F351CF1C6475734, x1, y1, z1, x2, y2, z2, false, false, true, true)   -- REMOVE_SPECIFIC_COVER_BLOCKING_AREAS
    end
    if on.gps then ClearGpsDisabledZoneAtIndex(on.gps) end
    if on.quad then Citizen.InvokeNative(0xB1252E3E59A82AAF, on.quad) end                           -- REMOVE_EXTRA_CALMING_QUAD
end

--- How rough the open sea is, by the innermost calmed zone the player is in.
local function ocean(b, at)
    local best, size
    for i, z in ipairs(b.data.zones) do
        if z.kind == 'water' and b.zones[i] and inBox(z, at) then
            local a = (z.max[1] - z.min[1]) * (z.max[2] - z.min[2])
            if not size or a < size then best, size = z.ocean, a end
        end
    end
    if best == b.ocean then return end
    b.ocean = best
    if best then SetDeepOceanScaler(best + 0.0) else ResetDeepOceanScaler() end
end

local function zones(b, s)
    for i, z in ipairs(b.data.zones) do
        local on = zoneOn(s, z)
        if on and not b.zones[i] then
            b.zoneAt[i] = b.zoneAt[i] or GetGameTimer() + (z.delay or 0)
            if GetGameTimer() >= b.zoneAt[i] then b.zones[i] = openZone(s, z) end
        elseif not on and b.zones[i] then
            closeZone(z, b.zones[i])
            b.zones[i], b.zoneAt[i] = nil, nil
        end
        if b.zones[i] and b.zones[i].generators then zoneRoads(z, b.zones[i], next(s.bots or {}) == nil) end
    end
    ocean(b, GetEntityCoords(PlayerPedId()))
end

--- No player is to come back here after dying (client/respawn.lua).
function M.noRespawn(p)
    for i, z in ipairs(built and built.data.zones or {}) do
        if z.kind == 'respawn' and built.zones[i] and inBox(z, p) then return true end
    end
    return false
end

-- ---- the air defences -----------------------------------------------------------------------------------------------

local RPG, ROCKET_MS, ROCKET_SPEED, ROCKET_CEILING = joaat('weapon_rpg'), 2800, 62.80637891, 400.0

--- Where to aim for a rocket to meet something moving (their GET_VECTOR_TO_AIM_AT).
local function lead(at, v, from)
    local d = at - from
    local along, rest = v.x * d.x + v.y * d.y + v.z * d.z, ROCKET_SPEED ^ 2 - (v.x ^ 2 + v.y ^ 2 + v.z ^ 2)
    local root, t = along ^ 2 + 4 * (d.x ^ 2 + d.y ^ 2 + d.z ^ 2) * rest, 1.0
    if root >= 0 and rest ~= 0 then t = (along + math.sqrt(root)) / (2 * rest) end
    return at + v * t
end

--- A rocket every 5.6 s at the player who flies into the airspace, from the launcher nearest them.
local function rockets(b, s)
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local inside = false
    if not s.watch and veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and (IsThisModelAPlane(GetEntityModel(veh)) or IsThisModelAHeli(GetEntityModel(veh)))
        and GetEntityHeightAboveGround(ped) < ROCKET_CEILING then
        for i, z in ipairs(b.data.zones) do
            inside = inside or z.kind == 'rockets' and b.zones[i] ~= nil and inBox(z, GetEntityCoords(ped))
        end
    end
    if not inside then b.rocketAt = nil return end
    b.rocketAt = b.rocketAt or GetGameTimer() + ROCKET_MS
    if not HasWeaponAssetLoaded(RPG) then return RequestWeaponAsset(RPG, 31, 0) end
    if GetGameTimer() < b.rocketAt then return end
    b.rocketAt = GetGameTimer() + ROCKET_MS
    local at, from = GetEntityCoords(veh), nil
    for _, p in ipairs(b.data.rockets) do
        local v = Mission.vec(p)
        if not from or #(v - at) < #(from - at) then from = v end
    end
    if not b.cleared then
        b.cleared = true
        return ClearAreaOfProjectiles(from.x, from.y, from.z, 10.0, true)
    end
    b.cleared = false
    local aim = lead(at, GetEntityVelocity(veh), from)
    b.fired = (b.fired or 0) + 1
    ShootSingleBulletBetweenCoordsIgnoreEntityNew(from.x, from.y, from.z, aim.x, aim.y, aim.z, 99, true, RPG, 0, true, true, -1.0, 0,
        false, false, veh, false, 0, 0, 0)
end

-- ---- the map ---------------------------------------------------------------------------------------------------------

local GATES = 'cs3_07_mpgates'                       -- (Fort Zancudo's, shut in every mission but the one that drives in)
local YACHT_LIGHTS = { 'hei_yacht_heist_DistantLights', 'hei_yacht_heist_LODLights' }
-- The doomsday bunkers' hatches and the ground round them (a later update's; bob74_ipl has them everywhere): theirs are not
-- there in a job (MAINTAIN_DEFUNCT_BASE_HATCH), and the Humane Labs Raid ends where one is.
local HATCHES = { 'xm_hatch_closed', 'xm_hatches_terrain', 'xm_hatches_terrain_lod', 'xm_siloentranceclosed_x17', 'xm_bunkerentrance_door' }
for i = 1, 10 do HATCHES[#HATCHES + 1] = ('xm_hatch_%02d_cutscene'):format(i) end
local AMBIENCE = { carrier = 'AZL_HEI_AIRCRAFT_CARRIER', yacht = 'AZL_DLC_HEI_MILO_YACHT_ZONES' }

local function hide(b)
    for _, h in ipairs(b.data.hidden) do
        local p, lo, hi = Mission.vec(h.pos), GetModelDimensions(h.model)
        CreateModelHide(p.x, p.y, p.z, h.radius, h.model, true)
        -- (and nobody takes cover where it was: twice its size, as wide as it is long)
        local x, y = math.min(lo.x, lo.y) * 2, math.max(hi.x, hi.y) * 2
        AddCoverBlockingArea(p.x + x, p.y + x, p.z + lo.z * 2 - 0.5, p.x + y, p.y + y, p.z + hi.z * 2 + 0.5, false, false, true, false)
        b.hidden[#b.hidden + 1] = { h = h, box = { p.x + x, p.y + x, p.z + lo.z * 2 - 0.5, p.x + y, p.y + y, p.z + hi.z * 2 + 0.5 } }
    end
    local map = b.data.map
    b.hatches = {}
    for _, ipl in ipairs(HATCHES) do
        if IsIplActive(ipl) then
            b.hatches[#b.hatches + 1] = ipl
            RemoveIpl(ipl)
        end
    end
    if not map.gatesOpen then RequestIpl(GATES) end
    if map.yacht then for _, ipl in ipairs(YACHT_LIGHTS) do RequestIpl(ipl) end end
    for name, list in pairs(AMBIENCE) do if map[name] then SetAmbientZoneListStatePersistent(list, true, true) end end
end

local function unhide(b)
    for _, x in ipairs(b.hidden) do
        local p, c = Mission.vec(x.h.pos), x.box
        RemoveModelHide(p.x, p.y, p.z, x.h.radius, x.h.model, false)
        Citizen.InvokeNative(0x1F351CF1C6475734, c[1], c[2], c[3], c[4], c[5], c[6], false, false, true, false)
    end
    local map = b.data.map
    for _, ipl in ipairs(b.hatches or {}) do RequestIpl(ipl) end
    if not map.gatesOpen then RemoveIpl(GATES) end
    if map.yacht then for _, ipl in ipairs(YACHT_LIGHTS) do RemoveIpl(ipl) end end
    for name, list in pairs(AMBIENCE) do if map[name] then SetAmbientZoneListStatePersistent(list, false, true) end end
end

-- ---- the minimap ------------------------------------------------------------------------------------------------------

local function angled(p, a, b, width) return IsPointInAngledArea(p.x, p.y, p.z, a.x, a.y, a.z, b.x, b.y, b.z, width, false, true) end

--- Which deck of a stack: the first whose ceiling is over `z` (theirs count from `from`).
local function deck(z, ceilings, from)
    for i, top in ipairs(ceilings) do if z <= top then return from + i - 1 end end
end

local CARRIER = { hash = 1596791599, centre = vec2(3014.45, -4661.85), at = vec2(3050.0, -4650.0),
                  decks = { 3.0, 7.3, 12.6, 15.724, 18.756, 21.73, 24.633, 27.64, 32.756, 52.938 },
                  -- open to the air, but below deck: { from, to, width }
                  bottom = { { vec3(3103.206543, -4805.419434, 5.0), vec3(3080.537109, -4811.319336, -2.0), 29.5 },
                             { vec3(3098.5, -4791.1, 6.6), vec3(3100.8, -4800.0, 0.0), 5.5 } },
                  stern = { vec3(3109.0, -4825.0, 5.0), vec3(3082.0, -4832.0, -10.0), 130.0 },
                  hangar = { { vec3(3072.1, -4825.9, 3.0), vec3(3107.2, -4810.5, 9.9), 28.7 },
                             { vec3(3082.2, -4659.9, 3.5), vec3(3075.1, -4632.6, 10.3), 22.25 },
                             { vec3(3063.7, -4809.4, 3.5), vec3(3056.3, -4781.9, 10.3), 22.25 },
                             { vec3(3098.3, -4748.5, 2.55), vec3(3105.6, -4775.6, 10.3), 9.25 } } }
local YACHT = { hash = 1906615853, centre = vec2(-2066.023, -1024.236), decks = { 4.0, 6.7, 9.5, 13.1, 26.3 },
                hull = { vec3(-2130.3, -1003.2, 19.7), vec3(-2016.7, -1040.4, -0.5), 17.0 } }
local OPEN_DECK = 2
local TUNNEL = { hash = -1594035265, out = { { vec3(3831.922, 3672.879, -25.393), vec3(3838.767, 3668.936, -20.793), 2.5 },
                                              { vec3(3532.465576, 3712.562988, 21.712595), vec3(3516.776855, 3715.232178, 19.76659), 19.0 } },
                 into = { { vec3(3831.749, 3667.262, -24.591), vec3(3834.689, 3665.554, -21.091), 6.4 },
                          { vec3(3532.465576, 3712.562988, 15.712595), vec3(3516.776855, 3715.232178, 17.76659), 19.0 } } }
local RAID = 'a_hWnpMUz0-7Yd_Rc5pJ4w'                -- (the Humane Labs finale: its flooded tunnel)

local function within(p, areas)
    for _, a in ipairs(areas) do if angled(p, a[1], a[2], a[3]) then return true end end
    return false
end

local function plan(hash, at, floor, indoors)
    SetRadarAsInteriorThisFrame(hash, at.x, at.y, 0, floor)
    if not indoors then SetRadarAsExteriorThisFrame() end
end

local function zoom(b, to)
    if to == 0 and not b.zoomed then return end
    b.zoomed = to ~= 0 or nil
    SetRadarZoomPrecise(to + 0.0)
end

local function carrierPlan(b, ped, p)
    local far = #(p.xy - CARRIER.centre)
    if far > (b.plan and 2000.0 or 1500.0) then
        b.plan = nil
        return zoom(b, 0)
    end
    b.plan = true
    local floor, indoors = OPEN_DECK, false
    if far <= 300.0 then
        if GetRoomKeyFromEntity(ped) ~= 0 then
            floor, indoors = deck(p.z, CARRIER.decks, -1) or OPEN_DECK, true
            if IsAudioSceneActive('DLC_HEISTS_BIOLAB_STEAL_EMP_FLYOVER_SCENE') then StopAudioScene('DLC_HEISTS_BIOLAB_STEAL_EMP_FLYOVER_SCENE') end
        elseif p.z <= 11.0 then
            if (p.z <= 3.0 and within(p, CARRIER.bottom)) then floor, indoors = -1, true
            elseif p.z <= 3.0 and angled(p, CARRIER.stern[1], CARRIER.stern[2], CARRIER.stern[3]) then floor = -1
            elseif within(p, p.z <= 3.0 and { CARRIER.hangar[4] } or CARRIER.hangar) then floor, indoors = 0, true
            elseif within(p, CARRIER.bottom) then floor, indoors = -1, true end
        end
        -- (the big map closes in on the ship, but not for a plane in the air)
        local veh = GetVehiclePedIsIn(ped, false)
        local flying = veh ~= 0 and IsThisModelAPlane(GetEntityModel(veh)) and IsEntityInAir(veh)
        zoom(b, IsBigmapActive() and not flying and (indoors and 55 or 92) or 0)
        if not b.lit then
            b.lit = true
            PresetInteriorAmbientCache('int_carrier_hanger')
        end
    else
        b.lit = nil
        zoom(b, 0)
    end
    plan(CARRIER.hash, CARRIER.at, floor, indoors)
end

local function yachtPlan(b, p)
    local far = #(p.xy - YACHT.centre)
    if far < 70.0 then zoom(b, 40) elseif far > 80.0 then zoom(b, 0) end
    if far > (b.plan and 320.0 or 300.0) then b.plan = nil return end
    b.plan = true
    local indoors = far <= 75.0 and angled(p, YACHT.hull[1], YACHT.hull[2], YACHT.hull[3])
    plan(YACHT.hash, YACHT.centre, indoors and deck(p.z, YACHT.decks, 0) or OPEN_DECK, indoors)
end

local function tunnelPlan(b, p)
    if within(p, TUNNEL.out) then b.tunnel = false end
    if within(p, TUNNEL.into) then b.tunnel = true end
    if b.tunnel then SetRadarAsInteriorThisFrame(TUNNEL.hash, 3650.0, 3700.0, 0, 0) end
end

CreateThread(function()
    while true do
        local b = built
        local raid = b and M.state and M.state.root == RAID
        if b and (b.data.map.carrier or b.data.map.yacht or raid) then
            local ped = PlayerPedId()
            local p = GetEntityCoords(ped)
            if b.data.map.carrier then carrierPlan(b, ped, p) end
            if b.data.map.yacht then yachtPlan(b, p) end
            if raid then tunnelPlan(b, p) end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

--- A placed prop, by its number in the mission's list (from 0): for a scene that moves it.
function M.sceneryProp(i)
    local o = built and built.props[i + 1]
    return o and DoesEntityExist(o) and o or nil
end

--- The flares go out and their props go as an ending scene starts (theirs: CLEANUP_FLARE_PROPS_FOR_CUTSCENE).
function M.flaresOut()
    local b = built
    if not b then return end
    for i, d in ipairs(b.data.props) do
        if d.flare then
            silence(b.flares, i)
            local o = b.props[i]
            if o and DoesEntityExist(o) then DeleteEntity(o) end
            b.props[i] = false
        end
    end
end

-- ---- all of it ------------------------------------------------------------------------------------------------------

local function clear()
    local b = built
    if not b then return end
    built = nil
    for i in pairs(b.alarms) do silence(b.alarms, i) end
    for i in pairs(b.flares) do silence(b.flares, i) end
    if IsAudioSceneActive(ALARM_SCENE) then StopAudioScene(ALARM_SCENE) end
    for _, d in ipairs(b.data.props) do if d.alarm and d.alarm.bank then ReleaseNamedScriptAudioBank(d.alarm.bank) end end
    for _, o in pairs(b.props) do if o and DoesEntityExist(o) then DeleteEntity(o) end end
    for _, p in ipairs(b.peds) do if DoesEntityExist(p) then DeleteEntity(p) end end
    for i in pairs(b.pickups) do dropPickup(b, i) end
    for i, on in pairs(b.zones) do closeZone(b.data.zones[i], on) end
    for _, c in ipairs(b.cover) do RemoveCoverPoint(c) end
    if b.ocean then ResetDeepOceanScaler() end
    if b.zoomed then SetRadarZoomPrecise(0.0) end
    unhide(b)
end

CreateThread(function()
    while true do
        local s = M.state
        local key = s and M.mission and M.mission.scenery and s.phase ~= 'closed' and ('%s:%s'):format(s.sid, s.attempt)
        if built and built.key ~= key then clear() end
        if key and not built and s.phase == 'running' then
            built = { key = key, data = M.mission.scenery, props = {}, peds = {}, pickups = {}, zones = {}, zoneAt = {}, alarms = {}, flares = {}, hidden = {}, cover = {} }
            hide(built)
            for _, c in ipairs(built.data.cover or {}) do
                built.cover[#built.cover + 1] = AddCoverPoint(c.pos[1], c.pos[2], c.pos[3], c.heading + 0.0, c.usage, c.height, c.arc, false)
            end
        end
        if built and s.phase == 'running' then
            local b = built
            zones(b, s)
            pickups(b, s)
            if b.data.rockets then rockets(b, s) end
        end
        Wait(TICK_MS)
    end
end)

-- (on their own: a model can take seconds to load, and the rest doesn't wait for it)
CreateThread(function()
    while true do
        local s = M.state
        if built and s and s.phase == 'running' then props(built, s) end
        Wait(TICK_MS)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then clear() end
end)

exports('devScenery', function()
    local b = built
    if not b then return nil end
    local function count(list) local n = 0 for _, x in pairs(list) do if x then n = n + 1 end end return n end
    local made, missing = 0, {}
    for i, o in pairs(b.props) do
        if o and DoesEntityExist(o) then made = made + 1 elseif o then missing[#missing + 1] = i end
    end
    return { key = b.key, props = made, of = #b.data.props, lost = missing, pickups = count(b.pickups), zones = count(b.zones), alarms = count(b.alarms),
             flares = count(b.flares), hidden = #b.hidden, ocean = b.ocean, fired = b.fired, peds = #b.peds, cover = #b.cover }
end)
