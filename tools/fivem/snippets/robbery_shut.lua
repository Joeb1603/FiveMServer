-- CLIENT. pd_robbery: a store sells while its clerk is at the counter and stops when he is dead.
-- Stand in a store with a clerk (robbery_goto). Kills the clerk; reopen the post afterwards with the
-- console command `pd_robbery_reopen <post>`.
local function tryShop()
    exports.ox_inventory:openInventory('shop', { type = 'General', id = 1 })
    Wait(1200)
    local open = IsNuiFocused() == true or IsNuiFocused() == 1
    if open then
        exports.ox_inventory:closeInventory()
        Wait(600)
    end
    return open
end

local out = { before = exports.pd_robbery:devState() }
out.shopWhileServing = tryShop()

local net = GlobalState['pdRob:' .. out.before.post].net
local ped = NetworkGetEntityFromNetworkId(net)
SetEntityHealth(ped, 0)
Wait(3000)
out.after = exports.pd_robbery:devState()
out.shopWhileShut = tryShop()
return out
