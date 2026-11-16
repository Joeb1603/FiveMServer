-- The tattoos on the player's own ped. The server holds what is worn (pd_tattoo_owned); this puts it on.
--
-- illenium-appearance owns the ped's decorations: whenever it applies an appearance or a hairstyle it
-- clears every decoration and then fires `rcore_tattoos:applyOwnedTattoos` (its switch for an outside
-- tattoo shop, Config.RCoreTattoosCompatibility). The worn tattoos are added in that handler, so they
-- survive everything illenium does. Decorations on the player's own ped reach other players through the
-- game's appearance sync.
--
-- The hairstyle's own hair overlay (its "fade", which GTA Online keeps in the tattoo system) goes on here
-- too, from pd_barber's data (Rockstar's GET_HAIR_OVERLAY for every hairstyle): illenium's own fade is off
-- (Config.AutomaticFade = false), and a fade chosen in its old barber was lost here anyway, since dressing
-- a ped sets its tattoo list to {}.
--
-- The browsing clone is dressed the same way (Tattoo.dress with the clone): illenium clears it, our
-- handler adds its fade and the tattoos being shown. pd_barber dresses its clone through `dress` below.

Tattoo.worn = {}       -- keys worn by the local player's character (both bodies: only the ped's own go on)
local dressing         -- { ped, keys } while Tattoo.dress runs (illenium calls our handler synchronously)
local fired = false

--- The hair overlay of the ped's hairstyle (pd_barber's data), if it has one.
local function addFade(ped)
    if GetResourceState('pd_barber') ~= 'started' then return end
    local coll, preset = exports.pd_barber:hairOverlay(GetEntityModel(ped), GetPedDrawableVariation(ped, 2),
        GetPedTextureVariation(ped, 2))
    if coll then AddPedDecorationFromHashes(ped, coll, preset) end
end

--- Adds the hairstyle's fade and the tattoos made for the ped's body (none for a ped that isn't a freemode one).
local function add(ped, keys)
    local sex = Tattoo.MODELS[GetEntityModel(ped)]
    if not sex then return end
    addFade(ped)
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

-- pd_barber: dress any ped (its clone in the chair) with the player's worn tattoos and its own hair's fade.
exports('dress', function(ped) Tattoo.dress(ped, Tattoo.worn) end)

-- Dev/testing: what is worn as this client holds it.
exports('devWorn', function()
    local out = {}
    for _, key in ipairs(Tattoo.worn) do
        local t = Tattoo.tattoos[key]
        out[#out + 1] = { key = key, label = t and t.label, text = t and Tattoo.text(t.label) }
    end
    return out
end)
