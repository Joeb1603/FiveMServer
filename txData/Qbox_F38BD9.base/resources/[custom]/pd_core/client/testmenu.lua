-- Test menu (admin only): /testmenu or F6. A vMenu-style ox_lib menu with every Qbox feature on
-- the server. Each feature has Set me up (server grants job/items/money/licences), Teleport, Steps
-- and a Tested tick. Ticks live in this client's KVP (per player, personal checklist).
--
-- Backspace goes back a level, Escape closes. Each page keeps its highlighted row: going back, or
-- opening the menu again, lands on the row you were on.

local MENU_MAIN, MENU_CAT, MENU_FEAT, MENU_TOOLS = 'pd_test_main', 'pd_test_cat', 'pd_test_feat', 'pd_test_tools'

-- Dynasty 8's apartments and garages (pd_property): their names are the game's MP_PROP_n labels.
local PROPERTY_COUNT = 85

local scrapList = {}
RegisterNetEvent('qbx_scrapyard:client:setNewVehicles', function(list)
    scrapList = type(list) == 'table' and list or {}
end)

local function notify(msg, kind)
    exports.qbx_core:Notify(msg, kind or 'inform')
end

---------------------------------------------------------------- progress

local function isTested(id) return GetResourceKvpInt('pd_test_' .. id) == 1 end
local function setTested(id, on) SetResourceKvpInt('pd_test_' .. id, on and 1 or 0) end

local function countTested(cat)
    local done, total = 0, 0
    for _, f in ipairs(PD.testFeatures) do
        if not cat or f.cat == cat then
            total += 1
            if isTested(f.id) then done += 1 end
        end
    end
    return done, total
end

---------------------------------------------------------------- remembered rows

local remembered = {} -- page key -> the row last highlighted on it

local function rememberOn(key)
    return function(selected) remembered[key] = selected end
end

local function show(id, key)
    lib.showMenu(id, remembered[key] or 1)
end

---------------------------------------------------------------- actions

local function teleportTo(coords)
    local ped = cache.ped
    local entity = (cache.vehicle and GetPedInVehicleSeat(cache.vehicle, -1) == ped) and cache.vehicle or ped
    PD.fadeOut(300)
    RequestCollisionAtCoord(coords.x, coords.y, coords.z)
    SetEntityCoordsNoOffset(entity, coords.x, coords.y, coords.z, false, false, false)
    SetEntityHeading(entity, coords.w or 0.0)
    local start = GetGameTimer()
    while not HasCollisionLoadedAroundEntity(entity) and GetGameTimer() - start < 5000 do Wait(0) end
    -- Snap to the ground if the stored z is a little off (outdoor spots); interiors are left alone.
    local found, groundZ = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z + 2.0, false)
    if found and math.abs(groundZ - coords.z) < 3.0 then
        SetEntityCoordsNoOffset(entity, coords.x, coords.y, groundZ + (entity == ped and 0.0 or 0.5), false, false, false)
    end
    PD.fadeIn(300)
end

local function spawnScrapCar()
    if #scrapList == 0 then
        return notify('No scrapyard list yet: rejoin, or wait for the hourly list', 'error')
    end
    local model = scrapList[math.random(#scrapList)]
    local hash = joaat(model)
    if not IsModelInCdimage(hash) then return notify(('Model %s not found'):format(model), 'error') end
    lib.requestModel(hash, 10000)
    local pos = GetOffsetFromEntityInWorldCoords(cache.ped, 0.0, 5.0, 0.0)
    local veh = CreateVehicle(hash, pos.x, pos.y, pos.z, GetEntityHeading(cache.ped), true, false)
    SetModelAsNoLongerNeeded(hash)
    SetVehicleNumberPlateText(veh, 'PDTEST')
    SetVehicleOnGroundProperly(veh)
    TaskWarpPedIntoVehicle(cache.ped, veh, -1)
    notify(('Spawned %s (on the wanted list)'):format(model), 'success')
end

local function runSetup(feature)
    local opt
    if feature.setup and feature.setup.special == 'apartment' then
        local options = {}
        for i = 1, PROPERTY_COUNT do options[i] = { value = i, label = ('%d. %s'):format(i, GetLabelText('MP_PROP_' .. i)) } end
        local input = lib.inputDialog('Pick a property', {
            { type = 'select', label = 'Apartment or garage', options = options, required = true, default = 1, searchable = true },
        })
        if not input then return end
        opt = input[1]
    elseif feature.setup and feature.setup.special == 'jail' then
        local ok = lib.alertDialog({
            header = 'Jail yourself?',
            content = 'Your inventory is confiscated and your job set to unemployed. Checkout returns the items; breaking out loses them.',
            centered = true, cancel = true,
        })
        if ok ~= 'confirm' then return end
    end

    local ok, msg, extra = lib.callback.await('pd_core:test:setup', false, feature.id, opt)
    if not ok then return notify(msg or 'Setup failed', 'error') end

    for _, weapon in ipairs(feature.setup and feature.setup.pedWeapons or {}) do
        GiveWeaponToPed(cache.ped, joaat(weapon), 250, false, true)
    end
    extra = extra or {}
    if extra.teleport then
        local c = extra.teleport
        teleportTo(vec4(c.x, c.y, c.z, GetEntityHeading(cache.ped)))
    end
    if extra.scrapcar then spawnScrapCar() end
    notify(('Set up: %s'):format(feature.label), 'success')
    if extra.bossmenu then
        exports.qbx_management:OpenBossMenu('job')
        return false -- the boss menu takes over; don't reopen ours
    end
end

local function showSteps(feature)
    local lines = {}
    for i, step in ipairs(feature.steps or {}) do lines[i] = ('%d. %s'):format(i, step) end
    lib.alertDialog({
        header = feature.label,
        content = table.concat(lines, '  \n'),
        centered = true,
        size = 'lg',
    })
end

local function tool(name, arg)
    local ok, msg = lib.callback.await('pd_core:test:tool', false, name, arg)
    if msg then notify(msg, ok and 'success' or 'error') end
    return ok
end

---------------------------------------------------------------- menus

local openMain, openCategory, openFeature, openTools

--- Escape closes the menu on key down; its key up would then open GTA's pause menu. Keep the pause
--- controls off for a moment.
local function swallowPause()
    CreateThread(function()
        local untilMs = GetGameTimer() + 500
        while GetGameTimer() < untilMs do
            DisableControlAction(0, 199, true)
            DisableControlAction(0, 200, true)
            Wait(0)
        end
    end)
end

local function backOnBackspace(parent)
    return function(keyPressed)
        if keyPressed == 'Backspace' and parent then parent()
        elseif keyPressed == 'Escape' then swallowPause() end
    end
end

openFeature = function(feature, fromCat)
    local options = {}
    local actions = {}
    local function add(option, action)
        options[#options + 1] = option
        actions[#options] = action
    end

    if feature.setup then
        add({ label = 'Set me up', icon = 'wand-magic-sparkles', description = 'Job, items, money, licences, time as needed' }, function() return runSetup(feature) end)
    end
    if feature.tp then
        add({ label = 'Teleport there', icon = 'location-dot' }, function() teleportTo(feature.tp) end)
    end
    for _, spot in ipairs(feature.extraTp or {}) do
        add({ label = 'Teleport: ' .. spot.label, icon = 'location-arrow' }, function() teleportTo(spot.coords) end)
    end
    add({ label = 'Steps', icon = 'list-ol', description = 'How to test it' }, function() showSteps(feature) end)
    add({ label = 'Tested', icon = 'check', checked = isTested(feature.id), close = false }, 'tick')

    lib.registerMenu({
        id = MENU_FEAT,
        title = feature.label .. (feature.needs2p and ' (2P)' or ''),
        position = 'top-left',
        options = options,
        onCheck = function(selected, checked)
            if actions[selected] == 'tick' then setTested(feature.id, checked) end
        end,
        onSelected = rememberOn('feat:' .. feature.id),
        onClose = backOnBackspace(function() openCategory(fromCat) end),
    }, function(selected)
        local action = actions[selected]
        if type(action) ~= 'function' then return end
        -- Reopen afterwards (vMenu-style), unless the action handed over to another UI.
        if action() ~= false then openFeature(feature, fromCat) end
    end)
    show(MENU_FEAT, 'feat:' .. feature.id)
end

openCategory = function(cat)
    local options, features = {}, {}
    for _, f in ipairs(PD.testFeatures) do
        if f.cat == cat then
            features[#features + 1] = f
            options[#options + 1] = {
                label = (isTested(f.id) and '✓ ' or '') .. f.label .. (f.needs2p and ' (2P)' or ''),
                description = f.needs2p and 'Part of this needs a second player' or nil,
            }
        end
    end
    local done, total = countTested(cat)
    lib.registerMenu({
        id = MENU_CAT,
        title = ('%s (%d/%d)'):format(cat, done, total),
        position = 'top-left',
        options = options,
        onSelected = rememberOn('cat:' .. cat),
        onClose = backOnBackspace(function() openMain() end),
    }, function(selected)
        openFeature(features[selected], cat)
    end)
    show(MENU_CAT, 'cat:' .. cat)
end

openTools = function()
    local options = {
        { label = 'Heal / revive me', icon = 'heart-pulse' },
        { label = 'Set time', icon = 'clock', values = { '08:00', '12:00', '18:00', '23:00', '03:00' }, defaultIndex = 2 },
        { label = 'Make me unemployed', icon = 'user-slash' },
        { label = 'Release me from jail', icon = 'door-open' },
        { label = 'Reset robbery cooldowns', icon = 'rotate', description = 'Restarts the bank, jewellery, house, store and truck robbery resources' },
        { label = 'Fast-grow my plants', icon = 'seedling', description = 'Weed plants within 15m go to the final stage' },
        { label = 'Clear all Tested ticks', icon = 'eraser' },
    }
    local hours = { 8, 12, 18, 23, 3 }
    lib.registerMenu({
        id = MENU_TOOLS,
        title = 'Test tools',
        position = 'top-left',
        options = options,
        onSelected = rememberOn('tools'),
        onClose = backOnBackspace(function() openMain() end),
    }, function(selected, scrollIndex)
        if selected == 1 then tool('heal')
        elseif selected == 2 then tool('time', hours[scrollIndex or 2])
        elseif selected == 3 then tool('unemployed')
        elseif selected == 4 then tool('release')
        elseif selected == 5 then tool('restart')
        elseif selected == 6 then tool('fastgrow')
        elseif selected == 7 then
            for _, f in ipairs(PD.testFeatures) do setTested(f.id, false) end
            notify('All ticks cleared', 'success')
        end
        openTools()
    end)
    show(MENU_TOOLS, 'tools')
end

-- Guns handed out by "Give me money and guns" (plain ped weapons, for this session, like pickups).
local LOADOUT = { 'WEAPON_PISTOL', 'WEAPON_SMG', 'WEAPON_CARBINERIFLE', 'WEAPON_PUMPSHOTGUN', 'WEAPON_SNIPERRIFLE',
    'WEAPON_KNIFE', 'WEAPON_GRENADE' }

local function giveLoadout()
    if not tool('loadout') then return end
    for _, name in ipairs(LOADOUT) do
        local hash = joaat(name)
        GiveWeaponToPed(cache.ped, hash, 0, false, false)
        local ok, max = GetMaxAmmo(cache.ped, hash)
        SetPedAmmo(cache.ped, hash, (ok and max and max > 0) and max or 250)
    end
end

local function clearWanted()
    ClearPlayerWantedLevel(cache.playerId)
    SetPlayerWantedLevelNow(cache.playerId, false)
    LocalPlayer.state:set('pdWanted', 0, true)
    notify('Wanted level cleared', 'success')
end

-- The map waypoint's ground: probe from high up until the collision there has loaded.
local function teleportToWaypoint()
    local blip = GetFirstBlipInfoId(8)
    if not DoesBlipExist(blip) then return notify('Set a waypoint on the map first', 'error') end
    local wp = GetBlipInfoIdCoord(blip)
    local ped = cache.ped
    local veh = GetVehiclePedIsIn(ped, false)
    local ent = (veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped) and veh or ped
    DoScreenFadeOut(250)
    while not IsScreenFadedOut() do Wait(0) end
    FreezeEntityPosition(ent, true)
    local groundZ
    for z = 1000.0, 0.0, -50.0 do
        SetEntityCoordsNoOffset(ent, wp.x, wp.y, z, false, false, false)
        RequestCollisionAtCoord(wp.x, wp.y, z)
        local t = GetGameTimer() + 1000
        while not HasCollisionLoadedAroundEntity(ent) and GetGameTimer() < t do Wait(0) end
        local found, gz = GetGroundZFor_3dCoord(wp.x, wp.y, z, false)
        if found then groundZ = gz break end
    end
    SetEntityCoordsNoOffset(ent, wp.x, wp.y, (groundZ or 200.0) + 1.0, false, false, false)
    if ent == veh then SetVehicleOnGroundProperly(veh) end
    FreezeEntityPosition(ent, false)
    DoScreenFadeIn(250)
    if not groundZ then notify('No ground found there: dropped from 200 m', 'inform') end
end

-- A networked T20 where the player stands, with the player in the driver's seat.
local function spawnT20()
    local model = joaat('t20')
    if not pcall(lib.requestModel, model, 10000) then return notify('Could not load the T20', 'error') end
    local ped = cache.ped
    local pos = GetEntityCoords(ped)
    local veh = CreateVehicle(model, pos.x, pos.y, pos.z + 0.5, GetEntityHeading(ped), true, false)
    SetModelAsNoLongerNeeded(model)
    if veh == 0 then return notify('Could not spawn the T20', 'error') end
    SetVehicleOnGroundProperly(veh)
    SetVehicleEngineOn(veh, true, true, false)
    TaskWarpPedIntoVehicle(ped, veh, -1)
end

-- The main page: quick switches and actions first, then Tools and the feature categories.
local QUICK = 7 -- rows before the categories: the quick ones, then Tools

openMain = function()
    local options = {
        { label = 'Clear my wanted level', icon = 'shield-halved' },
        { label = 'Show wanted stars and police blips', icon = 'star', checked = PD.debugHud.showWanted, close = false, description = 'Only for you, until you reconnect' },
        { label = 'Always show the minimap', icon = 'map', checked = PD.debugHud.showMinimap, close = false, description = 'Also on foot. Only for you, until you reconnect' },
        { label = 'Show shop floor circles', icon = 'circle-dot', checked = PD.shopCircles(), close = false, description = 'The blue circles at the clothes and gun shop counters. Only for you; remembered' },
        { label = 'Give me money and guns', icon = 'sack-dollar', description = '$100,000 cash and bank, and a pistol, SMG, carbine, shotgun, sniper rifle, knife and grenades with full ammo' },
        { label = 'Teleport to waypoint', icon = 'location-dot', description = 'The waypoint set on the map; takes your car along when you drive' },
        { label = 'Spawn a T20', icon = 'car', description = 'Where you stand, with you in the driver seat' },
        { label = 'Tools', icon = 'screwdriver-wrench', description = 'Heal, time, jail release, cooldown reset, ticks' },
    }
    for _, cat in ipairs(PD.testCategories) do
        local done, total = countTested(cat)
        options[#options + 1] = { label = ('%s  (%d/%d)'):format(cat, done, total), icon = 'folder' }
    end
    local done, total = countTested()
    lib.registerMenu({
        id = MENU_MAIN,
        title = ('Qbox test menu (%d/%d tested)'):format(done, total),
        position = 'top-left',
        options = options,
        onSelected = rememberOn('main'),
        onClose = backOnBackspace(nil),
        onCheck = function(selected, checked)
            if selected == 2 then PD.setShowWanted(checked)
            elseif selected == 3 then PD.setShowMinimap(checked)
            elseif selected == 4 then PD.setShopCircles(checked) end
        end,
    }, function(selected)
        if selected == 1 then clearWanted(); openMain()
        elseif selected == 5 then giveLoadout(); openMain()
        elseif selected == 6 then teleportToWaypoint()
        elseif selected == 7 then spawnT20()
        elseif selected == QUICK + 1 then openTools()
        else openCategory(PD.testCategories[selected - QUICK - 1]) end
    end)
    show(MENU_MAIN, 'main')
end

local function tryOpen()
    local ok, reason = lib.callback.await('pd_core:test:canUse', false)
    if not ok then return notify(reason or 'Admins only', 'error') end
    openMain()
end

RegisterCommand('testmenu', tryOpen, false)
TriggerEvent('chat:addSuggestion', '/testmenu', 'Admin: Qbox feature test menu')

lib.addKeybind({
    name = 'pd_testmenu',
    description = 'Open the Qbox test menu (admin)',
    defaultKey = 'F6',
    onPressed = function()
        if lib.getOpenMenu() then return end
        tryOpen()
    end,
})

-- Dev (devexec): which menu is open and the rows each page remembers.
exports('devTestMenu', function() return { open = lib.getOpenMenu(), remembered = remembered } end)
