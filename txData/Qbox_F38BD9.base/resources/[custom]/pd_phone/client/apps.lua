-- The phone's apps. Each opens on the screen its own script draws in Online for a character with nothing in
-- it (recorded from their app's start-up: contacts, texts, email, the job list, Quick Job, SecuroServ).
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

for _, key in ipairs({ 'contacts', 'texts', 'email', 'joblist', 'quickjob', 'boss' }) do
    P.apps[key] = listApp(key)
end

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
local function previewRingtone(s)
    local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION')
    local option = SETTINGS.slotToOption[RINGTONE][tostring(slot)]
    local row = SETTINGS.rows[RINGTONE]
    local ped = PlayerPedId()
    StopPedRingtone(ped)
    Wait(100)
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
    local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION')
    local option = SETTINGS.slotToOption[app.setting][tostring(slot)]
    if option == nil then return end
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
                local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION')
                local setting = SETTINGS.slotToSetting[tostring(slot)]
                if setting ~= nil then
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
                previewRingtone(s)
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
