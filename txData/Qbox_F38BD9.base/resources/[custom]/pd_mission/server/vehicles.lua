-- The locks and loads of the mission's vehicles (their SET_UP_FMMC_VEH_RC and the unlocking in PROCESS_VEH_BODY;
-- tools/heist/build.py `vehicle_look`). Which are locked, and when they open, is said here; client/vehicles.lua does it.

Vehicles = {}

--- As it is made: locked for everybody (the teams one is only shut to are locked out by its owner's game).
function Vehicles.made(s, i, e)
    local look = s.mission.vehicles[i + 1].look
    if not look then return end
    if look.locked then SetVehicleDoorsLocked(e, 2) end
    if look.cargo then CreateThread(function() s:spawnCargo(i, e, look.cargo.model) end) end
end

--- Can nobody of this team get into vehicle i yet?
function Vehicles.lockedTo(s, i, team)
    local d, e = s.mission.vehicles[i + 1], s:entity('vehicles', i)
    local look = d and d.look
    if not look or not e or Entity(e).state.pdUnlocked then return false end
    if look.locked then return true end
    for _, t in ipairs(look.shut or {}) do if t == team then return true end end
    return false
end

function Vehicles.tick(s)
    for i, e in pairs(s.ents.vehicles) do
        local look = s.mission.vehicles[i + 1].look
        local open = look and look.unlock
        if open and DoesEntityExist(e) and not Entity(e).state.pdUnlocked then
            for _, t in ipairs(open.teams) do
                local r = s.rule[t]
                if r and r >= open.rule and r < Mission.MAX_RULES then
                    Entity(e).state:set('pdUnlocked', true, true)
                    -- (held in its container and that never opened, the rule skipped or simulated: let go)
                    if s.mission.vehicles[i + 1].inObject then FreezeEntityPosition(e, false) end
                    s:log('vehicle %d is unlocked', i)
                    break
                end
            end
        end
        -- (their broken server in the back of a wrecked van)
        local broken = look and look.cargo and look.cargo.broken
        local parts = broken and s.extras['v' .. i]
        if parts and parts.load and not parts.wreck and DoesEntityExist(e) and Rules.gone(s, 'vehicles', i) then
            parts.wreck = true
            CreateThread(function() s:spawnCargo(i, e, broken, true) end)
        end
    end
    for key, car in pairs(s.cargoOf or {}) do
        if not DoesEntityExist(car) then
            s:dropCargo(key)
            s.cargoOf[key] = nil
        end
    end
end
