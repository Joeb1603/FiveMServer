-- Ours: a plain loading screen kept up until the player is in the world. FiveM's own ends the moment the game has
-- loaded, before our resources have run, and showed the game's scenic camera over the bridge while the world
-- streamed in (trees and hills popping in) and the clock cut from day to night (2026-11-30, the arrival playthrough).
-- pd_core closes it at the spawn (PD.shutdownLoadingScreen) with the screen faded out; client.lua closes it anyway
-- after two minutes, so a join that goes wrong is never stuck behind it.
fx_version 'cerulean'
game 'gta5'

loadscreen 'index.html'
loadscreen_manual_shutdown 'yes'
loadscreen_cursor 'no'

client_script 'client.lua'

files { 'index.html' }
