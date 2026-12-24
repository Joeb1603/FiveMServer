"""Two game copies at a post. rob_two.py takeover|dead|left|till|grab|landed POST: a fighting clerk changes hands; a robber dies, or
really leaves, with the other still at it (stars); a till opened by hand as both games show it;
the other game takes the thrown bag in mid-air (grab); the clerk changes hands twice and is killed once done (landed)."""
import sys,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path[:0]=[str(ROOT/"tools"/d) for d in ("robbery","clothing","fivem")]
import drive,live
from rcon import rcon
ids=live.lua("return GetPlayers()",target="server"); ids=sorted((ids.values() if isinstance(ids,dict) else ids),key=int); A,B=ids[0],ids[1]
P=drive.posts()
def on(who,code,t=25): return live.lua(code,timeout=t,target=str(who))
def lst(x): return [x[k] for k in sorted(x,key=int)] if isinstance(x,dict) else (x or [])
def put(who,post,side,back=2.4):
    import math
    x,y,z,h=P[post]["clerk"]; r=math.radians(h)
    X=x-math.sin(r)*back+math.cos(r)*side; Y=y+math.cos(r)*back+math.sin(r)*side
    on(who,f"local p=PlayerPedId() FreezeEntityPosition(p,true) SetEntityCoords(p,{X},{Y},{z}-1.0,false,false,false,false) SetEntityHeading(p,{(h+180)%360}) Wait(2500) FreezeEntityPosition(p,false) SetEntityProofs(p,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) ClearPlayerWantedLevel(PlayerId()) SetCurrentPedWeapon(p,`WEAPON_UNARMED`,true) return true")
def setup(post,roll):
    drive.run(["roll",str(post),"clear"]); drive.run(["roll",str(post),roll]); put(A,post,0.5); put(B,post,-0.6); drive.run(["reopen",str(post)]); time.sleep(1.5)
def owner(post): return {w:on(w,f"local g=GlobalState['pdRob:{post}'] return NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(g.net)) and 1 or 0") for w in(A,B)}
WATCH="""W2={} CreateThread(function() local t0,last,shots=GetGameTimer(),nil,0 while GetGameTimer()-t0<14000 do local g=GlobalState['pdRob:%d'] local p=g and g.net and NetworkDoesNetworkIdExist(g.net) and NetworkGetEntityFromNetworkId(g.net) or 0
if p~=0 then if IsPedShooting(p) then shots=shots+1 end local l=('%%s mine=%%s combat=%%s hostile=%%s'):format(g.state,NetworkHasControlOfEntity(p) and 1 or 0,IsPedInCombat(p,0) and 1 or 0,GetPedRelationshipGroupHash(p)==joaat('PD_ROB_CLERK') and 1 or 0)
if l~=last then W2[#W2+1]=(GetGameTimer()-t0)..' '..l..' shots='..shots last=l end end Wait(0) end W2[#W2+1]='end shots='..shots end) return true"""
t=sys.argv[1]; post=int(sys.argv[2])
print("==",t,post,"players",A,B)
if t=="takeover":
    setup(post,"fights"); print("owner before",owner(post)); mine=owner(post); X,Y=(A,B) if mine[A] else (B,A)
    on(Y,WATCH%post); on(X,"local q=PlayerPedId() GiveWeaponToPed(q,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(q,`WEAPON_PISTOL`,true) exports.pd_robbery:devClaim('armed') exports.pd_robbery:devAim(1500) return true"); time.sleep(4.5)
    on(X,"SetEntityCoords(PlayerPedId(),1500.0,3000.0,60.0) return true"); time.sleep(10.5)
    print("owner after",owner(post) if 0 else on(Y,f"local g=GlobalState['pdRob:{post}'] return NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(g.net))")); [print("  ",l) for l in lst(on(Y,"return W2"))]
elif t in("dead","left"):
    setup(post,"unarmed")
    for w in(A,B): on(w,"local q=PlayerPedId() GiveWeaponToPed(q,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(q,`WEAPON_PISTOL`,true) exports.pd_robbery:devClaim('armed') exports.pd_robbery:devAim(20000) return true")
    time.sleep(5)
    s=lambda: (on(B,f"local g=GlobalState['pdRob:{post}'] return g.state..' stars='..GetPlayerWantedLevel(PlayerId())"))
    print("before",s())
    on(A,"local p=PlayerPedId() SetEntityProofs(p,false,false,false,false,false,false,false,false) SetEntityHealth(p,0) return true" if t=="dead" else "SetEntityCoords(PlayerPedId(),420.0,-980.0,30.0) return true")
    for _ in range(4): time.sleep(2); print("  B:",s(),"| A at",[round(v) for v in lst(on(A,"local c=GetEntityCoords(PlayerPedId()) return {c.x,c.y}"))])
elif t=="till":
    setup(post,"unarmed"); W="D2=0 F2=0 CreateThread(function() local t0=GetGameTimer() while GetGameTimer()-t0<26000 do local d=exports.pd_robbery:devTills() for k,x in pairs(d and d.tills or {}) do if x.standIn and not x.hidden then D2=D2+1 end end F2=F2+1 Wait(0) end end) return true"
    on(B,W); on(A,W); on(A,"local q=PlayerPedId() GiveWeaponToPed(q,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(q,`WEAPON_PISTOL`,true) exports.pd_robbery:devClaim('armed') exports.pd_robbery:devAim(20000) return true"); time.sleep(16)
    n=on(A,"local d=exports.pd_robbery:devTills() local i for k=1,8 do local x=d.tills[k] if x and not x.main then i=k end end if i then local t=d.tills[i] local h=math.rad(t.heading) SetEntityCoords(PlayerPedId(),t.origin.x+0.5*math.sin(h),t.origin.y-0.5*math.cos(h),t.origin.z) Wait(500) exports.pd_robbery:devTill(i) end return i or 0"); time.sleep(8)
    for w,nm in((A,"A"),(B,"B")): print("  ",nm,"doubled frames",on(w,"return D2..' of '..F2"),"(till by hand:",n,")")
elif t in("grab","landed"):
    setup(post,"unarmed"); o=owner(post); X,Y=(A,B) if o[A] else (B,A)
    BAG=f"BAGOF=function() local g=GlobalState['pdRob:{post}'] local m=joaat('p_poly_bag_01_s') local c=GetEntityCoords(PlayerPedId()) local e=GetClosestObjectOfType(c.x,c.y,c.z,6.0,m,false,false,false) return e end CLERK=function() return NetworkGetEntityFromNetworkId(GlobalState['pdRob:{post}'].net) end TAKE=function(f) CreateThread(function() local t0=GetGameTimer() while GetGameTimer()-t0<2000 do local e=f() if e~=0 and not NetworkHasControlOfEntity(e) then NetworkRequestControlOfEntity(e) else break end Wait(0) end end) end return true"
    for w in(A,B): on(w,BAG)
    on(X,"local q=PlayerPedId() GiveWeaponToPed(q,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(q,`WEAPON_PISTOL`,true) exports.pd_robbery:devClaim('armed') exports.pd_robbery:devAim(40000) CreateThread(function() for i=1,150 do exports.pd_robbery:devClaim('shout') Wait(200) end end) return true")
    st=lambda w: on(w,"local s=exports.pd_robbery:devState() return {s.state,s.scenePhase or -1}")
    end=time.time()+35
    while time.time()<end:
        v=lst(st(X))
        if v[1]>=0.6: break
        time.sleep(.2)
    print("  at",v)
    LOG="BL={} CreateThread(function() local t0,last=GetGameTimer() while GetGameTimer()-t0<5000 do local e=BAGOF() if e~=0 then local c=GetEntityCoords(e) if not last or #(c-last)>0.15 then last=c BL[#BL+1]=('%d %.2f %.2f %.2f mine=%s frozen=%s'):format(GetGameTimer()-t0,c.x,c.y,c.z,NetworkHasControlOfEntity(e) and 1 or 0,IsEntityPositionFrozen(e) and 1 or 0) end end Wait(0) end local e=BAGOF() BL[#BL+1]=e==0 and 'no bag' or ('end z=%.2f frozen=%s'):format(GetEntityCoords(e).z,IsEntityPositionFrozen(e) and 1 or 0) end) return true"
    if t=="grab":
        on(X,LOG); on(Y,LOG); on(Y,"CreateThread(function() local t0=GetGameTimer() while GetEntityHealth(CLERK())>0 and GetGameTimer()-t0<4000 do Wait(0) end local b=BAGOF() local c0=GetEntityCoords(b) local z=c0.z while GetGameTimer()-t0<8000 do local c=GetEntityCoords(b) z=math.min(z,c.z) if c.z>z+0.12 then break end Wait(0) end GOT=0 TAKE(BAGOF) Wait(150) GOT=NetworkHasControlOfEntity(BAGOF()) and 1 or 0 end) return true")
        on(X,"SetEntityHealth(CLERK(),0) return true"); time.sleep(6); print("  other took it:",on(Y,"return GOT"))
    else:
        on(Y,"TAKE(CLERK) return true"); time.sleep(1); print("  clerk with",owner(post))
        while time.time()<end+15 and lst(st(Y))[0]!="handsup": time.sleep(.3)
        on(X,"TAKE(CLERK) TAKE(BAGOF) return true"); time.sleep(1); print("  back with",owner(post),st(X)); on(X,LOG); on(X,"SetEntityHealth(CLERK(),0) return true"); time.sleep(6)
    for l in lst(on(X,"return BL")): print("   ",l)
    print("  clerk",on(X,"local c=GetEntityCoords(CLERK()) return ('%.2f %.2f'):format(c.x,c.y)"),"player",on(X,"local c=GetEntityCoords(PlayerPedId()) return ('%.2f %.2f'):format(c.x,c.y)"))
drive.run(["reopen",str(post)])
