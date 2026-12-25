-- Under water (the life layer; ADR 0565): a character whose mouth is under water holds her breath and tries to get her face out;
-- when the air runs out she fights for it, in waves; then one last gulp, and she is unconscious. Taken out in time and laid
-- down she coughs up water and comes to, weak and cold; the use key on her chest three times does it at once. Too late, and she
-- is dead. The mouth counts, not the head's middle: face down in ten centimetres of water is under it, floating on the back is
-- not.
--
-- Arithmetic only, no call into the game. The mind (life_model.lua) steps it with what the server found: f.mouth (her mouth is
-- under water), f.hold (seconds an easy breath lasts), f.back (seconds in which she can be brought back; 0: she only faints).
-- m.water is the record of one time under water: {since=, air= 1..0, hold=, limp=, gone=, dry=, ...}; m.held 0..1 is how badly
-- she needs air, for the natives. Acts carry bubbles= ('few', 'string', 'burst', 'last') and spit= (water coughed up, 0..1).
mmdhl=mmdhl or {}
mmdhl.life=mmdhl.life or {}
local K=mmdhl.life.model
local D=mmdhl.life.drown or {} mmdhl.life.drown=D
local min,max=math.min,math.max
local rand,clamp=K.Rand,K.Clamp
local function chance(m,p) return rand(m)<p end
D.FIGHTS=.45   -- share of the air left when holding on turns into fighting for it
D.RECOVERS=7   -- seconds of breathing until she has all of it again
-- How long she can hold her breath now: less when out of breath, afraid or hurt.
function D.Hold(m,seconds)
 return max(3,seconds*(1-.35*m.effort)*(1.05-.3*m.timid+.15*m.tough)*(.45+.55*m.vigour)*rand(m,.88,1.12))
end
-- What becomes of her now: 'hold', 'struggle', 'out' (unconscious), 'back' (she comes to), 'gone' (dead), nil. And the strength
-- of this wave of fighting, 0..1.
function D.Stage(m)
 local w=m.water if not w then return nil end
 if m.state=='dead' then return 'gone' end
 if w.gone then return w.coughs and 'back' or 'out' end
 if m.state~='under' then return nil end
 return w.air<D.FIGHTS and 'struggle' or 'hold',w.force or 0
end
local function begins(m,now,f)
 local w={since=now,air=m.air or 1}
 m.water=w
 w.hold=D.Hold(m,f.hold or 15)
 -- Whoever is unconscious or badly hurt does not fight.
 w.limp=m.state=='out' or m.vigour<.14
 if w.limp then
  if m.state~='out' then K.SetState(m,now,'out') K.Drop(m) K.LookAway(m,now,0) end
  m.outTill=1e12
  K.Do(m,now+rand(m,.3,.9),{bubbles='string',s=.4,tag='water'})
 else
  K.SetState(m,now,'under') K.Drop(m) m.drowsy,m.lies=0,0
  K.Do(m,now+rand(m,.1,.4),{bubbles='few',s=.4,tag='water'})
  w.next=now+rand(m,2.5,5)
 end
 return w
end
local function under(m,now,dt,f,w)
 w.dry=nil
 if w.coughs then K.Drop(m,'back') w.coughs,w.wakes,w.comes=nil,nil,nil end
 if w.gone then
  local back=f.back or 30
  if back>0 and now-w.gone>back and m.state=='out' then
   -- Too late.
   K.SetState(m,now,'dead') K.Drop(m) m.plan=nil m.awake,m.held=0,0
  end
  return
 end
 w.air=max(0,w.air-dt/(w.hold*(w.limp and .5 or 1)))
 if w.air<=0 then
  -- One shudder, and she is out; a string of bubbles.
  w.gone=now m.held=0 m.outTill=1e12 m.vigour=min(m.vigour,.2) m.cold=max(m.cold,.6)
  if m.state~='out' then K.SetState(m,now,'out') end
  K.Drop(m) K.LookAway(m,now,0)
  K.Do(m,now,w.limp and {bubbles='last',s=.5,tag='water'} or {ev='gulp',s=.8,v='gulp',bubbles='last',pose='sinks',give=.5,tag='water'})
  return
 end
 if w.limp then return end
 m.held=clamp(.14+.86*(1-w.air)^1.25,0,1)
 m.fear=max(m.fear,(.2+.5*(1-w.air))*(.5+.6*m.timid)) m.effort=min(1,m.effort+dt*.05)
 if w.air>=D.FIGHTS then
  -- She has air: a few bubbles now and then.
  if now>=w.next then w.next=now+rand(m,2.8,5.5) K.Do(m,now,{bubbles='few',s=.3,tag='water'}) end
  w.force=0
 else
  -- In waves, each a little stronger, with a moment between them in which she gathers herself.
  if not w.wave or now>=w.wave then
   local need=1-w.air/D.FIGHTS
   w.from=now w.lasts=rand(m,.9,1.7) w.wave=now+w.lasts+rand(m,.5,1.2)*(1-.5*need) w.most=.55+.45*need
   w.waves=(w.waves or 0)+1
   if w.waves==1 or chance(m,.5) then K.Do(m,now+rand(m,.1,.5),{bubbles='burst',s=.5+.5*need,tag='water'}) end
   K.Do(m,now+rand(m,0,.2),{ev='effort',s=.4+.4*need,tag='water'})
  end
  local t=(now-w.from)/w.lasts
  w.force=t<1 and w.most*math.sin(math.pi*clamp(t,0,1))^.6 or .12
  m.strain=max(m.strain,.35+.5*w.force)
 end
end
local function free(m,now,dt,f,w)
 w.dry=w.dry or now
 -- (A wave that lets her mouth out for the blink of an eye is no breath.)
 if now-w.dry<.22 then return end
 if not w.gone and not w.limp then
  -- Her face is out: a gasp, coughs, a hand over the face, a look round; out of breath for half a minute.
  local need=1-w.air
  m.air,m.airAt=w.air,now m.water,m.held=nil,0
  K.SetState(m,now,'awake') m.nextIdle=now+8 m.underFor=0
  local act=K.Happen(m,now,'air',clamp(.2+.95*need,.2,1)) if act then act.tag='water' K.Do(m,now,act) end
  m.effort=max(m.effort,.35+.6*need) m.cold=max(m.cold,.35+.4*need)
  if need>.25 then
   K.Do(m,now+rand(m,1.5,2.4),{pose='wipe',s=.6,left=chance(m,.5),tag='water'})
   K.Do(m,now+rand(m,2.6,3.6),{finds='round',seconds=1.6,tag='water'})
  end
  return
 end
 if m.state=='dead' then m.water=nil return end
 if not w.gone then w.gone=now end
 -- Unconscious, out of the water. She lies still for a moment; then her body does what it can.
 if not w.comes then w.comes=now+rand(m,1.2,3.2) end
 if f.held or (f.speed or 0)>140 then w.comes=max(w.comes,now+.9) return end
 if not w.coughs and now>=w.comes then
  w.coughs=now
  local t=now
  local function cough(after,s) t=t+after K.Do(m,t,{ev='cough',s=s,v='cough',vs=.4+.5*s,pose='cough',spit=s,tag='back'}) end
  cough(0,1) cough(rand(m,.8,1.4),.8)
  t=t+rand(m,.9,1.4) K.Do(m,t,{ev='air',s=.55,v='rattle',instead='air',vs=.6,tag='back'})
  cough(rand(m,1.2,2),.45)
  w.wakes=t+(w.pumps and w.pumps>=3 and rand(m,.4,1) or rand(m,1.2,4))
 end
 if w.wakes and now>=w.wakes then
  -- Weak, cold, out of breath.
  m.water=nil m.air=.7 m.airAt=now m.outTill=0 m.underFor=0
  local act=K.Happen(m,now,'wake',.8,{by=f.who}) if act then act.tag='wake' K.Do(m,now,act) end
  m.vigour=max(.25,min(m.vigour,.35)) m.tired=max(m.tired,.65) m.effort=max(m.effort,.7) m.cold=max(m.cold,.9)
  -- She raises her head and shoulders, coughs once more, looks round, and draws her arms round herself (that is the cold's).
  local left=chance(m,.5)
  K.Do(m,now+rand(m,.5,.9),{pose='raise',turn=true,s=.85,left=left,slow=1.1,ev='effort',tag='wake'})
  K.Do(m,now+rand(m,2.3,2.9),{ev='cough',s=.55,v='cough',vs=.45,pose='cough',spit=.3,tag='wake'})
  K.Do(m,now+rand(m,3.8,4.6),{pose='wipe',s=.6,left=not left,tag='wake'})
  K.Do(m,now+rand(m,5.2,6),{pose='raise',turn=true,s=.6,left=not left,slow=1.2,finds='round',seconds=1.6,tag='wake'})
 end
end
-- The lift of somebody who strokes, as an upward speed change a second, 0 to D.STRONGEST times gravity g. s: her record while she swims
-- ({carries=, phase=}); low: how far her mouth is under where she wants it (units, above it: negative); up: how fast she rises.
-- What she weighs in the water depends on the settings and on what is on her: s.carries learns it, so that she stays up there.
D.STRONGEST=2.1
function D.Lift(s,low,up,g,dt,now)
 local most=D.STRONGEST*g
 s.carries=clamp((s.carries or .4*g)+clamp(low,-7,10)*dt*.22*g,0,1.7*g)
 local want=clamp(low*5,-22,75)
 -- (In strokes: three in two seconds, with a third less between them.)
 -- (s.sits: she stays where she is and holds her face out, quietly.)
 return clamp(s.carries+(want-up)*9,0,most)*(s.sits and .84 or .84+.16*math.sin(now*9.4+(s.phase or 0)))
end
-- How much of her strength she has for it, 0 to 1.3. deep: the water's depth where she is (units; nil: no ground near); seconds since she
-- fell in; stage and wave as D.Stage says. Where she could kneel she does not tire: nobody who is awake drowns in knee-deep water.
D.KNEELS=44
function D.Power(m,seconds,deep,stage,wave)
 local tires=math.exp(-seconds/75) if deep and deep<D.KNEELS then tires=max(tires,.8) end
 return (stage=='struggle' and .75+.5*(wave or 0) or stage=='hold' and .95 or .8)*tires*(.55+.45*m.vigour),tires
end
-- Her way to the shore, as a speed change a second along it: along, how fast she goes there already. She swims, and where her knees
-- touch the ground she crawls, one arm after the other, which takes more; how much more the ground says, and s.pulls learns it.
function D.Ashore(s,along,deep,now,dt)
 if not (deep and deep<D.KNEELS) then s.pulls=nil return clamp((34-along)*2,0,70) end
 s.pulls=clamp((s.pulls or 260)+(22-along)*(dt or .015)*34,120,1500)
 return clamp(s.pulls+(22-along)*9,0,1500)*(.65+.35*math.sin(now*4.6+(s.phase or 0)))
end
-- She is ashore: the water is a hand deep where her chest is, and her face is out of it.
function D.Landed(deep,stage) return deep~=nil and deep<5 and stage==nil end
-- Called by K.Step, before the states that end by themselves.
function D.Step(m,now,dt,f)
 local w=m.water
 if f.mouth and f.drown~=false then
  if not w then if m.state=='dead' or m.state=='dying' or m.state=='going' then return end w=begins(m,now,f) end
  under(m,now,dt,f,w)
 elseif w then free(m,now,dt,f,w)
 elseif (m.air or 1)<1 then m.air=min(1,m.air+dt/D.RECOVERS) end
end
-- Somebody presses on her chest.
function K.HAPPEN.pump(m,now,s,o)
 local w=m.water
 if not (w and w.gone and m.state=='out') then return nil end
 w.pumps=(w.pumps or 0)+1
 if w.pumps>=3 and w.dry and not w.coughs then w.comes=min(w.comes or 1e12,now+.35) end
 return {ev='press',s=.9,v='press',vs=.7,pose='pumped',spit=w.pumps>=2 and .15 or nil,tag='back'}
end
return D
