-- What a player on a heist run can't do here: a heist is sealed off from the real world (pd_core/shared/seal.lua,
-- tools/heist/PLAN.md M3). Each refusal is the callback's own answer for no.

PDSeal{
    ['pd_carmod:enter'] = { false, 'You cannot use the shop right now.' },
    ['pd_carmod:repair'] = { false, 'You are not in the shop.' },
}
