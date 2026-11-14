-- What other resources ask: is anybody serving at this counter? A store whose clerk is dead, has run off
-- or is being held up sells nothing until a new clerk turns up.

local SHOP_RANGE = 8.0   -- an ox_inventory shop location belongs to the post this near its clerk

local function serving(post)
    return post.state == 'idle'
end

--- The post nearest a point, within `range`.
function Clerks.postAt(coords, range)
    local best, bestDist
    for _, post in pairs(Clerks.posts) do
        local d = #(coords - post.def.clerk.xyz)
        if d <= range and (not bestDist or d < bestDist) then best, bestDist = post, d end
    end
    return best
end

--- Is the post with this id serving? Unknown ids count as serving (nothing of ours to say otherwise).
exports('canServe', function(id)
    local post = Clerks.posts[id]
    return not post or serving(post)
end)

--- Is the counter nearest this point serving?
exports('canServeAt', function(coords, range)
    local post = Clerks.postAt(coords, range or SHOP_RANGE)
    return not post or serving(post)
end)

-- The stores' own shops (ox_inventory): no buying while nobody is serving.
CreateThread(function()
    while GetResourceState('ox_inventory') ~= 'started' do Wait(500) end
    exports.ox_inventory:registerHook('openShop', function(payload)
        if type(payload.coords) ~= 'vector3' then return end
        local post = Clerks.postAt(payload.coords, SHOP_RANGE)
        if post and not serving(post) then
            exports.qbx_core:Notify(payload.source, 'There is nobody to serve you.', 'error')
            return false
        end
    end, {})
end)

-- Console, dev only (inert unless the dev bridge is on): reopen a post at once, as if its cooldown was over.
RegisterCommand('pd_robbery_reopen', function(source, args)
    if source ~= 0 or GetConvar('pd_devbridge', 'false') ~= 'true' then return end
    local post = Clerks.posts[tonumber(args[1] or '')]
    if not post then return print('pd_robbery_reopen <post id>') end
    Clerks.reopen(post)
    print(('[pd_robbery dev] post %d reopened'):format(post.id))
end, true)
