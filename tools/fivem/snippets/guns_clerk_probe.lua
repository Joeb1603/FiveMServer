-- DEV: what the gun shop clerk near the player can say and is playing (speech contexts, animation state).
local me = PlayerPedId()
local clerk
for _, ped in ipairs(GetGamePool('CPed')) do
    local model = GetEntityModel(ped)
    if ped ~= me and (model == joaat('s_m_y_ammucity_01') or model == joaat('s_m_m_ammucountry')) and #(GetEntityCoords(ped) - GetEntityCoords(me)) < 30.0 then
        clerk = ped
    end
end
if not clerk then return { error = 'no clerk near' } end
local dict = 'random@shop_gunstore'
local out = { anims = {}, contexts = {}, frozen = IsEntityPositionFrozen(clerk), networked = NetworkGetEntityIsNetworked(clerk) }
for _, name in ipairs({ '_idle', '_idle_a', '_idle_b', '_greeting', '_positive_goodbye', '_positive_a', '_impatient_a', '_neutral_to_idle' }) do
    out.anims[name] = { playing = IsEntityPlayingAnim(clerk, dict, name, 3), duration = GetAnimDuration(dict, name) }
end
for _, context in ipairs({ 'SHOP_GREET', 'SHOP_BROWSE_GUN', 'SHOP_BROWSE', 'SHOP_SELL', 'SHOP_GOODBYE', 'SHOP_NO_COPS', 'SHOP_BANTER', 'SHOP_BROWSE_MELEE',
    'SHOP_BROWSE_THROWN', 'SHOP_BROWSE_BIG', 'SHOP_BROWSE_ARMOUR', 'SHOP_NO_WEAPON', 'SHOP_SHOOTING', 'GENERIC_HI' }) do
    out.contexts[context] = DoesContextExistForThisPed(clerk, context, false)
end
StopCurrentPlayingAmbientSpeech(clerk)
PlayPedAmbientSpeechNative(clerk, SAY or 'SHOP_GREET', PARAMS or 'SPEECH_PARAMS_FORCE')
local heard = false
for _ = 1, 30 do
    Wait(100)
    if IsAmbientSpeechPlaying(clerk) or IsAnySpeechPlaying(clerk) then heard = true break end
end
out.heard = heard
return out
