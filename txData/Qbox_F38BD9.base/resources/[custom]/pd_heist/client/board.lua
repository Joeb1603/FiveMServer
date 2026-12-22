-- The planning board on the heist room's wall, as theirs (net_heists_pre_planning.sch, net_heists_planning.sch,
-- net_heists_scaleform_header.sch): their movies drawn in 3D where their MAINTAIN_HEIST_BACKGROUND_BOARD draws them,
-- filled with their own calls in their order, and their controls at it.
--   - heist_mp is the board movie for both (their HEIST_MOVIE_BOARD: "finale and pre-planning board movie"); heist_pre
--     is only the clutter pinned up when no heist is on (HEIST_MOVIE_BG_BOARD), shown when there is no board data.
--     Found 2026-11-21: filled as the setup board, heist_pre drew its clutter and nothing else.
--   - The setup board while setups are left: SET_HEIST_NAME, BLANK_PLANNING_SLOT per row,
--     INITIALISE_PLANNINGBOARD, then per setup UPDATE_PLANNING_SLOT / _LEFT / _RIGHT, and HIGHLIGHT_ITEM from their
--     ci_HEIST_HIGHLIGHT_PRE_PLAN_START_INDEX (14). Up/down moves (wrapping, past setups already done), Enter
--     launches the highlighted one if its level is open (else their HEIST_NOTE_2).
--   - The finale board once they are done (heist_mp loaded afresh): SET_LABELS, SET_HEIST_NAME, ADD_CREW_MEMBER per crew place
--     (players and the bots that will fill the rest), ADD_PIECHART, INITIALISE_HEISTBOARD, SET_LEADER_COST and the
--     launch button; the highlight on their ci_HEIST_ROW_LAUNCH (8), Enter launches.
--   - heistmap_mp, their blueprint map, beside it.
-- Ours on top: left / right choose the difficulty and Space whether bots fill the empty places (their corona's
-- choices, which follow the board in Online); both are shown in the instructional buttons.
-- Since 2026-11-28 (tools/heist/PLAN.md M3) the board is the games console's lobby: drawn full screen over the
-- apartment's TV room (Board.openConsole, from client/console.lua), board and map side by side, in any apartment. A
-- guest of the apartment sees the owner's board read-only (no launch, no settings). The wall in the high-end heist
-- room is no longer drawn for players (dev: convar pd_heist_wallboard true draws it as before).
-- The setups' photos are theirs (each mission's picture on Rockstar's cloud, the one their board downloads with
-- DOWNLOAD_PHOTO_FOR_FMMC_LITE), shipped in photos/ by tools/heist/build.py and made runtime textures here. The
-- crew's portraits are headshots (a bot's from a local stand-in dressed as that bot will be), given to the board
-- through their UPDATE_CREW_MEMBER as theirs are once ready.

Board = {}

local MOVIES = { board = 'heist_mp', bg = 'heist_pre', map = 'heistmap_mp' }
local ROT = vector3(180.0, -180.0, 0.0)                     -- their board's rotation
local BOARD_SIZE, MAP_SIZE = vector3(4.025, 2.3, 1.0), vector3(3.815, 2.27, 1.0)
local DRAW_RANGE = 25.0
local PRE_START = 14                                        -- ci_HEIST_HIGHLIGHT_PRE_PLAN_START_INDEX
local ROW_LAUNCH = 8                                        -- ci_HEIST_ROW_LAUNCH
local STATUS_READY, ROLE_NONE, ROLE_LEADER = 6, 0, 1        -- their eHEIST_READY_STATUS / eROLE_ICON
local SOUNDS = 'DLC_HEIST_PLANNING_BOARD_SOUNDS'
local CAM_MS = 500                                          -- their GET_HEIST_CAMERA_TRANSITION_TIME
local DIFFICULTIES = { 'easy', 'normal', 'hard' }
local DIFF_NAME = { easy = 'Easy', normal = 'Normal', hard = 'Hard' }
local C = { up = 172, down = 173, left = 174, right = 175, accept = 201, cancel = 202, x = 203 }

local help                          -- (below)
local movies = {}                   -- kind -> handle
local data                          -- the server's board (pd_heist:board)
local kind                          -- 'pre' | 'mp': which board the data wants
local filledFor                     -- the data last pushed into the movie (to push only what changed)
local view = { open = false, row = nil, difficulty = 2, bots = 'fill' }
local BOT_MODES = { 'fill', 'auto', 'none' }               -- Space goes round them
local BOT_TEXT = { fill = 'fill empty roles', auto = 'auto (simulated when no one is near)', none = 'none' }
local cam, buttons
local where                         -- { board, map, cam, look } for this apartment
local gaps, lastFrame = 0, nil      -- frames the board missed while drawn (their boards are drawn every frame)
local WALL = GetConvar('pd_heist_wallboard', 'false') == 'true'    -- dev: the old wall board in the heist room
-- The console's layout (screen fractions): the board and their map side by side at their own aspects
-- (BOARD_SIZE 4.025 x 2.3, MAP_SIZE 3.815 x 2.27), over a dark backdrop, the buttons below.
local SCREEN = { board = { x = 0.335, y = 0.44, w = 0.64 }, map = { x = 0.83, y = 0.44, w = 0.32 }, shade = 215 }

-- ---- the movies --------------------------------------------------------------------------------------------------

local function method(movie, name, ...)
    BeginScaleformMovieMethod(movie, name)
    for _, v in ipairs({ ... }) do
        local t = type(v)
        if t == 'number' then
            if math.type(v) == 'integer' then ScaleformMovieMethodAddParamInt(v) else ScaleformMovieMethodAddParamFloat(v) end
        elseif t == 'boolean' then
            ScaleformMovieMethodAddParamBool(v)
        elseif t == 'table' and v.tex then                          -- their ADD_PARAM_TEXTURE_NAME_STRING
            ScaleformMovieMethodAddParamTextureNameString(v.tex)
        elseif t == 'table' and v.player then                       -- their ADD_PARAM_PLAYER_NAME (literal text)
            ScaleformMovieMethodAddParamPlayerNameString(v.player)
        else                                                        -- their ADD_PARAM_STRING: a text label
            BeginTextCommandScaleformString(tostring(v))
            EndTextCommandScaleformString()
        end
    end
    EndScaleformMovieMethod()
end

local function name(text) return { player = text or '' } end
local function tex(t) return { tex = t or '' } end

local function load(kindName)
    if movies[kindName] and HasScaleformMovieLoaded(movies[kindName]) then return movies[kindName] end
    movies[kindName] = movies[kindName] or RequestScaleformMovie(MOVIES[kindName])
    return HasScaleformMovieLoaded(movies[kindName]) and movies[kindName] or nil
end

local function release(only)
    for k, m in pairs(movies) do
        if not only or k == only then
            SetScaleformMovieAsNoLongerNeeded(m)
            movies[k] = nil
        end
    end
    filledFor = nil
end

-- ---- where it is ----------------------------------------------------------------------------------------------

local planning                      -- property id -> its house.heistplanning (positions) and fov

local function spot()
    local state = LocalPlayer.state.pdProperty
    if not state or state.part ~= 'house' then return nil end
    if not planning then
        planning = {}
        local file = json.decode(LoadResourceFile('pd_property', 'data/property.json'))
        for id, prop in pairs(file.properties) do
            local h = prop.house and prop.house.heistplanning
            if h and h.vboardposition and (h.vboardposition.x ~= 0 or h.vboardposition.y ~= 0) then
                planning[tonumber(id)] = { h = h, fov = prop.house.fheistfov }
            end
        end
    end
    local p = planning[state.property]
    if not p then return nil end
    local function v(t) return vector3(t.x + 0.0, t.y + 0.0, t.z + 0.0) end
    local board, map = v(p.h.vboardposition), v(p.h.vmapposition)
    -- The camera at their vcampos_board, looking straight at the wall (found 2026-11-21: aimed between board and
    -- map, half the board was cut off; at the movie's middle by its size, the room's corner filled half the view).
    local at = v(p.h.vcampos_board)
    return { board = board, map = map, cam = at, look = vector3(at.x, board.y, at.z), fov = 50.0 }
end

-- ---- filling them, as their code does -------------------------------------------------------------------------

local photos = {}                   -- root -> runtime texture name (both its dictionary and texture), or false

--- A mission's photo as a texture: a runtime dictionary and texture of the same name, as their downloaded ones are
--- (TEXTURE_DOWNLOAD_GET_NAME names both).
local function photoOf(root)
    if not root then return '' end
    if photos[root] == nil then
        local n = 'pdh_' .. root:gsub('[^%w]', ''):sub(1, 16)
        local txd = CreateRuntimeTxd(n)
        local ok = txd and CreateRuntimeTextureFromImage(txd, n, ('photos/%s.jpg'):format(root))
        photos[root] = ok and n or false
    end
    return photos[root] or ''
end

--- Their CREATE_HEIST_PRE_PLANNING_SLOTS and the per-frame slot update (UPDATE_PLANNING_SLOT and friends).
local function fillPre(m, d)
    method(m, 'SET_HEIST_NAME', name(d.name), 'HEIST_PP_INFO', '')
    for _ = 1, #d.setups do method(m, 'BLANK_PLANNING_SLOT') end
    method(m, 'INITIALISE_PLANNINGBOARD')
    method(m, 'SHOW_PLANNING_IMAGES', true)
    method(m, 'SHOW_ALL_TEXT')
    for i, s in ipairs(d.setups) do
        local row = i - 1
        -- (slot, their texture dictionary, title, picture A and its name, B, C, the chosen option (a done setup's
        -- is crossed through), open by level, the circle, faded crosses on the tutorial strand)
        method(m, 'UPDATE_PLANNING_SLOT', row, tex('MPHEIST_BIOLAB'), name(s.name), tex(photoOf(s.root)), name(''), tex(''), name(''), tex(''), name(''),
               s.done and 0 or -1, s.available, false, d.title == 'HTITLE_TUT')
        BeginScaleformMovieMethod(m, 'UPDATE_PLANNING_SLOT_LEFT')
        ScaleformMovieMethodAddParamInt(row)
        -- Theirs: FMMC_OFFLN_HD (eight ~a~) with the description's 63-character pieces (tl63MissionDecription).
        -- Found 2026-11-22: as one STRING component it was cut at 99 characters mid-word.
        BeginTextCommandScaleformString('FMMC_OFFLN_HD')
        local text, pieces = s.description or '', 0
        while text ~= '' and pieces < 8 do
            local cut = math.min(#text, 63)
            while cut < #text and cut > 1 and (text:byte(cut + 1) & 0xC0) == 0x80 do cut = cut - 1 end   -- (whole UTF-8 characters)
            AddTextComponentSubstringPlayerName(text:sub(1, cut))
            text, pieces = text:sub(cut + 1), pieces + 1
        end
        for _ = pieces + 1, 8 do AddTextComponentSubstringPlayerName('') end
        EndTextCommandScaleformString()
        EndScaleformMovieMethod()
        method(m, 'UPDATE_PLANNING_SLOT_RIGHT', row, name(''), name(''), name(''), name(''), name(''))
    end
    method(m, 'UPDATE_HEIST_NAME', name(d.name), 'HEIST_PP_INFO', '')
end

local headshots = {}                -- 'src:<id>' / 'bot:<look>' -> { handle, ped (a bot's stand-in) }
local BOT_MODELS = { m = joaat('mp_m_freemode_01'), f = joaat('mp_f_freemode_01') }

--- A local, frozen ped under the floor dressed as the bot will be (pd_mission's look), for its headshot.
local function standIn(look)
    local model = BOT_MODELS[look.sex] or BOT_MODELS.m
    RequestModel(model)
    if not HasModelLoaded(model) then return nil end
    local at = GetEntityCoords(PlayerPedId())
    local ped = CreatePed(4, model, at.x, at.y, at.z - 15.0, 0.0, false, false)
    SetModelAsNoLongerNeeded(model)
    if ped == 0 then return nil end
    FreezeEntityPosition(ped, true)
    SetEntityCollision(ped, false, false)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    exports.pd_mission:dressBot(ped, look)
    return ped
end

--- Their GET_HEIST_MEMBER_HEADSHOT: the member's headshot texture once it is ready, '' until then.
local ASK_EVERY_MS = 1000            -- (no free portrait slot: again a second later, with the same stand-in)

local function headshotOf(member)
    local key = member.bot and member.look and ('bot:' .. json.encode(member.look)) or member.src and ('src:' .. member.src)
    if not key then return '' end
    local h = headshots[key]
    if h and IsPedheadshotValid(h.handle) and IsPedheadshotReady(h.handle) then
        local txd = GetPedheadshotTxdString(h.handle)
        if txd and txd ~= '' and txd ~= ' ' then return txd end
    end
    if h and not IsPedheadshotValid(h.handle) and GetGameTimer() - h.at > ASK_EVERY_MS then      -- (theirs ask again when the handle went bad)
        UnregisterPedheadshot(h.handle)
        h = nil
    end
    if not h then
        local ped
        local had = headshots[key]
        if member.bot then
            ped = had and had.ped and DoesEntityExist(had.ped) and had.ped or standIn(member.look)
        else
            local player = GetPlayerFromServerId(member.src)
            ped = player ~= -1 and GetPlayerPed(player) or 0
        end
        if not ped or ped == 0 then return '' end
        headshots[key] = { handle = RegisterPedheadshot(ped), ped = member.bot and ped or nil, at = GetGameTimer() }
    end
    return ''
end

local function forgetHeadshots()
    for key, h in pairs(headshots) do
        UnregisterPedheadshot(h.handle)
        if h.ped and DoesEntityExist(h.ped) then DeleteEntity(h.ped) end
        headshots[key] = nil
    end
end

-- ---- "The Plan" and the map (their SET_HEIST_PLANNING_UPDATE_TASK_LIST and the map update of net_heists_planning) --

local MAX_HEIST_TASKS = 17
local HIDE_ON_BOARD, HIDE_ON_MAP = 11, 21          -- ciBS_RULE_HIDE_ON_PLANNING_BOARD (iRuleBitset), ciBS_RULE2_HIDE_ON_MAP
local MAX_NOTES_PER_RULE, NOTE_SPACING, PED_ZONE = 5, 1000.0, 500.0    -- ci_MAX_MAP_POSTITS_PER_RULE, ci_MIN_WORLD_SPACE_DIST_BETWEEN_POSITS, cf_HEIST_MAP_PED_ZONE_RADIUS
local AREA_COLOUR = { 224, 50, 50 }

local missionFiles = {}
local function missionOf(root)
    if missionFiles[root] == nil then
        local raw = LoadResourceFile('pd_mission', ('data/missions/%s.json'):format(root))
        missionFiles[root] = raw and json.decode(raw) or false
    end
    return missionFiles[root] or nil
end

--- The team's rules the board lists: not hidden from the board, with an objective text; `onMap` unless hidden there.
local function planRules(m, team)
    local tm = m and m.teams[team + 1]
    local out = {}
    if not tm then return out end
    for r = 0, math.min(tm.rules, MAX_HEIST_TASKS) - 1 do
        local text = tm.text[r + 1]
        if ((tm.ruleBits[r + 1] or 0) >> HIDE_ON_BOARD) & 1 == 0 and text and text ~= '' then
            out[#out + 1] = { rule = r, text = text, onMap = ((tm.ruleBits2 and tm.ruleBits2[r + 1] or 0) >> HIDE_ON_MAP) & 1 == 0 }
        end
    end
    return out
end

--- Their to-do list: "[" before a task with a note on the map, "]" before one without, then its text.
local function todoList(m, methodName, team)
    BeginScaleformMovieMethod(m.movie, methodName)
    if team == nil then
        ScaleformMovieMethodAddParamPlayerNameString('')
    else
        for _, v in ipairs(planRules(m.file, team)) do
            BeginTextCommandScaleformString('BRIEF_STRING2')
            AddTextComponentSubstringPlayerName(v.onMap and '[' or ']')
            AddTextComponentSubstringPlayerName(v.text)
            EndTextCommandScaleformString()
        end
    end
    EndScaleformMovieMethod()
end

local function atRule(entity, team, rule)
    for _, entry in ipairs(entity.chain and entity.chain[team + 1] or {}) do
        if entry[1] == rule and (entry[2] or 0) ~= 0 then return true end
    end
    return false
end

--- Their map for a team: per task shown on the map, a shaded area where its peds are (their average), and a pin with
--- the task's numbered note at each location, vehicle and object of it, at most five, none within 1 km of another.
local function clearMap(mapMovie)
    method(mapMovie, 'REMOVE_ALL_PINS')
    method(mapMovie, 'REMOVE_ALL_POSTITS')
    method(mapMovie, 'REMOVE_ALL_AREAS')
    method(mapMovie, 'REMOVE_ALL_HIGHLIGHTS')
end

--- Their CREATE_HEIST_PRE_PLANNING_MAP_GRAPHICS: per setup, a highlight where the job starts (its header's start,
--- ci_HEIST_MAP_HIGHLIGHT_ZONE 900, yellow) and its numbered note 200 north of it; ids by ci_HEIST_MAP_ITEM_ID_MODIFIER.
local function preMap(mapMovie, d)
    clearMap(mapMovie)
    for i, s in ipairs(d.setups) do
        local f = missionOf(s.root)
        local at = f and f.startPos
        if at then
            local id = (i - 1) * 100
            method(mapMovie, 'ADD_HIGHLIGHT', id, at[1] + 0.0, at[2] + 0.0, 900, 200, 200, 50, 100)
            method(mapMovie, 'ADD_POSTIT', id, i, at[1] + 0.0, at[2] + 200.0)
        end
    end
end

local function mapNotes(mapMovie, file, team)
    clearMap(mapMovie)
    if team == nil or not file then return end
    local id, n = 0, 0
    for _, v in ipairs(planRules(file, team)) do
        if v.onMap then
            n = n + 1                                   -- (the note's number: the movie numbers only the "[" tasks)
            local placed = {}
            local function free(x, y)
                if #placed >= MAX_NOTES_PER_RULE then return false end
                for _, at in ipairs(placed) do
                    if (at[1] - x) ^ 2 + (at[2] - y) ^ 2 < NOTE_SPACING ^ 2 then return false end
                end
                placed[#placed + 1] = { x, y }
                return true
            end
            local sx, sy, count = 0.0, 0.0, 0
            for _, ped in ipairs(file.peds or {}) do
                if atRule(ped, team, v.rule) then sx, sy, count = sx + ped.pos[1], sy + ped.pos[2], count + 1 end
            end
            if count > 0 and free(sx / count, sy / count) then
                id = id + 1
                method(mapMovie, 'ADD_AREA', id, sx / count + 0.0, sy / count + 0.0, PED_ZONE, AREA_COLOUR[1], AREA_COLOUR[2], AREA_COLOUR[3], 50)
                method(mapMovie, 'ADD_POSTIT', id, n, sx / count + 0.0, sy / count + 0.0)
            end
            for _, group in ipairs({ 'locations', 'vehicles', 'objects' }) do
                for _, e in ipairs(file[group] or {}) do
                    if atRule(e, team, v.rule) and e.pos and (e.pos[1] ~= 0 or e.pos[2] ~= 0) and free(e.pos[1], e.pos[2]) then
                        id = id + 1
                        method(mapMovie, 'ADD_PIN', id, 0, math.floor(e.pos[1] + 0.5), math.floor(e.pos[2] + 0.5), 100, 255, 255, 255, 100)
                        method(mapMovie, 'ADD_POSTIT', id, n, e.pos[1] + 0.0, e.pos[2] + 0.0)
                    end
                end
            end
        end
    end
end

local function take(d)
    local diff = DIFFICULTIES[view.difficulty]
    local t = math.floor((d.take or 0) * (d.takeScale and d.takeScale[diff] or 1.0) + 0.5)
    return math.max(d.takeMin or 0, math.min(d.takeMax or t, t))
end

--- Their HEIST_INIT_PLANNING_BOARD: labels, name, the crew places, the pie chart, then the board's own start, the
--- leader's cost and the launch button.
local function fillMp(m, d)
    local crew = d.finale.lineUp or {}
    local total = take(d)
    method(m, 'SET_LABELS', '', 'HEIST_LAUN_0', 'HEIST_TAKE', 'HEIST_PLAN', 'HEIST_TOTAL', 'HEIST_COSTS', 'HEIST_ROLE',
           'HEIST_CUT', 'HEIST_STATUS', '')
    method(m, 'SET_HEIST_NAME', name(d.finale.name), '', '', 'HTITLE_DEF')
    for i = 1, #crew do method(m, 'ADD_CREW_MEMBER', i - 1) end
    local cuts = { 0, 0, 0, 0, 0 }
    for i, c in ipairs(crew) do
        if i <= 4 then cuts[i] = c.cut end
        -- (slot, name, rank, portrait, role, role icon, status, status icon, pay, percent, 0, code name)
        method(m, 'ADD_CREW_MEMBER', i - 1, name(c.name), c.bot and 0 or 1, tex(headshotOf(c)), c.role,
               c.leader and ROLE_LEADER or ROLE_NONE, 'HEIST_RDY_YES', STATUS_READY,
               c.cut * math.floor(total / 100), c.cut, 0, '')
    end
    method(m, 'ADD_PIECHART', total, cuts[1], cuts[2], cuts[3], cuts[4], cuts[5])
    todoList({ movie = m }, 'ADD_TODO_LIST', nil)                   -- (their SET_HEIST_PLANNING_TASK_LIST(INVALID))
    method(m, 'INITIALISE_HEISTBOARD')
    method(m, 'SET_LEADER_COST', 'HEIST_LCOST', d.paid and 0 or d.fee or 0)
    method(m, 'LAUNCH_BUTTON_VISIBLE', true)
    method(m, 'LAUNCH_BUTTON_ENABLED', true)
end

-- ---- what bots can't do yet in a role (pd_mission's botWeakSpots, per role from the server) ----------------------

local function roleName(role)
    local text = role and role ~= '' and GetLabelText(role)
    return text and text ~= 'NULL' and text or role or 'that role'
end

local function cannot(w)
    local out = {}
    if w.heli and w.plane then
        out[#out + 1] = 'fly the helicopter or the plane'
    elseif w.heli or w.plane then
        out[#out + 1] = ('fly the %s'):format(w.plane and 'plane' or 'helicopter')
    end
    if w.protect then out[#out + 1] = 'guard or escort' end
    return table.concat(out, ' or ')
end

--- The warning is drawn by the board itself every frame, as a box like the game's help (top left, dark, white text),
--- not through the game's help messages, wrapped here by measured width, a STRING a line (one component holds 99
--- characters). Found 2026-11-22: shown as help through CELL_EMAIL_BCON with all ten of its pieces given, most of
--- them empty, it worked once, then the next kept the old words, and after a few the game showed no help at all (not
--- even the board's own "Press E") until it was restarted; drawn that way it showed nothing. The cause was the empty
--- pieces (pd_guns draws with that label, giving only the pieces the text needs): never pass empty components.
local BOX = { x = 0.0156, y = 0.0185, w = 0.228, scale = 0.42, pad = 0.0075 }
local layout = { text = nil, lines = nil }

local function lineWidth(s)
    SetTextFont(0)
    SetTextScale(0.0, BOX.scale)
    BeginTextCommandGetWidth('STRING')
    AddTextComponentSubstringPlayerName(s)
    return EndTextCommandGetWidth(true)
end

local function wrapLines(text, maxW)
    local lines, cur = {}, ''
    for word in text:gmatch('%S+') do
        local try = cur == '' and word or cur .. ' ' .. word
        if cur ~= '' and lineWidth(try) > maxW then
            lines[#lines + 1], cur = cur, word
        else
            cur = try
        end
    end
    if cur ~= '' then lines[#lines + 1] = cur end
    return lines
end

local function drawWarning(text)
    local left, top, width, pad = BOX.x, BOX.y, BOX.w, BOX.pad
    if layout.text ~= text then
        layout.text, layout.lines = text, wrapLines(text, width - pad * 2)
        layout.lineH = GetRenderedCharacterHeight(BOX.scale, 0) * 1.2
    end
    local height = #layout.lines * layout.lineH + pad * 2
    DrawRect(left + width / 2, top + height / 2, width, height, 0, 0, 0, 190)
    for n, line in ipairs(layout.lines) do
        SetTextFont(0)
        SetTextScale(0.0, BOX.scale)
        SetTextColour(255, 255, 255, 255)
        BeginTextCommandDisplayText('STRING')
        AddTextComponentSubstringPlayerName(line)
        EndTextCommandDisplayText(left + pad, top + pad + (n - 1) * layout.lineH)
    end
end

local rowWarning                    -- the highlighted row's warning, drawn every frame at the board

--- The warning for bots in these roles ({ { role, weak } }), by the Bots setting; nil when there is nothing to say.
local function botWarning(list)
    if not list or #list == 0 or view.bots == 'none' then return nil end
    local names, can = {}, {}
    for _, r in ipairs(list) do
        names[#names + 1] = roleName(r.role)
        can[cannot(r.weak)] = true
    end
    local what = {}
    for k in pairs(can) do what[#what + 1] = k end
    table.sort(what)
    local roles, does = table.concat(names, ', '), table.concat(what, ' or ')
    if view.bots == 'auto' then
        return ('Bots on Auto: away from you the %s role is simulated, so it gets done. Near you a bot still can\'t %s.'):format(roles, does)
    end
    return ('Bots can\'t %s yet, and a bot plays %s here: the run may stall. Take that role yourself, or set Bots to Auto (Space).'):format(does, roles)
end

--- The help for the highlighted row: a setup not open yet (their HEIST_NOTE_2), else what its bots can't do.
local function rowHelp()
    if not data or not view.row then return end
    local text
    if kind == 'pre' then
        local s = data.setups[view.row + 1]
        if s and not s.available then
            rowWarning = nil
            help('HEIST_NOTE_2')
            view.helpFor = 'note'
            return
        end
        text = s and botWarning(s.botWeak)
    else
        local m = data.finale.lineUp and data.finale.lineUp[view.row + 1]
        text = m and m.bot and m.weak and botWarning({ { role = m.role, weak = m.weak } })
    end
    local key = text or ''
    if view.helpFor == key then return end
    if view.helpFor == 'note' then ClearHelp(true) end      -- (the setup note was the game's help)
    view.helpFor = key
    rowWarning = text
end

--- Every frame at the board: the highlighted row's warning.
local function showPendingHelp()
    if rowWarning then drawWarning(rowWarning) end
end

--- Their SET_HEIST_PLANNING_UPDATE_CREW_SLOT for every place (their UPDATE_HEIST_PLAYERS does it each frame the data
--- changed): the portraits come in this way once ready.
local function updateCrew(m, d)
    local total = take(d)
    for i, c in ipairs(d.finale.lineUp or {}) do
        -- (slot, name, rank, portrait, role, role icon, status, status icon, pay, percent, 0, code name, outfit,
        -- roles left on the team, headset, team invalid)
        method(m, 'UPDATE_CREW_MEMBER', i - 1, name(c.name), c.bot and 0 or 1, tex(headshotOf(c)), c.role,
               c.leader and ROLE_LEADER or ROLE_NONE, 'HEIST_RDY_YES', STATUS_READY,
               c.cut * math.floor(total / 100), c.cut, 0, '', '', 0, 0, false)
    end
end

local function highlight()
    local m = movies.board
    if not m or not view.row then return end
    if kind == 'pre' then
        method(m, 'HIGHLIGHT_ITEM', PRE_START + view.row, 0, -1, -1)
        if view.open then rowHelp() end
        return
    end
    method(m, 'HIGHLIGHT_ITEM', view.row)
    if view.open then rowHelp() end
    -- The highlighted crew member's tasks and their notes on the map; none on the launch button.
    local member = data and data.finale.lineUp and data.finale.lineUp[view.row + 1]
    local team = view.row ~= ROW_LAUNCH and member and member.team or nil
    if view.planTeam ~= (team or -1) then
        view.planTeam = team or -1
        local file = missionOf(data.finale.root)
        todoList({ movie = m, file = file }, 'UPDATE_TODO_LIST', team)
        if movies.map then mapNotes(movies.map, file, team) end
    end
end

--- Push the data into the movie when it changed (or the movie was loaded again). The movie is loaded afresh when
--- the setup board gives way to the finale board.
--- What is on the wall never goes blank (found 2026-11-22: entering the room and the switch from the setup board to
--- the finale board each left the wall empty for 8-20 frames while the movie loaded): the clutter (heist_pre) is up
--- whenever no filled board is, and the old board stays until the clutter is loaded to take its place.
local function fill()
    load('map')
    if not kind then load('bg') end
    if not data then return end
    local want = data.finale.ready and 'mp' or 'pre'
    local shots, pending = '', false
    if want == 'mp' then
        -- The headshots first (up to 5 s, their HAVE_REACHED_HEADSHOT_TIMEOUT), the old board staying up meanwhile.
        for _, c in ipairs(data.finale.lineUp or {}) do
            local s = headshotOf(c)
            if s == '' then pending = true end
            shots = shots .. s .. ';'
        end
        if pending then
            view.shotsSince = view.shotsSince or GetGameTimer()
            if GetGameTimer() - view.shotsSince < 5000 then return end
        end
    end
    if kind and kind ~= want then
        -- (a second instance of heist_mp loaded beside the old one came up blank once the old was let go: the clutter
        -- covers the reload instead)
        if not load('bg') then return end
        release('board')
        kind = nil
    end
    local m = load('board')
    if not m then return end
    local key = json.encode(data) .. view.difficulty .. tostring(view.bots)
    if kind ~= want or filledFor ~= key then
        kind, filledFor = want, key
        view.planTeam, view.shotsFor, view.mapFor = nil, nil, nil
        if want == 'pre' then fillPre(m, data) else fillMp(m, data) end
        highlight()
        if movies.bg then                                   -- (the clutter is done with; not release(): it forgets the fill)
            SetScaleformMovieAsNoLongerNeeded(movies.bg)
            movies.bg = nil
        end
    end
    if want == 'mp' and view.shotsFor ~= shots then
        view.shotsFor = shots
        updateCrew(m, data)
    end
    local mm = movies.map
    if mm and view.mapFor ~= filledFor then
        view.mapFor = filledFor
        if want == 'pre' then
            preMap(mm, data)
        else
            clearMap(mm)
            view.planTeam = nil
            highlight()
        end
    end
end

local fetching
local function fetch()
    if fetching then return end
    fetching = true
    CreateThread(function()
        local ok, d = pcall(lib.callback.await, 'pd_heist:board', false, view.bots)
        if ok and d then data = d end
        fetching = false
    end)
end

-- ---- at the board -------------------------------------------------------------------------------------------------

local function sound(n) PlaySoundFrontend(-1, n, SOUNDS, true) end

function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

local function addButton(m, slot, control, text, isLabel)
    BeginScaleformMovieMethod(m, 'SET_DATA_SLOT')
    ScaleformMovieMethodAddParamInt(slot)
    ScaleformMovieMethodAddParamPlayerNameString(GetControlInstructionalButton(2, control, true))
    if isLabel then
        BeginTextCommandScaleformString(text)
    else
        BeginTextCommandScaleformString('STRING')
        AddTextComponentSubstringPlayerName(text)
    end
    EndTextCommandScaleformString()
    EndScaleformMovieMethod()
end

local function drawButtons()
    buttons = buttons or RequestScaleformMovie('instructional_buttons')
    if not HasScaleformMovieLoaded(buttons) then return end
    local guest = data and data.guest
    local key = (kind or '') .. view.difficulty .. tostring(view.bots) .. tostring(guest)
    if view.buttonsFor ~= key and guest then         -- (a guest only looks: Back alone)
        view.buttonsFor = key
        method(buttons, 'CLEAR_ALL')
        method(buttons, 'SET_CLEAR_SPACE', 200)
        addButton(buttons, 0, C.cancel, 'HUD_INPUT3', true)
        method(buttons, 'DRAW_INSTRUCTIONAL_BUTTONS')
        method(buttons, 'SET_BACKGROUND_COLOUR', 0, 0, 0, 80)
    elseif view.buttonsFor ~= key then
        view.buttonsFor = key
        method(buttons, 'CLEAR_ALL')
        method(buttons, 'SET_CLEAR_SPACE', 200)
        addButton(buttons, 0, C.accept, 'HEIST_IB_LAUNCH', true)
        addButton(buttons, 1, C.cancel, 'HUD_INPUT3', true)                               -- Back
        addButton(buttons, 2, C.x, ('Bots: %s'):format(BOT_TEXT[view.bots] or view.bots))
        addButton(buttons, 3, C.right, ('Difficulty: %s'):format(DIFF_NAME[DIFFICULTIES[view.difficulty]]))
        method(buttons, 'DRAW_INSTRUCTIONAL_BUTTONS')
        method(buttons, 'SET_BACKGROUND_COLOUR', 0, 0, 0, 80)
    end
    DrawScaleformMovieFullscreen(buttons, 255, 255, 255, 255, 0)
end

--- The row the highlight starts on: the first setup not done whose level is open (else the first not done), or the
--- launch button on the finale board.
local function firstRow()
    if not data then return nil end
    if data.finale.ready then return ROW_LAUNCH end
    for i, s in ipairs(data.setups) do
        if not s.done and s.available then return i - 1 end
    end
    for i, s in ipairs(data.setups) do
        if not s.done then return i - 1 end
    end
    return 0
end

--- Their UPDATE_INPUT_SELECTION_DETAILS: up / down, wrapping, past setups already done.
local function move(step)
    if not data then return end
    if data.finale.ready then
        -- the crew places (0..n-1) and the launch button (their ci_HEIST_ROW_LAUNCH), in a ring
        local rows = {}
        for i = 1, #(data.finale.lineUp or {}) do rows[#rows + 1] = i - 1 end
        rows[#rows + 1] = ROW_LAUNCH
        local at = #rows
        for i, r in ipairs(rows) do
            if r == view.row then at = i end
        end
        view.row = rows[(at - 1 + step) % #rows + 1]
        sound('Highlight_Move')
        highlight()
        return
    end
    local n = #data.setups
    local row = view.row or 0
    for _ = 1, n do
        row = (row + step) % n
        if not data.setups[row + 1].done then break end
    end
    if row == view.row then return end
    view.row = row
    sound('Highlight_Move')
    highlight()
end

local function close(quiet)
    local console = view.console and not quiet
    view.open, view.console, view.wantRoot = false, nil, nil
    rowWarning = nil
    if not console then LocalPlayer.state:set('invBusy', false, true) end      -- (the console keeps it while up)
    ClearHelp(true)
    if cam then
        RenderScriptCams(false, true, CAM_MS, true, false)
        DestroyCam(cam, false)
        cam = nil
    end
    if buttons then SetScaleformMovieAsNoLongerNeeded(buttons) buttons = nil end
    FreezeEntityPosition(PlayerPedId(), false)
    if console then TriggerEvent('pd_heist:client:consoleBoardClosed') end
end

local function launch()
    local root
    if data.finale.ready then
        if view.row ~= ROW_LAUNCH then return end           -- Enter on a crew place does nothing (theirs: its options)
        root = data.finale.root
    else
        local s = data.setups[(view.row or 0) + 1]
        if not s or s.done then return end
        if not s.available then
            sound('Highlight_Error')
            help('HEIST_NOTE_2')
            return
        end
        root = s.root
    end
    sound('Highlight_Accept')
    local console = view.console
    close(true)                                     -- (launching: the console doesn't come back up)
    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(0) end
    local answered, ok, why = pcall(lib.callback.await, 'pd_heist:launch', false, root, DIFFICULTIES[view.difficulty], view.bots)
    if not answered then ok, why = false, nil end
    if not ok then
        DoScreenFadeIn(500)
        -- (the console is still switched on behind it: back to its list, where the player can go on or get out)
        if console then
            LocalPlayer.state:set('invBusy', true, true)
            TriggerEvent('pd_heist:client:consoleBoardClosed')
            Wait(600)
        end
        PDNotice(console == true, why or 'The heist could not start.')
    end
    -- started: pd_mission moves everyone and fades back in
end

function Board.open()
    where = where or spot()
    if not where or view.open then return end
    view.open, view.row, view.buttonsFor, view.helpFor = true, nil, nil, nil
    -- Busy: no phone (its Up key is the board's) or Interaction Menu while at the board (found 2026-11-22: Up opened
    -- the iFruit over the board). Replicated, as the shops set it.
    LocalPlayer.state:set('invBusy', true, true)
    fetch()
    FreezeEntityPosition(PlayerPedId(), true)
    cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', where.cam.x, where.cam.y, where.cam.z, 0.0, 0.0, 0.0, where.fov, false, 2)
    PointCamAtCoord(cam, where.look.x, where.look.y, where.look.z)
    SetCamActive(cam, true)
    RenderScriptCams(true, true, CAM_MS, true, false)
    sound('Paper_Shuffle')
end

function Board.isOpen() return view.open end

--- Close it from outside (the console, when a run starts or the player leaves the apartment), not back to the console.
function Board.close() if view.open then close(true) end end

--- The board as the games console's lobby (client/console.lua): full screen, wherever the apartment's TV is; the
--- highlight on `root` (a setup) if given. A guest's board is the owner's, read-only (data.guest).
function Board.openConsole(root)
    if view.open then return end
    view.open, view.console, view.row, view.buttonsFor, view.helpFor, view.wantRoot = true, true, nil, nil, nil, root
    data, kind, filledFor = nil, nil, nil
    LocalPlayer.state:set('invBusy', true, true)
    fetch()
    sound('Paper_Shuffle')
end

local function drawConsole(m)
    local ratio = GetAspectRatio(false)
    DrawRect(0.5, 0.5, 1.0, 1.0, 0, 0, 0, SCREEN.shade)
    local bw = SCREEN.board.w
    DrawScaleformMovie(m, SCREEN.board.x, SCREEN.board.y, bw, bw * ratio * BOARD_SIZE.y / BOARD_SIZE.x, 255, 255, 255, 255, 0)
    local mw = SCREEN.map.w
    DrawScaleformMovie(movies.map, SCREEN.map.x, SCREEN.map.y, mw, mw * ratio * MAP_SIZE.y / MAP_SIZE.x, 255, 255, 255, 255, 0)
end

-- Drawn every frame near it (their MAINTAIN_HEIST_BACKGROUND_BOARD), the controls while at it.
CreateThread(function()
    local refreshAt = 0
    while true do
        local s = WALL and spot() or nil
        local near = view.console or (s and #(GetEntityCoords(PlayerPedId()) - s.board) < DRAW_RANGE)
        if near then
            where = s or where
            if GetGameTimer() > refreshAt then
                refreshAt = GetGameTimer() + (view.open and 2000 or 6000)
                fetch()
            end
            fill()
            local m = kind and movies.board or movies.bg
            if m and movies.map and view.console then
                drawConsole(m)
                local f = GetFrameCount()
                if lastFrame and f - lastFrame > 1 then gaps = gaps + (f - lastFrame - 1) end
                lastFrame = f
            elseif m and movies.map and s then
                DrawScaleformMovie_3d(m, s.board.x, s.board.y, s.board.z, ROT.x, ROT.y, ROT.z, 1.0, 1.0, 1.0,
                                      BOARD_SIZE.x, BOARD_SIZE.y, BOARD_SIZE.z, 2)
                DrawScaleformMovie_3d(movies.map, s.map.x, s.map.y, s.map.z, ROT.x, ROT.y, ROT.z, 1.0, 1.0, 1.0,
                                      MAP_SIZE.x, MAP_SIZE.y, MAP_SIZE.z, 2)
                local f = GetFrameCount()
                if lastFrame and f - lastFrame > 1 then gaps = gaps + (f - lastFrame - 1) end
                lastFrame = f
            end
            if view.open then
                if not view.console then SetEntityLocallyInvisible(PlayerPedId()) end   -- (the wall's camera is behind the player)
                DisableAllControlActions(0)
                DisableAllControlActions(2)
                HideHudAndRadarThisFrame()
                if data and view.row == nil then
                    view.row = firstRow()
                    for i, setup in ipairs(data.setups or {}) do
                        if view.wantRoot and setup.root == view.wantRoot and not data.finale.ready then view.row = i - 1 end
                    end
                    highlight()
                end
                local readOnly = data and data.guest
                drawButtons()
                showPendingHelp()
                if IsDisabledControlJustPressed(2, C.cancel) then
                    sound('Highlight_Cancel')
                    close()
                elseif IsDisabledControlJustPressed(2, C.up) then
                    move(-1)
                elseif IsDisabledControlJustPressed(2, C.down) then
                    move(1)
                elseif readOnly then                            -- luacheck: ignore 542 (a guest: looking only)
                elseif IsDisabledControlJustPressed(2, C.left) then
                    view.difficulty = math.max(1, view.difficulty - 1)
                    sound('Highlight_Move')
                elseif IsDisabledControlJustPressed(2, C.right) then
                    view.difficulty = math.min(3, view.difficulty + 1)
                    sound('Highlight_Move')
                elseif IsDisabledControlJustPressed(2, C.x) then
                    for n, mode in ipairs(BOT_MODES) do
                        if mode == view.bots then view.bots = BOT_MODES[n % #BOT_MODES + 1] break end
                    end
                    view.helpFor = nil
                    sound('Highlight_Move')
                    fetch()
                elseif IsDisabledControlJustPressed(2, C.accept) and data then
                    CreateThread(launch)
                end
            end
            Wait(0)
        else
            if view.open then close() end
            if next(movies) then release() end
            forgetHeadshots()
            data, kind, where, lastFrame = nil, nil, nil, nil
            view.shotsSince, view.shotsFor, view.mapFor = nil, nil, nil
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if view.open then close() end
    release()
    forgetHeadshots()
end)

exports('devBoardView', function()
    return { open = view.open, kind = kind, row = view.row, difficulty = DIFFICULTIES[view.difficulty], bots = view.bots,
             gaps = gaps, loaded = { board = movies.board ~= nil, bg = movies.bg ~= nil, map = movies.map ~= nil },
             setups = data and #data.setups, finaleReady = data and data.finale.ready,
             lineUp = data and data.finale.lineUp, shots = view.shotsFor, mapFor = view.mapFor ~= nil,
             photos = photos }
end)
