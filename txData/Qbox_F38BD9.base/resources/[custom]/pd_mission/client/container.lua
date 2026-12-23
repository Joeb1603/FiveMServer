-- Their hack container (the Prison Break Station's: the Casco locked in a container on a cargo ship). Shooting its
-- lock off is the minigame (their PROCESS_BLOW_OPEN_DOOR on PROP_CONTAINER_LD, FM_Mission_Controller_Minigame.sch):
-- a bullet inside the lock's own box, or an explosion by it, from a player within 90 m. Then, on whichever client
-- owns each part, the lock is knocked off and falls (their break_off_container_lock_system), the doors burst open
-- and swing wide (their OPEN_CONTAINER_HACK_DOORS: 8 degrees at once, then to 145) and the car inside is freed.
-- Their mocap of the Casco driven out (MPH_PRI_STA_MCS1) is the next rule's (client/mocap.lua).

local SHOT_RANGE = 90.0
local LOCK_PUSH = 2.0               -- their lock_force_multiplayer: the lock's speed off the door
local LOCK_TARGET = vector3(871.0291, -2882.0300, 18.0179)   -- theirs: where the Station's lock is knocked towards
local POP_ANGLE, OPEN_ANGLE = 8.0, 145.0
local POP_STEP, OPEN_STEP = 1.0, 2.0                          -- degrees a frame, as theirs
local OPEN_AFTER_MS = 1500          -- the burst open, then the swing (theirs swings it during the mocap)
local FREE_ANGLE = 90.0             -- the car inside is let go once the doors are this far open

local reported = {}                 -- object index -> told the server the lock was shot
local opening = {}                  -- object index -> { at, ratio, lockGone, freed }

local function part(i, name)
    local parts = M.state and M.state.extras and M.state.extras[tostring(i)]
    local net = parts and parts[name]
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local e = NetToEnt(net)
    return e ~= 0 and DoesEntityExist(e) and e or nil
end

--- The minigame, on the clients of the team whose rule it is (client/tasks.lua calls it every frame).
local function tick(ped, ob, container)
    if reported[ob.i] then return end
    local lock = part(ob.i, 'lock')
    if not lock or IsPedDeadOrDying(ped, true) then return end
    local mn, mx = GetModelDimensions(GetEntityModel(lock))
    local a = GetOffsetFromEntityInWorldCoords(lock, mn.x, mn.y, mn.z)
    local b = GetOffsetFromEntityInWorldCoords(lock, mx.x, mx.y, mx.z)
    local lo = GetOffsetFromEntityInWorldCoords(lock, -1.5, -1.5, -1.5)
    local hi = GetOffsetFromEntityInWorldCoords(lock, 1.5, 1.5, 1.5)
    local hit = IsBulletInAngledArea(a.x, a.y, a.z, b.x, b.y, b.z, 0.4, true)
                or IsExplosionActiveInArea(-1, lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
    if hit and #(GetEntityCoords(ped) - a) < SHOT_RANGE then
        reported[ob.i] = true
        TriggerServerEvent('pd_mission:server:lockShot', ob.i)
    end
    local _ = container
end

M.games = M.games or {}
M.games.CONTAINER_LOCK = { tick = tick }

-- The lock and the car are moved by the game that owns each, and only by that one. The doors are turned by every game for
-- itself: they stand frozen, and a frozen object's turn is never sent to the others (found 2026-12-23, two players at the
-- container: one saw the doors wide open, the other saw them shut and the crew walk through them). A turn made on
-- another game's door holds here, and asking for the doors took them from each other in the middle of the swing.
local function own(e) return NetworkHasControlOfEntity(e) and true or false end

--- The lock knocked off the door: free, falling, pushed away from the container, with their sparks and sound.
local function knockOff(lock)
    if not own(lock) then return false end
    FreezeEntityPosition(lock, false)
    ActivatePhysics(lock)
    SetEntityDynamic(lock, true)
    local here = GetEntityCoords(lock)
    local dir = #(LOCK_TARGET - here) < 25.0 and (LOCK_TARGET - here) or (GetEntityForwardVector(lock) * -1.0)
    local len = #dir
    if len > 0.0 then dir = dir / len end
    SetEntityVelocity(lock, dir.x * LOCK_PUSH, dir.y * LOCK_PUSH, dir.z * LOCK_PUSH)
    if RequestScriptAudioBank('dlc_mpheist/heist_container_lock_shoot', false) then
        PlaySoundFromEntity(-1, 'container_door', lock, 'dlc_prison_break_heist_sounds', true, 0)
    end
    RequestNamedPtfxAsset('scr_prison_break_heist_station')
    if HasNamedPtfxAssetLoaded('scr_prison_break_heist_station') then
        UseParticleFxAssetNextCall('scr_prison_break_heist_station')
        StartNetworkedParticleFxNonLoopedOnEntity('scr_brk_metal_lock', lock, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, false, false, false)
    end
    return true
end

--- One step of this game's doors towards `target` degrees open, from where each is here. Returns how far open the less
--- open one is.
local function swing(i, target, step)
    local container = M.entity('objects', i)
    if not container then return 0.0 end
    local h = GetEntityHeading(container)
    local least = target
    for name, sign in pairs({ left = -1.0, right = 1.0 }) do
        local door = part(i, name)
        if door then
            local open = (((GetEntityHeading(door) - h) * sign + 180.0) % 360.0) - 180.0
            if open < target - 0.5 then
                open = math.min(target, open + step)
                SetEntityRotation(door, 0.0, 0.0, h + sign * open, 2, true)
            end
            least = math.min(least, open)
        end
    end
    return least
end

--- The car placed inside the container (the mission data's inObject) is let go: unfrozen and unlocked.
local function free(i)
    for idx in pairs(M.state.net.vehicles or {}) do
        local vi = tonumber(idx)
        local d = M.mission.vehicles[vi + 1]
        if d and d.inObject == i then
            local car = M.entity('vehicles', vi)
            if not car then return false end
            if not own(car) then return GetVehicleDoorLockStatus(car) ~= 2 end      -- (its owner lets it go)
            FreezeEntityPosition(car, false)
            SetVehicleDoorsLocked(car, 1)
            SetVehicleDoorsLockedForAllPlayers(car, false)
        end
    end
    return true
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and s.opened and #s.opened > 0 then
            for _, i in ipairs(s.opened) do
                local o = opening[i]
                if not o then
                    o = { at = GetGameTimer(), ratio = 0.0 }
                    opening[i] = o
                end
                if not o.lockGone then
                    local lock = part(i, 'lock')
                    o.lockGone = not lock or knockOff(lock)
                end
                local target = GetGameTimer() - o.at < OPEN_AFTER_MS and POP_ANGLE or OPEN_ANGLE
                o.ratio = swing(i, target, target == POP_ANGLE and POP_STEP or OPEN_STEP)
                if not o.freed and o.ratio >= FREE_ANGLE then o.freed = free(i) end
            end
            Wait(0)
        else
            if not s or s.phase ~= 'running' then reported, opening = {}, {} end
            Wait(250)
        end
    end
end)

exports('devContainer', function()
    return { reported = reported, opening = opening, opened = M.state and M.state.opened }
end)
