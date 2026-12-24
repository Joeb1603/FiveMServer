"""Hold up posts and log every frame: till shown twice / not at all, the camera while tills are emptied by hand, where the bag ends.
rob_frames.py POST[:kill@PHASE|:hurt@PHASE] ...   -> one line per post, details in out/rob_frames.jsonl"""
import sys,time,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path[:0]=[str(ROOT/"tools"/d) for d in ("robbery","clothing","fivem")]
import drive,live
from pathlib import Path
LOG='''SHOP={double={},none={},max=0,cams={},bag=false,done=false,log={}}
local CUT,HOW=%s,'%s' local L=SHOP
CreateThread(function() local E=exports.pd_robbery local T0=GetGameTimer() local stop=false
 local function st() local s=E:devState() return s,s and GlobalState['pdRob:'..s.post] end
 local function ls(t) local o={} for i=1,64 do if t[i] then o[#o+1]=t[i] end end return o end
 CreateThread(function() local bad={} while not stop do local d=E:devTills()
  if d then for i,t in ipairs(ls(d.tills)) do local k=(t.standIn and not t.hidden) and 'double' or (t.hidden and not t.standIn) and 'none' or nil
   if k then bad[i]=(bad[i] or 0)+1 L[k][#L[k]+1]=i..'@'..(GetGameTimer()-T0) end end end Wait(0) end end)
 E:devClaim('armed') E:devAim(60000)
 local cut=false local seen=0
 local sh=0 while GetGameTimer()-T0<45000 do if GetGameTimer()-sh>200 then sh=GetGameTimer() E:devClaim('shout',1.0) end local s,g=st()
  if s and s.scenePhase and s.scenePhase>seen then seen=s.scenePhase end
  if CUT and not cut and s and (s.scenePhase or 0)>=CUT then cut=true
   if HOW=='kill' then SetEntityHealth(NetworkGetEntityFromNetworkId(g.net),0) elseif HOW=='hurt' then local q=NetworkGetEntityFromNetworkId(g.net) SetEntityHealth(q,GetEntityHealth(q)-40) else E:devClaim('shot',3) end end
  if g and (g.state=='handsup' or g.state=='dead' or g.state=='flee' or g.state=='attack') then break end Wait(CUT and 0 or 100) end
 local s,g=st() L.state=g and g.state L.seen=seen L.took=GetGameTimer()-T0 Wait(3500)
 s,g=st() local d=E:devTills() local tills=ls(d and d.tills or {})
 local me=PlayerPedId() local p=GetEntityCoords(me)
 local b=g and g.bagNet and NetworkGetEntityFromNetworkId(g.bagNet) or 0
 if b==0 then b=GetClosestObjectOfType(p.x,p.y,p.z,10.0,joaat('p_poly_bag_01_s'),false,false,false) end
 if b~=0 then local c=GetEntityCoords(b) local t=tills[1] local o=t and t.origin or c local h=math.rad(t and t.heading or 0)
  local ray=StartExpensiveSynchronousShapeTestLosProbe(p.x,p.y,p.z-0.6,c.x,c.y,c.z+0.3,1|16,me,7) local _,hit=GetShapeTestResult(ray)
  L.bag={front=-(c.x-o.x)*math.sin(h)+(c.y-o.y)*math.cos(h),side=(c.x-o.x)*math.cos(h)+(c.y-o.y)*math.sin(h),floor=c.z-(p.z-1.0),vis=IsEntityVisible(b),blocked=hit==1,away=#(c-p)} end
 L.bagState=g and g.bag
 for i,t in ipairs(tills) do if not CUT and not (t.main and g.till~='full') then
  local h=math.rad(t.heading) SetEntityCoords(me,t.origin.x+0.5*math.sin(h),t.origin.y-0.5*math.cos(h),t.origin.z,false,false,false,false) Wait(500)
  E:devTill(i) local c0=GetGameTimer() local mn,mx,sp,blk,n,last,lt=99,0,0,0,0,nil,nil
  while GetGameTimer()-c0<7200 do local c=GetFinalRenderedCamCoord()
   if GetRenderingCam()~=-1 then local e=GetPedBoneCoords(me,31086,0.0,0.0,0.0) local dd=#(c-e) mn=math.min(mn,dd) mx=math.max(mx,dd) n=n+1
    local ft=GetFrameTime() if last and ft>0 then local v=#(c-last)/ft if v>4 then local q=GetEntityCoords(me) L.log[#L.log+1]=('till%%d %%dms cam %%.0f m/s moved %%.2f ped %%.2f,%%.2f h%%.0f'):format(i,GetGameTimer()-c0,v,#(c-last),q.x,q.y,GetEntityHeading(me)) end sp=math.max(sp,v) end last=c
    local r=StartExpensiveSynchronousShapeTestLosProbe(c.x,c.y,c.z,e.x,e.y,e.z,1|16,me,7) local _,hh=GetShapeTestResult(r) if hh==1 then blk=blk+1 end end Wait(0) end
  local g2=select(2,st()) L.cams[#L.cams+1]={i=i,main=t.main,min=mn,max=mx,speed=sp,blocked=blk,frames=n,state=g2 and (t.main and g2.till or g2.tills and g2.tills[t.key])}
 end end stop=true L.done=true end) return true'''
def lst(x): return [x[k] for k in sorted(x,key=int)] if isinstance(x,dict) else (x or [])
def one(a):
    pid,_,cut=a.partition(":"); how,_,ph=cut.partition("@")
    kind=KIND[pid]
    drive.run(["goto",pid]); drive.run(["safe"]); drive.run(["roll",pid,"gives" if kind=="guns" else "unarmed"]); drive.run(["reopen",pid]); drive.run(["arm"])
    live.lua(LOG%(ph or "nil",how or "-"))
    end=time.time()+110; r=None
    while time.time()<end:
        time.sleep(2.5); r=live.lua("return SHOP.done and SHOP or false")
        if r: break
    if not r: r=live.lua("return SHOP"); r["timeout"]=True
    r["post"]=a; r["kind"]=kind
    with open(Path(__file__).with_name("out")/"rob_frames.jsonl","a") as f: f.write(json.dumps(r)+"\n")
    b=r.get("bag"); bs=b and f"bag front={b['front']:.2f} side={b['side']:.2f} floor={b['floor']:.2f} vis={b['vis']} blocked={b['blocked']}" or "no bag"
    cams=" | ".join(f"till{c['i']} {c.get('state')} dist {c['min']:.2f}-{c['max']:.2f} speed {c['speed']:.2f} blk {c['blocked']}/{c['frames']}" for c in lst(r.get("cams")))
    [print("   ",x) for x in lst(r.get("log"))[:8]]; print(a,kind,r.get("state"),f"{r.get('took',0)/1000:.0f}s ph{r.get('seen',0):.2f}",f"double={len(lst(r['double']))} none={len(lst(r['none']))}",bs,r.get("bagState"),"||",cams,"TIMEOUT" if r.get("timeout") else "",flush=True)
    drive.run(["wanted","0"]); drive.run(["reopen",pid])
KIND={l.split("\t")[1]:l.split("\t")[2] for l in drive.TSV.read_text(encoding="utf-8").splitlines() if l.startswith("post\t")}
for a in sys.argv[1:]:
    try: one(a)
    except Exception as e: print(a,"ERR",e,flush=True)
