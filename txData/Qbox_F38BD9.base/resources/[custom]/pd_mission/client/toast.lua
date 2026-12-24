-- After a finale's results screen: the crew's drink on it (their MAINTAIN_HEIST_END_WINNER_SCENE, Celebrations.sc), the
-- scene the mission names (iCelebrationType): on the roof, in the bar, at the strip club, in the leader's apartment, or
-- Trevor on his own. A cutscene like the endings (client/mocap.lua plays it), with their "complete" banner over it from
-- the moment its animation says. Each game plays it by itself, as theirs do.

local FLUTE, SHOT, BEER = 'prop_cs_champ_flute', 'p_cs_shot_glass_2_s', 'prop_cs_beer_bot_01'
local MUSIC_MS = 2000                              -- their DELAY_FOR_MUSIC_TIME
local BANNER_S = 2.5                               -- up for (CELEBRATION_SCREEN_WINNER_STAT_DISPLAY_TIME less its wipe)
local BANNER_LATEST = 5000
local BANNER_IN = 6                                -- the movie's flag: the banner is at the middle of the screen

-- by their number: at (where its things are made and what is loaded round it), players, inside (it is in an interior),
-- mix (the sound's), music, extra (somebody besides the crew), objects
local SCENES = {
    roof = { name = 'MPH_FIN_CEL_ROO', at = vector3(705.515, -964.901, 35.859), players = 4, mix = 'PACIFIC' },
    bar = { name = 'MPH_FIN_CEL_BAR', at = vector3(-562.7222, 285.1675, 84.3764), players = 2, inside = true, mix = 'FLEECA',
            objects = { { 'MPH_Bottle', BEER }, { 'MPH_Bottle^1', BEER } } },
    strip = { name = 'MPH_FIN_CEL_STR', at = vector3(115.3036, -1286.7184, 27.2615), players = 4, inside = true, mix = 'HUMANE',
              music = 'HEIST_CELEB_STRIP_CLUB',
              extra = { 'Bar_Maid', 's_f_y_stripper_01', { { 0, 0, 0 }, { 1, 0, 0 }, { 2, 2, 1 }, { 3, 1, 2 }, { 4, 1, 1 }, { 5, 0, 0 },
                                                          { 6, 0, 0 }, { 7, 0, 0 }, { 8, 0, 1 }, { 9, 0, 0 }, { 10, 0, 0 }, { 11, 0, 1 } } },
              objects = { { 'Glass', SHOT }, { 'Glass_1', SHOT }, { 'Glass_2', SHOT }, { 'Glass_3', SHOT }, { 'Whisky', 'p_whiskey_bottle_s' } } },
    apartment = { players = 4, inside = true, mix = 'PRISON', music = 'HEIST_CELEB_APARTMENT',
                  objects = { { 'MPH_CHAMP_2', FLUTE }, { 'MPH_CHAMP_3', FLUTE }, { 'MPH_CHAMP_4', FLUTE } } },
    trevor = { name = 'MPH_FIN_CEL_TRE', at = vector3(2825.8787, 4818.5977, 46.8845), players = 0, mix = 'SERIES_A',
               extra = { 'TREVOR', 'player_two' } },
}

local toasts                                       -- data/toasts.json: property -> { scene, x, y, z, heading, what is loaded round }

local function model(name)
    local hash = joaat(name)
    RequestModel(hash)
    local t = GetGameTimer()
    while not HasModelLoaded(hash) and GetGameTimer() - t < 5000 do Wait(0) end
    return HasModelLoaded(hash) and hash or nil
end

--- The interior a scene is in, held for it (their LOAD_INTERIOR_FOR_HEIST_END_WINNER_SCENE).
local function hold(at)
    local inside = GetInteriorAtCoords(at.x, at.y, at.z)
    if inside == 0 then return nil end
    if IsInteriorCapped(inside) then CapInterior(inside, false) end
    if IsInteriorDisabled(inside) then DisableInterior(inside, false) end
    PinInteriorInMemory(inside)
    local t = GetGameTimer()
    while not IsInteriorReady(inside) and GetGameTimer() - t < 8000 do Wait(0) end
    return inside
end

--- What is round it loaded first: the player is somewhere else altogether.
local function load(at)
    SetFocusPosAndVel(at.x, at.y, at.z, 0.0, 0.0, 0.0)
    NewLoadSceneStartSphere(at.x, at.y, at.z, 60.0, 0)
    local t = GetGameTimer()
    while not IsNewLoadSceneLoaded() and GetGameTimer() - t < 6000 do Wait(0) end
    NewLoadSceneStop()
end

local function make(scene, at, x)
    x.made = {}
    for i, o in ipairs(scene.objects or {}) do
        local hash = model(o[2])
        if hash then
            local e = CreateObject(hash, at.x, at.y, at.z + 0.2 * i, false, false, false)
            SetModelAsNoLongerNeeded(hash)
            x.made[#x.made + 1] = { e, o[1] }
        end
    end
    local hash = scene.extra and model(scene.extra[2])
    if hash then
        x.extra = CreatePed(4, hash, at.x, at.y, at.z, 0.0, false, false)
        SetModelAsNoLongerNeeded(hash)
        for _, c in ipairs(scene.extra[3] or {}) do SetPedComponentVariation(x.extra, c[1], c[2], c[3], 0) end
        x.made[#x.made + 1] = { x.extra, scene.extra[1] }
    end
end

local function fired(x, ...)
    for _, event in ipairs({ ... }) do
        if x.extra and DoesEntityExist(x.extra) and HasAnimEventFired(x.extra, joaat(event)) then return true end
        for _, clone in ipairs(x.clones or {}) do
            if DoesEntityExist(clone) and HasAnimEventFired(clone, joaat(event)) then return true end
        end
    end
    return false
end

--- Their ADD_FINALE_COMPLETE_TO_WALL: the heist's name, complete.
local function banner(w)
    local id = w.raw('WINNER')
    w.call('CLEANUP', id)
    ResetGlobalActionscriptFlag(w.flag)
    w.call('CREATE_STAT_WALL', id, w.raw('HUD_COLOUR_HSHARD'))
    w.call('SET_PAUSE_DURATION', w.float(BANNER_S))
    w.call('ADD_COMPLETE_MESSAGE_TO_WALL', id, M.mission and M.mission.name or '', 'CELEB_COMPLETE', w.raw(''), true, false, true, 75)
    w.call('ADD_BACKGROUND_TO_WALL', id, 0, 0)
    w.call('SHOW_STAT_WALL', id)
end

--- Plays the scene, from black to black. w: the results screen's movies and how they are called (client/celebration.lua).
function M.toast(w)
    local s = M.state
    local scene = s and not s.watch and M.mission and SCENES[M.mission.celebration]
    if not scene then return end
    local name, at, where = scene.name, scene.at, nil
    if M.mission.celebration == 'apartment' then
        toasts = toasts or json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/toasts.json'))
        for _, id in ipairs({ tostring(s.property), '1' }) do          -- (as the endings: Eclipse Towers for a crew without one)
            local row = toasts[id]
            if row and GetInteriorAtCoords(row[6] + 0.0, row[7] + 0.0, row[8] + 1.0) ~= 0 then
                name, at = row[1], vector3(row[6] + 0.0, row[7] + 0.0, row[8] + 1.0)
                where = vec4(row[2] + 0.0, row[3] + 0.0, row[4] + 0.0, row[5] + 0.0)
                break
            end
        end
        if not where then return end
    end
    local log = { name = name }
    M.lastToast = log
    local shown, bled, hit
    M.scenes.extend(name, {
        players = scene.players,
        origin = function()
            load(at)
            return where, scene.inside and hold(at) or nil
        end,
        before = function(x) make(scene, at, x) end,
        register = function(x)
            for _, e in ipairs(x.made) do
                if DoesEntityExist(e[1]) then RegisterEntityForCutscene(e[1], e[2], 1, 0, 64) end
            end
        end,
        running = function(x, t)
            -- (the second of the crew's animation says it in some: for a crew too small for that, by the time)
            if not shown and (fired(x, 'CongratsSplash', 'CongratSplash') or t > BANNER_LATEST and #x.clones < scene.players) then
                shown, log.banner = true, t
                banner(w)
            end
            if shown then
                w.draw()
                if not hit and GetGlobalActionscriptFlag(w.flag) == BANNER_IN then
                    hit, log.hit = true, t
                    w.effect('HeistCelebToast')
                end
            end
            if scene.extra and not bled and x.extra and DoesEntityExist(x.extra) and HasAnimEventFired(x.extra, joaat('forehead_blood')) then
                bled, log.bled = true, t
                ApplyPedDamagePack(x.extra, 'SCR_TrevorTreeBang', 1.0, 1.0)
            end
        end,
        finished = function(x)
            for _, e in ipairs(x.made or {}) do if DoesEntityExist(e[1]) then DeleteEntity(e[1]) end end
            ClearFocus()
        end,
    })
    if scene.music then PrepareMusicEvent(scene.music) end
    local loaded
    M.playToast(s, name, function()
        loaded = GetGameTimer()
        if scene.music then TriggerMusicEvent(scene.music) end
    end, function()
        if loaded and GetGameTimer() - loaded < (scene.music and MUSIC_MS or 0) then return false end
        w.effect(nil)
        w.mix('DLC_HEIST_POST_CELEB_STATS_' .. scene.mix .. '_SCENE')
        return true
    end)
    w.mix('DLC_HEIST_POST_CELEB_SCREEN_FADE_BLACK_SCENE')
    ClearFocus()
end

exports('devToast', function() return M.lastToast end)
