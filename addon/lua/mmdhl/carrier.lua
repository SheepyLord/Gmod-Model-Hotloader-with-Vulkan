-- Native ragdolls retain all engine methods. These helpers expose the attached MMD state.
local native=mmdhl.native
local L=mmdhl.L
-- Whole carrier manifests (rig.json), by key and by model. One is some 350 KB of tables and 5 to 8 ms to decode, and a
-- library has hundreds, so these two hold the last RecentMost asked for (ADR 0515); an entity, a corpse or a player's
-- selection keeps its own. Always whole ones, never a brief.
mmdhl.rigs=mmdhl.rigs or {}
mmdhl.rigsByModel=mmdhl.rigsByModel or {}
local recentRigs,RecentMost={},16
local function hexKey(v) return isstring(v) and (#v==32 or #v==64) and not v:find('[^a-f0-9]') end
local function rigPath(key) return 'mmd_hotloader/rigs/'..key..'/rig.json' end
-- A rig names itself: its key, its asset and a model under its key's folder.
local function namesItself(rig)
 return hexKey(rig.key) and isstring(rig.asset) and #rig.asset==64 and not rig.asset:find('[^a-f0-9]') and isstring(rig.model) and
  rig.model:match('^models/mmd/'..rig.key:sub(1,16)..'/[^/]+%.mdl$')~=nil
end
mmdhl.RigNamesItself=namesItself
local function keepRig(rig)
 for i=1,#recentRigs do if recentRigs[i]==rig then table.remove(recentRigs,i) break end end
 table.insert(recentRigs,1,rig)
 local gone=table.remove(recentRigs,RecentMost+1)
 if gone then
  if mmdhl.rigs[gone.key]==gone then mmdhl.rigs[gone.key]=nil end
  if gone.model and mmdhl.rigsByModel[gone.model]==gone then mmdhl.rigsByModel[gone.model]=nil end
 end
 mmdhl.rigs[rig.key]=rig if namesItself(rig) then mmdhl.rigsByModel[rig.model]=rig end
 return rig
end
-- The whole manifest of a saved carrier, from memory or from disk (nil: no such file).
function mmdhl.LoadRig(key)
 local rig=mmdhl.rigs[key]
 if not rig and hexKey(key) then rig=util.JSONToTable(file.Read(rigPath(key),'DATA') or '') end
 return istable(rig) and rig.key==key and keepRig(rig) or nil
end
-- What the NPC tab, the player-model selector and a map's start need of each saved carrier, a kilobyte of it: published
-- entries (actors.lua) hold these. brief is set, so a brief is never taken for a manifest: CompleteRig gives the
-- manifest behind one, right before the character's first real use, and never one of another asset or model.
function mmdhl.BriefRig(rig)
 if not istable(rig) or rig.brief then return rig end
 return {brief=true,key=rig.key,asset=rig.asset,model=rig.model,name=rig.name,role=rig.role,version=rig.version,generator=rig.generator,scale=rig.scale,
  materialGma=rig.materialGma,animation=istable(rig.animation) and {profile=rig.animation.profile} or nil}
end
function mmdhl.CompleteRig(rig)
 if not istable(rig) or not rig.brief then return rig end
 local whole=mmdhl.LoadRig(rig.key)
 return whole and whole.asset==rig.asset and whole.model==rig.model and whole or nil
end
-- The briefs of all sessions (ADR 0515): a map's start decoded every saved carrier in both realms, seconds of it. A
-- cache and nothing else: a row counts only for a rig.json of the same size and time and with the types a brief has;
-- a missing or damaged file means that each rig.json is read, as before. Both realms of a hosted game add to it, so
-- it is read again before it is written. Nothing is mounted or spawned from it: that takes the manifest itself.
local RigIndex,RigIndexVersion='mmd_hotloader/rig_index.json',2 -- (2: a brief has its size)
local briefs,rigIndexRead,rigIndexChanged={},nil,false
local function optional(v,check) return v==nil or check(v) end
local function indexStamp() return tostring(file.Size(RigIndex,'DATA'))..':'..tostring(file.Time(RigIndex,'DATA')) end
local function readRigIndex()
 local stamp=indexStamp() if stamp==rigIndexRead then return end rigIndexRead=stamp
 local data=util.JSONToTable(file.Read(RigIndex,'DATA') or '')
 if not istable(data) or data.version~=RigIndexVersion or not istable(data.rows) then return end
 for _,row in ipairs(data.rows) do
  local b=istable(row) and row[4]
  if istable(b) and hexKey(row[1]) and isnumber(row[2]) and isnumber(row[3]) and not briefs[row[1]] then
   local rig={brief=true,key=row[1],asset=b.asset,model=b.model,name=b.name,role=b.role,version=b.version,generator=b.generator,scale=b.scale,
    materialGma=b.materialGma,animation=isstring(b.profile) and {profile=b.profile} or nil}
   if namesItself(rig) and isstring(rig.role) and isnumber(rig.version) and isnumber(rig.generator) and optional(rig.name,isstring) and
    optional(rig.scale,isnumber) and optional(rig.materialGma,isstring) and optional(b.profile,isstring) then briefs[row[1]]={size=row[2],time=row[3],rig=rig} end
  end
 end
end
-- When the server has listed them at a map's start, and when the map ends: never while the player plays.
function mmdhl.SaveRigIndex()
 if not rigIndexChanged then return end rigIndexChanged=false
 readRigIndex()
 local rows={}
 for key,kept in pairs(briefs) do
  local r=kept.rig
  if r.key==key and namesItself(r) and (kept.seen or file.Exists(rigPath(key),'DATA')) then
   rows[#rows+1]={key,kept.size,kept.time,{asset=r.asset,model=r.model,name=r.name,role=r.role,version=r.version,generator=r.generator,scale=r.scale,
    materialGma=r.materialGma,profile=r.animation and r.animation.profile}}
  end
 end
 local json=util.TableToJSON({version=RigIndexVersion,rows=rows}) local staged='mmd_hotloader/rig_index_new.json'
 file.CreateDir('mmd_hotloader') file.Write(staged,json)
 -- A write cut short (a full disk) never becomes the index.
 if file.Read(staged,'DATA')~=json then file.Delete(staged) return end
 file.Delete(RigIndex) file.Rename(staged,RigIndex) rigIndexRead=indexStamp()
end
hook.Add('ShutDown','MMDHL.RigIndex',mmdhl.SaveRigIndex)
-- The brief of a saved carrier and its rig.json's time; nil when there is no such file or it is no manifest.
function mmdhl.RigBrief(key)
 if not hexKey(key) then return nil end
 local path=rigPath(key) local size,time
 -- (file.Size opens the file, milliseconds at its first time in a session; the natives ask for its attributes.)
 if mmdhl.CacheFile then size,time=mmdhl.CacheFile('rigs/'..key..'/rig.json') time=time or 0
 else size,time=file.Size(path,'DATA'),file.Time(path,'DATA') end
 local kept=briefs[key]
 if kept and (kept.size~=size or kept.time~=time) then briefs[key]=nil kept=nil end
 if not kept then readRigIndex() kept=briefs[key] end
 if not kept or kept.size~=size or kept.time~=time then
  local rig=util.JSONToTable(file.Read(path,'DATA') or '')
  if not istable(rig) then briefs[key]=nil return nil end
  kept={size=size,time=time,rig=mmdhl.BriefRig(rig)} briefs[key]=kept rigIndexChanged=true
 end
 kept.seen=true
 return kept.rig,time
end
-- The key of the carrier whose compiled model this is (its short-name record), and that carrier's brief.
function mmdhl.RigKeyForModel(model)
 local short=isstring(model) and model:lower():match('^models/mmd/([a-f0-9]+)/[^/]+%.mdl$') if not short or #short~=16 then return end
 local entry=util.JSONToTable(file.Read('mmd_hotloader/names/rigs/'..short..'.json','DATA') or '')
 return istable(entry) and hexKey(entry.id) and entry.id or nil
end
function mmdhl.RigBriefForModel(model)
 local registered=isstring(model) and mmdhl.actorRegistrations and mmdhl.actorRegistrations[model:lower()] if registered then return registered.rig end
 local key=mmdhl.RigKeyForModel(model) local rig=key and mmdhl.RigBrief(key)
 return rig and rig.key==key and rig.model==model:lower() and rig or nil
end
-- For a spawn that is about to come: decodes the carrier now and keeps it for it; with an asset instead of a key, the
-- carriers its published NPC and player-model entries name.
function mmdhl.PrimeRig(key,asset)
 if key then return mmdhl.LoadRig(key) end
 for _,entry in pairs(mmdhl.actorRegistrations or {}) do
  if entry.rig.asset==asset then mmdhl.LoadRig(entry.rig.key) if entry.arms then mmdhl.LoadRig(entry.arms.key) end end
 end
end
local rigWriteSerial=0
-- A mounted carrier can survive deletion on Windows while rig.json does not.
-- PrepareCarrier then returns its manifest from the native fit cache instead of
-- packaging it again. Save that authoritative manifest before any SetModel or
-- client notification; a mounted MDL alone cannot restore its MMD identity.
function mmdhl.RememberRig(rig)
 if not mmdhl.IsLoadableRig(rig) or rig.brief or not namesItself(rig) then return false end
 local path=rigPath(rig.key)
 if not mmdhl.InCache('rigs/'..rig.key..'/rig.json') then
  if not mmdhl.InCache('rigs/'..rig.key..'/carrier.gma') then return false end
  local json=util.TableToJSON(rig,true) if not json then return false end
  -- A short/failed write must not leave a final sidecar that the next attempt
  -- mistakes for existing metadata. Never overwrite an existing sidecar.
  local staged
  repeat rigWriteSerial=rigWriteSerial+1 staged='mmd_hotloader/rigs/'..rig.key..'/rig-restore-'..os.time()..'-'..rigWriteSerial..'.json' until not file.Exists(staged,'DATA')
  file.Write(staged,json)
  if file.Read(staged,'DATA')~=json then return false end
  if not file.Exists(path,'DATA') then file.Rename(staged,path) end
  local saved=file.Read(path,'DATA')==json
  if file.Read(staged,'DATA')==json then file.Delete(staged) end
  if not saved then return false end
 end
 keepRig(rig)
 return true
end
-- Reusable lookup/fit state belongs to a library entry's lifetime. Live
-- entities retain their bound immutable manifest instead of using these maps.
function mmdhl.ForgetAssetRigs(id)
 for key,rig in pairs(mmdhl.rigs) do if rig.asset==id then mmdhl.rigs[key]=nil end end
 for model,rig in pairs(mmdhl.rigsByModel) do if rig.asset==id then mmdhl.rigsByModel[model]=nil end end
 for i=#recentRigs,1,-1 do if recentRigs[i].asset==id then table.remove(recentRigs,i) end end
 for key,kept in pairs(briefs) do if kept.rig.asset==id then briefs[key]=nil end end
 hook.Run('MMDHL.AssetForgotten',id)
end
-- On the client, networked strings change only while network updates are processed
-- between frames, so each is read once per frame. Rendering asks for the asset and
-- rig of every model dozens of times per frame through these helpers.
local function networkedAsset(ent)
 if SERVER then return ent:GetNW2String('MMDHLAsset','') end
 local frame=FrameNumber() if ent.MMDHLAssetFrame~=frame then ent.MMDHLAssetFrame=frame ent.MMDHLAssetValue=ent:GetNW2String('MMDHLAsset','') end
 return ent.MMDHLAssetValue
end
local function networkedRig(ent)
 if SERVER then return ent:GetNW2String('MMDHLRig','') end
 local frame=FrameNumber() if ent.MMDHLRigFrame~=frame then ent.MMDHLRigFrame=frame ent.MMDHLRigValue=ent:GetNW2String('MMDHLRig','') end
 return ent.MMDHLRigValue
end
function mmdhl.IsMMD(ent)
 if not IsValid(ent) then return false end
 local class=ent:GetClass()
 -- Hands/viewmodels already contain native studio geometry. Attaching a full
 -- PMX instance to their viewmodel-space skeleton creates a second body.
 -- A bone follower is the hidden physics of an animated model, 18 of them for a
 -- prop_dynamic that wears a character, and bears its model's name.
 if class=='gmod_hands' or class=='viewmodel' or class=='phys_bone_follower' or ent.MMDHLHands then return false end
 return ent.MMDHLLocalAsset~=nil or ent.MMDHLPreviewRig~=nil or networkedAsset(ent)~='' or class=='mmdhl_ragdoll'
end
-- Client-only entities (corpses from CreateClientsideRagdoll, editor previews)
-- have entity index -1: the server cannot resolve them, so their edits apply
-- here instead of travelling as net messages.
function mmdhl.IsClientOnly(ent) return CLIENT and IsValid(ent) and ent:EntIndex()<0 end
function mmdhl.GetAsset(ent) if ent.MMDHLLocalAsset then return ent.MMDHLLocalAsset end if ent.MMDHLPreviewRig then return ent.MMDHLPreviewRig.asset end return ent:GetClass()=='mmdhl_ragdoll' and ent:GetAsset() or networkedAsset(ent) end
function mmdhl.GetInstance(ent) return ent.MMDHLClientInstance or (ent:GetClass()=='mmdhl_ragdoll' and ent:GetInstance() or 0) end
-- Model metadata also belongs to invisible animation/pose controllers. It is
-- not permission to create a second visible character or secondary world.
function mmdhl.PresentationSuppressed(ent)
 if not IsValid(ent) then return true end
 -- Another addon's copy of a player model (player_copies.lua) is shown while that
 -- addon draws it, whatever its no-draw flag (it is drawn by hand).
 if ent.MMDHLCopyOf then return RealTime()-(ent.MMDHLDrawnAt or -math.huge)>1 end
 if ent:GetNoDraw() or ent:IsEffectActive(EF_NODRAW) or ent:GetNW2Bool('MMDHLNoDraw',false) then return true end
 return CLIENT and ent:EntIndex()>0 and (ent.MMDHLNotTransmitting==true or ent:IsDormant()) or false
end
-- Whether the client should destroy the model's world, not merely skip drawing
-- it. Client addons hide distant entities locally (distance culling), often
-- toggling the flag every frame; rebuilding the physics world and buffers each
-- time made the game crawl. A local hide therefore releases only once it has
-- lasted a few seconds; server intent and removal release at once.
-- So does a character that is only out of the player's sight, for which the server
-- stops sending it: every corner took its world apart and made it again in one frame
-- on the way back, with new hair and clothing. It keeps it for a minute, or for ten
-- seconds when AwayMost others were seen after it (instances.lua), and nothing is
-- posed or simulated meanwhile (native_render.lua).
local LocalHideRelease,AwayRelease=5,60
mmdhl.AwayAll,mmdhl.AwayMost=10,4
function mmdhl.PresentationReleased(ent)
 if not IsValid(ent) then return true end
 if ent.MMDHLCopyOf then return RealTime()-(ent.MMDHLDrawnAt or -math.huge)>=LocalHideRelease end
 if ent:GetNW2Bool('MMDHLNoDraw',false) then return true end
 if CLIENT and ent:EntIndex()>0 and (ent.MMDHLNotTransmitting==true or ent:IsDormant()) then
  ent.MMDHLHiddenSince=nil ent.MMDHLAwaySince=ent.MMDHLAwaySince or RealTime()
  return RealTime()-ent.MMDHLAwaySince>=AwayRelease
 end
 ent.MMDHLAwaySince=nil
 if ent:GetNoDraw() or ent:IsEffectActive(EF_NODRAW) then
  if not CLIENT then return true end
  ent.MMDHLHiddenSince=ent.MMDHLHiddenSince or RealTime()
  return RealTime()-ent.MMDHLHiddenSince>=LocalHideRelease
 end
 ent.MMDHLHiddenSince=nil
 return false
end
-- Who is here (ADR 0529) ------------------------------------------------------------------------------------------
-- What a character is at the moment, and three hooks that say when one comes, becomes something else and goes. They are
-- for whatever gives characters something (the joints, the holes, a life of their own): none of it has to look through
-- the map for them, and none of it has to run while there is none.
--
-- mmdhl.CharacterKind(ent), either realm: kind, of, hidden; nil for what is no character (hands and view models too).
--  'npc'      an NPC or a next bot
--  'player'   a player
--  'ragdoll'  a ragdoll of its own, also one brought to life (active.lua)
--  'body'     the ragdoll that stands in for a living NPC (active.lua); of: the NPC
--  'corpse'   the ragdoll an NPC or a player left, the server's or this game's alone; of: who died, while it is there
--  'dancer'   the model that dances in a player's place (the motion player); of: the player
--  'copy'     another add-on's copy of a player's model, on this screen alone (player_copies.lua); of: the player
--  'preview'  an editor's model, on this screen alone
--  'prop'     any other entity that wears one
-- hidden: nothing is shown of it: an NPC while a body stands in for it, a player while a model dances for them or while
--  they are dead (their corpse is shown), whatever the server draws nothing of.
-- (The networked MMDHLRole does not tell the kind: persistence.lua writes it again for every entity it binds.)
--
-- The hooks are called with (ent, who), the second with (ent, who, was):
--  MMDHLCharacterAppeared, MMDHLCharacterChanged, MMDHLCharacterGone
-- who: {ent, kind, of, hidden, asset, rig (its key), generation (counts up each time it is given a character), driven (the
--  active ragdolls' engine moves it), dancing, and on a client instance (the native one) and from (whose native instance it
--  took over: its hair, holes and all that lives in there came along)}. It is one table for as long as the character is
--  here and always holds what is so now; was is a copy from before the change. Nobody else writes to it.
-- On the server a character is here while an entity carries one; on a client while its world is here: it has appeared once
--  it can be posed, and is gone when it is out of sight for good (instances.lua; one the server hides is not sent, so it
--  counts as out of sight) or another entity took its world over. What tells its kind can come some frames after it: a change.
-- When: on the server a tick after it happened, with all of a spawn, a death or a takeover done; on a client in the frame
--  it happened in, before the picture is prepared. Whoever takes over from another appears before that one goes. An entity
--  that is removed is told of while it is still valid, on a client's full update a frame later (then who.ent is NULL).
--  A removal is told of inside whatever removed it, so a listener may be running inside any hook: hooks are to be added
--  from a zero timer (the game walks the table of the event it calls), taking one away or putting it back is safe.
-- What asks later than an appearance finds everybody in mmdhl.Characters(), {[ent]=who}.
local people,queue,queued={},{},{}
local tookFrom=setmetatable({},{__mode='k'})
-- On the server: what is being removed. It stays valid until the tick ends, and values may still be set on it (the motion
-- player does, on the model that danced).
local removed=setmetatable({},{__mode='k'})
local lookedAgain=setmetatable({},{__mode='k'})
local function there(ent) return IsValid(ent) and ent or nil end
-- Whether a player is in the middle of a life. On a client Alive() goes on saying so for some 90 ms after a death, when their
-- corpse has come already; the health is gone at once.
function mmdhl.PlayerLives(ply) return ply:Alive() and ply:Health()>0 end
function mmdhl.CharacterKind(ent)
 if not mmdhl.IsMMD(ent) then return nil end
 if ent.MMDHLPreviewRig then return 'preview',nil,false end
 if ent.MMDHLCopyOf then return 'copy',there(ent.MMDHLCopyOf),false end
 local hidden=ent:GetNW2Bool('MMDHLNoDraw',false) or ent:GetNW2Bool('MMDHLActiveTaken',false)
 if ent:IsPlayer() then return 'player',nil,hidden or not mmdhl.PlayerLives(ent) end
 if ent:IsNPC() or ent:IsNextBot() then return 'npc',nil,hidden end
 if ent:IsRagdoll() or ent:GetClass()=='mmdhl_ragdoll' then
  local active=ent:GetNW2String('MMDHLActiveKind','')
  if active=='npc' then return 'body',there(ent:GetNW2Entity('MMDHLFormerActor')),hidden end
  if active=='dummy' then return 'ragdoll',nil,hidden end
  if ent.MMDHLCorpse then return 'corpse',there(ent.MMDHLFormerActor),hidden end
  if ent:GetNW2Int('MMDHLFormerGeneration',0)>0 then
   -- A body that has given its NPC back waits, hidden, for its removal: nobody died.
   local who=people[ent] if hidden and who and who.kind=='body' then return 'body',there(who.of),true end
   return 'corpse',there(ent:GetNW2Entity('MMDHLFormerActor')),hidden
  end
  return 'ragdoll',nil,hidden
 end
 local dancer=ent:GetNWEntity('MMDVMDNPCSelfProxyOwner')
 if IsValid(dancer) then return 'dancer',dancer,hidden end
 return 'prop',nil,hidden
end
function mmdhl.Characters() return people end
function mmdhl.AnyCharacter() return next(people)~=nil end
-- What is so now of an entity, nil when it is no character that is here. (Its asset is read as it is, not as IsMMD and
-- GetAsset remember it for a frame on a client: the value can have come after them.)
local function facts(ent)
 if not IsValid(ent) or removed[ent] or CLIENT and not ent.MMDHLClientInstance then return nil end
 local kind,of,hidden=mmdhl.CharacterKind(ent) if not kind then return nil end
 local asset=ent.MMDHLLocalAsset or ent:GetNW2String('MMDHLAsset','') if asset=='' then asset=mmdhl.GetAsset(ent) end
 return {ent=ent,kind=kind,of=of,hidden=hidden,asset=asset,rig=ent.MMDHLLocalRigKey or ent:GetNW2String('MMDHLRig',''),
  generation=ent:GetNW2Int('MMDHLGeneration',0),driven=ent:GetNW2Bool('MMDHLActiveDriven',false),
  dancing=ent:GetNW2Bool('MMDVMDNPCDancing',false),instance=ent.MMDHLClientInstance}
end
local whoFields={'kind','hidden','asset','rig','generation','driven','dancing','instance'}
local function copyOf(who) local was={} for k,v in pairs(who) do was[k]=v end return was end
-- Brings who up to date with now; what it was before, or nil when nothing changed.
local function update(who,now,from)
 local was
 -- (Somebody who is not there any more stays named: a listener may still know them by it.)
 if now.of and now.of~=who.of then was=copyOf(who) who.of=now.of end
 for _,k in ipairs(whoFields) do if now[k]~=who[k] then was=was or copyOf(who) who[k]=now[k] end end
 -- (A new native instance has come from nobody.)
 if was and from then who.from=from elseif was and was.instance~=who.instance then who.from=nil end
 return was
end
-- A listener that fails costs neither the others their events nor the caller its work (hook.Run ends at the first that does).
-- From a copy of the list: one may take itself or another away.
local function tell(event,who,was)
 local listeners=hook.GetTable()[event] if not listeners then return end
 local list={} for id,fn in pairs(listeners) do list[#list+1]={id,fn} end
 for _,l in ipairs(list) do
  local id,fn=l[1],l[2]
  if listeners[id]==fn then
   local ok,err=true
   if isstring(id) then ok,err=pcall(fn,who.ent,who,was) elseif IsValid(id) then ok,err=pcall(fn,id,who.ent,who,was) end
   if not ok then ErrorNoHalt('[Model Hotloader] '..event..', '..tostring(id)..': '..tostring(err)..'\n') end
  end
 end
end
local function leave(who)
 people[who.ent]=nil
 if who.told then tell('MMDHLCharacterGone',who) end
end
-- Looks at whoever was noted since the last time. What a listener notes meanwhile waits for the next.
function mmdhl.SettleCharacters()
 if queue[1]==nil then return end
 local batch,new,changed,gone={},{},{},{}
 for i=1,#queue do local ent=queue[i] batch[i]=ent queue[i]=nil queued[ent]=nil end
 for _,ent in ipairs(batch) do
  local now,who,from=facts(ent),people[ent],tookFrom[ent] tookFrom[ent]=nil
  if not now then if who then gone[#gone+1]=who end
  elseif not who then now.from=from people[ent]=now new[#new+1]=now
  else local was=update(who,now,from) if was then changed[#changed+1]={who,was} end end
 end
 -- (Whom a listener has removed meanwhile has been told of already, or never needs to be.)
 for _,who in ipairs(new) do
  if people[who.ent]==who then who.told=true tell('MMDHLCharacterAppeared',who) end
  -- No networked value of ours tells a client that a player died: their corpse does.
  if CLIENT and who.kind=='corpse' and IsValid(who.of) and people[who.of] then mmdhl.NoteCharacter(who.of) end
 end
 -- (Nor is a change of somebody told whose coming has not been: a listener that removes a third one settles in the middle.)
 for _,c in ipairs(changed) do if c[1].told and people[c[1].ent]==c[1] then tell('MMDHLCharacterChanged',c[1],c[2]) end end
 for _,who in ipairs(gone) do if people[who.ent]==who then leave(who) end end
 -- Whom a model dances for is an old networked value: nothing says that it has come. So one that dances for nobody is looked
 -- at again, for some seconds.
 if CLIENT then for _,ent in ipairs(batch) do
  local who=people[ent]
  if who and who.kind=='prop' and who.dancing and (lookedAgain[ent] or 0)<600 then lookedAgain[ent]=(lookedAgain[ent] or 0)+1 mmdhl.NoteCharacter(ent) end
 end end
end
-- Has an entity looked at: by a zero timer on the server (a listener may add hooks, which none may do to the event it is
-- called from), by the frame on a client (instances.lua). from: whose native instance it has just been given.
function mmdhl.NoteCharacter(ent,from)
 -- (Handed on twice in a frame, a body's to its NPC and that one's to a corpse: from the one who is known to have had it.)
 if from~=nil then local first=tookFrom[from] or from tookFrom[ent]=first~=ent and first or nil end
 if queued[ent] then return end
 if SERVER and queue[1]==nil then timer.Simple(0,mmdhl.SettleCharacters) end
 queued[ent]=true queue[#queue+1]=ent
end
-- An entity is being removed. One that has just taken over from it comes first.
function mmdhl.DropCharacter(ent,fullUpdate)
 if SERVER then removed[ent]=true end
 if not (people[ent] or queued[ent]) then return end
 if fullUpdate then mmdhl.NoteCharacter(ent) return end
 mmdhl.SettleCharacters()
 local who=people[ent] if who then leave(who) end
end
local entityFrame,entityList,entityListFrame
local rescan=false
function mmdhl.InvalidateEntityList() entityFrame=nil entityListFrame=nil rescan=SERVER end
-- Entities that can carry a model, kept incrementally. Busy maps hold thousands
-- of constraints, bone followers and props, and every frame's list (every tick
-- on the server) used to scan them all. Creation adds by class; any other new
-- entity is checked once at the next list, when its model is set; removal
-- drops. A full scan every five seconds catches model changes and entities
-- created before this file ran. The value orders entities without an index.
local carrierClasses={prop_ragdoll=true,mmdhl_ragdoll=true,player=true,prop_dynamic=true,prop_dynamic_override=true,prop_physics=true,prop_physics_multiplayer=true}
local function carrierCandidate(e)
 if e.MMDHLLocalAsset or e.MMDHLPreviewRig then return true end
 local class=e:GetClass()
 return carrierClasses[class] or class:sub(1,4)=='npc_' or (mmdhl.IsCarrierModel and mmdhl.IsCarrierModel(e:GetModel())) or false
end
local candidates,pendingCandidates,candidateOrder,fullScanAt={},{},0,-math.huge
-- Both realms keep which candidates carry a model (client since ADR 0273). Checking every
-- candidate's networked asset at each frame's list (the render boundary builds it
-- afresh) cost the frame time in proportion to the map's props, ragdolls and NPCs,
-- with no character anywhere. Now the entities known to carry a model are
-- checked at every list, as before; any other candidate when something may have
-- given it one: its creation, its return into view, a networked asset arriving, the
-- addon noting it (on the client for a short while: a value can arrive frames later), and
-- in turn, one or a few a frame, so that whatever these miss is found within
-- seconds. known: carries a model or awaits its first check; fresh: checked at every list
-- until the time it holds; legacy: mmdhl_ragdoll entities (client.lua's fallback).
local known,fresh,legacy={},{},{}
local FreshSeconds=2
local function freshen(e,seconds) local untilTime=RealTime()+(seconds or FreshSeconds) if (fresh[e] or -math.huge)<untilTime then fresh[e]=untilTime end end
local function addCandidate(e)
 if candidates[e] then return end
 candidateOrder=candidateOrder+1 candidates[e]=candidateOrder
 if CLIENT then freshen(e) entityListFrame=nil else known[e]=true end
end
hook.Add('OnEntityCreated','MMDHL.CarrierCandidates',function(e)
 local class=e:GetClass()
 if carrierClasses[class] or class:sub(1,4)=='npc_' then addCandidate(e) else pendingCandidates[e]=true end
 if class=='mmdhl_ragdoll' then if CLIENT then legacy[e]=true else mmdhl.NoteCharacter(e) end end
end)
-- A client full update removes every entity and recreates it, possibly as a new
-- object without OnEntityCreated: rescan at the next list.
hook.Add('EntityRemoved','MMDHL.CarrierCandidates',function(e,fullUpdate)
 candidates[e]=nil pendingCandidates[e]=nil known[e]=nil fresh[e]=nil legacy[e]=nil if fullUpdate then fullScanAt=-math.huge end
 mmdhl.DropCharacter(e,fullUpdate)
end)
-- A model given to an existing entity arrives as this networked string. The hook runs on
-- the host too, before the value changes. Another hook may read the old value before the
-- setter returns, so keep checking the entity for half a second.
-- The networked values that tell who somebody is, and whether anything of them is shown (mmdhl.CharacterKind).
local telling={MMDHLAsset=true,MMDHLRig=true,MMDHLGeneration=true,MMDHLFormerGeneration=true,MMDHLFormerActor=true,MMDHLNoDraw=true,
 MMDHLActiveKind=true,MMDHLActiveDriven=true,MMDHLActiveTaken=true,MMDVMDNPCDancing=true}
hook.Add('EntityNetworkedVarChanged','MMDHL.CarrierCandidates',function(e,name)
 if not telling[name] or not IsValid(e) then return end
 -- (On a client nobody is here without a native instance, and what gives one notes it.)
 if SERVER or people[e] then mmdhl.NoteCharacter(e) end
 if name~='MMDHLAsset' then return end
 freshen(e,.5)
 if not candidates[e] then pendingCandidates[e]=true end
 if CLIENT then entityListFrame=nil else entityFrame=nil end
end)
if CLIENT then
 -- Back in view: whatever changed meanwhile arrives with it.
 hook.Add('NotifyShouldTransmit','MMDHL.CarrierCandidates',function(e,transmitting)
  if transmitting and candidates[e] then freshen(e) entityListFrame=nil end
 end)
end
-- Our own attachments, including corpses, need not wait for a network hook.
function mmdhl.NoteCarrier(e)
 if not IsValid(e) then return end
 addCandidate(e)
 if CLIENT then freshen(e) mmdhl.InvalidateEntityList() else known[e]=true entityFrame=nil mmdhl.NoteCharacter(e) end
end
-- Whether a legacy mmdhl_ragdoll entity exists (client): client.lua looks for
-- them every frame, now only while one does.
function mmdhl.HasLegacyRagdolls()
 if fullScanAt==-math.huge then mmdhl.Entities() end
 for e in pairs(legacy) do if IsValid(e) then return true end legacy[e]=nil end
 return false
end
local function byIndex(a,b) local x,y=a:EntIndex(),b:EntIndex() if x~=y then return x<y end return (candidates[a] or 0)<(candidates[b] or 0) end
local selected,seen,sweep,sweepAt,sweepFrame,none={},{},{},0,nil,{}
local sweepSteps=CLIENT and 600 or 32
local function check(e)
 if not IsValid(e) then candidates[e]=nil known[e]=nil fresh[e]=nil return end
 if mmdhl.IsMMD(e) then known[e]=true else known[e]=nil end
end
local function selectCarriers(frame)
 local now=RealTime()
 if frame~=entityFrame then
  entityFrame=frame
  if now-fullScanAt>=5 then
   fullScanAt=now
   for _,e in ipairs(ents.GetAll()) do
    if not candidates[e] and carrierCandidate(e) then addCandidate(e) end
    if CLIENT and candidates[e] and e:GetClass()=='mmdhl_ragdoll' then legacy[e]=true end
   end
  end
  for e in pairs(pendingCandidates) do if IsValid(e) and carrierCandidate(e) then addCandidate(e) end pendingCandidates[e]=nil end
 end
 -- A server add-on that explicitly invalidates the list still gets a full check. Otherwise,
 -- a missed notification has a safety net of one turn in 32 host ticks or 600 client frames (a turn
 -- begins with the candidates of that moment, so one that misses its place waits for the next).
 if rescan then rescan=false for e in pairs(candidates) do known[e]=true end end
 if sweepFrame~=frame then
  sweepFrame=frame
  if sweepAt>=#sweep then
   for i=#sweep,1,-1 do sweep[i]=nil end sweepAt=0
   for e in pairs(candidates) do if not known[e] then sweep[#sweep+1]=e end end
  end
  local last=math.min(#sweep,sweepAt+math.max(1,math.ceil(#sweep/sweepSteps)))
  for i=sweepAt+1,last do local e=sweep[i] sweep[i]=false if candidates[e] and not known[e] then check(e) end end
  sweepAt=last
 end
 for e,untilTime in pairs(fresh) do
  if untilTime<now or not candidates[e] then fresh[e]=nil end
  if candidates[e] and not known[e] then check(e) end
 end
 for i=#selected,1,-1 do selected[i]=nil end
 for e in pairs(known) do
  local character=candidates[e] and IsValid(e) and mmdhl.IsMMD(e) or false
  if character then selected[#selected+1]=e
  else known[e]=nil if not candidates[e] or not IsValid(e) then candidates[e]=nil fresh[e]=nil end end
  -- (What no networked value and no removal told of, the server's list still finds.)
  if SERVER and character~=(people[e]~=nil) then mmdhl.NoteCharacter(e) end
 end
 if #selected>1 then table.sort(selected,byIndex) end
end
local function clientEntities(frame)
 selectCarriers(frame)
 local list={}
 for i=1,#selected do local e=selected[i] list[i]=e seen[e]=true end
 -- Client ragdolls have no network entity index and are not guaranteed to be
 -- included in ents.GetAll(). Keep the engine-created bodies in a weak registry.
 for e in pairs(mmdhl.clientRagdolls or none) do
  if mmdhl.IsMMD(e) then if not seen[e] then list[#list+1]=e seen[e]=true end else mmdhl.clientRagdolls[e]=nil end
 end
 -- So are other addons' copies of player models (player_copies.lua).
 for e in pairs(mmdhl.playerCopies or none) do
  if IsValid(e) and mmdhl.IsMMD(e) then if not seen[e] then list[#list+1]=e seen[e]=true end else mmdhl.playerCopies[e]=nil end
 end
 for e in pairs(seen) do seen[e]=nil end
 entityList=list entityListFrame=frame
 return list
end
function mmdhl.Entities()
 if CLIENT then
  local frame=FrameNumber()
  -- The client asks for the list many times per frame; reuse it while every entry is still valid.
  if entityListFrame==frame then
   local valid=true for _,e in ipairs(entityList) do if not IsValid(e) then valid=false break end end
   if valid then return entityList end
  end
  return clientEntities(frame)
 end
 local frame=engine.TickCount()
 if frame~=entityFrame then selectCarriers(frame) end
 local list={}
 for _,e in ipairs(selected) do if mmdhl.IsMMD(e) then list[#list+1]=e end end
 return list
end
local absentRigs={}
function mmdhl.GetRig(ent)
 if not IsValid(ent) then return end
 if ent.MMDHLLocalRig then return ent.MMDHLLocalRig end
 if ent.MMDHLPreviewRig then return ent.MMDHLPreviewRig end
 local key=ent.MMDHLLocalRigKey or networkedRig(ent) if key=='' then ent.MMDHLBoundRig=nil return end
 if ent.MMDHLBoundRig and ent.MMDHLBoundRig.key==key then return ent.MMDHLBoundRig end
 -- A carrier that is not on this disk (yet) is looked for once a frame, not at every question of the frame.
 local now=RealTime() if absentRigs[key]==now and not mmdhl.rigs[key] then return nil end
 ent.MMDHLBoundRig=mmdhl.LoadRig(key) absentRigs[key]=not ent.MMDHLBoundRig and now or nil
 return ent.MMDHLBoundRig
end
function mmdhl.GetMetadata(ent) local info=mmdhl.assets and mmdhl.assets[mmdhl.GetAsset(ent)] if not info then info=mmdhl.Decode(native.AssetInfo(mmdhl.GetAsset(ent))) end return {asset=mmdhl.GetAsset(ent),rig=mmdhl.GetRig(ent),model=info} end
function mmdhl.GetMorphs(ent) local rig=mmdhl.GetRig(ent) return rig and rig.morphs or {} end
-- R10 PMX geometry helpers (kept in this trusted bundled source path).
do
-- Read only the geometry needed to classify a PMX expression. The immutable imported
-- model.bin is the source of truth; controller suffixes are never a side measurement.
local cache,order={},{}
hook.Add('MMDHL.AssetForgotten','MMDHL.MorphGeometry',function(id)
 cache[id]=nil for i=#order,1,-1 do if order[i]==id then table.remove(order,i) end end
end)
local function side(left)
 if not left then return 'unknown' end
 return left>=.8 and 'left' or left<=.2 and 'right' or 'both'
end
local function readGeometry(f)
 local size=f:Size()
 if size>256*1024*1024 then error('PMX geometry exceeds reader budget') end
 local data=f:Read(size) if not data or #data~=size then error('truncated PMX morph geometry') end
 local pos=1
 local function need(n) if n<0 or n>size-pos+1 then error('truncated PMX morph geometry') end end
 local function skip(n) need(n) pos=pos+n end
 local function byte() need(1) local v=data:byte(pos) pos=pos+1 return v end
 local function unsigned(n)
  need(n) local v=0
  for i=0,n-1 do v=v+data:byte(pos+i)*256^i end
  pos=pos+n return v
 end
 local function long() local v=unsigned(4) return v>=2147483648 and v-4294967296 or v end
 local function float()
  need(4) local a,b,c,d=data:byte(pos,pos+3) pos=pos+4
  local exponent=(d%128)*2+math.floor(c/128)
  local fraction=a+b*256+(c%128)*65536
  if exponent==255 then error('nonfinite PMX geometry') end
  local value=exponent==0 and math.ldexp(fraction,-149) or math.ldexp(fraction+8388608,exponent-150)
  return d>=128 and -value or value
 end
 local function count(limit) local n=long() if n<0 or n>limit then error('PMX geometry count exceeds limit') end return n end
 local function text() skip(count(size)) end
 local function index(n,unsigned)
  need(n)
  if n==1 then local v=byte() return not unsigned and v>=128 and v-256 or v end
  if n==2 then local v=byte()+byte()*256 return not unsigned and v>=32768 and v-65536 or v end
  if n==4 then local v=long() return unsigned and v<0 and v+4294967296 or v end
  error('invalid PMX index width')
 end
 need(4) if data:sub(1,4)~='PMX ' then error('geometry is available for PMX only') end pos=5
 local version=float() if version<2 or version>2.11 then error('unknown PMX version') end
 local globals=byte() if globals<8 then error('invalid PMX header') end
 local encoding,uv,vs,ts,ms,bs,mrs,rs=byte(),byte(),byte(),byte(),byte(),byte(),byte(),byte()
 if encoding>1 or uv>4 then error('invalid PMX globals') end
 for _,n in ipairs({vs,ts,ms,bs,mrs,rs}) do if n~=1 and n~=2 and n~=4 then error('invalid PMX index width') end end
 skip(globals-8) for _=1,4 do text() end
 local xs={}
 local vertices=count(2000000)
 for i=1,vertices do
  xs[i]=float() skip(28+uv*16)
  local deform=byte()
  if deform==0 then skip(bs)
  elseif deform==1 then skip(2*bs+4)
  elseif deform==2 or deform==4 then skip(4*bs+16)
  elseif deform==3 then skip(2*bs+40)
  else error('unknown PMX deform') end
  skip(4)
 end
 skip(count(12000000)*vs)
 for _=1,count(100000) do text() end
 for _=1,count(100000) do
  text() text() skip(66+2*ts)
  local shared=byte() if shared==0 then skip(ts) elseif shared==1 then skip(1) else error('invalid PMX toon') end
  text() skip(4)
 end
 for _=1,count(100000) do
  text() text() skip(12+bs+4) local flags=unsigned(2)
  if bit.band(flags,1)~=0 then skip(bs) else skip(12) end
  if bit.band(flags,0x300)~=0 then skip(bs+4) end
  if bit.band(flags,0x400)~=0 then skip(12) end
  if bit.band(flags,0x800)~=0 then skip(24) end
  if bit.band(flags,0x2000)~=0 then skip(4) end
  if bit.band(flags,0x20)~=0 then
   skip(bs+8)
   for _=1,count(100000) do skip(bs) if byte()~=0 then skip(24) end end
  end
 end
 local morphs={}
 for i=1,count(100000) do
  text() text() local panel,kind=byte(),byte() local n=count(2000000)
  local m={panel=panel,type=kind,total=0,leftWeight=0} morphs[i]=m
  if kind==1 then
   m.offsetStart=pos m.count=n
   for _=1,n do
    local v=index(vs,true)+1 local x,y,z=float(),float(),float()
    if not xs[v] then error('invalid PMX morph vertex') end
    local w=math.sqrt(x*x+y*y+z*z) m.total=m.total+w
    if xs[v]>0 then m.leftWeight=m.leftWeight+w end
   end
  elseif kind==0 or kind==9 then
   m.children={} for j=1,n do m.children[j]={index(mrs,false)+1,float()} end
  elseif kind==2 then skip(n*(bs+28))
  elseif kind>=3 and kind<=7 then skip(n*(vs+16))
  elseif kind==8 then skip(n*(ms+113))
  elseif kind==10 then skip(n*(rs+25))
  else error('unknown PMX morph type') end
 end
 -- Combine signed displacement vectors before measuring a group. Summing
 -- child magnitudes can call a cancelled eye "both". Re-read only referenced
 -- vertex spans instead of retaining every model offset in Lua memory.
 local function collect(i,scale,vertices,visiting,depth)
  local m=morphs[i] if not m or visiting[i] or depth>64 then error('invalid PMX morph group') end
  if scale==0 then return true end
  if scale~=scale or math.abs(scale)==math.huge then error('nonfinite PMX group weight') end
  visiting[i]=true local complete=true
  if m.type==1 then
   pos=m.offsetStart
   for _=1,m.count do
    local v=index(vs,true)+1 local x,y,z=float()*scale,float()*scale,float()*scale
    local out=vertices[v]
    if out then out[1]=out[1]+x out[2]=out[2]+y out[3]=out[3]+z else vertices[v]={x,y,z} end
   end
  elseif m.type==0 then
   for _,child in ipairs(m.children) do if not collect(child[1],scale*child[2],vertices,visiting,depth+1) then complete=false end end
  else
   -- Bone/UV/material and stepped flip effects cannot be measured from vertex
   -- offsets alone. Exact-name playback still drives them normally.
   complete=false
  end
  visiting[i]=nil return complete
 end
 for i,m in ipairs(morphs) do
  local complete=true
  if m.type==0 then
   local vertices={} complete=collect(i,1,vertices,{},0)
   for v,delta in pairs(vertices) do
    local w=math.sqrt(delta[1]^2+delta[2]^2+delta[3]^2)
    m.total=m.total+w if xs[v]>0 then m.leftWeight=m.leftWeight+w end
   end
  end
  m.left=complete and m.total>1e-12 and m.total<math.huge and m.leftWeight/m.total or nil m.side=side(m.left)
 end
 return morphs
end
mmdhl.ReadMorphGeometry=readGeometry -- also exercised against generated PMX fixtures
function mmdhl.GetMorphGeometry(ent)
 local rig=mmdhl.GetRig(ent) if not rig then return nil,'model metadata unavailable' end
 local id=rig.asset if cache[id] then return cache[id] end
 if not isstring(id) or #id~=64 or id:find('[^a-f0-9]') then return nil,'invalid model id' end
 local f=file.Open('mmd_hotloader/assets/'..id..'/model.bin','rb','DATA')
 if not f then return nil,'imported model geometry unavailable' end
 local ok,result=pcall(readGeometry,f) f:Close()
 if not ok then return nil,tostring(result) end
 if #result~=#rig.morphs then return nil,'model geometry and rig morph counts differ' end
 cache[id]=result order[#order+1]=id
 if #order>16 then cache[table.remove(order,1)]=nil end
 return result
end

end
-- End R10 PMX geometry helpers.
function mmdhl.GetMorphWeight(ent,index)
 local morph=mmdhl.GetMorphs(ent)[index+1] if not morph then return end
 return morph.native>=0 and ent:GetFlexWeight(morph.native) or (ent.MMDHLLocalMorphs and ent.MMDHLLocalMorphs[index+1]) or ent:GetNW2Float('MMDHLMorph'..index,0)
end
-- morphs: this entity's mmdhl.GetMorphs, for a caller that sets many of its weights (a dance, every tick).
function mmdhl.SetMorphWeight(ent,index,value,morphs)
 if not morphs and not mmdhl.IsMMD(ent) or not isnumber(value) or value~=value then return false end
 local morph=(morphs or mmdhl.GetMorphs(ent))[index+1] if not morph then return false end value=math.Clamp(value,-2,2)
 if mmdhl.IsClientOnly(ent) then
  if morph.native>=0 then ent:SetFlexWeight(morph.native,value) else ent.MMDHLLocalMorphs=ent.MMDHLLocalMorphs or {} ent.MMDHLLocalMorphs[index+1]=value end
  return true
 end
 if CLIENT then net.Start('mmdhl_native_morph') net.WriteEntity(ent) net.WriteUInt(index,16) net.WriteFloat(value) net.SendToServer() return true end
 if morph.native>=0 then ent:SetFlexWeight(morph.native,value) else ent:SetNW2Float('MMDHLMorph'..index,value) end
 if mmdhl.GetInstance(ent)>0 then native.SetMorph(mmdhl.GetInstance(ent),index,value*ent:GetFlexScale()) end return true
end
-- All expression weights of an instance: the array itself where the natives take one, else as text. The numbers are the same.
function mmdhl.SendMorphs(instance,weights)
 if isfunction(native.SetMorphWeights) then return native.SetMorphWeights(instance,weights) end
 return native.SetMorphs(instance,util.TableToJSON(weights))
end
function mmdhl.SetMorphWeights(ent,values)
 if not mmdhl.IsMMD(ent) or not istable(values) or #values~=#mmdhl.GetMorphs(ent) then return false end
 for i,v in ipairs(values) do if not isnumber(v) or v~=v or math.abs(v)==math.huge then return false end values[i]=math.Clamp(v,-2,2) end
 if mmdhl.IsClientOnly(ent) then
  ent.MMDHLLocalMorphs=ent.MMDHLLocalMorphs or {}
  for i,m in ipairs(mmdhl.GetMorphs(ent)) do if m.native>=0 then ent:SetFlexWeight(m.native,values[i]) else ent.MMDHLLocalMorphs[i]=values[i] end end
  return true
 end
 if CLIENT then net.Start('mmdhl_native_morphs') net.WriteEntity(ent) net.WriteUInt(#values,16) for _,v in ipairs(values) do net.WriteFloat(v) end net.SendToServer() return true end
 local weights={} for i,m in ipairs(mmdhl.GetMorphs(ent)) do local v=values[i] if m.native>=0 then ent:SetFlexWeight(m.native,v) else ent:SetNW2Float('MMDHLMorph'..m.mmd,v) end weights[i]=v*ent:GetFlexScale() end
 if mmdhl.GetInstance(ent)>0 then return mmdhl.SendMorphs(mmdhl.GetInstance(ent),weights) end return true
end
function mmdhl.GetDiagnostics(ent,detailed) if mmdhl.GetInstance(ent)>0 then return mmdhl.Decode(native.GetDiagnostics(mmdhl.GetInstance(ent),detailed~=false)) end return {asset=mmdhl.GetAsset(ent),clientSimulated=true,sourceObjects=ent:GetPhysicsObjectCount()} end
-- mmdhl.SetManualBonePose and the rest of the PMX bones' poses: bone_pose.lua (ADR 0376).

if SERVER then
 util.AddNetworkString('mmdhl_native_morph')
 util.AddNetworkString('mmdhl_native_morphs')
 util.AddNetworkString('mmdhl_collision_mesh')
 net.Receive('mmdhl_collision_mesh',function(_,p)
  local ent=net.ReadEntity()
  -- The server keeps the client's pace (R19, review L-08): mmdhl.RequestCollisionMesh asks for an
  -- entity at most every two seconds, so the same entity is answered at most every 1.5 s and a
  -- player at most four times a second; a modified client cannot have it walk and compress 18
  -- bodies' convexes on every message.
  local now=RealTime()
  if now<(p.MMDHLMeshNext or 0) or (ent==p.MMDHLMeshEntity and now<(p.MMDHLMeshEntityNext or 0)) then return end
  p.MMDHLMeshNext=now+.25 p.MMDHLMeshEntity=ent p.MMDHLMeshEntityNext=now+1.5
  if not mmdhl.CanEdit(p,ent,'bodygroups') or ent:GetPhysicsObjectCount()~=18 then return end
  local meshes={}
  for i=0,17 do local body=ent:GetPhysicsObjectNum(i) local mesh={vertices={},edges={}} local seen,edges={},{}
   for _,convex in ipairs(body:GetMeshConvexes() or {}) do for j=1,#convex,3 do local triangle={}
    for k=0,2 do local v=convex[j+k].pos local key=string.format('%.5f/%.5f/%.5f',v.x,v.y,v.z)
     if not seen[key] then mesh.vertices[#mesh.vertices+1]={v:Unpack()} seen[key]=#mesh.vertices end triangle[k+1]=seen[key]
    end
    for k=1,3 do local a,b=triangle[k],triangle[k%3+1] local key=math.min(a,b)..':'..math.max(a,b) if not edges[key] then edges[key]=true mesh.edges[#mesh.edges+1]={a,b} end end
   end end meshes[i+1]=mesh
  end
  local bytes=util.Compress(util.TableToJSON(meshes)) if #bytes>60000 then return end
  net.Start('mmdhl_collision_mesh') net.WriteEntity(ent) net.WriteString(ent:GetNW2String('MMDHLRig','')) net.WriteUInt(#bytes,16) net.WriteData(bytes,#bytes) net.Send(p)
 end)
 net.Receive('mmdhl_native_morph',function(_,p) local e=net.ReadEntity() local index,value=net.ReadUInt(16),net.ReadFloat() if mmdhl.CanEdit(p,e,'faceposer') then mmdhl.SetMorphWeight(e,index,value) end end)
 net.Receive('mmdhl_native_morphs',function(_,p) local e=net.ReadEntity() local n=net.ReadUInt(16) if not mmdhl.CanEdit(p,e,'faceposer') or n~=#mmdhl.GetMorphs(e) then return end local values={} for i=1,n do values[i]=net.ReadFloat() end mmdhl.SetMorphWeights(e,values) end)
 -- Native carrier, tools, visual and stability gates are recorded in the
 -- validation report. The previous custom entity remains an explicit fallback.
 CreateConVar('mmdhl_native_carrier','1',FCVAR_ARCHIVE,'Use the native Source ragdoll carrier backend')
 -- CreateConVar's default does not replace the prototype's archived zero.
 -- Migrate once; an explicitly selected legacy fallback after this is retained.
 local backendVersion=CreateConVar('mmdhl_backend_version','0',FCVAR_ARCHIVE,'Model Hotloader backend settings migration version')
 if backendVersion:GetInt()<1 then GetConVar('mmdhl_native_carrier'):SetInt(1) backendVersion:SetInt(1) end
 local function save(ent)
  if mmdhl.StoreNativeState then return mmdhl.StoreNativeState(ent) end
  local weights={} for i in ipairs(mmdhl.GetMorphs(ent)) do weights[i]=mmdhl.GetMorphWeight(ent,i-1) end
  local state=mmdhl.GetInstance(ent)>0 and mmdhl.Decode(native.GetState(mmdhl.GetInstance(ent))) or nil
  duplicator.StoreEntityModifier(ent,'MMDHLNative',{version=3,rig=mmdhl.GetRig(ent),asset=mmdhl.GetAsset(ent),options=ent.MMDOptions,morphs=weights,scale=ent:GetFlexScale(),manual=state and state.manual or ent.MMDHLManual,eyeTarget=ent.MMDEyeTarget,eyeDriver=ent.MMDHLEyeDriver,materials=mmdhl.CaptureMaterialState and mmdhl.CaptureMaterialState(ent)})
 end
 -- Every life of a character has a number of its own, also when the game gives a new one the entity number of one that is gone:
 -- a corpse names the life it comes from by it (instances.lua).
 local generations=0
 function mmdhl.NewGeneration() generations=generations+1 return generations end
 -- rig: the carrier a caller has prepared already for these options (a spawn). ent.MMDOptions stays without it.
 function mmdhl.AttachNative(ent,id,options,rig)
  if ent:GetNW2String('MMDHLAsset','')~=id then
   for i in pairs(ent.MMDHLManual or {}) do ent:SetNW2String('MMDHLManual'..(i-1),'') end
   ent.MMDHLManual=nil ent:SetNW2Int('MMDHLManualRevision',0)
   mmdhl.ClearAssetState(ent,mmdhl.GetRig(ent))
  end
  rig=rig or options.rigManifest
  if not rig then local err rig,err=mmdhl.DecodeRig(native.PrepareCarrier(id,util.TableToJSON(options))) if not rig then return nil,err end end
  if not mmdhl.RememberRig(rig) then return nil,L'persistence.error.carrier_outdated' end
  if rig.materialGma and not mmdhl.MountPackage(rig.materialGma) then return nil,L'carrier.error.mount_materials' end
  rig.gma=rig.gma or ('data/mmd_hotloader/rigs/'..rig.key..'/carrier.gma')
  local mounted=mmdhl.MountPackage(rig.gma) if not mounted then return nil,L'carrier.error.mount_carrier' end
  ent:SetNW2String('MMDHLAsset',id) ent:SetNW2String('MMDHLRig',rig.key) ent:SetNW2Int('MMDHLGeneration',mmdhl.NewGeneration())
  ent:SetNW2Bool('MMDHLNoDraw',ent:GetNoDraw() or ent:IsEffectActive(EF_NODRAW))
  mmdhl.NoteCarrier(ent)
  ent:SetNW2Int('MMDHLNativeBodyCount',ent:GetPhysicsObjectCount())
  ent:SetNW2Int('MMDHLCollisionFlags',mmdhl.ValidCollisionFlags(options.collisionFlags) or mmdhl.CollideDefault)
  ent:SetNW2String('MMDHLSecondaryBackend',options.secondaryBackend or 'reference')
  -- Nothing writes to a carrier's manifest: the kept options name it instead of holding a copy of its tables (350 KB).
  local manifest=options.rigManifest options.rigManifest=nil
  ent.MMDOptions=table.Copy(options) options.rigManifest=manifest ent.MMDOptions.rigManifest=manifest and rig
  ent.MMDPose={} ent.MMDManipulation={} ent.MMDMorphs={}
  ent.MMDHLBoundRig=rig
  if mmdhl.PublishRig then mmdhl.PublishRig(rig) end
  if not ent.MMDHLCopyHook then
   local previous=ent.PreEntityCopy
   ent.PreEntityCopy=function(e,...) if previous then previous(e,...) end save(e) end
   ent.MMDHLCopyHook=true
  end
  return rig
 end
 -- Has the game load a carrier before the character is made of it: its materials are looked up in every folder and archive
 -- the game has mounted, 30 ms for 80 of them. What cannot be readied is said by the spawn itself.
 function mmdhl.ReadyCarrier(rig)
  if not mmdhl.RememberRig(rig) or rig.materialGma and not mmdhl.MountPackage(rig.materialGma) or not mmdhl.MountPackage(rig.gma) then return false end
  util.PrecacheModel(rig.model) return true
 end
 -- flags.replace: the physics editor swaps it in for an existing ragdoll and moves that one's creator, undo and cleanup.
 -- rig: the carrier for these options, when the caller has prepared it.
 function mmdhl.SpawnNative(p,id,options,done,flags,rig)
  options=mmdhl.WithSpawnDefaults(p,options)
  if not rig then local err rig,err=mmdhl.DecodeRig(native.PrepareCarrier(id,util.TableToJSON(options))) if not rig then if done then done(nil,err) end return end end
  if not mmdhl.RememberRig(rig) then if done then done(nil,L'persistence.error.carrier_outdated') end return end
  if rig.materialGma and not mmdhl.MountPackage(rig.materialGma) then if done then done(nil,L'carrier.error.mount_materials') end return end
  if not mmdhl.MountPackage(rig.gma) then if done then done(nil,L'carrier.error.mount_carrier') end return end
  if options.role and options.role~='ragdoll' then return mmdhl.SpawnActorNative(p,id,options,rig,done) end
  -- NULL near the networked-edict limit.
  local ent=ents.Create('prop_ragdoll') if not IsValid(ent) then if done then done(nil,L'server.error.native_ragdoll_failed') end return end
  ent:SetModel(rig.model) ent:SetPos(Vector(unpack(options.position or {0,0,0}))) ent:SetAngles(Angle(unpack(options.angles or {0,0,0}))) ent:Spawn()
  if ent:GetPhysicsObjectCount()~=18 then ent:Remove() if done then done(nil,L'carrier.error.physics_objects') end return end
  local attached,e=mmdhl.AttachNative(ent,id,options,rig) if not attached then ent:Remove() if done then done(nil,e) end return end
  for i=0,17 do local body=ent:GetPhysicsObjectNum(i) body:EnableMotion(not options.frozen) if not options.frozen then body:Wake() end end
  -- Before the first duplicator snapshot, so dupes keep the chosen parts.
  if options.bodygroups then mmdhl.ApplyBodygroupState(ent,options.bodygroups) end
  if IsValid(p) and not (flags and flags.replace) then
   -- Sandbox counts the ragdoll toward the player's limit (and prop protection
   -- takes ownership) in this completion hook, as for its own spawns.
   ent:SetCreator(p) gamemode.Call('PlayerSpawnedRagdoll',p,ent:GetModel(),ent)
   undo.Create('mmdhl.undo.ragdoll') undo.AddEntity(ent) undo.SetPlayer(p) undo.Finish() p:AddCleanup('mmdhl',ent)
  end
  save(ent) if done then done(ent) end return ent
 end
 local function failure(ent,err)
  if ent.MMDStopped then return end ent.MMDStopped=err ErrorNoHalt('[Model Hotloader native] '..tostring(err)..'\n')
  file.CreateDir('mmd_hotloader/failures') file.Write('mmd_hotloader/failures/'..os.time()..'-'..ent:EntIndex()..'.json',util.TableToJSON({error=err,asset=mmdhl.GetAsset(ent),rig=mmdhl.GetRig(ent),diagnostics=mmdhl.GetDiagnostics(ent),engine=VERSIONSTR,map=game.GetMap()},true))
 end
 -- Only a ragdoll with a server-side world (MMDHLInstance) has morphs to send here, and
 -- nothing in the add-on gives one that any more: the presentation's world is the
 -- client's. The search through every entity of the map each tick waits for the
 -- first such value (ADR 0273): setting it runs the change hook on the server too,
 -- and one search every five seconds finds one set any other way.
 local poseOwners,poseCheckAt=false,0
 hook.Add('EntityNetworkedVarChanged','MMDHL.NativePose',function(_,name,_,value) if name=='MMDHLInstance' and value and value~=0 then poseOwners=true end end)
 hook.Add('Tick','MMDHL.NativePose',function()
  if not poseOwners then
   if CurTime()<poseCheckAt then return end
   poseCheckAt=CurTime()+5
   for _,ent in ipairs(ents.FindByClass('prop_ragdoll')) do if ent:GetNW2Int('MMDHLInstance',0)~=0 then poseOwners=true break end end
   if not poseOwners then return end
  end
  for _,ent in ipairs(ents.FindByClass('prop_ragdoll')) do
   local h=ent:GetNW2Int('MMDHLInstance',0) if h==0 or ent.MMDStopped then continue end local rig=mmdhl.GetRig(ent) if not rig then continue end
   local scale=ent:GetFlexScale()
   local changed=false local weights=ent.MMDMorphs
   -- The rig is already resolved for this entity. Re-entering GetMorphWeight
   -- for every controller repeats the same networked rig lookup at tick rate.
   for i,morph in ipairs(rig.morphs) do
    local weight
    if morph.native>=0 then weight=ent:GetFlexWeight(morph.native)
    else morph.networkKey=morph.networkKey or ('MMDHLMorph'..morph.mmd) weight=ent:GetNW2Float(morph.networkKey,0) end
    weight=weight*scale if weights[i]~=weight then weights[i]=weight changed=true end
   end
   if changed then mmdhl.SendMorphs(h,weights) end
   -- Source simulates these bodies; the client reads their interpolated studio palette.
  end

 end)
 -- (Their next life gives them the character anew, actors.lua: that is noted.)
 hook.Add('PostPlayerDeath','MMDHL.Characters',function(p) if mmdhl.Characters()[p] then mmdhl.NoteCharacter(p) end end)
 -- Persistence uses the shared Sandbox entry points in persistence.lua.
 -- (MMDHLGrabbed: which body of a ragdoll the beam holds; a light one bears the rest, anatomy.lua's A.Bear.)
 hook.Add('OnPhysgunPickup','MMDHL.QualityHeld',function(ply,ent)
  if not mmdhl.IsMMD(ent) then return end
  ent:SetNW2Bool('MMDHLPhysgunHeld',true)
  local tr=ent:IsRagdoll() and IsValid(ply) and ply:GetEyeTrace() ent.MMDHLGrabbed=tr and tr.Entity==ent and tr.PhysicsBone or nil
 end)
 hook.Add('PhysgunDrop','MMDHL.QualityReleased',function(_,ent) if mmdhl.IsMMD(ent) then ent:SetNW2Bool('MMDHLPhysgunHeld',false) ent.MMDHLGrabbed=nil end end)
 return
end

net.Receive('mmdhl_collision_mesh',function()
 local ent=net.ReadEntity() local key=net.ReadString() local count=net.ReadUInt(16) local decoded=util.JSONToTable(util.Decompress(net.ReadData(count)) or '')
 if IsValid(ent) and key==ent:GetNW2String('MMDHLRig','') and istable(decoded) then ent.MMDHLActualCollision=decoded ent.MMDHLActualCollisionKey=key end
end)
-- A ragdoll rebound to another carrier asks again: its collision changed with the key.
function mmdhl.RequestCollisionMesh(ent)
 if not IsValid(ent) or (ent.MMDHLActualCollision and ent.MMDHLActualCollisionKey==ent:GetNW2String('MMDHLRig','')) or (ent.MMDHLMeshRequestAt or 0)>RealTime() then return end
 ent.MMDHLMeshRequestAt=RealTime()+2 net.Start('mmdhl_collision_mesh') net.WriteEntity(ent) net.SendToServer()
end
include('mmdhl/native_render.lua')
