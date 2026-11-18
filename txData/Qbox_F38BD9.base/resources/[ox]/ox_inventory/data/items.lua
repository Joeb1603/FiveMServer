-- pd_core: only `money` (cash; qbx_core keeps it as this item, ox.cfg's inventory:accounts). Every other
-- item went on 2026-11-18 with the resources that used them; the full list as it was is in
-- deprecated/resources/[ox]/ox_inventory/data/items.lua, the original in backups/pre-pd-changes/.
return {
    ['money'] = {
        label = 'Money',
    },
}
