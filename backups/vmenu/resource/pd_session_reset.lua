-- pd_core: reset vMenu's personal settings at the start of every session.
-- vMenu stores toggles (god mode, police ignore you, unlimited ammo, equip loadout
-- on respawn, notifications, keybinds...) in client KVP as "settings_*" when you
-- press Misc -> Save Personal Settings. Deleting them here means every session
-- starts on vMenu's defaults.
--
-- This file must live inside the vMenu resource: resource KVP is scoped per
-- resource, so pd_core can't delete vMenu's keys.
--
-- Kept on purpose (different prefixes): saved peds/MP characters (ped_, mp_ped_),
-- saved vehicles (veh_), weapon loadouts (vmenu_string_*), the default character
-- (vmenu_default_character).

local keys = {}
local handle = StartFindKvp('settings_')
if handle ~= -1 then
    local key
    repeat
        key = FindKvp(handle)
        if key then keys[#keys + 1] = key end
    until not key
    EndFindKvp(handle)
end

for _, key in ipairs(keys) do
    DeleteResourceKvp(key)
end

-- vMenu's own default for "Never Wanted" is ON: with the key gone it clears the wanted level every frame
-- and drops the wanted cap to 0, so nobody could ever get one. The gamemode wants normal GTA police, so
-- the default is written here as off (vMenu keeps its settings as the text "True" / "False").
SetResourceKvp('settings_neverWanted', 'False')

if #keys > 0 then
    print(('[pd_core] vMenu: reset %d saved setting(s) to defaults'):format(#keys))
end
