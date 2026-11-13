-- Blips, the floor circle at each till, and the "press E" prompt.

local MARKER_DRAW_RANGE = 15.0

CreateThread(function()
    for _, shop in ipairs(Clothing.shops) do
        local blip = AddBlipForCoord(shop.circle.x, shop.circle.y, shop.circle.z)
        SetBlipSprite(blip, 73)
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

local function showPrompt()
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName('Press ~INPUT_CONTEXT~ to browse clothes.')
    EndTextCommandDisplayHelp(0, false, true, -1)
end

for _, shop in ipairs(Clothing.shops) do
    local point = lib.points.new({ coords = shop.circle, distance = MARKER_DRAW_RANGE, shop = shop })

    function point:nearby()
        if Clothing.inSession() then return end
        local near = self.currentDistance <= Clothing.CIRCLE_RADIUS
        drawCircle(self.shop, near)
        if near and not IsPedInAnyVehicle(cache.ped, false) then
            showPrompt()
            if IsControlJustReleased(0, 38) then Clothing.enter(self.shop) end
        end
    end
end
