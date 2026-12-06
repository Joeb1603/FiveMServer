-- Client: a reference for the telescope's sounds in a recording: from the nearby telescope, as telescope.lua plays
-- them (PLAY_SOUND_FROM_ENTITY, set TELESCOPE_DOMESTIC), Turn_Limit at 2, 4, 6 s and Zoom_Limit at 8, 10, 12 s
-- after the call (then Turn and Zoom for 1.5 s each at 14 and 17 s); prefix FRONT=true to play them frontend
-- (no position) instead. Read with: return json.encode(TSR_LOG)
local FRONTEND = FRONT == true
FRONT = nil
TSR_LOG = {}
CreateThread(function()
    local m = GetHashKey('prop_t_telescope_01b')
    local me = GetEntityCoords(PlayerPedId())
    local scope
    for _, o in ipairs(GetGamePool('CObject')) do
        if GetEntityModel(o) == m and #(GetEntityCoords(o) - me) < 6.0 then scope = o end
    end
    if not scope then TSR_LOG[1] = 'no telescope' return end
    local t0 = GetGameTimer()
    local function at(t, name, hold)
        while GetGameTimer() - t0 < t * 1000 do Wait(0) end
        local id = GetSoundId()
        if FRONTEND then PlaySoundFrontend(id, name, 'TELESCOPE_DOMESTIC', true)
        else PlaySoundFromEntity(id, name, scope, 'TELESCOPE_DOMESTIC', false, 0) end
        local frames = 0
        local t1 = GetGameTimer()
        while not HasSoundFinished(id) and GetGameTimer() - t1 < (hold or 3000) do frames = frames + 1 Wait(0) end
        if hold then StopSound(id) end
        TSR_LOG[#TSR_LOG + 1] = ('%.2f %s playing %d ms'):format(t, name, GetGameTimer() - t1)
        ReleaseSoundId(id)
    end
    at(2, 'Turn_Limit') at(4, 'Turn_Limit') at(6, 'Turn_Limit')
    at(8, 'Zoom_Limit') at(10, 'Zoom_Limit') at(12, 'Zoom_Limit')
    at(14, 'Turn', 1500) at(17, 'Zoom', 1500)
end)
return 'playing'
