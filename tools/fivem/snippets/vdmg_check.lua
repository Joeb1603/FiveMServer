-- Vehicle damage check: the car with vehicleid VID against a snapshot SNAP (default DRYSNAP): how far each saved
-- dent is off now (mm), its last restore's trace, its state bag and parts. RESET=true first repairs its dents and
-- puts SNAP back (devDamage 'apply') and reports it.
local veh
for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == VID then veh = v end end
if not veh then return 'no car ' .. tostring(VID) end
local snap = SNAP or DRYSNAP
local net = VehToNet(veh)
local applied
if RESET then
    SetVehicleDeformationFixed(veh)
    Wait(300)
    applied = exports.pd_property:devDamage('apply', net, snap)
    Wait(300)
    exports.pd_property:devDamage('report', net)
end
local err, worst, over = 0, 0, 0
for _, x in ipairs(snap.dents) do
    local g = #GetVehicleDeformationAtPos(veh, x[1] / 100, x[2] / 100, x[3] / 100) * 1000
    err = err + math.abs(g - x[4])
    worst = math.max(worst, math.abs(g - x[4]))
    if g - x[4] > 10 then over = over + 1 end
end
local d = exports.pd_property:devDamage('read', net)
local tr = exports.pd_property:devDamage('trace', net)
return { meanMm = math.floor(err / math.max(1, #snap.dents)), worstMm = math.floor(worst), overPts = over,
    restoreMs = applied and applied.ms, trace = tr and table.concat(tr.rounds, ' | '), by = Entity(veh).state.pdDmgBy,
    visible = IsEntityVisible(veh), lights = d.lights, windows = d.windows, holes = #d.holes,
    body = math.floor(GetVehicleBodyHealth(veh)), engine = math.floor(GetVehicleEngineHealth(veh)) }
