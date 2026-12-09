fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_taxi'
description "GTA Online's taxi (AM_TAXI.sc): Downtown Cab Co. on the phone, hailing, the meter, the fare, the skip"
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'pd_phone',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/config.lua',
    'shared/areas.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/body.lua',
    'client/ride.lua',
    'client/meter.lua',
    'client/call.lua',
    'client/warp.lua',
    'client/dev.lua',
}
