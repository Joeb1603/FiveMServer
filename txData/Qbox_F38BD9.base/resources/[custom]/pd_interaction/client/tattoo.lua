-- Ours (Joe, 2026-11-17): the "Safe Tattoos" row. On (the default, GTA's rule): a new tattoo takes off the
-- worn ones it overlaps. Off: tattoos can overlap. The parlour's server applies it (pd_tattoo keeps it per
-- character in qbx metadata pd_safe_tattoos); this only shows and switches it.

SafeTattoos = {}

local pending      -- the value just sent, until the metadata catches up

function SafeTattoos.enabled()
    if pending ~= nil then return pending end
    local data = exports.qbx_core:GetPlayerData()
    local v = data and data.metadata and data.metadata.pd_safe_tattoos
    return v ~= false
end

function SafeTattoos.set(on)
    pending = on and true or false
    TriggerServerEvent('pd_tattoo:server:safe', pending)
    SetTimeout(3000, function() pending = nil end)
end
