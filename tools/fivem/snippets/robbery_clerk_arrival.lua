-- DEV: what happens to a post's clerk while a player arrives by a sudden teleport from far away (the Ponsonbys
-- assistant, post 32, was found dead after `tools/clothing/menu.py enter 2` from the PD).
-- Globals, set by a devexec call before this one: POST=32 (the post), TO=vec3(...) (where to put the player), else
-- SHOP=2 (that clothes shop's till circle, as menu.py enter). Read the log afterwards with `return CLERK_ARRIVAL`.
-- Starts a thread that teleports (the way menu.py does: SetEntityCoords, no collision wait) and logs every 100 ms
-- for 20 s: the clerk's position, health, who simulates him, frozen, collision loaded around him, his interior.
local postId = POST or 32
local to, shop = TO, SHOP or 2
POST, TO, SHOP = nil, nil, nil
CLERK_ARRIVAL = { post = postId, rows = {} }
local log = CLERK_ARRIVAL
CreateThread(function()
    local state
    local spot = to or exports.pd_clothing:devShop(shop).circle
    local p = PlayerPedId()
    log.from = GetEntityCoords(p)
    SetEntityCoords(p, spot.x, spot.y, spot.z - 0.9)
    local t0 = GetGameTimer()
    local lastNet
    while GetGameTimer() - t0 < 20000 do
        state = GlobalState['pdRob:' .. postId] or {}
        local row = { t = GetGameTimer() - t0, state = state.state, net = state.net }
        if state.net and NetworkDoesEntityExistWithNetworkId(state.net) then
            local ped = NetworkGetEntityFromNetworkId(state.net)
            local c = GetEntityCoords(ped)
            row.z = math.floor(c.z * 100) / 100
            row.xy = math.floor(#(vec2(c.x, c.y) - vec2(spot.x, spot.y)) * 100) / 100
            row.hp = GetEntityHealth(ped)
            row.mine = NetworkHasControlOfEntity(ped) and 1 or 0
            row.col = HasCollisionLoadedAroundEntity(ped) and 1 or 0
            row.int = GetInteriorFromEntity(ped)
            row.vz = math.floor(GetEntityVelocity(ped).z * 100) / 100
        end
        row.playerCol = HasCollisionLoadedAroundEntity(p) and 1 or 0
        row.playerZ = math.floor(GetEntityCoords(p).z * 100) / 100
        if row.net ~= lastNet or #log.rows < 400 then log.rows[#log.rows + 1] = row end
        lastNet = row.net
        Wait(100)
    end
    log.done = true
end)
return 'started'
