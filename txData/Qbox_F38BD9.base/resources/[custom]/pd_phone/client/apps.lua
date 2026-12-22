-- The phone's apps. Each opens on the screen its own script draws in Online for a character with nothing in
-- it (recorded from their app's start-up: contacts, texts, email; the job list, Quick Job and SecuroServ are off).
-- Nothing in them is hooked up yet: their rows can be scrolled, choosing one does nothing.
-- Settings works: their lists, their tick, and each choice applied and kept per character.

local P = Phone

-- ---- list apps -----------------------------------------------------------------------------------------

--- Their list navigation (Check_for_List_Navigation): up/down to the movie with a 50 ms pause, the mouse
--- wheel too.
local function listNav(app)
    if app.navPause and GetGameTimer() - app.navPause < 50 then return false end
    if P.pressed(P.C.UP) or (IsUsingKeyboard(P.FRONTEND) and P.pressed(181)) then
        P.navigate(P.EV.UP, P.CELL.UP)
        app.navPause = GetGameTimer()
        return true
    elseif P.pressed(P.C.DOWN) or (IsUsingKeyboard(P.FRONTEND) and P.pressed(180)) then
        P.navigate(P.EV.DOWN, P.CELL.DOWN)
        app.navPause = GetGameTimer()
        return true
    end
    return false
end

P.listNav = listNav

local function listApp(key)
    return {
        open = function(_, s)
            P.replay(s.movie, P.data.screens[key])
        end,
        frame = function(app)
            listNav(app)
            if P.pressed(P.C.CANCEL) and P.appBackAllowed() then P.backToHome() end
        end,
    }
end

-- The job list, Quick Job and SecuroServ are off the phone (Joe, 2026-11-28; tools/phone/phonerules.py REMOVED_APPS).
for _, key in ipairs({ 'contacts', 'texts' }) do
    P.apps[key] = listApp(key)
end

-- ---- email ---------------------------------------------------------------------------------------------

-- Their appMPEmail turns the phone to landscape (RotatePhoneToWidescreen: 350 ms, no bounce, to <<-90, 0, 90>>,
-- 10 left and 20 up from where it was, scaled 500 -> 575 so the text is readable) and back on leaving
-- (RotatePhoneToPortrait_and_Exit). The phone in the hand turns too (story mode's
-- CellphoneFirstPersonHorizontalModeToggle, which their email calls once the turn is done).
local EMAIL_ROT = vector3(-90.0, 0.0, 90.0)
local EMAIL_OFFSET = vector3(-10.0, 20.0, 0.0)
local TURN_MS = 350.0

local function emailTurn(app, s)
    local t = app.turn
    local f = math.min(1.0, (GetGameTimer() - t.t0) / TURN_MS)
    local a = math.sin(math.rad(f * 90.0))
    local k = t.out and a or 1.0 - a -- 0 portrait .. 1 landscape
    if not s.hidden then
        local pos = app.from + (app.to - app.from) * k
        local rot = app.rot + (EMAIL_ROT - app.rot) * k
        SetMobilePhonePosition(pos.x, pos.y, pos.z)
        SetMobilePhoneRotation(rot.x, rot.y, rot.z, 0)
    end
    SetMobilePhoneScale(500.0 + 75.0 * k)
    if f < 1.0 then return false end
    app.turn = nil
    if t.out then P.horizontalMode(true) end
    return true
end

P.apps.email = {
    open = function(app, s)
        P.replay(s.movie, P.data.screens.email)
        app.noTransition = true -- no first-person slide while it is turned
        local pos, rot = GetMobilePhonePosition(), GetMobilePhoneRotation(0)
        app.from = vector3(pos.x, pos.y, pos.z)
        app.to = app.from + EMAIL_OFFSET
        app.rot = vector3(rot.x, rot.y, rot.z)
        app.turn = { t0 = GetGameTimer(), out = true }
    end,
    frame = function(app, s)
        if app.turn then
            if emailTurn(app, s) and app.leaving then P.backToHome() end
            return
        end
        listNav(app)
        if P.pressed(P.C.CANCEL) and P.appBackAllowed() then
            P.horizontalMode(false)
            app.leaving = true
            app.turn = { t0 = GetGameTimer(), out = false }
        end
    end,
    close = function(_, app)
        SetMobilePhoneScale(500.0)
        P.horizontalMode(false)
        local _, s = P.session()
        if app and app.from and not (s and s.hidden) then
            SetMobilePhonePosition(app.from.x, app.from.y, app.from.z)
            SetMobilePhoneRotation(app.rot.x, app.rot.y, app.rot.z, 0)
        end
    end,
}

-- ---- settings ------------------------------------------------------------------------------------------

local SETTINGS = P.data.settings
local THEME, WALLPAPER, RINGTONE, VIBRATE = '2', '4', '1', '3'

local function current(setting)
    return P.settings[SETTINGS.stats[setting]] or 0
end

local function showRoot(s)
    P.replay(s.movie, SETTINGS.root[tostring(current(VIBRATE) == 1 and 1 or 0)])
end

local function showSub(s, setting, highlight)
    local subs = SETTINGS.sub[setting]
    local calls = subs and (subs[tostring(current(setting))] or subs[next(subs)])
    P.replay(s.movie, calls)
    if highlight then P.call(s.movie, 'DISPLAY_VIEW', 22, highlight) end
end

--- A ringtone preview, as their sub-list plays the highlighted one (a second after it opens, and on every
--- move).
local function previewRingtone(app, s)
    local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
    local option = SETTINGS.slotToOption[RINGTONE][tostring(slot)]
    local row = SETTINGS.rows[RINGTONE]
    local ped = PlayerPedId()
    StopPedRingtone(ped)
    local t = GetGameTimer() + 100
    while GetGameTimer() < t do
        Wait(0)
        P.drawScreen()
    end
    if not P.showing(app) then return end
    for _, o in ipairs(row.options) do
        if o.index == option and o.file ~= '' and o.file ~= 'Silent Ringtone Dummy' and not IsPedRingtonePlaying(ped) then
            PlayPedRingtone(o.file, ped, true)
        end
    end
end

local function sampleVibrate(app)
    local passed = GetGameTimer() - app.vibrateFrom
    if passed % 600 <= 300 and passed < 3000 then Citizen.InvokeNative(0xF7A14A1A76B6DD17, 0, 100, 100) end -- SET_CONTROL_SHAKE
    if passed >= 3000 then app.vibrateFrom = nil end
end

local function choose(app, s)
    local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
    local option = SETTINGS.slotToOption[app.setting][tostring(slot)]
    if option == nil or not P.showing(app) then return end
    local key = SETTINGS.stats[app.setting]
    P.settings[key] = option
    TriggerServerEvent('pd_phone:server:setting', key, option)
    if app.setting == THEME then
        P.applyLook()
    elseif app.setting == WALLPAPER then
        P.call(s.movie, 'SET_BACKGROUND_IMAGE', option)
    elseif app.setting == VIBRATE and option == 1 then
        app.vibrateFrom = GetGameTimer()
    end
    showSub(s, app.setting, slot)
end

P.apps.settings = {
    open = function(app, s)
        app.view = 'root'
        showRoot(s)
    end,
    frame = function(app, s)
        if app.vibrateFrom then sampleVibrate(app) end
        if app.view == 'root' then
            listNav(app)
            if P.pressed(P.C.SELECT) then
                local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
                local setting = SETTINGS.slotToSetting[tostring(slot)]
                if setting ~= nil and P.showing(app) then
                    P.sound('Menu_Accept')
                    app.view, app.setting = 'sub', tostring(setting)
                    showSub(s, app.setting)
                    if app.setting == RINGTONE then app.ringFrom = GetGameTimer() end
                end
            elseif P.pressed(P.C.CANCEL) and P.appBackAllowed() then
                P.backToHome()
            end
        else
            local moved = listNav(app)
            if app.setting == RINGTONE and (moved or (app.ringFrom and GetGameTimer() - app.ringFrom > 1000)) then
                app.ringFrom = nil
                previewRingtone(app, s)
                if not P.showing(app) then return end
            end
            if P.pressed(P.C.SELECT) then
                P.sound('Menu_Accept')
                choose(app, s)
            elseif P.pressed(P.C.CANCEL) then
                StopPedRingtone(PlayerPedId())
                P.sound('Menu_Back')
                app.view = 'root'
                showRoot(s)
            end
        end
    end,
    close = function()
        StopPedRingtone(PlayerPedId())
    end,
}
