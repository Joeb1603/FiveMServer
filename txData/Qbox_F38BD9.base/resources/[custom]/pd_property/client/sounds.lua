-- Their property sounds (AM_MP_PROPERTY_EXT / AM_MP_PROPERTY_INT), played where theirs are:
--   doors    DO_APARTMENT_DOOR_SOUNDS, run every frame of a door scene by its phase:
--     'enter'  the building's front door from the street (EXT, bUseNewEntryAnims): PUSH as the door opens,
--              LIMIT as it swings shut (WOODEN_DOOR_OPEN_NO_HANDLE_AT and nothing after in buildings 57-63);
--     'exit'   back out of that door (INT, TRAN_ANIM_OUT_APT_EXT_DOOR): PUSH, LIMIT, SWING_SHUT;
--     'inside' the apartment's own front door (INT, TRAN_ANIM_APT_TO_WORLD / APT_TO_GARAGE /
--              WALK_INTO_PROPERTY): WOODEN_DOOR_OPEN_HANDLE_AT, _CLOSING_AT, _CLOSED_AT, with their portal
--              override (V_DLC_HEIST_APARTMENT_DOOR_CLOSED -> _OPEN) from the opening to the close.
--     Glass door sounds downstairs, wood in the stilt houses (their GTAO_APT_DOOR_DOWNSTAIRS_* sets).
--   garage   GARAGE_DOOR_SCRIPTED_CLOSE held 2.25 as the fake drive-in starts (PLAY_ENTER_GARGE_OPENING_SOUND)
--            and on every exit by the garage (PLAY_EXITING_GARAGE_SOUND); GARAGE_DOOR_SCRIPTED_OPEN held 2.25
--            as you are warped into a garage that isn't a high-end one (PLAY_ENTERING_GARAGE_SOUND).
--   the mix  MP_APARTMENT_SCENE (DLC_APT_MP_APARTMENTS_SCENE in the stilt and custom apartments) while in the
--            apartment, MP_GARAGE_SCENE while in the garage; MP_GARAGE_RADIO_FADE_EXIT_SCENE from an exit
--            started under a fade to its end (DO_STAGE_STARTING_EXIT / DO_STAGE_FINISH_EXIT).
-- Every sound is local (theirs are frontend sounds or from a local clone).

Sounds = {}

local NO_HANDLE = {}                 -- MP_PROPERTY_BUILDING_57 .. _63 (51 .. 57)
for b = 51, 57 do NO_HANDLE[b] = true end
local GLASS, WOOD = 'GTAO_APT_DOOR_DOWNSTAIRS_GLASS_SOUNDS', 'GTAO_APT_DOOR_DOWNSTAIRS_WOOD_SOUNDS'
local PORTAL_CLOSED, PORTAL_OPEN = 'V_DLC_HEIST_APARTMENT_DOOR_CLOSED', 'V_DLC_HEIST_APARTMENT_DOOR_OPEN'

-- Their fDoorOpen / fDoorShutting / fDoorClosed for TRAN_ANIM_OUT_APT_EXT_DOOR, by the scene's dictionary
-- (ARE_STRINGS_EQUAL: compared without case). Anything else: 0.242 / 0.418 / 0.598.
local EXIT_PHASES = {
    ['anim@apt_trans@hinge_l'] = { 0.271, 0.411, 0.542 },
    ['anim@mp_apt_ext@exit_all'] = { 0.078, 0.294, 0.640 },          -- HEIST_EXIT_ANIM_OLD
    ['anim@mp_apt_ext@exit_all_two'] = { 0.080, 0.295, 0.399 },
    ['anim@mp_apt_ext@left_alt1'] = { 0.120, 0.400, 0.630 },
    ['anim@mp_apt_ext@left_alt2'] = { 0.100, 0.270, 0.580 },
    ['anim@mp_apt_ext@left_alt3'] = { 0.110, 0.310, 0.630 },
    ['anim@mp_apt_ext@left_alt4'] = { 0.050, 0.230, 0.680 },
    ['anim@mp_apt_ext@right_alt1'] = { 0.110, 0.300, 0.570 },
    ['anim@mp_apt_ext@right_alt2'] = { 0.110, 0.300, 0.570 },
    ['anim@mp_apt_ext@property_7'] = { 0.170, 0.420, 0.650 },
    ['anim@mp_apt_ext@property_7_alt1'] = { 0.110, 0.290, 0.560 },
}

-- Dev: the last sounds played (game time, name), read by devSounds, so a test can tell what played and when.
local heard = {}
function Sounds.heard(name)
    heard[#heard + 1] = { GetGameTimer(), name }
    if #heard > 60 then table.remove(heard, 1) end
end

local function play(name, set)
    PlaySoundFrontend(-1, name, set, true)
    Sounds.heard(set and (set .. '/' .. name) or name)
end

--- A door scene's sounds: kind 'enter' | 'exit' | 'inside'; dict = the scene's dictionary; exitId = their
--- TRAN_ANIM name for 'inside'. Returns the tracker for Sounds.step / Sounds.finish.
function Sounds.door(kind, property, dict, exitId)
    local building = Prop.building(property)
    local stilt = Prop.isStilt(property)
    local d = (dict or ''):lower()
    local tr = { stage = 0, steps = {} }
    if kind == 'enter' then
        local p = d == 'anim@apt_trans@hinge_l' and { 0.271, 0.411 } or { 0.242, 0.418 }
        if NO_HANDLE[building] then
            tr.steps = { { p[1], function() play('WOODEN_DOOR_OPEN_NO_HANDLE_AT') end }, { p[2], function() end } }
        else
            local set = stilt and WOOD or GLASS
            tr.steps = { { p[1], function() play('PUSH', set) end }, { p[2], function() play('LIMIT', set) end } }
        end
    elseif kind == 'exit' then
        local p = EXIT_PHASES[d] or { 0.242, 0.418, 0.598 }
        local set = stilt and WOOD or GLASS
        tr.steps = {
            { p[1], function()
                if NO_HANDLE[building] then play('WOODEN_DOOR_OPEN_NO_HANDLE_AT') else play('PUSH', set) end
            end },
            { p[2], function() play('LIMIT', set) end },
            { p[3], function() play('SWING_SHUT', set) end },
        }
    else
        local p = (Prop.sizeType(property) == Prop.PROP_SIZE_TYPE_LARGE_APT and exitId == 'WALK_INTO_PROPERTY')
            and { 0.45, 0.7, 0.875 } or { 0.04, 0.175, 0.25 }
        tr.steps = {
            { p[1], function()
                play('WOODEN_DOOR_OPEN_HANDLE_AT')
                SetPortalSettingsOverride(PORTAL_CLOSED, PORTAL_OPEN)   -- their url:bugstar:2013671
                tr.portal = true
            end },
            { p[2], function() play('WOODEN_DOOR_CLOSING_AT') end },
            { p[3], function()
                play('WOODEN_DOOR_CLOSED_AT')
                RemovePortalSettingsOverride(PORTAL_CLOSED)
                Sounds.heard('portal off')
                tr.portal = false
            end },
        }
    end
    return tr
end

--- Every frame of the scene: plays each sound once its phase is reached (one stage a frame, as theirs).
function Sounds.step(tr, sid)
    if not tr or not sid or not IsSynchronizedSceneRunning(sid) then return end
    local s = tr.steps[tr.stage + 1]
    if s and GetSynchronizedScenePhase(sid) >= s[1] then
        s[2]()
        tr.stage = tr.stage + 1
    end
end

--- The scene is being cut short (our scene ends before their last sound's phase): the sounds still due are
--- played at the moments they would have come, on their own thread, from the scene's phase now and the
--- length of its animation. Without a running scene (or animation length) they play at once.
function Sounds.finish(tr, sid, dict, anim)
    if not tr or tr.stage >= #tr.steps then return end
    local phase = (sid and IsSynchronizedSceneRunning(sid)) and GetSynchronizedScenePhase(sid) or nil
    local len = (dict and anim and HasAnimDictLoaded(dict)) and GetAnimDuration(dict, anim) or 0.0
    CreateThread(function()
        local t0 = GetGameTimer()
        for i = tr.stage + 1, #tr.steps do
            local s = tr.steps[i]
            if phase and len > 0 then
                local at = t0 + math.floor((s[1] - phase) * len * 1000)
                while GetGameTimer() < at do Wait(0) end
            end
            s[2]()
            tr.stage = i
        end
    end)
end

--- Their garage door sounds: open = GARAGE_DOOR_SCRIPTED_OPEN (only for a garage that isn't the high-end
--- apartments', their PLAY_ENTERING_GARAGE_SOUND), else GARAGE_DOOR_SCRIPTED_CLOSE; both held 2.25.
function Sounds.garageDoor(open, property)
    if open and property and Prop.sizeType(property) == Prop.PROP_SIZE_TYPE_LARGE_APT then return end
    local id = GetSoundId()
    PlaySoundFrontend(id, open and 'GARAGE_DOOR_SCRIPTED_OPEN' or 'GARAGE_DOOR_SCRIPTED_CLOSE', nil, true)
    SetVariableOnSound(id, 'hold', 2.25)
    ReleaseSoundId(id)
    Sounds.heard(open and 'GARAGE_DOOR_SCRIPTED_OPEN' or 'GARAGE_DOOR_SCRIPTED_CLOSE')
end

-- ---- the interior's audio mix ------------------------------------------------------------------------------

local mix                    -- the scene started now
local exitScene = false

local function want()
    local me = Prop.me
    if me.stage == 'outside' or not me.property then return nil end
    if me.part == 'garage' then return 'MP_GARAGE_SCENE' end
    if me.part == 'house' then
        return (Prop.isStilt(me.property) or Prop.isCustom(me.property)) and 'DLC_APT_MP_APARTMENTS_SCENE'
            or 'MP_APARTMENT_SCENE'
    end
end

CreateThread(function()
    while true do
        -- Kept through a move between the parts or an exit (Prop.me.stage 'busy') until it is over.
        local w
        if Prop.me.stage == 'inside' then w = want()
        elseif Prop.me.stage == 'busy' and Prop.me.property then w = mix end
        if w ~= mix then
            if mix and IsAudioSceneActive(mix) then StopAudioScene(mix) end
            if w then StartAudioScene(w) end
            Sounds.heard('scene:' .. tostring(w))
            mix = w
        end
        Wait(250)
    end
end)

--- An exit is starting: under a fade, their radio fade-out scene until it is over.
function Sounds.exitStart()
    if IsScreenFadedOut() and not exitScene then
        StartAudioScene('MP_GARAGE_RADIO_FADE_EXIT_SCENE')
        Sounds.heard('scene:MP_GARAGE_RADIO_FADE_EXIT_SCENE')
        exitScene = true
    end
end

function Sounds.exitDone()
    if exitScene then
        StopAudioScene('MP_GARAGE_RADIO_FADE_EXIT_SCENE')
        exitScene = false
    end
end

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if mix and IsAudioSceneActive(mix) then StopAudioScene(mix) end
    Sounds.exitDone()
end)

--- Dev: what is playing ({ mix, exitScene, now, heard = { {time, name}... } after `since` }).
exports('devSounds', function(since)
    local list = {}
    for _, h in ipairs(heard) do
        if not since or h[1] > since then list[#list + 1] = h end
    end
    return { mix = mix or false, exitScene = exitScene, now = GetGameTimer(), heard = list }
end)
