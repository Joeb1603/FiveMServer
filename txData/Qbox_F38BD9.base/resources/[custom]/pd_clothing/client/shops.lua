-- Blips, the floor circle at each till (only while the assistant serves; players can switch circles
-- off), and the "press E" prompt (the mask shop's: Rockstar's blip and
-- their CSHOP_TRY_MASK wording).

local MARKER_DRAW_RANGE = 15.0

CreateThread(function()
    for _, shop in ipairs(Clothing.shops) do
        local blip = AddBlipForCoord(shop.circle.x, shop.circle.y, shop.circle.z)
        SetBlipSprite(blip, shop.masks and 362 or 73) -- RADAR_TRACE_MASK / RADAR_TRACE_CLOTHES_STORE
        SetBlipScale(blip, 0.8)
        SetBlipAsShortRange(blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(shop.brand)
        EndTextCommandSetBlipName(blip)
    end
end)

local function drawCircle(shop, near)
    local c = shop.circle
    local alpha = near and 200 or 120
    DrawMarker(25, c.x, c.y, c.z - 0.97, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.1, 1.1, 1.0, 93, 182, 229, alpha,
        false, false, 2, false, nil, nil, false)
end

local function showPrompt(shop)
    if PDNoticeShowing() then return end -- a refusal's help text is up (pd_core/shared/notice.lua)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(shop.masks and 'Press ~INPUT_CONTEXT~ to browse masks.' or 'Press ~INPUT_CONTEXT~ to browse clothes.')
    EndTextCommandDisplayHelp(0, false, true, -1)
end

--- Is the shop's assistant serving? She is pd_robbery's while that resource runs, and doesn't while she is
--- being robbed, has run off or is dead (the server refuses the same). Asked a few times a second.
local servingShop, servingValue, servingAt = nil, true, 0
local function serving(shop)
    local now = GetGameTimer()
    if servingShop ~= shop or now - servingAt >= 400 then
        servingShop, servingAt, servingValue = shop, now, true
        if GetResourceState('pd_robbery') == 'started' then
            servingValue = exports.pd_robbery:servingAt(shop.circle, 15.0) and true or false
        end
    end
    return servingValue
end

--- The floor circle is a helper players can switch off (pd_core's test menu: "Show shop floor circles").
local circlesOn, circlesAt = true, -10000
local function circles()
    local now = GetGameTimer()
    if now - circlesAt >= 1000 then
        circlesAt = now
        circlesOn = GetResourceState('pd_core') ~= 'started' or exports.pd_core:shopCircles()
    end
    return circlesOn
end

for _, shop in ipairs(Clothing.shops) do
    local point = lib.points.new({ coords = shop.circle, distance = MARKER_DRAW_RANGE, shop = shop })

    function point:nearby()
        if Clothing.inSession() then return end
        local near = self.currentDistance <= Clothing.CIRCLE_RADIUS
        -- No circle while she won't serve (being robbed, frightened off, a gun out in her shop...).
        local open = serving(self.shop)
        if open and circles() then drawCircle(self.shop, near) end
        if near and open and not IsPedInAnyVehicle(cache.ped, false) then
            showPrompt(self.shop)
            -- INPUT_CONTEXT, the prompt's key (was 38, INPUT_PICKUP: LB on a pad)
            if IsControlJustReleased(0, 51) then Clothing.enter(self.shop) end
        end
    end
end
