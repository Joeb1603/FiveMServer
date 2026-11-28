-- Client: sit on the apartment TV's seat SEAT (1-based) of property 1.
local d = json.decode(LoadResourceFile('pd_property', 'data/activities.json'))
local s = (d.properties['1:0'] or d.properties['1']).tv.seats[SEAT or 1]
SetEntityCoords(PlayerPedId(), (s.a.x + s.b.x) / 2, (s.a.y + s.b.y) / 2, s.a.z, false, false, false, false)
Wait(800)
local ok = exports.pd_property:devTv('seat')
local t = GetGameTimer()
while exports.pd_property:devTv().stage ~= 'sitting' and GetGameTimer() - t < 12000 do Wait(250) end
return { ok = ok, stage = exports.pd_property:devTv().stage }
