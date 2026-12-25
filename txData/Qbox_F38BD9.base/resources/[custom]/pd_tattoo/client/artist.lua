-- The tattoo artist: his manner as Rockstar's parlour gives it (their UPDATE_TATTOO_ARTIST and
-- PROCESS_TATTOO_SHOP_DIALOGUE). He has no idle animations there; he looks at the customer and turns to
-- face them, greets you when you come near, says something when you start browsing and when a tattoo is
-- done, and goodbye when you leave the chair. His clothes for each parlour are theirs (shops.tsv).
--
-- The ped itself is pd_robbery's while that resource runs: one artist everybody sees, who can be held up,
-- shot and searched. This file then only gives him his manner, and only while he is serving (not during a
-- robbery); tasks and clothes are applied by the client simulating him, speech is each player's own.
-- Without pd_robbery every client makes its own artist here, invincible and deaf to threats.

local SPAWN_RANGE = 40.0
local VOICE = 'U_M_Y_TATTOO_01_WHITE_MINI_01'   -- their SET_AMBIENT_VOICE_NAME
local SPEECH = 'SPEECH_PARAMS_FORCE'
local GREET_RANGE = 5.0                         -- theirs: within 5 m ...
local GREET_FACING = 45.0                       -- ... and the artist facing you within 45 degrees
local FACING_TURN = 130.0                       -- he turns to face the customer when further round than this

local artist      -- { ped, shop, shared, owner } for the parlour the player is near
local nearShop
local browsing    -- the parlour being browsed, or nil
local greeted = false
local dressedPed
local nextTurn = 0

local function alive()
    return artist and DoesEntityExist(artist.ped) and not IsEntityDead(artist.ped)
end

function Tattoo.artistPed() return artist and artist.ped or nil end

local function say(context)
    if not alive() then return end
    PlayPedAmbientSpeechWithVoiceNative(artist.ped, context, VOICE, SPEECH, false)
end

--- May this client move him? Always its own artist; a shared one only while it simulates him.
local function mine()
    return artist ~= nil and (not artist.shared or (artist.owner and true or false))   -- natives answer 1 for true here
end

function Tattoo.artistSay(shop, context)
    if artist and artist.shop == shop then say(context) end
end

--- Their browse lines: a remark when browsing starts (300-600 ms in), goodbye when it ends.
function Tattoo.artistBrowsing(shop)
    local was = browsing
    browsing = shop
    if shop then
        SetTimeout(math.random(300, 600), function()
            if browsing == shop then say(math.random(2) == 1 and 'SHOP_BANTER' or 'SHOP_BROWSE_TATTOO_MENU') end
        end)
    elseif was then
        SetTimeout(math.random(0, 100), function()
            say('SHOP_GOODBYE')
            if artist and artist.shared then exports.pd_robbery:clerkText(artist.ped, 'bye') end
        end)
        SetTimeout(math.random(5000, 10000), function() greeted = false end)  -- theirs re-arms after 5-10 s
        if alive() and mine() then TaskClearLookAt(artist.ped) end
    end
end

--- A tattoo was done.
function Tattoo.artistApplied()
    say(math.random(2) == 1 and 'SHOP_SELL' or 'SHOP_TATTOO_APPLIED')
end

local function dress(ped, shop)
    if dressedPed == ped then return end
    dressedPed = ped
    for _, c in ipairs(shop.artist.outfit) do SetPedComponentVariation(ped, c[1], c[2], c[3], 0) end
end

local function spawn(shop)
    local model = joaat(shop.artist.model)
    RequestModel(model)
    local deadline = GetGameTimer() + 8000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(50) end
    if not HasModelLoaded(model) or nearShop ~= shop then return end
    local p = shop.artist.pos
    local ped = CreatePed(4, model, p.x, p.y, p.z, p.w, false, false)
    SetModelAsNoLongerNeeded(model)
    if not DoesEntityExist(ped) then return end
    SetEntityAsMissionEntity(ped, true, true)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedCanBeTargetted(ped, false)
    SetPedDiesWhenInjured(ped, false)
    SetPedKeepTask(ped, true)
    SetEntityCoordsNoOffset(ped, p.x, p.y, p.z + 1.0, false, false, false)
    SetEntityHeading(ped, p.w)
    FreezeEntityPosition(ped, true)
    artist = { ped = ped, shop = shop }
    dressedPed = nil
end

local function despawn()
    if artist and not artist.shared and DoesEntityExist(artist.ped) then DeleteEntity(artist.ped) end
    artist = nil
end

local function robberyRuns()
    return GetResourceState('pd_robbery') == 'started'
end

--- With pd_robbery running, the artist is its ped: take him on while he is serving, let go otherwise.
local function followShared()
    if not nearShop or not robberyRuns() then
        if artist and artist.shared then artist = nil end
        return
    end
    if artist and not artist.shared then despawn() end    -- our own stand-in makes way
    local at = nearShop.artist.pos
    local ped, serving, owner = exports.pd_robbery:clerkAt(vec3(at.x, at.y, at.z + 1.0), 3.0)
    if not ped or not serving then
        artist = nil
        return
    end
    if not artist or artist.ped ~= ped then
        artist = { ped = ped, shop = nearShop, shared = true }
        dressedPed = nil
    end
    artist.owner = owner
end

for _, shop in ipairs(Tattoo.shops) do
    local point = lib.points.new({ coords = shop.artist.pos.xyz, distance = SPAWN_RANGE, shop = shop })
    function point:onEnter()
        local s = self.shop
        nearShop = s
        greeted = false
        CreateThread(function()
            despawn()
            if not robberyRuns() then spawn(s) end
        end)
    end
    function point:onExit()
        if nearShop == self.shop then nearShop = nil end
        if artist and artist.shop == self.shop then despawn() end
    end
end

-- What he does, a few times a second.
CreateThread(function()
    while true do
        Wait(250)
        followShared()
        if alive() then
            local ped, player = artist.ped, cache.ped
            if mine() then dress(ped, artist.shop) end
            local near = #(GetEntityCoords(ped) - GetEntityCoords(player)) < GREET_RANGE
            if not greeted and near and not browsing and IsPedFacingPed(ped, player, GREET_FACING + 0.0) then
                greeted = true
                -- a mask, or a gun out: pd_robbery's warning instead of a greeting
                if not (artist.shared and exports.pd_robbery:unwelcome()) then
                    local cops = GetPlayerWantedLevel(PlayerId()) > 0
                    say(cops and 'SHOP_NO_COPS' or 'SHOP_GREET')
                    if artist.shared then exports.pd_robbery:clerkText(ped, cops and 'noCops' or 'greet') end
                end
            end
            -- He keeps his eyes on the customer and turns to face them (theirs: within 130 degrees).
            if browsing == artist.shop and mine() then
                if not IsPedHeadtrackingPed(ped, player) then TaskLookAtEntity(ped, player, -1, 2048, 3) end
                if not IsPedFacingPed(ped, player, FACING_TURN) and GetGameTimer() >= nextTurn then
                    nextTurn = GetGameTimer() + 1500
                    if not artist.shared then FreezeEntityPosition(ped, false) end
                    TaskTurnPedToFaceEntity(ped, player, 1500)
                end
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then despawn() end
end)

exports('devArtist', function()
    if not alive() then return false end
    return { shop = artist.shop.id, shared = artist.shared == true, mine = mine(), coords = GetEntityCoords(artist.ped),
             heading = GetEntityHeading(artist.ped), greeted = greeted, speaking = IsAnySpeechPlaying(artist.ped) }
end)
