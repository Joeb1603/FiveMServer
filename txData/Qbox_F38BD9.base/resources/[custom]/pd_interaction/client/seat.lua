-- Ours, not GTA Online's: the "Driver Seat" row. qbx_noshuff (qbx_smallresources) switches off GTA's own slide
-- from the passenger seat to the empty driver seat (ped config flag 184) on every seat change. With this on,
-- getting in on the passenger side of a car with nobody driving moves the player over, as GTA does by itself.
-- Only right after getting in, so moving to the passenger seat on purpose (O) stays put.
-- Kept per player on this machine (resource KVP).

Seat = {}

local KVP = 'driverSeat'
local DRIVER, FRONT_PASSENGER = -1, 0
local TASK_SHUFFLE = 165 -- CTaskInVehicleSeatShuffle

local enabled = GetResourceKvpInt(KVP) == 1

function Seat.enabled() return enabled end

function Seat.set(on)
    enabled = on and true or false
    SetResourceKvpInt(KVP, enabled and 1 or 0)
end

local function cuffed()
    local data = QBX and QBX.PlayerData
    return data and data.metadata and data.metadata.ishandcuffed
end

local function moveOver(veh)
    local ped = cache.ped
    -- the seat is set while the ped is still climbing in: wait until it sits
    local t = GetGameTimer() + 4000
    while IsPedGettingIntoAVehicle(ped) and GetGameTimer() < t do Wait(50) end
    Wait(100)
    if not enabled or GetVehiclePedIsIn(ped, false) ~= veh then return end
    if GetPedInVehicleSeat(veh, FRONT_PASSENGER) ~= ped or not IsVehicleSeatFree(veh, DRIVER) then return end
    if cuffed() or LocalPlayer.state.invBusy or GetIsTaskActive(ped, TASK_SHUFFLE) then return end
    TaskShuffleToNextVehicleSeat(ped, veh)
end

lib.onCache('seat', function(seat, old)
    if not enabled or seat ~= FRONT_PASSENGER or (old ~= nil and old ~= false) then return end
    local veh = cache.vehicle or GetVehiclePedIsIn(cache.ped, false)
    if not veh or veh == 0 or IsThisModelABike(GetEntityModel(veh)) then return end
    CreateThread(function() moveOver(veh) end)
end)
