-- The game's own words for missions are in text blocks that are only loaded on request (their mission controller
-- asks for MC_PLAY: "Lose the Cops."; and HACK: the minigames' help). They are loaded while a run is on, each into
-- a slot nobody uses, and let go when it ends.

local BLOCKS = { 'MC_PLAY', 'HACK' }
local SLOTS = 10
local mine = {}                     -- block -> the slot we loaded it into

local function loadedSlot(block)
    for slot = 0, SLOTS - 1 do
        if HasThisAdditionalTextLoaded(block, slot) then return slot end
    end
end

local function load()
    for _, block in ipairs(BLOCKS) do
        if not loadedSlot(block) then
            for slot = SLOTS - 1, 0, -1 do              -- high slots first: the shops' menus do the same
                if not HasAdditionalTextLoaded(slot) then
                    mine[block] = slot
                    RequestAdditionalText(block, slot)
                    local deadline = GetGameTimer() + 3000
                    while not HasThisAdditionalTextLoaded(block, slot) and GetGameTimer() < deadline do Wait(0) end
                    break
                end
            end
        end
    end
end

local function release()
    for block, slot in pairs(mine) do
        ClearAdditionalText(slot, true)
        mine[block] = nil
    end
end

--- The game's text for a label, or `fallback` while its block isn't loaded.
function M.label(label, fallback)
    if DoesTextLabelExist(label) then return GetLabelText(label) end
    return fallback
end

CreateThread(function()
    local loaded = false
    while true do
        local on = M.state ~= nil
        if on and not loaded then
            load()
            loaded = true
        elseif not on and loaded then
            release()
            loaded = false
        end
        Wait(500)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then release() end
end)
