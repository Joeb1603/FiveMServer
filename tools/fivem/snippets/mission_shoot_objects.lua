-- Dev (pd_mission): fire one pistol bullet from just in front of each mission object the current rule wants
-- destroyed (the cameras), and report what each then looks like. Prefix: ONLY={1,2} to limit it to some indices.
local only = ONLY
ONLY = nil
local d = exports.pd_mission:devState()
local out = {}
RequestWeaponAsset(joaat('WEAPON_PISTOL'), 31, 0)
while not HasWeaponAssetLoaded(joaat('WEAPON_PISTOL')) do Wait(0) end
for _, ob in ipairs(d.state.objectives or {}) do
    local wanted = ob.kind == 'objects' and not ob.done
    if wanted and only then
        wanted = false
        for _, i in ipairs(only) do if i == ob.i then wanted = true end end
    end
    if wanted then
        local net = d.state.net.objects[tostring(ob.i)]
        local e = net and NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
        if e ~= 0 then
            local p = GetEntityCoords(e)
            local from = GetOffsetFromEntityInWorldCoords(e, 0.0, -1.0, 0.0)
            ShootSingleBulletBetweenCoords(from.x, from.y, from.z, p.x, p.y, p.z, 26, true, joaat('WEAPON_PISTOL'), PlayerPedId(), true, false, 1000.0)
            Wait(400)
            out[#out + 1] = { i = ob.i, exists = DoesEntityExist(e), broken = DoesEntityExist(e) and HasObjectBeenBroken(e),
                              health = DoesEntityExist(e) and GetEntityHealth(e) }
        else
            out[#out + 1] = { i = ob.i, exists = false }
        end
    end
end
return out
