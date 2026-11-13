-- pd_clothing dev channel, client side (DEV ONLY). Only the server can fire pd_clothing:dev:run,
-- and it only does so from the console while the pd_devbridge convar is true.
-- A job is a function(token, arg) that sends files with Clothing.dev.send and returns how many it sent.

Clothing = Clothing or {}

local dev = { jobs = {} }
Clothing.dev = dev

local CHUNK_BYTES = 60000
local BYTES_PER_SECOND = 500000
local ACK_TIMEOUT_MS = 20000

local acked = {} -- "token/file/seq" -> true once the server has the chunk

RegisterNetEvent('pd_clothing:dev:ack', function(token, file, seq)
    acked[('%s/%s/%s'):format(token, file, seq)] = true
end)

--- Send one file to the server in sequence-numbered latent chunks. Call from a thread: it waits for
--- the server to acknowledge each chunk before sending the next, because queueing a big file all at
--- once gets the client kicked ("latent event packet overflow").
function dev.send(token, file, body)
    local total = math.max(1, math.ceil(#body / CHUNK_BYTES))
    for seq = 1, total do
        local part = body:sub((seq - 1) * CHUNK_BYTES + 1, seq * CHUNK_BYTES)
        local key = ('%s/%s/%s'):format(token, file, seq)
        TriggerLatentServerEvent('pd_clothing:dev:chunk', BYTES_PER_SECOND, token, file, seq, total, part)
        local waited = 0
        while not acked[key] do
            Wait(50)
            waited = waited + 50
            if waited >= ACK_TIMEOUT_MS then error(('server did not acknowledge %s chunk %d'):format(file, seq)) end
        end
        acked[key] = nil
    end
end

RegisterNetEvent('pd_clothing:dev:run', function(name, token, arg)
    local job = dev.jobs[name]
    if not job then
        return TriggerServerEvent('pd_clothing:dev:done', token, 0, 'unknown job ' .. tostring(name))
    end
    CreateThread(function()
        local ok, result = xpcall(job, debug.traceback, token, arg)
        if ok then
            TriggerServerEvent('pd_clothing:dev:done', token, tonumber(result) or 0, 'ok')
        else
            TriggerServerEvent('pd_clothing:dev:done', token, 0, 'error: ' .. tostring(result))
        end
    end)
end)
