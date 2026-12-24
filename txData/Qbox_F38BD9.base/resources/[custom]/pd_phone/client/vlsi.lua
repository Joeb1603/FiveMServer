-- Online's VLSI Unlock (appVLSI.sc): on the phone only while a job turns it on (the Fleeca finale's hacker opens the vault
-- with it), at the bottom right of the home screen. Select starts it; Lester laughs, and 2.2 s later it is done.
-- The job (pd_mission's client/cutscene.lua): export vlsi(on), event pd_phone:unlocked.

local P = Phone

local VIEW, ICON, UNLOCK_MS = 23, 54, 2200
local BANK = 'DLC_MPHEIST/HEIST_HACK_SNAKE'
local WAITING, UNLOCKING = 2, 3

local on = false

local function screen(s, stage)
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', VIEW)
    BeginScaleformMovieMethod(s.movie, 'SET_DATA_SLOT')
    for _, v in ipairs({ VIEW, 0, -99, 0, 100, stage }) do ScaleformMovieMethodAddParamInt(v) end
    ScaleformMovieMethodAddParamBool(false)
    EndScaleformMovieMethod()
    P.call(s.movie, 'DISPLAY_VIEW', VIEW, 1)
end

P.apps.vlsi = {
    open = function(app, s)
        local til = GetGameTimer() + 3000
        while not RequestScriptAudioBank(BANK, false) and GetGameTimer() < til do
            Wait(0)
            P.drawScreen()
        end
        if not s.movie then return end                 -- (put away meanwhile)
        app.stage = WAITING
        screen(s, WAITING)
        P.softKeys(true, 13, true, 14, false, 1)
    end,
    frame = function(app, s)
        if not on or P.pressed(P.C.CANCEL) and P.appBackAllowed() then
            ReleaseNamedScriptAudioBank(BANK)
            P.backToHome()
            return
        end
        if app.stage == WAITING and P.pressed(P.C.SELECT) then
            app.stage, app.at = UNLOCKING, GetGameTimer()
            PlaySoundFrontend(-1, 'Lester_Laugh_Phone', 'DLC_HEIST_HACKING_SNAKE_SOUNDS', true)
            screen(s, UNLOCKING)
            P.softKeys(false, 13, true, 14, false, 1)
        elseif app.stage == UNLOCKING and GetGameTimer() - app.at > UNLOCK_MS then
            app.stage = nil
            TriggerEvent('pd_phone:unlocked')
        end
    end,
}

exports('vlsi', function(turnOn)
    if not P.data then return false end
    on = turnOn and true or false
    P.jobApp('vlsi', on, ICON, 'CELL_CIRCBREAK', 'appVLSI')
    return true
end)
