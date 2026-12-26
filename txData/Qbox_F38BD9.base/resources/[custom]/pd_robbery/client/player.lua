-- The player's side of a hold-up (Rockstar's PLAYER_ACTION_CHECKS): notices what the local player does in
-- a store (weapon out, aiming at the clerk, shooting, shouting) and reports it; shows the prompts for the
-- cash bag and the till; runs the till-by-hand scene.
-- Everything reported is checked again by the server (server/robbery.lua).

local R = Rob.rules
local DICT = 'mp_am_hold_up'
local TILL_DICT = 'oddjobs@shop_robbery@rob_till'
local ACT_RANGE = 15.0          -- how near the clerk's post the player has to be for any of this
local Q = 52                    -- INPUT_CONTEXT_SECONDARY
local E = 51                    -- INPUT_CONTEXT, as theirs (38 is INPUT_PICKUP: LB on a pad, so a pad could take nothing)
local AF_LOOPING, AF_UPPERBODY, AF_SECONDARY, AF_ADDITIVE, AF_USE_KINEMATIC_PHYSICS = 1, 16, 32, 256, 262144

-- Things in the hand that don't make a hold-up (their list).
local NOT_WEAPONS = {
    [joaat('WEAPON_UNARMED')] = true, [joaat('WEAPON_FLASHLIGHT')] = true, [joaat('WEAPON_SNOWBALL')] = true,
    [joaat('WEAPON_FLARE')] = true, [joaat('WEAPON_BALL')] = true, [joaat('OBJECT')] = true,
}
-- Their head-and-shoulders aiming pose, by the kind of gun.
local HEAD_ANIM = {
    [joaat('GROUP_PISTOL')] = 'hold_up_head_additive_pistol',
    [joaat('GROUP_MG')] = 'hold_up_head_additive_rifle', [joaat('GROUP_RIFLE')] = 'hold_up_head_additive_rifle',
    [joaat('GROUP_SHOTGUN')] = 'hold_up_head_additive_rifle', [joaat('GROUP_SNIPER')] = 'hold_up_head_additive_rifle',
    [joaat('GROUP_SMG')] = 'hold_up_head_additive_rifle',
}

local last = { armed = 0, aim = 0, shot = 0, shout = 0, rob = 0 }
local headAnim              -- the aiming pose now playing, or nil
local shotUntil = 0         -- a shot was fired: watch for it landing near the clerk until then
local busy = false          -- a request to the server is on its way, or the till scene is running
local shownHelp = {}        -- help texts shown this session
local drawnAt               -- since when a weapon is in the hand
local devAimUntil = 0       -- dev: pretend to be aiming until then
local devRobUntil = 0       -- dev: and to press E once the hands are up
local deaths = 0            -- the player's deaths: pd_core respawns them at once, so a dead ped is easily missed
AddEventHandler('pd_core:client:localPlayerDied', function()
    deaths = deaths + 1
    -- The respawn is at once: the server can miss the death and take a robber back at the PD for one who got away.
    TriggerServerEvent('pd_robbery:server:died')
end)

--- On a heist run or in a property's own copy of the world: the shops' robberies are none of theirs.
local function elsewhere() return LocalPlayer.state.pdMission ~= nil or LocalPlayer.state.pdProperty ~= nil end
Rob.elsewhere = elsewhere

--- Extra things to do every frame near a clerk (client/extras.lua): function(ctx) with ctx = { post, state,
--- ped, pos, clerk, alive, weapon, aiming, now }. One that returns true has shown its own prompt.
Rob.frame = {}

--- Is a request to the server on its way, or a scene of the player's running? Prompts wait while it is.
function Rob.busy() return busy end
Rob.help = function(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

local function claim(post, kind, arg)
    TriggerServerEvent('pd_robbery:server:claim', post.id, kind, arg)
end

local function weaponInHand(ped)
    local has, weapon = GetCurrentPedWeapon(ped, true)
    if not has or NOT_WEAPONS[weapon] then return nil end
    if not IsPedArmed(ped, 7) then return nil end
    return weapon
end

function Rob.gunInHand(ped) return weaponInHand(ped) ~= nil end

--- Their "player is in front of the ped": he has to see the gun for it to be a demand.
local function inFrontOf(ped, clerk)
    local toClerk = GetEntityCoords(clerk) - GetEntityCoords(ped)
    local facing = GetEntityForwardVector(clerk)
    return toClerk.x * facing.x + toClerk.y * facing.y < -0.1
end

local function aimingAt(ped, clerk)
    local id = cache.playerId
    if IsPlayerFreeAimingAtEntity(id, clerk) or IsPlayerTargettingEntity(id, clerk) then return true end
    if not IsPlayerFreeAiming(id) then return false end
    local offset = GetEntityCoords(clerk) - GetEntityCoords(ped)
    return math.abs(offset.x) <= R.aimRange and math.abs(offset.y) <= R.aimRange and math.abs(offset.z) <= 2.0
        and IsPedFacingPed(ped, clerk, R.aimAngle + 0.0)   -- + 0.0: an integer reaches a float parameter as ~0
end

local function talking()
    local id = cache.playerId
    return NetworkIsPlayerTalking(id) or MumbleIsPlayerTalking(id)
end

--- How loud the player is, as their script measures it (0 = quiet, 1 = shouting).
local function shoutLevel()
    local level = (NetworkGetPlayerLoudness(cache.playerId) - R.micQuiet) * R.micGain
    if level <= 0.0 and talking() then level = 0.6 end   -- voice chat that reports no loudness: talking counts
    return math.max(0.0, level)
end

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

local function helpOnce(label)
    if shownHelp[label] then return end
    shownHelp[label] = true
    help(label)
end

local function stopHeadAnim(ped)
    if headAnim then
        StopAnimTask(ped, DICT, headAnim, -8.0)
        headAnim = nil
    end
end

-- FiveM's Lua only has it under its hash: SUPPRESS_LOSING_WANTED_LEVEL_IF_HIDDEN_THIS_FRAME(player).
local function keepWantedThisFrame(player) Citizen.InvokeNative(0x4669B3ED80F24B4E, player) end

--- Bystanders in the store: living people who are neither a player nor the clerk.
local witnessCount, witnessAt = 0, 0
local function witnesses(post, clerk)
    local now = GetGameTimer()
    if now - witnessAt < 1000 then return witnessCount end
    witnessAt, witnessCount = now, 0
    for _, other in ipairs(GetGamePool('CPed')) do
        if other ~= clerk and not IsPedAPlayer(other) and IsPedHuman(other) and not IsEntityDead(other)
            and #(GetEntityCoords(other) - post.clerk.xyz) < 20.0 and (Rob.inMainRoom(post, other) or Rob.inStore(post, GetEntityCoords(other))) then
            witnessCount = witnessCount + 1
        end
    end
    return witnessCount
end

-- ---- the cash bag -------------------------------------------------------------------------------------------

local function takeBag(post)
    if busy then return end
    busy = true
    CreateThread(function()
        local amount = lib.callback.await('pd_robbery:takeBag', false, post.id)
        if amount and amount > 0 then
            -- the game pops the cash up with the change ("+$120"), as in Online (pd_core/client/money.lua)
            PlaySoundFrontend(-1, 'ROBBERY_MONEY_TOTAL', 'HUD_FRONTEND_CUSTOM_SOUNDSET', true)
        end
        busy = false
    end)
end

-- ---- the till, by hand --------------------------------------------------------------------------------------

--- The scene till for a till opened by hand: the one standing in already (the clerk's scene made it), else a
--- new one, told to the server so it goes when the shop reopens. Returns it once this client controls it.
local function standInFor(post, till, key)
    local entity = Rob.standIn(till)
    local deadline = GetGameTimer() + 1500
    if not entity then
        repeat
            entity = Rob.makeStandIn(till)
            if not entity then Wait(0) end
        until entity or GetGameTimer() > deadline
        if not entity then return nil end
        Rob.retain(entity, post)
        TriggerServerEvent('pd_robbery:server:tillProp', post.id, key, NetworkGetNetworkIdFromEntity(entity))
        return entity
    end
    while not NetworkHasControlOfEntity(entity) and GetGameTimer() < deadline do
        NetworkRequestControlOfEntity(entity)
        Wait(0)
    end
    return NetworkHasControlOfEntity(entity) and entity or nil
end

-- The camera of a till emptied by hand: the share of its 3 m it needs free, and the turns round the player tried (degrees).
local CAM_ROOM = 0.6
local CAM_TURNS = { 0, 30, -30, 60, -60, 90, -90, 120, -120 }

--- Empties a till by hand. `till`: one of Rob.tills(post); nil or the clerk's: the post's own till (only once
--- he can't), else any other till of the shop during a hold-up (ours).
local function grabTill(post, till)
    if busy then return end
    busy = true
    CreateThread(function()
        local main = not till or till.main
        local life = deaths
        local state = Rob.state(post)
        local openKey = main and 'main' or till.key
        local wasOpen = (state.open or {})[openKey]
        local key
        if main then
            key = lib.callback.await('pd_robbery:tillStart', false, post.id)
        else
            key = lib.callback.await('pd_robbery:tillsStart', false, post.id, till.pos.x, till.pos.y, till.pos.z)
        end
        if not key then
            busy = false
            return
        end
        local ped = cache.ped
        RequestAnimDict(TILL_DICT)
        RequestAnimDict(DICT)
        local deadline = GetGameTimer() + 3000
        while not (HasAnimDictLoaded(TILL_DICT) and HasAnimDictLoaded(DICT)) and GetGameTimer() < deadline do Wait(0) end
        if deaths ~= life or IsEntityDead(ped) then                -- killed before it began: the till is let go
            if main then TriggerServerEvent('pd_robbery:server:tillEnd', post.id)
            else TriggerServerEvent('pd_robbery:server:tillsEnd', post.id, key) end
            busy = false
            return
        end

        -- Their scene: stand at the till facing it, weapon away, enter / loop / exit, a hand-held camera
        -- drifting round for six seconds; money on two beats of every loop.
        till = till or Rob.mainTill(post)
        local spot = main and Rob.tillSpot(post, true) or Rob.behind(till.at, till.heading)
        local at = till and till.at or post.till
        local weapon = GetSelectedPedWeapon(ped)
        SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
        SetEntityCoords(ped, spot.x, spot.y, GetEntityCoords(ped).z - 1.0, false, false, false, false)
        SetEntityHeading(ped, GetHeadingFromVector_2d(at.x - spot.x, at.y - spot.y))
        local sequence = OpenSequenceTask()
        TaskPlayAnim(0, TILL_DICT, 'enter', 8.0, -8.0, 4000, AF_USE_KINEMATIC_PHYSICS, 0.0, false, false, false)
        TaskPlayAnim(0, TILL_DICT, 'loop', 8.0, -8.0, 4000, AF_LOOPING | AF_USE_KINEMATIC_PHYSICS, 0.0, false, false, false)
        TaskPlayAnim(0, TILL_DICT, 'exit', 8.0, -8.0, 4000, AF_USE_KINEMATIC_PHYSICS, 0.0, false, false, false)
        CloseSequenceTask(sequence)
        TaskPerformSequence(ped, sequence)
        ClearSequenceTask(sequence)
        SetPedUsingActionMode(ped, false, -1, 0)

        -- Ours (Joe, 2026-11-28: "when robbing a till yourself, should it not open?"): theirs leaves the till as
        -- the clerk's scene left it, shut if he never got to it. The till springs open as the hand reaches it:
        -- their scene till stands in for the map's and their till anim pops its drawer, from the middle of the
        -- player's reach (their enter, 0.87 s). A drawer already open (the clerk got that far) stays as it is.
        if till and not wasOpen then
            CreateThread(function()
                local entity = standInFor(post, till, openKey)
                if not entity then return end
                local reachBy = GetGameTimer() + 2000
                while GetGameTimer() < reachBy and not IsEntityDead(ped) do
                    if IsEntityPlayingAnim(ped, TILL_DICT, 'loop', 3) then break end
                    if IsEntityPlayingAnim(ped, TILL_DICT, 'enter', 3) and GetEntityAnimCurrentTime(ped, TILL_DICT, 'enter') >= 0.35 then break end
                    Wait(0)
                end
                Rob.openDrawer(till, entity)
            end)
        end

        -- Their camera drifts between two points 3 m in front of the player: at the mask stall (emptied from the
        -- front) that is inside the stall, and the shot went dark (2026-11-29). With something in between it comes in
        -- to 0.3 m short of it: by the same share all the way along its path, measured at five points of it. Each end
        -- used to come in by itself, so where only one was blocked the camera rushed in or out over the six seconds,
        -- and nothing looked at the way between (Joe, 2026-12-12: "the camera goes weird robbing the second till").
        -- Where that leaves less than CAM_ROOM of the way (a wall right in front of the till: 0.5 m from the player's
        -- face at Pillbox Hill's third till, 2026-12-24), the path is swung round the player to the nearest side
        -- that has the room, or the one with the most.
        local FROM, TO = vec3(-0.1878, 3.0635, 0.68), vec3(-1.0346, 2.9183, 0.68)
        local near = 0.0
        local eye = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.0, 0.6)
        local from, to = FROM, TO
        for _, turn in ipairs(CAM_TURNS) do
            local c, s = math.cos(math.rad(turn)), math.sin(math.rad(turn))
            local a = vec3(FROM.x * c - FROM.y * s, FROM.x * s + FROM.y * c, FROM.z)
            local b = vec3(TO.x * c - TO.y * s, TO.x * s + TO.y * c, TO.z)
            local share = 1.0
            for i = 0, 4 do
                local o = a + (b - a) * (i / 4)
                local spotAt = GetOffsetFromEntityInWorldCoords(ped, o.x, o.y, o.z)
                local ray = StartExpensiveSynchronousShapeTestLosProbe(eye.x, eye.y, eye.z, spotAt.x, spotAt.y, spotAt.z, 1 | 16, ped, 7)
                local _, hit, stop = GetShapeTestResult(ray)
                if hit == 1 then share = math.min(share, (#(stop - eye) - 0.3) / #(spotAt - eye)) end
            end
            if share > near then near, from, to = share, a, b end
            if near >= CAM_ROOM then break end
        end
        near = math.max(0.25, near)
        local function clear(o) return o.x * near, o.y * near, 0.6 + (o.z - 0.6) * near end
        local camFrom = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
        local fx, fy, fz = clear(from)
        AttachCamToEntity(camFrom, ped, fx, fy, fz, true)
        PointCamAtEntity(camFrom, ped, -0.0129, 0.0927, 0.3008, true)
        SetCamFov(camFrom, 35.0)
        ShakeCam(camFrom, 'HAND_SHAKE', 0.1)
        local camTo = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
        local tx, ty, tz = clear(to)
        AttachCamToEntity(camTo, ped, tx, ty, tz, true)
        PointCamAtEntity(camTo, ped, -0.0574, 0.1074, 0.3008, true)
        SetCamFov(camTo, 35.0)
        ShakeCam(camTo, 'HAND_SHAKE', 0.1)
        SetCamActive(camFrom, true)
        RenderScriptCams(true, false, 0, true, false)
        SetCamActiveWithInterp(camTo, camFrom, 6000, 1, 1)

        local started, grabbing, inBeat = GetGameTimer(), false, false
        while GetGameTimer() - started < 6000 and deaths == life and not IsEntityDead(ped) do
            DisableAllControlActions(0)
            if IsEntityPlayingAnim(ped, TILL_DICT, 'loop', 3) then
                local t = GetEntityAnimCurrentTime(ped, TILL_DICT, 'loop')
                local beat = (t > 0.374 and t <= 0.484) or (t > 0.824 and t <= 0.92)
                if beat and not inBeat and not grabbing then
                    grabbing = true
                    CreateThread(function()
                        local amount
                        if main then amount = lib.callback.await('pd_robbery:tillGrab', false, post.id)
                        else amount = lib.callback.await('pd_robbery:tillsGrab', false, post.id, key) end
                        if amount and amount > 0 then
                            PlaySoundFrontend(-1, 'ROBBERY_MONEY_TOTAL', 'HUD_FRONTEND_CUSTOM_SOUNDSET', true)
                        end
                        grabbing = false
                    end)
                end
                inBeat = beat
            end
            Wait(0)
        end

        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(camFrom, false)
        DestroyCam(camTo, false)
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
        if deaths == life and not IsEntityDead(ped) then
            ClearPedTasks(ped)
            if weapon ~= joaat('WEAPON_UNARMED') then SetCurrentPedWeapon(ped, weapon, true) end
            SetPedUsingActionMode(ped, true, -1, 0)
        end
        if main then TriggerServerEvent('pd_robbery:server:tillEnd', post.id)
        else TriggerServerEvent('pd_robbery:server:tillsEnd', post.id, key) end
        RemoveAnimDict(TILL_DICT)
        busy = false
    end)
end

-- ---- every frame near a clerk -------------------------------------------------------------------------------

--- Is the player standing where a till is emptied from (their IS_ENTITY_AT_COORD with <<0.5, 0.5, 1.0>>; ours a
--- little wider across)?
local function atSpot(pos, spot)
    return math.abs(pos.x - spot.x) <= 0.6 and math.abs(pos.y - spot.y) <= 0.6 and math.abs(pos.z - spot.z) <= 1.2
end

--- Ours (Joe, 2026-11-29: "a little blue floating arrow above the bag just to show it can be picked up"): Online's
--- bag only has the pickup glow. The arrow is the one their scripts float over an object to fetch
--- (DRAW_MARKER_ABOVE_BOUNTY_TARGET in am_treasurehunt.sch: MARKER_ARROW turned to point down, bobbing, facing the
--- camera), at a bag's size, in the HUD's blue, a little over the top of the bag. Their alpha (100) over a shop's
--- brown counter read as a muddy yellow: it is drawn at 200.
local ARROW_SIZE, ARROW_ABOVE, ARROW_ALPHA = 0.3, 0.35, 200
local ARROW_R, ARROW_G, ARROW_B = 93, 182, 229     -- HUD_COLOUR_BLUE (what GetHudColour(9) answers in the dev bridge)

local function bagArrow(post, state)
    if state.bag ~= 'ready' or state.state == 'emptying' then return end
    local bag = Rob.prop(post, 'bag')
    if not bag or not IsEntityVisible(bag) then return end
    local c = GetEntityCoords(bag)
    local _, top = GetModelDimensions(GetEntityModel(bag))
    DrawMarker(2, c.x, c.y, c.z + top.z + ARROW_ABOVE, 0.0, 0.0, 0.0, 180.0, 0.0, 0.0, ARROW_SIZE, ARROW_SIZE, ARROW_SIZE,
        ARROW_R, ARROW_G, ARROW_B, ARROW_ALPHA, true, true, 2, false, nil, nil, false)
end

--- What a robber who aims at the clerk can tell them (server/orders.lua). E and the second key are also the gun's
--- torch and taking cover: off while the prompt is up.
AddTextEntry('PDROB_ROB', 'Press ~INPUT_CONTEXT~ to rob the shop.')
AddTextEntry('PDROB_STUBBORN', 'They won\'t do it. A shot near them may change their mind.')
AddTextEntry('PDROB_OUT_DOWN', 'Press ~INPUT_CONTEXT~ to send them out into the open.~n~Press ~INPUT_CONTEXT_SECONDARY~ to put them on their knees.')
AddTextEntry('PDROB_DOWN', 'Press ~INPUT_CONTEXT_SECONDARY~ to put them on their knees.')
AddTextEntry('PDROB_OUT_UP', 'Press ~INPUT_CONTEXT~ to send them out into the open.~n~Press ~INPUT_CONTEXT_SECONDARY~ to let them stand up.')
AddTextEntry('PDROB_UP', 'Press ~INPUT_CONTEXT_SECONDARY~ to let them stand up.')
local INPUT_COVER, INPUT_WEAPON_SPECIAL_TWO = 44, 54

--- The prompts' keys are also the ones to take cover and for the gun's torch: not while a prompt is up.
local function onlyPrompt()
    DisableControlAction(0, INPUT_COVER, true)
    DisableControlAction(0, INPUT_WEAPON_SPECIAL_TWO, true)
end

local function orders(post, state, clerk)
    if busy or (state.state ~= 'held' and state.state ~= 'handsup') then return end
    -- A customer they hold up is right in the crosshair: the keys are for that one (client/street.lua).
    local now = GetGameTimer()
    if Rob.streetAt and now - Rob.streetAt < 100 then return end
    Rob.ordersAt = now
    onlyPrompt()
    if state.state == 'held' then
        if state.stubborn then return help('PDROB_STUBBORN') end
        help('PDROB_ROB')
        if IsControlJustPressed(0, E) then claim(post, 'rob', witnesses(post, clerk)) end
        return
    end
    local canSend = post.open and not state.out
    help(state.down and (canSend and 'PDROB_OUT_UP' or 'PDROB_UP') or canSend and 'PDROB_OUT_DOWN' or 'PDROB_DOWN')
    if canSend and IsControlJustPressed(0, E) then claim(post, 'order', 1)
    elseif IsControlJustPressed(0, Q) then claim(post, 'order', 2) end
end

--- True when one of them is up.
local function prompts(post, state, ped, pos)
    if busy then return true end
    -- Ours: every other till of the shop, by hand, any time during the hold-up (client/tills.lua finds them).
    if state.state ~= 'idle' and state.state ~= 'wary' and state.state ~= 'held' and state.state ~= 'standoff' then
        local taken = state.tills or {}
        local count = 0
        for _ in pairs(taken) do count = count + 1 end
        for _, till in ipairs(Rob.tills(post)) do
            -- 'full' again: somebody was cut short at it, and what is left can be taken.
            local was = taken[till.key]
            if not till.main and (was == 'full' or not was and count < Rob.MAX_TILLS) and atSpot(pos, Rob.behind(till.at, till.heading)) then
                help('FHU_MANR')
                if IsControlJustPressed(0, E) and not IsPedInAnyVehicle(ped, false) then grabTill(post, till) end
                return true
            end
        end
    end
    -- The bag on the counter.
    if state.bag == 'ready' and state.state ~= 'emptying' then
        local bag = Rob.prop(post, 'bag')
        local at = bag and GetEntityCoords(bag) or post.scene.xyz
        if #(pos - at) <= 1.9 then
            help('FHU_MANR')    -- "Press E to take cash."
            if IsControlJustPressed(0, E) then takeBag(post) end
            return true
        end
        return false
    end
    -- The till, when the clerk can't empty it any more.
    if state.till == 'full' and (state.state == 'dead' or state.state == 'flee') then
        local spot = Rob.tillSpot(post, true)
        if atSpot(pos, spot) then
            help('FHU_MANR')
            if IsControlJustPressed(0, E) and not IsPedInAnyVehicle(ped, false) then grabTill(post, Rob.mainTill(post)) end
            return true
        elseif Rob.inMainRoom(post, ped) then
            helpOnce('FHU_HELPM')   -- "The store clerk is no longer able to empty the register..."
        end
    end
end

CreateThread(function()
    RequestAnimDict(DICT)
    while true do
        local post, clerk = Rob.near()
        local ped = cache.ped
        local pos = GetEntityCoords(ped)
        if not post or #(pos - post.clerk.xyz) > ACT_RANGE or IsEntityDead(ped) or elsewhere() then
            stopHeadAnim(ped)
            Wait(400)
        else
            local state = Rob.state(post)
            local now = GetGameTimer()
            local alive = clerk and not IsEntityDead(clerk)
            local weapon = clerk and weaponInHand(ped)      -- shots count with a dead clerk too: the one that killed him
            local aiming = false
            if not weapon then drawnAt = nil elseif not drawnAt then drawnAt = now end

            if weapon and (Rob.inMainRoom(post, ped) or Rob.inStore(post, pos)) then
                -- Just drawn, the server may not see it yet and drops the report: again soon, not 1.5 s later.
                if alive and now - last.armed >= (now - drawnAt < 1000 and 300 or 1500) then
                    last.armed = now
                    claim(post, 'armed')
                end

                aiming = alive and aimingAt(ped, clerk) and not IsPauseMenuActive()
                if aiming then Rob.clerkAimedAt = now end       -- not somebody else near them (client/street.lua)
                if aiming and now - last.aim >= 400 then
                    -- The first time it is the demand, and he has to see the gun (or hear the player) for that.
                    local demanding = state.state == 'idle' or state.state == 'wary'
                    if not demanding or inFrontOf(ped, clerk) or talking() then
                        last.aim = now
                        claim(post, 'aim', demanding and witnesses(post, clerk) or nil)
                    end
                end

                -- A shot is watched for 300 ms (did it land near him?), then reported either way. Reported on the
                -- first frame past the watch, not in a window at its end: a slow frame could skip that window.
                if IsPedShooting(ped) and shotUntil == 0 then shotUntil = now + 300 end
                if shotUntil > 0 and now > shotUntil + 1000 then shotUntil = 0 end   -- left over from a put-away gun
                if shotUntil > 0 and now - last.shot >= 300 then
                    local c = post.clerk
                    -- (+ 0.0: a Lua integer passed to a float parameter reaches the native as ~0)
                    local nearClerk = IsBulletInArea(c.x, c.y, c.z, R.shotRange + 0.0, true)
                        or HasBulletImpactedInArea(c.x, c.y, c.z, R.shotRange + 0.0, true, true)
                    if nearClerk or now >= shotUntil then
                        last.shot, shotUntil = now, 0
                        -- bit 1: it landed near him; bit 2: it was loud (no silencer)
                        claim(post, 'shot', (nearClerk and 1 or 0) + (IsPedCurrentWeaponSilenced(ped) and 0 or 2))
                    end
                end
            end

            if now < devAimUntil and alive and now - last.aim >= 400 then
                last.aim = now
                claim(post, 'aim')
            end
            if now < devRobUntil and state.state == 'held' and not state.stubborn and now - last.rob >= 350 then
                last.rob = now
                claim(post, 'rob')
            end

            -- Shouting hurries him up.
            if alive and (state.state == 'emptying' or state.state == 'handsup') and now - last.shout >= 450 then
                local level = shoutLevel()
                if level > 0.05 then
                    last.shout = now
                    claim(post, 'shout', level)
                end
            end

            -- Their aiming pose.
            if aiming and not IsPedShooting(ped) and HasAnimDictLoaded(DICT) then
                local wanted = HEAD_ANIM[GetWeapontypeGroup(weapon)]
                if wanted and headAnim ~= wanted then
                    stopHeadAnim(ped)
                    headAnim = wanted
                    TaskPlayAnim(ped, DICT, wanted, 8.0, -8.0, -1, AF_LOOPING | AF_UPPERBODY | AF_SECONDARY | AF_ADDITIVE, 0.0, false, false, false)
                end
            elseif headAnim then
                stopHeadAnim(ped)
            end

            -- What the game tells a first-time robber.
            if state.state == 'emptying' and state.robber == cache.serverId then
                if not shownHelp.FHU_HELP3 then
                    helpOnce('FHU_HELP3')       -- "Shout through your headset to make the store clerk fill the bag..."
                elseif not shownHelp.FHU_HELP4 and not IsHelpMessageBeingDisplayed() then
                    helpOnce('FHU_HELP4')       -- "Wait for the store clerk to empty the register..."
                end
            end

            local handled = false
            if not busy then
                local ctx = { post = post, state = state, ped = ped, pos = pos, clerk = clerk, alive = alive,
                    weapon = weapon, aiming = aiming or now < devAimUntil, now = now }
                for i = 1, #Rob.frame do
                    if Rob.frame[i](ctx) then handled = true end
                end
            end
            bagArrow(post, state)       -- every frame, whatever prompt is up
            if handled then Rob.promptAt = now
            else
                if prompts(post, state, ped, pos) then
                    Rob.promptAt = now
                    onlyPrompt()
                elseif aiming then orders(post, state, clerk) end
            end

            -- As theirs: the stars don't fade while the robber is still standing in the store.
            if state.state ~= 'idle' and GetPlayerWantedLevel(cache.playerId) > 0 and Rob.inMainRoom(post, ped) then
                keepWantedThisFrame(cache.playerId)
            end
            Wait(0)
        end
    end
end)

-- ---- dev hooks (the server checks everything these send, as it does for the real thing) ------------------------

exports('devClaim', function(kind, arg)
    local post = Rob.near()
    if not post then return false end
    claim(post, kind, arg)
    if kind == 'aim' then devRobUntil = GetGameTimer() + 1500 end      -- the whole demand, E included
    return true
end)
--- Aims for `ms`, and presses E when the hands go up, unless `onlyAim`.
exports('devAim', function(ms, onlyAim)
    devAimUntil = GetGameTimer() + (ms or 1000)
    if not onlyAim then devRobUntil = devAimUntil end
    return true
end)
exports('devTake', function()
    local post = Rob.near()
    return post and lib.callback.await('pd_robbery:takeBag', false, post.id) or false
end)
exports('devTill', function(index)
    local post = Rob.near()
    if not post then return false end
    grabTill(post, index and Rob.tills(post)[index] or Rob.mainTill(post))
    return true
end)
exports('devTillSpot', function()
    local post = Rob.near()
    return post and Rob.tillSpot(post, true) or false
end)
