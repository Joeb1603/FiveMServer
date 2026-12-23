-- The mission area on the player's own screen (the server keeps the clock: server/bounds.lua): the countdown bar and its
-- sound, the big message or the objective line that says where to go, and the blip of the way back, while the rule's own
-- text, blips and markers are away (client/hud.lua and blips.lua ask M.bounds). Also which areas the player's police
-- (client/police.lua) and respawn (client/respawn.lua) go by.

local MAP_BLIP = vec3(748.9, 2595.5, 74.3)            -- their way back to Los Santos

RegisterNetEvent('pd_mission:client:bounds', function(sid, out)
    if not M.state or M.state.sid ~= sid then return end
    if out then
        out.till = out.left and GetGameTimer() + out.left
        out.said = M.bounds and M.bounds.which == out.which and M.bounds.rule == out.rule and M.bounds.said or nil
    end
    M.bounds, M.changed = out, true
end)

--- The rule's bounds for the local player's team, or nil.
function M.ruleBounds()
    local s = M.state
    local team = s and s.phase == 'running' and M.mission and M.mission.teams[s.team + 1]
    return team and s.rule and s.rule >= 0 and s.rule < team.rules and team.bounds[s.rule + 1] or nil
end

--- Where the area on the wrong side is, for its blip; nil when it has none.
function M.boundsAt()
    local o, b = M.bounds, M.ruleBounds()
    if not o then return nil end
    if o.which == 'map' then return MAP_BLIP end
    if not b or not b[o.which] or not b.blip[o.which == 'a' and 1 or 2] then return nil end
    local at = o.at and Mission.vec(o.at) or Mission.centre(b[o.which])
    if b[o.which].area then
        local ok, z = GetGroundZFor_3dCoord(at.x, at.y, at.z, false)
        if ok then at = vec3(at.x, at.y, z) end
    end
    return at, b[o.which].area ~= nil
end

local function filled(t) return t ~= nil and t ~= '' and t or nil end

--- What it says: the big message's title and line (nil: none), or else the objective line.
local function words()
    local o, b = M.bounds, M.ruleBounds() or {}
    if o.which == 'map' then return M.label('BM_OO_BOUNDS', 'OUT OF AREA'), M.label('RETURN_LS', 'Return to ~y~Los Santos') end
    if o.side == 'leave' then return M.label('BM_LVE_AREA', 'LEAVE THE AREA'), filled(b.text) or '' end
    local street
    if not filled(b.text) then
        local at = b[o.which] and Mission.centre(b[o.which])
        street = at and GetStreetNameFromHashKey((GetStreetNameAtCoord(at.x, at.y, at.z))) or ''
    end
    if b.shard then return M.label('BM_OO_BOUNDS', 'OUT OF AREA'), filled(b.wrongWay) or filled(b.text) or street end
    return nil, nil, filled(b.text) or street ~= '' and (M.label('MC_RTN_OBJ', 'Return to ~y~~a~.'):gsub('~a~', function() return street end)) or ''
end

--- The objective line meanwhile ('' under a big message).
function M.boundsText()
    local title, _, line = words()
    return title and '' or line
end

--- The countdown bar, or nil.
function M.boundsBar()
    local o, b = M.bounds, M.ruleBounds()
    if not o or not o.till or o.which ~= 'map' and not (b and b.bar) then return nil end
    local left = math.max(0, o.till - GetGameTimer())
    local secs = math.ceil(left / 1000)
    return { label = M.label(o.which == 'map' and 'LEAVE_LS' or 'MC_HBF', 'LEAVING HEIST'), value = ('%02d:%02d'):format(secs // 60, secs % 60),
             red = left < 30000 }
end

-- The big message, for as long as they are on the wrong side.
CreateThread(function()
    local sf, sound
    while true do
        local o = M.bounds
        if o and (not M.state or M.state.phase ~= 'running') then
            M.bounds, o = nil, nil
        end
        if o and not M.hideText then
            local title, line = words()
            if title then
                sf = sf or RequestScaleformMovie('MP_BIG_MESSAGE_FREEMODE')
                if HasScaleformMovieLoaded(sf) then
                    if o.said ~= title .. line then
                        o.said = title .. line
                        BeginScaleformMovieMethod(sf, 'SHOW_SHARD_CENTERED_TOP_MP_MESSAGE')
                        ScaleformMovieMethodAddParamPlayerNameString(title)
                        ScaleformMovieMethodAddParamPlayerNameString(line)
                        EndScaleformMovieMethod()
                    end
                    DrawScaleformMovieFullscreen(sf, 255, 255, 255, 255, 0)
                end
            end
            local bar = M.boundsBar()
            if bar and bar.red then
                if not sound then sound = GetSoundId() end
                if HasSoundFinished(sound) then
                    PlaySoundFrontend(sound, 'Out_of_Bounds', 'MP_MISSION_COUNTDOWN_SOUNDSET', false)
                    SetVariableOnSound(sound, 'Time', math.max(0, o.till - GetGameTimer()) / 1000)
                end
            end
            Wait(0)
        else
            if sf then
                SetScaleformMovieAsNoLongerNeeded(sf)
                sf = nil
            end
            if o then o.said = nil end                  -- (a minigame's screen was over it: said again after)
            if sound then
                StopSound(sound)
                ReleaseSoundId(sound)
                sound = nil
            end
            Wait(100)
        end
    end
end)

-- ---- coming back in an area --------------------------------------------------------------------------------------

--- Somewhere to stand in an area: a safe spot at a random place in it, else its middle.
local function spotIn(area)
    local c = Mission.centre(area)
    for _ = 1, 24 do
        local p
        if area.area then
            local a, b, w = Mission.vec(area.area[1]), Mission.vec(area.area[2]), area.area[3]
            local along, across = math.random(), (math.random() - 0.5) * w
            local dx, dy = b.x - a.x, b.y - a.y
            local len = math.max(0.01, math.sqrt(dx * dx + dy * dy))
            p = vec3(a.x + dx * along - dy / len * across, a.y + dy * along + dx / len * across, c.z)
        else
            local turn, off = math.random() * 2 * math.pi, math.sqrt(math.random()) * area.radius
            p = vec3(c.x + math.cos(turn) * off, c.y + math.sin(turn) * off, c.z)
        end
        local found, safe = GetSafeCoordForPed(p.x, p.y, p.z, false, 0)
        if found and Mission.inShape(area, safe + vec3(0.0, 0.0, 1.0)) then return safe end
    end
    local ok, z = GetGroundZFor_3dCoord(c.x, c.y, c.z + 1.0, false)
    return ok and math.abs(z - c.z) < 20.0 and vec3(c.x, c.y, z) or c
end

--- Where the rule has its dead come back (their iSpawnAreaBitset, iSpawnWhileInArea), given where they fell: the area
--- and the point they face; nil for near where they fell.
function M.respawnArea(fell)
    local b = M.ruleBounds()
    for _, key in ipairs({ 'a', 'b' }) do
        local area = b and b[key]
        if area and area.spawn and (area.spawn == 'always' or Mission.inShape(area, fell)) then return area, area.look and Mission.vec(area.look) end
    end
end

M.spotIn = spotIn
