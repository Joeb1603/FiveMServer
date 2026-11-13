-- Counts frames (of 60) where each weapon-select control is disabled.
-- Only sees disables from resources that tick before pd_devbridge in the frame.
local counts = {}
local watch = { 16, 17, 24, 32, 37, 157, 159, 161, 163, 244 }
for _ = 1, 60 do
    Wait(0)
    for _, c in ipairs(watch) do
        if not IsControlEnabled(0, c) then counts['c' .. c] = (counts['c' .. c] or 0) + 1 end
    end
end
return counts
