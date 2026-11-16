-- The Eclipse Towers custom apartments' styles (net_realty_new.sch ACTIVATE_IPLS_FOR_CUSTOM_PROPERTY): each
-- penthouse has eight interiors, one IPL each (`apa_v_mp_h_0<style>_<a|b|c>`: their PROPERTY_CUSTOM_APT_2 is
-- `_a`, _3 `_b`, _1 `_c`); the one of the owner's style is requested and the others removed while someone is
-- inside, all removed again after (their ACTIVATE_IPLS_FOR_CUSTOM_PROPERTY(-1, -1)).
-- The interaction menu's Apartment Style (am_pi_menu_header.sch ciPI_SUB_MENU_APT_VARIATION) runs through the
-- exports at the bottom: selecting a style previews it (INITIATE_APT_INTERIOR_CHANGE: a fade and the IPLs
-- swapped), selecting it again asks to confirm, again buys it (pd_property:buyStyle); selecting the owned style
-- or leaving the menu returns to it (RETURN_TO_OWNED_INTERIOR).

local LETTER = { [83] = 'c', [84] = 'a', [85] = 'b' }
local STYLES = 8

local active                       -- { property, variation } of the IPL that is on
local preview                      -- a style being previewed in the menu

--- ACTIVATE_IPLS_FOR_CUSTOM_PROPERTY(property, variation); property nil = all off.
function Prop.customStyle(property, variation)
    for prop, letter in pairs(LETTER) do
        for v = 1, STYLES do
            local ipl = ('apa_v_mp_h_0%d_%s'):format(v, letter)
            if prop == property and v == variation then
                if not IsIplActive(ipl) then RequestIpl(ipl) end
            elseif IsIplActive(ipl) then
                RemoveIpl(ipl)
            end
        end
    end
    active = property and { property = property, variation = variation } or nil
end

local function wanted()
    local state = LocalPlayer.state.pdProperty
    if not state or not LETTER[state.property] then return nil end
    return state.property, preview or (state.variation ~= 0 and state.variation or 1)
end

--- Waits for the new interior to be there and refreshes it (collision and the mess entity sets).
local function settle(property)
    local p = Prop.prop(property)
    local e0 = p.entrance and p.entrance['0']
    local at = Prop.vec(e0.vinplayerloc)
    local t = GetGameTimer() + 5000
    local interior = GetInteriorAtCoords(at.x, at.y, at.z)
    while (interior == 0 or not IsInteriorReady(interior)) and GetGameTimer() < t do
        Wait(50)
        interior = GetInteriorAtCoords(at.x, at.y, at.z)
    end
    if interior ~= 0 then RefreshInterior(interior) end
end

CreateThread(function()
    while true do
        local property, variation = wanted()
        if property and (not active or active.property ~= property or active.variation ~= variation) then
            Prop.customStyle(property, variation)
            settle(property)
        elseif not property and active then
            Prop.customStyle(nil)
        end
        if not property then preview = nil end
        Wait(property and 100 or 500)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and active then Prop.customStyle(nil) end
end)

-- ---- Apartment Style (for pd_interaction) ------------------------------------------------------------

--- The owner inside their own custom apartment: { property, owned, rows = { {variation, name, price} } }, else nil.
exports('styleInfo', function()
    local state = LocalPlayer.state.pdProperty
    if not state or not LETTER[state.property] or state.part ~= 'house' or state.guest then return nil end
    if Prop.me.stage ~= 'inside' then return nil end
    local rows = {}
    local max = Prop.t('GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY', state.property) or 0
    local owned = state.variation ~= 0 and state.variation or 1
    for i = 0, max - 1 do
        if Prop.t('DISABLE_INTERIOR_VARIATION', i, state.property) ~= true or owned == i + 1 then
            rows[#rows + 1] = {
                variation = i + 1,
                name = GetLabelText(Prop.t('GET_PROPERTY_INTERIOR_NAME', i, state.property) or ('PM_APT_VAR_' .. i)),
                price = Prop.t('GET_MP_PROPERTY_INTERIOR_VALUE', i, state.property) or 0,
            }
        end
    end
    return { property = state.property, owned = owned, preview = preview, rows = rows }
end)

--- INITIATE_APT_INTERIOR_CHANGE / RETURN_TO_OWNED_INTERIOR: a fade, the IPLs swapped, the player kept where
--- they stand. variation nil = back to the owned style.
exports('stylePreview', function(variation)
    local state = LocalPlayer.state.pdProperty
    if not state or not LETTER[state.property] then return false end
    local ped = PlayerPedId()
    local here, heading = GetEntityCoords(ped), GetEntityHeading(ped)
    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(0) end
    FreezeEntityPosition(ped, true)
    local owned = state.variation ~= 0 and state.variation or 1
    preview = (variation and variation ~= owned) and variation or nil
    Prop.customStyle(state.property, preview or owned)
    settle(state.property)
    SetEntityCoords(ped, here.x, here.y, here.z - 1.0, false, false, false, false)
    SetEntityHeading(ped, heading)
    FreezeEntityPosition(ped, false)
    Wait(300)
    DoScreenFadeIn(500)
    return true
end)

--- Buys the previewed style; returns ok, price or reason ('NO_MONEY', ...).
exports('styleBuy', function(variation)
    local ok, result = lib.callback.await('pd_property:buyStyle', false, variation)
    if ok then preview = nil end
    return ok, result
end)
