-- The Dynamic Active Ragdoll's weapons and hands (ADR 0307). The server's, and only while the switch is on
-- (active.lua includes this file and calls it; nothing here runs by itself).
--
-- A living NPC that the engine takes over holds a weapon more often than not. In the second round the weapon was
-- hidden with the NPC and the body staggered empty-handed. Now (the user's request of 2026-12-02):
--  * the weapon goes with the body: it rides the hand of the ragdoll that stands in for the NPC, as it rode the
--    NPC's (G.Take), and goes back to the NPC with the hand-back (G.Back);
--  * or it is let go: a big one (a rifle, a shotgun: two hands' work) at the first hit, a small one (a pistol, a
--    submachine gun, a stick) at the third, at a hit in the arm that holds it, at a shock, or when the body goes
--    down; any at death (G.Event; active_model.lua's M.WeaponFate, the setting mmdhl_active_ragdoll_weapons). The
--    game drops it (NPC:DropWeapon), here from the body's hand and moving as the hand moved; an NPC the map forbids
--    to leave weapons keeps its own, unseen. Back on its feet, the NPC goes for a weapon that lies near (G.Back);
--  * a staggering character looks at whoever hit it, and one that kept a gun it can point with one hand points it
--    there (G.Aim; the module's Attacker). With mmdhl_active_ragdoll_aim at 2 it also fires when the engine says the
--    gun is on its mark (the module's GunReady): shots of the NPC's own, with its weapon's damage;
--  * the hands. What each hand of a character is doing is one number the server keeps on the entity
--    (MMDHLActiveHands, active_model.lua's M.HandCode): a grip on what it holds, a clench in a shock, a spread to
--    break a fall, limp when down. Each client moves the fingers (active_hands.lua). A living NPC that plays its own
--    animation has one too (G.OwnHands): a Model Hotloader carrier's animations leave the fingers in the bind pose,
--    flat, also round a weapon.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local G=M.Guns or {} M.Guns=G
local SF_NO_WEAPON_DROP=8192

-- How long after the hand-back the NPC looks for the weapon it lost, and how near it must lie (inches).
G.FETCH_AFTER,G.FETCH_RANGE=1.2,400
-- How long a character keeps looking at who hit it (seconds since the last hit), and the guns one hand can point,
-- with what a shot of the NPC's does (the game's own figures for its NPCs): damage, the least seconds between two,
-- the spread, the ammunition, the sound. A shot is let off only within G.AIM_COS of the mark (the cosine of 12
-- degrees).
G.AIM_FOR,G.AIM_COS=4,.978
G.BARREL_COS=.87
-- The arm of a body the game's physics moves comes to rest beside where the engine points it: 7 degrees over it at 120
-- ticks, 13 to 20 at 66, where it hardly fired. What it misses by beyond the cosine G.AIM_NEAR (8 degrees) is taken off the
-- places the engine is told, over G.AIM_MEND seconds, by G.AIM_MOST of the way at most; only of an arm that is up (G.AIM_UP).
G.AIM_NEAR,G.AIM_UP,G.AIM_MEND,G.AIM_MOST=.9903,.8,.35,.45
G.FIRE={
 weapon_pistol={damage=3,gap=.4,spread=.03,ammo='Pistol',sound='Weapon_Pistol.NPC_Single'},
 weapon_smg1={damage=3,gap=.12,spread=.05,ammo='SMG1',sound='Weapon_SMG1.NPC_Single'},
 weapon_357={damage=30,gap=.9,spread=.02,ammo='357',sound='Weapon_357.Single'},
 weapon_alyxgun={damage=3,gap=.15,spread=.04,ammo='AlyxGun',sound='Weapon_Alyx_Gun.NPC_Single'},
 weapon_ar2={damage=3,gap=.12,spread=.04,ammo='AR2',sound='Weapon_AR2.NPC_Single'},
 weapon_shotgun={damage=3,pellets=7,gap=1,spread=.09,ammo='Buckshot',sound='Weapon_Shotgun.NPC_Single'},
}
-- What is no gun: a hand that has one of these may do what a hand does.
G.NO_GUN={weapon_crowbar=true,weapon_stunstick=true,weapon_fists=true,weapon_medkit=true,weapon_frag=true,weapon_slam=true,weapon_bugbait=true}

local function sizeOf(w)
 local lo,hi=w:GetModelBounds()
 local length=lo and hi and math.max(hi.x-lo.x,hi.y-lo.y,hi.z-lo.z) or nil
 return M.WeaponSize(w:GetClass(),w.GetHoldType and w:GetHoldType() or nil,length)
end
-- A weapon on a character's hand, as the game puts one there (a weapon follows its owner bone for bone).
local function attach(w,to)
 w:SetParent(to) w:AddEffects(EF_BONEMERGE) w:SetLocalPos(vector_origin) w:SetLocalAngles(angle_zero)
end

-- The NPC's weapon goes to the body that stands in for it (st.gun: ent, class, size, hidden, hits, kept).
function G.Take(st)
 local npc,rag=st.npc,st.ent
 local w=IsValid(npc) and npc:GetActiveWeapon()
 if not (w and IsValid(w) and IsValid(rag)) then return end
 st.gun={ent=w,class=w:GetClass(),size=sizeOf(w),hidden=w:GetNoDraw(),hits=0,kept=true}
 attach(w,rag)
end
-- And back to the NPC with the hand-back, or left where it fell: then the NPC goes for it once it stands.
local function fetch(npc,w)
 if not (M.active and IsValid(npc) and IsValid(w)) or npc:Health()<=0 or M.Waiting(npc) then return end
 if IsValid(npc:GetActiveWeapon()) or IsValid(w:GetOwner()) then return end
 if npc:GetPos():DistToSqr(w:GetPos())>G.FETCH_RANGE*G.FETCH_RANGE then return end
 -- The game's own schedule for a weapon on the ground: it walks there and picks it up.
 npc:SetTarget(w) npc:SetSchedule(SCHED_NEW_WEAPON)
end
function G.Back(st)
 local gun,npc=st.gun,st.npc
 st.gun=nil
 if not gun then return end
 local w=gun.ent
 if not (IsValid(w) and IsValid(npc)) then return end
 if gun.kept or gun.stowed then
  attach(w,npc) w:SetNoDraw(gun.hidden==true)
 elseif gun.dropped and K.setting('weapons',1)~=0 then
  timer.Simple(G.FETCH_AFTER,function() fetch(npc,w) end)
 end
end

local motion={}
local function handVelocity(st,hand)
 if st.id and K.N.Motion(st.id,motion) then return Vector(motion[67],motion[68],motion[69]) end
 return IsValid(hand) and hand:GetVelocity() or Vector()
end
-- Lets the weapon go, from the body's hand.
-- How a weapon's model lies in the hand: in the hand's own frame, once for each model, or false for one without that bone. (The game sets a
-- weapon down turned as it likes, and a rifle that had pointed at him lay across in the next picture.)
local grips={} G.grips=grips
local HAND='ValveBiped.Bip01_R_Hand'
local function inHand(model)
 local g=grips[model]
 if g~=nil then return g end
 g=false
 local e=isstring(model) and model~='' and ents.Create('prop_dynamic')
 if e and IsValid(e) then
  e:SetModel(model) e:SetPos(vector_origin) e:SetAngles(angle_zero) e:SetNoDraw(true) e:Spawn()
  local b=e:LookupBone(HAND) local m=b and e:GetBoneMatrix(b)
  if m then local p,a=WorldToLocal(vector_origin,angle_zero,m:GetTranslation(),m:GetAngles()) if p:LengthSqr()<60*60 then g={p,a} end end
  e:Remove()
 end
 grips[model]=g
 return g
end
function G.Drop(st,why)
 local gun,npc,rag=st.gun,st.npc,st.ent
 if not (gun and gun.kept) then return end
 local w=gun.ent
 gun.kept=false
 if not (IsValid(npc) and IsValid(w)) then return end
 if npc:HasSpawnFlags(SF_NO_WEAPON_DROP) then
  -- It is to leave no weapon: its own waits with it, unseen (and goes with it if it dies).
  attach(w,npc) w:SetNoDraw(true)
  gun.stowed=true
  return
 end
 -- The game drops it at the NPC's hand, and the NPC waits where the body's hips are, in the pose it was frozen in
 -- (under the floor, when the body lies): the weapon is moved by as much as the body's hand is from the NPC's.
 local bone=npc:LookupBone('ValveBiped.Bip01_R_Hand')
 local matrix=bone and npc:GetBoneMatrix(bone)
 local theirs=matrix and matrix:GetTranslation() or npc:WorldSpaceCenter()
 local hand=IsValid(rag) and rag:GetPhysicsObjectNum(11) or nil
 local ours=IsValid(hand) and hand:GetPos() or theirs
 local velocity=handVelocity(st,hand)
 local turned=IsValid(hand) and hand:GetAngles() or nil
 local lies=turned and inHand(w:GetModel()) or nil
 w:SetNoDraw(gun.hidden==true)
 npc:DropWeapon(w)
 if not IsValid(w) then st.gun=nil return end
 if w:GetOwner()==npc then
  -- The game kept it in its hand: it waits there, unseen.
  attach(w,npc) w:SetNoDraw(true)
  gun.stowed=true
  return
 end
 local at,a=w:GetPos()+(ours-theirs),nil
 if lies then at,a=LocalToWorld(lies[1],lies[2],ours,turned) end
 local ground=M.World.GroundUnder(at.x,at.y,at.z+12)
 if ground and at.z<ground+2 then at.z=ground+2 end
 w:SetPos(at) if a then w:SetAngles(a) end
 local p=w:GetPhysicsObject()
 if IsValid(p) then
  p:SetPos(at,true) if a then p:SetAngles(a) end
  p:SetVelocityInstantaneous(velocity+VectorRand()*20) p:AddAngleVelocity(VectorRand()*150) p:Wake()
 end
 gun.dropped=true
 K.say(st,'its %s (%s) is dropped: %s',gun.class,gun.size,tostring(why))
 K.ask('MMDHLActiveWeaponDropped',npc,w,rag)
end
-- Something happened to a character that holds a weapon: 'hit' (arm: in the arm that holds it), 'shock', 'down',
-- 'dead'.
function G.Event(st,event,arm)
 local gun=st.gun
 if not (gun and gun.kept) then return end
 if not IsValid(gun.ent) then st.gun=nil return end
 if event=='hit' then gun.hits=gun.hits+1 end
 local mode=K.setting('weapons',1)
 if M.WeaponFate(mode,gun.size,event,gun.hits,arm)=='drop' then
  -- (One that is after a player holds on to it far longer.)
  if mode==1 and M.Will.Hot(st) and M.HoldsOn(gun.size,event,gun.hits,arm,math.random()) then return end
  G.Drop(st,event)
 end
end

-- Who hit it ------------------------------------------------------------------------------------------------------
local places={}
local function shoot(st,gun,spec,target,now)
 if now<(gun.nextShot or 0) then return end
 local rag,w=st.ent,gun.ent
 local fore,hand=rag:GetPhysicsObjectNum(10),rag:GetPhysicsObjectNum(11)
 if not (IsValid(fore) and IsValid(hand) and IsValid(w)) then return end
 local from=hand:GetPos()
 local dir=from-fore:GetPos() dir:Normalize()
 local to=target:WorldSpaceCenter()-from to:Normalize()
 if dir:Dot(to)<G.AIM_COS then return end
 -- (And the gun itself, which lies along the hand: with a bent wrist it points at the sky while the arm points at him.)
 if hand:GetAngles():Forward():Dot(to)<G.BARREL_COS then return end
 gun.nextShot=now+spec.gap
 rag:FireBullets({Attacker=IsValid(st.npc) and st.npc or rag,Src=from+dir*8,Dir=dir,Spread=Vector(spec.spread,spec.spread,0),Num=spec.pellets or 1,
  Damage=spec.damage,Force=spec.damage*.5,Tracer=1,TracerName='Tracer',AmmoType=spec.ammo,IgnoreEntity=rag})
 w:EmitSound(spec.sound) w:MuzzleFlash()
end
G.Shoot=shoot
-- How far beside the mark the places told to the engine are to be, as a share of the way there (st.aimOff).
function G.Mend(st,rag,target,dt)
 local fore,hand=rag:GetPhysicsObjectNum(10),rag:GetPhysicsObjectNum(11)
 if not (IsValid(fore) and IsValid(hand)) then return nil end
 local from=hand:GetPos()
 local dir=from-fore:GetPos() dir:Normalize()
 local to=target:WorldSpaceCenter()-from local far=to:Length() to:Normalize()
 local off=st.aimOff if not off then off={0,0,0} st.aimOff=off end
 local along=dir:Dot(to)
 if along>G.AIM_UP and along<G.AIM_NEAR then
  local k=math.min(dt/G.AIM_MEND,1)
  off[1],off[2],off[3]=off[1]+(to.x-dir.x)*k,off[2]+(to.y-dir.y)*k,off[3]+(to.z-dir.z)*k
  local long=math.sqrt(off[1]*off[1]+off[2]*off[2]+off[3]*off[3])
  if long>G.AIM_MOST then local l=G.AIM_MOST/long off[1],off[2],off[3]=off[1]*l,off[2]*l,off[3]*l end
 end
 return off,far
end
-- Each tick for a body the engine moves; now nil ends it. st.threat: who hit it last, st.threatAt: when.
function G.Aim(st,now)
 local N=K.N
 local mode=K.setting('aim',1)
 local target,npc=st.threat,st.npc
 -- (Whoever hates a player has its eyes and its gun on him all the while, not only on who hit it last: active_will.lua.)
 local prey=now and mode>0 and M.Will.Hot(st) and M.Will.Target(st,now) or nil
 if prey then target=prey end
 local on=now and mode>0 and st.id and st.phase=='react' and IsValid(target) and IsValid(npc) and (prey or now-(st.threatAt or -math.huge)<G.AIM_FOR)
  and (target:IsPlayer() and target:Alive() or target:IsNPC() and target:Health()>0) and npc:Disposition(target)==D_HT
 if not on then
  if st.aiming then st.aiming=nil st.aimOff=nil if st.id then N.Attacker(st.id,nil) end end
  return
 end
 local gun=st.gun
 local spec=gun and gun.kept and G.FIRE[gun.class] or nil
 local hips,head=target:WorldSpaceCenter(),target:EyePos()
 places[1],places[2],places[3]=hips.x,hips.y,hips.z
 places[4],places[5],places[6]=hips.x+(head.x-hips.x)*.3,hips.y+(head.y-hips.y)*.3,hips.z+(head.z-hips.z)*.3
 places[7],places[8],places[9]=hips.x+(head.x-hips.x)*.6,hips.y+(head.y-hips.y)*.6,hips.z+(head.z-hips.z)*.6
 places[10],places[11],places[12]=head.x,head.y,head.z
 if spec and st.host then
  local off,far=G.Mend(st,st.ent,target,engine.TickInterval())
  if off then for n=1,10,3 do places[n],places[n+1],places[n+2]=places[n]+off[1]*far,places[n+1]+off[2]*far,places[n+2]+off[3]*far end end
 end
 -- (Whatever gun it is: told of none, the engine holds the palm of that hand against whoever hits it, bent back by 90 degrees, and the
 -- rifle in it stood on end for as long as it went on.)
 N.Attacker(st.id,places,gun~=nil and gun.kept==true and not G.NO_GUN[gun.class])
 st.aiming=true
 if spec and mode>=2 and N.GunReady(st.id) then shoot(st,gun,spec,target,now) end
end

-- Hands -----------------------------------------------------------------------------------------------------------
local o={}
local function clear() for k in pairs(o) do o[k]=nil end end
-- A living character that plays its own animation: a grip on what it holds, with both hands on a big weapon. Not
-- one that something else moves (a dancer of the Advanced MMD Animation Player: its motion has fingers of its own).
function G.OwnHands(c,npc)
 local code=0
 local moved=npc:GetNW2Bool('MMDVMDNPCDancing',false) or npc.MMDVMDNPCProxy~=nil or (MMDVMDNPC and istable(MMDVMDNPC.Playbacks) and MMDVMDNPC.Playbacks[npc]~=nil)
 -- (A character on its own animation whom the life layer has: its fingers are that layer's.)
 if K.setting('fingers',1)~=0 and not moved and not M.Acts.Theirs(npc) then
  clear()
  local w=npc:GetActiveWeapon()
  o.phase='own' o.holding=IsValid(w) o.two=o.holding and sizeOf(w)=='big'
  code=M.HandCode(M.HandStates(o))
 end
 if c.hands~=code then c.hands=code npc:SetNW2Int('MMDHLActiveHands',code) end
end
-- A body. s: the module's State, or nil for one the engine does not move; free: it is the game's own ragdoll now
-- (it lies, or it was let go). The Dynamic Ragdoll Collision Joint has its own fingers for those, where it is on.
function G.BodyHands(st,s,now,free)
 local ent=st.ent
 if not IsValid(ent) then return end
 local code=0
 local A=mmdhl.anatomy
 if K.setting('fingers',1)~=0 and not (free and A and A.active) then
  clear()
  local S=M.S
  o.phase=free and 'down' or st.phase
  o.dead=st.corpse==true or st.dead==true
  o.holding=st.gun~=nil and st.gun.kept==true
  o.two=o.holding and st.gun.size=='big'
  if s then o.shocked=s[S.shocked]~=0 o.burning=s[S.burning]~=0 o.catching=s[S.catching]~=0 end
  o.carried=st.carried==true
  o.hit=now-(st.hitAt or -math.huge)
  code=M.HandCode(M.HandStates(o))
 end
 if st.hands~=code then st.hands=code ent:SetNW2Int('MMDHLActiveHands',code) end
 -- A driven body's hands are this feature's, whoever has the face; one it says nothing of is the life layer's again, and
 -- so are they while it goes back to its animation.
 local life=mmdhl.life
 if life and life.Hands and M.Acts.Theirs(ent) then
  local mine=code~=0 and st.phase~='return'
  if st.handsMine~=mine then st.handsMine=mine if mine then life.Hands(ent,'active',false,false) else life.Hands(ent,'active') end end
 end
end
return G
