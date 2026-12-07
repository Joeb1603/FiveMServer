-- DEV: score the dent recipe on garage cars (inside the garage): for each car id in IDS (default every dented
-- garage car), pd_property's devDamage('trial') against its saved dents (mean / bias / worst mm, total wanted and
-- got, hits, rounds). Prefix TUNE={ F0 = 1.5, GROW = 2 } to try the hit model's settings. In a thread: read the
-- result with a second call, `return _G.DENT_TRIAL`.
local ids, tune = IDS, TUNE
_G.IDS, _G.TUNE = nil, nil
_G.DENT_TRIAL = { state = 'running' }
CreateThread(function()
    local out = {}
    if tune then out.tune = exports.pd_property:devDamage('tune', nil, tune) end
    for _, v in ipairs(GetGamePool('CVehicle')) do
        local id = Entity(v).state.vehicleid
        local st = Entity(v).state.pdGarageCar
        local s = st and st.props and st.props.pdDamage
        local want = not ids
        for _, i in ipairs(ids or {}) do if i == id then want = true end end
        if want and s and type(s.dents) == 'table' and #s.dents > 0 then
            local r = exports.pd_property:devDamage('trial', VehToNet(v), s.dents)
            r.trace = nil
            out[GetDisplayNameFromVehicleModel(GetEntityModel(v)) .. id] = r
        end
    end
    out.state = 'done'
    _G.DENT_TRIAL = out
end)
return 'started'
