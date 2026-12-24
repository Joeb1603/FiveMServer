-- Normal single-player-style GTA: ambient police and the regular weapon wheel.

-- Random cops, distant sirens and the 5-star cap are GTA's defaults. qbx_smallresources (removed) used to
-- switch them off; this keeps them on whatever another resource does.
local maxWanted, maxWantedBy = 5, nil
local noCops = false                    -- no police about at all (policeOverride)

local function randomCops()
    SetCreateRandomCops(not noCops)
    SetCreateRandomCopsNotOnScenarios(not noCops)
    SetCreateRandomCopsOnScenarios(not noCops)
end

CreateThread(function()
    while true do
        randomCops()
        DistantCopCarSirens(true)
        SetMaxWantedLevel(maxWanted)
        Wait(10000)
    end
end)

-- Another resource of ours can hold the max wanted level below 5 for a while (pd_mission: a heist rule with no
-- police), and with `none` keep every policeman off the streets and make no crime count (Rockstar's
-- CLIENT_SET_POLICE(POLICE_OFF)). `nil` gives it all back; so does the holder stopping.
local function setNoCops(on)
    if on == noCops then return end
    noCops = on
    randomCops()
    SetWantedLevelMultiplier(on and 0.0 or 1.0)
    SetDitchPoliceModels(on)
end

exports('policeOverride', function(max, none)
    maxWantedBy = max and GetInvokingResource() or nil
    maxWanted = max and math.max(0, math.min(5, math.floor(max))) or 5
    SetMaxWantedLevel(maxWanted)
    setNoCops(max ~= nil and none == true)
    return true
end)

AddEventHandler('onClientResourceStop', function(res)
    if res == maxWantedBy then
        maxWanted, maxWantedBy = 5, nil
        SetMaxWantedLevel(5)
        setNoCops(false)
    end
end)

-- ox_inventory blocks the GTA weapon wheel (it equips weapons from inventory slots instead).
-- Override it so the normal wheel (TAB) works with whatever weapons the ped is carrying.
local function enableWeaponWheel()
    if GetResourceState('ox_inventory') ~= 'started' then return end
    pcall(function() exports.ox_inventory:weaponWheel(true) end)
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    Wait(1000) -- ox_inventory resets the wheel while it sets the player up
    enableWeaponWheel()
end)

-- Keys 1-5 are GTA's own number-key weapon select (as in GTA Online): ox_inventory's hotbar keys on them are
-- gone (its inventory only holds cash), so nothing here turns them off any more.

AddEventHandler('onClientResourceStart', function(resource)
    if resource == 'ox_inventory' or resource == GetCurrentResourceName() then
        SetTimeout(1000, enableWeaponWheel)
    end
end)
