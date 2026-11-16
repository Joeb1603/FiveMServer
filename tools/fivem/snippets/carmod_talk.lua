-- Plays one of Rockstar's car mod mechanic lines through the nearest mechanic (dev test).
-- Prefix: ROOT = 'carmo_want' | 'carmo_waste' | 'carmo_welcom'
local me = PlayerPedId()
local best, bd
for _, p in ipairs(GetGamePool('CPed')) do
    if p ~= me and not IsPedAPlayer(p) then
        local m = GetEntityModel(p)
        if m == joaat('S_M_M_AutoShop_01') or m == joaat('IG_HAO') or m == joaat('S_M_M_AutoShop_02') then
            local d = #(GetEntityCoords(p) - GetEntityCoords(me))
            if not bd or d < bd then best, bd = p, d end
        end
    end
end
if not best then return 'no mechanic' end
RequestAdditionalText('CARMOAU', 14)
local t = GetGameTimer() + 5000
while not HasThisAdditionalTextLoaded('CARMOAU', 14) and GetGameTimer() < t do Wait(0) end
local root = ROOT or 'carmo_want'
local file = GetFilenameForAudioConversation(root .. 'A')
CreateNewScriptedConversation()
AddPedToConversation(13, best, 'ShopMechanic')
AddLineToConversation(13, file, root, 9, 0, true, true, true, false, 0, false, false, false)
StartScriptConversation(true, true, false, true)
Wait(1500)
return { dist = bd, model = GetEntityModel(best), file = file, ongoing = IsScriptedConversationOngoing(),
    speaking = IsAnySpeechPlaying(best), line = GetCurrentScriptedConversationLine() }
