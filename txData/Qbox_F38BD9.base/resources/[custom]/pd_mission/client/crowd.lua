-- Crowd control on a player's game (their crowd_control.sch; the rules of it are server/crowd.lua's): what its player
-- does to each hostage, told to the server; the animations of the hostages this game owns; hitting them; the fear on the
-- HUD; what they say; the cashier hitting the alarm once it is lost, and the alarm.

local X                                     -- the crowd as the server last told it, with sid
local T = { NONE = 0, NEAR = 1, SHOUT = 2, SHOUT_CLOSE = 4, AIMED = 5, SHOOTING = 7, PROJECTILE = 9, STICKY = 10, SHOT_CLOSE = 11 }

local ORNATE, FLEECA = 'anim@heists@ornate_bank@hostages@', 'anim@heists@fleeca_bank@hostages@'
local HIT = ORNATE .. 'hit'
local LOOP, HOLD, KINEMATIC, MOVER = 1, 2, 262144, 524288
local OUT = -0.1                            -- their clips let go slowly: the next one takes over
local SCENE_FLAGS = 1                       -- (physics)
local STAY_PUT = 32                         -- (the scene doesn't move the ped: SYNCED_SCENE_BLOCK_MOVER_UPDATE)
local RAGDOLL = 1 | 2 | 4 | 16              -- what doesn't knock them over: bumps and impacts of players and peds
local PHONE, PISTOL = joaat('prop_phone_ing'), joaat('WEAPON_PISTOL')
local R_HAND = 28422
local INPUT_MELEE, INPUT_AIM, INPUT_MOVE_LR, INPUT_MOVE_UD, INPUT_DUCK, INPUT_WEAPON = 140, 25, 30, 31, 36, 37

local NAMES = { [0] = 'cashier_a', 'cashier_b', 'ped_a', 'ped_b', 'ped_c', 'ped_d', 'ped_e', 'ped_f', 'ped_g', 'ped_h' }

local BANKS = {
    fleeca = { interior = { -2962.8086, 482.2888, 14.7081, 'hei_generic_bank_dlc' }, scene = { -2965.760, 484.220, 16.036, -92.75 },
               deaf = { joaat('Bankvault') },
               crash = { -2967.208, 481.098, 14.469, -2967.039, 484.783, 17.787, 3.0625 },
               soft = { -2965.821, 482.966, 14.635, -2967.117, 483.019, 17.442, 3.5625 },
               bells = { vec3(-2965.2305, 486.2513, 17.5822) },
               names = { [0] = 'ped_d', [2] = 'ped_a', [3] = 'ped_e' }, intro = { [0] = 'intro_standing_ped_d' } },
    ornate = { interior = { 235.9299, 216.6042, 105.2867, 'hei_heist_ornate_bank' }, scene = { 249.2121, 217.7811, 105.277, -20.0 },
               room = joaat('Bank_MainRm'), deaf = { joaat('Bank_basementRm'), joaat('_') },
               zone = { 259.844, 215.007, 105.288, 237.828, 222.780, 109.396, 11.5 },
               bells = { vec3(246.5, 228.0, 113.3), vec3(260.3, 216.0, 104.1) },
               lobby = { joaat('Bank_MainRm'), joaat('Bank_CashierRm'), joaat('Bank_Lobby'), joaat('Bank_ATMS'), joaat('Bank_Vestibule'),
                         joaat('Bank_Upperhall1'), joaat('Bank_Upperhall2') }, names = NAMES, intro = {} },
}

-- Where on its line each stands to be hit (forward of the ped, from and to).
local STANDS = {
    fleeca = { [2] = { 0.0, 0.5 }, [3] = { 0.0, 0.4 } },
    ornate = { [0] = { -0.25, 0.25 }, [1] = { -0.25, 0.25 }, [2] = { 0.0, 0.5 }, [3] = { 0.0, 0.4 }, [5] = { -0.1, 0.4 }, [8] = { 0.0, 0.25 }, [9] = { -0.25, 0.25 } },
}

local own = {}                              -- index -> what this game does with a hostage of its own
local bodies = {}                           -- index -> this game's props of one: { phone = }
local bar, wasHigh, inZone = 0.0, false, false
local helped = {}
local bells
local last = {}                             -- for the dev export
local sceneOn

local function bank() return X and BANKS[X.bank] end

local function dict(id)
    if X.bank == 'fleeca' and id == 0 then return FLEECA .. 'ped_d@' end
    return ORNATE .. bank().names[id] .. '@'
end

local function introDict() return (X.bank == 'fleeca' and FLEECA or ORNATE) .. 'intro' end

--- The server keeps this one now: nothing else is to task it (client/peds.lua, client/brain.lua).
function M.crowdHolds(i)
    return X ~= nil and X.peds[tostring(i)] ~= nil and M.state ~= nil and X.sid == M.state.sid
end

function M.crowdDead() return X and X.dead or 0 end

-- ---- where the player is ---------------------------------------------------------------------------------------

local function interior()
    local a = bank().interior
    return GetInteriorAtCoordsWithType(a[1], a[2], a[3], a[4])
end

local function has(list, v)
    for _, x in ipairs(list or {}) do
        if x == v then return true end
    end
    return false
end

local function inArea(ped, a) return IsEntityInAngledArea(ped, a[1], a[2], a[3], a[4], a[5], a[6], a[7], false, true, 0) end

--- In the part of the bank where a gun, a mask or a car sets them off (`soft`: where a shout does).
local function entered(ped, soft)
    local b = bank()
    local inside = GetInteriorFromEntity(ped) == interior()
    if X.bank == 'ornate' then
        return inside and GetRoomKeyFromEntity(ped) == b.room and (soft or inArea(ped, b.zone))
    end
    if inside then return true end
    if soft then return inArea(ped, b.soft) end
    local veh = GetVehiclePedIsIn(ped, false)
    return veh ~= 0 and HasEntityCollidedWithAnything(veh) and inArea(ped, b.crash)
end

--- Can they mind what it does from here (not from the vault, nor from outside the Pacific Standard)?
local function felt(ped)
    if GetInteriorFromEntity(ped) ~= interior() then return X.bank == 'fleeca' end
    return not has(bank().deaf, GetRoomKeyFromEntity(ped))
end

local UNARMED = joaat('WEAPON_UNARMED')
local HARMLESS = { [UNARMED] = true, [joaat('OBJECT')] = true, [joaat('WEAPON_FLARE')] = true }
local THROWN = { joaat('WEAPON_GRENADE'), joaat('WEAPON_GRENADELAUNCHER'), joaat('WEAPON_RPG'), joaat('WEAPON_BZGAS'), joaat('WEAPON_SMOKEGRENADE'),
                 joaat('WEAPON_MOLOTOV'), joaat('WEAPON_FLARE') }
local STICKY = joaat('WEAPON_STICKYBOMB')

local function shouting()
    return NetworkIsPlayerTalking(PlayerId()) and NetworkGetPlayerLoudness(PlayerId()) > 0.75
end

local function hostile(ped)
    local gun = GetSelectedPedWeapon(ped)
    if (not HARMLESS[gun] or GetPedDrawableVariation(ped, 1) > 0 or IsPedInAnyVehicle(ped, false)) and entered(ped, false) then return true end
    return shouting() and entered(ped, true)
end

local shots = {}                            -- index -> { near = when, close = when }: a shot lasts one frame

local function lookForShots(ped, i, e)
    local p = GetEntityCoords(e)
    local firing = IsPedShooting(ped)
    local d = #(p - GetEntityCoords(ped))
    local s = shots[i]
    if not s then s = {} shots[i] = s end
    if IsBulletInArea(p.x, p.y, p.z, 2.0, false) or HasBulletImpactedInArea(p.x, p.y, p.z, 2.0, false, false) or firing and d < 2.0 then s.close = GetGameTimer() end
    if not HARMLESS[GetSelectedPedWeapon(ped)] and (IsBulletInArea(p.x, p.y, p.z, 5.0, false) or HasBulletImpactedInArea(p.x, p.y, p.z, 5.0, false, false)
        or firing and d < 5.0) then s.near = GetGameTimer() end
end

local SHOT_MS = 200

--- What the player does to one of them: the worst of it.
local function threat(ped, i, e, loud)
    local now, s = GetGameTimer(), shots[i] or {}
    local p = GetEntityCoords(e)
    if s.close and now - s.close < SHOT_MS then return T.SHOT_CLOSE end
    if IsProjectileTypeWithinDistance(p.x, p.y, p.z, STICKY, 5.0, false) then return T.STICKY end
    for _, w in ipairs(THROWN) do
        if IsProjectileTypeWithinDistance(p.x, p.y, p.z, w, 5.0, false) then return T.PROJECTILE end
    end
    if s.near and now - s.near < SHOT_MS then return T.SHOOTING end
    local d = #(p - GetEntityCoords(ped))
    local sees = IsPedFacingPed(e, ped, 90.0)
    if GetSelectedPedWeapon(ped) ~= UNARMED and sees and (d < 8.0 or loud) and (IsPlayerFreeAimingAtEntity(PlayerId(), e) or IsPlayerTargettingEntity(PlayerId(), e))
        and not (GetResourceState('pd_phone') == 'started' and exports.pd_phone:cameraOn()) then return T.AIMED end
    if loud and d < 2.5 then return T.SHOUT_CLOSE end
    if loud and d < 6.0 then return T.SHOUT end
    if d < 2.0 or d < 3.5 and sees and IsPedFacingPed(ped, e, 60.0) then return T.NEAR end
    return T.NONE
end

local function living()
    local list = {}
    for k in pairs(X.peds) do
        local e = M.entity('peds', tonumber(k))
        if e and not IsPedDeadOrDying(e, true) then list[tonumber(k)] = e end
    end
    return list
end

-- ---- hitting them ----------------------------------------------------------------------------------------------

local BUTT, KICK_ONLY = {}, {}
for _, w in ipairs({ 'PISTOL', 'COMBATPISTOL', 'APPISTOL', 'PISTOL50', 'SNSPISTOL', 'HEAVYPISTOL', 'VINTAGEPISTOL', 'STUNGUN', 'MICROSMG', 'FLAREGUN', 'KNIFE',
                     'BOTTLE', 'DAGGER' }) do BUTT[joaat('WEAPON_' .. w)] = 'pistol' end
for _, w in ipairs({ 'CROWBAR', 'UNARMED', 'HAMMER', 'NIGHTSTICK', 'KNUCKLE', 'HATCHET' }) do KICK_ONLY[joaat('WEAPON_' .. w)] = 'pistol' end
for _, w in ipairs({ 'RPG', 'FIREWORK' }) do KICK_ONLY[joaat('WEAPON_' .. w)] = 'rifle' end
local GROUPS = { [416676503] = 'pistol', [-957766203] = 'rifle', [970310034] = 'rifle', [1159398588] = 'rifle', [860033945] = 'rifle' }
BUTT[joaat('WEAPON_GRENADELAUNCHER')] = 'rifle'

local hitting                               -- { i, ends, kick, clip, free }
local firstHit = true
local probe = {}

--- The nearest point of its line to the player.
local function standOf(e, id, from)
    local line = (STANDS[X.bank] or {})[id]
    if not line then return GetEntityCoords(e) end
    local a, b = GetOffsetFromEntityInWorldCoords(e, 0.0, line[1], 0.0), GetOffsetFromEntityInWorldCoords(e, 0.0, line[2], 0.0)
    local ab = b - a
    local k = math.max(0.0, math.min(1.0, ((from.x - a.x) * ab.x + (from.y - a.y) * ab.y) / math.max(0.0001, ab.x * ab.x + ab.y * ab.y)))
    return a + ab * k
end

local function inReach(ped, e, id)
    if GetInteriorFromEntity(ped) ~= GetInteriorFromEntity(e) then return false end
    local me = GetEntityCoords(ped)
    local at = standOf(e, id, me)
    local d = #(me.xy - at.xy)
    if math.abs(me.z - at.z) > 1.0 or d > 1.5 then return false end
    local k = math.max(0.0, math.min(1.0, (d - 0.75) / (1.3 - 0.75)))
    local want = math.deg(math.atan(-(at.x - me.x), at.y - me.y))
    local off = math.abs((want - GetEntityHeading(ped) + 180.0) % 360.0 - 180.0)
    return off <= 80.0 + (23.5 - 80.0) * k, at, d
end

local function pick(gun, long)
    local kind = BUTT[gun] or KICK_ONLY[gun] or GROUPS[GetWeapontypeGroup(gun)]
    if not kind then return nil end
    local butt, kick = true, not firstHit
    if hitting and hitting.clip then butt, kick = not hitting.kick, hitting.kick end        -- (hits on end stay of one kind)
    if KICK_ONLY[gun] then butt, kick = false, true elseif long then butt, kick = true, false end
    local list = {}
    local only = long and kind == 'pistol'                                                  -- (the long pistol ones have no b)
    if butt then list[#list + 1] = 'a' if not only then list[#list + 1] = 'b' end end
    if kick then list[#list + 1] = 'kick_a' if not only then list[#list + 1] = 'kick_b' end end
    local name = list[math.random(#list)]
    return ('player_melee_%s%s_%s'):format(long and 'long_' or '', kind, name), name:sub(1, 4) == 'kick'
end

local function hit(ped, i, e, at)
    local p = X.peds[tostring(i)]
    local me = GetEntityCoords(ped)
    local clip, kick = pick(GetSelectedPedWeapon(ped), #(me - GetEntityCoords(e)) >= 1.25)
    if not clip or not HasAnimDictLoaded(HIT) then return end
    local away = vector2(me.x - at.x, me.y - at.y)
    away = #away > 0.01 and away / #away or vector2(0.0, 1.0)
    local rot = math.deg(math.atan(-(at.x - me.x), at.y - me.y))
    local scene = NetworkCreateSynchronisedScene(at.x + away.x * 0.5, at.y + away.y * 0.5, me.z, 0.0, 0.0, rot, 2, false, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, HIT, clip, 1.5, -8.0, 0, RAGDOLL, 1.5, 0)
    local react = math.random() < 0.5 and 'react_a' or 'react_b'
    local joint = NetworkHasControlOfEntity(e)
    local how = p.hits <= 0 and 'react_die' or p.st ~= 'beaten' and 'intro' or react
    if joint then
        NetworkAddPedToSynchronisedScene(e, scene, HIT, ('hit_%s_%s'):format(how, bank().names[p.id]), 1.5, OUT, STAY_PUT, RAGDOLL, 1000.0, 0)
        own[i] = own[i] or {}
        own[i].jointTill = GetGameTimer() + math.floor(GetAnimDuration(HIT, ('hit_%s_%s'):format(how, bank().names[p.id])) * 1000)
    end
    NetworkStartSynchronisedScene(scene)
    firstHit = false
    hitting = { i = i, clip = clip, kick = kick, ends = GetGameTimer() + math.floor(GetAnimDuration(HIT, clip) * 1000), began = GetGameTimer() }
    last.hits = (last.hits or 0) + 1
    last.hit = { i = i, clip = clip, how = how, joint = joint }
    TriggerServerEvent('pd_mission:server:crowdBeat', i, joint, react)
end

local function canHit(ped)
    return not IsPedReloading(ped) and not IsPlayerFreeAiming(PlayerId()) and not IsPedRagdoll(ped) and not IsPedJumping(ped) and not IsPedInAnyVehicle(ped, false)
        and not IsPedClimbing(ped) and not LocalPlayer.state.invBusy
end

local function needsReload(ped)
    local gun = GetSelectedPedWeapon(ped)
    local ok, clip = GetAmmoInClip(ped, gun)
    return ok and clip < GetAmmoInPedWeapon(ped, gun) and clip < GetMaxAmmoInClip(ped, gun, true)
end

local function hits(ped, list)
    local now = GetGameTimer()
    if hitting then
        if now >= hitting.ends or now - hitting.began > 250 and not IsEntityPlayingAnim(ped, HIT, hitting.clip, 3) then hitting = nil
        else
            DisableControlAction(0, INPUT_WEAPON, true)
            if HasAnimEventFired(ped, joaat('vibrate')) then SetPadShake(0, 150, 255) end
            if HasAnimEventFired(ped, joaat('breakout')) then hitting.free = true end
            if hitting.free and (IsControlPressed(0, INPUT_MOVE_UD) or IsControlPressed(0, INPUT_MOVE_LR) or IsControlPressed(0, INPUT_AIM)) then
                ClearPedTasks(ped)
                hitting = nil
            end
        end
    end
    local target, spot, nearest
    if canHit(ped) then
        for i, e in pairs(list) do
            if #(GetEntityCoords(ped) - GetEntityCoords(e)) < 2.0 then
                DisableControlAction(0, INPUT_MELEE, true)
                DisableControlAction(0, 141, true)
                DisableControlAction(0, 142, true)
            end
            local p = X.peds[tostring(i)]
            local ok, at, d = inReach(ped, e, p.id)
            if ok and p.st ~= 'out' and p.st ~= 'combat' and p.st ~= 'before' and p.st ~= 'intro' and p.st ~= 'hurt' and (not nearest or d < nearest) then
                target, spot, nearest = i, at, d
            end
        end
    end
    if not target then probe = {} return end
    -- (its owner's game animates it: theirs to be had before the blow, so both are in one scene)
    if not NetworkHasControlOfEntity(list[target]) then NetworkRequestControlOfEntity(list[target]) end
    -- Nothing in between: a thin capsule from the player to it.
    if probe.i ~= target then probe = { i = target } end
    if not probe.handle and (not probe.at or now - probe.at > 200) then
        local me = GetEntityCoords(ped)
        probe.handle = StartShapeTestCapsule(me.x, me.y, me.z, spot.x, spot.y, spot.z, 0.25, 511, ped, 4)
    elseif probe.handle then
        local state, struck, _, _, what = GetShapeTestResult(probe.handle)
        if state ~= 1 then
            probe.handle, probe.at = nil, now
            probe.clear = state == 2 and (struck ~= 1 and struck ~= true or what == list[target])
        end
    end
    if (IsControlJustPressed(0, INPUT_MELEE) or IsDisabledControlJustPressed(0, INPUT_MELEE)) and not needsReload(ped) then
        if hitting and not hitting.free and now < hitting.ends - 250 then return end
        if probe.clear then hit(ped, target, list[target], spot) end
    end
end

-- ---- the hostages this game owns -------------------------------------------------------------------------------

local function ready()
    local all = true
    local want = { HIT, introDict() }
    for _, p in pairs(X.peds) do want[#want + 1] = dict(p.id) end
    for _, d in ipairs(want) do
        if not HasAnimDictLoaded(d) then RequestAnimDict(d) all = false end
    end
    return all
end

--- Clips one after the other, the last one going on: { dict, clip, blend in }.
local function sequence(ped, clips, loops)
    local seq = OpenSequenceTask(0)
    for n, c in ipairs(clips) do
        local final = n == #clips
        TaskPlayAnim(0, c[1], c[2], c[3] or 4.0, OUT, -1, KINEMATIC | MOVER | (final and (loops and LOOP or HOLD) or 0), 0.0, false, false, false)
    end
    CloseSequenceTask(seq)
    TaskPerformSequence(ped, seq)
    ClearSequenceTask(seq)
    SetPedKeepTask(ped, true)
end

local function length(list)
    local ms = 0
    for _, c in ipairs(list) do ms = ms + math.floor(GetAnimDuration(c[1], c[2]) * 1000) end
    return ms
end

local function inScene(ped, p, looped)
    local b = bank()
    local s = b.scene
    local clip = looped and 'intro_loop_' .. b.names[p.id] or b.intro[p.id] or 'intro_' .. b.names[p.id]
    local scene = NetworkCreateSynchronisedScene(s[1], s[2], s[3], 0.0, 0.0, s[4], 2, not looped, looped, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, introDict(), clip, 2.0, OUT, SCENE_FLAGS, RAGDOLL, 1000.0, 0)
    NetworkStartSynchronisedScene(scene)
    return clip, math.floor(GetAnimDuration(introDict(), clip) * 1000)
end

--- Put in its state: what plays, the clip it goes on in, and when it is through.
local function apply(ped, p, o)
    local d, name = dict(p.id), bank().names[p.id]
    local under = p.id ~= 0 or X.bank == 'fleeca'
    under = under and DoesAnimDictExist(d) and GetAnimDuration(d, 'flinch_loop_underfire') > 0.0
    local before = o.st
    o.n, o.st, o.how, o.at, o.told = p.n, p.st, p.how, GetGameTimer(), nil
    o.ends, o.loop, o.fight = nil, nil, nil
    SetPedCanLegIk(ped, false)
    if p.st == 'before' then
        local clip = inScene(ped, p, true)
        o.loop = { introDict(), clip }
    elseif p.st == 'intro' then
        local clip, ms = inScene(ped, p, false)
        o.loop, o.ends = { introDict(), clip }, GetGameTimer() + ms
    elseif p.st == 'cower' then
        local first = p.how == 'caught' and { d, 'fail' } or before == 'flinch' and (o.fire and under and { d, 'flinch_under_fire_outro' } or { d, 'flinch_outro' }) or nil
        if first and GetAnimDuration(first[1], first[2]) <= 0.0 then first = nil end
        local list = { { d, 'idle', p.how == 'first' and 2.0 or 4.0 } }
        if first then table.insert(list, 1, first) end
        sequence(ped, list, true)
        o.loop = { d, 'idle' }
    elseif p.st == 'flinch' then
        local fire = p.how == 'fire' and under
        local list = { { d, fire and 'flinch_loop_underfire' or 'flinch_loop' } }
        if p.how == 'beaten' then table.insert(list, 1, { HIT, 'hit_react_outro_' .. name })
        elseif fire then table.insert(list, 1, { d, before == 'flinch' and 'flinch_to_underfire' or 'flinch_under_fire_intro' })
        elseif before ~= 'flinch' then table.insert(list, 1, { d, 'flinch_intro' }) end
        if #list > 1 and GetAnimDuration(list[1][1], list[1][2]) <= 0.0 then table.remove(list, 1) end
        sequence(ped, list, true)
        o.fire, o.loop = fire, list[#list]
    elseif p.st == 'beaten' or p.st == 'out' then
        local hold = { HIT, (p.st == 'out' and 'hit_react_die_loop_' or 'hit_loop_') .. name }
        if o.jointTill and o.jointTill > GetGameTimer() then
            o.after = { list = { hold }, at = o.jointTill }                 -- (the blow itself is in the scene with the player)
            o.ends = o.jointTill
        else
            local clip = { HIT, ('hit_%s_%s'):format(p.st == 'out' and 'react_die' or p.how or 'intro', name) }
            sequence(ped, { clip, hold }, true)
            o.ends = GetGameTimer() + length({ clip })
        end
        o.loop = hold
    elseif p.st == 'reach' then
        local list = { { d, 'reach' }, { d, 'reach_loop' } }
        sequence(ped, list, true)
        o.loop, o.ends = list[2], GetGameTimer() + length({ list[1] })
    elseif p.st == 'pass' then
        local list = { { d, 'pass' }, { d, 'idle' } }
        sequence(ped, list, true)
        o.loop, o.ends = list[2], GetGameTimer() + length({ list[1] })
    elseif p.st == 'hurt' then
        ClearPedTasks(ped)
        local seq = OpenSequenceTask(0)
        TaskHandsUp(0, 2000, 0, -1, false)
        TaskCower(0, -1)
        CloseSequenceTask(seq)
        TaskPerformSequence(ped, seq)
        ClearSequenceTask(seq)
        SetPedKeepTask(ped, true)
    elseif p.st == 'combat' then
        SetPedCanBeTargetted(ped, true)
        SetPedInfiniteAmmo(ped, true, PISTOL)
        SetCurrentPedWeapon(ped, PISTOL, true)
        o.fight = GetGameTimer()
        if not p.armed then
            TaskPlayAnim(ped, d, 'pass', 2.0, OUT, -1, KINEMATIC | MOVER | HOLD, 0.0, false, false, false)
            SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
            o.ends = GetGameTimer() + length({ { d, 'pass' } })
            o.fight = o.ends
        end
    end
end

--- The hostage with the gun goes for whoever scares it most.
local function fight(ped, p)
    SetPedCanLegIk(ped, true)
    SetPedCombatAttributes(ped, 46, true)
    SetPedCombatAttributes(ped, 17, false)
    local who = p.look and (p.look > 0 and GetPlayerPed(GetPlayerFromServerId(p.look)) or M.botPed and M.botPed(p.look)) or nil
    TaskCombatPed(ped, who and who ~= 0 and who or PlayerPedId(), 0, 16)
end

local function prepare(ped, p)
    SetEntityMaxHealth(ped, 101)
    if not Entity(ped).state.pdCrowd then
        SetEntityHealth(ped, 101)
        Entity(ped).state:set('pdCrowd', true, true)
    end
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanBeTargetted(ped, false)
    SetPedFleeAttributes(ped, 0, false)
    SetPedFleeAttributes(ped, 32768, false)         -- (nor cowers by itself)
    SetPedConfigFlag(ped, 208, true)                -- no reaction to explosions
    SetPedConfigFlag(ped, 118, false)
    SetRagdollBlockingFlags(ped, RAGDOLL)
    SetPedConfigFlag(ped, 294, true)
    if p.act == 'gun' then
        GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 200, true, false)
        SetPedCurrentWeaponVisible(ped, false, true, false, false)
    end
    ClearEntityLastDamageEntity(ped)
end

local function tend(ped, i, p)
    local o = own[i]
    if not o or o.ped ~= ped then
        o = { ped = ped, jointTill = o and o.jointTill }
        own[i] = o
        prepare(ped, p)
        -- (taken over from another game as it plays: left to it)
        if p.st ~= 'before' and p.st ~= 'intro' then
            for _, d in ipairs({ dict(p.id), HIT }) do
                for _, clip in ipairs({ 'idle', 'flinch_loop', 'reach_loop', 'hit_loop_' .. bank().names[p.id], 'hit_react_die_loop_' .. bank().names[p.id] }) do
                    if IsEntityPlayingAnim(ped, d, clip, 3) then o.n, o.st, o.how, o.at, o.loop = p.n, p.st, p.how, GetGameTimer(), { d, clip } end
                end
            end
        end
    end
    if o.n ~= p.n then apply(ped, p, o) end
    local now = GetGameTimer()
    if o.after and now >= o.after.at - 50 then
        sequence(ped, o.after.list, true)
        o.after = nil
    end
    if o.fight and now >= o.fight then
        o.fight = nil
        fight(ped, p)
    end
    if o.ends and now >= o.ends and o.told ~= p.n then
        o.told = p.n
        TriggerServerEvent('pd_mission:server:crowdStep', i, p.n)
    end
    -- (knocked out of it by something: put back)
    if o.loop and not o.after and now - math.max(o.at, o.ends or 0) > 1500 and p.st ~= 'intro' and p.st ~= 'before' and not IsEntityPlayingAnim(ped, o.loop[1], o.loop[2], 3)
        and GetSequenceProgress(ped) == -1 then
        sequence(ped, { o.loop }, true)
        o.at = now
        last.again = (last.again or 0) + 1
    end
    if p.st ~= 'hurt' and p.st ~= 'combat' and p.st ~= 'out' and (HasEntityBeenDamagedByAnyPed(ped) or HasEntityBeenDamagedByAnyVehicle(ped) or IsPedRagdoll(ped)) then
        ClearEntityLastDamageEntity(ped)
        if now - (o.hurtAt or 0) > 2000 then
            o.hurtAt = now
            TriggerServerEvent('pd_mission:server:crowdStep', i, p.n, 'hurt')
        end
    end
    -- Its eyes on whoever scares it most, but not while it flinches or is beaten.
    if (p.st == 'flinch' or p.st == 'beaten') and o.lookAt then
        TaskClearLookAt(ped)
        o.lookAt = nil
    end
    if p.st == 'cower' and p.look and now - (o.lookAt or 0) > 2000 then
        o.lookAt = now
        local who = p.look > 0 and GetPlayerFromServerId(p.look) or -1
        local at = who ~= -1 and GetPlayerPed(who) or p.look < 0 and M.botPed and M.botPed(p.look) or nil
        if at and at ~= 0 then TaskLookAtEntity(ped, at, 2500, 2048, 3) end
    end
end

-- The phone in the hand of those who'd use it, on every game (their local props): there until the panic, then again as
-- it calls.
local function phoneOf(ped, i, p)
    local b = bodies[i]
    if not b then b = {} bodies[i] = b end
    local show = p.act == 'phone' and (p.st == 'before' or p.st == 'intro' and not b.dropped or p.st == 'pass' and not b.laid)
    if p.st == 'intro' and HasAnimEventFired(ped, joaat('drop')) then b.dropped = true end
    if p.st == 'pass' then
        if IsEntityPlayingAnim(ped, dict(p.id), 'pass', 3) and GetEntityAnimCurrentTime(ped, dict(p.id), 'pass') >= 0.9 then b.laid = true end
    else
        b.laid = nil
    end
    if show and not b.phone then
        if not HasModelLoaded(PHONE) then return RequestModel(PHONE) end
        local at = GetEntityCoords(ped)
        b.phone = CreateObject(PHONE, at.x, at.y, at.z, false, false, false)
        AttachEntityToEntity(b.phone, ped, GetPedBoneIndex(ped, R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, true, false, false, false, 2, true)
    elseif not show and b.phone then
        if p.st == 'intro' or p.st == 'pass' then DetachEntity(b.phone, true, true) b.lying, b.phone = b.phone, nil
        else DeleteEntity(b.phone) b.phone = nil end
    end
end

-- ---- the HUD, the voices, the alarm ------------------------------------------------------------------------------

local LOW, LOWEST = 25.0, 15.0

local function shown()
    local s, m = M.state, M.mission
    if not X or not s or not m or X.over then return false end
    return m.crowd ~= nil and s.team == m.crowd.team and s.rule == m.crowd.rule and (inZone or X.active)
end

--- The meter for the HUD, or nil: yellow, red when it is low after it has been high, flashing at the last.
function M.crowdBar()
    if not shown() then return nil end
    local red = bar <= LOW and wasHigh
    return { label = GetLabelText('MC_CRCON_L'), meter = bar / 100.0, colour = red and { 224, 50, 50 } or { 240, 200, 80 },
             off = red and bar <= LOWEST and GetGameTimer() // 250 % 2 == 0, red = red }
end

local function help(label)
    if helped[label] or IsHelpMessageBeingDisplayed() then return end
    helped[label] = true
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, 7000)
end

RegisterNetEvent('pd_mission:client:crowdSay', function(sid, list)
    if not X or X.sid ~= sid then return end
    for _, x in ipairs(list) do
        local ped = M.entity('peds', x[1])
        if ped and not IsPedDeadOrDying(ped, true) then
            if IsAnySpeechPlaying(ped) then StopCurrentPlayingSpeech(ped) end
            if type(x[2]) == 'string' then PlayPedAmbientSpeechWithVoiceNative(ped, x[2], x[3], 'SPEECH_PARAMS_FORCE_SHOUTED_CRITICAL', false)
            else PlayPain(ped, x[2], 0, false) end
            last.said = (last.said or 0) + 1
            last.line = x[2]
        end
    end
end)

local function silence()
    for _, id in ipairs(bells or {}) do
        StopSound(id)
        ReleaseSoundId(id)
    end
    if bells then ReleaseNamedScriptAudioBank('ALARM_BELL_01') end
    bells = nil
end

local function ring()
    if bells or not RequestScriptAudioBank('ALARM_BELL_01', false) then return end
    bells = {}
    for _, at in ipairs(bank().bells) do
        local id = GetSoundId()
        PlaySoundFromCoord(id, 'Bell_01', at.x, at.y, at.z, 'ALARMS_SOUNDSET', false, 0, false)
        bells[#bells + 1] = id
    end
end

local function over()
    silence()
    for _, b in pairs(bodies) do
        for _, k in ipairs({ 'phone', 'lying' }) do
            if b[k] and DoesEntityExist(b[k]) then DeleteEntity(b[k]) end
        end
    end
    if X then
        RemoveAnimDict(HIT)
        RemoveAnimDict(introDict())
        for _, p in pairs(X.peds) do RemoveAnimDict(dict(p.id)) end
    end
    X, own, bodies, shots, helped, probe = nil, {}, {}, {}, {}, {}
    bar, wasHigh, inZone, hitting, firstHit = 0.0, false, false, nil, true
end

RegisterNetEvent('pd_mission:client:crowd', function(sid, d)
    if X and (X.sid ~= sid or X.attempt ~= d.attempt) then over() end
    d.sid = sid
    X = d
    if bar > d.bar and not d.active then bar = 0.0 end
end)

-- ---- after it is lost ------------------------------------------------------------------------------------------

--- Is this player there to see the cashier hit the alarm?
local function watches(ped)
    if X.bank == 'fleeca' then
        return GetInteriorFromEntity(ped) == interior() or #(GetEntityCoords(ped) - vec3(-2962.8086, 482.2888, 14.7081)) < 50.0
    end
    return GetInteriorFromEntity(ped) == interior() and has(bank().lobby, GetRoomKeyFromEntity(ped))
end

RegisterNetEvent('pd_mission:client:crowdLost', function(sid, scene)
    local s = M.state
    if not X or X.sid ~= sid or not s or s.sid ~= sid then return end
    local ped = scene and M.entity('peds', scene.ped)
    local me = PlayerPedId()
    if s.watch or not ped or IsEntityDead(me) or not watches(me) then return TriggerServerEvent('pd_mission:server:crowdSeen', false) end
    sceneOn = true
    M.crowdScene(s, scene, ped, function() TriggerServerEvent('pd_mission:server:crowdSeen', true) end,
                 function() TriggerServerEvent('pd_mission:server:crowdRing') end,
                 function()
                     sceneOn = nil
                     TriggerServerEvent('pd_mission:server:crowdSeen', false)
                 end)
end)

-- ---- the loops -------------------------------------------------------------------------------------------------

local function on()
    local s = M.state
    if not X then return false end
    if not s or s.sid ~= X.sid or (s.attempt or 1) ~= X.attempt then over() return false end
    return true
end

local function byBank(ped, range)
    local a = bank().interior
    return #(GetEntityCoords(ped) - vec3(a[1], a[2], a[3])) < range
end

-- Every frame by the bank: shots, blows, the fear moving, what the player can't do in there.
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        if on() and M.state.phase == 'running' and byBank(ped, 60.0) then
            local list = living()
            for i, e in pairs(list) do
                lookForShots(ped, i, e)
                phoneOf(e, i, X.peds[tostring(i)])
            end
            local step = math.max(5.0, math.abs(bar - X.bar)) * GetFrameTime()
            bar = bar < X.bar and math.min(X.bar + 0.0, bar + step) or math.max(X.bar + 0.0, bar - step)
            if bar > LOW then wasHigh = true end
            if not M.state.watch and not IsEntityDead(ped) and not sceneOn then
                if inZone and not X.over then
                    DisableControlAction(0, INPUT_DUCK, true)
                    if IsPedUsingActionMode(ped) then SetPedUsingActionMode(ped, false, -1, 'DEFAULT_ACTION') end
                    if GetPedStealthMovement(ped) then SetPedStealthMovement(ped, false, 'DEFAULT_ACTION') end
                end
                hits(ped, list)
            end
            if X.alarm then ring() end
            Wait(0)
        else
            hitting = nil
            if bells and not X then silence() end
            Wait(250)
        end
    end
end)

-- Ten times a second: what the player does to them, and the hostages this game owns.
CreateThread(function()
    local sent, sentAt = '', 0
    while true do
        if on() and M.state.phase == 'running' then
            local ped = PlayerPedId()
            local list = living()
            if ready() then
                for i, e in pairs(list) do
                    if NetworkHasControlOfEntity(e) then tend(e, i, X.peds[tostring(i)]) else own[i] = nil end
                end
            end
            if not M.state.watch and not IsEntityDead(ped) and byBank(ped, 60.0) then
                inZone = entered(ped, true)
                local mine = shown()
                if mine and not X.active then help('CC_HELP1') end
                if mine and X.active then help(X.hits < 3 and 'CC_HELP3' or 'CC_HELP2') end
                local loud, minds, out, key = shouting(), felt(ped), {}, {}
                for i, e in pairs(list) do
                    local t = minds and threat(ped, i, e, loud) or T.NONE
                    if t ~= T.NONE then out[tostring(i)] = t key[#key + 1] = i .. '=' .. t end
                end
                table.sort(key)
                local off = not X.active and hostile(ped)
                local now = table.concat(key, ' ') .. (off and '!' or '')
                last.threats = now
                if now ~= sent or (now ~= '' and GetGameTimer() - sentAt > 1000) then
                    sent, sentAt = now, GetGameTimer()
                    TriggerServerEvent('pd_mission:server:crowdThreat', out, GetWeaponDamage(GetSelectedPedWeapon(ped), 0), off)
                end
            else
                inZone, sent = false, ''
            end
            Wait(100)
        else
            sent = ''
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then over() end end)

exports('devCrowd', function()
    local mine = {}
    for i, o in pairs(own) do mine[tostring(i)] = { st = o.st, n = o.n, how = o.how, loop = o.loop and o.loop[2], playing = o.loop and IsEntityPlayingAnim(o.ped, o.loop[1], o.loop[2], 3) and true or false } end
    return { crowd = X, own = mine, bar = bar, zone = inZone, shown = X and shown() or false, last = last, hitting = hitting, bells = bells and #bells or 0, clear = probe.clear, target = probe.i }
end)
