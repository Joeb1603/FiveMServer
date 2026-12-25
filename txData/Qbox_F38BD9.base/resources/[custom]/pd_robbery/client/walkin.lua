-- What the clerk sees of this player as they walk in: a covered face (a mask, or a closed helmet), told to the server
-- while he can see it (server/warnings.lua runs his warning). The gun in the hand is client/player.lua's 'armed'.

local TELL_MS = 1000
local CLEAR_MS = 400           -- the server drops a report that comes sooner after the last one
local MASK, HELMET = 1, 2       -- as server/warnings.lua's KINDS
local PROP = 1                  -- eShopPedApparel: SHOP_PED_PROP
local HAS_TAG = 0x341DE7ED1D2A1BFD      -- DOES_SHOP_PED_APPAREL_HAVE_RESTRICTION_TAG

local function hasTag(hash, tag)
    local r = Citizen.InvokeNative(HAS_TAG, hash, joaat(tag), PROP, Citizen.ReturnResultAnyway())
    return r == true or r == 1
end

--- What covers this ped's face: 1 a mask, 2 a closed helmet, nil nothing. Hats, hoods and glasses don't count; a
--- helmet with its visor up doesn't either. Which masks leave the face open: shared/faces.lua.
function Rob.covered(ped)
    local faces = Rob.faces[GetEntityModel(ped)]
    if not faces then return nil end
    local mask = GetPedDrawableVariation(ped, 1)
    if mask > 0 and not faces.open[mask] then return MASK end
    local hat = GetPedPropIndex(ped, 0)
    if hat < 0 then return nil end
    if faces.helmets[hat] then return HELMET end        -- the base game's have no tags to go by
    local hash = GetHashNameForProp(ped, 0, hat, GetPedPropTextureIndex(ped, 0)) & 0xFFFFFFFF
    if hash ~= 0 and hasTag(hash, 'FULL_FACE') and not hasTag(hash, 'ALT_HELMET') then return HELMET end
    return nil
end

--- Does the clerk at this post have something to say to the player instead of hello?
local function unwelcome(post)
    return Rob.mindsMasks(post) and Rob.covered(cache.ped) ~= nil or Rob.gunInHand(cache.ped)
end
Rob.unwelcome = unwelcome
exports('unwelcome', function()
    local post = Rob.near()
    return post ~= nil and unwelcome(post)
end)

local CALM = { idle = true, wary = true, standoff = true }

CreateThread(function()
    local seeing, telling, toldAt = false, false, 0     -- they have seen the player; were told of a covered face; when
    while true do
        local post, clerk = Rob.near()
        local ped = cache.ped
        local state = post and Rob.state(post).state
        if not post or not clerk or IsEntityDead(clerk) or IsEntityDead(ped) or Rob.elsewhere() or not Rob.inMainRoom(post, ped) then
            seeing, telling = false, false
            Wait(500)
        else
            local now = GetGameTimer()
            local what = Rob.covered(ped)
            -- Seen from the front to begin with; then it is enough that nothing stands between them.
            seeing = seeing and HasEntityClearLosToEntity(clerk, ped, 17) or HasEntityClearLosToEntityInFront(clerk, ped)
            if what then
                if CALM[state] and Rob.mindsMasks(post) and seeing and now - toldAt >= TELL_MS then
                    telling, toldAt = true, now
                    TriggerServerEvent('pd_robbery:server:claim', post.id, 'masked', what)
                end
            elseif telling and now - toldAt >= CLEAR_MS or seeing and now - toldAt >= TELL_MS then
                -- A bare face: the server knows whether it means anything to them (server/memory.lua).
                telling, toldAt = false, now
                TriggerServerEvent('pd_robbery:server:claim', post.id, 'masked', 0)
            end
            Wait(250)
        end
    end
end)

exports('devCovered', function() return Rob.covered(cache.ped) or false end)
