-- Which particle asset holds an effect: starts it from each asset in ASSETS in front of the player and
-- reports whether a looped handle exists. Prefix: FX='ent_amb_shower' ASSETS={'core','scr_mp_house'} OFF=nil
FX = FX or 'ent_amb_shower'
ASSETS = ASSETS or { 'core', 'scr_mp_house', 'scr_safehouse' }
_G.ptfxProbe = _G.ptfxProbe or {}
for _, h in ipairs(_G.ptfxProbe) do StopParticleFxLooped(h, false) end
_G.ptfxProbe = {}
if OFF then return 'off' end
local ped = PlayerPedId()
local out = {}
for i, a in ipairs(ASSETS) do
    RequestNamedPtfxAsset(a)
    local t = GetGameTimer() + 4000
    while not HasNamedPtfxAssetLoaded(a) and GetGameTimer() < t do Wait(0) end
    local p = GetOffsetFromEntityInWorldCoords(ped, (i - 2) * 1.5, 2.5, 1.5)
    UseParticleFxAsset(a)
    local h = StartParticleFxLoopedAtCoord(FX, p.x, p.y, p.z, -45.0, 0.0, 0.0, 1.0, false, false, false, true)
    _G.ptfxProbe[#_G.ptfxProbe + 1] = h
    out[a] = { loaded = HasNamedPtfxAssetLoaded(a) == 1 or HasNamedPtfxAssetLoaded(a) == true, handle = h,
               exists = h ~= 0 and DoesParticleFxLoopedExist(h) }
end
return out
