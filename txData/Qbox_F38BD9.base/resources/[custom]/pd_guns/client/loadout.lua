-- Puts what the character owns on the ped: after loading in, after a respawn, and after every
-- purchase. Weapons are plain GTA ped weapons (the wheel shows them). Nothing the ped already carries
-- is taken away here: guns from pickups or the test menu stay for the session, as before.

local AMMO_REPORT_MS = 60000

local state           -- what the server last said we own: { weapons = { [key] = { comps, tints } }, ammo = { [type text] = n } }
local applied = false -- ammo is only reported once the loadout has been put on (else zeros would be saved)
local reported = {}   -- ammo type -> the count last sent to the server

function Guns.owned() return state end

--- The attachment that should be on for each attachment point of a weapon: the owned one switched
--- on, else the standard one.
local function wantedComps(key, w)
    local wanted, taken = {}, {}
    local set = Guns.components[key]
    if not set then return wanted end
    for _, comp in ipairs(set.list) do
        if w.comps[comp.name] == true then
            wanted[#wanted + 1] = comp
            taken[comp.modType] = true
        end
    end
    for _, comp in ipairs(set.list) do
        if comp.default and not taken[comp.modType] then wanted[#wanted + 1] = comp end
    end
    return wanted
end

local function tintOf(w)
    for index, on in pairs(w.tints) do
        if on then return tonumber(index) end
    end
    return 0
end

--- Gives the ped what `newState` says it owns. `how`:
---   'join'     everything, and ammo set to the saved counts
---   'respawn'  what is missing (the gun in hand is dropped on death); ammo left alone
---   'buy'      what is missing, plus `extra.setAmmo` / `extra.removed` / `extra.give` from the purchase
function Guns.apply(newState, how, extra)
    if not newState then return end
    state = newState
    extra = extra or {}
    local ped = cache.ped
    for key, w in pairs(state.weapons) do
        local weapon = Guns.weapons[key]
        if weapon and weapon.kind ~= 'armour' and weapon.kind ~= 'parachute' then
            local ammoKey = tostring(weapon.ammoType)
            local saved = state.ammo[ammoKey] or 0
            local needsAmmo = weapon.kind == 'nade'
            if not (needsAmmo and saved <= 0) then
                if not HasPedGotWeapon(ped, weapon.hash, false) then
                    GiveWeaponToPed(ped, weapon.hash, 0, false, false)
                end
                for _, comp in ipairs(wantedComps(key, w)) do
                    if not HasPedGotWeaponComponent(ped, weapon.hash, comp.hash) then
                        GiveWeaponComponentToPed(ped, weapon.hash, comp.hash)
                    end
                end
                if Guns.tints[key] and GetPedWeaponTintIndex(ped, weapon.hash) ~= tintOf(w) then
                    SetPedWeaponTintIndex(ped, weapon.hash, tintOf(w))
                end
            end
            if how == 'join' and weapon.ammoType ~= 0 then
                SetPedAmmoByType(ped, weapon.ammoType, saved)
                reported[weapon.ammoType] = saved
            end
        end
    end
    if extra.weapon and extra.removed then -- attachments switched off in the shop
        local weapon = Guns.weapons[extra.weapon]
        for _, name in ipairs(extra.removed) do
            local comp = Guns.components[extra.weapon].byName[name]
            if comp and HasPedGotWeaponComponent(ped, weapon.hash, comp.hash) then
                RemoveWeaponComponentFromPed(ped, weapon.hash, comp.hash)
            end
        end
        for _, comp in ipairs(wantedComps(extra.weapon, state.weapons[extra.weapon])) do
            if not HasPedGotWeaponComponent(ped, weapon.hash, comp.hash) then
                GiveWeaponComponentToPed(ped, weapon.hash, comp.hash)
            end
        end
    end
    for ammoKey, amount in pairs(extra.setAmmo or {}) do
        local ammoType = tonumber(ammoKey)
        SetPedAmmoByType(ped, ammoType, amount)
        reported[ammoType] = amount
    end
    if extra.armour then SetPedArmour(ped, extra.armour) end -- the server sets it too; this is so the menu sees it at once
    if extra.give then -- something that isn't kept as owned (the parachute)
        local weapon = Guns.weapons[extra.give]
        if weapon then GiveWeaponToPed(ped, weapon.hash, 1, false, false) end
    end
    applied = true
end

--- Rounds of a weapon's ammo type the ped holds now.
function Guns.ammoNow(key)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.ammoType == 0 then return 0 end
    return GetPedAmmoByType(cache.ped, weapon.ammoType)
end

--- Tells the server the ammo counts that changed since the last report (shots fired, pickups).
function Guns.reportAmmo()
    if not applied or not state then return end
    local ped = cache.ped
    if IsEntityDead(ped) then return end
    local changed, any = {}, false
    for key in pairs(state.weapons) do
        local weapon = Guns.weapons[key]
        if weapon and weapon.ammoType ~= 0 then
            local now = GetPedAmmoByType(ped, weapon.ammoType)
            if reported[weapon.ammoType] ~= now then
                changed[tostring(weapon.ammoType)] = now
                any = true
            end
        end
    end
    if not any then return end
    for ammoKey, now in pairs(changed) do reported[tonumber(ammoKey)] = now end
    TriggerServerEvent('pd_guns:server:ammo', changed)
end

local joining = false      -- the first loadout after logging in, with the saved ammo, hasn't arrived yet

local function load(how)
    CreateThread(function()
        -- pd_core moves and re-dresses the ped while it spawns; give it a moment, then check once more
        -- in case something stripped the weapons in between.
        Wait(1500)
        -- 'join' (which puts the saved ammo on) until it has worked once, also for a death meanwhile: guns given
        -- without it have no rounds, and the next report would save that.
        local given = 0
        for _ = 1, 8 do
            local ok, owned = pcall(lib.callback.await, 'pd_guns:loadout', false)
            if ok and owned then
                Guns.apply(owned, (joining or how == 'join' and given == 0) and 'join' or 'respawn')
                joining = false
                given = given + 1
                if given == 2 then return end
            end
            Wait(4000)
        end
    end)
end

-- A heist run is sealed off from the real world (pd_core's inRun, tools/heist/PLAN.md M3): the run gives its own kit,
-- so nothing is re-given on its respawns, and what is fired there isn't saved. pd_mission puts the real loadout back
-- when the run ends (snapshot / restore below), and the first report after that saves the true counts.
local function inRun()
    return LocalPlayer.state.pdMission ~= nil      -- (pd_core/shared/run.lua)
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    applied, joining = false, true
    load('join')
end)
AddEventHandler('pd_core:client:respawned', function()
    if not inRun() then load('respawn') end
end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function()
    state, applied, reported = nil, false, {}
end)

CreateThread(function()
    if LocalPlayer.state.isLoggedIn then load('respawn') end -- resource (re)started with a player already in
    while true do
        Wait(AMMO_REPORT_MS)
        if LocalPlayer.state.isLoggedIn and not Guns.inSession() and not inRun() then Guns.reportAmmo() end
    end
end)

--- Everything the ped carries of the game's weapons we know (bought or not: pickups too), with attachments, tint
--- and the rounds of each ammo type, for pd_mission to put back after a heist run.
exports('snapshot', function()
    local ped = cache.ped
    local snap = { weapons = {}, ammo = {} }
    for key, weapon in pairs(Guns.weapons) do
        if weapon.hash and weapon.kind ~= 'armour' and HasPedGotWeapon(ped, weapon.hash, false) then
            local comps = {}
            for _, comp in ipairs(Guns.components[key] and Guns.components[key].list or {}) do
                if HasPedGotWeaponComponent(ped, weapon.hash, comp.hash) then comps[#comps + 1] = comp.hash end
            end
            snap.weapons[#snap.weapons + 1] = { hash = weapon.hash, comps = comps, tint = GetPedWeaponTintIndex(ped, weapon.hash) }
            if weapon.ammoType and weapon.ammoType ~= 0 then
                snap.ammo[tostring(weapon.ammoType)] = GetPedAmmoByType(ped, weapon.ammoType)
            end
        end
    end
    return snap
end)

--- Puts a snapshot back: every weapon the ped holds now goes (the run's kit, a parachute it gave), then the snapshot's.
exports('restore', function(snap)
    if type(snap) ~= 'table' then return false end
    local ped = cache.ped
    RemoveAllPedWeapons(ped, true)
    for _, w in ipairs(snap.weapons or {}) do
        GiveWeaponToPed(ped, w.hash, 0, false, false)
        for _, c in ipairs(w.comps or {}) do GiveWeaponComponentToPed(ped, w.hash, c) end
        if w.tint and w.tint >= 0 then SetPedWeaponTintIndex(ped, w.hash, w.tint) end
    end
    for ammoKey, n in pairs(snap.ammo or {}) do SetPedAmmoByType(ped, tonumber(ammoKey), n) end
    SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    return true
end)

exports('devOwned', function() return state end)
exports('devReportAmmo', function() Guns.reportAmmo() return true end)
exports('devWeapon', function(key)
    local w = Guns.weapons[key]
    if not w then return nil end
    local parts = {}
    for _, comp in ipairs(Guns.components[key] and Guns.components[key].list or {}) do
        parts[#parts + 1] = { name = comp.name, hash = comp.hash, price = comp.price, default = comp.default }
    end
    return { hash = w.hash, ammoType = w.ammoType, kind = w.kind, parts = parts, price = w.price, ammoPrice = w.ammoPrice,
        ammoCount = w.ammoCount, maxAmmo = w.maxAmmo }
end)
