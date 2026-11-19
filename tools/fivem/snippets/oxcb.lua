-- Client: call any ox_lib server callback from the dev bridge (which has no ox_lib), the way lib.callback.await
-- sends it (ox_lib/imports/callback/client.lua: '__ox_cb_<event>' with this resource's name and a key; the answer
-- comes back on '__ox_cb_<this resource>'). For refusal tests of callbacks with no dev hook.
-- Set the globals first: OXCB_EVENT = 'pd_carmod:repair'  OXCB_ARGS = { 5000, 5000 }  then run this file.
local event, args = OXCB_EVENT, OXCB_ARGS or {}
OXCB_EVENT, OXCB_ARGS = nil, nil
if not OXCB_HANDLER then
    OXCB_ANSWERS = {}
    OXCB_HANDLER = RegisterNetEvent('__ox_cb_' .. GetCurrentResourceName(), function(key, ...)
        OXCB_ANSWERS[key] = table.pack(...)
    end)
end
local key = ('%s:%d'):format(event, math.random(0, 100000))
TriggerServerEvent('ox_lib:validateCallback', event, GetCurrentResourceName(), key)
TriggerServerEvent('__ox_cb_' .. event, GetCurrentResourceName(), key, table.unpack(args))
local deadline = GetGameTimer() + 10000
while not OXCB_ANSWERS[key] and GetGameTimer() < deadline do Wait(50) end
local answer = OXCB_ANSWERS[key]
OXCB_ANSWERS[key] = nil
return answer or 'timeout'
