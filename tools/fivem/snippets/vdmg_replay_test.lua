-- Vehicle damage probe: does a recipe replayed on a clean car match what working it out did? DENTS (default
-- DRYSNAP.dents), on clean local copies of the player's (last) car: A = worked out (steered by the reading),
-- B = the recipe replayed (no reading), C = replayed all in one frame. Mean / worst mm off the dents.
local src = GetVehiclePedIsIn(PlayerPedId(), true)
local dents = DENTS or DRYSNAP.dents
local recipe = exports.pd_property:devDamage('recipe', VehToNet(src), dents)
local function copy(dx)
    local p = GetOffsetFromEntityInWorldCoords(PlayerPedId(), dx, 8.0, 0.5)
    local v = CreateVehicle(GetEntityModel(src), p.x, p.y, p.z, 0.0, false, false)
    SetVehicleOnGroundProperly(v)
    Wait(300)
    return v
end
local function err(v)
    local e, w = 0, 0
    for _, x in ipairs(dents) do
        local g = #GetVehicleDeformationAtPos(v, x[1] / 100, x[2] / 100, x[3] / 100) * 1000
        e = e + math.abs(g - x[4]) w = math.max(w, math.abs(g - x[4]))
    end
    return ('mean %.0f worst %.0f'):format(e / #dents, w)
end
local b = copy(-3.0)
exports.pd_property:devDamage('replay', { ent = b }, recipe)
local c = copy(3.0)
for _, h in ipairs(recipe) do SetVehicleDamage(c, h[1] / 100, h[2] / 100, h[3] / 100, h[4] / 100, 1000.0, true) end
Wait(500)
local out = { hits = #recipe, B = err(b), C = err(c) }
DeleteEntity(b) DeleteEntity(c)
return out
