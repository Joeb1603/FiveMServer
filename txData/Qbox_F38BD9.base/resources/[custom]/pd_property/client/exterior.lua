-- Outside the buildings, as AM_MP_PROPERTY_EXT (run by GTA Online for every building within 120 m of its
-- world point) and the blips of net_realty_new.sch MAINTAIN_MP_PROPERTY_BLIPS:
--   * blips on each entrance of a property you own (house: safehouse sprite, "Owned Apartment"; garage:
--     garage sprite, "Owned Garage"; white) and, blue, of other players' ("Friend's ..."). All short range,
--     ours: theirs keep your own on the minimap's edge however far away (Joe, 2026-11-28: the minimap
--     shouldn't show the house regardless of how far you are from it; only the personal vehicle, pv.lua);
--   * within 30 m of an entrance of a building where you (or anyone in the game) own a property, the blue
--     buzzer marker (DRAW_BUZZER_LOCATE); standing in it (IS_PLAYER_IN_BUZZER_LOCATION: 1 x 1 x 2 m, some
--     buildings larger) you go in when you own the only property you own there and nobody else does, or get
--     the building's menu (SHOULD_BUZZER_MENU_ACTIVATE: you own several here); else "Press E to buzz";
--   * within 10 m, walking into the entrance's locate facing within 30 degrees of its entry heading takes
--     you into your own property there (IS_PLAYER_ENTERING_THE_PROPERTY);
--   * wanted: their CUST_APT_WH / CUST_GAR_WH help instead.

local WORLD_POINT_RANGE = 120.0     -- their property script brains' activation range (streamed_scripts.sch)
local ENTRANCE_RANGE = 30.0
local WALK_IN_RANGE = 10.0

local blips = {}

-- ---- blips ---------------------------------------------------------------------------------------------

local function clearBlips()
    for _, b in ipairs(blips) do if DoesBlipExist(b) then RemoveBlip(b) end end
    blips = {}
end

local function addBlip(pos, sprite, label, colour, shortRange)
    local b = AddBlipForCoord(pos.x, pos.y, pos.z)
    SetBlipSprite(b, sprite)
    SetBlipColour(b, colour)
    SetBlipAsShortRange(b, shortRange)
    SetBlipPriority(b, 7)
    BeginTextCommandSetBlipName(label)
    EndTextCommandSetBlipName(b)
    blips[#blips + 1] = b
end

local RADAR_TRACE_SAFEHOUSE, RADAR_TRACE_GARAGE = 40, 357
local BLIP_COLOUR_WHITE, BLIP_COLOUR_BLUE = 0, 3

--- One blip per entrance of each building with a property of ours (house entrance first, then garage).
function Prop.refreshBlips()
    clearBlips()
    local done = {}
    local function forProperty(property, mine)
        local building = Prop.building(property)
        local key = building .. (mine and ':me' or ':them')
        if done[key] or (not mine and done[building .. ':me']) then return end
        done[key] = true
        local p = Prop.prop(property)
        for i, ent in ipairs(Prop.entrances(property)) do
            local pos = Prop.vec(p.vbliplocation and p.vbliplocation[tostring(i - 1)])
            if Prop.isZero(p.vbliplocation and p.vbliplocation[tostring(i - 1)]) then pos = Prop.vec(ent.ventrancemarkerloc) end
            if ent.itype == Prop.ENTRANCE_TYPE_GARAGE then
                addBlip(pos, RADAR_TRACE_GARAGE, mine and 'MP_PROP_OWN0' or 'MP_PROP_OWN3', mine and BLIP_COLOUR_WHITE or BLIP_COLOUR_BLUE, true)
            else
                addBlip(pos, RADAR_TRACE_SAFEHOUSE, mine and 'MP_PROP_OWN1' or 'MP_PROP_OWN2', mine and BLIP_COLOUR_WHITE or BLIP_COLOUR_BLUE, true)
            end
        end
    end
    local _, mineByProperty = Prop.myOwned()
    for property in pairs(mineByProperty) do forProperty(property, true) end
    local me = GetPlayerServerId(PlayerId())
    for _, player in ipairs(GetActivePlayers()) do
        local sid = GetPlayerServerId(player)
        if sid ~= me then
            for _, e in ipairs(Player(sid).state.pdOwned or {}) do forProperty(e.p, false) end
        end
    end
end

--- For pd_interaction's GPS row (ours): one place per property you own, { { name, kind = 'house' |
--- 'garage', x, y, z }, ... }, in owned-slot order.
exports('ownedPlaces', function()
    local out = {}
    for _, e in ipairs(LocalPlayer.state.pdOwned or {}) do
        local property = e.p
        local name = GetLabelText(Prop.nameLabel(property))
        local p = Prop.prop(property)
        -- One place per property (Joe: an apartment's garage door was a second row): the front door of an
        -- apartment, the garage door of a garage.
        local garage = Prop.isGarageOnly(property)
        local want = garage and Prop.ENTRANCE_TYPE_GARAGE or Prop.ENTRANCE_TYPE_HOUSE
        local entrances = Prop.entrances(property)
        local pick = 1
        for i, ent in ipairs(entrances) do
            if ent.itype == want then pick = i break end
        end
        local ent = entrances[pick]
        if ent then
            local raw = p.vbliplocation and p.vbliplocation[tostring(pick - 1)]
            local pos = Prop.isZero(raw) and Prop.vec(ent.ventrancemarkerloc) or Prop.vec(raw)
            out[#out + 1] = { name = name, kind = garage and 'garage' or 'house', x = pos.x, y = pos.y, z = pos.z }
        end
    end
    return out
end)

AddStateBagChangeHandler('pdOwned', nil, function()
    SetTimeout(200, Prop.refreshBlips)
end)

-- Players join, leave and come into range without their pdOwned changing: checked every 5 s.
CreateThread(function()
    local before
    while true do
        Wait(5000)
        local list = {}
        for _, player in ipairs(GetActivePlayers()) do
            for _, e in ipairs(Player(GetPlayerServerId(player)).state.pdOwned or {}) do
                list[#list + 1] = GetPlayerServerId(player) .. ':' .. e.p
            end
        end
        table.sort(list)
        local now = table.concat(list, ',')
        if before and now ~= before then Prop.refreshBlips() end
        before = now
    end
end)

-- ---- buildings ---------------------------------------------------------------------------------------

--- The building's properties you own: { property, ... } in their building order.
local function ownedHere(building)
    local _, mine = Prop.myOwned()
    local out = {}
    for _, id in ipairs(Prop.buildingProperties(building)) do
        if mine[id] then out[#out + 1] = id end
    end
    return out
end

-- Their buzzer locate sizes (IS_PLAYER_IN_BUZZER_LOCATION).
local function buzzerSize(building, entType)
    if building == 23 then return vector3(1.6, 1.6, 2.0) end
    if building == 60 or building == 62 then return vector3(0.75, 0.75, 2.0) end
    if building == 1 and entType == Prop.ENTRANCE_TYPE_HOUSE then return vector3(1.6, 1.6, 2.0) end
    return vector3(1.0, 1.0, 2.0)
end

-- Their per-property marker nudges (DRAW_BUZZER_LOCATE).
local MARKER_NUDGE = {
    [73] = { [0] = { 0.0, 0.28, 0.0 } },
    [74] = { [0] = { 0.2, -0.45, -0.25 } },
    [76] = { [0] = { 0.286, 0.5, -0.25 } },
    [77] = { [0] = { 0.11, 0.07, 0.0 }, [1] = { 0.074, -0.449, 0.3, 0.5 } },
    [78] = { [0] = { -0.113, 0.1, 0.1, 0.65 } },
    [79] = { [0] = { 0.487, -0.1, 0.0 }, [1] = { 0.45, -0.562, 0.0 } },
}

local groundCache = {}

local function drawBuzzerMarker(property, entIndex, ent)
    local key = property .. ':' .. entIndex
    local loc = Prop.vec(ent.vbuzzerloc)
    if not groundCache[key] then
        local found, z = GetGroundZFor_3dCoord(loc.x, loc.y, loc.z + 0.5, false)
        groundCache[key] = found and z or loc.z
    end
    local pos = vector3(loc.x, loc.y, groundCache[key] - 0.25)
    local scale = 0.75
    local nudge = MARKER_NUDGE[property] and MARKER_NUDGE[property][entIndex]
    if nudge then
        pos = pos + vector3(nudge[1], nudge[2], nudge[3])
        if nudge[4] then scale = nudge[4] end
    end
    local r, g, b = GetHudColour(9)            -- HUD_COLOUR_BLUE
    DrawMarker(1, pos.x, pos.y, pos.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, scale, scale, scale, r, g, b, 255, false, false, 2, false, nil, nil, false)
end

local function inBuzzer(building, ent)
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, true) or IsPedRagdoll(ped) then return false end
    local size = buzzerSize(building, ent.itype)
    return IsEntityAtCoord(ped, Prop.vec(ent.vbuzzerloc).x, Prop.vec(ent.vbuzzerloc).y, Prop.vec(ent.vbuzzerloc).z, size.x, size.y, size.z, false, true, 0)
end

local function walkingIn(ent)
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, true) or IsPedGettingIntoAVehicle(ped) then return false end
    local l = ent.locatedetails
    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
    if not IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true, 0) then return false end
    -- Their 30 degrees auto-entered; for our prompt anything roughly facing the door will do.
    return Prop.headingOk(GetEntityHeading(ped), l.fenterheading or 0, 90)
end

local wantedHelpShown = false

local function wantedHelp(ent)
    if not wantedHelpShown then
        Prop.help(ent.itype == Prop.ENTRANCE_TYPE_GARAGE and 'CUST_GAR_WH' or 'CUST_APT_WH')
        wantedHelpShown = true
    end
end

local onBuzzerNow = false

-- Ours (Joe, 2026-11-17: walking at the door took him in): Online walks you in as soon as you step into the
-- door's locate or onto the buzzer; here that shows "Press E to enter" and E goes in.
AddTextEntry('PD_PROP_ENTER_APT', 'Press ~INPUT_CONTEXT~ to enter your apartment.')
AddTextEntry('PD_PROP_ENTER_GAR', 'Press ~INPUT_CONTEXT~ to enter your garage.')

--- Holding somebody up on the street (pd_robbery/client/street.lua): E is theirs while its prompt is up.
function Prop.gunpointPrompt() return LocalPlayer.state.pdStreetPrompt == true end

local function pressToEnter(ent)
    Prop.helpFrame(ent.itype == Prop.ENTRANCE_TYPE_GARAGE and 'PD_PROP_ENTER_GAR' or 'PD_PROP_ENTER_APT')
    return IsControlJustPressed(0, 51)          -- INPUT_CONTEXT
end

--- One building, every frame while the player is near it (their LOOP_ENTRANCES).
local function loopEntrances(building)
    local first = Prop.buildingProperties(building)[1]
    if not first then return end
    local mine = ownedHere(building)
    local others = Prop.otherOwners(building)
    local anyone = #mine > 0 or #others > 0
    local pc = GetEntityCoords(PlayerPedId())
    local nearAny = false
    for i, ent in ipairs(Prop.entrances(first)) do
        local entIndex = i - 1
        local dist = #(pc - Prop.vec(ent.ventrancemarkerloc))
        if dist <= ENTRANCE_RANGE and anyone then
            nearAny = true
            drawBuzzerMarker(first, entIndex, ent)
            local onBuzzer = inBuzzer(building, ent)
            if onBuzzer then onBuzzerNow = true end
            -- Ours: a buzzer you were put on by leaving (some exit spots are inside it: property 15's garage)
            -- waits until you have stepped off it, or it took you straight back in.
            if onBuzzer and not Prop.me.buzzerHeld and not Prop.gunpointPrompt() then
                if Prop.wanted() then
                    wantedHelp(ent)
                elseif #mine > 0 and #others == 0 then
                    if #mine > 1 then
                        Prop.buzzerMenu(building, first, entIndex)
                        return
                    elseif pressToEnter(ent) then
                        Prop.enter(mine[1], entIndex, ent.itype == Prop.ENTRANCE_TYPE_GARAGE and 'garage' or 'house')
                        return
                    end
                else
                    Prop.helpFrame(ent.itype == Prop.ENTRANCE_TYPE_GARAGE and 'MP_PROP_BUZZ1b' or 'MP_PROP_BUZZ1')
                    if IsControlJustPressed(0, 51) then           -- INPUT_CONTEXT
                        Prop.buzzerMenu(building, first, entIndex)
                        return
                    end
                end
            end
        end
        -- Near enough to drive in: the drive-in's clone of the car gets its damage ahead (client/garage.lua).
        if dist <= ENTRANCE_RANGE * 2 and #mine > 0 and ent.itype == Prop.ENTRANCE_TYPE_GARAGE then
            Prop.me.nearGarageAt = GetGameTimer()
        end
        -- Driving into a garage entrance of a building where you own a property.
        if dist <= WALK_IN_RANGE and #mine > 0 and ent.itype == Prop.ENTRANCE_TYPE_GARAGE then
            local ped = PlayerPedId()
            local veh = GetVehiclePedIsIn(ped, false)
            if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and Prop.drivingInto and Prop.drivingInto(veh, ent) then
                if Prop.wanted() then
                    wantedHelp(ent)
                else
                    -- Several here: which garage is asked (theirs too), with the car stopped at the door.
                    if #mine > 1 then Prop.buzzerMenu(building, first, entIndex, veh)
                    else Prop.driveIn(mine[1], entIndex, veh) end
                    return
                end
            end
        end
        if dist <= WALK_IN_RANGE and #mine > 0 and walkingIn(ent) and not inBuzzer(building, ent) and not Prop.gunpointPrompt() then
            nearAny = true
            if Prop.wanted() then
                wantedHelp(ent)
            elseif pressToEnter(ent) then
                if #mine > 1 then Prop.buzzerMenu(building, first, entIndex)
                else Prop.enter(mine[1], entIndex, ent.itype == Prop.ENTRANCE_TYPE_GARAGE and 'garage' or 'house') end
                return
            end
        end
    end
    if not nearAny then wantedHelpShown = false end
end

-- ---- the building's menu (their MENU_TYPE_BUZZER) ------------------------------------------------------

--- veh: the car being driven in, whose garage is asked (nobody to buzz then).
function Prop.buzzerMenu(building, first, entIndex, veh)
    if Prop.me.stage ~= 'outside' then return end
    Prop.me.stage = 'busy'
    if veh then BringVehicleToHalt(veh, 1.0, 1, false) end
    local ent = Prop.entrances(first)[entIndex + 1]
    local garage = ent and ent.itype == Prop.ENTRANCE_TYPE_GARAGE
    local rows, actions = {}, {}
    for _, property in ipairs(ownedHere(building)) do
        rows[#rows + 1] = { text = GetLabelText(Prop.nameLabel(property)) }
        actions[#actions + 1] = function()
            if veh then
                if DoesEntityExist(veh) and GetPedInVehicleSeat(veh, -1) == PlayerPedId() then Prop.driveIn(property, entIndex, veh) end
            else
                Prop.enter(property, entIndex, garage and 'garage' or 'house', true)
            end
        end
    end
    for _, o in ipairs(veh and {} or Prop.otherOwners(building)) do
        local inside = Player(o.serverId).state.pdProperty
        if inside and inside.property == o.property then
            rows[#rows + 1] = { text = Prop.text('MP_PROP_MENU1', GetPlayerName(o.player)) }
            actions[#actions + 1] = function() Prop.buzz(o.serverId, o.property, entIndex) end
        end
    end
    if #rows == 0 then
        rows[1] = { text = GetLabelText('PROP_LEAVE_B') }
        actions[1] = function() Prop.me.stage = 'outside' end
    end
    Menu.open('buzzer', GetLabelText(garage and 'MP_PROP_GEN1b' or 'MP_PROP_GEN1'), rows, {
        select = function(i)
            Menu.close()
            Prop.me.stage = 'outside'
            actions[i]()
        end,
        back = function()
            Menu.close()
            Prop.me.stage = 'outside'
            -- Step off the buzzer so it doesn't open again at once (their exitDoorDelay).
            Prop.me.buzzerCooldown = GetGameTimer() + 2000
            Prop.me.buzzerHeld = true
        end,
    })
    Menu.closeWhenAway(veh and 5.0 or 1.5)
end

-- ---- the loop ----------------------------------------------------------------------------------------

CreateThread(function()
    Wait(1000)
    Prop.refreshBlips()
    local near = {}
    local nextScan = 0
    while true do
        local now = GetGameTimer()
        if now >= nextScan then
            nextScan = now + 500
            near = {}
            local pc = GetEntityCoords(PlayerPedId())
            for id, b in pairs(Prop.buildings) do
                if #(pc - b.point) <= WORLD_POINT_RANGE then
                    near[#near + 1] = id
                    DriveIn.registerDoors(id)     -- their REGISTER_PROPERTY_DOORS as the exterior script starts
                end
            end
        end
        if #near > 0 and Prop.me.stage == 'outside' and (Prop.me.buzzerCooldown or 0) < now
            and not IsPlayerDead(PlayerId()) and LocalPlayer.state.isLoggedIn and not LocalPlayer.state.pdMission then  -- (no doors of the
            -- real world on a heist run: the job's own marker may stand at one of them)
            onBuzzerNow = false
            for _, building in ipairs(near) do loopEntrances(building) end
            if not onBuzzerNow then Prop.me.buzzerHeld = nil end
            Wait(0)
        else
            Wait(#near > 0 and 0 or 250)
        end
    end
end)
