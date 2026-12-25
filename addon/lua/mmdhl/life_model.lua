-- The mind of an imported character (the life layer; life.lua says how the parts fit together): what happened to her
-- becomes feelings that rise, last and fade, whom she looks at, what she does when nothing happens, when she may make a
-- sound. Arithmetic only, no call into the game, so tools/tests/hotloader_life_harness.lua runs it under LuaJIT. Both
-- realms load it: the server keeps the minds, a client keeps those of corpses only it has.
--
-- A mind (K.New) is a plain table. Facts come in through K.Happen (something happened) and K.Step (how things are, a few
-- times a second; the result does not depend on how often). What comes out: K.Moods (the names of the natives'
-- LifeMood), K.Due (acts: an event of the body, a sound, a look, each at its own moment), K.ChooseLook, K.Pack.
-- Times and sizes follow what is known of people where it is known (docs/RESEARCH.md, "The life layer"): a first and a
-- second, slower pain; starts that wear off with repetition and grow with fear; a look into somebody's eyes lasts about
-- three seconds; breath takes half a minute to calm down. Nothing here loops: every pause and every choice is drawn, each
-- character has numbers of her own (K.Rand), and what she did last she does not do again at once.
mmdhl=mmdhl or {}
mmdhl.life=mmdhl.life or {}
local K=mmdhl.life.model or {} mmdhl.life.model=K
local min,max,exp,abs,floor,sqrt,log,cos=math.min,math.max,math.exp,math.abs,math.floor,math.sqrt,math.log,math.cos
local function clamp(v,a,b) if v<a then return a elseif v>b then return b end return v end
-- A value a time dt later on its way to `to`: up and down are the seconds to two thirds of the way.
local function toward(v,to,up,down,dt) return to+(v-to)*exp(-dt/(to>v and up or down)) end
local function fade(v,seconds,dt) v=v*exp(-dt/seconds) return v>1e-4 and v or 0 end
K.Clamp,K.Toward=clamp,toward

-- Dice of her own: the same seed gives the same evening (Park and Miller's generator, exact in a double).
function K.Rand(m,a,b)
 local x=m.rng*16807%2147483647 m.rng=x
 local r=(x-1)/2147483646
 if b then return a+(b-a)*r elseif a then return a*r end
 return r
end
local rand=K.Rand
-- A duration round `middle` seconds: most near it, some twice as long, none below a quarter of it.
function K.Span(m,middle,spread)
 local u,v=max(rand(m),1e-9),rand(m)
 local n=sqrt(-2*log(u))*cos(6.2831853*v)
 return middle*clamp(exp(n*(spread or .4)),.3,2.3)
end
local span=K.Span
local function chance(m,p) return rand(m)<p end

-- Who she is ----------------------------------------------------------------------------------------------------------
-- timid: how big a start, how much she looks away; lively: how much she does by herself; tempo: quick or slow; warm: how
-- gladly she sees people; tough: how much pain it takes. 0.5 is like everybody.
K.TEMPERS={
 {id='balanced',timid=.5,lively=.5,tempo=.5,warm=.55,tough=.5,share=20},
 {id='cheerful',timid=.35,lively=.88,tempo=.68,warm=.95,tough=.5,share=20},
 {id='gentle',timid=.55,lively=.45,tempo=.35,warm=.85,tough=.4,share=18},
 {id='shy',timid=.92,lively=.4,tempo=.55,warm=.5,tough=.3,share=14},
 {id='brave',timid=.1,lively=.62,tempo=.66,warm=.5,tough=.92,share=12},
 {id='cool',timid=.2,lively=.24,tempo=.4,warm=.18,tough=.78,share=10},
 {id='sleepy',timid=.4,lively=.2,tempo=.14,warm=.55,tough=.5,share=6},
}
K.TRAITS={'timid','lively','tempo','warm','tough'}
function K.TemperIndex(id) for i,t in ipairs(K.TEMPERS) do if t.id==id then return i end end end
-- A number out of a text (a model's id): the same on every computer and in every session.
function K.Hash(text)
 local h=5381 text=tostring(text or '')
 for i=1,#text do h=(h*33+string.byte(text,i))%2147483647 end
 return h
end
-- The temper of a model nobody chose one for.
function K.OwnTemper(hash)
 local all=0 for _,t in ipairs(K.TEMPERS) do all=all+t.share end
 local at=floor(hash/7)%all
 for i,t in ipairs(K.TEMPERS) do if at<t.share then return i end at=at-t.share end
 return 1
end
-- Her five numbers: the temper's, each a little her own.
function K.Traits(temper,seed,out)
 out=out or {}
 local t=K.TEMPERS[temper] or K.TEMPERS[1]
 local h=seed%2147483646+1
 for _,name in ipairs(K.TRAITS) do h=h*48271%2147483647 out[name]=clamp(t[name]+(h/2147483647-.5)*.16,0,1) end
 return out
end

-- A mind ----------------------------------------------------------------------------------------------------------------
K.STATES={'awake','asleep','out','dying','dead','under','going'} -- under: awake, and her mouth is under water; dying: struck deadly and still herself; going: without a will
K.STATE={} for i,name in ipairs(K.STATES) do K.STATE[name]=i end
function K.New(seed,temper,now)
 seed=floor(tonumber(seed) or 1)%2147483646
 local m={seed=seed,temper=temper or 1,rng=seed%2147483646+1,at=now,born=now,state='awake',stateAt=now,
  -- pain: the first (acute) and the second, slower one (wound is its cause, felt what she feels of it), soreness for a minute
  acute=0,wound=0,woundFor=12,felt=0,sore=0,floor=0,
  fear=0,wary=0,strain=0,tired=0,drowsy=0,effort=0,joyUp=0,joy=0,curious=0,shy=0,sad=0,anger=0,calm=.45,cold=0,tearful=0,
  pain=0,distress=0,peak=0,aimed=0,heldFor=0,underFor=0,alone=0,lies=0,stared=0,vigour=1,awake=1,
  queue={},worn={},trust={},seen={},recent={},nextIdle=0,lookAgain=0,reliefAt=0,spokeAt=-100,spokeTill=-100,spokeRank=-1,quietTill=-100,last={}}
 for _=1,4 do rand(m) end
 K.Traits(m.temper,seed,m)
 m.nextIdle=now+span(m,5)
 -- (The first small sound of her own may come soon; after it they are rare.)
 m.ownTill=now+rand(m,6,24)
 return m
end
function K.SetTemper(m,temper) m.temper=temper K.Traits(temper,m.seed,m) end
function K.SetState(m,now,state)
 if m.state==state then return end
 -- A wake, rescue or death may cut a faint short. Its delayed hand and eyelid cues must not carry over.
 if m.faint then m.faint=nil K.Drop(m,'faint') end
 m.state,m.stateAt=state,now
end
-- Nobody is there who could feel, want or say anything: unconscious, going, dead.
local function absent(m) local s=m.state return s=='out' or s=='going' or s=='dead' end
K.Absent=absent

-- Acts: what is to show at a moment of its own. {at=, ev= an event of the natives, s= its strength, dir=, bone=, v= a
-- moment of the voice, vs= how strongly she means it, look= {..}, hands= {left,right}, pose= a pose of a ragdoll's body,
-- gesture= one of the game's own for who stands, tag=}
K.MOST_ACTS=28
function K.Do(m,at,act)
 local q=m.queue
 if #q>=K.MOST_ACTS then return nil end
 act.at=at
 local i=#q+1
 while i>1 and q[i-1].at>at do i=i-1 end
 table.insert(q,i,act)
 return act
end
-- What was planned under a tag is off: something else happened.
function K.Drop(m,tag)
 local q,n=m.queue,0
 for i=1,#q do local a=q[i] if tag~=nil and a.tag~=tag then n=n+1 q[n]=a end end
 for i=n+1,#q do q[i]=nil end
end
function K.Due(m,now)
 local a=m.queue[1]
 while a and a.at<=now do
  table.remove(m.queue,1)
  -- Leave a real hit room to read. A missed automatic pulse must not play on top of it or catch up after a stall.
  if not a.autoPulse or now-a.at<=.5 and (not m.last.hit or now-m.last.hit>=1.05) then return a end
  a=m.queue[1]
 end
end
function K.NextAct(m) local a=m.queue[1] return a and a.at or nil end

-- Looks ------------------------------------------------------------------------------------------------------------------
-- {key= who or what, ent= | pos= | bone= (her own: its number, or 'handL', 'handR'), interest= -1..1, untill=, kind=, strong= (nothing weaker takes over)}
-- A smile belongs to a look: it comes when the looks meet (not each time), and with the look away the face is plain again.
local PERSON={player=true,friend=true,speaks=true,lens=true,dance=true}
function K.LookAt(m,now,seconds,look)
 look.since=now look.untill=now+seconds
 if m.state=='awake' and PERSON[look.kind or ''] and (look.interest or 0)>.3 and m.distress<.25 and K.Trust(m,look.key)>0 then
  look.glow=chance(m,.35+.55*m.warm) and 1 or .5
  if look.glow==1 and m.joyUp<.3 then m.joyUp=m.joyUp+.06+.16*m.warm end
 end
 m.look=look m.lookChanged=true
 return look
end
function K.LookAway(m,now,seconds)
 m.look=nil m.lookChanged=true m.lookAgain=now+(seconds or 0)
end
-- How new somebody still is to her, 1 to 0: it wears off while she has them before her and comes back when they were gone
-- or did something (K.Freshen).
K.KNOWN_AFTER,K.FORGOTTEN_AFTER=11,50
function K.Newness(m,key,now)
 local s=m.seen[key]
 if not s then return 1 end
 return exp(-s.n*exp(-(now-s.at)/K.FORGOTTEN_AFTER)/K.KNOWN_AFTER)
end
function K.SeenFor(m,key,now,seconds)
 local s=m.seen[key]
 if not s then
  -- (Whom she has not seen for five minutes she meets anew.)
  local count=0 for k,v in pairs(m.seen) do count=count+1 if now-v.at>300 then m.seen[k]=nil end end
  if count>=32 then return end
  s={n=0,at=now} m.seen[key]=s
 end
 s.n=min(s.n*exp(-(now-s.at)/K.FORGOTTEN_AFTER)+seconds,60) s.at=now
end
function K.Freshen(m,key,share) local s=m.seen[key] if s then s.n=s.n*(1-(share or .6)) end end
function K.Trust(m,key) return m.trust[key] or .35 end
function K.AddTrust(m,key,by) if key~=nil then m.trust[key]=clamp(K.Trust(m,key)+by,-1,1) end end

K.PULL={threat=2.2,holder=1.5,lens=2,hurt=1.7,speaks=1.1,player=1,dance=1.25,friend=.42,thing=.6,sound=.9,place=.3}
-- What she looks at next. list: what there is to see, each {key=, kind= (K.PULL), d= units away, off= degrees from
-- straight ahead, ent= | pos=, gazes= seconds that person has looked at her}; the caller has made sure she can see it.
-- Returns her look, or nil: nothing in particular (the natives let her eyes wander).
function K.ChooseLook(m,now,list)
 local cur=m.look
 if cur then
  if now<cur.untill then return cur end
  m.look=nil m.lookChanged=true
  -- A look ends in a pause: longer the better she knows what there is, short while something is wrong.
  local new=cur.key~=nil and K.Newness(m,cur.key,now) or 1
  m.lookAgain=now+(cur.kind=='threat' and rand(m,.15,.5) or cur.key~=nil and cur.key==m.waryOf and K.Trust(m,cur.key)<-.1 and span(m,1.3) or span(m,(.7+3.2*(1-new))*(1.3-.6*m.lively)))
  m.lastLook=cur.key
 end
 if now<m.lookAgain then return nil end
 local best,bestScore
 for i=1,#list do
  local c=list[i]
  local new=c.key~=nil and K.Newness(m,c.key,now) or 1
  local score=(K.PULL[c.kind] or .4)*(.24+.76*new)/(1+((c.d or 0)/(c.kind=='player' and 420 or 260))^2)
  local off=c.off or 0
  if off>45 then score=score*max(.12,1-(off-45)/80) end
  if c.gazes and c.gazes>.25 then score=score*(1.35-.5*m.timid*min(1,c.gazes/4)) end
  if c.key~=nil and c.key==m.lastLook and c.kind~='threat' and c.kind~='lens' and c.kind~='dance' then score=score*.62 end
  if c.kind=='player' or c.kind=='friend' then score=score*(.75+.5*m.warm)*(1+.25*max(-1,K.Trust(m,c.key))) end
  score=score*rand(m,.72,1.28)
  if not bestScore or score>bestScore then best,bestScore=c,score end
 end
 if not best or not chance(m,bestScore/(bestScore+.17)) then m.lookAgain=now+span(m,1.6*(1.35-.7*m.lively)) return nil end
 local kind,new=best.kind,best.key~=nil and K.Newness(m,best.key,now) or 1
 local seconds,interest
 if kind=='threat' then seconds,interest=span(m,1.7),.95
 elseif kind=='lens' then seconds,interest=span(m,4.5,.25),1
 elseif kind=='holder' then seconds,interest=span(m,1.6),.8
 elseif kind=='hurt' then seconds,interest=span(m,2.6),.9
 -- A dance is watched for longer than anything, and gladly.
 elseif kind=='dance' then seconds,interest=span(m,5.2),.74 m.joyUp=min(1,m.joyUp+.1+.22*m.warm)
 elseif (kind=='player' or kind=='speaks') and K.Trust(m,best.key)<-.1 then
  -- Somebody who hurt her: she keeps an eye on them, short and often; a timid one rather looks past them.
  seconds,interest=span(m,.7+.9*m.tough),.42+.4*m.tough
  if m.timid>.6 and chance(m,.45) then interest=-.4 end
  m.waryOf=best.key
 elseif kind=='player' or kind=='friend' or kind=='speaks' then
  -- People like to be looked in the eyes for about three seconds; shy ones shorter, a stranger longer.
  seconds=span(m,(1.5+2.1*new)*(.65+.7*m.warm)*(1.25-.65*m.timid))
  interest=(best.d or 0)<130 and .82 or (best.d or 0)<340 and .64 or .42
  interest=interest*(.5+.5*new)+.06*m.warm
  if kind=='friend' then interest=interest*.85 end
 else seconds,interest=span(m,1.1),.5*(.55+.45*new) end
 if best.key~=nil then K.SeenFor(m,best.key,now,seconds*.8) end
 return K.LookAt(m,now,seconds,{key=best.key,ent=best.ent,pos=best.pos,kind=kind,interest=interest<0 and interest or clamp(interest,.18,1)})
end

-- What she feels ----------------------------------------------------------------------------------------------------------
K.MOODS={'pain','fear','strain','anger','sad','joy','curious','shy','tired','calm','awake','breath','shiver','tears','sweat','blush','fading','held'}
-- One step: how things are now. f: held (somebody carries her), lifted (off the ground), speed (units a second), threat
-- 0..1 (a gun at her, a fall ahead), fire, water 0..3, under (her head), health 0..1 (nil: she has none), running 0..1,
-- near (units to the nearest person who can see her, nil: nobody), lying (a ragdoll that rests), gazed (seconds that person has looked at her), friend
-- (that person is somebody she trusts), ragdoll (including an active body), resting (its controller has let it lie),
-- sleeps (she may fall asleep), feel (what another system says, by name), scale (how
-- long feelings last, 1: as made), bed (somebody put her to sleep), who (the nearest person), twitch (0 to 1.5).
function K.Step(m,now,f)
 local dt=now-m.at
 if dt<=0 then return end
 m.at=now
 if dt>30 then dt=30 end
 local feel=f.feel
 local lasts=clamp(f.scale or 1,.25,3)
 local awake=m.state=='awake' or m.state=='dying'
 -- Pain: the first is gone in seconds, the second comes a second later and stays.
 m.acute=fade(m.acute,(1.35-.55*m.tough)*lasts^.5,dt)
 m.wound=fade(m.wound,m.woundFor*lasts,dt)
 if m.hurtAt and m.acute==0 and m.wound==0 then m.hurtAt,m.hurtPeak=nil,nil end
 m.felt=toward(m.felt,m.wound,.95,1.6,dt)
 m.sore=fade(m.sore,75*lasts,dt)
 m.floor=f.health and .24*(1-clamp(f.health,0,1))^1.3*(1.2-.5*m.tough) or 0
 if f.fire then m.wound=max(m.wound,.7) m.acute=max(m.acute,.55) end
 m.pain=max(m.acute,.84*m.felt,.3*m.sore,m.floor,feel and feel.pain or 0)
 -- Fear: up at once, down slowly, and a remainder that makes her wary for a minute or two. A threat that does nothing
 -- wears off.
 local threat=max(f.threat or 0,f.fire and .95 or 0)
 if threat>.05 then m.aimed=m.aimed+dt else m.aimed=max(0,m.aimed-dt*2) end
 local high=f.lifted and clamp(((f.height or 0)-70)/260,0,.75)+clamp(((f.speed or 0)-260)/700,0,.4) or 0
 local cause=max(threat*(m.aimed>7 and .5+.5*exp(-(m.aimed-7)/9) or 1),high,m.underFor>5 and clamp((m.underFor-5)/9,0,.9) or 0)
 local want=max(min(.9,cause*(.3+.56*m.timid)),m.wary*.3,feel and feel.fear or 0)
 -- (An enemy is not afraid of whom she fights, and hits make her angry.)
 m.hostile=f.hostile==true and awake or nil
 if m.hostile then want=want*.3 m.anger=max(m.anger,.35) end
 m.fear=toward(m.fear,want,.55-.3*m.timid,(3.6+4.6*m.timid)*lasts,dt)
 m.wary=clamp(m.wary+(m.fear-.12)*dt/(m.fear>.12 and 26 or 70*lasts),0,1)
 -- Effort of the arms and the back while she hangs, and what it costs.
 local pull=f.held and f.lifted and clamp(.42+(f.speed or 0)/1400+.2*m.fear,0,.9)*(1-.68*m.tired)*(.35+.65*(m.fresh or 1)) or 0
 m.heldFor=f.held and m.heldFor+dt or 0
 m.strain=toward(m.strain,max(pull,feel and feel.strain or 0),.3,.75,dt)
 m.tired=clamp(m.tired+dt*(m.strain*.062+m.pain*.006+max(0,m.effort-.6)*.014-(m.strain<.2 and (m.state=='asleep' and .05 or .021) or 0)),0,1)
 -- Breath: what she did in the last half minute.
 local work=max(m.strain*.75,m.fear*.52,m.acute*.35,(f.running or 0)*.8,(f.water or 0)>=2 and .42 or 0,feel and feel.effort or 0)
 m.effort=toward(m.effort,work,2.2,work>.05 and 9 or 15,dt)
 -- Cold comes with water and goes slowly.
 m.cold=toward(m.cold,max((f.water or 0)>=2 and .85 or (f.water or 0)==1 and .2 or 0,feel and feel.cold or 0),7,24,dt)
 m.wet=(f.water or 0)>=2
 if f.under then m.underFor=m.underFor+dt else m.underFor=0 end
 m.anger=fade(m.anger,11*lasts,dt)
 m.sad=fade(m.sad,26*lasts,dt)
 m.curious=fade(m.curious,3.4,dt)
 m.joyUp=fade(m.joyUp,5,dt)
 -- Water that does not carry her: she works for every breath, and the timid are worried (f.swims, 0 to 1). It shows in her face and nowhere else,
 -- and goes as soon as she lies on land.
 m.toils=toward(m.toils or 0,m.state=='awake' and f.swims or 0,.4,.55,dt)
 local distress=max(m.pain,m.fear,m.strain*.85,m.sad*.6,m.anger*.5,m.toils*.5)
 m.distress=distress
 local ease=max(0,1-1.5*distress) ease=ease*ease
 -- Company: a trusted one near makes her content, eyes on her for long make a timid one shy.
 local near=f.near
 m.stared=near and near<170 and f.gazed and f.gazed>0 and f.gazed or 0
 -- Eyes meet: a warm one answers with a smile, once until they part for a while.
 if m.stared>.8 and m.state=='awake' then
  if now-(m.eyesMet or -100)>11 and distress<.25 then
   m.joyUp=min(1,m.joyUp+(.08+.3*m.warm)*ease) m.curious=min(1,m.curious+.12)
   if m.state=='awake' and chance(m,.15+.4*m.warm) then K.Do(m,now+rand(m,.35,.9),{ev=chance(m,.6) and 'tilt' or 'nod',s=.35,tag='idle'}) end
  end
  -- (She meets their eyes, if she looked elsewhere.)
  if f.who~=nil and now-(m.eyesMet or -100)>4 and m.state=='awake' and distress<.25 and not (m.look and now<m.look.untill and m.look.key==f.who) then
   K.Do(m,now+rand(m,.1,.5),{look={ent=f.who,kind='player',interest=m.timid>.75 and .45 or .75,key=f.who},seconds=span(m,2*(1.2-.6*m.timid)),tag='idle'})
  end
  m.eyesMet=now
 end
 m.shy=toward(m.shy,clamp((m.stared-2.2)/5,0,1)*max(0,m.timid-.28)*1.35*ease,1.1,4.5,dt)
 local content=near and f.friend and (.04+.1*m.warm)*(near<260 and 1 or .5) or .03*m.warm
 local l=m.look
 m.joy=toward(m.joy,clamp(content+m.joyUp*(l and now<l.untill and l.glow or .18),0,1)*ease,.45,1.2,dt)
 m.calm=toward(m.calm,ease*(1-.4*m.curious),13,.5,dt)
 -- Alone and at ease she grows sleepy; one who lies in peace drowses after 20 to 40 seconds, somebody near or not. Eyes
 -- on her, or anything that happens, wake her up.
 if near and near<420 or distress>.15 then m.alone=0 else m.alone=m.alone+dt end
 if distress>.15 or f.held then m.lies=0 m.drowsy=max(0,m.drowsy-dt/1.5)
 elseif near and near<190 and (f.gazed or 0)>.7 then m.lies=min(m.lies,8) m.drowsy=max(m.lies>0 and .12 or 0,m.drowsy-dt/2.6)
 elseif f.lying then
  m.lies=m.lies+dt
  local rest=24*(.6+.75*m.lively)
  if m.lies>rest then m.drowsy=max(m.drowsy,min(.66,m.drowsy+dt/14)) end
 else m.lies=0 if m.alone==0 then m.drowsy=max(0,m.drowsy-dt/9) end end
 if m.state=='awake' and m.alone>25 then m.drowsy=min(1,m.drowsy+dt/(150-95*(1-m.lively)*(.4+.6*(1-m.tempo)))) end
 -- She does not forget at once who hurt her, nor who was kind: half of it is gone after two minutes.
 if now>=(m.trustAt or 0) then
  local since=m.trustAt and now-m.trustAt+4 or 0 m.trustAt=now+4
  if since>0 then for key,v in pairs(m.trust) do m.trust[key]=.35+(v-.35)*exp(-since/175) end end
 end
 -- Tears come late and stay a while; tough ones hold them back.
 local cry=awake and max(m.felt-.52-.3*m.tough,m.sad-.5-.25*m.tough) or 0
 m.tearful=clamp(m.tearful+(cry>0 and dt*(.05+cry*.4) or -dt/15),0,1)
 -- A ragdoll without health of its own has a strength that hits use up and rest gives back.
 -- Strength comes back to everybody: whoever has health of her own, as far as that is.
 local full=f.health and .35+.65*f.health or 1
 m.vigour=m.vigour<full and min(full,m.vigour+dt/70) or max(full,m.vigour-dt/25)
 -- Relief: it is over. One deep breath, and the shoulders sink.
 if distress>=m.peak then m.peak=distress m.worstAt=now else m.peak=fade(m.peak,60,dt) end
 if m.state=='awake' and m.peak>.3 and distress<.56*m.peak and distress<.34 and now-(m.worstAt or 0)>3 and threat<.05 and not f.held and not f.under and now>=m.reliefAt then K.Relief(m,now) end
 m.prone,m.upper=f.prone==true,f.upper
 -- Her mouth is under water, or was (life_drown.lua).
 if f.mouth or m.water or (m.air or 1)<1 then mmdhl.life.drown.Step(m,now,dt,f) end
 -- States that end by themselves.
 if m.state=='asleep' then
  m.awake=toward(m.awake,0,1,1.4,dt)
  -- She dozed off by herself: somebody who comes close and looks at her for a while wakes her, softly.
  if not f.bed and near and near<170 and (f.gazed or 0)>2.4 and now-m.stateAt>6 then local act=K.Happen(m,now,'wake',.35,{by=f.who}) if act then act.tag='wake' K.Do(m,now,act) end end
 elseif m.state=='out' then
  if m.faint and not m.water then mmdhl.life.last.FaintStep(m,now,f)
  else
   -- Drowning has its own clock and its own way back.
   if m.faint then m.faint=nil K.Drop(m,'faint') K.LookAway(m,now,0) end
   m.awake=toward(m.awake,0,1,.35,dt)
  end
  if now>=(m.outTill or 0) and not f.under and not m.water then
   local helper=m.faint and m.faint.helper
   local act=K.Happen(m,now,'wake',.5,helper and {by=helper} or nil)
   if act then act.tag='wake' K.Do(m,now,act) end
  end
 elseif m.state=='dying' or m.state=='going' then if m.plan then m.plan.near=f.who~=nil and (f.near or 1e9)<230 and f.who or nil end mmdhl.life.last.Step(m,now)
 elseif m.state=='dead' then m.awake=0
 else
  m.awake=toward(m.awake,1,.5,.5,dt)
  -- One who was put to sleep goes back to sleep when it is quiet again.
  if f.bed and distress<.12 and not f.held and now-m.stateAt>9 then m.drowsy=min(1,m.drowsy+dt/11) if m.drowsy>=1 then K.SetState(m,now,'asleep') K.Drop(m) K.LookAway(m,now,0) end
  elseif f.sleeps and m.drowsy>=1 and m.alone>40 and distress<.1 then K.SetState(m,now,'asleep') K.Drop(m) K.LookAway(m,now,0) end
 end
 m.f=f
end
function K.Relief(m,now)
 local s=m.peak
 m.peak=0 m.reliefAt=now+9
 if m.last.release and now-m.last.release<4 then return end
 local after=rand(m,.25,.9)
 K.Do(m,now+after,{ev='sigh',s=clamp(.35+.65*s,0,1),v='sigh',vs=.55,tag='relief'})
 m.joyUp=min(1,m.joyUp+.1+.12*m.warm)
end

-- The impact itself travels as an event. A second, slower expression belongs to the mind, so it also reaches a
-- body that did not exist at the impact. Sampling it draws no dice and costs no act or new network field.
local function ease(x) x=clamp(x,0,1) return x*x*(3-2*x) end
local function hurtFace(m,now)
 if not m.hurtAt or m.acute==0 and m.wound==0 then return 0 end
 local peak=m.hurtPeak
 local t=((now or m.at)-m.hurtAt)/sqrt(clamp(m.f and m.f.scale or 1,.25,3))
 local hold=1.6+.85*peak+.55*(1-m.tempo)
 return peak*(1-ease((t-hold)/(2.8+3.1*peak)))
end
local function hurtAt(m,now)
 -- A softer follow-up during the hold cannot undo the stronger reaction.
 m.hurtPeak,m.hurtAt=max(m.acute,hurtFace(m,now)),now
end
local function tender(m) return .36*(1-m.tough)+.32*m.timid+.32*m.warm end

-- On the ground the first grimace, the following ache and the effort of moving are different. Keep one
-- feeling strongest at a time. The native face divides its travel between the feelings by their squares.
local function down(m,out,p,hit)
 local k=clamp((out.fading-.12)/.56,0,1)
 local tired=ease((k-.32)/.68)
 local soft=tender(m)
 local trunk=(p.part=='chest' or p.part=='belly') and 1 or 0
 local startled=(p.kind=='blast' or p.kind=='fire') and .18 or 0
 local first=p.stage=='falls' and 1 or 1-ease((m.at-p.t2)/clamp(.25*(p.t3-p.t2),1.2,6))
 local work=0
 if p.workAt and not (m.f and m.f.held) then
  local t=m.at-p.workAt
  work=p.work*ease(t/.3)*(1-ease((t-.48)/1.5))
 end
 -- Looking down at the injury tightens the face. A visitor gets a softer, worried look and a brief pause.
 local l=m.look
 local sees=l and m.at<l.untill and ease((m.at-l.since)/.32)*ease((l.untill-m.at)/.45) or 0
 local visitor=sees>0 and (l.kind=='visitor' and sees or l.kind=='friend' and .7*sees or l.kind=='player' and l.ent~=p.by and .45*sees) or 0
 if sees>0 and (l.kind=='wound' or l.bone) then work=max(work,.67*sees) end
 local letgo=p.release and ease(1-(p.t3-m.at)/p.release.span) or 0
 local reserve=1-.44*letgo
 local ache=.47+.19*soft+.06*trunk+.16*first-.19*k
 out.pain=clamp(max(m.pain,hit,ache+.14*hit)+.22*work-.12*visitor,0,1)*reserve
 out.sad=clamp(max(m.sad,.29+.42*soft+.12*k-.13*first)+.19*visitor-.11*work-.06*hit,0,.92)*reserve
 out.fear=min(.54,max(m.fear*.56,(.14+.25*m.timid+startled)*first))*(1-.74*k)*(1-.6*visitor)
 out.strain=min(.46,max(m.strain,.09*m.tough+.27*work+.09*trunk*first))*(1-.67*k)
 out.tired=(.07+.12*k+.31*tired+.14*letgo)*(1-.5*visitor)
 out.anger,out.calm,out.joy,out.curious,out.shy,out.blush=0,0,0,0,0,0
 -- Air catches in the first few breaths, then each effort costs a little more. Fade on this stage's
 -- actual clock, including an early end or a long handover from the active ragdoll.
 local drive=.77+.08*trunk+.09*soft+.07*first-(p.quiet and .07 or 0)
 out.breath=clamp(drive*(1-.76*k)+.13*work+.22*hit-.07*visitor,0,1)*(1-.58*letgo)
end

-- One who can still get back up. Lying down, strain in the physics gun and fear alone do not count as injuries.
local function hurt(m,out,hit)
 local f=m.f
 if not f or not (f.ragdoll or f.resting or f.lying) then
  if not m.hostile then out.pain=max(out.pain,.9*hit) out.breath=max(out.breath,.72*hit) end
  return
 end
 local low=f.resting or f.lying
 local ache=max(hit,clamp((m.pain-.11)*1.38,0,1))
 local weight=ease(ache/.35)
 out.pain=max(out.pain,hit,clamp(m.pain,0,1)*weight)
 out.sad=max(out.sad,ache*((low and .38 or .24)+.46*tender(m)))
 out.breath=max(out.breath,.54*hit+.42*ache)
 out.tired=max(out.tired,clamp(f.feel and f.feel.tired or 0,0,1)*.42*weight)
 out.anger=out.anger*(1-.94*weight)
 local free=1-weight
 out.joy,out.curious,out.shy,out.blush,out.calm=out.joy*free,out.curious*free,out.shy*free,out.blush*free,out.calm*free
end

-- The numbers for the natives, each 0..1, by K.MOODS. They leave out what would fight on one face: nobody smiles
-- through a wound, and curiosity needs a free mind.
function K.Moods(m,out)
 out=out or {}
 -- Even a hit just before a handoff cannot give a passive body fear, anger or a fresh voluntary breath.
 -- The native impact, jaw, eyelids and finger springs continue on their own clocks.
 if m.state=='dead' or m.state=='going' then
  for i=1,#K.MOODS do out[K.MOODS[i]]=0 end
  if m.state=='going' then
   out.fading,out.awake=clamp(m.fading or .7,0,1),clamp(m.awake,0,1)
   out.pain,out.sad,out.breath=.4*out.awake,.5*out.awake,.32*out.awake
  end
  return out
 end
 local free=max(0,1-1.6*m.distress)
 local gone=m.state=='dying' and m.fading or 0
 out.fading=clamp(gone,0,1) out.held=clamp(m.held or 0,0,1)
 out.pain=clamp(m.pain,0,1) out.fear=clamp(m.fear*(1-.35*m.acute),0,1) out.strain=clamp(m.strain,0,1)
 local toils=m.toils or 0 if toils>.02 and gone==0 then out.strain=max(out.strain,.5*toils) out.fear=max(out.fear,(.22+.32*m.timid)*toils) end
 if m.hostile then out.pain,out.fear=out.pain*.55,out.fear*.4 end
 out.anger=clamp(m.hostile and max(m.anger,.4+.55*m.pain) or m.anger*(1-.7*m.fear),0,1) out.sad=m.hostile and 0 or clamp(m.sad*(1-.5*m.acute),0,1)
 out.joy=clamp(m.joy,0,1)*free out.curious=clamp(m.curious,0,1)*max(.0,1-1.2*max(m.pain,m.strain)) out.shy=clamp(m.shy,0,1)*free
 out.tired=clamp(max(m.tired,m.drowsy*.9,m.state=='awake' and m.vigour<.4 and (.4-m.vigour)*1.6 or 0),0,1)
 out.calm=clamp(m.calm,0,1)
 out.awake=clamp(m.awake,0,1)
 out.breath=clamp(m.effort,0,1)
 out.shiver=clamp(m.wet and m.cold*.3 or m.cold*1.05-.08,0,1)
 out.tears=clamp((m.tearful-.35)*1.5,0,1) out.sweat=clamp(m.tired*.7+m.fear*.25-.35,0,1) out.blush=clamp(m.shy*1.1,0,1)*free
 if m.state=='dying' and m.plan then
  down(m,out,m.plan,hurtFace(m))
 elseif m.state=='out' and m.faint and not m.water then
  -- A temporary faint keeps its own recovery clock. An uninjured faint is weary, not painful.
  local awake=out.awake
  out.pain=clamp(max(m.pain,hurtFace(m)),0,1)*awake
  out.sad=max(out.sad,.19+.49*out.pain)*awake
  out.fear,out.strain,out.tired=out.fear*awake,out.strain*awake,max(out.tired,.18+.44*(1-awake))
  out.breath=max(out.breath,.32+.55*out.pain)*(.18+.82*awake)
  out.anger,out.calm,out.joy,out.curious,out.shy,out.blush=0,0,0,0,0,0
 elseif m.state=='awake' and m.hurtAt and not (m.f and (m.f.under or (m.f.swims or 0)>0)) then
  hurt(m,out,hurtFace(m))
 end
 return out
end

-- What a ragdoll that has no health of its own has taken: it adds up and is forgotten in some minutes. Returns the sum.
K.HARM_FADES=120
function K.Harm(m,now,amount)
 m.harm=(m.harm or 0)*exp(-(now-(m.harmAt or now))/K.HARM_FADES)+max(0,amount) m.harmAt=now
 return m.harm
end

-- What happens to her --------------------------------------------------------------------------------------------------
-- A start wears off when the same comes again soon and comes back within half a minute.
K.WEARS,K.WEARS_FOR=.6,20
local function worn(m,now,kind,lasts)
 local w=m.worn[kind]
 local n=w and w.n*exp(-(now-w.at)/(lasts or K.WEARS_FOR)) or 0
 if w then w.n,w.at=n+1,now else m.worn[kind]={n=1,at=now} end
 return K.WEARS^n
end
local function rouse(m,now)
 m.drowsy=0 m.alone=0 m.lies=0
 if m.state=='asleep' then K.SetState(m,now,'awake') K.Do(m,now,{ev='wake',s=.6,tag='wake'}) return true end
end
local HAPPEN={}
K.HAPPEN=HAPPEN
-- strength 0..1; o (may be nil): dir, bone, by (a key for K.Trust, usually the entity), pos, quiet. Returns the act that shows
-- it at once (already given out: the caller sends it), or nil. Later parts of the reaction lie in the queue.
function K.Happen(m,now,kind,s,o)
 local f=HAPPEN[kind]
 if not f or (m.state=='dead' or m.state=='going') and not K.TOUCHES[kind] then return nil end
 if (absent(m) or m.plan and m.plan.release) and (kind=='lift' or kind=='release' or kind=='drop') then return nil end
 s=clamp(tonumber(s) or .5,0,1) o=o or K.NOTHING
 local act=f(m,now,s,o)
 m.last[kind]=now
 if o.quiet then K.Drop(m,'cry') end
 return act
end
K.NOTHING={}
-- The air in somebody who does not breathe by her own will: what presses her chest or belly pushes some of it out through her throat, a second
-- blow at once finds little, and the ribs that spring back draw some in again (three seconds). The dead have less, and after some minutes hardly
-- any. kind, part, s: the blow. Returns how much goes out, and how much there was (0..1).
K.AIR_BACK=3
function K.Lungs(m,now)
 local dead=m.state=='dead' and now-m.stateAt or 0
 local full=dead>180 and .4 or dead>0 and .8 or 1
 local l=m.lungs if not l then l={v=full,at=now} m.lungs=l end
 l.v=full+(l.v-full)*exp(-max(0,now-l.at)/K.AIR_BACK) l.at=now
 return l.v
end
function K.Pressed(m,now,kind,part,s)
 local trunk=part=='chest' or part=='belly'
 local share=kind=='hit' and (trunk and .35+.35*s or part=='head' and .1 or 0) or kind=='press' and (trunk or part==nil) and .5 or kind=='land' and (trunk and .25+.3*s or part==nil and .2+.25*s or 0) or 0
 if share<=0 then return 0,K.Lungs(m,now) end
 local was=K.Lungs(m,now) local air=was*share
 m.lungs.v=was-air
 return air,was
end
-- What still shows on somebody who is dead: what is done to her body.
K.TOUCHES={hit=true,land=true,press=true}
-- The voice comes after the jolt: the body first, then the breath, then the sound (a tenth to a quarter of a second).
local function cry(m,now,moment,vs) if moment then K.Do(m,now+rand(m,.08,.19)*(1.35-.7*m.tempo),{v=moment,vs=vs,tag='cry'}) end end
local function hurtWord(m,s,now) if m.state=='dying' and now-m.stateAt>.3 or m.vigour<.34 or m.floor>.17 and s<.6 then return 'hurt4' end return s>.66 and 'hurt3' or s>.34 and 'hurt2' or 'hurt1' end

-- A shot, a blow, a burn.
function HAPPEN.hit(m,now,s,o)
 if absent(m) then
  -- Nobody is at home. The flesh answers by the blow: the face (the natives), the air (K.Pressed), and the limb jerks: with all its nerves for
  -- as long as they live (life_last.lua), and by two fifths as something soft gives that is struck, for as long as she lies there.
  local nerves=mmdhl.life.last.Reflex(m,now)
  local hard=clamp(o.blow and o.blow+.11 or .25+.75*s,.2,1)
  -- (A current draws every muscle together while it lasts, whoever is at home.)
  if o.kind=='shock' and nerves>0 then return {ev='hit',s=.4+.5*s,dir=o.dir,bone=o.bone,pose='shocked',give=.5+.5*s,hold=.12+.3*s,shake=2.5+3*s} end
  return {ev='hit',s=hard,dir=o.dir,bone=o.bone,pose=o.bone and 'jerk' or nil,k=(.4+.6*nerves)*(.35+.75*hard),left=chance(m,.5)}
 end
 rouse(m,now)
 local burst=m.last.hit and now-m.last.hit<.5
 local feels=clamp(s*(1.2-.42*m.tough),0,1)
 m.acute=min(1,max(m.acute,.24+.76*feels)+.1*m.acute)
 hurtAt(m,now)
 m.wound=min(1,m.wound+(.3+.55*feels)*(1-m.wound))
 m.woundFor=max(m.woundFor*.8,8+17*feels)
 m.sore=min(1,m.sore+.2+.4*feels)
 m.fear=min(1,m.fear+(.12+.34*s)*(.35+m.timid))
 m.effort=min(1,m.effort+.14+.3*s)
 m.anger=min(1,m.anger+s*max(0,m.tough-.45)*1.3)
 m.joyUp,m.joy,m.curious,m.shy,m.calm=0,0,0,0,0
 m.vigour=max(0,m.vigour-(.05+.2*s))
 if o.bone then m.hitBone=o.bone end
 if o.by~=nil then K.AddTrust(m,o.by,-(.22+.3*s)) m.by=o.by m.byAt=now end
 -- What one sees is both: how hard the body is struck (o.blow: a pistol's shot .4, a shotgun's 1) and how much it hurts.
 local hurts=.25+.75*feels
 local act={ev='hit',s=clamp(o.blow and .55*o.blow+.45*hurts or hurts,0,1),dir=o.dir,bone=o.bone,pose='flinch'}
 if m.plan and m.plan.release then return act end
 -- (Whoever burns cries out three times, and then only now and then, with less in it.)
 local word=hurtWord(m,s,now)
 if o.kind=='fire' then
  if now-(m.burnedAt or -99)>6 then m.burns=0 end m.burnedAt=now
  if m.burns>=3 then if now<(m.burnCry or 0) then word=nil else word=word=='hurt4' and word or 'strain' end end
  if word then m.burns=m.burns+1 m.burnCry=now+rand(m,3,5) end
 end
 -- (And who is dying has no cry left for every hit.)
 if m.state=='dying' and word then if now<(m.criedAt or 0) then word=nil else m.criedAt=now+rand(m,3.5,6) if m.plan then m.plan.sayAt=max(m.plan.sayAt or 0,now+rand(m,3,5)) end end end
 if word and (not burst or s>.6) then K.Drop(m,'cry') cry(m,now,word,s) end
 if not burst then
  K.Drop(m,'hit') K.Drop(m,'idle') K.Drop(m,'relief') K.Drop(m,'photo')
  -- Where does it hurt, who was that: the timid look at the wound first, the brave at who did it.
  local wound=o.bone and {bone=o.bone,kind='wound',interest=.75,key='wound'} or nil
  local who=o.by~=nil and {ent=o.by,kind='threat',interest=m.timid>.72 and chance(m,.5) and -.45 or .9,key=o.by} or nil
  local first,second=wound,who
  if who and (not wound or chance(m,.25+.6*m.tough)) then first,second=who,wound end
  local t=now+rand(m,.26,.5)
  if first then K.Do(m,t,{look=first,seconds=span(m,1.15),tag='hit'}) t=t+rand(m,.9,1.6) end
  if second then K.Do(m,t,{look=second,seconds=span(m,1.7),tag='hit'}) t=t+rand(m,1.4,2.4) end
  if first and s>.3 and chance(m,.6) then K.Do(m,t,{look=first==wound and wound or who or wound,seconds=span(m,1.2),tag='hit'}) end
  -- The second pain: a breath through the teeth, and the hand goes to the place.
  if s>.18 then K.Do(m,now+rand(m,.95,1.5),{v=s>.5 and 'strain' or 'in3',vs=.35+.3*s,pose='wound',bone=o.bone,s=s,tag='hit'}) end
  -- In the half minute after it she looks at the place now and then, once with her hand on it, when nothing else holds her eyes (mild).
  K.Drop(m,'sore')
  if o.bone and s>.18 and m.state=='awake' then
   local after=now+rand(m,7,10.5)
   for n=1,s>.45 and 3 or 2 do
    K.Do(m,after,{mild=true,look={bone=o.bone,kind='wound',interest=.45,key='wound'},seconds=span(m,1.1),pose=n==2 and 'wound' or nil,bone=o.bone,s=.3,tag='sore'})
    after=after+rand(m,7,11)
   end
  end
  -- And some seconds later fingers twitch, or, when it has been a lot, a lid.
  if s>.2 and chance(m,.55) then K.Do(m,now+rand(m,1.6,6),{ev='nerve',shows=m.sore>.6 and chance(m,.35) and 'head' or 'hand',left=chance(m,.5),s=.3+.4*s,tag='hit'}) end
 end
 -- A ragdoll that has had too much goes under for a while.
 if m.vigour<=.04 and m.state=='awake' and not (m.f and m.f.health) then K.Happen(m,now,'faint',.6+.4*s) end
 return act
end
-- Something goes past her, a bang, somebody behind her. o.dir: away from it.
local function start(kind,event)
 HAPPEN[kind]=function(m,now,s,o)
  if absent(m) or m.state=='dying' then return nil end
  local big=clamp(s*(.5+.8*m.timid)*(1+.55*m.fear)*worn(m,now,kind),0,1)
  if m.state=='asleep' then if big<.2 then return nil end rouse(m,now) end
  m.drowsy,m.alone=0,0
  m.fear=min(1,m.fear+.5*big*(.4+.8*m.timid)) m.effort=min(1,m.effort+.22*big)
  m.calm=m.calm*(1-.8*big) m.joyUp=m.joyUp*(1-big)
  if big<.12 then
   -- Known by now: a glance at most.
   if (o.by~=nil or o.pos) and chance(m,.35) then K.Do(m,now+rand(m,.2,.5),{look={ent=o.by,pos=o.pos,kind='sound',interest=.3,key=o.by or 'sound'},seconds=span(m,.8),tag='start'}) end
   return nil
  end
  K.Drop(m,'start') K.Drop(m,'idle')
  if o.by~=nil or o.pos then
   K.Do(m,now+rand(m,.16,.36)*(1.35-.7*m.tempo),{look={ent=o.by,pos=o.pos,kind=big>.4 and 'threat' or 'sound',interest=.55+.4*big,key=o.by or 'sound'},seconds=span(m,1.2+big),tag='start'})
  end
  -- (Something heavy right beside her: a gasp in any temper, and a start one sees.)
  local least=o.crash and big>.14 and .42 or 0
  if big>.34 or least>0 then cry(m,now,'startle',max(big,least)) end
  -- It did no harm: a hand to her heart, while the breath comes back.
  if big>.42 and m.pain<.2 and chance(m,.3+.6*m.timid) then K.Do(m,now+rand(m,.75,1.25),{ev='hold',s=rand(m,.07,.16),bone='chest',tag='start'}) end
  return {ev=event,s=max(big,least),dir=o.dir,pose=big>.45 and 'duck' or nil,gesture=big>.5 and chance(m,.3+.6*m.timid) and 'guard' or nil}
 end
end
start('miss','miss') start('startle','startle') start('bang','startle')

function HAPPEN.lift(m,now,s,o)
 if absent(m) then return nil end
 rouse(m,now)
 K.Drop(m)
 -- (Somebody who poses her takes hold of her again and again: she gets used to it and lets them.)
 local fresh=worn(m,now,'lift',45)
 m.fresh=fresh
 s=s*fresh
 m.fear=min(1,m.fear+(.1*fresh+.3*s)*(.3+m.timid)*(o.by~=nil and 1-.4*max(0,K.Trust(m,o.by)) or 1)) m.effort=min(1,m.effort+.12) m.curious=min(1,m.curious+.25)
 if o.by~=nil then K.Do(m,now+rand(m,.22,.5),{look={ent=o.by,kind='holder',interest=.85,key=o.by},seconds=span(m,1.7),tag='lift'}) end
 if chance(m,.75*fresh) then cry(m,now,m.timid>.55 and 'startle' or 'effort',.5+.4*s) end
 return {ev='lift',s=clamp((.4+.6*s)*(.3+.7*fresh),0,1),dir=o.dir,pose=fresh>.5 and 'tuck' or nil}
end
-- Let go: gently on the ground, or in the air.
function HAPPEN.release(m,now,s,o)
 if absent(m) then return nil end
 K.Drop(m,'lift') K.Drop(m,'strain')
 m.peak=0 m.reliefAt=now+6 m.strain=m.strain*.4 m.fear=m.fear*.6
 m.joyUp=min(1,m.joyUp+.1+.16*m.warm)
 if o.by~=nil then
  K.AddTrust(m,o.by,.05)
  K.Do(m,now+rand(m,.5,1.1),{look={ent=o.by,kind='player',interest=.7,key=o.by},seconds=span(m,1.9),tag='idle'})
 end
 K.Do(m,now+rand(m,.2,.5),{ev='sigh',s=clamp(.35+.55*s,0,1),v='sigh',vs=.6,tag='cry'})
 return {ev='release',s=clamp(.35+.65*s,0,1),pose='settle'}
end
function HAPPEN.drop(m,now,s,o)
 if absent(m) then return nil end
 K.Drop(m,'lift') K.Drop(m,'strain')
 m.fear=min(1,m.fear+(.2+.5*s)*(.45+.6*m.timid))
 if o.by~=nil and s>.45 then K.AddTrust(m,o.by,-.08) end
 if s>.3 then cry(m,now,'drop',s) end
 return {ev='drop',s=clamp(.3+.6*s,0,1),dir=o.dir,pose='brace'}
end
function HAPPEN.land(m,now,s,o)
 if absent(m) then
  -- (Part by part here too, the trunk by itself: a leg first, and then it, softer perhaps, but it is what presses her air out.)
  local group=(o.part=='chest' or o.part=='belly') and 'trunk' or 'limb' m.fell=m.fell or {}
  local last=m.fell[group] local before=last and now-last.at<.4 and last.s or 0
  if s<before*1.35+(before>0 and .04 or 0) then return nil end
  m.fell[group]={s=s,at=now}
  return {ev='land',s=.3+.6*s,dir=o.dir,bone=o.bone}
 end
 -- A body lands part by part: only a harder blow than the last is told again.
 local before=m.last.land and now-m.last.land<.5 and m.landed or 0
 if s<before*1.35+(before>0 and .04 or 0) then return nil end
 m.landed=s
 if s>.1 or m.state~='asleep' then rouse(m,now) end
 local feels=clamp((s-.1)*(1.15-.4*m.tough),0,1)
 if feels>.05 then
  m.acute=min(1,max(m.acute,.12+.7*feels)) m.wound=min(1,m.wound+.5*feels*feels*(1-m.wound)) m.sore=min(1,m.sore+.3*feels)
  if s>.3 then hurtAt(m,now) K.Drop(m,'idle') K.Drop(m,'photo') end
  m.woundFor=max(m.woundFor*.8,5+12*feels) m.effort=min(1,m.effort+.16*s) m.vigour=max(0,m.vigour-.3*feels*feels)
 end
 K.Drop(m,'start')
 -- A hard one: a moment to get the breath back, and a hand goes to what struck the ground.
 if s>.3 and not (m.plan and m.plan.release) then K.Drop(m,'land') K.Do(m,now+rand(m,.8,1.5),{v=chance(m,.6) and 'in3' or 'tired',vs=.3+.3*s,pose='wound',bone=o.bone,s=s,tag='land'}) end
 if m.vigour<=.04 and m.state=='awake' and not (m.f and m.f.health) then K.Happen(m,now,'faint',s) end
 return {ev='land',s=s,dir=o.dir,bone=o.bone,v=s>.16 and (s>.72 and 'hurt2' or 'land') or nil,vs=s}
end
-- Somebody steps on her, or something falls on her and stays (life_burden.lua). o.part: where, o.by: who.
function HAPPEN.press(m,now,s,o)
 local trunk=o.part==nil or o.part=='chest' or o.part=='belly'
 if absent(m) then
  -- (What air she has goes out of her: K.Pressed.)
  local nerves=mmdhl.life.last.Reflex(m,now)
  return {ev='press',s=clamp(.3+.5*s,0,1)*(trunk and 1 or .6),dir=o.dir,bone=o.bone,pose=trunk and 'pressed' or 'jerk',k=(.4+.6*nerves)*.6,left=chance(m,.5)}
 end
 rouse(m,now) K.Drop(m,'idle')
 local fresh=worn(m,now,'press',30)
 m.strain=min(1,m.strain+.25+.3*s) m.effort=min(1,m.effort+.15+.2*s) m.fear=min(1,m.fear+.22*s*(.3+m.timid)) m.acute=max(m.acute,.2*s)
 if o.by~=nil then
  K.AddTrust(m,o.by,-.07*fresh)
  K.Do(m,now+rand(m,.2,.45),{look={ent=o.by,kind='holder',interest=.85,key=o.by},seconds=span(m,1.9),tag='press'})
 end
 return {ev='press',s=clamp(.4+.6*s,0,1),dir=o.dir,bone=o.bone,v=trunk and 'press' or 'strain',vs=.4+.4*s}
end
function HAPPEN.cold(m,now,s,o)
 if absent(m) or m.last.cold and now-m.last.cold<4 then return nil end
 rouse(m,now)
 m.cold=max(m.cold,.25+.3*s) m.effort=min(1,m.effort+.25+.2*s) m.fear=min(1,m.fear+.12*(.4+m.timid))
 return {ev='cold',s=clamp(.45+.5*s,0,1),v='cold',vs=.5+.4*s}
end
function HAPPEN.air(m,now,s,o)
 if m.state=='dead' or m.last.air and now-m.last.air<3 then return nil end
 if m.state=='out' then m.outTill=min(m.outTill or now,now+rand(m,2.5,5)) return {ev='air',s=.5,v='air',vs=.4} end
 m.effort=min(1,m.effort+.2+.3*s)
 -- (The gasp has a second to itself.)
 if s>.3 then K.Do(m,now+rand(m,1.2,1.8),{ev='cough',s=.4+.5*s,v='cough',vs=s,tag='air'}) end
 if s>.55 then K.Do(m,now+rand(m,2.8,4),{ev='cough',s=.3+.3*s,v='cough',vs=.5*s,tag='air'}) end
 K.Do(m,now+rand(m,3.6,6),{v='shiver',vs=.5,tag='air'})
 return {ev='air',s=clamp(.4+.6*s,0,1),v='air',vs=.5+.5*s}
end
-- Somebody touches her, softly.
function HAPPEN.touch(m,now,s,o)
 if absent(m) then return nil end
 local slept=rouse(m,now)
 m.curious=min(1,m.curious+.35)
 if o.by~=nil then K.Do(m,now+rand(m,.15,.4),{look={ent=o.by,kind='player',interest=.75,key=o.by},seconds=span(m,1.8),tag='idle'}) end
 if slept or m.distress>.3 then return nil end
 return {ev=chance(m,.5) and 'blink' or nil,s=.5,v=chance(m,.4) and (chance(m,.5) and 'hum' or 'oh') or nil,vs=.3}
end
-- Somebody walks into her: more than a touch, less than a blow.
function HAPPEN.bump(m,now,s,o)
 if absent(m) or m.state=='dying' then return nil end
 rouse(m,now) K.Drop(m,'idle')
 local big=s*worn(m,now,'bump')
 m.curious=min(1,m.curious+.2*big)
 if o.by~=nil then K.Do(m,now+rand(m,.14,.34),{look={ent=o.by,kind='player',interest=.8,key=o.by},seconds=span(m,1.5),tag='idle'}) end
 if big<.12 then return nil end
 return {ev='startle',s=clamp(big*(.35+.5*m.timid),0,1),dir=o.dir,v=big>.3 and chance(m,.6) and 'oh' or nil,vs=.4}
end
-- A light right into her eyes: she blinks and turns away from it, and gets used to it.
function HAPPEN.dazzle(m,now,s,o)
 if m.state~='awake' or m.distress>.5 then return nil end
 local big=s*worn(m,now,'dazzle')
 if big<.15 then return nil end
 K.Drop(m,'idle')
 K.Do(m,now+rand(m,.1,.25),{look={ent=o.by,pos=o.pos,kind='sound',interest=-.55*big-.2,key='light'},seconds=span(m,1.1),tag='idle'})
 return {ev='blink',s=1}
end
-- A greeting: a wave, a bow, a friendly key. Everybody answers in her own way.
function HAPPEN.greet(m,now,s,o)
 if absent(m) or m.state=='dying' then return nil end
 local slept=rouse(m,now)
 if m.distress>.42 then return nil end
 K.Drop(m,'idle')
 local by=o.by
 if by~=nil then K.AddTrust(m,by,.1) K.Freshen(m,by,.7) end
 local trust=by~=nil and K.Trust(m,by) or .3
 local t=now+(slept and .9 or rand(m,.18,.42))*(1.4-.8*m.tempo)
 if trust<-.15 then
  -- She has not forgotten.
  K.Do(m,t,{look={ent=by,kind='player',interest=m.timid>.5 and -.4 or .7,key=by},seconds=span(m,1.6),tag='idle'})
  return nil
 end
 K.Do(m,t,{look={ent=by,kind='player',interest=.92,key=by},seconds=span(m,3.4,.25),tag='idle'})
 m.joyUp=min(1,m.joyUp+.26+.42*m.warm) m.curious=min(1,m.curious+.2)
 local t2=t+rand(m,.22,.5)
 -- (Greeted again and again she still nods, but does not answer aloud each time.)
 local aloud=worn(m,now,'greet',90)
 -- (how: what the player did. A wave is waved back by whoever is glad and quick enough, a laugh is catching.)
 local how=o.how
 if how=='laugh' and m.warm>.35 and chance(m,.4+.5*m.warm) then K.Do(m,t2,{ev='laugh',s=.35+.4*m.lively,v=chance(m,aloud) and 'laugh' or nil,vs=.5,tag='idle'})
 elseif how=='wave' and m.warm>.3 and chance(m,.15+.45*m.warm+.35*m.lively) then K.Do(m,t2,{ev='nod',s=.3,gesture='wave',v=chance(m,.6*aloud) and 'yes' or nil,vs=.4,tag='idle'})
 elseif m.timid>.72 then m.shy=min(1,m.shy+.55) K.Do(m,t2,{ev='nod',s=.35,v=chance(m,.6*aloud) and 'yes' or nil,vs=.25,tag='idle'})
 elseif m.warm<.32 then K.Do(m,t2,{ev='nod',s=.4,tag='idle'})
 elseif m.lively>.7 and chance(m,.5) then K.Do(m,t2,{ev='tilt',s=.6,v=chance(m,aloud) and (chance(m,.55) and 'laugh' or 'yes') or nil,vs=.5,tag='idle'})
 else K.Do(m,t2,{ev=chance(m,.65) and 'nod' or 'tilt',s=.5,v=chance(m,aloud) and (chance(m,.7) and 'yes' or 'oh') or nil,vs=.4,tag='idle'}) end
 return nil
end
-- Somebody begins to dance before her.
function HAPPEN.dance(m,now,s,o)
 if m.state~='awake' or m.distress>.35 then return nil end
 K.Drop(m,'idle')
 m.curious=min(1,m.curious+.25) m.joyUp=min(1,m.joyUp+.12+.3*m.warm)
 K.Do(m,now+rand(m,.25,.8)*(1.4-.8*m.tempo),{look={ent=o.by,kind='dance',interest=.82,key=o.by},seconds=span(m,4.6,.25),tag='idle'})
 return nil
end
-- Somebody comes into her sight.
function HAPPEN.notice(m,now,s,o)
 if absent(m) or m.state=='dying' or m.distress>.4 then return nil end
 local by=o.by
 m.curious=min(1,m.curious+.3+.25*s) m.drowsy=m.drowsy*.3 m.alone=0 m.lies=min(m.lies,6)
 local trust=by~=nil and K.Trust(m,by) or .3
 local t=now+rand(m,.2,.7)*(1.45-.8*m.tempo)
 K.Do(m,t,{look={ent=by,pos=o.pos,kind='player',interest=clamp(.5+.35*s,0,1),key=by},seconds=span(m,2.6*(1.15-.5*m.timid)),tag='idle'})
 if by~=nil then K.SeenFor(m,by,now,2) end
 if trust<-.15 then m.fear=min(1,m.fear+.3*(.3+m.timid)) return nil end
 if chance(m,.3+.5*m.warm) then
  m.joyUp=min(1,m.joyUp+.16+.24*m.warm*s)
  if chance(m,.45) then K.Do(m,t+rand(m,.45,.95),{ev=chance(m,.5) and 'nod' or 'tilt',s=.35,v=chance(m,.4) and (chance(m,.5) and 'oh' or 'hum') or nil,vs=.3,own=true,tag='idle'}) end
 end
 return nil
end
-- A camera is pointed at her.
function HAPPEN.photo(m,now,s,o)
 if m.state~='awake' or m.distress>.4 then return nil end
 K.Drop(m,'idle')
 K.Do(m,now+rand(m,.2,.45),{look={ent=o.by,kind='lens',interest=1,key=o.by},seconds=span(m,5,.2),tag='photo'})
 if m.warm<.3 then K.Do(m,now+rand(m,.8,1.4),{ev='tilt',s=.3,tag='photo'}) return nil end
 if m.timid>.75 then m.shy=min(1,m.shy+.6) end
 m.joyUp=min(1,m.joyUp+.34+.5*m.warm)
 K.Do(m,now+rand(m,.7,1.2),{ev=m.lively>.55 and chance(m,.45) and 'wink' or 'tilt',s=.7,v=chance(m,.35) and 'laugh' or nil,vs=.35,tag='photo'})
 return nil
end
-- One of those near her is hurt (o.by: who), o.from: who did it.
function HAPPEN.friend(m,now,s,o)
 if m.state~='awake' or m.pain>.6 then return nil end
 rouse(m,now) K.Drop(m,'idle') K.Drop(m,'start')
 local t=now+rand(m,.16,.45)*(1.4-.8*m.tempo)
 m.fear=min(1,m.fear+.34*s*(.3+m.timid)) m.sad=min(1,m.sad+(.1+.22*s)*(.4+m.warm)) m.effort=min(1,m.effort+.15*s) m.calm=m.calm*.4 m.joyUp=0
 if o.from~=nil then K.AddTrust(m,o.from,-.12-.1*s) m.anger=min(1,m.anger+.5*s*max(0,m.tough-.4)) end
 K.Do(m,t,{look={ent=o.by,kind='hurt',interest=.92,key=o.by},seconds=span(m,1.7+1.4*s),v=s>.45 and chance(m,.45) and 'startle' or nil,vs=.4,tag='friend'})
 if o.from~=nil and chance(m,.4+.5*m.tough) then K.Do(m,t+rand(m,1.3,2.4),{look={ent=o.from,kind='threat',interest=m.timid>.7 and -.4 or .85,key=o.from},seconds=span(m,1.5),tag='friend'}) end
 return {ev='startle',s=clamp(s*(.3+.4*m.timid),0,1),dir=o.dir}
end
function HAPPEN.loss(m,now,s,o)
 if m.state~='awake' then return nil end
 K.Drop(m,'idle')
 m.sad=min(1,m.sad+.35+.4*m.warm) m.fear=min(1,m.fear+.3*(.3+m.timid)) m.calm=0 m.joyUp=0
 K.Do(m,now+rand(m,.2,.5),{look={ent=o.by,kind='hurt',interest=.95,key=o.by},seconds=span(m,4),v=chance(m,.7) and 'startle' or 'fear',vs=.6,tag='friend'})
 K.Do(m,now+rand(m,5,8),{ev='sigh',s=.6,v='tired',vs=.4,tag='friend'})
 return {ev='gasp',s=.5}
end
-- Somebody helped her: health given back.
function HAPPEN.heal(m,now,s,o)
 if m.state=='dead' then return nil end
 if m.hurtAt then m.hurtPeak=m.hurtPeak*(1-.8*s) end
 m.acute=m.acute*.2 m.wound=m.wound*(1-.7*s) m.sore=m.sore*(1-.5*s) m.fear=m.fear*.6 m.vigour=min(1,m.vigour+.5*s) m.peak=0
 m.joyUp=min(1,m.joyUp+.2+.3*m.warm)
 if o.by~=nil then K.AddTrust(m,o.by,.3) K.Do(m,now+rand(m,.4,.8),{look={ent=o.by,kind='player',interest=.9,key=o.by},seconds=span(m,2.6),tag='idle'}) end
 K.Do(m,now+rand(m,1.2,1.8),{ev='nod',s=.4,v='yes',vs=.4,tag='idle'})
 return {ev='sigh',s=.55,v='sigh',vs=.5}
end
-- A short pull of her own: standing up, a kick, catching herself.
function HAPPEN.effort(m,now,s,o)
 if absent(m) then return nil end
 m.effort=min(1,m.effort+.1+.14*s) m.strain=min(1,m.strain+.25*s)
 return {ev='effort',s=clamp(.3+.7*s,0,1),v=chance(m,.35+.5*s) and 'effort' or nil,vs=s}
end
function HAPPEN.rise(m,now,s,o)
 if absent(m) then return nil end
 rouse(m,now) K.Drop(m,'hit')
 m.effort=min(1,m.effort+.2+.25*s) m.strain=min(1,m.strain+.4+.3*s)
 return {ev='effort',s=clamp(.4+.6*s,0,1),v='effort',vs=.4+.5*s}
end
function HAPPEN.sigh(m,now,s) m.peak=0 m.reliefAt=now+8 return {ev='sigh',s=s,v='sigh',vs=.5} end
function HAPPEN.faint(m,now,s)
 if absent(m) or m.state=='dying' then return nil end
 K.SetState(m,now,'out') m.outTill=now+span(m,9+9*s,.25) K.Drop(m)
 mmdhl.life.last.Faint(m,now,s)
 return nil
end
function HAPPEN.wake(m,now,s,o)
 if m.state=='dead' or m.state=='dying' or m.state=='going' or m.water and m.water.gone then return nil end
 local was=m.state
 K.SetState(m,now,'awake') m.drowsy,m.alone=0,0 m.vigour=max(m.vigour,.3) m.nextIdle=now+span(m,4)
 if was=='awake' then return nil end
 if o and o.by~=nil then K.Do(m,now+rand(m,.9,1.6),{look={ent=o.by,kind='player',interest=.75,key=o.by},seconds=span(m,2.6),tag='idle'}) end
 if was=='asleep' and chance(m,.5) then K.Do(m,now+rand(m,2.6,4.2),{ev='yawn',s=.5,v='yawn',vs=.3,own=true,tag='idle'}) end
 return {ev='wake',s=was=='out' and .8 or .45,v=was=='out' and 'in3' or nil,vs=.4,pose='settle',hands=was=='out' and {'auto','auto'} or nil}
end
-- The end begins. s: how sudden (1: at once); seconds: how long she holds on, about; o: what is known of it (life_last.lua, which
-- has the last moments from here on).
function K.Die(m,now,s,seconds,o)
 if m.state=='dying' or m.state=='going' or m.state=='dead' then return end
 s=clamp(s or 0,0,1)
 K.SetState(m,now,'dying') K.Drop(m)
 m.water,m.held,m.underFor=nil,0,0
 m.joyUp,m.joy,m.curious,m.shy,m.drowsy,m.calm=0,0,0,0,0,0
 m.fading=.1
 m.acute=max(m.acute,.6*(1-s)) m.wound=max(m.wound,.7*(1-s)) m.woundFor=30
 m.sad=max(m.sad,.12+.2*m.warm*(1-s))
 mmdhl.life.last.Begin(m,now,s,seconds,o)
end
-- Alive again, whatever was: brought to life from her menu, or helped in time.
function K.Revive(m,now,vigour)
 m.plan,m.water,m.at=nil,nil,now m.fading,m.held,m.harm,m.air,m.underFor=0,0,0,1,0
 K.Drop(m) K.SetState(m,now,'awake')
 m.hurtAt,m.hurtPeak,m.puff,m.lungs=nil,nil,nil,nil
 m.last.hit,m.last.land,m.fell=nil,nil,nil
 m.spokeAt,m.spokeTill,m.spokeRank=-100,-100,-1
 m.ongoingAt,m.ongoing,m.ongoingN,m.last['v:sigh']=nil,nil,nil,nil
 if m.look then K.LookAway(m,now,.4) end
 m.sore,m.pain,m.peak,m.distress,m.sad,m.anger,m.fear,m.strain,m.tearful,m.effort=0,0,0,0,0,0,0,0,0,0
 m.acute,m.wound,m.felt=0,0,0 m.vigour=max(vigour or .5,m.vigour) m.awake=1 m.drowsy,m.alone,m.lies=0,0,0 m.nextIdle=now+span(m,4) m.lookAgain=now+.4
end

-- What she does when nothing happens ----------------------------------------------------------------------------------
-- Small things, each seldom, none twice in a row (the natives sigh, swallow, blink, close a hand and shift her weight by
-- themselves: life.hpp). ctx: near (units to a person), gazed (they look at her), hands (she
-- has fingers), stands (an NPC, a player), lies (a ragdoll that may move her limbs), place (function(m,side,up): a place some way off to look at, or nil).
K.IDLE={
 {id='hand',weight=function(m,c) return c.hands and .8 or 0 end},
 {id='far',weight=function(m,c) return 1.5-.6*m.drowsy end},
 {id='sky',weight=function(m,c) return .5 end},
 {id='ground',weight=function(m,c) return .45+.5*m.timid end},
 {id='smile',weight=function(m,c) return c.near and c.near<300 and (.4+1.2*m.warm) or .12 end},
 {id='tilt',weight=function(m,c) return c.near and c.near<220 and .7+.4*m.lively or .1 end},
 {id='hum',weight=function(m,c) return (c.near and c.near<350 and .35 or .1)*(.4+m.lively) end},
 {id='sigh',weight=function(m,c) return .16+.4*m.tired end},
 {id='yawn',weight=function(m,c) return m.drowsy>.35 and 2.4*m.drowsy or m.tempo<.25 and .25 or .02 end},
 -- A hand of her own: holding her other arm (the shy, the cold), to her hair, her cheek, the back of her neck.
 {id='hold',weight=function(m,c) return c.hands and c.stands and .3+.9*m.timid+.8*m.cold or 0 end},
 {id='hair',weight=function(m,c) return c.hands and c.stands and .6+.3*m.timid+.3*m.lively or 0 end},
 {id='cheek',weight=function(m,c) return c.hands and c.stands and .2+.6*m.curious+.4*m.drowsy or 0 end},
 {id='nape',weight=function(m,c) return c.hands and c.stands and .15+.5*m.shy or 0 end},
 {id='shift',weight=function(m,c) return c.lies and .9*(1-.7*m.drowsy) or 0 end},
}
K.HANDSOME={hold=true,hair=true,cheek=true,nape=true}
local PLAY={}
K.PLAY=PLAY
function PLAY.hand(m,now)
 local left=chance(m,.5)
 K.LookAt(m,now,span(m,1.5),{bone=left and 'handL' or 'handR',kind='own',interest=.55,key='hand'})
 K.Do(m,now+rand(m,.4,.8),{hands=left and {'spread','auto'} or {'auto','spread'},tag='idle'})
 K.Do(m,now+rand(m,1.2,1.9),{hands={'auto','auto'},tag='idle'})
end
local function place(side,up,seconds,interest)
 return function(m,now,c)
  local at=c.place and c.place(m,side(m),up(m))
  if at then K.LookAt(m,now,span(m,seconds),{pos=at,kind='place',interest=interest,key='place'}) end
 end
end
PLAY.far=place(function(m) return rand(m,18,58)*(chance(m,.5) and 1 or -1) end,function(m) return rand(m,-4,7) end,2.1,.52)
PLAY.sky=place(function(m) return rand(m,-30,30) end,function(m) return rand(m,18,34) end,2.4,.55)
PLAY.ground=place(function(m) return rand(m,-28,28) end,function(m) return rand(m,-34,-18) end,1.6,.45)
function PLAY.smile(m,now) m.joyUp=min(1,m.joyUp+.2+.26*m.warm) end
function PLAY.tilt(m,now) m.curious=min(1,m.curious+.25) K.Do(m,now+rand(m,.05,.3),{ev='tilt',s=rand(m,.3,.6),tag='idle'}) end
function PLAY.hum(m,now) m.curious=min(1,m.curious+.3) K.Do(m,now+rand(m,.05,.3),{v=chance(m,.75) and 'hum' or 'oh',vs=.25,own=true,tag='idle'}) end
function PLAY.sigh(m,now) K.Do(m,now,{ev='sigh',s=rand(m,.2,.4),v=m.tired>.4 and 'tired' or chance(m,.4) and 'out1' or nil,vs=.25,own=true,tag='idle'}) end
function PLAY.yawn(m,now) K.Do(m,now,{ev='yawn',s=rand(m,.5,.9),v=chance(m,.6) and 'yawn' or nil,vs=.3,own=true,tag='idle'}) m.drowsy=max(0,m.drowsy-.12) end
-- way: where the place faces, in the way of her head: to the front, to her left (or right), up. Her eyes go with it, most times: a
-- glance aside while the hand arrives, for some moments (glance: toward the hand's side or away from it, down or up, seconds), and
-- then back to whoever is there.
local function hold(bone,lo,hi,x,y,z,glance)
 return function(m,now,c)
  local side=chance(m,.5) and 1 or -1 local s=rand(m,lo,hi)
  K.Do(m,now+rand(m,.05,.3),{ev='hold',s=s,bone=bone or side>0 and 'foreL' or 'foreR',way=x and {x,y*side,z} or nil,tag='idle'})
  local at=c and c.place and chance(m,.75) and c.place(m,side*glance[1]*rand(m,.6,1.5),glance[2]*rand(m,.6,1.4))
  if at then K.Do(m,now+rand(m,.35,.6),{look={pos=at,kind='place',interest=.55,key='place'},seconds=span(m,glance[3]),tag='idle'}) end
  m.nextIdle=max(m.nextIdle,now+K.HoldFor(s)+rand(m,2,4))
  return side
 end
end
PLAY.hold=hold(nil,.35,.95,nil,nil,nil,{18,-20,1.2})
PLAY.hair=hold('head',.05,.15,.12,1,.12,{-22,-9,1.1})
PLAY.cheek=hold('head',.2,.45,.62,.8,-.5,{-20,10,1.5})
PLAY.nape=hold('head',.08,.22,-.8,.5,-.55,{-24,-13,1.2})
-- How long a hand stays, for the strength of that event (life_client.lua asks as well).
function K.HoldFor(s) return 1.4+10.6*s end
-- One who lies there draws up a knee or lays a hand on her belly, slowly, and lets it sink again.
function PLAY.shift(m,now) K.Do(m,now,{pose=chance(m,.55) and 'knee' or 'lay',s=rand(m,.5,.9),mirror=chance(m,.5),tag='idle'}) end
function K.Idle(m,now,c,lively)
 if m.state~='awake' or m.distress>.22 or now<m.nextIdle or #m.queue>0 then return nil end
 lively=lively or 1
 if lively<=.02 then m.nextIdle=now+5 return nil end
 m.nextIdle=now+max(2.2,span(m,8.5*(1.42-.85*m.lively)/lively,.5))
 local all=0
 -- (What one sees best is a hand: somebody who watches her for half a minute has seen one.)
 local due=c.near and c.near<300 and now-(m.handAt or m.born-18)>24
 for _,a in ipairs(K.IDLE) do
  local w=a.weight(m,c)
  if due then w=K.HANDSOME[a.id] and w*8 or w*.6 end
  for i,id in ipairs(m.recent) do if id==a.id then w=i==1 and 0 or w*.08 end end
  a.w=w all=all+w
 end
 local at=rand(m,all)
 for _,a in ipairs(K.IDLE) do
  if at<a.w then
   table.insert(m.recent,1,a.id) m.recent[5]=nil
   PLAY[a.id](m,now,c)
   if K.HANDSOME[a.id] then m.handAt=now end
   return a.id
  end
  at=at-a.w
 end
end

-- Whether she may make this sound now: one at a time, a stronger one cuts a weaker one off, and quiet ones stay rare.
K.RANK={press=3,gulp=5,rattle=4,hurt3=6,hurt2=5,hurt1=4,hurt4=4,drop=4,startle=3,cold=4,air=4,land=3,fear=2,strain=2,effort=2,cough=3,shiver=1,sigh=1,tired=1,
 yawn=0,hum=0,yes=0,laugh=0,oh=0,last=6,puff1=5,puff2=5,puff3=5,sink1=5,sink2=5,sink3=5,slump1=5,slump2=5,slump3=5,in1=-1,out1=-1,in2=-1,out2=-1,in3=-1,out3=-1}
K.GAP={press=.8,gulp=3,rattle=3,hurt3=.35,hurt2=.4,hurt1=.5,hurt4=.9,startle=.6,fear=3.5,strain=1.8,effort=.7,land=.5,sigh=2,shiver=5,tired=5,cough=.7,hum=9,yes=5,laugh=14,oh=9,yawn=25,drop=1.5,puff1=.12,puff2=.12,puff3=.12,sink1=.12,sink2=.12,sink3=.12,slump1=4,slump2=4,slump3=2}
-- What comes out of somebody who is unconscious or dead; and out of one who coughs up water and comes to.
K.WITHOUT={last=true,tired=true,press=true,gulp=true,puff1=true,puff2=true,puff3=true,sink1=true,sink2=true,sink3=true,slump1=true,slump2=true,slump3=true} K.COMES={cough=true,air=true,rattle=true}
-- own: a sound nobody asked for (she hums, sighs, yawns by herself): one in 40 to 90 seconds at most, however she feels.
function K.MaySpeak(m,now,moment,own)
 local rank=K.RANK[moment]
 if not rank or (absent(m)) and not K.WITHOUT[moment] and not (m.water and m.water.coughs and K.COMES[moment]) then return false end
 if m.underFor>0 and moment~='air' and moment~='gulp' then return false end
 if now<m.spokeTill and (rank<=m.spokeRank or now-m.spokeAt<.12) then return false end
 if now-(m.last['v:'..moment] or -100)<(K.GAP[moment] or .3) then return false end
 -- The quiet ones share a rest of their own.
 if own and (now<m.ownTill or now<m.quietTill) or rank==0 and now<m.quietTill then return false end
 if rank==0 then m.quietTill=now+span(m,14*(1.5-m.lively),.4) m.ownTill=max(m.ownTill,now+rand(m,20,40)) end
 if own then m.ownTill=now+rand(m,40,90) end
 return true
end
function K.Spoke(m,now,moment,seconds)
 m.last['v:'..moment]=now m.spokeAt=now m.spokeTill=now+(seconds or .7) m.spokeRank=K.RANK[moment] or 0
end
-- She says something that is not of her own voice (a line of the game's): meanwhile nothing else.
function K.Words(m,now,seconds) m.spokeAt=now m.spokeTill=now+seconds m.spokeRank=3 m.quietTill=max(m.quietTill,now+seconds+2) K.Drop(m,'idle') end
-- What goes with what she feels while it lasts: a pressed breath when she hangs, a whimper when she is afraid, breaths one hears.
-- Returns a moment and how loud, 0..1, or nil.
function K.Ongoing(m,now)
 if m.state~='awake' or now<m.spokeTill+.25 or now<(m.ongoingAt or 0) then return nil end
 local moment
 if m.strain>.38 and m.tired<.85 then moment='strain' m.ongoingAt=now+span(m,2.6+3*m.tired,.35)
 elseif m.fear>.66 then moment='fear' m.ongoingAt=now+span(m,9,.35)
 elseif m.cold>.35 and not m.wet then moment='shiver' m.ongoingAt=now+span(m,7,.35)
 elseif m.pain>.5 and m.acute<.35 then moment='hurt4' m.ongoingAt=now+span(m,6.5,.4) end
 -- The same again and again is heard less and less: from the third time on.
 local loud=1
 if moment then
  if moment~=m.ongoing or now-(m.ongoingWas or -100)>25 then m.ongoing,m.ongoingN=moment,0 end
  m.ongoingN=m.ongoingN+1 m.ongoingWas=now
  loud=m.ongoingN>3 and .4 or m.ongoingN>2 and .6 or 1
 end
 return moment,loud
end

-- On the wire ----------------------------------------------------------------------------------------------------------
-- Two whole numbers of at most 31 bits, so that they fit a networked Int: the feelings in coarse steps, what she is and what
-- moves her. Fields: {name, bits}.
K.KINDS={'living','limp','driven','dead','dance','posed','out'}
K.KIND={} for i,name in ipairs(K.KINDS) do K.KIND[name]=i end
K.WIRE_A={{'pain',4},{'fear',4},{'strain',4},{'tired',4},{'joy',4},{'curious',3},{'sad',4},{'awake',3}}
K.WIRE_B={{'anger',3},{'shy',3},{'calm',3},{'breath',4},{'shiver',4},{'tears',2},{'sweat',2},{'blush',2}}
local function packed(fields,moods,held)
 local v,place=0,1
 for i=1,#fields do
  local name,top=fields[i][1],2^fields[i][2]-1
  local x=clamp(moods[name] or 0,0,1)*top
  local old=held[name]
  -- A step only when it is two thirds of a step away: a feeling on the edge of two steps does not flicker over the net.
  local q=old and abs(x-old)<.66 and old or floor(x+.5)
  held[name]=q
  v=v+q*place place=place*(top+1)
 end
 return v,place
end
-- moods: K.Moods' table; kind: K.KINDS; faceHeld, eyesHeld: a tool has her face, her eyes. m.steps keeps the last steps.
-- (Who is dying, or holds her breath under water, has no joy: its place says how far she is, `fading` or `held`.)
K.INSTEAD={dying='fading',going='fading',under='held'}
function K.Pack(m,moods,kind,faceHeld,eyesHeld)
 m.steps=m.steps or {}
 local state=m.state=='out' and mmdhl.life.last.Stage(m)==3 and 'going' or m.state
 local own=K.INSTEAD[state] if own then moods.joy=moods[own] or 0 end
 local a=packed(K.WIRE_A,moods,m.steps)
 local b,place=packed(K.WIRE_B,moods,m.steps)
 b=b+((K.KIND[kind] or 1)-1)*place place=place*8
 b=b+(faceHeld and place or 0) place=place*2
 b=b+(eyesHeld and place or 0) place=place*2
 -- (Whoever is unconscious under water is where the going are: life_last.lua, L.Stage.)
 b=b+((K.STATE[state] or 1)-1)*place
 return a,b
end
local function unpacked(fields,v,out)
 for i=1,#fields do
  local name,n=fields[i][1],2^fields[i][2]
  out[name]=v%n/(n-1) v=floor(v/n)
 end
 return v
end
function K.Unpack(a,b,out)
 out=out or {}
 a,b=max(0,floor(tonumber(a) or 0)),max(0,floor(tonumber(b) or 0))
 unpacked(K.WIRE_A,a,out)
 local rest=unpacked(K.WIRE_B,b,out)
 local kind=K.KINDS[rest%8+1] or 'living' rest=floor(rest/8)
 local face=rest%2==1 rest=floor(rest/2)
 local eyes=rest%2==1 rest=floor(rest/2)
 local state=K.STATES[rest%8+1] or 'awake'
 local own=K.INSTEAD[state] out.fading,out.held=0,0 if own then out[own],out.joy=out.joy,0 end
 return out,kind,face,eyes,state
end
-- Whom she looks at in one number: 0 nothing; else kind (1 an entity, 2 a bone of her own, 3 a place), its number 0..8191,
-- the interest in steps of 1/15 and a count that changes when the same look begins again.
function K.PackLook(what,number,interest,count)
 if not what then return 0 end
 return what+floor(clamp(number or 0,0,8191))*4+floor(clamp(interest,-1,1)*15+15.5)*32768+(count%16)*1048576
end
function K.UnpackLook(v)
 v=max(0,floor(tonumber(v) or 0))
 local what=v%4 if what==0 then return nil end
 return what,floor(v/4)%8192,(floor(v/32768)%32-15)/15
end
-- Who she is in one number: the seed of her rhythm, her temper, her voice (its place in the list; 0: none), and what her
-- hands do when nothing else is asked of them (K.GRIPS).
K.GRIPS={[0]={'auto','auto'},{'support','grip'},{'auto','grip'},{'grip','auto'},{'grip','grip'},{'leave','leave'},{'leave','auto'},{'auto','leave'}} -- left, right
K.GRIP={none=0,long=1,one=2,left=3,both=4,leave=5,leaveL=6,leaveR=7}
function K.PackWho(seed,temper,voice,grips) return seed%65536+(clamp(temper,1,8)-1)*65536+clamp(floor(voice or 0),0,255)*524288+clamp(floor(grips or 0),0,15)*134217728 end
function K.UnpackWho(v) v=max(0,floor(tonumber(v) or 0)) return v%65536,floor(v/65536)%8+1,floor(v/524288)%256,floor(v/134217728)%16 end
return K
