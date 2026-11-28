-- No screen flash when the player kills someone (Joe, 2026-11-28: "When you kill someone there is a screen
-- effect, there shouldn't be. going for realism").
--
-- The flash is the game's own, not a script's: about 0.6 s of brighter, washed-out frames from the frame the
-- victim dies (measured on recordings, tools/fivem/killfx.py). It is an animated post effect (stopping every post
-- effect each frame removes it), but none of the 177 names Rockstar's scripts play is running then, so it is
-- stopped by AnimpostfxStopAll. Stopping it from a poll on the victim's death leaves one flashed frame; from the
-- game's damage report (CEventNetworkEntityDamage, same frame) none.
-- Our only other post effect is pd_carmod's Benny's switch, which can't overlap a kill.

local FRAMES = 30 -- the flash lasts about 0.6 s

local stopping = 0

AddEventHandler('gameEventTriggered', function(event, data)
    if event ~= 'CEventNetworkEntityDamage' then return end
    local attacker, fatal = data[2], data[6]
    if fatal ~= 1 and fatal ~= true then return end
    local ped = PlayerPedId()
    if attacker ~= ped and (attacker == 0 or attacker ~= GetVehiclePedIsIn(ped, false)) then return end
    if data[1] == ped then return end -- the player's own death has its own handling (death.lua)
    AnimpostfxStopAll()
    local first = stopping == 0
    stopping = FRAMES
    if not first then return end
    CreateThread(function()
        while stopping > 0 do
            AnimpostfxStopAll()
            stopping = stopping - 1
            Wait(0)
        end
    end)
end)
