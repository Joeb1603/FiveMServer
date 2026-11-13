-- DEV: top-down camera over a point for a few seconds, with coloured markers at candidate spots, so a
-- screenshot taken meanwhile shows the room layout. Set CENTER / SPOTS / HEIGHT / SECONDS before running
-- (devexec.py --file prepends nothing, so edit the defaults or wrap it).
local center = TOPDOWN_CENTER or GetEntityCoords(PlayerPedId())
local spots = TOPDOWN_SPOTS or {}
local height = TOPDOWN_HEIGHT or 7.0
local seconds = TOPDOWN_SECONDS or 6
local colours = { { 255, 0, 0 }, { 0, 255, 0 }, { 0, 120, 255 }, { 255, 255, 0 }, { 255, 0, 255 }, { 0, 255, 255 } }

local cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', center.x, center.y, center.z + height, -89.0, 0.0,
    TOPDOWN_YAW or 0.0, TOPDOWN_FOV or 70.0, false, 0)
SetCamActive(cam, true)
RenderScriptCams(true, false, 0, true, false)
local stop = GetGameTimer() + seconds * 1000
CreateThread(function()
    while GetGameTimer() < stop do
        for i, s in ipairs(spots) do
            local c = colours[(i - 1) % #colours + 1]
            DrawMarker(1, s.x, s.y, s.z - 0.98, 0, 0, 0, 0, 0, 0, 0.6, 0.6, 0.4, c[1], c[2], c[3], 220, false, false, 2, false, nil, nil, false)
        end
        Wait(0)
    end
    RenderScriptCams(false, false, 0, true, false)
    DestroyCam(cam, false)
end)
return 'camera up for ' .. seconds .. 's'
