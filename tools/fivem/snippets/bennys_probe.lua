-- Benny's (Rockstar's CARMOD_SHOP_SUPERMOD) M0 probe: is everything their shop uses in this game build?
-- Teleport near first (the interior and props only stream in close by). Read-only apart from a brief
-- timecycle check and loading assets.
local out = {}
local function wait(test, ms)
    local deadline = GetGameTimer() + (ms or 3000)
    while not test() and GetGameTimer() < deadline do Wait(0) end
    return test()
end

-- Interior at their browse spot (P 755) and its name hash.
local interior = GetInteriorAtCoords(-211.888, -1324.1129, 29.8893)
out.interior = interior
if interior ~= 0 then
    local _, hash = GetInteriorLocationAndNamehash(interior)
    out.interiorHash = hash
    out.isSupermod = hash == joaat('lr_supermod_int')
    out.interiorReady = IsInteriorReady(interior)
end

-- Door (BCP 583) and the lamp frame (P 2179).
local door = GetClosestObjectOfType(-205.7007, -1310.6917, 30.2957, 3.0, joaat('lr_prop_supermod_door_01'), false, false, false)
out.door = door ~= 0
local frame = GetClosestObjectOfType(-211.596, -1324.139, 33.952, 3.0, joaat('lr_prop_supermod_lframe'), false, false, false)
out.lampFrame = frame ~= 0

-- Benny and the props models.
out.bennyModel = IsModelInCdimage(joaat('ig_benny')) == 1
out.doorModel = IsModelInCdimage(joaat('lr_prop_supermod_door_01')) == 1
out.frameModel = IsModelInCdimage(joaat('lr_prop_supermod_lframe')) == 1

-- Banner.
RequestStreamedTextureDict('ShopUI_Title_Supermod', false)
out.banner = wait(function() return HasStreamedTextureDictLoaded('ShopUI_Title_Supermod') end) == 1

-- Waypoint routes.
for _, name in ipairs({ 'carmod_SM_intro', 'carmod_SM_outro' }) do
    RequestWaypointRecording(name)
    local ok = wait(function() return GetIsWaypointRecordingLoaded(name) end)
    local _, n = WaypointRecordingGetNumPoints(name)
    out[name] = ok and n or false
end

-- Timecycle.
SetTimecycleModifier('INT_smshop_inMOD')
out.timecycle = GetTimecycleModifierIndex()
ClearTimecycleModifier()

-- Audio banks of the upgrade sounds.
out.banks = {}
for _, bank in ipairs({ 'DLC_JA16/MOD_SHOP_SULTANRS', 'DLC_JA16/MOD_SHOP_BANSHEE2', 'VEHICLE_SHOP_HUD_1', 'VEHICLE_SHOP_HUD_2' }) do
    out.banks[bank] = RequestScriptAudioBank(bank, false)
end

-- Benny's dialogue (text block LOWBEAU): plain request, then the DLC request.
local function textFor()
    local r = {}
    for _, root in ipairs({ 'LOWBE_WANT', 'LOWBE_WASTE', 'LOWBE_WELC', 'LOWBE_SCENE', 'LOWBE_NOS' }) do
        r[root] = DoesTextLabelExist(root .. 'SL') == 1 and {
            sl = GetFilenameForAudioConversation(root .. 'SL'),
            a = DoesTextLabelExist(root .. 'A') == 1 and GetFilenameForAudioConversation(root .. 'A') or false,
            one = DoesTextLabelExist(root .. '_1') == 1 and GetLabelText(root .. '_1') or false,
        } or false
    end
    return r
end
RequestAdditionalText('LOWBEAU', 14)
out.lowbeauPlain = wait(function() return HasThisAdditionalTextLoaded('LOWBEAU', 14) end) == 1
if out.lowbeauPlain then
    out.text = textFor()
else
    RequestAdditionalTextForDlc('LOWBEAU', 14)
    out.lowbeauDlc = wait(function() return HasThisAdditionalTextLoaded('LOWBEAU', 14) end) == 1
    if out.lowbeauDlc then out.text = textFor() end
end
return out
