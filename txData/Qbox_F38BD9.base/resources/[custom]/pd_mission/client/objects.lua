-- What a mission's object can take, and the ones that only mark a place (their SET_UP_FMMC_OBJ_RC; tools/heist/build.py,
-- `ghost`, `proof` and `health`). Set by the game that owns it, again by the next owner.

local function isFrag(o) return Citizen.InvokeNative(0x0C112765300C7E1E, o) end   -- GET_IS_ENTITY_A_FRAG

local setUp = {}                                           -- object -> the attempt it was set up in

local function prepare(o, d)
    if d.ghost then
        SetEntityVisible(o, d.ghost == 'seen', false)
        SetEntityCollision(o, false, false)
    end
    if d.proof then
        SetEntityInvincible(o, true)
        SetEntityProofs(o, true, true, true, true, true, true, true, true)
        if isFrag(o) then SetDisableFragDamage(o, true) end
    elseif d.health then
        SetEntityHealth(o, d.health)
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            for i, d in ipairs(M.mission.objects or {}) do
                if d.ghost or d.proof or d.health then
                    local o = M.entity('objects', i - 1)
                    if o and NetworkHasControlOfEntity(o) then
                        -- (its health once: a new owner takes it as it is)
                        if not setUp[o] and not (d.health and Entity(o).state.pdHealthSet) then
                            prepare(o, d)
                            if d.health then Entity(o).state:set('pdHealthSet', true, true) end
                        end
                        setUp[o] = true
                    elseif o then
                        setUp[o] = nil
                    end
                end
            end
        elseif next(setUp) then
            setUp = {}
        end
        Wait(500)
    end
end)
