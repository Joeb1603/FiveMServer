-- Kill the local player, wait for pd_core's respawn, then report where we ended up.
local ped = PlayerPedId()
SetPlayerWantedLevel(PlayerId(), 2, false)
SetPlayerWantedLevelNow(PlayerId(), false)
SetEntityHealth(ped, 0)
local start = GetGameTimer()
Wait(500)
while IsEntityDead(PlayerPedId()) and GetGameTimer() - start < 15000 do Wait(100) end
Wait(1500) -- let the fade/teleport finish
ped = PlayerPedId()
return {
    respawnedAfterMs = GetGameTimer() - start,
    dead = IsEntityDead(ped),
    coords = GetEntityCoords(ped),
    health = GetEntityHealth(ped),
    wanted = GetPlayerWantedLevel(PlayerId()),
}
