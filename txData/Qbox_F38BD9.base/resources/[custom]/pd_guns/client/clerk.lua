-- The clerk behind the counter: his manner as a shopkeeper. He idles, greets you when you walk in,
-- comments on what you look at, reacts to a purchase and says goodbye. Position, animations and speech
-- contexts are the ones Rockstar's shop script uses.
--
-- The ped itself is pd_robbery's while that resource runs: one clerk everybody sees, who can be held
-- up, shot and searched. This file then only gives him his manner, and only while he is serving (not
-- during a robbery); animations and looks are applied by the client simulating him, speech is each
-- player's own. Without pd_robbery every client makes its own clerk here, invincible and deaf to threats.

local SPAWN_RANGE = 40.0
local DICT = 'random@shop_gunstore'
local SPEECH = 'SPEECH_PARAMS_FORCE'
local BROWSE_LINE_DELAY_MS = { 3000, 6000 }   -- how long you look at a kind of weapon before he comments
local BROWSE_LINE_GAP_MS = { 25000, 40000 }   -- quiet time after a comment
local BANTER_GAP_MS = { 30000, 55000 }        -- small talk while you stand around
local LOOK_MS = { 9000, 12000 }

-- Weapon groups on the wall (the script's group numbers) by what the clerk calls them.
local PISTOL_GROUPS = { [8] = true, [18] = true, [20] = true }
local BIG = {
    WEAPON_RPG = true, WEAPON_GRENADELAUNCHER = true, WEAPON_MINIGUN = true, WEAPON_HOMINGLAUNCHER = true,
    WEAPON_RAYMINIGUN = true, WEAPON_RAYCARBINE = true, WEAPON_COMPACTLAUNCHER = true, WEAPON_RAILGUNXM3 = true,
}

local clerk       -- { ped, shop, shared, owner } for the shop the player is near
local nearShop    -- the shop whose clerk range the player is in
local browsing    -- the shop being browsed, or nil
local inside = false
local greeted, saidGoodbye = false, true
local busyUntil = 0     -- a reaction animation is playing until then
local nextIdleVariation, nextBanter, nextLook = 0, 0, 0
local lookStage = 0
local focusPos, focusClass, focusSince, nextBrowseLine = nil, nil, 0, 0
local lastWeaponWarning = 0

local function between(range) return math.random(range[1], range[2]) end

function Guns.clerkPed() return clerk and clerk.ped or nil end

local function alive()
    return clerk and DoesEntityExist(clerk.ped)
end

local SAY_TRIES, SAY_CHECK_MS = 8, 150
local saying = 0

local function say(context)
    if not alive() then return end
    -- Not every clerk voice has every line (no remark about throwables): the general browsing line then.
    if not DoesContextExistForThisPed(clerk.ped, context, false) then
        if not context:find('^SHOP_BROWSE') then return end
        context = 'SHOP_BROWSE'
    end
    -- The first line after walking in often doesn't take (his greeting was silent, 2026-12-25): again until it does.
    saying = saying + 1
    local mine, ped = saying, clerk.ped
    CreateThread(function()
        for _ = 1, SAY_TRIES do
            PlayPedAmbientSpeechNative(ped, context, SPEECH)
            Wait(SAY_CHECK_MS)
            if mine ~= saying or not alive() or clerk.ped ~= ped or IsAnySpeechPlaying(ped) then return end
        end
    end)
end

--- The words for a line of his (pd_robbery/shared/lines.lua), where the clerk is pd_robbery's.
local function text(moment)
    if clerk and clerk.shared then exports.pd_robbery:clerkText(clerk.ped, moment) end
end

--- May this client move him? Always for a clerk of its own; a shared one only while it simulates him.
local function mine()
    return clerk ~= nil and (not clerk.shared or (clerk.owner and true or false))   -- natives answer 1 for true here
end

local function play(name, loop)
    if not alive() or not mine() then return 0 end
    TaskPlayAnim(clerk.ped, DICT, name, 4.0, -4.0, -1, loop and 1 or 0, 0.0, false, false, false)
    return math.floor(GetAnimDuration(DICT, name) * 1000)
end

--- A one-off animation, then back to the idle loop (the thread below restarts it).
local function react(name)
    if not alive() then return end
    busyUntil = GetGameTimer() + play(name, false)
end

--- A speech line for a shop, for refusals that happen before any session exists.
function Guns.clerkSay(shop, context)
    if clerk and clerk.shop == shop then say(context) end
end

function Guns.clerkSold()
    say('SHOP_SELL')
    react(math.random(2) == 1 and '_positive_a' or '_idle_a')
end

function Guns.clerkBrowsing(shop)
    browsing = shop
    focusPos, focusClass = nil, nil
    if alive() and mine() and not shop then TaskLookAtEntity(clerk.ped, cache.ped, -1, 2048, 3) end
end

local function classOf(key, group)
    local weapon = Guns.weapons[key]
    if not weapon then return nil end
    if weapon.kind == 'armour' then return 'SHOP_BROWSE_ARMOUR' end
    if weapon.kind == 'melee' then return 'SHOP_BROWSE_MELEE' end
    if weapon.kind == 'nade' then return 'SHOP_BROWSE_THROWN' end
    if BIG[key] then return 'SHOP_BROWSE_BIG' end
    if PISTOL_GROUPS[group] then return 'SHOP_BROWSE' end
    if weapon.kind == 'gun' then return 'SHOP_BROWSE_GUN' end
    return nil
end

--- The gun being looked at changed.
function Guns.clerkFocus(key, group, pos)
    focusPos = pos
    local class = classOf(key, group)
    if class ~= focusClass then
        focusClass, focusSince = class, GetGameTimer() + between(BROWSE_LINE_DELAY_MS)
    end
    nextLook = math.min(nextLook, GetGameTimer() + math.random(400, 600)) -- glance over soon
    lookStage = 1
end

local spawning = false

local function spawn(shop)
    if spawning then return end
    spawning = true
    local model = joaat(shop.clerk.model)
    RequestModel(model)
    RequestAnimDict(DICT)
    local deadline = GetGameTimer() + 8000
    while not (HasModelLoaded(model) and HasAnimDictLoaded(DICT)) and GetGameTimer() < deadline do Wait(50) end
    spawning = false
    if not HasModelLoaded(model) or nearShop ~= shop or (clerk and DoesEntityExist(clerk.ped)) then return end   -- gone meanwhile
    local p = shop.clerk.pos
    local ped = CreatePed(4, model, p.x, p.y, p.z, p.w, false, false)
    SetModelAsNoLongerNeeded(model)
    if not DoesEntityExist(ped) then return end
    SetEntityAsMissionEntity(ped, true, true)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedCanBeTargetted(ped, false)
    SetPedDiesWhenInjured(ped, false)
    SetPedKeepTask(ped, true)
    SetEntityCoordsNoOffset(ped, p.x, p.y, p.z + 1.0, false, false, false)
    SetEntityHeading(ped, p.w)
    FreezeEntityPosition(ped, true)
    clerk = { ped = ped, shop = shop }
    inside, greeted, saidGoodbye = false, false, true
    busyUntil, nextIdleVariation = 0, GetGameTimer() + math.random(8000, 16000)
    play('_idle', true)
end

local function despawn()
    if clerk and not clerk.shared and DoesEntityExist(clerk.ped) then DeleteEntity(clerk.ped) end
    clerk = nil
end

local function robberyRuns()
    return GetResourceState('pd_robbery') == 'started'
end

local lastShared        -- pd_robbery's clerk as this file last took him on

local function inRoom(shop) return (GetRoomKeyFromEntity(cache.ped) & 0xFFFFFFFF) == shop.room end

--- With pd_robbery running, the clerk is its ped: take him on while he is serving, let go of him otherwise.
local function followShared()
    if not nearShop or not robberyRuns() then
        if clerk and clerk.shared then clerk = nil end
        return
    end
    if clerk and not clerk.shared then despawn() end    -- our own stand-in makes way
    local at = nearShop.clerk.pos
    local ped, serving, owner = exports.pd_robbery:clerkAt(vec3(at.x, at.y, at.z + 1.0), 3.0)
    if not ped or not serving then
        clerk = nil
        return
    end
    if not clerk or clerk.ped ~= ped then
        RequestAnimDict(DICT)
        clerk = { ped = ped, shop = nearShop, shared = true }
        -- The same clerk, serving again after a gun was out, with the player in his shop all along: they have been
        -- greeted (he said "come on in" after every warning, 2026-12-25).
        if not (ped == lastShared and inside and inRoom(nearShop)) then inside, greeted, saidGoodbye = false, false, true end
        lastShared = ped
        busyUntil, nextIdleVariation = 0, GetGameTimer() + math.random(8000, 16000)
    end
    clerk.owner = owner
end

for _, shop in ipairs(Guns.shops) do
    local point = lib.points.new({ coords = shop.clerk.pos.xyz, distance = SPAWN_RANGE, shop = shop })
    function point:onEnter()
        local s = self.shop
        nearShop = s
        CreateThread(function()
            despawn()
            if not robberyRuns() then spawn(s) end
        end)
    end
    function point:onExit()
        if nearShop == self.shop then nearShop = nil end
        if clerk and clerk.shop == self.shop then despawn() end
    end
end

-- What he does, a few times a second.
CreateThread(function()
    while true do
        Wait(250)
        followShared()
        if alive() and HasAnimDictLoaded(DICT) then
            local ped, player = clerk.ped, cache.ped
            local now = GetGameTimer()
            local wasInside = inside
            inside = inRoom(clerk.shop)

            -- Animations: reactions play once, then the idle loop with a variation now and then.
            if now >= busyUntil and not IsEntityPlayingAnim(ped, DICT, '_idle', 3) then
                play('_idle', true)
            end
            if now >= busyUntil and now >= nextIdleVariation then
                nextIdleVariation = now + math.random(12000, 24000)
                react(math.random(2) == 1 and '_idle_a' or '_idle_b')
            end

            if inside and not wasInside then
                if mine() then TaskLookAtEntity(ped, player, -1, 2048, 3) end
                if not greeted then
                    greeted, saidGoodbye = true, false
                    -- a mask, or a gun out: pd_robbery's warning instead of a greeting
                    local unwelcome = clerk.shared and exports.pd_robbery:unwelcome()
                    if not unwelcome and GetPlayerWantedLevel(PlayerId()) > 0 then
                        say('SHOP_NO_COPS')
                        text('noCops')
                    elseif not unwelcome then
                        say('SHOP_GREET')
                        text('greet')
                        react('_greeting')
                    end
                    nextBanter = now + between(BANTER_GAP_MS)
                end
            elseif wasInside and not inside then
                if mine() then TaskClearLookAt(ped) end
                if greeted and not saidGoodbye then
                    saidGoodbye = true
                    say('SHOP_GOODBYE')
                    text('bye')
                    react('_positive_goodbye')
                    SetTimeout(30000, function() greeted = false end) -- he greets again if you come back later
                end
            end

            if inside and not browsing then
                -- A gun in your hand or shots fired get a remark (pd_robbery's clerk has his own, for everybody in the
                -- shop to read); otherwise small talk now and then.
                if not clerk.shared and now - lastWeaponWarning > 20000 and IsPedArmed(player, 6) then
                    lastWeaponWarning = now
                    say(IsPedShooting(player) and 'SHOP_SHOOTING' or 'SHOP_NO_WEAPON')
                elseif now >= nextBanter and not IsAnySpeechPlaying(ped) then
                    nextBanter = now + between(BANTER_GAP_MS)
                    say('SHOP_BANTER')
                end
            end

            if browsing == clerk.shop then
                -- He looks at the gun you picked, then back at you (the camera), in turns.
                if now >= nextLook and mine() then
                    local hold = between(LOOK_MS)
                    nextLook = now + hold
                    if lookStage > 0 and focusPos then
                        TaskLookAtCoord(ped, focusPos.x, focusPos.y, focusPos.z, hold + 1000, 2048, 3)
                        lookStage = 0
                    else
                        local cam = GetFinalRenderedCamCoord()
                        TaskLookAtCoord(ped, cam.x, cam.y, cam.z, hold + 1000, 2048, 3)
                        lookStage = 1
                    end
                end
                if focusClass and now >= focusSince and now >= nextBrowseLine and not IsAnySpeechPlaying(ped) then
                    nextBrowseLine = now + between(BROWSE_LINE_GAP_MS)
                    focusSince = now + between(BROWSE_LINE_GAP_MS)
                    say(focusClass)
                end
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then despawn() end
end)

exports('devClerk', function()
    if not alive() then return false end
    return {
        shop = clerk.shop.id, coords = GetEntityCoords(clerk.ped), heading = GetEntityHeading(clerk.ped), inside = inside,
        idle = IsEntityPlayingAnim(clerk.ped, DICT, '_idle', 3), speaking = IsAnySpeechPlaying(clerk.ped), greeted = greeted,
    }
end)
exports('devClerkSay', function(context) say(context) return alive() and true or false end)
