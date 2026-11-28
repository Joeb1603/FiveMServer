-- Logs screen effects every frame for 8 s after a ped is spawned 6 m in front of the player (the player gets a
-- pistol): the time cycle modifiers, screen blur and a list of the game's post effects running. Read KILLFX in a
-- second call. For "When you kill someone there is a screen effect" (ROADMAP section 3).
local NAMES = { 'MP_Celeb_Win', 'MP_Celeb_Lose', 'SuccessNeutral', 'SuccessMichael', 'SuccessFranklin',
    'SuccessTrevor', 'MinigameEndNeutral', 'DeathFailNeutralIn', 'DeathFailMPIn', 'DeathFailOut', 'HitOut',
    'FocusIn', 'FocusOut', 'MP_Killstreak', 'MP_Killstreak_Out', 'MP_job_load', 'MP_Loser', 'MP_Celeb_Preload',
    'SwitchHUDIn', 'SwitchShortNeutralIn', 'CamPushInNeutral', 'pennedIn', 'RaceTurbo', 'PPOrange', 'PPPurple',
    'PPGreen', 'PPPink', 'BeastIntro', 'CrossLine', 'MenuMGIn', 'ExplosionJosh3', 'Rampage', 'RampageOut',
    'MP_Bull_tost', 'DrugsMichaelAliensFight', 'HeistCelebPass', 'MP_corona_switch', 'WeaponUpgrade',
    'MP_Powerplay', 'DeadlineNeon', 'InchOrange', 'InchPurple', 'InchPickup', 'SniperOverlay', 'MP_SmugglerCheckpoint',
    'MP_TransformRaceFlash', 'MP_WarpCheckpoint', 'PeyoteIn', 'ChopVision', 'BikerFilter', 'KillstreakFlash' }
KILLFX = { done = false, frames = {} }
CreateThread(function()
    local me = PlayerPedId()
    GiveWeaponToPed(me, joaat('WEAPON_PISTOL'), 200, false, true)
    local model = joaat('a_m_y_business_01')
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    local p = GetOffsetFromEntityInWorldCoords(me, 0.0, 6.0, 0.0)
    local ped = CreatePed(4, model, p.x, p.y, p.z, GetEntityHeading(me) + 180.0, true, false)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskStandStill(ped, 20000)
    KILLFX.ped = ped
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (KILL_MS or 12000) do
        local running = {}
        for _, n in ipairs(NAMES) do
            if AnimpostfxIsRunning(n) then running[#running + 1] = n end
        end
        local f = { t = GetGameTimer() - t0, tc = GetTimecycleModifierIndex(), tct = GetTimecycleTransitionModifierIndex(),
            blur = IsScreenblurFadeRunning(), dead = IsEntityDead(ped), fx = running, shake = IsGameplayCamShaking(),
            timescale = GetGameTimer() }
        local last = KILLFX.frames[#KILLFX.frames]
        local key = json.encode({ f.tc, f.tct, f.blur, f.dead, running, f.shake })
        if not last or last.key ~= key then f.key = key KILLFX.frames[#KILLFX.frames + 1] = f end
        Wait(0)
    end
    KILLFX.done = true
end)
return 'started'
