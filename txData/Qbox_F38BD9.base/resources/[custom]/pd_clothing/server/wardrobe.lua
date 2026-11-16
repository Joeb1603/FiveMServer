-- The apartment wardrobe (wardrobe_mp.sc, launched by pd_property's apartments) and Online's saved outfits
-- (MAX_CUSTOM_OUTFIT_SLOTS_FOR_PLAYER = 20 per character, each with a name).
--   * pd_clothing:enterWardrobe: a session like a shop's, but free: only clothes the character owns (the menu's
--     wardrobe lists) and the outfits. pd_property says whether the player stands at a wardrobe of an apartment
--     they are in (export `wardrobeAt`). No purchases in it (pd_clothing:buy refuses a wardrobe session);
--   * pd_clothing:outfits (names), pd_clothing:outfit(slot) (the look to put on: from the wardrobe, or from the
--     interaction menu's Outfit row anywhere), pd_clothing:outfitSave(slot, name, look) / outfitDelete /
--     outfitRename (in a wardrobe session only).
-- An outfit is the components and props the ped wore when it was saved; the client puts it on and saves the
-- look through illenium as the shops do (the same trust as every saved look).

local SLOTS = 20
local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }

CreateThread(function()
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `pd_clothing_outfits` (
          `citizenid` VARCHAR(50) NOT NULL,
          `slot` TINYINT UNSIGNED NOT NULL,
          `name` VARCHAR(32) NOT NULL,
          `look` TEXT NOT NULL,
          PRIMARY KEY (`citizenid`, `slot`),
          CONSTRAINT `fk_pd_clothing_outfits_player` FOREIGN KEY (`citizenid`)
            REFERENCES `players` (`citizenid`) ON DELETE CASCADE ON UPDATE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
end)

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function names(citizenid)
    local lines = {}
    for _, row in ipairs(MySQL.query.await('SELECT slot, name FROM pd_clothing_outfits WHERE citizenid = ? ORDER BY slot', { citizenid }) or {}) do
        lines[#lines + 1] = ('%d\t%s'):format(row.slot, row.name)
    end
    return table.concat(lines, '\n')
end

local function cleanName(name)
    if type(name) ~= 'string' then return nil end
    name = name:gsub('[%c\t\n\r~<>]', ''):gsub('^%s+', ''):gsub('%s+$', '')
    if name == '' then return nil end
    return name:sub(1, 32)
end

local function validSlot(slot)
    slot = math.tointeger(tonumber(slot))
    return slot and slot >= 0 and slot < SLOTS and slot or nil
end

--- The look as the client sent it, kept to what an outfit holds: whole numbers in range.
local function cleanLook(look)
    if type(look) ~= 'table' or type(look.c) ~= 'table' or type(look.p) ~= 'table' then return nil end
    local out = { c = {}, p = {} }
    for _, c in ipairs(COMPONENTS) do
        local v = look.c[tostring(c)] or look.c[c]
        local d, t = type(v) == 'table' and math.tointeger(v[1]), type(v) == 'table' and math.tointeger(v[2])
        if not d or not t or d < 0 or d > 1000 or t < 0 or t > 64 then return nil end
        out.c[tostring(c)] = { d, t }
    end
    for _, p in ipairs(PROPS) do
        local v = look.p[tostring(p)] or look.p[p]
        local d, t = type(v) == 'table' and math.tointeger(v[1]), type(v) == 'table' and math.tointeger(v[2])
        if not d or not t or d < -1 or d > 1000 or t < 0 or t > 64 then return nil end
        out.p[tostring(p)] = { d, t }
    end
    return out
end

lib.callback.register('pd_clothing:enterWardrobe', function(src)
    if Clothing.sessionOf(src) then return false, 'You are already changing.' end
    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end
    if GetResourceState('pd_property') ~= 'started' or not exports.pd_property:wardrobeAt(src) then
        return false, 'Stand at your wardrobe.'
    end
    local ped = GetPlayerPed(src)
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed or Player(src).state.invBusy then return false, 'You cannot change right now.' end
    local data, why = Clothing.openWardrobe(src, citizenid, ped)
    if not data then return false, why end
    data.outfits = names(citizenid)
    return true, data
end)

lib.callback.register('pd_clothing:ownedKeys', function(src)
    local citizenid = citizenidOf(src)
    local model = GetEntityModel(GetPlayerPed(src))
    local sex = model == GetHashKey('mp_m_freemode_01') and 'm' or model == GetHashKey('mp_f_freemode_01') and 'f' or nil
    if not citizenid or not sex then return nil end
    return { sex = sex, owned = Clothing.ownedKeys(citizenid, sex) }
end)

lib.callback.register('pd_clothing:outfits', function(src)
    local citizenid = citizenidOf(src)
    return citizenid and names(citizenid) or ''
end)

lib.callback.register('pd_clothing:outfit', function(src, slot)
    local citizenid = citizenidOf(src)
    slot = validSlot(slot)
    if not citizenid or not slot then return nil end
    local row = MySQL.single.await('SELECT name, look FROM pd_clothing_outfits WHERE citizenid = ? AND slot = ?', { citizenid, slot })
    if not row then return nil end
    local ok, look = pcall(json.decode, row.look)
    return ok and { name = row.name, look = look } or nil
end)

local function inWardrobe(src)
    local session = Clothing.sessionOf(src)
    return session and session.wardrobe and session.citizenid or nil
end

lib.callback.register('pd_clothing:outfitSave', function(src, slot, name, look)
    local citizenid = inWardrobe(src)
    slot, name, look = validSlot(slot), cleanName(name), cleanLook(look)
    if not citizenid or not slot or not name or not look then return false end
    MySQL.query.await('REPLACE INTO pd_clothing_outfits (citizenid, slot, name, look) VALUES (?, ?, ?, ?)',
        { citizenid, slot, name, json.encode(look) })
    return names(citizenid)
end)

lib.callback.register('pd_clothing:outfitDelete', function(src, slot)
    local citizenid = inWardrobe(src)
    slot = validSlot(slot)
    if not citizenid or not slot then return false end
    MySQL.query.await('DELETE FROM pd_clothing_outfits WHERE citizenid = ? AND slot = ?', { citizenid, slot })
    return names(citizenid)
end)

lib.callback.register('pd_clothing:outfitRename', function(src, slot, name)
    local citizenid = inWardrobe(src)
    slot, name = validSlot(slot), cleanName(name)
    if not citizenid or not slot or not name then return false end
    MySQL.query.await('UPDATE pd_clothing_outfits SET name = ? WHERE citizenid = ? AND slot = ?', { name, citizenid, slot })
    return names(citizenid)
end)
