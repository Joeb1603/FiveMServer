-- Dev: which HUD component draws the cash change pop-up ("+$1")? Adds $1 to the wallet stat and back (as a money
-- change does), hiding the components in HIDE (prefix HIDE={ 13, 20 }) every frame for 4 s. Screenshot meanwhile.
local W = joaat('MP0_WALLET_BALANCE')
local _, cash = StatGetInt(W, -1)
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 4000 do
        for _, c in ipairs(HIDE or {}) do HideHudComponentThisFrame(c) end
        Wait(0)
    end
end)
StatSetInt(W, cash + 1, true)
Wait(1000)
StatSetInt(W, cash, true)
return cash
