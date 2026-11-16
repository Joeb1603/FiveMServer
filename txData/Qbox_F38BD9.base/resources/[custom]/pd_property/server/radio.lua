-- The apartment and garage radio's shared state (net_MP_Radio.sch's server side), per instance:
--   * the apartment and the garage each have their own on / off and station (their eStage / eGarageStage,
--     iCurrentStationID / iCurrentGarageStationID); the high-end towers' heist-room radio has its own on / off
--     and plays the apartment's station (their eHeistStage);
--   * a member using a radio unit (one player per unit, their RADIO_ENUM_1 + unit activity) sends their inputs
--     (SERVER_MAINTAIN_CURRENT_MP_RADIO_STATION: next / previous station, power), sent to every member as
--     pd_property:client:radio;
--   * kept as the owner left it (their MAINTAIN_RADIO_SAVE_GAME: the apartment's and the garage's on / off and
--     station; the heist radio isn't saved), and started from it (GET_STARTING_RADIO_STATION, SHOULD_RADIO_START_ON).
-- Stations are the game's own list by index (GET_RADIO_STATION_NAME); the client says how many it has
-- unlocked (GET_NUM_UNLOCKED_RADIO_STATIONS), which only the game knows.

local MAX_STATIONS = 100

local function radioOf(inst)
    if inst.radio then return inst.radio end
    local radio = { house = { on = false, station = 0 }, garage = { on = false, station = 0 }, heist = { on = false }, users = {} }
    local row = MySQL.single.await('SELECT radio_state FROM pd_property_owned WHERE citizenid = ? AND slot = ?', { inst.owner, inst.slot })
    local ok, saved = pcall(json.decode, row and row.radio_state or 'null')
    if ok and type(saved) == 'table' then
        for _, part in ipairs({ 'house', 'garage' }) do
            local s = saved[part]
            if type(s) == 'table' then
                radio[part].on = s.on == true
                local station = math.tointeger(tonumber(s.station) or 0)
                if station and station >= 0 and station < MAX_STATIONS then radio[part].station = station end
            end
        end
    end
    inst.radio = radio
    return radio
end

local function public(radio)
    return { house = radio.house, garage = radio.garage, heist = radio.heist, users = radio.users }
end

local function broadcast(inst)
    local radio = radioOf(inst)
    for member in pairs(inst.members) do
        TriggerClientEvent('pd_property:client:radio', member, inst.key, public(radio))
    end
end

local function save(inst)
    local r = inst.radio
    MySQL.update('UPDATE pd_property_owned SET radio_state = ? WHERE citizenid = ? AND slot = ?', {
        json.encode({ house = { on = r.house.on, station = r.house.station }, garage = { on = r.garage.on, station = r.garage.station } }),
        inst.owner, inst.slot })
end

lib.callback.register('pd_property:radioState', function(src)
    local inst = Instances.of(src)
    if not inst or not inst.members[src] then return nil end
    return { key = inst.key, radio = public(radioOf(inst)) }
end)

--- REQUEST_PROPERTY_ACTIVITY(RADIO_ENUM_1 + unit): one player per unit, in the part they are in.
lib.callback.register('pd_property:radioUse', function(src, unit)
    local inst = Instances.of(src)
    unit = math.tointeger(tonumber(unit))
    if not inst or not inst.members[src] or not unit or unit < 0 or unit > 8 then return false end
    local radio = radioOf(inst)
    local key = ('%s:%d'):format(inst.members[src], unit)
    local holder = radio.users[key]
    if holder and holder ~= src and inst.members[holder] then return false end
    for k, who in pairs(radio.users) do if who == src then radio.users[k] = nil end end
    radio.users[key] = src
    broadcast(inst)
    return true
end)

local function release(inst, src)
    local radio = inst.radio
    if not radio then return end
    local changed = false
    for k, who in pairs(radio.users) do
        local part = k:match('^(%a+):')
        if who == src or inst.members[who] ~= part then radio.users[k] = nil changed = true end
    end
    if changed then broadcast(inst) end
end

RegisterNetEvent('pd_property:server:radioStop', function()
    local inst = Instances.of(source)
    if inst then release(inst, source) end
end)

local lastInput = {}
RegisterNetEvent('pd_property:server:radioInput', function(what, heist, count)
    local src = source
    local inst = Instances.of(src)
    if not inst or not inst.members[src] then return end
    local radio = radioOf(inst)
    local part = inst.members[src]
    local using = false
    for k, who in pairs(radio.users) do
        if who == src and k:match('^(%a+):') == part then using = true end
    end
    if not using or (lastInput[src] or 0) > GetGameTimer() then return end
    lastInput[src] = GetGameTimer() + 150
    heist = heist == true and part == 'house'
    local state = radio[part]
    count = math.tointeger(tonumber(count) or 0) or 0
    if what == 'power' then
        if heist then radio.heist.on = not radio.heist.on else state.on = not state.on end
    elseif (what == 'next' or what == 'prev') and count > 0 and count <= MAX_STATIONS
        and (state.on or (heist and radio.heist.on)) then
        -- SWITCH_TO_NEXT / PREVIOUS_MP_RADIO_STATION: round the unlocked stations
        state.station = (state.station + (what == 'next' and 1 or -1)) % count
    else
        return
    end
    broadcast(inst)
    save(inst)
end)
AddEventHandler('playerDropped', function() lastInput[source] = nil end)

--- Members come and go (or move between the apartment and the garage): their radio units are free again.
local previous = Activities.membersChanged
function Activities.membersChanged(inst)
    previous(inst)
    if inst.radio then release(inst, -1) end
end
