-- M0 (heists): draw Rockstar's planning-board movies in 3D in a high-end apartment's heist room, as their
-- MAINTAIN_HEIST_BACKGROUND_BOARD does (net_heists_common.sch): DRAW_SCALEFORM_MOVIE_3D(movie, pos, rot,
-- <<1,1,1>>, <<4.025, 2.300, 1.0>>) for the board and <<3.815, 2.270, 1.0>> for the map (HEIST_MAP_WORLD_SIZE_*).
-- Prefix: BOARD='heist_pre' (or 'heist_mp'), DUR=seconds (default 12), and the positions (property 1's by default,
-- elements 142/143 of the high-end base shell, rotation 180,-180,0). A script camera at their vcampos_board looks
-- at the board meanwhile. Runs in a thread; returns at once. HEIST_BOARD.gaps counts frames that didn't draw.
local board = BOARD or 'heist_pre'
local dur = (DUR or 12) * 1000
local bpos, mpos = BPOS or vec3(-781.5, 327.125, 209.35), MPOS or vec3(-779.605, 327.125, 209.345)
local rot = ROT or vec3(180.0, -180.0, 0.0)
local cam = CAM or vec3(-781.8206, 330.0332, 208.1489)
local look = LOOK or vec3(-780.55, 327.125, 208.2) -- what the camera points at
local nodraw = NODRAW
BOARD, DUR, BPOS, MPOS, ROT, CAM, LOOK, NODRAW = nil, nil, nil, nil, nil, nil, nil, nil

HEIST_BOARD = { state = 'loading', gaps = 0 }
local H = HEIST_BOARD
CreateThread(function()
    local b = RequestScaleformMovie(board)
    local m = RequestScaleformMovie('heistmap_mp')
    local t = GetGameTimer()
    while not (HasScaleformMovieLoaded(b) and HasScaleformMovieLoaded(m)) do
        if GetGameTimer() - t > 10000 then H.state = 'load timeout'; return end
        Wait(0)
    end
    H.state = 'drawing'
    local c = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cam.x, cam.y, cam.z, 0.0, 0.0, 0.0, 50.0, false, 0)
    PointCamAtCoord(c, look.x, look.y, look.z)
    SetCamActive(c, true)
    RenderScriptCams(true, false, 0, true, false)
    local t0, last = GetGameTimer(), GetFrameCount()
    while GetGameTimer() - t0 < dur do
        local f = GetFrameCount()
        if f - last > 1 then H.gaps = H.gaps + (f - last - 1) end
        last = f
        if not nodraw then
            DrawScaleformMovie_3d(b, bpos.x, bpos.y, bpos.z, rot.x, rot.y, rot.z, 1.0, 1.0, 1.0, 4.025, 2.300, 1.0, 2)
            DrawScaleformMovie_3d(m, mpos.x, mpos.y, mpos.z, rot.x, rot.y, rot.z, 1.0, 1.0, 1.0, 3.815, 2.270, 1.0, 2)
        end
        Wait(0)
    end
    RenderScriptCams(false, false, 0, true, false)
    DestroyCam(c, false)
    SetScaleformMovieAsNoLongerNeeded(b)
    SetScaleformMovieAsNoLongerNeeded(m)
    H.state = 'done'
end)
return 'drawing ' .. board
