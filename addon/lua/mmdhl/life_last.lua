-- The last moments of an imported character, and what is left of her afterwards (the life layer; ADR 0564). Whoever is killed
-- gives way, holds on for a while and gradually lets go. After the last breath, pulses grow smaller and farther apart.
-- Once still, she only responds to an impact or a weight. Moving her with a tool starts no reaction.
-- No two alike: the wound, the blow, what she was doing, her temper and her dice decide every step. Quiet faces, few sounds.
--
--  falls   who ran makes two or three steps more, who stood sinks through her knees; a hand to the wound, one for the ground
--  holds   she lies and breathes, quick and deep, then uneven; a hand presses, slides off, comes back; a heel pushes; a look
--  lets    breaths far apart, the hand slides away, the head rolls aside, the look loses its goal; one long breath out
--  nerves  twitches as nerves make them: rare, small, in one chain of joints at a time, with gaps that grow
--  still   nothing any more, but for what happens to her
--
-- Arithmetic only, no call into the game: the mind (life_model.lua) steps it, the server's half and a client's own corpse play
-- its acts, and tools/tests/hotloader_life_harness.lua draws forty-five seconds of twenty deaths. Every pose is a wish of the
-- joints' muscles (life_body.lua): a moment on one body has its counterpart on the next, so nothing here can push, lift or
-- turn a body as a whole.
mmdhl=mmdhl or {}
mmdhl.life=mmdhl.life or {}
local K,B=mmdhl.life.model,mmdhl.life.body
local L=mmdhl.life.last or {} mmdhl.life.last=L
local min,max,floor,exp=math.min,math.max,math.floor,math.exp
local rand,clamp=K.Rand,K.Clamp
local function chance(m,p) return rand(m)<p end

-- What her body does ----------------------------------------------------------------------------------------------------
-- (Angles, times and strengths as B.POSES has them. Left as written; the other side is B.Mirror's.)
L.POSES={
 -- Running on: this leg swings, the other one pushes.
 stride={rise=.14,hold=.03,fall=.24,give=.95,{hipL=62,kneeL=74,hipR=-12,kneeR=12,footR=-12,armL=-18,armR=30,elbowL=58,elbowR=64,lumbar=9}},
 -- A hand for the ground.
 catch={rise=.16,hold=.55,fall=.6,give=.9,{armL=72,outL=34,rotL=-12,elbowL=28,wristL=-38}},
 -- The head stays up until the trunk lies.
 headup={rise=.12,hold=.6,fall=.9,give=.8,{neck=22}},
 -- A heel drawn up along the floor, and pushed out again.
 heel={rise=.95,hold=.35,fall=1,give=.42,{hipL=56,kneeL=86,footL=8}},
 push={rise=.7,hold=.35,fall=1.3,give=.5,{hipL=2,kneeL=5,footL=-24}},
 -- One try to raise a shoulder.
 raise={rise=.8,hold=.55,fall=1.1,give=.9,{lumbar=24,chest=24,chestTurn=20,neck=32,outL=46,armL=-12,elbowL=50,hipL=24,hipR=18}},
 -- On her front: a hand that reaches out along the floor.
 reachout={rise=1,hold=.9,fall=1.6,give=.62,{armL=101,outL=24,rotL=6,elbowL=24,wristL=-18,neck=-10}},
 -- And the arm that comes back and takes her along a little.
 drag={rise=.9,hold=.3,fall=.8,give=.9,{armL=64,outL=30,rotL=-10,elbowL=98,neck=-16,chest=-6}},
 -- On her back or side: a hand comes up before her eyes; or it reaches for somebody.
 handup={rise=.9,hold=1.3,fall=1.3,give=.75,{armL=56,outL=8,rotL=-24,elbowL=96,wristL=-14,neck=10}},
 reachup={rise=1,hold=1.3,fall=1.5,give=.8,{armL=82,outL=16,elbowL=20,wristL=-16,neck=14,chest=5}},
 -- Knees drawn up, and she stays so for a while.
 huddle={rise=1.6,hold=4,fall=2.6,give=.5,{lumbar=14,chest=12,neck=14,hipL=52,kneeL=74,hipR=38,kneeR=58}},
 -- Fingers close on nothing (the natives'), and the hand with them.
 grasp={rise=.5,hold=.8,fall=1.1,give=.5,{wristL=26,elbowL=34}},
 -- A current through her: everything draws together, back and limbs, and lets go at once when it is over.
 shocked={rise=.05,hold=.25,fall=.4,give=.9,{lumbar=-9,chest=-10,neck=-16,armL=34,outL=22,elbowL=84,wristL=48,armR=30,outR=24,elbowR=92,wristR=46,hipL=8,hipR=2,kneeL=10,kneeR=4,footL=-28,footR=-26}},
 -- The head and a shoulder turn to the other side.
 turns={rise=1.1,hold=.9,fall=1.4,give=.7,{neckTurn=44,neckSide=8,chestTurn=16,lumbarSide=5}},
 -- The head rolls to the side.
 roll={rise=1.9,hold=.7,fall=1.6,give=.3,{neckTurn=42,neckSide=7,neck=-4}},
 -- Limp in the water: the head sinks forward, the trunk after it, the arms drift before her.
 sinks={rise=1.7,hold=1.6,fall=4,give=.5,{neck=38,neckSide=6,chest=16,lumbar=10,armL=44,outL=26,elbowL=30,armR=36,outR=22,elbowR=36,hipL=16,kneeL=22,hipR=8,kneeR=14}},
 -- After a shot in the head: the arms come up stiff, the legs straight; both bent over the chest, or one straight and one bent.
 stiff={rise=.7,hold=2,fall=1.8,give=.55,{armL=34,outL=10,rotL=-36,elbowL=108,wristL=46,armR=30,outR=10,rotR=-36,elbowR=100,wristR=42,hipL=2,hipR=2,kneeL=2,kneeR=4,footL=-26,footR=-24,neck=-10}},
 fence={rise=.6,hold=2,fall=1.8,give=.7,{armL=82,outL=16,rotL=0,elbowL=24,wristL=34,armR=48,outR=20,rotR=-26,elbowR=102,wristR=44,hipL=2,hipR=4,kneeL=2,kneeR=6,footL=-26,footR=-22,neck=-8,neckTurn=22}},
}
for name,pose in pairs(L.POSES) do B.POSES[name]=pose end
-- A twitch goes through one chain of joints: how much each of them moves for a degree of the act, by the muscle's own pull
-- (a hand closes, a foot points, a knee bends); how strong; how often; and what the natives do with it.
L.CHAINS={
 {id='hand',share=24,give=1,size=2.3,angles={wristL=1,elbowL=.45},shows='hand'},
 {id='fingers',share=8,shows='hand'},
 {id='fore',share=20,give=1,size=1.9,angles={elbowL=1,wristL=.6,rotL=-.4},shows='fore'},
 {id='arm',share=9,give=1,size=1.3,slow=1.25,angles={armL=1,outL=.5,elbowL=.6},shows='fore'},
 {id='foot',share=18,give=1,size=2.1,angles={footL=-1,kneeL=.25}},
 {id='calf',share=13,give=1,size=2.1,slow=1.4,angles={kneeL=1,hipL=.7,footL=-.4}},
 {id='neck',share=3,give=.8,size=.7,angles={neckTurn=1,neckSide=.3}},
 {id='lid',share=5,shows='head'},
}
-- How much harder a muscle pulls for each degree in a twitch, and in a movement that is led.
L.HARD,L.LED=5,4.5
L.HEAVY={huddle=2.8,raise=2,heel=1.8,push=1.8,drag=2,turns=1.8,reachout=1.6}
-- What a blow does to a body that lies there: how far, how hard and with how much at most. In the game head and trunk answer a bullet well as they
-- are; an arm and above all a leg that lies on the ground hardly showed it, with bodies as heavy as some players have them.
L.JERKS={head={1.1,5,2},chest={1.25,6,2},belly={1.25,6,2},armL={1.3,8,2.6},legL={1.6,8,3}} L.JERKS.armR,L.JERKS.legR=L.JERKS.armL,L.JERKS.legL
-- Where a joint has room for it: a nerve pulls the other way when the limb lies near that end already (degrees: below, above).
L.ROOM={wristL={-40,25},footL={-12,8},elbowL={16,95},kneeL={16,95},armL={-32,90},neckTurn={-30,30}}
-- A relative impulse has only the room left from this particular pose. If a tool took a joint
-- outside this range it is still free to come back, without snapping to the edge of the range.
local RANGE={wristL={-58,66},footL={-39,16},elbowL={3,128},kneeL={3,124},hipL={-14,113},
 armL={-46,104},outL={-30,104},rotL={-60,78},neck={-36,36},neckSide={-32,32},neckTurn={-59,59},
 lumbar={-12,26},chest={-9,22},chestTurn={-24,24}}
for _,name in ipairs({'wrist','foot','elbow','knee','hip','arm','out','rot'}) do RANGE[name..'R']=RANGE[name..'L'] end
local function fit(angles,from)
 for n,d in pairs(angles) do
  local r=RANGE[n]
  if r then
   local a=from[B.AT[n]] or 0
   angles[n]=clamp(d,min(0,r[1]-a),max(0,r[2]-a))
  end
 end
 return angles
end
L.CHAIN={} for _,c in ipairs(L.CHAINS) do L.CHAIN[c.id]=c end
-- A hand to the wound while the other one is wanted elsewhere: B.WOUND's pose without that other arm.
local ARM={'arm','out','rot','elbow','wrist'}
function L.OneHand(part,left)
 L.one=L.one or {}
 local key=(part or 'belly')..(left and 'L' or 'R')
 local t=L.one[key]
 if not t then
  t={} L.one[key]=t
  for name,v in pairs(B.WOUND[part] or B.WOUND.belly) do t[name]=v end
  -- (A wounded arm comes to the hand that holds it.)
  if part~='armL' and part~='armR' then for _,n in ipairs(ARM) do t[n..(left and 'R' or 'L')]=nil end end
 end
 return t
end
-- The way of a hand to a place on the front of the body.
local COMES={L={armL=40,outL=46,rotL=15,elbowL=118},R={armR=40,outR=46,rotR=15,elbowR=118}}
local OVER={belly=true,chest=true,head=true}
-- Plays an act's pose, if it is one of these. now: the clock; base(): the joints' angles as she lies (B.Angles), asked only
-- where a pose counts from them; lifts(name): which way a joint must turn for the limb behind it to rise (B.Lifts), or nil. Returns the layer, false when there is nothing to do, or nil: not one of these.
local TONE={'lumbar','chest','neck','hipL','hipR','kneeL','kneeR','armL','armR','elbowL','elbowR'}
-- (m: her mind; which of her limbs are stuck under her is kept in its plan.)
local SMALL

-- End a reach at its current angle. Merely shortening the rise makes a half-finished reach jump to its end.
-- Keep reflexes and incoming impacts independent of the time it takes to let go.
local function relax(b,now,from,seconds)
 for _,l in ipairs(b.layers) do
  if not l.back and l.name~='flinch' and l.name~='pressed' and l.name~='shocked' then
   if from and l.lead and now<l.at+l.rise then
    local held={}
    for name in pairs(l.angles) do held[name]=from[B.AT[name]] or 0 end
    l.angles=held
   end
   B.Let(b,now,l.name,seconds)
  end
 end
end
-- A small change from this body's actual pose. Ease a bent elbow open, let a hand loosen at the wrist,
-- or let the weight come off a bent leg. No self-righting, lift of the upper arm or push on the world.
local function releasePose(b,now,act,from)
 relax(b,now,from,act.fall*.7)
 if not from then return false end
 local side=act.left==false and 'R' or 'L'
 local want={}
 local function toward(name,goal,amount)
  local v=from[B.AT[name]] or 0
  want[name]=v+clamp(goal-v,-amount,amount)
 end
 if act.style=='heel' then
  toward('hip'..side,2,7) toward('knee'..side,4,16) toward('foot'..side,-12,13)
 elseif act.style=='wrist' then
  toward('wrist'..side,9,20) toward('elbow'..side,26,22)
 else
  toward('elbow'..side,14,26) toward('wrist'..side,-6,16) toward('arm'..side,0,12)
 end
 toward('neck',act.prone and -4 or 3,9)
 return B.Play(b,now,'releasepose',{angles=want,base=from,lead=true,rise=act.rise,hold=.12,fall=act.fall,give=.60,stiff=3.2})
end
function L.Pose(b,now,act,base,m,lifts)
 local name=act.pose
 local s=act.s or .5
 if name=='tone' then
  -- What a body has left when nobody holds it any more: it keeps its shape for a moment, less and less, and sinks.
  local from=base() if not from then return false end
  if not L.tone then L.tone={} for _,n in ipairs(TONE) do L.tone[n]=0 end end
  return B.Play(b,now,'tone',{angles=L.tone,base=from,rise=.01,hold=.12,fall=act.fall or .8,give=s,stiff=4})
 elseif name=='nerve' then
  local c=L.CHAIN[act.chain or 'hand'] if not (c and c.angles) then return false end
  -- A quick echo comes from the first pulse's base. Re-sampling its peak made each echo bend farther.
  local prev=b.twitch
  local echo=prev and act.burst and prev.burst==act.burst and prev.chain==c.id and prev.left==act.left
   and prev.deg>0 and act.deg/prev.deg
  local from=echo and prev.base or base() if not from then return false end
  local want={}
  if echo then
   for n,v in pairs(prev.angles) do want[n]=v*echo end
  else
   for n,v in pairs(c.angles) do
    local own=act.left==false and n:sub(-1)=='L' and n:sub(1,-2)..'R' or n
    local room,now_=L.ROOM[n],from[B.AT[own]] or 0
    -- Choose a direction with available travel, favoring movement away from the ground.
    local up=lifts and n~='neckTurn' and n~='neckSide' and lifts(own)
    if up and math.abs(up)>.25 then v=up>0 and math.abs(v) or -math.abs(v) end
    if room and (now_<room[1] and v<0 or now_>room[2] and v>0) then v=-v end
    want[n]=v*act.deg
   end
   if act.left==false then want=B.Mirror(want) end
  end
  -- What became of the last one: a limb that hardly moved lies under her.
  local was,p=b.nerved,m and (m.plan or m.faint)
  if was and p then
   b.nerved=nil
   if was.went<.3*was.deg then
    -- A subsequent roll or a player's movement can uncover this limb.
    p.stuck=p.stuck or {} p.stuck[was.limb]=now+8
   end
  end
  local main=c.id=='hand' and 'wrist' or c.id=='fore' and 'elbow' or c.id=='arm' and 'arm' or c.id=='foot' and 'foot' or c.id=='calf' and 'knee' or nil
  local layer=B.Play(b,now,'nerve',{angles=fit(want,from),base=from,echo=echo,rise=act.rise,hold=act.hold,fall=act.fall,give=c.give,back=true,stiff=L.HARD,over=1.5,wants=main and B.AT[main..(act.left==false and 'R' or 'L')] or nil})
  if layer then
   layer.deg,layer.burst,layer.chain,layer.left=act.deg,act.burst,c.id,act.left
   layer.limb=(c.id=='hand' or c.id=='fore' or c.id=='arm') and (act.left==false and 'armR' or 'armL') or act.left==false and 'legR' or 'legL'
   b.twitch=layer
  end
  return layer
 elseif name=='jerk' then
  local from=base() if not from then return false end
  local how=L.JERKS[act.part or 'chest'] or L.JERKS.chest
  local hit=act.ev=='hit'
  local energy=clamp(s,0,1)
  -- The incoming hit takes priority over an unrelated automatic twitch on the same frame.
  if hit and b.twitch then B.Let(b,now,'nerve',.08) end
  -- (A volley: each bullet counts from where she lay before the first. From where the last one had thrown her, the head went right over.)
  local turn=act.left==false
  for _,l in ipairs(b.layers) do
   if l.name=='jerk' and l.part==act.part and now-(l.struck or l.at)<.5 and l.base then
    from,turn=l.base,l.turn
   end
  end
  local want={} for n,v in pairs(B.JERK[act.part or 'chest'] or B.JERK.chest) do want[n]=v*s*how[1] end
  -- (The head turns to where there is room for it.)
  if act.part=='head' then local turned=from[B.AT.neckTurn] or 0 if turned>8 or turned>-8 and turn then want=B.Mirror(want) end end
  -- A fast recoil, enough time to read the contraction, then a yielding return. On a fresh
  -- limb hit the elbow or knee can catch part way down. A volley still gets one layer.
  local limb=act.part and (act.part:sub(1,3)=='arm' or act.part:sub(1,3)=='leg')
  local recoil=0
  if hit and limb and energy>.42 and m and chance(m,.65) then recoil=rand(m,.09,.19)*energy end
  local layer=B.Play(b,now,'jerk',{angles=fit(want,from),base=from,rise=hit and .09 or .07,
   hold=hit and .16+.14*energy or .09,fall=hit and .78+.46*energy or .55,
   give=1,back=true,recoil=recoil,stiff=how[2],over=how[3]})
  if layer then layer.part,layer.struck,layer.turn=act.part,now,turn end
  return layer
 elseif name=='pressed' then
  -- Weight on her chest: the head rolls, the arms open a little, and they stay so.
  local from=base() if not from then return false end
  local left=act.left~=false and 1 or -1
  return B.Play(b,now,'pressed',{angles=fit({neckTurn=22*left,neck=-6,chest=4,lumbar=-4,outL=7,outR=7},from),base=from,rise=.16,hold=.18+.16*s,fall=.82,give=.55+.35*s,stiff=2.5})
 elseif name=='press' then
  -- A hand to the wound: how strongly and how long is the act's.
  local from=base()
  -- (A hand that lies beside her comes up first and then over. Straight across, the forearm is caught at the side of the body, and
  -- the hand ends at the hip.)
  local own=act.left~=false local side=own and 'L' or 'R'
  if from and m and not act.went and OVER[act.part or 'belly'] and from[B.AT['elbow'..side]]<85 then
   K.Do(m,now+.3,{pose='press',part=act.part,left=act.left,s=act.s,rise=act.rise,hold=act.hold,fall=act.fall,went=true,tag=act.tag})
   return B.Play(b,now,'comes',{angles=COMES[side],base=from,lead=true,stiff=L.LED,over=1.4,rise=.3,hold=.06,fall=.3,give=.6+.4*s})
  end
  return B.Play(b,now,'press',{angles=L.OneHand(act.part,act.left~=false),base=from,lead=from~=nil,stiff=L.LED,over=1.4,rise=act.rise or .6,hold=act.hold or 1.8,fall=act.fall or 1.2,give=.5+.5*s})
 elseif name=='small' then
  local from,x=base(),SMALL[act.small] if not from or not (x and x.angles) then return false end
  local want={} for n,v in pairs(x.angles) do want[n]=v*s end if act.left==false then want=B.Mirror(want) end
  local slow=act.slow or 1
  return B.Play(b,now,'small',{angles=want,base=from,back=true,rise=x.rise*slow,hold=.1,fall=x.fall*slow,give=1,stiff=L.LED,over=1.3})
 elseif name=='cheek' and act.prone then
  local from=base() if not from then return false end
  -- A single effort to rest on the nearer cheek. No pivot through a neck already turned
  -- the other way. The shoulder follows by a few degrees, then both targets fade out.
  local turned=from[B.AT.neckTurn] or 0
  if math.abs(turned)>=51 then return false end
  local sign=math.abs(turned)>4 and (turned>0 and 1 or -1) or (act.left and 1 or -1)
  local neck,chest=from[B.AT.neck] or 0,from[B.AT.chestTurn] or 0
  local angles={neckTurn=sign*min(54,math.abs(turned)+40),neck=neck+clamp(-9-neck,-11,7),
   chestTurn=chest+clamp(10*sign-chest,-8,8)}
  return B.Play(b,now,'cheek',{base=from,lead=true,angles=angles,rise=.97,hold=1.15,
   fall=1.45,give=.74,stiff=L.LED,over=1.25})
 elseif name=='releasepose' then return releasePose(b,now,act,base())
 elseif name=='slack' then relax(b,now,base(),act.fall or 1.3) return false
 elseif name=='stretch' then
  -- Loosen one bent leg without trying to straighten the entire body on the ground.
  local from=base() if not from then return false end
  local side=act.left==false and 'R' or 'L'
  local hip,knee,foot='hip'..side,'knee'..side,'foot'..side
  local want={[hip]=-min(12,max(0,(from[B.AT[hip]] or 0)-3)),[knee]=-min(24,max(0,(from[B.AT[knee]] or 0)-6)),[foot]=-14}
  return B.Play(b,now,name,{angles=fit(want,from),base=from,back=true,stiff=3,give=.4+.45*s,rise=act.rise,hold=act.hold,fall=act.fall})
 elseif name=='roll' then
  -- (The way it is turned already, as gravity would.)
  local from=base() local turned,left=from and from[B.AT.neckTurn] or 0,act.left~=false
  if turned>4 then left=true elseif turned<-4 then left=false end
  -- A small drift farther in the direction the head already leans. Do not pull it back through a held pose.
  if not from then return false end
  local sign=left and 1 or -1
  local turn=turned+sign*min(max(0,44-math.abs(turned)),9+17*s)
  local tilt=from[B.AT.neckSide] or 0
  local angles={neckTurn=turn,neckSide=tilt+clamp(sign*6-tilt,-6,6)}
  return B.Play(b,now,name,{angles=angles,base=from,lead=true,rise=act.rise or 1.55,hold=.32,fall=act.fall or 1.3,
   stiff=L.LED,give=.38+.28*s})
 elseif L.POSES[name] then
  local from=base()
  -- (A leg that is drawn up already pushes, one that lies straight is drawn up.)
  if from and (name=='heel' or name=='push') then local knee=from[B.AT[act.left==false and 'kneeR' or 'kneeL']] or 0 if name=='heel' and knee>58 then name='push' elseif name=='push' and knee<22 then name='heel' end end
  local right=act.left==false
  if name=='turns' and from then local turned=from[B.AT.neckTurn] or 0 if turned>6 then right=true elseif turned<-6 then right=false end end
  -- (Legs and a trunk are heavy, twice as heavy with some players: what is to be seen of them needs more than an arm does.)
  local heavy=L.HEAVY[name]
  return B.Play(b,now,name,{base=from,lead=from~=nil,stiff=heavy and 7 or L.LED,over=heavy or 1.4,give=act.give or .55+.6*s,rise=act.rise or act.slow and L.POSES[name].rise*act.slow,hold=act.hold,fall=act.fall or act.slow and L.POSES[name].fall*act.slow,mirror=right,shake=act.shake})
 end
 return nil
end

-- How it goes -----------------------------------------------------------------------------------------------------------
L.NONE={}
-- Who moves by muscles without a will, the dying and the dead: the nearest L.BODIES of them all, and of the dead the nearest L.DEADS; the
-- others lie there (who.over: nobody pulls at her joints). list: {who=, far=, dead=}, n of them. Asked ten times a second on each side.
L.BODIES,L.DEADS=6,4
-- Whoever has a place keeps it until somebody is a quarter nearer (L.KEEPS, of a distance squared), and it comes and goes within L.FADES seconds:
-- switched in the middle of a movement a pull is a jerk nobody meant.
L.KEEPS,L.FADES=.6,.2
local function nearer(a,b) return a.key<b.key end
function L.Rank(list,n)
 for i=#list,n+1,-1 do list[i]=nil end
 for i=1,n do local x=list[i] x.key=x.far*(x.who.over and 1 or L.KEEPS) end
 if n>L.DEADS then table.sort(list,nearer) end
 local all,dead,taken,laid=0,0,0,0
 for i=1,n do local x=list[i] if (x.who.place or 1)>0 then taken=taken+1 if x.dead then laid=laid+1 end end end
 for i=1,n do
  local x=list[i] local over=all>=L.BODIES or x.dead and dead>=L.DEADS
  if not over then
   all=all+1 if x.dead then dead=dead+1 end
   -- (Whoever comes in waits until somebody has let go.)
   if x.who.place==0 then if taken>=L.BODIES or x.dead and laid>=L.DEADS then over=true else taken=taken+1 if x.dead then laid=laid+1 end end end
  end
  x.who.over=over or nil
 end
 list.moving,list.dead=taken,laid
end
-- Somebody begins: at once where there is room, else with the next count. list: the one L.Rank has counted last.
function L.Takes(list,who,dead)
 if (list.moving or 0)>=L.BODIES or dead and (list.dead or 0)>=L.DEADS then who.over,who.place=true,0 return end
 list.moving=(list.moving or 0)+1 if dead then list.dead=(list.dead or 0)+1 end
end
-- How much of her muscles a place lets through now, 0 to 1. dt: since the last asking (a tick).
function L.Place(who,dt)
 local to=who.over and 0 or 1 local is=who.place or to
 if is~=to then is=to>is and min(1,is+dt/L.FADES) or max(0,is-dt/L.FADES) end
 who.place=is return is
end
-- A second deadly hit: what was still to come of it is over.
function L.End(m,now) local p=m.plan if not p or p.stage=='nerves' or p.stage=='still' then return end p.t2,p.t3,p.t4=min(p.t2,now),min(p.t3,now),now+.05 m.dieAt=p.t4 K.Drop(m) end
-- Each further hit takes its share of what is left of her, of both stages alike. (Within L.BURST seconds of the deadly one a tenth: the finger is still on the trigger.)
L.BURST=1.2
function L.Hurry(m,now,share)
 local p=m.plan if not p or p.stage=='nerves' or p.stage=='still' or p.t4<=now then return end
 share=clamp(share,0,.8) if now-p.at<L.BURST then share=share*.1 end
 if p.t3>now then p.t3=now+(p.t3-now)*(1-share) end p.t4=max(now+.05,now+(p.t4-now)*(1-share)) m.dieAt=p.t4
end
-- Struck again as hard as would end it, by the very burst that struck her down: that takes her will, not all that is left (out: the setting, seconds).
function L.Fells(m,now,out)
 local p=m.plan if not p or p.stage~='falls' and p.stage~='holds' then return end
 p.t2,p.t3=min(p.t2,now),now p.t4=now+max(1.2,out*rand(m,.3,.7)) m.dieAt=p.t4 K.Drop(m,'dying')
end
L.STANDS_FAR=95  -- units a second: who goes faster than this runs on
-- The end begins. sudden 0..1 (1: at once), seconds: how long she holds on in the middle. o, what is known of it:
--  part, bone   where (a name of B.PART, a bone of the carrier); by who did it; head: a bullet in the head; kind: 'fire', 'blast' ...
--  speed, leg   units a second along the ground, and which leg is behind ('L', 'R'); up: she stood; air, held, lies
--  driven       another engine has the fall: this begins when it lets go of her (L.Down)
--  runs, stiff  false: no steps, nothing of its own after a head shot; twitch 0..1.5: how much of the nerves
--  out          seconds she then lies there without a will of her own, about; gone: she has none from the first moment (a grenade close by)
function L.Begin(m,now,sudden,seconds,o)
 o=o or L.NONE
 sudden=clamp(sudden or 0,0,1) seconds=max(0,seconds or 7)
 local hard=1-sudden
 local left if o.part=='armR' or o.part=='legL' then left=true elseif o.part=='armL' or o.part=='legR' then left=false else left=chance(m,.5) end
 local p={at=now,stage='falls',part=o.part,bone=o.bone,by=o.by,kind=o.kind,left=left,driven=o.driven==true,twitch=clamp(o.twitch or 1,0,1.5),
  -- (One of three hardly does anything: that is what makes the others believable.)
  quiet=chance(m,.2),head=o.head==true and o.stiff~=false,recent={},looked={}}
 m.plan=p
 if p.head or o.gone then
  -- Her will ends at once: she is in the third stage, for a shorter time, and after a shot in the head her arms come up stiff.
  local out=max(0,o.out or 35) p.hard=0 p.size=min(1.3,p.twitch^.5)
  p.t1,p.t2,p.t3,p.t4=now,now,now,now+(out>0 and max(1.2,out*rand(m,.3,.7)) or rand(m,.02,.08)) p.stage='lets'
  K.SetState(m,now,'going') m.awake,m.fading=0,.7
  p.nerve=now+rand(m,5,8) if p.head and out>0 and p.twitch>0 and chance(m,.75) then p.stiffAt=now+rand(m,.7,1.4) end
  m.dieAt=p.t4
  return p
 end
 p.hard=hard p.size=min(1.3,p.twitch^.5)
 local t1=now
 if not p.driven and not o.held and not o.air and not o.lies then
  local speed=o.speed or 0
  if speed>L.STANDS_FAR and o.runs~=false then
   -- Two or three steps more, in her own step, each with less behind it, under a trunk that falls.
   local lasts=clamp(rand(m,.75,1.5)*min(1.15,speed/190)*(1-.4*sudden),.5,1.5)
   local step=clamp(.62-.0014*speed,.3,.55)
   local foot=o.leg=='R' and false or o.leg=='L' and true or o.leg==nil and chance(m,.5)
   local k,t=0,now+.02
   while t<now+lasts-.1 and k<4 do
    K.Do(m,t,{pose='stride',left=foot,give=.95*(1-.26*k),rise=step*.42,fall=step*.68,tag='dying'})
    foot=not foot k=k+1 t=t+step
   end
   p.steps=k t1=now+lasts*.8
  elseif o.up then
   local tone=rand(m,.4,1.2)*(1-.55*sudden)
   K.Do(m,now+.02,{pose='tone',s=.3+.22*hard,fall=tone,tag='dying'})
   p.tone=tone t1=now+tone*.45
  end
 end
 p.t1=t1
 p.t2=t1+rand(m,.5,1.5)*(.55+.45*hard)
 if not p.driven then L.Give(m,p,t1) end
 -- (How long she holds on: the setting is the middle; a hard blow and a gentle nature shorten it. Of 45 seconds it is 30 to 70, after a
 -- blast 16 to 35.)
 p.t3=p.t2+clamp(seconds*hard^.3*rand(m,.75,1.35)*(.85+.3*m.tough),0,seconds*1.7)
 -- (Then nothing is hers any more but breath and nerves: 20 to 55 of 35 seconds.)
 local out=max(0,o.out or 35)
 p.t4=p.t3+max(out>0 and 1.2 or .4,out*rand(m,.65,1.5)*(.7+.3*hard))
 m.dieAt=p.t4
 return p
end
-- Gives way: a hand to the wound, the other one for the ground, the head last.
function L.Give(m,p,t)
 -- (Burnt, she draws together instead of holding one place.)
 if p.kind=='fire' then K.Do(m,t+rand(m,.05,.3),{pose='curl',s=.7,tag='dying'})
 elseif p.part and p.hard>.15 then K.Do(m,t+rand(m,0,.12),{pose='press',part=p.part,left=p.left,s=.5+.4*p.hard,rise=.32,hold=rand(m,.7,1.5),fall=.8,tag='dying'}) end
 if p.hard>.1 then K.Do(m,t+rand(m,.04,.2),{pose='catch',left=not p.left,s=.4+.6*p.hard,tag='dying'}) end
 K.Do(m,t,{pose='headup',s=.3+.6*p.hard,hold=max(.2,p.t2-t),tag='dying'})
end
-- Another engine has let go of her: she is down.
-- left: the hand that was on the wound at that moment (true: the left one), nil: none. She goes on in the same moment.
function L.Down(m,now,left)
 local p=m.plan
 if not p or not p.driven then return end
 p.driven,p.handed,p.hand=false,true,left~=nil
 if left~=nil then p.left=left==true end
 if m.state=='dying' and now<p.at+6 then
  local by=now-p.t2 p.t2,p.t3,p.t4=p.t2+by,p.t3+by,p.t4+by m.dieAt=p.t4
 end
 if p.next then p.next=max(p.next,now+rand(m,.3,.9)) end
end

-- The side of her that lies on top, 'L' or 'R', while she lies on the other; nil: on her back or front.
function L.Upper(m) local u=m.upper or 0 return u>.45 and 'L' or u<-.45 and 'R' or nil end
-- How slowly: slower toward the end.
function L.Slow(m,k) return rand(m,.95,1.25)*(1+.45*k) end
-- What she still does while she holds on: with her body (L.BAG), and with her eyes meanwhile (L.EYES). weight(m,p,k,now),
-- play(m,p,now,k,s) -> seconds until the next at the earliest; k: how much of the time is gone, 0..1; s: how much strength is left.
L.BAG={
 -- (The hand stays there for some seconds, and the rest of her goes on meanwhile.)
 {id='press',weight=function(m,p,k,now) return (now<(p.pressed or 0) or p.kind=='fire') and 0 or (p.part and p.part~='head' and 2.2 or .5)*(m.prone and .3 or 1) end,play=function(m,p,now,k,s)
  -- (The hand that is there already stays there.)
  local there=p.hand and not p.pressed
  local rise,hold=there and rand(m,.15,.25) or rand(m,.6,1.05)*(1+.4*k),rand(m,1.2,3.4) p.pressed=now+rise+hold+.6
  -- (With the arm she does not lie on.)
  local up,at=L.Upper(m),p.part if up and not there and (at==nil or at=='belly' or at=='chest') then p.left=up=='L' end
  K.Do(m,now,{pose='press',part=p.part,left=p.left,s=s,rise=rise,hold=hold,fall=rand(m,.9,1.7),tag='dying'}) return 1 end},
 {id='heel',weight=function(m,p,k) return 1.7-.9*k end,play=function(m,p,now,k,s)
  local foot,up=nil,L.Upper(m) if p.part=='legL' then foot=false elseif p.part=='legR' then foot=true elseif up and chance(m,.85) then foot=up=='L' else foot=chance(m,.5) end
  local slow=L.Slow(m,k) K.Do(m,now,{pose='heel',left=foot,s=s,slow=slow,tag='dying'})
  -- (Sometimes it pushes, sometimes it only slides back.)
  if chance(m,.7) then K.Do(m,now+rand(m,1.2,1.6)*slow,{pose='push',left=foot,s=s*rand(m,.6,1),slow=slow,tag='dying'}) return 2.6*slow end return 1.8*slow end},
 {id='raise',weight=function(m,p,k,now) return k<.65 and not p.quiet and p.hard>.35 and (p.raises or 0)<3 and now>=(p.raiseAt or 0) and 1.7 or 0 end,play=function(m,p,now,k,s)
  p.raises=(p.raises or 0)+1 p.raiseAt=now+rand(m,9,17)
  -- (On her front she pushes herself up on her arms.)
  K.Do(m,now,{pose=m.prone and 'press_up' or 'raise',left=not p.left,s=s,mirror=chance(m,.5),slow=L.Slow(m,k),tag='dying'}) L.Says(m,p,now+.2,'strain') return 2.4 end},
 -- On her front she gets away a little: a hand reaches out, a knee comes up, the one draws, the other pushes; and with the other side.
 {id='crawl',weight=function(m,p,k,now) return m.prone and not p.quiet and k<.6 and p.hard>.3 and (p.crawls or 0)<2 and now>=(p.crawlAt or 0) and 2.4 or 0 end,play=function(m,p,now,k,s)
  p.crawls=(p.crawls or 0)+1
  local t,hand,slow=now,chance(m,.5),L.Slow(m,k) local n=k<.35 and 4 or k<.6 and 3 or 2
  for i=1,n do
   K.Do(m,t,{pose='reachout',left=hand,s=s,hold=.25,slow=.85*slow,tag='dying'}) K.Do(m,t+.15,{pose='heel',left=not hand,s=s,hold=.2,slow=.85*slow,tag='dying'})
   K.Do(m,t+1.15*slow,{pose='drag',left=hand,s=s,slow=.85*slow,tag='dying'}) K.Do(m,t+1.2*slow,{pose='push',left=not hand,s=s,slow=.85*slow,tag='dying'})
   t=t+2.1*slow hand=not hand
  end
  p.crawlAt=t+rand(m,10,18) p.clawAt=t+rand(m,5,9) L.Says(m,p,now+1.2*slow,'strain') return n*2.1*slow+.8 end},
 -- She draws her knees up and stays so.
 {id='huddle',weight=function(m,p,k,now) return now-p.t2>6 and not m.prone and (L.Upper(m) and 1 or .35) or 0 end,play=function(m,p,now,k,s)
  K.Do(m,now,{pose='huddle',left=chance(m,.5),s=s,hold=rand(m,2.5,6),slow=L.Slow(m,k),tag='dying'}) return 4.5 end},
 -- The hand comes off the wound and before her eyes; and goes back there.
 {id='looks',weight=function(m,p,k,now) return not m.prone and now-p.t2>7 and k<.85 and now>=(p.handAt or 0) and p.part and p.part~='head' and 1.3 or 0 end,play=function(m,p,now,k,s)
  p.handAt=now+rand(m,16,26)
  local slow=L.Slow(m,k) K.Do(m,now,{pose='handup',left=p.left,s=s,slow=slow,tag='dying'})
  K.Do(m,now+.7*slow,{look={bone=p.left and 'handL' or 'handR',kind='hand',interest=.8,key='hand'},seconds=1.5*slow,tag='dying'}) p.look=max(p.look or 0,now+3.2*slow)
  K.Do(m,now+3.3*slow,{pose='press',part=p.part,left=p.left,s=s,rise=rand(m,.8,1.2),hold=rand(m,2,4),fall=1.4,tag='dying'}) p.pressed=now+3.3*slow+4 return 4.6*slow end},
 -- A hand for whoever is with her.
 {id='foryou',weight=function(m,p,k,now) return p.near and not m.prone and now-p.t2>9 and now>=(p.youAt or 0) and 1.6 or 0 end,play=function(m,p,now,k,s)
  p.youAt=now+rand(m,13,22)
  local slow,left=L.Slow(m,k),not p.left K.Do(m,now,{look={ent=p.near,kind='player',interest=.8,key=p.near},seconds=3,tag='dying'}) p.look=max(p.look or 0,now+3.4)
  K.Do(m,now+.4,{pose='reachup',left=left,near='hand',s=s,slow=slow,tag='dying'}) K.Do(m,now+1.6*slow,{hands=left and {'spread','auto'} or {'auto','spread'},tag='dying'}) K.Do(m,now+3.6*slow,{hands={'auto','auto'},tag='dying'}) return 3.6*slow end},
 {id='reachout',weight=function(m,p,k,now) return m.prone and now>=(p.clawAt or 0) and 1.4*(1-.6*k) or 0 end,play=function(m,p,now,k,s)
  p.clawAt=now+rand(m,5,9)
  local hand=chance(m,.5) K.Do(m,now,{pose='reachout',left=hand,s=s,slow=L.Slow(m,k),tag='dying'}) K.Do(m,now+rand(m,1.2,1.7),{hands=hand and {'fist','auto'} or {'auto','fist'},tag='dying'}) K.Do(m,now+rand(m,2.6,3.2),{hands={'auto','auto'},tag='dying'}) return 2.6 end},
 {id='grasp',weight=function(m,p,k) return 1.1 end,play=function(m,p,now,k,s)
  local hand=not p.left if chance(m,.35) then hand=not hand end
  K.Do(m,now,{pose='grasp',left=hand,s=s,hands=hand and {'fist','auto'} or {'auto','fist'},tag='dying'}) K.Do(m,now+rand(m,1.2,2),{hands={'auto','auto'},tag='dying'}) return 1.6 end},
 -- (The head and a shoulder to the other side, slowly.)
 {id='turns',weight=function(m,p,k) return .7 end,play=function(m,p,now,k,s)
  p.other=not p.other K.Do(m,now,{pose='turns',left=p.other,s=s,slow=L.Slow(m,k),tag='dying'}) return 1.8 end},
 {id='rests',again=true,weight=function(m,p,k,now) return .1+.3*k+(p.quiet and 1.2 or 0)+(now-p.t2>14 and .4 or 0) end,play=function(m,p,now) return rand(m,.8,1.8)*L.Pace(now-p.t2) end},
}
-- The longer she lies there the more time there is between two things: as many as somebody does who fights for the first twelve seconds, then
-- fewer and fewer.
function L.Pace(t) return t<14 and 1 or min(2,1+(t-14)*.03) end
-- What one hears of her while she holds on: few and quiet, and quieter with time; nothing twice in a row. moment nil: whatever fits.
L.WORDS={{'tired',1},{'sigh',.8},{'shiver',.45},{'cough',.7},{'fear',.6}}
function L.Says(m,p,at,moment)
 local t=at-p.t2 if at<(p.sayAt or 0) and moment~='strain' or at<(p.sayAt or 0)-1.4 or p.t3-at<1.2 then return end
 if not moment then
  local all=0 for _,w in ipairs(L.WORDS) do local v=w[1]~=p.said and w[2] or 0
   if w[1]=='cough' and ((p.coughs or 0)>=2 or p.part~='chest' and p.part~='belly') or w[1]=='fear' and (p.feared or t>15 or m.tough>.75) then v=0 end w.w=v all=all+v end
  local x=rand(m,all) for _,w in ipairs(L.WORDS) do if x<w.w then moment=w[1] break end x=x-w.w end
 end
 if not moment or moment==p.said then return end
 if moment=='cough' then p.coughs=(p.coughs or 0)+1 elseif moment=='fear' then p.feared=true end
 local k=clamp(t/max(1,p.t3-p.t2),0,1)
 K.Do(m,at,{v=moment,vs=moment=='cough' and .25 or .5-.35*k,ev=moment=='cough' and 'cough' or nil,s=.3,tag='dying'})
 p.said=moment p.sayAt=at+(t<12 and rand(m,3,5) or t<35 and rand(m,6,10) or rand(m,10,16))
end
L.BIG={press=true,heel=true,raise=true,reachout=true,crawl=true,huddle=true,looks=true,foryou=true}
-- And what goes on in her all the while: a breath one sees in the ribs, the head that rolls a little, a forearm, fingers. angles: from
-- where she lies there and back again, for the left side.
L.SMALL={
 {id='breath',share=42,angles={chest=-8,lumbar=-6,neck=-6,outL=5,outR=5},rise=.75,fall=1.15},
 {id='head',share=26,angles={neckTurn=19,neckSide=6,neck=-3},rise=.8,fall=1.2},
 {id='fore',share=18,angles={elbowL=17,wristL=16,rotL=-6},rise=.55,fall=.9},
 {id='fingers',share=14,hands=true},
}
SMALL={} for _,x in ipairs(L.SMALL) do SMALL[x.id]=x end
local function small(m,p,now,k)
 local at,x=rand(m,100),L.SMALL[1] for _,one in ipairs(L.SMALL) do if at<one.share then x=one break end at=at-one.share end
 if x.id==p.small and x.id~='breath' then x=L.SMALL[1] end p.small=x.id
 local left=chance(m,.5)
 if x.hands then K.Do(m,now,{hands=left and {'fist','auto'} or {'auto','fist'},tag='dying'}) K.Do(m,now+rand(m,.7,1.4),{hands={'auto','auto'},tag='dying'})
 else K.Do(m,now,{pose='small',small=x.id,left=left,s=1-.35*k,slow=L.Slow(m,k),tag='dying'}) end
 p.smallAt=now+rand(m,1,1.9)*(1+.7*k)*(.6+.4*L.Pace(now-p.t2))
end
L.EYES={
 {id='who',weight=function(m,p,k) return p.by~=nil and .9 or 0 end,play=function(m,p,now,k)
  K.Do(m,now,{look={ent=p.by,kind='player',interest=.7,key=p.by},seconds=rand(m,1.4,3),tag='dying'}) return 1.4 end},
 -- (Whoever is with her, for longer; the first time she finds them one hears it.)
 {id='near',weight=function(m,p,k) return p.near and 1.5 or 0 end,play=function(m,p,now,k)
  K.Do(m,now,{look={ent=p.near,kind='player',interest=.8,key=p.near},seconds=rand(m,2.4,5),tag='dying'})
  if not p.found and now-p.t2>3 then p.found=true if now>=(p.sayAt or 0)-1.5 then K.Do(m,now+rand(m,.4,.8),{v='oh',vs=.2,tag='dying'}) p.said='oh' p.sayAt=now+rand(m,5,8) end end return 2 end},
 -- (The wound; and her eyes fall shut for a while and open again.)
 {id='wound',weight=function(m,p,k) return p.bone and p.part~='head' and .6*(1-k) or 0 end,play=function(m,p,now,k) K.Do(m,now,{look={bone=p.bone,kind='wound',interest=.6,key='wound'},seconds=rand(m,1,1.8),tag='dying'}) return 1.4 end},
 {id='shuts',weight=function(m,p,k) return .15+.7*k end,play=function(m,p,now,k) K.Do(m,now,{ev='blink',s=1,finds=nil,tag='dying'}) return 1.2 end},
 {id='friend',weight=function(m,p,k) return .6 end,play=function(m,p,now,k) K.Do(m,now,{finds='friend',seconds=rand(m,1.6,3.2),tag='dying'}) return 1.4 end},
 {id='sky',weight=function(m,p,k) return .2+.6*k end,play=function(m,p,now,k) K.Do(m,now,{finds='sky',seconds=rand(m,1.8,3.5),tag='dying'}) return 1.6 end},
}
local function pick(m,p,k,now,bag,recent)
 local all=0
 for _,a in ipairs(bag) do
  local w=a.weight(m,p,k,now)
  if bag==L.BAG and p.dull and not L.BIG[a.id] then w=w*.12 end
  if a.once and p[a.id] then w=0 end
  if not a.again then for i,id in ipairs(recent) do if id==a.id then w=i==1 and 0 or w*.35 end end end
  a.w=w all=all+w
 end
 local at=rand(m,all)
 for _,a in ipairs(bag) do if at<a.w then return a end at=at-a.w end
 return bag[#bag]
end
-- How far she is. m.fading 0..1: how much of her is gone, for the natives' breath, look and lids (life_model.lua sends it).
-- The stages others ask for (Life.Stage): 1 living, 2 down: struck deadly and still herself, 3 out: nothing of her own will any more, only breath and
-- nerves; so is somebody unconscious under water; 4 dead.
function L.Stage(m)
 local s=m.state
 return s=='dead' and 4 or (s=='going' or s=='out' and m.water~=nil and m.water.gone~=nil) and 3 or s=='dying' and 2 or 1
end
-- A motion begins close to the injury when that side is free. Pressure on the lower side takes precedence.
local function sideFor(m,p)
 local top=L.Upper(m)
 if top then return top=='L' end
 if p.part and chance(m,.74) then
  if p.part=='legL' or p.part=='armL' then return true end
  if p.part=='legR' or p.part=='armR' then return false end
 end
 return chance(m,.5)
end
-- The last voluntary movement and the first motion without intent share a clock. The clock changes
-- the motion only. It never extends a stage, even if another hit shortens that stage while we watch.
local function smooth(k) k=clamp(k,0,1) return k*k*(3-2*k) end
local function letGo(m,now,duration,held,tag)
 local p=m.plan or L.NONE
 local left=sideFor(m,p)
 local style=rand(m)
 local leg=p.part=='legL' or p.part=='legR'
 local arm=p.part=='armL' or p.part=='armR'
 local heel=leg and .75 or arm and .08 or .34
 style=style<heel and 'heel' or style<heel+(1-heel)*.45 and 'wrist' or 'elbow'
 local phase={at=now,span=duration,awake=m.awake,look=m.look,interest=m.look and m.look.interest or 0,
  left=left,style=style,held=held}
 local first=duration*rand(m,.07,.15)
 local hand=style=='elbow' and 'fist' or style=='wrist' and 'spread' or 'rest'
 if held then hand='limp' end
 K.Do(m,now+first,{ev='blink',s=rand(m,.45,.9),pose=held and 'slack' or 'releasepose',style=style,
  hands=left and {hand,'auto'} or {'auto',hand},left=left,prone=m.prone,rise=duration*.42,fall=duration*.53,tag=tag})
 K.Do(m,now+duration*rand(m,.46,.58),{hands=left and {'limp','rest'} or {'rest','limp'},tag=tag})
 -- As the gaze slips away, the same releasing limb can catch once. No new reach, grip or voice.
 if not held and duration>2 and (p.twitch or 0)>0 and chance(m,p.quiet and .54 or .88) then
  local c=L.CHAIN[style=='heel' and 'foot' or style=='elbow' and 'fore' or 'hand']
  local size=rand(m,4.5,8)*p.size
  K.Do(m,now+duration*rand(m,.63,.78),{pose='nerve',ev=c.shows and 'nerve' or nil,shows=c.shows,
   chain=c.id,left=left,s=size/18,deg=size*c.size,rise=.13,hold=.08,fall=.36,tag=tag,autoPulse=true})
 end
 return phase
end
local function fade(m,phase,k,final)
 m.awake=min(m.awake,phase.awake+(final-phase.awake)*smooth(k))
 if m.look then
  if k>=.68 or phase.look~=m.look then K.LookAway(m,m.at,.7)
  else m.look.interest=phase.interest*(1-smooth(k/.68)) end
 end
end
local function settle(m,now,phase,span,tag)
 K.Do(m,now,{pose='slack',fall=min(.92,span*.64),ev='faint',s=phase and .56 or .34,hands={'limp','limp'},tag=tag})
 if phase and not phase.held and span>=1.1 then
  K.Do(m,now+rand(m,.14,.36),{pose='roll',left=phase.left,s=rand(m,.22,.67),rise=min(span*.58,1.6),fall=min(1.35,span*.44),tag=tag})
 end
end
-- Temporary loss of consciousness gets its own clock. The drowning controller owns the same state in water.
function L.Faint(m,now,strength)
 local duration=min((m.outTill-now)*.45,rand(m,2.05,3.10)*(1.12-.23*strength))
 m.faint=letGo(m,now,duration,m.f and m.f.held,'faint')
end
function L.FaintStep(m,now,f)
 local p=m.faint
 local k=(now-p.at)/p.span
 fade(m,p,k,0)
 if k>=.78 and not p.settled then
  p.settled=true
  if now<m.outTill then
   settle(m,now,p,min(2.2,m.outTill-now),'faint')
   p.nerve=max(now+rand(m,.9,1.65),p.at+p.span+.12)
  end
 end
 if p.nerve and now>=p.nerve and m.outTill-now>1.6 then
  local amount=clamp(f.twitch or 1,0,1.5)
  local age=clamp((now-p.at-p.span)/max(1,m.outTill-p.at-p.span),0,1)
  local finish=now
  if amount>0 and not f.held then
   finish=L.Nerve(m,p,now,rand(m,7,10)*(1-.53*age)*amount^.5,'faint',age,m.outTill)
  end
  p.nerve=max(finish+.8,now+rand(m,1.75,3.25)*(1+1.2*age)/max(.5,amount)^.5)
 end
end

local function stiffens(m,p,now)
 local lasts=rand(m,2,5)
 K.Do(m,now,{pose=chance(m,.6) and 'fence' or 'stiff',ev='stiff',left=chance(m,.5),s=clamp(lasts/5,0,1),give=rand(m,.7,.95)*min(1,p.size),rise=rand(m,.45,.9),hold=lasts*.45,fall=lasts*.45,shake=1.7*p.size,tag='nerve'})
 if p.nerve then p.nerve=max(p.nerve,now+lasts+rand(m,1,3)) end
 return lasts
end
function L.Step(m,now)
 local p=m.plan if not p then return end
 -- (After a shot in the head her arms come up stiff, once she is down.)
 if p.stiffAt then
  if p.driven and now<p.at+4 then p.stiffAt=max(p.stiffAt,now+.4)
  elseif now>=p.stiffAt then
   if now-p.stiffAt<=.65 and not (m.f and (m.f.held or m.f.twitch==0)) then stiffens(m,p,now) end
   p.stiffAt=nil
  end
 end
 if p.stage=='falls' then
  m.awake,m.fading=1,.1
  if p.driven and now<p.at+4 then return end
  if now>=p.t2 then
   p.stage='holds' p.act=now+(p.handed and 0 or rand(m,.1,.5)) p.look=now+rand(m,1.6,3) p.smallAt=now+rand(m,.8,1.4) p.sayAt=now+rand(m,2.6,3.6)
   p.releaseFor=rand(m,3.55,4.35)+.8*(1-m.tempo)
   -- Her eyes find whoever did it, most times.
   if p.by~=nil and p.t3-p.t2>1 and chance(m,.7) then K.Do(m,now+rand(m,.1,.5),{look={ent=p.by,kind='player',interest=.7,key=p.by},seconds=rand(m,1.4,2.6),tag='dying'}) p.looked[1]='who' end
  end
 end
 if p.stage=='holds' then
  local k,t=clamp((now-p.t2)/max(.1,p.t3-p.t2),0,1),now-p.t2
  m.fading=.12+.56*k
  local left=p.t3-now
  if not p.release and left>.7 and left<=min((p.t3-p.t2)*.23,p.releaseFor or 4) then
   -- A reach scheduled several seconds ahead must not come back after the fingers have let go.
   K.Drop(m,'dying') K.Drop(m,'hit') K.Drop(m,'land') K.Drop(m,'cry')
   p.release=letGo(m,now,left,m.f and m.f.held,'lets')
  end
  if p.release then
   fade(m,p.release,1-left/p.release.span,.2)
  else
   m.awake=1-.2*k
   -- Once the fall is over, a conscious character with a face pressed to the floor
   -- can make one effort to breathe to the side. No seeking the camera, no retry loop.
   local f=m.f
   if not p.turned and f and f.faceDown and not f.held and (f.water or 0)==0 and t>1 and left>5 then
    if not p.cheekAt then p.cheekAt=now+.48+.38*(1-m.tempo)
    elseif now>=p.cheekAt then
     p.turned=true
     local upper=L.Upper(m)
     K.Do(m,now,{pose='cheek',prone=true,left=upper=='L' or not upper and p.left,tag='dying'})
     p.workAt,p.work=now,.66
     p.act=max(p.act or 0,now+1.45)
    end
   else p.cheekAt=nil end
   if p.smallAt and now>=p.smallAt and left>.6 then small(m,p,now,k) end
   if p.sayAt and now>=p.sayAt and left>1.5 then L.Says(m,p,now+rand(m,.05,.4)) if now>=p.sayAt then p.sayAt=now+2 end end
  end
  if now>=p.t3 then
   p.stage='lets' p.act,p.look=nil,nil
   -- Hits can shorten the clock abruptly. Use what is left of the second stage exactly once.
   K.Drop(m) K.SetState(m,now,'going') K.LookAway(m,now,1e6)
   p.awake=m.awake
   if p.t4-now>.45 then settle(m,now,p.release,min(2.7,p.t4-now),'lets') end
   p.release=nil p.nerve=now+rand(m,1.45,2.25)
  elseif p.release then
   -- No new voluntary acts once this transition has started.
   return
  elseif p.look and now>=p.look and p.t3-now>.8 then
   local a=pick(m,p,k,now,L.EYES,p.looked) table.insert(p.looked,1,a.id) p.looked[3]=nil
   a.play(m,p,now,k) p.look=max(p.look,now+rand(m,1.8,3.4)*(1+.6*k)*(.7+.3*L.Pace(t)))
  elseif p.act and now>=p.act and p.t3-now>.8 then
   -- (The first thing she does is a hand to the wound, most times.)
   -- (What one sees from some metres away comes every six seconds at least: she is not dead yet.)
   p.dull=now-(p.bigAt or p.t2)>6
   local a=not p.first and p.handed and (p.hand and p.kind~='fire' and L.BAG[1] or L.BAG[2]) or not p.first and p.part and p.part~='head' and p.kind~='fire' and not m.prone and chance(m,.8) and L.BAG[1] or pick(m,p,k,now,L.BAG,p.recent) p.first=true
   if not a.again then table.insert(p.recent,1,a.id) p.recent[4]=nil end
   p[a.id]=true
   local effort=(1-.35*k)*(.6+.4*p.hard)*(p.quiet and .75 or 1)
   if L.BIG[a.id] then
    -- Tie the next breath and brow movement to the effort of this particular gesture.
    p.bigAt,p.workAt=now,now
    p.work=effort*((a.id=='raise' or a.id=='crawl') and 1 or a.id=='looks' and .5 or .74)
   end
   local takes=a.play(m,p,now,k,effort)
   p.act=now+max(takes*.6,rand(m,.35,1.1)*(1+1.1*k)*(p.quiet and 1.8 or 1)*L.Pace(t))
  end
 end
 if p.stage=='lets' then
  local k=clamp((now-p.t3)/max(.1,p.t4-p.t3),0,1)
  m.awake,m.fading=(p.awake or 0)*(1-smooth((now-p.t3)/min(1.45,max(.1,p.t4-p.t3)))),.7+.3*k
  if m.look then K.LookAway(m,now,1e6) end
  if p.twitch>0 and p.nerve and now>=p.nerve and p.t4-now>1.6 then
   local finish=now
   if not (m.f and (m.f.held or m.f.twitch==0)) then
    local deg=rand(m,10,14)*p.size*(1-.59*k)*(p.quiet and .82 or 1)
    finish=L.Nerve(m,p,now,deg,'lets',k,p.t4)
   end
   -- A short train before long pauses, with more time between them as breathing slows.
   local gap=rand(m,1.42,2.55)*(1+2.35*k)*(1.2-.4*m.tempo)/max(.5,p.twitch)^.5
   p.nerve=max(finish+.82,now+gap)
  end
 end
 if now>=p.t4 and (p.head and p.t4-p.t3<1 or not (p.driven and now<p.at+4)) then L.Die(m,now) end
end
-- She is dead: the long breath out, and what her nerves will still do.
function L.Die(m,now)
 local p=m.plan
 K.SetState(m,now,'dead') m.awake,m.fading=0,1
 K.Drop(m) K.LookAway(m,now,1e6)
 p.stage='nerves' p.diedAt=now p.release=nil
 local last=p.head and p.t4-p.t3<1 and {ev='death',s=.25} or {ev='death',s=p.head and .3 or .35+.4*m.pain,v='last',vs=p.head and .35 or .5}
 -- An interruption can end an earlier reach before the scheduled hand release.
 last.hands={'limp','limp'} K.Do(m,now,last)
 p.size=min(1.3,p.twitch^.5) p.nerve=nil p.done=0
 p.count=floor(rand(m,p.head and 8 or 14,p.head and 13 or 21)*p.twitch+.5)
 -- The time of the last movement is decided once. The strength of a pulse and the
 -- pause before the next both depend on the remaining share of that same train.
 -- Someone who has already spent a long time unconscious gets a quieter, less
 -- front-loaded ending. Avoid starting a second vigorous train at the final breath.
 p.spent=clamp((now-p.t3-5)/19,0,1)
 p.firstAt=now+rand(m,.78,1.65)+.3*p.spent p.next=p.count==0 and now or p.firstAt
 p.ends=now+rand(m,p.head and 36 or 58,p.head and 56 or 82)*min(1.2,.25+.75*p.twitch)
 p.seen=min(p.count,1+floor(rand(m,3)))
 p.rhythm=rand(m,2.22,2.72)-.86*p.spent p.tail=rand(m,.21,.33)+.08*p.spent
 if p.count>8 and chance(m,.34) then p.stretch=floor(p.count*rand(m,.38,.59)) end
 -- (Without a third stage they come up now.)
 if p.head and p.t4-p.t3<1 and p.count>0 and chance(m,.75) then p.stiff=true p.next=now+rand(m,.8,1.5) end
end

-- Sometimes one joint alone, sometimes a pulse down the arm into the fingers or
-- from a calf to a foot. Keep the second movement weaker than the first even
-- when a later joint would usually travel farther.
local SEQUENCES={
 {'fingers'},{'hand','fingers'},{'fore','hand'},{'lid'},{'foot','foot'},
 {'calf','foot'},{'fingers','fore','fingers'},{'foot'},{'hand'},{'lid','fingers'},
}
local function freeSide(c,stuck,left,now)
 if not stuck then return c,left end
 for limb,ends in pairs(stuck) do if ends~=true and now>=ends then stuck[limb]=nil end end
 local limb=(c.id=='hand' or c.id=='fore' or c.id=='arm' or c.id=='fingers') and 'arm' or (c.id=='foot' or c.id=='calf') and 'leg'
 if not limb then return c,left end
 if stuck[limb..(left and 'L' or 'R')] then left=not left end
 if not stuck[limb..(left and 'L' or 'R')] then return c,left end
 local other=limb=='arm' and 'leg' or 'arm'
 if stuck[other..(left and 'L' or 'R')] then left=not left end
 if stuck[other..(left and 'L' or 'R')] then return L.CHAIN.lid,left end
 return L.CHAIN[other=='arm' and 'hand' or 'foot'],left
end
local function pulse(m,c,left,at,start,deg,tag,near,slow,again)
 slow=slow*(c.slow or 1)
 local rise=min(.19,rand(m,.08,.12)*slow)
 local fall=min(.55,rand(m,.24,.36)*slow)
 local hold=rand(m,.04,.09)
 -- Let this joint relax part way before a quick echo. The last pulse has a longer release.
 if again then rise=min(.11,rise) hold=min(.05,hold) fall=min(.22,fall) end
 K.Do(m,at,{pose=c.angles and 'nerve' or nil,chain=c.id,left=left,near=near,deg=deg,
  rise=rise,hold=hold,fall=fall,burst=start,autoPulse=true,tag=tag,
  ev=c.shows and 'nerve' or nil,shows=c.shows,s=clamp(deg/((c.size or 1)*18),.055,1)})
 return rise+fall+.09
end
-- Return the start of the last pulse so a second group cannot trample the first.
function L.Nerve(m,p,now,deg,tag,age,deadline)
 if m.last.hit and now-m.last.hit<1.05 then return now end
 age=age or 0
 local pick_=1+floor(rand(m,#SEQUENCES))
 if age<.6 and chance(m,.62) then
  if p.part=='armL' or p.part=='armR' then pick_=chance(m,.5) and 2 or 3
  elseif p.part=='legL' or p.part=='legR' then pick_=chance(m,.5) and 5 or 6 end
 elseif age>.7 and chance(m,.72) then pick_=chance(m,.55) and 1 or 8 end
 if pick_==p.pattern then pick_=pick_%#SEQUENCES+1 end
 p.pattern=pick_
 local seq=SEQUENCES[pick_]
 local left=sideFor(m,p)
 local t,finish,previous=now,now
 for i,id in ipairs(seq) do
  if deadline and t>deadline-.96 then break end
  local c,side=freeSide(L.CHAIN[id],p.stuck,left,now)
  local travel=deg*(c.size or 1)
  if previous then travel=min(travel,.85*previous) end
  local lasts=pulse(m,c,side,t,now,travel,tag or 'nerve',nil,rand(m,.94,1.12)*(1+.15*age))
  p.last,previous,finish=c,travel,t
  if i<#seq then
   t=t+(seq[i+1]=='fingers' and rand(m,.27,.47) or lasts+rand(m,.10,.22))
   deg=deg*rand(m,.55,.79)
  end
 end
 return finish
end

-- One short cluster after the last exhale. Early ones can run through a limb with
-- a second or third, smaller echo. The last ones involve only a hand, foot or lid.
local function twitch(m,p,now,n)
 local progress=(n-1)/max(1,p.count-1)
 local seen=n==p.seen
 local c
 if seen then c=L.CHAIN[chance(m,.6) and 'hand' or 'foot']
 elseif n==p.count then c=L.CHAIN[chance(m,.62) and 'fingers' or 'foot']
 elseif progress>.72 then
  local x=rand(m)
  c=L.CHAIN[x<.34 and 'hand' or x<.67 and 'foot' or x<.87 and 'fingers' or 'lid']
 elseif progress<.5 and chance(m,.55) and (p.part=='armL' or p.part=='armR' or p.part=='legL' or p.part=='legR') then
  local arm=p.part=='armL' or p.part=='armR'
  c=L.CHAIN[arm and (chance(m,.5) and 'fore' or 'hand') or (chance(m,.5) and 'calf' or 'foot')]
 else
  local at=rand(m,100)
  for _,x in ipairs(L.CHAINS) do if at<x.share then c=x break end at=at-x.share end
  c=c or L.CHAIN.hand
 end
 if not seen and n<p.count and c==p.last then c=L.CHAIN[c.id=='foot' and 'hand' or 'foot'] end
 local left
 c,left=freeSide(c,p.stuck,sideFor(m,p),now) p.last=c
 local energy=(p.tail+(1-p.tail)*(1-progress)^1.58)*(1-.31*p.spent)
 local deg=rand(m,9,13.25)*p.size*energy*(c.size or 1)*(p.quiet and .85 or 1)
 local u=rand(m)-.23*p.spent
 local times=progress>.7 and 1 or u<.35+.58*progress and 1 or u<.82+.25*progress and 2 or 3
 local t=now
 local near=seen and (c.id=='hand' or c.id=='foot') and c.id or nil
 for i=1,times do
  pulse(m,c,left,t,now,deg,'nerve',near,1+.15*progress,i<times)
  if i<times then t=t+rand(m,.30,.35) deg=deg*rand(m,.59,.75) end
 end
 return t
end

-- Absolute deadlines keep the original envelope if the simulation misses a turn.
local function beat(p,n,jitter)
 if n<=1 then return p.firstAt end
 if n>=p.count then return p.ends end
 local phase=(n-1+jitter)/(p.count-1)
 -- Reserve a little extra silence before the last isolated finger or foot motion.
 local gap=1-.035*smooth((phase-.6)/.24)
 return p.firstAt+(p.ends-p.firstAt)*(.09*phase+.91*phase^p.rhythm)*gap
end
-- When a body is held or frozen the clock still passes. Discard missed movements
-- so setting it down never starts another burst. A real impact has its own layer.
function L.Nerves(m,now,held)
 local p=m.plan if not p or p.stage~='nerves' then return nil end
 if now<p.next then return p.next end
 if p.done>=p.count or now>p.ends+.5 then
  K.Drop(m,'nerve')
  p.stage='still' p.stillAt=now p.next=nil
  return nil
 end
 if p.driven and now<p.at+4 then p.next=now+.3 return p.next end
 if p.stiff then
  p.stiff=nil
  if not held and now<p.next+.6 then
   p.next=now+stiffens(m,p,now)+rand(m,.8,2)
   return p.next
  end
 end
 local n=p.done+1
 if now-p.next>1 then
  while n<p.count and beat(p,n+1,0)<=now do n=n+1 end
 end
 p.done=n
 local finish=now
 if not held and not (m.last.hit and now-m.last.hit<1.05) then
  local chain,left
  if n==p.stretch and p.ends-now>7 then chain,left=freeSide(L.CHAIN.calf,p.stuck,sideFor(m,p),now) end
  if chain==L.CHAIN.calf then
   local rise,hold,fall=rand(m,.9,1.4),rand(m,.18,.44),rand(m,.82,1.3)
   K.Do(m,now,{pose='stretch',left=left,s=rand(m,.32,.59)*min(1,p.size),rise=rise,hold=hold,fall=fall,tag='nerve',autoPulse=true})
   finish=now+rise+hold+fall
  else finish=twitch(m,p,now,n) end
 end
 if n>=p.count then p.next=finish+1.45
 else p.next=max(finish+.69,beat(p,n+1,rand(m,-.2,.2))) end
 return p.next
end
-- What a blow still does to somebody who does not feel it any more, 0..1: whole for half a minute after the last breath, gone after a
-- minute and a half; then there is only the push. Somebody unconscious has all of it.
function L.Reflex(m,now)
 if m.state=='out' or m.state=='asleep' or m.state=='going' then return .8 end
 if m.state~='dead' then return 0 end
 return clamp(1-(now-m.stateAt-30)/60,0,1)
end
return L
