-- Blips and the chair of each barber shop with its "press E" prompt. The spot is Rockstar's own box by the
-- chair (GET_HAIRDO_SHOP_LOCATE_DATA); a blue floor circle in its middle shows where to stand (like the other
-- shops'), while the barber serves, unless the player switched circles off (pd_core's test menu).

local NEAR_RANGE = 20.0 -- inside this the shop's text is loaded and the box is checked every frame
local Z_SLACK = 0.3

CreateThread(function()
    for _, shop in ipairs(Barber.shops) do
        local blip = AddBlipForCoord(shop.coords.x, shop.coords.y, shop.coords.z)
        SetBlipSprite(blip, shop.blip or 71) -- their RADAR_TRACE_BARBER
        SetBlipScale(blip, 0.8)
        SetBlipAsShortRange(blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(Barber.labels[shop.name] or 'Barber')
        EndTextCommandSetBlipName(blip)
    end
end)

--- Is a point inside the box that runs from a to b, `width` wide, between their heights?
local function inBox(p, box)
    local a, b = box.a, box.b
    local dx, dy = b.x - a.x, b.y - a.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then return false end
    local ux, uy = dx / length, dy / length
    local px, py = p.x - a.x, p.y - a.y
    local along = px * ux + py * uy
    if along < 0.0 or along > length then return false end
    if math.abs(px * uy - py * ux) > box.width / 2 then return false end
    return p.z >= math.min(a.z, b.z) - Z_SLACK and p.z <= math.max(a.z, b.z) + Z_SLACK
end

local function showPrompt()
    if PDNoticeShowing() then return end -- a refusal's help text is up (pd_core/shared/notice.lua)
    if DoesTextLabelExist('HAIR_BROWSE_NG') then
        BeginTextCommandDisplayHelp('HAIR_BROWSE_NG') -- "Press ~a~ to get a makeover."
        AddTextComponentSubstringPlayerName('~INPUT_CONTEXT~')
    else
        BeginTextCommandDisplayHelp('STRING')
        AddTextComponentSubstringPlayerName('Press ~INPUT_CONTEXT~ to get a makeover.')
    end
    EndTextCommandDisplayHelp(0, false, true, -1)
end

--- Is the barber serving? She is pd_robbery's while that resource runs, and doesn't while she is being
--- robbed, is fighting, has run off or is dead (the server refuses the same). Asked a few times a second.
local servingShop, servingValue, servingAt = nil, true, 0
local function serving(shop)
    local now = GetGameTimer()
    if servingShop ~= shop or now - servingAt >= 400 then
        servingShop, servingAt, servingValue = shop, now, true
        if GetResourceState('pd_robbery') == 'started' then
            local at = shop.keeper.pos
            servingValue = exports.pd_robbery:servingAt(vec3(at.x, at.y, at.z + 1.0), 4.0) and true or false
        end
    end
    return servingValue
end

local circlesOn, circlesAt = true, -10000
local function circles()
    local now = GetGameTimer()
    if now - circlesAt >= 1000 then
        circlesAt = now
        circlesOn = GetResourceState('pd_core') ~= 'started' or exports.pd_core:shopCircles()
    end
    return circlesOn
end

--- Where the circle goes: the middle of the box, on the floor (worked out once).
local function circleOf(shop)
    if shop.circle == nil then
        local a, b = shop.entry.a, shop.entry.b
        local x, y = (a.x + b.x) / 2, (a.y + b.y) / 2
        -- From just above the box's floor: from 1 m above its top the probe hit a shop's ceiling and the circle
        -- floated in the air (feedback 2026-11-17).
        local low = math.min(a.z, b.z)
        local found, z = GetGroundZFor_3dCoord(x, y, low + 1.2, false)
        if not found then return nil end   -- not streamed in yet: try again next frame
        if z > low + 1.0 or z < low - 1.5 then z = low end
        shop.circle = vec3(x, y, z)
    end
    return shop.circle
end

for _, shop in ipairs(Barber.shops) do
    local a, b = shop.entry.a, shop.entry.b
    local point = lib.points.new({ coords = (a + b) / 2, distance = NEAR_RANGE, shop = shop })

    function point:onEnter()
        CreateThread(Barber.wantText)
    end

    function point:onExit()
        Barber.doneWithText()
    end

    function point:nearby()
        if Barber.inSession() then return end
        local ped = cache.ped
        if IsPedInAnyVehicle(ped, false) then return end
        if not serving(self.shop) then return end      -- no circle or prompt while the shop can't be used
        local inside = inBox(GetEntityCoords(ped), self.shop.entry)
        if circles() then
            local c = circleOf(self.shop)
            if c then
                DrawMarker(25, c.x, c.y, c.z + 0.03, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.1, 1.1, 1.0, 93, 182, 229,
                    inside and 200 or 120, false, false, 2, false, nil, nil, false)
            end
        end
        if not inside then return end
        showPrompt()
        if IsControlJustReleased(0, 51) then -- INPUT_CONTEXT, the prompt's key (was 38, INPUT_PICKUP: LB on a pad)
            local s = self.shop
            CreateThread(function() Barber.enter(s) end)
        end
    end
end

exports('devInBox', function()
    local p = GetEntityCoords(cache.ped)
    for _, shop in ipairs(Barber.shops) do
        if inBox(p, shop.entry) then return shop.id end
    end
    return false
end)
