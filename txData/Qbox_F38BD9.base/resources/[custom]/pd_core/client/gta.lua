-- Normal single-player-style GTA: ambient police and the regular weapon wheel.

-- Random cops, distant sirens and the 5-star cap are GTA's defaults. qbx_smallresources (removed) used to
-- switch them off; this keeps them on whatever another resource does.
CreateThread(function()
    while true do
        SetCreateRandomCops(true)
        SetCreateRandomCopsNotOnScenarios(true)
        SetCreateRandomCopsOnScenarios(true)
        DistantCopCarSirens(true)
        SetMaxWantedLevel(5)
        Wait(10000)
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
