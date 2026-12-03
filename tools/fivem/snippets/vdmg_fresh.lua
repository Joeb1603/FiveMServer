-- Vehicle damage probe: a car the server just made (net id FRESH): from the moment this game has it, a small
-- SetVehicleDamage every 100 ms and the reading after each, for 6 s. HIDE=true hides it first.
local t0 = GetGameTimer()
while not NetworkDoesEntityExistWithNetworkId(FRESH) and GetGameTimer() - t0 < 5000 do Wait(0) end
local v = NetToVeh(FRESH)
local seen = GetGameTimer() - t0
while not NetworkHasControlOfEntity(v) and GetGameTimer() - t0 < 5000 do NetworkRequestControlOfEntity(v) Wait(0) end
local ctl = GetGameTimer() - t0
if HIDE then SetEntityVisible(v, false, false) end
if FROZEN then FreezeEntityPosition(v, true) end
if MODS then
    SetVehicleModKit(v, 0)
    for _, m in ipairs({ 0, 1, 2, 3, 4, 6, 7, 10 }) do
        if GetNumVehicleMods(v, m) > 0 then SetVehicleMod(v, m, 0, false) end
    end
end
if FIXED then SetVehicleDeformationFixed(v) end
local out = {}
for _ = 1, 60 do
    SetVehicleDamage(v, -0.92, -1.27, 0.11, 2.0, 1000.0, true)
    Wait(100)
    out[#out + 1] = math.floor(#GetVehicleDeformationAtPos(v, -0.92, -1.27, 0.11) * 1000)
end
SetEntityVisible(v, true, false)
return { seen = seen, control = ctl, reads = table.concat(out, ' ') }
