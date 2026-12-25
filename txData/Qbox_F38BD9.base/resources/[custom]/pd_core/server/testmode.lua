-- Test menu server side. Admin only (the 'admin' ace + Qbox /optin).
-- Clients send a feature id (or a tool name); everything granted comes from shared/testfeatures.lua.
-- All state is per source.


local function isAdmin(src)
    return IsPlayerAceAllowed(src, 'admin') and exports.qbx_core:IsOptin(src)
end

lib.callback.register('pd_core:test:canUse', function(src)
    if not IsPlayerAceAllowed(src, 'admin') then return false, 'Admins only' end
    if not exports.qbx_core:IsOptin(src) then return false, 'Type /optin first (admin opt-in)' end
    return true
end)

---------------------------------------------------------------- setup helpers

local function topUpMoney(src, money)
    for account, amount in pairs(money) do
        local have = exports.qbx_core:GetMoney(src, account) or 0
        if have < amount then
            exports.qbx_core:AddMoney(src, account, amount - have, 'pd_core test menu')
        end
    end
end

local function setTime(hour)
    exports['qb-weathersync']:setTime(hour, 0)
end

local specials = {}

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

-- A heist mission (pd_mission), started for this player alone; only the missions the feature lists.
specials.mission = function(src, opt, feature)
    local allowed = false
    for _, o in ipairs(feature.setup.choose and feature.setup.choose.options or {}) do
        if o.value == opt then allowed = true end
    end
    if not allowed then return false, 'Pick a mission' end
    if GetResourceState('pd_mission') ~= 'started' then return false, 'pd_mission is not running' end
    local id, why = exports.pd_mission:start(opt, { src }, { bots = feature.setup.bots, watch = feature.setup.watch })
    if not id then return false, 'Refused: ' .. tostring(why) end
    return true
end

-- A heist from the games console (pd_heist): an apartment if you have none (property 1, Eclipse Towers), the
-- chosen heist with its fee paid and its setups done or not, $100,000 of heist money, and you at the front door.
specials.heist = function(src, opt, feature)
    local allowed = false
    for _, o in ipairs(feature.setup.choose and feature.setup.choose.options or {}) do
        if o.value == opt then allowed = true end
    end
    if not allowed then return false, 'Pick a heist' end
    if GetResourceState('pd_heist') ~= 'started' then return false, 'pd_heist is not running' end
    local n, finale = opt:match('^(%d):(%a+)$')
    exports.pd_property:devGrant(src, 1)                -- refused when already owned or every slot is full: fine
    if not exports.pd_heist:devSet(src, tonumber(n), finale == 'finale' and 'all' or nil) then return false, 'No such heist' end
    exports.pd_heist:devCash(src, 100000)
    local at = exports.pd_property:devDoor(1)
    return true, nil, at and { teleport = at } or nil
end

---------------------------------------------------------------- setup

lib.callback.register('pd_core:test:setup', function(src, id, opt)
    if not isAdmin(src) then return false, 'Admins only (and /optin)' end
    local feature = type(id) == 'string' and PD.testFeatureById[id]
    if not feature then return false, 'Unknown feature' end
    local setup = feature.setup or {}
    local extra = {}

    if setup.money then topUpMoney(src, setup.money) end
    if setup.time then setTime(setup.time) end

    if setup.special then
        local ok, msg, data = specials[setup.special](src, opt, feature)
        if not ok then return false, msg end
        if data then for k, v in pairs(data) do extra[k] = v end end
    end

    return true, nil, extra
end)

---------------------------------------------------------------- tools

local tools = {}

tools.time = function(_, hour)
    if type(hour) ~= 'number' or hour < 0 or hour > 23 then return false, 'Bad hour' end
    setTime(math.floor(hour))
    return true, ('Time set to %02d:00'):format(math.floor(hour))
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

-- What the shops remember of robberies (pd_robbery/server/memory.lua): the level of the one you are at, and time.
tools.shopLevel = function(src, level)
    if type(level) ~= 'number' or level % 1 ~= 0 or level < 0 or level > 3 then return false, 'Bad level' end
    if GetResourceState('pd_robbery') ~= 'started' then return false, 'pd_robbery is not running' end
    local id = exports.pd_robbery:postNear(GetEntityCoords(GetPlayerPed(src)), 30.0)
    if not id then return false, 'Stand in a shop first' end
    exports.pd_robbery:setShopLevel(id, level)
    return true, ('This shop is now on level %d%s'):format(level, level == 0 and ', and knows no faces' or '')
end

tools.shopTime = function()
    if GetResourceState('pd_robbery') ~= 'started' then return false, 'pd_robbery is not running' end
    exports.pd_robbery:passShopTime(48)
    return true, 'For every shop, 48 minutes have passed'
end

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
