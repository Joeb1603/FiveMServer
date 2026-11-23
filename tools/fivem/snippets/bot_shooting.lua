-- For ~8 s: per bot (peds with a pdBotIntent), the frames it fired, whether it sees its target, its task and where.
local bots = {}
for _, e in ipairs(GetGamePool('CPed')) do
    local it = Entity(e).state.pdBotIntent
    if it then bots[#bots + 1] = { e = e, it = it, shots = 0, los = 0, frames = 0 } end
end
local t = GetGameTimer()
while GetGameTimer() - t < 8000 do
    for _, b in ipairs(bots) do
        b.frames = b.frames + 1
        if IsPedShooting(b.e) then b.shots = b.shots + 1 end
        local tgt = b.it.target and NetworkDoesNetworkIdExist(b.it.target) and NetToPed(b.it.target)
        if tgt and tgt ~= 0 and HasEntityClearLosToEntity(b.e, tgt, 17) then b.los = b.los + 1 end
    end
    Wait(0)
end
local out = {}
for _, b in ipairs(bots) do
    local c = GetEntityCoords(b.e)
    local tgt = b.it.target and NetworkDoesNetworkIdExist(b.it.target) and NetToPed(b.it.target)
    local d = tgt and tgt ~= 0 and #(GetEntityCoords(tgt) - c) or -1
    out[#out + 1] = string.format('%.0f,%.0f %s shots=%d los=%d/%d dist=%.0f owned=%s combat=%s task=%s acc=%d',
        c.x, c.y, b.it.act, b.shots, b.los, b.frames, d, tostring(NetworkHasControlOfEntity(b.e)),
        tostring(IsPedInCombat(b.e, 0)), tostring(GetScriptTaskStatus(b.e, 0x2E85A751)), GetPedAccuracy(b.e))
end
return out
