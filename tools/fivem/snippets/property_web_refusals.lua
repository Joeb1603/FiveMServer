-- pd_property's car website purchases: what the server must refuse (client side; needs a character owning a
-- property with a garage and enough money for the Comet). Tampered requests go straight to its callbacks.
--   python tools/fivem/devexec.py --file tools/fivem/snippets/property_web_refusals.lua --timeout 40
local out = {}
local function check(name, want, got)
    out[#out + 1] = ('%s %s: want %s, got %s'):format(got == want and 'PASS' or 'FAIL', name, tostring(want), tostring(got))
end
local function offer(site, page, clicks) return exports.pd_property:devCallback('pd_property:vehicleOffer', site, page, clicks or {}) end
local function buy(site, page, clicks, slot, display, version)
    return exports.pd_property:devCallback('pd_property:vehicleBuy', site, page, clicks or {}, slot, display, {}, version)
end

local o = offer(10, 37, { 8 })                     -- Legendary's Comet, red
check('offer for the Comet', true, o and o.ok)
local version = o and o.version
check('a boat (Pegasus) is refused', 'NOT_SAFE', (offer(13, 3) or {}).reason)
check('a nightclub vehicle needs storage', 'NO_STORAGE', (offer(12, 111) or {}).reason)   -- Warstock's Mule Custom
check('a page without a vehicle', 'NOT_SAFE', (offer(10, 12) or {}).reason)
check('an unknown site', 'NOT_SAFE', (offer(99, 3) or {}).reason)
local g = o and o.garages and o.garages[1]
check('stale data version', 'NOT_SAFE', (buy(10, 37, { 8 }, g and g.slot, g and g.empty, 'old') or {}).reason)
Wait(2100)
check('a slot not owned', 'NOT_SAFE', (buy(10, 37, { 8 }, 28, 363, version) or {}).reason)
Wait(2100)
check('a spot outside that garage', 'NOT_SAFE', (buy(10, 37, { 8 }, g and g.slot, 999, version) or {}).reason)
Wait(2100)
check('a bike bracket for a car', 'NOT_SAFE', (buy(10, 37, { 8 }, g and g.slot, g and (g.spots[1].display - (g.spots[1].display % 13) + 10), version) or {}).reason)
check('too soon after the last try', 'NOT_SAFE', (buy(10, 37, { 8 }, g and g.slot, g and g.empty, version) or {}).reason)
return out
