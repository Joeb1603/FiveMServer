-- Where an enemy that comes back can appear (server/waves.lua asks the nearest player's game): at its own place when nobody
-- sees it, else somewhere in its range that is free, out of sight and not too near anyone (their
-- GET_SAFE_COORDS_IN_AREA_FOR_CREATING_ENTITY with fMinDistFromPlayer).

local TRIES = 60
local PED_FAR, CAR_FAR, AIR_UP = 40.0, 20.0, 100.0
local SEEN_RANGE = 200.0

local function seen(p, size, range)
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and #(GetEntityCoords(ped) - p) < range then
            if player == PlayerId() then
                if IsSphereVisible(p.x, p.y, p.z, size) then return true end
            elseif IsSphereVisibleToPlayer(player, p.x, p.y, p.z, size) then
                return true
            end
        end
    end
    return false
end

local function near(p, range)
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and #(GetEntityCoords(ped) - p) < range then return true end
    end
    return false
end

local function free(p, ask)
    if ask.car then return not IsAnyVehicleNearPoint(p.x, p.y, p.z, 5.0) end
    return not IsPositionOccupied(p.x, p.y, p.z, 0.5, false, true, true, false, false, 0, false)
end

local function find(ask, on)
    local from = ask.from
    local size, far = ask.car and 5.0 or 1.0, ask.car and CAR_FAR or PED_FAR
    if not ask.beside and not seen(from, size, SEEN_RANGE) and free(from, ask) then
        return vec4(from.x, from.y, from.z, ask.heading)
    end
    local range = math.max(ask.range, ask.min > 0 and ask.min + 50.0 or 0.0)
    if range <= 0 then return nil end                                  -- (only ever at its own place)
    local inside = GetInteriorAtCoords(from.x, from.y, from.z)
    for n = 1, TRIES do
        if not on() then return nil end
        local a = math.random() * 2 * math.pi
        local r = ask.min + (range - ask.min) * math.sqrt(math.random())
        local x, y = from.x + math.cos(a) * r, from.y + math.sin(a) * r
        local p, heading
        if ask.air then
            local ok, z = GetGroundZFor_3dCoord(x, y, from.z + 300.0, false)
            p = vec3(x, y, math.max(ok and z or from.z, from.z) + AIR_UP)
        elseif ask.car then
            local ok, at, h = GetClosestVehicleNodeWithHeading(x, y, from.z, 1, 3.0, 0)
            if ok then p, heading = at, h end
        else
            local ok, at = GetSafeCoordForPed(x, y, from.z, false, inside ~= 0 and 0 or 16)
            if ok and #(at - from) <= range + 5.0 and GetInteriorAtCoords(at.x, at.y, at.z) == inside then p = at end
        end
        if p and not near(p, far) and free(p, ask) and not seen(p, size, ask.air and 500.0 or SEEN_RANGE) then
            heading = heading or GetHeadingFromVector_2d(from.x - p.x, from.y - p.y)
            return vec4(p.x, p.y, p.z, heading)
        end
        if n % 4 == 0 then Wait(0) end
    end
end

RegisterNetEvent('pd_mission:client:waveSpot', function(sid, token, ask)
    CreateThread(function()
        local function on() return M.state ~= nil and M.state.sid == sid and M.state.phase == 'running' end
        local at = find(ask, on)
        if on() then TriggerServerEvent('pd_mission:server:waveSpot', sid, token, at and { at.x, at.y, at.z, at.w } or nil) end
    end)
end)
