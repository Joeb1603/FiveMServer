-- Tops and helmets the interaction menu's Hood, Jacket and Helmet Visor rows can switch (pd_interaction's
-- client/style.lua asks the same game data): the first few of each on the player's body.
local function u(v) return (v or 0) & 0xFFFFFFFF end
local function has(hash, tag, kind)
    local r = Citizen.InvokeNative(0x341DE7ED1D2A1BFD, hash, GetHashKey(tag), kind or 0, Citizen.ReturnResultAnyway())
    return r == true or r == 1
end
local function variants(native, hash)
    return Citizen.InvokeNative(native, hash, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
end
local ped = PlayerPedId()
local hoods, jackets, helmets = {}, {}, {}
for d = 0, GetNumberOfPedDrawableVariations(ped, 11) - 1 do
    local h = u(GetHashNameForComponent(ped, 11, d, 0))
    if h ~= 0 and variants(0xC17AD0E5752BECDA, h) > 0 then
        if #hoods < 4 and has(h, 'HOODED_JACKET') and not has(h, 'HOOD_UP') and not has(h, 'HOOD_TUCKED') then hoods[#hoods + 1] = d end
        if #jackets < 4 and has(h, 'JACKET') and not has(h, 'OPEN_JACKET') and not has(h, 'LOW2_OPEN_CHECK') then jackets[#jackets + 1] = d end
    end
end
for d = 0, GetNumberOfPedPropDrawableVariations(ped, 0) - 1 do
    local h = u(GetHashNameForProp(ped, 0, d, 0))
    if #helmets < 4 and h ~= 0 and has(h, 'HELMET', 1) and variants(0xD40AAC51E8E4C663, h) > 0 then helmets[#helmets + 1] = d end
end
return { hoods = hoods, jackets = jackets, helmets = helmets }
