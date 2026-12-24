fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_phone'
description "GTA Online's phone and internet: the game's own iFruit and web browser movies, driven as Rockstar's scripts drive them"
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/phone.lua',
    'client/apps.lua',
    'client/calls.lua',
    'client/camera.lua',
    'client/browser.lua',
    'client/gps.lua',
    'client/trackify.lua',
    'client/vlsi.lua',
    'client/dev.lua',
}

files {
    'data/*.json',
}
