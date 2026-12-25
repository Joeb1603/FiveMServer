-- The silent alarm (tools/robbery/OVERHAUL.md, 2.3): the button under the counter. He reaches for it for
-- R.alarmPressMs, which everybody in the shop can see (client/alarm.lua); aim at him in that time and he stops, else
-- the police know. The deadline is kept here, so a clerk who changes hands meanwhile only looks different.
--
-- When he goes for it: a masked customer pulls a gun, or somebody ignored his warnings (server/warnings.lua); or in a
-- robbery, with their hands up and nobody aiming at them for R.alarmAimMs (server/extras.lua: a clerk with a gun
-- draws that instead). Once a robbery, stopped or not.

local R = Rob.rules
local LAG_MS = 300      -- an aim in time on the player's screen reaches the server a little later

--- He reaches for the button. `src`: whose doing it is (nil: the robbery's). `pressed()` runs if nobody stops him.
--- False when his hand is there already.
function Rob.startReach(post, src, pressed)
    if post.reach then return false end
    post.reachCount = (post.reachCount or 0) + 1
    post.reach = { n = post.reachCount, at = GetGameTimer(), src = src, robbery = post.rob ~= nil, pressed = pressed }
    if post.rob then post.rob.reached = true end
    Clerks.publish(post)
    return true
end

--- He takes his hand away. True if it was there.
function Rob.stopReach(post)
    if not post.reach then return false end
    post.reach = nil
    Clerks.publish(post)
    return true
end

--- Every tick of the hold-up's clock (server/robbery.lua).
function Rob.tickReach(post, now)
    local reach = post.reach
    if not reach then return end
    local calm = post.state == 'idle' or post.state == 'wary'
    -- Something else has come of it: he ran, fights, is dead, or the police have heard of it another way.
    if reach.robbery and (post.state ~= 'handsup' and post.state ~= 'held' or post.out or post.down or not post.rob or post.rob.alarm) or not reach.robbery and not calm then
        Rob.stopReach(post)
    elseif now - reach.at >= R.alarmPressMs + LAG_MS then
        Rob.stopReach(post)
        reach.pressed()
    end
end
