-- The mission's music and sound mix (their PROCESS_MUSIC, SET_MISSION_MUSIC and PROCESS_AUDIO_MIX,
-- FM_Mission_Controller_Audio.sch): the score starts with the run, its mood follows the rule (`music` in the mission
-- data: one mood, another from the rule's midpoint), and on a rule without one of its own what the player is doing. The
-- radio plays only while the score is silent. Everybody hears their own team's.

local DEFAULT, ACTION, AIRBORNE, SILENT, SUSPENSE, CHASE, SEA_RACE, DEFAULT_HIGH = 0, 1, 2, 3, 4, 5, 13, 14
local MOODS = { [ACTION] = 'ACTION', [AIRBORNE] = 'AIRBORNE', [SILENT] = 'SILENT', [SUSPENSE] = 'SUSPENSE', [CHASE] = 'VEHICLE_CHASE' }
local SCORES = { HPREP = 'MP_MC_START_HEIST_PREP_NEW', HFIN = 'MP_MC_START_HEIST_FIN_NEW', ['8'] = 'MP_MC_START_HEIST_8' }
local MIXES = { 'DLC_HEIST_MISSION_GUNFIGHT_SCENE', 'DLC_HEIST_MISSION_DRIVING_SCENE' }
local RADIO_SCENE = 'MP_POSITIONED_RADIO_MUTE_SCENE'
local ZONE_SCENE, FLYOVER_SCENE = 'DLC_HEISTS_BIOLAB_EMP_DANGERZONE_SCENE', 'DLC_HEISTS_BIOLAB_STEAL_EMP_FLYOVER_SCENE'
local EMP_END = 'MPH_HUM_EMP_EXT'
local BATTLE_RECENTLY = 0xBC0753C9CA14B506       -- GET_PLAYER_RECEIVED_BATTLE_EVENT_RECENTLY (FiveM has no name for it)
local MOOD_MS = 15000                -- a mood that goes by what the player does lasts at least this long
local STOP_MS = 2000                 -- after the end of a run
local HIGH_WANTED = 3

local T                              -- this try's: { key, mood, moodAt, changed, playing, endedAt, stopped }
local mix, mixRule, mixMid
local zone                           -- the EMP's song in the jet: nil, 'wanted', 'playing', 'faded'
local radioChecks = 0

local function moodEvent(score, mood)
    if not MOODS[mood] then return nil end
    if mood == SILENT or score == '8' then return 'MP_MC_' .. MOODS[mood] end
    return ('MP_MC_%s_%s'):format(MOODS[mood], score)
end

local function radio(on)
    if on then StopAudioScene(RADIO_SCENE) else StartAudioScene(RADIO_SCENE) end
    SetAudioFlag('AllowScoreAndRadio', on)
end

local function startScore(score, mood)
    TriggerMusicEvent(SCORES[score])
    if mood then TriggerMusicEvent(moodEvent(score, SUSPENSE)) end
end

local function setMood(mood)
    if T.mood == mood then return end
    if T.mood == SILENT and (mood == SUSPENSE or mood == ACTION or mood == CHASE or mood == AIRBORNE) then
        TriggerMusicEvent('MP_MC_RADIO_OUT_SCORE_IN')
    end
    T.mood, T.moodAt, T.changed = mood, GetGameTimer(), false
end

--- What a rule with no mood of its own plays (high: their MUSIC_DEFAULT_HIGH, a step up).
local function byDoing(s, high)
    local ped, pid = PlayerPedId(), PlayerId()
    local wanted = GetPlayerWantedLevel(pid)
    local chased = s.chase ~= nil and #s.chase.peds > 0
    local fought = Citizen.InvokeNative(BATTLE_RECENTLY, pid, 100, false) and true or false
    local inVehicle = IsPedInAnyVehicle(ped, false) and true or false
    local busy = fought or wanted > 0
    if GetGameTimer() - T.moodAt > MOOD_MS then
        if IsPedInjured(ped) then return end
        if inVehicle then
            if IsPedInAnyPlane(ped) or IsPedInAnyHeli(ped) then
                setMood(high and ACTION or AIRBORNE)
                return
            end
            busy = busy or chased
        end
        if busy then
            setMood((wanted > HIGH_WANTED or high or (inVehicle and chased)) and CHASE or ACTION)
        else
            setMood(high and ACTION or SUSPENSE)
        end
        return
    end
    -- (sooner only between the two of a fight, which starts its time again)
    if not (busy or chased) or (T.mood ~= ACTION and T.mood ~= CHASE) then return end
    local want = (wanted > HIGH_WANTED or chased or high) and CHASE or ACTION
    if T.mood == want then T.moodAt = GetGameTimer() else setMood(want) end
end

--- Play the mood that is set.
local function play(score)
    if T.changed then return end
    local mood = T.mood
    if mood == SEA_RACE then
        if AudioIsScriptedMusicPlaying() then TriggerMusicEvent('MP_MC_STOP') return end       -- (and start on a later look)
        T.playing = false
        radio(false)
        TriggerMusicEvent('MP_MC_START_TOUGHT_SEA_RACE_1')
        TriggerMusicEvent('MP_MC_GENERAL_1')
    elseif MOODS[mood] then
        if not T.playing then
            if AudioIsScriptedMusicPlaying() then TriggerMusicEvent('MP_MC_STOP') return end
            startScore(score, true)
            T.playing = true
        end
        radio(mood == SILENT)
        TriggerMusicEvent(moodEvent(score, mood))
    end
    T.changed = true
end

local function reached(s)
    for _, r in ipairs(s.midpoints and s.midpoints[tostring(s.team)] or {}) do if r == s.rule then return true end end
    return false
end

-- ---- the sound mix ---------------------------------------------------------------------------------------------

local function setMix(n)
    local scene = MIXES[n]
    if scene and IsAudioSceneActive(scene) then return end
    if mix and IsAudioSceneActive(mix) then StopAudioScene(mix) end
    mix = scene
    if scene then StartAudioScene(scene) end
end

local function sounds(s, m, mid)
    if IsCutscenePlaying() then
        setMix(nil)
        mixRule = nil
    elseif mixRule ~= s.rule then
        mixRule, mixMid = s.rule, false
        setMix(m.mix[1])
    elseif m.mix[2] >= 0 and mid and not mixMid then
        mixMid = true
        setMix(m.mix[2])
    end
end

-- ---- the Humane Labs EMP: the jet's noise and the song on the flight out ----------------------------------------

--- A line of the crew's was started (client/dialogue.lua): theirs hang these on two of the pilot's.
function M.musicLine(root)
    if root == 'MPBSE_AIR' then
        if not IsAudioSceneActive(FLYOVER_SCENE) then StartAudioScene(FLYOVER_SCENE) end
    elseif root == 'MPBSE_ALL' and not zone then
        SetAudioFlag('AllowForceRadioAfterRetune', true)
        zone = 'wanted'
    end
end

local function song(s)
    if zone == 'wanted' and PrepareMusicEvent('MP_MC_DANGERZONE') then
        TriggerMusicEvent('MP_MC_DANGERZONE')
        StartAudioScene(ZONE_SCENE)
        SetAudioFlag('AllowForceRadioAfterRetune', false)
        zone = 'playing'
    elseif zone == 'playing' and s.phase == 'passed' and M.mission.endMocap and M.mission.endMocap.name == EMP_END
        and PrepareMusicEvent('MP_MC_DZ_FADE_OUT_RADIO') then
        TriggerMusicEvent('MP_MC_DZ_FADE_OUT_RADIO')
        StopAudioScene(ZONE_SCENE)
        zone = 'faded'
    end
end

-- ---- "Turn the radio off to listen to the score." --------------------------------------------------------------

local SEEN = 'pd_mission:scoreHelp'
local toldScore = GetResourceKvpInt(SEEN) == 1

--- Once per player, in a car whose radio is on while the score plays (twice in a row: a car just got in says so once).
local function scoreHelp()
    if toldScore or T.mood == nil or T.mood == SILENT then return end
    local ped = PlayerPedId()
    local on = false
    if not IsHelpMessageBeingDisplayed() and IsPlayerControlOn(PlayerId()) and IsPedSittingInAnyVehicle(ped)
        and GetPedInVehicleSeat(GetVehiclePedIsIn(ped, false), -1) == ped and IsPlayerVehRadioEnable() and not IsRadioFadedOut() then
        local name = GetPlayerRadioStationName()
        on = name ~= nil and name ~= '' and name ~= 'OFF'
    end
    radioChecks = on and radioChecks + 1 or 0
    if radioChecks < 2 then return end
    toldScore = true
    SetResourceKvpInt(SEEN, 1)
    BeginTextCommandDisplayHelp('FM_LSN_SCR')
    EndTextCommandDisplayHelp(0, false, true, -1)
end

-- ---- the loop --------------------------------------------------------------------------------------------------

local function finish()
    if not T then return end
    if not T.stopped then TriggerMusicEvent('MP_MC_STOP') end
    T = nil
    setMix(nil)
    mixRule = nil
    if zone == 'faded' then TriggerMusicEvent('MP_MC_DZ_FIRA') end
    if zone == 'wanted' then SetAudioFlag('AllowForceRadioAfterRetune', false) end
    zone = nil
    for _, scene in ipairs({ RADIO_SCENE, ZONE_SCENE, FLYOVER_SCENE }) do
        if IsAudioSceneActive(scene) then StopAudioScene(scene) end
    end
    SetAudioFlag('AllowScoreAndRadio', true)
    SetAudioFlag('DisableFlightMusic', false)
    SetAudioFlag('IsPlayerOnMissionForSpeech', false)
end

local function begin(s, key)
    finish()
    SetAudioFlag('DisableFlightMusic', true)
    SetAudioFlag('IsPlayerOnMissionForSpeech', true)
    radio(false)
    T = { key = key, moodAt = GetGameTimer(), playing = true }
    startScore(M.mission.score, M.mission.teams[s.team + 1].music[1].mood[1] ~= SILENT)
end

--- The end of a run: a fail has its own sting; two seconds on (after the closing scene) the music stops.
local function ending(s)
    local now = GetGameTimer()
    if not T.endedAt then
        if s.phase == 'passed' and M.mission.endMocap and M.endSceneDone ~= M.runKey(s) then return end
        T.endedAt = now
        if s.phase == 'failed' then
            radio(true)
            TriggerMusicEvent('MP_MC_FAIL')
        end
    elseif not T.stopped and now - T.endedAt > STOP_MS then
        T.stopped = true
        TriggerMusicEvent('MP_MC_STOP')
        radio(true)
        setMix(nil)
    end
end

local function step()
    local s, m = M.state, M.mission
    if not s or not m or not m.score then finish() return 250 end
    local key = ('%s:%s'):format(s.sid, s.attempt or 1)
    if not T or T.key ~= key then
        if s.phase ~= 'running' and s.phase ~= 'starting' then return 100 end
        begin(s, key)
    end
    song(s)
    if s.phase == 'passed' or s.phase == 'failed' then
        ending(s)
        return 50
    end
    local team = m.teams[s.team + 1]
    local rule = team and s.phase == 'running' and s.rule >= 0 and s.rule < team.rules and team.music[s.rule + 1]
    if not rule then return 100 end
    local mid = reached(s)
    local mood = rule.mood[mid and 2 or 1]
    if mood == DEFAULT or mood == DEFAULT_HIGH then byDoing(s, mood == DEFAULT_HIGH) else setMood(mood) end
    play(m.score)
    sounds(s, rule, mid)
    scoreHelp()
    return 50
end

CreateThread(function()
    while true do
        local ok, wait = pcall(step)
        if not ok then
            print(('^1[pd_mission] music: %s^7'):format(tostring(wait)))
            wait = 1000
        end
        Wait(wait)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then finish() end
end)

exports('devMusic', function()
    return { try = T, mix = mix, zone = zone, playing = AudioIsScriptedMusicPlaying() and true or false,
             radioScene = IsAudioSceneActive(RADIO_SCENE) and true or false }
end)
