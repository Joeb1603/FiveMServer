-- Client: logs the whiskey props every 100 ms for SECS seconds into WHISKY_LOG (read it with a second call:
-- return WHISKY_LOG). Prefix: SECS=12 MODELS={'P_TUMBLER_CS2_S','HEI_PROP_HEIST_TUMBLER_EMPTY','P_WHISKEY_BOTTLE_S'}
local secs = SECS or 12
local models = MODELS or { 'P_TUMBLER_CS2_S', 'HEI_PROP_HEIST_TUMBLER_EMPTY', 'P_WHISKEY_BOTTLE_S', 'P_TUMBLER_01_S' }
SECS, MODELS = nil, nil
WHISKY_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local ped = PlayerPedId()
    local me = GetEntityCoords(ped)
    while GetGameTimer() - t0 < secs * 1000 do
        local row = { t = GetGameTimer() - t0 }
        for _, o in ipairs(GetGamePool('CObject')) do
            local m = GetEntityModel(o)
            for _, name in ipairs(models) do
                if m == GetHashKey(name) and #(GetEntityCoords(o) - me) < 6.0 then
                    local p = GetEntityCoords(o)
                    row[#row + 1] = ('%s net=%s vis=%s anim=%s at=%.2f,%.2f,%.2f'):format(name,
                        tostring(NetworkGetEntityIsNetworked(o)), tostring(IsEntityVisible(o)),
                        tostring(IsEntityPlayingAnim(o, 'mp_safehousewhiskey@', 'enter_glass', 3) == 1 or
                                 IsEntityPlayingAnim(o, 'mp_safehousewhiskey@', 'enter_bot', 3) == 1 or
                                 IsEntityPlayingAnim(o, 'mp_safehousewhiskey@', 'first_shot_base_glass', 3) == 1),
                        p.x, p.y, p.z)
                end
            end
        end
        WHISKY_LOG[#WHISKY_LOG + 1] = row
        Wait(500)
    end
end)
return 'logging'
