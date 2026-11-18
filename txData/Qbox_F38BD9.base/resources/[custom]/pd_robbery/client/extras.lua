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
