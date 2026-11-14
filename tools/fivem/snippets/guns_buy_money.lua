-- DEV: money edge cases for pd_guns purchases. Run while browsing shop 1's gun wall (tools/guns/menu.py
-- enter 1). Prefix with CASE='broke' (set cash and bank to 0 first: `menu.py money 0`, bank on the
-- server) or CASE='double' (the same gun bought twice in the same frame: one may go through, never
-- both), and KEY='WEAPON_...' for a gun the character doesn't own.
local weapon = exports.pd_guns:devWeapon(KEY)
if CASE == 'double' then
    local results = {}
    for i = 1, 2 do
        CreateThread(function() results[i] = exports.pd_guns:devBuy('weapon', KEY, '', weapon.price, nil, 0) end)
    end
    local deadline = GetGameTimer() + 5000
    while (not results[1] or not results[2]) and GetGameTimer() < deadline do Wait(0) end
    return { json.encode({ ok = results[1].ok, why = type(results[1].result) == 'string' and results[1].result or nil }),
        json.encode({ ok = results[2].ok, why = type(results[2].result) == 'string' and results[2].result or nil }) }
end
local r = exports.pd_guns:devBuy('weapon', KEY, '', weapon.price, nil, 0)
return json.encode({ ok = r.ok, why = type(r.result) == 'string' and r.result or nil })
