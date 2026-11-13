-- DEV: call pd_clothing's buy callback directly with bad requests; every one must be refused by the
-- server. Run while in a cheap (tier 0) shop session, as the male character.
local version = exports.pd_clothing:devState().data.version
local function try(label, key, price, ver)
    local r = exports.pd_clothing:devBuy(key, price, ver or version)
    local ok, result = r.ok, r.result
    Wait(200) -- past the purchase cooldown
    return ('%s -> %s %s'):format(label, tostring(ok), type(result) == 'table' and json.encode(result) or tostring(result))
end
return {
    try('stale version', 'bm.c11.13.3', 20, 'deadbeef'),
    try('unknown key', 'hdeadbeef', 20),
    try('wrong tier (Ponsonbys item)', 'bm.c11.4.2', 1200),
    try('wrong price', 'bm.c11.13.3', 1),
    try('zero price (starter)', 'bm.c11.0.0', 0),
    try('already owned', 'bm.c11.13.2', 20),
    try('non-string key', 42, 20),
}
