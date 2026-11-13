-- pd_clothing dev channel (DEV ONLY): starts a dev job on a client from the server console and
-- writes whatever the client sends back into dev_out/.
--   pd_clothing_dev <job> [playerId] [arg]      e.g. python tools/fivem/rcon.py "pd_clothing_dev probe"
-- Console only, and inert unless `set pd_devbridge true` is in server.cfg.
-- The data is too big for devexec (one event, echoed into the log), so it comes back in chunks.

if GetConvar('pd_devbridge', 'false') ~= 'true' then return end

local RESOURCE = GetCurrentResourceName()
local jobs = {} -- token -> { player, name, files = { [file] = { parts, got } }, written, expected }

local function lowestPlayer()
    local lowest
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if not lowest or id < lowest then lowest = id end
    end
    return lowest
end

local function finishIfComplete(token)
    local job = jobs[token]
    if not job or not job.expected or job.written < job.expected then return end
    jobs[token] = nil
    print(('[pd_clothing dev] %s complete: %d file(s), %s'):format(job.name, job.written, job.summary or 'ok'))
end

RegisterCommand('pd_clothing_dev', function(source, args)
    if source ~= 0 then return end
    local name = args[1]
    if not name or not name:match('^%w+$') then
        return print('usage: pd_clothing_dev <job> [playerId] [arg]')
    end
    local playerId = tonumber(args[2]) or lowestPlayer()
    if not playerId or not GetPlayerName(playerId) then
        return print('[pd_clothing dev] no such player')
    end
    local token = ('%08x%08x'):format(math.random(0, 0x7fffffff), os.time() & 0xffffffff)
    jobs[token] = { player = playerId, name = name, files = {}, written = 0 }
    print(('[pd_clothing dev] %s started on player %d'):format(name, playerId))
    TriggerClientEvent('pd_clothing:dev:run', playerId, name, token, args[3])
end, true)

RegisterNetEvent('pd_clothing:dev:chunk', function(token, file, seq, total, data)
    local src = source
    local job = jobs[token]
    if not job or job.player ~= src then return end
    if type(file) ~= 'string' or not file:match('^[%w_%-]+%.%w+$') then return end
    if type(seq) ~= 'number' or type(total) ~= 'number' or type(data) ~= 'string' then return end

    local entry = job.files[file]
    if not entry then
        entry = { parts = {}, got = 0 }
        job.files[file] = entry
    end
    if not entry.parts[seq] then
        entry.parts[seq] = data
        entry.got = entry.got + 1
    end
    TriggerClientEvent('pd_clothing:dev:ack', src, token, file, seq) -- the client sends the next chunk on this
    if entry.got < total then return end

    local body = table.concat(entry.parts, '', 1, total)
    job.files[file] = nil
    job.written = job.written + 1
    SaveResourceFile(RESOURCE, 'dev_out/' .. file, body, -1)
    print(('[pd_clothing dev] wrote dev_out/%s (%d bytes, %d chunk(s))'):format(file, #body, total))
    finishIfComplete(token)
end)

-- The client reports how many files it sent (chunks are latent, so they may still be arriving).
RegisterNetEvent('pd_clothing:dev:done', function(token, fileCount, summary)
    local src = source
    local job = jobs[token]
    if not job or job.player ~= src then return end
    job.expected = tonumber(fileCount) or 0
    job.summary = summary and tostring(summary):sub(1, 400) or nil
    finishIfComplete(token)
end)
