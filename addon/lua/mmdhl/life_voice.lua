-- Life and feelings: the voice. The server says which moment it is (life.lua, Life.MOMENTS) and throws one number; each game finds the
-- same clip with it in the voice's table (mmdhl.lifeVoices, life_sound.lua), plays it itself and gives its loudness to the
-- lips (native LifeSpeak) in the same moment. A player's own volume counts, and who has voices off is sent nothing more.
--
-- Breaths one can hear come with the chest: the natives say when the next one begins (LifeBreath). Whose and when is decided
-- here, one at a time and only near by; how it sounds in life_sound.lua. Without a character nothing here runs.
local Life=mmdhl.life
local Voice=Life.voice or {} Life.voice=Voice
local native=mmdhl.native
local number=Life.Number
local min,max,clamp=math.min,math.max,math.Clamp
Voice.MOST=5          -- voices at a time; past it the farther ones stay silent
Voice.AT_EASE=24      -- units from her mouth: so near one hears somebody who is at rest (60 cm)
Voice.BREATH_RANGE=100 -- units: the furthest a breath is heard, in the moment after an effort (2.5 m)
Voice.WIND_FADES,Voice.WIND_ENDS=3.5,10 -- seconds: how fast that goes, and when it is over
local playing={}      -- record that emitted a clip -> its moment
local function table_() return mmdhl.lifeVoices end
function Voice.Names() local v=table_() return v and v.List and v.List() or {} end
-- Lips for a line of the game's, whose sound only the engine has: syllables by a seed, as long as the line. One byte is
-- how far the mouth is open (bits 0-3) and its shape (4-6: 1 a, 2 i, 3 u, 4 e, 5 o, 6 lips shut), 50 a second.
function Voice.Babble(steps,seed)
 local rng=seed%2147483646+1
 local function dice(a,b) rng=rng*16807%2147483647 return a+(b-a)*(rng/2147483647) end
 local track,n,left={},0,math.floor(dice(3,8))
 while n<steps do
  if left<=0 then
   for _=1,math.floor(dice(7,17)) do n=n+1 track[n]=string.char(96) end left=math.floor(dice(4,10))
  else
   -- A consonant that shuts the lips now and then, then a vowel that opens quickly and closes slowly.
   if dice(0,1)<.24 then for _=1,math.floor(dice(2,4)) do n=n+1 track[n]=string.char(96) end end
   local shape,wide,long=math.floor(dice(1,5.999)),dice(4,11),math.floor(dice(6,12))
   for i=1,long do
    local open=wide*(i<=2 and i/2 or 1-((i-2)/(long-2))^1.6*.72)
    n=n+1 track[n]=string.char(shape*16+math.floor(open+.5))
   end
   left=left-1
  end
 end
 return table.concat(track,'',1,steps)
end
function Voice.Words(r,steps,seed)
 if number('lips')==0 or steps<5 or not r.on or not native.LifeSpeak or r.locked or r.state~='awake' or r.kind=='posed' then return end
 r.lipMoment,r.lipTill='words',CurTime()+min(steps,2000)/50
 native.LifeSpeak(r.instance,Voice.Babble(min(steps,2000),seed or 0),50,seed or 0,'lips')
end
-- Somebody talks to the others (voice chat): the lips open with the loudness, a new vowel five times a second or so.
local talking={}
local function talk()
 local any,now=false,CurTime()
 for ply in pairs(talking) do
  local r=IsValid(ply) and Life.here[ply]
  if not IsValid(ply) then talking[ply]=nil
  elseif r and r.on and number('lips')~=0 and native.LifeSpeak then
   any=true
   if not r.locked and r.kind~='posed' and r.state=='awake' then
    local open=math.floor(clamp(ply:VoiceVolume()*1.7,0,1)^.7*13+.5)
    if now>=(r.vowelAt or 0) then r.vowel=math.random(1,5) r.vowelAt=now+math.Rand(.11,.24) end
    -- (A little longer than the timer's turn: the next piece takes over before this one ends.)
    r.lipMoment,r.lipTill='chat',now+.18
    native.LifeSpeak(r.instance,string.rep(string.char((open>0 and r.vowel or 6)*16+open),9),50,0,'lips')
   end
  end
 end
 if not any then timer.Remove('MMDHL.LifeTalk') end
end
function Voice.Talks(ply,on)
 talking[ply]=on and true or nil
 if on and Life.here[ply] and not timer.Exists('MMDHL.LifeTalk') then timer.Create('MMDHL.LifeTalk',.1,0,talk) end
end
-- r: a record of life_client.lua. at: the voice's place in the list, 0 for none.
local function forgetBreath(r)
 r.wind,r.windPeak,r.windLow,r.windFell=nil,nil,nil,nil
 r.heardAt,r.inAt,r.outAt,r.accent=nil,nil,nil,nil
end
function Voice.Dress(r,at)
 local v=Voice.Names()[at or 0]
 forgetBreath(r)
 r.voice=v and v.id or nil
 if r.voice and table_().Ready then table_().Ready(r.voice) end
end
-- The emitter can be the NPC that just handed its life to this ragdoll. Match the inherited
-- instance, file and deadline together. A second character may be playing the same file.
local function speaker(r)
 if r.clip and not playing[r] then
  for o in pairs(playing) do
   if o.instance==r.instance and o.clip==r.clip and o.clipTill==r.clipTill then return o end
  end
 end
 return r
end
local function stopClip(r)
 local o=speaker(r)
 if o.clip and IsValid(o.ent) and CurTime()<(o.clipTill or 0) then o.ent:StopSound(o.clip) end
 o.clip,o.clipTill,playing[o]=nil,nil,nil
 r.clip,r.clipTill=nil,nil
end
function Voice.Hush(r)
 r.lipMoment,r.lipTill=nil,nil
 stopClip(r)
 forgetBreath(r)
 if r.on and native and native.LifeSpeak then native.LifeSpeak(r.instance) end
end
-- Which take of a sound: every take has its turn before one comes again (lane sound's bag), else any.
function Voice.Dice(id,moment) local v=table_() return v and v.Dice and v.Dice(id,moment) or math.random(0,4095) end
-- A taste of a voice for whoever chooses it: the first quiet thing it has to say.
function Voice.Sample(ent,id)
 local v=table_() if not v or not IsValid(ent) or number('voice')<=0 then return end
 for _,moment in ipairs({'oh','yes','hum','hurt1'}) do
  local clip=v.Clip(id,moment,Voice.Dice(id,moment))
  if clip then ent:EmitSound(clip.path,clip.level or 75,clip.pitch or 100,min(1,Voice.Volume(moment)*(clip.gain or 1)),CHAN_VOICE) return end
 end
end
-- (What is breath and no voice goes by the breath's volume; single strokes sound as every breath does, v.Breathe.)
local STROKE={in1=true,out1=true,in2=true,out2=true,in3=true,out3=true}
local BREATH={tired=true,last=true,press=true,rattle=true} for moment in pairs(STROKE) do BREATH[moment]=true end
-- How loud, 0..1, for the settings of this player.
Voice.AIR={puff1=true,puff2=true,puff3=true,sink1=true,sink2=true,sink3=true,slump1=true,slump2=true,slump3=true}
function Voice.Volume(moment) return number(BREATH[moment] and 'breath_sound' or 'voice')/100 end
-- A voice crosses the network separately from the stage. A late cry must not sound from a still body.
-- The last release of air and air displaced by a real impact are unvoiced. Coughing up water is its own act.
local function allowed(r,moment,state)
 if r.kind=='posed' or not r.on or r.failed then return false end
 if state=='dead' or r.kind=='dead' then return Voice.AIR[moment] or moment=='last' end
 if state=='going' or state=='out' then
  return Life.model.WITHOUT[moment] or Life.model.COMES[moment] or state=='out' and moment=='in3' and native.LifeBreath~=nil
 end
 if state=='under' then return moment=='gulp' or moment=='air' end
 return true
end
-- Normally the last vocal cue ends before the release. A second hit may advance the clock
-- all at once. Check only the current speaker, and keep any air event that arrived first.
function Voice.State(r)
 local prior,state=r.voiceState,r.state
 r.voiceState=state
 if not r.on then return end
 local back=state=='awake' and (prior=='dead' or prior=='going' or prior=='dying' or prior=='out')
 if not back and state~='dead' and state~='going' and state~='out' and state~='under' then return end
 r.accent=nil
 local function stale(moment)
  if not moment then return false end
  if back then return Voice.AIR[moment] or moment=='last' end
  return not allowed(r,moment,state)
 end
 local now=CurTime()
 if now<(r.clipTill or 0) and stale(playing[speaker(r)]) then stopClip(r) end
 -- Lip motion can be enabled even when sound is muted or another speaker took the channel.
 if now<(r.lipTill or 0) and stale(r.lipMoment) then
  if native.LifeSpeak then native.LifeSpeak(r.instance) end
  r.lipMoment,r.lipTill=nil,nil
 end
 if back then forgetBreath(r) end
end
-- A hand catching the floor is quieter than a hard landing. During a long decline the soft vocal cues
-- lose projection with the effort behind them. A fresh cry and the involuntary puffs keep their own mix.
local SOFT={fear=true,sigh=true,shiver=true,strain=true,cough=true,tired=true,hurt4=true}
local function projection(r,moment,state,s)
 if Voice.AIR[moment] then return .12+.88*s end
 if moment=='land' then return .28+.72*s end
 if state=='dying' and SOFT[moment] then return (.42+.58*s)*(.6+.4*(r.awake or 1)) end
 if BREATH[moment] then return .55+.45*s end
 return .72+.28*s
end
-- Plays a moment; returns the seconds it takes, or nil when there is nothing for it.
function Voice.Play(r,moment,strength,dice)
 local v=table_()
 local state=r.mind and r.mind.state or r.state
 if not v or not r.voice or not IsValid(r.ent) or not allowed(r,moment,state) then return nil end
 -- A shot's puff is deliberately delayed. The mouth may have gone under since the hit.
 if (Voice.AIR[moment] or moment=='last') and bit.band(util.PointContents(Voice.Mouth(r)),CONTENTS_WATER)~=0 then return nil end
 local clip=v.Clip(r.voice,moment,dice or 0)
 if not clip then return nil end
 local now=CurTime()
 local s=strength or .5
 local volume=Voice.Volume(moment)*(clip.gain or 1)*projection(r,moment,state,s)
 -- The sound of a breath through the teeth belongs to the next actual stroke. An extra sound now
 -- would put a second inhale over the exhale, and the lips would follow a different take altogether.
 if STROKE[moment] and v.Breathe and native.LifeBreath then
  if volume>.005 then r.accent,r.accentTill,r.accentStrength=moment,now+1.6,s end
  return clip.seconds
 end
 -- Nobody hears what is far away; of a crowd only the nearest speak.
 stopClip(r)
 local eye=EyePos()
 local d=eye:Distance(r.ent:GetPos())
 local n,farther=0,nil
 for o in pairs(playing) do
  if now>=(o.clipTill or 0) or not IsValid(o.ent) then playing[o]=nil
  elseif o~=r then n=n+1 local od=eye:Distance(o.ent:GetPos()) if od>d and (not farther or od>farther.d) then farther={r=o,d=od} end end
 end
 if volume>.005 and n>=Voice.MOST then if farther then Voice.Hush(farther.r) else volume=0 end end
 r.accent=nil
 -- One voice is never twice the same: a little higher or lower each time, by the same number everywhere.
 -- (A clip borrowed from another voice is brought to her height: clip.pitch.)
 local pitch=clamp(math.floor((100+((dice or 0)%9-4)*.55)*(clip.pitch or 100)/100+.5),50,200)
 local seconds=clip.seconds*100/pitch
 if volume>.005 then
  -- (A breath through the teeth: as quiet and as near as any breath.)
  if STROKE[moment] and v.Breathe then v.Breathe(r.ent,r.voice,moment:sub(1,-2),.35+.3*s,moment:sub(-1)=='3' and 1 or 0,s,seconds)
  else r.ent:EmitSound(clip.path,clip.level or 75,pitch,min(1,volume),CHAN_VOICE) r.clip=clip.path end
  r.clipTill=now+seconds playing[r]=moment
 end
 if clip.env and not r.locked and native.LifeSpeak and number('lips')~=0 then
  local rate=(clip.rate or 30)*pitch/100
  r.lipMoment,r.lipTill=moment,now+#clip.env/rate
  native.LifeSpeak(r.instance,clip.env,rate,(dice or 0)%256,clip.kind or 'cry')
 end
 return seconds
end

-- Breaths ------------------------------------------------------------------------------------------------------------------
-- A breath is something one hears when one is close, or when somebody has just run: the one nearest person's, never two in
-- chorus. At rest it takes an ear at her face; while she strains it is a third of what it will be; when the effort ends she
-- gets her breath back, a few breaths one notices, fainter each time and gone in ten seconds, whatever her chest still does.
Voice.TURN=.05
Voice.LOOKS=.25
-- How much of an effort one hears, 0..1. r.effort: how far out of breath she is (the feeling `breath`), which rises with an
-- effort and takes half a minute to go.
function Voice.Wind(r,now)
 local e=r.effort or 0
 if r.windFell then
  if e<=r.windLow+.14 then
   if e<r.windLow then r.windLow=e end
   local t=now-r.windFell
   return t<Voice.WIND_ENDS and r.windPeak*math.exp(-t/Voice.WIND_FADES) or 0
  end
  r.windFell,r.windPeak=nil,e -- (a new effort)
 end
 if e>=(r.windPeak or 0) then r.windPeak=e
 elseif e<r.windPeak-.1 then r.windFell,r.windLow=now,e return r.windPeak end
 return .35*e
end
-- Where her mouth is.
function Voice.Mouth(r)
 local ent=r.ent
 if native.LifeMouth then local x,y,z=native.LifeMouth(r.instance) if x then return Vector(x,y,z) end end
 if r.headBone==nil then r.headBone=ent:LookupBone('ValveBiped.Bip01_Head1') or false end
 return r.headBone and ent:GetBonePosition(r.headBone) or ent:EyePos()
end
local whose,looksAt
local function breathing(r)
 return r.on and not r.failed and r.voice and r.moods and IsValid(r.ent) and Life.here[r.ent]==r and
  r.kind~='dead' and r.kind~='posed' and r.state~='dead' and r.state~='under' and
  -- Leave the last wire step to the final exhale on the voice channel.
  not (r.state=='going' and (r.moods.fading or 0)>=.999)
end
local function wounded(r)
 return r.state=='awake' and (r.kind=='limp' or r.kind=='driven') and (r.moods.pain or 0)>.15
end
-- Wind, hurt (2 selects the shallow takes), gain and reach. The breath of someone on the floor has
-- to reach a standing listener at first. It recedes to the face as she loses strength. A temporary
-- faint can still recover; a final decline loses even the sound between the longer pauses.
local function tone(r,now)
 local m,state=r.moods,r.state
 local awake=r.awake or 0
 if state=='going' then
  local left=clamp((1-(m.fading or 0))/.3,0,1)
  return 0,2,.27+.59*left,.12+.31*left
 end
 if state=='out' then return 0,awake>.5 and 1 or 2,.76+.24*awake,.35+.22*awake end
 if state=='dying' then
  local urge=max(m.breath or 0,(m.pain or 0)*.82,(m.strain or 0)*.55)
  local force=urge*(.5+.5*awake)
  return .68*force,.68+.32*force,.85+.15*awake,.32+.63*force
 end
 local wind,hurt=r.wind or 0,r.shaky or 0
 local reach=wind
 if wounded(r) then
  local force=max(m.pain,(m.breath or 0)*.84)
  wind,hurt=.59*force,max(hurt,m.pain)
  reach=.87*force
 end
 if r.accent and now<r.accentTill then reach=max(reach,.58) end
 return wind,hurt,1,reach
end
-- Whose breath is heard now: the nearest who is near enough for hers. One's own character is heard after an effort only, and
-- only while one sees it: with the ear in her own head she would be the nearest for ever, and nobody else would be heard.
local function nearest(now)
 local eye,me=EyePos(),LocalPlayer()
 local seen=IsValid(me) and me:ShouldDrawLocalPlayer()
 local best,bestD
 for ent,r in pairs(Life.here) do
  if breathing(r) then
   local down=r.state=='dying' or r.state=='going' or r.state=='out'
   -- The injury has its own recovery curve. Treating its fall as the end of a run made it peak twice.
   if down or wounded(r) then r.wind,r.windFell,r.windPeak=0,nil,nil else r.wind=Voice.Wind(r,now) end
   if ent~=me or seen and (r.wind>.12 or down) then
    local d=eye:Distance(ent:GetPos())
    if d<Voice.BREATH_RANGE+70 then
     d=eye:Distance(Voice.Mouth(r))
     if ent==me then d=max(d,Voice.AT_EASE) end
     local _,_,_,reach=tone(r,now)
     if d<Voice.AT_EASE+(Voice.BREATH_RANGE-Voice.AT_EASE)*reach and (not best or d<bestD) then best,bestD=r,d end
    end
   end
  end
 end
 return best
end
local SIDES={'in','out'}
-- At low frame rates a whole start can pass between two visits. If that happened on this visit,
-- use the length of the stroke that just began. Never play a backlog after a hitch or a voice line.
local function due(wait,previous,elapsed)
 if not wait or wait<0 or wait>=29 then return false end
 if wait<=.035 then return true end
 if elapsed>0 and elapsed<.19 and previous and previous>.035 and previous<=elapsed+.02 and wait>previous+.1 then return true,true end
end
local function breaths()
 local v=table_()
 if number('breath_sound')<=0 or not v or not v.Breathe then return end
 local now=CurTime()
 if now>=(looksAt or 0) or looksAt>now+1 then looksAt=now+Voice.LOOKS whose=nearest(now) end
 local r=whose
 if not r or not breathing(r) or now<(r.clipTill or 0) then return end
 local rate,depth,inhale,exhale,inSeconds,outSeconds=native.LifeBreath(r.instance)
 if not rate or rate<=0 or depth<=.05 or not inhale or not exhale then r.heardAt=nil return end
 local elapsed=r.heardAt and now-r.heardAt or 0
 for k=1,2 do
  local wait,other=k==1 and inhale or exhale,k==1 and exhale or inhale
  local play,late=due(wait,k==1 and r.untilIn or r.untilOut,elapsed)
  if play and now>=(k==1 and r.inAt or k==2 and r.outAt or 0) then
   if k==1 then r.inAt=now+.28 else r.outAt=now+.28 end
   local seconds=k==1 and inSeconds or outSeconds
   if late then seconds=k==1 and r.inSeconds or r.outSeconds end
   if not seconds or seconds<=0 then seconds=not late and other>wait and other-wait or 30/rate end
   -- A local corpse has the precise time as well as the quantized cue used by guests.
   local p=r.mind and r.mind.plan
   if r.state=='going' and p and p.t4 and seconds+.1>=p.t4-now then break end
   local wind,hurt,gain=tone(r,now)
   -- Fear accents the intake. In a sadder pose the quieter intake leaves the sigh more distinct.
   if r.state=='dying' or wounded(r) then
    gain=gain*(1-(k==1 and .19*(r.moods.sad or 0) or .15*(r.moods.fear or 0)))
   end
   if r.accent and r.accent:sub(1,-2)==SIDES[k] and now<r.accentTill and r.state=='awake' then
    wind=max(wind,.35+.3*r.accentStrength)
    if r.accent:sub(-1)=='3' then hurt=1 end
    r.accent=nil
   end
   v.Breathe(r.ent,r.voice,SIDES[k],wind,hurt,depth,seconds,Voice.Mouth(r),gain)
   break
  end
 end
 r.heardAt,r.untilIn,r.untilOut,r.inSeconds,r.outSeconds=now,inhale,exhale,inSeconds,outSeconds
end
Voice.Breaths=breaths
-- (With the breath's volume at 0 nobody listens for one.)
local function listens()
 if number('breath_sound')<=0 or not (native and native.LifeBreath) then
  if whose then whose.heardAt,whose.accent=nil,nil end
  whose,looksAt=nil,nil
  timer.Remove('MMDHL.LifeBreaths')
 elseif not timer.Exists('MMDHL.LifeBreaths') then timer.Create('MMDHL.LifeBreaths',Voice.TURN,0,breaths) end
end
cvars.AddChangeCallback('mmdhl_life_breath_sound',function() if Voice.going then listens() end end,'MMDHL.Life')
function Voice.Go()
 Voice.going=true listens()
 hook.Add('PlayerStartVoice','MMDHL.Life',function(ply) Voice.Talks(ply,true) end) hook.Add('PlayerEndVoice','MMDHL.Life',function(ply) Voice.Talks(ply,false) end)
end
function Voice.Rest()
 Voice.going,whose,looksAt=nil,nil,nil
 timer.Remove('MMDHL.LifeBreaths') timer.Remove('MMDHL.LifeTalk')
 hook.Remove('PlayerStartVoice','MMDHL.Life') hook.Remove('PlayerEndVoice','MMDHL.Life')
 for ply in pairs(talking) do talking[ply]=nil end
 for r in pairs(playing) do playing[r]=nil end
end
