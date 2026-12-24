fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_core'
description 'Police-station gamemode glue: auto character load, PD creator/spawn, hidden wanted level, instant PD respawn'
version '1.0.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'illenium-appearance',
    'CharacterCreator',
    'ox_inventory',
}

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/testfeatures.lua',
    'shared/run.lua',
    'shared/regions.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/testmode.lua',
    'server/needs.lua',
    'server/join.lua',
    'server/crime.lua',
}

client_scripts {
    'shared/notice.lua',              -- PDNotice: the creator's refusals, the test menu's messages
    'client/spawn.lua',
    'client/join.lua',
    'client/creator_bridge.lua',
    'client/wanted.lua',
    'client/money.lua',
    'client/minimap.lua',
    'client/death.lua',
    'client/mpcutscene.lua',
    'client/killfx.lua',
    'client/gta.lua',
    'client/police.lua',
    'client/crime.lua',
    'client/carjack.lua',
    'client/testmenu.lua',
    'client/testdamage.lua',
}

-- Client files other resources include ('@pd_core/shared/notice.lua' in the shops' client_scripts): a client only
-- downloads another resource's file when that resource lists it.
files {
    'shared/notice.lua',
    'shared/regions.lua',
}
