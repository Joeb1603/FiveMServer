-- Tops whose JACKET variant opens or closes (pd_interaction's Jacket row): drawable -> the variant drawable.
local function u(v) return (v or 0) & 0xFFFFFFFF end
local function has(hash, tag) local r = Citizen.InvokeNative(0x341DE7ED1D2A1BFD, hash, GetHashKey(tag), 0, Citizen.ReturnResultAnyway()) return r == true or r == 1 end
local ped, out = PlayerPedId(), {}
for d = 0, GetNumberOfPedDrawableVariations(ped, 11) - 1 do
    local h = u(GetHashNameForComponent(ped, 11, d, 0))
    if h ~= 0 and has(h, 'JACKET') and not has(h, 'LOW2_OPEN_CHECK') then
        local n = Citizen.InvokeNative(0xC17AD0E5752BECDA, h, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) or 0
        for i = 0, n - 1 do
            local vh, _, kind = Citizen.InvokeNative(0x6E11F282F11863B6, h, i, Citizen.PointerValueInt(), Citizen.PointerValueInt(), Citizen.PointerValueInt())
            vh = u(vh)
            if kind == 11 and vh ~= 0 and vh ~= u(GetHashKey('0')) and has(vh, 'JACKET') and has(vh, 'OPEN_JACKET') ~= has(h, 'OPEN_JACKET') then
                out[#out + 1] = d
                break
            end
        end
    end
    if #out >= 6 then break end
end
return out
