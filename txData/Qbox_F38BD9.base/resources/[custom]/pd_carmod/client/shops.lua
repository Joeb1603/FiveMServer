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
        AddTextComponentSubstringPlayerName(Carmod.shopTitle(shop))
        EndTextCommandSetBlipName(blip)
        blips[#blips + 1] = blip
    end
end

local loadingText, showingHelp = false, false

-- Their IS_HEADING_ACCEPTABLE: the car faces the shop within the leeway (any way in the country shops).
local function facingIn(veh, shop)
    local diff = math.abs((GetEntityHeading(veh) - shop.facing.heading + 180.0) % 360.0 - 180.0)
    return diff <= shop.facing.leeway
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
        if not veh and not Carmod.inSession() and LocalPlayer.state.isLoggedIn then
            -- On foot in a shop's entry: their help (carmod_shop_core 22481), "You need a vehicle to use <shop>"
            -- (at Benny's with their website). The country shops only say it inside the shop.
            local onFoot = nil
            for _, shop in pairs(Carmod.shops) do
                local e = shop.entry
                if #(GetEntityCoords(ped) - (e.a + e.b) / 2) < 15.0 then
                    sleep = 0
                    if inBox(ped, shop) and (shop.interior ~= 'v_carmod3' or GetInteriorFromEntity(ped) ~= 0) then onFoot = shop end
                end
            end
            if onFoot then
                if not Carmod.textReady() and not loadingText then
                    loadingText = true
                    CreateThread(function() Carmod.wantText() loadingText = false end)
                end
                local label = onFoot.kind == 'bennys' and 'CMOD_FTRIG_WEB' or 'CMOD_FTRIG_VEH'
                if DoesTextLabelExist(label) and not PDNoticeShowing() then -- a notice's help text waits for nothing
                    BeginTextCommandDisplayHelp(label)
                    AddTextComponentSubstringTextLabel(onFoot.name)
                    EndTextCommandDisplayHelp(0, false, false, -1)
                    showingHelp = true
                end
            elseif showingHelp then
                showingHelp = false
                Carmod.doneWithText()
            end
        end
        if veh and not Carmod.inSession() and LocalPlayer.state.isLoggedIn then
            for id, shop in pairs(Carmod.shops) do
                if #(GetEntityCoords(veh) - shop.coords) < 60.0 then
                    sleep = 0
                    local inside = inBox(veh, shop)
                    local refusal = Carmod.refusal
                    if not inside then
                        waitForExit[id] = nil
                        if refusal and refusal.shop == id then Carmod.refusal = nil end
                    elseif not waitForExit[id] and GetPedInVehicleSeat(veh, -1) == ped and facingIn(veh, shop) then
                        waitForExit[id] = true
                        CreateThread(function() Carmod.enter(shop) end)
                    elseif refusal and refusal.shop == id then
                        -- Their help stays up while the car is in the entry; with the cops lost, it lets you in.
                        if refusal.why == 'cops' and GetPlayerWantedLevel(cache.playerId) == 0 then
                            Carmod.refusal, waitForExit[id] = nil, nil
                        else
                            if not Carmod.textReady() and not loadingText then
                                loadingText = true
                                CreateThread(function() Carmod.wantText() loadingText = false end)
                            end
                            if not PDNoticeShowing() then -- a notice's help text waits for nothing (pd_core/shared/notice.lua)
                                if refusal.label and DoesTextLabelExist(refusal.label) then
                                    BeginTextCommandDisplayHelp(refusal.label)
                                else
                                    BeginTextCommandDisplayHelp('STRING')
                                    AddTextComponentSubstringPlayerName(refusal.text)
                                end
                                EndTextCommandDisplayHelp(0, false, false, -1)
                            end
                        end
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
