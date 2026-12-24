-- The heists as a character plays them, Online's way, as a sealed game played from the games console on any
-- apartment's TV (tools/heist/PLAN.md M3): the five heists in Lester's order, each open once the one before has
-- been done as leader (the one on, and any done before, can be picked: their replays). Picking one the first time
-- has Lester's offer play at the console (their LCAU lines). You pay its entry fee and play its setups from the
-- board (drawn full screen as the console's lobby) with whoever is in the apartment, then the finale; each mission
-- pays as their payout functions say (payout.lua). Fees and pay are the heist-only balance (`cash` in the
-- character's progress), never the real world's money. Progress is per character (table pd_heist_progress):
-- which heist is on, whether its fee is paid, the setups done, completions, the balance.
-- Not applied: Rockstar's delays before each offer. Cuts are their defaults (the leader can't change them yet).

local order = Heist.data.strands           -- in Lester's order
-- the setups whose car the crew pays to put right (their iHeistVehRepairCost: the armoured Kuruma's and the Casco's)
local REPAIRED = { ['Fleeca Job - Kuruma'] = true, ['Prison Break - Station'] = true }
local progress = {}                        -- citizenid -> { heist, paid, offered, done = { root = true }, setups = { root... }, leader = { finale root = n }, crew = { root = n } }
local runs = {}                            -- pd_mission session id -> { leader = citizenid, root, crew = { [src] = citizenid } }

local function cidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData.citizenid
end

--- p: the state itself, when the player may have dropped (their cached one is gone then).
local function save(cid, p)
    MySQL.prepare.await('INSERT INTO pd_heist_progress (citizenid, state) VALUES (?, ?) ON DUPLICATE KEY UPDATE state = VALUES(state)',
                        { cid, json.encode(p or progress[cid]) })
end

local function readProgress(cid)
    local raw = MySQL.scalar.await('SELECT state FROM pd_heist_progress WHERE citizenid = ?', { cid })
    local p = raw and json.decode(raw) or {}
    p.heist = p.heist or 1
    p.done, p.leader, p.crew = p.done or {}, p.leader or {}, p.crew or {}
    p.cash = tonumber(p.cash) or 0                 -- the heist-only balance (sealed off from the real world's money)
    return p
end

local unsaved = {}                         -- citizenid -> the state the database wouldn't take yet
--- Save it, and again until the database takes it (found 2026-12-23: a run's pay and progress written once, in a fault,
--- were gone when the player left). Their state is this one meanwhile, also if they leave and come back.
local changes = {}                         -- citizenid -> how often keep was asked, for a change made during a write
local KEEP_TRIES = 360                     -- (an hour; a character deleted meanwhile is refused for good)
local function keep(cid, p)
    changes[cid] = (changes[cid] or 0) + 1
    if unsaved[cid] then unsaved[cid] = p return end
    local ok, err = pcall(save, cid, p)
    if ok then return end
    print(('^1[pd_heist] %s: not saved, trying again: %s^7'):format(cid, tostring(err)))
    unsaved[cid] = p
    CreateThread(function()
        for _ = 1, KEEP_TRIES do
            Wait(10000)
            local asked = changes[cid]
            ok = pcall(save, cid, unsaved[cid]) and changes[cid] == asked
            if ok then break end
        end
        unsaved[cid] = nil
        print(('[pd_heist] %s: %s'):format(cid, ok and 'saved after all' or 'given up, never saved'))
    end)
end

local loading = {}                         -- citizenid -> a promise: one read at a time, or the later one took the place of the first
local function load(cid)
    if not progress[cid] then progress[cid] = unsaved[cid] end
    if progress[cid] then return progress[cid] end
    if loading[cid] then
        Citizen.Await(loading[cid])
        if progress[cid] then return progress[cid] end
    end
    local wait = promise.new()
    loading[cid] = wait
    local ok, p = pcall(readProgress, cid)
    if ok then progress[cid] = p end
    loading[cid] = nil
    wait:resolve(true)
    if not ok then error(p, 0) end
    return p
end

--- Their board plays one of each variant group at random (Choose_Prep_Mission_Variations_To_Play_From_Downloaded_
--- Data): chosen once per go at a heist, kept until its finale is passed.
local function setupsOf(p)
    if p.setups and p.setupsOf == p.heist then return p.setups end
    local strand, groups, list = order[p.heist], {}, {}
    for _, setup in ipairs(strand.setups) do
        if setup.variant and setup.variant >= 0 then
            local g = groups[setup.variant]
            if not g then
                g = { at = #list + 1, roots = {} }
                groups[setup.variant] = g
                list[g.at] = false
            end
            g.roots[#g.roots + 1] = setup.root
        else
            list[#list + 1] = setup.root
        end
    end
    for _, g in pairs(groups) do list[g.at] = g.roots[math.random(#g.roots)] end
    p.setups, p.setupsOf = list, p.heist
    return list
end

local function finaleReady(p)
    for _, root in ipairs(setupsOf(p)) do
        if not p.done[root] then return false end
    end
    return true
end

--- Is a setup open: every setup on a lower level done (their IS_MISSION_DEPTH_EQUAL_OR_BELOW_BOARD_DEPTH)?
local function setupOpen(p, root)
    local levels = {}
    for _, s in ipairs(order[p.heist].setups) do levels[s.root] = s.level or 0 end
    for _, other in ipairs(setupsOf(p)) do
        if (levels[other] or 0) < (levels[root] or 0) and not p.done[other] then return false end
    end
    return true
end

--- What it costs to start heist `n`. Ours: the first heist is free to a player who can't pay for any that is open to
--- them (every switch costs a fee again, and with too little left there was no way to earn more alone).
local function feeOf(p, n)
    local strand = order[n]
    local fee = (p.leader[strand.root] or 0) == 0 and strand.feeFirstTime or strand.entryFee
    if n ~= 1 or fee <= p.cash then return fee end
    for k, s in ipairs(order) do
        local other = (p.leader[s.root] or 0) == 0 and s.feeFirstTime or s.entryFee
        if (k == 1 or (p.leader[order[k - 1].root] or 0) > 0) and other <= p.cash then return fee end
    end
    return 0
end

--- Is heist `n` open to this character? The first always; another once the one before it has been done as
--- leader (Online's order, Lester offering each in turn); the one on now always.
local function unlocked(p, n)
    if not order[n] then return false end
    return n == 1 or n == p.heist or (p.leader[order[n - 1].root] or 0) > 0
end

--- The apartment the player is in and its owner (the crew is whoever is in it): inst, ownerSrc, ownerCid, isOwner;
--- or nil and why.
local function apartmentOf(src)
    local cid = cidOf(src)
    local inst = cid and exports.pd_property:instanceMembers(src)
    if not inst then return nil, 'You need to be in an apartment.' end
    local owner = exports.qbx_core:GetPlayerByCitizenId(inst.owner)
    local ownerSrc = owner and owner.PlayerData.source
    if not ownerSrc then return nil, 'The owner of this apartment is not here.' end
    return inst, ownerSrc, inst.owner, inst.owner == cid
end

--- The leader at their own console: the instance they are in, or nil and why.
local function atOwnBoard(src)
    local inst, why, ownerCid, isOwner = apartmentOf(src)
    if not inst then return nil, why end
    if not isOwner then return nil, 'Only the owner of the apartment can plan a heist here.' end
    return inst, ownerCid
end

--- Their default cuts: two players 60 / 40, otherwise 15 each for the crew and the rest to the leader (at most 70).
--- A bot takes the least cut (15), which is paid to nobody (as story mode's crew; PLAN.md "Bots").
local function cuts(crew, leader, bots)
    local out, n = {}, #crew + (bots or 0)
    local pair = n == 2 and (bots or 0) == 0
    for _, src in ipairs(crew) do
        if src ~= leader then out[src] = pair and 40 or 15 end
    end
    out[leader] = pair and 60 or math.min(70, 100 - 15 * (n - 1))
    return out
end

--- pd_mission's file of a mission (its description, its teams' role names and crew sizes), cached.
local missionFiles = {}
local function missionFile(root)
    if missionFiles[root] == nil then
        local raw = LoadResourceFile('pd_mission', ('data/missions/%s.json'):format(root))
        missionFiles[root] = raw and json.decode(raw) or false
    end
    return missionFiles[root] or nil
end

--- The finale's crew as it would launch: players in turn on the teams (passing over a full one, as pd_mission
--- does), then a bot in every place left when bots are on; each with their role and cut.
--- The seed of a leader's bots (pd_mission's botSeed): the same crew faces on the board and on the run.
local function botSeed(cid) return GetHashKey(tostring(cid)) end

--- The board's Bots setting: 'fill' (bots play the empty roles), 'auto' (the same, simulated where no player is
--- near: pd_mission's botAuto) or 'none'. (Older clients sent true / false.)
local BOT_MODES = { fill = true, auto = true, none = true }
local function botMode(v)
    if v == true then return 'fill' end
    if v == false or v == nil then return 'none' end
    return BOT_MODES[v] and v or 'fill'
end

local function lineUp(root, crew, leader, bots)
    local m = missionFile(root)
    local per = m and m.players and m.players.perTeam or { #crew }
    local teams = m and m.teamCount or 1
    local onTeam, nextTeam, out = {}, 0, {}
    for _, src in ipairs(crew) do
        local team = 0
        for _ = 1, teams do
            local t = nextTeam
            nextTeam = (nextTeam + 1) % teams
            if (onTeam[t] or 0) < math.max(per[t + 1] or 1, 1) then team = t break end
        end
        onTeam[team] = (onTeam[team] or 0) + 1
        out[#out + 1] = { src = src, name = GetPlayerName(src), team = team, leader = src == leader }
    end
    local botCount = 0
    if bots then
        for t = 0, teams - 1 do
            for _ = (onTeam[t] or 0) + 1, math.max(per[t + 1] or 1, 1) do
                botCount = botCount + 1
                local made = exports.pd_mission:botPreview(botSeed(cidOf(leader)), botCount)
                out[#out + 1] = { bot = true, name = made.name, look = made.look, team = t }
            end
        end
    end
    local cut = cuts(crew, leader, botCount)
    local roles = m and m.roles or {}
    local weak = exports.pd_mission:botWeakSpots(root) or {}
    local total = {}
    for _, member in ipairs(out) do total[member.team] = (total[member.team] or 0) + 1 end
    for _, member in ipairs(out) do
        member.cut = member.bot and 15 or cut[member.src] or 0
        -- their GET_ROLE_INFO_FOR_PLAYER: the plural name when the team has more than one
        member.role = roles[member.team * 2 + ((total[member.team] or 0) > 1 and 2 or 1)] or ''
        -- what a bot can't do yet in this role (the board warns of it): { fly, protect } or nil
        if member.bot and weak[member.team + 1] then member.weak = weak[member.team + 1] end
    end
    return out
end

lib.callback.register('pd_heist:board', function(src, bots)
    local inst, ownerSrc, cid, isOwner = apartmentOf(src)        -- (a guest sees the owner's board, read-only)
    if not inst then return nil, ownerSrc end
    if not isOwner then src = ownerSrc end
    bots = botMode(bots)
    local p = load(cid)
    local strand = order[p.heist]
    local setups, levels = {}, {}
    for _, s in ipairs(strand.setups) do levels[s.root] = s.level or 0 end
    local roots = setupsOf(p)
    for _, root in ipairs(roots) do
        local open = setupOpen(p, root)
        local file = missionFile(root)
        setups[#setups + 1] = { root = root, name = Heist.missions[root].name, done = p.done[root] == true, level = levels[root] or 0,
                                available = open, description = file and file.description or '' }
    end
    local crew = { src }
    for _, member in ipairs(inst.members) do
        if member ~= src then crew[#crew + 1] = member end
    end
    -- per setup, the bots' roles there that have something bots can't do yet (the board warns on its row)
    if bots ~= 'none' then
        for _, setup in ipairs(setups) do
            for _, member in ipairs(lineUp(setup.root, crew, src, true)) do
                if member.weak then
                    setup.botWeak = setup.botWeak or {}
                    setup.botWeak[#setup.botWeak + 1] = { role = member.role, weak = member.weak }
                end
            end
        end
    end
    return {
        name = strand.name, title = strand.title,
        finale = { root = strand.root, name = Heist.missions[strand.root].name, ready = finaleReady(p),
                   lineUp = lineUp(strand.root, crew, src, bots ~= 'none') },
        bots = bots,
        setups = setups, paid = p.paid == true, cash = p.cash, guest = not isOwner or nil,
        fee = feeOf(p, p.heist),
        take = Heist.missions[strand.root].cashValue,
        -- their difficulty multipliers on the take (Easy, Normal, Hard), and its bounds
        takeScale = { easy = 0.5, normal = 1.0, hard = 1.25 }, takeMin = 100000, takeMax = 1500000,
    }
end)

local DIFFICULTY = { easy = true, normal = true, hard = true }


--- Has this player done the mission before, as leader or as crew? (`done` is only the heist now on: a heist led to its
--- end took its setups too.)
local function hasDone(p, root)
    if (p.leader[root] or 0) > 0 or (p.crew[root] or 0) > 0 or p.done[root] or p.played and p.played[root] then return true end
    for _, strand in ipairs(order) do
        for _, setup in ipairs(strand.setups) do
            if setup.root == root then return (p.leader[strand.root] or 0) > 0 and (setup.variant or -1) < 0 end
        end
    end
    return false
end

lib.callback.register('pd_heist:launch', function(src, root, difficulty, bots)
    local inst, cid = atOwnBoard(src)
    if not inst then return false, cid end
    bots = botMode(bots)
    if not DIFFICULTY[difficulty] then return false, 'Pick a difficulty.' end
    local p = load(cid)
    local strand = order[p.heist]
    local isFinale = root == strand.root
    local isSetup = false
    for _, setup in ipairs(setupsOf(p)) do
        if setup == root then isSetup = true end
    end
    if not isFinale and not isSetup then return false, 'That mission is not on the board.' end
    if isSetup and p.done[root] then return false, 'That setup is done.' end
    if isSetup and not setupOpen(p, root) then return false, 'Do the setups before it first.' end
    local places, file = 0, missionFile(root)
    for t = 1, file and file.teamCount or 1 do places = places + math.max(file and file.players and file.players.perTeam[t] or 1, 1) end
    if #inst.members > places then
        return false, ('This one is for %d. There are %d of you in the apartment.'):format(places, #inst.members)
    end
    if isFinale and not finaleReady(p) then return false, 'Finish the setups first.' end
    for _, member in ipairs(inst.members) do
        if exports.pd_mission:inMission(member) then return false, 'Someone is already on a mission.' end
    end
    local fee
    if not p.paid then                              -- (from the heist-only balance, never the real world's money)
        fee = feeOf(p, p.heist)
        if fee > p.cash then return false, ('You need $%d of heist money to set up this heist.'):format(fee) end
        p.cash = p.cash - fee
        p.paid = true
        save(cid)
    end
    local crew, crewCids = {}, {}
    crew[1] = src                                   -- the leader first: team 0, and pd_mission's leader
    for _, member in ipairs(inst.members) do
        if member ~= src then crew[#crew + 1] = member end
    end
    for _, member in ipairs(crew) do
        crewCids[member] = cidOf(member)
        exports.pd_property:handOff(member)
    end
    -- (home: everyone comes back into this apartment when they leave the run, tools/heist/PLAN.md M3 H2)
    local home = { owner = inst.owner, slot = inst.slot, property = inst.property }
    -- (who has done this one before: the trip skip is only for them)
    local before = {}
    for _, member in ipairs(crew) do
        local ok, theirs = pcall(load, crewCids[member])
        before[member] = ok and hasDone(theirs, root) or nil
    end
    local called, sid, why = pcall(function() return exports.pd_mission:start(root, crew, { difficulty = difficulty, bots = bots ~= 'none' and 'fill' or nil,
                                                                 played = p.leader[strand.root] or 0, before = before,
                                                                 botAuto = bots == 'auto', botSeed = botSeed(cid),
                                                                 home = home, wall = isFinale and 'finale' or 'prep' }) end)
    if not called or not sid then
        -- Nobody goes: back into the apartment, all of them, and the fee back.
        if not called then print(('^1[pd_heist] launch: %s^7'):format(tostring(sid))) end
        for _, member in ipairs(crew) do
            if GetPlayerName(member) and not exports.pd_mission:inMission(member) then exports.pd_property:returnFromRun(member, home) end
        end
        if fee then
            p.cash, p.paid = p.cash + fee, false
            save(cid, p)
        end
        return false, called and 'The mission could not start: ' .. tostring(why) or 'The mission could not start. Try again.'
    end
    local botCount = bots ~= 'none' and exports.pd_mission:botCount(sid) or 0
    runs[sid] = { leader = cid, leaderSrc = src, root = root, crew = crewCids, finale = isFinale,
                  cuts = isFinale and cuts(crew, src, botCount) or nil }
    -- What each of them stands to get, for a retry's title card (the leader of a setup gets nothing: no line).
    local takes = {}
    for _, member in ipairs(crew) do
        local ok, theirs = pcall(load, crewCids[member])
        if isFinale then
            local times = ok and (member == src and theirs.leader[root] or member ~= src and theirs.crew[root]) or 0
            takes[member] = Payout.finale({ root = root, difficulty = difficulty, pass = true, cut = runs[sid].cuts[member] or 0, replay = times > 0 })
        elseif member ~= src then
            takes[member] = Payout.setup({ root = root, difficulty = difficulty, pass = true })
        end
    end
    exports.pd_mission:setTakes(sid, takes)
    return true
end)

AddEventHandler('pd_mission:server:finished', function(result)
    local run = runs[result.sid]
    if not run then return end
    runs[result.sid] = nil
    local pass = result.phase == 'passed'
    -- Each read and save by itself: one that fails must not take the others' pay, or the leader's progress, with it.
    local function read(cid)
        for _ = 1, 3 do
            local ok, p = pcall(load, cid)
            if ok then return p end
            print(('^1[pd_heist] %s: not read: %s^7'):format(cid, tostring(p)))
            Wait(1000)
        end
    end
    local leaderP = read(run.leader)
    local before = {}                                    -- (whether each had done it before, for the replay's pay)
    for _, member in ipairs(result.members) do
        local cid = run.crew[member.src]
        local p = cid and read(cid)
        if p then before[cid] = cid == run.leader and (p.leader[run.root] or 0) or (p.crew[run.root] or 0) end
    end
    -- The leader's progress first. The heist is the one that was played: they may have picked another since.
    local n
    for k, strand in ipairs(order) do
        if strand.root == run.root then n = k end
        for _, setup in ipairs(strand.setups) do if setup.root == run.root then n = k end end
    end
    local finished = n and order[n]
    if pass and leaderP then
        if run.finale then
            leaderP.leader[run.root] = (leaderP.leader[run.root] or 0) + 1
            if leaderP.heist == n then
                leaderP.heist = n % #order + 1                 -- the next heist; after the last, the first again
                leaderP.paid, leaderP.done, leaderP.setups, leaderP.setupsOf = false, {}, nil, nil
            end
        else
            leaderP.played = leaderP.played or {}
            leaderP.played[run.root] = (leaderP.played[run.root] or 0) + 1
            if leaderP.heist == n then leaderP.done[run.root] = true end
        end
        keep(run.leader, leaderP)
    end
    for _, member in ipairs(result.members) do
        local cid = run.crew[member.src]
        local now = cidOf(member.src)
        local p = cid and (now == cid or not now) and read(cid)        -- (now nil: just dropped; it is still theirs)
        if p then
            local isLeader = cid == run.leader
            local amount, shown
            if run.finale then
                amount, shown = Payout.finale({ root = run.root, difficulty = result.difficulty, pass = pass, cut = run.cuts[member.src] or 0,
                                         replay = (before[cid] or 0) > 0, tripSkip = result.tripSkip[member.src], dropped = result.dropped, elapsedMs = result.elapsedMs })
            else
                amount = Payout.setup({ root = run.root, difficulty = result.difficulty, pass = pass, leader = isLeader,
                                        tripSkip = result.tripSkip[member.src], elapsedMs = result.elapsedMs,
                                        repair = REPAIRED[Heist.missions[run.root].name] and result.repair or 0 })
            end
            local elite = run.finale and pass and result.elite or nil
            if elite and elite.done then amount = amount + elite.reward end
            if amount > 0 then p.cash = p.cash + amount end         -- (the heist-only balance)
            if pass and not isLeader then p.crew[run.root] = (p.crew[run.root] or 0) + 1 end
            if amount > 0 or (pass and not isLeader) then keep(cid, p) end
            TriggerClientEvent('pd_heist:client:result', member.src, { name = Heist.missions[run.root].name, pass = pass, amount = amount,
                                                                      finale = run.finale, cash = p.cash, elite = elite, leader = isLeader,
                                                                      medals = result.medals,
                                                                      take = pass and shown and { most = shown.maximumTake, actual = shown.actualTake,
                                                                                                  cut = run.cuts[member.src] or 0, mine = shown.myTake } or nil })
        else
            exports.pd_mission:noWall(member.src)
        end
    end
    if pass then
        if run.finale and GetPlayerName(run.leaderSrc) and cidOf(run.leaderSrc) == run.leader then
            -- Lester's word on the heist just done (their completion call), back in the apartment. The next heist's
            -- offer comes when it is first picked at the console.
            local src = run.leaderSrc
            CreateThread(function()
                for _ = 1, 240 do                                  -- (the results screen first)
                    if not GetPlayerName(src) or not exports.pd_mission:inMission(src) then break end
                    Wait(1000)
                end
                Wait(10000)
                if GetPlayerName(src) and finished and finished.callDone then
                    TriggerClientEvent('pd_heist:client:lester', src, { call = finished.callDone, done = true })
                end
            end)
        end
    end
end)

AddEventHandler('playerDropped', function()
    local cid = cidOf(source)
    if cid then progress[cid] = nil end
end)

MySQL.ready(function()
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS pd_heist_progress (
        citizenid VARCHAR(50) NOT NULL PRIMARY KEY,
        state LONGTEXT NOT NULL,
        CONSTRAINT fk_pd_heist_progress FOREIGN KEY (citizenid) REFERENCES players (citizenid) ON DELETE CASCADE ON UPDATE CASCADE
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])    -- the players table's collation, or the key is refused
end)

-- ---- the games console (client/console.lua) --------------------------------------------------------------------

--- What the console lists: the five heists with whether each is open, on, or done as leader, and the balance.
--- A guest gets the owner's name only (the owner picks and launches; a guest sees the board read-only).
lib.callback.register('pd_heist:console', function(src)
    local inst, ownerSrc, cid, isOwner = apartmentOf(src)
    if not inst then return nil, ownerSrc end
    if not isOwner then return { guest = true, owner = GetPlayerName(ownerSrc) } end
    local p = load(cid)
    local heists = {}
    for n, strand in ipairs(order) do
        heists[n] = { name = strand.name, open = unlocked(p, n), on = n == p.heist, led = p.leader[strand.root] or 0 }
    end
    local on = order[p.heist]
    local setups = {}
    for _, root in ipairs(setupsOf(p)) do setups[#setups + 1] = { root = root, name = Heist.missions[root].name, done = p.done[root] == true } end
    return { cash = p.cash, heist = p.heist, heists = heists, paid = p.paid == true,
             fee = feeOf(p, p.heist),
             setups = setups, finale = { root = on.root, name = Heist.missions[on.root].name, ready = finaleReady(p) } }
end)

--- The owner picks heist `n`: the one on stays as it is; another open one becomes the one on, from the start (their
--- replay: its fee to pay again, its setups to play again). The first time a heist is picked, Lester's offer plays.
--- sure: they were told what they lose (the fee paid and the setups done) and picked it again.
lib.callback.register('pd_heist:pick', function(src, n, sure)
    local inst, cid = atOwnBoard(src)
    if not inst then return false, cid end
    n = tonumber(n)
    local p = load(cid)
    if not n or not unlocked(p, n) then return false, 'That heist is not open yet.' end
    if n ~= p.heist then
        if (p.paid or next(p.done)) and not sure then return false, nil, true end
        p.heist, p.paid, p.done, p.setups, p.setupsOf = n, false, {}, nil, nil
    end
    local call
    if p.offered ~= n then
        p.offered = n
        call = order[n].callOffer
    end
    save(cid)
    return true, call
end)

-- ---- dev hooks --------------------------------------------------------------------------------------------------

exports('devProgress', function(src) local cid = cidOf(src) return cid and load(cid) end)

--- Dev: put the character at heist `n` (1-5) with these setups done ('all', or a list of roots), the fee paid
--- (or, with `unpaid`, still to pay).
--- Dev: Lester offers the character's heist again (his call), or, with `done`, calls about the heist `done` (1-5).
exports('devOffer', function(src, done)
    local cid = cidOf(src)
    if not cid then return false end
    if done then
        if not order[done] then return false end
        TriggerClientEvent('pd_heist:client:lester', src, { call = order[done].callDone, done = true })
        return true
    end
    local p = load(cid)
    p.offered = nil
    save(cid)
    return true                                     -- (the offer plays when the heist is next picked at the console)
end)

--- Dev: set the character's heist-only balance.
exports('devCash', function(src, amount)
    local cid = cidOf(src)
    if not cid then return false end
    local p = load(cid)
    p.cash = tonumber(amount) or 0
    save(cid)
    return p.cash
end)

exports('devSet', function(src, n, done, unpaid)
    local cid = cidOf(src)
    if not cid or not order[n] then return false end
    local p = load(cid)
    p.heist, p.paid, p.done, p.setups, p.setupsOf, p.offered = n, not unpaid, {}, nil, nil, n
    for _, root in ipairs(done == 'all' and setupsOf(p) or done or {}) do p.done[root] = true end
    save(cid)
    return p
end)
