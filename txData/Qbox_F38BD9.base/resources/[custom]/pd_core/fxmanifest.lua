fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_core'
description 'Police-station gamemode glue: auto character load, PD creator/spawn, hidden wanted level, instant PD respawn'
version '1.0.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'illenium-appearance',
    'CharacterCreator',
}

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

client_scripts {
    'client/spawn.lua',
    'client/join.lua',
    'client/creator_bridge.lua',
    'client/wanted.lua',
    'client/death.lua',
    'client/gta.lua',
    'client/police.lua',
}
