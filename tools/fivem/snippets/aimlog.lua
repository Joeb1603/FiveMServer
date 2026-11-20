-- Dev: for SECS seconds (prefix, default 4), log every 100 ms whether the player is aiming, the shots fired and
-- whether the game is reading a pad. Read the result with a second call: return AIMLOG
local secs = SECS or 4
SECS = nil
AIMLOG = { aimed = 0, samples = 0, shots = 0, pad = 0 }
CreateThread(function()
    local t = GetGameTimer()
    while GetGameTimer() - t < secs * 1000 do
        AIMLOG.samples = AIMLOG.samples + 1
        if IsPlayerFreeAiming(PlayerId()) then AIMLOG.aimed = AIMLOG.aimed + 1 end
        if IsPedShooting(PlayerPedId()) then AIMLOG.shots = AIMLOG.shots + 1 end
        if not IsUsingKeyboard(2) then AIMLOG.pad = AIMLOG.pad + 1 end
        Wait(100)
    end
    AIMLOG.done = true
end)
return 'started'
