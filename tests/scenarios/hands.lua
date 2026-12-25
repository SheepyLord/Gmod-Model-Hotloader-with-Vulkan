-- LuaJIT harness for the Model Hotloader's physical fingers (hands.lua): its switch, the ragdolls it chooses, the
-- modes it gives them, the meshes it reads, what it reports near a hand and the spawn option. One scenario per run;
-- see hotloader_hands_harness.lua.md.
local scenario,folder=arg[1],arg[2]
local scenarios={}
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..why,2) end end

-- A game stand-in: the GMod API hands.lua uses, recorded. A ragdoll is a table with a position and an instance.
local function world(realm,seed)
 local w={hooks={},calls={},now=0,letGo={},meshesRead={},opened={}}
 SERVER,CLIENT=realm=='server',realm=='client'
 RENDERMODE_NORMAL,RENDERMODE_NONE,RENDERMODE_TRANSCOLOR=0,10,1
 local V={} V.__index=V
 function Vector(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
 function V:DistToSqr(o) return (self.x-o.x)^2+(self.y-o.y)^2+(self.z-o.z)^2 end
 V.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end
 function Angle(p,y,r) return {p=p or 0,y=y or 0,r=r or 0} end
 local M={} M.__index=M
 function Matrix() return setmetatable({t=Vector(0,0,0),a=Angle(),s=1},M) end
 function M:SetTranslation(v) self.t=v end
 function M:SetAngles(a) self.a=a end
 function M:Scale(v) self.s=v.x end
 function M:ToTable() return {{1,0,0,self.t.x},{0,1,0,self.t.y},{0,0,1,self.t.z},{0,0,0,1}} end
 function Color(r,g,b,a) return {r=r,g=g,b=b,a=a or 255} end
 function IsValid(x) return type(x)=='table' and x.valid~=false end
 function istable(x) return type(x)=='table' end
 function isstring(x) return type(x)=='string' end
 function isfunction(x) return type(x)=='function' end
 function isnumber(x) return type(x)=='number' end
 function math.Clamp(v,a,b) return math.min(math.max(v,a),b) end
 function ErrorNoHalt(t) w.errors=(w.errors or 0)+1 w.lastError=t end
 function RealTime() return w.now end
 function SysTime() return w.now end
 function EyePos() return Vector(0,0,0) end
 function AddCSLuaFile() end
 function LocalPlayer() return {valid=false,ShouldDrawLocalPlayer=function() return false end} end
 local values={mmdhl_realistic_ragdoll_physical_fingers='0',mmdhl_physical_fingers_quality='2',mmdhl_physical_fingers_range='400',
  mmdhl_physical_fingers_count='4',mmdhl_physical_fingers_view='0'}
 for k,v in pairs(seed or {}) do values[k]=v end
 w.values=values
 function GetConVar(name)
  if values[name]==nil then return nil end
  return {GetBool=function() return (tonumber(values[name]) or 0)~=0 end,GetString=function() return tostring(values[name]) end}
 end
 hook={Add=function(e,id,f) w.hooks[e]=w.hooks[e] or {} w.hooks[e][id]=f end,Remove=function(e,id) if w.hooks[e] then w.hooks[e][id]=nil end end}
 physenv={GetGravity=function() return Vector(0,0,-600) end}
 game={GetMap=function() return w.map or 'gm_flatgrass' end}
 file={Open=function(path,mode,where)
  w.opened[#w.opened+1]=path
  local data=w.bsp or 'VBSP' local at=0
  return {Size=function() return #data end,Seek=function(_,o) at=o end,Tell=function() return at end,
   Read=function(_,n) local s=data:sub(at+1,at+n) at=at+#s return s end,Close=function() end}
 end}
 util={JSONToTable=function(s) return w.json and w.json[s] or nil end,CRC=function(s) return tostring(#s*7919) end,
  GetModelMeshes=function(model,lod,mask) w.meshesRead[#w.meshesRead+1]=model..'|'..mask return w.models and w.models[model] end}
 ents={FindInSphere=function(pos,r) return w.near or {} end}
 local calls=w.calls
 local function record(name,...) calls[#calls+1]={name,...} end
 local native={}
 function native.SetHands(instance,on,left,right,lift,contacts)
  record('SetHands',instance,on,left,right)
  if not on then return true end
  return not (w.refuse and w.refuse[instance])
 end
 function native.GetHandsInfo() return nil end
 function native.SetHandsEnvironment(x,y,z) record('SetHandsEnvironment',x,y,z) end
 function native.SetHandsProps(list) record('SetHandsProps',list) end
 function native.HandsMissingMeshes() return 'missing' end
 function native.HandsSetMesh(key,corners,bones,bind) record('HandsSetMesh',key,corners,bones,bind) end
 function native.HandsLoadMap(name,size,read) record('HandsLoadMap',name,size,read(0,4)) return true end
 function native.HandsStaticProps() return 'statics' end
 w.json={missing={},statics={}}
 mmdhl={native=native}
 mmdhl.Entities=function() return w.entities or {} end
 mmdhl.IsMMD=function(e) return e.mmd==true end
 mmdhl.GetInstance=function(e) return e.instance or 0 end
 mmdhl.PresentationSuppressed=function(e) return e.suppressed==true end
 mmdhl.anatomy={active=false,LetFingers=function(e) w.letGo[#w.letGo+1]=e end}
 -- The Dynamic Active Ragdoll's hand code (active_model.lua M.HandCode: 64, the left hand's state, eight times the right's).
 mmdhl.active={HAND={relaxed=0,grip=1,clench=2,splay=3,limp=4,claw=5,tense=6},
  HandOf=function(code,side) if code<64 then return nil end code=code-64 if side>0 then return code%8 end return math.floor(code/8)%8 end}
 dofile(folder..'/hands.lua')
 w.H=mmdhl.hands
 return w
end
local function count(w,name,pred) local n=0 for _,c in ipairs(w.calls) do if c[1]==name and (not pred or pred(c)) then n=n+1 end end return n end
local function hooked(w) local n=0 for _,t in pairs(w.hooks) do for id in pairs(t) do if id:find('PhysicalFingers') then n=n+1 end end end return n end
local function frame(w,dt) w.now=w.now+(dt or .3) for _,f in pairs(w.hooks.Think or {}) do f() end end
-- A Model Hotloader ragdoll at x Source units from the eye.
local function ragdoll(w,x,instance)
 local e={mmd=true,instance=instance,pos=Vector(x,0,0),nw={}}
 function e:IsRagdoll() return true end
 function e:GetPos() return self.pos end
 function e:GetNW2Int(name,default) return self.nw[name] or default end
 function e:LookupBone(name) return name:find('Hand') and 1 or nil end
 function e:GetBonePosition() return self.pos end
 return e
end
local function setOn(w) w.values.mmdhl_realistic_ragdoll_physical_fingers='1' mmdhl.anatomy.active=true w.H.Refresh() end

-- Off: nothing hooked and no native call, whatever the other settings say; on only with the joints, the switch and
-- this player's quality.
function scenarios.off()
 local w=world('client')
 w.entities={ragdoll(w,50,3)}
 w.H.Refresh()
 check(hooked(w)==0 and #w.calls==0,'the switch off: nothing hooked and no native call')
 w.values.mmdhl_realistic_ragdoll_physical_fingers='1' w.H.Refresh()
 check(hooked(w)==0 and #w.calls==0,'the joints off: nothing')
 mmdhl.anatomy.active=true w.values.mmdhl_physical_fingers_quality='1' w.H.Refresh()
 check(hooked(w)==0 and #w.calls==0,'relaxed only: nothing')
 w.values.mmdhl_physical_fingers_quality='2' w.H.Refresh()
 check(hooked(w)==3 and w.H.running,'on: the frame, the view capture and the view')
 check(count(w,'HandsLoadMap')==1 and w.opened[1]=='maps/gm_flatgrass.bsp','on: the map read once')
 local load for _,c in ipairs(w.calls) do if c[1]=='HandsLoadMap' then load=c end end
 check(load[2]=='gm_flatgrass' and load[3]==4 and load[4]=='VBSP','the map read through the callback')
 frame(w)
 check(count(w,'SetHands',function(c) return c[3]==true end)==1,'on: the ragdoll taken')
 w.H.Refresh()
 check(count(w,'HandsLoadMap')==1,'on again: the map not read twice')
 w.values.mmdhl_realistic_ragdoll_physical_fingers='0' w.H.Refresh()
 check(hooked(w)==0 and not w.H.running,'off again: nothing hooked')
 check(count(w,'SetHands',function(c) return c[3]==false and c[2]==3 end)==1,'off again: the ragdoll let go')
 check(next(w.H.Active())==nil,'off again: nothing held')
 local before=#w.calls
 frame(w)
 check(#w.calls==before,'off again: no native call')
end

-- The nearest ragdolls within the range, at most the count; one that leaves is let go and the next one taken; each
-- taken one's relaxed fingers are let go first.
function scenarios.nearest()
 local w=world('client')
 local list={}
 for i=1,6 do list[i]=ragdoll(w,i*50,10+i) end
 w.entities=list
 setOn(w)
 frame(w)
 local taken={}
 for _,c in ipairs(w.calls) do if c[1]=='SetHands' and c[3] then taken[c[2]]=true end end
 check(taken[11] and taken[12] and taken[13] and taken[14] and not taken[15] and not taken[16],'the nearest four')
 check(#w.letGo==4,'their relaxed fingers let go')
 check(w.H.Holds(list[1]) and not w.H.Holds(list[6]),'Holds names them')
 list[1].pos=Vector(1000,0,0)
 frame(w)
 check(count(w,'SetHands',function(c) return c[2]==11 and c[3]==false end)==1,'one gone out of range: let go')
 check(count(w,'SetHands',function(c) return c[2]==15 and c[3]==true end)>=1,'the next one taken')
 check(not w.H.Holds(list[1]) and w.H.Holds(list[5]),'Holds follows')
 -- The count and the range are each player's.
 w.values.mmdhl_physical_fingers_count='2' frame(w)
 local held=0 for _ in pairs(w.H.Active()) do held=held+1 end
 check(held==2,'a count of 2: two held, got '..held)
 w.values.mmdhl_physical_fingers_range='120' frame(w)
 held=0 for _ in pairs(w.H.Active()) do held=held+1 end
 check(held==1 and w.H.Holds(list[2]),'a range of 120: only the one at 100')
 -- A suppressed presentation (a player's own copy hidden) is not taken.
 list[2].suppressed=true frame(w)
 check(next(w.H.Active())==nil,'a suppressed one let go')
end

-- The modes: a pose another tool set held (0) without the Dynamic Active Ragdoll, its relaxed and limp hands passive
-- (1), every other state held (2).
function scenarios.modes()
 local w=world('client')
 local plain,relaxed,gripping,limp=ragdoll(w,50,1),ragdoll(w,60,2),ragdoll(w,70,3),ragdoll(w,80,4)
 relaxed.nw.MMDHLActiveHands=64+0+0*8
 gripping.nw.MMDHLActiveHands=64+1+0*8
 limp.nw.MMDHLActiveHands=64+4+6*8
 w.entities={plain,relaxed,gripping,limp}
 setOn(w) frame(w)
 local modes={}
 for _,c in ipairs(w.calls) do if c[1]=='SetHands' and c[3] then modes[c[2]]={c[4],c[5]} end end
 check(modes[1][1]==0 and modes[1][2]==0,'no Active Ragdoll: the default')
 check(modes[2][1]==1 and modes[2][2]==1,'relaxed: passive')
 check(modes[3][1]==2 and modes[3][2]==1,'a left grip held, the right relaxed passive')
 check(modes[4][1]==1 and modes[4][2]==2,'a left limp passive, the right tense held')
 -- A state that changes reaches the natives on the next choice.
 relaxed.nw.MMDHLActiveHands=64+2+2*8
 frame(w)
 local last for _,c in ipairs(w.calls) do if c[1]=='SetHands' and c[2]==2 and c[3] then last={c[4],c[5]} end end
 check(last[1]==2 and last[2]==2,'a clench: held')
end

-- A ragdoll whose hands the natives cannot build is not asked again; its instance changing lets the old one go.
function scenarios.refused()
 local w=world('client')
 local bad,good=ragdoll(w,50,7),ragdoll(w,60,8)
 w.refuse={[7]=true}
 w.entities={bad,good}
 setOn(w) frame(w) frame(w) frame(w)
 check(count(w,'SetHands',function(c) return c[2]==7 and c[3] end)==1,'refused: asked once')
 check(not w.H.Holds(bad) and w.H.Holds(good),'refused not held')
 good.instance=9 frame(w)
 check(count(w,'SetHands',function(c) return c[2]==8 and c[3]==false end)==1,'a new instance: the old one let go')
 check(count(w,'SetHands',function(c) return c[2]==9 and c[3] end)==1 and w.H.Active()[good]==9,'and the new one taken')
end

-- Meshes the natives ask for: read one at a time, Source's clockwise triangles turned, each triangle's dominant
-- bone, rigid models without bones; never asked twice.
function scenarios.meshes()
 local w=world('client')
 w.entities={ragdoll(w,50,1)}
 local function vtx(x,y,z,bone) return {pos=Vector(x,y,z),weights={{bone=bone,weight=.3},{bone=bone+1,weight=.7}}} end
 -- util.GetModelMeshes returns the meshes and the binds.
 local meshes={['models/props_c17/oildrum001.mdl']={{triangles={vtx(0,0,0,0),vtx(1,0,0,0),vtx(0,1,0,0),vtx(0,0,1,0),vtx(1,0,1,0),vtx(0,1,1,0)}}},
  ['models/humans/group01/female_01.mdl']={{triangles={vtx(0,0,0,2),vtx(1,0,0,2),vtx(0,1,0,2)}}}}
 local binds={['models/props_c17/oildrum001.mdl']={[0]={matrix=Matrix()}},
  ['models/humans/group01/female_01.mdl']={[0]={matrix=Matrix()},[1]={matrix=Matrix()},[2]={matrix=Matrix()},[3]={matrix=Matrix()}}}
 util.GetModelMeshes=function(model,lod,mask) w.meshesRead[#w.meshesRead+1]=model..'|'..mask return meshes[model],binds[model] end
 w.json.missing={'models/props_c17/oildrum001.mdl|0','models/humans/group01/female_01.mdl|3'}
 setOn(w)
 frame(w,.01)
 check(#w.meshesRead==1 and w.meshesRead[1]=='models/props_c17/oildrum001.mdl|0','one model a frame')
 local set for _,c in ipairs(w.calls) do if c[1]=='HandsSetMesh' then set=c end end
 check(set[2]=='models/props_c17/oildrum001.mdl|0' and #set[3]==18,'two triangles of corners')
 check(set[3][4]==0 and set[3][5]==1 and set[3][7]==1 and set[3][8]==0,'clockwise turned: a, c, b')
 check(set[4]==nil and set[5]==nil,'a rigid model: no bones')
 frame(w,.01)
 check(#w.meshesRead==1,'the next waits its gap')
 frame(w,.4)
 check(#w.meshesRead==2 and w.meshesRead[2]=='models/humans/group01/female_01.mdl|3','the next after the gap, with its body groups')
 for _,c in ipairs(w.calls) do if c[1]=='HandsSetMesh' then set=c end end
 check(set[4] and set[4][1]==3 and #set[5]==48,'a skinned model: the dominant bone and four binds')
 frame(w,.4) frame(w,.4)
 check(#w.meshesRead==2,'never asked twice')
end

-- What a hand may rest on: drawn entities near it, not the ragdoll itself, a Model Hotloader character or what is
-- not drawn; with their matrices and, for models with bones, every bone's.
function scenarios.report()
 local w=world('client')
 local rag=ragdoll(w,50,1)
 local function entity(index,model,extra)
  local e={index=index,model=model,bones=1,mode=RENDERMODE_NORMAL,alpha=255,scale=1}
  for k,v in pairs(extra or {}) do e[k]=v end
  function e:EntIndex() return self.index end
  function e:GetModel() return self.model end
  function e:IsWorld() return false end
  function e:GetNoDraw() return self.nodraw==true end
  function e:GetRenderMode() return self.mode end
  function e:GetColor() return {a=self.alpha} end
  function e:GetModelScale() return self.scale end
  function e:IsWeapon() return false end
  function e:GetNumBodyGroups() return 2 end
  function e:GetBodygroupCount(i) return 3 end
  function e:GetBodygroup(i) return i end
  function e:GetPos() return Vector(1,2,3) end
  function e:GetAngles() return Angle(0,90,0) end
  function e:GetBoneCount() return self.bones end
  function e:GetBoneMatrix(b) return Matrix() end
  return e
 end
 local drum=entity(20,'models/props_c17/oildrum001.mdl')
 local npc=entity(21,'models/humans/group01/female_01.mdl',{bones=3})
 local hidden=entity(22,'models/props_c17/oildrum001.mdl',{nodraw=true})
 local clear=entity(23,'models/props_c17/oildrum001.mdl',{mode=RENDERMODE_TRANSCOLOR,alpha=0})
 local brush=entity(24,'*12')
 local other=entity(25,'models/mmd/x.mdl',{mmd=true})
 rag.EntIndex=function() return 5 end rag.GetModel=function() return 'models/mmd/r.mdl' end
 w.near={rag,drum,npc,hidden,clear,brush,other,drum}
 w.entities={rag}
 setOn(w) frame(w)
 local list for _,c in ipairs(w.calls) do if c[1]=='SetHandsProps' then list=c[2] end end
 check(list and #list==2,'two entities reported, got '..tostring(list and #list))
 local keys={} for _,e in ipairs(list) do keys[e[1]]=e end
 check(keys[21] and keys[21][2]=='models/props_c17/oildrum001.mdl|3','the drum by its index and body groups (1 + 1*3)')
 check(keys[22] and #keys[22][4]==3,'the NPC with its three bones')
 check(not keys[21][4],'the drum without bones')
 w.H.Refresh() w.values.mmdhl_realistic_ragdoll_physical_fingers='0' w.H.Refresh()
 local last=w.calls[#w.calls]
 check(last[1]=='SetHandsProps' and #last[2]==0,'off: the list emptied')
end

-- The spawn option (server): palm-sized hands only with the joints and the switch on, for ragdolls.
function scenarios.spawn()
 local w=world('server')
 check(w.H.Holds==nil or not w.H.running,'the server simulates nothing')
 local o=w.H.SpawnOptions({})
 check(o.palmHands==nil,'off: unchanged')
 w.values.mmdhl_realistic_ragdoll_physical_fingers='1'
 o=w.H.SpawnOptions({})
 check(o.palmHands==nil,'the joints off: unchanged')
 mmdhl.anatomy.active=true
 o=w.H.SpawnOptions({})
 check(o.palmHands==true,'both on: palm-sized hands')
 o=w.H.SpawnOptions({role='ragdoll'})
 check(o.palmHands==true,'a ragdoll: palm-sized hands')
 o=w.H.SpawnOptions({role='citizen'})
 check(o.palmHands==nil,'an NPC: unchanged')
 check(w.H.SpawnOptions(nil)==nil,'nothing in, nothing out')
end

return (function()
 local run=scenarios[scenario]
 check(run,'unknown scenario')
 run()
 print('PASS '..scenario)
end)()
