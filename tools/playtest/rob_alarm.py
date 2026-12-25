"""Why the police hear of a shop robbery, one reason after the other, and what the robber gets for it: the reason, the
seconds the police are held back, and every wanted level sent to the client. The order is fixed because stores robbed in
a row raise the stars (pd_robbery is restarted first, which forgets them): two runs are compared line by line.
rob_alarm.py            every reason but these two (about 90 s)
rob_alarm.py fight      a gun shop clerk who goes for his gun (about 15 s)
rob_alarm.py linger     robbing quietly and hanging about for a minute, aiming at him all along (about 110 s)"""
import math, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools" / d) for d in ("robbery", "clothing", "fivem")]
import drive, live
from rcon import rcon

P = drive.posts()
LISTEN = """WL={} if not WLON then WLON=true for _,e in ipairs({'pd_robbery:client:wanted','pd_core:client:wanted'}) do
RegisterNetEvent(e,function(level,delay) WL[#WL+1]=('%d stars, held %d s'):format(level,delay) end) end end return true"""
CLAIM = "exports.pd_robbery:devClaim('%s',%s) return true"


def put(post, back=2.4):
    x, y, z, h = P[post]["clerk"]
    r = math.radians(h)
    live.lua(f"""local p=PlayerPedId() FreezeEntityPosition(p,true)
SetEntityCoords(p,{x - math.sin(r) * back},{y + math.cos(r) * back},{z}-1.0,false,false,false,false) SetEntityHeading(p,{(h + 180) % 360})
Wait(2000) FreezeEntityPosition(p,false) SetEntityProofs(p,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) return true""")


def start(post, *rolls):
    drive.run(["roll", str(post), "clear"])
    drive.run(["roll", str(post), *rolls])
    live.lua("ClearPlayerWantedLevel(PlayerId()) SetCurrentPedWeapon(PlayerPedId(),`WEAPON_UNARMED`,true) return true")
    drive.run(["reopen", str(post)])
    put(post)
    live.lua(LISTEN)
    live.lua("local p=PlayerPedId() GiveWeaponToPed(p,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(p,`WEAPON_PISTOL`,true) return true")
    time.sleep(0.6)


def show(name, post):
    s = live.lua(f"return exports.pd_robbery:devPost({post})", target="server") or {}
    got = live.lua("return {sent=table.concat(WL,' | '),level=GetPlayerWantedLevel(PlayerId())}")
    print(f"{name:<11} state={s.get('state')} reason={s.get('alarm')} delay={s.get('copDelay')} sent=[{got['sent']}] level={got['level']}", flush=True)


def claim(kind, arg="nil"):
    live.lua(CLAIM % (kind, arg))


rcon("restart pd_robbery")
time.sleep(4)
if sys.argv[1:] == ["linger"]:
    start(9, "unarmed")
    live.lua("exports.pd_robbery:devAim(100000) return true")
    end = time.time() + 105
    while time.time() < end and not (live.lua("return exports.pd_robbery:devPost(9)", target="server") or {}).get("alarm"):
        time.sleep(2)
    show("linger", 9)
elif sys.argv[1:] == ["fight"]:
    start(35, "fights"); claim("aim", 0); time.sleep(1.5); show("fight", 35)
    drive.run(["reopen", "35"])
else:
    start(9, "unarmed"); claim("aim", 1); time.sleep(1); show("witness", 9)
    live.lua("SetEntityHealth(NetworkGetEntityFromNetworkId(GlobalState['pdRob:9'].net),0) return true"); time.sleep(1.5); show("+ killed", 9)
    start(9, "unarmed"); time.sleep(8.5); claim("aim", 0); time.sleep(1); show("called", 9)     # a gun out until he called
    start(9, "unarmed"); claim("aim", 0); time.sleep(1); show("quiet", 9); claim("shot", 3); time.sleep(1); show("+ shots", 9)
    start(9, "unarmed"); claim("shot", 1); time.sleep(6.5); show("clerk ran", 9)
    start(9, "unarmed"); claim("aim", 0); time.sleep(1)
    live.lua("local p=PlayerPedId() local c=GetEntityCoords(p) SetEntityCoords(p,c.x-28.0,c.y,c.z) return true"); time.sleep(3); show("left", 9)
drive.run(["reopen", "9"])
live.lua("ClearPlayerWantedLevel(PlayerId()) SetPoliceIgnorePlayer(PlayerId(),false) SetEntityProofs(PlayerPedId(),false,false,false,false,false,false,false,false) return true")
