-- The mechanic of each shop, where their script stands him (S_M_M_AutoShop_01; Hao at the airport in
-- their story-mode data), playing their "missmechanic" idle: a local, invincible ped on every client
-- near the shop. Nobody can hurt or rob him (GTA doesn't either).

local DICT = 'missmechanic'
local NEAR = 80.0

local peds = {} -- shop id -> ped

local function spawn(shop)
    local model = joaat(shop.keeper.model)
    if not IsModelInCdimage(model) then model = joaat('S_M_M_AutoShop_01') end
    lib.requestModel(model, 5000)
    lib.requestAnimDict(DICT, 5000)
    local p = shop.keeper.pos
    local ped = CreatePed(26, model, p.x, p.y, p.z, p.w, false, false)
    SetModelAsNoLongerNeeded(model)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedFleeAttributes(ped, 0, false)
    SetPedDiesWhenInjured(ped, false)
    TaskPlayAnim(ped, DICT, 'work2_base', 8.0, -8.0, -1, 1, 0.0, false, false, false)
    return ped
end

CreateThread(function()
    while true do
        local here = GetEntityCoords(cache.ped)
        for id, shop in pairs(Carmod.shops) do
            local close = #(here - shop.keeper.pos.xyz) < NEAR
            if close and not (peds[id] and DoesEntityExist(peds[id])) then
                peds[id] = spawn(shop)
            elseif not close and peds[id] then
                DeleteEntity(peds[id])
                peds[id] = nil
            elseif close and peds[id] and not IsEntityPlayingAnim(peds[id], DICT, 'work2_base', 3) then
                TaskPlayAnim(peds[id], DICT, 'work2_base', 8.0, -8.0, -1, 1, 0.0, false, false, false)
            end
        end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, ped in pairs(peds) do
        if DoesEntityExist(ped) then DeleteEntity(ped) end
    end
end)

-- ---- what he says (their CMOD_DLG_ASK, CMOD_DLG_TIME_WASTE and goodbye) ---------------------------------
-- Their lines are a scripted conversation in the text block "CARMOAU": the shop mechanic is speaker D
-- (13), each root has random lines (root .. "A" names the audio). The goodbye is ambient speech.

local DIALOGUE_SLOT = 14
-- Their IS_PLAYER_CAR_VERY_NICE: these get "nice vehicle" instead of the question.
local VERY_NICE = {}
for _, name in ipairs({ 'adder', 'bullet', 'carbonizzare', 'cheetah', 'cogcabrio', 'coquette', 'elegy2', 'feltzer2',
    'entityxf', 'rapidgt2', 'stingergt', 'vacca', 'ztype' }) do
    VERY_NICE[joaat(name)] = true
end

local function converse(ped, root)
    RequestAdditionalText('CARMOAU', DIALOGUE_SLOT)
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded('CARMOAU', DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    if not DoesTextLabelExist(root .. 'A') then return false end
    CreateNewScriptedConversation()
    AddPedToConversation(13, ped, 'ShopMechanic')
    -- speaker 13, listener 9, volume 0 (their "D90"); a random line of the root, subtitled
    AddLineToConversation(13, GetFilenameForAudioConversation(root .. 'A'), root, 9, 0, true, true, true, false, 0, false, false, false)
    StartScriptConversation(true, true, false, true)
    return true
end

--- kind = 'ask' (driving in), 'waste' (leaving without buying anything), 'bye' (leaving).
function Carmod.mechanicSays(shopId, kind, veh)
    local ped = peds[shopId]
    if not ped or not DoesEntityExist(ped) then return end
    CreateThread(function()
        if kind == 'ask' then
            if veh and VERY_NICE[GetEntityModel(veh)] then
                PlayPedAmbientSpeechNative(ped, 'SHOP_NICE_VEHICLE', 'SPEECH_PARAMS_FORCE')
            else
                converse(ped, 'carmo_want')
            end
        elseif kind == 'waste' then
            converse(ped, 'carmo_waste')
        else
            PlayPedAmbientSpeechNative(ped, 'SHOP_GOODBYE', 'SPEECH_PARAMS_FORCE')
        end
    end)
end
