local utils         = require 'server.modules.utils'
local resources     = require 'bridge.compat.resources'

-- When setJailTime is called, compat for other resources is called
function syncJailCompatibility(src, time)
    if resources.randol_medical then
        exports.randol_medical:SetJailState(src, (time > 0))
    end

    -- Add other compat here (Medical, etc)
end

-- pd_core: jail-time authorisation. Clients used to be able to set their own jail time
-- (xt-prison:server:setJailStatus and prison:server:SetJailStatus), e.g. to 0 to walk out.
-- Now the server records the time it is jailing someone for before asking their client to
-- enter jail, and the client may only confirm exactly that time.
local pdJailAuth = {}

function pdAuthorizeJail(src, time)
    pdJailAuth[tonumber(src)] = time
end

function pdConsumeJailAuth(src, time)
    src = tonumber(src)
    if pdJailAuth[src] ~= nil and pdJailAuth[src] == time then
        pdJailAuth[src] = nil
        return true
    end
    return false
end

AddEventHandler('playerDropped', function()
    pdJailAuth[source] = nil
end)

-- pd_core: server-side jail entry for other resources (pd_core test menu).
exports('PdJailPlayer', function(src, time)
    pdAuthorizeJail(src, time)
    return lib.callback.await('xt-prison:client:enterJail', src, time)
end)

-- Compat for QB/QBX Prison Original Event --
RegisterNetEvent('prison:server:SetJailStatus', function(jailTime)
    local src = source
    -- pd_core: only accept a time the server authorised (was: any client value)
    if type(jailTime) ~= 'number' or not pdConsumeJailAuth(src, jailTime) then return end
    setJailTime(src, ((jailTime < 0) and 0 or jailTime))
end)

-- Compat Event for QB Police Job --
RegisterNetEvent('police:server:JailPlayer', function(playerId, time)
    local src = source
    local dist = utils.playerDistanceCheck(src, playerId)
    if not dist then return end

    if not utils.isCop(src) then return end

    pdAuthorizeJail(playerId, time) -- pd_core: see pdJailAuth above
    local jailed = lib.callback.await('xt-prison:client:enterJail', playerId, time)
    if jailed then
        lib.notify(src, { title = ('Sent to Jail for %s Months'):format(time), type = 'success' })
    end
end)