-- The wall between a run and the real world (tools/heist/PLAN.md M3, H1): a heist is a sealed game, so the player
-- comes out of a run exactly as they went in. When a run begins, the local player's guns and ammo (pd_guns'
-- snapshot), health, armour, clothes and place are noted, and the run gives Online's kit instead of their own guns.
-- When it ends (passed, failed, quit, or the dev end) they are put back as noted, a dead player too (a failed run
-- no longer ends at the PD: respawn.lua keeps pd_core's respawn held while M.restoring).
-- Not kept across a disconnect: the game rejoins at the PD as always, with what pd_guns and illenium saved, and
-- the run can't have changed those (pd_guns refuses ammo writes on a run, the shops and wardrobes refuse a run).

local FADE_MS = 500
-- Online's kit for a player (what the bots carry, server/bots.lua WEAPONS): the rounds are clamped by the game to
-- each ammo type's most.
local KIT = { 'WEAPON_CARBINERIFLE', 'WEAPON_SMG', 'WEAPON_PISTOL' }
local KIT_ROUNDS = 9999
local KIT_ARMOUR = 100

local wall = nil          -- { sid, at, health, armour, clothes, guns }

local function noteClothes(ped)
    local c = { comps = {}, props = {} }
    for i = 0, 11 do
        c.comps[i] = { GetPedDrawableVariation(ped, i), GetPedTextureVariation(ped, i), GetPedPaletteVariation(ped, i) }
    end
    for i = 0, 7 do c.props[i] = { GetPedPropIndex(ped, i), GetPedPropTextureIndex(ped, i) } end
    return c
end

local function putClothes(ped, c)
    for i = 0, 11 do
        local v = c.comps[i]
        if v then SetPedComponentVariation(ped, i, v[1], v[2], v[3]) end
    end
    for i = 0, 7 do
        local v = c.props[i]
        if v and v[1] >= 0 then SetPedPropIndex(ped, i, v[1], v[2], true) else ClearPedProp(ped, i) end
    end
end

local function guns() return GetResourceState('pd_guns') == 'started' end

local function giveKit(ped)
    RemoveAllPedWeapons(ped, true)
    for _, name in ipairs(KIT) do GiveWeaponToPed(ped, joaat(name), KIT_ROUNDS, false, false) end
    SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
end

-- (The event's first handler, client/main.lua, fades and teleports in a thread: this one runs before that thread
-- does, so the place noted is where the player stood.)
RegisterNetEvent('pd_mission:client:begin', function(sid)
    local ped = PlayerPedId()
    if not wall or wall.sid ~= sid then
        wall = { sid = sid, at = vec4(GetEntityCoords(ped), GetEntityHeading(ped)), health = GetEntityHealth(ped),
                 armour = GetPedArmour(ped), clothes = noteClothes(ped), guns = guns() and exports.pd_guns:snapshot() or nil }
        CreateThread(function()             -- (for a cutscene on the games of members too far away: client/mocap.lua)
            local ok, look = pcall(function()
                return GetResourceState('pd_clothing') == 'started' and exports.pd_clothing:appearance(ped)
                    or exports['illenium-appearance']:getPedAppearance(ped)
            end)
            if ok and look then TriggerServerEvent('pd_mission:server:look', look) end
        end)
    end
    local watching = LocalPlayer.state.pdMission and LocalPlayer.state.pdMission.watch
    if not watching then
        giveKit(ped)
        SetPedArmour(ped, KIT_ARMOUR)
    end
end)

-- A death on a run loses the gun in hand, as GTA's does: the kit comes back with each respawn on it.
AddEventHandler('pd_core:client:respawned', function()
    if M.state and wall and wall.sid == M.state.sid and not (M.state.watch) then giveKit(PlayerPedId()) end
end)

-- `door`: where the server sent the player instead of the apartment the run was launched from (its building's
-- front door, when the apartment couldn't be had: server/session.lua removeMember, pd_property's returnFromRun).
RegisterNetEvent('pd_mission:client:ended', function(sid, _, door)
    print(('[pd_mission] wall: run %s ended (noted %s)'):format(tostring(sid), tostring(wall and wall.sid)))
    if not wall or wall.sid ~= sid then return end
    local w = wall
    wall = nil
    M.restoring = true
    CreateThread(function()
        M.black()
        M.thawWall()
        local ped = PlayerPedId()
        local at = type(door) == 'table' and door.x and vec4(door.x + 0.0, door.y + 0.0, door.z + 0.0, (door.w or 0.0) + 0.0) or w.at
        RequestCollisionAtCoord(at.x, at.y, at.z)
        if IsEntityDead(ped) then
            NetworkResurrectLocalPlayer(at.x, at.y, at.z, at.w + 0.0, true, false)
            ped = PlayerPedId()
            ClearPedBloodDamage(ped)
            if GetResourceState('pd_core') == 'started' then exports.pd_core:respawnDone() end
        end
        if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
        SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(ped, at.w + 0.0)
        SetEntityHealth(ped, math.max(w.health, 101))
        SetPedArmour(ped, w.armour)
        putClothes(ped, w.clothes)
        ClearPedBloodDamage(ped)                               -- (as they went in: no blood from the run)
        ResetPedVisibleDamage(ped)
        -- (an error in it must not leave the screen black and the respawn held)
        local ok, err = pcall(function()
            if w.guns and guns() then exports.pd_guns:restore(w.guns) else RemoveAllPedWeapons(ped, true) end
        end)
        if not ok then print(('^1[pd_mission] wall: the guns were not put back: %s^7'):format(tostring(err))) end
        local t = GetGameTimer()
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 5000 do Wait(0) end
        Wait(250)
        M.restoring = false
        M.lastRestore = { sid = sid, at = at, ms = GetGameTimer() - t }
        DoScreenFadeIn(FADE_MS)
    end)
end)

-- The kit's armour and snacks, used from the Interaction Menu's Inventory (pd_interaction), counted by the server.
-- Armour fills the bar up to the item's worth (their "refill your armor bar"), a snack adds its health.
exports('kit', function() return lib.callback.await('pd_mission:kit', false) end)
exports('useKit', function(what, i) TriggerServerEvent('pd_mission:server:useKit', what, i) return true end)

RegisterNetEvent('pd_mission:client:kitUsed', function(what, worth)
    local ped = PlayerPedId()
    if IsEntityDead(ped) then return end
    if what == 'armour' then
        SetPedArmour(ped, math.max(GetPedArmour(ped), worth))
    elseif what == 'food' then
        SetEntityHealth(ped, math.min(GetEntityMaxHealth(ped), GetEntityHealth(ped) + worth))
    end
end)

exports('devWall', function()
    return { wall = wall and { sid = wall.sid, at = wall.at, health = wall.health, armour = wall.armour,
                               guns = wall.guns and #wall.guns.weapons or nil } or nil,
             restoring = M.restoring or false, last = M.lastRestore }
end)
