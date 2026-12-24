-- What a rule changes round the player (the server decides: server/world.lua): the traffic and the people about, the
-- lights going out, night vision, and the last ten seconds of a rule's time counted down aloud. The clock itself is a
-- bar (client/hud.lua).

local at = 0                         -- when the state we have came (its times count from then)
local last

--- ms left of one of the state's times (`limit`: the rule's own, `clock`: the one over several rules), or nil.
function M.timeLeft(which)
    local s = M.state
    if s ~= last then last, at = s, GetGameTimer() end
    local ms = s and s.world and s.world[which]
    return ms and math.max(0, ms - (GetGameTimer() - at)) or nil
end

-- ---- traffic and people ----------------------------------------------------------------------------------------

local area, areaFor

local function density(cars, peds)
    local want = cars and ('%s:%s'):format(cars, peds)
    if want == areaFor and (not area or DoesPopMultiplierAreaExist(area)) then return end
    if area and DoesPopMultiplierAreaExist(area) then RemovePopMultiplierArea(area, true) end
    area, areaFor = nil, want
    if cars and (cars < 1.0 or peds < 1.0) then
        area = Citizen.InvokeNative(0x67F6413D3220E18D, -16000.0, -16000.0, -1700.0, 16000.0, 16000.0, 2700.0, peds + 0.0, cars + 0.0,
                                    true, true, Citizen.ResultAsInteger())        -- (ADD_POP_MULTIPLIER_AREA: the wrapper drops its last)
    end
end

-- ---- the lights ------------------------------------------------------------------------------------------------

local EMP_BANK, EMP_SCENE, EMP_SET = 'DLC_MPHEIST/HEIST_EMP_BOMB', 'DLC_HEISTS_BIOLAB_EMP_BLAST_SCENE', 'DLC_HEISTS_BIOLAB_FINALE_SOUNDS'
local BLAST_MS = 3000                -- the bomb is heard this long before the lights go
local DARK = 'NoPedLight'
local dark, blast = false, false

local function lights(s)
    local left = s and M.timeLeft('dark')
    -- (nobody hears it again on a retry from a checkpoint behind it)
    if left and not blast and left < BLAST_MS then
        if (s.checkpoint or 0) >= 1 then
            blast = true
        elseif RequestScriptAudioBank(EMP_BANK, false, -1) then
            blast = true
            StartAudioScene(EMP_SCENE)
            PlaySoundFrontend(-1, 'EMP_Blast', EMP_SET, false)
        end
    end
    local off = left ~= nil and left <= 0
    if off and not dark then
        dark = true
        SetArtificialLightsState(true)
    elseif not off and dark then
        dark = false
        SetArtificialLightsState(false)
        ClearTimecycleModifier()
    end
    if not left and blast then
        blast = false
        StopAudioScene(EMP_SCENE)
        ReleaseNamedScriptAudioBank(EMP_BANK)
    end
end

-- ---- night vision ----------------------------------------------------------------------------------------------

local NIGHT_MS = 700                 -- into the rule
local NIGHT_SET = 'GTAO_Vision_Modes_SoundSet'
local OWN_SIGHTS = { [joaat('valkyrie')] = true, [joaat('avenger')] = true, [joaat('akula')] = true }
local NIGHT_CUT = 'MPH_HUM_FIN_MCS1' -- (played in the dark: the one cutscene seen through the goggles)
local night, nightRule, nightAt = false, nil, 0

--- Are the goggles on?
function M.nightVision() return night end

local function setNight(on)
    if on == night then return end
    night = on
    SetNightvision(on)
    PlaySoundFrontend(-1, on and 'On' or 'Off', NIGHT_SET, true)
end

local function nightVision(s, team)
    local cut = M.lastCutscene
    if cut and not cut.done and cut.name == NIGHT_CUT and not s.watch then return setNight(true) end
    local r = s and s.rule
    local on = team and not s.watch and team.nightVision[r + 1]
    if not on then
        nightRule = nil
        return setNight(false)
    end
    local key = ('%s:%s'):format(s.attempt, r)
    if key ~= nightRule then nightRule, nightAt = key, night and 0 or GetGameTimer() end      -- (on already: no wait)
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local camera = GetResourceState('pd_phone') == 'started' and exports.pd_phone:cameraOn()
    if camera or IsEntityDead(ped) or IsCutsceneActive() or M.inShots or veh ~= 0 and OWN_SIGHTS[GetEntityModel(veh)] then
        return setNight(false)
    end
    if GetGameTimer() - nightAt >= NIGHT_MS then setNight(true) end
end

-- ---- the last ten seconds --------------------------------------------------------------------------------------

local TEN_MS = 10000
local ticking, tickRule

local function stopTicking()
    if not ticking then return end
    StopSound(ticking)
    ReleaseSoundId(ticking)
    ticking = nil
end

--- (Their finales play none: PROCESS_COUNTDOWN_TIMER_SOUNDS.)
local function countdown(s, team)
    local left = team and team.tenSeconds[s.rule + 1] and not M.mission.finale and M.timeLeft('limit')
    local key = left and ('%s:%s'):format(s.attempt, s.rule)
    if key ~= tickRule then
        stopTicking()
        tickRule = key
    end
    if left and left > 0 and left <= TEN_MS and not ticking then
        ticking = GetSoundId()
        PlaySoundFrontend(ticking, '10S', 'MP_MISSION_COUNTDOWN_SOUNDSET', false)
    end
end

-- ---- the loops -------------------------------------------------------------------------------------------------

local function off()
    density(nil)
    lights(nil)
    setNight(false)
    stopTicking()
    tickRule = nil
end

CreateThread(function()
    while true do
        local s = M.state
        local on = s and s.phase == 'running' and s.world and M.mission
        if on then
            local team = s.rule >= 0 and s.rule < M.mission.teams[s.team + 1].rules and M.mission.teams[s.team + 1] or nil
            density(s.world.cars, s.world.peds)
            lights(s)
            nightVision(s, team)
            countdown(s, team)
            Wait(50)
        else
            off()
            Wait(250)
        end
    end
end)

-- (Every frame: the players aren't lit up by themselves in the dark.)
CreateThread(function()
    while true do
        if dark then
            if GetTimecycleModifierIndex() == -1 then SetTimecycleModifier(DARK) end
            SetTimecycleModifierStrength(1.0)
            Wait(0)
        else
            Wait(200)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then off() end
end)

exports('devWorld', function()
    local s = M.state
    return { world = s and s.world, limit = M.timeLeft('limit'), clock = M.timeLeft('clock'), area = area, areaFor = areaFor, dark = dark,
             night = night, usingNight = GetUsingnightvision(), ticking = ticking ~= nil }
end)
