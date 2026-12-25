-- Active ragdolls (ADR 0303): the data and the arithmetic, free of the game's API, so
-- tools/tests/hotloader_active_harness.lua runs it under LuaJIT. active.lua applies it in the game.
--
-- The engine is Delirium Physics, run by the module nldelirium (the package's delirium-physics part): a body of 21
-- parts with a motor on every joint, whose behaviours (balance, stagger, catching a fall, a shot's reaction) set the
-- motors sixty times a second. It moves the body with its own physics and the carrier's ragdoll follows. A Model
-- Hotloader carrier is an 18-body ValveBiped skeleton: this file says which bone is which part, lays a rig out for
-- the engine, turns the game's damage into the engine's hits, and decides when a body is handed back.
-- Lengths are inches and angles degrees, as the game has them; body i (0..17) is PhysObj i, as in anatomy_model.lua.
mmdhl=mmdhl or {}
local M=mmdhl.active or {} mmdhl.active=M
M.MODEL_VERSION=1
local sqrt,atan2,abs,max,min,sin,cos,floor=math.sqrt,math.atan2,math.abs,math.max,math.min,math.sin,math.cos,math.floor
local RAD,DEG=math.pi/180,180/math.pi

M.BODIES={[0]='Pelvis','Spine1','Spine4','Head1','L_Clavicle','L_UpperArm','L_Forearm','L_Hand','R_Clavicle','R_UpperArm','R_Forearm','R_Hand','L_Thigh','L_Calf','L_Foot','R_Thigh','R_Calf','R_Foot'}
-- The engine's parts: 0 the hips; 1-3 the left thigh, shin, foot; 4-6 the right; 7-10 the spine from the hips up
-- (10 the chest); 11 the neck; 12 the head; 13-16 the left collarbone, upper arm, forearm, hand; 17-20 the right.
-- A carrier bone -> {the part it turns with, the joint its place gives the fit}; -1 none.
-- The spine's first three bones give no joint. A carrier's Pelvis bone lies 8 cm over its hip joints and ahead of
-- them, and Spine and Spine1 lie on it (under a tenth of an inch apart): fitted to those places, the engine's hips sat
-- pitched 42 degrees in their limits and its legs hung 6.6 cm high. The module seats the hips, the first spine joint
-- and the neck's lower joint from the hip joints and the collarbones instead, as the engine's own body has them (the
-- places of Pelvis and Neck1 are only what it falls back on), and lays the two spine joints between on the line up
-- to Spine4, the joint the carrier's own ragdoll bends at.
M.BONES={
 Pelvis={0,0},Spine={7,-1},Spine1={8,-1},Spine2={9,-1},Spine4={10,10},Neck1={11,11},Head1={12,12},
 L_Clavicle={13,13},L_UpperArm={14,14},L_Forearm={15,15},L_Hand={16,16},
 R_Clavicle={17,17},R_UpperArm={18,18},R_Forearm={19,19},R_Hand={20,20},
 L_Thigh={1,1},L_Calf={2,2},L_Foot={3,3},R_Thigh={4,4},R_Calf={5,5},R_Foot={6,6},
}
-- The engine's part of each physical body, and the body that shows each part.
-- Values of the archived leg contact setting.
M.LEG_OFF,M.LEG_SOURCE,M.LEG_INTERNAL=0,1,2
M.PART_OF_BODY={[0]=0,8,10,12,13,14,15,16,17,18,19,20,1,2,3,4,5,6}
M.BODY_OF_PART={[0]=0,12,13,14,15,16,17,1,1,1,2,3,3,4,5,6,7,8,9,10,11}

-- Vectors and quaternions as plain numbers (x,y,z[,w]).
local function dot(ax,ay,az,bx,by,bz) return ax*bx+ay*by+az*bz end
local function cross(ax,ay,az,bx,by,bz) return ay*bz-az*by,az*bx-ax*bz,ax*by-ay*bx end
local function norm(x,y,z) local l=sqrt(x*x+y*y+z*z) if l<1e-12 then return 0,0,0,0 end return x/l,y/l,z/l,l end
local function qmul(ax,ay,az,aw,bx,by,bz,bw)
 return aw*bx+ax*bw+ay*bz-az*by,aw*by-ax*bz+ay*bw+az*bx,aw*bz+ax*by-ay*bx+az*bw,aw*bw-ax*bx-ay*by-az*bz
end
local function qrot(qx,qy,qz,qw,vx,vy,vz)
 local tx,ty,tz=2*(qy*vz-qz*vy),2*(qz*vx-qx*vz),2*(qx*vy-qy*vx)
 return vx+qw*tx+(qy*tz-qz*ty),vy+qw*ty+(qz*tx-qx*tz),vz+qw*tz+(qx*ty-qy*tx)
end
local function qnorm(x,y,z,w) local l=sqrt(x*x+y*y+z*z+w*w) if l<1e-12 then return 0,0,0,1 end return x/l,y/l,z/l,w/l end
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
-- Source's QAngle (pitch, yaw, roll) as a quaternion and back: Rz(yaw) Ry(pitch) Rx(roll).
function M.AngleQuat(p,y,r)
 local sp,cp=sin(p*RAD*.5),cos(p*RAD*.5) local sy,cy=sin(y*RAD*.5),cos(y*RAD*.5) local sr,cr=sin(r*RAD*.5),cos(r*RAD*.5)
 return sr*cp*cy-cr*sp*sy,cr*sp*cy+sr*cp*sy,cr*cp*sy-sr*sp*cy,cr*cp*cy+sr*sp*sy
end
function M.QuatAngles(x,y,z,w)
 local m00,m10,m20=1-2*(y*y+z*z),2*(x*y+z*w),2*(x*z-y*w)
 local m01,m11,m21=2*(x*y-z*w),1-2*(x*x+z*z),2*(y*z+x*w)
 local m22=1-2*(x*x+y*y)
 local xy=sqrt(m00*m00+m10*m10)
 if xy>0.001 then return atan2(-m20,xy)*DEG,atan2(m10,m00)*DEG,atan2(m21,m22)*DEG end
 return atan2(-m20,xy)*DEG,atan2(-m01,m11)*DEG,0
end
M.QMul,M.QRot,M.QArc,M.QNorm=qmul,qrot,qarc,qnorm

-- Rotational error in the body's axes (degrees). The shortest arc also works across +/-180.
function M.GunSpin(current,goal)
 local x,y,z,w=M.AngleQuat(current.p,current.y,current.r)
 local a,b,c,d=qmul(-x,-y,-z,w,M.AngleQuat(goal.p,goal.y,goal.r))
 if d<0 then a,b,c,d=-a,-b,-c,-d end
 local nx,ny,nz,l=norm(a,b,c)
 local degrees=2*atan2(l,d)*DEG
 return nx*degrees,ny*degrees,nz*degrees
end
-- Store the limb's orientation in the player's yaw frame. A view pitch moves the
-- beam vertically but leaves the limb's orientation alone, as on a stock physgun.
function M.GunMouse(relative,dx,dy,sensitivity)
 if not (math.abs(sensitivity)<math.huge) then sensitivity=.05 end
 sensitivity=math.fmod(sensitivity,360)
 local yaw=dx*sensitivity*RAD*.5
 local pitch=-dy*sensitivity*RAD*.5
 local x,y,z,w=qmul(0,0,sin(yaw),cos(yaw),M.AngleQuat(relative.p,relative.y,relative.r))
 return Angle(M.QuatAngles(qmul(0,sin(pitch),0,cos(pitch),x,y,z,w)))
end
function M.HoldFatigue(elapsed,delay,duration)
 if duration<=0 then return 0 end
 local t=min(max((elapsed-delay)/duration,0),1)
 return t*t*(3-2*t)
end

local function short(name) return type(name)=='string' and name:match('^ValveBiped%.Bip01_(.+)$') or nil end
local function number3(t) return tonumber(t and t[1]) or 0,tonumber(t and t[2]) or 0,tonumber(t and t[3]) or 0 end

-- A rig (rig.json: bones with name, parent, physics body, model-space position and rotation x,y,z,w) as the module's
-- Body takes it: the 18 physical bones and every bone between one of them and the root, parents first. Returns
-- {count, parents, positions, rotations, parts, joints, physics, bone (the rig's bone of each body)} or nil, reason.
function M.Skeleton(rig)
 if type(rig)~='table' or type(rig.bones)~='table' then return nil,'no rig' end
 local bones=rig.bones local n=#bones
 local bodyBone={}
 for k,b in ipairs(bones) do
  local i=tonumber(b.physics)
  if i and i>=0 and i<=17 then
   if b.name~='ValveBiped.Bip01_'..M.BODIES[i] then return nil,'body '..i..' is '..tostring(b.name) end
   if bodyBone[i] then return nil,'two bones for body '..i end
   bodyBone[i]=k
  end
 end
 for i=0,17 do if not bodyBone[i] then return nil,'the rig has no body '..i end end
 local need={}
 for i=0,17 do
  local k,steps=bodyBone[i],0
  while k and not need[k] do
   need[k]=true steps=steps+1 if steps>n then return nil,'the bones run in a circle' end
   local p=tonumber(bones[k].parent) k=(p and p>=0) and p+1 or nil
   if k and not bones[k] then return nil,'a bone has no parent '..tostring(p) end
  end
 end
 local out={parents={},positions={},rotations={},parts={},joints={},physics={},bone=bodyBone,slot={}}
 local index,count={},0
 for k,b in ipairs(bones) do
  if need[k] then
   local p=tonumber(b.parent) or -1 local parent=-1
   if p>=0 then parent=index[p+1] if not parent then return nil,tostring(b.name)..' comes before its parent' end end
   index[k]=count count=count+1
   out.parents[count]=parent
   local x,y,z=number3(b.position)
   out.positions[#out.positions+1]=x out.positions[#out.positions+1]=y out.positions[#out.positions+1]=z
   local r=b.rotation
   local qx,qy,qz,qw=qnorm(tonumber(r and r[1]) or 0,tonumber(r and r[2]) or 0,tonumber(r and r[3]) or 0,tonumber(r and r[4]) or 1)
   local q=out.rotations q[#q+1]=qx q[#q+1]=qy q[#q+1]=qz q[#q+1]=qw
   local map=M.BONES[short(b.name) or ''] local body=tonumber(b.physics) or -1
   out.parts[count]=map and map[1] or -1 out.joints[count]=map and map[2] or -1
   out.physics[count]=(body>=0 and body<=17) and body or -1
   -- Where a physical body's bone is in the tables (1-based).
   if out.physics[count]>=0 then out.slot[out.physics[count]]=count end
  end
 end
 -- The hips need not be the root, but nothing physical may sit above them.
 local p=tonumber(bones[bodyBone[0]].parent)
 while p and p>=0 do
  local up=bones[p+1] local body=tonumber(up.physics)
  if body and body>=0 then return nil,'a body above the hips' end
  p=tonumber(up.parent)
 end
 out.count=count
 return out
end

-- The carrier's actual physical joint limits, including ranges from Physics Editor.
function M.ElbowLimits(rig,name)
 for _,b in ipairs(rig.bodies or {}) do
  if b.name=='ValveBiped.Bip01_'..name and b.lower and b.upper and #b.lower==3 and #b.upper==3 then
   return {b.lower[1],b.lower[2],b.lower[3],b.upper[1],b.upper[2],b.upper[3]}
  end
 end
end

-- The model's own ground in the rig's space (z): the lowest point of its foot bodies' hulls (rig.bodies, as the
-- importer made them: a hull's points are in its bone's frame). A carrier's bind pose need not stand on z=0: an NPC
-- carrier's is 2.4 inches up. Returns the height and true; with no hull, or one that puts the ankles under the
-- ground or higher than a third of the legs, a little under the lowest bone of the feet (toe bones lie 0.5 to 1.2
-- inches over the sole in the rigs measured) and false.
M.SOLE_UNDER_BONE=.8
function M.Sole(rig)
 local bones=rig.bones
 local feet,hipsZ={},nil
 for k,b in ipairs(bones) do
  local name=short(b.name)
  if name=='L_Foot' or name=='R_Foot' then feet[k]=true elseif name=='Pelvis' then local _,_,z=number3(b.position) hipsZ=z end
 end
 local ankle
 for k in pairs(feet) do local _,_,z=number3(bones[k].position) if not ankle or z<ankle then ankle=z end end
 if not ankle then return 0,false end
 local low
 for _,body in ipairs(type(rig.bodies)=='table' and rig.bodies or {}) do
  local name=type(body)=='table' and short(body.name)
  if (name=='L_Foot' or name=='R_Foot') and type(body.hull)=='table' then
   for k in pairs(feet) do
    local bone=bones[k]
    if bone.name==body.name then
     local _,_,z=number3(bone.position) local r=bone.rotation
     local qx,qy,qz,qw=qnorm(tonumber(r and r[1]) or 0,tonumber(r and r[2]) or 0,tonumber(r and r[3]) or 0,tonumber(r and r[4]) or 1)
     for _,h in ipairs(body.hull) do
      if type(h)=='table' then local _,_,hz=qrot(qx,qy,qz,qw,number3(h)) if not low or z+hz<low then low=z+hz end end
     end
    end
   end
  end
 end
 if low and ankle-low>=0 and (not hipsZ or ankle-low<=(hipsZ-ankle)/3) then return low,true end
 -- The lowest bone of a foot and of what hangs from it.
 low=ankle
 for k,b in ipairs(bones) do
  local p,steps=k,0
  while p and not feet[p] and steps<=#bones do local up=tonumber(bones[p].parent) p=(up and up>=0) and up+1 or nil steps=steps+1 end
  if p and feet[p] then local _,_,z=number3(b.position) if z<low then low=z end end
 end
 return low-M.SOLE_UNDER_BONE,false
end
-- The engine's foot is a bare one, and a model in shoes or heels stands higher over its sole than that: left so, a
-- character would stand ankle-deep in the floor (6.6 cm with the first carriers measured), start every takeover
-- with a short fall, and be helped up to a height its feet do not reach. So the fit's ankles are lowered (the
-- module's Body, `drop`) until the engine's soles are the model's. drop: what the last body was made with; off:
-- how far its soles were over the model's (the module's `low` less the sole); the try before, if any. Returns the
-- next drop to try, or nil when the soles are within M.SOLE_NEAR. The soles answer a drop by more than the drop (the
-- foot's shape follows the leg's length: 8.6 cm for 6.6), so the second try on is a secant step.
M.SOLE_NEAR,M.SOLE_MOST,M.SOLE_TRIES=.2,10,4
function M.NextDrop(drop,off,dropBefore,offBefore)
 if abs(off)<=M.SOLE_NEAR then return nil end
 local next=drop+off
 if dropBefore and abs(off-offBefore)>1e-3 then next=drop-off*(drop-dropBefore)/(off-offBefore) end
 next=min(max(next,-M.SOLE_MOST),M.SOLE_MOST)
 if abs(next-drop)<1e-3 then return nil end
 return next
end

-- The character's own forward, left and up in model space, from its bind pose (up from the hips to the head, left
-- from the right shoulder to the left one), and the 18 bodies' bind frames {x,y,z,qx,qy,qz,qw}.
function M.Bind(rig)
 local skeleton,why=M.Skeleton(rig) if not skeleton then return nil,why end
 local frames={}
 for i=0,17 do
  local b=rig.bones[skeleton.bone[i]] local x,y,z=number3(b.position) local r=b.rotation
  local qx,qy,qz,qw=qnorm(tonumber(r and r[1]) or 0,tonumber(r and r[2]) or 0,tonumber(r and r[3]) or 0,tonumber(r and r[4]) or 1)
  frames[i]={x,y,z,qx,qy,qz,qw}
 end
 local ux,uy,uz,ul=norm(frames[3][1]-frames[0][1],frames[3][2]-frames[0][2],frames[3][3]-frames[0][3])
 if ul<1e-3 then return nil,'the head is on the hips' end
 local lx,ly,lz=frames[5][1]-frames[9][1],frames[5][2]-frames[9][2],frames[5][3]-frames[9][3]
 local along=dot(lx,ly,lz,ux,uy,uz) lx,ly,lz=lx-ux*along,ly-uy*along,lz-uz*along
 local ll lx,ly,lz,ll=norm(lx,ly,lz)
 if ll<1e-3 then return nil,'the shoulders are one point' end
 local fx,fy,fz=cross(lx,ly,lz,ux,uy,uz)
 local feet=min(frames[14][3],frames[17][3])
 local sole,measured=M.Sole(rig)
 return {frames=frames,F={fx,fy,fz},L={lx,ly,lz},U={ux,uy,uz},skeleton=skeleton,
  -- How high the hips stand over the ankles, the ankles over the model's ground, and where that ground is.
  hips=frames[0][3]-feet,ankle=max(feet-sole,0),sole=sole,soleMeasured=measured}
end

-- The lowest rotated point of each supporting hull against the map. Sample heel and toe
-- separately so a foot crossing a step can rest on either. All lengths are Source units.
function M.SupportGap(bind,rig,pose,ground,group)
 if not bind.support then
  local groups={}
  for _,b in ipairs(rig.bodies or {}) do
   for i=0,17 do
    if type(b)=='table' and b.name=='ValveBiped.Bip01_'..M.BODIES[i] and type(b.hull)=='table' and #b.hull>0 then
     local points={}
     for _,h in ipairs(b.hull) do
      if type(h)=='table' and tonumber(h[1]) and tonumber(h[2]) and tonumber(h[3]) then points[#points+1]={number3(h)} end
     end
     if #points==0 then break end
     local foot=i==14 or i==17
     if not foot then groups[#groups+1]={i=i,points=points}
     else
      local f=bind.frames[i]
      local x,y,z=qrot(-f[4],-f[5],-f[6],f[7],unpack(bind.F))
      local heel,toe={},{}
      local lo,hi=math.huge,-math.huge
      for _,v in ipairs(points) do local d=dot(x,y,z,unpack(v)) lo=min(lo,d) hi=max(hi,d) end
      for _,v in ipairs(points) do local g=dot(x,y,z,unpack(v))<(lo+hi)*.5 and heel or toe g[#g+1]=v end
      for _,g in ipairs({heel,toe}) do if #g>0 then groups[#groups+1]={i=i,points=g,foot=true} end end
     end
     break
    end
   end
  end
  bind.support=groups
 end
 local lowest,left,right
 for _,g in ipairs(bind.support) do
  if group==nil or (group==true and g.foot) or (group=='trunk' and g.i<=3) then
   local k=g.i*6
   local qx,qy,qz,qw=M.AngleQuat(pose[k+4],pose[k+5],pose[k+6])
   local x,y,z
   for _,v in ipairs(g.points) do
    local a,b,c=qrot(qx,qy,qz,qw,unpack(v))
    if not z or c<z then x,y,z=a,b,c end
   end
   local bottom=z+pose[k+3]
   local floor=ground(x+pose[k+1],y+pose[k+2],bottom,8)
   if floor then
    local gap=bottom-floor
    if not lowest or gap<lowest then lowest=gap end
    if g.i==14 and (not left or gap<left) then left=gap end
    if g.i==17 and (not right or gap<right) then right=gap end
   end
  end
 end
 return lowest,left,right
end
function M.SeatRise(bind,rig,pose,ground,weight)
 local gap=M.SupportGap(bind,rig,pose,ground)
 -- No support in reach (for example, the floor was removed under the clip).
 if gap and abs(gap)<bind.hips*.5 then
  for z=3,108,6 do pose[z]=pose[z]-gap*weight end
 end
end

-- A standing pose from the bind pose: each arm hanging down, a little out, instead of the model's A or T pose (the
-- shortest arc about the shoulder, carried by the forearm and hand). The 18 frames, as M.Bind's.
M.ARM_OUT=.14
function M.Stand(bind)
 local out={} for i=0,17 do local f=bind.frames[i] out[i]={f[1],f[2],f[3],f[4],f[5],f[6],f[7]} end
 local U,L=bind.U,bind.L
 for _,arm in ipairs({{5,6,7,1},{9,10,11,-1}}) do
  local s,e=bind.frames[arm[1]],bind.frames[arm[2]]
  local dx,dy,dz,dl=norm(e[1]-s[1],e[2]-s[2],e[3]-s[3])
  if dl>1e-3 then
   local tx,ty,tz=norm(-U[1]+L[1]*M.ARM_OUT*arm[4],-U[2]+L[2]*M.ARM_OUT*arm[4],-U[3]+L[3]*M.ARM_OUT*arm[4])
   local rx,ry,rz,rw=qarc(dx,dy,dz,tx,ty,tz)
   for k=1,3 do
    local f=bind.frames[arm[k]] local o=out[arm[k]]
    local x,y,z=qrot(rx,ry,rz,rw,f[1]-s[1],f[2]-s[2],f[3]-s[3])
    o[1],o[2],o[3]=s[1]+x,s[2]+y,s[3]+z
    o[4],o[5],o[6],o[7]=qnorm(qmul(rx,ry,rz,rw,f[4],f[5],f[6],f[7]))
   end
  end
 end
 return out
end

-- The skeleton the engine's body is fitted to and bound in: the carrier's, with its arms as M.Stand has them. The
-- pose a body is fitted in is the engine's neutral pose, the one its muscles hold when nothing else asks: fitted in
-- the model's A or T pose, a character brought to life stood with its arms out like a scarecrow, and one stood up
-- with its arms down was pulled off its feet as they swung back out (the fifth PoC run). Returns a copy of
-- bind.skeleton with the six arm bones' places and rotations from bind.stand (made if it is not there yet).
function M.StandSkeleton(bind)
 bind.stand=bind.stand or M.Stand(bind)
 local s=bind.skeleton
 local out={count=s.count,parents=s.parents,parts=s.parts,joints=s.joints,physics=s.physics,bone=s.bone,slot=s.slot,positions={},rotations={}}
 for k,v in ipairs(s.positions) do out.positions[k]=v end
 for k,v in ipairs(s.rotations) do out.rotations[k]=v end
 for _,body in ipairs({5,6,7,9,10,11}) do
  local slot,f=s.slot[body],bind.stand[body]
  out.positions[slot*3-2],out.positions[slot*3-1],out.positions[slot*3]=f[1],f[2],f[3]
  out.rotations[slot*4-3],out.rotations[slot*4-2],out.rotations[slot*4-1],out.rotations[slot*4]=f[4],f[5],f[6],f[7]
 end
 return out
end

-- 18 model-space frames put into the world: the hips over (x, y), the model's ground at z, the character's forward
-- turned to `yaw` degrees. Writes x, y, z, pitch, yaw, roll for each body into out[1..108] and returns it.
function M.Place(bind,frames,x,y,z,yaw,out)
 out=out or {}
 local F=bind.F local turn=(yaw-atan2(F[2],F[1])*DEG)*RAD
 local s,c=sin(turn*.5),cos(turn*.5)
 local hips=frames[0]
 for i=0,17 do
  local f=frames[i]
  -- The turn is about the upright through the hips.
  local px,py=qrot(0,0,s,c,f[1]-hips[1],f[2]-hips[2],0)
  local qx,qy,qz,qw=qmul(0,0,s,c,f[4],f[5],f[6],f[7])
  local p,yw,r=M.QuatAngles(qnorm(qx,qy,qz,qw))
  local k=i*6
  out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6]=x+px,y+py,z+f[3]-(bind.sole or 0),p,yw,r
 end
 return out
end

-- Damage ----------------------------------------------------------------------------------------------------------
-- The game's damage type bits (DMG_*), as numbers so the tests need no game.
local band=bit and bit.band or function(a,b) local r,m=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+m end a,b,m=floor(a/2),floor(b/2),m*2 end return r end
M.DMG={CRUSH=1,BULLET=2,SLASH=4,BURN=8,VEHICLE=16,FALL=32,BLAST=64,CLUB=128,SHOCK=256,SONIC=512,ENERGYBEAM=1024,
 PREVENT_PHYSICS_FORCE=2048,DROWN=16384,PARALYZE=32768,NERVEGAS=65536,POISON=131072,RADIATION=262144,ACID=1048576,
 SLOWBURN=2097152,REMOVENORAGDOLL=4194304,PHYSGUN=8388608,PLASMA=16777216,AIRBOAT=33554432,DISSOLVE=67108864,
 BLAST_SURFACE=134217728,DIRECT=268435456,BUCKSHOT=536870912,SNIPER=1073741824}
local D=M.DMG
-- What a hit is to the engine: 'blast', 'shot', 'shock', 'blow' (a club, a blade), 'fire', 'crush' (a prop, a
-- vehicle, the physics gun), 'fall', or nil for what no body reacts to with its muscles (poison, drowning, a
-- dissolve, a hit without a kind).
function M.Kind(bits)
 bits=tonumber(bits) or 0
 if band(bits,D.DISSOLVE)~=0 then return nil end
 if band(bits,D.BLAST+D.BLAST_SURFACE)~=0 then return 'blast' end
 if band(bits,D.BULLET+D.BUCKSHOT+D.SNIPER+D.AIRBOAT)~=0 then return 'shot' end
 if band(bits,D.SHOCK+D.ENERGYBEAM)~=0 then return 'shock' end
 if band(bits,D.CLUB+D.SLASH)~=0 then return 'blow' end
 if band(bits,D.BURN+D.SLOWBURN+D.PLASMA)~=0 then return 'fire' end
 if band(bits,D.CRUSH+D.VEHICLE+D.PHYSGUN+D.SONIC)~=0 then return 'crush' end
 if band(bits,D.FALL)~=0 then return 'fall' end
 return nil
end
-- The engine's health figure (0 to 200) for a character with `health` of `full` left: 100 and over staggers and
-- fights to stay up, under 100 goes down, under 50 is a kill. A living character is at 100 and over until its health
-- falls under `knock` (a share of full, 0 to 1), and never under 50; a dead one is 0.
function M.EngineHealth(health,full,knock)
 health,full=tonumber(health) or 0,tonumber(full) or 0
 if health<=0 then return 0 end
 if full<=0 then full=health end
 local share=min(health/full,1) knock=min(max(tonumber(knock) or 0,0),.95)
 if share>=knock then return 100+100*(share-knock)/(1-knock) end
 return 50+49*share/knock
end
local INCH=.0254
-- A bullet's push in newton seconds: the game's damage force is an impulse in kilogram inches a second (a 9 mm
-- round's is about 670); a hit that carries none gets one from its damage.
M.PUSH_MIN,M.PUSH_MAX=4,140
function M.ShotPush(force,damage,scale)
 force,damage,scale=tonumber(force) or 0,tonumber(damage) or 0,tonumber(scale) or 1
 local ns=force>1 and force*INCH or 10+damage*.8
 return min(max(ns*scale,M.PUSH_MIN*min(scale,1)),M.PUSH_MAX*max(scale,1))
end
-- A blow's or a crushing prop's impulse (N s).
M.BLOW_MIN,M.BLOW_MAX=25,220
function M.BlowImpulse(force,damage,scale)
 force,damage,scale=tonumber(force) or 0,tonumber(damage) or 0,tonumber(scale) or 1
 local ns=force>1 and force*INCH or 30+damage*1.5
 return min(max(ns,M.BLOW_MIN),M.BLOW_MAX)*scale
end
-- A blast: how far it throws (inches) and how fast the nearest parts go (inches a second), from its damage to this
-- body and the body's distance from it. The engine's own room uses 5 m and 15 m/s for a grenade at one's feet.
function M.Blast(damage,distance,scale)
 damage,distance,scale=tonumber(damage) or 0,tonumber(distance) or 0,tonumber(scale) or 1
 local speed=min(max(3+damage*.12,3),18)*scale
 local radius=min(max(distance*INCH*1.6,3),9)
 return radius/INCH,speed/INCH
end

-- Ground ----------------------------------------------------------------------------------------------------------
-- The engine's world for a body is a square patch of ground heights sampled round it. The patch's corner for a
-- body at (x, y): on the cell grid, so that a patch taken again a little further on reuses the same sample points.
M.CELL,M.CELLS=10,25
function M.PatchOrigin(x,y,cell,cells)
 cell,cells=cell or M.CELL,cells or M.CELLS
 local half=(cells-1)/2
 return (floor(x/cell+.5)-half)*cell,(floor(y/cell+.5)-half)*cell
end
-- Whether a patch {x0, y0, cell, cells, top, at} still serves a body whose hips are at (x, y, z) at time `now`: the
-- hips within the patch's middle half, between the heights it was sampled for (its samples were taken downward from
-- `top`: hips that rise near it would find the walls too low, hips that drop far under it would have what overhangs
-- them for ground), and the patch not older than `keep` seconds.
M.PATCH_KEEP,M.PATCH_DROP,M.PATCH_RISE,M.PATCH_ABOVE=2,40,10,20
function M.PatchStale(patch,x,y,z,now,keep)
 if not patch then return true end
 local span=patch.cell*(patch.cells-1) local margin=span*.25
 if x<patch.x0+margin or x>patch.x0+span-margin or y<patch.y0+margin or y>patch.y0+span-margin then return true end
 if z>patch.top-M.PATCH_RISE or z<patch.top-M.PATCH_DROP then return true end
 return now-patch.at>(keep or M.PATCH_KEEP)
end

-- A pose between two: out[1..108] = `from` moved a share k (0 to 1) of the way to `to` (each x, y, z, pitch, yaw,
-- roll for 18 bodies), places on the straight line, turns the short way round.
function M.Blend(from,to,k,out)
 out=out or {}
 for i=0,17 do
  local n=i*6
  out[n+1],out[n+2],out[n+3]=from[n+1]+(to[n+1]-from[n+1])*k,from[n+2]+(to[n+2]-from[n+2])*k,from[n+3]+(to[n+3]-from[n+3])*k
  local ax,ay,az,aw=M.AngleQuat(from[n+4],from[n+5],from[n+6]) local bx,by,bz,bw=M.AngleQuat(to[n+4],to[n+5],to[n+6])
  if ax*bx+ay*by+az*bz+aw*bw<0 then bx,by,bz,bw=-bx,-by,-bz,-bw end
  out[n+4],out[n+5],out[n+6]=M.QuatAngles(qnorm(ax+(bx-ax)*k,ay+(by-ay)*k,az+(bz-az)*k,aw+(bw-aw)*k))
 end
 return out
end
-- The way back to the animation, not all of her at once: the head is there first, the legs and the trunk next, the arms
-- come after and the hands last (a pose that melts into another evenly is what gives a blend away). For each body when
-- it sets out and when it is there, shares of the whole; left and right arms do not move as a pair (roll, 0 to 1, says
-- which is first). joints: active_moves.lua's V.Joints; each body is put on its parent's joint, so nothing comes apart.
M.BLEND_ORDER={[0]={0,.80},{.02,.82},{.04,.86},{0,.64},{.10,.90},{.12,.92},{.18,.97},{.24,1},{.10,.90},{.12,.92},{.18,.97},{.24,1},
 {0,.80},{0,.80},{0,.82},{0,.80},{0,.80},{0,.82}}
M.BLEND_PARENT={0,1,2,2,4,5,6,2,8,9,10,0,12,13,0,15,16}
local blendTurns={} for i=0,17 do blendTurns[i]={0,0,0,1} end
function M.BlendStaged(joints,from,to,k,out,roll)
 out=out or {}
 local late=(tonumber(roll) or .5)<.5 and 4 or 8
 for i=0,17 do
  local o=M.BLEND_ORDER[i]
  local s,e=o[1],o[2]
  if i>=late and i<late+4 then s,e=s*.35,e-.12 end
  local t=min(max((k-s)/(e-s),0),1) t=t*t*(3-2*t)
  local n=i*6
  local ax,ay,az,aw=M.AngleQuat(from[n+4],from[n+5],from[n+6]) local bx,by,bz,bw=M.AngleQuat(to[n+4],to[n+5],to[n+6])
  if ax*bx+ay*by+az*bz+aw*bw<0 then bx,by,bz,bw=-bx,-by,-bz,-bw end
  local q=blendTurns[i]
  q[1],q[2],q[3],q[4]=qnorm(ax+(bx-ax)*t,ay+(by-ay)*t,az+(bz-az)*t,aw+(bw-aw)*t)
  if i==0 then out[1],out[2],out[3]=from[1]+(to[1]-from[1])*t,from[2]+(to[2]-from[2])*t,from[3]+(to[3]-from[3])*t
  else
   local p=M.BLEND_PARENT[i] local r,j=blendTurns[p],joints[i]
   local x,y,z=qrot(r[1],r[2],r[3],r[4],j.ax,j.ay,j.az)
   out[n+1],out[n+2],out[n+3]=out[p*6+1]+x,out[p*6+2]+y,out[p*6+3]+z
  end
  out[n+4],out[n+5],out[n+6]=M.QuatAngles(q[1],q[2],q[3],q[4])
 end
 return out
end
-- The yaw (degrees) a character faces, from its hips' angles now: their turn against the bind pose, applied to the
-- bind pose's forward. nil when the hips' forward points up or down (a body on its back or its face).
function M.Facing(bind,pitch,yaw,roll)
 local F=bind.F local b=bind.frames[0]
 local qx,qy,qz,qw=M.AngleQuat(pitch,yaw,roll)
 local rx,ry,rz,rw=qmul(qx,qy,qz,qw,-b[4],-b[5],-b[6],b[7])
 local fx,fy=qrot(rx,ry,rz,rw,F[1],F[2],F[3])
 if fx*fx+fy*fy<.01 then return nil end
 return atan2(fy,fx)*DEG
end

-- Body shapes (ADR 0305) -------------------------------------------------------------------------------------------
-- A character's 18 bodies have colliders of their own shape in the game's physics (active_body.lua): props, players
-- and other characters meet those, and what they do to them is what the engine's body gets.
--
-- Which living characters carry them while nothing has touched them yet: the `most` nearest to a player within
-- `range`. list: {{key, distance, has}} (has: it carries them now); returns a set {[key]=true}. One that has them
-- keeps them until another is nearer by M.SHAPE_KEEP, so two about as far away do not swap every half second.
M.SHAPE_KEEP=150
function M.PickShapes(list,most,range)
 local near={}
 for _,c in ipairs(list) do
  local bonus=c[3] and M.SHAPE_KEEP or 0
  if c[2]<=range+bonus then near[#near+1]={c[1],c[2]-bonus} end
 end
 table.sort(near,function(a,b) return a[2]<b[2] end)
 local out={}
 for k=1,min(#near,max(floor(most),0)) do out[near[k][1]]=true end
 return out
end
-- A touch that starts a reaction. What a prop loses to a character's shapes along its own way (its mass in kilograms
-- times how much slower it goes the way it went, inches a second, as newton seconds) adds up and fades by half every
-- M.TOUCH_FADE seconds: a tap is nothing, a crate pushed into a character or thrown at it is. A prop that stood still
-- (slower than M.TOUCH_REST) lost nothing: the character walked into it, which is its animation's affair; so did one
-- the character's own limb sent on its way faster.
M.TOUCH_FADE,M.TOUCH_REST=.12,20
function M.TouchImpulse(mass,wx,wy,wz,nx,ny,nz)
 local speed=sqrt(wx*wx+wy*wy+wz*wz)
 if speed<M.TOUCH_REST then return 0 end
 local lost=((wx-nx)*wx+(wy-ny)*wy+(wz-nz)*wz)/speed
 return max(lost,0)*(tonumber(mass) or 0)*INCH
end
function M.Touch(felt,since,impulse) return (tonumber(felt) or 0)*.5^(max(tonumber(since) or 0,0)/M.TOUCH_FADE)+(tonumber(impulse) or 0) end
-- What a thing hitting a character costs it in health, from the energy of the meeting: speed, how fast the two
-- closed (inches a second); mass, the thing's (kg); weight, the character's (kg). The first M.IMPACT_FREE joules are
-- free, then a point of health every M.IMPACT_JOULES. A 30 kg crate tossed at 300 (7.6 m/s) against 47 kg: 20, at
-- 411: 38; a melon of 10 kg at 600: 36; a crate pushed at 100: nothing; a car at 600 (55 km/h): a kill. The game's own table for what hits an NPC
-- has 10 at 300 and 50 at 350 to 500; at 40 and 40 (the fourth round: 12, 24 and 23) the user found what the
-- character took too little (2026-12-03), and at half of that a tossed crate killed a citizen outright in the PoC.
-- (With its box out of the physics, the game itself no longer says what a prop does to a character with shapes.)
M.IMPACT_FREE,M.IMPACT_JOULES=40,25
function M.ImpactDamage(speed,mass,weight,scale)
 speed,mass,weight=(tonumber(speed) or 0)*INCH,tonumber(mass) or 0,tonumber(weight) or 0
 if mass<=0 or weight<=0 then return 0 end
 local energy=.5*mass*weight/(mass+weight)*speed*speed
 return max(energy-M.IMPACT_FREE,0)/M.IMPACT_JOULES*(tonumber(scale) or 1)
end
-- A player running into a living character. Whether they meet: their boxes (half widths hp and hc) within `gap` of
-- each other and their feet within `tall`; returns how fast the player closes on it (inches a second, along the
-- flat), or nil when they do not touch.
function M.Meets(px,py,pz,vx,vy,cx,cy,cz,hp,hc,gap,tall)
 local dx,dy=cx-px,cy-py
 if abs(dx)>hp+hc+gap or abs(dy)>hp+hc+gap or abs(cz-pz)>tall then return nil end
 local d=sqrt(dx*dx+dy*dy) if d<1e-3 then return nil end
 return (vx*dx+vy*dy)/d
end
-- The push (N s) of a player who ran into it at `speed`, or nil under `least` (0: never). A person keeps its feet
-- through about 60: at 250 the push is 48, at 400 (a sprint) 76.
M.SHOVE_GAIN=.19
function M.RunPush(speed,least,scale)
 speed,least=tonumber(speed) or 0,tonumber(least) or 0
 if least<=0 or speed<least then return nil end
 return speed*M.SHOVE_GAIN*(tonumber(scale) or 1)
end
-- The physics gun's hold on a character that is on its feet (ADR 0321): how far the point goes up or down for a
-- beam's end raised or lowered by `rise` since the gun took the character: nothing within `band`, and only what is
-- over it beyond.
function M.GunRise(rise,band)
 if rise>band then return rise-band elseif rise<-band then return rise+band end
 return 0
end
-- The body (0..17) whose place is nearest a point, in a pose of 108 numbers (Pose's).
function M.NearestBody(pose,x,y,z)
 local best,which=math.huge,0
 for i=0,17 do
  local k=i*6 local dx,dy,dz=pose[k+1]-x,pose[k+2]-y,pose[k+3]-z
  local d=dx*dx+dy*dy+dz*dz
  if d<best then best,which=d,i end
 end
 return which
end

-- Decisions -------------------------------------------------------------------------------------------------------
-- The module's State numbers by name.
M.S={balancing=1,fallen=2,settled=3,relaxing=4,catching=5,rolled=6,awake=7,dead=8,task=9,lying=10,faceUp=11,
 headX=12,headY=13,headZ=14,comX=15,comY=16,comZ=17,velX=18,velY=19,velZ=20,mass=21,energy=22,burning=23,water=24,
 hasStance=25,stanceX=26,stanceY=27,stanceZ=28,resting=29,shocked=30,jumping=31,broken=32,steps=33,getUp=34,rising=35}
local S=M.S
-- What to do with a body the engine moves now. st: kind ('npc' a living character, 'dummy' a ragdoll brought to
-- life, 'corpse'), phase ('react'; 'rise' helped up; 'limp' dying or put down; 'return' its picture on the way back
-- to its animation), born, hitAt (the last hit), phaseAt, quietAt (since when it has been slow), upright (how high
-- the hips are, as a share of standing), held (a player pulls at it, or it is tied).
-- s: the module's State. o: settle (seconds on its feet and steady before a character is handed back), least (the
-- least seconds a takeover lasts), rise (the most a get-up takes), limp (the most a limp body is the engine's),
-- quiet (seconds a limp body lies slow before it is let go), down (seconds a fallen body lies slow before it is the
-- game's own ragdoll). st.settle, when it has one, stands for o.settle: this character's own seconds, from its last
-- hit (M.SettleTime).
-- Returns nil (carry on) or 'fault', 'release' (the game's ragdoll for good), 'down' (the game's ragdoll until it
-- gets up), 'handback', 'risen', 'rise_failed'.
--
-- ADR 0305: a body that has gone down is the game's own ragdoll from the moment it lies slow. The engine's body is
-- 21 capsules the size of a person's; lying, a model's own shape (its head, its chest) sat in the floor, and its
-- joints rested where the engine's limits let them, not where the model's do (the user's report of 2026-12-02).
M.RISEN=.82
M.SLOW=12
M.DOWN_UPRIGHT=.6
function M.Decide(st,s,now,o)
 if s[S.broken]~=0 then return 'fault' end
 local speed=sqrt(s[S.velX]^2+s[S.velY]^2+s[S.velZ]^2)
 if speed>M.SLOW then st.quietAt=nil elseif not st.quietAt then st.quietAt=now end
 local quiet=st.quietAt and now-st.quietAt or 0
 if st.phase=='limp' then
  if st.held then return nil end
  if s[S.resting]~=0 or quiet>=o.quiet or now-st.phaseAt>=o.limp then return 'release' end
  return nil
 end
 if st.phase=='rise' then
  if st.clip then
   -- Something has been in the way of it for M.RISE_BLOCKED_FOR seconds (st.blockedAt; a driven body's).
   if st.blockedAt and now-st.blockedAt>=(now-st.phaseAt<M.RISE_UNFOLDS and M.RISE_BLOCKED_FOR*2.6 or M.RISE_BLOCKED_FOR) then return 'rise_blocked' end
   -- Getting up by the engine's clip (st.riseFor seconds): the module says when it is over.
   if s[S.rising]==2 then return 'risen' end
   if s[S.rising]~=1 or now-st.phaseAt>=(st.riseFor or 0)+o.rise then return 'rise_failed' end
   return nil
  end
  if (st.upright or 0)>=M.RISEN then return 'risen' end
  if now-st.phaseAt>=o.rise then return 'rise_failed' end
  return nil
 end
 if st.phase=='return' then return nil end
 if st.phase=='floor' then
  -- Busy with itself on the ground (st.floorFor seconds; round four): then it gets up, or rests.
  if st.held or st.swim then return nil end
  if now-st.phaseAt>=(st.floorFor or 0) then return 'floor_done' end
  return nil
 end
 -- (st.swim: in deep water it neither lies down nor is handed back.)
 if st.swim then return nil end
 if not st.held and s[S.balancing]==0 and (s[S.fallen]~=0 or (st.upright or 0)<M.DOWN_UPRIGHT) and quiet>=o.down then return 'down' end
 local settle=st.settle or o.settle
 -- st.linger: this character's own seconds in the engine's hands after its last hit (M.Linger); st.stay: it is not
 -- handed back at all (a leg that does not carry it).
 if st.kind=='npc' and not st.held and not st.stay and s[S.balancing]~=0 and s[S.fallen]==0 and (st.upright or 0)>=.82
  and now-st.born>=o.least and now-(st.hitAt or st.born)>=max(settle,st.linger or 0) and (s[S.settled]~=0 or quiet>=settle) then
  return 'handback'
 end
 return nil
end
-- A body that lies as the game's own ragdoll and lives (phase 'down'). speed: how fast its hips move (inches a
-- second); held: a player holds it; getup: the seconds it lies slow before it gets up. Returns 'rise' or nil.
M.DOWN_SLOW=30
function M.DecideDown(st,speed,now,getup,held)
 if held or speed>M.DOWN_SLOW then st.quietAt=nil elseif not st.quietAt then st.quietAt=now end
 if st.quietAt and now-st.quietAt>=getup then return 'rise' end
 return nil
end
-- The shoulders of a body the engine moves. A carrier's joints are ranged about its bind pose, an A pose, and its
-- shoulders' ranges (physics_profile.lua's: x -15..20, y -40..32, z -80..25) hold little else: of fifteen everyday places
-- of an arm (hanging, a hand on the belly, held out in front, across the chest, behind her) only the A pose and an arm
-- straight out to the side were inside. Arms that hang, as every animation and the engine's own rest have them, were 20
-- degrees outside at every takeover and pressed against the end of their range, and one held by the hand could not hang from
-- its arm. But x, y and z together in the wide ranges could also take the elbow right over the head. Mirror x and y
-- about the bind pose to keep the hanging side open while narrowing the end where the shoulder mesh folds over.
-- Keep in step with anatomy_model.lua's HARD_LIMITS. Active reaches also check elevation against the chest.
M.SHOULDERS={
 ['ValveBiped.Bip01_L_Clavicle']={x={-11,11},y={-7,7},z={-4,16}},
 ['ValveBiped.Bip01_R_Clavicle']={x={-11,11},y={-7,7},z={-4,16}},
 ['ValveBiped.Bip01_L_UpperArm']={x={-34,75},y={-42,67},z={-96,42}},
 ['ValveBiped.Bip01_R_UpperArm']={x={-75,34},y={-67,42},z={-96,42}},
}
-- Its elbows are hinges. The game's joint turns a body against its parent about x first, then about y, then about z
-- (active_moves.lua's Turns), so a forearm that may turn 90 degrees about its length, as the anatomical ranges have it,
-- folds its elbow to the side: in the films bodies lay a quarter of the time with an elbow 25 to 86 degrees off its hinge.
M.ELBOWS={['ValveBiped.Bip01_L_Forearm']={x={-12,12}},['ValveBiped.Bip01_R_Forearm']={x={-12,12}}}
-- A physics profile (the spawn options' physicsOverrides, or nil) with those ranges in every axis it does not set
-- itself: a new table, the player's own values untouched. hard: the ranges the anatomical joints give a spawn
-- (anatomy_model.lua's HARD_LIMITS); an elbow that has exactly those was not set by the player.
function M.WithShoulders(profile,hard)
 local function copy(t) if type(t)~='table' then return t end local c={} for k,v in pairs(t) do c[k]=copy(v) end return c end
 local out=type(profile)=='table' and copy(profile) or {}
 out.schema=out.schema or 1
 if type(out.bodies)~='table' then out.bodies={} end
 for name,axes in pairs(M.SHOULDERS) do
  local b=out.bodies[name] if type(b)~='table' then b={} out.bodies[name]=b end
  if type(b.limits)~='table' then b.limits={} end
  for axis,r in pairs(axes) do if b.limits[axis]==nil then b.limits[axis]={r[1],r[2],0} end end
 end
 for name,axes in pairs(M.ELBOWS) do
  local b=out.bodies[name] if type(b)~='table' then b={} out.bodies[name]=b end
  if type(b.limits)~='table' then b.limits={} end
  for axis,r in pairs(axes) do
   local has,theirs=b.limits[axis],hard and hard[name] and hard[name][axis]
   if has==nil or theirs and type(has)=='table' and has[1]==theirs[1] and has[2]==theirs[2] then b.limits[axis]={r[1],r[2],0} end
  end
 end
 return out
end
-- The profile less what M.WithShoulders added (an axis exactly at its range, friction 0): these ranges are a setting's, so
-- the physics editor neither shows them nor saves them as a model's own. A new table.
function M.WithoutShoulders(profile)
 if type(profile)~='table' or type(profile.bodies)~='table' then return profile end
 local function copy(t) if type(t)~='table' then return t end local c={} for k,v in pairs(t) do c[k]=copy(v) end return c end
 local out=copy(profile)
 for _,set in ipairs({M.SHOULDERS,M.ELBOWS}) do
  for name,axes in pairs(set) do
   local b=out.bodies[name]
   if type(b)=='table' and type(b.limits)=='table' then
    for axis,r in pairs(axes) do
     local l=b.limits[axis]
     if type(l)=='table' and tonumber(l[1])==r[1] and tonumber(l[2])==r[2] and (tonumber(l[3]) or 0)==0 then b.limits[axis]=nil end
    end
    if next(b.limits)==nil then b.limits=nil end
    if next(b)==nil then out.bodies[name]=nil end
   end
  end
 end
 return out
end
-- Whether a hit takes a character down, by the share of its health it took (part), what it has left (left), whether it is
-- a weak one; and then when: it holds itself a moment, and its legs give (active_acts.lua's GiveWay). A pistol's shot, which
-- takes a quarter of a citizen's health, does it to three in ten that are fresh and to every second one that is badly hurt;
-- a hard blow to two in three. Until the round of
-- 2026-12-24 every shot in a citizen's arm ended on the ground, sixteen of sixteen, and most of that was not the shot: the
-- character was pushed over by its own neck (active_muscles.lua's Arms). The engine's own reason, a balance not found in its
-- set's 2 to 6 steps, is given time: M.STEPS_ENOUGH is more than anybody needs. roll, roll2: 0 to 1.
M.STEPS_ENOUGH=24
M.GIVE_AFTER,M.GIVE_SPREAD=.3,.85
function M.FallShare(part,left,weak)
 part,left=min(max(tonumber(part) or 0,0),1),min(max(tonumber(left) or 1,0),1)
 -- (A scratch takes nobody's legs away, a weak one's neither: what is there for every hit is there for one that counts.)
 return min(part*(1.9-1.3*left)+(weak and .17 or .05)*min(part/.15,1),.95)
end
-- The seconds after the hit at which its legs give, or nil: it keeps its feet.
function M.GivesWay(part,left,weak,roll,roll2)
 if (tonumber(roll) or 1)>=M.FallShare(part,left,weak) then return end
 return M.GIVE_AFTER+M.GIVE_SPREAD*(tonumber(roll2) or .5)
end
-- How long a leg that was hit bears it (seconds; 60: it holds), one in two gives.
function M.LegHolds(roll,roll2) return (tonumber(roll) or 0)<.5 and .5+1.6*(tonumber(roll2) or .5) or 60 end
-- Round three (ADR 0307) ------------------------------------------------------------------------------------------
-- Where a living character stands. A Model Hotloader NPC plays its animation with its soles a little over the ground
-- it stands on (an NPC carrier's bind pose stands 2.4 inches over its own origin), and the engine stands a body on the
-- ground itself: at every takeover the body dropped by that much, and at every hand-back the NPC stood up again by as
-- much (the user's report of 2026-12-02: the body and the character were not in one place). So under a living
-- character the engine's ground is raised by the gap its feet have. gap: how far the lower sole is over the ground at
-- the takeover (nil when no ground was found); sole: the height of the model's sole in its own space. Never under 0,
-- never over the sole's height and one more, nor over M.LIFT_MOST. And M.LIFT_SINK more: the engine's feet settle
-- that far into its ground under the body's weight (the foot that stayed planted through a takeover in the PoC went
-- from 5.9 over the ground to 5.5).
M.LIFT_MOST,M.LIFT_SINK=6,.4
function M.Lift(gap,sole)
 sole=max(tonumber(sole) or 0,0)
 local most=min(sole+1,M.LIFT_MOST)
 gap=tonumber(gap)
 if not gap then return min(sole,most) end
 return min(max(gap,0)+M.LIFT_SINK,most)
end
-- A body that goes down lies on the ground itself (it is the game's own ragdoll there): the share of its lift a body
-- has for how upright it is (its hips' height as a share of standing).
M.LIFT_LOW,M.LIFT_SPAN=.5,.3
function M.LiftShare(upright) return min(max(((tonumber(upright) or 1)-M.LIFT_LOW)/M.LIFT_SPAN,0),1) end
-- The lift the engine's ground gets next: at most M.LIFT_STEP nearer what is wanted, no more often than every
-- M.LIFT_EVERY seconds; nil when it has it.
M.LIFT_STEP,M.LIFT_EVERY=1,.05
function M.LiftNext(has,want)
 local d=want-has
 if abs(d)<1e-3 then return nil end
 if abs(d)<=M.LIFT_STEP then return want end
 return has+(d>0 and M.LIFT_STEP or -M.LIFT_STEP)
end
-- How far over the ground it stands on an NPC's own box comes to rest (measured in the PoC: under a tenth of an inch).
M.STAND_OVER=.1
-- The engine stands with its hips M.STANCE_AHEAD inches ahead of its ankles (3.6 cm, whatever pose it was taken in),
-- and a living character's animation with them further ahead (4 inches, a citizen that holds a weapon): the trunk of
-- every body went that much back in the first half second of a takeover (the user's report of 2026-12-02: "too
-- backward of the character"). So the engine is told to lean: its own lean message's amount for hips `ahead`
-- inches ahead of the ankles. Measured with the module: 0.05 moves the hips 5.5 cm forward and 0.1 about 10.5,
-- standing still; from 0.15 on the body walks. Never backward (0.1 back walked too), never over M.LEAN_MOST.
M.STANCE_AHEAD,M.LEAN_GAIN,M.LEAN_MOST,M.LEAN_EVERY=1.4,.0235,.08,.5
function M.StanceLean(ahead)
 return min(max(((tonumber(ahead) or 0)-M.STANCE_AHEAD)*M.LEAN_GAIN,0),M.LEAN_MOST)
end

-- The ground's samples that began inside something (a wall's foot, a beam overhead) were walls of their own in the
-- second round: a spike in the ground a cell wide, with sloping sides, up to a cell before the wall or behind it.
-- Walls are tiles now (M.WallTiles), so such a sample takes the height of the highest neighbour that is known, a ring
-- of cells a pass for M.FILL_PASSES passes; what lies deeper in than that stays a wall (`wall`), so that nothing sinks
-- far into the map. heights[1..cells*cells], row by row; unknown[k]=true for a sample that began inside something
-- (emptied here). Returns how many stayed walls.
M.FILL_PASSES=3
function M.FillGround(heights,unknown,cells,wall,passes)
 local n=cells*cells
 local found={}
 for _=1,passes or M.FILL_PASSES do
  local any=false
  for k=1,n do
   if unknown[k] then
    local ix=(k-1)%cells local best
    if ix>0 and not unknown[k-1] then best=heights[k-1] end
    if ix<cells-1 and not unknown[k+1] and (not best or heights[k+1]>best) then best=heights[k+1] end
    if k>cells and not unknown[k-cells] and (not best or heights[k-cells]>best) then best=heights[k-cells] end
    if k<=n-cells and not unknown[k+cells] and (not best or heights[k+cells]>best) then best=heights[k+cells] end
    if best then found[k]=best any=true end
   end
  end
  if not any then break end
  for k,h in pairs(found) do heights[k]=h unknown[k]=nil found[k]=nil end
 end
 local left=0
 for k=1,n do if unknown[k] then heights[k]=wall unknown[k]=nil left=left+1 end end
 return left
end

-- Walls. The engine's world for a body is its patch of ground and tiles: boxes (the module's Boxes) laid on what
-- stands round the body, a wall, a pillar, a frozen prop, a pane of glass. They are found by sweeps out from the
-- upright through its hips, in M.TILE_DIRS directions at M.TILE_RINGS heights (M.RingBand over the body's base; the
-- lowest begins over what a character steps over, so kerbs and stairs stay ground).
-- hits[ring*M.TILE_DIRS+dir+1]: nil or false, or {x, y, z, nx, ny, nz}, a point of the surface that sweep met and the
-- surface's normal there. base: the height of the ground the body stands over; h: how high its hips stand. Writes 16
-- numbers a tile into out (centre, pitch, yaw, roll, half sizes, six zeros for a thing that stands still, kind 1)
-- and, for each tile, the number of its hit into `which`; returns how many tiles. A tile lies behind the surface,
-- M.TILE_THICK deep and its face M.TILE_SKIN proud of it (a model is a little thicker than the engine's body); it is
-- as wide as its neighbours in the ring show the wall to be (half way to a neighbour's hit on the same plane,
-- M.TILE_SIDE toward a side where the wall ends or turns) and as high as its ring's band; on an upright wall the
-- lowest ring's reaches down past the ground and the highest one's M.TILE_TOP further up. A surface that faces up or
-- down more than M.TILE_FLAT is the ground's or a ceiling's, not a wall's.
M.TILE_DIRS,M.TILE_RINGS=16,3
M.TILE_HEIGHTS={.55,1.05,1.55}
M.TILE_HALF,M.TILE_THICK,M.TILE_SKIN,M.TILE_SIDE,M.TILE_WIDE,M.TILE_SAME,M.TILE_FLAT,M.TILE_STEP,M.TILE_FOOT,M.TILE_TOP=.27,8,2,5,26,3,.7,19,4,16
-- The heights ring `ring` (0 the lowest) sweeps, over the body's base: the band's middle and half its height.
function M.RingBand(ring,h)
 local mid,half=M.TILE_HEIGHTS[ring+1]*h,M.TILE_HALF*h
 local low=max(mid-half,M.TILE_STEP)
 local high=max(mid+half,low+4)
 return (low+high)*.5,(high-low)*.5
end
function M.WallTiles(hits,base,h,out,which)
 local dirs,rings=M.TILE_DIRS,M.TILE_RINGS
 local count=0
 for ring=0,rings-1 do
  local _,half=M.RingBand(ring,h)
  for dir=0,dirs-1 do
   local k=ring*dirs+dir+1
   local hit=hits[k]
   if hit and abs(hit[6])<=M.TILE_FLAT then
    local px,py,pz,nx,ny,nz=hit[1],hit[2],hit[3],hit[4],hit[5],hit[6]
    local flat=sqrt(nx*nx+ny*ny)
    -- The tile's own axes: n out of the wall, l along it (level), u up it.
    local lx,ly=-ny/flat,nx/flat
    local ux,uy,uz=-nz*nx/flat,-nz*ny/flat,flat
    local wl,wr=M.TILE_SIDE,M.TILE_SIDE
    for step=-1,1,2 do
     local other=hits[ring*dirs+(dir+step)%dirs+1]
     if other and other[4]*nx+other[5]*ny+other[6]*nz>=.95 then
      local dx,dy,dz=other[1]-px,other[2]-py,other[3]-pz
      local off,along=dx*nx+dy*ny+dz*nz,dx*lx+dy*ly
      if abs(off)<=M.TILE_SAME+abs(along)*.08 then
       if along>0 then wl=max(wl,min(along*.5+1,M.TILE_WIDE)) else wr=max(wr,min(-along*.5+1,M.TILE_WIDE)) end
      end
     end
    end
    local lo,hi=-half,half
    if abs(nz)<.35 then
     if ring==0 then lo=min(base-M.TILE_FOOT-pz,-half)/uz end
     if ring==rings-1 then hi=hi+M.TILE_TOP end
    end
    local side,up,deep=(wl-wr)*.5,(lo+hi)*.5,M.TILE_THICK-M.TILE_SKIN
    local n=count*16
    out[n+1],out[n+2],out[n+3]=px-nx*deep+lx*side+ux*up,py-ny*deep+ly*side+uy*up,pz-nz*deep+uz*up
    out[n+4],out[n+5],out[n+6]=atan2(-nz,flat)*DEG,atan2(ny,nx)*DEG,0
    out[n+7],out[n+8],out[n+9]=M.TILE_THICK,(wl+wr)*.5,(hi-lo)*.5
    for i=10,15 do out[n+i]=0 end
    out[n+16]=1
    count=count+1
    if which then which[count]=k end
   end
  end
 end
 for i=count*16+1,#out do out[i]=nil end
 return count
end

-- Glass and what else breaks. A tile laid on a thing that breaks (a pane of the glass add-on, a breakable brush) is a
-- wall to the engine until the thing breaks, and the body's shapes pass the glass add-on's panes: what a body does
-- to glass is decided here, one part at a time. Whether a part is about to meet tile n (0-based, 16 numbers each in
-- `tiles`) hard: the part's middle (c), its velocity (v, inches a second) and its reach (radius); dt, the step; gate,
-- the least closing speed that counts. Returns the closing speed, or nil.
M.GLASS_AHEAD,M.GLASS_NEAR,M.GLASS_GATE,M.GLASS_AGAIN=1.5,1.5,90,.4
function M.TileMeets(tiles,n,cx,cy,cz,vx,vy,vz,radius,dt,gate)
 n=n*16
 local p,y=tiles[n+4]*RAD,tiles[n+5]*RAD
 local cp,sp,cw,sw=cos(p),sin(p),cos(y),sin(y)
 local nx,ny,nz=cp*cw,cp*sw,-sp
 local closing=-(vx*nx+vy*ny+vz*nz)
 if closing<gate then return nil end
 -- From the middle of the tile's face.
 local deep=tiles[n+7]
 local dx,dy,dz=cx-(tiles[n+1]+nx*deep),cy-(tiles[n+2]+ny*deep),cz-(tiles[n+3]+nz*deep)
 local off=dx*nx+dy*ny+dz*nz
 if off<-radius or off-radius>closing*dt*M.GLASS_AHEAD+M.GLASS_NEAR then return nil end
 if abs(dy*cw-dx*sw)>tiles[n+8]+radius then return nil end
 if abs(dx*sp*cw+dy*sp*sw+dz*cp)>tiles[n+9]+radius then return nil end
 return closing
end
-- How much of the body is behind a part that meets something: its own mass and a share of the rest (a hand brings
-- little of the body with it, the trunk most of it).
M.GLASS_SHARE={[0]=.7,.7,.7,.25,.25,.25,.15,.1,.25,.25,.15,.1,.35,.2,.12,.35,.2,.12}
function M.GlassMass(i,own,weight)
 own,weight=max(tonumber(own) or 0,0),max(tonumber(weight) or 0,0)
 return min(max(weight,own),own+(M.GLASS_SHARE[i] or .2)*max(weight-own,0))
end
-- What the meeting is to the thing, as damage: the glass add-on reads a crushing hit as M.GLASS_UNIT of its energy a
-- point, and its energy is half the mass (kg) times the speed (inches a second) squared, as it has a prop's. scale:
-- the setting (1 as measured, 0 never).
M.GLASS_UNIT=12000
function M.GlassDamage(mass,closing,scale) return .5*mass*closing*closing/M.GLASS_UNIT*(tonumber(scale) or 1) end

-- Variety -----------------------------------------------------------------------------------------------------------
-- The engine's set of reactions for a shot, as the game it comes from picks one: by the weapon (a shotgun, a sniper's
-- rifle, a rifle or a hand cannon, anything else), and for a weak character the weak set of the same. bits: the
-- damage type; damage: the hit's; ammo: the game's name of the ammunition, when it has one.
M.AMMO_SNIPER={xbowbolt=true,sniperround=true,sniperpenetratedround=true}
M.AMMO_POWERFUL={ar2=true,['357']=true,airboatgun=true,combinecannon=true,striderminigun=true,helicoptergun=true,ar2altfire=true}
function M.ShotSet(bits,damage,ammo,weak)
 bits,damage=tonumber(bits) or 0,tonumber(damage) or 0
 local name=type(ammo)=='string' and ammo:lower() or ''
 local set='*'
 if band(bits,D.BUCKSHOT)~=0 or name=='buckshot' then set='SHOTGUN'
 elseif band(bits,D.SNIPER)~=0 or M.AMMO_SNIPER[name] or damage>=70 then set='SNIPER_RIFLE'
 elseif M.AMMO_POWERFUL[name] or damage>=30 then set='POWERFUL_WEAPON' end
 if weak then return set=='*' and 'WEAK' or 'WEAK_'..set end
 return set
end
-- The engine's extra reactions a character has for one takeover: the ones always on (base, the setting) and each of
-- the others when its roll (0 to 1) is under its chance. 1 arms windmill, 2 curls up, 4 curls up when shot at, 8 looks
-- at the hit, 16 ledges, 32 falls on its side, 64 dodges, 128 braces against walls, 256 arms out.
-- (The arms windmilling and the arms out to a push: .5 and .35 until the fifth round, whose user saw arms that did
-- nothing: now most characters have them.)
M.REACTION_CHANCE={.75,.25,.35,.6,.6,.5,.3,.5,.7}
function M.ReactionBits(base,rolls)
 local bits=max(floor(tonumber(base) or 0),0)
 local value=1
 for k=1,9 do
  if floor(bits/value)%2==0 and (tonumber(rolls and rolls[k]) or 1)<M.REACTION_CHANCE[k] then bits=bits+value end
  value=value*2
 end
 return bits
end
-- How long a shock holds a character, from its damage (seconds).
function M.ShockSeconds(damage) return min(max(.6+(tonumber(damage) or 0)*.04,.6),3) end
-- How long a character that has gone down lies still before it gets up: the setting, longer the less of its health it
-- has left (share, 0 to 1), and not the same every time (roll, 0 to 1).
M.GETUP_HURT,M.GETUP_SPREAD=1,.25
function M.GetUpWait(base,share,roll)
 share=min(max(tonumber(share) or 1,0),1)
 return (tonumber(base) or 2)*(1+(1-share)*M.GETUP_HURT)*(1-M.GETUP_SPREAD+2*M.GETUP_SPREAD*(tonumber(roll) or .5))
end
-- How near a shot from s along the unit vector d passes a point p: the distance, and how far along the shot that is;
-- nil when the point is behind the shot. The engine reacts to one that passes within 1.5 m of head or chest: shots
-- within M.NEAR_MISS inches of the chest are told to it.
M.NEAR_MISS=75
function M.PassBy(sx,sy,sz,dx,dy,dz,px,py,pz)
 local rx,ry,rz=px-sx,py-sy,pz-sz
 local t=rx*dx+ry*dy+rz*dz
 if t<=0 then return nil end
 local cx,cy,cz=rx-dx*t,ry-dy*t,rz-dz*t
 return sqrt(cx*cx+cy*cy+cz*cz),t
end
-- The heading the engine's staged fall takes for a push toward (dx, dy): 0 to 1 of a turn in the world's own axes,
-- whichever way the body faces: 0 is -y, a quarter +x, a half +y, three quarters -x (the module's test asks every way
-- of bodies turned three ways; its first trial, on a body that faced -y, read it as the body's own). nil for no
-- direction.
function M.FallHeading(dx,dy)
 if dx*dx+dy*dy<1e-6 then return nil end
 return (atan2(dx,-dy)/(2*math.pi))%1
end
-- Whether the ground drops away within `reach` along the unit vector (dx, dy) from (x, y): a height of the patch
-- (heights; patch: x0, y0, cell, cells) that lies `drop` or more under `ground`. The engine's staged fall is asked
-- for only at a real edge (a roof's, a balcony's): by itself it would take a kerb for one.
M.LEDGE_REACH,M.LEDGE_DROP,M.LEDGE_HIT,M.LEDGE_CHANCE=80,60,15,.6
function M.LedgeAhead(heights,patch,x,y,ground,dx,dy,reach,drop)
 reach,drop=reach or M.LEDGE_REACH,drop or M.LEDGE_DROP
 local cell,cells=patch.cell,patch.cells
 for step=1,floor(reach/cell) do
  local ix,iy=floor((x+dx*step*cell-patch.x0)/cell+.5),floor((y+dy*step*cell-patch.y0)/cell+.5)
  if ix<0 or iy<0 or ix>=cells or iy>=cells then return false end
  local h=heights[iy*cells+ix+1]
  if h and ground-h>=drop then return true end
 end
 return false
end
-- A character's traits, drawn when it is first seen: how many are weak (they go down sooner), how many dive when
-- shot at twice (a Combine soldier twice as often), and the engine's gap between the two shots (seconds).
M.WEAK_SHARE,M.DIVE_SHARE,M.DIVE_GAP=.33,.25,1.2
-- A fall the engine braces for: faster than this, inches a second (6 m/s).
M.HIGH_FALL=236
-- A thing thrown at a character (it looks, and a nimble one ducks): looked for every M.THROWN_EVERY seconds within
-- M.THROWN_REACH, of M.THROWN_MASS kg or more, faster than M.THROWN_SPEED, on a line that passes within
-- M.THROWN_NEAR of the chest inside M.THROWN_TIME seconds; then not again for M.THROWN_AGAIN.
M.THROWN_EVERY,M.THROWN_REACH,M.THROWN_SPEED,M.THROWN_MASS,M.THROWN_NEAR,M.THROWN_TIME,M.THROWN_AGAIN=.2,360,220,2,40,1,1.5

-- Transitions -------------------------------------------------------------------------------------------------------
-- How far apart two poses are (108 numbers each): the furthest any body has to move (inches) and the most any has to
-- turn (degrees).
function M.PoseApart(from,to)
 local far,turn=0,0
 for i=0,17 do
  local n=i*6
  local dx,dy,dz=to[n+1]-from[n+1],to[n+2]-from[n+2],to[n+3]-from[n+3]
  far=max(far,sqrt(dx*dx+dy*dy+dz*dz))
  local ax,ay,az,aw=M.AngleQuat(from[n+4],from[n+5],from[n+6]) local bx,by,bz,bw=M.AngleQuat(to[n+4],to[n+5],to[n+6])
  turn=max(turn,2*math.acos(min(abs(ax*bx+ay*by+az*bz+aw*bw),1))*DEG)
 end
 return far,turn
end
-- The seconds a picture takes from one pose to another that far off: `base` (the setting) for poses M.BLEND_FAR inches
-- or M.BLEND_TURN degrees apart, less for nearer ones and more for further, within M.BLEND_LEAST and M.BLEND_MOST
-- times it (the user's request of 2026-12-02: a time that follows the transition, not a set one).
M.BLEND_FAR,M.BLEND_TURN,M.BLEND_LEAST,M.BLEND_MOST=8,45,.4,2.5
-- (Its limbs do not set out together, so the whole takes a little longer than one limb: M.BlendStaged.)
M.BLEND_LATE=1.3
function M.BlendTime(far,turn,base)
 return (tonumber(base) or 0)*min(max(max((tonumber(far) or 0)/M.BLEND_FAR,(tonumber(turn) or 0)/M.BLEND_TURN),M.BLEND_LEAST),M.BLEND_MOST)
end
-- The seconds a character stands steady before it is handed back to its animation: `base` after a light touch at full
-- health, longer after a hard hit (damage) and with little health left (share, 0 to 1).
M.SETTLE_LEAST,M.SETTLE_MOST=.7,1.6
function M.SettleTime(base,damage,share)
 share=min(max(tonumber(share) or 1,0),1)
 return (tonumber(base) or .7)*min(max(M.SETTLE_LEAST+(tonumber(damage) or 0)/50*.5+(1-share)*.4,M.SETTLE_LEAST),M.SETTLE_MOST)
end

-- Weapons -----------------------------------------------------------------------------------------------------------
-- A character the engine moves keeps the weapon it holds in its hand, or lets it go. Small: one hand holds it through
-- a stagger; big: it takes two, and the engine's body has only the one on it. By the weapon's class, else by how the
-- game says it is held, else by its length (inches).
-- Round four (ADR 0310) -------------------------------------------------------------------------------------------
-- A long fall. A body the game's physics moves meets the ground as fast as it fell: at M.FALL_SPEED inches a second
-- (the speed the game begins to hurt a player at) nothing, at M.FALL_FATAL (the speed that kills one) all the health
-- a character has when whole. speed: how fast the part met the ground; full: its health when whole; scale: the
-- impact setting.
-- (580 and 1024 until the fifth round: a body thrown against a wall or dropped from a roof was hardly hurt. A
-- player's own fall hurts from 526 and kills at 922.)
M.FALL_SPEED,M.FALL_FATAL,M.FALL_AGAIN=460,860,.5
-- The shapes of a living character that runs (active.lua's idle). The server makes an NPC's bones when the NPC
-- thinks, ten times a second, and by the next time a running one is a tenth of a second further on: shapes put at
-- its bones trailed it by up to a pace (the third round's report). M.ShapeLead: how far the NPC has moved since its
-- bones were made is how far its shapes are put ahead of them, unless that is more than a run's worth (M.LEAD_MOST
-- units: the NPC was put somewhere else).
M.LEAD_MOST=48
function M.ShapeLead(dx,dy,dz)
 if dx*dx+dy*dy+dz*dz>M.LEAD_MOST*M.LEAD_MOST then return 0,0,0 end
 return dx,dy,dz
end
-- A vehicle about to hit a character (active.lua's vehicles): the character's place against the vehicle's (px, py),
-- the vehicle's velocity (vx, vy, units a second) and how far from the vehicle's line the character is still hit
-- (reach). The seconds until it is there, or nothing for a vehicle slower than M.CAR_SPEED, one that will pass by,
-- one that has passed, and one more than M.CAR_AHEAD seconds off. A character the engine moves braces then, and
-- again no sooner than M.CAR_AGAIN later; a living one is handed to the engine M.CAR_TAKE before the hit.
M.CAR_SPEED,M.CAR_AHEAD,M.CAR_AGAIN,M.CAR_TAKE=150,.7,1.5,.35
function M.CarHits(px,py,vx,vy,reach)
 local speed=sqrt(vx*vx+vy*vy)
 if speed<M.CAR_SPEED then return nil end
 local along=(px*vx+py*vy)/speed
 if along<=0 or abs(px*vy-py*vx)/speed>reach then return nil end
 local t=along/speed
 if t>M.CAR_AHEAD then return nil end
 return t
end

-- A flinch (active.lua): a light hit on a living character that keeps its animation. Its trunk leans from the hit
-- and comes back, the head less the other way, and nothing of its walk, its aim or its shooting stops.
--  * M.Flinches: whether a hit is that light: it took less than `limit` (a share of the character's full health),
--    it does not kill, and with the light hits before it (`sum`, which halves every M.FLINCH_HALF seconds:
--    M.FlinchDecay) it stays under M.FLINCH_SUM times the limit. So one bullet of a small gun is flinched off and a
--    burst of them staggers, as a harder hit does at once;
--  * M.FlinchLean: how far the trunk leans (degrees) for a hit that took `share` of the full health;
--  * M.FlinchCourse: how much of the lean shows `t` seconds after the hit: there in M.FLINCH_RISE, held
--    M.FLINCH_HOLD, gone again M.FLINCH_BACK later;
--  * M.FLINCH_BONES: the bones that lean (the ends of their ValveBiped names) and each one's share; the head's is
--    the other way, so it stays on what it looked at;
--  * M.FLINCH_TWIST, M.FLINCH_ARM: a hit to one side also turns the trunk: this many degrees at most, all of them
--    for a hit this far (units) from the middle.
M.FLINCH_LEAST,M.FLINCH_MOST,M.FLINCH_RISE,M.FLINCH_HOLD,M.FLINCH_BACK=5,24,.07,.05,.5
M.FLINCH_SUM,M.FLINCH_HALF=1.5,.5
M.FLINCH_TWIST,M.FLINCH_ARM=14,9
M.FLINCH_BONES={{'Spine',.2},{'Spine1',.25},{'Spine2',.3},{'Spine4',.25},{'Head1',-.45}}
function M.Flinches(amount,sum,health,full,limit)
 if not (limit>0 and full>0 and amount>0) then return false end
 if amount>=health then return false end
 return amount<limit*full and sum+amount<M.FLINCH_SUM*limit*full
end
function M.FlinchDecay(sum,dt) return sum*.5^(max(dt,0)/M.FLINCH_HALF) end
function M.FlinchLean(share,limit)
 if not (limit>0) then return 0 end
 return M.FLINCH_LEAST+(M.FLINCH_MOST-M.FLINCH_LEAST)*min(max(share/limit,0),1)
end
function M.FlinchTime() return M.FLINCH_RISE+M.FLINCH_HOLD+M.FLINCH_BACK end
function M.FlinchCourse(t)
 if t<0 then return 0 end
 if t<M.FLINCH_RISE then local k=1-t/M.FLINCH_RISE return 1-k*k end
 t=t-M.FLINCH_RISE if t<M.FLINCH_HOLD then return 1 end
 t=(t-M.FLINCH_HOLD)/M.FLINCH_BACK if t>=1 then return 0 end
 return 1-t*t*(3-2*t)
end

-- Water (active_world.lua): a body that swam ashore within M.WADE_SOON seconds of going down lies no longer than
-- M.WADE_UP before it gets up, and a get-up in water may be M.RISE_WET times as far behind its clip as one on land
-- before it counts as blocked.
M.WADE_SOON,M.WADE_UP,M.RISE_WET=6,.5,2.5

function M.FallDamage(speed,full,scale)
 speed=tonumber(speed) or 0
 if speed<=M.FALL_SPEED then return 0 end
 return (speed-M.FALL_SPEED)/(M.FALL_FATAL-M.FALL_SPEED)*max(tonumber(full) or 0,1)*(tonumber(scale) or 1)
end
-- The least a thing takes from or gives to a driven body (newton seconds) to count as a touch: the character is
-- the engine's a while longer.
M.MET_LEAST=2
-- Lasting states (the user's request of 2026-12-02: "the character can spend more time on being driven by active
-- ragdoll state instead of in hurry to return to the source animated state") ---------------------------------------
-- How long a character stays the engine's after its last hit before it is handed back, once it stands steady: `base`
-- seconds (the setting) for an ordinary hit at full health, half of that for a touch, up to three times for a hard
-- hit on a character with little left. damage: the hit's; share: the health left (0 to 1).
M.LINGER_LEAST,M.LINGER_MOST=.5,3
function M.Linger(base,damage,share)
 base=tonumber(base) or 0
 if base<=0 then return 0 end
 share=min(max(tonumber(share) or 1,0),1)
 return base*min(max(M.LINGER_LEAST+(tonumber(damage) or 0)/40+(1-share)*1.5,M.LINGER_LEAST),M.LINGER_MOST)
end
-- How long the hand stays on the wound: nearly as long as the character lingers, no less than the engine's own 3
-- seconds and no more than M.HOLD_MOST.
M.HOLD_LEAST,M.HOLD_MOST=3,25
function M.WoundHold(linger) return min(max((tonumber(linger) or 0)-.8,M.HOLD_LEAST),M.HOLD_MOST) end
-- The limb a body of the carrier belongs to, by the engine's name for it: the arms and the legs.
M.LIMB_OF_BODY={[4]='ul',[5]='ul',[6]='ul',[7]='ul',[8]='ur',[9]='ur',[10]='ur',[11]='ur',[12]='ll',[13]='ll',[14]='ll',[15]='lr',[16]='lr',[17]='lr'}
M.LIMBS={'ul','ur','ll','lr'}
-- A hit in a limb weakens it, as the engine's own playroom has it: by M.INJURY_PER times the share of its health the
-- hit took, no less than M.INJURY_LEAST and no more than M.INJURY_STEP a hit, and never past M.INJURY_MOST in all (a
-- limb is never wholly dead). has: how weak the limb is already (0 whole); returns how weak it is now. (Twice the
-- share and at most a half a hit until the fifth round: any one pistol shot in a leg left a citizen on one leg, and a
-- second one down for good, while the hits were also put in the limb nearest the hit's place, a thigh for one in the
-- belly. The user found them too easily off their feet.)
M.INJURY_PER,M.INJURY_LEAST,M.INJURY_STEP,M.INJURY_MOST=1.5,.15,.35,.8
function M.Injure(has,damage,full)
 local by=min(max(M.INJURY_PER*(tonumber(damage) or 0)/max(tonumber(full) or 0,1),M.INJURY_LEAST),M.INJURY_STEP)
 return min((tonumber(has) or 0)+by,M.INJURY_MOST)
end
-- A leg this weak does not carry a character: it stays down, and is not handed back to an animation that walks.
M.LEG_OUT=.7
function M.LegsOut(hurt) return hurt~=nil and ((hurt.ll or 0)>=M.LEG_OUT or (hurt.lr or 0)>=M.LEG_OUT) end
-- A character that went down is busy with itself on the ground before it gets up: for its get-up wait (M.GetUpWait)
-- when it only lost its footing, M.FLOOR_HURT times that when it went down hurt (under the knock-down share of its
-- health). One that stays down (too little health left, a leg that does not carry it) is so for M.FLOOR_SPELL
-- seconds at a time, a quarter either way by chance, and rests between two spells for M.REST_LEAST to M.REST_MOST.
M.FLOOR_HURT,M.FLOOR_SPELL,M.REST_LEAST,M.REST_MOST=2.5,10,4,10
function M.FloorTime(wait,hurt,stays,roll)
 roll=tonumber(roll) or .5
 if stays then return M.FLOOR_SPELL*(.75+.5*roll) end
 return (tonumber(wait) or 2)*(hurt and M.FLOOR_HURT or 1)
end
function M.RestTime(roll) return M.REST_LEAST+(M.REST_MOST-M.REST_LEAST)*(tonumber(roll) or .5) end
-- How long the answer of a lying character to a hit takes, about (seconds).
M.STIR=.95
-- A hit's group by the body part it hit, where the model's hitboxes say nothing of that part (active.lua's hitGroup):
-- the head, the trunk's chest and stomach, the arms, the legs. A collarbone is the chest (the hitbox groups of the
-- game's own humans have no collarbone; the fourth round gave it the arm, and a shot in the shoulder a quarter of its
-- damage).
M.HITGROUP_OF_BODY={[0]=3,3,2,1,2,4,4,4,2,5,5,5,6,6,6,7,7,7}
function M.HitGroup(body) return M.HITGROUP_OF_BODY[tonumber(body) or -1] or 0 end
-- How far along a shot's line its place on a body is looked for (inches each way).
M.HIT_TRACE=8
-- A waiting NPC's face goes to its body (active.lua's face): what changed by more than M.FACE_CHANGE, every
-- M.FACE_EVERY seconds.
M.FACE_EVERY,M.FACE_CHANGE=.05,.002

-- A get-up's clip knows nothing of what stands round the body. A driven body is taken to where the clip has it by the
-- game's physics, which does not go through a wall: a body part kept M.RISE_BLOCKED inches or more from its place in
-- the clip for M.RISE_BLOCKED_FOR seconds means something is in the way. The body then lies down again and tries
-- M.RISE_AGAIN seconds later for each try so far, M.RISE_TRIES of them at most, and looks for room first (hasRoom, active.lua).
M.RISE_BLOCKED,M.RISE_BLOCKED_FOR,M.RISE_AGAIN,M.RISE_TRIES=8,.25,1.5,3
-- In a get-up's first moments that is a leg she still has under her belly: it needs somewhat longer to come out.
M.RISE_UNFOLDS=1.1
-- How fast a get-up takes a body upward: M.RISE_SLOW inches a second at its start, more and more over M.RISE_FREE seconds.
-- The module lifts all of a body whose clip would put one joint under the floor beneath its hips: a hand that hangs over the
-- edge of a stair (15 inches), a leg that folds out from under it (4 to 7), in a sixth of a second. A body the game's physics
-- moves needs none of that, the game's own floor holds what comes down on it. pose: the clip's (18 bodies, six numbers each),
-- lowered in place; from: how high the hips were when it began. Returns by how much.
M.RISE_SLOW,M.RISE_FAST,M.RISE_FREE=14,90,1
function M.RiseSoft(st,pose,from,now,dt)
 local k=min(max((now-st.phaseAt)/M.RISE_FREE,0),1)
 local most=(st.riseZ or from)+(M.RISE_SLOW+(M.RISE_FAST-M.RISE_SLOW)*k*k)*dt
 local down=max(pose[3]-most,0)
 if down>0 then for i=0,17 do local n=i*6+3 pose[n]=pose[n]-down end end
 st.riseZ=pose[3] st.riseDown=down>0 and down or nil
 return down
end

M.WEAPON_SMALL={weapon_pistol=true,weapon_357=true,weapon_smg1=true,weapon_alyxgun=true,weapon_stunstick=true,weapon_crowbar=true}
M.WEAPON_BIG={weapon_ar2=true,weapon_shotgun=true,weapon_rpg=true,weapon_annabelle=true,weapon_crossbow=true}
M.WEAPON_HOLD_SMALL={pistol=true,revolver=true,melee=true,knife=true,grenade=true,slam=true,fist=true,normal=true,duel=true}
M.WEAPON_LONG,M.WEAPON_HITS=24,3
function M.WeaponSize(class,hold,length)
 class=type(class)=='string' and class:lower() or ''
 if M.WEAPON_SMALL[class] then return 'small' end
 if M.WEAPON_BIG[class] then return 'big' end
 hold=type(hold)=='string' and hold:lower() or ''
 if hold~='' then return M.WEAPON_HOLD_SMALL[hold] and 'small' or 'big' end
 length=tonumber(length)
 if length then return length<M.WEAPON_LONG and 'small' or 'big' end
 return 'small'
end
-- Whether a point is on the right arm of a pose (108 numbers; the bodies are at their joints): within M.ARM_NEAR of
-- the line from the shoulder to the elbow, from the elbow to the wrist, or of the hand, half a forearm on. (Not
-- "the arm's joint is the nearest of all": a pistol is held before the chest, and every shot to the chest was one in
-- the arm by that rule, the first PoC run of the round.)
M.ARM_NEAR=4
local function toLine(px,py,pz,ax,ay,az,bx,by,bz)
 local dx,dy,dz=bx-ax,by-ay,bz-az
 local l=dx*dx+dy*dy+dz*dz
 local t=l>1e-9 and min(max(((px-ax)*dx+(py-ay)*dy+(pz-az)*dz)/l,0),1) or 0
 local cx,cy,cz=ax+dx*t-px,ay+dy*t-py,az+dz*t-pz
 return sqrt(cx*cx+cy*cy+cz*cz)
end
function M.ArmHit(pose,x,y,z)
 local s,e,w=9*6,10*6,11*6
 local sx,sy,sz,ex,ey,ez,wx,wy,wz=pose[s+1],pose[s+2],pose[s+3],pose[e+1],pose[e+2],pose[e+3],pose[w+1],pose[w+2],pose[w+3]
 if toLine(x,y,z,sx,sy,sz,ex,ey,ez)<=M.ARM_NEAR or toLine(x,y,z,ex,ey,ez,wx,wy,wz)<=M.ARM_NEAR then return true end
 return toLine(x,y,z,wx,wy,wz,wx+(wx-ex)*.5,wy+(wy-ey)*.5,wz+(wz-ez)*.5)<=M.ARM_NEAR
end
-- What becomes of the weapon at an event: 'keep' or 'drop'. mode: the setting (0 always kept, 1 by its size, 2 always
-- dropped). event: 'gentle' (taken over by a touch, a shove, a pull), 'hit' (hits: how many it has taken since the
-- takeover, this one counted; arm: this one struck the arm that holds it), 'shock', 'down' (it lies), 'dead'. A big
-- one goes at the first hit; a small one at M.WEAPON_HITS hits, a hit in the arm, a shock or a fall.
function M.WeaponFate(mode,size,event,hits,arm)
 if event=='dead' then return 'drop' end
 mode=floor(tonumber(mode) or 1)
 if mode<=0 then return 'keep' end
 if mode>=2 then return 'drop' end
 if event=='down' or event=='shock' then return 'drop' end
 if event~='hit' then return 'keep' end
 if size=='big' or arm or (tonumber(hits) or 0)>=M.WEAPON_HITS then return 'drop' end
 return 'keep'
end

-- Whether one that hates a player holds on to a weapon that another one would let go (roll: 0 to 1): not dead nor under a shock,
-- mostly at a hit and half the time when it goes down.
function M.HoldsOn(size,event,hits,arm,roll)
 roll=tonumber(roll) or .5 hits=tonumber(hits) or 0
 if event=='hit' then return roll<(arm and .5 or .92)-.06*hits end
 return event=='down' and roll<(size=='big' and .5 or .72)
end
-- Hands -------------------------------------------------------------------------------------------------------------
-- A character's fingers (active_hands.lua moves them on each client): each hand is in one of seven states, which the
-- server names in one number (M.HandCode: 64, the left hand's state, eight times the right's).
M.HAND={relaxed=0,grip=1,clench=2,splay=3,limp=4,claw=5,tense=6}
M.HAND_DRIVEN=64
-- A state's curl: what a joint's angle in a relaxed hand (anatomy_model.lua's rest, for the knuckle, the middle and the
-- end joint) is multiplied by; and how fast the fingers go there (a share of the way e-fold, a second). A relaxed
-- hand is the rest itself, a limp one a little more curled, a tense one a loose fist: until the fifth round a relaxed
-- hand was at 0.7 of the rest and a hit spread every hand for half a second, and the user saw the palms always open
-- ("no gripping or so", 2026-12-03).
M.HAND_CURL={[0]={1,1,1},{1.25,1.65,1.4},{1.45,1.85,1.9},{-.12,.05,0},{.85,.9,.8},{.12,1.5,1.75},{1.1,1.27,1.35}}
-- The thumb's three joints in each state, degrees from the bind pose. (Some thumbs are modelled with their end joint up to 19
-- degrees back; in no state is one further back than that.)
local thumbPose={[0]={12,16,12},{18,25,18},{24,35,24},{-4,4,5},{12,16,13},{12,22,17},{14,20,16}}
local fingerMax={78,91,58}
M.HAND_RATE={[0]=7,16,22,20,5,12,14}
-- How long the hands of a character that was hit stay tense (seconds).
M.HAND_TENSE=2.5
function M.HandCode(left,right) return M.HAND_DRIVEN+left+right*8 end
-- The state of a hand in a code (side 1 the left, -1 the right); nil when the code names no states.
function M.HandOf(code,side)
 code=floor(tonumber(code) or 0)
 if code<M.HAND_DRIVEN then return nil end
 code=code-M.HAND_DRIVEN
 if side>0 then return code%8 end
 return floor(code/8)%8
end
-- The two hands' states (left, right) for a character. o.phase: 'own' (its own animation), or the body's phase; o.two:
-- its weapon takes both hands (its own animation only); o.holding: its right hand holds a weapon; o.dead, o.shocked,
-- o.burning, o.catching (it breaks its fall), o.carried (the physics gun carries it); o.hit: seconds since the last
-- hit. Open only where a hand meets the ground (a fall broken, a get-up); tense while it is hit and staggers, is
-- carried or lies hurt ('floor').
function M.HandStates(o)
 local H=M.HAND
 if o.phase=='own' or o.phase=='return' then return o.two and H.grip or H.relaxed,o.holding and H.grip or H.relaxed end
 local s
 if o.dead or o.phase=='limp' or o.phase=='down' then s=H.limp
 elseif o.shocked then s=H.clench
 elseif o.burning then s=H.claw
 elseif o.phase=='rise' or o.catching then s=H.splay
 elseif o.carried or o.phase=='floor' or (tonumber(o.hit) or 99)<M.HAND_TENSE then s=H.tense
 else s=H.relaxed end
 if o.holding and not o.dead and o.phase~='limp' then return s,o.shocked and H.clench or H.grip end
 return s,s
end
-- A joint's angle for a state, as a turn from the bind pose (degrees): joint 1 to 3; rest, lo, hi and bindFlex as
-- anatomy_model.lua's finger chains have them.
function M.HandTarget(state,joint,rest,lo,hi,bindFlex,finger,sway)
 local t=rest*((M.HAND_CURL[state] or M.HAND_CURL[0])[joint] or 1)
 if finger==0 then t=(thumbPose[state] or thumbPose[0])[joint]
 else hi=min(hi,fingerMax[joint]) end
 return min(max(t+(sway or 0),lo),hi)-bindFlex
end
-- An angle a step of dt nearer its target.
function M.HandEase(theta,target,rate,dt) return theta+(target-theta)*(1-math.exp(-rate*dt)) end
-- Round six (ADR 0330) -----------------------------------------------------------------------------------------------
-- A confirmed attacker stays the common head and eye target through a volley.
M.LOOK_FOR,M.LOOK_EVERY=7,.12

-- The face of a body the engine moves (active_face.lua). Each key is an expression morph by the Model Hotloader's
-- name for it (its flexes are named from SCMI's table) or its standard MMD name; a model without one goes without.
M.FACE_MORPHS={
 worry={'困る','brows_worry','B_Sad','brows_sad','眉困る','brows_down','下'},
 angry={'怒り','brows_angry','B_Anger','B_Sad'},
 sad={'eyelids_lower','upper_lids_down','eyes_half_closed','まばたき','blink','E_Close'},
 surprised={'upper_lids_up','eyelids_raise','eyes_wide_open'},
 blink={'まばたき','blink','E_Close'},
 tight={'い','mouth_i','∧','mouth_closed_tri','口角下げ','mouth_down'},
 open={'あ','mouth_a','あ２','mouth_a_2','お','mouth_o','え','mouth_e'},
 round={'お','mouth_o','M_O','mouth_oh','う','mouth_u'},
 grit={'食いしばり','mouth_clench','M_Anger','mouth_anger','い','mouth_i','∧','mouth_closed_tri'},
 winceMouth={'∧','mouth_closed_tri','口角下げ','mouth_down','い','mouth_i'},
 shoutOpen={'叫び','mouth_shout','ああ','mouth_aa','mouth_aah','あ２','mouth_a_2','あ','mouth_a'},
 frown={'口角下げ','口角下がり','口角下げ２','mouth_corner_down','mouth_frown','mouth_sad','M_Sad'},
 frownL={'左口角下げ','口角下げ左','口角下げL','mouth_down_left','mouth_corner_down_left','M_Ennui_L','mennuil'},
 frownR={'右口角下げ','口角下げ右','口角下げR','mouth_down_right','mouth_corner_down_right','M_Ennui_R','mennuir'},
 sadMouth={'への字','へ字','悲しい口','∧','mouth_closed_tri'},
 smile={'口角上げ','mouth_corner_up','mouth_smile','M_Smile'},
 smileL={'左口角上げ','口角上げ左','mouth_up_left','mouth_corner_up_left','M_Smile_L','msmilel'},
 smileR={'右口角上げ','口角上げ右','mouth_up_right','mouth_corner_up_right','M_Smile_R','msmiler'},
 raised={'上','brows_up','B_Sad','brows_worry'},
}
-- Sustained moods are mixed with one server-chosen sequence per hit. The times are
-- seconds at a normal pace; each actor draws a small pace variation when the hit lands.
M.HIT_FACES={
 {name='wince',attack=.055,hold=.14,release=.48},
 {name='grit', attack=.12, hold=.30,release=.62},
 {name='gasp', attack=.08, hold=.21,release=.58},
 {name='shout',attack=.14, hold=.39,release=.65},
}
function M.ChooseHitFace(severity,kind,previous,roll,forced,timid)
 if M.HIT_FACES[forced] then return forced end
 local heavy=min(max(severity,0),1)
 local weights={.50-.29*heavy,.27-.03*heavy,.17-.03*heavy,.06+.35*heavy}
 if kind=='blow' or kind=='crush' then weights[2]=weights[2]+.16 end
 if kind=='shock' or kind=='fall' or timid then weights[3]=weights[3]+.15 end
 if kind=='blast' or kind=='fire' then weights[4]=weights[4]+.16 end
 if weights[previous] then weights[previous]=weights[previous]*.2 end
 local pick=min(max(roll,0),.999999)*(weights[1]+weights[2]+weights[3]+weights[4])
 for i,weight in ipairs(weights) do if pick<weight then return i end pick=pick-weight end
 return 4
end
local function smooth(t)
 t=min(max(t,0),1)
 return t*t*(3-2*t)
end
function M.HitFaceEnvelope(cue,now)
 if not cue then return 0 end
 local t=(now-cue.at)/cue.pace
 local style=M.HIT_FACES[cue.style]
 local release=cue.releaseAt and (cue.releaseAt-cue.at)/cue.pace or style.attack+style.hold
 if t<0 or t>=release+style.release then return 0 end
 -- The initial flinch is already visible on the hit frame. The crest and recovery take time.
 return (.55+.45*smooth(t/style.attack))*(1-smooth((t-release)/style.release))
end
function M.HitFaceTargets(cue,now,out)
 local strength=.68+.32*cue.severity
 local t=(now-cue.at)/cue.pace
 if cue.style==1 then
  -- Pinched brows, a short squeeze of the lids and a tight mouth.
  out.worry=.94*strength out.blink=.55*strength*(1-.65*smooth((t-.13)/.37))
  out.winceMouth=.52*strength out.frown=.92*strength
 elseif cue.style==2 then
  -- Brace the brow first, then clamp the teeth and hold the jaw.
  out.angry=.92*strength out.sad=.27*strength out.grit=(.65+.31*smooth(t/.16))*strength
  out.frown=.67*strength
 elseif cue.style==3 then
  -- A startled intake of breath. The eyes open before the rounded lips relax.
  local exhale=smooth((t-(cue.releaseAt and (cue.releaseAt-cue.at)/cue.pace or .21))/.50)
  out.raised=.9*strength out.surprised=.64*strength out.round=(.88-.2*exhale)*strength
  out.frown=(.22+.43*exhale)*strength
 else
  -- Open into the shout, sustain it briefly, then round the lips on the exhale.
  local exhale=smooth((t-(cue.releaseAt and (cue.releaseAt-cue.at)/cue.pace or .39))/.55)
  out.worry=.98*strength out.blink=(.28-.16*exhale)*strength
  out.shoutOpen=(.82+.18*smooth(t/.14))*(1-.75*exhale)*strength
  out.round=.55*exhale*strength out.frown=(.48+.32*exhale)*strength
 end
end

-- The acute wince or shout crests in a fraction of a second. Soreness has its own clock
-- on the character, so a new carrier or a quieter follow-up hit cannot erase a gunshot.
function M.Soreness(wound,now)
 if not wound or now>=wound.untilAt then return 0 end
 local easeFrom=wound.easeFrom or wound.at
 return wound.peak*(1-smooth((now-easeFrom)/math.max(.01,wound.untilAt-easeFrom)))
end
function M.RememberPain(old,now,severity,kind,seconds)
 local previous=M.Soreness(old,now)
 local span=kind=='shot' and seconds*(.75+.7*severity) or
  (kind=='blast' or kind=='fire') and (7+8*severity) or (3+5*severity)
 if span<=0 then return previous>0 and old or nil end
 local peak=min(.96,max(previous,.41+.47*severity)+.12*previous)
 local untilAt=max(now+span,previous>0 and old.untilAt or now)
 return {at=now,easeFrom=now+math.min((untilAt-now)*.3,3+3*severity),untilAt=untilAt,peak=peak}
end

-- Quiet expressions are short overlapping gestures. A player's arrival lifts the brows,
-- a familiar presence softens the corners, and an occasional blink closes and opens the lids.
function M.IdleFace(now,seed,noticed,out)
 local cycle=3.7+1.8*seed
 local t=(now+7.19*seed)%cycle
 if t<.28 then out.blink=.93*smooth(t/.09)*(1-smooth((t-.09)/.19)) end
 local breath=.5+.5*sin(now*(1.28+.22*seed)+seed*8)
 out.open=.022+.048*breath
 if noticed then
  local age=max(0,now-noticed)
  out.raised=.30*smooth(age/.22)*(1-smooth((age-.35)/1.65))+.06*breath
  out.smile=.27*smooth((age-.8)/1.5)*(.58+.42*breath)
 else
  local thought=.5+.5*sin(now*(.44+.12*seed)+seed*13)
  out.raised=.05+.12*thought out.sad=.07*(1-thought)
 end
end

-- How fast the shown face goes to the one wanted (a share of the way e-fold, a second), and how often the eyes are
-- aimed again (seconds), how far they look for someone and how far off straight ahead (the cosine).
M.FACE_EASE,M.EYES_EVERY,M.EYE_RANGE,M.EYE_COS=15,1/30,900,.5
-- Limits match the carrier eye adapter. Scale angles, since scaling a target vector leaves its direction unchanged.
function M.EyeAngles(x,y,z,horizontal,vertical)
 local yaw=atan2(y,x)*DEG
 local up=atan2(z,sqrt(x*x+y*y))*DEG
 return min(max(min(max(yaw,-20),20)*horizontal,-20),20),min(max(min(max(up,-15),15)*vertical,-15),15)
end
function M.MoveGaze(yaw,up,wantYaw,wantUp,step)
 local dx,dy=wantYaw-yaw,wantUp-up
 local dist=sqrt(dx*dx+dy*dy)
 if dist<=step or dist==0 then return wantYaw,wantUp end
 return yaw+dx*step/dist,up+dy*step/dist
end
-- The mood of a body's face and its strength (0 to 1). o.phase: the body's; o.dead; o.held: the physics gun has it,
-- o.carried: off its feet; o.hit: seconds since it was last hit, o.amount: that hit's damage; o.hurt: the share of its
-- health it has lost. Pain while it reacts and lies hurt, more the harder and the more recently it was hit and the
-- less health it has; strain in the physics gun, fear when carried; effort while it gets up.
function M.FaceMood(o)
 if o.dead then return 'dying',1 end
 local hurt=math.min(math.max(tonumber(o.hurt) or 0,0),1)
 if o.held then
  local pull=min(max(tonumber(o.pull) or 0,0),1)
  return o.carried and 'fear' or 'strain',min(1,.48+.28*hurt+.30*pull)
 end
 if o.phase=='rise' then return 'effort',.7 end
 if o.phase=='react' or o.phase=='floor' or o.phase=='down' or o.phase=='limp' or o.phase=='return' then
  local since=tonumber(o.hit) or 99
  if since>=60 and hurt==0 then return nil,0 end
  local fresh=since<60 and math.exp(-since/2.5)*math.min(1,.4+(tonumber(o.amount) or 0)/30) or 0
  local p=math.min(1,.17*hurt+.83*fresh)
  if p<.012 then return nil,0 end
  return 'pain',p
 end
 return nil,0
end
-- Only the expression channels each mood needs. Ordinary blinks, pupils and speech belong to the character.
function M.FaceTargets(mood,p,t,seed,out,impact,fatigue)
 out=out or {}
 for k in pairs(out) do out[k]=nil end
 p=min(max(tonumber(p) or 0,0),1)
 if p<=0 then return out end
 local pulse=.9+.1*sin(t*1.6+(seed or .5)*6.283)
 if mood=='pain' then
  local hit=min(max(impact or 0,0),1)
  out.worry=min(1,.68*p*pulse+.35*hit) out.frown=(.68+.14*(1-pulse))*p
  if hit>.08 then out.open=.78*hit else out.tight=.45*p end
 elseif mood=='strain' or mood=='fear' then
  local tired=min(max(fatigue or 0,0),1)
  if mood=='strain' then out.sad=.35*p out.tight=.42*p*pulse*(1-tired)
  else out.worry=.48*p*(1-.5*tired) out.surprised=.35*p*(1-tired) end
  -- The corners can drop independently of an open jaw. Resistance gives way to a
  -- softer, more symmetrical downturn and slightly lowered lids as the character tires.
  out.frown=((mood=='strain' and .36 or .30)+.64*p)*(1-.18*tired)
  if tired>0 then
   out.sad=math.max(out.sad or 0,.32*p*tired)
   out.open=(.12+.10*(.5+.5*sin(t*3.2+(seed or 0)*6.283)))*p*tired
  end
 elseif mood=='effort' then out.angry=.38*p out.tight=.32*p*pulse out.frown=.26*p
 elseif mood=='dying' then out.blink=.55*p out.open=.16*p end
 return out
end
return M
