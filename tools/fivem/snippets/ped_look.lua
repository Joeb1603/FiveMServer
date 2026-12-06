-- Client: the look of a player's ped as this game sees it (SID = their server id; nil = this player): model,
-- components and props, hair and its colours, head blend, head overlays, eye colour, face features. Run it on both
-- games with the same SID and compare: what differs is what doesn't reach the other player.
local ped = PlayerPedId()
if SID then
    local p = GetPlayerFromServerId(SID)
    SID = nil
    if p == -1 then return 'not here' end
    ped = GetPlayerPed(p)
end
local out = { model = GetEntityModel(ped), comp = {}, prop = {}, overlay = {}, face = {} }
for c = 0, 11 do out.comp[#out.comp + 1] = ('%d:%d/%d/%d'):format(c, GetPedDrawableVariation(ped, c), GetPedTextureVariation(ped, c), GetPedPaletteVariation(ped, c)) end
for p = 0, 7 do out.prop[#out.prop + 1] = ('%d:%d/%d'):format(p, GetPedPropIndex(ped, p), GetPedPropTextureIndex(ped, p)) end
out.hair = ('%d/%d'):format(GetPedHairColor(ped), GetPedHairHighlightColor(ped))
out.eye = GetPedEyeColor(ped)
local blend = { Citizen.InvokeNative(0x2746BD9D88C5C5D0, ped, Citizen.PointerValueIntInitialized(0), Citizen.PointerValueIntInitialized(0), Citizen.PointerValueIntInitialized(0), Citizen.PointerValueIntInitialized(0), Citizen.PointerValueIntInitialized(0), Citizen.PointerValueIntInitialized(0), Citizen.PointerValueFloatInitialized(0), Citizen.PointerValueFloatInitialized(0), Citizen.PointerValueFloatInitialized(0), Citizen.PointerValueIntInitialized(0)) }
out.blendOk = blend[1]
for i = 0, 12 do
    local _, value, _, first, second, opacity = GetPedHeadOverlayData(ped, i)
    out.overlay[#out.overlay + 1] = ('%d:%s/%s/%s/%.2f'):format(i, tostring(value), tostring(first), tostring(second), opacity or -1)
end
for i = 0, 19 do out.face[#out.face + 1] = ('%.2f'):format(GetPedFaceFeature(ped, i)) end
out.face = table.concat(out.face, ',')
out.comp, out.prop, out.overlay = table.concat(out.comp, ' '), table.concat(out.prop, ' '), table.concat(out.overlay, ' ')
out.decorations = GetPedDecorationsState and GetPedDecorationsState(ped) or 'n/a'
return out
