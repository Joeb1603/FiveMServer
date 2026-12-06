-- Client: tries ways of loading the telescope's audio bank, each followed by a frontend Turn (TELESCOPE_DOMESTIC)
-- for 1.5 s, 3 s apart (at 2, 5, 8, 11, 14 s), to see in a recording which makes it audible. Read with:
-- return json.encode(TBT_LOG)
TBT_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local tries = {
        { 'ambient TELESCOPES', function() return RequestAmbientAudioBank('TELESCOPES', false, -1) end },
        { 'script TELESCOPES', function() return RequestScriptAudioBank('TELESCOPES', false, -1) end },
        { 'script SCRIPT\\TELESCOPES', function() return RequestScriptAudioBank('SCRIPT\\TELESCOPES', false, -1) end },
        { 'ambient SCRIPT\\TELESCOPES', function() return RequestAmbientAudioBank('SCRIPT\\TELESCOPES', false, -1) end },
        { 'mission TELESCOPES', function() return RequestMissionAudioBank('TELESCOPES', false, -1) end },
    }
    for i, tr in ipairs(tries) do
        local r
        local t1 = GetGameTimer()
        repeat r = tr[2]() Wait(0) until r == 1 or r == true or GetGameTimer() - t1 > 1500
        while GetGameTimer() - t0 < (2 + (i - 1) * 3) * 1000 do Wait(0) end
        local id = GetSoundId()
        PlaySoundFrontend(id, 'Turn', 'TELESCOPE_DOMESTIC', true)
        local t2 = GetGameTimer()
        while not HasSoundFinished(id) and GetGameTimer() - t2 < 1500 do Wait(0) end
        StopSound(id)
        ReleaseSoundId(id)
        TBT_LOG[#TBT_LOG + 1] = ('%d %s loaded=%s'):format(2 + (i - 1) * 3, tr[1], tostring(r))
    end
end)
return 'trying'
