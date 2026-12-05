-- Dev: replay a garage car's saved recipe now (prefix ID=36) and read its dents' summed depth (mm) every 250 ms for
-- 3 s, with whether it is frozen, visible, owned, and its body health. Was a lost replay the car's state?
local V
for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == ID then V = v end end
if not V then return 'none' end
local s = Entity(V).state.pdGarageCar.props.pdDamage
local function depth()
    local sum = 0
    for _, d in ipairs(s.dents) do sum = sum + #GetVehicleDeformationAtPos(V, d[1] / 100, d[2] / 100, d[3] / 100) end
    return math.floor(sum * 1000)
end
local out = { ('frozen %s visible %s control %s body %.0f collision %s'):format(tostring(IsEntityPositionFrozen(V)),
    tostring(IsEntityVisible(V)), tostring(NetworkHasControlOfEntity(V)), GetVehicleBodyHealth(V),
    tostring(not GetEntityCollisionDisabled(V))), 'before ' .. depth() }
for _, h in ipairs(s.recipe) do SetVehicleDamage(V, h[1] / 100, h[2] / 100, h[3] / 100, h[4] / 100, 1000.0, true) end
for i = 1, 12 do Wait(250) out[#out + 1] = (i * 250) .. ' ' .. depth() end
return out
