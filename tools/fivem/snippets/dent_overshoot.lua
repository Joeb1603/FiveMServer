-- DEV: where a dent restore's overshoot comes from (ROADMAP 3, 2026-12-07). In a thread (result in
-- _G.DENT_OVERSHOOT, read it with a second call: `return _G.DENT_OVERSHOOT`):
--   A: a Sultan dented as drivein_damage_car.lua does (three force-14 hits at the front), read;
--   its recipe (pd_property's Damage.recipe, on its hidden copy);
--   B: a clean Sultan with the recipe replayed in one frame (as the garage does), read;
--   C: a clean Sultan with the recipe replayed round by round, a frame apart, read.
-- Every car local, frozen, hidden, 300 m over the player. Prefix FORCE=14.0 to change the hits.
_G.DENT_OVERSHOOT = { state = 'running' }
local FORCE = FORCE or 14.0
_G.FORCE = nil
CreateThread(function()
    local out = _G.DENT_OVERSHOOT
    local m = joaat('sultan')
    RequestModel(m) while not HasModelLoaded(m) do Wait(0) end
    local p = GetEntityCoords(PlayerPedId())
    local function make(dx)
        local v = CreateVehicle(m, p.x + dx, p.y, p.z + 300.0, 0.0, false, false)
        SetEntityVisible(v, false, false)
        SetEntityCollision(v, false, false)
        FreezeEntityPosition(v, true)
        SetVehicleAutoRepairDisabled(v, true)
        return v
    end
    local function sum(r)
        local n, s, mx = 0, 0, 0
        for _, d in ipairs(r.dents or {}) do n = n + 1 s = s + d[4] if d[4] > mx then mx = d[4] end end
        return { n = n, mm = s, max = mx }
    end
    local a = make(0.0)
    Wait(500)
    for _, x in ipairs({ -0.6, 0.0, 0.6 }) do SetVehicleDamage(a, x, 2.2, 0.2, FORCE + 0.0, 1000.0, true) end
    Wait(2500)
    local ra = exports.pd_property:devDamage('read', { ent = a })
    out.a = sum(ra)
    local recipe = exports.pd_property:devDamage('recipe', { ent = a }, ra.dents)
    out.recipe = recipe
    local b = make(6.0)
    Wait(500)
    exports.pd_property:devDamage('replay', { ent = b }, recipe)
    Wait(2500)
    local rb = exports.pd_property:devDamage('read', { ent = b })
    out.b = sum(rb)
    local c = make(12.0)
    Wait(500)
    local last = 0
    for _, h in ipairs(recipe) do
        if h[5] ~= last then Wait(250) last = h[5] end
        SetVehicleDamage(c, h[1] / 100, h[2] / 100, h[3] / 100, h[4] / 100, 1000.0, true)
    end
    Wait(2500)
    local rc = exports.pd_property:devDamage('read', { ent = c })
    out.c = sum(rc)
    -- point by point against A: B's and C's depth at each of A's points
    local function at(v, d) return math.floor(#GetVehicleDeformationAtPos(v, d[1] / 100, d[2] / 100, d[3] / 100) * 1000 + 0.5) end
    local rows = {}
    for _, d in ipairs(ra.dents or {}) do
        if d[4] >= 40 then rows[#rows + 1] = ('%d,%d,%d a%d b%d c%d'):format(d[1], d[2], d[3], d[4], at(b, d), at(c, d)) end
    end
    out.rows = rows
    for _, v in ipairs({ a, b, c }) do DeleteEntity(v) end
    out.state = 'done'
end)
return 'started'
