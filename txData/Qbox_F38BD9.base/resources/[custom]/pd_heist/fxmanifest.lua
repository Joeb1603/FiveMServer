fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_heist'
description "GTA Online's heists on top of pd_mission: the strands, their pay (tools/heist)"

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/payout.lua',
    'server/main.lua',
    'server/dev.lua',
}

client_scripts {
    'client/board.lua',
    'client/main.lua',
}

files {
    'data/heists.json',
    'photos/*.jpg',                 -- each mission's photo from Rockstar's cloud (tools/heist/build.py), the board's pictures
}

dependencies {
    'ox_lib',
    'qbx_core',
    'oxmysql',
    'pd_mission',
    'pd_property',
}
