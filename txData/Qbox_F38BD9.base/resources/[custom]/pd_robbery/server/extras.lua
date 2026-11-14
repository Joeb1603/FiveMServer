-- What happens once the register is done: the safe code (he may not know it, he may lie), intimidating
-- him, the gun he may have under the counter, and searching him. The gun follows Rockstar's hold-up
-- script (their attack roll and weapon table, and "he draws when nobody is aiming at him"); the stubborn
-- clerk who gives in to a shot fired near him is from their story-mode shop robberies; the odds of the
-- safe code are ours (tools/robbery/robrules.py).

local R = Rob.rules
local U = Rob.util
local GRACE_MS = 1500           -- after the register is done, before an armed clerk may draw
local SEARCH_SLACK_MS = 4000    -- a search has to be finished within this long after it could have been

local forced = {}   -- post id -> rolls fixed by the dev console command (knows / liar / falseNote / armed)

-- ---- the rolls ------------------------------------------------------------------------------------------------

--- Decided once per robbery, and kept on the server: is he armed, does he know the safe code, will he lie.
local function roll(post)
    local rob = post.rob
    if rob.rolled then return end
    rob.rolled = true
    local fix = forced[post.id] or {}

    -- Their attack roll: out of 10, the store's own chance plus one for every store robbed just before (up to 4).
    local chance = post.def.attack + math.min(R.successionAttackMax, rob.by and Rob.streakBefore(rob.by) or 0)
    rob.armed = math.random(0, 9) < chance
    if post.def.kind == 'clothes' then
        rob.armed = false                               -- a clothes shop assistant never has a gun
    elseif post.def.kind == 'guns' then
        rob.armed = math.random(100) <= R.gunsArmed     -- the man who sells them nearly always does
    end
    if fix.armed ~= nil then rob.armed = fix.armed end

    if post.def.safe then
        rob.knows = math.random(100) <= R.knowsCode
        rob.liar = rob.knows and math.random(100) <= R.liar
        rob.falseNote = rob.liar and math.random(100) <= R.liarFalseNote
        if fix.knows ~= nil then rob.knows = fix.knows end
        if fix.liar ~= nil then rob.liar = fix.liar end
        if fix.falseNote ~= nil then rob.falseNote = fix.falseNote end
        if not rob.knows then rob.liar, rob.falseNote = false, false end
        if not rob.liar then rob.falseNote = false end
    end
end

--- What he fights with: one of their twelve rolls, with its accuracy range.
local function arm(post)
    if post.arms then return end
    if post.def.kind == 'guns' then     -- their gun shop clerk fights with an assault shotgun
        post.arms = { weapon = 'WEAPON_ASSAULTSHOTGUN', accuracy = math.floor(R.gunsAccuracy) }
        return
    end
    local pick = Rob.weapons[math.random(#Rob.weapons)]
    post.arms = { weapon = pick.weapon, accuracy = math.random(pick.accuracyMin, pick.accuracyMax) }
end

--- He fights back.
local function attack(post)
    if post.state == 'dead' or post.state == 'attack' or not post.rob then return end
    roll(post)
    if post.state == 'emptying' then Rob.stopEmptying(post) end
    post.rob.drew = true
    post.act, post.rob.writing = nil, nil
    arm(post)
    U.cue(post, 'brave')
    Clerks.setState(post, 'attack')
end

--- A gun pointed at a gun shop clerk: about half the time he goes for his own at once.
function Rob.onHoldUp(post)
    if post.def.kind ~= 'guns' then return false end
    local fix = forced[post.id] or {}
    local fights = math.random(100) <= R.gunsFight
    if fix.fights ~= nil then fights = fix.fights end
    if not fights then return false end
    roll(post)
    post.rob.armed, post.rob.disarmed = true, false
    attack(post)
    return true
end

function Rob.onRegisterDone(post)
    roll(post)
    post.rob.doneAt = GetGameTimer()
end

--- A clerk who runs with a gun on him turns round in the back room and fights (their sequence).
function Rob.onFlee(post)
    local rob = post.rob
    roll(post)
    post.act, rob.writing = nil, nil
    if rob.armed and not rob.disarmed then
        rob.drew = true
        arm(post)
    end
end

-- ---- the safe code --------------------------------------------------------------------------------------------

local function giveNote(post, src, kind)
    if GetResourceState('qbx_storerobbery') ~= 'started' then return end
    local text = exports.qbx_storerobbery:PdSafeNote(post.def.safe, kind == 'false')
    if not text then return end
    local ok = exports.ox_inventory:AddItem(src, 'stickynote', 1, { label = text, description = Rob.name(post.def) })
    TriggerClientEvent('pd_robbery:client:note', src, ok and true or false)
end

--- "Give me the safe code." Asked while aiming at him, once the register is done.
--- Answers: 'writing' (a note is on its way), 'dontknow', 'already' (he gave it), 'nosafe', or false (refused).
lib.callback.register('pd_robbery:demandCode', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or post.state ~= 'handsup' or rob.writing then return false end
    local player, ped = U.robber(src, post, R.demandRange)
    if not player or not U.armed(ped) then return false end
    local now = GetGameTimer()
    if not rob.aim[src] or now - rob.aim[src] > 1500 then return false end     -- he only answers to a gun pointed at him
    if now - (rob.lastDemand or 0) < 1500 then return false end
    if not post.def.safe then return 'nosafe' end
    roll(post)
    rob.lastDemand, rob.asked = now, (rob.asked or 0) + 1

    local kind
    if rob.knows and (not rob.liar or rob.intimidated) then
        if rob.gaveTrue then return 'already' end
        kind = 'true'
    elseif rob.knows and rob.falseNote then
        if rob.gaveFalse then return 'already' end
        kind = 'false'      -- a liar's note looks like any other
    else
        U.cue(post, 'dunno')    -- he doesn't know, or says so
        Clerks.publish(post)
        return 'dontknow'
    end
    rob.writing = { by = src, kind = kind, done = now + R.writeMs }
    post.act = 'writing'
    Clerks.publish(post)
    return 'writing'
end)

--- A shot near him, or shouting at him after he has answered: a liar tells the truth from now on. A clerk
--- who really doesn't know just gets more frightened, and may run.
function Rob.onIntimidated(post, src, how)
    local rob = post.rob
    if how == 'shout' and not rob.asked then return end
    local now = GetGameTimer()
    local first = not rob.intimidated
    rob.intimidated = true
    if first or how == 'shot' then
        U.cue(post, 'threat')
        Clerks.publish(post)
    end
    if rob.asked and post.def.safe and not rob.knows and now - (rob.lastBolt or 0) >= 2000 then
        rob.lastBolt = now
        if math.random(100) <= R.boltChance then Rob.flee(post, src) end
    end
end

-- ---- the gun under the counter --------------------------------------------------------------------------------

local function beingSearched(rob, now)
    return rob.searchBy ~= nil and now - rob.searchAt <= R.searchMs + SEARCH_SLACK_MS
end

function Rob.onTick(post, now)
    local rob = post.rob
    if post.state ~= 'handsup' then return end

    if rob.writing and now >= rob.writing.done then
        local written = rob.writing
        rob.writing, post.act = nil, nil
        if written.kind == 'true' then rob.gaveTrue = true else rob.gaveFalse = true end
        Clerks.publish(post)
        giveNote(post, written.by, written.kind)
    end

    -- Their rule: a clerk with a gun goes for it as soon as nobody is aiming at him.
    if rob.armed and not rob.disarmed and not rob.writing and now - (rob.doneAt or now) >= GRACE_MS
        and not Rob.aimedAt(rob, now) and not beingSearched(rob, now) then
        attack(post)
    end
end

--- Pulling the trigger on an empty gun in front of him: he fights (their rule), whatever the roll said.
function Rob.claims.dry(post, src)
    if post.state ~= 'idle' and post.state ~= 'wary' and post.state ~= 'emptying' and post.state ~= 'handsup' then return end
    local rob = post.rob or U.begin(post, src)
    roll(post)
    if rob.disarmed then return end     -- his gun was taken off him
    rob.armed = true
    post.robber = src
    attack(post)
    U.wanted(src, post)
end

-- ---- searching him --------------------------------------------------------------------------------------------

local function inReach(post, ped)
    local clerk = Clerks.ped(post)
    return clerk and #(GetEntityCoords(ped) - GetEntityCoords(clerk)) <= R.searchRange + 0.8 and GetVehiclePedIsIn(ped, false) == 0
end

--- Starting to search him (hands up, or dead). While it lasts he counts as covered.
lib.callback.register('pd_robbery:searchStart', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or (post.state ~= 'handsup' and post.state ~= 'dead') or rob.searched or rob.writing then return false end
    local now = GetGameTimer()
    if beingSearched(rob, now) then return false end
    local player, ped = U.robber(src, post)
    if not player or not inReach(post, ped) then return false end
    rob.searchBy, rob.searchAt = src, now
    return true
end)

--- The search is over: what was on him. { weapon = name or nil, ammo, cash }
lib.callback.register('pd_robbery:searchEnd', function(src, id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob or rob.searchBy ~= src then return false end
    local took = GetGameTimer() - rob.searchAt
    rob.searchBy = nil
    if took < R.searchMs - 300 or took > R.searchMs + SEARCH_SLACK_MS then return false end
    if post.state ~= 'handsup' and post.state ~= 'dead' then return false end
    local player, ped = U.robber(src, post)
    if not player or not inReach(post, ped) then return false end
    roll(post)
    rob.searched = true
    local found = { cash = 0 }
    if rob.armed and not rob.disarmed and not rob.drew then
        rob.disarmed = true
        arm(post)
        found.weapon, found.ammo = post.arms.weapon, math.floor(R.takenGunAmmo)
        post.arms = nil
    end
    if math.random(100) <= R.walletChance then
        found.cash = U.pay(src, math.random(R.walletMin, R.walletMax), 'store robbery: clerk wallet')
    end
    U.wanted(src, post)
    return found
end)

AddEventHandler('playerDropped', function()
    local src = source
    for _, post in pairs(Clerks.posts) do
        local rob = post.rob
        if rob and rob.searchBy == src then rob.searchBy = nil end
    end
end)

-- Console, dev only (inert unless the dev bridge is on): fix a post's next rolls, to see every branch.
--   pd_robbery_roll <post> honest | liar | falsenote | clueless | armed | unarmed | fights | gives | clear
--   (fights / gives: a gun shop clerk goes for his gun the moment he is aimed at, or doesn't)
RegisterCommand('pd_robbery_roll', function(source, args)
    if source ~= 0 or GetConvar('pd_devbridge', 'false') ~= 'true' then return end
    local post = Clerks.posts[tonumber(args[1] or '')]
    if not post then return print('pd_robbery_roll <post id> honest|liar|falsenote|clueless|armed|unarmed|clear ...') end
    local fix = forced[post.id] or {}
    for i = 2, #args do
        local what = args[i]
        if what == 'clear' then fix = {}
        elseif what == 'honest' then fix.knows, fix.liar, fix.falseNote = true, false, false
        elseif what == 'liar' then fix.knows, fix.liar, fix.falseNote = true, true, false
        elseif what == 'falsenote' then fix.knows, fix.liar, fix.falseNote = true, true, true
        elseif what == 'clueless' then fix.knows, fix.liar, fix.falseNote = false, false, false
        elseif what == 'armed' then fix.armed = true
        elseif what == 'unarmed' then fix.armed = false
        elseif what == 'fights' then fix.fights = true
        elseif what == 'gives' then fix.fights = false
        end
    end
    forced[post.id] = fix
    print(('[pd_robbery dev] post %d rolls: %s'):format(post.id, json.encode(fix)))
end, true)

--- Dev (server-side callers only): the rolls of a post's robbery.
exports('devRolls', function(id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob then return false end
    return {
        rolled = rob.rolled or false, armed = rob.armed, disarmed = rob.disarmed, drew = rob.drew, knows = rob.knows,
        liar = rob.liar, falseNote = rob.falseNote, intimidated = rob.intimidated, asked = rob.asked,
        gaveTrue = rob.gaveTrue, gaveFalse = rob.gaveFalse, searched = rob.searched, arms = post.arms, act = post.act,
    }
end)
