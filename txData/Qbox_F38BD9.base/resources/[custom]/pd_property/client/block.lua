-- Their BLOCK_SCENARIOS_FOR_INTERIOR (AM_MP_PROPERTY_INT.sc 31744), run once as their interior script starts
-- (68928, after PROCESS_PRE_GAME), for every property but the stilt houses: over each of the house's three
-- bounds (InteriorPropStruct.house.Bounds[0..2], their angled areas), when half its length (flat, their
-- GET_DISTANCE_BETWEEN_COORDS(.., FALSE) / 2) is over 1 m, a scenario blocking area round its middle (that half
-- length out each way, 10 m up and down; not networked) and CLEAR_AREA(middle, 40, FALSE, TRUE): no projectiles
-- cleared, car-generator cars left. Then, as the property has a garage (DOES_PROPERTY_HAVE_GARAGE: every one we
-- sell), CLEAR_AREA(garage.vInPlayerLoc, 40, TRUE): projectiles too. In the engine CLEAR_AREA also removes every
-- decal in the radius (CGameWorld::ClearExcitingStuffFromArea -> g_decalMan.RemoveInRange), fires, ambient peds,
-- cars and objects.
-- Their blocking areas belong to their script and go when it ends (they never remove them themselves): ours go
-- once the player is out of the property.
--
-- Where ours runs: each way into a property (Prop.enter, an invite, the drive-in, a passenger driven in, back from
-- a heist), once the player stands inside and before the garage's cars are dressed (client/garage.lua waits for
-- Prop.me.interiorStarting to clear), so their scrapes and holes are made after it. Moving between the apartment
-- and its garage is the same visit: theirs doesn't run it again, nor does ours.

Block = { areas = {}, log = {}, off = false }    -- off: dev switch (devBlock(false)), to measure without it

local function flat(a, b) return #(vector2(a.x, a.y) - vector2(b.x, b.y)) end

--- Marks the start of an entry: the garage's cars wait until Block.run has cleared the interior.
function Block.starting()
    Prop.me.interiorStarting = true
end

function Block.run(property)
    Prop.me.interiorStarting = nil
    if Block.off or Prop.isStilt(property) then return end
    local p = Prop.prop(property)
    if not p then return end
    local now = GetGameTimer()
    Block.clear()
    local bounds = p.house and p.house.bounds or {}
    for i = 0, 2 do
        local b = bounds[tostring(i)]
        if b and b.vpos1 and b.vpos2 then
            local a, c = Prop.vec(b.vpos1), Prop.vec(b.vpos2)
            local d = flat(a, c) / 2
            local mid = a + (c - a) * 0.5
            if math.abs(d) > 1 then
                local lo, hi = mid - vector3(d, d, 10.0), mid + vector3(d, d, 10.0)
                Block.areas[#Block.areas + 1] = AddScenarioBlockingArea(lo.x, lo.y, lo.z, hi.x, hi.y, hi.z, false, true, true, true)
                ClearArea(mid.x, mid.y, mid.z, 40.0, false, true, false, false)
                Block.log[#Block.log + 1] = ('%d house %d %.1f,%.1f,%.1f'):format(now, i, mid.x, mid.y, mid.z)
            end
        end
    end
    local g = p.garage and p.garage.vinplayerloc
    if g and not Prop.isZero(g) then
        local at = Prop.vec(g)
        ClearArea(at.x, at.y, at.z, 40.0, true, false, false, false)
        Block.log[#Block.log + 1] = ('%d garage %.1f,%.1f,%.1f'):format(now, at.x, at.y, at.z)
    end
    while #Block.log > 40 do table.remove(Block.log, 1) end
end

--- Their script ending: its blocking areas go.
function Block.clear()
    for _, h in ipairs(Block.areas) do RemoveScenarioBlockingArea(h, false) end
    Block.areas = {}
end

CreateThread(function()
    while true do
        Wait(1000)
        if #Block.areas > 0 and not Prop.me.property and Prop.me.stage == 'outside' then Block.clear() end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then Block.clear() end
end)

exports('devBlock', function(on)
    if on ~= nil then Block.off = not on end
    return { off = Block.off, areas = #Block.areas, log = Block.log }
end)
