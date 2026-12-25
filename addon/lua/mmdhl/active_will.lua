-- Hostile means hostile (ADR 0563): a character that hates a player wants him from the moment it is there until one of the two is
-- dead. The game's soldiers forget: hit once, taken by the engine and given back, one stood alert, held its wound, looked at the
-- player and did nothing more; round a corner it lost him.
--
--  * As an NPC (Will.Want, a few times a second): the nearest player it may attack is its enemy; it knows where he is, behind
--    walls too; it is in combat; without a weapon it goes for one that lies about; and when it neither goes, fires nor strikes
--    for longer than its patience it is given something to do.
--  * While its body is the engine's: short reactions (Will.HASTE), no hand on the wound, the gun on the player all the while
--    (active_weapon.lua), and in combat the moment it is itself again (Will.Returned).
--
-- Respects ai_disabled, ai_ignoreplayers and notarget. Off with the setting (mmdhl_active_ragdoll_hostile 0).
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local H={} M.Will=H
local random,min=math.random,math.min

-- How often each of them is asked, how far it looks for a player, how long after it lost sight of him it is told again where he
-- is, how long it may stand about, and the share of a friendly one's waits and codas that a hostile one takes.
H.EVERY,H.RANGE,H.RIDER,H.TOLD,H.PATIENCE,H.HASTE=.3,9000,2500,2,.55,.3
-- How far it goes for a weapon when it has none, and within what reach it strikes.
H.ARMS,H.REACH=900,72
-- The game's schedules in which an NPC does nothing against anybody (idle, alert, facing, standing, a failed chase).
local IDLE={} for _,n in ipairs({0,1,2,3,5,6,7,8,9,10,12,13,14,15,16,18,19,38}) do IDLE[n]=true end
H.IDLE=IDLE

local function off(name) local v=GetConVar(name) return v~=nil and v:GetBool() end
function H.On() return K.setting('hostile',1)~=0 and not off('ai_disabled') and not off('ai_ignoreplayers') end
-- (Asked every tick: as it was a tenth of a second ago.)
H.on=false
-- Whether a body's character is on its way to a player; and the share of the ordinary waits it takes.
function H.Hot(st) return st.hostile==true and H.on and not st.dead and st.npc~=nil end
function H.Haste(st) return H.Hot(st) and H.HASTE or 1 end

-- The player it wants: the nearest one it hates that it may attack, or nil; and how far away, squared. (keep: the one it is after
-- already. It leaves him only for one who is a good deal nearer: between two it would turn to and fro.)
function H.Prey(npc,keep)
 local at,best,far,way=npc:GetPos(),nil,H.RANGE*H.RANGE,nil
 for _,p in ipairs(player.GetAll()) do
  if p:Alive() and not p:IsFlagSet(FL_NOTARGET) then
   local d=p:GetPos():DistToSqr(at) local as=p==keep and d*.5 or d
   if as<far and d<H.RANGE*H.RANGE and (not p:InVehicle() or d<H.RIDER*H.RIDER) and npc:Disposition(p)==D_HT then best,far,way=p,as,d end
  end
 end
 return best,way or far
end
-- Whether an NPC, or the body that stands in for one, hates a player (for the life layer too: anger instead of pain).
function H.Hostile(ent)
 if not IsValid(ent) then return false end
 if not ent:IsNPC() then
  local st=M.Driven()[ent]
  if not st then return false end
  if st.hostile~=nil then return st.hostile end
  ent=st.npc if not IsValid(ent) then return false end
 end
 if ent.MMDHLHostile then return true end
 for _,p in ipairs(player.GetAll()) do if ent:Disposition(p)==D_HT then return true end end
 return false
end
M.Hostile=H.Hostile

-- Whether an NPC can do anything with a weapon: one of the game's own list for them (add-ons put theirs there), or one this file's
-- bodies fire. (Not a camera, a tool, a medical kit, or a scripted one that knows no NPC: it would count as armed and never fire.)
function H.Usable(w)
 local class=w:GetClass()
 if M.Guns.FIRE[class] then return true end
 -- (The game copies the whole list for whoever asks: read once in ten seconds, while there is one that looks for a weapon.)
 local now=CurTime()
 if not H.usable or now>=H.usableTill then
  H.usable,H.usableTill={},now+10
  for _,x in pairs(list.Get('NPCUsableWeapons')) do if x.class then H.usable[x.class]=true end end
 end
 return H.usable[class]==true
end
-- The nearest weapon that lies about and that nobody holds.
local function weaponNear(npc)
 local at,best,far=npc:GetPos(),nil,H.ARMS*H.ARMS
 for _,w in ipairs(ents.FindInSphere(at,H.ARMS)) do
  if w:IsWeapon() and H.Usable(w) and not IsValid(w:GetOwner()) and not IsValid(w:GetParent()) then
   local d=w:GetPos():DistToSqr(at) if d<far then best,far=w,d end
  end
 end
 return best
end
-- What it does next when it stood about: strike in reach, fire at whom it sees, else go there.
function H.Kick(npc,prey,sees,far,kicks)
 local armed=IsValid(npc:GetActiveWeapon())
 -- (A shot that does not come, its gun not ready, a friend in the way: the next time it goes for him.)
 local what=far<H.REACH*H.REACH and SCHED_MELEE_ATTACK1 or sees and armed and (kicks or 0)%2==0 and SCHED_RANGE_ATTACK1 or SCHED_CHASE_ENEMY
 npc:SetSchedule(what)
 return what
end
-- Its own first thought when it is hurt, or when its gun is empty, is to run for cover: one that had just got up three metres from him turned her
-- back, went through a door and fired nothing for eight seconds. One that goes away from a player who is no further than H.NEAR_HIM inches, for
-- H.TURNS seconds, comes round again: it reloads where it stands when its gun is empty, fires when it sees him, else goes for him. Not again within
-- H.AGAIN seconds (a way round something begins with some steps away), and not when it runs from a danger it has heard, a grenade.
H.NEAR_HIM,H.TURNS,H.AGAIN=900,.3,2.5
local HEARS_DANGER=50
function H.Flees(npc,c,prey,far,now)
 if far>H.NEAR_HIM*H.NEAR_HIM or now<(c.turnsAt or 0) then c.fleesAt=nil return false end
 local v=K.pace(npc,c) local speed=math.sqrt(v.x*v.x+v.y*v.y)
 if speed<60 then c.fleesAt=nil return false end
 local a,b=npc:GetPos(),prey:GetPos() local x,y=b.x-a.x,b.y-a.y
 if v.x*x+v.y*y>-.45*speed*math.sqrt(x*x+y*y) or npc:HasCondition(HEARS_DANGER) then c.fleesAt=nil return false end
 c.fleesAt=c.fleesAt or now
 if now-c.fleesAt<H.TURNS then return false end
 c.fleesAt=nil c.turnsAt=now+H.AGAIN
 return true
end
-- Whom it wants weighs more with it than anybody else (the game's own list of whom it hates, and how much), and so the game keeps him
-- for its enemy by itself. Told again and again whom to fight, while the game takes the nearest one it sees each time it thinks, a
-- soldier between two enemies was turned round three times a second and fired at neither.
H.WEIGHT=99
function H.Weigh(npc,c,prey)
 local w=c.weighs
 if w and w.prey~=prey then
  if IsValid(w.prey) then npc:AddEntityRelationship(w.prey,D_HT,w.was) end
  c.weighs=nil w=nil
 end
 if prey and not w then
  local _,was=npc:Disposition(prey)
  c.weighs={prey=prey,was=tonumber(was) or 0}
  npc:AddEntityRelationship(prey,D_HT,H.WEIGHT)
 end
end
-- Several of them after one player stand in each other's way, and the game's soldiers that are in no squad shot each other in the back: the one
-- in front lay there before he had fired. What a friend of its fires does nothing to it while it is after a player (the game's own word for
-- that, a capability); it is as it was when that is over.
function H.Friends(npc,c,on)
 local cap=CAP_FRIENDLY_DMG_IMMUNE
 if not cap or (c.immune==true)==on then return end
 if on then
  if bit.band(npc:CapabilitiesGet(),cap)~=0 then return end
  c.immune=true npc:CapabilitiesAdd(cap)
 else c.immune=nil npc:CapabilitiesRemove(cap) end
end
-- Who has hurt it from near (another NPC, a next bot) is dealt with first, for some seconds (active.lua says so).
H.STRUCK,H.NEARER=4,.35
-- For how long it is let finish what its class does standing, seconds.
H.LET=3.5
function H.Struck(c,by)
 if IsValid(by) and not by:IsPlayer() and (by:IsNPC() or by:IsNextBot()) then c.struckBy,c.struckAt=by,CurTime() end
end
-- The game's schedule for one that somebody has frozen (a flash grenade, a tool): it stays so.
local FROZEN=73
-- One look at one of them. c: its record (active.lua's chars). ours: it is still in our own freeze, at the hand-back.
function H.Want(npc,c,now,ours)
 if not ours and npc:GetCurrentSchedule()==FROZEN then
  -- (Our own thaw takes a thought of its: a moment later.)
  if c.prey and now-(c.backAt or -9)<1 then c.willAt=now+.05 else c.idleAt=nil end
  return
 end
 local prey,far=H.Prey(npc,c.prey)
 if not prey then H.Weigh(npc,c,nil) H.Friends(npc,c,false) c.prey=nil c.idleAt=nil return end
 local by=c.struckBy
 if by then
  if now-c.struckAt<H.STRUCK and IsValid(by) and by:Health()>0 and npc:Disposition(by)==D_HT and by:GetPos():DistToSqr(npc:GetPos())<far*H.NEARER^2 then H.Weigh(npc,c,nil) c.idleAt=nil return end
  c.struckBy=nil
 end
 H.Weigh(npc,c,prey)
 local enemy=npc:GetEnemy() if not IsValid(enemy) then enemy=nil end
 local state=npc:GetNPCState()
 -- (A script, a machine or its own death has it.)
 if state~=NPC_STATE_NONE and state~=NPC_STATE_IDLE and state~=NPC_STATE_ALERT and state~=NPC_STATE_COMBAT then return end
 -- (Whether it sees him is asked only when it matters: that is a ray through the map each time.)
 local sees local told=now-(c.toldAt or -100)
 if enemy~=prey then npc:SetEnemy(prey) end
 if enemy~=prey or told>=1 then
  sees=npc:Visible(prey)
  if enemy~=prey or sees or told>=H.TOLD then c.toldAt=now npc:UpdateEnemyMemory(prey,prey:GetPos()) end
 end
 if state~=NPC_STATE_COMBAT then npc:SetNPCState(NPC_STATE_COMBAT) end
 if c.prey~=prey then
  c.prey=prey H.Friends(npc,c,true)
  -- (The game's own word for a soldier that keeps coming.)
  if npc:GetClass()=='npc_combine_s' and not c.presses then c.presses=true npc:SetKeyValue('tacticalvariant','1') end
 end
 if not IsValid(npc:GetActiveWeapon()) and now>=(c.armAt or 0) then
  c.armAt=now+4
  local w=weaponNear(npc)
  if w then npc:SetTarget(w) npc:SetSchedule(SCHED_NEW_WEAPON) c.idleAt=nil return end
 end
 if H.Flees(npc,c,prey,far,now) then
  local w=npc:GetActiveWeapon()
  c.idleAt=nil
  if SCHED_RELOAD and IsValid(w) and w:GetMaxClip1()>0 and w:Clip1()<=0 then npc:SetSchedule(SCHED_RELOAD) return end
  if sees==nil then sees=npc:Visible(prey) end
  H.Kick(npc,prey,sees,far,sees and 0 or 1) return
 end
 -- Does it do anything? (It goes, has just fired or struck, or reloads.)
 local act=npc:GetActivity()
 local busy=K.pace(npc,c):LengthSqr()>20*20 or now-(c.firedAt or -100)<H.PATIENCE or act==ACT_RELOAD or act==ACT_MELEE_ATTACK1 or act==ACT_RANGE_ATTACK1
 if busy then c.idleAt=nil c.kicks=nil return end
 -- (A grenade, an energy ball, a blow of its own kind: it stands still for that, and is let finish it.)
 local does=npc:GetSequenceActivityName(npc:GetSequence()) or ''
 if does:find('ATTACK2',1,true) or does:find('SPECIAL',1,true) or does:find('THROW',1,true) or does:find('ALTFIRE',1,true) or does:find('RELOAD',1,true) or does:find('MELEE',1,true) then
  c.doesAt=c.doesAt or now
  if now-c.doesAt<H.LET then c.idleAt=nil return end
 else c.doesAt=nil end
 c.idleAt=c.idleAt or now
 -- (Where it does not see him and nothing came of it, there is no way to him: it is asked less and less often. A search for a
 -- way that does not exist is the dearest one there is.)
 if sees==nil then sees=npc:Visible(prey) end
 local wait=(IDLE[npc:GetCurrentSchedule()] and H.EVERY or H.PATIENCE*1.6)*(sees and 1 or min(2^(c.kicks or 0),H.GIVES_UP))
 if now-c.idleAt>=wait then c.idleAt=nil H.Kick(npc,prey,sees,far,c.kicks) c.kicks=(c.kicks or 0)+1 end
end
H.GIVES_UP=16
-- Every tick: whose turn it is.
function H.Tick(now)
 if now<(H.nextAt or 0) then return end H.nextAt=now+.1
 local was=H.on
 H.on=H.On()
 if not H.on then
  -- (Switched off: whom it fights, and how, is the game's again.)
  if was then for npc,c in pairs(M.Characters()) do if IsValid(npc) then H.Weigh(npc,c,nil) H.Friends(npc,c,false) c.prey=nil if c.presses then c.presses=nil npc:SetKeyValue('tacticalvariant','0') end end end end
  return
 end
 for npc,c in pairs(M.Characters()) do
  if now>=(c.willAt or 0) and IsValid(npc) then
   c.willAt=now+H.EVERY*(.8+.4*random())
   if npc:Health()>0 and not M.Waiting(npc) and not npc.MMDHLUnseen and not npc:GetNW2Bool('MMDVMDNPCDancing',false) then H.Want(npc,c,now) end
  end
 end
end
-- It is itself again: in combat before it may move, instead of alert, turning about and forgetting.
function H.Returned(st,npc)
 if not H.On() or not H.Hostile(npc) then return false end
 local c=st.char if not c then return false end
 -- (It is still frozen in this tick: what it is told to do comes with its next turn.)
 local now=CurTime()
 c.toldAt=nil c.idleAt=nil c.kicks=nil c.armAt=now+.2
 c.backAt=now
 H.Want(npc,c,now,true)
 c.willAt=now+.15
 -- (And then at once: it has stood about for long enough. Its own first thought is to take cover.)
 if c.prey then c.idleAt=now-H.GIVES_UP end
 return c.prey~=nil
end
-- Whom a hostile one's body keeps its gun on: the player it wants, while the way there is free (looked for three times a second).
local look={mask=MASK_OPAQUE,output={}}
function H.Target(st,now)
 if now>=(st.preyAt or 0) then
  st.preyAt=now+.33 st.prey=nil
  local p=IsValid(st.npc) and H.Prey(st.npc) or nil
  local chest=st.bodies[2]
  if p and IsValid(chest) then
   look.start=chest:GetPos() look.endpos=p:EyePos() look.filter={st.ent,st.npc,p}
   if util.TraceLine(look).Fraction>=1 then st.prey=p end
  end
 end
 return IsValid(st.prey) and st.prey:Alive() and st.prey or nil
end
return H
