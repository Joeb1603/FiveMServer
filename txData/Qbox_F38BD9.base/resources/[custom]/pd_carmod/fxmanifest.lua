fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_carmod'
description 'GTA-style Los Santos Customs: drive in, Rockstar story-mode menus and prices, saved on owned cars'
version '0.1.0'

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
    'shared/upgrade.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

client_scripts {
    'client/text.lua',
    'client/session.lua',
    'client/bridge.lua',
    'client/services.lua',
    'client/repair.lua',
    'client/shops.lua',
    'client/mechanic.lua',
    'client/doors.lua',
    'CarModShop.net.dll', -- the menu, previews and camera (C#, source in src/CarModShop)
}

files {
    'NativeUI.dll',
    'data/*.tsv',
}
