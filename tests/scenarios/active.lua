-- The Model Hotloader's active ragdolls (ADR 0303, ADR 0305, ADR 0307) outside the game: active_model.lua's
-- arithmetic on a made-up carrier, and active.lua with the files it includes on a made-up game (stubs of the API they
-- use and of the engine's module).
-- Usage: luajit hotloader_active_harness.lua <scenario> <the add-on's lua/mmdhl folder>
-- Prints "PASS <scenario>"; any failure is an error (exit code 1). test_hotloader_active.py runs every scenario.
local scenario,folder=arg[1],arg[2]
assert(scenario and folder,'usage: luajit hotloader_active_harness.lua <scenario> <lua/mmdhl folder>')
local function check(ok,what) if not ok then error('FAILED: '..tostring(what),2) end end
local function near(a,b,tolerance,what) if math.abs(a-b)>(tolerance or 1e-4) then error(string.format('FAILED: %s: %.5f is not %.5f',tostring(what),a,b),2) end end

-- A ValveBiped carrier of a character 62 inches tall, facing -X with its left at -Y (as the Hotloader's carriers
-- are), arms out in an A pose: 18 physical bones, the spine's and neck's other bones, and fingers and a toe that
-- nothing physical hangs from. {name, parent's name, x, y, z, physical body or -1}
local BONES={
 {'Pelvis',nil,0,0,38,0},{'Spine','Pelvis',0,0,38.1,-1},{'Spine1','Spine',0,0,38.2,1},{'Spine2','Spine1',0,0,41,-1},
 {'Spine4','Spine2',0,0,45,2},{'Neck1','Spine4',0,0,52,-1},{'Head1','Neck1',0,0,55,3},{'forward','Head1',-2,0,55,-1},
 {'L_Clavicle','Spine4',0,-1,51,4},{'L_UpperArm','L_Clavicle',0,-4,50,5},{'L_Forearm','L_UpperArm',0,-11,45,6},
 {'L_Hand','L_Forearm',0,-18,40,7},{'L_Finger1','L_Hand',0,-20,38,-1},{'L_Finger11','L_Finger1',0,-21,37,-1},
 {'R_Clavicle','Spine4',0,1,51,8},{'R_UpperArm','R_Clavicle',0,4,50,9},{'R_Forearm','R_UpperArm',0,11,45,10},
 {'R_Hand','R_Forearm',0,18,40,11},
 {'L_Thigh','Pelvis',0,-3,37,12},{'L_Calf','L_Thigh',0,-3,20,13},{'L_Foot','L_Calf',0,-3,3,14},{'L_Toe0','L_Foot',-5,-3,1,-1},
 {'R_Thigh','Pelvis',0,3,37,15},{'R_Calf','R_Thigh',0,3,20,16},{'R_Foot','R_Calf',0,3,3,17},
}
local function makeRig(change)
 local index,bones={}, {}
 for k,b in ipairs(BONES) do
  index[b[1]]=k-1
  local name=b[1]=='forward' and 'ValveBiped.forward' or 'ValveBiped.Bip01_'..b[1]
  -- A turn about the upright that differs by bone: a rig's bones point their own ways.
  local a=math.rad(11*k) *.5
  bones[k]={name=name,parent=b[2] and index[b[2]] or -1,physics=b[6],position={b[3],b[4],b[5]},rotation={0,0,math.sin(a),math.cos(a)}}
 end
 -- The feet's hulls, in their bones' frames (a turn about the upright): soles on the model's ground, 3 under the ankles.
 local hull={{-6,-1,-3},{2,-1,-3},{2,1,-3},{-6,1,-3},{0,0,1},{-3,0,.5}}
 local rig={key='rig-a',bones=bones,bodies={{name='ValveBiped.Bip01_Pelvis',hull={{0,0,-50}}},
  {name='ValveBiped.Bip01_L_Foot',hull=hull},{name='ValveBiped.Bip01_R_Foot',hull=hull}}}
 if change then change(rig,index) end
 return rig
end

mmdhl={}
local M=dofile(folder..'/active_model.lua')
local scenarios={}

function scenarios.skeleton()
 local rig=makeRig()
 local s=assert(M.Skeleton(rig))
 -- The 18 physical bones and the three between them and the root; fingers, the toe and the head's marker stay out.
 check(s.count==21,'21 bones, got '..tostring(s.count))
 check(#s.parents==21 and #s.positions==63 and #s.rotations==84 and #s.parts==21 and #s.joints==21 and #s.physics==21,'the tables\' lengths')
 local seen,parts={},{}
 for k=1,21 do
  check(s.parents[k]<k-1,'bone '..k..' comes after its parent')
  if s.physics[k]>=0 then check(not seen[s.physics[k]],'a body twice') seen[s.physics[k]]=true check(s.parts[k]>=0,'a physical bone on no part') end
  if s.parts[k]>=0 then check(not parts[s.parts[k]],'part '..s.parts[k]..' twice') parts[s.parts[k]]=true end
 end
 for i=0,17 do check(seen[i],'body '..i..' missing') end
 -- Every part but the one above the hips' joint has a bone to turn with; the hips are the root.
 for p=0,20 do check(parts[p],'no bone on part '..p) end
 check(s.parents[1]==-1 and s.parts[1]==0 and s.physics[1]==0,'the hips first')
 -- The spine's first three bones give the fit no joint (the module seats the hips and the lower spine from the hip
 -- joints); Spine4, where the carrier's own ragdoll bends, the neck and the head give theirs.
 local joints={}
 for k=1,21 do if s.joints[k]>=0 then check(not joints[s.joints[k]],'joint '..s.joints[k]..' twice') joints[s.joints[k]]=true end end
 check(not joints[7] and not joints[8] and not joints[9] and joints[10] and joints[11] and joints[12],'the spine\'s joints')
 for _,j in ipairs({0,1,2,3,4,5,6,13,14,15,16,17,18,19,20}) do check(joints[j],'joint '..j) end
 near(s.positions[1],0) near(s.positions[3],38) near(s.rotations[4],math.cos(math.rad(11)*.5),1e-6,'the hips\' rotation')
 check(M.PART_OF_BODY[3]==12 and M.PART_OF_BODY[14]==3 and M.BODY_OF_PART[10]==2 and M.BODY_OF_PART[9]==1,'bodies and parts')
 for body=0,17 do check(M.BODY_OF_PART[M.PART_OF_BODY[body]]==body,'body '..body..' and its part') end
 -- What a rig may not be.
 local _,why=M.Skeleton(makeRig(function(r) r.bones[21].physics=-1 end)) check(why and why:find('no body 14'),why)
 _,why=M.Skeleton(makeRig(function(r) r.bones[3].name='ValveBiped.Bip01_Other' end)) check(why and why:find('body 1 is'),why)
 _,why=M.Skeleton(makeRig(function(r) r.bones[2].physics=1 end)) check(why and why:find('body 1'),why)
 _,why=M.Skeleton(makeRig(function(r,i) r.bones[1].parent=i.Spine4 end)) check(why~=nil,'a circle of bones')
 -- Nothing physical may sit above the hips: a root over them that is a body.
 _,why=M.Skeleton(makeRig(function(r)
  table.insert(r.bones,1,{name='ValveBiped.Bip01_R_Foot',parent=-1,physics=17,position={0,0,0},rotation={0,0,0,1}})
  for k=2,#r.bones do r.bones[k].parent=r.bones[k].parent+1 end
  r.bones[26].physics=-1 r.bones[26].name='ValveBiped.Bip01_R_Toe0'
 end))
 check(why=='a body above the hips',tostring(why))
 -- A root over the hips that is no body rides along.
 local rooted=assert(M.Skeleton(makeRig(function(r)
  table.insert(r.bones,1,{name='root',parent=-1,physics=-1,position={0,0,0},rotation={0,0,0,1}})
  for k=2,#r.bones do r.bones[k].parent=r.bones[k].parent+1 end
 end)))
 check(rooted.count==22 and rooted.parts[1]==-1 and rooted.parts[2]==0 and rooted.parents[2]==0,'a root over the hips')
 _,why=M.Skeleton({}) check(why=='no rig',why)
 -- A rig whose bones are not parents first is refused, not laid out wrongly.
 local swapped=makeRig()
 swapped.bones[5],swapped.bones[7]=swapped.bones[7],swapped.bones[5]
 _,why=M.Skeleton(swapped) check(why~=nil,'bones out of order')
end

function scenarios.bind_stand_place()
 local rig=makeRig()
 local bind=assert(M.Bind(rig))
 -- Forward -X, left -Y, up +Z, a right-handed set.
 near(bind.F[1],-1) near(bind.F[2],0) near(bind.L[2],-1) near(bind.U[3],1)
 local cx,cy,cz=bind.L[2]*bind.U[3]-bind.L[3]*bind.U[2],bind.L[3]*bind.U[1]-bind.L[1]*bind.U[3],bind.L[1]*bind.U[2]-bind.L[2]*bind.U[1]
 near(cx,bind.F[1]) near(cy,bind.F[2]) near(cz,bind.F[3])
 near(bind.hips,35,1e-6,'the hips over the ankles') near(bind.ankle,3,1e-6,'the ankles over the ground')
 local stand=M.Stand(bind)
 for _,arm in ipairs({{5,6,7,-1},{9,10,11,1}}) do
  local s,e,h=stand[arm[1]],stand[arm[2]],stand[arm[3]]
  -- The arm hangs: elbow under the shoulder, hand under the elbow, a little out to its own side; lengths kept.
  check(e[3]<s[3]-7 and h[3]<e[3]-7,'the arm hangs')
  check((e[2]-s[2])*arm[4]>0 and math.abs(e[2]-s[2])<2,'a little out')
  local b1,b2=bind.frames[arm[1]],bind.frames[arm[2]]
  local was=math.sqrt((b2[1]-b1[1])^2+(b2[2]-b1[2])^2+(b2[3]-b1[3])^2)
  near(math.sqrt((e[1]-s[1])^2+(e[2]-s[2])^2+(e[3]-s[3])^2),was,1e-4,'the upper arm\'s length')
  near(s[1],b1[1]) near(s[2],b1[2]) near(s[3],b1[3])
  near(e[4]^2+e[5]^2+e[6]^2+e[7]^2,1,1e-5,'a unit rotation')
 end
 -- The rest of the body is the bind pose.
 for _,i in ipairs({0,1,2,3,4,8,12,13,14,15,16,17}) do for k=1,7 do near(stand[i][k],bind.frames[i][k]) end end
 -- The skeleton the engine's body is fitted to: the carrier's with its arms hanging; the carrier's own is untouched.
 local fitted=M.StandSkeleton(bind)
 local s=bind.skeleton
 check(fitted.count==s.count and fitted.parents==s.parents and fitted.parts==s.parts and fitted.joints==s.joints and fitted.physics==s.physics,'the same bones')
 check(#fitted.positions==#s.positions and #fitted.rotations==#s.rotations and fitted.positions~=s.positions,'its own places')
 for body=0,17 do
  local slot=s.slot[body] check(s.physics[slot]==body,'body '..body..' is at its slot')
  local f=({[5]=true,[6]=true,[7]=true,[9]=true,[10]=true,[11]=true})[body] and stand[body] or bind.frames[body]
  for k=1,3 do near(fitted.positions[slot*3-3+k],f[k],1e-9,'body '..body..' place') end
  for k=1,4 do near(fitted.rotations[slot*4-4+k],f[3+k],1e-9,'body '..body..' rotation') end
  for k=1,3 do near(s.positions[slot*3-3+k],bind.frames[body][k],1e-9,'the carrier\'s own skeleton') end
 end
 near(fitted.positions[s.slot[6]*3],stand[6][3]) check(stand[6][3]<bind.frames[6][3]-3,'the forearm hangs lower than the A pose has it')
 -- Placed: the hips over the point, the ground at z, facing the yaw asked for.
 local out=M.Place(bind,stand,100,200,-50,90)
 check(#out==108,'108 numbers')
 near(out[1],100) near(out[2],200) near(out[3],-50+38)
 -- Facing +Y (yaw 90): the left shoulder, on the character's left, is at -X of the hips.
 check(out[5*6+1]<100-3,'the left shoulder at '..out[5*6+1])
 near(out[5*6+2],200,1e-3,'the left shoulder beside the hips')
 -- The feet on the ground height the model has them at.
 near(out[14*6+3],-50+3) near(out[17*6+3],-50+3)
 -- A body's angles are its bind rotation turned with the model: the hips' yaw is their own plus the turn.
 local p,y,r=M.QuatAngles(M.QMul(0,0,math.sin(math.rad(270)*.5),math.cos(math.rad(270)*.5),bind.frames[0][4],bind.frames[0][5],bind.frames[0][6],bind.frames[0][7]))
 near(out[4],p,1e-3) near((out[5]-y+180)%360-180,0,1e-3,'the hips\' yaw') near(out[6],r,1e-3)
 -- The yaw a character faces, from its hips' angles: placed facing 90, it faces 90; facing -120, -120.
 near(M.Facing(bind,out[4],out[5],out[6]),90,1e-3,'facing')
 local turned=M.Place(bind,stand,0,0,0,-120)
 near(M.Facing(bind,turned[4],turned[5],turned[6]),-120,1e-3,'facing')
 -- On its back (the hips pitched a quarter turn about the character's side axis): no facing.
 local s=math.sin(math.rad(45)) local b=bind.frames[0]
 local lx,ly,lz,lw=M.QMul(bind.L[1]*s,bind.L[2]*s,bind.L[3]*s,math.cos(math.rad(45)),b[4],b[5],b[6],b[7])
 check(M.Facing(bind,M.QuatAngles(lx,ly,lz,lw))==nil,'no facing on its back')
 -- A pose between two: the ends are the ends, places go the straight way, turns the short way round.
 local a,c={},{}
 for k=1,108 do a[k]=0 c[k]=0 end
 a[1],a[5]=10,170 c[1],c[5]=20,-170 c[3]=8
 local mid=M.Blend(a,c,.5)
 near(mid[1],15) near(mid[3],4) near(math.abs(mid[5]),180,1e-3,'through 180, not through 0')
 local first,last=M.Blend(a,c,0),M.Blend(a,c,1)
 near(first[1],10) near(first[5],170,1e-3) near(last[1],20) near(last[5],-170,1e-3)
 check(M.Blend(a,c,.5,first)==first,'into the table given')
 -- Angles and quaternions agree both ways.
 for _,a in ipairs({{10,20,30},{-45,170,-120},{80,-95,15}}) do
  local p2,y2,r2=M.QuatAngles(M.AngleQuat(a[1],a[2],a[3]))
  near(p2,a[1],1e-3) near(y2,a[2],1e-3) near(r2,a[3],1e-3)
 end
 local _,why=M.Bind(makeRig(function(r) r.bones[7].position={0,0,38} end)) check(why and why:find('head'),why)
end

function scenarios.soles()
 -- The model's ground from its foot hulls: here 3 under the ankles, at z 0.
 local rig=makeRig()
 local sole,measured=M.Sole(rig) near(sole,0) check(measured==true,'from the hulls')
 local bind=assert(M.Bind(rig)) near(bind.sole,0) near(bind.ankle,3) check(bind.soleMeasured==true,'the bind says so')
 -- A carrier whose bind pose is raised (an NPC carrier's is): the ground rises with it, the ankle's height stays.
 local raised=makeRig(function(r) for _,b in ipairs(r.bones) do b.position[3]=b.position[3]+2.4 end end)
 bind=assert(M.Bind(raised)) near(bind.sole,2.4) near(bind.ankle,3) near(bind.hips,35)
 -- Placed, a raised carrier's feet are where an unraised one's are.
 local out=M.Place(bind,bind.frames,0,0,-50,180) near(out[14*6+3],-50+3) near(out[3],-50+38)
 -- No hull: a little under the lowest bone of the feet (the toe, at 1); a hull that makes no sense: the same.
 local bare=makeRig(function(r) r.bodies=nil end)
 sole,measured=M.Sole(bare) near(sole,1-M.SOLE_UNDER_BONE) check(measured==false,'from the bones')
 bind=assert(M.Bind(bare)) near(bind.ankle,3-(1-M.SOLE_UNDER_BONE))
 local odd=makeRig(function(r) r.bodies[2].hull={{0,0,-30}} r.bodies[3].hull={{0,0,-30}} end)
 sole,measured=M.Sole(odd) near(sole,1-M.SOLE_UNDER_BONE) check(measured==false,'a sole 30 under the ankle is no sole')
 odd=makeRig(function(r) r.bodies[2].hull={{0,0,4}} r.bodies[3].hull={{0,0,4}} end)
 sole,measured=M.Sole(odd) check(measured==false,'a sole over the ankle is no sole')
 -- A root at the ground or a skirt's bone below it is not a foot's bone.
 local rooted=makeRig(function(r) r.bodies=nil r.bones[#r.bones+1]={name='skirt',parent=0,physics=-1,position={0,0,-5},rotation={0,0,0,1}} end)
 sole=M.Sole(rooted) near(sole,1-M.SOLE_UNDER_BONE)
 -- The fit's ankles: near enough is left; the first step is the gap itself, the next a secant step; never past the cap.
 check(M.NextDrop(0,.1)==nil and M.NextDrop(0,-.2)==nil,'near enough')
 near(M.NextDrop(0,2.6),2.6)
 near(M.NextDrop(2.6,-.78,0,2.6),2.0,1e-6,'the secant step')
 near(M.NextDrop(0,30),M.SOLE_MOST) near(M.NextDrop(0,-30),-M.SOLE_MOST)
 check(M.NextDrop(M.SOLE_MOST,5,0,30)==nil,'at the cap it stops')
end

function scenarios.damage()
 local D=M.DMG
 check(M.Kind(D.BULLET)=='shot' and M.Kind(D.BUCKSHOT)=='shot' and M.Kind(D.SNIPER)=='shot' and M.Kind(D.AIRBOAT)=='shot','shots')
 check(M.Kind(D.BLAST)=='blast' and M.Kind(D.BLAST_SURFACE)=='blast' and M.Kind(D.BLAST+D.BULLET)=='blast','blasts first')
 check(M.Kind(D.CLUB)=='blow' and M.Kind(D.SLASH)=='blow','blows')
 check(M.Kind(D.SHOCK)=='shock' and M.Kind(D.ENERGYBEAM)=='shock','shocks')
 check(M.Kind(D.BURN)=='fire' and M.Kind(D.SLOWBURN)=='fire' and M.Kind(D.PLASMA)=='fire','fire')
 check(M.Kind(D.CRUSH)=='crush' and M.Kind(D.VEHICLE)=='crush' and M.Kind(D.PHYSGUN)=='crush','crushing')
 check(M.Kind(D.FALL)=='fall','a fall')
 -- What no body reacts to with its muscles.
 for _,bits in ipairs({0,D.POISON,D.DROWN,D.NERVEGAS,D.RADIATION,D.ACID,D.PARALYZE,D.DISSOLVE,D.DISSOLVE+D.BULLET,D.DIRECT}) do check(M.Kind(bits)==nil,'kind of '..bits) end
 check(M.Kind(nil)==nil and M.Kind('x')==nil,'no bits')
 -- A bullet that also never gibs or prevents physics force is still a shot.
 check(M.Kind(D.BULLET+D.PREVENT_PHYSICS_FORCE+D.REMOVENORAGDOLL)=='shot','flags beside the kind')
 -- Health on the engine's scale: full is 200, the knockdown share is 100, a living character never under 50, dead 0.
 near(M.EngineHealth(40,40,.35),200) near(M.EngineHealth(14,40,.35),100) near(M.EngineHealth(0,40,.35),0) near(M.EngineHealth(-5,40,.35),0)
 local last=0
 for health=1,40 do
  local e=M.EngineHealth(health,40,.35)
  check(e>last,'more health, more engine health') last=e
  check(e>=50 and e<=200,'in range')
  check((health/40>=.35)==(e>=100),'on its feet from the knockdown share up ('..health..': '..e..')')
 end
 near(M.EngineHealth(1,40,0),100+100/40,1e-6,'no knockdown share: always on its feet')
 check(M.EngineHealth(60,40,.35)==200,'more than full is full')
 check(M.EngineHealth(10,0,.35)==200,'no full health: what it has is full')
 check(M.EngineHealth(10,100,2)<100,'a share over the top is capped')
 -- A 9 mm round's damage force (about 670) is about 17 newton seconds; none gives one from the damage.
 near(M.ShotPush(670,5,1),17.018,1e-3) near(M.ShotPush(0,25,1),30,1e-6) near(M.ShotPush(670,5,2),34.036,1e-3)
 check(M.ShotPush(1e7,5,1)==M.PUSH_MAX and M.ShotPush(2,5,1)==M.PUSH_MIN,'limits')
 check(M.ShotPush(670,5,0)==0,'no force, no push')
 check(M.BlowImpulse(0,10,1)==45 and M.BlowImpulse(1e7,10,1)==M.BLOW_MAX and M.BlowImpulse(100,10,1)==M.BLOW_MIN,'a blow\'s limits')
 near(M.BlowImpulse(2500,1,1),63.5,1e-3) near(M.BlowImpulse(2500,1,.5),31.75,1e-3)
 local radius,speed=M.Blast(100,80,1)
 near(radius,80*1.6,1e-3,'a blast reaches past the body') near(speed,15/.0254,1e-2,'a grenade at 15 m/s')
 radius,speed=M.Blast(5,10,1) near(radius,3/.0254,1e-2) near(speed,3.6/.0254,1e-2)
 radius,speed=M.Blast(1000,2000,1) near(radius,9/.0254,1e-2) near(speed,18/.0254,1e-2)
end

function scenarios.ground()
 local x0,y0=M.PatchOrigin(103,-47,10,25)
 near(x0,-20) near(y0,-170)
 -- A body anywhere in a cell gets the same sample points; the body is in the patch's middle.
 for dx=-4.9,4.9,2.45 do local a,b=M.PatchOrigin(100+dx,-50+dx,10,25) near(a,-20) near(b,-170) end
 check(x0%10==0 and y0%10==0,'on the grid')
 near(x0+120,100,6,'the middle')
 local patch={x0=-20,y0=-170,cell=10,cells=25,top=60,at=100}
 check(M.PatchStale(nil,0,0,0,0)==true,'no patch')
 check(not M.PatchStale(patch,100,-50,40,100.5),'in the middle, just made')
 -- Out of the middle half, either way.
 check(M.PatchStale(patch,100-61,-50,40,100.5) and M.PatchStale(patch,100+61,-50,40,100.5) and M.PatchStale(patch,100,-50+61,40,100.5),'near an edge')
 check(not M.PatchStale(patch,100-59,-50,40,100.5),'still inside')
 -- Hips that rise near the height the samples started from, or drop far under it.
 check(M.PatchStale(patch,100,-50,51,100.5),'risen') check(not M.PatchStale(patch,100,-50,49,100.5),'not yet')
 check(M.PatchStale(patch,100,-50,19,100.5),'dropped') check(not M.PatchStale(patch,100,-50,21,100.5),'not yet')
 -- Too old.
 check(M.PatchStale(patch,100,-50,40,102.5),'old') check(not M.PatchStale(patch,100,-50,40,104,5),'kept longer on request')
end

local function state(values) local s={} for i=1,35 do s[i]=0 end for name,v in pairs(values or {}) do s[M.S[name]]=v end return s end
function scenarios.decide()
 local o={settle=.7,least=.8,rise=6,limp=12,quiet=1.5,down=.3}
 -- A character on its feet and steady is handed back, but not at once and not while it still moves.
 local st={kind='npc',phase='react',born=0,phaseAt=0,upright=1}
 local standing=state({balancing=1,settled=1})
 check(M.Decide(st,standing,.5,o)==nil,'not before the least time')
 check(M.Decide(st,standing,.9,o)=='handback','steady')
 st.hitAt=.6 check(M.Decide(st,standing,1.0,o)==nil,'hit a moment ago') check(M.Decide(st,standing,1.4,o)=='handback','settled after the hit')
 st.upright=.5 check(M.Decide(st,standing,2,o)==nil,'crouched low, the balance on')
 st.upright=1
 check(M.Decide(st,state({balancing=1,settled=1,fallen=1}),2,o)==nil,'fallen, the balance still on')
 check(M.Decide(st,state({settled=1}),2,o)==nil,'not balancing, still up')
 -- Pulled at, or tied: neither handed back nor taken for down.
 st.held=true
 check(M.Decide(st,standing,3,o)==nil,'held') check(M.Decide(st,state({fallen=1}),9,o)==nil,'held: not down')
 st.held=nil
 -- Not settled by the engine's word, but slow for long enough.
 st.quietAt=nil
 check(M.Decide(st,state({balancing=1,velX=5}),3,o)==nil,'slow since now') check(M.Decide(st,state({balancing=1,velX=5}),3.8,o)=='handback','slow long enough')
 check(M.Decide(st,state({balancing=1,velX=50}),4,o)==nil and st.quietAt==nil,'moving again')
 -- A ragdoll brought to life is never handed back.
 local dummy={kind='dummy',phase='react',born=0,phaseAt=0,upright=1}
 check(M.Decide(dummy,standing,5,o)==nil,'a dummy stays')
 -- Down: fallen (the engine's word) or low, the balance off, and slow for the down time: the game's own ragdoll.
 local down={kind='dummy',phase='react',born=0,phaseAt=0,upright=.2}
 check(M.Decide(down,state({fallen=1,velX=100}),5,o)==nil,'still tumbling')
 check(M.Decide(down,state({fallen=1}),5.1,o)==nil,'slow since now')
 check(M.Decide(down,state({fallen=1}),5.35,o)==nil and M.Decide(down,state({fallen=1}),5.45,o)=='down','slow for the down time')
 down.quietAt=0 check(M.Decide(down,state({}),6,o)=='down','low and slow, whatever the engine calls it')
 down.upright=.7 check(M.Decide(down,state({}),6,o)==nil,'not low') check(M.Decide(down,state({fallen=1}),6,o)=='down','the engine\'s word')
 down.upright=.2 check(M.Decide(down,state({balancing=1,fallen=1}),6,o)==nil,'not while it balances')
 check(M.Decide({kind='npc',phase='react',born=0,phaseAt=0,upright=.2,quietAt=0},state({fallen=1}),6,o)=='down','a living character too')
 -- Getting up by the engine's motion: the module says when it is over.
 local rising={kind='npc',phase='rise',born=0,phaseAt=10,upright=.3,clip=true,riseFor=3}
 check(M.Decide(rising,state({rising=1}),11,o)==nil,'on its way up')
 check(M.Decide(rising,state({rising=2}),12,o)=='risen','the motion is over')
 check(M.Decide(rising,state({}),12,o)=='rise_failed','the module has no get-up under way')
 check(M.Decide(rising,state({rising=1}),18.9,o)==nil and M.Decide(rising,state({rising=1}),19.1,o)=='rise_failed','far too long')
 rising.upright=.95 check(M.Decide(rising,state({rising=1}),11,o)==nil,'the motion decides, not the height')
 -- Helped up by its chest (a body with no such motion): up when the hips are.
 local helped={kind='npc',phase='rise',born=0,phaseAt=10,upright=.3}
 check(M.Decide(helped,state({fallen=1}),11,o)==nil,'on its way up')
 helped.upright=.9 check(M.Decide(helped,state({fallen=1}),11.5,o)=='risen','up, whatever the fallen flag says')
 helped.upright=.3 check(M.Decide(helped,state({fallen=1}),16.1,o)=='rise_failed','it took too long')
 helped.upright=M.RISEN-.01 check(M.Decide(helped,state({fallen=1}),11.5,o)==nil,'not yet up')
 -- Nothing is decided while the picture goes back to the animation.
 check(M.Decide({kind='npc',phase='return',born=0,phaseAt=0,upright=1},state({fallen=1}),50,o)==nil,'on its way back')
 -- A limp body is let go when the engine says it rests, when it has lain slow, or at the latest after the limit.
 local limp={kind='corpse',phase='limp',born=0,phaseAt=30}
 check(M.Decide(limp,state({velZ=-200}),30.5,o)==nil,'falling')
 check(M.Decide(limp,state({resting=1,velZ=-200}),30.5,o)=='release','the engine says it rests')
 check(M.Decide(limp,state({}),31,o)==nil and M.Decide(limp,state({}),32.4,o)==nil and M.Decide(limp,state({}),32.6,o)=='release','slow for a while')
 limp.quietAt=nil
 check(M.Decide(limp,state({velX=100}),42.5,o)=='release','the limit')
 limp.held=true check(M.Decide(limp,state({resting=1}),50,o)==nil,'not while a player pulls at it') limp.held=nil
 -- A limp body never gets up and is never handed back.
 check(M.Decide({kind='npc',phase='limp',born=0,phaseAt=0,upright=1},state({balancing=1,settled=1,velX=100}),5,o)==nil,'limp stays limp')
 -- A fault ends everything.
 for _,phase in ipairs({'react','rise','limp','return'}) do check(M.Decide({kind='npc',phase=phase,born=0,phaseAt=0},state({broken=1}),1,o)=='fault',phase) end
 -- A body that lies as the game's own ragdoll gets up when it has lain slow, unheld, for the get-up time.
 local lying={}
 check(M.DecideDown(lying,50,10,2,false)==nil and lying.quietAt==nil,'still sliding')
 check(M.DecideDown(lying,5,10.5,2,false)==nil and lying.quietAt==10.5,'slow since now')
 check(M.DecideDown(lying,5,12.4,2,false)==nil and M.DecideDown(lying,5,12.5,2,false)=='rise','after the get-up time')
 check(M.DecideDown(lying,5,13,2,true)==nil and lying.quietAt==nil,'held: the count starts again')
 check(M.DecideDown(lying,5,13.1,2,false)==nil and M.DecideDown(lying,29,15.2,2,false)=='rise','after it is let go')
end

function scenarios.shapes_model()
 -- Who carries shapes: the nearest `most` within range; one that has them keeps them against one a little nearer.
 local keep=M.PickShapes({{'a',100,false},{'b',200,false},{'c',300,false},{'d',2000,false}},2,1500)
 check(keep.a and keep.b and not keep.c and not keep.d,'the two nearest')
 keep=M.PickShapes({{'a',100,false},{'b',200,false},{'c',300,true}},2,1500)
 check(keep.a and keep.c and not keep.b,'one that has them keeps them against one a little nearer')
 keep=M.PickShapes({{'a',100,false},{'b',100,false},{'c',300,true}},2,1500)
 check(keep.a and keep.b and not keep.c,'until two are clearly nearer')
 keep=M.PickShapes({{'a',1600,true},{'b',1700,true},{'c',1600,false}},8,1500)
 check(keep.a and not keep.b and not keep.c,'the range, a little further for one that has them')
 check(next(M.PickShapes({{'a',10,true}},0,1500))==nil and next(M.PickShapes({},8,1500))==nil,'none')
 -- A touch: what the prop lost along its own way; a prop that stood, or was sent on faster, lost nothing.
 near(M.TouchImpulse(30,100,0,0,60,0,0),30*40*.0254,1e-9,'slowed')
 near(M.TouchImpulse(10,0,300,0,0,0,300),10*300*.0254,1e-9,'turned aside: all of its way lost')
 near(M.TouchImpulse(10,30,40,0,15,20,0),10*25*.0254,1e-9,'half as fast the same way')
 check(M.TouchImpulse(30,0,0,0,60,0,0)==0 and M.TouchImpulse(30,10,10,10,0,0,0)==0,'a prop that stood: the character walked into it')
 check(M.TouchImpulse(30,100,0,0,160,0,0)==0,'sent on faster')
 near(M.Touch(10,M.TOUCH_FADE,0),5,1e-9,'half after the fade time') near(M.Touch(10,0,2.5),12.5,1e-9) near(M.Touch(nil,5,3),3,1e-9)
 near(M.Touch(8,2*M.TOUCH_FADE,1),3,1e-9)
 -- What a thing that hits a character costs it: the examples of its comment.
 check(math.abs(M.ImpactDamage(300,30,47,1)-19.6)<1,'a crate tossed: '..M.ImpactDamage(300,30,47,1))
 check(math.abs(M.ImpactDamage(411,30,47,1)-38.3)<1,'a crate thrown hard: '..M.ImpactDamage(411,30,47,1))
 check(math.abs(M.ImpactDamage(600,10,47,1)-36.4)<1,'a melon: '..M.ImpactDamage(600,10,47,1))
 check(M.ImpactDamage(600,1200,47,1)>100,'a car')
 check(M.ImpactDamage(80,30,47,1)==0 and M.ImpactDamage(100,30,47,1)<1,'a push is free')
 check(M.ImpactDamage(300,0,47,1)==0 and M.ImpactDamage(300,30,0,1)==0,'nothing weighs nothing')
 near(M.ImpactDamage(300,30,47,.5),M.ImpactDamage(300,30,47,1)/2,1e-9,'the setting')
 -- A player running into a character: whether they meet, how fast the player closes, and the push.
 check(M.Meets(0,0,0,400,0,30,0,0,16,16,3,60)==400,'head on')
 near(M.Meets(0,0,0,300,300,20,20,0,16,16,3,60),300*math.sqrt(2),1e-6,'on the diagonal')
 check(M.Meets(0,0,0,400,0,36,0,0,16,16,3,60)==nil,'not touching') check(M.Meets(0,0,0,400,0,30,0,61,16,16,3,60)==nil,'a floor apart')
 check(M.Meets(0,0,0,-400,0,30,0,0,16,16,3,60)==-400,'running away closes at less than nothing')
 check(M.Meets(0,0,0,400,0,0,0,0,16,16,3,60)==nil,'in one place')
 check(M.RunPush(249,250,1)==nil and M.RunPush(400,0,1)==nil,'under the least, or never')
 near(M.RunPush(250,250,1),250*M.SHOVE_GAIN,1e-9) near(M.RunPush(400,250,1.5),400*M.SHOVE_GAIN*1.5,1e-9)
 -- The body nearest a point.
 local pose={} for i=0,17 do pose[i*6+1],pose[i*6+2],pose[i*6+3]=i*10,0,0 end
 check(M.NearestBody(pose,52,1,0)==5 and M.NearestBody(pose,-100,0,0)==0 and M.NearestBody(pose,1000,0,0)==17,'the nearest body')
end

-- The game ----------------------------------------------------------------------------------------------------------
-- A made-up game for active.lua and active_body.lua: the API they use, a clock, entities with physical bodies, and
-- the engine's module as a recorder. options: old (a module of the first round, without the shapes' functions).
local function game(realm,installed,options)
 options=options or {}
 local w={hooks={},timers={},net={},cvars={physgun_wheelspeed='10',physgun_rotation_sensitivity='0.05'},callbacks={},globals={},required=0,now=10,entities={},created={},parts={},calls={},
  removed={},players={},sents={},states={},index=0,builds=0}
 SERVER,CLIENT=realm=='server',realm=='client'
 FCVAR_ARCHIVE,FCVAR_REPLICATED=128,8192
 -- What the game kept of an earlier run's console variables (options.stored), and a console command that sets one.
 for name,value in pairs(options.stored or {}) do w.cvars[name]=tostring(value) end
 if not options.defaults and w.cvars.mmdhl_active_ragdoll==nil then w.cvars.mmdhl_active_ragdoll='0' w.cvars.mmdhl_active_ragdoll_defaults='5' end
 function RunConsoleCommand(name,value) w.commands=w.commands or {} w.commands[#w.commands+1]={name,value} if value~=nil then w.set(name,value) end end
 MASK_SOLID_BRUSHONLY,SOLID_BSP,SOLID_NONE,SOLID_VPHYSICS,SOLID_BBOX=1,1,0,6,2
 MOVETYPE_VPHYSICS,MOVETYPE_NONE,MOVETYPE_STEP,MOVETYPE_NOCLIP,MOVETYPE_WALK,OBS_MODE_NONE=6,0,3,8,2,0
 COLLISION_GROUP_DEBRIS,DMG_REMOVENORAGDOLL,DMG_CRUSH,DMG_VEHICLE,DMG_FALL=1,4194304,1,16,32
 IN_USE=32
 IN_ATTACK,IN_ATTACK2,TRANSMIT_NEVER=1,2048,0
 HITGROUP_HEAD,HITGROUP_CHEST,HITGROUP_STOMACH,HITGROUP_LEFTARM,HITGROUP_RIGHTARM,HITGROUP_LEFTLEG,HITGROUP_RIGHTLEG=1,2,3,4,5,6,7
 MASK_SOLID,MASK_WATER,CONTENTS_WATER,CONTENTS_SLIME,MOVETYPE_PUSH,EF_BONEMERGE,D_HT,SCHED_NEW_WEAPON=33570827,16432,32,16,7,1,1,63
 NULL={IsValid=function() return false end}
 bit=bit or require('bit')
 local vmeta={}
 vmeta.__index=vmeta
 function Vector(x,y,z) if type(x)=='table' then return setmetatable({x=x.x,y=x.y,z=x.z},vmeta) end return setmetatable({x=x or 0,y=y or 0,z=z or 0},vmeta) end
 vmeta.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end
 vmeta.__sub=function(a,b) return Vector(a.x-b.x,a.y-b.y,a.z-b.z) end
 vmeta.__mul=function(a,b) if type(b)=='number' then return Vector(a.x*b,a.y*b,a.z*b) end return Vector(a*b.x,a*b.y,a*b.z) end
 vmeta.__unm=function(a) return Vector(-a.x,-a.y,-a.z) end
vmeta.__div=function(a,b) return Vector(a.x/b,a.y/b,a.z/b) end
 function vmeta:SetUnpacked(x,y,z) self.x,self.y,self.z=x,y,z end
 function vmeta:Zero() self:SetUnpacked(0,0,0) end
 function vmeta:Set(o) self.x,self.y,self.z=o.x,o.y,o.z end
 function vmeta:Cross(o) return Vector(self.y*o.z-self.z*o.y,self.z*o.x-self.x*o.z,self.x*o.y-self.y*o.x) end
 function vmeta:Rotate(a) local x,y,z,w=M.AngleQuat(a.p,a.y,a.r);self:SetUnpacked(M.QRot(x,y,z,w,self.x,self.y,self.z)) end
 function vmeta:Angle() return Angle(-math.deg(math.atan2(self.z,math.sqrt(self.x*self.x+self.y*self.y))),math.deg(math.atan2(self.y,self.x)),0) end
 function vmeta:Dot(o) return self.x*o.x+self.y*o.y+self.z*o.z end
 function vmeta:Add(o) self.x,self.y,self.z=self.x+o.x,self.y+o.y,self.z+o.z end
 function vmeta:Sub(o) self.x,self.y,self.z=self.x-o.x,self.y-o.y,self.z-o.z end
 function vmeta:Mul(k) self.x,self.y,self.z=self.x*k,self.y*k,self.z*k end
 function vmeta:Length() return math.sqrt(self.x^2+self.y^2+self.z^2) end
 function vmeta:Length2D() return math.sqrt(self.x^2+self.y^2) end
 function vmeta:LengthSqr() return self.x^2+self.y^2+self.z^2 end
 function vmeta:Distance(o) return (self-o):Length() end
 function vmeta:DistToSqr(o) return (self-o):LengthSqr() end
function vmeta:IsZero() return self.x==0 and self.y==0 and self.z==0 end
function isvector(v) return getmetatable(v)==vmeta end
 function vmeta:IsZero() return self.x==0 and self.y==0 and self.z==0 end
 function vmeta:GetNormalized() local l=self:Length() if l<1e-9 then return Vector() end return Vector(self.x/l,self.y/l,self.z/l) end
 function vmeta:Normalize() local l=self:Length() if l>1e-9 then self.x,self.y,self.z=self.x/l,self.y/l,self.z/l end end
 local ameta={}
 ameta.__index=ameta
 function Angle(p,y,r) return setmetatable({p=p or 0,y=y or 0,r=r or 0},ameta) end
 function ameta:SetUnpacked(p,y,r) self.p,self.y,self.r=p,y,r end
 angle_zero=Angle()
 vector_origin=Vector()
 vector_up=Vector(0,0,1)
 -- (Turns about an axis as small ones add up: enough to see a bone lean and come back.)
 function ameta:Zero() self.p,self.y,self.r=0,0,0 end
function ameta:Forward() local p,y=math.rad(self.p),math.rad(self.y) return Vector(math.cos(p)*math.cos(y),math.cos(p)*math.sin(y),-math.sin(p)) end
 function ameta:Up() local x,y,z,w=M.AngleQuat(self.p,self.y,self.r) return Vector(M.QRot(x,y,z,w,0,0,1)) end
 function ameta:Right() local x,y,z,w=M.AngleQuat(self.p,self.y,self.r) return Vector(M.QRot(x,y,z,w,0,-1,0)) end
 function ameta:RotateAroundAxis(axis,degrees) self.p,self.y,self.r=self.p+axis.y*degrees,self.y+axis.z*degrees,self.r+axis.x*degrees end
 function VectorRand() return Vector(.5,-.5,.25) end
 -- (A frame turned about the upright only: what the scenarios need.)
 local function turned(v,yaw) local c,s=math.cos(math.rad(yaw)),math.sin(math.rad(yaw)) return Vector(v.x*c-v.y*s,v.x*s+v.y*c,v.z) end
 function LocalToWorld(lpos,lang,pos,ang) return pos+turned(lpos,ang.y),Angle(lang.p,lang.y+ang.y,lang.r) end
 function WorldToLocal(wpos,wang,pos,ang) return turned(wpos-pos,-ang.y),Angle(wang.p,wang.y-ang.y,wang.r) end
 function RealTime() return w.now end
 function EyePos() return w.eye or Vector() end
 math.AngleDifference=function(a,b) local d=(a-b)%360 if d>180 then d=d-360 end return d end
 -- (The game's table: `game` here is this function.)
 _G.game={GetAmmoName=function(id) return w.ammo and w.ammo[id] or nil end}
 function IsValid(e) return type(e)=='table' and e~=NULL and e.valid==true end
 function istable(t) return type(t)=='table' end
function isstring(s) return type(s)=='string' end
 function isfunction(f) return type(f)=='function' end
 math.Clamp=function(v,a,b) return math.max(a,math.min(b,v)) end
 -- (No dice: the middle of what is asked for. A scenario that is about chance asks for them: options.dice.)
 math.Rand=type(options)=='table' and options.dice and function(a,b) return a+(b-a)*math.random() end or function(a,b) return (a+b)/2 end
 function CurTime() return w.now end
 function SysTime() return w.now end
 function ErrorNoHalt(text) w.errors=(w.errors or '')..text end
 engine={TickInterval=function() return .015 end}
 physenv={GetGravity=function() return Vector(0,0,-600) end}
 local function convar(name,default)
  if w.cvars[name]==nil then w.cvars[name]=tostring(default) end
  return {GetString=function() return w.cvars[name] end,GetBool=function() return (tonumber(w.cvars[name]) or 0)~=0 end,GetInt=function() return math.floor(tonumber(w.cvars[name]) or 0) end,GetFloat=function() return tonumber(w.cvars[name]) or 0 end}
 end
 function CreateConVar(name,default) return convar(name,default) end
 function GetConVar(name) if w.cvars[name]==nil then w.cvars[name]='0' end return convar(name,'0') end
 cvars={AddChangeCallback=function(name,f) w.callbacks[name]=f end}
 -- (Switched on, the tests begin with it awake: the engine's module loaded, its hooks in place, as after the first character's spawn. Those of
 -- the sleep itself begin with what a new game has: options.defaults.)
 function w.set(name,value) local old=w.cvars[name] w.cvars[name]=tostring(value) if w.callbacks[name] then w.callbacks[name](name,old,tostring(value)) end
  if name=='mmdhl_active_ragdoll' and tonumber(value)==1 and realm=='server' and not options.defaults and w.M and w.M.active then w.M.WakeNow() end end
 -- (The game's hook.Call walks its list with next: what is added to it meanwhile can end the walk or be left out.)
 hook={Add=function(event,id,f) w.hooks[event]=w.hooks[event] or {} if w.walks==event and w.hooks[event][id]==nil then w.grew=tostring(id) end w.hooks[event][id]=f end,GetTable=function() return w.hooks end,
  Remove=function(event,id) if w.hooks[event] then w.hooks[event][id]=nil end end,
  Run=function(event,...) w.ran=w.ran or {} w.ran[#w.ran+1]={event,...} for _,f in pairs(w.hooks[event] or {}) do local r=f(...) if r~=nil then return r end end end}
 function w.hookCount(id) local n=0 for _,t in pairs(w.hooks) do if t[id] then n=n+1 end end return n end
 timer={Simple=function(delay,f) w.timers[#w.timers+1]={at=w.now+delay,f=f} end,Create=function() end,Remove=function() end}
 function w.advance(seconds)
  w.now=w.now+seconds
  local due=w.timers w.timers={}
  for _,t in ipairs(due) do if t.at<=w.now then t.f() else w.timers[#w.timers+1]=t end end
 end
 net={Start=function(name) w.net[#w.net+1]={name} end,WriteBool=function(v) local m=w.net[#w.net] m[#m+1]=v end,Broadcast=function() end,
  Receive=function(name,f) w.receive=w.receive or {} w.receive[name]=f end,ReadBool=function() return w.incoming end,WriteEntity=function() end,ReadEntity=function() end}
 util={AddNetworkString=function(name) w.strings=w.strings or {} w.strings[name]=true end,
  IsBinaryModuleInstalled=function(name) w.asked=name return installed==true end,
  -- (Under w.void there is no world.)
  IsInWorld=function(at) return not (w.void and at.z<w.void) end,
  -- The ground is at w.ground (or where w.groundAt says), of the thing w.groundEntity; a sample begins inside
  -- something where w.inside says so; water has its surface at w.water.
  TraceLine=function(t)
   w.traces=(w.traces or 0)+1
   local r=t.output or {}
   if t.mask==MASK_SOLID_BRUSHONLY and t.filter and t.filter.GetClass then return {Hit=w.blockView==true} end
   if t.mask==MASK_WATER then
    local top=w.water
    r.StartSolid=top~=nil and t.start.z<=top r.Hit=top~=nil r.Fraction=r.StartSolid and 0 or .5 r.HitPos=Vector(t.start.x,t.start.y,top or t.endpos.z) r.Entity=NULL
    return r
   end
   r.StartSolid=w.inside~=nil and w.inside(t.start.x,t.start.y)==true r.Hit=true r.Fraction=.5
   r.HitPos=Vector(t.start.x,t.start.y,w.groundAt and w.groundAt(t.start.x,t.start.y) or w.ground or 0) r.Entity=w.groundEntity or NULL
   return r
  end,
  -- A sweep meets w.wall when there is one: an upright wall at x = w.wall.x that faces -x, of the thing w.wall.ent.
  TraceHull=function(t)
   w.sweeps=(w.sweeps or 0)+1
   local r=t.output
   r.StartSolid=w.sweepInside==true r.Hit=false r.Entity=NULL
   local wall=w.wall
   -- (What the sweep's filter leaves out is no wall.)
   if wall and wall.ent and type(t.filter)=='function' and t.filter(wall.ent)==false then wall=nil end
   if wall and not r.StartSolid and t.start.x+t.maxs.x<wall.x and t.endpos.x+t.maxs.x>=wall.x then
    local k=(wall.x-t.maxs.x-t.start.x)/(t.endpos.x-t.start.x)
    r.Hit=true r.HitPos=Vector(wall.x-t.maxs.x,t.start.y+(t.endpos.y-t.start.y)*k,t.start.z) r.HitNormal=Vector(-1,0,0) r.Entity=wall.ent or NULL
   end
   return r
  end,
  -- (Water is wet up to some way over its surface, w.water: the made-up bodies hang where they were put and do
  -- not float as low as real ones.)
  PointContents=function(p) if w.water and p and p.z>w.water+200 then return 0 end return w.contents or 0 end}
 function SetGlobal2String(name,value) w.globals[name]=value end
 function GetGlobal2String(name,default) return w.globals[name] or default end
 function SetGlobal2Bool(name,value) w.globals[name]=value end
 function GetGlobal2Bool(name,default) if w.globals[name]==nil then return default end return w.globals[name] end
 function SafeRemoveEntityDelayed(e,delay) timer.Simple(delay,function() if e.valid then e:Remove() end end) end
 gamemode={Call=function() end}
 properties={Add=function(name,t) w.properties=w.properties or {} w.properties[name]=t end}
 scripted_ents={Register=function(t,class) w.sents[class]=t w.registered=(w.registered or 0)+1 end}
 -- GMod's duplicator as far as a copy goes (ADR 0378): its walk, which leaves out what may not be copied, and the table
 -- its EntitySaver makes of an entity, with the native state the Model Hotloader's own wrapper adds (persistence.lua).
 -- (And GMod's table.Copy: a deep copy that keeps metatables.)
 table.Copy=table.Copy or function(t,seen)
  seen=seen or {}
  if seen[t] then return seen[t] end
  local out=setmetatable({},getmetatable(t)) seen[t]=out
  for k,v in pairs(t) do if type(v)=='table' then out[k]=table.Copy(v,seen) else out[k]=v end end
  return out
 end
 duplicator={}
 function duplicator.GetAllConstrainedEntitiesAndConstraints(ent,list,constraints)
  if not IsValid(ent) or ent.DoNotDuplicate then return end
  list[ent:EntIndex()]=ent
  return list,constraints
 end
 function duplicator.CopyEntTable(ent)
  local data={Class=ent:GetClass(),PhysicsObjects={}}
  for i,p in pairs(ent.bodies or {[0]=ent.phys}) do data.PhysicsObjects[i]={Frozen=not p:IsMotionEnabled() or nil,NoGrav=not p:IsGravityEnabled() or nil} end
  for b,a in pairs(ent.manipulated or {}) do data.BoneManip=data.BoneManip or {} data.BoneManip[b]={a=Angle(a.p,a.y,a.r)} end
  if ent.asset then
   local morphs={} for i=1,3 do morphs[i]=ent.morphs and ent.morphs[i] or 0 end
   data.EntityMods={MMDHLNative={morphs=morphs,eyeTarget=ent.MMDEyeTarget and Vector(ent.MMDEyeTarget) or nil,eyeWorld=not ent:IsRagdoll()}}
  end
  return data
 end
 player={GetAll=function() return w.players end}
 function LocalPlayer() return NULL end
 function print(line) w.printed=(w.printed or '')..tostring(line)..'\n' end
 -- Physical bodies.
 local function physical(x,y,z)
  local p={valid=true,pos=Vector(x,y,z),ang=Angle(0,0,0),motion=true,collide=true,vel=Vector(),spin=Vector(),placed=0,mass=1,asleep=false}
  function p:GetPos() return Vector(self.pos) end
  function p:GetAngles() return Angle(self.ang.p,self.ang.y,self.ang.r) end
  function p:SetPos(v) self.pos=Vector(v) self.placed=self.placed+1 end
  function p:SetAngles(a) self.ang=Angle(a.p,a.y,a.r) end
  function p:GetVelocity() return self.vel end
  function p:GetAngleVelocity() return self.spin end
  function p:EnableMotion(on) if on~=self.motion then self.vel=Vector() self.prev=Vector() end self.motion=on end
  function p:IsMotionEnabled() return self.motion end
  function p:EnableCollisions(on) self.collide=on end
  function p:IsCollisionEnabled() return self.collide end
  function p:Wake() self.woken=(self.woken or 0)+1 self.asleep=false end
  function p:IsAsleep() return self.asleep end
  function p:SetVelocityInstantaneous(v) if self.motion~=false then self.prev=self.vel self.vel=Vector(v) end end
  function p:SetAngleVelocityInstantaneous(v) self.spin=Vector(v) end
  function p:AddAngleVelocity(v) self.spin=self.spin+v end
  function p:AddVelocity(v) self.vel=self.vel+v end
  function p:WorldToLocalVector(v) return v end
  function p:WorldToLocal(v) return v-self.pos end
  function p:LocalToWorld(v) return self.pos+v end
  function p:AddGameFlag(f) self.flags=bit.bor(self.flags or 0,f) end
  function p:ClearGameFlag(f) self.flags=bit.band(self.flags or 0,bit.bnot(f)) end
  function p:HasGameFlag(f) return bit.band(self.flags or 0,f)~=0 end
  function p:EnableGravity(on) self.gravity=on end
  function p:IsGravityEnabled() return self.gravity~=false end
  function p:RecheckCollisionFilter() self.filterChecks=(self.filterChecks or 0)+1 end
  function p:EnableDrag(on) self.drag=on end
  function p:SetDamping(a,b) self.damping={a,b} end
  function p:GetDamping() local d=self.damping or {.1,1.5} return d[1],d[2] end
  function p:SetMass(m) self.mass=m end
  function p:GetMass() return self.mass end
  function p:GetInertia() return self.inertia or Vector(.08,.14,.17) end
  function p:ApplyTorqueCenter(impulse)
   local i=self:GetInertia();self:AddAngleVelocity(Vector(impulse.x/i.x,impulse.y/i.y,impulse.z/i.z))
  end
  function p:SetInertia(value) self.inertia=Vector(value) end
  function p:LocalToWorldVector(v) return Vector(v) end
  function p:GetMassCenter() return Vector(.5,0,0) end
  function p:UpdateShadow(pos,ang,dt) self.shadowTo=Vector(pos) self.shadowAng=ang self.shadowed=(self.shadowed or 0)+1 end
  return p
 end
 -- Entities. A bone's place is the entity's, 38 less the body's number up (and boneOffset aside), turned by its number.
 w.boneIndex={} for i=0,17 do w.boneIndex['ValveBiped.Bip01_'..M.BODIES[i]]=i end
 function w.entity(class,fields)
  w.index=w.index+1
  local e={valid=true,class=class,index=w.index,nw={},pos=Vector(0,0,0),ang=Angle(0,0,0),health=0,solid=true,move=MOVETYPE_STEP,nodraw=false,conditions={},owned={}}
  for k,v in pairs(fields or {}) do e[k]=v end
  function e:GetClass() return self.class end
  function e:EntIndex() return self.index end
  function e:IsRagdoll() return self.class=='prop_ragdoll' end
  function e:IsNPC() return self.class:sub(1,4)=='npc_' end
  function e:IsPlayer() return self.class=='player' end
  function e:IsWorld() return self.world==true end
  function e:IsWeapon() return self.class:sub(1,7)=='weapon_' end
  function e:IsOnFire() return self.onFire==true end
  function e:HasSpawnFlags(f) return self.spawnflags==f end
  function e:GetModelBounds() return Vector(-2,-1,-1),Vector(2,1,1) end
  function e:SetParent(p) self.parent=p end
  function e:AddEffects(v) self.effects=v end
  function e:SetLocalPos(v) self.localPos=v end function e:SetLocalAngles(a) self.localAng=a end
  function e:GetOwner() return self.owner or NULL end
  -- As the game drops an NPC's weapon: at its hand, with physics of its own, no longer its owner's.
  function e:DropWeapon(x)
   w.drops=(w.drops or 0)+1
   if self.weapon==x then self.weapon=nil end
   x.owner=nil x.parent=nil x.pos=Vector(self.pos.x+1,self.pos.y,self.pos.z+40) x.phys=x.phys or physical(x.pos.x,x.pos.y,x.pos.z)
  end
  -- (Whom it hates, and how much; and what somebody has told it of one of them.)
  function e:Disposition(t) local r=self.relations and self.relations[t] if r then return r[1],r[2] end return self.hates==t and D_HT or 3,0 end
  function e:AddEntityRelationship(t,d,p) self.relations=self.relations or {} self.relations[t]={d,p} end
  function e:CapabilitiesGet() return self.caps or 0 end function e:CapabilitiesAdd(c) self.caps=bit.bor(self.caps or 0,c) end function e:CapabilitiesRemove(c) self.caps=bit.band(self.caps or 0,bit.bnot(c)) end
  function e:HasCondition(c) return self.lingers~=nil and self.lingers[c]==true end function e:Clip1() return self.clip or 30 end function e:GetMaxClip1() return 30 end
  function e:IsNextBot() return self.nextbot==true end function e:GetSequence() return 0 end function e:GetSequenceActivityName() return self.does or 'ACT_IDLE' end function e:GetCurrentSchedule() return self.now or 1 end
  function e:SetTarget(t) self.target=t end function e:SetSchedule(s) self.schedule=s end
  function e:FireBullets(b) w.bullets=w.bullets or {} w.bullets[#w.bullets+1]=b for _,f in pairs(w.hooks.EntityFireBullets or {}) do f(self,b) end end
  function e:EmitSound(s) self.sound=s end function e:MuzzleFlash() self.flashes=(self.flashes or 0)+1 end
  function e:SetNW2Vector(k,v) self.nw[k]=Vector(v) end
  function e:GetNW2Vector(k,d) return self.nw[k] or d or Vector() end
  function e:SetNW2Angle(k,v) self.nw[k]=Angle(v.p,v.y,v.r) end
  function e:GetNW2Angle(k,d) return self.nw[k] or d or Angle() end
  function e:GetViewEntity() return self end
  function e:GetNW2Entity(k,d) local v=self.nw[k] if v==nil then return d or NULL end return v end
  function e:GetManipulateBoneAngles(b) return self.manipulated and self.manipulated[b] or Angle(0,0,0) end
  function e:ManipulateBoneAngles(b,a) self.manipulated=self.manipulated or {} self.manipulated[b]=Angle(a.p,a.y,a.r) end
  function e:IsVehicle() return self.vehicle==true end
  function e:OBBMins() return self.mins or Vector(-16,-16,0) end
  function e:GetNW2Bool(k,d) local v=self.nw[k] if v==nil then return d end return v end
  function e:GetNW2String(k,d) return self.nw[k] or d end
  function e:GetNW2Int(k,d) return self.nw[k] or d end
  function e:SetNW2Bool(k,v) self.nw[k]=v end function e:SetNW2String(k,v) self.nw[k]=v end function e:SetNW2Int(k,v) self.nw[k]=v end function e:SetNW2Entity(k,v) self.nw[k]=v end
  function e:GetPhysicsObjectCount() return self.bodies and 18 or 0 end
  function e:GetCreator() return self.creator end function e:SetCreator(p) self.creator=p end
  function e:GetPhysicsObjectNum(i) return self.bodies and self.bodies[i] end
  function e:GetPhysicsObject() return self.phys or NULL end
  function e:TranslatePhysBoneToBone(i) return i end
  function e:LookupBone(name) if w.noBone==name then return nil end return w.boneIndex[name] end
  function e:GetBoneMatrix(i)
   -- (w.keptBones: as the game's server has them, kept for a tenth of a second where the entity was when they were
   -- made, wherever it has been put since.)
   local at,yaw=self.pos,self.ang.y
   if w.keptBones then
    local kept=self.bonesKept
    if not kept or w.now-kept.at>.1 then kept={at=w.now,pos=Vector(self.pos),yaw=self.ang.y} self.bonesKept=kept end
    at,yaw=kept.pos,kept.yaw
   end
   local off=self.boneOffset
   -- (hipsAhead: its hips that far along +x from its other bones, as an animation that leans has them.)
   local ahead=i==0 and self.hipsAhead or 0
   local p=at+turned(Vector((off and off.x or 0)+ahead,off and off.y or 0,38-i),yaw)
   return {GetTranslation=function() return Vector(p) end,GetAngles=function() return Angle(0,i+yaw,0) end}
  end
  function e:GetPos() return Vector(self.pos) end function e:SetPos(v) self.pos=Vector(v) end
  function e:GetAngles() return self.ang end function e:SetAngles(a) self.ang=a end
  function e:GetVelocity() return self.velocity or Vector() end
  function e:GetModel() return 'models/carrier.mdl' end function e:SetModel() end function e:GetSkin() return 0 end function e:SetSkin() end
  function e:GetBodyGroups() return {} end function e:Activate() end
  function e:Spawn() self.spawned=true if self.Initialize then self:Initialize() end end
  function e:SetOwner(o) self.owner=o end
  function e:DeleteOnRemove(c) self.owned[c]=true end
  function e:DontDeleteOnRemove(c) self.owned[c]=nil end
  -- As the game does it: the hooks hear of it, then what it owns goes with it.
  function e:Remove()
   if not self.valid then return end
   self.valid=false w.removed[#w.removed+1]=self
   if self.phys then self.phys.valid=false end
   if self.bodies then for i=0,17 do self.bodies[i].valid=false end end
   for _,f in pairs(w.hooks.EntityRemoved or {}) do f(self) end
   for c in pairs(self.owned) do c:Remove() end
  end
  function e:Health() return self.health end function e:GetMaxHealth() return self.full or self.health end
  function e:GetParent() return NULL end
  function e:IsSolid() return self.solid end function e:SetNotSolid(v) self.solid=not v end
  function e:GetSolid() return self.solidType or (self.solid and SOLID_BBOX or SOLID_NONE) end function e:SetSolid(v) self.solidType=v end
  function e:GetMoveType() return self.move end function e:SetMoveType(m) self.move=m end
  function e:GetNoDraw() return self.nodraw end function e:SetNoDraw(v) self.nodraw=v end function e:DrawShadow(v) self.shadow=v end
  function e:SetCondition(c) self.conditions[#self.conditions+1]=c self.lingers=self.lingers or {} self.lingers[c]=true end function e:ClearCondition(c) if self.lingers then self.lingers[c]=nil end end
  function e:GetActiveWeapon() return self.weapon or NULL end
  function e:SetCollisionGroup(g) self.group=g end
  function e:EyePos() return Vector(self.pos.x,self.pos.y,self.pos.z+60) end
  function e:WorldSpaceCenter() return Vector(self.pos.x,self.pos.y,self.pos.z+30) end
  function e:OBBMaxs() return self.maxs or Vector(16,16,72) end
  function e:IsPlayerHolding() return self.heldByPlayer==true end
  -- Its eyes (a carrier's eyes attachment: e.eyes, or every carrier's with w.eyes), at its eye height facing as it
  -- faces; the eye target it is given.
  function e:LookupAttachment(name) return name=='eyes' and (self.eyes or (w.eyes and self.asset~=nil)) and 1 or 0 end
  function e:GetAttachment(i) if i~=1 then return nil end return {Pos=self:EyePos(),Ang=Angle(0,self.ang.y,0)} end
  function e:SetEyeTarget(v) self.eyeTarget=Vector(v) w.eyed=(w.eyed or 0)+1 end
  function e:GetPhysicsAttacker() return self.thrower or NULL end
  -- What a shape's physics is made with.
  function e:PhysicsInitConvex(points)
   if self.noPhysics then return false end
   self.phys=physical(self.pos.x,self.pos.y,self.pos.z) self.phys.ang=Angle(self.ang.p,self.ang.y,self.ang.r) self.hull=points w.builds=w.builds+1
   return true
  end
  -- What the game tells of an entity's collisions, to whoever asked.
  function e:AddCallback(name,f) self.callbacks=self.callbacks or {} self.callbacks[name]=f w.callbackId=(w.callbackId or 0)+1 self.callbackIds=self.callbackIds or {} self.callbackIds[name]=w.callbackId return w.callbackId end
  function e:RemoveCallback(name,id) if self.callbackIds and self.callbackIds[name]==id then self.callbacks[name]=nil self.callbackIds[name]=nil end end
  function e:SetCollisionBounds(a,b) self.bounds={a,b} end
  function e:EnableCustomCollisions(on) self.customCollisions=on end
  function e:SetCustomCollisionCheck(on) self.customCheck=on end
  function e:MakePhysicsObjectAShadow() self.phys.shadow=true end
  function e:CollisionRulesChanged() self.rules=(self.rules or 0)+1 end
  -- A player.
  function e:Alive() return self.alive~=false end
  function e:GetAimVector() return self.aim or Vector(1,0,0) end
  function e:EyeAngles() return self:GetAimVector():Angle() end
  function e:GetEyeTrace() return self.trace or {Entity=NULL,HitPos=Vector()} end
  function e:KeyDown(key) return self.keys~=nil and self.keys[key]==true end
  function e:ChatPrint(text) self.told=text end
  -- Damage, as the game hands it round: the hook may refuse it, an NPC without health is killed before the hit has landed.
  function e:TakeDamageInfo(d) w.passed=(w.passed or 0)+1
   for _,f in pairs(w.hooks.EntityTakeDamage or {}) do if f(self,d)==true then return end end
   if not self.immune then self.health=self.health-d.amount end
   if self:IsNPC() and self.health<=0 and self.valid and not self.dead then self.dead=true for _,f in pairs(w.hooks.OnNPCKilled or {}) do f(self) end end
   for _,f in pairs(w.hooks.PostEntityTakeDamage or {}) do f(self,d,not self.immune) end
  end
  w.entities[#w.entities+1]=e
  return e
 end
 -- A carrier's ragdoll: standing where it is, or (low) lying on the ground.
 function w.ragdoll(fields)
  local e=w.entity('prop_ragdoll',fields) e.bodies={}
  for i=0,17 do e.bodies[i]=physical(e.pos.x,e.pos.y,e.low and e.pos.z+2+i*.1 or e.pos.z+38-i) end
  e.asset='asset'
  return e
 end
 -- A character the game has just made (the Hotloader's): its box in the physics, and the game's word that it is there.
 function w.spawn(class,fields)
  local e=w.entity(class,fields)
  e.phys=physical(e.pos.x,e.pos.y,e.pos.z)
  for _,f in pairs(w.hooks.OnEntityCreated or {}) do f(e) end
  return e
 end
 function w.player(fields)
  local e=w.entity('player',fields) e.move=MOVETYPE_WALK e.keys=e.keys or {}
  function e:TestPVS() return self.blind~=true end
  function e:IsFlagSet() return false end
  w.players[#w.players+1]=e
  return e
 end
 function w.prop(mass,fields)
  local e=w.entity('prop_physics',fields) e.move=MOVETYPE_VPHYSICS e.phys=physical(e.pos.x,e.pos.y,e.pos.z) e.phys.mass=mass
  return e
 end
 ents={Create=function(class)
   local e=class=='prop_ragdoll' and w.ragdoll() or w.entity(class)
   for k,v in pairs(w.sents[class] or {}) do e[k]=v end
   local list=class=='prop_ragdoll' and w.created or w.parts
   list[#list+1]=e
   return e
  end,
  -- (A crate that slides about, for whoever asks whether anything near could meet her limbs; w.calm: nothing does.)
  FindInSphere=function(at,r) if w.M and w.M.PROPS_FAR and r==w.M.PROPS_FAR and not w.nearby then if w.calm then return {} end w.slider=w.slider or w.prop(5,{velocity=Vector(60,0,0)}) w.slider.phys.vel=Vector(60,0,0) w.slider.pos=Vector(at) return {w.slider} end return w.nearby or {} end,
  GetAll=function() return w.entities end}
 function w.damage(amount,kind,force)
  local d={amount=amount,kind=kind or M.DMG.BULLET,force=force or Vector(700,0,0),position=Vector(1,2,3),attacker=NULL,inflictor=NULL}
  function d:GetDamage() return self.amount end function d:SetDamage(v) self.amount=v end
  function d:GetDamageType() return self.kind end function d:SetDamageType(k) self.kind=k end
  function d:GetDamageForce() return self.force end function d:SetDamageForce(v) self.force=v end
  function d:GetDamagePosition() return self.position end function d:SetDamagePosition(v) self.position=v end
  function d:GetAttacker() return self.attacker end function d:SetAttacker(e) self.attacker=e end
  function d:GetInflictor() return self.inflictor end function d:SetInflictor(e) self.inflictor=e end
  function d:GetAmmoType() return self.ammoType or -1 end
  return d
 end
 function DamageInfo() local d=w.damage(0,0,Vector()) d.position=Vector() w.dealt=w.dealt or {} w.dealt[#w.dealt+1]=d return d end
 -- The Hotloader around it: every carrier has the one rig, with a hull for each of its 18 bodies.
 local rig=makeRig(function(r)
  local box={{-1,-1,-1},{1,-1,-1},{1,1,-1},{-1,1,-1},{-1,-1,1},{1,-1,1},{1,1,1},{-1,1,1}}
  local foot=r.bodies[2].hull
  r.bodies={}
  for i=0,17 do local name=M.BODIES[i] r.bodies[#r.bodies+1]={name='ValveBiped.Bip01_'..name,hull=(name=='L_Foot' or name=='R_Foot') and foot or box} end
 end)
 if arg[4] then rig=dofile(arg[4]) end
 w.rig=rig
 mmdhl={IsMMD=function(e) return e.asset~=nil end,GetRig=function(e) return e.asset and rig or nil end,L=function(k) return k end,
  -- A character's morphs: three, each a weight on the entity (e.morphs).
  GetMorphs=function(e) return e.asset and {{name='eye_blink_left'},{name='brows_flat'},{name='mouth_o'}} or {} end,GetMorphWeight=function(e,i) return e.morphs and e.morphs[i+1] or 0 end,
  SetMorphWeight=function(e,i,v) e.morphs=e.morphs or {} e.morphs[i+1]=v w.faced=(w.faced or 0)+1 return true end,
  InheritCorpse=function(source,corpse) corpse.asset=source.asset corpse.inherited=source end,
  -- What a client draws (w.shown), and what it does not.
  Entities=function() return w.shown or {} end,PresentationSuppressed=function(e) return not e.valid or e.nodraw==true end,
  anatomy={active=false,Untrack=function(e) w.untracked=e end,Track=function(e) w.tracked=e end,WithoutHardLimits=function(p) return p end,
   -- What a spawn's joints are built with: the options' own profile, untouched, while its own ranges are off.
   SpawnPhysics=function(o) w.spawnPhysics=(w.spawnPhysics or 0)+1 return type(o)=='table' and o.physicsOverrides or nil end,
   -- A hand of two fingers, three joints each, that bend about their bones' third axis: 5 bent in the bind pose, 40 in
   -- a relaxed hand, between -30 and 90.
   SetupHand=function(_,side)
    if w.noFingers then return nil,'no fingers' end
    local s=side>0 and 'L' or 'R'
    local fingers={}
    for f=0,1 do
     local chain={}
     for k=1,3 do
      local bone='ValveBiped.Bip01_'..s..'_Finger'..f..(k>1 and tostring(k-1) or '')
      w.boneIndex[bone]=w.boneIndex[bone] or 100+(side>0 and 0 or 10)+f*3+k
      chain[k]={bone=bone,axis={0,0,1},bindFlex=5,rest=40,lo=-30,hi=90}
     end
     fingers[#fingers+1]={index=f,chain=chain}
    end
    return {side=side,handBone='ValveBiped.Bip01_'..s..'_Hand',fingers=fingers}
   end,
   QAxis=function(x,y,z,a) local s=math.sin(a*.5) return x*s,y*s,z*s,math.cos(a*.5) end,
   QuatAngles=function(x,y,z,q) return M.QuatAngles(x,y,z,q) end,
   LetFingers=function(e) w.letFingers=e end}}
 -- The engine's module: every call recorded (its tables as they were at the call), a pose that lifts the body an inch a step.
 local N={VERSION='0.4.0'}
 local function snap(v)
  if type(v)~='table' or getmetatable(v)~=nil then return v end
  local c={} for k,x in pairs(v) do c[k]=x end return c
 end
 local function record(name,...) local c={name} for i=1,select('#',...) do c[i+1]=snap((select(i,...))) end w.calls[#w.calls+1]=c end
 function w.called(name) local n=0 for _,c in ipairs(w.calls) do if c[1]==name then n=n+1 end end return n end
 function w.last(name) for i=#w.calls,1,-1 do if w.calls[i][1]==name then return w.calls[i] end end end
 -- The last call of a name for one body (the bodies of a tick are served in no fixed order).
 function w.lastOf(name,id) for i=#w.calls,1,-1 do if w.calls[i][1]==name and w.calls[i][2]==id then return w.calls[i] end end end
 local simple={'Observe','Close','Switches','FreeBody','Free','Renew','World','Send','Push','Velocity','Explosion','Melee','Flinch','Fire','Tase','Balance','CatchFall','HighFall','Relax','Dead','StopTask','Strength','Reactions','Override','Hold','Follow','Incoming','Rise','Leash','Unleash','Water','Centres','Undrag','Thrown','GetUpStop','Boxes','Attacker','Dive'}
 for _,name in ipairs(simple) do N[name]=function(...) record(name,...) return true end end
 N.Open=function(...) record('Open',...) if options.refuses then return nil,'no memory for it' end w.open=true return true,157,100 end
 N.Info=function() return w.open,0,0,0 end
 -- A body's soles: w.soleGap over the model's as fitted, lower by w.soleGain (1.3) of the drop asked for.
 N.Body=function(...)
  record('Body',...) w.bodyId=(w.bodyId or 6)+1
  local drop=select(12,...) or 0
  return w.bodyId,1,40,w.soleLow and w.soleLow(drop) or (w.soleGap or 0)-(w.soleGain or 1.3)*drop
 end
 N.Masses=function(id,out) record('Masses',id) for i=1,18 do out[i]=1+i end return true end
 N.Spawn=function(...) record('Spawn',...) if w.refuseSpawn then return false,w.refuseSpawn end w.spawned=(w.spawned or 0)+1 return 100+w.spawned end
 -- An actor left out of the steps, until it is told otherwise or gets a fresh agent or a get-up.
 w.paused={}
 N.Pause=function(id,on) record('Pause',id,on) local was=w.paused[id]==true w.paused[id]=on==true or nil return was end
 -- A get-up's clock: w.riseAt seconds into w.getUp's.
 N.GetUpPace=function(id,pace) record('GetUpPace',id,pace) if pace then w.pace=pace end if not w.getUp then return end return w.riseAt or 0,w.getUp[1] end
 N.Step=function(dt) record('Step',dt) w.steps=(w.steps or 0)+1 return 1 end
 -- (w.poseAt and w.motion, when a scenario sets them: the pose and the motion of every body, as they are.)
 N.Pose=function(id,out)
  if w.poseError then error(w.poseError) end
  if w.poseAt then for k=1,108 do out[k]=w.poseAt[k] end return true end
  for i=0,17 do local k=i*6 out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6]=5+i,6,100+(w.steps or 0)-i,1,2,3 end return true
 end
 N.Motion=function(id,out) for k=1,108 do out[k]=w.motion and w.motion[k] or k end return true end
 N.State=function(id,out,after) w.getUpAfter=after local s=w.states[id] or w.state or {} for i=1,35 do out[i]=s[i] or 0 end return true end
 N.Shot=function(...) record('Shot',...) return 10 end
 N.Feel=function(...) record('Feel',...) return w.feel or 0,0 end
 -- Each shape is sent on its way at (10 + its number, 20, 30) turning (1, 2, 3), or put in place (w.putInPlace[i]).
 N.Drive=function(id,out,...) record('Drive',id,out,...) for i=0,17 do local k=i*7 out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6],out[k+7]=10+i,20,30,1,2,3,(w.putInPlace and w.putInPlace[i]) and 1 or 0 end return true end
 N.Drag=function(...) record('Drag',...) if w.refuseDrag then return nil end return w.dragPart or 10 end
 N.GetUp=function(...) record('GetUp',...) if w.getUp then return w.getUp[1],w.getUp[2] end return nil,'no motion' end
 N.Broken=function() return 'a made-up fault' end
 N.Events=function() return {} end
 N.Near=function(...) record('Near',...) return w.near~=false end
 -- The fourth round's: an actor hosted (w.hosted[id]), the game's bodies handed over (it felt w.syncFelt and a body
 -- was w.syncFar from where it was sent), and each body sent on its way at (10 + its number, 20, 30) turning
 -- (1, 2, 3), but one the module never saw (w.neverSeen[i]).
 N.AcceptLead=function(...) record('AcceptLead',...) return true end
 N.LegContacts=function(...) record('LegContacts',...) return true,0 end
 N.Host=function(id,on,mask) record('Host',id,on,mask) w.hosted=w.hosted or {} w.hosted[id]=on==true return true,mask and 0 or nil end
 N.Hosted=function(id) return w.hosted~=nil and w.hosted[id]==true end
 N.Sync=function(...) record('Sync',...) return w.syncFelt or 0,-1,w.syncFar or 0 end
 N.Lead=function(id,out,...) record('Lead',id,out,...) for i=0,17 do local k=i*7 out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6],out[k+7]=10+i,20,30,1,2,3,(w.neverSeen and w.neverSeen[i]) and 1 or 0 end return true end
 N.Ease=function() return .2,.1 end
 N.GunReady=function(id) record('GunReady',id) return w.gunReady==true end
 N.FallDown=function(...) record('FallDown',...) return w.fallDown==true end
 -- The first round's module, and the second's.
 if options.old then N.Feel,N.Drive,N.Drag,N.Masses=nil,nil,nil,nil end
 if options.old or options.second then N.Boxes,N.Near,N.Ease,N.Attacker,N.Dive,N.GunReady,N.FallDown=nil,nil,nil,nil,nil,nil,nil end
 N.Seated=function(id) record('Seated',id) return 0,0,0,0 end
 if options.old or options.second or options.third then N.Host,N.Hosted,N.Sync,N.Lead,N.Seated=nil,nil,nil,nil,nil end
 -- The scenarios of the rounds before keep what they were written for: the placed body (`drive` asks for the fourth
 -- round's, which the game's physics moves), a character handed back as soon as it stands steady (`linger`: the
 -- seconds it stays in the engine's hands), limbs that keep their strength (`limbs`).
 if not options.defaults then
  w.cvars.mmdhl_active_ragdoll_drive=options.drive and '1' or '0'
  w.cvars.mmdhl_active_ragdoll_linger=tostring(options.linger or 0)
  w.cvars.mmdhl_active_ragdoll_limbs=options.limbs and '1' or '0'
  w.cvars.mmdhl_active_ragdoll_flinch=tostring(options.flinch or 0)
  w.cvars.mmdhl_active_ragdoll_hostile=options.hostile and '1' or '0'
  -- (And their settings are their own: nothing of them is an old default to be moved.)
  w.cvars.mmdhl_active_ragdoll_defaults='99'
 end
 package.loaded.mmdhl_active=nil
 function require(name) w.required=w.required+1 check(name=='mmdhl_active','require '..tostring(name)) if not installed then error('module not found') end nldelirium=N return N end
 nldelirium=nil
 function AddCSLuaFile(path) w.sent=w.sent or {} w.sent[path]=true end
 function include(path) return dofile(folder..'/'..path:gsub('^mmdhl/','')) end
 w.N=N
 w.M=dofile(folder..'/active.lua')
  w.M=mmdhl.active
 -- (The tests move the clock without ticks: whether the server keeps up is asked only where a test says so.)
 if w.M.IN_TIME and not options.clock then w.M.IN_TIME=0 end
 -- (Both of the server's ticks: the feature's own, and that of those who go over to their animation without the engine.)
 if realm=='server' and w.M.Bodies then w.tick=function()
  w.walks='Tick' local T=w.hooks.Tick or {} if T['MMDHL.Active'] then T['MMDHL.Active']() end if T['MMDHL.ActiveWays'] then T['MMDHL.ActiveWays']() end w.walks=nil
  check(not w.grew,'a hook of the tick was added in the tick: '..tostring(w.grew))
 end end
 -- The game's ticks until an NPC is itself again, however it gets there; returns how many, or nil when it never is.
 function w.home(npc,seconds)
  for n=0,math.floor((seconds or 3)*100) do if not w.M.Waiting(npc) then return n end w.advance(.01) w.tick() end
 end
 -- A steady body's picture goes back when its NPC has stood where it waits for long enough (active.lua's goBack):
 -- the game's ticks until then. Returns how many.
 function w.steady(st)
  local n=0
  while st.phase=='react' and n<80 do w.advance(.015) w.tick() n=n+1 end
  return n
 end
 -- A character spawned while the switch is on, a moment later (the Hotloader has made it its own by then).
 -- (She has been there for a moment when a test begins with her: the engine's module is loaded and the hooks are in place, M.WakeSoon.)
 function w.char(fields,class) local e=w.spawn(class or 'npc_citizen',fields) w.advance(.31) if w.M and w.M.active and w.M.WakeNow and not w.asleep then w.M.WakeNow() end return e end
 return w
end

function scenarios.soles_fitted()
 -- In the game: the body is made again with its ankles lower until its soles are the model's, and the bodies tried
 -- before are freed.
 local w=game('server',true)
 w.soleGap=2.6
 w.set('mmdhl_active_ragdoll',1)
 local rag=w.ragdoll()
 check(w.M.Wake(rag,NULL)==true,'brought to life')
 check(w.called('Body')==3 and w.called('FreeBody')==2,'three bodies tried, two freed: '..w.called('Body')..', '..w.called('FreeBody'))
 local drops={} for _,c in ipairs(w.calls) do if c[1]=='Body' then drops[#drops+1]=c[13] end end
 near(drops[1],0) near(drops[2],2.6) near(drops[3],2.0,1e-6,'the third try')
 check(w.last('Spawn')[2]==9,'the last body is the one driven')
 check(w.called('Masses')==1 and w.last('Masses')[2]==9,'whose weights its shapes have')
 -- The soles already right: one body.
 w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.Wake(w.ragdoll(),NULL)==true and w.called('Body')==1 and w.called('FreeBody')==0,'one body')
 -- Soles that do not answer the drop at all: it stops at the cap. Soles that answer it crookedly: at the tries allowed.
 w=game('server',true)
 w.soleGap=5 w.soleGain=0
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.Wake(w.ragdoll(),NULL)==true and w.called('Body')==3 and w.last('Body')[13]==M.SOLE_MOST,'stopped at the cap')
 w=game('server',true)
 w.soleLow=function(drop) return 5-drop*drop/2 end
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.Wake(w.ragdoll(),NULL)==true and w.called('Body')==M.SOLE_TRIES and w.called('FreeBody')==M.SOLE_TRIES-1,'no more than the tries allowed')
end

function scenarios.off_is_inert()
 for _,realm in ipairs({'server','client'}) do
  local w=game(realm,true,{defaults=true,stored={mmdhl_active_ragdoll='0',mmdhl_active_ragdoll_defaults='5'}})
  check(w.cvars.mmdhl_active_ragdoll=='0','a 0 set since it is on by default stays')
  check(w.required==0 and nldelirium==nil,'the module is not loaded while off ('..realm..')')
  check(w.hookCount('MMDHL.Active')==(realm=='client' and 1 or 0),'no hook but the client\'s one-off read')
  check(#w.timers==0 and #w.net==0 and next(w.calls)==nil and w.properties==nil,'no timer, message, call or menu entry')
  check(next(w.sents)==nil and #w.parts==0,'no entity class, no entity')
  check(w.M.active==false,'inactive')
  for _,d in ipairs(w.M.SETTINGS) do check(w.cvars[d[1]]==d[2],d[1]) check(d[1]:find('^mmdhl_active_ragdoll_'),d[1]) end
  check(#w.M.SETTINGS==65,'65 settings, got '..#w.M.SETTINGS)
  check(w.cvars.mmdhl_active_ragdoll_face=='1','the sixth round\'s face and eyes on')
  check(w.cvars.mmdhl_active_ragdoll_drive=='1','the fourth round\'s defaults')
  check(w.cvars.mmdhl_active_ragdoll_walls=='1' and w.cvars.mmdhl_active_ragdoll_glass=='100' and w.cvars.mmdhl_active_ragdoll_variety=='1' and w.cvars.mmdhl_active_ragdoll_near_miss=='1'
   and w.cvars.mmdhl_active_ragdoll_weapons=='1' and w.cvars.mmdhl_active_ragdoll_aim=='1' and w.cvars.mmdhl_active_ragdoll_fingers=='1','the third round\'s defaults')
  check(w.hooks.Think==nil or w.hooks.Think['MMDHL.ActiveHands']==nil,'no frame hook for the fingers')
  check(w.cvars.mmdhl_active_ragdoll_npcs=='2','every hit by default, as the user chose')
  check(w.cvars.mmdhl_active_ragdoll_flinch=='0','and every hit is the engine\'s: the flinch is a choice')
  check(w.cvars.mmdhl_active_ragdoll_shapes=='8' and w.cvars.mmdhl_active_ragdoll_shove=='250' and w.cvars.mmdhl_active_ragdoll_physgun=='1','body shapes always, running into it shoves it, the physics gun pulls: as the user chose')
  -- Nothing of it answers the game while it is off: a character made, hurt, removed.
  if realm=='server' then
   local npc=w.spawn('npc_citizen',{asset='asset',health=40})
   w.advance(2) npc:TakeDamageInfo(w.damage(5)) npc:Remove()
   check(npc.health==35 and #w.created==0 and #w.parts==0 and next(w.calls)==nil and #w.timers==0,'the game as it is without it')
   check(w.M.Wake(w.ragdoll(),NULL)==false and w.M.TakeNPC(w.entity('npc_citizen',{asset='asset',health=40}))==false and next(w.M.Characters())==nil,'nothing is taken while off')
  end
 end
 -- The client's one-off read removes itself.
 local w=game('client',true)
 w.hooks.InitPostEntity['MMDHL.Active']()
 check(w.hookCount('MMDHL.Active')==0 and w.M.active==false and w.properties==nil,'read once, still off')
end

-- On by default (ADR 0578), and nothing of it before there is somebody it could move.
function scenarios.on_by_default()
 local w=game('server',true,{defaults=true})
 check(w.cvars.mmdhl_active_ragdoll=='1' and w.M.active==true and w.globals.MMDHLActiveStatus=='on','a new game has it on')
 local function ours() local list={} for event,t in pairs(w.hooks) do if t['MMDHL.Active'] then list[#list+1]=event end end table.sort(list) return table.concat(list,' ') end
 check(ours()=='MMDHLActorCreated OnEntityCreated','it waits with two hooks: '..ours())
 check(w.required==0 and nldelirium==nil and w.called('Open')==0 and next(w.sents)==nil and #w.timers==0,'no module, no timer, no entity class')
 check(w.globals.MMDHLActiveAwake~=true,'and the clients have nothing to do')
 -- Things that are no character of ours: a crate, a zombie, a citizen of the game's own.
 w.spawn('prop_physics') w.spawn('npc_zombie') w.spawn('npc_citizen') w.advance(2) w.advance(2)
 check(w.required==0 and not w.M.Awake(),'the game\'s own NPCs wake nothing')
 -- The first character: the module's file, then the engine, in frames of their own after the spawn; then the hooks.
 w.asleep=true
 local npc=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)})
 check(w.required==0 and not w.M.Awake() and w.M.Characters()[npc]~=nil,'known at once, nothing loaded in the frame of her spawn')
 w.advance(.06) check(w.required==1 and w.called('Open')==0,'first the file')
 w.advance(.02) check(w.called('Open')==1 and w.M.Awake()==true and w.hooks.Tick['MMDHL.Active'] and w.hooks.EntityTakeDamage['MMDHL.Active'],'then the engine and the hooks')
 local last=w.net[#w.net] check(last[1]=='mmdhl_active' and last[2]==true and last[3]==true and w.globals.MMDHLActiveAwake==true,'and the clients are told')
 w.asleep=nil
 npc:TakeDamageInfo(w.damage(5)) check(#w.created==1 and w.M.Waiting(npc),'the first hit has her stagger')
 -- Everybody gone: half a minute later it sleeps again; a new one wakes it, the engine still open.
 w.tick() for ent in pairs(w.M.Driven()) do w.M.Release(ent,'test') end
 npc:Remove() for _,e in ipairs(w.created) do e:Remove() end
 w.advance(4) w.tick() check(w.M.Awake(),'not at once')
 w.advance(20) w.tick() check(w.M.Awake(),'nor after 20 seconds')
 w.advance(12) w.tick() check(not w.M.Awake() and ours()=='MMDHLActorCreated OnEntityCreated','asleep: '..ours())
 check(w.net[#w.net][3]==false and w.globals.MMDHLActiveAwake==false,'the clients too')
 local again=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)})
 check(w.M.Awake() and w.called('Open')==1 and w.required==1,'awake again, nothing loaded or opened twice: '..tostring(w.M.Awake())..' '..w.called('Open')..' '..w.required)
 again:TakeDamageInfo(w.damage(5)) check(w.M.Waiting(again) and w.errors==nil,'and it works: '..tostring(w.errors))
 -- A ragdoll that is brought to life wakes it as well.
 w=game('server',true,{defaults=true})
 local doll=w.ragdoll() check(w.M.Wake(doll,NULL)==true and w.M.Awake() and w.required==1,'brought to life')
 -- No module: characters fall as the game has it, without a word in red. An older one, or one that does not open: the same, said once on the console.
 for _,o in ipairs({{false,{defaults=true}},{true,{defaults=true,old=true}},{true,{defaults=true,refuses=true}}}) do
  w=game('server',o[1],o[2])
  local one=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)}) w.advance(.1) w.advance(.1)
  one:TakeDamageInfo(w.damage(5))
  check(one.health==95 and #w.created==0 and w.errors==nil,'hurt as the game hurts her: '..tostring(w.errors))
  one:TakeDamageInfo(w.damage(500)) w.tick()
  check(#w.created==0 and w.errors==nil and not w.M.Awake(),'and dies as the game has it')
  check(w.M.active==false and ours()=='','nothing of it is left: '..ours())
 end
 -- The clients: its right-click entries while it is on, its hooks only while somebody is there.
 local c=game('client',true,{defaults=true})
 c.hooks.InitPostEntity['MMDHL.Active']()
 check(c.M.active==false and c.hookCount('MMDHL.Active')==0 and c.properties and c.properties.mmdhl_active_wake,'on and asleep: the entries alone')
 c.globals.MMDHLActiveAwake=true
 c=game('client',true,{defaults=true}) c.globals.MMDHLActiveAwake=true c.hooks.InitPostEntity['MMDHL.Active']()
 check(c.M.active==true and c.hooks.CalcView['MMDHL.Active'],'one who joins while somebody is there has them at once')
end

-- Nobody near, nothing moving: her shapes rest and her own box is the game's again.
function scenarios.shapes_rest()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 w.player({pos=Vector(300,20,30)})
 w.calm=true
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 local c=w.M.Characters()[npc]
 for _=1,4 do w.advance(.6) w.tick() end
 check(c.set==nil and #w.parts==0 and npc.phys.collide~=false,'one who only stands about has none')
 -- What a first hit would wait for is done meanwhile: the engine's body of her kind, and one agent made and let go.
 check(w.called('Body')>0 and w.called('Spawn')==1 and w.called('Free')==1 and next(w.M.Driven())==nil,'made ready: '..w.called('Body')..' '..w.called('Spawn')..' '..w.called('Free'))
 -- A crate far off that flies her way counts, one that rolls there does not.
 for _,o in ipairs({{600,false},{60,false},{800,true}}) do local far=w.prop(5) far.pos=Vector(10+700,20,30) far.phys.vel=Vector(-o[1],0,0) w.nearby={far} check(w.M.server.propsNear(npc,{},w.now)==o[2],'700 inches off at '..o[1]) end w.nearby=nil
 -- A gun that falls beside her and a body of ours that moves there are nothing for her limbs: in a fight they had everybody's shapes follow.
 do local gun,body=w.prop(4),w.prop(50) for _,e in ipairs({gun,body}) do e.pos=Vector(30,20,30) e.phys.vel=Vector(90,0,0) end function gun:IsWeapon() return true end w.nearby={gun} check(not w.M.server.propsNear(npc,{},w.now),'a gun')
  w.nearby={body} check(w.M.server.propsNear(npc,{},w.now),'anything else') body.MMDHLStandsIn=true check(not w.M.server.propsNear(npc,{},w.now),'a body of ours') w.nearby=nil end
 w.calm=nil w.advance(.6) w.tick()
 for _=1,24 do w.tick() end
 check(c.set and c.set.ready and not c.set.parked and npc.phys.collide==false,'a crate slides by: her limbs are there')
 local shadows=0 for i=0,17 do local b=c.set.bodies[i] b.phys.UpdateShadow=function() shadows=shadows+1 end end
 w.advance(.03) w.tick() check(shadows==18,'and go with her bones: '..shadows)
 for _=1,12 do w.advance(1/120) w.tick() end check(shadows>=18*3 and shadows<=18*5,'thirty times a second, not in every tick: '..shadows)
 w.calm=true w.advance(.6) w.tick() check(not c.set.parked,'for a while longer')
 w.advance(w.M.PROPS_KEEP) w.tick() w.advance(.6) w.tick()
 check(c.set and c.set.parked and npc.phys.collide==true,'then they rest, and her box is back')
 shadows=0 for _=1,20 do w.tick() end check(shadows==0,'nothing is moved for them')
 for i=0,17 do local b=c.set.bodies[i] b.phys.collide=false b.phys.placed=0 b.phys.SetPos=function(p,at) p.placed=p.placed+1 p.pos=at end end
 w.calm=nil w.advance(.6) w.tick()
 local put=0 for i=0,17 do local b=c.set.bodies[i] if b.phys.placed==1 and b.phys.collide==true then put=put+1 end end
 check(put==18 and not c.set.parked and npc.phys.collide==false,'put where her bones are, then in the physics again: '..put)
 -- A hit while they rest: she is taken as ever.
 w.calm=true w.advance(w.M.PROPS_KEEP+.6) w.tick() w.advance(.6) w.tick() check(c.set.parked,'at rest')
 npc:TakeDamageInfo(w.damage(5)) check(w.M.Waiting(npc) and w.errors==nil,'taken: '..tostring(w.errors))
end

-- What a player does every day with the physics gun and the tools, now that it is on for everybody (ADR 0578).
function scenarios.everyday()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M
 -- Whoever is asked whether she may be taken hears for what.
 local asked={}
 hook.Add('MMDHLActiveCanTake','test',function(_,why) asked[#asked+1]=tostring(why) return false end)
 local npc=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)})
 local ply=w.player({pos=Vector(60,20,30),keys={[IN_ATTACK]=true}})
 asked={} npc:TakeDamageInfo(w.damage(5)) check(asked[1]=='hit','a hit: '..tostring(asked[1]))
 asked={} w.trace={Entity=npc,HitPos=Vector(10,20,60)} check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,npc)==nil and asked[#asked]=='gun','the physics gun: '..tostring(asked[#asked]))
 check(#w.created==0,'and nobody is taken who may not be')
 hook.Remove('MMDHLActiveCanTake','test')
 -- Prop protection and the game's own mark: theirs to answer.
 npc.PhysgunDisabled=true check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,npc)==nil and #w.created==0,'marked as not for the gun') npc.PhysgunDisabled=nil
 npc.CPPICanPhysgun=function(_,p) return p~=ply end check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,npc)==nil and #w.created==0,'another player\'s: the protection answers')
 npc.CPPICanPhysgun=function() return true end
 local owner,given=w.player({pos=Vector(500,0,0)}),nil npc.creator=owner npc.CPPIGetOwner=function() return owner end
 local make=ents.Create ents.Create=function(class) local e=make(class) if class=='prop_ragdoll' then e.CPPISetOwner=function(_,p) given=p end end return e end
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,npc)==false and #w.created==1,'whoever may, has her')
 check(w.created[1].creator==owner and given==owner,'her body is whose she is')
 ents.Create=make
 check(w.errors==nil,w.errors)
end

-- What an independent review of "on by default" found (ADR 0578).
function scenarios.default_review()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local take,took=w.hooks.EntityTakeDamage['MMDHL.Active'],w.hooks.PostEntityTakeDamage['MMDHL.Active']
 local ply=w.player({pos=Vector(60,20,30),keys={[IN_ATTACK]=true}})
 local function one(y) return w.char({asset='asset',health=100,full=100,pos=Vector(10,y,30)}) end
 local function hit(by,amount,kind) local d=w.damage(amount or 5,kind) d.attacker=by return d end
 -- Whom a player may not hurt he does not throw over either: prop protection is asked, whichever hook comes first.
 local hers=one(0) hers.CPPICanDamage=function(_,p) return p~=ply end
 take(hers,hit(ply)) check(#w.created==0,'another player\'s: not taken')
 ply.pos=Vector(10-31,0,30) ply.velocity=Vector() ply.MMDHLActiveVelocity=Vector(400,0,0) w.tick() check(#w.created==0,'nor run over')
 ply.pos=Vector(60,20,30) ply.velocity=nil ply.MMDHLActiveVelocity=nil
 hers.CPPICanDamage=function() return true end take(hers,hit(ply)) check(#w.created==1,'whoever may, does')
 took(hers,hit(ply),true)
 -- Taken, and then somebody after us takes the damage away: she has not been hit, and goes back.
 local god=one(200) local d=hit(ply) local shots=w.called('Shot') take(god,d) d:SetDamage(0) took(god,d,true) local st=A.Driven()[w.created[2]]
 check(st and w.called('Shot')==shots and st.look==nil and not w.errors,'no answer to a hit that was none')
 -- Refused outright by somebody after us: nobody tells us. Her next hurt is answered as what it is.
 local other=one(400) local third=w.player({pos=Vector(900,0,30)}) take(other,hit(ply)) st=A.Driven()[w.created[3]] check(st and st.pending and st.pending.attacker==ply,'waits for the word')
 w.advance(.5) take(other,hit(third,7,M.DMG.CLUB)) check(st.pending and st.pending.attacker==third and st.pending.kind=='blow','the old one is forgotten: '..tostring(st.pending and st.pending.kind))
 -- A map's own scene has her: left alone.
 local played=one(600) played.GetNPCState=function() return 4 end NPC_STATE_SCRIPT=4 take(played,hit(ply)) check(#w.created==3,'in a scene') NPC_STATE_SCRIPT=nil
 -- What is persistent stays where it is; without Sandbox's persistence it is like any other.
 local kept=one(800) kept.GetPersistent=function() return true end w.cvars.sbox_persist='1'
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,kept)==nil and #w.created==3,'persistent: not the gun\'s') w.cvars.sbox_persist=' '
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,kept)==false and #w.created==4,'without it: taken')
 check(w.created[4].MMDHLStandsIn==true,'a body that stands in for somebody says so') check(w.errors==nil,w.errors)
 -- The engine's step fails for good: said once, and all of it is off with the reason, everybody back.
 w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) local npc=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)}) npc:TakeDamageInfo(w.damage(5)) check(w.M.Waiting(npc),'taken')
 local step=w.N.Step w.N.Step=function() return false,'gone for good' end w.advance(.015) w.tick() w.N.Step=step for _=1,3 do w.advance(.015) w.tick() end check(w.M.active,'once is nothing')
 w.errors=nil w.N.Step=function() return false,'gone for good' end for _=1,30 do w.advance(.015) w.tick() end
 check(w.M.active==false and w.globals.MMDHLActiveStatus=='gone for good','off, and the page says why: '..tostring(w.globals.MMDHLActiveStatus)) check(select(2,(w.errors or ''):gsub('gone for good',''))==1,'said once: '..tostring(w.errors))
 for _=1,200 do w.advance(.015) w.tick() end check(not w.M.Waiting(npc) and npc.nodraw~=true,'she is herself again')
 -- A body more only while the tick has room for it: three milliseconds each of fifteen, half of that at the most.
 w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) local clock,cost=0,.002 SysTime=function() return clock end
 local n=0 local own=w.N.Step w.N.Step=function(...) for _ in pairs(w.M.Driven()) do clock=clock+cost end return own(...) end
 local function many() local list={} for k=1,8 do list[k]=w.char({asset='asset',health=1000,full=1000,pos=Vector(0,k*100,30)}) end for k=1,8 do list[k]:TakeDamageInfo(w.damage(1)) for _=1,60 do w.advance(1/66) w.tick() for i=0,17 do for r in pairs(w.M.Driven()) do r.bodies[i].vel=Vector() end end end end
  local c=0 for k=1,8 do if w.M.Waiting(list[k]) then c=c+1 end end return c,list end
 w.linger=30 w.set('mmdhl_active_ragdoll_linger',30) local c,list=many() check(c==2,'two of them fit: '..c) check(list[8].health==999 and not w.errors,'the others lose their health as the game has it')
 w=game('server',true,{drive=true,linger=30}) w.set('mmdhl_active_ragdoll',1) clock,cost=0,.0005 own=w.N.Step w.N.Step=function(...) for _ in pairs(w.M.Driven()) do clock=clock+cost end return own(...) end
 c=many() check(c==6,'on a quicker computer as many as the setting says: '..c)
 -- The server runs behind: nobody new, and one after another goes, twice a second, until it does not or one is left. In time again there is room again.
 do local w=game('server',true,{drive=true,linger=30,clock=true}) w.set('mmdhl_active_ragdoll',1) local A,K=w.M,w.M.server local clock,slow=0,.0152 SysTime=function() return clock end
  local ply=w.player({pos=Vector(0,0,30)}) function ply:GetAimVector() return Vector(0,1,0) end function ply:EyePos() return Vector(self.pos.x,self.pos.y,self.pos.z+30) end
  local list={} for k=1,5 do list[k]=w.char({asset='asset',health=1000,full=1000,pos=Vector(0,k*100,30)}) list[k]:TakeDamageInfo(w.damage(1)) end
  -- (The clock goes on between the ticks: none of it is this file's own time.)
  local function ticks(n) for _=1,n do w.advance(1/66) w.tick() clock=clock+slow for r,st in pairs(A.Driven()) do for i=0,17 do r.bodies[i].vel=Vector() end if st.id then w.states[st.id]={[M.S.balancing]=1} end end end end
  local function held() local n=0 for _,st in pairs(A.Driven()) do if st.id then n=n+1 end end return n end
  ticks(120) check(held()==5,'in time: everybody stays, '..held())
  -- Whom it spares, by the place, the hands that hold her and his eyes.
  local by={} for _,st in pairs(A.Driven()) do for k=1,5 do if st.npc==list[k] then by[k]=st st.hips=Vector(0,k*100,68) end end end
  check(K.spare()==by[5],'the one farthest off') by[5].held=true check(K.spare()==by[4],'not whom somebody holds') by[5].held=nil
  for k=2,5 do by[k].phase='cross' end check(K.spare()==nil,'nor whom he looks at from near') function ply:GetAimVector() return Vector(0,-1,0) end check(K.spare()==by[1],'behind his back she may go') for k=2,5 do by[k].phase='react' end
  slow=.0228 local least=5 for _=1,3 do local was=held() ticks(23) least=math.min(least,held()) check(was-held()<=2,'one after another') end check(least<=3 and least>=1,'behind: fewer, '..least) ticks(240) check(held()==1,'the last one stays: '..held())
  local free for k=1,5 do if not A.Waiting(list[k]) then free=list[k] end end check(free and free.nodraw~=true,'the others are themselves again') free:TakeDamageInfo(w.damage(1)) check(not A.Waiting(free),'nobody new meanwhile')
  slow=.0152 ticks(66*4) free:TakeDamageInfo(w.damage(1)) check(A.Waiting(free),'in time again: there is room') check(not w.errors,w.errors)
  -- Slow motion is no delay, and neither is a game that stood still for a menu.
  local real=GetConVar GetConVar=function(n) if n=='host_timescale' then return {GetFloat=function() return .5 end} end return real(n) end slow=.0304 ticks(200) check(not K.behind(),'half as fast by the player\'s wish') clock=clock+30 ticks(60) check(not K.behind(),'thirty seconds in a menu') GetConVar=real
 end
 -- The one-time word to whose game it is: off by the old default, on now. In his chat, once; a guest does not hear it.
 for _,o in ipairs({{host=true,moved=true,says=1},{host=false,moved=true,says=0},{host=true,says=0}}) do
  local c=game('client',true,{defaults=true}) local said={} chat={AddText=function(s) said[#said+1]=s end} mmdhl.HostsServer=function() return o.host end mmdhl.L=function(k) return k=='active.moved' and '%s|%s|%s' or k end
  c.globals.MMDHLActiveMoved=o.moved c.hooks.InitPostEntity['MMDHL.Active']() c.advance(6) check(#said==o.says,'said '..#said..' times') if o.says==1 then check(said[1]=='common.external_models|ui.tab.physics|physics.subtab.active',said[1]) end
 end
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll='0',mmdhl_active_ragdoll_defaults='4'}}) check(w.globals.MMDHLActiveMoved==true and w.printed:find('mmdhl_active_ragdoll 0',1,true),'moved, and said on the console')
 w=game('server',true,{defaults=true}) check(w.globals.MMDHLActiveMoved==nil,'a new game has nothing to hear')
 -- A guest whose first look came too early looks again.
 local c=game('client',true,{defaults=true}) c.hooks.InitPostEntity['MMDHL.Active']() check(c.M.active==false,'not known yet') c.globals.MMDHLActiveAwake=true c.advance(6) check(c.M.active==true,'five seconds later it is')
end

-- The page says what is so: on and nobody there yet is not "the engine is running".
function scenarios.page_status()
 local w=game('client',true,{defaults=true})
 local f=assert(io.open(folder..'/active_ui.lua','rb')) local text=f:read('*a'):gsub('\r\n','\n') f:close()
 local body=text:match('\nlocal function statusText%(%)\n.-\nend\n') check(body,'the page has it')
 local said=assert(loadstring('local L=... '..body..' return statusText'))(setmetatable({},{__call=function(_,k,o) return k..(o and ' '..o.reason or '') end}))
 for _,o in ipairs({{'1','on',true,'active.status.on',true},{'1','on',false,'active.status.starting',false},{'0','on',true,'active.status.off',false},{'1','no_module',false,'active.status.no_module',false},
  {'1','',false,'active.status.starting',false},{'1','gone for good',false,'active.status.error gone for good',false}}) do
  w.cvars.mmdhl_active_ragdoll,w.globals.MMDHLActiveStatus,w.globals.MMDHLActiveAwake=o[1],o[2],o[3] local text,runs=said() check(text==o[4] and runs==o[5],o[1]..' '..o[2]..' '..tostring(o[3])..': '..tostring(text)) end
end

-- A soldier shot down with a full magazine was removed by the game: a part of her spun at 122,685 degrees a second. No part of anybody gets there, whoever pushes it.
function scenarios.past_reason()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local A,K=w.M,w.M.server
 local ply=w.player({pos=Vector(200,0,0)}) local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(2)) w.tick()
 local rag=w.created[1] local bodies=rag.bodies
 local function most(what) local s=0 for i=0,17 do local v=what=='spin' and bodies[i]:GetAngleVelocity() or bodies[i]:GetVelocity() s=math.max(s,v:Length()) end return s end
 -- The game pushes the part it finds at the place the damage names: the lever, times the force. (A hand of half a kilogram.)
 local levers=0
 local function bullet(target,at) local d=w.damage(5) d.attacker=ply d.position=at local parts=target.bodies local b=parts[7]
  for _,f in pairs(w.hooks.EntityTakeDamage) do f(target,d) end
  local best=math.huge for i=0,17 do best=math.min(best,parts[i]:GetPos():Distance(d.position)) end levers=math.max(levers,best)
  b:SetAngleVelocityInstantaneous(b:GetAngleVelocity()+Vector(best*900,0,0)) b:SetVelocityInstantaneous(b:GetVelocity()+Vector(0,best*40,0))
  for _,f in pairs(w.hooks.PostEntityTakeDamage) do f(target,d,true) end end
 for n=1,30 do bullet(rag,bodies[7]:GetPos()+Vector(400,n,0)) if n%2==0 then w.advance(.04) w.tick() end check(most('spin')<=A.SPIN_MOST*1.2 and most()<=A.SPEED_MOST*1.3,'bullet '..n..': '..most('spin')..' degrees, '..most()..' inches') end
 check(levers<=A.HIT_FAR,'and none is pushed by a lever of its own length: '..levers)
 -- What another add-on gives it between two hits, and what is no number.
 rag.mark=nil bodies[11]:SetAngleVelocityInstantaneous(Vector(122685,15310,-12211)) bodies[11]:SetVelocityInstantaneous(Vector(0/0,0,0)) w.tick()
 local v=bodies[11]:GetVelocity() check(bodies[11]:GetAngleVelocity():Length()<=A.SPIN_MOST*1.25 and v.x==v.x,'taken back within a tick')
 -- Killed and let go: looked after for some seconds more, then no longer.
 rag:TakeDamageInfo(w.damage(500)) A.Release(rag,'test') check(not A.Has(rag),'let go') bodies[4]:SetAngleVelocityInstantaneous(Vector(90000,0,0)) w.tick() check(bodies[4]:GetAngleVelocity():Length()<=A.SPIN_MOST*1.25,'a moment later')
 -- Another add-on's gun, welded to the hand, fires on and pushes the hand with 2000 at each of thirty shots in a second, seconds after her death.
 local stage=2 mmdhl.life={Stage=function() return stage end,Still=function() end} w.advance(A.SANE_FOR+2) w.tick()
 local gun=w.prop(4) rag.Constraints={{valid=true,IsValid=function() return true end,Ent1=rag,Ent2=gun}} function isentity(e) return type(e)=='table' and e.GetPhysicsObject~=nil end w.advance(.6) w.tick()
 local hips=0 for n=1,30 do local h=bodies[11] h:SetVelocityInstantaneous(h:GetVelocity()+Vector(2000/h:GetMass(),0,0)) gun.phys:SetAngleVelocityInstantaneous(Vector(0,90000,0)) for _=1,4 do w.advance(1/120) w.tick() end
  hips=math.max(hips,bodies[0]:GetVelocity():Length()) check(h:GetVelocity():Length()<=A.SPEED_MOST*1.3 and gun.phys:GetAngleVelocity():Length()<=A.SPIN_MOST*1.25,'shot '..n..': the hand '..h:GetVelocity():Length()) end
 check(hips<200,'her arm swings, and she stays: '..hips) rag.Constraints=nil stage=4 w.advance(1.6) w.tick() w.advance(1) w.tick() w.tick() check(next(K.mended)==nil,'dead: nobody looks any more') mmdhl.life=nil
 bodies=rag.bodies K.look(rag,w.now) w.advance(A.SANE_FOR+.1) w.tick() check(next(K.mended)==nil,'and after a hit on the dead for some seconds')
 -- A ragdoll of the library, that nobody drives.
 local doll=w.ragdoll() bodies=doll.bodies levers=0 bullet(doll,bodies[7]:GetPos()+Vector(300,0,0)) check(levers<=A.HIT_FAR and most('spin')<=A.SPIN_MOST*1.25,'one of the library\'s: '..levers)
 -- What cannot be moved is left alone, and an ordinary fall is nobody's business.
 bodies[2]:EnableMotion(false) for i=0,17 do bodies[i].vel=Vector(0,0,-1900) end check(K.sane(bodies,0)==0,'a long fall')
 check(w.errors==nil,w.errors)
 -- Which part the deadly hit met, of one who was still herself: the game's word. (A leg was called a head: her body is made in that tick.)
 local leg=w.char({asset='asset',health=4,full=100,pos=Vector(0,300,0)}) function leg:LastHitGroup() return HITGROUP_LEFTLEG end leg:TakeDamageInfo(w.damage(30)) if not leg.dead then leg.dead=true end
 local killed for _,r in ipairs(w.created) do if r.MMDHLKilled and r~=rag then killed=r.MMDHLKilled end end
 check(killed and killed.head==false and killed.part>=12 and killed.part<=14,'a leg: part '..tostring(killed and killed.part)..', head '..tostring(killed and killed.head))
end

function scenarios.copies()
 -- The duplicator and saves (ADR 0378): a copy is of the game's own character, not of what the engine does with it.
 local function copy(ent)
  local list={} duplicator.GetAllConstrainedEntitiesAndConstraints(ent,list,{})
  local out={} for _,e in pairs(list) do out[#out+1]=e end
  return out
 end
 local function loose(data,what)
  for i=0,17 do local o=data.PhysicsObjects[i] check(o and o.Frozen==nil and o.NoGrav==nil,what..': body '..i..' loose, with its gravity') end
 end
 local w=game('server',true,{drive=true})
 local A=w.M
 -- Off: the game's own walk and copy, as they are.
 local plain=w.ragdoll() plain.DoNotDuplicate=true
 plain.bodies[3]:EnableGravity(false) plain.bodies[4]:EnableMotion(false)
 check(#copy(plain)==0,'off: what may not be copied is not')
 plain.DoNotDuplicate=nil
 local data=duplicator.CopyEntTable(plain)
 check(data.PhysicsObjects[3].NoGrav==true and data.PhysicsObjects[4].Frozen==true,'off: a copy is the body as it is')
 w.set('mmdhl_active_ragdoll',1)
 data=duplicator.CopyEntTable(plain)
 check(data.PhysicsObjects[3].NoGrav==true and data.PhysicsObjects[4].Frozen==true,'on: a body the engine does not have is copied as it is')
 -- A living character the engine takes: the body that stands in is not copied itself; a copy of it is its NPC.
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(5,M.DMG.CLUB))
 local rag=w.created[1] local st=A.Driven()[rag]
 check(st and st.npc==npc and A.Waiting(npc) and rag.DoNotDuplicate==true,'a body stands in for the living character')
 local list=copy(rag) check(#list==1 and list[1]==npc,'a copy of the body the player sees is a copy of its character')
 list=copy(npc) check(#list==1 and list[1]==npc,'and so is a copy of the character itself')
 -- The body the engine has is copied loose and with the game's gravity: the game's physics moves it without.
 check(st.host==true and rag.bodies[0].gravity==false and rag.bodies[0].motion==true,'the engine moves the body without gravity')
 loose(duplicator.CopyEntTable(rag),'the driven body')
 check(rag.bodies[0].gravity==false,'the body itself is left as the engine has it')
 -- It dies: the body is its corpse, a body of the game's, and copied as itself.
 rag:TakeDamageInfo(w.damage(500))
 check(npc.dead and st.kind=='corpse' and rag.DoNotDuplicate==nil,'the corpse may be copied')
 list=copy(rag) check(#list==1 and list[1]==rag,'as itself')
 check(st.id~=nil,'still the engine\'s') loose(duplicator.CopyEntTable(rag),'the dying body')
 -- A ragdoll brought to life.
 local woken=w.ragdoll() check(A.Wake(woken,NULL)==true,'brought to life')
 check(woken.bodies[0].gravity==false,'moved without gravity')
 loose(duplicator.CopyEntTable(woken),'a ragdoll brought to life')
 -- A living character's face, turned chest and eye target as they were before the face module wrote them; what
 -- another writer changed since stays.
 local other=w.char({asset='asset',health=40,full=40,pos=Vector(200,0,0)})
 local c=A.Characters()[other] check(c~=nil,'a character of the engine\'s')
 other.morphs={0,.7,.3}
 other:ManipulateBoneAngles(4,Angle(0,12,0)) other:ManipulateBoneAngles(5,Angle(0,9,0))
 other.MMDEyeTarget=Vector(50,0,60)
 c.hitFace={ent=other,faceOwn={[1]={base=.1,last=.7,weight=.7},[2]={base=0,last=.5,weight=.5}},
  torsoPose={bone=4,base=Angle(0,0,0),last=Angle(0,12,0)},eyeSent=Vector(50,0,60)}
 data=duplicator.CopyEntTable(other)
 local morphs=data.EntityMods.MMDHLNative.morphs
 near(morphs[2],.1,1e-9,'its own weight under the hit face') near(morphs[3],.3,1e-9,'a weight another writer set since')
 check(data.BoneManip[4]==nil and data.BoneManip[5].a.y==9,'the chest as it was, another bone as it is')
 check(data.EntityMods.MMDHLNative.eyeTarget:IsZero(),'no eye target of the engine\'s')
 check(other.morphs[2]==.7 and other:GetManipulateBoneAngles(4).y==12 and other.MMDEyeTarget.x==50,'the character itself as it is')
 -- Off again: every copy is the game's as it is.
 w.set('mmdhl_active_ragdoll',0)
 near(other.morphs[2],.1,1e-9,'switched off, the face is the character\'s again')
 other.morphs[2]=.7 c.hitFace={ent=other,faceOwn={[1]={base=.1,last=.7,weight=.7}}}
 data=duplicator.CopyEntTable(other)
 near(data.EntityMods.MMDHLNative.morphs[2],.7,1e-9,'off: nothing of a copy changed')
end

function scenarios.switch()
 -- No module in the game: the switch stays without effect, with a word for the settings page and no error.
 local w=game('server',false)
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.active==false and w.hookCount('MMDHL.Active')==0 and w.globals.MMDHLActiveStatus=='no_module','no module: '..tostring(w.globals.MMDHLActiveStatus))
 check(w.asked=='mmdhl_active' and w.required==0 and w.errors==nil,'asked, not loaded, no error')
 -- The first round's module (a game not started again after the update): said, and nothing is switched on.
 w=game('server',true,{old=true})
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.active==false and w.hookCount('MMDHL.Active')==0 and w.called('Open')==0 and tostring(w.globals.MMDHLActiveStatus):find('older one'),'an older module: '..tostring(w.globals.MMDHLActiveStatus))
 check(w.errors==nil and select(2,w.printed:gsub('older one',''))==1 and next(w.sents)==nil,'said once on the console, not as an error; nothing made')
 -- So with the second round's (no walls, no near misses, no pointed gun).
 w=game('server',true,{second=true})
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.active==false and w.hookCount('MMDHL.Active')==0 and w.called('Open')==0 and tostring(w.globals.MMDHLActiveStatus):find('older one'),'the second round\'s module: '..tostring(w.globals.MMDHLActiveStatus))
 -- With it: opened, the hooks on, the shapes' class known, the clients told; off: everything let go and closed.
 w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 check(w.M.active==true and w.required==1 and w.called('Open')==1 and w.globals.MMDHLActiveStatus=='on','on')
 check(w.hookCount('MMDHL.Active')==20,'20 hooks, got '..w.hookCount('MMDHL.Active'))
 for _,event in ipairs({'Tick','EntityTakeDamage','PostEntityTakeDamage','OnNPCKilled','EntityRemoved','OnEntityCreated','MMDHLActorCreated','ShouldCollide','PhysgunPickup','OnPhysgunPickup','PhysgunDrop','OnPhysgunReload',
  'StartCommand','GravGunPunt','GravGunPickupAllowed','AllowPlayerPickup','PreCleanupMap','ShutDown','EntityFireBullets'}) do check(w.hooks[event] and w.hooks[event]['MMDHL.Active'],event) end
 check(w.hooks.Think==nil or w.hooks.Think['MMDHL.Active']==nil,'no frame hook')
 check(w.sents.mmdhl_active_part and w.registered==1,'the shapes\' class')
 check(w.net[1][1]=='mmdhl_active' and w.net[1][2]==true,'the clients are told')
 check(w.properties.mmdhl_active_wake and w.properties.mmdhl_active_rest,'the right-click entries')
 local switches=w.last('Switches') check(switches[2]==true and switches[3]==false and switches[4]==true,'the step limit on, the engine\'s head shot rule off')
 check(switches[5]==nil and switches[6]==true,'bodies side by side as the module has it, a standing body\'s feet kept where they stand')
 w.set('mmdhl_active_ragdoll_step_limit',0) check(w.last('Switches')[2]==false,'a switch follows its setting')
 w.set('mmdhl_active_ragdoll',0)
 check(w.M.active==false and w.hookCount('MMDHL.Active')==0 and w.called('Close')==1 and w.globals.MMDHLActiveStatus=='off','off')
 check(w.net[#w.net][2]==false,'the clients are told')
 -- On again: the module is not required twice, the engine is opened again, the class is made once.
 w.set('mmdhl_active_ragdoll',1)
 check(w.required==1 and w.called('Open')==2 and w.M.active and w.registered==1,'opened again')
 -- A client: told by the server, it registers the entries; they show only while the server says the engine runs.
 local c=game('client',true)
 c.incoming=true c.receive.mmdhl_active()
 check(c.M.active and c.properties.mmdhl_active_wake,'the client\'s entries')
 check(c.M.Hands and c.hooks.Think['MMDHL.ActiveHands'],'and its frame hook for the fingers, while it is on')
 local rag=c.ragdoll() rag.nw.MMDHLNativeBodyCount=18
 local wake=c.properties.mmdhl_active_wake
 check(wake.Filter(wake,rag,NULL)==false,'not while the engine is not running')
 c.globals.MMDHLActiveStatus='on' check(wake.Filter(wake,rag,NULL)==true,'offered')
 rag.nw.MMDHLActiveDriven=true check(wake.Filter(wake,rag,NULL)==false,'not on a driven body')
 local rest=c.properties.mmdhl_active_rest
 check(rest.Filter(rest,rag,NULL)==false,'Put down only on a ragdoll brought to life') rag.nw.MMDHLActiveKind='dummy' check(rest.Filter(rest,rag,NULL)==true,'Put down')
 rag.nw.MMDHLPhysicsTestCopy=true check(rest.Filter(rest,rag,NULL)==false,'not the physics editor\'s copy')
 check(c.required==0 and next(c.sents)==nil,'a client never loads the module, nor makes the shapes\' class')
 -- While this player pulls a character with the physics gun, the wheel is the pull's length, not the next weapon.
 local bind=c.hooks.PlayerBindPress['MMDHL.Active']
 local me=c.entity('player')
 check(bind(me,'invnext')==nil,'the wheel is the weapons\' otherwise')
 me.nw.MMDHLActivePulling=true
 check(bind(me,'invnext')==true and bind(me,'invprev')==true and bind(me,'+attack')==nil,'the wheel is the pull\'s while pulling')
 c.incoming=false c.receive.mmdhl_active()
 check(c.M.active==false and (c.hooks.PlayerBindPress==nil or c.hooks.PlayerBindPress['MMDHL.Active']==nil),'off: the client\'s hook goes')
 check(c.hooks.Think['MMDHL.ActiveHands']==nil,'and the fingers\' frame hook')
end

function scenarios.body_shapes()
 -- active_body.lua by itself: the shapes' class, a rig's hulls, a set built, moved, read and removed.
 local w=game('server',true)
 local B=w.M.Bodies
 check(next(w.sents)==nil,'no entity class while the switch is off')
 B.Register() B.Register()
 local class=w.sents.mmdhl_active_part
 check(class and w.registered==1 and class.MMDHLActivePart==true and class.DoNotDuplicate==true and class.PhysgunDisabled==true and class.MMDHLSceneExcluded==true,'the class')
 check(class.TestCollision({})==nil and class.UpdateTransmitState({})==TRANSMIT_NEVER,'never hit by a trace, never sent to a client')
 check(class.GravGunPickupAllowed({})==false and class.GravGunPunt({})==false,'not the gravity gun\'s')
 -- A rig's hulls.
 local rig=w.rig
 local hulls=assert(B.Shapes(rig))
 check(#hulls[0].points==8 and hulls[0].mins.x==-1 and hulls[0].maxs.z==1,'a hull\'s points and bounds')
 check(#hulls[14].points==6 and hulls[14].mins.x==-6 and hulls[14].maxs.z==1,'the foot\'s own hull')
 check(B.Shapes(rig)==hulls,'made once per rig')
 local bare,why=B.Shapes({key='bare',bodies={{name='ValveBiped.Bip01_Pelvis',hull={{0,0,0},{1,0,0},{0,1,0},{0,0,1}}}}})
 check(bare==nil and why:find('Spine1'),'a rig without a hull: '..tostring(why))
 check(B.Shapes({key='bare'})==nil and B.Make(w.ragdoll(),{key='bare'},{},function() return Vector(),Angle() end)==nil,'remembered, and no set')
 -- A set: 18 shapes owned by a character, each where its body is, weighing what the engine's parts do, within reason.
 local owner=w.ragdoll({pos=Vector(100,0,0)})
 local masses={} for i=1,18 do masses[i]=i end masses[3]=0 masses[4]=9999 masses[5]=nil
 local set=assert(B.Make(owner,rig,masses,function(i) return Vector(100+i,0,50),Angle(0,i,0) end))
 check(set.count==18 and #w.parts==18 and set.owner==owner,'18 shapes')
 for i=0,17 do local e=set.bodies[i].ent check(e.class=='mmdhl_active_part' and e.MMDHLSet==set and e.MMDHLIndex==i and e.owner==owner and owner.owned[e] and e.spawned and e.phys==nil and e.shadow==false,'shape '..i) end
 near(set.bodies[5].ent.pos.x,105) check(set.bodies[5].ent.ang.y==5,'placed')
 check(set.bodies[0].mass==1 and set.bodies[2].mass==.1 and set.bodies[3].mass==500 and set.bodies[4].mass==5,'weights, within reason')
 -- No physics until built: nothing to read.
 local seen=B.Read(set,{})
 check(#seen==216,'216 numbers') for k=1,216 do check(seen[k]==0,'not built: zeros') end
 check(B.Work(set)==true and w.builds==0,'nothing to build before the set knows what to be')
 -- Shadows: built four a tick.
 B.SetMode(set,'shadow')
 check(B.Work(set)==false and w.builds==4,'four shapes a tick') check(B.Work(set)==false and B.Work(set)==false and B.Work(set)==false and w.builds==16,'and four more')
 check(B.Work(set)==true and w.builds==18 and B.Work(set)==true and w.builds==18,'all built, once')
 local b=set.bodies[7]
 check(b.phys.shadow==true and b.phys.gravity==false and b.phys.drag==false and b.phys.mass==8 and b.mode=='shadow' and b.ent.MMDHLLive==nil,'a shadow')
 check(b.ent.move==MOVETYPE_VPHYSICS and b.ent.solidType==SOLID_VPHYSICS and b.ent.customCollisions==true and b.ent.customCheck==true and b.ent.rules==1,'in the physics, with its own collision rule')
 check(#b.ent.hull==8 and b.ent.bounds[1].x==-1,'its body\'s own hull')
 local npc=w.entity('npc_citizen',{pos=Vector(10,20,30)})
 local bones={} for i=0,17 do bones[i]=i end
 B.Follow(set,npc,bones,.015)
 near(b.phys.shadowTo.z,30+38-7) check(b.phys.shadowed==1 and b.phys.shadowAng.y==7,'each shadow told where its bone is')
 -- Where each shape's weight sits, for the module: given once, and again after a rebuild.
 local centres=B.Centres(set)
 check(#centres==54 and centres[1]==.5 and centres[2]==0 and B.Centres(set)==nil,'the centres of mass, given once')
 -- Plain bodies: the shapes of the other mode are out of the physics until they are rebuilt.
 B.SetMode(set,'plain')
 check(b.phys.collide==false and set.ready==false,'out of the physics until it is rebuilt')
 local old=b.phys
 for _=1,5 do B.Work(set) end
 check(set.ready and b.phys~=old and b.phys.shadow==nil and b.mode=='plain' and b.ent.MMDHLLive==true and w.builds==36 and b.phys.collide==true,'rebuilt as plain bodies')
 check(B.Centres(set)~=nil,'the centres again after a rebuild')
 B.SetMode(set,'plain') check(set.ready,'the same mode again changes nothing')
 -- What the physics left of them.
 b.phys.pos=Vector(1,2,3) b.phys.ang=Angle(4,5,6) b.phys.vel=Vector(7,8,9) b.phys.spin=Vector(10,11,12)
 seen=B.Read(set,{})
 for n=1,12 do check(seen[7*12+n]==n,'what the physics left of shape 7: '..n) end
 -- Sent on their way, or put in place.
 local cmd={} for i=0,17 do for n=1,7 do cmd[i*7+n]=n<7 and (i*10+n) or 0 end end
 cmd[3*7+7]=1
 local pose={} for i=0,17 do for n=1,6 do pose[i*6+n]=i*100+n end end
 b.phys.asleep=true
 B.Send(set,cmd,pose)
 check(b.phys.vel.x==71 and b.phys.vel.z==73 and b.phys.spin.x==74 and b.phys.spin.z==76 and b.phys.asleep==false,'a shape sent on its way, awake')
 local put=set.bodies[3].phys
 check(put.pos.x==301 and put.pos.z==303 and put.ang.p==304 and put.vel:IsZero() and put.spin:IsZero(),'a shape put in place')
 -- Parked (a body that lies as the game's own ragdoll): out of the physics, not read, not sent.
 B.Park(set,true)
 check(b.phys.collide==false,'parked')
 b.phys.vel=Vector(5,5,5) B.Send(set,cmd,pose) check(b.phys.vel.x==5,'a parked shape is not sent')
 check(B.Read(set,{})[7*12+1]==0,'and reads as not there')
 local told=b.phys.shadowed B.Follow(set,npc,bones,.015) check(b.phys.shadowed==told,'nor told of a bone')
 B.Park(set,false) check(b.phys.collide==true and B.Read(set,{})[7*12+1]==1,'back')
 -- What collides: the map is the engine's own ground, a set's shapes pass each other, two sets meet only when one is
 -- the engine's.
 local other=assert(B.Make(w.ragdoll(),rig,masses,function() return Vector(),Angle() end))
 local a,c,d=set.bodies[1].ent,set.bodies[2].ent,other.bodies[1].ent
 local prop,world=w.entity('prop_physics'),w.entity('worldspawn',{world=true})
 local brush,box=w.entity('func_brush',{solidType=SOLID_BSP,move=MOVETYPE_NONE}),w.entity('func_physbox',{solidType=SOLID_BSP,move=MOVETYPE_VPHYSICS})
 check(B.ShouldCollide(prop,prop)==nil,'no word on other pairs')
 check(B.ShouldCollide(a,c)==false,'a set\'s own shapes pass each other')
 check(B.ShouldCollide(a,d)==true and B.ShouldCollide(d,a)==true,'two sets meet when one is the engine\'s')
 B.SetMode(set,'shadow') for _=1,5 do B.Work(set) end
 check(B.ShouldCollide(a,d)==false,'two sets that follow their animations do not')
 check(B.ShouldCollide(a,world)==false and B.ShouldCollide(world,a)==false and B.ShouldCollide(a,brush)==false,'the map is the engine\'s own ground')
 check(B.ShouldCollide(a,box)==nil and B.ShouldCollide(prop,a)==nil,'what moves by physics meets the shapes')
 -- What touches a shape is queued for active.lua, up to a cap.
 local theirs={valid=true,GetMass=function() return 30 end}
 a:PhysicsCollide({HitEntity=prop,HitObject=theirs,TheirOldVelocity=Vector(300,0,0),TheirNewVelocity=Vector(100,0,0),Speed=250,HitPos=Vector(1,2,3)})
 local t=B.touches[1]
 check(#B.touches==1 and t.set==set and t.index==1 and t.other==prop and t.mass==30 and t.speed==250 and t.was.x==300 and t.now.x==100 and t.pos.z==3,'a touch')
 a:PhysicsCollide({HitEntity=NULL,Speed=1,HitPos=Vector()}) check(#B.touches==1,'not the world')
 a.MMDHLSet=nil a:PhysicsCollide({HitEntity=prop,Speed=1,HitPos=Vector()}) a.MMDHLSet=set check(#B.touches==1,'not a shape of no set')
 for _=1,200 do a:PhysicsCollide({HitEntity=prop,HitObject=theirs,Speed=1,HitPos=Vector()}) end
 check(#B.touches==B.MOST_TOUCHES,'capped')
 check(B.touches[2].now.x==0 and B.touches[2].was.x==0,'no velocities given')
 -- Another owner (a living character's shapes go on with its body when it dies), and the end.
 local body=w.ragdoll()
 B.Rehome(set,body,owner)
 check(set.owner==body and a.owner==body and body.owned[a] and not owner.owned[a],'rehomed')
 owner:Remove() check(a.valid and B.Whole(set),'the first owner\'s end is not theirs')
 set.bodies[9].ent:Remove() check(B.Whole(set)==false and set.gone,'one gone: the set is not whole')
 local built=w.builds B.SetMode(set,'plain') check(B.Work(set)==false and w.builds==built,'and nothing more is built for it')
 B.Remove(set) for i=0,17 do check(set.bodies[i]==nil,'emptied') end check(not a.valid,'removed')
 B.Remove(nil)
 body:Remove()
 B.Forget() check(#B.touches==0 and B.Shapes(rig)~=hulls,'forgotten')
 check(w.errors==nil,w.errors)
end

function scenarios.ragdoll()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 local rag=w.ragdoll({pos=Vector(50,60,70)})
 check(A.Wake(w.entity('prop_physics'),NULL)==false,'not a prop')
 rag.bodies[4].asleep=true
 check(A.Wake(rag,NULL)==true,'brought to life')
 check(w.called('Body')==1 and w.called('Masses')==1 and w.called('Spawn')==1 and w.called('World')==1 and w.called('Balance')==1 and w.called('GetUp')==0,'a body, its weights, an actor, its ground, its balance')
 check(w.untracked==rag,'the collision joints let go of it')
 check(rag.nw.MMDHLActiveDriven==true and rag.nw.MMDHLActiveKind=='dummy' and rag.MMDHLActive==true,'marked')
 -- Placed, not simulated; not colliding (its shapes do that); awake, or the game would not send its pose on.
 for i=0,17 do local p=rag.bodies[i] check(p.motion==false and p.collide==false and p.asleep==false and (p.woken or 0)>=1,'body '..i) end
 local body=w.last('Body')
 check(#body[2]==21 and #body[3]==63 and body[8]==2,'the carrier\'s skeleton at the size the engine picks')
 -- Fitted with its arms hanging: the left forearm (the carrier's eleventh bone) lower than its A pose has it (45).
 check(body[3][11*3]<45-3 and body[3][5*3]==45,'arms hanging, the spine as it is: '..body[3][11*3])
 local spawn=w.last('Spawn')
 check(spawn[2]==7 and #spawn[3]==108 and #spawn[4]==108 and spawn[5]==.015,'where the bodies are and were')
 near(spawn[3][1],50) near(spawn[3][3],108) near(spawn[3][6*17+3],108-17)
 local world=w.last('World')
 check(world[10]==25 and world[11]==25 and #world[12]==625 and w.traces>=625,'a patch of 25 by 25 heights')
 -- Its shapes: 18 colliders owned by the ragdoll, where its bodies are, weighing what the engine's parts weigh.
 local r=A.Driven()[rag]
 local set=r.set
 check(set and set.owner==rag and #w.parts==18 and set.want=='plain' and not set.parked and w.builds==0,'its shapes')
 near(set.bodies[6].ent.pos.z,108-6) check(set.bodies[6].mass==1+7,'where the body is, with the part\'s weight')
 check(A.Wake(rag,NULL)==true and w.called('Spawn')==1 and #w.parts==18,'twice is once')
 -- A tick: what the physics left of the shapes goes to the engine, the engine steps, the bodies are placed where it
 -- has them, and the shapes are sent after them. The shapes are built a few a tick.
 tick()
 check(w.called('Step')==1 and w.called('Feel')==1 and w.called('Drive')==1,'one reading, one step, one sending a tick')
 near(rag.bodies[0].pos.z,101) near(rag.bodies[17].pos.x,22) near(rag.bodies[3].ang.y,2)
 for i=0,17 do check(rag.bodies[i].motion==false and rag.bodies[i].placed==1,'placed once') end
 check(w.getUpAfter==2,'the get-up time is the setting')
 local feel=w.last('Feel')
 check(feel[2]==r.id and #feel[3]==216 and feel[4]==A.FEEL_GATE and feel[5]==A.FEEL_TURN,'what the physics left of the shapes')
 near(feel[3][1],50) near(feel[3][3],108) check(feel[3][4*12+1]==0 and w.builds==4,'a shape not built yet reads as not there')
 check(w.called('Centres')==1 and #w.last('Centres')[3]==54,'where each shape\'s weight sits')
 local drive=w.last('Drive')
 check(drive[2]==r.id and drive[4]==.015 and drive[5]==nil and drive[6]==A.SHAPE_SPEED and drive[7]==A.SHAPE_FAR,'the shapes are sent after the engine\'s own pose')
 check(set.bodies[2].phys.vel.x==12 and set.bodies[2].phys.spin.z==3 and set.bodies[5].phys==nil,'the built ones on their way')
 for _=1,4 do tick() end
 check(set.ready and w.builds==18 and set.bodies[17].phys.vel.x==27,'all built in five ticks')
 -- A shape too far off its place is put there.
 w.putInPlace={[9]=true} tick() w.putInPlace=nil
 near(set.bodies[9].phys.pos.x,5+9) near(set.bodies[9].phys.pos.z,100+w.steps-9) check(set.bodies[9].phys.vel:IsZero(),'put in place')
 -- A push through the shapes counts as a hit: the body is not handed back or let go while it is pushed about.
 w.feel=40 tick() check(r.hitAt==w.now and r.felt==40,'felt') w.feel=nil
 -- A body something set moving again (a tool that unfreezes what it touches) or sent to sleep is placed, awake; and a
 -- driven body is not picked up by hand or by the gravity gun.
 rag.bodies[5].motion=true rag.bodies[6].asleep=true
 tick()
 check(rag.bodies[5].motion==false and rag.bodies[6].asleep==false,'still placed, still awake')
 check(w.hooks.AllowPlayerPickup['MMDHL.Active'](NULL,rag)==false and w.hooks.AllowPlayerPickup['MMDHL.Active'](NULL,w.ragdoll())==nil,'not picked up by hand while driven')
 check(w.hooks.GravGunPickupAllowed['MMDHL.Active'](NULL,rag)==false,'nor by the gravity gun')
 -- A second carrier of the same rig shares the engine's body; the most at once.
 local other=w.ragdoll({pos=Vector(500,0,0)})
 check(A.Wake(other,NULL) and w.called('Body')==1 and w.called('Spawn')==2 and #w.parts==36,'one body a carrier')
 local o=A.Driven()[other]
 w.set('mmdhl_active_ragdoll_max',2)
 local third=w.ragdoll()
 local told=w.player({})
 check(A.Wake(third,told)==false and third.bodies[0].motion==true and #w.parts==36 and told.told:find('too many'),'no third body, and the player is told why')
 -- A shot: the engine's reaction with the health it has left; health 100, 40 damage, knockdown 35 %.
 w.hooks.EntityTakeDamage['MMDHL.Active'](rag,w.damage(40))
 local shot=w.last('Shot')
 near(shot[9],100+100*(.6-.35)/.65,1e-3,'60 of 100 left') near(shot[10],700*.0254,1e-3,'the bullet\'s push') check(shot[11]=='POWERFUL_WEAPON','a hard hit')
 -- Poison is nothing to its muscles.
 w.hooks.EntityTakeDamage['MMDHL.Active'](rag,w.damage(1000,M.DMG.POISON))
 check(w.called('Shot')==1,'no reaction to poison')
 -- Gone down and lying slow: the game's own ragdoll until it gets up. Its agent is freed, its place among the driven
 -- bodies with it, its shapes are out of the physics, and the Dynamic Ragdoll Collision Joint may have it.
 mmdhl.anatomy.active=true
 w.states[o.id]={[S.fallen]=1}
 tick() check(o.phase=='react','not at once')
 w.advance(A.DOWN_TIME+.01) tick()
 check(o.phase=='down' and o.id==nil and other.MMDHLActive==nil and other.nw.MMDHLActiveDriven==true and w.called('Free')==1,'down: '..tostring(o.phase))
 for i=0,17 do local p=other.bodies[i] check(p.motion==true and p.collide==true,'the game\'s physics has body '..i) end
 near(other.bodies[1].vel.x,7) near(other.bodies[1].spin.z,12)
 check(o.set.parked==true and o.set.bodies[0].phys.collide==false and w.tracked==other,'its shapes parked, the collision joints may have it')
 check(w.hooks.AllowPlayerPickup['MMDHL.Active'](NULL,other)==nil,'a lying body is the game\'s to pick up')
 check(A.Wake(third,NULL)==true,'its place among the driven bodies is free') A.Release(third,'test')
 -- What the map does to a lying body is no hit (the game calls every bump a crushing one); what a prop does is.
 local health=o.health
 w.hooks.EntityTakeDamage['MMDHL.Active'](other,w.damage(30,M.DMG.CRUSH))
 check(o.health==health,'the floor does not hurt')
 local crush=w.damage(30,M.DMG.CRUSH) crush.inflictor=w.prop(30)
 w.hooks.EntityTakeDamage['MMDHL.Active'](other,crush)
 check(o.health==health-30 and o.phase=='down' and w.called('Push')==0,'a prop does, and the engine is not asked while it lies')
 -- It lies slow for the get-up time, unheld, then gets up by the engine's motion: taken again as it lies.
 w.getUp={3,1}
 tick() check(o.phase=='down','lying')
 w.advance(1) other.bodies[0].vel=Vector(100,0,0) tick() check(o.phase=='down' and o.quietAt==nil,'kicked: the count starts again') other.bodies[0].vel=Vector()
 tick() w.advance(1.9) tick() check(o.phase=='down','not yet')
 other.heldByPlayer=true w.advance(.2) tick() check(o.phase=='down' and o.quietAt==nil,'not while a player holds it') other.heldByPlayer=nil
 tick() w.advance(2.01)
 for i=0,17 do other.bodies[i].asleep=true end
 tick()
 check(o.phase=='rise' and o.id and o.clip==true and o.riseFor==o.risePlan.lasts and o.riseFor>2,'getting up, at its own pace: '..tostring(o.phase))
 check(w.called('Spawn')==4 and w.last('GetUp')[2]==o.id and #w.last('GetUp')[3]==108,'a fresh agent, and the motion from the pose it lies in')
 near(w.last('GetUp')[3][3],other.bodies[0].pos.z)
 check(o.set.parked==false and other.bodies[3].motion==false and other.bodies[3].collide==false and other.bodies[3].asleep==false and w.untracked==other,'the engine\'s again, awake')
 local leashes=w.called('Leash')
 w.states[o.id]={[S.rising]=1}
 w.advance(1) tick() check(o.phase=='rise' and w.called('Renew')==0 and w.called('Leash')==leashes,'on its way up, by the motion alone')
 -- The motion over: a fresh agent standing where it stands, on the ground under it (7 higher here than where it
 -- lay), which balances, held by the chest for a moment; the picture is faded from the motion's last pose to its.
 w.states[o.id]={[S.rising]=2}
 w.ground=7
 w.advance(2) tick()
 w.ground=nil
 local renew=w.last('Renew')
 check(renew and renew[2]==o.id and #renew[3]==108 and o.phase=='react' and o.clip==nil,'a fresh agent: '..tostring(o.phase))
 near(renew[3][1],5) near(renew[3][2],6) near(renew[3][3],7+38,1e-3,'standing on the ground under where it is')
 check(w.last('Balance')[2]==o.id,'which balances')
 local hold=w.last('Leash')
 check(hold[2]==o.id and hold[3]==10 and hold[10]==A.STEADY_REACH,'a short leash on the chest')
 near(hold[6],7+45,1e-3,'at the chest\'s standing height') near(hold[9],7+45,1e-3)
 local unleashed=w.called('Unleash')
 local placedBefore=other.bodies[0].placed
 -- For as long as the two poses are apart (ADR 0307): far here (the made-up engine has it 60 over where it stands).
 near(o.blendFor,A.BLEND_TIME*M.BLEND_MOST,1e-6,'the fade takes as long as the poses are apart')
 w.advance(A.STEADY_TIME*.75) tick()
 check(other.bodies[0].placed==placedBefore+1,'placed')
 local z=other.bodies[0].pos.z
 check(z>100 and z<100+w.steps,'the picture is between the pose it had and the engine\'s: '..z)
 check(type(w.lastOf('Drive',o.id)[5])=='table' and #w.lastOf('Drive',o.id)[5]==108,'its shapes go where the picture is')
 near(w.lastOf('Drive',o.id)[5][3],z)
 check(w.called('Unleash')==unleashed,'still held')
 w.advance(A.STEADY_TIME*.3) tick()
 check(w.called('Unleash')>unleashed,'let go once it has had its moment')
 w.advance(o.blendFor) tick()
 near(other.bodies[0].pos.z,100+w.steps,1e-6,'then the engine\'s')
 check(w.lastOf('Drive',o.id)[5]==nil,'and its shapes go after the engine\'s own pose')
 -- A body the engine has no get-up motion for is helped up by its chest, and stood up when its hips are up.
 w.getUp=nil
 w.states[r.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(r.phase=='down','down')
 -- (It has 60 of its 100 left: it lies longer than one unhurt, ADR 0307.)
 near(r.getup,2*(1+.4),1e-6,'a hurt one lies longer')
 tick() w.advance(2.01) tick() check(r.phase=='down','not yet')
 w.advance(r.getup-2) tick()
 check(r.phase=='rise' and r.clip==nil and r.id,'helped up')
 local leash=w.lastOf('Leash',r.id)
 check(leash and leash[3]==10,'a leash on the chest')
 near(leash[9],0+45+2,1e-3,'reeled to where the chest is when it stands, over the ground')
 local renews=w.called('Renew')
 w.advance(.1) tick() check(r.phase=='react' and w.called('Renew')==renews+1,'reeled in, and up')
 local reeled for _,c in ipairs(w.calls) do if c[1]=='Leash' and c[2]==r.id and c[4]==nil and c[10]<leash[10] then reeled=c end end
 check(reeled,'the leash shortened on the way')
 -- Hit while it gets up by the motion: the motion ends, it reacts, and gets up again later.
 w.getUp={2.5,0}
 w.states[r.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() tick() w.advance(r.getup+.01) tick()
 check(r.phase=='rise' and r.clip==true,'getting up from its front')
 w.states[r.id]={[S.rising]=1}
 w.hooks.EntityTakeDamage['MMDHL.Active'](rag,w.damage(5))
 check(w.called('GetUpStop')==1 and w.last('GetUpStop')[2]==r.id and r.phase=='react' and r.clip==nil,'the motion ends at a hit')
 -- A get-up that does not come to its end: it lies on as the game's ragdoll, and tries again.
 w.states[r.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() tick() w.advance(r.getup+.01) tick()
 check(r.phase=='rise' and r.clip==true,'getting up again')
 w.states[r.id]={}
 tick() check(r.phase=='down' and r.id==nil and w.called('GetUpStop')==2,'it stays down: '..tostring(r.phase))
 -- Put down as it lies: it only stops getting up.
 check(A.Rest(rag)==true and A.Driven()[rag]==nil and rag.nw.MMDHLActiveDriven==false and r.set==nil and not w.parts[1].valid,'put down as it lies')
 check(A.Rest(rag)==false,'not a driven body')
 -- A shot to the head kills a ragdoll brought to life, whatever it has left.
 local head=w.damage(1) head.position=Vector(5+3,6,100+w.steps-3)
 w.hooks.EntityTakeDamage['MMDHL.Active'](other,head)
 check(w.last('Shot')[9]==0 and w.last('Dead')[3]==true and o.phase=='limp','a head shot')
 -- Dead: limp, then let go once it lies slow: Source's ragdoll again, moving as the engine had it, its shapes gone.
 w.advance(.2) tick()
 check(other.nw.MMDHLActiveDriven==true,'still driven while it falls')
 w.advance(A.QUIET_TIME+.05) tick()
 check(other.nw.MMDHLActiveDriven==false and other.MMDHLActive==nil and A.Driven()[other]==nil,'let go')
 for i=0,17 do check(other.bodies[i].motion==true and other.bodies[i].collide==true,'simulated again') end
 near(other.bodies[1].vel.x,7) near(other.bodies[1].spin.z,12)
 check(o.set==nil and not w.parts[19].valid and not w.parts[36].valid,'its shapes are gone')
 -- Put down while the engine has it: limp at once (the behaviours stop first), let go when it lies.
 local fourth=w.ragdoll() check(A.Wake(fourth,NULL))
 local f=A.Driven()[fourth]
 check(A.Rest(fourth)==true and w.called('Relax')>=1 and w.last('Send')[3]=='stopAllBehaviours' and f.phase=='limp' and f.rested,'put down')
 -- Killed as it lay: it is the game's ragdoll already, and stays one.
 local fifth=w.ragdoll() check(A.Wake(fifth,NULL))
 local v=A.Driven()[fifth]
 w.states[v.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(v.phase=='down','down')
 local kill=w.damage(500) kill.inflictor=w.prop(30)
 w.hooks.EntityTakeDamage['MMDHL.Active'](fifth,kill)
 check(A.Driven()[fifth]==nil and fifth.nw.MMDHLActiveDriven==false and fifth.valid,'killed as it lay')
 -- A body removed while driven is forgotten with its shapes, and its place is free again.
 w.set('mmdhl_active_ragdoll_max',6)
 local sixth=w.ragdoll() check(A.Wake(sixth,NULL))
 local freed=w.called('Free')
 local its=A.Driven()[sixth].set.bodies[0].ent
 sixth:Remove()
 check(A.Driven()[sixth]==nil and w.called('Free')==freed+1 and not its.valid,'forgotten, its actor freed, its shapes gone')
 w.set('mmdhl_active_ragdoll_max',1)
 check(A.Wake(w.ragdoll(),NULL)==false,'the one place is the fourth\'s')
 w.set('mmdhl_active_ragdoll_max',6)
 -- The switch off lets every body go and removes every shape.
 w.set('mmdhl_active_ragdoll',0)
 check(next(A.Driven())==nil and fourth.nw.MMDHLActiveDriven==false and fourth.bodies[5].motion==true and fourth.bodies[5].collide==true,'everything let go')
 check(w.called('FreeBody')==1 and w.called('Close')==1,'the engine is emptied and closed')
 for _,e in ipairs(w.parts) do check(not e.valid,'no shape is left') end
 check(w.errors==nil,w.errors)
end

function scenarios.wake_lying()
 -- A ragdoll brought to life where it lies gets up by the motion at once; one that hangs or stands is the balance's.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M
 w.getUp={3.3,0}
 local flat=w.ragdoll({low=true})
 check(A.Wake(flat,NULL)==true,'brought to life')
 local st=A.Driven()[flat]
 check(st.phase=='rise' and st.clip==true and st.riseFor==st.risePlan.lasts and w.called('Balance')==0 and w.called('GetUp')==1,'getting up at once: '..tostring(st.phase))
 near(w.last('GetUp')[3][3],2) check(st.set and st.set.want=='plain','with its shapes')
 -- No motion for it: helped up by the chest.
 w.getUp=nil
 local second=w.ragdoll({low=true,pos=Vector(300,0,0)})
 check(A.Wake(second,NULL)==true and A.Driven()[second].phase=='rise' and A.Driven()[second].clip==nil and w.last('Leash')[2]==A.Driven()[second].id,'helped up by its chest')
 -- Low over the ground it is on, not over the map's lowest floor: one that lies on a roof gets up too, one dropped
 -- from high up falls first.
 w.getUp={3,1}
 w.ground=500
 local roof=w.ragdoll({low=true,pos=Vector(0,300,500)})
 check(A.Wake(roof,NULL)==true and A.Driven()[roof].phase=='rise','on a roof')
 w.ground=-400
 local dropped=w.ragdoll({low=true,pos=Vector(0,600,0)})
 check(A.Wake(dropped,NULL)==true and A.Driven()[dropped].phase=='react' and w.last('Balance')[2]==A.Driven()[dropped].id,'in the air: the balance has it')
 check(w.errors==nil,w.errors)
end

function scenarios.npc()
 local w=game('server',true)
 -- Only the characters spawned while the switch is on are the engine's (the user's limit for this round): one that
 -- stood in the map before stays as the game has it.
 local before=w.spawn('npc_citizen',{asset='asset',health=40,full=40})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 w.advance(2) before:TakeDamageInfo(w.damage(5))
 check(#w.created==0 and before.health==35 and A.Characters()[before]==nil,'what stood there before is left alone')
 local npc=w.spawn('npc_citizen',{asset='asset',health=40,full=40,pos=Vector(10,20,30),velocity=Vector(100,0,0)})
 check(A.Characters()[npc]==nil,'not before the Hotloader has made it its own')
 w.advance(.31) check(A.Characters()[npc]~=nil,'the engine\'s to take')
 local c=A.Characters()[npc]
 -- A hit: a body takes its place in its pose, moving as it moved; the NPC waits, frozen, not solid.
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1]
 local st=rag and A.Driven()[rag]
 check(#w.created==1 and st and st.npc==npc and st.char==c and A.Waiting(npc),'a body stands in')
 check(rag.inherited==npc and rag.DoNotDuplicate==true and rag.spawned,'the character\'s look goes to the body')
 local spawn=w.last('Spawn')
 near(spawn[3][4*6+3],30+38-4) near(spawn[3][4*6+5],4) near(spawn[3][1]-spawn[4][1],100*.015,1e-6,'in its pose, moving as the NPC moved')
 check(npc.solid==false and npc.move==MOVETYPE_NONE and npc.conditions[1]==67 and npc.nw.MMDHLActiveTaken==true,'the NPC waits')
 check(npc.nodraw==false,'hidden a moment later, once the client has the body')
 for i=0,17 do check(rag.bodies[i].motion==false and rag.bodies[i].collide==false,'the body is placed') end
 -- It had no shapes yet (hit before the first choice of who carries them): they are made for the body, owned by the
 -- NPC, which keeps them when it is itself again.
 check(st.set and c.set==st.set and st.set.owner==npc and st.set.want=='plain' and #w.parts==18,'shapes for the body')
 -- The hit's reaction comes once the game says how much health is left: 35 of 40.
 local shot=w.last('Shot')
 near(shot[9],100+100*(.875-.35)/.65,1e-3) check(shot[11]=='*','a light hit')
 check(w.called('Shot')==1 and npc.health==35,'one reaction, the NPC\'s own health')
 local taken for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveTaken' then taken=x end end
 check(taken and taken[2]==npc and taken[3]==rag,'add-ons are told')
 -- The damage that took it is marked: a waiting NPC leaves no body of its own.
 local d=w.damage(1)
 w.hooks.EntityTakeDamage['MMDHL.Active'](npc,d)
 check(bit.band(d.kind,DMG_REMOVENORAGDOLL)~=0,'no second body')
 st.pending=nil
 w.advance(.2) check(npc.nodraw==true and npc.shadow==false,'hidden')
 -- The NPC is kept under the body's middle.
 tick()
 near(npc.pos.x,5) near(npc.pos.z,100+w.steps-38)
 -- A hit on the body is the NPC's: its health, the game's scaling by where it hit (the nearest body: a foot here).
 rag:TakeDamageInfo(w.damage(10))
 check(npc.health==25 and w.called('Shot')==2,'the body\'s hit is the NPC\'s')
 local scaled for _,x in ipairs(w.ran) do if x[1]=='ScaleNPCDamage' then scaled=x end end
 check(scaled and scaled[2]==npc and scaled[3]==HITGROUP_RIGHTLEG,'the game scales it by where it hit')
 -- An NPC that takes no damage (a script's) is not reacted for.
 npc.immune=true rag:TakeDamageInfo(w.damage(10)) npc.immune=nil
 check(w.called('Shot')==2,'no reaction to a hit that did nothing')
 -- Steady on its feet: the NPC is stood where the body stands, and the body's picture goes over to the pose the
 -- NPC's animation has there (whose hips are 3 off its middle here: the NPC is moved so that they are the body's).
 npc.boneOffset=Vector(3,0,0)
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.ground=50
 -- (The game's server keeps an entity's bones for a tenth of a second, where it was when they were made, wherever it
 -- is put since. From here on the made-up game does too, and something has just asked for the NPC's, as its own
 -- thinking does ten times a second.)
 w.keptBones=true
 w.advance(2) npc:GetBoneMatrix(0)
 local waited=Vector(npc.pos)
 tick()
 -- It has waited where it is for long: its pose is read there, it is stood where it will stand, and its picture is
 -- on its way to the pose it has there.
 check(st.phase=='return' and A.Waiting(npc) and rag.nw.MMDHLActiveDriven==true,'its picture on the way back: '..tostring(st.phase))
 check(rag.owner==npc,'(its body is its own to the game\'s traces: its feet do not step onto it)')
 -- (The made-up engine has the body's feet at 19 and 22, 6 aside: the NPC's animation has both at its place and 3
 -- ahead, the way it faces.)
 local facing=math.rad(npc.ang.y)
 near(npc.pos.x,(19+22)/2-3*math.cos(facing),1e-6,'the feet of its animation where the body\'s are') near(npc.pos.y,6-3*math.sin(facing),1e-6,'aside too')
 near(npc.pos.z,50+M.STAND_OVER,1e-6,'on the ground, as its own box rests there')
 check(npc.pos:DistToSqr(waited)>100,'moved there from where it waited')
 -- The pose is read once, where it waited, and placed from that: its bones, asked for again after the move, are
 -- still those of where it waited (the first run of the package as built: its picture went to a pose 4 units off).
 local stale=npc:GetBoneMatrix(0):GetTranslation()
 near(stale.z,waited.z+38,1e-6,'(the made-up game keeps its bones: still those of where it waited)')
 w.keptBones=nil
 for i=0,17 do
  local m=npc:GetBoneMatrix(i) local p,a=m:GetTranslation(),m:GetAngles() local k=i*6
  near(st.returnTo[k+1],p.x,1e-6,'the pose it has where it will stand, x of '..i) near(st.returnTo[k+2],p.y,1e-6,'y of '..i) near(st.returnTo[k+3],p.z,1e-6,'z of '..i)
  near(st.returnTo[k+5],a.y,1e-6,'turned as it will face, '..i)
 end
 w.keptBones=true
 check(npc.nodraw==true and npc.solid==false,'still waiting')
 -- For as long as the two poses are apart (ADR 0307): far here, so the most the setting allows.
 near(st.returnFor,.35*M.BLEND_MOST*M.BLEND_LATE,1e-6,'as long as the poses are apart, and its limbs one after another')
 local from=rag.bodies[0].pos.z
 w.advance(st.returnFor/2) tick()
 local z=rag.bodies[0].pos.z
 check(z<from-1 and z>50+M.STAND_OVER+38+1,'the picture between the engine\'s pose and the animation\'s: '..z)
 -- Each body on its parent's joint, whatever it is on its way with: nothing of the picture comes apart.
 do
  local joints=A.Moves.Joints(st.bind,st.rig)
  for i=1,17 do
   local b,p,j=rag.bodies[i],rag.bodies[A.Moves.PARENT[i]],joints[i]
   local pa=p.ang local qx,qy,qz,qw=M.AngleQuat(pa.p,pa.y,pa.r)
   local x,y,z=M.QRot(qx,qy,qz,qw,j.ax,j.ay,j.az)
   near(b.pos.x,p.pos.x+x,1e-4,'x of '..i) near(b.pos.y,p.pos.y+y,1e-4,'y of '..i) near(b.pos.z,p.pos.z+z,1e-4,'z of '..i)
  end
 end
 check(type(w.lastOf('Drive',st.id)[5])=='table','its shapes with the picture')
 near(npc.pos.z,50+M.STAND_OVER,1e-6,'the NPC stays where it will stand')
 -- Hit on its way back: the engine has it again, from where its picture is.
 local renews=w.called('Renew')
 rag:TakeDamageInfo(w.damage(1))
 check(st.phase=='react' and w.called('Renew')==renews+1 and w.last('Renew')[2]==st.id,'the engine again: '..tostring(st.phase))
 near(w.last('Renew')[3][3],z,1e-6,'from where its picture was')
 -- Steady again. Its NPC has just been moved after its body (the hit took the body on): it does not have the pose
 -- of where it is yet (the server's kept bones, a planted foot the server lets go of slowly), so it is held still,
 -- and its way back begins when it has stood for M.NPC_SETTLED seconds.
 w.advance(2) tick()
 check(st.phase=='react' and st.holdNPC==w.now and st.npcAt==w.now,'moved a moment ago: held still, not yet on its way: '..tostring(st.phase))
 local held,ticks=Vector(npc.pos),0
 while st.phase=='react' and ticks<80 do
  check(npc.pos:DistToSqr(held)==0,'not moved while it is waited for')
  w.advance(.015) tick() ticks=ticks+1
 end
 local least=math.floor(A.NPC_SETTLED/.015)
 check(st.phase=='return' and ticks>=least and ticks<=least+2,'on its way back again when it has stood long enough: '..ticks..' ticks')
 near(npc.pos.z,50+M.STAND_OVER,1e-6,'seated again')
 -- This time to the end: the NPC is itself again, the body goes a moment later.
 w.advance(st.returnFor+.01) tick()
 check(A.Waiting(npc)==false and next(A.Driven())==nil,'handed back')
 check(npc.solid==true and npc.move==MOVETYPE_STEP and npc.nodraw==false and npc.conditions[2]==68 and npc.nw.MMDHLActiveTaken==false,'the NPC is itself again')
 check(npc.nw.MMDHLFormerActor==rag,'its drawn model comes back from the body')
 check(rag.nw.MMDHLFormerActor==NULL and rag.nodraw==true and rag.shadow==false,'and the body no longer asks for it back')
 near(npc.pos.z,50+M.STAND_OVER,1e-6,'where its picture went')
 check(rag.valid and rag.solid==false,'the body is not solid at once') w.advance(.8) check(rag.valid and rag.bodies[0].motion==false,'it waits, hidden and still, until every player has the NPC')
 w.advance(.3) check(not rag.valid,'and is gone a second later')
 local returned for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveReturned' then returned=x end end
 check(returned and returned[2]==npc and returned[3]=='steady','add-ons are told')
 check(c.set and c.set.want=='shadow' and not c.set.parked and npc.phys.collide==false and c.set.bodies[0].ent.valid,'its shapes follow its animation again')
 w.ground=nil npc.boneOffset=nil w.keptBones=nil
 -- With no time for it (the setting at 0) it is quick, but never at once.
 w.set('mmdhl_active_ragdoll_blend',0)
 npc:TakeDamageInfo(w.damage(1))
 local again=A.Driven()[w.created[2]]
 w.states[again.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(2) w.steady(again)
 check(A.Waiting(npc)==true and again.phase=='return' and again.returnFor>0 and again.returnFor<.6,'not at once: '..tostring(again.returnFor))
 w.advance(again.returnFor+.01) tick() check(A.Waiting(npc)==false and npc.solid==true,'and then itself again')
 near(npc.pos.z,M.STAND_OVER,1e-6,'on the ground under the body')
 w.set('mmdhl_active_ragdoll_blend',.35)
 w.advance(.4)
 -- Killed in one hit: the body is its corpse, the NPC leaves none of its own and goes; its shapes go on with the body.
 local shots=w.called('Shot')
 local shapes=c.set
 npc:TakeDamageInfo(w.damage(500))
 local corpse=w.created[3]
 local dead=A.Driven()[corpse]
 check(#w.created==3 and dead and dead.kind=='corpse' and A.Waiting(npc)==false and A.Characters()[npc]==nil,'the body is the corpse')
 check(w.last('Shot')[9]==0 and w.last('Dead')[3]==true and w.called('Shot')==shots+1,'the killing shot is reacted to once')
 local told for _,x in ipairs(w.ran) do if x[1]=='CreateEntityRagdoll' and x[3]==corpse then told=x end end
 check(told and told[2]==npc,'the game\'s word for add-ons: this NPC left this body')
 check(corpse.group==COLLISION_GROUP_DEBRIS and corpse.nw.MMDHLActiveKind=='corpse','a corpse')
 check(dead.set==shapes and c.set==nil and dead.set.owner==corpse and next(npc.owned)==nil,'its shapes are the body\'s now')
 check(npc.valid,'the dead NPC is still there for the game\'s own death code') w.advance(.2) check(not npc.valid,'and goes a moment later')
 check(A.Bodies.Whole(dead.set),'the shapes outlive it')
 -- At rest: Source's ragdoll again, its shapes gone, and itself gone after the time corpses stay.
 tick()
 check(corpse.nw.MMDHLActiveDriven==true,'driven while it has not lain slow for long')
 w.advance(A.QUIET_TIME+.05) tick()
 check(corpse.nw.MMDHLActiveDriven==false and corpse.valid and not dead.set and not w.parts[1].valid,'let go')
 do
  corpse.heldByPlayer=true w.advance(31) check(corpse.valid,'held through the first deadline')
  corpse.heldByPlayer=false
  local editor=w.player({weapon=w.entity('gmod_tool')})
  function editor:GetInfo() return 'faceposer' end
  function editor:GetTool() return {FacePoserEntity=function() return corpse end} end
  corpse.MMDHLBeforeFace={values={}} w.advance(31) check(corpse.valid,'editing a live snapshot at the next deadline')
  editor.weapon=nil w.players[#w.players]=nil
  w.advance(31) check(not corpse.valid,'a stale selection does not keep an unused body forever')
 end
 -- An add-on that needs the NPC itself (a dance about to start) has it put back at once, without its shapes.
 local waiting=w.char({asset='asset',health=40,full=40})
 check(A.HandBack(waiting,'dance')==false,'not waiting')
 waiting:TakeDamageInfo(w.damage(5))
 check(#w.created==4 and A.Waiting(waiting),'taken')
 check(A.HandBack(waiting,'dance')==true and A.Waiting(waiting)==false and waiting.solid==true and waiting.nw.MMDHLActiveTaken==false,'put back')
 check(A.Characters()[waiting].set==nil and waiting.phys.collide==true,'without its shapes, its box in the physics again')
 for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveReturned' and x[2]==waiting then returned=x end end
 check(returned[3]=='dance','with the reason')
 w.advance(1.1) check(not w.created[4].valid,'its body gone')
 waiting:Remove()
 -- What is left alone: a dancer, a hit under the least damage, the killing hit only.
 local dancer=w.char({asset='asset',health=40})
 dancer.nw.MMDVMDNPCDancing=true dancer:TakeDamageInfo(w.damage(5))
 check(#w.created==4,'a dancer keeps dancing')
 -- The Animation Player's own table says so a tick before its networked flag does.
 local starting=w.char({asset='asset',health=40})
 MMDVMDNPC={Playbacks={[starting]={}}} starting:TakeDamageInfo(w.damage(5)) MMDVMDNPC=nil
 check(#w.created==4,'a dance that starts this tick')
 local other=w.char({asset='asset',health=50},'npc_combine_s')
 w.set('mmdhl_active_ragdoll_min_damage',10) other:TakeDamageInfo(w.damage(5)) check(#w.created==4,'too light a hit')
 w.set('mmdhl_active_ragdoll_min_damage',0) w.set('mmdhl_active_ragdoll_npcs',1)
 other:TakeDamageInfo(w.damage(5)) check(#w.created==4,'not the killing hit')
 w.set('mmdhl_active_ragdoll_npcs',0) other.health=3 other:TakeDamageInfo(w.damage(5)) check(#w.created==4,'never')
 w.set('mmdhl_active_ragdoll_npcs',2)
 local zombie=w.char({asset='asset',health=50},'npc_zombie') zombie:TakeDamageInfo(w.damage(5))
 check(#w.created==4 and A.Characters()[zombie]==nil,'only citizens and Combine soldiers')
 local plain=w.char({health=40}) plain:TakeDamageInfo(w.damage(5)) check(#w.created==4 and A.Characters()[plain]==nil,'only Model Hotloader characters')
 -- An add-on may refuse.
 hook.Add('MMDHLActiveCanTake','test',function() return false end)
 local refused=w.char({asset='asset',health=40}) refused:TakeDamageInfo(w.damage(5)) check(#w.created==4,'refused by an add-on')
 check(A.TakeNPC(refused)==false,'nor taken without a hit')
 hook.Remove('MMDHLActiveCanTake','test')
 check(A.TakeNPC(refused)==true and A.Waiting(refused) and #w.created==5,'taken without a hit, for add-ons')
 -- An NPC removed while it waits takes its body with it; the switch off puts a waiting NPC back.
 local gone=w.char({asset='asset',health=40}) gone:TakeDamageInfo(w.damage(5))
 local body=w.created[6] gone:Remove()
 check(not body.valid and A.Driven()[body]==nil and A.Characters()[gone]==nil,'the body goes with its NPC')
 local last=w.char({asset='asset',health=40}) last:TakeDamageInfo(w.damage(5))
 w.set('mmdhl_active_ragdoll',0)
 w.home(last)
 check(last.solid==true and last.nodraw==false and last.conditions[#last.conditions]==68 and next(A.Driven())==nil and next(A.Characters())==nil,'put back when switched off')
 check(last.phys.collide==true and refused.phys.collide==true,'their boxes in the physics again')
 for _,e in ipairs(w.parts) do check(not e.valid,'no shape is left') end
 check(w.errors==nil,w.errors)
end

function scenarios.npc_shapes()
 -- A living character that plays its own animation: who carries shapes, what touches them, who runs into it.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local tick=w.tick
 local ply=w.player({pos=Vector(300,20,30)})
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 local c=A.Characters()[npc]
 -- The nearest few to a player carry them: shadows on its bones, its box out of the physics (it still answers
 -- traces, blocks players and moves the NPC).
 tick()
 check(c.set and c.set.want=='shadow' and c.set.owner==npc and #w.parts==18,'shapes')
 check(npc.phys.collide==false and c.hull==true and c.weight==40,'its box no longer collides')
 for _=1,5 do tick() end
 check(c.set.ready and c.set.bodies[3].phys.shadow==true and c.set.bodies[3].phys.shadowed>=1,'shadows that follow its bones')
 near(c.set.bodies[3].phys.shadowTo.z,30+38-3)
 check(w.called('Spawn')==0 and w.called('Feel')==0 and w.called('Step')==0,'the engine moves nothing yet, and is not asked to')
 -- No player near: its box again.
 ply.pos=Vector(5000,0,0) w.advance(.6) tick()
 check(c.set==nil and npc.phys.collide==true,'out of range: its box again')
 for k=1,18 do check(not w.parts[k].valid,'the shapes are gone') end
 ply.pos=Vector(300,20,30) w.advance(.6) tick() for _=1,5 do tick() end
 check(c.set and c.set.ready and #w.parts==36,'in range again')
 -- None at all when the setting says so; and a character with no bone for a body is left its box for good.
 w.set('mmdhl_active_ragdoll_shapes',0) w.advance(.6) tick()
 check(c.set==nil and npc.phys.collide==true,'none')
 w.set('mmdhl_active_ragdoll_shapes',8)
 w.noBone='ValveBiped.Bip01_L_Hand'
 local odd=w.char({asset='asset',health=40,pos=Vector(300,300,30)})
 w.advance(.6) tick()
 w.noBone=nil
 check(A.Characters()[odd].set==nil and A.Characters()[odd].noShapes==true and odd.phys.collide==true and c.set~=nil,'a character short of a bone keeps its box')
 odd:Remove()
 for _=1,5 do tick() end
 -- What a prop loses to its shapes adds up and fades: a tap is nothing.
 local prop=w.prop(30)
 local function touch(shape,was,now,speed) c.set.bodies[shape].ent:PhysicsCollide({HitEntity=prop,HitObject=prop.phys,TheirOldVelocity=Vector(was,0,0),TheirNewVelocity=Vector(now,0,0),Speed=speed or 0,HitPos=Vector(11,22,33)}) end
 touch(2,40,30) tick()
 near(c.felt,30*10*.0254,1e-6) check(#w.created==0,'a tap is nothing')
 w.advance(M.TOUCH_FADE) touch(2,40,30) tick()
 near(c.felt,30*10*.0254*1.5,1e-6,'faded by half, and added to') check(#w.created==0,'two taps are nothing')
 -- A crate that stood where the character walked lost nothing: no reaction, however fast its limb sent it off.
 touch(12,0,200,200) tick()
 near(c.felt,30*10*.0254*1.5,1e-6) check(#w.created==0 and npc.health==40,'walking into a crate is its animation\'s affair')
 -- Hard enough: the engine takes it, with what the props lost for a push, where it was last touched.
 touch(2,100,60,90) tick()
 local rag=w.created[1]
 local st=rag and A.Driven()[rag]
 check(st and st.npc==npc and A.Waiting(npc) and st.phase=='react' and npc.health==40,'touched hard enough: a body stands in, unhurt')
 local push=w.last('Push')
 check(push[2]==st.id and push[3]==11 and push[5]==33,'pushed where it was touched') near(push[6],(10+10+40)*30*.0254,1e-6,'with what the props lost')
 check(st.set==c.set and c.set.want=='plain' and c.felt==0 and c.push==nil,'its shapes go on with the body')
 check(w.called('Shot')==0 and w.called('Push')==1,'a touch is no hit')
 -- A thing that hits its shapes hard hurts it, once per meeting by its hardest touch, whichever of its two faces
 -- takes the damage: the body here, whose hits are the NPC's.
 prop.thrower=ply
 for _=1,5 do tick() end
 touch(7,300,290,200) touch(2,290,150,290) touch(0,150,100,120)
 tick()
 local first,second=M.ImpactDamage(200,30,40,1),M.ImpactDamage(290,30,40,1)
 near(npc.health,40-second,1e-6,'hurt by the hardest touch, once')
 check(#w.dealt==2 and bit.band(w.dealt[1].kind,DMG_CRUSH)~=0 and w.dealt[1].attacker==ply and w.dealt[1].inflictor==prop,'as a crushing hit by who threw it')
 near(w.dealt[1].amount,first,1e-6) near(w.dealt[2].amount,second-first,1e-6,'the rest of the harder touch')
 near(w.dealt[1].force.x,300*30,1e-6,'with the thing\'s own momentum')
 check(w.called('Push')==1,'the engine has the push from its shapes already')
 local health=npc.health
 w.advance(.2) touch(2,290,150,290) tick() check(npc.health==health,'the same meeting')
 w.advance(A.IMPACT_AGAIN+.01) touch(2,290,150,290) tick() near(npc.health,health-second,1e-6,'a new meeting')
 -- The speed is the thing's own: a body thrown against a crate that stands is not hurt here; nor by a player or
 -- another character's shapes; nor at all with the setting at 0.
 health=npc.health
 w.advance(1) touch(2,0,100,400) tick() check(npc.health==health,'a thing that stood')
 local me=c.set.bodies[2].ent
 me:PhysicsCollide({HitEntity=ply,HitObject=prop.phys,TheirOldVelocity=Vector(400,0,0),TheirNewVelocity=Vector(0,0,0),Speed=400,HitPos=Vector()}) tick()
 check(npc.health==health,'a player is no thing')
 w.set('mmdhl_active_ragdoll_impact',0) w.advance(1) touch(2,300,100,300) tick() check(npc.health==health,'not at all')
 w.set('mmdhl_active_ragdoll_impact',100)
 A.HandBack(npc,'test') w.advance(.4)
 -- A character that plays its own animation is hurt the same way, and handed to the engine by the hit: no second
 -- push for the damage (its shapes had it).
 local n2=w.char({asset='asset',health=40,full=40,pos=Vector(300,300,30)})
 w.advance(.6) tick() for _=1,5 do tick() end
 local c2=A.Characters()[n2]
 local pushes=w.called('Push')
 c2.set.bodies[2].ent:PhysicsCollide({HitEntity=prop,HitObject=prop.phys,TheirOldVelocity=Vector(300,0,0),TheirNewVelocity=Vector(100,0,0),Speed=300,HitPos=Vector(1,1,1)})
 tick()
 near(n2.health,40-M.ImpactDamage(300,30,40,1),1e-6,'hurt') check(A.Waiting(n2) and w.called('Push')==pushes+1,'taken by the hit, pushed once, by what the prop lost')
 near(w.last('Push')[6],200*30*.0254,1e-6)
 -- With touches off (the setting at 0) nothing a prop pushes into it starts a reaction; a hit still does.
 w.set('mmdhl_active_ragdoll_touch',0) w.set('mmdhl_active_ragdoll_impact',0)
 local n3=w.char({asset='asset',health=40,full=40,pos=Vector(300,-300,30)})
 w.advance(.6) tick() for _=1,5 do tick() end
 local c3=A.Characters()[n3]
 c3.set.bodies[2].ent:PhysicsCollide({HitEntity=prop,HitObject=prop.phys,TheirOldVelocity=Vector(300,0,0),TheirNewVelocity=Vector(0,0,0),Speed=300,HitPos=Vector()})
 tick() check(not A.Waiting(n3) and c3.felt==0,'touches off')
 w.set('mmdhl_active_ragdoll_touch',15) w.set('mmdhl_active_ragdoll_impact',100)
 -- A player who runs into it shoves it: by the speed of the tick before (in the tick they meet, its box has stopped
 -- the player already).
 local made=#w.created
 ply.pos=Vector(200,-300,30) ply.velocity=Vector(400,0,0) tick()
 check(#w.created==made,'not there yet')
 ply.pos=Vector(300-31,-300,30) ply.velocity=Vector(0,0,0) tick()
 local shoved=A.Driven()[w.created[made+1]]
 check(shoved and shoved.npc==n3 and shoved.hitAt==w.now,'shoved')
 push=w.last('Push')
 near(push[6],M.RunPush(400,250,1),1e-6,'by the speed of the run') check(push[7]==0 and push[8]==0,'the way the player ran')
 near(push[5],30+38-2,1e-6,'at its chest')
 -- Walking into it does not; nor does a player who flies, or is dead; nor at all with the setting at 0.
 local function runs(setup)
  local n=w.char({asset='asset',health=40,pos=Vector(900,900,30)})
  ply.pos=Vector(900-31,900,30) ply.velocity=Vector(0,0,0) ply.MMDHLActiveVelocity=Vector(400,0,0)
  setup() tick()
  local was=A.Waiting(n) n:Remove() return was
 end
 check(runs(function() end)==true,'a run does')
 check(runs(function() ply.MMDHLActiveVelocity=Vector(200,0,0) end)==false,'a walk does not')
 check(runs(function() ply.move=MOVETYPE_NOCLIP end)==false,'nor a player who flies') ply.move=MOVETYPE_WALK
 check(runs(function() ply.alive=false end)==false,'nor a dead one') ply.alive=true
 check(runs(function() w.set('mmdhl_active_ragdoll_shove',0) end)==false,'nor at all') w.set('mmdhl_active_ragdoll_shove',250)
 check(runs(function() ply.MMDHLActiveVelocity=Vector(-400,0,0) end)==false,'nor one who runs away from it')
 check(w.errors==nil,w.errors)
end

function scenarios.npc_down()
 -- A living character that goes down lies as the game's own ragdoll, gets up by the engine's motion and goes back to
 -- its animation; one that cannot get up is stood where it lies.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 w.getUp={3.3,0}
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1] local st=A.Driven()[rag]
 w.states[st.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st.phase=='down' and st.id==nil and A.Waiting(npc) and st.set.parked==true,'down: '..tostring(st.phase))
 -- The NPC stays under its body's middle, hidden and frozen.
 rag.bodies[0].pos=Vector(70,80,9)
 tick()
 near(npc.pos.x,70) near(npc.pos.z,9-38) check(npc.solid==false and npc.move==MOVETYPE_NONE,'the NPC waits by its body')
 -- A shot on the lying body is still the NPC's; the engine is not asked, and the body lies on a while longer.
 local shots=w.called('Shot')
 rag:TakeDamageInfo(w.damage(5))
 check(npc.health==30 and w.called('Shot')==shots and st.quietAt==nil,'hurt as it lies')
 -- The map's bumps are no hits.
 rag:TakeDamageInfo(w.damage(30,M.DMG.CRUSH)) check(npc.health==30,'the floor does not hurt')
 -- It gets up: the engine takes the body again, the motion plays, a fresh agent balances, and it goes back.
 near(st.getup,2*(1+5/40),1e-6,'its wait, by what it had left when it went down')
 tick() w.advance(st.getup+.01) tick()
 check(st.phase=='rise' and st.clip==true and st.id and st.set.parked==false,'getting up: '..tostring(st.phase))
 w.states[st.id]={[S.rising]=1} tick()
 near(npc.pos.z,100+w.steps-38,1e-6,'the NPC under the body again')
 w.states[st.id]={[S.rising]=2} w.advance(3.3) tick()
 check(st.phase=='react' and w.called('Renew')==1,'on its feet')
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(2) tick() w.steady(st) check(st.phase=='return','its picture on the way back')
 w.advance(st.returnFor+.01) tick()
 check(A.Waiting(npc)==false and npc.solid==true and npc.health==30,'itself again')
 w.advance(.4)
 -- No place among the driven bodies when it is due to get up: it lies on and tries again a second later.
 w.set('mmdhl_active_ragdoll_max',1)
 npc:TakeDamageInfo(w.damage(1))
 local rag2=w.created[2] local st2=A.Driven()[rag2]
 w.states[st2.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st2.phase=='down','down again')
 local dummy=w.ragdoll({pos=Vector(900,0,0)}) check(A.Wake(dummy,NULL)==true,'the one place is taken')
 tick() w.advance(st2.getup+.01) tick()
 check(st2.phase=='down' and st2.id==nil,'no place: it lies on')
 A.Release(dummy,'test')
 w.advance(.5) tick() check(st2.phase=='down','not at once') w.advance(.6) tick()
 check(st2.phase=='rise','and gets up when there is one: '..tostring(st2.phase))
 -- A get-up that does not come to its end: it lies on and tries again, each time a little later. (It was stood where its body
 -- lay, from one tick to the next.)
 local last=0
 for try=1,5 do
  w.states[st2.id]={} tick()
  check(A.Waiting(npc)==true and st2.phase=='down' and npc.nodraw==true and w.called('GetUpStop')==try,'it lies on, try '..try)
  check(try>M.RISE_TRIES or st2.getup>last,'and waits longer') last=st2.getup check(last<30,'but not for ever')
  tick() w.advance(st2.getup+.01) tick() check(st2.phase=='rise','and tries again: '..tostring(st2.phase))
 end
 A.HandBack(npc,'test') w.advance(1.1)
 w.set('mmdhl_active_ragdoll_max',6)
 -- Killed as it lay: the body is its corpse as it is, and goes after the time corpses stay.
 npc:TakeDamageInfo(w.damage(1))
 local rag3=w.created[3] local st3=A.Driven()[rag3]
 w.states[st3.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st3.phase=='down','down a third time')
 local dead=w.called('Dead')
 rag3:TakeDamageInfo(w.damage(500))
 check(npc.dead and A.Waiting(npc)==false and A.Driven()[rag3]==nil and w.called('Dead')==dead,'its NPC died as it lay: no engine')
 check(rag3.valid and rag3.group==COLLISION_GROUP_DEBRIS and rag3.nw.MMDHLActiveDriven==false and rag3.bodies[0].motion==true,'the game\'s ragdoll is its corpse')
 w.advance(.2) check(not npc.valid,'the NPC goes') w.advance(31) check(not rag3.valid,'and the corpse, later')
 -- A lying body removed (a tool, an undo): its NPC, which waited under it, below the floor, stands on the ground.
 local n4=w.char({asset='asset',health=40,full=40,pos=Vector(400,0,0)})
 n4:TakeDamageInfo(w.damage(5))
 local rag4=w.created[4] local st4=A.Driven()[rag4]
 w.states[st4.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st4.phase=='down','down a fourth time')
 rag4.bodies[0].pos=Vector(400,0,6) tick()
 near(n4.pos.z,6-38) check(n4.solid==false,'waiting below the floor')
 rag4:Remove()
 check(not A.Waiting(n4) and A.Driven()[rag4]==nil and n4.solid==true and n4.nodraw==false,'its body removed where nobody sees it: itself again')
 near(n4.pos.z,M.STAND_OVER,1e-6,'on the ground')
 check(w.errors==nil,w.errors)
end

function scenarios.physgun()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 local pickup,command,reload=w.hooks.PhysgunPickup['MMDHL.Active'],w.hooks.StartCommand['MMDHL.Active'],w.hooks.OnPhysgunReload['MMDHL.Active']
 local gun=w.entity('weapon_physgun')
 local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(200,0,0)})
 check(pickup(ply,w.prop(10))==nil,'a prop is the gun\'s own affair')
 -- The gun on a living character: not held as a thing; the engine takes it and pulls the part the beam hit toward
 -- the beam's end, for as long as the player fires.
 ply.trace={Entity=npc,HitPos=Vector(195,0,45)}
 check(pickup(ply,npc)==false,'the gun does not hold it')
 local rag=w.created[1] local st=A.Driven()[rag]
 check(st and st.npc==npc and st.drag and st.drag.ply==ply and st.held==true and ply.nw.MMDHLActivePulling==true,'pulled')
 local drag=w.last('Drag')
 check(drag[2]==st.id and drag[3]==195 and drag[5]==45 and drag[6]==nil and drag[7]==195 and drag[9]==45 and drag[10]==A.PULL and drag[11]==A.PULL_MOST,'by the part nearest where the beam hit')
 near(st.drag.reach,math.sqrt(195^2+15^2),1e-6,'the beam\'s length')
 check(pickup(ply,npc)==false and pickup(ply,rag)==false and w.called('Drag')==1,'asked again every frame: once is once')
 check(pickup(ply,st.set.bodies[0].ent)==false,'never a shape')
 local reach=st.drag.reach
 ply.pos=Vector(0,20,0) tick()
 drag=w.last('Drag')
 near(drag[3],reach) near(drag[4],20,1e-6,'the spring tracks a translated beam before a turn') near(drag[5],60) check(drag[6]==nil and drag[7]==nil,'the same part')
 check(st.hitAt==w.now,'pulled at is not steady')
 -- Held: never handed back, however steady.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(3) tick() check(st.phase=='react' and A.Waiting(npc),'not handed back while it is pulled')
 -- The wheel is the beam's length.
 command(ply,{GetMouseWheel=function() return 2 end})
 near(st.drag.reach,reach+2*10*A.PULL_WHEEL,1e-6,'the wheel')
 command(ply,{GetMouseWheel=function() return -1000 end}) check(st.drag.reach==30,'no shorter than this')
 command(w.player({}),{GetMouseWheel=function() return 5 end}) check(st.drag.reach==30,'another player\'s wheel is their own')
 -- The gun's other button ties the part where it is: the pull stays without the player, until the gun is reloaded at it.
 ply.keys[IN_ATTACK2]=true tick()
 check(st.drag==nil and st.tie and st.held==true and ply.nw.MMDHLActivePulling==false and w.called('Undrag')==1 and st.host and st.frozen~=nil,'frozen at a physical pivot')
 local drags=w.called('Drag')
 ply.keys[IN_ATTACK]=false ply.keys[IN_ATTACK2]=false
 w.advance(3) tick() check(w.called('Drag')==drags and st.phase=='react' and st.hitAt==w.now,'it stays tied, and is not handed back')
 ply.trace={Entity=rag,HitPos=Vector()}
 reload(gun,ply)
 check(st.tie==nil and st.held==nil and w.called('Undrag')==1,'untied')
 -- Let go of the trigger: the pull ends.
 ply.keys[IN_ATTACK]=true
 check(pickup(ply,rag)==false and st.drag and w.called('Drag')==drags+1,'pulled again')
 ply.keys[IN_ATTACK]=false tick()
 check(st.drag==nil and st.held==nil and w.called('Undrag')==2 and ply.nw.MMDHLActivePulling==false,'let go')
 -- So does another weapon in the player's hands, and a player's death.
 ply.keys[IN_ATTACK]=true pickup(ply,rag) ply.weapon=w.entity('weapon_crowbar') tick()
 check(st.drag==nil and w.called('Undrag')==3,'another weapon') ply.weapon=gun
 pickup(ply,rag) ply.alive=false tick() check(st.drag==nil and w.called('Undrag')==4,'a dead player') ply.alive=true
 -- Pulled on its way back to its animation: the engine has it again.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 ply.keys[IN_ATTACK]=false
 w.advance(3) tick() w.steady(st) check(st.phase=='return','on its way back')
 w.advance(.1) tick()
 ply.keys[IN_ATTACK]=true
 local renews=w.called('Renew')
 check(pickup(ply,rag)==false and st.phase=='react' and st.drag and w.called('Renew')==renews+1,'pulled back out of it')
 -- A body that lies as the game's own ragdoll is the gun's as any ragdoll is.
 ply.keys[IN_ATTACK]=false tick()
 w.states[st.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st.phase=='down','down')
 check(pickup(ply,rag)==nil,'the gun holds a lying body itself')
 -- Pulled while it gets up by the motion: the motion ends.
 w.getUp={3,1}
 tick() w.advance(2.01) tick() check(st.phase=='rise' and st.clip,'getting up')
 ply.keys[IN_ATTACK]=true
 check(pickup(ply,rag)==false and st.phase=='react' and st.clip==nil and w.called('GetUpStop')==1,'pulled out of its get-up')
 -- The gravity gun's punt is a push; and with the setting at 0 the physics gun is left as the game has it.
 local pushes=w.called('Push')
 ply.aim=Vector(0,0,1)
 w.hooks.GravGunPunt['MMDHL.Active'](ply,rag)
 check(w.called('Push')==pushes+1 and w.last('Push')[8]==90,'punted')
 w.set('mmdhl_active_ragdoll_physgun',0)
 check(pickup(ply,rag)==nil and pickup(ply,st.set.bodies[0].ent)==nil,'left to the game')
 w.set('mmdhl_active_ragdoll_physgun',1)
 -- The engine refuses the pull: nothing is held.
 ply.keys[IN_ATTACK]=false tick()
 w.refuseDrag=true
 ply.keys[IN_ATTACK]=true
 check(pickup(ply,rag)==false and st.drag==nil and st.held==nil,'refused') w.refuseDrag=nil
 -- A character the engine cannot take (no place) is the game's: the gun does what it does to an NPC.
 w.set('mmdhl_active_ragdoll_max',1)
 local n2=w.char({asset='asset',health=40,pos=Vector(500,0,0)})
 ply.trace={Entity=n2,HitPos=Vector(500,0,40)}
 check(pickup(ply,n2)==nil and not A.Waiting(n2),'no place: left to the game')
 -- The switch off ends every pull.
 pickup(ply,rag)
 check(ply.nw.MMDHLActivePulling==true,'pulling')
 w.set('mmdhl_active_ragdoll',0)
 check(ply.nw.MMDHLActivePulling==false and next(A.Driven())==nil,'ended with the switch')
 check(w.errors==nil,w.errors)
end

function scenarios.faults()
 -- The engine refuses an actor: nothing is taken, the NPC keeps its animation, the ragdoll its physics.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local tick=w.tick
 w.refuseSpawn='a made-up refusal'
 local rag=w.ragdoll()
 check(w.M.Wake(rag,NULL)==false and rag.bodies[0].motion==true and rag.bodies[0].collide==true and rag.nw.MMDHLActiveDriven==nil and #w.parts==0,'not taken')
 local npc=w.char({asset='asset',health=40})
 npc:TakeDamageInfo(w.damage(5))
 check(npc.solid==true and npc.move==MOVETYPE_STEP and not w.created[1].valid and next(w.M.Driven())==nil,'the NPC is left as it was')
 w.refuseSpawn=nil
 -- A fault inside the engine while a body is driven: the NPC is handed back, an error is said once.
 npc:TakeDamageInfo(w.damage(5))
 w.state={} w.state[M.S.broken]=1
 tick()
 check(w.M.Waiting(npc),'on a fault it is not there at once: its picture goes over') check(w.home(npc),'and it is itself again')
 check(next(w.M.Driven())==nil and npc.solid==true and npc.conditions[#npc.conditions]==68,'handed back on a fault')
 check(w.errors and w.errors:find('a made%-up fault'),'said: '..tostring(w.errors))
 -- A step that fails does not stop the game's tick.
 w.errors=nil w.state=nil
 check(w.M.Wake(rag,NULL))
 local step=w.N.Step
 w.N.Step=function() return false,'no step' end
 tick()
 check(w.errors and w.errors:find('no step') and w.M.Driven()[rag],'said, and the body kept')
 w.N.Step=step
 -- An error in a body's tick: said, and that body is let go as it is (a waiting NPC is put back); the others go on.
 w.errors=nil
 npc:TakeDamageInfo(w.damage(5))
 check(w.M.Waiting(npc),'taken again')
 w.poseError='a made-up error'
 tick()
 w.poseError=nil
 check(w.errors and w.errors:find('a made%-up error'),'said: '..tostring(w.errors))
 check(rag.bodies[0].motion==true and rag.nw.MMDHLActiveDriven==false and w.M.Driven()[rag]==nil,'the one brought to life is let go')
 local lies for _,x in pairs(w.M.Driven()) do if x.npc==npc then lies=x end end
 check(lies and lies.phase=='down' and lies.id==nil and lies.getup>0 and w.M.Waiting(npc),'the character, off its feet, lies as the game\'s ragdoll and is not stood up') w.M.HandBack(npc,'test')
 -- No shapes (a rig without hulls): the body is driven without them, as in the first round.
 w=game('server',true)
 w.rig.bodies={}
 w.set('mmdhl_active_ragdoll',1)
 local bare=w.ragdoll()
 check(w.M.Wake(bare,NULL)==true and w.M.Driven()[bare].set==nil and #w.parts==0,'driven without shapes')
 w.tick() w.tick()
 check(w.called('Feel')==0 and w.called('Drive')==0 and w.called('Step')==2 and bare.bodies[0].placed==2 and w.errors==nil,'placed all the same: '..tostring(w.errors))
 local n=w.char({asset='asset',health=40})
 w.player({pos=Vector(100,0,0)})
 w.advance(.6) w.tick()
 check(w.M.Characters()[n].noShapes==true and n.phys.collide==true,'and a living character keeps its box')
 n:TakeDamageInfo(w.damage(5))
 check(w.M.Waiting(n) and w.errors==nil,'and is taken by a hit as before')
end

-- The third round (ADR 0307) ----------------------------------------------------------------------------------------
function scenarios.lift_model()
 -- Where a living character stands: the engine's ground raised by the gap its animation leaves under its soles.
 -- (And what the engine's feet settle into its ground, M.LIFT_SINK.)
 near(M.Lift(2.2,2.52),2.2+M.LIFT_SINK) near(M.Lift(nil,2.52),2.52) near(M.Lift(9,2.52),3.52) near(M.Lift(-1,.12),M.LIFT_SINK) near(M.Lift(40,30),M.LIFT_MOST)
 near(M.Lift(0,0),M.LIFT_SINK) near(M.Lift(.9,0),1,1e-9,'never over the sole\'s height and one more')
 check(M.LiftShare(1)==1 and M.LiftShare(nil)==1 and M.LiftShare(.5)==0 and M.LiftShare(.2)==0,'all of it upright, none of it lying') near(M.LiftShare(.65),.5)
 check(M.LiftNext(2.2,2.2)==nil,'it has it') near(M.LiftNext(0,2.2),1) near(M.LiftNext(2,2.2),2.2) near(M.LiftNext(2.2,0),1.2) near(M.LiftNext(.4,0),0)
 check(M.STAND_OVER>0 and M.STAND_OVER<.5,'an NPC\'s box rests a hair over the ground')
 -- The lean that brings the engine's stance to an animation's: none for hips no further ahead of the ankles than the
 -- engine's own, never backward, never so much that it walks.
 check(M.StanceLean(M.STANCE_AHEAD)==0 and M.StanceLean(0)==0 and M.StanceLean(-5)==0 and M.StanceLean(nil)==0,'none')
 near(M.StanceLean(4),(4-M.STANCE_AHEAD)*M.LEAN_GAIN) check(M.StanceLean(40)==M.LEAN_MOST and M.LEAN_MOST<.15,'never so much that it walks')
 -- Samples that began inside something take their neighbours' height, a ring a pass; what lies deeper stays a wall.
 local heights,unknown={},{}
 for k=1,25 do heights[k]=k<=5 and 3 or 99 if k>5 then unknown[k]=true end end
 check(M.FillGround(heights,unknown,5,500,2)==10,'two rows filled, two left walls')
 check(heights[6]==3 and heights[15]==3 and heights[16]==500 and heights[25]==500 and next(unknown)==nil,'filled from the side that is known')
 heights={1,4,7, 2,99,6, 0,3,0} unknown={[5]=true}
 check(M.FillGround(heights,unknown,3,500)==0 and heights[5]==6,'the highest of its four neighbours')
 heights={9,0,9, 0,99,0, 9,0,9} unknown={[5]=true} M.FillGround(heights,unknown,3,500) check(heights[5]==0,'not the corners')
 -- No pass (walls off): every such sample is the wall itself.
 heights={0,99,0,0} unknown={[2]=true}
 check(M.FillGround(heights,unknown,2,500,0)==1 and heights[2]==500,'no pass: the wall')
end

function scenarios.walls_model()
 -- The bands the sweeps take: the lowest begins over what a character steps over, and they leave no gap up to the head.
 local z0,h0=M.RingBand(0,38) local z1,h1=M.RingBand(1,38) local z2,h2=M.RingBand(2,38)
 near(z0-h0,M.TILE_STEP,1e-6,'the lowest band begins over a step') check(z1-h1<=z0+h0 and z2-h2<=z1+h1,'the bands leave no gap') check(z2+h2>38*1.7,'up to the head')
 local low,thin=M.RingBand(0,10) check(low-thin>=M.TILE_STEP and thin>=2,'a small character\'s lowest band is still over a step')
 -- A flat wall at x=50 that faces the body, met by five sweeps of each ring.
 local dirs=M.TILE_DIRS
 local hits={}
 for ring=0,2 do local z=M.RingBand(ring,38) for d=-2,2 do hits[ring*dirs+d%dirs+1]={50,math.tan(d/dirs*math.pi*2)*50,z,-1,0,0} end end
 local out,which={},{}
 local n=M.WallTiles(hits,0,38,out,which)
 check(n==15 and #out==15*16,'a tile a hit')
 near(out[1],50+M.TILE_THICK-M.TILE_SKIN) near(out[2],0) near(out[4],0) near(math.abs(out[5]),180,1e-6,'facing the body') near(out[7],M.TILE_THICK)
 check(out[16]==1 and which[1]==1 and out[10]==0 and out[15]==0,'a thing that stands still')
 near(out[1]-out[7],50-M.TILE_SKIN,1e-6,'its face a skin proud of the wall')
 near(out[8],math.tan(2*math.pi/dirs)*50*.5+1,1e-6,'as wide as half way to each neighbour, and a little')
 near(out[3]-out[9],-M.TILE_FOOT,1e-6,'the lowest reaches down past the ground')
 near(out[10*16+3]+out[10*16+9],z2+h2+M.TILE_TOP,1e-6,'the highest further up')
 near(out[5*16+3]-out[5*16+9],z1-h1,1e-6,'the middle one is its band')
 -- A wall that ends (no hit beside it) is M.TILE_SIDE wide that way; a floor, a ceiling and a slope are no walls.
 local alone={[1]={50,0,25,-1,0,0}}
 check(M.WallTiles(alone,0,38,out,which)==1 and #out==16,'the table is cut to what it holds') near(out[8],M.TILE_SIDE)
 check(M.WallTiles({[1]={50,0,25,0,0,1},[2]={50,0,25,0,0,-1},[3]={50,0,25,-.6,0,.8}},0,38,out)==0 and #out==0,'the ground, a ceiling and a slope are none')
 check(M.WallTiles({},0,38,out)==0 and M.WallTiles({[1]=false,[2]=false},0,38,out)==0,'nothing met')
 -- A leaning wall leans its tile; a neighbour on another plane (a corner) does not widen it.
 M.WallTiles({[1]={50,0,25,-.8,0,.6}},0,38,out) near(out[4],math.deg(math.atan2(-.6,.8)),1e-6,'pitched as the wall leans')
 M.WallTiles({[1]={50,0,25,-1,0,0},[2]={50,20,25,0,-1,0}},0,38,out) near(out[8],M.TILE_SIDE,1e-6,'a corner')
 M.WallTiles({[1]={50,0,25,-1,0,0},[2]={70,20,25,-1,0,0}},0,38,out) near(out[8],M.TILE_SIDE,1e-6,'a wall further back')
 -- Whether a part is about to meet a tile hard.
 M.WallTiles(alone,0,38,out)
 local face=50-M.TILE_SKIN
 check(M.TileMeets(out,0,face-6-3,0,25,150,0,0,6,.015,M.GLASS_GATE)==150,'about to meet it')
 check(M.TileMeets(out,0,face-6-30,0,25,150,0,0,6,.015,M.GLASS_GATE)==nil,'not yet')
 check(M.TileMeets(out,0,face-6-3,0,25,50,0,0,6,.015,M.GLASS_GATE)==nil,'too slow to count')
 check(M.TileMeets(out,0,face-6-3,0,25,-150,0,0,6,.015,M.GLASS_GATE)==nil,'going away')
 check(M.TileMeets(out,0,face-6-3,40,25,150,0,0,6,.015,M.GLASS_GATE)==nil,'past its side')
 check(M.TileMeets(out,0,face-6-3,0,90,150,0,0,6,.015,M.GLASS_GATE)==nil,'over its top')
 check(M.TileMeets(out,0,face+20,0,25,150,0,0,6,.015,M.GLASS_GATE)==nil,'behind its face')
 near(M.TileMeets(out,0,face-6-3,0,25,150,200,0,6,.015,M.GLASS_GATE),150,1e-6,'only the speed toward it counts')
 -- What a part brings with it, and what that is to the glass.
 near(M.GlassMass(2,15,60),15+.7*45) near(M.GlassMass(7,.5,60),.5+.1*59.5) check(M.GlassMass(2,15,10)==15 and M.GlassMass(2,nil,nil)==0,'never less than its own')
 near(M.GlassDamage(46.5,150,1),.5*46.5*150*150/M.GLASS_UNIT) check(M.GlassDamage(46.5,150,0)==0,'never with the setting at 0')
 check(M.GlassDamage(M.GlassMass(2,15,60),150,1)*M.GLASS_UNIT>450000 and M.GlassDamage(M.GlassMass(7,.5,60),150,1)*M.GLASS_UNIT<100000,
  'a chest thrown at a window breaks a pane of the glass add-on\'s usual strength, a hand does not')
end

function scenarios.variety_model()
 local D=M.DMG
 check(M.ShotSet(D.BULLET,10,'Pistol')=='*' and M.ShotSet(D.BULLET,10,'Buckshot')=='SHOTGUN' and M.ShotSet(D.BUCKSHOT,8)=='SHOTGUN','by the weapon')
 check(M.ShotSet(D.BULLET,40,'357')=='POWERFUL_WEAPON' and M.ShotSet(D.BULLET,11,'AR2')=='POWERFUL_WEAPON' and M.ShotSet(D.BULLET,35)=='POWERFUL_WEAPON','a rifle or a hand cannon')
 check(M.ShotSet(D.SNIPER,20)=='SNIPER_RIFLE' and M.ShotSet(D.BULLET,100,'XBowBolt')=='SNIPER_RIFLE' and M.ShotSet(D.BULLET,80)=='SNIPER_RIFLE','a sniper\'s')
 check(M.ShotSet(D.BULLET,10,nil,true)=='WEAK' and M.ShotSet(D.BULLET,10,'Buckshot',true)=='WEAK_SHOTGUN' and M.ShotSet(D.BULLET,40,nil,true)=='WEAK_POWERFUL_WEAPON','a weak character')
 check(M.ShotSet(nil,nil,nil)=='*','nothing known')
 -- The extra reactions of one takeover: the setting's, and each of the others by its own chance.
 check(M.ReactionBits(0,{1,1,1,1,1,1,1,1,1})==0 and M.ReactionBits(0,{0,0,0,0,0,0,0,0,0})==511 and M.ReactionBits(3,{1,1,1,1,1,1,1,1,1})==3,'by chance, on top of the setting')
 check(M.ReactionBits(0,{.5,.5,.5,.5,.5,.5,.5,.5,.5})==1+8+16+256,'each by its own chance: most characters move their arms') check(M.ReactionBits(511,nil)==511 and M.ReactionBits(0,nil)==0,'no rolls, no more')
 check(M.ReactionBits(8,{.5,.5,.5,.5,.5,.5,.5,.5,.5})==1+8+16+256,'one it has already is not added twice')
 near(M.ShockSeconds(0),.6) near(M.ShockSeconds(30),1.8) near(M.ShockSeconds(500),3)
 near(M.GetUpWait(2,1,.5),2) near(M.GetUpWait(2,.5,.5),3) near(M.GetUpWait(2,0,1),5) near(M.GetUpWait(2,1,0),1.5)
 local d,along=M.PassBy(0,0,0,1,0,0,100,30,40) near(d,50) near(along,100) check(M.PassBy(0,0,0,1,0,0,-100,30,0)==nil,'behind the shot')
 -- The staged fall's heading is the world's: 0 is -y, a quarter +x, a half +y, three quarters -x.
 near(M.FallHeading(0,-1),0) near(M.FallHeading(1,0),.25) near(M.FallHeading(0,1),.5) near(M.FallHeading(-1,0),.75) near(M.FallHeading(5,5),.375) check(M.FallHeading(0,0)==nil,'no direction')
 -- A drop beside it: 60 units from where it stands, the way +x.
 local heights={} for iy=0,24 do for ix=0,24 do heights[iy*25+ix+1]=ix>=18 and -200 or 0 end end
 local patch={x0=-120,y0=-120,cell=10,cells=25}
 check(M.LedgeAhead(heights,patch,0,0,0,1,0)==true and M.LedgeAhead(heights,patch,0,0,0,-1,0)==false and M.LedgeAhead(heights,patch,0,0,0,0,1)==false,'only the way it drops')
 check(M.LedgeAhead(heights,patch,-60,0,0,1,0)==false,'too far off') check(M.LedgeAhead(heights,patch,0,0,-150,1,0)==false,'a step down is no drop')
 check(M.LedgeAhead(heights,patch,100,0,-200,1,0)==false,'off the patch')
end

function scenarios.transitions_model()
 local a,b={},{} for k=1,108 do a[k]=0 b[k]=0 end
 local far,turn=M.PoseApart(a,b) check(far==0 and turn<1e-3,'the same pose')
 b[1]=3 b[2]=4 b[6*5+5]=30
 far,turn=M.PoseApart(a,b) near(far,5) near(turn,30,1e-3)
 -- The time follows the poses: the setting for poses a usual step apart, less for nearer ones, more for further.
 near(M.BlendTime(M.BLEND_FAR,0,.35),.35) near(M.BlendTime(0,M.BLEND_TURN,.35),.35) near(M.BlendTime(0,0,.35),.35*M.BLEND_LEAST) near(M.BlendTime(80,170,.35),.35*M.BLEND_MOST)
 near(M.BlendTime(4,30,.3),.3*30/45) check(M.BlendTime(80,0,0)==0,'no time is no time')
 near(M.SettleTime(.7,0,1),.7*M.SETTLE_LEAST) near(M.SettleTime(.7,30,1),.7) near(M.SettleTime(.7,500,0),.7*M.SETTLE_MOST)
 -- M.Decide takes a character's own settle time, where it has one.
 local S=M.S
 local s={} for i=1,35 do s[i]=0 end s[S.balancing]=1 s[S.settled]=1
 local o={settle=.7,least=.8,rise=6,limp=12,quiet=.4,down=.3}
 local st={kind='npc',phase='react',born=0,hitAt=10,upright=1}
 check(M.Decide(st,s,10.6,o)==nil and M.Decide(st,s,10.8,o)=='handback','the usual wait')
 st.settle=1.1
 check(M.Decide(st,s,10.8,o)==nil and M.Decide(st,s,11.2,o)=='handback','its own after a hard hit')
end

function scenarios.weapons_model()
 check(M.WeaponSize('weapon_pistol')=='small' and M.WeaponSize('weapon_smg1')=='small' and M.WeaponSize('weapon_stunstick')=='small','small ones')
 check(M.WeaponSize('weapon_ar2')=='big' and M.WeaponSize('weapon_shotgun')=='big' and M.WeaponSize('weapon_rpg')=='big','big ones')
 check(M.WeaponSize('arc9_x','pistol')=='small' and M.WeaponSize('arc9_x','ar2')=='big' and M.WeaponSize('arc9_x','','')=='small','by how it is held')
 check(M.WeaponSize('x',nil,10)=='small' and M.WeaponSize('x',nil,40)=='big' and M.WeaponSize(nil)=='small','by its length')
 check(M.WeaponFate(1,'big','hit',1)=='drop' and M.WeaponFate(1,'small','hit',1)=='keep' and M.WeaponFate(1,'small','hit',2)=='keep' and M.WeaponFate(1,'small','hit',3)=='drop',
  'a big one at the first hit, a small one at the third')
 check(M.WeaponFate(1,'small','hit',1,true)=='drop','or at a hit in its arm')
 check(M.WeaponFate(1,'small','shock',0)=='drop' and M.WeaponFate(1,'small','down',0)=='drop' and M.WeaponFate(1,'big','gentle',0)=='keep','a shock, a fall; not a touch')
 check(M.WeaponFate(0,'big','hit',9,true)=='keep' and M.WeaponFate(0,'big','down')=='keep' and M.WeaponFate(0,'small','dead')=='drop','always kept, but by the dead')
 check(M.WeaponFate(2,'small','gentle')=='drop' and M.WeaponFate(2,'small','hit',1)=='drop','always dropped')
 check(M.WeaponFate(nil,'small','hit',1)=='keep' and M.WeaponFate(nil,'big','hit',1)=='drop','by its size when nothing is said')
 -- A hit in the arm that holds it: on the line of that arm, not merely nearer its joint than any other.
 local pose={} for i=0,17 do local k=i*6 pose[k+1],pose[k+2],pose[k+3],pose[k+4],pose[k+5],pose[k+6]=0,i*20,50,0,0,0 end
 pose[9*6+1],pose[9*6+2],pose[9*6+3]=0,-8,50 pose[10*6+1],pose[10*6+2],pose[10*6+3]=10,-8,50 pose[11*6+1],pose[11*6+2],pose[11*6+3]=20,-8,50
 check(M.ArmHit(pose,5,-8,52)==true and M.ArmHit(pose,15,-6,50)==true and M.ArmHit(pose,24,-8,50)==true,'the upper arm, the forearm, the hand')
 check(M.ArmHit(pose,15,-8,50+M.ARM_NEAR+.5)==false and M.ArmHit(pose,30,-8,50)==false and M.ArmHit(pose,15,2,50)==false,'not beside it, past the hand, or the chest behind it')
end

function scenarios.hands_model()
 local H=M.HAND
 local code=M.HandCode(H.grip,H.clench)
 check(code>=M.HAND_DRIVEN and M.HandOf(code,1)==H.grip and M.HandOf(code,-1)==H.clench and M.HandOf(0,1)==nil and M.HandOf(nil,-1)==nil,'two states in one number')
 for _,left in pairs(H) do for _,right in pairs(H) do local c=M.HandCode(left,right) check(M.HandOf(c,1)==left and M.HandOf(c,-1)==right,'every pair') end end
 local l,r=M.HandStates({phase='own'}) check(l==H.relaxed and r==H.relaxed,'empty hands')
 l,r=M.HandStates({phase='own',holding=true}) check(l==H.relaxed and r==H.grip,'a grip on what it holds')
 l,r=M.HandStates({phase='own',holding=true,two=true}) check(l==H.grip and r==H.grip,'both hands on a big weapon')
 l,r=M.HandStates({phase='react',hit=9}) check(l==H.relaxed and r==H.relaxed,'staggering')
 l,r=M.HandStates({phase='react',hit=.1}) check(l==H.tense and r==H.tense,'just hit: tense, not spread')
 l,r=M.HandStates({phase='react',hit=M.HAND_TENSE-.1}) check(l==H.tense and r==H.tense,'still staggering from it')
 l,r=M.HandStates({phase='react',hit=.1,holding=true}) check(l==H.tense and r==H.grip,'the hand that holds keeps its grip')
 l,r=M.HandStates({phase='react',hit=9,carried=true}) check(l==H.tense and r==H.tense,'carried by the physics gun')
 l,r=M.HandStates({phase='floor',hit=9}) check(l==H.tense and r==H.tense,'lying hurt')
 l,r=M.HandStates({phase='react',shocked=true,holding=true}) check(l==H.clench and r==H.clench,'a shock')
 l,r=M.HandStates({phase='react',burning=true}) check(l==H.claw and r==H.claw,'burning')
 l,r=M.HandStates({phase='react',catching=true}) check(l==H.splay and r==H.splay,'breaking a fall')
 l,r=M.HandStates({phase='rise'}) check(l==H.splay and r==H.splay,'getting up')
 l,r=M.HandStates({phase='down',holding=true}) check(l==H.limp and r==H.grip,'down, with the weapon it kept')
 l,r=M.HandStates({phase='limp',holding=true}) check(l==H.limp and r==H.limp,'limp')
 l,r=M.HandStates({phase='react',dead=true,holding=true}) check(l==H.limp and r==H.limp,'dead')
 l,r=M.HandStates({phase='return',holding=true,two=true}) check(l==H.grip and r==H.grip,'on its way back: as its own animation has them')
 -- A joint's angle for a state: its angle in a relaxed hand scaled, within its limits, less what the bind pose has.
 near(M.HandTarget(H.grip,1,49,-30,90,5),49*1.25-5) near(M.HandTarget(H.clench,2,38,0,100,0),38*1.85) near(M.HandTarget(H.splay,1,49,-30,90,0),-49*.12) near(M.HandTarget(H.splay,1,49,0,90,0),0)
 near(M.HandTarget(99,1,40,-30,90,0),40,1e-6,'an unknown state is a relaxed hand: the rest itself')
 check(M.HandTarget(H.relaxed,2,38,0,100,0)>0 and M.HandTarget(H.tense,2,38,0,100,0)>M.HandTarget(H.relaxed,2,38,0,100,0)
  and M.HandTarget(H.grip,2,38,0,100,0)>M.HandTarget(H.tense,2,38,0,100,0),'relaxed, tense, a grip: each more curled')
 near(M.HandEase(0,10,10,.1),10*(1-math.exp(-1))) check(M.HandEase(3,3,10,.1)==3,'there already')
 for state=0,6 do check(M.HAND_CURL[state] and #M.HAND_CURL[state]==3 and M.HAND_RATE[state]>0,'state '..state) end
 for _,s in pairs(H) do check(s>=0 and s<8,'a state fits in three bits') end
end

function scenarios.lift()
 -- A living character's soles are a little over the ground in its animation (0.3 here): the engine's ground is
 -- raised by that under it (and by what its feet settle into it), so nothing drops at the takeover; lying, it is on
 -- the ground itself; and it is put back on the ground as its own box rests there.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 -- (The lower foot's bone is 21 over the NPC's place here, and its hull's lowest point 3 under the bone.)
 local lift=.3+M.LIFT_SINK
 w.ground=30+21-3-.3
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1] local st=A.Driven()[rag]
 near(st.lift,lift,1e-6,'the gap under its soles') near(st.raised,lift,1e-6,'raised from the start')
 near(w.last('World')[12][1],w.ground+lift,1e-6,'the engine\'s ground is that much higher') near(st.heights[1],w.ground,1e-6,'the heights sampled are kept as they are')
 -- Upright it keeps it.
 w.states[st.id]={[S.balancing]=1}
 tick() w.advance(.2) tick() near(st.raised,lift)
 -- Its hips low over the ground (it lies): the lift goes; up again, it comes back.
 w.ground=100+w.steps-5 w.advance(.2) tick() w.advance(.1) tick()
 near(st.raised,0,1e-6,'lying, it is on the ground itself') near(w.last('World')[12][1],st.heights[1],1e-6,'the ground as it was sampled')
 w.ground=40 w.advance(.2) tick() w.advance(.1) tick()
 near(st.raised,lift,1e-6,'upright again: raised again')
 -- Steady: put back where its own box rests on the ground.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(2) tick() w.steady(st) check(st.phase=='return','on its way back: '..tostring(st.phase))
 near(npc.pos.z,40+M.STAND_OVER,1e-6,'where its own box rests on the ground')
 w.advance(st.returnFor+.01) tick() check(not A.Waiting(npc),'handed back') w.advance(.4)
 -- A character that goes down gets up from the ground itself, and stands raised again.
 w.ground=30+21-3-.3
 local n2=w.char({asset='asset',health=40,full=40,pos=Vector(300,20,30)})
 n2:TakeDamageInfo(w.damage(1))
 local st2=A.Driven()[w.created[2]]
 near(st2.lift,lift)
 w.getUp={3,1}
 w.states[st2.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st2.phase=='down','down')
 tick() w.advance(st2.getup+.01) tick()
 check(st2.phase=='rise' and st2.raised==0,'it gets up from the ground itself')
 w.states[st2.id]={[S.rising]=2}
 w.ground=7 w.advance(3) tick()
 check(st2.phase=='react','on its feet') near(st2.raised,0,1e-6,'the recovered body stands on the map')
 near(w.last('Renew')[3][3],7+38,1e-3,'the soles rest on the traced ground')
 -- A rig without hulls: the ankle less its height over the sole.
 w.rig.bodies={} A.Bodies.Forget()
 w.ground=30+21-3-.2
 local n3=w.char({asset='asset',health=40,full=40,pos=Vector(600,20,30)})
 n3:TakeDamageInfo(w.damage(1))
 near(A.Driven()[w.created[3]].lift,.2+M.LIFT_SINK,1e-6,'by the ankle where there is no hull')
 -- A character whose animation has its hips 4 ahead of its feet: the engine is told to lean as much, again every
 -- half second while it reacts; one that stands as the engine does is told nothing.
 local function leans(id) local n=0 for _,c in ipairs(w.calls) do if c[1]=='Send' and c[2]==id and tostring(c[3]):find('^leanInDirection') then n=n+1 end end return n end
 check(leans(st2.id)==0,'no lean for one that stands as the engine does')
 w.ground=0
 local n4=w.char({asset='asset',health=40,full=40,pos=Vector(900,20,30),hipsAhead=4})
 n4:TakeDamageInfo(w.damage(1))
 local st4=A.Driven()[w.created[#w.created]]
 local told
 for _,call in ipairs(w.calls) do if call[1]=='Send' and call[2]==st4.id and call[3]:find('^leanInDirection') then told=call end end
 check(leans(st4.id)==1 and told[3]:find('^leanInDirection leanAmount=0%.061 applyAsForce=false dir='),'told to lean as much: '..tostring(told and told[3]))
 tick() check(leans(st4.id)==1,'not every tick')
 w.advance(M.LEAN_EVERY+.01) tick() check(leans(st4.id)==2,'again every half second')
 -- A ragdoll brought to life has no lift: it stands on the ground.
 local dummy=w.ragdoll({pos=Vector(600,0,0)}) check(A.Wake(dummy,NULL) and A.Driven()[dummy].lift==nil and A.Driven()[dummy].raised==0,'none for a ragdoll')
 check(w.errors==nil,w.errors)
end

function scenarios.walls()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local tick=w.tick
 local W=A.World
 -- A wall 40 from where it stands (and where the made-up engine keeps it), facing it.
 w.wall={x=45}
 local rag=w.ragdoll({pos=Vector(5,6,62)})
 check(A.Wake(rag,NULL)==true,'brought to life')
 local st=A.Driven()[rag]
 check(w.sweeps==M.TILE_DIRS*M.TILE_RINGS,'a sweep each way at each height: '..tostring(w.sweeps))
 local boxes=w.last('Boxes')
 check(boxes and boxes[2]==st.id and st.tileCount==15 and #boxes[3]==15*16,'its walls are the engine\'s boxes before its first step: '..tostring(st.tileCount))
 near(boxes[3][1]-boxes[3][7],45-M.TILE_SKIN,1e-6,'their faces a skin proud of the wall') near(math.abs(boxes[3][5]),180,1e-6,'facing it')
 check(st.glass==nil and st.tileEnt[1]==false,'nothing of it breaks')
 -- Taken again after a while, sooner while it moves; the engine is told what there is.
 local sweeps,told=w.sweeps,w.called('Boxes')
 tick() check(w.sweeps==sweeps,'not every tick')
 w.advance(W.EVERY_STILL+.01) tick() check(w.sweeps==sweeps*2 and w.called('Boxes')==told+1,'again after a while')
 w.state={} w.state[M.S.velX]=100 w.state[M.S.balancing]=1
 tick() w.advance(W.EVERY+.01) tick() check(w.sweeps==sweeps*3,'sooner while it moves')
 w.state=nil
 -- Most sweeps begin inside something (its hips are in a wall): the tiles it has stay.
 w.sweepInside=true told=w.called('Boxes') w.advance(1) tick()
 check(st.tileCount==15 and w.called('Boxes')==told,'kept')
 w.sweepInside=nil
 -- The wall gone: no boxes, told once.
 w.wall=nil w.advance(1) tick() check(st.tileCount==0 and w.last('Boxes')[3]==nil,'no wall, no boxes')
 told=w.called('Boxes') w.advance(1) tick() check(w.called('Boxes')==told,'and told once')
 -- What does not stand still is no wall (a loose prop, another character: they meet the body's shapes instead):
 -- every sweep's filter leaves it out. Frozen, the same prop is a wall itself.
 local crate=w.prop(20,{pos=Vector(40,6,100)})
 w.wall={x=45,ent=crate}
 sweeps=w.sweeps w.advance(1) tick()
 check(w.sweeps-sweeps==M.TILE_DIRS*M.TILE_RINGS and st.tileCount==0,'a loose prop is no wall: '..tostring(st.tileCount))
 crate.phys.motion=false w.advance(1) tick()
 check(st.tileCount==15,'a frozen prop is a wall itself')
 w.wall=nil w.advance(1) tick()
 -- With walls as tiles a sample of the ground that begins inside something is ground as high as its neighbours, three
 -- cells in; with walls off (the setting) there are no sweeps, and such a sample is the wall itself, as before.
 w.inside=function(x) return x>=80 end
 -- (Ground that only grew old is taken a few rows a tick, and given when it is whole.)
 local function older() st.patch.at=-1e9 w.advance(1) local given=w.called('World') for n=1,math.ceil(M.CELLS/A.World.ROWS) do check(w.called('World')==given,'given whole') local before=w.traces tick() check(w.traces-before<=A.World.ROWS*M.CELLS+12,'a share a tick: '..(w.traces-before)) end check(w.called('World')==given+1,'and then once') end
 older()
 local heights=w.last('World')[12]
 check(heights[19]==0 and heights[20]==0 and heights[22]==0 and heights[23]>100 and heights[25]>100,'the ground goes on three cells into a wall')
 w.set('mmdhl_active_ragdoll_walls',0)
 w.wall={x=45} sweeps=w.sweeps
 older()
 check(w.sweeps==sweeps and st.tileCount==0,'no walls asked for')
 heights=w.last('World')[12]
 check(heights[19]==0 and heights[20]>100 and heights[25]>100,'a sample inside something is the wall itself')
 w.set('mmdhl_active_ragdoll_walls',1) w.inside=nil
 w.advance(1) tick() check(st.tileCount==15,'on again')
 -- What stands still is the world's: the map's brushes, a frozen prop, a pane, a door; not what moves, nor a
 -- character, nor a shape.
 local function thing(class,solid,move,moving)
  local e=w.entity(class,{solidType=solid,move=move})
  if moving~=nil then e.phys=w.prop(1).phys e.phys.motion=moving end
  return e
 end
 check(W.Still(thing('func_brush',SOLID_BSP,MOVETYPE_NONE))==true and W.Still(thing('func_physbox',SOLID_BSP,MOVETYPE_VPHYSICS))==false,'brushes')
 check(W.Still(thing('prop_physics',SOLID_VPHYSICS,MOVETYPE_VPHYSICS,false))==true and W.Still(thing('prop_physics',SOLID_VPHYSICS,MOVETYPE_VPHYSICS,true))==false,'a frozen prop, not a loose one')
 check(W.Still(thing('nlglass_pane',SOLID_VPHYSICS,MOVETYPE_NONE))==true and W.Still(thing('prop_door_rotating',SOLID_VPHYSICS,MOVETYPE_PUSH))==true,'a pane, a door')
 check(W.Still(thing('npc_citizen',SOLID_VPHYSICS,MOVETYPE_NONE))==false and W.Still(thing('prop_ragdoll',SOLID_VPHYSICS,MOVETYPE_NONE))==false and W.Still(thing('weapon_pistol',SOLID_VPHYSICS,MOVETYPE_NONE))==false,'no character, no ragdoll, no weapon')
 check(W.Still(st.set.bodies[0].ent)==false and W.Still(thing('trigger_multiple',SOLID_BBOX,MOVETYPE_NONE))==false,'no shape, no box')
 check(w.errors==nil,w.errors)
end

function scenarios.glass()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local tick=w.tick
 local W=A.World
 local pane=w.entity('nlglass_pane',{NLGlassDefinition={},pos=Vector(45,6,100),solidType=SOLID_VPHYSICS,move=MOVETYPE_NONE})
 check(W.Breaks(pane) and W.Breaks(w.entity('func_breakable')) and W.Breaks(w.entity('func_breakable_surf')) and not W.Breaks(w.entity('prop_physics')) and not W.Breaks(NULL),'what breaks')
 w.wall={x=45,ent=pane}
 local rag=w.ragdoll({pos=Vector(5,6,62)})
 check(A.Wake(rag,NULL)==true,'brought to life')
 local st=A.Driven()[rag]
 check(st.glass==true and st.tileEnt[1]==pane,'a wall that breaks')
 check(A.Bodies.ShouldCollide(st.set.bodies[0].ent,pane)==false and A.Bodies.ShouldCollide(pane,st.set.bodies[0].ent)==false,'its shapes pass the pane: the engine has it as a wall')
 check(A.Bodies.ShouldCollide(st.set.bodies[0].ent,w.entity('weapon_pistol'))==false and A.Bodies.ShouldCollide(st.set.bodies[0].ent,w.prop(5))==nil,'and a weapon that lies about; not a prop')
 -- Standing by it: nothing. Its chest thrown at it: the pane is hit, by the chest's share of the body's weight.
 local pose,motion={},{}
 for i=0,17 do local k=i*6 pose[k+1],pose[k+2],pose[k+3],pose[k+4],pose[k+5],pose[k+6]=5,6,100,0,0,0 end
 for k=1,108 do motion[k]=0 end
 w.poseAt,w.motion=pose,motion
 tick() check(w.dealt==nil,'nothing while it stands')
 pose[2*6+1]=45-M.TILE_SKIN-1-2 motion[2*6+1]=200
 tick()
 local mass=M.GlassMass(2,4,40)
 check(w.dealt and #w.dealt==1 and w.dealt[1].inflictor==rag and w.dealt[1].attacker==rag and bit.band(w.dealt[1].kind,DMG_CRUSH)~=0,'the pane is hit')
 near(w.dealt[1].amount,M.GlassDamage(mass,200,1),1e-6,'by the chest\'s weight and speed') near(w.dealt[1].force.x,200*mass,1e-6,'the way it came')
 near(w.dealt[1].position.x,pose[2*6+1],1e-6,'where the chest is')
 near(pane.health,-M.GlassDamage(mass,200,1),1e-6,'and takes it')
 tick() check(#w.dealt==1,'once a meeting')
 w.advance(M.GLASS_AGAIN+.01) tick() check(#w.dealt==2,'again later')
 -- A lean is no hit; nor anything with the setting at 0; and a harder setting hits harder.
 motion[2*6+1]=50 w.advance(1) tick() check(#w.dealt==2,'a lean is no hit')
 motion[2*6+1]=200 w.set('mmdhl_active_ragdoll_glass',0) w.advance(1) tick() check(#w.dealt==2,'never with the setting at 0')
 w.set('mmdhl_active_ragdoll_glass',200) w.advance(1) tick() near(w.dealt[3].amount,M.GlassDamage(mass,200,2),1e-6,'twice as hard')
 w.set('mmdhl_active_ragdoll_glass',100)
 -- What would do under a point of damage is not told at all (a hand's tap, with the setting low).
 pose[2*6+1]=5 motion[2*6+1]=0 pose[7*6+1]=45-M.TILE_SKIN-1-2 motion[7*6+1]=95
 w.set('mmdhl_active_ragdoll_glass',10)
 check(M.GlassDamage(M.GlassMass(7,9,40),95,.1)<1,'under a point')
 w.advance(1) tick() check(#w.dealt==3,'a hand\'s tap')
 w.set('mmdhl_active_ragdoll_glass',100)
 pose[7*6+1]=5 motion[7*6+1]=0
 -- A thing that breaks under it (a glass roof): what comes down on it hard goes through, and the ground is sampled again.
 w.wall=nil
 local roof=w.entity('func_breakable_surf',{pos=Vector(5,6,60),solidType=SOLID_BSP,move=MOVETYPE_NONE})
 w.groundEntity=roof w.ground=60
 st.sampling=nil st.patch.at=-1e9 w.advance(1) tick()
 check(st.under==roof and st.underZ==60 and st.glass==nil,'what it stands over')
 check(st.sampling~=nil,'and a share of new ground is taken already, the pane still in it')
 pose[14*6+3]=64 motion[14*6+3]=-300
 local worlds=w.called('World')
 tick()
 check(st.sampling==nil and st.id and st.phase=='react','broken: nothing of what was taken over it is kept, and who stood stands') w.groundEntity=nil w.ground=20
 local foot=M.GlassMass(14,16,40)
 check(#w.dealt==4 and w.dealt[4].position.z==60,'the roof is hit where the foot comes down')
 near(w.dealt[4].amount,M.GlassDamage(foot,300,1),1e-6) near(roof.health,-M.GlassDamage(foot,300,1),1e-6)
 w.advance(.01) tick() check(w.called('World')==worlds+1,'the ground under it is sampled again at once') local given=w.last('World')[12] for k=1,#given do check(given[k]==20,'as it is now, all of it: '..tostring(given[k])) end
 -- A body that lies as the game's own ragdoll is the game's: nothing here.
 check(w.errors==nil,w.errors)
end

function scenarios.variety()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local D=M.DMG local tick=w.tick
 -- (The made-up game's dice always roll one half: no weak character, no diver, two of the extra reactions.)
 local ply=w.player({pos=Vector(-300,6,100)})
 local npc=w.char({asset='asset',health=1000,full=1000,pos=Vector(5,6,62)})
 local c=A.Characters()[npc]
 check(c.timid==true and c.weak==false and c.dodges==false,'a citizen\'s traits')
 local soldier=w.char({asset='asset',health=1000,full=1000,pos=Vector(900,6,62)},'npc_combine_s')
 check(A.Characters()[soldier].timid==false,'a soldier is no timid one')
 -- A shot is answered by its weapon, and a weak character's by the weak set of the same.
 w.ammo={[3]='Buckshot',[5]='357'}
 local function hit(amount,ammo,kind) local d=w.damage(amount,kind) d.ammoType=ammo d.attacker=ply return d end
 npc:TakeDamageInfo(hit(8,3))
 local rag=w.created[1] local st=A.Driven()[rag]
 -- (Held, as if a player had tied it: it is neither handed back nor gone down while things are tried on it.)
 st.held=true
 check(w.last('Shot')[11]=='SHOTGUN','a shotgun\'s')
 rag:TakeDamageInfo(hit(8,5)) check(w.last('Shot')[11]=='POWERFUL_WEAPON','a hand cannon\'s')
 rag:TakeDamageInfo(hit(8)) check(w.last('Shot')[11]=='*','any other')
 st.weak=true rag:TakeDamageInfo(hit(8,3)) check(w.last('Shot')[11]=='WEAK_SHOTGUN','a weak character\'s') st.weak=nil
 check(w.last('Reactions')[2]==st.id and w.last('Reactions')[3]==1+8+16+256,'four of the extra reactions this time, two of them the arms\'')
 check(w.called('Dive')==0,'no diver')
 -- The seconds it stands steady before it is handed back follow the hit.
 near(st.settle,M.SettleTime(A.SETTLE_TIME,8,w.last('Shot')[9]/200),1e-6,'its own settle time')
 -- A blow: a citizen cowers. A shock lasts as long as it was strong.
 rag:TakeDamageInfo(hit(5,nil,D.CLUB)) check(w.last('Melee')[12]==true,'timid')
 rag:TakeDamageInfo(hit(30,nil,D.SHOCK)) near(w.last('Tase')[3],M.ShockSeconds(30),1e-6,'as long as it was strong')
 -- Fire: told once, and its end when nothing burns any more.
 npc.onFire=true
 rag:TakeDamageInfo(hit(1,nil,D.BURN)) check(w.called('Fire')==1 and w.last('Fire')[3]==true,'lit')
 rag:TakeDamageInfo(hit(1,nil,D.BURN)) check(w.called('Fire')==1,'not told again at once')
 tick() check(w.called('Fire')==1 and st.burning,'burning on')
 npc.onFire=false tick() check(w.called('Fire')==1,'not out the moment the flames go')
 w.advance(A.BURN_LEAST+.01) tick()
 check(w.called('Fire')==2 and w.last('Fire')[3]==false and st.burning==nil,'out')
 -- With the setting off every hit of a kind gets the same answer.
 w.set('mmdhl_active_ragdoll_variety',0)
 rag:TakeDamageInfo(hit(8,3)) check(w.last('Shot')[11]=='*','the same answer to every shot')
 rag:TakeDamageInfo(hit(30,nil,D.SHOCK)) check(w.last('Tase')[3]==1.5,'and to every shock')
 rag:TakeDamageInfo(hit(5,nil,D.CLUB)) check(w.last('Melee')[12]==false,'and to every blow')
 w.set('mmdhl_active_ragdoll_variety',1)
 -- A long fall: the engine braces for the landing, once a fall.
 w.states[st.id]={[S.velZ]=-300}
 tick() check(w.called('HighFall')==1,'a long fall: it braces') tick() check(w.called('HighFall')==1,'once a fall')
 w.states[st.id]={} tick()
 w.states[st.id]={[S.velZ]=-300} tick() check(w.called('HighFall')==2,'the next fall')
 w.states[st.id]={}
 -- A shot that passes close by: it flinches and knows who (the module's Near); not at a shot far off, its own, or
 -- the one that hit it; nor with the setting at 0.
 local fire=w.hooks.EntityFireBullets['MMDHL.Active']
 w.advance(1) tick()
 st.threat=nil
 check(fire(ply,{Src=Vector(-300,46,100),Dir=Vector(1,0,0),Attacker=ply})==nil,'the shot itself is left as it is')
 tick()
 check(w.called('Near')==1 and w.last('Near')[2]==st.id and w.last('Near')[3]==-300 and w.last('Near')[6]==1,'a near miss')
 check(st.hitAt==w.now and st.threat==ply,'it is not steady, and knows who')
 fire(ply,{Src=Vector(-300,406,100),Dir=Vector(1,0,0)}) w.advance(.1) tick() check(w.called('Near')==1,'too far off')
 fire(npc,{Src=Vector(-300,46,100),Dir=Vector(1,0,0)}) w.advance(.1) tick() check(w.called('Near')==1,'not its own shot')
 fire(ply,{Src=Vector(-300,46,100),Dir=Vector(1,0,0)}) rag:TakeDamageInfo(hit(1)) tick() check(w.called('Near')==1,'not the shot that hit it')
 w.set('mmdhl_active_ragdoll_near_miss',0) fire(ply,{Src=Vector(-300,46,100),Dir=Vector(1,0,0)}) w.advance(.1) tick() check(w.called('Near')==1,'nor with the setting at 0')
 w.set('mmdhl_active_ragdoll_near_miss',1)
 for _=1,60 do fire(ply,{Src=Vector(-300,46,100),Dir=Vector(1,0,0)}) end w.advance(.1) tick() check(w.called('Near')==2,'a burst in one tick is one near miss')
 -- With the setting at 2 a living character a player shoots past is handed to the engine for it.
 fire(ply,{Src=Vector(600,26,92),Dir=Vector(1,0,0)}) w.advance(.1) tick() check(not A.Waiting(soldier),'not at 1')
 w.set('mmdhl_active_ragdoll_near_miss',2)
 fire(soldier,{Src=Vector(600,26,92),Dir=Vector(1,0,0)}) w.advance(.1) tick() check(not A.Waiting(soldier),'not for an NPC\'s shot')
 fire(ply,{Src=Vector(600,26,92),Dir=Vector(1,0,0)}) w.advance(.1) tick()
 check(A.Waiting(soldier) and w.last('Near')[2]==A.Driven()[w.created[2]].id,'taken, and flinching')
 w.set('mmdhl_active_ragdoll_near_miss',1)
 A.HandBack(soldier,'test') w.advance(.4)
 -- A thing thrown at it: it looks, once; a nimble one ducks.
 local crate=w.prop(20,{pos=Vector(-200,6,100)}) crate.phys.vel=Vector(400,0,0)
 w.nearby={crate}
 w.advance(1) tick()
 local thrown=w.last('Thrown')
 check(w.called('Thrown')==1 and thrown[2]==st.id and thrown[3]==-200 and thrown[6]==400 and thrown[9]==true and thrown[10]==false,'it looks at it')
 tick() w.advance(.3) tick() check(w.called('Thrown')==1,'not again at once')
 crate.phys.vel=Vector(-400,0,0) w.advance(M.THROWN_AGAIN) tick() check(w.called('Thrown')==1,'a thing that flies away is none')
 crate.phys.vel=Vector(400,0,0) crate.phys.mass=.5 w.advance(M.THROWN_AGAIN) tick() check(w.called('Thrown')==1,'nor a light one')
 crate.phys.mass=20 st.dodges=true w.advance(M.THROWN_AGAIN) tick() check(w.called('Thrown')==2 and w.last('Thrown')[10]==true,'a nimble one ducks') st.dodges=nil
 w.nearby=nil
 -- Deep water is the engine's to float it in; the shallows are not told.
 w.contents=CONTENTS_WATER w.water=400 w.ground=0
 w.advance(A.World.WATER_EVERY+.01) tick()
 check(w.called('Water')==1 and w.last('Water')[3]==400,'in deep water')
 w.advance(A.World.WATER_EVERY+.01) tick() check(w.called('Water')==1,'told once')
 w.contents=0 w.advance(A.World.WATER_EVERY+.01) tick() check(w.called('Water')==2 and w.last('Water')[3]==nil,'out of it')
 w.contents=CONTENTS_WATER w.ground=390 w.advance(A.World.WATER_EVERY+.01) tick() check(w.called('Water')==2,'the shallows are not told')
 w.contents=0 w.water=nil w.ground=nil
 w.advance(1) tick()
 -- Hit hard beside a drop: over the edge, the way it was pushed; not away from the drop, not by a light hit.
 w.fallDown=true
 w.groundAt=function(x) return x>=65 and -300 or 0 end
 st.patch.at=-1e9 w.advance(1) for _=1,math.ceil(M.CELLS/A.World.ROWS) do tick() end
 local away=hit(20) away.force=Vector(-700,0,0) rag:TakeDamageInfo(away) check(w.called('FallDown')==0,'not away from the drop')
 local light=hit(5) rag:TakeDamageInfo(light) check(w.called('FallDown')==0,'not by a light hit')
 rag:TakeDamageInfo(hit(20))
 check(w.called('FallDown')==1 and w.last('FallDown')[2]==st.id and st.staged==true,'over the edge')
 near(w.last('FallDown')[3],.25,1e-6,'the way it was pushed: +x, in the world\'s own axes')
 rag:TakeDamageInfo(hit(20)) check(w.called('FallDown')==1,'once')
 w.groundAt=nil w.fallDown=nil
 -- It lies as long as it is hurt: its wait is drawn when it goes down.
 st.held=nil
 w.states[st.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st.phase=='down','down')
 near(st.getup,M.GetUpWait(2,npc.health/1000,.5),1e-6,'by what it has left')
 -- In deep water nobody gets up.
 w.getUp={3,1}
 w.contents=CONTENTS_WATER w.water=400
 tick() w.advance(st.getup+.01) tick() check(st.phase=='down','it lies on in deep water')
 w.contents=0 w.water=nil
 w.advance(1.01) tick() check(st.phase=='rise','and gets up out of it')
 -- A diver is told so with each fresh agent.
 local n3=w.char({asset='asset',health=1000,full=1000,pos=Vector(5,300,62)})
 A.Characters()[n3].dodges=true
 n3:TakeDamageInfo(hit(1))
 local st3=A.Driven()[w.created[3]]
 check(w.called('Dive')==1 and w.last('Dive')[2]==st3.id and w.last('Dive')[3]==M.DIVE_GAP,'a diver')
 check(w.errors==nil,w.errors)
end

function scenarios.weapons()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 local G=A.Guns
 local ply=w.player({pos=Vector(-300,6,100)})
 local function armed(class,y,more)
  local fields={asset='asset',health=1000,full=1000,pos=Vector(5,y,62)}
  for k,v in pairs(more or {}) do fields[k]=v end
  local npc=w.char(fields)
  local gun=w.entity(class,{owner=npc,parent=npc}) npc.weapon=gun
  return npc,gun
 end
 local function hit(target,amount) local d=w.damage(amount or 1) d.attacker=ply target:TakeDamageInfo(d) end
 -- A pistol goes with the body: on its hand as it was on the NPC's, seen.
 local npc,pistol=armed('weapon_pistol',6)
 npc.hates=ply
 hit(npc)
 local rag=w.created[1] local st=A.Driven()[rag]
 check(st.gun and st.gun.ent==pistol and st.gun.size=='small' and st.gun.kept and st.gun.hits==1,'the first hit: kept')
 check(pistol.parent==rag and pistol.effects==EF_BONEMERGE and pistol.nodraw==false and npc.weapon==pistol,'on the body\'s hand, seen, still the NPC\'s')
 w.advance(.2) check(npc.nodraw==true and pistol.nodraw==false,'the NPC is hidden, its weapon is not')
 -- It looks at who hit it, and points the gun there.
 tick()
 local aim=w.last('Attacker')
 check(aim and aim[2]==st.id and #aim[3]==12 and aim[4]==true and st.aiming,'it points its gun at who hit it')
 near(aim[3][10],-300) near(aim[3][12],100+60,1e-6,'its head') near(aim[3][3],100+30,1e-6,'its middle')
 check(w.bullets==nil and w.called('GunReady')==0,'and does not fire')
 -- With the setting at 2 it fires when the engine says the gun is on its mark, and only when it is.
 w.set('mmdhl_active_ragdoll_aim',2)
 w.gunReady=true
 tick() check(w.bullets==nil and w.called('GunReady')==1,'not off its mark')
 ply.pos=Vector(216,6,100+w.steps-11-200-30)
 -- (The gun lies along the hand: bent back it points at the sky, and nothing is fired at that.)
 rag.bodies[11].ang=Angle(-90,0,0) tick() check(w.bullets==nil,'not with its barrel up') local on=ply:WorldSpaceCenter()-rag.bodies[11].pos rag.bodies[11].ang=on:Angle()
 tick()
 check(w.bullets and #w.bullets==1 and w.bullets[1].Attacker==npc and w.bullets[1].Damage==3 and w.bullets[1].AmmoType=='Pistol' and w.bullets[1].IgnoreEntity==rag,'a shot of the NPC\'s own')
 check(pistol.sound=='Weapon_Pistol.NPC_Single' and pistol.flashes==1,'heard and seen')
 check(w.called('Near')==0,'its own shot is no near miss to it')
 tick() check(#w.bullets==1,'no faster than the gun fires')
 w.advance(1) w.gunReady=false tick() check(#w.bullets==1,'only when the engine says so')
 w.gunReady=nil
 -- With the setting at 0 it looks at no one; a friend is not looked at either; nor anyone for long.
 -- (What is told then is the hit's look, ADR 0330: unarmed, a place to look at and no gun pointed.)
 w.set('mmdhl_active_ragdoll_aim',0) tick() check(w.last('Attacker')[4]~=true and st.aiming==nil,'the setting at 0')
 w.set('mmdhl_active_ragdoll_aim',1) tick() check(w.last('Attacker')[4]==true,'again')
 npc.hates=nil tick() check(w.last('Attacker')[4]~=true and st.aiming==nil,'not a friend') npc.hates=ply
 tick() w.advance(G.AIM_FOR+.01) tick() check(w.last('Attacker')[4]~=true and st.aiming==nil,'not for ever')
 -- A second hit: kept. The third: it falls, from the body's hand and moving as the hand moved.
 hit(rag) check(st.gun.kept and st.gun.hits==2,'a second hit: kept')
 tick() check(w.last('Attacker')[4]==true,'pointed again')
 hit(rag)
 check(st.gun.kept==false and st.gun.dropped and w.drops==1 and npc.weapon==nil and pistol.parent==nil,'the third: dropped')
 -- (As its model lies in a hand: its own hand bone, 27 up and turned by 11 degrees in this made-up model, on the body's hand.)
 local held,turned=LocalToWorld(Vector(0,0,27),Angle(0,11,0),pistol.pos,pistol.ang)
 near(held.x,rag.bodies[11].pos.x,1e-6,'let go from the body\'s hand') near(held.z,rag.bodies[11].pos.z,1e-6)
 near(math.AngleDifference(turned.y,rag.bodies[11]:GetAngles().y),0,1e-6,'and turned as the hand has it: '..turned.y)
 near(pistol.phys.vel.x,67+10,1e-6,'moving as the hand moved') near(pistol.phys.pos.x,pistol.pos.x) near(pistol.phys.ang.y,pistol.ang.y)
 local dropped for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveWeaponDropped' then dropped=x end end
 check(dropped and dropped[2]==npc and dropped[3]==pistol and dropped[4]==rag,'add-ons are told')
 tick() check(w.last('Attacker')[3]~=nil and w.last('Attacker')[4]==false,'it still looks, with no gun to point')
 -- Back on its feet it goes for the weapon that lies near.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(2.5) tick() w.steady(st) check(st.phase=='return','on its way back')
 w.advance(st.returnFor+.01) tick() check(not A.Waiting(npc),'handed back')
 check(npc.target==nil,'not at once')
 w.advance(G.FETCH_AFTER+.01)
 check(npc.target==pistol and npc.schedule==SCHED_NEW_WEAPON,'it goes for its weapon')
 -- A weapon it kept is the NPC's own again at the hand-back.
 local n2,p2=armed('weapon_pistol',300)
 hit(n2)
 check(p2.parent==w.created[2],'on the body')
 A.HandBack(n2,'test')
 check(p2.parent==n2 and p2.effects==EF_BONEMERGE and p2.nodraw==false and n2.weapon==p2 and n2.target==nil,'back on the NPC')
 w.advance(.4)
 -- A rifle stays for a touch and falls at the first hit.
 local n3,rifle=armed('weapon_ar2',600)
 check(A.TakeNPC(n3)==true,'taken with no hit')
 local st3=A.Driven()[w.created[3]]
 check(st3.gun.size=='big' and st3.gun.kept and rifle.parent==w.created[3],'a rifle stays for a touch')
 hit(w.created[3])
 check(st3.gun.kept==false and n3.weapon==nil and w.drops==2,'and falls at the first hit')
 A.HandBack(n3,'test') w.advance(.4)
 -- Always kept (the setting at 0): through hits and a fall, but not by the dead.
 w.set('mmdhl_active_ragdoll_weapons',0)
 local n4,g4=armed('weapon_shotgun',900)
 hit(n4) local rag4=w.created[4] local st4=A.Driven()[rag4]
 hit(rag4) hit(rag4) hit(rag4)
 check(st4.gun.kept and g4.parent==rag4 and st4.gun.hits==4,'kept')
 w.states[st4.id]={[S.fallen]=1} tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st4.phase=='down' and st4.gun.kept and g4.parent==rag4,'also lying')
 hit(rag4,5000)
 check(n4.dead and g4.parent==nil and n4.weapon==nil and st4.gun==nil and w.drops==3,'a killed character always drops it')
 near(LocalToWorld(Vector(0,0,27),Angle(0,11,0),g4.pos,g4.ang).x,rag4.bodies[11].pos.x,1e-6,'from the body\'s hand') check(g4.pos.z>=1.99,'and never under the floor: '..g4.pos.z)
 -- Always dropped (2): at the first thing that happens to it.
 w.set('mmdhl_active_ragdoll_weapons',2)
 local n5=armed('weapon_pistol',1200)
 hit(n5) check(A.Driven()[w.created[5]].gun.kept==false and n5.weapon==nil,'always dropped')
 A.HandBack(n5,'test') check(n5.target==nil,'handed back') w.advance(G.FETCH_AFTER+.5) check(n5.target~=nil,'and it goes for it')
 w.set('mmdhl_active_ragdoll_weapons',1)
 -- An NPC that is to leave no weapon keeps its own, unseen, and has it in its hand again.
 local n6,g6=armed('weapon_ar2',1500,{spawnflags=8192})
 hit(n6)
 local st6=A.Driven()[w.created[6]]
 check(st6.gun.kept==false and st6.gun.stowed and g6.parent==n6 and g6.nodraw==true and n6.weapon==g6 and w.drops==4,'stowed')
 A.HandBack(n6,'test') check(g6.nodraw==false and g6.parent==n6,'seen again in its hand') w.advance(.4)
 -- The body removed while it holds the weapon: the weapon is the NPC's again, not gone with the body.
 local n7,g7=armed('weapon_pistol',1800)
 hit(n7) local rag7=w.created[7] check(g7.parent==rag7,'on the body')
 local eyes={} for _,x in ipairs(w.players) do eyes[x]=x.blind or false x.blind=true end
 rag7:Remove()
 check(g7.parent==n7 and g7.valid and not A.Waiting(n7),'back with the NPC') for x,was in pairs(eyes) do x.blind=was or nil end
 -- A hit in the arm that holds it takes a small weapon at once (the body's arm is where the NPC's was: no tick yet).
 local n10,g10=armed('weapon_pistol',2700)
 hit(n10) local rag10=w.created[#w.created]
 check(A.Driven()[rag10].gun.kept,'kept at a hit elsewhere')
 local arm=w.damage(1) arm.attacker=ply arm.position=Vector(5,2700,62+38-10.5)
 rag10:TakeDamageInfo(arm)
 check(A.Driven()[rag10].gun.kept==false and n10.weapon==nil,'and let go at a hit in that arm')
 A.HandBack(n10,'test') w.advance(.4)
 -- No weapon, no record; and the switch off gives every weapon back.
 local n8=w.char({asset='asset',health=1000,full=1000,pos=Vector(5,2100,62)}) hit(n8) check(A.Driven()[w.created[#w.created]].gun==nil,'no weapon, no record')
 local n9,g9=armed('weapon_smg1',2400) hit(n9) check(g9.parent==w.created[#w.created],'on the body')
 w.set('mmdhl_active_ragdoll',0)
 check(next(A.Driven())==nil and w.home(n9) and g9.parent==n9,'given back when switched off')
 check(w.errors==nil,w.errors)
end

function scenarios.hands()
 -- The server says what each hand of a character does: a living one that plays its own animation, and a body.
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local H=M.HAND local tick=w.tick
 w.player({pos=Vector(100,6,62)})
 local npc=w.char({asset='asset',health=1000,full=1000,pos=Vector(5,6,62)})
 npc.weapon=w.entity('weapon_ar2',{owner=npc})
 tick()
 check(npc.nw.MMDHLActiveHands==M.HandCode(H.grip,H.grip),'both hands on its rifle')
 npc.weapon=w.entity('weapon_pistol',{owner=npc}) w.advance(.6) tick()
 check(npc.nw.MMDHLActiveHands==M.HandCode(H.relaxed,H.grip),'one on a pistol')
 npc.weapon=nil w.advance(.6) tick() check(npc.nw.MMDHLActiveHands==M.HandCode(H.relaxed,H.relaxed),'empty hands')
 npc.nw.MMDVMDNPCDancing=true w.advance(.6) tick() check(npc.nw.MMDHLActiveHands==0,'a dancer\'s fingers are its dance\'s') npc.nw.MMDVMDNPCDancing=nil
 w.advance(.6) tick()
 -- Taken: the body's hands follow what happens to it.
 npc:TakeDamageInfo(w.damage(1))
 local rag=w.created[1] local st=A.Driven()[rag]
 tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.tense,H.tense),'just hit: tense')
 w.advance(1) tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.tense,H.tense),'staggering from it')
 w.advance(M.HAND_TENSE) tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.relaxed,H.relaxed),'steady again: relaxed')
 w.states[st.id]={[S.shocked]=1} tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.clench,H.clench),'a shock')
 w.states[st.id]={[S.burning]=1} tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.claw,H.claw),'burning')
 w.states[st.id]={[S.catching]=1} tick() check(rag.nw.MMDHLActiveHands==M.HandCode(H.splay,H.splay),'breaking a fall')
 w.states[st.id]={[S.fallen]=1} tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st.phase=='down' and rag.nw.MMDHLActiveHands==M.HandCode(H.limp,H.limp),'down: limp')
 A.HandBack(npc,'test')
 check(npc.nw.MMDHLActiveHands==M.HandCode(H.relaxed,H.relaxed),'its own again')
 w.advance(.4)
 -- Where the Dynamic Ragdoll Collision Joint is on, a lying body's fingers are that feature's.
 mmdhl.anatomy.active=true
 npc:TakeDamageInfo(w.damage(1))
 local rag2=w.created[2] local st2=A.Driven()[rag2]
 w.states[st2.id]={[S.fallen]=1} tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st2.phase=='down' and rag2.nw.MMDHLActiveHands==0,'left to the collision joints\' fingers')
 mmdhl.anatomy.active=false
 A.HandBack(npc,'test') w.advance(.4)
 -- With the setting off nothing is said; the switch off takes every word back.
 w.set('mmdhl_active_ragdoll_fingers',0) w.advance(.6) tick() check(npc.nw.MMDHLActiveHands==0,'the setting off')
 w.set('mmdhl_active_ragdoll_fingers',1) w.advance(.6) tick() check(npc.nw.MMDHLActiveHands==M.HandCode(H.relaxed,H.relaxed),'on again')
 w.set('mmdhl_active_ragdoll',0) check(npc.nw.MMDHLActiveHands==0,'taken back with the switch')
 check(w.errors==nil,w.errors)

 -- Each client moves the fingers there (active_hands.lua).
 local c=game('client',true)
 check(c.M.Hands and (c.hooks.Think==nil or c.hooks.Think['MMDHL.ActiveHands']==nil),'no frame hook while off')
 c.incoming=true c.receive.mmdhl_active()
 local hands=c.M.Hands
 local think=c.hooks.Think['MMDHL.ActiveHands']
 local e=c.entity('npc_citizen',{asset='asset',pos=Vector(100,0,0)})
 c.shown={e}
 local function yaw(ent,side,f,k)
  local b=c.boneIndex['ValveBiped.Bip01_'..side..'_Finger'..f..(k>1 and tostring(k-1) or '')]
  return ent.manipulated and ent.manipulated[b] and ent.manipulated[b].y
 end
 think() check(not hands.Holds(e) and e.manipulated==nil,'nothing while the server says nothing of its hands')
 e.nw.MMDHLActiveHands=M.HandCode(H.relaxed,H.grip)
 c.advance(.3) think()
 check(hands.Holds(e) and c.letFingers==e,'held; the collision joints\' fingers let go of it first')
 c.advance(.05) think()
 -- First seen: in its state at once. The right hand's grip, the left hand relaxed and never quite still.
 near(yaw(e,'R',0,1),18-5,1e-3,'a thumb opposed to the grip') near(yaw(e,'R',0,2),25-5,1e-3,'a modest thumb MCP bend') near(yaw(e,'R',1,3),40*1.4-5,1e-3)
 near(yaw(e,'L',0,3),12-5,1e-3,'a relaxed hand: its rest') check(math.abs(yaw(e,'L',0,1)-(12-5))<=hands.IDLE+1e-6,'which never holds quite still')
 -- Another state: each joint eases there at that state's speed.
 e.nw.MMDHLActiveHands=M.HandCode(H.relaxed,H.splay)
 c.advance(.05) think()
 local a1=yaw(e,'R',0,3)
 near(a1,13+(0-13)*(1-math.exp(-M.HAND_RATE[H.splay]*.05)),1e-3,'it eases there at its state\'s speed')
 -- The body that stands in for it starts where the NPC's fingers were (the NPC is hidden meanwhile, and not moved).
 local body=c.ragdoll({pos=Vector(100,0,0)})
 body.nw.MMDHLFormerActor=e body.nw.MMDHLActiveHands=M.HandCode(H.limp,H.limp)
 c.shown={e,body}
 e.nodraw=true
 c.advance(.3) think()
 local b1=yaw(body,'R',0,3)
 near(b1,a1+(13-5-a1)*(1-math.exp(-M.HAND_RATE[H.limp]*.1)),1e-3,'from where the NPC\'s fingers were')
 near(yaw(e,'R',0,3),a1,1e-9,'the hidden NPC is left as it was')
 -- And the NPC, seen again, where the body's were.
 e.nodraw=false body.nodraw=true e.nw.MMDHLFormerActor=body
 c.advance(.05) think()
 near(yaw(e,'R',0,3),b1+(0-b1)*(1-math.exp(-M.HAND_RATE[H.splay]*.05)),1e-3,'from where the body\'s fingers were')
 -- Far from the eye nothing is moved.
 local far=c.entity('npc_citizen',{asset='asset',pos=Vector(hands.RANGE+100,0,0)}) far.nw.MMDHLActiveHands=M.HandCode(H.grip,H.grip)
 c.shown={e,body,far} c.advance(.3) think() check(not hands.Holds(far) and far.manipulated==nil,'not far from the eye')
 -- The server takes its word back: the bones are put back as they were.
 e.nw.MMDHLActiveHands=0 c.advance(.05) think()
 check(not hands.Holds(e) and yaw(e,'R',0,3)==0 and yaw(e,'L',1,1)==0,'let go, its bones as they were')
 -- A hand something else posed (the Finger Poser) is left alone; the other one is moved.
 local posed=c.entity('npc_citizen',{asset='asset',pos=Vector(50,0,0)}) posed.nw.MMDHLActiveHands=M.HandCode(H.grip,H.grip)
 local theirs=c.boneIndex['ValveBiped.Bip01_L_Finger0']
 posed.manipulated={[theirs]=Angle(0,30,0)}
 c.shown={posed} c.advance(.3) think() c.advance(.05) think()
 check(posed.manipulated[theirs].y==30 and yaw(posed,'L',1,1)==nil and yaw(posed,'R',0,1)~=nil and yaw(posed,'R',0,1)>10,'a hand something else posed is left alone')
 -- Changed by something else afterwards: that hand is theirs from then on.
 local right=c.boneIndex['ValveBiped.Bip01_R_Finger02']
 posed.manipulated[right]=Angle(0,-20,0)
 posed.nw.MMDHLActiveHands=M.HandCode(H.grip,H.splay) c.advance(.05) think() c.advance(.05) think()
 check(posed.manipulated[right].y==-20 and yaw(posed,'R',0,1)==0,'a single edited tip takes ownership and the other joints are released')
 -- A character with no fingers is remembered as one.
 c.noFingers=true
 local bare=c.entity('npc_citizen',{asset='other',pos=Vector(60,0,0)}) bare.nw.MMDHLActiveHands=M.HandCode(H.grip,H.grip)
 mmdhl.GetRig=function(x) return x.asset=='other' and {key='no-fingers'} or x.asset and c.rig or nil end
 c.shown={bare} c.advance(.3) think() check(not hands.Holds(bare) and bare.manipulated==nil,'no fingers')
 c.noFingers=nil
 -- Off: the hook goes and every finger it moved is put back.
 local last=c.entity('npc_citizen',{asset='asset',pos=Vector(70,0,0)}) last.nw.MMDHLActiveHands=M.HandCode(H.clench,H.clench)
 c.shown={last} c.advance(.3) think() c.advance(.05) think()
 check(hands.Holds(last) and yaw(last,'L',0,1)>15,'a clench')
 c.incoming=false c.receive.mmdhl_active()
 check(c.hooks.Think['MMDHL.ActiveHands']==nil and not hands.Holds(last) and yaw(last,'L',0,1)==0 and yaw(last,'R',1,2)==0,'off: every finger put back')
 check(c.errors==nil,c.errors)
end

function scenarios.driven()
 -- The fourth round's body (ADR 0310): the ragdoll that stands in is a simulated one. The game's physics moves it,
 -- the engine is told each tick where the game has it and says what motion each body is to have next.
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick local D=A.Drive
 w.set('mmdhl_active_ragdoll_leg_self_collision',1)
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(5,M.DMG.CLUB)) -- exercise the normal lead outside firearm recoil limiting
 local rag=w.created[1] local st=A.Driven()[rag]
 check(st and st.host==true and st.sync==true and w.hosted[st.id]==true,'the game\'s physics has the body')
 for i=0,17 do
  local p=rag.bodies[i]
  check(p.motion==true and p.collide==true and p.gravity==false,'body '..i..' is simulated, with no gravity of the game\'s')
  check(p.damping[1]==0 and p.damping[2]==0 and p.mass==2+i,'and no damping, at the engine\'s weight')
  check(p:HasGameFlag(32768)==(i==4 or i==5 or i==8 or i==9),'authored leg, forearm, hand and trunk contacts on body '..i)
 end
 check(rag.customCheck==true and rag.MMDHLHosted==true and rag.callbacks.PhysicsCollide~=nil,'its meetings are asked about and told')
 check(#w.parts==0 and st.set==nil,'no shapes: its own bodies collide')
 local centres=w.last('Centres') check(centres[2]==st.id and #centres[3]==54 and centres[3][1]==.5,'the engine knows where each body\'s weight is')
 -- A tick: the game's bodies to the engine, the step, and a motion for each body. Nothing is put in place.
 local placed={} for i=0,17 do placed[i]=rag.bodies[i].placed end
 rag.bodies[4].vel=Vector(7,8,9) rag.bodies[4].spin=Vector(4,5,6)
 tick()
 local sync=w.lastOf('Sync',st.id)
 check(#sync[3]==216 and sync[4]==1,'the engine takes the bodies')
 near(sync[3][4*12+7],7) near(sync[3][4*12+12],6,1e-6,'with how each moves')
 local lead=w.lastOf('Lead',st.id) check(lead[4]==.015 and lead[5]==nil,'and leads them to its own pose')
 for i=0,17 do
  local p=rag.bodies[i]
  check(p.placed==placed[i],'body '..i..' is not put anywhere')
  near(p.vel.x,10+i)
  near(p.vel.z,30)
  near(p.spin.y,2,1e-6,'each as the module says: '..i)
 end
 -- The head looks through the module's own motors, and nothing else is moved for it: turned past the module, with a push on
 -- the chest, it walked a character that was only touched 299 units.
 local motors=lead[10] check(st.neckActive and motors~=nil and #motors==5 and motors[1]==3 and motors[5]==1,'the head alone, by its own motor')
 check(w.called('Drive')==0 and w.called('Feel')==0,'no shapes to send or feel')
 -- One the module never saw gets no word, and one a tool froze stays frozen.
 w.neverSeen={[3]=true} rag.bodies[3].vel=Vector() rag.bodies[5]:EnableMotion(false) rag.bodies[5].vel=Vector()
 tick()
 check(rag.bodies[3].vel.x==0 and rag.bodies[5].vel.x==0 and rag.bodies[5].motion==false and rag.bodies[6].vel.x==16,'no word for those')
 w.neverSeen=nil rag.bodies[5]:EnableMotion(true)
 -- The game's own word for a bump (a crushing hit for every touch of the map) is not the character's.
 local bump=w.damage(30,M.DMG.CRUSH)
 check(w.hooks.EntityTakeDamage['MMDHL.Active'](rag,bump)==true and npc.health==35,'the game\'s word for a bump is refused')
 -- What a meeting does is worked out from the meeting: a crate that hits hard hurts, and the character is the
 -- engine's a while longer.
 local crate=w.prop(60,{pos=Vector(0,0,0)})
 local collide=rag.callbacks.PhysicsCollide
 w.advance(1) st.hitAt=nil
 collide(rag,{HitEntity=crate,HitObject=crate.phys,PhysObject=rag.bodies[2],TheirOldVelocity=Vector(250,0,0),TheirNewVelocity=Vector(100,0,0),Speed=250,HitPos=Vector(1,2,3)})
 check(#D.touches==1 and D.touches[1].index==2 and D.touches[1].world==false,'the meeting is kept for the tick')
 tick()
 check(#D.touches==0 and st.hitAt==w.now and npc.health<35 and npc.health>0,'hurt by it, and the engine\'s a while longer: '..npc.health)
 local hit=w.dealt[#w.dealt] check(bit.band(hit.kind,DMG_CRUSH)~=0 and hit.inflictor==crate,'as a crushing hit of the crate')
 -- Its own bodies meet each other all the time: nothing.
 collide(rag,{HitEntity=rag,PhysObject=rag.bodies[2],Speed=900,HitPos=Vector()}) check(#D.touches==0,'not itself')
 -- A long fall: the ground hurts by how fast a part met it, once a landing. (Whole again first.)
 npc.health=40
 local health=npc.health
 local world=w.entity('worldspawn',{world=true})
 collide(rag,{HitEntity=world,PhysObject=rag.bodies[2],Speed=300,OurOldVelocity=Vector(0,0,-300),HitPos=Vector()}) tick() check(npc.health==health,'a stumble is no fall')
 -- (A hand or a foot meets the ground at its own swing's speed: that is no fall either.)
 collide(rag,{HitEntity=world,PhysObject=rag.bodies[14],Speed=900,OurOldVelocity=Vector(0,0,-900),HitPos=Vector()}) tick() check(npc.health==health,'nor is a foot\'s swing')
 collide(rag,{HitEntity=world,PhysObject=rag.bodies[0],Speed=950,OurOldVelocity=Vector(0,0,-660),HitPos=Vector()})
 collide(rag,{HitEntity=world,PhysObject=rag.bodies[2],Speed=950,OurOldVelocity=Vector(0,0,-660),HitPos=Vector()})
 tick()
 near(npc.health,health-(660-M.FALL_SPEED)/(M.FALL_FATAL-M.FALL_SPEED)*40,1e-6,'a fall hurts once')
 check(bit.band(w.dealt[#w.dealt].kind,DMG_FALL)~=0,'as a fall')
 near(M.FallDamage(460,40,1),0) near(M.FallDamage(860,40,1),40) check(M.FallDamage(600,40,1)>10,'a body thrown at a wall at 600 is hurt') near(M.FallDamage(M.FALL_FATAL,40,.5),20,1e-6,'by the setting')
 -- Steady: its picture goes back to its animation. The engine no longer has its parts from the game's bodies, and
 -- the bodies are led to the blended pose.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(3) tick() w.steady(st)
 check(st.phase=='return' and st.sync==false and w.hosted[st.id]==false,'on its way back: '..tostring(st.phase))
 tick()
 check(w.lastOf('Sync',st.id)[4]==0 and type(w.lastOf('Lead',st.id)[5])=='table','led to the blended pose, only looked at')
 -- Hit on its way back: a fresh agent where the game has the body, and the game's bodies have the say again.
 rag.bodies[0].pos=Vector(11,22,133)
 local renews=w.called('Renew')
 rag:TakeDamageInfo(w.damage(1))
 check(st.phase=='react' and w.called('Renew')==renews+1 and st.sync==true and w.hosted[st.id]==true,'the engine again')
 near(w.last('Renew')[3][3],133,1e-6,'from where the game has the body')
 -- Down: a living driven body stays the engine's on the ground (the game's physics keeps it out of the floor) for
 -- its get-up wait, with half its health: it only lost its footing, so it lies as it fell.
 w.states[st.id]={[S.fallen]=1}
 local sends=w.called('Send')
 tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st.phase=='floor' and st.id and st.host==true and st.sync==true,'on the ground, still the engine\'s: '..tostring(st.phase))
 near(st.floorFor,M.GetUpWait(2,npc.health/40,.5),1e-6,'for its get-up wait')
 check(w.called('Send')>=sends and st.floorMotion,'the floor owns the torso pose')
 check(rag.bodies[0].gravity==true and rag.bodies[0].motion==true and rag.callbacks.PhysicsCollide~=nil,'the game\'s physics moves it still')
 -- Then it gets up by the engine's clip: the engine moves by itself, the game's bodies are led to where the clip
 -- has them.
 w.getUp={3.3,0}
 w.advance(st.floorFor+.01) tick()
 check(st.phase=='rise' and st.clip==true and st.host==true and st.sync==false,'getting up: '..tostring(st.phase))
 w.states[st.id]={[S.rising]=1} tick()
 check(w.lastOf('Sync',st.id)[4]==0 and type(w.lastOf('Lead',st.id)[5])=='table','led to the grounded clip, only looked at')
 -- On its feet: a fresh agent, the picture goes to its pose, and then the game's bodies have the say again.
 w.states[st.id]={[S.rising]=2} w.advance(3.3) tick()
 check(st.phase=='react' and st.sync==false and st.syncAt~=nil and st.blendAt~=nil,'on its feet, the picture on its way')
 tick() check(type(w.lastOf('Lead',st.id)[5])=='table','led to the blended pose')
 w.advance(st.blendFor+.02) tick() tick()
 check(st.sync==true and w.hosted[st.id]==true and w.lastOf('Sync',st.id)[4]==1 and w.lastOf('Lead',st.id)[5]==nil,'the game\'s bodies have the say again')
 -- Killed: it plays out its fall and is let go as the game's own.
 rag:TakeDamageInfo(w.damage(500))
 check(npc.dead and st.kind=='corpse' and st.phase=='limp' and st.host==true,'its corpse, still the engine\'s')
 -- (Its muscles give way over a moment; the engine has no word on it, so it is its own motion that says it lies.)
 tick() check(w.paused[st.id]==true and st.muscle.kind=='die','dying by its own muscles')
 for i=0,17 do rag.bodies[i].vel=Vector() end
 w.advance(1.2) tick()
 check(A.Driven()[rag]==nil and rag.bodies[0].gravity==true and rag.bodies[0].mass==1 and rag.MMDHLHosted==nil,'let go as it was')
 -- A get-up something is in the way of (a body kept from where the clip has it): it lies down again, as the game's
 -- own ragdoll, as it was, and tries later.
 local n2=w.char({asset='asset',health=40,full=40,pos=Vector(300,0,0)})
 n2:TakeDamageInfo(w.damage(2))
 local rag2=w.created[2] local st2=A.Driven()[rag2]
 w.states[st2.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick() check(st2.phase=='floor','the second is down')
 w.advance(st2.floorFor+.01) tick() check(st2.phase=='rise' and st2.clip==true,'and gets up')
 w.states[st2.id]={[S.rising]=1}
 -- (What it is kept lower for a moment is nothing in its way; the made-up clip stands far over where the made-up body lies.)
 w.syncFar=M.RISE_BLOCKED+1
 tick() check((st2.riseDown or 0)>1 and st2.phase=='rise' and st2.blockedAt==nil,'kept lower, not kept back: '..tostring(st2.riseDown)) st2.riseZ=1e6
 tick() check(st2.phase=='rise' and st2.blockedAt==w.now and st2.riseDown==nil,'something is in its way')
 -- (In the first moments it may be a leg that is still under it: that gets somewhat longer.)
 w.advance(M.RISE_BLOCKED_FOR+.01) tick() check(st2.phase=='rise','a leg may still come out: '..st2.phase)
 w.advance(M.RISE_BLOCKED_FOR*1.6+.01) tick()
 check(st2.phase=='down' and st2.id==nil and st2.host==nil and st2.riseTries==1 and w.called('GetUpStop')==1,'it lies down again: '..tostring(st2.phase))
 for i=0,17 do
  local p=rag2.bodies[i]
  check(p.gravity==true and p.mass==1 and p.damping[1]==.1 and p.damping[2]==1.5 and not p:HasGameFlag(32768),'body '..i..' is the game\'s own again, as it was')
 end
 check(rag2.customCheck==false and rag2.MMDHLHosted==nil and rag2.callbacks.PhysicsCollide~=nil,'its loose body still reports landings')
 w.syncFar=nil
 for i=0,17 do rag2.bodies[i].vel=Vector() end
 check(st2.stuckAt and math.abs(st2.stuckAt[1]-rag2.bodies[0].pos.x)<1,'where it was stopped is kept') st2.stuckAt=nil
 tick() w.advance(st2.getup+.01) tick()
 check(st2.phase=='rise' and st2.host==true and rag2.bodies[0].gravity==false,'and tries again later: '..tostring(st2.phase))
 rag2:Remove()
 -- A ragdoll brought to life is driven the same way, and put back as it was when the switch goes off.
 local doll=w.ragdoll({pos=Vector(500,0,0)})
 check(A.Wake(doll,NULL)==true,'brought to life')
 local ds=A.Driven()[doll]
 check(ds.host==true and doll.bodies[0].gravity==false and #w.parts==0,'driven, without shapes')
 w.set('mmdhl_active_ragdoll',0)
 check(doll.bodies[0].gravity==true and doll.bodies[0].mass==1 and doll.MMDHLHosted==nil and next(A.Driven())==nil,'off: as it was')
 check(w.errors==nil,w.errors)
 -- The module of the third round has no word for it: the switch says so and stays off.
 local old=game('server',true,{third=true})
 old.set('mmdhl_active_ragdoll',1)
 check(old.M.active==false and old.globals.MMDHLActiveStatus:find('older',1,true),'an older module is refused')
end

function scenarios.lasting()
 -- Round four's lasting states (ADR 0310): a character lingers in the engine's hands, a hurt limb is weak for good,
 -- one that went down hurt is busy with itself on the ground, one too badly hurt stays down, rests and stirs; the
 -- physics gun holds a driven body by the body the game's physics moves; in deep water it swims.
 near(M.Linger(5,0,1),2.5) near(M.Linger(5,20,1),5) near(M.Linger(5,40,.2),13.5) near(M.Linger(5,80,0),15,1e-6,'no more than three times') near(M.Linger(0,40,.2),0)
 near(M.WoundHold(2.5),3) near(M.WoundHold(10),9.2) near(M.WoundHold(60),25,1e-6,'the hand on the wound')
 near(M.Injure(0,5,40),.1875) near(M.Injure(0,1,40),.15) near(M.Injure(0,30,40),.35) check(M.Injure(0,12,40)<M.LEG_OUT and M.Injure(M.Injure(0,12,40),12,40)>=M.LEG_OUT,'a leg carries a citizen after one pistol shot, not after two') near(M.Injure(.6,30,40),.8,1e-6,'a limb is never wholly dead')
 check(M.LegsOut({ll=.7}) and M.LegsOut({lr=.8}) and not M.LegsOut({ll=.5,ul=.8}) and not M.LegsOut(nil),'a leg that does not carry')
 check(M.LIMB_OF_BODY[7]=='ul' and M.LIMB_OF_BODY[11]=='ur' and M.LIMB_OF_BODY[13]=='ll' and M.LIMB_OF_BODY[17]=='lr' and M.LIMB_OF_BODY[2]==nil,'the limbs')
 near(M.FloorTime(3,false,false,.5),3) near(M.FloorTime(3,true,false,.5),7.5) near(M.FloorTime(3,true,true,.5),10) near(M.RestTime(.5),7,1e-6,'the ground\'s times')
 local o={settle=.7,least=.8,rise=6,limp=12,quiet=.4,down=.3}
 local steady,fallen=state({balancing=1,settled=1}),state({fallen=1})
 local d={kind='npc',phase='react',born=0,hitAt=10,upright=1,linger=5}
 check(M.Decide(d,steady,12,o)==nil and M.Decide(d,steady,15.1,o)=='handback','handed back when it has lingered')
 d.stay=true check(M.Decide(d,steady,30,o)==nil,'not at all with a leg that does not carry it') d.stay=nil
 d.swim={} check(M.Decide(d,steady,30,o)==nil and M.Decide(d,fallen,30,o)==nil,'in deep water it is neither handed back nor lies down') d.swim=nil
 local f={kind='npc',phase='floor',born=0,phaseAt=10,floorFor=4,upright=.1}
 check(M.Decide(f,fallen,13,o)==nil and M.Decide(f,fallen,14.1,o)=='floor_done','busy on the ground for its time')
 f.held=true check(M.Decide(f,fallen,20,o)==nil,'not while the gun has it')

 local w=game('server',true,{drive=true,linger=5,limbs=true})
 -- Exercise the pre-exhaustion carry and re-standing transitions even after a long simulated wait.
 w.set('mmdhl_active_ragdoll_fatigue_time',0)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick local D=A.Drive
 local function sent(id,text,from) for k=(from or 0)+1,#w.calls do local c=w.calls[k] if c[1]=='Send' and c[2]==id and tostring(c[3]):find(text,1,true) then return c[3] end end end
 -- A shot: it lingers, a hand on the wound; the hit was in its right leg (the made-up hit's place is by a foot).
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 local c=A.Characters()[npc]
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1] local st=A.Driven()[rag]
 near(st.linger,M.Linger(5,5,35/40),1e-6,'it lingers by the hit and by what it has left')
 -- (The hit's look's turns between the wound and the one who hit it are told after it, ADR 0330.)
 local over for i=#w.calls,1,-1 do local c=w.calls[i] if c[1]=='Override' and c[2]==st.id and c[4]=='grabHoldTime' then over=c break end end
 check(over and over[3]=='shot' and over[4]=='grabHoldTime','its hand stays on the wound') near(over[5],M.WoundHold(st.linger))
 check(st.wound==10,'where it was hit')
 near(c.hurt.lr,M.Injure(0,5,40),1e-6,'its right leg is hurt') check(st.hurt==c.hurt,'(a living character\'s limbs are its own record\'s)')
 tick()
 check(sent(st.id,string.format('injury mask=lr amount=%.2f',M.Injure(0,5,40))),'the engine is told')
 local told=#w.calls
 tick() check(not sent(st.id,'injury',told),'not every tick') w.advance(A.HURT_EVERY+.01) tick() check(sent(st.id,'injury mask=lr',told),'but again in a while')
 -- Steady on its feet: it stays the engine's until it has lingered, and goes back then.
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(1.5) tick() w.steady(st)
 check(st.phase=='react','it lingers: '..tostring(st.phase))
 w.advance(st.linger) tick() w.steady(st)
 check(st.phase=='return','then its picture goes back')
 w.advance(st.returnFor+.01) tick() check(not A.Waiting(npc),'handed back') w.advance(.4)
 -- Its leg stays hurt: the next takeover finds it so, and two more hits there are more than it carries.
 local was=c.hurt.lr
 npc:TakeDamageInfo(w.damage(8))
 local rag2=w.created[2] st=A.Driven()[rag2]
 near(st.hurt.lr,M.Injure(was,8,40),1e-6,'hurt as it was left, and more')
 check(st.hurt.lr<M.LEG_OUT,'it still carries it')
 rag2:TakeDamageInfo(w.damage(8))
 near(c.hurt.lr,M.Injure(M.Injure(was,8,40),8,40)) tick() check(st.stay==true,'a leg that does not carry it')
 w.states[st.id]={[S.balancing]=1,[S.settled]=1}
 w.advance(60) tick() w.steady(st) check(st.phase=='react' and A.Waiting(npc),'it is not handed back to an animation that walks')
 -- It goes down, and stays down: busy with itself for a spell, its hand at the wound.
 local low={} for i=0,17 do local k=i*6 low[k+1],low[k+2],low[k+3],low[k+4],low[k+5],low[k+6]=5+i,6,2+i*.1,1,2,3 end
 w.poseAt=low
 w.states[st.id]={[S.fallen]=1}
 local before=#w.calls
 tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st.phase=='floor' and st.host==true,'on the ground: '..tostring(st.phase))
 near(st.floorFor,M.FloorTime(0,true,true,.5),1e-6,'for a spell')
 check(st.floorMotion and st.muscle and st.muscle.kind=='lie' and w.paused[st.id]==true and not sent(st.id,'injuredOnGround',before),'local limb motion without a whole-body roll')
 local shots=w.called('Shot')
 rag2:TakeDamageInfo(w.damage(1))
 check(st.phase=='floor' and st.faceCue and w.called('Shot')==shots,'a hit on the floor has a face and a local writhe')
 w.advance(M.STIR+.01) tick()
 check(st.phase=='floor','the same resting character')
 -- The spell over, it rests as the game's own ragdoll (its place among the driven bodies is free), and stirs again.
 w.advance(st.floorFor+.01) tick()
 check(st.phase=='down' and st.id==nil and st.host==nil and st.stir==true,'it rests: '..tostring(st.phase))
 near(st.getup,M.RestTime(.5),1e-6,'for a while')
 check(rag2.bodies[0].gravity==true and rag2.bodies[0].mass==1,'the game\'s own meanwhile')
 for i=0,17 do rag2.bodies[i].vel=Vector() end
 local spawns=w.called('Spawn')
 tick() w.advance(st.getup+.01) tick()
 check(st.phase=='floor' and st.id and st.host==true and w.called('Spawn')==spawns+1 and w.called('GetUp')==0,'it stirs, and does not get up: '..tostring(st.phase))
 -- (The hit as it lay was in the same leg: as weak as a limb gets.)
 before=#w.calls tick() check(sent(st.id,'injury mask=lr amount=0.80',before),'the fresh agent is told of its leg')
 -- Killed where it lies.
 rag2:TakeDamageInfo(w.damage(500))
 check(npc.dead and st.kind=='corpse' and st.phase=='limp','killed where it lay')
 for i=0,17 do rag2.bodies[i].vel=Vector() end
 tick() w.advance(1.2) tick() check(A.Driven()[rag2]==nil,'its corpse is let go')
 w.poseAt=nil
 w.advance(1)

 -- Badly hurt (under the wounded share of its health): it stays down too; one that went down merely hurt gets up.
 local n3=w.char({asset='asset',health=40,full=40,pos=Vector(300,0,0)})
 local d3=w.damage(34) d3.position=Vector(300,0,60)
 n3:TakeDamageInfo(d3)
 local rag3=w.created[3] local st3=A.Driven()[rag3]
 check(n3.health==6 and next(st3.hurt)==nil,'a hit in the trunk hurts no limb')
 w.poseAt=low
 w.states[st3.id]={[S.fallen]=1}
 tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st3.phase=='floor' and st3.floorMotion and st3.muscle and st3.muscle.kind=='lie' and st3.muscle.stays==true,'down, hurt')
 near(st3.floorFor,10,1e-6,'and it stays down')
 n3.health=12 w.advance(st3.floorFor+.01)
 w.getUp={3.3,0}
 tick() check(st3.phase=='rise','with more of its health it gets up: '..tostring(st3.phase))
 rag3:Remove() w.poseAt=nil w.getUp=nil

 -- The physics gun and a driven body. The game's physics holds the point aimed at on the beam's end; a character
 -- on its feet keeps its balance meanwhile.
 near(M.GunRise(3,6),0) near(M.GunRise(-6,6),0) near(M.GunRise(10,6),4) near(M.GunRise(-10,6),-4,1e-6,'the beam\'s rise, less the band')
 local n4=w.char({asset='asset',health=40,full=40,pos=Vector(600,0,0)})
 -- (The made-up pose rises an inch a step; what follows this part counts on where it was.)
 local steps4=w.steps
 local gun=w.entity('weapon_physgun')
 local ply=w.player({pos=Vector(500,0,0),aim=Vector(1,0,0),weapon=gun})
 ply.trace={Entity=n4,HitPos=Vector(600,0,36)}
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,n4)==false,'the gun does not take the NPC itself')
 local rag4=w.created[4] local st4=A.Driven()[rag4]
 local d4=st4 and st4.drag
 check(st4 and st4.held==true and d4.ply==ply and d4.grab==2 and d4.body==2 and d4.stand==true,'taken on its feet, it is held by the body aimed at, and stands')
 check(d4.most==A.GUN_STAND_MOST,'at a pace it has a chance at')
 -- (The made-up module's 18 weights are 2 to 19: 189 in all.)
 near(rag4.bodies[2].mass,189*D.GRIP_SHARE,1e-6,'the body the gun has weighs a share of the character') check(st4.grip and st4.grip.body==2 and st4.grip.mass==4,'(and what it weighed is kept)')
 check(not st4.muscle and not sent(st4.id,'stopAllBehaviours') and w.called('Drag')==0 and st4.carried==nil,'it keeps its balance: nothing of the engine\'s is stopped, and there is no spring')
 check(d4.free==true and d4.z0==nil,'up and down it is the engine\'s from the start')
 -- A pose on its feet: the hips at standing height over the ground, the head over them.
 local standing=st4.bind.hips+st4.bind.ankle
 local function posed(share,lean)
  local p={}
  for i=0,17 do local k=i*6 p[k+1],p[k+2],p[k+3],p[k+4],p[k+5],p[k+6]=600,0,standing*share,0,0,0 end
  p[3*6+1],p[3*6+3]=600+(lean or 0),standing*share+30
  -- The suspended drive samples Source. Give those physical hips and head the fixture pose too.
  for _,i in ipairs({0,3}) do rag4.bodies[i].pos=Vector(p[i*6+1],p[i*6+2],p[i*6+3]) end
  for _,i in ipairs({14,17}) do rag4.bodies[i].pos.z=share==1 and 3 or 24 end
  return p
 end
 w.poseAt=posed(1)
 local held=rag4.bodies[2]
 local eye=ply:EyePos()
 local function aimAt(x,y,z) ply.aim=(Vector(x,y,z)-eye):GetNormalized() end
 -- Held still: the first tick has the beam's height the point's rise is counted from. Along the ground the point
 -- stays where it is; up and down it has the engine's word (the made-up module sends each body at 30 upward).
 ply.keys[IN_ATTACK]=true
 w.states[st4.id]={[S.balancing]=1,[S.settled]=1}
 aimAt(600,0,36)
 tick()
 near(d4.z0,36,1e-6,'the beam\'s height when the gun took it')
 near(st4.upright,1,.01,'(standing)') check(st4.trunk>.99,'(upright)')
 local point=Vector(600,0,36)
 tick()
 near(held.vel.x,0,1e-6,'held still, the point stays where it is') near(held.vel.y,0,1e-6) near(held.vel.z,rag4.bodies[0].vel.z,1e-6,'up and down as the engine has it')
 near(rag4.bodies[5].vel.x,15,1e-6,'the other bodies have the engine\'s word')
 near(held.vel.z,30,1e-6,'a level beam leaves the native vertical step intact')
 -- Along the ground the point goes with the beam's end, at the hold's rate.
 aimAt(600,3,36) tick()
 local beam=eye+ply.aim*d4.reach
 check(math.abs(beam.y-3)<.01 and math.abs(beam.x-600)<.1,'(the beam\'s end three inches aside)')
 local at=held:LocalToWorld(d4.at)
 local x,y,z,wq=M.AngleQuat(held.ang.p,held.ang.y,held.ang.r)
 local omega=Vector(M.QRot(x,y,z,wq,held.spin.x,held.spin.y,held.spin.z))*math.pi/180
 local atVelocity=held.vel+omega:Cross(at-held:LocalToWorld(held:GetMassCenter()))
 near(atVelocity.y,beam.y*D.HOLD_RATE,1e-4,'the clicked point tracks the beam as its limb turns')
 near(atVelocity.x,(beam.x-600)*D.HOLD_RATE,1e-4) near(held.vel.z,rag4.bodies[0].vel.z,1e-4,'up and down the engine\'s')
 check(held.spin:Length()>0,'a camera turn rotates the selected limb')
 -- Up and down only by what the beam's end is raised or lowered beyond the band.
 local band=math.max(A.GUN_BAND,d4.reach*A.GUN_BAND_REACH)
 aimAt(600,0,36+band-1) tick() near(held.vel.z,rag4.bodies[0].vel.z,1e-4,'a beam\'s end that rises a little does not lift it') check(d4.free==true,'(free)')
 aimAt(600,0,36-band+1) tick() near(held.vel.z,rag4.bodies[0].vel.z,1e-4,'nor does one that dips press it down')
 aimAt(600,0,36+band+8) tick() beam=eye+ply.aim*d4.reach
 check(d4.free==nil and d4.zAt==36,'beyond the band: from where the point is')
 near(held.vel.z,(beam.z-36-band)*D.HOLD_RATE,1e-4,'raised beyond the band, the point goes up by what is over it') check(held.vel.z>6*D.HOLD_RATE,'(by some inches)')
 aimAt(600,0,36-band-8) tick() beam=eye+ply.aim*d4.reach
 near(held.vel.z,(beam.z-36+band)*D.HOLD_RATE,1e-4,'and lowered, down') check(held.vel.z<-6*D.HOLD_RATE,'(as far)')
 aimAt(600,0,36) tick() check(d4.free==true and d4.zAt==nil,'back within the band: the engine\'s again') near(held.vel.z,rag4.bodies[0].vel.z,1e-4)
 -- Far off at once: no faster than a character on its feet is drawn.
 -- (The beam turned a quarter about the player: its end as high as it was, 140 units from the point.)
 ply.aim=Vector(0,100,-24):GetNormalized()
 tick()
 local to=eye+ply.aim*d4.reach
 check(M.GunRise(to.z-36,band)==0,'(at the height it was taken at)')
 local want=Vector(to.x-point.x,to.y-point.y,0)*D.HOLD_RATE
 check(want:Length()>A.GUN_STAND_MOST*2,'(far)')
 want:Mul(A.GUN_STAND_MOST/want:Length())
 local planar=Vector(held.vel.x,held.vel.y,0)
 near(planar:Length(),A.GUN_STAND_MOST,1e-4,'standing translation stays capped during the turn')
 check(planar:GetNormalized():Dot(want:GetNormalized())>.999,'the grip follows the beam')
 near(held.vel.z,rag4.bodies[0].vel.z,1e-4)
 -- (And a beam's end a little higher, within the band, takes nothing off that pace along the ground.)
 ply.aim=Vector(0,100,-19):GetNormalized() tick()
 to=eye+ply.aim*d4.reach
 check(to.z>40 and M.GunRise(to.z-36,band)==0 and d4.free==true,'(higher, within the band)')
 near(math.sqrt(held.vel.x^2+held.vel.y^2),A.GUN_STAND_MOST,1e-4,'the pace along the ground') near(held.vel.z,rag4.bodies[0].vel.z,1e-4)
 w.advance(30) tick() check(st4.phase=='react' and A.Waiting(n4) and st4.drag==d4 and d4.stand==true,'held for half a minute it stands, and is not handed back')
 check(not st4.muscle and w.called('Drag')==0,'still on its feet')
 -- The gun's other button freezes the body it has; a reload lets it go, and it stands on.
 ply.keys[IN_ATTACK2]=true tick()
 check(st4.drag==nil and st4.tie~=nil and st4.held==true and st4.frozen==2 and held.motion==false,'tied: the body the gun had is frozen where it is')
 -- (The beam is still on it and the trigger still held: that does not take it again, or a tie would last a tick.)
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==false and st4.tie~=nil and st4.drag==nil and st4.tiedBy==ply,'the trigger that is still held does not take it again')
 tick() check(st4.tiedBy==ply,'for as long as it is held')
 ply.keys[IN_ATTACK2]=nil ply.keys[IN_ATTACK]=nil held.vel=Vector() tick()
 check(st4.tiedBy==nil and st4.tie~=nil and held.vel.x==0 and held.motion==false,'let go, the trigger may take it again; it stays tied meanwhile')
 ply.trace={Entity=rag4,HitPos=Vector()}
 w.hooks.OnPhysgunReload['MMDHL.Active'](gun,ply)
 check(held.motion==true and st4.frozen==nil and st4.held==nil and st4.tie==nil and not sent(st4.id,'carried'),'a reload lets it go: it was never carried')
 check(held.mass==4 and st4.grip==nil,'and it weighs what it did')
 -- A pelvis pickup keeps the actual selected bone and uses the same angular target as any other limb.
 ply.trace={Entity=rag4,HitPos=Vector(rag4.bodies[0].pos)} ply.aim=Vector(1,0,0)
 ply.keys[IN_ATTACK]=true
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==false and st4.drag.grab==0 and st4.drag.body==0 and st4.drag.stand==true,'taken by its hips on its feet')
 near((rag4.bodies[0].pos+st4.drag.at):Distance(rag4.bodies[0].pos),0,1e-6,'at the very point')
 near(rag4.bodies[0].mass,189*D.GRIP_SHARE,1e-6,'the pelvis bears the weight') check(rag4.bodies[1].mass==3,'the spine keeps its own weight')
 ply.keys[IN_ATTACK]=nil tick()
 -- Taken by a hand: the hand is where the beam's end is, in height too, and the body stands under it.
 ply.trace={Entity=rag4,HitPos=Vector(rag4.bodies[7].pos)} ply.keys[IN_ATTACK]=true
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==false and st4.drag.body==7 and st4.drag.stand==true and st4.drag.free==true,'taken by a hand, on its feet: by the hand itself')
 near(rag4.bodies[7].mass,189*D.GRIP_SHARE,1e-6,'the hand weighs the share') check(rag4.bodies[1].mass==3,'and the body before it its own again')
 ply.keys[IN_ATTACK]=nil tick()
 -- Taken again and drawn off its feet: fallen for a moment, it is carried, and hangs from the body the gun has.
 ply.trace={Entity=rag4,HitPos=Vector(600,0,36)} ply.aim=Vector(1,0,0)
 held.pos=Vector(600,0,36)-d4.at
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==false and st4.drag and st4.drag.stand==true and st4.drag.body==2,'taken again on its feet')
 d4=st4.drag
 ply.keys[IN_ATTACK]=true;tick() -- establish the level beam before lifting it
 ply.aim=Vector(0,0,1)
 w.states[st4.id]={[S.fallen]=1}
 tick() check(d4.stand==true and d4.offAt~=nil,'off its feet: not carried at once')
 w.states[st4.id]={[S.balancing]=1} tick() check(d4.offAt==nil,'(on them again in time, it keeps its balance)')
 w.states[st4.id]={[S.fallen]=1} tick()
 local before4=#w.calls w.renewed4=w.called('Renew')
 w.advance(A.GUN_OFF+.01) tick()
 check(d4.stand==nil and d4.body==2 and st4.drag==d4 and st4.held==true and st4.carried==true and d4.free==nil,'off its feet for a moment: carried, up and down too')
 check(sent(st4.id,'stopAllBehaviours',before4) and st4.muscle.kind=='held' and w.paused[st4.id]==true,'off its feet it is its own muscles\', the engine rests')
 -- (It hangs low, where it could not stand, for what follows.)
 w.poseAt=posed(.3)
 -- The point is drawn no faster than before until it has caught up with the beam's end: it is not whipped there as
 -- the character goes limp. From then on the hold's own pace, and the beam's end as it is, up and down too.
 tick() check(d4.most==A.GUN_STAND_MOST and d4.easeAt~=nil,'at first no faster than before')
 to=eye+Vector(0,0,1)*d4.reach
 want=(to-(held.pos+d4.at))*D.HOLD_RATE
 check(want:Length()>D.HOLD_MOST,'(the beam\'s end is far)')
 local load=0 for i=0,17 do load=load+rag4.bodies[i]:GetMass() end
 load=load/held:GetMass()
 local compensation=Vector(0,0,600*.015*load)
 check((held.vel-compensation):Length()<=A.GUN_STAND_MOST+.001 and held.vel:Dot(want)>0,'bounded hold plus the weight carried by the pivot')
 w.advance(A.GUN_EASE/2) tick() check(d4.most==A.GUN_STAND_MOST,'while catching up')
 local far4=held.pos
 held.pos=to-d4.at+Vector(0,0,A.GUN_CAUGHT-1) tick() check(d4.most==nil and d4.easeAt==nil,'caught the beam')
 local was=held:GetVelocity()
 held.pos=far4 tick()
 -- (And but for what its own kicks push the chest.)
 check((held.vel-was-compensation):Length()<=1200*.015*load+1 and (held.vel-compensation):Length()<=360.001,'bounded carrying acceleration after accounting for gravity')
 near(rag4.bodies[5].vel.x,15,1.5,'linear motion remains with the game, but for what its own arm does')
 w.advance(30) tick() check(st4.phase=='react' and A.Waiting(n4) and st4.drag==d4 and d4.body==2 and d4.stand==nil and w.called('Renew')==w.renewed4,'carried, it is neither handed back nor does it lie down, nor stand where it cannot')
 -- Set down so that it could stand, and held there: a fresh agent on its feet, and it keeps its balance again.
 -- (How it moves is read from its own bodies now, the engine being at rest.)
 for i=0,17 do rag4.bodies[i].vel=Vector() end
 w.poseAt=posed(1) tick()
 check(st4.speed<M.SLOW and st4.upright<=A.GUN_STAND_HIGH and st4.upright>=A.GUN_STAND_LOW,'(where it could stand)')
 local renews=w.called('Renew')
 tick() check(d4.onAt~=nil and w.called('Renew')==renews,'not at once')
 before4=#w.calls
 w.advance(A.GUN_ON+.01) tick()
 local again=st4.drag
 check(w.called('Renew')==renews+1 and again==d4 and again.stand==true and again.body==2 and again.grab==2 and st4.held==true,'it finds its feet, and the gun still has it')
 check(again.most==A.GUN_STAND_MOST and again.at==d4.at and again.stoodAt~=nil and again.free==true and again.z0==nil,'by the same point, at the pace of one on its feet, the beam\'s height counted anew')
 check(not st4.muscle and not w.paused[st4.id] and w.lastOf('Balance',st4.id) and st4.carried==nil and w.called('Drag')==0,'no longer carried: it balances')
 tick() near(again.z0,to.z,1e-6,'from where the beam\'s end is now')
 -- It does not keep its feet (twice): carried until the gun lets go.
 for try=1,A.GUN_TRIES do
  -- The native fallen flag can flicker during a step. Lift the actual soles and hip, then let the support grace expire.
  for i=0,17 do rag4.bodies[i].pos.z=rag4.bodies[i].pos.z+60 end
  w.states[st4.id]={[S.fallen]=1}
  w.advance(A.GUN_OFF+.1) tick() w.advance(A.GUN_OFF+.01) tick()
  check(st4.drag.stand==nil and st4.drag.failed==try,'it fell again at once: carried ('..try..')')
  for i=0,17 do rag4.bodies[i].pos.z=rag4.bodies[i].pos.z-60 end
  w.states[st4.id]={[S.balancing]=1}
  w.advance(A.GUN_AGAIN+.01) tick() w.advance(A.GUN_ON+.01) tick()
  check((st4.drag.stand==true)==(try<A.GUN_TRIES),try<A.GUN_TRIES and 'set on its feet once more' or 'and no more: it is carried')
 end
 -- (Behind the beam's end for too long, the hold's own pace all the same.)
 check(st4.drag.most==A.GUN_STAND_MOST,'(still catching up)')
 w.advance(A.GUN_EASE+.01) tick() check(st4.drag.most==nil,'after a while the hold\'s own pace, caught up or not')
 -- Let go where it could stand: it finds its feet; where it could not: it breaks its fall.
 renews=w.called('Renew')
 ply.keys[IN_ATTACK]=nil tick()
 check(st4.drag==nil and st4.held==nil and w.called('Renew')==renews+1 and st4.phase=='react','let go on its feet, it stands')
 w.poseAt=posed(.3)
 w.states[st4.id]={[S.fallen]=1}
 st4.steadyUntil=nil
 tick()
 ply.keys[IN_ATTACK]=true
 ply.trace={Entity=rag4,HitPos=Vector(600,0,36)}
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)
 check(st4.drag and st4.drag.body==2 and st4.drag.stand==nil and st4.drag.most==nil and st4.carried==true,'one that is down is carried from the start, at the hold\'s own pace')
 tick() renews,before4=w.called('Renew'),#w.calls
 local falls=w.called('CatchFall')
 ply.keys[IN_ATTACK]=nil tick()
 -- (A fresh agent, from how it hung: the one it had knows the place it was picked up at.)
 check(st4.drag==nil and w.called('Renew')==renews+1 and w.called('CatchFall')==falls+1 and not st4.muscle and not w.paused[st4.id],'let go off its feet, it breaks its fall')
 -- One that is down, taken by its hips, is carried by them.
 ply.keys[IN_ATTACK]=true ply.trace={Entity=rag4,HitPos=Vector(rag4.bodies[0].pos)}
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)
 check(st4.drag.grab==0 and st4.drag.body==0 and st4.drag.stand==nil and st4.carried==true,'down, taken by its hips: carried by its pelvis')
 near(rag4.bodies[0].mass,189*D.GRIP_SHARE,1e-6,'which weighs the share')
 ply.keys[IN_ATTACK]=nil tick()
 -- The gun's other button freezes a carried body's held body too; a reload lets it go.
 ply.keys[IN_ATTACK]=true ply.trace={Entity=rag4,HitPos=Vector(600,0,36)}
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4) tick()
 ply.keys[IN_ATTACK2]=true tick()
 check(held.motion==false and st4.frozen==2 and st4.drag==nil and st4.tie~=nil and st4.held==true and st4.carried==true,'frozen where it is')
 ply.keys[IN_ATTACK2]=nil ply.keys[IN_ATTACK]=nil held.vel=Vector() tick()
 check(held.vel.x==0 and held.motion==false,'and left there')
 ply.trace={Entity=rag4,HitPos=Vector()}
 before4=#w.calls
 w.hooks.OnPhysgunReload['MMDHL.Active'](gun,ply)
 check(held.motion==true and st4.frozen==nil and st4.held==nil and not st4.muscle and not w.paused[st4.id],'a reload lets it go')
 -- Lifted: a character whose hips are over where its feet reach the ground is carried, though the engine has it
 -- balancing.
 w.poseAt=posed(1) w.states[st4.id]={[S.balancing]=1}
 tick()
 ply.trace={Entity=rag4,HitPos=Vector(600,0,36)} ply.keys[IN_ATTACK]=true
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)
 check(st4.drag.stand==true,'on its feet again: it keeps its balance')
 -- (A living character stands a little higher than its bind pose, by the lift of its ground and the engine's
 -- stance: at 1.17 it is on its feet.)
 w.poseAt=posed(1.17)
 tick() w.advance(A.GUN_OFF+.01) tick()
 check(st4.drag.stand==true and st4.carried==nil,'standing as a living character stands: on its feet')
 w.poseAt=posed(A.GUN_LIFTED+.05)
 tick() w.advance(A.GUN_OFF+.01) tick()
 check(st4.drag.body==2 and st4.drag.stand==nil and st4.carried==true,'lifted off its feet: carried')
 ply.keys[IN_ATTACK]=nil tick()
 -- A body that dies in the gun's hold hangs from the beam until the trigger is let go of or its strength is gone; it is told
 -- nothing, held or let go: a dead body does not look for its feet.
 w.poseAt=posed(.3) w.states[st4.id]={[S.fallen]=1} tick()
 ply.keys[IN_ATTACK]=true
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4) tick()
 check(st4.drag and st4.drag.body==2 and st4.carried==true,'down, it is carried')
 before4=#w.calls
 local balances,breaks=w.called('Balance'),w.called('CatchFall')
 rag4:TakeDamageInfo(w.damage(500))
 check(n4.dead and st4.phase=='limp' and st4.drag and st4.drag.body==2 and st4.carried==nil,'killed in the gun\'s hold: it hangs from the beam')
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==false,'which the game\'s own gun leaves alone')
 ply.keys[IN_ATTACK]=nil tick() check(st4.phase=='limp' and st4.drag==nil and st4.held==nil and rag4.bodies[0].gravity==true,'let go of: it falls, dying')
 ply.keys[IN_ATTACK]=true
 check(w.called('Balance')==balances and w.called('CatchFall')==breaks,'and its dying is not stopped for a balance')
 before4=#w.calls
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==nil and not A.Driven()[rag4],
  'the game\'s own gun takes it as a corpse')
 check(not sent(st4.id,'carried',before4),'a corpse is never rebalanced')
 ply.keys[IN_ATTACK]=nil
 w.poseAt=nil
 -- With the setting at 0 the gun is the game's own: a driven body is a ragdoll it can take.
 w.set('mmdhl_active_ragdoll_physgun',0)
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag4)==nil,'the game\'s own gun')
 w.set('mmdhl_active_ragdoll_physgun',1)
 w.steps=steps4
 rag4:Remove()
 -- A character the gun takes as it crouches (an NPC that picks a weapon up) is not carried for that: it stands up
 -- first.
 local n7=w.char({asset='asset',health=40,full=40,pos=Vector(600,600,0)})
 ply.trace={Entity=n7,HitPos=Vector(600,600,36)} ply.keys[IN_ATTACK]=true ply.aim=Vector(1,0,0)
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,n7)
 local rag7=w.created[#w.created] local st7=A.Driven()[rag7]
 check(st7 and st7.drag and st7.drag.stand==true,'taken by the gun')
 w.poseAt=posed(.5) w.states[st7.id]={[S.balancing]=1}
 tick() w.advance(A.GUN_OFF+.01) tick()
 check(st7.drag.stand==true and st7.carried==nil,'low on its legs in its first moment: not carried for that')
 w.advance(A.GUN_GRACE) tick() w.advance(A.GUN_OFF+.01) tick()
 check(st7.drag.stand==nil and st7.carried==true,'still down there a moment later: carried')
 ply.keys[IN_ATTACK]=nil tick()
 w.poseAt=nil
 w.steps=steps4
 rag7:Remove()
 -- (What follows counts the bodies made.)
 w.created[#w.created]=nil

 -- Deep water: it floats, treads water and swims for the nearest place it can stand; there it finds its feet.
 local n5=w.char({asset='asset',health=40,full=40,pos=Vector(0,900,0)})
 check(A.TakeNPC(n5),'taken')
 local rag5=w.created[5] local st5=A.Driven()[rag5]
 w.contents=CONTENTS_WATER w.water=200
 w.groundAt=function(x) return x>=300 and 190 or 0 end
 local before5=#w.calls
 w.advance(1) tick()
 check(st5.swim~=nil and st5.water==200,'in deep water it swims')
 local float=sent(st5.id,'buoyancy start=true',before5)
 check(float and float:find('righting=false',1,true) and sent(st5.id,'pedalLegs start=true',before5) and sent(st5.id,'armsWindmill start=true',before5),'it floats and treads water: '..tostring(float))
 near(tonumber(float:match('surfacePoint=[^,]+,[^,]+,([%d%.%-]+)')),200*.0254,1e-3,'the surface, in the engine\'s metres')
 tick()
 check(st5.swim.to and st5.swim.to.x>=300 and st5.swim.to.z==190,'for the nearest place it can stand')
 local push=w.lastOf('Velocity',st5.id)
 check(push and push[3]>0 and math.abs(push[3])<=A.World.SWIM_SPEED,'pushed that way a little each tick: '..tostring(push and push[3]))
 check(sent(st5.id,'headLook start=true',before5),'and it looks there')
 w.states[st5.id]={[S.fallen]=1}
 w.advance(5) tick() check(st5.phase=='react' and st5.swim,'it does not lie down in the water')
 -- In the shallows: its feet again.
 w.groundAt=function() return 190 end
 local before6=#w.calls
 w.advance(1) tick()
 -- (The made-up water is everywhere: the other characters of this scenario stand in it too.)
 local balanced=0
 for k=before6+1,#w.calls do local call=w.calls[k] if call[1]=='Balance' and call[2]==st5.id then balanced=balanced+1 end end
 check(st5.swim==nil and sent(st5.id,'buoyancy start=false',before6) and balanced==1,'out of the deep water: it finds its feet')
 -- A living character that stands in deep water on its animation is taken by the engine; with swimming off it is not.
 w.groundAt=nil
 w.set('mmdhl_active_ragdoll_swim',0)
 local n6=w.char({asset='asset',health=40,full=40,pos=Vector(0,-900,0)})
 w.advance(.6) tick() check(not A.Waiting(n6),'not with swimming off')
 w.set('mmdhl_active_ragdoll_swim',1)
 w.advance(.6) tick() check(A.Waiting(n6),'one that stands in deep water is the engine\'s')
 -- A body that rests as the game's own ragdoll and lies in deep water is the engine's again, and swims.
 local doll=w.ragdoll({pos=Vector(0,-1800,0),low=true})
 check(A.Wake(doll,NULL)==true,'a ragdoll brought to life')
 local ds=A.Driven()[doll]
 w.contents=nil
 if ds.phase=='rise' then w.N.GetUpStop(ds.id) end
 ds.phase='react' ds.clip=nil
 A.Rest(doll) w.states[ds.id]={[S.resting]=1} tick()
 w.contents=nil w.water=nil
 w.set('mmdhl_active_ragdoll',0)
 check(next(A.Driven())==nil,'off: nobody is the engine\'s') w.home(n5) w.home(n6) check(not A.Waiting(n5) and not A.Waiting(n6),'everyone is back')
 check(w.errors==nil,w.errors)
end

function scenarios.defaults()
 -- The game keeps an archived console variable's value whether or not it was ever changed, so a new default does not
 -- reach a game that ran the old one. Once per server a setting still at an old default is moved to the new one
 -- (ADR 0321: the flinch's share, 12 in the fourth round, kept every light hit from the engine).
 local w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_flinch='12'}})
 check(w.cvars.mmdhl_active_ragdoll_flinch=='0' and w.cvars.mmdhl_active_ragdoll_defaults=='5','the flinch\'s first default, kept by the game, is moved to the new one')
 check(#w.commands==2,'by two console commands, once')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_flinch='12',mmdhl_active_ragdoll_defaults='1',mmdhl_active_ragdoll_face_eeer='1',mmdhl_active_ragdoll_pain_time='14'}})
 check(w.cvars.mmdhl_active_ragdoll_flinch=='12' and w.cvars.mmdhl_active_ragdoll_face_eeer=='0' and w.cvars.mmdhl_active_ragdoll_pain_time=='28','old defaults migrate once without rerunning the flinch migration')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='1',mmdhl_active_ragdoll_pain_time='7'}})
 check(w.cvars.mmdhl_active_ragdoll_pain_time=='7','custom recovery survives migration')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='2',mmdhl_active_ragdoll_pain_time='14.000000',mmdhl_active_ragdoll_face_eeer='1'}})
 check(w.cvars.mmdhl_active_ragdoll_defaults=='5' and w.cvars.mmdhl_active_ragdoll_pain_time=='28' and w.cvars.mmdhl_active_ragdoll_face_eeer=='1','repair the archived slider default and keep the independent EEER choice')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='2',mmdhl_active_ragdoll_pain_time='14'}})
 check(w.cvars.mmdhl_active_ragdoll_pain_time=='14','an explicitly set console value after version two stays')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='5',mmdhl_active_ragdoll_face_eeer='1',mmdhl_active_ragdoll_pain_time='14.000000'}})
 check(w.cvars.mmdhl_active_ragdoll_pain_time=='14.000000','subsequent slider edits are preserved')
 check(w.cvars.mmdhl_active_ragdoll_face_eeer=='1' and w.commands==nil,'a subsequent opt-in survives restart')
 for _,mode in ipairs({'0','0.000000','1'}) do
  w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='3',mmdhl_active_ragdoll_leg_self_collision=mode}})
  check(w.cvars.mmdhl_active_ragdoll_leg_self_collision==(mode=='1' and '1' or '2'),'upgrade the old default while preserving an authored Source choice')
 end
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_defaults='5',mmdhl_active_ragdoll_leg_self_collision='0'}})
 check(w.cvars.mmdhl_active_ragdoll_leg_self_collision=='0' and not w.commands,'an explicit Off survives a restart')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_flinch='20'}})
 check(w.cvars.mmdhl_active_ragdoll_flinch=='20' and w.cvars.mmdhl_active_ragdoll_defaults=='5','a value of the player\'s own is left')
 w=game('server',true,{defaults=true})
 check(w.cvars.mmdhl_active_ragdoll_flinch=='0' and w.cvars.mmdhl_active_ragdoll_defaults=='5','a fresh game has the new default')
 -- (Its own default, as a reset gives it: not only what the move leaves.)
 local declared for _,d in ipairs(w.M.SETTINGS) do if d[1]=='mmdhl_active_ragdoll_flinch' then declared=d[2] end end
 check(declared=='0' and w.commands and #w.commands==1,'declared so, and nothing but the version is set in a fresh game')
 w=game('client',true,{defaults=true,stored={mmdhl_active_ragdoll_flinch='12'}})
 check(w.cvars.mmdhl_active_ragdoll_defaults==nil and w.cvars.mmdhl_active_ragdoll_flinch=='12' and w.commands==nil,'a client moves nothing: the settings are the server\'s')
 -- The switch itself (ADR 0578): a 0 the game had kept is moved once; one set after that is the player's word.
 for _,kept in ipairs({'0','0.000000'}) do for _,version in ipairs({'0','4'}) do
  w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll=kept,mmdhl_active_ragdoll_defaults=version}})
  check(w.cvars.mmdhl_active_ragdoll=='1' and w.cvars.mmdhl_active_ragdoll_defaults=='5' and w.M.active==true,'a kept '..kept..' of version '..version..' is moved, and it is on')
 end end
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll='0',mmdhl_active_ragdoll_defaults='5'}})
 check(w.cvars.mmdhl_active_ragdoll=='0' and w.commands==nil and w.M.active==false,'a 0 set since stays')
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll='1',mmdhl_active_ragdoll_defaults='4'}})
 check(w.cvars.mmdhl_active_ragdoll=='1' and #w.commands==1 and w.M.active==true,'whoever had it on keeps it')
 -- With the switch on, a game that kept 12 hands the lightest hit to the engine.
 w=game('server',true,{defaults=true,stored={mmdhl_active_ragdoll_flinch='12'}})
 w.set('mmdhl_active_ragdoll',1)
 local npc=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(1))
 check(#w.created==1 and w.M.Waiting(npc),'and a light hit staggers its characters again')
 w.set('mmdhl_active_ragdoll',0)
end

function scenarios.round5()
 -- The fifth round (ADR 0325). A shot's group by the part its line meets and the model's own hitboxes; a face that
 -- changes on a waiting NPC goes to its body; on the ground a hurt character stirs and lies still between stirs; and
 -- beside Enhanced Entity Animation and Expression Response (EEER) its support for a body waits while the engine has
 -- the body.
 -- (The fourth round's body the game's physics moves, a character that lingers in the engine's hands, limbs that weaken.)
 local w=game('server',true,{drive=true,linger=5,limbs=true})
 w.set('mmdhl_active_ragdoll_face_eeer',1)
 local function sent(id,text,from) for k=(from or 0)+1,#w.calls do local call=w.calls[k] if call[1]=='Send' and call[2]==id and tostring(call[3]):find(text,1,true) then return call[3] end end end
 check(M.HitGroup(3)==HITGROUP_HEAD and M.HitGroup(2)==HITGROUP_CHEST and M.HitGroup(0)==HITGROUP_STOMACH,'head, chest, stomach')
 check(M.HitGroup(4)==HITGROUP_CHEST and M.HitGroup(8)==HITGROUP_CHEST,'a collarbone is the chest, not the arm')
 check(M.HitGroup(6)==HITGROUP_LEFTARM and M.HitGroup(11)==HITGROUP_RIGHTARM and M.HitGroup(13)==HITGROUP_LEFTLEG and M.HitGroup(17)==HITGROUP_RIGHTLEG,'the limbs')
 check(M.HitGroup(18)==0 and M.HitGroup(nil)==0,'no part, no group')
 check(M.STIR<1,'a brief floor movement')

 -- EEER, as its own functions are: each counts the bodies it was asked for.
 local asked={} local function eeer(name) return function(rag) asked[name]=asked[name] or {} asked[name][#asked[name]+1]=rag return true end end
 local originals={}
 for _,name in ipairs({'RPE_RegisterSpawnedRagdollSupport','RPE_ApplyRagdollPhysTable','RPE_StartDeathStiffController','RPE_RegisterRagdollCollisionFilter'}) do
  _G[name]=eeer(name) originals[name]=_G[name]
 end
 RPE_ConfirmRagdollOrigin=function() end
 RPE_WOUND_GRAB={trigger=eeer('grab')} local grab=RPE_WOUND_GRAB.trigger
 local clamped,mapped={},{}
 hook.Add('CreateEntityRagdoll','RPE_VelClamp_Register',function(_,rag) clamped[#clamped+1]=rag end) local clamp=w.hooks.CreateEntityRagdoll.RPE_VelClamp_Register
 hook.Add('CreateEntityRagdoll','RPE_MapRagdoll',function(_,rag) mapped[#mapped+1]={rag=rag,stiff=rag.RPE_DeathStiffStarted,motion=rag.RPE_ActivityContinuationConsidered} end)
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick local E=A.EEER
 tick()
 check(E.Present() and E.Wrapped()==6,'EEER\'s four support functions, its wound grab and its clamp are wrapped: '..E.Wrapped())
 local other=w.entity('prop_ragdoll')
 RPE_RegisterSpawnedRagdollSupport(other) RPE_WOUND_GRAB.trigger(other) w.hooks.CreateEntityRagdoll.RPE_VelClamp_Register(NULL,other)
 check(asked.RPE_RegisterSpawnedRagdollSupport[1]==other and asked.grab[1]==other and clamped[1]==other,'a ragdoll the engine does not have is EEER\'s as before')

 -- A character is hit: the engine has its body, and EEER's support for that body waits.
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1] local st=A.Driven()[rag]
 check(A.EngineHas(rag) and not A.EngineHas(npc) and not A.EngineHas(other),'the engine has the body')
 check(RPE_RegisterSpawnedRagdollSupport(rag)==false and RPE_ApplyRagdollPhysTable(rag)==false and RPE_StartDeathStiffController(rag)==false
  and RPE_RegisterRagdollCollisionFilter(rag)==false and RPE_WOUND_GRAB.trigger(rag)==nil,'its support waits')
 w.hooks.CreateEntityRagdoll.RPE_VelClamp_Register(npc,rag)
 check(#asked.RPE_RegisterSpawnedRagdollSupport==1 and asked.RPE_ApplyRagdollPhysTable==nil and #asked.grab==1 and #clamped==1,'none of it reached EEER')

 -- Its face: what changes on the waiting NPC goes to the body; a change too small to see does not.
 npc.morphs={.6,0,.2} w.advance(M.FACE_EVERY+.01) tick()
 check(rag.morphs and rag.morphs[1]==.6 and rag.morphs[3]==.2 and rag.morphs[2]==nil,'the NPC\'s new face is the body\'s')
 local faced=w.faced
 npc.morphs[1]=.6+M.FACE_CHANGE/2 w.advance(M.FACE_EVERY+.01) tick() check(w.faced==faced,'a change too small to see')
 npc.morphs[2]=1 tick() check(w.faced==faced,'not every tick') w.advance(M.FACE_EVERY+.01) tick() check(rag.morphs[2]==1,'but soon')

 -- A shot is scaled by the part its line meets, as the model's hitboxes have that part's bone.
 local traceLine=util.TraceLine
 local hitPart
 -- (The line meets the body the trace is for, at the part hitPart names.)
 local function target(t) for _,c in ipairs(w.created) do if t.filter(c) then return c end end return NULL end
 util.TraceLine=function(t) if t.filter then local r=t.output r.Entity=hitPart and target(t) or NULL r.PhysicsBone=hitPart return r end return traceLine(t) end
 local function group() local g for _,x in ipairs(w.ran) do if x[1]=='ScaleNPCDamage' then g=x[3] end end return g end
 hitPart=4 rag:TakeDamageInfo(w.damage(1))
 check(group()==HITGROUP_CHEST,'an entity that cannot be asked: by the part')
 function rag:GetHitBoxCount() return 0 end function rag:GetModel() return 'models/carrier_without_hitboxes.mdl' end
 hitPart=4 rag:TakeDamageInfo(w.damage(1))
 check(group()==HITGROUP_GENERIC,'a model without hitboxes: generic, as the NPC\'s own box is')
 local boxes={[0]={3,HITGROUP_HEAD},{9,10}}
 function rag:GetHitBoxCount() return 2 end function rag:GetHitBoxBone(h) return boxes[h][1] end function rag:GetHitBoxHitGroup(h) return boxes[h][2] end
 function rag:GetModel() return 'models/carrier_with_hitboxes.mdl' end
 hitPart=4 rag:TakeDamageInfo(w.damage(1)) check(group()==HITGROUP_CHEST,'a collarbone without a hitbox: the chest')
 hitPart=9 rag:TakeDamageInfo(w.damage(1)) check(group()==10,'a part with one: its own group')
 hitPart=3 rag:TakeDamageInfo(w.damage(1)) check(group()==HITGROUP_HEAD,'the head')
 -- The limb a shot weakens is the part it met, not the one nearest where it landed (a foot here).
 local was=st.hurt and st.hurt.ur or 0
 hitPart=10 rag:TakeDamageInfo(w.damage(2)) check(st.hurt.ur>was,'the right arm it met')
 hitPart=nil rag:TakeDamageInfo(w.damage(1)) check(group()==HITGROUP_RIGHTLEG,'no line through a part: the part nearest the place')
 -- The hit that takes a character over landed on the NPC; its body stands where the NPC stood, and the line is traced
 -- through that: the arm it met is weakened, not the foot nearest the place.
 local n2=w.char({asset='asset',health=40,full=40,pos=Vector(200,0,0)})
 -- (Its body is made in that very tick, and a line meets it in the pose its model is spawned in: the game's own word for the shot says which part.)
 function n2:LastHitGroup() return HITGROUP_RIGHTARM end hitPart=3 n2:TakeDamageInfo(w.damage(2)) hitPart=nil
 local st2=A.Driven()[w.created[#w.created]]
 check(st2 and st2.npc==n2 and st2.hurt and (st2.hurt.ur or 0)>0 and st2.hurt.lr==nil,'the takeover\'s hit weakens the arm that the game says was hit')
 n2:Remove()
 util.TraceLine=traceLine

 -- A wounded body moves its limbs briefly, then rests in its actual landing pose.
 local low={} for i=0,17 do local k=i*6 low[k+1],low[k+2],low[k+3],low[k+4],low[k+5],low[k+6]=5+i,6,2+i*.1,1,2,3 end
 npc.health=6 w.poseAt=low
 w.states[st.id]={[S.fallen]=1}
 local before=#w.calls
 tick() w.advance(A.DOWN_TIME+.01) tick()
 check(st.phase=='floor' and st.floorMotion and st.muscle and st.muscle.kind=='lie','it stirs on the ground: '..tostring(st.phase))
 w.states[st.id]={[S.fallen]=1}
 before=#w.calls w.advance(M.STIR/2) tick() check(not sent(st.id,'bodyRelax',before),'for a moment')
 w.advance(M.STIR/2+.01) tick()
 check(st.floorMotion and st.muscle.kind=='lie','the limbs rest where they settled')
 check(st.phase=='floor','still on the ground')
 w.advance(.3) tick() tick() check(st.muscle.plan and #st.muscle.plan>0,'a few things of its own to do there')

 -- Killed as the engine has it: EEER's death motion, continuation and stiffness are marked done before add-ons are
 -- told of the corpse, and its clamp passes it by while the engine moves it.
 w.poseAt=nil
 rag:TakeDamageInfo(w.damage(500))
 check(npc.dead and st.kind=='corpse','killed')
 local m=mapped[#mapped]
 check(m and m.rag==rag and m.stiff==true and m.motion==true and rag.RPE_DeathMotionConsidered==true,'EEER\'s death motion and stiffness are not started')
 check(#clamped==1,'nor its velocity clamp')
 -- Let go at rest, the corpse is EEER's as any corpse is.
 for i=0,17 do rag.bodies[i].vel=Vector() end
 tick() w.advance(1.2) tick()
 check(A.Driven()[rag]==nil and not A.EngineHas(rag),'let go')
 check(RPE_RegisterSpawnedRagdollSupport(rag)==true and asked.RPE_RegisterSpawnedRagdollSupport[2]==rag,'and EEER\'s support for it goes ahead')

 -- Off: EEER's own functions back.
 w.set('mmdhl_active_ragdoll',0)
 for name,f in pairs(originals) do check(_G[name]==f,name..' is EEER\'s own again') end
 check(RPE_WOUND_GRAB.trigger==grab and w.hooks.CreateEntityRagdoll.RPE_VelClamp_Register==clamp and E.Wrapped()==0,'and so are its wound grab and its clamp')
 for _,name in ipairs({'RPE_RegisterSpawnedRagdollSupport','RPE_ApplyRagdollPhysTable','RPE_StartDeathStiffController','RPE_RegisterRagdollCollisionFilter','RPE_ConfirmRagdollOrigin'}) do _G[name]=nil end
 RPE_WOUND_GRAB=nil

 -- Without EEER nothing is wrapped.
 w.set('mmdhl_active_ragdoll',1) tick() check(E.Present()==false and E.Wrapped()==0,'no EEER, nothing wrapped')
 w.set('mmdhl_active_ragdoll',0)
end

function scenarios.round6()
 -- One persistent hit target drives the head and eyes.
 check(M.FaceMood({dead=true,held=true})=='dying','dead: dying')
 check(M.FaceMood({held=true})=='strain' and M.FaceMood({held=true,carried=true})=='fear','in the physics gun')
 check(M.FaceMood({phase='rise'})=='effort','getting up')
 check(M.FaceMood({phase='own'})==nil,'its own animation: none of its own')
 local m1,p1=M.FaceMood({phase='react',hit=0,amount=30,hurt=.5})
 local m2,p2=M.FaceMood({phase='react',hit=10,amount=30,hurt=.5})
 local m3,p3=M.FaceMood({phase='react',hit=10,amount=30,hurt=0})
 check(m1=='pain' and m2=='pain' and p1>p2 and p2>p3 and p3>0 and p3<.1 and p1<=1,'pain, more for a fresh hit and less health')
 local f=M.FaceTargets('pain',1,0,.5)
 check(f.worry>0 and f.tight>0 and f.blink==nil and f.surprised==nil,'only the pained brow and mouth')
 for _,mood in ipairs({'pain','strain','fear','effort','dying'}) do
  check(next(M.FaceTargets(mood,0,0,.5))==nil,'zero strength clears '..mood)
  for t=0,10,.37 do for k,v in pairs(M.FaceTargets(mood,1,t,.3)) do check(v>=0 and v<=1,mood..' '..k) end end
 end
 check(next(M.FaceTargets(nil,1,0,.5))==nil,'no mood, nothing of its own')

 local w=game('server',true,{drive=true,linger=5,limbs=true})
 w.set('mmdhl_active_ragdoll_face_eeer',1)
 -- A carrier with the morphs of a pained face, by the Hotloader's name or by the MMD one (the third: "i"), and eyes.
 mmdhl.GetMorphs=function(e) return e.asset and {{name='brows_worry'},{name='blink'},{original='\227\129\132'}} or {} end
 w.eyes=true
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local tick=w.tick
 local ply=w.player({pos=Vector(-300,6,100)})
 local function shoot(target,amount) local d=w.damage(amount or 5) d.attacker=ply target:TakeDamageInfo(d) end
 local function index(name,id,from) for k=(from or 0)+1,#w.calls do local c=w.calls[k] if c[1]==name and c[2]==id then return k,c end end end
 -- (math.Rand gives the middle of its range: a soldier's look is at the shooter.)
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)},'npc_combine_s')
 local before=#w.calls
 shoot(npc)
 local rag=w.created[1] local st=A.Driven()[rag]
 check(st and st.look and st.look.kind=='shooter' and st.look.by==ply,'it looks at who shot it')
 local shot=index('Shot',st.id,before)
 local told,attacker=index('Attacker',st.id,before)
 check(told and shot and told<shot and attacker[4]==false,'told before the shot\'s reaction, with no gun to point')
 near(attacker[3][10],-300) near(attacker[3][12],160,1e-6,'at the shooter\'s eyes') near(attacker[3][3],130,1e-6,'its middle first')
 local timers={}
 for k=before+1,shot do local c=w.calls[k] if c[1]=='Override' and c[2]==st.id and c[3]=='shot' then timers[c[4]]=c[5] end end
 check(timers.useHeadLook==0,'the shot behaviour yields the head to the shared gaze target')
 -- Told again as the shooter moves, every M.LOOK_EVERY seconds.
 ply.pos=Vector(-300,206,100) tick()
 local n=w.called('Attacker')
 w.advance(M.LOOK_EVERY+.01) tick()
 check(w.called('Attacker')==n+1 and w.last('Attacker')[3][11]==206,'told again where the shooter is now')
 -- Its face: pain of its own, over the NPC's.
 w.advance(.3) tick()
 check(rag.morphs and rag.morphs[1]>.05 and not rag.morphs[2] and rag.morphs[3]>.05,'a pained face: '..tostring(rag.morphs and rag.morphs[1]))
 npc.morphs={.95,0,0} w.advance(M.FACE_EVERY+.01) tick()
 near(rag.morphs[1],.95,1e-6,'where the NPC\'s face has more, the NPC\'s')
 -- Its eyes: on the shooter, in its eyes attachment's frame.
 local eyes=rag.eyeTarget
 local want=WorldToLocal(ply:EyePos(),angle_zero,rag:EyePos(),Angle(0,rag.ang.y,0))
 local wantedYaw,wantedUp=M.EyeAngles(want.x,want.y,want.z,.6,.6)
 check(eyes and math.abs(st.eyeYaw)<=12.001 and math.abs(st.eyeUp)<=9.001 and st.eyeYaw*wantedYaw>=0
  and st.eyeUp*wantedUp>=0,'bounded gaze toward the shooter')
 -- With the setting off: the NPC's face alone, and its eyes are left as they are.
 npc.morphs={0,0,0}
 w.set('mmdhl_active_ragdoll_face',0)
 local eyed=w.eyed
 for _=1,10 do w.advance(M.FACE_EVERY+.01) tick() end
 check(A.Driven()[rag]==st,'still the engine\'s')
 check(rag.morphs[1]==0 and not rag.morphs[2] and rag.morphs[3]==0 and w.eyed==eyed+1,'the setting off: the NPC\'s face, no eyes of its own')
 w.set('mmdhl_active_ragdoll_face',1)
 -- Every target, including an attacker, obeys the distance and the eye switch.
 w.set('mmdhl_active_ragdoll_eye_range',10) for _=1,10 do w.advance(.04) tick() end
 check(rag.eyeTarget:IsZero(),'an attacker out of range is released')
 w.set('mmdhl_active_ragdoll_eye_range',900) w.advance(.12) tick()
 check(not rag.eyeTarget:IsZero(),'tracking resumes in range')
 w.set('mmdhl_active_ragdoll_eyes',0) w.advance(.12) tick()
 check(rag.eyeTarget:IsZero(),'the eyes can be released with face corrections on')
 w.set('mmdhl_active_ragdoll_eyes',1)
 -- The look ends: the engine is told it has no one.
 st.look.untill=CurTime() tick()
 check(st.look==nil and w.last('Attacker')[3]==nil,'the look over, the engine told')

 -- Repeated damage extends the current focus. A second shooter can take it after the hold.
 local n2=w.char({asset='asset',health=40,full=40,pos=Vector(10,300,30)})
 shoot(n2)
 local st2=A.Driven()[w.created[2]]
 local focus=st2.look
 shoot(w.created[2])
 check(st2.look==focus and focus.by==ply,'same shooter extends one focus')
 local other=w.player({pos=Vector(40,500,100)})
 check(A.Face.RememberFocus(st2,CurTime(),other)==focus,'a second attacker does not flick the eyes during target hold')
 local later=focus.switchAt+.1
 local changed=A.Face.RememberFocus(st2,later,other)
 check(changed~=focus and changed.by==other,'another attacker can take focus after the hold')
 other.alive=false
 check(A.Face.FocusPoint(st2,later+.1):Distance(changed.from)<.01,'a missing attacker leaves a stable last known position')
 local n3=w.char({asset='asset',health=40,full=40,pos=Vector(10,600,30)})
 shoot(n3)
 local st3=A.Driven()[w.created[3]]
 check(st3.look.by==ply,'a new hit does not randomly turn the head away')

 -- Killed (the third, still the engine's): a dying face for a while, then the body is left as it is.
 w.created[3]:TakeDamageInfo(w.damage(500))
 check(st3.kind=='corpse','killed')
 local dead=w.created[3]
 w.states[st3.id]={[M.S.velX]=100}
 for _=1,10 do for i=0,17 do dead.bodies[i].vel=Vector(100,0,0) end w.advance(M.FACE_EVERY+.01) tick() end
 check(dead.morphs and math.abs(dead.morphs[2]-.55)<.05,'a dying face: the eyes half shut')
 w.advance(A.DYING_FACE) tick()
 near(dead.morphs[2],0,1e-6,'the dying correction was restored')
 local kept={dead.morphs[1],dead.morphs[2],dead.morphs[3]}
 dead.morphs[2]=.9
 for _=1,5 do w.advance(M.FACE_EVERY+.01) tick() end
 check(dead.morphs[1]==kept[1] and dead.morphs[2]==.9 and dead.morphs[3]==kept[3],'then left as it is (another add-on\'s face stays)')
 check(w.errors==nil,w.errors)
 w.set('mmdhl_active_ragdoll',0)
end

function scenarios.proposals()
 -- Round four's proposals (ADR 0310): a light hit is flinched off on the character's own animation; a running
 -- character's shapes are put ahead of its bones; a body rolls down stairs; a character braces before a vehicle.
 check(M.Flinches(4,0,40,40,.12) and not M.Flinches(5,0,40,40,.12),'a hit under the share is a flinch, one at it is not')
 check(not M.Flinches(4,0,4,40,.12),'not one that kills')
 check(M.Flinches(4,3,40,40,.12) and not M.Flinches(4,3.3,40,40,.12),'nor one more of a burst')
 check(not M.Flinches(4,0,40,40,0) and not M.Flinches(0,0,40,40,.12),'and never with the setting at 0')
 near(M.FlinchDecay(8,.5),4) near(M.FlinchDecay(8,0),8) near(M.FlinchDecay(8,-1),8,1e-6,'what is behind it halves')
 near(M.FlinchLean(0,.12),5) near(M.FlinchLean(.06,.12),14.5) near(M.FlinchLean(.5,.12),24,1e-6,'the lean')
 near(M.FlinchCourse(-1),0) near(M.FlinchCourse(.035),.75) near(M.FlinchCourse(.1),1) near(M.FlinchCourse(.37),.5) near(M.FlinchCourse(M.FlinchTime()),0,1e-6,'there and back')
 local a,b,c=M.ShapeLead(3,-4,0) check(a==3 and b==-4 and c==0,'ahead by what it moved')
 a,b,c=M.ShapeLead(40,40,0) check(a==0 and b==0 and c==0,'not by a jump')
 near(M.CarHits(200,0,400,0,40),.5) check(M.CarHits(200,60,400,0,40)==nil and M.CarHits(-50,0,400,0,40)==nil,'in its way, not beside it or behind it')
 check(M.CarHits(200,0,100,0,40)==nil and M.CarHits(400,0,400,0,40)==nil,'not a slow one, not one still far off')

 -- By default every hit that counts is the engine's (the user's report of 2026-12-02 on the flinch's first default,
 -- 12: "I don't see the character does anything in game when hit, just a minor body lean"): the lightest hit on a
 -- character with all of its health hands it over, and nothing of it is turned on its animation.
 do
  local w=game('server',true,{defaults=true})
  w.set('mmdhl_active_ragdoll',1)
  local light=w.char({asset='asset',health=100,full=100,pos=Vector(10,20,30)})
  light:TakeDamageInfo(w.damage(1))
  check(#w.created==1 and w.M.Waiting(light) and next(light.manipulated or {})==nil,'with the defaults a light hit staggers it')
  w.set('mmdhl_active_ragdoll',0)
 end

 local w=game('server',true,{drive=true,flinch=12})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local S=M.S local tick=w.tick
 local function sent(id,text,from) for k=(from or 0)+1,#w.calls do local call=w.calls[k] if call[1]=='Send' and call[2]==id and tostring(call[3]):find(text,1,true) then return call[3] end end end
 local function leans(npc) local n=0 for _,a in pairs(npc.manipulated or {}) do if a.p~=0 or a.y~=0 or a.r~=0 then n=n+1 end end return n end
 -- A light hit: the character keeps its animation and leans from it; the hit is the game's to count.
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(10,20,30)})
 npc:TakeDamageInfo(w.damage(4))
 check(#w.created==0 and not A.Waiting(npc) and npc.health==36,'a light hit: it is not taken, and it is hurt')
 tick() w.advance(.08) tick()
 -- (The made-up skeleton has the 18 bodies' bones: three of the five that lean.)
 check(leans(npc)==3,'its trunk and its head lean: '..leans(npc))
 local spine,head=npc.manipulated[w.boneIndex['ValveBiped.Bip01_Spine4']],npc.manipulated[w.boneIndex['ValveBiped.Bip01_Head1']]
 check(spine.p*head.p<0 or spine.y*head.y<0 or spine.r*head.r<0,'the head the other way')
 w.advance(M.FlinchTime()) tick()
 check(leans(npc)==0,'and it is back on its animation')
 -- A second and a third in a burst: the third hands it to the engine.
 npc:TakeDamageInfo(w.damage(2)) check(#w.created==0,'the first of a burst')
 w.advance(.05) tick() check(leans(npc)>0,'leaning')
 npc:TakeDamageInfo(w.damage(2)) check(#w.created==0,'the second')
 npc:TakeDamageInfo(w.damage(2))
 check(#w.created==1 and A.Waiting(npc),'the third staggers it')
 tick() check(leans(npc)==0,'and nothing of the flinch stays on the character that waits')
 -- A harder hit does at once; with the setting at 0 every hit does.
 local hard=w.char({asset='asset',health=40,full=40,pos=Vector(300,0,0)})
 hard:TakeDamageInfo(w.damage(8)) check(A.Waiting(hard),'a harder hit')
 w.set('mmdhl_active_ragdoll_flinch',0)
 local every=w.char({asset='asset',health=40,full=40,pos=Vector(600,0,0)})
 every:TakeDamageInfo(w.damage(2)) check(A.Waiting(every),'the setting at 0: every hit')
 w.set('mmdhl_active_ragdoll_flinch',12)
 -- Off in mid-flinch: nothing stays turned.
 local last=w.char({asset='asset',health=40,full=40,pos=Vector(900,0,0)})
 last:TakeDamageInfo(w.damage(4)) w.advance(.08) tick() check(leans(last)==3)
 w.set('mmdhl_active_ragdoll',0)
 check(leans(last)==0 and next(A.Driven())==nil,'off: the flinch is gone with everything else')
 check(w.errors==nil,w.errors)

 -- Shapes ahead of the bones: the bones are where the NPC was when they were made.
 w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 A=w.M tick=w.tick
 w.player({pos=Vector(100,0,0)})
 local runner=w.char({asset='asset',health=40,full=40,pos=Vector(0,0,0)})
 local rc=A.Characters()[runner]
 w.advance(.6) tick()
 check(rc.set~=nil,'a living character near a player has its shapes')
 for n=1,40 do tick() end
 local shadow
 for i=0,17 do local body=rc.set.bodies[i] if body and body.mode=='shadow' and body.phys and body.phys.shadowTo then shadow=shadow or {i,body.phys} end end
 check(shadow~=nil,'its shapes follow its bones')
 local bone=runner:GetBoneMatrix(rc.bones[shadow[1]]):GetTranslation()
 near(shadow[2].shadowTo.x,bone.x,1e-6,'at the bone while it stands')
 -- It runs on while its bones stay as they were made.
 local frozen=runner.GetBoneMatrix
 local kept={} for i=0,17 do kept[i]=frozen(runner,rc.bones[i]) end
 function runner:GetBoneMatrix(i) return kept[i] or frozen(self,i) end
 runner.pos=Vector(12,-5,0) w.advance(.03) tick()
 near(shadow[2].shadowTo.x,bone.x+12,1e-6,'ahead of the bone by what the NPC moved') near(shadow[2].shadowTo.y,bone.y-5)
 runner.pos=Vector(500,0,0) w.advance(.03) tick()
 near(shadow[2].shadowTo.x,bone.x,1e-6,'not by a jump')
 runner.GetBoneMatrix=frozen

 -- Stairs: a body off its feet that moves along ground that drops rolls down it, once.
 local faller=w.char({asset='asset',health=40,full=40,pos=Vector(2000,0,0)})
 faller:TakeDamageInfo(w.damage(20))
 local frag=w.created[#w.created] local fs=A.Driven()[frag]
 check(fs and fs.host,'a driven body')
 w.states[fs.id]={[S.fallen]=1}
 frag.bodies[0].vel=Vector(60,0,0)
 -- One step down and level ground beyond it (a kerb) is no stairs.
 -- (The stand-in module's Lead gives every body a velocity each tick: the hips get theirs again before each look.)
 local function look(seconds) frag.bodies[0].vel=Vector(60,0,0) w.advance(seconds) tick() end
 -- One step down and level ground beyond it (a kerb) is no stairs.
 w.groundAt=function(x) return x>frag.bodies[0].pos.x+10 and -9 or 0 end
 local before=#w.calls
 look(.2)
 check(sent(fs.id,'rollDownStairs',before)==nil,'a kerb is not stairs')
 w.groundAt=function(x) local d=x-frag.bodies[0].pos.x return d>30 and -18 or d>10 and -9 or 0 end
 look(.2)
 check(sent(fs.id,'rollDownStairs start=true',before)~=nil,'the ground drops and drops again ahead of a body that fell: it rolls down')
 local again=#w.calls
 look(.2) look(.2)
 check(not sent(fs.id,'rollDownStairs start=true',again),'a descent starts at most one roll')
 -- Level ground again: after a few looks the roll is over.
 w.groundAt=nil
 local catches=w.called('CatchFall')
 for n=1,4 do look(.11) end
 check(sent(fs.id,'rollDownStairs start=false',again)~=nil and (fs.floorMotion or w.called('CatchFall')>=catches),'the stair motor stops on level ground')
 again=#w.calls
 w.groundAt=function(x) local d=x-frag.bodies[0].pos.x return d>30 and -18 or d>10 and -9 or 0 end
 look(.2)
 check(sent(fs.id,'rollDownStairs',again)==nil,'not a second time in one fall')
 w.groundAt=nil
 -- Level ground, or a body that hardly moves: nothing.
 local level=w.char({asset='asset',health=40,full=40,pos=Vector(3000,0,0)})
 level:TakeDamageInfo(w.damage(20))
 local lrag=w.created[#w.created] local ls=A.Driven()[lrag]
 w.states[ls.id]={[S.fallen]=1}
 before=#w.calls
 for n=1,2 do lrag.bodies[0].vel=Vector(60,0,0) w.advance(.2) tick() end
 check(sent(ls.id,'rollDownStairs',before)==nil,'not on level ground')

 -- A vehicle: a body the engine moves braces as it comes; a living character in its way is the engine's just before.
 local car=w.entity('prop_vehicle_jeep',{vehicle=true,pos=Vector(4000,-300,0),velocity=Vector(0,500,0),mins=Vector(-40,-90,0),maxs=Vector(40,90,60)})
 local standing=w.char({asset='asset',health=40,full=40,pos=Vector(4000,0,0)})
 standing:TakeDamageInfo(w.damage(20))
 local srag=w.created[#w.created] local ss=A.Driven()[srag]
 w.states[ss.id]={[S.balancing]=1}
 before=#w.calls
 w.advance(1.2) tick()
 local line=sent(ss.id,'braceForImpact start=true',before)
 check(line~=nil,'a vehicle comes at it: it braces')
 check(line and line:find(string.format('pos=%.3f,%.3f',4000*.0254,-300*.0254),1,true)~=nil,'at the vehicle: '..tostring(line))
 before=#w.calls w.advance(.2) tick()
 check(sent(ss.id,'braceForImpact',before)==nil,'not again at once')
 -- The vehicle stops: the brace ends and it stands as before.
 car.velocity=Vector(0,0,0)
 local balances=w.called('Balance')
 w.advance(1.5) tick() tick()
 check(w.called('Balance')>balances,'nothing came of it: it finds its stance again')
 -- A living one beside the road is left alone; one in the way is taken as the vehicle arrives.
 car.pos=Vector(5000,-140,0) car.velocity=Vector(0,500,0)
 local beside=w.char({asset='asset',health=40,full=40,pos=Vector(5200,0,0)})
 local inWay=w.char({asset='asset',health=40,full=40,pos=Vector(5000,0,0)})
 car.pos=Vector(5000,-140,0)
 before=#w.calls
 w.advance(1.2) tick()
 check(A.Waiting(inWay) and not A.Waiting(beside),'the one in its way is the engine\'s before it is hit')
 local taken for r,s in pairs(A.Driven()) do if s.npc==inWay then taken=s end end
 check(taken and sent(taken.id,'braceForImpact start=true',before)~=nil,'and braces')
 w.set('mmdhl_active_ragdoll',0)
 check(next(A.Driven())==nil,'off: everyone is back')
 check(w.errors==nil,w.errors)
end

function scenarios.rise_support()
 local w=game('server',true)
 local rig=w.rig
 local bind=M.Bind(rig)
 local p=M.Place(bind,bind.frames,0,0,12,0,{})
 -- Uneven support. The pitch changes which end of each foot is lower.
 p[14*6+4]=26 p[17*6+4]=-12
 local function ground(x,y) return y>0 and 4 or 2 end
 local before=M.SupportGap(bind,rig,p,ground)
 check(before and math.abs(before)>1,'an initial gap')
 M.SeatRise(bind,rig,p,ground,1)
 near(M.SupportGap(bind,rig,p,ground),0,1e-6,'lowest supporting hull seated on the step')
 local _,l,r=M.SupportGap(bind,rig,p,ground,true)
 check(l>=-1e-6 and r>=-1e-6,'both soles clear the ground')
 local z=p[3]
 M.SeatRise(bind,rig,p,function() return nil end,1)
 near(p[3],z,1e-6,'no hit never creates a floor')
 check(not w.errors,w.errors)
end

function scenarios.landings()
 -- Feet-first impact, glancing wall contact and repeated callbacks within one physics step.
 local w=game('server',true,{drive=true})
 local old=w.ragdoll()
 w.set('mmdhl_active_ragdoll',1)
 check(not w.M.Wake(old,NULL),'only newly spawned characters can be driven')
 local function hitBody(npc)
  npc:TakeDamageInfo(w.damage(1))
  local rag=w.created[#w.created]
  return rag,w.M.Driven()[rag]
 end
 local npc=w.char({asset='asset',health=100,full=100,pos=Vector(0,0,100)})
 local rag,st=hitBody(npc)
 local wall=w.entity('worldspawn',{world=true})
 local function contact(part,speed,normal)
  rag.callbacks.PhysicsCollide(rag,{HitEntity=wall,PhysObject=rag.bodies[part],Speed=speed,
   OurOldVelocity=Vector(0,0,-speed),HitNormal=normal,HitPos=Vector()})
 end
 rag.bodies[0].vel=Vector(0,0,-660)
 contact(14,660,Vector(1,0,0)) w.tick() near(npc.health,99)
 rag.bodies[0].vel=Vector(0,0,-660)
 contact(14,660,Vector(0,0,1)) contact(17,660,Vector(0,0,1)) w.tick()
 near(npc.health,49,.01,'feet first, one charge')
 contact(0,860,Vector(0,0,1)) w.tick()
 check(npc.dead and st.corpse and w.called('Dead')>0,'a harder contact completes the same fatal hit route')
 w.set('mmdhl_active_ragdoll',0)

 -- The engine stops a fall without a single Source collision. Its velocity changes at the
 -- map surface. A slowdown with the same speed in midair leaves health intact.
 w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 npc=w.char({asset='asset',health=100,full=100,pos=Vector(0,0,40)})
 rag,st=hitBody(npc)
 local id=st.id
 w.poseAt=M.Place(st.bind,st.bind.frames,0,0,100,0,{})
 w.states[id]={[M.S.velZ]=-860} w.tick()
 w.states[id]={[M.S.velZ]=0} w.tick()
 near(npc.health,99,.01,'no surface met in midair')
 w.poseAt=M.Place(st.bind,st.bind.frames,0,0,0,0,{})
 w.states[id]={[M.S.velZ]=-900} w.tick()
 w.states[id]={[M.S.velZ]=0} w.tick()
 check(npc.dead and st.corpse,'a fatal engine landing reaches NPC death')
 w.set('mmdhl_active_ragdoll',0)

 -- A body resting under Source has no native actor ID. Its shins hitting the floor are
 -- still its NPC's hit, including with impact damage disabled and then enabled again.
 w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 npc=w.char({asset='asset',health=100,full=100,pos=Vector(0,0,0)})
 rag,st=hitBody(npc)
 w.states[st.id]={[M.S.fallen]=1} w.tick() w.advance(w.M.DOWN_TIME+.01) w.tick()
 check(st.phase=='down' and not st.id,'loose')
 w.set('mmdhl_active_ragdoll_impact',0)
 rag.bodies[0].vel=Vector(0,0,-900) contact(16,900,Vector(0,0,1)) w.tick() near(npc.health,99)
 w.set('mmdhl_active_ragdoll_impact',100)
 rag.bodies[0].vel=Vector(0,0,-900) contact(16,900,Vector(0,0,1)) w.tick()
 check(npc.dead and st.corpse,'a dropped loose body can die')
 check(w.errors==nil,w.errors)
 w.set('mmdhl_active_ragdoll',0)
end

function scenarios.face_ownership()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll_face_eeer',1)
 RPE_RegisterSpawnedRagdollSupport=function() end RPE_ConfirmRagdollOrigin=function() end
 RPE_LIVING_FACE={leases={}}
 RPE_SetExpressionFlex=function(ent,i,v) ent.morphs=ent.morphs or {} ent.morphs[i+1]=v end
 mmdhl.GetMorphs=function() return {{original='困る',name='brows_worry',native=0},{original='∧',name='mouth_closed_tri',native=1},
  {name='outfit',native=2},{name='custom_smile',native=3}} end
 w.set('mmdhl_active_ragdoll',1)
 local npc=w.char({asset='asset',health=100,full=100})
 npc:TakeDamageInfo(w.damage(5))
 local rag=w.created[1] local st=w.M.Driven()[rag]
 npc.morphs={.12,0,.4,0} rag.morphs={.12,0,.9,0}
 local function step() w.advance(.09) w.tick() end
 step()
 near(rag.morphs[1],.12) check(rag.morphs[2]>0 and rag:GetNW2String('MMDHLActiveFace',''):find('|',1,true),'a separate impact layer leaves the occupied brow intact') near(rag.morphs[3],.9)
 npc.morphs[1]=0 step() step()
 check(rag.morphs[1]>0 and rag.morphs[2]>0,'pain fills an idle face')
 RPE_LIVING_FACE.leases[npc]={kind='damage'} RPE_SetExpressionFlex(npc,3,.72)
 step() near(rag.morphs[1],0) near(rag.morphs[2],0) near(rag.morphs[3],.9) near(rag.morphs[4],.72)
 w.set('mmdhl_active_ragdoll_face_eeer',0) step()
 check(rag.morphs[1]>0 and rag.morphs[2]>0 and rag.morphs[4]==.72,'optional overlay preserves the EEER flex')
 rag.morphs[2]=.87
 w.set('mmdhl_active_ragdoll_face_pain',0) step()
 near(rag.morphs[1],0) near(rag.morphs[2],.87,1e-6,'external edit stays')
 w.set('mmdhl_active_ragdoll_face_pain',100) w.set('mmdhl_active_ragdoll_face_strength',0) step()
 near(rag.morphs[1],0) near(rag.morphs[3],.9)
 w.set('mmdhl_active_ragdoll',0)
 check(w.errors==nil,w.errors)
end

function scenarios.gun_support()
 for _,drive in ipairs({false,true}) do
  local w=game('server',true,{drive=drive})
  w.set('mmdhl_active_ragdoll_leg_self_collision',1);w.set('mmdhl_active_ragdoll',1)
  local A=w.M local gun=w.entity('weapon_physgun')
  local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
  local npc=w.char({asset='asset',health=100,full=100})
  check(A.TakeNPC(npc),'take NPC')
  local rag=w.created[1] local st=A.Driven()[rag]
  local pivot=rag.bodies[5]
  ply.trace={Entity=rag,PhysicsBone=5,HitPos=pivot:GetPos()+Vector(1,1,1)}
  w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
  local began=st.holdAt
  local cmd={GetMouseWheel=function() return 0 end,KeyDown=function(_,k) return k==IN_ATTACK or k==IN_USE end,
   GetViewAngles=function() return Angle(0,35,0) end,SetViewAngles=function(self,v) self.fixed=v end,
   GetMouseX=function() return 90 end,GetMouseY=function() return 35 end}
  w.hooks.StartCommand['MMDHL.Active'](ply,cmd)
  check(cmd.fixed.y==0 and st.drag.adjusted,'Use keeps the prior camera yaw while the mouse turns the limb')
  rag.bodies[14].pos=Vector(5,0,30) rag.bodies[17].pos=Vector(5,0,30)
  w.states[st.id]={[M.S.balancing]=1}
  w.tick()
  check(st.drag.body==5 and st.host and st.supported,'the selected joint supports rotation in either drive mode')
  check(pivot.spin:Length()>0 and pivot.spin:Length()<=240.001,'bounded turning impulse on the pivot')
  local leg=rag.bodies[14]
  leg.vel=Vector(3,1,-7) leg.spin=Vector(0,0,3)
  w.advance(.2) w.tick()
  check(w.called('Observe')>=1 and leg.gravity and leg.vel.z==-7 and leg.spin.z==3,'overlapping feet receive no drive impulse')
  check(not leg:HasGameFlag(32768),'Source keeps the authored foot pair through overlap')
  rag.bodies[17].pos=Vector(150,0,30) w.advance(.16) w.tick()
  check(not leg:HasGameFlag(32768),'separated feet can now meet in Source')
  w.advance(2) w.tick()
  check((st.fatigue or 0)==0,'initial resistance')
  w.advance(began+5.5-w.now) w.tick()
  near(st.fatigue,.5,1e-5,'halfway through the fade')
  check(not w.last('Strength') or w.last('Strength')[3]==1,'fatigue leaves whole-body strength intact')
  ply.keys[IN_ATTACK2]=true w.tick()
  check(st.frozen==5 and st.holdAt==began and not pivot.motion,'freezing retains fatigue and the physical orientation')
  ply.keys[IN_ATTACK]=nil ply.keys[IN_ATTACK2]=nil
  w.advance(3) w.tick()
  check(st.fatigue==1 and st.held and st.frozen==5 and not pivot.motion,'stays pinned when exhausted')
  local leads=w.called('Lead')
  w.advance(4) w.tick()
  -- (Off its feet it is its own muscles', and the engine rests: nothing is left of them when it is exhausted.)
  check(st.neckActive and w.called('Lead')==leads and w.paused[st.id]==true and math.abs(leg.vel.z+7)<.5,'active neck and passive foot while exhausted')
  ply.keys[IN_ATTACK]=true
  w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
  check(st.drag and st.fatigue==1 and st.holdAt==began and pivot.motion,'taking a frozen joint again is the same exhausted hold')
  ply.keys[IN_ATTACK2]=true w.tick()
  ply.keys[IN_ATTACK]=nil ply.keys[IN_ATTACK2]=nil w.tick()
  w.hooks.OnPhysgunReload['MMDHL.Active'](gun,ply)
  check(pivot.motion and st.phase=='down' and not st.id and not st.held and leg.gravity,'unfreeze drops the loose body')
  check(not w.errors,w.errors)
  w.set('mmdhl_active_ragdoll',0)
 end
 -- A separation kick can arrive before the balance state notices that the beam lifted the body.
 do
  local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll_leg_self_collision',1);w.set('mmdhl_active_ragdoll',1)
  local gun=w.entity('weapon_physgun') local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
  local rag=w.ragdoll() w.M.Wake(rag,NULL) local st=w.M.Driven()[rag]
  ply.trace={Entity=rag,PhysicsBone=2,HitPos=rag.bodies[2]:GetPos()}
  w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
  local foot=rag.bodies[17] foot.pos=Vector(rag.bodies[14].pos)
  local original=w.N.Lead
  w.N.Lead=function(id,out,...) local ok=original(id,out,...);out[17*7+1]=1800;out[17*7+4]=2200;return ok end
  w.tick()
  check(st.contactHang and st.supported and foot.vel:Length()<50 and foot.spin:Length()<50,'reject the foot kick before any leg is commanded')
  check(not w.errors,w.errors)
 end
 -- A separate Source freeze (including multiple joints) owns its own motion flags.
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local rag=w.ragdoll() w.M.Wake(rag,NULL)
 local st=w.M.Driven()[rag]
 rag.bodies[7]:EnableMotion(false) rag.bodies[10]:EnableMotion(false)
 w.tick() w.advance(8.1) w.tick()
 check(st.held and st.fatigue==1 and st.externalPin,'a tool freeze also exhausts the body')
 rag.bodies[7]:EnableMotion(true) w.tick()
 check(st.held and not rag.bodies[10].motion,'one pinned joint is still a support')
 rag.bodies[10]:EnableMotion(true) w.tick()
 check(st.phase=='down' and not st.id,'the last pin released drops it')
 check(not w.errors,w.errors)
end

function scenarios.parked_collider_pose()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 w.player({pos=Vector(5000,2000,10)})
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(5000,2000,20)})
 w.advance(.6) w.tick()
 for _=1,8 do w.tick() end
 local c=w.M.Characters()[npc]
 check(c.set and c.set.ready,'the NPC already carries collision shapes')
 npc:TakeDamageInfo(w.damage(7))
 local st=w.M.Driven()[w.created[1]]
 check(not st.host and st.set==c.set,'placed takeover keeps the proxies')
 w.states[st.id]={[M.S.fallen]=1}
 w.tick() w.advance(w.M.DOWN_TIME+.02) w.tick()
 check(st.phase=='down' and st.set.parked,'proxies parked while down')
 w.set('mmdhl_active_ragdoll_drive',1) w.getUp={3,1}
 w.tick() w.advance(st.getup+.1) w.tick()
 check(st.host and st.set==c.set and st.set.parked,'existing shapes on a newly hosted actor')
 local seen=w.called('Feel') local centres=w.called('Centres')
 st.set.centres=nil
 w.tick()
 check(w.called('Sync')>0 and w.called('Feel')==seen and w.called('Centres')==centres,'parked proxies cannot overwrite the actual pose or mass centres')
 check(not w.errors,w.errors)
end

function scenarios.death_contact()
 for _,drive in ipairs({true,false}) do
  local w=game('server',true,{drive=drive})
  w.set('mmdhl_active_ragdoll',1)
  local npc=w.char({asset='asset',health=30,full=30})
  npc:TakeDamageInfo(w.damage(100))
  local rag=w.created[1] local st=w.M.Driven()[rag]
  check(st.corpse and st.id,'fatal hit already notified the game')
  w.motion={}
  for i=0,17 do
   local p=rag.bodies[i] local v=70+(i%2==0 and 160 or -160)
   p.pos=Vector(i,0,1) p.vel=Vector(v,0,-40) p.spin=Vector(0,0,1300)
   local k=i*6 w.motion[k+1],w.motion[k+2],w.motion[k+3],w.motion[k+4],w.motion[k+5],w.motion[k+6]=v,0,-40,0,0,1300
  end
  local leads=w.called('Lead') w.tick()
  check(not w.M.Driven()[rag] and w.called('Lead')==leads,'no motor tick after torso contact')
  local total=Vector()
  for i=0,17 do local p=rag.bodies[i]
   check(p.motion and p.spin:Length()<=55.01,'residual spin removed at handoff')
   check(math.abs(p.vel.x-70)<=24.01,'counter-moving limbs cannot keep the spin going')
   total:Add(p.vel)
  end
  near(total.x/18,70,1e-5,'translational momentum survives') near(total.z/18,-40)
  check(not w.errors,w.errors)
 end
end

function scenarios.gaze()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll_face_eeer',1)
 w.set('mmdhl_active_ragdoll',1)
 local rag=w.ragdoll({eyes=true})
 local F=w.M.Face local st={ent=rag}
 local p1=w.player({pos=Vector(90,1,0)}) local p2=w.player({pos=Vector(100,-1,0)})
 check(F.Someone(st,900,w.now):Distance(p1:EyePos())<.01,'nearest initial player')
 p2.pos.x=60
 w.advance(.5) F.Someone(st,900,w.now) check(st.eyePlayer==p1,'hold target through a nearer player')
 w.advance(1.1) F.Someone(st,900,w.now) check(st.eyePlayer==p2,'allow a substantially closer player afterwards')
 p1.pos.x=59 w.advance(2) F.Someone(st,900,w.now) check(st.eyePlayer==p2,'a near tie keeps the target')
 p2.alive=false F.Someone(st,900,w.now) check(st.eyePlayer==p1,'invalid target is replaced')
 local a,b=Vector(100,0,0),Vector(-100,0,0)
 F.ExternalTarget(st,w.now,a,vector_origin)
 w.advance(.2) near(F.ExternalTarget(st,w.now,b,vector_origin).x,100,1e-6,'alternating EEER point held')
 w.advance(1.6) near(F.ExternalTarget(st,w.now,b,vector_origin).x,-100,1e-6,'EEER can acquire the next target')
 local y,u=M.EyeAngles(10,100,100,.6,.6) near(y,12) near(u,9)
 -- EEER's own public entry point supplies a single world target for a managed body.
 -- Nonparticipants, corpses and disabled eye tracking still call its original writer.
 RPE_RegisterSpawnedRagdollSupport=function() end RPE_ConfirmRagdollOrigin=function() end
 local called=0
 local tracking=assert(loadstring('return function(count) return function() count() end end',
  '@ragdoll_pain_expression_transition_sv.lua'))()(function() called=called+1 end)
 apply_eye_tracking=tracking w.M.EEER.Wrap()
 w.M.Wake(rag,NULL)
 local driven=w.M.Driven()[rag]
 apply_eye_tracking(rag,{}, {target=p2,overrideLookPos=a,overrideLookUntil=w.now+1},w.now)
 check(called==0 and driven.eeerGaze==a,'EEER aim feeds our controller without a second raw write')
 apply_eye_tracking(p1,{}, {},w.now) check(called==1,'an unrelated entity retains its own writer')
 w.set('mmdhl_active_ragdoll_eyes',0) apply_eye_tracking(rag,{}, {},w.now) check(called==2,'disabled tracking passes through')
 w.set('mmdhl_active_ragdoll_eyes',1)
 local living=w.char({asset='asset',health=100,full=100,pos=Vector(500,120,5),eyes=true})
 local point=living:EyePos()+Vector(90,150,100)
 apply_eye_tracking(living,{}, {overrideLookPos=point,overrideLookUntil=w.now+1},w.now)
 local control=w.M.Characters()[living].eyeControl
 check(control and control.livingEyes and control.eyeYaw>0 and control.eyeUp>0,'EEER supplies the NPC subject')
 local localAim=WorldToLocal(living.eyeTarget,angle_zero,living:EyePos(),Angle())
 check(localAim:Distance(control.eyesAt)<.001 and living.eyeTarget.x>living.pos.x,'a living NPC receives the target in world space')
 w.set('mmdhl_active_ragdoll_eyes',0);apply_eye_tracking(living,{}, {},w.now)
 check(not w.M.Characters()[living].eyeControl and living.eyeTarget:IsZero(),'return the NPC eye writer when disabled')
 w.set('mmdhl_active_ragdoll_eyes',1)
 w.M.EEER.Unwrap() check(apply_eye_tracking==tracking,'the external writer is restored')
 -- Mirror the real carrier adapter: writing a position releases both eye angles.
 w.rig.eyesAttachment={rotation={0,0,0,1}}
 w.rig.bones[7].rotation={0,0,0,1}
 for _,name in ipairs({'Eye_L','Eye_R'}) do
  w.boneIndex[name]=#w.rig.bones
  w.rig.bones[#w.rig.bones+1]={name=name,parent=6,rotation={0,0,0,1}}
 end
 local positions,angles={},{}
 function rag:GetManipulateBonePosition(i) return positions[i] or Vector(.2,0,0) end
 function rag:ManipulateBonePosition(i,v)
  positions[i]=Vector(v)
  if self.MMDHLManagedEyes then angles={} self.MMDHLManagedEyes=nil end
 end
 function rag:GetManipulateBoneAngles(i) return angles[i] or Angle() end
 function rag:ManipulateBoneAngles(i,v) angles[i]=v end
 function rag:SetEyeTarget(v)
  self.MMDEyeTarget=Vector(v) self.MMDHLManagedEyes={}
  for _,n in ipairs({'Eye_L','Eye_R'}) do local i=w.boneIndex[n]
   self.MMDHLManagedEyes[i]=true angles[i]=v:IsZero() and Angle() or Angle(0,4,0)
  end
 end
 for i=1,15 do w.advance(1/30+.001) F.Eyes(st,w.now,rag:EyePos()+Vector(20,80,80)) end
 near(st.eyeYaw,12) near(st.eyeUp,9)
 local eye=w.boneIndex.Eye_L
 check(positions[eye].x<.2 and angles[eye].y==4,'eye retreats while retaining its aimed angle')
 local was=st.eyeYaw
 w.advance(.034) F.Eyes(st,w.now,rag:EyePos()+Vector(20,-100,-80))
 check(st.eyeYaw<was and was-st.eyeYaw<=55*.034+.001,'no teleport even on an opposite aim')
 w.set('mmdhl_active_ragdoll_eye_moveback',0)
 w.advance(.04) F.Eyes(st,w.now,rag:EyePos()+Vector(20,-100,-80)) near(positions[eye].x,.2)
 F.ReleaseEyes(st) check(rag.MMDEyeTarget:IsZero() and angles[eye].y==0,'restored gaze')
 check(not w.errors,w.errors)
end

function scenarios.visible_hit()
 -- Use a real imported morph list when replaying this test against a field model.
 local morphs=arg[3] and dofile(arg[3]) or {{name='brows_worry',original='困る',native=8},{name='mouth_a',original='あ',native=1},{name='blink',native=0}}
 local w=game('server',true,{drive=true,flinch=15})
 mmdhl.GetMorphs=function() return morphs end
 RPE_RegisterSpawnedRagdollSupport=function() end RPE_ConfirmRagdollOrigin=function() end
 RPE_LIVING_FACE={leases={}}
 w.set('mmdhl_active_ragdoll',1)
 local npc=w.char({asset='asset',health=100,full=100})
 w.set('mmdhl_active_ragdoll_face_hit_style',4)
 local keys=w.M.Face.KeysOf(npc)
 local brow,mouth=keys.worry,keys.shoutOpen or keys.open
 check(brow and mouth,'the model has an actual brow and an opening mouth')
 npc.morphs={} if keys.blink then npc.morphs[keys.blink+1]=.21 end RPE_LIVING_FACE.leases[npc]={kind='idle'}
 npc:TakeDamageInfo(w.damage(4)) w.advance(.17) w.tick()
 local payload=npc:GetNW2String('MMDHLActiveFace','')
 local function value(s,i)
  local blend,cue=s:match('|%d+:(%d+)|(.*)$')
  return (tonumber((','..(cue or '')..','):match(','..i..'=(%d+),')) or 0)*(tonumber(blend) or 0)/255
 end
 check(not w.M.Waiting(npc) and value(payload,mouth)>100 and value(payload,brow)>100,'a flinching visible NPC opens its mouth and moves its brow despite an idle blink')
 w.set('mmdhl_active_ragdoll_flinch',0)
 npc:TakeDamageInfo(w.damage(30)) w.advance(.17) w.tick()
 local rag=w.created[1]
 payload=rag:GetNW2String('MMDHLActiveFace','')
 check(value(payload,mouth)>130 and value(payload,brow)>130,'fresh hit reaches the driven body')
 check(npc:GetNW2String('MMDHLActiveFace','')=='','the former NPC released its slots')
 local saved=payload
 w.set('mmdhl_active_ragdoll',0)
 local c=game('client',true)
 local ent=c.ragdoll() ent.nw.MMDHLActiveFace=saved
 local native={} local handle=1
 mmdhl.GetMorphs=function() return morphs end
 mmdhl.GetInstance=function() return handle end
 mmdhl.native={SetMorph=function(h,i,v) native[h]=native[h] or {} native[h][i]=v end}
 mmdhl.SyncActorMorphs=function(e)
  -- The field failure: no Source flex update reached this client. The normal render pass
  -- can also replace the full native buffer when an unrelated base weight changes.
  if not e.MMDHLClientMorphs or #e.MMDHLClientMorphs==0 then
   local base={} for i=1,#morphs do base[i]=0 end e.MMDHLClientMorphs=base
   native[handle]={[mouth]=0,[brow]=0}
  end
 end
 local base=mmdhl.SyncActorMorphs
 c.M.SetActive(true) mmdhl.SyncActorMorphs(ent)
 check(native[1][mouth]>.5 and native[1][brow]>.5,'both hit channels reached the drawn PMX instance')
 ent.MMDHLClientMorphs={} mmdhl.SyncActorMorphs(ent) check(native[1][mouth]>.5,'survives a full base weight refresh')
 handle=2 mmdhl.SyncActorMorphs(ent) check(native[2][brow]>.5,'also after a presentation handoff')
 ent.nw.MMDHLActiveFace='' mmdhl.SyncActorMorphs(ent) near(native[2][mouth],0)
 c.M.SetActive(false) check(mmdhl.SyncActorMorphs==base,'off restores the ordinary rendering entry point')
 io.write('PMX hit indices and weights ',brow,' ',value(saved,brow)/255,' ',mouth,' ',value(saved,mouth)/255,'\n')
end

function scenarios.expression_sequences()
 local function distribution(severity,kind,prev)
  local counts={0,0,0,0}
  for i=1,1000 do local style=M.ChooseHitFace(severity,kind,prev,(i-.5)/1000,0,false)
   counts[style]=counts[style]+1
  end
  return counts
 end
 local light,heavy=distribution(.05,'shot'),distribution(.95,'blast')
 for i=1,4 do check(light[i]>0 and heavy[i]>0,'every expression is possible') end
 check(light[1]>heavy[1] and heavy[4]>light[4]*2,'severity changes the mix')
 check(distribution(.5,'shock')[3]>distribution(.5,'blow')[3],'shock favours a gasp')
 check(distribution(.5,'shot',4)[4]<distribution(.5,'shot')[4],'a fresh hit tends to choose a different face')
 local w=game('server',true,{drive=true,linger=20})
 local morphs=arg[3] and dofile(arg[3]) or {
  {name='brows_worry'},{name='brows_angry'},{name='brows_up'},{name='blink'},{name='eyes_surprised'},
  {name='eyes_sad'},{name='mouth_a'},{name='mouth_i'},{name='mouth_o'}}
 mmdhl.GetMorphs=function() return morphs end
 w.set('mmdhl_active_ragdoll',1)
 local npc=w.char({asset='asset',health=1000,full=100})
 check(w.M.TakeNPC(npc),'character driven')
 local rag=w.created[1] local st=w.M.Driven()[rag] local F=w.M.Face
 local keys=F.KeysOf(rag)
 local function sample()
  local payload=rag:GetNW2String('MMDHLActiveFace','')
  local blend,cue=payload:match('|%d+:(%d+)|(.*)$')
  local values={} for index,v in (cue or ''):gmatch('(%d+)=(%d+)') do values[tonumber(index)]=tonumber(v)*tonumber(blend)/(255*255) end
  return payload,values
 end
 local function best(keys,vs)
  local index,value
  for _,i in pairs(keys) do local v=vs[i]
   if v and (not value or v>value) then index,value=i,v end
  end
  return index,value
 end
 local paths={}
 for i,spec in ipairs(M.HIT_FACES) do
  w.set('mmdhl_active_ragdoll_face_hit_style',i)
  rag:TakeDamageInfo(w.damage(12))
  local cue=st.faceCue check(cue and cue.style==i,'selected '..spec.name)
  w.advance(.07) w.tick() local first=sample()
  rag:TakeDamageInfo(w.damage(3))
  check(st.faceCue==cue and cue.severity>.3,'a burst stays in the same performance')
  w.advance(.12) w.tick()
  local peak,values=sample()
  local brow,bv=best({keys.worry,keys.angry,keys.raised},values)
  local mouth,mv=best({keys.tight,keys.grit,keys.open,keys.round,keys.winceMouth,keys.shoutOpen},values)
  check(brow and mouth and bv>.3 and mv>.3,spec.name..' moves the brow and mouth')
  io.write('PMX_CUE ',spec.name,' ',brow,' ',bv,' ',mouth,' ',mv,'\n')
  w.advance(.96) w.tick();check(F.Impact(st,w.now)>.9,'sustained impact after one second')
  w.advance(cue.releaseAt+spec.release*cue.pace*.65-w.now) w.tick();local recovery=sample()
  check(peak~=recovery,'the peak gives way to recovery')
  local signature=first..'|'..peak..'|'..recovery
  check(not paths[signature],'distinct performance '..spec.name) paths[signature]=true
  w.advance(cue.releaseAt+spec.release*cue.pace+.12-w.now) w.tick() near(F.Impact(st,w.now),0,1e-6,'recovery completes')
 end
 w.set('mmdhl_active_ragdoll_face_pain',0);w.advance(.1);w.tick()
 check(rag:GetNW2String('MMDHLActiveFace','')=='','pain slider releases the cue and its baseline')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.authored_gaze()
 local morphs=arg[3] and dofile(arg[3]) or {{name='eyes_look_up'},{name='eyes_look_down'},
  {name='eyes_look_left'},{name='eyes_look_right'},{name='mouth_a'}}
 local w=game('server',true);mmdhl.GetMorphs=function() return morphs end
 w.set('mmdhl_active_ragdoll',1)
 local rag=w.ragdoll({eyes=true}) local st={ent=rag} local F=w.M.Face
 local keys=F.GazeKeys(rag)
 for i=1,15 do w.advance(.035) F.Eyes(st,w.now,rag:EyePos()+Vector(20,95,80)) end
 local code=rag:GetNW2Int('MMDHLActiveGaze',0)
 if not keys then
  check(code==0 and rag.eyeTarget and not rag.eyeTarget:IsZero(),'incomplete direction sets use the bone adapter')
  return
 end
 check(code>0 and not rag.eyeTarget,'use an authored pose without stacking a new rotation')
 near(((code-1)%255-127)/127,.6,.005) near((math.floor((code-1)/255)-127)/127,.6,.005)
 F.ReleaseEyes(st);near(rag:GetNW2Int('MMDHLActiveGaze',0),0)
 local c=game('client',true);mmdhl.GetMorphs=function() return morphs end
 local ent=c.ragdoll();local shown={} local base={}
 for i=1,#morphs do base[i]=0 end
 base[keys.right+1]=.8
 mmdhl.GetInstance=function() return 1 end
 mmdhl.native={SetMorph=function(_,i,v) shown[i]=v end}
 mmdhl.SyncActorMorphs=function(e) if e.MMDHLClientMorphs~=base then
  for i,v in ipairs(base) do shown[i-1]=v end e.MMDHLClientMorphs=base end end
 c.M.SetActive(true);ent.nw.MMDHLActiveGaze=code;mmdhl.SyncActorMorphs(ent)
 near(shown[keys.left],.6,.005);near(shown[keys.up],.6,.005);near(shown[keys.right],0);near(shown[keys.down],0)
 ent.nw.MMDHLActiveGaze=0;mmdhl.SyncActorMorphs(ent);near(shown[keys.right],.8,1e-6,'restore the live gaze on handback')
 c.M.SetActive(false)
end

function scenarios.hit_leads_eeer()
 local c=game('client',true)
 local ent=c.ragdoll()
 mmdhl.GetMorphs=function() return {{name='brows_worry'},{name='mouth_a'},{name='mouth_i'},
  {name='eyes_look_left'},{name='outfit'},{name='emote_cry'},{name='custom_smile'},{original='口角上げ'},{original='口角下げ'}} end
 local base={.33,.85,.1,.78,.66,.70,.6,.84,0};local seen={}
 mmdhl.GetInstance=function() return 1 end
 mmdhl.native={SetMorph=function(_,i,v) seen[i]=v end}
 mmdhl.SyncActorMorphs=function(e)
  if e.MMDHLClientMorphs~=base then for i,v in ipairs(base) do seen[i-1]=v end e.MMDHLClientMorphs=base end
 end
 c.M.SetActive(true)
 ent.nw.MMDHLActiveFace='6=153|3:255|0=240,2=205'
 mmdhl.SyncActorMorphs(ent)
 near(seen[0],240/255) near(seen[1],0) near(seen[2],205/255)
 near(seen[3],.78,1e-6,'gaze remains independent') near(seen[4],.66)
 near(seen[5],.70) near(seen[6],.6,1e-6,'compound emotes and unclassified controls remain at their external weights')
 base={.2,.4,.17,.82,.66,.3,.5,.73,.06}
 ent.nw.MMDHLActiveFace='6=128|3:128|0=240,2=205'
 mmdhl.SyncActorMorphs(ent)
 near(seen[1],.4*(1-128/255),1e-6,'blend back to the updated EEER mouth')
 near(seen[0],.2+(240/255-.2)*128/255,1e-6,'and its updated brow') near(seen[3],.82)
 ent.nw.MMDHLActiveFace='0=78,8=105~146' mmdhl.SyncActorMorphs(ent)
 near(seen[7],.73*(1-146/255),1e-6,'soreness softens the live smile')
 near(seen[8],105/255,1e-6,'both corners turn down even under EEER')
 near(seen[1],.4,1e-6,'speech is fully restored during the longer ache')
 ent.nw.MMDHLActiveFace='' mmdhl.SyncActorMorphs(ent)
 for i,v in ipairs(base) do near(seen[i-1],v,1e-6,'return each slot to the current base') end
 c.M.SetActive(false)
end

function scenarios.death_limb_outlier()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll',1)
 local ent=w.ragdoll();w.M.Wake(ent,NULL);local st=w.M.Driven()[ent]
 for _,p in pairs(st.bodies) do p.vel=Vector(18,-7,2) end
 st.bodies[14].vel=Vector(100,-300,6200);st.bodies[14]:SetMass(28)
 w.M.Drive.SettleCorpse(st,true)
 for i,p in pairs(st.bodies) do
  local delta=(p.vel-Vector(18,-7,2)):Length()
  if i==14 then near(delta,24,1e-4) else near(delta,0,1e-6,'the local kick does not launch the torso') end
 end
 -- Source applies the next contact impulse after the initial handoff.
 w.M.Release(ent,'test') w.M.Drive.GroundHandoff(st,w.now)
 ent.bodies[2].spin=Vector(0,0,650);ent.bodies[7].vel=Vector(0,0,2600)
 w.advance(.045);w.tick()
 near(ent.bodies[2].spin:Length(),55) near(ent.bodies[0].vel.x,18,1e-6,'torso translation unaffected')
 w.hooks.OnPhysgunPickup['MMDHL.Active'](w.player({}),ent)
 ent.bodies[2].spin=Vector(0,0,300);w.advance(.04);w.tick()
 near(ent.bodies[2].spin.z,300,1e-6,'an actual new grab takes over immediately')
 w.M.Drive.GroundHandoff(st,w.now);w.advance(.6);w.tick()
 check(not w.M.Drive.IsSettling(ent) and ent.bodies[2].spin.z==300,'the settling window expires')
 w.set('mmdhl_active_ragdoll',0)
end

function scenarios.exclusive_gun_press()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll',1)
 local A=w.M local r1,r2=w.ragdoll(),w.ragdoll()
 A.Wake(r1,NULL);A.Wake(r2,NULL)
 local p=w.player({weapon=w.entity('weapon_physgun'),keys={[IN_ATTACK]=true}})
 local other=w.player({weapon=w.entity('weapon_physgun'),keys={[IN_ATTACK]=true}})
 local pickup=w.hooks.PhysgunPickup['MMDHL.Active'];local behind=w.prop(25)
 p.trace={Entity=r1,PhysicsBone=6,HitPos=r1.bodies[6]:GetPos()}
 pickup(p,r1);local st=A.Driven()[r1]
 check(st.drag and p:GetNW2Entity('MMDHLActiveGripTarget')==r1 and p:GetNW2Int('MMDHLActiveGripBone',-1)==6,'confirmed target and bone')
 for _,e in ipairs({behind,r2,r1}) do check(pickup(p,e)==false,'a primary press has only one pickup') end
 check(pickup(other,r1)==false and pickup(other,behind)==nil,'a different player retains their own tool')
 check(not A.Driven()[r2].drag and st.drag.ply==p,'no second actor was attached')
 p.keys[IN_ATTACK2]=true;w.tick()
 check(st.tie and not st.drag and pickup(p,behind)==false,'freezing consumes the remainder of the original press')
 p.keys[IN_ATTACK]=false;p.keys[IN_ATTACK2]=false
 w.hooks.StartCommand['MMDHL.Active'](p,{KeyDown=function() return false end})
 check(pickup(p,behind)==nil,'release permits a fresh native pickup')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

-- One who lies: her own limbs move, one thing after another; the trunk is the floor's, whatever they do.
function scenarios.small_floor_writhe()
 local w=game('server',true,{drive=true,dice=true});w.set('mmdhl_active_ragdoll',1)
 local A=w.M local rag=w.ragdoll();A.Wake(rag,NULL);local st=A.Driven()[rag]
 local dt=engine.TickInterval()
 -- (One way of lying first, the middle of everything; the dice are for the plans further down.)
 local dice=math.random math.random=function() return .5 end
 st.phase='floor';st.phaseAt=w.now;st.floorFor=8
 A.Drive.FloorMotion(st,true)
 check(st.muscle.kind=='lie' and w.paused[st.id]==true and st.supported,'its own muscles, the engine at rest')
 local function trunk() for i=0,4 do st.bodies[i].vel=Vector(3,4,0);st.bodies[i].spin=Vector(1,2,3) end st.bodies[8].vel=Vector(3,4,0) st.bodies[8].spin=Vector(1,2,3) end
 trunk()
 local n,moved,steps=w.called('Lead'),{},0
 for _=1,400 do
  w.advance(dt) A.Drive.After(st,dt)
  for i=5,17 do if i~=8 then if st.bodies[i].spin:Length()>.5 then moved[i]=true end st.bodies[i].spin=Vector() st.bodies[i].vel=Vector() end end
  -- (The head may lift itself off the floor to look, against the chest: not here, nobody hit it.)
  for _,i in ipairs({0,1,2,4,8}) do local b=st.bodies[i];near(b.vel:Distance(Vector(3,4,0)),0,1e-9,'the trunk goes nowhere for it: '..i);near(b.spin:Distance(Vector(1,2,3)),0,1e-9,'nor turns: '..i) end
 end
 check(w.called('Lead')==n,'no native whole-body drive while prone')
 local arms=(moved[5] or moved[6] or moved[9] or moved[10]) local legs=(moved[12] or moved[13] or moved[15] or moved[16])
 check(arms and legs,'an arm and a leg of its own')
 check(st.muscle.plan and #st.muscle.plan>=3,'a few things to do, planned once')
 local plan=st.muscle.plan
 w.advance(dt) A.Drive.After(st,dt) check(st.muscle.plan==plan,'its own movement does not make it begin anew')
 -- Calm: over many dice no leg comes up twice, nothing is done twice on end, and after the first moments there are at least
 -- three and a half seconds from one shift to the next.
 math.random=dice
 for seed=1,60 do
  math.randomseed(seed) st.muscle.plan=nil st.phaseAt=w.now st.floorFor=26 w.advance(dt) A.Drive.After(st,dt)
  local plan=st.muscle.plan check(plan~=nil,'a plan') local knees,last={},nil
  local shifts={} for _,p in ipairs(plan) do if p.what=='knee' then knees[p.k]=(knees[p.k] or 0)+1 end if p.from>3.2 and p.what~='gather' then shifts[#shifts+1]=p end end
  for k,n in pairs(knees) do check(n==1,'a leg comes up once: '..n) end check(#shifts<=5,'and then she rests: '..#shifts)
  table.sort(shifts,function(a,b) return a.from<b.from end)
  for i=2,#shifts do check(shifts[i].from-shifts[i-1].from>=3.5,'one thing at a time: '..shifts[i].from-shifts[i-1].from) check(shifts[i].what~=shifts[i-1].what,'and another one: '..shifts[i].what) end
 end
 st.phaseAt=w.now st.floorFor=8
 -- Hit as it lies: it starts over, with a jerk.
 A.Muscles.LieHit(st,w.now) check(st.muscle.plan==nil and st.muscle.jolt==w.now,'a hit does')
 -- The setting at 0: it only lies.
 w.set('mmdhl_active_ragdoll_ground_writhe',0)
 for i=5,17 do st.bodies[i].spin=Vector() st.bodies[i].vel=Vector() end
 A.Drive.After(st,dt) for i=5,17 do near(st.bodies[i].spin:Length(),0) end
 A.Drive.FloorMotion(st,false);check(not st.muscle and not st.supported and not w.paused[st.id],'return physics to a new action')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

-- A character's own muscles (active_moves.lua, active_muscles.lua): the arithmetic, and that nothing moves from nowhere.
-- Puts a body's 18 bodies in the character's standing pose, still, 100 up.
local function stood(A,rag,st,z)
 local pose=A.Place(st.bind,st.bind.stand,0,0,z or 100,30)
 for i=0,17 do
  local b,k=rag.bodies[i],i*6
  b.pos=Vector(pose[k+1],pose[k+2],pose[k+3]) b.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) b.vel=Vector() b.spin=Vector()
 end
 return pose
end
-- What all 18 together have: momentum, and its turn about a point (inertias in inches here, so one unit throughout).
local function momentum(A,rag)
 local P,L=Vector(),Vector()
 for i=0,17 do
  local b=rag.bodies[i]
  local a=b.ang local x,y,z,w=A.AngleQuat(a.p,a.y,a.r)
  local c=b.pos+Vector(A.QRot(x,y,z,w,.5,0,0))
  local m,I,s=b:GetMass(),b:GetInertia(),b.spin
  P=P+b.vel*m
  L=L+c:Cross(b.vel)*(m*.0254*.0254*180/math.pi)+Vector(A.QRot(x,y,z,w,s.x*I.x,s.y*I.y,s.z*I.z))
 end
 return P,L
end
function scenarios.muscles()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local V,U=A.Moves,A.Muscles
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local J=V.Joints(st.bind,st.rig)
 check(V.Joints(st.bind,st.rig)==J,'made once a rig')
 for i=1,17 do J[i].lo={-170,-85,-170} J[i].hi={170,85,170} end
 stood(A,rag,st)
 -- The reach: whatever a hand or foot is told within its length, the two bones' turns bring it there.
 math.randomseed(7)
 local o=U.Begin(st,'held',w.now) check(w.paused[st.id]==true and st.muscle==o,'the engine rests meanwhile')
 check(U.Begin(st,'held',w.now)==o,'begun once') check(U.Read(st,o),'its bodies read')
 -- (With a carrier's own frames: the bone along x, the elbow's and the knee's hinge about z, square to it. The made-up
 -- rig of this file has hinges askew, which no carrier has.)
 local worst,tried=0,0
 local upper={rx=0,ry=0,rz=math.sin(.4),rw=math.cos(.4),ax=0,ay=0,az=0,dx=1,dy=0,dz=0,len=12,lo={-179,-89,-179},hi={179,89,179}}
 local lower={rx=0,ry=0,rz=0,rw=1,ax=12,ay=0,az=0,dx=1,dy=0,dz=0,len=10,lo={-179,-89,-179},hi={179,89,179}}
 for _,sign in ipairs({-1,1}) do
  for _=1,400 do
   local x,y,z=math.random()*2-1,math.random()*2-1,math.random()*2-1
   local l=math.sqrt(x*x+y*y+z*z)
   if l>.2 then
    local far=22*(.35+.6*math.random())/l x,y,z=1+x*far,2+y*far,3+z*far
    local kx,ky,kz=1-2*math.random(),1-2*math.random(),1-2*math.random()
    local qx,qy,qz,qw,bend,off=V.Reach(.1,.2,.3,math.sqrt(1-.14),upper,lower,sign,1,2,3,x,y,z,kx,ky,kz)
    if off<1e-6 then
     tried=tried+1
     local ex,ey,ez=A.QRot(qx,qy,qz,qw,12,0,0)
     local rx,ry,rz,rw=V.Bent(qx,qy,qz,qw,lower,sign,bend)
     local hx,hy,hz=A.QRot(rx,ry,rz,rw,10,0,0)
     worst=math.max(worst,math.sqrt((1+ex+hx-x)^2+(2+ey+hy-y)^2+(3+ez+hz-z)^2))
     -- And the elbow is on the side it was told, of the line from the joint to the end.
     local ux,uy,uz=x-1,y-2,z-3 local d=math.sqrt(ux*ux+uy*uy+uz*uz) ux,uy,uz=ux/d,uy/d,uz/d
     local s,f=ex*ux+ey*uy+ez*uz,kx*ux+ky*uy+kz*uz
     if bend>8 then check((ex-ux*s)*(kx-ux*f)+(ey-uy*s)*(ky-uy*f)+(ez-uz*s)*(kz-uz*f)>-1e-6,'the elbow points where it was told') end
    end
   end
  end
 end
 check(tried>300,'enough of them: '..tried)
 check(worst<.15,'a hand and a foot arrive where they are told: '..worst)
 -- A muscle: no harder and no faster than it is given, and toward its goal.
 local vx,vy,vz=V.Turn(0,0,0,1,0,0,math.sin(.6),math.cos(.6),0,0,0,8,200,3000,.01)
 near(vx,0) near(vy,0) near(vz,30,1e-6,'its hardness times the time')
 vx,vy,vz=V.Turn(0,0,0,1,0,0,math.sin(.6),math.cos(.6),0,0,199,8,200,1e9,.01) near(vz,1,1e-6,'no faster than its most')
 -- A limb's range, and what it took.
 local lo,hi=J[6].lo,J[6].hi J[6].lo={-10,-10,-120} J[6].hi={10,10,10}
 local _,_,_,_,off=V.Within(0,0,0,1,J[6],A.QMul(J[6].rx,J[6].ry,J[6].rz,J[6].rw,0,0,math.sin(math.rad(20)),math.cos(math.rad(20)))) near(off,30,1e-3,'forty degrees asked, ten allowed')
 J[6].lo,J[6].hi=lo,hi
 -- An elbow looks for its easy place: never worse than where it was told to point.
 local a,b=J[5],J[6] local was={a.lo,a.hi} a.lo,a.hi={-30,-40,-60},{30,40,60}
 for _=1,60 do
  local p,s=o.q[4],o.p[5]
  local t={s[1]+math.random(-14,14),s[2]+math.random(-14,14),s[3]+math.random(-14,14)}
  local kx,ky,kz=math.random()-.5,math.random()-.5,math.random()-.5
  local turn=V.Swivel(p[1],p[2],p[3],p[4],a,b,-1,s[1],s[2],s[3],t[1],t[2],t[3],kx,ky,kz)
  local function took(deg)
   local ux,uy,uz=t[1]-s[1],t[2]-s[2],t[3]-s[3] local d=math.max(math.sqrt(ux*ux+uy*uy+uz*uz),1e-6) local h=math.rad(deg)*.5 local n=math.sin(h)/d
   local x,y,z=A.QRot(ux*n,uy*n,uz*n,math.cos(h),kx,ky,kz)
   return (select(6,V.Reach(p[1],p[2],p[3],p[4],a,b,-1,s[1],s[2],s[3],t[1],t[2],t[3],x,y,z)))
  end
  check(took(turn)<=took(0)+1e-6,'no worse than as told')
 end
 a.lo,a.hi=was[1],was[2]
 -- And the whole of it in the air: every limb thrown at a goal, the trunk bent. What one part gets another gives, so
 -- all of her together goes nowhere and does not begin to turn. (Pushed against nothing, she would be weightless.)
 for round=1,12 do
  stood(A,rag,st) U.Read(st,o)
  for i=0,17 do rag.bodies[i].vel=Vector(20,-10,5) rag.bodies[i].spin=Vector() end
  local p0,l0=momentum(A,rag)
  U.Read(st,o)
  for k=1,4 do
   local limb=V.LIMBS[k] local s=o.p[limb.a]
   U.Aim(o,k,s[1]+math.random(-20,20),s[2]+math.random(-20,20),s[3]+math.random(-20,20),math.random()-.5,math.random()-.5,.3,1,60,.015)
   o.limbs[k].k=1
  end
  o.trunk,o.curl,o.twist,o.anchored=.8,12,-8,nil
  U.Work(st,o,.015)
  local p1,l1=momentum(A,rag)
  local moved=0 for i=5,17 do moved=moved+rag.bodies[i].spin:Length() end
  check(moved>50,'they do move: '..moved)
  check((p1-p0):Length()<1e-6*(1+p0:Length()),'its momentum is its own: '..tostring((p1-p0):Length()))
  check((l1-l0):Length()<moved*.004,'and its turn, but for what the joints of the hands and feet round off: '..tostring((l1-l0):Length())..' of '..moved)
 end
 -- Let go: the engine again, with a fresh agent from how it is, and then never asked to rest.
 local renews=w.called('Renew')
 U.End(st) check(not st.muscle and not w.paused[st.id] and w.called('Renew')==renews+1 and #w.last('Renew')[3]==108,'the engine again, from how it hangs')
 U.End(st) check(w.called('Renew')==renews+1,'once')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- Carried by the physics gun: the fright first, then bouts and rests; tired, they fade; at 0 it never struggles. And with
-- a module that cannot leave an actor out of its steps, all the same.
function scenarios.carried_struggle()
 for _,old in ipairs({false,true}) do
  local w=game('server',true,{drive=true,dice=true})
  if old then w.oldModule=true end
  w.set('mmdhl_active_ragdoll',1)
  if old then w.N.Pause=nil w.N.GetUpPace=nil end
  local A=w.M local U=A.Muscles
  local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
  local dt=engine.TickInterval()
  local function hold(seconds,each)
   for _=1,math.floor(seconds/dt) do
    stood(A,rag,st) w.advance(dt)
    check(U.Held(st,w.now,dt)==true,'a step') if each then each(st.muscle) end
   end
  end
  st.drag={ply=NULL,body=2,at=Vector()}
  local seen,legs={},0
  hold(.3,function(o) check(o.state=='caught','frightened first: '..tostring(o.state)) end)
  check(st.muscle.limbs[3].k>.5 and st.muscle.limbs[1].k>.5,'she draws up')
  math.randomseed(3)
  hold(20,function(o) seen[o.state]=(seen[o.state] or 0)+dt end)
  check((seen.bout or 0)>1.2 and (seen.hang or 0)>2,'bouts, and rests between them: '..tostring(seen.bout)..' '..tostring(seen.hang))
  -- Over many dice: she tries the hold too; fresh she does not hang twice on end; and she wears herself out by herself,
  -- without the player's setting for it, and struggles seldom then.
  local kinds,early,late,twice,looks,steps={},0,0,0,{},0
  for seed=1,12 do
   math.randomseed(seed) U.End(st) local was,since hold(24,function(o)
    if o.since~=since then kinds[o.state]=(kinds[o.state] or 0)+1 if was=='hang' and o.state=='hang' and (o.worn or 0)<.5 then twice=twice+1 end was,since=o.state,o.since end
    looks[o.gaze]=(looks[o.gaze] or 0)+1 steps=steps+1
    if o.gaze~='holder' and steps%20==0 then local at=U.GazeAt(st) check(at==nil and o.gaze=='floor' or at~=nil and at:Distance(rag.bodies[3].pos)>1,'a place to look at: '..o.gaze) end
    if o.state=='bout' then if w.now-o.at<8 then early=early+dt*(o.power or 0) elseif w.now-o.at>16 then late=late+dt*(o.power or 0) end end
   end)
   check(st.muscle.worn>.3 and st.muscle.worn<=U.WEAR[3] and (st.fatigue or 0)==0,'worn by it: '..tostring(st.muscle.worn))
  end
  check((kinds.test or 0)>=6 and kinds.bout>=20,'a struggle, a pull at the hold, a rest: '..tostring(kinds.bout)..' '..tostring(kinds.test)..' '..tostring(kinds.hang)) check(twice==0,'never six seconds of nothing while she is fresh: '..twice)
  check(late<early*.7,'less of it later: '..early..' then '..late)
  -- One who stands behind her gets a glance at the start of what she does; then she looks before her.
  do
   local o,ply=st.muscle,w.player({pos=Vector(0,0,0)}) local drag,gaze,since,tied=st.drag,o.gaze,o.since,st.tiedBy
   local J=A.Moves.Joints(st.bind,st.rig).chest.F local q=o.q[2] local fx,fy=A.QRot(q[1],q[2],q[3],q[4],J[1],J[2],J[3]) local h=o.p[3]
   st.drag=nil st.tiedBy=ply o.gaze='holder' function ply:EyePos() return Vector(h[1]-fx*150,h[2]-fy*150,h[3]) end
   o.since=w.now-.2 check(U.GazeAt(st)==nil,'a glance at who has her') o.since=w.now-U.GLANCE-.2 local at=U.GazeAt(st) check(at and (at.x-h[1])*fx+(at.y-h[2])*fy>80 and at.z<h[3],'then before her')
   function ply:EyePos() return Vector(h[1]+fx*150,h[2]+fy*150,h[3]) end check(U.GazeAt(st)==nil,'one before her is looked at') st.drag,o.gaze,o.since,st.tiedBy=drag,gaze,since,tied
  end
  -- Whom she looks at: who has her, most of the time; and at the hold, up, aside and at the floor too.
  check(looks.holder>steps*.4 and looks.holder<steps*.85,'who has her: '..looks.holder/steps) for _,what in ipairs({'grip','up','aside','floor'}) do check((looks[what] or 0)>steps*.01,'and '..what..': '..(looks[what] or 0)/steps) end
  -- Exhausted: nothing is left but the neck.
  st.fatigue=1 hold(3)
  for k=1,4 do check((st.muscle.limbs[k].k or 0)<.02,'a tired limb hangs: '..k..' '..tostring(st.muscle.limbs[k].k)) end
  st.fatigue=0
  -- The limb the gun has is the gun's.
  -- And with the one pull at the hold she draws herself up by it: all of her but that arm, for a moment.
  st.drag.body=5 local up,arm,other=0,0,0
  math.randomseed(5) hold(20,function(o)
   check((o.limbs[1].k or 0)<.05 or w.now-o.at<.4,'the held arm is left alone: '..tostring(o.limbs[1].k))
   -- (All of her together: what her limbs do to her trunk comes to nothing in the sum.)
   local sum,mass=Vector(),0 for i=0,17 do local b=rag.bodies[i] sum=sum+b.vel*b.mass mass=mass+b.mass end local rise=sum:Length()/mass
   if o.state=='test' then up=math.max(up,rise) else other=math.max(other,rise) end
   arm=math.max(arm,math.abs(rag.bodies[6].vel.z))
  end)
  local weight=600*dt
  check(up>weight*.25 and up<weight*1.25,'drawn up for a moment, less the more it is worn: '..up..' of '..weight) check(other<weight*.01,'and otherwise nothing moves her from nowhere: '..other) check(arm<weight*.5,'not the arm it hangs by: '..arm)
  st.drag.body=2
  -- The slider at 0: it only hangs.
  w.set('mmdhl_active_ragdoll_struggle',0) hold(4) seen={} hold(8,function(o) seen[o.state]=true end)
  check(not seen.bout and seen.hang,'no struggle asked for, none given')
  U.End(st) check(not st.muscle,'done')
  w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
 end
end

-- Death: the legs give first and bear less and less, nothing new is begun, and a shot in the head ends it at once.
function scenarios.dying_muscles()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local U=A.Muscles
 local dt=engine.TickInterval()
 local function die(how)
  local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
  local list={}
  local base=stood(A,rag,st,0)
  st.bind.standing=nil
  local steps=0
  for n=1,math.floor(2/dt) do
   stood(A,rag,st,0) w.advance(dt)
   local on=U.Die(st,w.now,dt,how)
   list[n]=rag.bodies[2].vel.z
   if not on then break end steps=n
  end
  return list,steps*dt,st
 end
 local up,lasts,st=die()
 check(lasts>.9 and lasts<1.6,'over a moment: '..lasts)
 local g=600*dt
 check(up[1]>.4*g and up[1]<=g+1e-6,'at first her legs bear most of her: '..up[1]..' of '..g)
 local late=up[math.floor(.75/dt)] check(late<up[1]*.6,'less and less')
 near(up[math.floor(1.1/dt)] or 0,0,.05,'then nothing')
 local _,quick=die('head') check(quick<.25,'a shot in the head ends it: '..quick)
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- What she does over the engine's balance (active_acts.lua): the jolt of a hit, gestures, the end of a reaction, what she
-- tells of herself.
function scenarios.acts()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local X=A.Acts
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local dt=engine.TickInterval()
 stood(A,rag,st)
 -- A jolt: the struck arm first, what it hangs on after it, all of it gone in a quarter of a second.
 local arm=rag.bodies[9].pos
 X.Jolt(st,w.now,9,arm.x+2,arm.y,arm.z-4,0,1,0,1)
 local first,later
 for n=1,math.floor(.4/dt) do
  local m=X.Over(st,w.now,dt)
  if n==1 then first={} for k=1,#m,5 do first[m[k]]=m[k+4] check(m[k+4]>0 and m[k+4]<=1,'a share') end end
  if m and w.now-10>0 and n*dt>.06 and not later then later={} for k=1,#m,5 do later[m[k]]=true end end
  w.advance(dt)
 end
 check(first[9] and not first[2] and not first[3],'at once only what was struck') check(later[2] and later[3],'then what it hangs on, and the head')
 check(not st.jolt and X.Over(st,w.now,dt)==nil,'and it is over')
 -- Two hits together are not twice one.
 X.Jolt(st,w.now,2,0,0,120,0,1,0,1) local one=st.jolt[1][3]^2+st.jolt[1][2]^2
 math.randomseed(1) for _=1,6 do X.Jolt(st,w.now,2,0,0,120,0,1,0,1) end check(st.jolt[1][3]^2+st.jolt[1][2]^2<one*1.4,'a burst does not add up without end') st.jolt=nil
 -- Gestures: arms only; the stronger wins, the weaker waits; gone when its time is up.
 check(X.Gesture(st,'sore',1) and X.Gesture(st,'guard',.5) and not X.Gesture(st,'hug',1) and st.gesture.what=='guard','a guard before a sore place')
 local still={} for k=1,126 do still[k]=0 end
 local bodies={} for _=1,math.floor(.4/dt) do local m=X.Arms(st,still,w.now,dt) if m then for k=1,#m,5 do bodies[m[k]]=true end end w.advance(dt) end
 check(bodies[5] and bodies[6] and bodies[7] and bodies[9] and bodies[10] and bodies[11],'both arms') check(bodies[2] and bodies[4] and bodies[8],'and the chest they push against')
 for i in pairs(bodies) do check(i==2 or i>=4 and i<=11,'neither the hips nor the legs nor the head: '..i) end
 check(st.over==true and A.Drive.FreeArms~=nil,'the arms are its own')
 -- Its time is up: the hands come down before it, and only then are they the engine's again.
 w.advance(.2) X.Arms(st,still,w.now,dt) local down=0 for _=1,math.floor(.4/dt) do w.advance(dt) X.Arms(st,still,w.now,dt) if st.reading.limbs[1].k>.3 then down=down+dt end end
 check(not st.gesture and st.over==true and down>.3,'brought down, not dropped: '..down)
 for _=1,math.floor(3/dt) do X.Arms(st,still,w.now,dt) w.advance(dt) end check(not st.gesture and not st.over and X.Arms(st,still,w.now,dt)==nil,'and let go')
 -- The way back to her animation waits while her hands are in the middle of something, for a while; not for a hand that rests
 -- on a wound or a wall.
 st.gesture,st.over,st.busyAt=nil,nil,nil check(not X.Busy(st,w.now),'nothing to wait for')
 for what,waits in pairs({brow=true,crown=true,guard=true,sore=false,lean=false}) do st.gesture={what=what,at=w.now,till=w.now+1,seed=.5} st.busyAt=nil check(X.Busy(st,w.now)==waits,what..': '..tostring(waits)) end
 st.gesture=nil st.over=true st.busyAt=nil check(X.Busy(st,w.now),'nor while they come down') local waited=0 while X.Busy(st,w.now) and waited<9 do w.advance(.1) waited=waited+.1 end check(waited>1.5 and waited<4,'but not for ever: '..waited)
 st.gesture,st.over,st.busyAt=nil,nil,nil
 -- The hand that keeps a gun does none of it, and what takes one hand is the other's: she may be pointing it.
 for _,what in ipairs({'guard','sore','crown','brow','hug'}) do for _,seed in ipairs({.2,.8}) do
  st.reading=nil st.gun={kept=true,size='small'} st.woundSpot={0,0,0,2} X.Gesture(st,what,.5) st.gesture.seed=seed
  local with={} for _=1,math.floor(.4/dt) do local m=X.Arms(st,still,w.now,dt) if m then for k=1,#m,5 do with[m[k]]=true end end w.advance(dt) end
  check(with[5] and with[6] and not (with[9] or with[10] or with[11]),'the left one alone: '..what..' '..seed) st.gun=nil st.gesture=nil st.over=nil
 end end
 st.reading=nil w.advance(1)
 -- The end of a reaction: once a hit, the wound first, then a breath; a new hit ends it.
 st.phase='react' st.onFeet=true st.speed=0 st.held=nil st.hitAt=w.now st.hitAmount=12 st.woundSpot={0,0,2,2}
 X.Coda(st,w.now) check(not st.coda,'not at once')
 local told={} mmdhl.life={Happen=function(ent,what,strength) told[#told+1]=what check(ent==rag and strength>=0 and strength<=1,'the body, a share') return true end,Feel=function() return true end}
 w.advance(X.CODA_AFTER+.01) local looked=0
 for _=1,math.floor(6/dt) do X.Coda(st,w.now) if X.LooksAt(st) then looked=looked+dt end w.advance(dt) end
 check(looked>.4 and looked<1.7,'she looks at the wound: '..looked)
 local sighs=0 for _,x in ipairs(told) do if x=='sigh' then sighs=sighs+1 end end check(sighs==1,'and lets her breath go, once: '..sighs)
 st.hitAt=w.now X.Coda(st,w.now) check(not st.coda,'a new hit ends it')
 -- The life layer and other add-ons are told each thing once in a while, and nothing breaks without either.
 told={} X.Tell(st,'effort',2) X.Tell(st,'effort',1) check(#told==1,'not twice in a row') w.advance(1) X.Tell(st,'effort',1) check(#told==2,'but again')
 local heard for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveFeeling' then heard=x end end check(heard and heard[2]==rag and heard[4]=='effort' and heard[5]==1,'other add-ons hear it')
 mmdhl.life=nil w.advance(1) X.Tell(st,'effort',1) X.Feed(st,w.now)
 -- Forgotten: nothing of it stays.
 X.Jolt(st,w.now,2,0,0,120,0,1,0,1) X.Gesture(st,'guard',1) X.Forget(st) check(not st.jolt and not st.gesture and not st.coda and not st.over,'nothing stays')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- A get-up at her own pace, the steps a shot leaves her, her shoulders, and the way back to her animation limb by limb.
function scenarios.own_pace_model()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local X=A.Acts
 -- Fresh she is quicker than the clip, hurt slower, and only the badly hurt may fail once.
 check(X.RisePlan(1,false,3.3,.5,.9,0).pace>1.1 and X.RisePlan(.1,false,3.3,.5,.5,1).pace<.95,'the worse, the slower')
 check(X.RisePlan(1,false,3.3,.5,.9,0).rest==0 and X.RisePlan(.2,false,3.3,.5,.5,1).rest>.7,'a rest for the hurt')
 do local calm,hot=X.RisePlan(.6,false,3.3,.5,.5,0),X.RisePlan(.6,false,3.3,.5,.5,0,true) check(hot.pace>calm.pace*1.2 and hot.rest<calm.rest*.5+.01 and hot.lasts<calm.lasts*.8 and X.RisePlan(1,false,3.3,1,.5,0,true).pace<=1.55,'one that is after a player is up sooner, but is not snatched up') end
 check(not X.RisePlan(.9,true,3,.5,.5,0).fail and X.RisePlan(.2,true,3,.5,.5,0).fail and not X.RisePlan(.2,true,3,.5,.5,1).fail,'a failed try for the badly hurt, not always')
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 for _,share in ipairs({0,.3,.7,1}) do for _,back in ipairs({true,false}) do
  -- Played out on a made-up clock it comes to its end in the time it says.
  local plan=X.RisePlan(share,back,3.3,.5,.5,0)
  st.phase='rise' st.clip=true st.risePlan=plan plan.began=w.now
  w.getUp={3.3,0} w.riseAt=0 w.pace=1
  local t,dt,least,backward=0,engine.TickInterval(),9,false
  local first
  while w.riseAt<3.3 and t<20 do X.Rise(st,w.now) first=first or w.pace least=math.min(least,w.pace) backward=backward or w.pace<0 w.riseAt=math.max(0,w.riseAt+w.pace*dt) t=t+dt w.advance(dt) end
  check(w.riseAt>=3.3 and t<=plan.lasts+1,'up in its time: '..t..' of '..plan.lasts) check(first<plan.pace*.5,'slowly at first')
  check(backward==(share<.4),'only the badly hurt sinks back: '..share)
  w.getUp=nil
 end end
 -- Whether a hit takes one down, and when.
 check(A.FallShare(.02,1)<.03 and A.FallShare(.02,1,true)<.05 and A.FallShare(0,1,true)==0,'a scratch takes nobody\'s legs away')
 check(A.FallShare(.12,.88)<.2 and A.FallShare(.27,.73)>.25 and A.FallShare(.27,.73)<.4 and A.FallShare(.27,.2)>.45 and A.FallShare(.6,.2)>.9 and A.FallShare(1,0)<=.95 and A.FallShare(.3,.7,true)>A.FallShare(.3,.7),'the harder, the likelier')
 check(A.GivesWay(.3,.7,false,.99,.5)==nil and A.GivesWay(.3,.7,false,nil)==nil,'most keep their feet') for r=0,1,.05 do local s=A.GivesWay(.9,.05,true,0,r) check(s>=.25 and s<=1.2,'or their legs give a moment later: '..s) end
 -- A custom joint wins. The opposite bounds on x and y allow a hanging arm on either side.
 local own={schema=1,bodies={['ValveBiped.Bip01_L_UpperArm']={limits={x={-1,1,2}},massBias=3}}}
 local p=A.WithShoulders(own)
 check(p~=own and own.bodies['ValveBiped.Bip01_R_UpperArm']==nil and p.bodies['ValveBiped.Bip01_L_UpperArm'].limits.x[3]==2 and p.bodies['ValveBiped.Bip01_L_UpperArm'].massBias==3,'the player\'s own stay as they are')
 local l,r=p.bodies['ValveBiped.Bip01_L_UpperArm'].limits,p.bodies['ValveBiped.Bip01_R_UpperArm'].limits
 check(l.y[1]==-42 and l.y[2]==67 and r.y[2]==-l.y[1] and r.y[1]==-l.y[2] and r.z[1]==-96 and A.WithShoulders(nil).schema==1,'mirrored carrier limits')
 -- (An arm that hangs, as an idle animation had it, in the game: L 40, 40, 16; R -25, -45, 15.)
 for name,at in pairs({['ValveBiped.Bip01_L_UpperArm']={40,40,16},['ValveBiped.Bip01_R_UpperArm']={-25,-45,15}}) do
  for k,axis in ipairs({'x','y','z'}) do local r=A.SHOULDERS[name][axis] check(at[k]>r[1]+15 and at[k]<r[2]-15,'an arm that hangs is well inside: '..name..' '..axis) end
 end
 -- The way back: from the one pose to the other, whole at every moment, the head before the hands.
 local J=A.Moves.Joints(st.bind,st.rig)
 local from,to={},{}
 A.Place(st.bind,st.bind.stand,0,0,0,0,from) A.Place(st.bind,st.bind.stand,6,3,0,0,to)
 -- (Arms and head turned in the one.)
 for i=3,11 do from[i*6+5]=from[i*6+5]+50 end
 A.BlendStaged(J,from,from,0,from)
 local function turned(a,b,i) local k=i*6 local ax,ay,az,aw=A.AngleQuat(a[k+4],a[k+5],a[k+6]) local bx,by,bz,bw=A.AngleQuat(b[k+4],b[k+5],b[k+6]) return 2*math.deg(math.acos(math.min(1,math.abs(ax*bx+ay*by+az*bz+aw*bw)))) end
 local out={}
 A.BlendStaged(J,from,to,0,out) for i=0,17 do near(turned(out,from,i),0,.05,'as it was: '..i) end
 A.BlendStaged(J,from,to,1,out) for i=0,17 do near(turned(out,to,i),0,.05,'as it will be: '..i) for a=1,3 do near(out[i*6+a],to[i*6+a],.02,'where it will be: '..i) end end
 for k=.1,.9,.1 do
  A.BlendStaged(J,from,to,k,out)
  for i=1,17 do
   local q,j=A.BLEND_PARENT[i]*6,J[i] local x,y,z,v=A.AngleQuat(out[q+4],out[q+5],out[q+6]) local ex,ey,ez=A.QRot(x,y,z,v,j.ax,j.ay,j.az)
   near(out[i*6+1],out[q+1]+ex,1e-3,'on its joint') near(out[i*6+3],out[q+3]+ez,1e-3,'on its joint')
  end
  if k>.25 and k<.75 then check(turned(out,to,3)<turned(out,to,7) and turned(out,to,3)<turned(out,to,11),'the head before the hands') end
 end
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The life layer has the face (mmdhl.life): while it owns a character this feature writes no morph, no eye and no finger
-- of a living one, gives back what it had written, and tells it what only it knows; without it all goes on as before.
function scenarios.life_layer()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local tick=function(n) for _=1,n or 1 do w.advance(M.FACE_EVERY+.01) w.tick() end end
 local npc=w.char({asset='asset',health=40,full=40,pos=Vector(5,6,100)})
 npc:TakeDamageInfo(w.damage(6)) local rag=w.created[1] local st=A.Driven()[rag]
 local writes,eyes=0,0
 local set=mmdhl.SetMorphWeight mmdhl.SetMorphWeight=function(ent,...) if ent==rag or ent==npc then writes=writes+1 end return set(ent,...) end
 local look=rag.SetEyeTarget function rag:SetEyeTarget(v) eyes=eyes+1 if look then return look(self,v) end end
 tick(6) check(writes>0,'without the layer the face is this feature\'s')
 local said,bodies,hands,looks={},{},{},{}
 local theirs,her=true,.5
 mmdhl.life={Owns=function(e) return theirs and (e==rag or e==npc) end,Happen=function() return true end,Feel=function(e,who,name,x) said[name or 'over']=x or true return true end,
  Body=function(e,who,kind,held) bodies[#bodies+1]={kind,held} return true end,Hands=function(e,who,l,r) hands[#hands+1]={l,r} return true end,
  LooksAt=function() return Vector(50,6,130),her end,Look=function(e,who,to,interest) looks[#looks+1]={to,interest} return true end}
 -- Taken over: given back in that moment, then not a word more.
 -- (Hit again meanwhile: that is when a face of this feature's would show.)
 tick(1) writes,eyes=0,0 tick(3) npc:TakeDamageInfo(w.damage(5)) tick(40)
 check(writes==0 and eyes==0,'not one write while the layer has her: '..writes..' '..eyes)
 check(st.gazePoint and st.gazePoint.x==50,'her neck goes after the layer\'s eyes')
 check(#bodies==1 and bodies[1][1]=='driven' and bodies[1][2]==false,'told once what moves her') check(#hands==1 and hands[1][1]==false and hands[1][2]==false,'her hands are this feature\'s')
 st.held=true w.advance(.3) A.Acts.Feed(st,w.now) check(bodies[#bodies][2]==true,'and that she is held') st.held=nil
 -- Whom she looks at is whom her eyes are to find: never one whom she avoids (below 0).
 do
  local own,ply,n=A.Acts.LooksAt,w.player({pos=Vector(90,0,0)}),#looks
  A.Acts.LooksAt=function() return Vector(1,2,3) end w.advance(.3) A.Acts.Feed(st,w.now) A.Acts.LooksAt=function() end check(#looks==n+1 and looks[#looks][1].y==2,'where it hurts')
  st.drag={ply=ply} w.advance(.3) A.Acts.Feed(st,w.now) st.drag=nil A.Acts.LooksAt=own check(#looks==n+2 and looks[#looks][1]==ply and looks[#looks][2]>looks[#looks-1][2],'who holds her, more than that')
 end
 check(#looks>0,'told whom she looks at') for _,l in ipairs(looks) do check(l[1]~=nil and l[2]>0 and l[2]<=1,'her eyes are to find them: '..tostring(l[2])) end
 -- And one whom the layer says she avoids is nobody for her neck to turn to.
 her=-.5 check(A.Acts.TheirLook(rag)==nil,'her neck does not turn to whom she avoids') her=.5 check(A.Acts.TheirLook(rag).x==50,'and does to the others')
 -- Another add-on that listens and fails: its own mistake, told on the console, and nothing ends.
 local wrong=ErrorNoHalt local lines={} ErrorNoHalt=function(s) lines[#lines+1]=s end hook.Add('MMDHLActiveFeeling','theirs',function() error('theirs') end)
 A.Acts.Tell(st,'sigh',.5) hook.Remove('MMDHLActiveFeeling','theirs') ErrorNoHalt=wrong check(#lines==1 and lines[1]:find('MMDHLActiveFeeling',1,true) and lines[1]:find('theirs',1,true),'told: '..tostring(lines[1]))
 -- Back to her animation: her hands are the layer's from the first moment of it.
 local phase=st.phase st.phase='return' A.Guns.BodyHands(st,{},w.now,false) check(hands[#hands][1]==nil and hands[#hands][2]==nil,'given back as she goes back')
 local n=#hands A.Guns.BodyHands(st,{},w.now,false) check(#hands==n,'once') st.phase=phase A.Guns.BodyHands(st,{},w.now,false) check(hands[#hands][1]==false,'taken again when she is hit meanwhile')
 -- She lies as the game's own ragdoll: limp, and nothing is left of what she strained or feared.
 said.effort,said.over=.55,nil A.Acts.Rests(st) check(said.over==true and bodies[#bodies][1]=='limp' and bodies[#bodies][2]==false,'nothing of it stays while she lies')
 w.advance(.3) A.Acts.Feed(st,w.now) check(bodies[#bodies][1]=='driven','and it begins anew when she gets up')
 -- A living character of the layer's is left alone too.
 local other=w.char({asset='asset',health=40,full=40,pos=Vector(300,6,100)}) local was=w.M.Acts.Theirs check(was(rag)==true and was(other)==false and was(nil)~=true,'each asked by itself')
 -- Every way out gives her hands back.
 n=#hands A.Acts.Forget(st) check(#hands==n+1 and hands[#hands][1]==nil and hands[#hands][2]==nil,'however she is let go') A.Acts.Forget(st) check(#hands==n+1,'once') w.tick()
 -- The layer switched off: today's face again.
 theirs=false writes=0 npc:TakeDamageInfo(w.damage(4)) tick(8) check(writes>0,'and back again')
 -- Without a layer at all nothing is asked.
 mmdhl.life=nil tick(3) check(A.Acts.Theirs(rag)==false,'no layer')
 mmdhl.SetMorphWeight=set
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- An arm that is inside the body when the engine gives it back (hosted, the upper arms pass the trunk): it goes on
-- passing it until it is out. Told to collide at once, the game threw it out at 12,000 degrees a second.
function scenarios.arms_inside()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local D=A.Drive local NO=D.NO_SELF
 -- Every body a cube of 4, each 40 from the next: nothing touches, but for what is put there.
 local cube={points={},faces={},centre=Vector(),mins=Vector(-2,-2,-2),maxs=Vector(2,2,2)}
 for x=-2,2,4 do for y=-2,2,4 do for z=-2,2,4 do cube.points[#cube.points+1]=Vector(x,y,z) end end end
 cube.faces={{0,1,3},{0,3,2},{4,6,7},{4,7,5},{0,4,5},{0,5,1},{2,3,7},{2,7,6},{0,2,6},{0,6,4},{1,5,7},{1,7,3}}
 local hulls={} for i=0,17 do hulls[i]={points=cube.points,faces=cube.faces,centre=cube.centre,mins=cube.mins,maxs=cube.maxs} end
 local shapes=A.Bodies.Shapes A.Bodies.Shapes=function() return hulls end
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local function apart() for i=0,17 do rag.bodies[i].pos=Vector(i*40,0,100) end end
 apart()
 check(st.host and rag.bodies[5]:HasGameFlag(NO) and rag.bodies[9]:HasGameFlag(NO) and not rag.bodies[6]:HasGameFlag(NO),'hosted, the upper arms pass the trunk')
 -- The left upper arm in the chest, the right one clear of everything.
 rag.bodies[5].pos=rag.bodies[2].pos+Vector(1,.5,0)
 check(D.ArmIntersects(st,5) and not D.ArmIntersects(st,9) and not D.ArmIntersects(st,6),'which is inside')
 -- The edge of it: inside by any little is inside (the game throws it out), and so is a gap under D.CLEAR; square and turned.
 local function at(x,turned) rag.bodies[5].ang=Angle(0,turned or 0,0) rag.bodies[5].pos=rag.bodies[2].pos+Vector(x,0,0) return D.ArmIntersects(st,5) end
 check(at(3.7),'three tenths deep') check(at(3.9),'a tenth deep') check(at(4+D.CLEAR*.5),'as good as touching') check(not at(4+D.CLEAR*1.5),'clear') check(D.CLEAR>0 and D.CLEAR<.1,'a small gap')
 check(at(4.4,45),'by its corner, turned') check(at(4.8,45),'by the very corner') check(not at(4.95,45),'clear of it')
 for x=4.1,9,.35 do for turned=0,90,15 do check(not at(x+.9,turned),'and further off') end end
 rag.bodies[5].ang=Angle(0,0,0) rag.bodies[5].pos=rag.bodies[2].pos+Vector(1,.5,0)
 -- What a look asks of the game: where each body is, and nothing for its corners and planes.
 local asked,own=0,{}
 for _,p in pairs(rag.bodies) do for _,f in ipairs({'GetPos','GetAngles','LocalToWorld','WorldToLocal'}) do local g=p[f] own[#own+1]={p,f,rawget(p,f)} p[f]=function(...) asked=asked+1 return g(...) end end end
 D.ArmIntersects(st,5) check(asked>0 and asked<=36,'the calls of one look: '..asked) asked=0 local at=D.Places(st) for _,i in ipairs({4,5,8,9}) do D.ArmIntersects(st,i,at) end check(asked<=36,'and of four together: '..asked)
 asked=0 D.LegsIntersect(st) check(asked<=36,'and of the legs: '..asked)
 for _,o in ipairs(own) do o[1][o[2]]=o[3] end
 D.End(st)
 check(rag.bodies[5]:HasGameFlag(NO),'inside, it still passes') check(not rag.bodies[9]:HasGameFlag(NO),'clear, it meets the body again at once')
 w.advance(.2) D.SettleTick(w.now) check(rag.bodies[5]:HasGameFlag(NO),'for as long as it is inside')
 -- A corpse that sleeps is not looked at, however long it lies; woken, it is.
 local looks,look=0,D.ArmIntersects D.ArmIntersects=function(...) looks=looks+1 return look(...) end
 for _,p in pairs(rag.bodies) do p.asleep=true end for _=1,20 do w.advance(.2) D.SettleTick(w.now) end check(looks==0 and rag.bodies[5]:HasGameFlag(NO),'nothing to look at while it sleeps')
 for _,p in pairs(rag.bodies) do p.asleep=nil end w.advance(.2) D.SettleTick(w.now) check(looks==1,'one look when it wakes') D.ArmIntersects=look
 rag.bodies[5].pos=Vector(200,40,100) D.SettleTick(w.now) check(rag.bodies[5]:HasGameFlag(NO),'(looked at now and then, not every tick)')
 w.advance(.2) local checks=rag.bodies[5].filterChecks or 0 D.SettleTick(w.now)
 check(not rag.bodies[5]:HasGameFlag(NO) and rag.bodies[5].filterChecks==checks+1,'out, it meets it again')
 w.advance(1) checks=rag.bodies[5].filterChecks D.SettleTick(w.now) check(rag.bodies[5].filterChecks==checks,'and is not looked at any more')
 -- Taken again while one waits: what it was made with is known, not what was left on it.
 D.Begin(st) rag.bodies[5].pos=rag.bodies[2].pos+Vector(1,.5,0) D.End(st) check(rag.bodies[5]:HasGameFlag(NO),'inside again')
 D.Begin(st) check(st.keep[5].self==false,'its own flag, not ours') apart() D.End(st) check(not rag.bodies[5]:HasGameFlag(NO),'given back as it was')
 -- While a get-up's clip holds every part all of its arms pass; let go, one that is still inside waits.
 D.Begin(st) D.FreeArms(st,true) check(rag.bodies[6]:HasGameFlag(NO) and rag.bodies[11]:HasGameFlag(NO),'the clip\'s arms pass')
 rag.bodies[6].pos=rag.bodies[1].pos+Vector(1,0,0) D.FreeArms(st,false)
 check(rag.bodies[6]:HasGameFlag(NO) and not rag.bodies[11]:HasGameFlag(NO) and rag.bodies[5]:HasGameFlag(NO),'the one inside waits, the others are as they were')
 apart() w.advance(.2) D.SettleTick(w.now) check(not rag.bodies[6]:HasGameFlag(NO),'out')
 A.Bodies.Shapes=shapes
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The ground under a body: at once when it has none or has left it, else a share a tick; none at all while the engine
-- leaves the body out of its steps, and fresh ground when it has it again somewhere else.
function scenarios.ground_shares()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local W=A.World
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 check(W.NeedsNow(nil,0,0,0)==true and st.patch~=nil,'a body has ground from its first step')
 local p=st.patch local mid=p.x0+p.cell*(p.cells-1)/2 local z=p.top-A.PATCH_ABOVE
 check(not W.NeedsNow(p,mid,mid,z) and W.NeedsNow(p,p.x0,mid,z) and W.NeedsNow(p,mid,mid,z+60) and W.NeedsNow(p,mid,mid,z-60),'at once over its edge or at another height')
 -- Lying or carried it is taken no ground, however old.
 local at=st.hips A.Muscles.Begin(st,'held',w.now)
 local taken=0 local sample,some=W.Sample,W.SampleSome
 W.Sample=function(...) taken=taken+1 return sample(...) end W.SampleSome=function(...) taken=taken+1 return some(...) end
 st.patch.at=-1e9 for _=1,40 do w.advance(engine.TickInterval()) A.Drive.Before(st,w.now) end check(taken==0,'none while the engine rests')
 -- Let go four rooms further on: ground there before the engine's next step.
 for i=0,17 do rag.bodies[i].pos=rag.bodies[i].pos+Vector(900,0,0) end
 A.Muscles.End(st) check(taken==1 and st.patch.x0>500,'fresh ground where it is now: '..st.patch.x0)
 -- A corpse needs none.
 A.Muscles.Begin(st,'die',w.now) st.dead=true st.patch.at=-1e9 A.Muscles.End(st,true) check(taken==1,'none for the dead')
 W.Sample,W.SampleSome=sample,some st.dead=nil
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The shoulders of the library's characters: their joints are built at their spawn, and server.lua asks anatomy.lua for the
-- ranges. A character of the library has the wide shoulders only through that (three sessions in the game were filmed
-- without them: only a fit from Sandbox's list had been given them).
function scenarios.spawn_shoulders()
 local w=game('server',true,{drive=true})
 local A,P=w.M,mmdhl.anatomy
 local own={schema=1,bodies={['ValveBiped.Bip01_L_UpperArm']={limits={x={-1,1,2}}}}}
 local function wide(profile) local b=profile and profile.bodies and profile.bodies['ValveBiped.Bip01_R_UpperArm'] return b~=nil and b.limits~=nil and b.limits.y~=nil and b.limits.y[1]==-67 end
 -- Off, a spawn has what it had, the same table.
 check(P.SpawnPhysics({role='citizen',physicsOverrides=own})==own and P.SpawnPhysics({role='citizen'})==nil,'off: as it was')
 w.set('mmdhl_active_ragdoll',1)
 for _,role in ipairs({'citizen','combine'}) do
  local p=P.SpawnPhysics({role=role,physicsOverrides=own})
  check(wide(p) and p~=own and own.bodies['ValveBiped.Bip01_R_UpperArm']==nil and p.bodies['ValveBiped.Bip01_L_UpperArm'].limits.x[1]==-1,'an NPC\'s, the player\'s own kept: '..role)
  check(wide(P.SpawnPhysics({role=role})),'and one with no profile: '..role)
 end
 -- A ragdoll, a player's model, a dancer: not this feature's.
 for _,role in ipairs({'ragdoll','player','arms','dance'}) do check(P.SpawnPhysics({role=role,physicsOverrides=own})==own,'not a '..role) end
 check(P.SpawnPhysics({physicsOverrides=own})==own and P.SpawnPhysics(nil)==nil,'nor one with no role')
 -- The editor's way back, through the function it calls: only the player's own is left, also when the switch is off again.
 for _,on in ipairs({1,0}) do
  local spawned=(w.set('mmdhl_active_ragdoll',1) or P.SpawnPhysics({role='citizen',physicsOverrides=own})) w.set('mmdhl_active_ragdoll',on)
  local saved=P.WithoutHardLimits(spawned) local n=0 for _ in pairs(saved.bodies or {}) do n=n+1 end
  check(n==1 and saved.bodies['ValveBiped.Bip01_L_UpperArm'].limits.x[2]==1 and saved.bodies['ValveBiped.Bip01_L_UpperArm'].limits.y==nil,'the editor sees the player\'s own alone: '..on)
 end
 w.set('mmdhl_active_ragdoll',0) check(P.SpawnPhysics({role='citizen',physicsOverrides=own})==own,'off again') check(not w.errors,w.errors)
end

-- One who is thrown off her balance has it back within a few steps, or goes down: no stagger runs on for ever.
function scenarios.stagger()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local X=A.Acts
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local dt=engine.TickInterval()
 -- Goes `far` units at `speed`, and says how far it had come when it gave up its feet (nil: it never did).
 local function go(speed,far)
  local before,way=w.called('CatchFall'),0
  st.onFeet,st.speed=true,speed
  while way<far do X.Stagger(st,w.now) if w.called('CatchFall')>before then return way end st.hips.x=st.hips.x+speed*dt way=way+speed*dt w.advance(dt) end
 end
 local function stand(seconds) st.speed=5 for _=1,math.ceil(seconds/dt) do X.Stagger(st,w.now) w.advance(dt) end end
 st.stagger,st.ran=nil,0
 check(go(90,125)==nil,'a few steps are hers') stand(.3) check(st.stagger==nil,'she stood')
 check(go(90,125)==nil,'and begins anew after that') stand(.05) check(st.stagger~=nil,'one slow moment is no stand')
 local way=go(90,200) check(way~=nil and way<60,'the two together are too far: '..tostring(way))
 for _=1,20 do st.stagger=nil way=go(120,400) check(way and way>A.Acts.STAGGER[1]-3 and way<A.Acts.STAGGER[2]+6,'down within the limits: '..tostring(way)) end
 -- One who ran has room to run out; a slow sway never counts.
 st.stagger,st.ran=nil,200 way=go(150,600) check(way and way>A.Acts.STAGGER[1]+115,'a runner: '..tostring(way))
 st.stagger,st.ran=nil,0 check(go(A.Acts.STAGGER_SLOW-3,900)==nil and st.stagger==nil,'a sway is no stagger')
 -- In a train at 300 she stands, and what she staggers there is counted against its floor.
 local function ride(own,far) local before,way=w.called('CatchFall'),0 st.onFeet=true st.groundX,st.groundY,st.speed=300,0,300+own rag.bodies[0].vel=Vector(300+own,0,0)
  while way<far do X.Stagger(st,w.now) if w.called('CatchFall')>before then return way/300*own end st.hips.x=st.hips.x+(300+own)*dt way=way+300*dt w.advance(dt) end end
 st.stagger,st.ran=nil,0 check(ride(0,2400)==nil,'she stands in a train') st.stagger=nil way=ride(120,2400) check(way and way>A.Acts.STAGGER[1]-6 and way<A.Acts.STAGGER[2]+8,'and staggers against its floor: '..tostring(way))
 st.groundX,st.groundY,st.stagger=nil,nil,nil rag.bodies[0].vel=Vector()
 -- Off her feet it is over; the engine has her fall already.
 go(90,60) st.onFeet=false X.Stagger(st,w.now) check(st.stagger==nil,'off her feet') st.onFeet=true
 -- The player's switch for it (0 keeps it stepping), and none in the gun.
 local calls,own=0,X.Stagger X.Stagger=function() calls=calls+1 end
 local function tick() w.advance(dt) w.tick() end
 st.phase='react' tick() local with=calls w.set('mmdhl_active_ragdoll_step_limit',0) tick() check(with>0 and calls==with,'only with the step limit: '..with..' '..calls)
 w.set('mmdhl_active_ragdoll_step_limit',1) X.Stagger=own
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- How a get-up begins and how it is followed. The engine left the body alone while it lay; the agent it had still knew the
-- pose from before, and the clip began by throwing the trunk about. And told to be where the clip is in the very next tick,
-- the body shook against all it touched.
function scenarios.smooth_rise()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local D=A.Drive
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local dt=engine.TickInterval()
 local function tick() w.advance(dt) w.tick() end
 tick() local lead=w.last('Lead') check(lead~=nil and math.abs(lead[4]-dt)<1e-9,'on its feet its own motion is a tick\'s work')
 -- It lies, its own muscles have it; then it gets up.
 w.getUp={3.3,0} st.phase='floor' st.phaseAt=w.now st.floorFor=.5 D.FloorMotion(st,true)
 check(st.muscle and st.muscle.kind=='lie' and w.paused[st.id]==true,'it lies, the engine rests')
 local renews,ups=w.called('Renew'),w.called('GetUp')
 for _=1,400 do tick() if st.phase=='rise' then break end end
 check(st.phase=='rise' and w.called('GetUp')==ups+1 and not w.paused[st.id] and not st.muscle,'it gets up: '..tostring(st.phase))
 check(w.called('Renew')==renews+1,'with a fresh agent')
 local order for i=#w.calls,1,-1 do local n=w.calls[i][1] if n=='GetUp' then order='up' elseif n=='Renew' then check(order=='up','made before the clip begins') break end end
 tick() lead=w.last('Lead') check(lead[5]~=nil or st.sync==false,'taken to the clip\'s pose')
 check(math.abs(lead[4]-math.max(dt,D.TRACK_SOON))<1e-9 and D.TRACK_SOON>=.05 and D.TRACK_SOON<=.1,'which it is to reach some ticks on: '..lead[4])
 -- On its feet the trail is drawn in: not in one tick, and it is gone before the engine has the body again.
 local up={phase='react',blendAt=20,blendFor=.3}
 near(D.Soon(up,20,dt),D.TRACK_SOON,1e-9) near(D.Soon(up,20.075,dt),D.TRACK_SOON/2,1e-9) near(D.Soon(up,20.15,dt),dt,1e-9) near(D.Soon(up,20.29,dt),dt,1e-9)
 near(D.Soon({phase='react'},20,dt),dt,1e-9) near(D.Soon({phase='return'},20,dt),dt,1e-9) near(D.Soon({phase='rise'},20,1/10),1/10,1e-9,'never under a tick')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- What the arms do of their own must not push the body: what the chest is given takes the turn of the whole body about its
-- middle out again. Added up here from the motors alone, body by body.
function scenarios.arms_balance()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local X=A.Acts
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag] local dt=engine.TickInterval()
 stood(A,rag,st)
 local function cross(a,b) return Vector(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x) end
 local rad=math.pi/180 local parent=A.Moves.PARENT
 local function turnOf(cmd,motors)
  local q,dw={},{} for i=0,17 do local a=rag.bodies[i]:GetAngles() q[i]={A.AngleQuat(a.p,a.y,a.r)} dw[i]=Vector() end
  for k=1,#motors,5 do local i=motors[k] local n=i*7 dw[i]=Vector(A.QRot(q[i][1],q[i][2],q[i][3],q[i][4],motors[k+1]-cmd[n+4],motors[k+2]-cmd[n+5],motors[k+3]-cmd[n+6])) end
  -- Each body's velocity through its joint, from the hips, which are given nothing.
  local v,at={},{} local mass,middle=0,Vector()
  local base={[0]=Vector()}
  for i=0,17 do
   local b,c=rag.bodies[i],rag.bodies[i]:GetMassCenter() at[i]=b:GetPos()+Vector(A.QRot(q[i][1],q[i][2],q[i][3],q[i][4],c.x,c.y,c.z))
   if i>0 then local j=b:GetPos() local up=parent[i] base[i]=base[up]+cross(dw[up]*rad,j-rag.bodies[up]:GetPos()) end
   v[i]=base[i]+cross(dw[i]*rad,at[i]-b:GetPos())
   mass=mass+b:GetMass() middle=middle+at[i]*b:GetMass()
  end
  middle=middle*(1/mass)
  local sum,arms=Vector(),Vector()
  for i=0,17 do
   local b=rag.bodies[i] local n=b:GetInertia()
   local x,y,z=A.QRot(-q[i][1],-q[i][2],-q[i][3],q[i][4],dw[i].x,dw[i].y,dw[i].z)
   local own=Vector(A.QRot(q[i][1],q[i][2],q[i][3],q[i][4],x*n.x,y*n.y,z*n.z))+cross(at[i]-middle,v[i])*(b:GetMass()*.0254*.0254/rad)
   sum=sum+own if i>=5 and i~=8 then arms=arms+own end
  end
  return sum,arms,dw[2]:Length()
 end
 local cmd={} for i=0,17 do local n=i*7 for k=1,6 do cmd[n+k]=0 end cmd[n+7]=0 cmd[n+5]=i*3 end
 for _,what in ipairs({'guard','hug','crown','brow'}) do
  st.gesture,st.over,st.reading=nil,nil,nil X.Gesture(st,what,1,1)
  local worst,seen,most=0,0,0
  for _=1,20 do
   local m=X.Arms(st,cmd,w.now,dt) w.advance(dt)
   if m then local sum,arms,chest=turnOf(cmd,m) most=math.max(most,chest) if arms:Length()>.05 and chest<A.Muscles.BRACE-.1 then seen=seen+1 worst=math.max(worst,sum:Length()/arms:Length()) end end
  end
  check(seen>=4 and worst<.001,'the whole body is not turned by '..what..': '..string.format('%.4f of what the arms take, %d steps',worst,seen))
  -- (Its body never moves here, so what is asked of the arms grows and grows: the chest is given no more than so much.)
  check(most<=90.1,'and the chest is not thrown about: '..most)
 end
 -- The head's turn is the module's: nothing else is asked for it.
 st.gesture,st.over,st.reading=nil,nil,nil local m=X.Arms(st,cmd,w.now,dt,Vector(10,20,30)) check(#m==5 and m[1]==3 and m[3]==20 and m[5]==1,'the head alone')
 check(X.Arms(st,cmd,w.now,dt)==nil,'and nothing with nothing to do')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- A thing on the head: it ducks, both hands go over its head, one stays, and it looks who did it. A thing from the side, or
-- on another part, is a push like any other. And legs that give.
function scenarios.struck_from_above()
 local w=game('server',true,{drive=true,dice=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local X=A.Acts
 local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag] local dt=engine.TickInterval()
 stood(A,rag,st) st.phase='react' st.onFeet=true
 local top=rag.bodies[3].pos.z
 local function by(body,z,dz) st.jolt,st.gesture,st.over=nil,nil,nil return X.Bonk(st,w.now,body,z,dz,3) end
 check(by(3,top+7,-1)==true and st.gesture.what=='crown' and st.jolt~=nil,'on the head')
 for _,e in ipairs(st.jolt) do check(e[1]>=1 and e[1]<=3 and e[4]==0,'it nods, it is not spun') end
 check(by(3,top+7,-.2)==false and st.gesture==nil and st.jolt==nil,'from the side') check(by(12,top+7,-1)==false and by(2,top-9,-1)==false,'a leg, or below the neck')
 -- Through the game: a crate that meets its head.
 st.gesture,st.over,st.jolt,st.health=nil,nil,nil,100
 local crate=w.prop(20,{pos=Vector(0,0,top+20)})
 local function meets(at,was) A.Drive.touches[#A.Drive.touches+1]={st=st,other=crate,mass=20,was=was,now=was*.15,speed=was:Length(),own=0,pos=at} w.advance(dt) w.tick() end
 meets(rag.bodies[3].pos+Vector(0,0,7),Vector(0,0,-300)) check(st.gesture and st.gesture.what=='crown','the game\'s own word for it: '..tostring(st.gesture and st.gesture.what))
 w.advance(5) st.gesture,st.over,st.jolt=nil,nil,nil st.phase='react' st.met=nil
 meets(rag.bodies[2].pos+Vector(4,0,0),Vector(-300,0,0)) check(not st.gesture or st.gesture.what~='crown','thrown at its chest it is not')
 -- Legs that give: not before their time, once, and only from a stand.
 local falls=w.called('CatchFall') st.onFeet=true st.giveAt=w.now+.5
 X.GiveWay(st,w.now) check(w.called('CatchFall')==falls and st.giveAt~=nil,'a moment later') w.advance(.6)
 local pushes=w.called('Push')
 X.GiveWay(st,w.now) X.GiveWay(st,w.now) check(w.called('CatchFall')==falls+1 and st.giveAt==nil and w.called('Push')==pushes+1,'once')
 -- Which way it sinks: mostly forward, sometimes aside or back (the harness's chest looks along its hips' forward).
 local a=rag.bodies[2]:GetAngles() local F=A.Moves.Joints(st.bind,st.rig).chest.F local qx,qy,qz,qw=A.AngleQuat(a.p,a.y,a.r) local fx,fy=A.QRot(qx,qy,qz,qw,F[1],F[2],F[3])
 local forward,aside,back=0,0,0
 for seed=1,200 do math.randomseed(seed) st.giveAt=w.now X.GiveWay(st,w.now) local p=w.last('Push') local n=math.sqrt(p[6]^2+p[7]^2) check(n>3 and n<60 and p[8]==0,'a small push along the ground: '..n)
  local c=(p[6]*fx+p[7]*fy)/n/math.sqrt(fx*fx+fy*fy) if c>.85 then forward=forward+1 elseif c<-.85 then back=back+1 else aside=aside+1 end end
 check(forward>100 and forward<155 and aside>15 and back>12,'forward, aside, back: '..forward..' '..aside..' '..back)
 falls=w.called('CatchFall')-1
 -- Picked up before they gave, it has forgotten it.
 st.onFeet=true st.phase='react' st.held=true st.giveAt=w.now+5 w.advance(dt) w.tick() check(st.giveAt==nil,'not after it was held') st.held=nil
 st.phase='react' st.giveAt=w.now st.onFeet=false X.GiveWay(st,w.now) check(w.called('CatchFall')==falls+1 and st.giveAt==nil,'not one that is down')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- Every pose an arm is given keeps clear of the end of its shoulder's range: there the game throws an arm about (hands on the
-- crown, elbows out: 1,200 degrees a second, in the module's stage).
-- A get-up takes a body up no faster than bodies get up: the module's lift of all of it, for the one joint that its clip puts
-- under the floor, comes through as slowly; a clip that rises by itself is left alone.
function scenarios.rise_soft()
 local w=game('server',true) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local dt=1/120
 local function clip(height) local p={} for i=0,17 do local n=i*6 p[n+1],p[n+2],p[n+3],p[n+4],p[n+5],p[n+6]=i,2*i,height+i*.5,0,0,0 end return p end
 local st={phaseAt=10} local last,most,all=4,0,0
 for n=0,119 do
  -- (Fifteen inches at once, given back over the clip's first six tenths, on hips that rise eight inches in the second.)
  local t=n*dt local want=4+8*t+15*math.max(1-t/.6,0) local p=clip(want) local down=A.RiseSoft(st,p,4,10+t,dt)
  for i=1,17 do near(p[i*6+3]-p[3],i*.5,1e-9,'all of it alike') end near(want-p[3],down,1e-9) check(down>=0 and (st.riseDown or 0)==down,'and it says by how much')
  local speed=(p[3]-last)/dt if t<.25 then most=math.max(most,speed) end all=math.max(all,p[3]-4-8*t) last=p[3]
 end
 check(most<=A.RISE_SLOW+6,'at first no faster than: '..most) check(all<5,'fifteen inches became '..all) near(last,4+8*119/120,1e-6,'and at the end it is where the clip is')
 -- By itself slow enough: nothing is changed.
 st={phaseAt=10} for n=0,60 do local p=clip(4+10*n*dt) check(A.RiseSoft(st,p,4,10+n*dt,dt)<1e-6,'left alone') end
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The strength of a leg: one that lies has all of its muscle's step and half as much again (a knee is drawn up against the
-- whole leg's weight); one that hangs calmly has a share of it, so that it does not tremble against the game's own solver.
function scenarios.lying_strength()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local U,V=A.Muscles,A.Moves local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag] local dt=engine.TickInterval()
 local function given(kind)
  st.muscle=nil local o=U.Begin(st,kind,w.now) for i=0,17 do rag.bodies[i].spin=Vector() rag.bodies[i].vel=Vector() end
  check(U.Read(st,o)) local joints=V.Joints(st.bind,st.rig) for k=1,4 do o.limbs[k].x=nil o.limbs[k].k=0 end
  -- (A goal far off, at full strength at once: what is measured is the most of one step.)
  U.LimbTo(o,joints,3,U.LEG.tucked,0,0,0,1,1e6,dt) o.limbs[3].k=1 o.trunk=0 U.Work(st,o,dt)
  return rag.bodies[12].spin:Length()
 end
 local lies,hangs=given('lie'),given('held') check(hangs>0 and lies>0,'both move') near(lies/hangs,U.KNEE/U.EASE,.02,'a leg that lies against one that hangs')
 near(lies,U.HARD.leg*U.KNEE*dt,U.HARD.leg*U.KNEE*dt*.02,'all of its strength') st.muscle=nil
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The neck of a body that hangs bears its head: with nothing to turn to, what it gives is the head's weight about the top of
-- the neck, whichever way that lies, and the chest gets the opposite. A turn is paid for at that distance too.
function scenarios.neck_bears()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local D=A.Drive local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag] local head,chest=rag.bodies[3],rag.bodies[2]
 local got={} for _,p in ipairs({head,chest}) do got[p]=Vector() p.ApplyTorqueCenter=function(self,v) got[p]=got[p]+v end end
 A.Muscles.Begin(st,'held',w.now) st.supported=true st.hitHeadPoint=nil st.gazePoint=nil head.gravity=true
 local dt=engine.TickInterval() local m,I=head:GetMass()*.0254*.0254,head:GetInertia()
 for _,r in ipairs({Vector(3,0,1),Vector(0,-4,0),Vector(1,2,-3)}) do
  head.GetMassCenter=function() return Vector(r) end st.neckYaw,st.neckUp,st.neckRoll=nil,nil,nil got[head],got[chest]=Vector(),Vector()
  head.ang=Angle(0,0,0) chest.ang=Angle(0,0,0) head.spin=Vector() chest.spin=Vector()
  -- (The goal is where it is: only the weight is left.)
  local at=A.GunSpin A.GunSpin=function() return 0,0,0 end D.Neck(st,dt) A.GunSpin=at
  local g=600*m*dt*180/math.pi local want=Vector(r.y*g,-r.x*g,0)
  check((got[head]-want):Length()<1e-6*math.max(1,want:Length()),'borne: '..tostring(got[head])..' of '..tostring(want)) check((got[head]+got[chest]):Length()<1e-6,'by the chest')
  -- A turn of ten degrees a second about z costs its own inertia and the mass at its distance from the upright through the neck.
  got[head],got[chest]=Vector(),Vector() A.GunSpin=function() return 0,0,10/9 end D.Neck(st,dt) A.GunSpin=at
  near(got[head].z-want.z,10*(I.z+m*(r.x*r.x+r.y*r.y)),1e-6,'about the top of the neck')
 end
 -- Whom she looks for is further round than a neck goes: she looks as far as it does and as high as they are, whatever way her
 -- chest leans. (goal: where the control would have her face, from the turn it asks for.)
 local bind=st.bind local function face(at,lean)
  chest.ang=Angle(M.QuatAngles(M.QMul(math.sin(math.rad(lean)*.5)*bind.L[1],math.sin(math.rad(lean)*.5)*bind.L[2],math.sin(math.rad(lean)*.5)*bind.L[3],math.cos(math.rad(lean)*.5),unpack(bind.frames[2],4,7))))
  head.ang=Angle(M.QuatAngles(unpack(bind.frames[3],4,7))) st.neckYaw,st.neckUp,st.neckRoll=nil,nil,nil local goal
  local move,own,take=A.MoveGaze,A.GunSpin,A.Moves.AtEase A.Moves.AtEase=function() end A.MoveGaze=function(_,_,y,u) return y,u end A.GunSpin=function(_,g) goal=g return 0,0,0 end
  st.hitHeadPoint=at D.Neck(st,dt) A.MoveGaze,A.GunSpin,A.Moves.AtEase=move,own,take
  local gx,gy,gz,gw=M.AngleQuat(goal.p,goal.y,goal.r) local h=bind.frames[3] local x,y,z,q=M.QMul(gx,gy,gz,gw,-h[4],-h[5],-h[6],h[7]) return M.QRot(x,y,z,q,bind.F[1],bind.F[2],bind.F[3])
 end
 local p,F,L=head:GetPos(),bind.F,bind.L
 local fx,fy,fz=face(p+Vector(F[1],F[2],0)*200,0) check(fx*F[1]+fy*F[2]>.99,'before her: at it')
 for _,lean in ipairs({0,25}) do for _,side in ipairs({1,-1}) do
  local gx,gy,gz=face(p+Vector(-F[1]*200+L[1]*60*side,-F[2]*200+L[2]*60*side,-40),lean) local to=gx*L[1]+gy*L[2]
  check(to*side>.6,'over that shoulder, leaning '..lean..': '..to) check(math.abs(math.deg(math.asin(gz))+11)<9,'level with them, leaning '..lean..': '..math.deg(math.asin(gz)))
 end end
 st.hitHeadPoint=nil chest.ang,head.ang=Angle(0,0,0),Angle(0,0,0)
 -- Weightless there is nothing to bear.
 head.gravity=false got[head]=Vector() local at=A.GunSpin A.GunSpin=function() return 0,0,0 end D.Neck(st,dt) A.GunSpin=at check(got[head]:Length()<1e-9,'nothing without weight')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- The game's joint turns a body against its parent about x first, then y, then z. A turn made in that order reads as made;
-- a goal beyond a range comes back to its end, with nothing on the locked axis.
function scenarios.joint_order()
 local w=game('server',true) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local V=A.Moves
 local function about(x,y,z,d) local h=math.rad(d)*.5 return x*math.sin(h),y*math.sin(h),z*math.sin(h),math.cos(h) end
 local function made(x,y,z) local ax,ay,az,aw=about(1,0,0,x) local bx,by,bz,bw=about(0,1,0,y) ax,ay,az,aw=A.QMul(ax,ay,az,aw,bx,by,bz,bw) bx,by,bz,bw=about(0,0,1,z) return A.QMul(ax,ay,az,aw,bx,by,bz,bw) end
 for _,t in ipairs({{40,-30,70},{-80,60,-120},{12,0,-140},{5,74,50}}) do local x,y,z=V.Turns(made(t[1],t[2],t[3])) near(x,t[1],1e-6) near(y,t[2],1e-6) near(z,t[3],1e-6) end
 -- An elbow taken from a film (lying, folded 76 degrees to the side): the forearm's turn, not a locked axis that gave way.
 local fold={V.Turns(made(82,1,-95))} check(math.abs(fold[2])<5 and fold[1]>80,'the fold is about x')
 -- Within: every axis to its own end, the rest as asked.
 local j={rx=0,ry=0,rz=0,rw=1,lo={-12,0,-150},hi={12,0,10}}
 local x,y,z,q,off=V.Within(0,0,0,1,j,made(82,1,-95)) local a,b,c=V.Turns(x,y,z,q)
 near(a,12,1e-6) near(b,0,1e-6) near(c,-95,1e-6) near(off,70,1e-6,'how much the range took')
 local px,py,pz,pw=made(20,-30,115) local ox,oy,oz,ow=A.QMul(px,py,pz,pw,made(5,0,-60)) local _,_,_,_,none=V.Within(px,py,pz,pw,j,ox,oy,oz,ow) near(none,0,1e-9,'what is within stays as it is, whatever its parent does')
 -- At ease: short of the range's ends, of a narrow one by a quarter at most; none for a joint whose range nobody says.
 local e=V.AtEase({rx=0,ry=0,rz=0,rw=1,known=true,lo={-80,-45,-8},hi={80,45,8}},9) check(e.lo[1]==-71 and e.hi[2]==36 and e.lo[3]==-4 and e.hi[3]==4,'room at both ends') check(V.AtEase({lo={-25,-25,-25},hi={25,25,25}},9)==nil,'none for the unknown')
 -- A moved body's elbow is a hinge, whoever gave it the wide range; the player's own stays.
 local wide={['ValveBiped.Bip01_L_Forearm']={x={-90,85},z={-150,10}},['ValveBiped.Bip01_R_Forearm']={x={-85,90}}}
 local function elbow(p,side) return p.bodies['ValveBiped.Bip01_'..side..'_Forearm'].limits.x end
 local from={schema=1,bodies={['ValveBiped.Bip01_L_Forearm']={limits={x={-90,85,0},z={-150,10,0}}},['ValveBiped.Bip01_R_Forearm']={limits={x={-30,40,0}}}}}
 local p=A.WithShoulders(from,wide)
 check(elbow(p,'L')[1]==-12 and elbow(p,'L')[2]==12 and p.bodies['ValveBiped.Bip01_L_Forearm'].limits.z[1]==-150,'a hinge')
 check(elbow(p,'R')[1]==-30 and elbow(p,'R')[2]==40,'the player\'s own') check(elbow(from,'L')[1]==-90,'a new table')
 check(elbow(A.WithShoulders(nil,wide),'L')[2]==12,'with no profile too')
 -- What a setting gave is no model's own: the physics editor neither shows nor saves it.
 local back=A.WithoutShoulders(p) local n=0 for _ in pairs(back.bodies) do n=n+1 end
 check(n==2 and elbow(back,'R')[2]==40 and back.bodies['ValveBiped.Bip01_L_Forearm'].limits.x==nil and back.bodies['ValveBiped.Bip01_L_UpperArm']==nil,'only the player\'s own is left')
 check(A.WithoutShoulders(nil)==nil,'nothing stays nothing') w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

function scenarios.arm_poses()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local V,U=A.Moves,A.Muscles
 -- The collarbones, upper arms and forearms of the skeleton every carrier has, as V.Joints reads them (the made-up game's
 -- own rig has made-up shoulders): each joint's turn against its parent at rest, its range, the way and length of its bone.
 local free=A.SHOULDERS
 local function joint(rx,ry,rz,rw,dx,dy,dz,len,range) return {rx=rx,ry=ry,rz=rz,rw=rw,dx=dx,dy=dy,dz=dz,len=len,lo={range.x[1],range.y[1],range.z[1]},hi={range.x[2],range.y[2],range.z[2]}} end
 local elbow={x=A.ELBOWS['ValveBiped.Bip01_L_Forearm'].x,y={0,0},z={-150,10}}
 local J={[4]=joint(-.42547,-.56354,-.63152,.3203,.97901,.041335,-.19956,3.4247,free['ValveBiped.Bip01_L_Clavicle']),
  [5]=joint(-.7079,.084684,-.069204,.6978,1,0,0,9.3401,free['ValveBiped.Bip01_L_UpperArm']),[6]=joint(-.0012153,.0027412,-.025029,.99968,1,0,0,8.2931,elbow),
  [8]=joint(.42728,.56412,-.63008,.31968,.97816,.039556,.20405,3.4247,free['ValveBiped.Bip01_R_Clavicle']),
  [9]=joint(.70743,-.086772,-.068299,.6981,1,0,0,9.3401,free['ValveBiped.Bip01_R_UpperArm']),[10]=joint(.0009004,-.002677,-.025035,.99968,1,0,0,8.2931,elbow),
  chest={F={.2732,.96196,0},L={0,0,1},U={.96196,-.2732,0}}}
 local function margin(k,pose)
  local limb=V.LIMBS[k] local a,b,r=J[limb.a],J[limb.b],J[limb.root] local len=a.len+b.len
  local F,L,Z,s=J.chest.F,J.chest.L,J.chest.U,limb.side
  local function world(x,y,z) return F[1]*x+L[1]*y*s+Z[1]*z,F[2]*x+L[2]*y*s+Z[2]*z,F[3]*x+L[3]*y*s+Z[3]*z end
  local x,y,z=world(pose[1]*len,pose[2]*len,pose[3]*len) local ex,ey,ez=world(pose[4],pose[5],pose[6])
  local gx,gy,gz,gw=V.Reach(r.rx,r.ry,r.rz,r.rw,a,b,limb.sign,0,0,0,x,y,z,ex,ey,ez)
  local px,py,pz,pw=A.QMul(r.rx,r.ry,r.rz,r.rw,a.rx,a.ry,a.rz,a.rw)
  -- (The game's joint turns about x first, then y, then z.)
  local roll,pitch,yaw=V.Turns(A.QMul(-px,-py,-pz,pw,gx,gy,gz,gw))
  local ax,ay,az=A.QRot(gx,gy,gz,gw,a.dx,a.dy,a.dz)
  local raised=math.deg(math.acos(math.Clamp(-ax*Z[1]-ay*Z[2]-az*Z[3],-1,1)))
  check(raised<98,'authored reach starts too high: '..raised)
  local range=A.SHOULDERS['ValveBiped.Bip01_'..(k==1 and 'L' or 'R')..'_UpperArm']
  return math.min(roll-range.x[1],range.x[2]-roll,pitch-range.y[1],range.y[2]-pitch,yaw-range.z[1],range.z[2]-yaw)
 end
 local n,least,worst=0,1e9
 local function see(name,pose) for k=1,2 do n=n+1 local m=margin(k,pose) if m<least then least,worst=m,name end end end
 for name,pose in pairs(U.ARM) do see(name,pose) end
 for how,set in pairs(U.LIE) do see('lying, '..how,set.arm) see('gathering, '..how,set.gather) end
 check(n>=32 and least>=12,'the tightest of '..n..' poses: '..tostring(worst)..' '..string.format('%.0f',least))
 -- The diagonal of a joint box can still put the elbow over the head. Try every edge on each side of the old
 -- and new carriers, also on a body turned onto its back. The result must preserve the elbow and every legal axis.
 local bounded=0
 for k=1,2 do
  local limb=V.LIMBS[k] local a,r=J[limb.a],J[limb.root]
  local function own(x,y,z)
   local a,b,c,d=A.QMul(math.sin(x),0,0,math.cos(x),0,math.sin(y),0,math.cos(y))
   return A.QMul(a,b,c,d,0,0,math.sin(z),math.cos(z))
  end
  for _,tilt in ipairs({0,math.pi/4,math.pi/2}) do
   local qx,qy,qz,qw=own(tilt,.4,-.7)
   local px,py,pz,pw=A.QNorm(A.QMul(qx,qy,qz,qw,r.rx,r.ry,r.rz,r.rw))
   local bx,by,bz,bw=A.QNorm(A.QMul(px,py,pz,pw,a.rx,a.ry,a.rz,a.rw))
   local ux,uy,uz=A.QRot(qx,qy,qz,qw,unpack(J.chest.U))
   local function elevation(x,y,z,w)
    local dx,dy,dz=A.QRot(x,y,z,w,1,0,0)
    return math.deg(math.acos(math.Clamp(-dx*ux-dy*uy-dz*uz,-1,1)))
   end
   for _,j in ipairs({a,joint(a.rx,a.ry,a.rz,a.rw,1,0,0,a.len,{x={-85,85},y={-75,75},z={-135,60}})}) do
    local function at(axis,t) return math.rad(j.lo[axis]+(j.hi[axis]-j.lo[axis])*t/5)*.5 end
    for x=0,5 do for y=0,5 do for z=0,5 do
     local gx,gy,gz,gw=A.QMul(bx,by,bz,bw,own(at(1,x),at(2,y),at(3,z)))
     local tx,ty,tz,tw,bend=V.ArmGoal(px,py,pz,pw,j,ux,uy,uz,gx,gy,gz,gw,65)
     local before,after=elevation(gx,gy,gz,gw),elevation(tx,ty,tz,tw)
     check(after<=110.02 and bend==65,'upper arm '..k..' raised '..before..' to '..after)
     if before<=109.98 then check(tx==gx and ty==gy and tz==gz and tw==gw,'normal reach changed')
     else bounded=bounded+1 end
     local actual={V.Turns(A.QMul(-bx,-by,-bz,bw,tx,ty,tz,tw))}
     for i=1,3 do check(actual[i]>=j.lo[i]-.015 and actual[i]<=j.hi[i]+.015,'a limited arm outside axis '..i) end
    end end end
   end
  end
 end
 check(bounded>100,'the reach test did not reach the limit')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

function scenarios.social_target_frame()
 local w=game('server',true);w.set('mmdhl_active_ragdoll',1);w.eyes=true
 local A=w.M local npc=w.char({asset='asset',health=100,full=100,eyes=true})
 local st={ent=npc};local p=w.player({pos=Vector(-8,115,44)})
 local eyes=0
 function npc:GetAttachment() return {Pos=self:EyePos(),Ang=Angle(0,eyes,0)} end
 local mt=getmetatable(p.pos);local ang=mt.Angle
 function mt:Angle() local a=ang(self);a.p=a.p%360;a.y=a.y%360;return a end
 for n=1,16 do
  eyes=n%2==0 and -45 or 70
  check(A.Face.Attention(st,w.now)==p,'high peripheral target survives its own head animation')
  w.advance(.21)
 end
 w.blockView=true;w.advance(.21);check(A.Face.Attention(st,w.now)==p,'brief occlusion keeps the chosen player')
 p.pos=Vector(-55,115,60);near(A.Face.AttentionPoint(st):Distance(Vector(-8,115,104)),0,1e-5,'occlusion uses the last seen point')
 w.advance(1);check(not A.Face.Attention(st,w.now),'a sustained occlusion releases the target')
 w.blockView=false;w.set('mmdhl_active_ragdoll_attention_arc',40);w.advance(.21);check(not A.Face.Attention(st,w.now),'the adjustable cone excludes this visitor')
 w.set('mmdhl_active_ragdoll_attention_arc',120);p.pos=Vector(-8,-115,-18);w.advance(.21);check(A.Face.Attention(st,w.now)==p,'opposite side and below')
 p.alive=false;check(not A.Face.AttentionPoint(st),'a removed or dead target is never followed')
 mt.Angle=ang;w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.living_pose_ownership()
 local w=game('server',true);w.set('mmdhl_active_ragdoll',1);w.eyes=true
 local A=w.M local npc=w.char({asset='asset',health=100,full=100,eyes=true})
 w.player({pos=Vector(0,110,32)})
 CAP_TURN_HEAD=256
 local caps=272 local params={head_yaw=3,head_pitch=-2}
 function npc:CapabilitiesGet() return caps end
 function npc:CapabilitiesRemove(f) caps=bit.band(caps,bit.bnot(f)) end
 function npc:CapabilitiesAdd(f) caps=bit.bor(caps,f) end
 function npc:LookupPoseParameter(k) return k=='head_yaw' and 0 or 1 end
 function npc:GetPoseParameter(k) return params[k] end
 function npc:SetPoseParameter(k,v) params[k]=v end
 local char=A.Characters()[npc]
 for i=1,65 do w.advance(.035);A.Face.Living(char,npc,w.now,true) end
 local face=char.hitFace
 check(caps==16 and params.head_yaw>45 and params.head_pitch<0,'stable side and high target owns idle head motion')
 check(face.bodyYaw>15 and face.torsoPose and face.torsoPose.last,'the chest participates')
 local bone=face.torsoPose.bone;local other=Angle(2,7,-4)
 npc:ManipulateBoneAngles(bone,other)
 w.advance(.04);A.Face.Living(char,npc,w.now,true)
 near(npc:GetManipulateBoneAngles(bone).y,7,1e-6,'yield a bone taken by an outside poser')
 A.Face.ReleaseLiving(char)
 check(caps==272,'restore only the original head-turn capability')
 near(params.head_yaw,3);near(params.head_pitch,-2);near(npc:GetManipulateBoneAngles(bone).y,7)
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.discrete_morphs()
 local morphs=arg[3] and dofile(arg[3]) or {
  {name='blink',original='はぅ'},{name='eyes_sqeeze'},{name='emote_cry'},{name='misc_tears',original='涙'},
  {name='mouth_a',displayName='[E] Crying'},{name='blink',original='まばたき'},{name='mouth_a'},{name='brows_worry'}}
 local protected={}
 for i,m in ipairs(morphs) do
  local n=(tostring(m.name)..' '..tostring(m.original)..' '..tostring(m.displayName)):lower()
  if n:find('sqeez') or n:find('squeez') or n:find('cry') or n:find('tear') or n:find('emote') or n:find('涙',1,true) or n:find('はぅ',1,true) then protected[i-1]=true end
 end
 local count=0 for _ in pairs(protected) do count=count+1 end
 if arg[3] then io.write('PMX_DISCRETE ',count,'\n') end
 local c=game('client',true);mmdhl.GetMorphs=function() return morphs end
 local e=c.ragdoll();mmdhl.GetInstance=function() return 1 end
 local base,payload={},{}
 for i=1,#morphs do base[i]=protected[i-1] and 1 or 0;if protected[i-1] then payload[#payload+1]=(i-1)..'=77' end end
 local changed={};mmdhl.SyncActorMorphs=function(ent) ent.MMDHLClientMorphs=base end
 mmdhl.native={SetMorph=function(_,i,v) check(not protected[i],'the face layer wrote a discrete slot '..i);changed[i]=v end}
 c.M.SetActive(true)
 local keys=c.M.Face.KeysOf(e)
 for _,i in pairs(keys or {}) do check(not protected[i],'an alternate alias selected a discrete shape') end
 local safe=keys and (keys.open or keys.worry or keys.blink);check(safe~=nil,'an ordinary expression shape exists')
 payload[#payload+1]=safe..'=95';local list=table.concat(payload,',')
 for _,alpha in ipairs({1,128,255,12}) do
  e.nw.MMDHLActiveFace=list..'|7:'..alpha..'|'..list
  mmdhl.SyncActorMorphs(e)
 end
 e.nw.MMDHLActiveFace='';mmdhl.SyncActorMorphs(e)
 check(changed[safe]~=nil,'the analog layer still runs')
 c.M.SetActive(false)
 local w=game('server',true,{drive=true})
 mmdhl.GetMorphs=function() return morphs end
 local put=mmdhl.SetMorphWeight
 mmdhl.SetMorphWeight=function(ent,i,v) check(not protected[i],'server wrote a discrete shape');return put(ent,i,v) end
 w.set('mmdhl_active_ragdoll',1)
 local npc=w.char({asset='asset',health=100,full=100});check(w.M.TakeNPC(npc),'take the NPC')
 local st=w.M.Driven()[w.created[1]];npc.morphs={}
 for i in pairs(protected) do npc.morphs[i+1]=1 end
 for i=1,4 do
  w.set('mmdhl_active_ragdoll_face_hit_style',i);w.M.Face.Hit(st,w.now,10,'shot')
  w.advance(.16);w.M.Face.Tick(st,w.now,'pain',.7,1)
  for raw in (st.facePublished or ''):gmatch('(%d+)=') do check(not protected[tonumber(raw)],'server published a protected slot') end
  w.advance(1.5)
 end
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.physgun_view_frame()
 game('client',false)
 local base=Angle(77,-168,29)
 local function distance(a,b) return Vector(M.GunSpin(a,b)):Length() end
 local move=M.GunMouse(base,43,0,.2)
 near(distance(move,Angle(base.p,base.y+8.6,base.r)),0,1e-5,'mouse X turns about the upright')
 local pitched=M.GunMouse(move,0,80,.125)
 local x,y,z=M.GunSpin(move,pitched)
 local qx,qy,qz,qw=M.AngleQuat(move.p,move.y,move.r)
 x,y,z=M.QRot(qx,qy,qz,qw,x,y,z)
 near(x,0,1e-5) near(y,-10,1e-5,'mouse Y turns about viewer right') near(z,0,1e-5)
 for _,drive in ipairs({false,true}) do
  local w=game('server',true,{drive=drive}) w.set('mmdhl_active_ragdoll',1)
  local A=w.M local rag=w.ragdoll();A.Wake(rag,NULL)
  local st=A.Driven()[rag];local bone=rag.bodies[6]
  local view=Angle(-13,170,0)
  local ply=w.player({aim=view:Forward(),weapon=w.entity('weapon_physgun'),keys={[IN_ATTACK]=true}})
  function ply:GetInfoNum(name,fallback) return name=='physgun_rotation_sensitivity' and .125 or fallback end
  local point=bone:LocalToWorld(Vector(.5,1,0))
  ply.trace={Entity=rag,PhysicsBone=6,HitPos=point}
  local original=bone:GetAngles() local inertia=bone:GetInertia()
  w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
  local d=st.drag
  view=Angle(31,-100,0) ply.aim=view:Forward();w.advance(.015);w.tick()
  local expected=Angle(original.p,original.y+90,original.r)
  check(d.body==6 and d.grab==6,'a turn uses the selected forearm in either drive mode')
  near(distance(d.angle,expected),0,1e-4,'a quarter view turn crosses the yaw seam')
  local function cmd(use,mouseX,mouseY,aim)
   return {GetMouseWheel=function() return 0 end,KeyDown=function(_,k) return k==IN_USE and use or k==IN_ATTACK end,
    GetViewAngles=function() return aim end,SetViewAngles=function(self,a) self.lock=a end,GetMouseX=function() return mouseX end,GetMouseY=function() return mouseY end}
  end
  local command=w.hooks.StartCommand['MMDHL.Active']
  local attempted=cmd(true,80,0,Angle(60,-23,0))
  command(ply,attempted);w.advance(.015);w.tick()
  near(distance(attempted.lock,view),0,1e-4,'the server keeps the previously visible camera')
  expected.y=expected.y+10
  near(distance(d.angle,expected),0,1e-4,'the player setting controls limb rotation')
  view=Angle(-15,-160,0);ply.aim=view:Forward();command(ply,cmd(false,0,0,view));w.advance(.015);w.tick()
  expected.y=expected.y-60
  near(distance(d.angle,expected),0,1e-4,'release Use and the edited orientation follows the next view turn')
  check(bone:GetInertia().x>inertia.x and rag.bodies[10]:GetInertia().x==inertia.x,'only the selected bone bears the angular load')
  ply.keys[IN_ATTACK]=false;w.advance(.015);w.tick()
  near(bone:GetInertia():Distance(inertia),0,1e-6,'restore the original inertia on drop')
  w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
 end
 local c=game('client',true);local p=c.player({})
 LocalPlayer=function() return p end
 p:SetNW2Bool('MMDHLActivePulling',true)
 c.M.SetActive(true)
 local held=true;local attack=true
 local cmd={KeyDown=function(_,key) return (key==IN_USE and held) or (key==IN_ATTACK and attack) end,
  SetMouseX=function(self,v) self.mx=v end,SetMouseY=function(self,v) self.my=v end,SetViewAngles=function(self,v) self.angle=v end}
 local mouse=c.hooks.InputMouseApply['MMDHL.Active'];local create=c.hooks.CreateMove['MMDHL.Active']
 local entry=Angle(11,88,0)
 check(mouse(cmd,42,-18,entry)==true and cmd.mx==42 and cmd.my==-18,'preserve both raw mouse axes and consume normal mouse look')
 mouse(cmd,-5,7,Angle(-27,140,0));create(cmd)
 near(distance(cmd.angle,entry),0,1e-5,'the client camera stays fixed until release')
 GAMEMODE={CalcView=function(_,ply,pos,a,fov) return {origin=pos,fov=fov} end}
 local world=c.hooks.CalcView['MMDHL.Active'](p,Vector(1,2,3),Angle(30,-57,0),81,1,2000)
 near(distance(world.angles,entry),0,1e-5,'the world camera ignores late input outside the command')
 near(world.origin.z,3);near(world.fov,81)
 local early={KeyDown=function() return false end,SetViewAngles=cmd.SetViewAngles,SetMouseX=cmd.SetMouseX,SetMouseY=cmd.SetMouseY}
 check(mouse(early,8,-9,Angle(3,5,0))==true and early.mx==8,'an early mouse callback with no buttons cannot end an existing lock')
 held=false;cmd.angle=nil;create(cmd);check(not mouse(cmd,2,4,Angle()) and cmd.angle==nil,'free look resumes')
 held=true;local again=Angle(-9,115,0);mouse(cmd,0,0,again);near(distance(cmd.angle,again),0,1e-5,'next Use has a fresh frame')
 attack=false;cmd.angle=nil;create(cmd);check(cmd.angle==nil,'releasing the grab frees the camera')
 c.M.SetActive(false)
end

function scenarios.weighted_physgun()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local gun=w.entity('weapon_physgun')
 local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
 local rag=w.ragdoll({pos=Vector(160,0,0)})
 A.Wake(rag,NULL) local st=A.Driven()[rag]
 local chest=rag.bodies[2]
 st.upright=.3 st.onFeet=false
 ply.trace={Entity=rag,PhysicsBone=2,HitPos=chest:GetPos()}
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
 local d=st.drag local start=Vector(chest.pos)
 local eye=ply:EyePos()
 ply.aim=(start+Vector(0,0,45)-eye):GetNormalized()
 -- A rigidly coupled load is the limiting case for a small held joint. Integrate all
 -- 18 masses under gravity between actual Lua drive ticks and return the measured state.
 local dt=engine.TickInterval()
 for tick=1,600 do
  if tick==90 then
   local view=ply.aim:Angle()
   w.hooks.StartCommand['MMDHL.Active'](ply,{GetMouseWheel=function() return 0 end,KeyDown=function(_,b) return b==IN_ATTACK or b==IN_USE end,
    GetViewAngles=function() return view end,SetViewAngles=function() end,GetMouseX=function() return 30 end,GetMouseY=function() return 0 end})
  end
  w.advance(dt) w.tick()
  check(st.drag==d and st.id and st.held,'the same pivot stays attached')
  local sum,total=Vector(),0
  for i=0,17 do local p=rag.bodies[i] local v=p:GetVelocity()
   if p:IsGravityEnabled() then v=v+physenv.GetGravity()*dt end
   sum:Add(v*p:GetMass()) total=total+p:GetMass()
  end
  sum:Mul(1/total)
  for i=0,17 do local p=rag.bodies[i] p.vel=Vector(sum) p.pos:Add(sum*dt) end
 end
 check(st.fatigue==1 and chest.pos.z>start.z+30,'even an exhausted prone body is lifted')
 check(chest:GetPos():Distance(d.to)<1.5,'the full weight stays at the beam end during rotation')
 -- A fresh standing agent is not hosted during its return blend: Observe must wait until Host(true).
 st.sync=false st.supported=nil st.observeOnce=true w.N.Host(st.id,false)
 local observed=w.called('Observe')
 A.Drive.Before(st,w.now)
 check(w.called('Observe')==observed,'do not observe a fresh unhosted agent')
 A.Muscles.End(st,true)
 st.sync=true w.N.Host(st.id,true) A.Drive.Before(st,w.now)
 check(w.called('Observe')==observed+1,'adopt the real bodies when hosted again')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

function scenarios.prone_stock_grip()
 local w=game('server',true)
 w.set('mmdhl_active_ragdoll',1)
 local rag=w.ragdoll() w.M.Wake(rag,NULL) local st=w.M.Driven()[rag]
 w.states[st.id]={[M.S.fallen]=1}
 w.tick() w.advance(w.M.DOWN_TIME+.1) w.tick()
 check(st.phase=='down' and not st.id,'loose body')
 local ply=w.player({weapon=w.entity('weapon_physgun'),keys={[IN_ATTACK]=true}})
 local other=w.player({})
 w.hooks.OnPhysgunPickup['MMDHL.Active'](ply,rag)
 w.hooks.PhysgunDrop['MMDHL.Active'](other,rag)
 check(not rag:IsPlayerHolding(),'the root can report false on a limb pickup')
 w.tick() w.advance(45) w.tick()
 check(not st.id and st.stockHolder==ply and not st.quietAt,'get-up cannot steal a stock limb grip')
 w.hooks.PhysgunDrop['MMDHL.Active'](ply,rag);rag.bodies[6]:EnableMotion(false)
 w.tick() w.advance(45) w.tick() check(not st.id and not st.quietAt,'a frozen joint stays pinned')
 rag.bodies[6]:EnableMotion(true) w.getUp={2,0}
 w.tick() w.advance((st.getup or 2)+.1) w.tick()
 check(st.id and st.phase=='rise','recovery resumes after unfreeze')
 w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

function scenarios.downturned_mouth()
 local w=game('server',true,{drive=true})
 local morphs=arg[3] and dofile(arg[3]) or {
  {name='brows_worry'},{name='mouth_a'},{name='mouth_i'},{name='mouth_down',original='口下'},
  {name='left',original='Model_Morph031_M_Ennui_L.001'},{name='right',original='口角下げ右'}}
 mmdhl.GetMorphs=function() return morphs end
 RPE_RegisterSpawnedRagdollSupport=function() end RPE_ConfirmRagdollOrigin=function() end
 RPE_LIVING_FACE={leases={}}
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local gun=w.entity('weapon_physgun') local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
 local npc=w.char({asset='asset',health=100,full=100})
 ply.trace={Entity=npc,HitPos=npc:WorldSpaceCenter()}
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,npc)
 local rag=w.created[1];local st=A.Driven()[rag];local keys=A.Face.KeysOf(rag)
 check(keys.frown or (keys.frownL and keys.frownR),'a real full or paired downturn for the fixture')
 if not arg[3] then check(not keys.frown,'a whole-mouth translation is not a corner control') end
 npc.morphs={} npc.morphs[keys.open+1]=.39 RPE_LIVING_FACE.leases[npc]={kind='speaking'}
 w.states[st.id]={[M.S.balancing]=1}
 local function weights(text)
  local v={} for i,x in text:gmatch('(%d+)=(%d+)') do v[tonumber(i)]=tonumber(x)/255 end return v
 end
 local function verify(label,v,threshold)
  local chosen={}
  if keys.frown and (v[keys.frown] or 0)>threshold then
   check(not (keys.frownL and v[keys.frownL]) and not (keys.frownR and v[keys.frownR]),'a full shape is not doubled')
   chosen[1]=keys.frown
  else
   check(keys.frownL and keys.frownR and (v[keys.frownL] or 0)>threshold and (v[keys.frownR] or 0)>threshold,'both lip corners move for '..label)
   chosen={keys.frownL,keys.frownR}
  end
  local line={} for _,i in ipairs(chosen) do line[#line+1]=i..'='..v[i] end
  io.write('PMX_FROWN ',label,' ',table.concat(line,','),'\n')
 end
 for i=1,6 do w.advance(.06) w.tick() end
 local base=weights(rag:GetNW2String('MMDHLActiveFace',''))
 verify('drag',base,.15)
 near(rag.morphs[keys.open+1],.39,1e-5,'independent corners can coexist with EEER speech')
 w.advance(8.4) w.tick();w.advance(.08);w.tick()
 verify('tired',weights(rag:GetNW2String('MMDHLActiveFace','')),.15)
 ply.keys[IN_ATTACK]=false;w.tick()
 w.set('mmdhl_active_ragdoll_face_hit_style',4)
 rag:TakeDamageInfo(w.damage(18));w.advance(.16);w.tick()
 local packet=rag:GetNW2String('MMDHLActiveFace','')
 local blend,hit=packet:match('|%d+:(%d+)|(.*)$')
 check(tonumber(blend) and tonumber(blend)>230,'hit takes the lead on the resting body')
 local v=weights(hit);verify('shot',v,.25)
 check(v[keys.shoutOpen or keys.open]>.6,'open jaw and lowered corners coexist during the shout')
 local cue=w.M.Driven()[rag].faceCue
 w.advance(cue.releaseAt+M.HIT_FACES[cue.style].release*cue.pace+.12-w.now);w.tick()
 check(not rag:GetNW2String('MMDHLActiveFace',''):find('|',1,true),'release the hit and return to the current face')
 w.set('mmdhl_active_ragdoll',0)
 check(not w.errors,w.errors)
end

function scenarios.quiet_morphs()
 local w=game('server',true,{drive=true})
 local morphs=arg[3] and dofile(arg[3]) or {{name='brows_up'},{name='blink'},
  {original='Model_Morph031_M_Smile_L.001'},{original='口角上げ右'},{name='mouth_a'}}
 mmdhl.GetMorphs=function() return morphs end
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local rag=w.ragdoll();A.Wake(rag,NULL)
 local st=A.Driven()[rag];local keys=A.Face.KeysOf(rag)
 check(keys.blink and (keys.smile or (keys.smileL and keys.smileR)),'blink and both upturned corners are available')
 st.idleFace=true st.noticedAt=w.now-4
 A.Face.Tick(st,w.now,nil,0,1)
 local packet=rag:GetNW2String('MMDHLActiveFace','')
 local slots={}
 for i,v in packet:gmatch('(%d+)=(%d+)') do slots[tonumber(i)]=tonumber(v)/255 end
 local used=keys.smile and {keys.smile} or {keys.smileL,keys.smileR}
 local line={}
 for _,i in ipairs(used) do
  check((slots[i] or 0)>.12,'the visitor elicits a soft smile on the rendered morphs')
  line[#line+1]=i..'='..slots[i]
 end
 io.write('PMX_SMILE ',table.concat(line,','),'\n')
 w.set('mmdhl_active_ragdoll_face',0);w.advance(.2);A.Face.Tick(st,w.now,nil,0,1)
 check(rag:GetNW2String('MMDHLActiveFace','')=='','disabling face restores the neutral layer, including idle expressions')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.idle_and_recovery()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local quietPeak,blinkPeak,smilePeak=0,0,0
 mmdhl.GetMorphs=function() return {{name='brows_worry'},{name='mouth_a'},{original='口角上げ'},{original='口角下げ'}} end
 RPE_RegisterSpawnedRagdollSupport=function() end RPE_ConfirmRagdollOrigin=function() end
 RPE_LIVING_FACE={leases={}}
 for n=0,140 do
  local quiet,noticed={},{}
  A.IdleFace(n*.06,.34,nil,quiet) A.IdleFace(n*.06,.34,0,noticed)
  quietPeak=math.max(quietPeak,quiet.raised or 0)
  blinkPeak=math.max(blinkPeak,quiet.blink or 0) smilePeak=math.max(smilePeak,noticed.smile or 0)
 end
 check(quietPeak>.1 and blinkPeak>.8 and smilePeak>.2,'resting brows, an actual blink, and a response to a visitor')
 local gun=A.RememberPain(nil,0,.6,'shot',14)
 local bump=A.RememberPain(nil,0,.6,'blow',14)
 check(A.Soreness(gun,8)>.18 and A.Soreness(bump,8)==0,'a gunshot lingers past a minor impact')
 local nextHit=A.RememberPain(gun,2,.1,'blow',14)
 check(nextHit.untilAt>=gun.untilAt and A.Soreness(nextHit,2)>=A.Soreness(gun,2),'a small blow cannot erase an earlier wound')
 check(A.Soreness(nextHit,nextHit.untilAt)==0,'finite recovery')
 w.set('mmdhl_active_ragdoll_npcs',1)
 local npc=w.char({asset='asset',health=100,full=100,eyes=true})
 w.player({pos=Vector(90,10,0)})
 npc:SetNW2Int('MMDHLCollisionFlags',5)
 npc.morphs={.3,.6,.7,0};RPE_LIVING_FACE.leases[npc]={kind='speaking'}
 npc:TakeDamageInfo(w.damage(12))
 local c=A.Characters()[npc];local wound=c.soreness
 w.advance(4);w.tick()
 check(c.hitFace and wound and A.Soreness(wound,w.now)>.15,'visible living NPC keeps the ache after the impact')
 local floor=npc:GetNW2String('MMDHLActiveFace','')
 check(floor:find('3=',1,true) and floor:match('~%d+$'),'the rendered corners carry the ache even when EEER owns the face')
 check(A.TakeNPC(npc),'takes the NPC')
 local st=A.Driven()[w.created[1]]
 check(st.char.soreness==wound and st.ent:GetNW2Int('MMDHLCollisionFlags',0)==5,'wound clock and collision filter cross takeover')
 A.HandBack(npc,'steady');w.advance(.1);w.tick()
 check(c.hitFace and c.soreness==wound,'the same ache resumes on the living NPC')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.hand_wound_targets()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local rag=w.ragdoll() A.Wake(rag,NULL)
 local st=A.Driven()[rag]
 for _,body in ipairs({2,7,11,2}) do
  local first=#w.calls+1
  local point=st.bodies[body]:GetPos()
  st.hitBody,st.hitBodyAt=body,w.now
  A.React(st,'shot',point,Vector(1,0,0),4,NULL,190,false,A.DMG.BULLET)
  local chosen
  for _,call in ipairs(w.calls) do
   if call[1]=='Override' and call[3]=='shot' and call[4]=='reachForWound' then chosen=call[5] end
  end
  local hand=body==7 or body==11
  check(chosen==(hand and 0 or 1) and st.handGuard==hand,string.format('wound %d was %s, override %s, guard %s',body,tostring(st.woundBody),tostring(chosen),tostring(st.handGuard)))
  if hand then
   local released=false
   for j=first,#w.calls do
    local call=w.calls[j]
    if call[1]=='Send' and call[2]==st.id and call[3]=='shot reachForWound=false' then released=true end
   end
   check(released,'release the in-flight hand reach')
  end
  w.advance(.18)
 end
 check(w.called('Shot')==4,'all four shots still reach the engine')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.active_collision_profile()
 local w=game('server',true,{drive=true})
 w.set('mmdhl_active_ragdoll',1)
 local A=w.M local rag=w.ragdoll()
 w.rig.physicsOverrides={collisions={mode='none'}}
 rag.bodies[6]:AddGameFlag(A.Drive.NO_SELF)
 check(A.Wake(rag,NULL),'take the edited carrier')
 for i=0,17 do check(rag.bodies[i]:HasGameFlag(A.Drive.NO_SELF),'disabled authored self collision on body '..i) end
 A.Release(rag,'finished')
 for i=0,17 do check(rag.bodies[i]:HasGameFlag(A.Drive.NO_SELF)==(i==6),'restore prior per-body self collision') end
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.exhausted_footing()
 for _,height in ipairs({0,32}) do
  local w=game('server',true,{drive=true});w.ground=0
  w.set('mmdhl_active_ragdoll',1)
  local A=w.M local rag=w.ragdoll();A.Wake(rag,NULL)
  local st=A.Driven()[rag];local pose={}
  A.Place(st.bind,st.bind.stand,60,10,0,0,pose)
  A.SeatRise(st.bind,st.rig,pose,function() return 0 end,1)
  for i=0,17 do
   local k=i*6;local ph=st.bodies[i]
   ph.pos=Vector(pose[k+1],pose[k+2],pose[k+3]+height);ph.ang=Angle(pose[k+4],pose[k+5],pose[k+6])
   ph.vel=Vector();ph:EnableMotion(false)
  end
  w.set('mmdhl_active_ragdoll_fatigue_delay',0);w.set('mmdhl_active_ragdoll_fatigue_time',.5)
  w.tick();w.advance(1);w.tick()
  check(st.held and st.fatigue==1,'external joint freeze exhausts the character')
  for i=0,17 do st.bodies[i]:EnableMotion(true) end
  w.advance(.02);w.tick()
  if height==0 then check(st.id and st.phase=='react' and st.steadyUntil,'a supported upright release tries to bear weight')
  else check(not st.id and st.phase=='down','airborne release stays physical') end
  w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
 end
end

-- A character from the NPC tab stands on a carrier made before: the one its body needs is made in the background while a
-- player is near, a part each time it is asked for, once for all of a kind. Its first hit never waits for it.
function scenarios.npc_fit()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.set('mmdhl_active_ragdoll_shapes',0)
 local A=w.M local B=A.Bodies local ready,asked,made,mounted=false,0,0,0
 local json=util.TableToJSON util.TableToJSON=function(t) return tostring(t.role) end
 local kept={} for _,n in ipairs({'LoadSavedFit','SavedBoneMap','ActorOptions','Decode','ReadyActor','PublishRig'}) do kept[n]=mmdhl[n] end
 local native=mmdhl.native or {} mmdhl.native=native local r,p=native.RequestCarrierFit,native.PrepareCarrier
 -- (As the module has it: it fits only a model the server has at hand, and refuses any other.)
 local loads,loaded=0,false local want,there=native.RequestAsset,native.AssetReady
 native.RequestAsset=function() loads=loads+1 return true end native.AssetReady=function() return loaded end
 native.RequestCarrierFit=function(asset,json) if not loaded then return nil,'Load the asset before requesting a fit' end asked=asked+1 return ready end native.PrepareCarrier=function() made=made+1 return 'text' end
 local own=w.rig local role=own.role own.role='citizen' local better=setmetatable({key='better'},{__index=own})
 mmdhl.LoadSavedFit=function() end mmdhl.SavedBoneMap=function() end mmdhl.ActorOptions=function(o) return {role=o.role} end mmdhl.Decode=function() return better end mmdhl.PublishRig=function() end
 mmdhl.ReadyActor=function() mounted=mounted+1 return true end
 local function look() w.advance(.6) w.tick() end
 local near=w.player({pos=Vector(60,0,0)})
 local a=w.char({asset='asset',health=100,full=100,MMDOptions={rigManifest='x'}}) local c for _,x in pairs(A.Characters()) do if x.npc==a then c=x end end
 check(c,'known') local rig=mmdhl.GetRig(a)
 look() check(loads>0 and asked==0 and c.physicalSource==nil,'its model loaded first, as soon as a player is near')
 look() check(c.physicalSource==nil,'and waited for') loaded=true look() check(asked>0 and made==0 and c.physicalSource==nil,'then the fit asked for')
 local now,coming=B.NPCPhysics(c,rig) check(now==rig and coming==true,'its own meanwhile, and no wait')
 ready=true look() check(made==1 and mounted==0,'there: its manifest first') look() check(mounted==1 and c.physicalRig==better,'then its files')
 local before=asked look() check(B.NPCPhysics(c,rig)==better and asked==before,'settled')
 -- Another of the same kind has it at once.
 local b=w.char({asset='asset',health=100,full=100,MMDOptions={rigManifest='x'}}) local d for _,x in pairs(A.Characters()) do if x.npc==b then d=x end end
 check(B.NPCPhysics(d,rig)==better and made==1 and mounted==1,'made once for a kind')
 -- One that cannot be made: its own, and it is not asked for again.
 for k in pairs(B.fits) do B.fits[k]=nil end native.RequestCarrierFit=function() asked=asked+1 return nil,'broken' end d.physicalSource=nil
 check(B.NPCPhysics(d,rig)==rig and d.physicalSource==rig,'its own then') before=asked B.NPCPhysics(d,rig) check(asked==before,'once')
 -- One whose model is gone: its own.
 native.AssetReady=function() return false end native.RequestAsset=function() return nil,'Model was deleted' end d.physicalSource=nil
 check(B.NPCPhysics(d,rig)==rig and d.physicalSource==rig,'without a model its own') native.AssetReady=function() return true end
 -- And one that takes for ever is given up.
 native.RequestCarrierFit=function() asked=asked+1 return false end d.physicalSource=nil local real=SysTime local t0=SysTime() check(select(2,B.NPCPhysics(d,rig))==true,'waiting') SysTime=function() return t0+31 end
 check(B.NPCPhysics(d,rig)==rig and d.physicalSource==rig,'after half a minute its own') SysTime=real
 for n,f in pairs(kept) do mmdhl[n]=f end for _,n in ipairs({'LoadSavedFit','SavedBoneMap','ActorOptions','Decode','ReadyActor','PublishRig'}) do if kept[n]==nil then mmdhl[n]=nil end end native.RequestAsset,native.AssetReady=want,there native.RequestCarrierFit,native.PrepareCarrier=r,p
 own.role=role util.TableToJSON=json w.set('mmdhl_active_ragdoll',0) check(next(B.fits)==nil,'nothing kept when it is off') check(not w.errors,w.errors)
end

-- The module refuses one call for a living character's body: the NPC that waits for it is seen and solid again, not left
-- hidden and frozen for good.
function scenarios.refused()
 for _,fn in ipairs({'Lead','Pose','State','Observe'}) do
  local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
  local A=w.M local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(5)) w.tick() w.advance(.2) w.tick()
  local st for _,x in pairs(A.Driven()) do st=x end check(st and st.npc==npc and npc.nodraw==true and npc.solid==false,'its body has it, the NPC waits hidden')
  local own=w.N[fn] w.N[fn]=function() w.N[fn]=own return false,'refused' end
  if fn=='Pose' then st.host=nil elseif fn=='Observe' then A.Drive.Support(st,true) end
  w.advance(.02) w.tick() w.N[fn]=own w.advance(.02) w.tick()
  check(w.home(npc)~=nil and next(A.Driven())==nil and npc.valid and npc.nodraw==false and npc.solid==true and npc.move==MOVETYPE_STEP,'the NPC is back: '..fn)
  w.set('mmdhl_active_ragdoll',0)
 end
end

-- What one sees never jumps (ADR 0562). Every way out of a body, from one that stands and from one that lies: between two ticks
-- neither the hips nor the head of what is drawn, the body or its NPC, goes more than 4 units.
function scenarios.ways_out()
 local worst={}
 local function run(why,o)
  local w=game('server',true,{drive=o.drive}) w.set('mmdhl_active_ragdoll',1) if o.set then w.set(o.set[1],o.set[2]) end
  local A,X=w.M,w.M.Ways or {list={}} local dt=1/66
  local ply=w.player({pos=Vector(300,0,0),blind=o.unseen})
  local npc=w.char({asset='asset',health=60,full=60,pos=Vector(0,0,0)})
  w.ground=0
  -- The engine has the body standing beside where the NPC stood, or lying there: poses of its own skeleton, and so are the NPC's.
  local st,rag,pose
  npc:TakeDamageInfo(w.damage(2)) for r,x in pairs(A.Driven()) do rag,st=r,x end check(st and st.npc==npc,'taken')
  local bind=st.bind
  local function stands(x,y,yaw) return A.Place(bind,bind.stand,x,y,0,yaw,{}) or nil end
  local own={} function npc:GetBoneMatrix(i)
   A.Place(bind,bind.stand,self.pos.x,self.pos.y,self.pos.z,self.ang.y,own) local k=i*6 if not own[k+1] then return nil end
   local x,a=Vector(own[k+1],own[k+2],own[k+3]),Angle(own[k+4],own[k+5],own[k+6])
   return {GetTranslation=function() return x end,GetAngles=function() return a end}
  end
  pose={} A.Place(bind,bind.stand,4,2,0,10,pose)
  -- (The same tipped over about its hips: a little, as one that staggers, and all the way, 5 over the floor.)
  local function tip(degrees,height)
   local from,s=pose,math.sin(math.rad(degrees*.5)) local c=math.cos(math.rad(degrees*.5)) local hx,hy,hz=from[1],from[2],from[3] pose={}
   for i=0,17 do
    local k=i*6
    local x,y,z=A.QRot(0,s,0,c,from[k+1]-hx,from[k+2]-hy,from[k+3]-hz) pose[k+1],pose[k+2],pose[k+3]=hx+x,hy+y,(height or hz)+z
    local ax,ay,az,aw=A.AngleQuat(from[k+4],from[k+5],from[k+6]) pose[k+4],pose[k+5],pose[k+6]=A.QuatAngles(A.QMul(0,s,0,c,ax,ay,az,aw))
   end
  end
  tip(14) w.poseAt=pose w.states[st.id]={[M.S.balancing]=1}
  -- (A driven body is where the game's physics has it: here, where it is put.)
  local function follow(all) if o.drive or all then for i=0,17 do local k,q=i*6,rag.bodies[i] q.pos=Vector(w.poseAt[k+1],w.poseAt[k+2],w.poseAt[k+3]) q.ang=Angle(w.poseAt[k+4],w.poseAt[k+5],w.poseAt[k+6]) end end end
  follow()
  local bones=npc.GetBoneMatrix
  local function drawn()
   if rag.valid and not rag.nodraw then return rag.bodies[0].pos,rag.bodies[3].pos,'body' end
   if npc.valid and not npc.nodraw then return bones(npc,0):GetTranslation(),bones(npc,3):GetTranslation(),'npc' end
  end
  local h,d local most=0 local gone
  local function look(seconds)
   for _=1,seconds/dt do
    w.advance(dt) w.tick()
    local a,b,who=drawn()
    if a then
     if h then local far=math.max(a:Distance(h),b:Distance(d)) if far>most then most=far if o.tell and far>4 then print(why,'jump',far,who,st.phase,w.now) end end end
     h,d=a,b
    elseif not gone then gone=true check(o.goes and not npc.valid,why..': nobody is drawn, and it is alive') end
    if npc.valid and npc.nodraw then check(rag.valid and not rag.nodraw,why..': hidden, and no body') end
   end
  end
  -- (Until the picture is where the engine has it.)
  for _=1,20 do w.advance(dt) w.tick() end h,d=drawn()
  if o.lying then
   -- It comes to lie as bodies do, over a third of a second.
   local from=pose tip(-104,5) local to=pose
   for n=1,24 do local k=n/24 local now={} for j=1,108 do now[j]=from[j]+(to[j]-from[j])*k end w.poseAt=now follow() if st.id then w.states[st.id]={[M.S.fallen]=1} end look(dt*1.01) end
   for _=1,200 do if st.phase=='down' or st.phase=='floor' then break end look(dt*1.01) end check(st.phase=='down' or st.phase=='floor','it lies: '..tostring(st.phase))
   -- (The game's ragdoll does not fall by itself here.)
   follow(true) h,d=drawn()
  end
  most=0
  o.way(w,npc,rag,st,A,X,look)
  look(o.after or 4)
  worst[#worst+1]=string.format('%s%s %.1f',why,o.lying and ' (lying)' or '',most)
  if os.getenv('NL_WAYS')=='all' then return end
  check(o.unseen or most<=4,why..(o.lying and ', lying' or '')..': what one sees jumped '..most)
  if not o.goes and not o.stays then check(npc.valid and not A.Waiting(npc) and npc.nodraw==false,why..': itself again') end
  if o.stays then check(A.Waiting(npc) and rag.valid and not rag.nodraw,why..': it lies on, and is seen') end
  check(o.errors or not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 end
 local function refuse(name) return function(w,npc,rag,st) local own=w.N[name] w.N[name]=function() w.N[name]=own return false,'refused' end end end
 local function steady(w,npc,rag,st) w.states[st.id]={[M.S.balancing]=1,[M.S.settled]=1} end
 run('steady',{way=steady,after=6})
 run('steady, blend 0',{way=steady,after=6,set={'mmdhl_active_ragdoll_blend',0}})
 run('steady, bones unread for a moment',{after=6,way=function(w,npc,rag,st) steady(w,npc,rag,st) local own=npc.GetBoneMatrix local n=0 npc.GetBoneMatrix=function(self,i) n=n+1 if n<40 then return nil end return own(self,i) end end})
 run('pose refused',{way=refuse('Pose')})
 run('state refused',{way=refuse('State')})
 run('a fault of the engine',{errors=true,way=function(w,npc,rag,st) w.states[st.id]={[M.S.broken]=1} end})
 run('an error in our own tick',{errors=true,way=function(w) w.poseError='made up' end})
 run('switched off',{way=function(w) w.set('mmdhl_active_ragdoll',0) end})
 run('switched off',{lying=true,way=function(w) w.set('mmdhl_active_ragdoll',0) end})
 run('its body removed',{goes=true,way=function(w,npc,rag) rag:Remove() end})
 run('its body removed',{goes=true,lying=true,way=function(w,npc,rag) rag:Remove() end})
 run('its NPC removed',{goes=true,lying=true,way=function(w,npc) npc:Remove() end})
 -- Through a floor that is thin, as the engine's body and as the game's own ragdoll: it is itself again, where there is room, and does not fall for ever.
 for _,lying in ipairs({false,true}) do
  run('fell out of the world',{drive=true,lying=lying,unseen=true,way=function(w,npc,rag,st,A,X,look)
   w.void=-500 mmdhl.seen={Watch=function() end,Right=function(n) w.righted=n return true end}
   for i=0,17 do rag.bodies[i].pos=rag.bodies[i].pos-Vector(0,0,900) rag.bodies[i].vel=Vector(0,0,-700) end
   for _=1,1.4*60 do w.advance(1/60) w.tick() for i=0,17 do if rag.bodies then rag.bodies[i].vel=Vector(0,0,-700) end end if w.righted then break end end
   check(w.righted==npc and not A.Waiting(npc),'put right') mmdhl.seen=nil
  end})
 end
 -- Kept from getting up, again and again.
 run('blocked get-ups',{drive=true,lying=true,stays=true,way=function(w,npc,rag,st,A,X,look)
  w.getUp={3.3,0}
  for try=1,5 do
   for _=1,2000 do if st.phase=='rise' then break end look(1/60) end check(st.phase=='rise','try '..try..': '..tostring(st.phase))
   w.states[st.id]={[M.S.rising]=1} w.syncFar=M.RISE_BLOCKED+30 look(1) w.syncFar=nil check(st.phase=='down' and A.Waiting(npc) and st.riseTries==try,'it lies down again: '..tostring(st.phase))
   for i=0,17 do rag.bodies[i].vel=Vector() end -- (The made-up physics never lets a body come to rest by itself.)
  end
 end})
 run('get-ups that fail',{lying=true,stays=true,way=function(w,npc,rag,st,A,X,look)
  w.getUp={3.3,0}
  for try=1,4 do
   for _=1,2000 do if st.phase=='rise' then break end look(1/60) end check(st.phase=='rise','try '..try)
   w.states[st.id]={} look(1/60) check(st.phase=='down' and A.Waiting(npc),'it lies on')
  end
 end})
 -- Killed or hit on the way over: it falls from there.
 run('killed on its way over',{goes=true,way=function(w,npc,rag,st,A,X,look) refuse('Pose')(w,npc,rag,st) look(.15) check(st.phase=='cross','on its way') rag:TakeDamageInfo(w.damage(500)) check(npc.dead and rag.bodies[0].motion==true,'a corpse that falls') end})
 run('hit on its way over',{stays=true,after=.5,way=function(w,npc,rag,st,A,X,look) refuse('Pose')(w,npc,rag,st) look(.15) check(st.phase=='cross','on its way') rag:TakeDamageInfo(w.damage(5)) check(st.phase=='down' and rag.bodies[0].motion==true and next(X.list)==nil,'it falls again') end})
 -- Where nobody sees it the NPC is there again at once, and the map's end puts everybody back.
 run('its body removed, unseen',{unseen=true,way=function(w,npc,rag,st) rag.pos=Vector() rag:Remove() check(npc.valid and npc.nodraw==false,'itself again') end})
 local w=game('server',true) w.set('mmdhl_active_ragdoll',1) local npc=w.char({asset='asset',health=60,full=60}) npc:TakeDamageInfo(w.damage(2)) w.tick()
 -- A save or the duplicator copies it meanwhile: where its body is, on the ground, not where it waits.
 w.ground=0 local rag for r in pairs(w.M.Driven()) do rag=r end rag.bodies[0].pos=Vector(40,8,5) npc.pos=Vector(40,8,-33) local data={Pos=Vector(npc.pos)} npc:OnEntityCopyTableFinish(data) check(data.Pos.x==40 and data.Pos.z==w.M.STAND_OVER,'copied where it can stand: '..data.Pos.z)
 w.hooks.PreCleanupMap['MMDHL.Active']() check(npc.OnEntityCopyTableFinish==nil,'and as itself again') check(npc.nodraw==false and not w.M.Waiting(npc) and next(w.M.Ways.list)==nil,'at once when the map is cleaned up')
 w.set('mmdhl_active_ragdoll',0) check(not w.hooks.Tick or w.hooks.Tick['MMDHL.ActiveWays']==nil,'and no tick is left')
 if os.getenv('NL_WAYS') then io.stderr:write(table.concat(worst,'; '),'\n') end
end

-- Hostile means hostile (ADR 0563): it wants the player from the moment it is there until one of the two is dead.
function scenarios.hostile_will()
 local kept={} for _,n in ipairs({'NPC_STATE_NONE','NPC_STATE_IDLE','NPC_STATE_ALERT','NPC_STATE_COMBAT','SCHED_MELEE_ATTACK1','SCHED_RANGE_ATTACK1','SCHED_CHASE_ENEMY','FL_NOTARGET','ACT_RELOAD','ACT_MELEE_ATTACK1','ACT_RANGE_ATTACK1','MASK_OPAQUE'}) do kept[n]=_G[n] or false end
 NPC_STATE_NONE,NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT=0,1,2,3 SCHED_CHASE_ENEMY,SCHED_MELEE_ATTACK1,SCHED_RANGE_ATTACK1=17,41,43 FL_NOTARGET=65536 ACT_RELOAD,ACT_MELEE_ATTACK1,ACT_RANGE_ATTACK1=67,64,16 MASK_OPAQUE=16513
 local w,A,ply
 local function world(o)
  w=game('server',true,{hostile=true}) w.set('mmdhl_active_ragdoll',1) A=w.M
  ply=w.player({pos=Vector(600,0,0)}) function ply:IsFlagSet(f) return self.unseen==true and f==FL_NOTARGET end function ply:InVehicle() return self.car==true end
 end
 local function soldier(o)
  o=o or {} local npc=w.char({asset='asset',health=100,full=100},o.class or 'npc_combine_s') npc.hates=not o.friend and ply or nil npc.state=NPC_STATE_IDLE npc.now=1 npc.orders={}
  function npc:GetNPCState() return self.state end function npc:SetNPCState(s) self.state=s end
  function npc:GetEnemy() if self.foe then return self.foe end end function npc:SetEnemy(e) self.foe=e end
  function npc:UpdateEnemyMemory(e,at) self.told=(self.told or 0)+1 self.where=at end
  function npc:SetSchedule(s) self.now=s self.orders[#self.orders+1]=s end function npc:GetCurrentSchedule() return self.now end
  function npc:GetActivity() return self.act or 0 end function npc:Visible(e) self.rays=(self.rays or 0)+1 return self.blind~=true end
  function npc:SetKeyValue(k,v) self.keyed=k..' '..v end
  if not o.empty then npc.weapon=w.weapon and w.weapon('weapon_smg1') or w.spawn('weapon_smg1',{}) end
  return npc
 end
 local function run(seconds) for _=1,seconds/.05 do w.advance(.05) w.tick() end end
 -- It stands idle and has never seen him: a second later he is its enemy, it knows where he is, it fights.
 world() local npc=soldier() run(1)
 check(npc.foe==ply and npc.state==NPC_STATE_COMBAT and npc.told>=1 and npc.where.x==600,'he is its enemy, and it knows where he is')
 check(npc.orders[1]==SCHED_RANGE_ATTACK1,'it sees him and has a gun: it fires, '..tostring(npc.orders[1]))
 -- Behind a wall it goes there, and is told again where he is; a way that does not exist is asked for less and less often.
 npc.blind=true npc.orders={} npc.now=1 local told=npc.told ply.pos=Vector(900,50,0) run(3)
 check(npc.orders[1]==SCHED_CHASE_ENEMY and npc.told>told and npc.where.x==900,'round the corner it comes after him')
 npc.orders={} run(30) check(#npc.orders>=1 and #npc.orders<=9,'no way there: asked for '..#npc.orders..' times in half a minute')
 -- One that goes, fires or strikes is left to it.
 npc.blind=false npc.now=1 npc.velocity=Vector(120,0,0) npc.orders={} npc.rays=0 run(3) check(#npc.orders==0,'it goes: nothing to be said') check(npc.rays<=4,'a ray a second is enough: '..npc.rays)
 npc.velocity=nil npc.act=ACT_RELOAD run(3) check(#npc.orders==0,'it reloads') npc.act=nil
 for _=1,30 do for _,f in pairs(w.hooks.EntityFireBullets or {}) do f(npc,{}) end run(.1) end check(#npc.orders==0,'it fires')
 -- In reach it strikes.
 ply.pos=Vector(50,0,0) npc.now=1 npc.orders={} run(2) check(npc.orders[1]==SCHED_MELEE_ATTACK1,'in reach it strikes')
 -- Nobody to be attacked, and the game's own switches.
 for name,o in pairs({dead={set=function() ply.health=0 function ply:Alive() return false end end},notarget={set=function() ply.unseen=true end},car={set=function() ply.car=true ply.pos=Vector(4000,0,0) end},friend={friend=true},
  ignored={cvar='ai_ignoreplayers'},asleep={cvar='ai_disabled'},off={cvar='mmdhl_active_ragdoll_hostile',to=0}}) do
  world() if o.cvar then w.set(o.cvar,o.to or 1) end if o.set then o.set() end
  local one=soldier(o) run(2) check(one.foe==nil and one.state==NPC_STATE_IDLE and #one.orders==0,name..': left alone')
 end
 -- Without a weapon it goes for one that lies about.
 world() local bare=soldier({empty=true}) local gun=w.spawn('weapon_smg1',{pos=Vector(200,0,0)}) ents.FindInSphere=function() return {gun} end run(1)
 check(bare.target==gun and bare.orders[1]==SCHED_NEW_WEAPON,'it fetches a weapon') ents.FindInSphere=function() return {} end
 -- Hit: short in the engine's hands, no hand on the wound, and in the fight the moment it is itself again. A friendly one takes its time.
 local function hit(o)
  world() w.set('mmdhl_active_ragdoll_linger',5) w.set('mmdhl_active_ragdoll_getup',2)
  local one=soldier(o) run(1) one.state=NPC_STATE_ALERT one.orders={} one:TakeDamageInfo(w.damage(8)) local st for _,x in pairs(A.Driven()) do st=x end check(st and st.npc==one,'taken')
  return one,st
 end
 local foe,sf=hit() check(sf.hostile==true and A.Hostile(sf.ent)==true and A.Hostile(foe)==true,'known as hostile, body and all')
 local friend,sg=hit({friend=true}) check(not sg.hostile and A.Hostile(sg.ent)==false,'and the friend is none')
 check(sf.linger<sg.linger*.5,'a short reaction: '..sf.linger..' of '..sg.linger)
 foe,sf=hit() foe.told=0 A.HandBack(foe,'test') check(foe.state==NPC_STATE_COMBAT and foe.foe==ply and foe.told==1,'in the fight before it may move')
 -- And then at once, whatever the game had in mind for it (cover, first of all).
 foe.now=187 foe.orders={} run(.3) check(foe.orders[1]==SCHED_RANGE_ATTACK1,'it fires as soon as it may: '..tostring(foe.orders[1])) foe.orders={} run(.5) check(#foe.orders==0,'and is given its time')
 friend,sg=hit({friend=true}) sg.was.state=NPC_STATE_IDLE A.HandBack(friend,'test') check(friend.state==NPC_STATE_IDLE,'the friend is calm again')
 -- Its coda is none, its get-up soon.
 foe,sf=hit() sf.onFeet=true sf.speed=0 for _=1,60 do w.advance(.05) A.Acts.Coda(sf,w.now) check(sf.coda==nil,'no eyes for its wound') end
 local waits={} for _,o in ipairs({{},{friend=true}}) do math.randomseed(7) local _,st=hit(o) w.states[st.id]={[M.S.fallen]=1} for _=1,60 do w.advance(.02) w.tick() if st.phase=='down' then break end end waits[#waits+1]=st.getup or st.floorFor end
 check(waits[1] and waits[2] and waits[1]<waits[2]*.45,'soon up again: '..tostring(waits[1])..' of '..tostring(waits[2]))
 check(not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 for n,v in pairs(kept) do _G[n]=v or nil end
end

-- Somebody stands on her (ADR 0563): whoever lies there and lives gets him off and gets up; who is badly hurt gives up; the dead
-- do nothing; and what the player feels of it is as strong as the setting says.
function scenarios.stood_on()
 local dt=1/66
 local function world(o)
  o=o or {}
  local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local A=w.M w.getUp={3.3,0}
  local ply=w.player({pos=Vector(0,0,10)}) ply.felt={punches=0,small=0,off=nil}
  function ply:InVehicle() return self.car==true end function ply:EyeAngles() return Angle(0,0,0) end
  function ply:ViewPunch(a) self.felt.punches=self.felt.punches+1 self.felt.most=math.max(self.felt.most or 0,math.abs(a.p),math.abs(a.r)) end
  function ply:SetVelocity(v) local s=math.sqrt(v.x^2+v.y^2) if s>90 then self.felt.off=self.felt.off or {at=w.now,v=v,s=s} else self.felt.small=self.felt.small+1 end end
  local load=nil mmdhl.life={Burden=function(ent) return load end}
  local npc=w.char({asset='asset',health=o.health or 100,full=100}) npc:TakeDamageInfo(w.damage(2)) w.tick() w.advance(dt) w.tick()
  local st,rag for r,x in pairs(A.Driven()) do st,rag=x,r end check(st and st.npc==npc,'taken')
  function rag:SetCollisionGroup(v) self.group=v end function rag:GetCollisionGroup() return self.group or 0 end
  function ply:WorldSpaceAABB() return Vector(self.pos.x-16,self.pos.y-16,self.pos.z),Vector(self.pos.x+16,self.pos.y+16,self.pos.z+72) end
  -- It lies on its back.
  local bind=st.bind local pose={} A.Place(bind,bind.stand,4,2,0,10,pose)
  local s,c=math.sin(math.rad(-45)),math.cos(math.rad(-45)) local hx,hy,hz=pose[1],pose[2],pose[3]
  for i=0,17 do local k=i*6 local x,y,z=A.QRot(0,s,0,c,pose[k+1]-hx,pose[k+2]-hy,pose[k+3]-hz) local ax,ay,az,aw=A.AngleQuat(pose[k+4],pose[k+5],pose[k+6])
   pose[k+1],pose[k+2],pose[k+3]=hx+x,hy+y,5+z pose[k+4],pose[k+5],pose[k+6]=A.QuatAngles(A.QMul(0,s,0,c,ax,ay,az,aw)) end
  w.poseAt=pose for i=0,17 do local k,q=i*6,rag.bodies[i] q.pos=Vector(pose[k+1],pose[k+2],pose[k+3]) q.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) q.vel=Vector() end
  local function run(seconds,stop) for _=1,seconds/dt do if st.id then w.states[st.id]={[M.S.fallen]=1} end w.advance(dt) w.tick() for i=0,17 do rag.bodies[i].vel=Vector() end if stop and stop() then return true end end end
  local b=rag.bodies[2]
  local function stands(on) load=on and {by=ply,kind='player',body=2,mass=85,since=w.now,at=Vector(b.pos.x,b.pos.y+2,b.pos.z+5)} or nil end
  return w,A,ply,npc,st,rag,run,stands,function() return load end
 end
 -- In the engine's hands when it is stepped on, and as the game's own ragdoll.
 for _,where in ipairs({'floor','down'}) do
  local w,A,ply,npc,st,rag,run,stands=world()
  if where=='down' then st.getup=100 end
  check(run(6,function() return st.phase==where or st.phase=='floor' or st.phase=='down' end),'it lies: '..tostring(st.phase))
  stands(true) local began=w.now local seen={} local gone
  local ok=run(16,function()
   local g=st.muscle and st.muscle.press if g then seen[g.state]=true end
   -- (While he goes the two do not touch: shoved while he stands in what he stands on, he would stay there.)
   if ply.felt.off and not gone then gone=w.now stands(false) check(rag.group==COLLISION_GROUP_WEAPON,'nothing holds him where he is') ply.pos=Vector(rag.bodies[2].pos.x+70,rag.bodies[2].pos.y,0) end
   check(st.phase~='rise' or not ply.felt.off==false,'nobody gets up under him')
   return gone and st.phase=='rise'
  end)
  check(seen.caught and seen.bout and seen.breathe and seen.heave,'the breath goes out of her, bouts, pauses, the throw')
  check(gone and gone-began>1.5 and gone-began<13,'he is off after '..tostring(gone and gone-began)..' s') check(ok,'and she gets up soon: '..tostring(st.phase)) check(rag.group==0 and next(A.Burden.slips)==nil,'solid to him again')
  local v=ply.felt.off.v check(v.z>60 and v.z<=A.Burden.HOP and ply.felt.off.s<=A.Burden.STUMBLE+.01,'a stumble with a hop, no flight') check(ply.felt.small>=1 and ply.felt.punches>ply.felt.small and ply.felt.most<8,'he felt it coming: '..ply.felt.small)
  local told for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveThrewOff' then told=x end end check(told and told[2]==rag and told[3]==ply and told[4]==true,'add-ons are told')
  check(not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 end
 -- The setting: at 0 he feels nothing at all, and she fights all the same; Shove answers whether he did.
 local w,A,ply,npc,st,rag,run,stands=world() w.set('mmdhl_active_ragdoll_push',0) run(6,function() return st.phase=='floor' or st.phase=='down' end) stands(true) local thrown
 ply.pos=Vector(rag.bodies[2].pos.x,rag.bodies[2].pos.y,8)
 run(14,function() local g=st.muscle and st.muscle.press thrown=thrown or g and g.state=='heave' return thrown end) run(.3) check(thrown and ply.felt.punches==0 and not ply.felt.off and ply.felt.small==0,'nothing of it is felt')
 -- He stays where he is: she comes out from under him, and they are solid to each other again when she is out, not before.
 check(rag.group==COLLISION_GROUP_WEAPON,'they do not touch for that long') run(1.5) check(rag.group==COLLISION_GROUP_WEAPON,'while she is under him') local on=ply.pos ply.pos=Vector(on.x+90,on.y,0) run(.4) check(rag.group==0 and next(A.Burden.slips)==nil,'and then they do') stands(false)
 check(A.Shove(ply,Vector(1,0,0),1)==false,'off') w.set('mmdhl_active_ragdoll_push',50) check(A.Shove(ply,Vector(0,3,0),1)==true and ply.felt.small==1,'half as strong') w.set('mmdhl_active_ragdoll_push',100)
 ply.move=MOVETYPE_NOCLIP check(A.Shove(ply,Vector(1,0,0),1)==false,'who flies feels no ground') ply.move=MOVETYPE_WALK ply.car=true check(A.Shove(ply,Vector(1,0,0),1)==false,'nor who sits in a car') check(A.Shove(npc,Vector(1,0,0),1)==false and A.Shove(nil,Vector(),1)==false,'nor who is no player')
 w.set('mmdhl_active_ragdoll',0)
 -- A thing that is too heavy for her: the same, by its owner. A light one slides down; when that lies on her again (it does here,
 -- wherever it goes) she comes out from under it the second time.
 for _,kg in ipairs({900,250,12}) do
  w,A,ply,npc,st,rag,run,stands=world() run(6,function() return st.phase=='floor' or st.phase=='down' end) local b=rag.bodies[2] local crate=w.prop(kg,{pos=Vector(b.pos.x,b.pos.y,14)}) function crate:WorldSpaceAABB() return Vector(self.pos.x-20,self.pos.y-20,self.pos.z-6),Vector(self.pos.x+20,self.pos.y+20,self.pos.z+20) end
  function crate:SetOwner(e) self.owner=e end function crate:GetPhysicsObjectCount() return 1 end function crate:GetPhysicsObjectNum() return self.phys end local load={by=crate,kind='thing',body=2,mass=kg,since=w.now,at=Vector(b.pos.x,b.pos.y+2,b.pos.z+5)} mmdhl.life={Burden=function() return load end}
  local v=0 check(run(16,function() v=math.max(v,crate.phys.vel:Length()) return IsValid(crate.owner) or v>50 end),kg..' kg: she gets rid of it') if kg>100 then check(crate.owner==rag and v<20,'she comes out from under it') crate.pos=Vector(crate.pos.x+200,crate.pos.y,14) run(.6) check(not IsValid(crate.owner),'and it is solid to her again')
  else check(not IsValid(crate.owner),'pushed off') check(st.threw and st.threw.by==crate,'remembered') check(run(A.Burden.AGAIN,function() return IsValid(crate.owner) end),'on her again: she comes out from under it') end
  load=nil check(not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 end
 -- A ragdoll that nobody drives (the life layer's): shoved off it, the two do not touch until nothing of it is in his place.
 do
  local w,A,ply=world() local every={} timer.Create=function(id,s,_,f) every[id]=f end timer.Remove=function(id) every[id]=nil end timer.Exists=function(id) return every[id]~=nil end
  local other={valid=true,at=Vector(0,0,6),group=0} function other:IsValid() return self.valid end function other:GetPhysicsObjectCount() return 2 end function other:GetPhysicsObjectNum() local s=self return {valid=true,IsValid=function() return true end,GetPos=function() return s.at end} end
  function other:GetCollisionGroup() return self.group end function other:SetCollisionGroup(v) self.group=v end ply.pos=Vector(4,0,10) ply.felt={punches=0,small=0}
  A.Shove(ply,Vector(1,0,0),.4,other) check(other.group==0,'a small shove leaves it solid') check(A.Shove(ply,Vector(1,0,0),.9,other)==true and other.group==COLLISION_GROUP_WEAPON,'a stumble lets him go')
  for _=1,8 do w.advance(.1) if every['MMDHL.LetGo'] then every['MMDHL.LetGo']() end end check(other.group==COLLISION_GROUP_WEAPON,'as long as he is in it') ply.pos=Vector(70,0,0) w.advance(.1) every['MMDHL.LetGo']() check(other.group==0 and every['MMDHL.LetGo']==nil,'then it is solid to him again, and nothing runs') w.set('mmdhl_active_ragdoll',0)
 end
 -- Somebody stands where she would get up, on her or not: she does not rise into him. He flies: he is no matter.
 for _,o in ipairs({{},{flies=true},{far=true}}) do
  w,A,ply,npc,st,rag,run,stands=world() mmdhl.life=nil check(run(6,function() return st.phase=='floor' or st.phase=='down' end),'she lies') local b=rag.bodies[0].pos local dx,dy=A.Ground.Lands(st) check(math.abs(math.sqrt(dx*dx+dy*dy)-40)<.1 or math.abs(math.sqrt(dx*dx+dy*dy)-21)<.1,'a get-up takes her toward her feet') ply.pos=o.far and Vector(b.x-dy*2,b.y+dx*2,0) or Vector(b.x+dx,b.y+dy,0) if o.flies then ply.move=MOVETYPE_NOCLIP end
  local asked=0 local own=A.Ground.Room A.Ground.Room=function(...) asked=asked+1 return own(...) end run(9,function() return asked>0 or st.phase=='rise' end) check((asked>0)==(not o.flies and not o.far),(o.flies and 'he flies' or o.far and 'he is beside her' or 'she looks for room first')..': '..asked..' '..tostring(st.phase)) w.set('mmdhl_active_ragdoll',0)
 end
 -- Badly hurt: she holds on and gives up, nobody is thrown.
 w,A,ply,npc,st,rag,run,stands=world({health=9}) run(6,function() return st.phase=='floor' or st.phase=='down' end) stands(true) local given
 run(25,function() local g=st.muscle and st.muscle.press check(not g or g.state~='heave','too weak for that') given=given or g and g.state=='given' end) check(given and not ply.felt.off,'she gives up') w.set('mmdhl_active_ragdoll',0)
 -- The dead do nothing of their own.
 w,A,ply,npc,st,rag,run,stands=world() run(6,function() return st.phase=='down' end) rag:TakeDamageInfo(w.damage(900)) stands(true) check(A.Burden.Load(st,w.now)==nil,'nothing is asked for a dead one') check(rag.MMDHLKilled and rag.MMDHLKilled.at,'and how she died is left with her')
 w.set('mmdhl_active_ragdoll',0) mmdhl.life=nil
end

-- What one does on the ground that wants something (active_ground.lua): where she cannot get up she goes to where she can; one that
-- hates the player fires from there, fetches its gun and takes his ankle.
function scenarios.on_the_ground()
 local dt=1/66
 local kept={} for _,n in ipairs({'NPC_STATE_NONE','NPC_STATE_IDLE','NPC_STATE_ALERT','NPC_STATE_COMBAT','FL_NOTARGET','MASK_OPAQUE','SCHED_CHASE_ENEMY','SCHED_MELEE_ATTACK1','SCHED_RANGE_ATTACK1'}) do kept[n]=_G[n] or false end
 NPC_STATE_NONE,NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT=0,1,2,3 FL_NOTARGET,MASK_OPAQUE=65536,16513 SCHED_CHASE_ENEMY,SCHED_MELEE_ATTACK1,SCHED_RANGE_ATTACK1=17,41,43
 check(M.HoldsOn('small','hit',1,false,.5) and not M.HoldsOn('small','hit',1,true,.6) and M.HoldsOn('small','hit',1,true,.2),'a hit, and one in that arm') check(M.HoldsOn('big','down',0,false,.4) and not M.HoldsOn('big','down',0,false,.6) and M.HoldsOn('small','down',0,false,.6),'going down')
 check(not M.HoldsOn('small','dead',0,false,0) and not M.HoldsOn('small','shock',0,false,0),'dead or shocked it lets go')
 local w,A,ply,npc,st,rag,run
 local function lies(o)
  o=o or {} w=game('server',true,{drive=true,hostile=o.foe}) w.set('mmdhl_active_ragdoll',1) w.ground=0 A=w.M w.getUp={3.3,0} mmdhl.life=nil
  ply=w.player({pos=o.at or Vector(600,0,0)}) function ply:InVehicle() return false end function ply:EyeAngles() return Angle(0,0,0) end function ply:ViewPunch() self.felt=(self.felt or 0)+1 end function ply:SetVelocity(v) self.pushed=v end function ply:IsOnGround() return self.flies~=true end
  npc=w.char({asset='asset',health=100,full=100},'npc_combine_s') if o.foe then npc.hates=ply end function npc:GetNPCState() return self.s or 1 end function npc:SetNPCState(x) self.s=x end function npc:GetEnemy() if self.foe then return self.foe end end function npc:SetEnemy(e) self.foe=e end
  function npc:UpdateEnemyMemory() end function npc:GetCurrentSchedule() return 1 end function npc:GetActivity() return 0 end function npc:Visible() return true end function npc:SetKeyValue() end function npc:PickupWeapon(x) self.weapon=x x.owner=self self.picked=x end
  if o.gun then npc.weapon=w.spawn('weapon_smg1',{owner=npc}) end
  -- (The way to him is free.)
  local line=util.TraceLine util.TraceLine=function(t) if t.mask==MASK_OPAQUE then return {Fraction=1} end return line(t) end
  M.HoldsOn=function() return o.gun=='keeps' end A.HoldsOn=M.HoldsOn
  npc:TakeDamageInfo(w.damage(2)) w.tick() w.advance(dt) w.tick() for r,x in pairs(A.Driven()) do st,rag=x,r end check(st and st.npc==npc,'taken')
  local bind=st.bind local pose={} A.Place(bind,bind.stand,4,2,0,10,pose)
  local s,c=math.sin(math.rad(-45)),math.cos(math.rad(-45)) local hx,hy,hz=pose[1],pose[2],pose[3]
  for i=0,17 do local k=i*6 local x,y,z=A.QRot(0,s,0,c,pose[k+1]-hx,pose[k+2]-hy,pose[k+3]-hz) local ax,ay,az,aw=A.AngleQuat(pose[k+4],pose[k+5],pose[k+6])
   pose[k+1],pose[k+2],pose[k+3]=hx+x,hy+y,5+z pose[k+4],pose[k+5],pose[k+6]=A.QuatAngles(A.QMul(0,s,0,c,ax,ay,az,aw)) end
  w.poseAt=pose for i=0,17 do local k,q=i*6,rag.bodies[i] q.pos=Vector(pose[k+1],pose[k+2],pose[k+3]) q.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) q.vel=Vector() end
  run=function(seconds,stop) for _=1,seconds/dt do if st.id and st.phase~='rise' then w.states[st.id]={[M.S.fallen]=1} end w.advance(dt) w.tick() for i=0,17 do rag.bodies[i].vel=Vector() end if stop and stop() then return true end end end
 end
 -- Kept from getting up once, she looks for room: none, she lies there for a while and asks again; some, she goes there and gets up.
 local own=nil
 lies() local room=nil own=A.Ground.Room A.Ground.Room=function() A.asked=(A.asked or 0)+1 if room then return room[1],room[2],0 end end
 check(run(12,function() return st.phase=='rise' end),'she gets up') check(A.asked==nil,'nobody looks for room the first time')
 w.states[st.id]={[M.S.rising]=1} w.syncFar=M.RISE_BLOCKED+30 check(run(2,function() return st.phase=='down' end),'something is in the way') w.syncFar=nil
 check(run(20,function() return A.asked~=nil end) and st.phase=='floor' and st.goal==nil,'no room: she lies on, '..tostring(st.phase)) run(2) check(st.phase=='floor' and npc.nodraw==true,'and is not stood up')
 local h=rag.bodies[0].pos room={h.x+50,h.y} check(run(12,function() return st.goal~=nil end) and math.abs(st.goal.x-h.x-50)<.01,'there is room beside her: she goes there')
 local c=rag.bodies[2] c.pos=Vector(h.x+48,h.y,5) room={h.x,h.y} run(.2) check(st.goal==nil,'she is there') check(run(4,function() return st.phase=='rise' end),'and gets up there')
 w.set('mmdhl_active_ragdoll',0)
 -- The gun is still in its hand: it fires from the floor, when its arm is on him, and gets up after a while. A friend does not.
 lies({foe=true,gun='keeps'}) check(run(8,function() return st.phase=='floor' end),'on the floor') check(st.gun and st.gun.kept,'it kept its gun') w.set('mmdhl_active_ragdoll_aim',2)
 local far=ply:WorldSpaceCenter()-rag.bodies[11].pos far:Normalize() rag.bodies[10].pos=rag.bodies[11].pos-far*8 rag.bodies[11].ang=far:Angle() run(1.2) check(w.bullets and #w.bullets>=2 and (w.bullets[1].Attacker==npc),'it fires: '..tostring(w.bullets and #w.bullets)) check(run(8,function() return st.phase=='rise' end),'and gets up') w.set('mmdhl_active_ragdoll',0)
 -- He stands on it: it fires at him from below, and its other hand does not let him walk off.
 lies({foe=true,gun='keeps'}) check(run(8,function() return st.phase=='floor' end),'on the floor') w.set('mmdhl_active_ragdoll_aim',2) local b=rag.bodies[2].pos ply.pos=Vector(b.x,b.y,b.z+5) ply.velocity=Vector(80,0,0)
 local load={by=ply,kind='player',body=2,mass=85,since=w.now,at=Vector(b.x,b.y,b.z+5)} mmdhl.life={Burden=function() return load end} local to=ply:WorldSpaceCenter()-rag.bodies[11].pos to:Normalize() rag.bodies[10].pos=rag.bodies[11].pos-to*8 rag.bodies[11].ang=to:Angle() rag.bodies[7].pos=Vector(b.x+1,b.y,b.z+8)
 run(1.6,function() return st.muscle and st.muscle.press and st.muscle.press.state=='bout' and w.bullets and ply.pushed and math.abs(ply.pushed.x+80*(1-math.exp(-A.Ground.DRAGS/66)))<1 end) check(w.bullets and #w.bullets>=1,'it fires from below') check(ply.pushed and math.abs(ply.pushed.x+80*(1-math.exp(-A.Ground.DRAGS/66)))<1,'and holds him: '..tostring(ply.pushed and ply.pushed.x)) mmdhl.life=nil w.set('mmdhl_active_ragdoll',0)
 lies({gun='keeps'}) run(8,function() return st.phase=='floor' end) run(1.2) check(not w.bullets,'a friend does not fire') w.set('mmdhl_active_ragdoll',0)
 -- It dropped it: it crawls there, and has it again when a hand is on it.
 lies({foe=true,gun='drops'}) check(run(8,function() return st.phase=='floor' end),'on the floor') local gun=st.gun and st.gun.ent or w.spawn('weapon_smg1',{}) check(not npc.weapon,'without its gun') gun.owner=nil gun.parent=nil gun.pos=Vector(rag.bodies[2].pos.x+60,rag.bodies[2].pos.y,3) function gun:WorldSpaceCenter() return self.pos end
 ents.FindInSphere=function() return {gun} end check(run(3,function() return st.goal~=nil end) and st.goal.ent==gun,'it goes for it') rag.bodies[7].pos=Vector(gun.pos.x+3,gun.pos.y,3) run(.1) check(npc.picked==gun and st.gun and st.gun.kept and st.gun.ent==gun and st.goal==nil,'and has it again') ents.FindInSphere=function() return {} end w.set('mmdhl_active_ragdoll',0)
 -- He stands beside it: a hand takes his ankle, he goes slowly, tears himself loose; with the setting at 0 he does not feel it.
 for _,push in ipairs({100,0}) do
  lies({foe=true}) w.set('mmdhl_active_ragdoll_push',push) check(run(8,function() return st.phase=='floor' end),'on the floor') local s=rag.bodies[5].pos ply.pos=Vector(s.x+6,s.y+4,0) ply.velocity=Vector(100,0,0)
  check(run(2,function() return st.ankle~=nil end),'it reaches for his ankle') local k=st.ankle.k local hand=rag.bodies[k==1 and 7 or 11] hand.pos=Vector(ply.pos.x,ply.pos.y,5) run(.1) check(st.ankle and st.ankle.since,'it has it')
  if push>0 then check((ply.felt or 0)>=1,'a pull at once') end ply.pushed=nil run(.1) if push>0 then check(ply.pushed and math.abs(ply.pushed.x+100*(1-math.exp(-A.Ground.DRAGS/66)))<1 and (ply.felt or 0)>=1,'he goes slowly') else check(not ply.felt and (not ply.pushed or ply.pushed.x==0),'nothing is felt') end
  local told for _,x in ipairs(w.ran) do if x[1]=='MMDHLActiveGrabbedLeg' then told=x end end check(told and told[3]==ply,'add-ons are told')
  -- And the other fist strikes at that leg.
  ply.struck=nil function ply:TakeDamageInfo(d) self.struck=(self.struck or 0)+1 self.blow=d end st.ankle.lasts=9 local other=rag.bodies[k==1 and 11 or 7] other.pos=Vector(ply.pos.x+4,ply.pos.y,9) ply.velocity=Vector() check(run(1.6,function() return ply.struck end) and ply.struck==1,'a blow at his shin')
  check(ply.blow.attacker==npc and ply.blow.kind==DMG_CLUB and ply.blow.amount>=2 and ply.blow.amount<=8,'its own, and no more than a kick: '..tostring(ply.blow.amount)) run(.5) check(ply.struck==1,'one at a time')
  ply.pos=Vector(s.x+90,s.y,0) run(.1) check(st.ankle==nil and w.now<st.ankleNext,'torn loose, and not at once again') w.set('mmdhl_active_ragdoll',0)
 end
 A.Ground.Room=own check(not w.errors,w.errors) M.HoldsOn=nil for n,v in pairs(kept) do _G[n]=v or nil end
end

-- The fall of one that is killed is this file's (ADR 0562): shot as it runs its legs carry it a few steps further, a hand goes to the
-- wound, a shot in the head drops it; and what is known of the death goes with the body to whoever has it then.
function scenarios.last_steps()
 local dt=1/66
 local function kill(o)
  local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local A=w.M mmdhl.life={Still=function() return w.still end,Stage=function() return w.stage end}
  local ply=w.player({pos=Vector(200,0,0)}) local npc=w.char({asset='asset',health=20,full=100,velocity=o.runs and Vector(170,0,0) or nil})
  local d=w.damage(60,o.kind) d.attacker=ply d.force=Vector(-900,0,0) local bone=npc:GetBoneMatrix(o.head and 3 or 2):GetTranslation() d.position=Vector(bone.x+(o.head and 0 or 2),bone.y,bone.z) npc:TakeDamageInfo(d) if not npc.dead then npc.dead=true end
  local st,rag for r,x in pairs(A.Driven()) do st,rag=x,r end return w,A,st,rag,npc
 end
 local w,A,st,rag=kill({runs=true}) check(st and st.kind=='corpse' and A.Has(rag)==true,'its body, still the engine\'s and its own muscles\'') local k=rag.MMDHLKilled
 check(k and k.running==true and k.speed>=165 and k.head==false and k.part==2 and k.by and k.by:IsPlayer() and k.amount==60,'what is known of it: part '..tostring(k and k.part)..', speed '..tostring(k and k.speed))
 check(st.runsFor and st.runsFor>=A.RUNS_ON[1] and st.runsFor<=A.RUNS_ON[2] and st.phase=='limp','its legs carry on for '..tostring(st.runsFor)) check(st.woundSpot and st.woundSpot[4]==2,'and a hand knows where it was hit')
 for _,i in ipairs({13,14,16,17}) do rag.bodies[i].pos.z=(i==13 or i==16) and 18 or 3 end for i=0,17 do rag.bodies[i].vel=Vector(170,0,0) end for _=1,12 do w.advance(dt) w.tick() for i=0,17 do rag.bodies[i].vel=Vector(170,0,0) end end check(st.muscle and st.muscle.kind=='die' and st.muscle.stride,'they step')
 for i=0,17 do rag.bodies[i].vel=Vector() end w.states[st.id]={[M.S.resting]=1} w.still=0 for _=1,3/dt do w.advance(dt) w.tick() if not A.Has(rag) then break end end check(A.Has(rag)==false and rag.valid,'then it is left to whoever has the dead') check(rag.MMDHLKilled.left==nil or type(rag.MMDHLKilled.left)=='boolean','which hand is on the wound')
 w.stage=2 w.still=nil w.advance(31) check(rag.valid,'down: she has not died') w.stage=3 w.advance(6) check(rag.valid,'nor when she is out') w.stage=4 w.still=0
 w.advance(31) check(rag.valid,'a body whose nerves still twitch is not taken away') w.still=29 w.advance(31) check(rag.valid,'nor one that has not lain still for as long as bodies stay') w.still=40 w.advance(31) check(not rag.valid,'then it goes') w.set('mmdhl_active_ragdoll',0)
 -- Many of them: the one that has been dead the longest makes room, and none that has not died.
 w,A,st,rag=kill({}) local all={} w.stage=2 for n=1,24 do local r=w.ragdoll() all[n]=r A.server.lie[n]=r end mmdhl.life.Stage=function(r) return r==all[1] and 2 or 4 end for i=0,17 do rag.bodies[i].vel=Vector() end w.states[st.id]={[M.S.resting]=1} for _=1,3/dt do w.advance(dt) w.tick() if not A.Has(rag) then break end end
 check(all[1].valid and not all[2].valid and all[3].valid and rag.valid,'the oldest of the dead goes, not one that has not died') w.set('mmdhl_active_ragdoll',0)
 w,A,st,rag=kill({runs=true,head=true}) check(st.runsFor==nil and rag.MMDHLKilled.head==true and st.woundBody==3,'a shot in the head drops it') w.set('mmdhl_active_ragdoll',0)
 w,A,st,rag=kill({runs=true}) check(rag:GetNW2Bool('MMDHLUnposed',false)==true,'not in its own pose yet') rag.pos=Vector(rag.bodies[0].pos) w.advance(dt) w.tick() check(rag:GetNW2Bool('MMDHLUnposed',true)==false,'one that died at once is told of as well') w.set('mmdhl_active_ragdoll',0)
 w,A,st,rag=kill({}) check(st.runsFor==nil and rag.MMDHLKilled.running==false,'who stood does not run') w.set('mmdhl_active_ragdoll',0) mmdhl.life=nil check(not w.errors,w.errors)
 -- The game moves an NPC step by step and says nothing of it in its velocity: where it was tells how fast it goes.
 for _,o in ipairs({{speed=200,want=200},{speed=0,want=0},{speed=9000,want=0,why='one that was moved'},{speed=0,says=215,want=215,why='by its own word'},{speed=0,says=215,stands=true,want=0,why='it has stopped'}}) do
  local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local npc=w.char({asset='asset',health=100,full=100}) if o.says then function npc:GetMoveVelocity() return Vector(0,o.says,0) end function npc:IsMoving() return not o.stands end end
  -- (It goes in steps, ten times a second.)
  local owed=0 for n=1,45 do w.advance(dt) owed=owed+o.speed*dt if n%7==0 then npc.pos=npc.pos+Vector(0,owed,0) owed=0 end w.tick() end check(npc:GetVelocity():Length()==0,'it says nothing')
  npc:TakeDamageInfo(w.damage(4)) local st for _,x in pairs(w.M.Driven()) do st=x end check(st and math.abs(st.ran-o.want)<o.want*.2+.01,(o.why or 'its speed')..': '..tostring(st and st.ran)..' of '..o.want) if o.want>0 then check(math.abs(st.ent.bodies[0].vel.y-o.want)<40,'and its body goes on: '..st.ent.bodies[0].vel.y) end w.set('mmdhl_active_ragdoll',0)
 end
 -- One that dies as it runs is told again as well: its legs carry on, or it fell where it stood. (Its muscles add to what it has.)
 for _,late in ipairs({false,true}) do
  local dt=1/120 local w,A,st,rag=kill({runs=true}) local begins={} local function ticks() for i=0,17 do begins[i]=Vector(rag.bodies[i].vel) end w.advance(dt) w.tick() end local function mean() local s=0 for i=0,17 do s=s+rag.bodies[i].vel.x end return s/18 end
  check(mean()>140,'told as it dies: '..mean()) ticks() if late then ticks() end for i=0,17 do rag.bodies[i].vel=rag.bodies[i].vel-begins[i] end check(math.abs(mean())<60,'forgotten: '..mean())
  w.advance(dt) w.tick() check(mean()>120,(late and 'late: ' or '')..'it goes on as it ran: '..mean()) w.set('mmdhl_active_ragdoll',0) mmdhl.life=nil
 end
 -- Its pose is sent only after the game's first step with it, which moves its own place to its hips: until then the clients are told so.
 for _,late in ipairs({false,true}) do
  local dt=1/120 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(4)) local rag for r in pairs(w.M.Driven()) do rag=r end
  check(rag:GetNW2Bool('MMDHLUnposed',false)==true,'not in its own pose yet') w.advance(dt) w.tick() check(rag:GetNW2Bool('MMDHLUnposed',false)==true,'nor a tick later')
  if late then w.advance(w.M.POSED) else rag.pos=Vector(rag.bodies[0].pos) w.advance(dt) end w.tick() check(rag:GetNW2Bool('MMDHLUnposed',true)==false,late and 'nobody waits for it for ever' or 'its place is at its hips: now it is') w.set('mmdhl_active_ragdoll',0)
 end
 -- The game's first step with a body that was just let go forgets how it went: what is left is the last difference it was told. It is told
 -- again, once. (late: two ticks before that step; kept: a game that forgets nothing; stopped: something is in the way, later on.)
 for _,o in ipairs({{},{late=true},{kept=true},{stopped=true}}) do
  local dt=1/120 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local goes=215 w.N.Lead=function(_,out) for i=0,17 do local k=i*7 out[k+1],out[k+2],out[k+3],out[k+4],out[k+5],out[k+6],out[k+7]=0,goes,0,0,0,0,0 end return true end
  -- (What the engine is told of them, each tick.)
  local hears local sync=w.N.Sync w.N.Sync=function(id,seen,...) hears=0 for i=0,17 do hears=hears+seen[i*12+8]/18 end return sync(id,seen,...) end
  local npc=w.char({asset='asset',health=100,full=100}) function npc:GetMoveVelocity() return Vector(0,215,0) end function npc:IsMoving() return true end
  npc:TakeDamageInfo(w.damage(4)) local st,rag for r,x in pairs(w.M.Driven()) do st,rag=x,r end local function mean() local s=0 for i=0,17 do s=s+rag.bodies[i].vel.y end return s/18 end
  for _=1,o.late and 2 or 1 do w.advance(dt) w.tick() end check(math.abs(mean()-215)<30,'told: '..mean()) local before=mean()
  if not o.kept then for i=0,17 do local b=rag.bodies[i] b.vel=b.vel-(o.late and b.vel or Vector(0,215,0)) end check(math.abs(mean())<30,'forgotten: '..mean()) end
  w.advance(dt) w.tick() check(math.abs(hears-before)<30 and math.abs(mean()-before)<30,(o.late and 'late' or o.kept and 'kept' or 'at once')..': it goes on: '..hears..' of '..before)
  if o.stopped then for _=1,8 do w.advance(dt) w.tick() end goes=0 for i=0,17 do rag.bodies[i].vel=Vector() end w.advance(dt) w.tick() check(math.abs(hears)<30,'and what stops it later stops it: '..hears) end w.set('mmdhl_active_ragdoll',0)
 end
end

-- What a client sees when somebody is hit who runs (active_glide.lua): the body is drawn at once where the NPC would be drawn a
-- tenth of a second later. It begins where that one was on the screen.
function scenarios.glide()
 local w=game('client',true) local G=mmdhl.active.Glide check(G,'there on a client, the switch on or off') local appears=w.hooks.MMDHLCharacterAppeared['MMDHL.Glide']
 local function one(x,o) o=o or {}
  local e={valid=true,bones={Vector(x,0,40),Vector(x,0,56),Vector(x+3,0,4)},calls={},index=o.index or 5,npc=o.npc} function e:IsValid() return self.valid end function e:LookupBone(n) return n=='ValveBiped.Bip01_Pelvis' and 0 or nil end
  function e:EntIndex() return self.index end function e:IsNPC() return self.npc==true end function e:IsDormant() return o.dormant==true end function e:InvalidateBoneCache() end
  -- (The game's: the bones as the server has them, then whoever asked to change them.)
  function e:SetupBones() self.drawn={} for i,v in ipairs(self.bones) do self.drawn[i]=Vector(v) end for _,f in pairs(self.calls) do f(self,#self.bones) end end
  function e:GetBoneMatrix(i) local s=self local v=self.drawn and self.drawn[i+1] or self.bones[i+1] if not v then return nil end local m={at=Vector(v)} function m:GetTranslation() return Vector(self.at) end function m:SetTranslation(p) self.at=Vector(p) end return m end
  function e:SetBoneMatrix(i,m) self.drawn[i+1]=Vector(m.at) end function e:AddCallback(n,f) check(n=='BuildBonePositions',n) self.calls[7]=f return 7 end function e:RemoveCallback(n,id) self.calls[id]=nil end return e
 end
 local npc,body=one(0,{npc=true}),one(20) appears(body,{kind='body',from=npc})
 local last,most,steps=nil,0,0 for _=1,30 do body:SetupBones() local x=body.drawn[1].x if last then most=math.max(most,math.abs(x-last)) check(x>=last-1e-6,'on, never back') else check(math.abs(x)<.01,'where it was drawn: '..x) end last=x check(math.abs((body.drawn[3].x-body.drawn[1].x)-3)<1e-6 and body.drawn[1].z==40,'all of it alike') w.advance(1/60) steps=steps+1 end
 check(math.abs(last-20)<.01 and most<4,'no more than '..most..' in a picture') check(next(body.calls)==nil and next(G.list)==nil,'and nothing is left of it')
 -- The server stops the NPC as its body takes over, and it jumps on to where it is by now: the body begins where it was in the last picture.
 do local n,b=one(0,{npc=true}),one(20) n:SetupBones() for i in ipairs(n.bones) do n.bones[i].x=n.bones[i].x+8 end appears(b,{kind='body',from=n}) b:SetupBones() check(math.abs(b.drawn[1].x)<.01,'where it was in the last picture: '..b.drawn[1].x) w.advance(1)
  n,b=one(-60,{npc=true}),one(20) n:SetupBones() for i in ipairs(n.bones) do n.bones[i].x=n.bones[i].x+65 end appears(b,{kind='body',from=n}) b:SetupBones() check(math.abs(b.drawn[1].x-5)<.01,'a picture that is older than that counts for nothing: '..b.drawn[1].x) w.advance(1) end
 for why,o in pairs({['who stood']={one(20,{npc=true}),one(20.5)},['who was moved']={one(-400,{npc=true}),one(20)},['one he does not see']={one(0,{npc=true,dormant=true}),one(20)},["this computer's own ragdoll"]={one(0,{npc=true}),one(20,{index=-1})}}) do appears(o[2],{kind='corpse',from=o[1]}) check(next(o[2].calls)==nil,why..' is left alone') end
 appears(one(20),{kind='ragdoll'}) local dead,left=one(0,{npc=true}),one(12) appears(left,{kind='corpse',from=dead}) check(next(left.calls),"the server's ragdoll of a dead one as well") left.valid=false w.advance(1) check(next(G.list)==nil,'gone on the way') check(not w.errors,w.errors)
end

-- What an independent review found (24 December), each as it was: a flash grenade, two enemies, a camera on the floor, a grenade in its
-- hand, the duplicator, a body removed under his eyes, the ground's hold on her trunk, unconscious for good.
function scenarios.reviewed()
 local dt=1/66
 local kept={} for _,n in ipairs({'NPC_STATE_NONE','NPC_STATE_IDLE','NPC_STATE_ALERT','NPC_STATE_COMBAT','SCHED_MELEE_ATTACK1','SCHED_RANGE_ATTACK1','SCHED_CHASE_ENEMY','FL_NOTARGET','ACT_RELOAD','ACT_MELEE_ATTACK1','ACT_RANGE_ATTACK1','MASK_OPAQUE','list'}) do kept[n]=_G[n] or false end
 NPC_STATE_NONE,NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT=0,1,2,3 SCHED_CHASE_ENEMY,SCHED_MELEE_ATTACK1,SCHED_RANGE_ATTACK1=17,41,43 FL_NOTARGET=65536 ACT_RELOAD,ACT_MELEE_ATTACK1,ACT_RANGE_ATTACK1=67,64,16 MASK_OPAQUE=16513
 local copies=0 list={Get=function(n) copies=copies+1 return n=='NPCUsableWeapons' and {{class='weapon_smg1'},{class='weapon_of_an_add_on'}} or {} end}
 local function soldier(o)
  o=o or {} local w=game('server',true,{hostile=true}) w.set('mmdhl_active_ragdoll',1) local ply=w.player({pos=Vector(600,0,0)}) function ply:IsFlagSet() return false end function ply:InVehicle() return false end
  local npc=w.char({asset='asset',health=100,full=100},'npc_combine_s') npc.hates=ply npc.state=NPC_STATE_COMBAT npc.now=1 npc.orders={} npc.foe=ply npc.keys={}
  function npc:GetNPCState() return self.state end function npc:SetNPCState(s) self.state=s end function npc:GetEnemy() if self.foe then return self.foe end end function npc:SetEnemy(e) if e~=self.foe then self.turned=(self.turned or 0)+1 end self.foe=e end
  function npc:UpdateEnemyMemory() self.told=(self.told or 0)+1 end function npc:GetCurrentSchedule() return self.now end function npc:GetActivity() return self.act or 0 end function npc:Visible() return true end function npc:SetKeyValue(k,v) self.keys[k]=v end
  function npc:SetSchedule(s) self.now=s self.orders[#self.orders+1]=s end if not o.empty then npc.weapon=w.spawn('weapon_smg1',{owner=npc}) end
  return w,npc,ply,function(seconds,each) for _=1,seconds/.05 do w.advance(.05) if each then each() end w.tick() end end
 end
 -- Frozen by somebody else, its memory of him cleared: it stays so for as long as that lasts, and then goes on.
 local w,npc,ply,run=soldier() npc.velocity=Vector(100,0,0) run(1) npc.velocity=nil npc.orders={} npc.now=73 npc.foe=nil npc.told=0 run(5) check(#npc.orders==0 and npc.told==0 and npc.foe==nil,'a flash grenade holds it: '..#npc.orders..' orders') npc.now=1 run(1) check(npc.foe==ply and #npc.orders>=1,'and then it goes on')
 -- Between two enemies the game itself keeps the player (its own list says how much it hates him), and nobody turns it round and round.
 for _,o in ipairs({{at=300},{at=500},{at=150,struck=true}}) do
  w,npc,ply,run=soldier() local rebel=w.char({asset='other',health=40,full=40}) rebel.pos=Vector(0,o.at,0) npc.act=ACT_RANGE_ATTACK1 npc.relations={[rebel]={D_HT,0}} npc.turned=0
  local function chooses() local a,b=select(2,npc:Disposition(ply)),select(2,npc:Disposition(rebel)) npc.foe=a>b and ply or rebel end
  run(1,chooses) npc.turned=0 if o.struck then w.M.Will.Struck(w.M.Characters()[npc],rebel) end run(3,chooses)
  check(npc.turned==0 and npc.foe==(o.struck and rebel or ply),(o.struck and 'who hurts it from near is dealt with first' or 'it keeps the player')..': turned '..npc.turned) if o.struck then run(4,chooses) check(npc.foe==ply,'and then the player again') end
  w.set('mmdhl_active_ragdoll_hostile',0) run(.5) check(select(2,npc:Disposition(ply))==0 and npc.keys.tacticalvariant=='0','switched off it is the game\'s own again')
 end
 -- Between two players it does not turn to and fro; for one who is a good deal nearer it leaves the first.
 w,npc,ply,run=soldier() local two=w.player({pos=Vector(-640,0,0)}) function two:IsFlagSet() return false end function two:InVehicle() return false end local hates=npc.Disposition function npc:Disposition(t) if t==two then local r=self.relations and self.relations[t] return D_HT,r and r[2] or 0 end return hates(self,t) end
 npc.act=ACT_RANGE_ATTACK1 run(1) check(npc.foe==ply,'the nearer one') npc.turned=0 for n=1,10 do two.pos=Vector(n%2==0 and -640 or -560,0,0) run(.4) end check(npc.turned==0 and npc.foe==ply,'and it stays with him: '..npc.turned) two.pos=Vector(-300,0,0) run(1) check(npc.foe==two,'until the other one is much nearer')
 -- What a friend fires does nothing to it while it is after a player, and is as the game has it afterwards; who had that word before keeps it.
 CAP_FRIENDLY_DMG_IMMUNE=33554432 w,npc,ply,run=soldier() npc.caps=5 run(1) check(npc.caps==5+33554432,'its friends do not shoot it down') w.set('mmdhl_active_ragdoll_hostile',0) run(.5) check(npc.caps==5,'switched off: as it was') w.set('mmdhl_active_ragdoll_hostile',1)
 w,npc,ply,run=soldier() npc.caps=33554432 run(1) w.set('mmdhl_active_ragdoll_hostile',0) run(.5) check(npc.caps==33554432,'its own word it keeps') w.set('mmdhl_active_ragdoll_hostile',1) CAP_FRIENDLY_DMG_IMMUNE=nil
 -- One that turns its back on him and runs comes round again: fires when it sees him, reloads where it stands; not from a grenade, not when he is
 -- far off, not when it comes at him, and not again and again.
 SCHED_RELOAD=35
 for _,o in ipairs({{want=43},{want=17,blind=true},{want=35,empty=true},{danger=true},{far=true},{toward=true}}) do
  w,npc,ply,run=soldier() npc.now=150 local v=o.toward and 200 or -200 function npc:GetMoveVelocity() return Vector(v,0,0) end function npc:IsMoving() return true end if o.blind then function npc:Visible() return false end end
  if o.empty then npc.weapon.clip=0 end if o.danger then npc.lingers={[50]=true} end if o.far then ply.pos=Vector(1500,0,0) end run(1.2)
  check(npc.orders[1]==o.want,(o.danger and 'a grenade' or o.far and 'far off' or o.toward and 'comes at him' or o.empty and 'an empty gun' or o.blind and 'does not see him' or 'sees him')..': '..tostring(npc.orders[1])) if o.want==43 then check(#npc.orders==1,'once') run(3) check(#npc.orders==2,'and again when it goes on: '..#npc.orders) end
 end
 -- What it does standing it is let finish; but not for ever.
 w,npc,ply,run=soldier() npc.now=187 npc.does='ACT_COMBINE_THROW_GRENADE' run(1) npc.orders={} run(2) check(#npc.orders==0,'a grenade is thrown') run(3) check(#npc.orders>=1,'and what never ends is ended')
 -- A camera is no weapon; a gun of an add-on that is made for NPCs is.
 w,npc,ply,run=soldier({empty=true}) local cam,gun=w.spawn('weapon_of_a_camera',{pos=Vector(60,0,0)}),w.spawn('weapon_of_an_add_on',{pos=Vector(200,0,0)}) ents.FindInSphere=function() return {cam,gun} end copies=0 run(5) check(npc.target==gun,'it fetches what it can use') check(copies<=1,'the game\'s list is copied once: '..copies) ents.FindInSphere=function() return {} end
 -- The duplicator has made the place local to where the tool points before it asks.
 w=game('server',true) w.set('mmdhl_active_ragdoll',1) w.ground=0 local at=Vector(-3200,-1500,0) npc=w.char({asset='asset',health=60,full=60,pos=Vector(at)}) npc:TakeDamageInfo(w.damage(2)) w.tick() local rag,st for r,x in pairs(w.M.Driven()) do rag,st=r,x end
 rag.bodies[0].pos=Vector(at.x+8,at.y+4,5) npc.pos=Vector(at.x+8,at.y+4,-33) local data={Pos=Vector(2,-4,-41)} npc:OnEntityCopyTableFinish(data) check(data.Pos.x==2 and data.Pos.y==-4 and math.abs(data.Pos.z-(-41+33+w.M.STAND_OVER))<.01,'beside the tool, on the ground: '..data.Pos.z) w.set('mmdhl_active_ragdoll',0)
 -- One that lies: her body removed before his eyes she goes with it (a place in the ground is in nobody's surroundings); the ground's hold on her trunk
 -- is there each time she lies; and unconscious she comes to when nobody says any more how it goes with her.
 local function lies(foe)
  local w=game('server',true,{drive=true,hostile=foe}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local A=w.M w.getUp={3.3,0} mmdhl.life=nil local ply=w.player({pos=Vector(600,0,0)}) function ply:TestPVS(x) if not x.x then x=x:GetPos() end return x.z>0 end function ply:InVehicle() return false end function ply:EyeAngles() return Angle(0,0,0) end function ply:ViewPunch() end function ply:SetVelocity() end function ply:IsOnGround() return true end
  local npc=w.char({asset='asset',health=100,full=100},'npc_combine_s') if foe then npc.hates=ply end function npc:GetNPCState() return self.s or 1 end function npc:SetNPCState(x) self.s=x end function npc:GetEnemy() if self.foe then return self.foe end end function npc:SetEnemy(e) self.foe=e end function npc:UpdateEnemyMemory() end function npc:GetCurrentSchedule() return 1 end function npc:GetActivity() return 0 end function npc:Visible() return true end function npc:SetKeyValue() end npc.weapon=w.spawn('weapon_smg1',{owner=npc})
  local line=util.TraceLine util.TraceLine=function(t) if t.mask==MASK_OPAQUE then return {Fraction=1} end return line(t) end M.HoldsOn=function() return true end A.HoldsOn=M.HoldsOn w.set('mmdhl_active_ragdoll_aim',2)
  npc:TakeDamageInfo(w.damage(2)) w.tick() w.advance(dt) w.tick() local st,rag for r,x in pairs(A.Driven()) do st,rag=x,r end local pose={} A.Place(st.bind,st.bind.stand,4,2,0,10,pose) local s,c=math.sin(math.rad(-45)),math.cos(math.rad(-45)) local hx,hy,hz=pose[1],pose[2],pose[3]
  for i=0,17 do local k=i*6 local x,y,z=A.QRot(0,s,0,c,pose[k+1]-hx,pose[k+2]-hy,pose[k+3]-hz) local ax,ay,az,aw=A.AngleQuat(pose[k+4],pose[k+5],pose[k+6]) pose[k+1],pose[k+2],pose[k+3]=hx+x,hy+y,5+z pose[k+4],pose[k+5],pose[k+6]=A.QuatAngles(A.QMul(0,s,0,c,ax,ay,az,aw)) end
  w.poseAt=pose for i=0,17 do local k,q=i*6,rag.bodies[i] q.pos=Vector(pose[k+1],pose[k+2],pose[k+3]) q.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) q.vel=Vector() end
  local function run(seconds,stop) for _=1,seconds/dt do if st.id and st.phase~='rise' then w.states[st.id]={[M.S.fallen]=1} end w.advance(dt) w.tick() for i=0,17 do if rag.bodies then rag.bodies[i].vel=Vector() end end if stop and stop() then return true end end end
  check(run(8,function() return st.phase=='floor' end),'on the floor') return w,A,ply,npc,st,rag,run
 end
 local A do local w,A,ply,npc,st,rag,run=lies() run(.5) check(npc.pos.z<0,'she waits in the ground') rag:Remove() check(not npc.valid,'she goes with the body he saw') w.set('mmdhl_active_ragdoll',0) end
 do local w,A,ply,npc,st,rag,run=lies(true) local first=rag.bodies[0].damping[2] local far=ply:WorldSpaceCenter()-rag.bodies[11].pos far:Normalize() rag.bodies[10].pos=rag.bodies[11].pos-far*8 rag.bodies[11].ang=far:Angle() run(1.2) check(w.bullets and rag.bodies[0].damping[2]<first,'she turns to fire') function ply:Alive() return false end st.floorFor=60 check(run(1,function() return st.phase=='floor' and rag.bodies[0].damping[2]==first end),'and then the ground has her trunk again: '..rag.bodies[0].damping[2]..' of '..first) w.set('mmdhl_active_ragdoll',0) end
 do local w,A,ply,npc,st,rag,run=lies() local stage='struggle' mmdhl.life={Drowning=function() return stage end} A.Drown.Hear(rag,'struggle',1) run(.2) stage='out' A.Drown.Hear(rag,'gulp',1) run(20) check(st.fainted and st.phase=='down','unconscious as long as the layer says so') mmdhl.life=nil check(run(12,function() return not st.fainted end),'nobody says so any more: she comes to') mmdhl.life={Drowning=function() end} _G.game.GetWorld=function() return NULL end A.Drown.Hear(rag,'gone',0) run(20) check(st.fainted or npc.dead,'who is gone does not') mmdhl.life=nil w.set('mmdhl_active_ragdoll',0) end
 -- Whoever waits for its body does nothing of its own: a thaw left over from before does not end its freeze.
 do local w=game('server',true) w.set('mmdhl_active_ragdoll',1) local npc=w.char({asset='asset',health=100,full=100}) npc.lingers={[68]=true} npc:TakeDamageInfo(w.damage(2)) w.tick() check(w.M.Waiting(npc) and npc.lingers[67] and not npc.lingers[68],'it is frozen, and stays so') w.set('mmdhl_active_ragdoll',0) end
 -- A gun in the hand is told to the engine whatever gun it is (else it holds the palm out, and the gun stands on end); it fires only what is on him.
 for _,o in ipairs({{gun='weapon_ar2',fires=true,armed=true},{gun='weapon_shotgun',fires=true,armed=true,pellets=7},{gun='weapon_of_an_add_on',armed=true},{gun='weapon_crowbar'},{gun='weapon_ar2',bent=true,armed=true}}) do
  local w,npc,ply,run=soldier({empty=true}) npc.weapon=w.spawn(o.gun,{owner=npc}) w.set('mmdhl_active_ragdoll_aim',2) w.gunReady=true w.bullets=nil npc:TakeDamageInfo(w.damage(3)) local st,rag for r,x in pairs(w.M.Driven()) do st,rag=x,r end check(st and st.gun,'it has its gun: '..o.gun)
  st.threat,st.threatAt=ply,w.now st.phase='react' st.gun.kept=true local h=rag.bodies[11].pos local to=ply:WorldSpaceCenter()-h to:Normalize() rag.bodies[10].pos=h-to*8 rag.bodies[11].ang=o.bent and Angle(-90,0,0) or to:Angle()
  local told local own=w.N.Attacker w.N.Attacker=function(id,places,gun) if places then told=gun end return own(id,places,gun) end w.N.GunReady=function() return true end st.aimOff=nil w.M.Guns.Aim(st,w.now)
  check(told==(o.armed==true),o.gun..': a gun for the engine: '..tostring(told)) check((w.bullets~=nil)==(o.fires==true),o.gun..(o.bent and ', bent up' or '')..': fires '..tostring(w.bullets and #w.bullets)) if o.pellets then check(w.bullets[1].Num==o.pellets,'its pellets') end w.set('mmdhl_active_ragdoll',0)
 end
 -- A library ragdoll that was brought to life and dies of its own health: the life layer hears of it, once, as it does of an NPC's death.
 do local w=game('server',true) w.set('mmdhl_active_ragdoll',1) local A,heard=w.M,0 mmdhl.life={Happen=function(_,what) if what=='death' then heard=heard+1 end end} local rag=w.ragdoll() check(A.Wake(rag,NULL)==true,'brought to life')
  rag:TakeDamageInfo(w.damage(30)) w.advance(.5) w.tick() check(heard==0,'hurt is not dead') for _=1,4 do rag:TakeDamageInfo(w.damage(60)) w.advance(.5) w.tick() end check(heard==1,'its death is told once: '..heard) mmdhl.life=nil w.set('mmdhl_active_ragdoll',0) end
 -- Beside a wall. On her back she does not try to get up along it, and she rolls over away from it; from her front it is no matter. Where a
 -- get-up was stopped she looks elsewhere, once.
 do local w,A,ply,npc,st,rag,run=lies() local N=A.Ground local h=rag.bodies[0].pos local joints=A.Moves.Joints(st.bind,st.rig) local F=joints.chest.F local up=rag.bodies[2]:LocalToWorldVector(Vector(F[1],F[2],F[3])).z>0
  check(N.Beside(st)==false and N.Beside(st,true)==false,'nothing beside her') local c=rag.bodies[2].pos local along=math.abs(c.x-h.x)>math.abs(c.y-h.y)
  if not along then w.wall={x=h.x+20} check((N.Beside(st)~=false)==up,'on her back it counts: '..tostring(N.Beside(st))) check(N.Beside(st,true)==1 or N.Beside(st,true)==-1,'and which way over is shut: '..tostring(N.Beside(st,true))) w.wall=nil end
  local x,y=N.Room(st) check(x and (x-h.x)^2+(y-h.y)^2<1,'room where she lies') st.stuckAt={h.x,h.y} x,y=N.Room(st) check(x and (x-h.x)^2+(y-h.y)^2>30^2,'stopped here: elsewhere') x,y=N.Room(st) check(x and (x-h.x)^2+(y-h.y)^2<1,'and here again, if that comes to nothing') w.set('mmdhl_active_ragdoll',0) end
 -- Along a wall she pushes herself off it, away from it, and gets up as soon as there is room; what does not help within its time is given up.
 for _,helps in ipairs({true,false}) do local w,A,ply,npc,st,rag,run=lies() local ground=A.Ground
  local side=0 local own=ground.Beside ground.Beside=function(_,any,reach) if side==0 then return false end if reach then check(reach>ground.BESIDE,'she wants more than just no wall') end return side end side=1
  local goal check(run(25,function() if st.goal and st.goal.aside then goal=st.goal return true end end),'she pushes herself off what is beside her') local at=w.now
  local bodies=rag.bodies local c,h=bodies[2].pos,bodies[0].pos local ax,ay=c.x-h.x,c.y-h.y local l=math.sqrt(ax*ax+ay*ay) local wx,wy=-ay/l,ax/l
  local gone=0 for i=0,17 do local b=bodies[i] local add=b.AddVelocity b.AddVelocity=function(o,v) if i<4 then gone=gone+(v.x*wx+v.y*wy) end return add(o,v) end end
  run(.6) check(gone>1,'away from it: '..gone) check(st.goal==goal and st.phase=='floor','and she is about it')
  if helps then side=0 check(run(.5,function() return st.goal==nil end),'there is room: it ends') check(run(3,function() return st.phase=='rise' end),'and she gets up')
  else check(run(4,function() return st.goal~=goal end) and w.now-at<ground.PUSH_TIME+.4,'not for ever') check(st.aside~=nil,'and not at once again') end
  ground.Beside=own check(not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0) end
 M.HoldsOn=nil for n,v in pairs(kept) do _G[n]=v or nil end
end

-- In the water (active_drown.lua, active_world.lua): one that swims is pushed by a blow and not set on its feet; and what she does
-- while the life layer says that she has no air.
function scenarios.under_water()
 local dt=1/66
 local function taken(o)
  o=o or {} local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1) w.ground=0 local A=w.M w.getUp={3.3,0}
  local ply=w.player({pos=Vector(200,0,0)}) local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(2)) w.tick() w.advance(dt) w.tick()
  local st,rag for r,x in pairs(A.Driven()) do st,rag=x,r end check(st and st.npc==npc,'taken')
  local function run(seconds,stop) for _=1,seconds/dt do if st.id and st.phase~='rise' and not o.stands then w.states[st.id]={[M.S.fallen]=1} end w.advance(dt) w.tick() for i=0,17 do rag.bodies[i].vel=Vector() end if stop and stop() then return true end end end
  local function hear(stage,x) w.hooks.MMDHLDrown['MMDHL.Active'](rag,stage,x) end
  return w,A,ply,npc,st,rag,run,hear
 end
 -- A blow and a blast at a swimmer: a push, none of the engine's answers for one that stands.
 local w,A,ply,npc,st,rag=taken({stands=true}) st.swim={surface=80,look=1e9} local melee,push,blast=w.called('Melee'),w.called('Push'),w.called('Explosion')
 rag:TakeDamageInfo(w.damage(9,M.DMG.CLUB,Vector(3000,0,0))) check(w.called('Melee')==melee and w.called('Push')==push+1,'a blow pushes it') local last=w.last('Push') check(last[6]>0 and last[6]<=A.SWIM_PUSH,'no harder than that: '..tostring(last[6]))
 rag:TakeDamageInfo(w.damage(20,M.DMG.BLAST,Vector(3000,0,0))) check(w.called('Explosion')==blast and w.called('Push')==push+2,'a blast too') st.swim=nil
 -- On its feet it is a blow as ever; but it lands on her, whatever place it names.
 local d=w.damage(9,M.DMG.CLUB,Vector(3000,0,0)) d.position=Vector(0,0,240) rag:TakeDamageInfo(d) last=w.last('Melee') local near=1e9 for i=0,17 do near=math.min(near,rag.bodies[i].pos:Distance(Vector(last[3],last[4],last[5]))) end check(near<=7.01,'on her: '..near..' units from a joint') w.set('mmdhl_active_ragdoll',0)
 -- She stands in the water, as one that treads it: flat on it she is pushed up at the chest and down at the hips by as much, which
 -- moves her nowhere; upright she is not.
 for _,flat in ipairs({true,false}) do
  local w,A,ply,npc,st,rag=taken({stands=true}) st.swim={surface=80,look=1e9} for i=0,17 do rag.bodies[i].pos=Vector(0,0,72) rag.bodies[i].vel=Vector() end rag.bodies[2].pos=flat and Vector(14,0,72) or Vector(0,0,86) rag.bodies[3].pos=rag.bodies[2].pos+Vector(flat and 9 or 0,0,flat and 0 or 9)
  local n=w.called('Push') A.World.Swim(st,w.now) check((w.called('Push')-n)==(flat and 2 or 0) or not flat,'two pushes: '..w.called('Push')-n) local down=w.called('Push')>n and w.last('Push') or {0,0,0,0,0,0,0,0}
  check(flat and down[8]<-1 or not flat and math.abs(down[8])<1,(flat and 'lifted' or 'left')..': '..tostring(down[8])) w.set('mmdhl_active_ragdoll',0)
 end
 -- No air: nobody lies about; the gulp, and nobody gets up; brought back she coughs and then gets up.
 local run,hear w,A,ply,npc,st,rag,run,hear=taken() mmdhl.life={Happen=function(_,what) w.life=w.life or {} w.life[what]=(w.life[what] or 0)+1 end,Drowning=function() return w.stage end}
 check(run(6,function() return st.phase=='floor' end),'it lies') hear('hold',0) check(A.Drown.Fights(st)>.5 and A.Drown.Fights(st)<A.Drown.Fights({drowns={stage='struggle',x=1}}),'it wants air, and more so in a wave')
 st.floorFor=60 check(run(3,function() return st.phase=='rise' end),'up as soon as it can') st.phase='floor' st.phaseAt=w.now st.floorFor=60 st.clip=nil
 -- (As the game's ragdoll it does not wait either.)
 w.poseAt=nil A.Rest(rag) st.rested=nil check(run(3,function() return st.phase=='down' end),'as the game\'s ragdoll: '..tostring(st.phase)) st.getup=60 check(run(2,function() return st.phase=='rise' end),'it gets up at once') st.phase='floor' st.phaseAt=w.now st.floorFor=60 st.clip=nil
 w.stage='out' hear('gulp',1) check(st.phase=='down' and st.fainted and A.Drown.Fights(st)==nil,'unconscious: '..tostring(st.phase)) check(not run(40,function() return st.phase~='down' end) and A.Waiting(npc),'nobody gets up')
 hear('back',0) check(st.phase=='floor' and not st.fainted and st.coughs,'brought back') run(2.5) check((w.life and w.life.cough or 0)>=2,'it coughs: '..tostring(w.life and w.life.cough)) check(run(14,function() return st.phase=='rise' end),'and gets up') hear(nil) check(st.drowns==nil,'over') w.set('mmdhl_active_ragdoll',0)
 -- Too long: it dies of it, by the hand that held it there.
 w,A,ply,npc,st,rag,run,hear=taken() _G.game.GetWorld=function() return NULL end st.drag={ply=ply} hear('gulp',1) hear('gone',0) check(npc.dead or npc.health<=0,'it is dead') check(w.dealt and w.dealt[#w.dealt].attacker==ply,'by the hand that held it') w.set('mmdhl_active_ragdoll',0)
 -- Held under she fights, tired or not, whatever the setting for a struggle says; unconscious she hangs.
 w,A,ply,npc,st,rag,run,hear=taken() w.set('mmdhl_active_ragdoll_struggle',0) st.held=true for _=1,120 do w.advance(dt) A.Muscles.Held(st,w.now,dt) end check(st.muscle.state~='bout','a calm one hangs') hear('struggle',.8) st.fatigue=1 for _=1,10 do w.advance(dt) A.Muscles.Held(st,w.now,dt) end
 check(st.muscle.state=='bout' and st.muscle.power>.8,'she fights for air') hear('gulp',1) for _=1,40 do w.advance(dt) A.Muscles.Held(st,w.now,dt) end check(st.muscle.state=='hang' and (st.muscle.limbs[1].k or 0)<.1 and (st.muscle.limbs[3].k or 0)<.1,'and then hangs') w.set('mmdhl_active_ragdoll',0) mmdhl.life=nil check(not w.errors,w.errors)
end

-- Held by a hand, the arm between it and the chest gets a little of the grip's inertia for as long: a collarbone with next to
-- none whirled in its joint. As it was, to the last digit, when the gun lets go; nothing of it by the trunk, the head or a leg.
function scenarios.grip_chain()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local D=A.Drive local rag=w.ragdoll() A.Wake(rag,NULL) local st=A.Driven()[rag]
 local own={} for i=0,17 do local p=rag.bodies[i] own[i]=Vector(.0003+i*1e-5,.004,.005) p.inertia=Vector(own[i]) end
 local function same(i) local v=rag.bodies[i]:GetInertia() return v.x==own[i].x and v.y==own[i].y and v.z==own[i].z end
 local weighed=0 local weigh=A.Muscles.Weigh A.Muscles.Weigh=function(...) weighed=weighed+1 return weigh(...) end
 for _,body in ipairs({7,11,6,10}) do
  local before=weighed D.Grip(st,body) check(weighed>before,'and its muscles know')
  local grip=rag.bodies[body]:GetInertia().x local first=body<8 and 4 or 8 local n=0
  for i=0,17 do
   if i==body then check(not same(i) and rag.bodies[i]:GetMass()>4,'the held one')
   elseif i>=first and i<body then local v=rag.bodies[i]:GetInertia() n=n+1 near(math.min(v.x,v.y,v.z),grip*D.CHAIN_SHARE,1e-9,'body '..i) check(v.x>=own[i].x and v.y>=own[i].y,'never less')
   else check(same(i),'body '..i..' is left alone') end
  end
  check(n==body-first,'the whole way to the chest: '..n)
  D.Ungrip(st) for i=0,17 do check(same(i),'as it was: '..i) end
 end
 for _,body in ipairs({0,2,3,14,17,13}) do D.Grip(st,body) for i=0,17 do check(i==body or same(i),'by '..body..' nothing else: '..i) end D.Ungrip(st) end
 -- Taken by another hand meanwhile, and one body gone.
 D.Grip(st,11) D.Grip(st,7) for i=8,11 do check(same(i),'the first arm is let go of') end
 rag.bodies[5].valid=false D.Ungrip(st) check(same(4) and same(6),'one that is gone is passed over') rag.bodies[5].valid=true rag.bodies[5].inertia=Vector(own[5])
 A.Muscles.Weigh=weigh w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- One that stood calm before it was hit stands calm again when it is itself again: alert, the game would turn it round at once.
-- Not one whom an enemy hit, that has an enemy, or that was alert before.
function scenarios.calm_again()
 local I,A2,C=NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT=1,2,3
 local function run(o)
  local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
  local A=w.M local ply=w.player({pos=Vector(200,0,0)})
  local npc=w.char({asset='asset',health=100,full=100}) npc.state=o.before or 1
  function npc:GetNPCState() return self.state end function npc:SetNPCState(s) self.state=s self.stateSet=(self.stateSet or 0)+1 end
  function npc:GetEnemy() if o.enemy then return ply end end
  if o.hates then npc.hates=ply end
  local thawed local set=npc.SetCondition function npc:SetCondition(k) if k==68 then thawed=self.state end return set(self,k) end
  local d=w.damage(5) if o.by~=false then d.attacker=ply end npc:TakeDamageInfo(d) w.tick() w.advance(.2) w.tick()
  check(npc.nodraw==true,'taken') npc.state=o.now or 2
  local own=w.N.Lead w.N.Lead=function() w.N.Lead=own return false,'refused' end w.advance(.02) w.tick() w.N.Lead=own
  check(w.home(npc) and npc.nodraw==false,'handed back') w.set('mmdhl_active_ragdoll',0)
  return npc.state,thawed
 end
 local state,thawed=run({}) check(state==1 and thawed==1,'calm again, before it may move: '..tostring(state)..' '..tostring(thawed))
 check(run({by=false})==1,'hit by nobody')
 check(run({hates=true})==2,'hit by an enemy: alert')
 check(run({enemy=true})==2,'it has an enemy')
 check(run({before=2})==2,'alert before: alert')
 check(run({now=3})==3,'in a fight')
 NPC_STATE_IDLE,NPC_STATE_ALERT,NPC_STATE_COMBAT=I,A2,C
end

-- Killed while the beam has it, a character hangs from it by the same point while its strength goes; then the body is the
-- game's own and so is the gun's hold on it. The beam's end is followed meanwhile.
function scenarios.dies_in_the_beam()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local dt=engine.TickInterval() local function tick() w.advance(dt) w.tick() end
 local ply=w.player({pos=Vector(200,0,0),weapon=w.entity('weapon_physgun')})
 local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(5)) tick() w.advance(.2) tick()
 local rag,st for r,x in pairs(A.Driven()) do rag,st=r,x end
 ply.trace={Entity=rag,HitPos=st.bodies[2]:GetPos(),PhysicsBone=2} ply.keys[IN_ATTACK]=true
 w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag) tick() check(st.drag and st.drag.ply==ply,'held')
 A.Drive.Held(st,true) st.drag.stand=nil st.drag.body=2 A.Drive.Support(st,true) tick()
 local died=0 local own=A.Muscles.Die A.Muscles.Die=function(...) died=died+1 return own(...) end
 local held=0 local hold=A.Drive.Hold A.Drive.Hold=function(...) held=held+1 return hold(...) end
 rag:TakeDamageInfo(w.damage(500)) check(npc.dead and st.phase=='limp','killed') check(st.drag and st.drag.body==2,'the beam still has it')
 local began=w.now tick() local to=Vector(st.drag.to.x,st.drag.to.y,st.drag.to.z)
 check(died>0 and held>0,'it dies by its own muscles, in the beam')
 local aim=ply.GetAimVector ply.GetAimVector=function() return Vector(-1,0,.5) end tick() check(st.drag.to:Distance(to)>1,'whose end is followed') ply.GetAimVector=aim
 check(w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)==false,'the game\'s own gun leaves it alone')
 while A.Driven()[rag] and w.now-began<3 do tick() end
 check(w.now-began>.9 and w.now-began<1.4,'until its strength is gone: '..w.now-began)
 check(st.drag==nil and w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)==nil and rag.bodies[0].gravity==true,'then it is the game\'s, and its gun\'s')
 A.Muscles.Die=own A.Drive.Hold=hold ply.keys[IN_ATTACK]=nil w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- A gun is on its mark: the arm of a driven body comes to rest beside where the engine points it, and what it misses by for
-- long is taken off the places the engine is told; within the allowed cone, and of an arm that is only on its way up,
-- nothing is.
function scenarios.aim_mended()
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local G=w.M.Guns local target={WorldSpaceCenter=function() return Vector(200,0,50) end}
 local hand=Vector(0,0,50) local dir=Vector(1,0,0)
 local bodies={[10]={GetPos=function() return hand-dir*10 end},[11]={GetPos=function() return Vector(hand.x,hand.y,hand.z) end}}
 local rag={GetPhysicsObjectNum=function(_,i) return bodies[i] end}
 local valid=IsValid IsValid=function(e) return e~=nil and e~=NULL end
 -- The engine points it at the place told; it rests `over` degrees above that (and a tenth of a second behind).
 local function run(over,seconds,dt)
  local st={} local off,far
  dir=Vector(math.cos(math.rad(over)),0,math.sin(math.rad(over)))
  for _=1,seconds/dt do
   off,far=G.Mend(st,rag,target,dt)
   local told=Vector(1+off[1],off[2],off[3]) told:Normalize()
   local a=math.rad(over)+math.atan2(told.z,told.x) local z=math.atan2(dir.z,dir.x) z=z+(a-z)*math.min(dt/.1,1)
   dir=Vector(math.cos(z),0,math.sin(z))
  end
  return math.deg(math.atan2(dir.z,dir.x)),math.sqrt(off[1]^2+off[2]^2+off[3]^2),far
 end
 for _,dt in ipairs({1/66,1/120}) do
  local left,off,far=run(17,3,dt) check(left<9 and left>4,'17 degrees over it: '..left) near(far,200,1e-6)
  left=run(-20,3,dt) check(left>-9,'20 under it: '..left)
  left,off=run(7,3,dt) near(left,7,1e-6,'7 degrees are left alone') check(off==0,'nothing told')
 end
 local left,off=run(60,2,1/66) check(off==0,'an arm on its way up is not waited for: '..off)
 local most=0 for over=9,36 do local _,o=run(over,8,1/66) most=math.max(most,o) end check(most<=G.AIM_MOST+1e-9 and most>.2,'and never by more than: '..most)
 check(G.Mend({},{GetPhysicsObjectNum=function() end},target,1/66)==nil,'without an arm nothing')
 IsValid=valid w.set('mmdhl_active_ragdoll',0) check(not w.errors,w.errors)
end

-- Other add-ons' mistakes are theirs: one in a hook of theirs on anything told or asked here is printed once, the character
-- is taken, reacts and is handed back all the same. And when the way out itself fails, the body is struck off, its
-- character is there again, and the others have their turn.
function scenarios.strangers()
 local wrong=ErrorNoHalt
 local w=game('server',true,{drive=true}) w.set('mmdhl_active_ragdoll',1)
 local A=w.M local lines={} ErrorNoHalt=function(s) lines[#lines+1]=s end
 local events={'MMDHLActiveCanTake','MMDHLActiveTaken','MMDHLActiveReturned','MMDHLActiveFeeling','ScaleNPCDamage','MMDHLActiveWeaponDropped','MMDHLActiveWoken','CreateEntityRagdoll'}
 for _,e in ipairs(events) do hook.Add(e,'theirs',function() error('theirs on '..e) end) end
 local function only() local st,n=nil,0 for _,x in pairs(A.Driven()) do st=x n=n+1 end return st,n end
 local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(5)) w.tick() w.advance(.2) w.tick()
 local st=only() check(st and st.npc==npc and npc.nodraw==true,'taken all the same')
 npc:TakeDamageInfo(w.damage(5)) w.advance(.02) w.tick()
 -- Handed back through a refused call: at once, and once.
 local own=w.N.Lead w.N.Lead=function() w.N.Lead=own return false,'refused' end w.advance(.02) w.tick() w.N.Lead=own
 check(w.home(npc) and only()==nil and npc.nodraw==false and npc.solid==true and npc.move==MOVETYPE_STEP and npc.nw.MMDHLActiveTaken==false,'handed back all the same')
 for _=1,5 do w.advance(.02) w.tick() end
 local rag=w.ragdoll({pos=Vector(300,0,0)}) check(A.Wake(rag,NULL),'woken all the same')
 local seen={} for _,l in ipairs(lines) do for _,e in ipairs(events) do if l:find('theirs on '..e,1,true) then seen[e]=(seen[e] or 0)+1 end end end
 for _,e in ipairs({'MMDHLActiveCanTake','MMDHLActiveTaken','MMDHLActiveReturned','MMDHLActiveWoken'}) do check(seen[e]==1,e..' printed once: '..tostring(seen[e])) end
 for _,e in ipairs(events) do hook.Remove(e,'theirs') check((seen[e] or 0)<=1,e) end
 -- The way out fails, at its very start (its character's own pose cannot be read) or at its end (what is kept of it cannot be
 -- let go of): struck off in that tick, seen and solid again, its body gone, and the other has its turn.
 local other=only()
 for k,how in ipairs({'start','end'}) do
  local two=w.char({asset='asset',health=100,full=100,pos=Vector(-300*k,0,0)}) two:TakeDamageInfo(w.damage(5)) w.tick() w.advance(.2) w.tick()
  local bad for _,x in pairs(A.Driven()) do if x.npc==two then bad=x end end check(bad and two.nodraw==true,'the second is taken')
  local bones,kept=two.GetBoneMatrix,A.Acts.Forget
  if how=='start' then two.GetBoneMatrix=function() error('no way out') end else A.Acts.Forget=function(st) if st==bad then error('no way out') end return kept(st) end end
  own=w.N.Lead w.N.Lead=function(id,...) if id==bad.id then return false,'refused' end return own(id,...) end
  -- (One that stood goes over to its animation without the engine, and fails there at the end.)
  bad.upright=1 w.calls={} lines={} w.advance(.02) w.tick() if how=='end' then check(bad.phase=='cross','on its way: '..tostring(bad.phase)) w.home(two) end
  check(A.Driven()[bad.ent]==nil and two.nodraw==false and two.solid==true and two.move==MOVETYPE_STEP and two.nw.MMDHLActiveTaken==false and not bad.ent.valid,how..': struck off, and its character is there')
  for _=1,4 do w.advance(.02) w.tick() end w.N.Lead=own two.GetBoneMatrix=bones A.Acts.Forget=kept
  local n=0 for _,l in ipairs(lines) do if l:find('no way out',1,true) then n=n+1 end end check(n>=1 and n<=3,how..': and does not fail again every tick: '..n)
  check(A.Driven()[rag]==other and w.last('Lead')~=nil,'the other had its turn') two:Remove() w.tick()
 end
 ErrorNoHalt=wrong w.set('mmdhl_active_ragdoll',0)
end

-- Nobody hangs from nothing: whatever held a character until it was exhausted, once it is gone its own muscles let go of it
-- in that very tick, its weight is back and the engine has it again. On its feet all the while it was never carried.
function scenarios.loosed()
 local printed=print
 local function standing(body)
  local w=game('server',true,{drive=true}) w.ground=0 w.set('mmdhl_active_ragdoll',1)
  local A=w.M local rag=w.ragdoll() A.Wake(rag,NULL) local st,pose=A.Driven()[rag],{}
  A.Place(st.bind,st.bind.stand,60,10,0,0,pose) A.SeatRise(st.bind,st.rig,pose,function() return 0 end,1)
  for i=0,17 do local k,ph=i*6,st.bodies[i] ph.pos=Vector(pose[k+1],pose[k+2],pose[k+3]) ph.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) ph.vel=Vector() end
  w.set('mmdhl_active_ragdoll_fatigue_delay',0) w.set('mmdhl_active_ragdoll_fatigue_time',.5)
  -- (The tick's own watch over this would hide a way out that forgets it: here it is only counted.)
  local said={} w.watch=said w.set('mmdhl_active_ragdoll_debug',1) print=function(...) said[#said+1]=table.concat({...},' ') end
  return w,A,rag,st
 end
 local function free(w,st,how)
  check(st.muscle==nil or st.muscle.kind~='held',how..': its own muscles are off')
  -- (Its weight is the engine's while that steps it, and the game's else: with neither it floats.)
  check(st.id and w.paused[st.id]~=true or st.bodies[0].gravity==true,how..': something gives it weight')
  for _,what in ipairs(w.watch) do check(not what:find('nothing holds it'),how..': it ended itself') end
  check(not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 end
 do -- Made fast by a tool.
  local w,A,rag,st=standing() rag.bodies[2]:EnableMotion(false) w.tick() w.advance(1) w.tick()
  check(st.held and st.fatigue==1 and st.muscle and st.muscle.kind=='held' and not st.carried,'exhausted on its feet: held, and not carried')
  rag.bodies[2]:EnableMotion(true) w.advance(.02) w.tick() free(w,st,'a tool')
 end
 do -- Its hold tires it no more: the setting was changed meanwhile.
  local w,A,rag,st=standing() rag.bodies[2]:EnableMotion(false) w.tick() w.advance(1) w.tick() check(st.muscle.kind=='held','exhausted')
  local balances=w.called('Balance') w.set('mmdhl_active_ragdoll_fatigue_time',0) w.tick()
  check((st.fatigue or 0)<1 and w.called('Balance')>balances and st.muscle==nil,'fresh again it balances, and not with its muscles still holding it')
  check(w.paused[st.id]~=true and not w.errors,w.errors) w.set('mmdhl_active_ragdoll',0)
 end
 do -- Put down by its menu while it hangs, tied there.
  local w,A,rag,st=standing()
  local gun=w.entity('weapon_physgun') local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
  ply.trace={Entity=rag,PhysicsBone=2,HitPos=rag.bodies[2]:GetPos()} w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag)
  w.tick() ply.keys[IN_ATTACK2]=true w.tick() ply.keys[IN_ATTACK]=nil ply.keys[IN_ATTACK2]=nil w.advance(1) w.tick()
  check(st.held and st.muscle and st.muscle.kind=='held','tied, and exhausted')
  local balances,falls=w.called('Balance'),w.called('CatchFall')
  check(A.Rest(rag) and st.muscle==nil and not st.carried and not st.held,'put down: it hangs from nothing')
  check(w.called('Balance')==balances and w.called('CatchFall')==falls,'and it is not told to stand') w.advance(.02) w.tick() free(w,st,'put down')
 end
 do -- Thrown with the drive off: the engine is shown how it flies before it has it again. (With its own muscles still on it was
  -- not shown, and dropped straight down.)
  local w,A,rag,st=standing() w.set('mmdhl_active_ragdoll_drive',0)
  local gun=w.entity('weapon_physgun') local ply=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
  ply.trace={Entity=rag,PhysicsBone=2,HitPos=rag.bodies[2]:GetPos()} w.hooks.PhysgunPickup['MMDHL.Active'](ply,rag) w.tick()
  w.advance(1) w.tick() if st.drag then st.drag.stand=nil end
  if not st.muscle then A.Muscles.Begin(st,'held',w.now) st.carried=true end st.placedGrip=true
  local seen,on=w.called('Observe'),'?' local observe=w.N.Observe w.N.Observe=function(...) on=st.muscle return observe(...) end
  for i=0,17 do rag.bodies[i].vel=Vector(200,0,90) end ply.keys[IN_ATTACK]=nil w.advance(.02) w.tick() w.N.Observe=observe
  check(w.called('Observe')>seen and on==nil and st.muscle==nil,'shown how it flies, its muscles off') free(w,st,'thrown with the drive off')
 end
 do -- Killed in a hold: it goes from the one into its dying, never through a balance.
  -- (A living NPC's: that it is dead is the NPC's word, a moment after its body heard of it.)
  local w=game('server',true,{drive=true}) w.ground=0 w.set('mmdhl_active_ragdoll',1)
  local A=w.M local npc=w.char({asset='asset',health=100,full=100}) npc:TakeDamageInfo(w.damage(5))
  local rag,st for e,x in pairs(A.Driven()) do rag,st=e,x end check(st and st.npc==npc,'its body')
  w.set('mmdhl_active_ragdoll_fatigue_delay',0) w.set('mmdhl_active_ragdoll_fatigue_time',.5)
  rag.bodies[2]:EnableMotion(false) w.tick() w.advance(1) w.tick() check(st.muscle and st.muscle.kind=='held','exhausted')
  local balances,falls,o=w.called('Balance'),w.called('CatchFall'),st.muscle
  rag:TakeDamageInfo(w.damage(5000)) check(st.phase=='limp' and st.muscle==o,'its dying has it from there')
  w.advance(.02) w.tick() check(st.muscle==o and o.kind=='die','by its own muscles still')
  check(w.called('Balance')==balances and w.called('CatchFall')==falls and w.called('Renew')==0,'no balance for the dying, no fresh agent') w.set('mmdhl_active_ragdoll',0)
 end
 print=printed
end

function scenarios.exclusive_eeer()
 local w=game('server',true,{drive=true})
 local calls={} local function write(e) calls[e]=(calls[e] or 0)+1;return true end
 RPE_ConfirmRagdollOrigin=function() end
 RPE_RegisterSpawnedRagdollSupport=write
 RPE_CanAffectRagdollWithoutBudget=write
 RPE_ClearRagdollRuntimeSupport=function(e) e.RPE_SpawnSupportRegistered=nil;e.cleared=(e.cleared or 0)+1 end
 RPE_RANDOM_TWITCH={apply_pulse=write}
 RPE_LIVING_BODY={can_affect=write,states={}}
 RPE_LIVING_FACE={acquire=write,leases={}}
 RPE_SetExpressionFlex=write
 hook.Add('EntityTakeDamage','GSL_Ragdoll_DEATH_EXPRESS',write)
 w.set('mmdhl_active_ragdoll',1)
 local a=w.ragdoll();local plain=w.ragdoll()
 a.RPE_SpawnSupportRegistered=true
 check(w.M.Wake(a,NULL) and a.cleared==1 and not a.RPE_SpawnSupportRegistered,'existing support withdrawn on Bring to life')
 local damage=w.hooks.EntityTakeDamage.GSL_Ragdoll_DEATH_EXPRESS
 check(damage(a)==nil and RPE_RANDOM_TWITCH.apply_pulse(a)==false and not RPE_CanAffectRagdollWithoutBudget(a),'no motion or damage interception')
 RPE_SetExpressionFlex(a,0,.8);check(calls[a]==nil,'exclusive face suppresses EEER writes')
 check(damage(plain) and RPE_RANDOM_TWITCH.apply_pulse(plain) and RPE_SetExpressionFlex(plain,0,.3),'other ragdolls retain EEER')
 w.M.EEER.Wrap();check(a.cleared==1,'ordinary ticks do not wipe a character again')
 local npc=w.char({asset='asset',health=100,full=100})
 check(not RPE_LIVING_BODY.can_affect(npc) and not RPE_LIVING_FACE.acquire(npc),'living character owns both')
 w.set('mmdhl_active_ragdoll_face_eeer',1);w.M.EEER.Wrap()
 check(RPE_LIVING_FACE.acquire(npc) and RPE_SetExpressionFlex(npc,0,.5) and not RPE_LIVING_BODY.can_affect(npc),'only facial animation opts in')
 w.set('mmdhl_active_ragdoll_npcs',0);w.M.EEER.Wrap();check(RPE_LIVING_BODY.can_affect(npc),'turning NPC management off relinquishes it')
 w.M.Release(a,'finished');check(RPE_CanAffectRagdollWithoutBudget(a),'releasing a Source ragdoll restores eligibility')
 w.set('mmdhl_active_ragdoll',0);check(RPE_RANDOM_TWITCH.apply_pulse==write and RPE_SetExpressionFlex==write and w.hooks.EntityTakeDamage.GSL_Ragdoll_DEATH_EXPRESS==write,'third-party entry points restored')
end

function scenarios.leg_contact_momentum()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll_leg_self_collision',1);w.set('mmdhl_active_ragdoll',1)
 local A=w.M;local rag=w.ragdoll();check(A.Wake(rag,NULL),'wake')
 local st=A.Driven()[rag];local D=A.Drive
 local mask=w.last('Host')[4]
 for part=1,6 do check(bit.band(mask,2^part)~=0,'delegate leg part '..part) end
 rag.bodies[17].pos=Vector(rag.bodies[14].pos)
 -- A common incoming velocity is real motion; the sudden outward command is internal to the drive.
 for i=0,17 do rag.bodies[i].vel=Vector(130,0,-18) end
 local lead=w.N.Lead
 w.N.Lead=function(id,out,...)
  local ok=lead(id,out,...);out[17*7+1]=1900;out[17*7+4]=2500;return ok
 end
 D.After(st,.015)
 check(not st.supported and rag.bodies[17].vel.x==130 and w.called('AcceptLead')>0,'a standing contact suppresses the false foot kick and retains the torso motor')
 D.Before(st,w.now);check(w.called('Sync')>0,'contact feedback continues from the applied command')
 -- Exercise a real solver ejection while the pair is in contact. An equal
 -- translation of the two feet survives the equal-and-opposite correction.
 local l,r=rag.bodies[14],rag.bodies[17]
 l.pos=Vector(40,-1,18);r.pos=Vector(40,1,18);l.vel=Vector(130,0,0);r.vel=Vector(130,0,0)
 D.Before(st,w.now);l.vel=Vector(130,-900,0);r.vel=Vector(130,900*l:GetMass()/r:GetMass(),0)
 D.Before(st,w.now)
 near(l.vel.y*l:GetMass()+r.vel.y*r:GetMass(),0,.001);near(l.vel.x,130);near(r.vel.x,130);check((r.vel-l.vel).y<100,'opposing separation is damped without erasing common momentum')
 local l0,r0=l.vel,r.vel
 l.vel=l0+Vector(500,0,0);D.Before(st,w.now);near(l.vel.x,630);near(r.vel.x,r0.x,1e-6,'a unilateral shove is kept')
 A.Release(rag,'finished')
 w.rig.physicsOverrides={collisions={mode='custom',pairs={{6,11}}}}
 local edit=w.ragdoll();check(A.Wake(edit,NULL),'custom profile')
 check(w.last('Host')[4]==2^21-1,'the authored Source pair table owns custom contacts')
 local edited=A.Driven()[edit];edit.bodies[17].pos=Vector(edit.bodies[14].pos);D.Before(edited,w.now)
 check(not edited.footContact,'feet excluded by the author are free to cross')
 for i=0,17 do check(not edit.bodies[i]:HasGameFlag(D.NO_SELF),'edited Source configuration active') end
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.spawn_arm_clearance()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll_leg_self_collision',1);local A=w.M;local rag=w.ragdoll();local bodies=rag.bodies
 local hull={centre=Vector(),mins=Vector(-1,-1,-1),maxs=Vector(1,1,1),points={},faces={{0,1,3},{0,3,2},{4,6,7},{4,7,5},{0,4,5},{0,5,1},{2,3,7},{2,7,6},{0,2,6},{0,6,4},{1,5,7},{1,7,3}}}
 for i=0,7 do hull.points[i+1]=Vector(bit.band(i,1)*2-1,bit.band(i,2)-1,bit.band(i,4)*.5-1) end
 local shapes={}
 for i=0,17 do shapes[i]=hull;bodies[i].pos=Vector(200+i*12,0,0);bodies[i].vel=Vector(10,3,5) end
 A.Bodies.Shapes=function() return shapes end
 bodies[5].pos=Vector(0,6,20);bodies[6].pos=Vector(0,6,12);bodies[7].pos=Vector(0,6,5)
 bodies[9].pos=Vector(0,-6,20);bodies[10].pos=Vector(0,-6,12);bodies[11].pos=Vector(0,-6,5)
 bodies[12].pos=Vector(0,6.4,5)
 local length=bodies[5].pos:Distance(bodies[7].pos)
 A.Drive.FitSpawnArms(rag,{physicsOverrides={collisions={mode='custom',pairs={{6,10}}}}})
 near(bodies[7].pos.y,6,1e-6,'a disabled hand-thigh pair may overlap')
 A.Drive.FitSpawnArms(rag,{})
 check(bodies[7].pos.y>bodies[12].pos.y+2,'a newly enabled hand clears the thigh before simulation')
 near(bodies[5].pos:Distance(bodies[7].pos),length);near(bodies[7].vel.x,10);near(bodies[11].pos.y,-6)
end

function scenarios.stock_pistol_momentum()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll',1)
 local A=w.M;local npc=w.char({asset='asset',health=100,full=100})
 local force=Vector(668,0,0);local first=w.damage(5,M.DMG.BULLET,force);first.position=npc:WorldSpaceCenter()
 npc:TakeDamageInfo(first)
 local rag=w.created[1];local st=A.Driven()[rag];check(st and st.host and npc:Health()==95,'first round creates the physical carrier and subtracts health')
 local function momentum() local x=0;for i=0,17 do local b=st.bodies[i];x=x+b:GetVelocity().x*b:GetMass() end return x end
 near(momentum(),0,.01,'the new carrier receives no duplicate Source recoil')
 near(w.lastOf('Shot',st.id)[10],668*.0254,.0001,'the native shot receives the original physical impulse')
 for _,call in ipairs(w.calls) do
  if call[1]=='Override' and call[2]==st.id then
   check(call[4]~='addShockSpin' and call[4]~='applyAsForce','keep the native reaction settings')
  end
 end
 local struck=st.bodies[7];struck:SetMass(.5)
 for i=0,17 do st.bodies[i].vel=Vector(17,0,-9) end
 local was=momentum();local before=struck:GetVelocity().x
 local real=w.damage(5,M.DMG.BULLET,Vector(668,0,0))
 A.Drive.BulletImpulse(st,7,Vector(1,0,0),668*.0254,real)
 near(real:GetDamageForce().x,32.5,.001,'the game applies a bounded local impulse to the half-kilogram hand')
 near(momentum()-was+real:GetDamageForce().x,668,.01,'manual and stock portions conserve the incoming shot')
 struck:AddVelocity(real:GetDamageForce()/struck:GetMass());near(momentum()-was,668,.01)
 check(struck:GetVelocity().x-before<75 and struck:GetVelocity().z==-9,'the light limb keeps its previous motion')
 local silent=w.damage(5,bit.bor(M.DMG.BULLET,M.DMG.PREVENT_PHYSICS_FORCE),Vector(668,0,0))
 was=momentum();A.Drive.BulletImpulse(st,7,Vector(1,0,0),668*.0254,silent);near(momentum(),was)
 local nextHit=w.damage(5,M.DMG.BULLET,Vector(668,0,0));nextHit.position=st.bodies[2]:GetPos()
 was=momentum();rag:TakeDamageInfo(nextHit)
 check(npc:Health()==90 and w.called('Shot')==2,'a physical carrier forwards damage and reacts once')
 near(momentum()-was,0,.01,'the living carrier does not receive a second push')
 near(nextHit:GetDamageForce():Length(),0,.01,'Source receives no duplicate recoil after the native hit')
 near(w.lastOf('Shot',st.id)[10],668*.0254,.0001,'the forwarded hit keeps the same native recoil')
 check(bit.band(nextHit:GetDamageType(),M.DMG.PREVENT_PHYSICS_FORCE)~=0,'the engine is told that recoil was handled')
 local noPush=w.damage(1,bit.bor(M.DMG.BULLET,M.DMG.PREVENT_PHYSICS_FORCE),Vector(668,0,0))
 rag:TakeDamageInfo(noPush)
 near(w.lastOf('Shot',st.id)[10],0,.0001,'force-suppressed damage respects the caller')
 -- A free-space motor step that adds a shared translation cannot outrun the
 -- hit's mass-weighted recoil. Existing motion and differences between limbs are kept.
 local lead=w.N.Lead
 w.N.Lead=function(id,out,...)
  local ok=lead(id,out,...);for i=0,17 do local k=i*7;out[k+1]=500+i;out[k+2]=0;out[k+3]=350 end;return ok
 end
 local limit=st.shotMotion;A.Drive.After(st,.015)
 local mass=0;for i=0,17 do mass=mass+st.bodies[i]:GetMass() end
 near(momentum()/mass,limit.flat,.01,'shot pose cannot propel the centre of mass')
 near(st.bodies[2].vel.z,limit.lift,.01);near(st.bodies[10].vel.x-st.bodies[5].vel.x,5,.01,'local articulation is preserved')
 check(w.called('AcceptLead')>0 and not st.observeOnce,'trimmed motor commands retain contact feedback on the next step')
 local crate=w.prop(30);A.Drive.Collide(st,{HitEntity=crate,HitObject=crate.phys,PhysObject=st.bodies[2],TheirOldVelocity=Vector(300,0,0),TheirNewVelocity=Vector(270,0,0),OurOldVelocity=Vector(),Speed=300,HitPos=st.bodies[2]:GetPos()})
 check(not st.shotMotion,'a moving prop can impart fresh momentum during recovery')
 w.N.Lead=lead
 local lethal=w.damage(150,M.DMG.BULLET,Vector(668,0,0));rag:TakeDamageInfo(lethal)
 check(st.kind=='corpse' and st.supported and st.phase=='limp','fatal hit returns the motion to Source immediately')
 local leads=w.called('Lead');A.Drive.After(st,.015);check(w.called('Lead')==leads,'a fatal hit cannot inject another native motor command')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.walking_under_the_beam()
 local w=game('server',true,{drive=true});w.ground=0;w.set('mmdhl_active_ragdoll',1)
 local A=w.M;local rag=w.ragdoll();check(A.Wake(rag,NULL),'wake')
 local st=A.Driven()[rag];st.phase='react';st.onFeet=true;st.upright=1
 local pose={};A.Place(st.bind,st.bind.stand,100,0,0,0,pose);A.SeatRise(st.bind,st.rig,pose,function() return 0 end,1)
 for i=0,17 do local k=i*6;local b=st.bodies[i];b.pos=Vector(pose[k+1],pose[k+2],pose[k+3]);b.ang=Angle(pose[k+4],pose[k+5],pose[k+6]) end
 local gun=w.entity('weapon_physgun');local player=w.player({pos=Vector(0,0,0),weapon=gun,aim=Vector(1,0,0),keys={[IN_ATTACK]=true}})
 local grip=st.bodies[7];player.trace={Entity=rag,HitPos=grip:GetPos(),PhysicsBone=7}
 w.hooks.PhysgunPickup['MMDHL.Active'](player,rag);check(st.drag and st.drag.stand,'a standing hand pickup starts with balance')
 w.states[st.id]={[M.S.balancing]=1}
 w.tick();check(st.drag.walking,'measured footing')
 local balances=w.called('Balance')
 for i=1,28 do
  w.advance(.33);w.states[st.id]=i%3==0 and {[M.S.fallen]=1} or {[M.S.balancing]=1};w.tick();check(st.id,w.errors or 'grounded grip retained its agent')
 end
 check(st.drag.stand and st.drag.walking and not st.supported and not st.carried,'one foot and transient balance reports keep the walking controller')
 check(st.gripFatigue==1 and (st.fatigue or 0)==0,'a long grounded grip tires the arm and keeps the legs fresh')
 check(w.called('Balance')>balances,'a planted body resumes gait after its push-recovery task aborts')
 local lead=w.N.Lead
 w.N.Lead=function(id,out,...) local ok=lead(id,out,...);out[7*7+3]=-110;return ok end
 local point=grip:LocalToWorld(st.drag.at)
 st.drag.z0=point.z;st.drag.to=point;grip.pos.z=grip.pos.z-12;A.Drive.After(st,.015)
 check(grip:GetVelocity().z>0 and grip:GetVelocity().z<=65,'a level upper-body hold catches a sagging pivot')
 grip.pos.z=grip.pos.z+12;w.N.Lead=lead
 for i=0,17 do st.bodies[i].pos.z=st.bodies[i].pos.z+60 end
 player.aim=Vector(0,0,1);w.states[st.id]={[M.S.fallen]=1}
 for _=1,6 do w.advance(.2);w.tick() end
 check(st.carried and st.supported and (st.fatigue or 0)==0,'lifting after a long walk starts a fresh load interval')
 for _=1,40 do w.advance(.22);w.tick() end
 check(st.fatigue==1 and st.neckActive,'fatigue eventually relaxes suspended limbs and preserves neck support')
 -- Release on the first supporting step. The other foot is still lifted,
 -- and the suspension clock has not yet recovered.
 for i=0,17 do local k=i*6;st.bodies[i].pos=Vector(pose[k+1],pose[k+2],pose[k+3]);st.bodies[i].vel=Vector() end
 st.bodies[17].pos.z=st.bodies[17].pos.z+12
 st.drag.stand=true;st.drag.free=true;st.drag.walking=true;st.drag.view=nil;st.drag.footAt=w.now;st.carried=nil
 player.keys[IN_ATTACK]=nil;w.tick()
 check(st.id and st.phase=='react' and not st.held,'a verified supporting foot keeps balance on a tired release: '..tostring(st.phase)..' '..tostring(st.id)..' '..tostring(w.errors))
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

function scenarios.idle_npc_footing()
 local w=game('server',true,{drive=true});w.set('mmdhl_active_ragdoll',1)
 local A=w.M
 local seat=A.Drive.SeatStandingFeet
 local count=0
 A.Drive.SeatStandingFeet=function(...) count=count+1;return seat(...) end
 local npc=w.char({asset='asset',health=40,full=40})
 check(A.TakeNPC(npc) and count==1,'a stationary NPC is checked for overlapping soles with internal contacts')
 A.Drive.SeatStandingFeet=seat
 A.HandBack(npc,'fixture complete')
 local e=w.ragdoll();local bones=e.bodies
 local shape={centre=Vector(),mins=Vector(-2,-1,-1),maxs=Vector(2,1,1),points={Vector(0,1,-1),Vector(0,-1,-1)}}
 A.Bodies.Shapes=function() return {[14]=shape,[17]=shape} end
 A.World.GroundUnder=function() return 0 end
 local bind={hips=38,support={{i=14,foot=true,points={{0,0,-1}}},{i=17,foot=true,points={{0,0,-1}}}}}
 local function pose(half,height)
  bones[0].pos=Vector(0,0,42+height);bones[3].pos=Vector(0,0,59+height)
  for _,side in ipairs({{12,1},{15,-1}}) do local i,s=side[1],side[2]
   bones[i].pos=Vector(0,4*s,42+height);bones[i+1].pos=Vector(0,2.5*s,22+height);bones[i+2].pos=Vector(0,half*s,4+height)
  end
 end
 pose(.8,0);local reach=bones[12].pos:Distance(bones[14].pos)
 A.Drive.SeatStandingFeet(e,{},bind)
 check(math.abs(bones[14].pos.y-bones[17].pos.y)>7,'a cramped support polygon opens to hip width')
 near(bones[12].pos:Distance(bones[14].pos),reach,.001,'leg length preserved')
 near(math.min(bones[14].pos.z,bones[17].pos.z)-1,.12,.06,'both feet seat on the actual floor')
 pose(5,0);A.Drive.SeatStandingFeet(e,{},bind);near(bones[0].pos.z,42);near(bones[14].pos.y,5)
 pose(.8,35);A.Drive.SeatStandingFeet(e,{},bind);near(bones[0].pos.z,77);near(bones[14].pos.y,.8)
 pose(.8,0);A.Drive.SeatStandingFeet(e,{physicsOverrides={collisions={mode='custom',pairs={{5,12}}}}},bind)
 near(bones[14].pos.y,.8,.001,'an intentionally noncolliding foot pair is left in the authored pose')
end

function scenarios.leg_contact_switch()
 for _,host in ipairs({true,false}) do
  local w=game('server',true,{drive=host});w.set('mmdhl_active_ragdoll',1)
  local A=w.M;local D=A.Drive
  local plain=w.ragdoll();local rag=w.ragdoll()
  rag.bodies[13]:AddGameFlag(D.NO_SELF)
  check(A.Wake(rag,NULL),'bring the character to life')
  local st=A.Driven()[rag];local id=st.id;local chest=st.bodies[2]
  local chestFlag=chest:HasGameFlag(D.NO_SELF);local held=st.bodies[7]:IsMotionEnabled()
  check(w.cvars.mmdhl_active_ragdoll_leg_self_collision=='2' and not st.legEnabled,'Delirium owns leg contact by default')
  for i=12,17 do check(st.bodies[i]:HasGameFlag(D.NO_SELF) and not plain.bodies[i]:HasGameFlag(D.NO_SELF),'only the managed legs change') end
  check(w.lastOf('LegContacts',id)[3] and (not host or w.lastOf('Host',id)[4]==0),'native leg pairs available to the balance task')
  w.set('mmdhl_active_ragdoll_leg_self_collision',0)
  check(not w.lastOf('LegContacts',id)[3] and not st.legEnabled,'fully off suppresses both solvers')
  local actual=D.LegsIntersect;local crossed=true
  D.LegsIntersect=function(s) check(s.ent==rag,'only the target');return crossed end
  w.set('mmdhl_active_ragdoll_leg_self_collision',1)
  check(st.legCheckAt and not st.legEnabled and st.id==id,'live enabling waits for existing penetration')
  crossed=false;w.advance(.1);w.tick();w.advance(.08);w.tick()
  check(st.legEnabled and st.id==id and not st.legCheckAt and w.lastOf('LegContacts',id)[3]==true,'enable on the same agent')
  check(st.bodies[7]:IsMotionEnabled()==held and chest:HasGameFlag(D.NO_SELF)==chestFlag,'other bones and pins retain ownership')
  for i=12,17 do check(st.bodies[i]:HasGameFlag(D.NO_SELF)==(not host and i==13),'authored contact restored') end
  w.set('mmdhl_active_ragdoll_leg_self_collision',2)
  check(st.id==id and not st.legEnabled and w.lastOf('LegContacts',id)[3] and (not host or w.lastOf('Host',id)[4]==0),'return directly to native contacts during the same grip')
  if host then
   local leg=st.bodies[14]
   local checked=leg.filterChecks
   st.bodies[13]:EnableCollisions(false)
   check(st.legRefilterAt~=nil,'rebuild an existing Source contact after the filter changes')
   w.advance(.08);D.Before(st,w.now)
   check(leg:IsCollisionEnabled() and leg.filterChecks>checked and not st.bodies[13]:IsCollisionEnabled(),'the refresh keeps external collision settings')
   st.bodies[13]:EnableCollisions(true)
   check(not st.legRefilterAt,'a live handoff rebuilds the colliders once')
  end
  w.set('mmdhl_active_ragdoll_leg_self_collision',0);crossed=true
  A.Release(rag,'return to Source');check(st.bodies[14]:HasGameFlag(D.NO_SELF),'released overlapping feet are not ejected')
  crossed=false;w.advance(.35);w.tick()
  for i=12,17 do check(st.bodies[i]:HasGameFlag(D.NO_SELF)==(i==13),'return exact pre-takeover flags') end
  D.LegsIntersect=actual;w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
 end
end

function scenarios.native_balance_steps()
 local w=game('server',true,{drive=true})
 w.ground=0;w.set('mmdhl_active_ragdoll',1)
 local A=w.M
 local rag=w.ragdoll();assert(A.Wake(rag,NULL))
 local st=A.Driven()[rag];local pose={}
 A.Place(st.bind,st.bind.stand,90,0,0,0,pose)
 st.sync=true;st.phase='react';st.onFeet=true
 local gun=w.entity('weapon_physgun');local pl=w.player({weapon=gun,keys={[IN_ATTACK]=true}})
 st.held=true;st.drag={body=2,grab=2,stand=true,free=true,walking=true,ply=pl,at=Vector(),to=Vector(st.bodies[2]:GetPos())}
 for _,dt in ipairs({1/120,1/66}) do
  for i=1,50 do
   w.advance(dt);st.drag.to.y=st.drag.to.y+24*dt;A.Drive.After(st,dt)
   local lead=w.lastOf('Lead',st.id)
   check(lead[5]==nil and lead[6]==A.Drive.MOST_V and lead[7]==A.Drive.MOST_W and lead[10]==nil,'the level drag uses native balance at both tick rates')
   for j=12,17 do
    near(st.bodies[j].vel.x,10+j)
    near(st.bodies[j].spin.y,2,1e-6,'the free leg executes its native motion')
   end
  end
 end
 -- A brisk upward translation from the joint solver is bounded while the
 -- beam is level. Each limb still receives the relative speed of its native step.
 local lead=w.N.Lead
 w.N.Lead=function(id,out,...)
  local ok=lead(id,out,...)
  for i=0,17 do out[i*7+3]=190+i end
  return ok
 end
 st.holdAt=w.now;st.drag.footAt=w.now;st.drag.groundZ=0
 A.Drive.After(st,1/120)
 check(st.bodies[0].vel.z<60 and w.called('AcceptLead')>0,'a level hold cannot launch the whole character')
 near(st.bodies[17].vel.z-st.bodies[14].vel.z,3,.001,'the swing and support legs retain their native relative motion')
 st.drag.free=false
 A.Drive.After(st,1/120)
 near(st.bodies[0].vel.z,190,.001,'lifting the beam releases the grounded vertical limit')
 w.N.Lead=lead
 st.held=nil;st.drag=nil;st.phase='rise'
 A.Drive.After(st,1/120,pose)
 local clip=w.lastOf('Lead',st.id)
 check(type(clip[5])=='table' and #clip[5]==#pose and clip[5][1]==pose[1] and clip[6]==A.Drive.TRACK_V and clip[7]==A.Drive.TRACK_W and clip[10]==nil,'the authored get-up follows the original clip tracking speeds')
 w.set('mmdhl_active_ragdoll',0);check(not w.errors,w.errors)
end

local run=scenarios[scenario]
if not run then error('no scenario '..tostring(scenario)) end
run()
io.write('PASS '..scenario..'\n')
