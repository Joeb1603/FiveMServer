-- Client: the heist bots, the vehicle each sits in and its speed, the intent's target, and every Cargobob in the
-- game's pool with its height above the ground (the Fleeca getaway, tools/heist/drive.py botrun).
local out = { bots = {}, cargobobs = {} }
for _, ped in ipairs(GetGamePool('CPed')) do
    local b = Entity(ped).state.pdBot
    if b then
        local it = Entity(ped).state.pdBotIntent or {}
        local v = GetVehiclePedIsIn(ped, false)
        local p = GetEntityCoords(v ~= 0 and v or ped)
        out.bots[#out.bots + 1] = { id = b.id, act = it.act, to = it.to and ('%.0f,%.0f,%.0f'):format(it.to[1], it.to[2], it.to[3]),
                                    at = ('%.0f,%.0f,%.0f'):format(p.x, p.y, p.z), speed = v ~= 0 and math.floor(GetEntitySpeed(v)) or nil,
                                    driver = v ~= 0 and GetPedInVehicleSeat(v, -1) == ped, frozen = IsEntityPositionFrozen(v ~= 0 and v or ped),
                                    task = exports.pd_mission:devBots()[tostring(b.id)] }
    end
end
for _, v in ipairs(GetGamePool('CVehicle')) do
    local m = GetEntityModel(v)
    if m == joaat('cargobob') or m == joaat('cargobob2') or m == joaat('cargobob3') or m == joaat('cargobob4') then
        local p = GetEntityCoords(v)
        out.cargobobs[#out.cargobobs + 1] = { at = ('%.0f,%.0f,%.0f'):format(p.x, p.y, p.z), aboveGround = math.floor(GetEntityHeightAboveGround(v)),
                                              speed = math.floor(GetEntitySpeed(v)) }
    end
end
return out
