-- The apartment's drink and bong activities (AM_MP_PROPERTY_INT.sc), from data/activities.json (their
-- recorded set-up, see tools/property/activities.py). Behaviour follows their code:
--   * props: their host's LOAD_NEW_ACTIVITY_PROPS (networked objects, pairs of an "anim" prop the scene plays
--     and a "dummy" left standing in its place) and HIDE_OLD_ACTIVITY_PROPS (model hides). Where their runner
--     takes the map's own object (GET_CLOSEST_OBJECT_OF_TYPE: the beer bottle, the old bong, the bottles of
--     the classic apartments), the maker hides it and puts a networked copy in its place, because a map object
--     can't be networked here. One member makes them (server/activities.lua), everyone uses them.
--   * idleActivity: in the trigger box (their angled area, 2 m wide), on foot, not running, no weapon wheel:
--     PRINT_HELP(prompt) once; E (released) asks the server for the activity (one user at a time), then the
--     player walks to the first animation's starting point (TASK_GO_STRAIGHT_TO_COORD where they do, else
--     TASK_FOLLOW_NAV_MESH_TO_COORD);
--   * runSyncActivity: a networked synchronised scene of the player and the props, by drunk stage; the old
--     whiskey's loop (another shot with E, stop with Y, until 10 drinks), wine and beer's exits, the bong's
--     lighter flame, sparks and smoke, the wheatgrass's full health; the alcohol / weed hit at the end.
--   * runSyncNewWheatActivity for the new wheatgrass.
-- Masks and helmets come off for it and go back afterwards (their BERD and head prop handling).

local A = {}
local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
A.data = raw and json.decode(raw) or { properties = {}, stageAnims = {} }

-- Their native headers' values (commands_*.sch).
local INSTANT_BLEND_IN, REALLY_SLOW_BLEND_IN, SLOW_BLEND_IN = 1000.0, 2.0, 4.0
local WALK_BLEND_OUT, REALLY_SLOW_BLEND_OUT, SLOW_BLEND_OUT = -1.5, -2.0, -4.0
local SS_USE_PHYSICS, SS_DONT_INTERRUPT, SS_ON_ABORT_STOP, SS_RETURN_TO_START = 1, 4, 8, 32768
local RBF_PLAYER_IMPACT, AIK_DISABLE_HEAD_IK, ENAV_STOP_EXACTLY = 16, 4, 512
local PED_FLAGS = SS_DONT_INTERRUPT | SS_ON_ABORT_STOP | SS_USE_PHYSICS
local PROP_FLAGS = SS_DONT_INTERRUPT | SS_ON_ABORT_STOP
local INPUT_CONTEXT, INPUT_SCRIPT_RUP = 51, 222     -- their CONTROL_ACTION enum (222: right mouse on a keyboard)
local TASK_GO_STRAIGHT = GetHashKey('SCRIPT_TASK_GO_STRAIGHT_TO_COORD')
local TASK_NAV_MESH = GetHashKey('SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD')
local DRINK_LIMIT = 10                       -- their Get_Peds_Drunk_Alcohol_Hit_Count < 10

local cur                                    -- { key, entry, props = { name = net }, hides = {}, helpShown = {} }
local running = nil                          -- the activity in progress (name) or nil

local function v3(v) return vector3((v and v.x) or 0.0, (v and v.y) or 0.0, (v and v.z) or 0.0) end

local function loadDict(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(dict)
end

local function loadModel(hash)
    if HasModelLoaded(hash) then return true end
    RequestModel(hash)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(hash)
end

--- A recorded position or rotation: a vector, or an animation's starting offset from its scene.
local function resolve(p)
    if type(p) ~= 'table' then return vector3(0.0, 0.0, 0.0) end
    if not p.anim then return v3(p) end
    local dict, clip = p.anim[1], p.anim[2]
    if not loadDict(dict) then return vector3(0.0, 0.0, 0.0) end
    local s, r = v3(p.scene), v3(p.sceneRot)
    if p.of == 'rot' then
        return GetAnimInitialOffsetRotation(dict, clip, s.x, s.y, s.z, r.x, r.y, r.z, 0.0, 2)
    end
    return GetAnimInitialOffsetPosition(dict, clip, s.x, s.y, s.z, r.x, r.y, r.z, 0.0, 2)
end

local function entryFor(state)
    if not state or not state.property then return nil end
    local props = A.data.properties
    return props[('%d:%d'):format(state.property, state.variation or 0)] or props[tostring(state.property)]
end

local function entity(name)
    local net = cur and cur.props and cur.props[name]
    if not net or not NetworkDoesNetworkIdExist(net) then return 0 end
    return NetworkGetEntityFromNetworkId(net)
end

local function control(ent)
    if ent == 0 then return false end
    if NetworkHasControlOfEntity(ent) then return true end
    NetworkRequestControlOfEntity(ent)
    local t = GetGameTimer() + 2000
    while not NetworkHasControlOfEntity(ent) and GetGameTimer() < t do
        Wait(0)
        NetworkRequestControlOfEntity(ent)
    end
    return NetworkHasControlOfEntity(ent)
end

-- ---- kinds and columns -------------------------------------------------------------------------------

local OLD_GLASS = { WHISKY_DRINK_ENUM = 'whisky', NEW_WHISKY_ENUM = 'whisky', WINE_DRINK_ENUM = 'wine',
                    NEW_WINE_DRINK_ENUM = 'wine' }

--- The prop playing column `col` of an activity: their initSyncActivity's choice of network index.
local function columnProp(entry, act, col)
    local kind = entry.kind
    local e = act.enumName
    if kind.custom then
        if e == 'NEW_WINE_DRINK_ENUM' then return ({ 'animwinebottleprop', 'animwineglassprop' })[col] end
        if e == 'NEW_WHISKY_ENUM' then
            local suffix = kind.whiskeyUnderStairs and 'understairs' or ''
            return ({ 'animwhiskybottleprop' .. suffix, 'animwhiskyglassprop' .. suffix })[col]
        end
        if e == 'NEW_BONG_ENUM' then return ({ 'animbongprop', 'animlighterprop' })[col] end
        if e == 'NEW_WHEAT_GRASS_ENUM' then return col == 1 and 'animwheatgrassprop' or nil end
        return nil
    end
    if col == 2 and OLD_GLASS[e] then return OLD_GLASS[e] == 'wine' and 'animwineglassprop' or 'animwhiskyglassprop' end
    return ('map:%s:%d'):format(e, col)
end

--- Columns whose prop is the map's own object (the maker hides it and makes a networked copy).
local function mapColumns(entry)
    local out = {}
    if entry.kind.custom then return out end
    for _, act in ipairs(entry.activities) do
        for col = 1, (act.cols or 1) - 1 do
            local name = columnProp(entry, act, col)
            local model = act.anims and act.anims[1] and act.anims[1][col + 1] and act.anims[1][col + 1].model
            if name and name:sub(1, 4) == 'map:' and model and model ~= '' then
                out[#out + 1] = { name = name, model = model, scene = v3(act.scene) }
            end
        end
    end
    return out
end

-- ---- props and hides ---------------------------------------------------------------------------------

local function applyHides(entry)
    cur.hides = {}
    for _, h in ipairs(entry.hides or {}) do
        local p = v3(h.pos)
        local hash = GetHashKey(h.model)
        CreateModelHideExcludingScriptObjects(p.x, p.y, p.z, (h.radius or 2) + 0.0, hash, true)
        cur.hides[#cur.hides + 1] = { p, (h.radius or 2) + 0.0, hash }
    end
end

--- The map's own objects their runner would take (GET_CLOSEST_OBJECT_OF_TYPE within 10 m of the scene): found
--- once the interior has streamed in (up to 10 s), hidden, remembered for the copies.
local function findMapProps(entry, mine)
    mine.mapFound = {}
    local wanted = mapColumns(entry)
    -- The instance (and this) starts while the player still watches the door cutscene outside, so the
    -- interior's objects aren't streamed yet: wait until they are in, then give it 10 s. Searching at once
    -- timed out and left half the map's bottles out (feedback 2026-11-17: the wine never poured).
    local w = GetGameTimer() + 40000
    while Prop.me.stage ~= 'inside' and GetGameTimer() < w and cur == mine do Wait(250) end
    local t = GetGameTimer() + 10000
    repeat
        local missing = 0
        for _, m in ipairs(wanted) do
            if not mine.mapFound[m.name] then
                local hash = GetHashKey(m.model)
                -- Their GET_CLOSEST_OBJECT_OF_TYPE, but only the map's own (not networked) objects: the closest
                -- could be a networked copy, and then the map's bottle was never taken over.
                local obj, best = 0, 10.0
                for _, o in ipairs(GetGamePool('CObject')) do
                    if GetEntityModel(o) == hash and not NetworkGetEntityIsNetworked(o) then
                        local dist = #(GetEntityCoords(o) - m.scene)
                        if dist < best then obj, best = o, dist end
                    end
                end
                if obj ~= 0 then
                    local p = GetEntityCoords(obj)
                    m.pos, m.rot = p, GetEntityRotation(obj, 2)
                    CreateModelHideExcludingScriptObjects(p.x, p.y, p.z, 0.25, hash, true)
                    mine.hides[#mine.hides + 1] = { p, 0.25, hash }
                    mine.mapFound[m.name] = m
                else
                    missing = missing + 1
                end
            end
        end
        if missing == 0 then break end
        Wait(250)
    until GetGameTimer() > t or cur ~= mine
end

local function removeHides()
    for _, h in ipairs(cur and cur.hides or {}) do
        RemoveModelHide(h[1].x, h[1].y, h[1].z, h[2], h[3], false)
    end
end

--- Make every prop as their host does, and report them.
local function makeProps(entry, mine)
    local made = {}
    local key = mine.key
    -- Marked as soon as it has a network id, so the server's clean-up knows it whatever happens next.
    local function note(name, obj)
        made[name] = obj
        if NetworkGetEntityIsNetworked(obj) then Entity(obj).state:set('pdActProp', key, true) end
    end
    -- The player left meanwhile: whoever is asked next makes the set.
    local function left()
        if cur == mine then return false end
        for _, obj in pairs(made) do if DoesEntityExist(obj) then DeleteEntity(obj) end end
        return true
    end
    for _, o in ipairs(entry.objects or {}) do
        local hash = GetHashKey(o.model)
        local loaded = o.name and loadModel(hash)
        if left() then return end
        if loaded then
            local p = resolve(o.pos)
            local obj = CreateObjectNoOffset(hash, p.x, p.y, p.z, true, false, false)
            if o.rot then
                local r = resolve(o.rot)
                SetEntityRotation(obj, r.x, r.y, r.z, 2, true)
            end
            FreezeEntityPosition(obj, true)
            SetEntityVisible(obj, o.visible ~= false, false)
            note(o.name, obj)
            if o.anim then
                loadDict(o.anim[1])
                if left() then return end
                PlayEntityAnim(obj, o.anim[2], o.anim[1], INSTANT_BLEND_IN, false, true, false, 0.0, 0)
            end
            SetModelAsNoLongerNeeded(hash)
        end
    end
    for name, m in pairs(mine.mapFound or {}) do
        local hash = GetHashKey(m.model)
        local loaded = m.pos and loadModel(hash)
        if left() then return end
        if loaded then
            local obj = CreateObjectNoOffset(hash, m.pos.x, m.pos.y, m.pos.z, true, false, false)
            SetEntityRotation(obj, m.rot.x, m.rot.y, m.rot.z, 2, true)
            FreezeEntityPosition(obj, true)
            SetModelAsNoLongerNeeded(hash)
            note(name, obj)
        end
    end
    -- A new object has no network id for a moment; reading it at once gave 0 for some of them, and those
    -- props were dropped (the stilt house's wine bottle and pour: the glass never filled).
    local t = GetGameTimer() + 3000
    local nets = {}
    for name, obj in pairs(made) do
        while not NetworkGetEntityIsNetworked(obj) and GetGameTimer() < t and cur == mine do Wait(0) end
        if left() then return end
        if NetworkGetEntityIsNetworked(obj) then
            Entity(obj).state:set('pdActProp', key, true)    -- the server deletes any it doesn't list
            nets[name] = NetworkGetNetworkIdFromEntity(obj)
        else
            DeleteEntity(obj)
        end
    end
    TriggerServerEvent('pd_property:server:actPropsMade', nets)
end

RegisterNetEvent('pd_property:client:actProps', function(key, props)
    if cur and cur.key == key then cur.props = props end
end)

--- PRE_SET_INTERIOR_ENTITY_SETS: the owner's mess as their interior entity sets (switched on per tier).
local function allMessSets(entry)
    local out = {}
    for _, kind in ipairs({ 'drink', 'smoke' }) do
        for _, tier in ipairs(entry.mess and entry.mess[kind] or {}) do
            for _, name in ipairs(tier) do out[name] = true end
        end
    end
    return out
end

local TIER_DRINK, TIER_SMOKE = { 1, 3, 6 }, { 1, 4, 7 }  -- TIER_1..3_DRINKING / _SMOKING

local function applyMess(entry, mess, mine)
    if not entry.mess then return true end
    -- Just after the warp the ped may not be in the interior yet: the one at its position, else try again later.
    -- The interior at the property's own inside spot (known under the entry fade), else the ped's.
    local state = LocalPlayer.state.pdProperty
    local e0 = state and Prop.prop(state.property).entrance
    e0 = e0 and e0['0']
    local interior, until_ = 0, GetGameTimer() + 10000
    while interior == 0 and GetGameTimer() < until_ do
        if e0 and e0.vinplayerloc then
            local at = Prop.vec(e0.vinplayerloc)
            interior = GetInteriorAtCoords(at.x, at.y, at.z)
        end
        if interior == 0 then
            local ped = PlayerPedId()
            interior = GetInteriorFromEntity(ped)
            if interior == 0 then
                local c = GetEntityCoords(ped)
                interior = GetInteriorAtCoords(c.x, c.y, c.z)
            end
        end
        if interior == 0 then Wait(250) end
    end
    if interior == 0 or cur ~= mine then return false end
    local function tiers(count, limits, sets)
        local on = 0
        for i, limit in ipairs(limits) do if count > limit then on = i end end
        return on > 0 and sets[on] or {}
    end
    local want = {}
    for _, name in ipairs(tiers(mess.drank or 0, TIER_DRINK, entry.mess.drink)) do want[name] = true end
    for _, name in ipairs(tiers(mess.smoked or 0, TIER_SMOKE, entry.mess.smoke)) do want[name] = true end
    -- Only when a set changes: RefreshInterior reloads the whole interior, and its walls vanished for a frame
    -- or two right after walking in (feedback 2026-11-17).
    local changed = false
    for name in pairs(allMessSets(entry)) do
        local on = IsInteriorEntitySetActive(interior, name) == 1 or IsInteriorEntitySetActive(interior, name) == true
        if on and not want[name] then DeactivateInteriorEntitySet(interior, name) changed = true end
        if not on and want[name] then ActivateInteriorEntitySet(interior, name) changed = true end
    end
    if changed then RefreshInterior(interior) end
    mine.messInterior = interior
    return true
end

local function enter(state, entry)
    cur = { key = state.key, variation = state.variation or 0, entry = entry, helpShown = {} }
    applyHides(entry)
    CreateThread(function()
        local mine = cur
        findMapProps(entry, mine)
        while cur == mine and not mine.props do
            local r = lib.callback.await('pd_property:actProps', false)
            if cur ~= mine then return end
            if r and r.mess and not mine.messApplied then
                mine.messApplied = applyMess(entry, r.mess, mine)
                if cur ~= mine then return end
            end
            if r and r.props then
                mine.props = r.props
            elseif r and r.create then
                makeProps(entry, mine)
                Wait(2000)
            else
                Wait(1000)
            end
        end
    end)
end

local function leave()
    removeHides()
    if cur.messInterior then
        local changed = false
        for name in pairs(allMessSets(cur.entry)) do
            local on = IsInteriorEntitySetActive(cur.messInterior, name)
            if on == 1 or on == true then DeactivateInteriorEntitySet(cur.messInterior, name) changed = true end
        end
        if changed then RefreshInterior(cur.messInterior) end
    end
    cur = nil
end

-- ---- running an activity -----------------------------------------------------------------------------

--- GET_ACTIVITY_TOX_LEVEL.
local function toxLevel(entry, e)
    local a, w = Drunk.alcohol(), Drunk.weed()
    local r = 0
    if e == 'WHISKY_DRINK_ENUM' or e == 'WINE_DRINK_ENUM' then
        r = a
    elseif e == 'NEW_BONG_ENUM' then
        if entry.kind.business or entry.kind.custom then r = math.min(3, math.max(a, w)) end
    elseif e == 'NEW_WHISKY_ENUM' or e == 'NEW_WINE_DRINK_ENUM' then
        r = math.max(a, w)
    elseif e == 'OLD_BEER_DRINKING_ENUM' then
        r = math.min(3, a)
    end
    return math.min(4, r)
end

--- What each activity hands the runner as its stage (their procedures' runSyncActivity argument).
local function runStage(e)
    if e == 'NEW_BONG_ENUM' then return math.max(Drunk.weed(), Drunk.alcohol()) end
    if e == 'WHEAT_GRASS_ENUM' then return 0 end
    return Drunk.alcohol()
end

local function anim(act, stage, col)
    local row = act.anims[stage + 1]
    return row and row[col + 1] and row[col + 1].anim or ''
end

local function sceneAt(act, holdLooped)
    local s, r = v3(act.scene), v3(act.sceneRot)
    return NetworkCreateSynchronisedScene(s.x, s.y, s.z, r.x, r.y, r.z, 2, false, holdLooped == true, 1.0, 0.0, 1.0)
end

local function phase(netScene)
    local local_ = NetworkGetLocalSceneFromNetworkId(netScene)
    if local_ == -1 or not IsSynchronizedSceneRunning(local_) then return nil end
    return GetSynchronizedScenePhase(local_)
end

local function setVisible(name, on)
    local ent = entity(name)
    if ent ~= 0 and control(ent) then SetEntityVisible(ent, on, false) end
end

--- EMPTY_GLASS_VISIBILTY_SWAP (show = TRUE at the scene's start, FALSE at its end on the custom apartments).
local function glassSwap(entry, act, show)
    local e = act.enumName
    if not entry.kind.custom then
        if show then
            if e == 'WHISKY_DRINK_ENUM' or e == 'NEW_WHISKY_ENUM' then
                setVisible('animwhiskyglassprop', true)
                setVisible('dummywhiskyglassprop', false)
            elseif e == 'WINE_DRINK_ENUM' or e == 'NEW_WINE_DRINK_ENUM' then
                setVisible('animwineglassprop', true)
                setVisible('dummywineglassprop', false)
            end
        end
        return
    end
    local pairs_ = {
        NEW_WHISKY_ENUM = entry.kind.whiskeyUnderStairs
            and { 'whiskyglasspropunderstairs', 'whiskybottlepropunderstairs' } or { 'whiskyglassprop', 'whiskybottleprop' },
        NEW_WINE_DRINK_ENUM = { 'wineglassprop', 'winebottleprop' },
        NEW_BONG_ENUM = { 'bongprop', 'lighterprop' },
        NEW_WHEAT_GRASS_ENUM = { 'wheatgrassprop' },
    }
    for _, base in ipairs(pairs_[e] or {}) do
        setVisible('anim' .. base, show)
        setVisible('dummy' .. base, not show)
    end
end

--- BONG_EFFECTS: the lighter's flame, the sparks, the smoke, by the scene's phase.
local function bongEffects(entry, act, fx, p)
    local newStyle = entry.kind.business or entry.kind.custom or entry.kind.stilt
    local spark, flameOn, flameOff
    if newStyle then
        spark = ({ [0] = 0.241, 0.155, 0.145, 0.213 })[toxLevel(entry, 'NEW_BONG_ENUM')] or 0.213
        flameOn, flameOff = spark, 0.580
    else
        spark, flameOn, flameOff = 0.185, 0.210, 0.470
    end
    local lighter = entity(columnProp(entry, act, 2) or '')
    if not fx.flame and p > flameOn and lighter ~= 0 then
        UseParticleFxAsset('scr_safehouse')
        fx.flame = Citizen.InvokeNative(0x6F60E89A7B64EE1D, 'scr_sh_lighter_flame', lighter, 0.0, 0.0, 0.06, 0.0, 0.0, 0.0, 1.0, false, false, false,
                                        1.0, 1.0, 1.0, false, Citizen.ResultAsInteger())     -- (by hash: the wrapper drops the colour)
        fx.flameStarted = true
    elseif fx.flame and p > flameOff then
        StopParticleFxLooped(fx.flame, false)
        fx.flame = nil
    end
    local ped = PlayerPedId()
    if not fx.sparks and p > spark then
        UseParticleFxAsset('scr_safehouse')
        if entry.kind.business then
            StartNetworkedParticleFxNonLoopedOnPedBone('scr_sh_lighter_sparks', ped, 0.03, 0.0, -0.01, 0.0, 0.0, 0.0, 6286, 1.0, false, false, false)
        else
            StartNetworkedParticleFxNonLoopedOnPedBone('scr_sh_lighter_sparks', ped, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 60309, 1.0, false, false, false)
        end
        fx.sparks = true
    end
    local smoke = (entry.kind.business or entry.kind.custom) and 0.635 or 0.495
    if not fx.smoke and p > smoke then
        UseParticleFxAsset('scr_safehouse')
        StartNetworkedParticleFxNonLoopedOnPedBone('scr_sh_bong_smoke', ped, -0.025, 0.13, 0.0, 0.0, 0.0, 0.0, 31086, 1.0, false, false, false)
        fx.smoke = true
    end
end

local function addProps(entry, act, netScene, stage, dict)
    for col = 1, (act.cols or 1) - 1 do
        local name = columnProp(entry, act, col)
        local ent = name and entity(name) or 0
        local clip = anim(act, stage, col)
        if ent ~= 0 and clip ~= '' and control(ent) then
            SetEntityCollision(ent, false, false)
            NetworkAddEntityToSynchronisedScene(ent, netScene, dict, clip, REALLY_SLOW_BLEND_IN, REALLY_SLOW_BLEND_OUT,
                PROP_FLAGS | SS_RETURN_TO_START)
        end
    end
end

--- Their mask / helmet handling (initSyncActivity and runSyncActivity case 1 and 9).
local function stripHead()
    local ped = PlayerPedId()
    local saved = { mask = { GetPedDrawableVariation(ped, 1), GetPedTextureVariation(ped, 1) },
                    hat = { GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0) } }
    SetPedComponentVariation(ped, 1, 0, 0, 0)                 -- BERD_FMM_0_0
    if IsPedWearingHelmet(ped) then ClearPedProp(ped, 0) else saved.hat = nil end
    return saved
end

local function restoreHead(saved)
    local ped = PlayerPedId()
    SetPedComponentVariation(ped, 1, saved.mask[1], saved.mask[2], 0)
    if saved.hat and saved.hat[1] >= 0 then SetPedPropIndex(ped, 0, saved.hat[1], saved.hat[2], true) end
end

local function helpOnce(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

local function waitWalk(task)
    Wait(100)
    local t = GetGameTimer() + 8000
    while GetGameTimer() < t do
        local s = GetScriptTaskStatus(PlayerPedId(), task)
        if s ~= 0 and s ~= 1 then break end
        Wait(0)
    end
end

--- The whole activity, from E to the end (their idleActivity cases 1-2, initSyncActivity, the runners).
-- Their REQUEST_AUDIO_BANK_FOR_ACTIVITY: the bank the clips' audio events play from (the pour, the sips, the
-- bong's bubbling). The bong's FRANKLIN branch needs a property both below BUS_HIGH_APT_1 and above
-- BUS_HIGH_APT_5, so it is never taken: every bong is MICHAEL's.
local AUDIO_BANK = {
    WHEAT_GRASS_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHEATGRASS', NEW_WHEAT_GRASS_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHEATGRASS',
    OLD_BEER_DRINKING_ENUM = 'SAFEHOUSE_FRANKLIN_DRINK_BEER',
    NEW_BONG_ENUM = 'SAFEHOUSE_MICHAEL_USE_BONG',
    WHISKY_DRINK_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHISKEY', NEW_WHISKY_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHISKEY',
    NEW_WHISKY_2_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHISKEY', NEW_WHISKY_3_ENUM = 'SAFEHOUSE_MICHAEL_DRINK_WHISKEY',
    WINE_DRINK_ENUM = 'SAFEHOUSE_FRANKLIN_DRINK_WINE', NEW_WINE_DRINK_ENUM = 'SAFEHOUSE_FRANKLIN_DRINK_WINE',
}

--- REQUEST_SCRIPT_AUDIO_BANK until it loads; they give up (CLEANUP_ACTIVITY) after 4 s.
local function loadBank(bank)
    local t = GetGameTimer() + 4000
    while not RequestScriptAudioBank(bank, false, -1) do
        if GetGameTimer() > t then return false end
        Wait(0)
    end
    return true
end

--- Their DISABLE_CELLPHONE_THIS_FRAME_ONLY (and the camera app's, which a phone that can't come out covers).
local function phoneOff()
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
end
Prop.phoneOff = phoneOff

local function run(entry, act)
    local e = act.enumName
    running = e
    Prop.activityRunning = true
    local ped = PlayerPedId()
    local dict = act.dict
    local ok = lib.callback.await('pd_property:actRequest', false, e)
    local bank = AUDIO_BANK[e]
    if not ok or not loadDict(dict) or (bank and not loadBank(bank)) then
        if ok then TriggerServerEvent('pd_property:server:actRelease', e) end
        if bank then ReleaseNamedScriptAudioBank(bank) end
        running = nil Prop.activityRunning = false return
    end
    ClearHelp(true)
    SetCurrentPedWeapon(ped, joaat("WEAPON_UNARMED"), true)     -- and interior.lua keeps it away until the end
    -- Walk to the first animation's starting point.
    local tox = toxLevel(entry, e)
    local s, r = v3(act.scene), v3(act.sceneRot)
    local start = GetAnimInitialOffsetPosition(dict, anim(act, tox, 0), s.x, s.y, s.z, r.x, r.y, r.z, 0.0, 2)
    local rot = GetAnimInitialOffsetRotation(dict, anim(act, tox, 0), s.x, s.y, s.z, r.x, r.y, r.z, 0.0, 2)
    local straight = (e == 'NEW_BONG_ENUM' and entry.kind.highApt) or (e == 'NEW_BONG_ENUM' and entry.kind.business)
        or (e == 'NEW_WHEAT_GRASS_ENUM' and entry.kind.business) or not entry.kind.navMesh
    if straight then
        TaskGoStraightToCoord(ped, start.x, start.y, start.z, 1.0, 5000, rot.z, 0.05)
        waitWalk(TASK_GO_STRAIGHT)
    else
        TaskFollowNavMeshToCoord(ped, start.x, start.y, start.z, 1.0, 6000, 0.05, ENAV_STOP_EXACTLY, rot.z)
        waitWalk(TASK_NAV_MESH)
    end
    if e == 'NEW_BONG_ENUM' then
        RequestNamedPtfxAsset('scr_safehouse')
        local t = GetGameTimer() + 3000
        while not HasNamedPtfxAssetLoaded('scr_safehouse') and GetGameTimer() < t do Wait(0) end
    end
    local saved = stripHead()
    SetPedConfigFlag(ped, 106, true)            -- PCF_DontActivateRagdollFromExplosions
    SetPedConfigFlag(ped, 122, true)            -- PCF_DisableExplosionReactions
    local scene, state, fx, failed = nil, 1, {}, false
    local stage = runStage(e)
    if e == 'NEW_BONG_ENUM' then stage = math.min(stage, 3) end
    stage = math.min(stage, 4)
    local enterPlayed = false
    while state ~= 0 do
        DisableControlAction(0, 19, true)        -- the character wheel (DISABLE_SELECTOR_THIS_FRAME)
        phoneOff()
        HideHudAndRadarThisFrame()
        ped = PlayerPedId()
        if IsEntityDead(ped) then failed = true state = 9 end
        if state == 1 then
            if e == 'WHISKY_DRINK_ENUM' and not enterPlayed then stage = 0 end
            scene = sceneAt(act)
            NetworkAddPedToSynchronisedScene(ped, scene, dict, anim(act, stage, 0), REALLY_SLOW_BLEND_IN, WALK_BLEND_OUT,
                PED_FLAGS, RBF_PLAYER_IMPACT, REALLY_SLOW_BLEND_IN, 0)
            if e == 'NEW_WHEAT_GRASS_ENUM' then
                local glass = entity(columnProp(entry, act, 1) or '')
                if glass ~= 0 and control(glass) then
                    SetEntityCollision(glass, false, false)
                    NetworkAddEntityToSynchronisedScene(glass, scene, dict, anim(act, 0, 1), SLOW_BLEND_IN, SLOW_BLEND_OUT,
                        SS_DONT_INTERRUPT | SS_RETURN_TO_START | SS_USE_PHYSICS)
                end
            else
                addProps(entry, act, scene, stage, dict)
            end
            NetworkStartSynchronisedScene(scene)
            if e == 'NEW_WHEAT_GRASS_ENUM' then state = 'wheat'
            elseif e == 'WINE_DRINK_ENUM' or e == 'OLD_BEER_DRINKING_ENUM' then state = 4
            elseif e == 'WHISKY_DRINK_ENUM' then state = 2 enterPlayed = true
            else state = 5 end
        elseif state == 'wheat' then
            local p = phase(scene)
            if not p or p >= 0.9 then
                if p then SetEntityHealth(ped, GetEntityMaxHealth(ped)) end
                local glass = entity(columnProp(entry, act, 1) or '')
                if glass ~= 0 then SetEntityCollision(glass, true, true) end
                NetworkStopSynchronisedScene(scene)
                ClearPedTasks(ped)
                state = 0
            end
        elseif state == 2 then                  -- the old whiskey: the shot, then their base loop
            local p = phase(scene)
            if p and p >= 0.01 then glassSwap(entry, act, true) end
            if p and p >= 0.99 then
                Drunk.alcoholHit()
                local st = A.data.stageAnims
                scene = sceneAt(act, true)
                NetworkAddPedToSynchronisedScene(ped, scene, 'mp_safehousewhiskey@', st.GET_BASE_ANIM_FOR_PED[stage + 1],
                    SLOW_BLEND_IN, WALK_BLEND_OUT, PED_FLAGS, RBF_PLAYER_IMPACT, 0.0, AIK_DISABLE_HEAD_IK)
                local bottle, glass = entity(columnProp(entry, act, 1)), entity(columnProp(entry, act, 2))
                if bottle ~= 0 then
                    NetworkAddEntityToSynchronisedScene(bottle, scene, 'mp_safehousewhiskey@', st.GET_BASE_ANIM_FOR_FIRST_ENTITY[stage + 1],
                        SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS)
                end
                if glass ~= 0 then
                    NetworkAddEntityToSynchronisedScene(glass, scene, 'mp_safehousewhiskey@', st.GET_BASE_ANIM_FOR_SECOND_ENTITY[stage + 1],
                        SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS)
                end
                NetworkStartSynchronisedScene(scene)
                state = 3
                helpOnce('SA_SHOT2')
            elseif not p then
                state = 8
            end
        elseif state == 3 then                  -- another (E) or stop (Y); at 10 drinks they stop
            if Drunk.alcohol() >= DRINK_LIMIT then
                state = 4
            elseif IsControlJustPressed(2, INPUT_CONTEXT) then
                ClearHelp(true)
                stage = math.min(4, Drunk.alcohol())
                state = 1
            elseif IsControlJustPressed(2, INPUT_SCRIPT_RUP) then
                ClearHelp(true)
                state = 4
            end
        elseif state == 4 then
            local st = A.data.stageAnims
            if e == 'WHISKY_DRINK_ENUM' then
                scene = sceneAt(act)
                NetworkAddPedToSynchronisedScene(ped, scene, dict, st.GET_EXIT_ANIM_FOR_PED[stage + 1], SLOW_BLEND_IN, WALK_BLEND_OUT,
                    PED_FLAGS, RBF_PLAYER_IMPACT, 0.0, AIK_DISABLE_HEAD_IK)
                local bottle, glass = entity(columnProp(entry, act, 1)), entity(columnProp(entry, act, 2))
                if bottle ~= 0 then NetworkAddEntityToSynchronisedScene(bottle, scene, dict, st.GET_EXIT_ANIM_FOR_FIRST_ENTITY[stage + 1], SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS) end
                if glass ~= 0 then NetworkAddEntityToSynchronisedScene(glass, scene, dict, st.GET_EXIT_ANIM_FOR_SECOND_ENTITY[stage + 1], SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS) end
                NetworkStartSynchronisedScene(scene)
                state = 5
            else
                local p = phase(scene)
                if e == 'WINE_DRINK_ENUM' and p and p >= 0.01 then glassSwap(entry, act, true) end
                if p and p >= 0.99 then
                    scene = sceneAt(act)
                    if e == 'WINE_DRINK_ENUM' then
                        NetworkAddPedToSynchronisedScene(ped, scene, dict, st.GET_EXIT_ANIM_FOR_PED_WINE[stage + 1], SLOW_BLEND_IN, WALK_BLEND_OUT,
                            SS_DONT_INTERRUPT | SS_ON_ABORT_STOP, RBF_PLAYER_IMPACT, 0.0, AIK_DISABLE_HEAD_IK)
                        local bottle, glass = entity(columnProp(entry, act, 1)), entity(columnProp(entry, act, 2))
                        if bottle ~= 0 then NetworkAddEntityToSynchronisedScene(bottle, scene, dict, 'drinking_wine_exit_bottle', SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS) end
                        if glass ~= 0 then NetworkAddEntityToSynchronisedScene(glass, scene, dict, 'drinking_wine_exit_glass', SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS) end
                    else
                        NetworkAddPedToSynchronisedScene(ped, scene, dict, st.GET_EXIT_ANIM_FOR_BEER_PED[stage + 1], SLOW_BLEND_IN, WALK_BLEND_OUT,
                            PED_FLAGS, RBF_PLAYER_IMPACT, 0.0, AIK_DISABLE_HEAD_IK)
                        local bottle = entity(columnProp(entry, act, 1))
                        if bottle ~= 0 then NetworkAddEntityToSynchronisedScene(bottle, scene, dict, st.GET_EXIT_ANIM_FOR_BEER_BOTTLE[stage + 1], SLOW_BLEND_IN, SLOW_BLEND_OUT, PROP_FLAGS) end
                    end
                    NetworkStartSynchronisedScene(scene)
                    state = 5
                elseif not p then
                    state = 8
                end
            end
        elseif state == 5 then
            local p = phase(scene)
            if p then
                if p >= 0.01 then glassSwap(entry, act, true) end
                if e == 'NEW_BONG_ENUM' then bongEffects(entry, act, fx, p) end
                if p >= 0.9 then
                    if e == 'WHEAT_GRASS_ENUM' then SetEntityHealth(ped, GetEntityMaxHealth(ped)) end
                    state = 10
                end
            else
                failed = true
                state = 8
            end
        elseif state == 10 then
            if entry.kind.custom then
                glassSwap(entry, act, false)
            elseif e == 'WHISKY_DRINK_ENUM' or e == 'NEW_WHISKY_ENUM' then
                setVisible('animwhiskyglassprop', false)
                setVisible('dummywhiskyglassprop', true)
            elseif e == 'WINE_DRINK_ENUM' or e == 'NEW_WINE_DRINK_ENUM' then
                setVisible('animwineglassprop', false)
                setVisible('dummywineglassprop', true)
            end
            state = 8
        elseif state == 8 then
            if not failed then
                if e == 'NEW_BONG_ENUM' then
                    Drunk.weedHit()
                    TriggerServerEvent('pd_property:server:aptMess', 'smoke')
                elseif e == 'NEW_WHISKY_ENUM' or e == 'WINE_DRINK_ENUM' or e == 'OLD_BEER_DRINKING_ENUM' or e == 'NEW_WINE_DRINK_ENUM' then
                    Drunk.alcoholHit()
                    TriggerServerEvent('pd_property:server:aptMess', 'drink')
                end
            end
            if scene then NetworkStopSynchronisedScene(scene) end
            for col = 1, (act.cols or 1) - 1 do
                local ent = entity(columnProp(entry, act, col) or '')
                if ent ~= 0 and NetworkHasControlOfEntity(ent) then
                    SetEntityCollision(ent, true, true)
                    if not IsEntityAttached(ent) then FreezeEntityPosition(ent, true) end
                end
            end
            state = 9
        elseif state == 9 then
            if scene then NetworkStopSynchronisedScene(scene) end
            ClearPedTasks(ped)
            state = 0
        end
        Wait(0)
    end
    if fx.flame then StopParticleFxLooped(fx.flame, false) end
    SetPedConfigFlag(ped, 106, false)
    SetPedConfigFlag(ped, 122, false)
    restoreHead(saved)
    RemoveAnimDict(dict)
    if bank then ReleaseNamedScriptAudioBank(bank) end      -- CLEANUP_ACTIVITY
    TriggerServerEvent('pd_property:server:actRelease', e)
    running = nil
    Prop.activityRunning = false
end

-- ---- the per-frame check (their idleActivity case 0) -----------------------------------------------

local function inArea(act, p)
    return Prop.inAngledArea(p, v3(act.areaA), v3(act.areaB), 2.0)
end

CreateThread(function()
    while true do
        local state = LocalPlayer.state.pdProperty
        local inside = state and state.part == 'house' and Prop.me.stage == 'inside'
        local entry = inside and entryFor(state) or nil
        if entry and (not cur or cur.key ~= state.key or cur.entry ~= entry) then
            if cur then leave() end
            enter(state, entry)
        elseif not entry and cur then
            leave()
        end
        local sleep = 500
        if cur and cur.props and not running then
            sleep = 0
            local ped = PlayerPedId()
            local p = GetEntityCoords(ped)
            for _, act in ipairs(cur.entry.activities) do
                if inArea(act, p) and not IsPauseMenuActive() and not IsPedRunning(ped) and not IsPedSprinting(ped)
                    and not IsHudComponentActive(19) and not IsPedInAnyVehicle(ped, false) and not Prop.radioBusy and not Prop.tvBusy and not Prop.restBusy then
                    if act.enumName == 'WHISKY_DRINK_ENUM' and Drunk.alcohol() >= DRINK_LIMIT then goto continue end
                    if not cur.helpShown[act.enumName] then
                        helpOnce(act.prompt)
                        cur.helpShown[act.enumName] = true
                    end
                    if IsControlJustReleased(0, INPUT_CONTEXT) then
                        ClearHelp(true)
                        cur.helpShown[act.enumName] = nil
                        local entry_ = cur.entry
                        -- Set before the thread starts: a frame in between showed the prompt again, and it
                        -- stayed up through the whole drink (feedback 2026-11-17).
                        running = act.enumName
                        CreateThread(function() run(entry_, act) end)
                        break
                    end
                elseif cur.helpShown[act.enumName] then
                    if IsHelpMessageBeingDisplayed() then ClearHelp(true) end
                    cur.helpShown[act.enumName] = nil
                end
                ::continue::
            end
        end
        Wait(sleep)
    end
end)

-- ---- the old whiskey's poured shot made visible (ours: Joe, 2026-12-06, "I want there to be visible whiskey
-- in the glass") ---------------------------------------------------------------------------------------------
-- Their P_TUMBLER_CS2_S draws its liquid colourless. While its anim copy is shown, each client lays a local
-- P_TUMBLER_01_S (the newer whiskey's glass: same size to 0.4 mm, amber liquid) over it, attached to it, and
-- makes the old glass alpha 0 (alpha doesn't pass to what's attached). The new glass's liquid answers only its
-- own clips, so it follows the old one's: the old glass's liquid bones (2-12) are spread and at the glass's
-- level while the shot is poured (mean local z -0.035..-0.01, spread 0.04-0.10, about 0.06 for each shot's
-- pour to its drink; tools/fivem/snippets/glass_level.lua), collapsed or under the base otherwise. Poured:
-- the new glass at rest (its liquid full); not: its drink_whisky_stage1_tumbler held at 0 (liquid collapsed).
local OLD_TUMBLER, NEW_TUMBLER = GetHashKey('P_TUMBLER_CS2_S'), GetHashKey('P_TUMBLER_01_S')
local NEW_DICT, NEW_EMPTY = 'anim@safehouse@whisky', 'drink_whisky_stage1_tumbler'
local overlay                                -- { glass = old glass, obj = local new glass, full = bool }

local function oldPoured(glass)
    local base = GetWorldPositionOfEntityBone(glass, 2)
    local sum, spread = 0.0, 0.0
    for b = 2, 12 do
        local w = GetWorldPositionOfEntityBone(glass, b)
        sum = sum + GetOffsetFromEntityGivenWorldCoords(glass, w.x, w.y, w.z).z
        spread = math.max(spread, #(w - base))
    end
    local z = sum / 11
    return spread >= 0.035 and z > -0.05 and z < 0.06
end

local function dropOverlay()
    if not overlay then return end
    if DoesEntityExist(overlay.obj) then DeleteObject(overlay.obj) end
    if DoesEntityExist(overlay.glass) then ResetEntityAlpha(overlay.glass) end
    overlay = nil
end

--- The empty clip is pinned at its start every frame: a speed of 0 set the frame it starts doesn't hold, and
--- the clip ran on into its own pour (liquid at 0.4-0.5), so the glass showed full on the table about 3 s after
--- each drink (2026-12-06).
local function setFull(full)
    local holding = IsEntityPlayingAnim(overlay.obj, NEW_DICT, NEW_EMPTY, 3)
    if full then
        if holding then StopEntityAnim(overlay.obj, NEW_EMPTY, NEW_DICT, INSTANT_BLEND_IN) end
    else
        if not holding then
            PlayEntityAnim(overlay.obj, NEW_EMPTY, NEW_DICT, INSTANT_BLEND_IN, true, true, false, 0.0, 0)
            overlay.restarts = (overlay.restarts or 0) + 1
        end
        SetEntityAnimCurrentTime(overlay.obj, NEW_DICT, NEW_EMPTY, 0.0)
        SetEntityAnimSpeed(overlay.obj, NEW_DICT, NEW_EMPTY, 0.0)
    end
    overlay.full = full
end

CreateThread(function()
    while true do
        local glass = cur and entity('animwhiskyglassprop') or 0
        local shown = glass ~= 0 and DoesEntityExist(glass) and GetEntityModel(glass) == OLD_TUMBLER
            and IsEntityVisible(glass)
        if overlay and (not shown or overlay.glass ~= glass or not DoesEntityExist(overlay.obj)) then dropOverlay() end
        if shown and not overlay and loadModel(NEW_TUMBLER) and loadDict(NEW_DICT) then
            local p = GetEntityCoords(glass)
            local obj = CreateObjectNoOffset(NEW_TUMBLER, p.x, p.y, p.z, false, false, false)
            SetEntityCollision(obj, false, false)
            AttachEntityToEntity(obj, glass, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
            SetModelAsNoLongerNeeded(NEW_TUMBLER)
            overlay = { glass = glass, obj = obj }
            SetEntityAlpha(glass, 0, false)
        end
        if overlay then
            SetEntityAlpha(overlay.glass, 0, false)
            setFull(oldPoured(overlay.glass))
            Wait(0)
        else
            Wait(250)
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    dropOverlay()
    if cur then removeHides() end
end)

-- Dev.
exports('devActivities', function()
    if not cur then return { inside = false } end
    local out = { key = cur.key, running = running, props = cur.props and true or false, activities = {} }
    for name, net in pairs(cur.props or {}) do
        local ent = NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
        out[name] = ent ~= 0 and { visible = IsEntityVisible(ent), pos = GetEntityCoords(ent) } or 'missing'
    end
    for _, act in ipairs(cur.entry.activities) do
        out.activities[#out.activities + 1] = { act.enumName, act.prompt, act.areaA, act.areaB }
    end
    out.mapFound = {}
    for name, m in pairs(cur.mapFound or {}) do out.mapFound[name] = m.pos and { m.pos.x, m.pos.y, m.pos.z } or true end
    out.drunk = Drunk.state()
    out.overlay = overlay and { full = overlay.full, alpha = GetEntityAlpha(overlay.glass), restarts = overlay.restarts,
        phase = ('%.2f'):format(GetEntityAnimCurrentTime(overlay.obj, NEW_DICT, NEW_EMPTY)),
        attached = IsEntityAttachedToEntity(overlay.obj, overlay.glass) } or false
    out.mess = {}
    for name in pairs(allMessSets(cur.entry)) do
        if cur.messInterior and IsInteriorEntitySetActive(cur.messInterior, name) then out.mess[#out.mess + 1] = name end
    end
    return out
end)
