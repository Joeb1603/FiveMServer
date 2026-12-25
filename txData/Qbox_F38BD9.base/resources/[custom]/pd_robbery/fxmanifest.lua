fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_robbery'
description 'GTA Online-style shop robberies: clerks behind the counter who can be held up'
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'oxmysql',
}

shared_scripts {
    '@ox_lib/init.lua',
    '@pd_core/shared/regions.lua',
    'shared/data.lua',
    'shared/lines.lua',
    'shared/faces.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/clerks.lua',
    'server/robbery.lua',
    'server/alarm.lua',
    'server/warnings.lua',
    'server/extras.lua',
    'server/orders.lua',
    'server/memory.lua',
    'server/standoff.lua',
    'server/street.lua',
    'server/exports.lua',
}

client_scripts {
    'client/clerks.lua',
    'client/lines.lua',
    'client/tills.lua',
    'client/holdup.lua',
    'client/alarm.lua',
    'client/poses.lua',
    'client/orders.lua',
    'client/standoff.lua',
    'client/chairs.lua',
    'client/player.lua',
    'client/walkin.lua',
    'client/extras.lua',
    'client/street.lua',
    'client/blips.lua',
}

files {
    'data/*.tsv',
}
