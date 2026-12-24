-- The money of the Pacific Standard's cash grab (client/cashgrab.lua plays it): what each trolley still holds, the
-- crew's take so far, and what falls out of the bags when somebody carrying it is hit. Their numbers are the
-- mission's `cashGrab` (tools/heist/build.py): a trolley is 45 piles, its first five worth double, and the take can't
-- be dropped below a share of all there was. What was dropped comes off the finale's pay (pd_heist).

Cash = {}

local PILES = 45
local FASTEST_MS = 500              -- between two piles, on average, at their top speed (0.55 s at the least)
local HIT_MS = 600                  -- a carrier drops money no more often than this
local EXIT_MS = 6000                -- an empty trolley is done this long after its last pile, whatever became of the player

-- (`rules`: the mission's the money was grabbed in. It goes on into the second part, which has none of its own; found
-- 2026-12-24, the getaway's first state failed on that and the run stood still)
local function cashOf(s)
    if not s.mission.cashGrab then return nil end
    if not s.cash then s.cash = { rules = s.mission.cashGrab, take = 0, drop = 0, shown = false, piles = {}, involved = {}, hitAt = {} } end
    return s.cash
end

local function share(s, amount)
    return math.floor(amount * (s.cash.rules.difficulty[s.difficulty] or 1.0))
end

local function least(s) return math.floor(share(s, s.cash.rules.take) * s.cash.rules.keep) end

--- For the HUD and the trolleys, once somebody has been at one.
function Cash.snapshot(s)
    local c = s.cash
    if not c or not c.shown then return nil end
    local piles = {}
    for i, n in pairs(c.piles) do piles[tostring(i)] = n end
    return { take = c.take, piles = piles, least = least(s) }
end

--- Somebody of the crew is at a trolley: from here on everyone sees the take.
function Cash.show(s)
    local c = cashOf(s)
    if c and not c.shown then
        c.shown = true
        s:broadcast()
    end
end

function Cash.piles(s, i) return s.cash and s.cash.piles[i] or 0 end
function Cash.empty(s, i) return Cash.piles(s, i) >= PILES end

--- Another pile of trolley i is in the bag of `who` (a player's server id, or a bot's).
function Cash.pile(s, who, i)
    local c = cashOf(s)
    if not c or Cash.empty(s, i) then return false end
    local rules = c.rules
    local n = Cash.piles(s, i) + 1
    local most = share(s, rules.take)
    local worth = share(s, n <= rules.bonuses and rules.bonus or rules.pile)
    c.piles[i], c.shown, c.involved[who] = n, true, true
    c.take = math.min(c.take + worth, most)
    if c.take > least(s) then s.cashGrabbed = true end           -- (the Elite Challenge's)
    for src in pairs(s.members) do TriggerClientEvent('pd_mission:client:cash', src, who, c.take >= most) end
    if n >= PILES then
        local attempt = s.attempt or 1
        s:log('trolley %d is empty, the take is $%d', i, c.take)
        SetTimeout(EXIT_MS, function()
            if not s:stale(attempt) then Cash.finish(s, i) end
        end)
    end
    s:broadcast()
    return true
end

--- Trolley i is done, once it is empty.
function Cash.finish(s, i)
    local key = 'objects' .. i
    if not Cash.empty(s, i) or s.worked and s.worked[key] then return end
    s.worked = s.worked or {}
    s.worked[key] = true
    local who = s.workBy and s.workBy[key]
    if who then
        s.workBy[key] = nil
        if s.members[who] then s.members[who].work = nil end
    end
    s:broadcast()
end

--- What a player at trolley i says: 'near', 'pile' or 'done' (Rules.work has checked they are on that rule).
function Cash.work(s, src, i, what, near)
    local info = s.members[src]
    if what == 'near' then return Cash.show(s) end
    local w = info.work
    if not near or not w or w.i ~= i or not s.workBy or s.workBy['objects' .. i] ~= src then return end
    if what == 'done' then return Cash.finish(s, i) end
    w.piles = (w.piles or 0) + 1
    if w.piles > 1 + (GetGameTimer() - w.at) / FASTEST_MS then return end
    Cash.pile(s, src, i)
end

--- A player with money in the bag was hit: in the bag itself it costs twice what a hit elsewhere does.
function Cash.hit(s, src, inBag)
    local c, info = s.cash, s.members[src]
    if not c or not info or info.watch or not c.involved[src] or c.take <= least(s) then return end
    local now = GetGameTimer()
    if now - (c.hitAt[src] or -HIT_MS) < HIT_MS - 50 then return end
    c.hitAt[src] = now
    local rules = c.rules
    local lost = math.floor(math.random(rules.drop[1], rules.drop[2] - 1) * (inBag and 1.0 or 0.5))
    c.drop, c.take = c.drop + lost, math.max(least(s), c.take - lost)
    for who in pairs(s.members) do TriggerClientEvent('pd_mission:client:cashDropped', who) end
    s:broadcast()
end

--- A checkpoint keeps what is in the bags by then; a retry goes on with that.
function Cash.checkpoint(s)
    local c = s.cash
    s.cashKept = c and { rules = c.rules, take = c.take, drop = c.drop, shown = c.shown, piles = lib.table.deepclone(c.piles),
                         involved = lib.table.deepclone(c.involved), grabbed = s.cashGrabbed } or nil
end

function Cash.restart(s)
    local k = (s.checkpoint or 0) > 0 and s.cashKept or s.cashBrought
    s.cash = k and { rules = k.rules, take = k.take, drop = k.drop, shown = k.shown, piles = lib.table.deepclone(k.piles),
                     involved = lib.table.deepclone(k.involved), hitAt = {} } or nil
    s.cashGrabbed = k and k.grabbed or nil
end

--- Into a mission's second part: the crew's take comes along, and a retry there starts with it.
function Cash.nextPart(s)
    local k = s.cash
    s.cashKept = nil
    s.cashBrought = k and { rules = k.rules, take = k.take, drop = k.drop, shown = k.shown, piles = {}, involved = lib.table.deepclone(k.involved),
                            grabbed = s.cashGrabbed } or nil
    Cash.restart(s)
end

function Cash.dropped(s) return s.cash and s.cash.drop or 0 end
