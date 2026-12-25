-- The Dynamic Active Ragdoll's body shapes (ADR 0305): the server's, and only while its switch is on (active.lua
-- includes this file and calls it; nothing here runs by itself).
--
-- A character the engine moves, or a living one that carries shapes, has 18 colliders in the game's physics: one for
-- each body of its carrier's ragdoll, of that body's own shape (the hull the importer made, from the rig), never sent
-- to a client, never hit by a trace, colliding with neither the map nor each other. Props, players, vehicles and
-- other characters' shapes meet them, so the game's own physics says what a crate does to an arm and what an arm does
-- to a crate. They are needed because nothing else in the game can do it: an NPC collides as one box, and the ragdoll
-- that shows an engine-driven body is placed, not simulated (its own bodies' collisions are off meanwhile).
--
-- A set of shapes is in one of two modes:
--  * 'shadow': each follows a bone of a living NPC that plays its own animation, as a physics shadow the game's
--    physics may push back (the Advanced MMD Animation Player's dancers collide the same way). Two shadows never
--    collide in Source, so these leave players and other NPCs to the NPC's own box. What hits one is told to
--    active.lua (B.OnTouch), which hurts the NPC and, at a hard enough touch, hands it to the engine;
--  * 'plain': each is an ordinary body without gravity, given every tick the velocity that takes it to where the
--    engine has its body (the module's Drive). What the game's physics did to it instead is read back the next tick
--    and handed to the engine as an impulse (the module's Feel). Measured in the PoC: with nothing in the way such a
--    body ends every tick exactly where it was sent, at exactly the velocity it was given.
-- Changing a shape's mode builds its physics again (1.4 ms each), so a set changes a few shapes a tick (B.Work).
local M=mmdhl.active if not (M and SERVER) then return end
local B=M.Bodies or {} M.Bodies=B
B.CLASS='mmdhl_active_part'
-- An NPC from Sandbox's NPC list can still name an older, already mounted carrier.
-- Its animation stays on that model. At its first physical takeover, use the same
-- saved collision profile and anatomical limits a new library ragdoll would receive.
local function sameProfile(a,b)
 if a==b then return true end
 if type(a)~='table' or type(b)~='table' then return false end
 for k,v in pairs(a) do if not sameProfile(v,b[k]) then return false end end
 for k in pairs(b) do if a[k]==nil then return false end end
 return true
end
-- And a library character has that range from the start: the joint ranges of a spawn are asked of anatomy.lua's
-- SpawnPhysics (server.lua), whose answer for an NPC gets its shoulders here while the switch is on. (Only its fit from
-- Sandbox's NPC list is made below. Without this none of the library's characters ever had them.)
do
 local A=mmdhl.anatomy
 if A and A.SpawnPhysics then
  A.SpawnPhysicsOwn=A.SpawnPhysicsOwn or A.SpawnPhysics
  function A.SpawnPhysics(options)
   local profile=A.SpawnPhysicsOwn(options)
   local role=istable(options) and options.role or nil
   if M.active and (role=='citizen' or role=='combine') then return M.WithShoulders(profile,A.HARD_LIMITS) end
   return profile
  end
  -- (Whether or not the switch is still on: the physics editor takes a setting's ranges off again before it shows or
  -- saves a character's profile.)
  if A.WithoutHardLimits then
   A.WithoutHardLimitsOwn=A.WithoutHardLimitsOwn or A.WithoutHardLimits
   function A.WithoutHardLimits(profile) return A.WithoutHardLimitsOwn(M.WithoutShoulders(profile)) end
  end
 end
end
-- c: the character; rig: the carrier it plays its animation on. Returns the carrier its body is made of now, and true while
-- a better one is still being made. That is made in the background (native.RequestCarrierFit, as a spawn's is), asked for as
-- soon as a player is near: until it is there, and when it cannot be made, its own carrier does. Its first touch or hit
-- had built it on the game's thread, within that tick.
B.fits=B.fits or {}
function B.NPCPhysics(c,rig)
 local npc=c.npc local options=npc.MMDOptions
 if c.physicalSource==rig then return c.physicalRig end
 if not (options and options.rigManifest and not options.animationReference and mmdhl.anatomy) then c.physicalSource=rig c.physicalRig=rig return rig end
 local native,ask=mmdhl.native,c.physicalAsk
 if not ask or ask.rig~=rig then
  local saved=mmdhl.LoadSavedFit(rig.asset) or {}
  local earlier=rig.physicsOverrides
  local physics=options.physicsOverrides or saved.physics or mmdhl.anatomy.WithoutHardLimits(earlier)
  local fit={role=rig.role,gender=options.gender,scale=options.scale,mass=saved.mass or rig.mass,
   physicsOverrides=physics,collisionOverrides=saved.bodies,collisionOverrideScale=saved.scale,excludedMaterials=saved.excludedMaterials}
  fit.physicsOverrides=mmdhl.anatomy.SpawnPhysics(fit)
  if sameProfile(fit.physicsOverrides or {},earlier or {}) and not saved.bodies and (not saved.mass or saved.mass==rig.mass) then
   c.physicalSource=rig c.physicalRig=rig return rig
  end
  fit.boneMap=mmdhl.SavedBoneMap(rig.asset)
  local opts,why=mmdhl.ActorOptions(fit)
  if not opts then return B.Settle(c,rig,nil,why) end
  ask={rig=rig,json=util.TableToJSON(opts),since=SysTime()} c.physicalAsk=ask
  -- (Another character of the same kind had it made already.)
  local made=B.fits[rig.key]
  if made and made.json==ask.json then return B.Settle(c,rig,made.built) end
 end
 if not ask.built then
  local ready,why=true,nil
  -- (The module fits only a model the server has at hand, and refuses any other. A spawn from the library has loaded it; a
  -- character from the NPC tab came with a finished carrier, and nobody had.)
  if native.RequestAsset and native.AssetReady then
   ready,why=native.AssetReady(rig.asset)
   if ready==false then local ok,err=native.RequestAsset(rig.asset) if not ok then ready,why=nil,err end end
  end
  if ready and native.RequestCarrierFit then ready,why=native.RequestCarrierFit(rig.asset,ask.json) end
  if ready==false and SysTime()-ask.since<30 then return rig,true end
  if not ready then return B.Settle(c,rig,nil,why or 'it took too long') end
  local err ask.built,err=mmdhl.Decode(native.PrepareCarrier(rig.asset,ask.json))
  if not ask.built then return B.Settle(c,rig,nil,err) end
  -- (Its files are made known the next time it is asked for: one part a tick.)
  return rig,true
 end
 if not mmdhl.ReadyActor(ask.built) then return B.Settle(c,rig,nil,'its files are not there') end
 if mmdhl.PublishRig then mmdhl.PublishRig(ask.built) end
 B.fits[rig.key]={json=ask.json,built=ask.built}
 return B.Settle(c,rig,ask.built)
end
-- That is settled for this character, one way or the other.
function B.Settle(c,rig,built,why)
 c.physicalAsk=nil c.physicalSource=rig c.physicalRig=built or rig
 if not built then M.server.say(nil,'NPC %d keeps its own physics model: %s',c.npc:EntIndex(),tostring(why)) end
 return c.physicalRig
end
-- How many shapes of a set are built or rebuilt in one tick.
B.PER_TICK=4
-- What a shape's PhysicsCollide said since the last tick (active.lua takes and empties it), at most B.MOST_TOUCHES.
B.touches=B.touches or {}
B.MOST_TOUCHES=96

-- The shapes' entity class, made known to the game when the switch first goes on (active.lua): while it is off the
-- game has no such class.
function B.Register()
 if B.registered then return end
 B.registered=true
 local ENT={Type='anim',Base='base_anim',Spawnable=false,AdminOnly=true,DisableDuplicator=true,DoNotDuplicate=true,
  PhysgunDisabled=true,m_tblToolsAllowed={},MMDHLActivePart=true,MMDHLSceneExcluded=true}
 function ENT:Initialize() self:DrawShadow(false) end
 function ENT:UpdateTransmitState() return TRANSMIT_NEVER end
 -- No trace ever finds a shape: bullets, tools and the physics gun meet the NPC or the ragdoll that is seen.
 function ENT:TestCollision() end
 function ENT:OnTakeDamage() end
 function ENT:GravGunPickupAllowed() return false end
 function ENT:GravGunPunt() return false end
 function ENT:PhysicsCollide(data)
  local set=self.MMDHLSet local list=B.touches
  if not set or #list>=B.MOST_TOUCHES then return end
  local other=data.HitEntity
  if not IsValid(other) then return end
  local theirs=data.HitObject
  local was,now=data.TheirOldVelocity,data.TheirNewVelocity
  list[#list+1]={set=set,index=self.MMDHLIndex,other=other,mass=IsValid(theirs) and theirs:GetMass() or 0,speed=data.Speed or 0,
   pos=Vector(data.HitPos),was=was and Vector(was) or Vector(),now=now and Vector(now) or (was and Vector(was) or Vector())}
 end
 scripted_ents.Register(ENT,B.CLASS)
end

-- Which pairs collide (the ShouldCollide hook, on while the switch is; only pairs with a shape in them are asked).
-- The map and the brushes that do not move by physics are the engine's own ground; a set's shapes pass each other
-- (they overlap at every joint); two sets meet only when one of them is the engine's. A pane of the glass add-on is
-- the engine's too (ADR 0307): a wall of its world until the body breaks it (active_world.lua), and a shape that met
-- the pane itself would crack it by the glass add-on's rule for props, part by part, whatever the body does.
function B.ShouldCollide(a,b)
 local ap,bp=a.MMDHLActivePart==true,b.MMDHLActivePart==true
 if not (ap or bp) then
  -- A ragdoll the game's physics moves for the engine (active_drive.lua) meets everything a ragdoll meets, but: a
  -- pane of glass is the engine's wall until the body breaks it by its weight (active_world.lua), and a weapon on
  -- the ground is not kicked about by the feet of the character that dropped it.
  local ah,bh=a.MMDHLHosted==true,b.MMDHLHosted==true
  if ah or bh then
   local other=ah and b or a
   if other.NLGlassDefinition or other:IsWeapon() then return false end
  end
  return nil
 end
 if ap and bp then
  if a.MMDHLSet==b.MMDHLSet then return false end
  return a.MMDHLLive==true or b.MMDHLLive==true
 end
 local other=ap and b or a
 if other:IsWorld() then return false end
 if other:GetSolid()==SOLID_BSP and other:GetMoveType()~=MOVETYPE_VPHYSICS then return false end
 if other.NLGlassDefinition then return false end
 -- Nor a weapon: one that lies on the ground is kicked about by a walking character's shapes (an NPC that went for
 -- the pistol it had dropped kicked it away with its own foot, the first PoC run of the third round).
 if other:IsWeapon() then return false end
 return nil
end

-- A rig's 18 hulls as the physics takes them: {points, mins, maxs, centre, radius} for each body, once per rig
-- (centre: the middle of its box, in the body's own frame; radius: the middle one of the box's three half sizes, how
-- far the part reaches toward a thing it meets side on).
local shapes={}
function B.Shapes(rig)
 local key=rig.key
 local known=shapes[key]
 if known~=nil then return known or nil end
 shapes[key]=false
 local out={}
 for _,body in ipairs(istable(rig.bodies) and rig.bodies or {}) do
  for i=0,17 do
   if not out[i] and body.name=='ValveBiped.Bip01_'..M.BODIES[i] and istable(body.hull) and #body.hull>=4 then
    local points,mins,maxs={},Vector(math.huge,math.huge,math.huge),Vector(-math.huge,-math.huge,-math.huge)
    for k,h in ipairs(body.hull) do
     local v=Vector(tonumber(h[1]) or 0,tonumber(h[2]) or 0,tonumber(h[3]) or 0) points[k]=v
     mins.x,mins.y,mins.z=math.min(mins.x,v.x),math.min(mins.y,v.y),math.min(mins.z,v.z)
     maxs.x,maxs.y,maxs.z=math.max(maxs.x,v.x),math.max(maxs.y,v.y),math.max(maxs.z,v.z)
    end
    local half={(maxs.x-mins.x)*.5,(maxs.y-mins.y)*.5,(maxs.z-mins.z)*.5}
    table.sort(half)
    out[i]={points=points,faces=body.faces,mins=mins,maxs=maxs,centre=(mins+maxs)*.5,radius=half[2]}
   end
  end
 end
 for i=0,17 do if not out[i] then return nil,'the rig has no hull for '..M.BODIES[i] end end
 shapes[key]=out
 return out
end
function B.Forget() for k in pairs(B.fits) do B.fits[k]=nil end for k in pairs(shapes) do shapes[k]=nil end for k in pairs(B.touches) do B.touches[k]=nil end end

-- A set of 18 shapes for `owner` (the NPC, or the ragdoll brought to life: a shape never collides with its owner, and
-- goes when it goes), each where place(i) says body i is (position, angles), weighing masses[i+1] kilograms. The
-- shapes have no physics yet: B.SetMode says what they are to be and B.Work builds them.
function B.Make(owner,rig,masses,place)
 local hulls,why=B.Shapes(rig) if not hulls then return nil,why end
 local set={owner=owner,bodies={},count=0}
 for i=0,17 do
  local pos,ang=place(i)
  local e=ents.Create(B.CLASS)
  if not (IsValid(e) and pos and ang) then if IsValid(e) then e:Remove() end B.Remove(set) return nil,'no entity' end
  e:SetPos(pos) e:SetAngles(ang) e:SetOwner(owner) e:Spawn()
  e.MMDHLSet=set e.MMDHLIndex=i
  owner:DeleteOnRemove(e)
  set.bodies[i]={ent=e,shape=hulls[i],mass=math.Clamp(tonumber(masses and masses[i+1]) or 5,.1,500)}
  set.count=i+1
 end
 return set
end
-- Another owner for a set: a living character's shapes go on with the body that stood in for it when it dies (the
-- NPC itself is removed a moment later, and what it owned with it).
function B.Rehome(set,owner,was)
 for i=0,17 do
  local b=set.bodies[i]
  if b and IsValid(b.ent) then
   if IsValid(was) then was:DontDeleteOnRemove(b.ent) end
   b.ent:SetOwner(owner) owner:DeleteOnRemove(b.ent)
  end
 end
 set.owner=owner
end
-- Whether every shape of a set is still there.
function B.Whole(set)
 if set.gone then return false end
 for i=0,17 do local b=set.bodies[i] if not (b and IsValid(b.ent)) then set.gone=true return false end end
 return true
end
function B.Remove(set)
 if not set then return end
 for i=0,17 do local b=set.bodies[i] if b and IsValid(b.ent) then b.ent:Remove() end set.bodies[i]=nil end
 set.gone=true
end
-- What the set is to be: 'shadow' or 'plain'. Shapes of another mode are parked (they collide with nothing) until
-- B.Work has built them again.
function B.SetMode(set,mode)
 if set.want==mode then return end
 set.want=mode set.ready=false
 for i=0,17 do
  local b=set.bodies[i]
  if b and b.mode and b.mode~=mode and IsValid(b.phys) then b.phys:EnableCollisions(false) end
 end
end
local function build(set,i)
 local b=set.bodies[i] local e=b.ent local mode=set.want
 if not IsValid(e) then return false end
 if not e:PhysicsInitConvex(b.shape.points) then return false end
 e:SetSolid(SOLID_VPHYSICS) e:SetMoveType(MOVETYPE_VPHYSICS)
 -- Without a model an entity has no bounds; with custom collisions and no trace answer it is still found by nothing.
 e:SetCollisionBounds(b.shape.mins,b.shape.maxs) e:EnableCustomCollisions(true) e:SetCustomCollisionCheck(true)
 if mode=='shadow' then e:MakePhysicsObjectAShadow(true,true) end
 local p=e:GetPhysicsObject() if not IsValid(p) then return false end
 p:EnableGravity(false) p:EnableDrag(false) p:SetDamping(0,0) p:SetMass(b.mass) p:Wake()
 if set.parked then p:EnableCollisions(false) end
 b.phys=p b.mode=mode b.centre=p:GetMassCenter() set.centres=nil
 e.MMDHLLive=mode=='plain' or nil
 e:CollisionRulesChanged()
 return true
end
-- Builds up to B.PER_TICK shapes that are not in the set's mode yet. Returns true once every one is.
function B.Work(set)
 if set.ready or set.gone then return set.ready==true end
 local done,left=0,0
 for i=0,17 do
  local b=set.bodies[i]
  if b and b.mode~=set.want then
   if done<B.PER_TICK then
    if build(set,i) then done=done+1 else b.failed=(b.failed or 0)+1 left=left+1 end
   else left=left+1 end
  end
 end
 if left==0 then set.ready=true end
 return set.ready==true
end
-- Out of the physics for a while (a body that lies as the game's own ragdoll), and back.
function B.Park(set,parked)
 parked=parked==true
 if set.parked==parked then return end
 set.parked=parked
 for i=0,17 do
  local b=set.bodies[i]
  if b and IsValid(b.phys) then b.phys:EnableCollisions(not parked and b.mode==set.want) if not parked then b.phys:Wake() end end
 end
end
-- Shapes that waited out of the physics are its again, where the bones are now (they are put there: moved there, they would sweep
-- through whatever is between).
function B.Resume(set,npc,bones)
 if not set.parked then return end
 for i=0,17 do
  local b=set.bodies[i]
  local m=b and IsValid(b.phys) and npc:GetBoneMatrix(bones[i])
  if m then b.phys:SetPos(m:GetTranslation(),true) b.phys:SetAngles(m:GetAngles()) end
 end
 B.Park(set,false)
end
-- Each shape's centre of mass in its own frame, 54 numbers, for the module's Centres (given again when it changed).
function B.Centres(set)
 if set.centres then return nil end
 local out={}
 for i=0,17 do local b=set.bodies[i] local c=b and b.centre out[i*3+1],out[i*3+2],out[i*3+3]=c and c.x or 0,c and c.y or 0,c and c.z or 0 end
 set.centres=out
 return out
end

-- Shadows: each follows its bone of `npc` (bones[i]: the bone of body i), `lead` ahead of it (a vector or nil:
-- how far the NPC has moved since its bones were made, active_model.lua's M.ShapeLead).
local ahead=Vector()
function B.Follow(set,npc,bones,dt,lead)
 if set.parked then return end
 for i=0,17 do
  local b=set.bodies[i]
  if b and b.mode=='shadow' and IsValid(b.phys) then
   local m=npc:GetBoneMatrix(bones[i])
   if m then
    local at=m:GetTranslation()
    if lead then ahead:Set(at) ahead:Add(lead) at=ahead end
    b.phys:UpdateShadow(at,m:GetAngles(),dt)
   end
  end
 end
end
-- Plain shapes as the game's physics left them: out[1..216], 12 numbers each (the module's Feel). One that is not
-- built yet reads as zeros: the module then takes it for never seen, pushes nothing for it and has it put in place.
function B.Read(set,out)
 for i=0,17 do
  local b=set.bodies[i] local k=i*12 local p=b and b.phys
  if b and b.mode=='plain' and not set.parked and IsValid(p) then
   local pos,a,v,w=p:GetPos(),p:GetAngles(),p:GetVelocity(),p:GetAngleVelocity()
   out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6]=pos.x,pos.y,pos.z,a.p,a.y,a.r
   out[k+7],out[k+8],out[k+9],out[k+10],out[k+11],out[k+12]=v.x,v.y,v.z,w.x,w.y,w.z
  else for n=1,12 do out[k+n]=0 end end
 end
 return out
end
-- What the module's Drive says each shape is to do (cmd[1..126], 7 numbers each); pose: where the bodies are to be
-- (108 numbers), for the ones that are put in place.
local vec,ang,zero=Vector(),Angle(),Vector()
function B.Send(set,cmd,pose)
 if set.parked then return end
 for i=0,17 do
  local b=set.bodies[i] local p=b and b.phys
  if b and b.mode=='plain' and IsValid(p) then
   local k=i*7
   if cmd[k+7]~=0 then
    local n=i*6
    vec:SetUnpacked(pose[n+1],pose[n+2],pose[n+3]) ang:SetUnpacked(pose[n+4],pose[n+5],pose[n+6])
    p:SetPos(vec,true) p:SetAngles(ang) p:SetVelocityInstantaneous(zero) p:SetAngleVelocityInstantaneous(zero)
   else
    vec:SetUnpacked(cmd[k+1],cmd[k+2],cmd[k+3]) p:SetVelocityInstantaneous(vec)
    vec:SetUnpacked(cmd[k+4],cmd[k+5],cmd[k+6]) p:SetAngleVelocityInstantaneous(vec)
   end
   if p:IsAsleep() then p:Wake() end
  end
 end
end
return B
