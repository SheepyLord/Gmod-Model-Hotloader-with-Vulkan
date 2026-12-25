-- ADR 0273: the Model Hotloader's per-frame work with no character model, and with a few. Loads client.lua and
-- carrier.lua (which includes native_render.lua) in the client realm under LuaJIT, with the game's API stubbed, and
-- runs frames: the entity list, the natives' idle check and the per-frame hooks; a server_ scenario loads carrier.lua
-- in the server realm and runs its ticks. One scenario per run; prints PASS <scenario>, and for measure the counts of
-- a frame.
-- usage: luajit hotloader_idle_frames_harness.lua <scenario> <lua/mmdhl folder>
local scenario,folder=arg[1],arg[2]
local function noop() end
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..why,2) end end
local serverRealm=scenario:sub(1,7)=='server_'
SERVER,CLIENT=serverRealm,not serverRealm
bit=require('bit')
EF_NODRAW=32 STUDIO_SHADOWDEPTHTEXTURE=1073741824 STUDIO_SSAODEPTHTEXTURE=536870912 RENDERGROUP_BOTH=9
RT_SIZE_NO_CHANGE=0 MATERIAL_RT_DEPTH_SEPARATE=1 NOTIFY_ERROR=1 VERSIONSTR='test' FCVAR_ARCHIVE=128
local now,frame=100,1
function RealTime() return now end
function SysTime() return now end
function CurTime() return now end
function FrameNumber() return frame end
function RealFrameTime() return 1/60 end
engine={TickCount=function() return frame end}
function ErrorNoHalt(text) error(text) end
function math.Clamp(v,low,high) return math.min(math.max(v,low),high) end
function istable(v) return type(v)=='table' end
function isstring(v) return type(v)=='string' end
function isnumber(v) return type(v)=='number' end
function isfunction(v) return type(v)=='function' end
function IsValid(v) return type(v)=='table' and v.valid~=false end
NULL={valid=false}
-- Zero timers wait for passTime().
local waiting={}
timer={Simple=function(_,fn) waiting[#waiting+1]=fn end,Create=noop,Remove=noop}
local function passTime() local list=waiting waiting={} for _,fn in ipairs(list) do fn() end return #list end
-- Vectors and angles, as much of them as the files use while these frames run.
local V={} V.__index=V
function Vector(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
V.__unm=function(a) return Vector(-a.x,-a.y,-a.z) end
V.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end
V.__sub=function(a,b) return Vector(a.x-b.x,a.y-b.y,a.z-b.z) end
V.__mul=function(a,b) if type(a)=='number' then a,b=b,a end return Vector(a.x*b,a.y*b,a.z*b) end
function V:GetNormalized() local l=math.sqrt(self.x^2+self.y^2+self.z^2) return Vector(self.x/l,self.y/l,self.z/l) end
function V:Angle() return {Right=function() return Vector(1,0,0) end,Up=function() return Vector(0,0,1) end,Forward=function() return Vector(0,1,0) end} end
function V:DistToSqr(o) return (self.x-o.x)^2+(self.y-o.y)^2+(self.z-o.z)^2 end
function EyePos() return Vector() end
function EyeAngles() return Vector():Angle() end
local function convar(default) local value=default return {GetBool=function() return tonumber(value)~=0 end,GetInt=function() return tonumber(value) or 0 end,
 GetFloat=function() return tonumber(value) or 0 end,SetInt=function(_,v) value=tostring(v) end,SetBool=function(_,v) value=v and '1' or '0' end} end
local convars={mat_queue_mode=convar('2')}
function CreateClientConVar(name,default) convars[name]=convars[name] or convar(default) return convars[name] end
CreateConVar=CreateClientConVar
function GetConVar(name) return convars[name] end
function RunConsoleCommand(name,value) if convars[name] then convars[name]=convar(value) end end
cvars={AddChangeCallback=noop}
scripted_ents={Register=noop}
function GetRenderTargetEx(name) return {GetName=function() return name end} end
net={Receive=noop,Start=noop,WriteString=noop,WriteUInt=noop,SendToServer=noop}
notification={AddLegacy=noop}
util={TableToJSON=function() return '{}' end,JSONToTable=function() return nil end,AddNetworkString=noop}
file={Exists=function() return false end,Read=function() return nil end,CreateDir=noop,Write=noop}

local hooks={}
hook={Add=function(event,id,fn) hooks[event]=hooks[event] or {} hooks[event][id]=fn end,
 Remove=function(event,id) if hooks[event] then hooks[event][id]=nil end end,
 GetTable=function() return hooks end,
 Run=function(event,...) for _,fn in pairs(hooks[event] or {}) do fn(...) end end}
local function callHook(event,id,...) local fn=hooks[event] and hooks[event][id] check(fn,'no '..event..' hook '..id) return fn(...) end

-- Entities: an asset read is a check of whether the entity carries a model.
local reads,findByClass,getAll=0,0,0
local E={} E.__index=E
local all,nextIndex={},1
local function entity(fields)
 local e=setmetatable(fields or {},E)
 e.class=e.class or 'prop_physics' e.nw2=e.nw2 or {}
 if e.index==nil then e.index=nextIndex nextIndex=nextIndex+1 end
 return e
end
function E:EntIndex() return self.index end
function E:GetClass() return self.class end
function E:GetModel() return self.model or 'models/props_c17/oildrum001.mdl' end
function E:GetNW2String(k,d) if k=='MMDHLAsset' then reads=reads+1 end local v=self.nw2[k] if v==nil then return d end return v end
function E:GetNW2Bool(k,d) local v=self.nw2[k] if v==nil then return d end return v end
function E:GetNW2Int(k,d) local v=self.nw2[k] if v==nil then return d end return v end
function E:GetNW2Entity(k) return self.nw2[k] or NULL end
function E:GetNWEntity(k) return self.nw and self.nw[k] or NULL end
function E:IsPlayer() return self.class=='player' end
function E:Alive() return self.dead~=true end
function E:Health() return self.dead and 0 or 100 end
function E:IsNPC() return self.class:sub(1,4)=='npc_' end
function E:IsNextBot() return self.nextbot==true end
function E:IsRagdoll() return self.class=='prop_ragdoll' or self.class=='class C_ClientRagdoll' end
-- A networked value as the game sets it: every listener hears of it before it changes.
local function networked(e,k,v) hook.Run('EntityNetworkedVarChanged',e,k,e.nw2[k],v) e.nw2[k]=v end
E.SetNW2String,E.SetNW2Bool,E.SetNW2Int,E.SetNW2Float,E.SetNW2Entity=networked,networked,networked,networked,networked
function E:GetNoDraw() return false end
function E:IsEffectActive() return false end
function E:IsDormant() return false end
function E:GetPhysicsObjectCount() return 0 end
function E:GetInstance() return 0 end
function E:GetAsset() return '' end
function E:GetPos() return Vector() end
function E:GetFlexScale() return 1 end
function E:GetFlexWeight(i) return self.flex and self.flex[i] or 0 end
function E:GetNW2Float(k,d) local v=self.nw2[k] if v==nil then return d end return v end
-- In the game: OnEntityCreated runs as each entity is made; EntityRemoved as it goes.
local function spawn(fields) local e=entity(fields) all[#all+1]=e callHook('OnEntityCreated','MMDHL.CarrierCandidates',e) return e end
-- (A removal is told of at once; the entity itself stays valid until the tick is over.)
local function beginRemoval(e) callHook('EntityRemoved','MMDHL.CarrierCandidates',e,false) end
local function remove(e)
 beginRemoval(e) e.valid=false
 for i,o in ipairs(all) do if o==e then table.remove(all,i) break end end
end
-- The server gives an entity a model; with announce, the change hook runs as the game's does (before the value).
local function setAsset(e,asset,announce)
 if announce then hook.Run('EntityNetworkedVarChanged',e,'MMDHLAsset',e.nw2.MMDHLAsset,asset) end
 e.nw2.MMDHLAsset=asset
end
ents={GetAll=function() getAll=getAll+1 local out={} for i,e in ipairs(all) do out[i]=e end return out end,
 FindByClass=function(class) findByClass=findByClass+1 local out={} for _,e in ipairs(all) do if e.class==class then out[#out+1]=e end end return out end,
 CreateClientside=function(class) return entity({class=class,index=-1}) end}
local localPlayer=entity({class='player',GetFOV=function() return 75 end}) all[#all+1]=localPlayer
function LocalPlayer() return localPlayer end

-- The natives: the frame step and the render-cache sweep counted, the morphs sent recorded.
local natives={PrepareFrame=0,PruneRenderCache=0}
local sent={}
mmdhl={L=function(key) return key end,Localize=function(text) return text end,Decode=function(v) return v end,
 native={SetNativeVertexCache=noop,CheckRenderer=function() return true end,RenderStats=function() return {} end,
  PrepareFrame=function() natives.PrepareFrame=natives.PrepareFrame+1 return 0 end,
  PruneRenderCache=function() natives.PruneRenderCache=natives.PruneRenderCache+1 end,
  GetBounds=function() end,GetBoundsValues=function() end,GetDrawAge=function() return 0 end,SubmitPresentationMatrixBatch=function() return true end,
  SetMorphs=function(handle,json) sent[#sent+1]={handle=handle,json=json} return true end}}
local instancesHeld=false
-- instances.lua's part of the render boundary: a fresh list.
function mmdhl.UpdateClientInstances() mmdhl.InvalidateEntityList() mmdhl.Entities() end
function mmdhl.HasClientInstances() return instancesHeld end
-- GMod's continue as LuaJIT's goto: each continue jumps to a label put before the end of its innermost loop (a label
-- at the end of a block is outside the scope of the block's locals). Strings and comments are copied as they are.
local keywords={['function']=true,['if']=true,['do']=true,['for']=true,['while']=true,['repeat']=true,['end']=true,['until']=true,['continue']=true}
local function glua(path)
 local f=assert(io.open(path,'rb')) local src=f:read('*a') f:close()
 local out,stack,labels,i,n,previous={},{},0,1,#src,''
 local function loop() for k=#stack,1,-1 do local b=stack[k] if b.kind=='loop' then return b end if b.kind=='function' then return end end end
 while i<=n do
  local c=src:sub(i,i)
  local long=src:match('^%-%-%[(=*)%[',i)
  if long then local _,j=src:find(']'..long..']',i,true) j=j or n out[#out+1]=src:sub(i,j) i=j+1
  elseif src:sub(i,i+1)=='--' then local j=src:find('\n',i,true) or n out[#out+1]=src:sub(i,j) i=j+1
  elseif src:match('^%[=*%[',i) then local eq=src:match('^%[(=*)%[',i) local _,j=src:find(']'..eq..']',i,true) j=j or n out[#out+1]=src:sub(i,j) i=j+1 previous='string'
  elseif c=='"' or c=="'" then
   local j=i+1 while j<=n and src:sub(j,j)~=c do if src:sub(j,j)=='\\' then j=j+1 end j=j+1 end
   out[#out+1]=src:sub(i,j) i=j+1 previous='string'
  elseif c:match('[%a_]') then
   local word=src:match('^[%w_]+',i) i=i+#word
   if keywords[word] and previous~='.' and previous~=':' then
    if word=='function' or word=='if' or word=='repeat' then stack[#stack+1]={kind=word=='repeat' and 'loop' or word}
    elseif word=='for' or word=='while' then stack[#stack+1]={kind='header'}
    elseif word=='do' then local top=stack[#stack] if top and top.kind=='header' then top.kind='loop' else stack[#stack+1]={kind='do'} end
    elseif word=='end' or word=='until' then local top=table.remove(stack) if top and top.label then out[#out+1]='::'..top.label..':: ' end
    elseif word=='continue' then local b=assert(loop(),path..': continue outside a loop') if not b.label then labels=labels+1 b.label='mmdhl_continue'..labels end word='goto '..b.label end
   end
   out[#out+1]=word previous=word
  else out[#out+1]=c if not c:match('%s') then previous=c end i=i+1 end
 end
 return table.concat(out)
end
local function run(path) return assert(loadstring(glua(path),'@'..path))() end
function include(path)
 if path=='mmdhl/native_render.lua' then run(folder..'/native_render.lua') end
end
if not serverRealm then run(folder..'/client.lua') end
run(folder..'/carrier.lua')
-- measure also runs against the files before ADR 0273, which have neither; the server has no native_render.lua.
if scenario~='measure' and not serverRealm then check(mmdhl.HasLegacyRagdolls and mmdhl.NativeIdle,'carrier.lua or native_render.lua lacks the idle helpers') end

local function step(seconds) now=now+(seconds or 1/60) frame=frame+1 end
-- One frame of the hooks that run whatever the map holds.
local function runFrame(seconds)
 step(seconds)
 callHook('Think','MMDHL.NativeVisuals') callHook('Think','MMDHL.RenderMode')
 callHook('PreRender','MMDHL.Shadows')
 callHook('PostDrawOpaqueRenderables','MMDHL.PendingVisuals',false,false)
 callHook('PostDrawTranslucentRenderables','MMDHL.PendingVisuals',false,false)
 callHook('PostDrawTranslucentRenderables','MMDHL.Models',false,false)
end
local function listed(e) for _,o in ipairs(mmdhl.Entities()) do if o==e then return true end end return false end
local function count() return #mmdhl.Entities() end
-- A busy map: 600 props, 40 ragdolls and 20 NPCs, none of them a character model.
local function busyMap() for i=1,600 do spawn() end for i=1,40 do spawn({class='prop_ragdoll'}) end for i=1,20 do spawn({class='npc_citizen'}) end end
-- Counts over frames.
local function measure(frames)
 local r,f,g,p,q=reads,findByClass,getAll,natives.PrepareFrame,natives.PruneRenderCache
 for _=1,frames do runFrame() end
 return (reads-r)/frames,(findByClass-f)/frames,(getAll-g)/frames,(natives.PrepareFrame-p)/frames,(natives.PruneRenderCache-q)/frames
end

if scenario=='pose_capture' then
 local bones,queries,allocs,submitted=56,0,0,0
 local rig={bones={},bodies={}}
 for i=1,bones do rig.bones[i]={} end
 for i=0,17 do rig.bodies[i+1]={bone=i*3} end
 local actor=entity({index=4,MMDHLClientInstance=7,MMDPresentationCheckAt=math.huge})
 local copy=entity({index=-1,MMDHLClientInstance=8,MMDHLCopyOf=actor,MMDPresentationCheckAt=math.huge})
 local actors={actor}
 local M={} M.__index=M
 function Matrix() allocs=allocs+1 return setmetatable({pos=Vector(),scale=Vector(1,1,1),angle={p=0,y=0,r=0}},M) end
 function M:GetTranslation() return self.pos end
 function M:GetAngles() return self.angle end
 function M:GetScale() return self.scale end
 function M:SetTranslation(pos) self.pos=pos end
 function M:Set(other) self.pos=other.pos self.scale=other.scale self.angle=other.angle end
 local function fill(ent,i,m)
  m.pos=Vector(frame*2+i,i,50+i) m.angle={p=i,y=frame,r=-i}
  m.scale=Vector(2,3,4)
  if ent==copy and i==1 then m.scale=Vector(0,0,0) end
  if ent==copy and i==2 then m.pos=Vector(10000,0,0) end
 end
 function E:InvalidateBoneCache() self.invalidated=frame end
 function E:SetupBones() check(self.invalidated==frame,'setup before invalidation') self.setup=frame end
 function E:GetBoneMatrix(i)
  queries=queries+1 check(self.setup==frame,'pose came from another frame')
  if i==self.missing then return end
  local m=Matrix() fill(self,i,m) return m
 end
 function E:GetBoneParent(i) return i-1 end
 function E:GetBoneCount() return self.reportedCount or bones end
 function V:Distance(o) return math.sqrt(self:DistToSqr(o)) end
 function E:NearestPoint() return self:GetPos() end
 function E:WorldSpaceCenter() return self:GetPos() end
 function E:IsDormant() return true end
 function math.AngleDifference(a,b) return a-b end
 render={GetViewSetup=function() return {origin=Vector(),angles=EyeAngles(),fov=75} end}
 CONTENTS_WATER,CONTENTS_SLIME=32,16
 util.PointContents=function(v) return v.z<=75 and CONTENTS_WATER or 0 end
 local n=mmdhl.native
 mmdhl.CarrierBoneMatrixMethod=E.GetBoneMatrix
 mmdhl.PhysicsSettingDefaults={}
 mmdhl.IsMMD=function() return true end
 mmdhl.GetRig=function() return rig end
 mmdhl.Entities=function() return actors end
 mmdhl.SyncMaterialState=noop
 mmdhl.SyncActorMorphs=noop
 mmdhl.HiddenFirstPerson=nil mmdhl.ClientRagdollAsleep=nil
 n.SetSecondaryQuality=function() return true end
 n.SetSecondaryWater=function() return true end
 CreateClientConVar('mmdhl_secondary_iterations','6')
 CreateClientConVar('mmdhl_secondary_buoyancy','1')
 GetConVar('mmdhl_update_lod'):SetInt(0)
 run(folder..'/physics_lod.lua') run(folder..'/secondary_water.lua')
 -- The physics level reads the bones only of a character that is not near the player.
 for _,e in ipairs({actor,copy}) do e.NearestPoint=function() return Vector(1500,0,0) end end
 local capturedFrame,refuse,lastBatch
 local function capture(handle,index,palette,time,f)
  check(handle==7 and index==4 and f==frame and time==CurTime(),'wrong capture identity')
  check(actor.setup==frame,'native read a cache before setup')
  if refuse then return false end
  for i,m in ipairs(palette) do fill(actor,i-1,m) end
  capturedFrame=f return true
 end
 n.CapturePresentationBones=capture
 n.SubmitPresentationMatrixBatch=function(batch,time,f)
  check(time==CurTime() and f==frame,'wrong batch time')
  submitted=submitted+1 lastBatch={}
  for i,entry in ipairs(batch) do
   local e=entry[1]==7 and actor or copy
   check(e.MMDPhysicsLOD.sampleAt==RealTime(),'LOD ran after submission')
   check(math.abs(e.MMDHLWaterLevel-75)<.25,'wrong water plane')
   if entry[2]==true then check(capturedFrame==f and e==actor,'stale native pose')
   else check(entry[2]==e.MMDRenderPose,'Lua batch used another palette') end
   lastBatch[i]=entry[2]
  end
  return true
 end
 local setting=GetConVar('mmdhl_native_bone_capture')
 check(setting:GetBool(),'bulk capture default')
 local function present(on)
  setting:SetBool(on) step() queries=0
  mmdhl.PrepareNativePresentation()
 end
 local private
 for _,on in ipairs({false,true,false,true}) do
  present(on)
  check(queries==(on and 0 or bones),'bone calls at switch '..tostring(on))
  check((lastBatch[1]==true)==on,'wrong submit path')
  for i,m in ipairs(actor.MMDRenderPose) do
   check(m.pos.x==frame*2+i-1 and m.scale.y==3 and m.angle.y==frame,'transposed, scaled or stale bone')
  end
  local last=actor.MMDPhysicsLOD.bones[51]
  check(last.pos.x==frame*2+51 and last.ang.y==frame,'body bone moved a frame late')
  if on then
   check(not private or private==actor.MMDRenderPose[8],'allocated a fresh matrix on a warm capture')
   private=actor.MMDRenderPose[8]
  end
 end
 local before=allocs present(true)
 check(allocs==before,'warm bulk capture allocated a matrix')
 actors[2]=copy present(true)
 check(queries==bones and lastBatch[1]==true and lastBatch[2]==copy.MMDRenderPose,'mixed batch order')
 check(copy.MMDRenderPose[2].scale.x==1 and copy.MMDRenderPose[3].pos.x==copy.MMDRenderPose[2].pos.x,'copy repairs')
 actors[2]=nil refuse=true present(true)
 check(queries==bones and lastBatch[1]~=true,'refused capture did not fall back this frame')
 actor.missing=4 before=submitted present(true)
 check(submitted==before and actor.MMDPresentationFrame~=frame,'submitted an incomplete or previous pose')
 actor.missing=nil refuse=false actor.GetBoneMatrix=function(e,i) return E.GetBoneMatrix(e,i) end
 present(true) check(queries==bones,'custom entity bone adapter bypassed')
 actor.GetBoneMatrix=nil actor.reportedCount=bones+1
 present(true) check(queries==bones,'carrier count mismatch bypassed')
 actor.reportedCount=nil n.CapturePresentationBones=nil
 present(true) check(queries==bones and lastBatch[1]~=true,'older module fallback')
 -- Run the one-frame game probe itself. An intentionally wrong row must name
 -- the zero-based bone, and the next frame must be free of the probe's reads.
 function FindMetaTable() return E end
 function M:GetField(r,c)
  if c==4 then return ({self.pos.x,self.pos.y,self.pos.z,1})[r] end
  return r==c and ({self.scale.x,self.scale.y,self.scale.z})[r] or 0
 end
 local originalSubmit=n.SubmitPresentationMatrixBatch
 n.GetDiagnostics=function() return {presentationFrame=frame,sourceTimestamp=CurTime()} end
 n.CapturePresentationBones=function(...)
  local ok=capture(...)
  local palette=select(3,...)
  palette[8].pos.x=palette[8].pos.x+3
  return ok
 end
 local harnessDir=arg[0]:match('^(.*[/\\])') or ''
 run(harnessDir..'../qa/hotloader_pose_probe.lua') present(true)
 local row=mmdhl.poseProbeResult.actors[1]
 check(row.path=='native' and row.firstBone==7 and row.differentBones==1 and row.maxDifference==3,'game probe missed a wrong row')
 check(row.current and row.nativeFrame==frame and n.SubmitPresentationMatrixBatch==originalSubmit,'game probe frame or restore')
 n.CapturePresentationBones=capture present(true) check(queries==0,'game probe still running')
 -- Out of the player's sight its world waits: no pose, no bone read, until the frame in which it is back.
 local posed=actor.MMDPresentationFrame
 actor.MMDHLAwaySince=RealTime() before=submitted actor.setup=nil
 for _=1,20 do present(true) end
 check(submitted==before and queries==0 and actor.setup==nil and actor.MMDPresentationFrame==posed,'a character out of sight was posed')
 actor.MMDHLAwaySince=nil present(true) check(submitted==before+1 and actor.MMDPresentationFrame==frame,'back in sight it took no pose')
 print(('pose: %d Lua bone calls off, 0 on, 0 warm matrix allocations, 18 LOD bones'):format(bones))
elseif scenario=='shadow_remix' or scenario=='shadow_source' or scenario=='shadow_unknown' then
 local remix=scenario~='shadow_source'
 local disabled=scenario=='shadow_remix'
 local shadows=scenario~='shadow_unknown' and CreateClientConVar('r_shadows','0') or nil
 local builds,registrations,shadowCount,dirty,bounds=0,0,0,0,0
 local visual={SetPos=noop,SetRenderBoundsWS=noop}
 local actor=entity({index=9,nw2={MMDHLAsset='actor'},MMDHLVisual=visual,MMDHLClientInstance=7,MMDPresentationFrame=frame})
 function actor:GetColor() return {a=self.alpha or 255} end
 function actor:CallOnRemove() end
 function actor:CreateShadow() shadowCount=shadowCount+1 end
 function actor:MarkShadowAsDirty() dirty=dirty+1 end
 function actor:SetRenderBoundsWS() bounds=bounds+1 end
 function V:Length() return math.sqrt(self.x*self.x+self.y*self.y+self.z*self.z) end
 local n=mmdhl.native
 n.RenderStats=function() return {fixedFunctionRemix=remix} end
 n.GetBoundsValues=function() return 0,0,0,10,10,20,frame end
 n.RegisterSourceShadow=function(index,instance,names,alpha)
  check(index==9 and instance==7 and alpha==(actor.alpha or 255)/255,'wrong registration')
  check(names[1] and names[2],'missing a shadow material')
  registrations=registrations+1 return true
 end
 util.TableToJSON=function(v) return v end
 function CreateMaterial(name,shader)
  check(shader=='ShadowBuild','unexpected material')
  builds=builds+1
  return {GetName=function() return name end,SetString=noop}
 end
 mmdhl.ShadowKey=function() return 9 end
 mmdhl.Entities=function() return {actor} end
 mmdhl.assets.actor={materials={{path='one'},{path='two',alphaTexture=true}}}
 mmdhl.sourceBlendMaterials.actor={{},{GetTexture=function() return {} end}}
 for i=1,20 do step() mmdhl.UpdateNativeVisuals(true) end
 check(bounds==20 and actor.MMDHLBoundsSequence==frame,'a visual lost its current drawing bounds')
 if disabled then
  check(builds==0 and registrations==0 and shadowCount==0 and dirty==0,'constructed unused Source shadows')
 else
  check(builds==2 and registrations==1 and shadowCount==1 and dirty==20,'ordinary or unknown shadow state changed')
 end
 if shadows then shadows:SetBool(true) end
 step() mmdhl.UpdateNativeVisuals(true)
 check(builds==2 and registrations==1 and shadowCount==1 and actor.MMDShadowSequence==frame,'late enable did not register exactly once')
 if shadows then shadows:SetBool(false) end
 actor.alpha=128 step() mmdhl.UpdateNativeVisuals(true)
 check(builds==2 and registrations==2 and shadowCount==1 and actor.MMDShadowSequence==frame,'stale registered shadow')
elseif scenario=='player_copy' then
 -- A permanent helper is drawn repeatedly. Other client models must still be able to
 -- switch from an ordinary prop to a copy of a player's character after the first draw.
 function FindMetaTable() return E end
 local engine,models,characters=0,0,0
 local before=E.GetModel
 function E:GetModel() models=models+1 return before(self) end
 function E:DrawModel(flags,arg) engine=engine+1 return flags,arg end
 function E:CallOnRemove(_,fn) self.removeCopy=fn end
 local path='models/mmd/0123456789abcdef/carrier.mdl'
 mmdhl.IsCarrierModel=function(model) return model==path end
 mmdhl.DrawCarrier=function() characters=characters+1 end
 localPlayer.model=path localPlayer.nw2.MMDHLAsset='actor' localPlayer.nw2.MMDHLRig='rig'
 local rig={key='rig',asset='actor',model=path} mmdhl.rigs.rig=rig
 player={GetAll=function() return {localPlayer} end}
 vgui={} timer={Simple=noop,Create=noop}
 run(folder..'/player_copies.lua')
 local helper=entity({index=-1,MMDHLNeverPlayerCopy=true})
 for i=1,142 do
  local flags,arg=helper:DrawModel(42,i)
  check(flags==42 and arg==i,'engine draw arguments or results changed')
 end
 check(engine==142 and models==0,'asked a permanent helper for its model '..models..' times')
 local other=entity({index=-1})
 other:DrawModel()
 check(engine==143 and models==1,'ordinary client model was ignored')
 other.model=path other:DrawModel()
 check(engine==143 and other.MMDHLCopyOf==localPlayer,'a player copy was no longer adopted')
 other.MMDHLClientInstance=7 other:DrawModel()
 check(characters==2,'the copy did not draw both carrier passes')
 other.model=nil other:DrawModel()
 check(engine==144 and not other.MMDHLCopyOf,'a former copy did not go back to the engine')
elseif scenario=='material_slots' then
 -- One 69-part character. The first 31 bodygroups and first 32 submaterials belong to the game.
 -- The rest use the add-on's overflow adapters. The poll reads all slots but need only find the
 -- carrier a handful of times.
 local classes,groups,subs=0,0,0
 function FindMetaTable() return E end
 function E:GetClass() classes=classes+1 return self.class end
 function E:GetBodygroup(i) groups=groups+1 return self.groups[i] or 0 end
 function E:GetSubMaterial(i) subs=subs+1 return self.subs[i] or '' end
 function E:GetMaterial() return self.base or '' end
 function E:GetColor() return {r=255,g=255,b=255,a=255} end
 timer={Simple=noop}
 run(folder..'/materials.lua')
 local parts={}
 for i=1,69 do parts[i]={defaultHidden=i==31 or i==69} end
 local rig={key='rig',materials=parts} mmdhl.rigs.rig=rig
 mmdhl.assets.actor={materials=parts}
 local e=entity({index=8,MMDHLClientInstance=7,MMDPresentationFrame=1,MMDNamesSent='actor',MMDNamesVersion=mmdhl.sourceTextureVersion,
    groups={[31]=1},subs={[31]='game'},nw2={MMDHLAsset='actor',MMDHLRig='rig',MMDHLPart32=1,MMDHLMaterial32='net'}})
 mmdhl.LightingOrigin=Vector
 mmdhl.RenderHiddenParts=function() return {[48]=true} end
 render={SuppressEngineLighting=noop,SetLightingOrigin=noop,ResetModelLighting=noop,SetLocalModelLights=noop,RenderFlashlights=noop,
  GetColorModulation=function() return 1,1,1 end,GetBlend=function() return 1 end,SetColorModulation=noop,SetBlend=noop}
 local n=mmdhl.native
 local state,overrides
 n.SetupSourceLighting=function() return true end
 util.TableToJSON=function(value)
  if not value.visible then return value end
  local wire={}
  for i=1,#value.visible do wire[i]=value.forceOpaque[i] and 'o' or value.visible[i] and 'v' or 'h' end
  return table.concat(wire)
 end
 n.SetMaterialVisibility=function(_,s) state=s return true end
 n.DrawInstance=function(_,_,_,json) overrides=json end
 local function poll(actor)
  mmdhl.SyncMaterialState(actor,7,true)
  mmdhl.DrawCarrier(actor,false,0)
 end
 local function part(i) return state:sub(i,i) end
 poll(e)
 local first=classes
 check(groups==31 and subs==32,'wrong number of engine slot reads')
 check(part(31)=='o' and part(32)=='h' and part(48)=='h' and part(69)=='h','wrong group, opaque or hidden flags')
 check(overrides['31']=='game' and overrides['32']=='net','wrong overrides at the slot boundary')
 e:SetBodygroup(69,1) e:SetSubMaterial(32,'local')
 step() poll(e)
 check(part(69)=='o' and overrides['32']=='local','local edits did not reach the next draw')
 e.nw2.MMDHLBodygroupsRevision69=1 e.nw2.MMDHLMaterialsRevision32=1
 e.groups[31]=0 e.subs[31]='revised'
 for i=1,7 do step() poll(e) end
 check(part(31)=='o' and part(69)=='o' and overrides['32']=='local','poll advanced early')
 step() poll(e)
 check(part(31)=='h' and part(69)=='h' and overrides['31']=='revised' and overrides['32']=='net','revision, group or material was stale')
 local body,sub=E.GetBodygroup,E.GetSubMaterial
 function e:GetBodygroup(i) if i==69 then return 1 end return body(self,i) end
 function e:GetSubMaterial(i) if i==32 then return 'custom' end return sub(self,i) end
 e.MMDHLMaterialRevision=100 step() poll(e)
 check(part(69)=='o' and overrides['32']=='custom','bypassed a replacement method')
 local isVisible=mmdhl.IsMaterialVisible
 function mmdhl.IsMaterialVisible(ent,i) return i~=0 and isVisible(ent,i) end
 e.GetBodygroup=nil e.GetSubMaterial=nil e.MMDHLMaterialRevision=101 step() poll(e)
 check(part(1)=='h','bypassed a replacement visibility reader')
 mmdhl.IsMaterialVisible=isVisible
 local owner=entity({index=12,nw2={MMDHLAsset='actor',MMDHLRig='rig',MMDHLPart69=1},groups={},subs={},base='base'})
 e.MMDHLCopyOf=owner e.MMDHLDrawnAt=RealTime()
 step() poll(e)
 check(part(1)=='v' and part(69)=='o' and overrides['0']=='base' and overrides['68']=='base','copy did not follow its owner')
 print(('69-part poll: %d class queries'):format(first))
 check(first<=8,'queried the carrier for each part')
elseif scenario=='pose_diagnostics' then
 local actor=entity({index=4,MMDHLClientInstance=7})
 mmdhl.Entities=function() return {actor} end
 mmdhl.IsMMD=function() return true end
 mmdhl.GetRig=noop -- stop after the presentation check
 local reports,polls,failures=0,0,0
 local failed=false
 local n=mmdhl.native
 local function probe(handle)
  check(handle==7,'probed another instance')
  polls=polls+1
  return failed
 end
 n.GetDiagnostics=function(handle,details)
  check(handle==7 and details==false,'wrong report requested')
  reports=reports+1
  return {sourceError=failed and 'presentation failure' or ''}
 end
 function ErrorNoHalt(text)
  check(text:find('presentation failure',1,true),'wrong error')
  failures=failures+1
 end
 game={GetMap=function() return 'gm_construct' end}
 local function present() step(.3) mmdhl.PrepareNativePresentation() end
 n.HasSourceError=probe
 for _=1,8 do present() end
 check(polls==2 and reports==0,'a healthy instance still produced a full report')
 failed=nil present()
 check(polls==3 and reports==1,'a failed probe suppressed the report')
 n.HasSourceError=nil step(1) present()
 check(reports==2,'an older module no longer checked for errors')
 n.HasSourceError=probe failed=true step(1) present()
 check(actor.MMDPresentationStopped=='presentation failure' and failures==1 and reports==3,'a broken instance was not reported and stopped')
 step(1) present()
 check(failures==1 and reports==3,'a stopped instance was reported again')
elseif scenario=='pose_state' then
 function FindMetaTable() return E end
 function E:GetBodygroup(i) return (self.groups or {})[i] or 0 end
 timer={Simple=noop}
 -- instances.lua applies the PMX bones' poses through bone_pose.lua (ADR 0376) when the files have it.
 run(folder..'/materials.lua') if io.open(folder..'/bone_pose.lua') then run(folder..'/bone_pose.lua') end run(folder..'/instances.lua')
 local actor=entity({index=8,MMDHLClientInstance=7})
 local rig={materials={{},{defaultHidden=true}},morphs={{native=0},{native=-1,mmd=5}}}
 mmdhl.IsMMD=function() return true end
 mmdhl.GetRig=function() return rig end
 mmdhl.GetAsset=function() return 'fixture' end
 mmdhl.assets={fixture={bones=4}}
 local encoded,visSends,morphSends,flexReads,netReads,manualReads=0,0,0,0,0,0
 local hidden,wire,reject
 mmdhl.RenderHiddenParts=function() return hidden end
 util.TableToJSON=function(t)
  if not t.visible then return table.concat(t,',') end
  encoded=encoded+1 local flags={}
  for i=1,#t.visible do flags[i]=(t.visible[i] and '1' or '0')..(t.forceOpaque[i] and '1' or '0') end
  return table.concat(flags)
 end
 mmdhl.native.SetMaterialVisibility=function(_,s) visSends=visSends+1 wire=s if reject then return false,'retry' end return true end
 local function poll(fast) for _=1,8 do step() mmdhl.SyncMaterialState(actor,7,fast) end end
 poll(true) poll(true) check(encoded==1 and visSends==1 and wire=='1000','unchanged visibility re-encoded')
 actor.groups={[2]=1} actor.MMDHLMaterialRevision=1
 mmdhl.SyncMaterialState(actor,7,true) check(wire=='1011','edit did not reach this frame')
 hidden={[1]=true} poll(true) check(wire=='0011','missed unstamped visibility change')
 hidden=nil poll(false) poll(false) check(encoded==5 and visSends==4,'off did not restore original polling')
 poll(true) check(encoded==6 and visSends==4,'stale cache on toggle')
 rig.materials[2]=nil reject=true poll(true) reject=false poll(true)
 check(wire=='10' and visSends==6,'smaller rig or retry after failure')
 function actor:GetFlexWeight() flexReads=flexReads+1 return self.weight or .5 end
 function actor:GetNW2Float() netReads=netReads+1 return self.weight or .25 end
 function actor:GetNW2String() manualReads=manualReads+1 return '' end
 mmdhl.native.SetMorphs=function() morphSends=morphSends+1 end
 for _=1,8 do step() mmdhl.SyncActorMorphs(actor) end
 check(flexReads==8 and netReads==8 and morphSends==1 and manualReads==4,'unchanged morph or manual-pose work')
 actor.weight=.75 step() mmdhl.SyncActorMorphs(actor)
 check(morphSends==2 and actor.MMDHLClientMorphs[1]==.75,'unstamped flex change missed')
 -- Natives that take the array get it as it is: one number for each expression, nothing after the last, and no text.
 local text,arrays=util.TableToJSON,0 util.TableToJSON=function() error('weights written as text') end
 mmdhl.native.SetMorphWeights=function(handle,weights) arrays=arrays+1 check(#weights==#rig.morphs and weights[#weights+1]==nil,'not one weight for each expression') for i=1,#weights do check(weights[i]==.625,'another weight') end return true end
 actor.weight=.625 step() mmdhl.SyncActorMorphs(actor) step() mmdhl.SyncActorMorphs(actor) check(arrays==1 and morphSends==2,'the array was not sent once')
 util.TableToJSON=text mmdhl.native.SetMorphWeights=nil actor.weight=.75 step() mmdhl.SyncActorMorphs(actor) morphSends=2 flexReads,netReads,manualReads=9,9,4
 print('state: 8 samples, 8 flex reads, 8 overflow reads, 1 morph send')
 -- A copy of a character with 96 native flexes and 120 overflow morphs. Resolve
 -- the methods anew for each presentation and read every value through them.
 local methods,live,published=0,0,0
 local owner=entity({index=11})
 local function flex(e,index) live=live+1 return index/128 end
 local function netFloat(e,key) published=published+1 return e.nw2[key] or 0 end
 setmetatable(owner,{__index=function(e,k)
  if k=='GetFlexWeight' then methods=methods+1 return flex end
  if k=='GetNW2Float' then methods=methods+1 return netFloat end
  return E[k]
 end})
 actor.MMDHLCopyOf=owner
 for i=1,216 do rig.morphs[i]={native=i<=96 and i-1 or -1,mmd=i-1} end
 owner.nw2.MMDHLMorph215=.81
 step() mmdhl.SyncActorMorphs(actor)
 check(actor.MMDHLClientMorphs[96]==95/128 and actor.MMDHLClientMorphs[216]==.81,'live flex or network value was lost')
 owner.nw2.MMDHLMorph215=.26
 flex=function() live=live+1 return .5 end
 step() mmdhl.SyncActorMorphs(actor)
 check(actor.MMDHLClientMorphs[96]==.5 and actor.MMDHLClientMorphs[216]==.26,'method or value stayed cached across frames')
 check(live==192 and published==240,'a live read was skipped')
 check(methods==4,'looked up '..methods..' methods in two frames')
 owner.MMDHLLocalMorphs={[216]=.91}
 step() mmdhl.SyncActorMorphs(actor)
 check(published==240 and actor.MMDHLClientMorphs[216]==.91,'local morph lost to the network')
elseif scenario=='idle' then
 busyMap()
 runFrame() check(count()==0,'a prop was listed as a character model')
 -- Past the fresh window and the first full scan: what a frame costs from then on.
 for _=1,200 do runFrame() end
 local reads,finds,_,prepare,prune=measure(600)
 check(reads<=2,'with no character model each frame still read '..reads..' assets (of 661 candidates)')
 check(finds==0,'with no legacy entity each frame still searched the map for one ('..finds..' a frame)')
 check(prepare==0 and prune==0,'with nothing to draw the natives still prepared a frame ('..prepare..') and swept their caches ('..prune..')')
 check(count()==0,'the list was not empty')
elseif scenario=='measure' then
 -- The counts of a frame, for the record (also run against the files before ADR 0273).
 busyMap()
 for _=1,400 do runFrame() end
 local idleReads,idleFinds,idleScans,idlePrepare,idlePrune=measure(600)
 local characters={}
 for i=1,3 do characters[i]=spawn({class='prop_ragdoll',nw2={MMDHLAsset=('%064d'):format(i)}}) end
 for _=1,400 do runFrame() end
 local busyReads,busyFinds,busyScans,busyPrepare,busyPrune=measure(600)
 print(('idle: %.2f asset reads, %.2f legacy searches, %.4f full scans, %.2f frame steps, %.2f cache sweeps a frame'):format(idleReads,idleFinds,idleScans,idlePrepare,idlePrune))
 print(('3 characters: %.2f asset reads, %.2f legacy searches, %.4f full scans, %.2f frame steps, %.2f cache sweeps a frame'):format(busyReads,busyFinds,busyScans,busyPrepare,busyPrune))
elseif scenario=='spawn' then
 busyMap() for _=1,200 do runFrame() end
 -- The server makes a ragdoll and gives it a model in the same tick: listed in that frame.
 local ragdoll=spawn({class='prop_ragdoll',nw2={MMDHLAsset=('a'):rep(64)}})
 check(listed(ragdoll),'a new character model was not listed at once')
 runFrame() check(listed(ragdoll),'the character model left the list')
 check(natives.PrepareFrame>0,'the natives prepared no frame with a character model')
 local before=natives.PrepareFrame runFrame() check(natives.PrepareFrame==before+1,'the natives did not prepare each frame with a character model')
 -- Its value arriving frames after the entity, without the change hook: within the fresh window.
 local late=spawn({class='prop_ragdoll'})
 for _=1,5 do runFrame() end
 check(not listed(late),'an entity without a model was listed')
 setAsset(late,('b'):rep(64),false)
 runFrame() check(listed(late),'a model arriving frames after its entity was not listed in the next frame')
elseif scenario=='change' then
 busyMap()
 local player=spawn({class='player',index=2})
 for _=1,300 do runFrame(1/60) end
 -- A player choosing a character model long after joining: the change hook names it.
 setAsset(player,('c'):rep(64),true)
 runFrame() check(listed(player),'a player given a model was not listed in the next frame')
 -- The hook runs before the value; a value read (and kept for the frame) before it arrives is read again.
 local prop=all[10] check(not listed(prop),'a prop was listed')
 mmdhl.IsMMD(prop)
 hook.Run('EntityNetworkedVarChanged',prop,'MMDHLAsset','',('d'):rep(64))
 prop.nw2.MMDHLAsset=('d'):rep(64)
 mmdhl.InvalidateEntityList() mmdhl.Entities()
 runFrame() check(listed(prop),'a model announced after its entity was read this frame was not listed in the next frame')
 -- Taken away again: out in the next frame (this frame keeps the value it read, as before).
 setAsset(player,'',true)
 runFrame() check(not listed(player),'a player whose model was taken away stayed listed')
elseif scenario=='missed' then
 -- A change no hook announced (another add-on's handler answered first, or the game did not run it): found in turn.
 busyMap()
 for _=1,300 do runFrame() end
 local prop=all[123]
 setAsset(prop,('e'):rep(64),false)
 local frames=0
 while not listed(prop) and frames<2000 do runFrame() frames=frames+1 end
 check(listed(prop),'an unannounced model was never found')
 -- 661 candidates, at least two a frame: within one turn of 600 frames.
 check(frames<=600,'an unannounced model took '..frames..' frames to be found')
 print(('found after %d frames'):format(frames))
elseif scenario=='transmit' then
 busyMap()
 for _=1,300 do runFrame() end
 local npc=all[650]
 -- Out of view the entity got a model; back in view, the game says so.
 npc.nw2.MMDHLAsset=('f'):rep(64)
 callHook('NotifyShouldTransmit','MMDHL.CarrierCandidates',npc,true)
 runFrame() check(listed(npc),'an entity back in view with a model was not listed in the next frame')
elseif scenario=='removed' then
 local a=spawn({class='prop_ragdoll',nw2={MMDHLAsset=('1'):rep(64)}})
 runFrame() check(listed(a),'a character model was not listed')
 remove(a)
 check(not listed(a),'a removed character model stayed listed')
 runFrame() check(count()==0,'the list was not empty after the removal')
elseif scenario=='order' then
 local c=spawn({class='prop_ragdoll',index=30,nw2={MMDHLAsset=('3'):rep(64)}})
 local a=spawn({class='npc_citizen',index=10,nw2={MMDHLAsset=('1'):rep(64)}})
 local b=spawn({class='player',index=20,nw2={MMDHLAsset=('2'):rep(64)}})
 runFrame()
 local list=mmdhl.Entities()
 check(#list==3 and list[1]==a and list[2]==b and list[3]==c,'the list was not in entity index order')
 -- Client ragdolls and other add-ons' copies follow, each once.
 local corpse=entity({class='class C_ClientRagdoll',index=-1,MMDHLLocalAsset=('4'):rep(64)})
 local copy=entity({class='class C_BaseFlex',index=-1,MMDHLLocalAsset=('5'):rep(64)})
 mmdhl.clientRagdolls={[corpse]=true} mmdhl.playerCopies={[copy]=true,[a]=true}
 mmdhl.InvalidateEntityList() list=mmdhl.Entities()
 check(#list==5 and list[4]==corpse and list[5]==copy,'client ragdolls and copies were not listed after the candidates, each once')
elseif scenario=='preview' then
 -- An editor preview: a client-side entity the add-on gives a model and notes.
 for _=1,10 do runFrame() end
 local preview=entity({class='class C_BaseFlex',index=-1})
 preview.MMDHLPreviewRig={asset=('9'):rep(64)}
 mmdhl.NoteCarrier(preview)
 check(listed(preview),'a noted preview was not listed')
elseif scenario=='full_update' then
 local a=spawn({class='prop_ragdoll',nw2={MMDHLAsset=('1'):rep(64)}})
 busyMap()
 for _=1,300 do runFrame() end
 check(listed(a),'a character model was not listed')
 -- A full update removes every entity; the game may make them again as new objects without OnEntityCreated.
 local before=all all={}
 for _,e in ipairs(before) do callHook('EntityRemoved','MMDHL.CarrierCandidates',e,true) e.valid=false end
 for _,e in ipairs(before) do local copy=entity({class=e.class,index=e.index,nw2=e.nw2}) all[#all+1]=copy end
 local again for _,e in ipairs(all) do if e.index==a.index then again=e end end
 runFrame() check(listed(again),'a character model made again by a full update was not listed in the next frame')
elseif scenario=='legacy' then
 busyMap() for _=1,200 do runFrame() end
 check(not mmdhl.HasLegacyRagdolls(),'a legacy entity was reported on a map without one')
 local legacy=spawn({class='mmdhl_ragdoll'})
 check(mmdhl.HasLegacyRagdolls(),'a legacy entity was not reported')
 local finds=findByClass runFrame()
 check(findByClass-finds==3,'with a legacy entity the frame did not look for them as before (searched '..(findByClass-finds)..' times)')
 check(listed(legacy),'the legacy entity was not listed')
 remove(legacy)
 check(not mmdhl.HasLegacyRagdolls(),'a removed legacy entity was still reported')
 -- One made before the add-on's hooks (no OnEntityCreated): the full scan finds it.
 local early=entity({class='mmdhl_ragdoll'}) all[#all+1]=early
 for _=1,400 do runFrame() end
 check(mmdhl.HasLegacyRagdolls(),'a legacy entity made before the hooks was never reported')
elseif scenario=='native_idle' then
 -- Nothing at all from the first frame.
 runFrame() check(mmdhl.NativeIdle(),'an empty map was not idle')
 local a=spawn({class='prop_ragdoll',nw2={MMDHLAsset=('1'):rep(64)}})
 check(not mmdhl.NativeIdle(),'a map with a character model was idle')
 remove(a) runFrame(.5)
 -- The grace: the natives release what the last character used.
 check(not mmdhl.NativeIdle(),'the natives went idle at once after the last character model')
 local before=natives.PruneRenderCache
 for _=1,3 do runFrame(.5) end
 check(natives.PruneRenderCache>before,'the render caches were not swept after the last character model')
 runFrame(.6) check(mmdhl.NativeIdle(),'two seconds after the last character model the natives were not idle')
 -- Each of these keeps the natives working.
 instancesHeld=true check(not mmdhl.NativeIdle(),'a held instance did not keep the natives working') instancesHeld=false
 for _=1,10 do runFrame(.5) end
 mmdhl.editorPreviews={[1]={}} check(not mmdhl.NativeIdle(),'an editor preview did not keep the natives working') mmdhl.editorPreviews={}
 for _=1,10 do runFrame(.5) end
 mmdhl.previewOwner={valid=true} check(not mmdhl.NativeIdle(),'the library preview did not keep the natives working') mmdhl.previewOwner=nil
 for _=1,10 do runFrame(.5) end
 mmdhl.RequestFrameProfile(1) check(not mmdhl.NativeIdle(),'a reader of the frame profile did not keep the natives working')
 for _=1,10 do runFrame(.5) end
 check(mmdhl.NativeIdle(),'the natives did not go idle again')
 local legacy=spawn({class='mmdhl_ragdoll'}) check(not mmdhl.NativeIdle(),'a legacy entity did not keep the natives working')
 remove(legacy)
elseif scenario=='server_who' then
 -- ADR 0529: what a character is, and who is told that one came, changed and went.
 local told={}
 for _,event in ipairs({'Appeared','Changed','Gone'}) do
  hook.Add('MMDHLCharacter'..event,'test',function(ent,who,was) check(IsValid(ent) and who.ent==ent,event..' of nobody') told[#told+1]={event=event,ent=ent,who=who,was=was,kind=who.kind} end)
 end
 local function heard(n,why) check(#told==n,why..': '..#told..' events instead of '..n) local list=told told={} return unpack(list) end
 busyMap() for _=1,40 do step(1/120) mmdhl.Entities() end
 check(passTime()==0 and not mmdhl.AnyCharacter() and next(mmdhl.Characters())==nil,'something waits or is here on a map without characters')
 for i=1,60 do local e=all[i] e:SetNW2Bool('SomethingElse',true) e:SetNW2Float('MMDHLMorph3',i) end
 check(passTime()==0,'a value that says nothing of who it is has somebody looked at')
 -- A spawn sets its values one after the other: one event, a tick later, with all of them.
 local function give(e,asset,rig) e:SetNW2String('MMDHLAsset',asset) e:SetNW2String('MMDHLRig',rig or 'rig of '..asset) e:SetNW2Int('MMDHLGeneration',e:GetNW2Int('MMDHLGeneration',0)+1) mmdhl.NoteCarrier(e) end
 local one=spawn({class='prop_ragdoll'}) give(one,'a')
 check(#told==0 and passTime()==1,'told in the middle of a spawn, or looked at more than once')
 local e=heard(1,'a spawn')
 check(e.event=='Appeared' and e.ent==one and e.kind=='ragdoll' and e.who.asset=='a' and e.who.rig=='rig of a' and e.who.generation==1 and e.who.hidden==false and e.who.driven==false and e.who.instance==nil,'a ragdoll appeared as something else')
 local who=e.who check(mmdhl.Characters()[one]==who and mmdhl.AnyCharacter(),'it is not among those that are here')
 -- Everything a character can be. The role that is networked says nothing here.
 local function kind(e) return mmdhl.CharacterKind(e) end
 local function wears(fields) fields.nw2=fields.nw2 or {} fields.nw2.MMDHLAsset='b' fields.nw2.MMDHLRole='ragdoll' return entity(fields) end
 local ply=wears({class='player'})
 for class,want in pairs({npc_citizen='npc',npc_combine_s='npc',player='player',prop_ragdoll='ragdoll',mmdhl_ragdoll='ragdoll',prop_dynamic='prop',prop_physics='prop'}) do check(kind(wears({class=class}))==want,class..' is a '..tostring(kind(wears({class=class})))) end
 check(kind(wears({class='some_bot',nextbot=true}))=='npc','a next bot is a '..tostring(kind(wears({class='some_bot',nextbot=true}))))
 local k,of=kind(wears({class='prop_dynamic',nw={MMDVMDNPCSelfProxyOwner=ply}})) check(k=='dancer' and of==ply,'the model that dances for a player is a '..tostring(k))
 for _,class in ipairs({'gmod_hands','viewmodel','phys_bone_follower'}) do check(kind(wears({class=class}))==nil,class..' is a character') end
 check(kind(entity({class='npc_citizen'}))==nil and kind(NULL)==nil and kind(nil)==nil,'somebody without a character is one')
 k,of=kind(entity({class='class C_BaseFlex',index=-1,MMDHLLocalAsset='b',MMDHLCopyOf=ply})) check(k=='copy' and of==ply,'a copy of a player is a '..tostring(k))
 check(kind(entity({class='class C_BaseFlex',index=-1,MMDHLPreviewRig={asset='b'}}))=='preview','a preview is something else')
 k,of=kind(entity({class='class C_ClientRagdoll',index=-1,MMDHLLocalAsset='b',MMDHLCorpse=true,MMDHLFormerActor=ply})) check(k=='corpse' and of==ply,"a corpse of this game's own is a "..tostring(k))
 -- Another character on the same entity, all of it at once; what stays as it is tells nobody.
 give(one,'c') check(#told==0,'told in the middle of a change') passTime() e=heard(1,'another character')
 check(e.event=='Changed' and e.who==who and who.asset=='c' and who.rig=='rig of c' and who.generation==2 and e.was~=who and e.was.asset=='a' and e.was.rig=='rig of a' and e.was.generation==1,'a change does not say what was and what is')
 one:SetNW2Bool('MMDHLNoDraw',false) one:SetNW2String('MMDHLAsset','c') passTime() heard(0,'the same values again')
 one:SetNW2Bool('MMDHLNoDraw',true) passTime() e=heard(1,'hidden by the server') check(who.hidden and e.was.hidden==false and select(3,mmdhl.CharacterKind(one))==true,'it does not say that it is hidden')
 one:SetNW2Bool('MMDHLNoDraw',false) one:SetNW2Bool('MMDHLActiveTaken',false) passTime() heard(1,'shown again') check(not who.hidden,'it is still hidden')
 one:SetNW2Bool('MMDVMDNPCDancing',true) passTime() e=heard(1,'a dance') check(who.dancing and e.was.dancing==false,'a dance is not told')
 -- Taken away, given back, removed: told at once, while the entity is still there.
 one:SetNW2String('MMDHLAsset','') passTime() e=heard(1,'taken away') check(e.event=='Gone' and e.who==who and not mmdhl.AnyCharacter(),'taken away, but still here')
 give(one,'a') passTime() heard(1,'given back')
 remove(one) e=heard(1,'removed') check(e.event=='Gone' and not mmdhl.AnyCharacter(),'removed, but still here')
 check(passTime()==0,'something still waits')
 -- One that is gone before anybody was told of it is nobody's business; neither is an ordinary entity's end.
 local brief=spawn({class='prop_ragdoll'}) give(brief,'a') brief:SetNW2String('MMDHLAsset','') remove(brief) passTime() heard(0,'there and gone in one tick')
 remove(all[1]) heard(0,"a prop's end")
 -- The hidden physics parts of a model that wears a character bear its name and are nobody, however often the list is asked for.
 local part=spawn({class='phys_bone_follower'}) give(part,'a') for _=1,40 do step(1/120) check(#mmdhl.Entities()==0,'a bone follower is listed') passTime() end heard(0,'a bone follower')
 -- A player who dies is hidden behind the corpse until the next life, which gives them the character anew.
 local dying=spawn({class='player'}) give(dying,'a') passTime() heard(1,'a player')
 dying.dead=true hook.Run('PostPlayerDeath',dying) hook.Run('PostPlayerDeath',ply) passTime() e=heard(1,'a death') check(e.event=='Changed' and e.who.hidden and e.was.hidden==false and e.kind=='player','a dead player is still shown')
 dying.dead=false give(dying,'a') passTime() e=heard(1,'a next life') check(not e.who.hidden and e.who.generation==2 and e.was.generation==1,'a player who lives again is still hidden, or it is not told that this is a new life')
elseif scenario=='server_who_handover' then
 -- Whoever takes over from another appears before that one goes, and a body that gives its NPC back is nobody's corpse.
 local told={}
 for _,event in ipairs({'Appeared','Changed','Gone'}) do hook.Add('MMDHLCharacter'..event,'test',function(ent,who,was) told[#told+1]=event..' '..ent.name..' '..who.kind..(who.hidden and ' hidden' or '')..(who.driven and ' driven' or '')..(IsValid(who.of) and ' of '..who.of.name or '') end) end
 local function heard(...) local want={...} check(table.concat(told,', ')==table.concat(want,', '),'told "'..table.concat(told,', ')..'" instead of "'..table.concat(want,', ')..'"') told={} end
 local function character(name,class) local e=spawn({class=class}) e.name=name e:SetNW2String('MMDHLAsset','a') e:SetNW2String('MMDHLRig','r') e:SetNW2Int('MMDHLGeneration',1) mmdhl.NoteCarrier(e) return e end
 -- As actors.lua's inherit binds a corpse and a body.
 local function takesOver(name,from) local e=character(name,'prop_ragdoll') e:SetNW2String('MMDHLRole','corpse') e:SetNW2Entity('MMDHLFormerActor',from) e:SetNW2Int('MMDHLFormerGeneration',from:GetNW2Int('MMDHLGeneration',0)) return e end
 local npc=character('npc','npc_citizen') passTime() heard('Appeared npc npc')
 -- It dies: its corpse is made and it is removed before a tick is over; persistence.lua then writes another role.
 local corpse=takesOver('corpse',npc) remove(npc) heard('Appeared corpse corpse of npc','Gone npc npc')
 corpse:SetNW2String('MMDHLRole','ragdoll') passTime() heard() check(mmdhl.CharacterKind(corpse)=='corpse','a corpse whose NPC is gone is a '..tostring(mmdhl.CharacterKind(corpse)))
 check(mmdhl.Characters()[corpse].of==npc and select(2,mmdhl.CharacterKind(corpse))==nil,'who died is not named any more, or named as if there')
 remove(corpse) heard('Gone corpse corpse')
 -- An active body (active.lua): it takes the NPC over, which waits hidden, and gives it back.
 npc=character('npc','npc_citizen') passTime() told={}
 local body=takesOver('body',npc) body:SetNW2Bool('MMDHLActiveDriven',true) body:SetNW2String('MMDHLActiveKind','npc') npc:SetNW2Bool('MMDHLActiveTaken',true)
 passTime() heard('Appeared body body driven of npc','Changed npc npc hidden')
 npc:SetNW2Bool('MMDHLNoDraw',true) passTime() heard()
 npc:SetNW2Bool('MMDHLNoDraw',false) npc:SetNW2Bool('MMDHLActiveTaken',false) body:SetNW2Entity('MMDHLFormerActor',NULL) body:SetNW2Bool('MMDHLNoDraw',true) npc:SetNW2Entity('MMDHLFormerActor',body) npc:SetNW2Int('MMDHLFormerGeneration',1)
 body:SetNW2Bool('MMDHLActiveDriven',false) body:SetNW2String('MMDHLActiveKind','')
 passTime() table.sort(told) heard('Changed body body hidden of npc','Changed npc npc')
 remove(body) heard('Gone body body hidden of npc') check(mmdhl.CharacterKind(npc)=='npc','an NPC that came back is a '..tostring(mmdhl.CharacterKind(npc)))
 -- One that dies in its body: that is its corpse now, still the engine's for a moment.
 body=takesOver('body',npc) body:SetNW2Bool('MMDHLActiveDriven',true) body:SetNW2String('MMDHLActiveKind','npc') npc:SetNW2Bool('MMDHLActiveTaken',true) passTime() told={}
 body:SetNW2String('MMDHLActiveKind','corpse') passTime() heard('Changed body corpse driven of npc')
 remove(npc) heard('Gone npc npc hidden') body:SetNW2Bool('MMDHLActiveDriven',false) body:SetNW2String('MMDHLActiveKind','') passTime() heard('Changed body corpse')
 -- Brought to life from the menu, a corpse is a ragdoll of its own; put down, a corpse again.
 body:SetNW2Bool('MMDHLActiveDriven',true) body:SetNW2String('MMDHLActiveKind','dummy') passTime() heard('Changed body ragdoll driven')
 body:SetNW2Bool('MMDHLActiveDriven',false) body:SetNW2String('MMDHLActiveKind','') passTime() heard('Changed body corpse')
elseif scenario=='server_who_listeners' then
 local told,errors,also={},{},nil
 function ErrorNoHalt(text) errors[#errors+1]=text end
 hook.Add('MMDHLCharacterAppeared','test',function(ent,who) told[#told+1]=ent if also then also(ent,who) end end)
 local gone=0 hook.Add('MMDHLCharacterGone','test',function() gone=gone+1 end)
 local function character(class) local e=spawn({class=class or 'prop_ragdoll'}) e:SetNW2String('MMDHLAsset','a') return e end
 local function count() local n=0 for _ in pairs(mmdhl.Characters()) do n=n+1 end return n end
 -- One that fails costs nobody else their event.
 also=function(ent) if ent==told[1] then error('broken listener') end end
 local a,b,c=character(),character(),character() passTime()
 check(#told==3 and count()==3 and #errors==1 and errors[1]:find('MMDHLCharacterAppeared',1,true) and errors[1]:find('broken listener',1,true),'a failing listener cost others their event, or nobody was told of it: '..#told..', '..#errors)
 check(told[1]==a and told[2]==b and told[3]==c,'told in another order than they came')
 -- One that takes away whoever comes with somebody: that one is never told of, neither as come nor as gone.
 told={} local d,f=character(),character() also=function(ent) if ent==d then remove(f) end end passTime()
 check(#told==1 and told[1]==d and gone==0 and count()==4,'told of one that was removed before anybody knew it')
 -- One that makes another: told of the next time, not in the middle.
 told={} local made also=function(ent) if not made then made=character() end end local g=character() passTime()
 check(#told==1 and told[1]==g and made,'told of a second one while the first was told of') passTime() check(#told==2 and told[2]==made,'the second one was never told of')
 -- Whichever of many fails, all the others hear of it (the game's hook.Run ends at the first that fails), one that is bound to an
 -- entity too, and one that takes itself away is asked once.
 also=nil local heard,bound={},spawn({class='prop_physics'})
 for i=1,9 do hook.Add('MMDHLCharacterAppeared','l'..i,function(ent) heard[i]=(heard[i] or 0)+1 if heard.fails==i then error('broken '..i) end end) end
 hook.Add('MMDHLCharacterAppeared',bound,function(self,ent) check(self==bound and ent:IsRagdoll(),'a hook bound to an entity gets something else') heard.bound=(heard.bound or 0)+1 end)
 hook.Add('MMDHLCharacterAppeared','once',function() hook.Remove('MMDHLCharacterAppeared','once') heard.once=(heard.once or 0)+1 end)
 for i=1,9 do heard.fails=i errors={} character() passTime() check(#errors==1 and errors[1]:find('l'..i..':',1,true) and errors[1]:find('broken '..i,1,true),'it is not said which listener failed: '..tostring(errors[1])) end
 for i=1,9 do check(heard[i]==9,'listener '..i..' heard of '..tostring(heard[i])..' of 9 because another failed') end check(heard.bound==9 and heard.once==1,'the bound one heard '..tostring(heard.bound)..', the one that left '..tostring(heard.once))
 bound.valid=false character() passTime() check(heard.bound==9,'a hook of an entity that is gone was called')
 -- One that changes another of the same moment and removes a third: that one's coming is still told before any change of it.
 for i=1,9 do hook.Remove('MMDHLCharacterAppeared','l'..i) end
 local order={} for _,event in ipairs({'Appeared','Changed','Gone'}) do hook.Add('MMDHLCharacter'..event,'order',function(ent,who) order[#order+1]=event..' '..tostring(ent.name)..(who.hidden and ' hidden' or '') end) end
 local first,second,old old=character() old.name='old' passTime() order={}
 also=function(ent) if ent==first then second:SetNW2Bool('MMDHLNoDraw',true) remove(old) end end
 first=character() first.name='first' second=character() second.name='second' passTime() table.sort(order)
 check(table.concat(order,', ')=='Appeared first, Appeared second hidden, Gone old','told: '..table.concat(order,', '))
elseif scenario=='server_who_removed' then
 -- What is being removed stays valid until the tick is over. The motion player sets a value on the model that danced after its removal.
 local told={} for _,event in ipairs({'Appeared','Changed','Gone'}) do hook.Add('MMDHLCharacter'..event,'test',function(ent) told[#told+1]=event..' '..ent.name end) end
 local function character(name,class) local e=spawn({class=class or 'prop_dynamic'}) e.name=name e:SetNW2String('MMDHLAsset','a') return e end
 local function heard(want,why) check(table.concat(told,', ')==want,why..': told "'..table.concat(told,', ')..'" instead of "'..want..'"') told={} end
 local dancer=character('dancer') dancer:SetNW2Bool('MMDVMDNPCDancing',true) passTime() heard('Appeared dancer','a dancer')
 beginRemoval(dancer) heard('Gone dancer','its removal') dancer:SetNW2Bool('MMDVMDNPCDancing',false) dancer:SetNW2Bool('MMDHLNoDraw',true) mmdhl.NoteCarrier(dancer)
 for _=1,30 do step(1/120) mmdhl.Entities() passTime() end heard('','values set on what is being removed') check(not mmdhl.AnyCharacter(),'it is still here')
 dancer.valid=false for _=1,30 do step(1/120) mmdhl.Entities() passTime() end heard('','after the tick') check(not mmdhl.AnyCharacter(),'it is here for good')
 -- Another character's removal in the same tick looks at everybody noted: not at that one.
 local a,b=character('a'),character('b') passTime() told={} beginRemoval(a) a:SetNW2Bool('MMDVMDNPCDancing',false) beginRemoval(b) heard('Gone a, Gone b','two in one tick') check(not mmdhl.AnyCharacter(),'one of them is here again')
 -- Made and removed within a tick (a tool reads a ragdoll's shapes from one): nobody hears of it.
 local instant=character('instant','prop_ragdoll') beginRemoval(instant) passTime() heard('','a ragdoll of an instant')
 -- Its place in the entity list goes to somebody else, who is somebody.
 a.valid=false local next_=character('next') next_.index=a.index passTime() heard('Appeared next','who came after it')
elseif scenario=='server_who_unannounced' then
 -- A value set past the hooks, and an entity lost without a removal: the server's own list finds them.
 local come,gone=0,0
 hook.Add('MMDHLCharacterAppeared','test',function() come=come+1 end) hook.Add('MMDHLCharacterGone','test',function() gone=gone+1 end)
 busyMap() for _=1,100 do step(1/120) mmdhl.Entities() passTime() end
 local npc=all[650] npc.nw2.MMDHLAsset='a'
 for _=1,80 do step(1/120) mmdhl.Entities() passTime() end check(come==1 and mmdhl.Characters()[npc],'nobody was told of a character set past the hooks')
 for _=1,80 do step(1/120) mmdhl.Entities() check(passTime()==0,'it is looked at again and again') end
 npc.valid=false for _=1,3 do step(1/120) mmdhl.Entities() passTime() end check(gone==1 and not mmdhl.AnyCharacter(),'a lost entity is still here')
elseif scenario=='server_measure' then
 -- The host's secondary scene asks for characters on every tick while one is present.
 busyMap()
 local function measureServer(expected)
  for _=1,300 do step(1/120) mmdhl.Entities() end
  local high,total=0,0
  for _=1,1200 do
   step(1/120)
   local start=reads
   check(count()==expected,'an actor was lost or a prop got in')
   high=math.max(high,reads-start) total=total+reads-start
  end
  print(('host %d characters: %.2f asset reads per tick, at most %d'):format(expected,total/1200,high))
  return high
 end
 local idle=measureServer(0)
 spawn({class='prop_ragdoll',nw2={MMDHLAsset=('1'):rep(64)}})
 local active=measureServer(1)
 check(idle<30 and active<32,'one tick still asked the map for every asset')
elseif scenario=='server_carriers' then
 -- Characters matter on the host as soon as their collision scene is captured, including one attached
 -- to an ordinary prop, a corpse, and a change during a tick that has already asked for the list.
 busyMap()
 local function tick() step(1/120) return mmdhl.Entities() end
 for _=1,320 do tick() end
 local citizen=spawn({class='npc_citizen',nw2={MMDHLAsset='npc'}})
 check(tick()[1]==citizen,'a new NPC was not listed in its first tick')
 local prop=all[600]
 setAsset(prop,'asset',false) mmdhl.NoteCarrier(prop)
 local list=mmdhl.Entities()
 check(#list==2 and list[1]==prop and list[2]==citizen,'a carrier noted after the list was built did not join in order')
 local older=all[12]
 hook.Run('EntityNetworkedVarChanged',older,'MMDHLAsset','','late')
 mmdhl.Entities() -- another listener reads before SetNW2String returns
 older.nw2.MMDHLAsset='late'
 check(tick()[1]==older,'a value published after the hook was missed')
 older.nw2.MMDHLAsset=''
 check(not listed(older),'a cleared model was still listed in the same tick')
 local corpse=spawn({class='prop_ragdoll'})
 setAsset(corpse,'corpse',false) mmdhl.NoteCarrier(corpse)
 remove(citizen)
 list=mmdhl.Entities()
 check(#list==2 and list[1]==prop and list[2]==corpse,'corpse handoff retained its actor')
 list[1]=nil -- a caller may change its own list
 check(count()==2,'a caller changed the next result')
 setAsset(prop,'',true)
 check(#tick()==1 and listed(corpse),'a released prop stayed listed')
 -- An add-on can set the value while intercepting its notification.
 local missed=all[500]
 setAsset(missed,'missed',false)
 for _=1,64 do tick() end
 check(listed(missed),'an unannounced change was never found')
 remove(missed) remove(corpse)
 check(#tick()==0,'a removed model stayed listed')
 local hidden=all[420]
 setAsset(hidden,'hidden',false) mmdhl.InvalidateEntityList()
 check(listed(hidden),'explicit invalidation did not refresh the list')
elseif scenario=='server_pose' or scenario=='server_pose_unannounced' then
 -- The server's tick that sends a server-side world's morphs (MMDHLInstance): nothing gives one any more.
 local tick=hooks.Tick and hooks.Tick['MMDHL.NativePose'] check(tick,'the server registered no NativePose tick')
 for i=1,200 do spawn() end for i=1,20 do spawn({class='prop_ragdoll'}) end
 local function ticks(seconds) for _=1,math.floor(seconds*66+.5) do now=now+1/66 tick() end end
 local before=findByClass ticks(10)
 check(findByClass-before<=3,'with no server-side world ten seconds of ticks searched the map '..(findByClass-before)..' times')
 -- A ragdoll given one: its morphs are sent as before, every tick a weight changed, and every tick searches.
 local rag=all[#all] local key=('a'):rep(32)
 local rig={key=key,morphs={{native=0,mmd=0}}} mmdhl.rigs[key]=rig
 rag.nw2.MMDHLRig=key rag.MMDMorphs={} rag.flex={[0]=.5}
 rag.nw2.MMDHLInstance=7
 if scenario=='server_pose' then
  hook.Run('EntityNetworkedVarChanged',rag,'MMDHLInstance',0,7)
  ticks(1/66) check(#sent==1 and sent[1].handle==7,'a ragdoll given a server-side world did not have its morphs sent in the next tick')
 else
  -- Without the change hook (set some other way): the search every five seconds finds it.
  ticks(5.1) check(#sent==1 and sent[1].handle==7,'an unannounced server-side world was not found within five seconds')
 end
 before=findByClass ticks(1/66) check(findByClass-before==1,'once a server-side world existed the tick did not search as before')
 rag.flex[0]=.75 ticks(1/66) check(#sent==2,'a changed weight was not sent in the next tick')
 ticks(1) check(#sent==2,'an unchanged weight was sent again')
else
 error('unknown scenario '..tostring(scenario))
end
print('PASS '..scenario)
