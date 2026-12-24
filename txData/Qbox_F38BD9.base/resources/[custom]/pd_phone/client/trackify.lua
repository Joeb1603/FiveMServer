-- Trackify in Online (appTrackify.sc, its several-targets half): only on the phone while a job turns it on (their
-- ENABLE_MULTIPLAYER_TRACKIFY_APP), at the bottom right of the home screen. A radar round the player, the way they
-- face at the top, with up to four targets on it: a target's place goes to the movie eight times a second as an
-- angle and a distance, and it pings more often the nearer the last one is.
-- The job (pd_mission's client/trackify.lua) says where the targets are, every so often: exports trackify, trackifyOpen.

local P = Phone

local VIEW, SLOT, ICON = 23, 8, 42
local UPDATE_MS, RANGE = 125, 100
local PING_MS_PER_M, PING_LEAST_MS, PING_MOST_MS = 30, 150, 2000
local GONE = -99                                       -- an angle that takes the target off the radar

local targets                                          -- { vector3 or false, ... }, nil: the app isn't there

--- A job's app on the phone or not: its row among the apps, and its icon among the home screen's calls (one at a time).
function P.jobApp(key, on, icon, label, script)
    local n
    for k, a in ipairs(P.data.apps) do if a.app == key then n = k end end
    if (n ~= nil) == on then return end
    if on then
        P.data.apps[#P.data.apps + 1] = { app = key, icon = icon, label = label, script = script, slot = SLOT }
        P.data.home[#P.data.home + 1] = { 'SET_DATA_SLOT', { { 'i', 1 }, { 'i', SLOT }, { 'i', icon }, { 'i', 0 }, { 'l', label, {} }, { 'i', 255 } } }
    else
        table.remove(P.data.apps, n)
        for k = #P.data.home, 1, -1 do
            local params = P.data.home[k][2]
            if params[2][2] == SLOT then table.remove(P.data.home, k) end
        end
    end
    local state, s = P.session()
    if state == 'up' and s and not s.app then
        if not on and s.cursor == SLOT then s.cursor = 4 end
        P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 1)
        P.showHome()
    end
end

local function plot(s)
    local ped = PlayerPedId()
    local at, facing = GetEntityCoords(ped), GetEntityHeading(ped)
    local last = 0.0
    for n, target in ipairs(targets or {}) do
        local angle, flat, up = GONE, 0, 0.0
        if target then
            local dx, dy = target.x - at.x, target.y - at.y
            -- (theirs is clockwise from north, less the way the player faces; headings go the other way round)
            angle = math.floor((math.deg(math.atan(dx, dy)) + facing) % 360.0)
            flat, up, last = math.floor(math.sqrt(dx * dx + dy * dy)), target.z - at.z, #(target - at)
        end
        BeginScaleformMovieMethod(s.movie, 'SET_DATA_SLOT')
        for _, v in ipairs({ VIEW, n - 1, angle, flat, RANGE }) do ScaleformMovieMethodAddParamInt(v) end
        ScaleformMovieMethodAddParamBool(true)         -- (no loading screen in Online)
        ScaleformMovieMethodAddParamBool(true)         -- the target's arrow
        ScaleformMovieMethodAddParamFloat(up + 0.0)
        ScaleformMovieMethodAddParamInt(0)             -- up / down arrows: only for objects on other floors
        EndScaleformMovieMethod()
    end
    P.call(s.movie, 'DISPLAY_VIEW', VIEW, 1)
    return last
end

P.apps.trackify = {
    open = function(app, s)
        app.dist = plot(s)
        app.plotted, app.pinged = GetGameTimer(), GetGameTimer()
        P.softKeys(false, 13, true, 4, false, 1)
    end,
    frame = function(app, s)
        if not targets or P.pressed(P.C.CANCEL) and P.appBackAllowed() then
            P.backToHome()
            return
        end
        InvalidateIdleCam()
        InvalidateVehicleIdleCam()
        local now = GetGameTimer()
        if now - app.plotted > UPDATE_MS then
            app.plotted, app.dist = now, plot(s)
        end
        local since = now - app.pinged
        if since > PING_MOST_MS or since > PING_LEAST_MS and since > math.floor(app.dist) * PING_MS_PER_M then
            app.pinged = now
            P.call(s.movie, 'APP_FUNCTION', 1)
        end
    end,
}

--- For a job: where the targets are ({ {x, y, z} or false, ... }: false takes one off), or nil to take the app off.
exports('trackify', function(list)
    if not P.data then return false end
    if list then
        targets = {}
        for n = 1, 4 do
            local t = list[n]
            if t == nil then break end
            targets[n] = t and vector3(t.x, t.y, t.z) or false
        end
    else
        targets = nil
    end
    P.jobApp('trackify', targets ~= nil, ICON, 'CELL_28', 'appTrackify')
    return true
end)

--- Their IS_CELLPHONE_TRACKIFY_IN_USE.
exports('trackifyOpen', function()
    local state, s = P.session()
    return state == 'up' and s ~= nil and s.app ~= nil and s.app.key == 'trackify'
end)
