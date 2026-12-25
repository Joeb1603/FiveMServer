-- How somebody walks in (tools/robbery/OVERHAUL.md, 2.2): with a mask or a closed helmet on, or a gun in their hand,
-- the clerk tells them to take it off, put it away or leave. Do it and it is forgotten. A mask gets two warnings, and
-- R.warnMs in all; a gun one, and R.warnGunMs (Joe, 2026-12-25: 5 s each). Then he says he is calling the police and
-- reaches for the alarm (server/alarm.lua). For a gun in a masked hand there is no warning: "get out", and the hand goes
-- to the alarm at once. Each player has their own countdown. It runs only while he can see them (their
-- client tells, client/walkin.lua) and waits while they are in a shop's menu. It is his business only while nothing
-- worse is going on (post idle or wary): a hold-up ends it.
--
-- What a player wears is their client's word: a liar only spares themselves the warning. The gun the server sees.

local R = Rob.rules
local U = Rob.util
local FRESH_MS = 2500       -- a report ("masked", "armed") counts for this long: they come every 1 to 1.5 s
local FACE_MS = 700         -- on level 3, how long a gun waits for the word about its holder's face
local QUIET_MS = 5000       -- out of his sight for less than this (behind a shelf), he doesn't start all over
local KINDS = { 'mask', 'helmet' }      -- what the client's number stands for

--- How long they put up with it: less in a shop that was robbed lately (server/memory.lua).
local function patience(post, ms)
    return Rob.level(post.id) > 0 and ms * R.edgyWarn or ms
end

--- Something of this player's he minds, seen now: 'gun', or the client's word for what covers the face.
local function noted(post, src)
    post.warned = post.warned or {}
    local w = post.warned[src]
    if not w then
        w = { left = patience(post, R.warnMs), at = GetGameTimer() }
        post.warned[src] = w
    end
    return w
end

--- A weapon is out (server/robbery.lua, claims.armed).
function Rob.onArmed(post, src, anyState)
    if anyState or post.state == 'idle' or post.state == 'wary' then noted(post, src).gunAt = GetGameTimer() end
end

--- Is this player's face covered as well? Then there is no "put it away": out, and the alarm (Joe, 2026-12-25).
function Rob.maskedToo(post, src)
    local w = post.warned and post.warned[src]
    return w ~= nil and w.maskAt ~= nil and GetGameTimer() - w.maskAt <= FRESH_MS
end

--- The face is covered (1: a mask, 2: a closed helmet) or no longer is (0).
function Rob.claims.masked(post, src, _, what)
    local calm = post.state == 'idle' or post.state == 'wary' or post.state == 'standoff'
    if what == 0 then
        if not calm then return Rob.sawFace(post, src) end      -- bare in a robbery: remembered
        local w = post.warned and post.warned[src]
        if w then w.maskAt, w.bared = nil, true end
        local player = exports.qbx_core:GetPlayer(src)
        if player and Rob.knows(post.id, player.PlayerData.citizenid) then noted(post, src).faceAt = GetGameTimer() end
    elseif KINDS[what] and calm and Rob.mindsMasks(post.def) then
        local w = noted(post, src)
        w.maskAt, w.mask, w.bared, w.faceAt = GetGameTimer(), KINDS[what], nil, nil
    end
end

--- What the clerk sees of this player now: a weapon in their hand, a covered face, a face they know.
function Rob.sees(post, src, w, now)
    local player, ped = U.robber(src, post, R.leaveRange)
    if not player then return false, false, false end
    return w.gunAt ~= nil and now - w.gunAt <= FRESH_MS and U.armed(ped),
        w.maskAt ~= nil and now - w.maskAt <= FRESH_MS,
        w.faceAt ~= nil and now - w.faceAt <= FRESH_MS, player, ped
end

local function say(post, moment)
    U.cue(post, moment)
    Clerks.publish(post)
end

--- The alarm is pressed: the police have heard of this player.
local function call(post, src, w, by)
    local delay = math.random(math.floor(R.copDelayMin), math.floor(R.copDelayMax))
    w.called = true
    post.called = { at = GetGameTimer(), delay = delay }
    exports.pd_core:reportCrime({
        kind = w.gun and 'armed' or 'masked', by = by, coords = post.def.clerk.xyz,
        stars = { [src] = R.warnStars }, delay = delay, seen = { [src] = { masked = w.masked } },
    })
end

Rob.callOn = call

--- Seconds until the police he has called set off (0: they have); nil when he hasn't called any lately.
function Rob.calledDelay(post)
    local called = post.called
    if not called then return nil end
    local gone = GetGameTimer() - called.at
    if gone > R.warnAgainMs then return nil end
    return math.max(0, math.ceil(called.delay - gone / 1000))
end

--- Is there somebody else he still minds? (No "what can I get you" to one while the other has a gun out.)
local function othersLeft(post, src)
    for other, w in pairs(post.warned) do
        if other ~= src and (w.gun or w.masked or w.known) then return true end
    end
    return false
end

--- He was reaching for the alarm because of this player, and has no reason to any more.
local function letGo(post, src)
    if post.reach and post.reach.src == src then Rob.stopReach(post) end
end

local function tickPlayer(post, src, w, now, dt)
    local gun, masked, known, player, ped = Rob.sees(post, src, w, now)
    local was, wasGun, wasMasked, wasKnown = w.gun or w.masked or w.known, w.gun, w.masked, w.known
    w.gun, w.masked, w.known = gun, masked, known
    if not gun and not masked and not known then
        if was then
            w.goneAt = now
            letGo(post, src)
            -- He sees it go (rather than the player): fine again.
            local obeyed = player and not (wasGun and U.armed(ped)) and (not wasMasked or w.bared) and not wasKnown
            if obeyed and not w.called and not othersLeft(post, src) then say(post, 'thanks') end
            Clerks.publish(post)
        end
        if now - (w.goneAt or w.at) >= R.warnAgainMs then post.warned[src] = nil end
        return
    end
    if gun and not masked and not known and not w.bared and now - w.at < FACE_MS and Rob.level(post.id) >= 3 then
        w.gun = false           -- not looked at yet: the next tick
        return
    end
    if (masked or known) and not Player(src).state.invBusy and Rob.wantsStandoff(post, w) then
        return Rob.standoff(post, src, w)
    end

    if not was then     -- (again) in front of him like that
        w.left = math.max(gun and math.min(w.left, patience(post, R.warnGunMs)) or w.left, R.warnMinMs)
        if not w.goneAt or now - w.goneAt >= QUIET_MS then
            w.last = w.left <= R.warnLastMs     -- too little time left for a second warning
            if not w.called and (gun or masked) then say(post, gun and (masked and 'getout' or 'scared') or w.mask) end
        end
    elseif gun and not wasGun then
        w.left, w.last = math.min(w.left, patience(post, R.warnGunMs)), true
        if not w.called then say(post, masked and 'getout' or 'scared') end
    elseif wasGun and not gun and masked and not w.called then
        letGo(post, src)
        w.left = math.max(w.left, R.warnLastMs)
        say(post, w.mask)       -- the gun is away, the mask is still on
    end
    if known and not wasKnown then      -- "you again": no countdown worth the name (they may still be leaving)
        w.left, w.last = math.min(w.left, R.knownMs), true
        if not w.called then say(post, 'again') end
    end
    post.warning = src          -- he keeps his eyes on them

    if w.called or post.reach then return end
    if gun and masked then      -- no more talking: a hand goes under the counter
        Rob.startReach(post, src, function() call(post, src, w, 'alarm') end)
        return
    end
    if Player(src).state.invBusy then return end
    w.left = w.left - dt
    if w.left <= 0 then
        U.cue(post, 'called')
        Rob.startReach(post, src, function() call(post, src, w, 'clerk') end)
    elseif w.left <= R.warnLastMs and not w.last then
        w.last = true
        say(post, 'last')
    end
end

--- Every tick of the hold-up's clock (server/robbery.lua) while a post is idle or wary.
function Rob.tickWarnings(post, now, dt)
    if not post.warned then return end
    local watched = post.warning
    post.warning = nil
    for src, w in pairs(post.warned) do
        tickPlayer(post, src, w, now, dt)
        if post.state == 'standoff' then return end
    end
    if post.warning ~= watched then Clerks.publish(post) end
    if not next(post.warned) then post.warned = nil end
end

--- This player died, or left the server: nothing more to say to them.
function Rob.forgetWarning(src)
    for _, post in pairs(Clerks.posts) do
        if post.warned then post.warned[src] = nil end
        letGo(post, src)
        if post.warning == src then
            post.warning = nil
            Clerks.publish(post)
        end
    end
end
AddEventHandler('playerDropped', function() Rob.forgetWarning(source) end)

--- Dev (server-side callers only): the countdowns at a post.
exports('devWarned', function(id)
    local post = Clerks.posts[tonumber(id) or 0]
    local out = {}
    for src, w in pairs(post and post.warned or {}) do
        out[tostring(src)] = { left = w.left, gun = w.gun, masked = w.masked, mask = w.mask, called = w.called or false }
    end
    return out
end)
