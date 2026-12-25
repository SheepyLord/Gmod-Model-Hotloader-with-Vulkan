-- ADR 0295: the realistic ragdoll joints' math and switch under LuaJIT. Loads the Model Hotloader's anatomy_model.lua
-- (and, for the switch scenarios, anatomy.lua with the game's API stubbed) and checks it on a synthetic carrier rig
-- built here: a 1.6 m ValveBiped skeleton in an A pose, bone frames as the importer makes them (X along each limb).
-- One scenario per run; prints PASS <scenario>. Assertions never depend on the order of pairs().
-- usage: luajit hotloader_anatomy_harness.lua <scenario> <lua/mmdhl folder>
local scenario,folder=arg[1],arg[2]
local function check(ok,why) if not ok then error('FAIL '..scenario..': '..why,2) end end
local function near(a,b,tolerance,why) check(type(a)=='number' and math.abs(a-b)<=tolerance,(why or '')..': '..tostring(a)..' is not '..tostring(b)..' +- '..tolerance) end
mmdhl={}
local A=dofile(folder..'/anatomy_model.lua')
check(A==mmdhl.anatomy,'the file returns its table')
local RAD,DEG=math.pi/180,180/math.pi

-- Vectors -------------------------------------------------------------------------------------------------------
local function v(x,y,z) return {x,y,z} end
local function add(a,b) return {a[1]+b[1],a[2]+b[2],a[3]+b[3]} end
local function sub(a,b) return {a[1]-b[1],a[2]-b[2],a[3]-b[3]} end
local function mul(a,k) return {a[1]*k,a[2]*k,a[3]*k} end
local function dot(a,b) return a[1]*b[1]+a[2]*b[2]+a[3]*b[3] end
local function cross(a,b) return {a[2]*b[3]-a[3]*b[2],a[3]*b[1]-a[1]*b[3],a[1]*b[2]-a[2]*b[1]} end
local function unit(a) local l=math.sqrt(dot(a,a)) return {a[1]/l,a[2]/l,a[3]/l} end
-- A quaternion {x,y,z,w} from a bone's X axis and a hint for its Z (made square to X).
local function basis(xv,zh)
 local x=unit(xv) local z=unit(sub(zh,mul(x,dot(x,zh)))) local y=cross(z,x)
 local m00,m10,m20,m01,m11,m21,m02,m12,m22=x[1],x[2],x[3],y[1],y[2],y[3],z[1],z[2],z[3]
 local t=m00+m11+m22 local qx,qy,qz,qw
 if t>0 then local s=.5/math.sqrt(t+1) qw=.25/s qx=(m21-m12)*s qy=(m02-m20)*s qz=(m10-m01)*s
 elseif m00>m11 and m00>m22 then local s=2*math.sqrt(1+m00-m11-m22) qw=(m21-m12)/s qx=.25*s qy=(m01+m10)/s qz=(m02+m20)/s
 elseif m11>m22 then local s=2*math.sqrt(1+m11-m00-m22) qw=(m02-m20)/s qx=(m01+m10)/s qy=.25*s qz=(m12+m21)/s
 else local s=2*math.sqrt(1+m22-m00-m11) qw=(m10-m01)/s qx=(m02+m20)/s qy=(m12+m21)/s qz=.25*s end
 return {A.QNorm(qx,qy,qz,qw)}
end
local function rotate(q,a) return {A.QRot(q[1],q[2],q[3],q[4],a[1],a[2],a[3])} end

-- A synthetic carrier rig: model space left +X, up +Z, the character facing -Y (as the importer's rig.json).
local LEFT,UP,FWD=v(1,0,0),v(0,0,1),v(0,-1,0)
local function makeRig(pose)
 pose=pose or {}
 local bones,index,feet={},{},{}
 local function add_(name,parent,pos,xdir,zhint,physics)
  bones[#bones+1]={name='ValveBiped.Bip01_'..name,parent=parent and index[parent]-1 or -1,position=pos,rotation=basis(xdir,zhint),physics=physics or -1}
  index[name]=#bones
 end
 add_('Pelvis',nil,v(0,0,38),UP,LEFT,0)
 add_('Spine','Pelvis',v(0,0,38.5),UP,LEFT)
 add_('Spine1','Spine',v(0,0,39),UP,LEFT,1)
 add_('Spine2','Spine1',v(0,0,42),UP,LEFT)
 add_('Spine4','Spine2',v(0,0,45.5),UP,LEFT,2)
 add_('Neck1','Spine4',v(0,.5,51.8),UP,LEFT)
 add_('Head1','Neck1',v(0,.4,55),UP,LEFT,3)
 local physicsOf={L={4,5,6,7},R={8,9,10,11}}
 local legs={L={12,13,14},R={15,16,17}}
 for _,s in ipairs({'L','R'}) do
  local k=s=='L' and 1 or -1
  local function m(x,y,z) return v(x*k,y,z) end
  local shoulder,elbow,wrist=m(4.3,.6,50.2),m(11.1,.6,45.1),m(18.3,.2,39.7)
  if pose.tpose then elbow,wrist=m(11.1,.6,50.2),m(18.3,.6,50.2) end
  add_(s..'_Clavicle','Spine4',m(.7,.8,50.8),sub(shoulder,m(.7,.8,50.8)),UP,physicsOf[s][1])
  add_(s..'_UpperArm',s..'_Clavicle',shoulder,sub(elbow,shoulder),FWD,physicsOf[s][2])
  add_(s..'_Forearm',s..'_UpperArm',elbow,sub(wrist,elbow),FWD,physicsOf[s][3])
  local d=unit(sub(wrist,elbow)) local r=FWD
  r=unit(sub(r,mul(d,dot(d,r))))
  local n=s=='L' and cross(d,r) or mul(cross(d,r),-1) -- the palm, down and in
  add_(s..'_Hand',s..'_Forearm',wrist,d,n,physicsOf[s][4])
  local function finger(f,base,dir,lengths)
   local p=base
   for j=1,3 do
    local name=s..'_Finger'..f..(j==1 and '' or tostring(j-1))
    add_(name,j==1 and s..'_Hand' or (s..'_Finger'..f..(j==2 and '' or tostring(j-2))),p,dir,n)
    p=add(p,mul(dir,lengths[j]))
   end
  end
  finger(0,add(add(wrist,mul(d,.4)),add(mul(r,.7),mul(n,.3))),unit(add(add(d,mul(r,.7)),mul(n,.3))),{1,.8,.6})
  finger(1,add(add(wrist,mul(d,2)),mul(r,.6)),d,{1,.6,.5})
  finger(2,add(wrist,mul(d,2.1)),d,{1.1,.65,.5})
  finger(3,add(add(wrist,mul(d,2)),mul(r,-.55)),d,{1,.6,.5})
  finger(4,add(add(wrist,mul(d,1.8)),mul(r,-1.05)),d,{.8,.5,.4})
  add_(s..'_Thigh','Pelvis',m(3.5,0,37),v(0,0,-1),LEFT,legs[s][1])
  add_(s..'_Calf',s..'_Thigh',m(3.6,0,20),v(0,.03,-1),LEFT,legs[s][2])
  -- The foot: its hull (model space here, the foot bone's space in the rig) on the ground at z 0. A flat foot's ankle is
  -- 3 up and its front tip 5.1 ahead; pose.heel (degrees of plantarflexion, for both feet or by side) raises the ankle
  -- (pose.ankle, 4.5 by default) and brings the tip closer, as a foot turned about its ball does, so A.Heel reads that
  -- heel. pose.toe puts the toe bone near the 'tip' (the default), at the 'ball', 'behind' the ankle or 'past' the
  -- foot's tip, for both feet or by side.
  local heel if type(pose.heel)=='table' then heel=pose.heel[s] else heel=pose.heel end
  local up,tip=3,5.1
  if heel then up=pose.ankle or 4.5 tip=up/math.tan(math.rad(A.FLAT_TIP_PITCH+A.HEEL_GAIN*heel)) end
  local ankle,front=m(3.7,.5,up),.5-tip
  local where if type(pose.toe)=='table' then where=pose.toe[s] or 'tip' else where=pose.toe or 'tip' end
  local toe=({tip=m(3.8,front+.6,.6),ball=m(3.8,front+.3*(tip+1.1),.6),behind=m(3.8,2,.6),past=m(3.8,front-3.5,.3)})[where]
  add_(s..'_Foot',s..'_Calf',ankle,sub(toe,ankle),LEFT,legs[s][3])
  add_(s..'_Toe0',s..'_Foot',toe,FWD,LEFT)
  local hull={m(3,1.6,0),m(4.4,1.6,0),m(3,1.6,1.2),m(4.4,1.6,1.2),m(3.2,front,0),m(4.3,front,0),m(3.4,front+.2,.8),
   m(4.2,front+.2,.8),m(3.3,.6,up+.4),m(4.1,.6,up+.4),m(3.3,(.5+front)/2,up*.73),m(4.1,(.5+front)/2,up*.73)}
  feet[s]={bone=index[s..'_Foot']-1,hull=hull,review=type(pose.review)=='table' and pose.review[s]}
 end
 -- The foot bodies' hulls into each foot bone's own space, as the importer writes them.
 local bodies={}
 if not pose.nohull then
  for _,s in ipairs({'L','R'}) do
   local f=feet[s] local b=bones[f.bone+1] local q=b.rotation local o=b.position
   local loc={} for k,p in ipairs(f.hull) do loc[k]={A.QRot(-q[1],-q[2],-q[3],q[4],p[1]-o[1],p[2]-o[2],p[3]-o[3])} end
   bodies[#bodies+1]={name=b.name,bone=f.bone,hull=loc,needsReview=f.review or false,coverage=1}
  end
 end
 return {key='synthetic',bones=bones,bodies=bodies}
end
local MASS={[0]=12.5,9,10,5,1.5,2,1.3,.5,1.5,2,1.3,.5,7.5,3.5,1,7.5,3.5,1}

-- Body orientations of a rig at its bind pose, and one turned about a joint.
local function bindQ(rig)
 local q={}
 for _,b in ipairs(rig.bones) do if b.physics>=0 then q[b.physics]={b.rotation[1],b.rotation[2],b.rotation[3],b.rotation[4]} end end
 return q
end
-- Turns a body and everything below it by angle degrees about a model-space axis.
local function turn(q,body,axis,angle)
 local a=unit(axis) local rx,ry,rz,rw=A.QAxis(a[1],a[2],a[3],angle*RAD)
 for b in pairs(A.Subtree(body)) do local t=q[b] q[b]={A.QNorm(A.QMul(rx,ry,rz,rw,t[1],t[2],t[3],t[4]))} end
 return q
end

local scenarios={}
function scenarios.angles_source()
 -- AngleQuat is the SDK's AngleMatrix: forward (cp cy, cp sy, -sp), left and up; QuatAngles inverts it.
 for _,a in ipairs({{0,0,0},{30,0,0},{0,45,0},{0,0,60},{-20,135,15},{80,-170,-100},{-45,10,170}}) do
  local p,y,r=a[1]*RAD,a[2]*RAD,a[3]*RAD
  local qx,qy,qz,qw=A.AngleQuat(a[1],a[2],a[3])
  local f={A.QRot(qx,qy,qz,qw,1,0,0)} local l={A.QRot(qx,qy,qz,qw,0,1,0)} local u={A.QRot(qx,qy,qz,qw,0,0,1)}
  local sp,cp,sy,cy,sr,cr=math.sin(p),math.cos(p),math.sin(y),math.cos(y),math.sin(r),math.cos(r)
  near(f[1],cp*cy,1e-9,'forward x') near(f[2],cp*sy,1e-9,'forward y') near(f[3],-sp,1e-9,'forward z')
  near(l[1],sr*sp*cy-cr*sy,1e-9,'left x') near(l[2],sr*sp*sy+cr*cy,1e-9,'left y') near(l[3],sr*cp,1e-9,'left z')
  near(u[1],cr*sp*cy+sr*sy,1e-9,'up x') near(u[2],cr*sp*sy-sr*cy,1e-9,'up y') near(u[3],cr*cp,1e-9,'up z')
  local p2,y2,r2=A.QuatAngles(qx,qy,qz,qw)
  local bx,by,bz,bw=A.AngleQuat(p2,y2,r2)
  near(math.abs(bx*qx+by*qy+bz*qz+bw*qw),1,1e-9,'the angles give the same rotation back')
 end
end
function scenarios.swing_twist()
 for _,c in ipairs({{0,0,0},{30,0,0},{0,40,0},{0,0,-50},{25,30,-20},{-70,-10,60},{170,0,0},{0,120,0}}) do
  local tw,sy,sz=c[1]*RAD,c[2]*RAD,c[3]*RAD
  local sl=math.sqrt(sy*sy+sz*sz)
  local swx,swy,swz,sww=0,0,0,1
  if sl>0 then swx,swy,swz,sww=A.QAxis(0,sy/sl,sz/sl,sl) end
  local tx,ty,tz,tw4=A.QAxis(1,0,0,tw)
  local t,x,y,z=A.SwingTwist(A.QMul(swx,swy,swz,sww,tx,ty,tz,tw4))
  near(t*DEG,c[1],1e-6,'twist') near(x,0,1e-9,'swing has no x') near(y*DEG,c[2],1e-6,'swing y') near(z*DEG,c[3],1e-6,'swing z')
 end
end
function scenarios.frame_and_palm()
 local rig=makeRig()
 local f=A.Frame(rig)
 -- Up is the model's Z (the head bone sits a little behind the pelvis: posture, not up).
 near(dot(f.F,FWD),1,1e-9,'forward') near(dot(f.L,LEFT),1,1e-9,'left') near(dot(f.U,UP),1,1e-9,'up')
 for _,side in ipairs({1,-1}) do
  local n,r=A.Palm(rig,side)
  check(n and r,'a palm')
  -- An A-pose hand palm down: the palm faces down and in, the thumb forwards.
  check(n[3]<-.5,'the palm faces down') check(n[1]*side<0,'the palm faces in') check(dot(r,FWD)>.9,'the thumb is forwards')
 end
end

-- The code validation of 2026-12-01 (H1): a hand whose finger bones sit on one point, or that has none, gives no
-- palm. The elbow's and wrist's directions need it: the plan is refused with its reason, never an error (which ran
-- every frame on the client and stopped the server's sweep at that ragdoll).
function scenarios.no_palm()
 local rig=makeRig()
 local wrist
 for _,b in ipairs(rig.bones) do if b.name=='ValveBiped.Bip01_L_Hand' then wrist=b.position end end
 for _,b in ipairs(rig.bones) do if b.name:find('L_Finger',1,true) then b.position={wrist[1],wrist[2],wrist[3]} end end
 check(A.Palm(rig,1)==nil,'no left palm') check(A.Palm(rig,-1)~=nil,'the right palm stays')
 local f=A.Frame(rig)
 check(A.DirectionVector(f,'PALM',1,nil)==nil,'no palm: no PALM direction')
 check(A.DirectionVector(f,'F',1,nil)~=nil,'the frame\'s directions stay')
 local ok,p,why=pcall(A.Setup,rig,MASS)
 check(ok,'no error: '..tostring(p))
 check(p==nil and tostring(why):find('no PALM direction',1,true),'refused with its reason: '..tostring(why))
 check(A.SetupHand(rig,1,1.7)==nil,'no left hand model')
 -- No finger bones on the right hand: the same.
 local bare=makeRig()
 for _,b in ipairs(bare.bones) do if b.name:find('R_Finger',1,true) then b.name='Unused.'..b.name end end
 check(A.Palm(bare,-1)==nil,'no right palm')
 ok,p,why=pcall(A.Setup,bare,MASS)
 check(ok and p==nil and tostring(why):find('direction (the hand\'s fingers give no palm)',1,true),
  'no finger bones: refused with its reason: '..tostring(why))
 -- An intact rig still plans.
 check(A.Setup(makeRig(),MASS),'an intact rig plans')
end

-- The angles of a pose: each case turns one part of the bind pose by a known anatomical angle.
local function plan(rig) local p,why=A.Setup(rig or makeRig(),MASS) check(p,'setup: '..tostring(why)) return p end
local function angleOf(p,q,child,id) A.Angles(p,q) local j=p.jointOf[child] return j.angle[j.byId[id].index] end
function scenarios.angles_injected()
 local rig=makeRig() local p=plan(rig)
 local q=bindQ(rig)
 A.Angles(p,q)
 for _,j in ipairs(p.joints) do
  for k,e in ipairs(j.dofs) do
   local expected=0
   if (j.child==5 or j.child==9) and e.id=='abd' then expected=53.13 end
   near(j.angle[k],expected,.5,'bind '..j.name..' '..e.id..' of body '..j.child)
  end
 end
 local cases={
  {'left hip flexion',12,LEFT,-40,12,'flex',40},
  {'right hip flexion',15,LEFT,-40,15,'flex',40},
  {'left hip abduction',12,FWD,20,12,'abd',20},
  {'right hip abduction',15,FWD,-20,15,'abd',20},
  {'left hip external rotation',12,UP,15,12,'rot',15},
  {'right hip external rotation',15,UP,-15,15,'rot',15},
  {'left knee flexion',13,LEFT,60,13,'flex',60},
  {'right knee flexion',16,LEFT,60,16,'flex',60},
  {'left ankle dorsiflexion',14,LEFT,-10,14,'flex',10},
  {'right ankle plantarflexion',17,LEFT,30,17,'flex',-30},
  {'lumbar flexion',1,LEFT,20,1,'flex',20},
  {'lumbar side bend left',1,FWD,-15,1,'side',15},
  {'thoracic turn left',2,UP,25,2,'turn',25},
  {'head turn right',3,UP,-30,3,'turn',-30},
  {'head flexion',3,LEFT,25,3,'flex',25},
 }
 for _,c in ipairs(cases) do
  local t=turn(bindQ(rig),c[2],c[3],c[4])
  near(angleOf(p,t,c[5],c[6]),c[7],.5,c[1])
  -- and nothing else of that joint
  local j=p.jointOf[c[5]]
  -- (a turn about an axis not quite square to a bone, the foot's, also twists it a little; a hip's swing end reads
  -- the size of any swing: a flexion's or an abduction's, not a rotation's)
  for k,e in ipairs(j.dofs) do
   if e.id~=c[6] then
    local want=(e.kind=='cone' and c[6]~='rot') and math.abs(c[7]) or 0
    near(j.angle[k],want,1,c[1]..': '..e.id)
   end
  end
 end
 -- The shoulder from its A pose: down to the side, then forwards; the elbow and wrist flexed.
 for _,side in ipairs({1,-1}) do
  local arm=side>0 and 5 or 9
  local t=turn(bindQ(rig),arm,FWD,-53.13*side)
  near(angleOf(p,t,arm,'abd'),0,.6,'arm down abduction') near(angleOf(p,t,arm,'flex'),0,.6,'arm down flexion')
  t=turn(t,arm,LEFT,-90)
  near(angleOf(p,t,arm,'flex'),90,.6,'arm forwards flexion') near(angleOf(p,t,arm,'abd'),0,.6,'arm forwards abduction')
  local b=bindQ(rig) local fq=b[arm+1]
  local fx={A.QRot(fq[1],fq[2],fq[3],fq[4],1,0,0)}
  t=turn(bindQ(rig),arm+1,cross(fx,FWD),90)
  near(angleOf(p,t,arm+1,'flex'),90,.6,'elbow flexion')
  local hq=b[arm+2] local hx={A.QRot(hq[1],hq[2],hq[3],hq[4],1,0,0)}
  local n=A.Palm(rig,side)
  t=turn(bindQ(rig),arm+2,cross(hx,n),30)
  near(angleOf(p,t,arm+2,'flex'),30,.6,'wrist flexion')
  near(angleOf(p,t,arm+2,'dev'),0,.6,'wrist flexion has no deviation')
 end
end

-- One joint's passive moments: pushing back past each end, next to nothing in the middle.
function scenarios.moment_shape()
 for child,def in pairs(A.JOINTS) do
  for _,d in ipairs(def.dofs) do
   if d.mhi and d.mlo then
    local mid=(d.lo+d.hi)/2
    local past=A.Moment(d,d.hi+10) local before=A.Moment(d,d.lo-10) local middle=A.Moment(d,mid)
    check(past<-d.mhi,def.name..' '..d.id..' pushes back past its end')
    check(before>d.mlo,def.name..' '..d.id..' pushes back past its start')
    check(math.abs(middle)<.25*math.max(d.mhi,d.mlo),def.name..' '..d.id..' is free in the middle: '..middle)
    local _,slope=A.Moment(d,d.hi) check(slope<0,def.name..' '..d.id..' stiffens towards its end')
   end
  end
 end
end
-- Random poses and spins: the impulses are internal (they sum to nothing) and finite.
local function seeded(seed) local x=seed return function() x=(x*1103515245+12345)%2147483648 return x/2147483648 end end
function scenarios.step_internal()
 local rig=makeRig() local p=plan(rig) local rnd=seeded(7)
 for n=1,200 do
  local q=bindQ(rig) local w={}
  for b=0,17 do
   local ax,ay,az=A.Norm(rnd()-.5,rnd()-.5,rnd()-.5)
   if b>0 then q=turn(q,b,{ax,ay,az},(rnd()-.5)*(n%3==0 and 240 or 90)) end
   w[b]={(rnd()-.5)*20,(rnd()-.5)*20,(rnd()-.5)*20}
  end
  -- (the per-body spin cap off: with it a capped body's impulse is no longer matched)
  local saved=A.MAX_BODY_SPIN A.MAX_BODY_SPIN=math.huge
  local out=A.Step(p,q,w,{},1/66,1.3)
  A.MAX_BODY_SPIN=saved
  local sx,sy,sz=0,0,0
  for b=0,17 do local o=out[b] check(o[1]==o[1] and o[2]==o[2] and o[3]==o[3],'finite') sx,sy,sz=sx+o[1],sy+o[2],sz+o[3] end
  near(sx,0,1e-9,'x sum') near(sy,0,1e-9,'y sum') near(sz,0,1e-9,'z sum')
 end
end
-- A toy: the left leg as one rigid body turning about the hip, the pelvis held. Returns the leg's angles over time.
local function legToy(p,rig,start,ticks,gravity)
 local q=bindQ(rig) for _,t in ipairs(start) do q=turn(q,t[1],t[2],t[3]) end
 local frozen={} for b=0,17 do frozen[b]=not (b==12 or b==13 or b==14) end
 local dt=1/66 local wl={0,0,0} local trace={}
 local hip=p.pn[12]
 for tick=1,ticks do
  local w={} for b=0,17 do w[b]=(b==12 or b==13 or b==14) and wl or {0,0,0} end
  local out=A.Step(p,q,w,frozen,dt,1)
  -- The leg's angular impulse about the hip (its internal ones cancel) over its inertia about the hip.
  local jx,jy,jz=0,0,0 for _,b in ipairs({12,13,14}) do jx,jy,jz=jx+out[b][1],jy+out[b][2],jz+out[b][3] end
  local inertia=p.jointOf[12].byId.abd.ic
  if gravity then
   -- gravity's moment on the leg about the hip (N m), Earth's g, the leg's centre of mass
   local cx,cy,cz,m=0,0,0,0
   for _,b in ipairs({12,13,14}) do local c=p.pn[b] local mq=q[b] local r=p.mass[b] local x,y,z=A.QRot(mq[1],mq[2],mq[3],mq[4],0,0,0) cx,cy,cz,m=cx+r*0,cy,cz,m+r end
  end
  wl={wl[1]+jx/inertia,wl[2]+jy/inertia,wl[3]+jz/inertia}
  local l=math.sqrt(wl[1]^2+wl[2]^2+wl[3]^2)
  if l>1e-12 then for _,b in ipairs({12,13,14}) do end q=turn(q,12,{wl[1]/l,wl[2]/l,wl[3]/l},l*dt*DEG) end
  A.Angles(p,q) local j=p.jointOf[12]
  trace[tick]={abd=j.angle[j.byId.abd.index],flex=j.angle[j.byId.flex.index],rot=j.angle[j.byId.rot.index]}
 end
 return trace
end
function scenarios.step_returns()
 local rig=makeRig() local p=plan(rig)
 local d=A.JOINTS[12].dofs[2]
 -- Spread to 70 degrees, far past the passive range: pulled back inside it within a second, no swing past the
 -- other end, and still at the end.
 local t=legToy(p,rig,{{12,FWD,70}},300)
 check(t[66].abd<d.hi+5,'back near its range within a second: '..t[66].abd)
 local low=math.huge for i=1,300 do low=math.min(low,t[i].abd) end
 check(low>d.lo,'no swing past the other end: '..low)
 local moved=math.abs(t[300].abd-t[290].abd)
 -- (in the middle of the range the moments are next to nothing: a slow wobble of a degree or two is left)
 check(moved<1.5,'nearly at rest: '..moved)
 -- Inside the range nothing much happens.
 t=legToy(p,rig,{{12,FWD,10}},66)
 check(math.abs(t[66].abd-10)<5,'a leg within its range stays nearly where it is: '..t[66].abd)
end

-- The moment of one degree of freedom with every angle 0 except those given ({[child]={id=angle}}).
local function momentAt(p,angles,child,id)
 for _,j in ipairs(p.joints) do
  j.angle=j.angle or {}
  for k,e in ipairs(j.dofs) do j.angle[k]=angles[j.child] and angles[j.child][e.id] or 0 end
 end
 A.Moments(p)
 local j=p.jointOf[child] return j.moment[j.byId[id].index]
end
-- An arm must not fold onto its own shoulder. Test the extra couple in isolation by comparing one carrier to
-- the same rig with an explicit player limit. Rotation of the whole body must not change the answer.
function scenarios.upper_arm()
 local still={} for i=0,17 do still[i]=v(0,0,0) end
 local rig=makeRig() local p=plan(rig)
 local active=dofile(folder..'/active_model.lua')
 for name,limits in pairs(active.SHOULDERS) do
  for axis,r in pairs(limits) do
   local a=A.HARD_LIMITS[name][axis]
   check(a[1]==r[1] and a[2]==r[2],'passive and driven shoulder ranges disagree')
  end
 end
 for _,i in ipairs({5,9}) do
  local side=A.SIDE[i] local name='ValveBiped.Bip01_'..A.BODIES[i] local root='ValveBiped.Bip01_'..A.BODIES[i-1]
  local own=makeRig()
  own.physicsOverrides={bodies={[name]={limits={x={-85,85,0}}}}}
  local other=plan(own)
  check(not other.reach[i] and other.reach[14-i] and p.reach[i],'preserve a custom shoulder on one side')
  check(A.WithoutHardLimits(own.physicsOverrides).bodies[name].limits.x[2]==85,'an isolated old axis is a custom one')
  local old=own.physicsOverrides.bodies
  old[name].limits.y={-75,75,0} old[name].limits.z={-135,60,0} old[name].massBias=4
  old[root]={limits={x={-15,15,0},y={-14,14,0},z={-12,22,0}}}
  check(plan(own).reach[i],'old generated carriers still get the spring')
  local back=A.WithoutHardLimits(own.physicsOverrides)
  check(back.bodies[name].massBias==4 and not back.bodies[name].limits and not back.bodies[root] and old[root].limits.x,'a saved automatic arm can be rebuilt without touching its mass')
  check(plan({bones=rig.bones,bodies=rig.bodies,physicsOverrides=A.WithHardLimits(nil)}).reach[i],'current automatic carrier')
  for _,dt in ipairs({1/66,1/120}) do
   -- Release an arm from 139 degrees with a fixed chest. As in legToy, add the three segments' impulses
   -- and turn the whole limb together. At the higher tick rate a saturated spring could whip the arm back.
   local q=turn(bindQ(rig),i,FWD,(139-53.1301)*side)
   local frozen,w,spin={},{},v(0,0,0)
   for b=0,17 do frozen[b]=b<i or b>i+2 w[b]=frozen[b] and v(0,0,0) or spin end
   local peak=0
   for tick=1,math.floor(.5/dt+.5) do
    local out=A.Step(p,q,w,frozen,dt,1.4,nil,{limpness=.5})
    for k=1,3 do spin[k]=spin[k]+(out[i][k]+out[i+1][k]+out[i+2][k])/p.jointOf[i].byId.abd.ic end
    local rate=math.sqrt(dot(spin,spin))*DEG
    if rate>1e-9 then q=turn(q,i,spin,rate*dt) end
    peak=math.max(peak,rate)
   end
   local swing=math.acos(-rotate(q[i],p.reach[i])[3])*DEG
   check(peak<155 and swing>80 and swing<102,'smooth release from overhead: '..peak..' degrees/s, '..swing..' after half a second')
   for _,roll in ipairs({0,90,180}) do
    local function effect(degrees,tilt,frozen,arms)
     local q=turn(bindQ(rig),i,FWD,(degrees-53.1301-tilt)*side)
     q=turn(q,i-1,FWD,tilt*side)
     q=turn(q,0,LEFT,roll)
     local a=A.Step(p,q,still,frozen,dt,1,nil,{arms=arms or 1})
     local b=A.Step(other,q,still,frozen,dt,1,nil,{arms=arms or 1})
     local diff=sub(a[i],b[i]) local up=rotate(q[2],p.up)
     local dir=unit(cross(up,rotate(q[i],p.reach[i])))
     if not frozen then
      local total=add(diff,sub(a[2],b[2]))
      check(dot(total,total)<1e-16,'the arm pushes only against the chest')
     end
     return dot(diff,dir)
    end
    near(effect(90,0),0,1e-8,'level arm')
    near(effect(94,10),0,1e-8,'elevation includes the collarbone')
    near(effect(130,0,{[i]=true}),0,1e-8,'frozen arm')
    near(effect(130,0,nil,0),0,1e-8,'arms turned off')
    local first,high=effect(100,7),effect(130,10)
    check(first>0 and high>first and high<1,'the arm comes down gently first: '..first..' then '..high)
   end
  end
 end
 -- A relative jerk is added to the pose that is already there. Neither axis alone catches a diagonal reach.
 local B=dofile(folder..'/life_body.lua')
 local b=B.New()
 B.Play(b,0,'mixed',{angles={armL=20,outL=20,armR=32,outR=35},base={[B.AT.armL]=75,[B.AT.outL]=80,[B.AT.armR]=65,[B.AT.outR]=50}})
 B.Step(b,.1)
 for _,side in ipairs({'L','R'}) do
  local f,o=b.want[B.AT['arm'..side]],b.want[B.AT['out'..side]]
  near(math.sqrt(f*f+o*o),110,1e-5,'limited after blending '..side)
 end
 b=B.New() B.Play(b,0,'guard') B.Step(b,.5)
 near(b.want[B.AT.armL],88,1e-6,'a normal arm request')
end

-- The hip's swing end (ADR 0369): how far the thigh has swung from hanging, whichever way, and a push back from 85
-- degrees on; nothing while the thigh hangs or swings within its range with the pull inside the range let go; a thigh
-- folded past vertical with the knee bent, which Riener & Edrich's terms hold with next to nothing, pushed back hard.
function scenarios.hip_fold()
 local rig=makeRig() local p=plan(rig)
 for _,hip in ipairs({12,15}) do
  local j=p.jointOf[hip] local e=j.byId.fold
  check(e and e.kind=='cone','hip '..hip..' has its swing end')
  local function fold(q) A.Angles(p,q) return j.angle[e.index] end
  local side=hip==12 and 1 or -1
  near(fold(bindQ(rig)),0,.5,'hip '..hip..' hanging')
  near(fold(turn(bindQ(rig),hip,LEFT,-100)),100,.5,'hip '..hip..' flexed 100')
  near(fold(turn(bindQ(rig),hip,FWD,30*side)),30,.5,'hip '..hip..' abducted 30')
  near(fold(turn(bindQ(rig),hip,UP,30*side)),0,1,'hip '..hip..' turned about the thigh 30')
  -- abducted 40, then flexed 80: the size of the swing is the angle between the thigh's direction and its hanging one
  local q2=turn(turn(bindQ(rig),hip,FWD,40*side),hip,LEFT,-80)
  local b0,b1=bindQ(rig)[hip],q2[hip]
  local x0={A.QRot(b0[1],b0[2],b0[3],b0[4],1,0,0)} local x1={A.QRot(b1[1],b1[2],b1[3],b1[4],1,0,0)}
  local between=math.deg(math.acos(math.max(-1,math.min(1,x0[1]*x1[1]+x0[2]*x1[2]+x0[3]*x1[3]))))
  near(fold(q2),between,.5,'hip '..hip..' abducted 40 and flexed 80')
  check(between>80,'hip '..hip..': abducted and flexed swings it further than the flexion alone: '..between)
  local q=turn(bindQ(rig),hip,LEFT,-100)
  near(A.JointAngle(p,hip,q[0],q[hip],'fold'),100,.5,'hip '..hip..': JointAngle reads the swing')
 end
 local e=p.jointOf[12].byId.fold
 near(A.Moment(e,85),-12,1e-9,'12 N m at its end')
 check(A.Moment(e,120)<-130,'more than 130 N m at 120: '..A.Moment(e,120))
 check(math.abs(A.Moment(e,60,1))<1,'next to nothing at 60 with the pull inside the range let go: '..A.Moment(e,60,1))
 -- Folded 120 with the knee bent 130, as the settings come (the pull inside the ranges let go): along the flexion the
 -- hip's own terms push back with under 15 N m, the swing's end with more than 130.
 local j=p.jointOf[12] local k=p.jointOf[13]
 for _,jj in ipairs(p.joints) do jj.angle=jj.angle or {} for n=1,#jj.dofs do jj.angle[n]=0 end end
 j.angle[j.byId.flex.index]=120 j.angle[e.index]=120 k.angle[k.byId.flex.index]=130
 A.Moments(p,{limpness=1})
 local own,fold=j.moment[j.byId.flex.index],j.moment[e.index]
 check(own>-15,'the hip\'s own terms hold a bent knee\'s thigh with little: '..own)
 check(fold<-130,'the swing\'s end pushes it back: '..fold)
end

-- Riener & Edrich 1999's own values at known postures (hip and knee flexion, ankle plantarflexion positive in the
-- paper; here the ankle's dorsiflexion is positive and its moment turned): both legs.
function scenarios.riener()
 local p=plan()
 for _,leg in ipairs({{12,13,14},{15,16,17}}) do
  local h,k,a=leg[1],leg[2],leg[3]
  local function M(hip,knee,ankle,child) return momentAt(p,{[h]={flex=hip},[k]={flex=knee},[a]={flex=ankle}},child,'flex') end
  near(M(-20,0,0,h),25.4,.2,'hip extended 20') near(M(0,0,0,h),8.6,.2,'hip neutral')
  near(M(70,0,0,h),-24.2,.2,'straight leg raised 70') near(M(90,0,0,h),-51.4,.2,'straight leg raised 90')
  near(M(90,90,0,h),.3,.2,'hip 90 knee 90') near(M(120,90,0,h),-11.3,.2,'hip 120 knee 90')
  near(M(0,-5,0,k),21.9,.2,'knee hyperextended 5') near(M(0,0,0,k),10.4,.2,'knee straight')
  near(M(0,120,0,k),-11.9,.2,'knee 120') near(M(0,140,0,k),-24.1,.2,'knee 140')
  near(M(0,0,20,a),-42.4,.2,'ankle dorsiflexed 20, knee straight') near(M(0,60,20,a),-13.6,.2,'ankle dorsiflexed 20, knee 60')
  near(M(0,90,20,a),-7.3,.2,'ankle dorsiflexed 20, knee 90')
  near(M(0,0,0,a),-6.4,.2,'ankle neutral') near(M(0,0,-50,a),7.5,.2,'ankle plantarflexed 50')
  -- The couplings: hamstrings (the hip's range depends on the knee), gastrocnemius (the ankle's on the knee).
  check(M(80,0,0,h)<4*M(80,90,0,h) and M(80,0,0,h)<-30,'a straight knee limits hip flexion')
  check(M(80,0,0,k)>M(80,90,0,k)+10,'a raised straight leg pulls the knee into flexion')
 end
end

-- Fingers --------------------------------------------------------------------------------------------------------
local IN=.0254
local function bone(rig,name) for _,b in ipairs(rig.bones) do if b.name=='ValveBiped.Bip01_'..name then return b end end end
local function handOf(rig,side)
 local h=A.SetupHand(rig,side,1.6) check(h,'a hand')
 local b=bone(rig,(side>0 and 'L_' or 'R_')..'Hand')
 return h,{b.position[1]*IN,b.position[2]*IN,b.position[3]*IN},{b.rotation[1],b.rotation[2],b.rotation[3],b.rotation[4]}
end
function scenarios.fingers_bind()
 local rig=makeRig()
 for _,side in ipairs({1,-1}) do
  local h,hp,hq=handOf(rig,side)
  check(#h.fingers==5,'five fingers')
  for _,f in ipairs(h.fingers) do
   check(#f.chain==3,'three bones a finger')
   local seg=A.FingerPose(f,hp,hq,{0,0,0})
   for k,c in ipairs(f.chain) do
    local b=bone(rig,c.bone:sub(#'ValveBiped.Bip01_'+1))
    for i=1,3 do near(seg[k][i],b.position[i]*IN,1e-6,'bind place of '..c.bone) end
    near(math.abs(A.QMul(seg[k][4],seg[k][5],seg[k][6],seg[k][7],-b.rotation[1],-b.rotation[2],-b.rotation[3],b.rotation[4]) and
     (seg[k][4]*b.rotation[1]+seg[k][5]*b.rotation[2]+seg[k][6]*b.rotation[3]+seg[k][7]*b.rotation[4])),1,1e-6,'bind turn of '..c.bone)
    check(c.mass>0 and c.length>0,'mass and length')
   end
   -- Flexing moves each segment's end towards the palm (the thumb across it).
   local n=A.Palm(rig,side)
   local flexed=A.FingerPose(f,hp,hq,{20,20,20})
   local straight=A.FingerPose(f,hp,hq,{0,0,0})
   local tip=flexed[3] local was=straight[3]
   check((tip[8]-was[8])*n[1]+(tip[9]-was[9])*n[2]+(tip[10]-was[10])*n[3]>0,'finger '..f.index..' flexes towards the palm')
  end
 end
end
-- Without gravity a finger settles on its resting angles; wrist extension curls it (tenodesis), flexion opens it.
local function settle(f,hp,hq,ext,sup,g,seconds)
 local theta,omega,targets={0,0,0},{0,0,0},{}
 A.FingerTargets(f,ext,sup,targets)
 for _=1,math.floor(seconds*240) do A.FingerStep(f,hp,hq,theta,omega,targets,g[1],g[2],g[3],1,1/240) end
 return theta,targets
end
function scenarios.fingers_rest()
 -- The four fingers' relaxed angles average Su 2005's at a neutral wrist (MCP 45, PIP 44.5, DIP 21.5).
 for k,su in ipairs({45,44.5,21.5}) do
  local sum=0 for f=2,5 do sum=sum+A.FINGER_DATA[f].rest[k] end
  near(sum/4,su,.5,'relaxed joint '..k..' averages Su 2005\'s')
 end
 local rig=makeRig()
 local h,hp,hq=handOf(rig,1)
 for _,f in ipairs(h.fingers) do
  local theta,targets=settle(f,hp,hq,0,0,{0,0,0},2)
  for k=1,3 do near(theta[k],targets[k],.5,'finger '..f.index..' joint '..k..' at rest') end
  local open=settle(f,hp,hq,-60,0,{0,0,0},2) local curled=settle(f,hp,hq,60,0,{0,0,0},2)
  if f.index>0 then
   near(curled[1]-open[1],.30*120,1,'MCP follows the wrist') near(curled[2]-open[2],.43*120,1,'PIP follows the wrist')
   near(curled[3]-open[3],.16*120,1,'DIP follows the wrist')
  end
  for k,c in ipairs(f.chain) do check(curled[k]<=c.hi-c.bindFlex+1e-6 and open[k]>=c.lo-c.bindFlex-1e-6,'within the limits') end
 end
end
-- Gravity: a hand palm down lets its fingers sag into flexion, palm up into extension; a few degrees, not tens.
function scenarios.fingers_gravity()
 local rig=makeRig()
 local h,hp,hq=handOf(rig,1)
 local n=A.Palm(rig,1)
 -- g pulls along the palm's normal (palm down) or against it (palm up), 9.81 m/s2.
 for _,f in ipairs(h.fingers) do
  local none=settle(f,hp,hq,0,0,{0,0,0},3)
  local down=settle(f,hp,hq,0,0,{n[1]*9.81,n[2]*9.81,n[3]*9.81},3)
  local up=settle(f,hp,hq,0,0,{-n[1]*9.81,-n[2]*9.81,-n[3]*9.81},3)
  check(down[1]>none[1] and up[1]<none[1],'finger '..f.index..' sags with gravity: '..down[1]..' '..none[1]..' '..up[1])
  check(down[1]-up[1]<40,'finger '..f.index..' sags a little, not tens of degrees: '..(down[1]-up[1]))
 end
end
-- A surface across a segment turns it out of the surface, by about the angle that puts its end on it.
function scenarios.fingers_contact()
 local rig=makeRig()
 local h,hp,hq=handOf(rig,1)
 local f=h.fingers[3]
 local seg=A.FingerPose(f,hp,hq,{30,30,30})
 local s=seg[1]
 -- A surface the segment's far half is inside, tilted against the segment and against where flexing moves its end.
 local c=f.chain[1]
 local ax,ay,az=A.QRot(s[4],s[5],s[6],s[7],c.axis[1],c.axis[2],c.axis[3])
 local dx,dy,dz=s[8]-s[1],s[9]-s[2],s[10]-s[3]
 local vx,vy,vz=A.Norm(A.Cross(ax,ay,az,dx,dy,dz)) local ux,uy,uz=A.Norm(dx,dy,dz)
 local nx,ny,nz=A.Norm(-vx-.7*ux,-vy-.7*uy,-vz-.7*uz)
 local turn=A.ContactCorrection(seg,f,1,.5,nx,ny,nz)
 check(turn<0,'the surface pushes the finger open: '..turn)
 local fixed=A.FingerPose(f,hp,hq,{30+turn,30,30})
 local e=fixed[1] local mx,my,mz=(s[1]+s[8])*.5,(s[2]+s[9])*.5,(s[3]+s[10])*.5
 local depth=(e[8]-mx)*nx+(e[9]-my)*ny+(e[10]-mz)*nz
 check(depth>-.002,'the end is out of the surface (within 2 mm): '..depth)
 -- Tilted the other way the finger is pushed into flexion.
 local px,py,pz=A.Norm(vx-.7*ux,vy-.7*uy,vz-.7*uz)
 check(A.ContactCorrection(seg,f,1,.5,px,py,pz)>0,'pushed the other way, it curls')
 -- A surface the segment does not reach into changes nothing.
 check(A.ContactCorrection(seg,f,1,1,nx,ny,nz)==0,'no depth, no turn')
end

-- What the importer leaves in a rig (rig.cpp fitRig): every finger bone's X runs to the next joint, but the last bone of each
-- finger keeps the reference skeleton's axes, the same numbers in every character whatever her hand looks like.
local REFERENCE_ENDS={
 L={[0]={-.0474,.5451,.0481,.8358},{.6661,.3578,-.4229,.4992},{-.6060,-.3613,.3663,-.6067},{-.4822,-.4582,.4130,-.6223},{-.4426,-.4087,.2609,-.7545}},
 R={[0]={.1308,.7827,-.1853,.5798},{-.4214,.5035,.6633,.3592},{-.3656,.6102,.6017,.3627},{-.4122,.6216,.4829,.4589},{-.2616,.7524,.4455,.4087}},
}
-- A rig as the importer makes one, with a thumb of its own (degrees; lengths in units of the palm's): up, how far its base bone stands
-- off the palm's plane towards the palm; out, how far it is spread from the hand's length; at, where it begins (along, towards the
-- thumb's side, towards the palm); bend, how far its middle joint is modelled bent (negative: back).
local function importedRig(thumb)
 local rig=makeRig() rig.key=nil
 for _,s in ipairs({'L','R'}) do
  local n,r,d=A.Palm(rig,s=='L' and 1 or -1)
  local wrist=bone(rig,s..'_Hand').position local size=2.1
  local function hand(along,out,palm) return {d[1]*along+r[1]*out+n[1]*palm,d[2]*along+r[2]*out+n[2]*palm,d[3]*along+r[3]*out+n[3]*palm} end
  local up,out=thumb.up*RAD,thumb.out*RAD
  local d0=hand(math.cos(up)*math.cos(out),math.cos(up)*math.sin(out),math.sin(up))
  -- Its pad faces across the hand: that is the way its middle joint is bent, or back.
  local pad=unit(sub(hand(0,-1,0),mul(d0,dot(d0,hand(0,-1,0)))))
  local d1=unit(add(mul(d0,math.cos(thumb.bend*RAD)),mul(pad,math.sin(thumb.bend*RAD))))
  local p0=add(wrist,mul(hand(thumb.at[1],thumb.at[2],thumb.at[3]),size)) local p1=add(p0,mul(d0,.42*size)) local p2=add(p1,mul(d1,.36*size))
  for k,q in ipairs({{'',p0,d0},{'1',p1,d1},{'2',p2,d1}}) do local b=bone(rig,s..'_Finger0'..q[1]) b.position=q[2] b.rotation=basis(q[3],n) end
  for f=0,4 do bone(rig,s..'_Finger'..f..'2').rotation={A.QNorm(unpack(REFERENCE_ENDS[s][f]))} end
 end
 return rig
end
local THUMBS={}
for _,up in ipairs({0,25,50}) do for _,out in ipairs({15,35,70}) do for _,bend in ipairs({-10,0,35}) do for _,at in ipairs({{.1,.25,.1},{-.1,.35,0},{.3,.12,.2}}) do
 THUMBS[#THUMBS+1]={up=up,out=out,bend=bend,at=at}
end end end end
-- How far the joint before segment v is bent, by where v points against the segment before it (prev) and where that one's pad faces:
-- degrees towards the pad (negative: back), and beside it.
local function bent(prev,pad,v) local side=cross(prev,pad) return math.atan2(dot(v,pad),dot(v,prev))*DEG,math.asin(math.max(-1,math.min(1,dot(v,side))))*DEG end
-- Where a finger's segments point at turns theta (degrees), and where each one's pad faces, in the hand's own frame and by nothing the
-- code under test says of directions: each is what the bind pose shows, carried along by its bone.
local function standing(rig,side,finger,theta)
 local s=side>0 and 'L' or 'R' local n,r=A.Palm(rig,side)
 local h=bone(rig,s..'_Hand') local hq=h.rotation local hp={h.position[1]*IN,h.position[2]*IN,h.position[3]*IN}
 local b={} for k,x in ipairs({'','1','2'}) do b[k]=bone(rig,s..'_Finger'..finger.index..x) end
 local d0,d1=unit(sub(b[2].position,b[1].position)),unit(sub(b[3].position,b[2].position)) local dirs={d0,d1,d1}
 local seg=A.FingerPose(finger,hp,hq,theta) local out={}
 local to=finger.index==0 and mul(r,-1) or n
 for k=1,3 do
  local pad=unit(sub(to,mul(dirs[k],dot(to,dirs[k])))) local q=b[k].rotation
  local function now(v) local x,y,z=A.QRot(-q[1],-q[2],-q[3],q[4],v[1],v[2],v[3]) return {A.QRot(seg[k][4],seg[k][5],seg[k][6],seg[k][7],x,y,z)} end
  out[k]={now(dirs[k]),now(pad),seg[k]}
 end
 -- The base: how far it has turned from the bind pose towards before the palm and across it.
 local opposed=unit(sub(mul(n,.6),mul(r,.8))) local turn=cross(d0,out[1][1])
 return out,math.atan2(dot(turn,unit(cross(d0,opposed))),dot(d0,out[1][1]))*DEG
end
-- The user's report of 2026-12-24: a lying character's thumb bent backwards. On whatever hand a model has, a relaxed thumb lies a little
-- opposed and a little bent, the way its pad faces, and no state of a driven body's hand turns a joint further back than 15 degrees; and
-- the four fingers' end joints are bent, the index least, the little finger most.
function scenarios.thumbs()
 dofile(folder..'/active_model.lua') local M=mmdhl.active check(M and M.HandTarget,'the driven hands\' states')
 local function names(t) return ('up %d, out %d, bent %d, at %.1f %.2f %.1f'):format(t.up,t.out,t.bend,unpack(t.at)) end
 for _,thumb in ipairs(THUMBS) do
  local rig=importedRig(thumb) local what=names(thumb)
  for _,side in ipairs({1,-1}) do
   local h,hp,hq=handOf(rig,side) local n,r,d=A.Palm(rig,side)
   local f=h.fingers[1] check(f.index==0,'the thumb')
   for way,g in pairs({none={0,0,0},up=mul(n,-9.81),down=mul(n,9.81),thumb=mul(r,-9.81),hanging=mul(d,9.81)}) do
    local theta={0,0,0} local omega,targets={0,0,0},{} A.FingerTargets(f,0,0,targets)
    for _=1,240 do A.FingerStep(f,hp,hq,theta,omega,targets,g[1],g[2],g[3],1,1/120) end
    local s,base=standing(rig,side,f,theta)
    local middle,beside=bent(s[1][1],s[1][2],s[2][1]) local tip,off=bent(s[2][1],s[2][2],s[3][1])
    check(base>5 and base<30,what..', '..way..': the base is turned by '..base)
    check(middle>8 and middle<45,what..', '..way..': the middle joint is bent by '..middle) check(middle>=thumb.bend-5,what..', '..way..': a thumb modelled bent is straightened to '..middle)
    check(tip>8 and tip<30,what..', '..way..': the end joint is bent by '..tip)
    check(math.abs(beside)<12 and math.abs(off)<12,what..', '..way..': a joint bends beside the way the pad faces, by '..beside..' and '..off)
    -- The segment gravity and surfaces are asked for runs down the last phalanx, not down the reference skeleton's axis.
    local e=s[3][3] check(dot(unit({e[8]-e[1],e[9]-e[2],e[10]-e[3]}),s[3][1])>.999,what..': the last segment is somewhere else than the phalanx')
   end
   for state=0,6 do
    local theta={} for k,c in ipairs(f.chain) do theta[k]=M.HandTarget(state,k,c.base or c.rest,c.lo,c.hi,c.bindFlex,0,0) end
    local s,base=standing(rig,side,f,theta) local middle=bent(s[1][1],s[1][2],s[2][1]) local tip=bent(s[2][1],s[2][2],s[3][1])
    local calm=state==M.HAND.relaxed or state==M.HAND.limp
    check(middle-thumb.bend>-35 and middle>=(calm and 8 or -5),what..', state '..state..': the middle joint is bent by '..middle) check(tip>=(calm and 8 or 0),what..', state '..state..': the end joint is bent by '..tip)
    check(base>=(calm and 10 or -5) and base<=25,what..', state '..state..': the base is turned by '..base)
   end
  end
 end
 -- The four fingers: a gentle cascade, their end joints bent by 10 to 25 degrees more than the model has them.
 local rig=importedRig(THUMBS[1])
 for _,side in ipairs({1,-1}) do
  local h=handOf(rig,side) local before=0
  for i=2,5 do
   local f=h.fingers[i] local theta=A.FingerTargets(f,0,0,{}) local s=standing(rig,side,f,theta)
   local middle=bent(s[1][1],s[1][2],s[2][1]) local tip,off=bent(s[2][1],s[2][2],s[3][1])
   check(tip>10 and tip<=25.01 and math.abs(off)<2,'finger '..f.index..': the end joint is bent by '..tip)
   local all=f.chain[1].rest+middle+tip check(all>before+4,'finger '..f.index..' is no more curled ('..all..') than the one before it ('..before..')') before=all
  end
 end
end
-- Whatever the picture rate, a relaxed hand comes to rest, and it rests clear of every joint's limits: a finger held by a limit shows
-- that something in its angles is wrong, and one that swings against it trembles.
function scenarios.fingers_settle()
 local rig=importedRig({up=25,out=35,bend=0,at={.1,.25,.1}})
 for _,side in ipairs({1,-1}) do
  local h,hp,hq=handOf(rig,side) local n,r,d=A.Palm(rig,side)
  for _,f in ipairs(h.fingers) do for _,rate in ipairs({30,60,144}) do for way,g in pairs({up=mul(n,-9.81),down=mul(n,9.81),thumb=mul(r,-9.81),little=mul(r,9.81),hanging=mul(d,9.81),raised=mul(d,-9.81)}) do for _,wrist in ipairs({-30,0,30}) do
   local theta,omega,targets,seg={0,0,0},{0,0,0},{},{} local steps=math.ceil(120/rate) local dt=1/rate/steps
   local lo,hi={1e9,1e9,1e9},{-1e9,-1e9,-1e9}
   A.FingerTargets(f,wrist,wrist,targets)
   for frame=1,rate*3 do for _=1,steps do A.FingerStep(f,hp,hq,theta,omega,targets,g[1],g[2],g[3],1,dt,seg) end
    if frame>rate*2 then for k=1,3 do lo[k]=math.min(lo[k],theta[k]) hi[k]=math.max(hi[k],theta[k]) end end end
   for k,c in ipairs(f.chain) do local what=('finger %d joint %d, %s, wrist %d, %d pictures a second'):format(f.index,k,way,wrist,rate)
    check(hi[k]-lo[k]<.05 and math.abs(omega[k])<1,what..': it still moves by '..hi[k]-lo[k]) check(theta[k]>c.lo-c.bindFlex+1 and theta[k]<c.hi-c.bindFlex-1,what..': it rests against its limit at '..theta[k]) end
  end end end end
 end
end

-- The switch (anatomy.lua with the game's API stubbed) ---------------------------------------------------------------
-- Loads anatomy.lua in one realm and returns the stubbed world. seed: what the game has saved. Without one the switch is
-- off, as its host left it after the defaults had been moved (ADR 0530); {} is a game that has saved nothing.
local function game(realm,seed)
 local w={hooks={},timers={},callbacks={},sent={},torques={},manipulated={},net={}}
 SERVER,CLIENT=realm=='server',realm=='client'
 FCVAR_ARCHIVE,FCVAR_REPLICATED,MASK_SOLID=128,8192,1
 local V={} V.__index=V
 function Vector(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
 function V:DistToSqr(o) return (self.x-o.x)^2+(self.y-o.y)^2+(self.z-o.z)^2 end
 function V:Distance(o) return math.sqrt(self:DistToSqr(o)) end
 V.__mul=function(a,k) return Vector(a.x*k,a.y*k,a.z*k) end
 local AN={} AN.__index=AN
 function Angle(p,y,r) return setmetatable({p=p or 0,y=y or 0,r=r or 0},AN) end
 function IsValid(x) return type(x)=='table' and x.valid~=false end
 function istable(x) return type(x)=='table' end
 function math.Clamp(v,a,b) return math.min(math.max(v,a),b) end
 function math.AngleDifference(a,b) local d=(a-b)%360 if d>180 then d=d-360 end return d end
 function ErrorNoHalt(t) error(t) end
 function RealTime() return w.now or 0 end
 function CurTime() return w.now or 0 end
 function EyePos() return Vector(0,0,0) end
 function LocalPlayer() return {valid=false} end
 engine={TickInterval=function() return 1/66 end}
 local values={sv_gravity='600'}
 for k,v in pairs(seed or {mmdhl_realistic_ragdoll='0',mmdhl_realistic_ragdoll_defaults='3'}) do values[k]=v end
 w.values=values
 -- A change runs its callback; a console command runs a frame later (w.frame).
 local function change(name,value) local old=values[name] values[name]=tostring(value) if w.callbacks[name] and old~=values[name] then w.callbacks[name](name,old,values[name]) end end
 local console={}
 function RunConsoleCommand(name,value) console[#console+1]={name,value} end
 function w.frame() local list=console console={} for _,c in ipairs(list) do change(c[1],c[2]) end return #list end
 local function convar(name) return {GetBool=function() return (tonumber(values[name]) or 0)~=0 end,GetFloat=function() return tonumber(values[name]) or 0 end,GetString=function() return tostring(values[name] or '') end,
  SetString=function(_,v) values[name]=tostring(v) end} end
 function CreateConVar(name,default) values[name]=values[name] or default return convar(name) end
 function CreateClientConVar(name,default) values[name]=values[name] or default return convar(name) end
 function w.setting(name,value) if value==nil then for _,d in ipairs(w.A.SETTINGS) do if d[1]==name then value=d[2] end end end values[name]=tostring(value) end
 function GetConVar(name) return values[name] and convar(name) or nil end
 -- The zero timers: they run a tick later.
 function w.later() local list=w.simple or {} w.simple=nil for _,f in ipairs(list) do f() end return #list end
 function w.set(value) change('mmdhl_realistic_ragdoll',value) w.later() end
 cvars={AddChangeCallback=function(name,f,id) w.callbacks[name]=f end}
 w.commands={} concommand={Add=function(n,f) w.commands[n]=f end}
 hook={Add=function(e,id,f) w.hooks[e]=w.hooks[e] or {} w.hooks[e][id]=f end,Remove=function(e,id) if w.hooks[e] then w.hooks[e][id]=nil end end}
 timer={Create=function(id,_,_,f) w.timers[id]=f end,Remove=function(id) w.timers[id]=nil end,Simple=function(_,f) w.simple=w.simple or {} w.simple[#w.simple+1]=f end}
 util={AddNetworkString=function(n) w.pooled=n end,TraceHull=function() return {Hit=false} end,TraceLine=function() return {Hit=false} end}
 net={Start=function(n) w.message={name=n} end,WriteBool=function(b) w.message.value=b end,Broadcast=function() w.sent[#w.sent+1]=w.message end,
  Receive=function(n,f) w.net[n]=function() f() w.later() end end,ReadBool=function() return w.incoming end}
 function include(path) return dofile(folder..'/'..path:match('mmdhl/(.+)$')) end
 mmdhl={}
 mmdhl.Entities=function() return w.entities or {} end
 mmdhl.IsMMD=function(e) return e.mmd==true end
 mmdhl.GetRig=function(e) return e.rig end
 mmdhl.PresentationSuppressed=function() return false end
 -- Who is here, and the hooks that say so (carrier.lua, ADR 0529).
 mmdhl.Characters=function() local here={} for _,e in ipairs(w.entities or {}) do if IsValid(e) and e.mmd then here[e]={ent=e,kind=e.kind or 'ragdoll'} end end return here end
 function w.tell(event,e) for _,f in pairs(w.hooks['MMDHLCharacter'..event] or {}) do f(e,{ent=e,kind=e.kind or 'ragdoll'}) end w.later() end
 dofile(folder..'/anatomy.lua')
 w.A=mmdhl.anatomy
 return w
end
local function hookCount(w) local n=0 for _,t in pairs(w.hooks) do for id in pairs(t) do if id:find('Anatomy') then n=n+1 end end end return n end
local function timerCount(w) local n=0 for id in pairs(w.timers) do if id:find('Anatomy') then n=n+1 end end return n end
-- A Model Hotloader ragdoll of the synthetic rig at its bind pose, whose bodies record their impulses.
local function ragdoll(w,rig,index)
 local q=bindQ(rig) local e={mmd=true,rig=rig,index=index or 5,manip={},masses={},angles={},asleep={},slept=0,inertia={},damping={},frozen={}}
 local bodies={}
 for i=0,17 do
  local qq=q[i] local p,y,r=A.QuatAngles(qq[1],qq[2],qq[3],qq[4])
  e.masses[i]=MASS[i] e.angles[i]=Angle(p,y,r) e.damping[i]={.8,5}
  -- A body's inertia follows its mass, as SetMass does in the game.
  bodies[i]={GetMass=function() return e.masses[i] end,GetInertia=function() if e.inertia[i] then return e.inertia[i] end local s=.01*e.masses[i]/MASS[i] return Vector(s,s,s) end,
   SetMass=function(_,m) e.masses[i]=m end,SetInertia=function(_,v) e.inertia[i]=v end,
   GetDamping=function() return e.damping[i][1],e.damping[i][2] end,SetDamping=function(_,l,a) e.damping[i]={l,a} end,GetMassCenter=function() return Vector(0,0,0) end,
   IsAsleep=function() return e.asleep[i]==true end,Sleep=function() e.asleep[i]=true e.slept=e.slept+1 end,
   -- What the body touches: e.contacts[i], a list of {Other=<a body>} (ADR 0416).
   GetFrictionSnapshot=function() return e.contacts and e.contacts[i] or {} end,GetEntity=function() return e end,IsMoveable=function() return true end,
   IsMotionEnabled=function() return e.frozen[i]~=true end,GetAngles=function() return e.angles[i] end,GetPos=function() return Vector(0,0,0) end,
   GetVelocity=function() return e.velocity and e.velocity[i] or Vector(0,0,0) end,SetVelocityInstantaneous=function(_,v) e.velocity=e.velocity or {} e.velocity[i]=v e.pushed=(e.pushed or 0)+1 end,
   GetAngleVelocity=function() return e.spin and e.spin[i] or Vector(0,0,0) end,SetAngleVelocityInstantaneous=function(_,v) e.spin=e.spin or {} e.spin[i]=v end,ApplyTorqueCenter=function(_,v) w.torques[#w.torques+1]={i,v,e} end,
   WorldToLocalVector=function(_,v) local a=e.angles[i] local qx,qy,qz,qw=A.AngleQuat(a.p,a.y,a.r) return Vector(A.QRot(-qx,-qy,-qz,qw,v.x,v.y,v.z)) end}
 end
 function e:GetNW2Bool(_,default) return default end
 function e:IsRagdoll() return true end
 function e:EntIndex() return self.index end
 function e:GetPhysicsObjectCount() return 18 end
 function e:GetPhysicsObjectNum(i) return bodies[i] end
 function e:GetClass() return 'prop_ragdoll' end
 function e:GetModel() return 'models/mmd/synthetic/'..tostring(rig.key)..'.mdl' end
 function e:GetPos() return Vector(0,0,0) end
 function e:GetCreationTime() return self.created or -100 end
 function e:DeleteOnRemove(x) self.deletes=self.deletes or {} self.deletes[x]=true end
 function e:DontDeleteOnRemove(x) if self.deletes then self.deletes[x]=nil end end
 local ids={} for k,b in ipairs(rig.bones) do ids[b.name]=k-1 end
 function e:LookupBone(name) return ids[name] end
 function e:GetBoneMatrix(b)
  local bone=rig.bones[b+1] local r=bone.rotation local p,y,rr=A.QuatAngles(r[1],r[2],r[3],r[4])
  return {GetAngles=function() return Angle(p,y,rr) end,GetTranslation=function() return Vector(bone.position[1],bone.position[2],bone.position[3]) end}
 end
 function e:GetManipulateBoneAngles(b) return self.manip[b] or Angle(0,0,0) end
 function e:ManipulateBoneAngles(b,a) self.manip[b]=a w.manipulated[#w.manipulated+1]={b,a} end
 return e
end
function scenarios.switch_server()
 local w=game('server')
 local rig=makeRig() w.entities={ragdoll(w,rig)}
 check(hookCount(w)==0 and timerCount(w)==0,'off: no hook and no timer')
 check(w.A.active==false,'off')
 -- Ticks while off: nothing is pushed.
 for _=1,10 do for _,t in pairs(w.hooks) do for _,f in pairs(t) do f() end end end
 check(#w.torques==0,'off: no impulse')
 w.set('1')
 check(w.A.active==true and w.hooks.Tick and w.hooks.Tick['MMDHL.Anatomy'] and w.hooks.MMDHLCharacterAppeared['MMDHL.Anatomy'] and w.timers['MMDHL.AnatomySweep'],'on: the tick, the word of new ragdolls and the sweep')
 check(#w.sent==1 and w.sent[1].name=='mmdhl_anatomy' and w.sent[1].value==true,'on: the clients are told')
 w.hooks.Tick['MMDHL.Anatomy']()
 check(#w.torques>0,'on: the ragdoll is pushed (Riener and Edrich leave moments at the neutral pose)')
 for _,t in ipairs(w.torques) do local v=t[2] check(v.x==v.x and v.y==v.y and v.z==v.z,'finite') end
 -- A body made lighter in place (the Weight tool): the next sweep plans the ragdoll again from its new masses.
 local ent=w.entities[1]
 local before=w.A.Tracked()[ent] before=before and before.plan
 ent.masses[12]=MASS[12]/10
 w.timers['MMDHL.AnatomySweep']()
 local after=w.A.Tracked()[ent]
 check(before and after and after.plan~=before and math.abs(after.plan.mass[12]-MASS[12]/10)<1e-9,'a mass changed in place: planned again')
 w.timers['MMDHL.AnatomySweep']()
 check(w.A.Tracked()[ent] and w.A.Tracked()[ent].plan==after.plan,'the same masses: the same plan')
 w.hooks.Tick['MMDHL.Anatomy']()
 for _,t in ipairs(w.torques) do local v=t[2] check(v.x==v.x and v.y==v.y and v.z==v.z,'finite after the new plan') end
 w.set('0')
 check(hookCount(w)==0 and timerCount(w)==0,'off again: the hooks and the sweep are gone')
 check(#w.sent==2 and w.sent[2].value==false,'off again: the clients are told')
 check(next(w.A.Tracked())==nil,'off again: nothing tracked')
end
-- The active ragdolls' Tick puts a body down and has the joints take it (active.lua). The game walks an event's table while it calls
-- it, and a hook added then can cost another one its turn or give it two: the joints' own comes a tick later.
function scenarios.taken_inside_a_tick()
 local w=game('server') w.set('1')
 local body=ragdoll(w,makeRig(),7) body.kind='body' body.MMDHLActive=true w.entities={body} w.tell('Appeared',body)
 check(not (w.hooks.Tick and w.hooks.Tick['MMDHL.Anatomy']),'a body the engine drives has the joints\' tick run')
 local during hook.Add('Tick','MMDHL.Active',function() if body.MMDHLActive then body.MMDHLActive=nil w.A.Track(body) during=w.hooks.Tick['MMDHL.Anatomy'] end end)
 w.hooks.Tick['MMDHL.Active']() check(w.A.Tracked()[body],'a body put down is not taken') check(during==nil and w.hooks.Tick['MMDHL.Anatomy']==nil,'a hook was added to the event that runs')
 check(w.later()==1 and w.hooks.Tick['MMDHL.Anatomy'] and w.later()==0,'its joints never begin') w.hooks.Tick['MMDHL.Anatomy']() check(#w.torques>0,'nothing moves it')
 -- Off before the timer has run: nothing begins.
 w.set('0') w.set('1') w.entities={} local other=ragdoll(w,makeRig(),8) w.entities={other} w.A.Track(other) w.A.SetActive(false) w.later()
 check(not w.hooks.Tick['MMDHL.Anatomy'] and timerCount(w)==0,'it began although the joints had gone off')
end
-- A calm release: where an arm overlaps the chest the engine throws it out at 880 units a second (ADR 0530).
function scenarios.calm_release()
 local function frozen(e,on) for i=0,17 do e.frozen[i]=on e.asleep[i]=on end end
 local function pushed(e) e.velocity={} for i=0,17 do e.velocity[i]=Vector(5,0,-9) end e.velocity[2]=Vector(-170,0,-9) e.velocity[9]=Vector(880,0,-9) e.velocity[10]=Vector(5,3,-9) e.spin={[9]=Vector(0,1800,0)} e.pushed=0 end
 local function fastest(e) local m,x,z=0,0,0 for i=0,17 do m=m+e.masses[i] x=x+e.velocity[i].x*e.masses[i] z=z+e.velocity[i].z*e.masses[i] end x,z=x/m,z/m local top=0 for i=0,17 do local v=e.velocity[i] top=math.max(top,math.sqrt((v.x-x)^2+v.y^2+(v.z-z)^2)) end return top,x,z end
 local w=game('server') w.set('1') w.setting('mmdhl_realistic_ragdoll_weights','0')
 local e=ragdoll(w,makeRig(),7) frozen(e,true) w.entities={e} w.tell('Appeared',e) local tick=w.hooks.Tick['MMDHL.Anatomy'] for _=1,5 do tick() end check(not e.pushed,'a frozen one is touched')
 -- Let go of: the push is brought down in the tick it is seen in, and the whole goes on as it did.
 frozen(e,false) tick() pushed(e) local before,x,z=fastest(e) check(before>800,'the push') tick() local top,x2,z2=fastest(e)
 check(top<90 and e.pushed>=2,'an arm is thrown out: '..top) check(math.abs(z2-z)<1 and math.abs(x2-x)<25,'the whole is held back: '..x2-x..' '..z2-z) check(e.spin[9].y<250 and e.spin[9].y>0,'it spins on: '..e.spin[9].y)
 check(e.velocity[0].x==5 and e.velocity[12].x==5,'bodies that are no part of it are touched')
 -- The next step pushes again: again. What is slower than that is a limb that falls: left alone.
 pushed(e) tick() check(fastest(e)<100,'the second push') e.velocity[9]=Vector(200,0,-9) e.velocity[2]=Vector(5,0,-9) e.pushed=0 tick() check(e.pushed==0 and e.velocity[9].x==200,'a falling limb is held back')
 -- A moment later nothing is touched: a shot, a blow.
 for _=1,12 do tick() end pushed(e) tick() check(e.pushed==0 and e.velocity[9].x==880,'it is held back long after its release')
 -- One that rested and is hit is no release.
 frozen(e,false) for i=0,17 do e.asleep[i]=true end tick() for i=0,17 do e.asleep[i]=false end pushed(e) tick() tick() check(e.pushed==0,'one that was hit in its rest is held back')
 -- One that has just been made is calm from the first moment, a copy too; one that has been here and only now becomes one is not.
 w.now=50 local new=ragdoll(w,makeRig(),8) new.created=49.95 w.entities={new} w.tell('Appeared',new) pushed(new) tick=w.hooks.Tick['MMDHL.Anatomy'] tick() check(fastest(new)<90,'a new one\'s arm is thrown out')
 local old=ragdoll(w,makeRig(),9) old.created=20 w.entities={old} w.tell('Appeared',old) pushed(old) tick() check(old.pushed==0,'an old one is held back')
 -- A corpse keeps what killed it, and so does an actor's body.
 for index,kind in ipairs({'corpse','body'}) do local c=ragdoll(w,makeRig(),20+index) c.kind=kind c.created=50 w.entities={c} w.tell('Appeared',c) pushed(c) tick() check(c.pushed==0 and c.velocity[9].x==880,'a '..kind..' is held back') end
 -- A client's own corpses neither.
 w=game('client') w.incoming=true w.net.mmdhl_anatomy() local mine=ragdoll(w,makeRig(),-1) mine.kind='corpse' w.now=1 mine.created=1 w.entities={mine} w.tell('Appeared',mine) pushed(mine) w.hooks.Tick['MMDHL.Anatomy']() check(mine.pushed==0,'a corpse of this screen is held back')
end
function scenarios.switch_client()
 local w=game('client')
 local rig=makeRig()
 local ent=ragdoll(w,rig,7)
 local posed=ragdoll(w,rig,8)
 -- The Finger Poser bent one of this ragdoll's left fingers: that hand is left alone, the other is simulated.
 local leftIndex=posed:LookupBone('ValveBiped.Bip01_L_Finger1') posed.manip[leftIndex]=Angle(0,20,0)
 w.entities={ent,posed}
 check(hookCount(w)==1 and w.hooks.InitPostEntity and w.hooks.InitPostEntity['MMDHL.Anatomy'],'off: only the one-off start hook')
 w.hooks.InitPostEntity['MMDHL.Anatomy']()
 check(hookCount(w)==0 and timerCount(w)==0,'off: the start hook is gone and nothing runs')
 w.incoming=true w.net.mmdhl_anatomy()
 check(w.hooks.Think and w.hooks.Think['MMDHL.AnatomyFingers'] and not (w.hooks.Tick and w.hooks.Tick['MMDHL.Anatomy']),'on: fingers each frame, and no tick without a corpse of this game\'s own')
 for frame=1,30 do w.now=frame/60 w.hooks.Think['MMDHL.AnatomyFingers']() end
 local touched,posedTouched={},false
 for _,m in ipairs(w.manipulated) do touched[m[1]]=true end
 check(next(ent.manip)~=nil,'the fingers are posed')
 check(posed.manip[leftIndex].y==20,'the posed finger keeps its pose')
 for b,a in pairs(posed.manip) do
  local name=rig.bones[b+1].name
  if name:find('L_Finger') and b~=leftIndex then check(a.p==0 and a.y==0 and a.r==0,'the posed hand is left alone: '..name) end
 end
 local right=0 for b in pairs(posed.manip) do if rig.bones[b+1].name:find('R_Finger') then right=right+1 end end
 check(right>0,'the other hand of that ragdoll is simulated')
 -- Server ragdolls (index >= 0) get no joint moments on a client.
 check(next(w.A.Tracked())==nil,'a client simulates no server ragdoll')
 w.incoming=false w.net.mmdhl_anatomy()
 check(hookCount(w)==0,'off again: the hooks are gone')
 for b,a in pairs(ent.manip) do check(a.p==0 and a.y==0 and a.r==0,'off again: every finger put back') end
 check(posed.manip[leftIndex].y==20,'off again: the posed finger is still the Finger Poser\'s')
 -- This player's finger setting: off puts every finger back, on poses them again.
 w.incoming=true w.net.mmdhl_anatomy()
 for frame=31,60 do w.now=frame/60 w.hooks.Think['MMDHL.AnatomyFingers']() end
 check(next(ent.manip)~=nil and (function() for _,a in pairs(ent.manip) do if a.p~=0 or a.y~=0 or a.r~=0 then return true end end end)(),'on again: posed')
 w.setting('mmdhl_realistic_ragdoll_fingers',0)
 w.now=61/60 w.hooks.Think['MMDHL.AnatomyFingers']()
 for _,a in pairs(ent.manip) do check(a.p==0 and a.y==0 and a.r==0,'fingers setting off: every finger put back') end
 w.setting('mmdhl_realistic_ragdoll_fingers',1)
 for frame=62,90 do w.now=frame/60 w.hooks.Think['MMDHL.AnatomyFingers']() end
 check((function() for _,a in pairs(ent.manip) do if a.p~=0 or a.y~=0 or a.r~=0 then return true end end end)(),'fingers setting on again: posed')
end
-- ADR 0529: on, and nothing runs until there is a ragdoll to run it for; nothing again once it is gone.
function scenarios.nobody_here()
 local w=game('server')
 local function running() return (w.hooks.Tick and w.hooks.Tick['MMDHL.Anatomy']~=nil or false),w.timers['MMDHL.AnatomySweep']~=nil,(w.hooks.Think and w.hooks.Think['MMDHL.AnatomyFingers']~=nil or false) end
 local function runs(tick,sweep,fingers,why) local a,b,c=running() check(a==tick and b==sweep and c==fingers,why..': tick '..tostring(a)..', sweep '..tostring(b)..', fingers '..tostring(c)) end
 w.set('1')
 check(w.A.active and hookCount(w)==3 and timerCount(w)==0,'on in an empty map: '..hookCount(w)..' hooks and '..timerCount(w)..' timers')
 for _,event in ipairs({'Appeared','Changed','Gone'}) do check(w.hooks['MMDHLCharacter'..event]['MMDHL.Anatomy'],'it does not hear of '..event) end
 -- An NPC is nothing to it.
 local npc=ragdoll(w,makeRig(),3) npc.kind='npc' function npc:IsRagdoll() return false end
 w.entities={npc} w.tell('Appeared',npc) runs(false,false,false,'an NPC came')
 -- A ragdoll is taken when it is told of, not a second later.
 local ent=ragdoll(w,makeRig()) w.entities={npc,ent} w.tell('Appeared',ent)
 check(w.A.Tracked()[ent],'a new ragdoll is not taken at once') runs(true,true,false,'a ragdoll came')
 w.hooks.Tick['MMDHL.Anatomy']() check(#w.torques>0,'and moved')
 -- It is removed: told of while it is still valid, let go by the tick.
 w.entities={npc} w.tell('Gone',ent) runs(true,true,false,'told of a ragdoll that goes')
 ent.valid=false w.hooks.Tick['MMDHL.Anatomy']() check(next(w.A.Tracked())==nil,'a removed ragdoll is still moved') runs(false,false,false,'the last ragdoll is gone')
 -- One whose character is taken away stays in the map: its bodies get their own weights back.
 local other=ragdoll(w,makeRig(),6) w.entities={other} w.tell('Appeared',other)
 check(w.A.Tracked()[other].weights and other.masses[12]~=MASS[12],'weighed')
 other.mmd=false w.entities={} w.tell('Gone',other)
 check(w.A.Tracked()[other]==nil,'a ragdoll without its character is still moved') near(other.masses[12],MASS[12],1e-9,'its own weight again')
 runs(false,false,false,'nobody is left')
 -- A body the active ragdolls' engine has let go of is taken at once.
 local body=ragdoll(w,makeRig(),7) body.kind='body' body.MMDHLActive=true w.entities={body} w.tell('Appeared',body)
 check(w.A.Tracked()[body]==nil,'an active body is moved twice') runs(false,true,false,'an active body came')
 body.MMDHLActive=nil w.tell('Changed',body) check(w.A.Tracked()[body],'a body that was let go is not taken') runs(true,true,false,'a body was let go')
 w.set('0') check(hookCount(w)==0 and timerCount(w)==0,'off: nothing')
 -- A client: the fingers while a ragdoll is on this screen, the tick for a corpse of its own only; the physical fingers rest too.
 w=game('client') w.hooks.InitPostEntity['MMDHL.Anatomy']()
 local begun,rested=0,0 mmdhl.hands={Holds=function() return false end,Refresh=function() begun=begun+1 end,Stop=function() rested=rested+1 end}
 w.incoming=true w.net.mmdhl_anatomy() check(hookCount(w)==3 and timerCount(w)==0 and begun==0,'on in an empty map: '..hookCount(w)..' hooks and '..timerCount(w)..' timers')
 local shown=ragdoll(w,makeRig(),7) w.entities={shown} w.tell('Appeared',shown) runs(false,true,true,'a ragdoll of the server is here') check(begun==1,'the physical fingers were not asked for')
 w.entities={} w.tell('Gone',shown) runs(false,false,false,'it is gone') check(rested==1,'the physical fingers go on')
 local corpse=ragdoll(w,makeRig(),-1) corpse.kind='corpse' w.entities={corpse} w.tell('Appeared',corpse) runs(true,true,true,'a corpse of this game is here')
 w.entities={} w.tell('Gone',corpse) corpse.valid=false w.hooks.Tick['MMDHL.Anatomy']() runs(false,false,false,'the corpse is gone')
end
-- A ragdoll whose fingers the natives simulate (hands.lua's Holds) gets no relaxed fingers; the others still do.
function scenarios.fingers_physical()
 local stopped=0
 local w=game('client')
 local rig=makeRig()
 local held,other=ragdoll(w,rig,7),ragdoll(w,rig,8)
 w.entities={held,other}
 local refreshed=0
 mmdhl.hands={Holds=function(e) return e==held end,Refresh=function() refreshed=refreshed+1 end,Stop=function() stopped=stopped+1 end}
 w.hooks.InitPostEntity['MMDHL.Anatomy']()
 w.incoming=true w.net.mmdhl_anatomy()
 check(refreshed>=1,'the switch tells hands.lua')
 for frame=1,30 do w.now=frame/60 w.hooks.Think['MMDHL.AnatomyFingers']() end
 check(next(held.manip)==nil,'the natives\' ragdoll: no relaxed fingers')
 check(next(other.manip)~=nil,'another ragdoll: relaxed fingers')
 local before=refreshed
 w.timers['MMDHL.AnatomySweep']()
 check(refreshed==before+1,'each sweep asks hands.lua again')
 w.incoming=false w.net.mmdhl_anatomy()
 check(stopped==1,'off: hands.lua is not told')
end
-- ADR 0437: a server change to any of a ragdoll's bone manipulations (EEER's eyes, the Eye Poser) reaches each client
-- as the entity's whole table and puts every finger back to the server's zero. The hand is posed again at once, also
-- when it rests; a finger the server turned to another angle (the Finger Poser) leaves the hand to that tool until
-- the tool puts every finger back to zero.
local function anyTurned(e) for _,a in pairs(e.manip) do if a.p~=0 or a.y~=0 or a.r~=0 then return true end end return false end
local function serverTable(e,values) for b in pairs(e.manip) do e.manip[b]=Angle(0,0,0) end for b,a in pairs(values or {}) do e.manip[b]=a end end
function scenarios.fingers_wiped()
 local w=game('client')
 local rig=makeRig()
 local ent=ragdoll(w,rig,7)
 w.entities={ent}
 w.hooks.InitPostEntity['MMDHL.Anatomy']()
 w.incoming=true w.net.mmdhl_anatomy()
 local frame=0
 local function frames(n) for _=1,n do frame=frame+1 w.now=frame/60 w.hooks.Think['MMDHL.AnatomyFingers']() end end
 frames(30)
 check(anyTurned(ent),'the fingers are posed')
 -- The server's table, nothing posed there: every finger back at zero.
 serverTable(ent)
 frames(1)
 check(anyTurned(ent),'put back by the server: posed again in the next frame')
 -- A resting hand is not stepped; a server update still gets its fingers posed again.
 frames(600)
 local calls=#w.manipulated frames(5)
 check(#w.manipulated==calls,'a resting hand sets nothing each frame')
 local before={} for b,a in pairs(ent.manip) do before[b]={a.p,a.y,a.r} end
 serverTable(ent)
 frames(1)
 check(#w.manipulated>calls,'the resting hand is set again')
 for b,a in pairs(before) do local now=ent.manip[b] check(now and math.abs(now.p-a[1])+math.abs(now.y-a[2])+math.abs(now.r-a[3])<.2,'the resting hand comes back to its pose') end
 -- The Finger Poser on the server: one finger turned, the rest at zero. The left hand is that tool's.
 local index=ent:LookupBone('ValveBiped.Bip01_L_Finger1')
 local thumbL=ent:LookupBone('ValveBiped.Bip01_L_Finger0')
 serverTable(ent,{[index]=Angle(0,35,0)})
 frames(30)
 check(ent.manip[index].y==35,'the tool\'s finger keeps its pose')
 check(ent.manip[thumbL].p==0 and ent.manip[thumbL].y==0 and ent.manip[thumbL].r==0,'the rest of that hand is left at the tool\'s zero')
 local right=false for b,a in pairs(ent.manip) do if rig.bones[b+1].name:find('R_Finger') and (a.p~=0 or a.y~=0 or a.r~=0) then right=true end end
 check(right,'the other hand is posed again')
 -- The tool lets go (every finger at zero): the hand is this file's again within A.POSED_CHECK.
 serverTable(ent)
 frames(math.ceil((w.A.POSED_CHECK+.1)*60))
 local function leftTurned() for b,a in pairs(ent.manip) do if rig.bones[b+1].name:find('L_Finger') and b~=index and (a.p~=0 or a.y~=0 or a.r~=0) then return true end end return false end
 check(leftTurned(),'the tool let go: the left hand is posed again')
 -- Once the server has a table it sends only the bones it changes (PoC 2026-12-20): the tool turns one finger and the
 -- client's other fingers keep this file's angles. The hand becomes the tool's and this file's angles on its other
 -- bones go back to zero, so the hand shows the tool's pose alone; the right hand is not touched.
 local rightBefore={} for b,a in pairs(ent.manip) do if rig.bones[b+1].name:find('R_Finger') then rightBefore[b]={a.p,a.y,a.r} end end
 ent.manip[index]=Angle(0,35,0)
 -- (Read some times a second in a resting hand; the finger shows the tool's pose from its first frame on.)
 for _=1,math.ceil(w.A.POSED_READ*2*60)+1 do frames(1) check(ent.manip[index].y==35,'the tool\'s finger keeps its pose') end
 check(not leftTurned(),'the rest of the tool\'s hand goes back to zero')
 for b,a in pairs(rightBefore) do local now=ent.manip[b] check(math.abs(now.p-a[1])+math.abs(now.y-a[2])+math.abs(now.r-a[3])<.2,'the other hand keeps its pose') end
 -- The tool puts its finger back to zero: the hand is posed again.
 ent.manip[index]=Angle(0,0,0)
 frames(math.ceil((w.A.POSED_CHECK+.1)*60))
 check(leftTurned(),'the tool\'s finger reset: the left hand is posed again')
 -- Off: every finger this posed is put back.
 w.incoming=false w.net.mmdhl_anatomy()
 check(not anyTurned(ent),'off: every finger put back')
 check(w.A.HandState,'A.HandState is there')
end
-- What a ragdoll that lies still asks the game in every frame, for every player who has the relaxed fingers: each hand where it is and the one bone
-- that was turned furthest, and every bone some times a second. A server's update, which puts all of them back at once, is mended in the very
-- frame all the same (ADR 0437), whichever frame it comes in.
function scenarios.fingers_at_rest()
 local w=game('client',{}) local rig=makeRig() local ent,other=ragdoll(w,rig,7),ragdoll(w,rig,12) w.entities={ent,other}
 w.hooks.InitPostEntity['MMDHL.Anatomy']() w.later() w.tell('Appeared',ent)
 local frame=0 local function frames(n) for _=1,n do frame=frame+1 w.now=frame/120 w.hooks.Think['MMDHL.AnatomyFingers']() end end
 frames(600)
 local asked,one,both=0,0,0 for _,e in ipairs(w.entities) do for _,name in ipairs({'GetBoneMatrix','GetManipulateBoneAngles'}) do local ask=e[name] e[name]=function(...) asked=asked+1 return ask(...) end end end
 local total,set=0,#w.manipulated for _=1,240 do asked=0 frames(1) total=total+asked if asked>60 then both=both+1 elseif asked>30 then one=one+1 end end
 check(total/240/2<8,'a resting ragdoll asks '..total/240/2 ..' questions a frame') check(one>4 and both<one,'two that came to rest together read every bone together: '..both..' times, alone '..one) check(#w.manipulated==set,'a resting hand is set again and again')
 local pose={} for b,a in pairs(ent.manip) do pose[b]={a.p,a.y,a.r} end
 for n=1,40 do
  serverTable(ent) frames(1)
  for b,a in pairs(pose) do local now=ent.manip[b] check(now and math.abs(now.p-a[1])+math.abs(now.y-a[2])+math.abs(now.r-a[3])<.2,'flat fingers are seen after the server\'s update number '..n) end
  frames(n%7)
 end
 -- It moves again: stepped in that frame.
 local moves=#w.manipulated local matrix=ent.GetBoneMatrix local tilt=0 function ent:GetBoneMatrix(b) local m=matrix(self,b) local a=m:GetAngles() return {GetAngles=function() return Angle(a.p+tilt,a.y,a.r) end,GetTranslation=function() return m:GetTranslation() end} end
 frames(20) for _=1,60 do tilt=tilt+1 frames(1) end check(#w.manipulated>moves,'a hand that moves again keeps its fingers still')
 -- And rests again, in another pose: as little as before.
 frames(300) total=0 for _=1,240 do asked=0 frames(1) total=total+asked end check(total/240/2<8,'at rest again it asks '..total/240/2 ..' questions a frame')
end
-- ADR 0436: Fingers touch surfaces is off by default; a player who ran the old default (1, kept in client.vdf) moves
-- to 0 once, and a value set after that stays. The experimental tab shows while asked for or while one of its
-- settings is on.
function scenarios.client_defaults()
 local w=game('client',{mmdhl_realistic_ragdoll_finger_contact='1'})
 check(w.values.mmdhl_realistic_ragdoll_finger_contact=='0','the old default 1 moved to 0')
 check(w.values.mmdhl_realistic_ragdoll_client_defaults=='1','and the move recorded')
 check(w.A.ExperimentalShown()==false,'nothing experimental on: the tab is hidden')
 w=game('client',{mmdhl_realistic_ragdoll_finger_contact='1',mmdhl_realistic_ragdoll_client_defaults='1'})
 check(w.values.mmdhl_realistic_ragdoll_finger_contact=='1','set after the move: it stays')
 check(w.A.ExperimentalShown()==true,'finger contact on: the tab shows')
 w=game('client')
 check(w.values.mmdhl_realistic_ragdoll_finger_contact=='0','a new player: 0')
 check(w.values.mmdhl_experimental_fingers=='0','the tab\'s switch is off by default')
 w.setting('mmdhl_experimental_fingers',1)
 check(w.A.ExperimentalShown()==true,'asked for: the tab shows')
 w.setting('mmdhl_experimental_fingers',0) w.setting('mmdhl_realistic_ragdoll_physical_fingers',1)
 check(w.A.ExperimentalShown()==true,'the host\'s physical fingers on: the tab shows')
 for _,d in ipairs(w.A.SETTINGS) do if d[1]=='mmdhl_realistic_ragdoll_physical_fingers' then check(d[2]=='0','physical fingers off by default') end end
 for _,d in ipairs(w.A.CLIENT_SETTINGS) do if d[1]=='mmdhl_realistic_ragdoll_finger_contact' then check(d[2]=='0','finger contact off by default') end end
 check(w.A.EXPERIMENTAL.mmdhl_realistic_ragdoll_finger_contact and w.A.EXPERIMENTAL.mmdhl_realistic_ragdoll_physical_fingers and not w.A.EXPERIMENTAL.mmdhl_realistic_ragdoll_fingers,'what the experimental tab holds')
end

-- Limpness lets go of the pull inside a joint's range and keeps it at and beyond the ends; 0 is as measured.
function scenarios.limpness()
 local e=A.JOINTS[3].dofs[1] -- the neck's flexion: ends at -45 and 45, 10 N m there
 local m0,mh,m1=A.Moment(e,30),A.Moment(e,30,.5),A.Moment(e,30,1)
 check(math.abs(mh)<math.abs(m0) and math.abs(m1)<.5*math.abs(m0),'inside the range: let go ('..m0..', '..mh..', '..m1..')')
 near(A.Moment(e,30,0),m0,1e-12,'limpness 0: as measured')
 -- (beyond its end the end's own term is whole; the far end's, a few thousandths of a N m there, is let go)
 near(A.Moment(e,55,1),A.Moment(e,55),.01,'beyond the end: whole')
 for _,r in ipairs({0,.5,1}) do for _,t in ipairs({-60,-30,0,20,40,50}) do
  local _,k=A.Moment(e,t,r) local mp=A.Moment(e,t+.01,r) local mm=A.Moment(e,t-.01,r)
  near(k,(mp-mm)/.02,math.max(.02,math.abs(k)*.02),'the slope at '..t..', limpness '..r)
 end end
 -- Riener & Edrich's knee with the hip and ankle neutral: the middle let go, hyperextension still pushed back.
 local rig=makeRig() local p=plan(rig)
 local function knee(K,opts) A.Angles(p,turn(bindQ(rig),13,LEFT,K)) A.Moments(p,opts) local j=p.jointOf[13] return j.moment[j.byId.flex.index] end
 local mid0,mid1=knee(60),knee(60,{limpness=1})
 check(math.abs(mid1)<.3*math.abs(mid0),'knee at 60: the pull let go ('..mid0..' -> '..mid1..')')
 local hyper0,hyper1=knee(-8),knee(-8,{limpness=1})
 check(hyper0>10 and hyper1>.9*hyper0,'knee hyperextended 8: still pushed back ('..hyper0..' -> '..hyper1..')')
end

-- Two-joint muscles: the hamstrings' term follows the knee only as much as the coupling setting says.
function scenarios.coupling()
 local rig=makeRig() local p=plan(rig)
 local function hip(H,K,opts) local q=turn(bindQ(rig),12,LEFT,-H) q=turn(q,13,LEFT,K) A.Angles(p,q) A.Moments(p,opts) local j=p.jointOf[12] return j.moment[j.byId.flex.index] end
 local straight,bent=hip(70,0),hip(70,90)
 check(straight<bent-20,'hip raised 70: a straight knee pulls it back much harder ('..straight..' against '..bent..')')
 near(hip(70,0,{coupling=0}),hip(70,90,{coupling=0}),1e-6,'coupling 0: the knee no longer matters')
end

-- A calf hanging over an edge, the thigh flat (or the hip extended 15), under GMod's gravity with the moments scaled
-- to match (Linlong's calf and foot, 4.75 kg about 0.2 m from the knee; 1.45 m): where it comes to rest. As measured,
-- near the modified Thomas test's knee angle (50 +- 12, Peeler 2008); limper, lower.
function scenarios.edge_calf()
 local rig=makeRig() local p=plan(rig)
 local scale=(1.45/1.75)*(600*.0254/9.81) local g=600*.0254 local mass,lever=4.75,.2
 local function rest(H,r)
  for K=0,140,.5 do
   A.Angles(p,turn(turn(bindQ(rig),12,LEFT,H),13,LEFT,K)) A.Moments(p,{limpness=r})
   local j=p.jointOf[13] local moment=j.moment[j.byId.flex.index]*scale
   if mass*g*lever*math.cos(math.rad(H+K))+moment<0 then return K end
  end
  return 140
 end
 local flat0,ext0,flat50,flat100=rest(0,0),rest(15,0),rest(0,.5),rest(0,1)
 check(flat0>=55 and flat0<=75 and ext0>=40 and ext0<=64,'limpness 0: rests at '..flat0..' (thigh flat) and '..ext0..' (hip extended 15)')
 check(flat50>flat0+5 and flat100>flat50+5,'limper hangs lower: '..flat0..', '..flat50..', '..flat100)
end

-- Stiffness, body parts and damping in the step.
function scenarios.settings_step()
 local rig=makeRig() local p=plan(rig)
 local q=bindQ(rig) local still={} for b=0,17 do still[b]={0,0,0} end
 local function mag(o) return math.sqrt(o[1]^2+o[2]^2+o[3]^2) end
 local function copy(out) local c={} for b=0,17 do c[b]={out[b][1],out[b][2],out[b][3]} end return c end
 local base=copy(A.Step(p,q,still,{},1/66,1.5))
 check(mag(base[13])>0 and mag(base[6])>0,'as measured: the knee and the elbow push at the bind pose')
 local none=A.Step(p,q,still,{},1/66,1.5,nil,{stiffness=0})
 for b=0,17 do check(mag(none[b])<1e-12,'stiffness 0 and still: nothing on body '..b) end
 -- (The joints are applied in turn, ADR 0304: the hips' dampers answer what the lumbar spine did to the pelvis this
 -- tick, so the legs' own pushes are seen with the damping off.)
 local base0=copy(A.Step(p,q,still,{},1/66,1.5,nil,{damping=0}))
 local legs=copy(A.Step(p,q,still,{},1/66,1.5,nil,{legs=0,damping=0}))
 for b=12,17 do check(mag(legs[b])<1e-12,'legs 0: nothing on body '..b) end
 -- (the arms come before the legs in the step's order)
 for _,b in ipairs({5,6,7,9,10,11}) do near(mag(legs[b]),mag(base0[b]),1e-9,'legs 0: the arms as before, body '..b) end
 local spin={} for b=0,17 do spin[b]={0,0,0} end spin[13]={3,0,0}
 local d1=copy(A.Step(p,q,spin,{},1/66,1.5,nil,{damping=1}))
 local d3=copy(A.Step(p,q,spin,{},1/66,1.5,nil,{damping=3}))
 local function diff(a,b) return mag({a[1]-b[1],a[2]-b[2],a[3]-b[3]}) end
 check(diff(d3[13],base[13])>diff(d1[13],base[13]),'a swinging calf: more damping takes more of its swing')
end

-- Rest with two kinds of bodies, and the sleep setting.
function scenarios.rest_groups()
 local w=game('server') local ent=ragdoll(w,makeRig()) w.entities={ent} w.set('1')
 local tick=w.hooks.Tick['MMDHL.Anatomy']
 local function ticks(n,each) for _=1,n do if each then each() end tick() end end
 local hand=ent.angles[7]
 ticks(150,function() hand.y=hand.y+.36 end) -- 12 degrees a half second
 check(ent.slept==18,'a hand still turning a little: put to sleep all the same')
 for i=0,17 do ent.asleep[i]=nil end
 local calf=ent.angles[13]
 ticks(150,function() calf.y=calf.y+.36 end)
 check(ent.slept==18,'a calf sagging as slowly: not put to sleep')
 w.setting('mmdhl_realistic_ragdoll_sleep',0)
 ticks(150)
 check(ent.slept==18,'the sleep setting off: never put to sleep')
 w.setting('mmdhl_realistic_ragdoll_sleep',1)
 ticks(150)
 check(ent.slept==36,'the sleep setting on again: put to sleep')
end

-- The finger curl setting scales the relaxed hand's flexion.
function scenarios.finger_curl()
 local rig=makeRig() local hand=A.SetupHand(rig,1,1.45) check(hand,'hand')
 for _,f in ipairs(hand.fingers) do
  local one,more,none=A.FingerTargets(f,0,0,{}),A.FingerTargets(f,0,0,{},1.5),A.FingerTargets(f,0,0,{},0)
  for k,c in ipairs(f.chain) do
   local straight=math.min(math.max(0,c.lo),c.hi)-c.bindFlex
   near(none[k],straight,1e-9,'curl 0: straight within the limits')
   check(more[k]>=one[k]-1e-9,'curl 150%: at least as curled')
  end
 end
end

-- The joints are passive (ADR 0304): driven round closed loops of the left leg's joints, the moments A.Step pushes
-- with (each along its angle's gradient, A.JointGradients) do no work, with limpness 0 and 100 and the coupling on and
-- off. Before, the same loops took 1-14 J: hip and knee, knee and ankle (Riener & Edrich's cross terms), hip flexion
-- with abduction near 90 and 30, a circle of the thigh held near the end of its rotation (moments along fixed axes).
-- And at the neutral pose each angle's gradient is its degree of freedom's own axis, so a joint near neutral moves as
-- before.
local function rotvec(qx,qy,qz,qw)
 if qw<0 then qx,qy,qz,qw=-qx,-qy,-qz,-qw end
 local s=math.sqrt(qx*qx+qy*qy+qz*qz) if s<1e-12 then return 0,0,0 end
 local a=2*math.atan2(s,qw) return qx/s*a,qy/s*a,qz/s*a
end
local function passiveTorques(p,q,opts)
 A.Angles(p,q) A.Moments(p,opts)
 local out={}
 for _,j in ipairs(p.joints) do
  local g=A.JointGradients(j,q[j.parent],q[j.child]) local tx,ty,tz=0,0,0
  for k=1,#j.dofs do local m=j.moment[k] tx,ty,tz=tx+m*g[k][1],ty+m*g[k][2],tz+m*g[k][3] end
  out[j]={tx,ty,tz}
 end
 return out
end
local function loopWork(p,path,opts)
 local W=0 local prev=path(0) local tp=passiveTorques(p,prev,opts)
 for i=1,720 do
  local q=path(i/720) local tq=passiveTorques(p,q,opts)
  for _,j in ipairs(p.joints) do
   local c0,c1,p0,p1=prev[j.child],q[j.child],prev[j.parent],q[j.parent]
   local cx,cy,cz=rotvec(A.QMul(c1[1],c1[2],c1[3],c1[4],-c0[1],-c0[2],-c0[3],c0[4]))
   local px,py,pz=rotvec(A.QMul(p1[1],p1[2],p1[3],p1[4],-p0[1],-p0[2],-p0[3],p0[4]))
   local t0,t1=tp[j],tq[j]
   W=W+.5*((t0[1]+t1[1])*(cx-px)+(t0[2]+t1[2])*(cy-py)+(t0[3]+t1[3])*(cz-pz))
  end
  prev,tp=q,tq
 end
 return W
end
local function rectangle(f,a0,b0,da,db)
 return function(t)
  local a,b
  if t<.25 then a,b=a0-da+8*da*t,b0-db
  elseif t<.5 then a,b=a0+da,b0-db+8*db*(t-.25)
  elseif t<.75 then a,b=a0+da-8*da*(t-.5),b0+db
  else a,b=a0-da,b0+db-8*db*(t-.75) end
  return f(a,b)
 end
end
function scenarios.passive()
 local rig=makeRig() local p=plan(rig)
 local function hk(H,K) return turn(turn(bindQ(rig),12,LEFT,-H),13,LEFT,K) end
 local function ka(K,Aa) return turn(turn(bindQ(rig),13,LEFT,K),14,LEFT,-Aa) end
 local function flexabd(H,B) return turn(turn(bindQ(rig),12,LEFT,-H),12,FWD,B) end
 local function circle(t)
  local q=bindQ(rig) local qc=q[12] q=turn(q,12,{A.QRot(qc[1],qc[2],qc[3],qc[4],1,0,0)},35)
  local c,s=math.cos(2*math.pi*t),math.sin(2*math.pi*t)
  return turn(q,12,{c*LEFT[1]+s*FWD[1],c*LEFT[2]+s*FWD[2],c*LEFT[3]+s*FWD[3]},-60)
 end
 for _,opts in ipairs({{limpness=0,coupling=1},{limpness=1,coupling=1},{limpness=1,coupling=0}}) do
  local what=' (limpness '..opts.limpness..', coupling '..opts.coupling..')'
  for _,c in ipairs({{0,0},{60,60},{90,90}}) do
   local W=loopWork(p,rectangle(hk,c[1],c[2],15,15),opts) check(math.abs(W)<.02,'hip and knee round '..c[1]..', '..c[2]..': '..W..' J'..what)
  end
  for _,c in ipairs({{0,0},{60,20}}) do
   local W=loopWork(p,rectangle(ka,c[1],c[2],15,15),opts) check(math.abs(W)<.02,'knee and ankle round '..c[1]..', '..c[2]..': '..W..' J'..what)
  end
  local W=loopWork(p,rectangle(flexabd,90,30,15,15),opts) check(math.abs(W)<.02,'hip flexion and abduction round 90, 30: '..W..' J'..what)
  W=loopWork(p,circle,opts) check(math.abs(W)<.02,'a circle of the thigh, its rotation at 35: '..W..' J'..what)
 end
 local q=p.qn -- the neutral pose: the bind pose with the arms hanging down (the A pose's shoulders are 53 degrees out)
 for _,j in ipairs(p.joints) do
  local a,b=q[j.parent],q[j.child] local g=A.JointGradients(j,a,b)
  for k,e in ipairs(j.dofs) do
   -- (a swing's size has no direction at the neutral pose, where its end pushes with nothing: the hip's fold)
   if e.kind~='cone' then
    local ax,ay,az
    if e.kind=='swing' then local x=e.axis ax,ay,az=A.QRot(a[1],a[2],a[3],a[4],x[1],x[2],x[3])
    else ax,ay,az=A.QRot(b[1],b[2],b[3],b[4],e.sign,0,0) end
    local gk=g[k]
    near(gk[1]*ax+gk[2]*ay+gk[3]*az,1,1e-4,j.name..' '..e.id..' at the neutral pose: the gradient is the axis')
    near(gk[1]*gk[1]+gk[2]*gk[2]+gk[3]*gk[3],1,1e-4,j.name..' '..e.id..': of length 1')
   end
  end
 end
end

-- The light joints (ADR 0301): the wrist has no axial turn of its own, so a hand turned 20 degrees about its long axis
-- gets no push about that axis from the step (its build's hard limit holds it; a soft end at 10 degrees pushed a hand
-- the floor held every tick); and the anatomical ranges stop the wrist's deviation and the ankle's inversion and
-- eversion at their soft ends at most.
function scenarios.light_joints()
 local rig=makeRig() local p=plan(rig)
 local still={} for b=0,17 do still[b]={0,0,0} end
 for _,c in ipairs({7,11}) do
  check(p.jointOf[c].byId.twist==nil,'wrist '..c..': no axial turn modelled')
  local q=bindQ(rig) local qc=q[c] local ax={A.QRot(qc[1],qc[2],qc[3],qc[4],1,0,0)}
  q=turn(q,c,ax,20)
  local out=A.Step(p,q,still,{},1/66,1.5)
  local o=out[c] local along=o[1]*ax[1]+o[2]*ax[2]+o[3]*ax[3]
  check(math.abs(along)<1e-9,'wrist '..c..": no push about the hand's long axis ("..along..')')
 end
 check(A.HARD_LIMITS['ValveBiped.Bip01_L_Hand'].y==nil and A.HARD_LIMITS['ValveBiped.Bip01_R_Hand'].y==nil,"the wrist's deviation keeps the build's range")
 -- The ankle's x is eversion on the left and inversion on the right (the table's note); 'inv' is inversion.
 for _,s in ipairs({{'L',14,-1},{'R',17,1}}) do
  local inv=A.JOINTS[s[2]].dofs[3] check(inv.id=='inv',"the ankle's inversion")
  local x=A.HARD_LIMITS['ValveBiped.Bip01_'..s[1]..'_Foot'].x
  local inversion,eversion
  if s[3]<0 then inversion,eversion=-x[1],x[2] else inversion,eversion=x[2],-x[1] end
  check(inversion<=inv.hi and eversion<=-inv.lo,s[1]..' ankle: inversion '..inversion..' and eversion '..eversion..' within the soft ends '..inv.hi..' and '..(-inv.lo))
 end
end

-- The joints are applied in turn (ADR 0304): a light pelvis spinning against its still neighbours (the lumbar spine and
-- both hips, in their stiff regime at limpness 0 with the thighs flexed 100 degrees) is pushed back no harder than it
-- takes to stop it, about each axis. Applied all at once, the three joints each corrected the whole spin.
function scenarios.step_in_turn()
 local rig=makeRig()
 local mass={} for i=0,17 do mass[i]=MASS[i] end mass[0]=.95
 local p=A.Setup(rig,mass) check(p,'setup')
 local q=bindQ(rig) q=turn(q,12,LEFT,-100) q=turn(q,15,LEFT,-100)
 local still={} for b=0,17 do still[b]={0,0,0} end
 local held=A.Step(p,q,still,{},1/66,1.5,nil,{limpness=0}) held={held[0][1],held[0][2],held[0][3]}
 for _,u in ipairs({LEFT,FWD,UP}) do
  local w={} for b=0,17 do w[b]={0,0,0} end
  local spin=6 w[0]={u[1]*spin,u[2]*spin,u[3]*spin}
  local out=A.Step(p,q,w,{},1/66,1.5,nil,{limpness=0})
  -- what the spin adds to the pelvis's impulse (the springs push it the same either way), as a turn of the pelvis
  local back=-((out[0][1]-held[1])*u[1]+(out[0][2]-held[2])*u[2]+(out[0][3]-held[3])*u[3])/p.own[0]
  check(back<=spin*1.2,'about '..table.concat(u,',')..': the pelvis is stopped at most ('..back..' rad/s of '..spin..')')
 end
end

-- A joint's reaction stays on its own two bodies (ADR 0301): legs pushed past their range change the impulses on the
-- legs and the pelvis only, a shoulder's on the arm, its clavicle and the chest only; the impulses add up to nothing;
-- no body is spun past the per-tick cap. (Until ADR 0301 the whole torso shared a hip's reaction, so a hip pulled the
-- shoulders.)
function scenarios.step_reactions()
 local rig=makeRig()
 local mass={} for i=0,17 do mass[i]=MASS[i] end mass[0]=.95
 local p=A.Setup(rig,mass) check(p,'setup')
 local still={} for b=0,17 do still[b]={0,0,0} end
 local function copy(out) local c={} for b=0,17 do c[b]={out[b][1],out[b][2],out[b][3]} end return c end
 local base=copy(A.Step(p,bindQ(rig),still,{},1/66,1.5))
 local function changed(q,what)
  local out=copy(A.Step(p,q,still,{},1/66,1.5))
  local d={} local sx,sy,sz=0,0,0
  for b=0,17 do
   d[b]=math.sqrt((out[b][1]-base[b][1])^2+(out[b][2]-base[b][2])^2+(out[b][3]-base[b][3])^2)
   sx,sy,sz=sx+out[b][1],sy+out[b][2],sz+out[b][3]
   check(math.sqrt(out[b][1]^2+out[b][2]^2+out[b][3]^2)/p.own[b]<=A.MAX_BODY_SPIN+1e-9,what..': body '..b..' within the cap')
  end
  check(math.abs(sx)+math.abs(sy)+math.abs(sz)<1e-9,what..': the impulses add up to nothing')
  return d
 end
 local q=bindQ(rig) q=turn(q,12,FWD,58) q=turn(q,15,FWD,-58) q=turn(q,13,LEFT,-8)
 local d=changed(q,'legs')
 for _,b in ipairs({0,12,13,15}) do check(d[b]>1e-6,'legs: body '..b..' takes its joints\' impulses') end
 for _,b in ipairs({1,2,3,4,5,6,7,8,9,10,11}) do check(d[b]<1e-12,'legs: body '..b..' takes none of the hips\' or the knee\'s reaction ('..d[b]..')') end
 local q2=bindQ(rig) q2=turn(q2,5,FWD,-100)
 d=changed(q2,'shoulder')
 for _,b in ipairs({5,4,2}) do check(d[b]>1e-6,'shoulder: body '..b..' takes the reaction') end
 for _,b in ipairs({0,1,3,8,9,12,15}) do check(d[b]<1e-12,'shoulder: body '..b..' takes none of it ('..d[b]..')') end
end

-- A ragdoll that stays where it is: put to sleep after two still half-second windows, nothing applied while it
-- sleeps, simulated again once something wakes it; one with a body still turning, or one a player holds, is not.
function scenarios.rest()
 local w=game('server')
 local ent=ragdoll(w,makeRig()) w.entities={ent}
 w.set('1')
 local tick=w.hooks.Tick['MMDHL.Anatomy']
 local function ticks(n,each) for _=1,n do if each then each() end tick() end end
 ticks(100)
 check(ent.slept==0 and #w.torques>0,'three still windows: watched and pushed, not asleep yet')
 ticks(40)
 check(ent.slept==18,'four still windows: every body put to sleep ('..ent.slept..')')
 local pushed=#w.torques
 ticks(30)
 check(#w.torques==pushed,'asleep: nothing applied')
 for i=0,17 do ent.asleep[i]=nil end
 ticks(1)
 check(#w.torques>pushed,'woken: pushed again')
 -- The left foot keeps turning, a degree a tick: never still.
 local foot=ent.angles[14]
 ticks(150,function() foot.y=foot.y+1 end)
 check(ent.slept==18,'a body still turning: not put to sleep')
 -- Held by a player: never put to sleep, and still pushed.
 function ent:IsPlayerHolding() return true end
 pushed=#w.torques
 ticks(150)
 check(ent.slept==18 and #w.torques>pushed,'held: pushed and not put to sleep')
 ent.IsPlayerHolding=nil
 ticks(30)
 check(ent.slept==18,'just let go: not put to sleep where it was held')
 ticks(110)
 check(ent.slept==36,'let go and still for four windows: put to sleep')
end

-- What the muscles of a character that is awake want (the life layer, life_body.lua, ADR 0532) goes into the joints' step.
function scenarios.muscles()
 local w=game('server') local ent=ragdoll(w,makeRig()) w.entities={ent}
 dofile(folder..'/life_body.lua') local B=mmdhl.life.body
 local wish,asked=nil,0
 mmdhl.life.Muscles=function(e) asked=asked+1 check(e==ent,'asked for this ragdoll') return wish end
 local weight=100 mmdhl.life.Number=function(name) check(name=='weight','only the weight is read: '..name) return weight end
 for i=0,17 do local b=ent:GetPhysicsObjectNum(i) local wakes=0 b.Wake=function() ent.asleep[i]=nil ent.woken=(ent.woken or 0)+1 end end
 w.set('1')
 local tick=w.hooks.Tick['MMDHL.Anatomy']
 local function ticks(n) for _=1,n do tick() end end
 local function pull(body) local t=0 for i=#w.torques,math.max(1,#w.torques-17),-1 do local x=w.torques[i] if x[1]==body then t=t+math.sqrt(x[2].x^2+x[2].y^2+x[2].z^2) end end return t end
 ticks(1) local passive=pull(6)
 -- An elbow that wants to bend: both its bodies are pushed, and none of it counts as rest.
 local b=B.New() B.Play(b,0,'guard',{give=1}) B.Step(b,.6) wish=b
 ticks(1) check(pull(6)>passive*1.5 or pull(6)>passive+.01,'the forearm is pulled: '..pull(6)..' against '..passive)
 ticks(400) check(ent.slept==0,'who pulls is not at rest ('..ent.slept..')')
 -- She wants nothing any more: she comes to rest as she always did, and stays there.
 wish=nil ticks(150) check(ent.slept==18,'and at rest again: '..ent.slept) local pushed=#w.torques ticks(20) check(#w.torques==pushed,'asleep: nothing applied')
 -- Asleep, a wish wakes all of her.
 wish=b ent.woken=0 ticks(1) check(ent.woken==18 and #w.torques>pushed,'a wish wakes her') check(asked>500,'asked each step')
 -- A wish that stands keeps nobody awake: she goes to sleep with it, and wakes when it changes.
 do local now,s=0,B.New() local pose='sit' mmdhl.life.Muscles=function() now=now+.015 B.Play(s,now,pose,{give=.8}) return B.Step(s,now) and s or nil end
  local slept=ent.slept for i=0,17 do ent.asleep[i]=nil end ticks(40) check(ent.slept==slept,'not at once') ticks(300) check(ent.slept==slept+18 and s.stands,'asleep, her back straight: '..ent.slept-slept) local pushed=#w.torques ticks(50) check(#w.torques==pushed,'and nothing is pushed')
  ent.woken=0 pose='guard' ticks(12) check(ent.woken>=18 and #w.torques>pushed,'she lifts her arms: awake') end
 mmdhl.life.Muscles=function(e) asked=asked+1 check(e==ent,'asked for this ragdoll') return wish end wish=nil ticks(200)
 -- Let go of while a muscle pulls (a calm release, ADR 0530): the engine's push is brought down as ever, the muscles wait for it
 -- and then come from nothing. One that is let go of asleep is woken by her wish, and pulls after the calm.
 do local was=ent.kind ent.kind='ragdoll' local st=w.A.Tracked()[ent] st.own=true
  local function let(asleep) for i=0,17 do ent.frozen[i]=true ent.asleep[i]=true end ticks(3) for i=0,17 do ent.frozen[i]=false ent.asleep[i]=asleep or nil end end
  wish=nil let() ticks(1) local alone=pull(6) wish=b
  let() ent.velocity={} for i=0,17 do ent.velocity[i]=Vector(5,0,-9) end ent.velocity[2]=Vector(-170,0,-9) ent.velocity[9]=Vector(880,0,-9) ent.spin={[9]=Vector(0,1800,0)} ent.pushed=0 ticks(1)
  check(ent.pushed>=1 and ent.velocity[9].x<150,'the arm flies out while she pulls: '..ent.velocity[9].x) near(b.ease,0,1e-9,'the muscles wait') ent.velocity={} ent.spin={}
  ticks(1) near(pull(6),alone,math.max(.02,alone*.25),'nothing on top of the push') ticks(14) check(b.ease>0 and b.ease<.4,'they come from nothing: '..b.ease) ticks(30) check(b.ease==1 and (pull(6)>alone*1.5 or pull(6)>alone+.01),'and are whole again: '..alone..' to '..pull(6))
  ent.woken=0 let(true) ent.woken=0 ticks(1) check(ent.woken==18,'let go of asleep, her wish wakes her') ticks(60) check(b.ease==1 and st.calm==nil,'and she pulls after the calm')
  wish=nil ent.kind=was st.own=false for i=0,17 do ent.asleep[i]=true end ent.slept=18 end
 -- Without the life layer the joints are what they were.
 for i=0,17 do ent.asleep[i]=nil end mmdhl.life=nil ticks(200) check(ent.slept==36,'no layer: as before')
 -- What ragdolls weigh is a setting of the layer's.
 mmdhl.life={Muscles=function() end,Number=function() return weight end} weight=150
 local heavy=ragdoll(w,makeRig(),6) w.entities[2]=heavy w.A.Track(heavy) local sum,own=0,0 for i=0,17 do sum=sum+heavy.masses[i] own=own+MASS[i] end near(sum,own*1.5,1e-6,'half as heavy again')
 mmdhl.life=nil
end

-- An elbow is a hinge: bent to the side by the game's joint it is brought back, and in its own plane nothing changes.
function scenarios.elbow_side()
 local rig=makeRig() local p=plan(rig) local L,F=p.frame.L,p.frame.F
 local function neutral() local q={} for i=0,17 do local a=p.qn[i] q[i]={a[1],a[2],a[3],a[4]} end return q end
 for _,body in ipairs({6,10}) do
  near(angleOf(p,bindQ(rig),body,'side'),0,.01,'the bind pose is straight')
  local bent=turn(neutral(),body,L,-90) near(angleOf(p,bent,body,'flex'),90,1,'bent as an elbow bends') near(angleOf(p,bent,body,'side'),0,1,'and not to the side')
  for _,way in ipairs({40,-40}) do
   local q=turn(neutral(),body,F,way) near(math.abs(angleOf(p,q,body,'side')),40,1,'to the side')
   A.Moments(p,{limpness=.5}) local j=p.jointOf[body] local e=j.byId.side local m,a=j.moment[e.index],j.angle[e.index]
   check(m*a<0 and math.abs(m)>50 and math.abs(m)<400,'brought back: '..m..' N m at '..a..' degrees')
  end
  local q=turn(neutral(),body,F,5) A.Angles(p,q) A.Moments(p,{limpness=.5}) local j=p.jointOf[body] check(math.abs(j.moment[j.byId.side.index])<8,'a few degrees are nothing')
 end
end

-- High heels: the foot's own shape (its hull) gives the bind pose's plantarflexion, wherever the toe bone sits.
function scenarios.heel()
 local function heelOf(pose) local r=makeRig(pose) return A.Heel(r,A.Frame(r)) end
 near(heelOf(),0,1e-9,'a flat foot has no heel')
 near(heelOf({toe='ball'}),0,1e-9,'a flat foot with its toe bone at the ball has none either (its foot bone points 11 degrees further down)')
 near(heelOf({heel=25}),25,.01,'a heel of 25 degrees')
 near(heelOf({heel=25,toe='ball'}),25,.01,'the same with the toe bone at the ball')
 near(heelOf({heel=2}),0,1e-9,'a heel within three degrees of flat reads flat')
 near(heelOf({heel=45,ankle=7}),A.HEEL_MAX,1e-9,'a heel past the limit is held at it')
 local h,why=heelOf({heel=70})
 check(h==0 and why,'a foot too steep to be one is not read ('..tostring(why)..')')
 -- Misplaced bones: the foot is not read, and nothing changes.
 h,why=heelOf({heel=25,toe='behind'})
 check(h==0 and why=='the toe bone is not on the foot','a toe bone behind the ankle: not read ('..tostring(why)..')')
 h,why=heelOf({heel=25,toe='past'})
 check(h==0 and why=='the toe bone is not on the foot','a toe bone past the foot\'s tip: not read ('..tostring(why)..')')
 h,why=heelOf({heel=25,nohull=true})
 check(h==0 and why=='the foot has no body','no foot hulls: not read ('..tostring(why)..')')
 -- One foot misplaced or marked for review: the other foot's reading for both; two readings: the smaller.
 near(heelOf({heel=25,toe={L='behind'}}),25,.01,'the right foot read for both')
 near(heelOf({heel=25,review={R=true}}),25,.01,'the left foot read for both')
 near(heelOf({heel={L=25,R=10}}),10,.01,'two readings: the smaller')
 -- The plan reads the bind pose as that plantarflexion.
 local heel=makeRig({heel=25})
 local p=plan(heel)
 near(p.heel[14],25,.01,'the plan keeps the heel')
 near(angleOf(p,bindQ(heel),14,'flex'),-25,.6,'the left foot at its bind pose reads 25 degrees of plantarflexion')
 near(angleOf(p,bindQ(heel),17,'flex'),-25,.6,'and the right')
 local flat=makeRig()
 near(angleOf(plan(flat),bindQ(flat),14,'flex'),0,.6,'a flat foot at its bind pose reads 0')
end

-- Body weights: de Leva's segment shares of the ragdoll's own total mass, inertias and next to no damping while on;
-- the bodies' own values back when the setting or the switch goes off.
-- Real body weights are on for everybody since ADR 0530: what somebody set in the ragdoll editor stays all the same, value by value.
function scenarios.weights_edited()
 local total=0 for i=0,17 do total=total+MASS[i] end
 local B='ValveBiped.Bip01_'
 -- The bodies as the carrier gives them; edit: what the editor's profile holds and what the ragdoll then has.
 local function weighed(profile,change)
  local w=game('server') local rig=makeRig() rig.physicsOverrides=profile local e=ragdoll(w,rig) if change then change(e) end w.entities={e}
  local was={} for i=0,17 do local I=e:GetPhysicsObjectNum(i):GetInertia() was[i]={mass=e.masses[i],inertia=I,damping={e.damping[i][1],e.damping[i][2]}} end
  w.set('1') check(w.A.Tracked()[e] and w.A.Tracked()[e].weights,'not weighed') return e,was,w
 end
 local plain,_,wA=weighed(nil) local limits=weighed({schema=1,bodies={[B..'L_Foot']={limits={z={-25,55,0}}},[B..'R_Hand']={surfaceprop='rubber'}}})
 for i=0,17 do near(limits.masses[i],plain.masses[i],1e-9,'joint ranges and a surface change the weight of body '..i) near(limits.damping[i][2],plain.damping[i][2],1e-9,'or its damping') end
 -- Heavy hands, a trunk that turns slowly and falls slowly, a calf that is hard to turn.
 local e,was=weighed({schema=1,bodies={[B..'L_Hand']={massBias=6},[B..'Spine4']={damping=4,rotdamping=60},[B..'R_Calf']={inertia=40}}},function(e) e.masses[7]=6 e.damping[2]={4,60} e.inertia[16]=Vector(.4,.5,.6) end)
 near(e.masses[7],6,1e-9,'the hand\'s own weight') local sum,left,shares=0,0,0 for i=0,17 do sum=sum+e.masses[i] if i~=7 then left=left+was[i].mass shares=shares+A.SEGMENTS[i].mass end end
 near(sum,left+6,1e-6,'the total weight') for _,i in ipairs({0,2,12,16}) do near(e.masses[i],left*A.SEGMENTS[i].mass/shares,1e-6,'the others share what is left: body '..i) end
 near(e.damping[2][1],4,1e-9,'the chest\'s own damping') near(e.damping[2][2],60,1e-9,'the chest\'s own rotational damping') near(e.damping[1][1],plain.damping[1][1],1e-9,'the next body\'s damping') near(e.damping[1][2],plain.damping[1][2],1e-9,'and rotational damping')
 local f=e.masses[16]/was[16].mass near(e.inertia[16].x,.4*f,1e-9,'the calf\'s own inertia, for the weight it has now') near(e.inertia[16].z,.6*f,1e-9,'on every axis') check(math.abs(e.inertia[13].x/e.masses[13]-e.inertia[16].x/e.masses[16])>1e-4,'the other calf has it too')
 -- A Feel preset turns every body's rotational damping: that stays, the weights are real ones.
 local bodies={} for i=0,17 do bodies[B..A.BODIES[i]]={rotdamping=20} end e=weighed({schema=1,bodies=bodies},function(e) for i=0,17 do e.damping[i]={.8,20} end end)
 for i=0,17 do near(e.damping[i][2],20,1e-9,'a Feel preset\'s damping on body '..i) near(e.masses[i],plain.masses[i],1e-9,'a real weight on body '..i) near(e.damping[i][1],plain.damping[i][1],1e-9,'the damping that it does not turn, on body '..i) end
 -- Every weight set, and weights by volume: no body's weight is touched, their inertias are real ones.
 for i=0,17 do bodies[B..A.BODIES[i]]={massBias=3} end
 for _,profile in ipairs({{schema=1,bodies=bodies},{schema=1,massMode='volume'}}) do e,was=weighed(profile) for i=0,17 do near(e.masses[i],was[i].mass,1e-9,'the weight of body '..i..' that the editor gave') check(e.inertia[i] and e.inertia[i].x>0 and e.inertia[i].x==e.inertia[i].x,'its inertia') end end
 -- Off: all as the carrier had it.
 local w e,was,w=weighed({schema=1,bodies={[B..'L_Hand']={massBias=6}}},function(e) e.masses[7]=6 end) w.set('0') for i=0,17 do near(e.masses[i],was[i].mass,1e-9,'off: body '..i) near(e.damping[i][2],was[i].damping[2],1e-9,'and its damping') end
end
function scenarios.weights()
 local w=game('server') local ent=ragdoll(w,makeRig()) w.entities={ent}
 local total,shares=0,0 for i=0,17 do total=total+MASS[i] shares=shares+A.SEGMENTS[i].mass end
 local wA=w.A
 -- With the setting off the joints alone leave the bodies as they are.
 w.setting('mmdhl_realistic_ragdoll_weights',0) w.set('1')
 check(not w.A.Tracked()[ent].weights,'off: not weighed')
 for i=0,17 do near(ent.masses[i],MASS[i],1e-9,'off: body '..i..' keeps its mass') end
 -- On by default (ADR 0530).
 w.setting('mmdhl_realistic_ragdoll_weights',nil) w.timers['MMDHL.AnatomySweep']()
 check(w.A.Tracked()[ent] and w.A.Tracked()[ent].weights,'on by default: weighed')
 local sum=0 for i=0,17 do sum=sum+ent.masses[i] end
 near(sum,total,1e-6,'the total mass is kept')
 near(ent.masses[12]/total,A.SEGMENTS[12].mass/shares,1e-6,'a thigh gets its share')
 near(ent.masses[0]/total,A.SEGMENTS[0].mass/shares,1e-6,'the pelvis gets the lower trunk\'s share')
 for i=0,17 do
  local I=ent.inertia[i] check(I and I.x>0,'an inertia on body '..i)
  -- The head, hands and feet keep the carrier's damping (the stub's 0.8 and 5) when it is the larger (ADR 0301).
  local light=wA.LIGHT[i]
  near(ent.damping[i][1],light and .8 or wA.WEIGHT_LINEAR_DAMPING,1e-9,'the body damping on body '..i) near(ent.damping[i][2],light and 5 or wA.WEIGHT_ANGULAR_DAMPING,1e-9,'and angular')
  if light then for _,c in ipairs({'x','y','z'}) do check(I[c]>=.01*ent.masses[i]/MASS[i]-1e-12,'light body '..i..' keeps at least the carrier\'s inertia per kilogram') end end
  -- Every body turns like a real segment of its size: at least a centimetre's radius of gyration, and the trunk's
  -- from its length in the stature, not from the spine bones a unit apart (PoC run 16: the pelvis spun up and blew
  -- the ragdoll apart).
  local m=ent.masses[i]*wA.WEIGHT_INERTIA
  for _,c in ipairs({'x','y','z'}) do check(I[c]>=m*1e-4,'body '..i..' turns like a segment ('..c..' '..I[c]..')') end
 end
 local pelvis=ent.inertia[0]
 for _,c in ipairs({'x','y','z'}) do check(pelvis[c]>=ent.masses[0]*wA.WEIGHT_INERTIA*.003,'the pelvis turns like a lower trunk ('..c..' '..pelvis[c]..')') end
 near(ent.masses[4]/total,A.SEGMENTS[4].mass/shares,1e-6,'the shoulder girdle gets its share')
 check(ent.masses[4]>ent.masses[2]/5,'the shoulder girdle is not far lighter than the chest')
 local I=ent.inertia[12] local small=math.min(I.x,I.y,I.z) local large=math.max(I.x,I.y,I.z)
 check(small<large*.4,'a thigh turns far more easily about its length than across it')
 w.setting('mmdhl_realistic_ragdoll_weights',0) w.timers['MMDHL.AnatomySweep']()
 for i=0,17 do near(ent.masses[i],MASS[i],1e-9,'off: body '..i..' has its own mass again') near(ent.damping[i][1],.8,1e-9,'and its own damping') end
 w.setting('mmdhl_realistic_ragdoll_weights',1) w.timers['MMDHL.AnatomySweep']()
 near(ent.masses[12]/total,A.SEGMENTS[12].mass/shares,1e-6,'on again: weighed again')
 w.set('0')
 for i=0,17 do near(ent.masses[i],MASS[i],1e-9,'the switch off: body '..i..' has its own mass again') end
end

-- Whoever hangs by a limb: the bodies from there to the trunk have the carrier's own mass while it bears her, and a real one's after it.
function scenarios.bears()
 local w=game('server') local e=ragdoll(w,makeRig()) w.entities={e} w.set('1') local st=w.A.Tracked()[e] check(st and st.weights,'weighed')
 local real,turns={},{} for i=0,17 do real[i]=e.masses[i] turns[i]=e.inertia[i].x end check(real[7]<MASS[7]*.9 and real[6]<MASS[6],'a real hand is light: '..real[7])
 local function step() w.hooks.Tick['MMDHL.Anatomy']() end
 local function has(limb,what) local on={} for _,b in ipairs(limb) do on[b]=true end
  for i=0,17 do near(e.masses[i],on[i] and math.max(MASS[i],real[i]) or real[i],1e-9,what..': body '..i) if not on[i] then near(e.inertia[i].x,turns[i],1e-9,what..': how body '..i..' turns') end end
  near(st.plan.mass[7],e.masses[7],1e-9,what..': and the joints know') end
 step() has({},'at large')
 e.frozen[7]=true step() has({7,6,5,4},'hanging by a frozen hand') local plan=st.plan step() check(st.plan==plan,'once, not every tick') e.frozen[7]=nil step() has({},'let go')
 e.MMDHLGrabbed=14 step() has({14,13,12},'a foot in the beam') e.MMDHLGrabbed=nil step() has({},'dropped') e.MMDHLGrabbed=2 step() has({},'held by the chest')
 e.MMDHLGrabbed=nil e.frozen[7],e.frozen[0]=true,true step() has({},'frozen at the hips as well') e.frozen[0]=nil step() has({7,6,5,4},'and by the hand alone') e.frozen[7]=nil step()
 -- Tied to something: the sweep finds out.
 local tied=true constraint={HasConstraints=function() return tied end} e.Constraints={{}} w.timers['MMDHL.AnatomySweep']() step() for _,i in ipairs({3,7,11,14,17}) do near(e.masses[i],math.max(MASS[i],real[i]),1e-9,'tied: body '..i) end for i=0,2 do near(e.masses[i],real[i],1e-9,'tied: the trunk') end
 tied=false w.timers['MMDHL.AnatomySweep']() step() has({},'untied') constraint=nil
 -- Twice as heavy (the life layer's slider): so is the arm that bears her. What the editor set stays.
 mmdhl.life={Number=function() return 200 end} w.A.Unweigh(e,st) w.A.Weigh(e,st) e.frozen[7]=true step() near(e.masses[7],2*MASS[7],1e-9,'twice as heavy') near(e.masses[0],2*real[0],1e-6,'all of her') e.frozen[7]=nil step() near(e.masses[7],2*real[7],1e-6,'and a real hand again') mmdhl.life=nil
 -- Switched off while she hangs: everything as the carrier had it.
 e.frozen[7]=true step() w.set('0') for i=0,17 do near(e.masses[i],MASS[i],1e-9,'off: body '..i) end
end
-- The report command: each ragdoll moved, its heel or why its feet read as flat, and its body weights.
function scenarios.report()
 local w=game('server')
 local heeled,misplaced=makeRig({heel=20}),makeRig({heel=20,toe='behind'}) misplaced.key='synthetic-b'
 w.entities={ragdoll(w,heeled),ragdoll(w,misplaced,6)}
 w.setting('mmdhl_realistic_ragdoll_weights',1)
 w.set('1')
 local out={} local old=print print=function(s) out[#out+1]=s end
 local ok,err=pcall(w.commands.mmdhl_realistic_ragdoll_report,nil)
 print=old check(ok,tostring(err))
 local text=table.concat(out,'\n')
 check(#out==2,'one line a ragdoll: '..text)
 check(text:find('point 20 degrees down',1,true),'the heel is reported: '..text)
 check(text:find('feet read as flat: the toe bone is not on the foot',1,true),'and why feet were read as flat: '..text)
 check(select(2,text:gsub('body weights on',''))==2,'and the weights: '..text)
 w.set('0')
 out={} print=function(s) out[#out+1]=s end
 ok,err=pcall(w.commands.mmdhl_realistic_ragdoll_report,nil)
 print=old check(ok and #out==1 and out[1]:find('no ragdoll',1,true),'off: nothing moved ('..tostring(out[1])..')')
end

-- The defaults of ADR 0530 (the joints on, limpness 50, real body weights, anatomical ranges) and their one move: what a
-- game saved of the old ones moves once, whatever was set otherwise or is set after it stays.
function scenarios.defaults_migration()
 local names={'mmdhl_realistic_ragdoll','mmdhl_realistic_ragdoll_limpness','mmdhl_realistic_ragdoll_weights','mmdhl_realistic_ragdoll_limits','mmdhl_realistic_ragdoll_defaults'}
 local function saved(on,limpness,weights,limits,version) local t={} for i,v in pairs({on,limpness,weights,limits,version}) do t[names[i]]=v or nil end return t end
 local function start(realm,seed) local w=game(realm,seed) local before=w.A.active w.frame() return w,before end
 local function has(w,on,limpness,weights,limits,why)
  for i,want in ipairs({on,limpness,weights,limits,'3'}) do check(tonumber(w.values[names[i]])==tonumber(want),why..': '..names[i]..' is '..tostring(w.values[names[i]])..' instead of '..want) end
  check(w.A.active==(tonumber(on)~=0),why..': the joints are '..(w.A.active and 'on' or 'off'))
 end
 local w,before=start('server',{}) has(w,'1','50','1','1','a game that saved nothing') check(before,'its joints are on from the start') check(#w.sent==0,'nobody has to be told')
 -- What version 2 saved, whether somebody had been on the page or not: moved once, and the clients are told.
 w,before=start('server',saved('0','100','0','0','2')) has(w,'1','50','1','1','version 2 with its defaults') check(not before and #w.sent==1 and w.sent[1].value==true,'the clients are not told')
 w=start('server',saved('0','100.000000','0.0','0','2')) has(w,'1','50','1','1','values a slider saved')
 w=start('server',saved('1','70','0','0','2')) has(w,'1','70','1','1','a limpness of the host\'s own')
 w=start('server',saved('0','0','1','0','2')) has(w,'1','0','1','1','limpness 0 is no old default')
 -- Games that never ran version 2: round one's (limpness 0 was not saved then) and round two's 50.
 w=start('server',saved('0','50','0','0',nil)) has(w,'1','50','1','1','round two\'s limpness')
 w=start('server',saved('0','100','0',nil,'0')) has(w,'1','50','1','1','no version, and a setting the game does not know yet')
 -- The user's own game: nothing changes but the version.
 w=start('server',saved('1','50','1','1','2')) has(w,'1','50','1','1','a host who has them so already') check(#w.sent==0,'their clients are told of nothing')
 -- After the move every choice stays, also the old defaults themselves.
 w,before=start('server',saved('0','100','0','0','3')) has(w,'0','100','0','0','chosen after the move') check(not before and w.frame()==0,'something waits to change it')
 -- A client changes no setting of the server's, whatever it has saved.
 w=game('client',saved('0','100','0','0','2')) check(w.frame()==0 and w.values[names[1]]=='0' and w.values[names[2]]=='100' and w.values[names[5]]=='2','a client moves the server\'s settings')
 -- What Restore Defaults gives (anatomy_ui.lua reads A.SETTINGS).
 local given={} for _,d in ipairs(w.A.SETTINGS) do given[d[1]:sub(#'mmdhl_realistic_ragdoll_'+1)]=d[2] end
 for name,value in pairs({limpness='50',stiffness='100',damping='100',coupling='100',legs='100',arms='100',trunk='100',weights='1',limits='1',sleep='1',physical_fingers='0'}) do check(given[name]==value,'Restore Defaults puts '..name..' to '..tostring(given[name])) end
 -- What stays experimental stays off.
 w=start('server',{}) check(w.values.mmdhl_realistic_ragdoll_physical_fingers=='0','the physical fingers are on') check(w.values.mmdhl_realistic_ragdoll_sleep=='1' and w.values.mmdhl_realistic_ragdoll_stiffness=='100' and w.values.mmdhl_realistic_ragdoll_damping=='100' and w.values.mmdhl_realistic_ragdoll_coupling=='100','another default moved')
 local o=w.A.Options() check(o.limpness==.5 and o.weights==true and o.sleep==true and o.coupling==1,'the step is not given the defaults')
 -- And a setting the game has lost altogether counts as its default.
 for _,name in ipairs(names) do w.values[name]=nil end o=w.A.Options() check(w.A.Options().limpness==.5 and o.weights==true and w.A.SpawnPhysics({}).bodies~=nil,'a lost setting counts as an old default')
end

-- Anatomical hard joint ranges (ADR 0299): every range holds SCMI's, the layered profile is one the build accepts, the
-- player's own limits win, taking the layer off gives the profile back, and the axes mean what the table says on the
-- synthetic rig's legs (built with the importer's frames: x along the limb, z to the character's left).
function scenarios.hard_limits()
 local P=mmdhl.physics or dofile(folder..'/physics_profile.lua')
 P=mmdhl.physics
 local index={} for i=0,17 do index['ValveBiped.Bip01_'..A.BODIES[i]]=i end
 local count=0
 for name,axes in pairs(A.HARD_LIMITS) do
  local i=index[name] check(i and i>0,'a carrier body with a joint: '..name)
  for axis,r in pairs(axes) do
   local d=P.DEFAULTS[i].limits[axis]
   check(r[1]<r[2] and r[1]>=-180 and r[2]<=180,name..' '..axis..': a range within the schema')
   check(r[1]<=d[1] and r[2]>=d[2],name..' '..axis..': holds SCMI\'s '..d[1]..'..'..d[2])
   check(r[1]<d[1] or r[2]>d[2],name..' '..axis..': wider than SCMI\'s, or it would be left out')
   count=count+1
  end
 end
 check(count>=25,'the table covers the legs, arms, neck and spine ('..count..' axes)')
 local layered=A.WithHardLimits(nil)
 check(layered.schema==1 and layered.bodies['ValveBiped.Bip01_L_Foot'].limits.z[2]==55,'a profile from nothing')
 check(#P.CheckPhysics(layered)==0,'the build accepts it (P.CheckPhysics mirrors native canonicalPhysics)')
 local own={schema=1,surfaceprop='rubber',bodies={['ValveBiped.Bip01_L_Foot']={limits={z={-10,10,0}},massBias=2}}}
 local both=A.WithHardLimits(own)
 local foot=both.bodies['ValveBiped.Bip01_L_Foot']
 check(foot.limits.z[1]==-10 and foot.limits.z[2]==10,'the player\'s own limit wins')
 check(foot.limits.x[1]==-35 and foot.massBias==2 and both.surfaceprop=='rubber','the rest added, the player\'s other values kept')
 check(own.bodies['ValveBiped.Bip01_L_Foot'].limits.x==nil,'the player\'s table is not changed')
 check(#P.CheckPhysics(both)==0,'and the build accepts that too')
 local back=A.WithoutHardLimits(both)
 check(back.surfaceprop=='rubber' and back.bodies['ValveBiped.Bip01_L_Foot'].limits.z[2]==10 and back.bodies['ValveBiped.Bip01_L_Foot'].limits.x==nil,'taking the layer off keeps the player\'s own')
 check(back.bodies['ValveBiped.Bip01_L_Thigh']==nil,'and leaves no body the player did not set')
 check(next(A.WithoutHardLimits(A.WithHardLimits(nil)))==nil,'nothing of the player\'s own: an empty profile')
 check(next(A.WithoutHardLimits({}))==nil and A.WithoutHardLimits(nil)==nil,'empty stays empty')
 -- The axes: each body turned 10 degrees about its own +axis, the plan's reading of its joint.
 local rig=makeRig() local p=plan(rig)
 local function moved(child,k,id)
  local q=bindQ(rig) local qc=q[child] local loc={0,0,0,math.cos(math.rad(5))} loc[k]=math.sin(math.rad(5))
  local wx,wy,wz,ww=A.QMul(qc[1],qc[2],qc[3],qc[4],loc[1],loc[2],loc[3],loc[4])
  local R={A.QMul(wx,wy,wz,ww,-qc[1],-qc[2],-qc[3],qc[4])}
  for b in pairs(A.Subtree(child)) do local o=q[b] q[b]={A.QNorm(A.QMul(R[1],R[2],R[3],R[4],o[1],o[2],o[3],o[4]))} end
  return angleOf(p,q,child,id)
 end
 check(moved(13,3,'flex')>8 and moved(16,3,'flex')>8,'the knee\'s z+ is flexion')
 check(moved(14,3,'flex')<-8 and moved(17,3,'flex')<-8,'the ankle\'s z+ is plantarflexion')
 check(moved(12,3,'flex')<-8 and moved(15,3,'flex')<-8,'the hip\'s z+ is extension')
 check(moved(12,2,'abd')<-8 and moved(15,2,'abd')>8,'the hip\'s y+ is adduction on the left, abduction on the right')
end

-- The spawn's profile: untouched (the same table) unless the joints and the setting are both on; then the layer, for
-- ragdolls only.
function scenarios.spawn_physics()
 local w=game('server')
 local own={schema=1,bodies={['ValveBiped.Bip01_L_Foot']={limits={z={-10,10,0}}}}}
 local A2=w.A
 check(w.values.mmdhl_realistic_ragdoll_limits=='1','the ranges are not on by default') w.setting('mmdhl_realistic_ragdoll_limits',0)
 check(A2.SpawnPhysics({physicsOverrides=own,role='ragdoll'})==own,'switched off: the same table')
 w.setting('mmdhl_realistic_ragdoll_limits',1)
 check(A2.SpawnPhysics({physicsOverrides=own,role='ragdoll'})==own,'the setting on, the joints off: the same table')
 w.setting('mmdhl_realistic_ragdoll_limits',0) w.set('1')
 check(A2.SpawnPhysics({physicsOverrides=own,role='ragdoll'})==own,'the joints on, the setting off: the same table')
 check(A2.SpawnPhysics({role='ragdoll'})==nil,'and no profile stays none')
 w.setting('mmdhl_realistic_ragdoll_limits',1)
 local got=A2.SpawnPhysics({physicsOverrides=own,role='ragdoll'})
 check(got~=own and got.bodies['ValveBiped.Bip01_L_Foot'].limits.z[2]==10 and got.bodies['ValveBiped.Bip01_L_Calf'].limits.z[2]==150,'both on: the layer, the player\'s limit kept')
 local none=A2.SpawnPhysics({})
 check(none and none.bodies['ValveBiped.Bip01_L_Thigh'].limits.z[1]==-130,'a spawn without a role is a ragdoll')
 check(A2.SpawnPhysics({physicsOverrides=own,role='npc'})==own and A2.SpawnPhysics({physicsOverrides=own,role='player'})==own,'NPCs and players keep theirs')
 mmdhl.active={active=true}
 for _,role in ipairs({'citizen','combine'}) do
  local profile=A2.SpawnPhysics({physicsOverrides=own,role=role})
  near(profile.bodies['ValveBiped.Bip01_L_Calf'].limits.z[2],got.bodies['ValveBiped.Bip01_L_Calf'].limits.z[2],0,'same knee stop')
  near(profile.bodies['ValveBiped.Bip01_L_Foot'].limits.z[1],-10,0,'keep authored foot limit')
 end
 check(A2.SpawnPhysics({physicsOverrides=own,role='player'})==own,'player models keep their own range')
 mmdhl.active.active=false
 check(A2.SpawnPhysics({physicsOverrides=own,role='citizen'})==own,'ordinary NPCs retain their selected profile')
 w.set('0')
 check(A2.SpawnPhysics({physicsOverrides=own,role='ragdoll'})==own,'switched off again: the same table')
end

-- Rest while a body is frozen (a ragdoll hanging from it): six still windows, not four.
function scenarios.rest_hanging()
 local w=game('server') local ent=ragdoll(w,makeRig()) w.entities={ent}
 ent.frozen[2]=true
 w.set('1')
 local tick=w.hooks.Tick['MMDHL.Anatomy']
 for _=1,170 do tick() end
 check(ent.slept==0,'hanging, five still windows: not asleep yet')
 for _=1,40 do tick() end
 check(ent.slept==18,'hanging, six still windows: put to sleep')
end

-- ADR 0416: a ragdoll that has come to rest is not put to sleep alone while another awake body touches it (the engine
-- woke it in its next step and kicked both: two stacked ragdolls kicked each other awake every 2-3 s for good); the
-- ragdolls that touch and have all come to rest are put to sleep in the same tick.
function scenarios.rest_together()
 local w=game('server')
 local a,b=ragdoll(w,makeRig(),5),ragdoll(w,makeRig(),6) w.entities={a,b}
 -- A lies on the world (static), B lies on A: A's chest touches B's pelvis and B's pelvis A's chest.
 local world={GetEntity=function() return {valid=false} end,IsMoveable=function() return false end,IsMotionEnabled=function() return false end,IsAsleep=function() return false end}
 a.contacts={[0]={{Other=world}},[2]={{Other=b:GetPhysicsObjectNum(0)},{Other=world}}}
 b.contacts={[0]={{Other=a:GetPhysicsObjectNum(2)}}}
 w.set('1')
 local tick=w.hooks.Tick['MMDHL.Anatomy']
 local An=w.A
 local function ticks(n,each) for _=1,n do if each then each() end tick() end end
 local function pushedOn(e,from) for k=from+1,#w.torques do if w.torques[k][3]==e then return true end end return false end
 -- B's left foot keeps turning (B has not come to rest) while A lies still under it.
 local foot=b.angles[14]
 ticks(200,function() foot.y=foot.y+1 end)
 check(a.slept==0 and b.slept==0,'A still under B, which moves: A not put to sleep alone ('..a.slept..', '..b.slept..')')
 check(An.Tracked()[a].ready,'A has come to rest and waits')
 local before=#w.torques
 ticks(1,function() foot.y=foot.y+1 end)
 check(pushedOn(a,before),'while A waits its joints stay on')
 -- B stops: once it has come to rest too, both are put to sleep in the same tick.
 local together=false
 for _=1,200 do
  local slept=a.slept+b.slept
  tick()
  if a.slept+b.slept>slept then together=a.slept==18 and b.slept==18 break end
 end
 check(together,'both put to sleep in one tick ('..a.slept..', '..b.slept..')')
 check(An.Tracked()[a].settled and An.Tracked()[b].settled,'both settled')
 before=#w.torques
 ticks(5)
 check(#w.torques==before,'asleep: nothing applied')
 -- Woken; an awake prop that is not a ragdoll lies on A, and B, no longer touching it, moves: A waits until the
 -- prop sleeps, then is put to sleep alone.
 for i=0,17 do a.asleep[i]=nil b.asleep[i]=nil end
 local propAsleep=false
 local prop={GetEntity=function() return {valid=true} end,IsMoveable=function() return true end,IsMotionEnabled=function() return true end,IsAsleep=function() return propAsleep end}
 a.contacts={[0]={{Other=world}},[5]={{Other=prop}}} b.contacts=nil
 local head=b.angles[3]
 ticks(200,function() head.y=head.y+1 end)
 check(a.slept==18,'an awake prop on A: A not put to sleep ('..a.slept..')')
 propAsleep=true
 ticks(An.REST_EVERY+1,function() head.y=head.y+1 end)
 check(a.slept==36 and b.slept==18,'the prop asleep: A put to sleep, B still moving ('..a.slept..', '..b.slept..')')
 -- Frozen and sleeping bodies do not count as awake: A alone again.
 ticks(2,function() head.y=head.y+1 end)
 for i=0,17 do a.asleep[i]=nil end
 local frozenBody={GetEntity=function() return {valid=true} end,IsMoveable=function() return true end,IsMotionEnabled=function() return false end,IsAsleep=function() return false end}
 a.contacts={[0]={{Other=world}},[5]={{Other=frozenBody}},[6]={{Other=prop}}}
 ticks(150,function() head.y=head.y+1 end)
 check(a.slept==54,'only the world, a frozen body and a sleeping prop touch A: put to sleep ('..a.slept..')')
 -- B held by a player on A: B never comes to rest, and A waits under it.
 ticks(2)
 for i=0,17 do a.asleep[i]=nil end
 a.contacts={[2]={{Other=b:GetPhysicsObjectNum(0)}}} b.contacts={[0]={{Other=a:GetPhysicsObjectNum(2)}}}
 function b:IsPlayerHolding() return true end
 ticks(300)
 check(a.slept==54 and b.slept==18,'B held on A: neither put to sleep ('..a.slept..', '..b.slept..')')
 -- Let go, B comes to rest and both are put to sleep together.
 b.IsPlayerHolding=nil
 ticks(200)
 check(a.slept==72 and b.slept==36,'B let go and still: both put to sleep ('..a.slept..', '..b.slept..')')
end

-- ADR 0306: on the server the joints act inside the engine's physics step, through a motion controller that a hidden
-- entity owns (one per ragdoll), and give each body the speed change the impulses before each tick gave it.
local function driverGame(w)
 local registered={} w.created,w.registered={},registered
 SIM_NOTHING,SIM_LOCAL_ACCELERATION,MOVETYPE_NONE,TRANSMIT_NEVER=0,1,0,0
 scripted_ents={Register=function(t,name) registered[name]=t end}
 ents={Create=function(name)
  local t=registered[name] if not t then return {valid=false} end
  local e=setmetatable({valid=true,attached={},class=name},{__index=t})
  function e:SetPos(p) self.pos=p end
  function e:Spawn() self.spawned=true if self.Initialize then self:Initialize() end end
  function e:SetModel(m) self.model=m end
  function e:SetNoDraw(b) self.nodraw=b end
  function e:SetNotSolid(b) self.notsolid=b end
  function e:SetMoveType() end
  function e:DrawShadow() end
  function e:StartMotionController() self.controller=true end
  function e:AddToMotionController(p) check(self.controller,'the controller is started before it takes bodies') self.attached[#self.attached+1]=p end
  function e:Remove() self.valid=false end
  w.created[#w.created+1]=e
  return e
 end,FindByClass=function(name) local r={} for _,e in ipairs(w.created) do if e.class==name and e.valid then r[#r+1]=e end end return r end}
end
function scenarios.driver()
 -- The impulses before each tick for the same ragdoll in the same pose (no entity can be made in this game).
 local w0=game('server') local e0=ragdoll(w0,makeRig()) w0.entities={e0}
 w0.set('1')
 check(w0.A.Tracked()[e0] and w0.A.Tracked()[e0].driver==nil,'no entity can be made: the impulses before each tick')
 w0.hooks.Tick['MMDHL.Anatomy']()
 local torque={} for _,t in ipairs(w0.torques) do torque[t[1]]=t[2] end
 check(next(torque)~=nil,'the impulses before each tick push the ragdoll')
 -- The server's game with its entities.
 local w=game('server') driverGame(w)
 local errors={} ErrorNoHalt=function(t) errors[#errors+1]=t end
 local ent=ragdoll(w,makeRig()) w.entities={ent}
 local wA=w.A
 check(next(w.registered)==nil and #w.created==0,'off: no entity class and no entity')
 w.set('1')
 local st=wA.Tracked()[ent] local d=st and st.driver
 check(d and d.valid and d.spawned and d.class==wA.DRIVER_CLASS and w.registered[wA.DRIVER_CLASS],'on: a driver for the ragdoll')
 check(d.controller and #d.attached==18,'its controller takes the 18 bodies ('..#d.attached..')')
 for i=0,17 do check(d.attached[i+1]==ent:GetPhysicsObjectNum(i),'body '..i..' taken in order') end
 check(ent.deletes and ent.deletes[d],'the driver goes with the ragdoll')
 local class=w.registered[wA.DRIVER_CLASS]
 check(d.nodraw and d.notsolid and d:UpdateTransmitState()==TRANSMIT_NEVER and class.DoNotDuplicate and class.DisableDuplicator and not class.Spawnable,
  'hidden, not solid, never sent to a client, copied or spawned from a menu')
 local steps=0 local step=wA.Step wA.Step=function(...) steps=steps+1 return step(...) end
 local dt=1/66
 local function physicsStep()
  local r={} for i=0,17 do local a,l,kind=d:PhysicsSimulate(ent:GetPhysicsObjectNum(i),dt) r[i]={a=a,l=l,kind=kind} end return r
 end
 local r=physicsStep()
 for i=0,17 do check(r[i].kind==SIM_NOTHING,'before the first tick: nothing for body '..i) end
 check(steps==0,'before the first tick: no step')
 w.hooks.Tick['MMDHL.Anatomy']()
 check(#w.torques==0,'the tick gives no impulse')
 check(st.apply==true,'the tick lets the step apply')
 r=physicsStep()
 check(steps==1,'one step for the 18 bodies of a physics step ('..steps..')')
 -- Each body gets the speed change the impulse gave it: the impulse in the body's frame over its inertia.
 local pushed=0
 for i=0,17 do
  local L=torque[i]
  if L then
   pushed=pushed+1
   check(r[i].kind==SIM_LOCAL_ACCELERATION,'body '..i..' is pushed')
   local p=ent:GetPhysicsObjectNum(i) local I=p:GetInertia() local Ll=p:WorldToLocalVector(L) local a=r[i].a
   for _,c in ipairs({'x','y','z'}) do near(a[c]*dt*I[c],Ll[c],1e-9*(1+math.abs(Ll[c])),'body '..i..' '..c) end
   check(r[i].l.x==0 and r[i].l.y==0 and r[i].l.z==0,'no linear push on body '..i)
  else check(r[i].kind==SIM_NOTHING,'body '..i..' is not pushed either way') end
 end
 check(pushed>0,'bodies pushed')
 r=physicsStep()
 check(steps==2,'the next physics step: the next step ('..steps..')')
 -- A frozen body gets nothing.
 ent.frozen[13]=true
 w.hooks.Tick['MMDHL.Anatomy']() r=physicsStep()
 check(r[13].kind==SIM_NOTHING,'a frozen body: nothing')
 ent.frozen[13]=nil
 -- A ragdoll asleep: the tick stops the step; woken, it steps again.
 for i=0,17 do ent.asleep[i]=true end
 w.hooks.Tick['MMDHL.Anatomy']()
 local before=steps r=physicsStep()
 check(steps==before,'asleep: no step')
 for i=0,17 do check(r[i].kind==SIM_NOTHING,'asleep: nothing for body '..i) end
 for i=0,17 do ent.asleep[i]=nil end
 w.hooks.Tick['MMDHL.Anatomy']() r=physicsStep()
 check(steps==before+1,'woken: stepped again')
 -- A step that fails: nothing for any body and no error out of the engine's call; the tick lets the ragdoll go with
 -- one message and removes its driver.
 local body=ent:GetPhysicsObjectNum(5) local inertia=body.GetInertia body.GetInertia=function() error('broken') end
 r=physicsStep()
 for i=0,17 do check(r[i].kind==SIM_NOTHING,'failed: nothing for body '..i) end
 check(st.failed,'failed: recorded')
 w.hooks.Tick['MMDHL.Anatomy']()
 check(#errors==1 and wA.Tracked()[ent]==nil and not d.valid and ent.MMDHLAnatomyFailed,'failed: one message, let go, the driver removed')
 body.GetInertia=inertia
 -- A driver removed by a cleanup: the ragdoll is let go, and the sweep takes it again with a new driver.
 local ent2=ragdoll(w,makeRig(),7) w.entities={ent2}
 w.timers['MMDHL.AnatomySweep']() w.later()
 local d2=wA.Tracked()[ent2] and wA.Tracked()[ent2].driver
 check(d2 and d2.valid and d2~=d,'another ragdoll: its own driver')
 d2.valid=false
 w.hooks.Tick['MMDHL.Anatomy']()
 check(wA.Tracked()[ent2]==nil,'its driver removed: let go')
 w.timers['MMDHL.AnatomySweep']() w.later()
 local d3=wA.Tracked()[ent2] and wA.Tracked()[ent2].driver
 check(d3 and d3.valid and d3~=d2,'taken again with a new driver')
 -- Taken over (active.lua lets go with A.Untrack) and the switch off: the driver goes.
 wA.Untrack(ent2)
 check(not d3.valid and not ent2.deletes[d3],'let go: the driver removed')
 w.timers['MMDHL.AnatomySweep']()
 local d4=wA.Tracked()[ent2] and wA.Tracked()[ent2].driver
 check(d4 and d4.valid,'taken again')
 w.set('0')
 check(not d4.valid and next(wA.Tracked())==nil,'the switch off: the driver removed')
 check(#w.created==4,'one driver each time ('..#w.created..')')
 -- A driver nothing tracks (the file loaded again by Lua's refresh): removed when the joints go on, before the ragdoll
 -- gets its own.
 local orphan=ents.Create(wA.DRIVER_CLASS) orphan:Spawn()
 w.set('1')
 local d5=wA.Tracked()[ent2] and wA.Tracked()[ent2].driver
 check(not orphan.valid and d5 and d5.valid and d5~=orphan,'an orphaned driver removed, the ragdoll given its own')
 check(#ents.FindByClass(wA.DRIVER_CLASS)==1,'one driver in the map')
 w.set('0')
end

return (function()
 local run=scenarios[scenario]
 check(run,'unknown scenario')
 run()
 print('PASS '..scenario)
end)()
