-- The mechanics repair the car (carmod_shop_core.sch: CMM_MAINTAIN, "Repair"): while the car needs it, the
-- main page gets their Repair row at their GET_CARMOD_REPAIR_COST (vehicle_public.sch) and hides Paint Job and
-- Benny's upgrades until it is paid; selecting it charges the price (server: pd_carmod:repair, bank then
-- wallet as their CATALOG_ITEM_FLAG_BANK_THEN_WALLET) and REPAIR_CARMOD_VEHICLE fixes the car, with the
-- mechanic's SHOP_SELL_REPAIR. The menu side is src/CarModShop/Repair.cs.

local REPAIR_COST_MAX = 1250                      -- CARMOD_REPAIR_COST_MAX
-- Benny's customs (and the arena cars) cost their tunables to repair: Carmod.isSupermodModel (shared/data.lua).
local SUPERMOD_MULTI, SUPERMOD_SERVICE, SUPERMOD_MAX = 7.0, 650, 13000   -- flow_supermod_repair_value_multi etc.

local function yes(v) return v == true or v == 1 end
-- natives without a Lua name in this runtime, by the hashes in their headers
local function ask(hash, ...) return yes(Citizen.InvokeNative(hash, ...)) end
local HAS_DAMAGE_DECALS, BUMPER_BROKEN_OFF, BUMPER_BOUNCING = 0xD37B43EB5FB2E301, 0xC9D76A6A7441F5A4, 0xB27089B11E5DBCAD
local ALL_WINDOWS_INTACT, LEFT_HEADLIGHT_DAMAGED, RIGHT_HEADLIGHT_DAMAGED = 0x9CA0CB41F81C959C, 0x957511EA92CF8139, 0x2DFAF27126D5D66A
local function tier(value, steps)
    for _, s in ipairs(steps) do if value > s[1] then return s[2] end end
    return steps[#steps][2]
end

--- GET_CARMOD_REPAIR_COST(vehID)
function Carmod.repairCost(veh)
    if veh == 0 or not DoesEntityExist(veh) then return 0 end
    local wash = 0
    local dirt = GetVehicleDirtLevel(veh)
    if dirt > 10.0 then wash = 8 elseif dirt > 5.0 then wash = 4 end
    local engine = tier(GetVehicleEngineHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 20 }, { 0.6, 40 }, { 0.4, 80 }, { -1e9, 100 } })
    local tank = tier(GetVehiclePetrolTankHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 20 }, { 0.6, 40 }, { 0.4, 60 }, { -1e9, 75 } })
    local body = tier(GetEntityHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 40 }, { 0.6, 80 }, { 0.4, 150 }, { -1e9, 200 } })
    if ask(HAS_DAMAGE_DECALS, veh, Citizen.ReturnResultAnyway()) then body = body + 50 end
    for _, front in ipairs({ true, false }) do
        if ask(BUMPER_BROKEN_OFF, veh, front, Citizen.ReturnResultAnyway()) then body = body + 50
        elseif ask(BUMPER_BOUNCING, veh, front, Citizen.ReturnResultAnyway()) then body = body + 25 end
    end
    local windows = 0
    if not ask(ALL_WINDOWS_INTACT, veh, Citizen.ReturnResultAnyway()) then
        windows = 20
        if not ask(0x49E701A18D345B0E, veh, 6, Citizen.ReturnResultAnyway()) then windows = windows + 40 end   -- SC_WINDSCREEN_FRONT
        if not ask(0x49E701A18D345B0E, veh, 7, Citizen.ReturnResultAnyway()) then windows = windows + 40 end   -- SC_WINDSCREEN_REAR
    end
    if yes(IsThisModelACar(GetEntityModel(veh))) then
        for door = 0, 5 do
            if ask(0x2ABE742A1B0BF1A6, veh, door, Citizen.ReturnResultAnyway()) then body = body + 25 end
        end
    end
    if ask(LEFT_HEADLIGHT_DAMAGED, veh, Citizen.ReturnResultAnyway()) then body = body + 15 end
    if ask(RIGHT_HEADLIGHT_DAMAGED, veh, Citizen.ReturnResultAnyway()) then body = body + 15 end
    local tyres = 0
    for wheel = 0, 7 do
        if yes(IsVehicleTyreBurst(veh, wheel, false)) then tyres = tyres + 25 end
    end
    local audio = yes(Citizen.InvokeNative(0x588C47CEDF788E4C, veh, Citizen.ReturnResultAnyway())) and 50 or 0  -- IS_VEHICLE_AUDIBLY_DAMAGED
    local total = engine + tank + body + tyres + wash + windows + audio
    if Carmod.isSupermodModel(GetEntityModel(veh)) then
        total = math.floor(total * SUPERMOD_MULTI)
        if total > math.floor(4.0 * SUPERMOD_MULTI) then total = total + SUPERMOD_SERVICE end
        if total > SUPERMOD_MAX then total = SUPERMOD_MAX end
    else
        if total > 0 then total = total + 50 end
        if total > REPAIR_COST_MAX then total = REPAIR_COST_MAX end
    end
    return total
end

exports('repairCost', function(veh) return Carmod.repairCost(veh) end)      -- (pd_mission: a heist setup's car)

--- Their repair row for the menu (after it opens, and after a repair).
function Carmod.sendRepair(s)
    if Carmod.session() ~= s then return end
    TriggerEvent('pd_carmod:cs:repair', Carmod.repairCost(s.veh), Carmod.isSupermodModel(GetEntityModel(s.veh)))
end

--- REPAIR_CARMOD_VEHICLE
local function repairCar(veh)
    if not DoesEntityExist(veh) or not yes(IsVehicleDriveable(veh, false)) then return end
    SetVehicleFixed(veh)
    SetEntityHealth(veh, 1000)
    SetVehicleEngineHealth(veh, 1000.0)
    SetVehiclePetrolTankHealth(veh, 1000.0)
    SetVehicleDirtLevel(veh, 0.0)
    RemoveDecalsFromVehicle(veh)
    TriggerEvent('pd_property:client:repaired', veh)      -- a saved car's damage as pd_property knows it
end

AddEventHandler('pd_carmod:lua:repair', function(request, price)
    CreateThread(function()
        local s = Carmod.session()
        if not s then return end
        local cost = Carmod.repairCost(s.veh)
        if cost ~= price then
            -- A part fitted since (a new bumper) or a leaking tank changed it: the row shows the new price first.
            Carmod.sendRepair(s)
            TriggerEvent('pd_carmod:cs:repairResult', request, false, cost > 0 and 'The price has changed.' or nil)
            return
        end
        local ok, r = Carmod.ask('pd_carmod:repair', cost, price)
        if ok then
            repairCar(s.veh)
            s.bought = true
            Carmod.mechanicSays(s.shop.id, 'speech:SHOP_SELL_REPAIR')
        end
        -- (nil balances when it failed: the menu read `false` as no money at all, and refused everything after it)
        local paid = ok and r or {}
        TriggerEvent('pd_carmod:cs:repairResult', request, ok == true, not ok and r or nil, paid.cash, paid.bank)
    end)
end)
