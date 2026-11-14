-- Hats after a haircut, as Rockstar's barber does it (RESTORE_HEAD_PROP in hairdo_shop_core.sch): when
-- you leave the chair, the hat you came in with only goes back on if their hat-and-hair check
-- (DO_HAT_AND_HAIR_CHECK_MP) lets it sit over the new hairstyle. Their clothes shop doesn't keep hats
-- off hairstyles (only old helmets off braids); the barber is where that rule lives.
--
-- The barber here is illenium-appearance's (its menu is NUI). The table of hats per hairstyle is the
-- `bhat` rows of data/rules_<sex>.tsv (tools/clothing/rockstar.py hats).

local MALE, FEMALE = joaat('mp_m_freemode_01'), joaat('mp_f_freemode_01')
local VISIT_MAX_MS = 15 * 60 * 1000
local refused = {}   -- sex -> { [hair drawable] = { ['drawable:texture'] = true } }

local function table_for(sex)
    if refused[sex] then return refused[sex] end
    local out = {}
    local text = LoadResourceFile(GetCurrentResourceName(), ('data/rules_%s.tsv'):format(sex)) or ''
    for line in text:gmatch('[^\n]+') do
        if line:sub(1, 5) == 'bhat\t' then
            local fields = {}
            for field in line:gmatch('[^\t]+') do fields[#fields + 1] = field end
            local hats = {}
            for i = 3, #fields do hats[fields[i]] = true end
            out[tonumber(fields[2])] = hats
        end
    end
    refused[sex] = out
    return out
end

local function check_hat()
    local ped = cache.ped
    local model = GetEntityModel(ped)
    local sex = model == MALE and 'm' or model == FEMALE and 'f' or nil
    local hat = GetPedPropIndex(ped, 0)
    if not sex or hat < 0 then return end
    local hats = table_for(sex)[GetPedDrawableVariation(ped, 2)]
    if not hats or not hats[('%d:%d'):format(hat, GetPedPropTextureIndex(ped, 0))] then return end
    ClearPedProp(ped, 0)
    TriggerServerEvent('illenium-appearance:server:saveAppearance', exports['illenium-appearance']:getPedAppearance(ped))
    lib.notify({ title = 'Barber', description = 'Your hat does not go over this hairstyle, so you left it off.' })
end

-- illenium opens its barber from target zones, polygon zones and the radial menu, mostly by calling
-- the function rather than the event, so the visit is noticed by its result: the hairstyle changed.
-- The check runs once the menu (NUI) has closed, so a style only previewed doesn't count.
CreateThread(function()
    local last
    while true do
        Wait(1000)
        local hair = GetPedDrawableVariation(cache.ped, 2)
        if last ~= nil and hair ~= last and not Clothing.inSession() then
            local deadline = GetGameTimer() + VISIT_MAX_MS
            while IsNuiFocused() and GetGameTimer() < deadline do Wait(250) end
            Wait(500)   -- illenium puts the look back (cancel) or keeps it (save) as the menu closes
            hair = GetPedDrawableVariation(cache.ped, 2)
            if hair ~= last then check_hat() end
        end
        last = hair
    end
end)

-- Dev/testing: run the check on what the player wears now.
AddEventHandler('pd_clothing:client:devBarber', check_hat)
