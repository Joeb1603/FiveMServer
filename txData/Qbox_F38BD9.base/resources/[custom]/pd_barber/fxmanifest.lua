fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_barber'
description "GTA Online's barber shops: Rockstar's menus, chair, haircut, colours and prices"
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'illenium-appearance',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
}

server_scripts {
    '@pd_core/shared/seal.lua',
    'server/seal.lua',
    'server/main.lua',
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: the shop's messages in its menu's description, or help text
    'client/text.lua',
    'client/look.lua',
    'client/keeper.lua',
    'client/chair.lua',
    'client/session.lua',
    'client/bridge.lua',
    'client/shops.lua',
    'BarberShop.net.dll', -- the menu, colour bar and browse camera (C#, source in src/BarberShop)
}

files {
    'NativeUI.dll',
    'data/*.tsv',
}
