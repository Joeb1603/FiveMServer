-- The heist data tools/heist/build.py writes from what Rockstar's code answered (rs_heists.json):
--   order      the strands in Lester's order (their names: HEIST_STRAND_TUTORIAL...)
--   strands    per heist: root, title, Lester's calls, mocaps, fees, the setups with their board level and variant
--   delays     how long before Lester offers the next heist
--   tunables   their tunables at the script defaults
--   missions   root id -> { name, heist (the finale's root), finale, cashValue, prepCutPercent, criticalPlayers }

Heist = Heist or {}
Heist.data = json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/heists.json'))
Heist.tunables = Heist.data.tunables
Heist.missions = Heist.data.missions

Heist.strandByRoot = {}
for _, strand in ipairs(Heist.data.strands) do Heist.strandByRoot[strand.root] = strand end

--- The strand (heist) a mission belongs to, or nil.
function Heist.strandOf(root)
    local m = Heist.missions[root]
    return m and Heist.strandByRoot[m.heist]
end
