-- What the local player does for the rules that aren't "be somewhere": put a mask on (their GET_MASKS), break an
-- object (their KILL on objects: the cameras), work at an object (their MINIGAME: the built ones are M.games, in
-- their own files; a hold stands in for the rest). The server decides what counts; this only reports.

local L = Mission.LOGIC
local INPUT_CONTEXT = 51
local MASK_SLOT = 1
local MASK = { drawable = 37, texture = 0 }      -- the Scruffy Balaclava (a heist mask, the same numbers for both sexes)
-- The holds that stand in for their minigames and the phone photo: what, how near, how long, the words.
local WORKS = {
    { kind = 'objects', logic = 'MINIGAME', range = 2.0, ms = 10000, help = 'Hold ~INPUT_CONTEXT~ to work on it.', bar = 'WORKING', onFoot = true },
    { kind = 'vehicles', logic = 'PHOTO', range = 20.0, ms = 2000, help = 'Hold ~INPUT_CONTEXT~ to photograph the vehicle.', bar = 'PHOTO' },
}

-- What a hold is called, by the minigame it stands in for (the mission data's `minigame`).
local GAME_WORDS = {
    DRILLING = { 'Hold ~INPUT_CONTEXT~ to drill.', 'DRILL' },
    BLOW_DOOR = { 'Hold ~INPUT_CONTEXT~ to plant the thermal charge.', 'CHARGE' },
    CASH_GRAB = { 'Hold ~INPUT_CONTEXT~ to grab the cash.', 'CASH' },
    HACK_COMPUTER = { 'Hold ~INPUT_CONTEXT~ to hack the computer.', 'HACK' },
    HACK_COMPUTER2 = { 'Hold ~INPUT_CONTEXT~ to hack the computer.', 'HACK' },
    HUMANE_LABS_SYNC = { 'Hold ~INPUT_CONTEXT~ to use the keycard.', 'KEYCARD' },
}

local before                        -- the mask worn before ours, to put back when the run ends: { drawable, texture }
local reportedMask                  -- what the server was last told
local broken = {}                   -- object index -> reported broken
local work                          -- { i, started } while the hold is on

local function help(text)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function objective(logic, kind)
    for _, ob in ipairs(M.state.objectives or {}) do
        if ob.logic == logic and ob.kind == kind and not ob.done then return ob end
    end
end

--- The nearest thing the rule wants done of this kind: the one being worked at while it lasts, and not one another
--- player is at (a bot hands its over).
local function nearestObjective(logic, kind, ped)
    local best, bestE, bestD
    local here, me = GetEntityCoords(ped), M.serverId()
    for _, ob in ipairs(M.state.objectives or {}) do
        if ob.logic == logic and ob.kind == kind and not ob.done then
            local e = M.entity(kind, ob.i)
            local who = M.state.working and M.state.working[kind .. ob.i]
            if e and work and work.kind == kind and work.i == ob.i then return ob, e end
            if e and not (type(who) == 'number' and who > 0 and who ~= me) then
                local dist = #(GetEntityCoords(e) - here)
                if not bestD or dist < bestD then best, bestE, bestD = ob, e, dist end
            end
        end
    end
    return best, bestE
end

local function masks(ped)
    local wearing = GetPedDrawableVariation(ped, MASK_SLOT) > 0
    if wearing ~= reportedMask then
        reportedMask = wearing
        TriggerServerEvent('pd_mission:server:mask', wearing)
    end
    if wearing or not objective(L.GET_MASKS, 'playerRules') then return end
    help('Press ~INPUT_CONTEXT~ to put on your mask.')
    if IsControlJustPressed(0, INPUT_CONTEXT) then
        before = before or { GetPedDrawableVariation(ped, MASK_SLOT), GetPedTextureVariation(ped, MASK_SLOT) }
        SetPedComponentVariation(ped, MASK_SLOT, MASK.drawable, MASK.texture, 0)
    end
end

local function unmask()
    if before and DoesEntityExist(PlayerPedId()) then
        SetPedComponentVariation(PlayerPedId(), MASK_SLOT, before[1], before[2], 0)
    end
    before, reportedMask = nil, nil
end

local FRAGILE_HEALTH = 30           -- one or two pistol rounds (a script-made camera starts at 1000 and never breaks apart)

--- Is this object something a team has to destroy at some rule (their KILL on an object: the cameras)?
local function toDestroy(i)
    local d = M.mission and M.mission.objects[i + 1]
    for _, chain in ipairs(d and d.chain or {}) do
        for _, entry in ipairs(chain) do
            if entry[2] == L.KILL then return true end
        end
    end
    return false
end

--- Mission objects this client sees broken (shot cameras): told to the server once each. Objects to destroy are
--- made easy to break by whoever owns them, once (the state bag says it was done, for the next owner).
local function watchObjects()
    for idx in pairs(M.state.net.objects or {}) do
        local i = tonumber(idx)
        if not broken[i] then
            local e = M.entity('objects', i)
            if e and toDestroy(i) and not Entity(e).state.pdMissionFragile and NetworkHasControlOfEntity(e) then
                SetEntityHealth(e, FRAGILE_HEALTH)
                Entity(e).state:set('pdMissionFragile', true, true)
            end
            -- A carried object (state bag pdMissionCarried) is out of sight until it is put down: its owner hides it.
            if e and NetworkHasControlOfEntity(e) then
                local carried = Entity(e).state.pdMissionCarried and true or false
                local visible = IsEntityVisible(e) and true or false
                if visible == carried then
                    SetEntityVisible(e, not carried, false)
                    SetEntityCollision(e, not carried, not carried)
                end
            end
            if e and (HasObjectBeenBroken(e) or GetEntityHealth(e) <= 0) then
                broken[i] = true
                TriggerServerEvent('pd_mission:server:broken', i)
            end
        end
    end
end

local refusedUntil = 0

-- The server's answer to a hold that began: no means somebody else is at it (or it isn't close enough any more).
RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if ok or not work or work.kind ~= kind or work.i ~= i then return end
    work, M.extraBars = nil, nil
    refusedUntil = GetGameTimer() + 3000
end)

local function working(ped)
    local w, ob, e
    for _, cand in ipairs(WORKS) do
        ob, e = nearestObjective(L[cand.logic], cand.kind, ped)
        if e then w = cand break end
    end
    -- An object whose minigame is built (client/drill.lua...) is that minigame's from here on.
    local data = w and w.kind == 'objects' and M.mission and M.mission.objects[ob.i + 1]
    local game = data and M.games and (data.container and M.games.CONTAINER_LOCK or data.minigame and M.games[data.minigame])
    if game then
        work, M.extraBars = nil, nil
        return game.tick(ped, ob, e)
    end
    local near = w and #(GetEntityCoords(ped) - GetEntityCoords(e)) <= w.range and not (w.onFoot and IsPedInAnyVehicle(ped, false))
    if not near then
        if work then TriggerServerEvent('pd_mission:server:work', work.i, 'stop', work.kind) end
        work, M.extraBars = nil, nil
        return
    end
    local words = data and GAME_WORDS[data.minigame]
    if not work then
        if GetGameTimer() < refusedUntil then help('Someone else is already doing that.') return end
        help(words and words[1] or w.help)
        if IsControlPressed(0, INPUT_CONTEXT) then
            work = { i = ob.i, kind = w.kind, started = GetGameTimer() }
            TriggerServerEvent('pd_mission:server:work', ob.i, 'start', w.kind)
        end
        return
    end
    local done = (GetGameTimer() - work.started) / w.ms
    if not IsControlPressed(0, INPUT_CONTEXT) then
        TriggerServerEvent('pd_mission:server:work', work.i, 'stop', work.kind)
        work, M.extraBars = nil, nil
    elseif done >= 1.0 then
        TriggerServerEvent('pd_mission:server:work', work.i, 'done', work.kind)
        work, M.extraBars = nil, nil
    else
        M.extraBars = { { label = words and words[2] or w.bar, value = ('%d%%'):format(math.floor(done * 100)) } }
    end
end

CreateThread(function()
    local lastWatch = 0
    while true do
        local s = M.state
        if s and s.phase == 'running' then
            local ped = PlayerPedId()
            masks(ped)
            working(ped)
            if GetGameTimer() - lastWatch > 400 then
                lastWatch = GetGameTimer()
                watchObjects()
            end
            Wait(0)
        else
            if next(broken) or work then broken, work, M.extraBars = {}, nil, nil end
            -- (the mask stays on through a fail: a retry can start past the rule that asks for it)
            if before and not s then unmask() end
            reportedMask = nil
            Wait(300)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then unmask() end
end)
