-- DEV: a grid of local test peds for the automatic see-through check (tools/clothing/holes.py).
-- COLS outfits per photo: the top row faces the camera, the bottom row shows the same outfits from
-- behind. The peds float, frozen in a bind pose (arms away from the body), high above the sea with a
-- flat magenta wall behind them, so any part of the body that is missing shows up as magenta.
-- Each ped also has a green "core" standing inside its torso (flat, facing the camera, a little
-- smaller than the body): a complete body hides it, so green in a photo means you can see INTO the
-- ped there (a hollow chest or neck under an open jacket, say).
--   GRID_CMD = 'setup'   GRID_SEX = 'm'|'f'
--   GRID_CMD = 'core'    GRID_CORE = { {z0, z1, half0, half1, back}, ... }  slabs of the core: metres
--                        above the feet, half-widths, and metres behind the ped's middle
--   GRID_CMD = 'dress'   GRID_OUTFITS = { { {'c', slot, d, t}, {'p', slot, d, t}, ... }, ... }  (up to COLS)
--                        GRID_VIEW = 'body' | 'upper' | 'lower'
--   GRID_CMD = 'teardown'
local ORIGIN = vec3(-3200.0, -3400.0, 900.0)
local COLS, ROWS = 4, 2
local DX, DZ = 1.95, 2.25
local VIEWS = { -- camera distance, vertical centre offset (per row height), fov
    body = { 8.9, 0.0, 30.0 },
}
local G = GRID or {}
GRID = G

local function loadModel(model)
    RequestModel(model)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
end

local function pedPos(col, row)
    -- the camera looks south, so +x is on the left of the photo: column 1 goes on the left
    return vec3(ORIGIN.x - (col - (COLS + 1) / 2) * DX, ORIGIN.y, ORIGIN.z + (row - (ROWS + 1) / 2) * DZ)
end

-- Everything is seen from one point, so a ped at the side of the grid would be seen slightly from
-- the side: each one is turned to face the camera squarely (or squarely away from it).
local CAM = vec3(ORIGIN.x, ORIGIN.y + VIEWS.body[1], ORIGIN.z + 0.98)

local function towardsCamera(p)
    local dx, dy = CAM.x - p.x, CAM.y - p.y
    local length = math.sqrt(dx * dx + dy * dy)
    return dx / length, dy / length
end

local function drawCore()
    for _, info in ipairs(G.info or {}) do
        -- (fx, fy) points from the ped at the camera; the core is a sheet across that direction
        local rx, ry = info.fy, -info.fx
        for _, slab in ipairs(G.core) do
            local back = (slab[5] or 0.0) * info.sign   -- each slab at the depth of the body's middle there
            local cx, cy = info.x - info.fx * back, info.y - info.fy * back
            local z0, z1, h0, h1 = info.z + slab[1], info.z + slab[2], slab[3], slab[4]
            local ax, ay, bx, by = cx - rx * h0, cy - ry * h0, cx + rx * h0, cy + ry * h0
            local dx, dy, ex, ey = cx - rx * h1, cy - ry * h1, cx + rx * h1, cy + ry * h1
            DrawPoly(ax, ay, z0, bx, by, z0, ex, ey, z1, 0, 255, 0, 255)
            DrawPoly(ax, ay, z0, ex, ey, z1, dx, dy, z1, 0, 255, 0, 255)
            DrawPoly(ex, ey, z1, bx, by, z0, ax, ay, z0, 0, 255, 0, 255)
            DrawPoly(dx, dy, z1, ex, ey, z1, ax, ay, z0, 0, 255, 0, 255)
        end
    end
end

local function bindPose(ped)
    RequestAnimDict('mp_sleep')
    local deadline = GetGameTimer() + 3000
    while not HasAnimDictLoaded('mp_sleep') and GetGameTimer() < deadline do Wait(0) end
    TaskPlayAnim(ped, 'mp_sleep', 'bind_pose_180', 1000.0, 1000.0, -1, 1, 0.0, false, false, false)
end

if GRID_CMD == 'setup' then
    for _, ped in ipairs(G.peds or {}) do if DoesEntityExist(ped) then DeleteEntity(ped) end end
    G.peds, G.info, G.core = {}, {}, nil
    local me = PlayerPedId()
    FreezeEntityPosition(me, true)
    SetEntityCoords(me, ORIGIN.x, ORIGIN.y + 30.0, ORIGIN.z, false, false, false, false)
    SetEntityInvincible(me, true)
    SetOverrideWeather('EXTRASUNNY')   -- before the peds exist, so they are never rained on
    SetRainLevel(0.0)
    local model = GRID_SEX == 'f' and joaat('mp_f_freemode_01') or joaat('mp_m_freemode_01')
    loadModel(model)
    for row = 1, ROWS do
        for col = 1, COLS do
            local p = pedPos(col, row)
            -- top row (row 2) faces the camera; bottom row faces away from it
            local fx, fy = towardsCamera(p)
            local heading = GetHeadingFromVector_2d(fx, fy) + (row == 2 and 0.0 or 180.0)
            local ped = CreatePed(4, model, p.x, p.y, p.z, heading % 360.0, false, false)
            -- sign: which way "behind the ped's middle" is, seen from the camera
            G.info[(row - 1) * COLS + col] = { x = p.x, y = p.y, z = p.z, fx = fx, fy = fy, sign = row == 2 and 1.0 or -1.0 }
            SetEntityInvincible(ped, true)
            FreezeEntityPosition(ped, true)
            SetEntityCollision(ped, false, false)
            SetBlockingOfNonTemporaryEvents(ped, true)
            SetPedHeadBlendData(ped, 0, 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, false)
            SetPedDefaultComponentVariation(ped)
            ClearAllPedProps(ped)
            SetPedCanHeadIk(ped, false)       -- no looking around: every photo must match the last
            SetPedCanPlayAmbientAnims(ped, false)
            G.peds[(row - 1) * COLS + col] = ped
        end
    end
    SetModelAsNoLongerNeeded(model)
    Wait(300)
    for _, ped in ipairs(G.peds) do
        FinalizeHeadBlend(ped)
        bindPose(ped)
    end
    Wait(600)
    for _, ped in ipairs(G.peds) do
        SetEntityAnimCurrentTime(ped, 'mp_sleep', 'bind_pose_180', 0.0)
        SetEntityAnimSpeed(ped, 'mp_sleep', 'bind_pose_180', 0.0)
    end
    G.sex = GRID_SEX
    if not G.cam then G.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
    local v = VIEWS.body
    -- CreatePed puts a ped's feet at z, so the grid's middle is about a metre above ORIGIN.z
    SetCamCoord(G.cam, CAM.x, CAM.y, CAM.z)
    PointCamAtCoord(G.cam, ORIGIN.x, ORIGIN.y, ORIGIN.z + 0.98)
    SetCamFov(G.cam, v[3])
    SetCamActive(G.cam, true)
    RenderScriptCams(true, false, 0, true, false)
    local y = ORIGIN.y - 1.1
    G.wall = { vec3(ORIGIN.x - 12.0, y, ORIGIN.z + 8.0), vec3(ORIGIN.x + 12.0, y, ORIGIN.z + 8.0),
               vec3(ORIGIN.x + 12.0, y, ORIGIN.z - 8.0), vec3(ORIGIN.x - 12.0, y, ORIGIN.z - 8.0) }
    G.active = true
    SetOverrideWeather('EXTRASUNNY')   -- local to this client; the weather resource carries on underneath
    -- A fresh per-frame thread for every setup, so it always runs this version of the snippet (the
    -- one from an earlier setup notices the new number and stops).
    G.generation = (G.generation or 0) + 1
    local generation = G.generation
    do
        CreateThread(function()
            while G.generation == generation do
                if G.active then
                    HideHudAndRadarThisFrame()
                    ThefeedHideThisFrame()   -- notifications above the minimap would land in a photo
                    SetEntityLocallyInvisible(PlayerPedId())
                    NetworkOverrideClockTime(12, 0, 0)
                    -- No rain and no wind: rain draws pale streaks over the peds (not over the wall,
                    -- which is drawn after it), and wind keeps loose cloth moving between photos.
                    SetRainLevel(0.0)
                    SetWindSpeed(0.0)
                    local w = G.wall
                    DrawPoly(w[1].x, w[1].y, w[1].z, w[2].x, w[2].y, w[2].z, w[3].x, w[3].y, w[3].z, 255, 0, 255, 255)
                    DrawPoly(w[1].x, w[1].y, w[1].z, w[3].x, w[3].y, w[3].z, w[4].x, w[4].y, w[4].z, 255, 0, 255, 255)
                    DrawPoly(w[3].x, w[3].y, w[3].z, w[2].x, w[2].y, w[2].z, w[1].x, w[1].y, w[1].z, 255, 0, 255, 255)
                    DrawPoly(w[4].x, w[4].y, w[4].z, w[3].x, w[3].y, w[3].z, w[1].x, w[1].y, w[1].z, 255, 0, 255, 255)
                    if G.core then drawCore() end
                    Wait(0)
                else
                    Wait(500)
                end
            end
        end)
    end
    Wait(800)
    return { peds = #G.peds, sex = G.sex }
end

if GRID_CMD == 'core' then
    G.core = GRID_CORE
    Wait(100)
    return G.core and #G.core or 0
end

if GRID_CMD == 'dress' then
    if not G.active or not G.peds or #G.peds == 0 then return 'run setup first' end
    local none_under = G.sex == 'f' and 14 or 15
    local changed = false
    for col = 1, COLS do
        -- Everything not named is the default (0), and only what differs from what the ped has on
        -- is set: putting a drawable on again makes the game stream it afresh, and for a few
        -- frames a freshly streamed part can draw long stray strips, which spoil a photo.
        local want, props = {}, {}
        for slot = 1, 11 do want[slot] = { 0, 0 } end
        want[8] = { none_under, 0 }
        for _, part in ipairs((GRID_OUTFITS or {})[col] or {}) do
            if part[1] == 'p' then props[part[2]] = { part[3], part[4] } else want[part[2]] = { part[3], part[4] } end
        end
        for row = 1, ROWS do
            local ped = G.peds[(row - 1) * COLS + col]
            for slot, v in pairs(want) do
                if GRID_RESET or GetPedDrawableVariation(ped, slot) ~= v[1] or GetPedTextureVariation(ped, slot) ~= v[2] then
                    SetPedComponentVariation(ped, slot, v[1], v[2], 0)
                    -- an item the game refuses leaves the old one on: nothing there instead
                    if GetPedDrawableVariation(ped, slot) ~= v[1] then SetPedComponentVariation(ped, slot, 0, 0, 0) end
                    changed = true
                end
            end
            ClearPedWetness(ped)   -- wet cloth is darker, and dries between photos
            for _, slot in ipairs({ 0, 1, 2, 6, 7 }) do
                local p = props[slot]
                if p then
                    if GetPedPropIndex(ped, slot) ~= p[1] or GetPedPropTextureIndex(ped, slot) ~= p[2] then
                        SetPedPropIndex(ped, slot, p[1], p[2], true)
                        changed = true
                    end
                elseif GetPedPropIndex(ped, slot) ~= -1 then
                    ClearPedProp(ped, slot)
                    changed = true
                end
            end
        end
    end
    if not changed then return 'dressed' end
    local deadline = GetGameTimer() + 6000
    local function streamed()
        for _, ped in ipairs(G.peds) do
            if not HaveAllStreamingRequestsCompleted(ped) then return false end
        end
        return true
    end
    -- A newly set drawable is only requested a frame or two later, so "nothing streaming" has to hold
    -- for a while before the peds can be trusted to be fully dressed.
    Wait(100)
    local calm = 0
    while calm < 12 and GetGameTimer() < deadline do
        calm = streamed() and calm + 1 or 0
        Wait(0)
    end
    if GRID_PIN then -- hold cloth still instead of letting it settle (SET_PED_CLOTH_PIN_FRAMES)
        for _, ped in ipairs(G.peds) do Citizen.InvokeNative(0x78C4E9961DB3EB5B, ped, 1) end
    end
    Wait(GRID_SETTLE or 150)
    return 'dressed'
end

if GRID_CMD == 'teardown' then
    G.active = false
    ClearOverrideWeather()
    SetRainLevel(-1.0)   -- back to whatever the weather gives
    for _, ped in ipairs(G.peds or {}) do if DoesEntityExist(ped) then DeleteEntity(ped) end end
    G.peds = {}
    if G.cam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(G.cam, false)
        G.cam = nil
    end
    local me = PlayerPedId()
    SetEntityCoords(me, 441.79, -982.07, 30.69, false, false, false, false)
    local deadline = GetGameTimer() + 8000
    while not HasCollisionLoadedAroundEntity(me) and GetGameTimer() < deadline do Wait(0) end
    FreezeEntityPosition(me, false)
    SetEntityInvincible(me, false)
    return 'torn down'
end
return 'unknown GRID_CMD'
