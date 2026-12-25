-- The ways out of a body (ADR 0562): what one sees of a character never jumps.
--
-- A body stands in for a living NPC until that is itself again. The good way there is the usual one: it is steady on its
-- feet and its picture goes over to its animation (active.lua's goBack). Whatever cannot go that way used to put the NPC back
-- where the body was, standing, from one tick to the next: a get-up that something was in the way of, a call the engine's
-- module refused, the switch turned off. Now
--  * one that lies stays lying, as the game's own ragdoll, and gets up later (active.lua's bail);
--  * one that stands, and everybody when the engine is no more, is taken over here: its body goes to the place and the pose
--    its NPC will have, in as long as that is far, without the engine (Ways.Begin);
--  * one whose body somebody removed goes with it, where anybody could see it stand up out of nothing (Ways.Seen).
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local X={} M.Ways=X
local min,max,sqrt=math.min,math.max,math.sqrt

-- How fast such a picture moves, inches a second for the part that has the furthest way, and the least and the most time it
-- takes. (Somebody who lies has some 60 inches to go with the head: a second and a half, about as fast as one gets up.)
X.PACE,X.LEAST,X.MOST=42,.35,1.7
-- Those on their way over: {[state]=true}. They have a tick of their own, which is there while they are.
X.list=X.list or {}
local HOOK='MMDHL.ActiveWays'
local vec,ang=Vector(),Angle()

-- Whether anybody could see this place, or what is there: some player's surroundings hold it.
function X.Seen(pos,ent)
 for _,p in ipairs(player.GetAll()) do if p:TestPVS(pos) or IsValid(ent) and p:TestPVS(ent) then return true end end
 return false
end

-- One step of one of them. Returns false when it is over.
local function step(st,now)
 local npc,rag=st.npc,st.ent
 if not IsValid(npc) then
  -- (It went, or was killed by something, on the way: its picture goes with it.)
  st.npc=nil K.forget(st) if IsValid(rag) then rag:Remove() end
  return false
 end
 if not IsValid(rag) then K.handBack(st,st.why) return false end
 local k=(now-st.crossAt)/st.crossFor
 if k>=1 then K.handBack(st,st.why,true) return false end
 -- Its own pose is read again on the way: for a moment after it was moved an NPC's bones are not yet those of where it is.
 if not st.crossRead and now-(st.npcAt or 0)>=M.NPC_SETTLED then st.crossRead=true K.poseOf(st,st.crossTo) end
 local pose=M.BlendStaged(M.Moves.Joints(st.bind,st.rig),st.crossFrom,st.crossTo,k,st.crossOut,st.faceSeed)
 for i=0,17 do
  local p=st.bodies[i]
  if not IsValid(p) then K.handBack(st,st.why) return false end
  local n=i*6
  vec:SetUnpacked(pose[n+1],pose[n+2],pose[n+3]) ang:SetUnpacked(pose[n+4],pose[n+5],pose[n+6])
  if p:IsMotionEnabled() then p:EnableMotion(false) end
  p:SetPos(vec,true) p:SetAngles(ang)
  -- (A sleeping body is not sent to the players.)
  if p:IsAsleep() then p:Wake() end
 end
 return true
end
local function tick()
 local now=CurTime()
 for st in pairs(X.list) do
  local ent=st.ent
  local ok,on=pcall(step,st,now)
  -- (One that fails is struck off, and its character is there: active.lua's leave.)
  if not ok then X.list[st]=nil K.fail('a way back',on) K.leave(ent,st) elseif not on then X.list[st]=nil end
 end
 if next(X.list)==nil then hook.Remove('Tick',HOOK) end
end

-- (Begun in a tick, as it mostly is, it must not add to the list of hooks that is just being walked: some would be left out.)
local function on() if next(X.list)~=nil then hook.Add('Tick',HOOK,tick) end end
-- Takes a living character's body over to its NPC. Returns false when there is nothing to go from or to: then its NPC is put
-- back at once, as the last resort.
function X.Begin(st,why)
 local npc,rag=st.npc,st.ent
 if X.list[st] then return true end
 if not (IsValid(npc) and IsValid(rag)) then return false end
 local from,to={},{}
 if not K.readBodies(st,from) then return false end
 -- Out of the engine's hands, and out of every other: a gun that has it, muscles, a face that was put on it.
 K.disengage(st)
 if not K.seat(st,to) then return false end
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) then p:EnableMotion(false) p:EnableCollisions(false) end
 end
 local far=0
 for i=0,17 do local n=i*6 far=max(far,sqrt((from[n+1]-to[n+1])^2+(from[n+2]-to[n+2])^2+(from[n+3]-to[n+3])^2)) end
 local now=CurTime()
 st.phase='cross' st.phaseAt=now st.why=why
 st.crossFrom,st.crossTo,st.crossOut=from,to,{}
 st.crossAt,st.crossFor,st.crossRead=now,min(max(far/X.PACE,X.LEAST),X.MOST),false
 X.list[st]=true
 timer.Simple(0,on)
 K.say(st,'its picture goes over to its animation in %.2f s, without the engine (%s; %.0f units)',st.crossFor,tostring(why),far)
 return true
end
-- One that is hit or killed on the way over is the game's ragdoll again, where it is.
function X.Drop(st)
 if not X.list[st] then return false end
 X.list[st]=nil
 for i=0,17 do local p=st.bodies[i] if IsValid(p) then p:EnableCollisions(true) p:EnableMotion(true) p:Wake() end end
 return true
end
-- Everybody who is still on the way is there now (the map ends).
function X.Finish()
 for st in pairs(X.list) do X.list[st]=nil if IsValid(st.npc) then K.handBack(st,st.why) end end
 hook.Remove('Tick',HOOK)
end
X.Tick=tick
return X
