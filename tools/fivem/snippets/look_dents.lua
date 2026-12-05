-- Dev: do a car's dents apply only once it is seen? For every garage car (state pdGarageCar): its dents' summed
-- depth now (mm), then the gameplay camera turned to look at it for 1.5 s, then again. Returns one line per car.
local ped = PlayerPedId()
local out = {}
local function depth(v, s)
    local sum = 0
    for _, d in ipairs(s.dents or {}) do sum = sum + #GetVehicleDeformationAtPos(v, d[1] / 100, d[2] / 100, d[3] / 100) end
    return sum * 1000
end
local cars = {}
for _, v in ipairs(GetGamePool('CVehicle')) do
    local st = Entity(v).state.pdGarageCar
    local s = st and st.props and st.props.pdDamage
    if s and s.dents and #s.dents > 0 then cars[#cars + 1] = { v = v, s = s, a = depth(v, s) } end
end
for _, c in ipairs(cars) do
    local want = 0
    for _, d in ipairs(c.s.dents) do want = want + d[4] end
    local p, q = GetEntityCoords(ped), GetEntityCoords(c.v)
    local h = GetHeadingFromVector_2d(q.x - p.x, q.y - p.y)
    local t = GetGameTimer() + 1500
    while GetGameTimer() < t do
        SetGameplayCamRelativeHeading(h - GetEntityHeading(ped))
        SetGameplayCamRelativePitch(-10.0, 1.0)
        Wait(0)
    end
    out[#out + 1] = ('%s %s: record %.0f, before look %.0f, after %.0f, on screen %s'):format(tostring(Entity(c.v).state.vehicleid),
        GetDisplayNameFromVehicleModel(GetEntityModel(c.v)), want, c.a, depth(c.v, c.s), tostring(IsEntityOnScreen(c.v)))
end
return out
