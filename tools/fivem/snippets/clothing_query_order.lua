-- The order the game's shop query lists DLC clothes in (SETUP_SHOP_PED_APPAREL_QUERY_TU), which
-- Rockstar's shop scripts number their DLC items by (tools/clothing/equip.py). Read-only.
-- Prefix QUERY_SEX='m'|'f' and QUERY_KIND='prop'|<component number>. Returns the items' name hashes
-- in query order (unsigned), with each prop's anchor.
local sex = QUERY_SEX or 'm'
local kind = QUERY_KIND or 'prop'
local character = sex == 'm' and 3 or 4
local isProp = kind == 'prop'
local SETUP_QUERY_TU = 0x50F457823CE6EB5F
local QUERY_PROP = 0xDE44A00999B2837D
local QUERY_COMPONENT = 0x249E310B2D920699

local count = Citizen.InvokeNative(SETUP_QUERY_TU, character, QUERY_SHOP or 0, -1, isProp and 1 or 0, QUERY_A or -1, isProp and -1 or (QUERY_B or tonumber(kind)),
    Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
local hashes, anchors = {}, {}
for index = 0, count - 1 do
    local buf = string.rep('\0', 256)
    Citizen.InvokeNative(isProp and QUERY_PROP or QUERY_COMPONENT, index, buf)
    hashes[#hashes + 1] = string.unpack('<I4', buf, 9)
    anchors[#anchors + 1] = string.unpack('<i4', buf, 49)
    if index % 200 == 199 then Wait(0) end
end
return { count = count, hashes = hashes, anchors = anchors }
