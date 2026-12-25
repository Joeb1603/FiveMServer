-- His hand going to the button under the counter (server/alarm.lua has the clock). The scripts have no such clip:
-- it is the low reach of the store clerk's own "sells you cigarettes" clip, held (tried against eleven others, 2026-12-25).

local DICT, CLIP = 'mp_am_hold_up', 'purchase_cigarette_shopkeeper'
local FROM, HOLD = 0.10, 0.25           -- where in the clip his hand goes down, and where it is at its lowest
local FLAGS = 2 | 16 | 32               -- hold the last frame, upper body, on top of what he does (his hands were up)

--- For the client simulating him, every 250 ms. True while he is at it: what he does in this state waits.
function Rob.reaching(ped, state)
    local playing = IsEntityPlayingAnim(ped, DICT, CLIP, 3)
    if not state.reach then
        if playing then StopAnimTask(ped, DICT, CLIP, -8.0) end
        return false
    end
    -- In the middle of a scene (the till, a haircut) his hands aren't free to show it.
    local scene = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_SYNCHRONIZED_SCENE'))
    if scene == 0 or scene == 1 or IsPedRagdoll(ped) then return false end
    if not playing then
        RequestAnimDict(DICT)
        if not HasAnimDictLoaded(DICT) then return false end
        TaskPlayAnim(ped, DICT, CLIP, 4.0, -8.0, -1, FLAGS, FROM, false, false, false)
    end
    return true
end

-- Every client holds the clip at its lowest: the speed isn't passed on with it.
function Rob.holdReach(ped)
    if IsEntityPlayingAnim(ped, DICT, CLIP, 3) then
        SetEntityAnimSpeed(ped, DICT, CLIP, GetEntityAnimCurrentTime(ped, DICT, CLIP) >= HOLD and 0.0 or 0.5)
    end
end
