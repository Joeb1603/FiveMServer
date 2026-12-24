-- Crowd control: the hostages of the Fleeca bank and the Pacific Standard, as Rockstar's crowd_control.sch and the
-- PROCESS_CROWD_CONTROL_MINIGAME of FM_Mission_Controller_Main.sch. Everybody in the bank has a state (cowering,
-- flinching, being beaten, making a move for the alarm, a phone or a gun), the crowd as a whole has a fear from 0 to 100
-- that the crew's threats keep up, and it is lost when the fear runs out, too many are killed or knocked out, the crew
-- has hit them six times, or one of them gets through. The server keeps all of that; each player's game says what its
-- player does to whom, and the game that owns a hostage plays its animations (client/crowd.lua). Losing it fails the
-- Fleeca job; at the Pacific Standard it calls the police and the job goes on.
-- Differences: their host is one of the players, so its checks run at the frame rate (here ten times a second), and
-- bots threaten too (Crowd.wants, server/bots.lua): one aims at whoever fears least and now and then fires near them.

Crowd = {}

local L = Mission.LOGIC
-- What a hostage feels, the least first (CROWD_CONTROL_THREAT_TYPE): the greatest of them counts.
local T = { NONE = 0, NEAR = 1, SHOUT = 2, NEIGHBOUR = 3, SHOUT_CLOSE = 4, AIMED = 5, BEATING = 6, SHOOTING = 7, KILLED = 8,
            PROJECTILE = 9, STICKY = 10, SHOT_CLOSE = 11 }
local STEP_MS = 100
local HITS = 6                              -- the crew's, over the whole crowd
local HITS_EACH = 2                         -- before one is knocked out by the next
local HITS_A_DEATH = 3
local FULL_CROWD = 10                       -- FMMC_MAX_CROWD_PEDS: a smaller crowd's fear moves faster
local BREAKOUT = 25.0                       -- under this someone may make a move
local REPORT_MS = 2500                      -- a player's report is good for
local ALARM_A = 0                           -- the first cashier

local BANKS = {
    fleeca = { deaths = 0, knockouts = nil, intro = 5500, fails = true, at = vec3(-2962.81, 482.29, 14.71),
               heroes = {},                 -- (their cashier has the action but no animation for it, so never tries)
               voices = { [0] = 'BWM1', [2] = 'HWM1', [3] = 'HWF1' },
               scene = { { id = 0, name = 'MPH_TUT_MCS1', handle = 'Cashier', event = 'GET_HYPE' } } },
    ornate = { deaths = 1, knockouts = 2, intro = 9300, fails = false, at = vec3(251.0, 218.5, 105.29),
               heroes = { [0] = 'alarm', [3] = 'gun', [4] = 'phone', [5] = 'phone', [8] = 'gun' },
               voices = { [0] = 'BWM1', [1] = 'BWM2', [2] = 'HWM2', [3] = 'HBM1', [4] = 'HWF1', [5] = 'HWM2', [6] = 'HBF1', [7] = 'HWF2',
                          [8] = 'HWM1', [9] = 'HWF1' },
               scene = { { id = 0, name = 'MPH_PAC_FIN_MCS2', section = 1, handle = 'Bank_Teller_02', event = 'GET_HYPE1' },
                         { id = 1, name = 'MPH_PAC_FIN_MCS2', section = 2, handle = 'Bank_Teller_01', event = 'GET_HYPE2' } } },
}

-- ---- what they say ---------------------------------------------------------------------------------------------

-- The game's own files of what each voice says (its text block OBHFAU, read in the running game): C first panic, RE hardly
-- afraid, SC afraid, RS threatened, SF somebody else is beaten, HK somebody is killed, SN a shot near, SA a shot at them,
-- AL and GO the alarm, GP / DPA / PA the cashier at the alarm, DP / PA / CC the phone, DG / GA the gun.
local LINES = {
    BWM1 = { C = 'CHAA', RE = 'CRAA', SC = 'CMAA', RS = 'CJAA', SF = 'CKAA', HK = 'CLAA', SN = 'CIAA', SA = 'HEAA', AL = 'CQAA', GP = 'CNAA', DPA = 'COAA', PA = 'CPAA' },
    BWM2 = { C = 'CSAA', RE = 'DBAA', SC = 'CXAA', RS = 'CUAA', SF = 'CVAA', HK = 'CWAA', SN = 'CTAA', AL = 'DAAA', GP = 'DCAA', DPA = 'CYAA', PA = 'CZAA' },
    HWM1 = { RE = 'FAAA', SC = 'EVAA', RS = 'ESAA', SF = 'ETAA', HK = 'EUAA', SN = 'ERAA', SA = 'HCAA', AL = 'EYAA', DG = 'EWAA', GA = 'EXAA' },
    HWM2 = { C = 'FBAA', RE = 'FMAA', SC = 'FGAA', RS = 'FDAA', SF = 'FEAA', HK = 'FFAA', SN = 'FCAA', SA = 'HAAA', AL = 'FLAA', PA = 'FIAA', DP = 'FHAA', CC = 'FJAA', SS = 'FKAA' },
    HBM1 = { C = 'DLAA', RE = 'DVAA', SC = 'DQAA', RS = 'DNAA', SF = 'DOAA', HK = 'DPAA', SN = 'DMAA', AL = 'DUAA', DG = 'DRAA', GA = 'DSAA' },
    HWF1 = { C = 'DWAA', RE = 'EHAA', SC = 'EBAA', RS = 'DYAA', SF = 'DZAA', HK = 'EAAA', SN = 'DXAA', SA = 'GPAA', AL = 'EGAA', PA = 'EDAA', DP = 'ECAA', CC = 'EEAA', SS = 'EFAA' },
    HWF2 = { RE = 'EPAA', SC = 'ENAA', RS = 'EKAA', SF = 'ELAA', HK = 'EMAA', SN = 'EJAA', SA = 'GSAA', GO = 'GTAA' },
    HBF1 = { C = 'DDAA', RE = 'DKAA', SC = 'DIAA', RS = 'DFAA', SF = 'DGAA', HK = 'DHAA', SA = 'GVAA', GO = 'GXAA' },
}

-- The game's damage noises (AUD_DAMAGE_REASON).
local PANIC, PANIC_SHORT, SHOCKED, TERROR, COWER, WHIMPER = 3, 4, 6, 7, 25, 26

local function between(a, b, step) return a + math.random(0, (b - a) // step) * step end

-- Each: which goes before which, whether it cuts in, the screams that can stand in for it, and which clock it is on.
local SAY = {
    RE = { rank = 1, pain = { WHIMPER, COWER }, clock = 'ambient' },
    SC = { rank = 2, pain = { WHIMPER, COWER }, clock = 'ambient' },
    near = { rank = 3, pain = { PANIC_SHORT } },
    AL = { rank = 4, pain = { WHIMPER, COWER }, clock = 'ambient' },
    RS = { rank = 5, pain = { SHOCKED, PANIC }, clock = 'low' },
    SF = { rank = 6, pain = { PANIC }, clock = 'other' },
    HK = { rank = 7, pain = { SHOCKED }, clock = 'other' },
    SN = { rank = 8, pain = { SHOCKED }, clock = 'medium' },
    SA = { rank = 9, pain = { TERROR }, clock = 'high', chance = 0.3 },
    GO = { rank = 10, pain = { WHIMPER, COWER }, critical = true },
    GP = { rank = 11, critical = true }, DPA = { rank = 12, critical = true }, PA = { rank = 13, critical = true },
    DG = { rank = 14, critical = true }, GA = { rank = 15, critical = true }, DP = { rank = 17, critical = true },
    CC = { rank = 19, critical = true }, C = { rank = 21, pain = { SHOCKED, PANIC }, clock = 'low' },
}
local CLOCKS = {
    high = { function() return between(500, 1000, 100) end, function() return between(1000, 2000, 500) end },
    medium = { function() return between(1000, 3000, 500) end, function() return between(3000, 4000, 500) end },
    low = { function() return between(2000, 4000, 500) end, function() return between(5000, 7000, 500) end },
    other = { function() return between(2000, 4000, 500) end, function() return between(5000, 7000, 500) end },
    ambient = { function() return between(5000, 10000, 1000) end, function() return between(12000, 17000, 1000) end },
}
local AMBIENT_AT_ONCE, SCREAMS_AT_ONCE = 1, 3
local LINE_MS, SCREAM_MS = 3000, 1200       -- how long one is taken to be heard (the server can't hear it end)

--- A hostage has something to say; what comes of it is settled once a step (speak).
local function say(p, what, scream)
    if p.want and SAY[p.want].rank >= SAY[what].rank and not scream then return end
    p.want, p.scream = what, scream == true
end

local function speak(s, c, now)
    local asked, lines, screams = {}, 0, 0
    for i, p in pairs(c.peds) do
        if p.speaking and now >= p.speaking.till then p.speaking = nil end
        if p.speaking then
            if p.speaking.scream then screams = screams + 1 else lines = lines + 1 end
        end
        if p.want and not p.dead and not p.out then asked[#asked + 1] = { i = i, p = p, d = SAY[p.want], order = math.random() } end
    end
    table.sort(asked, function(a, b)
        if a.d.rank ~= b.d.rank then return a.d.rank > b.d.rank end
        return a.order < b.order
    end)
    local out = {}
    for _, a in ipairs(asked) do
        local p, d, what = a.p, a.d, a.p.want
        local cut = d.critical or p.scream
        if (cut or now >= (p.sayAt or 0)) and (not p.speaking or cut and d.rank > p.speaking.rank) then
            local file = LINES[p.voice] and LINES[p.voice][what]
            local free = d.critical or lines < AMBIENT_AT_ONCE and now >= (c.clocks[d.clock] or 0) and now >= (p.clocks[d.clock] or 0)
            if file and not p.scream and free and (not d.chance or math.random() <= d.chance) then
                lines = lines + 1
                p.speaking = { till = now + LINE_MS, rank = d.rank }
                if d.clock then c.clocks[d.clock], p.clocks[d.clock] = now + CLOCKS[d.clock][1](), now + CLOCKS[d.clock][2]() end
                out[#out + 1] = { a.i, 'OBHF_' .. file, (p.voice:sub(1, 1) == 'B' and 'BANK' or 'HOSTAGE') .. p.voice:sub(2) }
            elseif d.pain and (screams < SCREAMS_AT_ONCE or what == 'C' or p.scream) then
                screams = screams + 1
                p.speaking = { till = now + SCREAM_MS, rank = d.rank, scream = true }
                out[#out + 1] = { a.i, d.pain[math.random(#d.pain)] }
            end
            p.sayAt = now + between(1000, 2000, 250)
        end
    end
    for _, p in pairs(c.peds) do p.want, p.scream = nil, nil end
    if #out > 0 then
        for _, src in ipairs(s:memberList()) do TriggerClientEvent('pd_mission:client:crowdSay', src, s.id, out) end
    end
end

-- ---- the crowd -------------------------------------------------------------------------------------------------

local function dataOf(s) return s.mission.crowd end

--- The crowd's rule is over for its team.
local function ruleOver(s, c) return (s.rule[c.team] or 0) > c.rule end

--- The first cashier can't reach for the alarm (their CCDATA_Restricted: the Pacific Standard's, behind the gate until
--- it is burnt open).
local function restricted(s, c, p)
    return c.bankName == 'ornate' and p.id == ALARM_A and c.gate ~= nil and (s.rule[c.gate[1]] or 0) <= c.gate[2]
end

--- The fear stands still on a rule that says so (ciBS_RULE2_DISABLE_CROWD_FEAR).
local function calm(s, c)
    for _, x in ipairs(c.calm or {}) do
        if s.rule[x[1]] == x[2] then return true end
    end
    return false
end

local function set(c, p, state, how)
    if p.state == state and p.how == how then return end
    p.state, p.how, p.since, p.n, p.through = state, how, GetGameTimer(), p.n + 1, nil
    c.dirty = true
end

local function begin(s)
    local d = dataOf(s)
    local bank = BANKS[d.bank]
    local c = { bank = bank, bankName = d.bank, team = d.team, rule = d.rule, calm = d.calm, gate = d.gate, fear = 0.0, hits = HITS, peds = {},
                clocks = {}, reports = {}, dirty = true, at = GetGameTimer(), shown = -1 }
    for i, pd in ipairs(s.mission.peds) do
        if pd.crowd then
            c.peds[i - 1] = { id = pd.crowd, voice = bank.voices[pd.crowd], hero = bank.heroes[pd.crowd], state = 'before', since = GetGameTimer(), n = 1,
                              threat = 0, felt = 0, direct = 1.0, shout = 1.0, hits = HITS_EACH, most = HITS_EACH, tries = 0, clocks = {} }
        end
    end
    s.crowd = c
    s:log('crowd control: %s', d.bank)
end

--- Is one of the hostages still to be controlled, and made? (Theirs starts with the first player near them, on whatever
--- rule before theirs.)
local function due(s)
    local d = dataOf(s)
    if not d or s.phase ~= 'running' or (s.rule[d.team] or 0) > d.rule then return false end
    for i, pd in ipairs(s.mission.peds) do
        if pd.crowd and s:entity('peds', i - 1) then return true end
    end
    return false
end

function Crowd.restart(s) s.crowd = nil end

--- One that counts: not dead, nor knocked out for good.
local function living(s, _, i, p) return not p.dead and not p.out and s:entity('peds', i) ~= nil end

--- Something has set it off: everybody goes down on the floor.
local function start(s, c, why)
    if c.active then return end
    c.active, c.fear, c.started, c.dirty = true, 100.0, GetGameTimer(), true
    for _, p in pairs(c.peds) do
        if p.state == 'before' then set(c, p, 'intro') end
        p.sayAt = GetGameTimer() + between(0, 500, 50)
    end
    s:log('crowd control: under way (%s)', why)
end

local function fail(s, c, reason, i, wait)
    if c.lost then return end
    local over = c.bankName == 'ornate' and ruleOver(s, c)
    if over or s.phase ~= 'running' then return end
    c.lost, c.dirty = { reason = reason, i = i, at = GetGameTimer() + (wait or 0) }, true
    s:log('crowd control: lost (%s%s)', reason, i and (', ped %d'):format(i) or '')
end

--- What a player's game says: what its player does to each of them (`threats`, index -> T), how hard the gun hits, and
--- whether what they do sets the crowd off.
function Crowd.report(s, src, threats, damage, hostile)
    local c = s.crowd
    if not c or type(threats) ~= 'table' then return end
    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - c.bank.at) > 60.0 then return end
    local list, n = {}, 0
    for k, v in pairs(threats) do
        local i = tonumber(k)
        n = n + 1
        if n > FULL_CROWD then break end
        if i and c.peds[i] and math.type(v) == 'integer' and v >= T.NONE and v <= T.SHOT_CLOSE and v ~= T.BEATING and v ~= T.KILLED and v ~= T.NEIGHBOUR then
            list[i] = v
        end
    end
    c.reports[src] = { at = GetGameTimer(), list = list, damage = type(damage) == 'number' and damage == damage and damage or 26.0 }
    if hostile == true and not c.active then start(s, c, ('player %d'):format(src)) end
end

--- A player hits one of them (client/crowd.lua: near enough, with a gun that will do).
function Crowd.beat(s, src, i, joint, react)
    local c = s.crowd
    local p = c and math.type(i) == 'integer' and c.peds[i]
    local e = p and s:entity('peds', i)
    if not e or p.dead or p.out or p.state == 'combat' or c.lost then return end
    local ped, now = GetPlayerPed(src), GetGameTimer()
    if ped == 0 or #(GetEntityCoords(ped) - GetEntityCoords(e)) > 3.0 or now - (c.beatAt and c.beatAt[src] or 0) < 500 then return end
    c.beatAt = c.beatAt or {}
    c.beatAt[src] = now
    start(s, c, ('player %d hit one'):format(src))
    c.hits = math.max(0, c.hits - 1)
    c.beaten = { i = i, till = now + 2500 }
    p.by, p.joint = src, joint == true
    if p.hits > 0 then
        local how = p.state ~= 'beaten' and 'intro' or react == 'react_b' and 'react_b' or 'react_a'
        p.hits = p.hits - 1
        p.state = 'beaten!'                                    -- (a second one plays again even if it is the same)
        set(c, p, 'beaten', how)
    else
        p.out, p.diedAt = true, now
        set(c, p, 'out')
        s:log('crowd control: ped %d is knocked out', i)
    end
    p.quietAt = nil
    Crowd.send(s)
end

--- The game that owns a hostage: the clip of its state is through, or something has hurt it.
function Crowd.step(s, src, i, n, what)
    local c = s.crowd
    local p = c and math.type(i) == 'integer' and c.peds[i]
    local e = p and s:entity('peds', i)
    if not e or NetworkGetEntityOwner(e) ~= src then return end
    if what == 'hurt' then
        p.hurt = true
        if not c.active then start(s, c, ('ped %d was hurt'):format(i)) end
    elseif n == p.n then
        p.through = true
    end
end

--- Whoever is making a move and can still be stopped, or nil.
local function tryer(c)
    for _, p in pairs(c.peds) do
        if p.state == 'reach' then return p end
    end
end

--- Can this one make a move at all (their IS_CROWD_CONTROL_PED_A_VALID_HERO)?
local function willing(s, c, i, p)
    return p.hero and p.hero ~= 'done' and living(s, c, i, p) and not p.hurt and not restricted(s, c, p)
end

--- Someone makes a move once the fear is under BREAKOUT and nothing threatens them. Who: the Pacific Standard's first
--- cashier whenever it can, and one of the others at a time, picked 7 to 14 s after the last one was stopped (however
--- great the fear is then) out of those who have tried the fewest times.
local function heroes(s, c, now)
    if c.lost or ruleOver(s, c) and c.bankName == 'ornate' then c.next = nil return end
    local picked = c.next and c.peds[c.next]
    if picked and not willing(s, c, c.next, picked) and picked.state ~= 'reach' and picked.state ~= 'pass' and picked.state ~= 'combat' then c.next = nil end
    if not c.next then
        c.pickAt = c.pickAt or now + math.random(7, 14) * 1000
        if now >= c.pickAt then
            local list, fewest = {}, nil
            for i, p in pairs(c.peds) do
                if p.id ~= ALARM_A and willing(s, c, i, p) then
                    if not fewest or p.tries < fewest then list, fewest = {}, p.tries end
                    if p.tries == fewest then list[#list + 1] = i end
                end
            end
            if #list > 0 then c.next, c.pickAt = list[math.random(#list)], nil end
        end
    end
    if c.fear >= BREAKOUT then return end
    for i, p in pairs(c.peds) do
        if (p.id == ALARM_A or i == c.next) and p.state == 'cower' and p.felt == T.NONE and willing(s, c, i, p) and (p.how == nil or now - p.since > 500) then
            set(c, p, 'reach')
        end
    end
end

local START_LINE = { alarm = 'GP', phone = 'DP', gun = 'DG' }
local CAUGHT_LINE = { alarm = 'DPA', phone = 'PA', gun = 'GA' }

--- What it feels now, after what stays with it (their "fear overrides"): a shot a second more, something thrown six,
--- after which it minds sticky bombs no more; and somebody who only stands there stops counting after five.
local function feel(p, threat, now)
    if threat == T.STICKY and p.noSticky then threat = T.NONE end
    if threat >= p.threat or now - (p.threatAt or 0) > 1000 then p.threat, p.threatAt = threat, now end
    local t = p.threat
    if t == T.SHOOTING or t == T.SHOT_CLOSE then p.shotAt = now end
    if (t == T.PROJECTILE or t == T.STICKY) and not p.thrownAt then p.thrownAt = now end
    p.nearSince = t == T.NEAR and (p.nearSince or now) or nil
    if t < T.SHOOTING and p.shotAt and now - p.shotAt < 1000 then t = T.SHOOTING end
    if p.thrownAt then
        if now - p.thrownAt < 6000 then
            if t < T.PROJECTILE then t = T.PROJECTILE end
        else
            if t == T.STICKY then p.noSticky, t = true, T.NONE end
            if t ~= T.PROJECTILE then p.thrownAt = nil end
        end
    end
    if t == T.NEAR and now - p.nearSince > 5000 then t = T.NONE end
    if t ~= T.NONE then p.threatenedAt = now end
    p.felt = t
end

local SAID = { [T.NEAR] = 'SC', [T.NEIGHBOUR] = 'SF', [T.KILLED] = 'HK', [T.AIMED] = 'RS', [T.PROJECTILE] = 'RS', [T.STICKY] = 'RS', [T.SHOUT_CLOSE] = 'RS',
               [T.SHOUT] = 'RS', [T.SHOOTING] = 'SN', [T.SHOT_CLOSE] = 'SA' }

local function live(s, c, i, p, now)
    local t = p.felt
    if p.hurt and p.state ~= 'hurt' and p.state ~= 'out' and p.state ~= 'combat' then return set(c, p, 'hurt') end
    if p.state == 'before' then
        return
    elseif p.state == 'intro' then
        say(p, 'C', not c.screamed)
        if p.through or now - p.since > c.bank.intro then set(c, p, 'cower', 'first') end
    elseif p.state == 'cower' then
        if t == T.AIMED then p.aimedAt = p.aimedAt or now + between(250, 500, 50) else p.aimedAt = nil end
        if t ~= T.NONE and (t ~= T.AIMED or now >= p.aimedAt) then
            say(p, t == T.SHOT_CLOSE and 'SA' or t == T.SHOOTING and 'SN' or t >= T.AIMED and 'RS' or 'near', true)
            set(c, p, 'flinch', t == T.SHOT_CLOSE and 'fire' or 'calm')
        end
    elseif p.state == 'flinch' then
        local shot = t == T.SHOT_CLOSE
        if shot and p.how ~= 'fire' then
            say(p, 'SA', true)
            set(c, p, 'flinch', 'fire')
        elseif not shot and p.how == 'fire' and now - p.since >= 1000 then
            set(c, p, 'flinch', 'calm')
        elseif now - (p.threatenedAt or 0) > 5000 and now - (p.shotAt or 0) > 8000 then
            p.aimedAt = nil
            set(c, p, 'cower')
        end
    elseif p.state == 'beaten' then
        if t == T.NONE and p.through then
            p.quietAt = p.quietAt or now
            if now - p.quietAt > 3000 then
                p.most = math.max(1, p.most - 1)               -- (the next round it takes one hit less)
                p.hits = p.most
                p.threatenedAt = now
                set(c, p, 'flinch', 'beaten')
            end
        else
            p.quietAt = nil
        end
    elseif p.state == 'reach' then
        if not p.told then
            p.told = true
            say(p, START_LINE[p.hero])
        end
        if t ~= T.NONE then
            say(p, t == T.SHOT_CLOSE and 'SA' or CAUGHT_LINE[p.hero], t == T.SHOT_CLOSE)
            p.told, p.tries, p.threatenedAt = nil, p.tries + 1, now
            if c.peds[c.next] == p then c.next = nil end
            return set(c, p, 'cower', 'caught')
        end
        if p.through or now - p.since > 14000 then
            -- (from here nothing stops it)
            p.told = nil
            if p.hero == 'gun' then return set(c, p, 'combat') end
            say(p, p.hero == 'alarm' and 'PA' or 'CC')
            if p.hero == 'phone' then return set(c, p, 'pass') end
            p.hero = 'done'
            set(c, p, 'cower', 'done')
            return fail(s, c, 'hero_alarm', i)
        end
    elseif p.state == 'pass' then
        if p.through or now - p.since > 14000 then
            p.hero = 'done'
            set(c, p, 'cower', 'done')
            return fail(s, c, 'hero_phone', i, 5000)
        end
    elseif p.state == 'combat' and not p.armed and (p.through or now - p.since > 6000) then
        p.armed, c.dirty = true, true                          -- (once it is up with the gun, killing it is the crew's loss too)
    end
    if p.state == 'cower' or p.state == 'flinch' or p.state == 'beaten' then
        local low = c.fear < 40.0 and p.state == 'cower' and now - (c.started or now) > 20000
        if c.alarm and not c.alarmSaid and LINES[p.voice].GO then c.alarmSaid = true say(p, 'GO')
        elseif t ~= T.NONE and SAID[t] then say(p, SAID[t])
        else say(p, low and (c.alarm and math.random() < 0.5 and 'AL' or 'RE') or 'SC') end
    end
end

-- How much each counts towards the fear, a second.
local WEIGHT = { [T.NEAR] = 0.25, [T.SHOUT] = 0.25, [T.NEIGHBOUR] = 1.5, [T.SHOUT_CLOSE] = 10.0, [T.AIMED] = 10.0, [T.BEATING] = 5.0, [T.SHOOTING] = 1.0,
                 [T.KILLED] = 4.0, [T.PROJECTILE] = 5.0, [T.STICKY] = 1.0 }

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

--- The fear after `dt` seconds. The same gun at the same head works less and less; the others take up what one has lost.
local function fear(s, c, now, dt)
    if calm(s, c) then c.openAt = nil return end
    if c.bankName == 'fleeca' then c.openAt = c.openAt or now end
    local n, direct, shout = 0, 0.0, 0.0
    for i, p in pairs(c.peds) do
        if living(s, c, i, p) then n, direct, shout = n + 1, direct + p.direct, shout + p.shout end
    end
    if n == 0 then return end
    local lackDirect, lackShout = math.max(0.5 * n - direct, 0.0), math.max(0.5 * n - shout, 0.0)
    local count, takersDirect, takersShout = {}, 0, 0
    for i, p in pairs(c.peds) do
        if living(s, c, i, p) and p.state ~= 'before' and p.state ~= 'intro' and p.state ~= 'combat' and not restricted(s, c, p) then
            local t = p.felt
            if p.state == 'flinch' then t = math.max(t, T.NEAR)
            elseif p.state == 'beaten' then t = math.max(t, T.BEATING)
            elseif p.state == 'reach' or p.state == 'pass' then t = T.NONE end
            count[p] = t
            if t ~= T.AIMED and t ~= T.SHOT_CLOSE then takersDirect = takersDirect + 1 end
            if t ~= T.SHOUT_CLOSE then takersShout = takersShout + 1 end
        end
    end
    local delta = 0.0
    for p, t in pairs(count) do
        local still = now - (p.shotAt or 0) < 8000 or now - (p.threatenedAt or 0) < 5000
        if t == T.AIMED then p.direct = p.direct - 0.15 * dt
        elseif t == T.SHOT_CLOSE then p.direct = p.direct - 0.2 * dt
        else p.direct = p.direct + (still and 0.0 or 0.1 * dt) + lackDirect / takersDirect end
        if t == T.SHOUT_CLOSE then p.shout = p.shout - 0.15 * dt
        else p.shout = p.shout + (still and 0.0 or 0.1 * dt) + lackShout / takersShout end
        p.direct, p.shout = clamp(p.direct, 0.0, 1.0), clamp(p.shout, 0.0, 1.0)
        local x = -1.0
        if t ~= T.NONE then
            local weight = t == T.SHOT_CLOSE and 5.0 + 5.0 * clamp(((p.damage or 26.0) - 26.0) / 14.0, 0.0, 1.0) or WEIGHT[t]
            x = p.direct * p.shout * weight
        end
        if p.state == 'reach' or p.state == 'pass' then x = x * (t == T.NONE and 0.85 or 0.5) end
        delta = delta + x * FULL_CROWD / n
    end
    if delta < 0.0 and c.openAt and now - c.openAt < 5000 then return end
    local range = 100.0 - BREAKOUT
    if delta > 0.0 then
        delta = delta * (8.0 - 7.0 * clamp(c.fear / range, 0.0, 1.0))
    else
        delta = delta * (0.5 + 3.5 * clamp((c.fear - BREAKOUT) / range, 0.0, 1.0))
    end
    c.fear = clamp(c.fear + delta * dt, 0.0, 100.0)
end

--- What decides it (their PROCESS_CROWD_CONTROL_MINIGAME_STATE).
local function judge(s, c, now)
    if c.lost then return end
    local dead, out, last = 0, 0, nil
    for i, p in pairs(c.peds) do
        if p.dead and p.armed then return fail(s, c, 'hero_gun', i, 5000) end
        if p.dead then dead, last = dead + 1, i elseif p.out then out = out + 1 end
    end
    c.dead = dead
    if dead > c.bank.deaths then return fail(s, c, dead > 1 and 'killed_many' or 'killed', last, 2000) end
    if c.bank.knockouts and out > c.bank.knockouts then return fail(s, c, 'knocked_out', nil, 3000) end
    if c.hits <= 0 then return fail(s, c, 'hits', nil, 3000) end
    if c.fear <= 0.0 and not calm(s, c) and not ruleOver(s, c) then
        c.emptyAt = c.emptyAt or now
        if now - c.emptyAt >= 2000 then return fail(s, c, 'fear') end
    else
        c.emptyAt = nil
    end
end

-- ---- after it is lost ------------------------------------------------------------------------------------------

local ENDING_MS = 30000                     -- the longest it waits for everybody to have seen the cashier hit the alarm

local WHY = { killed = 'LDEADCCPED', killed_many = 'LDEADCCPEDS' }

local function settle(s, c)
    c.lost.done = true
    c.alarm = true
    if c.bank.fails then
        s:log('crowd control: the run fails')
        return Rules.fail(s, c.team, WHY[c.lost.reason] or 'LCCALARMPED')
    end
    s.nooseCalled = true
    s.nextPick = 1                              -- (the getaway with the NOOSE in it: the hostages' iNextMissionToPlayFail)
    for i in pairs(c.peds) do
        local o = s.obj.peds[i]
        for t = 0, s.mission.teamCount - 1 do
            local pri, logic = Mission.current(o and o.data.chain[t + 1], o and o.cursor[t])
            if pri and logic == L.CROWD_CONTROL then o.cursor[t] = (o.cursor[t] or 1) + 1 end
        end
    end
    s:log('crowd control: the police are called')
    if not Rules.recalculate(s) then s:broadcast() end
end

local function ending(s, c, now)
    local x = c.lost
    if x.done or now < x.at then return end
    if not x.asked then
        x.asked, x.wait = now, {}
        local scene
        if x.reason ~= 'hero_phone' then
            for _, sc in ipairs(c.bank.scene) do
                for i, p in pairs(c.peds) do
                    if not scene and p.id == sc.id and living(s, c, i, p) then
                        scene = { name = sc.name, section = sc.section, handle = sc.handle, event = sc.event, ped = i }
                    end
                end
            end
        end
        for src, m in pairs(s.members) do
            if not m.watch then x.wait[src] = true end
        end
        c.dirty = true
        for _, src in ipairs(s:memberList()) do TriggerClientEvent('pd_mission:client:crowdLost', src, s.id, scene or false) end
    end
    for src in pairs(x.wait) do
        if s.members[src] and now - x.asked < ENDING_MS then return end
    end
    settle(s, c)
end

--- A player has seen it (or isn't there to see it), or it has begun and the job goes on meanwhile.
function Crowd.seen(s, src, begun)
    local c = s.crowd
    local x = c and c.lost
    if not x or not x.wait or begun and c.bank.fails then return end
    x.wait[src] = nil
end

--- The alarm rings (the cashier's hand is on it: theirs is the cutscene's own event).
function Crowd.ring(s)
    local c = s.crowd
    if c and c.lost and c.lost.asked and not c.alarm then c.alarm, c.dirty = true, true end
end

-- ---- the step --------------------------------------------------------------------------------------------------

function Crowd.send(s, src)
    local c = s.crowd
    if not c then return end
    local peds = {}
    for i, p in pairs(c.peds) do
        peds[tostring(i)] = { id = p.id, st = p.state, how = p.how, n = p.n, act = p.hero ~= 'done' and p.hero or nil, hits = p.hits, by = p.by, joint = p.joint, look = p.look, armed = p.armed }
    end
    local out = { on = true, bank = c.bankName, bar = math.floor(c.fear + 0.5), active = c.active == true, hits = c.hits, dead = math.min(c.dead or 0, c.bank.deaths),
                  over = c.lost ~= nil or ruleOver(s, c), alarm = c.alarm == true, peds = peds, attempt = s.attempt or 1 }
    c.dirty, c.shown = false, out.bar
    for _, to in ipairs(src and { src } or s:memberList()) do TriggerClientEvent('pd_mission:client:crowd', to, s.id, out) end
end

local function threatOf(s, c, i, p, now)
    local best, who = T.NONE, nil
    for src, r in pairs(c.reports) do
        if not s.members[src] or now - r.at > REPORT_MS then c.reports[src] = nil
        elseif (r.list[i] or 0) > best then best, who, p.damage = r.list[i], src, r.damage end
    end
    for _, x in ipairs(c.byBots or {}) do
        local t = x.i == i and (x.shot and T.SHOT_CLOSE or T.AIMED) or x.near[i] and T.NEAR or T.NONE
        if t > best then best, who, p.damage = t, x.id, 32.0 end
    end
    if best < T.KILLED and c.diedAt and now - c.diedAt < 3000 then best = T.KILLED end
    if best < T.NEIGHBOUR and c.beaten and now < c.beaten.till and c.beaten.i ~= i then
        local a, b = s:entity('peds', i), s:entity('peds', c.beaten.i)
        if a and b and #(GetEntityCoords(a) - GetEntityCoords(b)) < 5.0 then best = T.NEIGHBOUR end
    end
    p.look = who
    return best
end

local function step(s, now)
    if not s.crowd then
        if due(s) then begin(s) Crowd.send(s) end
        return
    end
    local c = s.crowd
    local dt = math.min(0.5, (now - (c.stepAt or now)) / 1000.0)
    c.stepAt = now
    for i, p in pairs(c.peds) do
        if not p.dead and s.spawned.peds[i] and Rules.gone(s, 'peds', i) then
            p.dead, c.diedAt, c.dirty = true, now, true
            c.hits = math.max(0, c.hits - HITS_A_DEATH)
            if p.state ~= 'combat' then start(s, c, 'one was killed') end
            s:log('crowd control: ped %d is dead', i)
        end
    end
    if not c.active and c.byBots and #c.byBots > 0 then start(s, c, ('bot %d'):format(c.byBots[1].id)) end
    if c.active then
        for i, p in pairs(c.peds) do
            if not p.dead and not p.out and s:entity('peds', i) then
                feel(p, threatOf(s, c, i, p, now), now)
                live(s, c, i, p, now)
            end
        end
        c.screamed = true
        fear(s, c, now, dt)
        heroes(s, c, now)
        judge(s, c, now)
        speak(s, c, now)
    end
    if c.lost then
        ending(s, c, now)
        if s.crowd ~= c or s.phase ~= 'running' then return end
    end
    if c.dirty or math.abs(c.fear - c.shown) >= 1.0 and now - (c.sentAt or 0) >= 250 then
        c.sentAt = now
        Crowd.send(s)
    end
end

CreateThread(function()
    while true do
        Wait(STEP_MS)
        for id, s in pairs(Sessions) do
            if type(id) == 'number' and s.mission and s.mission.crowd and s.phase == 'running' and not s:holding() then
                local ok, err = pcall(step, s, GetGameTimer())
                if not ok then print(('[pd_mission] #%d crowd error: %s'):format(id, err)) end
            end
        end
    end
end)

-- ---- bots ------------------------------------------------------------------------------------------------------

local TURN_MS = 3000                        -- one bot at one hostage
local BOT_RANGE = 7.0

--- Whom a bot is to hold its gun on: whoever makes a move, else the living hostage the gun works on best that no other
--- bot has, for TURN_MS. And whether to fire near them: when the fear runs low.
function Crowd.wants(s, b, list)
    local c, now = s.crowd, GetGameTimer()
    if not c then return nil end
    local x = b.crowd
    local held = x and c.peds[x.i]
    if held and not held.dead and not held.out and now - x.at < TURN_MS and not (tryer(c) and tryer(c) ~= held) then return x end
    local best, score
    for _, i in ipairs(list) do
        local p = c.peds[i]
        if p and not p.dead and not p.out then
            local v = p.direct
            if p.state == 'reach' or p.state == 'pass' then v = v + 10.0 end
            for _, other in pairs(s.bots or {}) do
                if other ~= b and other.crowd and other.crowd.i == i and now - other.crowd.at < TURN_MS then v = v - 2.0 end
            end
            local e = s:entity('peds', i)
            if e and b.ped and DoesEntityExist(b.ped) then v = v - #(GetEntityCoords(b.ped) - GetEntityCoords(e)) / 40.0 end
            if not score or v > score then best, score = i, v end
        end
    end
    if not best then return nil end
    b.crowd = { i = best, at = now, shot = c.active and c.fear < 55.0 and now - (c.botShot or 0) > 4000 or nil }
    if b.crowd.shot then c.botShot = now end
    return b.crowd
end

--- What the bots do to the crowd, from where they stand (server/bots.lua, every tick).
function Crowd.bots(s, list)
    local c = s.crowd
    if not c then return end
    c.byBots = {}
    local now = GetGameTimer()
    for _, b in ipairs(list) do
        local x = b.crowd
        local e = x and s:entity('peds', x.i)
        if e and #(GetEntityCoords(b.ped) - GetEntityCoords(e)) < BOT_RANGE then
            x.there = x.there or now
            local near = {}
            for i in pairs(c.peds) do
                local o = s:entity('peds', i)
                if o and #(GetEntityCoords(b.ped) - GetEntityCoords(o)) < 2.0 then near[i] = true end
            end
            if now - x.there > 700 then
                c.byBots[#c.byBots + 1] = { id = b.id, i = x.i, near = near, shot = x.shot and now - x.there < 2200 }
            end
        end
    end
end

function Crowd.dev(s)
    local c = s.crowd
    if not c then return nil end
    local peds = {}
    for i, p in pairs(c.peds) do
        peds[tostring(i)] = { id = p.id, state = p.state, how = p.how, felt = p.felt, direct = p.direct, shout = p.shout, hits = p.hits, tries = p.tries, dead = p.dead, out = p.out, hero = p.hero, hurt = p.hurt }
    end
    return { fear = c.fear, active = c.active, hits = c.hits, lost = c.lost and c.lost.reason, done = c.lost and c.lost.done, alarm = c.alarm, calm = calm(s, c), peds = peds,
             bots = c.byBots and #c.byBots }
end

--- Dev: the fear at a value.
function Crowd.devFear(s, value)
    if s.crowd then s.crowd.fear = value + 0.0 end
end
