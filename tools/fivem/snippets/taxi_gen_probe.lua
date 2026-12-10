-- Calls GENERATE_VEHICLE_CREATION_POS_FROM_PATHS by hash (the search point in a string buffer, as pd_taxi does)
-- from the node nearest the player, a few times, and reports each answer: where, how far, the lane direction,
-- whether the spot is on a road node and whether a car is already there. Prefix MINR=40.0 to change the radius.
local VEC = '<fxxxxfxxxxfxxxx'
local function buf(v) return string.pack(VEC, v.x + 0.0, v.y + 0.0, v.z + 0.0) .. string.rep('\0', 24) end
local function vec(b) local x, y, z = string.unpack(VEC, b) return vector3(x, y, z) end
local p = GetEntityCoords(PlayerPedId())
local ok, node = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, 0, 8, 100.0, 2.5)
local out = { player = p, node = ok and node or false }
for k = 1, (TRIES or 5) do
    local s, r, d = buf(node), buf(vector3(1.0, 0.0, 0.0)), buf(vector3(2.0, 0.0, 0.0))
    local fine, got = pcall(Citizen.InvokeNative, 0xA4822F1CF23F4810, s, r, d, 0.0, 180.0, (MINR or 40.0) + 0.0,
        false, true, false, Citizen.ReturnResultAnyway())
    if not fine then out[k] = { err = tostring(got) } break end
    local at, dir = vec(r), vec(d)
    local _, nearest = GetClosestVehicleNode(at.x, at.y, at.z, 0, 3.0, 0.0)
    out[k] = { got = got, at = at, dir = dir, fromPlayer = #(at - p), toNode = #(at - nearest),
        search = vec(s), car = IsAnyVehicleNearPoint(at.x, at.y, at.z, 3.0) and true or false,
        seen = IsSphereVisible(at.x, at.y, at.z, 2.5) and true or false }
end
return out
