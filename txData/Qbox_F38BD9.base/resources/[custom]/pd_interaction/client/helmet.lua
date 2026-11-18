-- Ours (Joe, 2026-11-17): the "Auto Bike Helmet" row. On (the game's own behaviour): the player puts a helmet
-- on when getting on a motorbike. Off: they ride as they are. It is the ped config flag the game reads for that
-- (CPED_CONFIG_FLAG_PutOnMotorcycleHelmet, 35), kept on the ped every second (a new ped after a respawn or
-- a model change starts with the game's default). Kept per player on this machine (resource KVP).

Helmet = {}

local KVP = 'autoHelmet'
local PCF_PUT_ON_MOTORCYCLE_HELMET = 35

local stored = GetResourceKvpInt(KVP)          -- 0 = never set: the game's default, on
local enabled = stored ~= 2

function Helmet.enabled() return enabled end

function Helmet.set(on)
    enabled = on and true or false
    SetResourceKvpInt(KVP, enabled and 1 or 2)
    SetPedConfigFlag(PlayerPedId(), PCF_PUT_ON_MOTORCYCLE_HELMET, enabled)
end

CreateThread(function()
    while true do
        SetPedConfigFlag(PlayerPedId(), PCF_PUT_ON_MOTORCYCLE_HELMET, enabled)
        Wait(1000)
    end
end)
