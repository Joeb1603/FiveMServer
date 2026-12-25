-- The clerk with a gun on somebody (server/standoff.lua), and what is left of it afterwards. On the client simulating
-- them, four times a second, and written so another can take over at any point.

local behaviours = Rob.behaviours
local UNARMED = joaat('WEAPON_UNARMED')
local aimedAt = {}      -- ped -> who this client has them aim at

function behaviours.standoff(ped, _, state)
    if not state.arms or IsPedRagdoll(ped) then return end
    local target = Rob.robberPed(state)
    if not target or IsEntityDead(target) then return end
    local weapon = joaat(state.arms.weapon)
    if GetSelectedPedWeapon(ped) ~= weapon then
        ClearPedTasks(ped)
        ClearPedSecondaryTask(ped)
        GiveWeaponToPed(ped, weapon, 25000, false, true)
        SetCurrentPedWeapon(ped, weapon, true)
        SetFacialIdleAnimOverride(ped, 'mood_angry_1', 0)
        aimedAt[ped] = nil
    end
    if aimedAt[ped] ~= target or not Rob.taskActive(ped, 'SCRIPT_TASK_AIM_GUN_AT_ENTITY') then
        aimedAt[ped] = target
        TaskAimGunAtEntity(ped, target, -1, false)
        SetPedKeepTask(ped, true)
    end
end

-- It ended without a shot: the gun goes away.
for _, name in ipairs({ 'idle', 'wary' }) do
    local base = behaviours[name]
    behaviours[name] = function(ped, post, state)
        if GetSelectedPedWeapon(ped) ~= UNARMED then
            aimedAt[ped] = nil
            ClearPedTasks(ped)
            ClearFacialIdleAnimOverride(ped)
            RemoveAllPedWeapons(ped, true)
            SetCurrentPedWeapon(ped, UNARMED, true)
        end
        base(ped, post, state)
    end
end
