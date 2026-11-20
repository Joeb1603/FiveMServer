-- Client: the lines of DRILLLOG (mission_drill_log.lua) from line FROM on (1 when left out), and the last drill's result.
local out = {}
for n = FROM or 1, #DRILLLOG do
    local r = DRILLLOG[n]
    out[#out + 1] = ('%6d %-9s %-12s %s'):format(r.t, tostring(r.stage), tostring(r.state),
        r.g and ('p=%.3f heat=%.2f power=%.2f y=%.2f pin=%d sweet=%.2f-%.2f%s'):format(r.g.progress, r.g.heat, r.g.power, r.g.posY, r.g.pin,
                                                                                    r.g.sweetMin, r.g.sweetMax, r.g.messedUp and ' JAM' or '') or '')
end
return { lines = table.concat(out, '\n'), last = exports.pd_mission:devDrill().last }
