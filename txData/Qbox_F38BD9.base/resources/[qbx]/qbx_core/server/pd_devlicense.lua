-- pd_core: local dev only (convar `pd_devbridge`; this file does nothing without it). A second game copy on the
-- same PC (`FiveM.exe -cl2`) has the first one's Rockstar licence: Qbox refuses it ("Duplicate Rockstar License
-- Found") and, let in, would load the first one's character twice. While the convar is true, a connection whose
-- licence is already in use reads as that licence with "_cl2" on the end everywhere in qbx_core, so the second
-- copy is its own player with its own character. Loaded before every other server script of qbx_core.
if GetConvar('pd_devbridge', 'false') ~= 'true' then return end

local native = GetPlayerIdentifierByType
local suffix = {}                  -- source (as a string) -> '' or '_cl2'

local function real(src)
    return native(src, 'license2') or native(src, 'license')
end

local function suffixOf(src)
    src = tostring(src)
    if suffix[src] then return suffix[src] end
    local mine, taken = real(src), false
    for other, sfx in pairs(suffix) do
        if other ~= src and sfx == '' and real(other) == mine then taken = true end
    end
    for _, other in ipairs(GetPlayers()) do
        if other ~= src and suffix[other] == nil and real(other) == mine then taken = true end
    end
    suffix[src] = taken and '_cl2' or ''
    return suffix[src]
end

---@diagnostic disable-next-line: lowercase-global
function GetPlayerIdentifierByType(src, idType)
    local id = native(src, idType)
    if id and (idType == 'license' or idType == 'license2') then return id .. suffixOf(src) end
    return id
end

-- The connecting (temporary) source becomes the real one: keep what it was decided to be.
AddEventHandler('playerJoining', function(oldId)
    local new, old = tostring(source), tostring(oldId)
    if suffix[old] then suffix[new], suffix[old] = suffix[old], nil end
end)

AddEventHandler('playerDropped', function()
    local src = tostring(source)
    SetTimeout(5000, function() suffix[src] = nil end)      -- after qbx_core's own handlers have read it
end)
