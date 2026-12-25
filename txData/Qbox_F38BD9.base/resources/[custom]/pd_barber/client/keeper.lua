-- The barber (the shop keeper): her look and manner as Rockstar's barber gives it (hairdo_shop_core.sch:
-- the per-shop outfit block, PROCESS_HAIRDO_SHOP_DIALOGUE). She greets you 300-600 ms after you come within
-- 5.5 m (again once you have been 30 m away), asks what you want when you sit down (SHOP_HAIR_WHAT_WANT),
-- talks while cutting (SHOP_CUTTING_HAIR) and says goodbye. Her chair animations are client/chair.lua's.
--
-- The ped itself is pd_robbery's while that resource runs: one barber everybody sees, who can be held up,
-- shot and searched. This file then only gives her her manner while she is serving; clothes are applied by
-- the client simulating her, speech is each player's own. Without pd_robbery (or without a post at this
-- shop) every client makes its own barber here, invincible and deaf to threats.

local SPAWN_RANGE = 40.0
local SPEECH = 'SPEECH_PARAMS_FORCE'
local GREET_RANGE = 5.5            -- theirs
local REARM_RANGE = 30.0           -- theirs: greet again after going this far from the shop

local keeper     -- { ped, shop, shared, owner } for the shop the player is near
local nearShop
local greeted = false
local dressedPed

local function alive()
    return keeper and DoesEntityExist(keeper.ped) and not IsEntityDead(keeper.ped)
end

function Barber.keeperPed() return alive() and keeper.ped or nil end
function Barber.keeperShared() return keeper ~= nil and keeper.shared == true end

local function say(context)
    if not alive() then return end
    PlayPedAmbientSpeechNative(keeper.ped, context, SPEECH)
end
Barber.keeperSay = function(shop, context)
    if keeper and keeper.shop == shop then say(context) end
end

--- May this client animate her? Always its own barber; a shared one only while it simulates her.
function Barber.keeperMine()
    return keeper ~= nil and (not keeper.shared or NetworkHasControlOfEntity(keeper.ped) == 1 or NetworkHasControlOfEntity(keeper.ped) == true)
end

local function dress(ped, shop)
    if dressedPed == ped then return end
    dressedPed = ped
    if #shop.keeper.outfit == 0 then
        SetPedDefaultComponentVariation(ped)    -- the salon's: their SET_PED_DEFAULT_COMPONENT_VARIATION
    else
        for _, c in ipairs(shop.keeper.outfit) do SetPedComponentVariation(ped, c[1], c[2], c[3], 0) end
    end
end

local spawning = false      -- one at a time: the point and the loop below both ask for her while the model loads

local function spawn(shop)
    if spawning then return end
    spawning = true
    local model = joaat(shop.keeper.model)
    RequestModel(model)
    local deadline = GetGameTimer() + 8000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(50) end
    spawning = false
    if not HasModelLoaded(model) or nearShop ~= shop or keeper then return end
    local p = shop.keeper.pos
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
    SetEntityHeading(ped, p.w)
    keeper = { ped = ped, shop = shop }
    dressedPed = nil
end

local function despawn()
    if keeper and not keeper.shared and DoesEntityExist(keeper.ped) then DeleteEntity(keeper.ped) end
    keeper = nil
end

--- pd_robbery's clerk at this shop, if it has one: (ped, serving, owner) or nil.
local function sharedClerk(shop)
    if GetResourceState('pd_robbery') ~= 'started' then return nil end
    local at = shop.keeper.pos
    return exports.pd_robbery:clerkAt(vec3(at.x, at.y, at.z + 1.0), 3.0)
end

local function hasPost(shop)
    if GetResourceState('pd_robbery') ~= 'started' then return false end
    local at = shop.keeper.pos
    return exports.pd_robbery:hasPostAt(vec3(at.x, at.y, at.z + 1.0), 4.0) and true or false
end

--- With pd_robbery running and a post here, the barber is its ped: take her on while she is serving.
local function follow()
    if not nearShop then return end
    if hasPost(nearShop) then
        if keeper and not keeper.shared then despawn() end    -- our own stand-in makes way
        local ped, serving, owner = sharedClerk(nearShop)
        if not ped or not serving then
            keeper = nil
            return
        end
        if not keeper or keeper.ped ~= ped then
            keeper = { ped = ped, shop = nearShop, shared = true }
            dressedPed = nil
        end
        keeper.owner = owner
    elseif not keeper or keeper.shared then
        keeper = nil
        spawn(nearShop)
    end
end

for _, shop in ipairs(Barber.shops) do
    local point = lib.points.new({ coords = shop.keeper.pos.xyz, distance = SPAWN_RANGE, shop = shop })
    function point:onEnter()
        nearShop = self.shop
        greeted = false
        CreateThread(function()
            despawn()
            follow()
        end)
    end
    function point:onExit()
        if nearShop == self.shop then nearShop = nil end
        if keeper and keeper.shop == self.shop then despawn() end
    end
end

-- Her manner, a few times a second.
CreateThread(function()
    local greetAt
    while true do
        Wait(250)
        if nearShop then follow() end
        if alive() then
            local ped, player = keeper.ped, cache.ped
            if Barber.keeperMine() and not keeper.shared then dress(ped, keeper.shop) end
            if keeper.shared and keeper.owner then dress(ped, keeper.shop) end
            local distance = #(GetEntityCoords(ped) - GetEntityCoords(player))
            if distance > REARM_RANGE then greeted, greetAt = false, nil end
            if not greeted and distance < GREET_RANGE and not Barber.inSession() then
                greetAt = greetAt or GetGameTimer() + math.random(300, 600)
                if GetGameTimer() >= greetAt then
                    greeted, greetAt = true, nil
                    -- a mask, or a gun out: pd_robbery's warning instead of a greeting
                    if not (keeper.shared and exports.pd_robbery:unwelcome()) then
                        local cops = GetPlayerWantedLevel(PlayerId()) > 0
                        say(cops and 'SHOP_NO_COPS' or 'SHOP_GREET')
                        if keeper.shared then exports.pd_robbery:clerkText(ped, cops and 'noCops' or 'greet') end
                    end
                end
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then despawn() end
end)

exports('devKeeper', function()
    if not alive() then return false end
    return { shop = keeper.shop.id, shared = keeper.shared == true, mine = Barber.keeperMine(), coords = GetEntityCoords(keeper.ped),
             heading = GetEntityHeading(keeper.ped), greeted = greeted, speaking = IsAnySpeechPlaying(keeper.ped) }
end)
