fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_guns'
description 'GTA-style Ammu-Nation: guns on the wall, attachments, tints, ammo, a clerk, saved per character'
version '0.1.0'

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/data.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: the shop's messages in its menu's description, or help text
    'client/text.lua',
    'client/loadout.lua',
    'client/session.lua',
    'client/bridge.lua',
    'client/shops.lua',
    'client/clerk.lua',
    'GunShop.net.dll', -- the menu, camera and wall (C#, source in src/GunShop)
}

files {
    'NativeUI.dll',
    'data/*.tsv',
}
