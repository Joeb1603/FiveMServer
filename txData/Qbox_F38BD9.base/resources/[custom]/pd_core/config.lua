PD = PD or {}

PD.config = {
    -- Mission Row PD front desk (from the old basic-gamemode /pd command)
    pdSpawn = vec4(441.79, -982.07, 30.69, 178.6),

    -- Mugshot room used by the CharacterCreator intro
    creatorRoom = vec4(402.9, -996.86, -99.0, 181.01),

    -- Defaults for the Qbox charinfo fields the creator doesn't ask for
    defaultNationality = 'American',
    defaultBirthdate = '1990-01-01',

    -- Wait this long after death before respawning (ms). 0 = instant.
    respawnDelay = 0,

    -- Police may only shoot from vehicles (cars, bikes, helicopters) at this wanted
    -- level or higher, judged per cop by the player it's fighting. 6 = never.
    copDrivebyMinWanted = 5,
}
