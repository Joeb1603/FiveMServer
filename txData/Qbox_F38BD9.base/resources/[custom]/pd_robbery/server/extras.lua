-- The gun he may have under the counter. It follows Rockstar's hold-up script: their attack roll and
-- weapon table, and "he draws when nobody is aiming at him". Nothing can be done about it once he is
-- armed: there is no searching him and no taking it off him.

local R = Rob.rules
local U = Rob.util
local GRACE_MS = 1500           -- after the register is done, before an armed clerk may draw

local forced = {}   -- post id -> rolls fixed by the dev console command (armed / fights)

-- ---- the roll -------------------------------------------------------------------------------------------------

--- Their attack roll: out of 10, the store's own chance. Theirs grows with the stores the robber did just before; ours
--- with how often this one was robbed lately (`level`, server/memory.lua), and on level 3 they always have one.
function Rob.rollArmed(post, level)
    local fix = forced[post.id] or {}
    if fix.armed ~= nil then return fix.armed end
    if post.def.kind == 'clothes' then return false end                     -- a clothes shop assistant never has a gun
    if level >= 3 then return true end
    if post.def.kind == 'guns' then return math.random(100) <= R.gunsArmed end  -- the one who sells them nearly always does
    return math.random(0, 9) < post.def.attack + (level == 2 and R.fedUpAttack or level == 1 and R.edgyAttack or 0)
end

--- Decided once per robbery, and kept on the server: are they armed.
local function roll(post)
    local rob = post.rob
    if rob.rolled then return end
    rob.rolled = true
    rob.armed = Rob.rollArmed(post, rob.level or 0)
end

--- Fed up (level 2 and up): do they refuse until a shot lands near them? Rolled at the first E.
function Rob.rollStubborn(post)
    local fix = forced[post.id] or {}
    if fix.stubborn ~= nil then return fix.stubborn end
    return (post.rob.level or 0) >= 2 and math.random(100) <= R.stubbornChance
end

--- What he fights with: one of their twelve rolls, with its accuracy range. One of the twelve is a bat, which can't be
--- pointed at anybody: not for a standoff (`gun`).
local function arm(post, gun)
    if post.arms then return end
    if post.def.kind == 'guns' then     -- their gun shop clerk fights with an assault shotgun
        post.arms = { weapon = 'WEAPON_ASSAULTSHOTGUN', accuracy = math.floor(R.gunsAccuracy) }
        return
    end
    local pick
    repeat pick = Rob.weapons[math.random(#Rob.weapons)] until not gun or pick.weapon ~= 'WEAPON_BAT'
    post.arms = { weapon = pick.weapon, accuracy = math.random(pick.accuracyMin, pick.accuracyMax) }
end

--- He fights back.
local function attack(post)
    if post.state == 'dead' or post.state == 'attack' or not post.rob then return end
    roll(post)
    if post.state == 'emptying' then Rob.stopEmptying(post) end
    post.rob.drew = true
    arm(post)
    post.out, post.down = nil, nil
    U.cue(post, 'brave')
    Clerks.setState(post, 'attack')
    Rob.alarm(post, 'fight')        -- a gunfight in a shop doesn't go unnoticed
end

Rob.arm = arm

--- The gun is up already (server/standoff.lua): now they use it.
function Rob.fight(post)
    post.rob.rolled, post.rob.armed = true, true
    attack(post)
end

--- A gun pointed at a gun shop clerk: about half the time he goes for his own at once.
function Rob.onHoldUp(post)
    if post.def.kind ~= 'guns' then return false end
    local fix = forced[post.id] or {}
    local fights = math.random(100) <= R.gunsFight
    if fix.fights ~= nil then fights = fix.fights end
    if not fights then return false end
    roll(post)
    post.rob.armed = true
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
    if rob.armed then
        rob.drew = true
        arm(post)
    end
end

--- Their rule: a clerk with a gun goes for it as soon as nobody is aiming at him.
--- Without one: the alarm at the counter; sent away from it (server/orders.lua) they run, but not while on their knees
--- until R.downMs without a gun on them.
function Rob.onTick(post, now)
    local rob = post.rob
    if post.state ~= 'handsup' and not (post.state == 'held' and rob.real) then return end
    local last = math.max(rob.doneAt or now, rob.orderedAt or 0)
    for _, at in pairs(rob.aim) do last = math.max(last, at) end
    roll(post)
    if rob.armed then
        if now - (rob.doneAt or now) >= GRACE_MS and not Rob.aimedAt(rob, now) and (not post.down or now - last >= R.downMs) then attack(post) end
        return
    end
    if post.out or post.down then
        if now - last >= (post.down and R.downMs or R.outMs) then Rob.flee(post) end
        return
    end
    -- One without a gun goes for the alarm (ours, server/alarm.lua), unless the police know already.
    if rob.alarm or rob.reached then return end
    if now - last >= R.alarmAimMs then
        Rob.startReach(post, nil, function() Rob.alarm(post, 'button') end)
    end
end

--- Pulling the trigger on an empty gun in front of him: he fights (their rule), whatever the roll said.
function Rob.claims.dry(post, src)
    if post.state ~= 'idle' and post.state ~= 'wary' and post.state ~= 'held' and post.state ~= 'emptying' and post.state ~= 'handsup' then return end
    local rob = post.rob or U.begin(post, src)
    roll(post)
    rob.armed = true
    post.robber = src
    Rob.real(post)
    attack(post)
    U.wanted(src, post)
end

-- Console, dev only (inert unless the dev bridge is on): fix a post's next rolls, to see every branch.
--   pd_robbery_roll <post> armed | unarmed | fights | gives | clear
--   (stubborn / willing: refuses at E until a shot, or doesn't)
--   (fights / gives: a gun shop clerk goes for his gun the moment he is aimed at, or doesn't)
RegisterCommand('pd_robbery_roll', function(source, args)
    if source ~= 0 or GetConvar('pd_devbridge', 'false') ~= 'true' then return end
    local post = Clerks.posts[tonumber(args[1] or '')]
    if not post then return print('pd_robbery_roll <post id> armed|unarmed|fights|gives|clear ...') end
    local fix = forced[post.id] or {}
    for i = 2, #args do
        local what = args[i]
        if what == 'clear' then fix = {}
        elseif what == 'armed' then fix.armed = true
        elseif what == 'unarmed' then fix.armed = false
        elseif what == 'fights' then fix.fights = true
        elseif what == 'gives' then fix.fights = false
        elseif what == 'stubborn' then fix.stubborn = true
        elseif what == 'willing' then fix.stubborn = false
        end
    end
    forced[post.id] = fix
    print(('[pd_robbery dev] post %d rolls: %s'):format(post.id, json.encode(fix)))
end, true)

--- Dev (server-side callers only): the roll of a post's robbery.
exports('devRolls', function(id)
    local post = Clerks.posts[tonumber(id) or 0]
    local rob = post and post.rob
    if not rob then return false end
    return { rolled = rob.rolled or false, armed = rob.armed, drew = rob.drew, arms = post.arms }
end)
