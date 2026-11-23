-- Client: each bot on a fight intent: over ~6 s, its frames firing, in combat, in cover, and what it is aimed at;
-- then its weapon and ammo, and its target (health, in a car, relationship both ways, its distance and line).
local bots = {}
for _, e in ipairs(GetGamePool('CPed')) do
    local it = Entity(e).state.pdBotIntent
    if it then bots[#bots + 1] = { e = e, it = it, shots = 0, combat = 0, cover = 0, frames = 0 } end
end
local t = GetGameTimer()
while GetGameTimer() - t < 6000 do
    for _, b in ipairs(bots) do
        b.frames = b.frames + 1
        if IsPedShooting(b.e) then b.shots = b.shots + 1 end
        if IsPedInCombat(b.e, 0) then b.combat = b.combat + 1 end
        if IsPedInCover(b.e, false) then b.cover = b.cover + 1 end
    end
    Wait(0)
end
local out = {}
for _, b in ipairs(bots) do
    local e = b.e
    local c = GetEntityCoords(e)
    local w = GetSelectedPedWeapon(e)
    local line = string.format('%s %.0f,%.0f hp%d ar%d shots=%d combat=%d cover=%d /%d weapon=%d ammo=%d clip=%s owned=%s',
        b.it.act, c.x, c.y, GetEntityHealth(e), GetPedArmour(e), b.shots, b.combat, b.cover, b.frames, w,
        GetAmmoInPedWeapon(e, w), tostring(select(2, GetAmmoInClip(e, w))), tostring(NetworkHasControlOfEntity(e)))
    local tg = b.it.target and NetworkDoesNetworkIdExist(b.it.target) and NetToPed(b.it.target)
    if tg and tg ~= 0 and DoesEntityExist(tg) then
        local tc = GetEntityCoords(tg)
        line = line .. string.format(' | target hp%d dead=%s inVeh=%s rel=%d/%d dist=%.0f los=%s seen=%s',
            GetEntityHealth(tg), tostring(IsPedDeadOrDying(tg, true)), tostring(IsPedInAnyVehicle(tg, false)),
            GetRelationshipBetweenPeds(e, tg), GetRelationshipBetweenPeds(tg, e), #(tc - c),
            tostring(HasEntityClearLosToEntity(e, tg, 17)), tostring(HasEntityClearLosToEntityInFront(e, tg)))
    end
    out[#out + 1] = line
end
return out
