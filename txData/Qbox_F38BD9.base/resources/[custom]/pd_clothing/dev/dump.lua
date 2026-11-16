-- pd_clothing dump (DEV ONLY): writes everything the game knows about freemode clothing to dev_out/,
-- for tools/clothing/build_catalog.py to turn into the shop catalogue.
--   python tools/fivem/rcon.py "pd_clothing_dev dump"        both sexes
--   python tools/fivem/rcon.py "pd_clothing_dev dump 1 m"    player 1, male only ("f" = female)
-- One file per sex and slot (dump_m_c11.json ...), plus dump_<sex>_outfits.json and dump_meta.json.
-- Uses a hidden local ped per sex, so it doesn't matter what the player is wearing or which sex they are.
--
-- Short keys (the files are big): per drawable d, col (collection), li (index inside the collection),
-- tx = per-colour list of: t, h (unique name hash), l (text label), n (name), c (cost), loc (Rockstar's
-- menu group), lk (lock hash), fc / vc (forced / variant components: {hash, value, slot}),
-- fp / vp (forced / variant props), tg (indexes into the tag list in dump_meta.json),
-- base (items with no shop data: candidate base-game labels that exist, as {label, name}).

local dev = Clothing.dev

local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }
local MODELS = { m = 'mp_m_freemode_01', f = 'mp_f_freemode_01' }
local CHARACTER = { m = 3, f = 4 } -- the game's shop "character" enum for the two freemode peds
local ITEMS_PER_FRAME = 3 -- each item is ~500 native calls (one per known tag)

local NATIVE = {
    shopComponent = 0x74C0E2A57EC66760,
    shopProp = 0x5D5CAFF661DDF6FC,
    forcedCount = 0xC6B9DB42C04DD8C3,
    forced = 0x6C93ED8C2F74859B,
    variantCount = 0xC17AD0E5752BECDA,
    variant = 0x6E11F282F11863B6,
    forcedPropCount = 0x017568A8182D98A6,
    forcedProp = 0xE1CA84EBF72E691D,
    variantPropCount = 0xD40AAC51E8E4C663,
    variantProp = 0xD81B7F27BC773E66,
    hasTag = 0x341DE7ED1D2A1BFD,
    outfitQuery = 0xF3FBE2D50A6A8C28,
    queryOutfit = 0x6D793F03A631FE56,
    outfitComponent = 0x19F2A026EDF0013F,
    outfitProp = 0xA9F9C2E0FDE11CBB,
    propQuery = 0x50F457823CE6EB5F,   -- SETUP_SHOP_PED_APPAREL_QUERY_TU
    queryProp = 0xDE44A00999B2837D,   -- GET_SHOP_PED_QUERY_PROP
}

-- Base-game items have no shop data; their labels follow <prefix>_FMM|FMF_<drawable>_<colour>.
-- Several prefixes are tried where the right one isn't certain; the build step decides.
local BASE_PREFIXES = {
    c1 = { 'M' }, c4 = { 'L' }, c6 = { 'F' }, c7 = { 'T' }, c8 = { 'SP', 'S', 'A', 'AC' }, c10 = { 'D' },
    c11 = { 'U' }, p0 = { 'HT' }, p1 = { 'G' }, p2 = { 'E', 'EA', 'ER' }, p6 = { 'W' }, p7 = { 'B', 'BR', 'W' },
}

-- Yield by counting items, not by the clock: GetGameTimer() doesn't advance inside a frame, so a
-- time check never fires and the whole dump runs in one frame (the client then times out and drops).
local sinceYield = 0
local function breathe()
    sinceYield = sinceYield + 1
    if sinceYield >= ITEMS_PER_FRAME then
        sinceYield = 0
        Wait(0)
    end
end

local function unsigned(value) return (value or 0) & 0xFFFFFFFF end

local function int(buf, offset) return (string.unpack('<i4', buf, offset + 1)) end

local function nameOf(label)
    if not label or label == '' then return nil end
    local text = GetLabelText(label)
    if not text or text == 'NULL' then return nil end
    return text
end

local function count(native, itemHash)
    return Citizen.InvokeNative(native, itemHash, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
end

--- Forced / variant links of an item, as { { hash, value, slot }, ... } (nil when there are none).
local function links(countNative, itemNative, itemHash)
    local n = count(countNative, itemHash)
    if n <= 0 then return nil end
    local out = {}
    for i = 0, n - 1 do
        local nameHash, value, slot = Citizen.InvokeNative(itemNative, itemHash, i,
            Citizen.PointerValueInt(), Citizen.PointerValueInt(), Citizen.PointerValueInt())
        out[#out + 1] = { unsigned(nameHash), value, slot }
    end
    return out
end

local function tagIndexes(itemHash, tagHashes)
    local out
    for i = 1, #tagHashes do
        local has = Citizen.InvokeNative(NATIVE.hasTag, itemHash, tagHashes[i], 0, Citizen.ReturnResultAnyway())
        if has and has ~= 0 then
            out = out or {}
            out[#out + 1] = i
        end
    end
    return out
end

local function baseCandidates(key, sex, drawable, texture)
    local prefixes = BASE_PREFIXES[key]
    if not prefixes then return nil end
    local out
    for _, prefix in ipairs(prefixes) do
        local label = ('%s_FM%s_%d_%d'):format(prefix, sex == 'm' and 'M' or 'F', drawable, texture)
        if DoesTextLabelExist(label) then
            out = out or {}
            out[#out + 1] = { label, GetLabelText(label) }
        end
    end
    return out
end

local function dumpSlot(ped, sex, slot, isProp, tagHashes)
    local key = (isProp and 'p' or 'c') .. slot
    local structNative = isProp and NATIVE.shopProp or NATIVE.shopComponent
    local drawables = isProp and GetNumberOfPedPropDrawableVariations(ped, slot) or GetNumberOfPedDrawableVariations(ped, slot)
    local rows, items, named = {}, 0, 0

    for drawable = 0, drawables - 1 do
        local textures = isProp and GetNumberOfPedPropTextureVariations(ped, slot, drawable)
            or GetNumberOfPedTextureVariations(ped, slot, drawable)
        local row = { d = drawable, tx = {} }
        if not isProp then
            row.col = GetPedCollectionNameFromDrawable(ped, slot, drawable)
            row.li = GetPedCollectionLocalIndexFromDrawable(ped, slot, drawable)
        end

        for texture = 0, textures - 1 do
            local hash = isProp and GetHashNameForProp(ped, slot, drawable, texture)
                or GetHashNameForComponent(ped, slot, drawable, texture)
            local entry = { t = texture }
            if hash and hash ~= 0 then
                local buf = string.rep('\0', 256)
                Citizen.InvokeNative(structNative, hash, buf)
                local label = string.unpack('z', buf, 73)
                entry.h = unsigned(hash)
                entry.l = label ~= '' and label or nil
                entry.n = nameOf(label)
                entry.c = int(buf, 40)
                entry.loc = int(buf, 16)
                entry.lk = unsigned(int(buf, 0))
                entry.fc = links(NATIVE.forcedCount, NATIVE.forced, hash)
                entry.vc = links(NATIVE.variantCount, NATIVE.variant, hash)
                entry.fp = links(NATIVE.forcedPropCount, NATIVE.forcedProp, hash)
                entry.vp = links(NATIVE.variantPropCount, NATIVE.variantProp, hash)
                entry.tg = tagIndexes(hash, tagHashes)
            else
                entry.base = baseCandidates(key, sex, drawable, texture)
            end
            if entry.n or entry.base then named = named + 1 end
            items = items + 1
            row.tx[#row.tx + 1] = entry
            breathe()
        end
        rows[#rows + 1] = row
    end

    return { sex = sex, slot = slot, kind = isProp and 'prop' or 'component', build = GetGameBuildNumber(), drawables = rows },
        key, items, named
end

--- The order the game's shop query lists DLC props in (pack by pack, every anchor mixed). Rockstar's
--- shop scripts number DLC props by their place in it and count on from one to the next, so
--- tools/clothing/rockstar.py numbers them the same way (prop_order_<sex>).
local function dumpPropOrder(sex)
    -- (character, shop, locate, apparel type, anchor, component): 11 is CLO_SHOP_NONE on build 3258
    -- (the script source's enum is one shorter), 1 = SHOP_PED_PROP, -1 = any.
    local total = Citizen.InvokeNative(NATIVE.propQuery, CHARACTER[sex], 11, -1, 1, -1, -1,
        Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
    local hashes = {}
    for index = 0, total - 1 do
        local buf = string.rep('\0', 256)
        Citizen.InvokeNative(NATIVE.queryProp, index, buf)
        hashes[#hashes + 1] = unsigned(int(buf, 8))
        if index % 200 == 199 then breathe() end
    end
    return { sex = sex, build = GetGameBuildNumber(), hashes = hashes }
end

--- Rockstar's own ready-made outfits: known-good combinations to learn the compatibility rules from.
local function dumpOutfits(sex)
    local total = Citizen.InvokeNative(NATIVE.outfitQuery, CHARACTER[sex], false,
        Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
    local outfits = {}
    for index = 0, total - 1 do
        local buf = string.rep('\0', 256)
        Citizen.InvokeNative(NATIVE.queryOutfit, index, buf)
        local hash = int(buf, 8)
        local label = string.unpack('z', buf, 57)
        local outfit = {
            h = unsigned(hash), l = label ~= '' and label or nil, n = nameOf(label), c = int(buf, 16),
            lk = unsigned(int(buf, 0)), comps = {}, props = {},
        }
        for _, part in ipairs({ { NATIVE.outfitComponent, outfit.comps, 16 }, { NATIVE.outfitProp, outfit.props, 10 } }) do
            for variant = 0, part[3] - 1 do
                local item = string.rep('\0', 64)
                local ok = Citizen.InvokeNative(part[1], hash, variant, item, Citizen.ReturnResultAnyway())
                if not ok or ok == 0 then break end
                part[2][#part[2] + 1] = { unsigned(int(item, 0)), int(item, 8), int(item, 16) }
            end
        end
        outfits[#outfits + 1] = outfit
        breathe()
    end
    return { sex = sex, build = GetGameBuildNumber(), outfits = outfits }
end

local function withLocalPed(modelName, fn)
    local model = joaat(modelName)
    RequestModel(model)
    local deadline = GetGameTimer() + 10000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
    if not HasModelLoaded(model) then error('model did not load: ' .. modelName) end

    local coords = GetEntityCoords(PlayerPedId())
    local ped = CreatePed(26, model, coords.x, coords.y, coords.z + 40.0, 0.0, false, false)
    SetEntityVisible(ped, false, false)
    FreezeEntityPosition(ped, true)
    SetEntityCollision(ped, false, false)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedDefaultComponentVariation(ped)

    local ok, err = xpcall(fn, debug.traceback, ped)
    DeleteEntity(ped)
    SetModelAsNoLongerNeeded(model)
    if not ok then error(err, 0) end
end

dev.jobs.dump = function(token, arg)
    local sexes = (arg == 'm' or arg == 'f') and { arg } or { 'm', 'f' }
    local tagHashes = {}
    for i, tag in ipairs(dev.tags) do tagHashes[i] = GetHashKey(tag) end

    local files, summary = 0, {}

    for _, sex in ipairs(sexes) do
        local items, named = 0, 0
        withLocalPed(MODELS[sex], function(ped)
            local function slot(number, isProp)
                local data, key, slotItems, slotNamed = dumpSlot(ped, sex, number, isProp, tagHashes)
                dev.send(token, ('dump_%s_%s.json'):format(sex, key), json.encode(data))
                files, items, named = files + 1, items + slotItems, named + slotNamed
            end
            for _, number in ipairs(COMPONENTS) do slot(number, false) end
            for _, number in ipairs(PROPS) do slot(number, true) end
        end)
        dev.send(token, ('dump_%s_outfits.json'):format(sex), json.encode(dumpOutfits(sex)))
        dev.send(token, ('prop_order_%s.json'):format(sex), json.encode(dumpPropOrder(sex)))
        files = files + 2
        summary[#summary + 1] = ('%s: %d items, %d with a name'):format(sex, items, named)
    end

    dev.send(token, 'dump_meta.json', json.encode({
        build = GetGameBuildNumber(), language = GetCurrentLanguage(), tags = dev.tags, sexes = sexes,
    }))
    files = files + 1
    print('[pd_clothing dev] dump finished: ' .. table.concat(summary, '; '))
    return files
end

-- The hair slot (component 2) alone, in the same format: dump_<sex>_c2.json, for the barber's data
-- (tools/barber/dump.py hair). The clothing catalogue never reads it.
--   python tools/fivem/rcon.py "pd_clothing_dev hair"
dev.jobs.hair = function(token, arg)
    local sexes = (arg == 'm' or arg == 'f') and { arg } or { 'm', 'f' }
    local tagHashes = {}
    for i, tag in ipairs(dev.tags) do tagHashes[i] = GetHashKey(tag) end
    local files, summary = 0, {}
    for _, sex in ipairs(sexes) do
        withLocalPed(MODELS[sex], function(ped)
            local data, key, items, named = dumpSlot(ped, sex, 2, false, tagHashes)
            dev.send(token, ('dump_%s_%s.json'):format(sex, key), json.encode(data))
            files = files + 1
            summary[#summary + 1] = ('%s: %d hair items, %d with a name'):format(sex, items, named)
        end)
    end
    print('[pd_clothing dev] hair finished: ' .. table.concat(summary, '; '))
    return files
end
