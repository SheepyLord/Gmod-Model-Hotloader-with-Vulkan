-- What bears on a ragdoll (the life layer; ADR 0564): somebody who stands on her, a crate, a car, another body. One answer for
-- all who want to know, whether a character's muscles, the Dynamic Active Ragdoll or nobody moves her, alive or dead:
--
--  mmdhl.life.Burden(ent)          nil, or {by= who or what, kind= 'player' | 'npc' | 'thing' | 'vehicle', body= her physics
--                                  body 0..17 it is on, mass= kg, since= CurTime() when it began, at= the middle of the foot or
--                                  of the edge that presses, in the world, new at each call, frozen= it cannot be moved}
--  hook MMDHLBurden(ent, burden)   when somebody or something begins to bear on her; with nil when it is over
--
-- Under two she has the heavier one. Server only. Nothing runs by itself here, and it does not ask for the layer's switch: who
-- asks (life_server.lua ten times a second for those near a player; active.lua for the bodies it has) keeps it going.
local Life=mmdhl.life
local max,min=math.max,math.min
Life.BURDEN_EVERY=.09  -- seconds an answer is good for
Life.BURDEN_KEEPS=.4   -- a step or a hop that long is still the same visit
Life.BURDEN_LEAST=10   -- kg: lighter things are not felt
local loads=setmetatable({},{__mode='k'})
local FEET={'ValveBiped.Bip01_L_Foot','ValveBiped.Bip01_R_Foot'}
local under={mask=MASK_SOLID}
-- Her body under a place: what a line down through it meets, else the nearest.
local function bodyAt(ent,pos,who)
 under.start,under.endpos,under.filter=pos+Vector(0,0,14),pos-Vector(0,0,22),who
 local tr=util.TraceLine(under)
 if tr.Entity==ent and tr.PhysicsBone then return tr.PhysicsBone end
 local best,bestD=0,math.huge
 for i=0,ent:GetPhysicsObjectCount()-1 do
  local ph=ent:GetPhysicsObjectNum(i)
  if IsValid(ph) then local d=ph:GetPos():DistToSqr(pos) if d<bestD then best,bestD=i,d end end
 end
 return best
end
-- The foot of somebody's that is nearer to that body of hers.
local function footOf(who,ent,body)
 local at,ph=who:GetPos(),ent:GetPhysicsObjectNum(body or 0)
 local to=IsValid(ph) and ph:GetPos() or at
 local best,bestD
 for _,name in ipairs(FEET) do
  local b=who:LookupBone(name) local pos=b and who:GetBonePosition(b)
  -- (A model whose bones the server has not set up gives its own origin, or nonsense.)
  if pos and pos:DistToSqr(at)<45*45 then local d=pos:DistToSqr(to) if not best or d<bestD then best,bestD=pos,d end end
 end
 return best or at
end
local function heft(ent)
 local n=ent:GetPhysicsObjectCount()
 if n<=1 then local ph=ent:GetPhysicsObject() return IsValid(ph) and ph:GetMass() or 0 end
 local all=0 for i=0,min(n,64)-1 do local ph=ent:GetPhysicsObjectNum(i) if IsValid(ph) then all=all+ph:GetMass() end end
 return all
end
-- Where a thing lies on her: the middle of what its bodies say they touch of her from above, and which body of hers has most of it.
local count={}
local function touches(thing,ent)
 local x,y,z,n=0,0,0,0
 for i in pairs(count) do count[i]=nil end
 for k=0,min(thing:GetPhysicsObjectCount(),4)-1 do
  local ph=thing:GetPhysicsObjectNum(k)
  if IsValid(ph) and ph.GetFrictionSnapshot then
   local middle=ph:LocalToWorld(ph:GetMassCenter())
   for _,c in ipairs(ph:GetFrictionSnapshot() or {}) do
    local other,at,way=c.Other,c.ContactPoint,c.Normal
    if at and IsValid(other) and other:GetEntity()==ent and middle.z>at.z+1 and (not way or math.abs(way.z)>.35) then
     x,y,z,n=x+at.x,y+at.y,z+at.z,n+1
     for i=0,ent:GetPhysicsObjectCount()-1 do if ent:GetPhysicsObjectNum(i)==other then count[i]=(count[i] or 0)+1 break end end
    end
   end
  end
 end
 if n==0 then return nil end
 local body,most=0,0 for i,c in pairs(count) do if c>most then body,most=i,c end end
 return Vector(x/n,y/n,z/n),body
end
-- Everybody and everything on her now, the heaviest: who, kind, mass, body, place.
local function heaviest(ent,old)
 local who,kind,mass,body,at,frozen
 local function take(e,k,m,b,p,f)
  -- (Of two alike the one that was there already.)
  if who==nil or m*(e==old and 1.25 or 1)>mass*(who==old and 1.25 or 1) then who,kind,mass,body,at,frozen=e,k,m,b,p,f end
 end
 for _,ply in ipairs(player.GetAll()) do
  if ply:Alive() and ply:GetGroundEntity()==ent then take(ply,'player',max(85,heft(ply)),nil,nil) end
 end
 -- The rest: what is in the space her body takes, and a hand's breadth over it.
 local lo,hi
 for i=0,ent:GetPhysicsObjectCount()-1 do
  local ph=ent:GetPhysicsObjectNum(i)
  if IsValid(ph) then
   local p=ph:GetPos()
   if not lo then lo,hi=Vector(p),Vector(p) else lo.x,lo.y,lo.z=min(lo.x,p.x),min(lo.y,p.y),min(lo.z,p.z) hi.x,hi.y,hi.z=max(hi.x,p.x),max(hi.y,p.y),max(hi.z,p.z) end
  end
 end
 if lo then
  for _,e in ipairs(ents.FindInBox(lo-Vector(9,9,7),hi+Vector(9,9,16))) do
   -- (The NPC that waits inside a body the Dynamic Active Ragdoll has stands on nobody.)
   if e~=ent and not e:IsPlayer() and IsValid(e) and not e:GetNW2Bool('MMDHLActiveTaken',false) then
    if e:IsNPC() or e.IsNextBot and e:IsNextBot() then
     if e:GetGroundEntity()==ent then take(e,'npc',max(60,heft(e))) end
    elseif not IsValid(e:GetParent()) and not e:IsWeapon() and (e:GetMoveType()==MOVETYPE_VPHYSICS or e:IsVehicle()) then
     local m=heft(e)
     if m>=Life.BURDEN_LEAST then
      local p,b=touches(e,ent)
      -- (Two that sleep say nothing of what they touch: what lay on her lies there still.)
      local load=loads[ent]
      if not p and load and load.by==e and load.localAt then local ph=e:GetPhysicsObject() if IsValid(ph) and ph:IsAsleep() then p,b=e:LocalToWorld(load.localAt),load.body end end
      if p then local ph=e:GetPhysicsObject() take(e,e:IsVehicle() and 'vehicle' or 'thing',m,b,p,IsValid(ph) and not ph:IsMotionEnabled() or nil) end
     end
    end
   end
  end
 end
 return who,kind,mass,body,at,frozen
end
local function tell(ent,load)
 local ok,err=pcall(hook.Run,'MMDHLBurden',ent,load)
 if not ok then ErrorNoHalt('[Model Hotloader] MMDHLBurden: '..tostring(err)..'\n') end
end
function Life.Burden(ent)
 if not IsValid(ent) or not ent:IsRagdoll() then return nil end
 local now,load=CurTime(),loads[ent]
 if not load then load={} loads[ent]=load end
 if now>=(load.next or 0) then
  load.next=now+Life.BURDEN_EVERY
  local who,kind,mass,body,at,frozen=heaviest(ent,load.by)
  if who then
   load.seen=now
   if load.by~=who then
    load.by,load.since,load.kind=who,now,kind
    load.new=true
   end
   load.mass,load.frozen=mass,frozen
   if at then load.localAt=who:WorldToLocal(at) load.body=body else load.localAt=nil load.body=bodyAt(ent,who:GetPos(),who) end
  elseif load.by~=nil and (not IsValid(load.by) or now-(load.seen or 0)>Life.BURDEN_KEEPS) then
   load.by,load.kind,load.since,load.localAt=nil,nil,nil,nil
   tell(ent,nil)
  end
 end
 if load.by==nil then return nil end
 if not IsValid(load.by) then load.next=0 return nil end
 load.at=load.localAt and load.by:LocalToWorld(load.localAt) or footOf(load.by,ent,load.body)
 if load.new then load.new=nil tell(ent,load) end
 return load
end
-- Who has something on her, for whoever keeps the question going: {[ragdoll]=burden}. (Weak: a removed one is gone.)
Life.burdens=loads
return Life.Burden
