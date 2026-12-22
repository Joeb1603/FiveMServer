-- Glue between the C# CharacterCreator and Qbox / illenium-appearance.

local ANIM_DICT = 'mp_character_creation@customise@male_a'

-- Fired by the creator when the board is handed over (ported from basic-gamemode).
AddEventHandler('mugshotIntro', function()
    lib.requestAnimDict(ANIM_DICT)
    TaskPlayAnim(PlayerPedId(), ANIM_DICT, 'intro', 1.0, 0, 7000, 0, 1, false, false, false)
end)

-- Fired by the creator when the sex changes and the board is re-created.
AddEventHandler('holdSign', function()
    lib.requestAnimDict(ANIM_DICT)
    TaskPlayAnim(PlayerPedId(), ANIM_DICT, 'loop', 8.0, -8.0, -1, 49, 0, false, false, false)
end)

local function capitalise(str)
    return (str:gsub("(%w)([%w']*)", function(first, rest)
        return first:upper() .. rest:lower()
    end))
end

local function validName(str)
    return type(str) == 'string' and #str >= 1 and #str <= 30 and str:match("^[A-Za-z][A-Za-z '%-]*$") ~= nil
end

-- The creator's "Name" item asks for a name; answer with CharacterCreator:setName (nil, nil = cancelled).
AddEventHandler('pd_core:requestName', function(currentFirst, currentLast)
    CreateThread(function()
        while true do
            local input = lib.inputDialog('Character name', {
                { type = 'input', label = 'First name', required = true, default = currentFirst ~= '' and currentFirst or nil, icon = 'user-pen' },
                { type = 'input', label = 'Last name', required = true, default = currentLast ~= '' and currentLast or nil, icon = 'user-pen' },
            })

            if not input then
                TriggerEvent('CharacterCreator:setName', nil, nil)
                return
            end

            local first, last = (input[1] or ''):gsub('^%s+', ''):gsub('%s+$', ''), (input[2] or ''):gsub('^%s+', ''):gsub('%s+$', '')
            if validName(first) and validName(last) then
                TriggerEvent('CharacterCreator:setName', capitalise(first), capitalise(last))
                return
            end

            PDNotice(false, "Names can only use letters, spaces, - and ' (max 30).")
            currentFirst, currentLast = first, last
        end
    end)
end)

local finishing = false

---@param firstname string
---@param lastname string
---@param gender integer 0 = male, 1 = female
AddEventHandler('CharacterCreator:finished', function(firstname, lastname, gender)
    if finishing or not PD.inCreator then return end
    finishing = true

    PD.fadeOut(500)

    local newData
    if PD.lookFor then
        -- The character is there already, only its look is missing (client/join.lua): its name stays.
        newData = PD.login(PD.lookFor)
        if not newData then
            finishing = false
            TriggerServerEvent('pd_core:server:joinFailed')
            return
        end
    else
        newData = lib.callback.await('qbx_core:server:createCharacter', false, {
            firstname = capitalise(firstname or ''),
            lastname = capitalise(lastname or ''),
            nationality = PD.config.defaultNationality,
            gender = gender or 0,
            birthdate = PD.config.defaultBirthdate, -- not asked for; Qbox requires one
        })
    end

    if not newData then
        -- Server refused (bad name etc). Put them back in the creator.
        PDNotice(false, 'Could not create that character, try a different name.')
        finishing = false
        PD.fadeIn(250)
        TriggerEvent('OpenCharacterCreator')
        return
    end

    -- Save the look the player built, read straight off the ped.
    local appearance = exports['illenium-appearance']:getPedAppearance(PlayerPedId())
    -- Until it is there: illenium re-reads it on OnPlayerLoaded. Sent again if the write failed; if it never lands
    -- they play on in the look they made, and are asked for it again on the next join.
    for _ = 1, 5 do
        TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
        Wait(500)
        if PD.hasLook() then break end
        Wait(1000)
    end
    PD.lookFor = nil

    PD.inCreator = false
    TriggerServerEvent('pd_core:server:creator', false)
    SetEntityInvincible(PlayerPedId(), false)
    PD.spawnAtPd()
    finishing = false
end)
