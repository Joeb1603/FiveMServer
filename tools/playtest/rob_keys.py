"""A whole robbery with real buttons: aim (nothing yet), E, wait for the till, out into the open, down, up, and let go.
rob_keys.py keys|pad POST [--record]      (pad: from .venv; about 55 s; the first E by the counter takes the bag, the second sends the clerk out; the game window must stay in front)
Prints what the game did after each button, and whether the player took cover or the torch came on by mistake."""
import subprocess, sys, time
import rob_walkin as W
from rcon import rcon


W.args[:] = [a for a in sys.argv[1:] if not a.startswith("--")]
how, n = W.args[0], int(W.args[1])
x, y, z, h = W.P[n]["clerk"]
rcon(f"pd_robbery_roll {n} clear"); rcon(f"pd_robbery_roll {n} unarmed gives"); rcon(f"pd_robbery_reopen {n}")
SETUP = W.HELP % (n, x, y, z, h, 1500) + """
at(2.4) Wait(1500) gun(true) SetPedAmmo(p,`WEAPON_PISTOL`,60) GiveWeaponComponentToPed(p,`WEAPON_PISTOL`,`COMPONENT_AT_PI_FLSH`) Wait(500)
on=false KEYS={} KON=true local t0=GetGameTimer()
local function note(s) KEYS[#KEYS+1]=('%.1f %s'):format((GetGameTimer()-t0)/1000,s) end
CreateThread(function() local was={} while KON do
 local g=GlobalState['pdRob:'..N] local c=NetworkGetEntityFromNetworkId(g.net)
 local a,b=GetEntityCoords(p),GetEntityCoords(c)
 if KFOLLOW then SetGameplayCamRelativeHeading((GetHeadingFromVector_2d(b.x-a.x,b.y-a.y)-GetEntityHeading(p)+540.0)%360.0-180.0) SetGameplayCamRelativePitch(-4.0,1.0) end
 local now={state=g.state,out=g.out and 'yes' or 'no',down=g.down and 'yes' or 'no',prompt=IsHelpMessageBeingDisplayed() and 'up' or 'none',
  cover=(IsPedInCover(p,false) or IsPedGoingIntoCover(p)) and 'YES' or 'no',torch=IsFlashLightOn(p) and 'YES' or 'no',pad=IsUsingKeyboard(2) and 'keys' or 'pad',line=g.line and g.line.what,bag=g.bag}
 for _,c in ipairs({51,52}) do if IsControlJustPressed(0,c) then note('press'..c) elseif IsDisabledControlJustPressed(0,c) then note('BLOCKED'..c) end end
 for k,v in pairs(now) do if was[k]~=v then was[k]=v note(k..'='..tostring(v)) end end Wait(0) end end)
KFOLLOW=true return true"""
W.live.lua(SETUP)
if "--record" in sys.argv: subprocess.run([sys.executable, str(W.ROOT / "tools/fivem/record.py"), "start"])
shout = "CreateThread(function() local e=GetGameTimer()+%d while GetGameTimer()<e do exports.pd_robbery:devClaim('shout',1.1) Wait(420) end end) return true"
if how == "pad":
    steps = ["b", "lt:down", "wait:1500", "right", "wait:17000", "right", "wait:3500", "right", "wait:7500", "left", "wait:4500", "left", "wait:4000", "lt:up", "wait:4500"]
else:
    steps = ["rmb:down", "wait:1500", "e", "wait:17000", "e", "wait:3500", "e", "wait:7500", "q", "wait:4500", "q", "wait:4000", "rmb:up", "wait:4500"]
run = subprocess.Popen([sys.executable, str(W.ROOT / f"tools/fivem/{'pad' if how == 'pad' else 'input'}.py"), *steps])
time.sleep(5)
W.live.lua(shout % 13000)       # hurried along, so the till is done in time
run.wait()
if "--record" in sys.argv: subprocess.run([sys.executable, str(W.ROOT / "tools/fivem/record.py"), "stop"])
print(W.live.lua("KON=false KFOLLOW=false SetCurrentPedWeapon(PlayerPedId(),`WEAPON_UNARMED`,true) return table.concat(KEYS,' | ')"))
