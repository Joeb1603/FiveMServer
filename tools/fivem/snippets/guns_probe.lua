-- M0 probe for pd_guns: checks what the plan assumes about the game (labels, DLC weapon natives,
-- weapon objects, HUD stats, banner texture). Read-only apart from a temporary local object.
--   python tools/fivem/devexec.py --file tools/fivem/snippets/guns_probe.lua
local out = {}

-- 1. Text labels: the shop's own text block, then weapon / attachment labels.
out.labelsBefore = { GS_TITLE_0 = GetLabelText('GS_TITLE_0'), WT_PIST = GetLabelText('WT_PIST') }
local slot
for s = 0, 9 do
    if not HasAdditionalTextLoaded(s) then slot = s break end
end
out.textSlot = slot
if slot then
    RequestAdditionalText('GUN_MNU', slot)
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded('GUN_MNU', slot) and GetGameTimer() < deadline do Wait(0) end
    out.textLoaded = HasThisAdditionalTextLoaded('GUN_MNU', slot)
end
local labels = {}
for _, l in ipairs({ 'GS_TITLE_0', 'GS_TITLE_1', 'GS_TITLE_2', 'GS_TITLE_3', 'GS_BROWSE_W', 'GS_BROWSE_A', 'GS_COST', 'GS_FULL',
    'GS_EQUIP', 'GS_BUY_A', 'WT_PIST', 'WTD_PIST', 'WT_CARBINERIFLE', 'WT_RIFLE_CBN', 'WTD_RIFLE_CBN', 'WCT_CLIP2', 'WCD_CLIP2',
    'WCT_SUPP', 'WCT_FLASH', 'WCT_TINT_0', 'WCT_TINT_1', 'WM_TINT0', 'WM_TINT1', 'ITEM_BUY', 'ITEM_SELECT', 'ITEM_BACK',
    'S_G_01', 'BLIP_110', 'GS_NONE', 'GS_FREE', 'WT_ARMOUR', 'WTD_ARMOUR', 'WT_BA_0', 'WT_BA_1' }) do
    labels[l] = GetLabelText(l)
end
out.labels = labels

-- 2. DLC weapon natives.
out.dlcWeapons = GetNumDlcWeapons()
local function int(buf, offset) return (string.unpack('<i4', buf, offset + 1)) end
local function str(buf, offset) return (buf:sub(offset + 1, offset + 32):match('^[^%z]*')) end
local sample = {}
for i = 0, math.min(out.dlcWeapons - 1, 5) do
    local buf = string.rep('\0', 256)
    local ok = Citizen.InvokeNative(0x79923CD21BECE14E, i, buf, Citizen.ReturnResultAnyway())
    sample[#sample + 1] = { ok = ok, name = int(buf, 8) & 0xFFFFFFFF, id = int(buf, 16), cost = int(buf, 24), ammoCost = int(buf, 32),
        ammoType = int(buf, 40) & 0xFFFFFFFF, clip = int(buf, 48), label = str(buf, 56), desc = str(buf, 88), tt = str(buf, 120),
        upper = str(buf, 152), comps = GetNumDlcWeaponComponents(i) }
end
out.dlcSample = sample
local cbuf = string.rep('\0', 256)
local cok = Citizen.InvokeNative(0x6CF598A2957C2BF8, 0, 0, cbuf, Citizen.ReturnResultAnyway())
out.dlcComp = { ok = cok, modType = int(cbuf, 0) & 0xFFFFFFFF, isDefault = int(cbuf, 8), name = int(cbuf, 24) & 0xFFFFFFFF, cost = int(cbuf, 40),
    label = str(cbuf, 48), desc = str(cbuf, 80) }

-- 3. HUD stats.
local hbuf = string.rep('\0', 64)
local hok = Citizen.InvokeNative(0xD92C739EE34C9EBA, joaat('WEAPON_PISTOL'), hbuf, Citizen.ReturnResultAnyway())
out.hud = { ok = hok, damage = int(hbuf, 0), speed = int(hbuf, 8), capacity = int(hbuf, 16), accuracy = int(hbuf, 24), range = int(hbuf, 32) }

-- 4. A weapon object with an attachment and a tint.
local ped = PlayerPedId()
local at = GetOffsetFromEntityInWorldCoords(ped, 0.0, 1.0, 0.5)
local weapon = joaat('WEAPON_CARBINERIFLE')
RequestWeaponAsset(weapon, 31, 0)
local deadline = GetGameTimer() + 5000
while not HasWeaponAssetLoaded(weapon) and GetGameTimer() < deadline do Wait(0) end
local obj = CreateWeaponObject(weapon, 1, at.x, at.y, at.z, true, 1.0, 0)
out.weaponObject = { asset = HasWeaponAssetLoaded(weapon), exists = DoesEntityExist(obj), model = GetEntityModel(obj),
    typeModel = GetWeapontypeModel(weapon) }
if DoesEntityExist(obj) then
    local comp = joaat('COMPONENT_AT_SCOPE_MEDIUM')
    local model = GetWeaponComponentTypeModel(comp)
    RequestModel(model)
    deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
    GiveWeaponComponentToWeaponObject(obj, comp)
    SetWeaponObjectTintIndex(obj, 2)
    Wait(200)
    out.weaponObject.hasComp = HasWeaponGotWeaponComponent(obj, comp)
    out.weaponObject.tint = GetWeaponObjectTintIndex(obj)
    out.weaponObject.tintCount = GetWeaponTintCount(weapon)
    DeleteEntity(obj)
end

-- 5. Banner texture.
RequestStreamedTextureDict('shopui_title_gunclub', false)
deadline = GetGameTimer() + 3000
while not HasStreamedTextureDictLoaded('shopui_title_gunclub') and GetGameTimer() < deadline do Wait(0) end
out.banner = HasStreamedTextureDictLoaded('shopui_title_gunclub')

-- 6. Weapon facts used by the dump.
out.pistol = { group = GetWeapontypeGroup(joaat('WEAPON_PISTOL')), clip = GetWeaponClipSize(joaat('WEAPON_PISTOL')),
    ammoType = GetPedAmmoTypeFromWeapon(ped, joaat('WEAPON_PISTOL')), valid = IsWeaponValid(joaat('WEAPON_PISTOL')),
    takes = DoesWeaponTakeWeaponComponent(joaat('WEAPON_PISTOL'), joaat('COMPONENT_PISTOL_CLIP_02')),
    build = GetGameBuildNumber() }
local okMax, maxAmmo = GetMaxAmmo(ped, joaat('WEAPON_PISTOL'))
out.pistol.maxAmmo = { okMax, maxAmmo }

if slot then ClearAdditionalText(slot, true) end
return out
