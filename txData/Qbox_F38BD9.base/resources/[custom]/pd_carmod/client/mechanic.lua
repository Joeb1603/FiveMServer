-- The mechanic of each shop, where their script stands him (S_M_M_AutoShop_01; Hao at the airport in
-- their story-mode data; Benny at Benny's), playing their "missmechanic" idle: a local, invincible ped on
-- every client near the shop. Nobody can hurt or rob him (GTA doesn't either). Benny wears his glasses and
-- watch (their SET_PED_PROP_INDEX on him) and, while someone browses, now and then one of their corona
-- idles (DO_EVENT_LOWRIDER_IDLE, every 10 s).

local DICT = 'missmechanic'
local NEAR = 80.0

local peds = {} -- shop id -> ped

local function spawn(shop)
    local model = joaat(shop.keeper.model)
    if not IsModelInCdimage(model) then model = joaat('S_M_M_AutoShop_01') end
    -- (ox_lib throws when these take too long: the next pass tries again, the loop goes on)
    if not (pcall(lib.requestModel, model, 5000) and pcall(lib.requestAnimDict, DICT, 5000)) then return nil end
    local p = shop.keeper.pos
    local ped = CreatePed(26, model, p.x, p.y, p.z, p.w, false, false)
    SetModelAsNoLongerNeeded(model)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedFleeAttributes(ped, 0, false)
    SetPedDiesWhenInjured(ped, false)
    if shop.kind == 'bennys' then
        SetPedPropIndex(ped, 1, 0, 0, true)   -- ANCHOR_EYES
        SetPedPropIndex(ped, 6, 0, 0, true)   -- ANCHOR_LEFT_WRIST
    end
    TaskPlayAnim(ped, DICT, 'work2_base', 8.0, -8.0, -1, 1, 0.0, false, false, false)
    return ped
end

-- Benny's idles while someone browses (their DO_EVENT_LOWRIDER_IDLE picks one at random every 10 s).
local CORONA_IDLES = {
    { 'anim@mp_corona_idles@male_a@idle_b', 'idle_b' },
    { 'anim@mp_corona_idles@male_a@idle_c', 'idle_c' },
    { 'anim@mp_corona_idles@male_c@idle_a', 'idle_a' },
}
local nextIdle = 0

local function idling(ped)
    for _, idle in ipairs(CORONA_IDLES) do
        if IsEntityPlayingAnim(ped, idle[1], idle[2], 3) then return true end
    end
    return false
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
            elseif close and peds[id] and shop.kind == 'bennys' and Carmod.inSession() and GetGameTimer() >= nextIdle then
                nextIdle = GetGameTimer() + 10000
                local idle = CORONA_IDLES[math.random(#CORONA_IDLES)]
                if pcall(lib.requestAnimDict, idle[1], 3000) then
                    TaskPlayAnim(peds[id], idle[1], idle[2], 4.0, -4.0, -1, 0, 0.0, false, false, false)
                end
            elseif close and peds[id] and not IsEntityPlayingAnim(peds[id], DICT, 'work2_base', 3)
                and not (shop.kind == 'bennys' and idling(peds[id])) then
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
-- Their lines are a scripted conversation: at Los Santos Customs the shop mechanic in the text block
-- "CARMOAU" (speaker D = 13, "ShopMechanic"); at Benny's Benny in "LOWBEAU", a DLC block (speaker 3,
-- "BENNY"). Each root has random lines (root .. "A" names the audio); a scene (Benny's first-visit
-- talk) has numbered lines instead. The goodbye is ambient speech.

local DIALOGUE_SLOT = 14
local SPEAKERS = {
    lsc = { block = 'CARMOAU', speaker = 13, voice = 'ShopMechanic', dlc = false,
        roots = { ask = 'carmo_want', waste = 'carmo_waste' } },
    bennys = { block = 'LOWBEAU', speaker = 3, voice = 'BENNY', dlc = true,
        roots = { ask = 'LOWBE_WANT', waste = 'LOWBE_WASTE', welcome = 'LOWBE_WELC' } },
}
-- Their IS_PLAYER_CAR_VERY_NICE: these get "nice vehicle" instead of the question.
local VERY_NICE = {}
for _, name in ipairs({ 'adder', 'bullet', 'carbonizzare', 'cheetah', 'cogcabrio', 'coquette', 'elegy2', 'feltzer2',
    'entityxf', 'rapidgt2', 'stingergt', 'vacca', 'ztype' }) do
    VERY_NICE[joaat(name)] = true
end

local function loadBlock(who)
    if who.dlc then RequestAdditionalTextForDlc(who.block, DIALOGUE_SLOT) else RequestAdditionalText(who.block, DIALOGUE_SLOT) end
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(who.block, DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    return HasThisAdditionalTextLoaded(who.block, DIALOGUE_SLOT)
end

-- Speaker / listener / volume of line `n` of a root, from its SL label ("390390..." three digits a line).
local function speakerOf(root, n)
    local sl = DoesTextLabelExist(root .. 'SL') and GetFilenameForAudioConversation(root .. 'SL') or ''
    local i = (n - 1) * 3 + 1
    local function digit(at)
        local c = sl:sub(at, at)
        return c:match('%d') and tonumber(c) or (c ~= '' and (c:byte() - 55)) or nil   -- 'A' = 10 ...
    end
    return digit(i), digit(i + 1), digit(i + 2)
end

local function converse(ped, who, root)
    if not loadBlock(who) then return false end
    CreateNewScriptedConversation()
    AddPedToConversation(who.speaker, ped, who.voice)
    if DoesTextLabelExist(root .. 'A') then
        -- a random line of the root, subtitled (listener 9, volume 0: their "x90")
        AddLineToConversation(who.speaker, GetFilenameForAudioConversation(root .. 'A'), root, 9, 0, true, true, true, false, 0, false, false, false)
    else
        -- a scene: its numbered lines in order
        local n = 1
        while DoesTextLabelExist(('%s_%d'):format(root, n)) do
            local speaker, listener, volume = speakerOf(root, n)
            local label = ('%s_%d'):format(root, n)
            AddLineToConversation(speaker or who.speaker, GetFilenameForAudioConversation(label), label, listener or 9, volume or 0,
                false, true, true, false, 0, false, false, false)
            n = n + 1
        end
        if n == 1 then return false end
    end
    StartScriptConversation(true, true, false, true)
    return true
end

--- what ='ask' (driving in), 'waste' (leaving without buying anything), 'bye' (leaving), 'welcome' (Benny's
--- first visit), 'scene:<root>' (a scripted scene of lines), 'speech:<context>' (an ambient line).
function Carmod.mechanicSays(shopId, what, veh)
    local ped = peds[shopId]
    if not ped or not DoesEntityExist(ped) then return end
    local shop = Carmod.shops[shopId]
    local who = SPEAKERS[shop.kind] or SPEAKERS.lsc
    CreateThread(function()
        if what == 'ask' and shop.kind ~= 'bennys' and veh and VERY_NICE[GetEntityModel(veh)] then
            PlayPedAmbientSpeechNative(ped, 'SHOP_NICE_VEHICLE', 'SPEECH_PARAMS_FORCE')
        elseif who.roots[what] then
            converse(ped, who, who.roots[what])
        elseif what:sub(1, 6) == 'scene:' then
            -- scene:<text block>:<root> (their first-visit scenes are in their own blocks)
            local block, root = what:match('^scene:([^:]+):(.+)$')
            converse(ped, { block = block, speaker = who.speaker, voice = who.voice, dlc = who.dlc }, root)
        elseif what:sub(1, 7) == 'speech:' then
            PlayPedAmbientSpeechNative(ped, what:sub(8), 'SPEECH_PARAMS_FORCE')
        else
            PlayPedAmbientSpeechNative(ped, 'SHOP_GOODBYE', 'SPEECH_PARAMS_FORCE')
        end
    end)
end

-- Ours: in the country shops the car is worked on where it stopped, and the shop camera can end up right behind
-- the mechanic (at Beeker's he filled half the screen). While a visit is on, he isn't drawn for this player when
-- he stands within 2 m of the camera.
CreateThread(function()
    while true do
        local sleep = 500
        if Carmod.inSession() then
            sleep = 0
            local cam = GetFinalRenderedCamCoord()
            for _, ped in pairs(peds) do
                if DoesEntityExist(ped) and #(GetEntityCoords(ped) - cam) < 2.0 then SetEntityLocallyInvisible(ped) end
            end
        end
        Wait(sleep)
    end
end)

exports('devKeeper', function(shopId) return peds[shopId] end)
