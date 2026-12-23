-- The guns a mission gives its team (their GIVE_PLAYER_STARTING_MISSION_WEAPONS; build.py `kit` and `kitMid`), over the
-- kit every run gives (client/wall.lua): at the start, after a death, and more of them once the rule that brings them
-- is reached.

local PARACHUTE = joaat('GADGET_PARACHUTE')
local NO_END = -3
local BLACK_CANOPY = 6

local function give(ped, k)
    if k == 'armour' then
        SetPedArmour(ped, GetPlayerMaxArmour(PlayerId()))
        return
    end
    local gun = joaat(k.weapon)
    if gun == PARACHUTE then
        GiveWeaponToPed(ped, gun, 1, false, false)
        SetPlayerParachuteTintIndex(PlayerId(), BLACK_CANOPY)
        if k.ammo > 1 or k.ammo == NO_END then SetPlayerHasReserveParachute(PlayerId()) end
        return
    end
    local n = k.ammo
    if n > 100 and not HasPedGotWeapon(ped, gun, false) then return end            -- (rounds for who has the gun already)
    if not HasPedGotWeapon(ped, gun, false) then GiveWeaponToPed(ped, gun, 0, false, false) end
    local clip = math.max(GetMaxAmmoInClip(ped, gun, true), 1)
    if n == NO_END then
        SetPedInfiniteAmmo(ped, true, gun)
        n = clip
    elseif n > 30 and n < 61 then
        n = n - 30
    elseif n > 100 then
        n = (n - 100) * clip
    elseif n == 0 or n == 100 then
        n = clip * 2
    else
        n = math.max(n, 0) * clip
    end
    if n > 0 then AddAmmoToPed(ped, gun, n) end
    for _, part in ipairs(k.parts) do GiveWeaponComponentToPed(ped, gun, joaat(part)) end
end

local function giveAll(list)
    local ped = PlayerPedId()
    for _, k in ipairs(list or {}) do give(ped, k) end
end

local started, mid                   -- the run (and its attempt) the guns were given for

local function run(s) return ('%s:%s'):format(s.sid, s.attempt) end

--- Is it time for the ones that come later?
local function midDue(s, m)
    if not m then return false end
    local rule = s.rules and s.rules[tostring(m.team)]
    return rule ~= nil and rule >= m.rule and rule < Mission.MAX_RULES and (not m.restart or (s.attempt or 1) > 1)
end

CreateThread(function()
    while true do
        local s, m = M.state, M.mission
        local team = s and m and s.phase == 'running' and not s.watch and m.teams[s.team + 1]
        if team then
            if started ~= run(s) and not IsEntityDead(PlayerPedId()) then
                started = run(s)
                if team.unarmed then RemoveAllPedWeapons(PlayerPedId(), true) end       -- (its own kit, and nothing else)
                giveAll(team.kit)
            end
            if mid ~= run(s) and midDue(s, team.kitMid) and not IsEntityDead(PlayerPedId()) then
                mid = run(s)
                if team.kitMid.only then RemoveAllPedWeapons(PlayerPedId(), true) end
                giveAll(team.kitMid.kit)
            end
        end
        Wait(500)
    end
end)

-- (client/wall.lua gives the run's own kit on the same event, first: it is loaded before this)
AddEventHandler('pd_core:client:respawned', function()
    started, mid = nil, nil
end)
