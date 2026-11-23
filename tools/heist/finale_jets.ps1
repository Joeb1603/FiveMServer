# Dev: the Prison Break finale's pursuing jets. Solo on team 1 (the Velum's pilot) with bots, the crew made
# proof, skipped to "Evade the pursuing jets" (rule 7, when team 1 is given five stars), the player taken to the
# Velum at LSIA and flown on autopilot past Fort Zancudo (snippets/finale_jets.lua), and the Lazer logged every 2 s.
# Needs the server and one client.
#   powershell -ExecutionPolicy Bypass -File tools/heist/finale_jets.ps1 [-Seconds 110]
#   -Globals "FROM=vector3(...) TO=vector3(...)": set before finale_jets.lua (where the Velum starts and flies to)
param([int]$Seconds = 110, [string]$Globals = '')
function Exec([string]$lua, [string]$target) {
    if ($target) { python tools/fivem/devexec.py --target $target $lua } else { python tools/fivem/devexec.py $lua }
}
Exec "exports.pd_mission:devEnd(tonumber(GetPlayers()[1])) return true" server | Out-Null
Start-Sleep 3
Exec "local src = tonumber(GetPlayers()[1]) return exports.pd_mission:start('A6UBSyF61kiveglc58lm2Q', { src }, { teams = { [src] = 1 }, bots = 'fill', difficulty = 'normal' })" server | Out-Null
Start-Sleep 12
python tools/fivem/devexec.py --file tools/fivem/snippets/mission_crew_proof.lua | Out-Null
Exec "SetEntityCoords(PlayerPedId(), -960.0, -2995.0, 14.0, false, false, false, false) return true" | Out-Null
Start-Sleep 4
for ($i = 0; $i -lt 5; $i++) {
    Exec "exports.pd_mission:devSkip(tonumber(GetPlayers()[1])) return true" server | Out-Null
    Start-Sleep 3
}
Exec "SECONDS=$Seconds FROM=nil TO=nil $Globals return exports.pd_mission:devState().state.rule"
python tools/fivem/devexec.py --file tools/fivem/snippets/finale_jets.lua
Start-Sleep ($Seconds - 5)
Exec "return JETS_LOG"
