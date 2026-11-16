-- The tattoos on the player's own ped. The server holds what is worn (pd_tattoo_owned); this puts it on.
--
-- illenium-appearance owns the ped's decorations: whenever it applies an appearance or a hairstyle it
-- clears every decoration, puts the hair fade back and then fires `rcore_tattoos:applyOwnedTattoos`
-- (its switch for an outside tattoo shop, Config.RCoreTattoosCompatibility). The worn tattoos are added
-- in that handler, so they survive everything illenium does. Decorations on the player's own ped reach
-- other players through the game's appearance sync.
--
-- The browsing clone is dressed the same way (Tattoo.dress with the clone): illenium clears it and puts
-- the hair fade on, our handler adds the tattoos being shown.

Tattoo.worn = {}       -- keys worn by the local player's character (both bodies: only the ped's own go on)
local dressing         -- { ped, keys } while Tattoo.dress runs (illenium calls our handler synchronously)
local fired = false

--- Adds the tattoos made for the ped's body (none for a ped that isn't a freemode one).
local function add(ped, keys)
    local sex = Tattoo.MODELS[GetEntityModel(ped)]
    if not sex then return end
    for _, key in ipairs(keys) do
        local t = Tattoo.tattoos[key]
        if t and t.sex == sex then AddPedDecorationFromHashes(ped, Tattoo.signed(t.coll), Tattoo.signed(t.preset)) end
    end
end

AddEventHandler('rcore_tattoos:applyOwnedTattoos', function()
    fired = true
    if dressing then
        add(dressing.ped, dressing.keys)
    else
        add(PlayerPedId(), Tattoo.worn)
    end
end)

--- Clears the ped's decorations and puts on its hair fade and these tattoos.
function Tattoo.dress(ped, keys)
    if not DoesEntityExist(ped) then return end
    fired = false
    if GetResourceState('illenium-appearance') == 'started' then
        dressing = { ped = ped, keys = keys }
        local ok, err = pcall(function() exports['illenium-appearance']:setPedTattoos(ped, {}) end)
        dressing = nil
        if not ok then print(('^3[pd_tattoo] illenium setPedTattoos failed: %s^7'):format(tostring(err))) end
    end
    if not fired then -- illenium missing or its switch off: no hair fade, but the tattoos are right
        ClearPedDecorations(ped)
        add(ped, keys)
    end
end

--- Puts the worn tattoos on the player's ped again.
function Tattoo.refresh()
    Tattoo.dress(PlayerPedId(), Tattoo.worn)
end

function Tattoo.setWorn(keys)
    Tattoo.worn = keys or {}
    Tattoo.refresh()
end

local function fetch()
    local keys = lib.callback.await('pd_tattoo:worn', false)
    if keys then Tattoo.setWorn(keys) end
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    Wait(1000) -- after illenium has put the saved appearance on (its own handler of the same event)
    fetch()
end)

-- A respawn keeps the ped, but put the tattoos back anyway in case anything on the way cleared them.
AddEventHandler('pd_core:client:respawned', function() Tattoo.refresh() end)

RegisterNetEvent('qbx_core:client:playerLoggedOut', function() Tattoo.worn = {} end)

AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then CreateThread(fetch) end
end)

-- Dev/testing: what is worn as this client holds it.
exports('devWorn', function()
    local out = {}
    for _, key in ipairs(Tattoo.worn) do
        local t = Tattoo.tattoos[key]
        out[#out + 1] = { key = key, label = t and t.label, text = t and Tattoo.text(t.label) }
    end
    return out
end)
