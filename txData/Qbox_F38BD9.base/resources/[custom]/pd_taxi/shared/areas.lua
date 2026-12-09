-- pd_taxi: GTA Online's taxi area helpers, ported from Rockstar's script source.
--
-- Sources (dev_ng):
--   singleplayer/include/private/Ambient/taxi_functions.sch
--     IS_COORD_ON_SAME_LEVEL_AS_COORD (191-232), ARE_COORDS_IN_3D_AREA (234-244),
--     IS_POSITION_IN_TAXI_RESTRICTED_AREA (616-787),
--     ARE_COORDS_IN_SPECIAL_AREA_TITLE_UPDATE (1264-1302), ARE_COORDS_IN_SPECIAL_AREA (1304-2372),
--     IS_POSITION_IN_ZONE_SAFE_FOR_DEADEND_NODES (2381-2541),
--     TAXI_IS_COORD_IN_RANGE_OF_COORD (128-130), IS_COORD_IN_RANGE_OF_COORD_2D (140-143)
--   multiplayer/include/public/freemode/NET_TAXI.sch
--     ARE_COORDS_IN_SPECIAL_CREATION_AREA (60-83), GET_SCRIPTED_TAXI_CREATION_POINT (86-174)
--   multiplayer/scripts/modes/freemode/Ambient/AM_TAXI.sc
--     IS_PLAYER_IN_UNHAILABLE_AREA (3335-3347)
--   shared/include/public/area_checks.sch
--     GET_AREACHECK_CENTRE_POINT, GET_AREACHECK_RANGE, IS_AREACHECK_IN_ACTIVE_RANGE, IS_COORD_IN_SPECIFIED_AREA
--   core/common/script_maths.sch
--     WRAP (1057-1068)
--   singleplayer/include/globals/minigame_globals.sch
--     FLAT_VDIST2 (33-36)
--
-- Shared (client and server): no game natives are called here. What the source asks the game is
-- done in pure Lua (IS_POINT_IN_ANGLED_AREA, VDIST, VDIST2, IS_ENTITY_IN_AREA as a box test).
-- What only the game can answer is left to the caller:
--   * deadEndZone takes the zone name the caller got from GetNameOfZone (client).
--   * creationPoints returns the 5 fixed points in order; the caller takes the first that passes
--     IS_POINT_OK_FOR_NET_ENTITY_CREATION (client).
--   * unhailable is only the area test; the source also requires IS_NET_PLAYER_OK(PLAYER_ID()).
-- Multiplayer answers fixed here:
--   * NETWORK_IS_GAME_IN_PROGRESS() is TRUE (SP-only airport multistorey boxes skipped, MP blocks run).
--   * TAXI_IS_STUDIO_OPEN_FOR_CURRENT_PLAYER() is FALSE (no story character in MP).
--   * GET_RANDOM_INT_IN_RANGE(a, b) is math.random(a, b - 1) (their upper bound is exclusive).
-- Areas read with IS_COORD_IN_SPECIFIED_AREA use iUpperZ = 0 and bOverrideZForAll = FALSE, as every
-- taxi call does, so the source's "+ iUpperZ" terms are left out.

TaxiAreas = {}

---------------------------------------------------------------------------------------------------
-- Maths
---------------------------------------------------------------------------------------------------

-- VDIST2
local function dist2(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return dx * dx + dy * dy + dz * dz
end

-- VDIST
local function dist(a, b)
    return math.sqrt(dist2(a, b))
end

-- FLAT_VDIST2: VDIST2(<<A.x, A.y, 0>>, <<B.x, B.y, 0>>)
local function flatDist2(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return dx * dx + dy * dy
end

-- TAXI_IS_COORD_IN_RANGE_OF_COORD: VDIST2(v1, v2) <= (fRange*fRange)
local function inRange(v1, v2, fRange)
    return dist2(v1, v2) <= (fRange * fRange)
end

-- IS_COORD_IN_RANGE_OF_COORD_2D: ((vDiff.x * vDiff.x) + (vDiff.y * vDiff.y)) <= (fRange * fRange)
local function inRange2d(v1, v2, fRange)
    local dx, dy = v2.x - v1.x, v2.y - v1.y
    return ((dx * dx) + (dy * dy)) <= (fRange * fRange)
end

-- The source's "vTempInCoords.Z = n" on a copy of the vector.
local function withZ(v, z)
    return vector3(v.x, v.y, z)
end

-- GET_RANDOM_INT_IN_RANGE(a, b): b is exclusive.
local function randomInt(a, b)
    return math.random(a, b - 1)
end

-- The game's IS_POINT_IN_ANGLED_AREA: z between the two points' z, and in 2D within the strip
-- along a->b (projection on the segment) no further than width / 2 from that line.
function TaxiAreas.inAngled(p, a, b, width)
    local zMin, zMax = math.min(a.z, b.z), math.max(a.z, b.z)
    if p.z < zMin or p.z > zMax then
        return false
    end
    local dx, dy = b.x - a.x, b.y - a.y
    local px, py = p.x - a.x, p.y - a.y
    local half = width / 2
    local len2 = dx * dx + dy * dy
    if len2 == 0 then
        return px * px + py * py <= half * half
    end
    local t = (px * dx + py * dy) / len2
    if t < 0 or t > 1 then
        return false
    end
    local cross = px * dy - py * dx
    return cross * cross / len2 <= half * half
end

local inAngled = TaxiAreas.inAngled

-- ARE_COORDS_IN_3D_AREA: strict > min and < max on every axis, as the source writes it.
function TaxiAreas.in3d(p, min, max)
    return (p.x > min.x)
        and (p.x < max.x)
        and (p.y > min.y)
        and (p.y < max.y)
        and (p.z > min.z)
        and (p.z < max.z)
end

local in3d = TaxiAreas.in3d

-- script_maths ROUND: half away from zero.
local function round(x)
    if x >= 0 then
        return math.floor(x + 0.5)
    end
    return math.ceil(x - 0.5)
end

-- script_maths WRAP
function TaxiAreas.wrap(x, min, max)
    if min == max then
        return min
    end
    local fRange = max - min
    x = x - round((x - min) / fRange) * fRange
    if x < min then
        x = x + fRange
    end
    return x
end

---------------------------------------------------------------------------------------------------
-- area_checks.sch
---------------------------------------------------------------------------------------------------

-- GET_AREACHECK_CENTRE_POINT and GET_AREACHECK_RANGE (range is already squared).
local AC_CENTRE = {
    GOLF_COURSE = vector3(-1155.8766, 48.3426, 52.4985),
    AIRPORT_AIRSIDE = vector3(-1245.12, -2818.38, 12.94),
    MILITARY_BASE = vector3(-2176.19, 3092.07, 31.81),
    PRISON = vector3(1701.6664, 2586.2612, 51.4925),
    BIOTECH = vector3(3525.0576, 3711.3232, 35.6423),
    MILITARY_DOCKS = vector3(548.1421, -3157.9612, 5.0696),
    MOVIE_STUDIO = vector3(-1142.4111, -526.4487, 31.6878),
    DOWNTOWN_POLICE = vector3(456.8879, -985.2783, 35.6895),
}

local AC_RANGE = {
    GOLF_COURSE = 1000000.0,
    AIRPORT_AIRSIDE = 1000000.0,
    MILITARY_BASE = 1500000.0,
    PRISON = 500000.0,
    BIOTECH = 500000.0,
    MILITARY_DOCKS = 500000.0,
    MOVIE_STUDIO = 500000.0,
    DOWNTOWN_POLICE = 500000.0,
}

-- IS_COORD_IN_SPECIFIED_AREA's sub-areas: { vPos1, vPos2, fWidth }, with iUpperZ = 0.
local AC_AREAS = {
    GOLF_COURSE = {
        { vector3(-1332.211304, 100.460831, 40.384373), vector3(-1094.238159, 148.427444, 73.0), 171.250000 },
        { vector3(-999.734375, -110.223091, 25.257057), vector3(-1149.493774, 109.255829, 73.0), 132.000000 },
        { vector3(-1035.112915, -84.958855, 28.274601), vector3(-1261.103149, 50.081482, 73.0), 132.000000 },
    },

    AIRPORT_AIRSIDE = {
        { vector3(-804.343872, -3346.500488, 10), vector3(-1816.953857, -2768.893311, 250), 247.000000 },
        { vector3(-1911.487915, -2934.197021, 10), vector3(-968.623596, -3477.747559, 250), 149.000000 },
        { vector3(-844.943298, -2802.785156, 10), vector3(-1011.081055, -3086.903809, 250), 185.500000 },
        { vector3(-1021.086121, -2952.277100, 10), vector3(-1599.008179, -2616.270508, 250), 250.000000 },
        { vector3(-1027.136353, -2436.457031, 10), vector3(-1392.610474, -2226.763428, 250), 193.500000 },
        { vector3(-1497.549316, -2408.712158, 10), vector3(-1136.917358, -2617.954590, 250), 234.500000 },
        { vector3(-982.792358, -2831.708740, 12.933130), vector3(-966.467651, -2803.458008, 16.683130), 16.000000 },

        { vector3(-1110.083130, -3496.805664, 12), vector3(-1955.298218, -3010.431396, 250), 80.00 },
        { vector3(-1886.899414, -3193.023682, 12), vector3(-1836.142944, -3105.268311, 250), 142.000 },
        { vector3(-1134.336670, -3535.648193, 12), vector3(-1259.648560, -3463.486328, 250), 30.750000 },

        { vector3(-969.127869, -3463.899414, 12), vector3(-896.373413, -3505.714844, 250), 150.000000 },

        { vector3(-1369.491333, -2173.578857, 10), vector3(-1685.625610, -2720.363525, 250), 29.25 },

        { vector3(-1010.925598, -3550.943359, 10), vector3(-1110.197754, -3493.617188, 250), 43.00 },
    },

    MILITARY_BASE = {
        { vector3(-1773.943970, 3287.334229, 30), vector3(-2029.776489, 2845.083252, 250), 255.000000 },
        { vector3(-2725.889404, 3291.098633, 30), vector3(-2009.181519, 2879.835205, 250), 180.000000 },
        { vector3(-2442.026123, 3326.698730, 30), vector3(-2033.927856, 3089.048828, 250), 205.000000 },
        { vector3(-1917.165405, 3374.208984, 30), vector3(-2016.790894, 3195.058105, 250), 86.250000 },
        { vector3(-2192.752930, 3373.277832, 30), vector3(-2191.544434, 3150.416504, 250), 150.500000 },
        { vector3(-2077.663330, 3344.514160, 30), vector3(-2191.544434, 3150.416504, 250), 140.500000 },
        { vector3(-2861.755371, 3352.660645, 30), vector3(-2715.870850, 3269.915527, 250), 90.000000 },
        { vector3(-2005.574463, 3364.532715, 30), vector3(-1977.568848, 3330.888184, 250), 100.000000 },
        { vector3(-1682.234985, 3004.285156, 30), vector3(-1942.746948, 2947.441162, 250), 248.750000 },

        -- No upper z on the fringe areas (theirs, deliberately lenient)
        -- (the USE_TU_CHANGES "+= iFringeUpperZ" adds 0: bOverrideZForAll is FALSE for the taxi)
        { vector3(-2393.295410, 2936.406006, 31.680103), vector3(-2453.036621, 3006.863037, 52.310028), 128.00 },
        { vector3(-2347.184814, 3023.829834, 31.565729), vector3(-2517.329834, 2989.063477, 49.956444), 140.00 },
        { vector3(-2259.921875, 3358.039795, 29.999718), vector3(-2299.771973, 3385.790039, 38.060143), 16.00 },
        { vector3(-2476.309326, 3363.914063, 31.679329), vector3(-2431.980713, 3287.669434, 39.978264), 214.25 },
        { vector3(-2103.081299, 2797.783447, 29.378639), vector3(-2096.821289, 2874.423340, 57.809891), 65.75 },
    },

    PRISON = {
        { vector3(1541.607178, 2527.554932, 40), vector3(1815.575317, 2535.059570, 150), 114.000000 },
        { vector3(1788.878662, 2445.727295, 40), vector3(1716.960327, 2502.957031, 150), 88.500000 },
        { vector3(1601.157471, 2436.244141, 40), vector3(1650.077637, 2515.922607, 150), 133.250000 },
        { vector3(1706.330688, 2407.597168, 40), vector3(1698.554565, 2460.207764, 150), 104.500000 },
        { vector3(1712.451660, 2756.217529, 40), vector3(1718.847656, 2589.161621, 150), 121.750000 },
        { vector3(1830.227783, 2661.240234, 40), vector3(1774.812378, 2679.418701, 150), 84.500000 },
        { vector3(1559.050293, 2632.220459, 40), vector3(1657.208252, 2595.484375, 150), 103.750000 },
        { vector3(1612.020874, 2716.868896, 40), vector3(1657.164673, 2669.720947, 150), 104.250000 },
        { vector3(1809.872070, 2729.826904, 40), vector3(1789.855103, 2705.036865, 150), 91.000000 },
        { vector3(1818.788818, 2605.947754, 40), vector3(1783.114258, 2606.783203, 150), 51.250000 },
    },

    BIOTECH = {
        { vector3(3411.001953, 3663.184570, 20), vector3(3615.583008, 3626.193604, 40), 45.750000 },
        { vector3(3426.659912, 3733.077881, 20), vector3(3643.800781, 3694.361816, 40), 99.000000 },
        { vector3(3446.036377, 3795.688232, 20), vector3(3650.914307, 3766.151611, 40), 81.500000 },
    },

    MILITARY_DOCKS = {
        { vector3(526.053040, -3391.496826, -10), vector3(523.228943, -3118.677979, 10), 120.0 },
        { vector3(459.439697, -3199.989502, 4.819676), vector3(593.892761, -3199.998047, 30.069256), 170.00 },
        { vector3(552.846680, -3111.053711, 4.819394), vector3(585.313721, -3111.844238, 17.569231), 12.50 },
        { vector3(598.466553, -3140.147461, 4.819257), vector3(597.497314, -3117.062744, 17.319258), 9.75 },
    },

    MOVIE_STUDIO = {
        { vector3(-1108.549683, -570.879761, 20), vector3(-1187.810791, -477.503662, 50), 162.000000 },
        { vector3(-1201.377563, -485.967316, 20), vector3(-1215.795898, -464.828064, 50), 124.000000 },
        { vector3(-985.631104, -525.423340, 20), vector3(-1013.393188, -475.205750, 50), 55.000000 },
        { vector3(-1055.849243, -477.822601, 20), vector3(-1073.332520, -498.717010, 50), 142.000000 },
    },

    DOWNTOWN_POLICE = {
        -- Stairwell to roof
        { vector3(461.568390, -984.571960, 29.439508), vector3(471.170044, -984.429199, 40.142120), 7.750000 },
        -- Locker room corridor
        { vector3(457.340393, -984.756042, 34.439507), vector3(457.208374, -993.718933, 29.389584), 14.750000 },
        -- Roof
        { vector3(477.622681, -986.600037, 40.008190), vector3(424.868713, -986.327881, 48.712406), 31.500000 },
        { vector3(474.388947, -974.461304, 39.557606), vector3(474.035797, -1021.972107, 49.100330), 30.500000 },
        -- Behind front desk
        { vector3(442.176849, -974.188782, 29.689508), vector3(442.185516, -979.863525, 33.439507), 6.750000 },
    },
}

-- IS_AREACHECK_IN_ACTIVE_RANGE: VDIST2(vPlayerCoords, centre) < range
function TaxiAreas.inActiveRange(p, ac)
    return dist2(p, AC_CENTRE[ac]) < AC_RANGE[ac]
end

-- IS_COORD_IN_SPECIFIED_AREA(vInput, acArea) with iUpperZ = 0
function TaxiAreas.inSpecifiedArea(p, ac)
    local areas = AC_AREAS[ac]
    for i = 1, #areas do
        local area = areas[i]
        if inAngled(p, area[1], area[2], area[3]) then
            return true
        end
    end
    return false
end

local inActiveRange = TaxiAreas.inActiveRange
local inSpecifiedArea = TaxiAreas.inSpecifiedArea

---------------------------------------------------------------------------------------------------
-- IS_POSITION_IN_TAXI_RESTRICTED_AREA
---------------------------------------------------------------------------------------------------

function TaxiAreas.restricted(p, allowCallExceptions)
    -- the golf course: the green only, the car park stays allowed
    -- tested only near the course
    if inRange(p, vector3(-1144.49731, 43.01712, 51.94447), 325.0) then
        if inSpecifiedArea(p, 'GOLF_COURSE') then
            return true
        end
        -- their tighter boxes over the course's own area check
        -- clockwise from the clubhouse
        if inAngled(p, vector3(-1319.768555, 29.526155, 49.566158), vector3(-1336.526611, 121.035141, 75.618881), 18.000000) then
            return true
        end
        -- Caddy carpark - leading to main carpark
        if inAngled(p, vector3(-1360.019653, 110.130661, 52.634132), vector3(-1365.276001, 172.062439, 72.013123), 52.000000) then
            return true
        end
        -- North East corner
        if inAngled(p, vector3(-1363.006592, 170.533035, 50.008129), vector3(-1296.903320, 178.813324, 73.371040), 35.000000) then
            return true
        end
        -- Along North wall
        if inAngled(p, vector3(-1197.521240, 199.864288, 57.044708), vector3(-1298.039551, 176.138412, 73.332520), 34.000000) then
            return true
        end
        -- Along North East corner
        if inAngled(p, vector3(-1103.744873, 221.136673, 55.348141), vector3(-1208.393799, 191.090927, 79.137085), 45.000000) then
            return true
        end
        -- East border
        if inAngled(p, vector3(-989.032837, -89.393761, 32.488010), vector3(-1086.210938, -115.707649, 50.650505), 70.000000) then
            return true
        end
        -- South border
        if inAngled(p, vector3(-958.548096, -111.545547, 30.764324), vector3(-1132.685303, 190.784119, 73.903656), 70.000000) then
            return true
        end
        -- south edge, southern tip up to the clubhouse
        if inAngled(p, vector3(-1077.028198, -139.733704, 38.733883), vector3(-1299.555908, -15.168939, 63.437103), 20.000000) then
            return true
        end
        -- south edge, west corner (the walk-in to the green)
        if inAngled(p, vector3(-1319.768555, 29.526155, 47.566158), vector3(-1287.619263, -24.888639, 67.527298), 20.000000) then
            return true
        end
    end

    -- AC_AIRPORT_AIRSIDE
    if inActiveRange(p, 'AIRPORT_AIRSIDE') then
        if inSpecifiedArea(p, 'AIRPORT_AIRSIDE') then
            return true
        end
    end

    -- AC_MILITARY_BASE
    if inActiveRange(p, 'MILITARY_BASE') then
        if inSpecifiedArea(p, 'MILITARY_BASE') then
            return true
        end
    end

    -- AC_PRISON
    if inActiveRange(p, 'PRISON') then
        if inSpecifiedArea(p, 'PRISON') then
            return true
        end
    end

    -- AC_BIOTECH
    if inActiveRange(p, 'BIOTECH') then
        if inSpecifiedArea(p, 'BIOTECH') then
            return true
        end
    end

    -- AC_MILITARY_DOCKS
    if inActiveRange(p, 'MILITARY_DOCKS') then
        if inSpecifiedArea(p, 'MILITARY_DOCKS') then
            return true
        end
    end

    -- AC_MOVIE_STUDIO, only if NOT TAXI_IS_STUDIO_OPEN_FOR_CURRENT_PLAYER() (always FALSE in MP)
    if inActiveRange(p, 'MOVIE_STUDIO') then
        if inSpecifiedArea(p, 'MOVIE_STUDIO') then
            return true
        end
    end

    -- AC_DOWNTOWN_POLICE
    if inActiveRange(p, 'DOWNTOWN_POLICE') then
        if inSpecifiedArea(p, 'DOWNTOWN_POLICE') then
            return true
        end
    end

    -- road leading up to gov facility
    if inAngled(p, vector3(2591.626465, -268.893951, 111.885857), vector3(2591.331055, -614.435547, 55.369205), 70.000000) then
        return true
    end

    -- Pilot School Area
    if inAngled(p, vector3(-1112.586182, -2674.766846, 12.568037), vector3(-1215.468140, -2854.588623, 19.445877), 41.2500) then
        return true
    end

    -- mountainous area leading to base jump in Raton Canyon
    if inAngled(p, vector3(-804.050049, 4216.411621, 204.487198), vector3(-509.067871, 4135.190430, 123.250168), 250.000000) then
        return true
    end

    -- West side Mount Chiliad
    if inAngled(p, vector3(-148.877655, 4862.203613, 305.644196), vector3(454.627441, 5573.104004, 804.096985), 250.000000) -- majority West from top of cable cart building down
        or inAngled(p, vector3(-482.893066, 4990.255371, 155.160110), vector3(7.830751, 5009.370605, 430.760376), 250.000000) -- minor West following down from previous check to lower ground
    then
        return true
    end

    -- East side Mount Chiliad
    if inAngled(p, vector3(441.399902, 5579.990234, 802.513794), vector3(965.777588, 5675.920898, 601.264648), 250.000000) -- East from top of cable cart building down
        or inAngled(p, vector3(954.113892, 5641.050781, 646.505432), vector3(2140.375000, 5377.753418, 149.122086), 250.000000) -- majority East following down from previous check to lower ground
        or inAngled(p, vector3(2117.347656, 5377.259277, 173.329727), vector3(2439.933838, 5297.444824, 62.686623), 100.000000) -- minor East following down from previous check to lower ground
        or inAngled(p, vector3(2393.347412, 5321.579590, 107.062424), vector3(2523.945557, 5124.745605, 41.683842), 70.000000) -- minor East following down from previous check to base
    then
        return true
    end

    -- Port of LS heist Setup area - restricted by gates
    -- tested only near the area
    if inRange(p, vector3(-99.68751, -2448.89111, 5.01731), 230.0) then
        if inAngled(p, vector3(85.054482, -2511.883789, -2.996267), vector3(-57.599766, -2412.716309, 15.000947), 75.000000) -- East section heading down the side of the gates
            or inAngled(p, vector3(7.516524, -2546.740967, 1.331557), vector3(-177.326843, -2417.046631, 19.160444), 80.000000) -- Central area heading from South East gates into area
            or inAngled(p, vector3(-260.035370, -2419.978271, 1.399635), vector3(-27.263750, -2423.848389, 25.000641), 80.000000) -- Waters edge
            or inAngled(p, vector3(-187.425598, -2516.085693, -6.849975), vector3(-186.751801, -2438.148682, 25.001602), 40.00000) -- South gates
            or inAngled(p, vector3(-73.608131, -2538.563721, -6.989857), vector3(-183.255585, -2465.145020, 25.020298), 70.000000) -- South area
        then
            return true
        end
    end

    if not allowCallExceptions then
        -- Floyd's apartment (prevent taxi spawning in the alleyway)
        if inAngled(p, vector3(-1171.708618, -1524.659790, 23.379686), vector3(-1139.721436, -1573.588989, -1.585432), 55.000000) then
            return true
        end

        -- Hayes Autos (both entrances gated)
        if inAngled(p, vector3(476.539398, -1301.547974, 44.824577), vector3(499.582245, -1339.024536, 26.317030), 35.000000) -- covering front (North) entrance
            or inAngled(p, vector3(496.981628, -1412.255127, 43.293907), vector3(497.269012, -1339.363892, 26.316479), 40.000000) -- covering back (South) entrance
        then
            return true
        end
    end

    return false
end

---------------------------------------------------------------------------------------------------
-- IS_POSITION_IN_ZONE_SAFE_FOR_DEADEND_NODES
---------------------------------------------------------------------------------------------------

-- The zones the source lists (the ones it comments out are left out, as there).
local DEADEND_ZONES = {
    'SanAnd', -- San Andreas
    'Alamo', -- Alamo Sea
    'ArmyB', -- Fort Zancudo
    'BhamCa', -- Banham Canyon
    'Baytre', -- Baytree Canyon
    'BradT', -- Braddock Tunnel
    'BradP', -- Braddock Pass
    'CANNY', -- Raton Canyon
    'CCreak', -- Cassidy Creek
    'ChamH', -- Chamberlain Hills
    'CHU', -- Chumash
    'COSI', -- Countryside
    'CMSW', -- Chiliad Mountain State Wilderness
    'Cypre', -- Cypress Flats
    'Desrt', -- Grand Senora Desert
    'ELGorl', -- El Gordo Lighthouse
    'Galli', -- Galileo Park
    'Galfish', -- Galilee
    'Harmo', -- Harmony
    'HumLab', -- Humane Labs and Research
    'Jail', -- Bolingbroke Penitentiary
    'LAct', -- Land Act Reservoir
    'LDam', -- Land Act Dam
    'Lago', -- Lago Zancudo
    'MTChil', -- Mount Chiliad
    'MTJose', -- Mount Josiah
    'MTGordo', -- Mount Gordo
    'NCHU', -- North Chumash
    'Oceana', -- Pacific Ocean
    'Palmpow', -- Palmer-Taylor Power Station
    'PBluff', -- Pacific Bluffs
    'Paleto', -- Paleto Bay
    'PalCov', -- Paleto Cove
    'PalFor', -- Paleto Forest
    'PalHigh', -- Palomino Highlands
    'RTRAK', -- Redwood Lights Track
    'Rancho', -- Rancho
    'SANDY', -- Sandy Shores
    'TongvaH', -- Tongva Hills
    'TongvaV', -- Tongva Valley
    'Zenora', -- Senora Freeway
    'Slab', -- Stab City
    'WindF', -- Ron Alternates Wind Farm
    'Zancudo', -- Zancudo River
    'SanChia', -- San Chianski Mountain Range
    'zQ_UAR', -- Davis Quartz
}

local DEADEND_SET = {}
for _, zone in ipairs(DEADEND_ZONES) do
    DEADEND_SET[zone:lower()] = true
end

-- zoneName is GET_NAME_OF_ZONE(vPos) from the caller; ARE_STRINGS_EQUAL is case-insensitive.
function TaxiAreas.deadEndZone(zoneName)
    if type(zoneName) ~= 'string' then
        return false
    end
    return DEADEND_SET[zoneName:lower()] == true
end

---------------------------------------------------------------------------------------------------
-- ARE_COORDS_IN_SPECIAL_AREA_TITLE_UPDATE
---------------------------------------------------------------------------------------------------

function TaxiAreas.specialTitleUpdate(p, iMpTaxi)
    iMpTaxi = iMpTaxi or 1

    -- Impound - note same area as Tow Truck Oddjob check in ARE_COORDS_IN_SPECIAL_AREA
    -- (this one's drop-off is outside the compound)
    local tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 28.0)
    end
    if inAngled(tmp, vector3(400.987091, -1659.755981, 26.916147), vector3(437.656616, -1617.478882, 48.341854), 45.000000) then
        if iMpTaxi < 4 then
            -- near entrance
            return vector3(413.7399, -1608.9109, 28.1610), 238.2568
        end
        -- around corner near exit
        return vector3(416.8107, -1666.5142, 28.1758), 144.8478
    end

    -- Pilot School
    if inAngled(tmp, vector3(-1112.586182, -2674.766846, 12.568037), vector3(-1215.468140, -2854.588623, 19.445877), 41.2500) then
        if iMpTaxi < 4 then
            return vector3(-1094.4923, -2662.2698, 12.6066), 196.0365
        end
        return vector3(-1076.7362, -2684.0393, 12.8070), 211.7278
    end

    return nil
end

---------------------------------------------------------------------------------------------------
-- ARE_COORDS_IN_SPECIAL_AREA
---------------------------------------------------------------------------------------------------

-- The 8-spot lists the source picks from with iVariation = iMpTaxi%8 (CASE 1-7, DEFAULT).
-- { ReturnCoord, ReturnHeading }

-- Golf Club
local SPOTS_GOLF_CLUB = {
    [1] = { vector3(-1380.1006, 95.1566, 53.5054), 4.5550 },
    [2] = { vector3(-1379.1394, 84.2472, 53.0592), 6.9278 },
    [3] = { vector3(-1378.4266, 74.5077, 52.6622), 2.6813 },
    [4] = { vector3(-1384.1774, 73.9207, 52.7438), 5.5420 },
    [5] = { vector3(-1381.1179, 35.7838, 52.6590), 7.6687 },
    [6] = { vector3(-1383.7413, 64.1491, 52.6647), 2.5572 },
    [7] = { vector3(-1382.6162, 49.6876, 52.6585), 3.0185 },
    default = { vector3(-1383.2987, 54.4598, 52.6562), 6.2155 },
}

-- Main Gun Shop - Ammunation
local SPOTS_MAIN_GUN_SHOP = {
    [1] = { vector3(50.9889, -1092.5254, 28.2152), 150.8833 },
    [2] = { vector3(46.7725, -1099.7506, 28.1639), 149.4322 },
    [3] = { vector3(41.6146, -1107.7419, 28.1318), 154.1378 },
    [4] = { vector3(38.1922, -1113.3936, 28.1507), 146.3778 },
    [5] = { vector3(13.0436, -1124.7668, 27.7359), 91.1630 },
    [6] = { vector3(1.4336, -1125.0425, 27.1705), 91.0578 },
    [7] = { vector3(-11.1811, -1125.8105, 26.3688), 91.8660 },
    default = { vector3(21.9431, -1124.5731, 27.9417), 91.6961 },
}

-- Airport - Upper Taxi Rank FIRST (the source repeats the same 8 spots for the airside MP drop-off)
local SPOTS_AIRPORT_UPPER_FIRST = {
    [1] = { vector3(-1023.9825, -2489.8818, 19.0755), 148.7004 },
    [2] = { vector3(-1029.9678, -2500.4377, 19.0803), 148.7144 },
    [3] = { vector3(-1070.5457, -2570.8594, 19.0836), 150.0955 },
    [4] = { vector3(-1056.0647, -2545.6619, 19.0809), 149.5649 },
    [5] = { vector3(-1050.5780, -2536.2185, 19.0824), 150.7363 },
    [6] = { vector3(-1036.0316, -2510.9021, 19.0794), 147.2113 },
    [7] = { vector3(-1044.4872, -2525.5342, 19.0790), 150.7597 },
    default = { vector3(-1064.5002, -2560.6528, 19.0905), 150.7081 },
}

-- Airport - Lower Taxi Rank FIRST
local SPOTS_AIRPORT_LOWER_FIRST = {
    [1] = { vector3(-1044.7413, -2528.7859, 12.7568), 150.9439 },
    [2] = { vector3(-1050.7631, -2539.4978, 12.7566), 150.8510 },
    [3] = { vector3(-1054.9523, -2546.8596, 12.7566), 149.9285 },
    [4] = { vector3(-1060.3972, -2556.8979, 12.6066), 150.8244 },
    [5] = { vector3(-1020.7437, -2490.0842, 12.6396), 148.6134 },
    [6] = { vector3(-1076.9043, -2589.1794, 12.6858), 149.0112 },
    [7] = { vector3(-1026.3866, -2501.9521, 12.6923), 149.7553 },
    default = { vector3(-1070.5065, -2578.3892, 12.6932), 148.5232 },
}

-- Airport - Upper Taxi Rank SECOND
local SPOTS_AIRPORT_UPPER_SECOND = {
    [1] = { vector3(-1067.8463, -2708.9397, 19.0588), 230.9025 },
    [2] = { vector3(-1058.2238, -2716.2166, 19.0600), 237.1285 },
    [3] = { vector3(-1004.5667, -2744.7971, 19.0811), 255.6885 },
    [4] = { vector3(-1049.5092, -2721.5801, 19.0546), 242.3581 },
    [5] = { vector3(-1017.1544, -2740.1174, 19.0525), 243.5798 },
    [6] = { vector3(-1042.0872, -2726.0767, 19.0452), 240.2381 },
    [7] = { vector3(-1027.3530, -2734.4617, 19.0509), 239.8703 },
    default = { vector3(-1033.7404, -2730.7458, 19.0521), 239.9237 },
}

-- Airport - Lower Taxi Rank SECOND
local SPOTS_AIRPORT_LOWER_SECOND = {
    [1] = { vector3(-971.9154, -2749.1221, 12.6069), 265.8022 },
    [2] = { vector3(-980.6166, -2748.5349, 12.7570), 263.5472 },
    [3] = { vector3(-987.6072, -2747.2734, 12.6069), 257.2886 },
    [4] = { vector3(-1006.8151, -2739.3450, 12.6334), 242.1315 },
    [5] = { vector3(-1051.8304, -2713.5527, 12.6333), 239.9312 },
    [6] = { vector3(-1041.0035, -2719.6467, 12.6402), 240.1081 },
    [7] = { vector3(-1023.8323, -2729.4646, 12.6445), 239.6737 },
    default = { vector3(-1012.8478, -2735.1724, 12.6656), 237.6545 },
}

-- Gun Shop - East Los Santos
local SPOTS_GUN_SHOP_EAST_LS = {
    [1] = { vector3(868.1039, -995.9224, 29.7369), 93.1320 },
    [2] = { vector3(859.2830, -996.4102, 28.7865), 92.2581 },
    [3] = { vector3(849.4288, -997.1062, 27.5347), 92.7140 },
    [4] = { vector3(841.1268, -997.4826, 26.5744), 92.8628 },
    [5] = { vector3(831.2605, -1009.5560, 25.5990), 268.6186 },
    [6] = { vector3(844.6506, -1010.0903, 26.9894), 270.0760 },
    [7] = { vector3(852.2498, -1010.1324, 27.8091), 269.7220 },
    default = { vector3(861.4028, -1010.0249, 28.8080), 270.7686 },
}

-- Mod Shop - East Los Santos
local SPOTS_MOD_SHOP_EAST_LS = {
    [1] = { vector3(703.2726, -1067.6997, 21.4765), 181.3629 },
    [2] = { vector3(715.2089, -1070.3993, 21.2708), 175.43624 },
    [3] = { vector3(715.2911, -1059.4200, 21.0876), 181.0347 },
    [4] = { vector3(709.6841, -1086.7800, 21.4190), 233.1690 },
    [5] = { vector3(703.8070, -1057.8665, 21.4152), 170.1609 },
    [6] = { vector3(708.1994, -1048.1937, 21.2160), 134.2729 },
    [7] = { vector3(711.1124, -1069.4229, 21.3129), 177.9198 },
    default = { vector3(703.5450, -1078.7177, 21.3987), 180.5686 },
}

-- SWITCH iVariation: CASE 1-7, DEFAULT for the rest (0, and anything a negative iMpTaxi gives).
-- iMpTaxi%8 is the script's integer remainder, which truncates like math.fmod.
local function variationSpot(spots, iMpTaxi)
    local iVariation = math.fmod(iMpTaxi, 8)
    local spot = spots[iVariation] or spots.default
    return spot[1], spot[2]
end

function TaxiAreas.special(p, iMpTaxi)
    iMpTaxi = iMpTaxi or 1
    local tmp

    -- full-height boxes: a map waypoint's z of 1.0 still matches

    if in3d(p, vector3(1900.0, -6600.0, 100), vector3(6900, -3600, 140)) then
        -- Over the ocean where the yankton map nodes would be
        return vector3(1261.5804, -3332.6846, 5.4191), 163.87
    elseif in3d(p, vector3(-3800.0, 5400, -100), vector3(-1900, 8500, 100)) then
        -- Over the ocean the north west corner
        return vector3(-1577.1599, 5166.5103, 19.1864), 0.0
    elseif in3d(p, vector3(-874.9833, 125.7645, -100), vector3(-768.625366, 193.029709, 100)) then
        -- Michael's house
        return vector3(-856.6151, 163.7361, 65.0930), 355.3355
    elseif in3d(p, vector3(-39.2005, -1473.5498, -100), vector3(10.6133, -1430.0988, 100)) then
        -- Franklin's house
        return vector3(-15.5181, -1456.3999, 29.4244), 94.6893
    elseif in3d(p, vector3(1964.742065, 3792.590088, -100), vector3(1992.636108, 3840.253174, 100)) then
        -- Trevor's trailer
        return vector3(1996.3718, 3818.8308, 31.1612), 170.0221
    elseif inAngled(p, vector3(-68.218704, -1086.951050, -100), vector3(-10.545177, -1106.895264, 100), 43.500000) then
        -- Armenian Garage
        return vector3(-63.5854, -1074.7321, 26.0995), 324.1257
    elseif inAngled(p, vector3(398.789856, -1651.417358, -100), vector3(423.837250, -1619.432495, 100), 45.000000) then
        -- Tow Truck Oddjob
        return vector3(416.8710, -1613.0814, 28.1401), 227.9333
    end
    -- Multistorey at airport 1 and 2: "AND NOT NETWORK_IS_GAME_IN_PROGRESS()" (Done Further Down for MP),
    -- so they never match in multiplayer:
    --   angled(<<-988.853516,-2553.177490,-100>>, <<-1041.486450,-2644.969971,100>>, 49.750000)
    --     -> << -1039.5425, -2574.4670, 12.7566 >>, 162.2744
    --   angled(<<-906.902039,-2600.460693,-100>>, <<-959.765137,-2692.057129,100>>, 49.750000)
    --     -> << -911.1597, -2676.1316, 12.7567 >>, 338.9414

    -- Family 4
    tmp = p
    if p.z == 1.0 then
        -- a map waypoint has z 1.0: test at ground height instead
                tmp = withZ(tmp, 28.0)
    end
    if inAngled(tmp, vector3(-209.337189, -2011.099487, 26.620369), vector3(-257.222473, -2076.963135, 36.620373), 30.000000) then
        -- Stadium
        return vector3(-211.8546, -2030.7715, 26.6204), 154.4302
    end

    -- Raton Canyon's base jump slopes (the same area as the restricted one)
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 159.0) -- higher than the drop-off
    end
    if inAngled(tmp, vector3(-804.050049, 4216.411621, 204.487198), vector3(-509.067871, 4135.190430, 123.250168), 250.000000) then
        return vector3(-623.3622, 3996.0000, 120.7669), 37.8784
    end

    -- Kortz Museum
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 180.0)
    end
    if inAngled(tmp, vector3(-2203.167480, 183.354950, 167.402191), vector3(-2311.587402, 434.382813, 195.466919), 138.500000) then
        return vector3(-2294.9446, 376.2506, 173.4669), 296.6963
    end

    -- Pacific bluffs, covering beach nodes and cycle path, length of the row of houses. Also covers Shrink's Office
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 10.0)
    end
    if inAngled(tmp, vector3(-2041.478027, -553.215942, -0.089962), vector3(-1787.080078, -768.088562, 37.999176), 220.000000) then
        -- Shrink's Office (initial values set)
        local returnCoord, returnHeading = vector3(-1897.0765, -557.3334, 10.7279), 228.7709

        if inAngled(tmp, vector3(-1882.883179, -541.744202, 4.675224), vector3(-1929.626465, -598.602600, 40.429798), 35.000000) then
            -- Shrink's Office: values already set above
            return returnCoord, returnHeading
        else
            -- Pacific bluffs, covering beach
            -- get closest safe dropoff point - all on the highway in front of the houses from North to South
            local vDropOff = {
                [0] = vector3(-1962.4679, -503.4229, 10.8349),
                [1] = vector3(-1924.4722, -534.7357, 10.8181),
                [2] = vector3(-1896.3240, -557.7680, 10.7256),
                [3] = vector3(-1850.6611, -595.8367, 10.4649),
                [4] = vector3(-1808.9995, -632.1207, 10.0016),
                [5] = vector3(-1745.0428, -694.4053, 9.1245),
            }
            local iClosest = -1
            local fClosestDist = 99999.0
            for i = 0, 5 do
                local fDist = dist(vDropOff[i], tmp)
                if fDist < fClosestDist then
                    fClosestDist = fDist
                    iClosest = i
                end
            end
            -- set the position
            returnCoord = vDropOff[iClosest]
            -- set the heading
            if iClosest == 0 then
                returnHeading = 234.3999
            elseif iClosest == 1 then
                returnHeading = 232.2255
            elseif iClosest == 2 then
                returnHeading = 228.2855
            elseif iClosest == 3 then
                returnHeading = 231.4914
            elseif iClosest == 4 then
                returnHeading = 230.6703
            elseif iClosest == 5 then
                returnHeading = 228.7709
            end
            return returnCoord, returnHeading
        end
    end

    -- Observatory
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 330.0)
    end
    if inAngled(tmp, vector3(-446.119995, 1057.451538, 318.616852), vector3(-405.833618, 1194.486450, 337.096558), 106.250000) then
        return vector3(-411.3629, 1174.5865, 324.6421), 255.2881
    end

    -- Golf Club
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 20.0)
    end
    if inAngled(tmp, vector3(-1362.090576, -29.267771, -100), vector3(-1377.953125, 152.238876, 100), 50.0) then
        return variationSpot(SPOTS_GOLF_CLUB, iMpTaxi)

    -- ELIF NETWORK_IS_GAME_IN_PROGRESS(): TRUE in multiplayer. These test vInCoords (no waypoint z).
    else
        if inAngled(p, vector3(48.310059, -1120.669434, 28.030502), vector3(-12.123452, -1112.084106, 36.085670), 60.0) then
            -- Main Gun Shop - Ammunation
            return variationSpot(SPOTS_MAIN_GUN_SHOP, iMpTaxi)
        elseif inAngled(p, vector3(-1061.018066, -2540.235107, 18.669323), vector3(-1023.332458, -2562.114502, 31.576157), 250.0) then
            -- Airport - Upper Taxi Rank FIRST
            return variationSpot(SPOTS_AIRPORT_UPPER_FIRST, iMpTaxi)
        elseif inAngled(p, vector3(-1061.058716, -2540.253662, 10.944668), vector3(-1023.296814, -2562.052490, 18.516848), 250.0) then
            -- Airport - Lower Taxi Rank FIRST
            return variationSpot(SPOTS_AIRPORT_LOWER_FIRST, iMpTaxi)
        elseif inAngled(p, vector3(-1043.364136, -2747.290039, 16.960567), vector3(-991.536804, -2657.681641, 69.123489), 200.0) then
            -- Airport - Upper Taxi Rank SECOND
            return variationSpot(SPOTS_AIRPORT_UPPER_SECOND, iMpTaxi)
        elseif inAngled(p, vector3(-1047.646484, -2754.947021, 2.941969), vector3(-991.731445, -2653.153320, 16.892282), 200.0) then
            -- Airport - Lower Taxi Rank SECOND
            return variationSpot(SPOTS_AIRPORT_LOWER_SECOND, iMpTaxi)
        end
    end

    -- Gun Shop - East Los Santos
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 20.0)
    end
    -- (the source keeps the old box in a comment: 845.021484,-1045.892090,23.806255>>, <<845.281677,-990.733521,39.362217>>, 65.0)
    if inAngled(tmp, vector3(845.721619, -990.747314, 37.469604), vector3(846.339722, -1066.880493, 16.966232), 90.0) then
        return variationSpot(SPOTS_GUN_SHOP_EAST_LS, iMpTaxi)
    end

    -- Mod Shop - East Los Santos
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 20.0)
    end
    if inAngled(tmp, vector3(767.373596, -1077.428833, -10.786545), vector3(682.828369, -1080.685791, 79.673035), 60.0) then
        return variationSpot(SPOTS_MOD_SHOP_EAST_LS, iMpTaxi)
    end

    -- Military Base - don't do the more expensive check if vInCoords is no where near the area
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 31.0)
    end
    if inActiveRange(tmp, 'MILITARY_BASE') then
        if inSpecifiedArea(tmp, 'MILITARY_BASE') then
            return vector3(-1520.1213, 2731.5110, 16.6437), 48.1572
        end
    end

    -- Car Scrap Yard - property
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 77.2)
    end
    if inAngled(tmp, vector3(1535.986572, -2041.496948, 68.212753), vector3(1529.356567, -2204.463379, 96.111946), 105.000000) then
        return vector3(1540.75, -2051.49, 76.85), 255.41
    end

    -- Lester's house
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 51.1739)
    end
    -- large area cover all his road (since nodes are turned off along the whole road)
    -- (the source passes bHighlight TRUE here: a debug draw only)
    if inAngled(tmp, vector3(1185.810425, -1768.367188, 28.311447), vector3(1369.067993, -1701.451538, 66.253891), 70.000000) then
        -- choose closest position:
        -- outside Lester House - also used as default position
        if inRange2d(tmp, vector3(1283.32568, -1731.52222, 51.78555), 17.0) then
            return vector3(1283.32568, -1731.52222, 51.78555), 275.4274
        end
        -- Heading East From Lesters House up the hill
        if inRange2d(tmp, vector3(1334.38611, -1709.76245, 55.70131), 41.0) then
            return vector3(1334.38611, -1709.76245, 55.70131), 275.4411
        end
        -- Heading West From Lesters House down the hill
        if inRange2d(tmp, vector3(1246.16614, -1750.62463, 45.35691), 28.0) then
            return vector3(1246.16614, -1750.62463, 45.35691), 301.2981
        end
        -- West From Lesters House bottom of the hill round the bend to the main road
        if inRange2d(tmp, vector3(1196.27161, -1753.05054, 37.63976), 32.0) then
            return vector3(1196.27161, -1753.05054, 37.63976), 209.4354
        end
        -- default position outside Lester's house
        return vector3(1283.32568, -1731.52222, 51.78555), 275.4274
    end

    -- Del Perro Pier
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 25)
    end
    if inRange2d(tmp, vector3(-1693.30176, -1109.13049, 17.89778), 240.0) then
        if inAngled(tmp, vector3(-1538.980591, -941.132324, 10.566226), vector3(-1715.570313, -1139.765869, 52.203613), 110.000000) -- main area of the pier
            or inAngled(tmp, vector3(-1739.989014, -1115.973022, 10.087262), vector3(-1800.514893, -1187.179810, 52.017200), 25.000000) -- walk way leading to end of the pier
            or inAngled(tmp, vector3(-1801.766357, -1180.251709, 4.017236), vector3(-1857.717651, -1244.628418, 38.496529), 85.000000) -- end of the pier
        then
            return vector3(-1624.4452, -976.9755, 12.0175), 141.1670
        end
    end

    -- Armenian 2 - dead end alleyway, also covers the dead end road which the alley way is on
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 10)
    end
    if inAngled(tmp, vector3(-1140.889648, -1573.134888, -6.566939), vector3(-1067.084351, -1675.975586, 23.531528), 52.000000) then
        return vector3(-1095.63, -1577.24, 3.82), 216.12
    end

    -- Martin 1 - Martin's ranch (also could be used off mission)
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 114.0)
    end
    if inAngled(tmp, vector3(1324.171509, 1110.747925, 99.654930), vector3(1523.096802, 1110.473389, 132.885864), 170.000000) then
        local iVariation = 3
        local r = randomInt(0, iVariation)
        if r == 0 then
            return vector3(1369.2460, 1147.6527, 112.7592), 182.0998 -- front of the steps of the house
        elseif r == 1 then
            return vector3(1360.8483, 1139.1210, 112.7592), 83.3356 -- front of house offset to North
        elseif r == 2 then
            return vector3(1364.7513, 1154.3668, 112.7592), 223.2795 -- front of house offset to South
        end
    end

    -- Trevor's hangar
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 40.0)
    end
    if inAngled(tmp, vector3(1737.390137, 3287.795410, 35.138969), vector3(1724.345215, 3337.854004, 57.200382), 40.000000) then
        return vector3(1782.1903, 3300.0759, 40.4593), 142.4260 -- towards the road since majority are tagged as offroad which taxi can't use
    end

    -- Franklin/Michael's helipad area - La Puerta / Shank St
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 7.0)
    end
    if inAngled(tmp, vector3(-695.798096, -1379.678467, 24.481243), vector3(-777.373108, -1491.130005, -3.594945), 72.000000) then
        return vector3(-658.2056, -1388.7886, 9.4990), 174.6945 -- on the main road to avoid the road blocks
    end

    -- RC - Extreme 3 - top of Maze tower
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 325.0)
    end
    if dist2(tmp, vector3(-75.59782, -818.60815, 325.17450)) < (58.0 * 58.0) then
        return vector3(-142.3670, -895.0251, 28.1910), 71.6555 -- entrance to the tower
    end

    -- Film Studio - drop outside if it isn't open to the player
    -- (NOT TAXI_IS_STUDIO_OPEN_FOR_CURRENT_PLAYER(): always TRUE in MP)
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 36.1141)
    end
    if inActiveRange(tmp, 'MOVIE_STUDIO') then
        if inSpecifiedArea(tmp, 'MOVIE_STUDIO') then
            return vector3(-1012.3105, -465.1634, 36.1141), 112.1485
        end
    end

    -- Airport runway / restricted area
    tmp = p
    if p.z == 1.0 then
        tmp = withZ(tmp, 12.7091)
    end
    if inActiveRange(tmp, 'AIRPORT_AIRSIDE') then
        if inSpecifiedArea(tmp, 'AIRPORT_AIRSIDE') then
            -- NETWORK_IS_GAME_IN_PROGRESS() is TRUE, so the source's SP branch (a random one of 4 spots:
            -- <<-979.9500, -2746.1086, 12.7091>> 91.4929, <<-1025.1935, -2728.2175, 12.6647>> 239.0041,
            -- <<-1051.3149, -2713.0686, 12.6676>> 236.4666, <<-1095.7417, -2637.8713, 12.6461>> 188.9897)
            -- is skipped and the MP branch picks from the Upper Taxi Rank FIRST spots, which it repeats.
            return variationSpot(SPOTS_AIRPORT_UPPER_FIRST, iMpTaxi)
        end
    end

    local vMtChiliadWestDropPos = vector3(-509.5746, 4938.9185, 146.3271)
    local fMtChiliadWestDropHead = 232.0109
    local fDistToMtChiliadWestDropPos = flatDist2(p, vMtChiliadWestDropPos)
    local vMtChiliadEastDropPos = vector3(2450.6035, 5129.2236, 45.9722)
    local fMtChiliadEastDropHead = 241.1957
    local fDistToMtChiliadEastDropPos = flatDist2(p, vMtChiliadEastDropPos)

    -- West side Mount Chiliad (the same area as the restricted one)
    tmp = p
    local bInMountainRange = false
    if p.z == 1.0 then
        tmp = withZ(tmp, 400.0)
    end
    if inAngled(tmp, vector3(-148.877655, 4862.203613, 305.644196), vector3(454.627441, 5573.104004, 804.096985), 250.000000) then -- majority West from top of cable cart building down
        bInMountainRange = true
    end
    if p.z == 1.0 then
        tmp = withZ(tmp, 200.0)
    end
    if inAngled(tmp, vector3(-482.893066, 4990.255371, 155.160110), vector3(7.830751, 5009.370605, 430.760376), 250.000000) then -- minor West following down from previous check to lower ground
        bInMountainRange = true
    end
    if bInMountainRange then
        -- if we are closer to the east side use the east side
        if fDistToMtChiliadEastDropPos < fDistToMtChiliadWestDropPos then
            return vMtChiliadEastDropPos, fMtChiliadEastDropHead
        end
        return vMtChiliadWestDropPos, fMtChiliadWestDropHead
    end

    -- East side Mount Chiliad (the same area as the restricted one)
    -- (vTempInCoords is not reset from here on, as in the source)
    bInMountainRange = false -- reset
    if p.z == 1.0 then
        tmp = withZ(tmp, 700.0)
    end
    if inAngled(tmp, vector3(441.399902, 5579.990234, 802.513794), vector3(965.777588, 5675.920898, 601.264648), 250.000000) then -- East from top of cable cart building down
        bInMountainRange = true
    end
    if p.z == 1.0 then
        tmp = withZ(tmp, 300.0)
    end
    if inAngled(tmp, vector3(954.113892, 5641.050781, 646.505432), vector3(2140.375000, 5377.753418, 149.122086), 250.000000) then -- majority East following down from previous check to lower ground
        bInMountainRange = true
    end
    if p.z == 1.0 then
        tmp = withZ(tmp, 100.0)
    end
    if inAngled(tmp, vector3(2117.347656, 5377.259277, 173.329727), vector3(2439.933838, 5297.444824, 62.686623), 100.000000) then -- minor East following down from previous check to lower ground
        bInMountainRange = true
    end
    if p.z == 1.0 then
        tmp = withZ(tmp, 65.0)
    end
    if inAngled(tmp, vector3(2393.347412, 5321.579590, 107.062424), vector3(2523.945557, 5124.745605, 41.683842), 70.000000) then -- minor East following down from previous check to base
        bInMountainRange = true
    end
    if bInMountainRange then
        -- if we are closer to the west side use the west side
        if fDistToMtChiliadWestDropPos < fDistToMtChiliadEastDropPos then
            return vMtChiliadWestDropPos, fMtChiliadWestDropHead
        end
        return vMtChiliadEastDropPos, fMtChiliadEastDropHead
    end

    -- Port of LS heist Setup area - restricted by gates
    if p.z == 1.0 then
        tmp = withZ(tmp, 6.0)
    end
    -- tested only near the area
    if inRange(tmp, vector3(-99.68751, -2448.89111, 5.01731), 230.0) then
        if inAngled(tmp, vector3(85.054482, -2511.883789, -2.996267), vector3(-57.599766, -2412.716309, 15.000947), 75.000000) -- East section heading down the side of the gates
            or inAngled(tmp, vector3(7.516524, -2546.740967, 1.331557), vector3(-177.326843, -2417.046631, 19.160444), 80.000000) -- Central area heading from South East gates into area
            or inAngled(tmp, vector3(-260.035370, -2419.978271, 1.399635), vector3(-27.263750, -2423.848389, 25.000641), 80.000000) -- Waters edge
            or inAngled(tmp, vector3(-187.425598, -2516.085693, -6.849975), vector3(-186.751801, -2438.148682, 25.001602), 40.00000) -- South gates
            or inAngled(tmp, vector3(-73.608131, -2538.563721, -6.989857), vector3(-183.255585, -2465.145020, 25.020298), 70.000000) -- South area
        then
            local iVariation = 2
            if randomInt(0, iVariation) == 0 then
                return vector3(29.5582, -2553.5869, 5.0004), 253.9545 -- East entrance facing away
            end
            return vector3(-189.6824, -2531.6492, 5.0031), 0.0408 -- South entrance facing towards gate
        end
    end

    -- Barn on farm North of Mount Chiliad include the nodes leading up to the barn
    if p.z == 1.0 then
        tmp = withZ(tmp, 28.4)
    end
    if inAngled(tmp, vector3(412.279022, 6481.867676, 25.808207), vector3(468.935303, 6442.752441, 45.607273), 24.000000) then
        return vector3(445.2310, 6476.9482, 28.4862), 219.4788 -- on the dirt track along the side of the barn
    end

    -- Hayes Autos (both entrances gated) - covering front (North) entrance
    -- NOTE: also a taxi no spawn area
    if p.z == 1.0 then
        tmp = withZ(tmp, 28.2065)
    end
    if inAngled(tmp, vector3(476.539398, -1301.547974, 44.824577), vector3(499.582245, -1339.024536, 26.317030), 35.000000) then
        return vector3(498.1850, -1288.5354, 28.1923), 181.3208 -- near the front gate to the North
    end

    -- Car Steal 1 garage / Hayes Autos (both entrances gated) - covering back (South) entrance
    if p.z == 1.0 then
        tmp = withZ(tmp, 28.2065)
    end
    if inAngled(tmp, vector3(496.981628, -1412.255127, 43.293907), vector3(497.269012, -1339.363892, 26.316479), 40.000000) then
        return vector3(504.1738, -1421.2511, 28.2065), 83.2905 -- near the back gate east
    end

    -- Biker Bar near Race Course (needs to be checked before race course area)
    if p.z == 1.0 then
        tmp = withZ(tmp, 73.0)
    end
    if inAngled(tmp, vector3(951.170410, -147.004669, 71.543259), vector3(1005.244934, -98.447449, 95.626785), 70.000000) then -- Covers the compound the bike bar is inside
        return vector3(961.3104, -150.1964, 73.4016), 58.9938 -- outside compound on the main road
    end

    -- Horse Race course
    if p.z == 1.0 then
        tmp = withZ(tmp, 52.0)
    end
    if inAngled(tmp, vector3(1137.022095, 89.068535, 74.890221), vector3(1267.820801, 292.010620, 102.990440), 195.000000) then -- North East end - from middle carpark
        return vector3(1118.7509, 262.0209, 79.8555), 52.3086 -- Horse race course (North East section) car park at side of the grand stand
    elseif inAngled(tmp, vector3(1137.022095, 89.068535, 71.890221), vector3(1010.045959, -91.566986, 103.456757), 180.000000) then -- South West end - from middle carpark
        return vector3(1134.0535, 53.1835, 79.7553), 145.5134 -- Horse race course (South West section) car park in the middle of the course
    end

    -- underground carpark restricted in FIB2 above maze tower
    if p.z == 1.0 then
        tmp = withZ(tmp, 30.6)
    end
    if inAngled(tmp, vector3(191.873123, -723.553040, 40.235764), vector3(79.586555, -687.668396, 29.547338), 85.000000) then
        local iVariation = 2
        if randomInt(0, iVariation) == 0 then
            return vector3(182.6361, -753.5836, 31.8051), 162.0019 -- East entrance to car park. just South
        end
        return vector3(81.5318, -675.4875, 30.5695), 341.8541 -- West entrance under the high road, just North of car park entrance
    end

    -- Interior of Union Despository parking structure
    if p.z == 1.0 then
        tmp = withZ(tmp, 33.5)
    end
    if inAngled(tmp, vector3(-40.0, -687.7, 36.6), vector3(-72.7, -682.0, 29.6), 15.000000)
        or inAngled(tmp, vector3(-45.3, -687.8, 29.3), vector3(5.9, -688.7, 36.8), 55.000000)
    then
        return vector3(-88.4, -660.9, 35.0), -20 -- Near the main street entrance
    elseif inAngled(tmp, vector3(8.1, -685.5, 31.2), vector3(26.3, -665.7, 35.2), 10.000000) then
        return vector3(61.4, -653.2, 32.0), 160 -- near the rear entrance
    end

    -- (no name in the source: by the military docks; tests vInCoords, no waypoint z)
    if inAngled(p, vector3(496.2593, -3116.5859, 13.6414), vector3(471.4366, -3116.2583, 5.7109), 10) then
        return vector3(484.0132, -3033.1621, 5.0717), 140.7302
    end

    return nil
end

---------------------------------------------------------------------------------------------------
-- NET_TAXI.sch: ARE_COORDS_IN_SPECIAL_CREATION_AREA and GET_SCRIPTED_TAXI_CREATION_POINT
---------------------------------------------------------------------------------------------------

-- The ranks in source order; each has its box test and its 5 fixed creation points.
local CREATION_RANKS = {
    {
        -- Airport - Upper Taxi Rank FIRST
        key = 'upperFirst',
        test = function(p)
            return inAngled(p, vector3(-1061.018066, -2540.235107, 18.669323), vector3(-1023.332458, -2562.114502, 31.576157), 250.0)
        end,
        points = {
            { coord = vector3(-988.9172, -2428.5791, 19.0608), heading = 148.3473 },
            { coord = vector3(-968.0948, -2392.3274, 19.0560), heading = 150.0203 },
            { coord = vector3(-946.4792, -2419.6594, 19.0562), heading = 91.6004 },
            { coord = vector3(-899.0128, -2432.8423, 19.0847), heading = 58.9819 },
            { coord = vector3(-890.7079, -2272.4019, 18.2077), heading = 135.9921 },
        },
    },
    {
        -- Airport - Lower Taxi Rank FIRST
        key = 'lowerFirst',
        test = function(p)
            return inAngled(p, vector3(-1061.058716, -2540.253662, 10.944668), vector3(-1023.296814, -2562.052490, 18.516848), 250.0)
        end,
        points = {
            { coord = vector3(-996.2861, -2449.9167, 12.6953), heading = 148.5654 },
            { coord = vector3(-1006.0941, -2421.4482, 12.9447), heading = 237.9966 },
            { coord = vector3(-948.7274, -2403.4619, 12.7341), heading = 111.3975 },
            { coord = vector3(-895.4352, -2364.8669, 13.4802), heading = 142.0129 },
            { coord = vector3(-906.6598, -2419.5898, 12.6381), heading = 78.0133 },
        },
    },
    {
        -- Airport - Upper Taxi Rank SECOND
        key = 'upperSecond',
        test = function(p)
            return inAngled(p, vector3(-1043.364136, -2747.290039, 16.960567), vector3(-991.536804, -2657.681641, 69.123489), 200.0)
        end,
        points = {
            { coord = vector3(-1084.0027, -2690.4734, 19.0585), heading = 213.4924 },
            { coord = vector3(-1087.5422, -2660.0574, 19.0615), heading = 191.5389 },
            { coord = vector3(-1083.3998, -2612.1841, 19.0622), heading = 153.7453 },
            { coord = vector3(-1059.8929, -2570.6555, 19.0610), heading = 150.5092 },
            { coord = vector3(-1038.3873, -2533.8455, 19.0498), heading = 150.6370 },
        },
    },
    {
        -- Airport - Lower Taxi Rank SECOND
        key = 'lowerSecond',
        test = function(p)
            return inAngled(p, vector3(-1047.646484, -2754.947021, 2.941969), vector3(-991.731445, -2653.153320, 16.892282), 200.0)
                or inAngled(p, vector3(-1116.893433, -2675.670654, 12.177572), vector3(-1183.932617, -2789.450684, 38.951855), 53.0)
        end,
        points = {
            { coord = vector3(-1076.4076, -2693.8457, 12.6509), heading = 221.0395 },
            { coord = vector3(-1121.4222, -2703.1462, 12.9444), heading = 326.1454 },
            { coord = vector3(-1095.9696, -2644.1775, 12.6382), heading = 182.0544 },
            { coord = vector3(-1084.0457, -2601.4124, 12.6823), heading = 153.5335 },
            { coord = vector3(-1049.5753, -2589.9451, 12.6066), heading = 135.7366 },
        },
    },
}

local function creationRank(p)
    for i = 1, #CREATION_RANKS do
        local rank = CREATION_RANKS[i]
        if rank.test(p) then
            return rank
        end
    end
    return nil
end

-- ARE_COORDS_IN_SPECIAL_CREATION_AREA: the rank's key, or nil.
function TaxiAreas.creationArea(p)
    local rank = creationRank(p)
    return rank and rank.key or nil
end

-- GET_SCRIPTED_TAXI_CREATION_POINT's table: the rank's 5 points in source order, or nil.
-- The caller takes the first that passes IS_POINT_OK_FOR_NET_ENTITY_CREATION (client).
function TaxiAreas.creationPoints(p)
    local rank = creationRank(p)
    if not rank then
        return nil
    end
    local list = {}
    for i = 1, #rank.points do
        local point = rank.points[i]
        list[i] = { coord = point.coord, heading = point.heading }
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- AM_TAXI.sc: IS_PLAYER_IN_UNHAILABLE_AREA
---------------------------------------------------------------------------------------------------

-- IS_ENTITY_IN_AREA(PLAYER_PED_ID(), <<-64, -850, 200>>, <<-84, -795, 340>>): the top of the Maze
-- building. Min and max per axis, inclusive. The source also needs IS_NET_PLAYER_OK(PLAYER_ID()).
function TaxiAreas.unhailable(p)
    local a, b = vector3(-64, -850, 200), vector3(-84, -795, 340)
    return p.x >= math.min(a.x, b.x) and p.x <= math.max(a.x, b.x)
        and p.y >= math.min(a.y, b.y) and p.y <= math.max(a.y, b.y)
        and p.z >= math.min(a.z, b.z) and p.z <= math.max(a.z, b.z)
end

---------------------------------------------------------------------------------------------------
-- IS_COORD_ON_SAME_LEVEL_AS_COORD
---------------------------------------------------------------------------------------------------

function TaxiAreas.sameLevel(v1, v2)
    local fTemp = v2.z - v1.z
    if fTemp < 0.0 then
        fTemp = fTemp * -1.0
    end

    if v1.z <= 1 then -- Destination is most likely a waypoint blip
        return true
    end

    local acceptableHeight = dist(v1, v2)
    acceptableHeight = acceptableHeight / 1.75

    -- make sure taxi is on same level as player
    if fTemp < acceptableHeight then
        return true
    end

    return false
end
