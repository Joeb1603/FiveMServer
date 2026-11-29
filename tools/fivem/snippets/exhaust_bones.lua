-- For each exhaust mod of MODEL, where the car's exhaust bones are (in the car's own space), and the mod's label.
-- Prefix: MODEL = 'brigham'. A hidden local car 30 m up; deleted after.
local model = MODEL or 'brigham'
MODEL = nil
local hash = joaat(model)
RequestModel(hash)
local deadline = GetGameTimer() + 5000
while not HasModelLoaded(hash) and GetGameTimer() < deadline do Wait(0) end
local p = GetEntityCoords(PlayerPedId())
local veh = CreateVehicle(hash, p.x, p.y, p.z + 30.0, 0.0, false, false)
FreezeEntityPosition(veh, true)
SetEntityVisible(veh, false, false)
SetVehicleModKit(veh, 0)
local names = { 'exhaust' }
for i = 2, 16 do names[#names + 1] = 'exhaust_' .. i end
local function bones()
    local out = {}
    for _, n in ipairs(names) do
        local b = GetEntityBoneIndexByName(veh, n)
        if b ~= -1 then
            local w = GetWorldPositionOfEntityBone(veh, b)
            local o = GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
            out[#out + 1] = string.format('%s %.2f,%.2f,%.2f', n, o.x, o.y, o.z)
        end
    end
    return table.concat(out, ' | ')
end
local res = {}
for i = -1, GetNumVehicleMods(veh, 4) - 1 do
    if i < 0 then RemoveVehicleMod(veh, 4) else
        PreloadVehicleMod(veh, 4, i)
        local d = GetGameTimer() + 3000
        while not HasPreloadModsFinished(veh) and GetGameTimer() < d do Wait(0) end
        SetVehicleMod(veh, 4, i, false)
    end
    Wait(200)
    res[#res + 1] = string.format('%d %s: %s', i, i >= 0 and GetLabelText(GetModTextLabel(veh, 4, i)) or 'stock', bones())
end
DeleteEntity(veh)
SetModelAsNoLongerNeeded(hash)
return res
