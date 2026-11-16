-- Test menu server side. Admin only (the 'admin' ace + Qbox /optin, same gate as qbx_adminmenu).
-- Clients send a feature id (or a tool name); everything granted comes from shared/testfeatures.lua.
-- All state is per source.

local DEALER_NAME = 'PDTest'

local function isAdmin(src)
    return IsPlayerAceAllowed(src, 'admin') and exports.qbx_core:IsOptin(src)
end

local function getPlayer(src)
    return exports.qbx_core:GetPlayer(src)
end

lib.callback.register('pd_core:test:canUse', function(src)
    if not IsPlayerAceAllowed(src, 'admin') then return false, 'Admins only' end
    if not exports.qbx_core:IsOptin(src) then return false, 'Type /optin first (admin opt-in)' end
    return true
end)

---------------------------------------------------------------- setup helpers

local function topUpItems(src, items)
    for name, count in pairs(items) do
        local have = exports.ox_inventory:GetItemCount(src, name) or 0
        if have < count then
            local ok, err = exports.ox_inventory:AddItem(src, name, count - have)
            if not ok then
                exports.qbx_core:Notify(src, ('Could not give %s (%s)'):format(name, tostring(err)), 'error')
            end
        end
    end
end

local function topUpMoney(src, money)
    for account, amount in pairs(money) do
        local have = exports.qbx_core:GetMoney(src, account) or 0
        if have < amount then
            exports.qbx_core:AddMoney(src, account, amount - have, 'pd_core test menu')
        end
    end
end

local function grantLicences(src, licences)
    local player = getPlayer(src)
    local current = player.PlayerData.metadata.licences or {}
    for k, v in pairs(licences) do current[k] = v end
    exports.qbx_core:SetMetadata(src, 'licences', current)
end

local function setTime(hour)
    exports['qb-weathersync']:setTime(hour, 0)
end

local specials = {}

specials.jail = function(src)
    if GetResourceState('xt-prison') ~= 'started' then return false, 'xt-prison is not running' end
    local jailed = exports['xt-prison']:PdJailPlayer(src, 5)
    if not jailed then return false, 'Jailing failed' end
    Wait(1000)
    topUpItems(src, { trojan_usb = 2 })
    return true
end

-- Any of Dynasty 8's apartments and garages (pd_property, GTA Online's), given free in the next empty
-- slot; you are then put at its building's front door.
specials.apartment = function(src, opt)
    if type(opt) ~= 'number' or opt % 1 ~= 0 or opt < 1 or opt > 85 then return false, 'Pick a property' end
    if GetResourceState('pd_property') ~= 'started' then return false, 'pd_property is not running' end
    local ok = exports.pd_property:devGrant(src, opt)
    if not ok then return false, 'Refused: every property slot is full (trade one in on Dynasty 8 or at a sign)' end
    local at = exports.pd_property:devDoor(opt)
    return true, nil, at and { teleport = at } or nil
end

specials.dealer = function(src)
    local player = getPlayer(src)
    local coords = GetEntityCoords(GetPlayerPed(src))
    local dealerCoords = exports.qbx_drugs:PdEnsureDealer(DEALER_NAME, coords, 0, 23, player.PlayerData.citizenid)
    return true, nil, { teleport = dealerCoords }
end

specials.bossmenu = function() return true, nil, { bossmenu = true } end
specials.scrapcar = function() return true, nil, { scrapcar = true } end

---------------------------------------------------------------- setup

lib.callback.register('pd_core:test:setup', function(src, id, opt)
    if not isAdmin(src) then return false, 'Admins only (and /optin)' end
    local feature = type(id) == 'string' and PD.testFeatureById[id]
    if not feature then return false, 'Unknown feature' end
    local setup = feature.setup or {}
    local extra = {}

    if setup.job then
        local name, grade, duty = setup.job[1], setup.job[2] or 0, setup.job[3]
        local ok, err = exports.qbx_core:SetJob(src, name, grade)
        if ok == false then return false, ('SetJob failed: %s'):format(err and (err.message or err.code) or '?') end
        if duty ~= nil then exports.qbx_core:SetJobDuty(src, duty) end
    end
    if setup.items then topUpItems(src, setup.items) end
    if setup.money then topUpMoney(src, setup.money) end
    if setup.licences then grantLicences(src, setup.licences) end
    if setup.time then setTime(setup.time) end

    if setup.special then
        local ok, msg, data = specials[setup.special](src, opt)
        if not ok then return false, msg end
        if data then for k, v in pairs(data) do extra[k] = v end end
    end

    return true, nil, extra
end)

---------------------------------------------------------------- tools

local function fastGrow(src)
    local okLoad, weedShared = pcall(require, '@qbx_weed.config.shared')
    if not okLoad or not weedShared then return false, 'Could not read qbx_weed config' end
    local pos = GetEntityCoords(GetPlayerPed(src))
    local plants = MySQL.query.await('SELECT id, sort, coords FROM weed_plants') or {}
    local grown = 0
    for i = 1, #plants do
        local c = json.decode(plants[i].coords)
        local plantConfig = weedShared.plants[plants[i].sort]
        if c and plantConfig and #(pos - vec3(c.x, c.y, c.z)) <= 15.0 then
            MySQL.update.await('UPDATE weed_plants SET stage = ?, stageProgress = 0, health = 100, food = 100 WHERE id = ?', { #plantConfig.stages, plants[i].id })
            grown += 1
        end
    end
    TriggerClientEvent('qbx_weed:client:refreshPlantStats', -1)
    if grown == 0 then return false, 'No plants within 15m' end
    return true, ('%d plant(s) fully grown'):format(grown)
end

local tools = {}

tools.heal = function(src)
    exports.qbx_medical:Revive(src)
    return true, 'Healed'
end

tools.time = function(_, hour)
    if type(hour) ~= 'number' or hour < 0 or hour > 23 then return false, 'Bad hour' end
    setTime(math.floor(hour))
    return true, ('Time set to %02d:00'):format(math.floor(hour))
end

tools.unemployed = function(src)
    exports.qbx_core:SetJob(src, 'unemployed', 0)
    return true, 'You are unemployed'
end

tools.release = function(src)
    local state = Player(src).state
    if not state.jailTime or state.jailTime <= 0 then return false, 'You are not in jail' end
    local released = lib.callback.await('xt-prison:client:exitJail', src, true)
    return released and true or false, released and 'Released' or 'Release failed'
end

tools.restart = function()
    for i = 1, #PD.testRestartable do
        local res = PD.testRestartable[i]
        if GetResourceState(res) == 'started' then
            ExecuteCommand(('restart %s'):format(res))
        end
    end
    return true, 'Robbery resources restarted (cooldowns reset)'
end

tools.fastgrow = fastGrow
-- Money for testing the shops: cash and bank topped up to $100,000 each (the guns are given client-side).
tools.loadout = function(src)
    topUpMoney(src, { cash = 100000, bank = 100000 })
    return true, 'Cash and bank topped up to $100,000, and a set of guns'
end

lib.callback.register('pd_core:test:tool', function(src, name, arg)
    if not isAdmin(src) then return false, 'Admins only (and /optin)' end
    local tool = type(name) == 'string' and tools[name]
    if not tool then return false, 'Unknown tool' end
    return tool(src, arg)
end)
