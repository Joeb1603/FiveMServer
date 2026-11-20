-- pd_core: local dev only (convar `pd_devbridge`; this file does nothing without it). A second game copy on the
-- same PC (`FiveM.exe -cl2`) has the first one's Rockstar licence: Qbox refuses it ("Duplicate Rockstar License
-- Found") and, let in, would load the first one's character twice. While the convar is true, a connection whose
-- licence is already in use reads as that licence with its last character changed to "z" everywhere in qbx_core,
-- so the second copy is its own player with its own character. Same length, as `users.license` / `license2` are
-- VARCHAR(50) and a licence fills 48 / 49 of it ("_cl2" on the end failed the insert); a real licence is
-- hexadecimal, so it can't collide. Loaded before every other server script of qbx_core.
if GetConvar('pd_devbridge', 'false') ~= 'true' then return end

local native = GetPlayerIdentifierByType
local nativeByIndex = GetPlayerIdentifier
local second = {}                  -- source (as a string) -> true for a second copy, false for the first

local function real(src)
    return native(src, 'license2') or native(src, 'license')
end

local function isSecond(src)
    src = tostring(src)
    if second[src] ~= nil then return second[src] end
    local mine, taken = real(src), false
    for other, sec in pairs(second) do
        if other ~= src and sec == false and real(other) == mine then taken = true end
    end
    for _, other in ipairs(GetPlayers()) do
        if other ~= src and second[other] == nil and real(other) == mine then taken = true end
    end
    second[src] = taken
    return taken
end

local function changed(src, id)
    if id and (id:find('^license:') or id:find('^license2:')) and isSecond(src) then return id:sub(1, -2) .. 'z' end
    return id
end

---@diagnostic disable-next-line: lowercase-global
function GetPlayerIdentifierByType(src, idType)
    return changed(src, native(src, idType))
end

-- qbx_core also lists every identifier by index (its getIdentifiers, which writes the `users` row on connecting):
-- the same change there, or the row is written under the real licence and never found under the changed one.
---@diagnostic disable-next-line: lowercase-global
function GetPlayerIdentifier(src, index)
    return changed(src, nativeByIndex(src, index))
end

-- The connecting (temporary) source becomes the real one: keep what it was decided to be.
AddEventHandler('playerJoining', function(oldId)
    local new, old = tostring(source), tostring(oldId)
    if second[old] ~= nil then second[new], second[old] = second[old], nil end
end)

AddEventHandler('playerDropped', function()
    local src = tostring(source)
    SetTimeout(5000, function() second[src] = nil end)      -- after qbx_core's own handlers have read it
end)
