-- No hunger, thirst or stress. qbx_core's decay rates are 0, but food, drink and values saved before
-- this can still write these player state bags. Whatever writes them, put them straight back: full,
-- full, calm. That also keeps qbx_core's starvation damage (health taken at 0) from ever running.

local PINNED = { hunger = 100, thirst = 100, stress = 0 }

local function pin(src, key)
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return end
    -- SetMetaData sets the state bag and the saved metadata together
    player.Functions.SetMetaData(key, PINNED[key])
end

for key, value in pairs(PINNED) do
    ---@diagnostic disable-next-line: param-type-mismatch
    AddStateBagChangeHandler(key, nil, function(bagName, _, newValue)
        if newValue == nil or newValue == value then return end
        local src = GetPlayerFromStateBagName(bagName)
        if not src or src == 0 then return end
        -- not from inside the handler: the new value is only applied after it returns
        SetTimeout(0, function() pin(src, key) end)
    end)
end

-- At login qbx_core sets the bags before there is a player to write to, so the handler above comes too early.
RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    for key in pairs(PINNED) do pin(src, key) end
end)

-- players already in when pd_core (re)starts
CreateThread(function()
    for _, player in pairs(exports.qbx_core:GetQBPlayers()) do
        for key in pairs(PINNED) do pin(player.PlayerData.source, key) end
    end
end)
