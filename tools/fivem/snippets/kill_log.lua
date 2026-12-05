-- Kill Yourself, frame by frame (pd_interaction): run it, then open the Interaction Menu and pick Kill Yourself.
-- Logs for SECONDS (default 8) into KILLLOG: time, the weapon in the hand, the weapon object, MP_SUICIDE PISTOL /
-- PILL playing and its time, shooting, ragdoll, health. Read it with a second call: `return KILLLOG`.
KILLLOG = { rows = {}, done = false }
local seconds = SECONDS or 8
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < seconds * 1000 do
        local ped = PlayerPedId()
        local anim = IsEntityPlayingAnim(ped, 'MP_SUICIDE', 'PISTOL', 3) and 'PISTOL'
            or IsEntityPlayingAnim(ped, 'MP_SUICIDE', 'PILL', 3) and 'PILL' or false
        local row = {
            t = GetGameTimer() - t0,
            weapon = GetSelectedPedWeapon(ped) == GetHashKey("WEAPON_PISTOL") and 'pistol'
                or GetSelectedPedWeapon(ped) == GetHashKey("WEAPON_UNARMED") and 'unarmed' or GetSelectedPedWeapon(ped),
            obj = GetCurrentPedWeaponEntityIndex(ped) ~= 0,
            anim = anim,
            at = anim and math.floor(GetEntityAnimCurrentTime(ped, 'MP_SUICIDE', anim) * 1000) / 1000 or false,
            shoot = IsPedShooting(ped) and true or false,
            ragdoll = IsPedRagdoll(ped) and true or false,
            health = GetEntityHealth(ped),
            control = IsPlayerControlOn(PlayerId()) and true or false,
        }
        -- Only the frames where something changed (and every shot).
        local key = table.concat({ tostring(row.weapon), tostring(row.obj), tostring(row.anim), tostring(row.shoot),
            tostring(row.ragdoll), tostring(row.health), tostring(row.control) }, '|')
        if key ~= last or row.shoot then KILLLOG.rows[#KILLLOG.rows + 1] = row last = key end
        Wait(0)
    end
    KILLLOG.done = true
end)
return 'logging'
