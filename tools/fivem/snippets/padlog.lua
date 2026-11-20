-- Dev: for SECS seconds (prefix, default 6), every frame: the most each of the attack / aim controls reached, enabled
-- and disabled, and frames where something disabled them. Read with a second call: return PADLOG
local secs = SECS or 6
SECS = nil
local CONTROLS = { attack = 24, aim = 25, attack2 = 257, vehAttack = 69, rt = 229, lt = 228 }
PADLOG = { frames = 0 }
for name in pairs(CONTROLS) do PADLOG[name] = { max = 0.0, maxDisabled = 0.0, disabledFrames = 0 } end
CreateThread(function()
    local t = GetGameTimer()
    while GetGameTimer() - t < secs * 1000 do
        PADLOG.frames = PADLOG.frames + 1
        for name, c in pairs(CONTROLS) do
            local row = PADLOG[name]
            row.max = math.max(row.max, GetControlNormal(0, c))
            row.maxDisabled = math.max(row.maxDisabled, GetDisabledControlNormal(0, c))
            if not IsControlEnabled(0, c) then row.disabledFrames = row.disabledFrames + 1 end
        end
        Wait(0)
    end
    PADLOG.done = true
end)
return 'started'
