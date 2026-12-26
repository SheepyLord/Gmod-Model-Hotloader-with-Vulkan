-- GitHub issue 41: the Model Hotloader's bullet holes (mmdhl/damage.lua) under LuaJIT, with the game's API stubbed: the
-- settings' defaults and how changed ones are kept; that nothing runs while the switch is off; which entities take holes,
-- the server's bullets, fallback and blasts with their rate limit and messages (a point and a direction in the hit bone's
-- frame), protected players, characters a body stands in for; the client's options, rays, hole limit, hits that painted
-- nothing, hits a frame has no time for and clears; the server's hit log (for later players, corpses, stand-in bodies,
-- duplicates and saves, with the poses the hits were made in and the word of the game that painted them), how fast logs go
-- out and what of them, and the client's replay of one. One scenario per run; prints PASS <scenario>.
-- usage: luajit hotloader_damage_harness.lua <settings|off|server|client|log|replay> <lua/mmdhl folder>
local scenario,folder=arg[1],arg[2]
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..why,2) end end
local function near(a,b,e) return math.abs(a-b)<=(e or 1e-4) end
-- Vectors and yaw-only angles: enough for a bone's frame.
local V={} V.__index=V
function Vector(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
V.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end
V.__sub=function(a,b) return Vector(a.x-b.x,a.y-b.y,a.z-b.z) end
V.__mul=function(a,b) if type(a)=='number' then a,b=b,a end return Vector(a.x*b,a.y*b,a.z*b) end
V.__unm=function(a) return Vector(-a.x,-a.y,-a.z) end
function V:Length() return math.sqrt(self.x^2+self.y^2+self.z^2) end
function V:LengthSqr() return self.x^2+self.y^2+self.z^2 end
function V:IsZero() return self.x==0 and self.y==0 and self.z==0 end
function V:GetNormalized() local l=self:Length() return l>0 and self*(1/l) or Vector() end
function V:Normalize() local n=self:GetNormalized() self.x,self.y,self.z=n.x,n.y,n.z end
function V:DistToSqr(o) return (self-o):LengthSqr() end
vector_origin=Vector()
function Angle(p,y,r) return {p=p or 0,y=y or 0,r=r or 0} end
angle_zero=Angle()
local function rotate(v,yaw) local c,s=math.cos(math.rad(yaw)),math.sin(math.rad(yaw)) return Vector(v.x*c-v.y*s,v.x*s+v.y*c,v.z) end
function WorldToLocal(pos,a,origin,ang) return rotate(pos-origin,-(ang and ang.y or 0)),Angle(0,(a and a.y or 0)-(ang and ang.y or 0)) end
function LocalToWorld(pos,a,origin,ang) return rotate(pos,ang and ang.y or 0)+origin,Angle(0,(a and a.y or 0)+(ang and ang.y or 0)) end
-- A bone's matrix, rows as GMod's VMatrix:ToTable() gives them.
function Matrix()
 local m={pos=Vector(),yaw=0}
 function m:SetTranslation(v) self.pos=v end function m:SetAngles(a) self.yaw=a.y end
 function m:ToTable() local c,n=math.cos(math.rad(self.yaw)),math.sin(math.rad(self.yaw)) return {{c,-n,0,self.pos.x},{n,c,0,self.pos.y},{0,0,1,self.pos.z},{0,0,0,1}} end
 return m
end
-- The game's globals the file uses.
function math.Clamp(v,lo,hi) return math.min(math.max(v,lo),hi) end
FCVAR_ARCHIVE,FCVAR_REPLICATED=128,8192
NULL={valid=false}
-- Console variables, one for both realms as on a listen server. A change runs the callbacks, each kept by its id.
local vars,cvarCallbacks={},{}
cvars={AddChangeCallback=function(name,fn,id) cvarCallbacks[name]=cvarCallbacks[name] or {} cvarCallbacks[name][id or fn]=fn end}
local function convar(name,value,flags,help,min,max)
 local c={name=name,value=value,default=value,flags=flags,help=help,min=min,max=max}
 function c:GetBool() return tonumber(self.value)~=0 end
 function c:GetInt() return math.floor(tonumber(self.value) or 0) end
 function c:GetFloat() return tonumber(self.value) or 0 end
 function c:GetString() return tostring(self.value) end
 function c:SetString(v)
  check(type(v)=='string','a console variable was set to no string')
  local before=self.value if before==v then return end
  self.value=v for _,fn in pairs(cvarCallbacks[name] or {}) do fn(name,before,v) end
 end
 vars[name]=c return c
end
function CreateConVar(name,value,flags,help,min,max) return vars[name] or convar(name,value,flags,help,min,max) end
function CreateClientConVar(name,value,archive,userinfo,help,min,max) return vars[name] or convar(name,value,archive and FCVAR_ARCHIVE or 0,help,min,max) end
function GetConVar(name) return vars[name] end
local function set(name,value) vars[name]:SetString(tostring(value)) end
function IsValid(e) return type(e)=='table' and e.valid~=false end
function isstring(v) return type(v)=='string' end function istable(v) return type(v)=='table' end
function isfunction(v) return type(v)=='function' end
local clock,tick=1000,1
function CurTime() return clock end RealTime=CurTime
local frame=1
function FrameNumber() return frame end
engine={TickCount=function() return tick end}
local alone=false
game={GetAmmoID=function(name) return name=='SMG1' and 4 or -1 end,GetAmmoPlayerDamage=function() return 12 end,GetAmmoNPCDamage=function() return 5 end,SinglePlayer=function() return alone end}
local hooks,hookCalls={},0
hook={Add=function(event,id,fn) hookCalls=hookCalls+1 hooks[event]=hooks[event] or {} hooks[event][id]=fn end,
 Remove=function(event,id) if hooks[event] then hooks[event][id]=nil end end,
 Run=function(event,...) for _,fn in pairs(hooks[event] or {}) do local r=fn(...) if r~=nil then return r end end end}
local function hookList() local list={} for event,ids in pairs(hooks) do for id in pairs(ids) do list[#list+1]=event..'/'..id end end table.sort(list) return table.concat(list,' ') end
-- Each call is 1.5 ms later: a replay's frame budget (2 ms) paints two hits.
local sys=0
function SysTime() sys=sys+.0015 return sys end
-- The duplicator's entity modifiers, as GMod keeps them on the entity.
duplicator={mods={},ClearEntityModifier=function(ent,name) if ent.EntityMods then ent.EntityMods[name]=nil end end,
 StoreEntityModifier=function(ent,name,data) ent.EntityMods=ent.EntityMods or {} ent.EntityMods[name]=data end,
 RegisterEntityModifier=function(name,fn) duplicator.mods[name]=fn end}
local timers={}
timer={Simple=function(_,fn) timers[#timers+1]=fn end,Create=function(name,_,_,fn) timers[name]=fn end,Remove=function(name) timers[name]=nil end}
local function runTimers() local list=timers timers={} for k,fn in pairs(list) do if type(k)=='number' then fn() else timers[k]=fn end end end
local sent,netNames,writing={},{},nil
-- A number that does not fit its bits would arrive as another one.
local function fits(v,lo,hi) check(type(v)=='number' and v==math.floor(v) and v>=lo and v<=hi,'a number does not fit its bits: '..tostring(v)) end
net={Start=function(name) check(writing==nil,'a message was started within another') writing={name=name,values={}} end,
 WriteEntity=function(v) table.insert(writing.values,v) end,
 WriteUInt=function(v,bits) fits(v,0,2^bits-1) table.insert(writing.values,{v,bits}) end,
 WriteBool=function(v) check(type(v)=='boolean','no boolean was written') table.insert(writing.values,{v,'bool'}) end,
 WriteData=function(v,n) check(type(v)=='string' and n==#v and n>0,'data of another length was written') table.insert(writing.values,{v,'data'}) end,
 WriteVector=function(v) table.insert(writing.values,v) end,WriteNormal=function(v) table.insert(writing.values,v) end,
 Broadcast=function() writing.all=true sent[#sent+1]=writing writing=nil end,
 BytesWritten=function() local bits=0 for _,v in ipairs(writing.values) do bits=bits+(type(v)=='table' and v[2] and (v[2]=='bool' and 1 or v[2]=='data' and #v[1]*8 or v[2]) or 64) end return math.ceil(bits/8),bits end,
 Send=function(to) writing.to=to sent[#sent+1]=writing writing=nil end,
 SendToServer=function() writing.server=true sent[#sent+1]=writing writing=nil end,
 Receive=function(name,fn) netNames[name]=fn end}
local reading
function net.ReadEntity() return table.remove(reading,1) end
-- Read with the bits it was written with.
function net.ReadUInt(bits) local v=table.remove(reading,1) check(type(v)=='table' and (not v[2] or v[2]==bits),'a number is read with other bits than it was written with') return v[1] end
function net.ReadBool() return net.ReadUInt('bool') end
function net.ReadData(n) local v=net.ReadUInt('data') check(#v==n,'data is read with another length than it was written with') return v end
net.ReadVector=net.ReadEntity net.ReadNormal=net.ReadEntity
-- A message as its receiver reads it, to its end.
local function deliver(name,values,from)
 reading={} for i,v in ipairs(values) do reading[i]=v end
 netNames[name](0,from)
end
util={AddNetworkString=function(name) netNames[name]=netNames[name] or true end,NetworkStringToID=function(name) return netNames[name] and 1 or 0 end}
local encoded,count={},0
local function copy(t) if type(t)~='table' or getmetatable(t) then return t end local out={} for k,v in pairs(t) do out[k]=copy(v) end return out end
function util.TableToJSON(t) count=count+1 local key='json#'..count encoded[key]=copy(t) return key end
function util.JSONToTable(s) return copy(encoded[s]) end
local files={}
local root,reads={},0 -- (the game's own folder: {time=, text=})
file={Read=function(path,where) if where=='BASE_PATH' then reads=reads+1 return root[path] and root[path].text end return files[path] end,Time=function(path) return root[path] and root[path].time or 0 end,Size=function(path) return root[path] and #root[path].text or -1 end,Write=function(path,text) files[path]=text end,CreateDir=function() end,Delete=function(path) files[path]=nil end}
-- Who a message goes to: the players around a point (its PVS), and those added by name.
function RecipientFilter() return {players={},AddPVS=function(self,where) self.pvs=where end,AddPlayer=function(self,ply) self.players[#self.players+1]=ply end} end
local humans={}
player={GetHumans=function() return humans end,GetAll=function() return humans end}
local me=nil
function LocalPlayer() return me end
local props={}
properties={Add=function(name,t) props[name]=t end,CanBeTargeted=function() return true end}
local refuses={}
gamemode={Call=function(name,...) local fn=refuses[name] if fn then return fn(...) end return true end}
concommand={list={},Add=function(name,fn) concommand.list[name]=fn end}
function MsgN() end
-- Entities: a carrier with bones along +X, each turned by its index times 90 degrees of yaw.
local E={} E.__index=E
local boneReads,sightChecks,flags=0,0,0
local function entity(fields) return setmetatable(fields,E) end
function E:GetClass() return self.class or 'prop_ragdoll' end
function E:IsPlayer() return self.kind=='player' end function E:IsNPC() return self.kind=='npc' end
function E:GetNW2Bool(name,d) local v=self['nw_'..name] if v==nil then return d end return v end
function E:SetNW2Bool(name,v) flags=flags+1 self['nw_'..name]=v end
function E:GetNW2Entity(name) return self['nw_'..name] end
function E:EntIndex() return self.index or 1 end
function E:GetRagdollEntity() return self.ragdoll end
function E:HasGodMode() return self.god==true end
-- lift raises bone 3 (another pose); unset: a bone the server has not set up reads as the entity itself.
function E:GetBoneCount() return 4 end
function E:GetBonePosition(i)
 boneReads=boneReads+1
 if i<0 or i>3 then return nil end
 if self.unset==i then return self:GetPos(),Angle() end
 return Vector(i*10,0,i==3 and self.lift or 0),Angle(0,i*90,0)
end
function E:IsListenServerHost() return self.host==true end
function E:IsRagdoll() return self:GetClass()=='prop_ragdoll' end
function E:TranslatePhysBoneToBone(p) return p end
function E:GetHitboxSet() return 0 end
function E:GetHitBoxBone(h) return h end
function E:GetPos() return self.pos or Vector() end
function E:SetupBones() end
function E:GetViewEntity() return self.camera end
-- What lies in sight of an entity: the ones it is told of.
function E:TestPVS(e) sightChecks=sightChecks+1 return self.sees==e end
function E:WorldSpaceCenter() return self:GetPos() end function E:GetShootPos() return self:GetPos() end function E:BoundingRadius() return 40 end
function V:Distance(o) return (self-o):Length() end
mmdhl={L=function(k) return k end,IsMMD=function(e) return IsValid(e) and e.mmd~=false end,GetInstance=function(e) return e.instance or 0 end,
 GetAsset=function(e) return e.asset end,Entities=function() return ents.GetAll() end}
-- Whether a character is here, as carrier.lua says it, and its word that one came or went (ADR 0529).
local here=true
function mmdhl.AnyCharacter() return here end
local function comes() here=true hook.Run('MMDHLCharacterAppeared',{},{}) end
local function goes() here=false hook.Run('MMDHLCharacterGone',{},{}) end
ents={GetAll=function() return {} end}
local function load(server)
 SERVER=server CLIENT=not server
 dofile(folder..'/damage.lua')
 return mmdhl.damage
end
-- The switch, as the host turns it: the server's callback, and on a client the server's word.
local function switch(value)
 set('mmdhl_damage',value and 1 or 0)
 if CLIENT then deliver('MMDHL.DamageState',{{value,'bool'}}) end
end
local asset=string.rep('a',64)
-- Every scenario but the settings' begins in a game whose host has turned the holes off.
if scenario~='settings' then convar('mmdhl_damage','1',FCVAR_REPLICATED) vars.mmdhl_damage.value='0' end

if scenario=='settings' then
 local server,client='mmd_hotloader/damage_server.json','mmd_hotloader/damage_client.json'
 local D=load(true)
 check(vars.mmdhl_damage and vars.mmdhl_damage.default=='1' and D.active==true and hookList():find('EntityTakeDamage/MMDHL.Damage',1,true),'the switch is not on by default, or the server does not watch the game from the start')
 -- The game would keep an archived variable's value for good, changed or not, and with it a default nobody has tried.
 for _,d in ipairs(D.SETTINGS) do check(vars[d[1]].flags==FCVAR_REPLICATED,d[1]..' is archived, or not replicated') end
 for _,name in ipairs({'mmdhl_damage_ragdolls','mmdhl_damage_npcs','mmdhl_damage_players','mmdhl_damage_corpses','mmdhl_damage_blasts'}) do
  check(vars[name].default=='1',name..' is not on by default')
 end
 mmdhl.damage=nil
 D=load(false)
 local defaults={mmdhl_damage_show='1',mmdhl_damage_size='100',mmdhl_damage_fray='25',mmdhl_damage_through='1',mmdhl_damage_depth='12',mmdhl_damage_beneath='0',mmdhl_damage_parts='0',mmdhl_damage_holes='64',mmdhl_damage_resolution='0',mmdhl_damage_test='0'}
 for name,value in pairs(defaults) do check(vars[name] and vars[name].default==value,name..' does not default to '..value) check(vars[name].flags==0,name..' is archived') end
 check(#D.CLIENT_SETTINGS==9 and props.mmdhl_damage_clear and props.mmdhl_damage_parts,'the right-click entries are missing')
 check(next(files)==nil,'a start wrote a setting nobody changed')
 -- What somebody changes is kept, each realm's in its own file, and is there at the next start; what goes back to its
 -- default is let go of, and the file with the last of them.
 set('mmdhl_damage',0) set('mmdhl_damage_size','150') set('mmdhl_damage_fray','40') set('mmdhl_damage_through','0')
 check(encoded[files[server]].mmdhl_damage==0 and encoded[files[client]].mmdhl_damage_size==150 and encoded[files[client]].mmdhl_damage==nil,'a changed setting was not kept in its realm\'s file')
 set('mmdhl_damage_fray','25')
 check(encoded[files[client]].mmdhl_damage_fray==nil and encoded[files[client]].mmdhl_damage_size==150,'a setting back at its default is still kept')
 local function restart() vars,cvarCallbacks,mmdhl.damage={},{},nil load(true) local kept=mmdhl.damage mmdhl.damage=nil load(false) return kept end
 restart()
 check(vars.mmdhl_damage.value=='0' and vars.mmdhl_damage_size.value=='150' and vars.mmdhl_damage_through.value=='0' and vars.mmdhl_damage_fray.value=='25' and vars.mmdhl_damage_npcs.value=='1','a kept setting was not there at the next start')
 -- A file from anywhere: numbers within the setting's range, names of its own.
 files[client]=util.TableToJSON({mmdhl_damage_size=9000,mmdhl_damage_holes='x',mmdhl_damage=0,sv_cheats=1})
 restart()
 check(vars.mmdhl_damage_size.value=='300' and vars.mmdhl_damage_holes.value=='64' and vars.mmdhl_damage.value=='0' and vars.sv_cheats==nil,'a kept value was taken unchecked')
 set('mmdhl_damage',1) set('mmdhl_damage_size','100')
 check(files[server]==nil and (files[client]==nil or encoded[files[client]].mmdhl_damage_size==nil),'the last change went back, and its file stayed')
 -- From before the holes were on by default (ADR 0530): a host who had turned them on is at the default now, and the next
 -- change lets go of the old line. Off, from now on, stays off.
 files[server]=util.TableToJSON({mmdhl_damage=1,mmdhl_damage_blasts=0}) D=restart()
 check(vars.mmdhl_damage.value=='1' and vars.mmdhl_damage_blasts.value=='0' and D.active==true,'a switch turned on before the holes were on by default')
 set('mmdhl_damage_npcs',0) check(encoded[files[server]].mmdhl_damage==nil and encoded[files[server]].mmdhl_damage_blasts==0,'the old line stayed in the file')
 set('mmdhl_damage',0) hooks={} D=restart() check(vars.mmdhl_damage.value=='0' and D.active~=true and not hookList():find('EntityTakeDamage',1,true),'an off is not kept')
end

if scenario=='off' then
 -- While the switch is off nothing of the server's half answers the game: characters shot, blown up, killed, stood in for,
 -- spawned; clients that ask.
 local D=load(true)
 local before=hookList()
 check(before=='' and next(timers)==nil and #sent==0,'the server\'s half installs something while off: '..before)
 local npc,ragdoll,ply=entity({kind='npc',class='npc_citizen',asset=asset}),entity({asset=asset}),entity({kind='player',asset=asset,host=true})
 humans={ply}
 for _,event in ipairs({'PostEntityFireBullets','EntityTakeDamage','CreateEntityRagdoll','MMDHLActiveTaken','MMDHLActiveReturned','PostPlayerDeath','PlayerSpawn'}) do
  hook.Run(event,npc,ragdoll)
 end
 local guest=entity({kind='player'})
 for _=1,1000 do
  deliver('MMDHL.DamageLog',{{false,'bool'},npc,{0,32},{0,32}},guest)
  reading={npc} props.mmdhl_damage_clear:Receive(0,guest)
 end
 check(#sent==0 and flags==0 and next(timers)==nil and boneReads==0 and D.Log(npc)==nil,'the server\'s half did something while off')
 -- A guest's own "Clear all holes" is answered whatever the switch: to that guest alone, a few times.
 for _=1,1000 do deliver('MMDHL.DamageClear',{},guest) end
 check(#sent==5,'a guest is answered at any pace while off: '..#sent)
 for _,m in ipairs(sent) do check(m.name=='MMDHL.DamageClear' and m.to==guest and not m.all,'a guest\'s clear went to others while off') end
 sent={}
 -- On: its hooks, and the clients are told. Off again: none.
 switch(true)
 check(#sent==1 and sent[1].name=='MMDHL.DamageState' and sent[1].all and sent[1].values[1][1]==true,'the clients were not told that the switch is on')
 check(select(2,hookList():gsub('MMDHL.Damage',''))==7,'the server does not watch the game while on: '..hookList())
 hooks.CreateEntityRagdoll['MMDHL.Damage'](npc,ragdoll)
 check(flags==0,'a corpse got a networked flag')
 -- A player who lived on while it was off starts without the holes of an earlier life; other characters keep theirs.
 D.Send(ply,{bone=0,pos=Vector(),dir=Vector(1,0,0)},10,D.KIND_BULLET,Vector()) D.Send(npc,{bone=0,pos=Vector(),dir=Vector(1,0,0)},10,D.KIND_BULLET,Vector())
 sent={} switch(false)
 check(#sent==1 and sent[1].values[1][1]==false and hookList()=='' and next(timers)==nil,'something of the server\'s half is left when it is off again: '..hookList())
 check(D.Log(npc) and #D.Log(npc).hits==1,'the logs were lost when it was turned off')
 set('mmdhl_damage','0.0') check(#sent==1,'the same switch was told twice')
 switch(true) check(D.Log(ply)==nil and D.Log(npc)~=nil,'a player kept the holes of a life nobody counted, or a character lost its own')
 switch(false)
 -- The client's half: one read of the switch when the game has it, then nothing.
 mmdhl.damage,hooks,timers,sent,cvarCallbacks=nil,{},{},{},{}
 local calls,readied=0,0
 mmdhl.native=setmetatable({},{__index=function(_,name) return name:sub(1,6)=='Damage' and function() calls=calls+1 if name=='DamagePrepare' then readied=readied+1 end return name=='DamageAvailable' or name=='DamageClear' or nil end or nil end})
 me=entity({kind='player'})
 local character=entity({instance=5,index=9,asset=asset})
 ents.GetAll=function() return {character} end
 me=nil D=load(false) me=entity({kind='player'})
 check(hookList()=='InitPostEntity/MMDHL.Damage' and next(timers)==nil,'the client\'s half installs something while off: '..hookList())
 hooks.InitPostEntity['MMDHL.Damage']()
 check(hookList()=='' and next(timers)==nil and #sent==0,'the client\'s read of the switch left something: '..hookList())
 deliver('MMDHL.Damage',{character,{1,8},Vector(),Vector(1,0,0),{20,10},{0,2},{5,16},{6,32}})
 set('mmdhl_damage_size','200') set('mmdhl_damage_size','100')
 check(calls==0 and hookList()=='' and #sent==0 and D.active~=true,'the client\'s half did something while off')
 -- On: it hears of characters, and looks at them every half second only while one is here (ADR 0529). And off again.
 here=false switch(true)
 check(timers['MMDHL.Damage']==nil and hookList()=='MMDHLCharacterAppeared/MMDHL.Damage MMDHLCharacterGone/MMDHL.Damage NotifyShouldTransmit/MMDHL.Damage','the client does something while nobody is here: '..hookList())
 comes() check(timers['MMDHL.Damage'],'the client does not watch its characters while on')
 timers['MMDHL.Damage']() check(#sent==1,'the log was not asked for')
 character.instance=0 goes() check(timers['MMDHL.Damage']==nil,'it goes on after the last one has gone')
 check(readied==1,'its model was not made ready once') character.instance=5 comes() timers['MMDHL.Damage']() check(readied==2,'what it knew of a character that had gone stayed: its model is not made ready again')
 D.Replay(character,{{bone=0,pos=Vector(),dir=Vector(1,0,0),damage=9,kind=0,seed=1,serial=1}})
 calls=0 switch(false)
 check(calls>0 and hookList()=='' and next(timers)==nil,'something of the client\'s half is left when it is off again: '..hookList())
 -- A client that joins a game with the switch on reads it once.
 set('mmdhl_damage',1) mmdhl.damage,hooks,timers=nil,{},{} me=nil D=load(false) me=entity({kind='player'})
 hooks.InitPostEntity['MMDHL.Damage']() check(D.active and timers['MMDHL.Damage'],'a client that joined did not read the switch')
end

if scenario=='server' then
 local D=load(true)
 check(netNames['MMDHL.Damage'] and netNames['MMDHL.DamageClear'],'the network strings are not registered')
 local ragdoll=entity({instance=1})
 local npc=entity({kind='npc',class='npc_citizen'})
 local ply=entity({kind='player',class='player'})
 local plain=entity({mmd=false})
 check(D.Kind(ragdoll)=='ragdolls' and D.Kind(npc)=='npcs' and D.Kind(ply)=='players' and D.Kind(plain)==nil and D.Kind(entity({class='prop_physics'}))==nil,'the kinds are wrong')
 check(not D.Takes(ragdoll),'a ragdoll takes holes with the switch off')
 switch(true)
 check(D.Takes(ragdoll) and D.Takes(npc) and D.Takes(ply) and not D.Takes(plain),'the switch does not let carriers alone take holes')
 -- What the game makes of one that died is a corpse, not a ragdoll, to the settings; each kind has its own.
 local corpse=entity({instance=2})
 hooks.CreateEntityRagdoll['MMDHL.Damage'](npc,corpse) hooks.CreateEntityRagdoll['MMDHL.Damage'](plain,ragdoll)
 check(D.Kind(corpse)=='corpses' and D.Kind(ragdoll)=='ragdolls','a corpse the server keeps is not told from a ragdoll')
 for kind,one in pairs({ragdolls=ragdoll,npcs=npc,players=ply,corpses=corpse}) do
  set('mmdhl_damage_'..kind,0)
  for other,e in pairs({ragdolls=ragdoll,npcs=npc,players=ply,corpses=corpse}) do check(D.Takes(e)==(other~=kind),'with '..kind..' off, '..other..' are wrong') end
  set('mmdhl_damage_'..kind,1)
  check(D.Takes(one),kind..' take no holes with their setting on')
 end
 -- A traced bullet: the message holds its bone, the point and direction in that bone's frame, the damage and a serial.
 local fire=hooks.PostEntityFireBullets['MMDHL.Damage']
 sent={}
 fire(entity({kind='player'}),{Trace={Entity=ragdoll,Normal=Vector(0,1,0),HitPos=Vector(21,3,4),PhysicsBone=2},Damage=0,AmmoType='SMG1'})
 check(#sent==1,'the bullet was not sent')
 local m=sent[1]
 check(m.name=='MMDHL.Damage' and m.values[1]==ragdoll and m.values[2][1]==2,'the message does not name the entity and its bone')
 -- Bone 2 sits at (20,0,0) turned 180 degrees: the point (21,3,4) is (-1,-3,4) there, the direction (0,1,0) is (0,-1,0).
 local lp,ld=m.values[3],m.values[4]
 check(near(lp.x,-1) and near(lp.y,-3) and near(lp.z,4),'the point is not in the bone\'s frame')
 check(near(ld.x,0) and near(ld.y,-1),'the direction is not in the bone\'s frame')
 check(m.values[5][1]==12 and m.values[6][1]==D.KIND_BULLET and m.values[7][1]==1,'the damage (from the ammo), kind or serial is wrong')
 check(m.to.pvs.x==21 and m.to.pvs.y==3 and #m.to.players==0,'the message does not go to the players who see the point')
 -- And to every other whose game has the character: its bounds in sight, or in the sight of the camera they look through.
 -- They are looked for once a tick, however many holes it makes.
 local camera=entity({sees=ragdoll})
 local seesIt,looksAt,away=entity({kind='player',sees=ragdoll}),entity({kind='player',camera=camera}),entity({kind='player',camera=entity({}),sees=ragdoll})
 humans={seesIt,looksAt,away,entity({kind='player'})}
 local again={Trace={Entity=ragdoll,Normal=Vector(0,1,0),HitPos=Vector(21,3,4),PhysicsBone=2},Damage=5}
 tick=tick+1 sightChecks=0
 for _=1,3 do fire(nil,again) end
 for i=2,4 do local to=sent[i].to.players check(#to==2 and to[1]==seesIt and to[2]==looksAt,'a hit does not go to every player who has the character in sight') end
 check(sightChecks==4,'who sees a character was worked out more than once a tick: '..sightChecks)
 seesIt.sees=nil tick=tick+1 fire(nil,again) check(#sent[5].to.players==1,'who sees a character was not worked out again in the next tick')
 humans={} sent={sent[1]}
 -- The client finds the same world point on its own pose.
 local pos=LocalToWorld(lp,angle_zero,Vector(20,0,0),Angle(0,180,0))
 check(near(pos.x,21) and near(pos.y,3),'the point does not come back to the world')
 -- Not a carrier, no trace entity, a zero direction: nothing.
 fire(nil,{Trace={Entity=plain,Normal=Vector(1,0,0),HitPos=Vector()}})
 fire(nil,{Trace={Entity=ragdoll,Normal=Vector(),HitPos=Vector()}})
 fire(nil,{})
 check(#sent==1,'something that is no carrier hit was sent')
 -- The rate limit: 30 at once, then 30 a second.
 sent={}
 for _=1,40 do fire(nil,{Trace={Entity=npc,Normal=Vector(1,0,0),HitPos=Vector(1,0,0),HitBox=1},Damage=20}) end
 check(#sent==30,'the burst is not 30 but '..#sent)
 clock=clock+.1
 for _=1,10 do fire(nil,{Trace={Entity=npc,Normal=Vector(1,0,0),HitPos=Vector(1,0,0),HitBox=1},Damage=20}) end
 check(#sent==33,'a tenth of a second does not let 3 more through: '..#sent)
 -- Bullet damage without a traced bullet: sent a tick later; with one in the same tick, before it or after: not again.
 local info={}
 function info:IsExplosionDamage() return self.blast end function info:IsBulletDamage() return not self.blast and not self.burn end
 function info:GetDamagePosition() return self.pos end function info:GetDamageForce() return self.force end
 function info:GetDamage() return 30 end function info:GetReportedPosition() return self.reported or Vector() end function info:GetAttacker() return self.by end
 local function hit(t) return setmetatable(t,{__index=info}) end
 local damage=hooks.EntityTakeDamage['MMDHL.Damage']
 clock=clock+10 sent={} tick=50
 local other=entity({instance=3})
 damage(other,hit({pos=Vector(10,1,0),force=Vector(0,0,-5)}))
 check(#sent==0,'the fallback did not wait for the traced bullet of its tick')
 runTimers()
 check(#sent==1 and sent[1].values[2][1]==1,'the fallback was not sent on the bone nearest its point')
 local traced={Trace={Entity=other,Normal=Vector(1,0,0),HitPos=Vector(1,0,0),PhysicsBone=1},Damage=20}
 tick=51 sent={}
 damage(other,hit({pos=Vector(10,1,0),force=Vector(0,0,-5)})) fire(nil,traced) runTimers()
 check(#sent==1,'a hit a traced bullet sent after it went again')
 tick=52 sent={} fire(nil,traced) boneReads=0
 damage(other,hit({pos=Vector(10,1,0),force=Vector(0,0,-5)})) runTimers()
 check(#sent==1 and boneReads==0,'the damage of a traced bullet was worked out again')
 tick=53 sent={} damage(other,hit({burn=true,pos=Vector(10,1,0),force=Vector(0,0,-5)})) runTimers()
 check(#sent==0,'damage of another kind made a hole')
 -- Explosions: a few holes toward bones, from the blast; none with explosions off.
 tick=60 sent={}
 local blast={blast=true,reported=Vector(0,-100,0),pos=Vector()}
 damage(other,hit(blast))
 check(#sent==1 and sent[1].values[6][1]==D.KIND_BLAST,'an explosion of 30 did not make one hole')
 set('mmdhl_damage_blasts',0) sent={}
 damage(other,hit(blast))
 check(#sent==0,'an explosion made holes with explosions off')
 set('mmdhl_damage_blasts',1)
 -- A player nobody can hurt keeps their clothing on a server; alone in a game, a god's tears like anyone's.
 local gunman=entity({kind='player'})
 local at={Trace={Entity=ply,Normal=Vector(1,0,0),HitPos=Vector(1,0,0),HitBox=1},Damage=20}
 local function holes() sent={} clock=clock+10 tick=tick+1 fire(gunman,at) tick=tick+1 damage(ply,hit({pos=Vector(10,1,0),force=Vector(0,0,-5),by=gunman})) runTimers() damage(ply,hit({blast=true,reported=Vector(0,-100,0),pos=Vector(),by=gunman})) return #sent end
 check(holes()==3,'a player was not hit in each way')
 ply.god=true check(holes()==0,'a player in god mode was hit') alone=true check(holes()==3,'a player alone in their game in god mode was not hit') alone=false ply.god=nil
 local asked
 refuses.PlayerShouldTakeDamage=function(victim,attacker) asked=attacker return victim~=ply end
 check(holes()==0 and asked==gunman,'a player the server keeps from harm was hit, or it was not asked who shot')
 asked=nil fire(gunman,at) check(asked==gunman,'the game was not asked about who fired')
 at.Attacker=ply asked=nil fire(gunman,at) check(asked==ply,'the game was not asked about the one the bullet names') at.Attacker=nil
 fire(nil,at) check(asked==NULL,'the game was asked about no attacker at all')
 refuses.PlayerShouldTakeDamage=nil
 -- A character a body stands in for (active.lua): the body has its own hits and passes their damage on, which would be the
 -- same holes again. What had it taken came before there was a body, and is the body's.
 local actor,body=entity({kind='npc',class='npc_citizen',asset=asset}),entity({asset=asset,index=77})
 clock=clock+10 tick=70 sent={}
 damage(actor,hit(blast)) check(#sent==1 and sent[1].values[1]==actor,'an explosion beside a character on its feet made no hole')
 actor.nw_MMDHLActiveTaken=true hooks.MMDHLActiveTaken['MMDHL.Damage'](actor,body)
 damage(actor,hit(blast)) check(#sent==2 and sent[2].values[1]==body and #D.Log(body).hits==2 and #D.Log(actor).hits==1,'the explosion that had a character taken is not its body\'s')
 tick=71 sent={}
 for _=1,5 do tick=tick+1 fire(gunman,{Trace={Entity=body,Normal=Vector(1,0,0),HitPos=Vector(1,0,0),PhysicsBone=1},Damage=20}) damage(body,hit({pos=Vector(1,0,0),force=Vector(1,0,0)})) damage(actor,hit({pos=Vector(1,0,0),force=Vector(1,0,0)})) runTimers() end
 damage(body,hit(blast)) damage(actor,hit(blast))
 check(#sent==6 and #D.Log(body).hits==8 and #D.Log(actor).hits==1,'shots at a body that stands in for a character were taken twice: '..#sent)
 actor.nw_MMDHLActiveTaken=nil
 -- The clear for everyone.
 D.Send(ragdoll,{bone=0,pos=Vector(),dir=Vector(1,0,0)},5,D.KIND_BULLET,Vector())
 sent={}
 D.ClearFor(ragdoll)
 check(#sent==1 and sent[1].name=='MMDHL.DamageClear' and sent[1].values[1][1]==false and sent[1].values[2]==ragdoll and sent[1].all and D.Log(ragdoll)==nil,'the clear did not go to everyone')
 local menu=props.mmdhl_damage_clear
 check(menu.Filter(menu,ragdoll,{})~=false and not menu.Filter(menu,plain,{}),'the right-click entry is offered to the wrong entities')
 -- Asked for from the menu: what the game lets a player reach, and a player's character, which it never does, from as near.
 local asker,victim=entity({kind='player'}),entity({kind='player',pos=Vector(1000,0,0)})
 local reachable=true
 function properties.CanBeTargeted(e) return not e:IsPlayer() and reachable end
 local function tear(e) D.Send(e,{bone=0,pos=Vector(),dir=Vector(1,0,0)},5,D.KIND_BULLET,Vector()) end
 local function asks(e,by) sent={} reading={e} menu:Receive(0,by or asker) return #sent==1 and sent[1].name=='MMDHL.DamageClear' and sent[1].values[2]==e end
 tear(ragdoll) tear(victim) clock=clock+10
 check(asks(ragdoll) and asks(victim),'the menu does not clear a character in reach')
 tear(ragdoll) tear(victim) clock=clock+10
 reachable=false victim.pos=Vector(1100,0,0)
 check(not asks(ragdoll) and not asks(victim) and not asks(plain),'the menu cleared a character out of reach')
 reachable=true clock=clock+10
 -- Nothing to clear is nothing to tell anyone, and nobody may ask for more than a few a second.
 check(asks(ragdoll) and not asks(ragdoll) and not asks(ragdoll),'a character without holes was cleared again')
 local crowd={} for i=1,20 do crowd[i]=entity({index=100+i}) tear(crowd[i]) end
 clock=clock+10
 local let=0 for _,e in ipairs(crowd) do if asks(e) then let=let+1 end end
 check(let==5,'a player cleared '..let..' characters at once')
 clock=clock+1 let=0 for _,e in ipairs(crowd) do if asks(e) then let=let+1 end end
 check(let==2 and asks(crowd[20],entity({kind='player'})),'a second did not let two more clears through, or another player had to wait for them: '..let)
 -- "Clear all holes": the host's empties every log for everyone; another player's own screen is told how far the hits go.
 for _,e in ipairs(crowd) do tear(e) end
 local last=D.Log(crowd[20]).hits[1].serial
 local guest,host=entity({kind='player'}),entity({kind='player',host=true})
 sent={} deliver('MMDHL.DamageClear',{},guest)
 check(#sent==1 and sent[1].to==guest and sent[1].values[1][1]==true and sent[1].values[2][1]>=last and D.Log(crowd[1]),'a guest\'s clear went to others, or emptied the logs')
 for _=1,20 do deliver('MMDHL.DamageClear',{},guest) end check(#sent==5,'a player asked for more than a few clears: '..#sent)
 sent={} deliver('MMDHL.DamageClear',{},host)
 check(#sent==1 and sent[1].all and sent[1].values[1][1]==true,'the host\'s clear did not go to everyone')
 for _,e in ipairs(crowd) do check(D.Log(e)==nil,'the host\'s clear left a log') end
 -- A server that has sent more hits than a seed's 16 bits hold: the serials go on, and no seed is 0 (the natives' "any").
 local old=entity({instance=4})
 for i=1,65600 do D.Send(old,{bone=0,pos=Vector(),dir=Vector(1,0,0)},5,D.KIND_BULLET,Vector()) if i%1000==0 then sent={} end end
 local kept=D.Log(old).hits
 check(kept[64].serial>65600 and kept[64].serial==kept[63].serial+1,'the serials went round')
 for _,h in ipairs(kept) do check(h.seed>=1 and h.seed<=65535 and (h.seed-h.serial)%65535==0,'a seed does not fit, or two serials in a row share one') end
end

if scenario=='client' then
 local calls,shots={},0
 local available,paints=true,true
 mmdhl.native={DamageAvailable=function() return available end,
  DamageHit=function(instance,origin,dir,json,pose)
   calls[#calls+1]={kind='hit',instance=instance,origin=origin,dir=dir,options=util.JSONToTable(json),pose=pose}
   if paints then shots=shots+1 end
   return util.TableToJSON({hit=true,painted=paints and {{part=1,texels=12}} or {},shot=paints and shots or nil})
  end,
  DamageRebuild=function(instance,json) calls[#calls+1]={kind='rebuild',instance=instance,shots=util.JSONToTable(json)} return util.TableToJSON({shots=0}) end,
  DamageCollect=function() return 0 end,
  DamageClear=function(instance) calls[#calls+1]={kind='clear',instance=instance} return true end,
  DamagePrepare=function(instance) calls[#calls+1]={kind='prepare',instance=instance} return true end,
  DamageBeneath=function(mode) calls[#calls+1]={kind='beneath',mode=mode} end}
 me=entity({kind='player'})
 local D=load(false)
 local ent=entity({instance=7,index=3,asset=asset})
 ents={GetAll=function() return {ent} end}
 set('mmdhl_damage_beneath',1)
 check(#calls==0,'the natives were told what lies beneath a hole while there are none')
 switch(true)
 -- What shows where a model has no body is told to the natives when the switch turns on and whenever it changes.
 check(#calls==1 and calls[1].kind=='beneath' and calls[1].mode==1,'the natives were not told what lies beneath a hole')
 set('mmdhl_damage_beneath',2)
 check(#calls==2 and calls[2].mode==2,'a change of what lies beneath a hole did not reach the natives')
 set('mmdhl_damage_beneath',0)
 -- A bullet of 20 damage on bone 1 (at (10,0,0), turned 90 degrees): its point (0,-2,0) there is (12,0,0) in the
 -- world, its direction (0,1,0) there is (-1,0,0); the shot starts 12 units before the point.
 local hit={bone=1,pos=Vector(0,-2,0),dir=Vector(0,1,0),damage=20,kind=D.KIND_BULLET,seed=77}
 check(D.Apply(ent,hit),'the hit was not painted')
 local c=calls[#calls]
 check(c.kind=='hit' and c.instance==7,'the natives were not asked to paint the instance')
 check(near(c.origin.x,24) and near(c.origin.y,0) and near(c.dir.x,-1),'the shot is not on the hit bone of this pose: '..c.origin.x..','..c.origin.y)
 local o=c.options
 check(near(o.radius,1) and near(o.fray,.25) and o.seed==77 and o.maskSize==1024 and o.firstPartOnly==false and o.tearable==nil,'the default options are wrong')
 check(near(o.depth,12) and near(o.length,36),'a bullet\'s shot is not traced as far behind the hit as its cut goes')
 check(c.pose==nil and o.cloth==nil,'a hit seen as it happens was traced in a pose of its own')
 check(o.at and o.at[1]==1 and o.at[3]==-2 and o.at[6]==1 and o.at[8]==12,'the natives were not told the hit on its bone')
 -- A stronger hit makes a wider hole, up to a size a frame has time for; what a copy from anywhere holds goes no further.
 local function radius(damage) return D.Options(ent,{bone=1,pos=Vector(),dir=Vector(1,0,0),damage=damage,kind=0,seed=1}).radius end
 check(radius(5)==.5 and radius(80)==2 and near(radius(180),3) and near(radius(1023),3) and radius(0)>=.2,'a hole\'s size does not follow the damage, or has no end')
 -- The player's own settings.
 set('mmdhl_damage_size',200) set('mmdhl_damage_through',0) set('mmdhl_damage_resolution',2048) set('mmdhl_damage_parts',1) set('mmdhl_damage_depth',40)
 o=D.Options(ent,hit)
 check(near(o.depth,40) and near(o.length,64),'the shot is traced less far than it may cut')
 set('mmdhl_damage_depth',1)
 check(near(D.Options(ent,hit).depth,1) and near(D.Options(ent,hit).length,32) and near(D.Options(ent,{bone=1,pos=Vector(),dir=Vector(1,0,0),damage=20,kind=D.KIND_BLAST,seed=1}).length,88),'a shallow cut shortens the shot')
 check(near(o.radius,2) and o.firstPartOnly==true and o.maskSize==2048 and o.tearable=='every' and near(radius(1023),6),'the settings do not reach the options')
 set('mmdhl_damage_parts',2)
 check(D.Options(ent,hit).tearable==nil,'a character without its own choice does not keep the default rule')
 files['mmd_hotloader/damage_parts/'..string.rep('b',64)..'.json']=util.TableToJSON({3,5})
 local own=D.Options(entity({instance=8,asset=string.rep('b',64)}),hit)
 check(own.tearable=='listed' and own.parts[1]==3 and own.parts[2]==5,'a character\'s own parts are not used')
 for name,value in pairs({mmdhl_damage_size=100,mmdhl_damage_through=1,mmdhl_damage_depth=12,mmdhl_damage_resolution=0,mmdhl_damage_parts=0}) do set(name,value) end
 -- The hole limit: past it, the newest three quarters stay, named by the natives' numbers.
 set('mmdhl_damage_holes',8)
 for i=2,8 do D.Apply(ent,{bone=0,pos=Vector(0,0,i),dir=Vector(1,0,0),damage=20,kind=0,seed=i}) end
 check(D.Holes(ent)==8 and calls[#calls].kind=='hit','the limit acted too early')
 D.Apply(ent,{bone=0,pos=Vector(0,0,9),dir=Vector(1,0,0),damage=20,kind=0,seed=9})
 c=calls[#calls]
 check(c.kind=='rebuild' and #c.shots==6 and D.Holes(ent)==6,'past the limit the newest six were not painted again: '..tostring(c.kind)..' '..tostring(c.shots and #c.shots))
 check(c.shots[6]==shots and c.shots[1]==shots-5,'the rebuild did not keep the newest holes in order')
 -- A hit that painted nothing (skin, or cloth that may not tear) is no hole: not kept, not counted, nothing to clear.
 paints=false
 check(D.Apply(ent,{bone=0,pos=Vector(0,0,10),dir=Vector(1,0,0),damage=20,kind=0,seed=10}) and calls[#calls].kind=='hit' and D.Holes(ent)==6,'a hit that painted nothing was kept as a hole')
 local bare=entity({instance=10,asset=string.rep('c',64)})
 D.Apply(bare,hit)
 check(D.Holes(bare)==0 and not D.HasHoles(bare),'a character whose hits painted nothing offers to clear holes')
 paints=true
 -- A character still loading: the hit is left to its log, which is asked for once it has an instance.
 local loading=entity({instance=0,index=4,asset=asset})
 ents.GetAll=function() return {ent,loading} end
 local before=#calls
 D.Apply(loading,hit)
 check(#calls==before,'a hit on a loading character was painted')
 local function asked(e) for _,m in ipairs(sent) do if m.server and m.name=='MMDHL.DamageLog' and m.values[2]==e then return true end end return false end
 timers['MMDHL.Damage']()
 check(asked(ent) and not asked(loading),'the log of a character still loading was asked for')
 loading.instance=9
 timers['MMDHL.Damage']()
 check(asked(loading),'the log was not asked for once the character loaded')
 -- Its model's chunk index is asked for once an instance, and nothing is kept of one that is gone.
 local function prepared(i) local n=0 for _,c in ipairs(calls) do if c.kind=='prepare' and c.instance==i then n=n+1 end end return n end
 timers['MMDHL.Damage']() check(prepared(9)==1,'a chunk index was not asked for once')
 loading.instance=0 timers['MMDHL.Damage']() loading.instance=9 timers['MMDHL.Damage']() check(prepared(9)==2,'something was kept of an instance that was gone')
 -- Clears: the server's message clears one character; with every hit up to a serial, all of them.
 deliver('MMDHL.DamageClear',{{false,'bool'},ent})
 check(calls[#calls].kind=='clear' and calls[#calls].instance==7 and D.Holes(ent)==0,'the server\'s clear did not clear the character')
 before=#calls deliver('MMDHL.DamageClear',{{false,'bool'},NULL}) check(#calls==before,'a clear of a character this game does not have cleared others')
 -- The menu's clear: the server is asked, but not about a corpse only this game has, which is cleared here.
 local menu=props.mmdhl_damage_clear
 function menu:MsgStart() net.Start('properties') end function menu:MsgEnd() net.SendToServer() end
 local lone=entity({instance=12,index=-1,asset=ent.asset})
 D.Apply(ent,hit) D.Apply(lone,hit)
 sent={} menu:Action(ent)
 check(#sent==1 and sent[1].values[1]==ent and D.Holes(ent)==1,'the menu did not ask the server')
 sent={} menu:Action(lone)
 check(#sent==0 and D.Holes(lone)==0 and D.Holes(ent)==1,'a corpse only this game has was not cleared here')
 -- Clear all holes, from the settings or the console: at once here, and the server is asked how far the hits go.
 D.Apply(lone,hit) sent={} concommand.list.mmdhl_damage_clear()
 check(D.Holes(ent)==0 and D.Holes(lone)==0 and #sent==1 and sent[1].server and sent[1].name=='MMDHL.DamageClear','clearing everything cleared nothing, or did not ask the server')
 -- Without RTX Remix's masks, nothing is painted.
 available=false before=#calls
 check(D.Apply(ent,hit)==nil and #calls==before,'a hit was painted without the runtime\'s masks')
 -- A message from the server is painted.
 available=true before=#calls
 deliver('MMDHL.Damage',{ent,{1,8},Vector(0,-2,0),Vector(0,1,0),{20,10},{0,2},{5,16},{6,32}})
 check(#calls==before+1 and calls[#calls].kind=='hit' and calls[#calls].options.seed==5,'the server\'s message was not painted')
 -- One the runtime had no room for is not had: a log brings it again.
 local whole=mmdhl.native.DamageHit
 mmdhl.native.DamageHit=function(...) return util.TableToJSON({hit=true,painted={},error='the runtime refused a mask'}) end
 local full={bone=1,pos=Vector(),dir=Vector(1,0,0),damage=20,kind=0,seed=5,serial=900}
 D.Apply(ent,full) check(not D.Seen(7,900),'a hit whose mask was refused counts as painted')
 mmdhl.native.DamageHit=whole
 D.Apply(ent,full) check(D.Seen(7,900),'a painted hit does not count as had')
end
if scenario=='log' then
 local D=load(true)
 switch(true)
 local npc=entity({kind='npc',class='npc_citizen',asset=asset})
 check(netNames['MMDHL.DamageLog'],'the log message is not registered')
 -- Each hit sent is kept: the last 64, oldest first, each with its seed and serial.
 for i=1,70 do D.Send(npc,{bone=1,pos=Vector(i,0,0),dir=Vector(1,0,0)},20,D.KIND_BULLET,Vector()) end
 local log=D.Log(npc)
 check(log and #log.hits==64 and log.hits[1].pos.x==7 and log.hits[64].pos.x==70,'the log does not keep the last 64 hits in order')
 check(log.hits[64].serial==70 and log.hits[64].seed==70 and log.hits[63].serial==69,'the serials are not the server\'s count')
 check(sent[#sent].values[7][1]==70 and sent[#sent].values[8][1]==70,'the message does not carry the seed and the serial')
 -- A player's game asks, saying which log it has of the character and up to which serial: the log goes to that player alone,
 -- in order. The game says when it has arrived.
 local function ask(ply,e,id,upto) deliver('MMDHL.DamageLog',{{false,'bool'},e,{id or 0,32},{upto or 0,32}},ply) end
 local function arrived(ply) deliver('MMDHL.DamageLog',{{true,'bool'}},ply) end
 local function received(m) reading={} for i=2,#m.values do reading[i-1]=m.values[i] end local got=D.ReadLog() check(#reading==0,'the log was not read to its end') return got end
 local function answer(e,id,upto) local ply=entity({kind='player'}) sent={} ask(ply,e,id,upto) check(#sent<2,'one log came twice') return sent[1] and received(sent[1]) end
 local ply=entity({kind='player'})
 sent={} ask(ply,npc)
 check(#sent==1 and sent[1].to==ply and sent[1].values[1]==npc,'the log did not go to the player who asked')
 local got=received(sent[1])
 check(#got.hits==64 and got.all and got.upto==70 and got.id==log.id and got.hits[1].bone==1 and got.hits[1].pos.x==7 and got.hits[64].serial==70 and got.hits[64].pose==nil,'the log\'s hits did not arrive in order')
 -- A game that has it is sent only what came since, and nothing when nothing did; one that has another log, all of it.
 check(answer(npc,log.id,70)==nil,'a log a game has was sent again')
 D.Send(npc,{bone=1,pos=Vector(71,0,0),dir=Vector(1,0,0)},20,D.KIND_BULLET,Vector())
 got=answer(npc,log.id,69)
 check(got and not got.all and #got.hits==2 and got.hits[1].serial==70 and got.upto==71,'a game was not sent what came since')
 got=answer(npc,log.id+1,70) check(got.all and #got.hits==64,'a game with another log was not sent all of this one')
 -- Nothing for an entity without hits, nor with the switch off.
 check(answer(entity({}))==nil,'a log went for an entity without hits')
 switch(false) check(answer(npc)==nil,'a log went with the switch off') switch(true)
 -- They go as fast as the player's connection takes them: a window of bytes at once, or one log if it is longer, then more as
 -- the game says that one arrived, whatever another player is owed. One asked for twice goes once; one gone or cleared by
 -- its turn not at all.
 local function crowd(n,hits) local list={} for i=1,n do list[i]=entity({asset=asset,index=i}) for k=1,hits or 40 do D.Send(list[i],{bone=1,pos=Vector(k,0,0),dir=Vector(1,0,0)},20,D.KIND_BULLET,Vector()) end end return list end
 local bodies,p1,p2=crowd(6),entity({kind='player'}),entity({kind='player'})
 D.LOG_WINDOW=1
 sent={}
 for _,e in ipairs(bodies) do ask(p1,e) end ask(p1,bodies[2]) ask(p2,bodies[1])
 check(#sent==2 and sent[1].to==p1 and sent[1].values[1]==bodies[1] and sent[2].to==p2,'the first log did not go at once, or more than it')
 bodies[3].valid=false D.ClearFor(bodies[4]) sent={}
 arrived(p1) check(#sent==1 and sent[1].values[1]==bodies[2],'the second log did not go when the first had arrived')
 arrived(p1) check(#sent==2 and sent[2].values[1]==bodies[5],'a character gone or cleared kept the others waiting')
 arrived(p1) check(#sent==3 and sent[3].values[1]==bodies[6],'the last log did not go')
 arrived(p1) arrived(p1) arrived(p1) check(#sent==3,'more went than was asked for')
 ask(p1,bodies[1]) ask(p1,bodies[2]) check(#sent==4,'a game that said too often that logs arrived was sent more at once')
 arrived(entity({kind='player'})) check(#sent==4,'a player who is owed nothing was sent something')
 -- A window holds several small ones.
 D.LOG_WINDOW=2048
 local small,p3=crowd(40,8),entity({kind='player'})
 sent={} for _,e in ipairs(small) do ask(p3,e) end
 local bytes=0 for _,m in ipairs(sent) do for _,v in ipairs(m.values) do bytes=bytes+(type(v)=='table' and v[2] and (v[2]=='bool' and 1 or v[2]=='data' and #v[1]*8 or v[2]) or 64)/8 end end
 check(#sent>5 and #sent<20 and bytes>=2048 and bytes<2400,'the window does not hold what it says: '..#sent..' logs, '..bytes..' bytes')
 local gone=#sent arrived(p3) check(#sent>gone and #sent<=gone+2,'one arrival made room for more than one log: '..(#sent-gone))
 for _=1,100 do arrived(p3) end check(#sent==40,'not every log went: '..#sent)
 D.LOG_WINDOW=16384
 -- At most 64 are asked for at once, then 20 a second, by each player.
 local other=entity({kind='player'})
 local function answers(list) sent={} for _,e in ipairs(list) do ask(other,e) arrived(other) end return #sent end
 local asked=clock
 check(answers(crowd(70,2))==64,'a player was answered more than 64 times at once: '..#sent)
 local more=crowd(20,2) clock=asked+.5
 check(answers(more)==10,'half a second did not let 10 more answers through: '..#sent)
 clock=clock+10
 -- The log of a character the entity no longer carries is gone; an entity without one keeps it (a player's ragdoll).
 npc.asset='' check(D.Log(npc)==log,'an entity without a character lost its log')
 npc.asset=string.rep('b',64)
 check(D.Log(npc)==nil,'a log outlived the character that took its hits')
 npc.asset=asset
 -- The pose a hit was made in: which way was up for the root, then each other bone's index, place (32 a unit) and turn
 -- (65536 a full one) beside the root.
 npc.pos=Vector(0,0,-40)
 local function strike(e,bone,y) D.Send(e,D.Message(e,bone,Vector(20,y or 1,0),Vector(0,1,0)),10,D.KIND_BULLET,Vector()) local h=D.Log(e).hits return h[#h] end
 local function same(p,q) if type(p)~='table' or type(q)~='table' or #p~=#q then return false end for i=1,#q do if p[i]~=q[i] then return false end end return true end
 local stands={0,0,1000, 1,320,0,0,0,16384,0, 2,640,0,0,0,32768,0, 3,960,0,0,0,49152,0}
 local h1=strike(npc,2)
 check(h1.pose and same(h1.pose,stands),'a hit\'s pose is wrong: '..table.concat(h1.pose or {},','))
 -- A body is read once a tick; one that has not moved, or only sways, shares its last hit's pose; one that moved does not.
 npc.lift=30
 check(strike(npc,2).pose==h1.pose,'a body was read twice in one tick')
 tick=tick+1 npc.lift=.4
 check(strike(npc,2).pose==h1.pose,'a swaying body did not share its pose')
 tick=tick+1 npc.lift=30
 local h2=strike(npc,2)
 check(h2.pose~=h1.pose and h2.pose[21]==960 and #h2.pose==24,'a body that moved kept its old pose')
 tick=tick+1
 check(strike(npc,3).pose==h2.pose,'a body at rest again did not share its pose')
 check(D.SamePose({0,0,1000,1,0,0,0,0,65500,0},{0,0,1000,1,0,0,0,0,100,0}) and not D.SamePose({0,0,1000,1,0,0,0,0,65000,0},{0,0,1000,1,0,0,0,0,800,0}),'turns either side of zero are compared wrongly')
 -- A bone the server has not set up reads as the entity: it is in no pose, no hit is put on it, and a hit on one has none.
 local lame=entity({kind='npc',class='npc_citizen',asset=asset,pos=Vector(28,0,0),unset=3})
 check(#D.Bones(lame)==3 and D.NearestBone(lame,Vector(28,0,0))==2,'a bone the server has not set up was taken for one')
 tick=tick+1
 check(#strike(lame,2).pose==17 and D.Message(lame,3,Vector(),Vector(1,0,0)).pose==nil,'a bone the server has not set up is in the pose')
 check(D.Pose(entity({kind='npc',class='npc_citizen'}))==nil,'a body whose root the server does not know has a pose')
 -- Numbers of every sign and size arrive as they were sent.
 local odd={-1000,999,-1, 7,-32767,32767,-1,0,65535,1, 127,0,-256,255,32768,256,65280}
 check(same(D.UnpackPose(D.PackPose(odd)),odd) and #D.PackPose(odd)==32 and D.PackPose(odd)==D.PackPose(odd),'a pose did not come through its bytes')
 local word={65535,-32767,32767,-1,0,1,256,-256, 65534,0,32767,-1,7,3,255,-32767}
 check(same(D.UnpackCloth(D.PackCloth(word)),word) and #D.PackCloth(word)==32,'a word did not come through its bytes')
 -- They arrive with the log, each once.
 got=answer(npc).hits
 local n=#got
 check(got[n].pose==got[n-1].pose and got[n-2].pose==got[n-4].pose and got[n].pose~=got[n-2].pose,'the hits\' poses were mixed up')
 check(same(got[n-4].pose,stands) and got[n].pose[21]==960,'a pose did not arrive as it was sent')
 -- However often the body moves: the log holds a pose for every hit, as far as a message has room for them.
 for i=1,64 do tick=tick+1 npc.lift=30+i*2 strike(npc,2) end
 got=answer(npc).hits
 for i=1,64 do check(got[i].pose and got[i].pose[21]==960+i*64,'a hit on a moving body came without its pose: '..i) end
 D.LOG_ROOM=10*45 got=answer(npc).hits
 check(got[64].pose and got[55].pose and not got[54].pose and not got[1].pose,'the newest poses were not the ones that had room')
 D.LOG_ROOM=49152
 npc.lift=nil tick=tick+1
 D.ClearFor(npc)
 -- A corpse takes the NPC's log, serials and all (the games that saw the hits already have them).
 for i=1,3 do tick=tick+1 npc.lift=i>1 and 30 or nil strike(npc,2,i) end
 local rag=entity({asset=asset})
 hooks.CreateEntityRagdoll['MMDHL.Damage'](npc,rag)
 local copied=D.Log(rag)
 check(copied and #copied.hits==3 and copied.hits[3].serial==D.Log(npc).hits[3].serial and copied.id~=D.Log(npc).id and D.Kind(rag)=='corpses','the corpse did not take the NPC\'s holes with their serials')
 check(copied.hits[1].pose==D.Log(npc).hits[1].pose,'the corpse did not take the poses its NPC was hit in')
 -- A corpse that took hits of its own while it stood in for the NPC keeps them beside the NPC's, in the order they came,
 -- the newest 64; a body that stands in has the NPC's holes, and the NPC has the body's when it is given back.
 local body=entity({asset=asset})
 hooks.MMDHLActiveTaken['MMDHL.Damage'](npc,body)
 check(D.Log(body) and #D.Log(body).hits==3,'a body that stands in did not take the NPC\'s holes')
 local onBody=strike(body,2)
 npc.nw_MMDHLFormerActor=body
 local had=D.Log(npc).id
 hooks.MMDHLActiveReturned['MMDHL.Damage'](npc,'steady')
 check(#D.Log(npc).hits==4 and D.Log(npc).hits[4]==onBody,'the NPC did not get the holes its body took')
 check(answer(npc,had,D.Log(npc).hits[3].serial).all,'a game that had the NPC\'s log before was not told all of it again')
 -- Its body went while it stood in (undone, cleaned up): there is nobody to take holes from, and the game answers an error
 -- to whoever asks nobody for a class. It keeps its own.
 local assetOf=mmdhl.GetAsset
 mmdhl.GetAsset=function(ent) check(ent~=nil and ent~=NULL,'the holes asked for the character of nobody') return assetOf(ent) end
 npc.nw_MMDHLFormerActor=NULL hooks.MMDHLActiveReturned['MMDHL.Damage'](npc,'its body was removed')
 npc.nw_MMDHLFormerActor=nil hooks.MMDHLActiveReturned['MMDHL.Damage'](npc,'its body was removed')
 mmdhl.GetAsset=assetOf
 check(#D.Log(npc).hits==4,'the NPC lost its holes with its body')
 local mixed=entity({asset=asset})
 local first=strike(mixed,1) strike(npc,2) local last=strike(mixed,2)
 hooks.CreateEntityRagdoll['MMDHL.Damage'](npc,mixed)
 local m=D.Log(mixed).hits
 check(#m==7 and m[5]==first and m[7]==last,'a corpse\'s own hits were lost, or are out of order: '..#m)
 D.CopyLog(npc,mixed) check(#D.Log(mixed).hits==7,'the same hits were kept twice')
 for i=1,64 do strike(mixed,1) end D.CopyLog(npc,mixed)
 check(#D.Log(mixed).hits==64 and D.Log(mixed).hits[1].serial>last.serial,'the merged log does not keep the newest 64')
 local stranger=entity({asset=string.rep('c',64)}) strike(stranger,1) D.CopyLog(npc,stranger)
 check(D.Log(stranger)==nil or #D.Log(stranger).hits==0 or D.Log(stranger).asset==asset,'another character\'s hits were mixed in')
 -- A player's ragdoll takes theirs, though the server gives it no character of its own; their next life starts without
 -- them, and the games that see it are told.
 local p=entity({kind='player',class='player',asset=asset})
 D.Send(p,{bone=0,pos=Vector(),dir=Vector(1,0,0)},10,D.KIND_BULLET,Vector())
 p.ragdoll=entity({class='hl2mp_ragdoll',asset='',index=60})
 hooks.PostPlayerDeath['MMDHL.Damage'](p)
 check(D.Log(p.ragdoll) and #D.Log(p.ragdoll).hits==1 and #answer(p.ragdoll).hits==1,'a player\'s ragdoll did not take their holes, or nobody can ask for them')
 sent={}
 hooks.PlayerSpawn['MMDHL.Damage'](p)
 check(D.Log(p)==nil and #sent==1 and sent[1].name=='MMDHL.DamageClear' and sent[1].values[2]==p and D.Log(p.ragdoll),'a player\'s next life kept their holes, or their ragdoll lost them')
 sent={} hooks.PlayerSpawn['MMDHL.Damage'](p)
 check(#sent==0,'a life without holes sent a clear')
 -- Copied (duplicator, saves): the hits as plain numbers.
 check(rag.PreEntityCopy,'a corpse with holes does not store them when copied')
 rag:PreEntityCopy()
 local mod=rag.EntityMods and rag.EntityMods.MMDHLDamage
 -- Bone 2 sits at (20,0,0) turned 180 degrees: the point (20,1,0) is (0,-1,0) there.
 check(mod and mod.version==2 and mod.asset==asset and #mod.hits==3 and mod.hits[1][1]==2 and near(mod.hits[1][3],-1) and mod.hits[3][10]==copied.hits[3].seed,'the copy does not hold the hits as numbers')
 check(#mod.poses==2 and mod.hits[1][11]==2 and mod.hits[2][11]==1 and mod.hits[3][11]==1 and same(mod.poses[2],stands),'the copy does not hold each pose once')
 -- Pasted: the same holes, new serials, the seeds kept; the paste stores them again when copied.
 local paste=entity({asset=asset})
 duplicator.mods.MMDHLDamage(nil,paste,mod)
 local pasted=D.Log(paste)
 check(pasted and #pasted.hits==3 and pasted.hits[3].seed==copied.hits[3].seed and pasted.hits[3].serial~=copied.hits[3].serial,'a paste did not keep the holes with new serials')
 check(near(pasted.hits[2].pos.y,-2) and near(pasted.hits[2].dir.y,-1),'a paste moved the holes')
 check(same(pasted.hits[1].pose,stands) and pasted.hits[2].pose==pasted.hits[3].pose and pasted.hits[1].pose~=mod.poses[2],'a paste did not keep the poses')
 check(paste.PreEntityCopy,'a pasted entity does not store its holes when copied again')
 -- An NPC of a save or a dupe gets the fields the copied one had but the add-on's own (persistence.lua takes those out of a
 -- copy), with the functions among them in the same session: it stores its own holes when it is copied again, once, and
 -- what another add-on stores too.
 local stored,storing=0,D.StoreLog function D.StoreLog(e) stored=stored+1 return storing(e) end
 local function stores(e) stored=0 e.EntityMods=nil e:PreEntityCopy() return stored==1 and e.EntityMods and e.EntityMods.MMDHLDamage and #e.EntityMods.MMDHLDamage.hits or -stored end
 local fields={} for k,v in pairs(rag) do if not (type(k)=='string' and k:sub(1,5)=='MMDHL') then fields[k]=v end end
 local plainFields={} for k,v in pairs(fields) do if type(v)~='function' then plainFields[k]=v end end
 for what,given in pairs({['with its functions']=fields,['as JSON has them']=plainFields}) do
  local loaded=entity({kind='npc',class='npc_citizen'}) for k,v in pairs(given) do loaded[k]=v end
  loaded.kind,loaded.class='npc','npc_citizen'
  duplicator.mods.MMDHLDamage(nil,loaded,mod) strike(loaded,1)
  check(stores(loaded)==4,'an NPC that got the fields of another '..what..' does not store its own holes: '..stores(loaded))
 end
 local calls=0
 local theirs=entity({asset=asset,PreEntityCopy=function() calls=calls+1 end}) strike(theirs,1) D.ClearFor(theirs) strike(theirs,1) strike(theirs,1)
 check(stores(theirs)==2 and calls==1,'another add-on\'s copy hook is not run once, or an entity stores its holes twice: '..calls)
 -- The word on a hole, from the host's game: a serial, then rows of eight numbers: the shot, its cut, the bones. No one
 -- else's word is taken, nor a second one, nor one for a hit no log holds, nor one without the shot and its cut.
 local function tell(by,serial,list) deliver('MMDHL.DamageCloth',{{serial,32},{#list/8,7},#list>0 and {D.PackCloth(list),'data'} or nil},by) end
 local shot={65535,-5120,64,32767,0,0,-23170,23170, 65534,900,1000,-1,77,1,0,0}
 local function word(...) local w={} for _,v in ipairs(shot) do w[#w+1]=v end for _,v in ipairs({...}) do w[#w+1]=v end return w end
 local bones=word(301,0,-1,2,0,0,0,32767)
 local host=entity({kind='player',host=true})
 clock=clock+10 tick=tick+1
 local hc=strike(npc,2)
 tell(ply,hc.serial,bones) check(hc.cloth==nil,'another player\'s word on the cloth was taken')
 tell(host,hc.serial+1,bones) check(hc.cloth==nil,'a cloth was given to another hit')
 tell(host,hc.serial,word(300,-5120,64,-32768,0,0,0,32767)) check(hc.cloth==nil,'a cloth out of range was taken')
 tell(host,hc.serial,{}) check(hc.cloth==nil,'an empty word was taken for one')
 tell(host,hc.serial,{301,0,-1,2,0,0,0,32767, 302,0,-1,2,0,0,0,32767}) check(hc.cloth==nil,'bones without a shot were taken')
 -- The corpse holds the same hit: told after the NPC is gone, the corpse has it.
 local late=entity({asset=asset})
 hooks.CreateEntityRagdoll['MMDHL.Damage'](npc,late)
 tell(host,hc.serial,bones) check(hc.cloth and same(hc.cloth,bones),'the host\'s word on the cloth was not taken')
 local lh=D.Log(late).hits check(lh[#lh].cloth==hc.cloth,'the corpse\'s hit did not get its cloth')
 tell(host,hc.serial,shot) check(#hc.cloth==24,'a second word replaced the first')
 -- A shot that cut nothing is not one nobody spoke of, on the wire and in a copy; the bones arrive as they were.
 tick=tick+1 local bare=strike(npc,2) tell(host,bare.serial,shot) tick=tick+1 strike(npc,2)
 got=answer(npc).hits n=#got
 check(same(got[n-2].cloth or {},bones) and same(got[n-1].cloth or {},shot) and got[n].cloth==nil,'the cloth did not arrive as it was told')
 npc.EntityMods=nil npc:PreEntityCopy() mod=npc.EntityMods.MMDHLDamage
 local back=D.CleanLog(mod).hits n=#back
 check(same(back[n-2].cloth or {},bones) and same(back[n-1].cloth or {},shot) and back[n].cloth==nil,'a copy did not keep the cloth')
 local spoilt=D.CleanLog({version=2,asset=asset,hits={{1,0,0,0,1,0,0,10,0,1,0,{1,2,3}}}})
 check(spoilt and #spoilt.hits==1 and spoilt.hits[1].cloth==nil,'a bad cloth in a copy was taken, or its hit lost')
 -- A word that names every bone under its hole finds it without the pose, which stays behind; one that does not keeps it.
 -- However long the log, each hit goes with the one or the other.
 local all,some=word(301,0,-1,2,0,0,0,32767),word(301,0,-1,2,0,0,0,32767) all[14]=3
 check(D.SaysAll(all) and not D.SaysAll(some) and not D.SaysAll(nil),'whether a word names every bone is misread')
 D.ClearFor(npc)
 for i=1,64 do tick=tick+1 npc.lift=30+i*2 tell(host,strike(npc,2).serial,i%2==0 and all or some) end
 got=answer(npc).hits
 for i=1,64 do check(got[i].cloth and (got[i].pose~=nil)==(i%2==1),'a hit went without what finds its hole, or with more than it needs: '..i) end
 npc.EntityMods=nil npc:PreEntityCopy() back=D.CleanLog(npc.EntityMods.MMDHLDamage).hits
 for i=1,64 do check(back[i].cloth and (back[i].pose~=nil)==(i%2==1) and (i%2==0 or back[i].pose[21]==960+i*64),'a copy lost what finds a hole: '..i) end
 -- Words come before poses, the newest hits' first, as far as there is room.
 local much=word() for i=1,46 do for k=1,8 do much[#much+1]=k==1 and i or 100 end end much[14]=3
 D.ClearFor(npc) for i=1,40 do tick=tick+1 npc.lift=30+i*2 tell(host,strike(npc,2).serial,much) end
 D.LOG_ROOM=32*768+45*3 got=answer(npc).hits
 check(got[9].cloth and #got[9].cloth==384 and not got[8].cloth and not got[9].pose and got[8].pose and got[6].pose and not got[5].pose,'not the newest hits\' words went out, or the poses of others did not take the room left')
 D.LOG_ROOM=49152
 -- The longest log there can be stays within a message.
 local giant=entity({kind='npc',class='npc_citizen',asset=asset}) function giant:GetBoneCount() return 128 end
 function giant:GetBonePosition(i) return Vector(i*3+1,0,(self.lift or 0)*i*.1),Angle(0,i,0) end
 local most=word() for i=1,124 do for k=1,8 do most[#most+1]=k==1 and i or 100 end end
 for i=1,64 do tick=tick+1 giant.lift=i strike(giant,2) end
 local function size() for i=1,8 do tell(host,D.Log(giant).hits[56+i].serial,most) end local reader=entity({kind='player'}) sent={} ask(reader,giant) local bits=0 for _,v in ipairs(sent[1].values) do bits=bits+(type(v)=='table' and v[2] and (v[2]=='bool' and 1 or v[2]=='data' and #v[1]*8 or v[2]) or 96) end return bits/8,received(sent[1]).hits end
 local length,long=size()
 check(length>40000 and length<60000 and long[64].cloth and long[64].pose,'the longest log takes '..length..' bytes')
 -- A big hole's word has up to 126 rows, 124 of them bones: all of them arrive, and one more is refused.
 check(same(long[64].cloth,most),'a big hole\'s bones did not all arrive')
 for k=1,8 do most[#most+1]=k==1 and 127 or 100 end
 check(D.CleanCloth(most)==nil,'127 rows were taken')
 -- What a dupe file may hold is checked.
 local bad={version=1,asset=asset,hits={{999,0,0,0,1,0,0,10,0,1},{1,0/0,0,0,1,0,0,10,0,1},{1,0,0,0,0,0,0,10,0,1},{1,0,0,0,1,0,0,10,7,1},{1,0,0,0,1,0,0,10.5,0,1},'x'}}
 check(D.CleanLog(bad)==nil,'a dupe of bad hits gave a log')
 check(D.CleanLog({version=3,asset=asset,hits={{1,0,0,0,1,0,0,10,0,1}}})==nil and D.CleanLog({version=1,asset='x',hits={{1,0,0,0,1,0,0,10,0,1}}})==nil,'a dupe of another version or with no asset gave a log')
 local good={1,0,0,0,1,0,0,10,0,1,1}
 local function poseOf(p) local log=D.CleanLog({version=2,asset=asset,hits={good},poses={p}}) return log and #log.hits==1 and log.hits[1].pose end
 check(same(poseOf(stands),stands),'a dupe\'s pose was refused')
 for why,p in pairs({['bones out of order']={0,0,1000,2,0,0,0,0,0,0,1,0,0,0,0,0,0},['half a bone']={0,0,1000,1,0,0},['a place out of reach']={0,0,1000,1,40000,0,0,0,0,0},
  ['a turn below zero']={0,0,1000,1,0,0,0,-1,0,0},['a fraction']={0,0,1000,1,.5,0,0,0,0,0},['the root as a bone']={0,0,1000,0,0,0,0,0,0,0},['no list']='x',['an up of 2']={0,0,2000}}) do
  check(poseOf(p)==nil,'a dupe\'s pose was taken: '..why)
 end
 local early=D.CleanLog({version=1,asset=asset,hits={{1,0,0,0,1,0,0,10,0,1}},poses={stands}})
 check(early and early.hits[1].pose==nil,'a copy of version 1 was not read as one without poses')
 local many={version=1,asset=asset,hits={}}
 for i=1,100 do many.hits[i]={1,i,0,0,1,0,0,10,0,i} end
 local keeps=D.CleanLog(many)
 check(keeps and #keeps.hits==64 and keeps.hits[1].seed==37 and keeps.hits[64].seed==100,'a dupe of 100 hits did not keep the last 64')
 -- The clear empties the log, and the next copy holds no holes.
 D.ClearFor(paste)
 check(D.Log(paste)==nil,'the clear left the log')
 paste:PreEntityCopy()
 check((paste.EntityMods or {}).MMDHLDamage==nil,'a cleared character\'s copy still holds holes')
end

if scenario=='replay' then
 local calls,shots,under={},0,nil
 me=entity({kind='player',host=false})
 mmdhl.native={DamageAvailable=function() return true end,
  DamageHit=function(instance,origin,dir,json,pose) shots=shots+1 calls[#calls+1]={kind='hit',instance=instance,options=util.JSONToTable(json),pose=pose} return util.TableToJSON({hit=true,painted={{part=1,texels=12}},shot=shots,cloth=under}) end,
  DamageRebuild=function() return util.TableToJSON({}) end,DamageCollect=function() return 0 end,
  DamageClear=function(instance) calls[#calls+1]={kind='clear',instance=instance} return true end,
  DamagePrepare=function() return true end}
 local D=load(false)
 local ent=entity({instance=7,index=5,asset=asset})
 local clientOnly=entity({instance=8,index=-1,asset=asset})
 local everyone={ent,clientOnly}
 ents={GetAll=function() return everyone end}
 switch(true)
 local function asks() local list={} for _,m in ipairs(sent) do if m.server and m.name=='MMDHL.DamageLog' and m.values[1][1]==false then list[#list+1]=m end end return list end
 local function watch() timers['MMDHL.Damage']() end
 -- A character this game got an instance for: its log asked for once; a client-only entity (a corpse) never.
 watch()
 check(#asks()==1 and asks()[1].values[2]==ent and asks()[1].values[3][1]==0 and asks()[1].values[4][1]==0,'the log was not asked for once for the new instance')
 watch()
 check(#asks()==1,'the log was asked for again for the same instance')
 -- Back in sight, or a new instance: asked for again.
 hooks.NotifyShouldTransmit['MMDHL.Damage'](ent,false) watch() check(#asks()==1,'a character going out of sight was asked for')
 hooks.NotifyShouldTransmit['MMDHL.Damage'](ent,true)
 watch()
 check(#asks()==2,'a character back in sight was not asked for again')
 ent.instance=17 watch() ent.instance=7
 check(#asks()==3,'a new instance was not asked for')
 watch()
 -- A step of the queue, each in a frame of its own.
 local function step() frame=frame+1 hooks.Think['MMDHL.DamageReplay']() end
 local function finish() while hooks.Think and hooks.Think['MMDHL.DamageReplay'] do step() end end
 -- A hit seen live (serial 3), then a log of serials 1-5: the four it lacks are painted, oldest first, two a frame.
 local function hit(serial) return {bone=1,pos=Vector(serial,0,0),dir=Vector(1,0,0),damage=20,kind=0,seed=serial,serial=serial} end
 D.Apply(ent,hit(3),true)
 local before=#calls
 check(D.Replay(ent,{hit(1),hit(2),hit(3),hit(4),hit(5)})==4,'the log did not queue the four hits the instance lacks')
 check(#calls==before,'the log was painted at once, not a few a frame')
 step()
 check(#calls==before+2,'a frame did not paint two of the log\'s hits: '..(#calls-before))
 step()
 check(#calls==before+4 and hooks.Think['MMDHL.DamageReplay']==nil,'the log was not painted in two frames, or its hook stayed')
 check(calls[before+1].options.seed==1 and calls[before+4].options.seed==5,'the log was not painted oldest first')
 check(D.Holes(ent)==5,'the character does not have the five holes of the log')
 check(D.Replay(ent,{hit(1),hit(2),hit(3),hit(4),hit(5)})==0,'a log the instance already has was queued again')
 -- A hit that comes live while its entry in a log waits is painted once.
 D.Replay(ent,{hit(6)})
 local live=#calls
 D.Apply(ent,hit(6),true)
 finish()
 check(#calls==live+1,'a hit painted live was painted again from the log')
 -- Many at once, an explosion's: three fit a frame (1.5 ms each of 4), the others are painted in the next ones, the
 -- characters in turn, and before what waits of a log; the one on a character that died meanwhile lands on its corpse,
 -- those of a cleared one are gone, and one still loading is left to its log.
 local function burst(e,serial) deliver('MMDHL.Damage',{e,{1,8},Vector(0,-2,0),Vector(0,1,0),{20,10},{1,2},{serial%65536,16},{serial,32}}) end
 local dying=entity({kind='npc',instance=21,index=40,asset=asset})
 local wiped=entity({instance=22,index=41,asset=asset})
 local loading=entity({instance=0,index=42,asset=asset})
 everyone={ent,clientOnly,dying,wiped,loading}
 D.Replay(ent,{hit(30)})
 frame=frame+1 live=#calls
 for i=31,36 do burst(ent,i) end burst(dying,37) burst(wiped,38) burst(loading,39)
 check(#calls==live+3 and calls[#calls].options.seed==33,'a frame painted more or fewer live hits than it has time for: '..(#calls-live))
 dying.instance=0 dying.valid=false
 local dead=entity({instance=21,index=-1,asset=asset,MMDHLFormerActor=dying})
 everyone={ent,clientOnly,dying,wiped,loading,dead}
 D.Clear(wiped) live=#calls
 -- One that comes in the next frame, before its step: behind those that wait.
 frame=frame+1 burst(ent,40)
 check(#calls==live,'a live hit was painted before those that came before it')
 step() check(#calls==live+3 and calls[live+1].options.seed==34 and calls[live+2].options.seed==37 and calls[live+2].instance==21 and calls[live+3].options.seed==35,'the characters were not painted in turn, or a hit on one that died did not land on its corpse')
 step() check(#calls==live+5 and calls[live+4].options.seed==36 and calls[live+5].options.seed==40,'the last live hits were not painted')
 finish() check(#calls==live+6 and calls[#calls].options.seed==30 and D.Holes(wiped)==0,'the log did not wait for the live hits, or a cleared character\'s were painted')
 -- Automatic fire at a crowd faster than it can be painted: no character waits for more hits than it may have holes, the
 -- newest. When they are gone, theirs go with one look for each, within the frame's time.
 set('mmdhl_damage_holes',8)
 everyone={}
 for i=1,10 do everyone[i]=entity({instance=100+i,index=200+i,asset=asset}) end
 frame=frame+1 live=#calls
 for i=1,100 do for k,e in ipairs(everyone) do burst(e,1000+i*10+k) end end
 check(#calls==live+3,'a crowd\'s hits were not kept for later frames')
 finish()
 check(#calls==live+3+80,'a character waited for more hits than it may have holes: '..(#calls-live))
 for k=1,10 do check(D.Seen(100+k,2000+k) and D.Seen(100+k,1930+k) and not D.Seen(100+k,1920+k),'a character waited for its older hits, not its newest') end
 for i=1,20 do for k,e in ipairs(everyone) do burst(e,3000+i*10+k) end end
 live=#calls
 for _,e in ipairs(everyone) do e.instance=0 end
 local looks,whole=0,0 mmdhl.Entities=function() looks=looks+1 return everyone end ents.GetAll=function() whole=whole+1 return everyone end
 finish() check(#calls==live and looks==10 and whole==0,'hits on characters that are gone were looked for one by one, or among every entity: '..looks)
 mmdhl.Entities=function() return ents.GetAll() end ents.GetAll=function() return everyone end
 set('mmdhl_damage_holes',64)
 everyone={ent,clientOnly}
 frame=frame+1
 -- The server's messages: a hit with its serial, a log of three; the server is told that it came.
 burst(ent,400)
 check(D.Seen(7,400) and calls[#calls].options.seed==400,'the live message\'s seed and serial were not read')
 -- One pose for the two (bone 1 ten units along the root's x, turned a quarter), the third without.
 local pose1={0,0,1000, 1,320,0,0,0,16384,0}
 local word1={65535,1,2,3,4,5,6,7, 65534,1,2,-1,4,1,0,0}
 local function logged(e,id,upto,all,poses,hits)
  local values={e,{id,32},{upto,32},{all,'bool'},{#poses,7}}
  for _,p in ipairs(poses) do values[#values+1]={(#p-3)/7,7} values[#values+1]={D.PackPose(p),'data'} end
  values[#values+1]={#hits,7}
  for _,h in ipairs(hits) do
   for _,v in ipairs({{h.bone or 1,8},h.pos or Vector(2,0,0),h.dir or Vector(1,0,0),{20,10},{h.kind or 0,2},{h.serial%65536,16},{h.serial,32},{h.at or 0,7},{h.cloth and #h.cloth/8 or 0,7}}) do values[#values+1]=v end
   if h.cloth then values[#values+1]={D.PackCloth(h.cloth),'data'} end
  end
  sent={} deliver('MMDHL.DamageLog',values)
  check(#reading==0 and #sent==1 and sent[1].server and sent[1].values[1][1]==true,'a log was not read to its end, or the server not told that it came')
 end
 logged(ent,70,503,true,{pose1},{{serial=501,pos=Vector(1,2,3),at=1,cloth=word1},{serial=502,kind=1,at=1},{serial=503}})
 finish()
 check(D.Seen(7,501) and D.Seen(7,502) and D.Seen(7,503),'the log message was not painted')
 local c1,c2,c3=calls[#calls-2],calls[#calls-1],calls[#calls]
 local pose=util.JSONToTable(c1.pose or '')
 check(pose and near(pose.up[3],1) and #pose.bones==1,'a log\'s hit was not traced in its pose')
 local want={1, 0,-1,0,10, 1,0,0,0, 0,0,1,0}
 for i=1,13 do check(near(pose.bones[1][i],want[i]),'the pose\'s matrix is wrong at '..i) end
 local at=c1.options.at
 check(at and at[1]==1 and at[2]==1 and at[3]==2 and at[4]==3 and at[5]==1 and at[8]==12 and c2.options.at[8]==40,'the hit on the pose\'s bone is wrong')
 check(c2.pose==c1.pose,'the pose was written twice')
 check(c3.pose==nil and c3.options.at[2]==2,'a hit without a pose got one')
 check(c1.options.cloth and #c1.options.cloth==16 and c1.options.cloth[8]==7 and c1.options.cloth[9]==65534 and c2.options.cloth==nil,'a log\'s cloth did not reach the natives')
 -- A word without a pose goes to them as it is: they find the hole by it alone.
 logged(ent,70,504,false,{},{{serial=504,cloth=word1}}) finish()
 check(calls[#calls].pose==nil and calls[#calls].options.cloth and #calls[#calls].options.cloth==16,'an older hit\'s word did not reach the natives without its pose')
 -- The character goes out of sight and comes back with a new instance: what this game was told of its log is painted again,
 -- and the server is asked only for what came since.
 ent.instance=18 sent={} before=#calls
 watch()
 check(#asks()==1 and asks()[1].values[3][1]==70 and asks()[1].values[4][1]==504,'the server was asked for a log this game has')
 finish() check(#calls==before+4 and calls[before+1].options.seed==501 and calls[before+1].pose==c1.pose and calls[#calls].options.seed==504,'the log this game has was not painted again: '..(#calls-before))
 logged(ent,70,506,false,{},{{serial=506}}) finish() check(calls[#calls].options.seed==506,'what came since was not painted')
 -- Another log (its past changed) takes the place of the one it had; another character in the entity has neither.
 logged(ent,71,507,true,{},{{serial=501},{serial=507}}) finish()
 ent.instance=19 before=#calls watch() finish()
 check(#calls==before+2 and asks()[#asks()].values[3][1]==71,'the log this game had was not replaced')
 ent.asset=string.rep('b',64) ent.instance=20 before=#calls sent={} watch() finish()
 check(#calls==before and asks()[1].values[3][1]==0,'another character got the holes of the one before')
 ent.asset=asset ent.instance=7 watch()
 -- A hit painted as it happens: this game keeps how the cloth hung for its own repaints; only a host tells the server.
 local function told() local t={} for _,m in ipairs(sent) do if m.name=='MMDHL.DamageCloth' then t[#t+1]=m end end return t end
 local function word(first) return {65535,first,2,3,0,0,0,32767, 65534,1,2,-1,4,1,0,0} end
 local function live(serial) frame=frame+1 burst(ent,serial) finish() end
 local function again(serial,cloth)
  local h=hit(serial) h.pose={0,0,1000} h.cloth=cloth
  set('mmdhl_damage_show',0) set('mmdhl_damage_show',1) -- nothing seen any more: painted again
  D.Apply(ent,h) return calls[#calls].options.cloth
 end
 sent={} under=word(7)
 live(600)
 check(#told()==0,'a player who is not the host told the server')
 local mine=again(600)
 check(mine and mine[2]==7 and mine[8]==32767,'a game forgot how the cloth it painted hung')
 check(again(600,word(9))[2]==7,'the log\'s cloth came before what this game saw')
 check(again(601)==nil and again(601,word(9))[2]==9,'a hit this game never saw did not take the log\'s cloth alone')
 me.host=true under=word(5)
 sent={} live(602)
 local t=told()
 check(#t==1 and t[1].server and t[1].values[1][1]==602 and t[1].values[2][1]==2 and D.UnpackCloth(t[1].values[3][1])[2]==5,'the host did not tell its server what it saw')
 -- Natives that could not put their word in numbers give an empty one: it is none, here and for the server.
 under={} sent={} live(604)
 check(#told()==0 and again(604,word(9))[2]==9,'an empty word was kept')
 -- Painted from a log without its pose, on the body as it is now: that is not how the cloth hung then.
 under=word(8) sent={}
 D.Apply(ent,hit(603))
 check(#told()==0 and again(603)==nil,'a repaint was taken for how the cloth hung')
 under=nil me.host=false
 -- A log longer than the holes per character: its newest only.
 set('mmdhl_damage_holes',8)
 local other=entity({instance=9,index=6,asset=asset}) everyone={ent,clientOnly,other}
 local long={} for i=1,20 do long[i]=hit(100+i) end
 check(D.Replay(other,long)==8,'a log longer than the holes per character was not cut to its newest')
 finish()
 check(calls[#calls].options.seed==120 and D.Seen(9,113) and not D.Seen(9,112),'the newest eight were not the ones painted')
 set('mmdhl_damage_holes',64)
 -- A clear drops the character's hits still queued.
 D.Replay(other,{hit(200),hit(201),hit(202)})
 D.Clear(other)
 before=#calls
 finish()
 check(#calls==before,'a cleared character\'s queued hits were painted')
 -- An NPC that gave its instance to its corpse: the hit lands on the corpse (a client-side one, or the server's).
 local npc=entity({kind='npc',instance=0,index=10,asset=asset,MMDHLTransferredGeneration='k'})
 local corpse=entity({instance=11,index=-1,asset=asset,MMDHLFormerActor=npc})
 everyone={ent,npc,corpse}
 D.Apply(npc,hit(300))
 check(calls[#calls].kind=='hit' and calls[#calls].instance==11,'a hit on an NPC that gave its instance to its corpse did not land on it')
 local npc2=entity({kind='npc',instance=0,index=12,asset=asset,MMDHLTransferredGeneration='k'})
 local corpse2=entity({instance=13,index=14,asset=asset,nw_MMDHLFormerActor=npc2})
 everyone={ent,npc2,corpse2}
 D.Apply(npc2,hit(301))
 check(calls[#calls].instance==13,'a hit on an NPC whose corpse the server keeps did not land on it')
 -- The holes follow the instance to the corpse, and go when nothing draws it.
 local had=D.Holes(ent)
 ent.instance=0
 local took=entity({instance=7,index=-1,asset=asset})
 everyone={ent,took}
 watch()
 check(had>0 and D.Holes(took)==had,'the holes did not follow the instance to the corpse: '..D.Holes(took))
 took.valid=false
 watch()
 local anew=entity({instance=7,index=30,asset=asset})
 everyone={anew}
 check(D.Holes(anew)==0 and not D.Seen(7,3),'the holes of an instance nothing draws were kept')
 -- Holes off: every character whole; on again: every character's log painted and asked for again.
 watch() logged(anew,80,701,true,{},{{serial=701}}) finish()
 before=#calls
 set('mmdhl_damage_show',0)
 local cleared=false for i=before+1,#calls do if calls[i].kind=='clear' then cleared=true end end
 check(cleared and D.Holes(anew)==0,'turning holes off did not clear the characters')
 sent={} watch() watch()
 check(#asks()==0,'a log was asked for with holes off')
 set('mmdhl_damage_show',1) before=#calls
 watch() finish()
 check(#asks()==1 and D.Holes(anew)==1 and calls[#calls].options.seed==701,'turning holes on again did not bring them back')
 -- Clear all holes: gone for good. What the server had sent up to then stays away, though its log still has it and the
 -- character comes back; what happens afterwards, or a copy pasted later, does not.
 sent={} D.ClearAll() check(D.Holes(anew)==0 and #sent==1,'a clear of all holes left some, or did not ask the server')
 deliver('MMDHL.DamageClear',{{true,'bool'},{710,32}})
 local late=entity({instance=31,index=32,asset=asset}) everyone={anew,late}
 anew.instance=33 before=#calls watch() finish() check(#calls==before,'a character that came back had its cleared holes again')
 logged(late,90,712,true,{},{{serial=709},{serial=710},{serial=711},{serial=712}}) finish()
 check(#calls==before+2 and calls[#calls].options.seed==712 and D.Holes(late)==2,'the holes of a character not seen since the clear came back, or newer ones did not')
 logged(anew,80,713,false,{},{{serial=713}}) finish() check(D.Holes(anew)==1,'a hole made after the clear was not painted')
end
-- Off and on again with characters here that have holes on the server: each one's log is asked for once more, and nothing while it is off.
if scenario=='offon' then
 mmdhl.native=setmetatable({},{__index=function(_,name) return name:sub(1,6)=='Damage' and function() return name=='DamageAvailable' or name=='DamageClear' or nil end or nil end})
 local a,b=entity({instance=5,index=9,asset=asset}),entity({instance=6,index=10,asset=asset})
 ents.GetAll=function() return {a,b} end
 me=nil local D=load(false) me=entity({kind='player'}) hooks.InitPostEntity['MMDHL.Damage']() here=true switch(true)
 local function asks() local n=0 for _,m in ipairs(sent) do if m.name=='MMDHL.DamageLog' and m.values[1][1]==false then n=n+1 end end sent={} return n end
 sent={} timers['MMDHL.Damage']() check(asks()==2,'the logs are not asked for') timers['MMDHL.Damage']() check(asks()==0,'a log is asked for twice')
 switch(false) check(asks()==0 and timers['MMDHL.Damage']==nil,'something is asked for while it goes off, or goes on')
 switch(true) timers['MMDHL.Damage']() check(asks()==2,'on again, a character that was here all the time stays whole')
 -- The last one goes while it is on: one look more, for what is known of it.
 a.valid,b.valid=false,false goes() check(timers['MMDHL.Damage']==nil,'it goes on after the last one has gone')
end
-- A player with holes dies and lives again within half a second (an instant respawn): the corpse has their native instance and keeps the
-- holes, the next life begins whole. The same after the client's look at everybody.
if scenario=='respawn' then
 for _,looked in ipairs({false,true}) do
  mmdhl.damage,hooks,timers,sent=nil,{},{},{}
  local cleared={}
  mmdhl.native=setmetatable({},{__index=function(_,name) return name:sub(1,6)=='Damage' and function(instance)
   if name=='DamageClear' then cleared[#cleared+1]=instance return true end
   if name=='DamageHit' then return util.TableToJSON({shot=frame}) end
   return name=='DamageAvailable' or nil end or nil end})
  local ply,corpse=entity({kind='player',instance=5,index=2,asset=asset}),entity({class='hl2mp_ragdoll',index=40,asset=asset})
  local everybody={ply} ents.GetAll=function() return everybody end
  me=nil local D=load(false) me=entity({kind='player',index=1}) hooks.InitPostEntity['MMDHL.Damage']() here=true vars.mmdhl_damage.value='1' D.SetActive(true) timers['MMDHL.Damage']()
  for i=1,4 do deliver('MMDHL.Damage',{ply,{1,8},Vector(),Vector(1,0,0),{20,10},{0,2},{i,16},{i,32}}) frame=frame+1 while hooks.Think and hooks.Think['MMDHL.DamageReplay'] do hooks.Think['MMDHL.DamageReplay']() frame=frame+1 end end
  check(D.Holes(ply)==4,'the player has '..D.Holes(ply)..' holes')
  ply.instance,corpse.instance=nil,5 corpse.MMDHLFormerActor=ply everybody={ply,corpse} if looked then timers['MMDHL.Damage']() end
  check(D.Holes(corpse)==4 and D.Holes(ply)==0,'the corpse has '..D.Holes(corpse)..' of them')
  ply.instance=7 deliver('MMDHL.DamageClear',{{false,'bool'},ply})
  check(D.Holes(corpse)==4,'the next life took the holes from the corpse'..(looked and ', after a look' or '')) for _,i in ipairs(cleared) do check(i~=5,'the corpse was made whole') end
 end
end
if scenario=='standalone' then
 -- The same library can be opened after disabling RTX with its last
 -- report and preset still on disk. Native capabilities select the path.
 mmdhl.Standalone=true
 root['user.conf']={time=7,text='rtx.graphicsPreset = 3'}
 files['native-loader/status.json']=util.TableToJSON({activation={outcome='active',performance_tier={tier='low'}}})
 local backend='mesh'
 mmdhl.native={DamageHit=function() end,DamageRenderer=function() return backend end,DamageAvailable=function() return true end}
 local D=load(false)
 check(D.UsingMesh() and D.Available() and D.Resolution()==1024,'vanilla inherited an RTX preset')
 set('mmdhl_damage_resolution',2048)
 check(D.Resolution()==2048,'explicit detail ignored')
 backend='remix'
 check(not D.UsingMesh() and D.Resolution()==2048,'explicit detail lost on an RTX start')
 set('mmdhl_damage_resolution',0)
 check(D.Resolution()==512,'RTX no longer uses its preset')
 backend='mesh'
 check(D.Resolution()==1024,'cached RTX detail after returning to vanilla')
 mmdhl.native.DamageRenderer=nil
 mmdhl.native.DamageAvailable=function() return false end
 check(not D.Available() and not D.Showing(),'old module offered unsupported holes')
 mmdhl.native.DamageAvailable=nil
 check(not D.Available(),'missing capability query')
end
if scenario=='resolution' then
 -- How fine holes are: the player's own choice, or, left alone, what goes with their graphics preset.
 local D
 local function start(status)
  vars.mmdhl_damage_resolution,mmdhl.damage=nil,nil files['native-loader/status.json']=status and util.TableToJSON(status) or nil
  D=load(false)
 end
 local function size(seconds) clock=clock+(seconds or 30) return D.Resolution() end
 local function saved(name,time,text) root[name]={time=time,text=text} end
 convar('nativeloader_remix_graphics_preset','',0) convar('nativeloader_remix_reapply','0',0) start()
 check(size()==1024,'nothing is known of the player\'s graphics')
 -- Remix's own files: what its menu saved wins, the last line of a file counts, and only the option itself.
 saved('rtx.conf',1,'rtx.graphicsPreset = 0\n') check(size()==2048,'Ultra in rtx.conf')
 saved('user.conf',1,'rtx.other = 1\r\nrtx.graphicsPreset = 3\r\n') check(size()==512,'Low, saved in Remix\'s menu')
 saved('user.conf',2,'rtx.graphicsPreset = 3\n rtx.graphicsPreset=2\n# rtx.graphicsPreset = 0\nrtx.graphicsPresets = 0\n') check(size()==1024,'Medium')
 saved('user.conf',3,'rtx.graphicsPreset = 1') check(size()==1024,'High')
 saved('user.conf',4,'x'..string.rep('y',2^20)..'\nrtx.graphicsPreset = 3') saved('rtx.conf',4,'') check(size()==1024,'a file without end is not read')
 -- It looks twenty seconds apart at most, and reads only what has changed.
 saved('user.conf',5,'rtx.graphicsPreset = 0') check(size()==2048,'Ultra, saved') local before=reads
 for _=1,50 do check(size()==2048,'the same as before') end check(reads==before,'read again although nothing changed')
 saved('user.conf',6,'rtx.graphicsPreset = 3') check(size(1)==2048,'looked again within a second') check(size()==512,'and then it sees it')
 -- Chosen on the tab: at once, until Remix's menu saves something else; replayed at each start: the tab's word.
 set('nativeloader_remix_graphics_preset','0') check(size(0)==2048,'chosen on the tab') check(size()==2048,'and it stays') saved('user.conf',7,'rtx.graphicsPreset = 3') check(size()==512,'saved since')
 set('nativeloader_remix_graphics_preset','') check(size(0)==512,'left to Remix again')
 set('nativeloader_remix_graphics_preset','0') start() check(size()==512,'a new map knows only what is saved') set('nativeloader_remix_reapply','1') start() check(size()==2048,'replayed at each start') set('nativeloader_remix_reapply','0')
 -- A preset that says nothing of the card: the loader's tier. One that does wins over it.
 for tier,most in pairs({low=512,medium=1024,high=1024}) do
  for _,preset in ipairs({'rtx.graphicsPreset = 4','rtx.graphicsPreset = 5','rtx.graphicsPreset = 77',''}) do root['user.conf']={time=8,text=preset} start({activation={performance_tier={tier=tier}}}) check(size()==most,tier..' with '..preset) end
  saved('user.conf',9,'rtx.graphicsPreset = 0') check(size()==2048,'Ultra on a card of the tier '..tier)
 end
 for _,odd in ipairs({{},{activation=3},{activation={performance_tier='low'}}}) do root['user.conf']=nil start(odd) check(size()==1024,'a report with something else in it') end
 -- The player's own choice, whatever the preset.
 saved('user.conf',10,'rtx.graphicsPreset = 3') for value,most in pairs({[512]=512,[1024]=1024,[2048]=2048,[700]=512,[1500]=1024}) do set('mmdhl_damage_resolution',value) check(size()==most,'chosen: '..value) end
end
print('PASS '..scenario)
