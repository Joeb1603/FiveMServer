-- The mask shop's assistant (Rockstar's: S_M_Y_Shop_MASK at their spot, tools/clothing/maskshop.json).
-- GTA Online doesn't let you rob the mask stall, so pd_robbery has no post here: every client makes its
-- own local, invincible assistant while it is near, as pd_guns does for its clerks without pd_robbery.

local MODEL = joaat("s_m_y_shop_mask")
local POS, HEADING = vec3(-1334.8491, -1276.6334, 3.9635), 129.316
local NEAR, FAR = 60.0, 80.0

local clerk

local function spawn()
    RequestModel(MODEL)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(MODEL) and GetGameTimer() < deadline do Wait(0) end
    if not HasModelLoaded(MODEL) then return end
    clerk = CreatePed(26, MODEL, POS.x, POS.y, POS.z - 1.0, HEADING, false, false)
    SetModelAsNoLongerNeeded(MODEL)
    SetEntityInvincible(clerk, true)
    SetBlockingOfNonTemporaryEvents(clerk, true)
    SetPedCanRagdoll(clerk, false)
    FreezeEntityPosition(clerk, true)
    TaskStartScenarioInPlace(clerk, 'WORLD_HUMAN_STAND_IMPATIENT', 0, true)
end

local function remove()
    if clerk and DoesEntityExist(clerk) then DeleteEntity(clerk) end
    clerk = nil
end

CreateThread(function()
    while true do
        local distance = #(GetEntityCoords(cache.ped) - POS)
        if not clerk and distance < NEAR then spawn()
        elseif clerk and distance > FAR then remove() end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then remove() end
end)
