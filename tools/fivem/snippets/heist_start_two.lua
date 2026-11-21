-- Server: start a mission for the first two players (ROOT, default the Fleeca finale), Easy, then dev-skip team 0
-- up to rule SKIP_TO0 and team 1 up to SKIP_TO1 (0: no skipping); BOTS (e.g. 'fill') adds bots. Returns the run's state.
local root = ROOT or '33TxqLipLUintwlU_YDzMg'
local bots = BOTS
BOTS = nil
local players = GetPlayers()
local a, b = tonumber(players[1]), tonumber(players[2])
for _, src in ipairs({ a, b }) do
    if src and exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
end
local id, why = exports.pd_mission:start(root, b and { a, b } or { a }, { difficulty = 'easy', bots = bots })
if not id then return { error = why } end
Wait(6000)
local goal = { [0] = SKIP_TO0 or 0, [1] = SKIP_TO1 or 0 }
local steps = 0
while steps < 40 do
    local st = exports.pd_mission:devState(a)
    if not st or st.phase ~= 'running' then break end
    local moved = false
    for t = 0, 1 do
        local r = st.rules[tostring(t)]
        if r and r < goal[t] then
            exports.pd_mission:devSkip(a, t)
            moved = true
            break
        end
    end
    if not moved then break end
    steps = steps + 1
    Wait(700)
end
local st = exports.pd_mission:devState(a)
return { id = id, steps = steps, phase = st and st.phase, rules = st and st.rules, net = st and st.net and st.net.vehicles }
