-- Client: for the old whiskey's glass (GLASS_TEST from glass_test.lua, P_TUMBLER_CS2_S), each glass clip of
-- mp_safehousewhiskey@ stepped through in 0.05 phases: the liquid bones' (2-12) mean local z and their spread (the
-- largest distance from bone 2; 0 = collapsed, i.e. no liquid drawn). Returns one line per clip.
local o = GLASS_TEST
local dict = 'mp_safehousewhiskey@'
local clips = CLIPS or { 'enter_glass', 'first_shot_base_glass', 'second_shot_glass', 'second_shot_base_glass',
    'third_shot_glass', 'fourth_shot_glass', 'exit_sober_glass', 'exit_drunk_glass' }
CLIPS = nil
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
local out = {}
for _, anim in ipairs(clips) do
    PlayEntityAnim(o, anim, dict, 1000.0, true, true, false, 0.0, 0)
    Wait(60)
    if not IsEntityPlayingAnim(o, dict, anim, 3) then
        out[#out + 1] = anim .. ': none'
    else
        local row = {}
        for ph = 0.0, 1.0001, 0.05 do
            SetEntityAnimCurrentTime(o, dict, anim, math.min(ph, 0.999))
            SetEntityAnimSpeed(o, dict, anim, 0.0)
            Wait(40)
            local base = GetWorldPositionOfEntityBone(o, 2)
            local sum, spread = 0.0, 0.0
            for b = 2, 12 do
                local w = GetWorldPositionOfEntityBone(o, b)
                sum = sum + GetOffsetFromEntityGivenWorldCoords(o, w.x, w.y, w.z).z
                spread = math.max(spread, #(w - base))
            end
            row[#row + 1] = ('%.2f=%.3f/%.3f'):format(ph, sum / 11, spread)
        end
        out[#out + 1] = anim .. ': ' .. table.concat(row, ' ')
    end
end
return out
