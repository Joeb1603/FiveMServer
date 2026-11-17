-- Dev hooks for tools/property/drive.py and devexec (nothing here is reachable by a player).

exports('devState', function()
    local me = Prop.me
    return {
        stage = me.stage, property = me.property, part = me.part, entrance = me.entrance,
        owned = LocalPlayer.state.pdOwned, inside = LocalPlayer.state.pdProperty,
        menu = Menu.current and { id = Menu.current.id, title = Menu.current.title, index = Menu.current.index } or false,
        coords = GetEntityCoords(PlayerPedId()), interior = GetInteriorFromEntity(PlayerPedId()),
        version = Prop.version,
    }
end)

--- Go into an owned property as if the player had walked in (part 'house' or 'garage').
exports('devEnter', function(property, entrance, part)
    CreateThread(function() Prop.enter(tonumber(property), tonumber(entrance) or 0, part or 'house') end)
    return true
end)

--- Open the exit menu wherever the player stands inside.
exports('devExitMenu', function()
    if Prop.me.stage ~= 'inside' then return false end
    -- On a thread of this resource: opening the C# menu from inside another resource's export call crashed the
    -- game (poppedRuntime == runtime, as the barber's bridge found).
    CreateThread(function() TriggerEvent('pd_property:client:devExitMenu') end)
    return true
end)

--- What the drive-in check sees for a property's entrance with the car the player is in.
exports('devDriveCheck', function(property, entrance)
    local ent = Prop.entrances(tonumber(property))[(tonumber(entrance) or 0) + 1]
    local veh = GetVehiclePedIsIn(PlayerPedId(), false)
    if not ent or veh == 0 then return { error = 'no entrance or no car' } end
    local l = ent.locatedetails
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local front = GetOffsetFromEntityInWorldCoords(veh, 0.0, max.y, (min.z + max.z) / 2)
    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
    return {
        into = Prop.drivingInto(veh, ent), front = front, a = a, b = b, width = l.fwidth, heading = GetEntityHeading(veh),
        enter = l.fenterheading, frontIn = IsPointInAngledArea(front.x, front.y, front.z, a.x, a.y, a.z, b.x, b.y, b.z, l.fwidth + 0.0, false, true),
        dist = #(GetEntityCoords(PlayerPedId()) - Prop.vec(ent.ventrancemarkerloc)), stage = Prop.me.stage,
        logged = LocalPlayer.state.isLoggedIn, cooldown = (Prop.me.buzzerCooldown or 0) - GetGameTimer(),
    }
end)

--- Stand by a building's entrance (their entrance marker), facing the way in.
exports('devGoto', function(property, entrance)
    local ent = Prop.entrances(tonumber(property))[(tonumber(entrance) or 0) + 1]
    if not ent then return false end
    local pos = Prop.vec(ent.vbuzzerloc)
    Prop.warp(pos + vector3(0.0, 0.0, 0.5), ent.locatedetails.fenterheading)
    return { x = pos.x, y = pos.y, z = pos.z }
end)

-- Dev: call one of pd_property's server callbacks as this client would (refusal snippets, devexec).
exports('devCallback', function(name, ...)
    if type(name) ~= 'string' or not name:find('^pd_property:') then return nil end
    return lib.callback.await(name, false, ...)
end)

