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
local LIMITS = { armed = 1000, aim = 300, shot = 250, shout = 400, dry = 500, props = 1000 }   -- ms between reports of a kind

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
    local meta = player.PlayerData.metadata
    if meta.isdead or meta.inlaststand then return nil end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 0 then return nil end
    if #(GetEntityCoords(ped) - post.def.clerk.xyz) > (range or CLAIM_RANGE) then return nil end
    return player, ped
end

local function armed(ped)
    return GetSelectedPedWeapon(ped) ~= UNARMED
end

--- A counter going up tells the client simulating the clerk to say a line (client/holdup.lua).
local function cue(post, name)
    post.cue = post.cue or {}
    post.cue[name] = (post.cue[name] or 0) + 1
end

--- How full the bag is at a point of the till scene (their rule: nothing before fillFrom, all of it from fillFull).
local function fillAt(phase)
    if phase >= R.fillFull then return 1.0 end
    if phase <= R.fillFrom then return 0.0 end
    return (phase - R.fillFrom) / (R.fillFull - R.fillFrom)
end

--- The robbery's own record of a post, made the first time something happens there.
local function begin(post, src)
    local factor = R[post.def.kind .. 'Cash'] or 1.0    -- clothes shops hold less than a store, gun shops more
    local rob = {
        startedAt = GetGameTimer(), by = src, factor = factor,
        cash = math.floor(math.random(R.cashMin, R.cashMax) * factor),   -- what the till holds
        phase = 0.0, shout = 0.0, fill = 0.0,
        aim = {},       -- src -> time of their last "aiming at him" report
        wanted = {},    -- src -> true once they got their stars for this robbery
        grabs = 0,      -- handfuls taken from the till by hand
    }
    post.rob = rob
    Clerks.cooldown(post)
    return rob
end

--- Wanted stars for taking part in this robbery, once per player: more for stores robbed in quick succession.
local function wanted(src, post)
    local rob = post.rob
    if not rob or rob.wanted[src] then return end
    rob.wanted[src] = true
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return end
    local cid, now = player.PlayerData.citizenid, GetGameTimer()
    local streak = succession[cid]
    if not streak or now - streak.last > R.successionMs then streak = { count = 0 } end
    streak.count, streak.last = streak.count + 1, now
    succession[cid] = streak
    local stars = streak.count <= 2 and R.wantedFirst or streak.count >= 5 and R.wantedFifth or R.wantedThird
    if post.def.kind == 'guns' then stars = math.max(stars, R.gunsWanted) end
    TriggerClientEvent('pd_robbery:client:wanted', src, math.floor(stars))
end

--- How many stores this player robbed in a row before this one (for the clerk's attack roll).
function Rob.streakBefore(src)
    local player = exports.qbx_core:GetPlayer(src)
    local streak = player and succession[player.PlayerData.citizenid]
    if not streak or GetGameTimer() - streak.last > R.successionMs then return 0 end
    return math.max(0, streak.count - 1)
end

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

local function startHoldUp(post, src)
    local rob = post.rob or begin(post, src)
    rob.by, rob.aim[src] = src, GetGameTimer()
    post.robber = src
    if Rob.onHoldUp and Rob.onHoldUp(post, src) then    -- he fights instead of giving in
        wanted(src, post)
        return
    end
    post.rate = R.rateMin
    cue(post, 'begin')
    Clerks.setState(post, 'emptying')
    wanted(src, post)
    TriggerEvent('police:server:policeAlert', ('Store robbery in progress: %s'):format(Rob.name(post.def)), nil, src)
end

local function finishEmptying(post)
    post.rob.phase = 1.0
    stopEmptying(post)
    cue(post, 'done')
    Clerks.setState(post, 'handsup')
    if Rob.onRegisterDone then Rob.onRegisterDone(post) end
end

--- He runs for the back room (shots in the store before he was told what to do, or he got hurt).
local function flee(post, src)
    if post.state == 'flee' or post.state == 'dead' or post.state == 'attack' then return end
    if not post.rob then begin(post, src) end
    if post.state == 'emptying' then
        stopEmptying(post)
    elseif not post.bag and not post.till then
        post.till = 'full'
    end
    post.robber = src or post.robber
    cue(post, 'panic')
    if Rob.onFlee then Rob.onFlee(post) end
    Clerks.setState(post, 'flee')
end
Rob.flee = flee

function Clerks.onClerkGone(post)
    if post.state == 'emptying' then stopEmptying(post) end
    post.state = 'flee'
end

function Clerks.onReopen(post)
    deleteProp(post, 'bag')
    deleteProp(post, 'till')
    post.rob, post.props, post.health, post.waryUntil = nil, nil, nil, nil
    post.robber, post.rate, post.bag, post.till, post.cue, post.arms = nil, nil, nil, nil, nil, nil
    post.scene, post.act = nil, nil
end

AddEventHandler('pd_robbery:server:clerkDied', function(id, was)
    local post = Clerks.posts[id]
    if not post then return end
    if not post.rob then begin(post) end
    if was == 'emptying' then
        stopEmptying(post)
    elseif not post.bag and not post.till then
        post.till = 'full'      -- he never got round to it: the till is there for the taking
    end
    -- Whoever killed him is wanted for it.
    local ped = Clerks.ped(post)
    local killer = ped and GetPedSourceOfDeath(ped) or 0
    if killer ~= 0 then
        for _, src in ipairs(GetPlayers()) do
            if GetPlayerPed(src) == killer then
                TriggerClientEvent('pd_robbery:client:wanted', tonumber(src), math.floor(R.wantedKill))
            end
        end
    end
    Clerks.publish(post)
end)

-- ---- what clients report ------------------------------------------------------------------------------------

local claims = {}

--- A weapon is out in the store: he gets wary. During a robbery it makes its holder part of it.
function claims.armed(post, src, ped)
    if not armed(ped) then return end
    if post.state == 'idle' then
        post.robber, post.waryUntil = src, GetGameTimer() + WARY_MS
        cue(post, 'scared')
        Clerks.setState(post, 'wary')
    elseif post.state == 'wary' then
        post.waryUntil = GetGameTimer() + WARY_MS
    elseif post.rob and post.state ~= 'dead' and post.state ~= 'flee' then
        wanted(src, post)
    end
end

--- Somebody is aiming at him: that is the demand. Keeps coming while they keep aiming.
function claims.aim(post, src, ped)
    if not armed(ped) then return end
    if post.state == 'idle' or post.state == 'wary' then
        startHoldUp(post, src)
    elseif post.rob and (post.state == 'emptying' or post.state == 'handsup') then
        post.rob.aim[src] = GetGameTimer()
        wanted(src, post)
    end
end

--- A shot in the store. `near` = it went off within shotRange of him.
function claims.shot(post, src, ped, near)
    if not armed(ped) then return end
    if post.state == 'idle' or post.state == 'wary' then
        flee(post, src)                 -- shooting before he was told what to do: he runs
        wanted(src, post)
    elseif post.state == 'emptying' and near then
        local rob = post.rob
        rob.shout = math.min(MAX_SHOUT, rob.shout + R.shotShout)
        rob.intimidated = true          -- he won't dare lie about the safe code later
        cue(post, 'hurry')
        Clerks.publish(post)
    elseif post.state == 'handsup' and near then
        if Rob.onIntimidated then Rob.onIntimidated(post, src, 'shot') end
    end
end

--- Shouting into the mic. `level` is their shout measure (0 quiet, 1 and more loud).
function claims.shout(post, src, _, level)
    level = tonumber(level)
    if not level or level ~= level or level <= 0 then return end
    level = math.min(MAX_SHOUT, level)
    local rob = post.rob
    if post.state == 'emptying' then
        if level > rob.shout then
            if level - rob.shout > 0.3 then cue(post, 'shout') end
            rob.shout = level
        end
    elseif post.state == 'handsup' and level >= 0.5 then
        if Rob.onIntimidated then Rob.onIntimidated(post, src, 'shout') end
    end
end
Rob.claims = claims

RegisterNetEvent('pd_robbery:server:claim', function(id, kind, arg)
    local src = source
    local post = Clerks.posts[tonumber(id) or 0]
    local handler = type(kind) == 'string' and claims[kind]
    if not post or not handler or not LIMITS[kind] or limited(src, kind) then return end
    if post.state == 'dead' or not Clerks.ped(post) then return end
    local player, ped = robber(src, post)
    if not player then return end
    handler(post, src, ped, arg)
end)

--- The client simulating the clerk made the bag and the till drawer for the scene: remember them, so they
--- can be cleared away when the bag is taken or the store reopens.
RegisterNetEvent('pd_robbery:server:props', function(id, bagNet, tillNet, scene)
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
    if type(scene) == 'number' and post.state == 'emptying' and post.scene ~= scene then
        post.scene = scene
        Clerks.publish(post)
    end
end)

-- What server/extras.lua shares with this file.
Rob.util = { limited = limited, robber = robber, armed = armed, cue = cue, wanted = wanted, begin = begin }

-- ---- the clock ----------------------------------------------------------------------------------------------

local function aimedAt(rob, now)
    for src, at in pairs(rob.aim) do
        if now - at <= AIM_FRESH_MS then return true, src end
    end
    return false
end
Rob.aimedAt = aimedAt

local function tickPost(post, now, dt)
    local ped = Clerks.ped(post)
    if ped then
        -- Hurt but alive: he runs.
        local health = GetEntityHealth(ped)
        if post.health and health < post.health and health >= 100 then flee(post) end
        post.health = health
    end

    if post.state == 'wary' then
        if now >= (post.waryUntil or 0) then
            post.robber = nil
            Clerks.setState(post, 'idle')
        end
        return
    end

    local rob = post.rob
    if not rob then return end
    if post.state == 'emptying' then
        -- Their speed rule: base plus how loud the robbers are, a bit more while he is aimed at.
        rob.shout = math.max(0.0, rob.shout - R.shoutDecay * dt / R.shoutDecayMs)
        local rate = math.max(R.rateMin, rob.shout + R.rateBase)
        if aimedAt(rob, now) then rate = rate + R.rateAimed end
        rate = math.min(R.rateMax, rate)
        rob.phase = rob.phase + dt / (Rob.hasScene(post.def) and R.sceneMs or R.simpleEmptyMs) * rate
        local shown = math.floor(rate * 20 + 0.5) / 20
        if shown ~= post.rate then
            post.rate = shown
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
            if post.state ~= 'dead' and (post.state ~= 'idle' or post.ped) then tickPost(post, now, dt) end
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
    if not player or #(GetEntityCoords(ped) - post.def.scene.xyz) > R.bagRange then return false end
    post.bag = 'taken'      -- before anything can yield: nobody takes it twice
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
    Clerks.publish(post)
    wanted(src, post)
    return true
end)

--- One handful out of the till (their four grabs, each a quarter of 75% of what a clerk would have bagged).
lib.callback.register('pd_robbery:tillGrab', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or post.till ~= 'busy' or rob.tillBy ~= src or rob.grabs >= R.tillGrabs then return false end
    local now = GetGameTimer()
    if now - rob.lastGrab < 400 then return false end
    local player, ped = robber(src, post)
    if not player or #(GetEntityCoords(ped) - post.def.till.xyz) > R.tillRange then return false end
    rob.grabs, rob.lastGrab = rob.grabs + 1, now
    local low = math.floor(R.cashMin * rob.factor * R.tillShare / R.tillGrabs + 0.5)
    local high = math.floor(R.cashMax * rob.factor * R.tillShare / R.tillGrabs + 0.5)
    local amount = math.min(math.random(low, high), math.floor(R.cashCap * rob.factor / R.tillGrabs))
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

AddEventHandler('playerDropped', function()
    local src = source
    lastClaim[src] = nil
    for _, post in pairs(Clerks.posts) do
        releaseTill(post, src)
        if post.rob then post.rob.aim[src] = nil end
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
        reopenIn = post.reopenAt and math.ceil((post.reopenAt - now) / 1000) or nil,
        cash = rob and rob.cash, phase = rob and rob.phase, fill = rob and rob.fill, shout = rob and rob.shout,
        grabs = rob and rob.grabs, aimed = rob and aimedAt(rob, now) or false,
        props = post.props, scene = post.scene,
    }
end)
