-- Client: teleports to each point of POINTS ({ {ids=..., x=, y=, z=}, ... }), waits for its interior, and lists the
-- telescopes (Rockstar's three ob_telescope models) within 30 m. Runs in a thread; read with
-- return json.encode(TELE_SCAN), TELE_SCAN_DONE. Puts the player back where they started at the end.
local points = POINTS
POINTS = nil
TELE_SCAN, TELE_SCAN_DONE = {}, false
local models = { prop_t_telescope_01b = GetHashKey('prop_t_telescope_01b'), prop_telescope_01 = GetHashKey('prop_telescope_01'),
                 prop_telescope = GetHashKey('prop_telescope') }
CreateThread(function()
    local ped = PlayerPedId()
    local home, homeH = GetEntityCoords(ped), GetEntityHeading(ped)
    FreezeEntityPosition(ped, true)
    for _, pt in ipairs(points) do
        SetEntityCoords(ped, pt.x + 0.0, pt.y + 0.0, pt.z + 0.0, false, false, false, false)
        local t = GetGameTimer() + 5000
        local int = 0
        while GetGameTimer() < t do
            RequestCollisionAtCoord(pt.x + 0.0, pt.y + 0.0, pt.z + 0.0)
            int = GetInteriorAtCoords(pt.x + 0.0, pt.y + 0.0, pt.z + 0.0)
            if int ~= 0 and IsInteriorReady(int) then break end
            Wait(100)
        end
        Wait(1500)
        local found = {}
        for _, o in ipairs(GetGamePool('CObject')) do
            local m = GetEntityModel(o)
            for name, h in pairs(models) do
                if m == h then
                    local p = GetEntityCoords(o)
                    if #(p - vector3(pt.x + 0.0, pt.y + 0.0, pt.z + 0.0)) < 30.0 then
                        found[#found + 1] = ('%s %.3f,%.3f,%.3f h=%.2f int=%d'):format(name, p.x, p.y, p.z, GetEntityHeading(o),
                            GetInteriorFromEntity(o))
                    end
                end
            end
        end
        TELE_SCAN[#TELE_SCAN + 1] = { ids = pt.ids, int = int, found = found }
    end
    SetEntityCoords(ped, home.x, home.y, home.z - 1.0, false, false, false, false)
    SetEntityHeading(ped, homeH)
    FreezeEntityPosition(ped, false)
    TELE_SCAN_DONE = true
end)
return #points
