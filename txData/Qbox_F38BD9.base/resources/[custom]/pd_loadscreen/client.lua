-- Never stuck behind the loading screen: pd_core closes it at the spawn; if that hasn't happened in two minutes
-- (pd_core not running, a join gone wrong) it goes anyway.
CreateThread(function()
    Wait(120000)
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
end)
