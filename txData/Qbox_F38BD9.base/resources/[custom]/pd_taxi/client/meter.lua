-- In the cab (AM_TAXI.sc): the meter and its screen, the destination list, the meter camera, the buttons and
-- the in-charge passenger's controls.
--   CREATE_TAXI_METER (2115), PROCESS_IN_CHARGE_OF_TAXI (7256), RUN_TAXI_INTERIOR_CAM (5590) and
--   RUN_TAXI_CAM_POSITIONING (5500), PROCESS_PLAYER_CONTROL_INPUTS (5969), PROCESS_INSTRUCTIONAL_BUTTONS (5748),
--   HAS_TAXI_DESTINATION_LIST_CHANGED (6302), INIT_TAXI_DESTINATIONS (6810), POPULATE_TAXI_METER (6987).

local S = TX.S
local L = TX.L

local M = {
    obj = nil, movie = nil, rt = nil, cam = nil, buttonsMovie = nil,
    list = {}, total = 0, highlight = 0, selected = false, regenerate = true, stage = 0,
    storedBlips = 0, doneInitialCount = false, storedCamSubMode = 1, switchToBonnet = false,
    selectingAnother = false, finishedSelecting = true, refresh = true, stickUp = false, stickDown = false,
    timerA = GetGameTimer(), timerB = GetGameTimer(), price = 0, lastPrice = 0, lang = GetCurrentLanguage(),
    waypointIdx = nil, waypointCoords = nil, storedBlip = nil, destBlip = nil, firstPerson = false,
    pauseCheck = false, southpaw = nil,
}
TX.M = M

local function altLang(l) return l == 8 or l == 9 or l == 10 or l == 12 end
local STANDARD, WAYPOINT = GetStandardBlipEnumId(), GetWaypointBlipEnumId()

local function call(name, ...)   -- CALL_SCALEFORM_MOVIE_METHOD with plain numbers
    if not M.movie then return end
    BeginScaleformMovieMethod(M.movie, name)
    for _, v in ipairs({ ... }) do
        if type(v) == 'boolean' then ScaleformMovieMethodAddParamBool(v) else ScaleformMovieMethodAddParamInt(v) end
    end
    EndScaleformMovieMethod()
end

-- ---- the meter (CREATE_TAXI_METER 2115) ---------------------------------------------------------------------

function TX.createMeter(veh)
    if M.obj and DoesEntityExist(M.obj) then return true end
    RequestModel(Taxi.METER)
    if not M.movie then M.movie = RequestScaleformMovie('taxi_display') end
    if HasModelLoaded(Taxi.METER) and HasScaleformMovieLoaded(M.movie) and IsVehicleDriveable(veh, false) then
        local p = GetEntityCoords(veh)
        M.obj = CreateObject(Taxi.METER, p.x, p.y, p.z, false, false, false)
        local o, r = Taxi.METER_OFFSET, Taxi.METER_ROTATION
        AttachEntityToEntity(M.obj, veh, GetEntityBoneIndexByName(veh, 'Chassis'), o.x, o.y, o.z, r.x, r.y, r.z,
            false, false, false, false, 2, true)
        if not IsNamedRendertargetRegistered('taxi') then
            RegisterNamedRendertarget('taxi', false)
            if not IsNamedRendertargetLinked(Taxi.METER) then LinkNamedRendertarget(Taxi.METER) end
        end
        M.rt = GetNamedRendertargetRenderId('taxi')
        return true
    end
    return false
end

-- SET_COMMON_END_CAM_COMMANDS (1562)
local function endCamCommands()
    UnlockMinimapPosition()
    UnlockMinimapAngle()
    SetRadarZoom(0)
    SetFollowVehicleCamZoomLevel(M.storedCamSubMode)
    SetParticleFxCamInsideVehicle(false)
end

function TX.destroyCam()
    if M.cam and DoesCamExist(M.cam) then
        SetCamActive(M.cam, false)
        DestroyCam(M.cam, false)
        RenderScriptCams(false, false, 0, true, false)
        endCamCommands()
    end
    M.cam = nil
    M.firstPerson = false
end

--- The main reset of CLEAR_PLAYER_TAXI_DATA: the list, the fare, the selection.
function TX.meterReset()
    M.list, M.total, M.highlight, M.storedBlips = {}, 0, 0, 0
    M.doneInitialCount, M.selected, M.firstPerson = false, false, false
    M.price, M.lastPrice = 0, 0
    M.storedBlip, M.destBlip, M.waypointIdx, M.waypointCoords = nil, nil, nil, nil
    L.dest = nil
end

--- The always-run end of CLEAR_PLAYER_TAXI_DATA: the render target, the prop, the camera.
function TX.meterRelease()
    if IsNamedRendertargetRegistered('taxi') then ReleaseNamedRendertarget('taxi') end
    if M.obj and DoesEntityExist(M.obj) then
        DeleteObject(M.obj)
        SetModelAsNoLongerNeeded(Taxi.METER)
    end
    M.obj, M.rt = nil, nil
    if M.cam then TX.destroyCam() end
    M.regenerate = true
    -- Theirs is a script local that starts over (VEHICLE_ZOOM_LEVEL_MEDIUM) with each launch of AM_TAXI; ours
    -- stays loaded, and a first-person ride's 4 put the next ride's first choice in first person (2026-12-11).
    M.storedCamSubMode = 1
end

RegisterNetEvent('pd_taxi:client:price', function(price)   -- UPDATE_THE_FARE's SET_TAXI_PRICE
    M.price = tonumber(price) or 0
    if M.price ~= M.lastPrice then
        call('SET_TAXI_PRICE', M.price)
        M.lastPrice = M.price
    end
end)

-- ---- the destination list -----------------------------------------------------------------------------------

local function radarBlipCoords(blip)   -- GET_RADAR_BLIP_COORDS (taxi_functions.sch 2826)
    local kind = GetBlipInfoIdType(blip)
    if kind == 1 then
        local e = GetBlipInfoIdEntityIndex(blip)
        return (e ~= 0 and IsVehicleDriveable(e, false)) and GetEntityCoords(e) or vector3(0.0, 0.0, 0.0)
    elseif kind == 2 then
        local e = GetBlipInfoIdEntityIndex(blip)
        return (e ~= 0 and not IsPedInjured(e)) and GetEntityCoords(e) or vector3(0.0, 0.0, 0.0)
    elseif kind == 3 then
        local e = GetBlipInfoIdEntityIndex(blip)
        return DoesEntityExist(e) and GetEntityCoords(e) or vector3(0.0, 0.0, 0.0)
    elseif kind == 4 or kind == 5 then
        return GetBlipCoords(blip)
    elseif kind == 6 then
        local pk = GetBlipInfoIdPickupIndex(blip)
        return DoesPickupExist(pk) and GetPickupCoords(pk) or vector3(0.0, 0.0, 0.0)
    end
    return vector3(0.0, 0.0, 0.0)
end

local function blipDistance(blip)   -- GET_BLIP_DISTANCE
    if not blip or not DoesBlipExist(blip) or not IsPlayerPlaying(PlayerId()) then return 9999999.9 end
    return #(radarBlipCoords(blip) - GetEntityCoords(PlayerPedId()))
end

local function spriteOf(blip) return (blip and DoesBlipExist(blip)) and GetBlipSprite(blip) or -1 end

local function activeBlips()   -- GET_NUMBER_OF_ACTIVE_BLIPS_SCRIPT
    return GetNumberOfActiveBlips() - TX.blipCount()
end

local function setStoredWaypoint(pos)
    local d = M.list[pos]
    if d and spriteOf(d.blip) == WAYPOINT then
        M.waypointIdx, M.waypointCoords = pos, GetBlipCoords(d.blip)
    end
end

local function insert(dest, pos)   -- INSERT_NEW_DESTINATION_TO_LIST (SHIFT_LIST_DOWN_1_PLACE_FROM_POSITION)
    table.insert(M.list, pos, dest)
    if #M.list > Taxi.MAX_DESTINATIONS then M.list[#M.list] = nil end
    setStoredWaypoint(pos)
end

local function replace(dest, pos)
    M.list[pos] = dest
    setStoredWaypoint(pos)
end

--- ADD_TAXI_DESTINATION_TO_LIST (6510): positions here are 1-based
local function addDestination(dest, nearestOnly)
    local sprite = spriteOf(dest.blip)
    local first = M.total + 1
    for i = 1, M.total do
        if spriteOf(M.list[i].blip) == sprite then first = i break end
    end
    if first <= M.total then
        if blipDistance(dest.blip) < blipDistance(M.list[first].blip) then
            if nearestOnly then replace(dest, first) else insert(dest, first) M.total = M.total + 1 end
        elseif not nearestOnly then
            insert(dest, first)
            M.total = M.total + 1
        end
    else
        insert(dest, M.total + 1)
        M.total = M.total + 1
    end
end

local function blipVisible(blip)   -- IS_BLIP_VISIBLE (taxi_functions.sch 3589)
    if not DoesBlipExist(blip) then return false end
    local d = GetBlipInfoIdDisplay(blip)
    return d ~= 0 and d ~= 1
end

local function ignoreBlip(blip)    -- SHOULD_WE_IGNORE_THIS_BLIP (2671)
    if not DoesBlipExist(blip) then return true end
    if GetBlipColour(blip) == 39 then return true end
    local c = GetBlipCoords(blip)
    if c.x == 0.0 and c.y == 0.0 and c.z == 0.0 then return true end
    return GetBlipSprite(blip) == -1
end

local function destFromBlip(blip)  -- GET_TAXI_DESTINATION_FROM_SPRITE_BLIP (6586)
    local c = radarBlipCoords(blip)
    local h1, h2 = GetStreetNameAtCoord(c.x, c.y, c.z)
    return { blip = blip, h1 = h1, h2 = h2 }
end

--- ADD_RADAR_SPRITES_TO_TAXI_DESTINATIONS (6647)
local function addSprites(sprite, nearestOnly)
    local me = PlayerPedId()
    local prev = nil   -- their IS_DISTANCE_WITHIN_RANGE reads the destination filled on the loop before (a bug kept)
    local blip = GetFirstBlipInfoId(sprite)
    while DoesBlipExist(blip) do
        if M.total < Taxi.MAX_DESTINATIONS and blipVisible(blip) then
            local inRange = true
            if prev and spriteOf(prev.blip) ~= STANDARD then inRange = blipDistance(prev.blip) > 40.0 end
            if inRange and not ignoreBlip(blip) then
                local ok = true
                local v = GetBlipCoords(blip)
                if v.x == 0.0 and v.y == 0.0 and v.z == 0.0 then
                    ok = false
                elseif IsEntityAtCoord(me, v.x, v.y, v.z, 250.0, 250.0, 250.0, false, true, 0) then
                    ok = false
                end
                if ok and blipVisible(blip) then
                    local kind = GetBlipInfoIdType(blip)
                    if kind == 4 or kind == 5 or kind == 1 or kind == 6 or kind == 3 then
                        prev = destFromBlip(blip)
                        addDestination(prev, nearestOnly)
                    end
                end
            end
        end
        blip = GetNextBlipInfoId(sprite)
    end
end

-- INIT_TAXI_DESTINATIONS (6810): one stage a frame
local STAGES = {
    [1] = { { STANDARD, false }, { 77, false }, { 79, false }, { 293, false }, { WAYPOINT, false }, { 225, false }, { 348, false } },
    [2] = { { 110, true } },
    [3] = { { 119, true }, { 103, true } },
    [4] = { { 122, true }, { 109, true } },
    [5] = { { 311, true }, { 90, true } },
    [6] = { { 304, true } }, [7] = { { 310, true } }, [8] = { { 309, true } }, [9] = { { 176, true } },
    [10] = { { 305, true } }, [11] = { { 84, true } }, [12] = { { 94, true } }, [13] = { { 52, true } },
    [14] = { { 135, true } },
    [15] = { { 40, false }, { 357, false }, { 475, false }, { 492, false }, { 473, false }, { 496, false }, { 497, false },
             { 498, false }, { 499, false }, { 557, false }, { 590, false }, { 591, false }, { 500, false }, { 614, false } },
    [16] = { { 121, true } }, [17] = { { 71, true } }, [18] = { { 72, true } }, [19] = { { 446, true } },
    [20] = { { 73, true } }, [21] = { { 75, true } },
}

local function initDestinations()
    local s = M.stage
    if s == 0 then
        -- CLEAR_TAXI_DESTINATION_LIST (4111)
        local h = M.list[M.highlight + 1]
        M.storedBlip = h and h.blip or nil
        M.list, M.total = {}, 0
    elseif STAGES[s] then
        for _, e in ipairs(STAGES[s]) do addSprites(e[1], e[2]) end
    elseif s == 22 then
        if TX.warpDestinations then TX.warpDestinations(addDestination) end
    elseif s >= 23 then
        M.storedBlips = activeBlips()
        local h = M.list[M.highlight + 1]
        if h and DoesBlipExist(h.blip) then
            local found
            local c = GetBlipCoords(h.blip)
            for i = 1, M.total do
                if M.list[i].blip == h.blip and #(GetBlipCoords(M.list[i].blip) - c) < 0.01 then found = i break end
            end
            if found then
                if M.cam and IsCamActive(M.cam) then LockMinimapPosition(c.x, c.y) end
                M.highlight = found - 1
            else
                M.highlight = 0
            end
        else
            M.highlight = 0
        end
        return true
    end
    M.stage = s + 1
    return false
end

local PROPERTY_SPRITES = { [40] = true, [357] = true, [475] = true, [492] = true, [557] = true, [590] = true, [591] = true, [614] = true }

local function addString(label, ...)
    BeginTextCommandScaleformString(label)
    for _, f in ipairs({ ... }) do f() end
    EndTextCommandScaleformString()
end

local function propertyName(v)
    local ok, places = pcall(function() return exports.pd_property:ownedPlaces() end)
    if not ok or type(places) ~= 'table' then return nil end
    for _, p in ipairs(places) do
        if math.abs(p.x - v.x) < 1.0 and math.abs(p.y - v.y) < 1.0 and math.abs(p.z - v.z) < 2.0 then return p.name end
    end
end

--- POPULATE_TAXI_METER (6987)
local function populate()
    if not M.doneInitialCount then
        if TX.warpCreateBlips then TX.warpCreateBlips() end
        M.storedBlips = activeBlips()
        M.stage = 0
        M.doneInitialCount = true
    end
    if not initDestinations() then return end
    call('CLEAR_TAXI_DISPLAY')
    local alt = altLang(M.lang)
    for i = 1, M.total do
        local d = M.list[i]
        local blip = d.blip
        local c = DoesBlipExist(blip) and GetBlipCoords(blip)
        if not c or spriteOf(blip) == -1 or (math.abs(c.x) < 0.5 and math.abs(c.y) < 0.5 and math.abs(c.z) < 0.5) then
            M.regenerate, M.stage = true, 0
            return
        end
        local sprite = GetBlipSprite(blip)
        local r, g, b
        if (sprite == 492 or sprite == 475) and GetBlipHudColour(blip) == 0 then
            local col = GetBlipColour(blip)
            r, g, b = (col >> 24) & 255, (col >> 16) & 255, (col >> 8) & 255
        else
            local _
            r, g, b, _ = GetHudColour(GetBlipHudColour(blip))
        end
        -- the position the zone and street are read at
        local kind = GetBlipInfoIdType(blip)
        local v = c
        if kind == 2 then
            local e = GetBlipInfoIdEntityIndex(blip)
            if e ~= 0 and not IsPedInjured(e) then v = GetEntityCoords(e) end
        elseif kind == 1 then
            local e = GetBlipInfoIdEntityIndex(blip)
            if e ~= 0 and IsVehicleDriveable(e, false) then v = GetEntityCoords(e) end
        end
        BeginScaleformMovieMethod(M.movie, 'ADD_TAXI_DESTINATION')
        ScaleformMovieMethodAddParamInt(i - 1)
        ScaleformMovieMethodAddParamInt(sprite)
        ScaleformMovieMethodAddParamInt(r)
        ScaleformMovieMethodAddParamInt(g)
        ScaleformMovieMethodAddParamInt(b)
        -- the name: our shops' blips carry their shop names (GET_SHOP_BLIP_NAME's labels or their own)
        addString('STRING', function() AddTextComponentSubstringBlipName(blip) end)
        addString(GetNameOfZone(v.x, v.y, v.z))
        if PROPERTY_SPRITES[sprite] then
            local name = propertyName(v)
            if name then
                addString('STRTNM1', function()
                    if DoesTextLabelExist(name) then AddTextComponentSubstringTextLabel(name)
                    else AddTextComponentSubstringPlayerName(name) end
                end)
                addString('')
            end
        elseif d.h2 == 0 then
            if d.h1 ~= 0 then
                addString('STRTNM1', function() AddTextComponentSubstringTextLabelHashKey(d.h1) end)
                addString('')
            end
        else
            addString('STRTNM2', function()
                AddTextComponentSubstringTextLabelHashKey(d.h1)
                AddTextComponentSubstringTextLabelHashKey(d.h2)
            end)
        end
        ScaleformMovieMethodAddParamBool(alt)
        EndScaleformMovieMethod()
        if M.selected and M.destBlip == blip then
            M.highlight = i - 1
        elseif M.storedBlip and DoesBlipExist(M.storedBlip) and M.storedBlip == blip then
            M.highlight = i - 1
        end
    end
    if M.selected then
        call('SHOW_TAXI_DESTINATION')
        call('HIGHLIGHT_DESTINATION', M.highlight)
    else
        call('SET_TAXI_PRICE', M.price, alt)
        call('SHOW_TAXI_DESTINATION')
        call('HIGHLIGHT_DESTINATION', M.highlight)
    end
    local h = M.list[M.highlight + 1]
    if h and DoesBlipExist(h.blip) and M.cam and IsCamActive(M.cam) then
        local c = GetBlipCoords(h.blip)
        if c.x ~= 0.0 or c.y ~= 0.0 then LockMinimapPosition(c.x, c.y) end
    end
    M.regenerate = false
    L.bits.populated = true
end

local function regenerate()
    M.regenerate, M.stage, M.timerB = true, 0, GetGameTimer()
end

--- HAS_TAXI_DESTINATION_LIST_CHANGED (6302)
local function listChanged(t)
    if GetGameTimer() - M.timerB > 500 then
        local lang = GetCurrentLanguage()
        if lang ~= M.lang and altLang(lang) ~= altLang(M.lang) then
            M.lang = lang
            regenerate()
        end
        if not M.regenerate then
            local n = activeBlips()
            if n ~= M.storedBlips then
                regenerate()
                M.storedBlips = n
            end
        end
        if not M.regenerate and t.c then
            if not M.waypointIdx then
                local w = GetFirstBlipInfoId(WAYPOINT)
                if DoesBlipExist(w) and #(GetBlipCoords(w) - GetEntityCoords(PlayerPedId())) > 250.0 then
                    regenerate()
                    M.waypointIdx, M.waypointCoords = nil, nil
                end
            else
                local d = M.list[M.waypointIdx]
                if d and DoesBlipExist(d.blip) then
                    if spriteOf(d.blip) == WAYPOINT then
                        if #(GetBlipCoords(d.blip) - M.waypointCoords) > 0.0001 then
                            regenerate()
                            M.waypointIdx, M.waypointCoords = nil, nil
                        end
                    else
                        regenerate()
                        M.waypointIdx, M.waypointCoords = nil, nil
                    end
                else
                    regenerate()
                    M.waypointIdx, M.waypointCoords = nil, nil
                end
            end
        end
        M.timerB = GetGameTimer()
    end
    return M.regenerate
end

-- ---- the camera (RUN_TAXI_INTERIOR_CAM 5590) ---------------------------------------------------------------

local function setMinimapLocking()   -- SET_MINIMAP_LOCKING (1540)
    if L.dest and M.cam and IsCamActive(M.cam) then
        LockMinimapPosition(L.dest.x, L.dest.y)
        LockMinimapAngle(0)
        SetRadarZoom(1400)
    end
end

local function camPositioning(veh)   -- RUN_TAXI_CAM_POSITIONING (5500), SET_CAMERA_ROT_TO_SAME_AS_VEHICLE (2226)
    if M.cam and DoesCamExist(M.cam) and not IsEntityDead(veh) then
        local roll = GetEntityRotation(veh, 2).y
        local a = GetOffsetFromEntityInWorldCoords(veh, Taxi.CAM_LOOK.x, Taxi.CAM_LOOK.y, Taxi.CAM_LOOK.z)
        local b = GetOffsetFromEntityInWorldCoords(veh, Taxi.CAM_OFFSET.x, Taxi.CAM_OFFSET.y, Taxi.CAM_OFFSET.z)
        local d = a - b
        local len = #d
        if len > 0.0 then d = d / len end
        local head
        if d.y ~= 0.0 then head = math.deg(math.atan(d.x, d.y)) else head = d.x < 0.0 and -90.0 or 90.0 end
        head = -head
        if head < 0.0 then head = head + 360.0 end
        local sq = math.sqrt(d.x * d.x + d.y * d.y)
        local pitch
        if sq ~= 0.0 then pitch = math.deg(math.atan(d.z, sq)) else pitch = d.z < 0.0 and -90.0 or 90.0 end
        SetCamRot(M.cam, pitch, roll, head, 2)
        SetCamFov(M.cam, Taxi.CAM_FOV)
        SetCamNearClip(M.cam, 0.01)
    end
    if IsPauseMenuActive() then
        M.pauseCheck = true
    elseif M.pauseCheck then
        setMinimapLocking()
        M.pauseCheck = false
    end
    DontTiltMinimapThisFrame()
    InvalidateVehicleIdleCam()
end

local function interiorCam(t, veh)
    if not IsVehicleDriveable(veh, false) then return end
    if not M.cam then
        if t.s ~= S.ARRIVED then
            M.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
            AttachCamToEntity(M.cam, veh, Taxi.CAM_OFFSET.x, Taxi.CAM_OFFSET.y, Taxi.CAM_OFFSET.z, true)
            camPositioning(veh)
            SetCamControlsMiniMapHeading(M.cam, true)
            RenderScriptCams(true, false, 0, true, false)
            SetParticleFxCamInsideVehicle(true)
            M.refresh, M.firstPerson = true, true
        end
        return
    end
    if M.selected then
        if not M.firstPerson and M.switchToBonnet and not IsCamActive(M.cam) then
            M.storedCamSubMode = GetFollowVehicleCamZoomLevel()
            if M.storedCamSubMode ~= 5 and GetFollowVehicleCamZoomLevel() ~= 4 then SetFollowVehicleCamZoomLevel(4) end
            setMinimapLocking()
            M.firstPerson = true
            SetCamActive(M.cam, true)
            RenderScriptCams(true, false, 0, true, false)
            SetParticleFxCamInsideVehicle(true)
            camPositioning(veh)
            M.refresh, M.switchToBonnet = true, false
        end
        -- Theirs keeps the meter camera while the view is 4 (VEHICLE_ZOOM_LEVEL_BONNET, from before first person
        -- existed; now first person is 4). A change started in first person stores 4, "restores" 4, and the
        -- camera stayed until V (Joe, 2026-12-10). Ours: a stored 4 keeps the camera only while choosing.
        local keep = GetFollowVehicleCamZoomLevel() == 4 and (M.storedCamSubMode ~= 4 or M.selectingAnother)
        if keep and not IsControlJustPressed(2, 23) and t.s ~= S.ARRIVED then
            if IsCamActive(M.cam) then camPositioning(veh) end
        elseif IsCamActive(M.cam) then
            SetCamActive(M.cam, false)
            SetGameplayCamRelativeHeading(0.0)
            SetGameplayCamRelativePitch(0.0, 1.0)
            if M.storedCamSubMode ~= 5 then SetFollowVehicleCamZoomLevel(M.storedCamSubMode) end
            M.switchToBonnet, M.selectingAnother, M.finishedSelecting = false, false, true
            RenderScriptCams(false, false, 0, true, false)
            SetParticleFxCamInsideVehicle(false)
            M.firstPerson = false
            UnlockMinimapPosition()
            UnlockMinimapAngle()
            SetRadarZoom(0)
            M.refresh = true
            call('HIGHLIGHT_DESTINATION', M.highlight)   -- HIGHLIGHT_CHOSEN_DESTINATION
        end
    elseif IsCamActive(M.cam) then
        camPositioning(veh)
    end
end

-- ---- controls (PROCESS_PLAYER_CONTROL_INPUTS 5969) -----------------------------------------------------------

--- CAN_PLAYER_USE_TAXI_CONTROLS (5681)
local function canUseControls()
    if not TX.playerOk() or TX.busyInMenu() or IsWarningMessageActive() then return false end
    if not IsPedSittingInAnyVehicle(PlayerPedId()) or TX.wanted() > 0 then return false end
    if TX.warpInProgress and TX.warpInProgress() then return false end
    return true
end
TX.canUseControls = canUseControls

local function lockOn(idx)
    local d = M.list[idx + 1]
    if d and DoesBlipExist(d.blip) then
        local v = GetBlipCoords(d.blip)
        if v.x ~= 0.0 or v.y ~= 0.0 or v.z ~= 0.0 then LockMinimapPosition(v.x, v.y) end
    end
end

local function nextDestination()       -- NEXT_DESTINATION (5857)
    call('SET_INPUT_EVENT', 8)
    M.highlight = M.highlight - 1
    if M.highlight < 0 then M.highlight = math.max(M.total - 1, 0) end
    lockOn(M.highlight)
end

local function previousDestination()   -- PREVIOUS_DESTINATION (5882)
    call('SET_INPUT_EVENT', 9)
    M.highlight = M.highlight + 1
    if M.highlight > M.total - 1 then M.highlight = 0 end
    lockOn(M.highlight)
end

local function selectStep(step)       -- SELECT_NEXT_DESTINATION / SELECT_PREVIOUS_DESTINATION
    if M.selected then
        if M.selectingAnother then
            step()
        elseif not (M.cam and IsCamActive(M.cam)) then
            M.switchToBonnet, M.refresh = true, true
        else
            step()
        end
        M.selectingAnother, M.finishedSelecting = true, true
    else
        step()
    end
end

local function tryingToChange()      -- IS_PLAYER_TRYING_TO_CHANGE_MP_TAXI_DESTINATION
    if M.cam and IsCamActive(M.cam) then return true end
    return M.selectingAnother or not M.finishedSelecting
end

local function restoreZoom()
    if M.storedCamSubMode ~= 5 then SetFollowVehicleCamZoomLevel(M.storedCamSubMode) end
end

local function chooseHighlighted()
    local d = M.list[M.highlight + 1]
    local c = GetBlipCoords(d.blip)
    M.destBlip = d.blip
    L.dest = c
    TX.set('dest', { x = c.x, y = c.y, z = c.z, h = 0.0 }, tostring(d.blip))
    return c
end

local function controls(i, t)
    if canUseControls() then
        if not M.regenerate then
            local lx = math.floor(GetControlNormal(2, 218) * 127)
            if IsUsingKeyboard(2) then
                SetInputExclusive(2, 241)
                SetInputExclusive(2, 242)
                SetInputExclusive(2, 180)
                SetInputExclusive(2, 181)
            end
            if lx > Taxi.STICK_DEAD_ZONE or IsDisabledControlJustPressed(2, 180) then
                if not M.stickUp then
                    selectStep(nextDestination)
                    M.timerA, M.stickUp = GetGameTimer(), true
                end
            else
                M.stickUp = false
            end
            if lx < -Taxi.STICK_DEAD_ZONE or IsControlJustPressed(2, 181) then
                if not M.stickDown then
                    selectStep(previousDestination)
                    M.timerA, M.stickDown = GetGameTimer(), true
                end
            else
                M.stickDown = false
            end
        end
        if not M.selected then
            if M.total > 0 then
                SetCinematicButtonActive(true)
                if not M.regenerate and IsControlJustPressed(0, 176) then
                    local d = M.list[M.highlight + 1]
                    if d and DoesBlipExist(d.blip) then
                        M.switchToBonnet = false
                        chooseHighlighted()
                        TriggerServerEvent('pd_taxi:server:fareStart', i)
                        M.selected = true
                        restoreZoom()
                        M.switchToBonnet, M.selectingAnother, M.finishedSelecting, M.refresh = false, false, true, true
                        TX.say(i, 'BEGIN_JOURNEY_1')
                        L.bits.stop = nil
                        TX.set('stop', false)
                    end
                end
            end
            if not L.bits.whereTo and not M.selected then
                M.refresh = true
                TX.say(i, 'WHERE_TO')
                L.bits.whereTo = true
            end
        else
            SetCinematicButtonActive(false)
            if not L.bits.stop and t.s == S.DRIVING_TO_DESTINATION then
                if IsControlJustPressed(0, 177) then
                    L.bits.stop, L.bits.start, M.refresh = true, nil, true
                    TX.set('stop', true)
                    TX.set('start', false)
                    TX.say(i, 'STOP_REQUEST')
                end
            elseif not L.bits.start and t.s == S.STOP_BY_REQUEST then
                if IsControlJustPressed(0, 177) then
                    L.bits.start, L.bits.stop, M.refresh = true, nil, true
                    TX.set('start', true)
                    TX.set('stop', false)
                    TX.say(i, 'START_REQUEST')
                end
            end
            if not t.u and not L.bits.hurry and t.s == S.DRIVING_TO_DESTINATION and not L.bits.stop then
                DisableControlAction(0, 99, true)
                DisableControlAction(0, 100, true)
                if IsControlJustPressed(0, 179) then
                    TX.say(i, 'STEP_ON_IT_1')
                    TX.clearDriverTasks(TX.driver(t))
                    M.refresh = true
                    L.bits.hurry = true
                    TX.set('hurry', true)
                end
            end
            if TX.warpControls then TX.warpControls(i, t) end
            if M.selectingAnother then
                if tryingToChange() and not M.regenerate and IsControlJustPressed(0, 176) then
                    local d = M.list[M.highlight + 1]
                    if d and DoesBlipExist(d.blip) then
                        TX.say(i, 'CHANGE_DEST_1')
                        restoreZoom()
                        M.switchToBonnet, M.selectingAnother, M.finishedSelecting = false, false, true
                        chooseHighlighted()
                        L.bits.stop = nil
                        TX.set('stop', false)
                        TX.clearDriverTasks(TX.driver(t))
                        M.timerA, M.refresh = GetGameTimer(), true
                    end
                end
                if GetGameTimer() - M.timerA > Taxi.TAXI_SELECT_TIME then
                    restoreZoom()
                    M.switchToBonnet, M.selectingAnother, M.finishedSelecting = false, false, true
                end
            elseif not M.finishedSelecting and GetGameTimer() - M.timerA > 0 then
                restoreZoom()
                M.selectingAnother, M.switchToBonnet, M.finishedSelecting = false, false, true
            end
        end
    else
        SetCinematicButtonActive(true)
    end
    -- the meter's screen, drawn by the payer's game only
    if M.rt then
        SetTextRenderId(M.rt)
        SetScriptGfxDrawOrder(4)
        SetScriptGfxDrawBehindPausemenu(true)
        if IsVehicleDriveable(TX.veh(t), false) then
            DrawScaleformMovie(M.movie, Taxi.SCALE.x, Taxi.SCALE.y, Taxi.SCALE.w, Taxi.SCALE.h, 0, 0, 0, 255, 0)
        end
        SetTextRenderId(GetDefaultScriptRendertargetRenderId())
    end
end

-- ---- PROCESS_IN_CHARGE_OF_TAXI (7256) -----------------------------------------------------------------------

function TX.inCharge(i, t)
    if t.c == TX.me then
        local veh, drv = TX.veh(t), TX.driver(t)
        if veh ~= 0 and drv ~= 0 then
            if NetworkHasControlOfEntity(veh) and NetworkHasControlOfEntity(drv) then
                SetNetworkIdCanMigrate(VehToNet(veh), false)
                SetNetworkIdCanMigrate(PedToNet(drv), false)
                if L.bits.populated then
                    interiorCam(t, veh)
                    controls(i, t)
                end
                if listChanged(t) then
                    populate()
                    M.refresh = true
                end
            else
                if NetworkHasControlOfEntity(veh) then SetNetworkIdCanMigrate(VehToNet(veh), false)
                else NetworkRequestControlOfEntity(veh) end
                if NetworkHasControlOfEntity(drv) then SetNetworkIdCanMigrate(PedToNet(drv), false)
                else NetworkRequestControlOfEntity(drv) end
            end
        end
    else
        SetCinematicButtonActive(true)
        if M.cam then TX.destroyCam() end
    end
end

-- ---- PROCESS_INSTRUCTIONAL_BUTTONS (5748) -------------------------------------------------------------------

function TX.buttons(i, t)
    if not canUseControls() then
        if M.buttonsMovie then SetScaleformMovieAsNoLongerNeeded(M.buttonsMovie) end
        M.buttonsMovie, M.refresh = nil, true
        return
    end
    if not M.buttonsMovie then
        M.buttonsMovie = RequestScaleformMovie('instructional_buttons')
        return
    end
    if not HasScaleformMovieLoaded(M.buttonsMovie) then return end
    local mine = t.c == TX.me
    if mine then
        local sp = GetControlInstructionalButton(2, 218, true)
        if sp ~= M.southpaw then M.southpaw, M.refresh = sp, true end
    end
    local keyboard = IsUsingKeyboard(2)
    if keyboard ~= M.keyboard then M.keyboard, M.refresh = keyboard, true end   -- HAVE_CONTROLS_CHANGED
    if M.refresh then
        local rows = { { GetControlInstructionalButton(0, 75, true), 'TXM_EXIT' } }
        if mine and t.s ~= S.ARRIVED then
            local driving, stopped = t.s == S.DRIVING_TO_DESTINATION, t.s == S.STOP_BY_REQUEST
            local hl = M.list[M.highlight + 1]
            if (M.firstPerson or M.selected) and M.total > 1 then
                rows[#rows + 1] = { GetControlInstructionalButton(2, 218, true), 'TXM_CDES' }
            end
            if not M.selected and not (hl and hl.blip == M.destBlip) then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 176, true), 'TXM_SLCT' }
            end
            if M.selected and driving and not L.bits.stop then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 177, true), 'TXM_STOP' }
            end
            if M.selected and driving and M.selectingAnother then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 176, true), 'TXM_SLCT' }
            end
            if M.selected and driving and TX.warpButton then
                local price = TX.warpButton(i, t)
                if price then rows[#rows + 1] = { GetControlInstructionalButton(0, 176, true), 'TXS_IB_SKIP', price } end
            end
            if M.selected and driving and not t.u and not L.bits.hurry then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 179, true), 'TXM_HURY' }
            end
            if M.selected and stopped and not L.bits.start then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 177, true), 'TXM_STRT' }
            end
            if M.selected and stopped and M.selectingAnother then
                rows[#rows + 1] = { GetControlInstructionalButton(0, 176, true), 'TXM_SLCT' }
            end
        end
        if IsUsingKeyboard(2) then rows[#rows + 1] = { GetControlInstructionalButton(2, 199, true), 'SPEC_PAUSE' } end
        local mv = M.buttonsMovie
        BeginScaleformMovieMethod(mv, 'CLEAR_ALL') EndScaleformMovieMethod()
        if keyboard then
            BeginScaleformMovieMethod(mv, 'TOGGLE_MOUSE_BUTTONS') ScaleformMovieMethodAddParamBool(true) EndScaleformMovieMethod()
        end
        for n, r in ipairs(rows) do
            BeginScaleformMovieMethod(mv, 'SET_DATA_SLOT')
            ScaleformMovieMethodAddParamInt(n - 1)
            ScaleformMovieMethodAddParamPlayerNameString(r[1])
            if r[3] then   -- ADD_SCALEFORM_INSTRUCTIONAL_INPUT_WITH_INT (TXS_IB_SKIP: warp.lua adds its text)
                BeginTextCommandScaleformString(r[2])
                AddTextComponentInteger(r[3])
            else
                BeginTextCommandScaleformString(r[2])
            end
            EndTextCommandScaleformString()
            if keyboard then
                ScaleformMovieMethodAddParamBool(false)
                ScaleformMovieMethodAddParamInt(r[4] or 361)   -- MAX_INPUTS: not clickable
            end
            EndScaleformMovieMethod()
        end
        BeginScaleformMovieMethod(mv, 'SET_MAX_WIDTH') ScaleformMovieMethodAddParamFloat(1.0) EndScaleformMovieMethod()
        BeginScaleformMovieMethod(mv, 'DRAW_INSTRUCTIONAL_BUTTONS') ScaleformMovieMethodAddParamInt(0) EndScaleformMovieMethod()
        M.refresh = false
    end
    SetTextRenderId(GetDefaultScriptRendertargetRenderId())
    SetScriptGfxDrawBehindPausemenu(false)
    DrawScaleformMovieFullscreen(M.buttonsMovie, 255, 255, 255, 200, 0)
    -- HIDE_ALL_BOTTOM_RIGHT_HUD
    HideHudComponentThisFrame(6)
    HideHudComponentThisFrame(7)
    HideHudComponentThisFrame(8)
    HideHudComponentThisFrame(9)
end

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if M.buttonsMovie then SetScaleformMovieAsNoLongerNeeded(M.buttonsMovie) end
    if M.movie then SetScaleformMovieAsNoLongerNeeded(M.movie) end
end)
