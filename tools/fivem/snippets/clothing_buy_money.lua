-- DEV: money edge cases for pd_clothing purchases. Run in a cheap (tier 0) shop session as the male
-- character. CASE = 'broke' (the server sets cash 5 / bank 0 first, see clothing_edge notes) or
-- 'double' (two purchases of the same item fired in the same frame: one may succeed, never both).
local version = exports.pd_clothing:devState().data.version
if CASE == 'double' then
    local results = {}
    for i = 1, 2 do
        CreateThread(function() results[i] = exports.pd_clothing:devBuy(KEY, PRICE, version) end)
    end
    local deadline = GetGameTimer() + 5000
    while (not results[1] or not results[2]) and GetGameTimer() < deadline do Wait(0) end
    return { json.encode(results[1]), json.encode(results[2]) }
end
return json.encode(exports.pd_clothing:devBuy(KEY, PRICE, version))
