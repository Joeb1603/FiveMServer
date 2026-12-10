-- Which population schedule the game uses at some points (story mode's or Online's: popcycle.dat lists
-- both, zonebind.ymt gives each zone one of each), and the peds around the player by model.
-- Prefix POINTS = { {x, y, z}, ... } to probe other places; PEDS=true lists the peds within 80 m.
local pts = POINTS or {
    { 150.0, -1520.0, 29.0 },   -- Davis (SCBALL1: story DAVIS = 11, Online NET_DOWN_TOWN = 77)
    { 420.0, -1900.0, 25.0 },   -- Rancho (story RANCHO = 49, Online NET_DOWN_TOWN = 77)
    { 1500.0, 3700.0, 34.0 },   -- Sandy Shores
}
local out = { networkGame = NetworkIsGameInProgress(), session = NetworkIsSessionActive() }
for i, p in ipairs(pts) do
    local zone = GetZoneAtCoords(p[1], p[2], p[3])
    out['p' .. i] = { zone = zone, name = GetNameOfZone(p[1], p[2], p[3]),
                      sched = GetZonePopschedule(zone), scum = GetZoneScumminess(zone) }
end
if PEDS then
    local me = GetEntityCoords(PlayerPedId())
    local models = {}
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= PlayerPedId() and #(GetEntityCoords(ped) - me) < 80.0 then
            local m = GetEntityModel(ped)
            models[m] = (models[m] or 0) + 1
        end
    end
    out.peds = models
end
return out
