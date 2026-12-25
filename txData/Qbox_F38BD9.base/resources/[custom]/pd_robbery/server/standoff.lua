-- The standoff (tools/robbery/OVERHAUL.md, 2.4): the clerk has a gun on somebody and wants them out. For a masked
-- customer at a shop on level 3, and for a face they know, if they have a gun. No robbery yet: leave, or take the mask
-- off (a face they know has to leave), and the gun goes away. Draw a weapon, or aim, and they shoot. Whoever walked in
-- with one in their hand has R.standoffLowerMs to put it away.
-- State `standoff`; post.robber is who it is on, post.arms what they hold. The client side: client/standoff.lua.

local R = Rob.rules
local U = Rob.util
local HIDDEN_MS = 3000        -- out of sight in the shop (behind a shelf) for less than this isn't gone

--- Would this clerk have a gun now? Rolled once per visit (w.gunRoll).
local function hasGun(post, w)
    if w.gunRoll == nil then w.gunRoll = Rob.rollArmed(post, Rob.level(post.id)) end
    return w.gunRoll
end

--- Somebody the clerk minds stands there (server/warnings.lua, each tick while idle or wary): is it the gun for them?
function Rob.wantsStandoff(post, w)
    if post.def.kind == 'clothes' then return false end     -- never armed: the alarm
    if w.known and not w.masked then return hasGun(post, w) end
    return w.masked == true and Rob.level(post.id) >= 3 and hasGun(post, w)
end

function Rob.standoff(post, src, w)
    local now = GetGameTimer()
    Rob.stopReach(post)
    Rob.arm(post, true)
    post.warning = nil
    post.robber = src
    post.standoff = { at = now, src = src, lowerBy = now + R.standoffLowerMs }
    w.standoffAt = now
    U.cue(post, w.known and not w.masked and 'again' or 'standoff')
    Clerks.setState(post, 'standoff')
end

--- It comes to shooting: a robbery like any other from here on, with a clerk who fights.
function Rob.provoked(post, src)
    if post.state ~= 'standoff' then return end
    post.standoff = nil
    if not post.rob then U.begin(post, src) end
    post.robber = src
    U.wanted(src, post)
    Rob.fight(post)
end

--- A weapon out in front of a clerk who has theirs up. Who the gun is on may still be lowering the one they came with.
function Rob.standoffArmed(post, src)
    local s = post.standoff
    if not s then return end
    if s.src == src and not s.lowered and GetGameTimer() < s.lowerBy then return end
    -- Somebody else who had one out already gets the same time.
    if s.src ~= src and post.drawn and post.drawn[src] and post.drawn[src] < s.at and GetGameTimer() < s.lowerBy then return end
    Rob.provoked(post, src)
end

--- Every tick while the gun is up.
function Rob.tickStandoff(post, now)
    local s = post.standoff
    if not s then return end
    local minds, other
    for src, w in pairs(post.warned or {}) do
        local gun, masked, known, _, ped = Rob.sees(post, src, w, now)
        w.gun, w.masked, w.known = gun, masked, known
        if masked or known then
            if src == s.src then minds, s.masked = w, masked
            -- The next one, if it is the gun for them as well: a mask alone is only on level 3.
            elseif not masked or Rob.level(post.id) >= 3 then other = other or src end
        end
        if gun then
            Rob.standoffArmed(post, src)
            if post.state ~= 'standoff' then return end
        elseif src == s.src and not (ped and U.armed(ped)) then     -- (their client's word for a gun can come late)
            s.lowered = true
        end
    end
    if minds then s.lostAt = nil end
    if not minds then
        local w = post.warned and post.warned[s.src]
        local obeyed = s.masked and w and w.bared      -- the mask came off (a face they know is only gone by leaving)
        if not obeyed and U.robber(s.src, post, R.leaveRange) then
            s.lostAt = s.lostAt or now
            if now - s.lostAt < HIDDEN_MS then return end
        end
        if other then       -- the next one: the gun turns to them
            s.src, s.at, s.lowerBy, s.lowered, s.called, s.lostAt = other, now, now + R.standoffLowerMs, nil, nil, nil
            post.robber = other
            Clerks.publish(post)
            return
        end
        post.standoff, post.arms = nil, nil
        post.waryUntil = now + 1500
        U.cue(post, obeyed and 'thanks' or 'gone')
        if w then w.goneAt = now end
        Clerks.setState(post, 'wary')
    elseif not s.called and now - s.at >= R.standoffCallMs then      -- still there: the police, with the other hand
        s.called = true
        U.cue(post, 'called')
        if not minds.called then Rob.callOn(post, s.src, minds, 'clerk') end
        Clerks.publish(post)
    end
end
