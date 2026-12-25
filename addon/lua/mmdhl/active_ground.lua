-- What one does on the ground that wants something (ADR 0562, 0563): the Dynamic Active Ragdoll's floor phase when there is more
-- to it than lying there and getting one's breath (active_muscles.lua's U.Lie).
--
--  * No room to get up where she lies, twice in a row: she looks for the nearest place where she can stand, rolls onto her front
--    and crawls there (Ground.Room, Ground.Crawl); and gets up there. Where there is none she lies, and looks again later.
--  * One that hates a player (active_will.lua) goes on from there: it fires at him lying, as long as it kept its gun; it crawls to
--    the weapon it dropped and takes it; it takes hold of his ankle when he comes too near, and he has to tear himself loose.
--
-- Everything here is the game's physics and the body's own muscles: a crawl is pushed by the hand that holds the ground, never
-- faster than somebody crawls.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local U,V,W=M.Muscles,M.Moves,M.World
local N=M.Ground or {} M.Ground=N
local max,min,abs,sin,cos,sqrt,floor=math.max,math.min,math.abs,math.sin,math.cos,math.sqrt,math.floor
local rand=math.Rand
local RAD=math.pi/180

-- How far she looks for room to stand, inches; how fast she crawls at her best (inches a second), how long a pull of both arms
-- takes; and how long she keeps at it, seconds.
N.FAR,N.SPEED,N.CYCLE,N.GIVES_UP={0,30,60,90},62,1.3,11
-- How far it goes for a weapon, how near its hand must be to take it.
N.ARMS,N.TAKES=170,13

-- A place to stand ------------------------------------------------------------------------------------------------------
local stand={mask=MASK_NPCSOLID,mins=Vector(-11,-11,0),maxs=Vector(11,11,6),output={}}
local along={mask=MASK_NPCSOLID,mins=Vector(-7,-7,-1),maxs=Vector(7,7,7),output={}}
-- A get-up by the engine's clip takes her toward her feet, from her front 40 inches (every time, two more or less), from her back
-- some 20 (42 get-ups on the offline bench): that is where there has to be room, not where she lies.
N.LANDS={front=40,back=21}
function N.Lands(st)
 local hips,chest=st.bodies[0],st.bodies[2] if not (IsValid(hips) and IsValid(chest)) then return 0,0 end
 local a,b=hips:GetPos(),chest:GetPos()
 local x,y=b.x-a.x,b.y-a.y local l=sqrt(x*x+y*y)
 if l<3 then return 0,0 end
 local front=V.Joints(st.bind,st.rig).chest.F
 local up=chest:LocalToWorldVector(Vector(front[1],front[2],front[3])).z>0
 local far=up and N.LANDS.back or N.LANDS.front
 return -x/l*far,-y/l*far
end
-- Whether she lies on her back with something beside her: from there the clip takes her over one side, and along a wall that was
-- stopped in one case of two on the offline bench (from her front in none of twelve). N.BESIDE: how near, from the middle of her hips.
-- any: however she lies. Returns false, or which way over is shut (Crawl's c.over: 1, -1; 2: both).
N.BESIDE,N.CLEAR=26,36
local side={mask=MASK_NPCSOLID,mins=Vector(-4,-4,-2),maxs=Vector(4,4,6),output={}}
function N.Beside(st,any,reach)
 local hips,chest=st.bodies[0],st.bodies[2] if not (IsValid(hips) and IsValid(chest)) then return false end
 local front=V.Joints(st.bind,st.rig).chest.F
 if not any and chest:LocalToWorldVector(Vector(front[1],front[2],front[3])).z<=0 then return false end
 local a,b=hips:GetPos(),chest:GetPos()
 local x,y=b.x-a.x,b.y-a.y local l=sqrt(x*x+y*y)
 if l<3 then return false end
 reach=reach or N.BESIDE
 x,y=x/l*reach,y/l*reach
 side.filter={st.ent,st.npc} if st.set and st.set.ents then for _,e in pairs(st.set.ents) do side.filter[#side.filter+1]=e end end
 side.start=a+Vector(0,0,4)
 local shut=false
 for k=-1,1,2 do
  side.endpos=Vector(a.x-y*k,a.y+x*k,a.z+4)
  local t=util.TraceHull(side)
  if t.Hit or t.StartSolid then shut=shut and 2 or -k end
 end
 return shut
end
-- Where she has to crawl, head first, so that she can get up there: x, y, ground; where she lies when she can get up from there; or
-- nil. (After a crawl she lies on her front with her head that way: she will stand N.LANDS.front behind her hips, and her hips are
-- some N.BEHIND behind the chest that she takes there.)
N.BEHIND=16
function N.Room(st)
 local hips=st.bodies[0] if not IsValid(hips) then return end
 local at=hips:GetPos()
 -- (Looked for from just over her: under a table or a crate the floor is the floor.)
 local here=W.GroundUnder(at.x,at.y,at.z,4) or W.GroundUnder(at.x,at.y,at.z,11) if not here then return end
 local filter={st.ent,st.npc} if st.set and st.set.ents then for _,e in pairs(st.set.ents) do filter[#filter+1]=e end end
 stand.filter,along.filter=filter,filter
 local tall=max(st.bind.hips*1.85,40)-6
 -- (A get-up that was stopped: she looks for a roomier place first.)
 local half=(st.riseTries or 0)>0 and 18 or 11
 -- Whether she can stand there: up from the floor as high as she is.
 local function free(x,y,high)
  stand.mins:SetUnpacked(-half,-half,0) stand.maxs:SetUnpacked(half,half,6)
  local z=W.GroundUnder(x,y,at.z,14)
  if not z or abs(z-here)>=16 then return nil end
  stand.start=Vector(x,y,z+1.5) stand.endpos=Vector(x,y,z+(high or tall))
  local t=util.TraceHull(stand)
  return not t.StartSolid and not t.Hit and z or nil
 end
 local dx,dy=N.Lands(st)
 -- (And on the way there, on her knees.)
 -- (Nor again where a get-up was stopped just now: elsewhere, if there is anywhere. Once: when that does not come to anything it is
 -- tried here again.)
 local stuck,here_too=st.stuckAt,nil
 stuck=stuck and (at.x-stuck[1])^2+(at.y-stuck[2])^2<24^2 st.stuckAt=nil
 if not N.Beside(st) and free(at.x+dx*.35,at.y+dy*.35,tall*.62) then
  local z=free(at.x+dx,at.y+dy)
  if z then if not stuck then return at.x,at.y,z end here_too={at.x,at.y,z} end
 end
 local first=rand(0,360)
 local tight
 for try=1,half>11 and 2 or 1 do
 if try==2 then half=11 end
 for _,far in ipairs(N.FAR) do
  for k=0,11 do
   local a=(first+k*30)*RAD local cx,cy=cos(a),sin(a)
   if free(at.x+cx*far,at.y+cy*far) then
    local x,y=at.x+cx*(far+N.LANDS.front+N.BEHIND),at.y+cy*(far+N.LANDS.front+N.BEHIND)
    -- (From a hand's breadth on that way: one that lies along a wall is in it with the edge of that box.)
    along.start=Vector(at.x+cx*12,at.y+cy*12,here+7) along.endpos=Vector(x,y,here+7)
    local t=util.TraceHull(along)
    if not t.StartSolid and (not t.Hit or t.Fraction>=.98) then
     local g=W.GroundUnder(x,y,at.z,14)
     if g and abs(g-here)<16 then
      -- (Her legs come round as her head goes there: with a wall behind them she only got stuck at it. Such a way is the last choice.)
      along.start=Vector(at.x-cx*9,at.y-cy*9,here+7) along.endpos=Vector(at.x-cx*30,at.y-cy*30,here+7)
      t=util.TraceHull(along)
      if not t.StartSolid and not t.Hit then return x,y,g end
      tight=tight or {x,y,g}
     end
    end
   end
  end
 end
 end
 local last=here_too or tight
 if last then return last[1],last[2],last[3] end
end
-- Whether somebody stands where she would get up: she would rise into him, and he could not move any more.
function N.Taken(st)
 local hips=st.bodies[0] if not IsValid(hips) then return false end
 local at=hips:GetPos() local dx,dy=N.Lands(st)
 local function in_the_way(e)
  local p=e:GetPos()
  if p.z<at.z-30 or p.z>at.z+st.bind.hips*2 then return false end
  return (p.x-at.x-dx)^2+(p.y-at.y-dy)^2<34^2 or (p.x-at.x)^2+(p.y-at.y)^2<24^2
 end
 for _,p in ipairs(player.GetAll()) do if p:Alive() and p:GetMoveType()~=MOVETYPE_NOCLIP and in_the_way(p) then return true end end
 for npc in pairs(M.Characters()) do if IsValid(npc) and npc~=st.npc and not M.Waiting(npc) and in_the_way(npc) then return true end end
 return false
end

-- Off a wall ---------------------------------------------------------------------------------------------------------------
-- One that lies along a wall pushes herself off it, on her back or as she lies: a heel and an elbow on that side against the floor, the other
-- knee drawn up, a hand's breadth at a time; and gets up where she is. (To roll over, turn and crawl a body's length took three times as long.)
-- Returns true while she is about it, false when there is room beside her or it does not help.
N.PUSHES,N.PUSH_TIME=46,2.6
function N.Aside(st,now,dt,share,goal)
 local o=st.muscle if not (o and o.kind=='lie') then return nil end
 o.slides=true
 if not U.Read(st,o) then return nil end
 local joints=V.Joints(st.bind,st.rig)
 local chest,hips=o.p[2],o.p[0]
 o.anchored=true o.trunk=0 o.plan=nil o.quiet=now o.press=nil
 M.Drive.Loosen(st,true)
 o.ground=W.GroundUnder(chest[1],chest[2],chest[3],4) or o.ground or min(chest[3],hips[3])-4
 if now-goal.at>N.PUSH_TIME then return false end
 -- (Looked at ten times a second: which side is shut, and whether there is room by now.)
 if now>=(goal.lookAt or 0) then
  goal.lookAt=now+.1
  local shut=N.Beside(st,true,N.CLEAR)
  if shut==false or shut==2 then return false end
  goal.shut=shut
 end
 local ax,ay=chest[1]-hips[1],chest[2]-hips[2] local l=sqrt(ax*ax+ay*ay) if l<3 then return false end
 ax,ay=ax/l,ay/l
 -- (Away from it: the side over which she could roll, Beside's sign.)
 local wx,wy=-ay*goal.shut,ax*goal.shut
 local able=.6+.4*share
 local beat=(now-goal.at)*1.9 local push=max(0,sin(beat*2*math.pi))^.7
 U.Slide(o,wx*N.PUSHES*able*(.35+.65*push),wy*N.PUSHES*able*(.35+.65*push),2600,.55,dt)
 local lx,ly=U.Way(o,joints,2,0,1,0) local hx,hy=U.Way(o,joints,0,0,1,0)
 -- The leg on the wall's side pushes, straight and drawn up in turn; the other knee stands.
 for k=3,4 do
  local limb,m=V.LIMBS[k],o.limbs[k] m.flat=nil
  local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
  local wall=(hx*wx+hy*wy)*limb.side<0
  local out=wall and .52+.38*push or .58
  U.Aim(o,k,s[1]-ax*len*out-(wall and wx*4*push or -wx*5),s[2]-ay*len*out-(wall and wy*4*push or -wy*5),o.ground+st.bind.ankle+.6,0,0,1,.8*able,9,dt,0)
 end
 for k=1,2 do
  local limb,m=V.LIMBS[k],o.limbs[k] m.flat=nil
  local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
  local wall=(lx*wx+ly*wy)*limb.side<0 local side=wall and -1 or 1
  U.Aim(o,k,s[1]+wx*side*len*(wall and .30+.12*push or .46)-ax*len*.42,s[2]+wy*side*len*(wall and .30+.12*push or .46)-ay*len*.42,o.ground+2.2,wx*side,wy*side,.3,.7*able,8,dt,0)
 end
 U.Work(st,o,dt)
 return true
end

-- Crawling ----------------------------------------------------------------------------------------------------------------
-- One step toward a place (world, level). Returns true while she is on the way, false when she is there.
function N.Crawl(st,now,dt,share,tx,ty)
 local o=st.muscle if not (o and o.kind=='lie') or not U.Read(st,o) then return nil end
 local joints=V.Joints(st.bind,st.rig)
 local chest,hips=o.p[2],o.p[0]
 o.anchored=true o.trunk=0 o.plan=nil o.quiet=now o.press=nil
 M.Drive.Loosen(st,true)
 local c=o.crawl
 if not c then c={at=now,phase=0,hand={}} o.crawl=c end
 o.ground=W.GroundUnder(chest[1],chest[2],chest[3],4) or o.ground or min(chest[3],hips[3])-4
 local able=(.45+.55*share)*(1-.3*min((now-c.at)/N.GIVES_UP,1))
 local dx,dy=tx-chest[1],ty-chest[2] local far=sqrt(dx*dx+dy*dy)
 if far<9 then o.crawl=nil return false end
 dx,dy=dx/far,dy/far
 local ax,ay=U.Way(o,joints,2,0,0,1) local flat=sqrt(ax*ax+ay*ay)
 if flat>.2 then ax,ay=ax/flat,ay/flat else ax,ay=dx,dy end
 local fx,fy,fz=U.Way(o,joints,2,1,0,0)
 o.gaze='load' o.sees=o.sees or Vector() o.sees:SetUnpacked(tx,ty,o.ground+12)
 local pose=U.LIE.front
 -- Over onto her front first, the short way round.
 if fz>(c.over and -.72 or -.3) then
  -- (But not against a wall: there she lay for good.)
  if not c.over then
   c.over=fx*ay-fy*ax>=0 and 1 or -1 c.overAt=now
   c.shut=N.Beside(st,true)
   if c.shut==c.over then c.over=-c.over end
  -- (An arm can be caught under her on that side: the other way round, then.)
  elseif now-c.overAt>2 then c.over=-c.over c.overAt=now end
  -- (First the arms go where they are to be; then she throws herself over.)
  if now-c.overAt>.32 then U.Roll(o,ax,ay,(170+80*able)*c.over,3200,dt,4.6,'whole') end
  -- The arm on that side lies along her head, so that she rolls over it and not against it; the other one and the leg that
  -- comes over go ahead.
  local wx,wy=ay*c.over,-ax*c.over
  -- (Off the wall with it, as one pushes off with a heel.)
  if c.shut then U.Slide(o,wx*30*able,wy*30*able,1800,.5,dt) end
  local lx,ly=U.Way(o,joints,2,0,1,0)
  local hx,hy=U.Way(o,joints,0,0,1,0)
  for k=1,2 do
   local limb,l=V.LIMBS[k],o.limbs[k] l.flat=nil
   local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
   if (lx*wx+ly*wy)*limb.side>0 then U.Aim(o,k,s[1]+ax*len*.95,s[2]+ay*len*.95,o.ground+2.5,wx,wy,0,.9*able,10,dt,0)
   else U.Aim(o,k,chest[1]+wx*len*.55+ax*3,chest[2]+wy*len*.55+ay*3,max(chest[3],o.ground+3),0,0,1,.75*able,8,dt,0) end
  end
  for k=3,4 do
   local limb,l=V.LIMBS[k],o.limbs[k] l.flat=nil l.flex=10
   local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
   local over=(hx*wx+hy*wy)*limb.side<0
   U.Aim(o,k,s[1]-ax*len*.96+wx*(over and 7 or 0),s[2]-ay*len*.96+wy*(over and 7 or 0),o.ground+st.bind.ankle+(over and 5 or 1),wx,wy,.3,.8*able,8,dt,0)
  end
  U.Work(st,o,dt)
  return true
 end
 c.over=nil
 -- Round, until her head is where she wants to go.
 local turn=math.atan2(ax*dy-ay*dx,ax*dx+ay*dy)/RAD
 U.Turn(o,min(max(turn*2.6,-80),80)*able,2600,dt)
 -- One arm pulls while the other one reaches: a hand holds the ground where it was set down.
 c.phase=(c.phase+dt/N.CYCLE*(.55+.45*able))%1
 local ahead=max(0,ax*dx+ay*dy)
 local pull=abs(sin(c.phase*2*math.pi))^.6
 U.Slide(o,dx*N.SPEED*able*pull*(.4+.6*ahead),dy*N.SPEED*able*pull*(.4+.6*ahead),2600,.6*pull,dt)
 -- The shoulder of the arm that reaches comes up: her trunk rocks from one arm to the other, and no arm stays under her.
 local lx,ly=U.Way(o,joints,2,0,1,0)
 local left=ax*ly-ay*lx>=0 and 1 or -1
 local _,_,lz=U.Way(o,joints,2,0,1,0)
 local rock=-sin(c.phase*2*math.pi)*.30 -- (Half of the way, how high her left side is to be: the sine of its angle.)
 U.Roll(o,ax,ay,min(max((rock-lz)*left*420,-140),140)*able,2200,dt,1,'chest')
 for k=1,2 do
  local limb,l=V.LIMBS[k],o.limbs[k]
  local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
  local mine=(c.phase+(k==1 and 0 or .5))%1 -- (0 to .5: it pulls; .5 to 1: it reaches.)
  local h=c.hand[k]
  if mine>=.5 or not h then
   if not h then h={0,0,0} c.hand[k]=h end
   local side=limb.side*len*.34
   h[1],h[2]=s[1]+ax*len*.84-ay*side,s[2]+ay*len*.84+ax*side
   h[3]=(W.GroundUnder(h[1],h[2],o.ground,12) or o.ground)+1.4
   -- (Out from under her first, then ahead.)
   local e=o.p[limb.e] local out=((e[1]-chest[1])*-ay+(e[2]-chest[2])*ax)*limb.side
   if out<5 then h[1],h[2]=s[1]-ay*limb.side*len*.55+ax*len*.2,s[2]+ax*limb.side*len*.55+ay*len*.2 end
  end
  local lift=mine>=.5 and sin((mine-.5)*2*math.pi)*3.2 or 0
  local kx,ky,kz=-ay*limb.side,ax*limb.side,.35
  l.flat=nil
  U.Aim(o,k,h[1],h[2],h[3]+lift,kx,ky,kz,(mine<.5 and .95 or .8)*min(1,able+.25),mine<.5 and 14 or 8,dt,0)
 end
 for k=3,4 do
  local l=o.limbs[k]
  local mine=(c.phase+(k==4 and 0 or .5))%1 -- (The knee on the other side of the arm that pulls has just come up, and pushes.)
  local a=mine<.5 and 1-mine*2 or (mine-.5)*2
  local up,low=pose.knee,pose.low
  -- (A leg that lies on its front is straight, or its foot is in the air.)
  a=a*.6
  U.LimbTo(o,joints,k,low,(up[1]-low[1])*a,(up[2]-low[2])*a,(up[3]-low[3])*a-.05*(1-a),.8*min(1,able+.2),7,dt,0,0)
  l.flat=o.ground+st.bind.ankle+1.2 l.flex=mine<.5 and 12 or -4
 end
 U.Work(st,o,dt)
 return true
end
-- One that hates a player goes on on the ground ------------------------------------------------------------------------------
-- How long it fires at him from there before it gets up (from, to), how far its hand reaches for his ankle (of the arm's length),
-- how long it holds on, and how much of his way it takes from him meanwhile.
N.FIRES,N.REACH,N.HOLDS,N.DRAGS={1.1,2.3},1.12,{1.3,2.4},12
-- Gets arm k (1 left, 2 right) to where it can do something, a level way (x, y): she turns off it when she lies on it, or has it
-- under her front; on her back she turns her feet that way, on her front her head; and props her chest up. good: how well the arm
-- does already (1: all it can).
local function frees(st,o,joints,k,good,x,y,dt,share,now)
 local ax,ay=U.Way(o,joints,2,0,0,1) local flat=sqrt(ax*ax+ay*ay)
 local lx,ly,lz=U.Way(o,joints,2,0,1,0)
 local fx,fy,fz=U.Way(o,joints,2,1,0,0)
 local other=k==2 and 1 or -1 -- (lz times that: how far its shoulder is under the other one.)
 local low=lz*other
 local turns=flat>.4 and good<.96 and (o.turns and (low>.05 or fz<.1 and low>-.45) or low>.3 or fz<-.5 and low>-.3) and now-(o.turnsAt or now)<1.6
 if turns and not o.turns then
  o.turnsAt=now
  o.turns=low>.3 and ((ax*fy-ay*fx)>=0 and 1 or -1) or ((ax*ly-ay*lx)*other>=0 and -1 or 1)
 elseif not turns then o.turns=nil end
 local round
 if not turns and flat>.4 and good<.97 then
  local s=fz>0 and -1 or 1
  local wrong=math.atan2((ax*y-ay*x)*s,(ax*x+ay*y)*s)/RAD
  if abs(wrong)>(o.round and 12 or 32) then round=min(max(wrong*2.2,-85),85)*(.5+.5*share) end
 end
 o.round=round~=nil or nil
 M.Drive.Loosen(st,true)
 -- (Her chest up from the floor: over her own knees, over the grass.)
 if not turns and abs(fz)>.35 then U.Prop(o,(fz>0 and 9.5 or 8)*(.7+.3*share),dt,st.bodies[2]:GetVelocity().z) end
 if turns then U.Roll(o,ax/flat,ay/flat,o.turns*(120+110*share),3000,dt,4.6,'whole') elseif round then U.Turn(o,round,2800,dt) end
end
-- The arm with the gun points at him, wherever she lies; the other limbs are busy with themselves (U.Lie leaves this one alone).
local function points(st,o,target,dt,share,now)
 if K.setting('aim',1)<=0 then return false end
 local G=M.Guns
 local gun=st.gun local spec=gun and gun.kept and IsValid(gun.ent) and G.FIRE[gun.class] or nil
 if not spec then return false end
 local joints=V.Joints(st.bind,st.rig)
 local s=o.p[9]
 local len=joints[9].len+joints[10].len
 local at=target:WorldSpaceCenter()
 local x,y,z=at.x-s[1],at.y-s[2],at.z-s[3] local far=sqrt(x*x+y*y+z*z) if far<1 then return false end
 x,y,z=x/far,y/far,z/far
 -- (What the arm misses the mark by is taken off the place it is told.)
 local off=G.Mend(st,st.ent,target,dt)
 if off then x,y,z=x+off[1],y+off[2],z+off[3] end
 local f,h=o.p[10],o.p[11]
 local bx,by,bz=h[1]-f[1],h[2]-f[2],h[3]-f[3] local straight=(bx*x+by*y+bz*z)/max(sqrt(bx*bx+by*by+bz*bz),.1)
 frees(st,o,joints,2,straight,x,y,dt,share,now)
 local kx,ky,kz=U.Way(o,joints,2,-.2,-.7,-.5)
 o.limbs[2].flat=nil
 U.Aim(o,2,s[1]+x*len*.95,s[2]+y*len*.95,s[3]+z*len*.95,kx,ky,kz-.3,1,10,dt,0)
 if K.setting('aim',1)>=2 then G.Shoot(st,gun,spec,target,now) end
 return true,straight
end
-- The weapon it dropped, or another one that lies near and that nobody holds.
local function armNear(st)
 local at=st.bodies[2]:GetPos()
 local best,far=nil,N.ARMS*N.ARMS
 for _,w in ipairs(ents.FindInSphere(at,N.ARMS)) do
  if w:IsWeapon() and M.Will.Usable(w) and not IsValid(w:GetOwner()) and not IsValid(w:GetParent()) and abs(w:GetPos().z-at.z)<20 then
   local d=w:GetPos():DistToSqr(at) if d<far then best,far=w,d end
  end
 end
 return best
end
local function takes(st,w)
 local npc=st.npc if not (IsValid(npc) and IsValid(w)) or IsValid(w:GetOwner()) or IsValid(npc:GetActiveWeapon()) then return false end
 npc:PickupWeapon(w)
 if npc:GetActiveWeapon()~=w then return false end
 M.Guns.Take(st)
 K.say(st,'takes its %s from the floor',w:GetClass())
 return true
end
-- His ankle: which hand reaches it, and where it is.
local function ankle(st,o,ply)
 if not (ply:IsOnGround() and ply:GetMoveType()==MOVETYPE_WALK) then return end
 local joints=V.Joints(st.bind,st.rig)
 local at=ply:GetPos() local best,which=nil,nil
 for k=1,2 do
  local limb=V.LIMBS[k]
  if (st.hurt and st.hurt[limb.name] or 0)<.6 and not (k==2 and st.gun and st.gun.kept) then
   local s=o.p[limb.a] local d=sqrt((at.x-s[1])^2+(at.y-s[2])^2+(at.z+5-s[3])^2)/(joints[limb.a].len+joints[limb.b].len)
   if d<N.REACH and (not best or d<best) then best,which=d,k end
  end
 end
 return which,Vector(at.x,at.y,at.z+5)
end
-- The other fist, at the leg she has: a blow about each second, as hard as she is able to; with a gun in that hand none.
N.BLOWS,N.BLOW={.8,1.4},6
local function strikes(st,o,target,g,now,dt,share)
 local k=3-g.k local limb=V.LIMBS[k]
 if st.gun and st.gun.kept or (st.hurt and st.hurt[limb.name] or 0)>.6 or not IsValid(st.npc) then return end
 g.blow=g.blow or now+rand(.35,.8)
 local t=now-g.blow
 if t<-.3 then return end
 local joints=V.Joints(st.bind,st.rig)
 local s,e,p=o.p[limb.a],o.p[limb.e],target:GetPos()
 -- Drawn back over a third of a second, then at his shin.
 local out=t<0 and .3 or 1
 local kx,ky,kz=U.Way(o,joints,2,.1,.9*limb.side,.1)
 o.limbs[k].flat=nil o.strikes=k
 U.Aim(o,k,s[1]+(p.x-s[1])*out,s[2]+(p.y-s[2])*out,p.z+(t<0 and 16 or 8),kx,ky,kz,1,t<0 and 11 or 26,dt,0)
 if t>=0 and not g.struck then
  local d=sqrt((e[1]-p.x)^2+(e[2]-p.y)^2+(e[3]-p.z-8)^2)
  if d<10 or t>.16 then
   g.struck=true
   if d<20 then
    local x,y=p.x-s[1],p.y-s[2] local l=max(sqrt(x*x+y*y),1)
    local dmg=DamageInfo()
    dmg:SetDamage(max(N.BLOW*(.45+.55*share)*rand(.8,1.2),1)) dmg:SetDamageType(DMG_CLUB) dmg:SetAttacker(st.npc) dmg:SetInflictor(st.npc)
    dmg:SetDamagePosition(Vector(p.x,p.y,p.z+8)) dmg:SetDamageForce(Vector(x/l*900,y/l*900,150))
    target:TakeDamageInfo(dmg)
    st.ent:EmitSound('Flesh.ImpactSoft')
    M.Shove(target,Vector(x/l,y/l,0),.3)
    K.ask('MMDHLActiveStruck',st.ent,target)
   end
  end
 end
 if t>.36 then g.blow=now+rand(N.BLOWS[1],N.BLOWS[2]) g.struck=nil end
end
local function holds(st,o,target,now,dt,share)
 if not target:IsPlayer() then return false end
 local g=st.ankle
 if g and g.ply~=target then g=nil st.ankle=nil end
 if not g then
  if now<(st.ankleNext or 0) then return false end
  local k=ankle(st,o,target) if not k then return false end
  g={ply=target,k=k,at=now} st.ankle=g
 end
 local limb=V.LIMBS[g.k]
 local p=target:GetPos() local hand,s=o.p[limb.e],o.p[limb.a]
 local joints=V.Joints(st.bind,st.rig) local len=joints[limb.a].len+joints[limb.b].len
 local dx,dy,dz=p.x-hand[1],p.y-hand[2],p.z+5-hand[3] local gap=sqrt(dx*dx+dy*dy+dz*dz)
 local far=sqrt((p.x-s[1])^2+(p.y-s[2])^2)
 -- Torn loose, held long enough, or never got there: a while without.
 if far>len*1.32 or not target:IsOnGround() or not target:Alive() or g.since and now-g.since>g.lasts or not g.since and now-g.at>3 then
  st.ankle=nil st.ankleNext=now+rand(1.2,2.6)
  if g.since and target:Alive() and far<=len*1.32 then M.Shove(target,Vector(s[1]-p.x,s[2]-p.y,0),.62) end
  return false
 end
 if not g.since then frees(st,o,joints,g.k,1-min(gap/len,1),(p.x-s[1])/max(far,1),(p.y-s[2])/max(far,1),dt,share,now) end
 local kx,ky,kz=U.Way(o,joints,2,0,.8*limb.side,-.3)
 local pull=g.since and .8 or 1
 o.limbs[g.k].flat=nil
 U.Aim(o,g.k,s[1]+(p.x-s[1])*pull,s[2]+(p.y-s[2])*pull,p.z+5,kx,ky,kz,1,13,dt,0)
 o.takes=g.k o.gaze='load' o.sees=target:EyePos()
 if not g.since and gap<7.5 then
  g.since=now g.lasts=rand(N.HOLDS[1],N.HOLDS[2])
  M.Shove(target,Vector(s[1]-p.x,s[2]-p.y,0),.35)
  K.say(st,'has %s by the ankle',tostring(target)) K.ask('MMDHLActiveGrabbedLeg',st.ent,target)
 end
 if g.since then
  N.Drags(target)
  strikes(st,o,target,g,now,dt,share)
 end
 return true
end

-- A hand at his ankle takes from his way, as much as the setting for a push says: a share a second, not a tick, for he walks against
-- it. (With 40 % a tick he went at a third of his speed at 66 ticks and at a fifth at 120; now at a little more than half at both.)
function N.Drags(ply)
 local drag=1-math.exp(-N.DRAGS*K.setting('push',100)/100*engine.TickInterval())
 local v=ply:GetVelocity() if drag>0 and v.x*v.x+v.y*v.y>25^2 then ply:SetVelocity(Vector(-v.x*drag,-v.y*drag,0)) end
end
-- What the floor phase does before anything else (active_drive.lua): true when this step was its own, else U.Lie has it (with one
-- arm less: o.takes).
function N.Step(st,now,dt,share)
 local o=st.muscle if not o then return false end
 o.takes=nil o.strikes=nil
 local goal=st.goal
 if goal and goal.aside then
  if N.Aside(st,now,dt,share,goal) then st.floorFor=max(st.floorFor or 0,now-st.phaseAt+.5) return true end
  N.Stop(st) st.goal=nil st.aside=now
  st.floorFor=now-st.phaseAt+.15
  return false
 end
 if goal then
  local x,y=goal.x,goal.y
  if goal.ent then if IsValid(goal.ent) and not IsValid(goal.ent:GetOwner()) then local p=goal.ent:WorldSpaceCenter() x,y=p.x,p.y else x=nil end end
  if x and now-goal.at<N.GIVES_UP then
   local on=N.Crawl(st,now,dt,share,x,y)
   -- (A hand that has it is enough.)
   if on and goal.ent then for _,k in ipairs({7,11}) do if goal.ent:WorldSpaceCenter():DistToSqr(st.bodies[k]:GetPos())<N.TAKES*N.TAKES then on=false end end end
   if on then st.floorFor=max(st.floorFor or 0,now-st.phaseAt+.8) return true end
   if on==false and goal.ent then takes(st,goal.ent) end
  end
  N.Stop(st) st.goal=nil st.fights=nil
  st.floorFor=now-st.phaseAt+rand(.25,.6)
 end
 if not M.Will.Hot(st) or (st.muscle and st.muscle.stays and share<.06) then return false end
 -- (Its arm is where the last step read it: one step old.)
 if not o.quiet or now-o.quiet<.12 or not o.ground then return false end
 local target=M.Will.Target(st,now)
 if target and holds(st,o,target,now,dt,share) then st.floorFor=max(st.floorFor or 0,now-st.phaseAt+.4) return false end
 local on,straight if target then on,straight=points(st,o,target,dt,share,now) end
 if on then
  o.takes=2 o.gaze='load' o.sees=target:EyePos()
  -- (Its time begins when the gun is on him, or a second and a half later.)
  if not st.fights then
   if straight>.976 or now-(st.pointsAt or now)>2.6 then st.fights=now+rand(N.FIRES[1],N.FIRES[2]) end
   st.pointsAt=st.pointsAt or now
   st.floorFor=max(st.floorFor or 0,(st.fights or now+.3)-st.phaseAt)
  end
  return false
 end
 if not (st.gun and st.gun.kept) and not st.looked then
  st.looked=true
  local w=armNear(st) if w then st.goal={ent=w,at=now} K.say(st,'crawls for its %s',w:GetClass()) end
 end
 return false
end
function N.Stop(st) M.Drive.Loosen(st,false) local o=st.muscle if o then o.crawl,o.slides=nil,nil if o.gaze=='load' then o.gaze=nil end o.sees=nil end end
return N
