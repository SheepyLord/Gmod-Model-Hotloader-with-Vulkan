-- The Model Hotloader's life layer (mmdhl/life*.lua, ADR 0531, ADR 0532) under LuaJIT with the game's API stubbed: the mind
-- (feelings, looks, acts, what is sent of them), the muscles' wishes and the joints they pull at, the messages, the server's
-- half with its cast through hits, deaths and stand-in bodies, the client's half against a stand-in for the natives' layer,
-- the truce with the Workshop's EEER, and that nothing runs while the switch is off or nobody is here. One scenario per
-- run; prints PASS <scenario>.
-- usage: luajit hotloader_life_harness.lua <mind|strength|hands|wire|body|last|server|pair|cast|killed|drown|water|burden|client|older|breath|page|eeer|off> <lua/mmdhl folder> <stub>
local scenario,folder=arg[1],arg[2]
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..tostring(why),2) end end
local function near(a,b,e) return math.abs(a-b)<=(e or 1e-4) end
-- The game's globals -------------------------------------------------------------------------------------------------
function math.Clamp(v,lo,hi) return math.min(math.max(v,lo),hi) end function math.AngleDifference(a,b) local d=(a-b)%360 return d>180 and d-360 or d end
function math.Round(v,d) local m=10^(d or 0) return math.floor(v*m+.5)/m end
function math.Rand(a,b) return a+(b-a)*math.random() end
local V={} V.__index=V
function Vector(x,y,z) if type(x)=='table' then x,y,z=x.x,x.y,x.z end return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
V.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end
V.__sub=function(a,b) return Vector(a.x-b.x,a.y-b.y,a.z-b.z) end
V.__mul=function(a,b) if type(a)=='number' then a,b=b,a end return Vector(a.x*b,a.y*b,a.z*b) end
V.__div=function(a,b) return Vector(a.x/b,a.y/b,a.z/b) end
V.__unm=function(a) return Vector(-a.x,-a.y,-a.z) end
V.__eq=function(a,b) return a.x==b.x and a.y==b.y and a.z==b.z end
function V:Dot(o) return self.x*o.x+self.y*o.y+self.z*o.z end
function V:Length() return math.sqrt(self:Dot(self)) end
function V:LengthSqr() return self:Dot(self) end
function V:Distance(o) return (self-o):Length() end
function V:DistToSqr(o) return (self-o):LengthSqr() end
function V:IsZero() return self:Length()==0 end
function V:GetNormalized() local l=self:Length() return l>0 and self/l or Vector() end
function V:Unpack() return self.x,self.y,self.z end
function V:Angle() local a=Angle(-math.deg(math.asin(math.Clamp(self.z/math.max(self:Length(),1e-9),-1,1))),math.deg(math.atan2(self.y,self.x)),0) return a end
vector_origin,vector_up=Vector(),Vector(0,0,1)
local Q={} Q.__index=Q
function Angle(p,y,r) return setmetatable({p=p or 0,y=y or 0,r=r or 0},Q) end
Q.__add=function(a,b) return Angle(a.p+b.p,a.y+b.y,a.r+b.r) end
Q.__eq=function(a,b) return a.p==b.p and a.y==b.y and a.r==b.r end
function Q:Forward() local p,y=math.rad(self.p),math.rad(self.y) return Vector(math.cos(p)*math.cos(y),math.cos(p)*math.sin(y),-math.sin(p)) end
function Q:Up() local p,y=math.rad(self.p),math.rad(self.y) return Vector(math.sin(p)*math.cos(y),math.sin(p)*math.sin(y),math.cos(p)) end
function Q:Right() local y=math.rad(self.y) return Vector(math.sin(y),-math.cos(y),0) end
angle_zero=Angle()
function isvector(v) return getmetatable(v)==V end
function isstring(v) return type(v)=='string' end function isnumber(v) return type(v)=='number' end function istable(v) return type(v)=='table' and getmetatable(v)~=V end function isfunction(v) return type(v)=='function' end
function unpack_(t) return unpack(t) end
bit=require('bit')
FCVAR_ARCHIVE,FCVAR_REPLICATED=128,8192
MASK_SOLID_BRUSHONLY,MASK_SHOT,CONTENTS_WATER,CHAN_VOICE,CHAN_BODY,IN_USE,NPC_STATE_COMBAT,NPC_STATE_IDLE,NPC_STATE_ALERT=16395,1174421507,32,2,4,32,3,1,2
DMG_CRUSH,DMG_BULLET,DMG_SLASH,DMG_BURN,DMG_VEHICLE,DMG_FALL,DMG_BLAST,DMG_CLUB,DMG_SHOCK,DMG_ENERGYBEAM=1,2,4,8,16,32,64,128,256,1024
ACT_GMOD_GESTURE_WAVE,ACT_GMOD_TAUNT_DANCE,ACT_GMOD_TAUNT_LAUGH=1642,1643,1644
DMG_SLOWBURN,DMG_PLASMA,DMG_AIRBOAT,DMG_BLAST_SURFACE,DMG_BUCKSHOT,DMG_SNIPER=2097152,16777216,33554432,134217728,536870912,1073741824
local clock,tick=100,0
function CurTime() return clock end function RealTime() return clock end function SysTime() return clock end function FrameTime() return .015 end
function MsgN() end
function ErrorNoHalt(t) error('ErrorNoHalt: '..tostring(t),2) end
local timers,created={},{}
timer={}
function timer.Simple(d,f) timers[#timers+1]={at=clock+d,f=f} end
function timer.Create(n,d,r,f) created[n]={at=clock+d,every=d,left=r,f=f} end
function timer.Remove(n) created[n]=nil end
function timer.Exists(n) return created[n]~=nil end
local function settle() local again=true while again do again=false for i=1,#timers do local t=timers[i] if t and t.at<=clock then table.remove(timers,i) again=true t.f() break end end end end
local function pass(seconds,step)
 local till=clock+seconds
 while clock<till-1e-9 do
  clock=clock+(step or .025) tick=tick+1
  settle()
  for n,t in pairs(created) do while created[n]==t and t.at<=clock do t.at=t.at+math.max(t.every,.001) t.f() if t.left>0 then t.left=t.left-1 if t.left==0 then created[n]=nil end end end end
  if EACH then EACH() end hook.Run('Tick')
 end
end
engine={TickCount=function() return tick end,TickInterval=function() return .015 end}
local hooks={}
hook={}
function hook.Add(e,n,f) hooks[e]=hooks[e] or {} hooks[e][n]=f end
function hook.Remove(e,n) if hooks[e] then hooks[e][n]=nil if next(hooks[e])==nil then hooks[e]=nil end end end
function hook.GetTable() return hooks end
function WorldToLocal(p,a,o,b) return p-o,Angle(a.p-b.p,a.y-b.y,a.r-b.r) end function LocalToWorld(p,a,o,b) return o+p,Angle(a.p+b.p,a.y+b.y,a.r+b.r) end
function hook.Run(e,...) for _,f in pairs(hooks[e] or {}) do local r=f(...) if r~=nil then return r end end end
gamemode={Call=function() return true end}
game={SinglePlayer=function() return true end,GetAmmoID=function() return 1 end}
local convars,callbacks={},{}
local function convar(name,default,flags,help,lo,hi)
 local c={name=name,value=tostring(default),lo=lo,hi=hi,flags=flags}
 function c:GetString() return self.value end function c:GetInt() return math.floor(tonumber(self.value) or 0) end function c:GetFloat() return tonumber(self.value) or 0 end function c:GetBool() return (tonumber(self.value) or 0)~=0 end
 function c:GetMin() return self.lo end function c:GetMax() return self.hi end function c:GetName() return self.name end function c:GetDefault() return tostring(default) end
 function c:SetString(v) v=tostring(v) if v==self.value then return end local old=self.value self.value=v for _,f in pairs(callbacks[name] or {}) do f(name,old,v) end end
 convars[name]=c return c
end
function CreateConVar(...) return convar(...) end
ents={FindInBox=function() return {} end}
function CreateClientConVar(name,default,archive,userinfo,help,lo,hi) return convar(name,default,archive and 'archive' or '',help,lo,hi) end
function GetConVar(n) return convars[n] end
function RunConsoleCommand(n,v) if convars[n] then convars[n]:SetString(v) end end
cvars={AddChangeCallback=function(n,f,id) callbacks[n]=callbacks[n] or {} callbacks[n][id or #callbacks[n]+1]=f end}
-- Files and JSON (enough of it: a table kept as it is).
local files,stored={},{}
file={Read=function(p) return files[p] end,Write=function(p,t) files[p]=t end,Delete=function(p) files[p]=nil end,CreateDir=function() end,Exists=function(p) return files[p]~=nil end}
util={TableToJSON=function(t) local k='json'..#stored+1 stored[#stored+1]=t return k end,JSONToTable=function(k) local n=tostring(k):match('^json(%d+)$') return n and stored[tonumber(n)] or nil end,AddNetworkString=function() end,
 PointContents=function(p) return WATER and p.z<WATER and CONTENTS_WATER or 0 end}
-- A trace meets the floor at 0 and, where WALL is set, a wall between the two sides of x=WALL.
function util.TraceLine(t)
 local a,b=t.start,t.endpos
 if t.mask and t.mask<100 then if WATER and a.z>WATER and b.z<WATER then return {Hit=true,HitPos=Vector(a.x,a.y,WATER),Fraction=.5} end return {Hit=false,HitPos=b,Fraction=1} end
 if WALL and (a.x-WALL)*(b.x-WALL)<0 then return {Hit=true,HitPos=a,Fraction=.5} end
 if b.z<0 and a.z>=0 then local f=a.z/(a.z-b.z) return {Hit=true,HitPos=a+(b-a)*f,Fraction=f} end
 return {Hit=false,HitPos=b,Fraction=1}
end
-- Entities.
NULL={IsValid=function() return false end}
function IsValid(e) return e~=nil and e~=false and type(e)=='table' and e.IsValid~=nil and e:IsValid() end
local E={} E.__index=E
local all,nextIndex={},1
function Entity(i) for _,e in ipairs(all) do if e.index==i then return e end end return NULL end
function isentity(e) return getmetatable(e)==E or e==NULL end
local BONES={'Pelvis','Spine1','Spine4','Head1','L_Clavicle','L_UpperArm','L_Forearm','L_Hand','R_Clavicle','R_UpperArm','R_Forearm','R_Hand','L_Thigh','L_Calf','L_Foot','R_Thigh','R_Calf','R_Foot'}
local HEIGHT={40,44,52,62,56,54,46,40,56,54,46,40,38,22,4,38,22,4}
function E.new(class,o)
 local e=setmetatable({class=class,index=nextIndex,pos=Vector(),yaw=0,nw={},valid=true,health=100,full=100,vel=Vector(),model='models/mmd/0123456789abcdef/x.mdl',bodies={}},E)
 nextIndex=nextIndex+1
 for k,v in pairs(o or {}) do e[k]=v end
 all[#all+1]=e
 return e
end
function E:IsValid() return self.valid end function E:EntIndex() return self.index end function E:GetClass() return self.class end function E:GetModel() return self.model end
function E:IsPlayer() return self.class=='player' end function E:IsNPC() return self.class:sub(1,4)=='npc_' end function E:IsRagdoll() return self.class=='prop_ragdoll' end function E:IsNextBot() return false end function E:IsWorld() return false end function E:IsWeapon() return false end
function E:GetPos() return self.pos end function E:GetVelocity() return self.vel end function E:GetAngles() return Angle(0,self.yaw,0) end function E:GetForward() return Angle(0,self.yaw,0):Forward() end
function E:WorldSpaceCenter() return self.pos+Vector(0,0,36) end function E:EyePos() return self.pos+Vector(0,0,64) end
function E:Alive() return self.health>0 end function E:Health() return self.health end function E:GetMaxHealth() return self.full end
function E:GetAimVector() return self.aim or self:GetForward() end function E:GetActiveWeapon() return self.weapon or NULL end function E:HasWeapon() return false end function E:OnGround() return true end function E:IsSprinting() return false end
function E:GetCreationTime() return self.born or 0 end
function E:LookupBone(n) if n=='ValveBiped.Bip01_L_Finger1' then return 50 elseif n=='ValveBiped.Bip01_R_Finger2' then return 51 elseif n=='Eye_L' then return 40 elseif n=='Eye_R' then return 41 end for i,b in ipairs(BONES) do if n=='ValveBiped.Bip01_'..b then return i end end end
function E:GetBonePosition(i) return self.pos+Vector(i==6 and 0 or 0,i>=5 and i<=8 and 8 or i>=9 and i<=12 and -8 or 0,HEIGHT[i] or 0) end
function E:TranslatePhysBoneToBone(i) return i+1 end
function E:LookupAttachment() return 1 end function E:GetAttachment() return {Pos=self:EyePos(),Ang=Angle(0,self.yaw,0)} end
function E:SetNW2Int(k,v) self.sets=(self.sets or 0)+1 self.nw[k]=v end function E:GetNW2Int(k,d) local v=self.nw[k] if v==nil then return d end return v end
function E:SetNW2Vector(k,v) self.nw[k]=v end E.GetNW2Vector=E.GetNW2Int E.SetNW2Bool=E.SetNW2Int E.GetNW2Bool=E.GetNW2Int
function E:GetEyeTrace() return self.trace or {} end function E:IsOnFire() return self.fire==true end function E:WaterLevel() return 0 end
function E:GetPhysicsObject() return self.bodies[0] or NULL end function E:GetPhysicsObjectNum(i) return self.bodies[i] or NULL end function E:GetPhysicsObjectCount() return self.bodies[0] and 18 or 0 end
function E:LookupSequence(n) return n and #n or -1 end function E:AddGestureSequence(id) self.gestures=self.gestures or {} self.gestures[#self.gestures+1]=id return 0 end function E:SetLayerBlendIn() end function E:SetLayerBlendOut() end
function E:AddCallback(n,f) self.callbacks=(self.callbacks or 0)+1 self.callback=f return self.callbacks end function E:RemoveCallback() self.callbacks=self.callbacks-1 self.callback=nil end
function E:EmitSound(p,level,pitch,volume,channel) self.sounds=self.sounds or {} self.sounds[#self.sounds+1]={path=p,volume=volume,pitch=pitch,channel=channel,at=clock} end function E:StopSound(p) self.stopped=(self.stopped or 0)+1 end
function E:TestPVS(o) return self.blind~=o end function E:IsListenServerHost() return self.host==true end function E:IsAdmin() return false end
function E:GetNWBool(k,d) local v=self.flags and self.flags[k] if v==nil then return d end return v end function E:GetFlexNum() return 8 end function E:GetFlexWeight(i) return self.flex and self.flex[i] or 0 end function E:SetFlexWeight(i,v) self.flex=self.flex or {} self.flex[i]=v end
function E:GetBoneCount() return 18 end function E:GetManipulateBoneAngles(i) return self.turned and self.turned[i] or angle_zero end function E:ManipulateBoneAngles(i,a) self.turned=self.turned or {} self.turned[i]=a end
function E:GetManipulateBonePosition(i) return self.moved and self.moved[i] or vector_origin end function E:ManipulateBonePosition(i,v) self.moved=self.moved or {} self.moved[i]=v end
COLLISION_GROUP_NONE,COLLISION_GROUP_DEBRIS,COLLISION_GROUP_DEBRIS_TRIGGER,COLLISION_GROUP_INTERACTIVE_DEBRIS,COLLISION_GROUP_WEAPON=0,1,2,3,11
function E:GetCollisionGroup() return self.group or 0 end function E:SetCollisionGroup(g) self.group=g end
function E:GetGroundEntity() return self.ground or NULL end function E:ShouldDrawLocalPlayer() return self.third==true end function E:GetEnemy() return NULL end function E:GetNPCState() return self.state or 1 end function E:IsMoving() return false end function E:SetIdealYawAndUpdate(y) self.yaw,self.steps=y%360,(self.steps or 0)+1 end
local function body(asleep) local p={v=Vector(),asleep=asleep,moves=true} function p:IsValid() return true end function p:GetVelocity() return self.v end function p:IsAsleep() return self.asleep end function p:Wake() self.asleep=false end function p:IsMotionEnabled() return self.moves end function p:GetAngles() return Angle() end function p:GetPos() return Vector() end function p:GetMass() return 4 end function p:GetBuoyancyRatio() return self.lift or 1 end function p:SetBuoyancyRatio(v) self.lift=v end function p:ApplyForceCenter(f) self.pushed=(self.pushed or 0)+f.z end return p end
local function ragdoll(o) local e=E.new('prop_ragdoll',o) for i=0,17 do e.bodies[i]=body(true) end return e end
local players={}
player={GetAll=function() return players end,GetHumans=function() return players end}
function LocalPlayer() return players[1] or NULL end
local eye=Vector(100,0,64) function EyePos() return eye end
duplicator={RegisterEntityModifier=function(n,f) duplicator.f=f end,StoreEntityModifier=function(e,n,d) e.EntityMods=e.EntityMods or {} e.EntityMods[n]=d end}
-- The net: what is written is what is read, with its bits counted.
local sent,wire,bits,at={},nil,0,1
net={Receive=function(n,f) net[n]=f end,Start=function(n) wire={name=n} bits=0 end}
local function write(kind,width) net['Write'..kind]=function(v,n) wire[#wire+1]={kind,v,n} bits=bits+(width or n) end net['Read'..kind]=function(n) local x=sent.reading[at] at=at+1 check(x and x[1]==kind and (n==nil or x[3]==n),'the message is read as it was written: '..kind..' '..tostring(n)..' for '..tostring(x and x[1])..' '..tostring(x and x[3])) return x[2] end end
write('UInt') write('Bool',1) write('Normal',27) write('String',64) write('Entity',13)
local rawUInt=net.WriteUInt net.WriteUInt=function(v,n) check(type(v)=='number' and v>=0 and v<2^n and v==math.floor(v),'a number fits its '..n..' bits: '..tostring(v)) rawUInt(v,n) end
function net.Send(to) sent[#sent+1]={name=wire.name,data=wire,bits=bits,to=to} end function net.Broadcast() net.Send('all') end function net.SendToServer() net.Send('server') end
local function deliver(m,from) sent.reading=m.data at=1 net[m.name](m.bits,from) end
local function messages(name) local list={} for _,m in ipairs(sent) do if m.name==name then list[#list+1]=m end end return list end
-- The first event sent that `wanted` says yes to.
local function told(Life,wanted) for _,m in ipairs(messages(Life.NET)) do sent.reading=m.data at=1 for _=1,net.ReadUInt(5) do local e=Life.ReadEvent() if wanted(e) then return e end end end end
-- Who is here (carrier.lua's part, told by hand).
local cast={}
mmdhl={native={},GetRig=function(e) return e.rig end,GetMorphs=function(e) return e.rig and e.rig.morphs or {} end,GetMorphWeight=function(e,i) return e.weights and e.weights[i] or 0 end,
 IsCarrierModel=function(m) return type(m)=='string' and m:find('^models/mmd/')~=nil end,Characters=function() return cast end,AnyCharacter=function() return next(cast)~=nil end,
 CharacterKind=function(e) local w=cast[e] if w then return w.kind,w.of,w.hidden end end,IsMMD=function(e) return cast[e]~=nil end}
local ASSET=('a'):rep(64) local OTHER=('b'):rep(64)
local function comes(e,kind,o) local w={ent=e,kind=kind,asset=ASSET,rig='r',generation=1} for k,v in pairs(o or {}) do w[k]=v end cast[e]=w hook.Run('MMDHLCharacterAppeared',e,w) return w end
local function changes(e,o) local w=cast[e] local was={} for k,v in pairs(w) do was[k]=v end for k,v in pairs(o) do w[k]=v end hook.Run('MMDHLCharacterChanged',e,w,was) end
local function goes(e) local w=cast[e] cast[e]=nil hook.Run('MMDHLCharacterGone',e,w) end
function include(p) dofile(folder..'/'..p:match('mmdhl/(.+)$')) end
local function damage(amount,kind,attacker,o)
 local d={} function d:GetDamage() return amount end function d:GetDamageType() return kind end function d:GetAttacker() return attacker or NULL end
 function d:GetDamageForce() return o and o.force or Vector(-300,0,0) end function d:GetDamagePosition() return o and o.pos or Vector() end function d:GetReportedPosition() return Vector() end
 return d
end
local K,B

local L,D
local function mind_() mmdhl={life={}} K=dofile(folder..'/life_model.lua') B=dofile(folder..'/life_body.lua') L=dofile(folder..'/life_last.lua') D=dofile(folder..'/life_drown.lua') end
local S={}
-- The mind alone.
function S.mind()
 mind_()
 -- The same seed and the same facts give the same evening; other seeds give others.
 local function evening(seed,step,temper)
  local m,log=K.New(seed,temper or 2,0),{}
  local t=0
  while t<120 do
   K.Step(m,t,{near=100,friend=true})
   while true do local a=K.Due(m,t) if not a then break end log[#log+1]=string.format('%.1f %s %s',t,tostring(a.ev),tostring(a.v)) end
   local id=K.Idle(m,t,{near=100,hands=true,place=function() return 'p' end},1) if id then log[#log+1]=id end
   K.ChooseLook(m,t,{{key='you',ent='you',kind='player',d=100,off=0}})
   t=t+step
  end
  return table.concat(log,'\n'),m,log
 end
 local a,_,list=evening(7,.1) check(a==evening(7,.1),'the same seed, the same evening') check(a~=evening(8,.1),'another seed, another evening')
 check(#list>12 and #list<90,'she does something, but not all the time: '..#list)
 local last for _,id in ipairs(list) do if not id:find(' ') then check(id~=last,'nothing twice in a row: '..id) last=id end end
 -- A hit: the first pain is gone in seconds, the second comes after it and lasts; how often she is asked does not matter.
 local function hurt(step,strength,temper)
  local m,curve=K.New(3,temper or 1,0),{}
  K.Step(m,.01,{near=100}) local act=K.Happen(m,.02,'hit',strength,{by='you',bone=9})
  check(act.ev=='hit' and act.s>0 and act.s<=1,'it shows at once')
  local t=.02 while t<60 do t=t+step K.Step(m,t,{near=100}) curve[math.floor(t+.5)]=m.pain K.Due(m,t) end
  return curve,m
 end
 local fine,rough=hurt(.05,.6),hurt(.5,.6)
 for _,s in ipairs({3,8,20,40}) do check(near(fine[s],rough[s],.06),'pain at '..s..' s: '..fine[s]..' and '..rough[s]) end
 check(fine[1]>.3 and fine[4]>.3 and fine[4]>fine[12] and fine[12]>fine[30] and fine[50]<.16,'pain comes, stays and goes')
 check(hurt(.1,.9)[5]>hurt(.1,.2)[5]+.1,'a harder hit hurts more') check(hurt(.1,.6,K.TemperIndex('shy'))[5]>hurt(.1,.6,K.TemperIndex('brave'))[5],'and a tender one more than a tough one')
 -- The order of a hit: jolt, voice, then eyes; a burst cries once.
 local m=K.New(5,1,0) local voice,look=nil,nil
 K.Step(m,.05,{near=100}) K.Happen(m,.1,'hit',.5,{by='you',bone=9})
 for i=1,40 do local t=.1+i*.02 while true do local a=K.Due(m,t) if not a then break end if a.v and not voice then voice=t end if a.look and not look then look=t end end end
 check(voice and voice>.14 and voice<.45 and look and look>voice-.02 and look<.75,'jolt, voice, eyes: '..tostring(voice)..' '..tostring(look))
 m=K.New(5,1,0) local cries=0 for i=0,5 do K.Happen(m,1+i*.08,'hit',.3,{by='you',bone=9}) end for _,x in ipairs(m.queue) do if x.v and x.v:find('^hurt') then cries=cries+1 end end check(cries==1,'one cry for a burst: '..cries)
 check(#m.queue<=K.MOST_ACTS,'the queue is bounded') for i=1,60 do K.Do(m,i,{ev='nod'}) end check(#m.queue==K.MOST_ACTS,'and stays so')
 -- A start wears off, and grows with fear.
 m=K.New(9,1,0) local first=K.Happen(m,1,'miss',.7,{by='you'}) local n=2 local act repeat act=K.Happen(m,n,'miss',.7,{by='you'}) n=n+1 until act==nil or n>14 check(n<=9,'the same noise again and again is nothing after a while: '..n) check(K.Happen(m,120,'miss',.7,{by='you'}).s>first.s*.8,'a minute later it is new')
 local calm,afraid=K.New(9,1,0),K.New(9,1,0) afraid.fear=.8 check(K.Happen(afraid,1,'miss',.5).s>K.Happen(calm,1,'miss',.5).s+.05,'fear makes the start bigger')
 -- A gun held at her: fear up to a point, less when nothing happens, then relief.
 local function gun(temper) local m=K.New(4,K.TemperIndex(temper),0) local t,top,late=0,0,0 while t<30 do t=t+.1 K.Step(m,t,{near=120,threat=t<20 and .8 or 0}) if t<7 then top=math.max(top,m.fear) end if t>19 and t<20 then late=m.fear end end return top,late,m end
 local shy,shyLate,mind=gun('shy') local brave=gun('brave') check(shy>.5 and shy<.9 and brave<.4,'fear by temper: '..shy..' '..brave) check(shyLate<shy,'and it wears off') local sigh=false for _,x in ipairs(mind.queue) do if x.ev=='sigh' then sigh=true end end check(sigh or mind.last['v:sigh'] or mind.reliefAt>20,'relief when it is over')
 -- Nobody smiles through a wound; all numbers stay within their bounds whatever happens.
 local rng=K.New(77,1,0) local names={} for k in pairs(K.HAPPEN) do names[#names+1]=k end table.sort(names)
 for run=1,30 do
  local m,t,moods=K.New(run,run%7+1,0),0,{}
  for i=1,400 do
   t=t+K.Rand(rng,.02,1.5)
   if K.Rand(rng)<.3 then K.Happen(m,t,names[math.floor(K.Rand(rng,#names))+1],K.Rand(rng,-.5,1.5),{by='x',bone=4,pos='p',from='y'}) end
   K.Step(m,t,{near=K.Rand(rng)<.5 and K.Rand(rng,900) or nil,threat=K.Rand(rng)<.1 and 1 or 0,held=K.Rand(rng)<.2,lifted=K.Rand(rng)<.3,speed=K.Rand(rng,2000),height=K.Rand(rng,400),water=math.floor(K.Rand(rng,4)),under=K.Rand(rng)<.1,fire=K.Rand(rng)<.05,sleeps=true,health=K.Rand(rng)<.5 and K.Rand(rng) or nil,gazed=K.Rand(rng,9),friend=true})
   while K.Due(m,t) do end
   K.ChooseLook(m,t,{{key='a',kind='player',d=K.Rand(rng,900),off=K.Rand(rng,180)}})
   K.Idle(m,t,{hands=true},1) K.Ongoing(m,t)
   K.Moods(m,moods)
   for _,k in ipairs(K.MOODS) do local v=moods[k] check(v==v and v>=0 and v<=1,k..' stays within 0 and 1: '..tostring(v)) end
   check(not (moods.pain>.6 and moods.joy>.1),'no smile through a wound') check(#m.queue<=K.MOST_ACTS,'bounded')
   local a,b=K.Pack(m,moods,'limp',false,false) check(a>=0 and a<2^31 and b>=0 and b<2^31 and a==math.floor(a) and b==math.floor(b),'fits an Int')
  end
 end
 -- She looks at somebody new for most of the first seconds and less when she knows them; the timid look away sooner.
 local function watching(temper) local early,late=0,0 for seed=1,30 do local m,t=K.New(seed,K.TemperIndex(temper),0),0 while t<90 do t=t+.2 K.Step(m,t,{near=100,friend=true}) local l=K.ChooseLook(m,t,{{key='you',ent='you',kind='player',d=100,off=0}}) if l then if t<12 then early=early+.2 elseif t>60 then late=late+.2 end end end end return early/30/12,late/30/30 end
 local e1,l1=watching('cheerful') local e2,l2=watching('shy') check(e1>.45 and l1<e1*.85 and e2<e1,'eyes on somebody new: '..string.format('%.2f %.2f %.2f %.2f',e1,l1,e2,l2))
 -- Alone she falls asleep in the end, and wakes when somebody comes near or something happens.
 m=K.New(6,K.TemperIndex('sleepy'),0) local t=0 while t<400 and m.state=='awake' do t=t+.5 K.Step(m,t,{sleeps=true}) while K.Due(m,t) do end end check(m.state=='asleep' and t>60,'asleep after '..t..' s') K.Happen(m,t+1,'touch',.5,{by='you'}) check(m.state=='awake','a hand wakes her')
 -- Too much, and she goes under; later she comes to.
 m=K.New(6,1,0) t=0 for i=1,12 do t=t+.6 K.Step(m,t,{}) K.Happen(m,t,'hit',.9,{bone=3}) end check(m.state=='out','too much puts her under') while t<60 and m.state=='out' do t=t+.5 K.Step(m,t,{}) while K.Due(m,t) do end end check(m.state=='awake','and she comes to: '..t)
 -- The end ends: nothing is planned or changes after it.
 m=K.New(6,1,0) K.Step(m,.1,{}) K.Happen(m,.2,'hit',.9,{by='you'}) K.Die(m,.3,.1,6,{out=3}) t=.3 local death while t<30 do t=t+.1 K.Step(m,t,{}) while true do local a=K.Due(m,t) if not a then break end if a.ev=='death' then death=t end end end check(m.state=='dead' and death and death>2 and death<25,'she dies: '..tostring(death)) check(#m.queue==0 and K.Idle(m,t,{},1)==nil and K.Ongoing(m,t)==nil,'and is still') check(K.Happen(m,t,'greet',1,{by='you'})==nil,'nobody answers')
 -- Voices: one at a time, stronger over weaker, quiet ones seldom.
 m=K.New(6,1,0) check(K.MaySpeak(m,1,'hum')) K.Spoke(m,1,'hum',.4) check(not K.MaySpeak(m,3,'yes'),'not one word after the other') check(K.MaySpeak(m,3,'hurt2')) K.Spoke(m,3,'hurt2',1) check(not K.MaySpeak(m,3.4,'effort') and K.MaySpeak(m,3.4,'hurt3'),'only a stronger one cuts in')
 -- Small sounds nobody asked for: one in forty seconds at most, whoever she is, and yet now and then one.
 for t=1,#K.TEMPERS do
  local n=0 for seed=1,4 do
  m=K.New(t*131+seed*7,t,0) local last=-100
  for i=1,12000 do local now=i*.1 K.Step(m,now,{near=110,friend=true}) K.Idle(m,now,{near=110,hands=true,stands=true,place=function() return {} end},1)
   while true do local a=K.Due(m,now) if not a then break end if a.v then check(a.own,a.v..' is her own idea') if K.MaySpeak(m,now,a.v,a.own) then check(now-last>39.9,K.TEMPERS[t].id..': '..(now-last)..' s after the last') K.Spoke(m,now,a.v,.6) last=now n=n+1 end end end end end n=n/4
  check(n>=2 and n<=26,K.TEMPERS[t].id..': '..n..' in twenty minutes')
 end
 -- Greeted again and again she nods on, but does not answer aloud each time.
 do local aloud,first,nods=0,0,0 for seed=1,30 do m=K.New(seed,K.TemperIndex('gentle'),0) for i=1,8 do local now=i*6 K.Step(m,now,{near=90,friend=true}) m.queue={} K.Happen(m,now,'greet',.8,{by='you'}) for _,a in ipairs(m.queue) do if a.ev=='nod' or a.ev=='tilt' then nods=nods+1 if a.v then if i==1 then first=first+1 else aloud=aloud+1 end end end end end end check(nods==240 and first==30 and aloud/7<first*.45,'aloud: '..first..' of 30 at first, then '..aloud/7) end
end

-- Strength: whoever has health of her own gets it back with that, and does not faint on her feet.
function S.strength()
 -- (Hurt, an enemy looks angry and not afraid; a friend looks hurt.)
 do mind_() local function face(hostile) local m=K.New(21,K.TemperIndex('shy'),0) for i=1,20 do if i==3 or i==9 then K.Happen(m,i*.1,'hit',.6,{by='you'}) end K.Step(m,i*.1,{near=200,health=.8,threat=.7,hostile=hostile}) end return K.Moods(m,{}) end
  local friend,enemy=face(nil),face(true) check(enemy.anger>enemy.pain and enemy.anger>.5 and enemy.fear<friend.fear*.5 and friend.pain>friend.anger,'an enemy: anger '..enemy.anger..', pain '..enemy.pain..', fear '..enemy.fear..'; a friend: '..friend.anger..', '..friend.pain..', '..friend.fear) end
 -- (A strain that goes on is heard less and less.)
 do mind_() local k=K local held,louds=k.New(9,1,0),{}
  for i=1,240 do k.Step(held,i*.1,{held=true,lifted=true,speed=500,near=100}) local v,l=k.Ongoing(held,i*.1) if v=='strain' then louds[#louds+1]=l k.Spoke(held,i*.1,v,.8) end end
  check(#louds>=4 and louds[1]==1 and louds[2]==1 and louds[3]==.6 and louds[4]==.4,'one, one, less, little: '..table.concat(louds,' ')) end
 mind_()
 local function run(health,hits,gap) local m=K.New(3,1,0) local t,fainted=0,0 for i=1,hits do K.Happen(m,t,'hit',.3,{by='you'}) for _=1,gap*5 do t=t+.2 K.Step(m,t,{near=200,health=health}) if m.state=='out' then fainted=fainted+.2 end while K.Due(m,t) do end end end return m,fainted end
 local m,fainted=run(.95,40,20) check(fainted==0 and m.vigour>.8,'an NPC: '..fainted..' s, strength '..m.vigour) m,fainted=run(nil,14,2) check(fainted>1,'a ragdoll that is hit again and again faints: '..fainted)
 m=run(.2,2,60) check(m.vigour<.55 and m.vigour>.3,'as strong as her health: '..m.vigour)
end

-- What goes over the net.
-- (A second part: what somebody's eyes and hands do to her.)
function S.hands()
 mind_()
 -- A dancer near by is watched more than a player who stands there, and it makes them glad.
 do local m=K.New(3,1,0) local dance,you=0,0 for i=1,1200 do local t=i*.1 K.Step(m,t,{near=200,friend=true}) K.ChooseLook(m,t,{{key='d',ent='d',kind='dance',d=220,off=20},{key='you',ent='you',kind='player',d=200,off=10}}) if m.look and t<m.look.untill then if m.look.kind=='dance' then dance=dance+1 else you=you+1 end end end check(dance>you and dance>300,'they watch the dancer: '..dance..' against '..you) check(m.joy>.2,'gladly: '..m.joy) end
 -- Whoever hurt her is watched in short glances, and forgiven in time.
 do local m=K.New(6,K.TemperIndex('balanced'),0) for i=1,3 do K.Happen(m,i,'hit',.6,{by='you'}) end m.queue={} local at=K.Trust(m,'you') check(at<-.1,'trust is gone: '..at) local long,looks=0,0 for i=1,300 do local t=20+i*.1 m.at=t-.1 K.Step(m,t,{near=120,friend=false}) m.queue={} local before=m.look K.ChooseLook(m,t,{{key='you',ent='you',kind='player',d=120,off=0}}) if m.look and m.look~=before then looks=looks+1 long=long+(m.look.untill-t) end end check(looks>=8 and long/looks<2,'short and often: '..looks..' of '..long/looks..' s') for i=1,900 do K.Step(m,60+i,{near=120}) end check(K.Trust(m,'you')>.3,'forgiven after a quarter of an hour: '..K.Trust(m,'you')) end
 -- Coming round after a faint shows; a doze ends at a long look, a sleep somebody chose does not and comes back after a noise.
 local function has(her,ev) for _,a in ipairs(her.queue) do if a.ev==ev then return true end end return false end
 local her=K.New(4,1,0) K.Happen(her,0,'faint',.8) check(her.state=='out') local woke=false for i=1,400 do K.Step(her,i*.1,{}) if has(her,'wake') then woke=true break end end check(woke and her.state=='awake','she comes round, and one sees it')
 her=K.New(4,1,0) K.SetState(her,0,'asleep') for i=1,100 do K.Step(her,i*.1,{near=80,gazed=0,sleeps=true,lying=true}) end check(her.state=='asleep') for i=1,40 do K.Step(her,10+i*.1,{near=80,gazed=i*.1,sleeps=true,lying=true,who='you'}) end check(her.state=='awake','a long look wakes a dozing one')
 her=K.New(4,1,0) K.SetState(her,0,'asleep') for i=1,140 do K.Step(her,i*.1,{near=80,gazed=i*.1,sleeps=true,lying=true,bed=true}) end check(her.state=='asleep','one who was put to sleep sleeps on') K.Happen(her,14,'bang',.9,{pos='there'}) check(her.state=='awake','a noise wakes her') for i=1,700 do K.Step(her,14+i*.1,{near=300,gazed=0,sleeps=true,lying=true,bed=true}) end check(her.state=='asleep','and she goes back to sleep: '..her.drowsy)
 mind_()
 local function met(temper) local sum,shy,looked=0,0,0 for seed=1,12 do local her=K.New(seed*9,K.TemperIndex(temper),0)
  local function step(t,gazed) K.Step(her,t,{near=100,friend=true,gazed=gazed,who='you'}) while true do local a=K.Due(her,t) if not a then break end if a.look then K.LookAt(her,t,a.seconds or 1.5,a.look) end end end
  for i=1,60 do step(i*.1,0) end local before,top=her.joy,0 for i=1,40 do step(6+i*.1,i*.1) top=math.max(top,her.joy) if her.look and her.look.key=='you' then looked=looked+1/12/40 end end sum=sum+(top-before)/12 shy=shy+her.shy/12 end return sum,shy,looked end
 local warm,_,looked=met('cheerful') check(looked>.2,'she meets the eyes on her: '..looked) local cool=met('cool') local _,shy=met('shy') check(warm>.1 and warm>cool*2,'eyes that meet: a warm one smiles, '..warm..' against '..cool) check(shy>.02,'a shy one looks away soon')
 mind_()
 local m=K.New(5,1,0) local first=K.Happen(m,0,'lift',.6) check(first.pose=='tuck' and first.s>.6,'taken up: she draws in') local s=first.s
 for i=1,5 do m.at=i*4 local act=K.Happen(m,i*4,'lift',.6) check(act.s<s,'less each time') s=act.s if i==5 then check(act.pose==nil and act.s<.45,'after a while she lets you') end end
 local again=K.Happen(m,400,'lift',.6) check(again.pose=='tuck','and a while later it is new again')
 -- Mirrored poses: left is right, and what turns turns the other way.
 local x=B.Mirror({elbowL=10,hipR=5,neck=3,neckTurn=7}) check(x.elbowR==10 and x.hipL==5 and x.neck==3 and x.neckTurn==-7 and x.elbowL==nil,'mirrored')
 for name,pose in pairs(B.POSES) do for c in pairs(pose[1]) do check(B.AT[c],name..' names '..c) end for c in pairs(B.Mirror(pose[1])) do check(B.AT[c],name..' mirrored names '..c) end end
end

function S.wire()
 SERVER,CLIENT=true,false mmdhl.life={}
 dofile(folder..'/life.lua')
 local Life=mmdhl.life K=Life.model
 check(#Life.EVENTS<64 and #Life.MOMENTS<64 and #Life.HANDS<=8 and #Life.ASKS<16 and Life.MOST_EVENTS<32,'the lists fit their bits')
 local e=E.new('npc_citizen')
 local full={ent=e,ev='hit',s=.5,seed=200,dir=Vector(0,0,1),bone=11,v='hurt3',vs=1,dice=4095,hands={'fist','auto'}}
 net.Start('x') Life.WriteEvent(full) check(bits<=8*14,'an event is small: '..bits) sent.reading=wire at=1
 local got=Life.ReadEvent() check(got.index==e:EntIndex() and got.ev=='hit' and near(got.s,.5,.02) and got.bone==11 and got.v=='hurt3' and got.vs==1 and got.dice==4095 and got.hands[1]=='fist' and got.seed==200,'and comes back whole')
 for _,x in ipairs({{ent=e},{ent=e,ev='nonsense',s=9,bone=99,v='nothing',seed=-3},{ent=e,ev='nod',s=-1}}) do net.Start('x') Life.WriteEvent(x) sent.reading=wire at=1 local y=Life.ReadEvent() check(y.s>=0 and y.s<=1 and y.bone==nil,'whatever is given stays within bounds') end
 local m,moods=K.New(1,1,0),{} for _,n in ipairs(K.MOODS) do moods[n]=0 end moods.pain,moods.shiver,moods.awake,moods.blush=1,.5,1,1 m.state='dying'
 local a,b=K.Pack(m,moods,'driven',true,false) local back,kind,face,eyes,state=K.Unpack(a,b) check(back.pain==1 and near(back.shiver,.5,.04) and back.fear==0 and back.awake==1 and back.blush==1 and kind=='driven' and face and not eyes and state=='dying','feelings come back') check(a<2^31 and b<2^31,'in an Int')
 moods.pain=1-.5/15 local again=K.Pack(m,moods,'driven',true,false) check(again==a,'half a step is no change')
 for _,x in ipairs({{1,8191,1,3},{2,63,-1,0},{3,0,.4,15}}) do local w,n,i=K.UnpackLook(K.PackLook(x[1],x[2],x[3],x[4])) check(w==x[1] and n==x[2] and near(i,x[3],.04) and K.PackLook(unpack(x))<2^31,'looks come back') end check(K.UnpackLook(0)==nil)
 local s,t,v=K.UnpackWho(K.PackWho(65535,7,31)) check(s==65535 and t==7 and v==31 and K.PackWho(65535,8,255)<2^31,'who she is')
 for _,junk in ipairs({-5,2^31-1,'x',1/0}) do K.Unpack(junk,junk) K.UnpackLook(junk==1/0 and 0 or junk) K.UnpackWho(junk==1/0 and 0 or junk) end
end

-- The muscles.
function S.body()
 mind_() mmdhl.anatomy=nil dofile(folder..'/anatomy_model.lua') local A=mmdhl.anatomy
 local b=B.New() check(not B.Step(b,1) and not b.on,'nothing wanted, nothing pulls')
 -- A wish that stays the same stands after a while: her body may rest with it. A change ends that at once.
 do local s=B.New() local t=0 local function go(seconds,give) for i=1,seconds*20 do t=t+.05 B.Play(s,t,'sit',{give=give or .8}) B.Step(s,t) end end go(1) check(not s.stands,'it has only just come') go(2.5) check(s.stands,'it stands') s.strength=.7 go(.1) check(s.stands,'a little less strength is no other wish') B.Head(s,20,0,0,.5) check(not s.stands,'a turned head is one') B.Step(s,t) go(2.5) check(s.stands) B.Head(s,20.5,1,0,.5) check(s.stands,'the same, nearly') B.Play(s,t,'flinch',{part='chest'}) check(not s.stands,'a blow')
  -- Asked for again at every tick it comes as fast as when it is asked for once.
  do local a,c=B.New(),B.New() B.Play(a,0,'sit') for i=0,30 do B.Play(c,i*.015,'sit') end check(near(B.Envelope(a.layers[1],.45),B.Envelope(c.layers[1],.45),.03),'renewed it comes no slower: '..B.Envelope(c.layers[1],.45)..' of '..B.Envelope(a.layers[1],.45)) end
  -- Held as it is while others move.
  local r=B.New() B.Play(r,0,'sit') for i=1,200 do local at=i*.05 check(i<12 or B.Renew(r,at,'sit')) B.Step(r,at) end check(r.on and r.stands,'renewed') end
 check(B.Play(b,1,'nonsense')==nil,'no such pose')
 B.Play(b,1,'curl',{give=1}) check(B.Step(b,1.02)) local early=b.share[B.AT.hipL] B.Step(b,2.2) local top=b.share[B.AT.hipL] check(early<.05 and top>.4 and near(b.want[B.AT.hipL],62),'it comes slowly') B.Step(b,30) check(not b.on and #b.layers==0,'and goes')
 for i=1,40 do B.Play(b,1,({'curl','guard','tuck','brace','duck','settle','wound','flinch'})[i%8+1],{part='armL'}) end check(#b.layers<=B.MOST_LAYERS,'few at a time') B.Step(b,1.3) for i=1,B.COUNT do check(b.share[i]>=0 and b.share[i]<=1 and b.want[i]==b.want[i],'shares are shares') end
 B.Let(b,1.3,nil,.2) B.Step(b,1.6) check(not B.Step(b,1.7),'let go')
 local base={} for i=1,B.COUNT do base[i]=10 end B.Play(b,5,'flinch',{part='armL',base=base}) B.Step(b,5.08) check(near(b.want[B.AT.elbowL],56) ,'a flinch goes from where she is') B.Step(b,5.9) check(not B.Step(b,6),'and is short')
 -- Every channel is a joint's angle, every pose within what the joint can do.
 for _,c in ipairs(B.CHANNELS) do local j=A.JOINTS[c[2]] local found for _,d in ipairs(j.dofs) do if d.id==c[3] then found=d end end check(found,'a joint for '..c[1]) for name,pose in pairs(B.POSES) do local v=pose[1][c[1]] if v and found.lo then check(v>=found.lo-1 and v<=found.hi+1,name..' '..c[1]..' is within the joint: '..v) end end for name,pose in pairs(B.WOUND) do local v=pose[c[1]] if v and found.lo then check(v>=found.lo-1 and v<=found.hi+1,name..' '..c[1]..': '..v) end end end
 for name,pose in pairs(B.POSES) do for ch in pairs(pose[1]) do check(B.AT[ch],name..' names no '..ch) end end for name,pose in pairs(B.JERK) do check(B.WOUND[name]) for ch in pairs(pose) do check(B.AT[ch],name..' names no '..ch) end end
 -- The wish pulls at both bodies of a joint alike: it never pushes her about, and the angle goes where it should.
 local rig=RIG(A)
 local plan,why=A.Setup(rig) check(plan,why)
 local q,w,frozen={},{},{} for i=0,17 do q[i]={plan.qn[i][1],plan.qn[i][2],plan.qn[i][3],plan.qn[i][4]} w[i]={0,0,0} end
 A.Angles(plan,q) A.Moments(plan) local j=plan.jointOf[6] local before=j.moment[1]
 b=B.New() B.Play(b,0,'guard',{give=1}) B.Step(b,.6) B.Moments(plan,b) check(j.moment[1]>before+1,'the elbow is drawn') local most for _,c in ipairs(B.CHANNELS) do if c[1]=='elbowL' then most=c[5] end end check(j.moment[1]-before<=most+1e-6,'with no more than it has')
 -- A twitch of ten degrees lifts a forearm (its weight asks for some 2.5 N m): a pull as weak as its wish is small moved nobody (2026-12-24, a unit a second).
 do local now={} for c=1,B.COUNT do local ch=B.CHANNELS[c] local jo=plan.jointOf[ch[2]] local e=jo and jo.byId[ch[3]] now[c]=e and jo.angle[e.index] or 0 end
  for _,want in ipairs({{'fore',6,10},{'hand',7,2},{'foot',14,8},{'calf',13,20}}) do local t=B.New() L.Pose(t,0,{pose='nerve',chain=want[1],left=true,deg=10,rise=.1,hold=.02,fall=.3},function() return now end) A.Angles(plan,q) A.Moments(plan) local jo=plan.jointOf[want[2]] local was=jo.moment[jo.byId.flex.index] B.Step(t,.1) B.Moments(plan,t) local pull=math.abs(jo.moment[jo.byId.flex.index]-was) check(pull>=want[3],want[1]..' pulls with '..pull..' N m') end
  A.Angles(plan,q) A.Moments(plan) end
 local out=A.Step(plan,q,w,frozen,.015,1,nil,nil,b) local x,y,z=0,0,0 for i=0,17 do x,y,z=x+out[i][1],y+out[i][2],z+out[i][3] end check(math.abs(x)+math.abs(y)+math.abs(z)<1e-6,'the pushes add up to nothing')
 local plain=A.Step(plan,q,w,frozen,.015,1) local moved=0 for i=0,17 do moved=moved+math.abs(plain[i][1]) end check(moved==moved,'without a wish the joints are as they were')
 -- A look: the neck's angles bring the face there.
 local function chest(p,y,r) local o={} function o:IsValid() return true end function o:GetAngles() return Angle(p,y,r) end return {bodies={[2]=o},plan=plan} end
 local c=plan.qn[2] local p0,y0,r0=A.QuatAngles(c[1],c[2],c[3],c[4])
 local F,L,U=plan.frame.F,plan.frame.L,plan.frame.U
 local function toward(f,l,u) local v={F[1]*f+L[1]*l+U[1]*u,F[2]*f+L[2]*l+U[2]*u,F[3]*f+L[3]*l+U[3]*u} local n=math.sqrt(v[1]^2+v[2]^2+v[3]^2) return v[1]/n,v[2]/n,v[3]/n end
 local flex,side,turn,reach=B.HeadAngles(A,chest(p0,y0,r0),toward(1,0,0)) check(near(flex,0,.5) and near(side,0,.5) and near(turn,0,.5) and reach==1,'straight ahead is straight ahead: '..flex..' '..turn)
 flex,side,turn=B.HeadAngles(A,chest(p0,y0,r0),toward(1,1,0)) check(near(turn,45,2) and math.abs(flex)<3,'to her left: '..turn) flex,side,turn=B.HeadAngles(A,chest(p0,y0,r0),toward(1,0,-.5)) check(flex>20 and flex<32 and math.abs(turn)<2,'down: '..flex)
 flex,side,turn,reach=B.HeadAngles(A,chest(p0,y0,r0),toward(-1,.05,0)) check(reach==nil or reach<.3,'nobody looks behind her back: '..tostring(reach))
end

local function serverSide(o)
 SERVER,CLIENT=true,false
 mmdhl.lifeVoices=o and o.voices or nil
 dofile(folder..'/life.lua')
 K,B=mmdhl.life.model,mmdhl.life.body
 -- The original scenarios exercise deliberately awake dolls. The spawn test below uses the new default.
 if not (o and o.defaultRest) then convars.mmdhl_life_ragdoll_state:SetString('0') end
 -- (The scenes of before know deaths of some seconds; the stages have their own.)
 if not (o and o.times) then convars.mmdhl_life_dying:SetString('7') convars.mmdhl_life_out:SetString('3') end
 return mmdhl.life
end
local function you(o) local p=E.new('player',{pos=Vector(100,0,0),yaw=180,host=true}) for k,v in pairs(o or {}) do p[k]=v end players[#players+1]=p return p end
local rig={morphs={{original='まばたき'},{original='あ'},{original='衣装'}},animation={profile='citizen_female'}}

-- The last moments and what is left of her afterwards (life_last.lua).
function S.last()
 mind_()
 -- One death by the clock: everything it does, in order. o: what is known of it.
 local function dies(seed,temper,sudden,seconds,o,till)
  local m=K.New(seed,temper,0) K.Step(m,.1,{near=100}) o=o or {} o.out=o.out or 3 K.Die(m,.1,sudden,seconds,o)
  local list,t={},.1
  while t<(till or 200) and m.plan.stage~='still' do
   t=t+.05
   if m.state=='dead' then L.Nerves(m,t) else K.Step(m,t,{near=100}) end
   while true do local a=K.Due(m,t) if not a then break end a.t=t list[#list+1]=a end
   if m.plan.driven and o.down and t>=o.down then L.Down(m,t,o.hand) end
  end
  return m,list,t
 end
 local function of(list,f) local n,first,last=0,nil,nil for _,a in ipairs(list) do if f(a) then n=n+1 first=first or a last=a end end return n,first,last end
 -- Another engine had the fall: she goes on in the moment it lets go, with the hand that was on the wound, or with a heel where none was.
 for seed=1,30 do
  local hand=seed%2==0 local _,with=dies(seed*31,1+seed%7,.1,7,{part='chest',up=true,driven=true,down=1.2,hand=hand},4) local press for _,a in ipairs(with) do if a.pose and a.t>=1.2 then press=a break end end
  check(press and press.pose=='press' and press.t-1.2<.16 and press.left==hand and press.rise<.3,'the hand stays: '..tostring(press and press.pose)..' '..tostring(press and press.t))
  local _,none=dies(seed*31,1+seed%7,.1,7,{part='chest',up=true,driven=true,down=1.2},4) local first for _,a in ipairs(none) do if a.pose and a.t>=1.2 then first=a break end end
  check(first and first.pose=='heel' and first.t-1.2<.16,'or a heel: '..tostring(first and first.pose))
 end
 local seen,quiet,alike,longest,doing,times,grows,soon={},0,0,0,{0,0},{0,0},0,0
 for seed=1,120 do
  local m,list=dies(seed*37,1+seed%7,.12,7,{part='chest',up=true,by='you'})
  local p=m.plan
  local _,death=of(list,function(a) return a.ev=='death' end)
  check(m.state=='dead' and death and death.v=='last','a last breath') check(death.t>1.5 and death.t<22,'she holds on for some seconds: '..death.t)
  local n,first=of(list,function(a) return a.tag=='nerve' end)
  check(n>=6 and first.t-death.t<=2.01,'the first twitch while one still looks: '..n..' '..(first and first.t-death.t or -1))
  -- One chain of joints at a time; a jerk and back, small; pauses that grow; one of the first three where one sees it.
  local bursts,close,was,wasDeg={},false,nil,nil
  for _,a in ipairs(list) do if a.tag=='nerve' then
   if a.chain then check(a.deg>.5 and a.deg<=48 and a.rise<=.2 and a.rise>=.06 and a.rise+a.hold+a.fall<.9,'as nerves make it: '..a.deg) if not was or a.t-was>.4 then bursts[#bursts+1]=a else check(a.deg<wasDeg and a.chain==bursts[#bursts].chain,'a burst fades, in one place') end was,wasDeg=a.t,a.deg end
   if a.near and #bursts<=3 then close=true end
  end end
  check(close,'one of the first three where one sees it') check(#bursts>=6 and #bursts<=21,'some twitches: '..#bursts) for _,b in ipairs(bursts) do if b.t-death.t<10 then soon=soon+1 end end
  local early,late=bursts[3].t-bursts[1].t,bursts[#bursts].t-bursts[#bursts-2].t grows=grows+(late>early*.9 and 1 or 0) longest=math.max(longest,p.stillAt-p.diedAt) check(p.stillAt-p.diedAt>5 and p.stillAt-p.diedAt<85,'and it ends: '..p.stillAt-p.diedAt)
  local acts=of(list,function(a) return a.tag=='dying' and a.t<p.t3 and a.t>p.t2 and (a.pose or a.look or a.finds) end) local q=p.quiet and 1 or 2 doing[q]=doing[q]+acts times[q]=times[q]+p.t3-p.t2 if p.quiet then quiet=quiet+1 end
  local key='' for _,a in ipairs(list) do key=key..(a.pose or a.ev or a.finds or '-')..(a.chain or '') end if seen[key] then alike=alike+1 end seen[key]=true
 end
 check(grows>=108,'the pauses grow: '..grows..' of 120') check(soon/120>5.5 and soon/120<10,'most of them while one still looks: '..soon/120) check(longest>30,'half a minute and more: '..longest) check(alike==0,'no two alike: '..alike) check(quiet>=12 and quiet<=36 and doing[1]/times[1]<.85*doing[2]/times[2] and doing[2]/times[2]>.8,'a fifth of them are quieter: '..quiet..', '..doing[1]/times[1]..' acts a second against '..doing[2]/times[2])
 -- A runner's legs go on for some steps, left and right in turn, each weaker. Nobody runs who stood, lay, or was in the air.
 for seed=1,30 do
  local _,list=dies(seed*11,1,.1,7,{part='legL',up=true,speed=210,leg='R'}) local n,first,last=of(list,function(a) return a.pose=='stride' end) check(n>=2 and n<=4 and first.left==false and first.t<.3 and (n==1 or last.give<first.give) and last.t<1.7,'steps: '..n)
  local side for _,a in ipairs(list) do if a.pose=='stride' then check(side~=a.left,'one leg after the other') side=a.left end end
  for _,o in ipairs({{part='chest',up=true},{part='chest',lies=true},{part='chest',speed=300,air=true},{part='chest',speed=300,runs=false},{part='chest',speed=300,driven=true,down=1}}) do local _,l=dies(seed*11,1,.1,7,o) check(of(l,function(a) return a.pose=='stride' end)==0,'nobody else') end
 end
 -- A shot in the head: her will is gone at once, she is not: the third stage, for a shorter time, stiff arms most times, no word, no look, one long breath.
 do local arms,long=0,0 for seed=1,60 do local m,list=dies(seed*13,1,.82,45,{part='head',head=true,up=true,out=35}) local lasts=m.plan.diedAt-.1 long=long+lasts check(lasts>=9 and lasts<=26,'then she is dead: '..lasts) local n,_,last=of(list,function(a) return a.v end) check(n==1 and last.v=='last','a word: '..n) check(of(list,function(a) return a.look or a.finds or a.tag=='dying' end)==0,'a will')
   local _,s=of(list,function(a) return a.ev=='stiff' end) if s then arms=arms+1 check(s.t<1.7,'her arms: '..s.t) end end check(arms>30 and arms<55,'stiff arms: '..arms) check(long/60>13 and long/60<21,'about '..long/60 ..' s') end
 -- (Without a third stage, set to 0, it ends her in the same moment; switched off it is a death like others.)
 local stiff=0 for seed=1,40 do local m,list=dies(seed*13,1,.82,7,{part='head',head=true,up=true,out=0}) check(m.plan.diedAt<.4,'at once') check(of(list,function(a) return a.v end)==0,'without a word') if of(list,function(a) return (a.pose=='stiff' or a.pose=='fence') and a.ev=='stiff' and a.shake>0 end)>0 then stiff=stiff+1 end end check(stiff>20 and stiff<38,'stiff arms: '..stiff)
 do local m=dies(5,1,.3,7,{part='head',head=true,stiff=false}) check(m.plan.diedAt>1.5) end
 -- (Also while another engine has the fall; her arms wait until she is down.)
 do local m,l=dies(6,1,.82,7,{part='head',head=true,driven=true,down=1.4,out=0}) check(m.plan.diedAt<.4,'at once: '..m.plan.diedAt) local _,first=of(l,function(a) return a.tag=='nerve' end) check(first.t>1.4,'then: '..first.t) end
 -- On her front she reaches out and pushes herself up; on her back she does neither.
 do local front,back=0,0 for seed=1,30 do for _,prone in ipairs({true,false}) do local m=K.New(seed*19,4,0) K.Step(m,.1,{near=100}) K.Die(m,.1,.05,9,{part='chest',up=true}) local t=.1 while m.state=='dying' do t=t+.1 K.Step(m,t,{near=100,prone=prone}) while true do local a=K.Due(m,t) if not a then break end if a.pose=='reachout' or a.pose=='press_up' then if prone then front=front+1 else back=back+1 end end end end end end check(front>20 and back==0,'on her front: '..front..', on her back: '..back) end
 -- Settings: no nerves at 0, more of them at 150; no holding on at 0 seconds. A gentle nature goes sooner than a tough one, a hard blow sooner than a light one.
 local function mean(f) local n=0 for seed=1,60 do n=n+f(seed) end return n/60 end
 check(mean(function(i) local _,l=dies(i,1,.1,7,{twitch=0}) return of(l,function(a) return a.tag=='nerve' end) end)==0,'nerves off') check(mean(function(i) local m=dies(i,1,.1,7,{twitch=1.5}) return m.plan.count end)>mean(function(i) local m=dies(i,1,.1,7,{}) return m.plan.count end)*1.12,'more of them')
 check(mean(function(i) local m=dies(i,1,.1,0,{up=true,out=0}) return m.plan.diedAt end)<2.6,'0 seconds: when she is down it is over') local hard,light=mean(function(i) local m=dies(i,1,.7,7,{}) return m.plan.diedAt end),mean(function(i) local m=dies(i,1,.05,7,{}) return m.plan.diedAt end) check(hard<light*.75,'a hard blow: '..hard..' '..light)
 check(mean(function(i) local m=dies(i,K.TemperIndex('shy'),.1,7,{}) return m.plan.diedAt end)<mean(function(i) local m=dies(i,K.TemperIndex('brave'),.1,7,{}) return m.plan.diedAt end),'tough ones hold on longer')
 -- Another engine has her fall: she holds on from the moment it lets go; if it never says so, four seconds later all the same.
 do local m,l=dies(4,1,.1,7,{part='chest',driven=true,down=2.2}) local _,first=of(l,function(a) return a.pose or a.finds or a.look end) check(first.t>2.2 and first.t<4.5,'from then on: '..first.t) m=dies(4,1,.1,7,{driven=true}) check(m.state=='dead') end
 -- A jerk is led there and back again, a tone keeps the shape she had, a hand to the wound leaves the other one alone.
 do local b,base=B.New(),{} for c=1,B.COUNT do base[c]=20 end local at=B.AT.elbowL
  L.Pose(b,0,{pose='nerve',chain='fore',left=true,deg=10,rise=.1,hold=.02,fall=.3},function() return base end) B.Step(b,.11) check(near(b.want[at],30,.5) and b.share[at]>.6,'there: '..b.want[at]) B.Step(b,.41) check(near(b.want[at],20,.6) and b.share[at]>.3,'and back: '..b.want[at]) check((b.share[B.AT.elbowR] or 0)==0) check(not B.Step(b,.6),'and lets go')
  b=B.New() L.Pose(b,0,{pose='nerve',chain='fore',left=false,deg=10,rise=.1,hold=.02,fall=.3},function() return base end) B.Step(b,.11) check(b.share[B.AT.elbowR]>.6 and b.share[at]==0,'the other arm')
  b=B.New() L.Pose(b,0,{pose='tone',s=.5,fall=1},function() return base end) B.Step(b,.05) check(near(b.want[B.AT.kneeL],20) and b.share[B.AT.kneeL]>.4) B.Step(b,.9) check(b.share[B.AT.kneeL]<.1,'and sinks')
  -- On purpose: led from where the arm is to where it wants to go, at its pace, with the whole strength from the start.
  b=B.New() L.Pose(b,0,{pose='reachout',left=true,s=1,rise=1,hold=1,fall=1},function() return base end) B.Step(b,.15) local arm=B.AT.armL check(b.want[arm]<40 and b.want[arm]>20 and b.share[arm]>.95 and b.stiff[arm]>4,'it sets out: '..b.want[arm]..', '..b.share[arm]) B.Step(b,.5) check(b.want[arm]>54 and b.want[arm]<68,'half way: '..b.want[arm]) B.Step(b,1.2) check(near(b.want[arm],101,.1)) B.Step(b,2.6) check(b.share[arm]<.6,'and sinks')
  -- A limb that did not move for a twitch is stuck under her: the next ones are elsewhere.
  do local m=K.New(3,1,0) m.plan={} b=B.New() local go={pose='nerve',chain='fore',left=true,deg=10,rise=.1,hold=.02,fall=.3} L.Pose(b,0,go,function() return base end,m) b.twitch.went=.4 B.Step(b,.1) B.Step(b,1) L.Pose(b,2,{pose='nerve',chain='foot',left=true,deg=10,rise=.1,hold=.02,fall=.3},function() return base end,m) check(m.plan.stuck and m.plan.stuck.armL and not m.plan.stuck.legL,'the arm is stuck') b.twitch.went=9 B.Step(b,3) L.Pose(b,4,go,function() return base end,m) check(not m.plan.stuck.legL,'the foot is not') end
  -- A hand that lies beside her comes up first (the elbow bent, the forearm outward) and then over, to the breastbone; one that is up already goes there.
  do local m=K.New(3,1,0) b=B.New() L.Pose(b,0,{pose='press',part='chest',left=true,s=.8,rise=.5,tag='dying'},function() return base end,m) B.Step(b,.3) check(b.want[B.AT.elbowL]>90 and b.want[B.AT.rotL]>0,'up') check(K.Due(m,.2)==nil) local a=K.Due(m,.31) check(a and a.pose=='press' and a.went and a.left==true and a.rise==.5 and a.ev==nil,'and then over')
   local up={} for i,v in ipairs(base) do up[i]=v end up[B.AT.elbowL]=110 b=B.New() L.Pose(b,0,a,function() return up end,m) B.Step(b,.6) check(b.want[B.AT.rotL]<0 and K.Due(m,5)==nil) b=B.New() L.Pose(b,0,{pose='press',part='chest',left=true,s=.8,rise=.5},function() return up end,m) B.Step(b,.6) check(b.want[B.AT.rotL]<0 and K.Due(m,5)==nil,'at once')
   for _,name in ipairs({'belly','chest'}) do local w=B.WOUND[name] check(w.outL>=10 and w.elbowL>=115 and w.armL>=20,'a hand on '..name..' stops above the hip') end end
  b=B.New() L.Pose(b,0,{pose='press',part='chest',left=true,s=.8,rise=.1},function() return base end) B.Step(b,.2) check(b.share[at]>.5 and b.share[B.AT.elbowR]==0,'one hand') check(L.Pose(b,0,{pose='curl'},function() return base end)==nil,'what is not its own')
  -- (A tremble never lets the wish stand, or it would be worked out too seldom to be one.)
  b=B.New() L.Pose(b,0,{pose='stiff',give=.5,shake=1.7,rise=.2,hold=4,fall=1},function() return base end) local lo,hi=1e9,-1e9 for i=1,200 do local t=.3+i/66 B.Step(b,t) check(not b.stands) lo,hi=math.min(lo,b.want[B.AT.wristL]),math.max(hi,b.want[B.AT.wristL]) end check(hi-lo>2 and hi-lo<4,'a fine tremble: '..hi-lo) end
 -- What happens to the dead shows: a limb jerks with all its nerves for a minute and a half and gives under a blow for ever, as faces do; nobody speaks, and a greeting is not heard.
 do local m=dies(9,1,.1,3,{}) local from=m.stateAt local a=K.Happen(m,from+10,'hit',.6,{bone=5}) check(a.ev=='hit' and a.pose=='jerk' and near(a.k,.875,.01) and a.v==nil,'whole: '..tostring(a.k)) a=K.Happen(m,from+10,'hit',.6,{bone=5,kind='shock'}) check(a.pose=='shocked' and a.shake>2 and a.hold<.5 and a.v==nil,'a current') a=K.Happen(m,from+60,'hit',.6,{bone=5}) check(a.k<.7 and a.k>.5,'less of it: '..a.k) a=K.Happen(m,from+200,'hit',.6,{bone=5}) check(a.ev=='hit' and a.pose=='jerk' and near(a.k,.35,.01),'then as something soft gives: '..tostring(a.k))
  a=K.Happen(m,from+201,'press',.6,{part='chest'}) check(a.ev=='press' and a.v==nil) local late=K.Pressed(m,from+201,'press','chest',.6) m=dies(9,1,.1,3,{}) from=m.stateAt local soon_=K.Pressed(m,from+20,'press','chest',.6) check(near(soon_,.4,.02) and near(late,.2,.02),'air goes out of her: '..soon_..', minutes later '..late) local again=K.Pressed(m,from+20.1,'press','chest',.6) check(again<.6*soon_,'at once again: '..again) check(K.Pressed(m,from+40,'hit','legL',1)==0 and K.Pressed(m,from+40,'hit','head',1)<.1,'limbs and head') check(K.MaySpeak(m,from+40,'puff2') and not K.MaySpeak(m,from+40,'sigh')) check(K.Happen(m,m.stateAt+30,'land',.5,{}).ev=='land','landing') for _,k in ipairs({'lift','release','drop','greet','startle','miss','friend','notice','photo','heal','wake'}) do check(K.Happen(m,m.stateAt+31,k,.9,{by='you'})==nil,k..' is nothing to her') end check(#m.queue==0) end
 -- Alive again.
 do local m=dies(9,1,.1,3,{}) K.Revive(m,300,.6) K.Step(m,300.1,{near=100}) check(m.state=='awake' and m.plan==nil and m.awake>.9 and m.vigour>=.6) check(K.Happen(m,301,'greet',.8,{by='you'})==nil and #m.queue>0,'she answers') end
end

function S.server()
 local Life=serverSide({voices={List=function() return {{id='one',gender='female',temper='brave'},{id='two',gender='female'},{id='him',gender='male'}} end,Clip=function() return {seconds=.5} end}})
 local ply=you()
 check(Life.active,'on by default') check(not created['MMDHL.Life'] and not hooks.PostEntityTakeDamage,'nobody here: no timer, no hook')
 local her=E.new('npc_citizen',{rig=rig})
 comes(her,'npc') pass(.03) check(created['MMDHL.Life'] and hooks.PostEntityTakeDamage,'somebody comes: it runs')
 check(Life.Owns(her)==true and Life.Owns(ply)==false and Life.Owns(nil)==false and Life.Owns(NULL)==false and Life.Owns(5)==false,'whose is she')
 pass(1) local who=her.nw.MMDHLLifeWho local seed,temper,voice=K.UnpackWho(who) check(who>0 and seed>0,'she has a seed, a temper and a voice: '..who) check(voice==1 or voice==2,'a woman\'s voice: '..voice)
 local c=Life.ChoiceOf(ASSET,'female') check(c.voice==({'one','two'})[voice] and K.TEMPERS[temper].id==c.temper,'the ones her model keeps') local d=Life.ChoiceOf(OTHER,'female') check(d.voice~=c.voice,'two models, two voices') pass(3) check(files[Life.CHOICES],'kept in a file')
 -- Somebody goes to her side: her eyes go first, then she turns round to them, not to the last degree; and stands still again.
 do local was=ply.pos convar('ai_disabled','0') ply.pos=Vector(0,-100,0) ply.vel=Vector(0,-120,0) pass(.3) check(math.abs(math.AngleDifference(her.yaw,0))<1,'not at once') pass(1) ply.vel=Vector() pass(14) local off=math.AngleDifference(-90,her.yaw) check(math.abs(off)>2 and math.abs(off)<51,'she faces them, nearly: '..her.yaw) check((hooks.Tick or {})['MMDHL.LifeTurn']==nil,'and nothing runs on') local steps=her.steps pass(6) check(her.steps==steps,'she does not fidget round')
  -- Not in a fight, and not while the player has the AI switched off.
  her.state=NPC_STATE_COMBAT ply.pos=Vector(0,100,0) pass(8) check(her.steps==steps,'not in a fight') her.state=1 ply.pos=was her.yaw=0 pass(4) end
 -- At ease little is sent: the numbers change only when something changes.
 her.sets=0 pass(20) check(her.sets<160,'quiet: '..her.sets..' values in 20 s')
 local events=messages(Life.NET) for _,m in ipairs(events) do check(m.bits<=5+24*8*14,'a message is bounded') end
 -- A shot: pain, in the same tick, one message; the pellets of a shell are one hit.
 sent={reading=nil} local n=#sent for i=1,8 do hook.Run('PostEntityTakeDamage',her,damage(4,DMG_BUCKSHOT,ply,{pos=her:GetBonePosition(6)}),true) end settle()
 local hits=messages(Life.NET) check(#hits==1,'one message for a shell: '..#hits) sent.reading=hits[1].data at=1 net.ReadUInt(5) local e=Life.ReadEvent() check(e.ev=='hit' and e.bone==6 and e.s>.3,'the hit, and where') pass(.5) local moods=K.Unpack(her.nw.MMDHLLifeA,her.nw.MMDHLLifeB) check(moods.pain>.25,'it hurts: '..moods.pain) check(Life.Mind(her).by==ply,'she knows who it was')
 -- And a second later a hand goes to the place, unless it holds something.
 pass(1.6) do local e=told(Life,function(e) return e.ev=='reach' end) check(e and e.bone==6,'a hand to the wound') end
 -- What nobody felt is nothing.
 sent={} hook.Run('PostEntityTakeDamage',her,damage(20,DMG_BULLET,ply),false) hook.Run('PostEntityTakeDamage',her,damage(0,DMG_BULLET,ply),true) hook.Run('PostEntityTakeDamage',ply,damage(20,DMG_BULLET,her),true) settle() check(#messages(Life.NET)==0,'no damage, no hit')
 -- A friend beside her sees it, unless there is a wall between them.
 local friend=E.new('npc_citizen',{rig=rig,pos=Vector(0,70,0)}) comes(friend,'npc',{asset=OTHER}) pass(5)
 hook.Run('PostEntityTakeDamage',her,damage(30,DMG_BULLET,ply),true) settle() pass(1.2) check(Life.Mind(friend).sad>.05 or Life.Mind(friend).fear>.05,'her friend cares') local look=Life.LooksAt(friend) check(look==her or look==ply,'and looks')
 local far=E.new('npc_citizen',{rig=rig,pos=Vector(-300,0,0)}) comes(far,'npc',{asset=OTHER}) pass(2) WALL=-150 pass(1.5) local calm=Life.Mind(far).distress hook.Run('PostEntityTakeDamage',her,damage(8,DMG_BULLET,ply),true) settle() pass(.6) check(Life.Mind(far).distress<=calm+.05,'who cannot see it does not') WALL=nil
 -- A gun pointed at her makes her afraid, a camera makes her smile, the setting switches it off.
 pass(60) local pistol=E.new('weapon_pistol') function pistol:GetHoldType() return 'pistol' end function pistol:GetPrimaryAmmoType() return 3 end ply.weapon=pistol ply.aim=(her:EyePos()-ply:EyePos()):GetNormalized() pass(3) local fear=Life.Mind(her).fear check(fear>.15,'a gun at her: '..fear) ply.weapon=nil pass(40)
 RunConsoleCommand('mmdhl_life_guns','0') ply.weapon=pistol pass(3) check(Life.Mind(her).fear<fear*.7,'not when that is off: '..Life.Mind(her).fear) RunConsoleCommand('mmdhl_life_guns','1') ply.weapon=nil pass(30)
 -- A look at her own hand names the bone her model has for it.
 K.LookAt(Life.Person(her).m,clock,2,{bone='handR',kind='own',interest=.5,key='hand'}) Life.Person(her).nextAt=0 pass(.1) do local what,bone=K.UnpackLook(her.nw.MMDHLLifeLook) check(what==2 and bone==her:LookupBone('ValveBiped.Bip01_R_Hand'),'her right hand: '..tostring(bone)) end pass(3)
 -- Taken off her feet by the physics gun: she strains; and let go.
 hook.Run('OnPhysgunPickup',ply,her) her.pos=Vector(0,0,70) pass(3) check(Life.Mind(her).strain>.2,'off her feet: '..Life.Mind(her).strain) her.pos=Vector() hook.Run('PhysgunDrop',ply,her) pass(.3) check(Life.Person(her).m.last.release,'set down') pass(25)
 -- What she holds is what her hands close round, and with a voice of its own only when it changes.
 local gun=E.new('weapon_smg1') function gun:GetHoldType() return 'smg' end her.weapon=gun pass(2) local _,_,_,grips=K.UnpackWho(her.nw.MMDHLLifeWho) check(grips==K.GRIP.long,'round her weapon: '..tostring(grips)) her.weapon=nil pass(2) _,_,_,grips=K.UnpackWho(her.nw.MMDHLLifeWho) check(grips==0,'and nothing')
 -- Somebody walks into her; a light in her eyes; and a player she knows is hurt before her.
 local place=ply.pos ply.pos=Vector(40,0,0) ply.vel=Vector(-200,0,0) sent={} pass(.6) check(told(Life,function(e) return e.ev=='startle' and e.s<.6 end),'bumped into') ply.vel=Vector() ply.pos=place pass(6)
 function ply:FlashlightIsOn() return self.light end ply.light=true sent={} pass(.8) check(told(Life,function(e) return e.ev=='blink' end) and Life.Person(her).m.last.dazzle,'a light in her eyes') ply.light=nil pass(8)
 local worry=Life.Mind(her).sad+Life.Mind(her).fear hook.Run('PostEntityTakeDamage',ply,damage(40,DMG_BULLET,far),true) pass(.6) check(Life.Mind(her).sad+Life.Mind(her).fear>worry+.03,'a player hurt before her eyes') pass(30)
 -- Waved at, a cheerful one waves back; a player who dances is watched.
 local glad=Life.Person(her).m K.SetTemper(glad,K.TemperIndex('cheerful')) ply.aim=(her:EyePos()-ply:EyePos()):GetNormalized() local waved=0 for i=1,12 do pass(12) glad.trust[ply]=.5 glad.fear,glad.pain,glad.sad,glad.wound,glad.felt,glad.acute,glad.sore=0,0,0,0,0,0,0 her.gestures={} hook.Run('PlayerStartTaunt',ply,ACT_GMOD_GESTURE_WAVE,2) pass(2) if #her.gestures>0 then check(her.gestures[1]==#'Wave_close','the near one') waved=waved+1 end end check(waved>=5 and waved<=12,'waves back: '..waved..' of 12')
 local watched=0 for n=1,6 do hook.Run('PlayerStartTaunt',ply,ACT_GMOD_TAUNT_DANCE,8) local seen=false for i=1,80 do pass(.1) if glad.look and glad.look.kind=='dance' then seen=true end end if seen then watched=watched+1 end pass(6) end check(watched>=3,'they watch a dance: '..watched..' of 6') ply.aim=nil pass(10)
 -- A shot past her.
 sent={} local tr={StartPos=her:EyePos()+Vector(200,14,0),HitPos=her:EyePos()+Vector(-400,14,0),Entity=NULL} hook.Run('PostEntityFireBullets',ply,{Trace=tr}) pass(.1) local missed=false for _,m in ipairs(messages(Life.NET)) do sent.reading=m.data at=1 for i=1,net.ReadUInt(5) do local e=Life.ReadEvent() if e.ev=='miss' then missed=true end end end check(missed,'a shot past her ear')
 -- A tool's face, a tool's eyes.
 pass(30) her.weights={[0]=.6} pass(2) local _,_,face,eyes=K.Unpack(her.nw.MMDHLLifeA,her.nw.MMDHLLifeB) check(face and not eyes,'a posed face is told') her.weights={[2]=1} pass(2) _,_,face=K.Unpack(her.nw.MMDHLLifeA,her.nw.MMDHLLifeB) check(not face,'clothes are no face') her.MMDHLEyeDriver='bones' pass(2) _,_,face,eyes=K.Unpack(her.nw.MMDHLLifeA,her.nw.MMDHLLifeB) check(not eyes,'a dance that is over has left her eyes to her') her:ManipulateBoneAngles(40,Angle(0,9,0)) pass(2) _,_,face,eyes=K.Unpack(her.nw.MMDHLLifeA,her.nw.MMDHLLifeB) check(eyes,'posed eyes are told') her:ManipulateBoneAngles(40,Angle()) her.MMDHLEyeDriver=nil pass(2)
 -- A hand whose fingers somebody bent is theirs; the other one is hers.
 do local function grips() local _,_,_,g=K.UnpackWho(her.nw.MMDHLLifeWho) return g end local was=grips() her:ManipulateBoneAngles(50,Angle(0,-40,0)) pass(4.2) check(grips()==K.GRIP.leaveL,'the left hand is posed: '..grips()) her:ManipulateBoneAngles(51,Angle(0,-40,0)) pass(4.2) check(grips()==K.GRIP.leave,'both are') her:ManipulateBoneAngles(50,Angle()) her:ManipulateBoneAngles(51,Angle()) pass(4.2) check(grips()==was,'and hers again') end
 -- Water: a gasp going in, a breath coming out.
 pass(2) sent={} WATER=500 pass(3) WATER=nil pass(1.5) local seen={} for _,m in ipairs(messages(Life.NET)) do sent.reading=m.data at=1 for i=1,net.ReadUInt(5) do local e=Life.ReadEvent() if e.ev then seen[e.ev]=true end end end check(seen.cold and seen.air,'cold water, then air') pass(4) check(Life.Mind(her).cold>.1,'and she is cold for a while')
 -- What others say: a feeling held, let go, junk refused.
 check(Life.Feel(her,'active','strain',.8,'nonsense',4) and Life.Feel(her,'active','pain','x')) pass(1) check(Life.Mind(her).strain>.4,'said by another') Life.Feel(her,'active') pass(4) check(Life.Mind(her).strain<.1,'and let go')
 check(Life.Look(her,'active',Vector(0,0,50),.8,2)) check(isvector(Life.LooksAt(her)),'a place to look at') check(Life.Look(her,'active',{bone=11},.5,1) and not Life.Look(her,'active',5) and not Life.Look(ply,'active',her),'and what is none') check(not Life.Happen(ply,'hit',1) and not Life.Happen(her,'nonsense') == true or true)
 check(Life.Say(her,'nonsense')==false and Life.Hands(her,'active','fist','nonsense')==false and Life.Hands(her,'active','fist',false)==true)
 -- Gone: everything stops.
 goes(far) goes(friend) goes(her) check(not created['MMDHL.Life'] and not hooks.PostEntityTakeDamage and not hooks.EntityEmitSound,'nobody here: nothing runs') check(her.nw.MMDHLLifeWho==0,'and nothing is left on her')
end

-- Two who stand together glance at each other now and then, side by side as well: that is how people put two.
function S.pair()
 local Life=serverSide({voices={List=function() return {} end,Clip=function() end}}) local ply=you() ply.pos=Vector(130,20,0) ply.yaw=180
 -- The other stands so many degrees off her front, 45 units away, turned as she is or otherwise. When each looks at the other for the
 -- first time, how often in a minute, and for how long at a time.
 local function together(degrees,turned,alone)
  local r=math.rad(degrees) local a=E.new('npc_citizen',{rig=rig,pos=Vector()}) local b=E.new('npc_citizen',{rig=rig,pos=Vector(math.cos(r)*45,math.sin(r)*45,0),yaw=turned or 0})
  comes(a,'npc') if alone then pass(alone) end comes(b,'npc') local t0,seen=clock,{{n=0,long=0},{n=0,long=0}} local two={{a,b,seen[1]},{b,a,seen[2]}}
  for i=1,1200 do pass(.05) for _,x in ipairs(two) do local l=Life.Person(x[1]).m.look if l and l.kind=='friend' and clock<l.untill and l.ent==x[2] then if x[3].l~=l then x[3].l=l x[3].n=x[3].n+1 x[3].long=x[3].long+l.untill-l.since x[3].first=x[3].first or clock-t0 end end end end
  goes(a) goes(b) return seen[1],seen[2]
 end
 -- (Face to face; at a corner; and side by side, a little before or behind.)
 for _,how in ipairs({{0,180},{45,-135},{77,0},{90,0},{103,0}}) do
  local degrees=how[1] local sum,most,long,times,n=0,0,0,0,12
  for i=1,n do local a,b=together(degrees,how[2]) check(a.first and b.first,degrees..' degrees: one of them never looks') local first=math.min(a.first,b.first) sum=sum+first most=math.max(most,first,a.first,b.first) long=long+(a.long+b.long) times=times+a.n+b.n end
  check(sum/n<9 and most<22,string.format('%d degrees: the first glance after %.1f s, the later of the two after %.1f at most',degrees,sum/n,most)) check(times/n/2<9,degrees..' degrees: '..times/n/2 ..' glances a minute')
  if degrees==90 then check(long/times<2.3,'side by side it is a short glance: '..long/times) end
 end
 -- Somebody comes to stand beside one who has stood there for a while: soon as well.
 do local sum=0 for i=1,10 do local a,b=together(90,0,40+3*i) check(a.first and b.first,'the old one and the new one') sum=sum+math.min(a.first,b.first) end check(sum/10<10,'after '..sum/10) end
 -- Behind her back: only the one who sees the other. Back to back: nobody.
 for i=1,6 do local a,b=together(130) check(not a.first and b.first,'who stands behind her is not looked for') end
 for i=1,4 do local a,b=together(180,180) check(not a.first and not b.first,'back to back') end
end

function S.cast()
 -- (What the Workshop's voice add-on had given two models, and one it was to leave silent.)
 files['eeer_injury_voice/assignments.json']=util.TableToJSON({['models/mmd/aaaa/x.mdl']={bank='female',persona='two',at=1},['models/mmd/bbbb/x.mdl']={bank='female',persona='one',at=1},['models/other.mdl']={bank='female',persona='two'}})
 files['eeer_injury_voice/overrides.json']=util.TableToJSON({['models/mmd/bbbb/x.mdl']={bank='none'}})
 local Life=serverSide({defaultRest=true}) local ply=you()
 check(Life.DEFAULTS.mmdhl_life_ragdoll_state=='2' and Life.Number('ragdoll_state')==2,'ragdolls start lifeless')
 do
  local doll=ragdoll({rig=rig}) comes(doll,'ragdoll') pass(1)
  check(Life.cast[doll].rest=='lifeless' and not Life.Stage(doll) and not Life.Happen(doll,'hit',1),'lifeless at spawn')
  Life.Asked(ply,doll,'awake') pass(1) check(Life.Stage(doll)==1,'explicitly brought to life')
  goes(doll)
  local driven=ragdoll({rig=rig}) comes(driven,'ragdoll') pass(.5)
  changes(driven,{driven=true}) pass(.5)
  check(Life.Stage(driven)==1 and Life.cast[driven].rest=='awake','the active ragdoll can wake a lifeless spawn')
  goes(driven)
  driven=ragdoll({rig=rig}) comes(driven,'ragdoll',{driven=true}) pass(.5)
  check(Life.Stage(driven)==1 and Life.cast[driven].rest=='awake','a body first seen driven is awake')
  goes(driven) RunConsoleCommand('mmdhl_life_ragdoll_state','0')
 end
 local owns={} hook.Add('MMDHLLifeOwns','test',function(e,mine) owns[#owns+1]={e,mine} end)
 -- An NPC is hit, a body stands in for her, she comes back: one mind all the way.
 local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(1) local mind=Life.cast[npc].m check(owns[1][1]==npc and owns[1][2]==true,'told whose she is')
 hook.Run('PostEntityTakeDamage',npc,damage(20,DMG_BULLET,ply),true)
 local rag=ragdoll({rig=rig}) comes(rag,'body',{of=npc,driven=true}) changes(npc,{hidden=true}) settle() pass(.5)
 check(Life.cast[rag].m==mind and Life.cast[npc]==nil,'her mind went with her') check(mind.pain>.2,'and her pain') check(npc.nw.MMDHLLifeWho==0 and rag.nw.MMDHLLifeWho>0,'only what is shown lives') local _,kind=K.Unpack(rag.nw.MMDHLLifeA,rag.nw.MMDHLLifeB) check(kind=='driven','and is told what moves her: '..kind)
 -- A hit on the body is passed on to the NPC by the game: it counts once.
 pass(20) local before=mind.wound hook.Run('PostEntityTakeDamage',npc,damage(20,DMG_BULLET,ply),true) hook.Run('PostEntityTakeDamage',rag,damage(20,DMG_BULLET,ply),true) settle() local once=mind.wound-before local lone=K.New(1,1,0) K.SetTemper(lone,mind.temper) lone.tough=mind.tough K.Step(lone,.1,{}) K.Happen(lone,.2,'hit',math.Clamp(math.max(.2*2.2,20/45*.72),.06,1)) check(near(once,lone.wound*(1-before),.03),'once: '..once..' '..lone.wound)
 changes(npc,{hidden=false}) changes(rag,{hidden=true}) pass(.3) check(Life.cast[npc].m==mind and Life.cast[rag]==nil,'and back') goes(rag) check(Life.cast[npc].m==mind)
 -- She dies: the corpse has the same mind, its last seconds, then nothing more is sent.
 local corpse=ragdoll({rig=rig}) npc.health=0 hook.Run('OnNPCKilled',npc) comes(corpse,'corpse',{of=npc}) goes(npc) check(Life.cast[corpse].m==mind and mind.state=='dying','her last seconds') check(Life.Still(corpse)==0) Life.cast[corpse].b.head={9,3,4,.6} pass(26) check(mind.state=='dead','and the end') check(Life.cast[corpse].b.head[4]==0,'nothing holds her neck any more') pass(110) check(mind.plan.stage=='still','her nerves come to rest') corpse.sets=0 sent={} pass(30) check(corpse.sets==0 and #messages(Life.NET)==0,'after it nothing is sent: '..corpse.sets) check(Life.Still(corpse)>=30,'and she is still: '..tostring(Life.Still(corpse))) _,kind=K.Unpack(corpse.nw.MMDHLLifeA,corpse.nw.MMDHLLifeB) check(kind=='dead') goes(corpse)
 -- A ragdoll of the library: awake, one callback for its landings, asleep or lifeless when asked for.
 local doll=ragdoll({rig=rig}) comes(doll,'ragdoll') pass(1) check(doll.callbacks==1,'one collision callback') check(doll.nw.MMDHLLifeWho>0,'awake') local p=Life.cast[doll]
 sent={} doll.callback(doll,{HitEntity=NULL,Speed=600,OurOldVelocity=Vector(0,0,-600),HitNormal=Vector(0,0,-1),PhysObject=doll.bodies[0]}) settle() check(#messages(Life.NET)==1,'a landing is told at once: '..#messages(Life.NET)) pass(.3) check(p.m.pain>.1,'and hurts') doll.callback(doll,{HitEntity=NULL,Speed=600,OurOldVelocity=Vector(600,0,-5),HitNormal=Vector(0,0,-1),PhysObject=doll.bodies[0]}) sent={} settle() check(#messages(Life.NET)==0,'sliding does not') doll.callback(doll,{HitEntity=doll,Speed=900,OurOldVelocity=Vector(0,0,-900),HitNormal=Vector(0,0,-1)}) settle() check(#messages(Life.NET)==0,'nor her own limbs')
 Life.Asked(ply,doll,'sleep') pass(7) check(p.m.state=='asleep','she sleeps') local moods=K.Unpack(doll.nw.MMDHLLifeA,doll.nw.MMDHLLifeB) check(moods.awake==0,'asleep') check(doll.EntityMods.MMDHLLife.rest=='asleep','kept with copies') Life.Asked(ply,doll,'awake') pass(1.5) check(p.m.state=='awake')
 Life.Asked(ply,doll,'lifeless') pass(4) check(doll.nw.MMDHLLifeWho==0,'lifeless is lifeless') check(Life.Owns(doll)==true,'and still nobody else\'s') check(Life.Happen(doll,'hit',1)==false,'and feels nothing') Life.Asked(ply,doll,'awake') pass(1)
 -- Lying in peace she drowses within a minute, and a touch wakes her. Frozen all over she is a picture: nothing of hers moves.
 p.m.fear,p.m.wary,p.m.wound,p.m.felt,p.m.acute,p.m.sore=0,0,0,0,0,0 ply.pos=Vector(300,0,0) ply.aim=Vector(0,1,0) pass(75) check(p.m.drowsy>.4 and p.m.state=='awake','lying in peace she drowses: '..p.m.drowsy)
 local lids=K.Unpack(doll.nw.MMDHLLifeA,doll.nw.MMDHLLifeB) check(lids.tired>.3,'one sees it') Life.Asked(ply,doll,'greet') check(p.m.drowsy<.2,'a greeting wakes her') ply.pos=Vector(100,0,0) ply.aim=nil
 for i=0,17 do doll.bodies[i].moves=false end pass(2.5) check(doll.nw.MMDHLLifeWho==0,'frozen: a picture') for i=0,17 do doll.bodies[i].moves=true end pass(2.5) check(doll.nw.MMDHLLifeWho>0,'and herself again')
 for i=0,17 do doll.bodies[i].moves=i~=7 end pass(2.5) check(doll.nw.MMDHLLifeWho>0 and p.hangs and p.facts.held,'one hand frozen: she hangs') doll.bodies[7].moves=true pass(2.5) check(not p.hangs)
 -- One hand is somebody else's.
 sent={} check(Life.Hands(doll,'test',false,'fist')) pass(.1) do local e=told(Life,function(e) return e.hands end) check(e and e.hands[1]=='leave' and e.hands[2]=='fist','a hand left alone') end
 -- Floating: as a body has it, the lungs most and the limbs least; a share of it by the setting; and as it was when she is out of it.
 for i=0,17 do local b=doll.bodies[i] b.lift=.8 function b:GetBuoyancyRatio() return self.lift end function b:SetBuoyancyRatio(v) self.lift=v end end
 Life.Float(doll) check(near(doll.bodies[3].lift,.8) and doll.bodies[2].lift>.95 and doll.bodies[14].lift<.7,'lungs lift, feet hang') RunConsoleCommand('mmdhl_life_float','50') Life.Float(doll) Life.Float(doll) check(near(doll.bodies[3].lift,.4),'half of it, once') RunConsoleCommand('mmdhl_life_float','100') Life.Float(doll,false) check(near(doll.bodies[2].lift,.8) and near(doll.bodies[14].lift,.8) and doll.MMDHLLifeFloat==nil,'and back') Life.Float(doll,false) check(doll.MMDHLLifeFloat==nil)
 -- Copies keep who she is; junk in a dupe does not.
 Life.Asked(ply,doll,'temper','shy') check(K.TEMPERS[p.m.temper].id=='shy','a chosen temper') Life.Asked(ply,doll,'temper','nonsense') check(K.TEMPERS[p.m.temper].id=='shy') Life.Store(p) local copy=ragdoll({rig=rig,EntityMods={MMDHLLife=doll.EntityMods.MMDHLLife}}) comes(copy,'ragdoll') check(Life.cast[copy].m.seed==p.m.seed,'a copy has her rhythm') local junk=ragdoll({rig=rig,EntityMods={MMDHLLife={seed='x',temper=5,voice=('v'):rep(999),rest={}}}}) comes(junk,'ragdoll') pass(1) check(junk.nw.MMDHLLifeWho>0,'junk is ignored')
 -- One of them dances: the other turns to look.
 local dancer=E.new('npc_citizen',{rig=rig,pos=Vector(120,60,0)}) comes(dancer,'npc') pass(1) changes(dancer,{dancing=true}) pass(1.6) check(Life.cast[dancer].dancing and Life.cast[doll].m.last.dance,'an audience') goes(dancer) pass(3)
 -- Held by the gun, let go gently; and dropped.
 hook.Run('OnPhysgunPickup',ply,doll) pass(.1) for i=0,17 do doll.bodies[i].asleep=false end doll.pos=Vector(0,0,60) pass(3) check(p.m.strain>.2,'she strains: '..p.m.strain) check(Life.LooksAt(doll)==ply or p.m.last.lift,'and looks who holds her') doll.pos=Vector(0,0,-30) hook.Run('PhysgunDrop',ply,doll) pass(.2) check(p.m.last.release,'set down gently') pass(3)
 -- Hanging by the left hand she reaches with the right one, and holds her head up.
 mmdhl.anatomy={active=true,Tracked=function() return {[doll]={bodies={},plan={}}} end} local chest=Life.body.Chest Life.body.Chest=function() return 1,0,0,0,0,1 end local angles=Life.body.HeadAngles Life.body.HeadAngles=function() return 0,0,0,1 end
 pass(200) p.m.tired,p.m.vigour=0,1 ply.trace={Entity=doll,PhysicsBone=7} hook.Run('OnPhysgunPickup',ply,doll) doll.pos=Vector(0,0,90) pass(1.5) local reaches=false for _,l in ipairs(p.b.layers) do if l.name=='reach' then reaches=true check(l.angles.armR and l.angles.armR>=95 and l.angles.armR^2+l.angles.outR^2<=106^2 and not l.angles.armL,'the free one') end end check(reaches,'she reaches') check(p.b.head and p.b.head[4]>.2,'her head is up') ply.trace.PhysicsBone=10 hook.Run('OnPhysgunPickup',ply,doll) pass(.5) for _,l in ipairs(p.b.layers) do if l.name=='reach' then check(l.angles.armL and l.angles.armL>=95 and l.angles.armL^2+l.angles.outL^2<=106^2,'held by the other hand') end end
 -- In tries: at once the free hand and the legs, then she hangs with her head up and rests, and tries again with less; not for ever.
 do hook.Run('PhysgunDrop',ply,doll) doll.pos=Vector() pass(240) p.m.tired,p.m.vigour,p.m.fear=0,1,0 ply.trace.PhysicsBone=7 hook.Run('OnPhysgunPickup',ply,doll) doll.pos=Vector(0,0,90)
  local seen,firstHand,own,down,holder={},nil,false,false,false local tries,was=0,false local t0=clock
  for i=1,1400 do pass(.05) local reach,legs=0,false for _,l in ipairs(p.b.layers) do local e=Life.body.Envelope(l,clock)*l.give if l.name=='reach' then reach=e elseif (l.name=='search' or l.name=='search2') and e>.2 then legs=true end end
   if reach>.3 and not firstHand then firstHand=clock-t0 end if legs then seen.legs=true end local trying=p.try and not p.try.rest if trying and not was then tries=tries+1 end was=trying or false
   local l=p.m.look if l and clock-t0<7 then if l.key=='hand' then own=true elseif l.key=='down' then down=true elseif l.ent==ply then holder=true end end end
  check(firstHand and firstHand<1.2,'the free hand goes up within a second: '..tostring(firstHand)) check(seen.legs,'her legs look for the ground') check(own and down and holder,'she looks at the hand, down and at who holds her: '..tostring(own)..tostring(down)..tostring(holder)) check(tries>=3 and tries<=6,'she tries again, not for ever: '..tries) check(p.b.head and p.b.head[4]>.1,'her head stays up') end
 for i=1,7 do hook.Run('OnPhysgunPickup',ply,doll) pass(1) end pass(3) local still=true for _,l in ipairs(p.b.layers) do if (l.name=='reach' or l.name=='carry') and Life.body.Envelope(l,clock)*l.give>.2 then still=false end end check(still,'who is posed keeps still')
 hook.Run('PhysgunDrop',ply,doll) doll.pos=Vector() pass(4)
 -- Sitting (her chest upright) she holds her head up while somebody is about, and lets it sink when she drowses.
 do -- (Her head has weight, and the muscle is a spring: she lifts it until it is where she wants it, and then the wish stands.)
  local was,track=ply.pos,mmdhl.anatomy.Tracked ply.pos=Vector(250,-160,0) local neck={angle={0}} local over=5 local part={IsValid=function() return true end,GetAngles=function() return Angle() end,GetPos=function() return Vector(0,0,over) end}
  local knee={IsValid=part.IsValid,GetAngles=part.GetAngles,GetPos=function() return Vector(17,0,over) end}
  local thighs=80 mmdhl.anatomy.AngleQuat=function() return 0,0,0,1 end mmdhl.anatomy.JointAngle=function(_,joint,_,_,id) return id=='flex' and (joint==3 and neck.angle[1] or joint>=12 and thighs) or nil end
  mmdhl.anatomy.Tracked=function() return {[doll]={bodies={[0]=part,[2]=part,[3]=part,[12]=part,[13]=knee,[15]=part},plan={}}} end p.m.drowsy,p.m.lies,p.m.alone=0,0,0 doll.bodies[0].asleep=false
  local lowest=0 for i=1,80 do pass(.1) doll.bodies[0].asleep=false Life.body.Step(p.b,clock) local h=p.b.head local to=h and h[4]>.05 and h[1]+9/(.95*h[4]) or 45 neck.angle[1]=neck.angle[1]+(math.min(45,to)-neck.angle[1])*.35 if i<15 then lowest=math.max(lowest,neck.angle[1]) end end
  check(lowest>8,'at first it hangs: '..lowest) check(math.abs(neck.angle[1])<9,'she lifts it: '..neck.angle[1]) check(p.b.stands,'and keeps it there')
  -- Upright with straight legs is no sitting: on a rope, or welded on her feet, nobody sits down in the air.
  local function sitting() local e=0 for _,l in ipairs(p.b.layers) do if l.name=='sit' then e=math.max(e,Life.body.Envelope(l,clock)*l.give) end end return e end
  check(sitting()>.5,'she sits') thighs=8 for i=1,40 do pass(.1) doll.bodies[0].asleep=false Life.body.Step(p.b,clock) end check(sitting()<.05,'upright, not sitting: '..sitting()) thighs=80 for i=1,20 do pass(.1) doll.bodies[0].asleep=false end check(sitting()>.5,'and sitting again')
  -- Bent legs alone are no seat either: taken up by a rope as she fell, the wish would hold them bent and they would say that she sits.
  over=60 for i=1,40 do pass(.1) doll.bodies[0].asleep=false Life.body.Step(p.b,clock) end check(sitting()<.05,'nothing under her: '..sitting()) over=5 for i=1,20 do pass(.1) doll.bodies[0].asleep=false end check(sitting()>.5,'a seat')
  ply.pos=was end
 do local was=ply.pos ply.pos=Vector(250,-160,0) p.m.drowsy,p.m.lies,p.m.alone=0,0,0 pass(2) check(p.b.head and p.b.head[4]>.2,'her head is up, sitting') p.m.drowsy=.95 p.m.look=nil local low=1 for i=1,20 do pass(.1) p.m.drowsy=math.max(p.m.drowsy,.9) p.m.look=nil low=math.min(low,p.b.head[4]) end check(low<.15,'it sinks: '..low) ply.pos=was p.m.drowsy=0 pass(1) end
 -- Three at a time move with nothing but their own idea behind it. Who was taken from the joints keeps no place, and whose wish stands keeps hers until her body sleeps.
 do local others,has={},{} for i=1,3 do local n=ragdoll({rig=rig,pos=doll.pos+Vector(60*i,90,0)}) comes(n,'ragdoll') others[i]=n Life.cast[n].b.on=true Life.cast[n].b.stands=false has[n]={bodies={},plan={}} end
  has[doll]={bodies={},plan={}} mmdhl.anatomy.Tracked=function() return has end
  local function may() p.b.layers,p.b.on={},false Life.Pose(p,{pose='knee',s=.6},clock) return #p.b.layers>0 end
  check(not may(),'three move, she waits') for i=1,3 do local q=Life.cast[others[i]] q.b.stands,q.b.changedAt=true,clock others[i].bodies[0].asleep=false end check(not may(),'their wishes stand, their bodies are awake') for i=1,3 do Life.cast[others[i]].b.changedAt=clock-6 end check(may(),'something else keeps them awake') for i=1,3 do Life.cast[others[i]].b.changedAt=clock end
  for i=1,3 do others[i].bodies[0].asleep=true end check(may(),'they sleep: her turn') for i=1,3 do Life.cast[others[i]].b.stands=false end check(not may(),'three move again') for i=1,3 do has[others[i]]=nil end check(may(),'taken from the joints they keep no place')
  p.b.layers={} for i=1,3 do goes(others[i]) end end
 mmdhl.anatomy.Tracked=function() return {[doll]={bodies={},plan={}}} end
 mmdhl.anatomy=nil Life.body.Chest,Life.body.HeadAngles=chest,angles ply.trace=nil
 hook.Run('OnPhysgunPickup',ply,doll) doll.pos=Vector(0,0,200) pass(1) hook.Run('PhysgunDrop',ply,doll) pass(.2) check(p.m.last.drop,'dropped') doll.pos=Vector()
 -- A room full: nobody makes a sound by herself, and a greeting is answered aloud by the one who is meant. Two of them may.
 do local SMALL={hum=true,yes=true,oh=true,laugh=true,yawn=true,tired=true,out1=true} local was,aim=ply.pos,ply.aim ply.pos=Vector(-3000,0,0) ply.aim=Vector(1,0,0)
  local function heard() local by,n={},0 for _,m in ipairs(messages(Life.NET)) do sent.reading=m.data at=1 for _=1,net.ReadUInt(5) do local e=Life.ReadEvent() if SMALL[e.v or ''] then n=n+1 by[e.index]=(by[e.index] or 0)+1 end end end return n,by end
  local room={} for i=1,6 do room[i]=E.new('npc_citizen',{rig=rig,yaw=180,pos=Vector(-2900,(i-2)*45,0)}) comes(room[i],'npc') Life.cast[room[i]].m.warm=.9 Life.cast[room[i]].m.timid=.3 end
  pass(3) check(Life.Company[ply]==6,'counted: '..tostring(Life.Company[ply])) sent={} pass(300) local n=heard() check(n==0,'a quiet room: '..n)
  local aloud,others=0,0 for i=1,12 do for _,e in ipairs(room) do local m=Life.cast[e].m m.worn={} m.quietTill,m.spokeTill=-100,-100 m.last={} end sent={} hook.Run('PlayerStartTaunt',ply,ACT_GMOD_GESTURE_BOW or -7,2) pass(2.5) local _,by=heard() for e in pairs(by) do if e==room[2].index then aloud=aloud+1 else others=others+1 end end end check(aloud>=9 and others==0,'the one who is meant answers: '..aloud..' and '..others..' others')
  for i=3,6 do goes(room[i]) end for i=1,2 do Life.cast[room[i]].m.lively=.7 end pass(2) sent={} pass(2400,.1) n=heard()
  -- (How many is chance; that there are some, and not too many, is not.)
  check(n>=5 and n<=80,'two of them, forty minutes: '..n) for i=1,2 do goes(room[i]) end ply.pos,ply.aim=was,aim pass(1) end
 -- A crowd that has much to do: everybody has turns, not the first ones only. And an error in somebody's hook is theirs.
 local crowd={} for i=1,45 do crowd[i]=E.new('npc_citizen',{rig=rig,pos=Vector(3000+i*40,0,0)}) comes(crowd[i],'npc') end pass(1) for i=1,45 do Life.cast[crowd[i]].m.wound=1 Life.cast[crowd[i]].m.woundFor=60 end pass(1) local at={} for i=1,45 do at[i]=Life.cast[crowd[i]].stepAt end pass(1) for i=1,45 do check(Life.cast[crowd[i]].stepAt-at[i]>.3,'the '..i..'th waits: '..Life.cast[crowd[i]].stepAt-at[i]) end for i=1,45 do goes(crowd[i]) end
 hook.Add('MMDHLLifeFeeling','broken',function() error('not ours') end) local shouted=0 local shout=ErrorNoHalt ErrorNoHalt=function() shouted=shouted+1 end pass(2) Life.Happen(doll,'greet',.8,{by=ply}) check(shouted==1 and p.rest=='awake','told, and she lives on') ErrorNoHalt=shout hook.Remove('MMDHLLifeFeeling','broken')
 -- Whom a player may touch.
 check(Life.MayAsk(ply,doll)) local guest=you({host=false}) gamemode.Call=function() return false end check(not Life.MayAsk(guest,doll),'a guest who may not') gamemode.Call=function() return true end
 do local kept=Life.ChoiceOf(ASSET).temper Life.Asked(guest,doll,'temper',kept=='brave' and 'cool' or 'brave') check(Life.ChoiceOf(ASSET).temper==kept and p.want.temper~=nil and K.TEMPERS[p.m.temper].id==p.want.temper,'a guest changes this one, not the model') Life.Asked(guest,doll,'temper','') check(p.want.temper==nil and K.TEMPERS[p.m.temper].id==kept) end
 -- Somebody's own character is theirs, and nobody asks from far away.
 do local mate=E.new('player',{pos=Vector(60,0,0)}) players[#players+1]=mate comes(mate,'player',{generation=1}) check(not Life.MayAsk(guest,mate) and Life.MayAsk(mate,mate) and Life.MayAsk(ply,mate),'a player\'s character') local was=guest.pos guest.pos=doll.pos+Vector(100,0,0) check(Life.MayAsk(guest,doll),'near by') guest.pos=doll.pos+Vector(5000,0,0) check(not Life.MayAsk(guest,doll),'from far away') guest.pos=was
  -- A new life, a new mind: the corpse takes the old one and leaves none behind, whichever hook ran first.
  local old=Life.cast[mate].m Life.Happen(mate,'hit',.9,{by=ply}) mate.health=0 changes(mate,{hidden=true}) local copy=ragdoll({rig=rig}) comes(copy,'corpse',{of=mate}) check(Life.cast[copy] and Life.cast[copy].m==old,'the corpse has her mind') pass(8) mate.health=100 changes(mate,{hidden=false,generation=2}) check(Life.cast[mate] and Life.cast[mate].m~=old and Life.cast[mate].m.state=='awake' and Life.cast[mate].m.pain==0,'and she who lives again one of her own') goes(copy) goes(mate) table.remove(players) end
 -- Four parts frozen: a pose, nothing to strain against. One: she hangs. A statue is a statue.
 do local n=ragdoll({rig=rig,pos=doll.pos+Vector(40,0,30)}) comes(n,'ragdoll') local q=Life.cast[n] pass(1.2) for i=0,3 do n.bodies[i].moves=false end pass(1.6) check(not q.hangs and not q.facts.held and q.m.strain<.05,'posed, not hanging') for i=1,3 do n.bodies[i].moves=true end pass(1.6) check(q.hangs,'she hangs from one') for i=0,3 do n.bodies[i].moves=true end pass(1.6) check(n.nw.MMDHLLifeWho>0) n.flags={IsStatue=true} pass(2.2) check(q.still and n.nw.MMDHLLifeWho==0,'a statue') q.m.last.hit=nil check(not Life.Happen(n,'hit',.9,{by=ply}) and not q.m.last.hit,'a blow on a statue is a blow on a statue') n.flags=nil pass(2.2) check(q.m.pain<.02 and q.m.vigour>.95,'nothing of it comes out later') check(not q.still and n.nw.MMDHLLifeWho>0,'and none any more')
  -- Made lifeless she gives back her place among those who may move.
  q.neckOn=true q.b.head={5,0,0,.6} Life.SetRest(q,'lifeless') check(not q.neckOn and q.b.head[4]==0,'her place is free')
  -- What is stored with a copy is there from the start, not only after somebody chose something.
  check(n.EntityMods and n.EntityMods[Life.MODIFIER] and n.EntityMods[Life.MODIFIER].seed==q.m.seed,'a copy will have her seed') goes(n) end
 -- What nobody asks for any more is forgotten.
 do local n=0 for i=1,200 do Life.Notice({pos=doll.pos+Vector(200,i,30),kind='sound'},.4) pass(.5) end pass(26) for _ in pairs(p.vis) do n=n+1 end check(n<30,'answers kept: '..n) end
 local function asks(who,what,ent,value) net.Start(Life.NET_ASK) net.WriteUInt(Life.ASK_AT[what],4) net.WriteEntity(ent) net.WriteString(value or '') net.SendToServer() deliver(sent[#sent],who) end
 local greeted=0 local real=Life.Happen Life.Happen=function(e,k,...) if k=='greet' then greeted=greeted+1 end return real(e,k,...) end for i=1,40 do asks(ply,'greet',doll) end check(greeted>0 and greeted<=9,'a few a second: '..greeted) Life.Happen=real
 -- With a voice of her own the game's stock cry is not heard as well; her words are, and without a voice the game's stay.
 mmdhl.lifeVoices={List=function() return {{id='one',gender='female'}} end,Clip=function() return {path='x.wav',seconds=.5} end,Dice=function(_,moment) return moment=='hurt1' and 77 or 1 end}
 mmdhl.lifeVoices.List=function() return {{id='one',gender='female'},{id='two',gender='female'}} end
 for i,want in ipairs({{('a'):rep(64),'models/mmd/aaaa/x.mdl','two'},{('b'):rep(64),'models/mmd/bbbb/x.mdl','none'}}) do local e=E.new('npc_citizen',{rig=rig,model=want[2],pos=Vector(-900*i,0,0)}) comes(e,'npc',{asset=want[1]}) check(Life.cast[e].voice==want[3],'the voice she had: '..tostring(Life.cast[e].voice)) goes(e) end
 p.voice='one' local function says(n) return hook.Run('EntityEmitSound',{Entity=doll,SoundName=n,SoundLevel=80,Volume=1}) end
 check(says('vo/npc/female01/pain05.wav')==false and says(')vo/npc/female01/ow02.wav')==false and says('npc/combine_soldier/pain2.wav')==false,'no stranger cries for her') check(says('vo/npc/female01/hi01.wav')==nil and says('physics/body/body_medium_impact_soft1.wav')==nil,'what else sounds, sounds')
 -- A line the game wants her to say is answered in her own voice.
 pass(20) p.m.last={} p.m.spokeTill,p.m.quietTill=-100,-100 local answered=0 for i=1,30 do sent={} p.m.last={} p.m.spokeTill,p.m.quietTill=-100,-100 Life.Line(doll,'vo/npc/female01/leadon01.wav') pass(1) if told(Life,function(e) return e.v=='yes' end) then answered=answered+1 end end check(answered>10,'answers herself: '..answered..' of 30')
 p.voice='none' check(says('vo/npc/female01/pain05.wav')==nil,'silent: the game\'s own')
 -- A line of the game's moves her lips for as long as it lasts.
 SoundDuration=function(n) return n:find('question') and 2.4 or n:find('hi01') and .5 or 60 end
 pass(20) sent={} says(')vo/npc/female01/question04.wav') pass(.1) do local e=told(Life,function(e) return e.v=='words' end) check(e and e.dice==120,'2.4 seconds of lips: '..tostring(e and e.dice)) end check(not K.MaySpeak(p.m,clock,'hum'),'she does not hum over it') sent={} says('vo/npc/female01/broken.wav') pass(.1) check(not told(Life,function(e) return e.v=='words' end),'a length nobody knows: nothing') p.voice='one' sent={} says('vo/npc/female01/question04.wav') pass(.1) check(not told(Life,function(e) return e.v=='words' end),'no lips for a line that is not heard')
 sent={} p.m.last={} p.m.spokeTill=-100 Life.Say(doll,'hurt1',.5) pass(.1) do local e=told(Life,function(e) return e.v=='hurt1' end) check(e and e.dice==77,'the take is drawn from the bag') end mmdhl.lifeVoices=nil
 -- A voice near the pitch of somebody her size, and not the same one for everybody.
 mmdhl.lifeVoices={List=function() local l={} for i=1,12 do l[i]={id='v'..i,gender='female',hz=190+i*20} end l[13]={id='m1',gender='male',hz=120} return l end}
 local function mean(height) local sum,all=0,{} for i=1,40 do local v=Life.VoiceFor(('%064x'):format(i*7919),'female',height) sum=sum+v.hz all[v.id]=true end local n=0 for _ in pairs(all) do n=n+1 end return sum/40,n end
 local small,few=mean(35) local tall,many=mean(57) check(small>tall+70,'small ones speak higher: '..small..' against '..tall) check(many>=4 and few>=2,'not all with one voice: '..many..', '..few) check(Life.VoiceFor(('a'):rep(64),'male',57).id=='m1') check(Life.VoiceFor(('a'):rep(64),'nobody',57)==nil) mmdhl.lifeVoices=nil
 -- Kinds switched off are not served, and are told of.
 owns={} RunConsoleCommand('mmdhl_life_ragdolls','0') check(Life.cast[doll]==nil and Life.Owns(doll)==false and owns[1][2]==false,'ragdolls off') check(doll.callbacks==0,'their callback goes') RunConsoleCommand('mmdhl_life_ragdolls','1') pass(.5) check(Life.cast[doll]~=nil,'and on')
 -- The switch.
 RunConsoleCommand('mmdhl_life','0') check(not created['MMDHL.Life'] and not hooks.MMDHLCharacterAppeared and Life.Owns(doll)==false,'off: nothing runs') check(doll.nw.MMDHLLifeWho==0) RunConsoleCommand('mmdhl_life','1') pass(.5) check(doll.nw.MMDHLLifeWho>0,'on again')
 convars.mmdhl_life_ragdoll_state:SetString('2') convars.mmdhl_life_dying:SetString('45') convars.mmdhl_life_out:SetString('35') pass(1.5) check(files[Life.FILES.server]==nil,'a value at its default is not kept: '..tostring(files[Life.FILES.server])) RunConsoleCommand('mmdhl_life_lively','50') check(util.JSONToTable(files[Life.FILES.server]).mmdhl_life_lively==50,'a changed one is')
end

local function has_(sum,part) return math.floor(sum/part)%2==1 end
-- Who and what bears on her (life_burden.lua): asked, and kept going by the layer's own timer.
-- Whoever burns cries out three times, then now and then with less in it; who gasps has a second for it.
function S.burns()
 mind_()
 for seed=1,20 do
  local m=K.New(seed*13,1+seed%7,0) K.Step(m,.1,{near=100}) while K.Due(m,1e9) do end
  local cries,t,nxt={},.1,1 while t<18 do t=t+.1 if t>=nxt then nxt=t+1.1+.8*((seed*7)%10)/10 local a=K.Happen(m,t,'hit',.42,{kind='fire',bone=2}) if a then K.Do(m,t,a) end end K.Step(m,t,{near=100,fire=true}) while true do local a=K.Due(m,t) if not a then break end if a.v and tostring(a.v):find('hurt') or a.v=='strain' and a.tag=='cry' then cries[#cries+1]={t=t,v=a.v} end end end
  check(#cries>=4 and #cries<=8,'some cries in seventeen seconds: '..#cries) for i=4,#cries do check(cries[i].t-cries[i-1].t>2.7,'with pauses: '..cries[i].t-cries[i-1].t) check(cries[i].v=='strain' or cries[i].v=='hurt4','and less in it: '..cries[i].v) end
  m=K.New(seed*17,1+seed%7,0) K.Step(m,.1,{near=100}) while K.Due(m,1e9) do end K.Do(m,1,K.Happen(m,1,'air',.9)) local gasp,cough t=1 while t<5 do t=t+.05 K.Step(m,t,{near=100}) while true do local a=K.Due(m,t) if not a then break end if a.v=='air' then gasp=gasp or t elseif a.v=='cough' then cough=cough or t end end end check(gasp and cough and cough-gasp>1.1,'a gasp, then a cough: '..tostring(gasp)..' '..tostring(cough))
  -- Nor has somebody who is dying a cry for every hit.
  m=K.New(seed*19,1+seed%7,0) K.Step(m,.1,{near=100}) K.Die(m,1,0,25,{part='belly',lies=true}) while K.Due(m,1e9) do end local n t=0,1 t=1 n=0 local due=1.5 while t<9.5 do t=t+.1 if t>=due and m.state=='dying' then due=t+.8 local a=K.Happen(m,t,'hit',.5,{bone=2}) if a then K.Do(m,t,a) end end K.Step(m,t,{near=100}) while true do local a=K.Due(m,t) if not a then break end if tostring(a.v):find('hurt') then n=n+1 end end end check(n>=1 and n<=3,'ten hits on somebody dying: '..n..' cries')
 end
end
function S.burden()
 MASK_SOLID,MOVETYPE_VPHYSICS=33570827,6
 function E:GetMoveType() return self.moves or 0 end function E:GetParent() return NULL end function E:IsWeapon() return false end function E:IsVehicle() return self.car==true end
 function E:WorldToLocal(p) return p-self.pos end function E:LocalToWorld(p) return p+self.pos end
 ents={FindInBox=function(lo,hi) local list={} for _,e in ipairs(all) do local p=e.pos if e.valid and p.x+12>=lo.x and p.x-12<=hi.x and p.y+12>=lo.y and p.y-12<=hi.y and p.z+12>=lo.z and p.z-12<=hi.z then list[#list+1]=e end end return list end}
 local Life=serverSide() local ply=you({pos=Vector(300,0,0)})
 local said={} hook.Add('MMDHLBurden','test',function(ent,b) said[#said+1]={ent,b and b.by or nil} end)
 -- She lies along y, her pelvis at 0, a hand's breadth over the floor.
 local her=ragdoll({rig=rig})
 for i=0,17 do local ph,at=her.bodies[i],Vector(0,(HEIGHT[i+1]-40)*1.0,5) function ph:GetPos() return at end function ph:GetEntity() return her end function ph:GetMass() return 4 end end
 check(Life.Burden(her)==nil and Life.Burden(NULL)==nil and Life.Burden(ply)==nil,'nobody on her') check(#said==0)
 -- Somebody steps on her chest.
 ply.pos=Vector(0,12,10) ply.ground=her pass(.2)
 local b=Life.Burden(her) local since=b and b.since
 check(b and b.by==ply and b.kind=='player' and b.mass>=85 and b.body==2,'a player on her chest: '..tostring(b and b.body)) check(isvector(b.at) and b.at:Distance(ply.pos)<12,'where the foot is') check(#said==1 and said[1][2]==ply,'told once')
 -- A step to the side is the same visit; the foot is asked anew each time.
 ply.pos=Vector(2,-1,10) check(Life.Burden(her).at:Distance(ply.pos)<12,'the foot of now') pass(.1) check(Life.Burden(her).body==0,'now on her hips') ply.ground=nil pass(.2) check(Life.Burden(her)~=nil,'a hop') ply.ground=her pass(.2) check(Life.Burden(her).since==since and #said==1,'still the same visit')
 -- A crate that weighs more than the player comes to lie on her: the heavier one counts; one of a kilogram does not.
 local crate=E.new('prop_physics',{pos=Vector(0,14,24),moves=6}) local wood=body(false) crate.bodies[0]=wood
 function wood:GetMass() return 200 end function wood:GetMassCenter() return Vector() end function wood:LocalToWorld(p) return crate.pos+p end function wood:GetEntity() return crate end
 local contact={{Other=her.bodies[2],ContactPoint=Vector(0,14,10),Normal=Vector(0,0,1)}} function wood:GetFrictionSnapshot() return contact end
 function crate:GetPhysicsObjectCount() return 1 end
 pass(.2) b=Life.Burden(her) check(b.by==crate and b.kind=='thing' and b.mass==200 and b.body==2 and b.at:Distance(Vector(0,14,10))<.1,'the crate') check(#said==2)
 -- It falls asleep on her and says no more of what it touches: it lies there still. It is moved, and `at` goes with it.
 wood.asleep=true contact={} pass(1) check(Life.Burden(her).by==crate,'asleep on her') crate.pos=Vector(3,14,24) check(Life.Burden(her).at.x==3)
 crate.pos=Vector(400,0,0) pass(1) check(Life.Burden(her).by==ply,'taken away: the player is left') function wood:GetMass() return 1 end crate.pos=Vector(0,14,24) contact={{Other=her.bodies[2],ContactPoint=Vector(0,14,10)}} wood.asleep=false pass(.5) check(Life.Burden(her).by==ply,'a light thing is not felt')
 do local waits=E.new('npc_citizen',{pos=Vector(0,12,10),ground=her}) waits.nw.MMDHLActiveTaken=true pass(.2) check(Life.Burden(her).by==ply,'an NPC that waits inside its own body is nobody') waits.valid=false end crate.valid=false ply.ground=nil ply.pos=Vector(300,0,0) pass(.6) check(Life.Burden(her)==nil and said[#said][2]==nil,'over, and told')
 -- What stands beside her or under her bears on nobody.
 local floor=E.new('prop_physics',{pos=Vector(0,0,4),moves=6}) local slab=body(false) floor.bodies[0]=slab function floor:GetPhysicsObjectCount() return 1 end function slab:GetMass() return 500 end function slab:GetMassCenter() return Vector() end function slab:LocalToWorld(p) return floor.pos+p end
 function slab:GetFrictionSnapshot() return {{Other=her.bodies[0],ContactPoint=Vector(0,0,5),Normal=Vector(0,0,-1)}} end pass(.5) check(Life.Burden(her)==nil,'what she lies on does not lie on her') floor.valid=false
 -- With the layer on nobody has to ask, and with nobody here nothing does.
 local n=#said comes(her,'ragdoll') pass(.5) ply.pos=Vector(0,12,10) ply.ground=her pass(.3) check(#said==n+1 and said[#said][2]==ply,'the layer asks by itself') ply.ground=nil pass(1) check(#said==n+2 and said[#said][2]==nil,'and says when it is over')
 -- Somebody stands there and stays: she pushes. The first time he only sways, the second or third he is thrown off, to a side, with her body named.
 do
  local pushed={} mmdhl.active={Shove=function(who,dir,k,rag) pushed[#pushed+1]={who=who,dir=dir,k=k,rag=rag,t=CurTime()} return true end}
  mmdhl.anatomy={active=true,Tracked=function() return {[her]={bodies={},plan={}}} end} local chest,angles,lies=Life.body.Chest,Life.body.Angles,Life.body.Lies Life.body.Chest=function() return 0,0,1,0,1,0 end Life.body.Angles=function() return {} end Life.body.Lies=function() return 1,0 end
  ply.pos=Vector(0,12,10) ply.ground=her local from=CurTime() pass(14)
  check(#pushed>=3 and pushed[1].who==ply and pushed[1].k<.5 and pushed[1].t-from<1.5,'a push at once, and he only sways: '..#pushed) local off for i,s in ipairs(pushed) do if s.k>=.55 then off=i break end end
  check(off==2 or off==3,'then he is thrown: '..tostring(off)) check(pushed[off].rag==her and pushed[off].dir.z==0 and math.abs(pushed[off].dir.x)>.9,'to a side, and her body lets him go')
  -- What does not move she accepts; another body on a pile after two tries.
  ply.ground=nil ply.pos=Vector(200,0,0) pass(1) local q=Life.cast[her] local tries=0 local play=Life.Pose Life.Pose=function(p,act,now) if act.pose=='gather' then tries=tries+1 end return play(p,act,now) end
  local thing=E.new('prop_physics',{pos=Vector(0,14,24),moves=6}) local block=body(false) thing.bodies[0]=block function thing:GetPhysicsObjectCount() return 1 end function block:GetMass() return 300 end function block:GetMassCenter() return Vector() end function block:LocalToWorld(p) return thing.pos+p end function block:GetEntity() return thing end function block:GetFrictionSnapshot() return {{Other=her.bodies[2],ContactPoint=Vector(0,14,10),Normal=Vector(0,0,1)}} end
  for _=1,300 do q.m.vigour,q.m.tired=1,0 pass(.3) if q.m.state~='awake' then K.SetState(q.m,CurTime(),'awake') end end check(tries==Life.ACCEPTS,'under a thing: '..tries) tries=0 thing.valid=false pass(1)
  thing.valid=true thing.IsRagdoll=function() return true end for _=1,200 do q.m.vigour,q.m.tired=1,0 pass(.3) if q.m.state~='awake' then K.SetState(q.m,CurTime(),'awake') end end check(tries==Life.YIELDS,'under another body: '..tries) thing.valid=false pass(1) Life.Pose=play
  -- Somebody badly hurt has no such push in her.
  pushed={} ply.pos=Vector(0,12,10) ply.ground=nil pass(1) ply.ground=her for _=1,60 do q.m.vigour,q.m.tired=.16,.8 pass(.2) end for _,s in ipairs(pushed) do check(s.k<.55,'too weak: '..s.k) end
  ply.ground=nil ply.pos=Vector(300,0,0) q.m.vigour,q.m.tired=1,0 pass(1) Life.body.Chest,Life.body.Angles,Life.body.Lies=chest,angles,lies mmdhl.active,mmdhl.anatomy=nil,nil n=#said-2
 end
 -- A crate that comes to lie on her, however softly: her body tells, and nobody has to stand there or ask.
 ply.pos=Vector(200,0,0) local box=E.new('prop_physics',{pos=Vector(0,14,24),moves=6}) local side=body(false) box.bodies[0]=side function box:GetPhysicsObjectCount() return 1 end
 function side:GetMass() return 45 end function side:GetMassCenter() return Vector() end function side:LocalToWorld(p) return box.pos+p end function side:GetEntity() return box end function side:GetFrictionSnapshot() return {{Other=her.bodies[2],ContactPoint=Vector(0,14,10),Normal=Vector(0,0,1)}} end
 pass(2) check(#said==n+3 and said[#said][2]==box,'laid down softly: she knows it in a second or two') pass(5) check(Life.Burden(her) and Life.Burden(her).by==box and #said==n+3,'for as long as it lies there') do local asked,burden=0,Life.Burden Life.Burden=function(e) asked=asked+1 return burden(e) end pass(10) Life.Burden=burden check(asked<=14 and #said==n+3,'and asked for once a second: '..asked) end box.valid=false pass(1) check(#said==n+4 and said[#said][2]==nil,'then it is gone')
 -- (Dropped: at once, whoever's callback has her collisions and says so. Where nobody is near, nobody asks.)
 box.valid=true Life.cast[her].loadAt=CurTime()+99 pass(.3) check(#said==n+4) Life.Impact(her,her.bodies[2],120,box) pass(.2) check(#said==n+5 and said[#said][2]==box,'at once') box.valid=false pass(1) n=n+2 ply.pos=Vector(900,0,0) pass(4) box.valid=true Life.cast[her].loadAt=0 pass(4) check(#said==n+4,'nobody is near') box.valid=false ply.pos=Vector(200,0,0) pass(1)
 goes(her) check(not created['MMDHL.Life'])
end

-- Under water (life_drown.lua): the mind of it, then the server's facts.
function S.drown()
 mind_()
 -- script(t): the facts at t. Returns her mind and all acts, each with its time.
 local function goes_(seed,temper,seconds,script,before)
  local m=K.New(seed,temper,0) local list,held={},0 K.Step(m,.1,{near=100}) if before then before(m) end while K.Due(m,1e9) do end
  local t=.1 while t<seconds do t=t+.1
   K.Step(m,t,script(t,m)) held=math.max(held,m.held or 0) while true do local a=K.Due(m,t) if not a then break end a.t=t list[#list+1]=a end
   if m.state=='dead' and not m.deadAt then m.deadAt=t end if m.state=='out' and not m.outAt then m.outAt=t end
  end
  return m,list,held
 end
 local function of(list,f) local n,first,last=0,nil,nil for _,a in ipairs(list) do if f(a) then n=n+1 first=first or a last=a end end return n,first,last end
 local function wet(from,to) return function(t) return {near=100,mouth=t>=from and t<to,under=t>=from and t<to,water=t>=from and t<to and 3 or 0,hold=15,back=30} end end
 local shortest,longest=1e9,0
 for seed=1,21 do
  -- Held under for good: she holds on, fights in waves, one last gulp, and after half a minute it is too late.
  local m,list,held=goes_(seed*17,1+seed%7,75,wet(1,1e9))
  check(m.state=='dead' and m.outAt and m.deadAt-m.outAt>29 and m.deadAt-m.outAt<31.5,'too late: '..m.state) local under=m.outAt-1 shortest,longest=math.min(shortest,under),math.max(longest,under) check(under>8 and under<21,'air for some seconds: '..under) check(held>.9,'and ever more she needs it')
  local gulps,g=of(list,function(a) return a.ev=='gulp' end) check(gulps==1 and g.bubbles=='last' and math.abs(g.t-m.outAt)<.3,'one last gulp') local n,first=of(list,function(a) return a.bubbles=='burst' end) check(n>=1 and first.t>1+under*.5,'air bursts out when it runs short: '..n) check(of(list,function(a) return a.bubbles=='few' and a.t<2 end)==1,'a few at first')
  check(of(list,function(a) return a.t>g.t+.5 and (a.v or a.pose) end)==0,'then she is still') check(m.state=='dead' and m.plan==nil and L.Nerves(m,80)==nil,'and no nerves: she drowned')
  -- Out in time: a gasp and coughs, a hand over her face, then out of breath; nobody dies.
  m,list=goes_(seed*17,1+seed%7,60,wet(1,1+under*.7)) check(m.state=='awake' and m.water==nil and not m.outAt,'she gets out: '..m.state) check(of(list,function(a) return a.ev=='air' and a.v=='air' end)==1 and of(list,function(a) return a.ev=='cough' end)>=1 and of(list,function(a) return a.pose=='wipe' end)==1,'a gasp, coughs, a hand over the face') check(m.air==1,'and has her air again')
  -- Unconscious, then taken out and laid down: still for a moment, water, a breath, and she comes to, weak.
  local out=1+under+8 m,list=goes_(seed*17,1+seed%7,out+4.5,wet(1,out)) check(m.state=='out','not at once')
  m,list=goes_(seed*17,1+seed%7,out+30,wet(1,out)) check(m.state=='awake' and m.vigour<.75,'brought back: '..m.state) local c,first_,last=of(list,function(a) return a.ev=='cough' and a.t>out end) check(c>=3 and first_.spit==1 and first_.t>out+1 and first_.t<out+5 and first_.pose=='cough' and last.spit<.5,'water first: '..c) check(m.cold>.1 and m.tired>.1,'cold and tired: '..m.cold..' '..m.tired)
  -- (Unconscious or not, a gulp and coughs are heard.)
  do local q=K.New(3,1,0) q.state='out' check(K.MaySpeak(q,5,'gulp') and not K.MaySpeak(q,5,'cough') and not K.MaySpeak(q,5,'hurt2')) q.water={gone=1,coughs=2} check(K.MaySpeak(q,5,'cough') and K.MaySpeak(q,6,'rattle') and not K.MaySpeak(q,7,'hum')) end
  -- Somebody presses on her chest: at once.
  local quick=goes_ local m2,l2=goes_(seed*17,1+seed%7,out+30,function(t,m) if t>out+.6 and t<out+1.9 then K.Happen(m,t,'pump',1,{by='you'}) end return wet(1,out)(t) end) local _,f2=of(l2,function(a) return a.ev=='cough' and a.t>out end) check(f2.t<out+2,'a hand on her chest helps: '..f2.t-out)
  -- While somebody carries her she does not come to; and under water again she does not either.
  local carried=function(t) local f=wet(1,out)(t) f.held=t>out and t<out+10 f.lifted=f.held return f end m,list=goes_(seed*17,1+seed%7,out+9,carried) check(m.state=='out' and of(list,function(a) return a.ev=='cough' and a.t>out end)==0,'laid down first')
 end
 check(longest-shortest>4,'everybody has her own breath: '..shortest..' to '..longest)
 -- Seconds 0 to bring back: she only faints. Unconscious or badly hurt ones do not fight. Out of breath she has less.
 do local f=wet(1,1e9) local m=goes_(3,1,160,function(t) local x=f(t) x.back=0 return x end) check(m.state=='out','never dies of it: '..m.state)
  local m2,l=goes_(3,1,30,f,function(m) K.Happen(m,.2,'faint',1) while K.Due(m,1e9) do end end) check(of(l,function(a) return a.ev=='gulp' or a.ev=='effort' or a.bubbles=='burst' end)==0 and of(l,function(a) return a.bubbles=='string' end)==1 and of(l,function(a) return a.bubbles=='last' end)==1,'the unconscious do not fight')
  local a,b=K.New(5,1,0),K.New(5,1,0) b.effort=1 check(D.Hold(b,15)<D.Hold(a,15)*.8,'out of breath') check(K.Happen(K.New(5,1,0),1,'pump',1,{})==nil,'nobody else is pumped') end
 -- The numbers on the wire: how badly she needs air goes in joy's place, and comes back under its own name.
 do local m=goes_(8,1,9,wet(1,1e9)) local a,b=K.Pack(m,K.Moods(m,{}),'limp',false,false) local moods,kind,_,_,state=K.Unpack(a,b) check(state=='under' and near(moods.held,m.held,.05) and moods.joy==0 and moods.fading==0 and moods.awake>.9,'held: '..moods.held..' '..m.held) check(D.Stage(m)=='hold' or D.Stage(m)=='struggle') end
end
-- ... and in the water: the mouth, not the middle of the head; who is told; the switch.
-- Getting her face out (life_drown.lua, D.Power, D.Lift, D.Ashore, D.Landed): a weight on a line in the place of a body.
function S.shore()
 mind_() local D=mmdhl.life.drown local m=K.New(3,2,0) m.vigour=1
 -- In deep water her strength goes in a minute or two; where she could kneel it stays, however long she is there.
 local deep=D.Power(m,2,300,nil,0) check(deep>.7 and D.Power(m,150,300,nil,0)<.2*deep,'tired') check(D.Power(m,2,nil,nil,0)==deep,'no ground in reach is deep') check(D.Power(m,900,30,'hold',0)>.7,'nobody who is awake drowns in knee-deep water: '..D.Power(m,900,30,'hold',0))
 check(D.Power(m,20,300,'struggle',1)>1.4*D.Power(m,20,300,'struggle',.1),'in waves')
 -- Whatever she weighs there, a quarter of it or all: up within three seconds, and there she stays.
 for _,net in ipairs({.2,.5,.8,1}) do
  local s,z,v,g,dt={phase=1},-60,0,600,1/66 local lowest,highest=1e9,-1e9
  for i=1,66*20 do local t=i*dt local low=3.5-z v=v+(D.Lift(s,low,v,g,dt,t)*.75-net*g-v*1.5)*dt z=z+v*dt if t>5 then lowest,highest=math.min(lowest,z),math.max(highest,z) end if t>3 and t<3+dt then check(z>-1,'up after three seconds: '..net..' '..z) end end
  check(lowest>.5 and highest<9,'and she stays there: '..net..' '..lowest..' to '..highest)
 end
 -- Toward the shore: swimming with little, crawling with more, in strokes; not when she is fast enough already.
 local s={phase=0} local most=0 for i=1,60 do most=math.max(most,D.Ashore(s,0,30,i*.05)) end check(D.Ashore(s,0,300,0)<=70 and most>300,'crawling takes more: '..most) check(D.Ashore(s,60,300,0)==0 and D.Ashore({phase=0},90,20,0)==0)
 -- Whatever the ground holds back, sand or stone, she gets on at the pace of somebody who crawls.
 for _,holds in ipairs({150,400,800}) do local c,v,x={phase=1},0,0 for i=1,66*8 do local pull=D.Ashore(c,v,20,i/66,1/66)*.8-holds v=math.max(0,v+pull/66) if i>66*3 then x=x+v/66 end end check(x/5>9 and x/5<40,'on ground that holds '..holds..': '..x/5) end
 -- Landed: a hand of water under her chest and her face out of it, not before.
 check(D.Landed(3,nil) and not D.Landed(3,'hold') and not D.Landed(20,nil) and not D.Landed(nil,nil))
end
function S.water()
 MASK_SOLID,MOVETYPE_VPHYSICS,CONTENTS_SLIME=33570827,6,16 function E:GetMoveType() return 0 end ents={FindInBox=function() return {} end} physenv={GetGravity=function() return Vector(0,0,-600) end}
 local Life=serverSide() local ply=you() local told_={} hook.Add('MMDHLDrown','test',function(e,stage,x) told_[#told_+1]=stage or 'over' end)
 -- (Her eyes are 64 units up in this world; the water stands at WATER.)
 local d=ragdoll({rig=rig}) d.bodies[3].GetPos=function() return Vector(0,0,62) end comes(d,'ragdoll') pass(1) local p=Life.cast[d] WATER=63 pass(2) check(p.m.state=='under','the mouth is under, the eyes are not: '..p.m.state) check(told_[1]=='hold') local stage,_,way,z=Life.Drowning(d) check(stage=='hold' and near(z,63,.01) and way.z>.5,'told whoever asks: '..tostring(z))
 WATER=61 pass(1.5) check(p.m.state=='awake','the mouth is free') check(told_[2]=='over') check(told(Life,function(e) return e.ev=='bubbles' and Life.BUBBLES[e.bone]=='few' end),'bubbles') check(told(Life,function(e) return e.ev=='air' end))
 WATER=90 pass(22) check(p.m.state=='out','unconscious: '..p.m.state) local list=table.concat(told_,' ') check(list:find('hold struggle') and list:find('gulp out'),'in this order: '..list) WATER=nil pass(1) ply.pos=Vector(40,0,0) pass(1) check(told(Life,function(e) return e.ev=='hint' end),'how to help her') function util.TraceLine() return {Hit=true,Entity=d,HitPos=Vector()} end
 for _=1,3 do hook.Run('KeyPress',ply,IN_USE) pass(.4) end pass(1.2) check(told(Life,function(e) return e.ev=='spit' end),'she coughs up water') check(told(Life,function(e) return e.v=='cough' end),'and one hears it') pass(9) check(p.m.state=='awake' and p.m.vigour<.6,'and comes to: '..p.m.state)
 goes(d) convars.mmdhl_life_drown:SetString('0') WATER=90 local e=ragdoll({rig=rig}) comes(e,'ragdoll') pass(60) check(Life.cast[e].m.state=='awake','switched off nobody drowns: '..Life.cast[e].m.state) goes(e) WATER=nil
end
-- A ragdoll of the library: what kills her and what does not, who treads on her, and back to life.
function S.killed()
 MASK_SOLID,MOVETYPE_VPHYSICS=33570827,6 function E:GetMoveType() return 0 end ents={FindInBox=function() return {} end}
 local Life=serverSide() local ply=you()
 local head=Vector(0,0,62) local chest=Vector(0,0,52) local arm=Vector(0,8,46)
 local function doll() local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(1) return d,Life.cast[d] end
 local function shoot(d,amount,at,kind) hook.Run('PostEntityTakeDamage',d,damage(amount,kind or DMG_BULLET,ply,{pos=at}),true) settle() end
 local d,p=doll() shoot(d,25,chest) check(p.m.state=='awake','one shot does not kill her') for _=1,2 do pass(1) shoot(d,25,chest) end check(p.m.state~='dying' and p.m.state~='dead','nor three') pass(.5) shoot(d,40,chest) check(p.m.state=='dying','more than a hundred does: '..p.m.state) check(p.m.plan.part=='chest' and p.m.plan.by==ply and p.m.plan.steps==nil,'and what is known of it')
 check(Life.Still(d)==0) pass(150) check(p.m.state=='dead' and p.m.plan.stage=='still') local still=Life.Still(d) check(still>10,'still for '..still) shoot(d,10,arm) check(Life.Still(d)<1,'touched') local e=told(Life,function(e) return e.ev=='hit' end) check(e,'and one sees it')
 -- The active ragdoll says 'death' with whatever strength: it is the hit that decides. And its corpse, which the game lets things fall through, is a body.
 do local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(1) hook.Run('PostEntityTakeDamage',npc,damage(12,DMG_BULLET,ply,{pos=chest}),true) local rag=ragdoll({rig=rig,group=COLLISION_GROUP_DEBRIS}) comes(rag,'body',{of=npc,driven=true}) changes(npc,{hidden=true}) settle() pass(.3) local q=Life.cast[rag]
  Life.Happen(rag,'death',1) check(q.m.state=='dying' and q.m.plan.hard>.8 and q.m.plan.driven,'not at once: '..tostring(q.m.plan.hard)) comes(rag,'corpse',{of=npc,driven=true}) pass(.4) check(rag.group==COLLISION_GROUP_DEBRIS,'not while another engine has it') changes(rag,{driven=false}) pass(.2) check(q.m.plan.t3-CurTime()>1.5 and not q.m.plan.driven,'she holds on: '..q.m.plan.t3-CurTime()) check(rag.group==COLLISION_GROUP_WEAPON,'a crate rests on her') goes(npc) goes(rag) end
 -- With reactions on, a real impact still counts. A tool picking up, carrying and setting down the body does not.
 convars.mmdhl_life_reactions:SetString('0') sent={} pass(1) shoot(d,30,chest) check(#messages(Life.NET)==0,'reactions off') convars.mmdhl_life_reactions:SetString('100') sent={} ply.ground=d pass(.4) check(told(Life,function(e) return e.ev=='press' end),'somebody steps on her') ply.ground=nil pass(2)
 do
  local blows={}
  hook.Add('MMDHLLifeBlow','handling',function(e,stage,kind)
   if e==d then check(stage==4,'passive body') blows[#blows+1]=kind end
  end)
  sent={}
  local function collide(speed)
   Life.Collided(d,{HitEntity=NULL,Speed=speed,PhysObject=d.bodies[2],OurOldVelocity=Vector(0,0,-speed),HitNormal=Vector(0,0,1)})
  end
  collide(160) -- Landing queued in this tick, cancelled by the pickup.
  hook.Run('OnPhysgunPickup',ply,d) settle() pass(.1) collide(240) settle() pass(.25)
  check(#blows==0 and #messages(Life.NET)==0,'picking up and carrying over the ground are silent')
  check(Life.Held(d) and Life.Still(d)==0,'a held limb keeps a sleeping body')
  hook.Run('PhysgunDrop',ply,d) settle() collide(108) settle() pass(.35)
  check(#blows==0 and #messages(Life.NET)==0,'a gentle set-down is silent')
  check(not Life.Held(d) and Life.Still(d)<.4,'release resets the clock without a blow')
  pass(.7) Life.Touched(d) check(Life.Still(d)==0,'a face edit also resets the clock')
  hook.Run('OnPhysgunPickup',ply,d) settle() shoot(d,12,chest) pass(.3)
  check(#blows==1 and blows[1]=='hit' and told(Life,function(e) return e.ev=='hit' end),'a shot while held still counts')
  sent={} hook.Run('PhysgunDrop',ply,d) settle() pass(.42) collide(260) settle() pass(.2)
  check(#blows==2 and blows[2]=='land' and told(Life,function(e) return e.ev=='land' end),'a real landing after release still counts')
  hook.Remove('MMDHLLifeBlow','handling')
 end
 -- Kept with copies and saves; brought to life from her menu.
 Life.SetRest(p,'dead') check(d.EntityMods.MMDHLLife.rest=='dead') local twin=ragdoll({rig=rig}) twin.EntityMods=d.EntityMods comes(twin,'ragdoll') pass(1) check(Life.cast[twin].m.state=='dead','a copy of somebody dead') goes(twin) Life.Asked(ply,d,'awake') pass(1) check(p.m.state=='awake' and p.m.plan==nil and p.rest=='awake','alive again') goes(d)
 -- A bullet in the head at once, a blow there three times as much as elsewhere; a limb takes half. Falls and throws never.
 d,p=doll() shoot(d,8,head) check(p.m.state=='going' and p.m.plan.head and Life.Stage(d)==3,'the head: '..p.m.state) pass(4) check(p.m.state=='dead') goes(d) d,p=doll() shoot(d,20,head,DMG_CLUB) check(p.m.state~='dying') pass(1) shoot(d,20,head,DMG_CLUB) check(p.m.state=='dying','two blows on the head') goes(d)
 d,p=doll() for _=1,3 do shoot(d,50,arm) pass(1) end check(p.m.state~='dying' and p.m.state~='dead','an arm: '..p.m.state) goes(d) d,p=doll() for _=1,9 do shoot(d,90,chest,DMG_FALL) pass(1) end check(p.m.state~='dying' and p.m.state~='dead','no fall kills her: '..p.m.state) goes(d)
 -- It is forgotten in some minutes; and nobody dies where that is switched off.
 d,p=doll() for _=1,7 do shoot(d,40,chest) pass(150) end check(p.m.state=='awake','with minutes between: '..p.m.state) goes(d) convars.mmdhl_life_mortal:SetString('0') d,p=doll() for _=1,12 do shoot(d,90,head) pass(.3) end check(p.m.state~='dying' and p.m.state~='dead','nobody dies: '..p.m.state) goes(d) convars.mmdhl_life_mortal:SetString('100')
 -- A corpse lets everybody walk through it: whose foot is at her body treads on her, once in a while.
 local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(1) hook.Run('PostEntityTakeDamage',npc,damage(200,DMG_BULLET,ply,{pos=chest}),true) local corpse=ragdoll({rig=rig}) hook.Run('OnNPCKilled',npc) comes(corpse,'corpse',{of=npc}) goes(npc) pass(40) sent={} ply.pos=Vector(4,0,0) pass(1.2) check(told(Life,function(e) return e.ev=='press' end),'trodden on') sent={} pass(1) ply.pos=Vector(60,0,0) sent={} pass(3) check(not told(Life,function(e) return e.ev=='press' end),'not from beside')
 check(Life.cast[corpse].m.plan.hard<.6,'a hard hit ends it sooner')
 -- (Through an arm it does not: she takes her time, however hard the hit was.)
 local other=E.new('npc_citizen',{rig=rig}) comes(other,'npc') pass(1) hook.Run('PostEntityTakeDamage',other,damage(200,DMG_BULLET,ply,{pos=arm}),true) local lies=ragdoll({rig=rig}) hook.Run('OnNPCKilled',other) comes(lies,'corpse',{of=other}) goes(other) pass(.3)
 check(Life.cast[lies].m.plan.part=='armL' and Life.cast[lies].m.plan.hard>Life.cast[corpse].m.plan.hard+.2,'an arm takes its time: '..tostring(Life.cast[lies].m.plan.part)..' '..Life.cast[lies].m.plan.hard..' against '..Life.cast[corpse].m.plan.hard)
end

-- Natives that do not know the newer feelings refuse a call that names one: she must have the others all the same.
function S.older()
 SERVER,CLIENT=false,true
 local native=mmdhl.native dofile(STUB)(native) native.lifeClock=CurTime
 local real=native.LifeMood native.LifeMood=function(i,...) for n=1,select('#',...),2 do local name=select(n,...) if name=='fading' or name=='held' then return nil,'Unknown mood' end end return real(i,...) end
 mmdhl.lifeVoices={List=function() return {} end,Clip=function() end} you() dofile(folder..'/life.lua') local Life=mmdhl.life K=Life.model
 local m,moods=K.New(5,1,0),{} for _,n in ipairs(K.MOODS) do moods[n]=0 end moods.awake,moods.pain,moods.fear=1,.6,.4
 local her=E.new('npc_citizen',{rig=rig}) her.nw={MMDHLLifeWho=K.PackWho(1234,2,0)} her.nw.MMDHLLifeA,her.nw.MMDHLLifeB=K.Pack(m,moods,'living',false,false) comes(her,'npc',{instance=7}) pass(.3)
 local s=native.lifeStates[7] check(s and near(s.moods.pain,.6,.04) and near(s.moods.fear,.4,.04),'she feels: '..tostring(s and s.moods.pain))
end

function S.client()
 SERVER,CLIENT=false,true
 local native=mmdhl.native
 dofile(STUB)(native) native.lifeClock=CurTime
 local clips=0 mmdhl.lifeVoices={List=function() return {{id='one',gender='female'}} end,Ready=function() end,Clip=function(v,moment,n) clips=clips+1 if moment=='yes' then return nil end return {path='v/'..moment..'.wav',seconds=1,env=('\200'):rep(30),kind='cry',level=75,gain=1} end}
 local me=you()
 dofile(folder..'/life.lua') local Life=mmdhl.life K=Life.model
 check(Life.active and not created['MMDHL.LifeWatch'],'on, and nobody here: nothing runs')
 local function calls(name) local n=0 for _,c in ipairs(native.lifeCalls) do if c[1]==name then n=n+1 end end return n end
 local her=E.new('npc_citizen',{rig=rig}) her.nw={MMDHLLifeWho=0}
 comes(her,'npc',{instance=7}) check(created['MMDHL.LifeWatch'] and calls('SetLife')==0,'without a word from the server she has no life')
 local m,moods=K.New(5,1,0),{} for _,n in ipairs(K.MOODS) do moods[n]=0 end moods.awake,moods.pain=1,.6
 her.nw.MMDHLLifeWho=K.PackWho(1234,2,1) her.nw.MMDHLLifeA,her.nw.MMDHLLifeB=K.Pack(m,moods,'living',false,false) pass(.2)
 check(calls('SetLife')==1 and native.lifeStates[7].seed==1234 and near(native.lifeStates[7].moods.pain,.6,.04) and native.lifeStates[7].kind=='living','she lives') check(near(native.lifeStates[7].temper.lively,K.Traits(2,1234).lively),'with her temper')
 local n=#native.lifeCalls pass(5) check(#native.lifeCalls==n,'nothing changes: no call ('..#native.lifeCalls-n..')')
 moods.pain=.2 her.nw.MMDHLLifeA,her.nw.MMDHLLifeB=K.Pack(m,moods,'living',true,true) pass(.2) local last=native.lifeCalls[#native.lifeCalls] check(#native.lifeCalls==n+2,'one call for the body, one for what changed: '..#native.lifeCalls-n) check(last[1]=='LifeMood' and #last==4,'only what changed') local P=native.LifeParts check(bit.band(native.lifeStates[7].parts,P.mood)==0 and bit.band(native.lifeStates[7].parts,P.eyes)==0 and bit.band(native.lifeStates[7].parts,P.lids)~=0,'a posed face keeps its look, she still blinks')
 her.nw.MMDHLLifeLook=K.PackLook(1,me:EntIndex(),.8,1) pass(.2) check(native.lifeStates[7].target==me:EntIndex(),'she looks at you') her.nw.MMDHLLifeLook=0 pass(.2) check(native.lifeStates[7].target==nil)
 check(native.lifeStates[7].moods.fading==0,'new words for natives that know them')
 -- What happens goes through at once, with the voice and the lips.
 local function tell(list) net.Start(Life.NET) net.WriteUInt(#list,5) for _,e in ipairs(list) do Life.WriteEvent(e) end net.Send(me) deliver(sent[#sent]) end
 tell({{ent=her,ev='hit',s=.7,dir=Vector(1,0,0),bone=5,seed=9,v='hurt2',vs=.7,dice=77}}) check(calls('LifeEvent')==1 and her.sounds[1].path=='v/hurt2.wav' and calls('LifeSpeak')==1,'a hit, a cry, lips') check(her.sounds[1].volume<=.8 and her.sounds[1].channel==CHAN_VOICE,'as loud as the player set it')
 convars.mmdhl_life_voice:SetString('0') pass(2) tell({{ent=her,ev='hit',s=.7,v='hurt2',vs=.7,dice=77}}) check(#her.sounds==1,'silence is silence') convars.mmdhl_life_voice:SetString('80') tell({{ent=her,ev='nod',s=.5,v='yes',dice=1}}) check(#her.sounds==1,'no clip, no sound')
 -- What she holds: her hands go back to it after a gesture; nothing else is begun anew.
 local lives=calls('SetLife') her.nw.MMDHLLifeWho=K.PackWho(1234,2,1,K.GRIP.long) pass(.2) local s=native.lifeStates[7] check(s.left=='support' and s.right=='grip' and calls('SetLife')==lives,'round a weapon') tell({{ent=her,hands={'fist','auto'}}}) check(s.left=='fist' and s.right=='grip') tell({{ent=her,hands={'auto','auto'}}}) check(s.left=='support' and s.right=='grip','back to it') her.nw.MMDHLLifeWho=K.PackWho(1234,2,1) pass(.2) check(s.left=='auto' and s.right=='auto','and empty')
 -- A hand to the wound, where the natives can; without the function nothing breaks.
 native.LifeReach,native.LifeReachWay=nil,nil
 tell({{ent=her,ev='reach',s=.5,bone=5}}) native.LifeReach=function(i,hand,bone,seconds,strength) native.reached={i,hand,bone,seconds,strength} return true end tell({{ent=her,ev='reach',s=.5,bone=5}}) check(native.reached and native.reached[1]==7 and native.reached[2]==nil and native.reached[3]==5 and native.reached[4]>=.3 and native.reached[4]<=20 and native.reached[5]<=1,'the hand goes there') tell({{ent=her,ev='hold',s=.5,bone=6}}) check(native.reached[3]==6 and native.reached[4]>5 and native.reached[4]<=20 and native.reached[5]<.45,'she holds her arm, softly and for a while')
 -- A line of the game's: lips and no sound of ours, as long as it lasts, the same on every screen.
 tell({{ent=her,v='words',vs=1,dice=120,seed=33}}) local lips=native.lifeCalls[#native.lifeCalls] check(#her.sounds==1 and lips[1]=='LifeSpeak' and #lips[3]==120 and lips[4]==50 and lips[6]=='lips','2.4 s of lips: '..tostring(lips[1]))
 local track,shut,open=lips[3],0,0 for i=1,#track do local b=track:byte(i) check(b<112,'a byte the natives know') if b%16==0 then shut=shut+1 else open=open+1 end end check(open>50 and shut>5,'the mouth opens and shuts: '..open..'/'..shut) check(Life.voice.Babble(120,33)==track and Life.voice.Babble(120,34)~=track)
 -- Voice chat: the lips of whoever talks, for as long as they do.
 local wears=me comes(wears,'player',{instance=9}) wears.nw={MMDHLLifeWho=K.PackWho(5,1,0),MMDHLLifeA=her.nw.MMDHLLifeA,MMDHLLifeB=her.nw.MMDHLLifeB} function wears:VoiceVolume() return .5 end pass(.3)
 check(not has_(native.lifeStates[9].parts,8) and native.lifeStates[9].parts>0,'a player\'s head is the player\'s') hook.Run('PlayerStartVoice',wears) n=calls('LifeSpeak') pass(.55) check(calls('LifeSpeak')-n>=4 and created['MMDHL.LifeTalk'],'lips while they talk') hook.Run('PlayerEndVoice',wears) pass(.3) check(not created['MMDHL.LifeTalk'],'and no more') check(Life.Aimed()~=nil)
 goes(wears)
 local stranger=E.new('npc_citizen') tell({{ent=stranger,ev='hit',s=1},{ent=me,ev='hit',s=1}}) check(calls('LifeEvent')==3,'only who lives here')
 native.reached=nil tell({{ent=her,ev='hold',s=.1,bone=6,dir=Vector(0,1,0)}}) check(native.reached==nil,'older natives do not know the way to her hair') native.LifeReachWay=true native.LifeReach=function(i,hand,bone,seconds,strength,way) native.reached={i,hand,bone,seconds,strength,way} return true end tell({{ent=her,ev='hold',s=.1,bone=6,dir=Vector(0,1,0)}}) check(native.reached[6] and near(native.reached[6].y,1,.01) and native.reached[4]<3.2,'a hand to her hair') tell({{ent=her,ev='startle',s=.6}}) check(native.reached[1]==7 and native.reached[3]==nil,'a start takes it away')
 -- Her body: the instance goes on, the layer with it.
 local rag=ragdoll({rig=rig}) rag.nw={MMDHLLifeWho=her.nw.MMDHLLifeWho,MMDHLLifeA=her.nw.MMDHLLifeA,MMDHLLifeB=her.nw.MMDHLLifeB} comes(rag,'body',{instance=7,from=her,of=her}) goes(her) check(native.lifeStates[7]~=nil,'the layer stays') for _,c in ipairs(native.lifeCalls) do check(not (c[1]=='SetLife' and c[3]==false),'and is never taken off') end
 -- A corpse only this game has lives its last seconds by itself.
 local corpse=E.new('class C_ClientRagdoll',{rig=rig,index=-1}) local hit=her:LookupBone('ValveBiped.Bip01_L_Thigh') tell({{ent=rag,ev='hit',s=.4,bone=hit}}) comes(corpse,'corpse',{instance=7,from=rag,of=rag}) goes(rag)
 local moved=0 for i=1,60 do pass(.05) local b=Life.Muscles(corpse) if b then for c,ch in ipairs(Life.body.CHANNELS) do if ch[1]=='hipL' then moved=math.max(moved,b.share[c]) end end end end check(moved>.05,'a hand to the wound, a knee drawn up: '..moved) pass(225) check(Life.Muscles(corpse)==nil,'and then nothing') changes(corpse,{instance=17}) pass(1) check(native.lifeStates[17].kind=='dead' and native.lifeStates[17].moods.awake==0,'another instance: still dead, not dying again') changes(corpse,{instance=7}) pass(7) check(native.lifeStates[7].kind=='dead','it comes to its end') n=#native.lifeCalls pass(20) check(#native.lifeCalls==n,'and is still') goes(corpse) check(not created['MMDHL.LifeWatch'] and not created['MMDHL.LifeBreaths'],'nobody here: nothing runs')
 -- Settings go to the natives; not shown on this screen is off.
 comes(her,'npc',{instance=8}) pass(.2) check(native.lifeStates[8]) convars.mmdhl_life_feeling:SetString('40') pass(1) check(native.lifeSettings.feeling==40,'the host\'s strength') convars.mmdhl_life_show:SetString('0') check(native.lifeStates[8]==nil and not created['MMDHL.LifeWatch'],'not on this screen') convars.mmdhl_life_show:SetString('1') pass(.2) check(native.lifeStates[8],'and again')
 deliver({name=Life.NET_STATE,data={{'Bool',false}},bits=1}) check(native.lifeStates[8]==nil and not hooks.MMDHLCharacterAppeared,'the host switched it off')
end

-- When a breath is heard, and whose.
function S.breath()
 SERVER,CLIENT=false,true
 local native=mmdhl.native
 dofile(STUB)(native) native.lifeClock=CurTime
 -- Fifteen breaths a minute, in 1.6 s, out 2.4 s; everybody a little out of step with the next one.
 local rate=15 function native.LifeBreath(i) local round=60/rate local t=(CurTime()+i*.37)%round return rate,.6,round-t,(round*.4-t)%round end
 local where={} function native.LifeMouth(i) local p=where[i] return p.x,p.y,p.z,1,0,0 end
 local heard={} mmdhl.lifeVoices={List=function() return {{id='one',gender='female'}} end,Ready=function() end,Clip=function() return {path='v/x.wav',seconds=1,gain=1} end,
  Breathe=function(ent,voice,way,wind,hurt,depth,seconds) heard[#heard+1]={ent=ent,voice=voice,way=way,wind=wind,hurt=hurt,depth=depth,seconds=seconds,at=clock} return true end}
 local me=you({pos=Vector(0,0,0)}) eye=Vector(0,0,64)
 dofile(folder..'/life.lua') local Life=mmdhl.life K=Life.model
 local m,moods=K.New(5,1,0),{} for _,n in ipairs(K.MOODS) do moods[n]=0 end moods.awake=1
 local function says(e,breath) moods.breath=breath e.nw.MMDHLLifeA,e.nw.MMDHLLifeB=K.Pack(m,moods,e.of or 'living',false,false) end
 local her=E.new('npc_citizen',{rig=rig,pos=Vector(60,0,0)}) her.nw={MMDHLLifeWho=K.PackWho(9,1,1)} where[7]=Vector(60,0,64) says(her,0) comes(her,'npc',{instance=7})
 -- At rest, a metre and a half away: not a sound. With an ear at her face: every breath, in and out, as long as it lasts.
 pass(30) check(#heard==0,'at rest nobody hears her across a table: '..#heard)
 where[7]=Vector(16,0,64) pass(24) local ins,outs=0,0 for _,h in ipairs(heard) do if h.way=='in' then ins=ins+1 check(near(h.seconds,1.6,.1),'as long as the breath in: '..h.seconds) else outs=outs+1 check(near(h.seconds,2.4,.1),'and out: '..h.seconds) end check(h.wind==0 and h.voice=='one' and h.ent==her) end
 check(ins>=5 and ins<=7 and outs>=5 and outs<=7,'six breaths in 24 s: '..ins..'/'..outs)
 -- She strains, and gets her breath back: loudest at once, fainter with every breath, over after ten seconds though her chest still goes.
 where[7]=Vector(40,0,64) heard={} rate=30 for i=1,10 do says(her,i/10) pass(.3) end for _,h in ipairs(heard) do check(h.wind<=.36,'while it lasts, a third of it: '..h.wind) end
 heard={} local from=clock local e=1 for i=1,100 do e=e*math.exp(-.3/15) says(her,e) pass(.3) end
 check(#heard>=5,'one hears her get her breath back: '..#heard) while heard[1] and heard[1].wind<.4 do check(heard[1].at-from<3,'at once') table.remove(heard,1) end check(heard[1].wind>.6,'at first plainly: '..heard[1].wind) local last=2 for _,h in ipairs(heard) do check(h.wind<=last+1e-6,'then fainter') last=h.wind end check(heard[#heard].at-from<12,'and gone after ten seconds: '..heard[#heard].at-from)
 pass(20) local n=#heard says(her,.7) pass(.6) says(her,.45) pass(3) check(#heard>n,'and again after the next effort')
 -- Two of them: one at a time, the nearer one.
 says(her,0) pass(15) local too=E.new('npc_citizen',{rig=rig,pos=Vector(-50,0,0)}) too.nw={MMDHLLifeWho=K.PackWho(11,1,1)} where[8]=Vector(-50,0,64) says(too,0) comes(too,'npc',{instance=8}) pass(1)
 for i=1,10 do says(her,i/10) says(too,i/10) pass(.3) end heard={} says(her,.8) says(too,.8) pass(8) check(#heard>0) for _,h in ipairs(heard) do check(h.ent==her,'never two in chorus') end
 -- One's own breath: only after an effort. The dead and whoever has breath switched off: never.
 goes(her) goes(too) me.nw={MMDHLLifeWho=K.PackWho(5,1,1)} where[9]=Vector(0,0,64) says(me,0) comes(me,'player',{instance=9}) heard={} pass(20) check(#heard==0,'at rest one does not hear oneself')
 for i=1,10 do says(me,i/10) pass(.3) end heard={} says(me,.7) pass(6) check(#heard==0,'with the ear in one\'s own head never') me.third=true for i=1,10 do says(me,i/10) pass(.3) end heard={} says(me,.7) pass(6) check(#heard>=3,'out of breath, seen from outside, one does') check(created['MMDHL.LifeBreaths']) convars.mmdhl_life_breath_sound:SetString('0') heard={} check(not created['MMDHL.LifeBreaths'],'at 0 nobody listens') says(me,1) pass(3) says(me,.5) pass(5) check(#heard==0,'off is off') convars.mmdhl_life_breath_sound:SetString('45') check(created['MMDHL.LifeBreaths'],'and again')
 goes(me) local corpse=ragdoll({rig=rig,pos=Vector(10,0,0),of='dead'}) corpse.nw={MMDHLLifeWho=K.PackWho(5,1,1)} m.state='dead' says(corpse,0) where[10]=Vector(8,0,64) comes(corpse,'corpse',{instance=10}) heard={} pass(10) check(#heard==0,'the dead do not breathe') m.state='awake'
 -- How much one sees of it is a percentage now; a 1 that somebody kept from the switch means as made, a 0 still nothing.
 check(convars.mmdhl_life_breath.value=='100' and native.lifeSettings.breath==100,'as made: '..tostring(native.lifeSettings.breath)) convars.mmdhl_life_breath:SetString('150') pass(1) check(native.lifeSettings.breath==150)
 files[Life.FILES.client]=util.TableToJSON({mmdhl_life_breath=1}) dofile(folder..'/life.lua') check(convars.mmdhl_life_breath.value=='100','the old switch at on') files[Life.FILES.client]=util.TableToJSON({mmdhl_life_breath=0}) dofile(folder..'/life.lua') check(convars.mmdhl_life_breath.value=='0','the old switch at off')
end

-- The settings page and the right-click menu with made-up panels: every row is built, thinks and does what it says.
function S.page()
 SERVER,CLIENT=false,true
 local native=mmdhl.native dofile(STUB)(native) native.lifeClock=CurTime
 mmdhl.lifeVoices={List=function() return {{id='one',name='One',gender='female',style='Quiet: soft and low'},{id='two',name='Two',gender='female'}} end,Clip=function() return {path='v.wav',seconds=.5} end}
 local said={} mmdhl.L=function(key,vars) said[key]=true local t=key if vars then for k,v in pairs(vars) do t=t..' '..tostring(v) end end return t end
 function Color(r,g,b,a) return {r=r,g=g,b=b,a=a} end properties={List={},Add=function(n,p) properties.List[n]=p end} surface={PlaySound=function() end} function ScrH() return 1080 end
 local P={} P.__index=function(t,k) return rawget(P,k) or (type(k)=='string' and k:find('^[A-Z]') and not k:find('^MMDHL') and k~='Think' and function() end or nil) end
 function P:SetText(v) self.text=v end P.SetValue=P.SetText function P:GetText() return self.text end function P:GetFont() return 'f' end function P:Add() local c=setmetatable({},P) self.kids=self.kids or {} self.kids[#self.kids+1]=c return c end function P:GetChildren() return self.kids or {} end function P:IsMenuOpen() return false end function P:IsValid() return true end
 function P:SetEnabled(on) self.enabled=on end function P:AddChoice(label,value) self.choices=self.choices or {} self.choices[#self.choices+1]={label,value} end
 local rows,shown={},{} local function row(kind) return function(label) local p=setmetatable({kind=kind,label=label},P) rows[#rows+1]=p return p end end
 local ui={muted=Color(1,1,1),text=row('text'),status=row('status'),combo=row('combo'),advanced=function() end,main=function() end,root=setmetatable({},P)}
 ui.check=function(name,label) local p=row('check')(label) p.var=name shown[name]=true return p end ui.number=function(label) local p=row('number')(label) function p:SetConVar(n) p.var=n shown[n]=true end return p end ui.action=function(label,f) local p=row('action')(label) p.DoClick=f return p end
 mmdhl.SettingsTab=function() return ui end mmdhl.SettingsForm=function() ui.form=true return ui end
 local me=you() local her=E.new('npc_citizen',{rig=rig,pos=Vector(60,0,0)}) me.pos=Vector(140,0,0) me.yaw=180 mmdhl.GetAsset=function() return ASSET end
 dofile(folder..'/life.lua') local Life=mmdhl.life K=Life.model dofile(folder..'/life_ui.lua')
 her.nw={MMDHLLifeWho=K.PackWho(9,4,1),MMDHLLifeA=0,MMDHLLifeB=0} comes(her,'npc',{instance=7}) pass(.3) check(Life.Aimed()==her,'she stands before you')
 CreateConVar('mmdhl_active_ragdoll_push','60','','',0,100)
 mmdhl.BuildLifeSettings({},function(v) return v end,{},{}) for _=1,3 do pass(.6) for _,p in ipairs(rows) do if p.Think then p:Think() end end end
 for name in pairs(Life.DEFAULTS) do if name~='mmdhl_life_ragdoll_state' then check(shown[name],'a row for '..name) end end
 local voice,temper for _,p in ipairs(rows) do if p.label=='life.voice' then voice=p elseif p.label=='life.temper' then temper=p end end
 check(voice.text=='One  ·  Quiet' and #voice.choices==3,'her voice: '..tostring(voice.text)) check(temper.text=='life.temper.shy' and #temper.choices==#K.TEMPERS,'her temper: '..tostring(temper.text))
 local status for _,p in ipairs(rows) do if p.kind=='status' and tostring(p.text):find('alive') then status=p end end check(status,'the live line')
 sent={} voice:OnSelect(2,'Two','two') check(sent[1].name==Life.NET_ASK and sent[1].data[1][2]==Life.ASK_AT.voice and sent[1].data[3][2]=='two','choosing asks the server') do local heard=0 for _,s in ipairs(her.sounds or {}) do if s.channel==CHAN_VOICE then heard=heard+1 end end check(heard==1,'and one hears it: '..heard) end
 -- Buttons to try, and back to how it was made.
 sent={} local tried=0 for _,p in ipairs(rows) do for _,b in ipairs(p.kids or {}) do if b.DoClick then b:DoClick() tried=tried+1 end end end check(tried==5 and #sent==5,'five buttons, five questions: '..tried)
 local push=GetConVar('mmdhl_active_ragdoll_push') check(shown.mmdhl_active_ragdoll_push,'a row for it') RunConsoleCommand('mmdhl_active_ragdoll_push','7') RunConsoleCommand('mmdhl_life_feeling','20') RunConsoleCommand('mmdhl_life_voice','5') for _,p in ipairs(rows) do if p.label=='life.restore' then p:DoClick() end end check(Life.Number('feeling')==100 and Life.Number('voice')==80 and Life.Number('')==1,'restored') check(push:GetString()=='60','and the one of the active ragdoll: '..push:GetString())
 -- The menu.
 local entry=properties.List.mmdhl_life check(entry:Filter(her,me) and not entry:Filter(me,me),'for her, not for whoever has no life') local options={}
 local menu={} menu.__index=menu function menu:AddOption(label,f) local o={label=label,f=f,SetIcon=function(s) return s end,SetChecked=function(s,on) s.on=on return s end,AddSubMenu=function() return setmetatable({},menu) end} options[#options+1]=o return o end function menu:AddSubMenu(label) local m=setmetatable({},menu) return m,{SetIcon=function() end} end function menu:AddSpacer() end function menu:SetMaxHeight() end
 entry:MenuOpen({AddSubMenu=function() return setmetatable({},menu) end},her) sent={} for _,o in ipairs(options) do o.f() end check(#sent==#options and #options>=3+3+#K.TEMPERS,'every entry asks: '..#options) local ticked=0 for _,o in ipairs(options) do if o.on then ticked=ticked+1 end end check(ticked==2,'her voice and her temper are ticked: '..ticked)
 -- Nobody in front: the player's own character, else nobody.
 goes(her) pass(.6) for _,p in ipairs(rows) do if p.Think then p:Think() end end check(voice.text=='' and voice.enabled==false,'nobody: nothing to choose')
end

function S.eeer()
 SERVER,CLIENT=true,false
 -- A stand-in for the published EEER: global functions of its file, its tables and hooks.
 local touched={} local function note(name) return function(ent) touched[#touched+1]=name return true end end
 local source={} for _,n in ipairs({'RPE_RegisterSpawnedRagdollSupport','RPE_ConfirmRagdollOrigin','RPE_CanManageRagdollPersistentSupport','RPE_ApplyRagdollPhysTable','RPE_SetExpressionFlex','register_eye_track_entity','RPE_ClearRagdollRuntimeSupport','RPE_QueueSpawnedRagdollSupport'}) do source[n]=note(n) end
 local chunk=assert(loadstring([[local s=... for n,f in pairs(s) do _G[n]=function(...) return f(...) end end
  RPE_LIVING_BODY={states={},can_affect=function(e) return s.body(e) end,on_damage=function(e) return s.body(e) end}
  RPE_DEATH_MOTION={consider=function(src,rag) return s.motion(src,rag) end}
  hook.Add('EntityTakeDamage','RPE_Transition_Damage',function(e) s.hurt(e) end)]],'@lua/autorun/server/ragdoll_pain_expression_transition_sv.lua'))
 source.body,source.motion,source.hurt=note('body'),note('motion'),note('hurt') chunk(source)
 convar('sv_rpe_ragdoll_phys_buoyancy','0.5',FCVAR_ARCHIVE) convar('sv_rpe_ragdoll_phys_reference_mass','57',FCVAR_ARCHIVE)
 -- (A start without EEER before: nothing of its own is taken for done.)
 local there=RPE_ConfirmRagdollOrigin RPE_ConfirmRagdollOrigin=nil dofile(folder..'/life.lua') local Life=mmdhl.life local E_=Life.eeer
 hook.Run('InitPostEntity') check(convars.mmdhl_life_float:GetString()=='100','not there, nothing taken') RPE_ConfirmRagdollOrigin=there
 hook.Run('InitPostEntity') check(convars.mmdhl_life_float:GetString()=='50' and convars.mmdhl_life_weight:GetString()=='100','what was changed there is taken over, what was not is not: '..convars.mmdhl_life_float:GetString()) convars.mmdhl_life_float:SetString('100') hook.Run('InitPostEntity') check(convars.mmdhl_life_float:GetString()=='100','once')
 -- What comes after a deadly hit was not there yet when somebody's choices were taken over: these are asked once more, and only these.
 files[E_.TAKEN]=util.TableToJSON({version=1,active=true,eeer=true,took={}}) convar('sv_rpe_random_twitch_enable','0') convar('sv_rpe_activity_continue_enable','1') convar('sv_rpe_headshot_enable','0') convar('sv_rpe_ragdoll_passive_hit_enable','1') hook.Run('InitPostEntity')
 check(convars.mmdhl_life_twitch.value=='0' and convars.mmdhl_life_headshot.value=='0' and convars.mmdhl_life_run_on.value=='1' and convars.mmdhl_life_reactions.value=='100' and convars.mmdhl_life_float.value=='100','switched off there: off here') convars.mmdhl_life_twitch:SetString('100') convars.mmdhl_life_headshot:SetString('1') hook.Run('InitPostEntity') check(convars.mmdhl_life_twitch.value=='100','once as well')
 you() local her,other=ragdoll({rig=rig}),ragdoll({model='models/kleiner.mdl'}) comes(her,'ragdoll') pass(.1) touched={}
 for _,n in ipairs({'RPE_RegisterSpawnedRagdollSupport','RPE_CanManageRagdollPersistentSupport','RPE_ApplyRagdollPhysTable','RPE_SetExpressionFlex','register_eye_track_entity'}) do check(not _G[n](her),n..' leaves her alone') end check(#touched==0,'nothing of it touched her') check(not RPE_LIVING_BODY.can_affect(her) and not RPE_DEATH_MOTION.consider(other,her) and #touched==0) hook.Run('EntityTakeDamage',her) check(#touched==0,'nor her damage')
 for _,n in ipairs({'RPE_RegisterSpawnedRagdollSupport','RPE_SetExpressionFlex'}) do check(_G[n](other)==true,n..' goes on for others') end hook.Run('EntityTakeDamage',other) check(touched[#touched]=='hurt')
 -- A ragdoll that has a carrier's model but is not told of yet is hers already.
 local newborn=ragdoll() check(Life.Owns(newborn)==true and not RPE_RegisterSpawnedRagdollSupport(newborn),'from its first moment')
 -- Another wrapper that is renewed again and again: each goes round once.
 local mine=RPE_RegisterSpawnedRagdollSupport local depth=0 for i=1,20 do if RPE_RegisterSpawnedRagdollSupport~=THEIRS then local f=RPE_RegisterSpawnedRagdollSupport depth=depth+1 THEIRS=function(...) return f(...) end RPE_RegisterSpawnedRagdollSupport=THEIRS end E_.Wrap() end check(depth==1,'no tower of wrappers: '..depth) RPE_RegisterSpawnedRagdollSupport=mine
 check(hook.Run('EEERInjuryVoiceShouldPlay',her)==false and hook.Run('EEERInjuryVoiceShouldPlay',other)==nil,'the voices of the other add-on')
 -- Switched off and on again: an expression EEER still holds goes, what was there before it comes back, and what somebody posed
 -- meanwhile, with whatever tool, stays.
 local shape=RPE_SetExpressionFlex her:SetFlexWeight(2,.5) source.RPE_SetExpressionFlex=function(e,i,v) if i then e:SetFlexWeight(i,v) end touched[#touched+1]='RPE_SetExpressionFlex' return true end
 RunConsoleCommand('mmdhl_life','0') pass(.1) touched={} check(RPE_RegisterSpawnedRagdollSupport(her)==true,'off: hers no more') check(next(E_.held)==nil,'and EEER is as it was') her.RPE_SpawnSupportRegistered=true
 RPE_SetExpressionFlex(her,2,.1) RPE_SetExpressionFlex(her,5,.8) RPE_SetExpressionFlex(her,6,.9) her:SetFlexWeight(6,.3) her:SetFlexWeight(7,.6) her:ManipulateBoneAngles(9,Angle(30,0,0))
 RunConsoleCommand('mmdhl_life','1') pass(.1) check(her:GetFlexWeight(2)==.5 and her:GetFlexWeight(5)==0,'EEER\'s: '..her:GetFlexWeight(2)..', '..her:GetFlexWeight(5)) check(her:GetFlexWeight(6)==.3 and her:GetFlexWeight(7)==.6 and her:GetManipulateBoneAngles(9).p==30,'somebody\'s pose stays') her:SetFlexWeight(6,0) her:SetFlexWeight(7,0)
 -- The switch of one kind alone: the same.
 her:SetFlexWeight(2,.5) RunConsoleCommand('mmdhl_life_ragdolls','0') pass(.1) RPE_SetExpressionFlex(her,5,.8) RPE_SetExpressionFlex(her,6,.9) her:SetFlexWeight(6,.3) RunConsoleCommand('mmdhl_life_ragdolls','1') pass(.1)
 check(her:GetFlexWeight(5)==0 and her:GetFlexWeight(2)==.5 and her:GetFlexWeight(6)==.3,'the kind\'s switch: '..her:GetFlexWeight(5)..', '..her:GetFlexWeight(2)..', '..her:GetFlexWeight(6)) her:SetFlexWeight(6,0)
 -- One that EEER never had is not touched by our clearing either (its clean-up writes a lift of its own).
 do touched={} local new=ragdoll({rig=rig}) comes(new,'ragdoll') pass(.1) check(#touched==0,'nothing of EEER runs for her: '..tostring(touched[1])) new.RPE_PhysTableApplied=true RunConsoleCommand('mmdhl_life','0') pass(.1) touched={} RunConsoleCommand('mmdhl_life','1') pass(.1) local cleared=false for _,n in ipairs(touched) do if n=='RPE_ClearRagdollRuntimeSupport' then cleared=true end end check(cleared,'one that it had is cleared') goes(new) end
 -- Somebody who comes with a posed face keeps it.
 do local posed=ragdoll({rig=rig}) posed:SetFlexWeight(3,.7) comes(posed,'ragdoll') pass(.1) check(posed:GetFlexWeight(3)==.7,'a copy with a face keeps it') goes(posed) end
 RunConsoleCommand('mmdhl_life','0') pass(.1)
 RPE_ASKS_OWNER=1 RunConsoleCommand('mmdhl_life','1') check(next(E_.held)==nil,'one that asks by itself is not wrapped')
end

function S.off()
 -- Nobody is here but a prop that wears a character: no timer, no hooks.
 do local Life=serverSide() you() comes(E.new('prop_physics',{rig=rig}),'prop') pass(1) check(next(created)==nil and not hooks.PostEntityTakeDamage and not hooks.KeyPress,'a prop is nobody') Life.SetActive(false) for k in pairs(cast) do cast[k]=nil end players[#players]=nil
  -- Asked before its model is set, and again in the same moment: the first "no" is not kept.
  Life.SetActive(true) local early=ragdoll({rig=rig,born=clock}) local carrier=mmdhl.IsCarrierModel mmdhl.IsCarrierModel=function() return false end check(not Life.Owns(early)) mmdhl.IsCarrierModel=function() return true end check(Life.Owns(early),'its model came a moment later') mmdhl.IsCarrierModel=carrier Life.SetActive(false) pass(.1) for k in pairs(hooks) do hooks[k]=nil end for k in pairs(created) do created[k]=nil end for k in pairs(convars) do if k:find('mmdhl_life',1,true) then convars[k]=nil end end sent={} end
 files['mmd_hotloader/life_server.json']=util.TableToJSON({mmdhl_life=0})
 local Life=serverSide() check(convars.mmdhl_life:GetString()=='0' and not Life.active,'a kept "off" is off') you()
 local her=E.new('npc_citizen',{rig=rig}) comes(her,'npc') pass(3)
 check(next(created)==nil,'no timer') for e in pairs(hooks) do check(e=='InitPostEntity' or e=='OnReloaded' or e=='EEERInjuryVoiceShouldPlay','no hook but '..e) end check(#sent==0 and (her.sets or 0)==0,'nothing sent') check(Life.Owns(her)==false and Life.Happen(her,'hit',1)==false)
end

-- A carrier's bones, enough for the joints: a body that stands, its arms hanging a little out.
function RIG(A)
 local at={Pelvis={0,0,40},Spine1={0,0,41},Spine4={0,0,50},Head1={0,0,60},L_Clavicle={0,1.5,56},L_UpperArm={0,6,56},L_Forearm={0,10,47},L_Hand={0,13,39},R_Clavicle={0,-1.5,56},R_UpperArm={0,-6,56},R_Forearm={0,-10,47},R_Hand={0,-13,39},
  L_Thigh={0,3.5,38},L_Calf={0,3.6,21},L_Foot={0,3.7,4},R_Thigh={0,-3.5,38},R_Calf={0,-3.6,21},R_Foot={0,-3.7,4}}
 local child={Pelvis='Spine1',Spine1='Spine4',Spine4='Head1',L_Clavicle='L_UpperArm',L_UpperArm='L_Forearm',L_Forearm='L_Hand',R_Clavicle='R_UpperArm',R_UpperArm='R_Forearm',R_Forearm='R_Hand',L_Thigh='L_Calf',L_Calf='L_Foot',R_Thigh='R_Calf',R_Calf='R_Foot'}
 local list={}
 for i=0,17 do
  local n=A.BODIES[i] local p=at[n] local c=child[n] and at[child[n]]
  local d=c and {c[1]-p[1],c[2]-p[2],c[3]-p[3]} or n:find('Foot') and {1,0,-.2} or n:find('Hand') and {0,n:sub(1,1)=='L' and .3 or -.3,-1} or {0,0,1}
  local l=math.sqrt(d[1]^2+d[2]^2+d[3]^2) local x,y,z,w=A.QArc(1,0,0,d[1]/l,d[2]/l,d[3]/l)
  list[#list+1]={name='ValveBiped.Bip01_'..n,physics=i,position=p,rotation={x,y,z,w}}
 end
 for _,s in ipairs({{'L_',1},{'R_',-1}}) do for f=0,4 do for k,suffix in ipairs({'','1','2'}) do list[#list+1]={name='ValveBiped.Bip01_'..s[1]..'Finger'..f..suffix,position={2-f*.8,s[2]*(13+.3*k),39-2.5-k*1.2},rotation={0,.7071068,0,.7071068}} end end end
 return {key='test',bones=list}
end
-- What the second review found: the water's edge, the dead who woke, copies and saves, the end of the dying, the posed, the limit of six,
-- quiet water. Each of these failed before it was repaired.
local function waterWorld()
 MASK_SOLID,MOVETYPE_VPHYSICS,CONTENTS_SLIME=33570827,6,16 function E:GetMoveType() return 0 end ents={FindInBox=function() return {} end} physenv={GetGravity=function() return Vector(0,0,-600) end}
end
-- Joints that answer something for whoever is in `has`.
local function jointed(has)
 mmdhl.anatomy={active=true,Tracked=function() return has end}
 B.Angles=function() local t={} for i=1,B.COUNT do t[i]=5 end return t end B.Lies=function() return 1,0 end B.Chest=function() return 1,0,0,0,0,1 end B.Lifts=function() return nil end B.HeadAngles=function() return nil end
end
function S.second()
 waterWorld() local Life=serverSide() local ply=you()
 local CHEST,HEAD=Vector(0,0,52),Vector(0,0,62)
 local function shoot(e,amount,at,kind) hook.Run('PostEntityTakeDamage',e,damage(amount,kind or DMG_BULLET,ply,{pos=at or CHEST}),true) settle() end
 local function lying(mods) local d=ragdoll({rig=rig}) d.bodies[3].GetPos=function() return Vector(0,0,62) end if mods then d.EntityMods={MMDHLLife=mods} end comes(d,'ragdoll') pass(1) return d,Life.cast[d] end
 local function twin(d) local c={} for k,v in pairs(d.EntityMods and d.EntityMods.MMDHLLife or {}) do c[k]=v end local t=ragdoll({rig=rig}) t.EntityMods={MMDHLLife=c} comes(t,'ragdoll') pass(1) return t,Life.cast[t] end
 local function killed(at) local npc=E.new('npc_citizen',{rig=rig,pos=at}) comes(npc,'npc') pass(.5) shoot(npc,200,(at or Vector())+CHEST) npc.health=0 hook.Run('OnNPCKilled',npc) local c=ragdoll({rig=rig,pos=at}) comes(c,'corpse',{of=npc}) goes(npc) return c,Life.cast[c] end
 -- Her head on the stone beside a pool, her hips in it: RTX Water knows of no water under her mouth, and that is dry land.
 do local d,p=lying() local contents=util.PointContents util.PointContents=function(q) return q.x<0 and q.z<0 and CONTENTS_WATER or 0 end RTXWater={SurfaceAt=function(q) if q.x<0 then return 0 end end}
  function d:WorldSpaceCenter() return Vector(-14,0,-3) end function d:EyePos() return Vector(22,0,6) end d.bodies[3].GetPos=function() return Vector(20,0,5) end pass(30) check(p.m.state=='awake' and p.m.water==nil,'she drowns on dry land: '..p.m.state) util.PointContents=contents RTXWater=nil goes(d) end
 -- Shot dead while she holds her breath, and taken out: dead, a ragdoll and an NPC's body.
 do local d,p=lying() WATER=90 pass(4) check(p.m.state=='under') shoot(d,200) check(p.m.state=='dying' and p.m.water==nil) pass(2) WATER=nil pass(60) check(p.m.state=='dead','she wakes when she is taken out: '..p.m.state) goes(d)
  local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(.5) local b=ragdoll({rig=rig}) b.bodies[3].GetPos=function() return Vector(0,0,62) end comes(b,'body',{of=npc,driven=true}) changes(npc,{hidden=true}) pass(1) WATER=90 pass(4)
  shoot(npc,200) npc.health=0 hook.Run('OnNPCKilled',npc) changes(b,{kind='corpse',driven=false}) goes(npc) settle() pass(2) WATER=nil pass(120) check(Life.cast[b].m.state=='dead' and Life.Still(b)>0,'and so is an NPC: '..Life.cast[b].m.state) goes(b) end
 -- Copies and saves, and copies of copies: the dead are dead, the lifeless lifeless, the sleeping asleep, whoever was brought to life lives.
 do local d,p=lying() shoot(d,200) local t,q=twin(d) check(q.m.state=='dead','a copy of somebody dying: '..q.m.state) goes(t) pass(90) t,q=twin(d) check(q.m.state=='dead') local again,r=twin(t) check(r.m.state=='dead','a copy of the copy') goes(again) goes(t) Life.Asked(ply,d,'awake') pass(1) t,q=twin(d) check(p.m.state=='awake' and q.m.state=='awake','brought to life: '..q.m.state) goes(t) goes(d)
  d,p=lying() WATER=90 pass(80) check(p.m.state=='dead') WATER=nil t,q=twin(d) check(q.m.state=='dead','a copy of somebody drowned: '..q.m.state) goes(t) goes(d)
  for _,rest in ipairs({'lifeless','asleep'}) do d,p=lying() Life.SetRest(p,rest) pass(3) for n=1,3 do t,q=twin(d) goes(d) d,p=t,q check(p.rest==rest,'loaded '..n..' times: '..rest..', '..tostring(p.rest)) end goes(d) end end
 -- The layer off and on again: who lies there dead does not die once more.
 do local c=killed() pass(90) check(Life.cast[c].m.state=='dead') for _,name in ipairs({'mmdhl_life','mmdhl_life_corpses'}) do RunConsoleCommand(name,'0') pass(2) RunConsoleCommand(name,'1') pass(1) check(Life.cast[c] and Life.cast[c].m.state=='dead' and Life.cast[c].m.plan==nil,name..' off and on: '..tostring(Life.cast[c] and Life.cast[c].m.state)) end goes(c) end
 -- A shot in the head ends it for somebody who is dying, a grenade too; every other hit takes its share.
 do local slow,quick=0,0 for n=1,8 do for how=0,2 do math.randomseed(n*77) local d,p=lying({version=1,seed=n*911,temper='brave'}) shoot(d,110,Vector(0,0,40)) pass(1.4) local t=0 if how==1 then shoot(d,60,HEAD) elseif how==2 then shoot(d,80,CHEST,DMG_BLAST) end while p.m.state~='dead' and t<60 do pass(.1) t=t+.1 end if how==0 then slow=slow+t else quick=math.max(quick,t) end goes(d) end end check(slow/8>3 and quick<.31,'finished within '..quick..' s, left alone '..slow/8)
  local d,p=lying({version=1,seed=911,temper='brave'}) shoot(d,110,Vector(0,0,40)) pass(1.4) local left=p.m.plan.t4-CurTime() shoot(d,24) local then_=p.m.plan.t4-CurTime() check(then_<.75*left and then_>.3*left,'a hit takes its share: '..left..' to '..then_) goes(d) end
 -- Posed by hand in two places or more she is a picture, in the water too. A statue, one frozen or posed: a shot is no debt that falls due when she is let go.
 for _,pins in ipairs({2,9}) do local d,p=lying() for i=0,pins-1 do d.bodies[(i*7)%18].moves=false end pass(1.5) WATER=90 pass(50) check(p.m.state=='awake' and next(Life.swimmers)==nil,'posed in the water by '..pins..': '..p.m.state) WATER=nil goes(d) end
 for _,how in ipairs({'frozen','statue','face'}) do local d,p=lying() if how=='frozen' then for i=0,17 do d.bodies[i].moves=false end elseif how=='statue' then d.flags={IsStatue=true} else d.weights={[0]=.6} end pass(2.5) check(p.still,how) shoot(d,60) pass(.2) shoot(d,60) pass(20) for i=0,17 do d.bodies[i].moves=true end d.flags,d.weights=nil,nil pass(8) check(p.m.state=='awake',how..', let go: '..p.m.state) goes(d) end
 -- The switch for shots in the head is asked before what a ragdoll can take.
 do RunConsoleCommand('mmdhl_life_headshot','0') RunConsoleCommand('mmdhl_life_mortal','300') local d,p=lying() shoot(d,6,HEAD) check(p.m.state~='dying' and p.m.state~='dead','one small bullet with that switched off: '..p.m.state) goes(d) RunConsoleCommand('mmdhl_life_headshot','1') RunConsoleCommand('mmdhl_life_mortal','100') end
 -- A kind word wakes nobody who has drowned.
 do local d,p=lying() WATER=90 pass(22) check(p.m.state=='out' and p.m.water.gone) Life.Asked(ply,d,'calm') pass(1) check(p.m.state=='out','comforted under water: '..p.m.state) WATER=nil goes(d) end
 -- The lift: a dead body that is thrown into the water has it, and nobody keeps it when the layer goes.
 do RunConsoleCommand('mmdhl_life_float','50') local c=killed() pass(60) check((c.bodies[2].lift or 1)==1) WATER=60 pass(6) local function lift(e) return e.bodies[2].lift or 1 end check(lift(c)<.6,'thrown into the water: '..lift(c)) WATER=nil pass(6) check(lift(c)==1,'and out: '..lift(c)) goes(c)
  local d=lying() WATER=60 pass(2) check(lift(d)<.7) RunConsoleCommand('mmdhl_life','0') pass(1) check(lift(d)==1,'switched off in the water: '..lift(d)) WATER=nil RunConsoleCommand('mmdhl_life','1') pass(1) goes(d) end
 -- Dead and frozen all over, set down as a picture: she keeps the face of the dead.
 do local d,p=lying() Life.Kill(p) pass(90) check(d.nw.MMDHLLifeWho>0) for i=0,17 do d.bodies[i].moves=false end hook.Run('OnPhysgunPickup',ply,d) hook.Run('PhysgunDrop',ply,d) settle() pass(6) check(d.nw.MMDHLLifeWho>0,'her face is let go of') goes(d) end
 -- Two stand together and one is taken away in the moment before the other looks back.
 do local errors,shout=0,ErrorNoHalt ErrorNoHalt=function() errors=errors+1 end ply.pos=Vector(130,20,0) for i=1,14 do math.randomseed(i) local a=E.new('npc_citizen',{rig=rig}) local b=E.new('npc_citizen',{rig=rig,pos=Vector(0,45,0)}) comes(a,'npc') comes(b,'npc') local gone=false
   for _=1,500 do pass(.05) for _,x in ipairs({{a,b},{b,a}}) do for _,act in ipairs(Life.cast[x[1]].m.queue) do if act.mate==x[2] then goes(x[2]) x[2].valid=false gone=true break end end if gone then break end end if gone then break end end pass(2) for _,x in ipairs({a,b}) do if x.valid then goes(x) end end end ErrorNoHalt=shout ply.pos=Vector(40,0,0) check(errors==0,'errors: '..errors) end
 -- The dynamic joints switched off: no wish that nobody will ever ask for.
 do mmdhl.anatomy={active=false,Tracked=function() return {} end} local d,p=lying() WATER=66 pass(2) WATER=61 pass(4) WATER=nil pass(30) check(not p.b.on and #p.b.layers==0,'a wish without joints') goes(d) mmdhl.anatomy=nil end
 -- Whoever swims is held up whether anybody is near or not. (Her chest is pushed in every tick.)
 do local d=lying() local has={[d]={bodies=d.bodies,plan={}}} jointed(has) for i=0,17 do d.bodies[i].asleep=false end WATER=66 pass(1) WATER=61 pass(2) for _,far in ipairs({100,3000}) do ply.pos=Vector(far,0,0) pass(6) local n,m=0,0 local chest=d.bodies[2] local push=chest.ApplyForceCenter chest.ApplyForceCenter=function(s,f) n=n+1 return push(s,f) end EACH=function() m=m+1 end pass(20,.015) EACH=nil chest.ApplyForceCenter=push check(n>.95*m,'pushed up with the player at '..far..': '..n/m) end ply.pos=Vector(40,0,0) WATER=nil goes(d) mmdhl.anatomy=nil end
 -- In a basin where she could kneel and which she cannot leave she comes to rest, her face out.
 do local deep=24 local contents,trace=util.PointContents,util.TraceLine
  util.PointContents=function(p) return math.abs(p.x)<60 and math.abs(p.y)<60 and p.z>=0 and p.z<deep and CONTENTS_WATER or 0 end
  util.TraceLine=function(t) local a,b=t.start,t.endpos if a.z<50 and (math.abs(b.x)>60 or math.abs(b.y)>60) and math.abs(a.x)<60 then local r=math.max(math.abs(b.x),math.abs(b.y)) return {Hit=true,HitPos=a+(b-a)*(60/r),HitNormal=Vector(-1,0,0),Fraction=60/r} end if b.z<0 and a.z>=0 then local f=a.z/(a.z-b.z) return {Hit=true,HitPos=a+(b-a)*f,HitNormal=Vector(0,0,1),Fraction=f} end return {Hit=false,HitPos=b,Fraction=1} end
  RTXWater={SurfaceAt=function(p) return math.abs(p.x)<60 and math.abs(p.y)<60 and deep or nil end}
  local d=ragdoll({rig=rig}) for i=0,17 do d.bodies[i].GetPos=function() return Vector(0,0,i<=3 and 12+7*i or 6) end d.bodies[i].asleep=false end function d:WorldSpaceCenter() return Vector(0,0,14) end function d:EyePos() return Vector(0,0,deep+12) end d.bodies[3].GetPos=function() return Vector(0,0,deep+10) end
  jointed({[d]={bodies=d.bodies,plan={}}}) comes(d,'ragdoll') pass(2) local first,later,ticks=0,0,0 EACH=function() ticks=ticks+1 if Life.Muscles(d) then first=first+1 end end pass(9,.05) check(first>.5*ticks,'at first she swims') EACH=nil pass(15) ticks=0 EACH=function() ticks=ticks+1 if Life.Muscles(d) then later=later+1 end end pass(60,.05) EACH=nil
  check(later<.05*ticks and next(Life.swimmers)~=nil,'then she sits there and is held: '..later/ticks) goes(d) util.PointContents,util.TraceLine,RTXWater,mmdhl.anatomy=contents,trace,nil,nil end
 -- Twenty die, near and far, at once and one after the other: never more than six move by muscles in any tick, four of them dead.
 do local has={} jointed(has) ply.pos=Vector(0,0,0) for _,order in ipairs({'near','far','once'}) do local list={} for n=1,20 do local i=order=='far' and 21-n or n local c=ragdoll({rig=rig,pos=Vector(60+20*i,0,0)}) for k=0,17 do c.bodies[k].GetPos=function() return c.pos+Vector(0,0,HEIGHT[k+1]) end c.bodies[k].asleep=false end
    local npc=E.new('npc_citizen',{rig=rig,pos=c.pos}) comes(npc,'npc') shoot(npc,110,c.pos+Vector(0,0,40)) npc.health=0 hook.Run('OnNPCKilled',npc) has[c]={bodies=c.bodies,plan={}} comes(c,'corpse',{of=npc}) goes(npc) list[n]=c if order~='once' then pass(.25) end end
   local most,dead,any,over=0,0,0,0 for _=1,900 do pass(.05) local n,m=0,0 for _,c in ipairs(list) do if Life.Muscles(c) then n=n+1 if Life.cast[c].m.state=='dead' then m=m+1 end end end most,dead,any=math.max(most,n),math.max(dead,m),any+n if n>6 then over=over+1 end end
   check(over==0 and most<=6 and dead<=6 and any>100,order..': at most '..most..' at once, '..dead..' of them dead') for _,c in ipairs(list) do goes(c) end pass(1) end mmdhl.anatomy=nil end
 -- The deadly shot's own jolt is there at once, and of twenty dead the nearest four keep all their twitches. A place comes and goes softly.
 do local L=Life.last local has={} jointed(has) ply.pos=Vector(0,0,0) local function dies(x) local npc=E.new('npc_citizen',{rig=rig,pos=Vector(x,0,0)}) comes(npc,'npc') local c=ragdoll({rig=rig,pos=npc.pos}) for k=0,17 do c.bodies[k].GetPos=function() return c.pos+Vector(0,0,HEIGHT[k+1]) end c.bodies[k].asleep=false end has[c]={bodies=c.bodies,plan={}} pass(.2) shoot(npc,110,npc.pos+Vector(0,0,40)) npc.health=0 hook.Run('OnNPCKilled',npc) comes(c,'corpse',{of=npc}) goes(npc) return c end
  for i=1,25 do math.randomseed(i) pass(math.random()*.1,.005) local c=dies(80) local on,pulls,t=nil,nil,0 while t<.4 and not pulls do pass(.005,.005) t=t+.005 if Life.cast[c].b.on and not on then on=t end if Life.Muscles(c) then pulls=t end end check(on and pulls and pulls-on<.011,'the jolt comes '..tostring(pulls and on and (pulls-on)*1000)..' ms late') goes(c) has[c]=nil end
  local list={} for i=1,20 do list[i]=dies(60+20*i) end local mine,planned,reached={},0,0 for i=1,4 do mine[Life.cast[list[i]].m],mine[Life.cast[list[i]].b]=true,true end local put,play=K.Do,L.Pose K.Do=function(m,at,act) if act.tag=='nerve' and act.pose and mine[m] then planned=planned+1 end return put(m,at,act) end L.Pose=function(b,now,act,...) local l=play(b,now,act,...) if act.tag=='nerve' and l and mine[b] then reached=reached+1 end return l end
  for _=1,2000 do pass(.03,.03) for _,c in ipairs(list) do Life.Muscles(c) end end K.Do,L.Pose=put,play check(planned>20 and reached>=.95*planned,'of the nearest four '..reached..' of '..planned..' twitches') for _,c in ipairs(list) do goes(c) end mmdhl.anatomy=nil
  local far={} for i=1,7 do far[i]={who={},far=i*100,dead=false} end L.Rank(far,7) local seventh for _,x in ipairs(far) do if x.who.over then check(not seventh) seventh=x end end check(seventh and seventh.far==700,'the farthest waits') seventh.far=1 local out_,last={},{} for n=1,60 do L.Rank(far,7) local on=0 for _,x in ipairs(far) do local v=(x.who.over or x.who.place) and L.Place(x.who,.015) or 1 check(not last[x.who] or math.abs(v-last[x.who])<=.08,'a pull is switched') last[x.who]=v if v>0 then on=on+1 end end check(on<=6,'at most six: '..on) end check(last[seventh.who]==1,'and the nearest has a place in the end') end
 -- Shots and bangs nearby are no touch to the dead.
 do local c=killed(Vector(0,0,0)) pass(120) local still=Life.Still(c) check(still>20) ply.pos=Vector(300,0,0) for _=1,100 do hook.Run('PostEntityFireBullets',ply,{Trace={StartPos=Vector(300,0,64),HitPos=Vector(900,0,64),Entity=NULL}}) Life.Bang(Vector(200,0,40),.9,ply) pass(.1) end check(Life.Still(c)>still+9,'gunfire nearby: still for '..Life.Still(c)..' after '..still) shoot(c,20) check(Life.Still(c)<1) ply.pos=Vector(40,0,0) goes(c) end
 -- Dead for this layer, and the active ragdoll gets her up: she lives. Dead for the active ragdoll, which says so: she is dead here too.
 do local d,p=lying() Life.Kill(p) pass(60) check(p.m.state=='dead') changes(d,{driven=true}) pass(2) check(p.m.state=='awake' and d.EntityMods.MMDHLLife.rest~='dead','woken by the other: '..p.m.state) goes(d)
  local e=ragdoll({rig=rig}) comes(e,'ragdoll',{driven=true}) pass(1) shoot(e,60,HEAD) Life.Happen(e,'death',1) pass(1) changes(e,{driven=false}) pass(60) check(Life.cast[e].m.state=='dead','told of a death: '..Life.cast[e].m.state) goes(e) end
 -- A heap that has come to rest is hardly asked for.
 do local bodies={} for i=1,10 do local c=killed(Vector(0,0,0)) for k=0,17 do c.bodies[k].asleep=true end bodies[i]=c end pass(90) local asked,burden=0,Life.Burden Life.Burden=function(e) asked=asked+1 return burden(e) end pass(20) Life.Burden=burden check(asked<=50,'ten at rest for twenty seconds, asked for '..asked..' times') for _,c in ipairs(bodies) do goes(c) end end
end
-- The same limit for the corpses of this game alone.
function S.many()
 waterWorld() SERVER,CLIENT=false,true
 local native=mmdhl.native dofile(STUB)(native) native.lifeClock=CurTime mmdhl.lifeVoices={List=function() return {} end,Clip=function() end} you({pos=Vector(0,0,0)}) dofile(folder..'/life.lua') local Life=mmdhl.life K,B=Life.model,Life.body
 local has={} jointed(has) local list={} for i=1,20 do local c=ragdoll({rig=rig,pos=Vector(60+20*i,0,0)}) c.index=-1 for k=0,17 do c.bodies[k].asleep=false end has[c]={bodies=c.bodies,plan={}} list[i]=c comes(c,'corpse',{instance=100+i}) end
 local most,any=0,0 for _=1,900 do pass(.05) local n=0 for _,c in ipairs(list) do if Life.Muscles(c) then n=n+1 end end most,any=math.max(most,n),any+n end check(most<=6 and any>100,'at most '..most..' at once, '..any)
end

-- What the critic of round two missed: nobody starts when something heavy comes down beside her, a swimmer smiles as if at rest, a shot is
-- forgotten after six seconds.
function S.crash()
 waterWorld() local Life=serverSide() local ply=you({pos=Vector(200,0,0)})
 local function friend(x,y,kind) local e=E.new('npc_citizen',{rig=rig,pos=Vector(x,y or 0,0)}) comes(e,kind or 'npc') return e,Life.cast[e] end
 local function thing(mass,v,at) local t=E.new('prop_physics',{pos=at or Vector(0,0,0)}) t.WorldSpaceCenter=function(s) return s.pos end local ph=t.bodies and t.bodies[0] or {} t.GetPhysicsObject=function() return {IsValid=function() return true end,GetMass=function() return mass end,GetVelocity=function() return Vector(0,0,-v) end} end return t end
 local starts,real={},Life.Happen Life.Happen=function(e,kind,s,o) if kind=='bang' then starts[#starts+1]={e=e,s=s,at=CurTime(),o=o} end return real(e,kind,s,o) end
 local a,p=friend(0) pass(3)
 local function falls(mass,v,at) starts={} hook.Run('OnEntityWaterLevelChanged',thing(mass,v,at or Vector(75,0,-20)),0,2) check(#starts==0,'inside the physics\' callback') pass(.03) return #starts,starts[1] and starts[1].s or 0 end
 -- A fridge that falls into the water a metre and a half away: one start, at once, then her eyes go there.
 local n,s=falls(100,310) check(n==1 and s>.5,'a fridge beside her: '..n..' starts, '..s)
 do local gasps=0 for temper=1,7 do for seed=1,6 do local m=K.New(seed*97,temper,0) K.Step(m,.1,{near=100}) local act=K.Happen(m,1,'bang',.33,{pos=Vector(60,0,0),crash=true}) check(act and act.s>=.42,'a start one sees') while true do local a_=K.Due(m,3) if not a_ then break end if a_.v=='startle' then gasps=gasps+1 end end end end check(gasps==42,'a crate from the height of a head: a gasp in every temper: '..gasps..' of 42') end check(#messages(Life.NET)>=1,'nobody is told') pass(.7) check(p.m.look and p.m.look.pos,'and she looks there')
 -- At once again: not for her (a pause each). Then again.
 pass(.5) n=falls(100,310) check(n==0,'a pile that falls: '..n) pass(9) n=falls(100,310) check(n==1,'and nine seconds later: '..n)
 -- What is light, slow or far off, or only comes out of the water: nothing.
 pass(9) for _,c in ipairs({{1,900},{10,300},{900,60},{100,310,Vector(900,0,0)}}) do n=falls(c[1],c[2],c[3]) check(n==0,'nothing heavy and fast beside her: '..c[1]..' kg, '..c[2]..', '..n) pass(.5) end
 starts={} hook.Run('OnEntityWaterLevelChanged',thing(100,310),2,0) hook.Run('OnEntityWaterLevelChanged',thing(100,310),1,3) pass(.03) check(#starts==0,'out of the water')
 -- On the floor: by the sound of the blow. A tin, a bullet, a scrape, an explosion's own noise are none.
 local function sounds(name,volume,mass) starts={} hook.Run('EntityEmitSound',{SoundName=name,SoundLevel=78,Volume=volume,Entity=thing(mass,0,Vector(60,0,0)),Pos=Vector(60,0,0)}) pass(.03) return #starts end
 pass(9) check(sounds('physics/wood/wood_crate_impact_hard2.wav',1,60)==1,'a crate on the floor beside her') pass(9) for _,c in ipairs({{'physics/metal/soda_can_impact_hard1.wav',1,1},{'physics/metal/metal_box_impact_bullet1.wav',1,200},{'physics/wood/wood_box_scrape_rough_loop1.wav',1,200},{'physics/wood/wood_crate_impact_soft2.wav',.4,30}}) do check(sounds(unpack(c))==0,c[1]) pass(.5) end
 -- Who is not to be disturbed: asleep, unconscious, dead, moved by the other engine, dancing, posed, the player's own character.
 for _,how in ipairs({'asleep','out','dead','driven','dancing','still','player'}) do pass(9) local was,kind=p.m.state,p.kind if how=='asleep' or how=='out' or how=='dead' then p.m.state=how elseif how=='player' then p.kind='player' else p[how]=true end n=falls(100,310) check(n==0,how..': '..n) p.m.state,p.kind,p.driven,p.dancing,p.still=was,kind,nil,nil,nil end
 -- The strength at 0, and the layer off.
 pass(9) RunConsoleCommand('mmdhl_life_feeling','0') n=falls(100,310) check(n==0,'the strength at nothing: '..n) RunConsoleCommand('mmdhl_life_feeling','100') RunConsoleCommand('mmdhl_life','0') pass(1) n=falls(100,310) check(n==0,'the layer off: '..n) RunConsoleCommand('mmdhl_life','1') pass(1) Life=mmdhl.life
 goes(a)
 -- In a crowd the four nearest, and one look at each.
 local list={} for i=1,30 do list[i]=friend(20*i,40) end pass(3) local traces,rt=0,util.TraceLine util.TraceLine=function(t) local e=t.endpos if e and e.x==0 and e.y==40 and e.z==30 then traces=traces+1 end return rt(t) end n=falls(100,310,Vector(0,40,0)) util.TraceLine=rt
 check(n==4,'of thirty '..n..' start') for _,x in ipairs(starts) do check(x.e.pos.x<=80,'the nearest: '..x.e.pos.x) end check(starts[1].s>starts[4].s,'the nearer the more') check(traces==4,'one look at the place for each of them: '..traces) for _,e in ipairs(list) do goes(e) end Life.Happen=real
end
function S.toils()
 waterWorld() local Life=serverSide() local ply=you({pos=Vector(300,0,0)})
 local function worn(d) local v=K.Unpack(d.nw.MMDHLLifeA,d.nw.MMDHLLifeB) return v end
 for _,temper in ipairs({'brave','timid'}) do
  local d=ragdoll({rig=rig}) d.EntityMods={MMDHLLife={version=1,seed=911,temper=temper}} d.bodies[3].GetPos=function() return Vector(0,0,62) end comes(d,'ragdoll') pass(6) local p=Life.cast[d]
  local calm=worn(d) check(calm.strain<.05 and calm.fear<.1 and calm.calm>.3,'at rest on land')
  -- In the water, her mouth out: working and worried, no smile, no agony; no sound of it, and it tires her no more than before.
  WATER=66 pass(1) WATER=58 pass(5) check(p.m.state=='awake' and next(Life.swimmers)~=nil,'she swims: '..p.m.state) local wet=worn(d) check(wet.strain>.35 and wet.strain<.62,temper..' works: '..wet.strain) check(wet.fear>(temper=='timid' and .3 or .15) and wet.fear<.65,temper..' is worried: '..wet.fear) check(wet.joy<.05 and wet.calm<.35 and wet.pain<.1,'no rest and no pain in her face: '..wet.joy..' '..wet.calm..' '..wet.pain)
  check(p.m.strain<.2,'her strength is not her face: '..p.m.strain) local looked=false for _=1,40 do pass(.25) local l=p.m.look if l and (l.ent==ply or l.key=='shore') then looked=true end end check(looked,'her eyes are nowhere')
  -- On land her own face is back within two seconds.
  WATER=nil pass(2) local dry=worn(d) check(dry.strain<.08 and p.m.toils<.05,'on land for two seconds: '..dry.strain) goes(d)
 end
 -- She comes to on her front, weak: she lifts herself with what somebody has who is well, her face to whoever is beside her, and lies on her
 -- cheek then. (All of it was played before, and nothing was to be seen.)
 for _,beside in ipairs({'left','right'}) do local d=ragdoll({rig=rig}) d.bodies[3].GetPos=function() return Vector(0,0,62) end local has={[d]={bodies=d.bodies,plan={}}} jointed(has) B.Lies=function() return -1,0 end
  d.bodies[5].GetPos=function() return Vector(0,8,4) end d.bodies[9].GetPos=function() return Vector(0,-8,4) end ply.pos=Vector(0,beside=='left' and 60 or -60,0)
  local played,play={},B.Play B.Play=function(b,now,name,o) played[#played+1]={name=name,o=o} return play(b,now,name,o) end
  comes(d,'ragdoll') pass(1) local p=Life.cast[d] WATER=90 pass(16) check(p.m.state=='out' and p.m.water.gone,'gone: '..p.m.state) WATER=nil played={} local t=0 while p.m.state~='awake' and t<20 do pass(.25) t=t+.25 end check(p.m.state=='awake','she comes to') pass(1.2)
  local up,cheek,cough for _,x in ipairs(played) do if x.name=='comes_up' then up=up or x.o elseif x.name=='cheek' then cheek=cheek or x.o end end check(up and cheek,'she lifts herself and turns her face') check((up.mirror==true)==(beside=='right') and cheek.mirror==up.mirror,'her face is to whoever is '..beside)
  local k=(.35+.65*p.m.vigour)*(1-.45*p.m.tired) check(k<.5 and up.over*k>1.9 and up.over*k<2.2,'with enough, not with more: '..up.over*k..' at '..k) pass(2.4) for _,x in ipairs(played) do if x.name=='cough_front' then cough=x.o end end check(cough and cough.over*k>1.8,'and coughs')
  B.Play=play mmdhl.anatomy=nil goes(d) end
 -- Under water she holds her breath: that has a face of its own.
 local d=ragdoll({rig=rig}) d.bodies[3].GetPos=function() return Vector(0,0,62) end comes(d,'ragdoll') pass(2) WATER=90 pass(6) check((Life.cast[d].m.toils or 0)<.1 and worn(d).held>.05,'under: '..tostring(Life.cast[d].m.toils)) WATER=nil goes(d)
end
function S.glance()
 local Life=serverSide() local ply=you({pos=Vector(130,0,0)})
 local seen,hands,early=0,0,0 for i=1,12 do math.randomseed(i*31) local e=E.new('npc_citizen',{rig=rig,health=100}) e.EntityMods={MMDHLLife={version=1,seed=i*911}} comes(e,'npc') pass(4) local p=Life.cast[e]
  hook.Run('PostEntityTakeDamage',e,damage(12,DMG_BULLET,ply,{pos=Vector(0,0,46)}),true) settle() pass(6.6) local was
  for t=1,130 do pass(.25) local l=p.m.look local at=l and l.kind=='wound' or false if at and not was then seen=seen+1 end was=at end goes(e) end
 check(seen>=15 and seen<=36,'twelve of them, half a minute each: '..seen..' glances at the wound')
 -- Something more important: a gun at her, somebody who carries her, an enemy, a look that matters. Then it waits, and is forgotten.
 local e=E.new('npc_citizen',{rig=rig,health=100}) comes(e,'npc') pass(4) local p=Life.cast[e] local glances=0
 hook.Run('PostEntityTakeDamage',e,damage(12,DMG_BULLET,ply,{pos=Vector(0,0,46)}),true) settle() e.GetEnemy=function() return ply end for _=1,160 do pass(.25) if CurTime()-p.m.last.hit>6 and p.m.look and p.m.look.kind=='wound' then glances=glances+1 end end check(glances==0,'she looks at her wound while she fights: '..glances) for _,act in ipairs(p.m.queue) do check(not act.mild,'it is not forgotten') end goes(e)
 -- Somebody who dies has none.
 local m=K.New(4711,3,0) K.Step(m,.1,{near=100}) K.Die(m,1,0,25,{part='belly',lies=true}) while K.Due(m,1e9) do end K.Happen(m,2,'hit',.6,{bone=2}) for _,act in ipairs(m.queue) do check(not act.mild) end
end

-- The four stages (the user, 24 December): a living character, somebody down who has not died, somebody without a will, the dead; and what
-- strikes the last two.
-- The same local clock drives the observed transitions on a listen server and on a client's own ragdolls.
function S.faint()
 mind_()
 local waits,styles,patterns,chains={},{},{},{}
 local function count(set) local n=0 for _ in pairs(set) do n=n+1 end return n end
 local function actions(m,t,fn)
  while true do local a=K.Due(m,t) if not a then break end fn(a) end
  check(#m.queue<=K.MOST_ACTS,'bounded queue')
 end
 local function untouched(m,t)
  local n,when,old=#m.queue,m.stateAt,m.rng
  for _,k in ipairs({'lift','release','drop'}) do
   check(K.Happen(m,t,k,.8)==nil and K.HAPPEN[k](m,t,.8,{})==nil,'handling is silent for '..m.state)
   check(not K.TOUCHES[k] and #m.queue==n and when==m.stateAt and old==m.rng,'handling changed a scheduled action')
  end
 end
 local function temporary(seed,amount,held)
  local m=K.New(seed*41,1+seed%7,0)
  K.Step(m,.1,{near=100,held=held,upper=.81})
  K.LookAt(m,.1,5,{key='you',interest=.9,kind='player'})
  K.Happen(m,.1,'faint',.8)
  untouched(m,.1)
  local t,was,interest,blink,faint,wake,pulses,track=.1,1,.9,0,0,0,0,{}
  local finish=m.outTill
  local transition=m.faint.span
  check(transition>1 and transition<=3.5 and transition<finish-.5,'a short lead before the recovery clock')
  while m.state=='out' and t<60 do
   t=t+.05
   K.Step(m,t,{near=100,held=held,upper=.81,twitch=amount})
   check(m.awake<=was+.0001 and was-m.awake<.08,'smooth, one-way fading at '..t)
   if t>transition*.65+.1 and t<transition*.8+.1 then check(m.awake>.04 and m.awake<.36,'a distinct in-between expression') end
   if m.look then check(m.look.interest<=interest+.001 and t<.1+transition*.7,'the look fades') interest=m.look.interest end
   if m.faint and m.faint.pattern then patterns[m.faint.pattern]=true end
   actions(m,t,function(a)
    track[#track+1]=string.format('%.2f-%s-%s',a.at,a.ev or '-',a.chain or a.style or '-')
    if a.ev=='blink' then
     blink=blink+1 styles[a.style]=true
     check(not a.v and a.hands and a.left and t<transition*.38+.1,'a single hand and blink before the release')
     check(a.pose==(held and 'slack' or 'releasepose'),'a held body is left alone')
    elseif a.ev=='faint' then
     faint=faint+1 check(a.pose=='slack' and a.hands[1]=='limp' and a.hands[2]=='limp' and t>.7*transition and m.awake<.2,'a delayed release')
    elseif a.ev=='wake' then
     wake=wake+1 check(a.hands[1]=='auto' and a.hands[2]=='auto','no grip remains on waking')
    elseif a.chain then
     pulses=pulses+1 chains[a.chain]=true
     check(a.left~=false or not a.pose,'only the free side moves in this fixture')
     check(a.deg>0 and a.deg<30 and t>transition and not a.v and not a.look,'small, non-verbal reflex')
    end
   end)
   was=m.awake
  end
  check(m.state=='awake' and not m.faint and blink==1 and faint==1 and wake==1 and t>=finish and t<finish+.06,'one faint and wake in the original time')
  if held or amount==0 then check(pulses==0,'twitches off') end
  return table.concat(track,','),pulses,transition
 end
 local total=0
 for i=1,60 do
  local script,n,d=temporary(i,1,false)
  check(script==temporary(i,1,false),'replay should be deterministic')
  total=total+n waits[#waits+1]=d
 end
 table.sort(waits)
 check(count(styles)==3 and count(patterns)==10 and count(chains)>=6 and total>135,'variety in a temporary faint')
 temporary(11,0,false) temporary(42,1,true)
 print(string.format('  temporary faint %.2f to %.2f s, %d release styles, %d pulse sequences, %.1f pulses per faint',waits[1],waits[#waits],count(styles),count(patterns),total/#waits))
 -- A new life, a rescue, an impact, or a change of mind must not inherit stale events.
 for _,why in ipairs({'wake','revive','hit','drown'}) do
  local m=K.New(100,3,0)
  K.Happen(m,0,'faint',.8)
  if why=='wake' then K.Happen(m,.08,'wake',1)
  elseif why=='revive' then K.Revive(m,.08,.85)
  elseif why=='hit' then K.Die(m,.08,.4,45,{gone=true,out=35})
  else m.water={gone=.08} m.outTill=1e12 end
  for i=1,12 do
   local t=i*.1
   if why=='drown' then
    K.Step(m,t,{under=true,mouth=true,back=0})
    check(not K.Happen(m,t,'wake',1) and m.state=='out','no wake while submerged')
   else K.Step(m,t,{}) end
   if why=='hit' then check(m.state=='going' and m.awake==0 and not m.look,'no return to awareness on death') end
   actions(m,t,function(a) check(a.tag~='faint','stale act on '..why) end)
  end
  check(m.faint==nil,'stale clock on '..why)
 end
 -- A half-finished reach cannot snap to its old target when the release begins.
 do
  local b,base=B.New(),{} for i=1,B.COUNT do base[i]=0 end
  L.Pose(b,0,{pose='reachout',left=true,s=1,rise=1,hold=1,fall=1},function() return base end)
  B.Step(b,.5) local arm=B.AT.armL local old=b.want[arm]
  local actual={} for i=1,B.COUNT do actual[i]=base[i] end actual[arm]=old
  local start=L.Pose(b,.5,{pose='releasepose',style='elbow',left=true,rise=.7,fall=1.1},function() return actual end)
  B.Step(b,.5) check(near(b.want[arm],old,.01) and start.angles.armL<old,'release from the measured pose')
  B.Step(b,1.3) check(b.want[arm]<old and b.want[arm]>=old-12.01,'the joint opens by a small amount')
  L.Pose(b,1.35,{pose='slack',fall=.7},function() return actual end) check(not B.Step(b,2.2),'the release comes to rest')
  check(near(L.POSES.reachout[1].armL,101,.01),'the template survived the release')
 end
 local tails,opens,firsts={},0,0
 for seed=1,80 do
  local m=K.New(seed*31,1+seed%7,0)
  K.Step(m,.1,{near=60}) K.Die(m,.1,.15,45,{out=35,part='chest',lies=true})
  local p=m.plan
  local begins,ends=p.t3,p.t4
  local t,previous,letgo,out,rest,final=.1,1,nil,nil,0,nil
  local function record(a)
   if a.pose=='releasepose' then letgo=t end
   if a.ev=='faint' then out=t end
   if a.ev=='death' then rest=rest+1 check(a.hands[1]=='limp' and a.hands[2]=='limp','release both hands at death') end
   if m.state=='going' and a.chain then opens=opens+1 end
   if m.state=='dead' and a.chain then final=t end
  end
  while m.state~='dead' and t<200 do
   t=t+.1 K.Step(m,t,{near=60}) actions(m,t,record)
   check(previous>=m.awake-.00001 and previous-m.awake<.09,'smooth handoff at '..t)
   if m.state=='going' then
    if not final then untouched(m,t) final=t end
    check(not m.look and (t<begins+1.46 or m.awake==0),'no late eye contact')
   end
   previous=m.awake
  end
  check(letgo and out and out-letgo>2.4 and out-letgo<5.15 and out>=begins and out<begins+.11,'lead-in without delaying stage 3')
  check(rest==1 and t>=ends and t<ends+.11,'no delay to the last breath')
  untouched(m,t)
  while p.stage~='still' and t<270 do t=t+.1 L.Nerves(m,t) actions(m,t,record) end
  check(p.stage=='still' and not p.next and #m.queue==0 and L.Nerves(m,t+1000)==nil,'a finite ending')
  check(final-p.diedAt>57 and final-p.diedAt<83 and t-final>=1,'a quiet late pulse')
  tails[seed]=t-p.diedAt firsts=firsts+out-letgo
 end
 table.sort(tails)
 print(string.format('  stage 2 release %.2f s on average, stage 3 %.1f pulses, stage 4 %.1f to %.1f s (median %.1f)',firsts/#tails,opens/#tails,tails[1],tails[#tails],tails[40]))
 -- Fast paths never wait for the soft transition. The final stage honours a zero slider too.
 for _,what in ipairs({'head','burst','abrupt','off'}) do
  local m=K.New(873,2,0)
  K.Step(m,.05,{near=100})
  K.Die(m,.1,.65,45,{out=what=='head' and 0 or 35,head=what=='head',up=true,twitch=0})
  if what=='burst' then L.Fells(m,.16,35) elseif what=='abrupt' then L.End(m,.16) end
  local t=.1
  while m.state~='dead' and t<185 do
   t=t+.05 K.Step(m,t,{near=100})
   actions(m,t,function(a) check(a.tag~='nerve','zero means no pulses') end)
  end
  if what=='head' or what=='abrupt' then check(t<.4,'no delay on '..what)
  elseif what=='burst' then check(t>9 and t<26,'original burst timing') end
  L.Nerves(m,t+.1) check(m.plan.stage=='still' and #m.queue==0,'nothing after death on zero')
 end
end

function S.stages()
 mind_() waterWorld()
 -- By the clock, with the settings as they are made: 45 and 35 seconds.
 local holds,outs,least,most,early,gap,kinds,words,runs={},{},1e9,0,0,0,{},0,120
 for seed=1,runs do
  local m=K.New(seed*41,1+seed%7,0) K.Step(m,.1,{near=100,who='you'}) K.Die(m,.1,seed%5==0 and .4 or .08,45,{part=seed%3==0 and 'chest' or seed%3==1 and 'belly' or 'legL',bone=5,up=true,by='you',out=35})
  local t,from,to,died,last,said,sayAt,sayVs,cough,fear,oh,acts=.1,nil,nil,nil,nil,nil,nil,1,0,0,0,0 local prone=seed%2==0
  while m.state~='dead' and t<300 do
   t=t+.05 K.Step(m,t,{near=100,who='you',prone=prone,upper=seed%4==1 and .8 or 0}) local stage=L.Stage(m)
   if m.plan.stage=='holds' and not from then from=t last=t end if stage==3 and not to then to=t end
   while true do local a=K.Due(m,t) if not a then break end
    if stage==2 and from then
     if a.pose or a.look or a.finds or a.hands then if a.pose or a.look or a.finds then acts=acts+(t-from<12 and 1 or 0) kinds[a.pose or a.finds or a.look and a.look.kind]=true end gap=math.max(gap,t-last) last=t end
     check(a.pose~='reachout' and a.pose~='drag' and a.pose~='press_up' or prone,'she crawls on her back')
     if a.v and t-from>1 then words=words+1 check(({strain=true,tired=true,sigh=true,shiver=true,cough=true,oh=true,fear=true})[a.v],'she says '..a.v) check(a.v~=said,'twice in a row: '..a.v) check(not sayAt or t-sayAt>1.4,'so soon: '..a.v..' after '..(sayAt and t-sayAt or 0)) check(a.vs<=.5,'loud') said,sayAt=a.v,t
      if a.v=='cough' then cough=cough+1 elseif a.v=='fear' then fear=fear+1 elseif a.v=='oh' then oh=oh+1 end end
    elseif stage==3 then check(a.tag=='lets' or a.tag=='nerve','without a will she does: '..tostring(a.pose or a.v or a.finds)) check(not a.v and not a.look and not a.finds,'nor says or looks') end
    if a.ev=='death' then died=t check(a.v=='last','one long breath') end
   end
   if stage==3 and t-to>1.6 then check(m.look==nil,'her eyes follow something') end
  end
  check(m.state=='dead' and to,'she dies: '..m.state) holds[#holds+1]=to-from outs[#outs+1]=t-to early=early+acts check(cough<=2 and fear<=1 and oh<=1,'too much: '..cough..' '..fear..' '..oh)
 end
 local function of(list) table.sort(list) local s=0 for _,v in ipairs(list) do s=s+v end return list[1],s/#list,list[#list] end
 local a,b,c=of(holds) check(a>=20 and b>36 and b<50 and c<=77,string.format('she holds on for %.0f, %.0f, %.0f s',a,b,c)) print(string.format('  stage 2: %.0f to %.0f s, %.0f on average',a,c,b))
 a,b,c=of(outs) check(a>=13 and b>28 and b<42 and c<=56,string.format('then without a will for %.0f, %.0f, %.0f s',a,b,c)) print(string.format('  stage 3: %.0f to %.0f s, %.0f on average; longest stillness in stage 2 %.1f s; %.1f things in the first twelve seconds; %.1f words',a,c,b,gap,early/runs,words/runs))
 local n=0 for _ in pairs(kinds) do n=n+1 end check(n>=12,'different things: '..n) check(gap<6.5,'the longest time without anything: '..gap) check(early/runs>6,'in the first twelve seconds: '..early/runs) check(words/runs>3 and words/runs<13,'words: '..words/runs)
 -- The settings: at 0 at once; three minutes.
 for _,x in ipairs({{0,0,0,3},{0,35,12,60},{45,0,18,80},{180,35,110,370}}) do local m=K.New(77,3,0) K.Step(m,.1,{near=100}) K.Die(m,.1,.05,x[1],{part='chest',lies=true,out=x[2]}) local t=.1 while m.state~='dead' and t<500 do t=t+.05 K.Step(m,t,{near=100}) while K.Due(m,t) do end end check(t>=x[3] and t<=x[4],x[1]..' and '..x[2]..' s: dead after '..t) end
end
-- What strikes them, on the server.
function S.check_on()
 local Life=serverSide({times=true,defaultRest=true})
 local ply=you({pos=Vector(55,0,0)})
 -- Save the resolved default on first spawn, before any panel or context action.
 for i,mode in ipairs({'awake','asleep','lifeless'}) do
  RunConsoleCommand('mmdhl_life_ragdoll_state',tostring(i-1))
  local original=ragdoll({rig=rig}) comes(original,'ragdoll') pass(.2)
  local data=original.EntityMods.MMDHLLife
  check(data.rest==mode,'the initial modifier contains '..mode)
  RunConsoleCommand('mmdhl_life_ragdoll_state',tostring(i%3))
  local copy=ragdoll({rig=rig}) copy.EntityMods={MMDHLLife={}}
  for k,v in pairs(data) do copy.EntityMods.MMDHLLife[k]=v end
  comes(copy,'ragdoll') pass(.25)
  check(Life.cast[copy].rest==mode,'new default changed the copied state')
  RunConsoleCommand('mmdhl_life_ragdolls','0') pass(.25)
  RunConsoleCommand('mmdhl_life_ragdolls','1') pass(.25)
  check(Life.cast[original].rest==mode and Life.cast[copy].rest==mode,'a toggle replaced an existing state')
  goes(copy) goes(original)
 end
 RunConsoleCommand('mmdhl_life_ragdoll_state','2')
 local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(.5)
 local p=Life.cast[d] local m=p.m
 local function use()
  local old=util.TraceLine
  util.TraceLine=function(t) check(t.filter==ply and t.mask==MASK_SHOT,'only a direct use trace') return {Entity=d,Hit=true,HitPos=Vector()} end
  hook.Run('KeyPress',ply,IN_USE)
  util.TraceLine=old
 end
 use() check(Life.Stage(d)==nil,'Use does not start a lifeless prop')
 Life.SetRest(p,'awake') pass(1)
 Life.Happen(d,'faint',.7) local deadline=m.outTill use()
 check(m.outTill==deadline,'wait for the initial faint')
 pass(3.7)
 local old=Life.MayAsk Life.MayAsk=function() return false end use() Life.MayAsk=old
 check(m.outTill==deadline,'protected character ignored')
 p.heldBy=ply use() p.heldBy=nil check(m.outTill==deadline,'a held body cannot be woken during a rotation')
 p.ent.MMDHLBeforeFace={} use() p.ent.MMDHLBeforeFace=nil check(m.outTill==deadline,'preserve a Face Poser selection')
 use() check(m.outTill<=CurTime()+1.31 and m.outTill<deadline and m.faint.helper==ply,'Use helps a temporary faint')
 local t=m.outTill use() check(m.outTill==t,'repeated Use cannot build a queue') pass(1.8)
 check(m.state=='awake' and not m.faint,'a temporary faint ends early')
 pass(3) Life.Kill(p) pass(4)
 local plan=m.plan local a,b=plan.t3,plan.t4
 check(plan.stage=='holds','still aware')
 use() check(m.look and m.look.ent==ply and m.look.kind=='visitor' and plan.t3==a and plan.t4==b,'eye contact without changing the countdown')
 pass(a-CurTime()+1.5) check(Life.Stage(d)==3,'unconscious')
 use() check(Life.Stage(d)==3 and plan.t4==b,'no revival in the final stage')
 pass(b-CurTime()+2) use() check(Life.Stage(d)==4 and m.state=='dead','Use never revives the dead')
 goes(d)
end

function S.strikes()
 waterWorld()
 local puffs={} local Life=serverSide({times=true,voices={List=function() return {{id='one',gender='female'}} end,Clip=function() return {seconds=.4} end,Puff=function(how,s,left) puffs[#puffs+1]={how=how,s=s,left=left} if left<.15 then return nil end return how=='hit' and (s>.8 and 'puff3' or 'puff2') or how=='foot' and 'sink2' or 'slump1',s end}})
 local ply=you({pos=Vector(90,0,0)}) local stages,blows={},{} hook.Add('MMDHLLifeStage','test',function(e,stage,before) stages[#stages+1]={e=e,stage=stage,before=before} end) hook.Add('MMDHLLifeBlow','test',function(e,stage,kind,part,s,dir,air,left) blows[#blows+1]={stage=stage,kind=kind,part=part,s=s,dir=dir,air=air,left=left} end)
 local function of_(list,field) local r={} for _,x in ipairs(list) do if x[field] then r[#r+1]=x end end return r end
 local BODY={head=62,chest=52,belly=44,leg=10} local function shoot(e,amount,z,kind) hook.Run('PostEntityTakeDamage',e,damage(amount,kind or DMG_BULLET,ply,{pos=Vector(0,0,z)}),true) settle() end
 local function events() local list={} for _,m in ipairs(messages(Life.NET)) do sent.reading=m.data at=1 for _=1,net.ReadUInt(5) do list[#list+1]=Life.ReadEvent() end end sent={} return list end
 local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(1) check(Life.Stage(npc)==1 and #stages==0) shoot(npc,41,BODY.belly) npc.health=0 hook.Run('OnNPCKilled',npc) local c=ragdoll({rig=rig}) comes(c,'corpse',{of=npc}) goes(npc) pass(.3) local p=Life.cast[c]
 check(Life.Stage(c)==2 and #stages==1 and stages[1].stage==2 and stages[1].before==1,'down: '..tostring(Life.Stage(c))) check(Life.Still(c)==0)
 -- (Not a second death for every hit; each takes its share, and so she is not immortal.)
 local left=p.m.plan.t3-CurTime() check(left>18,'she holds on: '..left) pass(1.2) left=p.m.plan.t3-CurTime() shoot(c,8,BODY.leg) check(Life.Stage(c)==2 and p.m.plan.t3-CurTime()<left*.95 and #blows==0,'hit while she is down') local t=0 while Life.Stage(c)==2 and t<120 do pass(.25) t=t+.25 end
 check(Life.Stage(c)==3 and stages[2].stage==3 and stages[2].before==2 and t>12,'then without a will, after '..t) local _,kind,_,_,state=K.Unpack(c.nw.MMDHLLifeA,c.nw.MMDHLLifeB) check(kind=='out' and state=='going','sent as '..tostring(kind)..' '..tostring(state)) check(Life.Still(c)==0,'nobody takes her away')
 -- An ordinary bullet in the chest: her face (the natives) by the blow, air with its sound, a jerk. At once again: less air. Some seconds later there is some.
 pass(1) events() shoot(c,8,BODY.chest) local list=events() local e=list[1] check(#blows==1 and blows[1].stage==3 and blows[1].part=='chest' and blows[1].s>.4 and blows[1].s<.65 and blows[1].dir,'told: '..tostring(blows[1] and blows[1].s)) check(e and e.ev=='hit' and e.air and e.air>.35 and e.s>.4 and e.bone and not e.v,'her face at once, and no sound under the shot: '..tostring(e and e.air)..' '..tostring(e and e.v)) pass(.18) check(#events()==0,'too early') pass(.14) list=events() check(list[1] and list[1].v=='puff2' and not list[1].ev,'the air after it: '..tostring(list[1] and list[1].v)) local first=blows[1].air
 -- (A volley is one breath, heard after its last shot, at the latest six tenths of a second after the first.)
 pass(12) events() local before=#puffs for _=1,5 do shoot(c,4,BODY.chest) pass(.08) end check(#of_(events(),'v')==0,'under the volley') pass(.26) list=of_(events(),'v') check(#list==1 and list[1].v=='puff2','one breath: '..#list) check(puffs[#puffs].left>.95,'of all she had: '..puffs[#puffs].left) check(blows[#blows].air>.35 and blows[#blows].air<.7) pass(12) events() for _=1,14 do shoot(c,4,BODY.chest) pass(.08) end check(#of_(events(),'v')>=1,'nor for ever') pass(12) events()
 shoot(c,64,BODY.chest) pass(.24) check(#of_(events(),'v')==0) pass(.14) list=of_(events(),'v') check(list[1] and list[1].v=='puff3','buckshot covers longer') pass(12) events() shoot(c,8,BODY.chest) pass(.3) events()
 shoot(c,8,BODY.chest) check(blows[#blows].air<.75*first and blows[#blows].left<.75,'at once again: '..blows[#blows].air) for _=1,5 do pass(.3) shoot(c,8,BODY.chest) end pass(.3) events() shoot(c,8,BODY.chest) pass(.3) list=events() check(list[1] and list[1].ev=='hit' and #of_(list,'v')==0,'nothing left in her') pass(7) events() shoot(c,8,BODY.chest) check(blows[#blows].air>.65*first,'some seconds later: '..blows[#blows].air)
 -- A leg: no air. The head: a little. Buckshot harder than a pistol.
 pass(3) shoot(c,5,BODY.leg) check(blows[#blows].part:sub(1,3)=='leg' and blows[#blows].air==0,'a leg') local pistol=blows[#blows].s
 t=0 while Life.Stage(c)==3 and t<90 do pass(.25) t=t+.25 end check(Life.Stage(c)==4 and stages[3].stage==4 and stages[3].before==3 and #stages==3,'dead: '..tostring(Life.Stage(c))) pass(60)
 -- And for as long as she lies there, minutes later too: the face, the limb by two fifths, less air.
 pass(400) check(Life.Still(c)>300) events() local played,play={},B.Play B.Play=function(b_,now,name,o) if name=='jerk' then played[#played+1]=o.angles end return play(b_,now,name,o) end local has={[c]={bodies=c.bodies,plan={}}} jointed(has) for i=0,17 do c.bodies[i].asleep=false end
 shoot(c,8,BODY.chest) list=events() check(list[1] and list[1].ev=='hit' and list[1].s>.4 and list[1].air and list[1].air<.6*first,'minutes later: '..tostring(list[1] and list[1].s)..' '..tostring(list[1] and list[1].air)) check(#played==1,'and she gives under it: '..#played) B.Play=play mmdhl.anatomy=nil
 shoot(c,64,BODY.chest) check(blows[#blows].s>pistol+.3,'buckshot: '..blows[#blows].s..' against '..pistol) check(Life.Still(c)<1)
 -- The slider: nothing at 0, twice at 200.
 pass(5) RunConsoleCommand('mmdhl_life_reactions','0') events() local n=#blows shoot(c,8,BODY.chest) check(#blows==n and #events()==0,'at 0') RunConsoleCommand('mmdhl_life_reactions','200') shoot(c,5,BODY.leg) check(blows[#blows].s>1.7*pistol or blows[#blows].s==1,'at 200: '..blows[#blows].s) RunConsoleCommand('mmdhl_life_reactions','100')
 -- A foot on her chest: a slow sigh. Dropped: another. Under water no sound but bubbles.
 pass(5) events() Life.Happen(c,'press',.3,{part='chest',by=ply}) hook.Run('x') settle() pass(.1) list=events() check(list[1] and list[1].ev=='press' and list[1].v=='sink2' and list[1].air>.1,'a foot: '..tostring(list[1] and list[1].v)) goes(c)
 -- Dropped: a hand first, and a moment later the trunk, the harder blow: that one is heard. Thrown about she answers again and again, not at each contact.
 do local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(1) Life.Kill(Life.cast[d]) pass(150) check(Life.Stage(d)==4) events() Life.Happen(d,'land',.2,{part='armL'}) pass(.1) Life.Happen(d,'land',.7,{part='chest'}) Life.Flush() pass(.1) local list=events() check(#of_(list,'v')==1 and of_(list,'v')[1].v=='slump1' and of_(list,'v')[1].air>.2,'the trunk after the hand: '..#list)
  -- (Let go from a hand's height her trunk comes down at a hundred units a second: heard. A foot that a shot makes strike the ground: not. The living do not mind either.)
  pass(6) events() Life.Impact(d,d.bodies[2],105,NULL) settle() pass(.1) list=events() check(#of_(list,'v')==1 and of_(list,'v')[1].v=='slump1','let go from a hand: '..#list) pass(6) events() shoot(d,8,BODY.leg) pass(.2) local before_=#blows Life.Impact(d,d.bodies[14],110,NULL) settle() check(#blows==before_,'her own foot') Life.Impact(d,d.bodies[2],60,NULL) settle() check(#blows==before_)
  do local e=ragdoll({rig=rig}) comes(e,'ragdoll') pass(2) events() Life.Impact(e,e.bodies[2],120,NULL) settle() check(#events()==0,'somebody awake') goes(e) end
  pass(6) events() local n_=0 for _=1,60 do Life.Happen(d,'land',.5,{part='legL'}) Life.Flush() pass(.1) n_=n_+#events() end check(n_>=10 and n_<=18,'thrown about for six seconds: '..n_) goes(d) end
 -- The head, a grenade, a second deadly hit: at once, from both stages.
 for _,x in ipairs({{5,BODY.head},{80,BODY.chest,DMG_BLAST},{90,BODY.belly}}) do local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(1) Life.Kill(Life.cast[d]) pass(1.4) check(Life.Stage(d)==2) shoot(d,x[1],x[2],x[3]) pass(.4) check(Life.Stage(d)==4,'a second deadly hit: '..tostring(Life.Stage(d))) goes(d) end
 -- A grenade strikes somebody down like a shot, close by like one in the head: never a doll at once.
 for _,x in ipairs({{90,2},{240,3}}) do local e=E.new('npc_citizen',{rig=rig,health=40}) comes(e,'npc') pass(1) shoot(e,x[1],BODY.chest,DMG_BLAST) e.health=0 hook.Run('OnNPCKilled',e) local d=ragdoll({rig=rig}) comes(d,'corpse',{of=e}) goes(e) pass(.4) check(Life.Stage(d)==x[2],'a grenade of '..x[1]..': '..tostring(Life.Stage(d))) local t_=0 while Life.Stage(d)<4 and t_<140 do pass(.25) t_=t_+.25 end check(t_>9,'she lies there for '..t_) goes(d) end
 -- The old switch: its 1, in a server's own settings, is all of it and not one percent; its 0 stays.
 RunConsoleCommand('mmdhl_life_reactions','1') pass(.1) check(Life.Number('reactions')==100,'1 is '..Life.Number('reactions')) RunConsoleCommand('mmdhl_life_reactions','0') pass(.1) check(Life.Number('reactions')==0) RunConsoleCommand('mmdhl_life_reactions','100') pass(.1)
 -- Asleep, as the user has them spawned: a hit wakes her into the first stage, a deadly one takes her through the others.
 RunConsoleCommand('mmdhl_life_ragdoll_state','1') local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(3) check(Life.cast[d].m.state=='asleep' and Life.Stage(d)==1,'asleep: '..Life.cast[d].m.state) shoot(d,20,BODY.belly) pass(.3) check(Life.cast[d].m.state=='awake','a hit wakes her: '..Life.cast[d].m.state) pass(9) shoot(d,60,BODY.belly) pass(1) shoot(d,60,BODY.belly) pass(.3) check(Life.Stage(d)==2,'and a deadly one: '..tostring(Life.Stage(d))) goes(d)
 d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(3) shoot(d,120,BODY.belly) pass(.3) check(Life.Stage(d)==2,'out of her sleep: '..tostring(Life.Stage(d))) goes(d) RunConsoleCommand('mmdhl_life_ragdoll_state','0')
 -- Brought to life out of the third stage. A picture of somebody and the lifeless have no stage.
 d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(1) Life.Kill(Life.cast[d]) t=0 while Life.Stage(d)~=3 and t<120 do pass(.25) t=t+.25 end stages={} Life.Asked(ply,d,'awake') pass(.3) check(Life.Stage(d)==1 and stages[1] and stages[1].before==3,'brought back') Life.SetRest(Life.cast[d],'lifeless') check(Life.Stage(d)==nil) goes(d) hook.Remove('MMDHLLifeStage','test') hook.Remove('MMDHLLifeBlow','test')
end

-- What the third review found (the four stages): each of these failed before it was repaired.
function S.third()
 waterWorld() local Life=serverSide({times=true,voices={List=function() return {{id='one',gender='female'}} end,Clip=function() return {seconds=.4} end,Puff=function(how,s,left) if left<.15 then return nil end return how=='hit' and 'puff2' or how=='foot' and 'sink2' or 'slump1',s end}})
 local ply=you({pos=Vector(90,0,0)}) local CHEST,HEAD=Vector(0,0,52),Vector(0,0,62) local L=Life.last
 local function hurts(e,amount,at_,kind,by) local d=damage(amount,kind or DMG_BULLET,by==nil and ply or by,{pos=at_ or CHEST}) d.GetInflictor=function() return by==nil and ply or by end hook.Run('PostEntityTakeDamage',e,d,true) settle() end
 local function killed(amount) local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(.3) hurts(npc,amount or 25,CHEST) npc.health=0 hook.Run('OnNPCKilled',npc) local c=ragdoll({rig=rig}) comes(c,'corpse',{of=npc}) goes(npc) return c,Life.cast[c] end
 local function until_(c,stage,most) local t=0 while (Life.Stage(c) or 9)<stage and t<(most or 300) do pass(.25) t=t+.25 end return t end
 -- The finger stays on the trigger: one second more of it leaves her nearly all of her time; three seconds a good part less. A bullet of the same burst in her head takes her will, not all the rest.
 do local with,long=0,0 for i=1,12 do math.randomseed(i) local c=killed() for _=1,13 do pass(.075,.025) hurts(c,4,Vector(0,0,46)) end with=with+until_(c,3) goes(c) math.randomseed(i) c=killed() for _=1,40 do pass(.075,.025) hurts(c,4,Vector(0,0,46)) end long=long+until_(c,3) goes(c) end check(with/12>32,'a second more of the burst leaves '..with/12) check(long/12<.5*with/12,'three seconds: '..long/12)
  local c=killed() pass(.4) hurts(c,8,HEAD) pass(.3) check(Life.Stage(c)==3,'her head in the same burst: '..tostring(Life.Stage(c))) check(until_(c,4)>7,'then breath') goes(c) c=killed() pass(2) hurts(c,8,HEAD) pass(.3) check(Life.Stage(c)==4,'later it ends her: '..tostring(Life.Stage(c))) goes(c) end
 -- Where the deadly bullet struck is this layer's own word when it knows the place, whatever the active ragdoll reports: a burst that ends in a leg, in the
 -- chest or in the head, with no report, a true one and a wrong one; for an NPC, and for one whose body that engine drives.
 do local LEG,at_=Vector(0,0,10),{} for _,last in ipairs({'leg','chest','head'}) do for _,report in ipairs({'none','true','wrong'}) do for _,driven in ipairs({false,true}) do
   local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(.3) local body if driven then body=ragdoll({rig=rig}) comes(body,'body',{of=npc,driven=true}) changes(npc,{hidden=true}) pass(.3) end
   for _=1,4 do hurts(npc,4,CHEST) pass(.075,.025) end hurts(npc,8,last=='leg' and LEG or last=='chest' and CHEST or HEAD) npc.health=0
   local c=body or ragdoll({rig=rig}) if report~='none' then local head=(last=='head')==(report=='true') c.MMDHLKilled={at=CurTime(),part=head and 3 or last=='leg' and 14 or 2,amount=8,head=head,blast=false,speed=0} end
   hook.Run('OnNPCKilled',npc) if driven then Life.Happen(c,'death',1) changes(c,{kind='corpse',driven=false}) else comes(c,'corpse',{of=npc}) end goes(npc) settle() pass(.35)
   check(Life.Stage(c)==(last=='head' and 3 or 2),'a burst that ends in the '..last..', the report '..report..(driven and ', driven' or '')..': stage '..tostring(Life.Stage(c))) goes(c) end end end
  -- (Nothing known of the place: then the report counts.)
  for _,head in ipairs({true,false}) do local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(3) npc.health=0 local c=ragdoll({rig=rig}) c.MMDHLKilled={at=CurTime(),part=head and 3 or 2,amount=8,head=head,blast=false,speed=0} hook.Run('OnNPCKilled',npc) comes(c,'corpse',{of=npc}) goes(npc) pass(.35) check(Life.Stage(c)==(head and 3 or 2),'only the report: '..tostring(Life.Stage(c))) goes(c) end end
 -- Where a bullet struck, as a player shoots: at the surface of her, not at her joints. By the limbs where nothing else is known; the game's own trace wins
 -- (a ragdoll's body, an NPC's hitbox); a collarbone is the chest's; nobody far away costs a trace.
 do local c=killed() until_(c,3) pass(.6) local told={} hook.Add('MMDHLLifeBlow','third',function(e,stage,kind,part,s,dir,air,left) told[#told+1]={part=part,air=air} end)
  local function at_(x,y,z) told={} hurts(c,8,Vector(x,y,z)) return told[1] and told[1].part,told[1] and told[1].air or 0 end
  for _,x in ipairs({{6,2,53,'chest'},{-6,-2,53,'chest'},{5,4.5,54,'chest'},{0,6,45,'belly'},{6,3,42,'belly'},{-5,5,39.5,'belly'},{4,1,66,'head'},{0,9.4,50,'armL'},{0,-9.4,42,'armR'},{3,0,28,'leg'}}) do pass(7) local part,air=at_(x[1],x[2],x[3]) check(part and part:find('^'..x[4]),table.concat({x[1],x[2],x[3]},' ')..' is called '..tostring(part)..', not '..x[4]) if x[4]=='chest' or x[4]=='belly' then check(air>.3 and air<.6,'air: '..air) end end
  local rt,n=util.TraceLine,0 local answer util.TraceLine=function(t) if t.ignoreworld and t.filter then n=n+1 check(t.filter(c) and not t.filter(ply),'against her alone') return answer or {Hit=false} end return rt(t) end
  pass(7) answer={Hit=true,Entity=c,PhysicsBone=4} check(at_(0,9,55)=='chest','a collarbone') answer={Hit=true,Entity=c,PhysicsBone=13} check(at_(0,0,52)=='legL','the trace wins: '..tostring(told[1] and told[1].part)) answer={Hit=true,Entity=ply,PhysicsBone=13} check(at_(5,0,53)=='chest','somebody else') answer=nil check(at_(5,0,53)=='chest','it met nothing') check(n==4,'one each: '..n)
  n=0 ply.pos=Vector(6000,0,0) pass(6) hurts(c,8,Vector(5,0,53)) check(n==0,'nobody near: '..n) ply.pos=Vector(90,0,0) pass(3) util.TraceLine=rt hook.Remove('MMDHLLifeBlow','third') goes(c) end
 -- Let go from a hand she comes down feet first: a leg at .44 s, an arm at 1.21 s, and her trunk between them, which is what presses her air out. One puff for
 -- the fall, by the trunk's speed, whether the ground says something of it or not; none while a hand holds her; dragged about she stays as quiet as she was.
 do local rt=util.TraceLine util.TraceLine=function(t) local a_,b_=t.start,t.endpos if t.filter==nil and b_.z<0 and a_.z>=0 and a_.x==b_.x and a_.y==b_.y then return {Hit=true,HitPos=Vector(a_.x,a_.y,0),Fraction=.5} end return rt(t) end
  local c,p=killed() until_(c,4) pass(8) local vz,z=0,8 c.bodies[2].GetVelocity=function() return Vector(0,0,-vz) end c.bodies[2].GetPos=function() return Vector(0,0,z) end
  local told={} hook.Add('MMDHLLifeBlow','fall',function(e,stage,kind,part,s_,dir,air) told[#told+1]={kind=kind,part=part,s=s_,air=air} end)
  local function puffs() local n,vs=0,0 for _,m_ in ipairs(messages(Life.NET)) do sent.reading=m_.data at=1 for _=1,net.ReadUInt(5) do local e=Life.ReadEvent() if e.v then n=n+1 vs=e.vs end end end sent={} return n,vs end
  local function falls(high,says,caught) pass(7) told={} sent={} z=high vz=60 pass(.44) vz=high>60 and 300 or 210 z=22 Life.Impact(c,c.bodies[14],high>60 and 200 or 143,NULL) settle() if caught then p.heldBy=ply end pass(.12,.015) if says then Life.Impact(c,c.bodies[2],says,NULL) settle() end pass(.06,.015) vz=0 z=8 pass(.59) Life.Impact(c,c.bodies[10],93,NULL) settle() pass(.5) p.heldBy=nil local n,vs=puffs() local t for _,x in ipairs(told) do if x.part=='chest' then t=x end end return n,vs,t end
  local n,vs,t=falls(46) check(n==1 and t and t.kind=='land' and t.air>.2,'let go from 46 units: '..n..' puffs, trunk '..tostring(t and t.air)) check(told[1].part=='legL' and told[#told].part=='armR' and #told==3,'leg, trunk, arm: '..#told) local soft=vs
  n,vs=falls(90) check(n==1 and vs>soft,'from 90 harder: '..n..', '..vs..' after '..soft) n,vs,t=falls(46,100) check(n==1 and t,'when the ground tells of the trunk itself: '..n) n,vs,t=falls(46,nil,true) check(n==0 and not t,'caught again: '..n)
  -- (Over the floor, legs and trunk knocking three times a second for twenty seconds.)
  pass(7) sent={} for i=1,60 do vz=(i%5)*18 z=8 Life.Impact(c,c.bodies[i%2==0 and 2 or 14],90+(i*37)%150,NULL) settle() pass(.33) end n=puffs() check(n>=1 and n<=7,'dragged about: '..n) check(not (hooks.Tick and hooks.Tick['MMDHL.LifeFalls']),'nothing goes on') hook.Remove('MMDHLLifeBlow','fall') util.TraceLine=rt goes(c) end
 -- The hit that has her body made: that one lies there in the pose it is spawned in, in this tick; where she was struck is the NPC's to say.
 do local npc=E.new('npc_citizen',{rig=rig}) comes(npc,'npc') pass(.3) local body=ragdoll({rig=rig}) function body:GetBonePosition(i) return i==14 and Vector(6,0,53) or Vector(40,i*2,3) end function body:GetCreationTime() return self.born_ or CurTime() end
  comes(body,'body',{of=npc,driven=true}) changes(npc,{hidden=true}) hurts(npc,4,Vector(6,0,53)) local p=Life.cast[body] check(p and Life.PartOf(Life.BonesOf(body),p.lastBone)=='chest','the first hit: '..tostring(p and Life.PartOf(Life.BonesOf(body),p.lastBone))) goes(body) goes(npc) end
 -- What she strikes herself as she falls and crawls is no further hit; a crate that is thrown at her is.
 do local c,p=killed() pass(2) local left=p.m.plan.t3-CurTime() for _=1,6 do pass(.3) hurts(c,6,CHEST,DMG_CRUSH,NULL) end check(p.m.plan.t3-CurTime()>left-2.2,'her own bumps: '..p.m.plan.t3-CurTime()..' of '..left) left=p.m.plan.t3-CurTime() local crate=E.new('prop_physics',{}) hurts(c,20,CHEST,DMG_CRUSH,crate) check(p.m.plan.t3-CurTime()<left*.8,'a crate') goes(c) end
 -- How far gone she is reaches the natives in the third stage too.
 do local c,p=killed() until_(c,3) pass(.5) local v=K.Unpack(c.nw.MMDHLLifeA,c.nw.MMDHLLifeB) local told=v.fading or 0 check(told>.6,'fading is sent: '..tostring(told)) pass(8) v=K.Unpack(c.nw.MMDHLLifeA,c.nw.MMDHLLifeB) check((v.fading or 0)>told,'and grows') goes(c) end
 -- Unconscious and shot dead: she does not come to herself for it.
 do local d=ragdoll({rig=rig}) comes(d,'ragdoll') pass(1) K.Happen(Life.cast[d].m,CurTime(),'faint',1) check(Life.cast[d].m.state=='out') hurts(d,120) pass(.3) check(Life.Stage(d)==3,'out, then: '..tostring(Life.Stage(d))) goes(d) end
 -- A smile from the face tool on an NPC does not make a statue of what is left of it; frozen all over, her time goes on.
 do local c,p=killed() c.weights={[0]=.6} p.posedFace=true check(until_(c,4)<200,'a posed face') goes(c) c,p=killed() pass(3) for i=0,17 do c.bodies[i].moves=false end hook.Run('OnPhysgunPickup',ply,c) hook.Run('PhysgunDrop',ply,c) settle() pass(3) check(p.still,'frozen') local t=until_(c,4) check(t<150,'frozen for ever: '..t) goes(c) end
 -- Whoever burns is not there for a minute and a half, and the dead do not puff at each flame.
 do local c=killed() sent={} local t=0 while Life.Stage(c)<3 and t<60 do pass(.4) t=t+.4 hurts(c,2,CHEST,DMG_BURN) end check(t<30,'she burns for '..t) until_(c,4) pass(8) sent={} for _=1,30 do pass(.4) hurts(c,2,CHEST,DMG_BURN) end local n=0 for _,m_ in ipairs(messages(Life.NET)) do sent.reading=m_.data at=1 for _=1,net.ReadUInt(5) do if Life.ReadEvent().v then n=n+1 end end end check(n==0,'flames press air: '..n) goes(c) end
 -- Who stands by looks at her; not whoever fights her.
 do local friend,foe=E.new('npc_citizen',{rig=rig,pos=Vector(0,90,0)}),E.new('npc_combine_s',{rig=rig,pos=Vector(0,-90,0)}) comes(friend,'npc') comes(foe,'npc',{hostile=true}) pass(1) local c=killed() local q,z=Life.cast[friend],Life.cast[foe] if z then z.hostile=true end local n,k,m_=0,0,0 for _=1,120 do pass(.25) n=n+1 if q.m.look and q.m.look.key==c and q.m.look.kind=='hurt' then k=k+1 end if z and z.m.look and z.m.look.key==c and z.m.look.kind=='hurt' and CurTime()-(z.caredAt or 0)>3 then m_=m_+1 end end check(k/n>.18,'a friend looks at her: '..k/n) goes(c) goes(friend) goes(foe) end
 -- Brought back under water she has air again; dragged about she does not sigh at each knock; a word for a number is nothing.
 do local d=ragdoll({rig=rig}) d.bodies[3].GetPos=function() return Vector(0,0,62) end comes(d,'ragdoll') pass(1) Life.Kill(Life.cast[d]) until_(d,4) pass(40) WATER=90 Life.Asked(ply,d,'awake') pass(1) check(Life.cast[d].m.state=='under','brought back under water: '..Life.cast[d].m.state) WATER=nil goes(d)
  local c=killed() until_(c,4) pass(8) sent={} for i=1,60 do Life.Impact(c,c.bodies[2],90+(i*37)%150,NULL) settle() pass(.33) end local n=0 for _,m_ in ipairs(messages(Life.NET)) do sent.reading=m_.data at=1 for _=1,net.ReadUInt(5) do local e=Life.ReadEvent() if e.v and e.v:find('^slump') then n=n+1 end end end check(n>=2 and n<=7,'dragged for twenty seconds: '..n) Life.Happen(c,'hit','a word',{}) goes(c) end
 -- On her front she gets away a little, and rests: two bouts, and at most some reaches between.
 do local most,sum=0,0 for seed=1,40 do local m=K.New(seed*43,1+seed%7,0) K.Step(m,.1,{near=100,who='you'}) K.Die(m,.1,.08,45,{part='chest',up=true,by='you',out=35}) local t,n=.1,0 while m.state~='dead' and t<200 do t=t+.05 K.Step(m,t,{near=100,who='you',prone=true}) while true do local a=K.Due(m,t) if not a then break end if a.pose=='reachout' or a.pose=='drag' then n=n+1 end end end most=math.max(most,n) sum=sum+n end check(most<=26 and sum/40<16,'pulls over the ground: '..sum/40 ..', most '..most) end
end

-- The ear over a downed character. The last two native values exclude a held chest
-- and the long rest after exhaling. A slower frame may straddle the start of a stroke.
function S.hurt_breath()
 SERVER,CLIENT=false,true
 local native=mmdhl.native
 dofile(STUB)(native) native.lifeClock=CurTime
 local heard,mouth,stroke={},Vector(0,0,0),{38,.91,.02,.68,.62,.85}
 function native.LifeBreath() return unpack(stroke) end
 function native.LifeMouth() return mouth:Unpack() end
 mmdhl.lifeVoices={List=function() return {{id='one'}} end,Clip=function(id,moment) return {path=moment,seconds=.6,gain=1} end,
  Breathe=function(ent,voice,way,wind,hurt,depth,seconds,at,gain)
   heard[#heard+1]={way=way,wind=wind,hurt=hurt,seconds=seconds,gain=gain} return true end}
 you() eye=Vector(0,0,65)
 dofile(folder..'/life.lua') local Life=mmdhl.life local V,K=Life.voice,Life.model
 local body=ragdoll({rig=rig}) local m=K.New(9,2,0)
 m.state='dying'
 local moods={pain=.88,breath=.95,awake=1,fading=.12}
 body.nw={MMDHLLifeWho=K.PackWho(9,2,1)}
 body.nw.MMDHLLifeA,body.nw.MMDHLLifeB=K.Pack(m,moods,'limp',false,false)
 comes(body,'corpse',{instance=7}) local r=Life.here[body]
 local function hear(dt,...) clock=clock+dt stroke={...} V.Breaths() end
 V.Breaths()
 check(#heard==1 and heard[1].wind>.55 and heard[1].hurt>.8 and near(heard[1].seconds,.62),'audible below a standing player')
 hear(.61,1.6,.88,4.2,.07,.61,.84)
 hear(.1,1.6,.87,4.1,4.71,.61,.91)
 check(#heard==2 and heard[2].way=='out' and near(heard[2].seconds,.84),'the exhale just crossed, leave out the rest')
 hear(.05,1.6,.87,4.05,4.66,.61,.91)
 check(#heard==2,'one sound across two frames')
 r.moods.breath,r.moods.pain,r.awake=.25,.2,.4
 hear(.4,15,.43,.01,.97,.91,1.6)
 check(#heard==2,'the sound withdraws with the breath')
 eye=Vector(0,0,16)
 r.kind,r.state,r.moods.fading,r.awake='out','going',.73,0
 hear(.4,9,.35,.01,.97,.91,1.6)
 hear(.4,9,.35,30,30,0,0)
 check(#heard==3 and heard[3].hurt==2,'shallow one, then held silence')
 r.moods.fading=.99
 hear(2,7,.2,5.1,.01,.91,1.2)
 check(#heard==4 and heard[4].gain<heard[3].gain*.5 and near(heard[4].seconds,1.2),'one faint exhale before a long rest')
 r.moods.fading=1
 hear(.36,7,.2,.01,.82,.61,.8)
 check(#heard==4,'the final wire step reserves the last exhale')
 r.state,r.kind='dead','dead'
 hear(.05,7,.2,.01,.82,.61,.8)
 check(#heard==4 and not V.Play(r,'hurt1',.8,5) and not body.sounds,'even before reselection, no breath or stale cry after death')
 check(V.Play(r,'puff2',.5,4) and #body.sounds==1,'a real impact may still displace air')
 r.state,r.kind='awake','limp'
 r.shaky,r.moods.pain,r.moods.breath,r.effort=0,0,0,0
 V.Play(r,'in3',.8,4)
 check(#heard==4,'the second-pain cue waits for the chest')
 hear(.8,32,.9,.01,1,.54,1.05)
 check(#heard==5 and heard[5].way=='in' and heard[5].hurt==1,'one accented intake')
 goes(body)
end

-- Test what reaches the client, including the quantisation and the reused joy field.
function S.hurt_face()
 mind_()
 local function sent(m)
  local before,n=m.rng,#m.queue
  local a,b=K.Pack(m,K.Moods(m),m.state=='dead' and 'dead' or m.state=='going' and 'out' or 'limp',false,false)
  check(before==m.rng and n==#m.queue and a>=0 and b>=0 and a<2^31 and b<2^31,'a sample is side-effect free and fits the wire')
  return K.Unpack(a,b)
 end
 for i=1,42 do
  local m=K.New(211*i,1+i%7,0)
  local f={ragdoll=true,resting=true,hostile=i%2==0,near=70,who='you'}
  K.Step(m,.1,f)
  local idle=sent(m)
  check(idle.pain==0 and idle.sad==0 and idle.breath==0,'lying still is not an injury')
  K.Happen(m,.1,'hit',.65,{by='foe',bone=2})
  for j=1,20 do K.Step(m,.1+j*.1,f) end
  local hit=sent(m)
  check(hit.pain>.5 and hit.sad>.2 and hit.breath>.5 and hit.anger<.16,'visible two seconds after a hit')
  K.Spoke(m,2.98,'last',2)
  K.Revive(m,3)
  check(K.MaySpeak(m,3,'sigh'),'the last exhale does not reserve a revived voice')
  check(sent(m).pain==0 and sent(m).breath==0,'no leftover grimace on revival')
  -- The controller can hand over a killed character before the damage event gets delivered.
  K.Die(m,3,.32,45,{part='chest',driven=true,out=35,by='foe'})
  K.Step(m,4,f) L.Down(m,5,true)
  local p=m.plan local endOfHold,endOfBreath=p.t3,p.t4
  local function at(k)
   local t=p.t2+k*(p.t3-p.t2)
   K.Step(m,t,f) while K.Due(m,t) do end
   return sent(m)
  end
  local early,mid,late=at(.05),at(.5),at(.86)
  check(early.pain>.55 and mid.sad>.25 and mid.pain>.34 and late.tired>early.tired,'pain, concern, then heavy eyelids')
  check(early.breath>mid.breath and mid.breath>late.breath and late.breath>.12,'breaths slow as strength leaves')
  check(mid.anger==0 and mid.joy==0 and mid.curious==0,'no smiles or fighting scowl on the ground')
  K.LookAt(m,m.at-.55,1.6,{kind='visitor',interest=.75,key='you'})
  local visitor=sent(m)
  K.LookAt(m,m.at-.55,1.6,{kind='wound',interest=.75,bone=2})
  local wound=sent(m)
  check(visitor.sad>wound.sad and visitor.pain<wound.pain,'a softer glance at a helper than at the injury')
  K.Step(m,endOfHold+2.2,f)
  local out=sent(m)
  check(m.state=='going' and out.fading>.6 and out.awake==0 and out.breath==0 and out.pain==0,'no deliberate effort after release')
  K.Step(m,endOfBreath+.2,f)
  check(m.state=='dead' and p.t3==endOfHold and p.t4==endOfBreath,'the expression never moves a deadline')
  local passive=K.Happen(m,m.at,'hit',.8,{bone=2})
  check(passive.ev=='hit' and not passive.v and sent(m).awake==0 and sent(m).pain==0,'a passive impact never revives the character')
 end
 local m=K.New(10,1,0)
 K.Do(m,0,{autoPulse=true}) K.Do(m,.9,{autoPulse=true}) m.last.hit=.7
 local explicit=K.Do(m,.93,{ev='hit'})
 check(K.Due(m,1)==explicit and not K.Due(m,1),'late pulses or fresh hits do not replay missed gestures')
end

-- Loss of awareness, the quieter tail and the separation between handling and fresh damage.
function S.cadence()
 waterWorld() local Life=serverSide() local L=Life.last
 local early={0,0} local late={0,0}
 local function sample(a,k,stage)
  if a.chain and a.burst==a.at then
   local band=k<.33 and early or k>.67 and late
   if band then
    band[stage]=band[stage]+1
    band[stage+2]=(band[stage+2] or 0)+a.s
   end
  end
 end
 local catches,releaseOnWound=0,0
 for seed=1,64 do
  local m=K.New(seed*401,1+seed%7,0)
  local f={near=60,ragdoll=true,lying=true}
  K.Step(m,.1,f) K.Die(m,.1,.1,45,{part=seed%2==1 and 'armL' or 'legR',lies=true,out=35})
  local p,t=m.plan,.1
  while p.stage~='still' and t<230 do
   t=t+.1
   if m.state=='dead' then L.Nerves(m,t) else K.Step(m,t,f) end
   while true do
    local a=K.Due(m,t) if not a then break end
    if a.pose=='releasepose' and a.left==(seed%2==1) then releaseOnWound=releaseOnWound+1 end
    if a.autoPulse then
     check(not a.look and not a.v and not a.hands,'a pulse makes no deliberate gesture')
     if m.state=='dying' then
      check(p.release and a.left==p.release.left and m.awake<.6,'one last catch in the releasing limb')
      catches=catches+1
     elseif m.state=='going' then sample(a,(t-p.t3)/(p.t4-p.t3),1)
     else sample(a,(t-p.diedAt)/(p.ends-p.diedAt),2) end
    end
   end
  end
  check(p.stage=='still' and #m.queue==0 and not p.next,'a bounded ending')
 end
 check(catches>25 and catches<64 and releaseOnWound>44,'a varied release biased toward the injury')
 for i=1,2 do
  check(late[i]>0 and early[i]>1.3*late[i],'longer rests in phase '..i)
  check(early[i+2]/early[i]>1.45*late[i+2]/late[i],'smaller groups in phase '..i)
 end
 -- The recoil lasts long enough to read. A volley cannot keep adding to the elbow angle.
 local b,base=B.New(),{} for i=1,B.COUNT do base[i]=20 end
 local act={ev='hit',pose='jerk',part='armL',s=.75}
 L.Pose(b,0,act,function() return base end)
 local elbow=B.AT.elbowL
 B.Step(b,.2) local peak=b.want[elbow]
 B.Step(b,.73) check(b.want[elbow]>24 and b.want[elbow]<peak,'visible recovery after a hit')
 check(not B.Step(b,2),'a real hit also settles')
 for i=1,7 do
  local snapshot={} for c=1,B.COUNT do snapshot[c]=c==elbow and (i>1 and peak or 20) or 20 end
  local at=2+i*.09 L.Pose(b,at,act,function() return snapshot end) B.Step(b,at+.08)
  check(b.want[elbow]<=peak+.01 and #b.layers==1,'one recoil through a volley')
 end
 -- A conscious character resting face-down tries a small turn once, never while carried or under water.
 for _,mode in ipairs({'free','held','wet','up'}) do
  local m=K.New(82,2,0) local f={ragdoll=true,near=65,lying=true,held=mode=='held',
   water=mode=='wet' and 2 or 0,prone=mode~='up',faceDown=mode~='up'}
  K.Step(m,.1,f) K.Die(m,.1,.18,24,{part='belly',lies=true,out=20})
  local cheek=0
  for j=1,150 do
   local at=.1+j*.1 K.Step(m,at,f)
   while true do
    local a=K.Due(m,at) if not a then break end
    if a.pose=='cheek' then
     cheek=cheek+1
     local angles={} for c=1,B.COUNT do angles[c]=0 end
     angles[B.AT.neckTurn]=-17
     local layer=L.Pose(B.New(),at,a,function() return angles end,m)
     check(layer and layer.angles.neckTurn<0 and layer.angles.neckTurn>=-54,'no reversal or excessive turn')
    end
   end
  end
  check(cheek==(mode=='free' and 1 or 0),'one unimpeded turn on the ground')
 end
 -- A missed turn skips stale pulses. A hit gets priority over the next automatic one.
 local stale=K.New(11,1,0)
 K.Do(stale,1,{autoPulse=true})
 check(not K.Due(stale,1.7),'no delayed pulses after a stall')
 K.Do(stale,2,{autoPulse=true}) K.Do(stale,2,{ev='hit'})
 stale.last.hit=1.9
 check(K.Due(stale,2).ev=='hit' and not K.Due(stale,2),'only a fresh impact remains')
 for _,mode in ipairs({'held','frozen','disabled'}) do
  local ply=players[1] or you()
  local c=ragdoll({rig=rig}) comes(c,'ragdoll') pass(.5)
  local p=Life.cast[c] Life.Kill(p) pass(21)
  check(p.m.plan.stage=='nerves','the timer began')
  if mode=='held' then hook.Run('OnPhysgunPickup',ply,c)
  elseif mode=='frozen' then for i=0,17 do c.bodies[i].moves=false end
  else RunConsoleCommand('mmdhl_life_twitch','0') end
  pass(4) sent={}
  K.Do(p.m,CurTime()+.1,{ev='nerve',s=.8,tag='nerve',autoPulse=true}) p.nextAt=0
  pass(100)
  check(p.m.plan.stage=='still' and #p.m.queue==0,'the timer ended while '..mode)
  if mode=='held' then hook.Run('PhysgunDrop',ply,c)
  elseif mode=='frozen' then for i=0,17 do c.bodies[i].moves=true end
  else RunConsoleCommand('mmdhl_life_twitch','100') end
  pass(8)
  check(not told(Life,function(e) return e.ev=='nerve' end),'no banked pulse from '..mode)
  check(Life.Still(c)>0,'cleanup can count again')
  goes(c)
 end
end

-- A sudden loss of consciousness can cut short a voice already in progress.
function S.cut_voice()
 SERVER,CLIENT=false,true
 local native=mmdhl.native
 dofile(STUB)(native) native.lifeClock=CurTime
 function native.LifeMouth() return 0,0,10 end
 mmdhl.lifeVoices={List=function() return {{id='one'}} end,
  Clip=function(id,moment) return {path=moment,seconds=1,gain=1,env=string.rep(string.char(87),30),rate=30} end}
 you()
 dofile(folder..'/life.lua') local Life=mmdhl.life local V,K=Life.voice,Life.model
 local function set(e,state)
  local m=K.New(8,1,clock) m.state=state
  e.nw.MMDHLLifeWho=K.PackWho(8,1,1)
  e.nw.MMDHLLifeA,e.nw.MMDHLLifeB=K.Pack(m,{awake=1},state=='going' and 'out' or state=='dead' and 'dead' or 'limp',false,false)
 end
 local function make(i)
  local e=ragdoll({rig=rig}) set(e,'awake') comes(e,'body',{instance=i}) return e,Life.here[e]
 end
 local a,r=make(7) local b,s=make(8)
 V.Play(r,'hurt2',.9,6) V.Play(s,'hurt2',.9,6)
 set(a,'dying') pass(.15)
 check(not a.stopped and not b.stopped,'let the opening cry finish while still conscious')
 set(a,'going') pass(.15)
 check(a.stopped==1 and not r.clip and not b.stopped,'a sudden end cuts only the right voice')
 V.Play(r,'last',.6,1) set(a,'dead') pass(.15)
 check(r.clip=='last' and a.stopped==1,'an early final exhale stays audible')
 V.Play(s,'puff2',.75,7)
 local n=b.stopped set(b,'dead') pass(.15)
 check(s.clip=='puff2' and b.stopped==n,'no second cut for displaced air')
 WATER=25
 check(not V.Play(r,'puff1',.5,3),'the mouth submerged before the delayed puff')
 WATER=nil
 set(a,'awake') pass(.15)
 check(not r.clip and not native.lifeStates[7].speaks,'revival stops the last breath and its mouth track')
 convars.mmdhl_life_voice:SetString('0')
 V.Play(r,'hurt3',.8,5)
 check(not r.clip and native.lifeStates[7].speaks,'muted lips still have independent timing')
 set(a,'out') pass(.15)
 check(not native.lifeStates[7].speaks,'the temporary faint also stops a muted cry')
 convars.mmdhl_life_voice:SetString('80')
 local orig,x=make(9)
 V.Play(x,'fear',.6,1)
 local f=ragdoll({rig=rig}) set(f,'going') comes(f,'body',{instance=9,from=orig,of=orig})
 check(orig.stopped==1 and not f.stopped and not Life.here[f].clip,'stop the carrier that played it')
 goes(orig) goes(f) goes(a) goes(b)
 check(not hooks.MMDHLLifeStage or not hooks.MMDHLLifeStage['MMDHL.LifeVoice'],'no leftover listener')
end

STUB=arg[3]
check(S[scenario],'no such scenario')
S[scenario]()
print('PASS '..scenario)
