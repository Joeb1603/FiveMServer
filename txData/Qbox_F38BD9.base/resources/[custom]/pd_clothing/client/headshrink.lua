-- Rockstar's head rule for masks (SET_PED_COMP_ITEM_CURRENT_MP and SET_HEAD_BLEND_UPDATE in
-- ped_component_public.sch): while the player wears a mask tagged SHRINK_HEAD (balaclavas, ski masks, most
-- of the masks: data/shrinkhead.tsv, written by tools/clothing/build_catalog.py), the head shape becomes the
-- model's small default one (male shape 0, female 21; shape mix 0, third mix 0, the skin kept) and every face
-- feature goes to 0, so the mask sits on a head it was made for. Taking the mask off puts the character's own
-- head back (theirs: RESET_PLAYER_HEAD_BLEND_TO_NORM from the saved stats; ours: the head read just before).
--
-- It watches the local player's own ped, whatever put the mask on (a shop's preview, the wardrobe, the
-- Interaction Menu, an outfit, illenium loading the saved look). Head blend data syncs, so others see it.
-- Saves must never keep the small head: exports.pd_clothing:appearance(ped) is getPedAppearance with the real
-- head in it, and every save of ours goes through it. dressHead(clone) puts the real head on a clone made from
-- the player (the tattoo and barber chairs), whose mask comes off.

local MALE, FEMALE = joaat('mp_m_freemode_01'), joaat('mp_f_freemode_01')
local SMALL = { [MALE] = 0, [FEMALE] = 21 }
local SEX = { [MALE] = 'm', [FEMALE] = 'f' }
local FEATURES = 20

local shrinkSet = { m = {}, f = {} } -- sex -> drawable -> texture -> true
do
    local text = LoadResourceFile(GetCurrentResourceName(), 'data/shrinkhead.tsv') or ''
    for line in text:gmatch('[^\n]+') do
        if line:sub(1, 1) ~= '#' then
            local sex, d, tex = line:match('^(%a)\t(%d+)\t([%d,]+)')
            if sex and shrinkSet[sex] then
                local t = {}
                for n in tex:gmatch('%d+') do t[tonumber(n)] = true end
                shrinkSet[sex][tonumber(d)] = t
            end
        end
    end
end

local state = { shrunk = false, model = 0, real = nil } -- real = { blend = {...}, features = {...} }
local recheck = false

local function wantsShrink(ped, model)
    local sex = SEX[model]
    if not sex then return false end
    local t = shrinkSet[sex][GetPedDrawableVariation(ped, 1)]
    return t ~= nil and t[GetPedTextureVariation(ped, 1)] == true
end

local function readHead(ped)
    local b = exports['illenium-appearance']:getPedHeadBlend(ped)
    local f = {}
    for i = 0, FEATURES - 1 do f[i] = GetPedFaceFeature(ped, i) end
    return { blend = b, features = f }
end

--- Is this head the small one we put on (shape and mixes; every feature 0)?
local function isSmall(head, model)
    local b = head.blend
    if not b or b.shapeFirst ~= SMALL[model] or b.shapeSecond ~= 0 or b.shapeThird ~= 0 then return false end
    if math.abs(b.shapeMix or 0) > 0.001 or math.abs(b.thirdMix or 0) > 0.001 then return false end
    for i = 0, FEATURES - 1 do if math.abs(head.features[i] or 0) > 0.001 then return false end end
    return true
end

local function applyHead(ped, head)
    local b = head.blend
    SetPedHeadBlendData(ped, b.shapeFirst, b.shapeSecond, b.shapeThird, b.skinFirst, b.skinSecond, b.skinThird,
        (b.shapeMix or 0) + 0.0, (b.skinMix or 0) + 0.0, (b.thirdMix or 0) + 0.0, false)
    for i = 0, FEATURES - 1 do SetPedFaceFeature(ped, i, (head.features[i] or 0) + 0.0) end
end

local function applySmall(ped, model, real)
    local b = real.blend
    SetPedHeadBlendData(ped, SMALL[model], 0, 0, b.skinFirst, b.skinSecond, b.skinThird, 0.0, (b.skinMix or 0) + 0.0, 0.0, false)
    for i = 0, FEATURES - 1 do SetPedFaceFeature(ped, i, 0.0) end
end

local function tick(ped)
    local model = GetEntityModel(ped)
    if model ~= state.model then state = { shrunk = false, model = model, real = nil } end
    if not SMALL[model] then return end
    local want = wantsShrink(ped, model)
    if want and not state.shrunk then
        local head = readHead(ped)
        if not head.blend then return end
        state.real, state.shrunk = head, true
        applySmall(ped, model, head)
    elseif want and recheck then
        -- something re-applied a look (illenium sets the saved head after the clothes): if the head isn't the
        -- small one any more, what is on now is the real head
        local head = readHead(ped)
        if head.blend and not isSmall(head, model) then
            state.real = head
            applySmall(ped, model, head)
        end
    elseif not want and state.shrunk then
        local head = readHead(ped)
        if state.real and head.blend and isSmall(head, model) then applyHead(ped, state.real) end
        state.shrunk, state.real = false, nil
    end
    recheck = false
end

CreateThread(function()
    local n = 0
    while true do
        Wait(0)
        n += 1
        if n >= 30 then n = 0 recheck = true end -- now and then, in case a look was applied some other way
        local ok, err = pcall(tick, cache.ped)
        if not ok then print(('[pd_clothing] headshrink: %s'):format(err)) Wait(1000) end
    end
end)

-- illenium fires this after applying a look (pd_tattoo's handler re-dresses the tattoos on it): check on the
-- next frame, outside illenium's call
AddEventHandler('rcore_tattoos:applyOwnedTattoos', function() recheck = true end)

--- The ped's look as illenium reads it, with the character's real head where the mask rule put the small one.
HeadShrink = {}
function HeadShrink.appearance(ped)
    ped = ped or cache.ped
    local a = exports['illenium-appearance']:getPedAppearance(ped)
    if a and ped == cache.ped and state.shrunk and state.real then
        a.headBlend = state.real.blend
        local names = {
            'noseWidth', 'nosePeakHigh', 'nosePeakSize', 'noseBoneHigh', 'nosePeakLowering', 'noseBoneTwist',
            'eyeBrownHigh', 'eyeBrownForward', 'cheeksBoneHigh', 'cheeksBoneWidth', 'cheeksWidth', 'eyesOpening',
            'lipsThickness', 'jawBoneWidth', 'jawBoneBackSize', 'chinBoneLowering', 'chinBoneLenght', 'chinBoneSize',
            'chinHole', 'neckThickness',
        }
        a.faceFeatures = a.faceFeatures or {}
        for i, name in ipairs(names) do
            a.faceFeatures[name] = math.floor(((state.real.features[i - 1] or 0) * 10) + 0.5) / 10
        end
    end
    return a
end
exports('appearance', HeadShrink.appearance)

--- Puts the player's real head on a clone of them (made while the small head was on), if it is on.
exports('dressHead', function(clone)
    if state.shrunk and state.real and clone and DoesEntityExist(clone) then applyHead(clone, state.real) end
end)

-- A restart must not leave the small head on (the next start would take it for the real one).
AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if state.shrunk and state.real and DoesEntityExist(cache.ped) then applyHead(cache.ped, state.real) end
end)

--- Dev: what the rule sees.
exports('devHeadShrink', function()
    local ped = cache.ped
    local model = GetEntityModel(ped)
    return {
        shrunk = state.shrunk, wants = wantsShrink(ped, model), mask = GetPedDrawableVariation(ped, 1),
        maskTex = GetPedTextureVariation(ped, 1), real = state.real and state.real.blend or nil,
        now = exports['illenium-appearance']:getPedHeadBlend(ped),
    }
end)
