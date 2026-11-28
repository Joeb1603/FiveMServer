fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_clothing'
description 'GTA Online-style clothing shops: named items, per-brand stock, owned wardrobe'
version '0.4.0'

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
    'illenium-appearance',
}

shared_scripts {
    '@ox_lib/init.lua',
    'shared/shops.lua',
}

server_scripts {
    '@pd_core/shared/seal.lua',
    'server/seal.lua',
    '@oxmysql/lib/MySQL.lua',
    'server/catalog.lua',
    'server/main.lua',
    'server/wardrobe.lua', -- the apartment wardrobe and saved outfits (pd_property)
    'server/migrate.lua', -- console-only `pd_clothing_migrate`
    'dev/dev_server.lua', -- dev tooling (probe + data dump); inert unless `set pd_devbridge true`
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: the shop's messages in its menu's description, or help text
    'client/headshrink.lua', -- Rockstar's small head under SHRINK_HEAD masks (first: the others save through it)
    'client/session.lua',
    'client/bridge.lua',
    'client/outfits.lua', -- the apartment wardrobe and saved outfits
    'client/shops.lua',
    'client/fix.lua',
    'client/barber.lua', -- a hat that doesn't go over the new hairstyle stays off after the barber
    'client/maskclerk.lua', -- the mask shop's assistant (local to each client)
    'ClothingShop.net.dll', -- the menu (C#, source in src/ClothingShop)
    'dev/dev_client.lua',
    'dev/tags.lua',
    'dev/probe.lua',
    'dev/dump.lua',
}

files {
    'NativeUI.dll',
    'data/*.tsv',
}
