-- The phone hack one of the mission's dialogue triggers starts (their MAINTAIN_PHONE_HACK_MINIGAME: Lester talks
-- the passenger through opening the Fleeca vault on the drive to the bank). The server names the player (the
-- state's `hack`): someone in the hack's vehicle who isn't driving. While it is on, that player holds the phone.
-- Their game on the phone's screen (the circuit, hacking_public.sch) is not built yet: a hold of E stands in.

local INPUT_CONTEXT = 51
local HOLD_MS = 8000                -- the stand-in's hold
local started                       -- when the hold began
local phoneOut = false
local last                          -- 'pass' / nil, for the dev export

local function help(text)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function putAway(ped)
    if phoneOut then
        phoneOut = false
        if DoesEntityExist(ped) and not IsEntityDead(ped) then ClearPedSecondaryTask(ped) end
    end
    started, M.hackBar = nil, nil
end

CreateThread(function()
    while true do
        local s = M.state
        local h = s and s.phase == 'running' and s.hack
        if h and h.player == GetPlayerServerId(PlayerId()) then
            local ped = PlayerPedId()
            if IsPedSittingInAnyVehicle(ped) and not IsEntityDead(ped) then
                -- Theirs: the phone in the hand, held as for texting, for as long as the hack is on.
                if not IsPedRunningMobilePhoneTask(ped) then
                    TaskUseMobilePhone(ped, true, 1)
                    phoneOut = true
                end
                DisableControlAction(0, 68, true)              -- no aiming out of the car meanwhile
                if not started then
                    help('Hold ~INPUT_CONTEXT~ to hack the vault door.')
                    if IsControlPressed(0, INPUT_CONTEXT) then started = GetGameTimer() end
                elseif not IsControlPressed(0, INPUT_CONTEXT) then
                    started, M.hackBar = nil, nil
                else
                    local done = (GetGameTimer() - started) / HOLD_MS
                    M.hackBar = { label = 'HACKING', value = ('%d%%'):format(math.min(100, math.floor(done * 100))) }
                    if done >= 1.0 then
                        last = 'pass'
                        TriggerServerEvent('pd_mission:server:hack', 'pass')
                        putAway(ped)
                        Wait(1500)                             -- until the server's state says the hack is over
                    end
                end
            else
                putAway(ped)
            end
            Wait(0)
        else
            if phoneOut or started then putAway(PlayerPedId()) end
            Wait(300)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then putAway(PlayerPedId()) end
end)

exports('devHack', function()
    return { hack = M.state and M.state.hack, started = started, last = last, result = M.state and M.state.hackLast }
end)
