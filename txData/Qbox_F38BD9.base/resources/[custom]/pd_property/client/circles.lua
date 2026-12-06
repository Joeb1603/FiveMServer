-- Ours (Joe, 2026-11-17: "no circle on floor for change clothes or shower etc., ideally one for every
-- interaction"): the clothes shops' blue floor circle on every apartment interaction while inside: the drinks
-- and bong (the middle of their trigger box), the shower (their trigger), the wardrobe, each bed side, each TV
-- seat, each radio unit (the garage's in the garage), the telescope (their spot at its side). Brighter while you stand in it; none while you are using
-- one; off with the test menu's "Show shop floor circles" switch, as the shops.

local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
local data = raw and json.decode(raw) or { properties = {} }

local function v3(v) return vector3((v and v.x) or 0.0, (v and v.y) or 0.0, (v and v.z) or 0.0) end
local function mid(a, b) return (v3(a) + v3(b)) / 2 end
local function low(a, b) return math.min(v3(a).z, v3(b).z) end

local cache = {}      -- 'property:variation:part' -> { vector3 floor spots }

local function floorAt(p, hint)
    local ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 1.0, false)
    if ok and math.abs(z - (hint or p.z)) < 2.0 then return vector3(p.x, p.y, z) end
    return vector3(p.x, p.y, hint or p.z)
end

local function spotsFor(state)
    local key = ('%d:%d:%s'):format(state.property, state.variation or 0, state.part)
    if cache[key] then return cache[key] end
    local e = data.properties[('%d:%d'):format(state.property, state.variation or 0)] or data.properties[tostring(state.property)]
    if not e then return {} end
    local raw_ = {}
    if state.part == 'garage' then
        for _, u in ipairs(e.radio and e.radio.garage and e.radio.garage.units or {}) do
            if u.box then raw_[#raw_ + 1] = { mid(u.box.a, u.box.b), low(u.box.a, u.box.b) } end
        end
    else
        for _, a in ipairs(e.activities or {}) do
            if a.areaA and a.areaB then raw_[#raw_ + 1] = { mid(a.areaA, a.areaB), low(a.areaA, a.areaB) } end
        end
        if e.shower and e.shower.vtriggervec then raw_[#raw_ + 1] = { v3(e.shower.vtriggervec), v3(e.shower.vtriggervec).z - 1.0 } end
        if e.wardrobe and e.wardrobe.pos then raw_[#raw_ + 1] = { v3(e.wardrobe.pos), v3(e.wardrobe.pos).z } end
        for _, s in ipairs(e.bed and e.bed.sides or {}) do
            if s.a and s.b then raw_[#raw_ + 1] = { mid(s.a, s.b), low(s.a, s.b) } end
        end
        -- A seat's box runs from the seat (its scenario point, near one end) out over the floor in front: the
        -- circle goes near the far end, where the player stands, not the middle, which on some sofas is on the
        -- cushions or under the seat's edge (Joe: "some of the circles for the couch are on top, some underneath").
        for _, s in ipairs(e.tv and e.tv.seats or {}) do
            if s.a and s.b then
                local a, b = v3(s.a), v3(s.b)
                local sc = s.scenario and v3(s.scenario) or mid(s.a, s.b)
                local far, near = a, b
                if #(b.xy - sc.xy) > #(a.xy - sc.xy) then far, near = b, a end
                local dir = (near.xy - far.xy)
                local len = #dir
                local spot = len > 0.01 and (far.xy + dir / len * math.min(0.35, len / 2)) or far.xy
                raw_[#raw_ + 1] = { vector3(spot.x, spot.y, 0.0), low(s.a, s.b) }
            end
        end
        for _, u in ipairs(e.radio and e.radio.apartment and e.radio.apartment.units or {}) do
            if u.box then raw_[#raw_ + 1] = { mid(u.box.a, u.box.b), low(u.box.a, u.box.b) } end
        end
    end
    local out = {}
    for _, r in ipairs(raw_) do out[#out + 1] = floorAt(vector3(r[1].x, r[1].y, r[2]), r[2]) end
    cache[key] = out
    return out
end

local function circlesOn()
    if GetResourceState('pd_core') ~= 'started' then return true end
    local ok, on = pcall(function() return exports.pd_core:shopCircles() end)
    return not ok or on ~= false
end

local function busy()
    -- invBusy: the wardrobe (pd_clothing's session) and anything else that holds the player
    return Prop.activityRunning or Prop.restBusy or Prop.tvBusy or Prop.radioBusy or Prop.telescopeBusy or Menu.isOpen() or LocalPlayer.state.invBusy
end

CreateThread(function()
    local onCheck, on = 0, true
    while true do
        local state = LocalPlayer.state.pdProperty
        if state and Prop.me.stage == 'inside' then
            if GetGameTimer() > onCheck then on, onCheck = circlesOn(), GetGameTimer() + 2000 end
            if on and not busy() then
                local p = GetEntityCoords(PlayerPedId())
                local spots = spotsFor(state)
                local tele = Prop.telescopeSpot and Prop.telescopeSpot()
                if tele then
                    spots = { table.unpack(spots) }
                    spots[#spots + 1] = floorAt(tele, tele.z)
                end
                for _, c in ipairs(spots) do
                    local d = #(p - c)
                    if d < 12.0 then
                        DrawMarker(25, c.x, c.y, c.z + 0.03, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.9, 0.9, 1.0, 93, 182, 229,
                            d < 0.9 and 200 or 120, false, false, 2, false, nil, nil, false)
                    end
                end
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

exports('devCircles', function()
    local state = LocalPlayer.state.pdProperty
    return state and spotsFor(state) or false
end)
