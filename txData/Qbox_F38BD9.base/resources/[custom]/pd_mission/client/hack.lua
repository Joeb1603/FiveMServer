-- The phone hack one of the mission's dialogue triggers starts (their MAINTAIN_PHONE_HACK_MINIGAME: Lester talks
-- the passenger through opening the Fleeca vault on the drive to the bank). The server names the player (the
-- state's `hack`): someone in the hack's vehicle who isn't driving. While it is on, that player holds the phone
-- and plays their circuit game full screen (client/circuit.lua); when the system is hacked the server is told.
-- Out of the vehicle (or dead) the game is put away and starts again from its first board once back in, as theirs.

local Circuit = M.circuit
local playing = false
local phoneOut = false
local last                          -- what the last game here ended as, for the dev export

local function putAway(ped)
    if playing then
        playing = false
        Circuit.stop()
        LocalPlayer.state:set('invBusy', false, true)
        M.hideBars, M.hideText = nil, nil
    end
    if phoneOut then
        phoneOut = false
        if DoesEntityExist(ped) and not IsEntityDead(ped) then ClearPedSecondaryTask(ped) end
    end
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
                if not playing then
                    playing = true
                    LocalPlayer.state:set('invBusy', true, true)
                    M.hideBars, M.hideText = true, true
                    Circuit.start(h.hard)
                end
                DisableAllControlActions(0)                    -- the game has the keys; the car stays where it is
                if Circuit.stuck() then
                    print('^3[pd_mission] the hacking game did not load: trying again^7')
                    putAway(ped)
                    Wait(3000)
                elseif Circuit.frame() == 'done' then
                    last = Circuit.dev()
                    last.result = 'pass'
                    TriggerServerEvent('pd_mission:server:hack', 'pass')
                    putAway(ped)
                    Wait(1500)                                 -- until the server's state says the hack is over
                end
            else
                putAway(ped)
            end
            Wait(0)
        else
            if playing or phoneOut then putAway(PlayerPedId()) end
            Wait(300)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then putAway(PlayerPedId()) end
end)

exports('devHack', function(set)
    return { hack = M.state and M.state.hack, playing = playing, game = Circuit.dev(set), last = last, result = M.state and M.state.hackLast }
end)
