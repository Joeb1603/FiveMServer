-- Everything about the local player that a feature borrows and must hand back (tools/playtest/normal.py compares
-- two of these): the camera, control, visibility, freezing, the HUD and radar, fades, cutscenes, the seat, busy
-- flags. Joe, 2026-12-11: the taxi left the meter camera on after a change of destination; the sweeps only looked
-- at where a feature ended, never at whether the game was back to normal.
local ped, pid = PlayerPedId(), PlayerId()
local veh = GetVehiclePedIsIn(ped, false)
local seat = nil
if veh ~= 0 then
    for s = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if GetPedInVehicleSeat(veh, s) == ped then seat = s end
    end
end
local cam = GetRenderingCam()
local function b(v) return v and v ~= 0 and true or false end
return {
    scriptCam = cam ~= -1 and cam or false,
    gameplayCam = b(IsGameplayCamRendering()),
    cinematicCam = b(IsCinematicCamRendering()),
    footView = GetFollowPedCamViewMode(),
    vehView = GetFollowVehicleCamViewMode(),
    vehZoom = GetFollowVehicleCamZoomLevel(),
    control = b(IsPlayerControlOn(pid)),
    frozen = b(IsEntityPositionFrozen(ped)),
    visible = b(IsEntityVisible(ped)),
    collision = not b(GetEntityCollisionDisabled(ped)),
    invincible = b(GetPlayerInvincible(pid)),
    radarHidden = b(IsRadarHidden()),
    hudHidden = b(IsHudHidden()),
    fadedOut = b(IsScreenFadedOut()),
    fading = b(IsScreenFadingOut()) or b(IsScreenFadingIn()),
    cutscene = b(IsCutsceneActive()) or b(NetworkIsInMpCutscene()),
    timecycle = GetTimecycleModifierIndex(),
    inVehicle = veh ~= 0,
    seat = seat or false,
    invBusy = LocalPlayer.state.invBusy and true or false,
    wanted = GetPlayerWantedLevel(pid),
    dead = b(IsEntityDead(ped)),
    ragdoll = b(IsPedRagdoll(ped)),
}
