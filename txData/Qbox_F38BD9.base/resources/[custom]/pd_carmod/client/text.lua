-- The game keeps the car mod shop's own words (the menu titles, "Engine", "EMS Upgrade, Level 1",
-- "Stock Spoiler", "$~1~"...) in the text block MOD_MNU, which is only loaded on request into one of a
-- few shared slots (their LOAD_MENU_ASSETS("MOD_MNU", ...)). Loaded for a visit, let go afterwards.

local BLOCK = 'MOD_MNU'
local SLOTS = 10
local mySlot

local function loadedSlot()
    for slot = 0, SLOTS - 1 do
        if HasThisAdditionalTextLoaded(BLOCK, slot) then return slot end
    end
    return nil
end

--- Makes sure the text block is loaded; returns true when its labels can be read. May Wait().
function Carmod.wantText()
    if loadedSlot() then return true end
    for slot = SLOTS - 1, 0, -1 do -- high slots first: missions and menus take the low ones
        if not HasAdditionalTextLoaded(slot) then
            mySlot = slot
            RequestAdditionalText(BLOCK, slot)
            local deadline = GetGameTimer() + 3000
            while not HasThisAdditionalTextLoaded(BLOCK, slot) and GetGameTimer() < deadline do Wait(0) end
            return HasThisAdditionalTextLoaded(BLOCK, slot)
        end
    end
    return false
end

function Carmod.textReady() return loadedSlot() ~= nil end

function Carmod.doneWithText()
    if mySlot then
        ClearAdditionalText(mySlot, true)
        mySlot = nil
    end
end

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and mySlot then ClearAdditionalText(mySlot, true) end
end)
