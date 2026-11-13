fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_clothing'
description 'GTA Online-style clothing shops: named items, per-brand stock, owned wardrobe'
version '0.1.0'

-- Dev tooling (probe + data dump). Inert unless `set pd_devbridge true` is in server.cfg.
server_script 'dev/dev_server.lua'

client_scripts {
    'dev/dev_client.lua',
    'dev/tags.lua',
    'dev/probe.lua',
    'dev/dump.lua',
}
