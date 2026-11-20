-- Mission peds' behaviour, run by whichever client owns each one (natives that change a ped only stick there, and
-- control moves between players), re-applied every half second so a new owner applies it too. A collected ped
-- (their GET_AND_DELIVER) joins its collector's ped group: it follows them and gets into their vehicle with them.

local R = Mission.RELATION
local PLAYER = joaat('PLAYER')
-- Their ped relation to the player's team (ciPED_RELATION_SHIP_*) -> a group with GTA's relationship level to players
-- (1 respect, 4 dislike: reacts when provoked, 5 hate: fights on sight).
local GROUPS = {
    [R.LIKE] = { name = 'PD_MISSION_LIKE', level = 1 },
    [R.DISLIKE] = { name = 'PD_MISSION_DISLIKE', level = 4 },
    [R.HATE] = { name = 'PD_MISSION_HATE', level = 5 },
}
for _, g in pairs(GROUPS) do
    AddRelationshipGroup(g.name)
    g.hash = joaat(g.name)
    SetRelationshipBetweenGroups(g.level, g.hash, PLAYER)
    SetRelationshipBetweenGroups(g.level, PLAYER, g.hash)
end

local applied = {}                  -- ped -> the setting applied last (re-applied when it changes or ownership moves)

local function behave(ped, info, collector)
    local rel = info.relation and info.relation[(M.state and M.state.team or 0) + 1]
    local key = ('%s:%s'):format(tostring(rel), tostring(collector))
    if applied[ped] == key then return end
    applied[ped] = key
    local g = GROUPS[rel] or GROUPS[R.DISLIKE]
    SetPedRelationshipGroupHash(ped, g.hash)
    if rel == R.HATE then
        SetPedCombatAttributes(ped, 46, true)          -- fight to the end
    elseif rel == R.LIKE then
        SetBlockingOfNonTemporaryEvents(ped, true)     -- a friend on the job doesn't run off when shots go off
        SetPedFleeAttributes(ped, 0, false)
        SetPedKeepTask(ped, true)
    end
end

local function follow(ped, mine)
    local group = GetPedGroupIndex(PlayerPedId())
    if mine then
        if not IsPedGroupMember(ped, group) then
            SetPedAsGroupMember(ped, group)
            SetPedNeverLeavesGroup(ped, true)
            SetGroupSeparationRange(group, 999.0)
            SetPedCanTeleportToGroupLeader(ped, group, true)
        end
    elseif IsPedGroupMember(ped, group) then
        RemovePedFromGroup(ped)
    end
end

local seated = {}                   -- ped -> put in its vehicle once (it may get out later by itself)

--- A ped the mission places in a vehicle (their iVehicle / iVehicleSeat) is put there once, by whoever owns it.
local function seat(ped, i)
    local d = M.mission and M.mission.peds[i + 1]
    if seated[ped] or not d or (d.vehicle or -1) < 0 then return end
    local v = M.entity('vehicles', d.vehicle)
    if not v then return end
    seated[ped] = true
    if not IsPedInVehicle(ped, v, false) then SetPedIntoVehicle(ped, v, d.seat or -1) end
end

--- A stand-in until mission pilots fly: a helicopter the mission places in the air stays there, rotors turning
--- (the Fleeca finale's Cargobob, which their pilot holds over the road).
local function hover(v, i)
    local d = M.mission and M.mission.vehicles[i + 1]
    if not d or d.type ~= 'heli' or Entity(v).state.pdMissionHover then return end
    local found, ground = GetGroundZFor_3dCoord(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, false)
    if found and d.pos[3] - ground < 5.0 then return end       -- placed on the ground: nothing to hold up
    FreezeEntityPosition(v, true)
    SetVehicleEngineOn(v, true, true, false)
    SetHeliBladesFullSpeed(v)
    Entity(v).state:set('pdMissionHover', true, true)
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' then
            local me = M.serverId()
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local ped = M.entity('peds', i)
                if ped then
                    local info = Entity(ped).state.pdMission or {}
                    local collector = s.collected[idx]
                    if collector == me and not NetworkHasControlOfEntity(ped) then
                        NetworkRequestControlOfEntity(ped)
                    end
                    if NetworkHasControlOfEntity(ped) then
                        behave(ped, info, collector)
                        follow(ped, collector == me)
                        seat(ped, i)
                    else
                        applied[ped] = nil
                    end
                end
            end
            for idx in pairs(s.net.vehicles) do
                local v = M.entity('vehicles', tonumber(idx))
                if v and NetworkHasControlOfEntity(v) then hover(v, tonumber(idx)) end
            end
            Wait(500)
        else
            applied, seated = {}, {}
            Wait(1000)
        end
    end
end)
