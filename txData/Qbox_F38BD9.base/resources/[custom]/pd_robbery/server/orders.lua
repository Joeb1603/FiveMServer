-- Hands up, and what a robber can tell the clerk to do (tools/robbery/OVERHAUL.md, 2.5).
--
-- Aiming at the clerk gets their hands up: state `held`. That is no robbery yet: lower the gun within R.holdCrimeMs
-- and they are only wary again, as if nothing had begun. Aim for longer and it is a crime like any robbery (Rob.real),
-- also without another word. E while aiming (claims.rob) makes them empty the till: server/robbery.lua from there on.
-- With the till done and their hands up, a robber who aims at them can send them out into the open (claims.order 1,
-- post.out; where to: data/stores.tsv `open`) and have them kneel or stand up again (2, post.down).
--
-- Take your eyes off them and they take their chance (server/extras.lua, Rob.onTick): a gun if they have one, else the
-- alarm at the counter; away from it they run, on their knees only after a good while.

local R = Rob.rules
local U = Rob.util

--- This player aims at the clerk now. `aimSince`: since when without a break.
function Rob.aims(rob, src)
    local now = GetGameTimer()
    if now - (rob.aim[src] or 0) > Rob.AIM_FRESH_MS then rob.aimSince[src] = now end
    rob.aim[src] = now
end

--- Aimed at: the hands go up. Nothing has been demanded yet.
function Rob.hold(post, src, witnesses)
    local now = GetGameTimer()
    local rob = post.rob or U.begin(post, src)
    rob.real, rob.doneAt, rob.by = false, now, src
    Rob.aims(rob, src)
    if Rob.stopReach(post) then rob.reached = true end     -- caught with a hand on its way to the alarm
    post.robber = src
    if Rob.onHoldUp and Rob.onHoldUp(post, src) then return Rob.real(post) end     -- a gun of their own instead
    U.cue(post, 'held')
    Clerks.setState(post, 'held')
    if type(witnesses) == 'number' and witnesses > 0 then
        Rob.real(post)
        Rob.alarm(post, 'witness')      -- somebody else in the store saw it
    end
end

--- From here on it counts: whoever is aiming is part of it (not one who lowered the gun in time), and police called earlier (over a mask, or a gun) come for it.
function Rob.real(post)
    local rob = post.rob
    if not rob or rob.real then return end
    rob.real = true
    local now = GetGameTimer()
    for src, at in pairs(rob.aim) do
        if now - at <= Rob.AIM_FRESH_MS then U.wanted(src, post) end
    end
    if Rob.calledDelay(post) then       -- quicker if they had been worried by a weapon for a while
        Rob.alarm(post, 'called', post.waryAt ~= nil and now - post.waryAt >= R.suspiciousMs)
    end
end

--- The gun went down in time: nothing happened. Still out, so they stay wary (server/robbery.lua).
local function letGo(post, now)
    post.rob, post.reopenAt, post.emptySince = nil, nil, nil
    post.waryUntil = now + 2000
    post.drawn = post.drawn or {}
    local out = false
    for src in pairs(post.drawn) do
        local ped = GetPlayerPed(src)
        if ped ~= 0 and U.armed(ped) then
            post.drawn[src], out = now, true
            Rob.onArmed(post, src, true)
        end
    end
    if out then U.cue(post, 'scared') end
    Clerks.setState(post, 'wary')
end

--- Every tick while they stand there with their hands up and nothing asked of them.
function Rob.tickHeld(post, now)
    local rob = post.rob
    if rob.real then return end
    if not Rob.aimedAt(rob, now) then return letGo(post, now) end
    for src, at in pairs(rob.aim) do
        if now - at <= Rob.AIM_FRESH_MS and now - rob.aimSince[src] >= R.holdCrimeMs then return Rob.real(post) end
    end
end

--- Is this player aiming at the clerk now, going by their last report?
local function covering(post, src, ped)
    local at = post.rob and post.rob.aim[src]
    return at ~= nil and GetGameTimer() - at <= Rob.AIM_FRESH_MS and U.armed(ped)
end

--- E: the till.
function Rob.claims.rob(post, src, ped, witnesses)
    if post.state ~= 'held' or not covering(post, src, ped) then return end
    local rob = post.rob
    if rob.stubborn == nil then rob.stubborn = Rob.rollStubborn(post) end
    if rob.stubborn then        -- not for a gun alone: a shot near them settles it (claims.shot)
        Rob.real(post)
        U.wanted(src, post)
        U.cue(post, 'stubborn')
        return Clerks.publish(post)
    end
    Rob.demand(post, src, witnesses)
end

--- With the till done: 1 out into the open, 2 down on their knees or up again. The last order counts, whoever gave it.
function Rob.claims.order(post, src, ped, what)
    if post.state ~= 'handsup' or not covering(post, src, ped) then return end
    if what == 1 and post.def.open and not post.out then
        post.out, post.down = true, nil
        U.cue(post, 'out')
    elseif what == 2 then
        post.down = not post.down or nil
        U.cue(post, post.down and 'down' or 'up')
    else
        return
    end
    Rob.stopReach(post)
    post.rob.orderedAt = GetGameTimer()
    post.robber = src
    Clerks.publish(post)
end
