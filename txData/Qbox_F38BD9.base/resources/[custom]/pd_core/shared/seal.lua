-- Included by a resource's server_scripts after ox_lib (`'@pd_core/shared/seal.lua'`) and before its own files.
-- `PDSeal{ ['res:callback'] = { refusal... } }` makes each of those ox_lib callbacks answer with its refusal for a
-- player on a heist run, without running: a heist is sealed off from the real world (pd_core/shared/run.lua,
-- tools/heist/PLAN.md M3), so nothing done on a run may buy, sell, save or enter anything of the real world.
-- The refusal is what that callback already answers when it says no, so its client handles it as one.
-- It must run before the callbacks are registered: it wraps lib.callback.register for this resource.

function PDSeal(refusals)
    local register = lib.callback.register
    lib.callback.register = function(name, cb, ...)     -- luacheck: ignore 122 (ox_lib's own table, this resource's copy)
        local no = refusals[name]
        if no and type(cb) == 'function' then
            local inner = cb
            cb = function(src, ...)
                if src and Player(src).state.pdMission then return table.unpack(no) end
                return inner(src, ...)
            end
        end
        return register(name, cb, ...)
    end
end
