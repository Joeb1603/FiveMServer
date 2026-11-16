-- DEV (server): give the first player's character a saved car for pd_carmod tests, unless one with that plate
-- exists. Prefix MODEL='chino' PLATE='PDBENNY1'. Then spawn it at a shop with
--   python tools/carmod/menu.py car <shop> <model> <PLATE>
-- (the shop finds the record by plate, so it counts as the character's own car).
local src = tonumber(GetPlayers()[1])
if not src then return { error = 'nobody on' } end
local player = exports.qbx_core:GetPlayer(src)
if not player then return { error = 'no character loaded' } end
local model, plate = MODEL or 'chino', PLATE or 'PDBENNY1'
local existing = exports.qbx_vehicles:GetVehicleIdByPlate(plate)
if existing then return { id = existing, existed = true } end
local id, err = exports.qbx_vehicles:CreatePlayerVehicle({ model = model, citizenid = player.PlayerData.citizenid,
    props = { plate = plate } })
return { id = id, err = err and err.code, citizenid = player.PlayerData.citizenid }
