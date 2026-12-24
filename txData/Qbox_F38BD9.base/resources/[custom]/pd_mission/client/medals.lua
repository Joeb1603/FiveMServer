-- What this player's game counts for the medals on the results screen (server/medals.lua): kills, headshots, shots and
-- hits, bystanders killed, stars lost, and how the heist's own vehicle was driven. Kills also for the bots this game runs.
-- Sent once an attempt, as the run is passed or failed.

local tally                          -- { sid, by = { [0 or a bot's id] = counts }, shots, hits }
local counted = {}                   -- the dead already counted (entity -> true)
local sent

local HEAD = 31086
local COPS = { [6] = true, [27] = true, [29] = true }        -- PED_TYPE_COP, SWAT, ARMY

local function stat(name)
    local ok, n = StatGetInt(joaat(name), -1)
    return ok and n or 0
end

local function begin(sid)
    tally = { sid = sid, by = {}, shots = stat('MP0_SHOTS'), hits = stat('MP0_HITS') }
    counted = {}
end

local function count(who, what, n)
    local x = tally.by[who] or {}
    tally.by[who] = x
    x[what] = (x[what] or 0) + (n or 1)
end

--- Whose kill: 0 for this player, a bot's id for one this game runs, else nil. (The vehicle they drive counts.)
local function whose(e)
    if not e or e == 0 or not DoesEntityExist(e) then return nil end
    if IsEntityAVehicle(e) then e = GetPedInVehicleSeat(e, -1) end
    if e == 0 then return nil end
    if e == PlayerPedId() then return 0 end
    local bot = not IsPedAPlayer(e) and NetworkGetEntityIsNetworked(e) and Entity(e).state.pdBot
    return bot and NetworkHasControlOfEntity(e) and bot.id or nil
end

local function hostile(tag)
    if tag.kind ~= 'peds' then return true end                -- (a chase's)
    for _, rel in ipairs(tag.relation or {}) do
        if rel == Mission.RELATION.HATE or rel == Mission.RELATION.DISLIKE then return true end
    end
    return false
end

AddEventHandler('gameEventTriggered', function(name, args)
    if name ~= 'CEventNetworkEntityDamage' or not tally or not M.state or M.state.phase ~= 'running' then return end
    local victim, fatal = args[1], args[6]
    if fatal ~= 1 and fatal ~= true or counted[victim] or not IsEntityAPed(victim) or IsPedAPlayer(victim) then return end
    local who = whose(args[2])
    if not who then return end
    counted[victim] = true
    local state = NetworkGetEntityIsNetworked(victim) and Entity(victim).state
    local tag = state and state.pdMission
    if tag and tag.kind == 'bots' then return end
    if tag then count(who, hostile(tag) and 'kills' or 'civilians')
    elseif COPS[GetPedType(victim)] then count(who, 'cops')
    else return count(who, 'civilians') end
    local hit, bone = GetPedLastDamageBone(victim)
    if hit and bone == HEAD then count(who, 'headshots') end
end)

--- The heist's own vehicle at this player's wheel: the time on the move, and what it loses of its health.
local function driving(s, ms, was)
    local track = M.mission and M.mission.track
    local ped = PlayerPedId()
    local veh = track and GetVehiclePedIsIn(ped, false) or 0
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped then return nil end
    for _, i in ipairs(track.vehicles or {}) do
        if s.net and M.entity('vehicles', i) == veh then
            local health = math.max(0, GetEntityHealth(veh)) / math.max(1, GetEntityMaxHealth(veh)) * 100
            if GetEntitySpeed(veh) > 1.0 then count(0, 'driveMs', ms) end
            if was and was.veh == veh and health < was.health then count(0, 'damage', was.health - health) end
            return { veh = veh, health = health }
        end
    end
end

CreateThread(function()
    local last, drove, wanted = GetGameTimer(), nil, nil
    while true do
        Wait(250)
        local now, s = GetGameTimer(), M.state
        local ms = now - last
        last = now
        if s and not s.watch then
            if not tally or tally.sid ~= s.sid then begin(s.sid) end
            if s.phase == 'running' then
                drove = driving(s, ms, drove)
                local stars = GetPlayerWantedLevel(PlayerId()) > 0
                if stars and not wanted then wanted = now
                elseif wanted and not stars then
                    if not IsEntityDead(PlayerPedId()) then
                        count(0, 'lost')
                        count(0, 'wantedMs', now - wanted)
                    end
                    wanted = nil
                end
            elseif (s.phase == 'passed' or s.phase == 'failed') and sent ~= M.runKey(s) then
                sent = M.runKey(s)
                count(0, 'shots', math.max(0, stat('MP0_SHOTS') - tally.shots))
                count(0, 'hits', math.max(0, stat('MP0_HITS') - tally.hits))
                local list = {}
                for who, x in pairs(tally.by) do
                    x.who = who
                    list[#list + 1] = x
                end
                TriggerServerEvent('pd_mission:server:tally', list)
                begin(s.sid)
                drove, wanted = nil, nil
            end
        elseif not s then
            tally, drove, wanted = nil, nil, nil
        end
    end
end)

exports('devTally', function() return tally end)
