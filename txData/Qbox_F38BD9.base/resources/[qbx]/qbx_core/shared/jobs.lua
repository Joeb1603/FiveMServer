---Job names must be lower case (top level table key)
-- pd_core: only qbx_core's default job is left (2026-11-18): there are no player jobs (police, EMS,
-- mechanic, the civilian jobs went with their resources), and no paychecks (config/server.lua). The list
-- as it was is in deprecated/resources/[qbx]/qbx_core/shared/jobs.lua.
---@type table<string, Job>
return {
    ['unemployed'] = {
        label = 'Civilian',
        defaultDuty = true,
        offDutyPay = false,
        grades = {
            [0] = {
                name = 'Freelancer',
                payment = 0
            },
        },
    },
}
