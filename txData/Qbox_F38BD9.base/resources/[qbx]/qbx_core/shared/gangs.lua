---Gang names must be lower case (top level table key)
-- pd_core: only qbx_core's default gang is left (2026-11-18): nothing used the gangs. The list as it was
-- is in deprecated/resources/[qbx]/qbx_core/shared/gangs.lua.
---@type table<string, Gang>
return {
    ['none'] = {
        label = 'No Gang',
        grades = {
            [0] = {
                name = 'Unaffiliated'
            },
        },
    },
}
