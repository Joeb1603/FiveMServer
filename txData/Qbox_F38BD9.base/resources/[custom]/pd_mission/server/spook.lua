-- The mission's guards noticing the crew, as Rockstar's controller has it (FM_Mission_Controller_Peds_Brain.sch
-- TRIGGER_AGGRO_SERVERDATA_ON_PED, PROCESS_SERVER_PED_AGGRO_SETTING_DATA, ALERT_ALL_AGGRO_PEDS, and the countdown in
-- its per-ped loop and in FM_Mission_Controller_Rules.sch). A ped with `aggro` (tools/heist/build.py ped_aggro) notices for
-- itself (client/spook.lua says so); once it has, the run fails for the team it watches for on the rules it does, at once
-- or after 3.5 s and 3 s more if it is still alive (time to silence it), or all such peds are alerted, wherever they are.
-- Ours: what a bot gives away alerts them but fails nobody (the crew's bots can't creep: a player would lose the run to one).

Spook = {}

local NOTICE_MS, FAIL_MS, SLACK_MS = 3500, 3000, 500
local MAX_RULES = Mission.MAX_RULES

local function dataOf(s, i) return s.mission.peds[i + 1] end

--- Their SHOULD_AGRO_FAIL_FOR_TEAM: does this ped watch for this team on the rule it is at?
local function watches(s, i, t)
    local d = dataOf(s, i)
    local r = s.rule[t]
    if not d or not d.aggro or not r or r >= MAX_RULES then return false end
    return Mission.aggroOn(d.aggro, t, r, s.midpoint[t] ~= nil and s.midpoint[t][r] == true)
end

local function living(s, i)
    local e = s.ents.peds[i]
    -- (not by its health alone: this server can read a living ped's as 0 all its life, server/rules.lua entityGone)
    return e and DoesEntityExist(e) and not Rules.gone(s, 'peds', i) and e or nil
end

local function state(s)
    s.spook = s.spook or { peds = {}, since = {}, slack = {}, doomed = {} }
    return s.spook
end

local function fail(s, t, i)
    local by = state(s).peds[i] or {}
    local name = dataOf(s, i).aggro.name
    s.failedBy = by.src and { id = by.src, name = s:actorName(by.src) } or nil
    if s.failedBy or name then
        s.failedBy = s.failedBy or {}
        s.failedBy.ped = name
    end
    Rules.fail(s, t, by.body and (name and 'WBODYCUST' or 'WBODYAGGR') or (name and 'WAGGROCUST' or 'WAGGROPED'))
end

local alertAll

--- What a noticing ped does to one team. True when it failed the run.
local function setFor(s, i, t)
    local st, a = state(s), dataOf(s, i).aggro
    if a.delay then
        st.since[t] = st.since[t] or GetGameTimer()
        return false
    end
    s:aggroedOn(t)
    if a.fails and not st.peds[i].bot then
        fail(s, t, i)
        return true
    end
    return false
end

--- Marks the ped and tells whom it concerns. True when it failed the run.
local function trigger(s, i, by)
    local st = state(s)
    if st.peds[i] then return false end
    st.peds[i] = by
    local e = s.ents.peds[i]
    if e and DoesEntityExist(e) then
        Entity(e).state:set('pdAggro', true, true)
        if living(s, i) and not s.collected[i] then Brain.aggroed(s, i, e) end
    end
    s.aggro = true
    s:log('ped %d noticed (%s%s)', i, by.why or '?', by.src and ', ' .. tostring(s:actorName(by.src)) or '')
    s:broadcast()
    for t = 0, s.mission.teamCount - 1 do
        if watches(s, i, t) then
            if setFor(s, i, t) then return true end
            local a = dataOf(s, i).aggro
            if a.all and not a.delay and alertAll(s, t, by) then return true end
        end
    end
    return false
end

function alertAll(s, t, by)
    for idx, d in ipairs(s.mission.peds) do
        local i = idx - 1
        if d.aggro and not d.aggro.deaf and not state(s).peds[i] and watches(s, i, t) and living(s, i) then
            if trigger(s, i, { why = 'told', src = by.src, bot = by.bot, body = by.body }) then return true end
        end
    end
    return false
end

--- A ped noticed: `why` as client/spook.lua names it, `src` who gave it away (a player, a bot's negative id, or nil).
function Spook.noticed(s, i, why, src)
    if s.phase ~= 'running' or state(s).peds[i] then return end
    local d = dataOf(s, i)
    if not d or not d.aggro then return end
    local any = false
    for t = 0, s.mission.teamCount - 1 do any = any or watches(s, i, t) end
    if not any or not (living(s, i) or d.aggro.hurt) then return end
    trigger(s, i, { why = why, src = src, bot = (src or 0) < 0, body = why == 'body' })
end

--- One made after the alarm (a retry, a later wave): nothing of the ped before it.
function Spook.made(s, i)
    if s.spook then s.spook.peds[i] = nil end
end

local function delayedLeft(s, t, noticedOnly)
    for idx, d in ipairs(s.mission.peds) do
        local i = idx - 1
        if d.aggro and d.aggro.delay and (not noticedOnly or state(s).peds[i]) and watches(s, i, t) and living(s, i) then return i end
    end
end

--- Every tick of the rules. True when it failed the run.
function Spook.tick(s)
    local st = state(s)
    local now = GetGameTimer()
    -- The dead: one that would have failed the run is silenced.
    for i, by in pairs(st.peds) do
        if not by.gone and s.ents.peds[i] and not living(s, i) then
            by.gone = true
            for t = 0, s.mission.teamCount - 1 do
                if st.since[t] and not st.doomed[t] and watches(s, i, t) then
                    if delayedLeft(s, t, true) then st.slack[t] = (st.slack[t] or 0) + SLACK_MS
                    else st.since[t], st.slack[t] = nil, nil end
                end
            end
        end
    end
    for t = 0, s.mission.teamCount - 1 do
        if st.since[t] and not st.doomed[t] then
            if now - st.since[t] > NOTICE_MS + (st.slack[t] or 0) then
                for idx, d in ipairs(s.mission.peds) do
                    local i = idx - 1
                    local by = st.peds[i]
                    if by and not by.gone and d.aggro and d.aggro.delay and watches(s, i, t) and living(s, i) then
                        s:aggroedOn(t)
                        if d.aggro.all and alertAll(s, t, by) then return true end
                        if d.aggro.fails and not by.bot then
                            st.doomed[t], st.since[t] = i, now
                            break
                        end
                        st.since[t] = nil
                    end
                end
            end
        elseif st.doomed[t] and now - st.since[t] >= FAIL_MS then
            if delayedLeft(s, t, false) then
                fail(s, t, st.doomed[t])
                return true
            end
            st.doomed[t], st.since[t], st.slack[t] = nil, nil, nil
        end
    end
    return false
end
