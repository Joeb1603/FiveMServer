-- Owned-property blips (safehouse 40, garage 357): distance, display, short range, on the minimap now.
local out = {}
local me = GetEntityCoords(PlayerPedId())
for _, sp in ipairs({ 40, 357 }) do
    local b = GetFirstBlipInfoId(sp)
    while DoesBlipExist(b) do
        local c = GetBlipInfoIdCoord(b)
        out[#out + 1] = ('%d %dm display=%d short=%s onMinimap=%s'):format(sp, math.floor(#(c - me)),
            GetBlipInfoIdDisplay(b), tostring(IsBlipShortRange(b)), tostring(IsBlipOnMinimap(b)))
        b = GetNextBlipInfoId(sp)
    end
end
return out
