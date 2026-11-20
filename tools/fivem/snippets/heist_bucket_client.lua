-- M0 (heists), client side, run while in a heist bucket (heist_bucket_probe.lua STEP='in').
-- MODE='pop'     count the ambient peds and vehicles this client has (population per bucket).
-- MODE='wanted'  give 3 stars (with damage proofs on, so the police can't kill the player), wait WAIT seconds
--                (default 25), then report the wanted level and the police peds and vehicles within 200 m.
-- MODE='clear'   clear the wanted level and the proofs.
local mode = MODE or 'pop'
MODE = nil
local me, ped = PlayerId(), PlayerPedId()
local pos = GetEntityCoords(ped)

local function pop()
    local peds, amb, cops, vehs, ambVeh, copVeh = 0, 0, 0, 0, 0, 0
    for _, p in ipairs(GetGamePool('CPed')) do
        if p ~= ped and not IsPedAPlayer(p) then
            peds = peds + 1
            local pt = GetEntityPopulationType(p)
            if pt == 4 or pt == 5 then amb = amb + 1 end -- POPTYPE_RANDOM_PATROL / RANDOM_SCENARIO / AMBIENT
            local ty = GetPedType(p)
            if (ty == 6 or ty == 27 or ty == 29) and #(GetEntityCoords(p) - pos) < 200.0 then cops = cops + 1 end
        end
    end
    for _, v in ipairs(GetGamePool('CVehicle')) do
        vehs = vehs + 1
        local pt = GetEntityPopulationType(v)
        if pt == 2 or pt == 3 or pt == 4 or pt == 5 then ambVeh = ambVeh + 1 end
        if GetVehicleClass(v) == 18 and #(GetEntityCoords(v) - pos) < 200.0 then copVeh = copVeh + 1 end
    end
    return { peds = peds, ambientPeds = amb, copsNear = cops, vehicles = vehs, ambientVehicles = ambVeh, copVehiclesNear = copVeh,
             bucketBag = LocalPlayer.state.instance }
end

if mode == 'pop' then
    return pop()
elseif mode == 'wanted' then
    SetEntityProofs(ped, true, true, true, true, true, true, true, true)
    SetPlayerWantedLevel(me, 3, false)
    SetPlayerWantedLevelNow(me, false)
    Wait((WAIT or 25) * 1000)
    WAIT = nil
    local r = pop()
    r.wanted = GetPlayerWantedLevel(me)
    return r
elseif mode == 'clear' then
    ClearPlayerWantedLevel(me)
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    return { wanted = GetPlayerWantedLevel(me) }
end
return 'unknown MODE'
