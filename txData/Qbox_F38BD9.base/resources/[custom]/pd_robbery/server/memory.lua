-- What the shops remember (tools/robbery/OVERHAUL.md, 2.4): how often each was robbed lately, and whose face the staff
-- saw while it happened. Kept in the database, so a restart of the server changes nothing.
--
-- A robbery puts a shop one level up, 3 at most; one wears off every R.levelMinutes. The level belongs to the shop, not
-- to the robber: 1 they are on edge (warn sooner), 2 fed up (may refuse until a shot lands near them), 3 armed (a mask
-- gets a gun pointed at it, server/standoff.lua); a hidden gun gets likelier with each. A face seen bare during a
-- robbery is known for R.faceMinutes at that shop. The robbery going on is still met at the level it began with.

local R = Rob.rules

local shops = {}        -- post id -> { level, at }: the level it had at `at` (seconds)
local faces = {}        -- post id -> { citizenid -> when it was seen }
local off = false       -- dev: nothing is remembered (the tests of everything else rob the same shops over and over)

local function now() return os.time() end

--- A shop's level as things stand.
function Rob.level(id)
    local shop = shops[id]
    if off or not shop then return 0 end
    return math.max(0, shop.level - math.max(0, now() - shop.at) // math.floor(R.levelMinutes * 60))
end

--- Does the staff here know this character's face?
function Rob.knows(id, citizenid)
    if off then return false end
    local at = faces[id] and faces[id][citizenid]
    return at ~= nil and now() - at < R.faceMinutes * 60
end

-- ---- the database -------------------------------------------------------------------------------------------

local ready = false
local function save(query, values)
    if ready then MySQL.prepare(query, values) end
end

local function setLevel(id, level, at)
    shops[id] = { level = level, at = at }
    save('INSERT INTO pd_robbery_shops (post, level, since) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE level = VALUES(level), since = VALUES(since)', { id, level, at })
    Clerks.publish(Clerks.posts[id])
end

CreateThread(function()
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `pd_robbery_shops` (
        `post` SMALLINT UNSIGNED NOT NULL PRIMARY KEY,
        `level` TINYINT UNSIGNED NOT NULL,
        `since` BIGINT NOT NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
    MySQL.query.await([[CREATE TABLE IF NOT EXISTS `pd_robbery_faces` (
        `post` SMALLINT UNSIGNED NOT NULL,
        `citizenid` VARCHAR(50) NOT NULL,
        `seen` BIGINT NOT NULL,
        PRIMARY KEY (`post`, `citizenid`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
    MySQL.query.await('DELETE FROM pd_robbery_faces WHERE seen < ?', { os.time() - math.floor(R.faceMinutes * 60) })
    -- Whatever happened while this was loading counts for more than what was saved.
    for _, row in ipairs(MySQL.query.await('SELECT post, level, since FROM pd_robbery_shops') or {}) do
        if Clerks.posts[row.post] and not shops[row.post] then shops[row.post] = { level = row.level, at = row.since } end
    end
    for _, row in ipairs(MySQL.query.await('SELECT post, citizenid, seen FROM pd_robbery_faces') or {}) do
        faces[row.post] = faces[row.post] or {}
        faces[row.post][row.citizenid] = faces[row.post][row.citizenid] or row.seen
    end
    ready = true
    -- Clients greet by the level: told again as it wears off.
    local told = {}
    while true do
        for id, post in pairs(Clerks.posts) do
            local level = Rob.level(id)
            if told[id] ~= level then
                told[id] = level
                Clerks.publish(post)
            end
        end
        Wait(30000)
    end
end)

-- ---- what they remember -------------------------------------------------------------------------------------

--- Every tick of a robbery that counts (server/robbery.lua): it puts the shop a level up, once.
function Rob.remember(post)
    local rob = post.rob
    if rob.counted or off then return end
    rob.counted = true
    local id = post.id
    local level, shop = Rob.level(id), shops[id]
    local step = math.floor(R.levelMinutes * 60)
    -- What had worn off of the next level stays worn off; at the top it starts again.
    local at = now()
    if level > 0 and level < 3 then at = at - (now() - shop.at) % step end
    setLevel(id, math.min(3, level + 1), at)
end

--- The clerk sees this player's face: bare while they rob the shop, it is remembered. (A client's word, as for masks.)
function Rob.sawFace(post, src)
    local part = post.rob and post.rob.real and post.rob.wanted[src]
    if off or not part or part.gone or post.state == 'dead' then return end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return end
    local cid, at = player.PlayerData.citizenid, now()
    local known = faces[post.id] or {}
    faces[post.id] = known
    if known[cid] and at - known[cid] < 60 then return end
    known[cid] = at
    save('INSERT INTO pd_robbery_faces (post, citizenid, seen) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE seen = VALUES(seen)', { post.id, cid, at })
end

-- ---- dev ----------------------------------------------------------------------------------------------------

--- For the test menu (pd_core, admins) and the console: a shop's level (faces forgotten with 0), and time passing.
exports('setShopLevel', function(id, level)
    local post = Clerks.posts[tonumber(id) or 0]
    level = math.floor(tonumber(level) or -1)
    if not post or level < 0 or level > 3 then return false end
    if level == 0 then
        faces[post.id] = nil
        save('DELETE FROM pd_robbery_faces WHERE post = ?', { post.id })
    end
    setLevel(post.id, level, now())
    return true
end)

--- The shops' clock jumps ahead: done to what is saved, so it holds after a restart too.
exports('passShopTime', function(minutes)
    local seconds = math.floor((tonumber(minutes) or 0) * 60)
    if seconds <= 0 then return false end
    for id, shop in pairs(shops) do setLevel(id, shop.level, shop.at - seconds) end
    for id, known in pairs(faces) do
        for cid, at in pairs(known) do
            known[cid] = at - seconds
            save('UPDATE pd_robbery_faces SET seen = ? WHERE post = ? AND citizenid = ?', { at - seconds, id, cid })
        end
    end
    return true
end)

exports('devMemory', function(id)
    return { level = Rob.level(id), shop = shops[id], faces = faces[id] or {}, off = off }
end)

--- Dev: as if the staff had seen this player's face during a robbery.
exports('devKnow', function(id, src)
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return false end
    faces[id] = faces[id] or {}
    faces[id][player.PlayerData.citizenid] = now()
    return true
end)

local function dev(name, run)
    RegisterCommand(name, function(source, args)
        if source ~= 0 or GetConvar('pd_devbridge', 'false') ~= 'true' then return end
        run(args)
    end, true)
end
dev('pd_robbery_level', function(args)
    print(('[pd_robbery dev] post %s level %s: %s'):format(args[1], args[2], tostring(exports.pd_robbery:setShopLevel(args[1], args[2]))))
end)
dev('pd_robbery_memory', function(args)
    off = args[1] == 'off'
    for _, post in pairs(Clerks.posts) do Clerks.publish(post) end
    print('[pd_robbery dev] the shops remember: ' .. (off and 'nothing' or 'as they do'))
end)
