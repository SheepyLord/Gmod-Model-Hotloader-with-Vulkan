-- Life and feelings, this screen's half (life.lua says how the parts fit together): what the server says of a character goes to
-- the natives (life.hpp), which make breath, blinks, looks, faces, hands and lips of it on their own threads. Ten times a
-- second the networked numbers of the characters whose world is here are compared with what the natives were told; only a
-- change costs a call. What happens (Life.NET) goes through at once. The finger controllers sample only their own cues.
--
-- A corpse that only this game has (its index is below zero) the server cannot speak for: it keeps a mind of its own here
-- for its last seconds.
local Life=mmdhl.life
local K,B,L,Voice=Life.model,Life.body,Life.last,Life.voice
local native=mmdhl.native
local number=Life.Number
local min,max,clamp=math.min,math.max,math.Clamp
Life.WATCH=.1
local here={}  -- entity -> {ent=, instance=, on=, who=, a=, b=, look=, kind=, ...}
Life.here=here
function Life.Available() return native~=nil and native.SetLife~=nil end
-- (What newer natives know: how far somebody is who dies, a breath that is held. Asked by trying, once: one name they do not know
-- makes them refuse a whole call, and she would have no feelings at all.)
local NEWER,knows={fading=true,held=true},nil
local function newer(r) if knows==nil then knows=native.LifeMood(r.instance,'fading',0)==true and native.LifeMood(r.instance,'held',0)==true end return knows end
function Life.Showing() return Life.active==true and Life.Available() and number('show')~=0 end

-- What the layer may use of each kind of body when a tool holds nothing (posed by one: nothing moves by itself), as sums of
-- native.LifeParts.
local MOOD,LIDS,EYES,HEAD,CHEST,BREATH,HANDS,MOUTH,SHIVER=1,2,4,8,16,32,64,128,256
local involuntary=MOOD+LIDS+EYES+BREATH+HANDS+MOUTH
local PARTS={living=511,limp=511-CHEST,driven=511-CHEST,dead=involuntary,out=involuntary,dance=BREATH,posed=0}
local function has(sum,part) return math.floor(sum/part)%2==1 end
local function partsFor(kind,face,eyes,own,locked)
 local p=PARTS[kind] or 511
 if locked then
  -- A snapshot owns even the closed eyelids and a resting jaw. Breathing and hands can carry on.
  for _,bit in ipairs({MOOD,LIDS,EYES,MOUTH}) do if has(p,bit) then p=p-bit end end
 end
 -- A player's head goes where the player looks.
 if own and has(p,HEAD) then p=p-HEAD end
 -- A face somebody posed stays as it is: she blinks, and her lips still speak.
 if face and has(p,MOOD) then p=p-MOOD end
 if eyes then if has(p,EYES) then p=p-EYES end if has(p,HEAD) then p=p-HEAD end end
 return p
end
local moods,args={},{}
-- The feelings that changed, in one call.
local function feel(r,all)
 local n,told=0,r.moods or {} r.moods=told
 newer(r)
 for i=1,#K.MOODS do
  local name=K.MOODS[i] local v=moods[name] or 0
  if (all or told[name]~=v) and (knows or not NEWER[name]) then told[name]=v args[n+1],args[n+2]=name,v n=n+2 end
 end
 if n>0 then native.LifeMood(r.instance,unpack(args,1,n)) end
end
local function gaze(r,ent)
 local v=ent:GetNW2Int(Life.LOOK,0)
 if v==r.look then return end
 r.look=v
 local what,index,interest=K.UnpackLook(v)
 if what==1 then
  local target=Entity(index)
  local offset=IsValid(target) and target.EyePos and not mmdhl.IsMMD(target) and target:EyePos()-target:GetPos() or nil
  native.LifeGaze(r.instance,index,interest,0,offset)
 elseif what==2 then native.LifeGazeSelf(r.instance,index,interest,0)
 elseif what==3 then native.LifeGaze(r.instance,ent:GetNW2Vector(Life.AT,ent:GetPos()),interest,0)
 else native.LifeGaze(r.instance,nil,0,0) end
end
local function stop(r)
 if r.on and native.SetLife then native.SetLife(r.instance,false) end
 r.on=nil r.a,r.b,r.look,r.kind,r.moods,r.grips=nil,nil,nil,nil,nil,nil
 r.cues,r.left,r.right=nil,nil,nil
 if r.breathes and IsValid(r.ent) and istable(RTXWater) and RTXWater.OwnBreath then RTXWater.OwnBreath(r.ent,false) end r.breathes=nil
 if Voice then Voice.Hush(r) end
end
local traits={}
local function begin(r,seed,temper,voice)
 r.has=native.SetLife(r.instance,true,seed)
 if not r.has then r.failed=true return false end
 r.on=true r.seed,r.temper,r.voiceAt=seed,temper,voice
 r.cues,r.left,r.right=nil,nil,nil
 K.Traits(temper,seed,traits)
 native.LifeTemper(r.instance,'lively',traits.lively,'timid',traits.timid,'tempo',traits.tempo)
 if Voice then Voice.Dress(r,voice) end
 return true
end
-- Her hands: what is asked of them, and where nothing is, what she holds. ('leave': that hand is another's; the natives take
-- false for it.)
local function hold(r,left,right)
 local own=K.GRIPS[r.grips or 0] or K.GRIPS[0]
 if left==nil or left=='auto' then left=own[1] end if right==nil or right=='auto' then right=own[2] end
 r.left,r.right=left,right
 native.LifeHands(r.instance,left~='leave' and left,right~='leave' and right)
end
-- A rig's fingers have exactly one writer. When a Lua hand controller owns them, its bone angles
-- quite rightly look like a manual pose to the native layer. Give that controller the same event as
-- a change of target, before its joint stops and contact checks. No extra Think hook or net message.
local curves={
 -- seconds to curl, hold and relax, then the strength of a smaller return movement.
 hit={.09,.06,.54,.34},land={.09,.07,.52,-.26},press={.16,.13,.55,0},
 nerve={.08,.03,.37,.36},stiff={.19,.4,1.2,0},faint={.26,.18,1.14,-.50},death={.27,.24,1.58,-.48},
 fist={.28,.86,.62,0},spread={.23,.74,.57,0},limp={.34,.22,1.2,0}
}
local function cueHand(r,side,kind,at,seed,gain,one)
 local cues=r.cues or {} r.cues=cues
 local c=cues[side]
 -- A volley reinforces one motion. Restarting it every bullet would hold it at the first frame.
 if c and (kind=='hit' or kind=='land') and (c.kind=='hit' or c.kind=='land') and at-c.at<.13 then
  c.gain=max(c.gain,gain) return
 end
 local curve=curves[kind]
 local speed=.83+.36*(seed%17)/16
 local echo=seed%3~=0 and curve[4] or 0
 if kind=='faint' or kind=='death' then echo=curve[4] end
 c=c or {} cues[side]=c
 c.kind,c.at,c.gain,c.rate,c.age=kind,at,gain,speed,nil
 c.first=one and 1+math.floor(seed/5)%4 or nil
 c.adjacent=seed%4~=1
 c.order=math.floor(seed/3)%2==0 and 1 or -1
 c.lag=(kind=='nerve' and .016 or .028)+.008*(seed%4)
 c.echo,c.again=echo,(curve[1]+curve[2]+curve[3]*(.44+.08*(seed%4)))
 c.ends=curve[1]+curve[2]+curve[3]+(echo~=0 and c.again or 0)+.28
end
local function cue(r,ev,bone,s,seed,hands,now)
 if ev=='wake' then r.cues=nil return end
 if not (curves[ev] or hands) or not r.ent:IsRagdoll() or r.kind=='dance' or r.kind=='posed' or number('hands')==0 then return end
 if mmdhl.hands and mmdhl.hands.Holds and mmdhl.hands.Holds(r.ent) then return end
 local dice=((seed or 0)*37+(r.seed or 0)*17)%251
 local lead=dice%2==0 and 1 or -1
 if hands then
  for i=1,2 do
   local hand,side=hands[i],i==1 and 1 or -1
   if hand=='fist' or hand=='spread' then
    cueHand(r,side,hand,now,dice+i,hand=='fist' and .9 or -.95)
   elseif hand=='limp' and ev~='faint' and ev~='death' then
    local c=r.cues and r.cues[side]
    if not c or c.kind~='faint' or now-c.at>2 then cueHand(r,side,'limp',now,dice+i,-.53) end
   elseif hand=='auto' then
    local c=r.cues and r.cues[side]
    if c and (c.kind=='fist' or c.kind=='spread') then c.at=min(c.at,now-(curves[c.kind][1]+curves[c.kind][2])*c.rate) end
   end
  end
 end
 if not curves[ev] then return end
 s=clamp(s or .5,0,1)
 if ev=='nerve' or ev=='stiff' then
  if number('twitch')==0 then return end
 elseif (ev=='hit' or ev=='land' or ev=='press') and (s<=0 or ((r.stage or 1)>=3 or r.state=='out') and number('reactions')==0) then return end
 local part,body
 if bone then r.bones=r.bones or Life.BonesOf(r.ent) part,body=Life.PartOf(r.bones,bone) end
 local arm=part=='armL' and 1 or part=='armR' and -1
 if ev=='nerve' then
  if arm then cueHand(r,arm,ev,now,dice,.38+.62*s,body==7 or body==11) end
 elseif ev=='faint' or ev=='death' or ev=='stiff' then
  local k=ev=='stiff' and .9 or ev=='death' and .48 or .55
  cueHand(r,lead,ev,now,dice,k) cueHand(r,-lead,ev,now+.1+.035*(dice%6),dice+13,k*.65)
 elseif arm then
  cueHand(r,arm,ev,now,dice,.34+.66*s)
 else
  local leg=part=='legL' or part=='legR'
  if leg then lead=part=='legL' and 1 or -1 end
  local k=(.22+.62*s)*(leg and .35 or ev=='press' and .52 or 1)
  cueHand(r,lead,ev,now+.04,dice,k)
  if not leg and s>.35 then cueHand(r,-lead,ev,now+.13+.04*(dice%4),dice+9,k*.53) end
 end
end
-- Queried only by the current owner of this hand. A held grip, a posed hand and a suspended layer
-- never bank a gesture for later. A body the active controller holds delegates both hands to it.
function Life.FingerCue(ent,side,active)
 local r=here[ent] local c=r and r.cues and r.cues[side]
 if not c then return end
 local age=(CurTime()-c.at)/c.rate
 local hand=r.left if side~=1 then hand=r.right end
 if age>c.ends or not r.on or r.failed or r.kind=='posed' or r.kind=='dance' or number('hands')==0 or hand=='grip' or hand=='support' or hand=='leave' and not active then
  r.cues[side]=nil return
 end
 if age<0 then return end
 c.age=age
 return c
end
local function ease(t) if t<=0 then return 0 elseif t>=1 then return 1 end return t*t*(3-2*t) end
local function pulse(c,t)
 if t<=0 then return 0 elseif t<c[1] then return ease(t/c[1]) end
 return 1-ease((t-c[1]-c[2])/c[3])
end
-- A small delay along the hand, then from the knuckle to the tip. On a hand nerve, one finger
-- and sometimes its neighbour answer. The thumb opposes the fingers with a smaller excursion.
function Life.FingerDelta(c,index,k)
 local gain=c.gain
 if c.first and index~=c.first then
  if not c.adjacent or index~=(c.first==4 and 3 or c.first+1) then return 0 end
  gain=gain*.59
 end
 local rank=index==0 and 3 or c.order>0 and index-1 or 4-index
 local t=c.age-rank*c.lag-(k-1)*.016
 local curve=curves[c.kind]
 local value=pulse(curve,t)+c.echo*pulse(curve,t-c.again)
 local degrees=index==0 and 10 or k==1 and 26 or k==2 and 34 or 21
 return degrees*gain*value
end

-- One character against what the server says now.
local STAGE={dying=2,going=3,dead=4}
function Life.KnowsOut() return native.LifeVersion~=nil and native.LifeVersion()>=4 end
local function staged(r,first)
 -- A temporary faint changes state but stays at public stage 1.
 if Voice and Voice.State and r.voiceState~=r.state then Voice.State(r) end
 local stage=STAGE[r.state or ''] or 1
 if stage==r.stage then return end
 local before=r.stage r.stage=stage
 if stage==1 and before and before>1 then
  -- A revival can arrive without a wake event. Let the springs release the last gesture.
  -- Keep explicit tool/weapon claims and read the usual grips again for the other hand.
  r.cues=nil
  local function keep(v) if v=='leave' or v=='grip' or v=='support' then return v end end
  hold(r,keep(r.left),keep(r.right))
 end
 if not (first and stage==1) then Life.Told('MMDHLLifeStage',r.ent,stage,before) end
end
-- 1 living, 2 down: struck deadly, still herself, 3 out: only breath and nerves, 4 dead; nil: nobody the layer shows.
function Life.Stage(ent) local r=here[ent] return r and r.on and (r.stage or 1) or nil end
local function follow(r)
 local ent=r.ent
 if not IsValid(ent) then return end
 if r.mind then return Life.Alone(r) end
 local who=ent:GetNW2Int(Life.WHO,0)
 if who~=r.who then
  r.who=who r.failed=nil
  if who==0 then stop(r)
  else
   local seed,temper,voice,grips=K.UnpackWho(who)
   -- (Only what she holds is another: the rest goes on.)
   if not (r.on and seed==r.seed and temper==r.temper and voice==r.voiceAt) then if begin(r,seed,temper,voice) then r.a,r.b,r.look,r.kind,r.grips=nil,nil,nil,nil,nil end end
   if r.on and grips~=(r.grips or 0) then r.grips=grips hold(r) end
  end
 end
 if not r.on then return end
 local a,b=ent:GetNW2Int(Life.A,0),ent:GetNW2Int(Life.B,0)
 local locked=ent:GetNW2Bool('MMDHLFaceHeld',false)
 if a~=r.a or b~=r.b or r.locked~=locked then
  local fresh=r.a==nil
  r.a,r.b=a,b
  local _,kind,face,eyes,state=K.Unpack(a,b,moods)
  r.state=state r.effort,r.shaky=moods.breath,max(moods.fear,moods.shiver,moods.pain*.8) r.awake=moods.awake
  staged(r,fresh)
  -- (Natives of before this know no body without a will.)
  if kind=='out' and not Life.KnowsOut() then kind='limp' end
  if kind~=r.kind or face~=r.face or eyes~=r.eyes or r.locked~=locked then
   -- LifeBody can reset the native awake target. Reapply the packed value even if the last two samples matched.
   if kind=='out' and kind~=r.kind then fresh=true end
   r.locked=locked
   r.kind,r.face,r.eyes=kind,face,eyes
   -- (Of the dead everything may still move, by a push or a nerve; the natives let nothing of them move by itself.)
   native.LifeBody(r.instance,kind,not (kind=='dead' and not face and not eyes and not locked) and partsFor(kind,face,eyes,ent:IsPlayer(),locked) or nil)
  end
  feel(r,fresh)
 end
 gaze(r,ent)
end
-- The muscles of such a corpse, in the joints it has here (anatomy.lua asks each step): what she still does while she goes, and
-- what her nerves do afterwards.
local function strength(r)
 local m=r.mind
 if number('muscles')==0 or not m then return 0 end
 if m.state=='dead' then return (number('reactions')~=0 or m.plan and m.plan.stage~='still') and .95 or 0 end
 if m.state=='going' then return .95 end
 return m.state=='dying' and (.45+.4*m.awake)*min(1.25,number('feeling')/100) or 0
end
-- (The same limit as on a server, for the corpses of this game alone: life_last.lua, L.Rank.)
local movers={}
local function rank()
 local n,eye=0,EyePos()
 for e,q in pairs(here) do
  if q.body and q.body.on and q.mind and IsValid(e) then
   n=n+1 local x=movers[n] if not x then x={} movers[n]=x end
   x.who,x.far,x.dead=q,e:GetPos():DistToSqr(eye),q.mind.state~='dying'
  elseif q.over or q.place then q.over,q.place=nil,nil end
 end
 L.Rank(movers,n)
end
local function pose(r,act,now)
 if strength(r)<=.05 then return end
 local n,eye=0,EyePos() local far=r.ent:GetPos():DistToSqr(eye)
 for e,q in pairs(here) do if q~=r and q.body and q.body.on and IsValid(e) and e:GetPos():DistToSqr(eye)<=far then n=n+1 end end
 if n>=L.BODIES then return end
 if act.pose~='jerk' and act.pose~='flinch' and act.pose~='shocked' and not (r.body and r.body.on) then L.Takes(movers,r,r.mind and r.mind.state~='dying') end
 local b=r.body if not b then b=B.New() r.body=b end
 if act.pose=='limp' then B.Let(b,now,nil,.4) return end
 local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[r.ent]
 if act.pose=='jerk' then act.part=Life.PartOf(r.bones,act.bone) act.s=act.k or act.s end
 if L.Pose(b,now,act,function() return st and B.Angles(A,st) end,r.mind,st and function(joint) return B.Lifts(A,st,joint) end or nil)~=nil then return end
 B.Play(b,now,act.pose,{give=clamp(.45+.65*(act.s or .5),.3,1),mirror=act.mirror,part=Life.PartOf(r.bones,act.bone) or 'chest'})
end
function Life.Muscles(ent)
 local r=here[ent] local b=r and r.body
 if not b or not b.on then return nil end
 local place=(r.over or r.place) and L.Place(r,engine.TickInterval()) or 1 if place<=0 then return nil end
 b.strength=strength(r)*place
 if b.strength<=0 then b.on=false for i=#b.layers,1,-1 do b.layers[i]=nil end return nil end
 return B.Step(b,CurTime()) and b or nil
end
-- Where she looks: at whoever did it, at a friend, at the sky.
local function looks(r,act)
 local l,seconds,ent=act.look,act.seconds or 2,r.ent
 if act.finds=='friend' then
  local at,best,bestD=ent:WorldSpaceCenter(),nil,420
  for e,q in pairs(here) do if q~=r and q.on and IsValid(e) and e:EntIndex()>0 and q.state=='awake' then local d=e:WorldSpaceCenter():Distance(at) if d<bestD then best,bestD=e,d end end end
  if best then native.LifeGaze(r.instance,best:EntIndex(),.7,seconds,best:EyePos()-best:GetPos()) return end
 end
 local who=l and IsValid(l.ent) and l.ent
 if who then native.LifeGaze(r.instance,who:EntIndex(),l.interest or .6,seconds,who:EyePos()-who:GetPos())
 else native.LifeGaze(r.instance,ent:WorldSpaceCenter()+Vector(math.Rand(-90,90),math.Rand(-90,90),220),.5,seconds) end
end
local SHOWS={hand={7,11},fore={6,10},head={3,3}}
local function play(r,act,now)
 local m=r.mind
 if act.near then
  local ent,foot=r.ent,act.near=='foot' local a,b=ent:GetPhysicsObjectNum(foot and 14 or 7),ent:GetPhysicsObjectNum(foot and 17 or 11)
  if IsValid(a) and IsValid(b) then act.left=a:GetPos():DistToSqr(EyePos())<=b:GetPos():DistToSqr(EyePos()) end
 end
 if act.shows then act.bone=r.bones[SHOWS[act.shows][act.left==false and 2 or 1]] end
 if act.look or act.finds then looks(r,act) end
 local seconds if act.v and Voice and K.MaySpeak(m,now,act.v) then seconds=Voice.Play(r,act.v,act.vs or .5,Voice.Dice(r.voice,act.v)) K.Spoke(m,now,act.v,seconds or .7) end
 local seed=act.ev and math.random(0,255) or m.rng
 if act.ev then native.LifeEvent(r.instance,act.ev,act.s or .5,act.dir,act.bone,seed,act.air,act.air and (seconds or .35) or nil) end
 if act.hands then hold(r,act.hands[1],act.hands[2]) end
 cue(r,act.ev,act.bone,act.s,seed,act.hands,now)
 if act.pose then pose(r,act,now) end
end
-- Something struck her: the server does not know this body, but its parts have been jolted out of their rest. Which part, how hard.
local function jolted(r,held)
 local ent=r.ent
 -- Picking up a sleeping client-only corpse also creates a large velocity. Re-arm this
 -- heuristic only after another true rest, so releasing the tool does not count as a blow.
 if held then r.slept=nil return end
 local root=ent:GetPhysicsObject()
 if not IsValid(root) then return end
 if root:IsAsleep() then r.slept=true return end
 if not r.slept or r.body and r.body.on then return end
 r.slept=nil
 local best,most=nil,45
 for i=0,min(17,ent:GetPhysicsObjectCount()-1) do local ph=ent:GetPhysicsObjectNum(i) local v=IsValid(ph) and ph:GetVelocity():Length() or 0 if v>most then best,most=i,v end end
 return best,clamp(most/420,.15,1)
end
-- A corpse of this game alone: her last moments from what was known of her, and what is left of her afterwards.
function Life.Alone(r)
 local m,now=r.mind,CurTime()
 r.bones=r.bones or Life.BonesOf(r.ent)
 local held=(r.ent.IsPlayerHolding and r.ent:IsPlayerHolding()) or r.ent:GetNW2Bool('MMDHLPhysgunHeld',false)
 if K.Absent(m) and number('reactions')~=0 then
  local part,s=jolted(r,held)
  if part then
   local act=K.Happen(m,now,'hit',s,{bone=r.bones[part]})
   if act then local stage,left=Life.Struck(m,act,'hit',B.PART[part],now,r.ent:WaterLevel()>2) Life.Told('MMDHLLifeBlow',r.ent,stage,'hit',B.PART[part],act.s,act.dir,act.air or 0,left) play(r,act,now) end
  end
 end
 if m.state=='dead' then L.Nerves(m,now,held or number('twitch')<=0) else
  local f=r.facts or {} r.facts=f
  f.speed=0 f.under=false f.water=r.ent:WaterLevel() f.ragdoll=true f.held=held
  if m.state=='dying' or m.state=='going' then
   local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[r.ent]
   local fz,lz if st then fz,lz=B.Lies(A,st) end
   f.prone,f.upper=fz~=nil and fz<-.35,lz
   f.faceDown=false
   if m.state=='dying' and f.prone and not held and f.water==0 and native.LifeMouth then
    local root=r.ent:GetPhysicsObject()
    if IsValid(root) and root:GetVelocity():Length()<25 then
     local _,_,_,_,_,z=native.LifeMouth(r.instance)
     f.faceDown=z and z<-.54
    end
   end
  end
  K.Step(m,now,f)
 end
 while true do
  local act=K.Due(m,now) if not act then break end
  local skip=held and (act.pose=='roll' or act.pose=='releasepose' or act.pose=='cheek')
  if not skip and (not act.autoPulse or not held and number('twitch')>0) then play(r,act,now) end
 end
 if m.state=='dead' and r.kind=='dead' then return end
 K.Moods(m,moods)
 r.state,r.effort,r.shaky,r.awake=m.state,moods.breath,max(moods.fear,moods.shiver,moods.pain*.8),moods.awake staged(r)
 local kind=m.state=='dead' and 'dead' or m.state=='going' and Life.KnowsOut() and 'out' or 'limp'
 local changed=kind~=r.kind
 if changed then r.kind=kind native.LifeBody(r.instance,kind) end
 feel(r,changed and kind=='out')
end
local function lonely(r,old)
 local seed,temper=r.seed or math.random(1,65535),r.temper or 1
 local m=K.New(seed,temper,CurTime())
 local said=old and old.moods
 if said then m.felt,m.wound,m.fear,m.effort=said.pain or 0,said.pain or 0,said.fear or 0,said.breath or 0 end
 r.mind=m
 -- The previous owner's weapon cannot hold a client-only corpse's hands.
 if (r.grips or 0)~=0 or r.left or r.right then r.grips=0 hold(r) end
 local hit=old and old.hit
 r.bones=Life.BonesOf(r.ent)
 local part=hit and Life.PartOf(r.bones,hit.bone) or nil
 local fresh=hit and CurTime()-hit.at<1.5
 local head=fresh and part=='head' and hit.s>.55 and number('headshot')~=0
 local v=r.ent:GetVelocity() local me=LocalPlayer()
 K.Die(m,CurTime(),fresh and clamp((hit.s-.55)*1.6,0,.9) or .3,number('dying'),{part=part,bone=hit and hit.bone or nil,head=head,by=IsValid(me) and me:GetPos():Distance(r.ent:GetPos())<900 and me or nil,
  speed=Vector(v.x,v.y,0):Length(),up=true,runs=number('run_on')~=0,twitch=number('twitch')/100,out=number('out')})
 native.LifeBody(r.instance,'limp') r.kind='limp'
end

-- Settings: what the natives take for all characters. Compared twice a second: a server's setting runs no callback here.
local told={}
local SETTINGS={{'feeling','feeling'},{'idle','lively'},{'breath','breath'},{'gaze','gaze'},{'hands','hands'},{'lips','lips'},{'resting','resting'}}
local function settings(all)
 local n=0
 for _,s in ipairs(SETTINGS) do local v=number(s[2]) if all or told[s[1]]~=v then told[s[1]]=v args[n+1],args[n+2]=s[1],v n=n+2 end end
 if n>0 then native.LifeSettings(unpack(args,1,n)) end
end
local settingsAt=0
local function watch()
 local now=RealTime()
 if now>=settingsAt then settingsAt=now+.5 settings(false) end
 for _,r in pairs(here) do if not r.failed then follow(r) end end
 rank()
end
local function come(ent,who)
 if not Life.Showing() or not who.instance or who.kind=='preview' or who.kind=='copy' then return end
 local old=here[ent] or who.from and here[who.from]
 -- Whoever takes over another's instance takes its layer with it: only what differs is said.
 local r=here[ent] or {ent=ent}
 local same=old and old.instance==who.instance
 if same and old~=r then
  for _,k in ipairs({'on','seed','temper','voiceAt','voice','moods','has','hit','clip','clipTill','lipMoment','lipTill','voiceState','grips','left','right'}) do r[k]=old[k] end
  r.cues,old.cues=old.cues,nil
 elseif not same and r.instance~=who.instance then
  r.on,r.moods,r.grips=nil,nil,nil
  r.lipTill,r.lipMoment,r.voiceState=nil,nil,nil
 end
 -- (Wet clothes, drips and breath go from one body of hers to the next.)
 if same and old~=r and IsValid(old.ent) and istable(RTXWater) and RTXWater.SameBody then RTXWater.SameBody(old.ent,ent) r.breathes=old.breathes end
 r.instance=who.instance r.who,r.a,r.b,r.look,r.kind=nil,nil,nil,nil,nil r.failed=nil
 here[ent]=r
 if ent:EntIndex()<0 then
  if number('corpses')~=0 and (r.on or begin(r,r.seed or math.random(1,65535),r.temper or 1,r.voiceAt or 0)) then
   -- (Told of again, with a new instance: she goes on where she was, and the natives are told how that is.)
   if r.mind then r.kind,r.moods=nil,nil else lonely(r,old) end
  end
 end
 if not timer.Exists('MMDHL.LifeWatch') then settings(true) timer.Create('MMDHL.LifeWatch',Life.WATCH,0,watch) if Voice then Voice.Go() end end
 follow(r)
end
local function gone(ent,who)
 local r=here[ent] if not r then return end
 here[ent]=nil
 -- (An instance that went on to somebody else keeps its layer.)
 local passed=false for _,o in pairs(here) do if o.instance==r.instance then passed=true break end end
 if not passed and Voice then Voice.Hush(r) end
 if next(here)==nil then timer.Remove('MMDHL.LifeWatch') if Voice then Voice.Rest() end end
end
-- Air she lets go of under water, and water she coughs up: RTX Water draws them where it is there, else the game's own bubbles.
-- (From the first of them on that part leaves this body's breath to us: it has bubbles of its own for everybody under water.)
local function mouthOf(r)
 -- (Where it is now and the way it faces; nil once she is gone.)
 return function()
  if not (IsValid(r.ent) and here[r.ent]==r) then return end
  if native.LifeMouth then local x,y,z,dx,dy,dz=native.LifeMouth(r.instance) if x then return Vector(x,y,z),dx and Vector(dx,dy,dz) or nil end end
  return Voice and Voice.Mouth(r) or r.ent:EyePos(),r.ent:GetForward()
 end
end
local function ownsBreath(r,on)
 local W=RTXWater
 if (r.breathes==true)==on or not (istable(W) and W.OwnBreath) then return end
 r.breathes=on or nil W.OwnBreath(r.ent,on)
end
local WATER={}
function WATER.bubbles(r,e)
 local kind,W=Life.BUBBLES[e.bone or 1] or 'few',RTXWater
 ownsBreath(r,true)
 if istable(W) and W.Bubbles and W.Bubbles(mouthOf(r),kind,e.s) then return end
 local at=mouthOf(r)() if at and effects and effects.Bubbles then effects.Bubbles(at-Vector(1,1,0),at+Vector(1,1,3),kind=='burst' and 14 or kind=='few' and 3 or 7,60,0) end
end
function WATER.spit(r,e)
 local W=RTXWater if not (istable(W) and W.Spit) then return end
 local mouth=mouthOf(r) local _,way=mouth()
 W.Spit(mouth,way or r.ent:GetForward(),e.s,r.ent)
end
-- How to help somebody drowned: said once on a computer.
function WATER.hint()
 if cookie.GetNumber('mmdhl_life_drown_hint',0)==1 then return end
 cookie.Set('mmdhl_life_drown_hint','1')
 notification.AddLegacy(mmdhl.L'life.drown.hint',NOTIFY_HINT,8)
end
local LETGO={hit=true,startle=true,miss=true,lift=true,land=true,drop=true,death=true,faint=true}
local function event(e)
 local ent=Entity(e.index)
 local r=IsValid(ent) and here[ent]
 if not r or not r.on or r.failed then return end
 if WATER[e.ev or ''] then WATER[e.ev](r,e)
 elseif e.ev=='reach' then
  -- (An older native build has no such hand.)
  if native.LifeReach and e.bone then native.LifeReach(r.instance,nil,e.bone,1.8+3.6*e.s,.45+.5*e.s) end
 elseif e.ev=='hold' then
  -- (A place with a side of its own, such as her hair, needs natives that know the way there.)
  if native.LifeReach and e.bone and (not e.dir or native.LifeReachWay) then r.holdTill=CurTime()+K.HoldFor(e.s) native.LifeReach(r.instance,nil,e.bone,K.HoldFor(e.s),.25,e.dir) end
 elseif e.ev then
  if e.ev=='hit' then r.hit={at=CurTime(),s=e.s,bone=e.bone} end
  local clip=e.air and e.v and r.voice and mmdhl.lifeVoices and mmdhl.lifeVoices.Clip and mmdhl.lifeVoices.Clip(r.voice,e.v,e.dice or 0)
  if (r.stage or 1)>=3 and K.TOUCHES[e.ev] then r.bones=r.bones or Life.BonesOf(ent) Life.Told('MMDHLLifeBlow',ent,r.stage,e.ev,Life.PartOf(r.bones,e.bone),e.s,e.dir,e.air or 0) end
  -- What startles or hurts her takes the hand away from her hair.
  if r.holdTill and LETGO[e.ev] then if CurTime()<r.holdTill then native.LifeReach(r.instance) end r.holdTill=nil end
  native.LifeEvent(r.instance,e.ev,e.s,e.dir,e.bone,e.seed,e.air,e.air and (clip and clip.seconds or .35) or nil)
 end
 if e.hands then hold(r,e.hands[1],e.hands[2]) end
 cue(r,e.ev,e.bone,e.s,e.seed,e.hands,CurTime())
 if e.v=='words' then if Voice then Voice.Words(r,e.dice,e.seed) end
 elseif e.v and Voice then Voice.Play(r,e.v,e.vs,e.dice) end
end
net.Receive(Life.NET,function()
 local n=min(net.ReadUInt(5),Life.MOST_EVENTS)
 local showing=Life.Showing()
 for _=1,n do local e=Life.ReadEvent() if showing then event(e) end end
end)
local function all() for ent,who in pairs(mmdhl.Characters()) do come(ent,who) end end
local function none()
 for ent,r in pairs(here) do stop(r) here[ent]=nil end
 timer.Remove('MMDHL.LifeWatch') if Voice then Voice.Rest() end
end
Life.parts[#Life.parts+1]={
 on=function()
  if not Life.Available() then return end
  hook.Add('MMDHLCharacterAppeared','MMDHL.Life',come) hook.Add('MMDHLCharacterChanged','MMDHL.Life',come) hook.Add('MMDHLCharacterGone','MMDHL.Life',gone)
  all()
 end,
 off=function()
  hook.Remove('MMDHLCharacterAppeared','MMDHL.Life') hook.Remove('MMDHLCharacterChanged','MMDHL.Life') hook.Remove('MMDHLCharacterGone','MMDHL.Life')
  none()
 end}
cvars.AddChangeCallback('mmdhl_life_show',function(_,_,value) if tonumber(value)==0 then none() elseif Life.active and Life.Available() then all() end end,'MMDHL.Life')

-- For the page and the menus -----------------------------------------------------------------------------------------------
function Life.Ask(ent,what,value)
 if not IsValid(ent) or ent:EntIndex()<0 or not Life.ASK_AT[what] then return end
 net.Start(Life.NET_ASK) net.WriteUInt(Life.ASK_AT[what],4) net.WriteEntity(ent) net.WriteString(value or '') net.SendToServer()
end
-- The character in front of this player: the one looked at, else the nearest in view.
function Life.Aimed()
 local me=LocalPlayer() if not IsValid(me) then return nil end
 local best,score
 local eye,aim=me:EyePos(),me:GetAimVector()
 for ent,r in pairs(here) do
  if IsValid(ent) and ent~=me and ent:EntIndex()>0 and r.who and r.who~=0 then
   local to=ent:WorldSpaceCenter()-eye local d=to:Length()
   local off=math.deg(math.acos(clamp(aim:Dot(to/max(d,1)),-1,1)))
   if d<1500 and off<60 then local s=off+d/60 if not score or s<score then best,score=ent,s end end
  end
 end
 -- Nobody there: themselves, when they wear one.
 return best or here[me] and (here[me].who or 0)~=0 and me or nil
end
-- {alive=, resting=, ms=}: how many characters live here now and what that costs a frame.
function Life.Count()
 local n=0 for _,r in pairs(here) do if r.on then n=n+1 end end
 local t=native and native.LifeInfo and native.LifeInfo()
 return {alive=n,resting=t and t.resting or 0,ms=t and t.ms or 0}
end
