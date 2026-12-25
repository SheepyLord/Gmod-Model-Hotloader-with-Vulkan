-- ADR 0376: the Model Hotloader's poses for a character's own PMX bones (mmdhl/bone_pose.lua) under LuaJIT, with the
-- game's API stubbed: the pose checks and the turns, the server's API and its window messages (permission, pace),
-- the client applying only the changed poses, and the list of bones with the ones the carrier drives.
-- One scenario per run; prints PASS <scenario>.
-- usage: luajit hotloader_bone_pose_harness.lua <scenario> <lua/mmdhl folder>
local scenario,folder=arg[1],arg[2]
local function noop() end
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..why,2) end end
local clock=1000
function RealTime() return clock end CurTime=RealTime
function isnumber(v) return type(v)=='number' end function istable(v) return type(v)=='table' end
function isstring(v) return type(v)=='string' end function isfunction(v) return type(v)=='function' end
function IsValid(e) return type(e)=='table' and e.valid~=false end
function table.Copy(t) if type(t)~='table' then return t end local c={} for k,v in pairs(t) do c[k]=table.Copy(v) end return c end
-- JSON stand-in: each encoding is a distinct string naming a copy of the table.
local encoded,count={},0
util={TableToJSON=function(t) count=count+1 local key='json#'..count encoded[key]=table.Copy(t) return key end,
 JSONToTable=function(s) return encoded[s] and table.Copy(encoded[s]) or nil end}
local hooks={}
hook={Add=function(event,id,fn) hooks[event]=hooks[event] or {} hooks[event][id]=fn end,
 Run=function(event,...) for _,fn in pairs(hooks[event] or {}) do local r=fn(...) if r~=nil then return r end end end}
local E={} E.__index=E
local function entity(fields) local e=setmetatable(fields or {},E) e.nw2=e.nw2 or {} return e end
function E:GetNW2String(k,d) local v=self.nw2[k] if v==nil then return d end return v end E.GetNW2Int=E.GetNW2String
function E:SetNW2String(k,v) self.nw2[k]=v end E.SetNW2Int=E.SetNW2String
function E:GetClass() return self.class or 'prop_ragdoll' end
local calls={}
mmdhl={native={AssetInfo=function(id) calls.info=(calls.info or 0)+1 return id end,
 SetBonePose=function(instance,i,raw) calls[#calls+1]={instance=instance,index=i,raw=raw} end},
 L=function(k) return k end,IsMMD=function(e) return IsValid(e) end,GetAsset=function(e) return e.asset or 'asset' end,
 Decode=function(id) return {bones=5,boneList={{name='センター',english='center',parent=-1,body=0},{name='頭',english='head',parent=0,body=1},
  {name='髪1',english='',parent=1,body=2},{name='髪2',english='',parent=2,body=2},{name='リボン',english='ribbon',parent=1}}} end,
 GetRig=function(e) return e.rig end,GetInstance=function(e) return e.instance or 0 end}
mmdhl.GetMetadata=function(e) return {model=mmdhl.Decode(mmdhl.GetAsset(e)),rig=e.rig} end
local function load(server)
 SERVER=server CLIENT=not server vgui=nil
 dofile(folder..'/bone_pose.lua')
 return mmdhl.bonePose
end
local function near(a,b,e) return math.abs(a-b)<=(e or 1e-6) end

if scenario=='math' then
 local B=load(true)
 for _,t in ipairs({{0,0,0},{30,-20,10},{-170,45,90},{12.5,-89,170}}) do
  local q=B.RotationFromTurns(t[1],t[2],t[3]) local x,y,z=B.TurnsFromRotation(q)
  check(near(x,t[1],1e-6) and near(y,t[2],1e-6) and near(z,t[3],1e-6),'the turns do not come back: '..table.concat(t,' ')..' -> '..x..' '..y..' '..z)
  check(near(q[1]^2+q[2]^2+q[3]^2+q[4]^2,1),'the rotation is not a unit quaternion')
 end
 -- Turns about X then Y then Z of the parent: 90 degrees about Z alone takes X to Y.
 local q=B.RotationFromTurns(0,0,90) check(near(q[3],math.sin(math.pi/4)) and near(q[4],math.cos(math.pi/4)),'90 degrees about Z is not that rotation')
 local nan=0/0
 check(B.Clean({rotation={0,0,0,2},scale={2,2,2},angles={1,2,3}}).rotation[4]==1,'a rotation is not normalised')
 check(B.Clean({rotation={0,0,0,2}}).angles==nil and B.Clean({angles={1,2,3}}).angles[3]==3,'the window turns are not kept as given')
 check(B.Clean({scale={1,1,1}}).translation[1]==0,'a missing translation is not 0')
 for name,pose in pairs({nan={translation={nan,0,0}},far={translation={1001,0,0}},negative={scale={-1,1,1}},big={scale={1,101,1}},zero={rotation={0,0,0,0}},short={translation={1,2}},infinite={rotation={0,0,0,math.huge}}}) do
  check(B.Clean(pose)==nil,'an invalid pose passes: '..name)
 end
 check(B.Clean({scale={0,0,0}})~=nil,'a scale of 0 (a hidden part) is refused')
 check(B.IsRest(B.Clean({})) and B.IsRest(nil),'a pose at rest is not seen as rest')
 check(not B.IsRest(B.Clean({scale={1,1,1.5}})) and not B.IsRest(B.Clean({translation={0,.1,0}})) and not B.IsRest(B.Clean({rotation=B.RotationFromTurns(5,0,0)})),'a pose is seen as rest')
end

if scenario=='server' then
 local B=load(true)
 local seen={} hook.Add('MMDHL.ManualBonePose','test',function(ent,index,pose) seen[#seen+1]={index=index,pose=pose} end)
 local ent=entity()
 check(mmdhl.SetManualBonePose(ent,2,{rotation=B.RotationFromTurns(30,0,0),scale={2,2,2},angles={30,0,0}}),'a pose was refused')
 local raw=ent:GetNW2String('MMDHLManual2','') local sent=util.JSONToTable(raw)
 check(raw~='' and sent.scale[1]==2 and sent.angles[1]==30 and ent:GetNW2Int('MMDHLManualRevision',0)==1,'the pose was not networked with its scale and turns')
 check(ent.MMDHLManual[3] and ent.MMDHLManual[3].scale[2]==2,'the pose is not kept for saves and dupes')
 check(#seen==1 and seen[1].index==2 and seen[1].pose.scale[3]==2,'the change hook did not run with the pose')
 local mine=mmdhl.GetManualBonePose(ent,2) mine.scale[1]=9 check(ent.MMDHLManual[3].scale[1]==2,'GetManualBonePose hands out the kept table')
 check(not mmdhl.SetManualBonePose(ent,5,{}) and not mmdhl.SetManualBonePose(ent,-1,{}) and not mmdhl.SetManualBonePose(ent,1.5,{}),'a bone outside the model was accepted')
 check(not mmdhl.SetManualBonePose(ent,2,{scale={-1,1,1}}) and ent.MMDHLManual[3].scale[1]==2,'an invalid pose replaced the kept one')
 check(mmdhl.SetManualBonePose(ent,2,{}) and ent:GetNW2String('MMDHLManual2','x')=='' and ent.MMDHLManual[3]==nil,'a pose at rest did not clear the bone')
 check(#seen==2 and seen[2].pose==nil and ent:GetNW2Int('MMDHLManualRevision',0)==2,'clearing did not tell the hook or the clients')
 check(calls.info==1,'the asset info was decoded more than once: '..tostring(calls.info))
 mmdhl.SetManualBonePose(ent,1,{translation={0,1,0}}) mmdhl.SetManualBonePose(ent,3,{translation={0,2,0}})
 local before=ent:GetNW2Int('MMDHLManualRevision',0)
 check(mmdhl.ResetManualBonePoses(ent,{3}) and ent.MMDHLManual[4]==nil and ent.MMDHLManual[2]~=nil,'a listed reset did not clear only that bone')
 check(mmdhl.ResetManualBonePoses(ent) and ent.MMDHLManual[2]==nil and ent:GetNW2String('MMDHLManual1','x')=='','a full reset left a pose')
 check(ent:GetNW2Int('MMDHLManualRevision',0)==before+2,'each reset is not one revision')
end

if scenario=='action' then
 local B=load(true)
 local allowed,asked=false,{}
 mmdhl.CanEdit=function(p,ent,property) asked[#asked+1]=property return allowed end
 local ply,ent=entity(),entity()
 local function pose(i,x) return util.TableToJSON({index=i,translation={x,0,0}}) end
 check(not B.ServerAction(ply,ent,'bone',pose(1,1)) and ent.MMDHLManual==nil,'a player without the permission posed a bone')
 check(asked[1]=='bonemanipulate','the permission asked is not Edit Bones\' one: '..tostring(asked[1]))
 allowed=true
 local applied=0 for k=1,31 do if B.ServerAction(ply,ent,'bone',pose(1,k)) then applied=applied+1 end end
 check(applied==30,'31 messages in one moment applied '..applied..', not 30')
 local other=entity() check(B.ServerAction(other,ent,'bone',pose(2,1)),'one player\'s pace held up another')
 clock=clock+.5 applied=0 for k=1,20 do if B.ServerAction(ply,ent,'bone',pose(1,k)) then applied=applied+1 end end
 check(applied==15,'half a second later '..applied..' messages applied, not 15')
 clock=clock+1
 check(B.ServerAction(ply,ent,'bone_reset',util.TableToJSON({indices={1}})) and ent.MMDHLManual[2]==nil and ent.MMDHLManual[3]~=nil,'a reset of one bone')
 check(B.ServerAction(ply,ent,'bone_reset',util.TableToJSON({all=true})) and ent.MMDHLManual[3]==nil,'a reset of all bones')
 check(not B.ServerAction(ply,ent,'bone','not json') and not B.ServerAction(ply,ent,'other',pose(1,1)),'a bad message was taken')
end

if scenario=='client' then
 local B=load(false)
 local source=entity({nw2={MMDHLManualRevision=1,MMDHLManual1='pose-a',MMDHLManual3='pose-b'}})
 local ent=entity()
 B.Apply(ent,source,7,5)
 check(#calls==2 and calls[1].index==1 and calls[1].raw=='pose-a' and calls[2].index==3 and calls[1].instance==7,'the first poses were not applied')
 B.Apply(ent,source,7,5) check(#calls==2,'an unchanged revision posed the character again')
 source.nw2.MMDHLManualRevision=2 source.nw2.MMDHLManual1='pose-c' source.nw2.MMDHLManual3=''
 B.Apply(ent,source,7,5)
 check(#calls==4 and calls[3].index==1 and calls[3].raw=='pose-c' and calls[4].index==3 and calls[4].raw==B.Rest,'a changed pose and a cleared one: '..#calls)
 source.nw2.MMDHLManualRevision=3 B.Apply(ent,source,7,5) check(#calls==4,'a revision with nothing changed posed a bone')
 -- A new instance (instances.lua clears MMDHLManualApplied): every pose goes again.
 ent.MMDHLManualApplied=nil B.Apply(ent,source,8,5)
 check(#calls==5 and calls[5].instance==8 and calls[5].raw=='pose-c','a new instance did not get the poses')
end

if scenario=='bones' then
 load(false)
 local ent=entity({rig={key='r1',bones={{mmd=0},{mmd=1,mmdAliases={}}}}})
 local bones=mmdhl.GetPoseBones(ent)
 check(#bones==5 and bones[1].index==0 and bones[3].index==2,'the list does not count from 0')
 check(bones[1].driven and bones[2].driven and not bones[3].driven and not bones[5].driven,'the carrier\'s bones are not the driven ones')
 check(bones[3].body==2 and bones[2].body==1 and bones[5].body==nil and bones[3].parent==1,'the bodies or parents are not passed on')
 check(mmdhl.bonePose.Label(bones[2])=='head (頭)' and mmdhl.bonePose.Label(bones[3])=='髪1','the labels')
 check(mmdhl.GetPoseBones(ent)==bones,'the list is not kept')
 ent.rig={key='r2',bones={{mmd=0,mmdAliases={2,3}}}}
 check(next(mmdhl.bonePose.ControlBones(bones))==nil,'a bone with no driven bone below it is taken for a control bone')
 local again=mmdhl.GetPoseBones(ent) check(again~=bones and again[3].driven and not again[2].driven,'a new rig does not make a new list')
 -- 頭 (1) is not driven but the driven 髪1 and 髪2 hang below it: its pose could not reach them, so the window leaves it out.
 local control=mmdhl.bonePose.ControlBones(again)
 check(control[1]==true and not control[0] and not control[4] and not control[2],'the control bones are the undriven bones with driven bones below them')
end

print('PASS '..scenario)
