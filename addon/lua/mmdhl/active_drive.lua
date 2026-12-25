-- The Dynamic Active Ragdoll's driven body (ADR 0310). The server's, and only while the switch is on (active.lua
-- includes this file and calls it; nothing here runs by itself).
--
-- Until the fourth round the ragdoll that shows a body the engine moves was placed where the engine had it, with
-- its motion and its collisions off: the engine's own world (a patch of sampled ground, boxes on the walls) was all
-- that stopped it, and whatever that world did not have, a railing, a loose prop, a stair's edge, the floor under a
-- body that lay, the body went through (the user's report of 2026-12-02 on the third round). And the physics gun had
-- nothing to hold: it pulled the engine's body by a spring.
--
-- Now the ragdoll is a simulated one, the game's own, with its motion and its collisions on (mmdhl_active_ragdoll_drive,
-- on by default; 0 places it as before):
--  * every tick the game's 18 bodies are read as the game's physics left them and handed to the engine (the module's
--    Sync): the engine keeps its own state wherever the game did what was asked, and takes the game's where it did
--    not: a body the map, a prop, a player, a vehicle or the range of one of the game's joints stopped or pushed,
--    one a tool holds. What it takes is what it keeps of a body: where the hips are and how they move, and how
--    every body is turned and spins;
--  * the engine steps that one tick from there (the module's Step: its muscles, its joints, its own world);
--  * and what its step made of the body is the motion each of the game's bodies is given for the game's next step
--    (the module's Lead; D.After): a velocity and a spin, never a place. The spin turns each body to where the
--    engine has it, the hips' velocity takes them to their place, and every other body's velocity is the one its
--    joint in the game has, so what is asked is always a motion the game's joints allow. The game's physics does
--    the rest.
-- The engine's gravity is in those motions, so the game's own is off for the bodies meanwhile, and so is their
-- damping; they weigh what the engine's parts weigh. All of it is put back when the engine lets the body go (D.End).
-- What the bodies meet is told by the game (PhysicsCollide; D.Collide) and taken by active.lua each tick: a prop
-- that hits hard hurts, a long fall hurts.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local D=M.Drive or {} M.Drive=D

-- The fastest the hips are sent (inches a second) and a body is turned (degrees a second); the fastest a joint the
-- game has let come apart is drawn together and the hips are put right (inches a second); and the fastest a body
-- is turned to where the engine put its pose right, over the motion it had (degrees a second: an elbow pulled onto
-- its hinge at a takeover shows as a turn of a quarter of a second, not as a jump). The module's Lead.
D.MOST_V,D.MOST_W,D.CLOSE_V,D.SETTLE_W=1200,2400,30,360
-- The least change of a body's velocity (inches a second) and spin (degrees a second) by the game's physics that
-- the engine is told of, and how near where it was sent (inches, degrees) a body is where it was sent. The gates are
-- next to nothing: a body the game left alone comes back with the very numbers it was given, and what the game's
-- own joints do to two bodies they do to both, a little to the heavy one and much to the light one: with a gate
-- that passed only the light one's, every such nudge was a push on the whole body from nowhere (the first PoC run: a
-- body that stood wandered off, a step every second).
D.GATE_V,D.GATE_W,D.SAME_PLACE,D.SAME_TURN=.05,.5,.02,.1
-- The game's flag for a physics object that meets none of its own entity's (FVPHYSICS_NO_SELF_COLLISIONS).
D.NO_SELF=32768
-- And the fastest the hips are taken and a body is turned to a pose that is not the engine's own physics (a
-- get-up's clip, a blend): as fast as a body moves in one, and no faster. Sent at the first speeds, a foot whose
-- place in the clip lay behind a frozen plate was through the plate in one tick (18 units a tick; the second PoC
-- run).
D.TRACK_V,D.TRACK_W=260,520
-- How soon a body is to be where a get-up's clip has it (seconds, never under a tick). Told to be there in the very next
-- tick, it shook against all it touched, the floor under a hand or a knee: pushed back in one tick, thrown forward in the
-- next. Ten ticks later it goes as smoothly as the clip and trails it by as much, which nobody sees (a quarter of the
-- shaking of three or four ticks; as many get-ups end on their feet). Once it stands the trail is drawn in over the
-- first half of the blend to its standing pose: not in one tick, and not so late that the engine takes over a body
-- still on its way.
D.TRACK_SOON=.08
function D.Soon(st,now,dt)
 if st.phase=='rise' then return math.max(dt,D.TRACK_SOON) end
 if st.phase=='react' and st.blendAt and (st.blendFor or 0)>0 then return math.max(dt,D.TRACK_SOON*(1-2*(now-st.blendAt)/st.blendFor)) end
 return dt
end
-- The physics gun's hold (active.lua): the body it has is given, after the engine's word, the velocity that takes
-- the held point to the gun's: D.HOLD_RATE of the way a second, no faster than D.HOLD_MOST (or than the pace
-- active.lua asks for meanwhile, st.drag.most: a character on its feet is drawn at a pace it has a chance at), and
-- D.HOLD_SPIN of the spin it has (a thing the gun holds does not turn freely).
D.HOLD_RATE,D.HOLD_MOST,D.HOLD_SPIN=14,1200,.5
-- Linear speed/acceleration in Source units and angular speed/acceleration in degrees.
D.CARRY_SPEED,D.CARRY_ACCEL=360,1200
D.ROTATE_SPEED,D.ROTATE_ACCEL=240,720
-- And the body the gun holds weighs D.GRIP_SHARE of the character (the engine's parts' weights), or what it weighs
-- when that is more, until the gun lets go (D.Grip, D.Ungrip): the game's joints draw the rest of the body after it
-- instead of drawing it back. A hand of a third of a kilogram on a body of 54 was 1.2 m from the beam's end it was
-- carried by, and a character drawn by its hand had it up to 0.7 m behind; at a fifth of the body both were within
-- 0.11 m, and every other body within 0.06 (the module's trials against a made-up game with joints).
D.GRIP_SHARE=.2
-- Held by a hand or a forearm all of a body hangs from its upper arm and its collarbone, which have next to no inertia of their
-- own (0.0003 kg m2 about their length): they whirled in their joints, at 66 ticks at 5,000 degrees a second and more while
-- she was lifted. So the arm between the held part and the chest has at least this share of the grip's inertia. (A leg's
-- bones are heavy enough.)
D.CHAIN_SHARE=.05
-- How far a head tips to either side to be upright while its body is not (degrees).
D.NECK_ROLL=32
-- What the neck of a body that is carried can do beside bearing its head's weight (degrees a second, a second), and how far
-- from the end of its range its goal stays (degrees). With the 1,200 of a neck that only looks about, and no weight borne,
-- the head sank onto its stop and stayed there: in the game the face of one held by its hand looked 70 degrees down, however
-- much it meant to look at who held it.
D.NECK_HOLDS=4000
D.NECK_ROOM=9
-- What the bodies met since the last tick (active.lua takes and empties it), at most D.MOST_TOUCHES.
D.touches=D.touches or {}
D.MOST_TOUCHES=96

function D.On() return K.setting('drive',1)~=0 end

function D.LegMode()
 return math.Clamp(math.floor(K.setting('leg_self_collision',M.LEG_INTERNAL)),M.LEG_OFF,M.LEG_INTERNAL)
end

-- With internal legs, the native balance task keeps its own contact set. A
-- custom upper-body collision table still belongs to Source.
local nativeLegParts=0x7e -- Delirium parts 1 through 6
local function hostMask(st,mode)
 if mode==M.LEG_INTERNAL and not st.noSelf then
  local authored=st.rig.physicsOverrides and st.rig.physicsOverrides.collisions
  return authored and bit.band(st.sourceMask,bit.bnot(nativeLegParts)) or 0
 end
 return st.sourceMask
end

local function flagLegs(st,enabled,hosted)
 for i=12,17 do
  local p=st.bodies[i]
  if IsValid(p) then
   local off=not enabled or (hosted and st.noSelf) or (not hosted and st.legOriginal[i])
   if p:HasGameFlag(D.NO_SELF)~=(off==true) then
    if off then p:AddGameFlag(D.NO_SELF) else p:ClearGameFlag(D.NO_SELF) end
    p:RecheckCollisionFilter();p:Wake()
   end
  end
 end
 if IsValid(st.ent) then st.ent:CollisionRulesChanged() end
end

local restoringLegs={}
function D.LegContacts(st,mode,contactRecovery)
 if mode~=M.LEG_SOURCE and not contactRecovery then
  st.separationNormal=nil st.separationUntil=nil st.separationMotion=nil
 end
 local previous=restoringLegs[st.ent]
 if previous then st.legOriginal=previous.legOriginal;st.legEnabled=false;restoringLegs[st.ent]=nil end
 if not st.legOriginal then
  st.legOriginal={}
  for i=12,17 do local p=st.bodies[i];if IsValid(p) then st.legOriginal[i]=p:HasGameFlag(D.NO_SELF) end end
 end
 local profile=st.rig.physicsOverrides and st.rig.physicsOverrides.collisions
 if profile and profile.mode=='none' then mode=M.LEG_OFF end
 -- Wait for two clear samples before handing intersecting bodies to Source.
 local now=CurTime()
 if mode==M.LEG_SOURCE and st.legEnabled==false and D.LegsIntersect(st) then
  st.legClearAt=nil st.legCheckAt=now+.08
  mode=M.LEG_OFF
 elseif mode==M.LEG_SOURCE and st.legCheckAt and not st.legClearAt then
  st.legClearAt=now st.legCheckAt=now+2*engine.TickInterval()
  mode=M.LEG_OFF
 else
  st.legClearAt=nil st.legCheckAt=nil
 end
 if mode==M.LEG_SOURCE then
  st.legRefilterAt=nil
 elseif st.host and st.legEnabled then
  st.legRefilterAt=now+2*engine.TickInterval()
 end
 st.legMode=mode
 st.legEnabled=mode==M.LEG_SOURCE -- actual contacts on the Source physics objects
 if st.sourceMask then
  local mask=hostMask(st,mode)
  if st.host and st.sync and st.selfParts~=mask then K.N.Host(st.id,true,mask) end
  st.selfParts=mask
 end
 if st.id then K.N.LegContacts(st.id,mode~=M.LEG_OFF) end
 st.contactsAt=nil st.legNormals=nil
 flagLegs(st,st.legEnabled,st.host)
 st.footContact=nil st.footRecoveredAt=nil st.footLiftUntil=nil st.footStandZ=nil
end

function D.ReleaseLegs(st)
 if st.legOriginal and IsValid(st.ent) and M.active and st.legEnabled==false and D.LegsIntersect(st) then
  -- A released Source ragdoll can still have crossed legs. Keep its saved
  -- flags until the overlapping hulls clear, without moving the body.
  restoringLegs[st.ent]={ent=st.ent,bodies=st.bodies,rig=st.rig,legOriginal=st.legOriginal,legCheckAt=CurTime()+.1}
 elseif st.legOriginal then
  flagLegs(st,true,false)
 end
 st.legOriginal=nil st.legMode=nil st.legEnabled=nil st.legCheckAt=nil st.legClearAt=nil st.legRefilterAt=nil
end
local function asleep(p) return IsValid(p) and p:IsAsleep() end
function D.RestorePendingLegs(now)
 for ent,st in pairs(restoringLegs) do
  if not IsValid(ent) then restoringLegs[ent]=nil
  elseif not now then flagLegs(st,true,false);st.legOriginal=nil;restoringLegs[ent]=nil
  elseif now>=st.legCheckAt then
   -- (A corpse that sleeps lies as it lay: nothing to look at until something wakes it.)
   if not asleep(st.bodies[12]) and not D.LegsIntersect(st) then flagLegs(st,true,false);st.legOriginal=nil;restoringLegs[ent]=nil
   else st.legCheckAt=now+.25 end
  end
 end
end

-- Arms that were inside the body when it was given back: each meets it again once it is clear of it. (all: at once,
-- without a look: the body is taken again, or everything is let go.)
local restoringArms={}
function D.ArmLater(st,i)
 local r=restoringArms[st.ent] or {bodies=st.bodies,rig=st.rig,arms={}} restoringArms[st.ent]=r
 r.arms[i]=true r.checkAt=CurTime()+.12
end
function D.RestorePendingArms(now,ent)
 for e,st in pairs(restoringArms) do
  if ent==nil or e==ent then
   if not IsValid(e) then restoringArms[e]=nil
   elseif not now or now>=st.checkAt then
    st.checkAt=(now or 0)+.12
    local at
    for i in pairs(st.arms) do
     local p=st.bodies[i]
     if not IsValid(p) then st.arms[i]=nil
     elseif not now then p:ClearGameFlag(D.NO_SELF) p:RecheckCollisionFilter() st.arms[i]=nil
     elseif not asleep(p) then
      at=at or D.Places(st)
      if not D.ArmIntersects(st,i,at) then p:ClearGameFlag(D.NO_SELF) p:RecheckCollisionFilter() st.arms[i]=nil end
     end
    end
    if next(st.arms)==nil then restoringArms[e]=nil end
   end
  end
 end
end

local seen,cmd={},{}
local vec=Vector()

-- What the game says of a collision of one of a driven body's 18 bodies.
function D.Collide(st,data)
 local list=D.touches
 if (st.id and not st.host) or st.dead or st.corpse then return end
 local other=data.HitEntity
 if other==st.ent then return end
 local index
 local ours=data.PhysObject
 for i=0,17 do if st.bodies[i]==ours then index=i break end end
 if index==nil then return end
 local world=not IsValid(other) or other:IsWorld()
 local theirs=data.HitObject
 local was,now,own=data.TheirOldVelocity,data.TheirNewVelocity,data.OurOldVelocity
 if not world and st.shotMotion and was and was:LengthSqr()>20^2 then
  -- A moving platform or a prop transferring momentum is a fresh external input.
  if not IsValid(theirs) or not theirs:IsMotionEnabled() or (now and was:Distance(now)*theirs:GetMass()>80) then st.shotMotion=nil end
 end
 -- A foot can land first or swing fast on a stationary character. Only the former carries the
 -- body's momentum. Project on the contact normal so a glancing scrape is not a wall hit.
 local normal=data.HitNormal
 local function closing(v)
  if not v then return 0 end
  local relative=was and v-was or v
  return normal and math.abs(relative:Dot(normal)) or relative:Length()
 end
 local hips=st.bodies[0]
 local speed=math.max(closing(st.travel),IsValid(hips) and closing(hips:GetVelocity()) or 0,index<=3 and closing(own) or 0)
 local still=world or (IsValid(theirs) and not theirs:IsMotionEnabled())
 -- Rest contacts from the first actor must not exhaust the queue before another actor lands.
 if still and speed<=M.FALL_SPEED then return end
 local touch={st=st,index=index,other=other,world=world,still=still,mass=(not world and IsValid(theirs)) and theirs:GetMass() or 0,
  speed=data.Speed or 0,own=speed,floor=not normal or math.abs(normal.z)>.6,
  pos=Vector(data.HitPos),was=was and Vector(was) or Vector(),now=now and Vector(now) or (was and Vector(was) or Vector())}
 if still then
  if not st.contact or touch.own>st.contact.own then st.contact=touch end
 elseif #list<D.MOST_TOUCHES then list[#list+1]=touch end
end
function D.Watch(st)
 if not st.collide then st.collide=st.ent:AddCallback('PhysicsCollide',function(_,data) D.Collide(st,data) end) end
end
function D.Unwatch(st)
 if st.collide and IsValid(st.ent) then st.ent:RemoveCallback('PhysicsCollide',st.collide) end
 st.collide=nil st.contact=nil
end

-- The game's physics has the body from here on. Returns true, or false and why.
function D.Begin(st)
 local N=K.N
 local ent=st.ent
 D.RestorePendingArms(nil,ent)
 local profile=st.rig.physicsOverrides
 local mode=profile and profile.collisions and profile.collisions.mode
 st.noSelf=mode=='none'
 st.selfPairs=nil
 if mode=='custom' then
  st.selfPairs={}
  for _,pair in ipairs(profile.collisions.pairs or {}) do
   local i,j=pair[1],pair[2]
   st.selfPairs[math.min(i,j)*18+math.max(i,j)]=true
  end
 end
 -- Source owns pairs whose bodies have authored contact here. The upper arms
 -- and clavicles touch the shoulder hulls at bind on the default carrier.
 local mask=0
 for part,body in pairs(M.BODY_OF_PART) do
  if mode~=nil or body<=3 or body==6 or body==7 or body>=10 then mask=mask+2^part end
 end
 st.sourceMask=mask
 st.selfParts=hostMask(st,st.legMode)
 st.footContact=nil st.footRecoveredAt=nil st.footLiftUntil=nil st.footStandZ=nil
 local ok,count=N.Host(st.id,true,st.selfParts)
 if not ok then return false,count end
 if type(count)~='number' then N.Host(st.id,false) return false,'the native module needs hosted self-contact support' end
 local keep=st.keep or {} st.keep=keep
 local masses=st.bind.masses
 local centres=st.centres or {} st.centres=centres
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) then
   if not keep[i] then
    local linear,angular=p:GetDamping()
    keep[i]={mass=p:GetMass(),inertia=p:GetInertia(),gravity=p:IsGravityEnabled(),linear=linear or 0,angular=angular or 0,self=p:HasGameFlag(D.NO_SELF)}
   end
   p:EnableMotion(true) p:EnableCollisions(true) p:EnableGravity(false) p:SetDamping(0,0)
   if st.noSelf or (i>=12 and st.legEnabled==false) or bit.band(mask,2^M.PART_OF_BODY[i])==0 then p:AddGameFlag(D.NO_SELF)
   else p:ClearGameFlag(D.NO_SELF) end
   p:RecheckCollisionFilter()
   local mass=masses and tonumber(masses[i+1])
   if mass then p:SetMass(math.Clamp(mass,.5,500)) end
   p:Wake()
   local c=p:GetMassCenter()
   centres[i*3+1],centres[i*3+2],centres[i*3+3]=c.x,c.y,c.z
  end
 end
 N.Centres(st.id,centres)
 st.host=true st.sync=true st.syncAt=nil
 D.Watch(st)
 -- Which pairs with it collide is asked of active_body.lua's ShouldCollide (a pane of glass is the engine's wall, a
 -- weapon on the ground is not kicked about).
 ent.MMDHLHosted=true
 ent:SetCustomCollisionCheck(true) ent:CollisionRulesChanged()
 return true
end
-- The body is the game's own again, as it was: its weight, its gravity, its damping. It moves on as it moves.
function D.End(st)
 if not st.host then return end
 -- Restore the grip before returning each body to its pre-takeover mass.
 D.Ungrip(st)
 st.host=nil st.sync=nil st.syncAt=nil st.grab=nil st.supported=nil st.observeOnce=nil st.sourceMask=nil st.selfParts=nil st.legRefilterAt=nil
 local N=K.N
 if st.id and N then N.Host(st.id,false) end
 local keep,at=st.keep,nil
 for i=0,17 do
  local p,k=st.bodies[i],keep and keep[i]
  if IsValid(p) and k then
   p:SetMass(k.mass)
   if k.inertia then p:SetInertia(k.inertia) end
   p:EnableGravity(k.gravity) p:SetDamping(k.linear,k.angular)
   if i<12 or not st.legOriginal then
    -- (An arm that is inside the body meets it again when it is clear of it.)
    local inside=not k.self and i>=4 and i<12 and p:HasGameFlag(D.NO_SELF) and IsValid(st.ent)
    if inside then at=at or D.Places(st) inside=D.ArmIntersects(st,i,at) end
    if inside then D.ArmLater(st,i)
    elseif k.self then p:AddGameFlag(D.NO_SELF) else p:ClearGameFlag(D.NO_SELF) end
    p:RecheckCollisionFilter()
   end
   p:Wake()
  end
 end
 if st.legOriginal then flagLegs(st,st.legEnabled,false) end
 st.footContact=nil st.footRecoveredAt=nil st.footLiftUntil=nil st.footStandZ=nil
 st.bodyNumbers=nil st.contactsAt=nil st.legNormals=nil st.separationNormal=nil st.separationUntil=nil st.separationMotion=nil
 st.shotMotion=nil st.sourceShotAt=nil
 st.keep=nil st.noSelf=nil st.selfPairs=nil st.neckActive=nil st.neckYaw=nil st.neckUp=nil st.neckRoll=nil st.externalMotors=nil st.angularMotors=nil st.floorMotion=nil st.floorContact=nil st.neckRest=nil st.muscle=nil st.armsFree=nil
 local ent=st.ent
 if IsValid(ent) then
  D.Unwatch(st)
  ent.MMDHLHosted=nil
  ent:SetCustomCollisionCheck(false) ent:CollisionRulesChanged()
 end
 st.collide=nil
end
-- Whether the engine has its parts from the game's bodies each tick (D.Sync): it has while it moves the body with its
-- own physics, and has not while it holds every part on a motion of its own (a get-up's clip) or while the body is
-- taken to a pose the picture is blended to. on: true, false, or a time from which it has.
function D.Sync(st,on)
 if not st.host then return end
 if on==true then
  if not st.sync then local ok,why=K.N.Host(st.id,true,st.selfParts) if not ok then K.say(st,'host: %s',tostring(why)) return end end
  st.sync=true st.syncAt=nil
 elseif on==false then
  if st.sync then K.N.Host(st.id,false) end
  st.sync=false st.syncAt=nil
 else st.syncAt=on end
end

-- The 18 bodies as the game's physics left them: out[1..216], 12 numbers each (the module's Sync). False when one
-- is gone.
function D.Read(st,out)
 for i=0,17 do
  local p=st.bodies[i]
  if not IsValid(p) then return false end
  local pos,a,v,w=p:GetPos(),p:GetAngles(),p:GetVelocity(),p:GetAngleVelocity()
  local k=i*12
  out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6]=pos.x,pos.y,pos.z,a.p,a.y,a.r
  out[k+7],out[k+8],out[k+9],out[k+10],out[k+11],out[k+12]=v.x,v.y,v.z,w.x,w.y,w.z
 end
 return true
end
-- VPhysics owns gravity, linear momentum and leg contacts while the body is hanging.
-- Only a bounded angular correction on the upper body and the gun itself may do work.
-- This broad check only runs when the drive requests a discontinuity. The
-- actual self contact is resolved by the fitted Source hulls and their pair table.
local function legsNear(st)
 local shapes=M.Bodies.Shapes(st.rig)
 if not shapes then return false end
 local boxes={}
 for i=12,17 do
  local p=st.bodies[i] if not IsValid(p) then return false end
  local lo,hi=Vector(math.huge,math.huge,math.huge),Vector(-math.huge,-math.huge,-math.huge)
  for _,v in ipairs(shapes[i].points) do
   local w=p:LocalToWorld(v)
   lo.x,lo.y,lo.z=math.min(lo.x,w.x),math.min(lo.y,w.y),math.min(lo.z,w.z)
   hi.x,hi.y,hi.z=math.max(hi.x,w.x),math.max(hi.y,w.y),math.max(hi.z,w.z)
  end
  boxes[i]={lo,hi}
 end
 for i=12,16 do
  for j=i+1,17 do
   if (j~=i+1 or i==14) and (not st.selfPairs or st.selfPairs[i*18+j]) then
    local a,b=boxes[i][1],boxes[i][2] local c,d=boxes[j][1],boxes[j][2]
    if b.x+.5>=c.x and d.x+.5>=a.x and b.y+.5>=c.y and d.y+.5>=a.y and b.z+.5>=c.z and d.z+.5>=a.z then return true end
   end
  end
 end
 return false
end
function D.Support(st,on,refresh)
 on=on==true
 if not st.host or (not refresh and (st.supported==true)==on) then return end
 if on and not st.sync then D.Sync(st,true) end
 st.supported=on or nil
 st.observeOnce=not on
 for i=0,17 do
  local p,k=st.bodies[i],st.keep and st.keep[i]
  if IsValid(p) and k then
   p:EnableGravity(on and k.gravity or false)
   p:SetDamping(on and k.linear or 0,on and math.max(k.angular,st.floorMotion and i<=2 and not st.loosened and 12 or 2) or 0)
  end
 end
end
-- A body that lies: the floor has the trunk, its limbs are its own muscles' (active_muscles.lua).
-- slides: it goes on falling, so the engine is told where the body is (else a get-up, a gun's hold or an end follows).
function D.FloorMotion(st,on,slides)
 if not st.host or (st.floorMotion==true)==on then return end
 if on then M.Muscles.Begin(st,'lie',CurTime()) elseif st.muscle and st.muscle.kind=='lie' then M.Muscles.End(st,not slides) end
 st.floorMotion=on or nil st.floorContact=nil
 if on then st.shotMotion=nil end
 D.Support(st,on,true)
end
-- The trunk of one that lies is held still by a strong damping (it was seen rolling about on the ground, 2026-12-03). While she means
-- to move it herself, under a foot or crawling, it has the ordinary one.
function D.Loosen(st,on)
 on=on==true
 if (st.loosened==true)==on then return end
 st.loosened=on or nil
 if not (st.host and st.floorMotion) then return end
 for i=0,2 do local p,k=st.bodies[i],st.keep and st.keep[i] if IsValid(p) and k then p:SetDamping(k.linear,math.max(k.angular,on and 2 or 12)) end end
end
-- Move the endpoint by swinging the linked bodies about their common pivot.
-- Joint anchors, limb lengths and existing velocities stay consistent.
local function swingChain(bodies,first,offset)
 local pivot=bodies[first]:GetPos()
 local limb=bodies[first+2]:GetPos()-pivot
 local to=limb+offset
 local axis=limb:Cross(to) local length=axis:Length()
 if length<.0001 then return end
 axis:Mul(1/length)
 local degrees=math.deg(math.atan2(length,limb:Dot(to)))
 local rotation=Angle();rotation:RotateAroundAxis(axis,degrees)
 for i=first,first+2 do
  local p=bodies[i] local d=p:GetPos()-pivot
  local v,w=p:GetVelocity(),p:GetAngleVelocity()
  local a=p:GetAngles() a:RotateAroundAxis(axis,degrees) d:Rotate(rotation)
  if i~=first then p:SetPos(pivot+d,true) end
  p:SetAngles(a) p:SetVelocityInstantaneous(v) p:SetAngleVelocityInstantaneous(w)
 end
end
-- An edge inside the other convex hull confirms penetration. Checking both
-- directions includes one body completely inside the other. Most ticks stop at
-- the box projections and never visit the triangles.
local function convexMesh(h)
 if h.planes then return end
 h.planes={} h.edges={}
 local centre=Vector()
 for _,v in ipairs(h.points) do centre:Add(v) end
 centre:Mul(1/#h.points)
 local edges={}
 for _,face in ipairs(h.faces or {}) do
  local i,j,k=face[1]+1,face[2]+1,face[3]+1
  local a,b,c=h.points[i],h.points[j],h.points[k]
  if a and b and c then
   local n=(b-a):Cross(c-a)
   if n:LengthSqr()>.000001 then
    n:Normalize()
    if n:Dot(centre-a)>0 then n=-n end
    h.planes[#h.planes+1]={n,n:Dot(a)}
    for _,pair in ipairs({{i,j},{j,k},{k,i}}) do
     local lo,hi=math.min(pair[1],pair[2]),math.max(pair[1],pair[2])
     local key=lo*(#h.points+1)+hi
     if not edges[key] then h.edges[#h.edges+1]=pair edges[key]=true end
    end
   end
  end
 end
end
-- A hull's corners, edges and planes as plain numbers, made once for a shape; and where a body is: its place, and its turn
-- as a quaternion. A look at a pair is arithmetic on these alone. (Asked of the game corner by corner and plane by plane, as
-- it was, one death cost up to 106,000 calls of the game in its tick.)
local function plain(h)
 local f=h.plain
 if f then return f end
 convexMesh(h)
 local lo,hi,centre=h.mins,h.maxs,h.centre
 f={points={},planes={},edges=h.edges,x=centre.x,y=centre.y,z=centre.z,reach=(hi-centre):Length(),lx=lo.x,ly=lo.y,lz=lo.z,hx=hi.x,hy=hi.y,hz=hi.z}
 local a,b=f.points,f.planes
 for _,v in ipairs(h.points) do local n=#a a[n+1],a[n+2],a[n+3]=v.x,v.y,v.z end
 for _,plane in ipairs(h.planes) do local n,v=#b,plane[1] b[n+1],b[n+2],b[n+3],b[n+4]=v.x,v.y,v.z,plane[2] end
 h.plain=f
 return f
end
local function placeOf(p,to)
 local at,a=p:GetPos(),p:GetAngles()
 to[1],to[2],to[3]=at.x,at.y,at.z
 to[4],to[5],to[6],to[7]=M.AngleQuat(a.p,a.y,a.r)
 return to
end
-- Where the bodies of st are now (nil for one that is gone): read once for all the pairs of a look.
local places={}
local function placesOf(st)
 for i=0,17 do local p=st.bodies[i] places[i]=IsValid(p) and placeOf(p,places[i] or {}) or nil end
 return places
end
-- Whether two hulls are near enough to be looked at: the balls round them meet.
local function near(P,f,Q,g,room)
 local x,y,z=M.QRot(P[4],P[5],P[6],P[7],f.x,f.y,f.z)
 local u,v,w=M.QRot(Q[4],Q[5],Q[6],Q[7],g.x,g.y,g.z)
 x,y,z=x+P[1]-u-Q[1],y+P[2]-v-Q[2],z+P[3]-w-Q[3]
 local far=f.reach+g.reach+(room or 0)
 return x*x+y*y+z*z<far*far
end
local corner={}
local function enters(P,f,Q,g,margin)
 local points,planes=f.points,g.planes
 if #planes<16 then return false end
 margin=margin or -.015
 local qx,qy,qz,qw=-Q[4],-Q[5],-Q[6],Q[7]
 local dx,dy,dz=M.QRot(qx,qy,qz,qw,P[1]-Q[1],P[2]-Q[2],P[3]-Q[3])
 local rx,ry,rz,rw=M.QMul(qx,qy,qz,qw,P[4],P[5],P[6],P[7])
 local ax,ay,az,bx,by,bz=math.huge,math.huge,math.huge,-math.huge,-math.huge,-math.huge
 for i=1,#points,3 do
  local x,y,z=M.QRot(rx,ry,rz,rw,points[i],points[i+1],points[i+2])
  x,y,z=x+dx,y+dy,z+dz
  corner[i],corner[i+1],corner[i+2]=x,y,z
  if x<ax then ax=x end if y<ay then ay=y end if z<az then az=z end
  if x>bx then bx=x end if y>by then by=y end if z>bz then bz=z end
 end
 -- (All of it beside the other's box: most looks end here. Planes moved outward reach further at a corner than their own way.)
 local room=margin>0 and margin*10 or margin
 if bx<g.lx-room or by<g.ly-room or bz<g.lz-room or ax>g.hx+room or ay>g.hy+room or az>g.hz+room then return false end
 for _,e in ipairs(f.edges) do
  local i,j=e[1]*3-2,e[2]*3-2
  local x1,y1,z1,x2,y2,z2=corner[i],corner[i+1],corner[i+2],corner[j],corner[j+1],corner[j+2]
  local enter,leave=0,1
  for k=1,#planes,4 do
   local nx,ny,nz,d=planes[k],planes[k+1],planes[k+2],planes[k+3]+margin
   local x,y=nx*x1+ny*y1+nz*z1-d,nx*x2+ny*y2+nz*z2-d
   if x>0 and y>0 then leave=-1 break end
   if x>0 then enter=math.max(enter,x/(x-y)) elseif y>0 then leave=math.min(leave,x/(x-y)) end
   if enter>leave then break end
  end
  if enter<=leave then return true end
 end
 return false
end
local left,right={},{}
local function feetCross(l,ls,r,rs)
 local P,Q,f,g=placeOf(l,left),placeOf(r,right),plain(ls),plain(rs)
 return enters(P,f,Q,g) or enters(Q,g,P,f)
end
-- Enabling contacts on interpenetrating hulls can make VPhysics eject both
-- parts. Check only during a live off-to-on transition. Adjacent joints do
-- not collide in the model's collision set.
function D.LegsIntersect(st)
 local hulls=M.Bodies.Shapes(st.rig)
 if not hulls then return false end
 local profile=st.rig.physicsOverrides and st.rig.physicsOverrides.collisions
 local authored
 if profile and profile.mode=='custom' then
  authored={}
  for _,pair in ipairs(profile.pairs or {}) do authored[math.min(pair[1],pair[2])*18+math.max(pair[1],pair[2])]=true end
 end
 local at=placesOf(st)
 for i=12,17 do
  local P,f=at[i],hulls[i] and plain(hulls[i])
  if P and f then
   for j=0,i-1 do
    local Q,g=at[j],hulls[j] and plain(hulls[j])
    local parent=((i==12 or i==15) and 0 or i-1)
    if j~=parent and Q and g and (not authored or authored[j*18+i]) and near(P,f,Q,g) and (j>=12 or not st.bodies[j]:HasGameFlag(D.NO_SELF))
      and (enters(P,f,Q,g,-.18) or enters(Q,g,P,f,-.18)) then return true end
   end
  end
 end
 return false
end

-- The same for its arms. While a body is hosted its collarbones and upper arms pass its trunk (D.Begin), and in a
-- get-up its whole arms do (D.FreeArms): given back to the game's ragdoll with an arm inside the chest, that arm was
-- thrown out at 12,000 degrees a second and the body flipped over (a hurt character put to rest, in the game). Whether
-- body i (4 to 11) is inside a part it would meet. at: where the bodies are (D.Places), when more than one is asked for.
D.Places=placesOf
-- How far apart they must be (inches). The game throws out what is inside by any little: of the arms given back between 0 and
-- 0.18 inches deep four of five were thrown at 4,000 to 9,500 degrees a second, of those with a gap none of eight.
D.CLEAR=.04
function D.ArmIntersects(st,i,at)
 local hulls=M.Bodies.Shapes(st.rig)
 if not (hulls and hulls[i]) then return false end
 at=at or placesOf(st)
 local P,f=at[i],plain(hulls[i])
 if not P then return false end
 local collision=st.rig.physicsOverrides and st.rig.physicsOverrides.collisions
 if collision and collision.mode=='none' then return false end
 local parent=(i==4 or i==8) and 2 or i-1
 for j=0,17 do
  local Q,g=at[j],hulls[j] and plain(hulls[j])
  if j~=i and j~=parent and not (j>i and j==i+1 and j~=8 and j~=12) and Q and g and near(P,f,Q,g)
    and (enters(P,f,Q,g,D.CLEAR) or enters(Q,g,P,f,D.CLEAR)) then
   local meets=not (collision and collision.mode=='custom')
   if not meets then for _,pair in ipairs(collision.pairs or {}) do if (pair[1]==i and pair[2]==j) or (pair[1]==j and pair[2]==i) then meets=true break end end end
   if meets then return true end
  end
 end
 return false
end

-- An animated NPC may rest a hand inside its hip or thigh. On the new
-- physical carrier, make room for just that arm before the first collision
-- step. The elbow and wrist keep their relative pose.
function D.FitSpawnArms(ent,rig)
 local collision=rig.physicsOverrides and rig.physicsOverrides.collisions
 if collision and collision.mode=='none' then return end
 local hulls=M.Bodies.Shapes(rig)
 if not hulls then return end
 local bodies={}
 for i=0,17 do bodies[i]=ent:GetPhysicsObjectNum(i) end
 local left=(bodies[5]:GetPos()-bodies[9]:GetPos()):GetNormalized()
 local function allowed(i,j)
  if j>=12 and D.LegMode()~=M.LEG_SOURCE then return false end
  if not collision or collision.mode~='custom' then return true end
  for _,pair in ipairs(collision.pairs or {}) do
   if (pair[1]==i and pair[2]==j) or (pair[1]==j and pair[2]==i) then return true end
  end
  return false
 end
 -- (Only the arm is moved meanwhile.)
 local trunk={}
 for _,j in ipairs({0,1,2,12,15}) do trunk[j]=placeOf(bodies[j],{}) end
 local function crowded(first)
  for i=first+1,first+2 do
   local P,f=placeOf(bodies[i],{}),plain(hulls[i])
   for _,j in ipairs({0,1,2,12,15}) do
    local Q,g=trunk[j],plain(hulls[j])
    if allowed(i,j) and near(P,f,Q,g,.5) and (enters(P,f,Q,g,.2) or enters(Q,g,P,f,.2)) then return true end
   end
  end
  return false
 end
 for _,i in ipairs({5,9}) do
  local offset=left*((i==5 and 1 or -1)*math.Clamp(bodies[i]:GetPos():Distance(bodies[i+2]:GetPos())*.065,.6,2))
  for _=1,7 do
   if not crowded(i) then break end
   swingChain(bodies,i,offset)
  end
 end
end
local function hullReach(p,h,n)
 local direction=p:WorldToLocalVector(n)
 local high=-math.huge
 for _,v in ipairs(h.points) do high=math.max(high,(v-h.centre):Dot(direction)) end
 return high
end
-- An idle NPC can stand on its animation with both heels together. The new
-- physical body needs a support polygon under its hips. Keep a normal stance
-- or an airborne pose and open only a cramped, upright stance near the map.
function D.SeatStandingFeet(ent,rig,bind)
 local shapes=M.Bodies.Shapes(rig)
 local profile=rig.physicsOverrides and rig.physicsOverrides.collisions
 if not shapes or (profile and profile.mode=='none') then return end
 if profile and profile.mode=='custom' then
  local feet=false
  for _,pair in ipairs(profile.pairs or {}) do
   if (pair[1]==14 and pair[2]==17) or (pair[1]==17 and pair[2]==14) then feet=true break end
  end
  if not feet then return end
 end
 local bones={}
 for i=0,17 do bones[i]=ent:GetPhysicsObjectNum(i) end
 local hip=bones[0]:GetPos()
 local torso=bones[3]:GetPos()-hip
 if torso.z<.83*torso:Length() then return end
 local side=bones[15]:GetPos()-bones[12]:GetPos();side.z=0
 local span=side:Length();if span<1 then return end;side:Mul(1/span)
 local l,r=bones[14],bones[17]
 local lc,rc=l:LocalToWorld(shapes[14].centre),r:LocalToWorld(shapes[17].centre)
 local width=(rc-lc):Dot(side)
 local contact=hullReach(l,shapes[14],side)+hullReach(r,shapes[17],-side)
 if width>contact+1 and width>=span*.8 then return end
 local pose={}
 local function gaps()
  for i=0,17 do local k=i*6;local p=bones[i];local x,a=p:GetPos(),p:GetAngles()
   pose[k+1],pose[k+2],pose[k+3],pose[k+4],pose[k+5],pose[k+6]=x.x,x.y,x.z,a.p,a.y,a.r
  end
  return M.SupportGap(bind,rig,pose,M.World.GroundUnder,true)
 end
 local _,lg,rg=gaps()
 if not lg or not rg or math.max(math.abs(lg),math.abs(rg))>math.max(5,bind.hips*.14) then return end
 local spread=math.Clamp((math.max(span,contact+1.5)-width)*.5,0,span*.55)
 -- Re-centre the stance horizontally when the animation has placed both
 -- soles to one side of the pelvis. Keep the knees and ankles articulated.
 local centre=(lc+rc)*.5
 local shift=hip-centre;shift.z=0
 local distance=shift:Length();if distance>2.5 then shift:Mul(2.5/distance) end
 swingChain(bones,12,shift-side*spread);swingChain(bones,15,shift+side*spread)
 local low=gaps()
 if low and math.abs(low)<math.max(6,bind.hips*.18) then
  local offset=Vector(0,0,.12-low)
  for i=0,17 do local p=bones[i];p:SetPos(p:GetPos()+offset,true) end
 end
end
-- VPhysics can eject both feet at well over 1,000 in/s in one step when their
-- convexes start interpenetrating. Remove only the new opposing impulses along
-- the previous contact normal. A falling, carried or struck body's common
-- momentum and a push that reached only one limb pass through.
local function boxReach(p,h,axis)
 local n=p:WorldToLocalVector(axis) local d=h.maxs-h.centre
 return math.abs(n.x)*d.x+math.abs(n.y)*d.y+math.abs(n.z)*d.z
end
-- Balance can continue asking for net upward motion after a contact ejects
-- the feet. Keep its relative joint commands and let it recover the height
-- it had before the contact. Carrying and fresh external impacts retain their
-- own vertical momentum.
local function boundContactLift(st,out,now)
 if st.dead or now-(st.faceHitAt or -100)<.18 then return end
 local d=st.drag
 local walking=d and d.stand and d.free and not d.view and d.body and d.body<12 and d.groundZ and d.footAt and now-d.footAt<.55
 local recovering=not st.held and st.footLiftUntil and now<st.footLiftUntil
 if not walking and not recovering then return end
 local z,v,w,m=0,0,0,0
 for i=0,17 do
  local p,k=st.bodies[i],i*7
  if out[k+7]==0 and p:IsMotionEnabled() then
   local mass=p:GetMass()
   z=z+p:LocalToWorld(p:GetMassCenter()).z*mass v=v+p:GetVelocity().z*mass
   w=w+out[k+3]*mass m=m+mass
  end
 end
 if m<=0 then return end
 z,v,w=z/m,v/m,w/m
 local allowed
 if walking then
  -- The gun is level and a sole just supported the body. Leave room for
  -- the rise of a step, then remove only excess common upward velocity.
  d.standHeight=d.standHeight or z-d.groundZ
  local headroom=math.max(4.5,st.bind.hips*.12)+d.groundZ+d.standHeight-z
  allowed=math.Clamp(8*headroom,0,80)
 else
  st.footStandZ=st.footStandZ or z
  allowed=math.max(v,math.Clamp((st.footStandZ-z)*5+4,0,50))
 end
 local dv=math.min(0,allowed-w)
 if dv~=0 then
  for i=0,17 do local k=i*7 if out[k+7]==0 then out[k+3]=out[k+3]+dv end end
  return true
 end
end
-- A VPhysics joint can pass a queued depenetration impulse from a foot to its
-- shin on the following tick. During that brief, known penetration only,
-- dissipate the extra relative speed of the two chains at their common
-- centre of mass. Preserve their total linear momentum.
local function separationMotion(st,capture)
 local reference=st.separationMotion
 if not capture and not reference then return end
 local mean,mass=Vector(),0
 for i=12,17 do local p=st.bodies[i];if not IsValid(p) or not p:IsMotionEnabled() then return end
  local m=p:GetMass();mean:Add(p:GetVelocity()*m);mass=mass+m end
 if mass<=0 then return end
 mean:Mul(1/mass)
 if capture then
  reference={};st.separationMotion=reference
  for i=12,17 do reference[i]=st.bodies[i]:GetVelocity()-mean end
  return
 end
 local limited,offset,hit={},Vector(),false
 for i=12,17 do
  local p=st.bodies[i];local v=p:GetVelocity()-mean;local dv=v-reference[i];local n=dv:Length()
  if n>170 then hit=true;v=reference[i]+dv*(75/n) end
  limited[i]=v;offset:Add(v*p:GetMass())
 end
 if hit then
  offset:Mul(1/mass)
  for i=12,17 do st.bodies[i]:SetVelocityInstantaneous(mean+limited[i]-offset) end
  st.externalMotors=bit.bor(st.externalMotors or 0,63*2^12)
 end
end
local function footContact(st,now)
 if st.separationUntil then
  if now<=st.separationUntil then separationMotion(st,false)
  else st.separationMotion=nil;st.separationNormal=nil;st.separationUntil=nil end
 end
 local l,r=st.bodies[14],st.bodies[17]
 if (st.legEnabled==false and not (st.separationUntil and now<st.separationUntil)) or st.noSelf or (st.selfPairs and not st.selfPairs[14*18+17]) or not (IsValid(l) and IsValid(r) and l:IsMotionEnabled() and r:IsMotionEnabled()) then st.footContact=nil return end
 local shapes=M.Bodies.Shapes(st.rig)
 if not shapes then return end
 local record=st.footContact or st.separationNormal
 local v,w=l:GetVelocity(),r:GetVelocity()
 if record and (now-record.at<=engine.TickInterval()*2.5 or (st.separationUntil and now<st.separationUntil)) then
  local last=record.axis
  local left=-(v-record.left):Dot(last)
  local right=(w-record.right):Dot(last)
  local apart=(w-v):Dot(last)
  local before=math.abs((record.right-record.left):Dot(last))
  if math.min(left,right)>75 and apart>math.max(220,before+140) then
   local ml,mr=l:GetMass(),r:GetMass()
   local impulse=math.min(left*ml,right*mr,(apart-math.max(32,before))/(1/ml+1/mr))
   v=v+last*(impulse/ml) w=w-last*(impulse/mr)
   l:SetVelocityInstantaneous(v) r:SetVelocityInstantaneous(w)
   st.observeOnce=true st.footRecoveredAt=now
  end
 end
 if not st.legEnabled then return end
 local ls,rs=shapes[14],shapes[17]
 local delta=r:LocalToWorld(rs.centre)-l:LocalToWorld(ls.centre)
 local distance=delta:Length()
 if distance<.001 then delta=record and record.axis or (r:GetPos()-l:GetPos()):GetNormalized()
 else delta:Mul(1/distance) end
 -- Project the fitted boxes onto the centre line. Distant feet need no history.
 if distance<=boxReach(l,ls,delta)+boxReach(r,rs,delta)+1 then
  if st.footLiftUntil and now<st.footLiftUntil then st.footLiftUntil=now+.65 end
  -- Allow normal contact and friction. A deeply interpenetrating pair is
  -- rearmed once the enabled character's two hulls have clearance.
  if distance>.001 and (st.phase=='react' or st.supported) then
   local side=st.bodies[15]:GetPos()-st.bodies[12]:GetPos()
   if side:LengthSqr()>0 then
    side:Normalize()
    local centres=r:LocalToWorld(rs.centre)-l:LocalToWorld(ls.centre)
    if side:Dot(centres)<0 then side=-side end
    local depth=hullReach(l,ls,side)+hullReach(r,rs,-side)-centres:Dot(side)
    local along=hullReach(l,ls,delta)+hullReach(r,rs,-delta)-distance
    if depth>.55 and along>.55 and depth<5 and st.bodies[12]:IsMotionEnabled() and st.bodies[13]:IsMotionEnabled()
     and st.bodies[15]:IsMotionEnabled() and st.bodies[16]:IsMotionEnabled()
     and feetCross(l,ls,r,rs) then
     -- Never teleport a live hip/knee chain through an active constraint.
     -- Let the balance task separate the crossed feet. Retain the
     -- incoming velocities briefly to reject an already queued ejection.
     D.LegContacts(st,M.LEG_OFF,true)
     st.separationNormal={axis=side,left=v,right=w,at=now}
     st.separationUntil=now+.16;st.legCheckAt=now+.055
     -- A held leg keeps the gun's own velocity. While suspended, gravity
     -- can separate the legs without a balancing step.
     if not (st.drag and (st.drag.body or -1)>=12) then separationMotion(st,true) end
     st.footRecoveredAt=now;st.footLiftUntil=now+.5
     return
    end
   end
  end
  record=record or {};st.footContact=record
  record.axis=delta record.left=v record.right=w record.at=now
 elseif record and now-record.at>engine.TickInterval()*2.5 then st.footContact=nil end
 if st.footRecoveredAt==now then
  if not st.footLiftUntil or now>st.footLiftUntil then st.footStandZ=nil end
  st.footLiftUntil=now+.85
 end
end
-- The engine applies the local part of a bullet to an existing ragdoll. For a
-- newly spawned stand-in we supply that part ourselves. Spread excess impulse
-- across the linked mass so a light wrist or ankle cannot whip the whole body.
function D.BulletImpulse(st,body,dir,impulse,damage)
 local noForce=damage and (damage:GetDamageForce():LengthSqr()<.001 or bit.band(damage:GetDamageType(),M.DMG.PREVENT_PHYSICS_FORCE)~=0)
 if noForce then impulse=0 end
 local struck=st.bodies[body or 2]
 if not IsValid(struck) or not struck:IsMotionEnabled() then return end
 local mass=0
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) and p:IsMotionEnabled() then mass=mass+p:GetMass() end
 end
 if mass<=0 then return end
 local linear=impulse/.0254
 if noForce then return end
 local localImpulse=math.min(linear,struck:GetMass()*65) -- at most 65 inches/s locally before the joints distribute the hit
 if damage then
  damage:SetDamageForce(dir*localImpulse)
  if localImpulse==0 then damage:SetDamageType(bit.bor(damage:GetDamageType(),M.DMG.PREVENT_PHYSICS_FORCE)) end
 end
 local common=(linear-localImpulse)/mass
 if common>0 then
  local v=dir*common
  for i=0,17 do local p=st.bodies[i];if IsValid(p) and p:IsMotionEnabled() then p:AddVelocity(v) end end
 end
 if not damage and localImpulse>0 then struck:AddVelocity(dir*(localImpulse/struck:GetMass())) end
end
-- Guard against a solver launch following a bullet, leaving the ordinary
-- stagger to the shot task. The speed allowance scales with standing height.
function D.WatchShot(st,dir,impulse)
 local mass,velocity=0,Vector()
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) and p:IsMotionEnabled() then
   local m=p:GetMass()
   mass=mass+m
   velocity:Add(p:GetVelocity()*m)
  end
 end
 if mass<=0 then return end
 velocity:Mul(1/mass)
 local recoil=impulse/(.0254*mass)
 local horizontal=dir:Length2D()*recoil
 local upward=math.max(0,dir.z)*recoil
 local height=st.bind.hips
 local flat=velocity:Length2D()+horizontal+2.5*height
 local lift=math.max(0,velocity.z)+upward+1.5*height
 local now=CurTime()
 local prior=st.shotMotion
 if prior and now<prior.untilAt then
  flat=math.min(flat,prior.flat+horizontal)
  lift=math.min(lift,prior.lift+upward)
 end
 st.shotMotion={flat=flat,lift=lift,untilAt=now+1.6}
end
-- An arm caught under or behind her own trunk when she gets up: the clip has it on the other side, her own body is in
-- its way, and the whole get-up was given up for it (seven of ten after a blow from the side). While a clip holds every
-- part, her arms pass her own body.
function D.FreeArms(st,on)
 if (st.armsFree~=nil)==on then return end
 local free=on and {} or st.armsFree
 local at=not on and D.Places(st) or nil
 for i=4,11 do
  local p=st.bodies[i]
  if IsValid(p) and (on and not p:HasGameFlag(D.NO_SELF) or not on and free[i]) then
   if on then free[i]=true p:AddGameFlag(D.NO_SELF) p:RecheckCollisionFilter()
   -- (One that is still inside the body when the clip lets go meets it once it is out.)
   elseif D.ArmIntersects(st,i,at) then D.ArmLater(st,i)
   else p:ClearGameFlag(D.NO_SELF) p:RecheckCollisionFilter() end
  end
 end
 st.armsFree=on and free or nil
end
-- The first step the game's physics takes with a body that was just made and let go forgets how it went: what stays is only what it was
-- told in that tick (26 of 26 take-overs in the test game: a runner's 213 units a second gone between two ticks, and in every fourth
-- one that stood all of the blow). So what the 18 bodies were told is kept until that step has been, and told once more when it is
-- forgotten. For D.FIRST seconds; D.FORGOT: units a second, less is no matter.
D.FIRST,D.FORGOT=.045,30
local function told(st)
 local f=st.first
 f.was,f.now=f.now,f.was
 local to=f.now
 for i=0,17 do
  local p=st.bodies[i] local k=i*6
  if IsValid(p) then
   local v,w=p:GetVelocity(),p:GetAngleVelocity()
   to[k+1],to[k+2],to[k+3],to[k+4],to[k+5],to[k+6]=v.x,v.y,v.z,w.x,w.y,w.z
  else for n=1,6 do to[k+n]=0 end end
 end
end
D.Told=told
-- A body that was just made and let go, told how the whole of it goes.
function D.First(st,velocity)
 local f={was={},now={}} st.first=f
 for n=1,108 do f.now[n]=0 end
 for i=0,17 do local p=st.bodies[i] if IsValid(p) then p:SetVelocityInstantaneous(velocity) end end
 told(st)
end
local function recall(st,now)
 local f=st.first
 if now-st.born>D.FIRST or st.drag then st.first=nil return end
 local is,was=f.now,f.was
 local kept,lost,mass=0,0,0
 for i=0,17 do
  local p=st.bodies[i] local k=i*6
  if not IsValid(p) then st.first=nil return end
  local v,m=p:GetVelocity(),p:GetMass()
  local x,y,z=is[k+1]-v.x,is[k+2]-v.y,is[k+3]-v.z
  local a,b,c=x-was[k+1],y-was[k+2],z-was[k+3]
  kept,lost,mass=kept+m*(x*x+y*y+z*z),lost+m*(a*a+b*b+c*c),mass+m
 end
 -- (Nearer to "the last difference alone" than to "all of it": forgotten.)
 if kept<mass*D.FORGOT*D.FORGOT or lost>kept*.3 then return end
 st.first=nil
 for i=0,17 do
  -- (To what it has now: whatever struck it in that step stays.)
  local p=st.bodies[i] local k=i*6
  vec:SetUnpacked(was[k+1],was[k+2],was[k+3]) vec:Add(p:GetVelocity()) p:SetVelocityInstantaneous(vec)
  vec:SetUnpacked(was[k+4],was[k+5],was[k+6]) vec:Add(p:GetAngleVelocity()) p:SetAngleVelocityInstantaneous(vec)
 end
 K.say(st,'the game\'s first step had forgotten how it goes (%.0f units a second): told again',math.sqrt(kept/mass))
end
-- Before the engine's step: the game's bodies to the engine. Returns false when a body is gone.
function D.Before(st,now)
 if st.first then recall(st,now) end
 -- (And while a gesture has them: hands over the head, on a wound, round herself would push her own body about.)
 -- (And carried: a hand that takes hold of the arm she hangs by struck it again and again.)
 D.FreeArms(st,st.phase=='rise' and st.clip==true or st.over~=nil or st.muscle~=nil and st.muscle.kind=='held')
 if st.legRefilterAt and now>=st.legRefilterAt then
  -- VPhysics can retain a touching pair after its self-collision flag changes.
  -- Rebuild the enabled leg colliders after the filter change has reached
  -- the solver. Floor contacts are enabled for the next simulation step.
  st.legRefilterAt=nil
  for i=12,17 do
   local p=st.bodies[i]
   if IsValid(p) and p:IsCollisionEnabled() and p:HasGameFlag(D.NO_SELF) then
    p:EnableCollisions(false)
    p:EnableCollisions(true)
    p:RecheckCollisionFilter()
   end
  end
 end
 if st.syncAt and now>=st.syncAt then D.Sync(st,true) end
 -- (A body moved by its own muscles meanwhile: the engine leaves it out of its steps, active_muscles.lua.)
 if st.muscle then st.gameFelt,st.gameWhich,st.gameFar=0,-1,0 return true end
 if st.sync and not st.dead and st.kind~='corpse' then footContact(st,now) end
 if not D.Read(st,seen) then return false,'missing physics object' end
 if st.sync and (st.supported or st.observeOnce) then
  st.observeOnce=nil
  st.gameFelt,st.gameWhich,st.gameFar=0,-1,0
  local ok,why=K.N.Observe(st.id,seen)
  return ok,why
 end
 local felt,which,far=K.N.Sync(st.id,seen,st.sync and 1 or 0,D.GATE_V,D.GATE_W,D.SAME_PLACE,D.SAME_TURN,st.externalMotors or 0,st.angularMotors or 0)
 if felt==false then K.say(st,'sync: %s',tostring(which)) return true end
 st.gameFelt,st.gameWhich,st.gameFar=felt or 0,which or -1,far or 0
 return true
end
-- In a suspended hold the selected physics object carries the other bodies through their joints.
-- Source applies gravity to each one. Supply their combined weight at the pivot while keeping the
-- requested change of the character's velocity bounded in whole-body units.
local function supportedLoad(st,p)
 local moving,weight=0,0
 for i=0,17 do
  local b=st.bodies[i]
  if IsValid(b) and b:IsMotionEnabled() then
   local m=b:GetMass()
   moving=moving+m
   if b:IsGravityEnabled() then weight=weight+m end
  end
 end
 local pivot=math.max(p:GetMass(),.1)
 if st.externalPin then return 1,p:IsGravityEnabled() and 1 or 0 end
 return math.max(1,moving/pivot),weight/pivot
end
-- A supported or hurt neck follows the chest-relative bind frame. A target
-- adds a bounded turn about the character's anatomical up and left axes.
-- What the neck adds to the head's spin in this step (the head's own axes), or nothing when the head is not its own.
local function neckTurn(st,dt,at,grounded)
 local head,chest=st.bodies[3],st.bodies[2]
 if not IsValid(head) or not IsValid(chest) or not head:IsMotionEnabled() or (st.drag and st.drag.body==3)
  or (FVPHYSICS_PLAYER_HELD and head:HasGameFlag(FVPHYSICS_PLAYER_HELD)) then return end
 local bind=st.bind
 local c,h=bind.frames[2],bind.frames[3]
 local ca=chest:GetAngles()
 local cx,cy,cz,cw=M.AngleQuat(ca.p,ca.y,ca.r)
 local x,y,z,w=M.QMul(cx,cy,cz,cw,-c[4],-c[5],-c[6],c[7])
 local F,L,U=bind.F,bind.L,bind.U
 local forward,left,up=Vector(M.QRot(x,y,z,w,F[1],F[2],F[3])),Vector(M.QRot(x,y,z,w,L[1],L[2],L[3])),Vector(M.QRot(x,y,z,w,U[1],U[2],U[3]))
 local wantYaw,wantUp=0,0
 if at then
  local delta=at-head:GetPos()
  local f,l,u=delta:Dot(forward),delta:Dot(left),delta:Dot(up)
  local yaw=math.deg(math.atan2(l,f))
  if math.abs(yaw)>145 and math.abs(st.neckYaw or 0)>10 then yaw=st.neckYaw>0 and 145 or -145 end
  local horizontal,vertical=K.setting('head_yaw',62),K.setting('head_pitch',30)
  if grounded then horizontal=math.min(horizontal,22) vertical=math.min(vertical,12) end
  -- Further round than a neck goes: as far as it does, and there as high as whom she looks for. (Kept to the chest's own
  -- frame, the look over the shoulder of one that hung forward went to the ground beside her.)
  local flat=math.sqrt(forward.x^2+forward.y^2)
  if not grounded and math.abs(yaw)>horizontal and flat>.3 then
   local turn=math.rad((yaw>0)==(up.z>0) and horizontal or -horizontal)
   local cs,sn=math.cos(turn)/flat,math.sin(turn)/flat
   local high=math.Clamp(delta.z/math.max(delta:Length(),1),-.5,.5)
   local wide=math.sqrt(1-high*high)
   local dx,dy=(forward.x*cs-forward.y*sn)*wide,(forward.x*sn+forward.y*cs)*wide
   f,l,u=dx*forward.x+dy*forward.y+high*forward.z,dx*left.x+dy*left.y+high*left.z,dx*up.x+dy*up.y+high*up.z
   yaw=math.deg(math.atan2(l,f))
  end
  wantYaw=math.Clamp(yaw,-horizontal,horizontal)
  wantUp=math.Clamp(math.deg(math.atan2(u,math.sqrt(f*f+l*l))),-vertical,vertical)
 end
 st.neckYaw,st.neckUp=M.MoveGaze(st.neckYaw or 0,st.neckUp or 0,wantYaw,wantUp,K.setting('look_speed',85)*dt)
 local half=math.rad(st.neckYaw)*.5 local sn=math.sin(half)
 local yx,yy,yz,yw=up.x*sn,up.y*sn,up.z*sn,math.cos(half)
 half=math.rad(-st.neckUp)*.5 sn=math.sin(half)
 local ax,ay,az,aw=M.QMul(yx,yy,yz,yw,left.x*sn,left.y*sn,left.z*sn,math.cos(half))
 -- And the head rights itself: turned about the way it looks until its crown is up again, as far as a neck goes (a
 -- character that hangs askew, or was knocked aside, else had it lie on a shoulder).
 local gx,gy,gz=M.QRot(ax,ay,az,aw,forward.x,forward.y,forward.z)
 local ux,uy,uz=M.QRot(ax,ay,az,aw,up.x,up.y,up.z)
 local wx,wy,wz=-gz*gx,-gz*gy,1-gz*gz
 local wantRoll=0
 local l=math.sqrt(wx*wx+wy*wy+wz*wz)
 if l>.35 and not grounded then
  wx,wy,wz=wx/l,wy/l,wz/l
  wantRoll=math.deg(math.atan2((uy*wz-uz*wy)*gx+(uz*wx-ux*wz)*gy+(ux*wy-uy*wx)*gz,ux*wx+uy*wy+uz*wz))
  -- (Upside down there is no crown to put up.)
  if math.abs(wantRoll)>100 then wantRoll=0 end
  wantRoll=math.Clamp(wantRoll*.85,-D.NECK_ROLL,D.NECK_ROLL)
 end
 st.neckRoll=(st.neckRoll or 0)+math.Clamp(wantRoll-(st.neckRoll or 0),-90*dt,90*dt)
 half=math.rad(st.neckRoll)*.5 sn=math.sin(half)
 ax,ay,az,aw=M.QMul(gx*sn,gy*sn,gz*sn,math.cos(half),ax,ay,az,aw)
 local hx,hy,hz,hw=M.QMul(x,y,z,w,h[4],h[5],h[6],h[7])
 hx,hy,hz,hw=M.QMul(ax,ay,az,aw,hx,hy,hz,hw)
 -- (To the side, down and the crown up together can be more than a neck does: held at ease, short of the end of its range.)
 local ease=M.Moves.AtEase(M.Moves.Joints(bind,st.rig)[3],D.NECK_ROOM)
 if ease then hx,hy,hz,hw=M.Moves.Within(cx,cy,cz,cw,ease,hx,hy,hz,hw) end
 local goal=Angle(M.QuatAngles(hx,hy,hz,hw))
 local a=head:GetAngles()
 local error=Vector(M.GunSpin(a,goal))
 local parentSpin=chest:GetAngleVelocity()
 local relative=head:GetAngleVelocity()-head:WorldToLocalVector(Vector(M.QRot(cx,cy,cz,cw,parentSpin.x,parentSpin.y,parentSpin.z)))
 local held=st.muscle and st.muscle.kind=='held'
 local speed=grounded and 30 or held and 150 or 120
 local step=(grounded and 200 or held and D.NECK_HOLDS or 1200)*dt+math.max(0,relative:Length()-speed)*(1-math.exp(-32*dt))
 local desired=error*(grounded and 4 or 9)
 local rate=desired:Length() if rate>speed then desired:Mul(speed/rate) end
 local change=desired-relative
 local length=change:Length() if length>step then change:Mul(step/length) end
 return change,head,chest,a
end
-- And does it, for a body the engine leaves alone (held off its feet, lying): the head's turn, the chest the opposite.
local function neckStep(st,dt,at,grounded)
 local change,head,chest,a=neckTurn(st,dt,at,grounded)
 if not change then return false end
 local inertia=head:GetInertia()
 local ix,iy,iz,iw=M.AngleQuat(a.p,a.y,a.r)
 local impulse=Vector(M.QRot(ix,iy,iz,iw,change.x*inertia.x,change.y*inertia.y,change.z*inertia.z))
 if st.supported then
  -- (A head turns about the top of its neck, not about its own middle: its weight at that distance is two thirds of what
  -- its turning costs. And that weight hangs from the neck: held off her feet the neck bears it, whichever way she hangs.
  -- With neither, the head sank into the corner of its range and stayed there.)
  if not grounded then
   local r=head:LocalToWorldVector(head:GetMassCenter()) local m=head:GetMass()*.0254*.0254
   local w=Vector(M.QRot(ix,iy,iz,iw,change.x,change.y,change.z))
   local along=r:Dot(w)
   impulse:Add(w*(r:LengthSqr()*m)-r*(along*m))
   if head:IsGravityEnabled() then
    local g=-physenv.GetGravity().z*m*dt*180/math.pi
    impulse:Add(Vector(r.y*g,-r.x*g,0))
   end
  end
  -- Source owns the constraint solver under a beam or pin. Queue the neck
  -- impulse in that same solver, so it survives a frozen parent's next step.
  head:ApplyTorqueCenter(impulse)
  if chest:IsMotionEnabled() then chest:ApplyTorqueCenter(-impulse) end
  return true
 end
 if chest:IsMotionEnabled() and change:LengthSqr()>.000001 then
  local axis=chest:WorldToLocalVector(Vector(M.QRot(ix,iy,iz,iw,change.x,change.y,change.z)))
  local counter=chest:WorldToLocalVector(impulse) local ci=chest:GetInertia()
  counter:SetUnpacked(counter.x/math.max(ci.x,.001),counter.y/math.max(ci.y,.001),counter.z/math.max(ci.z,.001))
  local share=1/(1+math.max(0,counter:Dot(axis)/change:LengthSqr()))
  change:Mul(share) chest:AddAngleVelocity(-counter*share)
 end
 head:AddAngleVelocity(change)
 return true
end

-- What the neck of a body that is held, or that was hit, looks at: who has it, who hit it, or whom it looks at.
local function neckAt(st)
 local holder=st.drag and st.drag.ply or st.tiedBy or st.stockHolder
 local at=IsValid(holder) and holder:EyePos() or st.hitHeadPoint or st.gazePoint
 local o=st.muscle
 at=o and M.Muscles.GazeAt(st) or at
 -- (The wound, before she looks up: active_acts.lua's Coda.)
 if not o and not IsValid(holder) then at=M.Acts.LooksAt(st) or at end
 return at
end
function D.Neck(st,dt) st.neckActive=neckStep(st,dt,neckAt(st)) end
-- The spin the head is to have (its own axes) on a body the engine balances. The engine's own neck pulls at the head all
-- the while and braces against the chest, so this goes with the arms' motors (active_acts.lua's Arms), where the chest gets
-- the difference between the two. Until the round of 2026-12-24 the chest kept the engine's half of it: a character that was
-- touched without any force walked 299 units, because it looked at who had touched it.
function D.NeckWant(st,dt)
 local change,head=neckTurn(st,dt,neckAt(st))
 st.neckActive=change~=nil
 if not change then return end
 change:Add(head:GetAngleVelocity())
 return change
end

-- Remove excess translation from the proposed motor velocities, equally for
-- every driven bone. Relative limb movement, angular motion and falling stay
-- physical. A new outside impact or a physgun hold ends this constraint.
local function limitShotMotion(st,out,now)
 local bound=st.shotMotion
 if not bound then return end
 if now>=bound.untilAt or st.held or st.phase~='react' then st.shotMotion=nil return end
 local total,driven=0,0 local movement=Vector()
 for i=0,17 do
  local p,k=st.bodies[i],i*7
  if IsValid(p) and p:IsMotionEnabled() then
   local m=p:GetMass();total=total+m
   if out[k+7]==0 then
    driven=driven+m;movement:Add(Vector(out[k+1],out[k+2],out[k+3])*m)
   else movement:Add(p:GetVelocity()*m) end
  end
 end
 if driven==0 then return end
 movement:Mul(1/total)
 local flat=movement:Length2D()
 local excess=flat>bound.flat and (1-bound.flat/flat)*total/driven or 0
 local dz=math.max(0,movement.z-bound.lift)*total/driven
 if excess==0 and dz==0 then return end
 local dx,dy=movement.x*excess,movement.y*excess
 for i=0,17 do
  local k=i*7
  if out[k+7]==0 then out[k+1],out[k+2],out[k+3]=out[k+1]-dx,out[k+2]-dy,out[k+3]-dz end
 end
 return true
end
-- Bound only the motor's requested change during a leg contact. A grounded
-- grip still gets its beam update and its balancing task keeps stepping.
local function contactMotion(st,out,now)
 if not st.contactsAt or now>=st.contactsAt then
  st.contactsAt=now+.025
  local map=st.bodyNumbers
  if not map then map={};for i=0,17 do map[st.bodies[i]]=i end;st.bodyNumbers=map end
  local contacts={};st.legNormals=contacts
  for i=12,17 do
   local p=st.bodies[i]
   if p.GetFrictionSnapshot then
    for _,hit in ipairs(p:GetFrictionSnapshot() or {}) do
     local q=hit.Other;local j=map[q]
     if j and j<i and isvector(hit.Normal) and isvector(hit.ContactPoint) then
      local n=Vector(hit.Normal);local at=hit.ContactPoint
      if n:Dot(q:LocalToWorld(q:GetMassCenter())-p:LocalToWorld(p:GetMassCenter()))<0 then n=-n end
      contacts[#contacts+1]={i,j,n,p:WorldToLocal(at),q:WorldToLocal(at)}
     end
    end
   end
  end
 end
 local changed=false
 for _,contact in ipairs(st.legNormals) do
  local i,j,n=contact[1],contact[2],contact[3];local p,q=st.bodies[i],st.bodies[j]
  local a,b=p:LocalToWorld(contact[4]),q:LocalToWorld(contact[5])
  if math.abs((b-a):Dot(n))<1 and (a-b):LengthSqr()<9 then
   local function point(k,ph,at)
    local offset=at-ph:LocalToWorld(ph:GetMassCenter())
    local lever=ph:WorldToLocalVector(offset:Cross(n))
    local s=k*7
    if not ph:IsMotionEnabled() or out[s+7]~=0 then return ph:GetVelocityAtPoint(at):Dot(n),0,vector_origin,0 end
    local inv=1/math.max(.001,ph:GetMass());local inertia=ph:GetInertia()
    local rot=Vector(lever.x/math.max(.001,inertia.x),lever.y/math.max(.001,inertia.y),lever.z/math.max(.001,inertia.z))
    local speed=out[s+1]*n.x+out[s+2]*n.y+out[s+3]*n.z+math.rad(out[s+4]*lever.x+out[s+5]*lever.y+out[s+6]*lever.z)
    return speed,inv,rot,inv+lever:Dot(rot)
   end
   local va,ma,ra,ia=point(i,p,a);local vb,mb,rb,ib=point(j,q,b)
   if va-vb>1 and ia+ib>0 then
    -- Cancel only closing speed at the contact, with equal and opposite
    -- impulses. Tangential stepping, turning and outside momentum remain.
    local impulse=(va-vb-1)/(ia+ib)
    local function correct(k,m,rot,jump)
     local s=k*7;local dv=n*(jump*m);local dw=rot*math.deg(jump)
     out[s+1],out[s+2],out[s+3]=out[s+1]+dv.x,out[s+2]+dv.y,out[s+3]+dv.z
     out[s+4],out[s+5],out[s+6]=out[s+4]+dw.x,out[s+5]+dw.y,out[s+6]+dw.z
    end
    correct(i,ma,ra,-impulse);correct(j,mb,rb,impulse);changed=true
   end
  end
 end
 return changed
end

local function softenStep(st,dt)
 for i=12,17 do
  local p,k=st.bodies[i],i*7
  if IsValid(p) and cmd[k+7]==0 and p:IsMotionEnabled() then
   local v=p:GetVelocity() local dv=Vector(cmd[k+1],cmd[k+2],cmd[k+3])-v
   local speed=dv:Length() local limit=speed>240 and 0 or 1100*dt
   if speed>limit then v=v+dv*(limit/speed);cmd[k+1],cmd[k+2],cmd[k+3]=v.x,v.y,v.z end
   local w=p:GetAngleVelocity() local dw=Vector(cmd[k+4],cmd[k+5],cmd[k+6])-w
   local turn=dw:Length() limit=turn>480 and 0 or 2300*dt
   if turn>limit then w=w+dw*(limit/turn);cmd[k+4],cmd[k+5],cmd[k+6]=w.x,w.y,w.z end
  end
 end
 return true
end
-- After it: each body is given its motion for the game's next step. target: a pose to take the bodies to instead
-- of the engine's own (108 numbers), or nil. Returns false when the engine has no word.
function D.After(st,dt,target)
 if st.phase=='limp' and st.supported and (st.dead or st.kind=='corpse') then
  if st.drag or not st.held then M.Muscles.Die(st,CurTime(),dt,st.woundBody==3 and 'head' or nil) end
  if st.drag then D.Hold(st,dt) end
  return true
 end
 if st.floorMotion and not st.held and st.phase=='floor' then
  local now=CurTime()
  -- (Somebody stands on her, something lies on her: first of all that, active_burden.lua.)
  local load=M.Burden.Load(st,now)
  if load then
   st.floorFor=math.max(st.floorFor or 0,now-st.phaseAt+1) st.loadAt=now
   M.Burden.Press(st,now,dt,load,K.healthShare(st))
  else
   if st.loadAt then
    -- Free: she is up as soon as she has her breath, and her knees and arms where she can push herself up from.
    st.loadAt=nil M.Burden.Over(st)
    if not (st.muscle and st.muscle.stays) then st.floorFor=now-st.phaseAt+math.Rand(1.3,2)*(.7+.3*M.Will.Haste(st)) end
   end
   -- (Her face under water, and what she coughs up when she comes to: active_drown.lua. A place to crawl to, a gun that is still in
   -- her hand: active_ground.lua.)
   local o,share=st.muscle,K.healthShare(st)
   if (st.drowns or st.coughs) and o and (M.Drown.FaceOut(st,o,now,dt,share) or M.Drown.Cough(st,o,now,dt,share)) then
   elseif not M.Ground.Step(st,now,dt,K.healthShare(st)) then M.Muscles.Lie(st,now,dt,st.phaseAt+(st.floorFor or 0)-now,K.healthShare(st)) end
  end
  local o,chest=st.muscle,st.bodies[2]
  local settled=IsValid(chest) and (o and o.gaze=='load' or chest:GetVelocity():LengthSqr()<20^2 and chest:GetAngleVelocity():LengthSqr()<30^2)
  -- The head comes up to see who did it, and is laid down again: not dropped.
  local sees=o and (o.gaze=='who' and st.hitHeadPoint or o.gaze=='load' and o.sees)
  if sees then st.neckRest=now+.9 end
  st.neckActive=settled and not st.dead and now<(st.neckRest or 0) and neckStep(st,dt,sees or nil,true) or nil
  if not st.neckActive then st.neckYaw=nil st.neckUp=nil st.neckRoll=nil end
  st.externalMotors=nil st.angularMotors=nil
  return true
 end
 -- (Lying is the floor phase's; anything else has the engine's word again.)
 if st.muscle and st.muscle.kind~='held' then M.Muscles.End(st) end
 if st.muscle then
  local now=CurTime()
  st.externalMotors=nil st.angularMotors=nil
  if not M.Muscles.Held(st,now,dt) then return false end
  D.Neck(st,dt)
  local d=st.drag
  if d then d.lift=0 D.Hold(st,engine.TickInterval()) end
  return true
 end
 local taken=target~=nil or not st.sync
 local resistance=1-(st.fatigue or 0)
 local heldLimb=M.LIMB_OF_BODY[st.drag and st.drag.grab or st.frozen]
 local gripResistance=math.min(resistance,1-(st.gripFatigue or 0))
 local since=st.footRecoveredAt and CurTime()-st.footRecoveredAt
 local contactGain=since and math.Clamp((since-.12)/.2,0,1) or 1
 local core=st.held and not st.dead and st.kind~='corpse'
 local neck=st.sync and st.phase~='limp' and not st.dead and st.kind~='corpse' and
  ((core and (st.supported or (st.fatigue or 0)>0)) or (st.phase=='react' and (st.hitHeadPoint or st.coda and st.coda.wound)))
 st.externalMotors=0 st.angularMotors=0
 if not st.supported or resistance>0 or core then
  -- (What a hit does before she does anything: active_acts.lua's Jolt.)
  local own=not taken and not st.supported
  local over=own and (st.jolt or st.gesture or st.over) and M.Acts.Over(st,CurTime(),dt) or nil
  local most,turn,step=taken and D.TRACK_V or D.MOST_V,taken and D.TRACK_W or D.MOST_W,taken and D.Soon(st,CurTime(),dt) or dt
  if not K.N.Lead(st.id,cmd,step,target,most,turn,D.CLOSE_V,D.SETTLE_W,over) then return false end
  -- What her arms do of their own (Gesture) starts from what the engine would do with them.
  -- And where she looks.
  local head=own and neck and D.NeckWant(st,dt) or nil
  over=own and (head or st.gesture or st.over) and M.Acts.Arms(st,cmd,CurTime(),dt,head)
  if over and not K.N.Lead(st.id,cmd,step,target,most,turn,D.CLOSE_V,D.SETTLE_W,over) then return false end
  local freeDrive=st.sync and not target and not st.supported
  local adjusted=freeDrive and boundContactLift(st,cmd,CurTime()) or false
  if freeDrive and st.shotMotion then adjusted=limitShotMotion(st,cmd,CurTime()) or adjusted end
  if freeDrive and st.legEnabled and not st.noSelf then
   local hips=st.bodies[0]:GetVelocity()
   local rootChange=Vector(cmd[1],cmd[2],cmd[3])-hips
   local jump=rootChange.z>120
   for i=12,17 do
    if jump then break end
    local k=i*7 local p=st.bodies[i]
    if IsValid(p) and cmd[k+7]==0 then
     local relative=Vector(cmd[k+1]-cmd[1],cmd[k+2]-cmd[2],cmd[k+3]-cmd[3])
     local change=relative-(p:GetVelocity()-hips)
     local turn=Vector(cmd[k+4],cmd[k+5],cmd[k+6])-p:GetAngleVelocity()
     jump=jump or change:LengthSqr()>240^2 or turn:LengthSqr()>480^2
    end
   end
   local now=CurTime()
   local recovering=st.footRecoveredAt and now-st.footRecoveredAt<.12
   local shot=now-(st.sourceShotAt or -100)<.18
   if recovering or (jump and legsNear(st) and (shot or st.held or now-(st.faceHitAt or -100)>.12)) then
    local d=st.drag
    -- A level grip that already found the floor keeps its gait through a
    -- contact spike. Only an actual loss of footing should switch it to carrying.
    if (d and d.stand and d.free and not d.view and d.footAt) or (not recovering and shot) then adjusted=softenStep(st,dt)
    elseif st.held then st.contactHang=true D.Support(st,true)
    else
     adjusted=softenStep(st,dt)
     -- Suppress a common upward motor spike without cancelling the body's
     -- measured momentum or the upper-body hit reaction.
     if rootChange.z>120 then
      for i=0,17 do local k=i*7;if cmd[k+7]==0 then cmd[k+3]=cmd[k+3]-rootChange.z end end
     end
    end
   end
  end
  if freeDrive and st.legEnabled and not st.noSelf then adjusted=contactMotion(st,cmd,CurTime()) or adjusted end
  if adjusted then K.N.AcceptLead(st.id,cmd) end
  for i=0,17 do
   local p=st.bodies[i]
   local k=i*7
   if IsValid(p) and cmd[k+7]==0 and p:IsMotionEnabled() then
    local armResistance=(not heldLimb or M.LIMB_OF_BODY[i]==heldLimb) and gripResistance or resistance
    if neck and i==3 and st.supported then
     -- (Its turn is the neck's, below.)
     st.angularMotors=bit.bor(st.angularMotors,2^i)
    elseif not st.supported then
     local share=i>=12 and contactGain or 1
     if core and i>=4 then
      if i>=12 then
       if not (st.planted or (st.drag and st.drag.walking)) then share=share*resistance end
      else share=share*armResistance end
     end
     vec:SetUnpacked(cmd[k+1],cmd[k+2],cmd[k+3])
     if share<1 then
      local v=p:GetVelocity() vec:Sub(v) vec:Mul(share) vec:Add(v)
      st.externalMotors=bit.bor(st.externalMotors,2^i)
     end
     p:SetVelocityInstantaneous(vec)
     if not (st.drag and i==st.drag.body) then
      vec:SetUnpacked(cmd[k+4],cmd[k+5],cmd[k+6])
      if share<1 then local w=p:GetAngleVelocity() vec:Sub(w) vec:Mul(share) vec:Add(w) end
      p:SetAngleVelocityInstantaneous(vec)
     end
     if p:IsAsleep() then p:Wake() end
    elseif i<12 and (i<=2 or armResistance>0) and not st.externalGrip and i~=st.frozen and not (st.drag and i==st.drag.body) then
     local spin=p:GetAngleVelocity()
     local wanted=Vector(cmd[k+4],cmd[k+5],cmd[k+6])
     local rate=wanted:Length()
     if rate>100 then wanted:Mul(100/rate) end
     local change=wanted-spin
     local magnitude=change:Length()
     if magnitude>0 then p:SetAngleVelocityInstantaneous(spin+change*(math.min(1,200*dt/magnitude)*(i<=2 and 1 or armResistance))) end
    end
   end
  end
  if st.first then told(st) end
 end
 if neck then
  if st.supported then
   D.Neck(st,dt)
   if st.neckActive then st.angularMotors=bit.bor(st.angularMotors,2^2) end
  end
 else
  st.neckActive=nil st.neckYaw=nil st.neckUp=nil st.neckRoll=nil
 end
 local d=st.drag
 if d then d.lift=d.body and cmd[d.body*7+3] or 0 D.Hold(st,dt) end
 return true
end
-- The physics gun's hold: st.drag (body: which of the 18, at: the held point in that body's own frame, to: where
-- the gun has it, most: the fastest it is taken there, when that is not the hold's own, free: along the ground
-- only, up and down being the engine's: lift, its last word for the held body). dt: the tick.
function D.Hold(st,dt)
 local d=st.drag
 local p=d and d.body and d.to and st.bodies[d.body]
 if p and IsValid(p) and p:IsMotionEnabled() then
  local point=p:LocalToWorld(d.at)
  local v=(d.to-point)*D.HOLD_RATE
  local load,weight=1,0
  if st.supported then load,weight=supportedLoad(st,p) end
  local spin
  if d.angle then
   local a=p:GetAngles()
   spin=Vector(M.GunSpin(a,d.angle))*8
   local speed=spin:Length()
   if speed>D.ROTATE_SPEED then spin:Mul(D.ROTATE_SPEED/speed) end
   local was=p:GetAngleVelocity()
   local change=spin-was local amount=change:Length()
   local changeMax=D.ROTATE_ACCEL*dt*load
   if amount>changeMax then spin=was+change*(changeMax/amount) end
   -- The beam holds the point clicked, which can be offset from the centre of mass.
   local qx,qy,qz,qw=M.AngleQuat(a.p,a.y,a.r)
   local omega=Vector(M.QRot(qx,qy,qz,qw,spin.x,spin.y,spin.z))*(math.pi/180)
   v=v+omega:Cross(p:LocalToWorld(p:GetMassCenter())-point)
  else spin=p:GetAngleVelocity()*D.HOLD_SPIN end
  local freeZ=d.free and not st.supported
  if freeZ then v.z=0 end
  local speed,most=v:Length(),d.most or (st.supported and D.CARRY_SPEED or D.HOLD_MOST)
  if speed>most then v:Mul(most/speed) end
  if freeZ then
   v.z=d.lift or 0
   -- Leave room for the rise and fall of a step. If a level beam holds an
   -- upper-body point and the gait stumbles, it still supports that point.
   if d.stand and d.body<12 and not d.view and d.footAt and CurTime()-d.footAt<.65 then
    local level=math.min(d.to.z,d.z0 or d.to.z)
    local sag=level-point.z-math.max(3,st.bind.hips*.09)
    if sag>0 then v.z=math.max(v.z,math.min(sag*8,65)) end
   end
  end
  if st.supported then
   local was=p:GetVelocity()
   local dv=v-was
   local length=dv:Length()
   local changeMax=D.CARRY_ACCEL*dt*load
   if length>changeMax then v=was+dv*(changeMax/length) end
   if weight>0 then v=v-physenv.GetGravity()*(dt*weight) end
  end
  if p:IsAsleep() then p:Wake() end
  p:SetVelocityInstantaneous(v)
  p:SetAngleVelocityInstantaneous(spin)
 end
end
-- In flight preserve the character's momentum. On the ground an impact or a constraint
-- can leave one limb moving much faster than the torso. A mass-weighted mean then turns
-- that local kick into a launch of every resting body. Use the median motion of the bones
-- as the ground reference and remove only the excess speed of each individual body.
local function median(values)
 table.sort(values)
 local half=#values/2
 return (values[math.floor(half+.5)]+values[math.floor(half)+1])*.5
end
function D.SettleHandoff(st,grounded,share)
 share=share or 1
 local reference,mass=Vector(),0
 local xs,ys,zs={},{},{}
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) then
   local v,m=p:GetVelocity(),p:GetMass()
   reference:Add(v*m) mass=mass+m
   if grounded then xs[#xs+1]=v.x ys[#ys+1]=v.y zs[#zs+1]=v.z end
  end
 end
 if mass<=0 then return end
 if grounded then reference:SetUnpacked(median(xs),median(ys),median(zs)) else reference:Mul(1/mass) end
 local cap=grounded and 24 or 100
 local residual,motion=Vector(),{}
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) then
   local v=p:GetVelocity()-reference
   local speed=v:Length() if speed>cap then v:Mul(cap/speed) end
   motion[i]=v
   if not grounded then residual:Add(v*p:GetMass()) end
  end
 end
 if not grounded then residual:Mul(1/mass) end
 for i,v in pairs(motion) do
  local p=st.bodies[i]
  local current=p:GetVelocity()
  local change=reference+v-residual-current
  if change:LengthSqr()>.000001 then p:SetVelocityInstantaneous(current+change*share) end
  local spin=p:GetAngleVelocity() local speed=spin:Length()
  local limit=grounded and 55 or 150
  if speed>limit then p:SetAngleVelocityInstantaneous(spin*(1-share*(1-limit/speed))) end
 end
end

D.SettleCorpse=D.SettleHandoff
-- The first Source contact steps can separate overlapping hulls after the motor has
-- already let go. Limit that residual motion briefly, leaving gravity and contacts live.
local settling={}
function D.GroundHandoff(st,now) settling[st.ent]={st=st,at=now} end
-- Whether anything is still to be put right on a body that nobody drives any more.
function D.Pending() return next(settling)~=nil or next(restoringLegs)~=nil or next(restoringArms)~=nil end
function D.EndSettling(ent) settling[ent]=nil end
function D.IsSettling(ent) return settling[ent]~=nil end
function D.ClearSettling() for ent in pairs(settling) do settling[ent]=nil end end
function D.SettleTick(now)
 D.RestorePendingLegs(now) D.RestorePendingArms(now)
 for ent,record in pairs(settling) do
  local age=now-record.at
  if age>=.5 or not IsValid(ent) or ent:IsPlayerHolding() then settling[ent]=nil
  else D.SettleHandoff(record.st,true,math.Clamp((.5-age)/.25,0,1)) end
 end
end
function D.Grip(st,body)
 D.Ungrip(st)
 local p,masses=st.bodies[body],st.bind and st.bind.masses
 if not (IsValid(p) and masses) then return end
 local total=0 for i=1,18 do total=total+(tonumber(masses[i]) or 0) end
 if not p:IsMotionEnabled() then p:EnableMotion(true) end
 p:Wake()
 local own=p:GetMass()
 st.grip={body=body,mass=own,inertia=p:GetInertia()}
 local heavy=math.Clamp(math.max(own,total*D.GRIP_SHARE),.5,500)
 if heavy>own then p:SetMass(heavy) end
 -- A forearm's long axis has very little inertia. Give the held joint enough
 -- rotational leverage for the hanging mass, using half the fitted leg height
 -- as its radius in metres. The other joints keep their own inertia and motion.
 local radius=st.bind.hips*.0254*.5
 local minInertia=total*radius*radius
 local inertia=p:GetInertia()
 if math.min(inertia.x,inertia.y,inertia.z)<minInertia then
  p:SetInertia(Vector(math.max(inertia.x,minInertia),math.max(inertia.y,minInertia),math.max(inertia.z,minInertia)))
 end
 if body>4 and body<12 then
  local least,i=minInertia*D.CHAIN_SHARE,M.BLEND_PARENT[body]
  st.grip.chain={}
  while i and i>2 do
   local q=st.bodies[i]
   if IsValid(q) then
    local v=q:GetInertia() st.grip.chain[i]=v
    q:SetInertia(Vector(math.max(v.x,least),math.max(v.y,least),math.max(v.z,least)))
   end
   i=M.BLEND_PARENT[i]
  end
 end
 M.Muscles.Weigh(st)
end
function D.Ungrip(st)
 local g=st.grip st.grip=nil
 local p=g and st.bodies[g.body]
 if g and g.chain then for i,v in pairs(g.chain) do local q=st.bodies[i] if IsValid(q) then q:SetInertia(v) end end end
 if IsValid(p) then
  p:SetMass(g.mass)
  if g.inertia then p:SetInertia(g.inertia) end
  M.Muscles.Weigh(st)
 end
end
-- Held by the gun off its feet, lifted, fallen or taken where it lay, a character hangs as one that is carried: its
-- trunk firm, its limbs loose (the engine's carried, without its own spring: the game's physics holds the body). The
-- user's report of 2026-12-02 on the pull of the rounds before: "too active and unstable, or might even feel too
-- light". One that is on its feet when the gun takes it is held by the same hold and is told nothing: it keeps its
-- balance (active.lua's gunHold). Let go, a carried one finds its feet if it stands, and breaks its fall if it does
-- not.
function D.Held(st,on)
 local N,id=K.N,st.id
 if not id then return end
 if on then
  -- What the engine was doing ends, and its own muscles have the body (active_muscles.lua) for as long as it hangs.
  N.StopTask(id) N.Send(id,'stopAllBehaviours')
  M.Muscles.Begin(st,'held',CurTime())
 else
  -- (Let go where it can stand, it gets the agent that stands it in this very tick: active.lua's after.)
  if st.standNow then M.Muscles.End(st,true) return end
  M.Muscles.End(st)
  N.Send(id,'stopAllBehaviours')
  if (st.upright or 0)>=M.DOWN_UPRIGHT then N.Balance(id) else N.CatchFall(id) end
 end
end
return D
