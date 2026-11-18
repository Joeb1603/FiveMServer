-- Client-side state of our resources and the ones they lean on.
local names = { 'pd_core', 'CharacterCreator', 'pd_devbridge', 'ox_lib', 'ox_inventory', 'qbx_core', 'qbx_vehicles', 'illenium-appearance' }
local out = {}
for _, name in ipairs(names) do out[name] = GetResourceState(name) end
return out
