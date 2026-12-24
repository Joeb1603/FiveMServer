-- What each of their heist cutscenes needs by name, for client/mocap.lua (FM_Mission_Controller_Cutscene.sch and
-- _Cutscene_2.sch, which go by the scene's name throughout): how many of the crew are in it and in which places, where it
-- plays, which of the mission's things it makes itself, whether masks stay on, and what is done as it starts and ends.

local CONTROLS_KEPT = 0                        -- (RegisterEntityForCutscene's options: none)
local DONT_ANIMATE, IGNORE_MODEL = 3, 64       -- their CU_DONT_ANIMATE_ENTITY, CEO_IGNORE_MODEL_NAME
local FREEZE_GRASS, THAW_GRASS = 0xAE51BC858F32BA66, 0x649C97D52332341A       -- PROCGRASS_ENABLE / _DISABLE_CULLSPHERE
local CUT_PARTS = 0x0ABC54DE641DC0FC                                          -- GET_CUT_FILE_CONCAT_COUNT
local IN_VEHICLE = 0x78E8E3A640178255                                         -- SET_ENTITY_IS_IN_VEHICLE
local WALLA = 0x8BF907833BE275DE                                             -- SET_PED_INTERIOR_WALLA_DENSITY
local READAHEAD, LONG_JUMP = 0xBEB2D9A1D9A8F55A, 0x20C6C7E4EB082A7F           -- SET_SRL_READAHEAD_TIMES, SET_SRL_LONG_JUMP_MODE
local SHADOWS, SHADOWS_BACK = 0xD2936CAB8B58FCBD, 0x03FC694AE06C5A20          -- CASCADE_SHADOWS_SET_CASCADE_BOUNDS, _INIT_SESSION
local PARACHUTE, BUZZARD = joaat('GADGET_PARACHUTE'), joaat('buzzard')

--- GET_MOCAP_NUMBER_OF_PLAYERS: 4 for a scene not listed.
local PLAYERS = {
    MPH_PAC_FIN_MCS2 = 0, MPH_PRI_UNF_MCS1 = 0, MPH_TUT_MCS1 = 0,
    MPH_HUM_KEY_EXT = 1, MPH_PAC_HAC_MCS1 = 1, MPH_PRI_FIN_MCS1 = 1,
    MPH_HUM_FIN_MCS1 = 2, MPH_PRI_STA_EXT = 2, MPH_PRI_STA_MCS1 = 2, MPH_PRI_UNF_EXT = 2, MPH_TUT_CAR_EXT = 2, MPH_PRI_PLA_EXT = 2,
    MPH_TUT_EXT = 2, MPH_TUT_MID = 2, MPH_HUM_DEL_EXT = 2,
    MPH_PRI_FIN_MCS2 = 3, MPH_HUM_KEY_MCS1 = 3,
}

--- CAN_REMOVE_MASKS_FOR_HEIST_CUTSCENE: the scenes the crew keep their masks on in.
local MASKED = {
    MPH_PRI_STA_MCS1 = true, MPH_HUM_FIN_MCS1 = true, MPH_PAC_FIN_MCS0 = true, MPH_PAC_FIN_MCS1 = true, MPH_PAC_HAC_MCS1 = true,
    MPH_PAC_WIT_MCS1 = true, MPH_PAC_FIN_MCS2 = true, MPH_PRI_UNF_MCS1 = true, MPH_PAC_BIK_EXT = true,
}

--- CUTSCENE_SHOULD_CREATE_REGISTERED_ENTITY: the scene brings its own of these, the mission's is out of sight meanwhile.
local OWN = {
    MPH_PAC_WIT_MCS1 = { money_launderer = true, money_boat = true },
    MPH_TUT_EXT = { mph_car = true, mph_heli = true, driver_selection = true },
    MPH_PRI_FIN_MCS1 = { rashcovski = true },
    MPH_PRI_FIN_MCS2 = { plane = true },
    MPH_PRI_PLA_EXT = { plane = true },
    MPH_NAR_FIN_EXT = { technical = true },
    MPH_HUM_FIN_EXT = { valkyrie = true },          -- (registered as a new one of the scene's: the same thing)
}

--- CHECK_TO_ADD_FAIL_SAFE_VEHICLE: a vehicle that is gone is left to the scene, which makes its own; any other that is
--- gone stays out of it.
local SPARE = {
    MPH_HUM_ARM_EXT = { insurgent1 = true, insurgent2 = true },
    MPH_HUM_DEL_EXT = { mph_boxville = true, exl_mesa3 = true, mph_lead_mesa = true, mph_middle_mesa = true, mph_rear_mesa = true },
    MPH_HUM_EMP_EXT = { insurgent2 = true, hydra = true, valkyrie = true, karen_car = true, karen_car_2 = true },
    MPH_HUM_KEY_MCS1 = { karen_car = true, parked_car = true, emperor = true, regina_1 = true, regina_2 = true, zion_1 = true,
                         zion_2 = true, baller = true, fbi_car = true, fbi_car_1 = true, fbi_car_2 = true, fbi_car_3 = true },
    MPH_HUM_VAL_EXT = { valkyrie = true },
    MPH_HUM_FIN_EXT = { valkyrie = true },
    MPH_NAR_BIK_EXT = { gang_van = true, gang_van_2 = true },
    MPH_NAR_MET_EXT = { tanker = true, phantom = true },
    MPH_NAR_TRA_EXT = { mph_trash = true },
    MPH_NAR_WEE_EXT = { benson_1 = true, benson_2 = true },
    MPH_NAR_FIN_EXT = { mule_01 = true, mule_02 = true },
    MPH_PAC_BIK_EXT = { mph_bike_1 = true, mph_bike_2 = true, mph_bike_3 = true, mph_bike_4 = true },
    MPH_PAC_HAC_MCS1 = { server_van1 = true, server_van2 = true },
    MPH_PAC_HAC_EXT = { server_van1 = true },
    MPH_PAC_CON_EXT = { truck = true },
    MPH_PAC_FIN_EXT = { mph_boat = true },
    MPH_PAC_PHO_EXT = { van = true },
    MPH_PAC_WIT_MCS1 = { money_boat = true },
    MPH_PRI_BUS_EXT = { bus = true },
    MPH_PRI_FIN_MCS2 = { plane = true },
    MPH_PRI_FIN_EXT = { mph_helicopter = true },
    MPH_PRI_PLA_EXT = { plane = true, cia_car_1 = true, cia_car_2 = true },
    MPH_PRI_STA_MCS2 = { casco = true },
    MPH_TUT_CAR_EXT = { mph_car = true },
    MPH_TUT_EXT = { mph_heli = true, policecar_1 = true, policecar_2 = true, policecar_3 = true, policecar_4 = true, riot_1 = true },
}

--- Vehicles mended before they are filmed (REGISTER_CUTSCENE_ENTITIES).
local MEND = { MPH_NAR_WEE_EXT = { benson_2 = true }, MPH_NAR_BIK_EXT = { gang_van = true, gang_van_2 = true } }

--- The ones staged in the leader's apartment (IS_THIS_MOCAP_IN_AN_APARTMENT, and Scope Out's by its number).
local APARTMENT = { MPH_PRI_STA_EXT = true, MPH_PRI_UNF_EXT = true, MPH_HUM_KEY_EXT = true, MPH_TUT_MID = true }
local ANY_APARTMENT = '1'                       -- Eclipse Towers: for a crew without one, or whose own isn't there to see

--- SHOULD_START_PRE_MOCAP_SPLASH: no splash before these ends.
local NO_SPLASH = { MPH_HUM_KEY_MCS1 = true, MPH_PAC_FIN_MCS1 = true, MPH_TUT_MID = true, MPH_PRI_STA_EXT = true, MPH_PRI_UNF_EXT = true,
                    MPH_HUM_KEY_EXT = true }

-- PICK_CLOSEST_PRISON_FINALE_CUTSCENE_LOCATION_AND_PLAY and _FLEECA_: the one nearest the player. (The Fleeca one's
-- default is nearer than its seven places on part of the bridge.)
local PLACES = {
    MPH_PRI_FIN_EXT = { vec4(1928.7, -2154.0, 181.75, 59.5), vec4(2001.5, -813.2, 181.75, 91.0), vec4(1404.2, 801.5, 287.5, 129.5),
                        vec4(253.95, 1292.7, 265.75, 179.0), vec4(-1414.0, 989.0, 274.0, 221.0) },
    MPH_TUT_EXT = { vec4(-2652.8, 2668.5, 16.9, 360.0), vec4(-2693.6497, 2391.2339, 16.9, 360.0), vec4(-2679.8584, 2485.5493, 16.9, 360.0),
                    vec4(-2666.9417, 2573.9192, 16.9, 360.0), vec4(-2656.1257, 2647.8506, 16.9, 360.0),
                    vec4(-2647.9058, 2704.8296, 16.9, 360.0), vec4(-2630.2793, 2824.1274, 16.9, 360.0), vec4(-2616.15, 2887.05, 16.9, 360.0) },
}

--- START_CUTSCENE_AT_COORDS: moved there whole, not turned.
local AT_COORDS = { MPH_PRI_FIN_MCS2 = vec3(2907.0, -842.0, 617.0) }

local function key(name) return (name or ''):upper() end

--- PAC_FIN_SET_LOW_BUDGETS: fewer kinds of cars and people held, from the bank's opening scene until its next one is over.
local lowBudgets = false
local function budgets(low)
    lowBudgets = low
    SetReduceVehicleModelBudget(low)
    SetReducePedModelBudget(low)
    SetVehiclePopulationBudget(low and 1 or 3)
    SetPedPopulationBudget(low and 1 or 3)
end

local function actor(handle)
    local e = GetEntityIndexOfCutsceneEntity(handle, 0)
    return e ~= 0 and DoesEntityExist(e) and e or nil
end

local function still(heli)
    SetVehicleEngineOn(heli, false, true, false)
    SetHeliBladesSpeed(heli, 0.0)
end

local function calmWater()
    for _, set in ipairs({ WaterOverrideSetShorewaveamplitude, WaterOverrideSetShorewaveminamplitude, WaterOverrideSetShorewavemaxamplitude,
                           WaterOverrideSetOceannoiseminamplitude, WaterOverrideSetOceanwaveamplitude, WaterOverrideSetOceanwaveminamplitude,
                           WaterOverrideSetOceanwavemaxamplitude, WaterOverrideSetRipplebumpiness, WaterOverrideSetRippleminbumpiness,
                           WaterOverrideSetRipplemaxbumpiness, WaterOverrideSetRippledisturb }) do set(0.0) end
    WaterOverrideSetStrength(0.5)
end

local OFFICE_CHAIR = joaat('V_CORP_OFFCHAIR')
local BUSHES = { joaat('PROP_BUSH_LRG_01'), joaat('PROP_BUSH_LRG_02b'), joaat('PROP_BUSH_IVY_01_1L'), joaat('PROP_BUSH_IVY_01_1M') }
local BUSH = vector3(-2166.4595, 5197.9614, 15.8854)

--- As it starts (DO_PRE_RUN and DO_POST_START checks), with the scene's own things there to be found.
local START = {
    MPH_PRI_FIN_EXT = function()
        local heli = actor('MPH_Helicopter')
        if heli then still(heli) end
    end,
    MPH_HUM_FIN_EXT = function()
        local heli = actor('VALKYRIE')
        if heli then
            still(heli)
            for extra = 12, 14 do SetVehicleExtra(heli, extra, true) end
        end
    end,
    MPH_NAR_FIN_EXT = function()
        calmWater()
        Citizen.InvokeNative(READAHEAD, 6, 6, 6, 6)
        Citizen.InvokeNative(FREEZE_GRASS, 1, 3202.0, 5091.0, 2.0, 200.0)
        local trevor = actor('TREVOR')
        if trevor then SetCurrentPedWeapon(trevor, joaat('WEAPON_UNARMED'), true) end
    end,
    MPH_PAC_WIT_MCS1 = function()
        for _, model in ipairs(BUSHES) do CreateModelHide(BUSH.x, BUSH.y, BUSH.z, 10.0, model, false) end
        calmWater()
    end,
    MPH_HUM_EMP_EXT = function()
        ClearArea(1729.3, 3320.3, 41.9, 20.0, true, false, false, false)
        ClearAreaLeaveVehicleHealth(1729.3, 3320.3, 41.9, 20.0, false, false, true, false)
        RemoveParticleFxInRange(1729.3, 3320.3, 41.9, 20.0)
        for _, handle in ipairs({ 'hydra', 'insurgent2' }) do
            local e = actor(handle)
            if e and NetworkHasControlOfEntity(e) then SetVehicleDeformationFixed(e) end
        end
        local jet = actor('hydra')
        if jet then
            SetVehicleRadioEnabled(jet, false)
            for _, gun in ipairs({ 'WEAPON_VEHICLE_ROCKET', 'VEHICLE_WEAPON_PLAYER_LASER', 'VEHICLE_WEAPON_PLAYER_BULLET' }) do
                DisableVehicleWeapon(true, joaat(gun), jet, PlayerPedId())
            end
        end
    end,
    MPH_PRI_BUS_EXT = function() DistantCopCarSirens(false) end,
    MPH_PAC_FIN_EXT = function() RemoveParticleFxInRange(-1988.8, 4718.2, 3.7, 100.0) end,
    MPH_PAC_FIN_MCS0 = function() budgets(true) end,
    MPH_PRI_FIN_MCS2 = function() Citizen.InvokeNative(WALLA, 0.0, 1.0) end,
    -- (the player along the coast road while the first half plays, for what is seen there to load; its shadows by where it is)
    MPH_TUT_EXT = function(x)
        local ped = PlayerPedId()
        SetEntityCoords(ped, -2610.4485, 2941.6841, 15.6698, false, false, false, false)
        SetEntityHeading(ped, 348.7153)
        if x.at then
            for i = 0, 3 do Citizen.InvokeNative(SHADOWS, i, true, x.at.x, x.at.y, x.at.z, 50.0 * 2 ^ i) end
        end
    end,
    MPH_HUM_VAL_EXT = function(x)
        local heli = actor('Valkyrie')
        if heli then
            SetVehicleColours(heli, 14, 14)
            for extra = 12, 14 do SetVehicleExtra(heli, extra, extra ~= x.design) end
        end
    end,
    MPH_PAC_HAC_MCS1 = function()
        for _, handle in ipairs({ 'Server1', 'Server2' }) do
            local e = actor(handle)
            if e then Citizen.InvokeNative(IN_VEHICLE, e) end
        end
    end,
}

--- Every frame of it: t, its time in ms; x, what START was given (a place of its own to remember things in).
local RUNNING = {
    -- (the second half is at Lester's door, the other side of the map: the player is put there for it to load, under black)
    MPH_TUT_EXT = function(x, t)
        SetVehicleDensityMultiplierThisFrame(0.0)
        SetRandomVehicleDensityMultiplierThisFrame(0.0)
        SetParkedVehicleDensityMultiplierThisFrame(0.0)
        SetPedDensityMultiplierThisFrame(0.0)
        local ped = PlayerPedId()
        if not x.moved then
            if t > 6000 then
                x.moved = true
                ClearPedTasksImmediately(ped)
                SetEntityCoords(ped, 718.0, -979.1, 23.0, false, false, false, false)
                SetEntityHeading(ped, 355.1782)
                FreezeEntityPosition(ped, true)
            end
        elseif not x.back then
            if t > 7500 and not IsScreenFadedOut() and not IsScreenFadingOut() then DoScreenFadeOut(500) end
            if t > 16250 then
                DoScreenFadeIn(500)
                x.back = true
            end
        end
        if t > 17000 and GetPlayerWantedLevel(PlayerId()) > 0 then ClearPlayerWantedLevel(PlayerId()) end
    end,
    MPH_PAC_HAC_MCS1 = function(_, t) SetParticleFxCamInsideVehicle(t > 5579 and t < 10699 or t > 13670) end,
}

local FINISH = {
    MPH_TUT_EXT = function()
        FreezeEntityPosition(PlayerPedId(), false)
        Citizen.InvokeNative(SHADOWS_BACK)
    end,
    MPH_PAC_FIN_EXT = function() Citizen.InvokeNative(LONG_JUMP, false) end,
    -- (whoever flew the Buzzard alongside goes on flying it)
    MPH_PRI_FIN_MCS2 = function(x)
        Citizen.InvokeNative(WALLA, 1.0, 0.0)
        local heli = x.buzzard
        if heli and DoesEntityExist(heli) and IsVehicleDriveable(heli, false) then
            if GetVehiclePedIsIn(PlayerPedId(), false) ~= heli then SetPedIntoVehicle(PlayerPedId(), heli, -1) end
            SetHeliBladesFullSpeed(heli)
            FreezeEntityPosition(heli, false)
        end
    end,
    MPH_PAC_HAC_MCS1 = function() SetParticleFxCamInsideVehicle(false) end,
    MPH_PAC_FIN_MCS1 = function(x)
        if lowBudgets then budgets(false) end
        for _, e in ipairs(x.entities) do
            if e.handle:lower() == 'server_van1' and e.entity and DoesEntityExist(e.entity) then
                for door = 2, 3 do SetVehicleDoorLatched(e.entity, door, true, true, true) end
            end
        end
    end,
    MPH_HUM_FIN_MCS1 = function(x)
        if x.chair and DoesEntityExist(x.chair) then SetEntityCoordsNoOffset(x.chair, 3359.271, 3659.1433, 27.4559, false, false, false) end
    end,
    MPH_NAR_FIN_EXT = function()
        WaterOverrideSetStrength(0.0)
        Citizen.InvokeNative(THAW_GRASS, 1)
    end,
    MPH_PAC_WIT_MCS1 = function()
        WaterOverrideSetStrength(0.0)
        for _, model in ipairs(BUSHES) do RemoveModelHide(BUSH.x, BUSH.y, BUSH.z, 10.0, model, false) end
    end,
    MPH_PRI_BUS_EXT = function() DistantCopCarSirens(true) end,
}

--- Before it is handed anything: x carries what START needs.
local BEFORE = {
    MPH_PAC_FIN_EXT = function() Citizen.InvokeNative(LONG_JUMP, true) end,
    -- (PROCESS_INIT_MPH_PRI_FIN_MCS2: nothing happens to the plane any more; its escort hangs still, out of the picture)
    MPH_PRI_FIN_MCS2 = function(x)
        for _, e in ipairs(x.entities) do
            local plane = e.handle:upper() == 'PLANE' and e.entity
            if plane and NetworkHasControlOfEntity(plane) then
                SetEntityInvincible(plane, true)
                SetEntityProofs(plane, true, true, true, true, true, true, false, true)
                SetVehicleCanBreak(plane, false)
                SetEntityCanBeDamaged(plane, false)
                SetEntityHealth(plane, GetEntityMaxHealth(plane))
                SetVehicleEngineHealth(plane, 1000.0)
                SetVehiclePetrolTankHealth(plane, 1000.0)
                SetVehicleBodyHealth(plane, 1000.0)
                SetVehicleFixed(plane)
            end
        end
        local veh = GetVehiclePedIsIn(PlayerPedId(), false)
        if veh ~= 0 and GetEntityModel(veh) == BUZZARD and GetPedInVehicleSeat(veh, -1) == PlayerPedId() and NetworkHasControlOfEntity(veh) then
            x.buzzard = veh
            FreezeEntityPosition(veh, true)
        end
    end,
    -- (the livery of the Valkyrie the crew flew: the first of its extras 12 to 14 that is on)
    MPH_HUM_VAL_EXT = function(x)
        for _, m in ipairs(x.cast) do
            local heli = m.ped ~= 0 and DoesEntityExist(m.ped) and GetVehiclePedIsIn(m.ped, false) or 0
            for extra = 12, 14 do
                if not x.design and heli ~= 0 and IsVehicleExtraTurnedOn(heli, extra) then x.design = extra end
            end
        end
    end,
    -- (the Velum stands with its wheels down and its engine off)
    MPH_PRI_PLA_EXT = function(x)
        for _, e in ipairs(x.entities) do
            if e.handle:upper() == 'PLANE' and e.entity and NetworkHasControlOfEntity(e.entity) then
                SetVehicleEngineOn(e.entity, false, true, false)
                ControlLandingGear(e.entity, 2)
            end
        end
    end,
    MPH_NAR_COK_EXT = function(x)
        if x.clear then RemoveParticleFxInRange(x.clear.pos[1] + 0.0, x.clear.pos[2] + 0.0, x.clear.pos[3] + 0.0, x.clear.radius + 0.0) end
    end,
    -- (parked in the order they stand in: the left one is insurgent1)
    MPH_HUM_ARM_EXT = function(x)
        local left, one, two = vector3(766.98, 4182.6, 40.54), nil, nil
        for _, e in ipairs(x.entities) do
            if e.handle == 'insurgent1' then one = e elseif e.handle == 'insurgent2' then two = e end
        end
        if one and two and one.entity and two.entity and #(GetEntityCoords(two.entity) - left) < #(GetEntityCoords(one.entity) - left) then
            one.entity, two.entity = two.entity, one.entity
        end
    end,
    -- (of the four trucks that could have brought the tanker, the nearest is the one in it)
    MPH_NAR_MET_EXT = function(x)
        local best, near
        for n, e in ipairs(x.entities) do
            local d = e.handle == 'PHANTOM' and e.entity and #(GetEntityCoords(e.entity) - vector3(1375.2, 3611.1, 34.9))
            if d and d < (near or 100.0) then best, near = n, d end
        end
        for n = #x.entities, 1, -1 do
            if x.entities[n].handle == 'PHANTOM' and n ~= best then table.remove(x.entities, n) end
        end
        for _, e in ipairs(x.entities) do if e.handle == 'PHANTOM' then x.truck = e.entity end end
    end,
}

--- The place in the scene (MP_n) of each of the cast, where it isn't simply their order.
local function byHelicopterSeat(x)              -- GET_CUTSCENE_PLAYER_PREFIX_FOR_PRISON_FINALE: driver 2, front 3, behind 4 and 1
    local SEAT, heli, slots, taken = { [-1] = 2, [0] = 3, [1] = 4, [2] = 1 }, nil, {}, {}
    for _, e in ipairs(x.entities) do if e.handle == 'MPH_Helicopter' then heli = e.entity end end
    for n, m in ipairs(x.cast) do
        local ped = m.ped ~= 0 and DoesEntityExist(m.ped) and m.ped
        local veh = heli or ped and GetVehiclePedIsIn(ped, false) or 0
        for seat, slot in pairs(SEAT) do
            if ped and veh ~= 0 and GetPedInVehicleSeat(veh, seat) == ped then slots[n], taken[slot] = slot, true end
        end
    end
    for n = 1, #x.cast do                       -- (ours: one not in it, or too far off to tell, takes a free place)
        for slot = 1, 4 do
            if not slots[n] and not taken[slot] then slots[n], taken[slot] = slot, true end
        end
    end
    return slots
end

local function driverFirst(x)                   -- ..._FOR_MPH_NAR_MET_EXT: whoever drives the truck is MP_1
    local driver = 1
    for n, m in ipairs(x.cast) do
        if x.truck and m.ped ~= 0 and GetPedInVehicleSeat(x.truck, -1) == m.ped then driver = n end
    end
    local slots, nextSlot = { [driver] = 1 }, 2
    for n = 1, #x.cast do
        if n ~= driver then slots[n], nextSlot = nextSlot, nextSlot + 1 end
    end
    return slots
end

local SLOTS = { MPH_PRI_FIN_EXT = byHelicopterSeat, MPH_NAR_MET_EXT = driverFirst }

--- Things of the scene's own that stay out of it.
local function without(handles)
    for _, handle in ipairs(handles) do RegisterEntityForCutscene(0, handle, DONT_ANIMATE, 0, IGNORE_MODEL) end
end

--- The Pacific Standard's crowd was lost: the NOOSE is waiting outside.
local function nooseOut() return M.state ~= nil and M.state.branch == 1 end

local LEFT_OUT = {
    -- (the room's own chair is the one kicked over: MANUALLY_REGISTER_SPECIFIC_ENTITIES)
    MPH_HUM_FIN_MCS1 = function(x)
        local chair = GetClosestObjectOfType(3536.0427, 3659.6311, 27.1219, 10.0, OFFICE_CHAIR, false, false, false)
        if chair ~= 0 then
            x.chair = chair
            RegisterEntityForCutscene(chair, 'Kicked_chair', 0, OFFICE_CHAIR, 0)
        end
    end,
    -- (someone who came on foot has no van in it)
    MPH_HUM_DEL_EXT = function(x)
        local first = x.cast[1]
        if first and first.ped ~= 0 and DoesEntityExist(first.ped) and not IsPedInAnyVehicle(first.ped, false) then without({ 'MPH_Boxville' }) end
    end,
    -- (REMOVE_SWAT_FOR_mph_pac_fin_mcs1: police outside only, the SWAT team is for a crew that shot its hostages)
    MPH_PAC_FIN_MCS1 = function()
        if nooseOut() then return end
        local list = { 'MPH_Riot', 'MPH_Riot^1' }
        for i = 1, 8 do
            list[#list + 1] = 'MPH_Swat_' .. i
            if i ~= 2 then list[#list + 1] = 'Cop_Rifle^' .. i end
            list[#list + 1] = 'cop_Rifle_Mag^' .. i
        end
        without(list)
    end,
}

--- The parts of the scene that play, where not all do (the whole of it with the NOOSE outside).
local SECTIONS = { MPH_PAC_FIN_MCS1 = 1 | 2 | 4 | 16 }

-- ---- the apartment ---------------------------------------------------------------------------------------------

local rooms

--- The room of the leader's apartment, else one that is always there; its interior loaded round it.
local function room(property)
    rooms = rooms or json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/apartments.json'))
    for _, id in ipairs({ tostring(property), ANY_APARTMENT }) do
        local at = rooms[id]
        local inside = at and GetInteriorAtCoords(at[1] + 0.0, at[2] + 0.0, at[3] + 1.0) or 0
        if inside ~= 0 then
            PinInteriorInMemory(inside)
            SetFocusPosAndVel(at[1] + 0.0, at[2] + 0.0, at[3] + 0.0, 0.0, 0.0, 0.0)
            local t = GetGameTimer()
            while not IsInteriorReady(inside) and GetGameTimer() - t < 8000 do Wait(0) end
            return vec4(at[1] + 0.0, at[2] + 0.0, at[3] + 0.0, at[4] + 0.0), inside
        end
    end
end

-- ---- for client/mocap.lua --------------------------------------------------------------------------------------

M.scenes = {}

local ORIGIN = {}

--- A scene described elsewhere (client/toast.lua): how many of the crew, where, and what is done at each step.
function M.scenes.extend(name, x)
    name = key(name)
    PLAYERS[name], ORIGIN[name], BEFORE[name] = x.players, x.origin, x.before
    LEFT_OUT[name], RUNNING[name], FINISH[name] = x.register, x.running, x.finished
end

--- Where a scene plays when not where it was made: a place and heading, and the interior held for it.
function M.scenes.origin(name, property)
    name = key(name)
    if ORIGIN[name] then return ORIGIN[name](property) end
    if APARTMENT[name] then return room(property) end
    local best, near
    local me = GetEntityCoords(PlayerPedId())
    for _, at in ipairs(PLACES[name] or {}) do
        local d = #(me - at.xyz)
        if not near or d < near then best, near = at, d end
    end
    return best
end

--- Moves a scene that has just been started to its place: every part of it to an apartment, else only the first (the
--- Fleeca Job's second is at Lester's door, where it was made).
function M.scenes.move(at, parts)
    for part = 0, math.max(parts, 1) - 1 do SetCutsceneOrigin(at.x, at.y, at.z, at.w, part) end
end

--- How many parts a scene has (Downloaded_Heist_Cutscene_Data_File).
function M.scenes.parts(name)
    RequestCutFile(name)
    local t, n = GetGameTimer(), 0
    while not HasCutFileLoaded(name) and GetGameTimer() - t < 5000 do Wait(0) end
    if HasCutFileLoaded(name) then
        n = Citizen.InvokeNative(CUT_PARTS, name, Citizen.ResultAsInteger())
        RemoveCutFile(name)
    end
    return n
end

--- Where a scene is started when it is moved whole.
function M.scenes.startAt(name) return AT_COORDS[key(name)] end

--- What the crew's copies wear for it: parachutes for the jump.
function M.scenes.dress(name, ped)
    if key(name) ~= 'MPH_PRI_FIN_MCS2' then return end
    GiveWeaponToPed(ped, PARACHUTE, 1, true, false)
    SetCurrentPedWeapon(ped, PARACHUTE, true)
    SetPedComponentVariation(ped, 5, 1, 0, 0)
end

--- The run is over: nothing of a scene that never came is left on.
function M.scenes.clean() if lowBudgets then budgets(false) end end
AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then M.scenes.clean() end end)

--- It never played: what was held for it goes on.
function M.scenes.dropped(x)
    if x.buzzard and DoesEntityExist(x.buzzard) then FreezeEntityPosition(x.buzzard, false) end
end

function M.scenes.sections(name) return not nooseOut() and SECTIONS[key(name)] or nil end
function M.scenes.players(name) return PLAYERS[key(name)] or 4 end
function M.scenes.masked(name) return MASKED[key(name)] == true end
function M.scenes.splash(name) return not NO_SPLASH[key(name)], key(name) == 'MPH_PRI_FIN_EXT' and 100 or 750 end

--- What a scene is about to use: the mission's things it names (an entity, or nil when it is gone or wrecked), the cast.
function M.scenes.prepare(name, entities, cast, clear)
    name = key(name)
    local x = { entities = {}, cast = {}, clear = clear, hidden = {} }
    for n, m in ipairs(cast) do if n <= M.scenes.players(name) then x.cast[n] = m end end
    for _, e in ipairs(entities or {}) do
        local kind = e.type == 1 and 'vehicles' or e.type == 0 and 'peds' or e.type == 2 and 'objects'
        local entity = kind and M.entity(kind, e.index) or e.type == 4 and M.sceneryProp(e.index) or nil
        if entity and kind == 'vehicles' and not IsVehicleDriveable(entity, false) and NetworkHasControlOfEntity(entity) then
            SetVehicleFixed(entity)
            StopEntityFire(entity)
        elseif entity and kind == 'vehicles' and NetworkHasControlOfEntity(entity) then
            if IsEntityOnFire(entity) then
                StopEntityFire(entity)
                if name == 'MPH_NAR_FIN_EXT' and e.handle == 'Mule_01' then SetVehicleFixed(entity) end
            end
            if GetVehicleEngineHealth(entity) < 200.0 then SetEntityHealth(entity, 1000) end
        end
        if entity and kind == 'vehicles' and IsEntityDead(entity) then entity = nil end
        -- (out of this game's range, not gone: theirs have every game keep the mission's things, ours plays the scene's own)
        local net = kind and M.state and M.state.net[kind][tostring(e.index)]
        local far = net ~= nil and not NetworkDoesNetworkIdExist(net)
        x.entities[#x.entities + 1] = { handle = e.handle, kind = kind, entity = entity, far = far }
    end
    if BEFORE[name] then BEFORE[name](x) end
    return x
end

--- In Rockstar's MP cutscene state the game hides every networked thing that isn't said to be in the scene (their
--- SET_NETWORK_ID_VISIBLE_IN_CUTSCENE for each they register: without it The Prison Break's crew flew home in mid-air).
--- By the entity: the one by its network id does nothing in FiveM (tried 2026-12-24).
local function inScene(entity, on)
    if NetworkGetEntityIsNetworked(entity) then SetEntityVisibleInCutscene(entity, on, on) end
end

--- Hands the mission's things to the loaded scene.
function M.scenes.register(name, x)
    name = key(name)
    for _, e in ipairs(x.entities) do
        local low = e.handle:lower()
        if e.entity and OWN[name] and OWN[name][low] then
            x.hidden[#x.hidden + 1] = e.entity
            inScene(e.entity, false)
        elseif e.entity then
            if IsEntityAttached(e.entity) then DetachEntity(e.entity, false, false) end
            if MEND[name] and MEND[name][low] and NetworkHasControlOfEntity(e.entity) then SetVehicleFixed(e.entity) end
            inScene(e.entity, true)
            RegisterEntityForCutscene(e.entity, e.handle, 0, 0, CONTROLS_KEPT)
        elseif not e.far and not (SPARE[name] and SPARE[name][low]) and not (OWN[name] and OWN[name][low]) then
            RegisterEntityForCutscene(0, e.handle, DONT_ANIMATE, 0, IGNORE_MODEL)
        end
    end
    if LEFT_OUT[name] then LEFT_OUT[name](x) end
end

--- cast number -> the scene's place for it.
function M.scenes.slots(name, x)
    local by = SLOTS[key(name)]
    if by then return by(x) end
    local slots = {}
    for n in ipairs(x.cast) do slots[n] = n end
    return slots
end

--- CLEAR_CUTSCENE_AREA: the traffic, people and bits lying about where it plays, and the mission's own vehicles there moved
--- to where the mission says (those in the scene are put in place by it).
function M.scenes.clear(c)
    if not c then return end
    local x, y, z, r = c.pos[1] + 0.0, c.pos[2] + 0.0, c.pos[3] + 0.0, c.radius + 0.0
    ClearArea(x, y, z, r, true, false, false, false)
    ClearAreaLeaveVehicleHealth(x, y, z, r, false, false, true, false)
    if not c.to then return end
    for i = 0, #(M.mission and M.mission.vehicles or {}) - 1 do
        local veh = M.entity('vehicles', i)
        local at = veh and NetworkHasControlOfEntity(veh) and GetEntityCoords(veh)
        if at and #(at - vector3(x, y, z)) <= r then
            SetEntityCoords(veh, at.x - x + c.to[1], at.y - y + c.to[2], c.to[3] + 0.0, false, false, false, false)
        end
    end
end

function M.scenes.running(name, x) if RUNNING[key(name)] then RUNNING[key(name)](x, GetCutsceneTime()) end end
function M.scenes.started(name, x) if START[key(name)] then START[key(name)](x) end end
function M.scenes.finished(name, x) if FINISH[key(name)] then FINISH[key(name)](x) end end
