-- The stores' map blips, as Online's CONTROL_HOLD_UP_BLIPS (net_hold_ups.sch) makes them: at their
-- vStoreBlipLocation, RADAR_TRACE_CRIM_HOLDUPS, BLIP_SIZE_NETWORK_COORD, short range, BLIPPRIORITY_LOW,
-- named HUP_BLIP0 ("Store"). Not theirs: always shown (they hide a store's blip until its hold-up timer is done,
-- and before hold-ups are unlocked for the character).

local RADAR_TRACE_CRIM_HOLDUPS = 52
local BLIP_SIZE_NETWORK_COORD = 1.0
local BLIPPRIORITY_LOW = 3 -- BLIP_PRIORITY: LOWEST 1, LOW_LOWEST 2, LOW 3

local blips = {}

CreateThread(function()
    for id, post in pairs(Rob.posts) do
        if post.blip then
            local b = AddBlipForCoord(post.blip.x, post.blip.y, post.blip.z)
            SetBlipScale(b, BLIP_SIZE_NETWORK_COORD)
            SetBlipSprite(b, RADAR_TRACE_CRIM_HOLDUPS)
            SetBlipAsShortRange(b, true)
            SetBlipPriority(b, BLIPPRIORITY_LOW)
            BeginTextCommandSetBlipName('HUP_BLIP0')
            EndTextCommandSetBlipName(b)
            blips[id] = b
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for _, b in pairs(blips) do RemoveBlip(b) end
end)

--- Dev: the blips made, by post.
exports('devBlips', function()
    local out = {}
    for id, b in pairs(blips) do
        local c = GetBlipCoords(b)
        out[#out + 1] = { post = id, sprite = GetBlipSprite(b), x = c.x, y = c.y, shortRange = IsBlipShortRange(b) }
    end
    return out
end)
