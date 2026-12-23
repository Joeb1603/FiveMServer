-- The time of day and the weather a mission is played in (their PROCESS_MISSION_TIME_OF_DAY_EVERY_FRAME): the clock is
-- held at the mission's time, or runs from it in the few that say so; the weather stays the mission's to its end. A
-- mission without one of them keeps the server's as it was when the run began. The server's own sync steps aside
-- meanwhile (Renewed-Weathersync's syncWeather, with our pdSky: a run is in its own world, everyone in it sees the same).

local HELD = 99999999                -- ms per game minute: the clock stands still
local RATE = 2000                    -- (the game's own)
local LATE = joaat('TIME_ADVANCE')   -- an event in one of their closing scenes (Trevor's): it is evening from there on
local WET, WET_HEIGHT = joaat('TREVOR_WET'), 2.0
local LATE_AT = { 17, 0 }

local mine                           -- { key, time, runs } what we have set
local ours = false

local function give(own)
    if own == ours then return end
    ours = own
    if own then
        LocalPlayer.state.pdSky = true
        LocalPlayer.state.syncWeather = false
    else
        ClearOverrideWeather()
        LocalPlayer.state.syncWeather = true
        LocalPlayer.state.pdSky = nil
        mine = nil
    end
end

local function set(s, sky)
    local time = (not sky.first or not s.replay) and sky.time or nil
    mine = { key = ('%s:%s'):format(s.sid, s.attempt), time = time, runs = sky.runs }
    if time then
        NetworkOverrideClockTime(time[1], time[2], 0)
        NetworkOverrideClockMillisecondsPerGameMinute(sky.runs and RATE or HELD)
    end
    if sky.weather then SetOverrideWeather(sky.weather) end
end

--- Trevor comes out of the water in his closing scene, and hours have passed.
local function closing()
    local ped = GetEntityIndexOfCutsceneEntity('TREVOR', 0)
    if ped == 0 or not IsEntityAPed(ped) then return end
    if HasAnimEventFired(ped, WET) and not IsEntityDead(ped) then SetPedWetnessHeight(ped, WET_HEIGHT) end
    if HasAnimEventFired(ped, LATE) then
        mine.time, mine.runs = LATE_AT, false
        NetworkOverrideClockTime(LATE_AT[1], LATE_AT[2], 0)
        NetworkOverrideClockMillisecondsPerGameMinute(HELD)
    end
end

CreateThread(function()
    while true do
        local s = M.state
        local sky = s and M.mission and M.mission.sky
        if sky then
            give(true)
            if not mine or mine.key ~= ('%s:%s'):format(s.sid, s.attempt) then set(s, sky) end
            if IsCutsceneActive() then
                -- (the clock stands still in the scene that ends it: FREEZE_TOD_FOR_CUTSCENE)
                if s.phase == 'passed' and not mine.stopped then
                    mine.stopped = true
                    NetworkOverrideClockMillisecondsPerGameMinute(HELD)
                end
                closing()
                Wait(0)
            else
                Wait(100)
            end
        else
            give(false)
            Wait(250)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then give(false) end
end)

exports('devSky', function()
    return { ours = ours, mine = mine, hour = GetClockHours(), minute = GetClockMinutes(), override = NetworkIsClockTimeOverridden(),
             rain = GetRainLevel(), weather = GetPrevWeatherTypeHashName(), sync = LocalPlayer.state.syncWeather }
end)
