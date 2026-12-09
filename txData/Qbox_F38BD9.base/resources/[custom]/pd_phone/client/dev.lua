-- Dev hooks for tools/phone/drive.py (through pd_devbridge's devexec): the phone's state, and the keys it
-- reacts to, pressed by code (the game's own input is tested with tools/fivem/input.py).

local P = Phone

local KEYS = { phone = 27, up = 172, down = 173, left = 174, right = 175, select = 176, back = 177,
               option = 178, extra = 179 }

--- Presses a key for the phone (or the camera / browser that read the same controls): the next check of
--- that control takes it.
exports('devKey', function(name)
    local control = KEYS[name] or tonumber(name)
    if not control then return false end
    P.devKeys[control] = true
    return true
end)

exports('devState', function()
    local state, s = P.session()
    local out = { state = state, settings = P.settings, version = P.data.version }
    if s then
        out.cursor = s.cursor
        out.hidden = s.hidden
        out.threeQuarters = s.threeQuarters
        out.app = s.app and s.app.key or nil
        out.view = s.app and s.app.view or nil
        out.setting = s.app and s.app.setting or nil
        out.moving = s.move ~= nil
    end
    out.inHand = IsPedRunningMobilePhoneTask(PlayerPedId()) == 1 or IsPedRunningMobilePhoneTask(PlayerPedId()) == true
    out.gaps = P.gaps -- frames each drawing missed while up (browser, phone, camera): a flash on screen
    out.gapLog = P.gapLog
    out.frame = GetFrameCount()
    if P.browserState then out.browser = P.browserState() end
    if P.cameraState then out.camera = P.cameraState() end
    if P.callState then out.call = P.callState() end
    out.contacts = {}
    for id in pairs(P.contacts or {}) do out.contacts[#out.contacts + 1] = id end
    return out
end)

--- Dev: a method call on the phone's movie while it is up (arguments as Phone.call takes them), e.g. trying
--- the movie's home-screen icons: devMovie('SET_DATA_SLOT', 1, 0, 42, 0, 'CELL_28').
exports('devMovie', function(method, ...)
    local _, s = P.session()
    if not s or not s.movie then return false end
    P.call(s.movie, method, ...)
    return true
end)
