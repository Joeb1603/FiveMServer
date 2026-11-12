-- pd_devbridge client (DEV ONLY): runs Lua the server forwards from the console and sends the result back.
-- The server only registers devexec when the pd_devbridge convar is true, so this handler never fires otherwise.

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

RegisterNetEvent('pd_devbridge:exec', function(reqId, code)
    local fn, err = compile(code)
    if not fn then
        return TriggerServerEvent('pd_devbridge:result', reqId, { ok = false, error = 'compile: ' .. tostring(err) })
    end
    -- net event handlers run in a coroutine, so snippets may Wait()
    local results = table.pack(xpcall(fn, debug.traceback))
    if not results[1] then
        return TriggerServerEvent('pd_devbridge:result', reqId, { ok = false, error = tostring(results[2]) })
    end
    local values = {}
    for i = 2, results.n do values[#values + 1] = results[i] == nil and "nil" or pack(results[i]) end
    TriggerServerEvent('pd_devbridge:result', reqId, { ok = true, values = values })
end)
