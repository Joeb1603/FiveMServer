-- pd_core: the injury/bleeding system (client/damage/*.lua, client/wounding.lua) is not loaded.
-- These no-op exports keep other resources (e.g. qbx_ambulancejob bandages/painkillers/hospital)
-- from erroring when they call into it.

exports('EnableDamageEffects', function() end)
exports('DisableDamageEffects', function() end)
exports('EnableBleeding', function() end)
exports('DisableBleeding', function() end)
exports('MakePlayerBlackout', function() end)
exports('MakePlayerFadeOut', function() end)
exports('RemoveBleed', function() end)
