-- The buzzer (server/buzzer.lua). The visitor's side: the buzz, then let in (as a guest) or told that nobody
-- answered. The owner's, as AM_MP_PROPERTY_INT's MAINTAIN_BUZZER: the buzzer sounds at the door with their help
-- "Someone is buzzing your Apartment. Walk to the door to answer the buzzer." (again every 20 s, three times), and
-- the exit menu at the door has a row to let each visitor in and one to turn them away.

local REMIND_MS, REMINDERS = 20000, 3
local visitors = {}                 -- who waits at my door: { src, name, at, shown }

Buzzer = {}

local function feed(text)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandThefeedPostTicker(false, true)
end

--- Buzzing another player's apartment, from the building's menu (client/exterior.lua).
function Prop.buzz(serverId, property, entIndex)
    PlaySoundFrontend(-1, 'DOOR_BUZZ', 'MP_PLAYER_APARTMENT', false)
    Prop.me.buzzerCooldown = GetGameTimer() + 5000
    Prop.me.buzzerHeld = true
    TriggerServerEvent('pd_property:server:buzz', serverId, property, entIndex)
end

RegisterNetEvent('pd_property:client:buzzAnswer', function(letIn, what)
    if letIn then
        CreateThread(function() Prop.enterAsGuest(what) end)
    else
        feed(what == 'REFUSED' and 'You were not let in.' or 'Nobody answered the door.')
    end
end)

-- ---- the owner ----------------------------------------------------------------------------------------

local function doorAt()
    local p = Prop.me.property and Prop.prop(Prop.me.property)
    local exit = p and p.house and p.house.exits and p.house.exits['0']
    local l = exit and exit.autoexitloc
    if l and not Prop.isZero(l.vpos1) then return (Prop.vec(l.vpos1) + Prop.vec(l.vpos2)) / 2 end
    return GetEntityCoords(PlayerPedId())
end

RegisterNetEvent('pd_property:client:buzzed', function(src, name)
    if Prop.me.stage == 'outside' then return end
    visitors[#visitors + 1] = { src = src, name = name or '?', at = GetGameTimer(), shown = 0 }
    local at = doorAt()
    PlaySoundFromCoord(-1, 'DOOR_BUZZ', at.x, at.y, at.z, 'MP_PLAYER_APARTMENT', false, 0, false)
end)

local function forget(src)
    for i = #visitors, 1, -1 do if visitors[i].src == src then table.remove(visitors, i) end end
end
RegisterNetEvent('pd_property:client:buzzStopped', forget)

CreateThread(function()
    while true do
        Wait(250)
        if #visitors > 0 then
            if Prop.me.stage == 'outside' then
                visitors = {}
            elseif Prop.me.stage == 'inside' then
                local v = visitors[#visitors]
                if v.shown < REMINDERS and GetGameTimer() >= v.at + v.shown * REMIND_MS then
                    v.shown = v.shown + 1
                    Prop.help(Prop.me.property and Prop.isGarageOnly(Prop.me.property) and 'MP_PROP_BUZZ0b' or 'MP_PROP_BUZZ0')
                end
            end
        end
    end
end)

--- The exit menu's rows for whoever waits (client/interior.lua): { { text, answer = fn }, ... }.
function Buzzer.rows()
    local out = {}
    for _, v in ipairs(visitors) do
        for _, letIn in ipairs({ true, false }) do
            out[#out + 1] = {
                text = (letIn and 'Let %s in' or 'Turn %s away'):format(v.name),
                answer = function()
                    TriggerServerEvent('pd_property:server:buzzAnswer', v.src, letIn)
                    forget(v.src)
                end,
            }
        end
    end
    return out
end
