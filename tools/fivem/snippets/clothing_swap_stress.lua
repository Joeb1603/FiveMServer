-- DEV: how fast can garments be swapped on a ped before the game falls over? On build 3889 tools/clothing/wearable.py
-- crashed it (ERR_GEN_MAP in SetPedComponentVariation) when it set a few hundred garments within one frame: each
-- set queues a streaming request for that drawable and texture, and the crash logs showed ~3,000 requests waiting.
-- This swaps SWAP_SLOTS (default tops, trousers, shoes) on the player to random garments, PER_FRAME swaps a frame,
-- for SECONDS, then puts the look back. Runs in a thread: read SWAP_STRESS afterwards (`return SWAP_STRESS`).
-- The settings are globals set by a devexec call before this one.
-- A shop changes at most one row per key press (about one look every 100-200 ms while a key is held).
-- LOCAL_PED=true swaps on a local (not networked) freemode ped next to the player instead, like the audit studio's
-- and the tattoo and barber clones; IN_ORDER=true walks every drawable and colour in turn (wearable.py's order).
local perFrame, seconds, slots = PER_FRAME or 3, SECONDS or 30, SWAP_SLOTS or { 11, 4, 6 }
-- CLOSE_CAM=true looks at the ped from a scripted camera 1.2 m away, as the audit studio and the shops do (up close
-- the game streams each garment's high-detail version as well).
local localPed, inOrder, closeCam = LOCAL_PED, IN_ORDER, CLOSE_CAM
PER_FRAME, SECONDS, SWAP_SLOTS, LOCAL_PED, IN_ORDER, CLOSE_CAM = nil, nil, nil, nil, nil, nil
SWAP_STRESS = { running = true, swaps = 0, frames = 0 }
local out = SWAP_STRESS
CreateThread(function()
    local ped = PlayerPedId()
    if localPed then
        local model = GetEntityModel(ped)
        RequestModel(model)
        while not HasModelLoaded(model) do Wait(0) end
        local c = GetOffsetFromEntityInWorldCoords(ped, 0.0, 2.0, 0.0)
        ped = CreatePed(4, model, c.x, c.y, c.z, 0.0, false, false)
        FreezeEntityPosition(ped, true)
        SetModelAsNoLongerNeeded(model)
        out.localPed = true
    end
    local cam
    if closeCam then
        local c = GetOffsetFromEntityInWorldCoords(ped, 0.0, 1.2, 0.3)
        cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
        SetCamCoord(cam, c.x, c.y, c.z)
        local look = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.0, 0.3)
        PointCamAtCoord(cam, look.x, look.y, look.z)
        SetCamFov(cam, 40.0)
        RenderScriptCams(true, false, 0, true, false)
        Wait(500)
    end
    local order = { s = 1, d = 0, t = 0 }
    local saved = {}
    for _, s in ipairs(slots) do
        saved[s] = { GetPedDrawableVariation(ped, s), GetPedTextureVariation(ped, s), GetPedPaletteVariation(ped, s) }
    end
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < seconds * 1000 do
        for _ = 1, perFrame do
            local s, d, t
            if inOrder then
                s, d, t = slots[order.s], order.d, order.t
                order.t = order.t + 1
                if order.t >= GetNumberOfPedTextureVariations(ped, s, d) then
                    order.t, order.d = 0, order.d + 1
                    if order.d >= GetNumberOfPedDrawableVariations(ped, s) then order.d, order.s = 0, order.s % #slots + 1 end
                end
            else
                s = slots[math.random(#slots)]
                d = math.random(0, GetNumberOfPedDrawableVariations(ped, s) - 1)
                t = math.random(0, math.max(0, GetNumberOfPedTextureVariations(ped, s, d) - 1))
            end
            SetPedComponentVariation(ped, s, d, t, 0)
            out.swaps = out.swaps + 1
        end
        out.frames = out.frames + 1
        Wait(0)
    end
    if cam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(cam, false)
    end
    if localPed then DeletePed(ped) else
        for s, v in pairs(saved) do SetPedComponentVariation(ped, s, v[1], v[2], v[3]) end
    end
    out.running = false
    out.ms = GetGameTimer() - t0
end)
return 'started'
