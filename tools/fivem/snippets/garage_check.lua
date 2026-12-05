-- Dev: every garage car's damage now against the record it was made from (state pdGarageCar.props.pdDamage):
-- per car the saved dents' mean and worst shortfall / excess (mm), broken windows (now / saved), headlights, holes
-- and scrapes logged (now / saved). One line per car.
local out = {}
for _, v in ipairs(GetGamePool('CVehicle')) do
    local st = Entity(v).state.pdGarageCar
    local s = st and st.props and st.props.pdDamage
    if s then
        local d = exports.pd_property:devDamage('read', VehToNet(v))
        local sum, worst, n = 0, 0, 0
        for _, x in ipairs(s.dents or {}) do
            local now = #GetVehicleDeformationAtPos(v, x[1] / 100, x[2] / 100, x[3] / 100) * 1000
            local diff = now - x[4]
            sum = sum + math.abs(diff)
            if math.abs(diff) > math.abs(worst) then worst = diff end
            n = n + 1
        end
        local function set(t) local c = {} for _, i in ipairs(t or {}) do c[#c + 1] = tostring(i) end table.sort(c) return table.concat(c, ',') end
        local function lights(l) return ((l or {}).l and 'L' or '-') .. ((l or {}).r and 'R' or '-') end
        out[#out + 1] = ('%s %s: dents %d mean %.0fmm worst %+.0fmm | glass %s / %s | lights %s / %s | holes %d / %d | scrapes %d / %d')
            :format(tostring(Entity(v).state.vehicleid), GetDisplayNameFromVehicleModel(GetEntityModel(v)), n, n > 0 and sum / n or 0, worst,
                set(d.windows), set(s.windows), lights(d.lights), lights(s.lights), #(d.holes or {}), #(s.holes or {}),
                #(d.scrapes or {}), #(s.scrapes or {}))
    end
end
table.sort(out)
return out
