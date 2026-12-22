-- pd_devbridge (DEV ONLY): run Lua sent from the server console / RCON.
--   devexec <server|first|playerId> <reqId> <hexLua>
-- Results go to results/<reqId>.json (read by tools/fivem/devexec.py) and the server log.
-- Inert unless `set pd_devbridge true` is in server.cfg. Never enable on a public server.

local RESOURCE = GetCurrentResourceName()

if GetConvar('pd_devbridge', 'false') ~= 'true' then
    print('^3[pd_devbridge] disabled (set pd_devbridge true in server.cfg to enable)^7')
    return
end

print('^1[pd_devbridge] ENABLED: the console can run Lua on clients. Dev servers only.^7')

local pending = {} -- reqId -> player server id

-- Command inbox. txAdmin runs FXServer in txAdminServerMode, which leaves RCON refusing every
-- command, so tools/fivem/rcon.py falls back to writing console commands into inbox.txt here.
-- Each line runs once with ExecuteCommand (needs `add_ace resource.pd_devbridge command allow`).
-- The file is taken away whole (renamed) before it is read: the tools are other programs, and a line one of them added
-- between a read and a clear was lost. They make it again with their next line.
local INBOX, TAKEN = 'inbox.txt', 'inbox.taken.txt'
local dir = GetResourcePath(RESOURCE)
local refused = 0            -- renames in a row that didn't work: not allowed here, after a while, so read and clear it

local function takeInbox()
    local inbox = LoadResourceFile(RESOURCE, INBOX)
    if not inbox or inbox == '' then return nil end
    local ok, moved = pcall(function()
        os.remove(dir .. '/' .. TAKEN)
        return os.rename(dir .. '/' .. INBOX, dir .. '/' .. TAKEN)
    end)
    if ok and moved then
        refused = 0
        Wait(20)        -- (a tool that had it open as it went still writes its line into it; Windows refuses that rename)
        return LoadResourceFile(RESOURCE, TAKEN)
    end
    refused = refused + 1
    if refused < 10 then return nil end                    -- (being written just now: next time)
    SaveResourceFile(RESOURCE, INBOX, '', -1)
    return inbox
end

SaveResourceFile(RESOURCE, INBOX, '', -1)
CreateThread(function()
    while true do
        local inbox = takeInbox()
        if inbox and inbox ~= '' then
            for line in inbox:gmatch('[^\r\n]+') do
                -- A line starting `-q ` runs without being echoed: tools/fivem/walk.py polls several times a second.
                if line:sub(1, 3) == '-q ' then
                    line = line:sub(4)
                else
                    print(('[pd_devbridge] > %s'):format(#line > 120 and line:sub(1, 120) .. '...' or line))
                end
                ExecuteCommand(line)
            end
        end
        Wait(50) -- was 250: the walker (tools/fivem/walk.py) steers from what it reads back
    end
end)

local function fromHex(hex)
    if not hex or #hex % 2 ~= 0 or hex:find('[^%x]') then return nil end
    return (hex:gsub('..', function(byte) return string.char(tonumber(byte, 16)) end))
end

local function writeResult(reqId, result)
    result.reqId = reqId
    local encoded = json.encode(result)
    SaveResourceFile(RESOURCE, ('results/%s.json'):format(reqId), encoded, -1)
    print(('[devexec %s] %s'):format(reqId, encoded))
end

-- Same packing rules as the client: vectors become tables, everything else tostring'd if json can't take it.
local function pack(value)
    local t = type(value)
    if t == 'vector2' then return { x = value.x, y = value.y } end
    if t == 'vector3' then return { x = value.x, y = value.y, z = value.z } end
    if t == 'vector4' then return { x = value.x, y = value.y, z = value.z, w = value.w } end
    if t == 'table' then
        local out = {}
        for k, v in pairs(value) do out[tostring(k)] = pack(v) end
        return out
    end
    if t == 'function' or t == 'userdata' or t == 'thread' then return tostring(value) end
    return value
end

local function compile(code)
    local fn = load('return ' .. code, '=devexec', 't')
    if fn then return fn end
    return load(code, '=devexec', 't')
end

local function runOnServer(reqId, code)
    local fn, err = compile(code)
    if not fn then
        return writeResult(reqId, { ok = false, error = 'compile: ' .. tostring(err) })
    end
    CreateThread(function()
        local results = table.pack(xpcall(fn, debug.traceback))
        if not results[1] then
            return writeResult(reqId, { ok = false, error = tostring(results[2]) })
        end
        local values = {}
        for i = 2, results.n do values[#values + 1] = results[i] == nil and "nil" or pack(results[i]) end
        writeResult(reqId, { ok = true, target = 'server', values = values })
    end)
end

local function lowestPlayer()
    local lowest
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if not lowest or id < lowest then lowest = id end
    end
    return lowest
end

RegisterCommand('devexec', function(source, args)
    if source ~= 0 then return end -- console / RCON only
    local target, reqId, hex = args[1], args[2], args[3]
    if not target or not reqId or not reqId:match('^[%w_-]+$') then
        return print('usage: devexec <server|first|playerId> <reqId> <hexLua>')
    end
    local code = fromHex(hex)
    if not code then
        return writeResult(reqId, { ok = false, error = 'bad hex payload' })
    end

    if target == 'server' then return runOnServer(reqId, code) end

    local playerId = target == 'first' and lowestPlayer() or tonumber(target)
    if not playerId or not GetPlayerName(playerId) then
        return writeResult(reqId, { ok = false, error = 'no such player: ' .. target })
    end

    pending[reqId] = playerId
    TriggerClientEvent('pd_devbridge:exec', playerId, reqId, code)

    SetTimeout(30000, function()
        if pending[reqId] then
            pending[reqId] = nil
            writeResult(reqId, { ok = false, error = 'client did not answer within 30s' })
        end
    end)
end, true)

-- devshot <first|playerId> <reqId> [jpg|png]: grab that client's game frame with the server's existing
-- [standalone]/screencapture (modern screenshot-basic; npwd depends on it, so never add a second
-- screenshot-basic) and save the base64 data URI as results/<reqId>.datauri; screenshot.py decodes it.
RegisterCommand('devshot', function(source, args)
    if source ~= 0 then return end
    local target, reqId, ext = args[1], args[2], args[3] == 'png' and 'png' or 'jpg'
    if not target or not reqId or not reqId:match('^[%w_-]+$') then
        return print('usage: devshot <first|playerId> <reqId> [jpg|png]')
    end
    if GetResourceState('screencapture') ~= 'started' then
        return writeResult(reqId, { ok = false, error = 'screencapture is not started' })
    end
    local playerId = target == 'first' and lowestPlayer() or tonumber(target)
    if not playerId or not GetPlayerName(playerId) then
        return writeResult(reqId, { ok = false, error = 'no such player: ' .. target })
    end

    local file = ('results/%s.datauri'):format(reqId)
    local done = false
    exports.screencapture:serverCapture(playerId, { encoding = ext, maxWidth = 2560, maxHeight = 1440 }, function(data)
        done = true
        if type(data) ~= 'string' or not data:find('^data:') then
            return writeResult(reqId, { ok = false, error = 'screencapture returned no image' })
        end
        SaveResourceFile(RESOURCE, file, data, -1)
        writeResult(reqId, { ok = true, target = playerId, file = GetResourcePath(RESOURCE) .. '/' .. file, encoding = ext })
    end, 'base64')
    SetTimeout(15000, function()
        if not done then writeResult(reqId, { ok = false, error = 'client did not send a screenshot within 15s' }) end
    end)
end, true)

RegisterNetEvent('pd_devbridge:result', function(reqId, result)
    local src = source
    if type(reqId) ~= 'string' or pending[reqId] ~= src or type(result) ~= 'table' then return end
    pending[reqId] = nil
    writeResult(reqId, {
        ok = result.ok == true,
        target = src,
        values = result.values,
        error = result.error and tostring(result.error) or nil,
    })
end)
