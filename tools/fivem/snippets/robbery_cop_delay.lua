-- CLIENT. pd_robbery: does Rockstar's law response delay hold the police back? Gives the player one star,
-- with the delay (prefix `DELAY = 25`) or without (`DELAY = 0`), and counts the police within 200 m every
-- three seconds for 24 s (the dev bridge waits 30 s at most). Start with no wanted level and no police about (`MODE = 'clear'` clears the stars
-- and reports the count, to see when they have gone). The player should not be ignored by the police.
local id, me = PlayerId(), PlayerPedId()
local function cops()
    local n, c = 0, GetEntityCoords(me)
    for _, p in ipairs(GetGamePool('CPed')) do
        local t = GetPedType(p)
        if (t == 6 or t == 27 or t == 29) and not IsEntityDead(p) and #(GetEntityCoords(p) - c) < 200.0 then n = n + 1 end
    end
    return n
end
if MODE == 'clear' then
    Citizen.InvokeNative(0x0032A6DBA562C518)    -- RESET_LAW_RESPONSE_DELAY_OVERRIDE
    ClearPlayerWantedLevel(id)
    SetPoliceIgnorePlayer(id, false)
    Wait(1000)
    return { cops = cops(), wanted = GetPlayerWantedLevel(id) }
end
local delay = DELAY or 0
if delay > 0 then Citizen.InvokeNative(0xB45EFF719D8427A6, delay + 0.0) end    -- SET_LAW_RESPONSE_DELAY_OVERRIDE
SetPlayerWantedLevel(id, 1, delay > 0)
SetPlayerWantedLevelNow(id, delay > 0)
local out, t0 = {}, GetGameTimer()
for _ = 1, 9 do
    out[#out + 1] = ('%2ds %d'):format((GetGameTimer() - t0) // 1000, cops())
    Wait(3000)
end
return { delay = delay, wanted = GetPlayerWantedLevel(id), counts = table.concat(out, ' | ') }
