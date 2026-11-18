-- After the register: demanding the safe code (he writes a note), the clerk who goes for his gun, and
-- searching him. Both halves are here: what the clerk does on the client simulating him, and the
-- player's prompts. The server decides everything (server/extras.lua).

local R = Rob.rules
local E = 38
local WRITING = 'CODE_HUMAN_MEDIC_TIME_OF_DEATH'    -- a scenario: he takes out a notepad and writes
local SEARCH_DICT, SEARCH_ANIM = 'anim@gangops@facility@servers@bodysearch@', 'player_search'
local CM_DEFENSIVE, CA_ALWAYS_FIGHT = 1, 46

-- A clerk who fights hates players but is on good terms with the police (their rgFM_AiHatePlyrLikeCops):
-- in a plain "hates the player" group the cops who turn up for the robbery shoot him as well.
-- Relationship groups are each client's own, so every client sets this up.
local _, HOSTILE = AddRelationshipGroup('PD_ROB_CLERK')
SetRelationshipBetweenGroups(5, HOSTILE, joaat('PLAYER'))
SetRelationshipBetweenGroups(5, joaat('PLAYER'), HOSTILE)
SetRelationshipBetweenGroups(1, HOSTILE, joaat('COP'))
SetRelationshipBetweenGroups(1, joaat('COP'), HOSTILE)

AddTextEntry('PDROB_CODE', 'Press ~INPUT_CONTEXT~ to demand the safe code.')
AddTextEntry('PDROB_SEARCH', 'Press ~INPUT_CONTEXT~ to search him.')

local behaviours = Rob.behaviours
local searched = {}     -- post id -> true once this player has searched its clerk (until the store reopens)

local function notify(text, kind)
    lib.notify({ id = 'pd_robbery_extra', type = kind or 'inform', description = text })
end

-- ---- the clerk ------------------------------------------------------------------------------------------------

--- Gives him his weapon and makes him fight the way their script sets him up: defensive, around his counter.
local function armUp(ped, post, arms)
    local weapon = joaat(arms.weapon)
    if HasPedGotWeapon(ped, weapon, false) then return weapon, false end
    ClearFacialIdleAnimOverride(ped)
    GiveWeaponToPed(ped, weapon, 25000, false, true)
    SetCurrentPedWeapon(ped, weapon, true)
    SetPedAccuracy(ped, arms.accuracy)
    SetPedRelationshipGroupHash(ped, HOSTILE)
    SetPedCombatMovement(ped, CM_DEFENSIVE)
    SetPedSphereDefensiveArea(ped, post.clerk.x, post.clerk.y, post.clerk.z, 20.0, false, false)
    SetPedCombatAttributes(ped, CA_ALWAYS_FIGHT, true)
    SetPedKeepTask(ped, true)
    return weapon, true
end

local function fighting(ped)
    return IsPedInCombat(ped, 0) or Rob.taskActive(ped, 'SCRIPT_TASK_COMBAT_HATED_TARGETS_AROUND_PED')
end

--- He goes for his gun.
function behaviours.attack(ped, post, state)
    Rob.endScene(post, state)
    if not state.arms or IsPedRagdoll(ped) then return end
    local _, fresh = armUp(ped, post, state.arms)
    if fresh or not fighting(ped) then
        ClearPedTasks(ped)
        TaskCombatHatedTargetsAroundPed(ped, 20.0, 0)
    end
end

-- Running for the back room with a gun on him: he turns round there and fights (their sequence).
local baseFlee = behaviours.flee
function behaviours.flee(ped, post, state)
    if not state.arms then return baseFlee(ped, post, state) end
    Rob.endScene(post, state)
    if IsPedRagdoll(ped) then return end
    local _, fresh = armUp(ped, post, state.arms)
    if fresh then
        local c = post.cower
        ClearPedSecondaryTask(ped)
        local sequence = OpenSequenceTask()
        TaskFollowNavMeshToCoord(0, c.x, c.y, c.z, 2.0, -1, 0.25, 0, (c.w + 180.0) % 360.0)
        TaskSwapWeapon(0, true)
        TaskCombatHatedTargetsAroundPed(0, 20.0, 0)
        CloseSequenceTask(sequence)
        TaskPerformSequence(ped, sequence)
        ClearSequenceTask(sequence)
        SetPedKeepTask(ped, true)
    elseif not fighting(ped) and not Rob.taskActive(ped, 'SCRIPT_TASK_PERFORM_SEQUENCE') then
        TaskCombatHatedTargetsAroundPed(ped, 20.0, 0)
    end
end

-- Hands up, except while he writes the safe code down.
local baseHandsup = behaviours.handsup
function behaviours.handsup(ped, post, state)
    if state.act == 'writing' and not Rob.sceneRunning(state) then
        if not IsPedUsingScenario(ped, WRITING) then
            ClearPedTasks(ped)
            TaskStartScenarioInPlace(ped, WRITING, 0, true)
        end
        return
    end
    if IsPedUsingScenario(ped, WRITING) then ClearPedTasks(ped) end
    baseHandsup(ped, post, state)
end

-- ---- the player -----------------------------------------------------------------------------------------------

local function demand(post)
    Rob.setBusy(true)
    CreateThread(function()
        local answer = lib.callback.await('pd_robbery:demandCode', false, post.id)
        if answer == 'writing' then
            notify('He is writing it down.')
        elseif answer == 'dontknow' then
            notify('He says he doesn\'t know the code.')
        elseif answer == 'already' then
            notify('He says he already gave it to you.')
        elseif answer == 'nosafe' then
            notify('There is no safe in this store.')
        end
        Wait(600)
        Rob.setBusy(false)
    end)
end

RegisterNetEvent('pd_robbery:client:note', function(ok)
    if ok then
        PlaySoundFrontend(-1, 'PICK_UP', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
        notify('He hands you a note with the safe code.', 'success')
    else
        notify('You have no room for the note.', 'error')
    end
end)

local function weaponName(name)
    local label = GetLabelText(('WT_%s'):format(name:gsub('^WEAPON_', '')))
    if label and label ~= 'NULL' then return label end
    return name:gsub('^WEAPON_', ''):lower()
end

local function search(post, clerk)
    Rob.setBusy(true)
    CreateThread(function()
        if not lib.callback.await('pd_robbery:searchStart', false, post.id) then
            Rob.setBusy(false)
            return
        end
        local ped = cache.ped
        RequestAnimDict(SEARCH_DICT)
        local deadline = GetGameTimer() + 2000
        while not HasAnimDictLoaded(SEARCH_DICT) and GetGameTimer() < deadline do Wait(0) end
        -- Both hands are needed: the weapon is put away for the search and taken out again after.
        local inHand = GetSelectedPedWeapon(ped)
        SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
        TaskTurnPedToFaceEntity(ped, clerk, 500)
        Wait(300)
        TaskPlayAnim(ped, SEARCH_DICT, SEARCH_ANIM, 4.0, -4.0, -1, 1 | 16, 0.0, false, false, false)
        local started, aborted = GetGameTimer(), false
        while GetGameTimer() - started < R.searchMs do
            DisableControlAction(0, 24, true)   -- attack
            DisableControlAction(0, 25, true)   -- aim
            DisableControlAction(0, 21, true)   -- sprint
            DisableControlAction(0, 22, true)   -- jump
            -- and no weapon out again until it is over (the wheel, scrolling, the number keys)
            for _, c in ipairs({ 14, 15, 16, 17, 37, 157, 158, 159, 160, 161, 162, 163, 164, 165 }) do DisableControlAction(0, c, true) end
            if GetSelectedPedWeapon(ped) ~= joaat('WEAPON_UNARMED') then SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true) end
            if IsEntityDead(ped) or not DoesEntityExist(clerk) or #(GetEntityCoords(ped) - GetEntityCoords(clerk)) > R.searchRange + 0.6 then
                aborted = true
                break
            end
            Wait(0)
        end
        StopAnimTask(ped, SEARCH_DICT, SEARCH_ANIM, -4.0)
        if not IsEntityDead(ped) and inHand ~= joaat('WEAPON_UNARMED') then SetCurrentPedWeapon(ped, inHand, true) end
        local found = not aborted and lib.callback.await('pd_robbery:searchEnd', false, post.id)
        if found then
            searched[post.id] = true
            if found.weapon then
                GiveWeaponToPed(ped, joaat(found.weapon), found.ammo or 0, false, false)
                PlaySoundFrontend(-1, 'PICK_UP', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
                notify(('You took a %s off him.'):format(weaponName(found.weapon)), 'success')
            end
            if (found.cash or 0) > 0 then
                PlaySoundFrontend(-1, 'ROBBERY_MONEY_TOTAL', 'HUD_FRONTEND_CUSTOM_SOUNDSET', true)
                lib.notify({ id = 'pd_robbery_cash', type = 'success', description = ('You took $%d from his wallet.'):format(found.cash) })
            end
            if not found.weapon and (found.cash or 0) == 0 then notify('He has nothing on him.') end
        end
        Rob.setBusy(false)
    end)
end

Rob.frame[#Rob.frame + 1] = function(ctx)
    local post, state, ped = ctx.post, ctx.state, ctx.ped
    if state.state == 'idle' then
        searched[post.id] = nil
        return false
    end

    -- Dry-firing an empty gun in his face (their rule: he fights).
    if ctx.alive and ctx.weapon and IsControlJustPressed(0, 24) and GetWeapontypeGroup(ctx.weapon) ~= joaat('GROUP_MELEE')
        and GetAmmoInPedWeapon(ped, ctx.weapon) == 0 and Rob.inMainRoom(post, ped) then
        TriggerServerEvent('pd_robbery:server:claim', post.id, 'dry')
    end

    local clerk = ctx.clerk
    if not clerk then return false end
    local reach = #(ctx.pos - GetEntityCoords(clerk))

    -- Searching him: hands up or dead, within arm's reach, on foot.
    if (state.state == 'handsup' or state.state == 'dead') and state.act ~= 'writing' and not searched[post.id]
        and reach <= R.searchRange and not IsPedInAnyVehicle(ped, false) then
        Rob.help('PDROB_SEARCH')
        if IsControlJustPressed(0, E) then search(post, clerk) end
        return true
    end

    -- Demanding the safe code: register done, a gun on him. (Aiming, E asks him; not aiming, E is for the bag.)
    if state.state == 'handsup' and state.act ~= 'writing' and post.safe and ctx.aiming and reach <= R.demandRange then
        Rob.help('PDROB_CODE')
        if IsControlJustPressed(0, E) then demand(post) end
        return true
    end
    return false
end

-- ---- dev hooks --------------------------------------------------------------------------------------------------

exports('devDemand', function()
    local post = Rob.near()
    return post and lib.callback.await('pd_robbery:demandCode', false, post.id) or false
end)
exports('devSearch', function()
    local post, clerk = Rob.near()
    if not post or not clerk then return false end
    search(post, clerk)
    return true
end)
