-- The invitee's side of Invite to Apartment (server/invites.lua). Online lists the invite in the phone's job list
-- and accepting it takes you in; pd_phone's job list has no invites yet, so it comes as a feed message (their
-- PIM_INVAP wording) and, while it is open and the player is outside and free, a help prompt: E accepts.

local LIFETIME = 300000
local open                                  -- { key, from, property, expires }

local function feed(text)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandThefeedPostTicker(false, true)
end

RegisterNetEvent('pd_property:client:invited', function(key, from, property)
    local name = GetLabelText(Prop.nameLabel(property))
    open = { key = key, from = from, property = property, expires = GetGameTimer() + LIFETIME }
    feed(('%s invited you to %s.'):format(from or 'Someone', name ~= 'NULL' and name or 'their apartment'))
end)

CreateThread(function()
    AddTextEntry('PD_INV_ACCEPT', 'Press ~INPUT_CONTEXT~ to accept ~a~\'s invite to their apartment.')
    while true do
        local sleep = 500
        if open and open.expires < GetGameTimer() then open = nil end
        if open and Prop.me.stage == 'outside' and not IsPauseMenuActive() and not IsEntityDead(PlayerPedId())
            and not IsPedInAnyVehicle(PlayerPedId(), false) and not LocalPlayer.state.invBusy and not Prop.gunpointPrompt() then
            sleep = 0
            if (open.after or 0) > GetGameTimer() then goto continue end      -- just refused: the reason is on screen
            BeginTextCommandDisplayHelp('PD_INV_ACCEPT')
            AddTextComponentSubstringPlayerName(open.from or '')
            EndTextCommandDisplayHelp(0, false, false, -1)
            if IsControlJustPressed(0, 51) then
                local invite = open
                invite.after = GetGameTimer() + 5000
                CreateThread(function()
                    local ok, reason = Prop.enterAsGuest(invite.key)
                    invite.after = GetGameTimer() + 5000
                    if reason == 'WANTED' then
                        Prop.help('CUST_APT_WH')            -- still open: lose the stars and accept it then
                        return
                    end
                    if reason == 'DEAD' or reason == 'INSIDE' then return end
                    if open == invite then open = nil end
                    if not ok and reason then feed('That invite is no longer open.') end
                end)
            end
        end
        ::continue::
        Wait(sleep)
    end
end)

-- For pd_interaction: the invite list and sending.
exports('invitePlayers', function() return lib.callback.await('pd_property:invitePlayers', false) end)
exports('invite', function(target) return lib.callback.await('pd_property:invite', false, target) end)
exports('devInvite', function() return open end)
