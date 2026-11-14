-- CLIENT. pd_robbery: asks the server to open the store's ox_inventory shop the way the inventory itself
-- does, and reports whether the server allowed it (the shut-store hook refuses while nobody is serving).
-- Prefix `SHOP = { type = 'General', id = 1 }` for another shop. Stand within 10 m of it.
if not lib then
    local chunk = LoadResourceFile('ox_lib', 'init.lua')
    load(chunk, '@@ox_lib/init.lua')()
end
local left = lib.callback.await('ox_inventory:openShop', false, SHOP or { type = 'General', id = 1 })
TriggerServerEvent('ox_inventory:closeInventory')
return { allowed = left ~= nil and left ~= false, state = exports.pd_robbery:devState().state }
