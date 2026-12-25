-- Dynamic ragdoll collision joints (realistic ragdoll joints) in the game: on by default since ADR 0530; ADR 0295,
-- ADR 0296, ADR 0297. The model and its data are anatomy_model.lua; this applies it to Model Hotloader ragdolls only.
--
-- One switch, the server's mmdhl_realistic_ragdoll (1 by default, replicated; the ragdoll editor's Feel tab shows
-- it). While it is 0 nothing here runs: no hook (but a client's one-off read of the value at its first entity), timer
-- or net message, and no ragdoll or bone is touched. While it is 1 nothing runs either until a Model Hotloader ragdoll
-- is here (carrier.lua's MMDHLCharacterAppeared, ADR 0529). Then:
--  * the server gives every Model Hotloader prop_ragdoll the passive joint moments inside the engine's physics step,
--    through a motion controller a hidden entity owns (ADR 0306), and while the body weights setting is on gives its
--    bodies the masses and inertias of real body segments (A.Weigh); a client gives its own client-side corpses the
--    moments as angular impulses each tick (PhysObj:ApplyTorqueCenter: world frame, kg m2 deg/s);
--  * each client poses the fingers of the Model Hotloader ragdolls near it with bone manipulation (drawn only):
--    a relaxed curl that follows the wrist, sags under gravity and the hand's motion, and gives way against the
--    world. A hand whose fingers something else posed (the Finger Poser) is left alone until they are back at zero;
--    one that a server update put back to zero is posed again at once (ADR 0437).
-- Off again: the hooks go, and the fingers this posed are put back.
include('mmdhl/anatomy_model.lua')
local A=mmdhl.anatomy if not A then return end
local DEG,RAD=A.DEG,A.RAD
local IN=0.0254
local switch=CreateConVar('mmdhl_realistic_ragdoll','1',FCVAR_ARCHIVE+FCVAR_REPLICATED,'Dynamic ragdoll collision joints, Model Hotloader ragdolls: joints that move freely in the middle of their range and resist near its ends, hip, knee and ankle that depend on each other, real body weights and relaxed fingers (1 on, 0 off)',0,1)
local gravity=GetConVar('sv_gravity')
A.active=false
-- The settings (anatomy_ui.lua shows them in the library's Physics & Performance tab, its Dynamic Ragdoll Collision
-- Joint sub-tab, and on the Utilities Characters page): the
-- server's for the bodies, replicated, which its host changes; each player's own for the fingers they see.
-- {console variable, default, min, max, help}; percentages.
A.SETTINGS={
 {'mmdhl_realistic_ragdoll_limpness','50',0,100,'Dynamic ragdoll collision joints: how much of the pull inside each joint\'s range is let go, percent (0: as measured in relaxed people; 100: only the pull near the ends)'},
 {'mmdhl_realistic_ragdoll_stiffness','100',0,200,'Dynamic ragdoll collision joints: all joint moments, percent of the measured ones'},
 {'mmdhl_realistic_ragdoll_damping','100',0,300,'Dynamic ragdoll collision joints: joint damping, percent'},
 {'mmdhl_realistic_ragdoll_coupling','100',0,100,'Dynamic ragdoll collision joints: how much hip, knee and ankle limit each other (two-joint muscles), percent'},
 {'mmdhl_realistic_ragdoll_legs','100',0,200,'Dynamic ragdoll collision joints: the legs\' stiffness on top of the overall one, percent'},
 {'mmdhl_realistic_ragdoll_arms','100',0,200,'Dynamic ragdoll collision joints: the arms\' stiffness on top of the overall one, percent'},
 {'mmdhl_realistic_ragdoll_trunk','100',0,200,'Dynamic ragdoll collision joints: the spine\'s and neck\'s stiffness on top of the overall one, percent'},
 {'mmdhl_realistic_ragdoll_sleep','1',0,1,'Dynamic ragdoll collision joints: 1 puts a ragdoll that has come to rest to sleep in its pose until something touches it'},
 {'mmdhl_realistic_ragdoll_limits','1',0,1,'Dynamic ragdoll collision joints: 1 builds Model Hotloader ragdolls spawned from then on with joint ranges as wide as a real body\'s (each character is built again once); 0 changes nothing'},
 {'mmdhl_realistic_ragdoll_weights','1',0,1,'Dynamic ragdoll collision joints: 1 gives the ragdoll\'s bodies the masses and inertias of real body segments while the joints are on'},
 {'mmdhl_realistic_ragdoll_physical_fingers','0',0,1,'Dynamic ragdoll collision joints (experimental, off by default): 1 simulates the fingers of Model Hotloader ragdolls near each player (hands.lua): they swing and settle like a relaxed hand and rest on what is drawn near them, pushing nothing; ragdolls spawned from then on get palm-sized hands'},
}
A.CLIENT_SETTINGS={
 {'mmdhl_realistic_ragdoll_fingers','1',0,1,'Dynamic ragdoll collision joints: 1 shows relaxed fingers that follow the wrist and gravity'},
 {'mmdhl_realistic_ragdoll_finger_curl','100',0,150,'Dynamic ragdoll collision joints: how far relaxed fingers curl, percent of the measured relaxed hand'},
 {'mmdhl_realistic_ragdoll_finger_contact','0',0,1,'Dynamic ragdoll collision joints (experimental, off by default): 1 lets fingers rest on surfaces instead of going through them'},
 {'mmdhl_physical_fingers_quality','2',1,2,'Physical fingers: 2 simulates them on this computer, 1 keeps the relaxed fingers without contact'},
 {'mmdhl_physical_fingers_range','400',50,4000,'Physical fingers: how far from you (Source units) ragdolls get them'},
 {'mmdhl_physical_fingers_count','4',1,16,'Physical fingers: how many of the nearest ragdolls get them'},
 {'mmdhl_physical_fingers_view','0',0,1,'Physical fingers: 1 draws the shapes and joints they use over each hand'},
}
local settingVars={}
for _,d in ipairs(A.SETTINGS) do settingVars[d[1]]=CreateConVar(d[1],d[2],FCVAR_ARCHIVE+FCVAR_REPLICATED,d[5],d[3],d[4]) end
-- The game keeps every archived console variable's value (cfg/server.vdf), changed or not, so a new default never
-- reaches a server that ran the old one. Once per server (mmdhl_realistic_ragdoll_defaults, archived), a setting still
-- at the old default moves to the new one. Version 3 (ADR 0530): limpness 100 to 50, real body weights and anatomical
-- joint ranges on, and the joints themselves. A 0 the game saved by itself looks like one somebody chose, so everybody
-- is moved this once; a value set after that stays, and so does one that was never the default. (Version 2 had moved
-- limpness from 50 to 100, ADR 0298: a server that never ran it has its 50 already.)
A.DEFAULTS_VERSION=3
A.OLD_DEFAULTS={{'mmdhl_realistic_ragdoll_limpness','100','50'},{'mmdhl_realistic_ragdoll_weights','0','1'},
 {'mmdhl_realistic_ragdoll_limits','0','1'},{'mmdhl_realistic_ragdoll','0','1'}}
if SERVER then
 local version=CreateConVar('mmdhl_realistic_ragdoll_defaults','0',FCVAR_ARCHIVE,'Dynamic ragdoll collision joints: the version of the defaults the settings were moved to (set by the game)',0,100)
 if (tonumber(version:GetString()) or 0)<A.DEFAULTS_VERSION then
  -- (Compared as numbers: a slider has the game save 100 as "100.000000".)
  for _,d in ipairs(A.OLD_DEFAULTS) do local c=GetConVar(d[1]) if c and tonumber(c:GetString())==tonumber(d[2]) then RunConsoleCommand(d[1],d[3]) end end
  RunConsoleCommand('mmdhl_realistic_ragdoll_defaults',tostring(A.DEFAULTS_VERSION))
 end
end
-- Each player's own settings are kept the same way (cfg/client.vdf), so a new default needs the same move: once per
-- player (mmdhl_realistic_ragdoll_client_defaults, archived), a setting still at the old default moves to the new one:
-- Fingers touch surfaces 1 to 0 (the user's request of 2026-12-20, when it went to the hidden experimental tab, ADR 0436).
-- A value set after that stays.
A.CLIENT_DEFAULTS_VERSION=1
A.OLD_CLIENT_DEFAULTS={{'mmdhl_realistic_ragdoll_finger_contact','1','0'}}
-- The experimental finger settings, still buggy (the user, 2026-12-20): fingers resting on surfaces and the physical
-- fingers (hands.lua). anatomy_ui.lua shows them on a tab of their own, hidden unless this player's
-- mmdhl_experimental_fingers is 1 or one of them is on (A.ExperimentalShown), so nobody keeps one on without seeing it.
A.EXPERIMENTAL={mmdhl_realistic_ragdoll_finger_contact=true,mmdhl_realistic_ragdoll_physical_fingers=true,mmdhl_physical_fingers_quality=true,
 mmdhl_physical_fingers_range=true,mmdhl_physical_fingers_count=true,mmdhl_physical_fingers_view=true}
A.EXPERIMENTAL_SWITCH='mmdhl_experimental_fingers'
if CLIENT then
 for _,d in ipairs(A.CLIENT_SETTINGS) do settingVars[d[1]]=CreateClientConVar(d[1],d[2],true,false,d[5],d[3],d[4]) end
 local version=CreateClientConVar('mmdhl_realistic_ragdoll_client_defaults','0',true,false,'Dynamic ragdoll collision joints: the version of the defaults your finger settings were moved to (set by the game)',0,100)
 if (tonumber(version:GetString()) or 0)<A.CLIENT_DEFAULTS_VERSION then
  for _,d in ipairs(A.OLD_CLIENT_DEFAULTS) do local c=settingVars[d[1]] if c and c:GetString()==d[2] then c:SetString(d[3]) end end
  version:SetString(tostring(A.CLIENT_DEFAULTS_VERSION))
 end
 CreateClientConVar(A.EXPERIMENTAL_SWITCH,'0',true,false,'1 shows the Experimental fingers tab of the Model Hotloader library (Physics & Performance): fingers resting on surfaces and physical fingers, still being fixed and off by default',0,1)
end
local function setting(name,default) local c=settingVars[name] local v=c and tonumber(c:GetString()) return v or default end
-- Whether the experimental finger tab shows: asked for, or one of its settings is on (the host's physical fingers, this
-- player's finger contact).
function A.ExperimentalShown()
 local c=GetConVar(A.EXPERIMENTAL_SWITCH)
 if c and c:GetBool() then return true end
 return setting('mmdhl_realistic_ragdoll_finger_contact',0)~=0 or setting('mmdhl_realistic_ragdoll_physical_fingers',0)~=0
end
-- The settings as the model takes them (factors, 1 as measured), read once a tick.
local opts={}
function A.Options()
 opts.limpness=math.Clamp(setting('mmdhl_realistic_ragdoll_limpness',50)/100,0,1)
 opts.stiffness=math.Clamp(setting('mmdhl_realistic_ragdoll_stiffness',100)/100,0,2)
 opts.damping=math.Clamp(setting('mmdhl_realistic_ragdoll_damping',100)/100,0,3)
 opts.coupling=math.Clamp(setting('mmdhl_realistic_ragdoll_coupling',100)/100,0,1)
 opts.legs=math.Clamp(setting('mmdhl_realistic_ragdoll_legs',100)/100,0,2)
 opts.arms=math.Clamp(setting('mmdhl_realistic_ragdoll_arms',100)/100,0,2)
 opts.trunk=math.Clamp(setting('mmdhl_realistic_ragdoll_trunk',100)/100,0,2)
 opts.sleep=setting('mmdhl_realistic_ragdoll_sleep',1)~=0
 opts.weights=setting('mmdhl_realistic_ragdoll_weights',1)~=0
 return opts
end
-- Earth's gravity in the units a ragdoll's physics uses (inches): the moments follow the server's gravity.
local function gravityScale() local g=gravity and gravity:GetFloat() or 600 return math.max(g,0)*IN/9.81 end
A.GravityScale=gravityScale

-- Model Hotloader ragdolls this realm simulates: the server's prop_ragdolls; a client's own client-side ones.
function A.Eligible(ent)
 if not (IsValid(ent) and ent:IsRagdoll() and mmdhl.IsMMD(ent)) then return false end
 if CLIENT and ent:EntIndex()>=0 then return false end
 -- A body the active ragdolls' engine drives is that engine's alone (active.lua, ADR 0303).
 if ent.MMDHLActive then return false end
 return ent:GetPhysicsObjectCount()==18
end

-- One plan per carrier and body masses: the bind pose and the masses are all it depends on.
local plans={}
function A.PlanFor(ent)
 local rig=mmdhl.GetRig(ent) if not istable(rig) then return nil end
 local mass,own,com,sig={},{},{},{tostring(rig.key)}
 for i=0,17 do
  local p=ent:GetPhysicsObjectNum(i) if not IsValid(p) then return nil end
  mass[i]=p:GetMass() local I=p:GetInertia() own[i]=(I.x+I.y+I.z)/3 local c=p:GetMassCenter() com[i]={c.x,c.y,c.z}
  sig[#sig+1]=string.format('%.3f/%.4f',mass[i],own[i])
 end
 local key=table.concat(sig,'|')
 local plan=plans[key]
 if plan==nil then
  local made,why=A.Setup(rig,mass,own,com)
  if not made then ErrorNoHalt('[Model Hotloader anatomy] '..tostring(why)..'\n') end
  plan=made or false plans[key]=plan
 end
 return plan or nil
end

-- Joint moments --------------------------------------------------------------------------------------------------
-- A ragdoll at rest is put to sleep. The impulses keep the physics awake, and a ragdoll lying on the world with the
-- moments on it never quite stops: its hands, feet and head keep flapping a little and it creeps against the floor's
-- friction (PoC 2026-12-01: 5-40 degrees a half second after 10 s). Rest is therefore told by how far the bodies go:
-- when for STILL_WINDOWS windows of STILL_WINDOW seconds in a row no heavy body (pelvis, spine, clavicles, upper arms,
-- forearms, thighs, calves) turns more than STILL_TURN degrees, no light one (LIGHT: head, hands, feet) more than
-- STILL_TURN_LIGHT, and the root moves less than STILL_MOVE units from where the window began, every body is put to
-- sleep (PhysObj:Sleep), which keeps the pose the moments gave it, and nothing is applied until something wakes it.
-- The heavy bodies' tighter limit keeps a sagging leg or arm from being put to sleep on its way down. A ragdoll a
-- player holds is not watched at all: it needs two still windows after it is let go (it was put to sleep at once
-- where it was let go, legs out over an edge; the user's report of 2026-12-01). The server's
-- mmdhl_realistic_ragdoll_sleep at 0 never puts a ragdoll to sleep.
-- The user's report of 2026-12-01 (round three): rest came too soon for the joints to settle and for a hanging ragdoll;
-- now four still windows (2 s), six while any body is frozen (a ragdoll hanging from it). Round three also tightened a
-- window's limits to 5 and 15 degrees and 1 unit, which let a ragdoll's last creep keep it awake: it moved over the
-- floor by itself (the user's next report, ADR 0301); round two's 8 and 20 degrees and 1.5 units again.
-- A ragdoll that has come to rest is put to sleep only together with what it touches (ADR 0416): PhysObj:Sleep on a
-- ragdoll that another awake body touches does not hold, the engine wakes it in its next step and kicks both, and two
-- stacked ragdolls put to sleep in turn kicked each other awake every 2-3 s for good (the user's report of 2026-12-17;
-- PoC: 66 of 67 sleep calls made while the other ragdoll lay awake against it, 55 to 6,700 degrees a second). So it
-- waits, its joints still on, until everything movable and awake that it touches is a ragdoll that has come to rest
-- as well, and then all of them are put to sleep in the same tick (A.RestTogether), checked every A.REST_EVERY ticks.
A.STILL_WINDOW,A.STILL_WINDOWS,A.STILL_WINDOWS_HANGING,A.STILL_TURN,A.STILL_TURN_LIGHT,A.STILL_MOVE=.5,4,6,8,20,1.5
A.REST_EVERY=6
A.LIGHT={[3]=true,[7]=true,[11]=true,[14]=true,[17]=true}
local tracked={}
local q,w,frozen,impulses={},{},{},nil
for i=0,17 do q[i]={0,0,0,1} w[i]={0,0,0} end
-- Reads the bodies into q, w and frozen; false when one is missing.
local function readBodies(ent,bodies)
 for i=0,17 do
  local p=bodies and bodies[i] or ent:GetPhysicsObjectNum(i)
  if not IsValid(p) then return false end
  frozen[i]=not p:IsMotionEnabled()
  local a=p:GetAngles() local t=q[i] t[1],t[2],t[3],t[4]=A.AngleQuat(a.p,a.y,a.r)
  local v=p:GetAngleVelocity() local o=w[i]
  o[1],o[2],o[3]=A.QRot(t[1],t[2],t[3],t[4],v.x*RAD,v.y*RAD,v.z*RAD)
 end
 return true
end
A.ReadBodies=readBodies
-- Watches how far the bodies go (q as readBodies left it): the largest turn of a heavy and of a light body (degrees)
-- and the root's move (units) since the window began. Returns whether the last STILL_WINDOWS windows stayed within the
-- limits, and whether this window has already gone past them. st.lastTurn, st.lastLight and st.lastMove keep the
-- last whole window's values.
local function watch(st,pos,dt)
 local mark=st.mark
 if not mark then
  mark={q={},t=0,turn=0,light=0,move=0,pos=pos} for i=0,17 do local c=q[i] mark.q[i]={c[1],c[2],c[3],c[4]} end
  st.mark=mark st.windows=0
  return false,false
 end
 local heavy,light=1,1
 for i=0,17 do
  local a,b=q[i],mark.q[i] local c=math.abs(a[1]*b[1]+a[2]*b[2]+a[3]*b[3]+a[4]*b[4])
  if A.LIGHT[i] then if c<light then light=c end elseif c<heavy then heavy=c end
 end
 local turn,turnLight,move=2*math.acos(math.min(1,heavy))*DEG,2*math.acos(math.min(1,light))*DEG,pos:Distance(mark.pos)
 if turn>mark.turn then mark.turn=turn end
 if turnLight>mark.light then mark.light=turnLight end
 if move>mark.move then mark.move=move end
 local moving=mark.turn>=A.STILL_TURN or mark.light>=A.STILL_TURN_LIGHT or mark.move>=A.STILL_MOVE
 mark.t=mark.t+dt
 if mark.t>=A.STILL_WINDOW then
  st.lastTurn,st.lastLight,st.lastMove=mark.turn,mark.light,mark.move
  st.windows=moving and 0 or st.windows+1
  for i=0,17 do local m,c=mark.q[i],q[i] m[1],m[2],m[3],m[4]=c[1],c[2],c[3],c[4] end
  mark.pos=pos mark.t=0 mark.turn=0 mark.light=0 mark.move=0
 end
 local needed=A.STILL_WINDOWS
 for i=0,17 do if frozen[i] then needed=A.STILL_WINDOWS_HANGING break end end
 return st.windows>=needed,moving
end
local function held(ent) return (ent.IsPlayerHolding and ent:IsPlayerHolding()) or ent:GetNW2Bool('MMDHLPhysgunHeld',false) end
-- Puts ragdoll ent (come to rest: st.ready) to sleep together with every tracked ragdoll it touches, directly or
-- through others, if each of them has come to rest too and nothing else awake and movable touches any of them (the
-- world, frozen bodies and sleeping ones do not count); returns whether it did. What touches a body is its friction
-- snapshot. A ragdoll processed later in this tick still has last tick's st.ready.
function A.RestTogether(ent,st)
 local group,queue,k={[ent]=st},{ent},1
 while k<=#queue do
  local e=queue[k] k=k+1
  local s=group[e]
  for i=0,17 do
   local p=s.bodies[i]
   for _,hit in ipairs(IsValid(p) and p.GetFrictionSnapshot and p:GetFrictionSnapshot() or {}) do
    local o=hit.Other
    if IsValid(o) and o:IsMoveable() and o:IsMotionEnabled() and not o:IsAsleep() then
     local other=o:GetEntity()
     if other~=e and not group[other] then
      local them=IsValid(other) and tracked[other]
      if not (them and them.ready) then return false end
      group[other]=them queue[#queue+1]=other
     end
    end
   end
  end
 end
 for _,s in pairs(group) do
  s.settled,s.ready,s.mark,s.apply,s.slept=true,false,nil,false,(s.slept or 0)+1
  for i=0,17 do s.bodies[i]:Sleep() end
 end
 return true
end
-- The joints inside the engine's step (ADR 0306) ------------------------------------------------------------------
-- On the server the step reaches a ragdoll through a motion controller instead of one angular impulse per body before
-- each tick. A ragdoll lying on the floor took every tick's impulses against the floor's friction and walked over it
-- with "Freeze ragdolls that have stopped" off: a steady twist between two crates walked them 7-19 units in 12 s as
-- impulses before each tick and 0.01-0.03 units inside the step (PoC run 40). A hidden entity of A.DRIVER_CLASS, one
-- per ragdoll (server only, never sent to a client, no collisions, never copied by the duplicator), owns the
-- controller and takes the ragdoll's 18 bodies; the engine calls its PhysicsSimulate for each awake body in each physics step. The
-- first call of a step works out the whole ragdoll's step (A.Step) from the bodies as they are then, and each body's
-- call returns its part as an angular acceleration in its own frame (SIM_LOCAL_ACCELERATION: the impulse turned to
-- the body's frame over its inertia, per second of the step: the speed change ApplyTorqueCenter's impulse gives). A
-- body asleep gets no call, so a still ragdoll is left asleep. The tick still reads the bodies, watches for rest and
-- says whether the step applies (st.apply). Where no such entity can be made, the impulses before each tick as before.
A.DRIVER_CLASS='mmdhl_ragdoll_joints'
A.DRIVER_MODEL='models/hunter/blocks/cube025x025x025.mdl'
local ZERO=Vector(0,0,0)
local function registerDriver()
 if A.driverRegistered then return end
 A.driverRegistered=true
 local ENT={Type='anim',Base='base_anim',Spawnable=false,AdminOnly=true,DisableDuplicator=true,DoNotDuplicate=true,
  PhysgunDisabled=true,m_tblToolsAllowed={},MMDHLSceneExcluded=true}
 function ENT:Initialize()
  self:SetModel(A.DRIVER_MODEL) self:SetNoDraw(true) self:SetNotSolid(true) self:SetMoveType(MOVETYPE_NONE) self:DrawShadow(false)
 end
 function ENT:UpdateTransmitState() return TRANSMIT_NEVER end
 -- A step that fails is not repeated for every body and step: the tick drops the ragdoll with one message.
 function ENT:PhysicsSimulate(phys,dt)
  local st=self.MMDHLJoints
  if st and st.apply and not st.failed then
   local ok,accel=pcall(A.Drive,st,phys,dt)
   if not ok then st.failed=tostring(accel) elseif accel then return accel,ZERO,SIM_LOCAL_ACCELERATION end
  end
  return ZERO,ZERO,SIM_NOTHING
 end
 scripted_ents.Register(ENT,A.DRIVER_CLASS)
end
-- One body's part of the step (nil: none). A body already served in this step means the next step has begun, and the
-- whole ragdoll's step is worked out again.
function A.Drive(st,phys,dt)
 if not (dt and dt>0) then return nil end
 local bodies=st.bodies local i
 for k=0,17 do if bodies[k]==phys then i=k break end end
 if not i then return nil end
 local accel=st.accel
 if not accel or st.served[i]==st.batch then
  st.batch=st.batch+1
  if not readBodies(st.ent,bodies) then st.apply=false return nil end
  local out=A.Step(st.plan,q,w,frozen,dt,st.stepScale,st.out,st.options,st.muscles)
  st.out=out accel=accel or {} st.accel=accel
  for k=0,17 do
   local o=out[k]
   if frozen[k] or o[1]*o[1]+o[2]*o[2]+o[3]*o[3]<=1e-12 then accel[k]=false
   else
    local p=bodies[k] local L=p:WorldToLocalVector(Vector(o[1]*DEG,o[2]*DEG,o[3]*DEG)) local I=p:GetInertia()
    accel[k]=Vector(L.x/math.max(I.x,1e-6)/dt,L.y/math.max(I.y,1e-6)/dt,L.z/math.max(I.z,1e-6)/dt)
   end
  end
 end
 st.served[i]=st.batch
 return accel[i] or nil
end
-- The driver of a ragdoll being tracked (nil where none can be made: no entity left, or the game refused it).
local function makeDriver(ent,st)
 if not (SERVER and scripted_ents and ents and ents.Create) then return nil end
 registerDriver()
 local d=ents.Create(A.DRIVER_CLASS) if not IsValid(d) then return nil end
 d:SetPos(ent:GetPos()) d:Spawn()
 st.served,st.batch,st.apply=st.served or {},st.batch or 0,false
 d.MMDHLJoints=st
 local ok=pcall(function() d:StartMotionController() for i=0,17 do d:AddToMotionController(st.bodies[i]) end end)
 if not ok then d.MMDHLJoints=nil d:Remove() return nil end
 ent:DeleteOnRemove(d)
 return d
end
local function dropDriver(ent,st)
 local d=st.driver st.driver=nil st.apply=false
 if d and IsValid(d) then d.MMDHLJoints=nil if IsValid(ent) then ent:DontDeleteOnRemove(d) end d:Remove() end
end
A.DropDriver=dropDriver
-- Drivers no ragdoll here tracks (this file loaded again, Lua's refresh): they would push their ragdoll beside the new
-- one's. Removed whenever the joints go on, before anything is tracked.
local function dropOrphans()
 if not (SERVER and ents and ents.FindByClass) then return end
 for _,d in ipairs(ents.FindByClass(A.DRIVER_CLASS)) do if IsValid(d) then d.MMDHLJoints=nil d:Remove() end end
end
-- A calm release. One model in ten has an upper arm that overlaps the chest in its bind pose. Let go of in that pose, the
-- engine pushes the two apart, 880 units a second with real segments' weights (415 with the carrier's), step after step until
-- they are clear, and the arm flies out: the hand 20 units within 0.2 s (40 models let go of, 2026-12-24, ADR 0530). So for
-- CALM_SECONDS after a ragdoll of its own was made or let go of, such a push (a body KICK faster than the whole) is brought
-- down to what a falling limb reaches by then. Nothing else is touched, and corpses are left alone: what killed them moves them.
A.CALM_SECONDS,A.CALM_KICK,A.CALM_SPEED,A.CALM_SPIN=.15,250,40,100
-- How long her muscles take to come back after it (seconds).
A.EASE=.35
local function calm(st,dt)
 st.calm=st.calm+dt
 if st.calm>A.CALM_SECONDS then st.calm=nil return end
 local bodies,total,x,y,z=st.bodies,0,0,0,0
 for i=0,17 do
  if not frozen[i] then local m,v=bodies[i]:GetMass(),bodies[i]:GetVelocity() total=total+m x,y,z=x+v.x*m,y+v.y*m,z+v.z*m end
 end
 if total<=0 then return end
 x,y,z=x/total,y/total,z/total
 local fastest=0
 for i=0,17 do
  if not frozen[i] then local v=bodies[i]:GetVelocity() local a,b,c=v.x-x,v.y-y,v.z-z fastest=math.max(fastest,a*a+b*b+c*c) end
 end
 if fastest<=A.CALM_KICK*A.CALM_KICK then return end
 st.calmed=(st.calmed or 0)+1
 local most,spin=A.CALM_SPEED+1.5*(gravity and gravity:GetFloat() or 600)*st.calm,(A.CALM_SPIN+2500*st.calm)*RAD
 for i=0,17 do
  if not frozen[i] then
   local p=bodies[i] local v=p:GetVelocity() local a,b,c=v.x-x,v.y-y,v.z-z local d=math.sqrt(a*a+b*b+c*c)
   if d>most then local f=most/d p:SetVelocityInstantaneous(Vector(x+a*f,y+b*f,z+c*f)) end
   local o=w[i] local s=math.sqrt(o[1]*o[1]+o[2]*o[2]+o[3]*o[3])
   if s>spin then local f=spin/s p:SetAngleVelocityInstantaneous(p:GetAngleVelocity()*f) o[1],o[2],o[3]=o[1]*f,o[2]*f,o[3]*f end
  end
 end
end
function A.Simulate(ent,st,dt,scale,options)
 options=options or opts
 st.apply,st.ready=false,false
 local bodies=st.bodies
 local root=bodies[0]
 if not IsValid(root) then return false end
 if st.own then
  local free=root:IsMotionEnabled()
  if free and st.free==false then st.calm=0 end
  st.free=free
  -- (Frozen all over, or by the hips alone, the rest hanging or sitting there? Only the first is a pose the bodies overlap in.)
  if not free then st.whole=not (IsValid(bodies[2]) and bodies[2]:IsMotionEnabled()) elseif st.whole==nil then st.whole=true end
 end
 -- What her muscles want (the life layer, ADR 0532; nil: nothing). While they pull she is awake and nothing counts as rest. In
 -- the moments of a calm release they wait, and after it they come from nothing: a pull there would go on top of the engine's
 -- push. (Asleep with a calm still to come she is woken all the same, or no wish would ever move her.)
 local life=mmdhl.life local muscles=life and life.Muscles and life.Muscles(ent) or nil
 if st.calm and st.whole then st.ease=0 elseif st.ease then st.ease=st.ease+dt/A.EASE if st.ease>=1 then st.ease=nil end end
 if muscles then muscles.ease=st.ease or 1 end
 st.muscles=muscles
 if root:IsAsleep() then
  -- (A wish that stands keeps nobody awake: she sleeps in the pose it gave her, and wakes when it changes.)
  if not muscles or muscles.stands then st.asleep=true return true end
  for i=0,17 do if IsValid(bodies[i]) then bodies[i]:Wake() end end
 end
 -- Woken (touched, shot, picked up): simulated again, and watched for rest anew.
 if st.asleep then st.asleep=false st.settled=false st.mark=nil end
 if not readBodies(ent,bodies) then return false end
 if st.weights then A.Bear(ent,st) end
 if st.calm then calm(st,dt) end
 if held(ent) or options.sleep==false or muscles and not muscles.stands then
  -- Held, or never put to sleep: nothing counts towards rest.
  st.settled=false st.mark=nil st.windows=0
 else
  local rest,moving=watch(st,root:GetPos(),dt)
  if st.settled then
   -- Put to sleep, but something keeps it awake: nothing is applied while it stays where it is.
   if not moving and not muscles then return true end
   st.settled=false st.mark=nil
  elseif rest then
   -- Come to rest: asleep with what it touches, or its joints stay on while it waits (A.RestTogether).
   st.ready=true
   st.restWait=(st.restWait or 0)-1
   if st.restWait<=0 then
    st.restWait=A.REST_EVERY
    if A.RestTogether(ent,st) then return true end
   end
  else st.restWait=0 end
 end
 if st.driver then
  -- The driver applies the step inside the engine's step; a driver removed (a cleanup) lets the ragdoll go, and the
  -- sweep takes it again with a new one.
  if not IsValid(st.driver) then return false end
  if st.failed then error(st.failed,0) end
  st.stepScale,st.options,st.apply=st.scale*scale,options,true
  return true
 end
 local out=A.Step(st.plan,q,w,frozen,dt,st.scale*scale,impulses,options,muscles)
 impulses=out
 for i=0,17 do
  if not frozen[i] then
   local o=out[i]
   if o[1]*o[1]+o[2]*o[2]+o[3]*o[3]>1e-12 then bodies[i]:ApplyTorqueCenter(Vector(o[1]*DEG,o[2]*DEG,o[3]*DEG)) end
  end
 end
 return true
end
-- Body weights (ADR 0298): while on, a tracked ragdoll's bodies get de Leva's segment masses (the ragdoll's total mass
-- kept), the inertias of real segments (A.Segments) times A.WEIGHT_INERTIA and damping of their own of
-- A.WEIGHT_LINEAR_DAMPING and A.WEIGHT_ANGULAR_DAMPING, since the joints damp now; the carrier's own (SCMI's mass bias,
-- twelve times the shapes' inertia, rotational damping of 3 to 9) made limbs swing slowly and stop short. Source's
-- solver wants some inertia to spare (Valve's own human ragdolls carry $inertia 10): A.WEIGHT_INERTIA is the smallest
-- factor its PoC drops and edges stayed stable with. What the bodies had is kept and put back when the setting or the
-- joints go off. On by default since ADR 0530, with limpness 50: at limpness 100, where nothing in the middle of the
-- hips' range holds them, a weighed ragdoll's thighs swung apart over an edge within seconds (PoC runs 17-19).
-- What somebody set in the ragdoll editor stays, body by body and value by value, as their joint ranges do: a weight share, an
-- inertia, a damping (the profile holds only what differs from the editor's defaults), and weights by volume altogether. The
-- other bodies share what is left of the total weight.
A.WEIGHT_INERTIA,A.WEIGHT_LINEAR_DAMPING,A.WEIGHT_ANGULAR_DAMPING=3,.1,1
local function editedValue(profile,i,field)
 if field=='massBias' and profile.massMode=='volume' then return true end
 local b=istable(profile.bodies) and profile.bodies['ValveBiped.Bip01_'..A.BODIES[i]]
 return istable(b) and b[field]~=nil
end
function A.Weigh(ent,st)
 if st.weights then return true end
 local rig=mmdhl.GetRig(ent) if not istable(rig) then return false end
 local plan=st.plan
 local seg=A.Segments(rig,plan and plan.stature) if not seg then return false end
 local profile=istable(rig.physicsOverrides) and rig.physicsOverrides or {}
 local saved,total,shares={},0,0
 for i=0,17 do
  local p=st.bodies[i] if not IsValid(p) then return false end
  local lin,ang=p:GetDamping()
  saved[i]={mass=p:GetMass(),inertia=p:GetInertia(),linear=lin,angular=ang}
  if not editedValue(profile,i,'massBias') then total=total+saved[i].mass shares=shares+seg[i].fraction end
 end
 -- (What ragdolls weigh is the player's choice too: the life layer's page.)
 local life,heavier=mmdhl.life,1 if life and life.Number then heavier=math.Clamp(life.Number('weight')/100,.5,3) total=total*heavier end
 for i=0,17 do
  local p,s,c=st.bodies[i],seg[i],saved[i]
  local m=editedValue(profile,i,'massBias') and c.mass or math.max(total*s.fraction/shares,.05)
  local k,f=m*A.WEIGHT_INERTIA,m/math.max(c.mass,1e-6)
  local I=Vector(s.perKg[1]*k,s.perKg[2]*k,s.perKg[3]*k) local lin,ang=A.WEIGHT_LINEAR_DAMPING,A.WEIGHT_ANGULAR_DAMPING
  -- The head, hands and feet keep at least the carrier's inertia (per kilogram) and damping: light enough with
  -- real segments' inertias, they shook against the floor and moved the whole body (PoC runs 24-26, ADR 0301).
  if A.LIGHT[i] then
   I=Vector(math.max(I.x,c.inertia.x*f),math.max(I.y,c.inertia.y*f),math.max(I.z,c.inertia.z*f))
   lin,ang=math.max(lin,c.linear or 0),math.max(ang,c.angular or 0)
  end
  if editedValue(profile,i,'inertia') then I=Vector(c.inertia.x*f,c.inertia.y*f,c.inertia.z*f) end
  if editedValue(profile,i,'damping') then lin=c.linear or lin end
  if editedValue(profile,i,'rotdamping') then ang=c.angular or ang end
  p:SetMass(m) p:SetInertia(I) p:SetDamping(lin,ang)
  -- (And what it has while a limb bears her: A.Bear.)
  local own=c.mass*heavier
  c.real,c.turns=m,I
  if own>m and not editedValue(profile,i,'massBias') then c.bears,c.bearing=own,Vector(c.inertia.x*heavier,c.inertia.y*heavier,c.inertia.z*heavier) else c.bears,c.bearing=m,I end
 end
 st.weights,st.bearing=saved,0
 return true
end
-- Hanging by a limb. Weighed like a real one a hand is 0.4 kg of 70, between what holds it and the whole body. The engine's solver
-- lets the joints of so light a chain stretch, and then puts each stretched body back at its parent's joint, a frozen one too: she slid
-- down 36 to 54 units until she stood on the ground (2026-12-24, eight of eight; with the carrier's own masses, as with the game's own
-- ragdolls, the hand stayed to a tenth of a unit). So while a limb bears her, frozen, in the physics gun's beam (MMDHLGrabbed,
-- carrier.lua) or tied to something (st.tied, looked at by the sweep), the bodies from there to the trunk have what the carrier gave
-- them, and a real one's mass again after it. Their damping stays: the physics gun sets its own on what it holds.
local wants={}
function A.Bear(ent,st)
 local saved=st.weights if not saved then return end
 local grabbed,tied,on=ent.MMDHLGrabbed,st.tied,0
 -- (Frozen at the trunk she does not hang by a limb.)
 if not (frozen[0] or frozen[1] or frozen[2]) then for i=3,17 do if frozen[i] or tied or i==grabbed then on=on+2^i end end end
 if on==st.bearing then return end
 st.bearing=on
 for i=3,17 do wants[i]=false end
 if on>0 then for i=3,17 do if frozen[i] or tied or i==grabbed then local b=i while b>2 do wants[b]=true b=A.PARENT[b] end end end end
 for i=3,17 do
  local c,p=saved[i],st.bodies[i]
  if (c.borne or false)~=wants[i] and IsValid(p) then
   c.borne=wants[i]
   if c.borne then p:SetMass(c.bears) p:SetInertia(c.bearing) else p:SetMass(c.real) p:SetInertia(c.turns) end
  end
 end
 local plan=A.PlanFor(ent) if plan then st.plan,st.scale=plan,plan.scale end
end
function A.Unweigh(ent,st)
 local saved=st.weights if not saved then return end
 st.weights=nil
 for i=0,17 do
  local p,s=st.bodies[i],saved[i]
  if IsValid(p) and s then p:SetMass(s.mass) p:SetInertia(s.inertia) p:SetDamping(s.linear,s.angular) end
 end
end
function A.Track(ent)
 if tracked[ent] or ent.MMDHLAnatomyFailed or not A.Eligible(ent) then return end
 local bodies={} for i=0,17 do bodies[i]=ent:GetPhysicsObjectNum(i) end
 local st={bodies=bodies}
 -- The plan from the ragdoll's own bodies first (its stature), then the weights, then the plan they give.
 st.plan=A.PlanFor(ent) if not st.plan then return end
 if A.Options().weights and A.Weigh(ent,st) then st.plan=A.PlanFor(ent) if not st.plan then A.Unweigh(ent,st) return end end
 st.scale=st.plan.scale st.ent=ent
 -- (A ragdoll of its own, not a corpse or an actor's body: its release is a calm one, and so is its first moment.)
 local who=mmdhl.Characters()[ent]
 st.own=SERVER and who~=nil and who.kind=='ragdoll'
 if st.own and ent.GetCreationTime and CurTime()-ent:GetCreationTime()<.3 then st.calm=0 end
 st.driver=makeDriver(ent,st)
 tracked[ent]=st
 A.Arm()
end
function A.Tracked() return tracked end
-- Lets go of a ragdoll at once, its bodies' own weights back and its driver gone (active.lua takes it over).
function A.Untrack(ent) local st=tracked[ent] if not st then return end if IsValid(ent) then A.Unweigh(ent,st) end dropDriver(ent,st) tracked[ent]=nil end
-- Anatomical joint ranges (ADR 0299): the physics profile a Model Hotloader ragdoll's spawn builds with (mmdhl.Spawn
-- asks). While the joints and mmdhl_realistic_ragdoll_limits are both on, the ragdoll's profile with A.HARD_LIMITS in
-- every axis the player did not set (a new build of that character, once, then cached); otherwise the options' own
-- profile, the same table, untouched. A living active NPC lends its model to a physical ragdoll.
function A.SpawnPhysics(options)
 local profile=istable(options) and options.physicsOverrides or nil
 if not (SERVER and A.active and setting('mmdhl_realistic_ragdoll_limits',1)~=0) then return profile end
 local role=options.role
 local activeNPC=mmdhl.active and mmdhl.active.active and (role=='citizen' or role=='combine')
 if role~=nil and role~='ragdoll' and not activeNPC then return profile end
 return A.WithHardLimits(profile)
end
-- mmdhl_realistic_ragdoll_report (the server's console, its host or an admin): each ragdoll the joints move, the heel
-- read from its feet (or why its feet were read as flat) and whether its bodies carry real segments' weights. It only
-- reads.
if SERVER then
 concommand.Add('mmdhl_realistic_ragdoll_report',function(ply)
  if IsValid(ply) and not (ply:IsListenServerHost() or ply:IsAdmin()) then return end
  local lines={}
  for ent,st in pairs(tracked) do
   if IsValid(ent) then
    local plan=st.plan local heel=plan and plan.heel and plan.heel[14] or 0
    local feet
    if heel>0 then feet=string.format('heels: the feet point %.0f degrees down in the bind pose',heel)
    elseif plan and plan.heelWhy then feet='feet read as flat: '..plan.heelWhy
    else feet='flat feet' end
    lines[#lines+1]=string.format('[%d] %s: %s; body weights %s',ent:EntIndex(),tostring(ent:GetModel()),feet,st.weights and 'on' or 'off')
   end
  end
  if #lines==0 then lines[1]='Dynamic ragdoll collision joints: no ragdoll is moved now.' end
  for _,l in ipairs(lines) do if IsValid(ply) and not ply:IsListenServerHost() then ply:PrintMessage(HUD_PRINTCONSOLE,l..'\n') else print(l) end end
 end)
end
-- A ragdoll whose step fails is dropped with one message, not one a tick.
local function failed(what,err) ErrorNoHalt('[Model Hotloader anatomy] '..what..': '..tostring(err)..'\n') end
local function tick()
 local dt=engine.TickInterval() local scale=gravityScale() local options=A.Options()
 for ent,st in pairs(tracked) do
  if not IsValid(ent) then dropDriver(ent,st) tracked[ent]=nil
  else
   local ok,kept=pcall(A.Simulate,ent,st,dt,scale,options)
   if not ok then failed('joints',kept) A.Unweigh(ent,st) dropDriver(ent,st) tracked[ent]=nil ent.MMDHLAnatomyFailed=true
   elseif not kept then A.Unweigh(ent,st) dropDriver(ent,st) tracked[ent]=nil end
  end
 end
 if next(tracked)==nil then A.Arm() end
end
local function sweep()
 -- A ragdoll that is no longer a Model Hotloader one is let go. A body's mass changed in place (the Weight tool): the
 -- step's inertias follow it.
 local weights=A.Options().weights
 for ent,st in pairs(tracked) do
  if not (IsValid(ent) and mmdhl.IsMMD(ent)) then if IsValid(ent) then A.Unweigh(ent,st) end dropDriver(ent,st) tracked[ent]=nil
  else
   -- The body weights setting changed: weigh or put the bodies' own values back.
   if weights and not st.weights then A.Weigh(ent,st) elseif not weights and st.weights then A.Unweigh(ent,st) end
   -- (Tied or welded to something, any limb may bear her.)
   st.tied=SERVER and istable(ent.Constraints) and next(ent.Constraints)~=nil and constraint.HasConstraints(ent) or nil
   local plan=A.PlanFor(ent)
   if not plan then dropDriver(ent,st) tracked[ent]=nil elseif plan~=st.plan then st.plan=plan st.scale=plan.scale st.settled=false st.mark=nil end
  end
 end
 for _,ent in ipairs(mmdhl.Entities()) do if not tracked[ent] then A.Track(ent) end end
 -- Physical fingers (hands.lua) run while the joints, their switch and this player's quality say so.
 if CLIENT and mmdhl.hands and mmdhl.hands.Refresh then mmdhl.hands.Refresh() end
end
-- A ragdoll came, or became something else: one the active ragdolls' engine has let go of is taken here at once.
local function appeared(ent) A.Track(ent) A.Arm() end
-- One that is a Model Hotloader ragdoll no longer is let go of (one that is removed: by the tick).
local function gone(ent) if tracked[ent] and not mmdhl.IsMMD(ent) then A.Untrack(ent) end A.Arm() end

-- Fingers (client) ----------------------------------------------------------------------------------------------
-- Fingers of ragdolls within FINGER_RANGE units are simulated each frame; contact is traced within CONTACT_RANGE
-- and only for a hand with something solid within its reach. Angles change on a bone only by more than CHANGE
-- degrees. A finger joint is stepped at least every SUBSTEP seconds.
A.FINGER_RANGE,A.CONTACT_RANGE,A.CHANGE,A.SUBSTEP,A.MAX_ACCELERATION,A.REST=1500,600,.05,1/120,30,.5
-- How often (seconds) a hand another tool posed is checked for that tool having let it go (ADR 0437), and a resting hand's
-- every bone for a tool having turned one.
A.POSED_CHECK,A.POSED_READ=.5,.1
local fingered=setmetatable({},{__mode='k'})
local zero=Angle(0,0,0)
local function anglesClose(a,p,y,r,tolerance) return math.abs(math.AngleDifference(a.p,p))<=tolerance and math.abs(math.AngleDifference(a.y,y))<=tolerance and math.abs(math.AngleDifference(a.r,r))<=tolerance end
local function boneQuat(ent,bone)
 local m=ent:GetBoneMatrix(bone) if not m then return nil end
 local a=m:GetAngles() local p=m:GetTranslation()
 return {A.AngleQuat(a.p,a.y,a.r)},{p.x*IN,p.y*IN,p.z*IN}
end
-- Puts a hand's bones back as they were when this began (if nothing else has changed them since).
local function releaseHand(ent,h)
 if not IsValid(ent) then return end
 for _,f in ipairs(h.fingers) do for k,b in ipairs(f.bones) do
  local set=f.set[k] if set and b and anglesClose(ent:GetManipulateBoneAngles(b),set[1],set[2],set[3],.5) then ent:ManipulateBoneAngles(b,zero) end
 end end
end
local function releaseAll() for ent,st in pairs(fingered) do if st then for _,h in pairs(st.hands) do if not h.posed then releaseHand(ent,h) end end end fingered[ent]=nil end end
A.ReleaseFingers=releaseAll
-- Whose a hand's fingers are now: 'ours', 'wiped' or 'posed' (ADR 0437). The server's first change to any bone of a
-- ragdoll (another add-on's eyes and face: EEER, the Eye Poser; the Finger Poser, Edit Bones) reaches each client as
-- the entity's whole manipulation table, later ones bone by bone. The table puts every bone the client turned back to
-- the server's value, zero for a finger nobody posed there (PoC 2026-12-20: one server SetEyeTarget left both hands
-- flat), and this file used to take such a hand for the Finger Poser's and leave it flat for good. A hand whose fingers read
-- zero where this set them is 'wiped' and posed again at once; a finger the server turned to another angle is another
-- tool's ('posed'), and so is the whole hand (the Finger Poser sets a whole hand). Every bone is read: a joint this set
-- near zero (a straight finger) would not tell a wipe from its first bone alone.
local function handState(ent,h)
 local state='ours'
 for _,f in ipairs(h.fingers) do
  for k,b in ipairs(f.bones) do
   local set=f.set[k]
   if set then
    local a=ent:GetManipulateBoneAngles(b)
    if not anglesClose(a,set[1],set[2],set[3],.5) then
     if anglesClose(a,0,0,0,.01) then state='wiped' else return 'posed' end
    end
   end
  end
 end
 return state
end
A.HandState=handState
-- The same of a resting hand, which is asked in every frame, for a server's update is to be mended at once (ADR 0437; it comes
-- after this Think and before the picture, so the first one of a ragdoll is seen for one frame, however the bones are read:
-- 12 of 12 on 2026-12-24). That update puts back every bone at once, so the one that was turned furthest tells of it (none of
-- them turned: nothing to be seen). What another tool turned shows at once by itself; that the hand is the tool's now is read
-- some times a second, by one ragdoll sooner and by another later.
local function restingState(ent,h,now)
 if now>=(h.readAt or 0) then h.readAt=now+A.POSED_READ*(1+ent:EntIndex()%8/8) return handState(ent,h) end
 if h.tells==nil then
  local most=0 h.tells=false
  for _,f in ipairs(h.fingers) do for k,b in ipairs(f.bones) do
   local set=f.set[k] local turned=set and math.abs(set[1])+math.abs(set[2])+math.abs(set[3]) or 0
   if turned>most then most=turned h.tells,h.told=b,set end
  end end
 end
 local set=h.told
 if h.tells and not anglesClose(ent:GetManipulateBoneAngles(h.tells),set[1],set[2],set[3],.5) then return handState(ent,h) end
 return 'ours'
end
-- A posed hand is the other tool's until it lets every finger go back to zero (the Finger Poser's reset).
local function released(ent,h)
 for _,f in ipairs(h.fingers) do for _,b in ipairs(f.bones) do
  if b and not anglesClose(ent:GetManipulateBoneAngles(b),0,0,0,.01) then return false end
 end end
 return true
end
-- Lets one entity's fingers go: another driver takes them (the Dynamic Active Ragdoll's active_hands.lua, for a body
-- its engine moves). What this set is put back and the entity forgotten, so it is set up afresh once it is this
-- file's again.
function A.LetFingers(ent)
 local st=fingered[ent]
 if st then for _,h in pairs(st.hands) do if not h.posed then releaseHand(ent,h) end end end
 fingered[ent]=nil
end
-- The fingers need the rig's wrist and size only, not the bodies (a server ragdoll has none on a client).
local rigPlans={}
local function rigPlan(rig)
 local plan=rigPlans[rig.key or rig]
 if plan==nil then plan=A.Setup(rig) or false rigPlans[rig.key or rig]=plan end
 return plan or nil
end
local function setupHands(ent)
 local rig=mmdhl.GetRig(ent) if not istable(rig) then return false end
 local plan=rigPlan(rig)
 if not plan then fingered[ent]=false return false end
 local st={plan=plan,hands={}}
 for _,side in ipairs({1,-1}) do
  local hand=A.SetupHand(rig,side,plan.stature)
  local handBone=hand and ent:LookupBone(hand.handBone)
  local forearmBone=ent:LookupBone('ValveBiped.Bip01_'..(side>0 and 'L_' or 'R_')..'Forearm')
  local upperBone=ent:LookupBone('ValveBiped.Bip01_'..(side>0 and 'L_' or 'R_')..'UpperArm')
  if hand and handBone and forearmBone and upperBone then
   local h={model=hand,side=side,hand=handBone,forearm=forearmBone,upper=upperBone,fingers={},posed=false}
   for n,f in ipairs(hand.fingers) do
    local bones={} for k,c in ipairs(f.chain) do bones[k]=ent:LookupBone(c.bone) end
    local finger={model=f,bones=bones,theta={0,0,0},omega={0,0,0},targets={},seg={},set={}}
    for k,b in ipairs(bones) do
     -- A bone the model lacks: this hand stays as it is. Posed by something else (the Finger Poser, another add-on):
     -- that tool's until its fingers are back at zero (ADR 0437).
     if not b then h.failed=true elseif not anglesClose(ent:GetManipulateBoneAngles(b),0,0,0,.01) then h.posed=true end
    end
    h.fingers[n]=finger
   end
   st.hands[side]=h
  end
 end
 fingered[ent]=st
 return true
end
local trace,lineTrace={mask=MASK_SOLID},{mask=MASK_SOLID}
local function stepHand(ent,st,h,dt,contact,curl)
 local hq,hp=boneQuat(ent,h.hand) if not hq then return end
 -- Only the hand that reacts needs to leave rest. The existing solver still owns the fingers.
 local life=mmdhl.life
 local cue=life and life.FingerCue and life.FingerCue(ent,h.side)
 if cue then h.still=0 end
 -- A new finger curl setting moves a resting hand's fingers too.
 if h.curl~=curl then h.curl=curl h.still=0 end
 -- A hand that has not moved for A.REST seconds, with its fingers settled, is left as it is until it moves.
 if h.lastPos and h.lastQ then
  local d=(hp[1]-h.lastPos[1])^2+(hp[2]-h.lastPos[2])^2+(hp[3]-h.lastPos[3])^2
  local c=math.abs(hq[1]*h.lastQ[1]+hq[2]*h.lastQ[2]+hq[3]*h.lastQ[3]+hq[4]*h.lastQ[4])
  local settled=true
  for _,f in ipairs(h.fingers) do for k=1,3 do if math.abs(f.omega[k])>1 then settled=false end end end
  if d<1e-6 and c>.99999 and settled then h.still=(h.still or 0)+dt else h.still=0 end
  h.lastQ=hq
  if h.still>A.REST then h.lastPos=hp h.lastVel={0,0,0} return false end
 else h.lastQ=hq end
 local fq,uq=boneQuat(ent,h.forearm),boneQuat(ent,h.upper) if not (fq and uq) then return end
 local extension=-(A.JointAngle(st.plan,h.side>0 and 7 or 11,fq,hq,'flex') or 0)
 local supination=A.JointAngle(st.plan,h.side>0 and 6 or 10,uq,fq,'sup') or 0
 -- What the fingers feel: gravity less the hand's own acceleration (m/s2, world), smoothed.
 local g=gravityScale()*9.81
 local ax,ay,az=0,0,0
 if h.lastPos and h.lastVel and dt>0 then
  local vx,vy,vz=(hp[1]-h.lastPos[1])/dt,(hp[2]-h.lastPos[2])/dt,(hp[3]-h.lastPos[3])/dt
  ax,ay,az=(vx-h.lastVel[1])/dt,(vy-h.lastVel[2])/dt,(vz-h.lastVel[3])/dt
  local l=math.sqrt(ax*ax+ay*ay+az*az) if l>A.MAX_ACCELERATION then ax,ay,az=ax/l*A.MAX_ACCELERATION,ay/l*A.MAX_ACCELERATION,az/l*A.MAX_ACCELERATION end
  h.lastVel={vx,vy,vz}
 elseif h.lastPos and dt>0 then h.lastVel={(hp[1]-h.lastPos[1])/dt,(hp[2]-h.lastPos[2])/dt,(hp[3]-h.lastPos[3])/dt} end
 h.lastPos=hp
 local s=h.accel or {0,0,0} local k=math.min(1,dt*20)
 s[1],s[2],s[3]=s[1]+(ax-s[1])*k,s[2]+(ay-s[2])*k,s[3]+(az-s[3])*k h.accel=s
 local gx,gy,gz=-s[1],-s[2],-g-s[3]
 local stiffnessScale=gravityScale()*(st.plan.stature/1.75)^4
 local steps=math.max(1,math.ceil(dt/A.SUBSTEP)) local sub=dt/steps
 -- Something solid within the hand's reach (one box test), every other frame, before any finger is traced.
 local near=false
 h.contactTurn=not h.contactTurn
 if contact and h.contactTurn then
  local r=6 local c=Vector(hp[1]/IN,hp[2]/IN,hp[3]/IN)
  trace.start=c trace.endpos=c trace.mins=Vector(-r,-r,-r) trace.maxs=Vector(r,r,r) trace.filter=ent
  local result=util.TraceHull(trace) near=result.Hit or result.StartSolid
 end
 for _,f in ipairs(h.fingers) do
  A.FingerTargets(f.model,extension,supination,f.targets,curl)
  if cue then
   for k,c in ipairs(f.model.chain) do
    local delta=life.FingerDelta(cue,f.model.index,k)
    f.targets[k]=math.Clamp(f.targets[k]+delta,c.lo-c.bindFlex,c.hi-c.bindFlex)
   end
  end
  for _=1,steps do A.FingerStep(f.model,hp,hq,f.theta,f.omega,f.targets,gx,gy,gz,stiffnessScale,sub,f.seg) end
  -- A finger's segments are traced only when a line from its base to its tip meets something.
  local seg=near and A.FingerPose(f.model,hp,hq,f.theta,f.seg)
  if seg then
   local a,b=seg[1],seg[#seg]
   lineTrace.start=Vector(a[1]/IN,a[2]/IN,a[3]/IN) lineTrace.endpos=Vector(b[8]/IN,b[9]/IN,b[10]/IN) lineTrace.filter=ent
   if not util.TraceLine(lineTrace).Hit then seg=nil end
  end
  if seg then
   for i=1,#f.model.chain do
    local t=seg[i]
    lineTrace.start=Vector(t[1]/IN,t[2]/IN,t[3]/IN) lineTrace.endpos=Vector(t[8]/IN,t[9]/IN,t[10]/IN) lineTrace.filter=ent
    local tr=util.TraceLine(lineTrace)
    if tr.Hit and not tr.StartSolid then
     local n=tr.HitNormal
     local turn=A.ContactCorrection(seg,f.model,i,tr.Fraction,n.x,n.y,n.z)
     if turn~=0 then
      f.theta[i]=f.theta[i]+turn
      if (turn>0 and f.omega[i]<0) or (turn<0 and f.omega[i]>0) then f.omega[i]=0 end
      seg=A.FingerPose(f.model,hp,hq,f.theta,f.seg)
     end
    end
   end
  end
 end
end
local function forget(h) for _,f in ipairs(h.fingers) do for k in pairs(f.set) do f.set[k]=nil end end end
local function applyHand(ent,h)
 -- Changed by another tool since this set it: the hand is that tool's now, and what this set on its other bones goes
 -- back to zero, so the hand shows the tool's pose alone (the server sends only the bones it changes, once it has a
 -- table: a bone the tool leaves straight would keep this file's curl). Put back to the server's zero: posed again,
 -- every bone (handState).
 local state=handState(ent,h)
 if state=='posed' then releaseHand(ent,h) forget(h) h.posed=true h.checkAt=RealTime()+A.POSED_CHECK return end
 if state=='wiped' then forget(h) end
 for _,f in ipairs(h.fingers) do
  for k,c in ipairs(f.model.chain) do
   local b=f.bones[k] local set=f.set[k]
   if b then
    local a=c.axis local x,y,z,ww=A.QAxis(a[1],a[2],a[3],f.theta[k]*RAD)
    local p,yw,r=A.QuatAngles(x,y,z,ww)
    if not set or math.abs(p-set[1])+math.abs(yw-set[2])+math.abs(r-set[3])>A.CHANGE then
     ent:ManipulateBoneAngles(b,Angle(p,yw,r)) f.set[k]={p,yw,r} h.tells=nil
    end
   end
  end
 end
end
local lastFrame
local function fingers()
 -- This player's finger settings: off puts back every finger this posed.
 if setting('mmdhl_realistic_ragdoll_fingers',1)==0 then if next(fingered) then releaseAll() end lastFrame=nil return end
 local curl=math.Clamp(setting('mmdhl_realistic_ragdoll_finger_curl',100)/100,0,1.5)
 local touch=setting('mmdhl_realistic_ragdoll_finger_contact',0)~=0
 local now=RealTime() local dt=math.Clamp(now-(lastFrame or now),0,.1) lastFrame=now
 if dt<=0 then return end
 local eye=EyePos()
 -- (The fingers of a body the Dynamic Active Ragdoll's engine moves are that feature's: active_hands.lua.)
 local theirs=mmdhl.active and mmdhl.active.Hands
 for _,ent in ipairs(mmdhl.Entities()) do
  -- (The fingers of a ragdoll whose hands the natives simulate are hands.lua's.)
  if ent:IsRagdoll() and not mmdhl.PresentationSuppressed(ent) and not (theirs and theirs.Holds(ent)) and not (mmdhl.hands and mmdhl.hands.Holds and mmdhl.hands.Holds(ent)) then
   local d=eye:DistToSqr(ent:GetPos())
   if d<A.FINGER_RANGE*A.FINGER_RANGE then
    local st=fingered[ent]
    if st==nil and setupHands(ent) then st=fingered[ent] end
    if st then
     local contact=touch and d<A.CONTACT_RANGE*A.CONTACT_RANGE
     for _,h in pairs(st.hands) do
      -- Another tool's hand is this file's again once that tool has put every finger back to zero.
      if h.posed and not h.failed and now>=(h.checkAt or 0) then
       h.checkAt=now+A.POSED_CHECK
       if released(ent,h) then h.posed=false h.still=0 forget(h) end
      end
      if not (h.posed or h.failed) then
       local ok,moved=pcall(stepHand,ent,st,h,dt,contact,curl)
       if not ok then failed('fingers',moved) h.failed=true
       -- A resting hand is not stepped, but a server's update may still have put its fingers back (handState).
       elseif moved~=false or restingState(ent,h,now)~='ours' then local applied,err=pcall(applyHand,ent,h) if not applied then failed('fingers',err) h.failed=true end end
      end
     end
    end
   end
  end
 end
end

-- What runs ---------------------------------------------------------------------------------------------------------
-- Nothing without somebody to run it for (ADR 0529): the tick while a ragdoll's joints are moved here, the sweep while a
-- Model Hotloader ragdoll is here, and on a client the fingers while one is on this screen. Looked at whenever a
-- character comes, changes or goes, a ragdoll is taken, or the tick finds none left.
local withJoints={ragdoll=true,corpse=true,body=true}
local running={tick=false,sweep=false,fingers=false,asked=false}
local function ragdollHere() for _,who in pairs(mmdhl.Characters()) do if withJoints[who.kind] then return true end end return false end
-- Whether the tick, the sweep and the fingers are wanted now.
local function wanted()
 if not A.active then return false,false,false end
 local moving,here=next(tracked)~=nil,ragdollHere()
 return moving,here or moving,CLIENT and here
end
local function start()
 running.asked=false
 local moving,sweeping,fingering=wanted()
 if moving and not running.tick then running.tick=true hook.Add('Tick','MMDHL.Anatomy',tick) end
 if sweeping and not running.sweep then
  running.sweep=true timer.Create('MMDHL.AnatomySweep',1,0,sweep)
  -- The physical fingers (hands.lua) run by the sweep's word: they begin and rest with it.
  if CLIENT and mmdhl.hands and mmdhl.hands.Refresh then mmdhl.hands.Refresh() end
 end
 if fingering and not running.fingers then running.fingers=true lastFrame=nil hook.Add('Think','MMDHL.AnatomyFingers',fingers) end
end
-- What nobody needs any more goes at once. What is needed comes from a zero timer: whoever asks may be running inside the
-- very event (the active ragdolls' Tick puts a body down), and a hook added to an event while the game calls it can make the
-- game leave another one out or call it twice.
function A.Arm()
 local moving,sweeping,fingering=wanted()
 if running.tick and not moving then running.tick=false hook.Remove('Tick','MMDHL.Anatomy') end
 if running.sweep and not sweeping then
  running.sweep=false timer.Remove('MMDHL.AnatomySweep')
  if CLIENT and mmdhl.hands and mmdhl.hands.Stop then mmdhl.hands.Stop() end
 end
 if running.fingers and not fingering then running.fingers=false hook.Remove('Think','MMDHL.AnatomyFingers') end
 if not running.asked and (moving and not running.tick or sweeping and not running.sweep or fingering and not running.fingers) then
  running.asked=true timer.Simple(0,start)
 end
end
-- The switch ------------------------------------------------------------------------------------------------------
function A.SetActive(on)
 on=on==true
 if on==A.active then return end
 A.active=on
 if on then
  if SERVER then dropOrphans() end
  hook.Add('MMDHLCharacterAppeared','MMDHL.Anatomy',appeared) hook.Add('MMDHLCharacterChanged','MMDHL.Anatomy',appeared) hook.Add('MMDHLCharacterGone','MMDHL.Anatomy',gone)
  -- Whoever is here already.
  for ent in pairs(mmdhl.Characters()) do A.Track(ent) end
 else
  for _,event in ipairs({'MMDHLCharacterAppeared','MMDHLCharacterChanged','MMDHLCharacterGone'}) do hook.Remove(event,'MMDHL.Anatomy') end
  for ent,st in pairs(tracked) do if IsValid(ent) then A.Unweigh(ent,st) end dropDriver(ent,st) tracked[ent]=nil end
  if CLIENT then releaseAll() end
 end
 A.Arm()
end
if SERVER then
 util.AddNetworkString('mmdhl_anatomy')
 cvars.AddChangeCallback('mmdhl_realistic_ragdoll',function(_,_,value)
  local on=(tonumber(value) or 0)~=0
  A.SetActive(on)
  net.Start('mmdhl_anatomy') net.WriteBool(on) net.Broadcast()
 end,'MMDHL.Anatomy')
 A.SetActive(switch:GetBool())
else
 -- A replicated value runs no change callback on a client: the server says so, and the value is read once the
 -- client has it (the first entity).
 net.Receive('mmdhl_anatomy',function() A.SetActive(net.ReadBool()) end)
 hook.Add('InitPostEntity','MMDHL.Anatomy',function() hook.Remove('InitPostEntity','MMDHL.Anatomy') A.SetActive(switch:GetBool()) end)
 if IsValid(LocalPlayer()) then A.SetActive(switch:GetBool()) end
end
