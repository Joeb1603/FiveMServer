-- What a barber row does to a ped, as their try-on does it (TRY_ON_NGMP_MENU_OPTION and SAFE_SET_PED_HEAD_OVERLAY
-- in hairdo_shop_core.sch; tools/barber/rockstar.py recorded it for every row, build.py wrote it down):
--   hair     the hair drawable and its colour and highlight (SET_PED_COMP_ITEM_CURRENT_MP with the tints), and
--            with it the hairstyle's own hair overlay (their EQUIP_HAIR_OVERLAY_MP)
--   overlay  a head overlay (beard, eyebrows, chest hair, face paint, makeup...) at an opacity, coloured with
--            the hair or makeup ramp where their code colours it; face paint and eye makeup share a slot with
--            blusher, and setting one takes the other off (`clears`)
--   eyes     the eye colour (contacts: SET_HEAD_BLEND_EYE_COLOR)
-- The same code dresses the clone (previews) and the player's own ped (a purchase).

local NONE = 255 -- SetPedHeadOverlay's "nothing" (their -1)

--- The hairstyle's own hair overlay, as signed hashes (pd_tattoo puts it on with the tattoos).
local function hairOverlay(model, drawable, texture)
    local sex = Barber.MODELS[model]
    local o = sex and Barber.overlays[sex] and Barber.overlays[sex][('%d:%d'):format(drawable, texture)]
    if not o then return nil end
    return Barber.signed(o.coll), Barber.signed(o.preset)
end
exports('hairOverlay', hairOverlay)

--- Clears the ped's decorations and puts back its fade and the player's tattoos (pd_tattoo does both).
function Barber.redecorate(ped)
    if GetResourceState('pd_tattoo') == 'started' then
        exports.pd_tattoo:dress(ped)
        return
    end
    ClearPedDecorations(ped)
    local coll, preset = hairOverlay(GetEntityModel(ped), GetPedDrawableVariation(ped, 2), GetPedTextureVariation(ped, 2))
    if coll then AddPedDecorationFromHashes(ped, coll, preset) end
end

--- What the ped has on that a barber changes: hair (drawable, texture, colour, highlight), every head
--- overlay (index or -1, opacity, colour, second colour) and the eye colour.
function Barber.readLook(ped)
    local look = {
        hair = { GetPedDrawableVariation(ped, 2), GetPedTextureVariation(ped, 2), GetPedHairColor(ped), GetPedHairHighlightColor(ped) },
        overlays = {}, eyes = GetPedEyeColor(ped),
    }
    for slot = 0, 12 do
        local ok, value, _, first, second, opacity = GetPedHeadOverlayData(ped, slot)
        if ok then
            if value == NONE or value < 0 then value = -1 end
            look.overlays[slot] = { value, opacity or 1.0, first or 0, second or 0 }
        else
            look.overlays[slot] = { -1, 1.0, 0, 0 }
        end
    end
    return look
end

--- Puts a row on a ped with the chosen colours (-1 = keep the ped's) and opacity (nil = the row's).
--- Returns nothing; the caller redecorates after a hairstyle change.
function Barber.apply(ped, row, tint1, tint2, opacity, look)
    look = look or Barber.readLook(ped)
    if row.kind == 'hair' then
        SetPedComponentVariation(ped, 2, row.a, row.b, 0)
        local colour = tint1 and tint1 >= 0 and tint1 or look.hair[3]
        local highlight = tint2 and tint2 >= 0 and tint2 or look.hair[4]
        SetPedHairColor(ped, colour, highlight)
    elseif row.kind == 'overlay' then
        local slot = row.a
        local current = look.overlays[slot] or { -1, 1.0, 0, 0 }
        local blend = row.opacity and opacity or row.blend
        SetPedHeadOverlay(ped, slot, row.b >= 0 and row.b or NONE, (blend or 1.0) + 0.0)
        if row.ramp > 0 then
            local colour = tint1 and tint1 >= 0 and tint1 or current[3]
            local second = tint2 and tint2 >= 0 and tint2 or current[4]
            SetPedHeadOverlayColor(ped, slot, row.ramp, colour, second)
        end
        for _, other in ipairs(row.clears) do SetPedHeadOverlay(ped, other, NONE, 0.0) end
    elseif row.kind == 'eyes' then
        SetPedEyeColor(ped, row.a)
    end
end

--- Puts a whole look (from readLook) back on a ped.
function Barber.restore(ped, look)
    SetPedComponentVariation(ped, 2, look.hair[1], look.hair[2], 0)
    SetPedHairColor(ped, look.hair[3], look.hair[4])
    for slot, o in pairs(look.overlays) do
        SetPedHeadOverlay(ped, slot, o[1] >= 0 and o[1] or NONE, (o[2] or 1.0) + 0.0)
        if o[1] >= 0 then
            local ramp = (slot == 1 or slot == 2 or slot == 10) and 1 or (slot == 5 or slot == 8) and 2 or 0
            if ramp > 0 then SetPedHeadOverlayColor(ped, slot, ramp, o[3], o[4]) end
        end
    end
    SetPedEyeColor(ped, look.eyes)
end

--- Is this row, with these colours and opacity, what the look already has? (Their IS_NGMP_ITEM_AND_TINTS_CURRENT:
--- Enter on it is "already have", not a purchase.)
function Barber.isCurrent(look, row, tint1, tint2, opacity)
    if row.kind == 'hair' then
        local h = look.hair
        if h[1] ~= row.a or h[2] ~= row.b then return false end
        if row.colour == 0 then return true end
        return h[3] == tint1 and (row.colour < 2 or h[4] == tint2)
    elseif row.kind == 'overlay' then
        local o = look.overlays[row.a]
        if not o or o[1] ~= row.b then return false end
        if row.b < 0 then return true end
        if row.colour > 0 and o[3] ~= tint1 then return false end
        if row.opacity and math.abs((o[2] or 1.0) - (opacity or 1.0)) > 0.01 then return false end
        return true
    elseif row.kind == 'eyes' then
        return look.eyes == row.a
    end
    return false
end

-- Their REMOVE_PED_CHEST_CLOTHES: in the chest hair menu the (male) clone takes off its top, arms,
-- under-layer, armour, decal, bag and neck item so the chest shows; leaving the menu puts the player's back.
local CHEST_BARE = { { 11, 15 }, { 3, 15 }, { 8, 15 }, { 9, 0 }, { 10, 0 }, { 5, 0 }, { 7, 0 } }

function Barber.chestBare(clone, bare, player)
    for _, c in ipairs(CHEST_BARE) do
        if bare then
            SetPedComponentVariation(clone, c[1], c[2], 0, 0)
        else
            SetPedComponentVariation(clone, c[1], GetPedDrawableVariation(player, c[1]), GetPedTextureVariation(player, c[1]), 0)
        end
    end
end
