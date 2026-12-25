-- Dynamic ragdoll collision joints (realistic ragdoll joints; ADR 0295, ADR 0296, ADR 0297): the data and the math,
-- free of the game's API, so tools/tests/hotloader_anatomy_harness.lua runs it under LuaJIT. anatomy.lua applies it in
-- the game.
--
-- A Model Hotloader carrier is an 18-body ValveBiped ragdoll whose joints Source holds with hard limits (the .phy).
-- On top of them this adds what a body's muscles and ligaments do when nobody moves them:
--  * passive joint moments: next to nothing in the middle of a joint's range, rising exponentially towards its end
--    (Riener & Edrich 1999 and the other measurements in docs/RESEARCH.md), with damping, so a limb pushed past its
--    range is pulled back instead of resting against a hard stop;
--  * two-joint muscles (hamstrings, rectus femoris, gastrocnemius, in Riener & Edrich's measured equations): how far the hip
--    flexes depends on the knee, how far the knee flexes on the hip, and the ankle's dorsiflexion on the knee;
--  * relaxed fingers (client side, drawn only): a resting curl that follows the wrist (tenodesis), sags under gravity
--    and the hand's own motion, and gives way against the world and comes back;
--  * real body segments (A.SEGMENTS, de Leva 1996): each body's share of the mass and its inertia, for the body weights
--    setting;
--  * high heels: a bind pose whose feet point down (A.Heel, read from the foot's own shape) has the ankle's angles read
--    from the anatomical neutral.
-- Angles are degrees, moments newton metres for a 70 kg, 1.75 m adult in Earth's gravity; anatomy.lua scales them to
-- the ragdoll's mass, size and the server's gravity. Body i (0..17) is PhysObj i, as in physics_profile.lua.
mmdhl=mmdhl or {}
local A={} mmdhl.anatomy=A
A.VERSION=1
local sqrt,exp,atan2,abs,max,min,sin,cos,floor=math.sqrt,math.exp,math.atan2,math.abs,math.max,math.min,math.sin,math.cos,math.floor
local RAD,DEG=math.pi/180,180/math.pi
A.RAD,A.DEG=RAD,DEG

A.BODIES={[0]='Pelvis','Spine1','Spine4','Head1','L_Clavicle','L_UpperArm','L_Forearm','L_Hand','R_Clavicle','R_UpperArm','R_Forearm','R_Hand','L_Thigh','L_Calf','L_Foot','R_Thigh','R_Calf','R_Foot'}
A.PARENT={[0]=-1,0,1,2,2,4,5,6,2,8,9,10,0,12,13,0,15,16}
A.SIDE={[0]=0,0,0,0,1,1,1,1,-1,-1,-1,-1,1,1,1,-1,-1,-1}

-- Vectors and quaternions as plain numbers (x,y,z[,w]): nothing here allocates per call.
local function dot(ax,ay,az,bx,by,bz) return ax*bx+ay*by+az*bz end
local function cross(ax,ay,az,bx,by,bz) return ay*bz-az*by,az*bx-ax*bz,ax*by-ay*bx end
local function norm(x,y,z) local l=sqrt(x*x+y*y+z*z) if l<1e-12 then return 0,0,0,0 end return x/l,y/l,z/l,l end
local function qmul(ax,ay,az,aw,bx,by,bz,bw)
 return aw*bx+ax*bw+ay*bz-az*by,aw*by-ax*bz+ay*bw+az*bx,aw*bz+ax*by-ay*bx+az*bw,aw*bw-ax*bx-ay*by-az*bz
end
-- v' = q v q*: a vector of the frame q maps from, in the frame it maps to.
local function qrot(qx,qy,qz,qw,vx,vy,vz)
 local tx,ty,tz=2*(qy*vz-qz*vy),2*(qz*vx-qx*vz),2*(qx*vy-qy*vx)
 return vx+qw*tx+(qy*tz-qz*ty),vy+qw*ty+(qz*tx-qx*tz),vz+qw*tz+(qx*ty-qy*tx)
end
local function qnorm(x,y,z,w) local l=sqrt(x*x+y*y+z*z+w*w) if l<1e-12 then return 0,0,0,1 end return x/l,y/l,z/l,w/l end
local function qaxis(ax,ay,az,angle) local s=sin(angle*.5) return ax*s,ay*s,az*s,cos(angle*.5) end
-- The shortest rotation taking unit vector u to unit vector v.
local function qarc(ux,uy,uz,vx,vy,vz)
 local d=dot(ux,uy,uz,vx,vy,vz)
 if d<-0.999999 then
  local px,py,pz=cross(ux,uy,uz,1,0,0) if px*px+py*py+pz*pz<1e-6 then px,py,pz=cross(ux,uy,uz,0,1,0) end
  px,py,pz=norm(px,py,pz) return px,py,pz,0
 end
 local cx,cy,cz=cross(ux,uy,uz,vx,vy,vz)
 return qnorm(cx,cy,cz,1+d)
end
A.Dot,A.Cross,A.Norm,A.QMul,A.QRot,A.QNorm,A.QAxis,A.QArc=dot,cross,norm,qmul,qrot,qnorm,qaxis,qarc

-- Source's QAngle (pitch, yaw, roll in degrees) as a quaternion: AngleQuaternion of the SDK's mathlib, the rotation
-- Rz(yaw) Ry(pitch) Rx(roll) whose columns are an entity's forward, left and up.
function A.AngleQuat(p,y,r)
 local sp,cp=sin(p*RAD*.5),cos(p*RAD*.5) local sy,cy=sin(y*RAD*.5),cos(y*RAD*.5) local sr,cr=sin(r*RAD*.5),cos(r*RAD*.5)
 return sr*cp*cy-cr*sp*sy,cr*sp*cy+sr*cp*sy,cr*cp*sy-sr*sp*cy,cr*cp*cy+sr*sp*sy
end
-- And back (MatrixAngles of the SDK's mathlib): pitch, yaw, roll in degrees.
function A.QuatAngles(x,y,z,w)
 local m00,m10,m20=1-2*(y*y+z*z),2*(x*y+z*w),2*(x*z-y*w)
 local m01,m11,m21=2*(x*y-z*w),1-2*(x*x+z*z),2*(y*z+x*w)
 local m22=1-2*(x*x+y*y)
 local xy=sqrt(m00*m00+m10*m10)
 if xy>0.001 then return atan2(-m20,xy)*DEG,atan2(m10,m00)*DEG,atan2(m21,m22)*DEG end
 return atan2(-m20,xy)*DEG,atan2(-m01,m11)*DEG,0
end

-- Swing and twist of a rotation about its frame's +X (a bone's long axis): the twist angle (radians, right hand about
-- +X) and the swing as a rotation vector (radians), which lies in the frame's YZ plane.
function A.SwingTwist(x,y,z,w)
 if w<0 then x,y,z,w=-x,-y,-z,-w end
 local tw=0 if x*x+w*w>1e-12 then tw=2*atan2(x,w) end
 local hx,hw=sin(tw*.5),cos(tw*.5)
 -- S = D * T^-1, T = (hx,0,0,hw)
 local sx,sy,sz,sw=qmul(x,y,z,w,-hx,0,0,hw)
 local l=sqrt(sx*sx+sy*sy+sz*sz)
 if l<1e-9 then return tw,0,0,0 end
 if sw<0 then sx,sy,sz,sw=-sx,-sy,-sz,-sw end
 local k=2*atan2(l,sw)/l
 return tw,sx*k,sy*k,sz*k
end

-- The joints. dof: id; kind 'swing' (an axis across the bone: the rotation that moves the bone's far end towards
-- `dir`, a direction at the neutral pose), 'twist' (about the bone: positive turns `from` towards `to`) or 'cone'
-- (how far the bone has swung from its neutral direction, whichever way: the size of the swing, never negative; an
-- end only, hi, mhi and bhi).
-- Directions: F forward, B back, U up, D down, L/R the character's left/right, LAT/MED away from/towards the
-- midline, PALM the palm's side, RAD the thumb's side. lo/hi (degrees): where the passive moment reaches mlo (pushing
-- the angle up) and mhi (pushing it down), N m; blo/bhi: how fast it rises past them, per degree.
-- Values and their sources: docs/RESEARCH.md "Realistic ragdoll joints" (filled from the research, ADR 0295).
A.JOINTS={}
-- Measured equations whose terms each depend on several joints' angles (Riener & Edrich 1999 for the hip, knee and
-- ankle in the sagittal plane), as elastic elements (ADR 0304): see riener() below. Every angle is in this file's own
-- sense (the paper's signs converted where it measures the other way).
A.COUPLED={}
local function swing(id,dir,lo,hi,mlo,mhi,blo,bhi) return {id=id,kind='swing',dir=dir,lo=lo,hi=hi,mlo=mlo,mhi=mhi,blo=blo,bhi=bhi or blo} end
local function twist(id,from,to,lo,hi,mlo,mhi,blo,bhi) return {id=id,kind='twist',from=from,to=to,lo=lo,hi=hi,mlo=mlo,mhi=mhi,blo=blo,bhi=bhi or blo} end
local function cone(id,hi,mhi,bhi) return {id=id,kind='cone',hi=hi,mhi=mhi,bhi=bhi} end
A.Swing,A.Twist,A.Cone=swing,twist,cone
-- Viscous damping in the middle of the range (N m s/rad) and the share of critical damping near the ends.
A.DAMPING_RATIO=.6
A.RELAX=.8
-- Exponents are capped (exp(8) is about 3000 times the end-of-range moment) and so is a tick's change of a joint's
-- speed: the implicit step already bounds both, this keeps a broken input finite.
A.MAX_EXPONENT=8
A.MAX_COUPLED_EXPONENT=7
A.MAX_SPEED_CHANGE=10
A.MAX_BODY_SPIN=15

local function directionVector(frame,name,side,extra)
 local F,L,U=frame.F,frame.L,frame.U
 if name=='F' then return F[1],F[2],F[3] elseif name=='B' then return -F[1],-F[2],-F[3]
 elseif name=='U' then return U[1],U[2],U[3] elseif name=='D' then return -U[1],-U[2],-U[3]
 elseif name=='L' then return L[1],L[2],L[3] elseif name=='R' then return -L[1],-L[2],-L[3]
 elseif name=='LAT' then local s=side~=0 and side or 1 return L[1]*s,L[2]*s,L[3]*s
 elseif name=='MED' then local s=side~=0 and -side or -1 return L[1]*s,L[2]*s,L[3]*s
 elseif extra and extra[name] then local v=extra[name] return v[1],v[2],v[3] end
 -- PALM, RAD and their opposites exist only for a hand whose fingers give a palm (A.Palm); nil otherwise, and the
 -- caller says why (the code validation of 2026-12-01, H1: an error here ran every frame).
 return nil
end
A.DirectionVector=directionVector

local function boneByName(rig,name)
 for k,b in ipairs(rig.bones or {}) do if b.name==name then return k,b end end
end
local function vec3(t) return {tonumber(t and t[1]) or 0,tonumber(t and t[2]) or 0,tonumber(t and t[3]) or 0} end

-- The character's own forward, left and up (model space), from its bind pose: up from the pelvis to the head, left
-- from the right shoulder to the left one (the thighs if the shoulders coincide).
function A.Frame(rig)
 local function pos(name) local _,b=boneByName(rig,'ValveBiped.Bip01_'..name) return b and vec3(b.position) end
 local pelvis,head=pos('Pelvis'),pos('Head1')
 if not (pelvis and head) then return nil,'the rig has no pelvis or head' end
 local ux,uy,uz,ul=norm(head[1]-pelvis[1],head[2]-pelvis[2],head[3]-pelvis[3])
 if ul<1e-6 then return nil,'the head is at the pelvis' end
 -- A carrier's model space is the engine's, Z up: a head a little behind or before the pelvis is posture, not up.
 if uz>.9 then ux,uy,uz=0,0,1 end
 local function side(a,b)
  local l,r=pos(a),pos(b) if not (l and r) then return 0,0,0 end
  local x,y,z=l[1]-r[1],l[2]-r[2],l[3]-r[3] local d=dot(x,y,z,ux,uy,uz)
  return x-ux*d,y-uy*d,z-uz*d
 end
 local lx,ly,lz,ll=norm(side('L_UpperArm','R_UpperArm'))
 if ll<1e-6 then lx,ly,lz,ll=norm(side('L_Thigh','R_Thigh')) end
 if ll<1e-6 then return nil,'the left side cannot be told from the right' end
 local fx,fy,fz=cross(lx,ly,lz,ux,uy,uz)
 return {F={fx,fy,fz},L={lx,ly,lz},U={ux,uy,uz}}
end

-- The palm's side and the thumb's (radial) side of a hand in the bind pose, from where its fingers start: across
-- the knuckles from the little finger to the index, along the hand to the middle finger; the left hand's palm is
-- along x across, the right hand's against it.
function A.Palm(rig,side)
 local s=side>0 and 'L_' or 'R_'
 local function pos(name) local _,b=boneByName(rig,'ValveBiped.Bip01_'..s..name) return b and vec3(b.position) end
 local hand,index,middle,little=pos('Hand'),pos('Finger1'),pos('Finger2'),pos('Finger4')
 if not (hand and index and middle and little) then return nil end
 local ax,ay,az,al=norm(index[1]-little[1],index[2]-little[2],index[3]-little[3])
 local dx,dy,dz,dl=norm(middle[1]-hand[1],middle[2]-hand[2],middle[3]-hand[3])
 if al<1e-6 or dl<1e-6 then return nil end
 local nx,ny,nz,nl=norm(cross(dx,dy,dz,ax,ay,az))
 if nl<1e-6 then return nil end
 if side<0 then nx,ny,nz=-nx,-ny,-nz end
 -- The radial direction made square to the hand's axis.
 local k=dot(ax,ay,az,dx,dy,dz) local rx,ry,rz=norm(ax-dx*k,ay-dy*k,az-dz*k)
 return {nx,ny,nz},{rx,ry,rz},{dx,dy,dz}
end

-- Bodies below a body (itself included).
local function subtree(i)
 local set={[i]=true} local grew=true
 while grew do grew=false for b=0,17 do if not set[b] and set[A.PARENT[b]] then set[b]=true grew=true end end end
 return set
end
A.Subtree=subtree

-- How the bodies answer a joint's moment (ADR 0301). The moment goes in as equal and opposite angular impulses on the
-- joint's own two bodies, the child and its parent, and each body pushed turns at first about its own centre of mass;
-- the ball joints then carry the rest. So each side's inertia is that of the bodies it pushes, about the joint, with a
-- quarter of the mass hanging from them (a body hanging from a ball joint answers a push at its pivot with about a
-- quarter of its mass). A clavicle, which its own joint holds within a few degrees of the chest, takes a shoulder's
-- reaction together with the chest (A.MOVES_WITH, shared by their inertia about their centre): alone, a weighed
-- clavicle (2.5 % of the body) spun against those narrow limits and shook the arm (PoC run 26). Until ADR 0301 the
-- hips', the shoulders' and the neck's reactions were shared by the whole torso (pelvis, both spine bodies, both
-- clavicles): a hip then pulled at the shoulders and the spine, and whenever the torso bent the spring's push went to
-- bodies other than the ones whose angle it measures, which fed the joints energy. Ragdolls crept over the floor by
-- themselves, their thighs drifted apart over an edge, and the joints felt strained (the user's report of 2026-12-01;
-- runs 24-26).
local IN=0.0254
A.MOVES_WITH={[4]=2,[8]=2}
-- Squared distance (m2) of point p from the line through o along unit a (points in inches).
local function offLine(p,o,ax,ay,az)
 local x,y,z=(p[1]-o[1])*IN,(p[2]-o[2])*IN,(p[3]-o[3])*IN
 local along=dot(x,y,z,ax,ay,az)
 return max(x*x+y*y+z*z-along*along,0)
end

-- A ragdoll's plan from its rig (rig.json: bones with name, physics body, model-space position and rotation x,y,z,w),
-- body masses (kg, index 0..17), optional own inertias (kg m2, the mean of GetInertia) and centres of mass (model
-- space, inches; the bone's midpoint towards its child body when absent). Returns plan or nil, reason.
function A.Setup(rig,mass,own,com)
 if type(rig)~='table' or type(rig.bones)~='table' then return nil,'no rig' end
 local frame,why=A.Frame(rig) if not frame then return nil,why end
 local bone={} local q0,p0={}, {}
 for k,b in ipairs(rig.bones) do
  local i=tonumber(b.physics)
  if i and i>=0 and i<=17 then
   if b.name~='ValveBiped.Bip01_'..A.BODIES[i] then return nil,'body '..i..' is '..tostring(b.name) end
   bone[i]=k local r=b.rotation
   if type(r)~='table' then return nil,'body '..i..' has no rotation' end
   q0[i]={qnorm(tonumber(r[1]) or 0,tonumber(r[2]) or 0,tonumber(r[3]) or 0,tonumber(r[4]) or 1)} p0[i]=vec3(b.position)
  end
 end
 for i=0,17 do if not bone[i] then return nil,'the rig has no body '..i end end
 mass=mass or {} local m={} local total=0
 for i=0,17 do m[i]=tonumber(mass[i]) or 70/18 total=total+m[i] end
 -- Neutral pose: the bind pose with each upper arm hanging down instead of the model's A or T pose (shortest arc
 -- about the shoulder, carried by the forearm and hand).
 local qn,pn={},{}
 for i=0,17 do qn[i]={q0[i][1],q0[i][2],q0[i][3],q0[i][4]} pn[i]={p0[i][1],p0[i][2],p0[i][3]} end
 local corrections={}
 for _,arm in ipairs({5,9}) do
  local q=q0[arm] local ax,ay,az=qrot(q[1],q[2],q[3],q[4],1,0,0)
  local U=frame.U local rx,ry,rz,rw=qarc(ax,ay,az,-U[1],-U[2],-U[3])
  corrections[arm]={rx,ry,rz,rw}
  local pivot=p0[arm]
  for b in pairs(subtree(arm)) do
   local t=q0[b] qn[b]={qnorm(qmul(rx,ry,rz,rw,t[1],t[2],t[3],t[4]))}
   local v=p0[b] local x,y,z=qrot(rx,ry,rz,rw,v[1]-pivot[1],v[2]-pivot[2],v[3]-pivot[3])
   pn[b]={pivot[1]+x,pivot[2]+y,pivot[3]+z}
  end
 end
 -- Centres of mass at the neutral pose.
 local c={}
 for i=0,17 do
  if com and com[i] then local v=com[i] local q=qn[i] local x,y,z=qrot(q[1],q[2],q[3],q[4],v[1],v[2],v[3]) c[i]={pn[i][1]+x,pn[i][2]+y,pn[i][3]+z}
  else
   local child for b=0,17 do if A.PARENT[b]==i and (not child or b==i+1) then child=b end end
   if child and A.SIDE[child]==A.SIDE[i] then c[i]={(pn[i][1]+pn[child][1])*.5,(pn[i][2]+pn[child][2])*.5,(pn[i][3]+pn[child][3])*.5}
   else c[i]={pn[i][1],pn[i][2],pn[i][3]} end
  end
 end
 -- Size: the stature from the head bone to the lower foot, plus the head above its bone (about 12 %).
 local footZ=math.huge for _,f in ipairs({14,17}) do footZ=min(footZ,dot(pn[f][1],pn[f][2],pn[f][3],frame.U[1],frame.U[2],frame.U[3])) end
 local headZ=dot(pn[3][1],pn[3][2],pn[3][3],frame.U[1],frame.U[2],frame.U[3])
 local stature=(headZ-footZ)*IN*1.12
 if not (stature>.3 and stature<5) then stature=1.75 end
 local palms={}
 for _,side in ipairs({1,-1}) do
  local n,r=A.Palm(rig,side)
  if n then
   -- Carried to the neutral pose with the arm.
   local q=corrections[side>0 and 5 or 9]
   local nx,ny,nz=qrot(q[1],q[2],q[3],q[4],n[1],n[2],n[3]) local rx,ry,rz=qrot(q[1],q[2],q[3],q[4],r[1],r[2],r[3])
   palms[side]={PALM={nx,ny,nz},RAD={rx,ry,rz},DORSUM={-nx,-ny,-nz},ULN={-rx,-ry,-rz}}
  end
 end
 -- Each body's own inertia about its centre (kg m2): the mean principal moment the game gives, else a guess from
 -- its mass (radius of gyration 8 cm).
 local ownI={}
 for i=0,17 do ownI[i]=tonumber(own and own[i]) or m[i]*.0064 if ownI[i]<=0 then ownI[i]=m[i]*.0064 end end
 -- The bodies that take a joint's reaction: its parent, and what the parent moves with; their shares are their
 -- inertias about their common centre, and their sum the side's inertia.
 local function parentSide(parent)
  local list={parent} if A.MOVES_WITH[parent] then list[2]=A.MOVES_WITH[parent] end
  if #list==1 then return {{body=parent,share=1}},nil end
  local tm,gx,gy,gz=0,0,0,0
  for _,b in ipairs(list) do tm=tm+m[b] gx,gy,gz=gx+m[b]*c[b][1],gy+m[b]*c[b][2],gz+m[b]*c[b][3] end
  local g={gx/tm,gy/tm,gz/tm} local out,total={},0
  for _,b in ipairs(list) do
   local x,y,z=(c[b][1]-g[1])*IN,(c[b][2]-g[2])*IN,(c[b][3]-g[3])*IN
   local share=ownI[b]+m[b]*(x*x+y*y+z*z) out[#out+1]={body=b,share=share} total=total+share
  end
  return out,total
 end
 local plan={frame=frame,q0=q0,qn=qn,p0=p0,pn=pn,mass=m,own=ownI,totalMass=total,stature=stature,scale=(total/70)*(stature/1.75),
  joints={},corrections=corrections,palms=palms,bone=bone}
 for child,def in pairs(A.JOINTS) do
  local parent=A.PARENT[child] local side=A.SIDE[child]
  local qp,qc=qn[parent],qn[child]
  local cx,cy,cz,cw=qp[1],qp[2],qp[3],qp[4]
  local Qx,Qy,Qz,Qw=qmul(-cx,-cy,-cz,cw,qc[1],qc[2],qc[3],qc[4])
  local xx,xy,xz=qrot(qc[1],qc[2],qc[3],qc[4],1,0,0)
  local o=pn[child]
  local j={child=child,parent=parent,name=def.name,region=A.REGION[child],Qn={qnorm(Qx,Qy,Qz,Qw)},dofs={},byId={},c0=def.damping or 0}
  -- The parent's side: the parent body, with the chest for a clavicle (A.MOVES_WITH).
  local groupI j.group,groupI=parentSide(parent)
  local below={} for b in pairs(subtree(child)) do if b~=child then below[#below+1]=b end end
  -- A side's inertia about the axis (ax,ay,az) through the joint.
  local function sides(ax,ay,az,twist)
   local ic=twist and ownI[child]*.5 or ownI[child]+m[child]*offLine(c[child],o,ax,ay,az)
   for _,b in ipairs(below) do
    -- What hangs from the child: across the bone, at the joint it hangs from (the child's far end on its way);
    -- about the bone, where its centre is.
    local at
    if twist then at=c[b] else local k=b while A.PARENT[k]~=child do k=A.PARENT[k] end at=pn[k] end
    ic=ic+.25*m[b]*offLine(at,o,ax,ay,az)
   end
   local ip=groupI or (twist and ownI[parent]*.5 or ownI[parent]+m[parent]*offLine(c[parent],pn[parent],ax,ay,az))
   return ic,ip
  end
  for n,d in ipairs(def.dofs) do
   local e={id=d.id,kind=d.kind,lo=d.lo,hi=d.hi,mlo=d.mlo,mhi=d.mhi,blo=d.blo,bhi=d.bhi,kl=d.kl,kh=d.kh,c=d.c,index=n}
   local extra=palms[side]
   -- A hand whose finger bones sit on one point (or are missing) has no palm: no plan, said once by the caller.
   local function unknown(name) return nil,def.name..' '..d.id..': no '..tostring(name)..' direction (the hand\'s fingers give no palm)' end
   if d.kind=='swing' then
    local vx,vy,vz=directionVector(frame,d.dir,side,extra)
    if not vx then return unknown(d.dir) end
    local ax,ay,az,al=norm(cross(xx,xy,xz,vx,vy,vz))
    if al<1e-3 then return nil,def.name..' '..d.id..': the direction runs along the bone' end
    e.axis={qrot(-cx,-cy,-cz,cw,ax,ay,az)}
    e.ic,e.ip=sides(ax,ay,az,false)
   elseif d.kind=='cone' then
    -- A cone's direction changes with the pose: its inertias are taken about the axis of the joint's flexion (across
    -- the bone and the front), which a hip's swing is mostly made of.
    local vx,vy,vz=directionVector(frame,'F',side,extra)
    local ax,ay,az,al=norm(cross(xx,xy,xz,vx,vy,vz))
    if al<1e-3 then return nil,def.name..' '..d.id..': the front runs along the bone' end
    e.ic,e.ip=sides(ax,ay,az,false)
   else
    local fx,fy,fz=directionVector(frame,d.from,side,extra) local tx,ty,tz=directionVector(frame,d.to,side,extra)
    if not fx then return unknown(d.from) end
    if not tx then return unknown(d.to) end
    local kx,ky,kz=cross(xx,xy,xz,fx,fy,fz)
    local sgn=dot(kx,ky,kz,tx,ty,tz)
    if abs(sgn)<1e-3 then return nil,def.name..' '..d.id..': the twist directions are not across the bone' end
    e.sign=sgn>0 and 1 or -1
    e.ic,e.ip=sides(xx,xy,xz,true)
   end
   j.dofs[n]=e j.byId[d.id]=e
  end
  plan.joints[#plan.joints+1]=j
 end
 table.sort(plan.joints,function(a,b) return a.child<b.child end)
 plan.jointOf={} for _,j in ipairs(plan.joints) do plan.jointOf[j.child]=j end
 -- The coupled data's constants and elements (A.COUPLED), each degree of freedom found in the plan.
 plan.coupled={} plan.elements={}
 local function dofOf(child,id) local j=plan.jointOf[child] local e=j and j.byId[id or 'flex'] return j,e end
 for _,c in ipairs(A.COUPLED) do
  if c.const then
   local j,e=dofOf(c.child,c.dof) if e then plan.coupled[#plan.coupled+1]={joint=j,dof=e,const=c.const,name=c.name} end
  else
   local el={name=c.name,sign=c.sign,c0=c.c0,ends=c.ends,refs={}} local ok=true
   for _,r in ipairs(c.refs) do
    local j,e=dofOf(r[1],r[3]) if not e then ok=false break end
    local own=r[1]==c.own el.refs[#el.refs+1]={joint=j,index=e.index,c=r[2],own=own}
    if own then el.cOwn=r[2] end
   end
   if ok and el.cOwn and el.cOwn~=0 then plan.elements[#plan.elements+1]=el end
  end
 end
 -- High heels: a foot the bind pose holds plantarflexed (A.Heel) has its ankle's angles read from the anatomical
 -- neutral (the foot square to the shin), so its passive moments, Riener & Edrich's included, are the foot's own.
 local heel,why=A.Heel(rig,frame)
 plan.heel={[14]=heel,[17]=heel} plan.heelWhy=why
 for _,c in ipairs({14,17}) do
  local j=plan.jointOf[c] local e=j and j.byId.flex
  if e and heel>0 then e.offset=-heel end
 end
 -- Upper-arm elevation uses the chest as a reference, independently of how much each collarbone turns.
 -- Cache the rig directions here. The step only rotates them by the current body orientations.
 local chest=qn[2] local U=frame.U
 plan.up={qrot(-chest[1],-chest[2],-chest[3],chest[4],U[1],U[2],U[3])}
 plan.reach={}
 for _,i in ipairs({5,9}) do
  local a,b,r=p0[i],p0[i+1],q0[i]
  local x,y,z,len=norm(b[1]-a[1],b[2]-a[2],b[3]-a[3])
  if len>1e-3 and not A.CustomShoulder(rig.physicsOverrides,i) then
   plan.reach[i]={qrot(-r[1],-r[2],-r[3],r[4],x,y,z)}
  end
 end
 return plan
end

-- High heels (ADR 0297): how far the bind pose holds the feet plantarflexed, read from the foot's own shape. The ankle's
-- height above the ground and its distance to the foot's front tip come from the foot body's hull (the importer's
-- convex hull of the mesh the foot moves; the ground is the lowest point of both feet), not from the toe bone: MMD
-- models put that bone at the toe tip or at the ball of the foot, which alone moves the ankle-to-toe angle by 10 to 20
-- degrees. The toe bone is a check: one the importer placed behind the ankle, past the foot's tip, above it or beside
-- it means the leg's bones may not be what they say, and that foot is not read. A.FLAT_TIP_PITCH is a flat-footed
-- character's angle; the angle rises by about three quarters of the plantarflexion (A.HEEL_GAIN: the foot turns about
-- its ball and the toes stay flat). Readings within A.HEEL_MIN of flat count as flat; A.HEEL_MAX keeps the ankle's
-- neutral clear of its plantarflexion limit.
A.FLAT_TIP_PITCH,A.HEEL_GAIN,A.HEEL_MIN,A.HEEL_MAX=36,.75,3,35
local function rigBone(rig,name) local _,b=boneByName(rig,'ValveBiped.Bip01_'..name) return b and vec3(b.position) end
-- A foot body's hull in model space, or nil and why.
function A.FootHull(rig,side)
 for _,body in ipairs(rig.bodies or {}) do
  if body.name=='ValveBiped.Bip01_'..side..'_Foot' then
   local bone=rig.bones and rig.bones[(tonumber(body.bone) or -2)+1]
   if not (bone and bone.name==body.name) then local _,b=boneByName(rig,body.name) bone=b end
   local hull=body.hull
   if not (bone and type(bone.rotation)=='table' and type(hull)=='table' and #hull>=4) then return nil,'the foot has no hull' end
   if body.needsReview==true then return nil,'the foot\'s hull is marked for review' end
   if tonumber(body.coverage) and tonumber(body.coverage)<.3 then return nil,'the foot\'s hull covers too little of it' end
   local r=bone.rotation local qx,qy,qz,qw=qnorm(tonumber(r[1]) or 0,tonumber(r[2]) or 0,tonumber(r[3]) or 0,tonumber(r[4]) or 1)
   local o,pts=vec3(bone.position),{}
   for _,h in ipairs(hull) do
    local x,y,z=qrot(qx,qy,qz,qw,tonumber(h[1]) or 0,tonumber(h[2]) or 0,tonumber(h[3]) or 0)
    pts[#pts+1]={o[1]+x,o[2]+y,o[3]+z}
   end
   return pts
  end
 end
 return nil,'the foot has no body'
end
-- One foot's shape above the ground: the angle (degrees) from the ankle down to the foot's front tip, with the
-- ankle's height, the tip's distance (both against the shin's length) and how far back along the foot the ankle sits;
-- or nil and why the bones and the hull do not describe a foot.
function A.FootShape(rig,side,frame,ground,hull)
 local foot,calf,toe=rigBone(rig,side..'_Foot'),rigBone(rig,side..'_Calf'),rigBone(rig,side..'_Toe0')
 if not (foot and calf) then return nil,'no foot or calf bone' end
 local _,_,_,S=norm(foot[1]-calf[1],foot[2]-calf[2],foot[3]-calf[3])
 if S<1e-6 then return nil,'the calf and foot bones coincide' end
 local F,L,U=frame.F,frame.L,frame.U
 local a=dot(foot[1],foot[2],foot[3],U[1],U[2],U[3])-ground
 local af,front,back=dot(foot[1],foot[2],foot[3],F[1],F[2],F[3]),-math.huge,math.huge
 for _,p in ipairs(hull) do local f=dot(p[1],p[2],p[3],F[1],F[2],F[3]) if f>front then front=f end if f<back then back=f end end
 local tip,behind=front-af,af-back
 if a<.08*S or a>.7*S then return nil,'the foot bone is not at an ankle\'s height' end
 if tip<.15*S or tip>.9*S then return nil,'the foot does not reach ahead of the ankle as a foot does' end
 local along=behind/(tip+behind)
 if along<.05 or along>.6 then return nil,'the foot bone is not over the back of the foot' end
 if toe then
  local dx,dy,dz=toe[1]-foot[1],toe[2]-foot[2],toe[3]-foot[3]
  local ahead,height,aside=dot(dx,dy,dz,F[1],F[2],F[3]),dot(toe[1],toe[2],toe[3],U[1],U[2],U[3])-ground,math.abs(dot(dx,dy,dz,L[1],L[2],L[3]))
  if ahead<.1*S or ahead>tip+.15*S or height>.35*S or aside>.3*S then return nil,'the toe bone is not on the foot' end
 end
 return {pitch=math.atan2(a,tip)*DEG,ankle=a/S,tip=tip/S,along=along}
end
-- The bind pose's plantarflexion (degrees), the same for both feet: the smaller reading where both feet are read, the
-- one foot's where only one is (a character stands on both shoes); 0 and why when neither foot is read, and 0 within
-- A.HEEL_MIN of flat.
function A.Heel(rig,frame)
 if not frame then return 0,'the rig has no frame' end
 local hulls,why={},nil
 for _,s in ipairs({'L','R'}) do local h,w=A.FootHull(rig,s) hulls[s]=h why=why or w end
 local U,ground=frame.U,math.huge
 for _,h in pairs(hulls) do for _,p in ipairs(h) do local z=dot(p[1],p[2],p[3],U[1],U[2],U[3]) if z<ground then ground=z end end end
 if ground==math.huge then return 0,why end
 local pitch
 for _,s in ipairs({'L','R'}) do
  if hulls[s] then
   local m,w=A.FootShape(rig,s,frame,ground,hulls[s])
   if m then pitch=math.min(pitch or m.pitch,m.pitch) else why=why or w end
  end
 end
 if not pitch then return 0,why end
 local h=(pitch-A.FLAT_TIP_PITCH)/A.HEEL_GAIN
 if h<A.HEEL_MIN then return 0 end
 return math.min(h,A.HEEL_MAX)
end

local function capped(x) if x>A.MAX_EXPONENT then return A.MAX_EXPONENT end return x end
-- Limpness r (0-1) lets go of the pull a joint has inside its normal range and keeps the pull at and beyond its
-- ends. An exponential term v whose value at the end of the range is `ends` becomes v (1 - r + r min(1, v / ends)):
-- whole once v reaches its end value, down to v (1 - r) where it is small. Returns the factor on v and on its slope.
local function relaxed(v,ends,r)
 if r<=0 or not ends or ends<=0 then return 1,1 end
 local u=v/ends
 if u>=1 then return 1,1 end
 return 1-r+r*u,1-r+2*r*u
end
A.Relaxed=relaxed
-- The one-joint passive moment of a degree of freedom at angle t (degrees) and its slope (N m per degree): the two
-- exponential ends, and where measured a linear stiffness about the middle (kl below c, kh above, N m per degree).
-- r is the limpness (0 or nil: as measured): an end term is whole from its end of the range on (where it is mlo or
-- mhi) and the central stiffness, a pull inside the range, is scaled by 1 - r.
function A.Moment(e,t,r)
 r=r or 0
 local m,k=0,0
 if e.mlo and e.mlo>0 then local v=e.mlo*exp(capped(e.blo*(e.lo-t))) local f,g=relaxed(v,e.mlo,r) m=m+v*f k=k-e.blo*v*g end
 if e.mhi and e.mhi>0 then local v=e.mhi*exp(capped(e.bhi*(t-e.hi))) local f,g=relaxed(v,e.mhi,r) m=m-v*f k=k-e.bhi*v*g end
 if e.kl or e.kh then local c=e.c or 0 local s=((t<c and e.kl or e.kh) or 0)*(1-r) m=m-s*(t-c) k=k-s end
 return m,k
end

-- One joint's angles (degrees) for its parent's orientation a={x,y,z,w} and its child's (bx,by,bz,bw), world: into
-- out[n], which it returns.
local function jointAngles(j,a,bx,by,bz,bw,out)
 local Qx,Qy,Qz,Qw=qmul(-a[1],-a[2],-a[3],a[4],bx,by,bz,bw)
 local n=j.Qn local Dx,Dy,Dz,Dw=qmul(-n[1],-n[2],-n[3],n[4],Qx,Qy,Qz,Qw)
 local tw,sx,sy,sz=A.SwingTwist(Dx,Dy,Dz,Dw)
 -- The swing in the parent's frame, where the neutral axes are kept.
 local px,py,pz=qrot(n[1],n[2],n[3],n[4],sx,sy,sz)
 for k,e in ipairs(j.dofs) do
  if e.kind=='swing' then local x=e.axis out[k]=dot(px,py,pz,x[1],x[2],x[3])*DEG+(e.offset or 0)
  elseif e.kind=='cone' then out[k]=sqrt(px*px+py*py+pz*pz)*DEG
  else out[k]=tw*e.sign*DEG end
 end
 return out
end
-- Every joint's angles (degrees) for body orientations q[i]={x,y,z,w} (world): fills j.angle[n] and returns plan.
function A.Angles(plan,q)
 for _,j in ipairs(plan.joints) do
  local b=q[j.child] j.angle=jointAngles(j,q[j.parent],b[1],b[2],b[3],b[4],j.angle or {})
 end
 return plan
end
-- How each of a joint's angles changes with a small turn of its child (ADR 0304): j.grad[n]={x,y,z}, radians per
-- radian of a turn about the world's x, y and z, by central differences of A.GRAD_STEP radians. A moment on an angle is
-- pushed along it and the step reads the angle's own rate from it, so the moments are the gradient of the joints'
-- potentials however the angles are measured: along the degree of freedom's fixed axis instead, they did up to 14 J
-- of work round one circle of a thigh held near the end of its rotation (the harness's loop test). Returns j.grad.
A.GRAD_STEP=1e-3
local turns={}
for axis=1,3 do
 for s=1,2 do
  local h=(s==1 and 1 or -1)*A.GRAD_STEP*.5
  local t={0,0,0,math.cos(h)} t[axis]=math.sin(h) turns[#turns+1]=t
 end
end
local plusAngles,minusAngles={},{}
function A.JointGradients(j,a,b)
 local g=j.grad
 if not g then g={} for k=1,#j.dofs do g[k]={0,0,0} end j.grad=g end
 for axis=1,3 do
  local p,m=turns[2*axis-1],turns[2*axis]
  local x,y,z,w=qmul(p[1],p[2],p[3],p[4],b[1],b[2],b[3],b[4]) jointAngles(j,a,x,y,z,w,plusAngles)
  x,y,z,w=qmul(m[1],m[2],m[3],m[4],b[1],b[2],b[3],b[4]) jointAngles(j,a,x,y,z,w,minusAngles)
  for k=1,#j.dofs do
   local d=plusAngles[k]-minusAngles[k]
   if d>180 then d=d-360 elseif d<-180 then d=d+360 end
   g[k][axis]=d*RAD/(2*A.GRAD_STEP)
  end
 end
 return g
end

-- Moments (N m, unscaled) and slopes (N m per degree) of every degree of freedom at the angles A.Angles left. opts
-- (nil: as measured): limpness (0-1, see relaxed above; a coupled element is whole from its end value on, a constant
-- is scaled by 1 - limpness) and coupling (0-1: how much a two-joint element follows the neighbouring joints'
-- angles and pushes them; 0 reads them as neutral and leaves them alone).
-- A coupled element (ADR 0304) is one elastic tissue: exp(x), x = c0 + the sum of c * angle over the joints it crosses.
-- On its own joint it pushes with sign * exp(x), the published term; on another joint j with
-- (sign / c_own) * c_j * (exp(x) - exp(x0)), x0 being x with its own joint's angle at 0. Both are the gradient of one
-- potential, -(sign / c_own) * (E(x) - E(x0)) with E' = exp (with limpness, the relaxed exp), so the element cannot do
-- work around a closed loop of the joints; and with its own joint at 0 it adds nothing to the others, so each joint's
-- moment with its neighbours at neutral is the published one.
function A.Moments(plan,opts)
 local r=opts and opts.limpness or 0
 local coupling=opts and opts.coupling or 1
 for _,j in ipairs(plan.joints) do
  j.moment=j.moment or {} j.slope=j.slope or {}
  for k,e in ipairs(j.dofs) do j.moment[k],j.slope[k]=A.Moment(e,j.angle[k],r) end
 end
 for _,c in ipairs(plan.coupled) do local i=c.dof.index c.joint.moment[i]=c.joint.moment[i]+c.const*(1-r) end
 local cap=A.MAX_COUPLED_EXPONENT
 for _,el in ipairs(plan.elements) do
  local x,x0=el.c0,el.c0
  for _,ref in ipairs(el.refs) do
   local a=ref.joint.angle[ref.index]
   if ref.own then x=x+ref.c*a else local d=ref.c*coupling*a x,x0=x+d,x0+d end
  end
  if x>cap then x=cap end if x0>cap then x0=cap end
  local v,v0=exp(x),exp(x0) local f,g=relaxed(v,el.ends,r) local f0,g0=relaxed(v0,el.ends,r)
  local amp=el.sign/el.cOwn
  for _,ref in ipairs(el.refs) do
   local j,i=ref.joint,ref.index
   if ref.own then
    j.moment[i]=j.moment[i]+el.sign*v*f j.slope[i]=j.slope[i]+el.sign*ref.c*v*g
   elseif coupling~=0 then
    local c=ref.c*coupling
    j.moment[i]=j.moment[i]+amp*c*(v*f-v0*f0) j.slope[i]=j.slope[i]+amp*c*c*(v*g-v0*g0)
   end
  end
 end
 return plan
end

-- A spring between the upper arm and the chest. The ordinary shoulder moments use the clavicle as parent.
-- A raised clavicle, flexion and abduction together can leave the elbow beside the ear even when all three
-- joints are in range. Read the true swing from hanging, using the shoulder-to-elbow direction and chest up.
-- This works on earlier cached carriers too. Below the onset the spring adds no torque or damping.
A.ARM_ONSET,A.ARM_RETURN=95,2.5
local raised=-cos(A.ARM_ONSET*RAD)
local function lowerArm(plan,i,ux,uy,uz,q,w,frozen,dt,tone,damping,out)
 local along=plan.reach[i]
 if not along or frozen and frozen[i] then return end
 local b=q[i]
 local x,y,z=qrot(b[1],b[2],b[3],b[4],along[1],along[2],along[3])
 local high=dot(x,y,z,ux,uy,uz)
 if high<=raised then return end
 -- The gradient of decreasing elevation. Exactly overhead the axis is ambiguous. Fold out to that arm's side.
 local ax,ay,az,length=norm(cross(ux,uy,uz,x,y,z))
 if length<1e-5 then
  local c,r=q[2],plan.qn[2] local side=A.SIDE[i] local F=plan.frame.F
  local cx,cy,cz,cw=qmul(c[1],c[2],c[3],c[4],-r[1],-r[2],-r[3],r[4])
  ax,ay,az=qrot(cx,cy,cz,cw,-side*F[1],-side*F[2],-side*F[3])
 end
 -- Smooth at the onset, 9 Nm ten degrees beyond it, saturating at 90 Nm. Use the same implicit step and
 -- speed cap as the joints. Apply a pure internal couple. This never sets a position or wakes a sleeping body.
 local excess=90+atan2(high,length)*DEG-A.ARM_ONSET
 local u=excess*excess local den=900+u
 local moment=90*u/den*tone local slope=162000*excess/(den*den)*tone*DEG
 local fixed=frozen and frozen[2]
 local ic=plan.own[i] local ip=plan.own[2] local inertia=fixed and ic or ic*ip/(ic+ip)
 local wa,wb=w[2],w[i]
 local speed=dot(wb[1]-wa[1],wb[2]-wa[2],wb[3]-wa[3],ax,ay,az)
 -- As the moment saturates its slope falls, so critical damping alone can throw a raised arm past the ribs.
 -- Keep resistance proportional to the load too, with a return speed in radians per second.
 local returnDrag=moment/A.ARM_RETURN
 local drag=sqrt(4*A.DAMPING_RATIO*A.DAMPING_RATIO*slope*inertia+returnDrag*returnDrag)*damping
 local after=(speed+dt*moment/inertia)/(1+dt*(drag+dt*slope)/inertia)
 local change=min(max(after-speed,-A.MAX_SPEED_CHANGE),A.MAX_SPEED_CHANGE)
 local impulse=inertia*change*A.RELAX
 local o=out[i] o[1],o[2],o[3]=o[1]+ax*impulse,o[2]+ay*impulse,o[3]+az*impulse
 if not fixed then
  local p=out[2] p[1],p[2],p[3]=p[1]-ax*impulse,p[2]-ay*impulse,p[3]-az*impulse
  -- The other arm reads the speed that this one leaves in the chest.
  local d=impulse/ip wa[1],wa[2],wa[3]=wa[1]-ax*d,wa[2]-ay*d,wa[3]-az*d
 end
end

-- One tick's angular impulses (N m s, world) on the bodies. q[i]={x,y,z,w} world orientations, w[i]={x,y,z} world
-- angular velocities (rad/s), frozen[i] true for a body that does not move, dt seconds, scale the moment scale
-- (size, mass and gravity). out[i]={x,y,z} receives the sums. opts (nil: as measured): limpness and coupling (see
-- A.Moments), stiffness (all moments and slopes), legs, arms and trunk (on top of it, per body part) and damping
-- (the joints' damping), factors with 1 as measured. Returns out, plan.
-- The joints are applied in turn (ADR 0304): each degree of freedom reads its rate from the angular velocities the
-- ones before it this tick left (a working copy, each body turned by its impulse about its own centre, as a pure
-- angular impulse first turns it), so the bodies several joints share are not corrected once by each of them. Applied all at once from the tick's velocities, the hips' and
-- the lumbar spine's corrections landed on the light pelvis together, more than twice what it needed, and it shook at
-- the speed cap (hundreds of degrees a second) and slid the ragdoll over the floor.
local working={} for i=0,17 do working[i]={0,0,0} end
-- muscles (nil: none): what a character that is awake wants of her joints (life_body.lua), added to the passive moments.
function A.Step(plan,q,w,frozen,dt,scale,out,opts,muscles)
 A.Angles(plan,q) A.Moments(plan,opts)
 if muscles then mmdhl.life.body.Moments(plan,muscles) end
 local stiffness=opts and opts.stiffness or 1
 local dampingScale=opts and opts.damping or 1
 out=out or {} for i=0,17 do local o=out[i] if o then o[1],o[2],o[3]=0,0,0 else out[i]={0,0,0} end end
 for i=0,17 do local v,s=working[i],w[i] v[1],v[2],v[3]=s[1],s[2],s[3] end
 w=working
 local zeta,relax,cap=A.DAMPING_RATIO,A.RELAX,A.MAX_SPEED_CHANGE
 for _,j in ipairs(plan.joints) do
  local cf=frozen and frozen[j.child]
  -- The parent's side that can move, and its share of the side's inertia.
  local group=j.group
  local all,free=0,0
  for _,s in ipairs(group) do all=all+s.share if not (frozen and frozen[s.body]) then free=free+s.share end end
  local pf=free<=0
  local tone=stiffness*(opts and opts[j.region] or 1)
  if not (pf and cf) then
   local a,b=q[j.parent],q[j.child] local wa,wb=w[j.parent],w[j.child]
   local grad=A.JointGradients(j,a,b)
   for k,e in ipairs(j.dofs) do
    -- Along the angle's gradient (ADR 0304): its rate is the gradient's dot with the relative spin, and an impulse J
    -- along it changes that rate by J |g|^2 / (the side's inertia).
    local gk=grad[k] local ax,ay,az=gk[1],gk[2],gk[3] local gg=ax*ax+ay*ay+az*az
    local ip=e.ip*free/all
    local inertia
    if pf then inertia=e.ic elseif cf then inertia=ip else inertia=1/(1/e.ic+1/ip) end
    if gg>1e-4 then inertia=inertia/gg else inertia=0 end
    if inertia>1e-6 then
     local m=j.moment[k]*scale*tone local stiff=-j.slope[k]*scale*tone*DEG
     if stiff<0 then stiff=0 end
     local damping=(j.c0*scale+2*zeta*sqrt(stiff*inertia))*dampingScale
     local speed=dot(wb[1]-wa[1],wb[2]-wa[2],wb[3]-wa[3],ax,ay,az)
     local after=(speed+dt*m/inertia)/(1+dt*(damping+dt*stiff)/inertia)
     local change=after-speed
     if change>cap then change=cap elseif change<-cap then change=-cap end
     local impulse=inertia*change*relax
     if not cf then
      local o=out[j.child] o[1],o[2],o[3]=o[1]+ax*impulse,o[2]+ay*impulse,o[3]+az*impulse
      local d=impulse/plan.own[j.child] wb[1],wb[2],wb[3]=wb[1]+ax*d,wb[2]+ay*d,wb[3]+az*d
     end
     if not pf then
      for _,s in ipairs(group) do
       if not (frozen and frozen[s.body]) then
        local part=impulse*s.share/free local o=out[s.body] o[1],o[2],o[3]=o[1]-ax*part,o[2]-ay*part,o[3]-az*part
        local d=part/plan.own[s.body] local v=w[s.body] v[1],v[2],v[3]=v[1]-ax*d,v[2]-ay*d,v[3]-az*d
       end
      end
     end
    end
   end
  end
 end
 local tone=scale*stiffness*(opts and opts.arms or 1)
 if tone>0 then
  local c,u=q[2],plan.up
  local ux,uy,uz=qrot(c[1],c[2],c[3],c[4],u[1],u[2],u[3])
  lowerArm(plan,5,ux,uy,uz,q,w,frozen,dt,tone,dampingScale,out)
  lowerArm(plan,9,ux,uy,uz,q,w,frozen,dt,tone,dampingScale,out)
 end
 -- No body is spun faster than A.MAX_BODY_SPIN rad/s by one tick's impulses (about its own centre): every impulse of
 -- the tick is scaled by the same factor, so each joint's pair still adds up to nothing (ADR 0304; scaling one body's
 -- sum alone gave the ragdoll a turn of its own).
 local spin=A.MAX_BODY_SPIN plan.capped=0 local factor=1
 for i=0,17 do
  local o=out[i] local l=sqrt(o[1]*o[1]+o[2]*o[2]+o[3]*o[3]) local limit=plan.own[i]*spin
  if l>limit then plan.capped=plan.capped+1 if limit/l<factor then factor=limit/l end end
 end
 if factor<1 then for i=0,17 do local o=out[i] o[1],o[2],o[3]=o[1]*factor,o[2]*factor,o[3]*factor end end
 return out,plan
end

-- One degree of freedom's angle (degrees) between a parent and a child orientation (world quaternions {x,y,z,w}).
function A.JointAngle(plan,child,a,b,id)
 local j=plan.jointOf[child] local e=j and j.byId[id] if not e then return nil end
 local Qx,Qy,Qz,Qw=qmul(-a[1],-a[2],-a[3],a[4],b[1],b[2],b[3],b[4])
 local n=j.Qn local tw,sx,sy,sz=A.SwingTwist(qmul(-n[1],-n[2],-n[3],n[4],Qx,Qy,Qz,Qw))
 if e.kind=='twist' then return tw*e.sign*DEG end
 local px,py,pz=qrot(n[1],n[2],n[3],n[4],sx,sy,sz)
 if e.kind=='cone' then return sqrt(px*px+py*py+pz*pz)*DEG end
 local x=e.axis
 return dot(px,py,pz,x[1],x[2],x[3])*DEG
end

-- Fingers. Each finger is three bones (thumb 0: Finger0, 01, 02, its metacarpal, proximal and distal phalanx;
-- index 1 .. little 4: FingerN, N1, N2, the three phalanges), each turned about its own flexion axis by one angle, as
-- the engine's bone manipulation turns a bone in its own frame. A joint's anatomical flexion is its bind flexion plus
-- that angle. FINGER_DATA, per finger (thumb first) and joint (the thumb's CMC, MCP, IP; a finger's MCP, PIP, DIP):
-- rest, the relaxed flexion with the wrist and forearm neutral; tenodesis, degrees of flexion per degree of wrist
-- extension; supination, per degree of forearm supination; stiffness N m/rad about the resting angle; mass kg of the
-- segment the joint turns; lo and hi, the anatomical limits (degrees).
A.FINGER_DATA={}
A.FINGER_DAMPING_RATIO=.7
A.DISTAL_SHARE={.8,.75,.75,.75,.75} -- the last phalanx's length per the one before (no bone marks its tip)
-- Where a segment goes as its joint flexes, in the hand's own frame (A.Palm): {towards the palm, towards the thumb's
-- side, along the hand}. The fingers close on the palm. The thumb's base comes before the palm and across it; its two
-- other joints bend across the hand, towards the index finger, for that is where its pad faces: of 881 thumbs of
-- imported characters whose last phalanx is clearly wider than thick, half faced within 9 degrees of this and nineteen
-- of twenty within 27 (they were bent 38 degrees beside it, towards the palm). Every layer that moves fingers takes its
-- axes from here (A.SetupHand) or has the same numbers (the natives: life_anatomy.cpp, hands/hand_model.cpp).
A.FINGER_TOWARDS={1,0,0}
A.THUMB_TOWARDS={{.6,-.8,0},{.05,-.98,.18},{.05,-.98,.18}}

local function fingerBones(side,f)
 local s=side>0 and 'L_' or 'R_' local base='ValveBiped.Bip01_'..s..'Finger'..f
 return {base,base..'1',base..'2'}
end
A.FingerBones=fingerBones

-- A hand's finger chains from the rig: for each bone its bind transform relative to its parent bone (hand for the
-- first), its flexion axis in its own frame, its bind flexion, its segment (reach, m, in its own frame), length (m) and
-- mass (kg). nil when a bone is missing.
function A.SetupHand(rig,side,stature)
 local s=side>0 and 'L_' or 'R_'
 local hk,hand=boneByName(rig,'ValveBiped.Bip01_'..s..'Hand') if not hand then return nil,'no hand' end
 local palmN,radial,along=A.Palm(rig,side) if not palmN then return nil,'no palm' end
 local size=(stature or 1.75)/1.75
 local function bind(b) local r=b.rotation return {qnorm(tonumber(r[1]) or 0,tonumber(r[2]) or 0,tonumber(r[3]) or 0,tonumber(r[4]) or 1)},vec3(b.position) end
 local hq,hp=bind(hand)
 local out={side=side,handBone=hand.name,fingers={}}
 for f=0,4 do
  local names=fingerBones(side,f) local chain={} local ok=true
  local qs,ps={},{}
  for k=1,3 do local _,b=boneByName(rig,names[k]) if not b then ok=false break end qs[k],ps[k]=bind(b) end
  if ok then
   -- Where each segment points at bind, and how long it is. The last one runs on from the one before it: no bone marks
   -- its tip, and its own bone's axes say nothing of it, for the importer keeps the reference skeleton's there. (Read as
   -- the phalanx, they turned a relaxed thumb's tip back in every character, half of them by more than 26 degrees, and
   -- held the fingers' end joints 20 to 40 too straight.)
   local dir,len={},{}
   for k=1,3 do
    local x,y,z,l
    if k<3 then x,y,z,l=norm(ps[k+1][1]-ps[k][1],ps[k+1][2]-ps[k][2],ps[k+1][3]-ps[k][3])
    else x,y,z,l=dir[2][1],dir[2][2],dir[2][3],len[2]*A.DISTAL_SHARE[f+1] end
    if l<1e-6 then ok=false break end
    dir[k]={x,y,z} len[k]=l
   end
   if ok then
    local prev={norm(ps[1][1]-hp[1],ps[1][2]-hp[2],ps[1][3]-hp[3])}
    local data=A.FINGER_DATA[f+1] or {}
    for k=1,3 do
     local d=dir[k]
     -- Flexion moves the segment there (A.FINGER_TOWARDS, A.THUMB_TOWARDS).
     local t=f==0 and A.THUMB_TOWARDS[k] or A.FINGER_TOWARDS
     local tx,ty,tz=palmN[1]*t[1]+radial[1]*t[2]+along[1]*t[3],palmN[2]*t[1]+radial[2]*t[2]+along[2]*t[3],palmN[3]*t[1]+radial[3]*t[2]+along[3]*t[3]
     local ax,ay,az,al=norm(cross(d[1],d[2],d[3],tx,ty,tz))
     if al<1e-3 then ax,ay,az=norm(cross(d[1],d[2],d[3],radial[1],radial[2],radial[3])) end
     local q=qs[k] local lx,ly,lz=qrot(-q[1],-q[2],-q[3],q[4],ax,ay,az)
     local ex,ey,ez=qrot(-q[1],-q[2],-q[3],q[4],d[1],d[2],d[3])
     -- How far the joint is bent at bind. The thumb's base counts from the bind pose: from the wrist's joint to the
     -- thumb's first is no bone, and where it points says nothing of how the thumb stands (read as one, it turned some
     -- thumbs' bases 83 degrees back). And a thumb modelled more bent than a relaxed one stays as it is.
     local bindFlex=0
     if k==2 or f>0 and k==1 then
      local cx,cy,cz=cross(prev[1],prev[2],prev[3],d[1],d[2],d[3])
      bindFlex=atan2(dot(cx,cy,cz,ax,ay,az),dot(prev[1],prev[2],prev[3],d[1],d[2],d[3]))*DEG
      if f==0 then bindFlex=min(bindFlex,data.rest and data.rest[k] or bindFlex) end
     end
     -- The bind transform relative to the parent bone (the hand for the first segment).
     local pq,pp=k==1 and hq or qs[k-1],k==1 and hp or ps[k-1]
     local rx,ry,rz,rw=qmul(-pq[1],-pq[2],-pq[3],pq[4],q[1],q[2],q[3],q[4])
     local ox,oy,oz=qrot(-pq[1],-pq[2],-pq[3],pq[4],ps[k][1]-pp[1],ps[k][2]-pp[2],ps[k][3]-pp[3])
     local lm=len[k]*IN
     local function value(field,default) local t=data[field] return t and t[k] or default end
     chain[k]={bone=names[k],axis={lx,ly,lz},bindFlex=bindFlex,length=lm,reach={ex*lm,ey*lm,ez*lm},mass=value('mass',.01)*size^3,
      rel={rx,ry,rz,rw},offset={ox*IN,oy*IN,oz*IN},
      rest=value('rest',0),base=data.base and data.base[k],tenodesis=value('tenodesis',0),supination=value('supination',0),
      stiffness=value('stiffness',.03),lo=value('lo',-20),hi=value('hi',90)}
     prev=d
    end
    out.fingers[#out.fingers+1]={index=f,chain=chain}
   end
  end
 end
 if #out.fingers==0 then return nil,'no fingers' end
 return out
end

-- Forward kinematics of a finger from the hand bone's world transform (position in metres, quaternion) and its
-- angles: fills seg[k] = {px,py,pz (joint), qx,qy,qz,qw (bone), ex,ey,ez (segment end)} in world metres.
function A.FingerPose(finger,hp,hq,theta,seg)
 seg=seg or {}
 local px,py,pz=hp[1],hp[2],hp[3] local qx,qy,qz,qw=hq[1],hq[2],hq[3],hq[4]
 for k,c in ipairs(finger.chain) do
  local o=c.offset local x,y,z=qrot(qx,qy,qz,qw,o[1],o[2],o[3])
  px,py,pz=px+x,py+y,pz+z
  local r=c.rel qx,qy,qz,qw=qmul(qx,qy,qz,qw,r[1],r[2],r[3],r[4])
  local a=c.axis local mx,my,mz,mw=qaxis(a[1],a[2],a[3],(theta[k] or 0)*RAD)
  qx,qy,qz,qw=qmul(qx,qy,qz,qw,mx,my,mz,mw)
  local e=c.reach local dx,dy,dz=qrot(qx,qy,qz,qw,e[1],e[2],e[3])
  local s=seg[k] or {} seg[k]=s
  s[1],s[2],s[3],s[4],s[5],s[6],s[7],s[8],s[9],s[10]=px,py,pz,qx,qy,qz,qw,px+dx,py+dy,pz+dz
 end
 return seg
end

-- The resting angle (manipulation degrees) of each joint for a wrist extension and a forearm supination (degrees;
-- wrist flexion and pronation are negative). curl (nil: 1) scales the anatomical flexion (the finger curl setting).
function A.FingerTargets(finger,extension,supination,out,curl)
 out=out or {}
 for k,c in ipairs(finger.chain) do
  local t=(c.rest+c.tenodesis*extension+c.supination*(supination or 0))*(curl or 1)
  if t<c.lo then t=c.lo elseif t>c.hi then t=c.hi end
  out[k]=t-c.bindFlex
 end
 return out
end

-- One step of a finger: angles theta (manipulation degrees) and speeds omega (degrees/s), gravity and the hand's
-- acceleration together as gx,gy,gz (m/s2, world: what pulls the finger), targets from FingerTargets, stiffness
-- scale k, dt seconds. Semi-implicit per joint, distal joints last, then the anatomical limits.
function A.FingerStep(finger,hp,hq,theta,omega,targets,gx,gy,gz,k,dt,seg)
 seg=A.FingerPose(finger,hp,hq,theta,seg)
 local n=#finger.chain
 for i=1,n do
  local c=finger.chain[i] local s=seg[i]
  local ax,ay,az=qrot(s[4],s[5],s[6],s[7],c.axis[1],c.axis[2],c.axis[3])
  -- Gravity's moment about this joint from it and every segment beyond it, and their inertia about it.
  local tg,inertia=0,0
  for j=i,n do
   local t=seg[j] local m=finger.chain[j].mass
   local cx,cy,cz=(t[1]+t[8])*.5-s[1],(t[2]+t[9])*.5-s[2],(t[3]+t[10])*.5-s[3]
   local mx,my,mz=cross(cx,cy,cz,gx*m,gy*m,gz*m)
   tg=tg+dot(mx,my,mz,ax,ay,az)
   inertia=inertia+m*(cx*cx+cy*cy+cz*cz)+m*finger.chain[j].length^2/12
  end
  inertia=max(inertia,1e-8)
  local stiffness=c.stiffness*k local damping=2*A.FINGER_DAMPING_RATIO*sqrt(stiffness*inertia)
  -- Implicit in the spring and damper, explicit in gravity (radians inside).
  local th,om=(theta[i] or 0)*RAD,(omega[i] or 0)*RAD
  local spring=-stiffness*(th-(targets[i] or 0)*RAD)
  local after=(om+dt*(spring+tg)/inertia)/(1+dt*(damping+dt*stiffness)/inertia)
  local angle=(th+dt*after)*DEG
  local lo,hi=c.lo-c.bindFlex,c.hi-c.bindFlex
  if angle<lo then angle=lo if after<0 then after=0 end elseif angle>hi then angle=hi if after>0 then after=0 end end
  theta[i]=angle omega[i]=after*DEG
 end
 return theta,omega
end

-- How far (degrees) to turn joint i of a finger so that its segment, which a trace found entering a surface at
-- fraction t with normal n, lies on it instead: positive flexes. Gives way in the direction the surface pushes.
function A.ContactCorrection(seg,finger,i,t,nx,ny,nz)
 local s=seg[i] local c=finger.chain[i]
 local ax,ay,az=qrot(s[4],s[5],s[6],s[7],c.axis[1],c.axis[2],c.axis[3])
 local dx,dy,dz=s[8]-s[1],s[9]-s[2],s[10]-s[3]
 -- Where flexing moves the segment's end, and how deep the end is past the surface.
 local vx,vy,vz=cross(ax,ay,az,dx,dy,dz)
 local push=dot(vx,vy,vz,nx,ny,nz)
 local depth=(1-t)*-dot(dx,dy,dz,nx,ny,nz)
 if depth<=0 then return 0 end
 local l=sqrt(vx*vx+vy*vy+vz*vz) if l<1e-9 then return 0 end
 local along=push/l
 if abs(along)<.05 then along=along<0 and -.05 or .05 end
 local turn=depth/(l*abs(along))*DEG
 if turn>45 then turn=45 end
 return along>0 and turn or -turn
end

-- The data ---------------------------------------------------------------------------------------------------------
-- Every value's source, and which are estimates: docs/RESEARCH.md "Realistic ragdoll joints (ADR 0295)". Moments are
-- N m for a 70 kg, 1.75 m adult; angles degrees from the neutral pose (anatomical position, arms at the sides).
A.JOINTS={
 -- Spine and neck: ranges of 38 CFR 4.71a and the AAOS shared between the carrier's two spine joints, lumbar flexion
 -- ending near the flexion-relaxation angle (Toosizadeh 2012), the neck's tolerated passive moment (McGill 1994);
 -- the end moments and rates are estimates.
 [1]={name='lumbar',damping=1,dofs={swing('flex','F',-15,30,25,40,.06),swing('side','L',-20,20,20,20,.07),twist('turn','F','L',-8,8,15,15,.1)}},
 [2]={name='thoracic',damping=1,dofs={swing('flex','F',-10,25,25,35,.06),swing('side','L',-15,15,20,20,.07),twist('turn','F','L',-30,30,15,15,.08)}},
 [3]={name='neck',damping=.15,dofs={swing('flex','F',-45,45,10,10,.08),swing('side','L',-40,40,8,8,.08),twist('turn','F','L',-70,70,5,5,.08)}},
 -- Shoulder: AAOS ranges; no in-vivo passive model exists (estimates).
 [5]={name='shoulder',damping=.2,dofs={swing('flex','F',-55,165,10,10,.06),swing('abd','LAT',-35,165,10,10,.06),twist('rot','F','LAT',-65,85,5,5,.06)}},
 [9]={name='shoulder',damping=.2,dofs={swing('flex','F',-55,165,10,10,.06),swing('abd','LAT',-35,165,10,10,.06),twist('rot','F','LAT',-65,85,5,5,.06)}},
 -- Elbow: Engin & Chen 1987 (2.846 N m at full extension rising 0.152 per degree, 1 N m at 132.85 degrees of
 -- flexion rising 0.1647 per degree); forearm rotation: AAOS range, central stiffness Formica 2012.
 -- To the side an elbow does not bend: its ligaments hold it (an estimate, stiff past 10 degrees). The game's joint has to turn
 -- 85 to 90 degrees about the forearm, and folds sideways with that: in films of 2026-12-24 every third elbow of a ragdoll was
 -- more than 25 degrees off its hinge, a lifted arm's by 110 (ADR 0532).
 [6]={name='elbow',damping=.1,dofs={swing('flex','F',0,132.85,2.846,1,.152,.1647),twist('sup','PALM','F',-75,80,1.5,1.5,.07),swing('side','LAT',-10,10,8,8,.09)}},
 [10]={name='elbow',damping=.1,dofs={swing('flex','F',0,132.85,2.846,1,.152,.1647),twist('sup','PALM','F',-75,80,1.5,1.5,.07),swing('side','LAT',-10,10,8,8,.09)}},
 -- Wrist: AAOS range, central stiffness Formica 2012 (N m/rad: towards flexion 0.554, extension 1.021, radial 1.710,
 -- ulnar 1.245). No axial turn of its own, so none is modelled: its build's hard limit (25 degrees each way) is all
 -- there is. Until ADR 0301 a soft end at 10 degrees each way held it; a hand lying on the floor sat past it, and the
 -- step pushed it back every tick against the floor's hold, which kept a weighed ragdoll's hands shaking (PoC run 28:
 -- 1,189 of a drop's 1,345 large pushes on the light joints).
 [7]={name='wrist',damping=.02,dofs={swing('flex','PALM',-65,75,3,3,.08),swing('dev','RAD',-30,20,3,3,.12)}},
 [11]={name='wrist',damping=.02,dofs={swing('flex','PALM',-65,75,3,3,.08),swing('dev','RAD',-30,20,3,3,.12)}},
 -- Hip: flexion is Riener & Edrich's (A.COUPLED); adduction resisted by 1.276 exp(-0.137 abduction) N m
 -- (Mirshams Shahshahani & Ashton-Miller 2020); abduction end estimated from the AAOS range; rotation's slack region
 -- and 0.8 N m per degree beyond it (van Arkel 2015).
 -- The swing's end (ADR 0369): the thigh folded past 85 degrees from hanging, by flexion, abduction or both, is pushed
 -- back, 12 N m there rising 7 % a degree (34 N m at 100, 69 at 110, 139 at 120). Riener & Edrich's equations hold
 -- a hip with the knee bent with next to nothing (0.3 N m at 90 with the knee at 90, 11.3 at 120; their terms are the
 -- hamstrings', which a bent knee slackens), and the hard ranges let the hip flex to 130 (ADR 0299), the end of
 -- the normal range with the knee bent measured under an examiner's push (AAOS 120, CDC 130-134). A ragdoll on its
 -- back whose thigh went past vertical was held there by the thigh's own weight, on the hard stop, sometimes against
 -- the rotation's too, where the abduction's end could no longer move it (two ragdolls in the user's game,
 -- 2026-12-06). The end's values are estimates, tried on those two: from 85 degrees their thighs came back past
 -- vertical (from 90 two stayed past it, held by their weight and a foot on the ground). Face down a body's weight
 -- is estimated to fold a hip to about 115 against it; a push still takes it to the hard stop.
 [12]={name='hip',damping=.4,dofs={swing('flex','F'),swing('abd','LAT',-20,45,19.8,20,.137,.1),twist('rot','F','LAT',-40,45,10,10,.08),cone('fold',85,12,.07)}},
 [15]={name='hip',damping=.4,dofs={swing('flex','F'),swing('abd','LAT',-20,45,19.8,20,.137,.1),twist('rot','F','LAT',-40,45,10,10,.08),cone('fold',85,12,.07)}},
 -- Knee and ankle flexion: Riener & Edrich (A.COUPLED); the rest estimated from their ranges.
 [13]={name='knee',damping=.25,dofs={swing('flex','B'),twist('rot','F','LAT',-20,20,5,5,.1)}},
 [16]={name='knee',damping=.25,dofs={swing('flex','B'),twist('rot','F','LAT',-20,20,5,5,.1)}},
 [14]={name='ankle',damping=.1,dofs={swing('flex','U'),swing('abd','LAT',-20,20,5,5,.1),twist('inv','D','MED',-15,35,10,10,.1)}},
 [17]={name='ankle',damping=.1,dofs={swing('flex','U'),swing('abd','LAT',-20,20,5,5,.1),twist('inv','D','MED',-15,35,10,10,.1)}},
}
-- Which body part each joint belongs to, for the per-part stiffness settings.
A.REGION={[1]='trunk',[2]='trunk',[3]='trunk',[5]='arms',[6]='arms',[7]='arms',[9]='arms',[10]='arms',[11]='arms',
 [12]='legs',[13]='legs',[14]='legs',[15]='legs',[16]='legs',[17]='legs'}
-- Formica 2012's central stiffness (N m per degree), below and above the neutral angle.
for _,c in ipairs({7,11}) do
 local d=A.JOINTS[c].dofs
 d[1].kl,d[1].kh=1.021*RAD,.554*RAD d[2].kl,d[2].kh=1.245*RAD,1.710*RAD
end
for _,c in ipairs({6,10}) do local d=A.JOINTS[c].dofs d[2].kl,d[2].kh=.240*RAD,.186*RAD end
-- Riener & Edrich 1999, J Biomech 32:539-544: the hip, knee and ankle's passive moments, each depending on its
-- neighbours (hamstrings and rectus femoris between hip and knee, gastrocnemius between knee and ankle). The paper
-- measures the ankle's angle as plantarflexion and its moment the same way: here dorsiflexion, signs turned.
-- Each term's fourth value is what it reaches at the end of the normal range (the limpness setting keeps a term whole
-- from there on): the hip's extension term at 15 degrees of extension and its hamstring term at 60 of straight-leg
-- raise (the first sensation, 57 +- 17), the knee's two extension terms at full extension and its flexion term at
-- 130, the ankle's dorsiflexion term at 10 degrees (knee straight) and its plantarflexion term at 45 (AAOS ranges).
-- As elastic elements (ADR 0304; A.Moments): each published term on the joints its tissue crosses, in the ratio its
-- exponent gives, so the hip, knee and ankle together are the gradient of one potential. The paper fitted each joint's
-- equation on its own, and their cross terms disagree (at neutral the hip's moment changes with the knee at 0.072 N m
-- a degree, the knee's with the hip at 0.132): a leg moved round a loop gained up to 4.6 J from its own tissues (the
-- harness's loop test). Kept: the hip's two terms (the hip flexors with a little rectus femoris; the hamstrings) on hip
-- and knee, the ankle's dorsiflexion term (triceps surae with the gastrocnemius) on ankle and knee, the knee's flexion
-- end (quadriceps with the rectus femoris) on knee and hip. Left out: the knee's own extension term's dependence on hip
-- and ankle, which lumps the hamstrings and the gastrocnemius already in the hip's and ankle's elements, and two
-- coefficients under 0.001 a degree. Each joint's moment with its neighbours at neutral is the published one; a
-- straight leg raised to 90 degrees pushes the knee with 51.5 N m (published 47.0), a foot dorsiflexed 20 with 17.9
-- (19.6).
local function riener(hip,knee,ankle)
 return {
  {child=hip,dof='flex',name='hip',const=8.072},
  {child=knee,dof='flex',name='knee',const=-4.820},
  {child=ankle,dof='flex',name='ankle',const=1.792},
  {name='hip flexors',own=hip,sign=1,c0=1.4655,refs={{hip,-.0750},{knee,-.0034}},ends=13.3},
  {name='hamstrings',own=hip,sign=-1,c0=1.3403,refs={{hip,.0305},{knee,-.0226}},ends=23.8},
  {name='knee extension',own=knee,sign=1,c0=1.800,refs={{knee,-.0352}},ends=6.05},
  {name='quadriceps',own=knee,sign=-1,c0=-3.971,refs={{knee,.0495},{hip,-.0128}},ends=11.75},
  {name='knee hyperextension',own=knee,sign=1,c0=2.220,refs={{knee,-.150}},ends=9.21},
  {name='triceps surae',own=ankle,sign=-1,c0=2.1016,refs={{ankle,.0843},{knee,-.0176}},ends=19.0},
  {name='dorsiflexors',own=ankle,sign=1,c0=-7.9763,refs={{ankle,-.1949}},ends=2.21},
 }
end
A.COUPLED={}
for _,leg in ipairs({{12,13,14},{15,16,17}}) do for _,c in ipairs(riener(leg[1],leg[2],leg[3])) do A.COUPLED[#A.COUPLED+1]=c end end
-- Body segments (the body weights setting, ADR 0298): de Leva 1996 (J Biomech 29:1223-1230), female, Table 4 (read in
-- the full text): mass (fraction of the body), radii of gyration (fraction of the segment's length) about the sagittal
-- (front-to-back), transverse (left-to-right) and longitudinal axes, and the segment's length as a fraction of the
-- stature (1.735 m: head vertex to gonion 200.2 mm, upper trunk jugular notch to xiphoid 142.5, middle trunk to the
-- navel 205.3, lower trunk to the hip joints 181.5, upper arm 275.1, forearm 264.3, hand to the third knuckle 78.0,
-- thigh 368.5, shank to the lateral malleolus 432.3, foot heel to toe tip 228.3). A limb's length comes from its joint
-- centres in the rig (from, to) when within half and twice the stature's; the trunk's landmarks are no bones of the
-- carrier (its Pelvis and Spine1 sit about a unit apart), so the trunk's, head's and foot's come from the stature. The
-- clavicle bodies are the shoulder girdle (scapula, clavicle and the muscles that move with them): 2.5 % each, taken
-- from the upper trunk, an estimate that also keeps the link between the chest and an arm from being far lighter than
-- both (0.7 % made PoC run 16's ragdoll unstable), a compact mass rather than a rod (its radii estimates too).
A.SEGMENTS={
 [0]={mass=.1247,r={.433,.402,.444},length=.1046,from='Pelvis',to='Spine1',fixed=true}, -- lower trunk
 [1]={mass=.1465,r={.433,.354,.415},length=.1183,from='Spine1',to='Spine4',fixed=true}, -- middle trunk
 [2]={mass=.1045,r={.746,.502,.718},length=.0821,from='Spine4',to='Neck1',fixed=true},  -- upper trunk less the shoulder girdles
 [3]={mass=.0668,r={.330,.359,.318},length=.1154,axis='U'},                            -- head and neck
 [4]={mass=.025,r={.35,.35,.30},length=.085,from='L_Clavicle',to='L_UpperArm'},        -- shoulder girdle (estimate)
 [5]={mass=.0255,r={.278,.260,.148},length=.1586,from='L_UpperArm',to='L_Forearm'},
 [6]={mass=.0138,r={.261,.257,.094},length=.1523,from='L_Forearm',to='L_Hand'},
 [7]={mass=.0056,r={.531,.454,.335},length=.0450,from='L_Hand',to='L_Finger2'},
 [8]={mass=.025,r={.35,.35,.30},length=.085,from='R_Clavicle',to='R_UpperArm'},
 [9]={mass=.0255,r={.278,.260,.148},length=.1586,from='R_UpperArm',to='R_Forearm'},
 [10]={mass=.0138,r={.261,.257,.094},length=.1523,from='R_Forearm',to='R_Hand'},
 [11]={mass=.0056,r={.531,.454,.335},length=.0450,from='R_Hand',to='R_Finger2'},
 [12]={mass=.1478,r={.369,.364,.162},length=.2124,from='L_Thigh',to='L_Calf'},
 [13]={mass=.0481,r={.271,.267,.093},length=.2492,from='L_Calf',to='L_Foot'},
 [14]={mass=.0129,r={.299,.279,.139},length=.1316,axis='F'},                           -- foot, heel to toe tip
 [15]={mass=.1478,r={.369,.364,.162},length=.2124,from='R_Thigh',to='R_Calf'},
 [16]={mass=.0481,r={.271,.267,.093},length=.2492,from='R_Calf',to='R_Foot'},
 [17]={mass=.0129,r={.299,.279,.139},length=.1316,axis='F'},
}
-- Each body's share of the mass and its principal moments of inertia per kilogram (kg m2 / kg) about the body's own
-- axes: the segment's longitudinal axis gets the longitudinal radius, the front-to-back axis the sagittal and the
-- left-to-right axis the transverse one, each matched to the body's nearest local axis in the bind pose. Returns
-- {[i]={fraction,perKg={x,y,z}}} or nil, reason.
function A.Segments(rig,stature)
 local frame,why=A.Frame(rig) if not frame then return nil,why end
 local byName,rot={}, {}
 for _,b in ipairs(rig.bones or {}) do byName[b.name]=b end
 local function bonePos(short) local b=byName['ValveBiped.Bip01_'..short] return b and vec3(b.position) end
 local out={}
 for i=0,17 do
  local s=A.SEGMENTS[i] local b=byName['ValveBiped.Bip01_'..A.BODIES[i]]
  if not (s and b and type(b.rotation)=='table') then return nil,'no segment for body '..i end
  local r=b.rotation local qx,qy,qz,qw=qnorm(tonumber(r[1]) or 0,tonumber(r[2]) or 0,tonumber(r[3]) or 0,tonumber(r[4]) or 1)
  -- The segment's length (metres): its joint centres' distance in the rig when that is within half and twice the
  -- stature's, else (and always for the trunk) the stature's; its longitudinal direction in model space: from its
  -- first joint to the next where the rig has both, else the frame's up (head) or forward (foot).
  local expected=s.length*(stature or 1.6)
  local length,lx,ly,lz=expected,nil,nil,nil
  local a,c=s.from and bonePos(s.from),s.to and bonePos(s.to)
  if a and c then
   local dx,dy,dz=c[1]-a[1],c[2]-a[2],c[3]-a[3] local l=sqrt(dx*dx+dy*dy+dz*dz)
   if l>1e-6 then
    lx,ly,lz=dx/l,dy/l,dz/l
    if not s.fixed and l*.0254>=expected*.5 and l*.0254<=expected*2 then length=l*.0254 end
   end
  end
  if not lx then local v=s.axis=='F' and frame.F or frame.U lx,ly,lz=v[1],v[2],v[3] end
  -- The front-to-back axis square to it, and the left-to-right axis completing the set.
  local F=frame.F local along=dot(F[1],F[2],F[3],lx,ly,lz)
  local ax,ay,az=F[1]-along*lx,F[2]-along*ly,F[3]-along*lz local al=sqrt(ax*ax+ay*ay+az*az)
  if al<1e-6 then local L=frame.L ax,ay,az=L[1],L[2],L[3] al=1 end
  ax,ay,az=ax/al,ay/al,az/al
  local mx,my,mz=cross(lx,ly,lz,ax,ay,az)
  local axes={{ax,ay,az,s.r[1]},{mx,my,mz,s.r[2]},{lx,ly,lz,s.r[3]}}
  -- The body's own axes in model space; each takes the radius of the anatomical axis it lies closest to.
  local perKg={}
  for k,unit in ipairs({{1,0,0},{0,1,0},{0,0,1}}) do
   local bx,by,bz=qrot(qx,qy,qz,qw,unit[1],unit[2],unit[3])
   local best,radius=-1,s.r[3]
   for _,x in ipairs(axes) do local d=math.abs(dot(bx,by,bz,x[1],x[2],x[3])) if d>best then best,radius=d,x[4] end end
   perKg[k]=(radius*length)^2
  end
  out[i]={fraction=s.mass,perKg=perKg,length=length}
 end
 return out
end
-- Anatomical hard joint ranges (ADR 0299, on by default since ADR 0530: the server's mmdhl_realistic_ragdoll_limits, and
-- only while the joints are on). For each carrier body, its constraint's ranges in degrees, on the constraint's own x, y and z (the
-- child bone's axes), widened to the normal range of motion and about 5 degrees more, never narrower than SCMI's
-- (physics_profile.lua P.DEFAULTS); an axis left out keeps SCMI's. The joints' soft ends (A.JOINTS) then come first and
-- the hard stop stays behind them. Not past a soft end at the light joints (ADR 0301): there a hand or foot held by the
-- floor beyond its soft end is pushed back every tick, so the wrist's deviation keeps SCMI's 35 each way and the
-- ankle's eversion SCMI's 15, its inversion ending with its soft end at 35. The axes and their signs are those of the
-- carriers' current frames: the rig frames of 707 of 750 rigs (the PoC's and the field library's; the other 43 are
-- legacy imports, and a build with these ranges is always a new fit) and PoC run 21, which drove each joint into its
-- stops. Lumbar and thoracic z+ is flexion, the neck's z+ extension; the elbow's z- flexion, x+ pronation on the left
-- and supination on the right; the wrist's z+ extension, y+ ulnar deviation on the left and radial on the right; the
-- hip's z- flexion, y+ adduction and x+ internal rotation on the left (abduction and external rotation on the right);
-- the knee's z+ flexion; the ankle's z+ plantarflexion, x+ eversion on the left and inversion on the right. Normal
-- ranges: AAOS, 38 CFR 4.71a, Roaas & Andersson 1982, Soucie 2011 (RESEARCH.md "Round three"). The shoulders: SCMI's
-- ranges about the A pose (x -15..20, y -40..32, z -80..25) leave out arms that hang, a hand on the belly and nearly every
-- other place of an arm. Mirror x and y about the A pose to leave the hanging side open, while keeping shoulders clear
-- of the old overhead extremes. The numbers match active_model.lua's M.SHOULDERS so both share a carrier.
A.HARD_LIMITS={
 ['ValveBiped.Bip01_L_Clavicle']={x={-11,11},y={-7,7},z={-4,16}},
 ['ValveBiped.Bip01_R_Clavicle']={x={-11,11},y={-7,7},z={-4,16}},
 ['ValveBiped.Bip01_L_UpperArm']={x={-34,75},y={-42,67},z={-96,42}},
 ['ValveBiped.Bip01_R_UpperArm']={x={-75,34},y={-67,42},z={-96,42}},
 ['ValveBiped.Bip01_Spine1']={y={-25,25},z={-20,40}},            -- lumbar: flexion 40, extension 20, side 25
 ['ValveBiped.Bip01_Spine4']={x={-35,35},y={-20,20},z={-20,35}},  -- thoracic: flexion 35, side 20, turn 35
 ['ValveBiped.Bip01_Head1']={x={-80,80},y={-45,45},z={-50,50}},   -- neck: turn 80, side 45, flexion and extension 50
 ['ValveBiped.Bip01_L_Forearm']={x={-90,85},z={-150,10}},         -- elbow: flexion 150; supination 90, pronation 85
 ['ValveBiped.Bip01_R_Forearm']={x={-85,90},z={-150,10}},
 ['ValveBiped.Bip01_L_Hand']={z={-85,75}},                         -- wrist: flexion 85, extension 75
 ['ValveBiped.Bip01_R_Hand']={z={-85,75}},
 ['ValveBiped.Bip01_L_Thigh']={x={-50,45},y={-50,60},z={-130,30}}, -- hip: flexion 130; abduction 50; rotation 45/50
 ['ValveBiped.Bip01_R_Thigh']={x={-45,50},y={-60,50},z={-130,30}},
 ['ValveBiped.Bip01_L_Calf']={z={-10,150}},                        -- knee: flexion 150
 ['ValveBiped.Bip01_R_Calf']={z={-10,150}},
 ['ValveBiped.Bip01_L_Foot']={x={-35,15},y={-25,25},z={-25,55}},   -- ankle: plantarflexion 55, dorsiflexion 25; inversion 35
 ['ValveBiped.Bip01_R_Foot']={x={-15,35},y={-25,25},z={-25,55}},
}
-- A saved carrier may have the previous automatic shoulder profile. Only a whole matching set of zero-friction
-- axes on an arm and its collarbone identifies that build. Never strip an isolated old value from a custom profile.
local previousArm={x={-85,85},y={-75,75},z={-135,60}}
local previousClavicle={x={-15,15},y={-14,14},z={-12,22}}
local function sameRange(l,r)
 return type(l)=='table' and tonumber(l[1])==r[1] and tonumber(l[2])==r[2] and (tonumber(l[3]) or 0)==0
end
local function limits(bodies,i)
 local b=bodies['ValveBiped.Bip01_'..A.BODIES[i]]
 return type(b)=='table' and type(b.limits)=='table' and b.limits or nil
end
local function previous(bodies,i)
 local arm,clav=limits(bodies,i),limits(bodies,i-1)
 if not arm or not clav then return false end
 for axis,r in pairs(previousArm) do
  if not sameRange(arm[axis],r) or not sameRange(clav[axis],previousClavicle[axis]) then return false end
 end
 return true
end
function A.CustomShoulder(profile,i)
 local bodies=type(profile)=='table' and profile.bodies
 if type(bodies)~='table' or previous(bodies,i) then return false end
 for b=i-1,i do
  local given=limits(bodies,b)
  if given then
   for axis,r in pairs(A.HARD_LIMITS['ValveBiped.Bip01_'..A.BODIES[b]]) do
    if given[axis] and not sameRange(given[axis],r) then return true end
   end
  end
 end
 return false
end
local function deepCopy(t) if type(t)~='table' then return t end local c={} for k,v in pairs(t) do c[k]=deepCopy(v) end return c end
-- A spawn's physics profile (schema 1, the options' physicsOverrides) with the anatomical hard ranges in every axis it
-- does not set itself, friction 0: the profile's own values win and nothing else changes. A new table.
function A.WithHardLimits(profile)
 local out=type(profile)=='table' and deepCopy(profile) or {}
 out.schema=out.schema or 1
 if type(out.bodies)~='table' then out.bodies={} end
 for name,axes in pairs(A.HARD_LIMITS) do
  local b=out.bodies[name] if type(b)~='table' then b={} out.bodies[name]=b end
  if type(b.limits)~='table' then b.limits={} end
  for axis,r in pairs(axes) do if b.limits[axis]==nil then b.limits[axis]={r[1],r[2],0} end end
 end
 return out
end
-- The profile less what A.WithHardLimits added (an axis exactly at its anatomical range, friction 0): what the ragdoll
-- editor shows and a saved default keeps, so the ranges stay the setting's and never become a model's. {} when nothing
-- of the player's own is left.
function A.WithoutHardLimits(profile)
 if type(profile)~='table' then return profile end
 local out=deepCopy(profile)
 if type(out.bodies)=='table' then
  for _,i in ipairs({5,9}) do
   if previous(out.bodies,i) then
    for b=i-1,i do
     local given=limits(out.bodies,b)
     given.x,given.y,given.z=nil,nil,nil
    end
   end
  end
  for name,axes in pairs(A.HARD_LIMITS) do
   local b=out.bodies[name]
   if type(b)=='table' and type(b.limits)=='table' then
    for axis,r in pairs(axes) do
     local l=b.limits[axis]
     if sameRange(l,r) then b.limits[axis]=nil end
    end
    if next(b.limits)==nil then b.limits=nil end
    if next(b)==nil then out.bodies[name]=nil end
   end
  end
  if next(out.bodies)==nil then out.bodies=nil end
 end
 for k in pairs(out) do if k~='schema' then return out end end
 return {}
end
-- Fingers: rest is the relaxed angle without gravity (FingerStep adds gravity's sag): Lee 2008's pattern finger by
-- finger, scaled to Su 2005's relaxed means at a neutral wrist (MCP 45, PIP 44.5, DIP 21.5 degrees), near Neff & Seidel
-- 2006's relaxed hand with gravity taken out (MCP 40, PIP 50) and the fingers of NASA's neutral body posture (about
-- 42). Lee measured hands hanging at the side, whose fingers gravity already extends by 20 to 35 degrees a joint (Neff
-- & Seidel); its own average (26, 31, 14) with gravity applied again left the fingers nearly straight (the user's
-- report of 2026-12-01). The means are Su's; from finger to finger the hand is a cascade, the index straightest and the
-- little finger most curled, as a hand is that nobody holds (ADR 0585). Lee's own pattern, kept in base, has the little
-- finger's knuckle straightest, and with it the four fingers lay in one rank. base: what the states of a driven body's
-- hand are shares of (active_model.lua M.HAND_CURL). Tenodesis Su 2005 (MCP 0.30, PIP 0.43, DIP 0.16 degrees per degree
-- of wrist extension); supination from Lee 2008's palm up against palm down; MCP stiffness Shi 2020 (0.03-0.05 N m/rad),
-- PIP and DIP estimated; segment masses Binder-Markey & Murray 2017; limits AAOS and Eaton. The thumb's rest, tenodesis,
-- supination and stiffness are estimates: a relaxed one lies beside the index finger, a little opposed and a little bent.
local fingerLo,fingerHi={-30,0,-10},{90,100,80}
A.FINGER_DATA={
 {rest={16,20,16},tenodesis={.05,.06,.05},supination={0,.05,.04},stiffness={.08,.04,.015},mass={.0160,.0079,.0031},lo={-10,-5,-5},hi={50,55,80}},
 {rest={40,38,17},base={49,38,21},tenodesis={.30,.43,.16},supination={.025,.17,.05},stiffness={.04,.02,.01},mass={.0158,.0049,.0018},lo=fingerLo,hi=fingerHi},
 {rest={45,43,20},base={58,43,21},tenodesis={.30,.43,.16},supination={.03,.17,.094},stiffness={.04,.02,.01},mass={.0193,.0064,.0025},lo=fingerLo,hi=fingerHi},
 {rest={47,47,23},base={44,51,19},tenodesis={.30,.43,.16},supination={.05,.17,.08},stiffness={.04,.02,.01},mass={.0137,.0057,.0029},lo=fingerLo,hi=fingerHi},
 {rest={48,50,25},base={30,46,25},tenodesis={.30,.43,.16},supination={.15,.2,.08},stiffness={.04,.02,.01},mass={.0111,.0037,.0022},lo=fingerLo,hi=fingerHi},
}

return A
