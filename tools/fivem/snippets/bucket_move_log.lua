-- DEV: the go/no-go test for keeping the real car through a drive-in (ROADMAP section 3, 2026-12-07). Logs, every
-- frame for SECS seconds, what this game has of the car the player sits in while the server moves it and the player
-- into another routing bucket (snippets/bucket_move.lua): the handle (and whether it still exists), its network id,
-- the car the player is in now, the position, the damage-decal flag, and every 500 ms pd_property's dent reading.
-- A line is kept when anything but the time changed, plus the dent samples. Start it, run the move, then read it:
--   python tools/fivem/devexec.py "SECS=12 FREEZE=true" --file tools/fivem/snippets/bucket_move_log.lua
--   python tools/fivem/devexec.py --target server --file tools/fivem/snippets/bucket_move.lua
--   python tools/fivem/devexec.py "return PD_BUCKET_LOG"
local SECS, FREEZE = SECS or 12, FREEZE
_G.SECS, _G.FREEZE = nil, nil
local DECALS = 0xD37B43EB5FB2E301      -- GET_DOES_VEHICLE_HAVE_DAMAGE_DECALS
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
if veh == 0 then return 'not in a car' end
if FREEZE then FreezeEntityPosition(veh, true) end
local function dents(v)
    local ok, r = pcall(function() return exports.pd_property:devDamage('read', VehToNet(v)) end)
    if not ok or type(r) ~= 'table' then return tostring(r) end
    local d = r.dents or (r.read and r.read.dents) or r
    local n, sum = 0, 0
    if type(d) == 'table' then
        for _, p in pairs(d) do
            n = n + 1
            local depth = type(p) == 'table' and (p[4] or p.d or p.depth) or 0
            sum = sum + (tonumber(depth) or 0)
        end
    end
    return { n = n, sum = sum }
end
local log = { start = { handle = veh, net = VehToNet(veh), dents = dents(veh), decals = Citizen.InvokeNative(DECALS, veh) } }
PD_BUCKET_LOG = log
CreateThread(function()
    local t0, last, nextRead = GetGameTimer(), nil, 0
    local frames = 0
    while GetGameTimer() - t0 < SECS * 1000 do
        frames = frames + 1
        local now = GetGameTimer() - t0
        local exists = DoesEntityExist(veh)
        local cur = GetVehiclePedIsIn(PlayerPedId(), false)
        local row = {
            exists = exists,
            net = exists and NetworkGetEntityIsNetworked(veh) and VehToNet(veh) or false,
            inCar = cur,
            decals = exists and (Citizen.InvokeNative(DECALS, veh) and true or false) or nil,
            curDecals = cur ~= 0 and (Citizen.InvokeNative(DECALS, cur) and true or false) or nil,
            frozen = exists and IsEntityPositionFrozen(veh) or nil,
            alpha = exists and GetEntityAlpha(veh) or nil,
        }
        local key = json.encode(row)
        local p = exists and GetEntityCoords(veh) or GetEntityCoords(PlayerPedId())
        if key ~= last then
            row.t, row.frame = now, frames
            row.pos = { math.floor(p.x * 10) / 10, math.floor(p.y * 10) / 10, math.floor(p.z * 10) / 10 }
            log[#log + 1] = row
            last = key
        end
        if now >= nextRead then
            nextRead = now + 500
            local target = exists and veh or cur
            if target ~= 0 then log[#log + 1] = { t = now, dents = dents(target), of = target == veh and 'old' or 'cur' } end
        end
        Wait(0)
    end
    log.done = true
    log.frames = frames
end)
return log.start
