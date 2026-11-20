-- Client: for MS (8000) milliseconds, the largest value seen on a few analogue controls (disabled read, group 2 and 0).
-- Result in AXISLOG, read by a second call: return AXISLOG.
AXISLOG = nil
CreateThread(function()
    local ids = { 218, 219, 220, 221, 229, 195, 196, 1, 2, 239, 240, 30, 31 }
    local best = {}
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (MS or 8000) do
        for _, id in ipairs(ids) do
            for _, group in ipairs({ 0, 2 }) do
                local v = GetDisabledControlNormal(group, id)
                local key = group .. ':' .. id
                if math.abs(v) > math.abs(best[key] or 0.0) then best[key] = v end
            end
        end
        Wait(0)
    end
    AXISLOG = { best = best, keyboard = IsUsingKeyboard(2) }
end)
return true
