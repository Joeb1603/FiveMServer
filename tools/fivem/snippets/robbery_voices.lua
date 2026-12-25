-- Which spoken lines the shop staff's voices have: a hidden ped of each model by the player, asked
-- DoesContextExistForThisPed for each line. The stores' clerks are given Rockstar's three voices first; other
-- models answer for the voice the game gives them (three peds each, as a model can have several voices).
local CONTEXTS = {
    'SHOP_GREET', 'SHOP_NO_COPS', 'SHOP_GOODBYE', 'SHOP_SCARED', 'APOLOGY_NO_TROUBLE', 'SHOP_HURRYING', 'SHOP_REACT_TO_SHOUT',
    'GUN_BEG', 'SHOP_BRAVE', 'SHOP_THREATENED', 'SHOP_COPS_ARRIVED', 'SHOP_NO_WEAPON', 'SHOP_SHOOTING', 'SHOP_RECOGNISE',
    'SHOP_STUBBORN', 'SHOP_NO_ENTRY', 'SHOP_CLOSED', 'SHOP_GAVE_YOU_EVERYTHING', 'GENERIC_FRIGHTENED_HIGH', 'GENERIC_FRIGHTENED_MED',
    'GENERIC_SHOCKED_HIGH', 'GENERIC_SHOCKED_MED', 'GENERIC_INSULT_HIGH', 'GENERIC_INSULT_MED', 'GENERIC_HI', 'GENERIC_BYE', 'GENERIC_THANKS',
}
local WHO = {
    { 'mp_m_shopkeep_01', 'MP_M_SHOPKEEP_01_CHINESE_MINI_01' }, { 'mp_m_shopkeep_01', 'MP_M_SHOPKEEP_01_LATINO_MINI_01' },
    { 'mp_m_shopkeep_01', 'MP_M_SHOPKEEP_01_PAKISTANI_MINI_01' },
    { 's_f_m_shop_high' }, { 's_f_y_shop_mid' }, { 's_f_y_shop_low' }, { 's_m_y_shop_mask' }, { 's_m_y_ammucity_01' },
    { 's_m_m_ammucountry' }, { 's_f_m_fembarber' }, { 's_m_m_hairdress_01' }, { 'u_m_y_tattoo_01' },
}
local at, out = GetEntityCoords(PlayerPedId()), {}
for _, who in ipairs(WHO) do
    local model = joaat(who[1])
    RequestModel(model)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
    local lacks = {}
    for _ = 1, who[2] and 1 or 3 do
        local ped = CreatePed(4, model, at.x, at.y, at.z + 20.0, 0.0, false, false)
        FreezeEntityPosition(ped, true)
        SetEntityVisible(ped, false, false)
        if who[2] then SetAmbientVoiceName(ped, who[2]) end
        Wait(150)
        for _, c in ipairs(CONTEXTS) do
            if not DoesContextExistForThisPed(ped, c, false) then lacks[c] = (lacks[c] or 0) + 1 end
        end
        DeleteEntity(ped)
    end
    SetModelAsNoLongerNeeded(model)
    local names = {}
    for _, c in ipairs(CONTEXTS) do
        if lacks[c] then names[#names + 1] = c .. (who[2] and '' or ' ' .. lacks[c] .. '/3') end
    end
    out[#out + 1] = (who[2] or who[1]) .. ' lacks: ' .. table.concat(names, ', ')
end
return out
