-- Life and feelings, the server's half (life.lua says how the parts fit together): it keeps a mind for every character
-- somebody can see, finds the facts (hits, noises, who holds her, water, fire, a gun, people, a friend that is hurt), and
-- tells the clients what follows from them: her lasting feelings and whom she looks at as networked numbers, only when they
-- change, and what happens as one short message a tick. It never says how a face looks; the clients' natives know that.
--
-- One timer (Life.EVERY) serves whoever is due: five times a second while something is going on, less when she is at
-- ease, every few seconds with nobody near. Without characters there is no timer and no hook.
local Life=mmdhl.life
local K,B,L,D=Life.model,Life.body,Life.last,Life.drown
local number=Life.Number
local clamp,floor,min,max=math.Clamp,math.floor,math.min,math.max
Life.EVERY=.05
Life.NEAR=1000        -- units: whom she notices
Life.FAR=2600         -- further than this from everybody she waits
Life.BUSY,Life.EASY,Life.WAIT=.1,.24,2.5
Life.STEPS=10         -- characters worked out in one turn of the timer at most
local cast={}         -- entity shown -> person
local away=setmetatable({},{__mode='k'}) -- an entity somebody stands in for (an NPC with a body, active.lua) -> person
Life.cast=cast
local out={}          -- events of this tick

-- Choices for a character, kept for good: {[asset]={temper=,voice=}} ------------------------------------------------------
Life.CHOICES='mmd_hotloader/life_characters.json'
local choices,choicesDirty
local function hexId(v) return isstring(v) and #v==64 and not v:find('[^0-9a-f]') end
local function allChoices()
 if choices then return choices end
 choices={}
 local saved=util.JSONToTable(file.Read(Life.CHOICES,'DATA') or '')
 for asset,c in pairs(istable(saved) and istable(saved.characters) and saved.characters or {}) do
  if hexId(asset) and istable(c) then choices[asset]={temper=K.TemperIndex(c.temper) and c.temper or nil,voice=isstring(c.voice) and #c.voice<=32 and c.voice or nil,own=c.own==true or nil} end
 end
 return choices
end
local function saveChoices()
 if choicesDirty then return end
 choicesDirty=true
 timer.Create('MMDHL.LifeChoices',2,1,function() choicesDirty=nil file.CreateDir('mmd_hotloader') file.Write(Life.CHOICES,util.TableToJSON({version=1,characters=choices},true)) end)
end
-- The voices there are (lane of life_voices.lua): {{id=,name=,gender=,temper=}, ...}, none without them.
function Life.Voices() local v=mmdhl.lifeVoices return v and v.List and v.List() or {} end
function Life.VoiceIndex(id) for i,v in ipairs(Life.Voices()) do if v.id==id then return i end end return 0 end
local function genderOf(ent)
 local rig=mmdhl.GetRig(ent)
 local profile=rig and rig.animation and rig.animation.profile
 return isstring(profile) and profile:find('_male$') and 'male' or 'female'
end
-- How tall she is: her head's joint over her foot's, in units (a grown one has 50 to 58, a small one down to 35).
local function heightOf(ent)
 local rig=IsValid(ent) and mmdhl.GetRig(ent) or nil
 local head,foot
 for _,b in ipairs(rig and istable(rig.bones) and rig.bones or {}) do
  if b.name=='ValveBiped.Bip01_Head1' then head=istable(b.position) and tonumber(b.position[3]) elseif b.name=='ValveBiped.Bip01_L_Foot' then foot=istable(b.position) and tonumber(b.position[3]) end
 end
 return head and foot and head-foot or nil
end
-- A voice for a character that has none yet: of her gender, near the pitch of somebody her size, rather one that few have; and
-- her own number decides among those.
function Life.VoiceFor(asset,gender,height)
 local used={} for _,c in pairs(allChoices()) do if c.voice then used[c.voice]=(used[c.voice] or 0)+1 end end
 height=clamp(height or 53,30,75)
 local pitch=gender=='male' and clamp(150-(height-52)*5,85,190) or clamp(430-(height-40)*11,195,430)
 local own=K.Hash(asset)%9967+1
 local best,least
 for _,v in ipairs(Life.Voices()) do
  if v.gender==gender and not v.hidden then
   local away=v.hz and v.hz>0 and math.abs(math.log(v.hz/pitch)/math.log(2)) or .3
   local cost=away*2+(used[v.id] or 0)*.4+(K.Hash(v.id)%9973+1)*own%10007/10007*.7
   if not least or cost<least then best,least=v,cost end
  end
 end
 return best
end
-- The voice somebody had for this model in the Workshop's voice add-on (its two files, read once, never written): what they
-- chose by hand first, then what it had drawn.
local before
local function voiceBefore(model)
 if not isstring(model) or model=='' then return nil end
 -- (Lane sound's file knows more of a model's names than one path.)
 local theirs=mmdhl.lifeVoices and mmdhl.lifeVoices.Before
 if theirs then local id=theirs(model) return id and (id=='none' or Life.VoiceIndex(id)>0) and id or nil end
 if not before then
  before={}
  for _,name in ipairs({'assignments','overrides'}) do
   local saved=util.JSONToTable(file.Read('eeer_injury_voice/'..name..'.json','DATA') or '')
   for path,v in pairs(istable(saved) and saved or {}) do
    -- (bank none: somebody had silenced this model.)
    local voice=istable(v) and (v.bank=='none' and 'none' or isstring(v.persona) and v.persona) or nil
    if voice and isstring(path) and mmdhl.IsCarrierModel(path) then before[path:lower()]=voice end
   end
  end
 end
 local id=before[model:lower()]
 return id and (id=='none' or Life.VoiceIndex(id)>0) and id or nil
end
-- What a model is given: its temper and voice, chosen once and kept.
function Life.ChoiceOf(asset,gender,model,ent)
 if not hexId(asset) then return {temper='balanced'} end
 local c=allChoices()[asset]
 if not c then c={} choices[asset]=c end
 if not c.voice then local had=voiceBefore(model) if had then c.voice=had saveChoices() end end
 if not c.voice then local v=Life.VoiceFor(asset,gender,heightOf(ent)) if v then c.voice=v.id if not c.temper and v.temper then c.temper=K.TemperIndex(v.temper) and v.temper or nil end saveChoices() end end
 if not c.temper then c.temper=K.TEMPERS[K.OwnTemper(K.Hash(asset))].id saveChoices() end
 return c
end
function Life.Choose(asset,what,value)
 if not hexId(asset) or what~='temper' and what~='voice' then return false end
 local c=allChoices()[asset] if not c then c={} choices[asset]=c end
 if what=='temper' and value~=nil and not K.TemperIndex(value) then return false end
 if what=='voice' and value~=nil and value~='none' and Life.VoiceIndex(value)==0 then return false end
 c[what]=value c.own=true
 saveChoices()
 for _,p in pairs(cast) do if p.asset==asset then Life.Dress(p) end end
 return true
end

-- A person: her mind, her muscles, where she is -----------------------------------------------------------------------------
Life.MODIFIER='MMDHLLife'
local function wanted(ent,who)
 -- What was stored with a copy or a save, checked: anybody can write a dupe.
 local d=ent.EntityMods and ent.EntityMods[Life.MODIFIER]
 if not istable(d) then return {} end
 return {seed=isnumber(d.seed) and d.seed>=1 and d.seed<65536 and floor(d.seed) or nil,temper=isstring(d.temper) and K.TemperIndex(d.temper) and d.temper or nil,
  voice=isstring(d.voice) and #d.voice<=32 and d.voice or nil,rest=(d.rest=='asleep' or d.rest=='lifeless' or d.rest=='awake' or d.rest=='dead') and d.rest or nil}
end
local function store(p)
 if not duplicator or not IsValid(p.ent) then return end
 duplicator.StoreEntityModifier(p.ent,Life.MODIFIER,{version=1,seed=p.m.seed,temper=p.ownTemper,voice=p.ownVoice,rest=p.rest})
end
Life.Store=store
if duplicator then
 duplicator.RegisterEntityModifier(Life.MODIFIER,function(_,ent,data)
  if not IsValid(ent) or not istable(data) then return end
  ent.EntityMods=ent.EntityMods or {} ent.EntityMods[Life.MODIFIER]=data
  local p=cast[ent] if p then p.want=wanted(ent) Life.Dress(p) Life.SetRest(p,p.want.rest or p.rest,true) end
 end)
end
-- Her temper and voice: this one's own, else her model's.
function Life.Dress(p)
 local c=Life.ChoiceOf(p.asset,p.gender,IsValid(p.ent) and p.ent:GetModel() or nil,p.ent)
 p.ownTemper,p.ownVoice=p.want.temper,p.want.voice
 local temper=K.TemperIndex(p.ownTemper or c.temper) or 1
 if p.m.temper~=temper then K.SetTemper(p.m,temper) end
 p.voice=p.ownVoice or c.voice
 p.who=K.PackWho(p.m.seed,temper,Life.VoiceIndex(p.voice),p.grips)
 p.sentWho=nil p.nextAt=0
end
local function newPerson(ent,who)
 local want=wanted(ent)
 local m=K.New(want.seed or math.random(1,65535),1,CurTime())
 local p={ent=ent,kind=who.kind,asset=who.asset,m=m,b=B.New(),want=want,gender=genderOf(ent),moods={},facts={},list={},pool={},ctx={},vis={},feel={},nextAt=0,nextStep=0,lookCount=0,born=CurTime(),rest=who.kind=='ragdoll' and want.rest or nil}
 Life.Dress(p)
 return p
end
-- What networked numbers an entity had from us are taken back.
local function undress(ent)
 if not IsValid(ent) then return end
 for _,name in ipairs({Life.A,Life.B,Life.LOOK,Life.WHO}) do if ent:GetNW2Int(name,0)~=0 then ent:SetNW2Int(name,0) end end
end
local function impacts(p,on)
 -- One callback for a ragdoll's collisions: lane sound's when it is there (Life.ImpactsComeFrom), else this one.
 local ent=p.ent
 if p.callback and IsValid(p.callbackOn) then p.callbackOn:RemoveCallback('PhysicsCollide',p.callback) end
 p.callback,p.callbackOn=nil,nil
 if on and Life.ImpactsComeFrom==nil and IsValid(ent) and ent:IsRagdoll() and ent.AddCallback then
  p.callbackOn=ent
  p.callback=ent:AddCallback('PhysicsCollide',Life.Collided)
 end
end
-- Another engine has let go of somebody it had for her last moments: they go on at once, with the hand it had on the wound.
local function handed(p,now) local said=p.ent.MMDHLKilled L.Down(p.m,now,istable(said) and said.left) p.nextAt,p.nextStep=0,0 end
local function put(p,ent,who)
 local old=p.ent
 if cast[old]==p then cast[old]=nil end
 if old~=ent then undress(old) p.sentA,p.sentB,p.sentLook,p.sentWho=nil,nil,nil,nil p.boneOf=nil end
 local down=p.driven and not who.driven and p.m.plan~=nil
 p.ent,p.kind,p.driven,p.dancing,p.neckOn=ent,who.kind,who.driven,who.dancing,nil
 cast[ent]=p
 impacts(p,p.kind=='ragdoll' or p.kind=='corpse')
 p.nextAt,p.nextStep=0,0
 if down then handed(p,CurTime()) end
 return p
end
local function leave(ent,keep)
 local p=cast[ent] if not p then return end
 cast[ent]=nil
 impacts(p,false) undress(ent)
 if IsValid(ent) and ent:IsRagdoll() then Life.Float(ent,false) end
 if keep then away[ent]=p end
 return p
end
-- Which leg of a body that runs is behind, and will swing next.
local function legBehind(ent,v)
 local l,r=ent:GetPhysicsObjectNum(14),ent:GetPhysicsObjectNum(17)
 if not (IsValid(l) and IsValid(r)) then return nil end
 return v:Dot(l:GetPos()-r:GetPos())<0 and 'L' or 'R'
end
-- A deadly hit: her last moments begin (life_last.lua), by what is known of it. The Dynamic Active Ragdoll, which has the fall of
-- those it drives, leaves what it knows in ent.MMDHLKilled: {by=, part= 0..17, amount=, head=, blast=, speed=, running=}.
local function dying(p,now)
 local m,ent=p.m,p.ent
 if L.Stage(m)>1 and m.state~='out' then return end
 local said=istable(ent.MMDHLKilled) and ent.MMDHLKilled or K.NOTHING
 local fresh=p.lastAt and now-p.lastAt<1.5
 -- (Where it struck: this layer's own word whenever it knows the place, yes or no; the other engine's only when it does not. A burst that ended
 -- in a leg was a shot in the head because "no" had gone on to ask the other one.)
 local head,blast
 if fresh and (p.lastBone~=nil or p.lastKind~='shot') then head=p.lastHead==true else head=said.head==true end
 if fresh then blast=p.lastBlast==true else blast=said.blast==true end
 local sudden=blast and .9 or head and .82 or 0
 if fresh then sudden=max(sudden,clamp(((p.lastShare or 0)-.55)*1.1,0,.85)) end
 local part=fresh and Life.PartOf(Life.BonesOf(ent),p.lastBone) or isnumber(said.part) and B.PART[said.part] or nil
 -- (An arm or a leg takes its time, however hard the hit was.)
 if part and not head and not blast and (part:sub(1,3)=='arm' or part:sub(1,3)=='leg') then sudden=sudden*.45 end
 local v=ent:GetVelocity() local root=ent:IsRagdoll() and ent:GetPhysicsObject() if IsValid(root) then v=root:GetVelocity() end
 local speed=max(Vector(v.x,v.y,0):Length()*.8,isnumber(said.speed) and said.speed or 0,p.ranAt and now-p.ranAt<.6 and p.ran or 0)
 local own=p.kind=='ragdoll'
 local f=p.facts
 K.Die(m,now,sudden,number('dying'),{
  part=part,
  bone=fresh and p.lastBone or nil,kind=fresh and p.lastKind or nil,
  by=fresh and IsValid(p.lastBy) and p.lastBy or IsValid(said.by) and said.by or m.by,
  head=head and number('headshot')~=0,
  speed=speed,leg=speed>L.STANDS_FAR and ent:IsRagdoll() and legBehind(ent,v) or nil,
  up=not own,lies=own and not f.lifted,air=f.lifted==true,held=p.heldBy~=nil,
  driven=p.driven==true,runs=number('run_on')~=0,twitch=number('twitch')/100,out=number('out'),
  -- (Twice what kills her, by a blast: it was close by.)
  gone=m.state=='out' or blast and fresh and (p.lastShare or 0)>=2})
 p.heldBy=nil p.try=nil
 -- (Kept with her body: a copy or a save of it is dead, and so is she when the layer comes back to it.)
 if ent:IsRagdoll() then p.rest='dead' store(p) end
end
-- A ragdoll from the library that has had too much.
function Life.Kill(p)
 if p.kind~='ragdoll' or p.driven or p.rest=='lifeless' then return false end
 dying(p,CurTime()) p.nextAt,p.nextStep=0,0
 return true
end
-- How well a ragdoll floats: the game's own lift of each body times the setting, and shared out as a body has it: the lungs lift,
-- arms and legs hang from them, so whoever does nothing drifts with the back up and the limbs spread. Without air in them she lies
-- lower. Told when she goes into the water, because a new mass or surface sets it back, and when that changes; in: false when
-- she is out of it.
-- (Then the head is what sinks first, and the arms drift before her.)
Life.EMPTY={[2]=.82,[3]=.5,[6]=1.25,[7]=1.4,[10]=1.25,[11]=1.4}
Life.LIFTS={[0]=1,1.1,1.28,1,.95,.92,.88,.88,.95,.92,.88,.88,.92,.86,.82,.92,.86,.82}
function Life.Float(ent,water)
 local was=ent.MMDHLLifeFloat
 if water==false and not was then return end
 local share,p=number('float')/100,cast[ent]
 local empty=p and (p.m.state=='dead' or p.m.water and p.m.water.gone~=nil)
 was=was or {} ent.MMDHLLifeFloat=was
 for i=0,ent:GetPhysicsObjectCount()-1 do
  local ph=ent:GetPhysicsObjectNum(i)
  if IsValid(ph) then
   was[i]=was[i] or ph.GetBuoyancyRatio and ph:GetBuoyancyRatio() or 1
   ph:SetBuoyancyRatio(water==false and was[i] or clamp(was[i]*share*(Life.LIFTS[i] or 1)*(empty and Life.EMPTY[i] or 1),0,4))
  end
 end
 if water==false then ent.MMDHLLifeFloat=nil end
end
-- Puts an entity's person where she belongs now: called when a character came, became something else or a setting changed.
local function settle(ent,who)
 local serve=Life.Serves(who.kind) and not who.hidden
 local p=cast[ent]
 if not serve then
  if p then leave(ent,who.hidden) Life.Tell(ent,false) end
  return
 end
 local now=CurTime()
 if p and p.asset~=who.asset or p and who.kind=='player' and p.generation and p.generation~=who.generation then leave(ent) p=nil end
 if not p then
  local of=who.of
  p=away[ent] away[ent]=nil
  -- (A new life has a mind of its own, whatever the last one left.)
  if p and who.kind=='player' and p.generation~=who.generation then p=nil end
  if not p and of and (who.kind=='body' or who.kind=='corpse') then
   p=cast[of] or away[of]
   if p and p.asset~=who.asset then p=nil end
   if p then away[of]=who.kind=='body' and p or nil end
  end
  if p then
   put(p,ent,who)
  else
   p=put(newPerson(ent,who),ent,who)
   if who.kind=='ragdoll' then
    local rest=who.driven and 'awake' or p.want.rest or ({[0]='awake','asleep','lifeless'})[number('ragdoll_state')]
    Life.SetRest(p,rest or 'lifeless',true)
   end
   -- Store the resolved choice. A later default change must affect only future spawns, never this
   -- character, a saved copy, or a body re-registered when the life layer is toggled off and back on.
   if who.kind=='ragdoll' or who.kind=='npc' then store(p) end
  end
  Life.Tell(ent,true)
 else
  if p.driven and not who.driven and p.m.plan then handed(p,now) end
  -- (Dead for this layer, and another engine gets her up: she lives.)
  local woken=who.kind=='ragdoll' and who.driven and not p.driven
  p.kind,p.driven,p.dancing=who.kind,who.driven,who.dancing impacts(p,(p.kind=='ragdoll' or p.kind=='corpse') and not p.driven)
  if woken and (p.rest=='lifeless' or p.m.state=='dead' or p.m.state=='dying' or p.m.state=='going' or p.m.state=='asleep' or p.m.state=='out') then Life.SetRest(p,'awake') end
 end
 p.generation=who.generation
 if who.kind=='corpse' then
  -- (One who has been dead before does not die again: the layer was off for a while, a save was loaded.)
  if p.want.rest=='dead' and p.m.state=='awake' then p.rest='dead' K.SetState(p.m,now,'dead') p.m.awake=0 K.Drop(p.m) K.LookAway(p.m,now,1e6) else dying(p,now) end
  -- What lies there is a body: a crate rests on it instead of falling through (players still walk through, as the game has it).
  if not p.driven and number('reactions')~=0 and ent:IsRagdoll() then
   local g=ent:GetCollisionGroup()
   if g==COLLISION_GROUP_DEBRIS or g==COLLISION_GROUP_DEBRIS_TRIGGER or g==COLLISION_GROUP_INTERACTIVE_DEBRIS then ent:SetCollisionGroup(COLLISION_GROUP_WEAPON) end
  end
 end
 p.nextAt=0
end
-- Others are told whose she is now (docs of the handshake: ADR 0531).
function Life.Tell(ent,owned)
 Life.ForgetOwners()
 if Life.quiet then return end
 local ok,err=pcall(hook.Run,'MMDHLLifeOwns',ent,owned)
 if not ok then ErrorNoHalt('[Model Hotloader] MMDHLLifeOwns: '..tostring(err)..'\n') end
end
-- Awake, asleep or lifeless: a ragdoll's own state, chosen by the player who made it.
function Life.SetRest(p,rest,quiet)
 if p.kind~='ragdoll' then return false end
 if rest~='awake' and rest~='asleep' and rest~='lifeless' and rest~='dead' then rest='awake' end
 p.rest=rest
 if rest~='awake' then p.neckOn=nil if p.b.head then p.b.head[4]=0 end end
 local now=CurTime()
 -- (Killed before it was saved or copied: still so. Brought to life: whatever was, is over.)
 if rest=='dead' then p.m.plan=nil K.SetState(p.m,now,'dead') p.m.awake=0 K.Drop(p.m) K.LookAway(p.m,now,1e6)
 elseif p.m.state=='dead' or p.m.state=='dying' or p.m.state=='going' then
  -- Restart with empty targets. The last jerk and delayed sounds belonged to the previous body.
  p.b,p.neckOn,p.lifts=B.New(),nil,nil
  K.Revive(p.m,now,.6)
  if rest=='awake' and not quiet then
   -- Let the restored state reach the client before playing its first breath.
   local act=K.Happen(p.m,now,'sigh',.4)
   if act then act.tag='relief' K.Do(p.m,now+.18,act) end
  end
 end
 if rest=='asleep' and p.m.state=='awake' then K.SetState(p.m,now,'asleep') p.m.drowsy=1 K.Drop(p.m) K.LookAway(p.m,now,0) if quiet then p.m.awake=0 end
 elseif rest=='awake' and (p.m.state=='asleep' or p.m.state=='out') then Life.Happen(p.ent,'wake',p.m.state=='out' and .6 or .5) end
 p.nextAt=0 p.sentWho=nil
 if not quiet then store(p) end
 return true
end

local sight={mask=MASK_SOLID_BRUSHONLY}
local function clear(from,to) sight.start,sight.endpos=from,to return not util.TraceLine(sight).Hit end
-- Showing it -------------------------------------------------------------------------------------------------------------
local SECONDS={hurt1=.6,hurt2=.8,hurt3=1,hurt4=.9,strain=.9,fear=.7,sigh=.9,yawn=1.4,laugh=.7,drop=.7,cough=.8,last=1}
-- Which take of a sound: lane sound's bag, where every take has its turn before one comes again; else any.
local function diceFor(p,moment)
 local v=mmdhl.lifeVoices
 return v and v.Dice and p.voice and p.voice~='none' and v.Dice(p.voice,moment) or math.random(0,4095)
end
local function clipSeconds(p,moment,dice)
 local v=mmdhl.lifeVoices
 local clip=v and v.Clip and p.voice and p.voice~='none' and v.Clip(p.voice,moment,dice)
 return clip and clip.seconds or SECONDS[moment] or .5
end
local function look(p,l,seconds,now)
 local m=p.m
 if l.ent and not IsValid(l.ent) and l.ent~=nil and not l.pos then return end
 if l.kind=='wound' and not l.bone then return end
 K.LookAt(m,now,seconds,{ent=l.ent,pos=l.pos,bone=l.bone,kind=l.kind,interest=l.interest,key=l.key})
end
-- How many who are awake stand near each player. A small sound nobody asked for is sweet from one and a nuisance from a room
-- full: where there are more than Life.FEW it is never made, and near one player not twice within half a minute. Asked by
-- somebody, only the one who is meant answers aloud (Life.Asks marks her); the others nod.
Life.FEW,Life.ROOM=3,520
local company,hushed,countAt=setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'}),0
local function count(now)
 if now<countAt then return end countAt=now+1
 for _,ply in ipairs(player.GetHumans()) do
  local at,n=ply:EyePos(),0
  for ent,p in pairs(cast) do if ent~=ply and p.head and p.rest~='lifeless' and p.m.state=='awake' and p.head:DistToSqr(at)<Life.ROOM*Life.ROOM then n=n+1 end end
  company[ply]=n
 end
end
Life.Company=company
function Life.Asks(p) p.askedTill=CurTime()+4 end
local function heardWell(p,own,now)
 local near=p.near if not IsValid(near) then return not own end
 local n=company[near] or 0
 if own then return n<=Life.FEW and now>=(hushed[near] or 0) end
 return n<=1 or now<(p.askedTill or 0)
end
local function bones(p) if not p.boneOf then p.boneOf=Life.BonesOf(p.ent) end return p.boneOf end
Life.HAND_BODY={handL=7,handR=11} -- physics bodies
Life.BODY_OF={chest=2,head=3,armL=5,foreL=6,handL=7,armR=9,foreR=10,handR=11}
-- Whether a hand of hers may go somewhere: one who stands, with empty hands, and whom nothing else moves.
local function handFree(p) return (p.kind=='npc' or p.kind=='player') and (p.grips or 0)==0 and not p.posed and not p.dancing and not p.driven and p.m.state=='awake' end
-- The nearest player's eyes, for what should be done where one sees it; nil: nobody is near enough to see a hand move.
Life.SEES=1100
local function watcher(p)
 local at,best,bestD=p.ent:WorldSpaceCenter(),nil,Life.SEES*Life.SEES
 for _,ply in ipairs(player.GetHumans()) do if ply~=p.ent then local eye=ply:EyePos() local d=eye:DistToSqr(at) if d<bestD then best,bestD=eye,d end end end
 return best
end
Life.Watcher=watcher
-- Of somebody's two hands (bodies 7, 11) or feet (14, 17) the one nearer to a place: true for the left one.
local function nearer(ent,limb,eye)
 local l,r=ent:GetPhysicsObjectNum(limb=='foot' and 14 or 7),ent:GetPhysicsObjectNum(limb=='foot' and 17 or 11)
 return IsValid(l) and IsValid(r) and l:GetPos():DistToSqr(eye)<=r:GetPos():DistToSqr(eye)
end
-- Somebody who is going looks for a friend, or for the sky.
local up=Vector(0,0,1)
local function finds(p,what,now)
 local head=p.head or p.ent:WorldSpaceCenter()
 if what=='friend' then
  local best,bestD=nil,420
  for ent,q in pairs(cast) do if q~=p and q.head and q.m.state=='awake' and q.rest~='lifeless' then local d=q.head:Distance(head) if d<bestD and clear(head,q.head) then best,bestD=ent,d end end end
  if best then return {ent=best,kind='friend',interest=.7,key=best} end
 end
 return {pos=head+Vector(math.Rand(-90,90),math.Rand(-90,90),220),kind='place',interest=.5,key='sky'}
end
-- A look round: some way off to a side, level.
local function round_(p) local a=math.Rand(0,2*math.pi) return {pos=(p.head or p.ent:WorldSpaceCenter())+Vector(math.cos(a)*220,math.sin(a)*220,10),kind='place',interest=.6,key='round'} end
local BUBBLE={} for i,name in ipairs(Life.BUBBLES) do BUBBLE[name]=i end
local SHOWS={hand={'handL','handR'},fore={'foreL','foreR'},head={'head','head'}}
-- Whether nothing more important holds her eyes, for a glance that can wait.
local function eyesFree(p,now)
 local m,f,l,ent=p.m,p.facts,p.m.look,p.ent
 if m.state~='awake' or m.fear>.35 or (f.threat or 0)>.05 or f.held or f.swims or p.dancing or p.driven then return false end
 if l and now<l.untill and (l.strong or (l.interest or 0)>=.5) then return false end
 return not (ent:IsNPC() and ent.GetEnemy and IsValid(ent:GetEnemy()))
end
local function carried(p) return IsValid(p.heldBy) or IsValid(p.movedBy) end
local function show(p,act,now)
 -- A hand can pick the body up between two beats. Discard the pending one without replaying it on release.
 if act.autoPulse and (carried(p) or number('twitch')<=0) then return end
 if (act.pose=='roll' or act.pose=='releasepose' or act.pose=='cheek') and carried(p) then return end
 local m,e=p.m,nil
 -- (It waits for its moment some seconds, then it is forgotten.)
 if act.mild and not eyesFree(p,now) then act.tries=(act.tries or 0)+1 if act.tries<=5 and m.state=='awake' then K.Do(m,now+1.1,act) end return end
 if act.finds then act.look=act.finds=='round' and round_(p) or finds(p,act.finds,now) end
 if act.near then
  local eye=watcher(p) if eye then act.left=nearer(p.ent,act.near,eye) end
  -- (Unless she lies on that one.)
  local top=L.Upper(m) if top then act.left=top=='L' end
  local stuck,limb=m.plan and m.plan.stuck,act.near=='foot' and 'leg' or 'arm'
  if stuck and stuck[limb..(act.left==false and 'R' or 'L')] and not stuck[limb..(act.left==false and 'L' or 'R')] then act.left=act.left==false end
 end
 if act.shows then act.bone=SHOWS[act.shows][act.left==false and 2 or 1] end
 if act.look then
  look(p,act.look,act.seconds or 1.5,now)
  -- (Looked back at a friend who stands with her: pair.)
  if act.mate and p.mates and m.look then p.mates[act.mate]=true p.pairAt=now+K.Span(m,26,.5) m.nextIdle=max(m.nextIdle,m.look.untill+.3) end
 end
 local v,ev=act.v,act.ev
 -- One who stands puts a hand on the place that hurts (the natives reach for it); a ragdoll's muscles do it (Life.Pose).
 local reach=act.pose=='wound' and act.bone~=nil and p.kind=='npc' and handFree(p) and (act.s or 0)>=.28
 if ev=='hold' and not handFree(p) then ev=nil end
 -- (Somebody plays a player's character: it cries out, but it does not hum, sigh or yawn into their ear.)
 if v and p.kind=='player' and (K.RANK[v] or 0)<2 and m.distress<.3 then v=nil end
 -- (A sound an older set of voices does not have.)
 if v and act.instead then local w=mmdhl.lifeVoices if not (w and w.Clip and p.voice and p.voice~='none' and w.Clip(p.voice,v,0)) then v=act.instead end end
 if v and (act.own or K.RANK[v]==0) and not heardWell(p,act.own,now) then v=nil end
 if v and K.MaySpeak(m,now,v,act.own) then
  if act.own and p.near then hushed[p.near]=now+math.Rand(18,35) end
  e={ev=ev or reach and 'reach' or nil,v=v,vs=act.vs,dice=diceFor(p,v)}
  K.Spoke(m,now,v,clipSeconds(p,v,e.dice))
 elseif ev or act.hands or reach then e={ev=ev or reach and 'reach' or nil} end
 if e then
  local bone=act.bone if isstring(bone) then bone=bones(p)[Life.BODY_OF[bone]] end
  local dir=act.dir if act.way then dir=Vector(act.way[1],act.way[2],act.way[3]):GetNormalized() end
  e.ent,e.s,e.dir,e.bone,e.hands,e.air,e.seed=p.ent,act.s,dir,bone,act.hands,act.air,math.random(0,255)
  if #out<Life.MOST_EVENTS*2 then out[#out+1]=e end
 end
 -- Air she lets go of, water she coughs up; and, once, how to help her.
 if act.bubbles and #out<Life.MOST_EVENTS*2 then out[#out+1]={ent=p.ent,ev='bubbles',s=act.s or .5,bone=BUBBLE[act.bubbles],seed=math.random(0,255)} end
 if act.spit and #out<Life.MOST_EVENTS*2 then out[#out+1]={ent=p.ent,ev='spit',s=act.spit,seed=math.random(0,255)} end
 if act.pose then Life.Pose(p,act,now) end
 -- (Whoever stands on her feels it, where lane ragdoll's part says how.)
 if act.shoves then
  local load,active=Life.burdens[p.ent],mmdhl.active
  if load and load.kind=='player' and IsValid(load.by) and active and active.Shove then
   -- (He goes to the other side than she rolls to.)
   local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[p.ent] local fx,fy,fz,ux,uy,uz if st then fx,fy,fz,ux,uy,uz=B.Chest(A,st) end
   local way=fz and Vector(uy*fz-uz*fy,uz*fx-ux*fz,0)*(act.side or 1) or Vector(math.Rand(-1,1),math.Rand(-1,1),0)
   active.Shove(load.by,way,act.shoves,p.ent)
  end
 end
 if act.gesture then Life.Gesture(p,act.gesture) end
end
Life.Show=show
-- A gesture of the game's own animations over whatever an NPC does: a wave, the arms before the face. Only for one who stands
-- about with empty hands.
Life.GESTURES={wave={near='Wave_close',far='Wave'},guard={near='Fear_Reaction_gesture'}}
function Life.Gesture(p,name)
 local ent,g=p.ent,Life.GESTURES[name]
 if not g or p.kind~='npc' or p.driven or p.dancing or p.posed or (p.grips or 0)~=0 or p.heldBy or not ent.AddGestureSequence or ent:IsMoving() or ent:GetVelocity():Length()>25 then return false end
 local id=ent:LookupSequence(g.far and (p.nearest or 0)>260 and g.far or g.near)
 if not id or id<1 then return false end
 local layer=ent:AddGestureSequence(id,true)
 if layer and layer>=0 then ent:SetLayerBlendIn(layer,.22) ent:SetLayerBlendOut(layer,.35) end
 return true
end
-- Somebody she looks at for a while stands at her side: she turns round to them, with the game's own steps for a turn. Only an
-- NPC that stands about with nothing to do and may do small things by itself; where the AI is switched off nobody turns.
Life.ASIDE=50 -- degrees off her way before she does
local turning,noAI={},GetConVar('ai_disabled')
local TOWARD={player=true,speaks=true,threat=true,lens=true,dance=true,hurt=true,sound=true,said=true}
local function free(p)
 local ent=p.ent
 if p.kind~='npc' or p.driven or p.dancing or p.posed or p.heldBy or p.m.state~='awake' or not IsValid(ent) or not ent.SetIdealYawAndUpdate or noAI and noAI:GetBool() then return false end
 local s=ent:GetNPCState() if s~=NPC_STATE_IDLE and s~=NPC_STATE_ALERT then return false end
 return not IsValid(ent:GetEnemy()) and not ent:IsMoving() and ent:GetVelocity():LengthSqr()<25
end
local function turnRound()
 local now,any=CurTime(),false
 for p,t in pairs(turning) do
  if cast[p.ent]==p and free(p) then
   local k=clamp((now-t.from)/t.takes,0,1)
   p.ent:SetIdealYawAndUpdate(t.yaw+t.way*k*k*(3-2*k),360)
   if k<1 then any=true else turning[p]=nil end
  else turning[p]=nil end
 end
 if not any then hook.Remove('Tick','MMDHL.LifeTurn') end
end
function Life.Face(p,now)
 local l,m=p.m.look,p.m
 if p.kind~='npc' or turning[p] then return end
 local at=l and now<l.untill and l.interest>.4 and TOWARD[l.kind] and (IsValid(l.ent) and l.ent:GetPos() or l.pos) or nil
 local dt=min(now-(p.facedAt or now),1) p.facedAt=now
 local to=at and at-p.ent:GetPos() if to then to.z=0 end
 local way=to and to:LengthSqr()>100 and math.AngleDifference(to:Angle().y,p.ent:GetAngles().y) or 0
 -- (First the eyes and the head go; the feet follow when it lasts, or when she looks there again and again.)
 if number('lively')<=0 or math.abs(way)<Life.ASIDE then p.aside=max(0,(p.aside or 0)-dt*(at and 1 or .35)) return end
 -- Nobody turns the back on somebody who stands right before them, but for something that frightens.
 if l.kind~='threat' and p.near and l.ent~=p.near and p.nearest and p.nearest<170 then
  local mine=p.near:GetPos()-p.ent:GetPos()
  if math.abs(math.AngleDifference(mine:Angle().y,p.ent:GetAngles().y))<60 then return end
 end
 p.aside=(p.aside or 0)+dt
 if p.aside<.5+1.1*(1-m.tempo) or not free(p) then return end
 p.aside=0
 -- Not to the last degree: nobody squares up to somebody like a soldier.
 way=way-(way>0 and 1 or -1)*math.Rand(4,16)
 turning[p]={from=now,takes=.5+math.abs(way)/(120+60*m.tempo),yaw=p.ent:GetAngles().y,way=way}
 hook.Add('Tick','MMDHL.LifeTurn',turnRound)
 return true
end
local function flush()
 local n=#out if n==0 then return end
 for _,ply in ipairs(player.GetHumans()) do
  local mine={}
  for i=1,n do
   local e=out[i]
   if IsValid(e.ent) and #mine<Life.MOST_EVENTS and (e.only==nil or e.only==ply) and (e.ent==ply or ply:TestPVS(e.ent)) then mine[#mine+1]=e end
  end
  if #mine>0 then
   net.Start(Life.NET) net.WriteUInt(#mine,5) for i=1,#mine do Life.WriteEvent(mine[i]) end net.Send(ply)
  end
 end
 for i=1,n do out[i]=nil end
end
Life.Flush=flush
-- What moves her, for the natives.
local function moves(p)
 if p.dancing or p.kind=='dancer' then return 'dance' end
 if p.m.state=='dead' then return 'dead' end
 if p.m.state=='going' or p.m.state=='out' and p.m.faint and p.m.faint.settled then return p.driven and 'driven' or 'out' end
 if p.said and p.said.kind then return p.said.kind end
 if p.driven then return 'driven' end
 if p.kind=='npc' or p.kind=='player' then return p.posed and 'posed' or 'living' end
 return p.posed and 'posed' or 'limp'
end
local function publish(p,now)
 local ent,m=p.ent,p.m
 local stage=p.rest=='lifeless' and 1 or L.Stage(m)
 if stage~=(p.stage or 1) then local before=p.stage or 1 p.stage=stage Life.Told('MMDHLLifeStage',ent,stage,before) end
 local alive=p.rest~='lifeless' and (not p.still or p.m.state=='dead' or p.m.state=='going')
 local who=alive and p.who or 0
 if who~=p.sentWho then ent:SetNW2Int(Life.WHO,who) p.sentWho=who end
 if not alive then if p.sentA~=0 or p.sentB~=0 or p.sentLook~=0 then ent:SetNW2Int(Life.A,0) ent:SetNW2Int(Life.B,0) ent:SetNW2Int(Life.LOOK,0) p.sentA,p.sentB,p.sentLook=0,0,0 end return end
 local a,b=K.Pack(m,K.Moods(m,p.moods),moves(p),p.posedFace,p.posedEyes)
 if a~=p.sentA then ent:SetNW2Int(Life.A,a) p.sentA=a end
 if b~=p.sentB then ent:SetNW2Int(Life.B,b) p.sentB=b end
 local l,v=m.look,0
 if m.lookChanged then p.lookCount=p.lookCount+1 m.lookChanged=nil end
 if l and now<l.untill then
  if l.ent then if IsValid(l.ent) then v=K.PackLook(1,l.ent:EntIndex(),l.interest,p.lookCount) end
  elseif l.bone then v=K.PackLook(2,Life.HAND_BODY[l.bone] and bones(p)[Life.HAND_BODY[l.bone]] or l.bone,l.interest,p.lookCount)
  elseif l.pos then
   if p.sentAt~=l.pos then ent:SetNW2Vector(Life.AT,l.pos) p.sentAt=l.pos end
   v=K.PackLook(3,0,l.interest,p.lookCount)
  end
 end
 if v~=p.sentLook then ent:SetNW2Int(Life.LOOK,v) p.sentLook=v end
end

-- The facts ----------------------------------------------------------------------------------------------------------------
-- Whether she can see a thing: asked again after 0.6 to 1 s.
local function sees(p,key,from,to,now)
 local v=p.vis[key]
 if not v or now>=v.till then v=v or {} p.vis[key]=v v.ok=clear(from,to) v.till=now+math.Rand(.55,.95) end
 return v.ok
end
-- Where her eyes are and which way her head points. The 'eyes' attachment is asked for once: it makes the game set up all her
-- bones. After that a ragdoll's come from the body of her head, and an NPC's from where the game says it looks from (on the
-- server its head only follows the animation; the natives turn it on each screen).
local function headOf(p)
 local ent=p.ent
 if ent:IsPlayer() then return ent:EyePos(),ent:GetAimVector(),up end
 if not ent:IsRagdoll() then return ent:EyePos(),ent:GetForward(),up end
 local body=ent:GetPhysicsObjectNum(3)
 if not IsValid(body) then return ent:WorldSpaceCenter(),ent:GetForward() end
 local at,turned=body:GetPos(),body:GetAngles()
 if p.eyesOn~=ent then
  p.eyesOn,p.eyesAt,p.eyesTo=ent,nil,nil
  local id=ent:LookupAttachment('eyes') or 0 local a=id>0 and ent:GetAttachment(id)
  -- (Its bones may be a tick older than its bodies: near enough while she does not fly, else asked again.)
  if a and a.Pos:DistToSqr(at)<60*60 then p.eyesAt,p.eyesTo=WorldToLocal(a.Pos,a.Ang,at,turned) else p.eyesOn=nil return at,ent:GetForward(),up end
 end
 local eyes,way=LocalToWorld(p.eyesAt,p.eyesTo,at,turned)
 return eyes,way:Forward(),way:Up()
end
-- The water's surface over a place, waves and all where the RTX water says it; nil: no water there.
local WATER=bit.bor(CONTENTS_WATER,CONTENTS_SLIME or 0)
local function wetAt(pos) return bit.band(util.PointContents(pos),WATER)~=0 end
local function surfaceAt(pos,ent)
 local W=RTXWater if istable(W) and W.SurfaceAt then return W.SurfaceAt(pos,ent) end
 -- (The map's own: up out of the water, and down to it again.)
 local top=pos+Vector(0,0,wetAt(pos) and 400 or 30) if wetAt(top) then return top.z end
 sight.start,sight.endpos,sight.mask=top,pos-Vector(0,0,90),WATER
 local t=util.TraceLine(sight) sight.mask=MASK_SOLID_BRUSHONLY
 return t.Hit and not t.StartSolid and t.HitPos.z or nil
end
-- Whether her mouth is under water: a point below and before her eyes, not her head's middle. (A puddle of ten centimetres is enough;
-- floating on her back she breathes.)
local function drowns(p,eyes,front,way)
 local mouth=eyes-way*2.4+front*.6 p.mouth=mouth
 local wet=wetAt(mouth)
 if not wet and (not p.wetSince or not (RTXWater and RTXWater.SurfaceAt)) then return false end
 local z=surfaceAt(mouth,p.ent) p.surface=z or p.surface
 if z==nil then return wet end
 return mouth.z<z-.3
end
-- How a weapon is held (Life.GripOf): round its handle with the right hand, the left under it, or beside.
local HOLD={pistol='long',revolver='long',smg='long',ar2='long',shotgun='long',rpg='long',crossbow='long',physgun='long',camera='both',duel='both',melee='one',melee2='both',knife='one',grenade='one',slam='both',passive='long'}
function Life.GripOf(ent)
 local w=ent.GetActiveWeapon and ent:GetActiveWeapon() or nil
 if not IsValid(w) then return 0 end
 return K.GRIP[HOLD[w.GetHoldType and w:GetHoldType() or ''] or 'none']
end
-- What a weapon in somebody's hands is to her: 'gun', 'camera' or nil.
local HARMLESS={weapon_physgun=true,weapon_physcannon=true,gmod_tool=true,weapon_medkit=true,weapon_fists=true,none=true,weapon_empty_hands=true,weapon_mmdhl=true,weapon_crowbar=true,weapon_stunstick=true,weapon_bugbait=true}
local GUNS={pistol=true,revolver=true,smg=true,ar2=true,shotgun=true,rpg=true,crossbow=true,duel=true}
function Life.Points(ply)
 local w=ply:GetActiveWeapon() if not IsValid(w) then return nil end
 local class=w:GetClass()
 if class=='gmod_camera' then return 'camera' end
 if HARMLESS[class] then return nil end
 local hold=w.GetHoldType and w:GetHoldType() or ''
 if GUNS[hold] or w:GetPrimaryAmmoType()>=0 then return 'gun' end
 return nil
end
-- Two characters see each other or do not: one question for both, and not as often as for a player.
local function meets(p,q,from,to,now)
 local v=p.vis[q]
 if not v or now>=v.till then
  local w=q.vis[p] if w and now<w.till then return w.ok end
  v=v or {} p.vis[q]=v v.ok=clear(from,to) v.till=now+math.Rand(1.4,2.2)
 end
 return v.ok
end
-- Things that draw the eye for a moment: {ent=|pos=, kind=, till=, by=}. Few, and old ones go.
local things={}
function Life.Notice(thing,seconds)
 thing.till=CurTime()+(seconds or 3)
 if #things>=12 then table.remove(things,1) end
 things[#things+1]=thing
end
local function rootOf(p) local ph=p.ent:GetPhysicsObject() return IsValid(ph) and ph or nil end
local down={mask=MASK_SOLID_BRUSHONLY}
local function heightOver(pos) down.start,down.endpos=pos,pos-Vector(0,0,420) local t=util.TraceLine(down) return t.Hit and pos.z-t.HitPos.z or 420 end
-- Whether a tool, a saved pose or another add-on holds her face (any weight of it on the server: the layer never writes
-- one), her eyes, or her bones. Looked at once a second.
local FACE={'困る','怒り','上','下','真面目','にこり','まばたき','笑い','ウィンク','ウィンク右','ウィンク２','ｳｨﾝｸ２右','ウィンク２右','なごみ','はぅ','びっくり','じと目','ｷﾘｯ','キリッ','あ','い','う','え','お','ん','ワ','ω','∧','▲','口角上げ','口角下げ','口横広げ','にやり','にやり２','ぺろっ','てへぺろ','痛み','痛み1','痛み2','痛み１','痛み２','mouth_pain','mouth_pain_open','fcl_mth_sorrow'}
for i=1,#FACE do FACE[FACE[i]]=true end
local faceOf=setmetatable({},{__mode='k'})
local function faceSlots(ent)
 local rig=mmdhl.GetRig(ent) if not rig then return {} end
 local list=faceOf[rig]
 if not list then list={} for i,m in ipairs(rig.morphs or {}) do if FACE[string.lower(m.original or '')] then list[#list+1]=i-1 end end faceOf[rig]=list end
 return list
end
-- Whether somebody has turned or moved an eye. (MMDHLEyeDriver says 'bones' for good once anybody wrote one, with nothing too:
-- a dance does at its start and its end.)
local function eyesMoved(ent)
 for _,name in ipairs({'Eye_L','Eye_R'}) do
  local b=ent:LookupBone(name)
  if b and (ent:GetManipulateBoneAngles(b)~=angle_zero or ent:GetManipulateBonePosition(b)~=vector_origin) then return true end
 end
 return false
end
-- Whether somebody has bent a finger of that hand (the Finger Poser, a saved pose): then the hand is theirs.
local FINGERS={'0','1','11','2','21','3','31','4','41'}
local function fingersPosed(ent,side)
 for _,n in ipairs(FINGERS) do local b=ent:LookupBone('ValveBiped.Bip01_'..side..'_Finger'..n) if b and ent:GetManipulateBoneAngles(b)~=angle_zero then return true end end
 return false
end
local function tools(p,now)
 if now<(p.toolsAt or 0) then return end
 p.toolsAt=now+1
 local ent=p.ent
 -- (Who hates a player, the Dynamic Active Ragdoll says, for its bodies and for NPCs of its own.)
 local active=mmdhl.active p.hostile=active and active.Hostile and active.Hostile(ent)==true or nil
 local face=false
 if not p.dancing then for _,i in ipairs(faceSlots(ent)) do local w=mmdhl.GetMorphWeight(ent,i) if w and math.abs(w)>.04 then face=true break end end end
 p.posedFace=face
 local target=ent.MMDEyeTarget
 p.posedEyes=ent.MMDHLEyeDriver=='bones' and eyesMoved(ent) or ent.MMDHLEyeDriver=='target' and isvector(target) and not target:IsZero() or false
 -- What she holds, if anything, is what her fingers close round.
 local grips=(p.kind=='npc' or p.kind=='player') and Life.GripOf(ent) or 0
 if (p.kind=='npc' or p.kind=='player') and not p.dancing then
  if now>=(p.fingersAt or 0) then p.fingersAt=now+3 p.poseL,p.poseR=fingersPosed(ent,'L'),fingersPosed(ent,'R') end
  if p.poseL or p.poseR then grips=(p.poseL and p.poseR or grips~=0) and K.GRIP.leave or p.poseL and K.GRIP.leaveL or K.GRIP.leaveR end
 end
 if grips~=p.grips then p.grips=grips p.who=K.PackWho(p.m.seed,p.m.temper,Life.VoiceIndex(p.voice),grips) end
 -- Frozen by hand, all of her: a picture somebody made, and nothing in it moves by itself. A hand or two frozen: she hangs.
 local frozen=0
 if ent:IsRagdoll() then
  for i=0,ent:GetPhysicsObjectCount()-1 do local ph=ent:GetPhysicsObjectNum(i) if IsValid(ph) and not ph:IsMotionEnabled() then frozen=frozen+1 p.pinned=i end end
 end
 p.frozen=frozen>=12 p.hangs=frozen==1 p.pins=frozen
 p.posed=next(ent.MMDHLManual or {})~=nil
 p.still=ent:IsRagdoll() and not p.driven and not p.dancing and (p.frozen or p.posed or p.posedFace and p.kind=='ragdoll' and not ent.MMDHLBeforeFace or ent:GetNWBool('IsStatue',false))
end
local people=player.GetAll
-- What there is to see, one entry each; the tables are used again at her next turn (K.ChooseLook copies what it takes).
local function note(p,key,kind,d,off,ent,pos,gazes)
 local list,pool=p.list,p.pool
 local n=#list+1
 local e=pool[n] if not e then e={} pool[n]=e end
 e.key,e.kind,e.d,e.off,e.ent,e.pos,e.gazes=key,kind,d,off,ent,pos,gazes
 list[n]=e
end
local function tidy(p,now)
 p.tidyAt=now+20
 for k,v in pairs(p.vis) do if now>v.till+5 then p.vis[k]=nil end end
 for _,t in ipairs({p.m.trust,p.m.seen,p.met or K.NOTHING,p.stare or K.NOTHING,p.went or K.NOTHING,p.spoke or K.NOTHING,p.mates or K.NOTHING}) do
  for k in pairs(t) do if (isentity(k) or istable(k)) and k.IsValid and not k:IsValid() then t[k]=nil end end
 end
end
local function gather(p,now,dt)
 if now>=(p.tidyAt or 0) then tidy(p,now) end
 local ent,m,f=p.ent,p.m,p.facts
 for k in pairs(f) do f[k]=nil end
 f.twitch=number('twitch')/100
 for i=#p.list,1,-1 do p.list[i]=nil end
 local head,front,way=headOf(p)
 p.head,p.front=head,front
 local own=ent:IsPlayer() and ent or nil
 local ragdoll=ent:IsRagdoll()
 f.ragdoll=ragdoll
 f.resting=ragdoll and p.said and p.said.kind=='limp' or false
 -- What another system says of her.
 if next(p.feel) then local felt=p.felt or {} p.felt=felt for k in pairs(felt) do felt[k]=nil end for _,said in pairs(p.feel) do for k,v in pairs(said) do if v>(felt[k] or 0) then felt[k]=v end end end f.feel=felt end
 -- Water and fire.
 local mid=ent:WorldSpaceCenter()
 local inWater=bit.band(util.PointContents(mid),CONTENTS_WATER)~=0
 local lies=ragdoll and (p.kind=='ragdoll' or p.kind=='body')
 if lies then f.mouth=(p.pins or 0)<2 and drowns(p,head,front,way) f.under=f.mouth f.drown,f.hold,f.back=number('drown')~=0,number('drown_hold'),number('drown_back')
 else f.under=wetAt(head) end
 f.water=f.under and 3 or inWater and 2 or 0
 -- (She swims: by herself, or as the active ragdoll has it; whoever only stands in water does not.)
 local swims=Life.swimmers[p]
 f.swims=ragdoll and not f.mouth and (swims and (swims.sits and .3 or 1) or p.driven and inWater and p.surface and head.z-p.surface<24 and 1) or nil
 f.fire=ent:IsOnFire()
 if inWater or f.under then
  if not p.wetSince then p.wetSince=now if ragdoll and not p.driven then Life.Float(ent) end Life.Happen(ent,'cold',f.under and .85 or .5) end
 elseif p.wetSince then p.wetSince,p.surface=nil,nil if ragdoll then Life.Float(ent,false) end end
 if p.wasUnder and not f.under and not (lies and f.drown) then Life.Happen(ent,'air',clamp(p.wasUnder/9,.2,1)) end
 p.wasUnder=f.under and (p.wasUnder or 0)+dt or nil
 -- Her body.
 local v=ent:GetVelocity()
 local root=ragdoll and rootOf(p)
 if root then v=root:GetVelocity() end
 local speed=v:Length()
 -- (The game says 0 of an NPC that walks: where was she a moment ago?)
 if p.kind=='npc' and not ragdoll then
  local at=ent:GetPos()
  if p.stood and now>p.stoodAt and now-p.stoodAt<1.2 then speed=max(speed,min(400,at:Distance(p.stood)/(now-p.stoodAt))) end
  p.stood,p.stoodAt=at,now
 end
 f.speed=speed
 if p.kind=='npc' or own then local h,full=ent:Health(),ent:GetMaxHealth() f.health=full>0 and clamp(h/full,0,1) or 1
  if p.lastHealth and h-p.lastHealth>=max(4,full*.04) and h<=full+1 and now-p.born>2 then Life.Happen(ent,'heal',clamp((h-p.lastHealth)/max(1,full*.5),.2,1),{by=p.healedBy}) end
  p.lastHealth=h
 end
 if own then f.running=own:OnGround() and own:IsSprinting() and speed>120 and 1 or speed>150 and .3 or 0 elseif p.kind=='npc' then f.running=clamp((speed-90)/140,0,1)*.7 end
 local held=p.heldBy
 if held and (not IsValid(held) or p.frozen) then p.heldBy=nil held=nil end
 local onBeam=carried(p)
 f.lying=ragdoll and not p.driven and not onBeam and (p.pins or 0)==0 and not inWater and speed<25
 -- (Which way up somebody lies who is dying: life_last.lua.)
 if ragdoll and (m.state=='dying' or m.state=='going' or m.faint) and not p.driven then local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[ent] local fz,lz if st then fz,lz=B.Lies(A,st) end f.prone,f.upper=fz~=nil and fz<-.35,lz end
 if ragdoll and not p.driven then
  -- (A ragdoll that sleeps lies where it lay.)
  local moving=root and not root:IsAsleep()
  p.moving=moving and speed>30
  if held or moving and speed>90 then
   local h=heightOver(mid)
   f.height=h f.lifted=h>24 or v.z>60
   if not held and f.lifted and v.z<-230 then
    if not p.falling then p.falling=now Life.Happen(ent,'drop',clamp((h-30)/220,.25,1)) end
    f.threat=max(f.threat or 0,.5)
   elseif not f.lifted then p.falling=nil end
  else p.falling=nil end
 end
 -- (One who stands is taken off her feet as well.)
 if held and not ragdoll then local h=heightOver(mid)-36 f.height=h f.lifted=h>12 end
 f.held=onBeam or p.hangs or p.said and p.said.held or false
 -- Only a free character resting against the ground tries to turn onto a cheek.
 f.faceDown=f.lying and f.prone and front and front.z<-.54 and not p.posedFace and not p.posedEyes
 if p.hangs then f.lifted=f.lifted or heightOver(mid)>24 end
 if held then note(p,held,'holder',100,0,held) end
 -- People.
 local best,bestD
 for _,ply in ipairs(people()) do
  if ply~=own and ply:Alive() then
   local eye=ply:EyePos() local d=eye:Distance(head)
   if d<Life.NEAR and (not best or d<bestD) then best,bestD=ply,d end
   if d<Life.NEAR then
    local to=(eye-head)/max(d,1)
    local off=math.deg(math.acos(clamp(front:Dot(to),-1,1)))
    local seen=sees(p,ply,head,eye,now)
    -- Where the player looks, and what is in their hands.
    local aim=ply:GetAimVector()
    local miss=math.deg(math.acos(clamp(-aim:Dot(to),-1,1)))
    local s=p.stare or {} p.stare=s
    if seen and miss<max(4,math.deg(math.atan(9/d))) then s[ply]=(s[ply] or 0)+dt else s[ply]=nil end
    local points=seen and d<700 and miss<max(3,math.deg(math.atan(17/d))) and Life.Points(ply)
    if points=='gun' and number('guns')~=0 then
     f.threat=max(f.threat or 0,(.55+.35*(1-d/700))*(1-.35*max(0,K.Trust(m,ply)-.35))) m.by=m.by or ply
     note(p,ply,'threat',d,off,ply)
    elseif points=='camera' and now>=(p.photoAt or 0) then p.photoAt=now+math.Rand(9,16) Life.Asks(p) Life.Happen(ent,'photo',.8,{by=ply})
    elseif points~='camera' and seen and off<115 and ply~=held then note(p,ply,now-(p.spoke and p.spoke[ply] or -100)<2 and 'speaks' or 'player',d,off,ply,nil,s[ply]) end
    -- Somebody walks into her; a light in her eyes.
    if d<52 and now>=(p.bumpAt or 0) and ply:GetVelocity():Dot(to)<-110 then p.bumpAt=now+1.4 Life.Asks(p) Life.Happen(ent,'bump',.6,{by=ply,dir=-to})
    elseif seen and d<420 and miss<6 and off<60 and now>=(p.lightAt or 0) and ply.FlashlightIsOn and ply:FlashlightIsOn() then p.lightAt=now+1.6 Life.Happen(ent,'dazzle',1-d/560,{by=ply}) end
    -- Somebody who begins to walk near her catches her eye.
    if seen and d<380 then
     local went=p.went or {} p.went=went
     local v=ply:GetVelocity():LengthSqr()
     if v>70*70 and not went[ply] then
      went[ply]=true K.Freshen(m,ply,.45)
      if m.look and (m.look.kind=='place' or m.look.kind=='own') then K.LookAway(m,now,math.Rand(.1,.45)) end
     elseif v<30*30 then went[ply]=nil end
    end
    if seen then
     -- Somebody new, or back after a while.
     local met=p.met or {} p.met=met
     if d<420 and off<115 then
      if now-(met[ply] or -100)>25 and now-p.born>1.5 then Life.Happen(ent,'notice',clamp(1-d/520,.2,1),{by=ply}) end
      met[ply]=now
     elseif met[ply] and d<650 then met[ply]=max(met[ply],now-12) end
    end
   end
  end
 end
 if own then f.near,f.friend,f.gazed=300,true,0
 elseif best and sees(p,best,head,best:EyePos(),now) then f.near,f.friend,f.gazed=bestD,K.Trust(m,best)>.1,p.stare and p.stare[best] or 0 K.SeenFor(m,best,now,dt*.25)
 elseif best then f.near=bestD<300 and bestD or nil end
 p.nearest,p.near=best and bestD or nil,best
 -- Others like her, and what else there is to see.
 if m.distress<.6 then
  for other,q in pairs(cast) do
   if q~=p and q.rest~='lifeless' then
    local at=q.head
    if at then
     local d=at:Distance(head)
     if d<(q.dancing and 700 or 420) then
      local to=(at-head)/max(d,1) local off=math.deg(math.acos(clamp(front:Dot(to),-1,1)))
      if off<110 and meets(p,q,head,at,now) then note(p,q,q.dancing and 'dance' or q.m.pain>.4 and 'hurt' or 'friend',d,off,other) end
     end
    end
   end
   if #p.list>=8 then break end
  end
  for i=#things,1,-1 do
   local t=things[i]
   if now>=t.till or t.ent~=nil and not IsValid(t.ent) then table.remove(things,i)
   elseif t.ent~=ent and #p.list<10 then
    local at=t.ent and t.ent:WorldSpaceCenter() or t.pos local d=at:Distance(head)
    if d<620 then
     local off=math.deg(math.acos(clamp(front:Dot((at-head)/max(d,1)),-1,1)))
     if off<120 and sees(p,t,head,at,now) then note(p,t.ent or t,t.kind,d,off,t.ent,not t.ent and at or nil) end
    end
   end
  end
 end
 if p.kind=='npc' and ent.GetEnemy then
  local enemy=ent:GetEnemy()
  if IsValid(enemy) and ent.GetNPCState and ent:GetNPCState()==NPC_STATE_COMBAT then
   local eye=enemy:EyePos()
   note(p,enemy,'threat',eye:Distance(head),0,enemy)
   f.feel=f.feel or {} f.feel.anger=max(f.feel.anger or 0,.2+.3*m.tough) f.feel.effort=max(f.feel.effort or 0,.34) f.threat=max(f.threat or 0,.22)
   m.anger=max(m.anger,.2+.3*m.tough)
  end
 end
 f.sleeps=p.kind=='ragdoll' and p.rest~='lifeless' and not p.frozen
 f.bed=p.rest=='asleep' f.who=best
 f.scale=number('lasting')/100 f.hostile=p.hostile
 tools(p,now)
 return f
end
-- A place some way off to look at: side and up in degrees from the way she faces.
local function placeFor(p)
 return function(m,side,up)
  local a=p.front:Angle()
  if not p.ent:IsRagdoll() then a.p=0 end
  return p.head+Angle(clamp(a.p>180 and a.p-360 or a.p,-60,60)-up,a.y+side,0):Forward()*600
 end
end
-- Two who stand together and have nothing to do look at each other now and then, the first time some seconds after they came to
-- stand together. Side by side and facing the same way is how people put two: so a friend may be up to Life.BESIDE degrees off her
-- front. There her head is at its limit and her eyes are in their corners (the natives turn a head no further for it), so it is a
-- short glance.
Life.BESIDE=105
local function offFront(q,at)
 if not (q.head and q.front) then return 0 end
 local to=at-q.head
 return math.deg(math.acos(clamp(q.front:Dot(to/max(to:Length(),1)),-1,1)))
end
local function pair(p,now)
 local m,mates,with=p.m,p.mates,nil
 for _,c in ipairs(p.list) do
  if c.kind=='friend' and c.d<210 and c.off<=Life.BESIDE then
   if not mates then mates=setmetatable({},{__mode='k'}) p.mates=mates end
   -- (Somebody new beside her: soon.)
   if mates[c.ent]==nil then mates[c.ent]=false p.pairAt=min(p.pairAt or math.huge,max(now,p.born+2.5)+K.Span(m,2.6,.35)) end
   if not with or mates[with.ent] and not mates[c.ent] then with=c end
  end
 end
 if now<(p.pairAt or 0) or m.state~='awake' or m.distress>.2 or m.look and m.look.untill>now or #m.queue>0 then return end
 local new=with~=nil and not mates[with.ent]
 p.pairAt=now+(new and K.Span(m,2.5,.4) or K.Span(m,24*(1.5-m.lively*.8),.5))
 local q=with and cast[with.ent]
 if not (q and q.m.state=='awake' and q.m.distress<.25 and not q.dancing and (new or now>=(q.pairAt or 0)-8)) then return end
 mates[with.ent]=true p.pairAt=now+K.Span(m,24*(1.5-m.lively*.8),.5)
 local look=K.LookAt(m,now,K.Span(m,with.off>80 and 1.4 or 2.4),{ent=q.ent,kind='friend',interest=.68,key=q})
 -- (And no small act of her own takes the glance away again in the same moment.)
 m.nextIdle=max(m.nextIdle,look.untill+.3)
 m.joyUp=min(1,m.joyUp+.12+.22*m.warm)
 local t=now+math.Rand(.45,1)
 if m.warm>.4 then K.Do(m,t+math.Rand(.3,.7),{ev=math.random()<.6 and 'nod' or 'tilt',s=.4,v=math.random()<.45 and 'hum' or nil,vs=.25,own=true,tag='idle'}) end
 -- She looks back, unless the other stands behind her. (If something comes between, she thinks of it herself a little later.)
 local off=offFront(q,p.head) if off>Life.BESIDE then return end
 if not q.mates then q.mates=setmetatable({},{__mode='k'}) end
 q.mates[p.ent]=q.mates[p.ent] or false q.pairAt=now+4
 K.Do(q.m,t,{look={ent=p.ent,kind='friend',interest=.68,key=p},seconds=K.Span(q.m,off>80 and 1.3 or 2),mate=p.ent,tag='idle'})
 q.m.joyUp=min(1,q.m.joyUp+.12+.22*q.m.warm)
 if q.m.warm>.4 then K.Do(q.m,t+math.Rand(.7,1.3),{ev=math.random()<.5 and 'nod' or 'tilt',s=.4,v=math.random()<.4 and 'yes' or nil,vs=.25,own=true,tag='idle'}) end
end
local function busy(p)
 local m=p.m
 return m.distress>.08 or p.heldBy or p.moving or p.facts.under or p.b.on and not p.b.stands or m.effort>.3
end
-- Those who stand by somebody who is dying keep an eye on her, and nobody hums there.
function Life.StandBy(p,now)
 if not p.head then return end
 for _,q in pairs(cast) do local m=q.m
  if q~=p and m.state=='awake' and not m.hostile and q.head and not q.dancing and not q.still and q.rest~='lifeless' and q.head:Distance(p.head)<350 and clear(q.head,p.head) then
   m.sad=max(m.sad,.25+.25*m.warm) m.joyUp=0 m.nextIdle=max(m.nextIdle,now+3.5)
   if m.pain<.4 then K.LookAt(m,now,K.Span(m,2.8),{ent=p.ent,kind='hurt',interest=.9,key=p.ent}) end
  end
 end
end
-- One character's turn. Returns true when her mind was worked out (that costs; showing an act that is due does not).
local function serve(p,now)
 local ent,m=p.ent,p.m
 if not IsValid(ent) then cast[ent]=nil return false end
 if ent:IsPlayer() and not ent:Alive() then p.nextAt=now+.5 return false end
 local worked=false
 if p.rest=='lifeless' then publish(p,now) p.nextAt=now+3 return false end
 -- A physics pose stops the motion, not the clock. Finish the plan quietly, even if the freeze began after death.
 if p.still or m.state=='dead' and m.plan and m.plan.stage=='nerves' then
  tools(p,now)
  if p.still then
   if m.plan then
    if m.state=='dead' then L.Nerves(m,now,true)
    elseif m.state=='dying' or m.state=='going' then L.Step(m,now) end
    K.Drop(m)
   end
   publish(p,now) p.nextAt=now+1 return false
  end
 end
 if m.state=='dead' then
  -- (Nothing is worked out for her any more: only when a nerve is due, and what was done to her.)
  if p.rest~='dead' and ent:IsRagdoll() then p.rest='dead' store(p) end
  if p.was~='dead' then p.was='dead' p.neckOn,p.lifts=nil,nil if p.b.head then p.b.head[4]=0 end end
  if m.plan and now>=(m.plan.next or 0) then local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[p.ent] if st then local _,lz=B.Lies(A,st) m.upper=lz end end
  local due=L.Nerves(m,now,carried(p) or number('twitch')<=0)
  while true do local act=K.Due(m,now) if not act then break end show(p,act,now) end
  publish(p,now)
  local act=K.NextAct(m)
  local root=not p.driven and rootOf(p) local moves=root and not root:IsAsleep()
  -- (Thrown into the water or taken out of it: she floats as a body does.)
  if root then
   local wet=wetAt(ent:WorldSpaceCenter())
   if wet and not p.wetSince then p.wetSince=now Life.Float(ent) elseif not wet and p.wetSince then p.wetSince=nil Life.Float(ent,false) end
  end
  p.nextAt=min(act or math.huge,due or math.huge,moves and now+.6 or now+5)
  return false
 end
 if now>=p.nextStep then
  worked=true
  local dt=min(now-(p.stepAt or now),1) p.stepAt=now
  local f=gather(p,now,dt)
  K.Step(m,now,f)
  local ongoing,loud if not p.dancing then ongoing,loud=K.Ongoing(m,now) end
  if ongoing then local pulls=ongoing=='strain' show(p,{ev=pulls and 'effort' or nil,s=pulls and clamp(.35+.6*m.strain-.4*m.tired,.2,1) or .7,v=ongoing,vs=(.3+.5*m.distress)*loud,pose=pulls and 'pull' or ongoing=='shiver' and not p.heldBy and 'hug' or nil},now) end
  if not p.dancing and not p.posedFace then
   pair(p,now)
   local c=p.ctx
   c.near,c.hands,c.stands,c.lies=f.near,not p.posed and (p.grips or 0)==0,not ent:IsRagdoll() and (f.speed or 0)<15,f.lying and f.near and f.near<450 and not p.b.on
   if not c.place then c.place=placeFor(p) end
   K.Idle(m,now,c,number('lively')/100*(p.nearest and 1 or .3))
  end
  -- (Whom somebody looks at who is dying, her last moments say.)
  if m.state=='awake' then if not p.dancing then K.ChooseLook(m,now,p.list) end
  elseif m.state=='under' then if not (m.look and now<m.look.untill) and p.head then K.LookAt(m,now,1.4,{pos=p.head+Vector(math.Rand(-20,20),math.Rand(-20,20),90),kind='place',interest=.7,key='surface'}) end
  elseif m.look and m.state~='dying' and not m.faint then K.LookAway(m,now,0) end
  -- She has gone under, or fallen asleep: what her muscles wanted ends with her will.
  if p.was~=m.state then p.was=m.state if m.state=='out' or m.state=='asleep' then B.Let(p.b,now,nil,.35) p.neckOn=nil if p.b.head then p.b.head[4]=0 end end end
  if (m.state=='dying' or m.state=='going') and p.b.on and Life.Crowded(p) then B.Let(p.b,now,nil,.3) if p.b.head then p.b.head[4]=0 end end
  if m.state=='dying' and not p.driven and now>=(p.watchedAt or 0) then p.watchedAt=now+K.Span(m,5) Life.StandBy(p,now) end
  Life.Water(p,now) Life.Carry(p,now) Life.Under(p,now) Life.Neck(p,now) Life.Face(p,now)
  local far=not p.nearest and not (p.heldBy or p.moving or Life.swimmers[p])
  p.nextStep=now+(far and Life.WAIT or busy(p) and Life.BUSY or Life.EASY)*math.Rand(.9,1.1)
 end
 while true do local act=K.Due(m,now) if not act then break end show(p,act,now) end
 publish(p,now)
 local act=K.NextAct(m)
 p.nextAt=act and min(act,p.nextStep) or p.nextStep
 return worked
end
-- Whoever is due, the longest waiting first when they are more than one turn can take: in a crowd everybody has a turn.
-- And no turn takes longer than Life.SLICE seconds: the rest have theirs in the next one, a twentieth of a second later.
Life.SLICE=.001
local due={}
local function longer(a,b) return a.nextAt<b.nextAt end
-- Whether somebody stands on one of them (life_burden.lua has the answer; here the question is kept going): who a player stands
-- on, and whoever had something on her a moment ago.
local bearingAt=0
-- (The game lets everybody walk through a corpse: whose foot is at her body treads on her all the same.)
Life.TREADS=11
local function treads(ply,now)
 local foot=ply:GetPos()
 for ent,p in pairs(cast) do
  if p.kind=='corpse' and (p.m.state=='dead' or p.m.state=='dying' or p.m.state=='going') and now>=(p.treadAt or 0) and ent:GetPos():DistToSqr(foot)<70*70 then
   local body,bestD=nil,Life.TREADS*Life.TREADS
   for i=0,17 do local ph=ent:GetPhysicsObjectNum(i) if IsValid(ph) then local at=ph:GetPos() local x,y=at.x-foot.x,at.y-foot.y local d=x*x+y*y if d<bestD and at.z-foot.z<18 and at.z-foot.z>-6 then body,bestD=i,d end end end
   -- (Each time a foot comes there or moves there, not for as long as somebody stands and looks.)
   local stands=body~=nil and p.trod==body and ply:GetVelocity():LengthSqr()<30*30
   p.trod=body
   if body and not stands then p.treadAt=now+1.7 Life.Happen(ent,'press',.55,{by=ply,bone=bones(p)[body],part=B.PART[body]}) end
  end
 end
end
Life.LAID=600
local movers={} Life.movers=movers
local function bearing(now)
 if now<bearingAt then return end bearingAt=now+.1
 -- Who of the dying and the dead may move now.
 local n=0
 for ent,p in pairs(cast) do
  local state=p.m.state
  if p.b.on and (state=='dying' or state=='going' or state=='dead') and IsValid(ent) then
   n=n+1 local x=movers[n] if not x then x={} movers[n]=x end
   local at,far=ent:GetPos(),math.huge for _,ply in ipairs(people()) do far=min(far,ply:EyePos():DistToSqr(at)) end
   x.who,x.far,x.dead=p,far,state~='dying'
  elseif p.over or p.place then p.over,p.place=nil,nil end
 end
 L.Rank(movers,n)
 for _,ply in ipairs(people()) do
  local on=ply:GetGroundEntity()
  if IsValid(on) and cast[on] and on:IsRagdoll() then Life.Burden(on) elseif ply:Alive() and ply:OnGround() then treads(ply,now) end
 end
 -- (Whoever stands there moves; a thing that has lain there for some seconds is asked for once a second.)
 for ent,load in pairs(Life.burdens) do
  local p=cast[ent]
  if load.by~=nil and p and (load.kind=='player' or now-(load.since or now)<3 or now>=(load.again or 0)) then
   -- (The dead of a heap that has come to rest: every five.)
   local root=p.m.state=='dead' and rootOf(p) load.again=now+(root and root:IsAsleep() and 5 or 1) Life.Burden(ent)
  end
 end
 -- Who has been struck by something it may lie on now; and, near a player, once in a while everybody: a crate laid down softly tells nobody.
 for ent,p in pairs(cast) do
  if p.driven or p.kind~='ragdoll' and p.kind~='corpse' then p.leans=nil
  elseif p.leans and p.leans>now then Life.Burden(ent)
  elseif now>=(p.loadAt or 0) then p.leans=nil p.loadAt=now+1.1+.05*(p.m.seed%9) local root=p.m.state=='dead' and rootOf(p) if root and root:IsAsleep() then p.loadAt=now+5 end local load=Life.burdens[ent] if (p.nearest or 1e9)<Life.LAID and not (load and load.by~=nil) then Life.Burden(ent) end end
 end
end
local function turn()
 local now,n,left=CurTime(),0,Life.STEPS
 count(now) bearing(now)
 for _,p in pairs(cast) do if now>=p.nextAt then n=n+1 due[n]=p end end
 for i=#due,n+1,-1 do due[i]=nil end
 if n>2 then table.sort(due,longer) end
 local began=SysTime()
 for i=1,n do
  local p=due[i]
  local ok,worked=pcall(serve,p,now)
  if not ok then
   -- A mind that fails is left alone for a while, and laid down for good when it fails again and again: a few messages, not
   -- one a turn.
   ErrorNoHalt('[Model Hotloader life] '..tostring(worked)..'\n')
   -- (Three within a few minutes: one now and then is forgotten.)
   if now-(p.failedAt or -999)>120 then p.failed=0 end p.failedAt=now
   p.failed=(p.failed or 0)+1 p.nextAt=now+5*p.failed
   if p.failed>=3 then p.rest='lifeless' if IsValid(p.ent) then undress(p.ent) end end
  elseif worked then left=left-1 if left<=0 or SysTime()-began>Life.SLICE then break end end
 end
 flush()
end

-- What other files of the add-on, and other lanes, say (docs: life_server.lua.md) ----------------------------------------------
local function person(ent) return ent~=nil and (cast[ent] or away[ent]) or nil end
Life.Person=person
-- Something happened to her: kind is one of life_model.lua's K.HAPPEN. ent=nil with 'bang': a noise at o.pos for all near.
function Life.Happen(ent,kind,s,o)
 if ent==nil then if kind=='bang' and o and isvector(o.pos) then Life.Bang(o.pos,s,o.by) return true end return false end
 s=tonumber(s)
 local p=person(ent) if not p or p.rest=='lifeless' or p.still and kind~='death' then return false end
 local now=CurTime()
 if p.dancing and kind~='hit' then return false end
 if K.Absent(p.m) then
  -- Manipulation is not an impact. Keep receiving independent shots and real falls after release.
  if kind=='lift' or kind=='release' or kind=='drop' then return false end
  if (kind=='land' or kind=='press') and IsValid(p.movedBy) and (not o or not IsValid(o.by) or o.by==p.movedBy) then return false end
 end
 if p.m.state=='dead' then if number('reactions')==0 or not K.TOUCHES[kind] then return false end p.touchedAt=now end
 if p.m.state=='going' and number('reactions')==0 then return false end
 local act=K.Happen(p.m,now,kind,s,o)
 if act and K.Absent(p.m) and K.TOUCHES[kind] then
  local part=o and o.part or act.bone and Life.PartOf(bones(p),act.bone) or nil
  local stage,left=Life.Struck(p.m,act,kind,part,now,p.facts.under or p.facts.mouth)
  if stage>=3 then Life.Told('MMDHLLifeBlow',p.ent,stage,kind,part,act.s,act.dir,act.air or 0,left) end
 end
 if act then show(p,act,now) end
 -- (How it goes from here is decided by what is known of the hit, not by how loudly it is told.)
 if kind=='death' then dying(p,now) end
 p.nextAt,p.nextStep=0,min(p.nextStep,now+.05)
 local strong=(kind=='hit' and (s or 0)>.25 and 'pain') or (kind=='drop' and 'fear') or ((kind=='startle' or kind=='miss') and 'startle') or ((kind=='release' or kind=='sigh') and 'relief') or
  (kind=='greet' and 'joy') or ((kind=='faint' or kind=='wake' or kind=='death') and kind) or nil
 if strong and now>=(p.toldAt or 0) then
  p.toldAt=now+1
  local ok,err=pcall(hook.Run,'MMDHLLifeFeeling',p.ent,strong,s or .5)
  if not ok then ErrorNoHalt('[Model Hotloader] MMDHLLifeFeeling: '..tostring(err)..'\n') end
 end
 return true
end
-- 1 living, 2 down: struck deadly, still herself, 3 out: only breath and nerves, 4 dead; nil: nobody the layer has, or a picture of somebody.
function Life.Stage(ent)
 local p=person(ent) if not p or p.rest=='lifeless' then return nil end
 local stage=L.Stage(p.m) return (stage>1 or not p.still) and stage or nil
end
-- Silent interactions still reset the cleanup timer, even when only a limb moved and the root sleeps.
function Life.Touched(ent)
 local p=person(ent) if p then p.touchedAt=CurTime() end
end
function Life.Held(ent)
 local p=person(ent) return p~=nil and IsValid(p.movedBy)
end
-- How long nothing has moved or touched her, seconds: 0 while she lives or her nerves still twitch, nil for whom the layer does not
-- have. (For whoever takes bodies away after a while.)
function Life.Still(ent)
 local p=person(ent) if not p or not isentity(ent) then return nil end
 local plan=p.m.plan
 if p.rest=='lifeless' then return CurTime()-p.born end
 if p.m.state~='dead' or plan and plan.stage~='still' or IsValid(p.movedBy) then return 0 end
 -- (Dragged, or rolling down a slope: something moves her.)
 local root=isentity(p.ent) and IsValid(p.ent) and p.ent:GetPhysicsObject() if IsValid(root) and not root:IsAsleep() then p.touchedAt=CurTime() return 0 end
 return max(0,CurTime()-max(plan and plan.stillAt or p.m.stateAt,p.touchedAt or 0))
end
local FEELS={pain=true,fear=true,strain=true,tired=true,effort=true,cold=true,calm=true,anger=true}
function Life.Feel(ent,by,...)
 local p=person(ent) if not p or by==nil then return false end
 local n=select('#',...)
 if n==0 then p.feel[by]=nil return true end
 local said=p.feel[by] if not said then said={} p.feel[by]=said end
 local a={...}
 for i=1,n-1,2 do if FEELS[a[i]] then said[a[i]]=clamp(tonumber(a[i+1]) or 0,0,1) end end
 return true
end
function Life.Body(ent,by,kind,held)
 local p=person(ent) if not p then return false end
 p.said=(kind~=nil or held~=nil) and {by=by,kind=K.KIND[kind or ''] and kind or nil,held=held==true} or nil
 p.nextAt=0
 return true
end
function Life.Look(ent,by,target,interest,seconds)
 local p=person(ent) if not p then return false end
 local now,m=CurTime(),p.m
 if target==nil then if m.look and m.look.said==by then K.LookAway(m,now,0) p.nextAt=0 end return true end
 local l={kind='said',interest=clamp(tonumber(interest) or .7,-1,1),said=by}
 if isvector(target) then l.pos=target l.key='said' elseif istable(target) and target.bone then l.bone=clamp(floor(target.bone),0,63) l.key='own' elseif isentity(target) and IsValid(target) then l.ent=target l.key=target else return false end
 K.LookAt(m,now,clamp(tonumber(seconds) or 2,.1,10),l)
 p.nextAt=0
 return true
end
function Life.LooksAt(ent)
 local p=person(ent) local l=p and p.m.look
 if not l or CurTime()>=l.untill then return nil end
 return l.ent or l.pos or l.bone and {bone=l.bone},l.interest
end
function Life.Say(ent,moment,s,own)
 local p=person(ent) if not p or not Life.MOMENT_AT[moment or ''] or p.rest=='lifeless' then return false end
 -- (Asked once, in show: for a quiet sound the asking counts as having spoken.)
 local now=CurTime()
 show(p,{v=moment,vs=s or .5,own=own},now)
 return p.m.last['v:'..moment]==now
end
function Life.Hands(ent,by,left,right)
 local p=person(ent) if not p then return false end
 if left~=false and not Life.HAND_AT[left or 'auto'] or right~=false and not Life.HAND_AT[right or 'auto'] then return false end
 -- (false: that hand is somebody else's, such as the active ragdoll's; the layer leaves it alone.)
 show(p,{hands={left==false and 'leave' or left or 'auto',right==false and 'leave' or right or 'auto'}},CurTime())
 return true
end
local read={}
function Life.Mind(ent)
 local p=person(ent) if not p then return nil end
 local m=p.m
 for _,k in ipairs({'pain','fear','strain','tired','effort','joy','curious','sad','anger','calm','cold','awake','state','timid','lively','tempo','warm','tough','by','distress','drowsy'}) do read[k]=m[k] end
 return read
end

-- Muscles of a plain ragdoll ----------------------------------------------------------------------------------------------
-- The joints' driver asks every tick (anatomy.lua): the wish of her muscles, or nil when nothing pulls and she may rest.
local function strong(p)
 if number('muscles')==0 or p.driven or p.still or p.kind~='ragdoll' and p.kind~='corpse' or p.rest=='lifeless' then return 0 end
 -- (The Dynamic Active Ragdoll has her, also while she lies as the game's own ragdoll: then its muscles move her, not these.)
 local active=mmdhl.active if active and active.Has and active.Has(p.ent) then return 0 end
 local m=p.m
 -- (Who has no will any more has nerves: Life.Pose lets only theirs through.)
 if m.state=='dead' then return number('reactions')~=0 and .95 or p.m.plan and p.m.plan.stage~='still' and .95 or 0 end
 if m.state=='going' then return .95 end
 if m.state=='out' or m.state=='asleep' then return .85 end
 return min(1,(m.state=='dying' and .45+.4*m.awake or (.35+.65*m.vigour)*(1-.45*m.tired))*min(1.25,number('feeling')/100))
end
-- How many ragdolls move by their own muscles now, with nothing but their own idea behind it: Life.NECKS at most. (Only whom the
-- joints have: one that somebody brings to life is asked no more. And one whose wish stands until her body sleeps as well, which
-- takes some three seconds; who is awake longer than Life.SETTLES is kept awake by something else, afloat or on a lift.)
Life.SETTLES=5
local function stirring()
 local A,n,now=mmdhl.anatomy,0,CurTime() local joints=A and A.Tracked and A.Tracked() or K.NOTHING
 for _,q in pairs(cast) do
  if q.b.on and q.m.state~='dead' and not q.heldBy and not q.hangs and joints[q.ent] then local root=rootOf(q) if not q.b.stands or now-(q.b.changedAt or 0)<Life.SETTLES and root and not root:IsAsleep() then n=n+1 end end
 end
 return n
end
local OWN_IDEA={knee=true,lay=true,settle=true,hug=true}
-- What needs no will; and how many of the dead may move by it at a time (a fight leaves three or four at once, and one looks at all).
local NERVES={releasepose=true,roll=true,nerve=true,stiff=true,fence=true,shocked=true,sinks=true,stretch=true,jerk=true,pressed=true,slack=true,cough=true,pumped=true}
Life.NERVES=4
-- Movements on purpose are led (life_body.lua, lead): how much harder the muscles pull for each degree. The quiet ones of somebody at
-- ease gently: without it a knee that should be drawn up went half a unit.
local LED={comes_up=7,gather=L.LED,heave=L.LED,press_up=7,paddle=L.LED,surface=L.LED,wipe=L.LED,cough=L.LED,cough_front=7,knee=3,lay=3,hug=3}
-- How many times the usual most a muscle may give: whoever lifts her trunk off the ground needs her whole back for it.
local OVER={press_up=2.4,cough_front=2.4,comes_up=2.4,claw=2}
-- Movements that lift her own chest off the ground. Somebody weak needs all she has for them and does them all the same: with two fifths of
-- her strength, just after drowning, all of them were played and nothing was to be seen. Never more than somebody has who is well.
Life.RISES={press_up=true,cough_front=true,comes_up=true}
local function nerving(p)
 local n,far=0,p.nearest or 1e9 for _,q in pairs(cast) do if q~=p and q.b.on and (q.m.state=='dead' or q.m.state=='going') and (q.nearest or 1e9)<=far then n=n+1 end end
 return n
end
-- After a fight many die at once: the nearest Life.BODIES of them move, the others lie there and breathe.
Life.BODIES=6
local function crowded(p)
 local n,far=0,p.nearest or 1e9
 for _,q in pairs(cast) do if q~=p and q.b.on and (q.m.state=='dying' or q.m.state=='going' or q.m.state=='dead') and (q.nearest or 1e9)<=far then n=n+1 end end
 return n>=Life.BODIES
end
Life.Crowded=crowded
function Life.Muscles(ent)
 local p=cast[ent]
 if not p or not p.b.on then return nil end
 local place=(p.over or p.place) and L.Place(p,engine.TickInterval()) or 1 if place<=0 then return nil end
 -- (A wish that stands is worked out anew eight times a second, not each tick.)
 local b,now=p.b,CurTime()
 if b.stands and now<(b.again or 0) then return b end
 b.again=now+.12
 local k=strong(p)
 if k<=0 then b.on=false for i=#b.layers,1,-1 do b.layers[i]=nil end return nil end
 b.strength=k*place
 return B.Step(b,now) and b or nil
end
local function wake(ent) for i=0,ent:GetPhysicsObjectCount()-1 do local ph=ent:GetPhysicsObjectNum(i) if IsValid(ph) and ph:IsMotionEnabled() then ph:Wake() end end end
-- Starts a pose that an act asks for, by what is so with her.
function Life.Pose(p,act,now)
 if p.kind~='ragdoll' and p.kind~='corpse' then return end
 local k=strong(p) if k<=0 then return end
 local A=mmdhl.anatomy
 local st=A and A.active and A.Tracked and A.Tracked()[p.ent] if not st then return end
 local name=act.pose
 -- (Held in place by hand in two places or more, somebody is posing her: only a blow moves her then.)
 if (p.pins or 0)>1 and name~='flinch' and name~='jerk' then return end
 local state=p.m.state
 if state~='awake' and state~='dying' and state~='under' then
  if not NERVES[name] or name~='jerk' and name~='pressed' and (not watcher(p) or (state=='dead' or state=='going') and (nerving(p)>=Life.NERVES or crowded(p))) then return end
 end
 -- (Nor does anybody who is far from everybody: a body that moves costs its physics, and she holds on for a minute.)
 if state=='dying' and (crowded(p) or not watcher(p)) then return end
 -- (What a blow does to a body is there at once, whoever else moves.)
 if (state=='dying' or state=='going' or state=='dead') and not p.b.on and name~='jerk' and name~='shocked' and name~='flinch' then L.Takes(Life.movers,p,state~='dying') end
 -- (On her front, where the ground is in the way of a bend, some movements go another way.)
 if name=='cough' or name=='raise' then local fz=B.Lies(A,st) if fz and fz<-.35 then name=name=='cough' and 'cough_front' or 'press_up' act.pose=name end end
 -- Her last moments, and what nerves do (life_last.lua).
 if name=='jerk' then act.part=Life.PartOf(bones(p),act.bone) act.s=act.k or act.s end
 local layer=L.Pose(p.b,now,act,function() return B.Angles(A,st) end,p.m,function(joint) return B.Lifts(A,st,joint) end)
 if layer~=nil then if layer then wake(p.ent) end return end
 if OWN_IDEA[name] and not p.b.on and stirring()>=Life.NECKS then return end
 local o={give=clamp(.45+.65*(act.s or .5),.3,1),mirror=act.mirror or act.left==false}
 -- (Who comes to on her front has her face to whoever is beside her, and lies on her cheek then.)
 if act.turn and name=='press_up' then
  local l,r,eye=p.ent:GetPhysicsObjectNum(5),p.ent:GetPhysicsObjectNum(9),IsValid(p.near) and p.near:EyePos()
  if eye and IsValid(l) and IsValid(r) then o.mirror=l:GetPos():DistToSqr(eye)>r:GetPos():DistToSqr(eye) end
  name='comes_up' B.Play(p.b,now,'cheek',{give=1,mirror=o.mirror,base=B.Angles(A,st),lead=true,stiff=3,over=1.3})
 end
 if name=='limp' then B.Let(p.b,now,nil,.4) return end
 if name=='pull' then
  -- She tries less and less.
  if not p.facts.lifted then return end
  o.give=.9*math.exp(-p.m.heldFor/14) o.mirror=math.random()<.5
  if o.give<.15 then return end
 end
 if name=='flinch' or name=='wound' then
  o.part=Life.PartOf(bones(p),act.bone) or 'chest'
  if name=='flinch' then o.base=B.Angles(A,st) else o.hold=1.6+2.4*p.m.pain o.give=.55+.35*p.m.pain end
  if name=='wound' and p.m.pain>.42 and not p.heldBy then B.Play(p.b,now,'curl',{give=.35+.5*p.m.pain,hold=2+4*p.m.pain}) end
 elseif LED[name] then o.base=B.Angles(A,st) o.lead=o.base~=nil o.stiff=LED[name] o.over=OVER[name] or LED[name]>3 and 1.3 or nil o.give=max(o.give,.7)
  if Life.RISES[name] and state=='awake' and k<.85 then local more=min(2.4,.85/k) o.over,o.stiff=o.over*more,o.stiff*more end
 elseif name=='brace' then if not p.falling and not p.facts.lifted then return end
 elseif name=='duck' and p.m.timid>.6 and (act.s or 0)>.6 then name='guard' end
 B.Play(p.b,now,name,o)
 wake(p.ent)
end
-- How many ragdolls move by muscle at a time without anything having happened to them (a head turned to somebody, a knee drawn
-- up): a body that moves costs its physics. The rest look with their eyes. (One that is held, threatened or sees somebody
-- hurt always may; and a wish that stands moves nobody.)
Life.NECKS=3
-- Held up by somebody's gun or hands, or hanging where a hand of hers was frozen: she draws in and reaches for what holds her,
-- less and less as she tires, and not for somebody who takes hold of her again and again to pose her.
-- It goes in tries: at once she does something about it (the free hand goes to the one that is held, the legs draw up and look
-- for the ground, a look at the hand, down, at who holds her), for a few seconds; then she hangs and breathes, her head still
-- up, and tries again after a while, each time with less.
function Life.Carry(p,now)
 local m,f=p.m,p.facts
 if p.kind~='ragdoll' or p.driven or not (p.heldBy or p.hangs and p.nearest) or not f.lifted or (p.pins or 0)>1 or m.state~='awake' or strong(p)<=0 then p.try=nil return end
 local A=mmdhl.anatomy
 if not (A and A.active and A.Tracked and A.Tracked()[p.ent]) then return end
 local body=p.heldBy and p.heldBody or p.pinned
 local side=body and (body>=5 and body<=7 and 'L' or body>=9 and body<=11 and 'R') or nil
 local t=p.try
 if not t or t.body~=body then
  -- (Taken hold of elsewhere: she begins anew, not as strongly.)
  t={n=t and 1 or 0,body=body,till=now+math.Rand(3.4,5)} p.try=t
  Life.LooksAbout(p,now,side,true)
 elseif not t.rest and now>=t.till then t.rest=now+math.Rand(4.5,8)*(1+m.tired)*(1.3-.6*m.lively)
 elseif t.rest and now>=t.rest and t.n<5 then t.n=t.n+1 t.rest=nil t.kick=nil t.till=now+math.Rand(2.2,3.6) Life.LooksAbout(p,now,side,false) end
 local fresh=m.fresh or 1
 local give=(t.rest and .34 or max(.42,1-.17*t.n))*fresh*(1-.4*m.tired)
 if give<.12 then return end
 local mirror=m.seed%2==0
 if side then if t.rest then B.Play(p.b,now,'carry',{give=give*.7,mirror=side=='R'}) else B.Play(p.b,now,'reach',{give=give,mirror=side=='R'}) end
 elseif body and body>=12 then B.Play(p.b,now,'upside',{give=give,mirror=mirror})
 else B.Play(p.b,now,'carry',{give=give,mirror=mirror}) end
 -- The legs look for the ground: one, then the other, not fast; in the first tries only.
 if not t.rest and t.n<3 and not (body and body>=12) and now>=(t.kick or 0) then
  t.left=not t.left t.kick=now+math.Rand(.75,1.25)*(1.35-.6*m.tempo)
  B.Play(p.b,now,t.left and 'search' or 'search2',{give=give*(.75+.5*m.lively),mirror=not t.left})
 end
end
-- Somebody stands on her, or a crate lies there: she wants them off. In bouts like the ones above: she gathers herself and pushes,
-- now with more of the left, now of the right, so that her trunk rolls under it; then she gets her breath. Fewer and weaker as she
-- tires; the badly hurt give up soon. (Those the Dynamic Active Ragdoll has do it in its own way.)
-- What does not move she accepts: after so many tries under a thing, sooner under another body (two on a pile would push each other
-- for ever), until something else lies there.
Life.BOUTS,Life.ACCEPTS,Life.YIELDS=5,6,2
function Life.Under(p,now)
 local m,load=p.m,Life.burdens[p.ent]
 if p.kind~='ragdoll' or p.driven or not load or load.by==nil or m.state~='awake' or now-(load.since or now)<.25 or p.heldBy or (p.pins or 0)>1 or strong(p)<=0 then p.bout=nil return end
 local A=mmdhl.anatomy
 local st=A and A.active and A.Tracked and A.Tracked()[p.ent] if not st then return end
 local t=p.bout
 if not t or t.by~=load.by then t={n=0,by=load.by,at=now+math.Rand(.05,.3),left=m.seed%2==0} p.bout=t end
 if now<t.at or t.n>=Life.BOUTS then return end
 if load.kind~='player' and (t.all or 0)>=(load.by:IsRagdoll() and Life.YIELDS or Life.ACCEPTS) then return end
 t.n=t.n+1 t.all=(t.all or 0)+1 t.left=not t.left
 local give=clamp((1.05-.14*t.n)*(.45+.55*m.vigour)*(1-.4*m.tired),.25,1)
 local _,_,fz=B.Chest(A,st)
 local push=fz and fz<-.3 and 'press_up' or 'heave'
 Life.Pose(p,{pose='gather',s=clamp((give*.8-.45)/.65,0,1),mirror=not t.left},now)
 -- (The first push is felt, no more; the second or third has him off, if there is strength for it.)
 local off=give>=.42 and (t.n>=3 or t.n==2 and math.random()<.6)
 K.Do(m,now+math.Rand(.42,.6),{pose=push,s=off and max(give,.9) or give,mirror=not t.left,ev='effort',v=t.n<=3 and 'effort' or 'strain',vs=.35+.4*give,shoves=off and max(give,.75) or min(.5,.26+.08*t.n),side=t.left and -1 or 1,tag='under'})
 m.strain=min(1,m.strain+.3*give) m.effort=min(1,m.effort+.16)
 t.at=now+1.5+math.Rand(.7,1.9)*(1+.5*m.tired)*(1.3-.6*m.lively)+(t.n==Life.BOUTS and 5 or 0)
 if t.n==Life.BOUTS then t.n=0 m.tired=min(1,m.tired+.25) end
end
-- In the water (life_drown.lua has the mind of it). A plain ragdoll that is awake gets her face out by herself: she strokes and
-- kicks, and the water pushes back, which is the one place in this layer where a force comes from outside: a lift at her chest, in
-- strokes, up to a little more than she weighs there, so that she comes to float upright with her mouth out; and slowly toward the
-- nearest shore. Weaker as she tires. Where her knees touch the ground she crawls on, until the water is a hand deep. One tick hook
-- while anybody swims.
local swimmers={}
Life.swimmers=swimmers
local ground={mask=MASK_SOLID_BRUSHONLY}
local function floorUnder(pos,far) ground.start,ground.endpos=pos,pos-Vector(0,0,far) local t=util.TraceLine(ground) return t.Hit and t.HitPos.z or nil end
-- How far it is to where the ground comes up to the water, that way; nil: a wall, or water as far as one looks.
local FAR,CLOSE={90,220,420},{45,90,150,220,420}
local function land(at,z,way,near)
 for _,d in ipairs(near and CLOSE or FAR) do
  local p=Vector(at.x+way.x*d,at.y+way.y*d,z+30)
  sight.start,sight.endpos=Vector(at.x,at.y,z+30),p
  local t=util.TraceLine(sight)
  -- (A beach that rises, or a wall.)
  if t.Hit then return t.HitNormal and t.HitNormal.z>.5 and d*(t.Fraction or 1) or nil end
  local g=floorUnder(p,60) if g and g>z-(near and 3 or 22) then return d end
 end
end
-- The way to the nearest shore, of eight; whoever is on her way keeps to it, unless another one is much shorter. nil: none near.
local function shoreFrom(at,z,near,keep)
 local best,bestD=keep,keep and land(at,z,keep,near)
 if not bestD then best=nil end
 for i=0,7 do
  local way=Vector(math.cos(i*math.pi/4),math.sin(i*math.pi/4),0)
  local d=land(at,z,way,near)
  if d and (not bestD or d<bestD*(best==keep and .6 or 1)) then best,bestD=way,d end
 end
 return best
end
local function swim()
 local dt,g,now=engine.TickInterval(),physenv.GetGravity().z,CurTime() g=g<0 and -g or 0
 for p,s in pairs(swimmers) do
  local ent=p.ent
  if not IsValid(ent) or cast[ent]~=p or now-s.seen>1 then swimmers[p]=nil
  elseif s.power>0 and s.z then
   local belly,chest,head=ent:GetPhysicsObjectNum(1),ent:GetPhysicsObjectNum(2),ent:GetPhysicsObjectNum(3)
   if IsValid(belly) and IsValid(chest) and IsValid(head) and chest:GetPos().z<s.z+9 then
    local v=chest:GetVelocity()
    -- Up until her mouth is a hand's breadth over the surface; in strokes.
    local up=D.Lift(s,s.z+s.over-head:GetPos().z,v.z,g,dt,now)*s.power*dt*s.mass
    chest:ApplyForceCenter(Vector(0,0,up*.62)) belly:ApplyForceCenter(Vector(0,0,up*.2)) head:ApplyForceCenter(Vector(0,0,up*.18))
    if s.shore then local push=D.Ashore(s,v:Dot(s.shore),s.deep,now,dt)*max(s.power,.8)*dt*s.mass chest:ApplyForceCenter(s.shore*push*.6) belly:ApplyForceCenter(s.shore*push*.4) end
   end
  end
 end
 if next(swimmers)==nil then hook.Remove('Tick','MMDHL.LifeSwim') end
end
local function tellsDrowning(p,stage,x)
 local ok,err=pcall(hook.Run,'MMDHLDrown',p.ent,stage,x or 0)
 if not ok then ErrorNoHalt('[Model Hotloader] MMDHLDrown: '..tostring(err)..'\n') end
end
function Life.Water(p,now)
 local m,f,ent=p.m,p.facts,p.ent
 if not ent:IsRagdoll() then return end
 -- Whoever else moves her is told how it goes: hold, struggle, gulp, out, back, gone; nil when it is over.
 local stage,x=D.Stage(m)
 if stage~=p.drowns then
  if stage=='out' and (p.drowns=='struggle' or p.drowns=='hold') then tellsDrowning(p,'gulp',1) end
  p.drowns=stage tellsDrowning(p,stage,x)
  if p.wetSince and not p.driven then Life.Float(ent) end
  -- (Those near her see it; and whoever could help is told how, once in a game.)
  if stage=='struggle' then Life.Care(p,.7,nil) end
 elseif stage=='struggle' and (x or 0)>.5 and not p.told then p.told=true tellsDrowning(p,stage,x) elseif (x or 0)<=.5 then p.told=nil end
 if stage=='out' and m.water.dry and IsValid(p.near) and (p.nearest or 1e9)<130 and not p.hinted then p.hinted=true out[#out+1]={ent=ent,ev='hint',s=0,only=p.near} end
 local active=mmdhl.active
 local able=p.kind=='ragdoll' and not p.driven and (p.pins or 0)<2 and number('drown')~=0 and (stage=='hold' or stage=='struggle' or stage==nil and m.state=='awake' and p.wetSince~=nil and p.surface~=nil and not f.lying)
  and not (active and active.Has and active.Has(ent)) and strong(p)>0
 local s=swimmers[p]
 if not able then if s then swimmers[p]=nil end return end
 if not s then
  s={since=now,seen=now,power=0,phase=math.Rand(0,6),mass=0,stroke=0,over=0} swimmers[p]=s
  for i=0,ent:GetPhysicsObjectCount()-1 do local ph=ent:GetPhysicsObjectNum(i) if IsValid(ph) then s.mass=s.mass+ph:GetMass() end end
  timer.Simple(0,function() if next(swimmers)~=nil then hook.Add('Tick','MMDHL.LifeSwim',swim) end end)
 end
 s.seen=now s.z=p.surface
 -- Her eyes: to the shore she is after, or to whoever stands there.
 s.eyesAt=s.eyesAt or now+1.2
 if stage==nil and now>=s.eyesAt then
  local who=IsValid(p.near) and (p.nearest or 1e9)<700 and p.near or nil
  if who and (not s.shore or math.random()<.45) then K.LookAt(m,now,K.Span(m,2.2),{ent=who,kind='player',interest=.8,key=who})
  elseif s.shore then K.LookAt(m,now,K.Span(m,2.4),{pos=ent:WorldSpaceCenter()+s.shore*220+Vector(0,0,42),kind='way',interest=.7,key='shore'}) end
  s.eyesAt=now+math.Rand(2.4,4.5)
 end
 local head,chest=ent:GetPhysicsObjectNum(3),ent:GetPhysicsObjectNum(2)
 if not (s.z and p.mouth and IsValid(head) and IsValid(chest)) then s.power=0 return end
 s.over=head:GetPos().z-p.mouth.z+3.5
 if now>=(s.look or 0) then
  s.look=now+.6
  local at=chest:GetPos() local floor=floorUnder(at+Vector(0,0,8),98)
  s.deep=floor and s.z-floor or nil s.near=s.deep~=nil and s.deep<D.KNEELS
  if now>=(s.shoreAt or 0) then s.shoreAt=now+(s.near and 2 or 5) s.shore=shoreFrom(at,s.z,s.near,s.shore) or s.near and s.shore or nil end
  -- (Where she could kneel and has got no farther for ten seconds, in a basin or at a wall, she stays: her face out, no strokes, no
  -- push at the wall, until her mouth is under again or she is somewhere else.)
  if stage~=nil or not s.near or not s.stuck or s.stuck:DistToSqr(at)>24*24 then s.stuck,s.stuckAt,s.sits=at,now,nil elseif now-s.stuckAt>10 then s.sits=true end
  if s.sits then s.shore=nil end
  -- (Then she lies there, and is a ragdoll on a shore.)
  if D.Landed(s.deep,stage) then s.power=0 swimmers[p]=nil return end
 end
 local held=p.heldBy~=nil
 local power,tires=D.Power(m,now-s.since,s.deep,stage,x)
 s.power=(held or (p.pins or 0)>0) and 0 or power
 if now>=s.stroke and not s.sits then
  s.left=not s.left
  local give=clamp((stage=='struggle' and .75+.5*(x or 0) or .9)*tires*(.6+.4*m.vigour),.3,1)
  -- (One arm pushes, the other goes forward.)
  local wild=stage=='struggle' and (x or 0)>.3
  local name=s.near and not held and s.left and 'press_up' or wild and (math.random()<.25 and 'surface' or 'claw') or 'paddle'
  -- (Led, like every movement on purpose: life_body.lua.)
  local A=mmdhl.anatomy local st=A and A.Tracked and A.Tracked()[ent] local base=st and B.Angles(A,st)
  if st then B.Play(p.b,now,name,{give=wild and max(give,.8) or give,mirror=not s.left,base=base,lead=base~=nil,stiff=LED[name] or L.LED,over=OVER[name] or 1.3}) wake(ent) end
  s.stroke=now+(name=='claw' and math.Rand(.34,.5) or s.near and math.Rand(.62,.9) or math.Rand(.46,.66))*(stage==nil and 1.35 or 1)
 end
end
-- How it goes with somebody under water: 'hold', 'struggle', 'out', 'back', 'gone' or nil; the strength of this wave (0 to 1); the way to the
-- surface or to the shore (one long); the water's height there.
function Life.Drowning(ent)
 local p=person(ent) if not p then return nil end
 local stage,x=D.Stage(p.m) if not stage then return nil end
 local s=swimmers[p]
 return stage,x,s and s.shore and (s.shore*.5+Vector(0,0,1)):GetNormalized() or Vector(0,0,1),p.surface
end
-- Where her eyes go meanwhile.
function Life.LooksAbout(p,now,side,first)
 local m=p.m
 if (m.fresh or 1)<.35 then return end
 local t=now+math.Rand(.15,.4)
 local who=IsValid(p.heldBy) and p.heldBy or p.near
 -- (Taken by a hand she looks at that hand, then down, then at whoever it is.)
 if side then if first then K.Drop(m,'lift') end K.Do(m,t,{look={bone=side=='L' and 'handL' or 'handR',kind='own',interest=.8,key='hand'},seconds=K.Span(m,1),tag='lift'}) t=t+math.Rand(1,1.6)
 elseif IsValid(who) then K.Do(m,t,{look={ent=who,kind='holder',interest=.85,key=who},seconds=K.Span(m,1.3),tag='lift'}) t=t+math.Rand(1.2,1.8) end
 -- (Down, past her feet.)
 K.Do(m,t,{look={pos=p.head and p.head+Vector(p.front.x,p.front.y,0)*26-Vector(0,0,90) or nil,kind='own',interest=.6,key='down'},seconds=K.Span(m,.9),tag='lift'}) t=t+math.Rand(.9,1.4)
 if IsValid(who) and (first or math.random()<.6) then K.Do(m,t,{look={ent=who,kind='holder',interest=.88,key=who},seconds=K.Span(m,2),tag='lift'}) end
end
-- How far her neck is bent, from her own bodies: the joints' plan is shared by all ragdolls of one model, and the angles in it are
-- those of whoever was worked out last.
local function neckOf(st)
 local A,chest,head=mmdhl.anatomy,st.bodies[2],st.bodies[3]
 if not (A.JointAngle and IsValid(chest) and IsValid(head)) then return nil end
 local a,b=chest:GetAngles(),head:GetAngles()
 return A.JointAngle(st.plan,3,{A.AngleQuat(a.p,a.y,a.r)},{A.AngleQuat(b.p,b.y,b.r)},'flex')
end
-- Her head has weight and a muscle gives like a spring: sitting or upright she lifts it until it is where she wants it, instead
-- of a hand's breadth lower. (Not while her body sleeps: then it is as it is.)
local function raised(p,st,flex)
 local is=neckOf(st)
 if not is then return flex end
 local off,root=flex-is,rootOf(p)
 if math.abs(off)>4 and root and not root:IsAsleep() then p.lifts=clamp((p.lifts or 0)+clamp(off*.3,-6,6),-30,30) end
 return clamp(flex+(p.lifts or 0),-44,44)
end
-- Whether she sits: both thighs bent as one who sits has them, and something under her. (Upright is also who was just made, falls,
-- or hangs on a rope, and there bent legs would keep themselves bent: the wish to sit holds them, and they say that she sits.)
local under={mask=MASK_SOLID}
local function supported(p,st,now)
 if now<(p.seatAt or 0) then return p.seat end
 p.seatAt=now+.5
 -- (No further down than four fifths of her thigh: some 14 units for somebody of 64.)
 local at,hip,knee=st.bodies[0]:GetPos(),st.bodies[12],st.bodies[13]
 local thigh=IsValid(hip) and IsValid(knee) and hip:GetPos():Distance(knee:GetPos()) or 0
 under.start,under.endpos,under.filter=at,at-Vector(0,0,thigh>1 and thigh*.8 or 14),p.ent
 p.seat=util.TraceLine(under).Hit==true
 return p.seat
end
local function seated(p,st,now)
 local A,pelvis=mmdhl.anatomy,st.bodies[0]
 if not (A.JointAngle and IsValid(pelvis)) then return false end
 local a=pelvis:GetAngles() local from={A.AngleQuat(a.p,a.y,a.r)}
 for i=12,15,3 do
  local thigh=st.bodies[i] if not IsValid(thigh) then return false end
  local b=thigh:GetAngles() if (A.JointAngle(st.plan,i,from,{A.AngleQuat(b.p,b.y,b.r)},'flex') or 0)<40 then return false end
 end
 return supported(p,st,now)
end
-- A ragdoll's head goes after her eyes: the neck's muscles turn it toward what she looks at. Only when it is worth waking the
-- body for.
function Life.Neck(p,now)
 if p.kind~='ragdoll' and p.kind~='corpse' or p.driven then return end
 local m,b,l=p.m,p.b,p.m.look
 local A=mmdhl.anatomy
 local st=(m.state=='awake' or m.state=='dying' and not crowded(p)) and strong(p)>0 and A and A.active and A.Tracked and A.Tracked()[p.ent]
 if st and (p.pins or 0)<2 then
  local looks=l and now<l.untill and l.interest>.45 and l.bone==nil
  local urgent=p.heldBy~=nil or looks and (l.kind=='threat' or l.kind=='hurt')
  local held=(p.heldBy or p.hangs and p.nearest) and p.facts.lifted
  local fx,fy,fz,ux,uy,uz=B.Chest(A,st)
  -- Sitting, against a wall or a friend, while somebody is about and she is not drowsy: her back stays straight.
  local sits=not held and fx and uz>.5 and p.kind=='ragdoll' and m.state=='awake' and p.nearest and p.nearest<420 and m.drowsy<.75 and seated(p,st,now)
  -- Others move now and nothing has happened to her: she stays as she is, and looks with her eyes.
  if not (urgent or held or b.on and not b.stands or stirring()<Life.NECKS) then
   if sits then B.Renew(b,now,'sit') end
   return
  end
  if sits then B.Play(b,now,'sit',{give=floor(10-8*m.drowsy+.5)/10}) end
  local give,flex,side,turn,reach=0
  if looks then
   local at=l.ent and IsValid(l.ent) and (l.ent.EyePos and l.ent:EyePos() or l.ent:WorldSpaceCenter()) or l.pos
   local d=at and at:Distance(p.head) or 0
   if at and d>8 and (urgent or d<330) then
    local dir=(at-p.head)/d
    flex,side,turn,reach=B.HeadAngles(A,st,dir.x,dir.y,dir.z)
    if flex then give=clamp(l.interest*1.05,0,1)*reach*(p.heldBy and .9 or .8) end
   end
  end
  -- Held up or sitting, and looking at nobody, she holds her head up: along the ground the way she faces, or, lying in the air,
  -- the way her head points.
  if give<=.1 and fx and (held or sits) and m.state=='awake' and p.kind=='ragdoll' then
   if fz<-.7 then fx,fy=ux,uy end
   local flat=(fx*fx+fy*fy)^.5
   if flat>.15 then
    flex,side,turn,reach=B.HeadAngles(A,st,fx/flat,fy/flat,0)
    if flex then give=(held and (.3+.4*math.exp(-m.heldFor/20))*(m.fresh or 1) or .6*(1-m.drowsy))*reach end
   end
  end
  if give>.1 then
   if (held or sits) and uz and uz>.35 then flex=raised(p,st,flex) else p.lifts=nil end
   -- (In steps, so that a wish can stand: life_body.lua.)
   B.Head(b,flex,side,turn,floor(give*10+.5)/10)
   if not p.neckOn then p.neckOn=true wake(p.ent) end
   return
  end
 end
 if b.head and b.head[4]>0 then local h=b.head h[4]=h[4]*.55 if h[4]<.03 then h[4]=0 p.neckOn,p.lifts=nil end end
end

-- What the game says ---------------------------------------------------------------------------------------------------------
local HURT={blast=DMG_BLAST+DMG_BLAST_SURFACE,shot=DMG_BULLET+DMG_BUCKSHOT+(DMG_SNIPER or 0)+DMG_AIRBOAT,shock=DMG_SHOCK+DMG_ENERGYBEAM,blow=DMG_CLUB+DMG_SLASH,fire=DMG_BURN+DMG_SLOWBURN+DMG_PLASMA,crush=DMG_CRUSH+DMG_VEHICLE,fall=DMG_FALL}
local function kindOf(bits) for _,k in ipairs({'blast','shot','shock','blow','fire','crush','fall'}) do if bit.band(bits,HURT[k])~=0 then return k end end end
-- Which part a bullet or a blow struck. First the game's own answer: one short trace along its way through the place it struck, against her alone: a
-- ragdoll's body, an NPC's hitbox. Where that says nothing (she has just been exchanged for her body, a blast, no direction): the nearest limb,
-- from joint to joint and as thick as she is there. Never the nearest joint: that called a hit in the chest an arm in eight of ten (the collarbone
-- was an arm's), one in the side of the belly a leg, and no air was pressed out of her by it.
local way={mask=MASK_SHOT,ignoreworld=true} way.filter=function(e) return e==way.only end
local TRUNK={[4]=2,[8]=2} -- (a collarbone is the chest's)
Life.LIMBS={ -- from which joint, to which (nil: on by so much, away from that one), how far of the way, how thick
 {2,3,.5,7},{0,1,1,6.8},{1,2,1,7},{3,2,-7.5,5},{5,6,1,1.6},{6,7,1,1.3},{7,6,-5,1.3},{9,10,1,1.6},{10,11,1,1.3},{11,10,-5,1.3},{12,13,1,3.4},{13,14,1,2.45},{14,14,1,2.45},{15,16,1,3.4},{16,17,1,2.45},{17,17,1,2.45},
}
-- (Measured with 3,300 shots at the surface of a body, standing, on her back and on her side: the trunk is called the trunk in 98 of 100, a head a
-- head in 93 to 98; by the nearest joint a chest was called so in 12 of 100, a belly in 26.)
local joints={}
local function limbOf(ent,t,pos)
 for i=0,17 do joints[i]=ent:GetBonePosition(t[i]) if not joints[i] then return nil end end
 local best,bestD=nil,math.huge
 for _,l in ipairs(Life.LIMBS) do
  local a,b=joints[l[1]],joints[l[2]] local d=b-a
  if l[3]<0 then local n=d:Length() d=n>.01 and d*(l[3]/n) or d*0 else d=d*l[3] end
  local n=d:LengthSqr() local far=pos-a local k=n>.0001 and clamp(far:Dot(d)/n,0,1) or 0
  far=(far-d*k):Length()-l[4] if far<bestD then best,bestD=l[1],far end
 end
 return best
end
-- (Whoever is far from everybody costs no trace.)
local function somebodyBy(pos) for _,ply in ipairs(people()) do if ply:EyePos():DistToSqr(pos)<2500*2500 then return true end end return false end
local function struckBone(p,ent,pos,dir)
 local t,at=bones(p),nil
 if dir and (ent:IsRagdoll() or ent:IsNPC()) then
  way.only,way.start,way.endpos=ent,pos-dir*16,pos+dir*16 local met=util.TraceLine(way) way.only=nil
  if met and met.Hit and met.Entity==ent then
   local bone if ent:IsRagdoll() then bone=met.PhysicsBone and ent:TranslatePhysBoneToBone(met.PhysicsBone)
   elseif met.HitBox and met.HitBox>=0 and ent.GetHitBoxBone then bone=ent:GetHitBoxBone(met.HitBox,ent.GetHitboxSet and ent:GetHitboxSet() or 0) end
   -- (A bone between two of hers, a finger, a spine's: the next one toward the hips that she has.)
   local mine=ent==p.ent and t or Life.BonesOf(ent)
   for _=1,4 do if not bone or bone<0 then break end for i=0,17 do if mine[i]==bone then at=i break end end if at then break end bone=ent.GetBoneParent and ent:GetBoneParent(bone) end
  end
 end
 -- (Her body is made in the very tick of the hit, in the pose its model is spawned in: then it is the NPC's own limbs that count.)
 local whose=p.ent if ent~=whose and ent:IsNPC() and whose.GetCreationTime and CurTime()-whose:GetCreationTime()<.03 then whose=ent end
 at=at or limbOf(whose,whose==p.ent and t or Life.BonesOf(whose),pos) if not at then return nil end
 return t[TRUNK[at] or at]
end
-- The hits of one tick are one: a shotgun's pellets, and an NPC's damage that its stand-in body passed on.
local hurting={}
local blastAt=0
local function feelHits()
 local now=CurTime()
 for p,h in pairs(hurting) do
  hurting[p]=nil
  if IsValid(p.ent) and p.rest~='lifeless' then
   local amount=0 for _,v in pairs(h.by) do amount=max(amount,v) end
   local full=h.full
   local share=full>0 and amount/full or amount/110
   local s=clamp(max(share*2.2,min(1,amount/45)*.72),.06,1)
   if h.kind=='fire' then s=min(s,.42) elseif h.kind=='shock' then s=max(s,.4) end
   -- Falling and being crushed hurt through the landing (Impact); here only what is left of it.
   if h.kind=='crush' or h.kind=='fall' then if s>.1 then Life.Happen(p.ent,'land',s,{dir=h.dir,bone=h.bone,by=h.kind=='crush' and h.from or nil}) end
   elseif h.kind~='fire' or now>=(p.burnAt or 0) and not K.Absent(p.m) then
    if h.kind=='fire' then p.burnAt=now+math.Rand(1.1,1.9) end
    Life.Happen(p.ent,'hit',s,{dir=h.dir,bone=h.bone,by=h.from,kind=h.kind,blow=h.kind=='fire' and .1 or clamp(.27+amount/60,.25,1)})
   end
   if s>.16 and p.m.state~='dead' then Life.Care(p,s,h.from) end
   -- A ragdoll of the library has no health: what she takes adds up. (A fall or a throw knocks her out, no more.)
   -- (Not the hit that struck her down itself, which is worked out here a moment after it: it would take its own share, and a shotgun all.)
  local goes=(p.m.state=='dying' or p.m.state=='going') and not p.still and p.m.plan and now-p.m.plan.at>.12
   -- (A second deadly hit ends it, any other takes its share of what is left.)
   if goes and (amount>=70 or h.kind=='blast' and amount>=40 or h.kind=='shot' and amount>=5 and Life.PartOf(bones(p),h.bone)=='head') then
    -- (One of the same burst, or of the same moment, is no second death.)
    if now-p.m.plan.at<L.BURST and number('out')>0 then L.Fells(p.m,now,number('out')) else L.End(p.m,now) end p.nextAt,p.nextStep=0,0
   elseif goes and not h.own then L.Hurry(p.m,now,amount/60) end
   if p.kind=='ragdoll' and not p.driven and not p.still and h.kind~='crush' and h.kind~='fall' then
    local mortal,part=number('mortal'),Life.PartOf(bones(p),h.bone)
    if mortal>0 and p.m.state~='dead' and p.m.state~='dying' and p.m.state~='going' then
     local aimed=h.kind=='shot' or h.kind=='blow'
     local sum=K.Harm(p.m,now,amount*(aimed and part=='head' and 3 or aimed and part and part:find('^[al][re][mg]') and .5 or 1))
     if sum>=mortal or number('headshot')~=0 and h.kind=='shot' and part=='head' and amount>=5 then Life.Kill(p) end
    end
   end
  end
 end
 flush()
end
-- How fast somebody goes along the ground.
local function pace(ent)
 local v=ent:GetVelocity() local s=Vector(v.x,v.y,0):Length()
 if ent.GetMoveVelocity then v=ent:GetMoveVelocity() if isvector(v) then s=max(s,Vector(v.x,v.y,0):Length()) end end
 return s
end
local function hurt(ent,dmg,took)
 if took==false then return end
 local amount=dmg:GetDamage() if amount<=0 then return end
 local kind=kindOf(dmg:GetDamageType()) if not kind then return end
 -- An explosion makes no sound on a server: it is heard by whatever it hurts.
 if kind=='blast' then local now=CurTime() if now>=blastAt then blastAt=now+.15 local at=dmg:GetReportedPosition() if at:IsZero() then at=ent:WorldSpaceCenter() end Life.Bang(at,.95,nil) end end
 local p=person(ent)
 if not p then
  -- Somebody who is none of ours is hurt before their eyes: a person they know.
  if ent:IsPlayer() and amount>=5 and CurTime()>=(ent.MMDHLLifeCared or 0) then
   ent.MMDHLLifeCared=CurTime()+1.5
   local who=dmg:GetAttacker()
   Life.Care({ent=ent,head=ent:EyePos()},clamp(amount/60,.25,1)*.8,IsValid(who) and who~=ent and who or nil)
  end
  return
 end
 local h=hurting[p]
 if not h then
  if next(hurting)==nil then timer.Simple(0,feelHits) end
  h={by={},full=0} hurting[p]=h
 end
 h.by[ent]=(h.by[ent] or 0)+amount
 if not (h.worst and h.worst>=amount) then
  h.worst=amount h.kind=kind
  local who=dmg:GetAttacker() h.from=IsValid(who) and who~=ent and who~=p.ent and (who:IsPlayer() or who:IsNPC()) and who or nil
  local thing=dmg.GetInflictor and dmg:GetInflictor() h.own=(kind=='crush' or kind=='fall') and not (IsValid(thing) and not thing:IsWorld() and thing~=ent) or nil
  local force=dmg:GetDamageForce()
  h.dir=not force:IsZero() and force:GetNormalized() or nil
  local pos=dmg:GetDamagePosition()
  if pos:IsZero() then pos=dmg:GetReportedPosition() end
  h.bone=not pos:IsZero() and struckBone(p,ent,pos,(kind=='shot' or kind=='blow') and somebodyBy(pos) and h.dir or nil) or nil
 end
 if ent:IsNPC() or ent:IsPlayer() then h.full=max(h.full,ent:GetMaxHealth()) end
 -- (Kept at once: a character that dies of it is asked before the hit is worked out.)
 p.lastBone,p.lastBy,p.lastKind=h.bone,h.from,h.kind if not ent:IsRagdoll() then p.ran,p.ranAt=max(pace(ent),ent:IsNPC() and ent:IsMoving() and p.facts and p.facts.speed or 0),CurTime() end
 p.lastAt,p.lastShare,p.lastHead,p.lastBlast=CurTime(),h.full>0 and h.by[ent]/h.full or h.by[ent]/110,h.kind=='shot' and h.bone~=nil and h.bone==bones(p)[3],h.kind=='blast' and h.by[ent]>.5*max(1,h.full)
end
-- Those near her who see it, or hear her.
function Life.Care(p,s,from)
 local at=p.head or p.ent:WorldSpaceCenter() local now,n=CurTime(),0
 for _,q in pairs(cast) do
  if q~=p and n<5 and q.rest~='lifeless' and q.m.state=='awake' and not q.dancing and now>=(q.caredAt or 0) then
   local head=headOf(q) local d=head:Distance(at)
   if d<650 and (s>.6 and d<350 or clear(head,at)) then
    n=n+1 q.caredAt=now+math.Rand(1.6,2.8)
    Life.Happen(q.ent,'friend',s*clamp(1.15-d/800,.3,1),{by=p.ent,from=IsValid(from) and from or nil,dir=(head-at):GetNormalized()})
   end
  end
 end
end
-- A noise at a place, for all who hear it.
function Life.Bang(pos,s,by)
 for _,p in pairs(cast) do
  local head=headOf(p) local d=head:Distance(pos)
  local reach=500+1500*s
  if d<reach and by~=p.ent then
   Life.Happen(p.ent,'bang',s*(1-d/reach)^.7,{pos=pos,by=IsValid(by) and by:IsPlayer() and by or nil,dir=(head-pos):GetNormalized()})
  end
 end
end
-- Something heavy comes down beside somebody: into the water (the engine says when it rises on an entity, whose velocity is still on it) or
-- on the floor (the sound of a hard blow: heard). She starts, then she looks there. One look at those near for each; the nearest few; and a
-- pause for each of them: a pile that comes down, or a fight, makes nobody twitch. Whoever is dying, dead, asleep, dancing, posed or moved
-- by the active ragdoll is left alone. Both signs come out of the physics' own callbacks, where nothing may be moved: what follows waits
-- until they are done. Returns whether it was one.
Life.CRASH={least=.35,most=4,pause=4.5,near=150,far=420}
local crashAt,beside=0,{}
local function crashed(at,s,thing,wet)
 local C,now=Life.CRASH,CurTime()
 local reach,n=C.near+C.far*s,0
 for ent,p in pairs(cast) do
  if ent~=thing and IsValid(ent) and p.m.state=='awake' and p.kind~='player' and p.rest~='lifeless' and not (p.driven or p.dancing or p.still) and now>=(p.crashAt or 0) then
   local d=(p.head or ent:WorldSpaceCenter()):Distance(at)
   if d<reach and (n<C.most or d<beside[n].d) then
    if n<C.most then n=n+1 beside[n]=beside[n] or {} end
    local i=n while i>1 and beside[i-1].d>d do beside[i].p,beside[i].d=beside[i-1].p,beside[i-1].d i=i-1 end
    beside[i].p,beside[i].d=p,d
   end
  end
 end
 for i=1,n do
  local p,d=beside[i].p,beside[i].d beside[i].p=nil
  local head=p.head or p.ent:WorldSpaceCenter()
  p.crashAt=now+C.pause*math.Rand(.8,1.5)
  Life.Happen(p.ent,'bang',s*(1-d/reach)^.5*(clear(head,at+Vector(0,0,30)) and 1 or .6),{pos=at,crash=true,dir=(head-at):GetNormalized()})
  -- (And drops in her face.)
  if wet and d<170 then K.Do(p.m,now+math.Rand(.28,.5),{ev='blink',s=1,tag='start'}) end
 end
 if n>0 then flush() end
end
function Life.Crash(at,mass,fast,thing,wet)
 local now=CurTime()
 if fast<140 or now<crashAt or number('feeling')==0 then return false end
 -- By its momentum: a crate from a man's height .45, a fridge from two metres .75, a tin never.
 local s=clamp((math.log10(max(1,mass*fast))-3.5)/1.3,0,1)*clamp((fast-90)/150,0,1)
 if s<Life.CRASH.least then return false end
 crashAt=now+.25
 timer.Simple(0,function() if Life.going then crashed(at,s,thing,wet) end end)
 return true
end
local function splashes(ent,old,new)
 if old~=0 or new==0 or not IsValid(ent) then return end
 local ph=ent:GetPhysicsObject()
 local body=ent:IsPlayer() or ent:IsNPC() or ent:IsRagdoll()
 local v=not body and IsValid(ph) and ph:GetVelocity() or ent:GetVelocity()
 Life.Crash(ent:WorldSpaceCenter(),body and 75 or IsValid(ph) and ph:GetMass() or 0,max(-v.z,.5*v:Length()),ent,true)
end
-- A shot: a start for whoever it passes close by, a noise for the rest.
local function shot(shooter,data)
 local tr=istable(data) and data.Trace if not tr then return end
 local now=CurTime()
 local from,to=tr.StartPos,tr.HitPos
 local way=to-from local length=way:Length() if length<1 then return end
 way=way/length
 for ent,p in pairs(cast) do
  if ent~=shooter and tr.Entity~=ent and now>=(p.shotAt or 0) and p.rest~='lifeless' then
   local head=p.head or ent:WorldSpaceCenter()
   local along=(head-from):Dot(way)
   local off=head-(from+way*clamp(along,0,length)) local d=off:Length()
   if along>0 and along<length+30 and d<52 then
    p.shotAt=now+.13
    Life.Happen(ent,'miss',clamp(1.05-d/70,.35,1),{by=IsValid(shooter) and (shooter:IsPlayer() or shooter:IsNPC()) and shooter or nil,dir=off:GetNormalized()})
   else
    local near=head:Distance(from)
    if near<620 then
     p.shotAt=now+.16
     Life.Happen(ent,'startle',(1-near/620)*.62,{pos=from,by=IsValid(shooter) and shooter:IsPlayer() and shooter or nil,dir=(head-from):GetNormalized()})
    end
   end
  end
 end
end
-- What a body meets: strength from the speed. The hardest of a tick counts, told when the physics are done.
local struck={}
Life.FALLS=80
-- Somebody who does not feel it comes down with a leg or a hand first: her trunk still falls then, and what it strikes with may be too soft to be a
-- blow of its own. When it has come to rest on the ground it has landed, by the speed it had. One for each fall.
local coming={}
local function arrives()
 local now=CurTime()
 for p,c in pairs(coming) do
  local ph=cast[p.ent]==p and IsValid(p.ent) and p.ent:GetPhysicsObjectNum(2)
  if not IsValid(ph) or not K.Absent(p.m) or p.heldBy or now>c.till or (p.trunkAt or 0)>=c.at then coming[p]=nil
  else
   local v=-ph:GetVelocity().z c.v=max(c.v,v)
   if v<.4*c.v then coming[p]=nil if heightOver(ph:GetPos())<18 then p.trunkAt=now Life.Happen(p.ent,'land',clamp(.06+(c.v-Life.FALLS)/520,.06,1),{part='chest',bone=bones(p)[2]}) flush() end end
  end
 end
 if next(coming)==nil then hook.Remove('Tick','MMDHL.LifeFalls') end
end
local function land()
 for p,hit in pairs(struck) do
  struck[p]=nil
  if IsValid(p.ent) and hit.s>=.05 then
   local bone,ph=nil,hit.phys
   if IsValid(ph) and p.ent:IsRagdoll() then for i=0,p.ent:GetPhysicsObjectCount()-1 do if p.ent:GetPhysicsObjectNum(i)==ph then bone=p.ent:TranslatePhysBoneToBone(i) break end end end
   p.falling=nil
   local part,at=Life.PartOf(bones(p),bone) if at==4 or at==8 then part='chest' end
   if K.Absent(p.m) then
    if part=='chest' or part=='belly' then p.trunkAt=CurTime()
    elseif not p.heldBy and not coming[p] then
     local ph=p.ent:IsRagdoll() and p.ent:GetPhysicsObjectNum(2) local v=IsValid(ph) and -ph:GetVelocity().z or 0
     if v>100 then if next(coming)==nil then hook.Add('Tick','MMDHL.LifeFalls',arrives) end coming[p]={v=v,at=CurTime(),till=CurTime()+.9} end
    end
   end
   -- (Whoever stands on her and comes down again after a push is a weight, no new wound.)
   local load=Life.burdens[p.ent]
   if IsValid(hit.by) and hit.by:IsPlayer() and p.m.state=='awake' and load and load.by==hit.by and CurTime()-(load.since or CurTime())>.6 then Life.Happen(p.ent,'press',.5,{by=hit.by,bone=bone})
   else Life.Happen(p.ent,'land',hit.s,{bone=bone,part=part,by=IsValid(hit.by) and not hit.by:IsWorld() and hit.by or nil}) end
   if hit.s>.45 then Life.Care(p,hit.s*.7,nil) end
  end
 end
 flush()
end
function Life.Impact(ent,phys,speed,other)
 local p=cast[ent]
 if not p or other==ent then return end
 -- (Something has come against her that may stay and lie on her: that is asked for the next two seconds; bearing.)
 if IsValid(other) and not other:IsWorld() and not other:IsPlayer() then p.leans=CurTime()+2 end
 -- (It hurts somebody from 150 units a second on, a fall of a hand's length more than knee height. Out of somebody who does not feel it air is
 -- pressed by less: from the height of a foot. What her own limb strikes when a shot jerks it is none.)
 local absent=K.Absent(p.m)
 if absent and (IsValid(p.movedBy) and (not IsValid(other) or other:IsWorld() or other==p.movedBy)
     or speed<150 and CurTime()<(p.setDown or 0)) then return end
 if speed<(absent and Life.FALLS or 150) or absent and speed<150 and CurTime()-(p.m.last.hit or -9)<.7 then return end
 local s=absent and clamp(.06+(speed-Life.FALLS)/520,0,1) or clamp((speed-150)/650,0,1)
 local hit=struck[p]
 if not hit then if next(struck)==nil then timer.Simple(0,land) end hit={s=-1} struck[p]=hit end
 if s>hit.s then hit.s,hit.phys,hit.by=s,phys,other end
end
function Life.Collided(ent,data)
 local other=data.HitEntity
 if other==ent or data.Speed<Life.FALLS then return end
 -- (Only what is stopped is a landing: the speed along the surface's normal.)
 local v=data.OurOldVelocity local n=data.HitNormal
 local into=n and math.abs(v:Dot(n)) or data.Speed
 if IsValid(other) and not other:IsWorld() and data.TheirOldVelocity then into=max(into,math.abs((v-data.TheirOldVelocity):Dot(n))) end
 if into>=Life.FALLS then Life.Impact(ent,data.PhysObject,into,other) end
end
local function grab(ply,ent)
 local p=cast[ent]
 if not p then Life.Notice({ent=ent,kind='thing',by=ply},2.5) return end
 if p.driven then return end
 p.heldBy,p.movedBy=ply,ply p.falling=nil p.touchedAt=CurTime()
 if K.Absent(p.m) then
  -- Do not deliver an earlier, queued landing as a consequence of picking the body up.
  coming[p],struck[p]=nil,nil
  return
 end
 -- (By which part: where the player looks.)
 local tr=ply:GetEyeTrace() p.heldBody=tr and tr.Entity==ent and ent:IsRagdoll() and tr.PhysicsBone or nil
 Life.Happen(ent,'lift',.45,{by=ply})
end
local function letGo(ply,ent)
 local p=cast[ent]
 if not p then
  -- Something that flies past them.
  local ph=IsValid(ent) and ent:GetPhysicsObject()
  if IsValid(ph) and ph:GetVelocity():Length()>380 then Life.Watch(ent,ply) end
  return
 end
 if p.movedBy==ply then p.movedBy=nil p.touchedAt=CurTime() p.setDown=p.touchedAt+.12 end
 if p.heldBy==nil or p.heldBy~=ply then return end
 p.heldBy,p.heldBody=nil,nil
 if K.Absent(p.m) then return end
 timer.Simple(0,function()
  if not IsValid(ent) or cast[ent]~=p then return end
  p.toolsAt=0 tools(p,CurTime())
  if p.frozen then Life.Happen(ent,'release',.25,{by=ply,quiet=true}) return end
  local mid=ent:WorldSpaceCenter() local h=heightOver(mid)-(ent:IsRagdoll() and 0 or 26)
  local root=rootOf(p) local speed=root and root:GetVelocity():Length() or 0
  if h<42 and speed<170 then Life.Happen(ent,'release',clamp(p.m.strain+.3,.3,1),{by=ply})
  else p.falling=CurTime() Life.Happen(ent,'drop',clamp((h-20)/200+speed/900,.25,1),{by=ply}) end
  flush()
 end)
end
-- A thing thrown: whoever it comes close to starts.
local flying={}
function Life.Watch(ent,by) if #flying<6 then flying[#flying+1]={ent=ent,by=by,till=CurTime()+2.5,met={}} Life.Notice({ent=ent,kind='thing',by=by},2) end end
local function fly()
 local now=CurTime()
 for i=#flying,1,-1 do
  local f=flying[i]
  local ph=IsValid(f.ent) and f.ent:GetPhysicsObject()
  if now>f.till or not IsValid(ph) then table.remove(flying,i)
  else
   local v,at=ph:GetVelocity(),f.ent:WorldSpaceCenter() local speed=v:Length()
   if speed>260 then
    for ent,p in pairs(cast) do
     if not f.met[p] and ent~=f.ent then
      local head=p.head or ent:WorldSpaceCenter()
      if head:Distance(at+v*.08)<115 then f.met[p]=true Life.Happen(ent,'miss',clamp(speed/1100,.35,1),{by=IsValid(f.by) and f.by or nil,dir=(head-at):GetNormalized()}) end
     end
    end
   end
  end
 end
end
-- What a player's own gesture is to them.
local TAUNT={}
for how,names in pairs({wave={'ACT_GMOD_GESTURE_WAVE','ACT_GMOD_GESTURE_BECON'},laugh={'ACT_GMOD_TAUNT_LAUGH'},dance={'ACT_GMOD_TAUNT_DANCE','ACT_GMOD_TAUNT_MUSCLE','ACT_GMOD_TAUNT_ROBOT'}}) do
 for _,name in ipairs(names) do if _G[name] then TAUNT[_G[name]]=how end end
end
local greeted={}
local function greets(ply,s,range,how,kind)
 local eye,aim=ply:EyePos(),ply:GetAimVector()
 local n,meant,best=0,nil,nil
 for ent,p in pairs(cast) do
  if ent~=ply then
   local head=headOf(p) local to=head-eye local d=to:Length() local off=aim:Dot(to/max(d,1))
   if d<range and (kind=='dance' or off>.5) and clear(eye,head) then
    n=n+1 greeted[n]=ent
    -- Meant is who stands nearest to the middle of the view, of two alike the nearer one.
    local score=off-d/range*.12 if not best or score>best then best,meant=score,p end
   end
  end
 end
 if meant and kind~='dance' then Life.Asks(meant) end
 for i=1,n do local ent=greeted[i] greeted[i]=nil if cast[ent] then Life.Happen(ent,kind or 'greet',s,{by=ply,how=how}) end end
end
-- Use at arm's length reaches only the person under the crosshair. A temporary faint can end early.
-- Someone still conscious after a fatal hit can acknowledge a visitor without moving either deadline.
local function checkOn(p,ply,now)
 local m=p.m
 if p.rest=='lifeless' or p.still or p.dancing or p.driven or p.heldBy or p.movedBy and IsValid(p.movedBy)
    or p.ent.MMDHLBeforeFace or not p.ent:IsRagdoll() or m.water or p.facts.under or p.facts.mouth
    or ply.KeyDown and ply:KeyDown(IN_ATTACK) or not Life.MayAsk(ply,p.ent) then return end
 local hand=L.Upper(m)
 local left=hand=='L' or not hand and nearer(p.ent,'hand',ply:EyePos())
 if m.state=='out' and m.faint and m.faint.settled and not m.faint.helper and now<m.outTill then
  m.faint.helper=ply
  m.outTill=min(m.outTill,now+1.3)
  if number('twitch')>0 then K.Do(m,now+.17,{ev='nerve',shows='hand',left=left,s=.32,tag='faint'}) end
 elseif m.state=='dying' and m.plan and m.plan.stage=='holds' and not m.plan.release and m.plan.t3-now>3.6 then
  -- A short return of eye contact and a squeeze of the free hand. No healing, and no extra time.
  local seconds=min(2.1,m.plan.t3-now-1.5)
  look(p,{ent=ply,kind='visitor',interest=.75,key=ply},seconds,now)
  m.plan.look=max(m.plan.look or 0,now+seconds)
  K.Do(m,now+.23,{ev='blink',s=.38,tag='dying'})
  K.Do(m,now+.64,{ev='nerve',shows='hand',left=left,s=.30,tag='dying'})
 else return end
 p.nextAt,p.nextStep,p.usedAt=0,0,now+3.5
end
local function used(ply,key)
 if key~=IN_USE then return end
 local tr=util.TraceLine({start=ply:EyePos(),endpos=ply:EyePos()+ply:GetAimVector()*96,filter=ply,mask=MASK_SHOT})
 local p=IsValid(tr.Entity) and cast[tr.Entity]
 -- (Somebody drowned: a hand on her chest.)
 if p and p.m.water and p.m.water.gone and CurTime()>=(p.usedAt or 0) then p.usedAt=CurTime()+.3 Life.Happen(tr.Entity,'pump',1,{by=ply}) flush() return end
 if p and (p.m.state=='dying' or p.m.state=='out') then
  if CurTime()>=(p.usedAt or 0) then checkOn(p,ply,CurTime()) end
  return
 end
 if p and CurTime()>=(p.usedAt or 0) then p.usedAt=CurTime()+1.2 Life.Asks(p) Life.Happen(tr.Entity,p.m.state=='asleep' and 'touch' or 'greet',.7,{by=ply}) flush() end
end
local loudAt=0
-- The game's own cries of a citizen, soldier or player: with a voice of her own she does not need a stranger's. What an NPC
-- says stays.
local STOCK={'^vo/npc/%a+01/pain','^vo/npc/%a+01/ow','^vo/npc/%a+01/myleg','^vo/npc/%a+01/mygut','^vo/npc/%a+01/imhurt','^vo/npc/%a+01/hitingut','^npc/[%w_]+/pain%d','^npc/[%w_]+/die%d','^vo/npc/%a+01/no0','^player/pl_pain','^player/pl_fallpain'}
-- (While somebody plays along who does not have our sounds, the game's own stay: life_sound.lua knows.)
local function heardByAll() local body=mmdhl.bodySound return not body or not body.Everybody or body.Everybody()==true end
local function stockCry(d)
 local ent=d.Entity
 local p=IsValid(ent) and person(ent)
 if not p or p.rest=='lifeless' or not p.voice or p.voice=='none' or Life.VoiceIndex(p.voice)==0 or not heardByAll() then return false end
 -- (A soldier's radio, pain and death are sentences: they have a number and no name. Where lane sound's file is, it hears them.)
 if (d.SentenceIndex or -1)>=0 then Life.Line(ent,'sentence') return true end
 local name=(d.SoundName or ''):lower():gsub('^[^%w]+','')
 for i=1,#STOCK do if name:find(STOCK[i]) then return true end end
 return false
end
Life.StockCry=stockCry
-- A line the game wants her to say. One with a voice of her own does not say it (life_sound.lua mutes the game's speech for
-- her and calls this): she answers with a small sound of hers, by what the line is about. One without says it, and the clients
-- move her lips for as long as it lasts.
local ANSWER={{'startle','uhoh','incoming','headsup','strider','watchout','getdown','takecover','ohno','gethellout','runforyourlife'},{'fear','help','no0','scream','wetrustedyou'},
 {'laugh','fantastic','finally','nice','yeah','gotone','goodgod','likethat'},{'yes','ok','lead','ready','squad','holddown','leadon','imsticking','letsgo','hi0','hello'},{'hum','question','answer','vquestion','vanswer','gordead','sentence'}}
function Life.Line(ent,name)
 local p=IsValid(ent) and person(ent)
 if not p or p.rest=='lifeless' or p.m.state~='awake' or not p.voice or p.voice=='none' or Life.VoiceIndex(p.voice)==0 then return end
 local now=CurTime()
 if now<(p.lineAt or 0) then return end p.lineAt=now+.5
 name=tostring(name or ''):lower():match('([^/]+)$') or ''
 for _,a in ipairs(ANSWER) do
  for i=2,#a do if name:find(a[i],1,true) then if math.random()<(a[1]=='hum' and .35 or .8) then Life.Asks(p) Life.Say(ent,a[1],.4,a[1]=='hum') end return end end
 end
end
local function words(d)
 local ent=d.Entity local p=IsValid(ent) and person(ent)
 if not p or p.rest=='lifeless' or p.m.state~='awake' then return end
 local name=(d.SoundName or ''):gsub('^[^%w]+','') if not name:lower():find('^vo/') then return end
 if p.voice and p.voice~='none' and Life.VoiceIndex(p.voice)>0 and heardByAll() then Life.Line(ent,name) return end
 local seconds=SoundDuration and tonumber(SoundDuration(name)) or 0
 if seconds<.15 or seconds>30 then return end
 seconds=seconds*100/clamp(d.Pitch or 100,50,200)
 local now=CurTime()
 K.Words(p.m,now,seconds)
 if #out<Life.MOST_EVENTS*2 then out[#out+1]={ent=p.ent,v='words',vs=clamp(d.Volume or 1,0,1),dice=min(4095,floor(seconds*50+.5)),seed=math.random(0,255)} end
end
Life.Words=words
local function heard(d)
 if stockCry(d) then return false end
 words(d)
 -- Loud sounds of the world: an explosion makes them start, a crash or a door makes them look.
 local now=CurTime()
 if now<loudAt or (d.SoundLevel or 0)<75 or (d.Volume or 1)<.35 then return end
 local name=d.SoundName or ''
 local ent=d.Entity
 local at=d.Pos or IsValid(ent) and ent:WorldSpaceCenter()
 if not at then return end
 if name:find('explo',1,true) then loudAt=now+.12 Life.Bang(at,.95,nil) return end
 if IsValid(ent) and (cast[ent] or ent:IsPlayer() or ent:IsWeapon()) then return end
 -- (A hard blow is as loud as its speed: full at 320 units a second. Not a bullet's, not what slides.)
 if IsValid(ent) and name:find('physics/',1,true) and name:find('impact',1,true) and not name:find('bullet',1,true) then
  local ph=ent:GetPhysicsObject()
  if IsValid(ph) and Life.Crash(at,ph:GetMass(),320*math.sqrt(clamp(d.Volume or 0,0,1)),ent) then loudAt=now+.35 end
 end
 if d.SoundLevel>=80 then loudAt=now+.35 Life.Notice({pos=at,kind='sound'},1.6) end
end
local hooks={
 MMDHLCharacterAppeared=function(ent,who) Life.Come(ent,who) end,
 MMDHLCharacterChanged=function(ent,who,was)
  settle(ent,who)
  -- One of them begins to dance: those near her turn to look.
  if who.dancing and not (was and was.dancing) and cast[ent] then
   local at=headOf(cast[ent])
   for other,q in pairs(cast) do if other~=ent and not q.dancing then local head=headOf(q) if head:Distance(at)<700 and clear(head,at) then Life.Happen(other,'dance',.8,{by=ent}) end end end
  end
 end,
 MMDHLCharacterGone=function(ent,who) if cast[ent] then leave(ent) end away[ent]=nil if not mmdhl.AnyCharacter() then Life.Rest() end end,
}
-- Who has somebody or something on her feels it (life_burden.lua).
local function burdened(ent,load)
 local p=cast[ent] if not p or not load then return end
 Life.Happen(ent,'press',clamp(load.mass/130,.3,1),{by=load.kind~='thing' and IsValid(load.by) and load.by or nil,bone=bones(p)[load.body or 0],part=B.PART[load.body or 0]})
 flush()
end
local events={
 MMDHLBurden=burdened,PostEntityTakeDamage=hurt,PostEntityFireBullets=shot,
 OnPhysgunPickup=grab,PhysgunDrop=letGo,GravGunOnPickedUp=grab,GravGunOnDropped=letGo,OnPlayerPhysicsPickup=grab,OnPlayerPhysicsDrop=function(ply,ent) letGo(ply,ent) end,
 GravGunPunt=function(ply,ent) local p=cast[ent] if p then Life.Happen(ent,'drop',.6,{by=ply}) else Life.Watch(ent,ply) end end,
 KeyPress=used,EntityEmitSound=heard,OnEntityWaterLevelChanged=splashes,
 PlayerStartTaunt=function(ply,act,seconds)
  local how=TAUNT[act]
  if how=='dance' then greets(ply,.8,700,nil,'dance') Life.Notice({ent=ply,kind='dance',by=ply},clamp(tonumber(seconds) or 6,2,20)) else greets(ply,.8,520,how) end
  flush()
 end,
 OnNPCKilled=function(npc) local p=person(npc) if p then for _,q in pairs(cast) do if q~=p and q.m.state=='awake' then local head=headOf(q) if head:Distance(npc:WorldSpaceCenter())<700 and clear(head,npc:WorldSpaceCenter()+Vector(0,0,20)) then Life.Happen(q.ent,'loss',.8,{by=p.ent}) end end end end end,
 PlayerSay=function(ply) for _,p in pairs(cast) do p.spoke=p.spoke or {} p.spoke[ply]=CurTime() end end,
}
-- Anybody here: the timer and the game's hooks run. Nobody: nothing does.
function Life.Go()
 if Life.going then return end
 Life.going=true
 timer.Create('MMDHL.Life',Life.EVERY,0,function() turn() if flying[1] then fly() flush() end end)
 -- (From a zero timer: who comes may come inside one of these very events, and a hook added to an event while the game calls
 -- it can make the game leave another one out.)
 timer.Simple(0,function() if Life.going then for event,f in pairs(events) do hook.Add(event,'MMDHL.Life',f) end end end)
end
function Life.Rest()
 if not Life.going then return end
 Life.going=nil
 timer.Remove('MMDHL.Life')
 for event in pairs(events) do hook.Remove(event,'MMDHL.Life') end
 hook.Remove('Tick','MMDHL.LifeTurn') for p in pairs(turning) do turning[p]=nil end
 hook.Remove('Tick','MMDHL.LifeSwim') for p in pairs(swimmers) do swimmers[p]=nil end
 hook.Remove('Tick','MMDHL.LifeFalls') for p in pairs(coming) do coming[p]=nil end
 for i=#things,1,-1 do things[i]=nil end for i=#flying,1,-1 do flying[i]=nil end for i=#out,1,-1 do out[i]=nil end
 for k in pairs(hurting) do hurting[k]=nil end for k in pairs(struck) do struck[k]=nil end
end
function Life.Come(ent,who) settle(ent,who) if next(cast)~=nil then Life.Go() end end
-- A setting says who is served: everybody looked at again.
function Life.Recast() if Life.active then for ent,who in pairs(mmdhl.Characters()) do settle(ent,who) end end end
Life.parts[#Life.parts+1]={
 on=function()
  for event,f in pairs(hooks) do hook.Add(event,'MMDHL.Life',f) end
  if mmdhl.AnyCharacter() then Life.Go() Life.Recast() end
 end,
 off=function()
  for event in pairs(hooks) do hook.Remove(event,'MMDHL.Life') end
  Life.Rest()
  for ent in pairs(cast) do leave(ent) if IsValid(ent) then Life.Tell(ent,false) end end
  for ent in pairs(away) do away[ent]=nil end
 end}

-- The page and the right-click menu ask: the host, an admin, or whoever may touch the character -----------------------------------
local asks=setmetatable({},{__mode='k'})
function Life.MayAsk(ply,ent)
 if not IsValid(ply) or not IsValid(ent) or not cast[ent] then return false end
 if ent==ply or ply:IsListenServerHost() or ply:IsAdmin() then return true end
 if ent:IsPlayer() or ply:EyePos():Distance(ent:WorldSpaceCenter())>1600 then return false end
 return gamemode.Call('CanProperty',ply,'mmdhl_life',ent)~=false and (not ent.CPPICanTool or ent:CPPICanTool(ply,'mmdhl_life')~=false)
end
local function asked(ply,ent,what,value)
 local p=cast[ent] if not p then return end
 local now=CurTime()
 local by=ent~=ply and ply or nil
 if what=='startle' then Life.Happen(ent,'startle',.8,{by=by,dir=by and (ent:GetPos()-ply:GetPos()):GetNormalized() or nil})
 elseif what=='greet' then Life.Asks(p) Life.Happen(ent,'greet',.8,{by=by})
 elseif what=='photo' then Life.Asks(p) Life.Happen(ent,'photo',.8,{by=by})
 elseif what=='hurt' then
  local bone=bones(p)[math.random(0,1)==0 and 5 or 9]
  Life.Happen(ent,'hit',.32,{bone=bone,dir=ply:GetAimVector()}) Life.Care(p,.4,nil)
 elseif what=='calm' then local m=p.m m.acute,m.wound,m.felt,m.sore,m.fear,m.wary,m.sad,m.anger,m.tearful,m.strain=0,0,0,0,0,0,0,0,0,0 m.vigour=1 m.peak=0 if m.state=='out' or m.state=='asleep' then Life.Happen(ent,'wake',.6) end Life.Happen(ent,'sigh',.5)
 elseif what=='sleep' then Life.SetRest(p,'asleep')
 elseif what=='wake' or what=='awake' then Life.SetRest(p,'awake')
 elseif what=='lifeless' then Life.SetRest(p,'lifeless')
 elseif what=='temper' or what=='voice' then
  value=value~='' and value or nil
  -- The host and admins choose for the model, for good; anybody else for this one character.
  if ply:IsListenServerHost() or ply:IsAdmin() then Life.Choose(p.asset,what,value)
  elseif value==nil or what=='temper' and K.TemperIndex(value) or what=='voice' and (value=='none' or Life.VoiceIndex(value)>0) then p.want[what]=value Life.Dress(p) store(p) end
 end
 flush()
end
Life.Asked=asked
net.Receive(Life.NET_ASK,function(_,ply)
 local a=asks[ply] local now=CurTime()
 if not a then a={n=8,at=now} asks[ply]=a end
 a.n=min(8,a.n+(now-a.at)*4) a.at=now
 if a.n<1 then return end a.n=a.n-1
 local what,ent,value=Life.ASKS[net.ReadUInt(4)],net.ReadEntity(),net.ReadString()
 if not Life.active or not what or #value>32 or not Life.MayAsk(ply,ent) then return end
 asked(ply,ent,what,value)
end)
