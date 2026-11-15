-- The mechanic of each shop, where their script stands him (S_M_M_AutoShop_01; Hao at the airport in
-- their story-mode data), playing their "missmechanic" idle: a local, invincible ped on every client
-- near the shop. Nobody can hurt or rob him (GTA doesn't either).

local DICT = 'missmechanic'
local NEAR = 80.0

local peds = {} -- shop id -> ped

local function spawn(shop)
    local model = joaat(shop.keeper.model)
    if not IsModelInCdimage(model) then model = joaat('S_M_M_AutoShop_01') end
    lib.requestModel(model, 5000)
    lib.requestAnimDict(DICT, 5000)
    local p = shop.keeper.pos
    local ped = CreatePed(26, model, p.x, p.y, p.z, p.w, false, false)
    SetModelAsNoLongerNeeded(model)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedFleeAttributes(ped, 0, false)
    SetPedDiesWhenInjured(ped, false)
    TaskPlayAnim(ped, DICT, 'work2_base', 8.0, -8.0, -1, 1, 0.0, false, false, false)
    return ped
end

CreateThread(function()
    while true do
        local here = GetEntityCoords(cache.ped)
        for id, shop in pairs(Carmod.shops) do
            local close = #(here - shop.keeper.pos.xyz) < NEAR
            if close and not (peds[id] and DoesEntityExist(peds[id])) then
                peds[id] = spawn(shop)
            elseif not close and peds[id] then
                DeleteEntity(peds[id])
                peds[id] = nil
            elseif close and peds[id] and not IsEntityPlayingAnim(peds[id], DICT, 'work2_base', 3) then
                TaskPlayAnim(peds[id], DICT, 'work2_base', 8.0, -8.0, -1, 1, 0.0, false, false, false)
            end
        end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, ped in pairs(peds) do
        if DoesEntityExist(ped) then DeleteEntity(ped) end
    end
end)
