-- Client: the bone positions of GLASS_TEST (from glass_test.lua) relative to the object, at phases of ANIM.
-- Prefix: ANIM='enter_glass' DICT='mp_safehousewhiskey@'
local o = GLASS_TEST
local dict, anim = DICT or 'mp_safehousewhiskey@', ANIM or 'enter_glass'
DICT, ANIM = nil, nil
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
PlayEntityAnim(o, anim, dict, 1000.0, true, true, false, 0.0, 0)
Wait(50)
local out = {}
for _, ph in ipairs({ 0.0, 0.2, 0.4, 0.5, 0.6, 0.8, 0.99 }) do
    SetEntityAnimCurrentTime(o, dict, anim, ph)
    SetEntityAnimSpeed(o, dict, anim, 0.0)
    Wait(100)
    local row = {}
    for i = 0, GetEntityBoneCount(o) - 1 do
        local w = GetWorldPositionOfEntityBone(o, i)
        local l = GetOffsetFromEntityGivenWorldCoords(o, w.x, w.y, w.z)
        row[#row + 1] = ('%.3f,%.3f,%.3f'):format(l.x, l.y, l.z)
    end
    out[#out + 1] = ph .. ': ' .. table.concat(row, ' | ')
end
return out
