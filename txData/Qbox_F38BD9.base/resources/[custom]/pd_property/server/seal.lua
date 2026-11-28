-- What a player on a heist run can't do here: a heist is sealed off from the real world (pd_core/shared/seal.lua,
-- tools/heist/PLAN.md M3). Each refusal is the callback's own answer for no.

local NO = { { ok = false, reason = 'NOT_SAFE' } }
PDSeal{
    ['pd_property:enter'] = NO,
    ['pd_property:buy'] = NO,
    ['pd_property:sell'] = NO,
    ['pd_property:buyStyle'] = NO,
    ['pd_property:driveIn'] = NO,
    ['pd_property:arriveByCar'] = NO,
    ['pd_property:impoundPay'] = { { ok = false } },
    ['pd_property:acceptInvite'] = NO,
    ['pd_property:invite'] = { false },
    ['pd_property:invitePlayers'] = { nil },
    ['pd_property:offers'] = { nil },
    ['pd_property:storageSwap'] = { false, 'NOT_SAFE' },
    ['pd_property:storageSell'] = { false, 'NOT_SAFE' },
    ['pd_property:vehicleOffer'] = NO,
    ['pd_property:vehicleBuy'] = NO,
    ['pd_property:lscTracker'] = { { ok = false, label = 'CMOD_INVALID' } },
    ['pd_property:lscInsure'] = { { ok = false, label = 'CMOD_INVALID' } },
    ['pd_property:lscSell'] = { { ok = false, label = 'CMOD_INVALID' } },
    ['pd_property:mechanicRequest'] = { { ok = false, reason = 1 } },
    ['pd_property:morsClaim'] = NO,
}
