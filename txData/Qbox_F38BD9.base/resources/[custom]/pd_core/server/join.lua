-- The server's part of joining (client/join.lua, client/creator_bridge.lua).

--- Has this character a saved look (illenium-appearance's active skin)? false: they get the creator for it. An error
--- raises, so the client can tell it from a no.
lib.callback.register('pd_core:hasLook', function(src, citizenid)
    if citizenid == nil then
        local player = exports.qbx_core:GetPlayer(src)
        citizenid = player and player.PlayerData.citizenid
    end
    if type(citizenid) ~= 'string' then return nil end
    if MySQL.scalar.await('SELECT 1 FROM playerskins WHERE citizenid = ? AND active = 1 LIMIT 1', { citizenid }) then return true end
    -- illenium marks every look inactive before it writes a new one: a save the server stopped in the middle of
    -- leaves the old look there, inactive. It is theirs again.
    local id = MySQL.scalar.await('SELECT id FROM playerskins WHERE citizenid = ? ORDER BY id DESC LIMIT 1', { citizenid })
    if not id then return false end
    MySQL.update.await('UPDATE playerskins SET active = 1 WHERE id = ?', { id })
    return true
end)

--- The citizenid of the character this player is logged in as, or false.
lib.callback.register('pd_core:loaded', function(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData.citizenid or false
end)

-- Everybody in the creator stands on the same spot of the same mugshot room: each in a world of their own until they
-- are done (client/join.lua, client/creator_bridge.lua).
local CREATOR_BUCKET = 30000
RegisterNetEvent('pd_core:server:creator', function(on)
    local src = source
    local bucket = CREATOR_BUCKET + src
    if on == true then
        if Player(src).state.isLoggedIn then return end
        SetRoutingBucketPopulationEnabled(bucket, false)
        exports.qbx_core:SetPlayerBucket(src, bucket)
    elseif GetPlayerRoutingBucket(src) == bucket then
        exports.qbx_core:SetPlayerBucket(src, 0)
    end
end)

--- Their character couldn't be read or loaded: out with a message, to try again.
RegisterNetEvent('pd_core:server:joinFailed', function()
    local src = source
    if exports.qbx_core:GetPlayer(src) and Player(src).state.isLoggedIn then return end
    DropPlayer(src, 'Your character could not be loaded. Please try joining again in a minute.')
end)
