-- Repairs the saved look once after loading in. Looks saved before the layering rules existed (the
-- character creator's suit, old clothing stores) can have the wrong arms or nothing under an open
-- jacket, which shows as a hollow chest. The menu's resolver (C#, Look.Normalized) puts that right:
-- it only touches tops the shops sell, clashing accessories, and boots against trousers.
--
-- It must never save anything but the player's own saved look plus the repair, so it waits until the
-- ped is wearing exactly what the server has saved (illenium-appearance dresses the ped a moment
-- after loading in, and a job uniform put on top makes the ped differ: then nothing is touched).

local MALE, FEMALE = joaat('mp_m_freemode_01'), joaat('mp_f_freemode_01')
local SETTLE_MS, GIVE_UP_MS = 3000, 15000
local COMPONENTS = { 3, 4, 6, 7, 8, 10, 11 }

local function wearsSavedLook(ped, saved)
    if type(saved) ~= 'table' or type(saved.components) ~= 'table' then return false end
    local want = {}
    for _, c in ipairs(saved.components) do want[c.component_id] = c end
    for _, id in ipairs(COMPONENTS) do
        local c = want[id]
        if not c or GetPedDrawableVariation(ped, id) ~= c.drawable or GetPedTextureVariation(ped, id) ~= c.texture then
            return false
        end
    end
    return true
end

local function repair()
    Wait(SETTLE_MS)
    local saved = lib.callback.await('illenium-appearance:server:getAppearance', false)
    local deadline = GetGameTimer() + GIVE_UP_MS
    while not wearsSavedLook(cache.ped, saved) do
        if GetGameTimer() > deadline then return end
        Wait(500)
    end
    if Clothing.inSession() then return end
    local model = GetEntityModel(cache.ped)
    local sex = model == MALE and 'm' or model == FEMALE and 'f' or nil
    if sex then TriggerEvent('pd_clothing:cs:fix', sex, GetGameBuildNumber()) end
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function() CreateThread(repair) end)

-- The menu changed the ped: save it, and say what came off (if anything did).
AddEventHandler('pd_clothing:lua:fixed', function(lost)
    if Clothing.inSession() then return end
    local appearance = exports['illenium-appearance']:getPedAppearance(cache.ped)
    TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
    if type(lost) == 'string' and lost ~= '' then
        lib.notify({ title = 'Clothes', description = ('Your %s came off: it does not go with the rest of your outfit.'):format(lost) })
    end
end)

-- Dev/testing: run the repair check now.
AddEventHandler('pd_clothing:client:devFix', function() CreateThread(repair) end)
