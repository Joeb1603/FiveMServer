-- Car mod shop M0 probe: what the plan assumes the game can answer.
-- python tools/fivem/devexec.py --file tools/fivem/snippets/carmod_probe.lua
local out = {}
local model = joaat(MODEL or 'sultan')
RequestModel(model)
local t = 0
while not HasModelLoaded(model) and t < 200 do Wait(10); t = t + 1 end
local veh = CreateVehicle(model, -2000.0, -2000.0, 900.0, 0.0, false, false)
FreezeEntityPosition(veh, true)
SetEntityVisible(veh, false, false)
SetEntityCollision(veh, false, false)
out.kits = GetNumModKits(veh)
SetVehicleModKit(veh, 0)
out.kitType = GetVehicleModKitType(veh)
out.wheelType = GetVehicleWheelType(veh)
out.class = GetVehicleClass(veh)
out.livery = GetVehicleLiveryCount(veh)
out.livery2 = GetVehicleRoofLiveryCount and GetVehicleRoofLiveryCount(veh) or nil
local slots = {}
for slot = 0, 49 do
    local n = GetNumVehicleMods(veh, slot)
    if n > 0 then
        local labels = {}
        for i = 0, math.min(n, 3) - 1 do labels[#labels + 1] = GetModTextLabel(veh, slot, i) end
        slots[tostring(slot)] = { n = n, name = GetModSlotName(veh, slot), labels = labels }
    end
end
out.slots = slots
local colours = {}
for kind = 0, 5 do colours[tostring(kind)] = GetNumModColors(kind, true) end
out.modColours = colours
SetVehicleModColor_1(veh, 1, 3, 0)
out.colName = GetVehicleModColor_1Name(veh, false)
local c1 = GetVehicleColours(veh)
out.colIndex = c1
out.allModels = #GetAllVehicleModels()
out.labels = {}
for _, l in ipairs({ 'CMOD_MOD_ENG', 'CMOD_ENG_0', 'CMOD_ARM_1', 'CMOD_COL0_0', 'CMM_MOD_ST1', 'CMOD_MOD_TUR', 'CMOD_HRN_0', 'CMOD_WIN_0', 'CMOD_NEON_0', 'HORN_TRUK', 'MO_HOR', 'CMOD_MOD_BRA', 'LSC_TITLE', 'CMOD_SHP_LSC' }) do
    out.labels[l] = DoesTextLabelExist(l) and GetLabelText(l) or false
end
RequestStreamedTextureDict('shopui_title_carmod', false)
RequestStreamedTextureDict('shopui_title_carmod2', false)
RequestStreamedTextureDict('shopui_title_supermod', false)
Wait(500)
out.banner = HasStreamedTextureDictLoaded('shopui_title_carmod')
out.banner2 = HasStreamedTextureDictLoaded('shopui_title_carmod2')
DeleteEntity(veh)
SetModelAsNoLongerNeeded(model)
return out
