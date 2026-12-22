fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_property'
description "GTA Online's apartments and garages: buying, going in, storing cars, personal vehicles (Rockstar's own data and rules)"
version '0.1.0'

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
    'shared/impound.lua',
}

server_scripts {
    '@pd_core/shared/seal.lua',
    'server/seal.lua',
    '@oxmysql/lib/MySQL.lua',
    'server/db.lua',
    'server/damage.lua',
    'server/owned.lua',
    'server/instances.lua',
    'server/garage.lua',
    'server/pv.lua',
    'server/main.lua',
    'server/web.lua',
    'server/services.lua',
    'server/lsc.lua',
    'server/storage.lua',
    'server/impound.lua',
    'server/activities.lua',
    'server/tv.lua',
    'server/radio.lua',
    'server/invites.lua',
    'server/buzzer.lua',
}

client_scripts {
    'client/util.lua',
    'client/menu.lua',
    'client/sounds.lua',
    'client/scenes.lua',
    'client/transitions.lua',
    'client/exterior.lua',
    'client/interior.lua',
    'client/doors.lua',
    'client/block.lua',
    'client/damage.lua',
    'client/garage.lua',
    'client/drivein.lua',
    'client/purchase.lua',
    'client/webcar.lua',
    'client/sell.lua',
    'client/delivery.lua',
    'client/contacts.lua',
    'client/pv.lua',
    'client/impound.lua',
    'client/drunk.lua',
    'client/activities.lua',
    'client/tv.lua',
    'client/radio.lua',
    'client/rest.lua',
    'client/telescope.lua',
    'client/styles.lua',
    'client/invites.lua',
    'client/buzzer.lua',
    'client/circles.lua',
    'client/dev.lua',
    'PropertyMenu.net.dll', -- their script menus (C#/NativeUI, source in src/PropertyMenu)
}

files {
    'NativeUI.dll',
    'data/property.json',
    'data/activities.json',
    'data/transitions.json',
}
