-- luacheck config for our FiveM Lua. Run via: python tools/fivem/lint.py (handles CfxLua +=)
std = "lua54"
max_line_length = false
codes = true

-- FiveM natives are CapitalisedGlobals: don't flag reading/writing them as undefined.
ignore = {
    "11./[A-Z].*",
    "212/self", -- unused self in methods
}

read_globals = {
    "exports", "lib", "json", "cache", "source", "msgpack", "promise", "quat",
    "vector2", "vector3", "vector4", "vec", "vec2", "vec3", "vec4",
    "Citizen", "Player", "Entity",
    "MySQL", "qbx", "QBX", "locale", "joaat", "lib",
    "fx_version", "game", "lua54", "name", "description", "version", "author",
    "dependencies", "dependency", "shared_scripts", "shared_script", "server_scripts", "server_script",
    "client_scripts", "client_script", "files", "file", "ui_page", "data_file", "provide", "this_is_a_map",
}

-- pd_core shares its namespace + config as globals across its own files.
-- pd_clothing does the same with Clothing.
globals = { "PD", "Config", "TestFeatures", "GlobalState", "LocalPlayer", "Clothing" } -- state bags are written through these

exclude_files = {
    "**/vMenu/**",            -- C# resource, Lua there is vendor
    "**/CharacterCreator/**",
}
