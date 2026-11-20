-- Dev hooks (devexec, console).

local DIFF = { DIFF_EASY = 'easy', DIFF_NORMAL = 'normal', DIFF_HARD = 'hard' }

--- Every row of Rockstar's own payout answers (data/payout_grid.json, written by tools/heist/build.py) through our
--- port. Returns { rows, wrong, examples }: wrong must be 0.
exports('devPayoutCheck', function()
    local grid = json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/payout_grid.json'))
    local rows, wrong, examples = 0, 0, {}
    local function check(kind, mission, row, got, shown)
        rows = rows + 1
        local bad = got ~= row.cash
        if shown and row.pass then
            bad = bad or shown.maximumTake ~= row.maximumTake or shown.actualTake ~= row.actualTake or shown.myTake ~= row.myTake
        end
        if bad then
            wrong = wrong + 1
            if #examples < 10 then examples[#examples + 1] = { kind = kind, mission = mission.name, row = row, got = got, shown = shown } end
        end
    end
    for _, mission in ipairs(grid.finale) do
        for _, row in ipairs(mission.rows) do
            local got, shown = Payout.finale({ root = mission.root, difficulty = DIFF[row.difficulty], pass = row.pass, cut = row.cut,
                                               replay = row.replay, dropped = row.dropped, elapsedMs = (row.minutes or 10) * 60000 })
            check('finale', mission, row, got, shown)
        end
    end
    for _, mission in ipairs(grid.setup) do
        for _, row in ipairs(mission.rows) do
            local got = Payout.setup({ root = mission.root, difficulty = DIFF[row.difficulty], pass = row.pass, leader = row.leader,
                                       repair = row.repair, elapsedMs = (row.minutes or 10) * 60000 })
            check('setup', mission, row, got)
        end
    end
    return { rows = rows, wrong = wrong, examples = examples }
end)
