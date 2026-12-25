-- Somebody stands on her, something lies on her (ADR 0563; what it is says the life layer, life_burden.lua): whoever lies there
-- and lives wants it off, and gets it off. The breath goes out of her, her head comes up to see who it is, a hand and then both
-- go to the foot that stands there and push; her knees draw up, her heels dig in, she rocks and rolls about her length, in
-- bouts with pauses in between, no two alike; and after a few of them she throws herself to one side and whoever it was stumbles
-- off that way, a crate slides down. Who is badly hurt holds on to the foot and gives up. The dead do nothing of their own.
--
--  Burden.Load(st, now)             what bears on a body now, or nil
--  Burden.Press(st, now, dt, load, share)   one step of it, for a body whose muscles are ours (kind 'lie')
--  mmdhl.active.Shove(ply, dir, strength)   lets a player feel the ground move under him: a sway of the view and a small shove,
--                                   at full strength a stumble off to that side; as strong as mmdhl_active_ragdoll_push says.
--                                   For the plain ragdolls' own struggle too (life_server.lua).
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local U,V=M.Muscles,M.Moves
local R={} M.Burden=R
-- Those on their way out from under somebody: {[state]={by, at, x, y, ...}} (see Out from under it).
local slips=setmetatable({},{__mode='k'})
R.slips=slips
local max,min,abs,sin,cos,sqrt=math.max,math.min,math.abs,math.sin,math.cos,math.sqrt
local rand=math.Rand
local RAD=math.pi/180

-- Bouts before she gets it off (from, to), their length and the pauses between them, seconds.
R.BOUTS,R.BOUT,R.PAUSE={1.3,2.9},{.95,1.6},{.35,.95}
-- How fast her trunk rocks (degrees a second at full strength, times a second) and throws itself over (degrees a second, for how
-- long), and how quickly it can get there (degrees a second, a second). RADIUS: of a trunk that rolls on the floor, inches.
R.ROCK,R.BEAT,R.HEAVE,R.HEAVES,R.HARD,R.RADIUS=105,{1.0,1.5},235,.55,{1500,3000},4.6
-- Under this share of her strength she does not get anybody off: she holds the foot, and gives up after some bouts.
R.WEAK=.36
-- What a stumble is: inches a second to the side and up (the game keeps whoever rises slower than 140 on the ground, and the ground
-- has him still again after a step: 148 is a hop of 18 inches, a jump is 200). And what she can give a thing, kilogram inches a
-- second.
R.STUMBLE,R.HOP,R.GIVES=125,152,11000
-- What moves slower than that when she heaves (above some 180 kg) she comes out from under instead, and so she does with whatever
-- lies on her again within so many seconds after she threw it off.
R.HEAVY,R.AGAIN=60,12
-- How high a foot comes up for its next hold, inches.
R.STEPS=4.5

-- What a player feels ----------------------------------------------------------------------------------------------------
-- off: the ragdoll he stands on, when it is none of this file's (the life layer's): for the moment of a stumble the two do not touch.
function M.Shove(ply,dir,strength,off)
 strength=min(max(tonumber(strength) or 0,0),1)*K.setting('push',100)/100
 if strength<=0 or not (IsValid(ply) and ply:IsPlayer() and ply:Alive()) or ply:InVehicle() or ply:GetMoveType()~=MOVETYPE_WALK then return false end
 local x,y=dir.x,dir.y local l=sqrt(x*x+y*y)
 if l<.01 then x,y,l=1,0,1 end x,y=x/l,y/l
 -- The view goes with the feet, and the head comes after.
 local yaw=ply:EyeAngles().y*RAD
 local ahead,right=x*cos(yaw)+y*sin(yaw),x*sin(yaw)-y*cos(yaw)
 ply:ViewPunch(Angle((1.1+2.2*ahead)*strength,.8*right*strength,-(4.2*right+.6)*strength))
 if strength>=.55 then
  -- Off to the side, with a hop that carries him over what lies there.
  -- (Whatever he was falling or rising at before: the hop is that much, or the ground keeps him.)
  ply:SetVelocity(Vector(x*R.STUMBLE*strength,y*R.STUMBLE*strength,R.HOP-ply:GetVelocity().z))
  if IsValid(off) then R.LetGo(off,ply) end
 else
  -- (The ground takes most of it again at once: a sway of some inches.)
  ply:SetVelocity(Vector(x*120*strength,y*120*strength,0))
 end
 return true
end

function R.Load(st,now)
 local life=mmdhl.life
 if st.dead or st.kind=='corpse' or not (life and life.Burden) then return nil end
 local load=life.Burden(st.ent)
 if load and (load.by==st.npc or load.by==(st.gun and st.gun.ent)) then load=nil end
 -- (On her way out from under it.)
 local s=slips[st]
 if s then local g=st.muscle and st.muscle.press if g and g.state=='heave' and now<g.till and s.load then return s.load end return nil end
 -- (What she began when she threw it off she ends, whether it still lies there or not.)
 local g=st.muscle and st.muscle.press
 if not load and g and g.state=='heave' and now<g.till then return g.last end
 return load
end

-- Out from under it ------------------------------------------------------------------------------------------------------
-- Whoever does not go (a player who is to feel nothing, one in a corner, a thing too heavy for her or frozen in the air) stays where
-- he is and she comes out from under him: for that long the two do not touch, he sinks the hand's breadth to the floor, and she
-- rolls away. They are solid to each other again when nothing of her is in his place any more, not before: what is given its
-- collisions back inside another thing is thrown out of it.
R.SLIDES,R.CLEAR=62,7
local function clear(st,by)
 if not IsValid(by) then return true end
 local a,b=by:WorldSpaceAABB() local m=R.CLEAR
 for _,p in pairs(st.bodies) do
  if IsValid(p) then
   local v=p:GetPos()
   if v.x>a.x-m and v.x<b.x+m and v.y>a.y-m and v.y<b.y+m and v.z>a.z-m and v.z<b.z then return false end
  end
 end
 return true
end
local function apart(st,load,now)
 local ent,by=st.ent,load.by
 local s={by=by,at=now,x=0,y=0,way=1,lasts=1,kind=load.kind}
 if load.kind=='player' or load.kind=='npc' then
  s.group=ent:GetCollisionGroup() ent:SetCollisionGroup(COLLISION_GROUP_WEAPON)
 else
  if IsValid(by:GetOwner()) then return nil end
  s.owned=true by:SetOwner(ent)
 end
 slips[st]=s st.slips=s
 K.say(st,'comes out from under %s',tostring(by))
 return s
end
local function together(st)
 local s=slips[st] if not s then return end
 slips[st]=nil st.slips=nil
 if s.group and IsValid(st.ent) then st.ent:SetCollisionGroup(s.group) end
 if s.owned and IsValid(s.by) and s.by:GetOwner()==st.ent then s.by:SetOwner(NULL) end
end
R.Together=together
-- Ten times a second for whoever is on the way out (active.lua's tick).
local nextLook=0
function R.Tick(now)
 if next(slips)==nil or now<nextLook then return end nextLook=now+.1
 for st,s in pairs(slips) do
  if not IsValid(st.ent) or not IsValid(s.by) or now-s.at>.35 and clear(st,s.by) then together(st) end
 end
end

-- The same for a ragdoll that nobody drives (M.Shove's last word): the game does not move a player who stands in what he stands on.
-- It is solid again as soon as nothing of it is in his place, looked at ten times a second until then.
local loose={} R.loose=loose
local function look()
 local now=CurTime()
 for ent,l in pairs(loose) do
  if not IsValid(ent) then loose[ent]=nil
  elseif not IsValid(l.by) or now-l.at>.35 and clear(l,l.by) then loose[ent]=nil ent:SetCollisionGroup(l.group) end
 end
 if next(loose)==nil then timer.Remove('MMDHL.LetGo') end
end
function R.LetGo(ent,by)
 if loose[ent] or ent:GetCollisionGroup()==COLLISION_GROUP_WEAPON then return end
 local bodies={} for i=1,min(ent:GetPhysicsObjectCount(),64) do bodies[i]=ent:GetPhysicsObjectNum(i-1) end
 loose[ent]={by=by,at=CurTime(),group=ent:GetCollisionGroup(),bodies=bodies}
 ent:SetCollisionGroup(COLLISION_GROUP_WEAPON)
 if not timer.Exists('MMDHL.LetGo') then timer.Create('MMDHL.LetGo',.1,0,look) end
end

-- One struggle -----------------------------------------------------------------------------------------------------------
-- Which way she throws it off: where the foot stands off her middle, unless a wall is there. (ax, ay: along her length, level;
-- what lies on a trunk that turns about that goes along (ay, -ax).)
local free={mask=MASK_SOLID_BRUSHONLY}
local function room(st,o,x,y)
 local c=o.middle
 free.start,free.endpos=Vector(c[1],c[2],c[3]+9),Vector(c[1]+x*52,c[2]+y*52,c[3]+9)
 return util.TraceLine(free).Fraction
end
local function sideOf(st,o,load,ax,ay)
 local c,at=o.middle,load.at
 local off=(at.x-c[1])*ay-(at.y-c[2])*ax
 local side=off>=0 and 1 or -1
 if abs(off)<1.5 then side=rand(0,1)<.5 and 1 or -1 end
 local here,there=room(st,o,ay*side,-ax*side),room(st,o,-ay*side,ax*side)
 if here<.75 and there>here then side=-side end
 return side
end
local function nextPart(st,o,g,load,now,share,ax,ay)
 g.since=now
 if g.state=='caught' or g.state=='breathe' or g.state=='heave' then
  -- She gathers herself. Is this the one that does it?
  if g.state~='caught' and g.n>=g.need and g.able>=R.WEAK then
   g.state='heave' g.till=now+R.HEAVES+(g.tries and .5 or 0) g.done=nil
   g.side=sideOf(st,o,load,ax,ay)
   g.n=0 g.need=rand(1,2.6) -- (Whoever comes back is thrown off sooner.)
   return
  end
  g.n=g.n+1
  if g.able<R.WEAK and g.n>3 then g.state='given' g.till=math.huge return end
  g.state='bout' g.till=now+rand(R.BOUT[1],R.BOUT[2])
  -- Fresh she is strong; each bout takes something, and no two are alike.
  g.power=min(1,g.able*rand(.72,1.05))*(1-.07*min(g.n,5))
  g.beat=rand(R.BEAT[1],R.BEAT[2]) g.phase=rand(-.6,.6) g.legs=rand(.45,1) g.kicks=rand(0,1)<(g.hot and .4 or .25) g.first=g.first==1 and 2 or 1 g.lag=rand(.12,.5)
  g.felt=nil
 else
  g.state='breathe' g.till=now+rand(R.PAUSE[1],R.PAUSE[2])*(1.35-.5*min(g.able,1))
 end
end
-- What has it off: a player and an NPC stumble, a thing slides down as far as she can move one that heavy.
local function throw(st,load,x,y,k)
 local by=load.by
 if load.kind=='player' then return M.Shove(by,Vector(x,y,0),k) end
 if load.kind=='npc' then
  if by:GetMoveType()~=MOVETYPE_STEP then return false end
  by:SetGroundEntity(NULL) by:SetVelocity(Vector(x*150*k,y*150*k,R.HOP*k)) return true
 end
 local p=by:GetPhysicsObject()
 if load.frozen or not IsValid(p) or not p:IsMotionEnabled() then return false end
 local v=min(R.GIVES*k/max(load.mass,1),170)
 if v<R.HEAVY then return false end
 for i=0,min(by:GetPhysicsObjectCount(),18)-1 do local b=by:GetPhysicsObjectNum(i) if IsValid(b) then b:Wake() b:AddVelocity(Vector(x*v,y*v,v*.5)) end end
 return true
end

-- The gun it still has, at whoever stands on it. True when that arm is busy with it.
local function fires(st,o,joints,who,now,dt)
 local G=M.Guns
 local gun=st.gun local spec=gun and gun.kept and IsValid(gun.ent) and G.FIRE[gun.class] or nil
 if not spec or K.setting('aim',1)<=0 or not IsValid(who) then return false end
 local s=o.p[9] local len=joints[9].len+joints[10].len
 local c=who:WorldSpaceCenter()
 local x,y,z=c.x-s[1],c.y-s[2],c.z-s[3] local d=max(sqrt(x*x+y*y+z*z),1)
 local kx,ky,kz=U.Way(o,joints,2,-.2,-.8,-.2)
 o.limbs[2].flat=nil
 U.Aim(o,2,s[1]+x/d*len*.9,s[2]+y/d*len*.9,s[3]+z/d*len*.9,kx,ky,kz,1,11,dt,0)
 if K.setting('aim',1)>=2 then G.Shoot(st,gun,spec,who,now) end
 return true
end
local HANDS={[7]=1,[6]=1,[5]=1,[11]=2,[10]=2,[9]=2}
local LEGS={[12]=3,[13]=3,[14]=3,[15]=4,[16]=4,[17]=4}
local CHEST={[1]=true,[2]=true,[3]=true,[4]=true,[8]=true}
-- load: what bears on her (R.Load); share: how much of her health she has. Returns true while it has her.
function R.Press(st,now,dt,load,share)
 local o=st.muscle if not (o and o.kind=='lie') then return false end
 if not U.Read(st,o) then return false end
 local joints=V.Joints(st.bind,st.rig)
 o.anchored=true o.trunk=0 o.plan=nil o.quiet=now o.jolt=nil
 if not o.ground then o.ground=M.World.GroundUnder(o.p[0][1],o.p[0][2],o.p[0][3],3) or min(o.p[0][3],o.p[2][3])-5 end
 local sole=o.ground+st.bind.ankle+1.2
 local g=o.press
 if not g or g.by~=load.by then
  local hot=M.Will.Hot(st)
  g={by=load.by,n=0,state='caught',since=now,till=now+rand(.28,.5),need=rand(R.BOUTS[1],R.BOUTS[2]-(hot and 1.2 or 0)),hot=hot}
  o.press=g
 end
 -- (Its writhing on the ground turned down turns this down too, but never off: she gets free all the same.)
 g.able=min(1.1,.35+.65*K.setting('ground_writhe',55)/55)*(.28+.72*share)*(g.hot and 1.15 or 1)
 -- Along her length, level; the way what lies on her goes when she turns about it.
 local ax,ay=U.Way(o,joints,2,0,0,1)
 local flat=sqrt(ax*ax+ay*ay)
 if flat>.25 then ax,ay=ax/flat,ay/flat else ax,ay=1,0 end
 -- (On her way out she goes on until she is out.)
 if st.slips and g.state=='heave' and now-st.slips.at<st.slips.lasts then g.till=max(g.till,now+.1) end
 if now>=g.till then nextPart(st,o,g,load,now,share,ax,ay) end
 local how,upper=U.Lies(o,joints)
 local pose=U.LIE[how]
 local t=now-g.since
 local bout,heave=g.state=='bout',g.state=='heave'
 local swell=bout and V.Swell(min(t/max(g.till-g.since,.1),.999),.3) or 0
 local power=bout and g.power*swell or heave and g.able or 0
 local beat=bout and sin((t*g.beat+g.phase)*2*math.pi) or 0
 -- Her trunk -----------------------------------------------------------------------------------------------------------
 local side=g.side or 1
 if flat>.25 and (bout or heave) then
  local hard=(heave and R.HARD[2] or R.HARD[1])*max(power,.3)
  if heave then
   U.Roll(o,ax,ay,R.HEAVE*min(g.able+.25,1)*side*(st.slips and st.slips.way or 1)*min(1,t/.12),hard,dt,R.RADIUS,st.slips and 'whole' or 'all')
   if st.slips then o.crawl=o.crawl or {at=now,phase=0,hand={}} U.Slide(o,st.slips.x*R.SLIDES,st.slips.y*R.SLIDES,2600,.5,dt) end
  else
   -- (What he stands on hardly moves; the other half of her trunk does.)
   local swing=R.ROCK*power*cos((t*g.beat+g.phase)*2*math.pi)
   local pinned=CHEST[load.body] and 'chest' or load.body==0 and 'hips' or nil
   if pinned~='hips' then U.Roll(o,ax,ay,swing*(pinned and 1.5 or 1),hard,dt,R.RADIUS,pinned and 'hips' or 'all') end
   if pinned then U.Roll(o,ax,ay,pinned=='chest' and swing*.6 or -swing*1.2,hard,dt,R.RADIUS,'chest') end
  end
 end
 -- Whoever stands there feels it: a small shove at each turn of the rocking, and the one that has him off.
 if bout and swell>.35 then
  local way=beat>=0 and 1 or -1
  if g.felt~=way and abs(beat)>.8 then g.felt=way if load.kind=='player' then M.Shove(load.by,Vector(ay*way,-ax*way,0),.16+.26*power) end end
 elseif heave and not g.done and t>=.13 then
  g.done=true
  local at=load.at
  g.last={by=load.by,kind=load.kind,body=load.body,mass=load.mass,at=Vector(at.x,at.y,at.z),since=load.since,gone=true}
  -- For as long as it takes the two do not touch: the game does not move a player who stands in what he stands on (shoved, he stood
  -- there still, in the game).
  local again=st.threw and st.threw.by==load.by and now-st.threw.at<R.AGAIN
  local s=(load.kind=='player' or load.kind=='npc') and apart(st,load,now) or nil
  local ok=throw(st,load,ay*side,-ax*side,min(1,.75+.35*g.able))
  if not s and (not ok or again) then s=apart(st,load,now) end
  st.threw={by=load.by,at=now}
  -- He goes that way and she rolls the other way; whoever stays, she comes out from under, that way.
  -- (Something that fell on her again hardly moves: she gets out from under all of it.)
  if s then local way=ok and -1 or 1 s.load=g.last s.way=way s.x,s.y,s.lasts=ay*side*way,-ax*side*way,ok and not again and .6 or 2.4 end
  g.tries=(g.tries or 0)+1
  K.say(st,'throws %s off to its %s (%s)',tostring(load.by),side>0 and 'one side' or 'other side',ok and 'off' or 'it stays')
  K.ask('MMDHLActiveThrewOff',st.ent,load.by,ok==true)
 end
 -- Her hands -----------------------------------------------------------------------------------------------------------
 local at=load.at
 local column=(load.kind=='player' or load.kind=='npc') and IsValid(load.by)
 local hold=g.state=='given' and .22 or heave and 1 or bout and .55+.45*power or .45
 for k=1,2 do
  local limb,l=V.LIMBS[k],o.limbs[k]
  l.flat=nil
  local late=g.state=='caught' or k~=(g.first or 1) and g.n<=1 and (not bout or t<g.lag+.35)
  if HANDS[load.body]==k and load.body~=limb.a or (st.hurt and st.hurt[limb.name] or 0)>.75 then U.Loose(o,k,dt,0)
  elseif g.state=='caught' then
   -- The breath goes out of her: both arms jerk in.
   U.LimbTo(o,joints,k,pose.arm,0,0,.06,.55*min(1,t/.08)*g.able,11,dt,0,.1)
  elseif late then U.LimbTo(o,joints,k,pose.gather,0,0,0,.4*g.able,3,dt,0,.35)
  elseif k==2 and g.hot and column and fires(st,o,joints,load.by,now,dt) then
   -- (One that hates him still has its gun: he gets it from below.)
  else
   local s=o.p[limb.a]
   local len=joints[limb.a].len+joints[limb.b].len
   local lx,ly,lz=U.Way(o,joints,2,0,1,0)
   -- At the ankle, one hand on either side of it; at a crate's edge, on the side of her shoulders.
   local tx,ty,tz=at.x+lx*limb.side*2.3,at.y+ly*limb.side*2.3,at.z+(column and 3.6 or .6)
   if not column then local dx,dy=s[1]-at.x,s[2]-at.y local d=max(sqrt(dx*dx+dy*dy),1) tx,ty=tx+dx/d*min(d*.5,7),ty+dy/d*min(d*.5,7) end
   -- She pushes: up and to the side she is rolling to.
   local way=heave and side or beat
   tx,ty,tz=tx+ay*way*5.5*power,ty-ax*way*5.5*power,tz+(1.2+1.8*abs(way))*power
   local dx,dy,dz=tx-s[1],ty-s[2],tz-s[3] local d=sqrt(dx*dx+dy*dy+dz*dz)
   if d>len*.97 then local r=len*.97/d tx,ty,tz=s[1]+dx*r,s[2]+dy*r,s[3]+dz*r end
   local kx,ky,kz=U.Way(o,joints,2,how=='front' and -.5 or .1,.95*limb.side,-.35)
   U.Aim(o,k,tx,ty,tz,kx,ky,kz,hold*(d>len*1.35 and .5 or 1)*min(1,g.able+.2),bout and 8 or heave and 12 or 4,dt,g.state=='breathe' and .3 or g.state=='given' and .5 or .05)
   -- (One that hates him does not let him walk off either.)
   if g.hot and load.kind=='player' and IsValid(load.by) and not load.gone then
    local e=o.p[limb.e]
    if (e[1]-at.x)^2+(e[2]-at.y)^2+(e[3]-at.z-4)^2<8^2 then M.Ground.Drags(load.by) end
   end
  end
 end
 -- Her legs: drawn up in turn, the heels in the ground.
 for k=3,4 do
  local l=o.limbs[k]
  l.flat=sole
  local own=LEGS[load.body]==k
  if own or (st.hurt and st.hurt[V.LIMBS[k].name] or 0)>.75 then U.Loose(o,k,dt,0)
  elseif bout or heave then
   -- (One comes up, clear of the floor, while the other pushes itself straight, the heel in the ground.)
   local up,low=pose.knee,pose.low
   local turn=(t*g.beat*.75+g.phase)*2*math.pi+(k==3 and 0 or 2.5)
   -- (In the throw the knee of the upper side comes over and takes her along; then both are straight again: with one under her
   -- belly she could not push herself up.)
   local a=heave and (k==(side*(st.slips and st.slips.way or 1)>0 and 4 or 3) and 1 or .3)*(1-min(max(t-.28,0)/.25,1)) or .5+.5*sin(turn)
   local comes=not heave and cos(turn)>0
   a=a*(.55+.45*g.legs)
   -- (The one that comes up stays near the floor: a heel that looks for a new hold; in one bout of four she kicks out.)
   l.flat=heave and (a>.6 and nil or sole) or sole+(comes and R.STEPS*(g.kicks and 3.2 or 1)*cos(turn) or 0)
   U.LimbTo(o,joints,k,low,(up[1]-low[1])*a+(comes and .10 or 0),(up[2]-low[2])*a,(up[3]-low[3])*a,(.6+.4*power)*min(1,g.able+.25),heave and 11 or 9,dt,0,0)
   l.flex=comes and -14 or 6
  elseif g.state=='caught' then U.LimbTo(o,joints,k,pose.knee,0,0,0,.4*g.able,9,dt,0,.2)
  else U.LimbTo(o,joints,k,pose.low,.06,0,.12,.3*g.able,2.2,dt,0,.5) end
 end
 -- Her eyes: whoever it is; a thing, where it lies.
 local by=load.by
 o.gaze='load'
 o.sees=column and (by.EyePos and by:EyePos() or by:WorldSpaceCenter()) or at
 if g.state=='given' and t>1.5 then o.gaze=nil o.sees=nil end
 U.Work(st,o,dt)
 M.Drive.Loosen(st,bout or heave)
 return true
end
-- It is off her (or never was): what she had begun is over, and she is soon on her feet.
function R.Over(st)
 local o=st.muscle
 if o then o.crawl=nil end
 M.Drive.Loosen(st,false)
 if o then o.press=nil o.sees=nil if o.gaze=='load' then o.gaze=nil end o.plan=nil end
end
return R
