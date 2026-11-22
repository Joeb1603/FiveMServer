-- Dev: watching a run the bots play alone (server: Session:addMember's `watch`; tools/heist/drive.py botrun).
-- The watcher has no role. Their ped is hidden, can't be hurt and has no collision, and is carried along with one of
-- the bots (attached to it) so the world streams in where the bots are and this game owns them, with the game's
-- spectator camera on that bot. Left / right arrows switch bots. The dialogue triggers are judged from the watched
-- bot (client/dialogue.lua M.watchPed).

local target, attachedTo, spectating = nil, nil, nil
local order = {}                          -- the bots' ids in a stable order (team, then id)

local function botPeds(s)
    local out = {}
    for id, info in pairs(s.bots or {}) do
        local ped = info.net and NetworkDoesNetworkIdExist(info.net) and NetworkGetEntityFromNetworkId(info.net)
        if ped and ped ~= 0 and DoesEntityExist(ped) then
            out[#out + 1] = { id = tonumber(id), ped = ped, team = info.team or 0, dead = info.dead }
        end
    end
    table.sort(out, function(a, b)
        if a.team ~= b.team then return a.team < b.team end
        return a.id > b.id
    end)
    return out
end

--- The watched bot's ped (or, given a team, a living bot of that team), for the dialogue triggers.
function M.watchPed(team)
    local s = M.state
    if not s or not s.watch then return nil end
    local best
    for _, b in ipairs(botPeds(s)) do
        if not b.dead and (team == nil or b.team == team) then
            if b.id == target then return b.ped end
            best = best or b.ped
        end
    end
    return best
end

local function release()
    local ped = PlayerPedId()
    if spectating then
        NetworkSetInSpectatorMode(false, ped)
        spectating = nil
    end
    if attachedTo then
        DetachEntity(ped, true, false)
        attachedTo = nil
    end
    SetEntityVisible(ped, true, false)
    SetEntityCollision(ped, true, true)
    SetEntityInvincible(ped, false)
    SetPlayerInvincible(PlayerId(), false)
    FreezeEntityPosition(ped, false)
end

CreateThread(function()
    local was = false
    while true do
        local s = M.state
        local on = s and s.watch and s.phase == 'running'        -- (the end: let go, for the end cutscene and after)
        if on then
            was = true
            local ped = PlayerPedId()
            SetEntityVisible(ped, false, false)
            SetEntityCollision(ped, false, false)
            SetEntityInvincible(ped, true)
            SetPlayerInvincible(PlayerId(), true)
            local bots = botPeds(s)
            order = bots
            if IsControlJustPressed(0, 174) or IsControlJustPressed(0, 175) then     -- left / right: the next bot
                local step = IsControlJustPressed(0, 175) and 1 or -1
                for n, b in ipairs(bots) do
                    if b.id == target then
                        target = bots[(n - 1 + step) % #bots + 1].id
                        break
                    end
                end
            end
            local watched
            for _, b in ipairs(bots) do
                if b.id == target and not b.dead then watched = b end
            end
            if not watched then
                for _, b in ipairs(bots) do
                    if not b.dead then watched = b break end
                end
                target = watched and watched.id or nil
            end
            if watched and attachedTo ~= watched.ped then
                if attachedTo then DetachEntity(ped, true, false) end
                AttachEntityToEntity(ped, watched.ped, 0, 0.0, 0.0, -2.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
                attachedTo = watched.ped
            end
            if watched and spectating ~= watched.ped and not (M.lastCutscene and not M.lastCutscene.done) then
                NetworkSetInSpectatorMode(true, watched.ped)
                spectating = watched.ped
            end
            Wait(0)
        else
            if was then
                was = false
                release()
                target = nil
            end
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and (attachedTo or spectating) then release() end
end)

exports('devWatch', function()
    local list = {}
    for _, b in ipairs(order) do list[#list + 1] = { id = b.id, team = b.team, dead = b.dead } end
    return { target = target, attached = attachedTo ~= nil, spectating = spectating ~= nil, bots = list }
end)
