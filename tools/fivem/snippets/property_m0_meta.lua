-- M0 (pd_property): does GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK answer in FiveM?
-- Rockstar's apartments keep every inside position (beds, exits, garage spots...) per base shell in
-- metadata blocks: 0 high-end base, 1 heists-era high-end, 2/3 stilt houses, 4 custom apartments.
-- Prefix BLOCKS='0,1,2,3,4' and MAXEL=1013 to change what is asked. Returns per block how many
-- elements answered, plus a few samples (element 3 is the shell's midpoint).
local HASH = 0x8fbc59b07727a89e
local blocks = {}
for b in (BLOCKS or '0,1,2,3,4,5,6,7,8,9'):gmatch('%d+') do blocks[#blocks + 1] = tonumber(b) end
local maxEl = MAXEL or 1013
BLOCKS, MAXEL = nil, nil

local out = {}
for _, block in ipairs(blocks) do
    local ok, samples, first, last = 0, {}, nil, nil
    for el = 0, maxEl do
        local found, loc, rot = Citizen.InvokeNative(HASH, Citizen.PointerValueVector(), Citizen.PointerValueVector(),
            el, block, Citizen.ReturnResultAnyway())
        if found and found ~= 0 then
            ok = ok + 1
            first = first or el
            last = el
            if el == 1 or el == 3 or (#samples < 4 and el > 3) then
                samples[#samples + 1] = { el = el, loc = loc, rot = rot }
            end
        end
    end
    out[#out + 1] = { block = block, answered = ok, first = first, last = last, samples = samples }
end
return out
