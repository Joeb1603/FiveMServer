-- The Mechanic and Mors Mutual on the phone (AM_CONTACT_REQUESTS.sc), answering pd_phone's calls:
--   * who is in the phone book (their character sheets: CELL_E_MP0 / CELL_MP_345 / alpha 1343 for the
--     Mechanic, CELL_E_275 / CELL_MP_348 / 1370 for Mors Mutual), sent to pd_phone;
--   * the Mechanic (voice 3 "MECHANIC", text block CT_AUD): his opening line by their checks (MPCT_MCGEN2
--     no garage, MPCT_NoVeh nothing to bring, MPCT_11 nowhere he can drop it, else MPCT_10), then their
--     menus while the call goes on: the garages ("MPCT_MECHH"), a garage's cars ("MPCT_PERVEH1"; destroyed /
--     impounded ones say so), a refusal as their description (BB_PVUNA<n>); a car he'll bring: MPCT_MCcon,
--     the call ends, and 5 s later the car is parked on a road 25-100 m away (their spawn search, ours: the
--     nearest road nodes) as your personal vehicle. Hanging up on the menu: MPCT_MChang;
--   * Mors Mutual (voice 1 "MorsMutual"): MPCT_INS0, then their claim menus ("MPCT_INSH": the garages with
--     something to claim, then the cars, "$n" or "No cost", "Claim All" with more than one); not enough
--     money: MPCT_INSmon and their description; a claim: MPCT_MoGen1, their help (CUST_GAR_VEH_L8 at Mors
--     Mutual, CUST_GAR_VEH_L7 in the garage), the call ends.
-- A destroyed personal vehicle is reported here too (who destroyed it decides who pays the premium).

local CONTACTS = {
    mechanic = { label = 'CELL_E_MP0', picture = 'CELL_MP_345', alpha = 1343, speaker = 3, voice = 'MECHANIC' },
    mors = { label = 'CELL_E_275', picture = 'CELL_MP_348', alpha = 1370, speaker = 1, voice = 'MorsMutual' },
}
local BLOCK = 'CT_AUD'
local NO_KEYS = { noKeys = true }   -- their menu hides its help keys while the phone is up
local MIN_RANGE, MAX_RANGE = 25.0, 100.0          -- VD_VEHICLE_MIN / MAX_SPAWN_RANGE
local MIN_NODE_RANGE = 50.0                        -- VD_MIN_NODE_RANGE: a road this close for a drop
local MORS_SPOTS = { vector3(-145.7451, -1167.9371, 24.2819), vector3(-234.9622, -1171.1130, 21.8657) }

-- ---- the phone book ------------------------------------------------------------------------------------

local function sendContacts()
    if not LocalPlayer.state.isLoggedIn or GetResourceState('pd_phone') ~= 'started' then return end
    local book = lib.callback.await('pd_property:contacts', false) or {}
    for id, sheet in pairs(CONTACTS) do
        if book[id] then
            TriggerEvent('pd_phone:client:addContact', id, sheet)
        else
            TriggerEvent('pd_phone:client:removeContact', id)
        end
    end
end
Prop.sendContacts = function() CreateThread(sendContacts) end

AddEventHandler('pd_phone:client:contactsWanted', Prop.sendContacts)
RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function() SetTimeout(2000, Prop.sendContacts) end)
AddStateBagChangeHandler('pdOwned', ('player:%s'):format(GetPlayerServerId(PlayerId())), function()
    SetTimeout(500, Prop.sendContacts)
end)
RegisterNetEvent('pd_property:client:contactsChanged', function() Prop.sendContacts() end)    -- a car was insured
CreateThread(function() Wait(1000) sendContacts() end)

-- ---- the call ------------------------------------------------------------------------------------------

local active        -- { id, contact, started = { [root] = fn }, said = { [root] = fn } }

--- A line of the contact's. `onStart` runs as it starts playing (their menus come up then: their contact
--- requests show the menu once the conversation is CONV_STATE_PLAYING, while the line goes on), `after` once
--- it has been said. A line that can't play runs both.
local function say(root, after, onStart)
    if not active then return end
    active.said[root] = after
    active.started[root] = onStart
    local c = CONTACTS[active.contact]
    TriggerEvent('pd_phone:client:callSay', active.id, { block = BLOCK, root = root, speaker = c.speaker, voice = c.voice })
end

local function run(list, root)
    local fn = list[root]
    list[root] = nil
    if fn then fn(root) end
end

local function endCall(root)
    if not active then return end       -- it ended meanwhile
    local id = active.id
    Menu.close()
    TriggerEvent('pd_phone:client:callHold', id, false)
    if root then
        say(root, function() TriggerEvent('pd_phone:client:callEnd', id) end)
    else
        TriggerEvent('pd_phone:client:callEnd', id)
    end
end

local function hold(on) if active then TriggerEvent('pd_phone:client:callHold', active.id, on) end end

AddEventHandler('pd_phone:client:callSpeaking', function(id, root)
    if active and active.id == id then run(active.started, root) end
end)

AddEventHandler('pd_phone:client:callSaid', function(id, root)
    if active and active.id == id then
        run(active.started, root)   -- it never started (no audio): its menu still comes up
        if active and active.id == id then run(active.said, root) end
    end
end)

AddEventHandler('pd_phone:client:callEnded', function(id)
    if active and active.id == id then
        Menu.close()
        active = nil
    end
end)

local function carName(hash)
    local label = GetDisplayNameFromVehicleModel(hash or 0)
    local text = GetLabelText(label)
    return text ~= 'NULL' and text or label
end

-- ---- the Mechanic --------------------------------------------------------------------------------------

--- Their IS_POSITION_CLOSE_TO_VEHICLE_NODE_FOR_VEHICLE_DROP (and not inside a property).
local function canDropHere()
    if LocalPlayer.state.pdProperty then return false end
    local p = GetEntityCoords(PlayerPedId())
    local ok, node = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)
    return ok and #(node - p) <= MIN_NODE_RANGE
end

--- A road spot 25-100 m away that the player can't see being filled (ours, after their spawn search).
local function dropSpot()
    local p = GetEntityCoords(PlayerPedId())
    for n = 1, 60 do
        local ok, node, heading = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, n, 1, 3.0, 0)
        if ok then
            local d = #(node - p)
            if d >= MIN_RANGE and d <= MAX_RANGE and not IsAnyVehicleNearPoint(node.x, node.y, node.z, 3.0)
                and not IsSphereVisible(node.x, node.y, node.z, 2.0) then
                return node, heading
            end
        end
    end
    for n = 1, 60 do  -- nothing out of sight: the nearest free one in range
        local ok, node, heading = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, n, 1, 3.0, 0)
        local d = ok and #(node - p) or 0
        if ok and d >= MIN_RANGE and d <= MAX_RANGE and not IsAnyVehicleNearPoint(node.x, node.y, node.z, 3.0) then
            return node, heading
        end
    end
end

local function deliver(delay)
    CreateThread(function()
        Wait(delay or 5000)
        local spot, heading = dropSpot()
        if not spot then
            BeginTextCommandDisplayHelp('VD_FAIL4')
            EndTextCommandDisplayHelp(0, false, true, -1)
            TriggerServerEvent('pd_property:server:mechanicFailed')     -- he can be asked again
            return
        end
        local net = lib.callback.await('pd_property:mechanicDeliver', false, { x = spot.x, y = spot.y, z = spot.z }, heading)
        if net then Delivery.start(net) end   -- ours: the mechanic drives it over and leaves in a cab
    end)
end

local function vehicleMenu(g, gIndex, garageMenu)
    local rows, cars = {}, {}
    for _, car in ipairs(g.cars) do
        local label = ({ des = 'MPCT_PVNAMEDES1', imp = 'MPCT_PVNAMEIMP1' })[car.status] or 'MPCT_PVNAME1'
        rows[#rows + 1] = { text = Prop.text(label, carName(car.hash)) }
        cars[#cars + 1] = car
    end
    local handlers
    handlers = {
        select = function(i)
            local car, call = cars[i], active
            local r = lib.callback.await('pd_property:mechanicRequest', false, car.id)
            if r and r.ok then
                if active == call then endCall('MPCT_MCcon') end
                deliver(r.delay)           -- agreed, whatever became of the call
                return
            end
            if not call or active ~= call then return end     -- the call ended while asking
            local reason = r and r.reason or 1
            if reason == 8 then say('MPCT_MCGEN2') end
            rows[i].desc = GetLabelText(('BB_PVUNA%d'):format(reason))
            Menu.open('mechanic1', GetLabelText('MPCT_PERVEH1'), rows, handlers, i, NO_KEYS)
        end,
        back = function() garageMenu(gIndex) end,
    }
    Menu.open('mechanic1', GetLabelText('MPCT_PERVEH1'), rows, handlers, 1, NO_KEYS)
end

local function mechanic()
    local garages = lib.callback.await('pd_property:mechanicGarages', false) or {}
    if not active then return end   -- hung up while asking
    local root, available = 'MPCT_10', true
    local anyOk = false
    for _, g in ipairs(garages) do if g.ok then anyOk = true end end
    if #garages == 0 then root, available = 'MPCT_MCGEN2', false
    elseif not anyOk then root, available = 'MPCT_NoVeh', false
    elseif not canDropHere() then root, available = 'MPCT_11', false end
    if not available then say(root, function() endCall() end) return end
    say(root, nil, function()
        hold(true)   -- their menu owns the keys from here
        local function garageMenu(index)
            local rows = {}
            for i, g in ipairs(garages) do
                rows[i] = { text = GetLabelText(Prop.nameLabel(g.property) .. 'S') ~= 'NULL'
                    and GetLabelText(Prop.nameLabel(g.property) .. 'S') or GetLabelText(Prop.nameLabel(g.property)),
                    enabled = g.ok }
            end
            Menu.open('mechanic0', GetLabelText('MPCT_MECHH'), rows, {
                select = function(i)
                    if garages[i].ok then vehicleMenu(garages[i], i, garageMenu) end
                end,
                back = function() endCall('MPCT_MChang') end,
            }, index, NO_KEYS)
        end
        garageMenu(1)
    end)
end

-- ---- Mors Mutual -----------------------------------------------------------------------------------------

local function morsSpot()
    for _, m in ipairs(MORS_SPOTS) do
        local ok, node, heading = GetClosestVehicleNodeWithHeading(m.x, m.y, m.z, 1, 3.0, 0)
        if ok and #(node - m) <= 50.0 and not IsAnyVehicleNearPoint(node.x, node.y, node.z, 3.0) then
            return { x = node.x, y = node.y, z = node.z, h = heading }
        end
    end
    return { x = MORS_SPOTS[1].x, y = MORS_SPOTS[1].y, z = MORS_SPOTS[1].z, h = 0.0 }
end

local function claim(id, rows, index, reopen)
    local call = active
    local r = lib.callback.await('pd_property:morsClaim', false, id, morsSpot())
    if r and r.ok then
        if active == call then Menu.close() end
        BeginTextCommandDisplayHelp(r.where == 'mors' and 'CUST_GAR_VEH_L8' or 'CUST_GAR_VEH_L7')
        EndTextCommandDisplayHelp(0, false, true, -1)
        if active == call then endCall('MPCT_MoGen1') end
        return
    end
    if not call or active ~= call then return end     -- the call ended while asking
    if r and r.reason == 'NO_MONEY' then
        say('MPCT_INSmon')
        rows[index].desc = GetLabelText('BB_NOBANK')
        reopen(index)
    end
end

local function mors()
    local garages = lib.callback.await('pd_property:morsClaims', false) or {}
    if not active then return end   -- hung up while asking
    if #garages == 0 then say('MPCT_INS0', function() endCall() end) return end
    say('MPCT_INS0', nil, function()
        hold(true)
        local garageMenu
        local function carMenu(g, gIndex)
            local rows, ids = {}, {}
            for _, car in ipairs(g.cars) do
                rows[#rows + 1] = { text = Prop.text('MPCT_INSVEH1', carName(car.hash)),
                    right = car.cost > 0 and Prop.text('MPCT_INSCOST', car.cost) or GetLabelText('MPCT_NOCOST') }
                ids[#ids + 1] = car.id
            end
            if #g.cars > 1 then
                local total = 0
                for _, car in ipairs(g.cars) do total = total + car.cost end
                rows[#rows + 1] = { text = GetLabelText('MPCT_INSALL'),
                    right = total > 0 and Prop.text('MPCT_INSCOST', total) or GetLabelText('MPCT_NOCOST') }
                local every = {}
                for _, car in ipairs(g.cars) do every[#every + 1] = car.id end
                ids[#ids + 1] = every
            end
            local function open(index)
                Menu.open('mors1', GetLabelText('MPCT_INSH'), rows, {
                    select = function(i) claim(ids[i], rows, i, open) end,
                    back = function() garageMenu(gIndex) end,
                }, index, NO_KEYS)
            end
            open(1)
        end
        garageMenu = function(index)
            local rows = {}
            for i, g in ipairs(garages) do
                local short = g.property and GetLabelText(Prop.nameLabel(g.property) .. 'S') or 'Vehicle Storage'
                rows[i] = { text = short ~= 'NULL' and short or GetLabelText(Prop.nameLabel(g.property)) }
            end
            Menu.open('mors0', GetLabelText('MPCT_INSH'), rows, {
                select = function(i) carMenu(garages[i], i) end,
                back = function() endCall() end,
            }, index, NO_KEYS)
        end
        garageMenu(1)
    end)
end

AddEventHandler('pd_phone:client:callConnected', function(contact, id)
    if not CONTACTS[contact] then return end
    active = { id = id, contact = contact, started = {}, said = {} }
    CreateThread(function()
        if contact == 'mechanic' then mechanic() else mors() end
    end)
end)

-- ---- a destroyed personal vehicle ---------------------------------------------------------------------

local lastHit = {}   -- vehicle -> the entity that last damaged it

--- The player who destroyed a vehicle (themself, or a car they were driving): their server id, or 0.
local function killerOf(veh)
    local by = lastHit[veh] or 0
    if by ~= 0 and DoesEntityExist(by) and IsEntityAVehicle(by) then by = GetPedInVehicleSeat(by, -1) end
    if by == 0 or not DoesEntityExist(by) or not IsEntityAPed(by) or not IsPedAPlayer(by) then return 0 end
    return GetPlayerServerId(NetworkGetPlayerIndexFromPed(by))
end

AddEventHandler('gameEventTriggered', function(name, args)
    if name ~= 'CEventNetworkEntityDamage' then return end
    local victim, attacker = args[1], args[2]
    if victim and victim ~= 0 and IsEntityAVehicle(victim) and Entity(victim).state.pdPV then
        lastHit[victim] = attacker
    end
end)

local function myCitizenid()
    local data = QBX and QBX.PlayerData or (exports.qbx_core.GetPlayerData and exports.qbx_core:GetPlayerData())
    return data and data.citizenid
end

CreateThread(function()
    local reported = {}
    while true do
        local cid = myCitizenid()
        if cid then
            for _, veh in ipairs(GetGamePool('CVehicle')) do
                -- Anyone's that this game controls: its owner may be too far away to have it.
                local owner = Entity(veh).state.pdPV
                if owner and not reported[veh] and IsEntityDead(veh) and (owner == cid or NetworkHasControlOfEntity(veh)) then
                    reported[veh] = true
                    -- Their rule: you pay when you destroyed it yourself (you, or a car you were driving).
                    TriggerServerEvent('pd_property:server:pvDestroyed', VehToNet(veh), killerOf(veh))
                end
            end
            -- Handles are used again for new cars.
            for veh in pairs(reported) do if not DoesEntityExist(veh) then reported[veh] = nil end end
            for veh in pairs(lastHit) do if not DoesEntityExist(veh) then lastHit[veh] = nil end end
        end
        Wait(500)
    end
end)

-- The car a delivery or a claim made: dressed in its saved look by whoever has it first (pdDmgBy is -1 until it is
-- done; the server then takes pdDress off).
local dressed = {}
CreateThread(function()
    while true do
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            local d = Entity(veh).state.pdDress
            if d and dressed[veh] ~= d.id and Entity(veh).state.pdDmgBy == -1 and NetworkHasControlOfEntity(veh) then
                dressed[veh] = d.id
                -- Hidden until its damage is back on (client/damage.lua; about a second).
                SetEntityVisible(veh, false, false)
                CreateThread(function()
                    Damage.dress(veh, d.props)
                    SetVehicleOnGroundProperly(veh)
                    Damage.apply(veh, d.props)
                    if DoesEntityExist(veh) then SetEntityVisible(veh, true, false) end
                    -- Control moved on in the middle of it: again if it comes back.
                    if DoesEntityExist(veh) and Entity(veh).state.pdDmgBy == -1 then dressed[veh] = nil end
                end)
            end
        end
        for veh in pairs(dressed) do if not DoesEntityExist(veh) then dressed[veh] = nil end end
        Wait(500)
    end
end)

-- Stopping mid-call: the call ends with us (pd_phone would wait on a menu that is gone).
AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and active then TriggerEvent('pd_phone:client:callEnd', active.id) end
end)
