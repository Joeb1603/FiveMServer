# Dev: Prison Break - Wet Work with the player on team 1 (the mansion team, Popov's side) and bots on the rest, the
# crew made proof: the player stands on the outlook (rule 0, with the bot in the area by the mansion), the cutscene
# plays, Popov is killed (health set to 0) once team 1 is on "Take out Popov", the player leaves the area, and the
# run is watched until both teams are past the deposition or it ends. Bots on Auto (the City Hall team is far from
# the player: simulated). Needs the server and one client.
#   powershell -ExecutionPolicy Bypass -File tools/heist/wetwork_mansion.ps1
$log = 'txData/default/logs/fxserver.log'
function Wait-Log([string]$pattern, [int]$seconds) {
    # until a line matching $pattern is written to the server log after now; prints the mission's new lines
    $start = (Get-Content $log).Count
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        $new = Get-Content $log | Select-Object -Skip $start
        if ($new | Select-String -Pattern $pattern -Quiet) {
            $new | Select-String 'Wet Work' | Select-Object -Last 6 | ForEach-Object { $_.Line }
            return
        }
        Start-Sleep 3
    }
    "timeout waiting for: $pattern"
}
function Exec([string]$lua, [string]$target) {
    if ($target) { python tools/fivem/devexec.py --target $target $lua } else { python tools/fivem/devexec.py $lua }
}
Exec "exports.pd_mission:devEnd(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 3
Exec "local src = tonumber(GetPlayers()[1]) return exports.pd_mission:start('JJ9OzPbPo02eQbaniO8E3g', { src }, { teams = { [src] = 1 }, bots = 'fill', botAuto = true, difficulty = 'normal' })" server | Out-Null
Start-Sleep 14
python tools/fivem/devexec.py --file tools/fivem/snippets/mission_crew_proof.lua | Out-Null
Exec "SetEntityCoords(PlayerPedId(), -1681.0, 486.0, 127.9, false, false, false, false) return true" | Out-Null
'--- rule 0 and the cutscene'
Wait-Log 'Wet Work: team 1: rule 2 -> 3|: failed' 420
Exec "local s = exports.pd_mission:devState().state local e = NetToEnt(s.net.peds['22']) SetEntityHealth(e, 0) return true" | Out-Null
Start-Sleep 3
Exec "SetEntityCoords(PlayerPedId(), -1590.0, 300.0, 60.0, false, false, false, false) Wait(1500) local ok, z = GetGroundZFor_3dCoord(-1590.0, 300.0, 150.0, false) SetEntityCoords(PlayerPedId(), -1590.0, 300.0, (ok and z or 60.0) + 0.5, false, false, false, false) return true" | Out-Null
'--- the City Hall team and the deposition'
Wait-Log 'Wet Work: team 0: rule [6-9] ->|Wet Work: team 1: rule [7-9] ->|: failed|: passed' 1200
Wait-Log 'Wet Work: team 1: rule 8 ->|Wet Work: team 0: rule 8 ->|: failed|: passed' 900
Exec "return exports.pd_mission:devState(tonumber(GetPlayers()[1])).rules" server
