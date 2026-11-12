fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pd_devbridge'
description 'DEV ONLY: lets tools/fivem/devexec.py run Lua on the server or a connected client. Inert unless the pd_devbridge convar is true.'
version '1.0.0'

server_script 'server.lua'
client_script 'client.lua'
