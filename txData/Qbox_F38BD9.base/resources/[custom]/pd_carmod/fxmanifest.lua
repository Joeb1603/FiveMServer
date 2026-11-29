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
    '@pd_core/shared/seal.lua',
    'server/seal.lua',
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: the shop's messages in its menu's description, or help text
    'client/text.lua',
    'client/session.lua',
    'client/bridge.lua',
    'client/services.lua',
    'client/repair.lua',
    'client/shops.lua',
    'client/mechanic.lua',
    'client/doors.lua',
    'client/plate.lua', -- a plate taken off at LSC stays off on whichever client owns the car
    'CarModShop.net.dll', -- the menu, previews and camera (C#, source in src/CarModShop)
}

files {
    'NativeUI.dll',
    'data/*.tsv',
    'carcols_gen9.meta',
    'carmodcols_gen9.meta',
}

-- The gen9 paint and mod colour lists and their paint ramps (stream/, stream_enhanced/), taken over from
-- qbx_customs when it was removed: the respray pages' newer paints come from them.
data_file 'CARCOLS_GEN9_FILE' 'carcols_gen9.meta'
data_file 'CARMODCOLS_GEN9_FILE' 'carmodcols_gen9.meta'
