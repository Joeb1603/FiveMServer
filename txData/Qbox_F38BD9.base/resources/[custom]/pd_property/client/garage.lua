-- The garage, client side:
--   * garage cars (entity state bag pdGarageCar) are dressed in their saved properties by whichever client
--     controls them, and kept frozen until someone sits in them (their freeze-until-entered); re-applied
--     whenever control moves (CLAUDE.md's ownership rule);
--   * driving a garage car into the garage's exit (garage.autoExitLoc) drives it out (their
--     CAN_PLAYER_DRIVE_OUT_OF_GARAGE): the server makes the car outside with the player in it and the
--     building's scene 6 plays (their cut camera, the car driven 5 m/s to its drive-to point);
--   * driving into a garage entrance you own (IS_PLAYER_DRIVING_INTO_PROPERTY_GARAGE, called from
--     exterior.lua) stores the car: their fake drive-in (GET_MP_FAKE_GARAGE_DRIVE_DATA: a clone of the car
--     moved from their start to end point between their two cameras), then the player sits in it in the
--     garage.

local dressed = {}     -- entity -> key of what was applied
local dressing = {}    -- entity -> true while its damage goes back on (hidden meanwhile)
local copySince = {}   -- entity -> since when this game has a restored car of another player's game

local function garageCars()
    local out = {}
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local st = Entity(veh).state.pdGarageCar
        if st then out[#out + 1] = { veh = veh, st = st } end
    end
    return out
end

CreateThread(function()
    while true do
        local inside = LocalPlayer.state.pdProperty
        -- Not until their BLOCK_SCENARIOS_FOR_INTERIOR has cleared the interior (client/block.lua): its
        -- CLEAR_AREA takes every decal in the garage, so the cars' scrapes and holes are made after it.
        if inside and not Prop.me.interiorStarting then
            for _, c in ipairs(garageCars()) do
                local veh, st = c.veh, c.st
                local restored = (Entity(veh).state.pdDmgBy or -1) ~= -1
                if not NetworkHasControlOfEntity(veh) then
                    if restored and not copySince[veh] then copySince[veh] = GetGameTimer() end
                else
                    local key = st.key .. ':' .. st.display
                    if st.real and dressed[veh] ~= key then
                        -- Ours: the real car driven in (server/garage.lua "the real car") keeps its own look: never
                        -- dressed from its record. Shown again (the drive-in faded it out for everyone) and let go of.
                        dressed[veh] = key
                        if not IsEntityVisible(veh) or GetEntityAlpha(veh) < 255 then NetworkFadeInEntity(veh, true) end
                        SetEntityVisible(veh, true, false)
                        SetEntityCanBeDamaged(veh, true)
                        SetEntityInvincible(veh, false)
                        SetVehicleDoorsLocked(veh, 1)
                        SetVehicleEngineOn(veh, false, true, false)
                    elseif dressed[veh] ~= key and restored and copySince[veh] and GetGameTimer() - copySince[veh] > 3000 then
                        -- Another player's game had put it back and it stood here all along; only the control moved
                        -- here (they left). It is as it should be: dressed again it would vanish for a moment, its
                        -- dents doubled, from what it was when it was made.
                        dressed[veh] = key
                    elseif dressed[veh] ~= key then
                        dressed[veh] = key
                        dressing[veh] = true
                        Damage.hold(veh, true)
                        -- Hidden until its dents are back, so nobody sees them appear; but only with the screen
                        -- live. Under a fade the fade hides it, and a hidden car's dent hits under a fade mostly
                        -- don't land (the Premier's came back 44 mm off its record hidden, 8 mm shown;
                        -- transparent, 29: 2026-12-04): the garage showed cars barely dented, and which ones
                        -- varied.
                        local faded = IsScreenFadedOut() or IsScreenFadingOut()
                        if not faded then SetEntityVisible(veh, false, false)
                        else Damage.mute('garage', true) end      -- its tyres and glass, unheard (damage.lua)
                        CreateThread(function()
                            -- Made and restored before, but new to this game (back from the apartment): its damage
                            -- as it is saved now, not as it was when the garage was made.
                            local props = restored and Damage.latest(veh, st.props) or st.props
                            Damage.dress(veh, props)
                            SetVehicleOnGroundProperly(veh)
                            SetVehicleEngineOn(veh, false, true, false)
                            Damage.apply(veh, props)
                            Damage.hold(veh, false)
                            -- Control moved on in the middle of it: whoever has it does it, this game too if it comes back.
                            if DoesEntityExist(veh) and Entity(veh).state.pdDmgBy == -1 then dressed[veh] = nil end
                            if DoesEntityExist(veh) then SetEntityVisible(veh, true, false) end
                            dressing[veh] = nil
                        end)
                    end
                    -- Frozen until someone sits in it.
                    local occupied = not IsVehicleSeatFree(veh, -1)
                    FreezeEntityPosition(veh, not occupied)
                end
            end
            for veh in pairs(copySince) do if not DoesEntityExist(veh) then copySince[veh] = nil end end
            for veh in pairs(dressed) do if not DoesEntityExist(veh) then dressed[veh] = nil end end
            Wait(250)
        else
            if next(dressed) then dressed = {} end
            if next(copySince) then copySince = {} end
            Wait(1000)
        end
    end
end)

--- Wait (up to `ms`) until the garage has made all its cars, this game has each, and each is dressed with
--- its damage, so a fade-in never shows one appearing or its dents going on.
function Prop.waitGarageDressed(ms)
    local t = GetGameTimer() + (ms or 5000)
    local nets
    while GetGameTimer() < t do
        nets = lib.callback.await('pd_property:garageMade', false)
        if nets then break end
        Wait(100)
    end
    while GetGameTimer() < t do
        local busy = false
        for _, net in ipairs(nets or {}) do
            local veh = NetworkDoesEntityExistWithNetworkId(net) and NetToVeh(net) or 0
            if veh == 0 or not DoesEntityExist(veh) or dressing[veh] or Entity(veh).state.pdDmgBy == -1
                or (NetworkHasControlOfEntity(veh) and not dressed[veh]) or Damage.busy(veh) then busy = true break end
        end
        if not busy then
            -- Their dents, put back where the screen is live under a cover (client/damage.lua).
            local vehs = {}
            for _, net in ipairs(nets or {}) do vehs[#vehs + 1] = NetToVeh(net) end
            Damage.liveCover(vehs, 4000)
            Damage.mute('garage', false)
            return true
        end
        Wait(50)
    end
    Damage.mute('garage', false)
    return false
end

-- ---- driving out ----------------------------------------------------------------------------------

--- Ours: the real car driven in or out (server/garage.lua "the real car") with this player in it. Its game loads
--- the place round `at` = { x, y, z, h } (the garage's interior, or with `outside` the street, as Prop.warp does for
--- a ped), and the game that controls it puts it on the spot there, on its wheels and frozen (garage cars are
--- frozen until someone sits in them; the dresser lets it go). Every rider's game marks it as the car it rode in
--- with (Damage.exact: its decals are its own, no holes drawn on it).
function Prop.carTo(veh, at, outside)
    local pos = vector3(at.x, at.y, at.z)
    Damage.exact[veh] = true
    if NetworkHasControlOfEntity(veh) then
        FreezeEntityPosition(veh, true)
        SetEntityCoords(veh, pos.x, pos.y, pos.z, false, false, false, false)
        SetEntityHeading(veh, (at.h or GetEntityHeading(veh)) + 0.0)
    end
    if outside then
        NewLoadSceneStartSphere(pos.x, pos.y, pos.z, 50.0, 0)
        local t = GetGameTimer() + 10000
        while not IsNewLoadSceneLoaded() and GetGameTimer() < t do Wait(0) end
        NewLoadSceneStop()
    else
        local interior = GetInteriorAtCoords(pos.x, pos.y, pos.z)
        if interior ~= 0 then
            PinInteriorInMemory(interior)
            local t = GetGameTimer() + 5000
            while not IsInteriorReady(interior) and GetGameTimer() < t do Wait(0) end
        end
    end
    local t = GetGameTimer() + 8000
    RequestCollisionAtCoord(pos.x, pos.y, pos.z)
    while not HasCollisionLoadedAroundEntity(veh) and GetGameTimer() < t do
        RequestCollisionAtCoord(pos.x, pos.y, pos.z)
        Wait(0)
    end
    if NetworkHasControlOfEntity(veh) then
        if outside then ClearRoomForEntity(veh) end
        SetVehicleOnGroundProperly(veh)
    end
end

local function waitForEntity(net, ms)
    local t = GetGameTimer() + (ms or 5000)
    while GetGameTimer() < t do
        if NetworkDoesEntityExistWithNetworkId(net) then
            local e = NetToVeh(net)
            if e ~= 0 and DoesEntityExist(e) then return e end
        end
        Wait(0)
    end
end

--- Stand beside a car the server made (a spot `at` = {x, y, z, h}), wait for it, sit in `seat`.
local function boardCar(net, at, seat, afterWarp)
    if at then Prop.warp(vector3(at.x, at.y, at.z + 1.0), at.h) end
    if afterWarp then afterWarp() end
    local veh = net and waitForEntity(net, 8000)
    if not veh then return nil end
    local ped = PlayerPedId()
    local t = GetGameTimer() + 3000
    while not IsPedInVehicle(ped, veh, false) and GetGameTimer() < t do
        TaskWarpPedIntoVehicle(ped, veh, seat or -1)
        Wait(100)
    end
    return veh
end
Prop.boardCar = boardCar

--- After the server made the car outside: get in, dress it, play scene 6, give control back. real: the car is the
--- one this player sat in inside (server/garage.lua "the real car"), moved out with them in it: nothing to board or
--- dress, only the street to load round it.
local function afterDriveOut(net, property, props, withScene, at, seat, real)
    local veh
    local visit = Prop.me.visit
    if real then
        veh = waitForEntity(net, 3000)
        if veh and IsPedInVehicle(PlayerPedId(), veh, false) then
            Prop.carTo(veh, at, true)
            props = nil
            ClearRoomForEntity(PlayerPedId())
        else
            veh = boardCar(net, at, seat)
        end
    else
        veh = boardCar(net, at, seat)
    end
    if Prop.me.visit ~= visit then return end
    if veh then
        -- The car was made by the server: until this client has control, the drive-to task below does nothing
        -- (feedback 2026-11-17: the bike sat in the doorway for the whole scene).
        local t = GetGameTimer() + 2500
        while not NetworkHasControlOfEntity(veh) and GetGameTimer() < t do
            NetworkRequestControlOfEntity(veh)
            Wait(0)
        end
        FreezeEntityPosition(veh, false)
        if NetworkHasControlOfEntity(veh) and props and next(props) then
            Damage.mute('driveOut', true)
            Damage.dress(veh, props)
            Damage.apply(veh, props)     -- under the fade: its dents are on before anyone sees it
            Damage.waitSettled(veh, 4000)  -- and its headlight / hole bullets and scrapes, debris settled
            Damage.liveCover({ veh }, 4000)   -- and its dents, landed and topped up under a cover
            Damage.mute('driveOut', false)
        end
        SetVehicleEngineOn(veh, true, true, false)
    end
    if Prop.me.visit ~= visit then return end
    local s6 = withScene and Prop.scene(6, Prop.building(property))
    if veh and s6 and s6.ok and GetPedInVehicleSeat(veh, -1) == PlayerPedId() then
        local scene = s6.scene
        local cut = scene.mcuts and scene.mcuts['0']
        if cut then Prop.cut(cut) end
        local building = Prop.building(property)
        DriveIn.exitDoor(building, true)
        Prop.fadeIn(1000)
        -- The door open before the car moves (their WAIT_FOR_OPEN_DOOR, 5 s at most, as the drive-in).
        local tDoor = GetGameTimer() + 5000
        while not DriveIn.doorIs(building, true) and GetGameTimer() < tDoor do
            HideHudAndRadarThisFrame()
            Wait(0)
        end
        local driveTo = scene.mplacers and scene.mplacers['1']
        local start = GetEntityCoords(veh)
        if driveTo then
            local d = Prop.vec(driveTo.vpos)
            TaskVehicleDriveToCoord(PlayerPedId(), veh, d.x, d.y, d.z, 5.0, 0, GetEntityModel(veh), 16777216, 1.0, 100.0)
        end
        local t0 = GetGameTimer()
        local large = Prop.sizeType(property) == Prop.PROP_SIZE_TYPE_LARGE_APT
        while GetGameTimer() - t0 < 5000 and #(GetEntityCoords(veh) - start) < 5.0 and Prop.me.visit == visit do
            HideHudAndRadarThisFrame()
            Wait(0)
        end
        if Prop.me.visit == visit then ClearPedTasks(PlayerPedId()) end
        RenderScriptCams(false, large, large and 6000 or 0, true, false)
        Prop.destroyCams()
        DriveIn.exitDoor(building, false, veh)   -- their cleanup's CLEAR_BIT: shuts behind the car
    else
        Prop.fadeIn(500)
    end
    if Prop.me.visit ~= visit then return end
    SetGameplayCamRelativeHeading(0.0)
    SetGameplayCamRelativePitch(0.0, 1.0)
    Scenes.cleanup()
end

local function driveOut(veh)
    local property, visit = Prop.me.property, Prop.me.visit
    Prop.me.stage = 'busy'
    Prop.control(false)
    Prop.fadeOut(500)
    local r = lib.callback.await('pd_property:driveOut', false, VehToNet(veh))
    if Prop.me.visit ~= visit then return end
    if not r or not r.ok then
        Prop.fadeIn(500)
        Prop.control(true)
        Prop.me.stage = 'inside'
        Prop.me.exitCooldown = GetGameTimer() + 3000
        return
    end
    Prop.me.stage = 'busy'
    Prop.me.property, Prop.me.part = nil, nil
    Sounds.exitStart()
    Sounds.garageDoor(false)     -- their PLAY_EXITING_GARAGE_SOUND
    afterDriveOut(r.net, property, r.props, r.scene, r.at, r.seat, r.real)
    if Prop.me.visit ~= visit then Sounds.exitDone() return end
    Prop.me.stage = 'outside'
    Prop.me.buzzerCooldown = GetGameTimer() + 3000
    Prop.me.buzzerHeld = true
    Sounds.exitDone()
end

-- A passenger of a car someone else drove out.
RegisterNetEvent('pd_property:client:droveOut', function(net, property, props, _withScene, at, seat, real)
    Menu.close()
    Prop.me.stage = 'busy'
    local visit = Prop.me.visit
    Prop.me.property, Prop.me.part = nil, nil
    Prop.fadeOut(300)
    Sounds.exitStart()
    Sounds.garageDoor(false)
    Prop.run(afterDriveOut, net, property, props, false, at, seat, real)
    if Prop.me.visit == visit then Prop.me.stage = 'outside' end
    Sounds.exitDone()
end)

-- Their interior loop: sitting in a garage car as its driver with the engine running (any bicycle),
-- accelerate or brake drives it out; both are disabled so the car never moves inside the garage.
local INPUT_VEH_ACCELERATE, INPUT_VEH_BRAKE = 71, 72

CreateThread(function()
    while true do
        local ped = PlayerPedId()
        if Prop.me.stage == 'inside' and Prop.me.part == 'garage' and IsPedInAnyVehicle(ped, false) then
            local veh = GetVehiclePedIsIn(ped, false)
            if GetPedInVehicleSeat(veh, -1) == ped and Entity(veh).state.pdGarageCar then
                DisableControlAction(0, INPUT_VEH_ACCELERATE, true)
                DisableControlAction(0, INPUT_VEH_BRAKE, true)
                local running = GetIsVehicleEngineRunning(veh) or GetVehicleClass(veh) == 13
                if running and (Prop.me.exitCooldown or 0) < GetGameTimer()
                    and (IsDisabledControlPressed(0, INPUT_VEH_ACCELERATE) or IsDisabledControlPressed(0, INPUT_VEH_BRAKE)) then
                    Prop.run(driveOut, veh)
                end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

-- ---- driving in (the scenes: client/drivein.lua) ----------------------------------------------------

--- IS_PLAYER_DRIVING_INTO_PROPERTY_GARAGE: the middle of the car's front (or back, reversing) is in the
--- entrance's locate, the car faces the entry heading within 45 degrees and moves that way.
function Prop.drivingInto(veh, ent)
    local l = ent.locatedetails
    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local midZ = (min.z + max.z) / 2
    local function inArea(offY)
        local pL = GetOffsetFromEntityInWorldCoords(veh, min.x, offY, midZ)
        local pR = GetOffsetFromEntityInWorldCoords(veh, max.x, offY, midZ)
        return IsPointInAngledArea(pL.x, pL.y, pL.z, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true)
            or IsPointInAngledArea(pR.x, pR.y, pR.z, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true)
    end
    local speed = GetEntitySpeedVector(veh, true)
    local heading = GetEntityHeading(veh)
    if inArea(max.y) then
        return Prop.headingOk(heading, l.fenterheading or 0, 45) and speed.y > 0, false
    elseif inArea(min.y) then
        return Prop.headingOk(heading, (l.fenterheading or 0) - 180, 45) and speed.y < 0, true
    end
    return false
end
