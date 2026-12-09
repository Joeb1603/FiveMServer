-- The GPS app (ours; Joe, 2026-11-28: "add a gps app. minimap only shows up on foot if that app is currently
-- open"; 2026-12-09: story mode's Trackify icon (42), named GPS, a destination list). GTA has no such app: it is
-- drawn as the Settings app's sub-lists are (view 22, their tick on the chosen row, the others with an empty icon), so it
-- looks like the iFruit's own. The rows:
--   * None: no route (removes the waypoint);
--   * each property you own (pd_property's ownedPlaces: an apartment's front door, a garage's garage door);
--   * your personal vehicle and the police station;
--   * the nearest shop of each kind on the map (their blips: Ammu-Nation, clothes, masks, barber, tattoo, LSC,
--     Benny's, store).
-- Enter sets the route (the waypoint, which the game draws as the GPS line on the minimap) and moves the tick;
-- the route stays when the app closes. pd_core's minimap rule reads `gpsOpen()`: on foot the minimap shows only
-- while this app is open.

local P = Phone

AddTextEntry('PD_GPS', 'GPS')

local VIEW = 22                    -- their settings sub-list
local ICON_ROW, ICON_TICK = 1, 48   -- an empty icon frame (theirs use 23, a pencil, on settings rows) and their tick
local WAYPOINT_SPRITE = 8          -- RADAR_TRACE_WAYPOINT
local PV_SPRITE = 225              -- RADAR_TRACE_GANG_VEHICLE: pd_property's personal vehicle blip
local POLICE = vector3(441.79, -982.07, 30.69)   -- Mission Row, where everyone spawns (pd_core's config)

-- Shop kinds: the blip sprites our shops use (each resource's client/shops.lua or blips.lua) and the game's name.
local KINDS = {
    { sprites = { 110, 313 }, label = 'BLIP_110' },   -- Ammu-Nation (313: the two with a range)
    { sprites = { 73 }, label = 'BLIP_73' },          -- Clothes Store
    { sprites = { 362 }, label = 'BLIP_362' },        -- Masks Store
    { sprites = { 71 }, label = 'BLIP_71' },          -- Barber
    { sprites = { 75 }, label = 'BLIP_75' },          -- Tattoo Parlor
    { sprites = { 72 }, label = 'BLIP_72' },          -- Los Santos Customs
    { sprites = { 446 }, label = 'BLIP_446' },        -- Benny's
    { sprites = { 52 }, label = 'HUP_BLIP0' },        -- Store (pd_robbery's hold-up shops)
}

local function nearestBlip(sprites, from)
    local best, bestD
    for _, sprite in ipairs(sprites) do
        local b = GetFirstBlipInfoId(sprite)
        while DoesBlipExist(b) do
            local c = GetBlipInfoIdCoord(b)
            local d = #(vector3(c.x, c.y, c.z) - from)
            if not bestD or d < bestD then best, bestD = vector3(c.x, c.y, c.z), d end
            b = GetNextBlipInfoId(sprite)
        end
    end
    return best
end

--- The rows, built as the app opens: { text, at = vector3 or nil }.
local function buildRows()
    local rows = { { text = 'None' } }
    if GetResourceState('pd_property') == 'started' then
        local ok, places = pcall(function() return exports.pd_property:ownedPlaces() end)
        for _, pl in ipairs(ok and places or {}) do
            rows[#rows + 1] = { text = pl.name, at = vector3(pl.x, pl.y, pl.z) }
        end
    end
    local from = GetEntityCoords(PlayerPedId())
    local pv = nearestBlip({ PV_SPRITE }, from)
    if pv then rows[#rows + 1] = { text = GetLabelText('PVEHICLE'), at = pv } end
    rows[#rows + 1] = { text = GetLabelText('BLIP_60'), at = POLICE }
    for _, kind in ipairs(KINDS) do
        local at = nearestBlip(kind.sprites, from)
        if at then rows[#rows + 1] = { text = GetLabelText(kind.label), at = at } end
    end
    return rows
end

--- Which row is the route now: the one whose place is under the waypoint, else None (no waypoint) or nothing.
local function routeRow(rows)
    if not IsWaypointActive() then return 1 end
    local c = GetBlipInfoIdCoord(GetFirstBlipInfoId(WAYPOINT_SPRITE))
    for i = 2, #rows do
        local at = rows[i].at
        if at and #(vector2(at.x, at.y) - vector2(c.x, c.y)) < 2.0 then return i end
    end
    return nil
end

local function show(app, s, highlight)
    local ticked = routeRow(app.rows)
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', VIEW)
    for i, row in ipairs(app.rows) do
        local label = ('PD_GPS_R%d'):format(i)
        AddTextEntry(label, row.text)
        P.call(s.movie, 'SET_DATA_SLOT', VIEW, i - 1, i == ticked and ICON_TICK or ICON_ROW, label)
    end
    P.call(s.movie, 'DISPLAY_VIEW', VIEW, highlight or ((ticked or 1) - 1))
    P.call(s.movie, 'SET_HEADER', 'PD_GPS')
    P.softKeys(true, 2, true, 4, false, 1)
end

P.apps.gps = {
    open = function(app, s)
        app.rows = buildRows()
        show(app, s)
    end,
    frame = function(app, s)
        P.listNav(app)
        if P.pressed(P.C.SELECT) then
            local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
            local row = app.rows[(slot or 0) + 1]
            if not row then return end
            P.sound('Menu_Accept')
            if row.at then
                SetNewWaypoint(row.at.x + 0.0, row.at.y + 0.0)
            elseif IsWaypointActive() then
                SetWaypointOff()
            end
            show(app, s, slot)
        elseif P.pressed(P.C.CANCEL) and P.appBackAllowed() then
            P.backToHome()
        end
    end,
}

--- Is the GPS app open (the phone up on it)? Read by pd_core's minimap rule.
exports('gpsOpen', function()
    local state, s = P.session()
    return state == 'up' and s ~= nil and s.app ~= nil and s.app.key == 'gps'
end)
