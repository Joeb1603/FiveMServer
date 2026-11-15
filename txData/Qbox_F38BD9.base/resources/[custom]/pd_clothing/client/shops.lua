-- Blips, the floor circle at each till, and the "press E" prompt (the mask shop's: Rockstar's blip and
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

for _, shop in ipairs(Clothing.shops) do
    local point = lib.points.new({ coords = shop.circle, distance = MARKER_DRAW_RANGE, shop = shop })

    function point:nearby()
        if Clothing.inSession() then return end
        local near = self.currentDistance <= Clothing.CIRCLE_RADIUS
        drawCircle(self.shop, near)
        if near and not IsPedInAnyVehicle(cache.ped, false) and serving(self.shop) then
            showPrompt(self.shop)
            if IsControlJustReleased(0, 38) then Clothing.enter(self.shop) end
        end
    end
end
