-- Dev: for SECS seconds (prefix, default 6), every frame: the attack control's states, the shots fired, the
-- weapon's state and the player's ability to fire. Read with a second call: return FIRELOG
local secs = SECS or 6
SECS = nil
FIRELOG = { frames = 0, pressed = 0, justPressed = 0, disabledPressed = 0, shooting = 0, aiming = 0, reloading = 0,
            cantFire = 0, weaponReady = 0, firstPress = nil, ammoStart = 0 }
local ped = PlayerPedId()
FIRELOG.ammoStart = GetAmmoInPedWeapon(ped, GetSelectedPedWeapon(ped))
CreateThread(function()
    local t = GetGameTimer()
    while GetGameTimer() - t < secs * 1000 do
        local L = FIRELOG
        L.frames = L.frames + 1
        if IsControlPressed(0, 24) then
            L.pressed = L.pressed + 1
            L.firstPress = L.firstPress or (GetGameTimer() - t)
        end
        if IsControlJustPressed(0, 24) then L.justPressed = L.justPressed + 1 end
        if IsDisabledControlPressed(0, 24) then L.disabledPressed = L.disabledPressed + 1 end
        if IsPedShooting(ped) then L.shooting = L.shooting + 1 end
        if IsPlayerFreeAiming(PlayerId()) then L.aiming = L.aiming + 1 end
        if IsPedReloading(ped) then L.reloading = L.reloading + 1 end
        if not CanPedShootAtEntity then end
        if IsPlayerControlOn(PlayerId()) == false then L.cantFire = L.cantFire + 1 end
        if IsPedWeaponReadyToShoot(ped) then L.weaponReady = L.weaponReady + 1 end
        Wait(0)
    end
    FIRELOG.ammoEnd = GetAmmoInPedWeapon(ped, GetSelectedPedWeapon(ped))
    FIRELOG.keyboard = IsUsingKeyboard(2)
    FIRELOG.done = true
end)
return 'started'
