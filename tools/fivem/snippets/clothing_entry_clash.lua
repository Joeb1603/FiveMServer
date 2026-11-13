-- DEV: entering a clothes shop takes off accessories that clash with the top already worn. Dresses the
-- player as ENTRY_LOOK ('clash' = parka + chain + watch + bracelet, 'ok' = V-neck + chain + watch),
-- enters Binco (shop 4) through the dev hook, and reports what's left and any shop notification.
-- The caller saves and restores the player's real look (see CLAUDE.md > pd_clothing).
local ped = PlayerPedId()
local looks = {
    clash = { top = { 188, 0 }, arms = 6 },
    ok = { top = { 1, 0 }, arms = 0 },
}
local look = looks[ENTRY_LOOK]
SetPedComponentVariation(ped, 11, look.top[1], look.top[2], 0)
SetPedComponentVariation(ped, 3, look.arms, 0, 0)
SetPedComponentVariation(ped, 8, 15, 0, 0)
SetPedComponentVariation(ped, 7, 87, 0, 0)      -- Gold Pretzel Chain
SetPedPropIndex(ped, 6, 42, 0, true)             -- Gold Ursine Bracelet (watch slot)
if ENTRY_LOOK == 'clash' then SetPedPropIndex(ped, 7, 14, 0, true) else ClearPedProp(ped, 7) end

ENTRY_NOTICE = nil
if not ENTRY_HANDLER then
    ENTRY_HANDLER = AddEventHandler('pd_clothing:lua:notify', function(text) ENTRY_NOTICE = text end)
end
local shop = exports.pd_clothing:devShop(4)
SetEntityCoords(ped, shop.circle.x, shop.circle.y, shop.circle.z - 0.9, false, false, false, false)
Wait(2500)
TriggerEvent('pd_clothing:client:devEnter', 4)
Wait(4500)
ped = PlayerPedId()
return {
    open = exports.pd_clothing:csState():sub(1, 9),
    neck = GetPedDrawableVariation(ped, 7),
    watch = GetPedPropIndex(ped, 6),
    bracelet = GetPedPropIndex(ped, 7),
    notice = ENTRY_NOTICE or '(none)',
}
