-- The heists as a character plays them, Online's way: Lester offers the next one once you own an apartment with a
-- planning room, you pay its entry fee and play its setups from the board there with whoever is in the apartment,
-- then the finale; each mission pays as their payout functions say (payout.lua). Progress is per character
-- (table pd_heist_progress): which heist is on, whether its fee is paid, the setups done, completions.
--
-- Lester's offer is his phone call (their LCAU lines, through pd_phone), and so is his word after a finale.
-- Stand-ins for now: the board is a menu (client/main.lua); the
-- delays before each offer are not applied; cuts are their defaults (the leader can't change them yet).

local order = Heist.data.strands           -- in Lester's order
local NEXT_OFFER_MS = 90000                -- ours: after a finale, before Lester offers the next heist (theirs: 30 minutes and more)
local progress = {}                        -- citizenid -> { heist, paid, offered, done = { root = true }, setups = { root... }, leader = { finale root = n }, crew = { root = n } }
local runs = {}                            -- pd_mission session id -> { leader = citizenid, root, crew = { [src] = citizenid } }
local planning                             -- property id (number) -> true, for the apartments with a planning room

local function cidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData.citizenid
end

local function save(cid)
    MySQL.prepare.await('INSERT INTO pd_heist_progress (citizenid, state) VALUES (?, ?) ON DUPLICATE KEY UPDATE state = VALUES(state)',
                        { cid, json.encode(progress[cid]) })
end

local function load(cid)
    if progress[cid] then return progress[cid] end
    local raw = MySQL.scalar.await('SELECT state FROM pd_heist_progress WHERE citizenid = ?', { cid })
    local p = raw and json.decode(raw) or {}
    p.heist = p.heist or 1
    p.done, p.leader, p.crew = p.done or {}, p.leader or {}, p.crew or {}
    progress[cid] = p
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

local function ownsPlanningRoom(src)
    if not planning then
        planning = {}
        local data = json.decode(LoadResourceFile('pd_property', 'data/property.json'))
        for id, prop in pairs(data.properties) do
            local at = prop.house and prop.house.vheistplanninglocate
            if at and (at.x ~= 0 or at.y ~= 0) then planning[tonumber(id)] = true end
        end
    end
    for _, owned in ipairs(Player(src).state.pdOwned or {}) do
        if planning[owned.p] then return true end
    end
    return false
end

--- Lester's offer: once per heist, to a character who owns an apartment with a planning room.
local function offer(src)
    local cid = cidOf(src)
    if not cid then return end
    local p = load(cid)
    if p.offered == p.heist or not ownsPlanningRoom(src) then return end
    p.offered = p.heist
    save(cid)
    local strand = order[p.heist]
    TriggerClientEvent('pd_heist:client:lester', src, { name = strand.name, call = strand.callOffer, help = strand.helpAfterCall })
end

--- The leader at their own board: the instance they are in, or nil and why.
local function atOwnBoard(src)
    local cid = cidOf(src)
    local inst = cid and exports.pd_property:instanceMembers(src)
    if not inst then return nil, 'You need to be in your apartment.' end
    if inst.owner ~= cid then return nil, 'Only the owner of the apartment can plan a heist here.' end
    if not ownsPlanningRoom(src) then return nil, 'This apartment has no planning room.' end
    return inst, cid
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
    local inst, cid = atOwnBoard(src)
    if not inst then return nil, cid end
    bots = botMode(bots)
    local p = load(cid)
    local strand = order[p.heist]
    local setups, levels = {}, {}
    for _, s in ipairs(strand.setups) do levels[s.root] = s.level or 0 end
    local roots = setupsOf(p)
    for _, root in ipairs(roots) do
        -- their IS_MISSION_DEPTH_EQUAL_OR_BELOW_BOARD_DEPTH: open once every setup on a lower level is done
        local open = true
        for _, other in ipairs(roots) do
            if (levels[other] or 0) < (levels[root] or 0) and not p.done[other] then open = false end
        end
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
    local firstTime = (p.leader[strand.root] or 0) == 0
    return {
        name = strand.name, title = strand.title,
        finale = { root = strand.root, name = Heist.missions[strand.root].name, ready = finaleReady(p),
                   lineUp = lineUp(strand.root, crew, src, bots ~= 'none') },
        bots = bots,
        setups = setups, paid = p.paid == true,
        fee = firstTime and strand.feeFirstTime or strand.entryFee,
        take = Heist.missions[strand.root].cashValue,
        -- their difficulty multipliers on the take (Easy, Normal, Hard), and its bounds
        takeScale = { easy = 0.5, normal = 1.0, hard = 1.25 }, takeMin = 100000, takeMax = 1500000,
    }
end)

local DIFFICULTY = { easy = true, normal = true, hard = true }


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
    if isFinale and not finaleReady(p) then return false, 'Finish the setups first.' end
    for _, member in ipairs(inst.members) do
        if exports.pd_mission:inMission(member) then return false, 'Someone is already on a mission.' end
    end
    if not p.paid then
        local fee = (p.leader[strand.root] or 0) == 0 and strand.feeFirstTime or strand.entryFee
        if fee > 0 then
            local player = exports.qbx_core:GetPlayer(src)
            local bank, cash = player.PlayerData.money.bank or 0, player.PlayerData.money.cash or 0
            if bank + cash < fee then return false, ('You need $%d to set up this heist.'):format(fee) end
            local fromBank = math.min(bank, fee)
            if fromBank > 0 then exports.qbx_core:RemoveMoney(src, 'bank', fromBank, 'heist setup cost') end
            if fee - fromBank > 0 then exports.qbx_core:RemoveMoney(src, 'cash', fee - fromBank, 'heist setup cost') end
        end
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
    local sid, why = exports.pd_mission:start(root, crew, { difficulty = difficulty, bots = bots ~= 'none' and 'fill' or nil,
                                                                 botAuto = bots == 'auto', botSeed = botSeed(cid),
                                                                 home = { owner = inst.owner, slot = inst.slot, property = inst.property } })
    if not sid then return false, 'The mission could not start: ' .. tostring(why) end
    local botCount = bots ~= 'none' and exports.pd_mission:botCount(sid) or 0
    runs[sid] = { leader = cid, leaderSrc = src, root = root, crew = crewCids, finale = isFinale,
                  cuts = isFinale and cuts(crew, src, botCount) or nil }
    return true
end)

AddEventHandler('pd_mission:server:finished', function(result)
    local run = runs[result.sid]
    if not run then return end
    runs[result.sid] = nil
    local pass = result.phase == 'passed'
    local leaderP = load(run.leader)
    for _, member in ipairs(result.members) do
        local cid = run.crew[member.src]
        if cid and cidOf(member.src) == cid then
            local p = load(cid)
            local isLeader = cid == run.leader
            local amount
            if run.finale then
                local before = isLeader and (p.leader[run.root] or 0) or (p.crew[run.root] or 0)
                amount = Payout.finale({ root = run.root, difficulty = result.difficulty, pass = pass, cut = run.cuts[member.src] or 0,
                                         replay = before > 0, elapsedMs = result.elapsedMs })
            else
                amount = Payout.setup({ root = run.root, difficulty = result.difficulty, pass = pass, leader = isLeader,
                                        elapsedMs = result.elapsedMs })
            end
            if amount > 0 then exports.qbx_core:AddMoney(member.src, 'bank', amount, 'heist: ' .. Heist.missions[run.root].name) end
            if pass and not isLeader then
                p.crew[run.root] = (p.crew[run.root] or 0) + 1
                save(cid)
            end
            TriggerClientEvent('pd_heist:client:result', member.src, { name = Heist.missions[run.root].name, pass = pass, amount = amount,
                                                                      finale = run.finale })
        end
    end
    local finished = order[leaderP.heist]
    if pass then
        if run.finale then
            leaderP.leader[run.root] = (leaderP.leader[run.root] or 0) + 1
            leaderP.heist = leaderP.heist % #order + 1          -- the next heist; after the last, the first again
            leaderP.paid, leaderP.done, leaderP.setups, leaderP.setupsOf = false, {}, nil, nil
        else
            leaderP.done[run.root] = true
        end
        save(run.leader)
        if run.finale and GetPlayerName(run.leaderSrc) and cidOf(run.leaderSrc) == run.leader then
            -- Lester's word on the heist just done (their completion call), then, a while later, the next offer.
            local src = run.leaderSrc
            SetTimeout(10000, function()
                if GetPlayerName(src) and finished and finished.callDone then
                    TriggerClientEvent('pd_heist:client:lester', src, { call = finished.callDone, done = true })
                end
            end)
            SetTimeout(NEXT_OFFER_MS, function() offer(src) end)
        end
    end
end)

-- Lester's offer once the character is in and owns the room (checked again whenever they buy a property).
RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    SetTimeout(20000, function() if GetPlayerName(src) then offer(src) end end)
end)

AddStateBagChangeHandler('pdOwned', nil, function(bagName)
    local src = GetPlayerFromStateBagName(bagName)
    if src and src ~= 0 then SetTimeout(5000, function() if GetPlayerName(src) then offer(src) end end) end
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
    for _, id in ipairs(GetPlayers()) do
        SetTimeout(3000, function() offer(tonumber(id)) end)
    end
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
    load(cid).offered = nil
    offer(src)
    return true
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
