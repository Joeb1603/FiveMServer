local config = require 'config.client'
local sharedConfig = require 'config.shared'
local currentDealer = nil
local dealerIsHome = false
local waitingDelivery = nil
local activeDelivery = nil
local deliveryTimeout = 0
local waitingKeyPress = false
local clearDealerZones -- pd_core: forward declaration, defined above InitZones
local drugDeliveryZone

---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler('isLoggedIn', nil, function(_, _, value)
    if value then
        sharedConfig.dealers = lib.callback.await('qb-drugs:server:RequestConfig', false)
        InitZones()
    else
        clearDealerZones() -- pd_core: was dealerCombo:destroy() (PolyZone)
    end
end)

local function getClosestDealer()
    local pCoords = GetEntityCoords(cache.ped)
    currentDealer = nil
    for k, v in pairs(sharedConfig.dealers) do
        local dealerCoords = vector3(v.coords.x, v.coords.y, v.coords.z)
        if #(pCoords - dealerCoords) < 2 then
            currentDealer = k
            break
        end
    end
end

-- pd_core: was TriggerServerEvent('inventory:server:OpenInventory', 'shop', ...), a qb-inventory
-- event that ox_inventory doesn't handle, so the shop never opened. Now an ox_lib menu; the
-- server (qb-drugs:server:buyDealerItem) checks distance, rep, stock and cash.
local function openDealerShop()
    getClosestDealer()
    if not currentDealer then return end
    local dealerKey = currentDealer
    local dealer = sharedConfig.dealers[dealerKey]
    local itemList = exports.ox_inventory:Items()
    local options = {}
    for slot, product in pairs(dealer.products) do
        if QBX.PlayerData.metadata.dealerrep >= product.minrep then
            local label = itemList[product.name] and itemList[product.name].label or product.name
            options[#options + 1] = {
                title = label,
                description = ('$%d each, %d in stock'):format(product.price, product.amount),
                disabled = product.amount < 1,
                onSelect = function()
                    local input = lib.inputDialog(label, {
                        { type = 'number', label = 'Amount', default = 1, min = 1, max = math.min(100, product.amount), required = true },
                    })
                    if not input or not input[1] then return end
                    TriggerServerEvent('qb-drugs:server:buyDealerItem', dealerKey, slot, math.floor(input[1]))
                end,
            }
        end
    end
    if #options == 0 then
        return exports.qbx_core:Notify(locale('error.item_unavailable'), 'error')
    end
    lib.registerContext({ id = 'qbx_drugs_dealer_shop', title = locale('info.dealer_name', dealer.name), options = options })
    lib.showContext('qbx_drugs_dealer_shop')
end

local function knockDoorAnim(home)
    local knockAnimLib = 'timetable@jimmy@doorknock@'
    local knockAnim = 'knockdoor_idle'

    if home then
        TriggerServerEvent('InteractSound_SV:PlayOnSource', 'knock_door', 0.2)
        Wait(100)
        lib.playAnim(cache.ped, knockAnimLib, knockAnim, 3.0, 3.0, -1, 1, 0, false, false, false )
        Wait(3500)
        lib.playAnim(cache.ped, knockAnimLib, 'exit', 3.0, 3.0, -1, 1, 0, false, false, false)
        Wait(1000)
        dealerIsHome = true
        TriggerEvent('chat:addMessage', {
            color = { 255, 0, 0 },
            multiline = true,
            args = {
                locale('info.dealer_name', sharedConfig.dealers[currentDealer].name),
                locale('info.fred_knock_message', QBX.PlayerData.charinfo.firstname)
            }
        })
        lib.showTextUI(locale('info.other_dealers_button'), { position = 'left-center' })
        AwaitingInput()
    else
        TriggerServerEvent('InteractSound_SV:PlayOnSource', 'knock_door', 0.2)
        Wait(100)
        lib.playAnim(cache.ped, knockAnimLib, knockAnim, 3.0, 3.0, -1, 1, 0, false, false, false )
        Wait(3500)
        lib.playAnim(cache.ped, knockAnimLib, 'exit', 3.0, 3.0, -1, 1, 0, false, false, false)
        Wait(1000)
        exports.qbx_core:Notify(locale('info.no_one_home'), 'error')
    end
end

local function knockDealerDoor()
    getClosestDealer()
    local hours = GetClockHours()
    local min = sharedConfig.dealers[currentDealer].time.min
    local max = sharedConfig.dealers[currentDealer].time.max
    if max < min then
        if hours <= max then
            knockDoorAnim(true)
        elseif hours >= min then
            knockDoorAnim(true)
        else
            knockDoorAnim(false)
        end
    else
        if hours >= min and hours <= max then
            knockDoorAnim(true)
        else
            knockDoorAnim(false)
        end
    end
end

local function requestDelivery()
    if not waitingDelivery then
        getClosestDealer()
        if not currentDealer then return end

        waitingDelivery = lib.callback.await('qb-drugs:server:requestDelivery', false, currentDealer)
        if not waitingDelivery then
            return exports.qbx_core:Notify(locale('error.pending_delivery'), 'error')
        end

        exports.qbx_core:Notify(locale('info.sending_delivery_email'), 'success')
        SetTimeout(2000, function()
            TriggerServerEvent('qb-phone:server:sendNewMail', {
                sender = sharedConfig.dealers[currentDealer].name,
                subject = 'Delivery Location',
                message = locale('info.delivery_info_email', waitingDelivery.amount, exports.ox_inventory:Items()[waitingDelivery.itemData.item].label),
                button = {
                    enabled = true,
                    buttonEvent = 'qb-drugs:client:setLocation',
                    buttonData = waitingDelivery
                }
            })
        end)
    else
        exports.qbx_core:Notify(locale('error.pending_delivery'), 'error')
    end
end

local function deliveryTimer()
    CreateThread(function()
        while deliveryTimeout - 1 > 0 do
            deliveryTimeout -= 1
            Wait(1000)
        end
        deliveryTimeout = 0
    end)
end

local function deliverStuff()
    if deliveryTimeout > 0 then
        Wait(500)
        TriggerEvent('animations:client:EmoteCommandStart', {'bumbin'})
        TriggerServerEvent('qb-drugs:server:randomPoliceAlert')
        if lib.progressCircle({
            label = locale('info.delivering_products'),
            duration = 3500,
            position = 'bottom',
            useWhileDead = false,
            canCancel = true,
            disable = { car = true, move = true, combat = true }
        }) then
            TriggerServerEvent('qb-drugs:server:successDelivery')
            activeDelivery = nil
            if config.useTarget then
                exports.ox_target:removeZone('drugDeliveryZone')
            else
                drugDeliveryZone:destroy()
            end
        else
            ClearPedTasks(cache.ped)
        end
    else
        TriggerServerEvent('qb-drugs:server:successDelivery')
    end
    deliveryTimeout = 0
end

local function setMapBlip(x, y)
    SetNewWaypoint(x, y)
    exports.qbx_core:Notify(locale('success.route_has_been_set'), 'success');
end

-- PolyZone specific functions

function AwaitingInput()
    if waitingKeyPress then return end -- pd_core: avoid two key loops (knockDoorAnim re-calls this)
    CreateThread(function()
        waitingKeyPress = true
        while waitingKeyPress do
            if not dealerIsHome then
                if IsControlPressed(0, 38) then
                    knockDealerDoor()
                end
            elseif dealerIsHome then
                if IsControlJustPressed(0, 38) then
                    openDealerShop()
                    waitingKeyPress = false
                end
                if IsControlJustPressed(0, 47) then
                    if waitingDelivery then
                        waitingKeyPress = false
                    end
                    requestDelivery()
                    dealerIsHome = false
                    waitingKeyPress = false
                end
            end
            Wait(0)
        end
    end)
end

-- pd_core: InitZones rewritten. The target branch called exports['qb-target'] (not installed)
-- and the non-target branch was commented-out PolyZone code, so no dealer was ever usable.
-- Now: ox_target box zones when UseTarget is true, ox_lib box zones + text UI otherwise.
local dealerZones = {}

local function isDealerOpen(dealer)
    local hours = GetClockHours()
    local min, max = dealer.time.min, dealer.time.max
    if max < min then
        return hours <= max or hours >= min
    end
    return hours >= min and hours <= max
end

clearDealerZones = function()
    for i = 1, #dealerZones do
        local zone = dealerZones[i]
        if type(zone) == 'table' then
            zone:remove()
        else
            exports.ox_target:removeZone(zone)
        end
    end
    dealerZones = {}
    waitingKeyPress = false
    lib.hideTextUI()
end

function InitZones()
    clearDealerZones()
    for k, v in pairs(sharedConfig.dealers) do
        local coords = vec3(v.coords.x, v.coords.y, v.coords.z)
        if config.useTarget then
            dealerZones[#dealerZones + 1] = exports.ox_target:addBoxZone({
                coords = coords,
                size = vec3(1.5, 1.5, 2.0),
                rotation = v.heading or 0.0,
                debug = false,
                options = {
                    {
                        name = 'qbx_drugs_request_' .. k,
                        icon = 'fas fa-user-secret',
                        label = locale('info.target_request'),
                        distance = 1.5,
                        onSelect = function() requestDelivery() end,
                        canInteract = function() return not waitingDelivery and isDealerOpen(v) end,
                    },
                    {
                        name = 'qbx_drugs_shop_' .. k,
                        icon = 'fas fa-user-secret',
                        label = locale('info.target_openshop'),
                        distance = 1.5,
                        onSelect = function() openDealerShop() end,
                        canInteract = function() return isDealerOpen(v) end,
                    },
                },
            })
        else
            dealerZones[#dealerZones + 1] = lib.zones.box({
                coords = coords,
                size = vec3(1.5, 1.5, 2.0),
                rotation = v.heading or 0.0,
                debug = false,
                onEnter = function()
                    lib.showTextUI(locale(dealerIsHome and 'info.other_dealers_button' or 'info.knock_button'), { position = 'left-center' })
                    AwaitingInput()
                end,
                onExit = function()
                    waitingKeyPress = false
                    dealerIsHome = false
                    lib.hideTextUI()
                end,
            })
        end
    end
end

-- Events

RegisterNetEvent('qb-drugs:client:RefreshDealers', function(DealerData)
    sharedConfig.dealers = DealerData
    Wait(1000)
    InitZones()
end)

RegisterNetEvent('qb-drugs:client:updateDealerItems', function(itemData, amount)
    TriggerServerEvent('qb-drugs:server:updateDealerItems', itemData, amount, currentDealer)
end)

RegisterNetEvent('qb-drugs:client:setDealerItems', function(itemData, amount, dealer)
    sharedConfig.dealers[dealer].products[itemData.slot].amount = sharedConfig.dealers[dealer].products[itemData.slot].amount - amount
end)

RegisterNetEvent('qb-drugs:client:setLocation', function()
    if activeDelivery then
        setMapBlip(activeDelivery.coords.x, activeDelivery.coords.y)
        exports.qbx_core:Notify(locale('error.pending_delivery'), 'error')
        return
    end
    local delivery, remainingTime = lib.callback.await('qb-drugs:server:startDelivery', false)
    if not delivery then return end
    activeDelivery = delivery
    deliveryTimeout = remainingTime
    deliveryTimer()
    setMapBlip(activeDelivery.coords.x, activeDelivery.coords.y)
    if config.useTarget then
        exports.ox_target:addBoxZone({
            name = 'drugDeliveryZone',
            coords = vec3(activeDelivery.coords.x, activeDelivery.coords.y, activeDelivery.coords.z),
            size = vec3(1.5, 1.5, 2.0),
            rotation = 0.0,
            debug = true,
            options = {
                {
                    icon = 'fas fa-user-secret',
                    label = locale('info.target_deliver'),
                    onSelect = function()
                        deliverStuff()
                        waitingDelivery = nil
                    end,
                    canInteract = function(_, distance)
                        return waitingDelivery and distance <= 2.5
                    end
                }
            }
        })
    else
        local inDeliveryZone = false
        drugDeliveryZone = lib.zones.box({
            coords = vec3(activeDelivery.coords.xyz),
            size = vec3(1.5, 1.5, 2.0),
            rotation = 0.0,
            debug = false,
            onEnter = function()
                inDeliveryZone = true
                lib.showTextUI(locale('info.deliver_items_button', activeDelivery.amount, exports.ox_inventory:Items()[activeDelivery.itemData.item].label), {
                    position = 'left-center'
                })
                CreateThread(function()
                    while inDeliveryZone do
                        if IsControlJustPressed(0, 38) then
                            deliverStuff()
                            waitingDelivery = nil
                            break
                        end
                        Wait(0)
                    end
                end)
            end,
            onExit = function()
                inDeliveryZone = false
                lib.hideTextUI()
            end
        })
    end
end)

RegisterNetEvent('qb-drugs:client:sendDeliveryMail', function(type, deliveryData)
    if type == 'perfect' then
        TriggerServerEvent('qb-phone:server:sendNewMail', {
            sender = sharedConfig.dealers[deliveryData.dealer].name,
            subject = 'Delivery',
            message = locale('info.perfect_delivery', sharedConfig.dealers[deliveryData.dealer].name)
        })
    elseif type == 'bad' then
        TriggerServerEvent('qb-phone:server:sendNewMail', {
            sender = sharedConfig.dealers[deliveryData.dealer].name,
            subject = 'Delivery',
            message = locale('info.bad_delivery')
        })
    elseif type == 'late' then
        TriggerServerEvent('qb-phone:server:sendNewMail', {
            sender = sharedConfig.dealers[deliveryData.dealer].name,
            subject = 'Delivery',
            message = locale('info.late_delivery')
        })
    end
end)
