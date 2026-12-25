-- What anybody at gunpoint does with their body: the clerk (client/orders.lua) and a passer-by (client/street.lua).
-- For the client simulating them, called a few times a second, and written so another can take over at any point.

local ARREST = 'random@arrests'         -- Rockstar's arrest scenes: down on the knees, stay, get up (re_arrests.sc)
local DOWN, KNEEL, GET_UP = 'idle_2_hands_up', 'kneeling_arrest_idle', 'kneeling_arrest_get_up'
local DOWN_FROM = 0.33        -- before that the clip raises the hands, which are up already
local AF_LOOPING = 1

local function playing(ped, clip) return IsEntityPlayingAnim(ped, ARREST, clip, 3) end

--- Are they on their knees, or on the way down?
function Rob.kneeling(ped) return playing(ped, KNEEL) or playing(ped, DOWN) end

--- Down on their knees, and there they stay: a task sequence that never ends by itself. `before()` runs as it starts.
function Rob.kneel(ped, before)
    if Rob.kneeling(ped) then return end
    if not HasAnimDictLoaded(ARREST) then return RequestAnimDict(ARREST) end
    if before then before() end
    local sequence = OpenSequenceTask()
    TaskPlayAnim(0, ARREST, DOWN, 4.0, -4.0, -1, 0, DOWN_FROM, false, false, false)
    TaskPlayAnim(0, ARREST, KNEEL, 8.0, -4.0, -1, AF_LOOPING, 0.0, false, false, false)
    CloseSequenceTask(sequence)
    TaskPerformSequence(ped, sequence)
    ClearSequenceTask(sequence)
    SetPedKeepTask(ped, true)
end

--- Up again. True while they are getting up.
function Rob.getUp(ped)
    if Rob.kneeling(ped) then
        TaskPlayAnim(ped, ARREST, GET_UP, 4.0, -4.0, -1, 0, 0.0, false, false, false)
        return true
    end
    return playing(ped, GET_UP) and GetEntityAnimCurrentTime(ped, ARREST, GET_UP) < 0.75
end
