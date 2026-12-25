-- What a ragdoll's muscles want (the life layer; ADR 0532): poses given as anatomical joint angles, each coming, holding and
-- going in its own time, mixed into one wish per joint. The dynamic joints (anatomy_model.lua, A.Step) turn the wish into
-- moments between two bodies, inside the physics step: a muscle here can pull a limb, never push the body about.
-- Arithmetic only, so tools/tests/hotloader_life_harness.lua runs it under LuaJIT and draws the poses.
--
-- One table of angles fits every character: degrees from the anatomical neutral, as A.JOINTS measures them (arms at the
-- sides). Strengths are those of a 70 kg adult; the joints scale them to the ragdoll and to the game's gravity (half as strong
-- again as Earth's). They are about two thirds of what a person has at most: enough to hold up a head (5 N m, and a pose uses
-- half of the strength), an arm (7 to 10) or a thigh with the knee bent (30 when level), or to bend the trunk while lying,
-- never enough to stand.
mmdhl=mmdhl or {}
mmdhl.life=mmdhl.life or {}
local B=mmdhl.life.body or {} mmdhl.life.body=B
local min,max,abs,exp,sin=math.min,math.max,math.abs,math.exp,math.sin
local function clamp(v,a,b) if v<a then return a elseif v>b then return b end return v end
local function smooth(t) if t<=0 then return 0 elseif t>=1 then return 1 end return t*t*(3-2*t) end
-- Where on its way up a curve has that height.
local function unsmooth(e) if e<=0 then return 0 elseif e>=1 then return 1 end return .5-sin(math.asin(1-2*e)/3) end
-- What can be moved: name, the joint (the body below it), the angle's id in A.JOINTS, newton metres a degree and at most.
B.CHANNELS={
 {'lumbar',1,'flex',2,60},{'lumbarSide',1,'side',1.5,40},{'chest',2,'flex',1.8,52},{'chestSide',2,'side',1.3,34},{'chestTurn',2,'turn',1,26},
 {'neck',3,'flex',.95,22},{'neckSide',3,'side',.8,18},{'neckTurn',3,'turn',.5,11},
 {'armL',5,'flex',.95,34},{'outL',5,'abd',.8,28},{'rotL',5,'rot',.6,18},{'elbowL',6,'flex',.42,15},
 {'armR',9,'flex',.95,34},{'outR',9,'abd',.8,28},{'rotR',9,'rot',.6,18},{'elbowR',10,'flex',.42,15},
 {'hipL',12,'flex',2.8,84},{'legL',12,'abd',1,28},{'kneeL',13,'flex',1,36},
 {'hipR',15,'flex',2.8,84},{'legR',15,'abd',1,28},{'kneeR',16,'flex',1,36},
 -- (A hand closes toward its palm, toes go up: what a nerve moves first and most.)
 {'wristL',7,'flex',.1,3.5},{'wristR',11,'flex',.1,3.5},{'footL',14,'flex',.9,24},{'footR',17,'flex',.9,24},
}
B.COUNT=#B.CHANNELS
B.AT={} for i,c in ipairs(B.CHANNELS) do B.AT[c[1]]=i end
-- Which side of the body a carrier's bone belongs to and what part it is. (Bone order of every carrier: hotloader's
-- physics bones by name; the server gives the physics body, 0..17.)
B.PART={[0]='belly','belly','chest','head','armL','armL','armL','armL','armR','armR','armR','armR','legL','legL','legL','legR','legR','legR'}

-- Poses. Angles by channel; what is not named is left alone. rise, hold, fall: seconds; give: how much of the strength.
B.POSES={
 -- Pulled together by pain: knees up, trunk bent, chin down.
 curl={rise=.9,hold=2.5,fall=2.4,give=.5,{lumbar=20,chest=18,neck=24,hipL=62,hipR=50,kneeL=78,kneeR=64,legL=2,legR=2}},
 -- The arms before the face.
 guard={rise=.16,hold=.9,fall=.8,give=.9,{chest=10,neck=22,armL=88,outL=12,rotL=8,elbowL=122,armR=80,outR=12,rotR=8,elbowR=126}},
 -- Taken off her feet: everything draws in for a moment.
 tuck={rise=.14,hold=.4,fall=.9,give=.75,{lumbar=10,chest=8,neck=12,armL=34,outL=16,elbowL=88,armR=30,outR=16,elbowR=92,hipL=46,hipR=38,kneeL=64,kneeR=56}},
 -- Falling: arms toward the ground, legs a little bent, face away.
 brace={rise=.15,hold=1.6,fall=.5,give=.95,{lumbar=-4,neck=-14,armL=84,outL=26,rotL=-10,elbowL=34,armR=84,outR=26,rotR=-10,elbowR=34,hipL=30,hipR=36,kneeL=40,kneeR=48}},
 -- A start: chin in, shoulders up, elbows in.
 duck={rise=.06,hold=.12,fall=.5,give=.8,{chest=8,neck=20,armL=18,outL=12,elbowL=62,armR=18,outR=12,elbowR=62}},
 -- Carried (renewed while it lasts): legs drawn in, arms before her, one side more than the other.
 carry={rise=.45,hold=.45,fall=1.2,give=.62,{lumbar=6,chest=4,hipL=46,hipR=30,kneeL=64,kneeR=46,legL=2,legR=3,armL=30,outL=12,elbowL=78,armR=24,outR=14,elbowR=84}},
 -- Hanging by the left hand, the other hand reaches across with a bent elbow to keep the upper arm low.
 reach={rise=.7,hold=.45,fall=1,give=.95,{armR=100,outR=-24,rotR=-58,elbowR=99,chestTurn=14,hipL=22,hipR=40,kneeL=34,kneeR=58}},
 -- One leg looks for the ground, the other is drawn up. (Two names, so that one goes while the other comes.)
 search={rise=.42,hold=.12,fall=.6,give=.8,{hipL=58,kneeL=74,hipR=4,kneeR=16,lumbar=6}},
 search2={rise=.42,hold=.12,fall=.6,give=.8,{hipL=58,kneeL=74,hipR=4,kneeR=16,lumbar=6}},
 -- Head down, by a leg: she bends up, the arms before her head.
 upside={rise=.5,hold=.45,fall=1,give=.75,{lumbar=20,chest=16,armL=66,outL=18,elbowL=70,armR=58,outR=18,elbowR=78}},
 -- Held up, she pulls: one leg more than the other, and it ends soon.
 pull={rise=.28,hold=.45,fall=1.1,give=.7,{lumbar=12,chest=8,neck=10,hipL=52,hipR=30,kneeL=66,kneeR=44,legL=4,elbowL=66,elbowR=58,armR=14}},
 -- Sitting (renewed while she does and is awake): the back straight over the hips, so that she sinks neither to the side nor
 -- onto her knees.
 sit={rise=.18,hold=.6,fall=1.6,give=.95,{lumbar=10,lumbarSide=0,chest=5,chestSide=0,chestTurn=0,hipL=86,hipR=86}},
 -- Somebody or something on her: she gathers herself, and pushes; on her front she pushes against the ground.
 gather={rise=.38,hold=.2,fall=.45,give=.85,{neck=20,chest=8,armL=62,outL=14,rotL=-22,elbowL=112,armR=56,outR=14,rotR=-22,elbowR=118,hipL=54,kneeL=80,hipR=40,kneeR=62}},
 heave={rise=.24,hold=.55,fall=.7,give=1,{neck=24,chest=13,chestTurn=18,lumbar=7,lumbarSide=9,armL=86,outL=8,elbowL=20,armR=78,outR=12,elbowR=28,hipL=30,kneeL=44,hipR=10,kneeR=16}},
 -- (On her front: the back straightens and the arms push.)
 press_up={rise=.5,hold=.6,fall=.9,give=1,{neck=-32,chest=-10,lumbar=-15,armL=46,outL=32,elbowL=60,armR=42,outR=32,elbowR=66,hipL=16,kneeL=34,hipR=4,kneeR=12}},
 -- Under water: strokes, one arm more than the other; a hand for the surface; and out of it a hand over the wet face, a cough
 -- that goes through the whole trunk.
 paddle={rise=.26,hold=.06,fall=.36,give=.85,{neck=-12,armL=74,outL=58,elbowL=38,armR=30,outR=68,elbowR=72,hipL=36,kneeL=54,hipR=6,kneeR=18}},
 -- (Out of air: the arms claw upward, one after the other, the trunk turns with them, the legs kick.)
 claw={rise=.17,hold=.02,fall=.24,give=1,{neck=-18,neckTurn=10,chest=-6,chestTurn=26,lumbarSide=10,armL=101,outL=28,elbowL=54,armR=14,outR=36,elbowR=96,hipL=62,kneeL=88,hipR=-8,kneeR=14}},
 -- Somebody who comes to on her front: up on her arms with her face to whoever is beside her, and then her cheek stays on the ground, not
 -- her nose. (As made: to her left.)
 comes_up={rise=.7,hold=1,fall=1.3,give=1,{neck=-30,neckTurn=46,chest=-10,lumbar=-15,armL=46,outL=32,elbowL=60,armR=42,outR=32,elbowR=66,hipL=16,kneeL=34,hipR=4,kneeR=12}},
 cheek={rise=.5,hold=6,fall=2.5,give=.6,{neckTurn=58,neck=-6}},
 surface={rise=.4,hold=.5,fall=.7,give=.95,{neck=-22,armL=103,outL=18,elbowL=45,armR=44,outR=56,elbowR=60,hipL=10,kneeL=20,hipR=40,kneeR=58}},
 wipe={rise=.5,hold=.7,fall=.8,give=.8,{neck=14,armL=70,outL=18,rotL=-20,elbowL=122}},
 cough={rise=.1,hold=.12,fall=.55,give=.95,{lumbar=16,chest=18,neck=24,armL=26,outL=10,elbowL=64,armR=22,outR=10,elbowR=70,hipL=22,hipR=18,kneeL=26,kneeR=22}},
 -- (The same on her front, where the ground is in the way of a bend.)
 cough_front={rise=.11,hold=.07,fall=.5,give=1,{neck=-10,chest=-10,lumbar=-15,armL=40,outL=30,elbowL=66,armR=36,outR=30,elbowR=72,hipL=12,kneeL=24}},
 pumped={rise=.08,hold=.05,fall=.35,give=.35,{neck=-6,outL=14,outR=14}},
 -- Lying at ease: a knee drawn up; a hand laid on the belly.
 knee={rise=1.7,hold=2.6,fall=3.2,give=.5,{hipL=46,kneeL=74,legL=0}},
 lay={rise=1.5,hold=6,fall=3,give=.45,{armL=26,outL=4,rotL=-60,elbowL=96}},
 -- Cold and out of the water: arms round herself, knees up.
 hug={rise=1.1,hold=5,fall=2.4,give=.55,{lumbar=10,chest=12,neck=16,armL=42,outL=-6,rotL=-62,elbowL=108,armR=36,outR=-6,rotR=-62,elbowR=114,hipL=34,hipR=26,kneeL=52,kneeR=42}},
 -- The last of it: an arm draws in a little and lets go.
 twitch={rise=.12,hold=.1,fall=.7,give=.45,{elbowL=52,armL=20,neck=10,hipL=18,kneeL=26}},
 -- Back to rest.
 settle={rise=.6,hold=.8,fall=1.6,give=.35,{lumbar=4,chest=3,neck=4,elbowL=24,elbowR=28,armL=8,armR=10}},
}
-- The hand to the wound, by where it is: the other hand to an arm, both to the trunk, one to a leg.
B.WOUND={
 belly={chest=10,lumbar=8,neck=16,armL=26,outL=38,rotL=-58,elbowL=122,armR=22,outR=36,rotR=-58,elbowR=124,hipL=34,kneeL=44},
 chest={chest=10,neck=18,armL=40,outL=14,rotL=-54,elbowL=122,armR=36,outR=14,rotR=-54,elbowR=125},
 head={neck=16,armL=70,outL=18,rotL=-20,elbowL=122,armR=58,outR=14,rotR=-18,elbowR=120},
 -- (The wounded arm comes to the belly, the other hand over it.)
 armL={chest=8,lumbar=8,neck=14,neckTurn=24,armL=0,outL=20,rotL=-50,elbowL=96,armR=26,outR=4,rotR=-54,elbowR=106},
 armR={chest=8,lumbar=8,neck=14,neckTurn=-24,armR=0,outR=20,rotR=-50,elbowR=96,armL=26,outL=4,rotL=-54,elbowL=106},
 legL={lumbar=8,chest=6,neck=20,armL=2,outL=0,rotL=10,elbowL=22,hipL=34,kneeL=46},
 legR={lumbar=8,chest=6,neck=20,armR=2,outR=0,rotR=10,elbowR=22,hipR=34,kneeR=46},
}
-- A jerk away from a blow, on top of how she lies at that moment (degrees from there): the struck part first.
B.JERK={
 belly={lumbar=16,chest=10,neck=10,hipL=16,hipR=14,elbowL=20,elbowR=20},
 chest={lumbar=6,chest=14,neck=16,elbowL=26,elbowR=26,outL=10,outR=10},
 head={neck=-22,neckTurn=26,neckSide=9,chest=-5,elbowL=14,elbowR=14,armL=10,armR=10},
 armL={elbowL=46,armL=18,outL=-10,neckTurn=-10,neckSide=-8,chestTurn=-8,elbowR=14},
 armR={elbowR=46,armR=18,outR=-10,neckTurn=10,neckSide=8,chestTurn=8,elbowL=14},
 legL={hipL=34,kneeL=40,lumbar=8,neck=8,elbowL=14},
 legR={hipR=34,kneeR=40,lumbar=8,neck=8,elbowR=14},
}

-- The same pose with left and right exchanged.
local SIDEWAYS={lumbarSide=true,chestSide=true,chestTurn=true,neckSide=true,neckTurn=true}
function B.Mirror(angles)
 -- Templates live as long as this module. Relative offsets sampled from one body live for one act.
 B.mirrored=B.mirrored or setmetatable({},{__mode='k'})
 local m=B.mirrored[angles]
 if not m then
  m={} B.mirrored[angles]=m
  for name,v in pairs(angles) do
   if SIDEWAYS[name] then m[name]=-v else local side=name:sub(-1) m[side=='L' and name:sub(1,-2)..'R' or side=='R' and name:sub(1,-2)..'L' or name]=v end
  end
 end
 return m
end

-- One ragdoll's muscles: layers (poses on their way), want (degrees) and share (0..1) by channel.
function B.New() return {layers={},want={},share={},stiff={},over={},on=false,strength=1,was={}} end
-- A wish that has not changed for this long (seconds) stands: the ragdoll may come to rest with it, and a body that sleeps keeps
-- the pose the muscles gave it (anatomy.lua). It is woken when the wish changes.
B.STANDS=1.2
B.MOST_LAYERS=6
-- Starts a pose, or takes the running one of that name up again. o: give (0..1, on the pose's own), hold, rise, fall, part
-- (a B.PART name, for 'wound' and 'flinch'), base (the angles she has now, by channel, for 'flinch'), mirror (left for right);
-- angles (its own, for a name of the caller's: with base they count from how she lies), shake (degrees of a fine tremble), back
-- (a jerk: the limb is led there and back again, instead of being let go of there), stiff (how many times harder than usual it pulls
-- for each degree: a small jerk needs the whole muscle, or it does not even lift a hand), lead (a movement on purpose: the limbs are led
-- from where they are, base, to the pose's angles in the time of `rise`, with the whole strength from the start; a pose without it
-- pulls the harder the farther she is from it, so one she nearly lies in already would not move her at all), over (the muscle's most,
-- times this: 1.5 is all a person has).
function B.Play(b,now,name,o)
 local pose,angles=B.POSES[name],nil
 if o and o.angles then pose,angles=pose or B.FLINCH_TIMES,o.angles
 elseif pose then angles=pose[1]
 elseif name=='wound' then pose,angles=B.WOUND_TIMES,B.WOUND[o and o.part or 'belly'] or B.WOUND.belly
 elseif name=='flinch' then pose,angles=B.FLINCH_TIMES,B.JERK[o and o.part or 'chest'] or B.JERK.chest
 else return nil end
 if o and o.mirror then angles=B.Mirror(angles) end
 local layers=b.layers
 local layer
 for i=1,#layers do if layers[i].name==name then layer=layers[i] break end end
 local from=0
 if layer then
  from=B.Envelope(layer,now)
  -- A smaller echo uses the same base and direction. Start at the previous excursion
  -- in the new scale, so the angle is continuous where the two pulses meet.
  if o and o.echo and o.echo>0 then from=min(1,from/o.echo) end
 else
  if #layers>=B.MOST_LAYERS then table.remove(layers,1) end
  layer={name=name} layers[#layers+1]=layer b.stands=false
 end
 layer.rise=(o and o.rise or pose.rise) layer.hold=(o and o.hold or pose.hold) layer.fall=(o and o.fall or pose.fall)
 -- (What is led needs no share of the strength of its own: its pace is its angles'.)
 layer.give=o and o.lead and min(1,o.give or 1) or pose.give*(o and o.give or 1)
 -- (A pose taken up again goes on from where it stood.)
 layer.at=now-layer.rise*unsmooth(from)
 layer.angles=angles layer.lead=o and o.lead and o.base~=nil or nil layer.base=(name=='flinch' or o and (o.angles or o.lead)) and o and o.base or nil
 layer.went,layer.wants,layer.recoil=0,o and o.wants or nil,o and o.recoil or nil
 layer.shake=o and o.shake or nil layer.back=o and o.back or nil layer.stiff=o and o.stiff or nil layer.over=o and o.over or nil
 b.on=true
 return layer
end
B.WOUND_TIMES={rise=.5,hold=2.4,fall=1.5,give=.7}
B.FLINCH_TIMES={rise=.05,hold=.09,fall=.26,give=1}
function B.Envelope(layer,now)
 local t=now-layer.at
 if t<layer.rise then return smooth(t/max(.01,layer.rise)) end
 t=t-layer.rise
 if t<layer.hold then return 1 end
 local u=(t-layer.hold)/max(.01,layer.fall)
 -- On a fresh impact a bent limb can catch briefly on the way down. Join each segment at
 -- zero speed so the second motion reads as a weaker release, with no second kick.
 if layer.recoil and layer.recoil>0 then
  if u<.36 then return 1-.62*smooth(u/.36) end
  if u<.56 then return .38+layer.recoil*smooth((u-.36)/.20) end
  return (.38+layer.recoil)*(1-smooth((u-.56)/.44))
 end
 return 1-smooth(u)
end
-- Lets go: of one pose, or of all, in `seconds`.
function B.Let(b,now,name,seconds)
 for i=1,#b.layers do
  local l=b.layers[i]
  if name==nil or l.name==name then local e=B.Envelope(l,now) l.rise,l.hold,l.fall=0,0,seconds or .3 l.at=now l.give=l.give*e end
 end
end
-- A pose that is running goes on as it is.
function B.Renew(b,now,name) for i=1,#b.layers do local l=b.layers[i] if l.name==name then l.at=min(l.at,now-l.rise) if now-l.at>l.rise+l.hold then l.at=now-l.rise-l.hold*.5 end return true end end return false end
-- A wish that stands as long as it is renewed: where the head should be (degrees of the neck), how strongly.
function B.Head(b,flex,side,turn,give)
 b.head=b.head or {0,0,0,0}
 local h=b.head
 if abs(h[4]-give)>.07 or give>.05 and (abs(h[1]-flex)>4 or abs(h[2]-side)>4 or abs(h[3]-turn)>4) then b.stands=false end
 h[1],h[2],h[3],h[4]=flex,side,turn,give
 if give>0 then b.on=true end
end
-- The neck's angles (degrees: bent, to the side, turned) that make the head look along x, y, z (world, one long), and how well
-- it can: 1 within easy reach, 0 behind her. st: the joints' record of the ragdoll (anatomy.lua), A: mmdhl.anatomy. The
-- crown stays over the shoulders: no tilt she would not choose herself.
B.NECK={flex=40,side=24,turn=64}
-- Where the chest's front and its up (toward the head) point in the world: fx, fy, fz, ux, uy, uz; nil without a body.
function B.Chest(A,st)
 local chest=st.bodies[2] if not IsValid(chest) then return nil end
 local plan=st.plan local F,U=plan.frame.F,plan.frame.U
 local a=chest:GetAngles() local qx,qy,qz,qw=A.AngleQuat(a.p,a.y,a.r)
 local c=plan.qn[2]
 local rx,ry,rz,rw=A.QMul(qx,qy,qz,qw,-c[1],-c[2],-c[3],c[4])
 local fx,fy,fz=A.QRot(rx,ry,rz,rw,F[1],F[2],F[3])
 local ux,uy,uz=A.QRot(rx,ry,rz,rw,U[1],U[2],U[3])
 return fx,fy,fz,ux,uy,uz
end
-- How she lies: how far her front, and how far her left side, point up (-1 to 1 each), or nil.
function B.Lies(A,st)
 local fx,fy,fz,ux,uy=B.Chest(A,st)
 if fz then return fz,ux*fy-uy*fx end
end
function B.HeadAngles(A,st,x,y,z)
 local chest=st.bodies[2] if not IsValid(chest) then return nil end
 local plan=st.plan local F,L,U=plan.frame.F,plan.frame.L,plan.frame.U
 local a=chest:GetAngles() local qx,qy,qz,qw=A.AngleQuat(a.p,a.y,a.r)
 local _,_,_,ux,uy,uz=B.Chest(A,st)
 local along=ux*x+uy*y+uz*z
 ux,uy,uz=ux-x*along,uy-y*along,uz-z*along
 local l ux,uy,uz,l=A.Norm(ux,uy,uz)
 if l<.2 then return nil end
 local lx,ly,lz=A.Cross(ux,uy,uz,x,y,z)
 -- The rotation that takes her front, left and up there, as a quaternion.
 local function m(r,k) return (r==1 and x or r==2 and y or z)*F[k]+(r==1 and lx or r==2 and ly or lz)*L[k]+(r==1 and ux or r==2 and uy or uz)*U[k] end
 local m11,m22,m33=m(1,1),m(2,2),m(3,3)
 local hx,hy,hz,hw
 local t=m11+m22+m33
 if t>0 then local s=2*(t+1)^.5 hw=s/4 hx,hy,hz=(m(3,2)-m(2,3))/s,(m(1,3)-m(3,1))/s,(m(2,1)-m(1,2))/s
 elseif m11>m22 and m11>m33 then local s=2*(1+m11-m22-m33)^.5 hx=s/4 hw,hy,hz=(m(3,2)-m(2,3))/s,(m(1,2)+m(2,1))/s,(m(1,3)+m(3,1))/s
 elseif m22>m33 then local s=2*(1+m22-m11-m33)^.5 hy=s/4 hw,hx,hz=(m(1,3)-m(3,1))/s,(m(1,2)+m(2,1))/s,(m(2,3)+m(3,2))/s
 else local s=2*(1+m33-m11-m22)^.5 hz=s/4 hw,hx,hy=(m(2,1)-m(1,2))/s,(m(1,3)+m(3,1))/s,(m(2,3)+m(3,2))/s end
 local b=plan.qn[3]
 local head={A.QNorm(A.QMul(hx,hy,hz,hw,b[1],b[2],b[3],b[4]))}
 local from={qx,qy,qz,qw}
 local flex,side,turn=A.JointAngle(plan,3,from,head,'flex'),A.JointAngle(plan,3,from,head,'side'),A.JointAngle(plan,3,from,head,'turn')
 if not (flex and side and turn) then return nil end
 local far=max(abs(flex)/B.NECK.flex,abs(side)/B.NECK.side*.8,abs(turn)/B.NECK.turn)
 local reach=clamp(2.1-far*1.05,0,1)
 return clamp(flex,-B.NECK.flex,B.NECK.flex),clamp(side,-B.NECK.side,B.NECK.side),clamp(turn,-B.NECK.turn,B.NECK.turn),reach
end
-- Where her joints are now, by channel (degrees); nil without a body. A: mmdhl.anatomy, st: its record of the ragdoll.
local q={} for i=0,17 do q[i]={0,0,0,1} end
function B.Angles(A,st)
 for i=0,17 do local ph=st.bodies[i] if not IsValid(ph) then return nil end local a=ph:GetAngles() local t=q[i] t[1],t[2],t[3],t[4]=A.AngleQuat(a.p,a.y,a.r) end
 A.Angles(st.plan,q)
 local out={}
 for c,ch in ipairs(B.CHANNELS) do local j=st.plan.jointOf[ch[2]] local e=j and j.byId[ch[3]] out[c]=e and j.angle[e.index] or 0 end
 return out
end
-- Which way a joint's angle has to go for the part behind it to rise: 1 to -1 (near 0: neither way), or nil. a, b: the orientations of
-- the two bodies the joint lies between. (A hand that lies palm down cannot close, the ground is there; it can lift.)
function B.Rises(A,plan,name,a,b)
 local c=B.CHANNELS[B.AT[name] or 0] local j=c and plan.jointOf[c[2]] local e=j and j.byId[c[3]] if not e then return nil end
 local g=A.JointGradients(j,a,b)[e.index] local x,y=A.QRot(b[1],b[2],b[3],b[4],1,0,0)
 return g[1]*y-g[2]*x
end
local qa,qb={},{}
function B.Lifts(A,st,name)
 local c=B.CHANNELS[B.AT[name] or 0] local j=c and st.plan.jointOf[c[2]] if not j then return nil end
 local parent,child=st.bodies[j.parent],st.bodies[j.child] if not (IsValid(parent) and IsValid(child)) then return nil end
 local a,b=parent:GetAngles(),child:GetAngles()
 qa[1],qa[2],qa[3],qa[4]=A.AngleQuat(a.p,a.y,a.r) qb[1],qb[2],qb[3],qb[4]=A.AngleQuat(b.p,b.y,b.r)
 return B.Rises(A,st.plan,name,qa,qb)
end
-- The wish as moments of the joints: called by A.Step between the passive moments and the step (anatomy_model.lua). A
-- muscle pulls toward its angle like a spring with a most it can give; past that most it does not stiffen the joint.
-- (b.ease: 0 to 1, how much of them the joints let through, after a ragdoll was let go of: anatomy.lua.)
function B.Moments(plan,b)
 local ease=b.ease or 1
 if ease<=0 then return end
 for i=1,B.COUNT do
  local s=b.share[i] if s then s=s*ease end
  if s and s>.002 then
   local c=B.CHANNELS[i]
   local j=plan.jointOf[c[2]] local e=j and j.byId[c[3]]
   if e then
    local n=e.index
    local k,most=c[4]*s*(b.stiff[i] or 1),c[5]*s*(b.over[i] or 1)
    local pull=k*(b.want[i]-j.angle[n])
    if pull>most then pull=most k=k*.15 elseif pull<-most then pull=-most k=k*.15 end
    j.moment[n]=j.moment[n]+pull j.slope[n]=j.slope[n]-k
    -- (How far a twitch really went: a limb she lies on does not.)
    local t=b.twitch if t and t.base and t.wants==i then local d=abs(j.angle[n]-(t.base[i] or 0)) if d>t.went then t.went=d end end
   end
  end
 end
end

-- A tremble shows in what is light: hands and feet, a little in the forearms; seven and a half times a second.
B.SHAKE=2*math.pi*7.5
local SHAKES={[B.AT.wristL]=1,[B.AT.wristR]=1,[B.AT.footL]=.7,[B.AT.footR]=.7,[B.AT.elbowL]=.4,[B.AT.elbowR]=.4}
-- Forward and outward are projections of the same swing from the side. Limit the combined angle after blending,
-- so a second layer or an offset from the current pose cannot ask the shoulder to fold up against the ear.
B.ARM_REACH=110
local function shoulder(want,forward,outward)
 local x,y=want[forward],want[outward]
 local sq=x*x+y*y
 if sq>B.ARM_REACH*B.ARM_REACH then
  local k=B.ARM_REACH/math.sqrt(sq)
  want[forward],want[outward]=x*k,y*k
 end
end
-- Blend the layers into want and share for each channel. Return whether anything pulls.
function B.Step(b,now)
 local want,share,layers=b.want,b.share,b.layers
 local stiff,over=b.stiff,b.over
 for i=1,B.COUNT do want[i],share[i],stiff[i],over[i]=0,0,1,1 end
 local any,shakes=false,false
 for i=#layers,1,-1 do
  local l=layers[i]
  local e=B.Envelope(l,now)
  local far=l.back and e or 1
  -- (Led there and back, the muscle holds on until the end; then it lets go within a tenth of a second.)
  if l.back then
   e=clamp((l.at+l.rise+l.hold+l.fall+.1-now)/.1,0,1)
   -- A longer recoil must not pull a settling body back to the exact pose it had before the blow.
   if l.recoil and now>l.at+l.rise+l.hold then e=e*(.14+.86*far) end
  end
  if l.lead and now-l.at<l.rise+l.hold then far=smooth((now-l.at)/max(.01,l.rise)) e=min(1,(now-l.at)/.1+.2) end
  e=e*l.give
  if e<=.004 and now-l.at>l.rise then
   table.remove(layers,i)
   if l.wants then b.nerved=l end
   if b.twitch==l then b.twitch=nil end
  else
   any=true
   local shake,hard=l.shake,l.stiff
   for name,angle in pairs(l.angles) do
    local c=B.AT[name]
    if hard and hard>stiff[c] then stiff[c]=hard end
    if l.over and l.over>over[c] then over[c]=l.over end
    local to=l.lead and (l.base[c] or 0)+(angle-(l.base[c] or 0))*far or l.base and (l.base[c] or 0)+angle*far or angle
    if shake and SHAKES[c] then to=to+shake*SHAKES[c]*sin(now*B.SHAKE+c*2.1)*min(1,e*4) shakes=true end
    -- The stronger wish counts more: the mean, weighed by the square of each one's strength.
    local w=e*e
    want[c]=want[c]+to*w share[c]=share[c]+w
   end
  end
 end
 for i=1,B.COUNT do if share[i]>0 then want[i]=want[i]/share[i] share[i]=min(1,share[i]^.5) end end
 shoulder(want,B.AT.armL,B.AT.outL)
 shoulder(want,B.AT.armR,B.AT.outR)
 local h=b.head
 if h and h[4]>.004 then
  any=true
  for k=1,3 do
   local c=B.AT[k==1 and 'neck' or k==2 and 'neckSide' or 'neckTurn']
   local s=share[c] local total=s+h[4]
   want[c]=(want[c]*s+h[k]*h[4])/total share[c]=min(1,max(s,h[4]))
  end
 end
 b.on=any
 -- (Told by the wish itself: a little more or less strength behind it moves nobody.)
 local was,same=b.was,true
 for i=1,B.COUNT do
  local s,v=share[i],want[i] local ws,wv=was[i] or 0,was[-i] or 0
  if abs(s-ws)>.07 or s>.05 and abs(v-wv)>4 then same=false break end
 end
 if not same then for i=1,B.COUNT do was[i],was[-i]=share[i],want[i] end b.changedAt=now end
 b.stands=not shakes and now-(b.changedAt or now)>=B.STANDS
 local k=b.strength or 1
 if k~=1 then for i=1,B.COUNT do share[i]=share[i]*k end end
 return any
end
return B
