-- A ped 6 m in front, killed 2 s later by a pistol shot the player fired (ShootSingleBulletBetweenCoords owned by
-- the player), while TRY runs every frame for 6 s: a guess at what stops the game's kill flash. Prefix
-- `TRY = function() ... end`. Record it and compare the frames' brightness (killfx_log.lua for the plain case).
CreateThread(function()
    local me = PlayerPedId()
    local model = joaat('a_m_y_business_01')
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    local p = GetOffsetFromEntityInWorldCoords(me, 0.0, 6.0, 0.0)
    local ped = CreatePed(4, model, p.x, p.y, p.z, GetEntityHeading(me) + 180.0, true, false)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskStandStill(ped, 20000)
    KILLTRY = { ped = ped }
    local t0 = GetGameTimer()
    local shot = false
    while GetGameTimer() - t0 < 6000 do
        if TRY then TRY() end
        if not shot and GetGameTimer() - t0 > 2000 then
            shot = true
            local h = GetPedBoneCoords(ped, 31086, 0.0, 0.0, 0.0)
            local f = GetPedBoneCoords(me, 57005, 0.0, 0.0, 0.0)
            ShootSingleBulletBetweenCoords(f.x, f.y, f.z + 0.3, h.x, h.y, h.z, 200, true, joaat('WEAPON_PISTOL'), me, true, false, 1000.0)
            KILLTRY.shotAt = GetGameTimer() - t0
        end
        if not KILLTRY.deadAt and IsEntityDead(ped) then KILLTRY.deadAt = GetGameTimer() - t0 end
        Wait(0)
    end
    DeleteEntity(ped)
end)
return 'started'
