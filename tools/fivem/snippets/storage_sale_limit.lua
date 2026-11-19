-- Server: makes a throwaway stored car (no website price) for the first player, or cleans up. Set the globals first
-- (STEP='make' MODEL='blista' | STEP='clock' AT=<os.time or 0> | STEP='drop' ID=<vehicle id>), then run this file.
local src = tonumber(GetPlayers()[1])
local player = exports.qbx_core:GetPlayer(src)
local cid = player.PlayerData.citizenid
local out
if STEP == 'make' then
    local id = exports.qbx_vehicles:CreatePlayerVehicle({ model = MODEL or 'blista', citizenid = cid, garage = 'pd_property', props = {} })
    exports.oxmysql:query_async('INSERT INTO pd_property_vehicles (vehicle_id, citizenid, display, flags) VALUES (?, ?, NULL, 0)', { id, cid })
    out = { id = id }
elseif STEP == 'clock' then
    local before = player.PlayerData.metadata.pd_last_car_sale
    player.Functions.SetMetaData('pd_last_car_sale', AT or 0)
    out = { before = before, now = os.time() }
elseif STEP == 'drop' then
    out = { deleted = exports.oxmysql:update_async('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { ID, cid }) }
end
STEP, MODEL, AT, ID = nil, nil, nil, nil
return out
