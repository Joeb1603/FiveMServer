-- Benny's upgrade, on saved vehicle properties (ox_lib's names): what their CONFIGURE_SUPERMOD_VEHICLE puts
-- on the new custom car, rebuilt from the field-by-field table their function answered
-- (tools/carmod/crawl.py upgrade_table -> data/menus_bennys.tsv `upgrade` / `when` rows):
--   stock   what the new car gets from a stock old car (their fixed interior colour, extras...)
--   copied  fields taken over as they are (performance parts, paint, plate, tint, wheels...)
--   when    a field of the old car, at a value, sets these on the new car (a Tornado's wings become its
--           chassis, xenons only in their default colour...)
-- The server works out the new car's properties with this, saves them, and the driver's client puts them on
-- the new car, so both have the same car.

-- The parts that change how a car drives, and its armour, as they are on a stock car. A client's report of a
-- street car is believed for these only as far as this server sold them for that car (pd_carmod's record of a
-- street car's purchases): a car saved from a report (Benny's upgrade, the Tracker, a garage) can't claim
-- parts nobody paid for. The rest of a report (paint, wheels, body parts) is the car as the client sees it.
Carmod.PERFORMANCE_STOCK = { modEngine = -1, modBrakes = -1, modTransmission = -1, modSuspension = -1, modArmor = -1,
    modNitrous = -1, modTurbo = false }

--- A street car's properties to save: the client's report with the performance parts from `bought`, no model, and
--- `pdBought`: the parts bought for it here. The report's other parts keep the car's look, but only pdBought counts
--- when the saved car is sold (pd_property's LSC sell value), and pd_carmod adds what is bought for it later.
function Carmod.trustStreetProps(reported, bought)
    local props = {}
    if type(reported) == 'table' then
        for k, v in pairs(reported) do props[k] = v end
    end
    for key, stock in pairs(Carmod.PERFORMANCE_STOCK) do
        local v
        if type(bought) == 'table' then v = bought[key] end
        if v == nil then v = stock end
        props[key] = v
    end
    props.model = nil
    props.pdBought = {}
    if type(bought) == 'table' then
        for k, v in pairs(bought) do props.pdBought[k] = v end
    end
    return props
end

-- ox_lib's property names for the mod slots (lib.getVehicleProperties).
Carmod.MOD_NAMES = {
    [0] = 'modSpoilers', 'modFrontBumper', 'modRearBumper', 'modSideSkirt', 'modExhaust', 'modFrame', 'modGrille',
    'modHood', 'modFender', 'modRightFender', 'modRoof', 'modEngine', 'modBrakes', 'modTransmission', 'modHorns',
    'modSuspension', 'modArmor', 'modNitrous', nil, 'modSubwoofer', nil, nil, nil, 'modFrontWheels', 'modBackWheels',
    'modPlateHolder', 'modVanityPlate', 'modTrimA', 'modOrnaments', 'modDashboard', 'modDial', 'modDoorSpeaker',
    'modSeats', 'modSteeringWheel', 'modShifterLeavers', 'modAPlate', 'modSpeakers', 'modTrunk', 'modHydrolic',
    'modEngineBlock', 'modAirFilter', 'modStruts', 'modArchCover', 'modAerials', 'modTrimB', 'modTank', 'modWindows',
    'modDoorR', 'modLivery', 'modLightbar',
}
local MOD_NAMES = Carmod.MOD_NAMES
local TOGGLE_NAMES = { [18] = 'modTurbo', [20] = 'modSmokeEnabled', [21] = 'modHydraulics', [22] = 'modXenon' }
local PLAIN = { tint = 'windowTint', pl = 'plateIndex', wt = 'wheels', lv = 'livery', lv2 = 'modRoofLivery',
    xe = 'xenonColor', ['in'] = 'interiorColor', da = 'dashboardColor', x0 = 'pearlescentColor', x1 = 'wheelColor' }

--- Writes one effect (Carmod.parseEffect) into a properties table (ox_lib's names).
function Carmod.applyToProps(props, effect)
    for key, value in pairs(effect) do
        local slot = tonumber(key:match('^m(%d+)$') or '')
        local toggle = tonumber(key:match('^t(%d+)$') or '')
        local var = tonumber(key:match('^v(%d+)$') or '')
        local neon = tonumber(key:match('^n(%d)$') or '')
        local extra = tonumber(key:match('^e(%d+)$') or '')
        if slot and MOD_NAMES[slot] then
            props[MOD_NAMES[slot]] = value
        elseif toggle and TOGGLE_NAMES[toggle] then
            props[TOGGLE_NAMES[toggle]] = value == 1
        elseif var == 23 then
            props.modCustomTiresF = value == 1
        elseif var == 24 then
            props.modCustomTiresR = value == 1
        elseif key == 'c0' then
            props.color1 = value
        elseif key == 'c1' then
            props.color2 = value
        elseif key == 'p1' and type(value) == 'table' then
            props.paintType1 = value[1]
        elseif key == 'p2' and type(value) == 'table' then
            props.paintType2 = value[1]
        elseif key == 'cp' then
            props.color1 = value or props.color1
        elseif key == 'cs' then
            props.color2 = value or props.color2
        elseif neon then
            props.neonEnabled = props.neonEnabled or { false, false, false, false }
            props.neonEnabled[neon + 1] = value == 1
        elseif key == 'nc' and type(value) == 'table' then
            props.neonColor = value
        elseif key == 'nd' and type(value) == 'table' then
            local now = type(props.neonColor) == 'table' and table.concat(props.neonColor, ',') or nil
            if not (now and Carmod.neonColours[now]) then props.neonColor = value end
        elseif key == 'sm' and type(value) == 'table' then
            props.tyreSmokeColor = value
        elseif key == 'bp' then
            props.bulletProofTyres = value == 1 -- ox_lib keeps GetVehicleTyresCanBurst under this name
        elseif extra then
            props.extras = props.extras or {}
            props.extras[tostring(extra)] = value == 1 and 0 or 1 -- ox_lib: 0 = on
        elseif PLAIN[key] then
            props[PLAIN[key]] = value
        end
    end
end

-- A field of the conversion table ("mods.11", "toggles.22", "colours"...) and the properties it is.
local function copyField(old, new, field)
    local group, sub = field:match('^(%w+)%.(%d+)$')
    sub = tonumber(sub)
    if group == 'mods' then
        new[MOD_NAMES[sub]] = old[MOD_NAMES[sub]]
    elseif group == 'toggles' then
        if TOGGLE_NAMES[sub] then new[TOGGLE_NAMES[sub]] = old[TOGGLE_NAMES[sub]] end
    elseif field == 'colours' then
        new.color1, new.color2 = old.color1, old.color2
    elseif field == 'extra' then
        new.pearlescentColor, new.wheelColor = old.pearlescentColor, old.wheelColor
    elseif field == 'mod1' then
        new.paintType1 = old.paintType1
    elseif field == 'mod2' then
        new.paintType2 = old.paintType2
    elseif field == 'tint' then
        new.windowTint = old.windowTint
    elseif field == 'neonColour' then
        new.neonColor = old.neonColor
    elseif field == 'smoke' then
        new.tyreSmokeColor = old.tyreSmokeColor
    elseif field == 'plate' then
        new.plateIndex = old.plateIndex
    elseif field == 'wheelType' then
        new.wheels = old.wheels
    elseif field == 'livery' then
        new.livery = old.livery
    elseif field == 'neon' then
        new.neonEnabled = old.neonEnabled
    elseif field == 'xenon' then
        new.xenonColor = old.xenonColor
    elseif field == 'burst' then
        new.bulletProofTyres = old.bulletProofTyres
    elseif field == 'customPrimary' then
        if type(old.color1) == 'table' then new.color1 = old.color1 end
    elseif field == 'customSecondary' then
        if type(old.color2) == 'table' then new.color2 = old.color2 end
    end
end

-- The old car's value of a field, written the way the table keys it (a number, true / false, [a,b]),
-- or nil when it is stock (the table's rules are what each value changes against a stock old car).
local function valueOf(old, field)
    local group, sub = field:match('^(%w+)%.(%d+)$')
    sub = tonumber(sub)
    if group == 'mods' then
        local v = old[MOD_NAMES[sub]]
        return (v and v >= 0) and tostring(v) or nil
    elseif group == 'toggles' then
        return (TOGGLE_NAMES[sub] and old[TOGGLE_NAMES[sub]]) and 'true' or nil
    elseif field == 'xenon' then
        return old.modXenon and tostring(old.xenonColor or 255) or nil
    elseif field == 'wheelType' then
        return old.wheels and tostring(old.wheels) or nil
    elseif field == 'tint' then
        return (old.windowTint and old.windowTint > 0) and tostring(old.windowTint) or nil
    elseif field == 'plate' then
        return (old.plateIndex and old.plateIndex > 0) and tostring(old.plateIndex) or nil
    elseif field == 'livery' then
        return (old.livery and old.livery >= 0) and tostring(old.livery) or nil
    elseif field == 'burst' then
        return old.bulletProofTyres == false and 'false' or nil
    elseif field == 'neon' and type(old.neonEnabled) == 'table' then
        local parts = {}
        for i = 1, 4 do parts[i] = old.neonEnabled[i] and 'true' or 'false' end
        return '[' .. table.concat(parts, ',') .. ']'
    end
    return nil
end

--- The new custom car's saved properties, from the old car's (their conversion), or nil when their shop
--- doesn't turn `base` into `target`.
function Carmod.convertProps(old, base, target)
    local up = Carmod.upgrades[base] and Carmod.upgrades[base][target]
    if not up then return nil end
    local new = {}
    Carmod.applyToProps(new, Carmod.parseEffect(up.stock))
    for field in pairs(up.copied) do copyField(old, new, field) end
    for field, values in pairs(up.when) do
        local value = valueOf(old, field)
        if value and values[value] then Carmod.applyToProps(new, Carmod.parseEffect(values[value])) end
    end
    new.plate = old.plate
    new.model = joaat(target)
    new.bodyHealth, new.engineHealth = 1000.0, 1000.0
    new.fuelLevel = old.fuelLevel
    return new
end
