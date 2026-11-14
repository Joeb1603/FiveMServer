-- Blips, and the two browse spots of each shop (the gun wall and the armour rack) with their
-- "press E" prompts. The spots are Rockstar's own: boxes in front of the wall, not circles.

local NEAR_RANGE = 22.0 -- inside this the shop's text is loaded and the spots are checked every frame
local Z_SLACK = 0.3

CreateThread(function()
    for _, shop in ipairs(Guns.shops) do
        local blip = AddBlipForCoord(shop.coords.x, shop.coords.y, shop.coords.z)
        SetBlipSprite(blip, shop.interior == 'v_gun' and 313 or 110) -- 313: the two shops with a shooting range
        SetBlipScale(blip, 0.8)
        SetBlipAsShortRange(blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName('Ammu-Nation')
        EndTextCommandSetBlipName(blip)
    end
end)

--- Is a point inside the box that runs from area.a to area.b, area.width wide, between their heights?
local function inArea(p, area)
    local a, b = area.a, area.b
    local dx, dy = b.x - a.x, b.y - a.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then return false end
    local ux, uy = dx / length, dy / length
    local px, py = p.x - a.x, p.y - a.y
    local along = px * ux + py * uy
    if along < 0.0 or along > length then return false end
    if math.abs(px * uy - py * ux) > area.width / 2 then return false end
    return p.z >= math.min(a.z, b.z) - Z_SLACK and p.z <= math.max(a.z, b.z) + Z_SLACK
end

local function locateAt(shop, p)
    for index = 0, #shop.locates do
        local locate = shop.locates[index]
        if locate then
            for _, area in ipairs(locate.areas) do
                if inArea(p, area) then return locate end
            end
        end
    end
    return nil
end

local function showPrompt(locate)
    if locate.label and DoesTextLabelExist(locate.label) then
        BeginTextCommandDisplayHelp(locate.label) -- "Press ~a~ to browse weapons."
        AddTextComponentSubstringPlayerName('~INPUT_CONTEXT~')
    else
        local words = locate.kind == 'armour' and 'armor' or 'weapons'
        BeginTextCommandDisplayHelp('STRING')
        AddTextComponentSubstringPlayerName(('Press ~INPUT_CONTEXT~ to browse %s.'):format(words))
    end
    EndTextCommandDisplayHelp(0, false, true, -1)
end

--- Is the shop's clerk serving? He is pd_robbery's while that resource runs, and doesn't while he is being
--- robbed, is fighting, has run off or is dead (the server refuses the same). Asked a few times a second.
local servingShop, servingValue, servingAt = nil, true, 0
local function serving(shop)
    local now = GetGameTimer()
    if servingShop ~= shop or now - servingAt >= 400 then
        servingShop, servingAt, servingValue = shop, now, true
        if GetResourceState('pd_robbery') == 'started' then
            local at = shop.clerk.pos
            servingValue = exports.pd_robbery:servingAt(vec3(at.x, at.y, at.z + 1.0), 4.0) and true or false
        end
    end
    return servingValue
end

for _, shop in ipairs(Guns.shops) do
    local point = lib.points.new({ coords = shop.locates[0].pos, distance = NEAR_RANGE, shop = shop })

    function point:onEnter()
        CreateThread(Guns.wantText)
    end

    function point:onExit()
        Guns.doneWithText()
    end

    function point:nearby()
        if Guns.inSession() then return end
        local ped = cache.ped
        if IsPedInAnyVehicle(ped, false) then return end
        if not serving(self.shop) then return end      -- no prompt for a shop that can't be used right now
        local locate = locateAt(self.shop, GetEntityCoords(ped))
        if not locate then return end
        showPrompt(locate)
        if IsControlJustReleased(0, 38) then
            local s = self.shop
            CreateThread(function() Guns.enter(s, locate) end)
        end
    end
end

exports('devLocate', function()
    local p = GetEntityCoords(cache.ped)
    for _, shop in ipairs(Guns.shops) do
        local locate = locateAt(shop, p)
        if locate then return { shop = shop.id, locate = locate.index, kind = locate.kind } end
    end
    return false
end)
