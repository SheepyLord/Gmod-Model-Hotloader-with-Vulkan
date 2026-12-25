-- Life and feelings of imported characters: what Enhanced Entity Animation and Expression Response (EEER, the same
-- author's Workshop add-on) does for the game's models, built into the Model Hotloader for its own characters alone and
-- written anew for them. A character breathes, blinks and looks at things; what happens to her becomes a feeling that
-- shows in her face, her voice, her hands and, with the dynamic joints on, in a ragdoll's body, and that fades again.
--
-- Who does what:
--  life_model.lua   the mind: arithmetic only (both realms)
--  life_body.lua    what a ragdoll's muscles want: arithmetic only (both realms; anatomy.lua's joints ask it)
--  life.lua         this file: settings, who is served, whose a character is (Life.Owns), what goes over the net
--  life_last.lua    the last moments and what is left of her afterwards: arithmetic only (both realms)
--  life_drown.lua   under water: air, waves of fighting for it, the last gulp, coming back: arithmetic only (both realms)
--  life_burden.lua  what bears on a ragdoll: somebody who stands on her, a crate (server)
--  life_server.lua  the facts: hits, noises, hands, water, people; keeps the minds and tells the clients
--  life_client.lua  gives each character's feelings, looks and events to the natives (life.hpp), which make the motion:
--                   nothing of it runs once a frame in Lua
--  life_voice.lua   whose voice says what, and the lips
--  life_eeer.lua    peace with the Workshop's EEER
--  life_ui.lua      the settings: a sub-tab of the library's Physics & Performance tab, and the Utilities page
-- While the switch (mmdhl_life) is off, or while there is no character, no hook, timer or message of it exists.
mmdhl=mmdhl or {}
mmdhl.life=mmdhl.life or {}
local Life=mmdhl.life
Life.VERSION=1
include('mmdhl/life_model.lua')
include('mmdhl/life_body.lua')
include('mmdhl/life_last.lua')
include('mmdhl/life_drown.lua')
local K=Life.model
-- The host's settings (replicated): {console variable, default, min, max, help}.
Life.SETTINGS={
 {'mmdhl_life','1',0,1,'Life and feelings: 1 lets Model Hotloader characters breathe, look, feel and speak'},
 {'mmdhl_life_npcs','1',0,1,'Life and feelings: NPCs'},
 {'mmdhl_life_ragdolls','1',0,1,'Life and feelings: ragdolls'},
 {'mmdhl_life_players','1',0,1,'Life and feelings: players who wear a Model Hotloader character'},
 {'mmdhl_life_corpses','1',0,1,'Life and feelings: what a killed character leaves'},
 {'mmdhl_life_ragdoll_state','2',0,2,'Life and feelings: a ragdoll that is spawned is 0 awake, 1 asleep, 2 lifeless'},
 {'mmdhl_life_feeling','100',0,150,'Life and feelings: how strongly pain, fear and strain show, percent'},
 {'mmdhl_life_lasting','100',25,300,'Life and feelings: how long pain and fear last, percent'},
 {'mmdhl_life_lively','100',0,150,'Life and feelings: how much a character does by herself when nothing happens, percent'},
 {'mmdhl_life_muscles','1',0,1,'Life and feelings: ragdolls use their muscles (they flinch, hold their head, guard a wound); needs the dynamic ragdoll joints'},
 {'mmdhl_life_guns','1',0,1,'Life and feelings: characters are afraid of a weapon pointed at them'},
 {'mmdhl_life_dying','45',0,180,'Life and feelings: how long a character still holds on after a deadly hit, about so many seconds (0: not at all)'},
 {'mmdhl_life_out','35',0,120,'Life and feelings: how long she then lies there without a will of her own before she is dead, about so many seconds'},
 {'mmdhl_life_twitch','100',0,150,'Life and feelings: strength and frequency of twitches while unconscious or after death, percent (0 disables them)'},
 {'mmdhl_life_reactions','100',0,200,'Life and feelings: how much the dead still answer to what strikes them, percent (0: not at all)'},
 {'mmdhl_life_run_on','1',0,1,'Life and feelings: 1 lets whoever is killed while running make some steps more'},
 {'mmdhl_life_headshot','1',0,1,'Life and feelings: 1 lets a shot in the head end it at once, with stiff arms'},
 {'mmdhl_life_mortal','100',0,300,'Life and feelings: how much damage kills a ragdoll from the library (0: nothing does)'},
 {'mmdhl_life_drown','1',0,1,'Life and feelings: 1 lets a ragdoll drown whose face stays under water'},
 {'mmdhl_life_drown_hold','15',5,60,'Life and feelings: how long somebody under water can hold her breath, about so many seconds'},
 {'mmdhl_life_drown_back','30',0,120,'Life and feelings: how long somebody drowned can still be brought back, seconds (0: she only faints)'},
 {'mmdhl_life_float','100',0,200,'Life and feelings: how well ragdolls float, percent'},
 {'mmdhl_life_weight','100',50,300,'Life and feelings: what ragdolls weigh, percent of a body of their size'},
 {'mmdhl_life_body_sounds','1',0,1,'Life and feelings: falls, sliding and steps sound by body part, clothing and ground (0: the game\'s own thud)'},
}
-- Each player's own.
Life.CLIENT_SETTINGS={
 {'mmdhl_life_show','1',0,1,'Life and feelings: 1 shows them on this computer'},
 {'mmdhl_life_breath','100',0,200,'Life and feelings: how much one sees of the breath, percent (0: none)'},
 {'mmdhl_life_gaze','1',0,1,'Life and feelings: 1 lets eyes and heads follow what a character looks at'},
 {'mmdhl_life_hands','1',0,1,'Life and feelings: 1 lets hands curl, grip and spread'},
 {'mmdhl_life_lips','1',0,1,'Life and feelings: 1 lets lips follow a voice'},
 {'mmdhl_life_voice','80',0,100,'Life and feelings: how loud characters\' voices are, percent (0: none)'},
 {'mmdhl_life_breath_sound','45',0,100,'Life and feelings: how loud breaths are, percent (0: none)'},
 {'mmdhl_life_body_volume','100',0,150,'Life and feelings: how loud falls, sliding and steps are, percent (0: none)'},
 {'mmdhl_life_resting','8',0,32,'Life and feelings: how many characters that lie still breathe at a time, the nearest first'},
}
local defaults={}
for _,d in ipairs(Life.SETTINGS) do defaults[d[1]]=d[2] CreateConVar(d[1],d[2],FCVAR_REPLICATED,d[5],d[3],d[4]) end
if CLIENT then for _,d in ipairs(Life.CLIENT_SETTINGS) do defaults[d[1]]=d[2] CreateClientConVar(d[1],d[2],false,false,d[5],d[3],d[4]) end end
Life.DEFAULTS=defaults
-- None is archived: the game would keep every value, changed or not, and a better default would never reach anybody.
-- What somebody changed is kept in a small file for each realm until it is back at its default (as damage.lua does).
Life.FILES={server='mmd_hotloader/life_server.json',client='mmd_hotloader/life_client.json'}
local function keepChanges(settings,path)
 local changed=util.JSONToTable(file.Read(path,'DATA') or '') or {}
 for _,d in ipairs(settings) do
  local name,default,value=d[1],tonumber(d[2]),tonumber(changed[d[1]])
  -- (Until 24 December 2026 these were switches: their 0 stays 0, their 1 meant what is 100 now.)
  local switch=name=='mmdhl_life_breath' or name=='mmdhl_life_reactions'
  if switch and value==1 then value=nil end
  if value and value~=default then GetConVar(name):SetString(tostring(math.Clamp(value,d[3],d[4]))) else changed[name]=nil end
  cvars.AddChangeCallback(name,function(_,_,new)
   new=tonumber(new)
   -- (A server's own settings may still say 1.)
   if switch and new==1 then timer.Simple(0,function() local c=GetConVar(name) if tonumber(c:GetString())==1 then c:SetString(d[2]) end end) return end
   if new==default then new=nil end
   if changed[name]==new then return end
   changed[name]=new
   if next(changed)==nil then file.Delete(path) else file.CreateDir('mmd_hotloader') file.Write(path,util.TableToJSON(changed)) end
  end,'MMDHL.LifeKept')
 end
 return changed
end
if SERVER then Life.kept=keepChanges(Life.SETTINGS,Life.FILES.server) end
if CLIENT then Life.keptHere=keepChanges(Life.CLIENT_SETTINGS,Life.FILES.client) end
-- A setting by its name without the prefix, as a number.
local vars={}
function Life.Number(name)
 local full=name=='' and 'mmdhl_life' or 'mmdhl_life_'..name
 local c=vars[full] if not c then c=GetConVar(full) vars[full]=c end
 return c and tonumber(c:GetString()) or tonumber(defaults[full]) or 0
end
local number=Life.Number

-- Who is served ----------------------------------------------------------------------------------------------------
-- The setting each kind of character (mmdhl.CharacterKind) goes by. A prop that wears a character is a thing: nobody.
Life.GROUP={npc='npcs',body='npcs',player='players',dancer='players',copy='players',ragdoll='ragdolls',corpse='corpses'}
function Life.Serves(kind)
 local group=Life.GROUP[kind]
 return group~=nil and Life.active==true and number(group)~=0
end
-- Whose is this entity: true while the layer has it, and then nobody else moves its face, its eyes or its body, the
-- Workshop's EEER first of all (reports in docs/decisions, ADR 0531). For any value, in both realms, at any time: a ragdoll
-- with a carrier's model counts from the moment it has the model, before the game has told anybody whose it is.
-- Asked many times a tick by others: the answer is kept for the tick.
local asked,askedAt=setmetatable({},{__mode='k'}),-1
local function decide(ent)
 if not isentity(ent) or not IsValid(ent) then return false end
 local kind=mmdhl.CharacterKind and mmdhl.CharacterKind(ent)
 if kind then return Life.Serves(kind) end
 if ent:IsRagdoll() and mmdhl.IsCarrierModel and mmdhl.IsCarrierModel(ent:GetModel()) then return number('ragdolls')~=0 or number('corpses')~=0 end
 return false
end
function Life.Owns(ent)
 if Life.active~=true or ent==nil then return false end
 local now=CurTime()
 if now~=askedAt then askedAt=now for k in pairs(asked) do asked[k]=nil end end
 local answer=asked[ent]
 if answer==nil then
  answer=decide(ent)
  -- (A "no" for one that is being made just now is not kept: its model may come a moment later.)
  if answer or not (isentity(ent) and ent.GetCreationTime and now-ent:GetCreationTime()<.05) then asked[ent]=answer end
 end
 return answer
end
function Life.ForgetOwners() askedAt=-1 end

-- The bones of a carrier for its bodies 0..17, and which part of her a bone is (life_body.lua, B.PART).
local BODY_BONE={[0]='Pelvis','Spine1','Spine4','Head1','L_Clavicle','L_UpperArm','L_Forearm','L_Hand','R_Clavicle','R_UpperArm','R_Forearm','R_Hand','L_Thigh','L_Calf','L_Foot','R_Thigh','R_Calf','R_Foot'}
function Life.BonesOf(ent) local t={} for i=0,17 do t[i]=ent:LookupBone('ValveBiped.Bip01_'..BODY_BONE[i]) or 0 end return t end
function Life.PartOf(bones,bone)
 if not bone then return nil end
 for i=0,17 do if bones[i]==bone then return Life.body.PART[i],i end end
end

-- Over the net -----------------------------------------------------------------------------------------------------
-- ('reach' and 'hold' are no events of the natives: a hand goes to that bone, native LifeReach. 'bubbles' (bone: which of
-- Life.BUBBLES), 'spit' and 'hint' are the water's, life_client.lua.)
Life.BUBBLES={'few','string','burst','last'}
-- What lasts is networked on the character (life_model.lua K.Pack): A and B her feelings and what moves her, LOOK whom she
-- looks at (AT a place), WHO her seed, temper and voice. What happens is one message for all of a tick: EVENTS.
Life.A,Life.B,Life.LOOK,Life.AT,Life.WHO='MMDHLLifeA','MMDHLLifeB','MMDHLLifeLook','MMDHLLifeAt','MMDHLLifeWho'
Life.NET,Life.NET_STATE,Life.NET_ASK='MMDHL.Life','MMDHL.LifeState','MMDHL.LifeAsk'
Life.EVENTS={'hit','startle','miss','land','lift','release','cold','air','cough','gasp','sigh','yawn','sob','laugh','swallow','nod','shake','tilt','blink','wink','faint','wake','death','effort','drop','press','nerve','stiff','gulp','reach','hold','bubbles','spit','hint'}
Life.MOMENTS={'hurt1','hurt2','hurt3','hurt4','startle','fear','effort','strain','drop','land','cold','air','cough','shiver','sigh','tired','yawn','hum','yes','laugh','oh','last',
 'in1','out1','in2','out2','in3','out3','press','gulp','rattle','words','puff1','puff2','puff3','sink1','sink2','sink3','slump1','slump2','slump3'}
Life.HANDS={'auto','grip','support','fist','spread','rest','limp','leave'}
local function places(list) local at={} for i,name in ipairs(list) do at[name]=i end return at end
Life.EVENT_AT,Life.MOMENT_AT,Life.HAND_AT=places(Life.EVENTS),places(Life.MOMENTS),places(Life.HANDS)
Life.MOST_EVENTS=24 -- in one message
-- One event: {ent=, ev=, s=, dir=, bone=, seed=, v=, vs=, dice=, hands=}. At most 15 bytes.
-- What strikes somebody who does not feel it any more: how much of it shows (by the blow and the slider; not by what her weight lets through), the
-- air it presses out of her, and the sound of that; under water bubbles. act: what K.Happen gave. Returns her stage and what was in her lungs.
-- (A shot covers what begins with it: a puff at the same moment lies twelve decibels under a pistol; begun a quarter of a second later one
-- hears it for a third of a second. So the face and the body answer at once, and the air is heard after the last hit of a volley, one breath for all of it.)
Life.PUFF={after=.25,hard=.3,most=.6}
local PUFFS={press='foot',land='drop'}
function Life.Struck(m,act,kind,part,now,wet)
 local K,stage=Life.model,Life.last.Stage(m)
 local more=stage>=3 and Life.Number('reactions')/100 or 1
 act.s=math.Clamp((act.s or .5)*more,0,1) if act.k then act.k=act.k*math.min(1.6,more) end
 act.v=nil
 local V=mmdhl.lifeVoices local puff=V and V.Puff
 if kind=='hit' then
  local q=m.puff if q and now>=q.at then q,m.puff=nil,nil end
  local trunk=part=='chest' or part=='belly' or part=='head'
  local air,left
  if q and trunk then
   -- (As if the hardest of them had struck her alone.)
   if act.s>q.s then q.s,q.part=act.s,part end
   K.Lungs(m,now) m.lungs.v=q.left air=K.Pressed(m,now,kind,q.part,q.s) left=q.left
  else air,left=K.Pressed(m,now,kind,part,act.s) end
  if air>0 then
   act.air=air
   if wet then act.bubbles='mouth' return stage,left end
   if not q then q={first=now,s=act.s,part=part,left=left} m.puff=q end
  end
  if q and puff then
   q.at=math.min(q.first+Life.PUFF.most,now+(q.s>=.8 and Life.PUFF.hard or Life.PUFF.after))
   -- (Only this volley's own: the one before may be due in this very moment.)
   if q.waits then K.Drop(m,'puff') end q.waits=true local v,vs=puff('hit',q.part=='head' and q.s*.4 or q.s,q.left) if v then K.Do(m,q.at,{v=v,vs=vs,tag='puff'}) end
  elseif q then q.at=now end
  return stage,left
 end
 -- (Nothing covers a foot or a fall.)
 local air,left=K.Pressed(m,now,kind,part,act.s)
 if air>0 then
  act.air=air
  if wet then act.bubbles='mouth' elseif puff and PUFFS[kind] then act.v,act.vs=puff(PUFFS[kind],act.s,left) end
 end
 return stage,left
end
-- Others are told of it: MMDHLLifeBlow(ent, stage, kind, part, s, dir, air, left), and of each new stage: MMDHLLifeStage(ent, stage, before).
function Life.Told(name,...)
 local ok,err=pcall(hook.Run,name,...)
 if not ok then ErrorNoHalt('[Model Hotloader] '..name..': '..tostring(err)..'\n') end
end
function Life.WriteEvent(e)
 net.WriteUInt(e.ent:EntIndex(),13)
 net.WriteUInt(Life.EVENT_AT[e.ev or ''] or 0,6)
 net.WriteUInt(math.Clamp(math.floor((e.s or 0)*31+.5),0,31),5)
 net.WriteUInt((e.seed or 0)%256,8)
 local dir=e.dir net.WriteBool(dir~=nil) if dir then net.WriteNormal(dir) end
 local bone=e.bone if bone and (bone<0 or bone>63) then bone=nil end
 net.WriteBool(bone~=nil) if bone then net.WriteUInt(bone,6) end
 local v=Life.MOMENT_AT[e.v or ''] or 0
 net.WriteUInt(v,6)
 if v>0 then net.WriteUInt(math.Clamp(math.floor((e.vs or .5)*15+.5),0,15),4) net.WriteUInt((e.dice or 0)%4096,12) end
 net.WriteBool(e.hands~=nil)
 if e.hands then net.WriteUInt((Life.HAND_AT[e.hands[1]] or 1)-1,3) net.WriteUInt((Life.HAND_AT[e.hands[2]] or 1)-1,3) end
 -- (Air that is pushed out of somebody who does not breathe by her own will.)
 net.WriteBool(e.air~=nil) if e.air then net.WriteUInt(math.Clamp(math.floor(e.air*15+.5),0,15),4) end
end
function Life.ReadEvent()
 local e={index=net.ReadUInt(13),ev=Life.EVENTS[net.ReadUInt(6)],s=net.ReadUInt(5)/31,seed=net.ReadUInt(8)}
 if net.ReadBool() then e.dir=net.ReadNormal() end
 if net.ReadBool() then e.bone=net.ReadUInt(6) end
 e.v=Life.MOMENTS[net.ReadUInt(6)]
 if e.v then e.vs=net.ReadUInt(4)/15 e.dice=net.ReadUInt(12) end
 if net.ReadBool() then e.hands={Life.HANDS[net.ReadUInt(3)+1] or 'auto',Life.HANDS[net.ReadUInt(3)+1] or 'auto'} end
 if net.ReadBool() then e.air=net.ReadUInt(4)/15 end
 return e
end
-- What the page and the right-click menu may ask of the server: a number each.
Life.ASKS={'startle','greet','hurt','calm','sleep','wake','lifeless','awake','photo','temper','voice'}
Life.ASK_AT=places(Life.ASKS)

-- A switch that others follow: on or off for everything of the layer in this realm. The parts hang themselves in here:
-- {on=function() end,off=function() end}.
Life.parts=Life.parts or {}
function Life.SetActive(on)
 on=on==true
 if on==(Life.active==true) then return end
 Life.active=on Life.ForgetOwners()
 -- (switching: in the middle of a game, with characters about, not while the files load.)
 Life.switching=Life.loaded==true
 for _,part in ipairs(Life.parts) do local f=on and part.on or not on and part.off if f then local ok,err=pcall(f) if not ok then ErrorNoHalt('[Model Hotloader life] '..tostring(err)..'\n') end end end
 Life.switching=nil
end
for i=#Life.parts,1,-1 do Life.parts[i]=nil end
if SERVER then
 util.AddNetworkString(Life.NET) util.AddNetworkString(Life.NET_STATE) util.AddNetworkString(Life.NET_ASK)
 include('mmdhl/life_burden.lua') include('mmdhl/life_server.lua') include('mmdhl/life_eeer.lua')
 -- (A replicated value runs no change callback on a client: the server tells them.)
 cvars.AddChangeCallback('mmdhl_life',function(_,_,value)
  local on=(tonumber(value) or 0)~=0
  if on==(Life.active==true) then return end
  Life.SetActive(on)
  net.Start(Life.NET_STATE) net.WriteBool(on) net.Broadcast()
 end,'MMDHL.Life')
 cvars.AddChangeCallback('mmdhl_life_float',function() if Life.Float then for ent,p in pairs(Life.cast) do if IsValid(ent) and ent:IsRagdoll() and p.wetSince then Life.Float(ent) end end end end,'MMDHL.Life')
 for _,group in ipairs({'npcs','ragdolls','players','corpses'}) do
  cvars.AddChangeCallback('mmdhl_life_'..group,function() Life.ForgetOwners() if Life.Recast then Life.switching=true Life.Recast() Life.switching=nil end end,'MMDHL.Life')
 end
 Life.active,Life.loaded=nil,nil
 Life.SetActive(number('')~=0)
 Life.loaded=true
else
 include('mmdhl/life_voice.lua') include('mmdhl/life_client.lua')
 net.Receive(Life.NET_STATE,function() Life.SetActive(net.ReadBool()) end)
 Life.active=nil
 hook.Add('InitPostEntity','MMDHL.Life',function() hook.Remove('InitPostEntity','MMDHL.Life') Life.SetActive(number('')~=0) end)
 if IsValid(LocalPlayer()) then Life.SetActive(number('')~=0) end
end
