-- The Dynamic Active Ragdoll: a body's own muscles, for the times when the engine's word is not wanted. The server's, and
-- only while the switch is on (active.lua includes this file and calls it; nothing here runs by itself).
--
-- The engine is good at standing, stepping, falling. In three states it had nothing to say, and a character looked like a
-- thing: carried by the physics gun she hung like a statue, lying she never moved, and at death all of her let go in one
-- tick. In those states the game's own physics has the body, the engine leaves it out of its steps (the module's Pause:
-- most of what a body costs), and this file moves the limbs: every step each limb is told where its hand or foot is to
-- be, and its joints are turned there by muscles that can only do so much, each push on a bone answered on the bone it
-- hangs on (what a leg does the hips feel), so the body stays as heavy as it is.
--  * carried (U.Held): she is frightened when her feet leave the ground, takes hold of what holds her, kicks, hangs and
--    breathes, looks at who has her and down at the floor, tires, and reaches for the ground when it comes near;
--  * lying (U.Lie): a hand goes to where it hurts, a knee draws up, the head lifts; mostly she rests. The trunk is never
--    moved (the user's word of 2026-12-03 on a body that "keeps rolling" on the ground);
--  * dying (U.Die): the legs give first, the arms sink, the head goes last.
-- active_moves.lua has the arithmetic.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local V,D=M.Moves,M.Drive
local U=M.Muscles or {} M.Muscles=U
local max,min,abs,sin,cos,sqrt,floor=math.max,math.min,math.abs,math.sin,math.cos,math.sqrt,math.floor
local RAD=math.pi/180
local qmul,qrot=M.QMul,M.QRot
local rand=math.Rand

-- What a muscle can do at full strength: how fast a bone's spin changes (degrees a second, a second), the share of the
-- way it goes a second, the fastest it turns. An arm held out level needs about 3,000 against its own weight, a forearm
-- alone 5,000: a tired limb sinks by itself.
U.HARD={arm=9000,leg=7000,trunk=1500,hand=3000}
-- How much stronger a leg of one that lies is: a knee is drawn up against the whole leg's weight, slowly. At the strength of
-- a leg that hangs one in four came up on the stage and the others twitched; so nine in ten do.
U.KNEE=1.5
U.GAIN={arm=11,leg=8,trunk=5,hand=8}
U.MOST={arm=460,leg=300,trunk=90,hand=300}

-- The share of what the muscle of a calm limb wants that it does in one step while something holds her. With all of it a
-- joint that was put right in every step by both the muscle and the game's own solver trembled: a character that hung by a
-- hand buzzed all over (its thighs 87 degrees a second of it on the stage, 60 in the game; 2 so). A limb that kicks, pulls
-- or holds on needs all of it: with this share a hand lay ten inches beside what it held. So does one that lies: a knee
-- she means to draw up only twitched, its weight was more than that share.
U.EASE=.25
-- What goes with each long bone when it swings, and the bodies of the trunk (the head and the collarbones ride on it).
local CHAIN={[5]={5,6,7},[6]={6,7},[9]={9,10,11},[10]={10,11},[12]={12,13,14},[13]={13,14},[15]={15,16,17},[16]={16,17}}
local TRUNK={0,1,2,3,4,8}

-- A body is this file's from now on: what it needs to know of it is read once. kind: 'held', 'lie', 'die'.
function U.New()
 local o={limbs={{},{},{},{}},seed=rand(0,1),q={},p={},w={},v={},c={},im={},turn={},at0={},middle={0,0,0}}
 for i=0,17 do o.q[i],o.p[i],o.w[i],o.v[i],o.c[i]={0,0,0,1},{0,0,0},{0,0,0},{0,0,0},{0,0,0} end
 return o
end
function U.Begin(st,kind,now)
 local o=st.muscle
 if o and o.kind==kind then return o end
 local fresh=o==nil
 o=o or U.New()
 o.kind,o.at,o.next,o.state=kind,now,nil,nil
 for k=1,4 do local l=o.limbs[k] l.k,l.x,l.swivel,l.flat,l.soft,l.flex=0,nil,nil,nil,nil,nil end o.ground=nil
 o.trunk,o.anchored,o.plan,o.quiet,o.gaze,o.jolt=0,nil,nil,nil,nil,nil
 st.muscle=o
 U.Weigh(st)
 if fresh and st.id and K.N.Pause then K.N.Pause(st.id,true) end
 return o
end
-- Its masses, inertias and middles (again after the gun's grip made one of them heavier).
function U.Weigh(st,o)
 o=o or st.muscle if not o then return end
 for i=0,17 do
  local p=st.bodies[i]
  if IsValid(p) then
   local v,c=p:GetInertia(),p:GetMassCenter()
   o.im[i]=p:GetMass()
   local n=o.turn[i] or {} o.turn[i]=n n[1],n[2],n[3]=max(v.x,1e-4),max(v.y,1e-4),max(v.z,1e-4)
   local t=o.at0[i] or {} o.at0[i]=t t[1],t[2],t[3]=c.x,c.y,c.z
  end
 end
 local mass=0
 for _,i in ipairs(TRUNK) do mass=mass+(o.im[i] or 1) end
 o.trunkMass=max(mass,1)
end
-- The engine has the body again. Its agent is where the body was when it was left alone, and carries what it knew of that
-- place over its next steps (one that was only put right stood on the spot and fell: the module's test), so the body gets
-- a fresh one as it is now; how it moves the engine reads from the game's bodies at its next step.
local pose={}
-- (plain: something else is about to say where the body is, or nobody will ask again: a get-up, a corpse.)
function U.End(st,plain)
 if not st.muscle then return end
 st.muscle=nil
 local N=K.N
 if not (st.id and N.Pause) then return end
 N.Pause(st.id,false)
 -- (Carried about meanwhile, it stands on other ground than the engine knows.)
 st.sampling=nil
 local b=st.bodies[0]
 if not st.dead and st.kind~='corpse' and IsValid(b) then
  local p,now=b:GetPos(),CurTime()
  if M.PatchStale(st.patch,p.x,p.y,p.z,now) then M.World.Sample(st,p.x,p.y,p.z,now) end
 end
 if plain then return end
 local ok=true
 for i=0,17 do
  local b=st.bodies[i]
  if not IsValid(b) then ok=false break end
  local p,a=b:GetPos(),b:GetAngles() local k=i*6
  pose[k+1],pose[k+2],pose[k+3],pose[k+4],pose[k+5],pose[k+6]=p.x,p.y,p.z,a.p,a.y,a.r
 end
 if ok and N.Renew(st.id,pose,rand(0,1)) then
  M.Afresh(st)
  if st.host then st.sync=false D.Sync(st,true) end
 end
 st.observeOnce=true
end

-- What the engine would say of a body it has left alone, from the body itself: it neither balances nor lies settled, and
-- it moves as its hips do (the numbers of the module's State that active.lua reads).
function U.State(st,s)
 local S=M.S
 local v=st.bodies[0]:GetVelocity()
 s[S.balancing],s[S.catching],s[S.resting],s[S.shocked],s[S.burning]=0,0,0,0,0
 s[S.velX],s[S.velY],s[S.velZ]=v.x,v.y,v.z
end

-- What the bodies do now, read for one step.
local function read(st,o)
 o.now=CurTime()
 for i=0,17 do
  local b=st.bodies[i]
  if not IsValid(b) then return false end
  local a,p,w=b:GetAngles(),b:GetPos(),b:GetAngleVelocity()
  local q,x,s=o.q[i],o.p[i],o.w[i]
  -- (Only who crawls, or pushes herself off a wall, asks how fast she goes.)
  if o.crawl or o.slides then local u,v=b:GetVelocity(),o.v[i] v[1],v[2],v[3]=u.x,u.y,u.z end
  q[1],q[2],q[3],q[4]=M.AngleQuat(a.p,a.y,a.r)
  x[1],x[2],x[3]=p.x,p.y,p.z
  s[1],s[2],s[3]=w.x,w.y,w.z
  local c,l=o.c[i],o.at0[i]
  local gx,gy,gz=qrot(q[1],q[2],q[3],q[4],l[1],l[2],l[3])
  c[1],c[2],c[3]=x[1]+gx,x[2]+gy,x[3]+gz
 end
 -- The trunk's middle.
 local mx,my,mz=0,0,0
 for _,i in ipairs(TRUNK) do local c,m=o.c[i],o.im[i] mx,my,mz=mx+c[1]*m,my+c[2]*m,mz+c[3]*m end
 local k=1/o.trunkMass
 o.middle[1],o.middle[2],o.middle[3]=mx*k,my*k,mz*k
 return true
end
-- A way in the character's own terms (forward, left, up) as a way of the world, by its hips or its chest.
local function way(o,joints,body,f,l,u)
 local b=body==0 and joints.hips or joints.chest
 local q=o.q[body]
 return qrot(q[1],q[2],q[3],q[4],b.F[1]*f+b.L[1]*l+b.U[1]*u,b.F[2]*f+b.L[2]*l+b.U[2]*u,b.F[3]*f+b.L[3]*l+b.U[3]*u)
end
U.Way=way

-- What this step adds to each body: a turn (world, degrees a second) and the way that goes with it (inches a second);
-- and what the limbs take from the trunk for it: momentum (kilograms, inches a second) and its turn about the trunk's
-- middle (kilograms square metres, degrees a second).
--
-- A joint moves all that hangs beyond it: the shin and the foot go with the thigh as one piece about the hip, and the
-- trunk, which the muscle pushes against, gets the opposite of all of it. So a limb never pulls its own joints apart, and
-- a character that kicks sways as much as it kicked: nothing is moved from nowhere.
local add,go={},{}
for i=0,17 do add[i]={0,0,0} go[i]={0,0,0} end
local moved={}
local px,py,pz,lx,ly,lz=0,0,0,0,0,0
local spin=Vector()
local AREA=.0254*.0254/RAD
-- What a body's turning weighs: its inertia (in its own axes) times a turn of the world's.
local function weighs(o,i,x,y,z)
 local q,n=o.q[i],o.turn[i]
 x,y,z=qrot(-q[1],-q[2],-q[3],q[4],x,y,z)
 return qrot(q[1],q[2],q[3],q[4],x*n[1],y*n[2],z*n[3])
end
-- Turns body i, and what hangs on it, by dx, dy, dz (world) about its joint; the trunk takes the push.
local function swing(o,i,dx,dy,dz)
 local j=o.p[i]
 local t=o.middle
 for _,k in ipairs(CHAIN[i]) do
  local c,m=o.c[k],o.im[k]
  local rx,ry,rz=c[1]-j[1],c[2]-j[2],c[3]-j[3]
  local vx,vy,vz=(dy*rz-dz*ry)*RAD,(dz*rx-dx*rz)*RAD,(dx*ry-dy*rx)*RAD
  local a,g=add[k],go[k]
  a[1],a[2],a[3]=a[1]+dx,a[2]+dy,a[3]+dz g[1],g[2],g[3]=g[1]+vx,g[2]+vy,g[3]+vz moved[k]=true
  px,py,pz=px+vx*m,py+vy*m,pz+vz*m
  rx,ry,rz=c[1]-t[1],c[2]-t[2],c[3]-t[3]
  local nx,ny,nz=weighs(o,k,dx,dy,dz)
  lx,ly,lz=lx+nx+(ry*vz-rz*vy)*m*AREA,ly+ny+(rz*vx-rx*vz)*m*AREA,lz+nz+(rx*vy-ry*vx)*m*AREA
 end
end
-- How body i turns against its parent now, in its own axes (degrees a second).
local function against(o,i)
 local q,r=o.q[i],o.q[V.PARENT[i]]
 local w,s=o.w[i],o.w[V.PARENT[i]]
 local ax,ay,az=qrot(r[1],r[2],r[3],r[4],s[1],s[2],s[3])
 ax,ay,az=qrot(-q[1],-q[2],-q[3],q[4],ax,ay,az)
 return w[1]-ax,w[2]-ay,w[3]-az
end
-- Turns body i toward g against its parent. A limb's long bones swing what hangs on them; a hand, a foot and the parts
-- of the trunk only push on the body they hang on.
-- ease: the share of that done in this step, or nil: all of it.
local function turn(st,o,i,gx,gy,gz,gw,gain,most,hard,dt,ease)
 if hard<=0 or not st.bodies[i]:IsMotionEnabled() then return end
 local q=o.q[i]
 local wx,wy,wz=against(o,i)
 local x,y,z=V.Turn(q[1],q[2],q[3],q[4],gx,gy,gz,gw,wx,wy,wz,gain,most,hard,dt)
 if ease then x,y,z=x*ease,y*ease,z*ease end
 if CHAIN[i] then swing(o,i,qrot(q[1],q[2],q[3],q[4],x,y,z)) return end
 -- (Pushed off the body it hangs on, which gets as much the other way; the change between the two is the one asked for.)
 local p=V.PARENT[i]
 x,y,z=qrot(q[1],q[2],q[3],q[4],x,y,z)
 local size=x*x+y*y+z*z
 if size<1e-9 then return end
 local r,n=o.q[p],o.turn[p]
 local jx,jy,jz=weighs(o,i,x,y,z)
 jx,jy,jz=qrot(-r[1],-r[2],-r[3],r[4],jx,jy,jz)
 jx,jy,jz=qrot(r[1],r[2],r[3],r[4],jx/n[1],jy/n[2],jz/n[3])
 local k=1/(1+max(0,jx*x+jy*y+jz*z)/size)
 local a=add[i] a[1],a[2],a[3]=a[1]+x*k,a[2]+y*k,a[3]+z*k moved[i]=true
 a=add[p] a[1],a[2],a[3]=a[1]-jx*k,a[2]-jy*k,a[3]-jz*k moved[p]=true
end
-- The trunk's part of what turn() has added up: the opposite of all the limbs took, as one piece.
local function pushed(o)
 if px~=0 or py~=0 or pz~=0 or lx~=0 or ly~=0 or lz~=0 then
  local k=-1/o.trunkMass px,py,pz=px*k,py*k,pz*k
  -- The trunk as one piece: how it resists a turn now, about each of the world's axes (a symmetric table of six).
  local t=o.middle
  local xx,xy,xz,yy,yz,zz=0,0,0,0,0,0
  for _,i in ipairs(TRUNK) do
   local c,m,q,n=o.c[i],o.im[i]*.0254*.0254,o.q[i],o.turn[i]
   local rx,ry,rz=c[1]-t[1],c[2]-t[2],c[3]-t[3]
   xx,yy,zz=xx+(ry*ry+rz*rz)*m,yy+(rx*rx+rz*rz)*m,zz+(rx*rx+ry*ry)*m xy,xz,yz=xy-rx*ry*m,xz-rx*rz*m,yz-ry*rz*m
   for e=1,3 do
    local ax,ay,az=qrot(q[1],q[2],q[3],q[4],e==1 and 1 or 0,e==2 and 1 or 0,e==3 and 1 or 0)
    local w=n[e] xx,xy,xz,yy,yz,zz=xx+w*ax*ax,xy+w*ax*ay,xz+w*ax*az,yy+w*ay*ay,yz+w*ay*az,zz+w*az*az
   end
  end
  local det=xx*(yy*zz-yz*yz)-xy*(xy*zz-yz*xz)+xz*(xy*yz-yy*xz)
  if det>1e-9 then
   k=-1/det
   lx,ly,lz=((yy*zz-yz*yz)*lx+(xz*yz-xy*zz)*ly+(xy*yz-xz*yy)*lz)*k,((xz*yz-xy*zz)*lx+(xx*zz-xz*xz)*ly+(xy*xz-xx*yz)*lz)*k,((xy*yz-xz*yy)*lx+(xy*xz-xx*yz)*ly+(xx*yy-xy*xy)*lz)*k
  else lx,ly,lz=0,0,0 end
  for _,i in ipairs(TRUNK) do
   local c,a,g=o.c[i],add[i],go[i]
   local rx,ry,rz=c[1]-t[1],c[2]-t[2],c[3]-t[3]
   a[1],a[2],a[3]=a[1]+lx,a[2]+ly,a[3]+lz
   g[1],g[2],g[3]=g[1]+px+(ly*rz-lz*ry)*RAD,g[2]+py+(lz*rx-lx*rz)*RAD,g[3]+pz+(lx*ry-ly*rx)*RAD moved[i]=true
  end
  px,py,pz,lx,ly,lz=0,0,0,0,0,0
 end
end
-- Gives the bodies all of it.
local function give(st,o)
 if o.anchored then px,py,pz,lx,ly,lz=0,0,0,0,0,0 end
 pushed(o)
 for i in pairs(moved) do
  local a,g,b=add[i],go[i],st.bodies[i]
  if b:IsMotionEnabled() then
   if a[1]*a[1]+a[2]*a[2]+a[3]*a[3]>1e-4 then
    local q=o.q[i]
    spin:SetUnpacked(qrot(-q[1],-q[2],-q[3],q[4],a[1],a[2],a[3])) b:AddAngleVelocity(spin)
   end
   if g[1]*g[1]+g[2]*g[2]+g[3]*g[3]>1e-6 then spin:SetUnpacked(g[1],g[2],g[3]) b:AddVelocity(spin) end
   if b:IsAsleep() then b:Wake() end
  end
  a[1],a[2],a[3]=0,0,0 g[1],g[2],g[3]=0,0,0 moved[i]=nil
 end
 -- (One that was only just made: active_drive.lua.)
 if st.first then M.Drive.Told(st) end
end

-- Rolls the trunk about a level way (ax, ay; the world's) toward a speed (degrees a second), no quicker than hard degrees a
-- second a second allow: over the floor under it, as a barrel does (radius: how far its middle is over that). For a struggle on
-- the ground (active_burden.lua), where heels, elbows and the floor give the push. part: 'all' of it, or only the 'hips' or
-- the 'chest' where the other is held down: the trunk twists between the two; or the 'whole' of her, limbs and all, over onto
-- another side.
local EVERY={} for i=0,17 do EVERY[i+1]=i end
local ROLLS={whole={list=EVERY,ask={0,1,2}},all={list=TRUNK,ask={0,1,2}},hips={list={0,1},ask={0}},chest={list={1,2,3,4,8},ask={2}}}
function U.Roll(o,ax,ay,want,hard,dt,radius,part)
 part=ROLLS[part or 'all']
 local spin=0
 for _,i in ipairs(part.ask) do
  local q,w=o.q[i],o.w[i]
  local x,y=qrot(q[1],q[2],q[3],q[4],w[1],w[2],w[3])
  spin=spin+x*ax+y*ay
 end
 spin=spin/#part.ask
 local change=min(max((want-spin)*.4,-hard*dt),hard*dt)
 local t=(part.list==TRUNK or part.list==EVERY) and o.middle or o.c[part.ask[1]] local r=change*RAD
 for _,i in ipairs(part.list) do
  local c,a,g=o.c[i],add[i],go[i]
  local rx,ry,rz=c[1]-t[1],c[2]-t[2],c[3]-t[3]
  a[1],a[2]=a[1]+ax*change,a[2]+ay*change
  g[1],g[2],g[3]=g[1]+ay*(rz+radius)*r,g[2]-ax*(rz+radius)*r,g[3]+(ax*ry-ay*rx)*r moved[i]=true
 end
 return spin
end
-- Turns the whole of her about the upright one (want: degrees a second), and slides her along the floor (vx, vy: inches a second;
-- light: the share of her weight that her arms and knees take off the floor meanwhile): crawling, active_ground.lua. What moves
-- her is a hand that holds the ground, so all of her goes, not the trunk alone.
function U.Turn(o,want,hard,dt)
 local spin=0
 for _,i in ipairs({0,2}) do local q,w=o.q[i],o.w[i] local _,_,z=qrot(q[1],q[2],q[3],q[4],w[1],w[2],w[3]) spin=spin+z*.5 end
 local change=min(max((want-spin)*.6,-hard*dt),hard*dt)
 local t=o.middle local r=change*RAD
 for i=0,17 do
  local c,a,g=o.c[i],add[i],go[i]
  a[3]=a[3]+change g[1],g[2]=g[1]-(c[2]-t[2])*r,g[2]+(c[1]-t[1])*r moved[i]=true
 end
end
-- Holds her chest some height over the floor, as one does who props himself up on an elbow (the elbow and the floor bear it).
function U.Prop(o,height,dt,vz)
 local want=min(max((height-(o.c[2][3]-(o.ground or 0)))*5,-20),30)
 local up=min(max((want-vz)*.35,-600*dt),900*dt)-physenv.GetGravity().z*dt*.85
 for _,i in ipairs({2,3,4,8}) do go[i][3]=go[i][3]+up moved[i]=true end
 go[1][3]=go[1][3]+up*.5 moved[1]=true
end
function U.Slide(o,vx,vy,hard,light,dt)
 local x,y,m=0,0,0
 for _,i in ipairs(TRUNK) do local k=o.im[i] local v=o.v[i] x,y,m=x+v[1]*k,y+v[2]*k,m+k end
 x,y=vx-x/m,vy-y/m
 local l=sqrt(x*x+y*y) local k=l>1e-3 and min(l*.7,hard*dt)/l or 0
 local up=-physenv.GetGravity().z*dt*light
 for i=0,17 do local g=go[i] g[1],g[2],g[3]=g[1]+x*k,g[2]+y*k,g[3]+up moved[i]=true end
end
-- Where a limb's end is to be: a place (world), the way its elbow or knee points (world), how strongly (0 to 1) and how
-- quickly the place itself is gone to (an e-fold a second). The place glides, so nothing a director decides is a jolt:
-- it is kept in the terms of the body the limb hangs on.
function U.Aim(o,k,x,y,z,kx,ky,kz,strength,quick,dt,soft)
 local l=o.limbs[k] local limb=V.LIMBS[k]
 l.soft=(l.soft or 0)+((soft or 0)-(l.soft or 0))*V.Share(9,dt)
 local base=limb.root and 2 or 0
 local q,p=o.q[base],o.p[base]
 local lx,ly,lz=qrot(-q[1],-q[2],-q[3],q[4],x-p[1],y-p[2],z-p[3])
 local ax,ay,az=qrot(-q[1],-q[2],-q[3],q[4],kx,ky,kz)
 if not l.x then
  -- From where the hand or foot is.
  local e=o.p[limb.e]
  l.x,l.y,l.z=qrot(-q[1],-q[2],-q[3],q[4],e[1]-p[1],e[2]-p[2],e[3]-p[3])
  l.kx,l.ky,l.kz=ax,ay,az
 end
 local s=V.Share(quick or 8,dt)
 l.x,l.y,l.z=l.x+(lx-l.x)*s,l.y+(ly-l.y)*s,l.z+(lz-l.z)*s
 l.kx,l.ky,l.kz=l.kx+(ax-l.kx)*s,l.ky+(ay-l.ky)*s,l.kz+(az-l.kz)*s
 l.k=(l.k or 0)+(strength-(l.k or 0))*V.Share(7,dt)
end
-- Lets a limb go soft.
function U.Loose(o,k,dt,strength)
 local l=o.limbs[k]
 l.k=(l.k or 0)+((strength or 0)-(l.k or 0))*V.Share(4,dt)
 if l.k<.02 then l.x,l.swivel=nil,nil end
end

local spine={0,0,0,0,0,0}
local function spineOf(o)
 local h,c=o.p[0],o.p[2]
 -- (Over an engine's balance only the chest is read: active_acts.lua. Down from it, then.)
 if h[1]==0 and h[2]==0 and h[3]==0 then spine[1],spine[2],spine[3]=c[1],c[2],c[3]-14 else spine[1],spine[2],spine[3]=h[1],h[2],h[3] end
 spine[4],spine[5],spine[6]=c[1],c[2],c[3]
 return spine
end
-- Where the two long bones of a limb are to be turned for its aim: the first bone's turn (world) and the bend of the
-- second.
local function aimed(o,joints,k,dt)
 local l,limb=o.limbs[k],V.LIMBS[k]
 local arm=limb.root~=nil
 local base=arm and 2 or 0
 local bq,bp=o.q[base],o.p[base]
 local x,y,z=qrot(bq[1],bq[2],bq[3],bq[4],l.x,l.y,l.z)
 local kx,ky,kz=qrot(bq[1],bq[2],bq[3],bq[4],l.kx,l.ky,l.kz)
 local p=o.q[arm and limb.root or 0]
 local s=o.p[limb.a]
 local a,b=joints[limb.a],joints[limb.b]
 local upX,upY,upZ
 if arm then upX,upY,upZ=way(o,joints,2,0,0,1) end
 x,y,z=x+bp[1],y+bp[2],z+bp[3]
 if l.flat and z>l.flat then z=l.flat end
 -- Eight times a second the elbow or knee looks for its easiest place (V.Swivel) and goes there at its own pace.
 if (l.swivelAt or 0)<=o.now then
  l.swivelAt=o.now+.12
  l.toward=V.Swivel(p[1],p[2],p[3],p[4],a,b,limb.sign,s[1],s[2],s[3],x,y,z,kx,ky,kz,o.anchored and o.ground and o.ground+2.2 or nil,arm and spineOf(o) or nil,upX,upY,upZ)
 end
 l.swivel=(l.swivel or l.toward)+min(max(l.toward-(l.swivel or l.toward),-240*dt),240*dt)
 if abs(l.swivel)>.5 then
  local ux,uy,uz=x-s[1],y-s[2],z-s[3]
  local d=sqrt(ux*ux+uy*uy+uz*uz)
  if d>1e-3 then local h=l.swivel*RAD*.5 local n=sin(h)/d kx,ky,kz=qrot(ux*n,uy*n,uz*n,cos(h),kx,ky,kz) end
 end
 local gx,gy,gz,gw,bend=V.Reach(p[1],p[2],p[3],p[4],a,b,limb.sign,s[1],s[2],s[3],x,y,z,kx,ky,kz)
 if arm then return V.ArmGoal(p[1],p[2],p[3],p[4],a,upX,upY,upZ,gx,gy,gz,gw,bend) end
 return gx,gy,gz,gw,bend
end
-- One step of the muscles after a director has spoken.
local function work(st,o,dt)
 local joints=V.Joints(st.bind,st.rig)
 for k=1,4 do
  local l,limb=o.limbs[k],V.LIMBS[k]
  if l.x and l.k>.02 then
   local arm=limb.root~=nil
   local kind=arm and 'arm' or 'leg'
   local b=joints[limb.b]
   local gx,gy,gz,gw,bend=aimed(o,joints,k,dt)
   -- (A limb at rest, l.soft: it sinks where its weight takes it, but slowly, as flesh does; a pendulum it is not.)
   local soft=l.soft or 0
   local hard=U.HARD[kind]*max(l.k,.55*soft) local most=U.MOST[kind]*(1-.72*soft)
   if o.kind=='lie' and not arm then hard=hard*U.KNEE end
   local gain=U.GAIN[kind]*(.5+.5*l.k)*(1-.65*soft)
   -- (An elbow and a knee are far stronger for what they move than the shoulder and the hip: U.FAR.)
   local far=o.kind=='held' and hard*U.FAR or hard
   local ease=o.kind=='held' and not arm and U.EASE or nil
   if l.snap then gain=gain*l.snap most=most*1.35 ease=nil l.snap=nil end
   turn(st,o,limb.a,gx,gy,gz,gw,gain,most,hard,dt,ease)
   local q=o.q[limb.a]
   gx,gy,gz,gw=V.Bent(q[1],q[2],q[3],q[4],b,limb.sign,bend)
   turn(st,o,limb.b,gx,gy,gz,gw,gain,most*1.3,far,dt,ease)
   -- The hand and the foot: as they rest, a foot a little pointed or lifted (l.flex, degrees).
   q=o.q[limb.b]
   local e=joints[limb.e]
   gx,gy,gz,gw=V.Bent(q[1],q[2],q[3],q[4],e,1,l.flex or 0)
   turn(st,o,limb.e,gx,gy,gz,gw,U.GAIN.hand,U.MOST.hand,U.HARD.hand*l.k,dt,ease)
  end
 end
 -- The trunk: the chest on the belly on the hips, a little bent (o.curl degrees forward over all) and turned (o.twist).
 if (o.trunk or 0)>.02 then
  for i=1,2 do
   local q=o.q[i-1]
   local j=joints[i]
   local gx,gy,gz,gw=qmul(q[1],q[2],q[3],q[4],j.rx,j.ry,j.rz,j.rw)
   local lx,ly,lz=way(o,joints,i==1 and 0 or 2,0,1,0)
   local h=(o.curl or 0)*.5*RAD*.5 local s=sin(h)
   gx,gy,gz,gw=qmul(lx*s,ly*s,lz*s,cos(h),gx,gy,gz,gw)
   lx,ly,lz=way(o,joints,i==1 and 0 or 2,0,0,1)
   h=(o.twist or 0)*.5*RAD*.5 s=sin(h)
   gx,gy,gz,gw=qmul(lx*s,ly*s,lz*s,cos(h),gx,gy,gz,gw)
   gx,gy,gz,gw=V.Within(q[1],q[2],q[3],q[4],j,gx,gy,gz,gw)
   turn(st,o,i,gx,gy,gz,gw,U.GAIN.trunk,U.MOST.trunk,U.HARD.trunk*o.trunk,dt,o.kind=='held' and U.EASE or nil)
  end
 end
 give(st,o)
end

-- Arms and a head of its own over the engine's word (active_acts.lua's gestures, active_drive.lua's NeckWant), for a
-- character that keeps its balance. cmd is what the engine would have each body do in the game's next step (the module's
-- Lead: a velocity, a spin in the body's own axes, 0 where it is good). What is wanted instead goes into motors for a
-- second Lead, which keeps the joints whole and takes the body's thrust out again; and the chest gets the turn about its
-- joint with the belly that takes the body's turn about its middle out as well.
--
-- That is not only for the look of it. The engine holds head and arms itself, at twice its own strength in the user's
-- settings, and braces them against the chest. With them set moving again each tick and the chest told nothing (until the
-- round of 2026-12-24) every character was pushed the same way tick after tick by its own neck: touched without any force
-- it walked 299 units, because it looked at who had touched it; arms before the face tipped one that stood 65 degrees.
-- Not the hips: the engine carries what they do over to the whole body.
local CHEST={2,4,8}
local function motor(motors,i,x,y,z) local n=#motors motors[n+1],motors[n+2],motors[n+3],motors[n+4],motors[n+5]=i,x,y,z,1 end
-- What a turn of the chest about its joint with the belly is worth about the middle of the body, row by row: body i is
-- carried by it at the place `at` (its own middle where it turns along, the joint by which it hangs where it does not).
-- For a part carried at d from the joint, its middle r from the body's: r x (turn x d). (A table of the file, not a
-- function made in each step: LuaJIT keeps what such a one can reach, ADR 0521.)
local worth={0,0,0,0,0,0,0,0,0}
local function carried(o,i,at)
 local t,j,p,w=o.middle,o.p[2],o.c[i],worth
 local m=o.im[i]*.0254*.0254
 local dx,dy,dz,rx,ry,rz=at[1]-j[1],at[2]-j[2],at[3]-j[3],p[1]-t[1],p[2]-t[2],p[3]-t[3]
 local s=dx*rx+dy*ry+dz*rz
 w[1],w[2],w[3]=w[1]+(s-dx*rx)*m,w[2]-dx*ry*m,w[3]-dx*rz*m
 w[4],w[5],w[6]=w[4]-dy*rx*m,w[5]+(s-dy*ry)*m,w[6]-dy*rz*m
 w[7],w[8],w[9]=w[7]-dz*rx*m,w[8]-dz*ry*m,w[9]+(s-dz*rz)*m
end
-- head: the spin the head is to have (a vector, its own axes), or nil.
function U.Arms(o,joints,cmd,dt,motors,head)
 -- All turns are about the middle of the whole body.
 local t,j=o.middle,o.p[2]
 local mx,my,mz,mass=0,0,0,0
 for i=0,17 do local b,m=o.c[i],o.im[i] mx,my,mz,mass=mx+b[1]*m,my+b[2]*m,mz+b[3]*m,mass+m end
 t[1],t[2],t[3]=mx/mass,my/mass,mz/mass
 local any=false
 if head and cmd[3*7+7]==0 then
  motor(motors,3,head.x,head.y,head.z)
 end
 for k=1,2 do
  local l,limb=o.limbs[k],V.LIMBS[k]
  local w=l.x and min(1,(l.k or 0)*1.15) or 0
  if w>.03 and cmd[limb.a*7+7]==0 and cmd[limb.b*7+7]==0 and cmd[limb.e*7+7]==0 then
   any=true
   local gx,gy,gz,gw,bend=aimed(o,joints,k,dt)
   local i=limb.a
   for step=1,2 do
    local q=o.q[i]
    if step==2 then local u=o.q[limb.a] gx,gy,gz,gw=V.Bent(u[1],u[2],u[3],u[4],joints[i],limb.sign,bend) end
    local rx,ry,rz=against(o,i)
    local x,y,z=V.Turn(q[1],q[2],q[3],q[4],gx,gy,gz,gw,rx,ry,rz,U.GAIN.arm,U.MOST.arm*(step==2 and 1.3 or 1),U.HARD.arm*max(l.k,.3),dt)
    -- From what the engine asks of it, and what its upper arm has given it, to its own.
    local s,n,a=o.w[i],i*7,add[i]
    x,y,z=qrot(q[1],q[2],q[3],q[4],s[1]+x-cmd[n+4],s[2]+y-cmd[n+5],s[3]+z-cmd[n+6])
    swing(o,i,(x-a[1])*w,(y-a[2])*w,(z-a[3])*w)
    i=limb.b
   end
   for i=limb.a,limb.e do
    local a,q,n=add[i],o.q[i],i*7
    local x,y,z=qrot(-q[1],-q[2],-q[3],q[4],a[1],a[2],a[3])
    motor(motors,i,cmd[n+4]+x,cmd[n+5]+y,cmd[n+6]+z)
   end
  end
 end
 if any then
  -- The chest and the collarbones turn; the head and the arms are only taken along by the neck and the shoulders.
  for k=1,9 do worth[k]=0 end
  for _,i in ipairs(CHEST) do
   local q,k=o.q[i],o.turn[i]
   carried(o,i,o.c[i])
   for axis=1,3 do
    local x,y,z=qrot(q[1],q[2],q[3],q[4],axis==1 and 1 or 0,axis==2 and 1 or 0,axis==3 and 1 or 0)
    local m,w=k[axis],worth
    w[1],w[2],w[3]=w[1]+m*x*x,w[2]+m*x*y,w[3]+m*x*z
    w[4],w[5],w[6]=w[4]+m*y*x,w[5]+m*y*y,w[6]+m*y*z
    w[7],w[8],w[9]=w[7]+m*z*x,w[8]+m*z*y,w[9]+m*z*z
   end
  end
  carried(o,3,o.p[3])
  for i=5,9,4 do for k=i,i+2 do carried(o,k,o.p[i]) end end
  local a,b,c,d,e,f,g,h,n=worth[1],worth[2],worth[3],worth[4],worth[5],worth[6],worth[7],worth[8],worth[9]
  local det=a*(e*n-f*h)-b*(d*n-f*g)+c*(d*h-e*g)
  if abs(det)>1e-9 then
   local k=-1/det
   local wx=((e*n-f*h)*lx+(c*h-b*n)*ly+(b*f-c*e)*lz)*k
   local wy=((f*g-d*n)*lx+(a*n-c*g)*ly+(c*d-a*f)*lz)*k
   local wz=((d*h-e*g)*lx+(b*g-a*h)*ly+(a*e-b*d)*lz)*k
   local size=sqrt(wx*wx+wy*wy+wz*wz)
   if size>U.BRACE then local s=U.BRACE/size wx,wy,wz=wx*s,wy*s,wz*s end
   for _,i in ipairs(CHEST) do
    if cmd[i*7+7]==0 then
     local q=o.q[i] local x,y,z=qrot(-q[1],-q[2],-q[3],q[4],wx,wy,wz)
     motor(motors,i,cmd[i*7+4]+x,cmd[i*7+5]+y,cmd[i*7+6]+z)
    end
   end
  end
 end
 px,py,pz,lx,ly,lz=0,0,0,0,0,0
 for i in pairs(moved) do local a,g=add[i],go[i] a[1],a[2],a[3]=0,0,0 g[1],g[2],g[3]=0,0,0 moved[i]=nil end
 return #motors>0
end
-- The most its arms turn its chest in one step (degrees a second).
U.BRACE=90

-- Carried -----------------------------------------------------------------------------------------------------------
-- Offsets of a hand from its shoulder and of a foot from its hip joint: forward, outward, up, in lengths of the limb; and
-- the way the elbow or the knee points in the same terms. Keep the elbow pole away from each shoulder stop.
-- The arm_poses test measures the clearance on both sides.
-- How near the ground is to her feet when they begin to feel for it, inches.
U.FEEL=15
local ARM={hang={.10,.10,-.95,-.7,.5,0},startled={.42,.34,-.10,-.35,.75,-.6},half={.34,.02,-.52,-.4,.6,-.5},out={.12,.80,-.30,-.95,.03,-.31},
 down={.50,.11,.50,.67,.22,-.71}}
local LEG={hang={.05,.05,-.965,1,.12,0},tucked={.40,.06,-.38,1,.15,.3},drawn={.24,.05,-.72,1,.12,.2},floor={.10,.09,-.93,1,.15,0}}
U.ARM,U.LEG=ARM,LEG
-- free (0 to 1): how much of the pose is meant against the world's down instead of the body's own (a leg that hangs, a
-- foot that looks for the floor).
local function limbTo(o,joints,k,pose,df,dl,du,strength,quick,dt,free,soft)
 local limb=V.LIMBS[k]
 local base=limb.root and 2 or 0
 local s=o.p[limb.a]
 local len=joints[limb.a].len+joints[limb.b].len
 local side=limb.side
 local f,l,u=(pose[1]+df)*len,(pose[2]+dl)*len*side,(pose[3]+du)*len
 local x,y,z=way(o,joints,base,f,l,u)
 local kx,ky,kz=way(o,joints,base,pose[4],pose[5]*side,pose[6])
 if free and free>0 then
  local fx,fy=way(o,joints,base,1,0,0)
  local h=sqrt(fx*fx+fy*fy)
  if h>.2 then
   fx,fy=fx/h,fy/h
   x,y,z=x+(fx*f-fy*l-x)*free,y+(fy*f+fx*l-y)*free,z+(u-z)*free
   local pl=pose[5]*side
   kx,ky,kz=kx+(fx*pose[4]-fy*pl-kx)*free,ky+(fy*pose[4]+fx*pl-ky)*free,kz+(pose[6]-kz)*free
  end
 end
 U.Aim(o,k,s[1]+x,s[2]+y,s[3]+z,kx,ky,kz,strength,quick,dt,soft)
end
U.LimbTo=limbTo

-- The states of a carried character. The first moments are fright, whatever comes later. Then she struggles, hangs and gets
-- her breath, tests the hold with one pull, hangs again; in what order, for how long and how strongly is drawn each time.
-- And she wears herself out with it (o.worn), whether or not the player lets a held body tire: after some ten seconds of it
-- she struggles seldom and weakly, and still tries the hold now and then.
U.CAUGHT=.5
-- A kick, in lengths of the leg from where the foot hangs: forward and up with the knee, and back on the way down; and how
-- much quicker the leg answers meanwhile.
U.KICK={.30,.33,.10,2.2}
-- How much stronger an elbow or a knee is for its forearm or shin than U.HARD says of the whole limb. A knee turns its
-- shin with some 16,000 degrees a second, a second, an elbow its forearm with more: at the whole limb's strength a thigh
-- that came up threw the knee open, and a forearm sank by its own weight from what she held on to.
U.FAR=2.4
-- What a second of struggling or pulling wears, what a second of hanging gives back, and the most of it.
U.WEAR={.19,.012,.74}
local function heldNext(st,o,now,tired,struggle)
 local s=o.state
 local share=struggle*(1-tired)
 if s==nil then o.state,o.till,o.power='caught',now+U.CAUGHT*rand(.9,1.25),1
 else
  local roll=rand(0,1)
  -- (From the fright into a struggle; from hanging into either, or on; from either into hanging.)
  local fight=s=='caught' and 1 or s=='hang' and .2+.55*share or 0
  local try=s=='hang' and .34 or 0
  -- (Not tired yet she does not hang twice on end: six seconds of nothing look like a thing that is held.)
  if s=='hang' and tired<.55 then roll=roll*min(1,fight+try) end
  if share<.06 or roll>=fight+try then
   o.state,o.till='hang',now+rand(1.1,3.2)*(1+.9*tired)
   -- (Which hand stays where she holds on is drawn anew.)
   o.rest=rand(0,1)
  elseif roll<fight then
   o.state,o.till,o.power='bout',now+rand(1.3,2.5)*(.6+.4*share),min(1,(.55+.45*share)*rand(.8,1.1))
   o.kick,o.beat=rand(0,6.28),rand(1.2,1.75)
   o.bouts=(o.bouts or 0)+1
   o.lead=rand(0,1)<.5 and 3 or 4
   M.Acts.Tell(st,'effort',o.power)
  else
   o.state,o.till,o.power='test',now+rand(.95,1.6),min(1,(.6+.4*share)*rand(.8,1.1))
   o.lead=rand(0,1)<.5 and 3 or 4
   M.Acts.Tell(st,'effort',.45*o.power)
  end
 end
 o.since=now
 K.say(st,'carried: %s for %.1f s (tired %.2f)',o.state,o.till-now,tired)
end
-- What holds her resists her turning about it: all of her, as one piece, loses a share of its turn about the upright
-- through the grip, more when it is fast, and a little of its swing. (Hung by one hand and kicking she span like a top,
-- up to 740 degrees a second: no shoulder and no wrist lets that happen.)
U.TWIST={1.4,3.2,.45}
local function calm(st,o,grip,dt)
 local turn,weight,px,py,mass=0,0,0,0,0
 for i=0,17 do
  local b=st.bodies[i]
  local v,c,m,q,s=b:GetVelocity(),o.c[i],o.im[i],o.q[i],o.w[i]
  local rx,ry=c[1]-grip.x,c[2]-grip.y
  local _,_,wz=qrot(q[1],q[2],q[3],q[4],s[1],s[2],s[3])
  local n=(o.turn[i][1]+o.turn[i][2]+o.turn[i][3])/3
  turn=turn+m*(rx*v.y-ry*v.x)*AREA+n*wz
  weight=weight+m*(rx*rx+ry*ry)*.0254*.0254+n
  px,py,mass=px+v.x*m,py+v.y*m,mass+m
 end
 local wz=turn/max(weight,.05)
 local d=-wz*V.Share(U.TWIST[1]+U.TWIST[2]*min(abs(wz)/300,1),dt)
 local s=V.Share(U.TWIST[3],dt)
 local x,y=-px/mass*s,-py/mass*s
 for i=0,17 do
  local c,a,g=o.c[i],add[i],go[i]
  a[3]=a[3]+d
  local f=min(max((grip.z-c[3])/30,0),1)
  g[1],g[2]=g[1]-d*RAD*(c[2]-grip.y)+x*f,g[2]+d*RAD*(c[1]-grip.x)+y*f moved[i]=true
 end
end
-- Held by an arm she draws herself up by it: all of her but that arm gets a little more than her weight toward the grip for
-- a moment, and what holds the hand holds that too. (Bent by its own muscles between a hand that cannot move and a body
-- that hangs on it, the arm was thrown about at 4,300 degrees a second.) first: the arm's upper bone; k: 0 to 1.
U.RAISE=1.22
local function raised(st,o,first,grip,k,dt)
 if k<=.01 then return end
 local p=o.p[2]
 local x,y,z=grip.x-p[1],grip.y-p[2],grip.z-p[3]
 local l=sqrt(x*x+y*y+z*z)
 if l<1 or z<0 then return end
 local v=physenv.GetGravity():Length()*dt*U.RAISE*k/l
 for i=0,17 do if i<first or i>first+2 then local g=go[i] g[1],g[2],g[3]=g[1]+x*v,g[2]+y*v,g[3]+z*v moved[i]=true end end
end
-- A hand goes to what holds her, no further than its shoulder has it easy: in lengths of the arm from the shoulder at
-- least so far forward, at most so far across and up. (Straight across to an arm she hangs by is the end of the range,
-- and there the game throws an arm about. In front of that shoulder there are 20 degrees to spare.)
U.EASY={.26,.50,.32}
local function toGrip(o,joints,k,x,y,z,strength,quick,dt)
 local limb=V.LIMBS[k]
 local s=o.p[limb.a]
 local len=joints[limb.a].len+joints[limb.b].len
 local fx,fy,fz=way(o,joints,2,1,0,0) local lx,ly,lz=way(o,joints,2,0,limb.side,0) local ux,uy,uz=way(o,joints,2,0,0,1)
 local dx,dy,dz=(x-s[1])/len,(y-s[2])/len,(z-s[3])/len
 local f,l,u=max(dx*fx+dy*fy+dz*fz,U.EASY[1]),max(dx*lx+dy*ly+dz*lz,-U.EASY[2]),min(dx*ux+dy*uy+dz*uz,U.EASY[3])
 local far=sqrt(f*f+l*l+u*u)
 if far>.96 then local k=.96/far f,l,u=f*k,l*k,u*k end
 local across=l<-.35
 local kx,ky,kz=way(o,joints,2,across and .3 or -.2,(across and .8 or .9)*limb.side,across and -.6 or -.45)
 f,l,u=f*len,l*len,u*len
 U.Aim(o,k,s[1]+fx*f+lx*l+ux*u,s[2]+fy*f+ly*l+uy*u,s[3]+fz*f+lz*l+uz*u,kx,ky,kz,strength,quick,dt)
end
-- The place she looks at while she is carried, or nil: whoever holds her. One who stands behind her is worth a glance over
-- the shoulder at the beginning of each thing she does (U.GLANCE seconds); then she looks before her.
U.GLANCE=1.3
function U.GazeAt(st)
 local o=st.muscle
 local g=o and o.kind=='held' and o.gaze
 if not g then return end
 if g=='holder' then
  local d=st.drag
  local by=d and d.ply or st.tiedBy
  if not IsValid(by) or CurTime()-(o.since or 0)<U.GLANCE then return end
  local fx,fy=way(o,V.Joints(st.bind,st.rig),2,1,0,0)
  local n=sqrt(fx*fx+fy*fy) if n<.3 then return end fx,fy=fx/n,fy/n
  local p,e=o.p[3],by:EyePos()
  local dx,dy=e.x-p[1],e.y-p[2]
  if dx*fx+dy*fy>-.25*sqrt(dx*dx+dy*dy) then return end
  return Vector(p[1]+fx*120,p[2]+fy*120,p[3]-16)
 end
 if g=='floor' then return st.heldGround and Vector(o.p[0][1],o.p[0][2],st.heldGround) or nil end
 if g=='aside' then local a=o.aside return a and Vector(a[1],a[2],a[3]) or nil end
 local p=o.p[3]
 if g=='up' then
  local fx,fy=way(o,V.Joints(st.bind,st.rig),2,1,0,0)
  return Vector(p[1]+fx*70,p[2]+fy*70,p[3]+62)
 end
 -- What holds her: the place on her the beam has.
 local d=st.drag
 local b=st.bodies[d and d.body or st.frozen or 2]
 return IsValid(b) and b:LocalToWorld(d and d.at or vector_origin) or nil
end
-- One step of a character the physics gun carries. d: the pull (st.drag), or nil when something else holds it.
function U.Held(st,now,dt)
 local o=U.Begin(st,'held',now)
 if not read(st,o) then return false end
 local joints=V.Joints(st.bind,st.rig)
 local d=st.drag
 local body=d and d.body or st.frozen or 2
 o.worn=min(max((o.worn or 0)+((o.state=='bout' and U.WEAR[1]*(o.power or 1)) or (o.state=='test' and .6*U.WEAR[1]) or -U.WEAR[2])*dt,0),U.WEAR[3])
 local tired=max(st.fatigue or 0,o.worn)
 local struggle=K.setting('struggle',60)/100
 -- Unconscious (active_drown.lua) she hangs as a thing does.
 if st.fainted then
  o.state,o.since,o.till,o.trunk,o.gaze='hang',now,now+.2,0,nil
  for k=1,4 do U.Loose(o,k,dt,0) o.limbs[k].flex=nil end
  work(st,o,dt) return true
 end
 if not o.state or now>=o.till then heldNext(st,o,now,tired,struggle) end
 -- Held under water she fights for air, tired or not, whatever the setting for a struggle in the beam says.
 local air=M.Drown and M.Drown.Fights(st)
 if air then
  tired=min(tired,.35)
  if o.state~='bout' then o.state,o.since,o.till='bout',now,now+rand(1.1,1.9) o.kick,o.lead=o.kick or rand(0,6.28),o.lead or 3 end
  o.beat=max(o.beat or 1.5,1.7) o.power=max(o.power or 0,air)
 end
 local t=now-o.since
 local power=(o.power or 0)*(1-.75*tired)
 local seed=o.seed
 -- Which way up she hangs, and how high over the ground her feet are.
 local _,_,up=way(o,joints,2,0,0,1)
 local low=min(o.p[14][3],o.p[17][3])
 local ground=st.heldGround
 if now>=(o.look or 0) then o.look=now+.1 ground=M.World.GroundUnder(o.p[0][1],o.p[0][2],o.p[0][3]) st.heldGround=ground end
 local over=ground and low-ground-st.bind.ankle or 99
 local sinking=st.bodies[0]:GetVelocity().z<-6
 local landing=up>.55 and over<16 and over>-4 and sinking
 local own=M.LIMB_OF_BODY[body]
 local grip=st.bodies[body]:LocalToWorld(d and d.at or vector_origin)
 local held=grip
 if own=='ul' or own=='ur' then
  -- Hung by an arm she takes hold of that arm, over the elbow: no shoulder reaches her own wrist up there.
  local limb=V.LIMBS[own=='ul' and 1 or 2]
  local a,b=o.p[limb.a],o.p[limb.b]
  grip=Vector(a[1]+(b[1]-a[1])*.55,a[2]+(b[2]-a[2])*.55,a[3]+(b[3]-a[3])*.55)
 end
 local breath=sin((now-o.at)*2*math.pi*(.42+.12*(1-tired)))
 -- The arms.
 for k=1,2 do
  local limb=V.LIMBS[k]
  local hurt=(st.hurt and st.hurt[limb.name] or 0)
  local able=(1-tired)*(1-.7*hurt)
  local n=V.Wander(now-o.at,seed+k)
  if own==limb.name then U.Loose(o,k,dt,0)
  elseif up<-.15 then limbTo(o,joints,k,ARM.down,.05*n,.1*n,0,.55*able,5,dt)
  elseif landing then limbTo(o,joints,k,ARM.out,.05*n,-.15,.05*n,.6*able,8,dt,1)
  elseif o.state=='caught' then
   local e=V.Swell(t/(U.CAUGHT*1.6),.22)
   limbTo(o,joints,k,ARM.startled,.05*n,.10*e,.10*e,.9*able,16,dt)
  elseif o.state=='bout' then
   -- Both hands at what holds her: tugging, not in step.
   local tug=sin(t*(5.3+k*.9)+k*2+seed*9)
   local fx,fy,fz=way(o,joints,2,1.6+.9*tug,(own and .4 or 1.7)*limb.side,-1.2-.8*tug)
   toGrip(o,joints,k,grip.x+fx,grip.y+fy,grip.z+fz,(.45+.5*power)*able,9,dt)
  elseif o.state=='test' then
   -- One pull at what holds her, both hands on it, slowly up to its strongest, and let go.
   local pull=V.Swell(min(t/max(o.till-o.since,.1),.999),.45)*power
   local fx,fy,fz=way(o,joints,2,1.4+3.2*pull,(own and .4 or 1.7)*limb.side,-1.2-1.4*pull)
   toGrip(o,joints,k,grip.x+fx,grip.y+fy,grip.z+fz,(.45+.45*pull)*able,7,dt)
  else
   -- Between two bouts one hand stays where she holds on, the other sinks.
   local stays=(k==1)==((o.rest or .3)<.5)
   if (stays or own=='ul' or own=='ur') and tired<.75 then
    local fx,fy,fz=way(o,joints,2,1.8,1.9*limb.side,-2.2+.5*breath)
    toGrip(o,joints,k,grip.x+fx,grip.y+fy,grip.z+fz,.42*able,4,dt)
   else limbTo(o,joints,k,tired<.6 and ARM.half or ARM.hang,.04*n,.03*n,.03*breath,(.52-.4*tired)*able,3,dt,1,.6) end
  end
  o.limbs[k].flex=0
 end
 -- The legs.
 for k=3,4 do
  local limb=V.LIMBS[k]
  local hurt=(st.hurt and st.hurt[limb.name] or 0)
  local able=(1-tired)*(1-.7*hurt)
  local lead=k==(o.lead or 3)
  local n=V.Wander(now-o.at,seed*3+k)
  local l=o.limbs[k]
  if own==limb.name then U.Loose(o,k,dt,0)
  elseif landing then limbTo(o,joints,k,LEG.floor,lead and .05 or -.03,0,0,.75*able+.1,9,dt,1) l.flex=8
  elseif o.state=='caught' then
   -- (Against her own body, not the world: her hips tip as the legs come up, and a goal hung in the world chased them.)
   limbTo(o,joints,k,lead and LEG.tucked or LEG.drawn,.03*n,0,0,.8*able,12,dt,0) l.flex=-6 l.snap=1.5
  elseif o.state=='bout' and up>-.2 then
   -- Kicks look for a foothold: a knee comes up with the shin hanging from it, the foot treads down and a little back,
   -- then the other; never quite the same, smaller toward the end. (With the foot led in circles both legs swung to and
   -- fro nearly straight, like a pendulum's; at half that size the film showed a character that only hung there.)
   local phase=o.kick+t*o.beat*2*math.pi+(k==3 and 0 or math.pi+.5*n)
   local size=power*V.Smooth(min(1,t/.25))*V.Smooth(min(1,max(0,o.till-now)/.5))*(1-.35*min(1,t/max(o.till-o.since,.1)))
   local s=sin(phase) local lift,tread=max(0,s),max(0,-s)
   limbTo(o,joints,k,LEG.hang,(U.KICK[1]*lift-U.KICK[3]*tread)*size,.02*n,.02+U.KICK[2]*lift*size,(.45+.55*power)*able,24,dt,0) l.flex=-12+24*size*lift l.snap=U.KICK[4]
  elseif up<-.2 then limbTo(o,joints,k,LEG.drawn,.04*n,.05,0,.30*able,4,dt)
  elseif o.state=='test' then
   -- The knees come up a little with the pull, one more than the other.
   local pull=V.Swell(min(t/max(o.till-o.since,.1),.999),.4)*power
   limbTo(o,joints,k,LEG.hang,(lead and .20 or .08)*pull,.02*n,.02+(lead and .22 or .09)*pull,(.3+.4*pull)*able,8,dt,0) l.flex=-12+16*pull
  elseif over<U.FEEL and up>.6 and tired<.95 then
   -- The ground is near: a foot is stretched for it and feels about, the other hangs.
   if lead then limbTo(o,joints,k,LEG.floor,.10*sin(t*2.6+seed*7),.05*n,-.02,.5*able,6,dt,1) l.flex=-26
   else limbTo(o,joints,k,LEG.hang,.03*n,.01*n,.10,(.26-.12*tired)*able,3,dt,1,1) l.flex=-14 end
  else
   limbTo(o,joints,k,LEG.hang,(lead and .10 or .0)+.03*n,.01*n,lead and .08 or .015,(.24-.12*tired)*able,3,dt,1,1) l.flex=-14
  end
 end
 -- The trunk: drawn together at the fright, working in a bout, breathing between.
 local caught=o.state=='caught' and V.Swell(t/.8,.2) or 0
 o.curl=4+12*caught+(o.state=='bout' and 5*sin(t*3.1+seed*5)*power or o.state=='test' and 9*V.Swell(min(t/max(o.till-o.since,.1),.999),.45)*power or 2.2*breath)+6*tired
 o.twist=o.state=='bout' and 9*sin(t*2.3+seed*11)*power or 1.5*V.Wander(now-o.at,seed)
 o.trunk=.35+.4*(1-tired)
 calm(st,o,held,dt)
 if o.state=='test' and tired<.9 and (own=='ul' or own=='ur') then raised(st,o,own=='ul' and 5 or 9,held,V.Swell(min(t/max(o.till-o.since,.1),.999),.4)*power,dt) end
 work(st,o,dt)
 -- Where she looks (U.GazeAt): who has her, mostly; what holds her when she pulls at it; up, the chin in the air, for a
 -- moment in the middle of a hard struggle; and hanging, now and then down at the floor or somewhere aside, once for a while.
 local all=max(o.till-o.since,.1)
 if o.state=='test' then o.gaze='grip'
 elseif o.state=='caught' then o.gaze=t>.12 and over>12 and 'floor' or 'holder'
 elseif o.state=='bout' then o.gaze=(o.power or 0)>.55 and t>all*.35 and t<all*.35+.75 and 'up' or 'holder'
 else
  local rest=o.rest or .5
  if rest>.62 then o.gaze=t<1.3 and over>24 and 'floor' or 'holder'
  elseif rest<.40 then
   if t>.6 and t<2.1 then
    if o.gaze~='aside' then
     -- (A place in the world, level or a little up, to the side of where her chest faces.)
     local turn=rand(35,75)*(rand(0,1)<.5 and 1 or -1)*RAD
     local x,y=way(o,joints,2,cos(turn),sin(turn),0) local n=max(sqrt(x*x+y*y),.2) local p=o.p[3]
     o.aside=o.aside or {} o.aside[1],o.aside[2],o.aside[3]=p[1]+x/n*200,p[2]+y/n*200,p[3]+rand(-10,45)
    end
    o.gaze='aside'
   else o.gaze='holder' end
  else o.gaze='holder' end
 end
 return true
end

-- Lying -------------------------------------------------------------------------------------------------------------
-- One who fell and lives lies where the fall left her. First nothing moves: the breath is out of her. Then, one thing
-- after another and never all at once: a hand finds what hurts and stays there, a knee draws up, the head lifts to see
-- who did it and sinks again, the other arm comes in. Before she gets up she gathers herself. Nothing of it is strong,
-- nothing of it repeats, and the trunk is the floor's (o.anchored: what a limb pushes, the floor holds).
--
-- Poses by how she lies: a hand from its shoulder and a foot from its hip joint, forward, outward, up, in lengths of the
-- limb; then the way the elbow or knee points.
local LIE={
 back={arm={.34,-.30,-.60,-.5,1,-.2},gather={.02,.34,-.66,-.7,.8,-.1},knee={.34,.05,-.62,1,.18,.25},low={.10,.05,-.92,1,.15,.1}},
 front={arm={.16,.22,-.02,-.8,.55,-.3},gather={.24,.26,-.10,-.9,.5,-.2},knee={.05,.30,-.66,.25,1,.3},low={.02,.10,-.94,.2,1,.2}},
 side={arm={.44,-.40,-.28,.1,.8,-.5},gather={.42,-.10,-.20,-.5,.8,-.4},knee={.42,.0,-.60,1,.05,.35},low={.16,.02,-.90,1,.1,.2}},
}
U.LIE=LIE
-- How she lies, and which of her sides is up (1 her left one, -1 her right one, 0 neither).
local function lies(o,joints)
 local _,_,f=way(o,joints,2,1,0,0) local _,_,l=way(o,joints,2,0,1,0)
 if f>.5 then return 'back',0 elseif f<-.5 then return 'front',0 end
 return 'side',l>0 and 1 or -1
end
U.Lies,U.Read,U.Work=lies,read,work
-- Where a hand is to go for a wound: beside the hit's own place, on the skin. Returns the place (world) and the body, or
-- nothing when there is none or it lies under her.
local function woundAt(st,o)
 local w=st.woundSpot
 if not w then return end
 local i=w[4]
 local q,p,c=o.q[i],o.p[i],o.c[i]
 local x,y,z=qrot(q[1],q[2],q[3],q[4],w[1],w[2],w[3])
 x,y,z=x+p[1],y+p[2],z+p[3]
 -- (Behind her no hand goes: it is held at her side, the one the wound is on.)
 if i<=2 then
  local joints=V.Joints(st.bind,st.rig)
  local body=i==0 and 0 or 2
  local fx,fy,fz=way(o,joints,body,1,0,0)
  local lx,ly,lz=way(o,joints,body,0,1,0)
  local f=(x-c[1])*fx+(y-c[2])*fy+(z-c[3])*fz
  local s=(x-c[1])*lx+(y-c[2])*ly+(z-c[3])*lz
  if f<1.5 then local k=1.5-f local n=(s>=0 and 3.4 or -3.4)-s x,y,z=x+fx*k+lx*n,y+fy*k+ly*n,z+fz*k+lz*n end
 end
 -- (Away from the middle of the part: a palm lies on it, it does not go in.)
 local dx,dy,dz=x-c[1],y-c[2],z-c[3]
 local l=sqrt(dx*dx+dy*dy+dz*dz)
 if l>.1 then dx,dy,dz=dx/l,dy/l,dz/l x,y,z=x+dx*1.3,y+dy*1.3,z+dz*1.3 end
 if dz<-.75 then return end
 return x,y,z,i
end
-- What she will do in the time she lies there: {what, limb, from, to, how strong}, seconds from now. left: how long.
local function lieplan(st,o,joints,left,share)
 local how,upper=lies(o,joints)
 o.how,o.upper=how,upper
 local plan={}
 local hurt=st.hurt or {}
 -- The hand for the wound: not the wounded arm's, not the one she lies on; the nearer of two.
 local x,y,z,body=woundAt(st,o)
 local own=body and M.LIMB_OF_BODY[body]
 local hand
 if x and body~=7 and body~=11 and body~=14 and body~=17 and body~=13 and body~=16 then
  local best
  for k=1,2 do
   local limb=V.LIMBS[k]
   if own~=limb.name and (hurt[limb.name] or 0)<.7 and not (how=='side' and upper~=0 and limb.side~=upper) then
    local s=o.p[limb.a]
    local d=sqrt((x-s[1])^2+(y-s[2])^2+(z-s[3])^2)
    d=d/(joints[limb.a].len+joints[limb.b].len)
    -- (A place right at its own shoulder folds an arm up; the other hand has it easier.)
    local cost=d+max(0,.5-d)*4
    if d<1.05 and (not best or cost<best) then best,hand=cost,k end
   end
  end
 end
 local at=rand(.35,.7)
 if hand then plan[#plan+1]={what='wound',k=hand,from=at,to=left-.55,s=rand(.62,.8)} at=at+rand(.35,.7) end
 if left>1.5 then plan[#plan+1]={what='look',from=at,to=at+rand(.9,1.5)} at=at+rand(.5,1.1) end
 -- One knee: the leg on top, or the sound one. It is drawn up slowly and stays up for a while.
 local legs={3,4}
 if (upper~=0 and V.LIMBS[4].side==upper) or (upper==0 and rand(0,1)<.5) then legs={4,3} end
 if (hurt[V.LIMBS[legs[1]].name] or 0)>.5 then legs={legs[2],legs[1]} end
 if left>1.2 then plan[#plan+1]={what='knee',k=legs[1],from=at,to=min(left,at+rand(3.4,7)),s=rand(.5,.66)} at=at+rand(.8,1.7) end
 local other=hand==1 and 2 or hand==2 and 1 or (rand(0,1)<.5 and 1 or 2)
 local free=not (how=='side' and upper~=0 and V.LIMBS[other].side~=upper) and own~=V.LIMBS[other].name
 if free then plan[#plan+1]={what='arm',k=other,from=at,to=left-.5,s=rand(.4,.55)} end
 -- Longer on the ground: one slow shift every four to nine seconds, never the same thing twice on end, no leg a second time
 -- but the other one once; three or four of them, and then she rests. (A knee that went up and down three times in ten
 -- seconds looked like a machine.)
 at=max(at,1.5)+rand(3.5,6.5)
 local last,n,second='arm',0,true
 while at<left-2 and n<4 do
  -- What there is to do now, but for what she did last; nothing left: she rests.
  local kinds={}
  if last~='look' then kinds[1]='look' end
  if last~='leg' and second then kinds[#kinds+1]='leg' end
  if last~='arm' and free then kinds[#kinds+1]='arm' end
  local what=kinds[floor(rand(1,#kinds+.999))]
  if not what then break end
  if what=='leg' then second=nil plan[#plan+1]={what='knee',k=legs[2],from=at,to=min(left-.6,at+rand(4,8)),s=rand(.36,.5),share=rand(.45,.75)}
  elseif what=='look' then plan[#plan+1]={what='look',from=at,to=at+rand(1,1.9)}
  else plan[#plan+1]={what='arm',k=other,from=at,to=min(left-.6,at+rand(4,8)),s=rand(.36,.5),df=rand(-.16,.16),dl=rand(-.10,.22)} end
  last=what n=n+1 at=at+rand(4,9)
 end
 -- And before she gets up she gets her arms and knees under her.
 if not o.stays then plan[#plan+1]={what='gather',from=left-.6,to=left+.5,s=.75*(.6+.4*share)} end
 return plan
end
-- A hit while she lies: she jerks together and a hand goes there.
function U.LieHit(st,now)
 local o=st.muscle
 if o and o.kind=='lie' then o.plan=nil o.jolt=now o.quiet=now-.1 end
end
-- One step of a character that lies and lives. left: how long it will lie there yet; share: how much of its health it
-- has.
function U.Lie(st,now,dt,left,share)
 local o=st.muscle if not (o and o.kind=='lie') then return end
 local will=K.setting('ground_writhe',55)/55
 -- (Whatever moved her trunk, a shot from the ground, a hand at an ankle, a fit of coughing, is over: it lies still again.)
 if not o.takes then o.gaze=nil M.Drive.Loosen(st,false) end
 if will<=0 and not o.takes then return end
 local hips,chest=st.bodies[0],st.bodies[2]
 -- (Falling, sliding, rolled about: she is moved, she does not move. What her own limbs do to her trunk is less than
 -- this: counted as being moved, she began anew with every knee she drew up.)
 local v,w=max(hips:GetVelocity():LengthSqr(),chest:GetVelocity():LengthSqr()),max(hips:GetAngleVelocity():LengthSqr(),chest:GetAngleVelocity():LengthSqr())
 if left>.8 and (v>70^2 or w>210^2 or not o.plan and (v>34^2 or w>75^2)) and now-o.at<(o.plan and 1e9 or 1.2) then
  o.quiet,o.shoved=nil,true
  local busy
  for k=1,4 do if o.limbs[k].x then U.Loose(o,k,dt,0) busy=true end end
  if busy and read(st,o) then o.anchored=true work(st,o,dt) end
  return
 end
 o.quiet=o.quiet or now
 if now-o.quiet<.12 then return end
 if not read(st,o) then return false end
 local joints=V.Joints(st.bind,st.rig)
 o.anchored=true o.trunk=0
 if not o.ground then o.ground=M.World.GroundUnder(o.p[0][1],o.p[0][2],o.p[0][3],4) or min(o.p[0][3],o.p[2][3])-5 end
 local sole=o.ground+st.bind.ankle+1.2
 -- Shoved onto another side, what she was about is over.
 if o.shoved then
  o.shoved=nil
  local how,upper=lies(o,joints)
  if how~=o.how or upper~=o.upper then o.plan=nil end
 end
 if not o.plan then
  o.plan=lieplan(st,o,joints,max(left,.4),share) o.since=now
  if K.setting('debug',0)~=0 then
   local list={} for _,p in ipairs(o.plan) do list[#list+1]=string.format('%s%s %.1f-%.1f',p.what,p.k and ' '..V.LIMBS[p.k].name or '',p.from,p.to) end
   K.say(st,'lies on its %s%s: %s',o.how,o.upper~=0 and (o.upper>0 and ', left side up' or ', right side up') or '',table.concat(list,', '))
  end
 end
 local t=now-o.since
 local how=LIE[o.how]
 local weak=min(1.15,will)*(.65+.35*share)
 local did
 if o.takes then did=true end
 for k=1,4 do
  if k~=o.takes and k~=o.strikes then
  local l=o.limbs[k]
  local limb=V.LIMBS[k]
  local arm=limb.root~=nil
  -- The last of the plan that is on for this limb.
  local e
  for _,p in ipairs(o.plan) do if t>=p.from and t<p.to and (p.k==k or p.what=='gather') then e=p end end
  local hurt=1-.6*(st.hurt and st.hurt[limb.name] or 0)
  l.flat=not arm and sole or nil
  local jolt=o.jolt and max(0,1-(now-o.jolt)/.5) or 0
  if o.takes==2 and k==4 then
   -- (The knee beside the arm that points is down, out of its way.)
   limbTo(o,joints,k,how.low,.05,.18,.02,.4*weak*hurt,4,dt,0,.3) l.flex=0
  elseif e then
   did=true
   local age=t-e.from
   -- (It comes slowly: the strength grows over a third of a second.)
   local s=e.s*weak*hurt*min(1,.35+age*1.9)
   local n=V.Wander(now-o.at,o.seed*5+k)
   if e.what=='wound' then
    local x,y,z,body=woundAt(st,o)
    if x then
     -- The wrist lies short of it, on the side of her own elbow; the palm covers it. Now and then she presses.
     local q=o.p[limb.b]
     local ex,ey,ez=q[1]-x,q[2]-y,q[3]-z
     local d=max(sqrt(ex*ex+ey*ey+ez*ez),1)
     local press=1+.25*max(0,V.Wander(t*1.3,o.seed*9))
     local kx,ky,kz=way(o,joints,2,o.how=='front' and -.6 or .15,.9*limb.side,-.45)
     U.Aim(o,k,x+ex/d*2.6,y+ey/d*2.6,z+ez/d*2.6,kx,ky,kz,s*press,2.6+5*jolt,dt,.45)
    else U.Loose(o,k,dt) end
   elseif e.what=='gather' then if arm then l.flat=o.ground+1.8 end limbTo(o,joints,k,arm and how.gather or (k==(o.lead or 3) and how.knee or how.low),.02*n,.02*n,0,s,3.2,dt,0,.35)
   elseif e.what=='knee' then
    -- Up, held with a little life in it, and let down: slowly, as one does whom it hurts.
    local a=min(1,age/1.7)*min(1,max(0,(e.to-t)/1.5))
    local up,low=how.knee,how.low
    a=V.Smooth(a)*(e.share or 1)
    limbTo(o,joints,k,low,(up[1]-low[1])*a+.02*n,(up[2]-low[2])*a,(up[3]-low[3])*a+.015*n,s,2.4,dt,0,.5)
    l.flex=-8*a
   else limbTo(o,joints,k,how.arm,(e.df or 0)+.02*n,(e.dl or 0)+.02*n,.02*n,s,e.df and 1.3 or 2,dt,0,.55) end
  elseif jolt>0 and l.x==nil and t<.5 then
   -- The jerk of a hit: every limb a little in.
   limbTo(o,joints,k,arm and how.arm or how.knee,0,0,0,.45*jolt*weak*hurt,9,dt,0,.2) did=true
  elseif l.x then U.Loose(o,k,dt,0) did=true end
  end
 end
 for _,p in ipairs(o.plan) do if p.what=='look' and t>=p.from and t<p.to then o.gaze='who' end end
 if did then work(st,o,dt) end
 return true
end

-- Legs that still bear something: kl and kr are the shares of its half of the weight each one carries (0 to 1). While a
-- foot is on the ground its leg gives everything over the hips that share of its fall back, along the leg; the floor
-- has the push (the foot presses on it). Joint turns alone never did it: a body whose legs "held their pose" fell as
-- freely as one without legs (hips 32 units down in 0.38 s, free fall 0.33).
local function bear(st,o,kl,kr,dt)
 local g=physenv.GetGravity():Length()*dt*.5
 if not o.stand then
  o.stand={}
  for i=14,17,3 do local f=o.p[i] o.stand[i]=M.World.GroundUnder(f[1],f[2],f[3]) or false end
 end
 local x,y,z=0,0,0
 for i=14,17,3 do
  local k,f,h=i==14 and kl or kr,o.p[i],o.p[i-2]
  local ground=o.stand[i]
  if k>0 and ground and f[3]-ground<st.bind.ankle+3 then
   local dx,dy,dz=h[1]-f[1],h[2]-f[2],h[3]-f[3]
   local l=sqrt(dx*dx+dy*dy+dz*dz)
   -- (A leg folded under her, or lying, carries nothing.)
   local able=min(max((l/st.bind.hips-.35)/.3,0),1)*max(dz/max(l,1),0)
   k=k*able*g/max(l,1) x,y,z=x+dx*k,y+dy*k,z+dz*k
  end
 end
 if z<=0 then return end
 for i=0,11 do local v=go[i] v[1],v[2],v[3]=v[1]+x,v[2]+y,v[3]+z moved[i]=true end
end

-- Turns the trunk as one piece until its length points that way (world, a unit vector): what the legs do for one who runs.
local function upright(o,x,y,z,quick,hard,dt)
 local h,c=o.p[0],o.p[2]
 local ux,uy,uz=c[1]-h[1],c[2]-h[2],c[3]-h[3] local l=max(sqrt(ux*ux+uy*uy+uz*uz),1) ux,uy,uz=ux/l,uy/l,uz/l
 -- (The way it is wrong, as a turn: radians about an axis.)
 local ex,ey,ez=uy*z-uz*y,uz*x-ux*z,ux*y-uy*x
 local sx,sy,sz=0,0,0
 for _,i in ipairs({0,1,2}) do local q,w=o.q[i],o.w[i] local a,b,d=qrot(q[1],q[2],q[3],q[4],w[1],w[2],w[3]) sx,sy,sz=sx+a/3,sy+b/3,sz+d/3 end
 local along=sx*ux+sy*uy+sz*uz
 local tx,ty,tz=(ex*quick/RAD-(sx-along*ux))*.4,(ey*quick/RAD-(sy-along*uy))*.4,(ez*quick/RAD-(sz-along*uz))*.4
 local size=sqrt(tx*tx+ty*ty+tz*tz) if size<1e-3 then return end
 local k=min(1,hard*dt/size) tx,ty,tz=tx*k,ty*k,tz*k
 local t=o.middle
 for _,i in ipairs(TRUNK) do
  local b,a,g=o.c[i],add[i],go[i]
  local rx,ry,rz=b[1]-t[1],b[2]-t[2],b[3]-t[3]
  a[1],a[2],a[3]=a[1]+tx,a[2]+ty,a[3]+tz
  g[1],g[2],g[3]=g[1]+(ty*rz-tz*ry)*RAD,g[2]+(tz*rx-tx*rz)*RAD,g[3]+(tx*ry-ty*rx)*RAD moved[i]=true
 end
end
-- Dying -------------------------------------------------------------------------------------------------------------
-- The muscles hold the pose death found her in and give way one after another: the legs first, one knee before the
-- other, so that she sinks and does not drop; then the trunk, the arms, the neck last. One thing only is begun: a hand goes
-- to a wound in her trunk while her knees give, and slides off it as the strength leaves her arm (U.CLUTCH: when it starts, when
-- it is over). (A shot in the head ends all of it at once.) how: 'head' or nil. Returns true while there is something left. The times are seconds, each drawn a little longer or shorter; then the most a muscle does.
local DYING={[1]={.80,2200},[2]={.88,2200},[12]={.34,3200},[15]={.34,3200},[13]={.26,3000},[16]={.26,3000},[14]={.6,1400},[17]={.6,1400},
 [5]={1.0,3400},[6]={1.1,3200},[9]={.94,3400},[10]={1.04,3200},[7]={.8,700},[11]={.8,700},[3]={1.2,1500}}
U.DYING=DYING
U.BEAR={.62,1.0}
-- How much of its strength the limb of body i has, by its wounds.
local function sound(hurt,i) local limb=M.LIMB_OF_BODY[i] return hurt and limb and 1-.6*(hurt[limb] or 0) or 1 end
function U.Die(st,now,dt,how)
 local o=st.muscle
 if not (o and o.kind=='die') then o=U.Begin(st,'die',now) o.pose,o.stand=nil,nil end
 local t=now-o.at
 local quick=how=='head' and .14 or 1
 -- Shot as she ran, her legs run on for two or three steps while the rest of her holds what it was doing; then she gives way.
 local runs=how~='head' and st.runsFor or 0
 local running=t<runs
 t=max(t-runs,0)
 if t>1.5*quick or not read(st,o) then return false end
 if not o.pose then
  o.pose={}
  for i in pairs(DYING) do
   local q,p=o.q[i],o.q[V.PARENT[i]]
   o.pose[i]={qmul(-p[1],-p[2],-p[3],p[4],q[1],q[2],q[3],q[4])}
   -- No two deaths alike: each muscle has its own time.
   o.pose[i][5]=rand(.8,1.25)
  end
  local last=rand(U.BEAR[1],U.BEAR[2])
  local first=last*rand(.6,.85)
  if rand(0,1)<.5 then o.bearl,o.bearr=first,last else o.bearl,o.bearr=last,first end
  -- Which hand: the nearer one that is sound, if it reaches. (Not every time, nor when the hit threw her.)
  o.clutch=nil
  if how~='head' and not st.flung and rand(0,1)<.8 then
   local x,y,z,body=woundAt(st,o)
   if x and body<=4 or x and body==8 then
    local joints=V.Joints(st.bind,st.rig) local best
    for k=1,2 do
     local limb=V.LIMBS[k] local s=o.p[limb.a]
     local d=sqrt((x-s[1])^2+(y-s[2])^2+(z-s[3])^2)/(joints[limb.a].len+joints[limb.b].len)
     if d<.98 and (st.hurt and st.hurt[limb.name] or 0)<.6 and (not best or d<best) then best=d o.clutch={k=k,from=rand(.04,.2),to=rand(.8,1.25)} end
    end
   end
  end
 end
 local hurt=st.hurt
 local held
 if running then
  local v=st.bodies[0]:GetVelocity() local speed=sqrt(v.x*v.x+v.y*v.y)
  -- (Down already, or stopped by something: nothing runs.)
  if speed<45 or o.p[0][3]-(o.p[14][3]+o.p[17][3])*.5<st.bind.hips*.45 then st.runsFor=now-o.at
  else
   local dx,dy=v.x/speed,v.y/speed
   local joints=V.Joints(st.bind,st.rig)
   if not o.stride then
    -- From the leg that is ahead now.
    local l,r=o.p[14],o.p[17] o.stride=((l[1]-r[1])*dx+(l[2]-r[2])*dy)>=0 and .06 or .56
   end
   local phase=o.stride+(now-o.at)*min(2.9,1.2+speed/95)
   for k=3,4 do
    local limb,l=V.LIMBS[k],o.limbs[k]
    local p=(phase+(k==4 and .5 or 0))%1
    local ahead,up
    -- On the ground from before her to behind her, and through the air to the front again.
    if p<.5 then ahead,up=.40-1.7*p,.94 else local q=(p-.5)*2 ahead,up=-.45+.85*q,.94-.36*sin(math.pi*q) end
    local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
    l.flat=nil
    U.Aim(o,k,s[1]+dx*ahead*len,s[2]+dy*ahead*len,s[3]-up*len,dx,dy,.15,1,26,dt,0)
    local gx,gy,gz,gw,bend=aimed(o,joints,k,dt)
    turn(st,o,limb.a,gx,gy,gz,gw,14,620,16000,dt)
    local r=o.q[limb.a] gx,gy,gz,gw=V.Bent(r[1],r[2],r[3],r[4],joints[limb.b],limb.sign,bend)
    turn(st,o,limb.b,gx,gy,gz,gw,14,760,16000,dt)
   end
   for i in pairs(DYING) do
    if i<12 then
     local r,p=o.pose[i],o.q[V.PARENT[i]]
     local gx,gy,gz,gw=qmul(p[1],p[2],p[3],p[4],r[1],r[2],r[3],r[4])
     turn(st,o,i,gx,gy,gz,gw,7,160,DYING[i][2],dt)
    end
   end
   -- One leg at a time bears her, not quite: she sinks a little with every step.
   local h=o.p[0]
   local ground=M.World.GroundUnder(h[1],h[2],h[3],0)
   if ground and h[3]-ground<st.bind.hips*1.2 then
    local low=ground+st.bind.hips*(.97-.16*(now-o.at)/max(runs,.1))+st.bind.ankle*.5-h[3]
    local up=-physenv.GetGravity().z*dt*.9+min(max((low*7-v.z)*.35,-300*dt),1500*dt)
    if up>0 then for i=0,17 do go[i][3]=go[i][3]+up*(i<=11 and 1.12 or .6) moved[i]=true end end
   end
   -- (Bent forward, more so with every step.)
   local bent=.22+.5*(now-o.at)/max(runs,.1) local n=1/sqrt(1+bent*bent)
   upright(o,dx*bent*n,dy*bent*n,n,7,2800,dt)
   -- (The floor has what her legs push: the trunk keeps its way.)
   px,py,pz,lx,ly,lz=0,0,0,0,0,0
   o.anchored=nil give(st,o)
   return true
  end
 end
 if o.clutch and t>=o.clutch.from and t<o.clutch.to then
  local x,y,z=woundAt(st,o)
  if x then
   local c=o.clutch local limb,l=V.LIMBS[c.k],o.limbs[c.k] local joints=V.Joints(st.bind,st.rig)
   held=limb.root
   local q=o.p[limb.b]
   local ex,ey,ez=q[1]-x,q[2]-y,q[3]-z local d=max(sqrt(ex*ex+ey*ey+ez*ez),1)
   local kx,ky,kz=way(o,joints,2,.15,.9*limb.side,-.45)
   l.flat=nil
   U.Aim(o,c.k,x+ex/d*2.4,y+ey/d*2.4,z+ez/d*2.4,kx,ky,kz,1,11,dt,0)
   local k=1-((t-c.from)/(c.to-c.from))^2
   local gx,gy,gz,gw,bend=aimed(o,joints,c.k,dt)
   turn(st,o,limb.a,gx,gy,gz,gw,10,420,8200*k,dt)
   local r=o.q[limb.a] gx,gy,gz,gw=V.Bent(r[1],r[2],r[3],r[4],joints[limb.b],limb.sign,bend)
   turn(st,o,limb.b,gx,gy,gz,gw,10,480,8200*k,dt)
  end
 end
 for i,d in pairs(DYING) do
  if not (held and (i==held+1 or i==held+2)) then
  local k=1-t/(d[1]*o.pose[i][5]*quick*sound(hurt,i))
  if k>0 then
   local r,p=o.pose[i],o.q[V.PARENT[i]]
   local gx,gy,gz,gw=qmul(p[1],p[2],p[3],p[4],r[1],r[2],r[3],r[4])
   turn(st,o,i,gx,gy,gz,gw,7,160,d[2]*k*k,dt)
  end
  end
 end
 -- (Almost the whole weight for a blink, then less and less.)
 local kl,kr=1-t/(o.bearl*quick*sound(hurt,14)),1-t/(o.bearr*quick*sound(hurt,17))
 if kl>0 or kr>0 then bear(st,o,kl>0 and .96*kl^.7 or 0,kr>0 and .96*kr^.7 or 0,dt) end
 o.anchored=nil
 give(st,o)
 return true
end

U.Read,U.Work,U.Aimed,U.Against=read,work,aimed,against
return U
