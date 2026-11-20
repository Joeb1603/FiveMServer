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
    'server/payout.lua',
    'server/dev.lua',
}

files {
    'data/heists.json',
}

dependencies {
    'ox_lib',
    'qbx_core',
    'pd_mission',
}
