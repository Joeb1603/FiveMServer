-- Glue between this Lua side and the C# menu (CarModShop.net.dll, source in src/CarModShop).
-- Lua -> C#: pd_carmod:cs:open / result / close / dev / switch      C# -> Lua: pd_carmod:lua:opened / buy / upgrade / closed / notify
-- Purchases go through the server here; the menu never talks to the server itself.

local openWait -- promise while the menu is opening

--- A server callback that always comes back: false and why when it fails (ox_lib throws on a lost answer), so the
--- menu is never left waiting.
function Carmod.ask(name, ...)
    local r = table.pack(pcall(lib.callback.await, name, false, ...))
    if not r[1] then
        print(('^3[pd_carmod] %s: %s^7'):format(name, tostring(r[2])))
        return false, "The shop didn't answer. Try again."
    end
    return table.unpack(r, 2, r.n)
end

AddEventHandler('pd_carmod:lua:opened', function(ok, reason)
    if openWait then openWait:resolve({ ok = ok, reason = reason }) end
end)

function Carmod.menuOpen(s)
    openWait = promise.new()
    local d = s.data
    TriggerEvent('pd_carmod:cs:open', s.net, d.model, d.root, d.version, d.cash, d.bank, s.shop.banner, s.shop.interior, s.shop.kind)
    local result = Citizen.Await(openWait)
    openWait = nil
    return result.ok, result.reason
end

function Carmod.menuClose(how)
    TriggerEvent('pd_carmod:cs:close', how)
end

AddEventHandler('pd_carmod:lua:closed', function()
    CreateThread(Carmod.leave)
end)

AddEventHandler('pd_carmod:lua:notify', function(text)
    Carmod.notify(text, 'inform')
end)

AddEventHandler('pd_carmod:lua:buy', function(request, page, index, price, pearl)
    CreateThread(function()
        local s = Carmod.session()
        if not s then return end
        local ok, data = Carmod.ask('pd_carmod:buy', page, index, price, s.data.version, math.tointeger(pearl) or -1)
        if ok then
            s.bought = true
            -- (A "Done. It will be on the car next time you take it out." note used to follow every purchase on
            -- an owned car; Joe didn't want it, 2026-11-17.)
            TriggerEvent('pd_carmod:cs:result', request, true, nil, data.cash, data.bank)
        else
            TriggerEvent('pd_carmod:cs:result', request, false, data or 'That did not work.', nil, nil)
        end
    end)
end)

-- ---- The plate (ours: Remove Plate / Refit Plate on the Plate page, src/CarModShop/Plate.cs) ---------------
AddEventHandler('pd_carmod:lua:plate', function(request, action)
    CreateThread(function()
        local s = Carmod.session()
        if not s then return end
        local ok, data = Carmod.ask('pd_carmod:plate', action)
        if ok then
            s.bought = true
            -- The server set it too; ours shows it at once (the menu reads the plate back).
            if DoesEntityExist(s.veh) then SetVehicleNumberPlateText(s.veh, data.plate) end
            TriggerEvent('pd_carmod:cs:plateResult', request, true, nil, data.cash, data.bank)
        else
            TriggerEvent('pd_carmod:cs:plateResult', request, false, data or 'That did not work.', nil, nil)
        end
    end)
end)

-- ---- Benny's upgrade ------------------------------------------------------------------------------------
-- The server saves the custom car and creates it where the old one stands; here, as their
-- PROCCESS_SUPERMOD_VEHICLE_UPGRADE does: the properties their conversion gives it, the player warped in,
-- the old car gone, their screen effect and sound, Benny's line, and the menu carrying on with the new car.

-- Their upgrade sounds (carmod_shop_core 46926-47006): the custom model -> sound, sound set, audio bank.
local UPGRADE_SOUND = {
    sultanrs = { 'SultanRS_Upgrade', 'JA16_Super_Mod_Garage_Sounds', 'DLC_JA16/MOD_SHOP_SULTANRS' },
    banshee2 = { 'Banshee2_Upgrade', 'JA16_Super_Mod_Garage_Sounds', 'DLC_JA16/MOD_SHOP_BANSHEE2' },
    faction3 = { 'Faction3_Upgrade', 'Low2_Super_Mod_Garage_Sounds' },
}
-- Their lowriders (SUPERMOD_FLAG_HAS_HYDRAULICS): bounced after the upgrade, and the lowrider sound.
local HYDRAULIC = {}
for _, name in ipairs({ 'buccaneer2', 'chino2', 'faction2', 'faction3', 'moonbeam2', 'primo2', 'voodoo', 'sabregt2',
    'tornado5', 'virgo2', 'minivan2', 'slamvan3', 'manana2', 'peyote3', 'glendale2' }) do
    HYDRAULIC[name] = true
end
local SET_RAISE = 0x6587552E6995C1A3 -- SET_HYDRAULIC_SUSPENSION_RAISE_FACTOR (Lua has no name for it)

local function playUpgradeEffect(model, veh)
    local sound = UPGRADE_SOUND[model]
    if sound and sound[3] then
        local deadline = GetGameTimer() + 2000
        while not RequestScriptAudioBank(sound[3], false) and GetGameTimer() < deadline do Wait(0) end
    end
    AnimpostfxPlay('MP_corona_switch_supermod', 0, false)
    if sound then
        PlaySoundFrontend(-1, sound[1], sound[2], true)
    elseif HYDRAULIC[model] then
        PlaySoundFrontend(-1, 'Lowrider_Upgrade', 'Lowrider_Super_Mod_Garage_Sounds', true)
    else
        PlaySoundFrontend(-1, 'Super_Mod_Garage_Upgrade_Car_Default', 'Lowrider_Super_Mod_Garage_Sounds', true)
    end
    if HYDRAULIC[model] then
        -- Their PROCESS_HYDRAULIC_BOUNCE: the front up, down and up again over a second and a half.
        CreateThread(function()
            for _, f in ipairs({ 1.0, 0.0, 1.0, 0.0 }) do
                for wheel = 0, 1 do Citizen.InvokeNative(SET_RAISE, veh, wheel, f + 0.0) end
                Wait(375)
            end
        end)
    end
end

AddEventHandler('pd_carmod:lua:upgrade', function(request, page, index, price)
    CreateThread(function()
        local s = Carmod.session()
        if not s then return end
        local reported = lib.getVehicleProperties(s.veh)
        -- The new car is made where this one stands: this one stops colliding first, and the visit
        -- doesn't count the player getting out of it as leaving.
        local old = s.veh
        s.swapping = true
        SetEntityCollision(old, false, false)
        local ok, data = Carmod.ask('pd_carmod:upgrade', page, index, price, s.data.version, reported)
        if not ok then
            s.swapping = nil
            SetEntityCollision(old, true, true)
            TriggerEvent('pd_carmod:cs:result', request, false, data or 'That did not work.', nil, nil)
            return
        end
        s.bought = true
        local deadline = GetGameTimer() + 5000
        local new = 0
        while GetGameTimer() < deadline do
            new = NetworkGetEntityFromNetworkId(data.net)
            if new ~= 0 and DoesEntityExist(new) then break end
            Wait(0)
        end
        if new == 0 then
            s.swapping = nil
            SetEntityCollision(old, true, true)
            TriggerEvent('pd_carmod:cs:result', request, false, 'Your car is saved as upgraded: take it out of a garage.', data.cash, data.bank)
            return
        end
        NetworkRequestControlOfEntity(new)
        while not NetworkHasControlOfEntity(new) and GetGameTimer() < deadline + 2000 do Wait(0) end
        SetVehicleModKit(new, 0)
        lib.setVehicleProperties(new, data.props)
        SetVehicleOnGroundProperly(new)
        TaskWarpPedIntoVehicle(cache.ped, new, -1)
        local seated = GetGameTimer() + 2000
        while GetVehiclePedIsIn(cache.ped, false) ~= new and GetGameTimer() < seated do Wait(0) end
        Carmod.swapCar(new, data.net, data.model, data.root)
        TriggerServerEvent('pd_carmod:server:upgraded')
        playUpgradeEffect(data.model, new)
        Carmod.mechanicSays(s.shop.id, 'speech:LR_UPGRADE_SUPERMOD')
        TriggerEvent('pd_carmod:cs:switch', request, data.net, data.model, data.root, data.cash, data.bank)
    end)
end)

-- Dev: drive the menu from devexec (tools/carmod/menu.py), and fire requests straight at the server
-- (tools/fivem/snippets/carmod_refusals.lua): the server must refuse whatever doesn't add up.
exports('devMenu', function(cmd, arg) TriggerEvent('pd_carmod:cs:dev', cmd, arg) end)
exports('devBuy', function(page, index, price, version)
    local ok, result = lib.callback.await('pd_carmod:buy', false, page, index, price, version or Carmod.version)
    return { ok = ok, result = result }
end)
exports('devEnterRaw', function(shopId, net)
    local ok, result, why = lib.callback.await('pd_carmod:enter', false, shopId, net)
    if ok then TriggerServerEvent('pd_carmod:server:exit') end -- only asking: no visit follows
    return { ok = ok, result = type(result) == 'string' and result or nil, why = why }
end)
exports('devPage', function(model)
    local car = Carmod.cars[model]
    return car and car.root
end)
exports('devVersion', function() return Carmod.version end)
-- Benny's: a car's root page at a kind of shop, its upgrade rows, and an upgrade asked straight of the server.
exports('devPageOf', function(kind, model)
    local car = Carmod.carsOf[kind] and Carmod.carsOf[kind][model]
    return car and car.root
end)
exports('devUpgradeRows', function(model)
    local out, car = {}, Carmod.carsOf.bennys[model]
    if not car or not car.root then return out end
    for _, index in ipairs(Carmod.pages[car.root].order) do
        local opens = Carmod.pages[car.root].rows[index].opens
        local page = opens and Carmod.pages[opens]
        if page and (page.menu == 'CMM_SUPERMOD' or page.menu == 'CMM_SUPERMOD_TWO') then
            for _, i in ipairs(page.order) do
                out[#out + 1] = { page = page.id, index = i, model = page.rows[i].upgrade, price = page.rows[i].price }
            end
        end
    end
    return out
end)
exports('devUpgrade', function(page, index, price, version)
    local s = Carmod.session()
    local ok, result = lib.callback.await('pd_carmod:upgrade', false, page, index, price, version or Carmod.version,
        s and lib.getVehicleProperties(s.veh) or {})
    return { ok = ok, result = type(result) == 'string' and result or (type(result) == 'table' and 'ok' or nil) }
end)
