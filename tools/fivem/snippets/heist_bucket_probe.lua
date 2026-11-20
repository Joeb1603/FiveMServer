-- M0 (heists), server side: is a heist bucket a working world?
-- STEP='in'     put the first player in bucket BUCKET (default 23999, the top of the heist range), population on,
--               lockdown inactive, and make three server peds: NEAR (~250 m, Legion Square), FAR (~560 m, by the
--               Union Depository, past OneSync's default 424 m culling) and FARCULL (same spot, with
--               SetEntityDistanceCullingRadius 2000). Reports each ped's owner over a few seconds.
-- STEP='owners' report the owners again.
-- STEP='out'    delete the peds and put the player back in bucket 0.
-- Results stay in the global PD_HEIST_M0 between calls.
local step, bucket = STEP or 'in', BUCKET or 23999
STEP, BUCKET = nil, nil
PD_HEIST_M0 = PD_HEIST_M0 or {}
local S = PD_HEIST_M0
local src = tonumber(GetPlayers()[1])

local function owners()
    local r = {}
    for name, ped in pairs(S.peds or {}) do
        if DoesEntityExist(ped) then
            r[name] = { owner = NetworkGetEntityOwner(ped), bucket = GetEntityRoutingBucket(ped), coords = GetEntityCoords(ped) }
        else
            r[name] = 'gone'
        end
    end
    return r
end

if step == 'in' then
    SetRoutingBucketPopulationEnabled(bucket, true)
    SetRoutingBucketEntityLockdownMode(bucket, 'inactive')
    exports.qbx_core:SetPlayerBucket(src, bucket)
    Wait(500)
    S.peds = {}
    local spots = {
        NEAR = vec4(195.2, -934.0, 30.7, 140.0),
        FAR = vec4(6.0, -708.0, 45.9, 250.0),
        FARCULL = vec4(9.0, -708.0, 45.9, 250.0),
    }
    for name, p in pairs(spots) do
        local ped = CreatePed(4, joaat('s_m_m_security_01'), p.x, p.y, p.z, p.w, true, true)
        local t = 0
        while not DoesEntityExist(ped) and t < 50 do Wait(50); t = t + 1 end
        SetEntityRoutingBucket(ped, bucket)
        SetEntityOrphanMode(ped, 2)
        if name == 'FARCULL' then SetEntityDistanceCullingRadius(ped, 2000.0) end
        S.peds[name] = ped
    end
    local over = {}
    for i = 1, 8 do
        Wait(500)
        local row = {}
        for name, ped in pairs(S.peds) do row[name] = NetworkGetEntityOwner(ped) end
        over[i] = row
    end
    return { player = src, playerBucket = GetPlayerRoutingBucket(src), ownersOverTime = over, now = owners() }
elseif step == 'owners' then
    return { playerBucket = GetPlayerRoutingBucket(src), now = owners() }
elseif step == 'out' then
    for _, ped in pairs(S.peds or {}) do
        if DoesEntityExist(ped) then DeleteEntity(ped) end
    end
    S.peds = {}
    exports.qbx_core:SetPlayerBucket(src, 0)
    Wait(500)
    return { playerBucket = GetPlayerRoutingBucket(src) }
end
return 'unknown STEP'
