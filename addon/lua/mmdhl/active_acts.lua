-- The Dynamic Active Ragdoll: what a character does over the engine's balance, and what it tells of itself. The server's,
-- and only while the switch is on (active.lua includes this file and calls it; nothing here runs by itself).
--
-- The engine keeps a hit character on its feet, steps it, catches its falls. This file adds what makes that a person:
--  * the jolt (A.Jolt): what the blow itself does, before any will;
--  * gestures (A.Gesture): her arms do something of their own while the engine stands her: a hand on what holds her, a
--    guard before her face, arms round herself in the cold, a hand kept on the sore place;
--  * the coda (A.Coda): a reaction has an end: she looks at the wound, at who did it, breathes out, and only then is
--    her animation's again;
--  * the feed (A.Tell): the package's life layer (mmdhl.life, when it is there) draws her face, eyes, breath and voice,
--    and is told what happens to her body.
-- The arms' arithmetic is active_moves.lua's and active_muscles.lua's.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local V,U=M.Moves,M.Muscles
local A=M.Acts or {} M.Acts=A
local max,min,abs,sin,cos,sqrt=math.max,math.min,math.abs,math.sin,math.cos,math.sqrt
local qrot=M.QRot
local rand=math.Rand
local way,limbTo,aimed,against=U.Way,U.LimbTo,U.Aimed,U.Against
local ARM=U.ARM
local motors={}

-- The jolt of a hit ---------------------------------------------------------------------------------------------------
-- The engine answers a hit with its will: a stagger, a hand for the wound. What a stranger sees first is what the blow
-- itself does, before any will: the struck part is thrown the way the shot went, what it hangs on follows a moment
-- later, the head lags and snaps after. Its first tenth of a second had nearly nothing of that. The kicks are motors
-- of the module's Lead, which keeps joints whole and the body's momentum its own; each has its moment (seconds after
-- the hit), and is gone within a quarter of a second.
--
-- {body, world axis times degrees a second (3), from, to}
local function kick(list,body,x,y,z,from,to)
 list[#list+1]={body,x,y,z,from,to}
end
-- body: which was hit; x, y, z: where (world); dx, dy, dz: the way the shot went (a unit vector); hard: 1 for a pistol.
A.JOLT={arm=620,fore=760,hand=820,chest=230,turn=310,head=420,leg=260}
function A.Jolt(st,now,body,x,y,z,dx,dy,dz,hard)
 local J=A.JOLT
 local b=st.bodies[body]
 if not IsValid(b) then return end
 hard=min(max(tonumber(hard) or 1,.4),1.7)*rand(.88,1.14)
 -- (A burst adds to what is still going, up to half as much again.)
 local old=st.jolt
 if old and now-old.at<.16 then hard=hard*max(.35,1-.22*(old.n or 1)) end
 local list={at=now,n=(old and now-old.at<.5 and (old.n or 1) or 0)+1}
 local chest,hips=st.bodies[2]:GetPos(),st.bodies[0]:GetPos()
 -- About the upright: which side of her it struck (-1 to 1). And over: up x the way of the shot.
 local rx,ry=x-chest.x,y-chest.y
 local side=min(max((rx*dy-ry*dx)/5,-1),1)
 local ox,oy=-dy,dx
 -- About the part's own joint: the place that was hit goes the way of the shot.
 local p=b:GetPos()
 local lx,ly,lz=x-p.x,y-p.y,z-p.z
 local ax,ay,az=ly*dz-lz*dy,lz*dx-lx*dz,lx*dy-ly*dx
 local l=sqrt(ax*ax+ay*ay+az*az)
 if l<.4 then ax,ay,az=ox,oy,0 else ax,ay,az=ax/l,ay/l,az/l end
 local limb=M.LIMB_OF_BODY[body]
 if limb=='ul' or limb=='ur' then
  local upper=body<8 and 5 or 9
  local speed=(body==upper and J.arm or body==upper+1 and J.fore or J.hand)*hard
  kick(list,body,ax*speed,ay*speed,az*speed,0,.17)
  if body>upper then kick(list,upper,ax*speed*.42,ay*speed*.42,az*speed*.42,.025,.19) end
  -- The shoulder goes with it: she is turned by it.
  kick(list,2,ox*45*hard,oy*45*hard,side*J.turn*hard,.03,.22)
  kick(list,1,0,0,side*J.turn*.45*hard,.05,.22)
  kick(list,3,-ox*40*hard,-oy*40*hard,-side*60*hard,.045,.2)
 elseif limb then
  local thigh=body<15 and 12 or 15
  local speed=J.leg*hard
  if body<=thigh+1 then kick(list,body,ax*speed,ay*speed,az*speed,0,.14) end
  -- The hip on that side gives, the trunk dips toward it.
  local s=st.bodies[thigh]:GetPos()-hips
  local n=max(sqrt(s.x*s.x+s.y*s.y),.5)
  kick(list,0,-s.y/n*-55*hard,s.x/n*-55*hard,0,.03,.2)
  kick(list,2,ox*-50*hard,oy*-50*hard,0,.06,.24)
 elseif body==3 then
  kick(list,3,ox*J.head*hard,oy*J.head*hard,side*120*hard,0,.12)
  kick(list,2,ox*70*hard,oy*70*hard,side*50*hard,.03,.2)
 elseif body<=1 then
  -- In the belly: the middle goes, the upper body folds over it.
  kick(list,body,ox*60*hard,oy*60*hard,side*70*hard,0,.12)
  kick(list,2,-ox*J.chest*.8*hard,-oy*J.chest*.8*hard,side*40*hard,.03,.22)
  kick(list,3,-ox*90*hard,-oy*90*hard,0,.06,.24)
 else
  kick(list,2,ox*J.chest*hard,oy*J.chest*hard,side*J.turn*hard,0,.18)
  kick(list,1,ox*50*hard,oy*50*hard,side*70*hard,.02,.2)
  -- The head stays where it was, then comes after.
  kick(list,3,-ox*95*hard,-oy*95*hard,0,.02,.1)
  -- And the arms are flung a little forward by a chest that leaves them behind.
  for _,k in ipairs({5,9}) do kick(list,k,-ox*150*hard,-oy*150*hard,0,.02,.16) end
 end
 st.jolt=list
end
-- Something came down on her: a crate on the head. Her head is knocked down between her shoulders and she ducks under it
-- (a blow from above turns nothing about the upright, so A.Jolt has no word for it), both arms go over her head, and then
-- a hand stays and rubs the place. x, y, z: where; dz: how much of the way it came was down (-1 to 1). Returns true when
-- it was such a blow.
A.BONK={head=430,chest=150,belly=80,down=-.55}
function A.Bonk(st,now,body,z,dz,amount)
 if dz>A.BONK.down or not (body==3 or body==2 or body==4 or body==8) then return false end
 local b,h=st.bodies[2],st.bodies[3]
 if not (IsValid(b) and IsValid(h)) or z<h:GetPos().z-3 then return false end
 local hard=min(.75+(tonumber(amount) or 1)/16,1.5)*rand(.9,1.12)
 local a=b:GetAngles()
 local qx,qy,qz,qw=M.AngleQuat(a.p,a.y,a.r)
 local L=V.Joints(st.bind,st.rig).chest.L
 -- Forward about her own left: the head at once, the back after it.
 local lx,ly=qrot(qx,qy,qz,qw,L[1],L[2],L[3])
 local list={at=now,n=1}
 kick(list,3,lx*A.BONK.head*hard,ly*A.BONK.head*hard,0,0,.13)
 kick(list,2,lx*A.BONK.chest*hard,ly*A.BONK.chest*hard,0,.03,.24)
 kick(list,1,lx*A.BONK.belly*hard,ly*A.BONK.belly*hard,0,.05,.26)
 st.jolt=list
 A.Gesture(st,'crown',rand(1.7,2.6),min(1,hard))
 return true
end
-- The motors of this step for the module's Lead: five numbers each, a body, its spin in its own axes, how much of it
-- is the motor's (0 to 1).
local function jolted(st,now)
 local list=st.jolt
 local t=now-list.at
 local later
 for _,e in ipairs(list) do
  if t<e[6] then
   later=true
   if t>=e[5] then
    local b=st.bodies[e[1]]
    if IsValid(b) and b:IsMotionEnabled() then
     -- At once at its strongest, then let go.
     local k=1-(t-e[5])/(e[6]-e[5])
     local a=b:GetAngles()
     local qx,qy,qz,qw=M.AngleQuat(a.p,a.y,a.r)
     local x,y,z=qrot(-qx,-qy,-qz,qw,e[2]*k,e[3]*k,e[4]*k)
     local n=#motors
     motors[n+1],motors[n+2],motors[n+3],motors[n+4],motors[n+5]=e[1],x,y,z,.92*sqrt(k)
    end
   end
  end
 end
 if not later then st.jolt=nil end
end

-- Gestures ------------------------------------------------------------------------------------------------------------
-- The engine keeps her on her feet, and has nothing for her arms but to hang, to windmill and to hold a wound. For a
-- while they may do something of their own over that: take hold of what holds her, go up before her face, wrap round her
-- in the cold, stay on the sore place. The arms alone, as motors of the module's Lead: her balance is the engine's.
ARM.guard={.50,-.12,.415,.58,.64,-.51}
ARM.hug={.36,-.58,-.16,.55,.35,-1}
ARM.brow={.43,-.16,.37,.61,.68,-.41}
-- What gives way to what.
local RANK={sore=1,hug=2,brow=3,lean=3,crown=4,grip=4,wall=5,guard=5}
-- Guard the forehead with bent elbows, then bring one hand a little closer. Reaching over the crown folds the
-- shoulder mesh and can drive the carrier into its joint stops.
ARM.cover={.42,-.03,.46,.68,.45,-.58}
ARM.rub={.365,-.03,.445,.72,.43,-.55}
A.COVERED=.62
-- How long a gesture's hand takes to come down again, seconds.
A.LOWER=.55
-- Begins one, or lets one that is on go on: seconds from now. how: a number the gesture knows (the strength of a guard,
-- which arm).
function A.Gesture(st,what,seconds,how)
 local now=CurTime()
 local g=st.gesture
 if g and g.what==what then g.till=max(g.till,now+seconds) g.how=how or g.how return true end
 if g and now<g.till and RANK[g.what]>RANK[what] then return false end
 st.gesture={what=what,at=now,till=now+seconds,how=how,seed=rand(0,1)}
 return true
end
-- cmd: what the engine would have each body do in this step; head: the spin its head is to have, or nil. The motors for a
-- second Lead, or nil. st.reading: what is read of its body for that; st.over: a gesture has its arms, or lets them go.
function A.Arms(st,cmd,now,dt,head)
 local g=st.gesture
 if not g and not st.over and not head then return end
 if g and now>=g.till then st.gesture=nil g=nil end
 -- (A jolt's motors of this step stay in the list; without one it is still the last step's.)
 if not st.jolt then for k=#motors,1,-1 do motors[k]=nil end end
 local o=st.reading
 if not o then o=U.New() st.reading=o end
 if o.weighed~=(st.grip or 0) then o.weighed=st.grip or 0 U.Weigh(st,o) end
 if g then st.over=true end
 if not U.Read(st,o) then return end
 local joints=V.Joints(st.bind,st.rig)
 local gesture=g and g.what
 local t=g and now-g.at or 0
 -- The hand that keeps a gun does none of it: she may be pointing it. What takes one hand is the other's then.
 local armed=st.gun~=nil and st.gun.kept==true
 local one=g and (armed or g.seed<.5) and 1 or 2
 local grip
 if gesture=='grip' then
  local d=st.drag
  local b=d and d.body and st.bodies[d.body]
  if IsValid(b) and d.at then grip=b:LocalToWorld(d.at) else gesture=nil end
 end
 local busy
 for k=1,2 do
  local limb,l=V.LIMBS[k],o.limbs[k]
  local able=1-.75*(st.hurt and st.hurt[limb.name] or 0)
  local n=V.Wander(now,o.seed*5+k)
  local doing
  local what=not (armed and k==2) and gesture or nil
  if what=='guard' then
   -- Both before the face, one a little over the other.
   limbTo(o,joints,k,ARM.guard,.02*n,0,k==one and .10 or -.04,(g.how or 1)*able,15,dt) doing=true
  elseif what=='hug' then
   -- She holds herself and shivers, in waves.
   local shake=.012*sin(now*56+k*2)*max(0,sin(now*1.1+g.seed*6))
   limbTo(o,joints,k,ARM.hug,shake,0,((k==1)==(g.seed<.5) and .07 or -.05)+shake,.62*able,4,dt) doing=true
  elseif what=='wall' or what=='lean' then
   -- Flat on it, a hand's breadth under the shoulder's height, as wide as the shoulders; to lean, the nearer hand.
   local lx,ly=way(o,joints,2,0,1,0)
   local s=(-g.ny*lx+g.nx*ly)>=0 and limb.side or -limb.side
   if what=='wall' or k==g.hand then
    local wide=what=='wall' and 6.5 or 2
    local kx,ky,kz=way(o,joints,2,-.1,.8*limb.side,-1)
    U.Aim(o,k,g.px-g.ny*s*wide+g.nx*1.4,g.py+g.nx*s*wide+g.ny*1.4,g.pz+(k==1 and 1.5 or -1.5),kx,ky,kz,(what=='wall' and .9 or .6)*able,what=='wall' and 15 or 4,dt) doing=true
   end
  elseif what=='crown' then
   -- Both arms over the head at once; then one hand is left there and rubs it.
   local over=t<A.COVERED*(.85+.4*g.seed)
   if over then limbTo(o,joints,k,ARM.cover,0,0,(k==1)==(g.seed<.5) and .05 or -.02,.85*(g.how or 1)*able,13,dt) doing=true
   elseif k==one then limbTo(o,joints,k,ARM.rub,.05*sin(t*8.5),.05*cos(t*8.5),0,.7*able,8,dt) doing=true end
  elseif what=='brow' and k==one and able>.6 then
   limbTo(o,joints,k,ARM.brow,.05*sin(t*7),.10*sin(t*5),.03*n,.6*able,6,dt) doing=true
  elseif what=='grip' and t>.25+.2*k*g.seed and M.LIMB_OF_BODY[st.drag.body]~=limb.name then
   -- Hands to what holds her; the second one later, and not always.
   if k==one or (g.how or .6)>.45 then
    local own=M.LIMB_OF_BODY[st.drag.body]
    local x,y,z=grip.x,grip.y,grip.z
    if own=='ul' or own=='ur' then
     local a,b=o.p[own=='ul' and 5 or 9],o.p[own=='ul' and 6 or 10]
     x,y,z=a[1]+(b[1]-a[1])*.6,a[2]+(b[2]-a[2])*.6,a[3]+(b[3]-a[3])*.6
    end
    local tug=sin(now*(4.1+k)+g.seed*9)
    local fx,fy,fz=way(o,joints,2,1.7+.6*tug,1.5*limb.side,-1-.6*tug)
    local kx,ky,kz=way(o,joints,2,-.1,.9*limb.side,-.5)
    U.Aim(o,k,x+fx,y+fy,z+fz,kx,ky,kz,(.35+.5*(g.how or .6))*able,6,dt) doing=true
   end
  elseif what=='sore' and st.woundSpot then
   local i=st.woundSpot[4]
   if M.LIMB_OF_BODY[i]~=limb.name and i~=7 and i~=11 and i~=3 and i<12 and (i<4 or k==(i<8 and 2 or 1)) and (i>=4 or k==one) then
    local b=st.bodies[i]
    if IsValid(b) then
     local w=b:LocalToWorld(Vector(st.woundSpot[1],st.woundSpot[2],st.woundSpot[3]))
     local fx,fy,fz=way(o,joints,2,1.4,.8*limb.side,0)
     local kx,ky,kz=way(o,joints,2,-.1,.9*limb.side,-.7)
     U.Aim(o,k,w.x+fx,w.y+fy,w.z+fz,kx,ky,kz,.6*able,4,dt) doing=true
    end
   end
  end
  if doing then l.ended=nil
  elseif l.x then
   -- Let go, a hand comes down before her and is then the engine's again (dropped at once, one that had been over her head
   -- stood out beside it for a second, as if she waved).
   l.ended=l.ended or now
   if now-l.ended<A.LOWER then limbTo(o,joints,k,ARM.half,0,0,-.18,.62*able,5,dt) else U.Loose(o,k,dt,0) end
  end
  if l.x then busy=true end
 end
 if not busy and not st.gesture then st.over=nil end
 return U.Arms(o,joints,cmd,dt,motors,head) and motors or nil
end
-- What a hit's jolt adds to the engine's word in this step: the Lead's motors, or nil.
function A.Over(st,now,dt)
 for k=#motors,1,-1 do motors[k]=nil end
 if st.jolt then jolted(st,now) end
 return #motors>0 and motors or nil
end

-- A wall in her way: she puts her hands out to it. Looked for only while she is thrown or stumbles, twelve times a
-- second, along the way her chest goes, as far as her arms and the next moment reach.
A.WALL_SPEED,A.WALL_EVERY=42,.083
local wallTrace,wallOut,wallFilter={mask=MASK_SOLID},{},{}
local function wallAt(st,p,x,y,far)
 wallFilter[1],wallFilter[2]=st.ent,IsValid(st.npc) and st.npc or st.ent
 wallTrace.start,wallTrace.endpos,wallTrace.filter,wallTrace.output=p,Vector(p.x+x*far,p.y+y*far,p.z),wallFilter,wallOut
 local tr=util.TraceLine(wallTrace) tr=tr or wallOut
 if not tr.Hit or tr.StartSolid or not tr.HitNormal or abs(tr.HitNormal.z)>.4 then return end
 local e=tr.Entity
 if IsValid(e) and (e:IsPlayer() or e:IsNPC() or e:IsRagdoll()) then return end
 return tr.HitPos,tr.HitNormal
end
local function onWall(st,what,seconds,at,n,hand)
 if not A.Gesture(st,what,seconds) then return end
 local g=st.gesture
 g.px,g.py,g.pz,g.nx,g.ny,g.hand=at.x,at.y,at.z,n.x,n.y,hand
end
function A.Walls(st,now)
 if now<(st.wallNext or 0) then return end
 st.wallNext=now+A.WALL_EVERY
 local chest=st.bodies[2] if not IsValid(chest) then return end
 local v=chest:GetVelocity()
 local flat=sqrt(v.x*v.x+v.y*v.y)
 if flat<A.WALL_SPEED or abs(v.z)>260 then return end
 local joints=V.Joints(st.bind,st.rig)
 local at,n=wallAt(st,chest:GetPos(),v.x/flat,v.y/flat,joints[5].len+joints[6].len+5+flat*.17)
 if at and v.x*n.x+v.y*n.y<-A.WALL_SPEED*.6 then onWall(st,'wall',.4,at,n) end
end

-- A stagger ends ---------------------------------------------------------------------------------------------------------
-- One who is thrown off her balance has it back within a few steps, or goes down. With the steps it takes not to knock
-- down everyone a shot meets (M.ShotSteps), the engine let some run on for five seconds and ten metres. On the stage all
-- who caught themselves had done so within 131 units: a little further on, without a stand between, she gives up her feet
-- and puts out her hands (the engine's own catch of a fall; its count of steps cannot be changed on the way). One who was
-- running already has more room.
A.STAGGER,A.STAGGER_SLOW,A.STAGGER_REST,A.STAGGER_RUN={130,175},25,.12,.6
-- (On a thing that moves both are counted against that: who stands in a train goes nowhere.)
function A.Stagger(st,now)
 local g=st.stagger
 if not st.onFeet then if g then st.stagger=nil end return end
 local x,y=st.hips.x,st.hips.y
 local mx,my,speed=st.groundX or 0,st.groundY or 0,st.speed or 0
 if mx*mx+my*my>1 then
  local v=st.bodies[0]:GetVelocity() local dt=engine.TickInterval()
  speed=sqrt((v.x-mx)^2+(v.y-my)^2) if g then g.x,g.y=g.x+mx*dt,g.y+my*dt end
 end
 if speed<A.STAGGER_SLOW then
  if g then g.x,g.y=x,y g.slow=g.slow or now if now-g.slow>=A.STAGGER_REST then st.stagger=nil end end
  return
 end
 if not g then st.stagger={x=x,y=y,way=0,most=rand(A.STAGGER[1],A.STAGGER[2])+min(st.ran or 0,250)*A.STAGGER_RUN} return end
 local dx,dy=x-g.x,y-g.y
 g.way,g.x,g.y,g.slow=g.way+sqrt(dx*dx+dy*dy),x,y,nil
 if g.way<g.most then return end
 st.stagger=nil
 K.N.CatchFall(st.id)
 K.say(st,'cannot catch itself after %.0f units: it goes down',g.way)
 return true
end

-- Its legs give: drawn at the hit (M.GivesWay), a moment later. The engine's own catch of a fall, begun from a stand: with
-- a hand on the wound the knees go soft and it sinks. Which way is drawn too, by a small push at its chest: mostly
-- forward, on a knee and its hands and then an elbow; now and then aside or back. (Left to the engine it sat down
-- backward nearly every time.) A.GIVE: the shares of forward and of aside, and the push, in metres a second.
A.GIVE={.66,.20,.82}
function A.GiveWay(st,now)
 local at=st.giveAt
 if not at or now<at then return end
 st.giveAt=nil
 if not st.onFeet then return end
 K.N.CatchFall(st.id)
 local b=st.bodies[2]
 if IsValid(b) then
  local roll=rand(0,1)
  local turn=roll<A.GIVE[1] and rand(-25,25) or roll<A.GIVE[1]+A.GIVE[2] and rand(60,110)*(rand(0,1)<.5 and 1 or -1) or 180+rand(-25,25)
  local a,p=b:GetAngles(),b:GetPos()
  local qx,qy,qz,qw=M.AngleQuat(a.p,a.y,a.r)
  local F=V.Joints(st.bind,st.rig).chest.F
  local x,y=qrot(qx,qy,qz,qw,F[1],F[2],F[3])
  local h=math.atan2(y,x)+turn*math.pi/180
  local push=A.GIVE[3]*max(st.bind.weight or 50,10)
  K.N.Push(st.id,p.x,p.y,p.z,cos(h)*push,sin(h)*push,0)
 end
 K.say(st,'its legs give way')
 return true
end

-- The end of a reaction --------------------------------------------------------------------------------------------------
-- Steady again, she does not stand like a post until her animation has her back: she looks where it hurts, a hand on it,
-- then at who did it, and lets her breath go. Out of the water she holds herself and shivers. Now and then a hand goes
-- to her brow. Anything that happens to her ends it.
A.CODA_AFTER,A.CODA_SLOW=1.1,42
function A.Coda(st,now)
 local c=st.coda
 -- (One that is after a player has no eyes for its wound.)
 local calm=st.phase=='react' and not M.Will.Hot(st) and st.onFeet and not st.held and not st.drag and not st.dead and st.kind~='corpse' and not st.swim and not st.burning and not st.braceUntil
 if not calm then if c then st.coda=nil end return end
 local since=now-(st.hitAt or st.born or now)
 if c and c.hit~=st.hitAt then st.coda=nil c=nil end
 if st.wetAt and now-st.wetAt<A.WET and not (st.gesture and st.gesture.what~='hug') and (st.speed or 0)<60 then A.Gesture(st,'hug',.4) end
 if not c then
  if since<A.CODA_AFTER or (st.speed or 0)>A.CODA_SLOW then return end
  local w=st.woundSpot and st.woundSpot[4]
  local start=now+rand(.05,.35)
  c={hit=st.hitAt,look=start}
  -- (Nobody looks at the back of their own head, or at a foot.)
  c.seen=start+((w and w~=3 and w~=14 and w~=17) and rand(.7,1.3) or 0)
  c.out=c.seen+rand(.9,1.7)
  c.brow=not (st.look and IsValid(st.look.by)) and rand(0,1)<.35
  -- A wall beside her to lean on, looked for once.
  if (st.hitAmount or 0)>6 and rand(0,1)<.7 then
   local joints=V.Joints(st.bind,st.rig)
   local b=st.bodies[2] local a=b:GetAngles()
   local qx,qy,qz,qw=M.AngleQuat(a.p,a.y,a.r)
   local L=joints.chest.L
   local x,y=qrot(qx,qy,qz,qw,L[1],L[2],L[3])
   for _,side in ipairs({1,-1}) do
    local at,n=wallAt(st,b:GetPos(),x*side,y*side,joints[5].len+joints[6].len+2)
    if at and (st.hurt and st.hurt[side==1 and 'ul' or 'ur'] or 0)<.5 then c.lean={at,n,side==1 and 1 or 2} break end
   end
  end
  st.coda=c
 end
 local w=st.woundSpot and st.woundSpot[4]
 if c.lean then onWall(st,'lean',.4,c.lean[1],c.lean[2],c.lean[3])
 elseif now<c.out+1.5 and w and (st.hitAmount or 0)>4 then A.Gesture(st,'sore',.4) end
 c.wound=now>=c.look and now<c.seen or nil
 if now>=c.out and not c.sighed then
  c.sighed=true
  A.Tell(st,'sigh',.6)
  if c.brow then A.Gesture(st,'brow',rand(1,1.6)) end
 end
end
A.WET=16
-- Whether her hands are in the middle of something: she goes back to her animation when they are done. (A hand on its way
-- to her brow when the way back began was taken along from there: an arm that went up for nothing. A hand on a wound or on
-- a wall is no reason to wait, it stays there till then.) For A.WAITS seconds at most.
A.WAITS=2.6
function A.Busy(st,now)
 local g=st.gesture
 local busy=g and g.what~='sore' and g.what~='lean' and now<g.till or not g and st.over==true
 if not busy then st.busyAt=nil return false end
 st.busyAt=st.busyAt or now
 return now-st.busyAt<A.WAITS
end
-- Where she looks because of it (the neck's aim, active_drive.lua's D.Neck): the wound, or nil.
function A.LooksAt(st)
 local c,w=st.coda,st.woundSpot
 if not (c and c.wound and w) then return end
 local b=st.bodies[w[4]]
 return IsValid(b) and b:LocalToWorld(Vector(w[1],w[2],w[3])) or nil
end

-- Getting up at her own pace -----------------------------------------------------------------------------------------------
-- The get-up is a clip, and played the same way each time it looks like one. Its clock is ours (the module's GetUpPace):
-- it starts slowly, so that her body is taken along and not snatched into the clip's first pose (snatched, one in four
-- threw itself against its own limbs and lay down again); a fresh character is up sooner than the clip has it, a hurt one
-- later; on hands and knees, or sitting, she stops and breathes; and one that is badly hurt may sink back once before she
-- makes it.
A.RISE_REST={[0]=.555,[1]=.40}     -- the clip's share where she is on hands and knees (from her front), sits (from her back)
A.RISE_FAIL={[0]=.44,[1]=.34}
-- hot: one that is after a player takes no breath on the way and is up by a quarter sooner.
function A.RisePlan(share,back,seconds,roll,roll2,roll3,hot)
 share=min(max(tonumber(share) or 1,0),1)
 local r={pace=(.74+.52*share)*(.93+.15*roll)}
 r.at=A.RISE_REST[back and 1 or 0]
 r.rest=share<.8 and (.3+.95*(1-share))*(.8+.5*roll2) or roll2<.35 and .35 or 0
 if share<.4 and roll3<.55 then r.fail=A.RISE_FAIL[back and 1 or 0] end
 if hot then r.pace=min(r.pace*1.28,1.55) r.rest=share<.5 and r.rest*.35 or 0 if share>.15 then r.fail=nil end end
 -- How long it will take, a second more than that at most.
 r.lasts=seconds/r.pace+.35+r.rest+(r.fail and 2.2 or 0)
 return r
end
function A.Rise(st,now)
 local r=st.risePlan
 local pace=K.N.GetUpPace
 if not (r and pace and st.id) then return end
 local t,len=pace(st.id)
 if not t then return end
 local x,age=t/max(len,.1),now-r.began
 local go=r.pace*min(1,.32+age*1.5)
 if r.fail then
  if not r.failedAt and x>=r.fail then r.failedAt=now A.Tell(st,'effort',.9) end
  if r.failedAt then
   local f=now-r.failedAt
   -- (Her arms give: down a little, a breath, and on.)
   if f<.18 then go=.12 elseif f<.75 then go=-.62 elseif f<1.35 then go=.03 else r.fail=nil end
  end
 elseif r.rest>0 and x>=r.at then
  r.restAt=r.restAt or now
  if now-r.restAt<r.rest then go=.05 else r.rest=0 r.onAt=now A.Tell(st,'effort',.6) end
 elseif r.onAt then go=r.pace*min(1,.35+(now-r.onAt)*2) end
 if abs(go-(r.told or 9))>.03 then r.told=go pace(st.id,go) end
end

-- Whether the life layer has this character: her face, lids, eyes and breath are its to draw then, and nothing of this
-- feature writes them (two writers on one face is what no face survives). False without the layer, and while it is off.
-- (Asked several times a tick for each body, and no small question: the answer holds for a twentieth of a second.)
local theirs=setmetatable({},{__mode='k'})
function A.Theirs(ent)
 local life=mmdhl.life
 if ent==nil or not (life and life.Owns) then return false end
 local r,now=theirs[ent],CurTime()
 if not r then r={till=-1} theirs[ent]=r end
 if now>=r.till or r.of~=life then r.till,r.of,r.yes=now+.05,life,life.Owns(ent)==true end
 return r.yes
end
-- Where her eyes are (a place), as the layer has them: the neck goes after them. nil when it has no word, and for one whom
-- she avoids (an interest below 0): her eyes are beside that one, and her head is not turned there.
function A.TheirLook(ent)
 local life=mmdhl.life
 if not (life and life.LooksAt) then return end
 local at,interest=life.LooksAt(ent)
 if interest and interest<0 then return end
 if isvector(at) then return at end
 if isentity(at) and IsValid(at) then return (at:IsPlayer() or at:IsNPC()) and at:EyePos() or at:WorldSpaceCenter() end
end

-- What she tells ---------------------------------------------------------------------------------------------------------
-- The life layer owns moods, face, gaze, breath and voice (reports/life-lua-api): this one owns the body and tells it
-- facts, each once. Other add-ons hear the same from the hook MMDHLActiveFeeling (the body, the NPC or NULL, what, how
-- strongly 0 to 1). The damage itself the layer knows.
local GAP={effort=.55,land=.35,lift=.5,drop=.5,release=.5,rise=1,sigh=1.5,startle=.8,faint=2}
function A.Tell(st,what,strength,o)
 local now=CurTime()
 local told=st.told if not told then told={} st.told=told end
 if now<(told[what] or 0) then return end
 told[what]=now+(GAP[what] or .4)
 local ent=st.ent if not IsValid(ent) then return end
 strength=min(max(tonumber(strength) or 1,0),1)
 local life=mmdhl.life
 if life and life.Happen then life.Happen(ent,what,strength,o) end
 K.ask('MMDHLActiveFeeling',ent,IsValid(st.npc) and st.npc or NULL,what,strength)
end
-- What lasts, four times a second and only when it changed: how she strains and tires, what she does with all her
-- strength, how cold she is, how afraid (off the ground, and falling), and what moves her.
local kinds={limp='limp'}
local say={}
function A.Feed(st,now)
 local life=mmdhl.life
 if not (life and life.Feel) or now<(st.feelAt or 0) then return end
 st.feelAt=now+.25
 local o=st.muscle
 local held=o and o.kind=='held'
 local since=held and now-o.at or 0
 local v=IsValid(st.bodies[0]) and st.bodies[0]:GetVelocity().z or 0
 local high=held and st.heldGround and min(max((st.bodies[0]:GetPos().z-st.heldGround)/max(st.bind.hips,1)-1.2,0)/5,1) or 0
 say.strain=held and (o.state=='bout' and .55+.4*(o.power or 0) or o.state=='test' and .3+.4*(o.power or 0) or .25) or (st.drag and .3) or 0
 -- (Under somebody's feet: active_burden.lua.)
 local press=o and o.press
 if press then say.strain=press.state=='bout' and .45+.4*(press.power or 0) or press.state=='heave' and .95 or .35 end
 say.tired=min(1,max(st.fatigue or 0,held and o.worn or 0))
 say.effort=held and o.state=='bout' and .5*(o.power or 0) or press and (press.state=='bout' and .55*(press.power or 0) or press.state=='heave' and .8) or st.phase=='rise' and .55 or 0
 say.cold=st.wetAt and now-st.wetAt<A.WET*2 and .75*(1-(now-st.wetAt)/(A.WET*2)) or st.inWater and .5 or 0
 -- (The fright of being lifted passes; the height does not.)
 say.fear=not st.dead and max(held and max(.75-.2*since,.15)+.5*high or 0,v<-260 and min(1,-v/700) or 0) or 0
 local kept=st.felt4 if not kept then kept={} st.felt4=kept end
 for name,x in pairs(say) do
  x=min(x,1)
  if abs(x-(kept[name] or 0))>.04 or (x==0 and (kept[name] or 0)~=0) then kept[name]=x life.Feel(st.ent,'active',name,x) end
 end
 local kind,by=kinds[st.phase] or 'driven',st.held==true
 if life.Body and (kept.kind~=kind or kept.by~=by) then kept.kind,kept.by=kind,by life.Body(st.ent,'active',kind,by) end
 -- Whom her head is turned to is whom her eyes should find: what hurts now and then, who has her mostly, who shot her with
 -- hardly a look away. (How much is the layer's interest, 0 to 1. Below 0 she would avoid them: so it was, and in the films
 -- her head was turned to the one who held her and her eyes were not.)
 if life.Look then
  local to=A.LooksAt(st)
  local holder=st.drag and st.drag.ply
  if to then life.Look(st.ent,'active',to,.6,.5)
  elseif IsValid(holder) then life.Look(st.ent,'active',U.GazeAt(st) or holder,.8,.5)
  elseif st.look and st.hitHeadPoint then life.Look(st.ent,'active',IsValid(st.look.by) and st.look.by or st.hitHeadPoint,.9,.5) end
 end
end
-- She lies as the game's own ragdoll now (the phase 'down'): what was said of her strain, her fright and her effort is over.
-- (Feed does not run there, and the last word stayed for as long as she lay.)
function A.Rests(st)
 local life=mmdhl.life
 if not (life and IsValid(st.ent)) then return end
 if st.felt4 and life.Feel then life.Feel(st.ent,'active') end
 if life.Body then life.Body(st.ent,'active','limp',false) end
 st.felt4=nil
end
-- Everything of hers let go (the body goes back to its animation, or to the game).
function A.Forget(st)
 st.jolt,st.gesture,st.over,st.coda,st.stagger,st.giveAt,st.reading=nil,nil,nil,nil,nil,nil,nil
 local life=mmdhl.life
 if life and IsValid(st.ent) then
  if life.Feel then life.Feel(st.ent,'active') end
  if life.Body then life.Body(st.ent,'active',nil) end
  -- (Her hands too, whatever way she goes: a layer that was told to leave them would leave them for good.)
  if st.handsMine and life.Hands then life.Hands(st.ent,'active') end
 end
 st.felt4,st.told,st.feelAt,st.handsMine,st.busyAt=nil,nil,nil,nil,nil
end
return A
