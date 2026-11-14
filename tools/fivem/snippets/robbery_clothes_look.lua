-- CLIENT. pd_robbery: looks at a clothes shop assistant's spot, to place the till and the bag for that
-- kind of shop. Prefix `KEEPER = vec4(x, y, z, heading)` (Rockstar's spot: feet on the floor). Stands the
-- player aside, puts a camera up and lists till-like objects near the spot, in the keeper's own frame
-- (x to his right, y in front of him). Optional `CAM = vec3(right, forward, up)` in that frame.
local k = KEEPER
local ped = PlayerPedId()
local function world(right, forward, up)
    local h = math.rad(k.w)
    return vec3(k.x + right * math.cos(h) - forward * math.sin(h), k.y + right * math.sin(h) + forward * math.cos(h), k.z + up)
end
local function frame(c)
    local d = c - vec3(k.x, k.y, k.z)
    local h = math.rad(-k.w)
    return { right = d.x * math.cos(h) - d.y * math.sin(h), forward = d.x * math.sin(h) + d.y * math.cos(h), up = d.z }
end
local stand = world(0.0, 4.0, 1.0)
FreezeEntityPosition(ped, true)
SetEntityCoordsNoOffset(ped, stand.x, stand.y, stand.z, false, false, false)
local deadline = GetGameTimer() + 8000
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
    RequestCollisionAtCoord(stand.x, stand.y, stand.z)
    Wait(50)
end
Wait(800)
FreezeEntityPosition(ped, false)

local names = { 'prop_till_01', 'prop_till_02', 'prop_till_03', 'v_ret_gc_cashreg', 'prop_cash_register_01', 'prop_till_01_dam',
    'prop_till_02_dam', 'p_till_01_s', 'v_ret_ps_till', 'v_ret_fh_till', 'prop_ld_till_01' }
local out = { tills = {}, room = GetRoomKeyFromEntity(ped) & 0xFFFFFFFF, interior = GetInteriorFromEntity(ped) }
for _, name in ipairs(names) do
    local obj = GetClosestObjectOfType(k.x, k.y, k.z, 8.0, joaat(name), false, false, false)
    if obj ~= 0 then
        local c = GetEntityCoords(obj)
        local f = frame(c)
        out.tills[#out.tills + 1] = { name = name, coords = c, heading = GetEntityHeading(obj), right = f.right, forward = f.forward, up = f.up,
            relHeading = (GetEntityHeading(obj) - k.w) % 360.0 }
    end
end
if LOOK_CAM then DestroyCam(LOOK_CAM, false) end
local c = CAM or vec3(2.5, 3.0, 2.6)
local at = world(c.x, c.y, c.z)
LOOK_CAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', at.x, at.y, at.z, 0.0, 0.0, 0.0, 60.0, true, 2)
PointCamAtCoord(LOOK_CAM, k.x, k.y, k.z + 1.0)
RenderScriptCams(true, false, 0, true, false)
Wait(500)
return out
