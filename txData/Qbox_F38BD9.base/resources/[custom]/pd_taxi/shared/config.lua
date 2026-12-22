-- GTA Online's taxi (AM_TAXI.sc, Downtown Cab Co.): the numbers their script works with. Spec of the whole
-- script: tools/taxi/CLAUDE.md (line numbers below are AM_TAXI.sc's).
--
-- Their TAXI_STATE enum differs between the PC script and the gen9 one (WARPING_TO_DESTINATION is gen9 only),
-- so states are ported by name, never by number.

Taxi = Taxi or {}

Taxi.MAX = 8                                   -- MAX_NUM_TAXI
Taxi.MODEL = joaat('TAXI')                            -- MPGlobalsAmbience.TaxiCarModel
Taxi.DRIVER = joaat('A_M_Y_StLat_01')                 -- MPGlobalsAmbience.TaxiDriverModel
Taxi.METER = joaat('Prop_TAXI_METER_2')               -- modelMeter

Taxi.STATE = {
    WAIT = 'WAIT', DRIVE_TO_PLAYER = 'DRIVE_TO_PLAYER', PULL_OVER = 'PULL_OVER', STOP_IN_PLACE = 'STOP_IN_PLACE',
    CHOOSE_LOCATION = 'CHOOSE_LOCATION', DRIVING_TO_DESTINATION = 'DRIVING_TO_DESTINATION', ARRIVED = 'ARRIVED',
    STOP_BY_REQUEST = 'STOP_BY_REQUEST', WARPING_TO_DESTINATION = 'WARPING_TO_DESTINATION', WANDER = 'WANDER',
    FLEE_IN_TAXI = 'FLEE_IN_TAXI', FLEE_ON_FOOT = 'FLEE_ON_FOOT', CLEANUP = 'CLEANUP',
}

-- Distances and times (105-116, 441-530)
Taxi.START_WANDER_DISTANCE = 120.0
Taxi.FAR_FROM_DISTANCE = 300.0
Taxi.TAXI_CREATION_TIME_LIMIT = 30000
Taxi.ENTER_CAR_AS_PASSENGER_TIME = 275
Taxi.ENTER_TAXI_HELP_DELAY = 20000
Taxi.TAXI_SPEED_NORMAL = 15.0
Taxi.TAXI_SPEED_FAST = 20.0
Taxi.TARGET_REACHED = 45.0                     -- fTargetReached
Taxi.MAX_DESTINATIONS = 50                     -- MAX_NUMBER_OF_TAXI_DESTINATIONS
Taxi.TAXI_SELECT_TIME = 5000
Taxi.STICK_DEAD_ZONE = 28

-- The fare (UPDATE_THE_FARE, 3043): $1.20 every 10 s and every 50 m, x1.5 when hurrying, rounded up, at most $5000
Taxi.FARE_DISTANCE = 50.0
Taxi.FARE_TIMER = 10000
Taxi.HAIL_TIME = 5000            -- ours: how long a hail stands when the cab doesn't take it
Taxi.FARE_RATE = 1.2
Taxi.FARE_HURRY_MULTIPLIER = 1.5
Taxi.FARE_CAP = 5000
Taxi.INITIAL_PRICE = 0

-- Driving modes (468-469; the others from CONTROL_TAXI_BODY)
Taxi.MODE_STANDARD = 1076369579
Taxi.MODE_HURRY = 1076631591
Taxi.MODE_STOP = 1076627627
Taxi.MODE_FLEE_CAR = 790564
Taxi.MODE_WANDER = 786599
Taxi.MODE_WARP_STOP = 786603

-- The meter, its screen and the camera (459-505)
Taxi.METER_OFFSET = vector3(-0.0100, 0.6000, 0.2400)
Taxi.METER_ROTATION = vector3(-5.0, 0.0, 0.0)
Taxi.SCALE = { x = 0.201, y = 0.351, w = 0.4, h = 0.6 }
Taxi.CAM_OFFSET = vector3(0.0, -0.25, 0.55)
Taxi.CAM_LOOK = vector3(-0.3, 1.0, 0.35)      -- vTaxiCamFixedRotation: a point in the cab, not angles
Taxi.CAM_FOV = 50.0

-- The driver's lines (PLAY_FM_TAXI_DIALOGUE, 2740): block MPTXIAU, speaker 8, voice FM_TAXI
Taxi.BLOCK = 'MPTXIAU'
Taxi.DRIVER_SPEAKER, Taxi.DRIVER_VOICE = 8, 'FM_TAXI'
Taxi.DISPATCH_SPEAKER, Taxi.DISPATCH_VOICE = 7, 'TaxiDispatch'
Taxi.LINES = {
    WHERE_TO = 'MPTXI_WT', BEGIN_JOURNEY_1 = 'MPTXI_BJ', ARRIVE = 'MPTXI_AR', NO_MONEY = 'MPTXI_NM',
    CHANGE_DEST_1 = 'MPTXI_CD', RUN_AWAY = 'MPTXI_RA', OUT_EARLY = 'MPTXI_OE', STOP_REQUEST = 'MPTXI_SR',
    START_REQUEST = 'MPTXI_ST', DRIVE_BY_REACTION = 'MPTXI_DB', UNSAFE_DESTINATION = 'MPTXI_US',
    STEP_ON_IT_1 = 'MPTXI_SO',
}

-- The Downtown Cab Co. character sheet (CHAR_TAXI, charsheet_public.sch 2385)
Taxi.CONTACT = { label = 'CELL_163', picture = 'CELL_394', alpha = 480 }

-- The skip (gen9 only in their source: TAXI_SERVICE_ENABLE is 0 on PC; ours on top, Joe's call)
Taxi.WARP_PRICE = 1000                         -- iTAXI_SERVICE_WARP_PRICE
Taxi.WARP_COOLDOWN_S = 2880                    -- iTAXI_SERVICE_WARP_COOLDOWN_DURATION_S
Taxi.WARP_DISTANCE_MINIMUM = 50.0              -- TAXI_SERVICE_WARP_DISTANCE_MINIMUM_M
Taxi.WARP_END_DELAY = 8000                     -- TAXI_SERVICE_WARP_END_DELAY_MS
-- GET_TAXI_SERVICE_WARP_DESTINATION_LOCATION and the three custom vehicle nodes of each (769-784, 1153-1217)
Taxi.WARP = {
    { name = 'LSIA', at = vector3(-1026.9246, -2495.2595, 19.0826), nodes = {
        vector4(-1026.9246, -2495.2595, 19.0826, 148.7996), vector4(-1053.5940, -2541.3635, 19.0804, 149.9996),
        vector4(-1067.8008, -2565.9033, 19.0786, 149.7995) } },
    { name = 'DEL_PERRO_PIER', at = vector3(-1612.7935, -974.2093, 12.0174), nodes = {
        vector4(-1612.7935, -974.2093, 12.0174, 319.5993), vector4(-1633.6018, -982.0679, 12.0174, 140.1986),
        vector4(-1621.2946, -967.3729, 12.0176, 140.1985) } },
    { name = 'OBSERVATORY', at = vector3(-411.0467, 1174.9912, 324.6416), nodes = {
        vector4(-411.0467, 1174.9912, 324.6416, 254.1978), vector4(-398.3749, 1174.2889, 324.6416, 279.9978),
        vector4(-422.4210, 1181.4590, 324.6416, 224.7975) } },
    { name = 'TERMINAL', at = vector3(826.9172, -2978.4890, 4.9068), nodes = {
        vector4(826.9172, -2978.4890, 4.9068, 179.7976), vector4(827.0105, -2963.5293, 4.9008, 179.7976),
        vector4(827.0532, -2992.4519, 4.9030, 179.1978) } },
    { name = 'LEGION_SQUARE', at = vector3(242.5445, -860.3193, 28.5547), nodes = {
        vector4(242.5445, -860.3193, 28.5547, 249.3976), vector4(220.4448, -852.2534, 29.1105, 249.9977),
        vector4(238.0792, -959.2108, 28.2027, 160.1973) } },
    { name = 'CHUMASH', at = vector3(-3232.7151, 967.5353, 12.0342), nodes = {
        vector4(-3232.7151, 967.5353, 12.0342, 186.5969), vector4(-3200.6421, 910.3599, 13.3531, 246.5970),
        vector4(-3224.6724, 1084.2233, 9.7721, 165.9965) } },
    { name = 'TONGVA_HILLS', at = vector3(-1914.5135, 2067.4412, 139.3692), nodes = {
        vector4(-1914.5135, 2067.4412, 139.3692, 228.9960), vector4(-1885.7130, 2019.1978, 139.8078, 165.3959),
        vector4(-1902.7965, 2041.4781, 139.7425, 160.9958) } },
    { name = 'SANDY_SHORES', at = vector3(1931.2938, 3713.5544, 31.3825), nodes = {
        vector4(1931.2938, 3713.5544, 31.3825, 120.1956), vector4(1833.9629, 3656.3696, 33.2724, 120.1956),
        vector4(1847.3832, 3751.3979, 32.1719, 29.9954) } },
    { name = 'GRAPESEED', at = vector3(1678.4316, 4824.1563, 41.0081), nodes = {
        vector4(1678.4316, 4824.1563, 41.0081, 5.7954), vector4(1696.2357, 4729.6963, 41.2005, 20.1947),
        vector4(1661.1301, 4872.8027, 41.0430, 187.7946) } },
    { name = 'PALETO_BAY', at = vector3(-318.2824, 6068.8101, 30.1976), nodes = {
        vector4(-318.2824, 6068.8101, 30.1976, 134.9944), vector4(-139.9687, 6440.6377, 30.3298, 225.5942),
        vector4(-229.6591, 6312.9663, 30.2937, 135.3941) } },
}

--- Is `s` one of these states?
function Taxi.stateIn(s, ...)
    for i = 1, select('#', ...) do
        if s == select(i, ...) then return true end
    end
    return false
end
