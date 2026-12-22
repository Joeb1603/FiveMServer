-- Style's Hood, Jacket and Helmet Visor rows (am_pi_menu_header.sch; ped_component_public.sch's
-- SET_HOODED_JACKET_STATE, SET_JACKET_STATE, STORE_HELMET_VISOR_PROP_INDICES and TOGGLE_PLAYER_HELMET_VISOR).
-- They are all questions to the game's own clothing data (restriction tags and variant links), which answer here
-- as in Online, so they run at runtime with the same natives:
--   * Hood (PIM_TCHOOD, PM_CHOOD_0..2: Down / Up / Tucked): a top tagged HOODED_JACKET is swapped for its variant
--     with the HOOD_UP / HOOD_TUCKED tags asked for (GET_ALT_HOODED_JACKET); a FAKE_HAT comes off unless the
--     hood goes up;
--   * Jacket (PIM_TCJACK, PM_CJACK_0..1: Open / Closed): a JACKET-tagged top is swapped for its variant with or
--     without OPEN_JACKET (GET_ALT_JACKET_STATE); not for LOW2_OPEN_CHECK tops;
--   * Helmet Visor (PIM_THELV, PIM_HELV0..1: Down / Up): a HELMET-tagged hat with a variant prop gets its visor
--     prop indices stored and the game's own visor switch forced (PCF_ForceHelmetVisorSwitch).
-- The swapped top is put on with the components its data forces (SET_PED_COMP_ITEM_CURRENT_MP: arms and
-- under-layer), and the look is saved through illenium. Their combo check after it (FORCE_VALID_PED_COMPONENT_
-- COMBO_FOR_ITEM_MP) and their mask / head prop test for a hood going up are not run here.

Style = {}

local N = {
    shopComponent = 0x74C0E2A57EC66760, shopProp = 0x5D5CAFF661DDF6FC,
    forcedCount = 0xC6B9DB42C04DD8C3, forced = 0x6C93ED8C2F74859B,
    variantCount = 0xC17AD0E5752BECDA, variant = 0x6E11F282F11863B6,
    variantPropCount = 0xD40AAC51E8E4C663, variantProp = 0xD81B7F27BC773E66,
    hasTag = 0x341DE7ED1D2A1BFD,
    setVisorIndices = 0x1C031D6376AF8DCE,             -- SET_PED_HELMET_VISOR_PROP_INDICES
}
local ZERO = GetHashKey('0')                           -- 1849449579: a link to a base-game item by index
local SHOP_PED_COMPONENT, SHOP_PED_PROP = 0, 1
local PCF_HasHelmet, PCF_DontTakeOffHelmet, PCF_ForceHelmetVisorSwitch = 34, 36, 419

local function u(v) return (v or 0) & 0xFFFFFFFF end

local function hasTag(hash, tag, kind)
    local r = Citizen.InvokeNative(N.hasTag, hash, GetHashKey(tag), kind or SHOP_PED_COMPONENT, Citizen.ReturnResultAnyway())
    return r == true or r == 1
end

local function count(native, hash)
    return Citizen.InvokeNative(native, hash, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
end

local function links(countNative, native, hash)
    local out = {}
    for i = 0, count(countNative, hash) - 1 do
        local name, value, kind = Citizen.InvokeNative(native, hash, i,
            Citizen.PointerValueInt(), Citizen.PointerValueInt(), Citizen.PointerValueInt())
        out[#out + 1] = { hash = u(name), value = value, kind = kind }
    end
    return out
end

--- GET_SHOP_PED_COMPONENT / _PROP: drawable and texture of a named item (the struct read at their offsets).
local function shopItem(hash, prop)
    local buf = string.rep('\0', 256)
    Citizen.InvokeNative(prop and N.shopProp or N.shopComponent, hash, buf)
    return (string.unpack('<i4', buf, 25)), (string.unpack('<i4', buf, 33))
end

--- A base-game item named by its index in the slot (drawable by drawable, colour by colour).
local function baseItem(ped, slot, index)
    for d = 0, GetNumberOfPedDrawableVariations(ped, slot) - 1 do
        local n = GetNumberOfPedTextureVariations(ped, slot, d)
        if index < n then return d, index end
        index = index - n
    end
    return nil
end

local function topHash(ped)
    return u(GetHashNameForComponent(ped, 11, GetPedDrawableVariation(ped, 11), GetPedTextureVariation(ped, 11)))
end

--- SET_PED_COMP_ITEM_CURRENT_MP for a top: the top, then every component its data forces.
local function putOnTop(ped, hash)
    local d, t = shopItem(hash)
    SetPedComponentVariation(ped, 11, d, t, 0)
    for _, f in ipairs(links(N.forcedCount, N.forced, hash)) do
        if f.kind and f.kind >= 0 and f.kind <= 11 and f.kind ~= 11 then
            local fd, ft
            if f.hash ~= 0 and f.hash ~= ZERO then fd, ft = shopItem(f.hash) else fd, ft = baseItem(ped, f.kind, f.value) end
            if fd then SetPedComponentVariation(ped, f.kind, fd, ft, 0) end
        end
    end
end

local function save(ped)
    -- pd_clothing's copy keeps the real head when a mask has put Rockstar's small one on
    local look = GetResourceState('pd_clothing') == 'started' and exports.pd_clothing:appearance(ped)
        or exports['illenium-appearance']:getPedAppearance(ped)
    TriggerServerEvent('illenium-appearance:server:saveAppearance', look)
end

-- ---- Hood ---------------------------------------------------------------------------------------------

--- GET_ALT_HOODED_JACKET
local function altHood(hash, up, tucked)
    for _, v in ipairs(links(N.variantCount, N.variant, hash)) do
        if v.kind == 11 and v.hash ~= 0 and v.hash ~= ZERO
            and up == hasTag(v.hash, 'HOOD_UP') and tucked == hasTag(v.hash, 'HOOD_TUCKED') then
            return v.hash
        end
    end
    return nil
end

--- IS_PED_WEARING_HOODED_JACKET: nil, or 0 down / 1 up / 2 tucked.
function Style.hood()
    local ped = PlayerPedId()
    local hash = topHash(ped)
    if not hasTag(hash, 'HOODED_JACKET') then return nil end
    if hasTag(hash, 'HOOD_UP') then return 1 end
    if hasTag(hash, 'HOOD_TUCKED') then return 2 end
    return 0
end

--- Their availability: a hooded top that has another state to go to, on foot.
function Style.hoodAvailable()
    local ped = PlayerPedId()
    local state = Style.hood()
    if state == nil or IsPedInAnyVehicle(ped, false) then return false end
    local hash = topHash(ped)
    return altHood(hash, state ~= 1, false) ~= nil or altHood(hash, false, true) ~= nil or altHood(hash, false, false) ~= nil
end

--- SET_HOODED_JACKET_STATE(state): 0 down, 1 up, 2 tucked. Returns whether it changed.
function Style.setHood(state)
    local ped = PlayerPedId()
    local hash = topHash(ped)
    if not hasTag(hash, 'HOODED_JACKET') then return false end
    if hasTag(hash, 'HOOD_UP') == (state == 1) and hasTag(hash, 'HOOD_TUCKED') == (state == 2) then return false end
    local alt = altHood(hash, state == 1, state == 2)
    if not alt then return false end
    if state ~= 1 then
        local hat = u(GetHashNameForProp(ped, 0, GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0)))
        if hasTag(hat, 'FAKE_HAT', SHOP_PED_PROP) then ClearPedProp(ped, 0) end
    end
    putOnTop(ped, alt)
    save(ped)
    return true
end

-- ---- Jacket -------------------------------------------------------------------------------------------

--- GET_ALT_JACKET_STATE
local function altJacket(hash, open)
    for _, v in ipairs(links(N.variantCount, N.variant, hash)) do
        if v.kind == 11 and v.hash ~= 0 and v.hash ~= ZERO and hasTag(v.hash, 'JACKET') and open == hasTag(v.hash, 'OPEN_JACKET') then
            return v.hash
        end
    end
    return nil
end

--- nil when the row is unavailable, else 0 open / 1 closed (their PM_CJACK_ index).
function Style.jacket()
    local ped = PlayerPedId()
    local hash = topHash(ped)
    if not hasTag(hash, 'JACKET') or hasTag(hash, 'LOW2_OPEN_CHECK') or IsPedInAnyVehicle(ped, false) then return nil end
    local open = hasTag(hash, 'OPEN_JACKET')
    if not altJacket(hash, not open) then return nil end
    return open and 0 or 1
end

--- SET_JACKET_STATE(open)
function Style.setJacket(open)
    local ped = PlayerPedId()
    local hash = topHash(ped)
    if not hasTag(hash, 'JACKET') or open == hasTag(hash, 'OPEN_JACKET') then return false end
    local alt = altJacket(hash, open)
    if not alt then return false end
    putOnTop(ped, alt)
    save(ped)
    return true
end

-- ---- Helmet Visor -------------------------------------------------------------------------------------

local function hatHash(ped)
    return u(GetHashNameForProp(ped, 0, GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0)))
end

--- nil when not wearing a helmet with a visor, else 0 down / 1 up (IS_THIS_PED_HELMET_VISOR_UP: ALT_HELMET).
function Style.visor()
    local ped = PlayerPedId()
    if GetPedPropIndex(ped, 0) < 0 then return nil end
    local hash = hatHash(ped)
    if not hasTag(hash, 'HELMET', SHOP_PED_PROP) or count(N.variantPropCount, hash) <= 0 then return nil end
    return hasTag(hash, 'ALT_HELMET', SHOP_PED_PROP) and 1 or 0
end

--- STORE_HELMET_VISOR_PROP_INDICES then TOGGLE_PLAYER_HELMET_VISOR: the game swaps the visor itself.
function Style.toggleVisor()
    local ped = PlayerPedId()
    if Style.visor() == nil then return false end
    local hash = hatHash(ped)
    local alt = links(N.variantPropCount, N.variantProp, hash)[1]
    if not alt or alt.hash == 0 or alt.hash == ZERO then return false end
    local altProp = shopItem(alt.hash, true)
    local mine = GetPedPropIndex(ped, 0)
    local up = hasTag(hash, 'ALT_HELMET', SHOP_PED_PROP)
    Citizen.InvokeNative(N.setVisorIndices, ped, up, up and mine or altProp, up and altProp or mine)
    SetPedConfigFlag(ped, PCF_HasHelmet, true)
    SetPedConfigFlag(ped, PCF_ForceHelmetVisorSwitch, true)
    if not IsPedInAnyVehicle(ped, true) then SetPedConfigFlag(ped, PCF_DontTakeOffHelmet, true) end
    CreateThread(function()
        Wait(2500)
        -- Not while a shop has the player: the ped wears what is only being tried on then (and the barber has their hat).
        while LocalPlayer.state.invBusy do
            repeat Wait(250) until not LocalPlayer.state.invBusy
            Wait(1500)
        end
        save(PlayerPedId())
    end)
    return true
end
