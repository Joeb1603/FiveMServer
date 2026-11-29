-- Dev: how far each clothes shop's changing spot is from the nearest pd_robbery clerk spot (pd_clothing hides
-- every ped within 6 m of the changing spot while the menu is open: a clerk near that edge blinks in and out).
local posts = {}
for line in LoadResourceFile('pd_robbery', 'data/stores.tsv'):gmatch('[^\n]+') do
    local f = {}
    for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
    if f[1] == 'post' then posts[#posts + 1] = { id = tonumber(f[2]), key = f[4], x = tonumber(f[11]), y = tonumber(f[12]), z = tonumber(f[13]) } end
end
local out = {}
for id = 1, 15 do
    local s = exports.pd_clothing:devShop(id)
    if s and s.spots and s.spots[1] then
        local p = s.spots[1]
        local pos = p.pos or p.xyz or p
        local best, bd
        for _, post in ipairs(posts) do
            local d = math.sqrt((post.x - pos.x) ^ 2 + (post.y - pos.y) ^ 2 + (post.z - 1.0 - pos.z) ^ 2)
            if not bd or d < bd then best, bd = post, d end
        end
        out[#out + 1] = ('%2d %-10s %-16s post %d %-22s %.2f m'):format(id, s.brand or '?', s.area or '?', best.id, best.key, bd)
    end
end
return out
