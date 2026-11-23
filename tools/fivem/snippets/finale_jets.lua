-- Client, the Prison Break finale on team 1 once the Lazer (vehicle 12) is out: the player in the Velum (vehicle 3)
-- put FROM (default 1500 m east of the Lazer, 350 m up) flying at 60 m/s, autopiloted to TO (Sandy Shores), the
-- Velum and player proof. Every 2 s for SECONDS (default 120) a row into JETS_LOG (read with: return JETS_LOG): the
-- Lazer's place, height above ground, speed, distance to the Velum, its pilot's brain state and body mode, shooting,
-- the Velum's health.
local s = exports.pd_mission:devState().state
local function ent(kind, i)
    local net = s and s.net and s.net[kind] and s.net[kind][tostring(i)]
    return net and NetworkDoesNetworkIdExist(net) and NetToEnt(net) or 0
end
local lazer, velum = ent('vehicles', 12), ent('vehicles', 3)
if lazer == 0 or velum == 0 then return { lazer = lazer, velum = velum, err = 'missing' } end
local lp = GetEntityCoords(lazer)
local from = FROM or vector3(lp.x + 1500.0, lp.y, lp.z + 350.0)
local to = TO or vector3(1700.0, 3250.0, 350.0)
local ped = PlayerPedId()
SetEntityProofs(ped, true, true, true, true, true, false, false, false)
-- (the Velum proof only with VELUM_PROOF=true: else 5000 health, so the jet's hits show)
if VELUM_PROOF then
    SetEntityProofs(velum, true, true, true, true, true, false, false, false)
else
    SetEntityProofs(velum, false, false, false, false, false, false, false, false)
    SetEntityMaxHealth(velum, 5000)
    SetEntityHealth(velum, 5000)
    SetVehicleBodyHealth(velum, 5000.0)
end
JETS_SHOTS = 0
CreateThread(function()                    -- the pilot's shots, counted every frame (a shot lasts one)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (SECONDS or 120) * 1000 do
        local pilot = DoesEntityExist(lazer) and GetPedInVehicleSeat(lazer, -1) or 0
        if pilot ~= 0 and IsPedShooting(pilot) then JETS_SHOTS = JETS_SHOTS + 1 end
        Wait(0)
    end
end)
if GetVehiclePedIsIn(ped, false) ~= velum then SetPedIntoVehicle(ped, velum, -1) end
SetEntityCoords(velum, from.x, from.y, from.z, false, false, false, false)
SetEntityHeading(velum, GetHeadingFromVector_2d(to.x - from.x, to.y - from.y))
SetVehicleEngineOn(velum, true, true, false)
ControlLandingGear(velum, 3)
SetVehicleForwardSpeed(velum, 60.0)
TaskPlaneMission(ped, velum, 0, 0, to.x, to.y, to.z, 4, 60.0, 50.0, -1.0, 350.0, 200.0, false)
JETS_LOG = {}
JETS_GEN = (JETS_GEN or 0) + 1
local gen = JETS_GEN
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (SECONDS or 120) * 1000 and gen == JETS_GEN do
        local row
        if DoesEntityExist(lazer) then
            local p, v = GetEntityCoords(lazer), GetEntityCoords(velum)
            local pilot = GetPedInVehicleSeat(lazer, -1)
            local _, gz = GetGroundZFor_3dCoord(p.x, p.y, p.z, false)
            local task = pilot ~= 0 and Entity(pilot).state.pdMissionTask
            local body = exports.pd_mission:devBrainBody()
            local info = pilot ~= 0 and Entity(pilot).state.pdMission
            local b = info and body[tostring(info.i)]
            row = string.format('%4.0f lazer %.0f,%.0f agl %.0f spd %.0f dist %.0f st %s mode %s shots %d own %d hp %d velum %.0f',
                (GetGameTimer() - t0) / 1000, p.x, p.y, p.z - (gz or 0.0), GetEntitySpeed(lazer), #(p - v),
                task and task.st or '-', b and tostring(b.air) or '-', JETS_SHOTS,
                NetworkHasControlOfEntity(lazer) and 1 or 0, GetEntityHealth(lazer), GetEntityHealth(velum))
        else
            row = string.format('%4.0f lazer gone', (GetGameTimer() - t0) / 1000)
        end
        JETS_LOG[#JETS_LOG + 1] = row
        Wait(2000)
    end
end)
return { lazer = { lp.x, lp.y, lp.z }, from = { from.x, from.y, from.z } }
