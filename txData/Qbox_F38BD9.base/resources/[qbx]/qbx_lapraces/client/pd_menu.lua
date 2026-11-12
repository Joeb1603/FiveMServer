-- pd_core: ox_lib front end for qbx_lapraces. The resource was written for the qb-phone racing
-- app, which this server doesn't have (NPWD), so there was no way to create, set up, join or
-- start a race. /races opens this menu; it only calls the resource's existing server events and
-- callbacks, which do all the validation.

local function myCitizenId()
    local data = exports.qbx_core:GetPlayerData()
    return data and data.citizenid
end

local function fmtTime(seconds)
    seconds = tonumber(seconds)
    if not seconds then return '-' end
    return ('%d:%02d'):format(math.floor(seconds / 60), math.floor(seconds % 60))
end

local function notify(msg, kind)
    exports.qbx_core:Notify(msg, kind or 'inform')
end

-- qb-phone notifications (racer joined, new record, ...) had no receiver.
RegisterNetEvent('qb-phone:client:RaceNotify', function(msg) notify(msg) end)

local openRacesMenu

local function createTrack()
    local input = lib.inputDialog('Create track', {
        { type = 'input', label = 'Track name', description = '3-50 characters', required = true, min = 3, max = 50 },
    })
    if not input or not input[1] then return end
    local name = input[1]
    local authorised, available = lib.callback.await('qb-lapraces:server:IsAuthorizedToCreateRaces', false, name)
    if not authorised then return notify('Only admins can create tracks', 'error') end
    if not available then return notify('That track name is taken', 'error') end
    TriggerServerEvent('qb-lapraces:server:CreateLapRace', name)
    notify('Editor started: follow the on-screen keys to place checkpoints, then save', 'success')
end

local function setupRace()
    local tracks = lib.callback.await('qb-lapraces:server:GetListedRaces', false) or {}
    local options = {}
    for raceId, track in pairs(tracks) do
        local record = track.Records and track.Records.Time and
            ('Record %s by %s %s'):format(fmtTime(track.Records.Time), track.Records.Holder and track.Records.Holder[1] or '?', track.Records.Holder and track.Records.Holder[2] or '')
        options[#options + 1] = {
            title = track.RaceName,
            description = ('%dm, %d checkpoints%s%s'):format(track.Distance or 0, #(track.Checkpoints or {}),
                record and (', ' .. record) or '', (track.Waiting or track.Started) and ' (in use)' or ''),
            disabled = track.Waiting or track.Started,
            onSelect = function()
                local input = lib.inputDialog(track.RaceName, {
                    { type = 'number', label = 'Laps (0 = sprint, start to finish)', default = 1, min = 0, max = 50, required = true },
                })
                if not input then return end
                TriggerServerEvent('qb-lapraces:server:SetupRace', raceId, math.floor(input[1] or 0))
                SetNewWaypoint(track.Checkpoints[1].coords.x, track.Checkpoints[1].coords.y)
                notify('Race set up. Join it, drive to the start (waypoint), then Start my race', 'success')
            end,
        }
    end
    if #options == 0 then options[1] = { title = 'No tracks yet', description = 'Create one first', disabled = true } end
    lib.registerContext({ id = 'pd_races_setup', title = 'Set up a race', menu = 'pd_races', options = options })
    lib.showContext('pd_races_setup')
end

local function joinRace()
    local races = lib.callback.await('qb-lapraces:server:GetRaces', false) or {}
    local options = {}
    for _, race in pairs(races) do
        local data = race.RaceData or {}
        local racers = 0
        for _ in pairs(data.Racers or {}) do racers += 1 end
        options[#options + 1] = {
            title = data.RaceName or race.RaceId,
            description = ('%s, %d racer(s)%s'):format(race.Laps == 0 and 'sprint' or (race.Laps .. ' lap(s)'), racers, data.Started and ', started' or ''),
            disabled = data.Started,
            onSelect = function()
                TriggerServerEvent('qb-lapraces:server:JoinRace', { RaceId = race.RaceId })
                local cp = data.Checkpoints and data.Checkpoints[1]
                if cp then SetNewWaypoint(cp.coords.x, cp.coords.y) end
            end,
        }
    end
    if #options == 0 then options[1] = { title = 'No open races', description = 'Set one up first', disabled = true } end
    lib.registerContext({ id = 'pd_races_join', title = 'Join a race', menu = 'pd_races', options = options })
    lib.showContext('pd_races_join')
end

local function myOpenRace()
    local cid = myCitizenId()
    for _, race in pairs(lib.callback.await('qb-lapraces:server:GetRaces', false) or {}) do
        if race.SetupCitizenId == cid then return race end
    end
end

openRacesMenu = function()
    local inRace = exports.qbx_lapraces:IsInRace()
    local mine = myOpenRace()
    lib.registerContext({
        id = 'pd_races',
        title = 'Lap races',
        options = {
            { title = 'Create track', description = 'Admins only. Opens the checkpoint editor', icon = 'pen-ruler', onSelect = createTrack },
            { title = 'Set up a race', description = 'Open a race on a saved track for 5 minutes', icon = 'flag', onSelect = setupRace, disabled = mine ~= nil },
            { title = 'Join a race', icon = 'right-to-bracket', onSelect = joinRace, disabled = inRace },
            {
                title = 'Start my race', description = mine and ((mine.RaceData and mine.RaceData.RaceName or '') .. ': racers must be within 125m of the start') or 'You have no open race',
                icon = 'play', disabled = not mine,
                onSelect = function() TriggerServerEvent('qb-lapraces:server:StartRace', mine.RaceId) end,
            },
            {
                title = 'Cancel my race', icon = 'ban', disabled = not mine,
                onSelect = function() TriggerServerEvent('qb-lapraces:server:CancelRace', mine.RaceId) end,
            },
            {
                title = 'Leave race', icon = 'right-from-bracket', disabled = not inRace,
                onSelect = function() TriggerServerEvent('qb-lapraces:server:LeaveRace') end,
            },
        },
    })
    lib.showContext('pd_races')
end

RegisterCommand('races', function() openRacesMenu() end, false)
TriggerEvent('chat:addSuggestion', '/races', 'Lap races: create tracks, set up, join and start races')

exports('OpenRacesMenu', function() openRacesMenu() end)
