-- `pd_clothing_migrate [dry]` (server console only): marks the catalogue clothes each character is
-- wearing in their saved look as owned, for free. Run once when the shops go live, so nobody has to
-- buy back what they already had on from the character creator or the old clothing stores.
-- `dry` only reports what it would do. Running it again is harmless (it never removes or re-adds).

local MODEL_SEX = { mp_m_freemode_01 = 'm', mp_f_freemode_01 = 'f' }

--- The keys of the sold items a saved look (illenium-appearance's JSON) is wearing.
local function keysWorn(catalog, skin)
    local keys = {}
    for _, c in ipairs(type(skin.components) == 'table' and skin.components or {}) do
        local key = catalog.parts[('c%s:%s:%s'):format(c.component_id, c.drawable, c.texture)]
        if key then keys[key] = true end
    end
    for _, p in ipairs(type(skin.props) == 'table' and skin.props or {}) do
        local key = catalog.parts[('p%s:%s:%s'):format(p.prop_id, p.drawable, p.texture)]
        if key then keys[key] = true end
    end
    return keys
end

RegisterCommand('pd_clothing_migrate', function(source, args)
    if source ~= 0 then return end
    local dry = args[1] == 'dry'
    CreateThread(function()
        local rows = MySQL.query.await('SELECT citizenid, model, skin FROM playerskins WHERE active = 1') or {}
        local characters, granted = 0, 0
        for _, row in ipairs(rows) do
            local catalog = Clothing.catalog[MODEL_SEX[row.model]]
            local ok, skin = pcall(json.decode, row.skin)
            if catalog and ok and type(skin) == 'table' then
                local added = 0
                for key in pairs(keysWorn(catalog, skin)) do
                    if catalog.items[key].price > 0 then -- starter clothes are owned by everyone anyway
                        if dry then
                            local has = MySQL.scalar.await(
                                'SELECT 1 FROM pd_clothing_owned WHERE citizenid = ? AND item = ?', { row.citizenid, key })
                            if not has then added = added + 1 end
                        else
                            local changed = MySQL.update.await(
                                'INSERT IGNORE INTO pd_clothing_owned (citizenid, item, price) VALUES (?, ?, 0)',
                                { row.citizenid, key })
                            if changed and changed > 0 then added = added + 1 end
                        end
                    end
                end
                if added > 0 then
                    characters = characters + 1
                    granted = granted + added
                    Clothing.forgetOwned(row.citizenid)
                end
            end
        end
        print(('[pd_clothing] migrate%s: %d saved looks read, %d items %s to %d characters'):format(
            dry and ' (dry run)' or '', #rows, granted, dry and 'would be given' or 'given', characters))
    end)
end, true)
