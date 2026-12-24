-- The crew's other players: on the map wherever they are, as Online shows them, and their names over their heads.
-- (Bots have theirs in client/bots.lua.)

local BLUE, SCALE = 3, 0.8
local NAME, HEALTH = 0, 2                    -- MP_TAG_GAMER_NAME, MP_TAG_HEALTH_ARMOUR
local NAME_RANGE = 100.0
local blips, tags = {}, {}                   -- server id -> { b, e }; server id -> { tag, ped }

--- Is a team kept off my team's map on the rule it is on (their iTeam1BlipVisibility and the others)?
function M.unseen(team)
    local s, t = M.state, M.mission and team and M.mission.teams[team + 1]
    local r = s and s.rules and s.rules[tostring(team)]
    for _, x in ipairs(t and t.unseenBy and r and t.unseenBy[r + 1] or {}) do
        if x == s.team then return true end
    end
    return false
end

local function dropBlip(id)
    if blips[id] and DoesBlipExist(blips[id].b) then RemoveBlip(blips[id].b) end
    blips[id] = nil
end

local function dropTag(id)
    if tags[id] and IsMpGamerTagActive(tags[id].tag) then RemoveMpGamerTag(tags[id].tag) end
    tags[id] = nil
end

--- e: their ped when this game has it, else 0 and where the server says they are.
local function show(id, e, at, name)
    local x = blips[id]
    if x and (x.e ~= e or not DoesBlipExist(x.b)) then
        dropBlip(id)
        x = nil
    end
    if not x then
        x = { e = e, b = e ~= 0 and AddBlipForEntity(e) or AddBlipForCoord(at.x, at.y, at.z) }
        SetBlipSprite(x.b, 1)
        SetBlipColour(x.b, BLUE)
        SetBlipScale(x.b, SCALE)
        SetBlipCategory(x.b, 7)              -- (listed with the other players)
        ShowHeadingIndicatorOnBlip(x.b, e ~= 0)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(name)
        EndTextCommandSetBlipName(x.b)
        blips[id] = x
    elseif e == 0 then
        SetBlipCoords(x.b, at.x, at.y, at.z)
    end
end

local function tagFor(id, ped, name)
    local x = tags[id]
    if x and (x.ped ~= ped or not IsMpGamerTagActive(x.tag)) then
        dropTag(id)
        x = nil
    end
    if not x then
        x = { ped = ped, tag = CreateFakeMpGamerTag(ped, name, false, false, '', 0) }
        SetMpGamerTagColour(x.tag, NAME, 10)                       -- HUD_COLOUR_BLUELIGHT
        tags[id] = x
    end
    local near = #(GetEntityCoords(ped) - GetFinalRenderedCamCoord()) < NAME_RANGE and IsEntityVisible(ped)
    SetMpGamerTagVisibility(x.tag, NAME, near)
    SetMpGamerTagVisibility(x.tag, HEALTH, near and IsPlayerFreeAimingAtEntity(PlayerId(), ped))
end

CreateThread(function()
    while true do
        local s = M.state
        local here = s and s.phase == 'running' and M.mission
        local seen = {}
        if here then
            local me = M.serverId()
            for key, team in pairs(s.crew or {}) do
                local id = tonumber(key)
                if id and id > 0 and id ~= me then
                    local player = GetPlayerFromServerId(id)
                    local ped = player ~= -1 and GetPlayerPed(player) or 0
                    local w = ped == 0 and M.where and M.where['crew' .. id]
                    local name = player ~= -1 and GetPlayerName(player) or s.names and s.names[key] or 'Crew'
                    if (ped ~= 0 and not IsPedDeadOrDying(ped, true) or w) and not M.unseen(team) then
                        seen[id] = true
                        show(id, ped, w and vec3(w[1], w[2], w[3]), name)
                        if ped ~= 0 then tagFor(id, ped, name) else dropTag(id) end
                    end
                end
            end
        end
        for id in pairs(blips) do if not seen[id] then dropBlip(id) end end
        for id in pairs(tags) do if not seen[id] then dropTag(id) end end
        Wait(here and 250 or 1000)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id in pairs(blips) do dropBlip(id) end
    for id in pairs(tags) do dropTag(id) end
end)

--- Dev: who of the crew is shown, and how.
exports('devCrew', function()
    local out = {}
    for id, x in pairs(blips) do
        out[tostring(id)] = { entity = x.e ~= 0, at = GetBlipCoords(x.b), tag = tags[id] ~= nil }
    end
    return out
end)
