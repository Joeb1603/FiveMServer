-- Driving a car into one of your garages, as GTA Online's AM_MP_PROPERTY_EXT.sc does (HANDLE_WARP_INTO_GARAGE,
-- PROP_ENTER_STAGE_VEHICLE). Which drive-in plays is their DO_GARAGE_CAR_ENTER_CUTSCENE's answer, tabulated by
-- tools/property/drivein.py (data/property.json "driveIn"):
--   real   their scene 3 (DO_REAL_GARAGE_CAR_ENTER_CUTSCENE / DO_GARAGE_CAR_ENTER_THIS_CUTSCENE): the high-end towers
--          and property 23. A local clone of the car (its look and damage) with clones of everyone in it waits at
--          the scene's start (placer resetCoords) while their "descent" pan plays; the building's garage door
--          (door 2 of REGISTER_PROPERTY_DOORS) opens, the clone's driver drives it in to gotoA and on to gotoB at
--          5 m/s, the door closes, a 666 ms beat. The real car fades out (networked) 250 ms after the cut and goes
--          10 m under the map (FORCE_UNDERMAP_FOR_ENTRY), so the street sees it vanish at the entrance.
--   fake   DO_FAKE_GARAGE_CAR_ENTER_THIS_CUTSCENE (every other garage): the clone moved from their start to end
--          point between two cameras (GET_MP_FAKE_GARAGE_DRIVE_DATA).
--   faded  RUN_FADED_OUT_GARAGE_CAR_ENTER (a few armoured models, whatever the garage): a fade, no scene.
-- Then their DO_SCREEN_FADE_OUT(500), PLAY_ENTERING_GARAGE_SOUND, and the car is saved (server/garage.lua
-- arriveByCar). Ours: the car itself then goes into the garage with everyone in it, the same entity, so it looks
-- exactly as it did outside (server/garage.lua "the real car"); the car is made from its record instead only when
-- its spot is taken. Everything here is local to the player: the clone, its peds, the door, the cameras. Passengers
-- who are players play the same scene on their own game (theirs runs it per player in the car).
-- Ours: you get out of the car once inside (Joe, 2026-11-17; theirs leaves you sitting in it).

DriveIn = {}

local D = Prop.data.driveIn or {}
local RUN = D.runner or {}
local MOVE_VEHICLE_DECALS = 0x4E2DE31AF276DF50     -- (from, to): the same model only
local DISABLE_HDTEX_THIS_FRAME = 0x6868E2852AE71199
local SET_DISABLE_HOVER_MODE_FLIGHT = 0x702DC2F046DFEC2B
local SET_SPECIAL_FLIGHT_MODE_TARGET_RATIO = 0x16C2C89DF3A1E544
local TASK_DRIVE = joaat('SCRIPT_TASK_VEHICLE_DRIVE_TO_COORD')
local PCF_DisableAutoEquipHelmetsInBikes = 380
local ECF_WARP_PED = 16
local SET_VEHICLE_LIGHTS_ON = 3
local VEHICLELOCK_UNLOCKED, VEHICLELOCK_LOCKED = 1, 2
local DOORSTATE_INVALID, DOORSTATE_UNLOCKED, DOORSTATE_LOCKED = -1, 0, 1
local MOD_ROOF = 10

-- Their IS_VEHICLE_SUITABLE_FOR_PROPERTY, the model side (IS_MODEL_VALID_FOR_PERSONAL_VEHICLE refuses
-- emergency vehicles, aircraft, boats and trains).
local REFUSED_CLASSES = { [14] = true, [15] = true, [16] = true, [18] = true, [21] = true }

local active        -- the scene playing: { clone, peds, cover, veh, driver, under, aborted, ... }

-- ---- the building's doors (REGISTER_PROPERTY_DOORS, run as their exterior script starts) --------------------

local registered = {}

--- Their REGISTER_PROPERTY_DOORS / SETUP_MP_DOOR for a building within their script's range: each exterior door
--- into the door system (local), its default state (locked), the garage door's automatic rate and distance.
function DriveIn.registerDoors(building)
    if registered[building] then return end
    registered[building] = true
    local b = D.buildings and D.buildings[tostring(building)]
    for _, d in ipairs(b and b.doors or {}) do
        local det = d.detail or {}
        local model = type(d.model) == 'string' and joaat(d.model) or d.model
        local p = Prop.vec(d.pos)
        AddDoorToSystem(d.hash, model, p.x, p.y, p.z, false, false, det.bpermanentstate and true or false)
        if det.bholdopen then DoorSystemSetHoldOpen(d.hash, true) end
        if (det.fratio or 0) ~= 0 then DoorSystemSetOpenRatio(d.hash, det.fratio + 0.0, false, false) end
        if not det.bjustadd and det.busestatesystem then
            DoorSystemSetDoorState(d.hash, det.thedoordefaultstate or DOORSTATE_LOCKED, false, false)
        end
        if det.bracedoor then Citizen.InvokeNative(0xA85A21582451E951, d.hash, true) end   -- DOOR_SYSTEM_SET_DOOR_OPEN_FOR_RACES
        if (det.fautoopenrate or 0) ~= 0 then DoorSystemSetAutomaticRate(d.hash, det.fautoopenrate + 0.0, false, false) end
        if (det.fautoopenrange or 0) ~= 0 then DoorSystemSetAutomaticDistance(d.hash, det.fautoopenrange + 0.0, false, false) end
        if d.rate then DoorSystemSetAutomaticRate(d.hash, d.rate + 0.0, false, false) end
        if d.distance then DoorSystemSetAutomaticDistance(d.hash, d.distance + 0.0, false, false) end
    end
    -- Their CREATE_MODEL_HIDEs of the same procedure (one building's gates).
    for _, h in ipairs(b and b.hides or {}) do
        local p = Prop.vec(h[1])
        CreateModelHide(p.x, p.y, p.z, (h[2] or 0.02) + 0.0, joaat(h[3]), h[4] and true or false)
    end
end

local function garageDoor(building)
    local b = D.buildings and D.buildings[tostring(building)]
    for _, d in ipairs(b and b.doors or {}) do
        if d.i == 2 then return d, b end
    end
    return nil, b
end

--- The garage door's object in the world, or nil. Ours: Richards Majestic's (building 6, HEI_prop_bh1_08_mp_gar2,
--- or the older prop_bh1_08_mp_gar their building controller names) isn't placed in this game's map at all: an
--- open archway. A door that isn't there is no door (their IS_GARAGE_DOOR_OPEN with no hash), or their scene
--- waits 5 s for it and skips to the fade.
local function doorObject(d)
    local p = Prop.vec(d.pos)
    local model = type(d.model) == 'string' and joaat(d.model) or d.model
    local o = GetClosestObjectOfType(p.x, p.y, p.z, 2.0, model, false, false, false)
    return o ~= 0 and o or nil
end

--- Ours: the map objects right by a garage door don't stop it. Del Perro Heights' grille (building 3) caught on a
--- bollard 1.4 m inside it and stuck at 8% open (and 26% on the way down); with the bollard's collision off it opens
--- to 98%. In Online it opens: the door is kept from colliding with whatever stands within 3 m of it, this frame.
local function doorClear(door)
    local p = GetEntityCoords(door)
    for _, o in ipairs(GetGamePool('CObject')) do
        if o ~= door and #(GetEntityCoords(o) - p) < 3.0 then
            SetEntityNoCollisionEntity(door, o, true)
            SetEntityNoCollisionEntity(o, door, true)     -- one way only still caught (2026-12-07)
        end
    end
end

-- Doors kept clear while they move: { [door entity] = until }. The last close is asked once, after the scene.
local moving = {}
CreateThread(function()
    while true do
        if next(moving) then
            local now = GetGameTimer()
            for door, untilAt in pairs(moving) do
                if now > untilAt or not DoesEntityExist(door) then moving[door] = nil else doorClear(door) end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

--- REQUEST_TO_USE_DOOR(2, open) with bUseNewEntryAnims: unlocked and held open, or locked and let go.
local told = {}           -- building -> the state last told the server (ours: the door system isn't synced)
local function requestDoor(building, open, driver)
    local d = garageDoor(building)
    if not d then return end
    -- Their door system is networked (REQUEST_TO_USE_DOOR asks the host), so others in the street see the door move
    -- with nothing driving through it (the clone is local). FiveM's isn't: the driver tells the server, which tells
    -- the players near the building (pd_property:client:garageDoor below).
    if driver and told[building] ~= open then
        told[building] = open
        TriggerServerEvent('pd_property:server:garageDoor', building, open)
    end
    local h = d.hash
    local obj = doorObject(d)
    if obj then moving[obj] = GetGameTimer() + 12000 end
    local want = open and DOORSTATE_UNLOCKED or DOORSTATE_LOCKED
    local pending = DoorSystemGetDoorPendingState(h)
    if (pending == DOORSTATE_INVALID and DoorSystemGetDoorState(h) ~= want) or (pending ~= DOORSTATE_INVALID and pending ~= want) then
        if open then
            DoorSystemSetDoorState(h, DOORSTATE_UNLOCKED, false, true)
            DoorSystemSetHoldOpen(h, true)
        else
            DoorSystemSetHoldOpen(h, false)
            DoorSystemSetDoorState(h, DOORSTATE_LOCKED, false, true)
        end
    end
end

--- IS_GARAGE_DOOR_OPEN / IS_GARAGE_DOOR_CLOSED: by the door's open ratio (no door: yes).
local function doorIs(building, open)
    local d, b = garageDoor(building)
    if not d or not doorObject(d) then return true end
    local r = DoorSystemGetOpenRatio(d.hash)
    if open then return r >= (b.openAt or 0.65) end
    return r <= (b.closedAt or 0.1)
end

-- ---- START_MP_CUTSCENE / CLEANUP_MP_CUTSCENE (net_cutscene.sch) ---------------------------------------------

local inCutscene = false
local playerHidden = false

--- Their SET_LOCAL_PLAYER_VISIBLE_IN_CUTSCENE(FALSE, TRUE): the player unseen on their own screen (others still see
--- them) for the rest of the scene, here as SET_ENTITY_LOCALLY_INVISIBLE every frame. The native itself, called
--- inside NETWORK_SET_IN_MP_CUTSCENE, left the player's ped without physics for good in this game (2026-12-07: no
--- walking, no entering a car, no ragdoll; it lasted through death; only a new ped mended it), and nothing undoes
--- it. The old drive-in had it too, unnoticed; it showed once the real car kept the player in it (garage.lua).
---
--- Their NETWORK_SET_IN_MP_CUTSCENE(TRUE, TRUE) is left out too (Joe's OK asked, ROADMAP.md): on its own it did the
--- same in this game, a few times out of many and then every time for one game copy (2026-12-07: a drive-in, or the
--- native on and off with the player seated in any car and then out, left the ped unable to walk or ragdoll,
--- CAN_PED_RAGDOLL false; the other copy, same build, never). What it gave: other players' peds and cars hidden
--- from the scene, and the player invincible meanwhile (death mid-scene is handled: DriveIn's localPlayerDied).
local function hideLocalPlayer()
    SetEntityLocallyInvisible(PlayerPedId())
    if playerHidden then return end
    playerHidden = true
    CreateThread(function()
        while playerHidden do
            SetEntityLocallyInvisible(PlayerPedId())
            Wait(0)
        end
    end)
end

local function startMpCutscene()
    ClearAllHelpMessages()
    ClearPrints()
    SetWidescreenBorders(true, -1)
    DisplayRadar(false)
    DisplayHud(false)
    inCutscene = true
end

--- Undo the cutscene state (the drive-in is over, aborted, or the resource stops).
function DriveIn.endCutscene()
    playerHidden = false
    if not inCutscene then return end
    inCutscene = false
    SetWidescreenBorders(false, -1)
    DisplayRadar(true)
    DisplayHud(true)
    if NetworkIsInMpCutscene() then NetworkSetInMpCutscene(false, false) end    -- (never set now: see hideLocalPlayer)
end

-- ---- the clone (CREATE_CUTSCENE_VEHICLE_CLONE) and its peds ------------------------------------------------

-- Ours: the clone shows the car's damage. Putting dents on takes about a second, so while the player drives near
-- a garage of theirs (Prop.me.nearGarageAt, exterior.lua) a clone with the car's current look and damage is kept
-- ready, unseen 300 m above it (Damage.COPY_UP: nearer, its glass and tyres were heard; frozen and see-through:
-- hits and bullets still land).
local ready              -- { car, clone, sig, done }

local function dropReady()
    if ready and ready.clone and DoesEntityExist(ready.clone) then DeleteEntity(ready.clone) end
    ready = nil
end

local function makeClone(veh, at, heading)
    local clone = CreateVehicle(GetEntityModel(veh), at.x, at.y, at.z, heading, false, false)
    SetEntityAlpha(clone, 0, false)
    FreezeEntityPosition(clone, true)
    Damage.dress(clone, lib.getVehicleProperties(veh))
    return clone
end

CreateThread(function()
    while true do
        Wait(500)
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        local near = Prop.me.stage == 'outside' and veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped
            and GetGameTimer() - (Prop.me.nearGarageAt or 0) < 1500
        if not near then
            if ready and not ready.taken then dropReady() end
        elseif not (ready and ready.taken) then
            local s = Damage.read(veh)
            local sig = Damage.signature(veh, s)
            if not ready or ready.car ~= veh or ready.sig ~= sig then
                dropReady()
                Damage.withRecipe(veh, s)
                local entry = { car = veh, sig = sig }
                ready = entry
                local p = GetEntityCoords(veh)
                entry.clone = makeClone(veh, p + vector3(0.0, 0.0, Damage.COPY_UP), GetEntityHeading(veh))
                -- Its holes and scrapes aren't made: the car's own decals are moved onto it as the scene starts.
                s.holes, s.scrapes = {}, {}
                Damage.apply(entry.clone, { pdDamage = s, bodyHealth = GetVehicleBodyHealth(veh),
                    engineHealth = GetVehicleEngineHealth(veh), tankHealth = GetVehiclePetrolTankHealth(veh) })
                entry.done = true
            end
        end
    end
end)

--- The clone: the one kept ready when it is this car's and finished, else one made now with its damage put on
--- first (about a second). It is shown, unfrozen, at `at`.
local function takeClone(veh, at, heading)
    local clone
    if ready and ready.car == veh and ready.done and DoesEntityExist(ready.clone) then
        clone = ready.clone
        ready.taken = true
        ready = nil
        SetEntityCoordsNoOffset(clone, at.x, at.y, at.z, false, false, false)
        SetEntityHeading(clone, heading)
    else
        dropReady()
        clone = makeClone(veh, at, heading)
        Damage.copy(veh, clone, true)
    end
    ResetEntityAlpha(clone)
    -- The car's own decals (scrapes, the impact's torn paint, bullet holes: exactly as they are) onto the clone,
    -- as Rockstar's LSC intro does with its cutscene copy (carmod_shop_core.sch); moved back as it goes.
    Citizen.InvokeNative(MOVE_VEHICLE_DECALS, veh, clone)
    SetVehicleDoorsLocked(clone, VEHICLELOCK_UNLOCKED)
    SetEntityCanBeDamaged(clone, false)
    return clone
end

local function loadModel(model)
    if not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(model)
end

--- A clone of everyone in the car, in the same seats (CREATE_PED + CLONE_PED_TO_TARGET + TASK_ENTER_VEHICLE warp).
local function clonePeds(veh, clone, frozen)
    local peds = {}
    for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(veh)) - 2 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 and DoesEntityExist(ped) then
            local c = GetEntityCoords(ped)
            local model = GetEntityModel(ped)
            loadModel(model)
            local male = IsPedMale(ped)
            local p = CreatePed((male and male ~= 0) and 4 or 5, model, c.x, c.y, c.z - (RUN.pedDown or 10.0), GetEntityHeading(ped), false, false)
            ClonePedToTarget(ped, p)
            SetPedConfigFlag(p, PCF_DisableAutoEquipHelmetsInBikes, true)
            SetBlockingOfNonTemporaryEvents(p, true)
            if frozen then FreezeEntityPosition(p, true) end
            TaskEnterVehicle(p, clone, 1, seat, 1.0, ECF_WARP_PED, 0)
            peds[#peds + 1] = { ped = p, seat = seat }
        end
    end
    return peds
end

local function lightsLike(veh, clone)
    SetVehicleLights(clone, SET_VEHICLE_LIGHTS_ON)
    SetVehicleSiren(clone, false)
    local _, _, high = GetVehicleLightsState(veh)
    if high and high ~= 0 and high ~= false then SetVehicleFullbeam(clone, true) end
end

--- Their LOAD_CUT: up to 5 s for the clone peds' streaming and head blends (`each` runs every frame meanwhile).
local function waitPeds(peds, each)
    local t = GetGameTimer() + (RUN.pedWait or 5000)
    while GetGameTimer() < t do
        if each then each() end
        local busy = false
        for _, p in ipairs(peds) do
            if DoesEntityExist(p.ped) and not IsPedInjured(p.ped)
                and (not HaveAllStreamingRequestsCompleted(p.ped) or not HasPedHeadBlendFinished(p.ped)) then busy = true end
        end
        if not busy then return end
        Wait(0)
    end
end

-- ---- the real car: faded out and under the map ------------------------------------------------------------

--- Each frame of a drive-in: once `fadeAt` has passed, the driver fades the car out for everyone
--- (NETWORK_FADE_OUT_ENTITY(car, TRUE, TRUE), siren off); once it has faded, their FORCE_UNDERMAP_FOR_ENTRY puts it
--- 10 m under where it is, frozen (within 50 m of an entrance, when every player in it is in the cutscene).
local function realCarStep(a)
    local veh = a.veh
    if not a.driver or not DoesEntityExist(veh) then return end
    if not a.faded then
        if a.fadeAt and GetGameTimer() >= a.fadeAt then
            NetworkFadeOutEntity(veh, true, true)
            SetVehicleSiren(veh, false)
            a.faded = true
        end
        return
    end
    if a.under then
        if NetworkHasControlOfEntity(veh) then FreezeEntityPosition(veh, true) end
        return
    end
    if not NetworkHasControlOfEntity(veh) or NetworkIsEntityFading(veh) then return end
    local p = GetEntityCoords(veh)
    if p.z <= 0 then return end
    local near = false
    for _, ent in ipairs(Prop.entrances(a.property)) do
        if #(p - Prop.vec(ent.ventrancemarkerloc)) <= (RUN.underMapRange or 50.0) then near = true end
    end
    if not near then return end
    for seat = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 and IsPedAPlayer(ped) then
            local pl = NetworkGetPlayerIndexFromPed(ped)
            if pl ~= PlayerId() and not NetworkIsPlayerInMpCutscene(pl) then return end
        end
    end
    a.under = { x = p.x, y = p.y, z = p.z, h = GetEntityHeading(veh) }
    Entity(veh).state:set('pdDriveInFrom', a.under, true)
    SetEntityCoords(veh, p.x, p.y, p.z - (RUN.underMap or 10.0), false, false, false, false)
    FreezeEntityPosition(veh, true)
end

--- Put the real car back where it was and show it again (a drive-in that didn't happen). Run by whoever
--- controls it; the server clears its mark once it sees the car back (server/garage.lua, bringBack).
local function restoreCar(veh, from)
    if not DoesEntityExist(veh) or not NetworkHasControlOfEntity(veh) then return end
    from = from or Entity(veh).state.pdDriveInFrom
    if from then
        SetEntityCoords(veh, from.x, from.y, from.z, false, false, false, false)
        SetEntityHeading(veh, (from.h or GetEntityHeading(veh)) + 0.0)
    end
    FreezeEntityPosition(veh, false)
    NetworkFadeInEntity(veh, true)
    SetEntityVisible(veh, true, false)
    SetEntityCanBeDamaged(veh, true)
    SetEntityInvincible(veh, false)
    SetVehicleDoorsLocked(veh, VEHICLELOCK_UNLOCKED)
end

local function deleteScene(a)
    for _, p in ipairs(a.peds or {}) do if DoesEntityExist(p.ped) then DeleteEntity(p.ped) end end
    if a.clone and DoesEntityExist(a.clone) then
        -- "Return the damage" (their LSC intro): the decals back onto the car, which a refused drive-in shows again.
        if DoesEntityExist(a.veh) then Citizen.InvokeNative(MOVE_VEHICLE_DECALS, a.clone, a.veh) end
        DeleteEntity(a.clone)
    end
    if a.cover and DoesEntityExist(a.cover) then DeleteEntity(a.cover) end
    a.peds, a.clone, a.cover = nil, nil, nil
    if IsAudioSceneActive(RUN.audioScene or 'DLC_MPHEIST_DRIVE_INTO_GARAGE_SCENE') then
        StopAudioScene(RUN.audioScene or 'DLC_MPHEIST_DRIVE_INTO_GARAGE_SCENE')
    end
end

-- ---- which drive-in ---------------------------------------------------------------------------------------

--- Their DO_GARAGE_CAR_ENTER_CUTSCENE's choice: 'faded' for their listed models, else the property's kind.
function DriveIn.kind(property, veh)
    local model = GetEntityModel(veh)
    for m, how in pairs(D.faded or {}) do
        if joaat(m) == model and (how == 'always' or GetVehicleMod(veh, MOD_ROOF) >= 0) then return 'faded' end
    end
    return (D.kind and D.kind[tostring(property)]) or 'fake'
end

--- Corners of the top of a car's model box (DETERMINE_4_TOP_VECTORS_OF_MODEL_BOX_IN_WORLD_COORDS).
local function topCorners(veh)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    return {
        GetOffsetFromEntityInWorldCoords(veh, min.x, max.y, max.z), GetOffsetFromEntityInWorldCoords(veh, max.x, max.y, max.z),
        GetOffsetFromEntityInWorldCoords(veh, min.x, min.y, max.z), GetOffsetFromEntityInWorldCoords(veh, max.x, min.y, max.z),
    }
end

--- IS_VEHICLE_ROUGHLY_FACING_THIS_DIRECTION: the heading within half the range either side (strictly).
local function roughlyFacing(veh, ideal, range)
    local h = GetEntityHeading(veh)
    local up, low = ideal + range / 2, ideal - range / 2
    if up > 360 then up = up - 360 end
    if low < 0 then low = low + 360 end
    if up > low then return h < up and h > low end
    return h < up or h > low
end

local function drive(ped, veh, to, reverse)
    TaskVehicleDriveToCoord(ped, veh, to.x, to.y, to.z, (RUN.driveSpeed or 5.0) + 0.0,
        reverse and (RUN.styleReverse or 2) or (RUN.styleStraight or 0), GetEntityModel(veh),
        RUN.drivingMode or 262144, (RUN.targetRadius or 1.0) + 0.0, (RUN.straightLine or 100.0) + 0.0)
end

local function taskOngoing(ped, task)
    local s = GetScriptTaskStatus(ped, task)
    return s == 0 or s == 1
end

local function hideHud()
    HideHudAndRadarThisFrame()
end

-- ---- scene 3 (DO_REAL_GARAGE_CAR_ENTER_CUTSCENE / DO_GARAGE_CAR_ENTER_THIS_CUTSCENE) ------------------------

local function realScene(a)
    local building = Prop.building(a.property)
    local s3 = Prop.scene(3, building)
    if not (s3 and s3.ok) then return end            -- their Private_Get_net_realty_3_scene FALSE: straight on
    local scene = s3.scene
    local extras = D.real and D.real[tostring(a.property)] or {}
    local veh = a.veh
    -- #1629282: building 6's door leaves a gap at the top; a copy of the old door covers it (made out of sight).
    if extras.cover and loadModel(joaat(extras.cover.model)) then
        local c, r = Prop.vec(extras.cover.pos), Prop.vec(extras.cover.rot)
        a.cover = CreateObject(joaat(extras.cover.model), c.x, c.y, c.z, false, false, true)
        SetEntityRotation(a.cover, r.x, r.y, r.z, 2, true)
        FreezeEntityPosition(a.cover, true)
        SetEntityCollision(a.cover, false, false)
        SetModelAsNoLongerNeeded(joaat(extras.cover.model))
    end
    local function frame(stage)
        if extras.occlusionOff then DisableOcclusionThisFrame() end
        if stage < 2 then Citizen.InvokeNative(DISABLE_HDTEX_THIS_FRAME) end
        if stage >= 2 then hideHud() end
        realCarStep(a)
    end
    -- INIT: the clone 20 m under the car, its peds, lights as the car's.
    local p = GetEntityCoords(veh)
    a.clone = takeClone(veh, p - vector3(0.0, 0.0, RUN.cloneDown or 20.0), GetEntityHeading(veh))
    FreezeEntityPosition(a.clone, false)
    SetEntityCollision(a.clone, true, true)
    a.peds = clonePeds(veh, a.clone, false)
    lightsLike(veh, a.clone)
    StartAudioScene(RUN.audioScene or 'DLC_MPHEIST_DRIVE_INTO_GARAGE_SCENE')
    Sounds.heard('scene:' .. (RUN.audioScene or 'DLC_MPHEIST_DRIVE_INTO_GARAGE_SCENE'))
    -- LOAD_CUT (DISABLE_HDTEX_THIS_FRAME every frame before the door stage)
    waitPeds(a.peds, function()
        Citizen.InvokeNative(DISABLE_HDTEX_THIS_FRAME)
        if extras.occlusionOff then DisableOcclusionThisFrame() end
    end)
    if a.aborted then return end
    hideLocalPlayer()
    -- TRIGGER_CUT
    if DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then SetEntityCanBeDamaged(veh, false) end
    startMpCutscene()
    Prop.control(false)
    local reset = scene.mplacers and scene.mplacers['0']
    if reset then
        local r = Prop.vec(reset.vpos)
        SetEntityCoords(a.clone, r.x, r.y, r.z, false, false, false, false)
        SetEntityHeading(a.clone, (reset.frot or 0) + 0.0)
        SetVehicleOnGroundProperly(a.clone)
    end
    if a.cover and RUN.coverCut then
        local c, r = RUN.coverCut.pos, RUN.coverCut.rot
        SetEntityCoords(a.cover, c[1] + 0.0, c[2] + 0.0, c[3] + 0.0, false, false, false, false)
        SetEntityRotation(a.cover, r[1] + 0.0, r[2] + 0.0, r[3] + 0.0, 2, true)
        FreezeEntityPosition(a.cover, true)
        SetEntityCollision(a.cover, false, false)
    end
    a.fadeAt = GetGameTimer() + (RUN.fadeDelay or 250)
    local pan = scene.mpans and scene.mpans['0']
    if pan then Prop.pan(pan, 1000.0) end
    a.log('cut')
    local markers = scene.mmarkers or {}
    local gotoA, gotoRev, gotoB = markers['0'] and Prop.vec(markers['0'].vpos), markers['1'] and Prop.vec(markers['1'].vpos),
        markers['2'] and Prop.vec(markers['2'].vpos)
    local area = scene.mangareas and scene.mangareas['0']
    local driver = a.peds[1] and a.peds[1].seat == -1 and a.peds[1].ped or nil
    local stage, t0, warped = 2, GetGameTimer(), false
    local nearA2 = (RUN.nearA2Models or {})[string.lower(GetDisplayNameFromVehicleModel(GetEntityModel(veh)) or '')] or RUN.nearA2 or 16.0
    while not a.aborted do
        frame(stage)
        local now = GetGameTimer()
        if stage == 2 then                                     -- WAIT_FOR_OPEN_DOOR
            if now - t0 > (RUN.skipShort or 5000) then break end
            requestDoor(building, true, a.driver)
            if doorIs(building, true) then
                if driver and not IsPedInjured(driver) and gotoA then drive(driver, a.clone, gotoA, false) end
                if DoesEntityExist(veh) then PlaySoundFromEntity(-1, RUN.revs and RUN.revs[1] or 'Engine_Revs', veh,
                    RUN.revs and RUN.revs[2] or 'DLC_HEISTS_GENERIC_SOUNDS', false, 0) end
                Sounds.heard('Engine_Revs')
                a.log('door open, driving to A')
                stage, t0 = 3, now
            else
                if not warped and gotoA then
                    local c = GetEntityCoords(a.clone)
                    local toward = GetHeadingFromVector_2d(gotoA.x - c.x, gotoA.y - c.y)
                    if not roughlyFacing(a.clone, toward, RUN.facingRange or 30.0) and reset then
                        local r = Prop.vec(reset.vpos)
                        SetEntityCoords(a.clone, r.x, r.y, r.z, false, false, false, false)
                        SetEntityHeading(a.clone, (reset.frot or 0) + 0.0)
                        SetVehicleOnGroundProperly(a.clone)
                    end
                    warped = true
                end
                if driver and not IsPedInjured(driver) and area and gotoRev and not taskOngoing(driver, TASK_DRIVE) then
                    local v0, v1 = Prop.vec(area.vpos0), Prop.vec(area.vpos1)
                    local z = math.min(v0.z, v1.z)
                    for _, c in ipairs(topCorners(a.clone)) do
                        if IsPointInAngledArea(c.x, c.y, c.z, v0.x, v0.y, z, v1.x, v1.y, z + (area.fheight or 0),
                            (area.fwidth or 1) + 0.0, false, true) then
                            drive(driver, a.clone, gotoRev, true)
                            break
                        end
                    end
                end
            end
        elseif stage == 3 then                                 -- WAIT_FOR_INSIDE
            if now - t0 > (RUN.skipLong or 10000) then break end
            local c = GetEntityCoords(a.clone)
            local d2 = gotoA and ((c.x - gotoA.x) ^ 2 + (c.y - gotoA.y) ^ 2 + (c.z - gotoA.z) ^ 2) or 0
            if d2 < nearA2 then
                if driver and not IsPedInjured(driver) and gotoB then drive(driver, a.clone, gotoB, false) end
                a.log('at A, driving to B')
                stage, t0 = 4, now
            end
        elseif stage == 4 then                                 -- WAIT_FOR_CLOSE_DOOR
            if now - t0 > (RUN.skipLong or 10000) then break end
            requestDoor(building, false, a.driver)
            if doorIs(building, false) then
                a.log('door closed')
                stage, t0 = 5, now
            end
        elseif stage == 5 then                                 -- WAIT_FOR_CLOSE_DOOR_beat
            if now - t0 > (RUN.beat or 666) then break end
        end
        Wait(0)
    end
    -- COMPLETE: the clones go (DELETE_CLONED_ENTITIES_AND_CLEAR_REQUESTS), the audio scene stops; the door is
    -- asked shut whatever happened (RESET_GARAGE_CUTSCENE's REQUEST_GARAGE_DOOR_CLOSE).
    requestDoor(building, false, a.driver)
    told[building] = nil
    deleteScene(a)
end

-- ---- the fake drive-in (DO_FAKE_GARAGE_CAR_ENTER_THIS_CUTSCENE) ----------------------------------------------

local function fakeScene(a)
    local data = Prop.t('GET_MP_FAKE_GARAGE_DRIVE_DATA', Prop.building(a.property))
    if not data or Prop.isZero(data.vstartpoint) then return end
    local veh = a.veh
    local start, finish = Prop.vec(data.vstartpoint), Prop.vec(data.vendpoint)
    local r0, r1 = Prop.vec(data.vstartrotation), Prop.vec(data.vendrotation)
    -- Reversing in (within 45 degrees of the way out): the clone turned round, not on a bike.
    local ent = Prop.entrances(a.property)[(a.entrance or 0) + 1]
    local l = ent and ent.locatedetails
    if l and Prop.headingOk(GetEntityHeading(veh), (l.fenterheading or 0) - 180, 45) and not IsPedOnAnyBike(PlayerPedId()) then
        r0 = vector3(-r0.x, -r0.y, r0.z + 180.0)
        r1 = vector3(-r1.x, -r1.y, r1.z + 180.0)
    end
    -- INIT: the clone at their start point, put on the ground to find how high it sits, then 10 m under.
    a.clone = takeClone(veh, start, r0.z)
    FreezeEntityPosition(a.clone, false)
    SetVehicleOnGroundProperly(a.clone)
    local offset = GetEntityCoords(a.clone).z - start.z
    if math.abs(offset) > 3.0 then offset = 0.0 end
    SetEntityCollision(a.clone, false, false)
    FreezeEntityPosition(a.clone, true)
    SetEntityCoords(a.clone, start.x, start.y, start.z - 10.0, false, false, false, false)
    a.peds = clonePeds(veh, a.clone, true)
    lightsLike(veh, a.clone)
    -- START: the peds streamed (5 s at most), then 250 ms on the car fades.
    waitPeds(a.peds)
    if a.aborted then return end
    a.fadeAt = GetGameTimer() + (RUN.fadeDelay or 250)
    while not a.aborted and not a.faded do
        realCarStep(a)
        if not a.driver then a.faded = true end
        Wait(0)
    end
    -- MAKE_PLAYER_SAFE_FOR_MP_CUTSCENE(FALSE, FALSE, TRUE, TRUE) and START_MP_CUTSCENE.
    Prop.control(false)
    SetUserRadioControlEnabled(false)
    startMpCutscene()
    local cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamCoord(cam, data.vcamcoord1.x, data.vcamcoord1.y, data.vcamcoord1.z)
    SetCamRot(cam, data.vcamrot1.x, data.vcamrot1.y, data.vcamrot1.z, 2)
    SetCamFov(cam, (data.fcamfov1 or 50) + 0.0)
    a.cams = { cam }
    if not Prop.isZero(data.vcamcoord2) then
        -- SET_CAM_PARAMS(cam, coord2, rot2, fov2, duration + 2000, graph, graph): the same camera moving.
        SetCamParams(cam, data.vcamcoord2.x, data.vcamcoord2.y, data.vcamcoord2.z, data.vcamrot2.x, data.vcamrot2.y,
            data.vcamrot2.z, (data.fcamfov2 or 50) + 0.0, (data.icamduration or 0) + 2000, data.camgraphtype or 1,
            data.camgraphtype or 1, 2)
    end
    SetCamFarClip(cam, 1000.0)
    ShakeCam(cam, 'HAND_SHAKE', (data.fcamshake or 0) + 0.0)
    RenderScriptCams(true, false, 0, true, false)
    Sounds.garageDoor(false)     -- their PLAY_ENTER_GARGE_OPENING_SOUND, as the cutscene starts
    a.log('cut')
    local t0 = GetGameTimer()
    local dur = (data.fduration or 1800) + 0.0
    local camEnd = (data.icamduration or 0) + 2600
    while not a.aborted do
        local t = GetGameTimer() - t0
        local k = math.min(t / dur, 1.0)
        local pos = start + (finish - start) * k
        SetEntityCoordsNoOffset(a.clone, pos.x, pos.y, pos.z + offset, false, false, false)
        SetEntityRotation(a.clone, r0.x + (r1.x - r0.x) * k, r0.y + (r1.y - r0.y) * k, r0.z + (r1.z - r0.z) * k, 2, true)
        SetEntityCollision(a.clone, false, false)
        FreezeEntityPosition(a.clone, true)
        hideHud()
        realCarStep(a)
        if t > dur and t > camEnd then break end
        Wait(0)
    end
    deleteScene(a)
end

-- ---- the faded drive-in (RUN_FADED_OUT_GARAGE_CAR_ENTER) -------------------------------------------------------

local function fadedEntry(a)
    DoScreenFadeOut(500)
    Prop.control(false)
    local t = GetGameTimer() + 3000
    while not IsScreenFadedOut() and GetGameTimer() < t and not a.aborted do hideHud() Wait(0) end
    a.fadeAt = GetGameTimer() + (RUN.fadeDelay or 250)
    while not a.aborted and not a.faded do
        realCarStep(a)
        if not a.driver then a.faded = true end
        hideHud()
        Wait(0)
    end
    SetUserRadioControlEnabled(false)
    startMpCutscene()
    Sounds.garageDoor(false)     -- their PLAY_ENTER_GARGE_OPENING_SOUND
    a.log('faded')
end

-- ---- running one ------------------------------------------------------------------------------------------

local logs = {}
local finish

--- Play the drive-in of `property` for the car `veh` (driver: this player drives it). Ends faded out.
--- Returns false if it was aborted (death).
local function play(property, entrance, veh, driver)
    local a = { property = property, entrance = entrance, veh = veh, driver = driver, t0 = GetGameTimer() }
    a.log = function(what) logs[#logs + 1] = { GetGameTimer() - a.t0, what } end
    logs = {}
    active = a
    Prop.me.driveInScene = true
    local kind = DriveIn.kind(property, veh)
    a.kind = kind
    a.log('start ' .. kind)
    if driver and DoesEntityExist(veh) then
        -- PROP_ENTER_STAGE_VEHICLE: Deluxo / Oppressor Mk II hover off, projectiles stuck to it cleared, doors locked.
        local m = GetEntityModel(veh)
        if m == joaat('deluxo') or m == joaat('oppressor2') then
            Citizen.InvokeNative(SET_DISABLE_HOVER_MODE_FLIGHT, veh, true)
            Citizen.InvokeNative(SET_SPECIAL_FLIGHT_MODE_TARGET_RATIO, veh, 0.0)
        end
        if HasVehicleGotProjectileAttached(PlayerPedId(), veh, 0, 0) then
            local c = GetEntityCoords(veh)
            ClearAreaOfProjectiles(c.x, c.y, c.z, 5.0, 0)
        end
        if NetworkHasControlOfEntity(veh) then
            SetEntityCanBeDamaged(veh, false)
            SetEntityInvincible(veh, true)
            SetVehicleDoorsLocked(veh, VEHICLELOCK_LOCKED)
        end
    end
    if kind == 'faded' then fadedEntry(a)
    elseif kind == 'real' then realScene(a)
    else fakeScene(a) end
    if a.aborted then
        finish(a, true)
        return false, a
    end
    -- After the scene: DO_SCREEN_FADE_OUT(500) (from the faded entry: already out), PLAY_ENTERING_GARAGE_SOUND.
    Prop.fadeOut(500)
    a.log('faded out')
    Sounds.garageDoor(true, property)
    -- The car stays faded and under the map until the server takes it (a passenger's game waits for the driver).
    a.waiting = true
    return true
end

--- The scene is over and the player is inside (or it failed): let go of the car and the cutscene state.
function finish(a, restore)
    if not a then return end
    deleteScene(a)
    if restore and DoesEntityExist(a.veh) then restoreCar(a.veh, a.under) end
    Prop.endCams()
    if a.cams then for _, c in ipairs(a.cams) do if DoesCamExist(c) then DestroyCam(c, false) end end end
    DriveIn.endCutscene()
    SetUserRadioControlEnabled(true)
    if active == a then active = nil end
    Prop.me.driveInScene = nil
end

-- ---- the drive-in ---------------------------------------------------------------------------------------

-- Ours (Joe, 2026-11-17): after driving into the garage the player gets out of the car (theirs leaves you
-- sitting in it). Getting back in and accelerating still drives it out.
local function getOut()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and Prop.me.part == 'garage' then
        Prop.me.exitCooldown = GetGameTimer() + 3000
        TaskLeaveVehicle(ped, veh, 0)
    end
end

local function backOutside(a)
    Prop.me.interiorStarting = nil
    finish(a, true)
    SetEntityVisible(PlayerPedId(), true, false)
    Scenes.cleanup()
    Prop.fadeIn(500)
    Prop.me.stage = 'outside'
end

function Prop.driveIn(property, entrance, veh)
    if Prop.me.stage ~= 'outside' then return end
    if REFUSED_CLASSES[GetVehicleClass(veh)] then
        Prop.help('MP_PROP_IVD_VEH')
        Prop.me.buzzerCooldown = GetGameTimer() + 4000
        Prop.me.buzzerHeld = true
        return
    end
    Prop.me.stage = 'busy'
    Block.starting()
    local props = lib.getVehicleProperties(veh)
    props.pdDamage = Damage.read(veh)
    props.windows = Damage.oxWindows(veh, props.windows)
    Damage.withRecipe(veh, props.pdDamage, props)     -- made already while driving, unless just dented
    local r = lib.callback.await('pd_property:driveIn', false, property, entrance, VehToNet(veh), props,
        GetVehicleClass(veh), Prop.version)
    if not r or not r.ok then
        local label = r and (r.label or (r.reason == 'WANTED' and 'CUST_GAR_WH') or (r.reason == 'FULL' and 'MP_PROP_GAR_FULL'))
        if label and DoesTextLabelExist(label) then Prop.help(label) end
        Prop.me.interiorStarting = nil
        Prop.me.stage = 'outside'
        Prop.me.buzzerCooldown = GetGameTimer() + 4000
        Prop.me.buzzerHeld = true
        return
    end
    if not play(property, entrance, veh, true) then
        TriggerServerEvent('pd_property:server:driveInAbort')
        backOutside(nil)
        return
    end
    local a = active
    local arrived = lib.callback.await('pd_property:arriveByCar', false)
    if not arrived or not arrived.ok then
        TriggerServerEvent('pd_property:server:driveInAbort')
        backOutside(a)
        return
    end
    finish(a, false)
    SetEntityVisible(PlayerPedId(), true, false)
    if arrived.real and DoesEntityExist(veh) and IsPedInVehicle(PlayerPedId(), veh, false) then
        -- Ours: the car itself was moved in with us in it (server/garage.lua "the real car"): park it on its spot.
        Prop.carTo(veh, arrived.at, false)
        Block.run(property)
    else
        Prop.boardCar(arrived.net, arrived.at, arrived.seat, function() Block.run(property) end)
    end
    Prop.me.stage = 'inside'
    Prop.me.property, Prop.me.part = property, 'garage'
    Prop.waitGarageDressed()
    Scenes.cleanup()
    Prop.me.exitCooldown = GetGameTimer() + 4000
    SetGameplayCamRelativeHeading(0.0)
    Wait(500)
    Prop.fadeIn(500)
    getOut()
end

-- A player in the car someone else is driving in: the same scene on this game (theirs runs it for each player in
-- the car), then the fade, then server/garage.lua seats them in the garage copy (pd_property:client:droveIn).
RegisterNetEvent('pd_property:client:driveInScene', function(property, entrance, net)
    local veh = NetworkDoesEntityExistWithNetworkId(net) and NetToVeh(net) or 0
    local ped = PlayerPedId()
    if veh == 0 or not IsPedInVehicle(ped, veh, false) or GetPedInVehicleSeat(veh, -1) == ped then return end
    if Prop.me.stage ~= 'outside' then return end
    Menu.close()
    Prop.me.stage = 'busy'
    local ok, a0 = play(property, entrance, veh, false)
    if not ok then
        -- Died mid-scene (the server's abort brings its own way back: DriveIn.abortPassenger).
        if not (a0 and a0.serverAbort) then backOutside(nil) end
        return
    end
    -- No word from the driver's game (it was refused or they left): back out after a while.
    local a = active
    SetTimeout(30000, function()
        if active == a and a and a.waiting then DriveIn.abortPassenger() end
    end)
end)

--- The drive-in this passenger was watching won't happen (the driver's arrival failed, they died or left).
function DriveIn.abortPassenger()
    local a = active
    if a then a.aborted, a.serverAbort = true, true end
    CreateThread(function()
        while a and Prop.me.driveInScene and not a.waiting do Wait(0) end
        local veh = a and a.veh
        local ped = PlayerPedId()
        if a then finish(a, false) end
        if veh and DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then restoreCar(veh) end
        -- The car is gone or still under the map: stand at the garage entrance instead.
        local inCar = veh and DoesEntityExist(veh) and IsPedInVehicle(ped, veh, false) and GetEntityCoords(veh).z > 0
            and not IsEntityPositionFrozen(veh)
        if not inCar and a then
            local ent = Prop.entrances(a.property)[(a.entrance or 0) + 1]
            if ent then
                local p = Prop.vec(ent.ventrancemarkerloc)
                if veh and IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
                Prop.warp(p, (ent.locatedetails and ent.locatedetails.fenterheading or 0) + 180.0, true)
            end
        end
        backOutside(nil)
    end)
end

RegisterNetEvent('pd_property:client:driveInAbort', function()
    if Prop.me.driveInScene or (Prop.me.stage == 'busy' and active) then DriveIn.abortPassenger() end
end)

-- The server put the car in the garage: a passenger's game takes them in (after their own scene).
RegisterNetEvent('pd_property:client:droveIn', function(property, net, at, seat, real)
    local t = GetGameTimer() + 20000
    while active and not active.waiting and GetGameTimer() < t do Wait(0) end
    local a = active
    Menu.close()
    Prop.me.stage = 'busy'
    Prop.fadeOut(300)
    finish(a, false)
    Sounds.garageDoor(true, property)
    SetEntityVisible(PlayerPedId(), true, false)
    Block.starting()
    local veh = real and NetworkDoesEntityExistWithNetworkId(net) and NetToVeh(net) or 0
    if veh ~= 0 and IsPedInVehicle(PlayerPedId(), veh, false) then
        -- The car itself, moved in with us in it (server/garage.lua "the real car"): the garage loaded round it.
        Prop.carTo(veh, at, false)
        Block.run(property)
    else
        Prop.boardCar(net, at, seat, function() Block.run(property) end)
    end
    Prop.me.stage = 'inside'
    Prop.me.property, Prop.me.part = property, 'garage'
    Prop.waitGarageDressed()
    Scenes.cleanup()
    Prop.me.exitCooldown = GetGameTimer() + 4000
    Prop.fadeIn(500)
    getOut()
end)

-- Another player's car that stayed outside after a drive-in that didn't happen (its driver left): whoever controls
-- it now puts it back.
-- The server asks the game controlling a car left under the street to put it back (server/garage.lua, bringBack).
RegisterNetEvent('pd_property:client:restoreCar', function(net)
    if type(net) ~= 'number' or not NetworkDoesEntityExistWithNetworkId(net) then return end
    local veh = NetToVeh(net)
    if active and active.veh == veh then return end
    restoreCar(veh)
end)

AddStateBagChangeHandler('pdDriveInFrom', nil, function(bagName, _, value)
    if value then return end
    local ent = GetEntityFromStateBagName(bagName)
    if ent ~= 0 and NetworkHasControlOfEntity(ent) and IsEntityPositionFrozen(ent) and not (active and active.veh == ent) then
        FreezeEntityPosition(ent, false)
        NetworkFadeInEntity(ent, true)
    end
end)

-- Dying mid-scene: no drive-in (their RESET_GARAGE_CAR_ENTER_CUTSCENE when the player isn't OK); the car comes back
-- up where it was.
AddEventHandler('pd_core:client:localPlayerDied', function()
    local a = active
    if not a then return end
    a.aborted = true
    if a.waiting then
        -- The fade and the save are under way: arriveByCar decides (the server checks the driver is alive).
        return
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    dropReady()
    if active then finish(active, true) end
    DriveIn.endCutscene()
end)

--- Dev: the last drive-in's timeline ({ ms, what }...), the scene playing, the doors of `building`.
--- A car leaving the garage by scene 6 (client/garage.lua afterDriveOut): their MP_PROP_INT_REQUEST_EXT_DOOR_OPEN, set
--- as the scene starts and cleared in its cleanup, which their exterior script turns into REQUEST_GARAGE_DOOR_OPEN /
--- _CLOSE. The door has been in the door system (locked) since the drive-in came (2026-12-07): before this the
--- leaving car stopped at the shut door. The driver passes it on to the street, as a drive-in does.
--- Shutting waits (on its own thread) until `veh` is 6 m clear of the door, 15 s at most: the scene hands the car
--- back 5 m out, still under the door.
function DriveIn.exitDoor(building, open, veh)
    DriveIn.registerDoors(building)
    if open then requestDoor(building, true, true) return end
    CreateThread(function()
        local d = garageDoor(building)
        local t = GetGameTimer() + 15000
        while d and veh and DoesEntityExist(veh) and GetGameTimer() < t
            and #(GetEntityCoords(veh) - Prop.vec(d.pos)) < 6.0 do
            Wait(100)
        end
        requestDoor(building, false, true)
        told[building] = nil
    end)
end

function DriveIn.doorIs(building, open) return doorIs(building, open) end

-- Another player's drive-in moves this building's garage door (pd_property:server:garageDoor): it opens and shuts
-- here too, with nothing driving through (their clone is theirs alone, as in Online). Shut again after 20 s if the
-- close never comes (they left the game mid-scene).
local doorTimers = {}
RegisterNetEvent('pd_property:client:garageDoor', function(building, open)
    if type(building) ~= 'number' or active then return end
    DriveIn.registerDoors(building)
    requestDoor(building, open)
    local mine = (doorTimers[building] or 0) + 1
    doorTimers[building] = mine
    if open then
        SetTimeout(20000, function() if doorTimers[building] == mine then requestDoor(building, false) end end)
    end
end)

exports('devDriveIn', function(building)
    local doors = {}
    local b = building and D.buildings and D.buildings[tostring(building)]
    for _, d in ipairs(b and b.doors or {}) do
        doors[#doors + 1] = { i = d.i, hash = d.hash, state = DoorSystemGetDoorState(d.hash),
            ratio = DoorSystemGetOpenRatio(d.hash), registered = IsDoorRegisteredWithSystem(d.hash) }
    end
    return { log = logs, active = active and { kind = active.kind, waiting = active.waiting, under = active.under } or false,
        doors = doors, inCutscene = inCutscene }
end)
