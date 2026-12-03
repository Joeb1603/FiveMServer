-- Test menu > Tools > Vehicle damage (ROADMAP item 1, step 1): damage the car you sit in (or the one you
-- last drove, within 15 m) one part at a time, to test by hand that a garage keeps it (pd_property's
-- client/damage.lua and Garage.wear). Each row acts on its choice (left / right) when selected.
-- Only the game that controls a car can change it: control is asked for first.

local MENU = 'pd_test_damage'

local function notify(msg, kind) exports.qbx_core:Notify(msg, kind or 'inform') end

local function target()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then
        veh = GetVehiclePedIsIn(ped, true)
        if veh ~= 0 and #(GetEntityCoords(veh) - GetEntityCoords(ped)) > 15.0 then veh = 0 end
    end
    if veh == 0 or not DoesEntityExist(veh) then return nil, 'Sit in a car (or stand by the one you last drove)' end
    local t = GetGameTimer() + 1500
    while not NetworkHasControlOfEntity(veh) and GetGameTimer() < t do
        NetworkRequestControlOfEntity(veh)
        Wait(0)
    end
    if not NetworkHasControlOfEntity(veh) then return nil, 'Another player controls that car' end
    return veh
end

local PISTOL = joaat('WEAPON_PISTOL')
local function shoot(veh, off, dir, damage)
    RequestWeaponAsset(PISTOL, 31, 0)
    local t = GetGameTimer() + 2000
    while not HasWeaponAssetLoaded(PISTOL) and GetGameTimer() < t do Wait(0) end
    local at = GetOffsetFromEntityInWorldCoords(veh, off.x, off.y, off.z)
    local from = GetOffsetFromEntityInWorldCoords(veh, off.x - dir.x * 0.6, off.y - dir.y * 0.6, off.z - dir.z * 0.6)
    ShootSingleBulletBetweenCoords(from.x, from.y, from.z, at.x, at.y, at.z, damage or 0, true, PISTOL, 0, false, true, 1000.0)
end

-- A side of the car: the middle of that face of its box, and the way into the car from it.
local SIDES = { 'Front', 'Rear', 'Left', 'Right', 'Roof' }
local function face(veh, side)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local midZ = (min.z + max.z) / 2
    if side == 'Front' then return vector3(0.0, max.y, midZ), vector3(0.0, -1.0, 0.0), vector3(1.0, 0.0, 0.0) end
    if side == 'Rear' then return vector3(0.0, min.y, midZ), vector3(0.0, 1.0, 0.0), vector3(1.0, 0.0, 0.0) end
    if side == 'Left' then return vector3(min.x, 0.0, midZ), vector3(1.0, 0.0, 0.0), vector3(0.0, 1.0, 0.0) end
    if side == 'Right' then return vector3(max.x, 0.0, midZ), vector3(-1.0, 0.0, 0.0), vector3(0.0, 1.0, 0.0) end
    return vector3(0.0, 0.0, max.z), vector3(0.0, 0.0, -1.0), vector3(0.0, 1.0, 0.0)
end

local DOORS = { { 'Front left door', 0 }, { 'Front right door', 1 }, { 'Rear left door', 2 }, { 'Rear right door', 3 }, { 'Bonnet', 4 }, { 'Boot', 5 } }
local WINDOWS = { { 'Front left', 0 }, { 'Front right', 1 }, { 'Rear left', 2 }, { 'Rear right', 3 }, { 'Windscreen', 6 }, { 'Rear windscreen', 7 } }
local TYRES = { { 'Front left', 0 }, { 'Front right', 1 }, { 'Rear left', 4 }, { 'Rear right', 5 } }
local ENGINE = { 1000, 700, 400, 100, -100 }
local BODY = { 1000, 700, 400, 100, 0 }
local TANK = { 1000, 800, 650, 300 }

local function labels(list) local out = {} for i, v in ipairs(list) do out[i] = type(v) == 'table' and v[1] or tostring(v) end return out end

local ROWS = {
    { label = 'Dent a side', icon = 'car-burst', values = SIDES, description = 'Three hard hits in the middle of that side',
      run = function(veh, i)
          local off = face(veh, SIDES[i])
          for _ = 1, 3 do SetVehicleDamage(veh, off.x, off.y, off.z, 12.0, 1000.0, true) Wait(60) end
          return 'Dented: ' .. SIDES[i]
      end },
    { label = 'Break off', icon = 'door-open', values = labels(DOORS), description = 'The door, bonnet or boot falls off',
      run = function(veh, i)
          if not GetIsDoorValid(veh, DOORS[i][2]) then return nil, 'This car has no ' .. DOORS[i][1]:lower() end
          SetVehicleDoorBroken(veh, DOORS[i][2], false)
          return 'Broken off: ' .. DOORS[i][1]
      end },
    { label = 'Smash a window', icon = 'square', values = labels(WINDOWS),
      run = function(veh, i) SmashVehicleWindow(veh, WINDOWS[i][2]) return 'Smashed: ' .. WINDOWS[i][1] end },
    { label = 'Burst a tyre', icon = 'circle', values = labels(TYRES),
      run = function(veh, i) SetVehicleTyreBurst(veh, TYRES[i][2], false, 1000.0) return 'Burst: ' .. TYRES[i][1] end },
    { label = 'Shoot holes', icon = 'gun', values = SIDES, description = 'Six harmless bullets into that side',
      run = function(veh, i)
          local off, dir, across = face(veh, SIDES[i])
          for n = 1, 6 do
              local spread = across * ((n - 3.5) * 0.25) + vector3(0.0, 0.0, (n % 2 == 0) and 0.15 or -0.1)
              shoot(veh, off + spread, dir, 0)
              -- Logged by pd_property's damage (a bullet nobody fired names no shooter in the game's report).
              TriggerEvent('pd_property:client:hole', veh, off + spread, dir)
              Wait(80)
          end
          return 'Six holes: ' .. SIDES[i]
      end },
    { label = 'Break a headlight', icon = 'lightbulb', values = { 'Left', 'Right' },
      run = function(veh, i)
          local b = GetEntityBoneIndexByName(veh, i == 1 and 'headlight_l' or 'headlight_r')
          if b == -1 then return nil, 'This car has no such headlight' end
          local at = GetWorldPositionOfEntityBone(veh, b)
          local off = GetOffsetFromEntityGivenWorldCoords(veh, at.x, at.y, at.z)
          local body, engine = GetVehicleBodyHealth(veh), GetVehicleEngineHealth(veh)
          shoot(veh, off, vector3(0.0, -1.0, -0.05), 5)
          Wait(200)
          SetVehicleBodyHealth(veh, body) SetVehicleEngineHealth(veh, engine)
          return 'Headlight broken'
      end },
    { label = 'Engine health', icon = 'gear', values = labels(ENGINE), description = 'Smokes when low, undriveable at 0 or below',
      run = function(veh, i) SetVehicleEngineHealth(veh, ENGINE[i] + 0.0) return 'Engine health ' .. ENGINE[i] end },
    { label = 'Body health', icon = 'car-side', values = labels(BODY),
      run = function(veh, i) SetVehicleBodyHealth(veh, BODY[i] + 0.0) return 'Body health ' .. BODY[i] end },
    { label = 'Petrol tank health', icon = 'gas-pump', values = labels(TANK), description = 'Leaks below about 700',
      run = function(veh, i) SetVehiclePetrolTankHealth(veh, TANK[i] + 0.0) return 'Tank health ' .. TANK[i] end },
    { label = 'Repair everything', icon = 'wrench', description = 'As LSC: dents, glass, parts, holes, health',
      run = function(veh)
          SetVehicleFixed(veh)
          SetVehicleDeformationFixed(veh)
          SetEntityHealth(veh, 1000)
          SetVehicleEngineHealth(veh, 1000.0)
          SetVehiclePetrolTankHealth(veh, 1000.0)
          SetVehicleDirtLevel(veh, 0.0)
          RemoveDecalsFromVehicle(veh)
          return 'Repaired'
      end },
}

function PD.openDamageTool(back)
    local options = {}
    for i, r in ipairs(ROWS) do options[i] = { label = r.label, icon = r.icon, values = r.values, description = r.description } end
    lib.registerMenu({
        id = MENU,
        title = 'Vehicle damage',
        position = 'top-left',
        options = options,
        onSelected = function(selected) PD.damageRow = selected end,
        onClose = function(key)
            if key == 'Backspace' and back then back()
            elseif key == 'Escape' then
                -- Escape's key-up would open GTA's pause menu (as in testmenu.lua).
                CreateThread(function()
                    local untilMs = GetGameTimer() + 500
                    while GetGameTimer() < untilMs do DisableControlAction(0, 199, true) DisableControlAction(0, 200, true) Wait(0) end
                end)
            end
        end,
    }, function(selected, scrollIndex)
        local veh, why = target()
        if veh then
            local ok, msg = ROWS[selected].run(veh, scrollIndex or 1)
            notify(ok or msg, ok and 'success' or 'error')
        else
            notify(why, 'error')
        end
        PD.openDamageTool(back)
    end)
    lib.showMenu(MENU, PD.damageRow or 1)
end
