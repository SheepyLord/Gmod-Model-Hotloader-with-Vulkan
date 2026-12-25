-- Active ragdolls: the arithmetic of a body's own muscles, free of the game's API (tools/tests/hotloader_active_harness.lua
-- runs it under LuaJIT). active_muscles.lua moves a body with it whenever the engine's word is not wanted: while the
-- physics gun carries a character, while it lies hurt, while it dies.
--
-- A limb is told where its end is to be and which way its elbow or knee points; the turns of its two long bones follow
-- (Reach), kept within the range the carrier's own joint has (Within). A muscle then turns a bone toward that against
-- its parent, no faster and no harder than it is given (Turn). Lengths are inches, angles degrees, as the game has them;
-- quaternions are x, y, z, w; body i (0..17) is PhysObj i.
local M=mmdhl.active if not M then return end
local V=M.Moves or {} M.Moves=V
local sqrt,abs,max,min,sin,cos,acos,asin,atan2,exp=math.sqrt,math.abs,math.max,math.min,math.sin,math.cos,math.acos,math.asin,math.atan2,math.exp
local RAD,DEG=math.pi/180,180/math.pi
local qmul,qrot,qarc=M.QMul,M.QRot,M.QArc

-- The body each body hangs on, and the four limbs: the collarbone (none for a leg), the two long bones, the end; the
-- joint in the middle bends about its own third axis, an elbow toward less and a knee toward more.
V.PARENT={0,1,2,2,4,5,6,2,8,9,10,0,12,13,0,15,16}
V.LIMBS={{name='ul',root=4,a=5,b=6,e=7,sign=-1,side=1},{name='ur',root=8,a=9,b=10,e=11,sign=-1,side=-1},
 {name='ll',a=12,b=13,e=14,sign=1,side=1},{name='lr',a=15,b=16,e=17,sign=1,side=-1}}

-- A carrier's joints, from its rig and its bind frames (M.Bind): for each body, how it is turned against its parent in
-- the bind pose (rx..rw), its joint in the parent's frame (ax, ay, az), its range (lo, hi: about x, y, z), the way
-- its bone goes in its own frame and how long it is (dx, dy, dz, len), and the character's forward, left and up in the
-- frames of its hips and its chest. Made once a rig.
function V.Joints(bind,rig)
 if bind.joints then return bind.joints end
 local f=bind.frames
 local out={}
 local ranges={}
 for _,b in ipairs(rig.bodies or {}) do
  for i=1,17 do if b.name=='ValveBiped.Bip01_'..M.BODIES[i] and type(b.lower)=='table' and type(b.upper)=='table' then ranges[i]=b end end
 end
 local ends={[4]=5,[5]=6,[6]=7,[8]=9,[9]=10,[10]=11,[12]=13,[13]=14,[15]=16,[16]=17,[1]=2,[2]=3}
 for i=1,17 do
  local p=f[V.PARENT[i]] local c=f[i]
  local rx,ry,rz,rw=qmul(-p[4],-p[5],-p[6],p[7],c[4],c[5],c[6],c[7])
  local ax,ay,az=qrot(-p[4],-p[5],-p[6],p[7],c[1]-p[1],c[2]-p[2],c[3]-p[3])
  local j={rx=rx,ry=ry,rz=rz,rw=rw,ax=ax,ay=ay,az=az,dx=1,dy=0,dz=0,len=4}
  local e=ends[i]
  if e then
   local t=f[e]
   local dx,dy,dz=qrot(-c[4],-c[5],-c[6],c[7],t[1]-c[1],t[2]-c[2],t[3]-c[3])
   local l=sqrt(dx*dx+dy*dy+dz*dz)
   if l>1e-3 then j.dx,j.dy,j.dz,j.len=dx/l,dy/l,dz/l,l end
  end
  local r=ranges[i]
  j.known=r~=nil
  j.lo={r and tonumber(r.lower[1]) or -25,r and tonumber(r.lower[2]) or -25,r and tonumber(r.lower[3]) or -25}
  j.hi={r and tonumber(r.upper[1]) or 25,r and tonumber(r.upper[2]) or 25,r and tonumber(r.upper[3]) or 25}
  out[i]=j
 end
 for _,i in ipairs({0,2}) do
  local b=f[i]
  local function own(v) return {qrot(-b[4],-b[5],-b[6],b[7],v[1],v[2],v[3])} end
  out[i==0 and 'hips' or 'chest']={F=own(bind.F),L=own(bind.L),U=own(bind.U)}
 end
 bind.joints=out
 return out
end

-- A body's turn against its parent as the game's joint measures it: about x first, then about y, then about z (degrees).
-- That is not the order of Source's angles, which is the other way round. Measured in fifteen films on seventeen joints:
-- so read, bellies, chests, heads, forearms, thighs, shins and feet are never more than five degrees outside their ranges;
-- read as angles, they are up to a quarter of the time, by up to 79.
function V.Turns(x,y,z,w)
 return atan2(2*(x*w-y*z),1-2*(x*x+y*y))*DEG,asin(min(max(2*(x*z+y*w),-1),1))*DEG,atan2(2*(z*w-x*y),1-2*(y*y+z*z))*DEG
end
-- Local joint rotation in the same order as Turns. Inputs in degrees.
local function jointTurn(a,b,c)
 a,b,c=a*RAD*.5,b*RAD*.5,c*RAD*.5
 local sa,ca,sb,cb=sin(a),cos(a),sin(b),cos(b)
 return qmul(sa*cb,ca*sb,sa*sb,ca*cb,0,0,sin(c),cos(c))
end
-- A turn q, kept within a joint's range against its bind pose. p: the parent's turn (world), j: the joint. Returns the
-- turn, and how many degrees of what was asked the range took away.
function V.Within(px,py,pz,pw,j,x,y,z,w)
 local zx,zy,zz,zw=qmul(px,py,pz,pw,j.rx,j.ry,j.rz,j.rw)
 local tx,ty,tz=V.Turns(qmul(-zx,-zy,-zz,zw,x,y,z,w))
 local lo,hi=j.lo,j.hi
 local a,b,c=min(max(tx,lo[1]),hi[1]),min(max(ty,lo[2]),hi[2]),min(max(tz,lo[3]),hi[3])
 local off=max(abs(a-tx),abs(b-ty),abs(c-tz))
 if off<1e-6 then return x,y,z,w,0 end
 x,y,z,w=qmul(zx,zy,zz,zw,jointTurn(a,b,c))
 return x,y,z,w,off
end
-- The same joint with `room` degrees less at each end of its range: a goal that is to be held at ease. Made once; nil for one
-- whose range the rig does not say.
function V.AtEase(j,room)
 if j.ease~=nil then return j.ease or nil end
 if not j.known then j.ease=false return end
 local e={rx=j.rx,ry=j.ry,rz=j.rz,rw=j.rw,lo={},hi={}}
 for k=1,3 do local less=min(room,(j.hi[k]-j.lo[k])*.25) e.lo[k],e.hi[k]=j.lo[k]+less,j.hi[k]-less end
 j.ease=e
 return e
end
-- A middle joint (elbow, knee) bent by `bend` degrees over its bind pose's own, straight in every other way.
function V.Bent(px,py,pz,pw,j,sign,bend)
 local yaw=min(max(bend*sign,j.lo[3]),j.hi[3])
 local h=yaw*RAD*.5
 local zx,zy,zz,zw=qmul(px,py,pz,pw,j.rx,j.ry,j.rz,j.rw)
 return qmul(zx,zy,zz,zw,0,0,sin(h),cos(h))
end

-- A limb's reach. The first long bone hangs on a parent turned p (world); its joint is at (sx, sy, sz); the limb's end
-- is to be at (tx, ty, tz) and its elbow or knee to point toward (kx, ky, kz) (a way, not a place). a, b: the joints of
-- the two long bones; sign: the limb's. Returns the first bone's turn within its range, the bend (degrees over the bind
-- pose's) of the second, how much the range took of the first, and the way the first bone was asked to go.
function V.Reach(px,py,pz,pw,a,b,sign,sx,sy,sz,tx,ty,tz,kx,ky,kz)
 local ux,uy,uz=tx-sx,ty-sy,tz-sz
 local d=sqrt(ux*ux+uy*uy+uz*uz)
 if d<1e-3 then ux,uy,uz,d=0,0,-1,1e-3 else ux,uy,uz=ux/d,uy/d,uz/d end
 local la,lb=a.len,b.len
 local r=min(max(d,abs(la-lb)+.05),(la+lb)*.995)
 local ca=min(max((la*la+r*r-lb*lb)/(2*la*r),-1),1)
 local sa=sqrt(1-ca*ca)
 -- The way of the elbow, across the line to the end.
 local along=kx*ux+ky*uy+kz*uz
 local nx,ny,nz=kx-ux*along,ky-uy*along,kz-uz*along
 local l=sqrt(nx*nx+ny*ny+nz*nz)
 if l<1e-4 then nx,ny,nz=uy,-ux,0 l=sqrt(nx*nx+ny*ny) if l<1e-4 then nx,ny,nz,l=1,0,0,1 end end
 nx,ny,nz=nx/l,ny/l,nz/l
 local ax,ay,az=ux*ca+nx*sa,uy*ca+ny*sa,uz*ca+nz*sa
 local fx,fy,fz=ux*r-ax*la,uy*r-ay*la,uz*r-az*la
 l=sqrt(fx*fx+fy*fy+fz*fz) fx,fy,fz=fx/l,fy/l,fz/l
 local bend=acos(min(max(ax*fx+ay*fy+az*fz,-1),1))*DEG
 -- The first bone: from its bind way to the wanted one, then about itself until the second bends in the right plane.
 local zx,zy,zz,zw=qmul(px,py,pz,pw,a.rx,a.ry,a.rz,a.rw)
 local wx,wy,wz=qrot(zx,zy,zz,zw,a.dx,a.dy,a.dz)
 local cx,cy,cz,cw=qarc(wx,wy,wz,ax,ay,az)
 local x,y,z,w=qmul(cx,cy,cz,cw,zx,zy,zz,zw)
 if bend>3 then
  local hx,hy,hz=qrot(b.rx,b.ry,b.rz,b.rw,0,0,1)
  hx,hy,hz=qrot(x,y,z,w,hx,hy,hz)
  local mx,my,mz=(ay*fz-az*fy)*sign,(az*fx-ax*fz)*sign,(ax*fy-ay*fx)*sign
  local h=hx*ax+hy*ay+hz*az hx,hy,hz=hx-ax*h,hy-ay*h,hz-az*h
  local s=ax*(hy*mz-hz*my)+ay*(hz*mx-hx*mz)+az*(hx*my-hy*mx)
  local t=atan2(s,hx*mx+hy*my+hz*mz)*.5
  local k=sin(t)
  x,y,z,w=qmul(ax*k,ay*k,az*k,cos(t),x,y,z,w)
 end
 local off
 x,y,z,w,off=V.Within(px,py,pz,pw,a,x,y,z,w)
 -- (What the bind pose already bends counts: the middle joint's angle is taken from there.)
 local wx2,wy2,wz2=qrot(b.rx,b.ry,b.rz,b.rw,b.dx,b.dy,b.dz)
 local own=acos(min(max(wx2*a.dx+wy2*a.dy+wz2*a.dz,-1),1))*DEG
 return x,y,z,w,max(bend-own,0),off,ax,ay,az
end

-- Limit the requested upper arm, in the frame of the chest even on the floor or upside down. The axis is the
-- actual shoulder-to-elbow direction of this rig. Changing the target leaves movement to the existing motor.
V.ARM_RAISE=110
local high=-cos(V.ARM_RAISE*RAD)
local function rise(j,ux,uy,uz,x,y,z,w)
 local dx,dy,dz=qrot(x,y,z,w,j.dx,j.dy,j.dz)
 return dx*ux+dy*uy+dz*uz
end
-- Input is a legal Reach result. All three axes can be within range while the elbow is over the head. Retreat
-- along a line inside that box so the correction cannot break a custom limit. No extra search for ordinary poses.
function V.ArmGoal(px,py,pz,pw,j,ux,uy,uz,x,y,z,w,bend)
 if rise(j,ux,uy,uz,x,y,z,w)<=high then return x,y,z,w,bend end
 local zx,zy,zz,zw=qmul(px,py,pz,pw,j.rx,j.ry,j.rz,j.rw)
 ux,uy,uz=qrot(-zx,-zy,-zz,zw,ux,uy,uz)
 local a,b,c=V.Turns(qmul(-zx,-zy,-zz,zw,x,y,z,w))
 local lo,hi=j.lo,j.hi
 local a0,b0,c0=min(max(0,lo[1]),hi[1]),min(max(0,lo[2]),hi[2]),min(max(0,lo[3]),hi[3])
 local gx,gy,gz,gw=jointTurn(a0,b0,c0)
 -- A custom joint may itself hold an arm up. Leave its choice in place.
 if rise(j,ux,uy,uz,gx,gy,gz,gw)>high then return x,y,z,w,bend end
 local low,top=0,1
 for _=1,9 do
  local k=(low+top)*.5
  local tx,ty,tz,tw=jointTurn(a0+(a-a0)*k,b0+(b-b0)*k,c0+(c-c0)*k)
  if rise(j,ux,uy,uz,tx,ty,tz,tw)<=high then low=k gx,gy,gz,gw=tx,ty,tz,tw else top=k end
 end
 x,y,z,w=qmul(zx,zy,zz,zw,gx,gy,gz,gw)
 return x,y,z,w,bend
end

-- An elbow swivels to where its joint is easy: the turn (degrees) of the wished way (kx, ky, kz) about the line from the
-- joint to the end that the range takes least from, the nearer to the wish the better. low: a height the elbow or knee
-- should stay over (the floor's), or nil. spine: the hips' and the chest's places (six numbers) an elbow keeps clear of, or
-- nil: nothing in the game keeps an upper arm out of her own body. The other arguments are Reach's.
local SWIVEL={0,-28,28,-56,56,-90,90,-130,130}
-- How far an elbow keeps from the line of the spine (inches).
V.TRUNK=6.5
-- (A knee has little of that: sign over 0.)
function V.Swivel(px,py,pz,pw,a,b,sign,sx,sy,sz,tx,ty,tz,kx,ky,kz,low,spine,upX,upY,upZ)
 local ux,uy,uz=tx-sx,ty-sy,tz-sz
 local d=sqrt(ux*ux+uy*uy+uz*uz)
 if d<1e-3 then return 0 end
 ux,uy,uz=ux/d,uy/d,uz/d
 local best,most=0,math.huge
 for n=1,sign>0 and 3 or #SWIVEL do
  local t=SWIVEL[n]
  local h=t*RAD*.5 local s=sin(h)
  local x,y,z=qrot(ux*s,uy*s,uz*s,cos(h),kx,ky,kz)
  local _,_,_,_,_,off,ax,ay,az=V.Reach(px,py,pz,pw,a,b,sign,sx,sy,sz,tx,ty,tz,x,y,z)
  local cost=off+abs(t)*.14
  -- Prefer a lower elbow that still puts the hand on target before ArmGoal has to shorten the reach.
  if upX then cost=cost+max(0,ax*upX+ay*upY+az*upZ-high)*DEG end
  if low then cost=cost+max(0,low-(sz+az*a.len))*7 end
  if spine then
   local ex,ey,ez=sx+ax*a.len,sy+ay*a.len,sz+az*a.len
   local dx,dy,dz=spine[4]-spine[1],spine[5]-spine[2],spine[6]-spine[3]
   local n=min(max(((ex-spine[1])*dx+(ey-spine[2])*dy+(ez-spine[3])*dz)/max(dx*dx+dy*dy+dz*dz,1e-6),0),1)
   ex,ey,ez=ex-spine[1]-dx*n,ey-spine[2]-dy*n,ez-spine[3]-dz*n
   cost=cost+max(0,V.TRUNK-sqrt(ex*ex+ey*ey+ez*ez))*9
  end
  if cost<most then best,most=t,cost end
 end
 return best
end

-- What a muscle does in dt seconds: the change of a body's spin against its parent's, in the body's own axes (degrees a
-- second). The body is turned q now and is to be turned g; wx, wy, wz: how it turns against its parent now. gain: the
-- share of the way it goes a second; most: the fastest; hard: the most the spin changes a second (what the muscle can
-- lift).
function V.Turn(x,y,z,w,gx,gy,gz,gw,wx,wy,wz,gain,most,hard,dt)
 local a,b,c,d=qmul(-x,-y,-z,w,gx,gy,gz,gw)
 if d<0 then a,b,c,d=-a,-b,-c,-d end
 local l=sqrt(a*a+b*b+c*c)
 local k=l>1e-9 and 2*atan2(l,d)*DEG/l*gain or 0
 local vx,vy,vz=a*k,b*k,c*k
 l=sqrt(vx*vx+vy*vy+vz*vz)
 if l>most then k=most/l vx,vy,vz=vx*k,vy*k,vz*k end
 vx,vy,vz=vx-wx,vy-wy,vz-wz
 l=sqrt(vx*vx+vy*vy+vz*vz)
 local limit=hard*dt
 if l>limit then k=limit/l vx,vy,vz=vx*k,vy*k,vz*k end
 return vx,vy,vz
end

-- Curves ------------------------------------------------------------------------------------------------------------
-- 0 to 1 with a slow start and a slow end.
function V.Smooth(t) t=min(max(t,0),1) return t*t*(3-2*t) end
-- A movement that comes fast and goes slowly: 0 at 0 and at 1, its height at `peak`.
function V.Swell(t,peak)
 if t<=0 or t>=1 then return 0 end
 if t<peak then return V.Smooth(t/peak) end
 return 1-V.Smooth((t-peak)/(1-peak))
end
-- A slow wander between -1 and 1 that does not repeat within a minute (three sines of unlike lengths).
function V.Wander(t,seed) return .5*sin(t*1.31+seed*17)+.3*sin(t*.83+seed*31)+.2*sin(t*2.17+seed*7) end
-- The share of the way something goes in dt seconds at `rate` (an e-fold a second).
function V.Share(rate,dt) return 1-exp(-rate*dt) end
return V
