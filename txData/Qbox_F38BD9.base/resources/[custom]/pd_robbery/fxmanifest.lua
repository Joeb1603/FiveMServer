fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_robbery'
description 'GTA Online-style shop robberies: clerks behind the counter who can be held up'
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
}

server_scripts {
    'server/clerks.lua',
    'server/robbery.lua',
    'server/extras.lua',
    'server/exports.lua',
}

client_scripts {
    'client/clerks.lua',
    'client/holdup.lua',
    'client/player.lua',
    'client/extras.lua',
}

files {
    'data/*.tsv',
}
