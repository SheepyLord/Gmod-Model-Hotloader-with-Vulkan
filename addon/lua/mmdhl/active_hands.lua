-- The Dynamic Active Ragdoll's fingers (ADR 0307): each client's own, and only while the switch is on (active.lua
-- includes this file and starts it; while the switch is off nothing here runs: no hook, and no bone is touched).
--
-- A Model Hotloader carrier's animations do not move its fingers: a living NPC's hands stay in the bind pose, flat,
-- also round the weapon it holds, and so did the hands of a body the engine moved. The server says what each hand of
-- a character is doing in one number on the entity (MMDHLActiveHands, active_model.lua's M.HandCode: relaxed, a
-- grip, a clench, spread, limp, a claw; active_weapon.lua decides which), and this file moves the fingers there with
-- bone manipulation (drawn only, as the Dynamic Ragdoll Collision Joint poses a lying ragdoll's fingers): each joint
-- eases toward its state's angle at that state's speed (M.HAND_RATE: a hand that breaks a fall opens fast, one that
-- goes limp sinks), and a relaxed hand near the eye never holds quite still. A character that changes faces (the
-- NPC, then the body that stands in for it, then the NPC again) keeps its fingers where they were. A hand whose
-- fingers something else posed (the Finger Poser, a dance) is left alone.
local M=mmdhl.active if not (M and CLIENT) then return end
local A=mmdhl.anatomy
local H=M.Hands or {} M.Hands=H
-- How far from the eye fingers are still moved (inches), how often the characters are looked through (seconds), the
-- least change that is put on a bone (degrees), and a relaxed hand's idle motion: how far (degrees), how often a
-- second, and within what distance of the eye.
H.RANGE,H.SCAN,H.CHANGE,H.IDLE,H.IDLE_RATE,H.IDLE_RANGE=2500,.25,.2,2.5,.35,700
local RAD=math.pi/180
local held=setmetatable({},{__mode='k'})     -- [entity]=its hands while this file moves them (false: it has no fingers)
local models={}                              -- per rig: the two hands' finger chains (false: none)
local zero=Angle(0,0,0)
local function close(a,p,y,r,tolerance)
 return math.abs(math.AngleDifference(a.p,p))<=tolerance and math.abs(math.AngleDifference(a.y,y))<=tolerance and math.abs(math.AngleDifference(a.r,r))<=tolerance
end
-- The finger chains of a rig's hands (anatomy_model.lua's: each joint's bone, its flexion axis, how far it is bent in
-- the bind pose, its angle in a relaxed hand and its limits).
local function handModels(rig)
 local key=rig.key or rig
 local m=models[key]
 if m==nil then
  m={}
  for _,side in ipairs({1,-1}) do
   m[side]=A.SetupHand(rig,side)
  end
  if not (m[1] or m[-1]) then m=false end
  models[key]=m
 end
 return m or nil
end
-- Puts an entity's finger bones back as they were before this moved them (if nothing else has changed them since).
local function releaseHand(ent,h)
 for _,f in ipairs(h.fingers) do
  for k,set in pairs(f.set) do
   local b=f.bones[k]
   if b and close(ent:GetManipulateBoneAngles(b),set[1],set[2],set[3],.01) then ent:ManipulateBoneAngles(b,zero) end
   f.set[k]=nil
  end
 end
end
local function letGo(ent,rec)
 if not IsValid(ent) then return end
 for _,h in pairs(rec.hands) do if not h.posed then releaseHand(ent,h) end end
end
-- An entity's hands: nil when it has no rig yet, false when its rig has no fingers.
local function setup(ent)
 local rig=mmdhl.GetRig(ent) if not istable(rig) then return nil end
 local m=handModels(rig) if not m then return false end
 -- The Dynamic Ragdoll Collision Joint's fingers let go of it first (anatomy.lua).
 if A.LetFingers then A.LetFingers(ent) end
 local rec={hands={},fresh=true}
 for side,hand in pairs(m) do
  local h={side=side,fingers={},posed=false}
  for n,f in ipairs(hand.fingers) do
   local bones={}
   for k,c in ipairs(f.chain) do
    local b=ent:LookupBone(c.bone) bones[k]=b or false
    -- Posed by something else (the Finger Poser, another add-on): this hand stays as it is.
    if not b or not close(ent:GetManipulateBoneAngles(b),0,0,0,.01) then h.posed=true end
   end
   h.fingers[n]={model=f,bones=bones,theta={0,0,0},set={},turn=n*1.7+side}
  end
  rec.hands[side]=h
 end
 return rec
end
-- A character that changes faces keeps its fingers: the angles of the one it was a moment ago. True when it had one.
local function inherit(ent,rec)
 local from=ent:GetNW2Entity('MMDHLFormerActor')
 local other=IsValid(from) and held[from]
 if not other then return false end
 for side,h in pairs(rec.hands) do
  local o=other.hands[side]
  if o then
   for n,f in ipairs(h.fingers) do
    local g=o.fingers[n]
    if g then f.theta[1],f.theta[2],f.theta[3]=g.theta[1],g.theta[2],g.theta[3] end
   end
  end
 end
 return true
end
local function apply(ent,h)
 -- Check the entire hand before writing a single joint. A tool can pose just the thumb tip.
 for _,f in ipairs(h.fingers) do
  for k,b in ipairs(f.bones) do
   local set=f.set[k]
   if b and not close(ent:GetManipulateBoneAngles(b),set and set[1] or 0,set and set[2] or 0,set and set[3] or 0,.01) then
    releaseHand(ent,h) h.posed=true return
   end
  end
 end
 for _,f in ipairs(h.fingers) do
  for k,c in ipairs(f.model.chain) do
   local b,set=f.bones[k],f.set[k]
   if b then
    local a=c.axis local x,y,z,w=A.QAxis(a[1],a[2],a[3],f.theta[k]*RAD)
    local p,yw,r=A.QuatAngles(x,y,z,w)
    if not set then ent:ManipulateBoneAngles(b,Angle(p,yw,r)) f.set[k]={p,yw,r}
    elseif math.abs(p-set[1])+math.abs(yw-set[2])+math.abs(r-set[3])>H.CHANGE then
     ent:ManipulateBoneAngles(b,Angle(p,yw,r)) set[1],set[2],set[3]=p,yw,r
    end
   end
  end
 end
end
-- One frame of an entity's hands. code: the server's number; idle: near enough for a relaxed hand's own motion.
local function step(ent,rec,code,dt,now,idle)
 local fresh=rec.fresh rec.fresh=nil
 for side,h in pairs(rec.hands) do
  if not h.posed then
   local state=M.HandOf(code,side) or 0
   local rate=M.HAND_RATE[state] or 8
   -- A weapon or a hand braced on the ground keeps its own pose. On free hands,
   -- let a brief Life cue through the normal joint limits and easing.
   local life=mmdhl.life
   local free=state==M.HAND.relaxed or state==M.HAND.limp or state==M.HAND.tense
   local cue=free and life and life.FingerCue and life.FingerCue(ent,side,true)
   if cue then rate=math.max(rate,17) end
   for _,f in ipairs(h.fingers) do
    local sway=idle and state==M.HAND.relaxed and math.sin(now*H.IDLE_RATE*2*math.pi+f.turn)*H.IDLE or 0
    for k,c in ipairs(f.model.chain) do
     local offset=k<3 and sway/k or 0
     if cue then offset=offset+life.FingerDelta(cue,f.model.index,k) end
     local target=M.HandTarget(state,k,c.base or c.rest,c.lo,c.hi,c.bindFlex,f.model.index,offset)
     -- (One first seen is in its state at once: nobody saw its hand flat.)
     f.theta[k]=fresh and target or M.HandEase(f.theta[k],target,rate,dt)
    end
   end
   local ok,err=pcall(apply,ent,h)
   if not ok then h.posed=true ErrorNoHalt('[Model Hotloader active] fingers: '..tostring(err)..'\n') end
  end
 end
end
local nextScan,lastFrame=0,nil
local function think()
 local now=RealTime()
 local dt=math.Clamp(now-(lastFrame or now),0,.1) lastFrame=now
 local eye=EyePos()
 local range=H.RANGE*H.RANGE
 if now>=nextScan then
  nextScan=now+H.SCAN
  for _,ent in ipairs(mmdhl.Entities()) do
   if held[ent]==nil and ent:GetNW2Int('MMDHLActiveHands',0)>=M.HAND_DRIVEN and eye:DistToSqr(ent:GetPos())<range
    and not mmdhl.PresentationSuppressed(ent) then
    local rec=setup(ent)
    if rec then
     if inherit(ent,rec) then rec.fresh=nil end
     held[ent]=rec
    elseif rec==false then held[ent]=false end
   end
  end
 end
 if dt<=0 then return end
 for ent,rec in pairs(held) do
  if rec then
   if not IsValid(ent) then held[ent]=nil
   else
    local code=ent:GetNW2Int('MMDHLActiveHands',0)
    if code<M.HAND_DRIVEN then letGo(ent,rec) held[ent]=nil
    elseif mmdhl.PresentationSuppressed(ent) then rec.hidden=true
    else
     -- Seen again (an NPC put back where its body stood): its fingers are where the body's were.
     if rec.hidden then rec.hidden=nil inherit(ent,rec) end
     local d=eye:DistToSqr(ent:GetPos())
     if d<range then step(ent,rec,code,dt,now,d<H.IDLE_RANGE*H.IDLE_RANGE) end
    end
   end
  end
 end
end
-- Whether this file moves an entity's fingers now (the Dynamic Ragdoll Collision Joint leaves those to it).
function H.Holds(ent) return H.active==true and held[ent]~=nil and held[ent]~=false end
function H.SetActive(on)
 on=on==true
 if on==H.active then return end
 H.active=on
 if on then
  nextScan,lastFrame=0,nil
  hook.Add('Think','MMDHL.ActiveHands',think)
 else
  hook.Remove('Think','MMDHL.ActiveHands')
  for ent,rec in pairs(held) do if rec then letGo(ent,rec) end held[ent]=nil end
 end
end
if M.active then H.SetActive(true) end
return H
