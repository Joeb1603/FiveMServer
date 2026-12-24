"""Clerks made to fight, logged every frame: when he draws, whether he stays in the fight, his shots.
rob_fight.py POST:fights|POST:flee ..."""
import sys,time,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path[:0]=[str(ROOT/"tools"/d) for d in ("robbery","clothing","fivem")]
import drive,live
LOG='''FIGHTLOG={} CreateThread(function() local t0,last=GetGameTimer(),nil local shots=0
while GetGameTimer()-t0<%d do local s=exports.pd_robbery:devState() local g=s and GlobalState['pdRob:'..s.post]
local p=g and g.net and NetworkGetEntityFromNetworkId(g.net) or 0
if p~=0 and DoesEntityExist(p) then if IsPedShooting(p) then shots=shots+1 end
local me=GetEntityCoords(PlayerPedId()) local c=GetEntityCoords(p)
local off=math.abs((math.deg(math.atan(-(me.x-c.x),me.y-c.y))-GetEntityHeading(p)+540)%%360-180)
local l=('%%s gun=%%d combat=%%d hated=%%s cped=%%s aim=%%s'):format(g.state,GetSelectedPedWeapon(p)~=joaat('WEAPON_UNARMED') and 1 or 0,IsPedInCombat(p,0) and 1 or 0,tostring(GetScriptTaskStatus(p,joaat('SCRIPT_TASK_COMBAT_HATED_TARGETS_AROUND_PED'))),tostring(GetScriptTaskStatus(p,joaat('SCRIPT_TASK_COMBAT'))),off<60 and 'at me' or 'away')
if l~=last then FIGHTLOG[#FIGHTLOG+1]=(GetGameTimer()-t0)..' '..l..' shots='..shots last=l end end Wait(0) end
FIGHTLOG[#FIGHTLOG+1]='end shots='..shots end) return true'''
def one(post,how,secs=8):
    drive.run(["goto",str(post)]); drive.run(["safe"]); drive.run(["wanted","0"])
    drive.run(["roll",str(post),"clear"]); drive.run(["roll",str(post),"fights" if how=="fights" else "armed"])
    time.sleep(1); drive.run(["arm"]); 
    live.lua(LOG%(secs*1000)); drive.run(["armed"]); drive.run(["aim","3000"]) if how=="fights" else drive.run(["shot"])
    time.sleep(secs+.5)
    r=live.lua("return FIGHTLOG"); r=[r[k] for k in sorted(r,key=int)] if isinstance(r,dict) else r; print("==",post,how)
    for l in (r[:7]+(["..."] if len(r)>14 else [])+r[-7:] if len(r)>14 else r): print("  ",l)
    drive.run(["reopen",str(post)])
for a in sys.argv[1:]:
    p,h=a.split(":"); one(int(p),h)
