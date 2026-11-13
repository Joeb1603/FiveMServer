-- pd_clothing probe (DEV ONLY): checks what the game's shop-apparel data really holds on this build,
-- before the dump and the catalogue are built on it.
--   python tools/fivem/rcon.py "pd_clothing_dev probe"   ->   pd_clothing/dev_out/probe.json
-- Answers: can the shop struct be read from Lua, which fields are price / shop tier, what the third
-- argument of the restriction-tag native is, whether base-game items have a hash, whether a local ped
-- gives the same answers as the player's ped, and whether the outfit / collection natives work.

local dev = Clothing.dev

local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }
local MALE, FEMALE = joaat('mp_m_freemode_01') & 0xFFFFFFFF, joaat('mp_f_freemode_01') & 0xFFFFFFFF

local NATIVE = {
    shopComponent = 0x74C0E2A57EC66760,  -- GET_SHOP_PED_COMPONENT(hash, struct*)
    shopProp = 0x5D5CAFF661DDF6FC,       -- GET_SHOP_PED_PROP(hash, struct*)
    forcedCount = 0xC6B9DB42C04DD8C3,    -- GET_SHOP_PED_APPAREL_FORCED_COMPONENT_COUNT(hash)
    forced = 0x6C93ED8C2F74859B,         -- GET_FORCED_COMPONENT(hash, i, &nameHash, &enumValue, &type)
    variantCount = 0xC17AD0E5752BECDA,   -- GET_SHOP_PED_APPAREL_VARIANT_COMPONENT_COUNT(hash)
    variant = 0x6E11F282F11863B6,        -- GET_VARIANT_COMPONENT(hash, i, &nameHash, &enumValue, &type)
    hasTag = 0x341DE7ED1D2A1BFD,         -- DOES_SHOP_PED_APPAREL_HAVE_RESTRICTION_TAG(hash, tagHash, ?)
    apparelQuery = 0x9BDF59818B1E38C1,   -- SETUP_SHOP_PED_APPAREL_QUERY_TU(character, p1, p2, p3, p4, componentId)
    queryComponent = 0x249E310B2D920699, -- GET_SHOP_PED_QUERY_COMPONENT(index, struct*)
    outfitQuery = 0xF3FBE2D50A6A8C28,    -- SETUP_SHOP_PED_OUTFIT_QUERY(character, p1)
}

local STRUCT_BYTES = 256 -- the struct is 136 bytes (9 slots of 8 + a 64-char label); extra room is harmless
local newBlob = rawget(string, 'blob') -- CfxLua extension; nil on plain Lua
local structStats = { viaString = 0, viaBlob = 0, empty = 0 }

local function hex(value)
    if type(value) ~= 'number' then return tostring(value) end
    return ('%08x'):format(value & 0xFFFFFFFF)
end

local function bump(hist, key)
    key = tostring(key)
    hist[key] = (hist[key] or 0) + 1
end

--- The n most common keys of a histogram, as { { key, count }, ... }.
local function top(hist, n)
    local rows = {}
    for key, count in pairs(hist) do rows[#rows + 1] = { key, count } end
    table.sort(rows, function(a, b) return a[2] > b[2] end)
    for i = #rows, n + 1, -1 do rows[i] = nil end
    return rows
end

local function unpackStruct(buf)
    local function int(offset) return (string.unpack('<i4', buf, offset + 1)) end
    return {
        lock = int(0), hash = int(8), locate = int(16), drawable = int(24), texture = int(32),
        f5 = int(40), compType = int(48), f7 = int(56), f8 = int(64),
        label = (string.unpack('z', buf, 73)),
    }
end

--- Calls a struct-filling native (firstArg, struct*) and decodes the result.
local function readStruct(native, firstArg)
    local buf = string.rep('\0', STRUCT_BYTES)
    Citizen.InvokeNative(native, firstArg, buf)
    local s = unpackStruct(buf)
    if s.hash ~= 0 or s.label ~= '' then
        structStats.viaString = structStats.viaString + 1
        return s, buf
    end
    if newBlob then
        buf = newBlob(STRUCT_BYTES)
        Citizen.InvokeNative(native, firstArg, buf)
        s = unpackStruct(buf)
        if s.hash ~= 0 or s.label ~= '' then
            structStats.viaBlob = structStats.viaBlob + 1
            return s, buf
        end
    end
    structStats.empty = structStats.empty + 1
    return s, buf
end

local function rawHex(buf, bytes)
    return (buf:sub(1, bytes):gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

local function nativeInt(native, a, b, c, d, e, f)
    local args = { a, b, c, d, e, f }
    local n = 0
    for i = 1, 6 do if args[i] ~= nil then n = i end end
    args[n + 1] = Citizen.ReturnResultAnyway()
    args[n + 2] = Citizen.ResultAsInteger()
    return Citizen.InvokeNative(native, table.unpack(args, 1, n + 2)) or 0
end

local function listLinked(countNative, itemNative, itemHash)
    local count = nativeInt(countNative, itemHash)
    local out = {}
    for i = 0, math.min(count, 12) - 1 do
        local nameHash, enumValue, compType = Citizen.InvokeNative(itemNative, itemHash, i,
            Citizen.PointerValueInt(), Citizen.PointerValueInt(), Citizen.PointerValueInt())
        out[#out + 1] = { hash = hex(nameHash), value = enumValue, type = compType }
    end
    return count, out
end

local function hasTag(itemHash, tagHash, third)
    local result = Citizen.InvokeNative(NATIVE.hasTag, itemHash, tagHash, third, Citizen.ReturnResultAnyway())
    return result ~= nil and result ~= false and result ~= 0
end

local function itemHash(ped, slot, isProp, drawable, texture)
    if isProp then return GetHashNameForProp(ped, slot, drawable, texture) or 0 end
    return GetHashNameForComponent(ped, slot, drawable, texture) or 0
end

local function drawableCount(ped, slot, isProp)
    if isProp then return GetNumberOfPedPropDrawableVariations(ped, slot) end
    return GetNumberOfPedDrawableVariations(ped, slot)
end

local function textureCount(ped, slot, isProp, drawable)
    if isProp then return GetNumberOfPedPropTextureVariations(ped, slot, drawable) end
    return GetNumberOfPedTextureVariations(ped, slot, drawable)
end

local function nameOf(label)
    if label == '' then return nil end
    local text = GetLabelText(label)
    if not text or text == 'NULL' then return nil end
    return text
end

--- Counts and a hash checksum only: used to compare peds.
local function quickScan(ped, slot, isProp)
    local count = drawableCount(ped, slot, isProp)
    local result = { drawables = count, textures = 0, hashed = 0, checksum = 0 }
    for drawable = 0, count - 1 do
        result.textures = result.textures + textureCount(ped, slot, isProp, drawable)
        local hash = itemHash(ped, slot, isProp, drawable, 0)
        if hash ~= 0 then
            result.hashed = result.hashed + 1
            result.checksum = (result.checksum * 31 + (hash & 0xFFFFFFFF) + drawable) % 2147483647
        end
    end
    return result
end

--- Full look at one slot: what share has shop data, and what the struct fields hold.
local function detailScan(ped, slot, isProp)
    local result = quickScan(ped, slot, isProp)
    local structNative = isProp and NATIVE.shopProp or NATIVE.shopComponent
    local cost, f7, f8, locate, compType = {}, {}, {}, {}, {}
    local rows = {}
    result.named, result.locked, result.forcedAny, result.forcedTorso, result.variantAny = 0, 0, 0, 0, 0
    result.structDrawableIsGlobal, result.structDrawableDiffers = 0, 0

    for drawable = 0, result.drawables - 1 do
        local hash = itemHash(ped, slot, isProp, drawable, 0)
        if hash == 0 then
            result.lastUnhashed = drawable
        else
            result.firstHashed = result.firstHashed or drawable
            local s, buf = readStruct(structNative, hash)
            local name = nameOf(s.label)
            if name then result.named = result.named + 1 end
            if s.lock ~= 0 then result.locked = result.locked + 1 end
            if s.drawable == drawable then
                result.structDrawableIsGlobal = result.structDrawableIsGlobal + 1
            else
                result.structDrawableDiffers = result.structDrawableDiffers + 1
            end
            bump(cost, s.f5)
            bump(f7, s.f7)
            bump(f8, s.f8)
            bump(locate, s.locate)
            bump(compType, s.compType)

            local forcedN, forcedList = 0, {}
            local variantN, variantList = 0, {}
            if not isProp then
                forcedN, forcedList = listLinked(NATIVE.forcedCount, NATIVE.forced, hash)
                variantN, variantList = listLinked(NATIVE.variantCount, NATIVE.variant, hash)
            end
            if forcedN > 0 then result.forcedAny = result.forcedAny + 1 end
            for _, link in ipairs(forcedList) do
                if link.type == 3 then
                    result.forcedTorso = result.forcedTorso + 1
                    break
                end
            end
            if variantN > 0 then result.variantAny = result.variantAny + 1 end

            rows[#rows + 1] = {
                d = drawable, textures = textureCount(ped, slot, isProp, drawable), hash = hex(hash),
                label = s.label, name = name, cost = s.f5, f7 = s.f7, f8 = s.f8, locate = s.locate,
                lock = hex(s.lock), structDrawable = s.drawable, structTexture = s.texture, compType = s.compType,
                forced = forcedList, variants = variantList, raw = #rows < 2 and rawHex(buf, 72) or nil,
            }
        end
    end

    -- Second colour of the first multi-colour hashed garment: does each colour have its own name/price?
    for _, row in ipairs(rows) do
        if row.textures > 1 then
            local hash = itemHash(ped, slot, isProp, row.d, 1)
            local s = readStruct(structNative, hash)
            result.secondColour = {
                d = row.d, hash = hex(hash), label = s.label, name = nameOf(s.label), cost = s.f5,
                firstName = row.name, firstCost = row.cost,
            }
            break
        end
    end

    -- About ten rows spread across the slot (the first two carry the raw struct bytes).
    local samples = {}
    local step = math.max(1, #rows // 10)
    for i = 1, #rows, step do samples[#samples + 1] = rows[i] end
    if #rows >= 2 and step > 1 then samples[#samples + 1] = rows[2] end

    result.cost, result.f7, result.f8 = top(cost, 12), top(f7, 12), top(f8, 12)
    result.locate, result.compType = top(locate, 12), top(compType, 6)
    result.samples = samples
    return result
end

--- Which value of the tag native's third argument makes tags show up, and which tags samples carry.
local function tagTest(ped, slot, isProp, limit)
    local tags = dev.tags
    local tagHashes = {}
    for i, tag in ipairs(tags) do tagHashes[i] = GetHashKey(tag) end

    local variants = { { 'zero', 0 }, { 'one', 1 }, { 'slot', slot }, { 'minusOne', -1 } }
    local hits, frequency, samples = {}, {}, {}
    for _, variant in ipairs(variants) do hits[variant[1]] = 0 end

    local count = drawableCount(ped, slot, isProp)
    local step = math.max(1, count // limit)
    local tested = 0
    for drawable = count - 1, 0, -step do -- newest first: DLC items are the ones with shop data
        local hash = itemHash(ped, slot, isProp, drawable, 0)
        if hash ~= 0 then
            tested = tested + 1
            local found = {}
            for _, variant in ipairs(variants) do
                local names = {}
                for i = 1, #tags do
                    if hasTag(hash, tagHashes[i], variant[2]) then
                        hits[variant[1]] = hits[variant[1]] + 1
                        names[#names + 1] = tags[i]
                    end
                end
                found[variant[1]] = names
            end
            local best = #found.zero >= #found.slot and found.zero or found.slot
            for _, tag in ipairs(best) do bump(frequency, tag) end
            if #samples < 8 then
                local s = readStruct(isProp and NATIVE.shopProp or NATIVE.shopComponent, hash)
                samples[#samples + 1] = { d = drawable, name = nameOf(s.label), label = s.label, tags = found }
            end
            Wait(0)
        end
    end
    return { tested = tested, hitsByThirdArg = hits, commonTags = top(frequency, 30), samples = samples }
end

--- Runs fn(ped) on a hidden, local (non-networked) ped of the given model.
local function withLocalPed(model, fn)
    RequestModel(model)
    local deadline = GetGameTimer() + 8000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
    if not HasModelLoaded(model) then return { error = 'model did not load' } end

    local coords = GetEntityCoords(PlayerPedId())
    local ped = CreatePed(26, model, coords.x, coords.y, coords.z + 40.0, 0.0, false, false)
    SetEntityVisible(ped, false, false)
    FreezeEntityPosition(ped, true)
    SetEntityCollision(ped, false, false)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedDefaultComponentVariation(ped)

    local ok, result = pcall(fn, ped)
    DeleteEntity(ped)
    SetModelAsNoLongerNeeded(model)
    if not ok then return { error = tostring(result) } end
    return result
end

local function slotKey(slot, isProp) return (isProp and 'p' or 'c') .. slot end

local function eachSlot(fn)
    for _, slot in ipairs(COMPONENTS) do fn(slot, false) end
    for _, slot in ipairs(PROPS) do fn(slot, true) end
end

local function section(out, name, fn)
    local ok, result = xpcall(fn, debug.traceback)
    out[name] = ok and result or { error = tostring(result) }
    Wait(0)
end

dev.jobs.probe = function(token)
    local ped = PlayerPedId()
    local model = GetEntityModel(ped) & 0xFFFFFFFF
    local male, female = model == MALE, model == FEMALE
    local out = {}

    section(out, 'env', function()
        return {
            build = GetGameBuildNumber(), language = GetCurrentLanguage(), model = hex(model),
            sex = male and 'male' or female and 'female' or 'not freemode', hasStringBlob = newBlob ~= nil,
            coords = GetEntityCoords(ped),
        }
    end)
    if not male and not female then
        dev.send(token, 'probe.json', json.encode(out))
        return 1
    end
    local character = male and 3 or 4

    section(out, 'worn', function()
        local worn = {}
        eachSlot(function(slot, isProp)
            local drawable = isProp and GetPedPropIndex(ped, slot) or GetPedDrawableVariation(ped, slot)
            local texture = isProp and GetPedPropTextureIndex(ped, slot) or GetPedTextureVariation(ped, slot)
            local entry = { d = drawable, t = texture }
            if drawable >= 0 then
                local hash = itemHash(ped, slot, isProp, drawable, texture)
                entry.hash = hex(hash)
                if hash ~= 0 then
                    local s = readStruct(isProp and NATIVE.shopProp or NATIVE.shopComponent, hash)
                    entry.label, entry.name, entry.cost, entry.f7, entry.f8 = s.label, nameOf(s.label), s.f5, s.f7, s.f8
                end
            end
            worn[slotKey(slot, isProp)] = entry
        end)
        return worn
    end)

    section(out, 'scan', function()
        local scan = {}
        eachSlot(function(slot, isProp)
            scan[slotKey(slot, isProp)] = detailScan(ped, slot, isProp)
            Wait(0)
        end)
        return scan
    end)

    section(out, 'tags', function()
        local tags = {}
        for _, slot in ipairs({ 11, 8, 4, 6, 7, 3 }) do
            tags[slotKey(slot, false)] = tagTest(ped, slot, false, 40)
        end
        tags[slotKey(0, true)] = tagTest(ped, 0, true, 25)
        return tags
    end)

    -- Base-game names are hardcoded in Rockstar's scripts: are their labels at least loaded?
    section(out, 'baseLabels', function()
        local labels = {}
        for _, label in ipairs({ 'U_FMM_0_0', 'U_FMF_0_0', 'CLO_BBM_U_0_0', 'T_FMM_0_0', 'L_FMM_0_0', 'F_FMM_0_0' }) do
            labels[label] = { exists = DoesTextLabelExist(label), text = GetLabelText(label) }
        end
        return labels
    end)

    -- Does a hidden local ped answer like the player's own ped? (The dump needs one for the other sex.)
    section(out, 'localPed', function()
        local function summary(target)
            local slots = {}
            eachSlot(function(slot, isProp) slots[slotKey(slot, isProp)] = quickScan(target, slot, isProp) end)
            return slots
        end
        local own = summary(ped)
        local sameSex = withLocalPed(male and MALE or FEMALE, summary)
        local otherSex = withLocalPed(male and FEMALE or MALE, summary)
        local matches = true
        if sameSex.error then
            matches = false
        else
            for key, slot in pairs(own) do
                local other = sameSex[key]
                if not other or other.drawables ~= slot.drawables or other.hashed ~= slot.hashed or other.checksum ~= slot.checksum then
                    matches = false
                end
            end
        end
        return { sameSexMatchesOwnPed = matches, own = own, sameSex = sameSex, otherSex = otherSex }
    end)

    -- The game's own "everything the shop sells for this slot" query, and its ready-made outfits.
    section(out, 'queries', function()
        local queries = {}
        local count = nativeInt(NATIVE.apparelQuery, character, 0, -1, false, -1, 11)
        local first = count > 0 and readStruct(NATIVE.queryComponent, 0) or nil
        queries.tops = {
            count = count,
            first = first and {
                hash = hex(first.hash), label = first.label, name = nameOf(first.label), cost = first.f5,
                drawable = first.drawable, texture = first.texture, f7 = first.f7, f8 = first.f8, locate = first.locate,
            } or nil,
        }
        queries.outfits = { p1False = nativeInt(NATIVE.outfitQuery, character, false), p1True = nativeInt(NATIVE.outfitQuery, character, true) }
        return queries
    end)

    -- Collection natives (stable DLC-pack + local index for each drawable), if this client has them.
    section(out, 'collections', function()
        local names = { 'GetPedCollectionsCount', 'GetPedCollectionName', 'GetPedCollectionNameFromDrawable', 'GetPedCollectionLocalIndexFromDrawable' }
        local available = {}
        for _, name in ipairs(names) do available[name] = type(_G[name]) == 'function' end
        local sample
        if available.GetPedCollectionNameFromDrawable and available.GetPedCollectionLocalIndexFromDrawable then
            local last = GetNumberOfPedDrawableVariations(ped, 11) - 1
            sample = {
                drawable = last,
                collection = GetPedCollectionNameFromDrawable(ped, 11, last),
                localIndex = GetPedCollectionLocalIndexFromDrawable(ped, 11, last),
                collections = available.GetPedCollectionsCount and GetPedCollectionsCount(ped) or nil,
            }
        end
        return { available = available, sample = sample }
    end)

    -- Brand banner textures for the menu header.
    section(out, 'banners', function()
        local dicts = { 'shopui_title_lowendfashion', 'shopui_title_lowendfashion2', 'shopui_title_midfashion', 'shopui_title_highendfashion' }
        for _, dict in ipairs(dicts) do RequestStreamedTextureDict(dict, false) end
        local deadline = GetGameTimer() + 3000
        local loaded = {}
        repeat
            local all = true
            for _, dict in ipairs(dicts) do
                loaded[dict] = HasStreamedTextureDictLoaded(dict) and true or false
                all = all and loaded[dict]
            end
            Wait(0)
        until all or GetGameTimer() > deadline
        for _, dict in ipairs(dicts) do SetStreamedTextureDictAsNoLongerNeeded(dict) end
        return loaded
    end)

    out.structReads = structStats
    dev.send(token, 'probe.json', json.encode(out))
    return 1
end
