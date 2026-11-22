-- Client: draw a scaleform movie (MOVIE) full screen for DUR seconds after CALLS (as heist_board_calls.lua's).
-- To see what a movie draws at all. MOVIE_2D.state says how far it got. SETTLE: frames drawn before the first call
-- (10); each call goes in a frame of its own.
local movie = MOVIE or 'heist_pre'
local dur = (DUR or 8) * 1000
local calls = CALLS or {}
MOVIE, DUR, CALLS = nil, nil, nil
MOVIE_2D = { state = 'loading' }
CreateThread(function()
    local b = RequestScaleformMovie(movie)
    local t = GetGameTimer()
    while not HasScaleformMovieLoaded(b) do
        if GetGameTimer() - t > 8000 then MOVIE_2D.state = 'load timeout' return end
        Wait(0)
    end
    for _ = 1, (SETTLE or 10) do                 -- a few frames drawn before the first call
        DrawScaleformMovieFullscreen(b, 255, 255, 255, 255, 0)
        Wait(0)
    end
    for _, c in ipairs(calls) do
        DrawScaleformMovieFullscreen(b, 255, 255, 255, 255, 0)
        Wait(0)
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
    MOVIE_2D.state = 'drawing'
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < dur do
        DrawScaleformMovieFullscreen(b, 255, 255, 255, 255, 0)
        Wait(0)
    end
    SetScaleformMovieAsNoLongerNeeded(b)
    MOVIE_2D.state = 'done'
end)
return 'drawing ' .. movie
