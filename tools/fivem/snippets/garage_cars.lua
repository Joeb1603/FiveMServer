-- Server: every vehicle with its routing bucket, model, plate and pd_property garage tag.
-- Duplicates show up as two rows with the same plate (feedback 2026-11-17).
local out = {}
for _, v in ipairs(GetAllVehicles()) do
    local st = Entity(v).state
    local g = st.pdGarageCar
    if g or st.pdPV or st.vehicleid or GetEntityRoutingBucket(v) ~= 0 then out[#out + 1] = {
        bucket = GetEntityRoutingBucket(v), model = GetEntityModel(v), plate = GetVehicleNumberPlateText(v),
        key = g and g.key or nil, display = g and g.display or nil, pv = st.pdPV, id = st.vehicleid,
    } end
end
table.sort(out, function(a, b) return (a.plate or '') < (b.plate or '') end)
return out
