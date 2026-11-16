-- Online's saved outfits (the apartment wardrobe's Outfits and Save Outfit; the interaction menu's Outfit row):
-- the menu (C#) asks through pd_clothing:lua:outfit(action, slot, name); names are typed on the game's own
-- keyboard as theirs (DISPLAY_ONSCREEN_KEYBOARD), with the menu paused meanwhile; the server keeps them
-- (server/wardrobe.lua).

local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }
local NAME_MAX = 15                       -- their outfit name length on the keyboard

local function notify(text, kind)
    lib.notify({ title = 'Wardrobe', description = text, type = kind or 'inform' })
end

--- The game's keyboard, as their outfit naming does. Returns the text or nil (cancelled).
local function keyboard(default)
    TriggerEvent('pd_clothing:cs:pause', true)
    AddTextEntry('PD_OUTFIT_NAME', 'Enter a name for this outfit:')
    DisplayOnscreenKeyboard(1, 'PD_OUTFIT_NAME', '', default or '', '', '', '', NAME_MAX)
    while UpdateOnscreenKeyboard() == 0 do Wait(0) end
    local text = UpdateOnscreenKeyboard() == 1 and GetOnscreenKeyboardResult() or nil
    Wait(150)                             -- the Enter / Esc that closed it must not reach the menu
    TriggerEvent('pd_clothing:cs:pause', false)
    if text then text = text:gsub('^%s+', ''):gsub('%s+$', '') end
    return text ~= '' and text or nil
end

local function capture(ped)
    local look = { c = {}, p = {} }
    for _, c in ipairs(COMPONENTS) do look.c[tostring(c)] = { GetPedDrawableVariation(ped, c), GetPedTextureVariation(ped, c) } end
    for _, p in ipairs(PROPS) do look.p[tostring(p)] = { GetPedPropIndex(ped, p), math.max(0, GetPedPropTextureIndex(ped, p)) } end
    return look
end

local function apply(ped, look)
    for c, v in pairs(look.c or {}) do SetPedComponentVariation(ped, tonumber(c), v[1], v[2], 0) end
    for p, v in pairs(look.p or {}) do
        if v[1] >= 0 then SetPedPropIndex(ped, tonumber(p), v[1], v[2], true) else ClearPedProp(ped, tonumber(p)) end
    end
end

--- Puts saved outfit `slot` on the player; true when it was put on. Outside the wardrobe (the interaction
--- menu) the look is saved straight away; in it, when the wardrobe closes.
local function wear(slot)
    local outfit = lib.callback.await('pd_clothing:outfit', false, slot)
    if not outfit then notify('That outfit is gone.', 'error') return false end
    local ped = PlayerPedId()
    apply(ped, outfit.look)
    if Clothing.inWardrobe() then
        TriggerEvent('pd_clothing:cs:refresh')
    else
        TriggerServerEvent('illenium-appearance:server:saveAppearance', exports['illenium-appearance']:getPedAppearance(ped))
    end
    return true
end

AddEventHandler('pd_clothing:lua:outfit', function(action, slot, name)
    if not Clothing.inWardrobe() then return end
    CreateThread(function()
        if action == 'wear' then
            wear(slot)
        elseif action == 'save' then
            local typed = keyboard(name ~= '' and name or ('Outfit %d'):format(slot + 1))
            if not typed then return end
            local list = lib.callback.await('pd_clothing:outfitSave', false, slot, typed, capture(PlayerPedId()))
            if list then
                TriggerEvent('pd_clothing:cs:outfits', list)
                notify(('Saved your outfit as "%s".'):format(typed), 'success')      -- CSHOP_PICKED
            end
        elseif action == 'rename' then
            local typed = keyboard(name)
            if not typed then return end
            local list = lib.callback.await('pd_clothing:outfitRename', false, slot, typed)
            if list then TriggerEvent('pd_clothing:cs:outfits', list) notify('Outfit renamed.') end    -- CSHOP_RENAMED
        elseif action == 'delete' then
            local list = lib.callback.await('pd_clothing:outfitDelete', false, slot)
            if list then TriggerEvent('pd_clothing:cs:outfits', list) notify('Outfit removed.') end    -- CSHOP_REMOVED
        end
    end)
end)

--- For other resources (pd_interaction's Outfit row): the saved outfits as { {slot, name}... }, and wearing one.
exports('outfits', function()
    local list = {}
    for line in (lib.callback.await('pd_clothing:outfits', false) or ''):gmatch('[^\n]+') do
        local slot, name = line:match('^(%d+)\t(.*)$')
        if slot then list[#list + 1] = { slot = tonumber(slot), name = name } end
    end
    return list
end)
exports('wearOutfit', function(slot) return wear(slot) end)

-- The interaction menu's Style > Accessories: what the character owns per group, and putting one on or taking
-- a group off, by the shops' try-on rules (C#: client side of ClothingShop.net.dll, Accessories.cs).
local accessoryWait, accessoryReq = {}, 0
AddEventHandler('pd_clothing:lua:accessories', function(req, text)
    local p = accessoryWait[req]
    if p then accessoryWait[req] = nil p:resolve({ text }) end
end)
AddEventHandler('pd_clothing:lua:accessory', function(req, ok, message)
    local p = accessoryWait[req]
    if p then accessoryWait[req] = nil p:resolve({ ok, message }) end
end)

local function askCs(event, ...)
    accessoryReq = accessoryReq + 1
    local req = accessoryReq
    local p = promise.new()
    accessoryWait[req] = p
    SetTimeout(3000, function() if accessoryWait[req] then accessoryWait[req] = nil p:resolve({}) end end)
    TriggerEvent(event, req, ...)
    return table.unpack(Citizen.Await(p))
end

local function owned()
    local data = lib.callback.await('pd_clothing:ownedKeys', false)
    return data
end

--- { { name = 'Glasses', items = { {key, name}... }, worn = key or nil }, ... } in their menu's order.
exports('accessories', function()
    local data = owned()
    if not data then return {} end
    local text = askCs('pd_clothing:cs:accessories', data.sex, GetGameBuildNumber(), data.owned) or ''
    local groups, byName = {}, {}
    for _, name in ipairs({ 'Glasses', 'Hats', 'Masks', 'Earrings', 'Watches', 'Bracelets' }) do
        byName[name] = { name = name, items = {} }
        groups[#groups + 1] = byName[name]
    end
    for line in text:gmatch('[^\n]+') do
        local a, b, c = line:match('^([^\t]+)\t([^\t]+)\t(.*)$')
        if a == 'worn' and byName[b] then byName[b].worn = c
        elseif a and byName[a] then table.insert(byName[a].items, { key = b, name = c }) end
    end
    return groups
end)

--- Puts accessory `key` on, or takes group `none:<Group>` off; saves the look. Returns ok, message.
exports('wearAccessory', function(key)
    local data = owned()
    if not data then return false, 'Your character is not loaded.' end
    local ok, message = askCs('pd_clothing:cs:accessory', data.sex, GetGameBuildNumber(), data.owned, key)
    if ok then
        local ped = PlayerPedId()
        TriggerServerEvent('illenium-appearance:server:saveAppearance', exports['illenium-appearance']:getPedAppearance(ped))
    end
    return ok == true, message
end)

-- The apartment wardrobe (pd_property calls this when the player presses E at it).
exports('openWardrobe', function(x, y, z, heading)
    CreateThread(function() Clothing.enterWardrobe(vec4(x, y, z, heading)) end)
end)
