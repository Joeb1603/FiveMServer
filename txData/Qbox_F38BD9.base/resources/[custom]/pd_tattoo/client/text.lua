-- The game keeps the tattoo parlour's own words ("Press E to browse tattoos", the zone rows, "$~1~"...) in a
-- text block that is only loaded on request, into one of a few shared slots. This module asks for it
-- while the player is near a shop or browsing, and lets it go afterwards.

local BLOCK = 'TAT_MNU'
local SLOTS = 10
local users = 0
local mySlot -- the slot we loaded it into (nil while someone else has it loaded or it isn't loaded)

local function loadedSlot()
    for slot = 0, SLOTS - 1 do
        if HasThisAdditionalTextLoaded(BLOCK, slot) then return slot end
    end
    return nil
end

--- Makes sure the text block is loaded; returns true when its labels can be read. May Wait().
function Tattoo.wantText()
    users = users + 1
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

function Tattoo.doneWithText()
    users = math.max(0, users - 1)
    if users == 0 and mySlot then
        ClearAdditionalText(mySlot, true)
        mySlot = nil
    end
end

--- The game's text for a label, or our English copy when the game has none loaded.
function Tattoo.text(label)
    if not label then return nil end
    if DoesTextLabelExist(label) then return GetLabelText(label) end
    return Tattoo.labels[label]
end

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and mySlot then ClearAdditionalText(mySlot, true) end
end)
