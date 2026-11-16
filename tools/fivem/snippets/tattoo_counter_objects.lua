-- CLIENT. pd_tattoo / pd_robbery: every object within RADIUS m of AT (prefix `AT = vec3(...) RADIUS = 4.0`),
-- with its model (named when it is one of a few guessed till / counter names), position and heading,
-- nearest first. Used to find the till in the tattoo parlours. Stand near first.
local names = {
    'prop_till_01', 'prop_till_02', 'prop_till_03', 'v_ret_gc_cashreg', 'prop_cash_register_01', 'v_ret_ta_till',
    'v_ret_ps_till', 'v_ret_ml_till', 'v_ret_csr_till', 'v_ret_ch_till', 'v_ret_247_till', 'prop_till_01_dam',
    'v_ret_fh_till', 'v_ret_gc_till', 'prop_till_02_dam', 'v_ilev_ta_tatgun', 'v_ret_ta_stool', 'prop_laptop_01a',
    'v_ret_ta_book1', 'v_ret_ta_box', 'v_ret_ta_gloves', 'v_ret_ta_ink03', 'v_ret_ta_jelly', 'v_ret_ta_mag1',
    'v_ret_ta_mag2', 'v_ret_ta_paproll', 'v_ret_ta_pot1', 'v_ret_ta_pot2', 'v_ret_ta_pot3', 'v_ret_ta_power',
    'v_ret_ta_skull', 'v_ret_ta_spray', 'v_ret_ta_hero', 'v_ret_ta_camera', 'v_ret_ta_firstaid', 'prop_cs_cashenvelope',
}
local byHash = {}
for _, n in ipairs(names) do byHash[joaat(n) & 0xFFFFFFFF] = n end
local at, radius = AT, RADIUS or 4.0
AT, RADIUS = nil, nil
local out = {}
for _, obj in ipairs(GetGamePool('CObject')) do
    local c = GetEntityCoords(obj)
    local d = #(c - at)
    if d <= radius then
        local m = GetEntityModel(obj) & 0xFFFFFFFF
        out[#out + 1] = { d = d, text = ('%.2f m  %s  %.2f %.2f %.2f  h %.1f'):format(d, byHash[m] or ('0x%08X'):format(m), c.x, c.y, c.z, GetEntityHeading(obj)) }
    end
end
table.sort(out, function(a, b) return a.d < b.d end)
local lines = {}
for i = 1, math.min(#out, 40) do lines[i] = out[i].text end
return lines
