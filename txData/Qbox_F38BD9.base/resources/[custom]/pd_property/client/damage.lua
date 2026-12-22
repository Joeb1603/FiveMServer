-- Vehicle damage that persists (ROADMAP item 1, ours: GTA keeps no damage once a car leaves the world).
-- An owned car (entity state `vehicleid`) keeps, besides ox_lib's health numbers, broken windows, doors and
-- tyres (Garage.wear), what this file reads and puts back (`props.pdDamage`):
--   * dents: GET_VEHICLE_DEFORMATION_AT_POS sampled over the model box's surface every STEP metres (the
--     points dented more than MIN_DENT); put back by replaying their recipe of SET_VEHICLE_DAMAGE hits (see
--     "recipes" below: worked out by `restoreDents`, steered by the reading, on a hidden copy of the car);
--   * broken headlights: a 5-damage script bullet at the headlight bone (health is set back after);
--   * bullet holes: each bullet hit on the car while it is out (`CEventNetworkEntityDamage`, the shooter's
--     last impact), the offset and the direction it came from; made again with a zero-damage script bullet
--     from that direction (holes are decals each game draws itself: every client puts them back);
--   * the bumpers' state is read (loose / off) but can't be put back: no native sets it (2026-12-03).
-- Scrapes and scuffs are decals too and can't be read at all. Measured 2026-12-03 (tools/fivem/snippets/vdmg_*.lua):
-- SET_VEHICLE_DAMAGE changes no health, lands on frozen and off-screen cars, adds up linearly per hit until a
-- point saturates, and its effect only reads back a few frames later; a hit is about 0.3 m across, and the
-- same force dents a corner about five times deeper than a door: so each point learns its own gain.
--
-- Who reports: the client that controls an owned car sends its damage when it changes (at most every
-- REPORT_MS); the server keeps the latest in the car's record (server/damage.lua). A car made from a record
-- carries state `pdDmgBy = -1` until the client that dresses it has put its damage back; only then (and
-- only that client, `pdDmgBy` = its server id) reports, so a half-restored car never overwrites the record.

Damage = { traces = {}, replays = {} }   -- replays: the last recipe replays (dev: devDamage('replays'))    -- traces: entity -> the last restore's rounds (dev: devDamage('trace'))

local STEP = 0.25            -- metres between sample points on the box's faces
local MIN_DENT = 0.005       -- metres: less is no dent
local MAX_POINTS = 600
local ROUNDS, ROUND_MS = 16, 90
local FIRST_F, MAX_F, DAMP, SEP, TOL = 2.0, 20.0, 0.7, 0.6, 0.01
-- restoreDents' model of a hit: depth = gain * (force - F0) (see there). Dev: devDamage('tune', nil, { F0 = 1.5 }).
local TUNE = { F0 = 2.0 }
-- pdDamage.rv, the recipe's version: none, made in leaps and replayed in one frame; 2, made with each point's force
-- at most doubling and replayed round by round (2026-12-07, an hour); 3, made by the F0 model, round by round,
-- but the six of a garage made at once (see dentWork); 4, the same one car at a time.
local RECIPE_V = 4
local MAX_HOLES = 60
local MAX_SCRAPES = 40
local REPORT_MS = 2000

local function yes(v) return v == true or v == 1 end
local function ask(hash, ...)
    local args = table.pack(...)          -- packed: `...` before another argument passes only its first value
    args[args.n + 1] = Citizen.ReturnResultAnyway()
    return yes(Citizen.InvokeNative(hash, table.unpack(args, 1, args.n + 1)))
end
local HAS_DAMAGE_DECALS = 0xD37B43EB5FB2E301
local LEFT_HEADLIGHT_DAMAGED, RIGHT_HEADLIGHT_DAMAGED = 0x957511EA92CF8139, 0x2DFAF27126D5D66A
local BUMPER_BOUNCING, BUMPER_BROKEN_OFF = 0xB27089B11E5DBCAD, 0xC9D76A6A7441F5A4

-- SC_WINDOW_LIST and the bone of each (a window whose bone the model lacks doesn't exist, and
-- IS_VEHICLE_WINDOW_INTACT answers false for it).
local WINDOW_BONES = { [0] = 'window_lf', 'window_rf', 'window_lr', 'window_rr', 'window_lm', 'window_rm', 'windscreen', 'windscreen_r' }
local PISTOL = joaat('WEAPON_PISTOL')
local myId = GetPlayerServerId(PlayerId())

-- ---- what a restore does, logged (dev: devDamage('fx'), devDamage('skip', nil, { smash = true, ... })) ----------
-- Every effect a restore makes, with the time, the car (its vehicleid, or `L<handle>` for a local copy), and
-- whether the screen was faded or under Damage.liveCover's black cover, to tie floor marks and sounds in the
-- garage to their cause (ROADMAP: "Garage restore side effects"). Each kind can be skipped for a test.
Damage.fxLog = {}
Damage.skip = {}           -- { smash, fix, lights, holes, scrapes, dents } = true skips that kind; no reports meanwhile
local covering = false     -- Damage.liveCover's cover is up
Damage.COPY_UP = 300.0     -- metres over the player for the hidden copies (the recipe's, the drive-in's ready clone)

-- ---- the world muted while cars are dressed under a fade ----------------------------------------------------
-- A fade doesn't mute the world: dressing a garage's cars under the walk-in's fade, ox_lib's burst tyres
-- (SET_VEHICLE_TYRE_BURST) and a smashed window each banged at -24 dB, and the dent rounds broke glass, all heard
-- through the black (2026-12-05, recorded: two seconds of silence as the world loads, then the bangs). Rockstar's
-- own FADE_OUT_WORLD_250MS_SCENE (taxiService.sc, under its journey-skip fade) takes the world's sound away and
-- leaves frontend sounds (their garage door's) alone: measured, the bangs gone (-120 dB), the door sound as loud.
-- Held by key (the garage's dressing, a drive-out) and let go before the screen opens.
local MUTE_SCENE = 'FADE_OUT_WORLD_250MS_SCENE'
local muting = {}
function Damage.mute(key, on)
    muting[key] = on and GetGameTimer() or nil
    local any = next(muting) ~= nil
    if any and not IsAudioSceneActive(MUTE_SCENE) then StartAudioScene(MUTE_SCENE)
    elseif not any and IsAudioSceneActive(MUTE_SCENE) then StopAudioScene(MUTE_SCENE) end
    Damage.fx(0, 'mute', ('%s %s'):format(key, on and 'on' or 'off'))
end
-- Never left on: a key held 15 s with the screen open is let go.
CreateThread(function()
    while true do
        Wait(1000)
        for key, since in pairs(muting) do
            if GetGameTimer() - since > 15000 and IsScreenFadedIn() and not covering then Damage.mute(key, false) end
        end
    end
end)
AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and IsAudioSceneActive(MUTE_SCENE) then StopAudioScene(MUTE_SCENE) end
end)
local function fx(veh, kind, detail)
    local id = DoesEntityExist(veh) and NetworkGetEntityIsNetworked(veh) and Entity(veh).state.vehicleid or ('L' .. veh)
    Damage.fxLog[#Damage.fxLog + 1] = ('%d %s %s %s%s%s'):format(GetGameTimer(), tostring(id), kind, detail or '',
        IsScreenFadedOut() and ' FADED' or IsScreenFadingIn() and ' FADING-IN' or IsScreenFadingOut() and ' FADING-OUT' or '',
        covering and ' COVER' or '')
    while #Damage.fxLog > 400 do table.remove(Damage.fxLog, 1) end
end
Damage.fx = fx

--- What a line from `from` to `at` hits first: the hit (or nil), where, and a word for the log.
local function probe(from, at, veh)
    local h = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, at.x, at.y, at.z, -1, 0, 7)
    local _, hit, pos, _, ent = GetShapeTestResult(h)
    if not yes(hit) then return nil, nil, 'nothing' end
    if ent == veh then return 'car', pos, 'car' end
    return 'other', pos, ('OTHER(%s %.2f,%.2f,%.2f)'):format(ent ~= 0 and GetEntityType(ent) or 'map', pos.x, pos.y, pos.z)
end

-- ---- reading ---------------------------------------------------------------------------------------------

local pointsOf = {}

--- The sample points of a model: its box's faces (not the floor) every STEP metres.
local function points(model)
    if pointsOf[model] then return pointsOf[model] end
    local min, max = GetModelDimensions(model)
    local function n(a, b) return math.max(2, math.floor((b - a) / STEP + 0.5) + 1) end
    local nx, ny, nz = n(min.x, max.x), n(min.y, max.y), n(min.z, max.z)
    local out = {}
    for i = 0, nx - 1 do
        for j = 0, ny - 1 do
            for k = 0, nz - 1 do
                if i == 0 or i == nx - 1 or j == 0 or j == ny - 1 or k == nz - 1 then
                    out[#out + 1] = vector3(min.x + (max.x - min.x) * i / (nx - 1), min.y + (max.y - min.y) * j / (ny - 1),
                        min.z + (max.z - min.z) * k / (nz - 1))
                end
            end
        end
    end
    pointsOf[model] = out
    return out
end

local function cm(x) return math.floor(x * 100 + 0.5) end

--- The car's dents: { { x, y, z (cm), depth (mm) }, ... }.
function Damage.dents(veh)
    local out = {}
    for _, o in ipairs(points(GetEntityModel(veh))) do
        local d = #GetVehicleDeformationAtPos(veh, o.x, o.y, o.z)
        if d > MIN_DENT then
            out[#out + 1] = { cm(o.x), cm(o.y), cm(o.z), math.floor(d * 1000 + 0.5) }
            if #out >= MAX_POINTS then break end
        end
    end
    return out
end

-- Which windows a model has: IS_VEHICLE_WINDOW_INTACT answers false for a window the model lacks, and the
-- bones aren't a guide (the Panto has a windscreen but no `windscreen` bone). So a clean local copy of the
-- model, made once out of sight, says which windows are glass when new.
local glassOf = {}
local function glass(veh)
    local model = GetEntityModel(veh)
    if glassOf[model] then return glassOf[model] end
    local p = GetEntityCoords(veh)
    local ref = CreateVehicle(model, p.x, p.y, p.z - 50.0, 0.0, false, false)
    local has = {}
    if ref ~= 0 then
        FreezeEntityPosition(ref, true)
        SetEntityCollision(ref, false, false)
        SetEntityVisible(ref, false, false)
        for i = 0, 7 do has[i] = IsVehicleWindowIntact(ref, i) == 1 or IsVehicleWindowIntact(ref, i) == true end
        DeleteEntity(ref)
    else
        for i = 0, 7 do has[i] = GetEntityBoneIndexByName(veh, WINDOW_BONES[i]) ~= -1 end
    end
    glassOf[model] = has
    return has
end
local function windowExists(veh, i) return glass(veh)[i] end

local holes = {}         -- entity -> { { x, y, z, dx, dy, dz }, ... } this game saw while it controlled the car
local scrapes = {}       -- entity -> { { x, y, z, tx, ty, tz, strength }, ... } (see "scrapes" below)
-- A restore that ended short (a point that wouldn't go deep enough) must not make the record lose the dents
-- it couldn't put back: they are reported at least as deep as saved until the car is repaired (every point
-- reads flat again).
local floor = {}         -- entity -> the saved dents
local restoredAt = {}    -- entity -> GetGameTimer() of its last restore
local effects = {}       -- entity -> when its restore's bullets and sweeps are over and their debris settled
local SETTLE_MS = 600
local pendingLive = {}   -- entity -> its recipe waits for a live screen (see Damage.liveCover)

--- Under a fade nothing reads back and dent hits are partly lost: when any of these cars' rebuilds waits for a
--- live screen, lift the fade under a black cover drawn every frame (the world draws beneath it, so dents land and
--- read back), wait until they are done, then put the fade back and take the cover away.
--- The caller then fades in as it would have.
function Damage.liveCover(vehs, ms)
    local any = false
    for _, v in ipairs(vehs or {}) do if pendingLive[v] then any = true end end
    if not any or not IsScreenFadedOut() then return end
    covering = true
    fx(vehs[1] or 0, 'cover', 'up')
    CreateThread(function()
        while covering do
            DrawRect(0.5, 0.5, 1.0, 1.0, 0, 0, 0, 255)
            HideHudAndRadarThisFrame()
            Wait(0)
        end
    end)
    Wait(0)
    DoScreenFadeIn(0)
    -- Each car's replay takes its rounds and waits for the one before (see replay): the cover lasts as long.
    local long = ms or 4000
    for _, v in ipairs(vehs) do if type(pendingLive[v]) == 'number' then long = long + pendingLive[v] end end
    local t = GetGameTimer() + long
    while GetGameTimer() < t do
        local busy = false
        for _, v in ipairs(vehs) do if pendingLive[v] and DoesEntityExist(v) then busy = true end end
        if not busy then break end
        Wait(0)
    end
    DoScreenFadeOut(0)
    while not IsScreenFadedOut() do Wait(0) end
    Wait(0)
    covering = false
    fx(vehs[1] or 0, 'cover', 'down')
end

--- Is this car's restore still shooting, sweeping or throwing debris? (A fade-in waits for it.)
function Damage.busy(veh) return effects[veh] ~= nil and GetGameTimer() < effects[veh] end

--- Wait (up to ms) until Damage.busy is over.
function Damage.waitSettled(veh, ms)
    local t = GetGameTimer() + (ms or 4000)
    while Damage.busy(veh) and GetGameTimer() < t do Wait(0) end
end
-- The cars this game restored or first took up since this resource started. A car that still says this player
-- restored it (pdDmgBy) but isn't here was restored before a restart of this resource: what this game knew of
-- its saved dents is gone, and reporting it saved a shallower car (2026-12-03). It isn't reported.
local mine = {}
-- Cars another player's game restored and this one took over (they got out, this player drives): { saved = its
-- pdDamage as saved then, base = { [point] = depth } read then, body = its body health }. This game's copy only shows
-- the network's few damage levels, so what it reads is counted from that reading, on top of what is saved.
local taken = {}
local recipeOf = {}      -- entity -> { key, recipe }: the recipe last made or replayed, for the dents of key
local sent = {}          -- entity -> { sig, at }: what was last reported
local fixGlass           -- (below)
-- Cracked windscreens. A bullet cracks a windscreen (a spider-web hole, the glass stays) and the game then
-- reports it not intact, exactly as one smashed out (IS_VEHICLE_WINDOW_INTACT, 2026-12-04): saved as broken, it
-- came back missing. A windscreen a bullet turned not intact is noted as cracked: it isn't listed as broken
-- (so nothing removes it) and the restore's hole bullets crack it again. A crack from a crash can't be told
-- from a smash: it still comes back as broken.
local WINDSCREENS = { 6, 7 }
local cracked = {}       -- entity -> { [window] = true }
local glassWas = {}      -- entity -> { [window] = intact } a moment ago (owned cars this game controls)
local function dentKey(dents)
    local t = {}
    for i, d in ipairs(dents) do t[i] = d[1] .. ',' .. d[2] .. ',' .. d[3] .. ',' .. d[4] end
    return table.concat(t, ';')
end

--- Everything this file keeps of a car's damage (props.pdDamage).
function Damage.read(veh)
    local s = { v = 1, dents = Damage.dents(veh), windows = {}, lights = {}, bumpers = {},
        -- The "shader layer" Online keeps with every saved car (net_vehicle_setup.sch: GET_VEHICLE_ENVEFF_SCALE):
        -- the worn / patina look some models have. Whole hundredths.
        enveff = math.floor(GetVehicleEnveffScale(veh) * 100 + 0.5) }
    local fl, tk = floor[veh], taken[veh]
    if tk and #s.dents == 0 and tk.body < 990 and GetVehicleBodyHealth(veh) >= 999.0 then
        Damage.whole(veh)                   -- repaired
        fl, tk = nil, nil
    end
    if tk then
        local at, out = {}, {}
        for _, f in ipairs(tk.saved.dents or {}) do
            local d = { f[1], f[2], f[3], f[4] }
            out[#out + 1] = d
            at[f[1] .. ',' .. f[2] .. ',' .. f[3]] = d
        end
        for _, d in ipairs(s.dents) do
            local key = d[1] .. ',' .. d[2] .. ',' .. d[3]
            local grown = d[4] - (tk.base[key] or 0)
            if grown > 2 then
                if at[key] then at[key][4] = math.min(2000, at[key][4] + grown)
                elseif #out < MAX_POINTS then out[#out + 1] = { d[1], d[2], d[3], grown } end
            end
        end
        s.dents = out
    elseif fl then
        local dented = false
        for _, d in ipairs(s.dents) do if d[4] > 2 then dented = true break end end
        if not dented then
            floor[veh] = nil                -- repaired
        else
            local at = {}
            for i, d in ipairs(s.dents) do at[d[1] .. ',' .. d[2] .. ',' .. d[3]] = i end
            for _, f in ipairs(fl) do
                local i = at[f[1] .. ',' .. f[2] .. ',' .. f[3]]
                if not i then s.dents[#s.dents + 1] = { f[1], f[2], f[3], f[4] }
                elseif s.dents[i][4] < f[4] then s.dents[i][4] = f[4] end
            end
        end
    end
    for i = 0, 7 do
        if windowExists(veh, i) and not IsVehicleWindowIntact(veh, i) then
            if cracked[veh] and cracked[veh][i] then
                s.cracked = s.cracked or {}
                s.cracked[#s.cracked + 1] = i
            else
                s.windows[#s.windows + 1] = i
            end
        elseif cracked[veh] then
            cracked[veh][i] = nil         -- whole again: repaired
        end
    end
    if tk then
        local broken = {}
        for _, i in ipairs(s.windows) do broken[i] = true end
        for _, i in ipairs(tk.saved.windows or {}) do if not broken[i] then s.windows[#s.windows + 1] = i end end
        for k, v in pairs(tk.saved.lights or {}) do s.lights[k] = v end
        for k, v in pairs(tk.saved.bumpers or {}) do s.bumpers[k] = v end
    end
    if ask(LEFT_HEADLIGHT_DAMAGED, veh) then s.lights.l = true end
    if ask(RIGHT_HEADLIGHT_DAMAGED, veh) then s.lights.r = true end
    for key, front in pairs({ f = true, r = false }) do
        if ask(BUMPER_BROKEN_OFF, veh, front) then s.bumpers[key] = 'off'
        elseif ask(BUMPER_BOUNCING, veh, front) then s.bumpers[key] = 'loose' end
    end
    -- A repair (pd_carmod: SET_VEHICLE_FIXED, REMOVE_DECALS_FROM_VEHICLE) takes the holes away: no decals and no
    -- dents. Not in the first seconds after a restore, whose bullets may not have landed yet; and never only
    -- because the decals are missing: a restore whose hole bullets missed would lose them for good.
    if not tk and not ask(HAS_DAMAGE_DECALS, veh) and GetGameTimer() - (restoredAt[veh] or 0) > 15000 then
        local dented = false
        for _, d in ipairs(s.dents) do if d[4] > 2 then dented = true break end end
        if not dented then holes[veh] = nil scrapes[veh] = nil end
    end
    s.holes = holes[veh] or {}
    s.scrapes = scrapes[veh] or {}
    return s
end

-- ---- putting it back -------------------------------------------------------------------------------------

local function loadPistol()
    RequestWeaponAsset(PISTOL, 31, 0)
    local t = GetGameTimer() + 2000
    while not HasWeaponAssetLoaded(PISTOL) and GetGameTimer() < t do Wait(0) end
end

--- A script bullet at `at` (world) from `from`: nobody's, silent, unseen.
local function bullet(from, at, damage)
    ShootSingleBulletBetweenCoords(from.x, from.y, from.z, at.x, at.y, at.z, damage, true, PISTOL, 0, false, true, 1000.0)
end

--- Dent the car until each saved point reads its saved depth (close, not exact: a hit is wider than a
--- crash's crumple). Rounds: hit the points furthest short, none within SEP of another this round, wait for
--- the reading to catch up (it lags a few frames), learn each hit point's gain from what its hit did. A
--- point a hit didn't move at all (a weak hit: each point has a threshold, force 1 to 3, below which a hit
--- does nothing, and above it the depth per unit of force varies about fivefold over the car) is hit twice
--- as hard next round, never guessed from nothing: guessing made dents ten times too deep (2026-12-03).
--- Returns the worst shortfall left (metres) and the hits it made, round by round: { { x, y, z (cm), force *
--- 100, round }, ... } (the recipe, see Damage.recipe).
local function restoreDents(veh, dents)
    local made = {}
    if type(dents) ~= 'table' or #dents == 0 then return 0, made end
    local pts, target = {}, {}
    for _, d in ipairs(dents) do
        pts[#pts + 1] = vector3(d[1] / 100, d[2] / 100, d[3] / 100)
        target[#target + 1] = d[4] / 1000
    end
    local gain, force, last, stuck = {}, {}, {}, {}
    local trace = { t0 = GetGameTimer(), rounds = {} }
    Damage.traces[veh] = trace
    local function depth(n) local o = pts[n] return #GetVehicleDeformationAtPos(veh, o.x, o.y, o.z) end
    local worst = 0
    local waited = false
    local rounds = 0
    while rounds < ROUNDS do
        if not DoesEntityExist(veh) then return worst, made end
        -- Nothing last round's hits did shows yet: give the reading one more round to catch up.
        if next(last) and not waited then
            local any = false
            for n, l in pairs(last) do
                if depth(n) - l.before > 0.0005 then any = true break end
            end
            if not any then
                waited = true
                trace.rounds[#trace.rounds + 1] = ('%d wait'):format(GetGameTimer() - trace.t0)
                Wait(ROUND_MS)
                goto continue
            end
        end
        waited = false
        rounds = rounds + 1
        for n, l in pairs(last) do
            local got = depth(n) - l.before
            if got > 0.0005 then
                gain[n] = got / math.max(0.5, l.f - TUNE.F0)
                if got < 0.002 and l.f >= 8 then stuck[n] = true end    -- saturated: deeper won't go
            elseif l.f >= MAX_F then
                stuck[n] = true
            else
                force[n] = math.min(MAX_F, l.f * 2)
            end
        end
        last = {}
        do
            local todo = {}
            worst = 0
            for n = 1, #pts do
                local cur = depth(n)
                local miss = target[n] - cur
                if miss > worst then worst = miss end
                if not stuck[n] and miss > TOL then todo[#todo + 1] = { n = n, miss = miss, cur = cur } end
            end
            local nStuck = 0
            for _ in pairs(stuck) do nStuck = nStuck + 1 end
            trace.rounds[#trace.rounds + 1] = ('%d todo %d worst %.0fmm stuck %d'):format(GetGameTimer() - trace.t0, #todo, worst * 1000, nStuck)
            if #todo == 0 then return worst, made end
            table.sort(todo, function(a, b) return a.miss > b.miss end)
            local hit = {}
            for _, t in ipairs(todo) do
                local o = pts[t.n]
                local clear = true
                for _, h in ipairs(hit) do if #(h - o) < SEP then clear = false break end end
                if clear then
                    -- A hit dents about gain * (force - F0): force 2 dented a Sultan's front 5 mm, force 6 40 mm.
                    -- Taken as proportional to force, the gain learned from a weak hit asked for force 20 at once and
                    -- the recipe came out twice as deep as the car; capping each point's force at double its last
                    -- left a crashed Sultan 45 mm short on average after all 16 rounds (2026-12-07,
                    -- snippets/dent_overshoot.lua and dent_trial.lua: F0 2.0 came out best, 8-17 mm on Joe's cars).
                    local f = gain[t.n] and math.min(MAX_F, TUNE.F0 + math.max(0.5, t.miss / gain[t.n] * DAMP)) or force[t.n] or FIRST_F
                    SetVehicleDamage(veh, o.x, o.y, o.z, f, 1000.0, true)
                    made[#made + 1] = { cm(o.x), cm(o.y), cm(o.z), math.floor(f * 100 + 0.5), rounds }
                    last[t.n] = { before = t.cur, f = f }
                    hit[#hit + 1] = o
                end
            end
        end
        Wait(ROUND_MS)
        ::continue::
    end
    return worst, made
end

-- ---- recipes -------------------------------------------------------------------------------------------
-- Dents don't change at all while the screen is faded out (nothing is drawn): every hit made meanwhile lands on
-- the first frame drawn after (2026-12-03: a garage's cars, dressed under the walk-in fade, came out 15 cm too
-- deep, the reading flat until the fade lifted). So the reading can't steer a restore under a fade. Instead the
-- game that reports a car's dents also works out, on a hidden copy of the car while the screen is live, the hits
-- that rebuild them from a clean car (the recipe, saved with them); a restore replays it without reading (under
-- a fade too: it all lands in the first frame drawn). The same hits on a clean car of the same model and parts
-- dent it the same way.

--- lib.setVehicleProperties for a car whose damage goes back on: with GTA's auto-repair off first. Setting a
--- car's extras (ox_lib sets the saved ones) repairs it completely, dents, glass and all, and the repair can land
--- after the damage went back on: the Premier came out of the garage flat every time, other cars more or less
--- dented by chance (2026-12-04). SET_VEHICLE_AUTO_REPAIR_DISABLED (FiveM's) stops that; ox_lib has the call
--- commented out.
function Damage.dress(veh, props)
    SetVehicleAutoRepairDisabled(veh, true)
    if props and next(props) then lib.setVehicleProperties(veh, props) end
end

--- Mod parts (a blower bonnet, a body kit) stream in after lib.setVehicleProperties; dents put on before
--- they are in come out shallow.
local function waitMods(veh)
    local t = GetGameTimer() + 3000
    while DoesEntityExist(veh) and not yes(IsVehicleModLoadDone(veh)) and GetGameTimer() < t do Wait(0) end
end

local function waitLive(ms)
    local t = GetGameTimer() + (ms or 10000)
    while (IsScreenFadedOut() or IsScreenFadingOut()) and GetGameTimer() < t do Wait(100) end
    return not IsScreenFadedOut()
end

-- Dent work (a recipe made on its copy, a replay, a steered restore) one car at a time, REPLAY_GAP_MS after the
-- last: hits on different cars in the same frames interfere. The garage's cars all replayed in one frame and one or
-- two got nothing (2026-12-05); six cars making their recipes at once made recipes that came out 50-100 mm deep
-- replayed alone, where each made alone came out 8-16 mm (2026-12-07).
local REPLAY_GAP_MS = 250
local dentBusy, dentFreeAt = false, 0
local function dentWork(fn, ...)
    while dentBusy or GetGameTimer() < dentFreeAt do Wait(0) end
    dentBusy = true
    local ok, a, b = pcall(fn, ...)
    dentBusy, dentFreeAt = false, GetGameTimer() + REPLAY_GAP_MS
    if not ok then error(a) end
    return a, b
end

--- The hits that rebuild `dents` on a clean car like `veh` (its model and parts): { { x, y, z, f, round } } or
--- nil (no dents, or the screen stayed faded). About a second and a half.
function Damage.recipe(veh, dents, props)
    if type(dents) ~= 'table' or #dents == 0 then return {} end
    if not waitLive() or not DoesEntityExist(veh) then return nil end
    local model = GetEntityModel(veh)
    local p = GetEntityCoords(PlayerPedId())
    -- 300 m up: its dent rounds can break its glass and its tyres burst as it is dressed, and 25 m up those were
    -- heard in the street (2026-12-05). Dents land the same that far off (2.6 cm at 25 m and at 300 m).
    local copy = CreateVehicle(model, p.x, p.y, p.z + Damage.COPY_UP, 0.0, false, false)
    if copy == 0 then return nil end
    SetEntityVisible(copy, false, false)
    SetEntityCollision(copy, false, false)
    FreezeEntityPosition(copy, true)
    Damage.dress(copy, props or lib.getVehicleProperties(veh))
    waitMods(copy)
    Wait(ROUND_MS)
    fx(copy, 'recipe-copy', ('start at %.0f,%.0f,%.0f for %s'):format(p.x, p.y, p.z + Damage.COPY_UP, tostring(Entity(veh).state.vehicleid)))
    local _, made = dentWork(restoreDents, copy, dents)
    local broke = {}
    for i = 0, 7 do if windowExists(copy, i) and not IsVehicleWindowIntact(copy, i) then broke[#broke + 1] = i end end
    fx(copy, 'recipe-copy', ('done hits %d glass broken [%s]'):format(#made, table.concat(broke, ',')))
    DeleteEntity(copy)
    return made
end

--- Replay a recipe on a clean car (no reading), round by round with the screen live. Under a fade only the last
--- frame's hits land (a 71-hit recipe replayed round by round came out 3.8 cm deep of 24, 2026-12-03); all in one
--- frame lost depth wherever a recipe hits one point more than once (2026-12-07): see the loop below.
local ROUND_GAP_MS = 50      -- between a replay's rounds
local function roundsOf(recipe)
    local n, last = 0, nil
    for _, h in ipairs(recipe) do if h[5] ~= last then n = n + 1 last = h[5] end end
    return n
end
--- How long replaying a recipe takes (ms), for a cover that waits for it.
function Damage.replayMs(recipe) return type(recipe) == 'table' and roundsOf(recipe) * ROUND_GAP_MS or 0 end
local function replay(veh, recipe, oneFrame)
    if not DoesEntityExist(veh) then return end
    -- A recipe saved before RECIPE_V: the old way, every hit in one frame, as its record's dents were read after
    -- (see Damage.apply).
    if oneFrame then
        local flat = {}
        for i, h in ipairs(recipe) do flat[i] = { h[1], h[2], h[3], h[4], 0 } end
        recipe = flat
    end
    -- One car at a time (dentWork).
    dentWork(function()
        if not DoesEntityExist(veh) then return end
        Damage.replays[#Damage.replays + 1] = ('%d %s hits%d fade%s fading%s vis%s ctl%s frozen%s'):format(GetGameTimer(),
            tostring(Entity(veh).state.vehicleid), #recipe, tostring(IsScreenFadedOut()), tostring(IsScreenFadingIn()),
            tostring(IsEntityVisible(veh)), tostring(NetworkHasControlOfEntity(veh)), tostring(IsEntityPositionFrozen(veh)))
        while #Damage.replays > 40 do table.remove(Damage.replays, 1) end
        fx(veh, 'dents', ('replay %d hits%s'):format(#recipe, Damage.skip.dents and ' SKIPPED' or ''))
        if Damage.skip.dents then return end
        -- Round by round, ROUND_GAP_MS apart, as the recipe was made: hits near each other within a frame or two
        -- don't add up. A 92-hit recipe all in one frame came out at half its copy's depth, one round a frame 12%
        -- short; with 33 ms or more between rounds the same every time (2026-12-07, snippets/dent_overshoot.lua).
        -- Needs a live screen: every caller replays with the world drawn (under a fade only the last frame's hits
        -- land, see Damage.liveCover).
        local last
        for _, h in ipairs(recipe) do
            if last ~= nil and h[5] ~= last then
                Wait(ROUND_GAP_MS)
                if not DoesEntityExist(veh) then return end
            end
            last = h[5]
            SetVehicleDamage(veh, h[1] / 100, h[2] / 100, h[3] / 100, h[4] / 100, 1000.0, true)
        end
    end)
end

local function restoreLights(veh, lights)
    if type(lights) ~= 'table' then return end
    for key, bone in pairs({ l = 'headlight_l', r = 'headlight_r' }) do
        -- Even when it already reads broken: a hard dent sets the flag with the glass left whole (2026-12-03).
        local b = GetEntityBoneIndexByName(veh, bone)
        if lights[key] and b ~= -1 then
            local at = GetWorldPositionOfEntityBone(veh, b)
            local off = GetOffsetFromEntityGivenWorldCoords(veh, at.x, at.y, at.z)
            local from = GetOffsetFromEntityInWorldCoords(veh, off.x, off.y + 1.5, off.z + 0.1)
            local what, pos, word = probe(from, at + (at - from) * 0.3, veh)
            fx(veh, 'light', ('%s first hit %s%s'):format(key, word, Damage.skip.lights and ' SKIPPED' or what ~= 'car' and ' NOT FIRED' or ''))
            if not Damage.skip.lights and what == 'car' then bullet(from, pos + (pos - from) / #(pos - from) * 0.02, 5) end
        end
    end
end

--- Bullet holes from a list of { x, y, z, dx, dy, dz } (offset cm, direction * 100, both car-relative).
function Damage.restoreHoles(veh, list)
    if type(list) ~= 'table' or #list == 0 then return end
    loadPistol()
    for _, h in ipairs(list) do
        if not DoesEntityExist(veh) then return end
        local at = GetOffsetFromEntityInWorldCoords(veh, h[1] / 100, h[2] / 100, h[3] / 100)
        local dir = vector3(h[4] / 100, h[5] / 100, h[6] / 100)
        -- From just outside the hole: further out, a garage car parked nose to the wall had the bullet start
        -- behind the wall and hit that instead (2026-12-03).
        local from = GetOffsetFromEntityInWorldCoords(veh, h[1] / 100 - dir.x * 0.35, h[2] / 100 - dir.y * 0.35, h[3] / 100 - dir.z * 0.35)
        -- Only where the line meets the car, and the bullet ends there. A script bullet flies on past its end
        -- point, and one that misses the car (a hole logged under the sill, or the shooter's impact a few metres
        -- off) hit the garage floor or wall: dark impact marks round the cars (2026-12-05, devDamage('fx')).
        local what, pos, word = probe(from, at + (at - from) * 1.7, veh)
        fx(veh, 'hole', ('%d,%d,%d first hit %s%s'):format(h[1], h[2], h[3], word,
            Damage.skip.holes and ' SKIPPED' or what ~= 'car' and ' NOT FIRED' or ''))
        if not Damage.skip.holes and what == 'car' then bullet(from, pos + (pos - from) / #(pos - from) * 0.02, 0) end
        Wait(0)
    end
end

--- Only the saved windows broken (a hard dent can break glass the car still had); cracked ones left as they are.
fixGlass = function(veh, windows)
    local broken = {}
    for _, i in ipairs(type(windows) == 'table' and windows or {}) do broken[i] = true end
    for i = 0, 7 do
        if windowExists(veh, i) and not (cracked[veh] and cracked[veh][i]) then
            if broken[i] and IsVehicleWindowIntact(veh, i) then
                -- Taken out, as ox_lib does with a saved car's broken windows: SMASH_VEHICLE_WINDOW bangs as loud as a
                -- tyre bursting (-24 dB) and throws shards; REMOVE_VEHICLE_WINDOW is silent (2026-12-05).
                fx(veh, 'smash', ('window %d removed%s'):format(i, Damage.skip.smash and ' SKIPPED' or ''))
                if not Damage.skip.smash then RemoveVehicleWindow(veh, i) end
            elseif not broken[i] and not IsVehicleWindowIntact(veh, i) then
                fx(veh, 'fix', ('window %d%s'):format(i, Damage.skip.fix and ' SKIPPED' or ''))
                if not Damage.skip.fix then FixVehicleWindow(veh, i) end
            end
        end
    end
end

local function setHealth(veh, props)
    if props.bodyHealth then SetVehicleBodyHealth(veh, props.bodyHealth + 0.0) end
    if props.engineHealth then SetVehicleEngineHealth(veh, props.engineHealth + 0.0) end
    if props.tankHealth then SetVehiclePetrolTankHealth(veh, props.tankHealth + 0.0) end
end

--- Put a car's saved damage back (after lib.setVehicleProperties, by the client that controls it); takes
--- about a second with dents. Marks the car as restored by this client (`pdDmgBy`), which then reports it.
function Damage.apply(veh, props)
    props = props or {}
    local s = props.pdDamage
    if type(s) == 'table' then
        -- No reports until the restore has landed and been read as the baseline (below): read under a fade,
        -- before the hits land, the car is flat, and that was saved over its dents (2026-12-03).
        sent[veh] = { sig = '', at = math.huge }
        taken[veh] = nil
        if type(s.cracked) == 'table' and #s.cracked > 0 then
            cracked[veh] = {}
            for _, i in ipairs(s.cracked) do cracked[veh][i] = true end
        end
        if type(s.enveff) == 'number' then SetVehicleEnveffScale(veh, s.enveff / 100) end
        loadPistol()
        waitMods(veh)
        -- Under a fade the recipe waits for a live screen (Damage.liveCover), then goes on round by round (see
        -- replay). Hits made under a fade are only kept a short while: a
        -- garage's first car, rebuilt a second or two before the fade lifted, came out flat while the last one
        -- kept its dents, which car changing walk-in to walk-in (2026-12-04).
        local lateReplay = false
        -- A recipe from before RECIPE_V is replayed as it was made to be (one from before version 2 in one frame:
        -- it lands deeper in rounds, and its record's dents were read after one-frame replays), then a new recipe
        -- is made and reported (below).
        local rv = tonumber(s.rv) or 0
        local remake = type(s.recipe) == 'table' and #s.recipe > 0 and rv < RECIPE_V
        local oldRecipe = remake and rv < 2
        if type(s.recipe) == 'table' and #s.recipe > 0 then
            if IsScreenFadedOut() or IsScreenFadingOut() then
                lateReplay = true
                -- Damage.liveCover lifts the fade under a black cover for it, for as long as its replay takes
                pendingLive[veh] = Damage.replayMs(s.recipe) + REPLAY_GAP_MS
            else
                replay(veh, s.recipe, oldRecipe)
            end
        elseif type(s.dents) == 'table' and #s.dents > 0 then
            -- An older record (no recipe): steered by the reading, which needs the screen live.
            waitLive()
            fx(veh, 'dents', 'steered ' .. #s.dents)
            dentWork(restoreDents, veh, s.dents)
        end
        -- A restore comes out a little shallower than saved here and there: reported as read, the dents would
        -- fade away over a few garage visits. The saved ones are a floor until the car is repaired.
        floor[veh] = type(s.dents) == 'table' and #s.dents > 0 and s.dents or nil
        if not DoesEntityExist(veh) then return end
        fixGlass(veh, s.windows)
        holes[veh] = type(s.holes) == 'table' and #s.holes > 0 and s.holes or nil
        scrapes[veh] = type(s.scrapes) == 'table' and #s.scrapes > 0 and s.scrapes or nil
        restoredAt[veh] = GetGameTimer()
        setHealth(veh, props)
        -- Then, once the car is shown (a garage car is hidden while it is dressed; a bullet leaves no hole in a
        -- hidden car, and these were lost, 2026-12-03), still under the fade where there is one (bullets and
        -- sweeps work then, and their glass shards and dust burst out in view when this waited for the screen,
        -- 2026-12-03): the headlight and hole bullets, the scrape sweeps, the health after them (the headlight
        -- bullets take some). Damage.busy says when that is over and the debris has settled. Once the screen is
        -- live, the glass is checked again (the replayed dents land then) and what the car reads is taken as
        -- the baseline, so it isn't reported (nor its recipe worked out again) until something really changes.
        effects[veh] = math.huge
        CreateThread(function()
            local t = GetGameTimer() + 5000
            while DoesEntityExist(veh) and not IsEntityVisible(veh) and GetGameTimer() < t do Wait(0) end
            if not DoesEntityExist(veh) then effects[veh] = nil return end
            fixGlass(veh, s.windows)
            restoreLights(veh, s.lights)
            Damage.restoreHoles(veh, s.holes)
            Damage.restoreScrapes(veh, s.scrapes)
            -- A heavy sweep can break glass or knock the bonnet open: the glass as saved, every part that is
            -- still on shut.
            fixGlass(veh, s.windows)
            for i = 0, 5 do
                if GetIsDoorValid(veh, i) and not IsVehicleDoorDamaged(veh, i) and GetVehicleDoorAngleRatio(veh, i) > 0.01 then
                    SetVehicleDoorShut(veh, i, true)
                end
            end
            restoredAt[veh] = GetGameTimer()
            Wait(300)
            if not DoesEntityExist(veh) then effects[veh] = nil return end
            setHealth(veh, props)
            effects[veh] = GetGameTimer() + SETTLE_MS
            waitLive()
            local function total()
                local sum = 0
                for _, d in ipairs(type(s.dents) == 'table' and s.dents or {}) do
                    sum = sum + #GetVehicleDeformationAtPos(veh, d[1] / 100, d[2] / 100, d[3] / 100)
                end
                return sum
            end
            local before = DoesEntityExist(veh) and total() or 0
            local replayed = lateReplay and DoesEntityExist(veh)
            if replayed then replay(veh, s.recipe, oldRecipe) end
            -- With the screen live the reading shows whether the replay landed (it reads within about 0.6 s). Only
            -- logged: putting more on a car that read short (a top-up steered by the reading, then the recipe
            -- again) overshot, as the reading can lag and late hits pile up (a Premier 40 mm over its record on
            -- average, a Dominator 668 mm at worst, 15 walk-ins 2026-12-05).
            if replayed then
                CreateThread(function()
                    local want = 0
                    for _, d in ipairs(type(s.dents) == 'table' and s.dents or {}) do want = want + d[4] / 1000 end
                    if want <= 0 then return end
                    local rose, t0 = false, GetGameTimer()
                    while not rose and GetGameTimer() - t0 < 3000 and DoesEntityExist(veh) do
                        Wait(ROUND_MS)
                        rose = total() - before > math.max(0.002, want * 0.25)
                    end
                    if DoesEntityExist(veh) then
                        fx(veh, 'dents', ('reading %s after %d ms'):format(rose and 'rose' or 'never rose', GetGameTimer() - t0))
                    end
                end)
            end
            -- Glass the dents broke goes back before the cover lifts (it was fixed a second after the
            -- garage showed, 2026-12-05).
            if DoesEntityExist(veh) then fixGlass(veh, s.windows) end
            pendingLive[veh] = nil
            -- The replayed dents land on the first frame drawn and throw their debris (paint flakes over the
            -- floor in the garage's first frames, 2026-12-03): a restored car has nothing else flying, so for a
            -- second every particle round it goes.
            local untilMs = GetGameTimer() + 1000
            while GetGameTimer() < untilMs and DoesEntityExist(veh) do
                local c = GetEntityCoords(veh)
                RemoveParticleFxInRange(c.x, c.y, c.z, 5.0)
                Wait(0)
            end
            if not DoesEntityExist(veh) then return end
            fixGlass(veh, s.windows)
            if NetworkGetEntityIsNetworked(veh) then
                local now = Damage.read(veh)
                sent[veh] = { sig = Damage.signature(veh, now), at = GetGameTimer() }
                if type(s.recipe) == 'table' and not remake then
                    recipeOf[veh] = { key = dentKey(now.dents), recipe = s.recipe }
                elseif remake and mine[veh] then
                    -- Reports wait for a live screen (the garage's fade-in comes after this).
                    CreateThread(function()
                        Wait(500)
                        waitLive()
                        while IsScreenFadingIn() do Wait(50) end
                        if not DoesEntityExist(veh) then return end
                        fx(veh, 'dents', 'old recipe: a new one reported')
                        Damage.report(veh, true, s.dents)
                    end)
                end
            end
        end)
    end
    if DoesEntityExist(veh) and NetworkGetEntityIsNetworked(veh) and NetworkHasControlOfEntity(veh) then
        Entity(veh).state:set('pdDmgBy', myId, true)
        mine[veh] = true
    end
end

--- Copy one car's damage onto another (the drive-in's local clone). noDecals: its holes and scrapes aren't
--- made (the caller moves the car's own decals over, MOVE_VEHICLE_DECALS).
function Damage.copy(from, to, noDecals)
    local s = Damage.read(from)
    if noDecals then s.holes, s.scrapes = {}, {} end
    local props = { pdDamage = s, bodyHealth = GetVehicleBodyHealth(from),
        engineHealth = GetVehicleEngineHealth(from), tankHealth = GetVehiclePetrolTankHealth(from) }
    Damage.apply(to, props)
end

-- ---- scrapes -------------------------------------------------------------------------------------------
-- Scrapes and scuffs are decals the game makes where a car touches something hard; no native reads or makes
-- them (ADD_DECAL leaves nothing on a car, whatever the render setting: all 183 tried, 2026-12-03). A real
-- touch does: a hidden RC car (`rcbandito`, small, a car's materials) swept along a car's side leaves the
-- game's own scratch lines, with no dent, no health lost, no glass broken (a full-size car as the rubber
-- dented 10 cm and smashed windows). So each new contact while the car is out is logged (the point on the
-- model box towards the last hit's normal, which points from the car at what it hit; the way it was sliding
-- along the surface; light / medium / heavy by speed), and a restore sweeps a hidden RC car through each.

local RUBBER = joaat('rcbandito')
local SCRAPE_MIN_SPEED = 2.5          -- m/s: slower touches leave nothing worth keeping
local SCRAPE_MERGE = 0.45             -- m: a new scrape this close to a logged one only raises its strength
local SCRAPE_SPEED = { 4.0, 6.0, 9.0 }       -- the sweep per strength (m/s)
local SCRAPE_GAP = { 0.25, 0.21, 0.17 }      -- the rubber's middle out from the surface per strength (m)

--- The point on a model's box towards local direction n from its middle.
local function boxPoint(model, n)
    local min, max = GetModelDimensions(model)
    local mid = (min + max) / 2
    local half = (max - min) / 2
    local t = math.huge
    for _, a in ipairs({ 'x', 'y', 'z' }) do
        if math.abs(n[a]) > 0.01 then t = math.min(t, half[a] / math.abs(n[a])) end
    end
    return mid + n * t
end

local lastTouch = {}     -- entity -> { at, p } the last contact logged

local function logScrape(veh)
    local speed = GetEntitySpeed(veh)
    local last = lastTouch[veh]
    local nw = GetCollisionNormalOfLastHitForEntity(veh)
    if #nw < 0.5 then return end
    local o = GetEntityCoords(veh)
    local n = GetOffsetFromEntityGivenWorldCoords(veh, o.x + nw.x, o.y + nw.y, o.z + nw.z)
    n = n / #n
    if n.z < -0.6 or n.z > 0.8 then return end               -- the underside, or something on the roof
    local p = boxPoint(GetEntityModel(veh), n)
    if last and GetGameTimer() - last.at < 300 and #(last.p - p) < 0.5 then return end
    lastTouch[veh] = { at = GetGameTimer(), p = p }
    if speed < SCRAPE_MIN_SPEED then return end
    local v = GetEntitySpeedVector(veh, true)
    local slide = v - n * (v.x * n.x + v.y * n.y + v.z * n.z)
    if #slide < 0.3 then slide = vector3(n.y, -n.x, 0.0) end  -- head-on: across the face
    slide = slide / #slide
    local strength = speed < 8.0 and 1 or speed < 16.0 and 2 or 3
    local list = scrapes[veh] or {}
    for _, sc in ipairs(list) do
        if #(vector3(sc[1], sc[2], sc[3]) / 100 - p) < SCRAPE_MERGE then
            sc[7] = math.max(sc[7], strength)
            scrapes[veh] = list
            return
        end
    end
    list[#list + 1] = { cm(p.x), cm(p.y), cm(p.z), cm(slide.x), cm(slide.y), cm(slide.z), strength }
    while #list > MAX_SCRAPES do table.remove(list, 1) end
    scrapes[veh] = list
end

-- Owned cars this game controls, each frame while one is moving: a new contact is a scrape.
CreateThread(function()
    while true do
        local busy = false
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            -- Not while its own restore runs: the scrape sweeps touch it and were logged as new scrapes, one
            -- more set every garage trip (the Sultan's 4 became 7, 2026-12-04).
            local restoring = effects[veh] ~= nil and GetGameTimer() < effects[veh] + 1000
            if Entity(veh).state.vehicleid and NetworkHasControlOfEntity(veh) and GetEntitySpeed(veh) > 1.0 and not restoring then
                busy = true
                if HasEntityCollidedWithAnything(veh) then logScrape(veh) end
            end
        end
        Wait(busy and 0 or 250)
        for veh in pairs(lastTouch) do if not DoesEntityExist(veh) then lastTouch[veh] = nil end end
    end
end)

--- Make the logged scrapes again: a hidden RC car swept through each, all at once (about a third of a second).
function Damage.restoreScrapes(veh, list)
    if type(list) ~= 'table' or #list == 0 or not DoesEntityExist(veh) then return end
    fx(veh, 'scrapes', ('%d sweeps%s'):format(#list, Damage.skip.scrapes and ' SKIPPED' or ''))
    if Damage.skip.scrapes then return end
    RequestModel(RUBBER)
    local t = GetGameTimer() + 3000
    while not HasModelLoaded(RUBBER) and GetGameTimer() < t do Wait(0) end
    if not HasModelLoaded(RUBBER) then return end
    -- The paths first. A scrape low on the car (a sill, a bumper's bottom edge) put the rubber's wheels on the
    -- floor or inside it (its bottom 0.56 m under the garage floor, 2026-12-05). Such a path is raised until the
    -- rubber's bottom is CLEAR over the ground.
    local rmin = GetModelDimensions(RUBBER)
    local CLEAR = 0.05
    local paths = {}
    local here = GetEntityCoords(veh)
    local okG, ground = GetGroundZFor_3dCoord(here.x, here.y, here.z + 1.0, false)
    for _, sc in ipairs(list) do
        local p = vector3(sc[1], sc[2], sc[3]) / 100
        local slide = vector3(sc[4], sc[5], sc[6]) / 100
        local strength = math.max(1, math.min(3, sc[7] or 1))
        -- Outward: the face of the box the point is on (the largest of its offsets from the middle, in halves).
        local min, max = GetModelDimensions(GetEntityModel(veh))
        local n = p - (min + max) / 2
        n = vector3(n.x / ((max.x - min.x) / 2), n.y / ((max.y - min.y) / 2), n.z / ((max.z - min.z) / 2))
        local ax = math.abs(n.x) >= math.abs(n.y) and math.abs(n.x) >= math.abs(n.z) and 'x'
            or math.abs(n.y) >= math.abs(n.z) and 'y' or 'z'
        n = vector3(ax == 'x' and (n.x > 0 and 1 or -1) or 0, ax == 'y' and (n.y > 0 and 1 or -1) or 0, ax == 'z' and (n.z > 0 and 1 or -1) or 0)
        local mid = p + n * SCRAPE_GAP[strength]
        local from, to = mid - slide * 0.6, mid + slide * 0.6
        local raise = 0
        if yes(okG) then
            for _, q in ipairs({ from, to }) do
                local w = GetOffsetFromEntityInWorldCoords(veh, q.x, q.y, q.z)
                raise = math.max(raise, ground + CLEAR - (w.z + rmin.z))
            end
        end
        if raise > 0 then
            from, to = from + vector3(0.0, 0.0, raise), to + vector3(0.0, 0.0, raise)
            fx(veh, 'raise', ('sweep %d up %.2fm off the floor'):format(#paths + 1, raise))
        end
        paths[#paths + 1] = { from = from, to = to, speed = SCRAPE_SPEED[strength] }
    end
    local sweeps = {}
    for _, pa in ipairs(paths) do
        local a = GetOffsetFromEntityInWorldCoords(veh, pa.from.x, pa.from.y, pa.from.z)
        local r = CreateVehicle(RUBBER, a.x, a.y, a.z, GetEntityHeading(veh), false, false)
        if r ~= 0 then
            SetEntityVisible(r, false, false)
            SetEntityHasGravity(r, false)
            sweeps[#sweeps + 1] = { r = r, from = pa.from, to = pa.to, speed = pa.speed, low = math.huge, n = #sweeps + 1 }
        end
    end
    local t0 = GetGameTimer()
    local done = false
    while not done do
        done = true
        local el = (GetGameTimer() - t0) / 1000
        for _, s in ipairs(sweeps) do
            local len = #(s.to - s.from)
            local k = math.min(1.0, el * s.speed / len)
            if k < 1.0 then done = false end
            if DoesEntityExist(veh) and DoesEntityExist(s.r) then
                local q = GetOffsetFromEntityInWorldCoords(veh, s.from.x + (s.to.x - s.from.x) * k,
                    s.from.y + (s.to.y - s.from.y) * k, s.from.z + (s.to.z - s.from.z) * k)
                local w = (GetOffsetFromEntityInWorldCoords(veh, s.to.x, s.to.y, s.to.z) - GetOffsetFromEntityInWorldCoords(veh, s.from.x, s.from.y, s.from.z)) / len
                SetEntityCoordsNoOffset(s.r, q.x, q.y, q.z, false, false, false)
                SetEntityVelocity(s.r, w.x * s.speed, w.y * s.speed, w.z * s.speed)
                -- Dev log: how close the rubber's bottom comes to the ground under it.
                if yes(okG) and q.z + rmin.z - ground < s.low then s.low = q.z + rmin.z - ground end
            end
        end
        Wait(0)
    end
    for _, s in ipairs(sweeps) do
        fx(veh, 'sweep', ('%d from %.2f,%.2f,%.2f lowest %.2fm over ground'):format(s.n, s.from.x, s.from.y, s.from.z, s.low))
        if DoesEntityExist(s.r) then DeleteEntity(s.r) end
    end
    SetModelAsNoLongerNeeded(RUBBER)
end

-- ---- bullet holes while the car is out -------------------------------------------------------------------

local function isBullet(weapon) return weapon and weapon ~= 0 and GetWeaponDamageType(weapon) == 3 end

AddEventHandler('gameEventTriggered', function(name, args)
    if name ~= 'CEventNetworkEntityDamage' then return end
    local victim, attacker, weapon = args[1], args[2], args[7]
    if not victim or not IsEntityAVehicle(victim) or not Entity(victim).state.vehicleid then return end
    if not NetworkHasControlOfEntity(victim) or not isBullet(weapon) then return end
    if not attacker or attacker == 0 or not IsEntityAPed(attacker) then return end
    local ok, at = GetPedLastWeaponImpactCoord(attacker)
    if not yes(ok) or #(at - GetEntityCoords(victim)) > 6.0 then return end
    local from = GetPedBoneCoords(attacker, 0xDEAD, 0.0, 0.0, 0.0)   -- SKEL_R_Hand: the gun
    local off = GetOffsetFromEntityGivenWorldCoords(victim, at.x, at.y, at.z)
    -- The shooter's last impact is a hit on this car only when it is on the car's box (it was a wall 5.3 m off,
    -- which the restore then shot: a mark on the garage wall, 2026-12-05).
    local min, max = GetModelDimensions(GetEntityModel(victim))
    for _, a in ipairs({ 'x', 'y', 'z' }) do
        if off[a] < min[a] - 0.15 or off[a] > max[a] + 0.15 then return end
    end
    local back = GetOffsetFromEntityGivenWorldCoords(victim, from.x, from.y, from.z)
    local dir = off - back
    if #dir < 0.01 then return end
    dir = dir / #dir
    local list = holes[victim] or {}
    list[#list + 1] = { cm(off.x), cm(off.y), cm(off.z), cm(dir.x), cm(dir.y), cm(dir.z) }
    while #list > MAX_HOLES do table.remove(list, 1) end
    holes[victim] = list
    Damage.noteCracks(victim)
end)

--- After a bullet: a windscreen that was whole a moment ago and isn't now was cracked by it.
function Damage.noteCracks(veh)
    CreateThread(function()
        Wait(0)
        if not DoesEntityExist(veh) then return end
        local was = glassWas[veh] or {}
        for _, i in ipairs(WINDSCREENS) do
            if was[i] and windowExists(veh, i) and not IsVehicleWindowIntact(veh, i) then
                cracked[veh] = cracked[veh] or {}
                cracked[veh][i] = true
            end
        end
    end)
end

--- ox_lib's window list without the cracked windscreens (it would remove them: RemoveVehicleWindow).
function Damage.oxWindows(veh, list)
    if not cracked[veh] or type(list) ~= 'table' then return list end
    local out = {}
    for _, i in ipairs(list) do if not cracked[veh][tonumber(i)] then out[#out + 1] = i end end
    return out
end

-- Which windscreens of the owned cars this game controls are whole, a few times a second.
CreateThread(function()
    while true do
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            if Entity(veh).state.vehicleid and NetworkHasControlOfEntity(veh) then
                local w = glassWas[veh] or {}
                for _, i in ipairs(WINDSCREENS) do w[i] = yes(IsVehicleWindowIntact(veh, i)) end
                glassWas[veh] = w
            end
        end
        for veh in pairs(glassWas) do if not DoesEntityExist(veh) then glassWas[veh] = nil cracked[veh] = nil end end
        Wait(200)
    end
end)

-- A hole made by a script bullet nobody fired (pd_core's test menu, Vehicle damage > Shoot holes): the game's
-- damage report names no shooter, so the tool says where it hit (offset and direction, car-relative metres).
AddEventHandler('pd_property:client:hole', function(veh, off, dir)
    if not DoesEntityExist(veh) or not Entity(veh).state.vehicleid or not NetworkHasControlOfEntity(veh) then return end
    local list = holes[veh] or {}
    list[#list + 1] = { cm(off.x), cm(off.y), cm(off.z), cm(dir.x), cm(dir.y), cm(dir.z) }
    while #list > MAX_HOLES do table.remove(list, 1) end
    holes[veh] = list
    Damage.noteCracks(veh)
end)

-- ---- reporting -------------------------------------------------------------------------------------------

--- A cheap fingerprint of the car's damage: what changes when anything worth saving does.
local function signature(veh, s)
    local depth = 0
    for _, d in ipairs(s.dents) do depth = depth + d[4] end
    return table.concat({ #s.dents, depth // 5, table.concat(s.windows, ','), s.lights.l and 1 or 0, s.lights.r and 1 or 0,
        s.bumpers.f or '', s.bumpers.r or '', #s.holes, #s.scrapes, s.enveff, math.floor(GetVehicleBodyHealth(veh) / 10),
        math.floor(GetVehicleEngineHealth(veh) / 10), math.floor(GetVehiclePetrolTankHealth(veh) / 10),
        math.floor(GetVehicleDirtLevel(veh)), (function()
            local t = {}
            for i = 0, 5 do if IsVehicleDoorDamaged(veh, i) then t[#t + 1] = i end end
            for i = 0, 7 do if IsVehicleTyreBurst(veh, i, false) then t[#t + 1] = 't' .. i end end
            return table.concat(t, ',')
        end)() }, '|')
end

Damage.signature = signature

--- What the server has saved of a car this game controls, now its to report (server/damage.lua takeDamage), or nil.
local function askSaved(veh)
    if not DoesEntityExist(veh) or not NetworkHasControlOfEntity(veh) then return nil end
    local ok, r = pcall(lib.callback.await, 'pd_property:takeDamage', false, VehToNet(veh))
    return ok and type(r) == 'table' and r or nil
end

local held = {}       -- entity -> true: being dressed (client/garage.lua), or taken over: no reports, no second take
function Damage.hold(veh, on) held[veh] = on or nil end

--- A record's props with the car's damage as it is saved now.
function Damage.latest(veh, props)
    local r = askSaved(veh)
    if not r then return props end
    local out = {}
    for k, v in pairs(props or {}) do out[k] = v end
    for k, v in pairs(r) do out[k] = v end
    return out
end

--- Another game restored this car and this one controls it now: its damage is reported from here on.
function Damage.takeOver(veh)
    if held[veh] then return end
    held[veh] = true
    CreateThread(function()
        local r = askSaved(veh)
        if r and DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then
            local s = r.pdDamage
            local base = {}
            for _, d in ipairs(Damage.dents(veh)) do base[d[1] .. ',' .. d[2] .. ',' .. d[3]] = d[4] end
            floor[veh] = type(s.dents) == 'table' and #s.dents > 0 and s.dents or nil
            holes[veh] = type(s.holes) == 'table' and #s.holes > 0 and s.holes or nil
            scrapes[veh] = type(s.scrapes) == 'table' and #s.scrapes > 0 and s.scrapes or nil
            cracked[veh] = nil
            for _, i in ipairs(type(s.cracked) == 'table' and s.cracked or {}) do
                cracked[veh] = cracked[veh] or {}
                cracked[veh][i] = true
            end
            taken[veh] = { saved = s, base = base, body = tonumber(r.bodyHealth) or 1000.0 }
            mine[veh] = true
            -- As it stands is as it is saved: reported when it changes.
            sent[veh] = { sig = signature(veh, Damage.read(veh)), at = GetGameTimer() }
        else
            Wait(3000)
        end
        held[veh] = nil
    end)
end

--- Repaired (pd_carmod, client/repair.lua): nothing of its old damage is kept.
function Damage.whole(veh)
    floor[veh], taken[veh], holes[veh], scrapes[veh], cracked[veh], recipeOf[veh] = nil, nil, nil, nil, nil, nil
end
AddEventHandler('pd_property:client:repaired', function(veh) Damage.whole(veh) end)

--- Send this car's damage now if it changed (force: even if it didn't).
--- dents: report these instead of the car's reading (a recipe remade for a record's own dents, Damage.apply:
--- the reading after a replay differs a little, and saving it drifted records, 2026-12-07).
function Damage.report(veh, force, dents)
    if not DoesEntityExist(veh) or not NetworkHasControlOfEntity(veh) then return end
    -- Nothing reads true while the screen is faded (dents don't update): never report then.
    if IsScreenFadedOut() or IsScreenFadingOut() or IsScreenFadingIn() then return end
    -- Nor while a dev test skips part of a restore: the car is short of its record, and reporting it saved that
    -- (2026-12-05: with the dents skipped, the Rhapsody and the Shinobi read as repaired 15 s later and lost their
    -- holes, scrapes and headlights for good).
    if next(Damage.skip) then return end
    local st = Entity(veh).state
    if not st.vehicleid then return end
    local by = st.pdDmgBy
    if by == -1 then return end
    if by and (by ~= myId or not mine[veh]) then Damage.takeOver(veh) return end
    if not by then
        st:set('pdDmgBy', myId, true)
        mine[veh] = true
    end
    local s = Damage.read(veh)
    local sig = signature(veh, s)
    local last = sent[veh]
    if not force and last and last.sig == sig then return end
    sent[veh] = { sig = sig, at = GetGameTimer() }     -- the reading's: next reported when the car really changes
    if dents then s.dents = dents end
    local p = lib.getVehicleProperties(veh)
    if not Damage.withRecipe(veh, s, p) then
        sent[veh] = nil     -- the screen stayed faded: next time
        return
    end
    if not DoesEntityExist(veh) or not NetworkHasControlOfEntity(veh) then return end
    TriggerServerEvent('pd_property:server:damage', VehToNet(veh), s,
        { windows = Damage.oxWindows(veh, p.windows), doors = p.doors, tyres = p.tyres })
end

--- Put the recipe for s.dents into s (the one already made for these dents, else worked out now: about a
--- second and a half). False when it couldn't be (the screen stayed faded).
function Damage.withRecipe(veh, s, props)
    local key = dentKey(s.dents)
    local known = recipeOf[veh]
    if known and known.key == key then
        s.recipe, s.rv = known.recipe, RECIPE_V
        return true
    end
    local recipe = Damage.recipe(veh, s.dents, props)
    if not recipe then return false end
    recipeOf[veh] = { key = key, recipe = recipe }
    s.recipe, s.rv = recipe, RECIPE_V
    return true
end

CreateThread(function()
    while true do
        Wait(1000)
        local now = GetGameTimer()
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            local st = Entity(veh).state
            if st.vehicleid and not held[veh] and NetworkHasControlOfEntity(veh) and not (sent[veh] and now - sent[veh].at < REPORT_MS) then
                Damage.report(veh)
            end
        end
        for veh in pairs(sent) do if not DoesEntityExist(veh) then sent[veh] = nil end end
        for veh in pairs(holes) do if not DoesEntityExist(veh) then holes[veh] = nil end end
        for veh in pairs(scrapes) do if not DoesEntityExist(veh) then scrapes[veh] = nil end end
        for veh in pairs(floor) do if not DoesEntityExist(veh) then floor[veh] = nil end end
        for veh in pairs(recipeOf) do if not DoesEntityExist(veh) then recipeOf[veh] = nil end end
        for veh in pairs(restoredAt) do if not DoesEntityExist(veh) then restoredAt[veh] = nil end end
        for veh in pairs(effects) do if not DoesEntityExist(veh) then effects[veh] = nil end end
        for veh in pairs(pendingLive) do if not DoesEntityExist(veh) then pendingLive[veh] = nil end end
        for veh in pairs(mine) do if not DoesEntityExist(veh) then mine[veh] = nil end end
        for veh in pairs(taken) do if not DoesEntityExist(veh) then taken[veh] = nil end end
        for veh in pairs(held) do if not DoesEntityExist(veh) then held[veh] = nil end end
        for veh in pairs(Damage.traces) do if not DoesEntityExist(veh) then Damage.traces[veh] = nil end end
    end
end)

-- Other players' games: an owned car's restored bullet holes (state `pdHoles`, set by the server from the
-- record), drawn once per car as it streams in. The controlling client makes its own in Damage.apply.
local holesDrawn = {}
-- Ours: the cars this game rode into (or out of) a garage in, the real car itself (client/garage.lua Prop.carTo): its
-- decals are its own here, holes included, so none are drawn on it (they would land twice). Per handle: once the
-- car streams out and back in, this game's copy has lost them and draws them as any other.
Damage.exact = {}
CreateThread(function()
    while true do
        Wait(1000)
        local me = GetEntityCoords(PlayerPedId())
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            local list = Entity(veh).state.pdHoles
            if list and not holesDrawn[veh] and not Damage.exact[veh] and Entity(veh).state.pdDmgBy ~= myId and Entity(veh).state.pdDmgBy ~= -1
                and #(GetEntityCoords(veh) - me) < 80.0 then
                holesDrawn[veh] = true
                CreateThread(function() Damage.restoreHoles(veh, list) end)
            end
        end
        for veh in pairs(holesDrawn) do if not DoesEntityExist(veh) then holesDrawn[veh] = nil end end
        for veh in pairs(Damage.exact) do if not DoesEntityExist(veh) then Damage.exact[veh] = nil end end
    end
end)

-- Dev (devexec): the damage of the car the player is in (or VNET), and putting a snapshot on a car.
exports('devDamage', function(cmd, net, snap)
    if cmd == 'fx' then return Damage.fxLog end
    if cmd == 'fxclear' then Damage.fxLog = {} return 'ok' end
    if cmd == 'skip' then Damage.skip = snap or {} return Damage.skip end
    if cmd == 'tune' then for k, v in pairs(snap or {}) do TUNE[k] = v end return TUNE end
    if cmd == 'traces' then local t = {} for _, v in pairs(Damage.traces) do t[#t + 1] = v end return t end
    -- net: a network id, or { ent = handle } for a local car
    local veh = type(net) == 'table' and net.ent or net and NetToVeh(net) or GetVehiclePedIsIn(PlayerPedId(), true)
    if veh == 0 or not DoesEntityExist(veh) then return { error = 'no car' } end
    if cmd == 'read' then return Damage.read(veh) end
    if cmd == 'apply' then
        local t = GetGameTimer()
        Damage.apply(veh, { pdDamage = snap })
        return { ms = GetGameTimer() - t }
    end
    if cmd == 'report' then Damage.report(veh, true) return 'sent' end
    if cmd == 'trace' then return Damage.traces[veh] end
    if cmd == 'replays' then return Damage.replays end
    if cmd == 'recipe' then return Damage.recipe(veh, snap) end
    -- A recipe made for these dents (snap; default the car's own reading), replayed on a clean copy of the car 300 m
    -- up and scored against them (mm): how well the recipe and its replay rebuild a car (2026-12-07).
    if cmd == 'trial' then
        local dents = snap or Damage.read(veh).dents
        local t0 = GetGameTimer()
        local recipe = Damage.recipe(veh, dents)
        if not recipe then return { error = 'faded' } end
        local made = GetGameTimer() - t0
        local p = GetEntityCoords(PlayerPedId())
        local c = CreateVehicle(GetEntityModel(veh), p.x + 8.0, p.y, p.z + Damage.COPY_UP, 0.0, false, false)
        SetEntityVisible(c, false, false)
        SetEntityCollision(c, false, false)
        FreezeEntityPosition(c, true)
        Damage.dress(c, lib.getVehicleProperties(veh))
        waitMods(c)
        Wait(ROUND_MS)
        replay(c, recipe)
        Wait(1000)
        local n, abs, signed, worst, want, got = 0, 0, 0, 0, 0, 0
        for _, d in ipairs(dents) do
            local now = #GetVehicleDeformationAtPos(c, d[1] / 100, d[2] / 100, d[3] / 100) * 1000
            local diff = now - d[4]
            n, abs, signed = n + 1, abs + math.abs(diff), signed + diff
            if math.abs(diff) > math.abs(worst) then worst = diff end
            want, got = want + d[4], got + now
        end
        local rounds = recipe[#recipe] and recipe[#recipe][5] or 0
        DeleteEntity(c)
        return { points = n, mean = math.floor(abs / math.max(1, n)), bias = math.floor(signed / math.max(1, n)),
            worst = math.floor(worst), want = math.floor(want), got = math.floor(got), hits = #recipe, rounds = rounds,
            makeMs = made }
    end
    if cmd == 'replay' then replay(veh, snap) return 'ok' end
    if cmd == 'scrapes' then Damage.restoreScrapes(veh, snap) return 'ok' end
    return { by = Entity(veh).state.pdDmgBy, id = Entity(veh).state.vehicleid, holes = holes[veh] and #holes[veh] or 0 }
end)
