-- Client: for SECS seconds, logs every 100 ms the liquid bones (local z of bones 2..12) of the visible whiskey
-- glass near the player, and which anim it plays. Read with: return json.encode(WB_LOG)
local secs = SECS or 20
SECS = nil
WB_LOG = {}
local names = { 'enter_glass', 'first_shot_base_glass', 'second_shot_glass', 'second_shot_base_glass', 'exit_sober_glass' }
local models = { GetHashKey('P_TUMBLER_CS2_S'), GetHashKey('P_TUMBLER_01_S'), GetHashKey('HEI_PROP_HEIST_TUMBLER_EMPTY') }
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < secs * 1000 do
        local me = GetEntityCoords(PlayerPedId())
        local row = { t = GetGameTimer() - t0 }
        for _, o in ipairs(GetGamePool('CObject')) do
            local m = GetEntityModel(o)
            local ok = false
            for _, h in ipairs(models) do if m == h then ok = true end end
            if ok and IsEntityVisible(o) and #(GetEntityCoords(o) - me) < 4.0 then
                local playing = '-'
                for _, a in ipairs(names) do
                    if IsEntityPlayingAnim(o, 'mp_safehousewhiskey@', a, 3) then
                        playing = a .. '@' .. ('%.2f'):format(GetEntityAnimCurrentTime(o, 'mp_safehousewhiskey@', a))
                    end
                end
                local zs = {}
                for i = 2, math.min(12, GetEntityBoneCount(o) - 1) do
                    local w = GetWorldPositionOfEntityBone(o, i)
                    local l = GetOffsetFromEntityGivenWorldCoords(o, w.x, w.y, w.z)
                    zs[#zs + 1] = ('%.2f'):format(l.z)
                end
                row[#row + 1] = ('%d net=%s %s bones=%d z=%s'):format(m & 0xffff, tostring(NetworkGetEntityIsNetworked(o)),
                    playing, GetEntityBoneCount(o), table.concat(zs, ','))
            end
        end
        WB_LOG[#WB_LOG + 1] = row
        Wait(100)
    end
end)
return 'logging'
