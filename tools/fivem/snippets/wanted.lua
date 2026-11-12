-- Wanted level as GTA sees it, and as pd_core shares it (pdWanted state bag).
return {
    wanted = GetPlayerWantedLevel(PlayerId()),
    pdWanted = LocalPlayer.state.pdWanted,
    maxWanted = GetMaxWantedLevel(),
}
