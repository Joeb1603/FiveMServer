-- Objects within 9 m of the player whose model matches a list of guessed names, plus doors.
-- Positions are also given relative to the current interior (same frame as clothing_interiors.lua).
local names = {
    'prop_till_01', 'prop_till_02', 'prop_till_03', 'v_ret_gc_cashreg', 'prop_cash_register_01',
    'v_ret_ps_till', 'v_ret_ml_till', 'v_ret_csr_till', 'v_ret_ch_till', 'v_ret_247_till', 'prop_till_01_dam',
    'v_ilev_cs_door', 'v_ilev_ch_glassdoor', 'v_ilev_clothmiddoor', 'v_ilev_clothhidoor', 'v_ilev_csr_door_l',
    'v_ilev_csr_door_r', 'v_ret_ps_curtain', 'v_ret_ch_curtain', 'v_ilev_cs_door01', 'v_ret_ml_door',
    'prop_ss1_mpint_door_l', 'v_ilev_ch_door', 'v_ret_ps_door', 'v_ilev_ps_door', 'v_ilev_cs_changedoor',
    'v_ret_csr_curtain', 'v_ret_mirror', 'v_ilev_store_door', 'v_ret_ps_mirror', 'v_ret_ch_mirror', 'prop_till_01_dam', 'v_ret_fh_till', 'v_ret_gc_till', 'prop_till_02_dam',
}
local byHash = {}
for _, n in ipairs(names) do byHash[joaat(n) & 0xFFFFFFFF] = n end
local ped = PlayerPedId()
local me = GetEntityCoords(ped)
local interior = GetInteriorFromEntity(ped)
local ipos = vec3(GetInteriorPosition(interior))
local rx, ry, rz, rw = GetInteriorRotation(interior)
local yaw = math.deg(math.atan(2 * (rw * rz + rx * ry), 1 - 2 * (ry * ry + rz * rz)))
local function toLocal(c)
    local d = c - ipos
    local r = math.rad(-yaw)
    return vec3(d.x * math.cos(r) - d.y * math.sin(r), d.x * math.sin(r) + d.y * math.cos(r), d.z)
end
local out = { interior = interior, yaw = yaw, unknownNear = 0 }
for _, obj in ipairs(GetGamePool('CObject')) do
    local c = GetEntityCoords(obj)
    if #(c - me) < 9.0 then
        local model = GetEntityModel(obj) & 0xFFFFFFFF
        local name = byHash[model]
        if name then
            out[#out + 1] = { name = name, world = c, heading = GetEntityHeading(obj), localPos = toLocal(c) }
        else
            out.unknownNear = out.unknownNear + 1
        end
    end
end
return out
