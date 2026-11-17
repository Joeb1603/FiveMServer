-- The 14 clothing shops and the mask shop. Each brand uses one of three interior layouts (the mask shop,
-- an open-air stall, has its own); positions inside a layout are
-- stored once in the layout's own frame (measured in-game, see CLAUDE.md > pd_clothing) and turned into
-- world coordinates here, so the server can distance-check with the same numbers as the client.

Clothing = Clothing or {}

-- Local frame of a layout: x/y rotated by the interior's yaw, z above the interior origin.
-- `circle` = where the customer stands at the till (ped position), `spots` = changing positions (x, y, z,
-- heading in the layout frame; the camera sits in front of the ped, so it needs ~3 m clear that way).
Clothing.layouts = {
    low = { -- Discount Store and Binco
        circle = vec3(1.73, 0.06, 1.18),
        spots = { vec4(-4.83, 4.76, 1.18, 180.0) },
    },
    mid = { -- Suburban
        circle = vec3(-2.31, 3.80, 0.82),
        spots = { vec4(-1.15, 5.88, 0.82, 233.4) },
    },
    high = { -- Ponsonbys
        circle = vec3(0.87, -1.45, 1.67),
        spots = { vec4(5.18, 3.03, 1.67, 352.5) }, -- the fitting-room corridor behind the counter
    },
    -- Vespucci Movie Masks, in world coordinates (the shop's origin is 0,0,0): Rockstar's mask stand
    -- (their GET_CLOTHES_SHOP_LOCATE_DATA, tools/clothing/maskshop.json), the customer facing out of the
    -- stall the way their assistant faces, so the camera has the open side. Their browse spot (-1335.80,
    -- -1278.68) is under the mask rack, so the circle stands 1.4 m out in front of it (checked in game).
    mask = {
        circle = vec3(-1336.88, -1279.57, 4.85),
        spots = { vec4(-1337.04, -1279.69, 4.85, 129.3) }, -- in front of the mask table
    },
}

Clothing.brands = {
    discount = { label = 'Discount Store', tier = 0, layout = 'low', banner = 'shopui_title_lowendfashion' },
    binco = { label = 'Binco', tier = 0, layout = 'low', banner = 'shopui_title_lowendfashion2' },
    suburban = { label = 'Suburban', tier = 1, layout = 'mid', banner = 'shopui_title_midfashion' },
    ponsonbys = { label = 'Ponsonbys', tier = 2, layout = 'high', banner = 'shopui_title_highendfashion' },
    -- Rockstar's mask shop sells masks and nothing else (tier 3 in the catalogue: masks only).
    masks = { label = 'Vespucci Movie Masks', tier = 3, layout = 'mask', banner = 'shopui_title_movie_masks', masks = true },
}

-- brand, interior origin, interior yaw (degrees), area
local SHOPS = {
    { 'discount', vec3(1693.4592, 4823.6738, 40.8837), -82.5, 'Grapeseed' },
    { 'ponsonbys', vec3(-709.8120, -150.6267, 35.7531), -60.0, 'Rockford Hills' },
    { 'suburban', vec3(-1194.5385, -772.4311, 16.5021), -53.4, 'Del Perro' },
    { 'binco', vec3(425.2449, -805.3314, 28.3117), -90.0, 'Textile City' },
    { 'ponsonbys', vec3(-165.2497, -304.3988, 38.0713), 71.0, 'Burton' },
    { 'discount', vec3(75.7079, -1393.8185, 28.1968), 90.0, 'Strawberry' },
    { 'binco', vec3(-823.0248, -1074.2983, 10.1487), 30.0, 'Vespucci Canals' },
    { 'ponsonbys', vec3(-1448.0999, -236.8420, 48.1510), -132.0, 'Morningwood' },
    { 'discount', vec3(5.2635, 6513.2930, 30.6985), -137.2, 'Paleto Bay' },
    { 'suburban', vec3(617.2260, 2759.2163, 41.2667), 4.1, 'Harmony' },
    { 'discount', vec3(1195.7584, 2709.8948, 37.0432), 0.0, 'Grand Senora' },
    { 'suburban', vec3(-3171.5544, 1048.2784, 20.0418), 156.3, 'Chumash' },
    { 'discount', vec3(-1101.9066, 2709.7075, 17.9285), 41.8, 'Lago Zancudo' },
    { 'suburban', vec3(124.4974, -219.3176, 53.7365), 160.0, 'Hawick' },
    { 'masks', vec3(0.0, 0.0, 0.0), 0.0, 'Vespucci Beach' },
}

local function toWorld(origin, yaw, offset)
    local r = math.rad(yaw)
    local c, s = math.cos(r), math.sin(r)
    return vec3(origin.x + offset.x * c - offset.y * s, origin.y + offset.x * s + offset.y * c, origin.z + offset.z)
end

Clothing.shops = {}
for id, def in ipairs(SHOPS) do
    local brand = Clothing.brands[def[1]]
    local layout = Clothing.layouts[brand.layout]
    local spots = {}
    for i, spot in ipairs(layout.spots) do
        local pos = toWorld(def[2], def[3], spot.xyz)
        spots[i] = vec4(pos.x, pos.y, pos.z, (spot.w + def[3]) % 360.0)
    end
    Clothing.shops[id] = {
        id = id, brandId = def[1], brand = brand.label, tier = brand.tier, banner = brand.banner, area = def[4],
        masks = brand.masks or false,
        circle = toWorld(def[2], def[3], layout.circle), spots = spots,
    }
end

Clothing.CIRCLE_RADIUS = 1.0      -- how close to the circle's centre the E prompt shows
Clothing.SERVER_ENTER_RANGE = 4.0 -- the server's distance check on entering (allows for lag)
