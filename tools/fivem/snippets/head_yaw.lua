-- Which way the player's head points, relative to the body: the yaw (degrees, + = to the ped's left) of each
-- local axis of the head bone (SKEL_Head), and whether a head-look task / IK is running.
local ped = PlayerPedId()
local h = GetPedBoneCoords(ped, 31086, 0.0, 0.0, 0.0)
local out = { pedHeading = GetEntityHeading(ped) }
for name, o in pairs({ x = { 0.3, 0.0, 0.0 }, y = { 0.0, 0.3, 0.0 }, z = { 0.0, 0.0, 0.3 } }) do
    local p = GetPedBoneCoords(ped, 31086, o[1], o[2], o[3])
    local l = GetOffsetFromEntityGivenWorldCoords(ped, p.x, p.y, p.z) - GetOffsetFromEntityGivenWorldCoords(ped, h.x, h.y, h.z)
    out[name] = ('%.0f deg (%.2f %.2f %.2f)'):format(math.deg(math.atan(-l.x, l.y)), l.x, l.y, l.z)
end
out.lookTask = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_LOOK_AT_ENTITY'))
out.lookCoord = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_LOOK_AT_COORD'))
out.headTracking = IsPedHeadtrackingPed(ped, ped)
local cam = GetFinalRenderedCamRot(2)
out.camYawRel = (cam.z - GetEntityHeading(ped) + 540.0) % 360.0 - 180.0
return out
