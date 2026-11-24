-- Client: put the player DIST m (default 25) from mission ped PED on the ground, facing it, a carbine in hand, and
-- the gameplay camera pointed at it (heading and pitch), for a real trigger pull with tools/fivem/input.py.
-- Returns where it is and how far.
local s = exports.pd_mission:devState().state
local n = s and s.net.peds[tostring(PED or 0)]
local e = n and NetworkDoesNetworkIdExist(n) and NetToEnt(n) or 0
if e == 0 then return 'no ped' end
local me = PlayerPedId()
local p = GetEntityCoords(e)
local from = FROM or (GetEntityCoords(me) - p)
local base = math.deg(math.atan(from.y, from.x))
-- the first of eight sides (from where the player is, round) with a clear view of it
local here, los
for k = 0, 7 do
    local a = math.rad(base + k * 45.0)
    local at = p + vector3(math.cos(a), math.sin(a), 0.0) * (DIST or 25.0)
    local ok, z = GetGroundZFor_3dCoord(at.x, at.y, at.z + 10.0, false)
    SetEntityCoords(me, at.x, at.y, ok and z or at.z, false, false, false, false)
    Wait(300)
    here = GetEntityCoords(me)
    los = HasEntityClearLosToEntity(me, e, 17) == 1
    if los then break end
end
local h = GetHeadingFromVector_2d(p.x - here.x, p.y - here.y)
SetEntityHeading(me, h)
GiveWeaponToPed(me, GetHashKey('WEAPON_CARBINERIFLE'), 250, false, true)
SetCurrentPedWeapon(me, GetHashKey('WEAPON_CARBINERIFLE'), true)
SetGameplayCamRelativeHeading(0.0)
local flat = #(vector2(p.x - here.x, p.y - here.y))
SetGameplayCamRelativePitch(math.deg(math.atan(p.z - here.z, flat)), 1.0)
return { dist = #(p - here), at = { here.x, here.y, here.z }, hp = GetEntityHealth(e), los = los }
