-- The clerk who goes for his gun: what he does on the client simulating him, and the dry-fire claim
-- from the player. The server decides everything (server/extras.lua).

local CM_DEFENSIVE, CA_ALWAYS_FIGHT = 1, 46

-- A clerk who fights hates players but is on good terms with the police (their rgFM_AiHatePlyrLikeCops):
-- in a plain "hates the player" group the cops who turn up for the robbery shoot him as well.
-- Relationship groups are each client's own, so every client sets this up.
local _, HOSTILE = AddRelationshipGroup('PD_ROB_CLERK')
SetRelationshipBetweenGroups(5, HOSTILE, joaat('PLAYER'))
SetRelationshipBetweenGroups(5, joaat('PLAYER'), HOSTILE)
SetRelationshipBetweenGroups(1, HOSTILE, joaat('COP'))
SetRelationshipBetweenGroups(1, joaat('COP'), HOSTILE)

local behaviours = Rob.behaviours

-- ---- the clerk ------------------------------------------------------------------------------------------------

local hostile = {}      -- ped -> true once this client has set him up to fight
local sent = {}         -- ped -> { at, count }: when he was last sent to fight here, and how often without it taking
local FIGHT_AGAIN_MS = 1500

--- He was (re)made a peaceful clerk here (client/clerks.lua): what makes him hostile has to be put back.
function Rob.onSetUp(ped) hostile[ped], sent[ped] = nil, nil end

--- Gives him his weapon and makes him fight the way their script sets him up: defensive, around his counter.
--- The weapon is his once; how he fights is each client's to set (2026-12-24: a clerk another client took over in
--- a fight already had his gun, so he was left a peaceful clerk with a gun in his hand). True when he just got it.
local function armUp(ped, post, arms)
    local weapon = joaat(arms.weapon)
    local fresh = not HasPedGotWeapon(ped, weapon, false)
    if fresh then
        ClearFacialIdleAnimOverride(ped)
        GiveWeaponToPed(ped, weapon, 25000, false, true)
        SetCurrentPedWeapon(ped, weapon, true)
    end
    if fresh or not hostile[ped] then
        hostile[ped] = true
        SetPedAccuracy(ped, arms.accuracy)
        SetPedRelationshipGroupHash(ped, HOSTILE)
        SetPedCombatMovement(ped, CM_DEFENSIVE)
        SetPedSphereDefensiveArea(ped, post.clerk.x, post.clerk.y, post.clerk.z, 20.0, false, false)
        SetPedCombatAttributes(ped, CA_ALWAYS_FIGHT, true)
        SetPedKeepTask(ped, true)
    end
    return fresh
end

local function fighting(ped)
    return IsPedInCombat(ped, 0) or Rob.taskActive(ped, 'SCRIPT_TASK_COMBAT_HATED_TARGETS_AROUND_PED')
        or Rob.taskActive(ped, 'SCRIPT_TASK_COMBAT')
end

--- Sends him to fight (theirs: everybody he hates within 20 m). That task ends at once when it finds nobody, and it
--- was given again, his tasks cleared first, four times a second: he kept starting to draw (Joe, 2026-12-12: "went
--- to get a gun out a couple of times, then stopped"). Ours: his tasks are cleared only when he gets the gun, it is
--- tried again every 1.5 s, and every second time it is the robber himself, whatever group he is in.
local function fight(ped, state, fresh)
    local now = GetGameTimer()
    local last = sent[ped]
    if fresh then
        ClearPedTasks(ped)
        last = nil
    elseif fighting(ped) then
        if last and IsPedInCombat(ped, 0) then last.count = 0 end
        return
    elseif last and now - last.at < FIGHT_AGAIN_MS then
        return
    end
    last = last or { count = 0 }
    last.at, last.count = now, last.count + 1
    sent[ped] = last
    local robber = Rob.robberPed(state)
    if last.count % 2 == 0 and robber and not IsEntityDead(robber) and #(GetEntityCoords(robber) - GetEntityCoords(ped)) < 20.0 then
        TaskCombatPed(ped, robber, 0, 16)
    else
        TaskCombatHatedTargetsAroundPed(ped, 20.0, 0)
    end
end

--- He goes for his gun.
function behaviours.attack(ped, post, state)
    Rob.dropOrder(ped, post, state)
    Rob.endScene(post, state)
    if not state.arms or IsPedRagdoll(ped) then return end
    fight(ped, state, armUp(ped, post, state.arms))
end

-- Running for the back room with a gun on him: he turns round there and fights (their sequence).
local baseFlee = behaviours.flee
function behaviours.flee(ped, post, state)
    Rob.dropOrder(ped, post, state)
    if not state.arms then return baseFlee(ped, post, state) end
    -- Ours: only the stores have a back room. Anywhere else his "back room spot" is where he stands: he was sent to
    -- it turned about, his back to the robber, before he fought.
    if not Rob.hasScene(post) then return behaviours.attack(ped, post, state) end
    Rob.endScene(post, state)
    if IsPedRagdoll(ped) then return end
    if armUp(ped, post, state.arms) then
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
    elseif not Rob.taskActive(ped, 'SCRIPT_TASK_PERFORM_SEQUENCE') then
        fight(ped, state, false)
    end
end

-- ---- the player -----------------------------------------------------------------------------------------------

-- Dry-firing an empty gun in his face (their rule: he fights).
Rob.frame[#Rob.frame + 1] = function(ctx)
    local post, state, ped = ctx.post, ctx.state, ctx.ped
    if state.state == 'idle' then return false end
    if ctx.alive and ctx.weapon and IsControlJustPressed(0, 24) and GetWeapontypeGroup(ctx.weapon) ~= joaat('GROUP_MELEE')
        and GetAmmoInPedWeapon(ped, ctx.weapon) == 0 and Rob.inMainRoom(post, ped) then
        TriggerServerEvent('pd_robbery:server:claim', post.id, 'dry')
    end
    return false
end
