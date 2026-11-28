-- What a player on a heist run can't do here: a heist is sealed off from the real world (pd_core/shared/seal.lua,
-- tools/heist/PLAN.md M3). Each refusal is the callback's own answer for no.

PDSeal{
    ['pd_tattoo:enter'] = { false, 'You cannot shop right now.' },
}
