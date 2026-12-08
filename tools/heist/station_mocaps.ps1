# Dev: the Prison Break Station's two mid-mission mocaps, solo on team 1 with bots, the crew made proof:
# start, skip to the lock, shoot it (MPH_PRI_STA_MCS1 plays), hold accelerate to drive the Casco off the ship,
# then put the Casco on rule 4's and rule 5's drop-offs at Sandy Shores (mph_pri_sta_mcs2 plays). Prints what
# devMocap recorded after each. Needs the server and one client; restarts nothing.
#   powershell -ExecutionPolicy Bypass -File tools/heist/station_mocaps.ps1
$ErrorActionPreference = 'Stop'
function Exec([string]$lua, [string]$target) {
    if ($target) { python tools/fivem/devexec.py --target $target $lua } else { python tools/fivem/devexec.py $lua }
}
Exec "exports.pd_mission:devEnd(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 4
Exec "local src = tonumber(GetPlayers()[1]) return exports.pd_mission:start('QS6WYcjJFk2YxqYDMN8mjQ', { src }, { teams = { [src] = 1 }, bots = 'fill', difficulty = 'normal' })" server | Out-Null
Start-Sleep 14
# (two skips: rule 0 -> 1 is "Go to the container", 1 -> 2 the lock; 2026-12-08)
Exec "exports.pd_mission:devSkip(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 3
Exec "exports.pd_mission:devSkip(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 3
python tools/fivem/devexec.py --file tools/fivem/snippets/mission_crew_proof.lua | Out-Null
Exec "SECONDS=40 return true" | Out-Null
python tools/fivem/devexec.py --file tools/fivem/snippets/station_lock_shot.lua | Out-Null
Start-Sleep 13
python tools/fivem/input.py w:6000 --back
Start-Sleep 3
'--- MCS1'
Exec "return { m = exports.pd_mission:devMocap(), rule = exports.pd_mission:devState().state.rule }"
Exec "local v = GetVehiclePedIsIn(PlayerPedId(), false) SetEntityCoords(v, 2043.0, 3179.4, 44.5, false, false, false, false) SetEntityHeading(v, 300.0) return true" | Out-Null
Start-Sleep 4
python tools/fivem/devexec.py --file tools/fivem/snippets/mocap_log.lua | Out-Null
Exec "local v = GetVehiclePedIsIn(PlayerPedId(), false) SetEntityCoords(v, 2047.5, 3184.5, 44.5, false, false, false, false) return true" | Out-Null
Start-Sleep 26
'--- MCS2'
Exec "return { m = exports.pd_mission:devMocap(), rule = exports.pd_mission:devState().state.rule, camRel = GetGameplayCamRelativeHeading() }"
