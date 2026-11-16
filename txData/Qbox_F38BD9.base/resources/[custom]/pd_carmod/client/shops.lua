-- The shops on the map: a blip each, and their entry box (an angled area, as their script's
-- GET_CARMOD_ENTRY_COORDS gives it). Driving into the box as the driver brings the car in, as in GTA;
-- after a visit the box has to be left before it triggers again.

local blips = {}
local waitForExit = {} -- shop id -> true until the car has left the box

local function addBlips()
    for _, shop in pairs(Carmod.shops) do
        local blip = AddBlipForCoord(shop.coords.x, shop.coords.y, shop.coords.z)
        SetBlipSprite(blip, shop.blip)
        SetBlipAsShortRange(blip, true)
        SetBlipScale(blip, 0.8)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(shop.banner == 'shopui_title_carmod2' and "Beeker's Garage" or 'Los Santos Customs')
        EndTextCommandSetBlipName(blip)
        blips[#blips + 1] = blip
    end
end

local function inBox(entity, shop)
    local e = shop.entry
    return IsEntityInAngledArea(entity, e.a.x, e.a.y, e.a.z, e.b.x, e.b.y, e.b.z, e.width + 0.0, false, true, 0)
end

CreateThread(function()
    addBlips()
    while true do
        local sleep = 500
        local ped = cache.ped
        local veh = cache.vehicle
        if veh and not Carmod.inSession() and LocalPlayer.state.isLoggedIn then
            for id, shop in pairs(Carmod.shops) do
                if #(GetEntityCoords(veh) - shop.coords) < 60.0 then
                    sleep = 0
                    local inside = inBox(veh, shop)
                    if not inside then
                        waitForExit[id] = nil
                    elseif not waitForExit[id] and GetPedInVehicleSeat(veh, -1) == ped and GetEntitySpeed(veh) < 6.0 then
                        waitForExit[id] = true
                        Carmod.enter(shop)
                    end
                end
            end
        end
        Wait(sleep)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, blip in ipairs(blips) do RemoveBlip(blip) end
end)
