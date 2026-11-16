-- The police impound's areas (net_ambience_common.sch IS_ENTITY_IN_IMPOUND_YARD, net_impound.sch
-- IS_PLAYER_IN_IMPOUND_FINE_AREA), for server/impound.lua and client/impound.lua.

Impound = {}

Impound.YARD = {
    { vector3(358.970734, -1597.851685, 20.000153), vector3(412.824738, -1640.906860, 40.542091), 33.25 },
    { vector3(406.625153, -1644.242188, 20.042194), vector3(417.126831, -1652.936768, 41.951004), 20.25 },
    { vector3(414.675842, -1635.666260, 20.092776), vector3(423.541534, -1635.644531, 41.043156), 15.5 },
}
Impound.FINE = {
    { vector3(400.653, -1609.557, 26.941), vector3(405.428, -1604.057, 32.016), 8.825 },
    { vector3(415.385, -1621.827, 27.466), vector3(419.485, -1616.952, 31.216), 5.825 },
    { vector3(416.776, -1653.729, 27.598), vector3(420.526, -1656.829, 32.073), 5.825 },
}

local function inAreas(p, areas)
    for _, a in ipairs(areas) do
        if Prop.inAngledArea(p, a[1], a[2], a[3]) then return true end
    end
    return false
end
function Impound.inYard(p) return inAreas(p, Impound.YARD) end
function Impound.inFine(p) return inAreas(p, Impound.FINE) end

