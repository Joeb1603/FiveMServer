-- What a heist mission pays one player: Rockstar's CALCULATE_HEIST_FINALE_CASH_REWARD and
-- CALCULATE_HEIST_PREP_CASH_REWARD (net_mission_controler_public.sch), step for step, on the numbers their own code
-- gave (data/heists.json). `exports.pd_heist:devPayoutCheck()` runs every row of their answers (data/payout_grid.json)
-- through these and must report no difference.

Payout = {}

local T = Heist.tunables

--- Their ROUND: the value as a 32-bit FLOAT, x.5 towards positive infinity.
local function round(x)
    return math.floor(string.unpack('<f', string.pack('<f', x)) + 0.5)
end

local DIFFICULTY = { easy = 'fheist_difficulty_easy', normal = 'fheist_difficulty_normal', hard = 'fheist_difficulty_hard' }

--- Which of their seven time periods a failed run that lasted `ms` falls in (1-7).
local function failPeriod(ms)
    for n = 1, 6 do
        if ms <= T['iHeist_Fail_Cash_time_period_' .. n] * 60000 then return n end
    end
    return 7
end

--- A finale's pay for one player.
--- o: root, difficulty ('easy' | 'normal' | 'hard'), pass, cut (their percentage of the take), replay (they have
--- completed this heist before, as leader for the leader and as crew for the crew), dropped (cash lost from the
--- bags), tripSkip (cost per player), elapsedMs, quickRestart.
--- Returns the cash and { maximumTake, actualTake, myTake } for the end screen.
function Payout.finale(o)
    local m = Heist.missions[o.root]
    local cash = round(m.cashValue * T[DIFFICULTY[o.difficulty or 'normal']])
    cash = math.max(cash, T.iEarnings_Heists_Finale_minimum_total_cash_take)
    cash = math.min(cash, T.iEarnings_Heists_Finale_maximum_total_cash_take)
    local shown = { maximumTake = cash }
    local f = cash + 0.0
    if o.pass then
        f = f - (o.tripSkip or 0) * m.criticalPlayers
        if (o.dropped or 0) > 0 then f = f - o.dropped end
        shown.actualTake = round(f)
        f = f * ((o.cut or 0) / 100)
        shown.myTake = round(f)
        f = f * (o.replay and T.fEarnings_Heists_Finale_replay_cash_reward or T.fEarnings_Heists_Finale_first_play_cash_reward)
        cash = round(f)
    else
        f = f * (T['fHeists_Finale_fail_Cash_percentage_period_' .. failPeriod(o.elapsedMs or 0)] / 100)
        cash = math.max(round(f), 500)
        if o.quickRestart then cash = 0 end
    end
    return math.max(cash, 0), shown
end

--- A setup's pay for one player (the leader gets nothing: they pay the crew out of the finale).
--- o: root, difficulty, pass, leader, repair (the heist vehicle's repair cost), tripSkip, elapsedMs, quickRestart.
function Payout.setup(o)
    local m = Heist.missions[o.root]
    local cash = math.min(m.cashValue, T.iheist_setup_cash_calculation_max_take)
    cash = round(cash * T[DIFFICULTY[o.difficulty or 'normal']])
    local f = (cash * m.prepCutPercent) / 100.0
    if o.pass then
        if o.leader then
            cash = 0
        else
            f = f - (o.tripSkip or 0)
            cash = round(f)
            if (o.repair or 0) > 0 then
                cash = cash - math.max(math.min(o.repair, T.imax_vehicle_repair_cost), T.imin_vehicle_repair_cost)
            end
        end
    else
        if o.leader then
            cash = 0
        else
            cash = round((T['iHeists_Prep_fail_Cash_percentage_period_' .. failPeriod(o.elapsedMs or 0)] / 100) * f)
        end
        if o.quickRestart then cash = 0 end
    end
    return math.max(cash, 0)
end
