fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_heist'
description "GTA Online's heists on top of pd_mission, played from the games console on an apartment's TV: the strands, their pay (tools/heist)"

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
    '@pd_core/shared/notice.lua', -- PDNotice: messages in the menu's description, or help text
    'client/menu.lua',
    'client/board.lua',
    'client/main.lua',
    'client/console.lua',
    'PropertyMenu.net.dll',         -- the generic script menu (C#/NativeUI, source in src/PropertyMenu; events named after this resource)
}

files {
    'NativeUI.dll',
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
