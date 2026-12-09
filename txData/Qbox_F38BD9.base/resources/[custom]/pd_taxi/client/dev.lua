-- Dev: what the taxi script holds on this machine (read with devexec: exports.pd_taxi:devState()).

exports('devState', function()
    local M, L, W = TX.M, TX.L, TX.W
    local list = {}
    for n, d in ipairs(M.list) do
        local c = DoesBlipExist(d.blip) and GetBlipCoords(d.blip)
        list[n] = { sprite = c and GetBlipSprite(d.blip) or -1,
                    dist = c and math.floor(#(c - GetEntityCoords(PlayerPedId()))) or -1 }
    end
    return {
        me = TX.me, closest = TX.closest, taxis = TX.taxis(),
        L = { taxiNum = L.taxiNum, called = L.called, hailed = L.hailed, bits = L.bits, entering = L.entering,
              created = L.created, creation = L.creation and { x = L.creation.pos.x, y = L.creation.pos.y } or nil,
              ridingIn = L.ridingIn, doEndPhonecall = L.doEndPhonecall, epDone = L.epDone },
        M = { total = M.total, highlight = M.highlight, selected = M.selected, regenerate = M.regenerate, stage = M.stage,
              cam = M.cam ~= nil and M.cam and IsCamActive(M.cam), firstPerson = M.firstPerson, price = M.price,
              selectingAnother = M.selectingAnother, meter = M.obj ~= nil, zoom = GetFollowVehicleCamZoomLevel(),
              stored = M.storedCamSubMode, list = list },
        W = { stage = W.stage, cooldownMs = math.max(0, W.cooldownUntil - GetGameTimer()) },
        canCall = TX.ableToCall(),
    }
end)
