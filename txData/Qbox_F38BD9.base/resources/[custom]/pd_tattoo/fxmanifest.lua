fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_tattoo'
description "GTA Online-style tattoo parlours: Rockstar's menu, camera, prices and artist, saved per character"
version '0.1.0'

dependencies {
    'ox_lib',
    'oxmysql',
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
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: the shop's messages in its menu's description, or help text
    'client/text.lua',
    'client/worn.lua',
    'client/session.lua',
    'client/bridge.lua',
    'client/shops.lua',
    'client/artist.lua',
    'TattooShop.net.dll', -- the menu and camera (C#, source in src/TattooShop)
}

files {
    'NativeUI.dll',
    'data/*.tsv',
}
