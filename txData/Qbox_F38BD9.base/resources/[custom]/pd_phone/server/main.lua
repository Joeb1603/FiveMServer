-- pd_phone server: the phone's settings, kept per character in qbx metadata `pd_phone` (Online keeps them in
-- the MP_STAT_FM_CELLPHONE_* stats). A value is only taken when it is one of the options their settings list
-- offers for that row (data/phone.json, the same file the client shows).

local data = json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/phone.json') or '{}') or {}
local settings = data.settings or { rows = {}, stats = {}, defaults = {} }

-- key ("theme", "wallpaper"...) -> the option indexes their list offers
local allowed = {}
for setting, key in pairs(settings.stats) do
    local row = settings.rows[setting]
    allowed[key] = {}
    for _, o in ipairs(row and row.options or {}) do
        if o.available then allowed[key][o.index] = true end
    end
end

local function current(src)
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return nil end
    local saved = player.PlayerData.metadata.pd_phone
    local out = {}
    for key, default in pairs(settings.defaults) do
        out[key] = type(saved) == 'table' and saved[key] ~= nil and saved[key] or default
    end
    return out
end

lib.callback.register('pd_phone:settings', function(source)
    return current(source)
end)

local lastWrite = {}

RegisterNetEvent('pd_phone:server:setting', function(key, value)
    local src = source
    if type(key) ~= 'string' or type(value) ~= 'number' or value ~= math.floor(value) then return end
    if not allowed[key] or not allowed[key][value] then return end
    local now = GetGameTimer()
    if lastWrite[src] and now - lastWrite[src] < 150 then return end
    lastWrite[src] = now
    local values = current(src)
    if not values then return end
    values[key] = value
    exports.qbx_core:SetMetadata(src, 'pd_phone', values)
end)

AddEventHandler('playerDropped', function()
    lastWrite[source] = nil
end)
