# Dev: the Station's ground team (team 0, bots) protecting the Casco (their rules 7-8, PROTECT vehicle 0) while
# the player (team 1) drives it from the docks towards Sandy Shores on autopilot. The crew made proof; team 0 skipped
# to rule 7, team 1 through the lock and the Casco's cutscene. Logs every bot's intent and distance to the Casco
# every 5 s (snippets/bots_near.lua). Needs the server and one client.
#   powershell -ExecutionPolicy Bypass -File tools/heist/station_protect.ps1 [-Seconds 240]
param([int]$Seconds = 240)
function Exec([string]$lua, [string]$target) {
    if ($target) { python tools/fivem/devexec.py --target $target $lua } else { python tools/fivem/devexec.py $lua }
}
Exec "exports.pd_mission:devEnd(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 4
Exec "local src = tonumber(GetPlayers()[1]) return exports.pd_mission:start('QS6WYcjJFk2YxqYDMN8mjQ', { src }, { teams = { [src] = 1 }, bots = 'fill', difficulty = 'normal' })" server | Out-Null
Start-Sleep 14
for ($i = 0; $i -lt 12; $i++) {
    $r = Exec "return exports.pd_mission:devState(tonumber(GetPlayers()[1])).rules['0'] or exports.pd_mission:devState(tonumber(GetPlayers()[1])).rule" server | Out-String
    if ($r -match '"values":\s*\[\s*(\d+)') { if ([int]$Matches[1] -ge 7) { break } }
    Exec "exports.pd_mission:devSkip(tonumber(GetPlayers()[1]), 0) return true" server | Out-Null
    Start-Sleep 2
}
"team 0 at: $r"
for ($i = 0; $i -lt 4; $i++) {
    $r = Exec "return exports.pd_mission:devState(tonumber(GetPlayers()[1])).rules['1']" server | Out-String
    if ($r -match '"values":\s*\[\s*(\d+)') { if ([int]$Matches[1] -ge 2) { break } }
    Exec "exports.pd_mission:devSkip(tonumber(GetPlayers()[1])) return true" server | Out-Null
    Start-Sleep 3
}
"team 1 at: $r"
python tools/fivem/devexec.py --file tools/fivem/snippets/mission_crew_proof.lua | Out-Null
Exec "SECONDS=40 return true" | Out-Null
python tools/fivem/devexec.py --file tools/fivem/snippets/station_lock_shot.lua | Out-Null
Start-Sleep 13
python tools/fivem/input.py w:5000 --back
Start-Sleep 3
Exec "local veh = GetVehiclePedIsIn(PlayerPedId(), false) SetEntityProofs(veh, true, true, true, true, true, false, false, false) TaskVehicleDriveToCoordLongrange(PlayerPedId(), veh, 2043.0, 3179.0, 44.0, 22.0, 786603, 15.0) return { rule = exports.pd_mission:devState().state.rule, inCar = veh ~= 0 }"
Exec "SECONDS=$Seconds VEH=0 return true" | Out-Null
python tools/fivem/devexec.py --file tools/fivem/snippets/bots_near.lua | Out-Null
Start-Sleep ($Seconds - 5)
Exec "return NEAR_LOG"
