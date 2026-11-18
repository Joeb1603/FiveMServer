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

-- Keys 1-5 belong to the ox_inventory hotbar (patched to work with the wheel on), so GTA's own
-- number-key weapon select on those keys is turned off. Weapons: TAB wheel or mouse scroll.
-- 1 unarmed, 2 melee, 3 shotgun, 4 heavy, 5 special (6-9 are left alone).
-- Disabling any weapon-select control makes GTA disable the whole group, TAB wheel and scroll
-- included, so only disable them on frames where one of these keys is actually held.
local NUMBER_WEAPON_SELECT = { 157, 158, 160, 164, 165 }
CreateThread(function()
    while true do
        local held = false
        for i = 1, #NUMBER_WEAPON_SELECT do
            if IsControlPressed(0, NUMBER_WEAPON_SELECT[i]) or IsDisabledControlPressed(0, NUMBER_WEAPON_SELECT[i]) then
                held = true
                break
            end
        end
        if held then
            for i = 1, #NUMBER_WEAPON_SELECT do
                DisableControlAction(0, NUMBER_WEAPON_SELECT[i], true)
            end
        end
        Wait(0)
    end
end)

AddEventHandler('onClientResourceStart', function(resource)
    if resource == 'ox_inventory' or resource == GetCurrentResourceName() then
        SetTimeout(1000, enableWeaponWheel)
    end
end)
