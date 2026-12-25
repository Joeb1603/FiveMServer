-- The hold-up, decided here. Clients only report what their player does ("I have a weapon out", "I am
-- aiming at him", "I fired near him", "I am shouting") and ask for what they want (the bag, the till);
-- the server checks who and where they are, keeps the clock and every roll, and hands out the money.
-- How it runs follows Rockstar's hold-up script (their PROCESS_STAFF_BRAIN): numbers in Rob.rules.

local R = Rob.rules
local TICK_MS = 200
local AIM_FRESH_MS = 1200       -- an "I am aiming" report counts for this long
local CLAIM_RANGE = 15.0        -- a player has to be this near the clerk's post for any report to count
local WARY_MS = 10000           -- he relaxes this long after the last drawn weapon
local MAX_SHOUT = 1.15          -- the most "shout" there can be (their rate tops out at rateMax anyway)
local UNARMED = joaat('WEAPON_UNARMED')
local LIMITS = { armed = 1000, aim = 300, shot = 250, shout = 400, dry = 500, props = 1000, masked = 300, rob = 300, order = 700 }   -- ms between reports of a kind

local succession = {}   -- citizenid -> { count, last }: stores robbed in quick succession
local lastClaim = {}    -- src -> { kind -> time of the last report }

-- ---- helpers ------------------------------------------------------------------------------------------------

local function limited(src, kind)
    local now = GetGameTimer()
    local mine = lastClaim[src]
    if not mine then
        mine = {}
        lastClaim[src] = mine
    end
    if mine[kind] and now - mine[kind] < LIMITS[kind] then return true end
    mine[kind] = now
    return false
end

--- The Qbox player behind a report, if they are alive and near enough to the post for it to count.
local function robber(src, post, range)
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return nil end
    -- The shops are in the shared world: not from inside a property's or a heist run's copy of it.
    if GetPlayerRoutingBucket(src) ~= 0 or Player(src).state.pdMission ~= nil then return nil end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 0 then return nil end
    if #(GetEntityCoords(ped) - post.def.clerk.xyz) > (range or CLAIM_RANGE) then return nil end
    return player, ped
end

local function armed(ped)
    return GetSelectedPedWeapon(ped) ~= UNARMED
end

--- He says something: which text is picked here, so everybody in the shop reads the same one (shared/lines.lua).
--- Goes out with the next publish. The same moment again straight away (a burst of shots) doesn't start a new line.
local SAME_LINE_MS = 3000
local function cue(post, name)
    local now, last = GetGameTimer(), post.line
    if last and last.what == name and now - post.lineAt < SAME_LINE_MS then return end
    post.lastText = post.lastText or {}
    local i = Rob.pickLine(post.def, name, post.lastText[name])
    post.lastText[name], post.lineAt = i, now
    post.lineCount = (post.lineCount or 0) + 1      -- never starts again: a client knows a new line by its number
    post.line = { n = post.lineCount, what = name, i = i }
end

--- How full the bag is at a point of the till scene (their rule: nothing before fillFrom, all of it from fillFull).
local function fillAt(phase)
    if phase >= R.fillFull then return 1.0 end
    if phase <= R.fillFrom then return 0.0 end
    return (phase - R.fillFrom) / (R.fillFull - R.fillFrom)
end

--- The robbery's own record of a post, made the first time something happens there.
local function begin(post, src)
    local now = GetGameTimer()
    local factor = R[post.def.kind .. 'Cash'] or 1.0    -- clothes shops hold less than a store, gun shops more
    -- A till that was emptied a moment ago has not filled up again yet (the bag and the first till by hand
    -- share one register; every other till fills up on its own clock, post.tillTaken).
    local refill = post.takenAt and math.min(1.0, (now - post.takenAt) / R.cooldownMs) or 1.0
    local rob = {
        startedAt = now, by = src, factor = factor, refill = refill,
        cash = math.floor(math.random(R.cashMin, R.cashMax) * factor * refill),   -- what the till holds
        level = Rob.level(post.id),     -- how the shop was when it began (server/memory.lua)
        real = true,    -- false while they only have their hands up (server/orders.lua)
        phase = 0.0, shout = 0.0, fill = 0.0,
        aim = {},       -- src -> time of their last "aiming at him" report
        aimSince = {},  -- src -> since when they have been aiming (server/orders.lua, Rob.aims)
        wanted = {},    -- src -> what each player who took part has had from the police: { streak, stars }
        grabs = 0,      -- handfuls taken from the till by hand
        -- ours: the shop's other tills, by hand, any time during the hold-up: key -> { state, by, grabs, last }
        tills = {}, tillCount = 0,
    }
    post.rob = rob
    Clerks.cooldown(post)
    return rob
end

-- ---- the police -------------------------------------------------------------------------------------------
-- Nobody is wanted for pointing a gun at a clerk in an empty store: the police have to hear of it first.
-- `raiseAlarm` is that moment (see tools/robbery/robrules.py for what sets it off). From then on everybody
-- who took part gets their stars, and the police set off after Rockstar's law response delay: both are
-- pd_core's to do (reportCrime, pd_core/server/crime.lua). When, how bad and for whom is decided here.

-- Who told the police, in reportCrime's words.
local TOLD_BY = { button = 'alarm', linger = 'alarm', called = 'clerk', witness = 'witness', shots = 'shots', fight = 'shots', clerk = 'clerk', left = 'clerk' }

--- The stars this robbery is worth to somebody on their `streak`-th store in a row, as things stand.
local function starsFor(post, streak)
    local rob = post.rob
    local stars = streak <= 2 and R.wantedFirst or streak >= 5 and R.wantedFifth or R.wantedThird
    if rob.loud then stars = stars + R.wantedLoud end
    if rob.killed then stars = math.max(stars, R.wantedKill) end
    if post.def.kind == 'guns' then stars = math.max(stars, R.gunsWanted) end
    return math.floor(math.min(5, stars))
end

--- Gives one player who took part the stars they are due (again, if things have got worse since).
local function sendStars(src, post)
    local rob = post.rob
    local part = rob.wanted[src]
    if not part or part.gone then return end
    local player = exports.qbx_core:GetPlayer(src)
    local ped = GetPlayerPed(src)
    if not player or ped == 0 then return end
    -- Not for somebody who died over it (they are back at the PD with a clean sheet) or is long gone.
    if GetEntityHealth(ped) <= 0 or #(GetEntityCoords(ped) - post.def.clerk.xyz) > 150.0 then
        part.gone = true
        return
    end
    if not part.streak then     -- this store counts once towards their run of stores
        local cid, now = player.PlayerData.citizenid, GetGameTimer()
        local streak = succession[cid]
        if not streak or now - streak.last > R.successionMs then streak = { count = 0 } end
        streak.count, streak.last = streak.count + 1, now
        succession[cid] = streak
        part.streak = streak.count
    end
    local stars = starsFor(post, part.streak)
    if stars > (part.stars or 0) then
        local delay = part.stars and 0 or rob.alarm.delay   -- the police are held back the first time only
        part.stars = stars
        rob.crime = exports.pd_core:reportCrime({
            id = rob.crime, kind = 'robbery', by = TOLD_BY[rob.alarm.reason], coords = post.def.clerk.xyz,
            stars = { [src] = stars }, delay = delay,
        })
    end
end

--- The police hear of the robbery. `quick`: the clerk had his finger on the button already.
local function raiseAlarm(post, reason, quick)
    local rob = post.rob
    if not rob then return end
    if not rob.alarm then
        local delay = math.random(math.floor(R.copDelayMin), math.floor(R.copDelayMax))
        if quick then delay = math.floor(delay * R.copDelayQuick) end
        -- He called them over a mask or a gun already (server/warnings.lua): those are on their way.
        local called = Rob.calledDelay(post)
        if called then delay = math.min(delay, called) end
        rob.alarm = { at = GetGameTimer(), reason = reason, delay = delay }
    end
    for src in pairs(rob.wanted) do sendStars(src, post) end
end
Rob.alarm = raiseAlarm

--- This player is taking part in the robbery: they get their stars when (or if) the police hear of it.
local function wanted(src, post)
    local rob = post.rob
    if not rob then return end
    local part = rob.wanted[src]
    if not part then
        rob.wanted[src] = {}
    elseif part.gone then       -- died over it or got away: part of it again only if they are back at it
        local ped = GetPlayerPed(src)
        if ped == 0 or GetEntityHealth(ped) <= 0 or #(GetEntityCoords(ped) - post.def.clerk.xyz) > R.leaveRange then return end
        rob.wanted[src] = { streak = part.streak }
    end
    if rob.alarm then sendStars(src, post) end
end

--- A robber died: they are out of it, before the tick can find them back at the PD and take them for one who left.
--- (The client's word: their stars are their own client's to set anyway, and the others keep theirs.)
RegisterNetEvent('pd_robbery:server:died', function()
    local src = source
    Rob.forgetWarning(src)
    for _, post in pairs(Clerks.posts) do
        local part = post.rob and post.rob.wanted[src]
        if part then part.gone = true end
    end
end)

local function deleteProp(post, name)
    local net = post.props and post.props[name]
    if not net then return end
    post.props[name] = nil
    local entity = NetworkGetEntityFromNetworkId(net)
    if entity ~= 0 and DoesEntityExist(entity) then DeleteEntity(entity) end
end

--- The till scene stops where it is (he ran, died, or was done): what is in the bag stays in the bag.
local function stopEmptying(post)
    local rob = post.rob
    rob.fill = fillAt(rob.phase)
    if rob.fill > 0 then
        post.bag = 'ready'
    else
        post.till = 'full'      -- nothing in the bag yet: the till can be emptied by hand
    end
    post.rate = nil
end
Rob.stopEmptying = stopEmptying

-- ---- state changes ------------------------------------------------------------------------------------------

--- "Empty the till": from hands up (server/orders.lua), by E.
function Rob.demand(post, src, witnesses)
    local now = GetGameTimer()
    local rob = post.rob
    rob.by = src
    Rob.aims(rob, src)
    Rob.stopReach(post)
    post.robber = src
    wanted(src, post)
    Rob.real(post)
    post.rate = R.rateMin
    post.emptyingAt = now
    cue(post, 'begin')
    Clerks.setState(post, 'emptying')
    if not rob.alarm and type(witnesses) == 'number' and witnesses > 0 then
        raiseAlarm(post, 'witness')     -- somebody else in the store saw it
    end
end

local function finishEmptying(post)
    post.rob.phase = 1.0
    post.rob.lingerAt = GetGameTimer() + R.lingerMs
    stopEmptying(post)
    cue(post, 'done')
    Clerks.setState(post, 'handsup')
    if Rob.onRegisterDone then Rob.onRegisterDone(post) end
end

--- He runs for the back room (shots in the store before he was told what to do, or he got hurt).
local function flee(post, src)
    if post.state == 'flee' or post.state == 'dead' or post.state == 'attack' then return end
    if post.state == 'standoff' then return Rob.provoked(post, src or post.robber) end     -- hurt with a gun in hand
    if not post.rob then begin(post, src) end
    Rob.real(post)
    if post.state == 'emptying' then
        stopEmptying(post)
    elseif not post.bag and not post.till then
        post.till = 'full'
    end
    post.robber = src or post.robber
    post.rob.alarmDue = GetGameTimer() + R.fleeAlarmMs      -- out of reach, he calls the police
    cue(post, 'panic')
    if Rob.onFlee then Rob.onFlee(post) end
    post.out, post.down = nil, nil
    Clerks.setState(post, 'flee')
end
Rob.flee = flee

function Clerks.onClerkGone(post)
    if post.state == 'emptying' then stopEmptying(post) end
    Rob.real(post)
    post.state, post.out, post.down, post.standoff = 'flee', nil, nil, nil
end

function Clerks.onReopen(post)
    deleteProp(post, 'bag')
    deleteProp(post, 'till')
    for _, net in pairs(post.props and post.props.tills or {}) do
        local entity = NetworkGetEntityFromNetworkId(net)
        if entity ~= 0 and DoesEntityExist(entity) then DeleteEntity(entity) end
    end
    post.rob, post.props, post.health, post.waryUntil, post.waryAt = nil, nil, nil, nil, nil
    post.drawn, post.warned, post.warning, post.called, post.reach = nil, nil, nil, nil, nil
    post.robber, post.rate, post.bag, post.till, post.line, post.arms = nil, nil, nil, nil, nil, nil
    post.scene, post.scene2, post.open, post.tills, post.out, post.down = nil, nil, nil, nil, nil, nil
    post.standoff = nil
end

AddEventHandler('pd_robbery:server:clerkDied', function(id, was)
    local post = Clerks.posts[id]
    if not post then return end
    if not post.rob then begin(post) end
    Rob.real(post)
    post.out, post.down, post.standoff = nil, nil, nil
    if was == 'emptying' then
        stopEmptying(post)
    elseif not post.bag and not post.till then
        post.till = 'full'      -- he never got round to it: the till is there for the taking
    end
    -- Whoever killed him is part of it, and it is murder now: more stars once the police hear of it.
    local rob = post.rob
    rob.killed = true
    local ped = Clerks.ped(post)
    local killer = ped and GetPedSourceOfDeath(ped) or 0
    if killer ~= 0 then
        for _, src in ipairs(GetPlayers()) do
            if GetPlayerPed(src) == killer then wanted(tonumber(src), post) end
        end
    end
    if rob.alarm then raiseAlarm(post, 'killed') end
    Clerks.publish(post)
end)

-- ---- what clients report ------------------------------------------------------------------------------------

local claims = {}

--- A weapon is out in the store: he gets wary. During a robbery it makes its holder part of it.
function claims.armed(post, src, ped)
    if not armed(ped) then              -- not seen here yet: the next report may come at once
        lastClaim[src].armed = nil
        return
    end
    if post.state == 'standoff' then
        Rob.onArmed(post, src, true)
        return Rob.standoffArmed(post, src)
    end
    post.drawn = post.drawn or {}
    post.drawn[src] = GetGameTimer()
    Rob.onArmed(post, src)      -- his countdown for it (server/warnings.lua)
    if post.state == 'idle' then
        post.robber, post.waryUntil, post.waryAt = src, GetGameTimer() + WARY_MS, GetGameTimer()
        -- On level 3 it may be their own gun next: what they say waits for a look at the face (server/warnings.lua).
        if Rob.level(post.id) < 3 then cue(post, Rob.maskedToo(post, src) and 'getout' or 'scared') end
        Clerks.setState(post, 'wary')
    elseif post.state == 'wary' then
        post.waryUntil = GetGameTimer() + WARY_MS
    elseif post.rob and post.rob.real and post.state ~= 'dead' and post.state ~= 'flee' then
        wanted(src, post)
    end
end

--- Somebody is aiming at the clerk: the hands go up (server/orders.lua). Keeps coming while they keep aiming.
--- With R.aimRobs that is the demand as well, as it was until 2026-12-25 and as in Online.
--- `witnesses` = how many bystanders the client counts in the store.
function claims.aim(post, src, ped, witnesses)
    if not armed(ped) then return end
    if post.state == 'standoff' then return Rob.provoked(post, src) end
    if post.state == 'idle' or post.state == 'wary' then
        Rob.hold(post, src, witnesses)
        if R.aimRobs == 1 and post.state == 'held' then Rob.demand(post, src, witnesses) end
    elseif post.rob and (post.state == 'held' or post.state == 'emptying' or post.state == 'handsup') then
        Rob.aims(post.rob, src)
        Rob.stopReach(post)
        if post.rob.real then wanted(src, post) end
    end
end

--- A shot in the store. `what`: bit 1 = it went off within shotRange of him, bit 2 = it was loud (no
--- silencer). `true` stands for both.
function claims.shot(post, src, ped, what)
    if not armed(ped) then return end
    local near = what == true or (type(what) == 'number' and what & 1 ~= 0)
    local loud = what == true or (type(what) == 'number' and what & 2 ~= 0)
    if post.state == 'standoff' then Rob.provoked(post, src) end
    if post.state == 'idle' or post.state == 'wary' then
        flee(post, src)                 -- shooting before he was told what to do: he runs
    end
    if post.state == 'held' then        -- hands up already: they stay where they are, and now it is serious
        Rob.real(post)
        if near and post.rob.stubborn then      -- that was what they were waiting for
            post.rob.stubborn = false
            Rob.demand(post, src)
            near = false        -- it has done its work: not "nearly there" as well
        else
            cue(post, 'begging')
            Clerks.publish(post)
        end
    end
    if post.rob then wanted(src, post) end
    if loud and post.rob then           -- a shot the street can hear: the police are called
        post.rob.loud = true
        raiseAlarm(post, 'shots')
    end
    if post.state == 'emptying' and near then
        local rob = post.rob
        rob.shout = math.min(MAX_SHOUT, rob.shout + R.shotShout)
        cue(post, 'hurry')
        Clerks.publish(post)
    end
end

--- Shouting into the mic. `level` is their shout measure (0 quiet, 1 and more loud).
function claims.shout(post, _src, _, level)
    level = tonumber(level)
    if not level or level ~= level or level <= 0 then return end
    level = math.min(MAX_SHOUT, level)
    local rob = post.rob
    if post.state == 'emptying' then
        if level > rob.shout then
            local louder = level - rob.shout > 0.3
            rob.shout = level
            if louder then
                cue(post, 'shout')
                Clerks.publish(post)        -- nothing else may go out while he is still on his way to the till
            end
        end
    end
end
Rob.claims = claims

RegisterNetEvent('pd_robbery:server:claim', function(id, kind, arg)
    local src = source
    local post = Clerks.posts[tonumber(id) or 0]
    local handler = type(kind) == 'string' and claims[kind]
    if not post or not handler or not LIMITS[kind] or limited(src, kind) then return end
    if (post.state == 'dead' and kind ~= 'shot') or not Clerks.ped(post) then return end
    local player, ped = robber(src, post)
    if not player then return end
    handler(post, src, ped, arg)
end)

--- The client simulating the clerk made the bag and the till drawer for the scene: remember them, so they
--- can be cleared away when the bag is taken or the store reopens. `scene2`: the till's own scene where its
--- counter isn't at a store's height; `plain`: no scene (no till on the map), he has reached the till.
RegisterNetEvent('pd_robbery:server:props', function(id, bagNet, tillNet, scene, scene2, plain)
    local src = source
    local post = Clerks.posts[tonumber(id) or 0]
    if not post or post.state == 'idle' or limited(src, 'props') or not robber(src, post, 60.0) then return end
    post.props = post.props or {}
    for name, net in pairs({ bag = bagNet, till = tillNet }) do
        local entity = type(net) == 'number' and NetworkGetEntityFromNetworkId(net) or 0
        if entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == 3
            and GetEntityModel(entity) == joaat(Rob.models[name])
            and #(GetEntityCoords(entity) - post.def.scene.xyz) < 4.0 then
            if post.props[name] and post.props[name] ~= net then deleteProp(post, name) end
            post.props[name] = net
        end
    end
    if post.bag == 'taken' then deleteProp(post, 'bag') end
    -- The scene (or the plain loop) has started: his clock starts (see tickPost).
    if post.state == 'emptying' and post.rob and (type(scene) == 'number' or plain == true) then post.rob.atTill = true end
    if type(scene) == 'number' and post.state == 'emptying' and post.scene ~= scene then
        post.scene = scene
        post.scene2 = type(scene2) == 'number' and scene2 or nil
        Clerks.publish(post)
    end
end)

-- What server/extras.lua shares with this file.
Rob.util = { limited = limited, robber = robber, armed = armed, cue = cue, wanted = wanted, begin = begin }

local LEFT_MS = 1000

--- The police hear of a quiet robbery when the robbers have left, when they hang about too long after the
--- register was done, or a few seconds after the clerk got away from them.
local function alarmChecks(post, now)
    local rob = post.rob
    if rob.alarm then return end
    if rob.alarmDue and now >= rob.alarmDue then return raiseAlarm(post, 'clerk') end
    if rob.lingerAt and now >= rob.lingerAt and post.state == 'handsup' then return raiseAlarm(post, 'linger') end
    for src, part in pairs(rob.wanted) do
        local ped = GetPlayerPed(src)
        if ped == 0 then
            part.gone = true
        elseif not part.gone then
            if GetEntityHealth(ped) <= 0 then
                part.gone = true                            -- died over it: nothing more to answer for
            elseif #(GetEntityCoords(ped) - post.def.clerk.xyz) > R.leaveRange then
                -- A moment later, not at once: a robber who died is back at the PD before their death is heard of.
                part.leftAt = part.leftAt or now
                if now - part.leftAt >= LEFT_MS then return raiseAlarm(post, 'left') end
            else
                part.leftAt = nil
            end
        end
    end
end

-- ---- the clock ----------------------------------------------------------------------------------------------

local TILL_WALK_MAX_MS = 10000

local function aimedAt(rob, now)
    for src, at in pairs(rob.aim) do
        if now - at <= AIM_FRESH_MS then return true, src end
    end
    return false
end
Rob.aimedAt = aimedAt
Rob.AIM_FRESH_MS = AIM_FRESH_MS

local function tickPost(post, now, dt)
    -- Hurt but alive: he runs. (Only health a client has sent: see Clerks.health.)
    local health = Clerks.health(post)
    if health then
        if post.health and health < post.health and health >= 100 then flee(post) end
        post.health = health
    end

    Rob.tickReach(post, now)
    if post.state == 'idle' or post.state == 'wary' then Rob.tickWarnings(post, now, dt) end
    if post.state == 'standoff' then return Rob.tickStandoff(post, now) end

    if post.state == 'wary' then
        -- The weapon put away: he serves again a moment later, not WARY_MS after the last time a client said a
        -- weapon was out (feedback 2026-11-17: there seemed to be a delay). The server sees the weapon itself.
        -- Anyone here who drew and still has it out keeps him wary, not only the first who did.
        local holder
        for src, at in pairs(post.drawn or {}) do
            local ped = GetPlayerPed(src)
            if now - at > WARY_MS or ped == 0 then post.drawn[src] = nil
            elseif armed(ped) and (not holder or src == post.robber) then holder = src end
        end
        if holder then
            post.unarmedAt = nil
            if holder ~= post.robber then          -- he watches whoever holds it
                post.robber = holder
                Clerks.publish(post)
            end
        else
            post.unarmedAt = post.unarmedAt or now
            if now - post.unarmedAt >= 1000 then post.waryUntil = now end
        end
        if now >= (post.waryUntil or 0) then
            post.unarmedAt = nil
            post.robber, post.drawn = nil, nil
            Clerks.setState(post, 'idle')
        end
        return
    end

    local rob = post.rob
    if not rob then return end
    alarmChecks(post, now)
    if post.state == 'held' then
        Rob.tickHeld(post, now)
        if post.state ~= 'held' then return end
    end
    if post.state == 'emptying' then
        -- Ours: outside the stores he first walks to the till (the salon's hairdresser about 5 s to the reception
        -- desk); the clock starts when the client running him starts the scene there (or the plain loop where
        -- the map has no till), or after TILL_WALK_MAX_MS whatever the clients do, so a till far from the clerk
        -- doesn't run out while he is still on his way.
        if not Rob.hasScene(post.def) and not rob.atTill then
            if now - (post.emptyingAt or now) >= TILL_WALK_MAX_MS then rob.atTill = true else return end
        end
        -- Their speed rule: base plus how loud the robbers are, a bit more while he is aimed at.
        rob.shout = math.max(0.0, rob.shout - R.shoutDecay * dt / R.shoutDecayMs)
        local rate = math.max(R.rateMin, rob.shout + R.rateBase)
        if aimedAt(rob, now) then rate = rate + R.rateAimed end
        rate = math.min(R.rateMax, rate)
        rob.phase = rob.phase + dt / ((Rob.hasScene(post.def) or post.scene) and R.sceneMs or R.simpleEmptyMs) * rate
        -- Their scene has sprung the till's drawer open (it does between 0.45 and 0.48): emptied by hand later
        -- it isn't opened again.
        if post.scene and rob.phase >= Rob.DRAWER_PHASE and not (post.open and post.open.main) then
            post.open = post.open or {}
            post.open.main = true
            Clerks.publish(post)
        end
        local shown = math.floor(rate * 20 + 0.5) / 20
        local step = math.floor(rob.phase * 10)
        if shown ~= post.rate or step ~= rob.step then
            post.rate, rob.step = shown, step
            Clerks.publish(post)
        end
        if rob.phase >= R.sceneDone then finishEmptying(post) end
    elseif Rob.onTick then
        Rob.onTick(post, now, dt)
    end
end

CreateThread(function()
    local last = GetGameTimer()
    while true do
        Wait(TICK_MS)
        local now = GetGameTimer()
        local dt = now - last
        last = now
        for _, post in pairs(Clerks.posts) do
            if post.rob and post.rob.real then Rob.remember(post) end
            if post.state == 'dead' then
                if post.rob then alarmChecks(post, now) end
            elseif post.state ~= 'idle' or post.ped then
                tickPost(post, now, dt)
            end
        end
    end
end)

-- ---- what clients ask for -----------------------------------------------------------------------------------

local function pay(src, amount, reason)
    amount = math.floor(amount)
    if amount <= 0 then return 0 end
    exports.qbx_core:AddMoney(src, 'cash', amount, reason)
    return amount
end
Rob.util.pay = pay

--- The bag on the counter: whoever picks it up gets what is in it.
lib.callback.register('pd_robbery:takeBag', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or post.bag ~= 'ready' or post.state == 'emptying' then return false end
    local player, ped = robber(src, post)
    if not player then return false end
    -- From the bag itself, as the client's prompt (1.9 m): it can land 2.6 m from the scene's point.
    local net = post.props and post.props.bag
    local bag = net and NetworkGetEntityFromNetworkId(net) or 0
    local from, range = post.def.scene.xyz, R.bagRange + 1.5
    if bag ~= 0 and DoesEntityExist(bag) then from, range = GetEntityCoords(bag), R.bagRange end
    if #(GetEntityCoords(ped) - from) > range then return false end
    post.bag = 'taken'      -- before anything can yield: nobody takes it twice
    post.takenAt = GetGameTimer()
    deleteProp(post, 'bag')
    Clerks.publish(post)
    wanted(src, post)
    return pay(src, math.min(R.cashCap * rob.factor, rob.cash * rob.fill), 'store robbery: cash bag')
end)

--- Emptying the till by hand, when the clerk can't (dead or gone) and the bag never got anything in it.
lib.callback.register('pd_robbery:tillStart', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or post.till ~= 'full' or (post.state ~= 'dead' and post.state ~= 'flee') then return false end
    local player, ped = robber(src, post)
    if not player or #(GetEntityCoords(ped) - post.def.till.xyz) > R.tillRange then return false end
    post.till = 'busy'
    rob.tillBy, rob.lastGrab = src, GetGameTimer()
    post.open = post.open or {}
    post.open.main = true       -- the robber's client springs it open as the hands go in
    Clerks.publish(post)
    wanted(src, post)
    return true
end)

--- One handful out of a till by hand (their four grabs, each a quarter of 75% of what a clerk would have
--- bagged), scaled by how far that register has filled up again since it was last emptied.
local function handful(rob, refill)
    local low = math.floor(R.cashMin * rob.factor * R.tillShare / R.tillGrabs + 0.5)
    local high = math.floor(R.cashMax * rob.factor * R.tillShare / R.tillGrabs + 0.5)
    local amount = math.min(math.random(low, high), math.floor(R.cashCap * rob.factor / R.tillGrabs))
    return math.floor(amount * (refill or 1.0))
end

lib.callback.register('pd_robbery:tillGrab', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or post.till ~= 'busy' or rob.tillBy ~= src or rob.grabs >= R.tillGrabs then return false end
    local now = GetGameTimer()
    if now - rob.lastGrab < 400 then return false end
    local player, ped = robber(src, post)
    if not player or #(GetEntityCoords(ped) - post.def.till.xyz) > R.tillRange then return false end
    rob.grabs, rob.lastGrab = rob.grabs + 1, now
    post.takenAt = now
    local amount = handful(rob, rob.refill)
    if rob.grabs >= R.tillGrabs then
        post.till, rob.tillBy = 'empty', nil
        Clerks.publish(post)
    end
    return pay(src, amount, 'store robbery: till')
end)

local function releaseTill(post, src)
    local rob = post.rob
    if not rob or post.till ~= 'busy' or rob.tillBy ~= src then return end
    rob.tillBy = nil
    post.till = rob.grabs >= R.tillGrabs and 'empty' or 'full'     -- cut short: what is left can still be taken
    Clerks.publish(post)
end

RegisterNetEvent('pd_robbery:server:tillEnd', function(id)
    local post = Clerks.posts[tonumber(id) or 0]
    if post then releaseTill(post, source) end
end)

-- ---- ours: the shop's other tills ------------------------------------------------------------------------
-- Joe, 2026-11-17: "if there are multiple tills make the second one robbable by the player"; 2026-11-28: every
-- till. Any time during a hold-up (the robbery has begun and the shop hasn't reopened) the robber can empty any
-- other till of the shop by hand, with the same scene and the same money as the clerk's till by hand, once per
-- robbery and till. The clients find the tills on the map (client/tills.lua); the server takes a till where it
-- is told it stands, inside the post's region (Rob.region) and within reach of the robber, Rob.MAX_TILLS at most.

--- The till at `pos`, if the robber can be emptying it now: returns rob, key.
local function otherTill(post, src, x, y, z)
    local rob = post.rob
    if not rob or post.state == 'idle' or post.state == 'wary' or post.state == 'held' then return nil end
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not x or not y or not z then return nil end
    local pos = vec3(x, y, z)
    if Rob.isMainTill(post.def, pos) or not Regions.contains(Rob.region(post.def), pos) then return nil end
    local player, ped = robber(src, post)
    if not player or #(GetEntityCoords(ped) - pos) > R.tillRange then return nil end
    return rob, Rob.tillKey(pos)
end

local function publishTills(post)
    local rob = post.rob
    local out = {}
    for key, till in pairs(rob and rob.tills or {}) do out[key] = till.state end
    post.tills = out
    Clerks.publish(post)
end

lib.callback.register('pd_robbery:tillsStart', function(src, id, x, y, z)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob, key = nil, nil
    if post then rob, key = otherTill(post, src, x, y, z) end
    if not rob then return false end
    local till = rob.tills[key]
    if till and till.state ~= 'full' then return false end
    if not till then
        if rob.tillCount >= Rob.MAX_TILLS then return false end
        rob.tillCount = rob.tillCount + 1
        till = { state = 'full', grabs = 0 }
        rob.tills[key] = till
    end
    till.state, till.by, till.last = 'busy', src, GetGameTimer()
    post.open = post.open or {}
    post.open[key] = true
    publishTills(post)
    wanted(src, post)
    return key
end)

lib.callback.register('pd_robbery:tillsGrab', function(src, id, key)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    local till = rob and type(key) == 'string' and rob.tills[key]
    if not till or till.state ~= 'busy' or till.by ~= src or till.grabs >= R.tillGrabs then return false end
    local now = GetGameTimer()
    if now - till.last < 400 then return false end
    local player, ped = robber(src, post)
    local x, y, z = key:match('^(-?[%d.]+):(-?[%d.]+):(-?[%d.]+)$')
    if not player or not x or #(GetEntityCoords(ped) - vec3(tonumber(x), tonumber(y), tonumber(z))) > R.tillRange then return false end
    till.grabs, till.last = till.grabs + 1, now
    -- Each till fills up again on its own clock.
    post.tillTaken = post.tillTaken or {}
    local taken = post.tillTaken[key]
    local refill = taken and math.min(1.0, (now - taken) / R.cooldownMs) or 1.0
    if till.grabs == 1 then till.refill = refill end
    post.tillTaken[key] = now
    local amount = handful(rob, till.refill or refill)
    if till.grabs >= R.tillGrabs then
        till.state, till.by = 'empty', nil
        publishTills(post)
    end
    return pay(src, amount, 'store robbery: till')
end)

RegisterNetEvent('pd_robbery:server:tillsEnd', function(id, key)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    local till = rob and type(key) == 'string' and rob.tills[key]
    if not till or till.state ~= 'busy' or till.by ~= source then return end
    till.by = nil
    till.state = till.grabs >= R.tillGrabs and 'empty' or 'full'
    publishTills(post)
end)

--- The robber's client made a scene till to stand in for a till it opens by hand (`key` 'main': the clerk's):
--- remembered, so it goes when the shop reopens.
RegisterNetEvent('pd_robbery:server:tillProp', function(id, key, net)
    local src = source
    local post = Clerks.posts[tonumber(id) or 0]
    if not post or post.state == 'idle' or limited(src, 'props') or not robber(src, post, 60.0) then return end
    local entity = type(net) == 'number' and NetworkGetEntityFromNetworkId(net) or 0
    if entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 3
        or GetEntityModel(entity) ~= joaat(Rob.models.till)
        or not Regions.contains(Rob.region(post.def), GetEntityCoords(entity)) then return end
    post.props = post.props or {}
    if key == 'main' then
        if post.props.till and post.props.till ~= net then deleteProp(post, 'till') end
        post.props.till = net
    elseif type(key) == 'string' then
        post.props.tills = post.props.tills or {}
        post.props.tills[key] = net
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    lastClaim[src] = nil
    for _, post in pairs(Clerks.posts) do
        releaseTill(post, src)
        if post.drawn then post.drawn[src] = nil end
        if post.rob then
            post.rob.aim[src] = nil
            local freed = false
            for _, till in pairs(post.rob.tills) do
                if till.by == src then
                    till.by, freed = nil, true
                    till.state = till.grabs >= R.tillGrabs and 'empty' or 'full'
                end
            end
            if freed then publishTills(post) end
        end
    end
end)

-- Console, dev only: what the server knows about a post's robbery.
RegisterCommand('pd_robbery_state', function(source, args)
    if source ~= 0 then return end
    local post = Clerks.posts[tonumber(args[1] or '')]
    if not post then return print('pd_robbery_state <post id>') end
    local rob = post.rob
    print(('[pd_robbery] post %d %s bag=%s till=%s rate=%s'):format(post.id, post.state, tostring(post.bag), tostring(post.till), tostring(post.rate)))
    if rob then
        print(('  cash=%d phase=%.2f fill=%.2f shout=%.2f grabs=%d aimed=%s'):format(rob.cash, rob.phase, rob.fill, rob.shout,
            rob.grabs, tostring(aimedAt(rob, GetGameTimer()))))
    end
end, true)

--- Dev (server-side callers only, e.g. the dev bridge): what the server knows about a post.
exports('devPost', function(id)
    local post = Clerks.posts[tonumber(id) or 0]
    if not post then return false end
    local rob, now = post.rob, GetGameTimer()
    return {
        state = post.state, bag = post.bag, till = post.till, rate = post.rate, robber = post.robber,
        alarm = rob and rob.alarm and rob.alarm.reason or nil, copDelay = rob and rob.alarm and rob.alarm.delay or nil,
        loud = rob and rob.loud or nil, stars = rob and rob.wanted or nil,
        reopenIn = post.reopenAt and math.ceil((post.reopenAt - now) / 1000) or nil,
        cash = rob and rob.cash, phase = rob and rob.phase, fill = rob and rob.fill, shout = rob and rob.shout,
        grabs = rob and rob.grabs, aimed = rob and aimedAt(rob, now) or false,
        props = post.props, scene = post.scene,
    }
end)
