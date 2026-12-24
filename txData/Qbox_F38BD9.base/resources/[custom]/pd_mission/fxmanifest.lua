fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_mission'
description "GTA Online's mission engine for the heists: Rockstar's own mission files and rules (tools/heist)"

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
}

server_scripts {
    'server/session.lua',
    'server/rules.lua',
    'server/lives.lua',
    'server/bounds.lua',
    'server/chase.lua',
    'server/deliver.lua',
    'server/vehicles.lua',
    'server/elite.lua',
    'server/medals.lua',
    'server/cash.lua',
    'server/crowd.lua',
    'server/world.lua',
    'server/scenery.lua',
    'server/skip.lua',
    'server/spook.lua',
    'server/waves.lua',
    'server/bots.lua',
    'server/brain.lua',
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/text.lua',
    'client/bars.lua',
    'client/blips.lua',
    'client/hud.lua',
    'client/focus.lua',
    'client/retry.lua',
    'client/setup.lua',
    'client/spook.lua',
    'client/waves.lua',
    'client/vehicles.lua',
    'client/objects.lua',
    'client/peds.lua',
    'client/bots.lua',
    'client/crew.lua',
    'client/flight.lua',
    'client/sea.lua',
    'client/routes.lua',
    'client/brain.lua',
    'client/talk.lua',
    'client/anims.lua',
    'client/busexit.lua',
    'client/scenes.lua',
    'client/mocap.lua',
    'client/cutscene.lua',
    'client/medals.lua',
    'client/celebration.lua',
    'client/toast.lua',
    'client/respawn.lua',
    'client/mask.lua',
    'client/tasks.lua',
    'client/bounds.lua',
    'client/chase.lua',
    'client/deliver.lua',
    'client/limits.lua',
    'client/spectate.lua',
    'client/trackify.lua',
    'client/police.lua',
    'client/doors.lua',
    'client/drill.lua',
    'client/container.lua',
    'client/thermite.lua',
    'client/keycards.lua',
    'client/cashgrab.lua',
    'client/terminal.lua',
    'client/crowd.lua',
    'client/dialogue.lua',
    'client/circuit.lua',
    'client/hack.lua',
    'client/watch.lua',
    'client/wall.lua',
    'client/kit.lua',
    'client/world.lua',
    'client/scenery.lua',
    'client/trevor.lua',
    'client/sky.lua',
    'client/music.lua', 'client/sounds.lua',
    'client/options.lua',
    'client/skip.lua',
}

files {
    'data/fmmc.json',
    'data/circuit.json',
    'data/apartments.json',
    'data/toasts.json',
    'data/starts.json',
    'data/missions/*.json',
}

dependencies {
    'ox_lib',
    'qbx_core',
}
