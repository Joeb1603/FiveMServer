-- DEV: which clothes does the game actually let a ped wear? Some drawables are "valid"
-- (IsPedComponentVariationValid) and have shop data, yet SetPedComponentVariation / SetPedPropIndex
-- silently refuse them (newest DLC tops on build 3258, likely console-only items). For every drawable and
-- texture of WEAR_SLOT ('c11', 'p6', ...) this sets it, reads it back and lists the refused ones as
-- "d:t". Uses the audit studio ped when it exists (tools/clothing/wearable.py sets it up), else the
-- player's ped (whose clothes are put back afterwards).
local ped = STUDIO and STUDIO.ped and DoesEntityExist(STUDIO.ped) and STUDIO.ped or PlayerPedId()
-- WEAR_MAX (optional): only the first so many drawables (wearable.py: rules.SELL_ONLY_BUILD).
-- WEAR_TRACE prints each part to the client log before setting it; WEAR_SKIP = { ['c7:12:0'] = true } skips parts
-- that crash the game (ERR_GEN_MAP on build 3889; components only).
local kind, slot = WEAR_SLOT:sub(1, 1), tonumber(WEAR_SLOT:sub(2))
local refused, tested = {}, 0
if kind == 'p' then
    local d0, t0 = GetPedPropIndex(ped, slot), GetPedPropTextureIndex(ped, slot)
    for d = 0, math.min(WEAR_MAX or 9999, GetNumberOfPedPropDrawableVariations(ped, slot)) - 1 do
        for t = 0, math.max(0, GetNumberOfPedPropTextureVariations(ped, slot, d) - 1) do
            SetPedPropIndex(ped, slot, d, t, true)
            if GetPedPropIndex(ped, slot) ~= d or GetPedPropTextureIndex(ped, slot) ~= t then
                refused[#refused + 1] = d .. ':' .. t
            end
            tested = tested + 1
        end
        Wait(0)   -- every drawable: on build 3889 swapping ten at a time without a frame between sometimes crashed the game (ERR_GEN_MAP)
    end
    if d0 >= 0 then SetPedPropIndex(ped, slot, d0, t0, true) else ClearPedProp(ped, slot) end
else
    local d0, t0, p0 = GetPedDrawableVariation(ped, slot), GetPedTextureVariation(ped, slot), GetPedPaletteVariation(ped, slot)
    for d = 0, math.min(WEAR_MAX or 9999, GetNumberOfPedDrawableVariations(ped, slot)) - 1 do
        for t = 0, math.max(0, GetNumberOfPedTextureVariations(ped, slot, d) - 1) do
            if WEAR_TRACE then print(('[wearable] %s %d:%d'):format(WEAR_SLOT, d, t)) end
            if WEAR_SKIP and WEAR_SKIP[WEAR_SLOT .. ':' .. d .. ':' .. t] then goto skip end
            SetPedComponentVariation(ped, slot, d, t, 0)
            if GetPedDrawableVariation(ped, slot) ~= d or GetPedTextureVariation(ped, slot) ~= t then
                refused[#refused + 1] = d .. ':' .. t
            end
            tested = tested + 1
            ::skip::
        end
        Wait(0)   -- every drawable: on build 3889 swapping ten at a time without a frame between sometimes crashed the game (ERR_GEN_MAP)
    end
    SetPedComponentVariation(ped, slot, d0, t0, p0)
end
return { slot = WEAR_SLOT, tested = tested, refused = table.concat(refused, ','), studio = ped ~= PlayerPedId() }
