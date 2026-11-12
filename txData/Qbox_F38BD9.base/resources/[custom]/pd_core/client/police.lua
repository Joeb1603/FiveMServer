-- Police can't shoot from vehicles (cars, bikes, helicopters) unless the player
-- they're fighting is at PD.config.copDrivebyMinWanted stars or more. Out of a
-- vehicle they fight normally, so below that level they stop and get out to shoot.
--
-- Multiplayer:
--  * Combat attributes only stick on the client that has network control of the
--    ped, so every client handles the cops it owns, and re-applies every tick so
--    the new owner takes over after ownership migrates.
--  * The decision is per cop, based on the wanted level of the player(s) that cop
--    is in combat with, not on the owning client's own wanted level. Each client
--    shares its wanted level through its player state bag ('pdWanted').

local CA_CAN_DO_DRIVEBYS = 2
local COP_PED_TYPES = {
    [6] = true,  -- PED_TYPE_COP
    [27] = true, -- PED_TYPE_SWAT
    [29] = true, -- PED_TYPE_ARMY
}

-- Share our wanted level so the clients that own the cops chasing us can read it.
CreateThread(function()
    local last = -1
    while true do
        local level = GetPlayerWantedLevel(PlayerId())
        if level ~= last then
            last = level
            LocalPlayer.state:set('pdWanted', level, true)
        end
        Wait(250)
    end
end)

local function wantedLevelOf(player)
    if player == PlayerId() then
        return GetPlayerWantedLevel(player)
    end
    return Player(GetPlayerServerId(player)).state.pdWanted or 0
end

-- Highest wanted level among the players this cop is currently fighting (0 if none).
local function targetWantedLevel(cop)
    local highest = 0
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and IsPedInCombat(cop, ped) then
            local level = wantedLevelOf(player)
            if level > highest then highest = level end
        end
    end
    return highest
end

CreateThread(function()
    while true do
        local minWanted = PD.config.copDrivebyMinWanted
        for _, ped in ipairs(GetGamePool('CPed')) do
            if not IsPedAPlayer(ped)
                and COP_PED_TYPES[GetPedType(ped)]
                and IsPedInAnyVehicle(ped, false)
                and NetworkHasControlOfEntity(ped)
            then
                SetPedCombatAttributes(ped, CA_CAN_DO_DRIVEBYS, targetWantedLevel(ped) >= minWanted)
            end
        end
        Wait(500)
    end
end)
