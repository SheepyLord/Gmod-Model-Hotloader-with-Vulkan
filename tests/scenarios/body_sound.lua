-- The Model Hotloader's body sounds (mmdhl/life_sound.lua) under LuaJIT, both halves with the game's API stubbed: the server in one
-- environment, a client in another, the messages of the first read by the second. One scenario per run; prints PASS <scenario>.
-- usage: luajit hotloader_body_sound_harness.lua <surfaces|contact|choose|mute|slide|steps|splash|rest|client|corpse|voices|breath|small|off> <lua/mmdhl folder>
local scenario,folder=arg[1],arg[2]
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..tostring(why),2) end end
local function same(a,b,why) check(a==b,(why or '')..' got '..tostring(a)..', wanted '..tostring(b)) end
-- Vectors, with every call into the "engine" counted.
local calls=0
local V={} V.__index=V
local function vec(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
V.__add=function(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end V.__sub=function(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end
V.__mul=function(a,b) if type(a)=='number' then a,b=b,a end return vec(a.x*b,a.y*b,a.z*b) end
function V:Dot(o) calls=calls+1 return self.x*o.x+self.y*o.y+self.z*o.z end
function V:LengthSqr() calls=calls+1 return self.x^2+self.y^2+self.z^2 end
function V:Length() return math.sqrt(self:LengthSqr()) end
function V:DistToSqr(o) return (self-o):LengthSqr() end
function V:Distance(o) return (self-o):Length() end
local clock=100
-- One wire for all messages: {name=, reliable=, to=, values...}
local wire,open,reading={},nil,nil
local function put(kind) return function(v,bits) check(open,'written outside a message') if bits then check(v==math.floor(v) and v>=0 and v<2^bits,kind..' '..tostring(v)..' in '..bits..' bits') end open.bits=open.bits+(bits or kind=='vector' and 60 or 1) open[#open+1]=v end end
local function get() local v=reading[reading.at] reading.at=reading.at+1 return v end
local net={Start=function(name,unreliable) open={name=name,unreliable=unreliable,at=1,bits=0} end,WriteUInt=put('uint'),WriteBool=put('bool'),WriteVector=put('vector'),
 SendPAS=function(at) if files_fail then files_fail=nil open=nil error('the net fails') end check(at and at.x,'no place') wire[#wire+1]=open open=nil end,SendToServer=function() open.toServer=true wire[#wire+1]=open open=nil end,Broadcast=function() wire[#wire+1]=open open=nil end,ReadUInt=get,ReadBool=get,ReadVector=get}
local receivers={[true]={},[false]={}} -- the server's, a player's game's
local function deliver() local n=#wire for i=1,n do local m=wire[i] reading=m local f=receivers[m.toServer==true][m.name] check(f,'nobody receives '..m.name) f(0,nil) check(m.at==#m+1,m.name..' was not read to its end') end for i=1,n do wire[i]=nil end return n end
local vars={}
local function convar(name,value) vars[name]={value=value,callbacks={}} end
local function set(name,value) vars[name].value=value for _,f in pairs(vars[name].callbacks) do f(name,nil,tostring(value)) end end
convar('mmdhl_life_body_sounds',1) convar('mmdhl_life_body_volume',100)
local characters,landed,exists,files={},{},true,{}
local entities={}
local function world(server)
 local env=setmetatable({},{__index=_G}) env._G=env
 env.SERVER,env.CLIENT=server,not server
 local hooks,timers,zero={},{},{}
 env.hooks,env.timers=hooks,timers
 env.hook={Add=function(e,id,f) hooks[e]=hooks[e] or {} hooks[e][id]=f end,Remove=function(e,id) if hooks[e] then hooks[e][id]=nil if next(hooks[e])==nil then hooks[e]=nil end end end}
 function env.run(e,...) for _,f in pairs(hooks[e] or {}) do local r=f(...) if r~=nil then return r end end end
 env.timer={Simple=function(_,f) zero[#zero+1]=f end,Create=function(id,every,_,f) timers[id]={every=every,f=f} end,Remove=function(id) timers[id]=nil end,Exists=function(id) return timers[id]~=nil end}
 function env.settle() local list=zero zero={} for i=1,#list do list[i]() end return #list end
 env.net=setmetatable({Receive=function(name,f) receivers[server][name]=f end},{__index=net})
 local frame=0 env.FrameNumber=function() return frame end env.nextFrame=function() frame=frame+1 end
 env.EyePos=function() return files.ear or vec() end
 env.util={AddNetworkString=function() end,NetworkStringToID=function(name) return files.stranger and 0 or 7 end,GetSurfacePropName=function(i) calls=calls+1 return files.surfaces and files.surfaces[i] or '' end,GetSurfaceData=function() return nil end,
  PointContents=function(p) calls=calls+1 return files.water and p.z<files.water and 32 or 0 end,TraceLine=function(t) calls=calls+1 if t.mask==2 then return {Hit=true,HitPos=vec(t.start.x,t.start.y,files.water)} end return files.ground and {Hit=true,SurfaceProps=files.ground,MatType=0} or {Hit=false} end,
  JSONToTable=function(s) return type(s)=='table' and s or s~='' and files.json or nil end,TableToJSON=function(t) files.json=t return 'json' end}
 env.bit=require('bit') env.CONTENTS_WATER,env.MASK_SOLID,env.MASK_WATER,env.CHAN_AUTO=32,1,2,0
 env.Vector=vec env.CurTime=function() calls=calls+1 return clock end env.RealTime=env.CurTime
 env.IsValid=function(e) return type(e)=='table' and e.valid==true end
 env.isstring=function(v) return type(v)=='string' end env.istable=function(v) return type(v)=='table' end
 env.Entity=function(i) return entities[i] or {valid=false} end
 env.math=setmetatable({Clamp=function(v,a,b) return math.min(math.max(v,a),b) end},{__index=math})
 env.file={Exists=function() return exists end,Read=function(p) return files[p] end,Write=function(p,t) files[p]=t end,Delete=function(p) files[p]=nil end,CreateDir=function() end}
 env.physenv={GetGravity=function() return vec(0,0,-600) end}
 env.player={GetHumans=function() return files.players or {{EyePos=function() return files.ear or vec() end}} end}
 env.game={SinglePlayer=function() return files.players==nil end}
 env.cvars={AddChangeCallback=function(name,f,id) if vars[name] then vars[name].callbacks[id]=f end end}
 env.include=function() end
 local defaults={mmdhl_life_body_sounds='1',mmdhl_life_body_volume='100'}
 env.mmdhl={Sounds={},life={DEFAULTS=defaults,parts={},Number=function(n) return tonumber(vars['mmdhl_life_'..n].value) end,Impact=function(e,ph,s,o) landed[#landed+1]={e,ph,s,o} end},Characters=function() return characters end,
  GetAsset=function(e) return e.asset end,GetRig=function(e) return e.rig end}
 return env
end
local function load(env)
 if env.mmdhl.Sounds then env.mmdhl.Sounds.Lies=function() return env.file.Exists() end end
 local f=assert(loadfile(folder..'/life_sound.lua')) setfenv(f,env)() return env.mmdhl.bodySound end
local SV=world(true) local B=load(SV)
-- A ragdoll of 18 bodies.
local BODY={} BODY.__index=BODY
function BODY:GetPos() calls=calls+1 return self.pos end function BODY:GetIndex() calls=calls+1 return self.index end
function BODY:IsAsleep() calls=calls+1 return self.asleep==true end function BODY:GetVelocity() calls=calls+1 return self.vel or vec() end function BODY:GetMass() calls=calls+1 return 5 end
function BODY:GetFrictionSnapshot() calls=calls+1 return self.friction or {} end function BODY:GetVelocityAtPoint() calls=calls+1 return self.vel or vec() end function BODY:IsMoveable() return false end
local function ragdoll(index)
 local e={valid=true,index=index,class='prop_ragdoll',bodies={},callbacks={}}
 for i=0,17 do e.bodies[i]=setmetatable({valid=true,index=i,pos=vec(i*8,0,10)},BODY) end
 function e:EntIndex() return index end function e:GetClass() return self.class end function e:GetPhysicsObjectCount() return 18 end function e:GetPhysicsObjectNum(i) return self.bodies[i] end
 function e:GetModel() return self.model or 'models/mmd/0123456789abcdef/somebody.mdl' end function e:GetPos() return vec(0,0,10) end function e:IsRagdoll() return true end function e:IsPlayer() return false end function e:IsNPC() return false end function e:IsNextBot() return false end function e:WorldSpaceCenter() return vec(0,0,10) end
 function e:AddCallback(name,f) check(name=='PhysicsCollide',name) self.callbacks[#self.callbacks+1]=f return #self.callbacks end
 function e:RemoveCallback(name,id) check(self.callbacks[id],'no callback '..tostring(id)) self.callbacks[id]=false end
 function e:told() local n=0 for _,f in ipairs(self.callbacks) do if f then n=n+1 end end return n end
 entities[index]=e
 return e
end
local function come(e,kind,more) local who={ent=e,kind=kind,hidden=false} for k,v in pairs(more or {}) do who[k]=v end characters[e]=who SV.run('MMDHLCharacterAppeared',e,who) return who end
local function hit(e,i,speed,o)
 o=o or {}
 local d={Speed=speed,PhysObject=e.bodies[i],HitNormal=vec(0,0,-1),OurOldVelocity=o.vel or vec(0,0,-speed),TheirOldVelocity=o.theirs or vec(),HitEntity=o.other or {valid=false},HitPos=o.pos or vec(i*8,0,0),TheirSurfaceProps=o.surface or 1}
 for _,f in ipairs(e.callbacks) do if f then f(e,d) end end
end
files.surfaces={[1]='concrete',[2]='wood',[3]='gmod_silent',[4]='carpet'}

if scenario=='surfaces' then
 local all=[[default solidmetal metal_box metal metal_bouncy slipperymetal metalgrate metalvent metalpanel dirt mud slipperyslime grass tile wood wood_lowdensity wood_box wood_crate wood_plank wood_solid wood_furniture
  wood_panel water slime quicksand wade ladder woodladder glass computer concrete rock porcelain boulder gravel brick concrete_block chainlink chain flesh bloodyflesh alienflesh armorflesh watermelon snow ice carpet plaster cardboard
  plastic_barrel plastic_box plastic item floatingstandable sand rubber rubbertire jeeptire slidingrubbertire brakingrubbertire glassbottle pottery grenade canister metal_barrel popcan paintcan paper papercup ceiling_tile weapon player foliage
  metalvehicle crowbar antlionsand gunship strider antlion combine_metal combine_glass zombieflesh cavern_rock hunter gmod_ice gmod_bouncy stone hay frictionm_25 friction_10]]
 for name in all:gmatch('%S+') do check(B.MATERIAL_AT[B.Surface(name)],name) end
 for name,want in pairs({concrete='concrete',brick='concrete',porcelain='tile',Wood_Plank='wood',metalvent='metal',chainlink='grate',plastic_barrel='plastic',ceiling_tile='drywall',zombieflesh='flesh',foliage='grass',antlionsand='sand',slime='mud',wade='water',rubbertire='soft',
  custom_rusty_metal_floor='metal',map_wet_mud_patch='mud',thin_ice='tile'}) do same(B.Surface(name),want,name) end
 same(B.Surface('zz_custom',85),'grass') same(B.Surface('zz_custom'),'concrete') same(B.Surface('gmod_silent'),nil)
elseif scenario=='contact' then
 local e=ragdoll(7) come(e,'ragdoll') same(e:told(),1,'one callback')
 calls=0 local looked=0
 local quiet=setmetatable({},{__index=function(_,k) looked=looked+1 return k=='Speed' and 40 or error('a quiet contact was asked for '..k) end})
 for i=1,100 do e.callbacks[1](e,quiet) end
 same(looked,100,'one look at a quiet contact') same(calls,0,'no engine call for a quiet contact')
 -- under ours, over the game's: only remembered, for the thud
 hit(e,0,80) same(SV.settle(),0,'nothing to choose') same(#landed,0)
 hit(e,0,300) same(#landed,1,'the landing is told') same(landed[1][3],300,'its speed along the normal') same(landed[1][2],e.bodies[0])
 same(SV.settle(),1) same(#wire,1) check(wire[1].unreliable,'a sound may be lost') same(wire[1][1],7) same(wire[1][2],1) same(wire[1][3],0) same(wire[1][4],B.MATERIAL_AT.concrete) same(wire[1][5],75) same(wire[1][6],false) same(wire[1][7],false)
 check(wire[1].bits<=112,wire[1].bits..' bits')
 -- against herself: only a real slap, and no landing
 wire[1]=nil clock=clock+1 hit(e,6,150,{other=e}) same(SV.settle(),0) hit(e,6,200,{other=e}) SV.settle() same(#landed,1,'herself is no landing') same(wire[1][4],B.MATERIAL_AT.flesh) same(wire[1][6],true)
 -- a silent surface, a glancing blow, something that comes at her
 wire[1]=nil clock=clock+1 hit(e,0,300,{surface=3}) SV.settle() same(#wire,0,'a silent surface')
 clock=clock+1 hit(e,0,400,{vel=vec(400,0,-10)}) SV.settle() same(#wire,1) same(wire[1][5],math.floor((10+.25*400)/4),'a glancing blow is quieter') same(#landed,2,'... and no landing')
 wire[1]=nil clock=clock+1 local crate={valid=true,IsPlayer=function() end,IsNPC=function() end,IsNextBot=function() end,IsRagdoll=function() return false end}
 hit(e,1,500,{vel=vec(),theirs=vec(0,0,500),other=crate,surface=2}) SV.settle() same(wire[1][4],B.MATERIAL_AT.wood) same(wire[1][5],125) same(landed[3][4],crate,'who it was')
 -- into the shallows, and deep under water
 wire[1]=nil clock=clock+1 files.water=5 hit(e,0,300) SV.settle() same(wire[1][4],B.MATERIAL_AT.water) wire[1]=nil clock=clock+1 files.water=100 hit(e,0,300) SV.settle() same(wire[1][4],B.MATERIAL_AT.soft) same(wire[1][7],true)
elseif scenario=='choose' then
 local e=ragdoll(9) come(e,'corpse')
 -- a body that lands flat: many parts in a tick, three limbs are heard, the heaviest first
 for i=0,17 do hit(e,i,300-i) end
 SV.settle() same(#wire,1,'one message a tick') local m=wire[1] same(m[2],3)
 same(m[3],0,'the hips first') same(m[9],3,'then the head') same(m[15],12,'then a thigh')
 wire[1]=nil
 -- the same again at once: nothing; a far harder one is heard
 clock=clock+.02 hit(e,0,300) SV.settle() same(#wire,0,'the same part again') hit(e,4,320) SV.settle() same(#wire,0,'too soon after a like one') hit(e,4,500) SV.settle() same(#wire,1,'a much harder one')
 wire[1]=nil clock=clock+.2 hit(e,0,300) SV.settle() same(#wire,1,'later it is heard again') wire[1]=nil
 -- more contacts than one can tell apart are left out, and nothing is kept
 clock=clock+1 for i=1,200 do hit(e,i%18,100+i) end SV.settle() same(#wire,1) for _,st in pairs(B.bodies) do same(st.n,0) same(next(st.list),nil,'the list is empty again') end
 -- a tick that fails costs that tick alone
 wire[1]=nil clock=clock+1 files_fail=true hit(e,0,300) check(not pcall(SV.settle)) same(#wire,0) clock=clock+1 hit(e,0,300) SV.settle() same(#wire,1,'the next one is heard')
 -- a body that is gone before the tick ends
 wire[1]=nil clock=clock+1 hit(e,0,300) e.valid=false SV.settle() same(#wire,0)
elseif scenario=='mute' then
 local e,other=ragdoll(3),ragdoll(4) come(e,'ragdoll')
 local function emit(name,at,ent) return SV.run('EntityEmitSound',{SoundName=name,Pos=at,Entity=ent or {valid=false}}) end
 local thud='physics/body/body_medium_impact_hard3.wav'
 same(emit(thud,vec(16,0,10)),nil,'nothing struck yet')
 hit(e,2,75) -- slower than ours are heard, but the game's thud begins here
 same(emit(thud,vec(16,0,10)),false,'the thud where she struck') same(emit(thud,vec(16,0,10.8)),false) same(emit(thud,vec(16,0,12)),nil,'somebody else two units away') same(emit('physics/concrete/concrete_impact_hard1.wav',vec(16,0,10)),nil,'another sound')
 same(emit('physics/flesh/flesh_impact_bullet2.wav',vec(16,0,10)),nil,'a bullet') clock=clock+1.1 same(emit(thud,vec(16,0,10)),nil,'a second later')
 same(emit('physics/body/body_medium_scrape_rough_loop1.wav',nil,e),false,'her own scraping') same(emit(thud,vec(16,0,10),e),nil,'a kick by somebody else\'s add-on, that names her') same(emit('physics/body/body_medium_scrape_rough_loop1.wav',nil,other),nil,'not another ragdoll\'s')
 for i=1,200 do hit(e,i%18,100) end same(emit(thud,vec(16,0,10)),false,'many places are kept in a ring') same(#({}),0)
 -- thirty of them land in one tick
 local heap={} for i=1,30 do heap[i]=ragdoll(100+i) for k=0,17 do heap[i].bodies[k].pos=vec(k*8,i*50,10) end come(heap[i],'ragdoll') end clock=clock+2 for i=1,30 do for k=0,17 do hit(heap[i],k,200) end end SV.settle()
 local left=0 for i=1,30 do for k=0,17 do if emit(thud,vec(k*8,i*50,10))~=false then left=left+1 end end end same(left,0,'thuds of the game left of a heap of thirty') same(B.PLACES,24*31) for i=1,30 do characters[heap[i]]=nil SV.run('MMDHLCharacterGone',heap[i],{}) end
 for i=1,3000 do emit('x/'..i..'.wav',vec()) end -- names are kept, but not without end
 clock=clock+2 hit(e,2,75)
 same(emit(thud,vec(16,0,10)),false,'... and then learnt again')
 -- With guests: while one of them has no sounds the game's stay, for everybody.
 local host,guest={valid=true,IsListenServerHost=function() return true end},{valid=true,IsListenServerHost=function() return false end} files.players={host,guest} for _,ply in ipairs(files.players) do function ply:EyePos() return vec() end end
 local function strike() clock=clock+1.1 hit(e,2,75) end
 strike() same(emit(thud,vec(16,0,10)),nil,'a guest without the sounds') receivers[true][B.NET_HERE](0,guest) same(emit(thud,vec(16,0,10)),false,'who has them') files.players={host} strike() same(emit(thud,vec(16,0,10)),false,'the host alone')
 files.players[2]={valid=true,IsListenServerHost=function() return false end,EyePos=guest.EyePos} same(emit(thud,vec(16,0,10)),false,'(asked once a second)') strike() same(emit(thud,vec(16,0,10)),nil,'another guest')
elseif scenario=='slide' then
 local e=ragdoll(5) come(e,'ragdoll') local t=SV.timers['MMDHL.BodySlide'] check(t,'the timer runs')
 local function rounds(n) for _=1,n do clock=clock+t.every t.f() end end
 rounds(8) same(#wire,0,'at rest nothing is said')
 local function drag(speed,surface) for _,i in ipairs({0,2}) do local b=e.bodies[i] b.vel=vec(speed,0,0) b.friction=speed>0 and {{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=5*600,MaterialOther=surface or 1,Other={valid=false}}} or nil end end
 files.ear=vec(100,0,0) drag(200) rounds(4) same(#wire,1,'said once') local m=wire[1] same(m[1],5) same(m[2],B.MATERIAL_AT.concrete) check(m[3]>8,'strength '..m[3]) same(m[4],12)
 rounds(8) same(#wire,1,'the same is not said again at once') rounds(8) same(#wire,2,'... but now and then')
 drag(200,2) rounds(4) same(wire[#wire][2],B.MATERIAL_AT.wood,'another ground') local n=#wire
 drag(0) rounds(8) same(#wire,n+1,'its end') same(wire[#wire][2],0) rounds(40) same(#wire,n+1,'and no more')
 drag(200) e.bodies[0].asleep=true rounds(8) same(#wire,n+1,'asleep') e.bodies[0].asleep=false files.ear=vec(5000,0,0) clock=clock+1 rounds(8) same(#wire,n+1,'nobody near')
 -- (of a body that slides with all of its parts four are asked for their contacts)
 files.ear=vec() for i=0,17 do local b=e.bodies[i] b.vel=vec(200,0,0) b.friction={{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=5*600,MaterialOther=1,Other={valid=false}}} b.asked=0 b.GetFrictionSnapshot=function(self) self.asked=self.asked+1 return self.friction end end
 clock=clock+1 rounds(5) local asked=0 for i=0,17 do asked=asked+e.bodies[i].asked e.bodies[i].vel=vec() end same(asked,B.SLIDING,'parts asked') rounds(5)
 -- ten bodies share the turns
 for i=1,9 do come(ragdoll(20+i),'ragdoll') end files.ear=vec() clock=clock+1 calls=0 t.f() local one=calls for _=1,3 do t.f() end check(one<=calls*.45,'one turn does '..one..' of '..calls..' calls')
elseif scenario=='off' then
 -- Off is off, at once, for whoever is here already; on again takes them along. The server tells the others' games, where a setting of the host's runs no callback.
 local CL=world(false) CL.mmdhl.Sounds={Open=function() return true end,Emit=function() return true end,Has=function() return true end,Play=function() return 1 end,Ready=function() return true end,Loop=function() return {pitch=100,Set=function() end,Stop=function(s) s.gone=true end} end}
 local C=load(CL) local heels={[7]=true} C.Shoes=function(e) return heels[e.index] and 'heel' or 'shoe' end
 local e=ragdoll(6) come(e,'ragdoll') SV.settle() for i=#wire,1,-1 do wire[i]=nil end
 local function person(index) local n={valid=true,index=index,asset=('a'):rep(64)} function n:GetPos() return vec() end function n:GetVelocity() return vec(200,0,0) end function n:EntIndex() return index end function n:GetClass() return 'npc_citizen' end function n:GetModel() return 'models/mmd/0123456789abcdef/one.mdl' end entities[index]=n return n end
 local npc,corpse=person(7),ragdoll(-1) corpse.class='class C_ClientRagdoll' function corpse:WaterLevel() return 0 end
 for ent,kind in pairs({[npc]='npc',[corpse]='corpse'}) do characters[ent]={ent=ent,kind=kind,hidden=false} CL.run('MMDHLCharacterAppeared',ent,characters[ent]) end
 check(CL.hooks.EntityEmitSound and CL.timers['MMDHL.BodySlide'],'both are listened to') same(corpse:told(),1) same(CL.run('EntityEmitSound',{SoundName='player/footsteps/concrete1.wav',Entity=npc}),false,'her heels') local loop=C.Slide(e,1,.5,100)
 set('mmdhl_life_body_sounds',0) SV.settle() same(#wire,1,'the others are told') same(wire[1].name,B.NET_HERE) same(wire[1][1],false) check(not wire[1].unreliable,'for certain') deliver()
 check(not CL.hooks.EntityEmitSound,'no hook on a player\'s game') same(next(CL.timers),nil,'no timer') same(corpse:told(),0,'no callback') check(not SV.hooks.OnEntityWaterLevelChanged and next(SV.timers)==nil,'nor on the server') same(CL.run('EntityEmitSound',{SoundName='player/footsteps/concrete1.wav',Entity=npc}),nil,'the game\'s own steps')
 -- who comes while it is off leaves nothing either; a guest whose own copy of the setting still says on
 local late=person(8) heels[8]=true characters[late]={ent=late,kind='npc',hidden=false} set('mmdhl_life_body_sounds',0) vars.mmdhl_life_body_sounds.value=1 CL.run('MMDHLCharacterAppeared',late,characters[late]) check(not CL.hooks.EntityEmitSound,'what the server said counts') vars.mmdhl_life_body_sounds.value=0
 set('mmdhl_life_body_sounds',1) SV.settle() deliver() check(CL.hooks.EntityEmitSound and CL.timers['MMDHL.BodySlide'],'back at once') same(corpse:told(),1) same(CL.run('EntityEmitSound',{SoundName='player/footsteps/concrete1.wav',Entity=late}),false,'whoever came meanwhile too')
 set('mmdhl_life_body_sounds',1) SV.settle() same(#wire,0,'the same said again is no message')
 -- the life layer off
 CL.mmdhl.life.active=false for _,part in ipairs(CL.mmdhl.life.parts) do part.off() end check(not CL.hooks.EntityEmitSound and next(CL.timers)==nil,'with the layer off nothing') CL.mmdhl.life.active=true for _,part in ipairs(CL.mmdhl.life.parts) do part.on() end check(CL.hooks.EntityEmitSound,'and back')
elseif scenario=='small' then
 -- Somebody lies there: a hand that drops, a heel that pushes over the floor. Heard close by only, rarely, and no landing for the life layer.
 local e=ragdoll(6) come(e,'ragdoll') files.ear=vec(60,0,40)
 hit(e,11,60) SV.settle() same(#wire,1,'a hand drops') local m=wire[1] same(m[2],1) same(m[3],11) same(m[4],B.MATERIAL_AT.concrete) same(m[5],15,'as soft as it was') same(#landed,0,'no landing')
 clock=clock+.3 hit(e,17,65) SV.settle() same(#wire,1,'not one after the other') clock=clock+.6 hit(e,17,65) SV.settle() same(#wire,2,'later a foot')
 clock=clock+2 hit(e,0,65) hit(e,2,60) hit(e,3,66) SV.settle() same(#wire,2,'hips, chest and head settle in silence') clock=clock+2 hit(e,11,44) SV.settle() same(#wire,2,'too soft') hit(e,11,60,{other=e}) SV.settle() same(#wire,2,'against herself')
 clock=clock+2 files.ear=vec(600,0,0) hit(e,11,60) SV.settle() same(#wire,2,'nobody near') files.ear=vec(60,0,40) clock=clock+2 hit(e,0,300) SV.settle() same(#wire,3) clock=clock+.3 hit(e,11,60) SV.settle() same(#wire,3,'what settles after a fall belongs to the fall')
 -- the bodies the active ragdolls' engine moves tread instead
 local driven=ragdoll(8) come(driven,'body',{driven=true}) clock=clock+2 hit(driven,11,60) SV.settle() same(#wire,3)
 for i=#wire,1,-1 do wire[i]=nil end
 local t=SV.timers['MMDHL.BodySlide'] local function rounds(n) for _=1,n do clock=clock+t.every t.f() end end
 local heel=e.bodies[14] heel.GetMass=function() return 1.6 end heel.vel=vec(38,0,0) heel.friction={{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=1.6*600,MaterialOther=1,Other={valid=false}}}
 rounds(12) check(#wire>=1,'a heel is heard') same(wire[1][1],6) same(wire[1][2],B.MATERIAL_AT.concrete) check((wire[1][3]/31)^2>.03 and (wire[1][3]/31)^2<.12,'very low: '..wire[1][3]) local n=#wire heel.vel=vec() heel.friction=nil rounds(12) same(wire[#wire][2],0,'and ends') check(#wire<=n+1)
 for i=#wire,1,-1 do wire[i]=nil end files.ear=vec(500,0,0) clock=clock+1 heel.vel=vec(38,0,0) heel.friction={{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=1.6*600,MaterialOther=1,Other={valid=false}}} rounds(24) same(#wire,0,'from five metres on nobody would hear it')
 -- how loud: a body that is dragged, both arms drawn up, a heel; and what arrives is what was sent, to a thirtieth
 local L=B.SlideLoud same(L(1,240),1) same(L(.42,500),1) check(L(.6,60)>=.5,'a slow drag '..L(.6,60)) check(L(.13,60)<L(1,60)*.5,'arms alone '..L(.13,60)) check(L(.026,40)<L(1,60)*.18,'a heel '..L(.026,40))
 local CL=world(false) local set={} CL.mmdhl.Sounds={Open=function() return true end,Loop=function() return {pitch=100,Set=function(_,v) set[#set+1]=v end,Stop=function() end} end} load(CL)
 for i=#wire,1,-1 do wire[i]=nil end files.ear=vec(60,0,40) clock=clock+1 heel.vel=vec(38,0,0) rounds(12) local sent=B.SlideLoud(1.6/(17*5+1.6),38) deliver() check(#set>0 and math.abs(set[#set]-sent)<.02,'heard '..tostring(set[#set])..' of '..sent)
elseif scenario=='steps' then
 -- What an NPC says and how it walks. Its words are the server's to silence, its steps each player's own game makes.
 local function person(index) local npc={valid=true,asset=('a'):rep(64),speed=240} function npc:GetPos() return vec() end function npc:GetVelocity() return vec(self.speed,0,0) end function npc:EntIndex() return index end function npc:GetClass() return 'npc_citizen' end function npc:GetModel() return 'models/mmd/0123456789abcdef/one.mdl' end entities[index]=npc return npc end
 local npc,stock=person(12),person(13)
 come(npc,'npc')
 local function emit(name,ent) return SV.run('EntityEmitSound',{SoundName=name,Entity=ent}) end
 local said={} local Life=SV.mmdhl.life Life.Line=function(e,n) said[#said+1]={e,n} end
 same(emit('vo/npc/female01/hi01.wav',npc),nil,'her words are not ours while there are no voices')
 Life.active=true SV.mmdhl.Sounds.Voices={List=function() return {{id='mio'}} end}
 same(emit('*vo/npc/male01/pain01.wav',npc),false,'a citizen does not die in her place') same(said[1][1],npc) same(said[1][2],'*vo/npc/male01/pain01.wav','the life layer hears the line')
 same(emit('*vo/npc/male01/pain01.wav',stock),nil,'... but for itself')
 -- a soldier's radio, pain and death: sentences
 local function sentence(name,ent,index) return SV.run('EntityEmitSound',{SoundName='invalid.wav',OriginalSoundName=name,SentenceIndex=index or 12,Entity=ent}) end
 same(sentence('COMBINE_DIE0',npc),false) same(said[#said][2],'sentence','the life layer hears that something was said') same(sentence('COMBINE_ALERT1',npc,0),false,'the first of all sentences') same(sentence('COMBINE_DIE0',stock),nil,'a soldier of the game') same(SV.run('EntityEmitSound',{SoundName='player/footsteps/concrete1.wav',Entity=npc,SentenceIndex=-1}),nil,'no sentence') same(emit('ambient/voices/m_scream1.wav',npc),nil) same(emit('npc/combine_soldier/vo/contact.wav',npc),false,'a radio') same(emit('npc/combine_soldier/gear3.wav',npc),nil,'gear is no speech')
 local voice Life.Person=function(e) check(e==npc) return {voice=voice} end voice='none' local n=#said same(emit('vo/npc/female01/hi01.wav',npc),nil,'no voice was chosen: the game\'s lines stay') voice=nil same(emit('vo/npc/female01/hi01.wav',npc),nil) same(#said,n) voice='mio' same(emit('vo/npc/female01/hi01.wav',npc),false) Life.Person=function() end same(emit('vo/npc/female01/hi01.wav',npc),nil,'nobody the life layer knows') Life.Person=nil
 characters[npc].hidden=true SV.run('MMDHLCharacterChanged',npc,characters[npc],{}) same(emit('*vo/npc/male01/pain02.wav',npc),false,'also while a body stands in for her')
 characters[npc].hidden=false SV.run('MMDHLCharacterChanged',npc,characters[npc],{})
 same(emit('npc/footsteps/hardboot_generic1.wav',npc),nil,'steps are not the server\'s') same(#wire,0)
 -- The feet of a body the active ragdolls' engine moves: only its feet, only flat ground, one step at a time.
 local e=ragdoll(7) come(e,'body',{driven=true}) local function set(i,speed,o) hit(e,i,speed,o) end
 set(14,40) same(#wire,1) same(wire[1].name,B.NET_STEP) same(wire[1][2],B.MATERIAL_AT.concrete) same(wire[1][3],math.floor(18/70*15+.5)) set(14,40) same(#wire,1,'the same foot again') set(17,60,{surface=2}) same(#wire,2,'the other one') same(wire[2][2],B.MATERIAL_AT.wood)
 clock=clock+1 set(12,40) set(14,15) set(14,40,{other=e}) set(14,40,{surface=3}) same(#wire,2,'a thigh, a foot that only rests, herself, a silent surface') same(SV.settle(),0,'and no blow')
 local other=ragdoll(8) come(other,'ragdoll') hit(other,14,40) same(#wire,2,'a ragdoll does not walk')
 -- The client: whoever wears shoes keeps the game's steps, and no hook is there for them.
 local CL=world(false) local named={} CL.mmdhl.Sounds={Has=function(n) return n~='step.heel.grass' end,Play=function(...) named[#named+1]={...} return 1 end,Open=function() return true end}
 local C=load(CL) check(not CL.hooks.EntityEmitSound,'nobody is here')
 local function appears(ent) CL.run('MMDHLCharacterAppeared',ent,characters[ent]) end
 local function walk(name,ent) return CL.run('EntityEmitSound',{SoundName=name,Entity=ent}) end
 appears(npc) check(not CL.hooks.EntityEmitSound,'she wears shoes')
 npc.rig={key='k'} CL.mmdhl.anatomy={Heel=function() return 20 end,Frame=function() return {} end} CL.run('MMDHLCharacterChanged',npc,characters[npc],{}) check(CL.hooks.EntityEmitSound,'... and now heels')
 same(walk('player/footsteps/concrete3.wav',npc),false) same(named[1][1],'step.heel.concrete') same(named[1][2],npc) check(math.abs(named[1][3]-1)<1e-9,'running') npc.speed=80 walk('player/footsteps/tile1.wav',npc) same(named[2][1],'step.heel.tile') check(math.abs(named[2][3]-30/190)<1e-9,'walking')
 same(walk('player/footsteps/grass2.wav',npc),nil,'no heel is heard on grass') same(walk('player/footsteps/concrete3.wav',stock),nil,'somebody else') same(walk('ambient/wind.wav',npc),nil) same(walk('npc/footsteps/hardboot_generic1.wav',npc),nil,'a boot of its own')
 for i=1,3000 do walk('x/'..i..'.wav',npc) end same(walk('player/footsteps/metalgrate3.wav',npc),false) same(named[#named][1],'step.heel.grate')
 n=#named vars['mmdhl_life_body_volume'].value=0 same(walk('player/footsteps/concrete3.wav',npc),nil,'the game\'s own when ours are turned down') vars['mmdhl_life_body_volume'].value=100
 check(C.SetSkin(npc.asset,'bare')) walk('player/footsteps/wood1.wav',npc) same(named[#named][1],'step.bare.wood','bare feet at once') check(C.SetSkin(npc.asset,nil))
 deliver() same(named[#named][1],'step.shoe.wood','a step of a driven body') same(named[#named-1][1],'step.shoe.concrete') entities[7].rig={key='k'} e.asset=('c'):rep(64) clock=clock+1 set(14,40,{surface=2}) deliver() same(named[#named][1],'step.heel.wood')
 characters[npc].hidden=true CL.run('MMDHLCharacterChanged',npc,characters[npc],{}) check(not CL.hooks.EntityEmitSound,'hidden: nobody walks') characters[npc].hidden=false CL.run('MMDHLCharacterChanged',npc,characters[npc],{}) CL.run('MMDHLCharacterGone',npc) check(not CL.hooks.EntityEmitSound,'gone')
elseif scenario=='splash' then
 local e,other=ragdoll(3),ragdoll(4) come(e,'ragdoll') files.water=20
 local function level(ent,old,new,vz) ent.bodies[0].vel=vec(0,0,vz) SV.run('OnEntityWaterLevelChanged',ent,old,new) end
 level(e,0,3,-320) same(#wire,1) same(wire[1].name,B.NET_SPLASH) same(wire[1][2],64) same(wire[1][3].z,20,'at the surface') level(e,0,1,-320) same(#wire,1,'one splash a fall')
 clock=clock+1 level(e,0,1,-30) level(e,3,0,-300) level(e,1,3,-300) level(other,0,3,-300) same(#wire,1,'wading in, coming out, sinking on, somebody else')
 local CL=world(false) local named={} CL.mmdhl.Sounds={Play=function(...) named[#named+1]={...} return 1 end} local later={} CL.timer.Simple=function(t,f) later[#later+1]={t,f} end load(CL)
 deliver() same(named[1][1],'water.body') check(math.abs(named[1][3]-260/640)<.001,named[1][3]) check(later[1][1]>.3 and later[1][1]<.7) later[1][2]() same(named[2][1],'water.fallback')
 clock=clock+1 level(e,0,2,-100) deliver() same(#named,3) same(#later,1,'a light one throws nothing up') CL.RTXWater={Sounds={}} clock=clock+1 level(e,0,3,-320) deliver() same(#named,3,'RTX Water says it itself') CL.RTXWater={Sounds={On=function() return false end}} clock=clock+1 level(e,0,3,-320) deliver() same(#named,4,'... but not while it is switched off')
elseif scenario=='rest' then
 local function busy() return (SV.hooks.EntityEmitSound and 1 or 0)+(SV.timers['MMDHL.BodySlide'] and SV.hooks.OnEntityWaterLevelChanged and 1 or 0) end
 same(busy(),0,'nobody is here') same(SV.mmdhl.life.ImpactsComeFrom,'sound')
 local e,b=ragdoll(3),ragdoll(4) come(e,'ragdoll') same(busy(),2) local who=come(b,'body') same(b:told(),1)
 who.hidden=true SV.run('MMDHLCharacterChanged',b,who,{}) same(b:told(),0,'a hidden stand-in') characters[b]=nil SV.run('MMDHLCharacterGone',b,who)
 -- the setting ends the sounds alone: she still feels a landing, and her words are still her own
 local npc={valid=true,GetModel=function() return '' end} come(npc,'npc') SV.mmdhl.life.active=true SV.mmdhl.Sounds.Voices={List=function() return {1} end} landed={}
 set('mmdhl_life_body_sounds',0) SV.settle() check(not SV.timers['MMDHL.BodySlide'] and not SV.hooks.OnEntityWaterLevelChanged,'switched off') same(wire[1] and wire[1].name,B.NET_HERE,'the players are told') wire[1]=nil same(e:told(),1) hit(e,0,300) same(SV.settle(),0) same(#wire,0) same(#landed,1,'the landing is told')
 same(SV.run('EntityEmitSound',{SoundName='physics/body/body_medium_impact_hard3.wav',Pos=vec(0,0,10),Entity={valid=false}}),nil,'the game\'s own thud') same(SV.run('EntityEmitSound',{SoundName='vo/npc/male01/pain01.wav',Entity=npc}),false,'not its words')
 set('mmdhl_life_body_sounds',1) SV.settle() same(busy(),2,'and on again') same(wire[1] and wire[1][1],true) wire[1]=nil same(e:told(),1) hit(e,0,300) same(SV.settle(),1) check(#wire==1) wire[1]=nil characters[npc]=nil SV.run('MMDHLCharacterGone',npc,{})
 SV.mmdhl.life.active=false SV.mmdhl.life.parts[1].off() same(busy(),0,'the whole layer off') SV.mmdhl.life.active=true SV.mmdhl.life.parts[1].on() same(e:told(),1)
 characters[e]=nil SV.run('MMDHLCharacterGone',e,{ent=e}) same(busy(),0,'the last one is gone') same(e:told(),0)
 -- without the sounds the game's own go on
 local other=world(true) exists=false landed={} local C=load(other) check(not C.Sounding(),'no sounds here') other.run('MMDHLCharacterAppeared',e,{ent=e,kind='ragdoll'}) same(e:told(),1) hit(e,0,300) same(#landed,1,'she feels it all the same') same(other.settle(),0) same(#wire,0) check(not other.timers['MMDHL.BodySlide'],'nothing slides') other.run('MMDHLCharacterGone',e,{}) same(e:told(),0)
 -- without a life layer there is nobody to feel it
 other=world(true) other.mmdhl.life=nil C=load(other) check(not C.Wanted()) other.run('MMDHLCharacterAppeared',e,{ent=e,kind='ragdoll'}) same(e:told(),0) check(not other.hooks.EntityEmitSound,'no hook')
 -- a prop that wears a character, a ragdoll of another build
 exists=true local small=ragdoll(8) small.GetPhysicsObjectCount=function() return 15 end come(small,'ragdoll') same(small:told(),0)
elseif scenario=='client' then
 local n
 local CL=world(false) local played,named,loops={},{},{}
 CL.mmdhl.Sounds={Open=function() return true end,Emit=function(...) played[#played+1]={...} return true end,Has=function(n) return n~='step.heel.grass' end,Play=function(...) named[#named+1]={...} return 1 end,DULL=30,
  Loop=function(name,ent) local l={name=name,ent=ent,sets={}} function l:Set(...) check(not self.gone,'a loop that is gone') self.sets[#self.sets+1]={...} end function l:Stop() self.gone=true end loops[#loops+1]=l return l end}
 local C=load(CL) check(not CL.hooks.EntityEmitSound and not CL.hooks.Think and next(CL.timers)==nil,'nothing of the client runs by itself')
 local plain=deliver function deliver() CL.nextFrame() return plain() end
 local far=world(false) far.mmdhl.Sounds=CL.mmdhl.Sounds files.stranger=true load(far) far.run('InitPostEntity') same(#wire,0,'a server that does not know the Hotloader') files.stranger=nil load(CL)
 CL.run('InitPostEntity') same(wire[1] and wire[1].name,B.NET_HERE,'this game has the sounds') wire[1]=nil check(not CL.hooks.InitPostEntity,'said once')
 local e=ragdoll(7) e.asset=('a'):rep(64) come(e,'ragdoll')
 hit(e,0,400) SV.settle() deliver() local p=played[1] check(p[1]:find('^mmdhl_vanilla/b/c/concrete/torso_hard_0[12]%.wav$'),p[1]) check(math.abs(p[4]-(1-math.exp(-(400/220)^1.3)))<.001,p[4]) same(p[3],78) same(p[7],0)
 same(#named,1,'the weight of it') same(named[1][1],'body.weight_hard') same(named[1][3],1,'all of it from 400 on') check(math.abs(named[1][5]-.8)<.001,named[1][5])
 for i,want in ipairs({{100,'soft',.30},{250,'medium',.69}}) do clock=clock+1 hit(e,0,want[1]) SV.settle() deliver() p=played[#played] check(p[1]:find('torso_'..want[2],1,true),p[1]) check(math.abs(p[4]-want[3])<.02,'volume '..p[4]) end
 clock=clock+1 hit(e,0,700) SV.settle() deliver() same(played[#played][4],.95,'full for a great fall') same(played[#played][3],82,'a great fall is heard further')
 clock=clock+1 n=#named hit(e,0,700,{surface=2}) hit(e,12,690) SV.settle() deliver() same(#named,n+1,'one weight a landing') same(named[#named][1],'body.weight_hollow','boards ring')
 clock=clock+.12 n=#named hit(e,3,300) SV.settle() deliver() same(#named,n,'not again so soon') clock=clock+.2 hit(e,12,300) SV.settle() deliver() same(#named,n+1,'later') clock=clock+.12 hit(e,0,600) SV.settle() deliver() same(#named,n+2,'or for a far harder blow')
 clock=clock+1 n=#named hit(e,7,700) hit(e,0,150) files.water=100 SV.settle() deliver() files.water=nil same(#named,n,'a hand has none, nor what sinks') same(played[#played][7],30,'dull under water')
 -- never the same take twice running
 local before for i=1,40 do clock=clock+1 hit(e,0,400) SV.settle() deliver() check(played[#played][1]~=before,'the same take again') before=played[#played][1] end
 check(C.SetSkin(e.asset,'bare'),'kept') for _=1,8 do clock=clock+1 hit(e,0,400) hit(e,3,390) hit(e,7,380) SV.settle() deliver() end n=#played check(played[n-2][1]:find('/b/b/concrete/torso',1,true),played[n-2][1]) check(played[n-1][1]:find('/b/c/concrete/head',1,true),played[n-1][1]) check(played[n][1]:find('/b/c/concrete/hand',1,true),played[n][1])
 files['eeer_body_impact/skin_models.json']={['models/mmd/ffffffffffffffff/Somebody.mdl']='bare',['models/humans/group01/male_07.mdl']='bare'} local f=ragdoll(8) f.asset=('b'):rep(64) CL.mmdhl.bodySound.before=nil same(C.SkinOf(f),'bare','what was chosen for another size of her') f.model='models/mmd/0123456789abcdef/else.mdl' same(C.SkinOf(f),'clothed') files['eeer_body_impact/skin_models.json']=nil
 check(not C.SetSkin('short','bare') and not C.SetSkin(e.asset,'wet'),'a wrong choice') check(C.SetSkin(e.asset,nil)) same(files[C.SKINS],nil,'no choice left, no file')
 set('mmdhl_life_body_volume',50) clock=clock+1 hit(e,0,700) SV.settle() deliver() same(played[#played][4],.475,'the player\'s volume') check(math.abs(named[#named][5]-.4)<.001,named[#named][5]) set('mmdhl_life_body_volume',100)
 -- sliding
 local b=e.bodies[0] b.vel=vec(200,0,0) b.friction={{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=3000,MaterialOther=1,Other={valid=false}}} local t=SV.timers['MMDHL.BodySlide']
 for _=1,4 do clock=clock+.025 t.f() end deliver() same(#loops,1) same(loops[1].name,'slide.c.concrete') same(#loops[1].sets,1) check(loops[1].sets[1][1]>.2)
 b.friction[1].MaterialOther=2 for _=1,4 do clock=clock+.025 t.f() end deliver() check(loops[1].gone,'the old ground ends') same(loops[2].name,'slide.c.wood') b.vel=vec() for _=1,6 do clock=clock+.025 t.f() end deliver() check(not loops[2].gone,'it is kept') same(loops[2].sets[#loops[2].sets][1],0,'and silent') b.vel=vec(200,0,0) for _=1,6 do clock=clock+.025 t.f() end deliver() same(#loops,2,'the same loop goes on') check(loops[2].sets[#loops[2].sets][1]>.2) b.vel=vec() for _=1,6 do clock=clock+.025 t.f() end deliver()
 -- in shallow water RTX Water hears her by itself while it is on
 files.water=5 clock=clock+1 n=#played hit(e,0,300) SV.settle() deliver() check(played[#played][1]:find('/water/',1,true) and #played==n+1) CL.RTXWater={Sounds={On=function() return files.wet end}} files.wet=true clock=clock+1 hit(e,0,300) SV.settle() deliver() same(#played,n+1,'not twice') files.wet=false clock=clock+1 hit(e,0,300) SV.settle() deliver() same(#played,n+2) CL.RTXWater=nil files.water=nil
 -- many first plays in a frame: two, then what was heard before
 local fresh=world(false) fresh.mmdhl.Sounds=CL.mmdhl.Sounds load(fresh) fresh.nextFrame() n=#played for i,surface in ipairs({1,2}) do clock=clock+1 hit(e,0,400,{surface=surface}) hit(e,12,390,{surface=surface}) hit(e,3,380,{surface=surface}) SV.settle() plain() end same(#played,n+2,'two new ones in a frame') fresh.nextFrame() clock=clock+1 hit(e,0,400) hit(e,12,390) hit(e,3,380) SV.settle() plain() check(#played>=n+4,'the next frame goes on') load(CL)
 -- both feet on the ground under her are handed over ahead, light, middle and hard, once a ground; and heard first
 local ahead={} CL.mmdhl.Sounds.Ready=function(what) ahead[#ahead+1]=what return true end load(CL) files.ground=2 function e:IsRagdoll() return true end CL.run('MMDHLCharacterAppeared',e,{ent=e,kind='ragdoll'}) same(#ahead,2) same(#ahead[1],6) same(ahead[2],'body.weight_hollow') local k=CL.mmdhl.bodySound.SkinOf(e)=='bare' and 'b' or 'c'
 for i,want in ipairs({'soft','soft','medium','medium','hard','hard'}) do check(ahead[1][i]:find('mmdhl_vanilla/b/'..k..'/wood/foot_'..want..'_0%d%.wav'),ahead[1][i]) check(ahead[1][i]~=ahead[1][i-1],'two takes') end CL.run('MMDHLCharacterChanged',e,{ent=e,kind='ragdoll'}) same(#ahead,2,'once')
 CL.mmdhl.Sounds.Known=function(path) for _,p in ipairs(ahead[1]) do if p==path then return true end end return false end clock=clock+1 n=#played hit(e,14,400,{surface=2}) hit(e,17,390,{surface=2}) SV.settle() deliver() same(#played,n+2) check(played[n+1][1]~=played[n+2][1] and CL.mmdhl.Sounds.Known(played[n+1][1]) and CL.mmdhl.Sounds.Known(played[n+2][1]),'both feet are ready: '..played[n+1][1]..' '..played[n+2][1]) same(#ahead,2,'nothing more is asked for') CL.mmdhl.Sounds.Known=nil files.ground=nil
 -- When the host hears a soft contact, a distant guest still hears nothing. The same contact
 -- on the viewer's floor has the right limb sample and never gets the weight under a fall.
 local oldEar=files.ear local n,weights=#played,#named
 files.ear=vec(1000,0,0)
 C.Hit(e,7,1,52,false,false,vec(),true,7)
 same(#played,n,'no distant touch')
 files.ear=vec(50,0,0)
 C.Hit(e,7,1,52,false,false,vec(),true,7)
 same(#played,n+1,'hand on the floor')
 local tap=played[#played]
 check(tap[1]:find('hand_soft',1,true) and tap[4]<C.Loud(52) and tap[3]<C.LEVEL[4],'soft contact')
 same(#named,weights,'no heavy landing')
 files.ear=oldEar CL.nextFrame()
 -- without the sounds, and for an entity this game does not have
 entities[7]={valid=false} clock=clock+1 hit(e,0,400) SV.settle() n=#played deliver() same(#played,n+1,'the place is enough') CL.mmdhl.Sounds=nil clock=clock+1 hit(e,0,400) SV.settle() deliver() same(#played,n+1)
elseif scenario=='corpse' then
 -- By the game's default a killed NPC leaves its body on each player's computer alone: the server knows nothing of it.
 local CL=world(false) local played,named,loops={},{},{}
 CL.mmdhl.Sounds={Open=function() return true end,Emit=function(...) played[#played+1]={...} return true end,Has=function() return true end,Play=function(...) named[#named+1]={...} return 1 end,DULL=30,
  Loop=function(name,ent) local l={name=name,pitch=100,sets={}} function l:Set(...) self.sets[#self.sets+1]={...} end function l:Stop() self.gone=true end loops[#loops+1]=l return l end}
 local C=load(CL) local e=ragdoll(-1) e.level=0 function e:WaterLevel() return self.level end
 local who={ent=e,kind='corpse'} characters[e]=who CL.run('MMDHLCharacterAppeared',e,who) same(e:told(),1) check(CL.timers['MMDHL.BodySlide'] and CL.hooks.EntityEmitSound,'she is watched here')
 for i=0,17 do hit(e,i,300-i) end same(CL.settle(),1,'once a frame') same(#wire,0,'nothing goes over the net') same(#played,2,'three strokes, two of them new to the ear') check(played[1][1]:find('/concrete/torso_medium',1,true),played[1][1]) same(named[1][1],'body.weight_hard')
 local function emit(name,at,ent) return CL.run('EntityEmitSound',{SoundName=name,Pos=at,Entity=ent or {valid=false}}) end
 same(emit('physics/body/body_medium_impact_soft2.wav',vec(16,0,10)),false,'the thud of this game') same(emit('physics/body/body_medium_impact_soft2.wav',vec(500,0,10)),nil,'another body') same(emit('player/footsteps/concrete1.wav',vec()),nil)
 local t=CL.timers['MMDHL.BodySlide'] e.bodies[0].vel=vec(200,0,-300) e.bodies[0].friction={{ContactPoint=vec(),Normal=vec(0,0,1),NormalForce=3000,MaterialOther=1,Other={valid=false}}} for _=1,6 do clock=clock+.025 t.f() end same(loops[1].name,'slide.c.concrete') check(loops[1].sets[1][1]>.2)
 e.level=3 e.bodies[0].vel=vec() local n=#named for _=1,6 do clock=clock+.025 t.f() end same(named[n+1][1],'water.body','she falls into water') for _=1,20 do clock=clock+.025 t.f() end same(#named,n+1,'once')
 same(#landed,18,'the life layer of this game is told, if it asks') landed={} set('mmdhl_life_body_sounds',0) local f=ragdoll(-1) function f:WaterLevel() return 0 end CL.run('MMDHLCharacterAppeared',f,{ent=f,kind='corpse'}) same(f:told(),0,'switched off') set('mmdhl_life_body_sounds',1)
 CL.run('MMDHLCharacterGone',e,who) same(e:told(),0) check(not CL.timers['MMDHL.BodySlide'] and not CL.hooks.EntityEmitSound,'and nothing stays')
 local server=ragdoll(9) CL.run('MMDHLCharacterAppeared',server,{ent=server,kind='corpse'}) same(server:told(),0,'one the server has is the server\'s')
 -- a dead player's body has an index of its own, and each game moves it for itself
 local dead=ragdoll(82) dead.class='class C_HL2MPRagdoll' function dead:WaterLevel() return 0 end CL.run('MMDHLCharacterAppeared',dead,{ent=dead,kind='corpse'}) same(dead:told(),1,'a dead player') n=#played CL.nextFrame() clock=clock+1 hit(dead,0,300) CL.settle() check(#played>n,'is heard')
 -- the setting reaches one that lies there already
 set('mmdhl_life_body_sounds',0) t=CL.timers['MMDHL.BodySlide'] for _=1,20 do clock=clock+.025 t.f() end n=#played CL.nextFrame() clock=clock+1 hit(dead,0,300) CL.settle() same(#played,n,'nothing of ours') same(emit('physics/body/body_medium_impact_soft2.wav',vec(0,0,10)),nil,'the game\'s own thud') set('mmdhl_life_body_sounds',1)
elseif scenario=='voices' then
 files['eeer_injury_voice/assignments.json']={['models/mmd/0123456789abcdef/one.mdl']={persona='sakura',at=5},['models/mmd/1123456789abcdef/one.mdl']={persona='mio',at=9},['models/mmd/2123456789abcdef/one.mdl']={persona='yui',at=7},['models/mmd/2123456789abcdef/two.mdl']={persona='jp07',at=7},['models/humans/one.mdl']={persona='rin',at=99},['models/mmd/3123456789abcdef/bad.mdl']='x'}
 local L=SV.mmdhl.lifeVoices same(#L.List(),0,'none without the sounds') same(L.Clip('a','b',1),nil) check(L.Dice('a','b')>=0) check(L.Ready('a'))
 SV.mmdhl.Sounds={Voices={List=function() return {1,2} end,Clip=function(v,m,n) return v..m..n end,Dice=function() return 7 end}} same(#L.List(),2) SV.mmdhl.Sounds.Voices.List=function() return {{id='mio'},{id='sakura'}} end same(L.Before('models/mmd/9923456789abcdef/one.mdl'),'mio','the one used last') same(L.Before('models/mmd/9923456789abcdef/two.mdl'),nil,'a voice that is not here') same(L.Before('models/mmd/9923456789abcdef/three.mdl'),nil) same(L.Before(nil),nil) same(L.Clip('a','b',1),'ab1') same(L.Dice('a','b'),7)
elseif scenario=='pushed' then
 -- Air pushed out of somebody who does nothing any more: which sound, how loud three metres away as life_voice.lua plays it (.12 + .88 of what the
 -- message says, in fifteenths; clips of -16 and -20 LUFS with voices.json's numbers, the slider at 80 %), and nothing when there is no air.
 local L=SV.mmdhl.lifeVoices local gain,level,file={puff=.91*.8,slump=.91*.8,sink=.95*.8},{puff=72,slump=72,sink=68},{puff=-16,slump=-16,sink=-20}
 local function heard(how,s,left,d) local m,vs=L.Puff(how,s,left) if not m then return -99 end check(vs>0 and vs<=1,vs) vs=math.floor(vs*15+.5)/15 local name=m:match('^%a+') local near=36*10^((level[name]-60)/20) d=d or 118 return file[name]-6.9+20*math.log10(gain[name]*(.12+.88*vs))+(d>near and 20*math.log10(near/d) or 0)-d/300,m end
 local function about(want,how,s,left) local got=heard(how,s,left) check(math.abs(got-want)<1.6,how..' '..s..': '..got..', not '..want) end
 about(-32,'hit',.45,1) about(-30.6,'hit',.55,1) about(-27.5,'hit',.85,1) about(-26,'hit',1,1) about(-38,'foot',.3,1) about(-32,'foot',1,1) about(-36,'drop',.3,1) about(-28,'drop',1,1)
 -- heavier is another sound, and louder; less air is less of everything; none is none
 same(({L.Puff('hit',.2,1)})[1],'puff1') same(({L.Puff('hit',.45,1)})[1],'puff2') same(({L.Puff('hit',.9,1)})[1],'puff3') same(({L.Puff('foot',.3,1)})[1],'sink1') same(({L.Puff('foot',.9,1)})[1],'sink3') same(({L.Puff('drop',.5,1)})[1],'slump2') same(({L.Puff('nothing known',.5,1)})[1],'puff2')
 for _,how in ipairs({'hit','foot','drop'}) do local before=-99 for s=.1,1,.1 do local l=heard(how,s,1) check(l>=before-.9,how..' '..s) before=l end before=-99 for left=.1,1,.1 do local l=heard(how,.6,left) check(l>=before-1.2,how..' with '..left) before=l end end
 same(L.Puff('hit',.5,0),nil,'no air') same(L.Puff('hit',.5,.07),nil) same(L.Puff('hit',0,1),nil,'no blow') same(L.Puff('hit',nil,nil),nil) same(L.Puff('hit',0/0,1),nil,'no number') same(L.Puff('hit','x',1),nil) check(L.Puff('hit',9,9)=='puff3','out of bounds') check(heard('hit',.45,.4)<heard('hit',.45,1)-4,'the second bullet at once')
 for how in pairs({hit=1,foot=1,drop=1}) do for s=0,1,.05 do for left=0,1,.05 do local m,vs=L.Puff(how,s,left) check(m==nil and vs==nil or vs*15>=.5,how..' '..s..' '..left..': sent as nothing') end end end
elseif scenario=='breath' then
 -- How a breath is heard: from the mouth, by how near the ear is, one person at a time. Loudness in dB at the ear for a clip of -20 LUFS, with the engine's own
 -- distance (36 units at 60 dB, then 6 dB for each doubling) and the 6.9 dB its mix takes; one's own running step is -41 there.
 local CL=world(false) local played,me,third={},{valid=true},false
 CL.EmitSound=function(path,at,ent,channel,volume,level,flags,pitch,dsp) played[#played+1]={path=path,at=at,ent=ent,channel=channel,volume=volume,level=level,pitch=pitch} end
 CL.LocalPlayer=function() return me end function me:ShouldDrawLocalPlayer() return third end function me:GetModel() return 'me.mdl' end function me:LookupBone() end function me:EyePos() return files.ear end
 convar('mmdhl_life_breath_sound',45) CL.mmdhl.life.DEFAULTS.mmdhl_life_breath_sound='45'
 load(CL) local L,takes=CL.mmdhl.lifeVoices,{}
 for _,m in ipairs({'in1','out1','in2','out2','in3','out3','in4','out4'}) do takes[m]={} for i=1,6 do takes[m][i]={path=m..'_'..i,seconds=({['1']=1.2,['2']=.4,['3']=.7,['4']=.8})[m:sub(-1)]*(.7+i*.1),pitch=100} end end
 CL.mmdhl.Sounds={Known=function(p) return p=='in2_4' end,Voices={List=function() return {} end,Takes=function(id,m) return id=='mio' and takes[m] or nil end,Throat=function() return 1.1 end}}
 local her={valid=true} function her:GetModel() return 'her.mdl' end function her:EyePos() return vec(0,0,0) end function her:LookupBone(n) same(n,'ValveBiped.Bip01_Head1') return 6 end
 function her:GetBoneMatrix(i) same(i,6) return {GetTranslation=function() return vec(500,0,60) end,GetForward=function() return vec(0,0,1) end} end
 local mouth=vec(500,0,63)
 local function hear(d,way,wind,hurt,seconds,who) files.ear=vec(500+d,0,63) clock=clock+9 local n=#played local ok=L.Breathe(who or her,'mio',way,wind,hurt,.55,seconds) same(ok,#played>n,'what it says') return played[n+1] end
 local function ear(p,d) if not p then return -99 end local near=36*10^((p.level-60)/20) return -20-6.9+20*math.log10(p.volume)+(d>near and 20*math.log10(near/d) or 0)-d/300 end
 local function most(d,...) local top=-99 for _=1,25 do top=math.max(top,ear(hear(d,...),d)) end return top end
 -- At ease: with the ear at her face, far under a step; nothing beside her.
 local close=most(18,'in',0,0,1.9) check(close>-58 and close<-53,'at ease, 35 cm: '..close) same(most(32,'in',0,0,1.9),-99,'at ease, 60 cm') same(most(52,'out',0,0,1.9),-99,'at ease, a metre')
 -- Getting her breath back: noticed at arm's length and under a step; gone past two and a half metres, and with her wind.
 local arm=most(37,'in',1,0,.7) check(arm>-48 and arm<-43,'arm length: '..arm) check(most(105,'in',1,0,.7)<-52,'two metres') same(most(131,'in',1,0,.7),-99,'past two and a half') check(most(37,'in',.2,0,.7)<arm-12,'as it goes')
 for d=8,140,4 do for _,s in ipairs({{0,0},{1,0},{0,1},{1,1}}) do check(most(d,'out',s[1],s[2],.8)<-37.5,'never louder than a step with the ear beside her: '..d) end end
 -- Hurt or dying: close by.
 local dying=most(26,'out',0,1,1.6) check(dying>-54 and dying<-47,'dying, half a metre: '..dying) same(most(85,'out',0,1,1.6),-99,'dying, from afar')
 -- Unconscious: her own strokes, a little fainter; and over a long time the same take neither twice running nor every second time.
 local out=most(26,'out',0,2,1.6) check(out<dying-1 and out>dying-4,'unconscious: '..out) check(hear(20,'in',0,2,1).path:find('^in4')) check(hear(20,'in',0,1,1).path:find('^in3'))
 do local a,b,again=nil,nil,0 for _=1,80 do local q=hear(20,'out',0,2,1).path check(q~=a,'twice running') if q==b then again=again+1 end a,b=q,a end check(again<=24,'to and fro: '..again) end
 -- From her mouth, on nobody's channel, never the same take twice running, as long as the stroke; the first is one the engine has.
 for k in pairs(played) do played[k]=nil end local p=hear(20,'in',1,0,.7) same(p.at.x,mouth.x) same(p.at.z,mouth.z) same(p.ent,0) same(p.channel,0) check(p.pitch>=105 and p.pitch<=115,p.pitch)
 local lastPath for _=1,60 do local q=hear(20,'out',1,0,.45) check(q.path~=lastPath,'twice running') lastPath=q.path local s=.4*(.7+tonumber(q.path:match('%d$'))*.1) check(s<.55,'too long for the stroke: '..s) end
 -- The mouth as the caller knows it.
 files.ear=vec(0,0,0) clock=clock+9 check(L.Breathe(her,'mio','in',1,0,.5,.7,vec(10,0,0))) same(played[#played].at.x,10)
 -- One at a time: somebody else waits until a second and a half after; she herself goes on.
 local other={valid=true} for k,v in pairs(her) do if k~='valid' then other[k]=v end end files.ear=vec(520,0,63)
 clock=clock+9 check(L.Breathe(her,'mio','in',1,0,.5,.7)) clock=clock+.6 check(not L.Breathe(other,'mio','in',1,0,.5,.7),'no chorus') check(L.Breathe(her,'mio','out',1,0,.5,.7),'she goes on') clock=clock+2.5 check(L.Breathe(other,'mio','in',1,0,.5,.7),'then the other')
 -- One's own breath is not heard from one's own eyes.
 clock=clock+9 files.ear=vec(0,0,0) check(not L.Breathe(me,'mio','in',1,0,.5,.7),'my own') third=true check(L.Breathe(me,'mio','in',1,0,.5,.7),'seen from outside')
 -- One character can change carrier between inhaling and exhaling. A second speaker still waits.
 clock=clock+9 files.ear=vec(520,0,63)
 CL.mmdhl.life.here={[her]={instance=7},[other]={instance=7}}
 check(L.Breathe(her,'mio','in',1,0,.7,.6))
 clock=clock+.12 check(not L.Breathe(other,'mio','out',1,0,.7,.6),'no overlap on a handoff')
 clock=clock+.55 check(L.Breathe(other,'mio','out',1,0,.7,.6),'same character keeps the exhale')
 CL.mmdhl.life.here[her].instance=8
 clock=clock+.7 check(not L.Breathe(her,'mio','in',1,0,.7,.6),'other character still waits')
 clock=clock+2 check(not L.Breathe(her,'mio','in',1,0,.7,.6,nil,0),'a fully faded stroke is silent')
 check(L.Breathe(her,'mio','in',0,1,.9,.42),'choose a short take for the catch')
 local chosen=played[#played]
 check(chosen.path:find('^in2') and takes.in2[tonumber(chosen.path:sub(-1))].seconds*100/chosen.pitch<=.465,'fits before the next stroke')
 clock=clock+2 check(not L.Breathe(her,'mio','in',0,2,.7,.2),'too brief even at a higher pitch')
 -- The slider: a hundred is seven decibels more, nothing is nothing; a voice nobody has, a body that is gone.
 set('mmdhl_life_breath_sound',100) local loud=most(37,'in',1,0,.7) check(loud>arm+5.5 and loud<arm+8,'100 %: '..loud) set('mmdhl_life_breath_sound',0) same(hear(20,'in',1,0,.7),nil) set('mmdhl_life_breath_sound',45)
 clock=clock+9 files.ear=vec(520,0,63) files.water=100 check(not L.Breathe(her,'mio','in',1,0,.5,.7),'under water nobody breathes') files.water=40 check(L.Breathe(her,'mio','in',1,0,.5,.7),'up to the neck she does') files.water=nil clock=clock+9
 check(not L.Breathe(her,'nobody','in',1,0,.5,.7)) her.valid=false check(not L.Breathe(her,'mio','in',1,0,.5,.7)) her.valid=true CL.mmdhl.Sounds=nil check(not L.Breathe(her,'mio','in',1,0,.5,.7),'without the sounds')
else error('no such scenario') end
print('PASS '..scenario)
