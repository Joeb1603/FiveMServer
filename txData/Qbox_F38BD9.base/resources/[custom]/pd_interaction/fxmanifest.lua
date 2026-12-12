fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_interaction'
description "GTA Online's Interaction Menu (M), cut down: Style (Accessories, Outfit) and Kill Yourself"
version '0.1.0'

dependencies {
    'ox_lib',
    'qbx_core',
}

shared_scripts {
    '@ox_lib/init.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    '@pd_core/shared/notice.lua', -- PDNotice: messages in the menu's description, or help text
    'client/menu.lua',
    'client/style.lua',
    'client/helmet.lua',
    'client/tattoo.lua',
    'client/main.lua',
    'PropertyMenu.net.dll', -- the generic script menu (C#/NativeUI, source in src/PropertyMenu; events named after this resource)
}

files {
    'NativeUI.dll',
}
