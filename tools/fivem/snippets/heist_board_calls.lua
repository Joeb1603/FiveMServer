-- Client: draw heist_pre (or BOARD) in property 1's heist room for DUR seconds after running CALLS on it, a list of
-- { method, args... } (args: numbers, booleans, strings as text labels, {tex=} for a texture name, {player=} for
-- literal text). With the board camera on. BPOS moves the board, NOMAP leaves the map out. For trying the planning board's calls one by one.
local board = BOARD or 'heist_pre'
local dur = (DUR or 8) * 1000
local calls = CALLS or {}
local bpos, mpos = BPOS or vec3(-781.5, 327.125, 209.35), vec3(-779.605, 327.125, 209.345)
local nomap = NOMAP
BOARD, DUR, CALLS, BPOS, NOMAP = nil, nil, nil, nil, nil
local cam = vec3(-781.8206, 330.0332, 208.1489)
local look = vec3(-780.55, 327.125, 208.2)
BOARD_CALLS = { state = 'loading' }
CreateThread(function()
    local b = RequestScaleformMovie(board)
    local m = RequestScaleformMovie('heistmap_mp')
    while not (HasScaleformMovieLoaded(b) and HasScaleformMovieLoaded(m)) do Wait(0) end
    for _, c in ipairs(calls) do
        BeginScaleformMovieMethod(b, c[1])
        for i = 2, #c do
            local v = c[i]
            if type(v) == 'number' then
                if math.type(v) == 'integer' then ScaleformMovieMethodAddParamInt(v) else ScaleformMovieMethodAddParamFloat(v) end
            elseif type(v) == 'boolean' then ScaleformMovieMethodAddParamBool(v)
            elseif type(v) == 'table' and v.tex then ScaleformMovieMethodAddParamTextureNameString(v.tex)
            elseif type(v) == 'table' and v.player then ScaleformMovieMethodAddParamPlayerNameString(v.player)
            else BeginTextCommandScaleformString(v) EndTextCommandScaleformString() end
        end
        EndScaleformMovieMethod()
    end
    local c = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cam.x, cam.y, cam.z, 0.0, 0.0, 0.0, 50.0, false, 0)
    PointCamAtCoord(c, look.x, look.y, look.z)
    SetCamActive(c, true)
    RenderScriptCams(true, false, 0, true, false)
    BOARD_CALLS.state = 'drawing'
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < dur do
        SetEntityLocallyInvisible(PlayerPedId())
        DrawScaleformMovie_3d(b, bpos.x, bpos.y, bpos.z, 180.0, -180.0, 0.0, 1.0, 1.0, 1.0, 4.025, 2.300, 1.0, 2)
        if not nomap then DrawScaleformMovie_3d(m, mpos.x, mpos.y, mpos.z, 180.0, -180.0, 0.0, 1.0, 1.0, 1.0, 3.815, 2.270, 1.0, 2) end
        Wait(0)
    end
    RenderScriptCams(false, false, 0, true, false)
    DestroyCam(c, false)
    SetScaleformMovieAsNoLongerNeeded(b)
    SetScaleformMovieAsNoLongerNeeded(m)
    BOARD_CALLS.state = 'done'
end)
return 'drawing'
