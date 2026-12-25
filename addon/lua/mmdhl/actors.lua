-- Native actor classes keep Source AI, activities, damage and player prediction.
local native=mmdhl.native
local L=mmdhl.L
local capabilities=mmdhl.Decode(native.GetCapabilities()) or {}
-- A carrier this module loads: its rig version and a generator from rigGeneratorMin to
-- rigGenerator (2.3.0: 30, the fits of 2.2, to 31). Saves, dupes, published NPCs and
-- player models keep such a carrier as it was; new spawns and fits get rigGenerator.
-- A module without rigGeneratorMin (2.2.0 and older) loads its own generator only.
function mmdhl.IsLoadableRig(rig)
 local newest=capabilities.rigGenerator
 if not istable(rig) or rig.version~=capabilities.rigVersion or not isnumber(rig.generator) or not isnumber(newest) then return false end
 local oldest=isnumber(capabilities.rigGeneratorMin) and capabilities.rigGeneratorMin or newest
 return rig.generator>=oldest and rig.generator<=newest
end
-- A carrier of the fit this module makes now.
function mmdhl.IsCurrentRig(rig)
 return rig and rig.version==capabilities.rigVersion and rig.generator==capabilities.rigGenerator
end
mmdhl.actorProfiles={
 citizen={female='models/Humans/Group01/Female_01.mdl',male='models/Humans/Group01/Male_01.mdl'},
 combine={female='models/combine_soldier.mdl',male='models/combine_soldier.mdl'},
 player={female='models/player/alyx.mdl',male='models/player/kleiner.mdl'},
 arms={female='models/weapons/c_arms_citizen.mdl',male='models/weapons/c_arms_citizen.mdl'}
}
-- A character's mesh bind is not necessarily the reference used by its
-- included animation streams. In particular, Citizen mesh spines and the
-- Alyx mesh differ substantially from female_shared / f_anm.
mmdhl.actorAnimationReferences={
 citizen={female='models/humans/female_shared.mdl',male='models/humans/male_shared.mdl'},
 combine={female='models/combine_soldier_anims.mdl',male='models/combine_soldier_anims.mdl'},
 player={female='models/f_anm.mdl',male='models/m_anm.mdl'}
}
-- The published NPC and player-model entries, by carrier model: {rig=,arms=,lazy=} with briefs of the carriers
-- (carrier.lua, ADR 0515). mmdhl.CompleteRig gives the manifest behind one.
mmdhl.actorRegistrations=mmdhl.actorRegistrations or {}
-- The same entries by asset: a character's other entries are looked for among its own only.
local entriesOf={}
local function listEntry(model,entry) local own=entriesOf[entry.rig.asset] or {} entriesOf[entry.rig.asset]=own own[model]=entry end
for model,entry in pairs(mmdhl.actorRegistrations) do listEntry(model,entry) end
-- Removes the registration of a carrier model and its NPC and player-model entries.
function mmdhl.UnregisterActor(model)
 local entry=mmdhl.actorRegistrations[model] if not entry then return end
 local key='mmd_'..entry.rig.key:sub(1,16)
 mmdhl.actorRegistrations[model]=nil
 local own=entriesOf[entry.rig.asset] if own then own[model]=nil if not next(own) then entriesOf[entry.rig.asset]=nil end end
 list.GetForEdit('NPC')[key]=nil list.GetForEdit('PlayerOptionsModel')[key]=nil
 player_manager.RemoveValidModel(key)
end
function mmdhl.UnregisterAsset(id)
 for model,entry in pairs(mmdhl.actorRegistrations) do if entry.rig.asset==id then mmdhl.UnregisterActor(model) end end
 mmdhl.ForgetAssetRigs(id)
end
-- Use the same userinfo selection and weapon whitelist as Sandbox's NPC menu.
-- An empty selection means the profile default; "none" explicitly means unarmed.
function mmdhl.NPCWeapon(p,role,requested)
 local weapon=requested
 if weapon==nil and IsValid(p) then weapon=p:GetInfo('gmod_npcweapon') end
 if not isstring(weapon) or weapon=='' then weapon=role=='combine' and 'weapon_ar2' or 'weapon_smg1' end
 if weapon=='none' then return 'none' end
 for _,entry in pairs(list.Get('NPCUsableWeapons') or {}) do if entry.class==weapon then return weapon end end
 local defaults=role=='combine' and {'weapon_smg1','weapon_ar2'} or {'weapon_pistol','weapon_smg1'}
 for _,entry in ipairs(defaults) do if entry==weapon then return weapon end end
 return 'none'
end
-- A new NPC's health and maximum health: the spawn's own value, else the
-- player's NPC health setting. nil (a setting of 0) keeps the health the game
-- gives its class: Citizens 40, Combine Soldiers 50 (skill.cfg).
mmdhl.MaxNPCHealth=10000
function mmdhl.NPCHealth(p,requested)
 local health=tonumber(requested)
 if health==nil then
  health=mmdhl.PlayerSetting and tonumber(mmdhl.PlayerSetting(p,'mmdhl_npc_health','0')) or
   (IsValid(p) and p:GetInfoNum('mmdhl_npc_health',0) or 0)
 end
 if health~=health or health<1 then return nil end
 return math.min(math.floor(health),mmdhl.MaxNPCHealth)
end
-- A hostile NPC is a Combine Soldier whatever it carries. Like the game's own,
-- it holds pistols, RPGs and melee weapons in the unarmed pose: the Combine
-- Soldier animation pack animates only rifle-type weapons and the unarmed stance.
function mmdhl.ActorClass(role)
 return role=='combine' and 'npc_combine_s' or 'npc_citizen'
end
-- The same character's NPC or player model: asset, role and gender.
local function sameActor(a,b)
 local function gender(r) return istable(r.animation) and isstring(r.animation.profile) and r.animation.profile:find('_male$') and 'male' or 'female' end
 return a.asset==b.asset and a.role==b.role and gender(a)==gender(b)
end
-- When the native module last prepared this carrier: it writes the short-name record each time, for a spawn or a fit.
local function lastPrepared(rig) return tonumber(file.Time('mmd_hotloader/names/rigs/'..rig.key:sub(1,16)..'.json','DATA')) or 0 end
-- 1: a replaces b in the menus, -1: b replaces a, 0: neither does yet, nil: both are listed. A newer rig generator's
-- replaces an older one's (2.2's generator 30 after a 2.3.0 spawn or fit). Of one generator's in one size, which differ
-- in their ragdoll's physics alone (joint ranges, an edited profile), the one prepared last does: the name is the same,
-- and an older one would leave its corpse without what the player has set since. Other sizes stay.
local function order(a,b)
 if a.generator~=b.generator then return a.generator>b.generator and 1 or -1 end
 if a.key==b.key or a.scale~=b.scale then return end
 local mine,other=lastPrepared(a),lastPrepared(b)
 return mine>other and 1 or mine<other and -1 or 0
end
-- The registration that replaces this one in the clients' NPC tab and player-model selector. The server keeps both
-- registered: saves, dupes and players who chose the older entry keep its carrier.
function mmdhl.NewerActor(rig)
 for model,entry in pairs(entriesOf[rig.asset] or {}) do
  if mmdhl.actorRegistrations[model]==entry and sameActor(entry.rig,rig) and order(entry.rig,rig)==1 then return entry end
 end
end
function mmdhl.ReadyActor(rig,arms)
 -- A published entry's briefs: what is mounted comes from the carriers' own manifests.
 local withArms=arms~=nil rig,arms=mmdhl.CompleteRig(rig),mmdhl.CompleteRig(arms) if withArms and not arms then return false end
 if not mmdhl.IsLoadableRig(rig) or not rig.model then return false end
 if arms and (not mmdhl.IsLoadableRig(arms) or not arms.model) then return false end
 -- Archive visibility and the server's modelprecache string table have
 -- different lifetimes. Publish menu entries only once this map can
 -- actually spawn them, including a cached carrier after a full `map` change.
 local function ready(r)
  if not mmdhl.RememberRig(r) then return false end
  if r.materialGma and not mmdhl.MountPackage(r.materialGma) then return false end
  if not mmdhl.MountPackage('data/mmd_hotloader/rigs/'..r.key..'/carrier.gma',r.model) then return false end
  if SERVER then util.PrecacheModel(r.model) return util.IsValidModel(r.model) end
  return true
 end
 if not ready(rig) or (arms and not ready(arms)) then return false end
 return true
end
-- A saved entry published from metadata (R13-A, ADR 0099): loadable, its identity matching its
-- model, and its carrier (arms too) and material archive on disk. Nothing is mounted or loaded:
-- PrepareRegisteredActor does that right before the character's first real use.
function mmdhl.ActorMetadataReady(rig,arms)
 local function valid(r)
  -- (A brief was read from the carrier's rig.json, so there is no missing one to write back.)
  if not mmdhl.IsLoadableRig(r) or not r.model or not (r.brief and mmdhl.RigNamesItself(r) or mmdhl.RememberRig(r)) then return false end
  if not mmdhl.InCache('rigs/'..r.key..'/carrier.gma') then return false end
  if r.materialGma then
   local path=isstring(r.materialGma) and r.materialGma:match('^data/mmd_hotloader/(.+%.gma)$')
   if not path or not mmdhl.InCache(path) then return false end
  end
  return true
 end
 if not valid(rig) then return false end
 if arms and not valid(arms) then return false end
 return true
end
-- lazy: published from metadata, not yet mounted or precached on this map.
local function publish(rig,arms,lazy)
 if mmdhl.workshop and mmdhl.workshop.Replacement(rig.asset) then return true end
 if CLIENT then
  if mmdhl.NewerActor(rig) then return true end
  -- (Told apart by nothing, as on a guest's computer, which prepares none: the one published last.)
  local older={} for model,entry in pairs(entriesOf[rig.asset] or {}) do local o=sameActor(entry.rig,rig) and order(rig,entry.rig) if o and o>=0 then older[#older+1]=model end end
  for _,model in ipairs(older) do mmdhl.UnregisterActor(model) end
 end
 local role=rig.role local key='mmd_'..rig.key:sub(1,16)
 -- A translated name keeps the model's own beside it (GitHub issue 26, ADR 0373).
 local name=CLIENT and mmdhl.names and (mmdhl.names.Both(rig.name,rig.asset)) or rig.name
 local entry={rig=mmdhl.BriefRig(rig),arms=mmdhl.BriefRig(arms),lazy=lazy or nil}
 mmdhl.actorRegistrations[rig.model]=entry listEntry(rig.model,entry)
 if role=='player' then
  player_manager.AddValidModel(key,rig.model,rig.name,mmdhl.Localize(L'common.external_models'))
  if arms then player_manager.AddValidHands(key,arms.model,0,'0000000') end
  list.Set('PlayerOptionsModel',key,rig.model)
 elseif role=='citizen' or role=='combine' then
  list.Set('NPC',key,{Name=mmdhl.Localize(role=='citizen' and L('actors.npc_citizen',{name=name}) or L('actors.npc_combine',{name=name})),Class=role=='citizen' and 'npc_citizen' or 'npc_combine_s',Category=mmdhl.Localize(L'common.external_models'),Model=rig.model,Weapons=role=='citizen' and {'weapon_pistol','weapon_smg1'} or {'weapon_smg1','weapon_ar2'},KeyValues=role=='citizen' and {citizentype=4} or {},MMDHLAsset=rig.asset,MMDHLRig=rig.key})
 end
 return true
end
-- Ready now (mounted; on the server precached and valid), then published. ready: the caller has just made it so.
function mmdhl.RegisterActor(rig,arms,ready)
 if not ready and not mmdhl.ReadyActor(rig,arms) then return false end
 return publish(rig,arms,false)
end
-- Published from metadata: the NPC tab and the player-model selector list the character, which
-- loads at its first use. An entry this map already made ready stays ready.
function mmdhl.PublishActorEntry(rig,arms)
 if not istable(rig) or not mmdhl.ActorMetadataReady(rig,arms) then return false end
 local current=mmdhl.actorRegistrations[rig.model]
 return publish(rig,arms,not (current and not current.lazy and current.rig.key==rig.key))
end
-- The names in published entries follow the language without readying anything.
function mmdhl.RepublishActors()
 for _,entry in pairs(mmdhl.actorRegistrations) do publish(entry.rig,entry.arms,entry.lazy) end
end
-- Right before a published entry's first real use: mount and (server) precache it, as a map used
-- to for every saved character. nil: not a published entry; false: its carrier is unavailable.
function mmdhl.PrepareRegisteredActor(model)
 local entry=mmdhl.actorRegistrations[model]
 if not entry then return nil end
 if not entry.lazy then return true end
 if not mmdhl.ReadyActor(entry.rig,entry.arms) then return false end
 entry.lazy=nil
 return true
end
-- A tool snapshot belongs to this entity alone. Carry the underlying expression and the player's current
-- unrelated choices to a stand-in or corpse. The tool can still resume the original NPC when it returns.
local function inheritedFace(source)
 local saved=mmdhl.BeforeFace and mmdhl.BeforeFace(source)
 local values={}
 for i in ipairs(mmdhl.GetMorphs(source)) do
  values[i]=saved and saved.values[i] or mmdhl.GetMorphWeight(source,i-1)
 end
 return values,saved and saved.scale or source:GetFlexScale()
end
if SERVER then
 local function friendlyCitizen(ent)
  -- Other addons commonly assign faction relationships on the creation tick.
  -- Apply the explicitly selected friendly role after that initialization.
  timer.Simple(.2,function()
   if not IsValid(ent) then return end
   for _,p in ipairs(player.GetAll()) do ent:AddEntityRelationship(p,D_LI,99) end
  end)
 end
 -- Hostile citizens come from saves and dupes of earlier versions, which made one
 -- for a hostile NPC holding a pistol, RPG or melee weapon. They keep Citizen AI but
 -- take the Combine soldier's side: players and their allies are enemies,
 -- Combine forces and other hostile citizens are friends. Others keep their class.
 local combineSide={[CLASS_COMBINE]=true,[CLASS_COMBINE_GUNSHIP]=true,[CLASS_COMBINE_HUNTER]=true,[CLASS_METROPOLICE]=true,[CLASS_MANHACK]=true,[CLASS_SCANNER]=true,[CLASS_STALKER]=true,[CLASS_PROTOSNIPER]=true,[CLASS_MILITARY]=true}
 local playerSide={[CLASS_PLAYER_ALLY]=true,[CLASS_PLAYER_ALLY_VITAL]=true,[CLASS_CITIZEN_PASSIVE]=true,[CLASS_CITIZEN_REBEL]=true,[CLASS_VORTIGAUNT]=true,[CLASS_HACKED_ROLLERMINE]=true}
 local function relate(hostile,other)
  if other==hostile or not IsValid(other) then return end
  if other:IsPlayer() then hostile:AddEntityRelationship(other,D_HT,99) return end
  if not other:IsNPC() then return end
  local disposition
  if other.MMDHLHostile then disposition=D_LI
  else local class=other:Classify() disposition=combineSide[class] and D_LI or playerSide[class] and D_HT end
  if not disposition then return end
  hostile:AddEntityRelationship(other,disposition,99) other:AddEntityRelationship(hostile,disposition,99)
 end
 local function hostiles() local out={} for _,ent in ipairs(ents.FindByClass('npc_citizen')) do if ent.MMDHLHostile then out[#out+1]=ent end end return out end
 function mmdhl.MakeHostileCitizen(ent)
  -- Its own squad keeps it out of the player's squad and shares enemy sightings.
  ent.MMDHLHostile=true ent:SetSquad('mmdhl_hostile')
  ent:AddRelationship('player D_HT 99')
  for _,other in ipairs(ents.GetAll()) do relate(ent,other) end
  -- Other addons commonly assign faction relationships on the creation tick.
  timer.Simple(.2,function()
   if not IsValid(ent) then return end
   for _,other in ipairs(ents.GetAll()) do relate(ent,other) end
  end)
 end
 hook.Add('OnEntityCreated','MMDHL.HostileCitizens',function(other)
  timer.Simple(.2,function()
   if not IsValid(other) or not other:IsNPC() or other.MMDHLHostile then return end
   for _,ent in ipairs(hostiles()) do relate(ent,other) end
  end)
 end)
 hook.Add('PlayerInitialSpawn','MMDHL.CitizenFriend',function(p)
  timer.Simple(0,function() if not IsValid(p) then return end for _,ent in ipairs(mmdhl.Entities()) do
   if ent:GetClass()=='npc_citizen' then ent:AddEntityRelationship(p,ent.MMDHLHostile and D_HT or D_LI,99) end
  end end)
 end)
 -- Hostile NPCs are Combine Soldiers with the Combine weapon choice. A respawn of
 -- an earlier version's hostile citizen (options.hostile) becomes one too.
 function mmdhl.HostileActorOptions(p,options)
  options.weapon=mmdhl.NPCWeapon(p,'combine',options.weapon)
  options.role='combine' options.hostile=nil
  return options
 end
 function mmdhl.ClearActorIdentity(ent)
  for i in pairs(ent.MMDHLManual or {}) do ent:SetNW2String('MMDHLManual'..(i-1),'') end
  ent.MMDHLManual=nil ent:SetNW2Int('MMDHLManualRevision',0)
  mmdhl.ClearAssetState(ent,mmdhl.GetRig(ent))
  ent.MMDHLPlayerSelection=nil ent.MMDOptions=nil
  for _,name in ipairs({'MMDHLAsset','MMDHLRig','MMDHLRole','MMDHLArms'}) do ent:SetNW2String(name,'') end
  ent:SetNW2Int('MMDHLGeneration',mmdhl.NewGeneration())
 end
 function mmdhl.AttachRegisteredPlayer(p)
  local registration=mmdhl.actorRegistrations[p:GetModel()]
  if not registration or registration.rig.role~='player' or not registration.arms then return false end
  if not mmdhl.CanUseAsset(p,registration.rig.asset) then return false end
  local r,a=mmdhl.CompleteRig(registration.rig),mmdhl.CompleteRig(registration.arms)
  if not r or not a or hook.Run('MMDHLCanSetPlayerModel',p,r.asset,r)==false then return false end
  -- A gamemode or a standard model selector already chose this native model.
  -- Attach visual state without changing movement, collision or model choice.
  local options={role='player',backend='source',rigManifest=r,scale=r.scale*.0254,
   gender=r.animation and r.animation.profile:find('_male$') and 'male' or 'female',armsParts=a.armsParts}
  local attached,err=mmdhl.AttachNative(p,r.asset,options)
  if not attached then return false,err end
  p.MMDHLPlayerSelection={asset=r.asset,options=options,rig=r,arms=a}
  p:SetNW2String('MMDHLRole','player') p:SetNW2String('MMDHLArms',a.key) p:SetupHands()
  if mmdhl.NoteActorUse then mmdhl.NoteActorUse(r.asset) end
  -- Its parts are the player's own choice, which only their client knows (ADR 0438).
  mmdhl.AskPlayerParts(p,r.asset)
  return true
 end
 -- A player model's parts (GitHub issue 47, ADR 0438). The preset a player model shows is the one chosen on the
 -- library's panel when the character was used as the player model, else the character's default preset: library
 -- settings that only the player's client has. A spawn request carries it (SpawnActorNative); for a character chosen
 -- with a player model selector, at a new map or after a model change the server asks the client, and the client says
 -- it again when the character's presets change while it is the player model. It is kept as the selection's
 -- options.bodygroups, which a respawn applies again (MMDHL.RestorePlayerChoice).
 util.AddNetworkString('mmdhl_player_parts')
 function mmdhl.AskPlayerParts(p,asset)
  if not (IsValid(p) and isstring(asset)) then return end
  net.Start('mmdhl_player_parts') net.WriteString(asset) net.Send(p)
 end
 net.Receive('mmdhl_player_parts',function(_,p)
  if not IsValid(p) then return end
  local now=RealTime() if (p.MMDHLPartsAt or 0)>now then return end p.MMDHLPartsAt=now+.1
  local asset=net.ReadString() local count=math.min(net.ReadUInt(10),512) local visible={}
  for i=1,count do visible[i]=net.ReadBool() end
  local c=p.MMDHLPlayerSelection
  if not (c and c.asset==asset and mmdhl.GetAsset(p)==asset and p:GetModel()==c.rig.model) then return end
  -- None: the authored look, or whatever the gamemode sets from the player's own bodygroup setting.
  visible=mmdhl.CleanBodygroups(visible)
  c.options.bodygroups=visible
  if visible then mmdhl.ApplyBodygroupState(p,visible) end
 end)
 -- Sandbox's player class at each spawn, and Enhanced PlayerModel Selector when it applies a model (also the one the
 -- library sets: the client asks it to, below), set every bodygroup of the player model from cl_playerbodygroups,
 -- after the preset (materials.lua sees the pass begin at group 0). The next tick the preset goes back on, if the parts
 -- are still what cl_playerbodygroups gives: a tool that set other parts on purpose keeps them.
 local function fromUserinfo(p)
  local groups=string.Explode(' ',p:GetInfo('cl_playerbodygroups') or '')
  for i in ipairs(mmdhl.GetMaterials(p)) do
   if p:GetBodygroup(i)~=((tonumber(groups[i+1]) or 0)==1 and 1 or 0) then return false end
  end
  return true
 end
 function mmdhl.PlayerPartsSwept(p)
  if p.MMDHLPartsSweep or not mmdhl.IsMMD(p) then return end
  local c=p.MMDHLPlayerSelection
  if not (c and c.options and c.options.bodygroups) then return end
  p.MMDHLPartsSweep=true
  timer.Simple(0,function()
   if not IsValid(p) then return end
   p.MMDHLPartsSweep=nil
   local chosen=p.MMDHLPlayerSelection
   if not (chosen and chosen.options and chosen.options.bodygroups and mmdhl.IsMMD(p) and p:GetModel()==chosen.rig.model) then return end
   if fromUserinfo(p) then mmdhl.ApplyBodygroupState(p,chosen.options.bodygroups) end
  end)
 end
 timer.Create('MMDHL.PlayerModelOwnership',.25,0,function()
  for _,p in ipairs(player.GetAll()) do
   local update=p.MMDHLWorkshopChoice
   if update then
    local selected=p:GetInfo('cl_playermodel') local rig=update.rig
    if selected~=update.from then
     p.MMDHLWorkshopChoice=nil
     local registration=mmdhl.actorRegistrations[rig.model]
     if selected=='mmd_'..rig.key:sub(1,16) and registration and p:Alive() and mmdhl.CanUseAsset(p,rig.asset) then rig=mmdhl.CompleteRig(rig) else rig=nil end
     if rig and hook.Run('MMDHLCanSetPlayerModel',p,rig.asset,rig)~=false and mmdhl.PrepareRegisteredActor(rig.model) then
      mmdhl.ClearActorIdentity(p) FindMetaTable('Entity').SetModel(p,rig.model) mmdhl.AttachRegisteredPlayer(p)
     end
    end
   end
   local choice=p.MMDHLPlayerSelection
   if p:Alive() then
    if choice and p:GetModel()~=choice.rig.model then mmdhl.ClearActorIdentity(p) end
    if not p.MMDHLPlayerSelection then mmdhl.AttachRegisteredPlayer(p) end
   end
  end
 end)
 util.AddNetworkString('mmdhl_actor_registration')
 util.AddNetworkString('mmdhl_player_selection')
 util.AddNetworkString('mmdhl_player_clear')
 function mmdhl.RemovePlayerModel(p)
  if not IsValid(p) or not p:IsPlayer() or not mmdhl.IsMMD(p) then return false end
  local model=p.MMDHLPreviousModel or 'models/player/kleiner.mdl'
  if mmdhl.actorRegistrations[model] or not util.IsValidModel(model) then model='models/player/kleiner.mdl' end
  mmdhl.ClearActorIdentity(p)
  FindMetaTable('Entity').SetModel(p,model) p:SetupHands()
  net.Start('mmdhl_player_clear') net.WriteString(player_manager.TranslateToPlayerModelName(model)) net.Send(p)
  return true
 end
 util.AddNetworkString('mmdhl_arms_preview')
 net.Receive('mmdhl_arms_preview',function(_,p)
  local request,id,gender,raw=net.ReadUInt(16),net.ReadString(),net.ReadString(),net.ReadString()
  -- Every request is answered: the arms editor waits for its reply.
  local function reply(rig,err)
   if not IsValid(p) then return end
   -- Served to clients this session, never saved (review finding 4).
   if rig then mmdhl.PublishPreviewRig(rig) end
   net.Start('mmdhl_arms_preview') net.WriteUInt(request,16) net.WriteString(rig and rig.key or '') net.WriteString(err or '') net.Send(p)
  end
  if not mmdhl.CanUseAsset(p,id) then reply(nil,L'share.error.model_not_approved') return end
  if RealTime()<(p.MMDHLArmsAt or 0) then reply(nil,L'actors.error.arms_preview_wait') return end p.MMDHLArmsAt=RealTime()+1
  -- Each preview writes a carrier on the server's disk: thirty a map per player on a server (administrators: any).
  if not game.SinglePlayer() and not p:IsAdmin() then
   p.MMDHLArmsPreviews=(p.MMDHLArmsPreviews or 0)+1
   if p.MMDHLArmsPreviews>30 then reply(nil,L'actors.error.arms_preview_wait') return end
  end
  local clean=mmdhl.CleanArmsParts(util.JSONToTable(raw))
  mmdhl.LoadAsset(id,function(info,err)
   if not info then reply(nil,err) return end
   local options,error=mmdhl.ActorOptions({role='arms',gender=gender,armsParts=clean}) if not options then reply(nil,error) return end
   -- The same bones as the player model the preview stands for (pins from the bone window).
   options.boneMap=mmdhl.SavedBoneMap and mmdhl.SavedBoneMap(id) or nil
   local rig,e=mmdhl.DecodeRig(native.PrepareCarrier(id,util.TableToJSON(options))) reply(rig,e)
  end)
 end)
 local references={}
 -- The model's metadata as the game loads it ('GAME', with addons' replacements)
 -- or as the game ships it ('MOD': no Workshop or mounted addons); nil and no
 -- error when that copy is missing.
 local function readReference(source,path)
  path=path or 'GAME'
  local key=path..'|'..source
  if not references[key] then
   local bytes=file.Read(source,path) if not bytes then return nil end
   local raw,err=native.ReadAnimationModel(bytes) if not raw then return nil,err end
   references[key]=util.JSONToTable(raw)
  end
  return references[key]
 end
 -- The carrier takes its IK chains from the donor and its proportions from the
 -- reference skeleton (native configureAnimations): the chains must name
 -- ValveBiped bones, and the skeleton must have 40 of them and both arm chains.
 local function usableDonor(model)
  for _,chain in ipairs(model.ikChains or {}) do for _,link in ipairs(chain.links or {}) do
   if not isstring(link.bone) or link.bone:sub(1,11)~='ValveBiped.' then return false end
  end end
  return true
 end
 local function usableSkeleton(model)
  local names,count={},0
  for _,bone in ipairs(model.bones or {}) do
   local name=bone.name
   if isstring(name) and not names[name] then names[name]=true if name:sub(1,17)=='ValveBiped.Bip01_' then count=count+1 end end
  end
  for _,side in ipairs({'L','R'}) do for _,part in ipairs({'UpperArm','Forearm','Hand'}) do
   if not names['ValveBiped.Bip01_'..side..'_'..part] then return false end
  end end
  return count>=40
 end
 -- Addons that replace an animation pack (or a donor model) may compile it on a
 -- skeleton of their own: a retargeted rig without fingers, or a pack that only
 -- includes others. Its animations still play by bone name, but the carrier's
 -- proportions and IK then come from the game's own copy of the file.
 local function readUsable(source,usable)
  local model,err=readReference(source)
  if model and usable(model) then return model end
  local own=readReference(source,'MOD')
  if own and usable(own) then return own end
  if model then return nil,L('actors.error.replaced_animation_reference',{path=source}) end
  return nil,err
 end
 function mmdhl.ActorOptions(options)
  options=table.Copy(options or {}) local role=options.role or 'ragdoll'
  if options.armsParts~=nil then options.armsParts=mmdhl.CleanArmsParts(options.armsParts) end
  -- A ragdoll takes the Citizen reference: its carrier then also includes the
  -- player and Citizen animation packs of the chosen style (native
  -- configureAnimations), so animation tools can pose it with their sequences.
  local profileRole=role=='ragdoll' and 'citizen' or role
  local profile=mmdhl.actorProfiles[profileRole] if not profile then return nil,L'actors.error.unknown_type' end
  options.gender=options.gender=='male' and 'male' or 'female'
  local source=profile[options.gender]
  local animationProfile=mmdhl.actorAnimationReferences[profileRole]
  local referenceSource=animationProfile and animationProfile[options.gender] or source
  local donor,err=readUsable(source,usableDonor)
  if not donor and not err then err=L('actors.error.missing_animation_reference',{path=source}) end
  local skeleton
  if donor then
   skeleton,err=readUsable(referenceSource,animationProfile and usableSkeleton or usableDonor)
   if not skeleton and not err then err=L('actors.error.missing_animation_skeleton',{path=referenceSource}) end
  end
  if not skeleton then
   -- The animations are an addition to a ragdoll: without them it spawns as before.
   if role=='ragdoll' then options.animationSource=nil options.animationReference=nil return options end
   return nil,err
  end
  options.animationSource=source options.animationReference=table.Copy(donor)
  options.animationReference.bones=skeleton.bones
  options.animationReference.referenceSource=referenceSource
  options.animationReference.referenceHash=skeleton.sha256
  return options
 end
 -- The stock models a carrier's proportions come from are read once a session, 6 ms each: with characters on this
 -- computer while the map loads, not when the first one is asked for.
 function mmdhl.ReadyActorReferences()
  if #select(2,file.Find('mmd_hotloader/rigs/*','DATA'))==0 then return end
  for _,gender in ipairs({'female','male'}) do mmdhl.ActorOptions({role='citizen',gender=gender}) end
 end
 hook.Add('InitPostEntity','MMDHL.ActorReferences',mmdhl.ReadyActorReferences)
 -- Whether this is the player whose own computer runs the game: their client reads the server's files itself.
 function mmdhl.IsHost(p) return game.SinglePlayer() or IsValid(p) and p:IsPlayer() and p:IsListenServerHost() end
 -- The registration message alone, for catalogs; PublishActor also registers and approves. With what a guest's menus need to
 -- name a character that is not on their computer (ADR 0584): some 300 bytes, no file. The host's own client needs none of it.
 function mmdhl.SendActorRegistration(rig,arms,target)
  net.Start('mmdhl_actor_registration') net.WriteString(rig.key) net.WriteString(arms and arms.key or '')
  net.WriteString(mmdhl.IsHost(target) and '' or util.TableToJSON({asset=rig.asset,model=rig.model,name=rig.name,role=rig.role,version=rig.version,generator=rig.generator,scale=rig.scale,
   profile=istable(rig.animation) and rig.animation.profile or nil,hands=arms and arms.model or nil,handsGenerator=arms and arms.generator or nil}) or '')
  if target then net.Send(target) else net.Broadcast() end
 end
 function mmdhl.PublishActor(rig,arms,target,ready)
  if mmdhl.workshop and mmdhl.workshop.Replacement(rig.asset) then return false end
  if not mmdhl.RegisterActor(rig,arms,ready) then return false end
  if mmdhl.PublishRig then mmdhl.PublishRig(rig,arms) end
  mmdhl.SendActorRegistration(rig,arms,target)
 end
 function mmdhl.SpawnNPC(p,id,kind,options,done,progress)
  options=table.Copy(options or {}) options.role=kind=='combine' and 'combine' or 'citizen' options.backend='source'
  return mmdhl.Spawn(p,id,options,done,progress)
 end
 function mmdhl.SetPlayerModel(p,id,options,done,progress)
  if not IsValid(p) or not p:IsPlayer() then if done then done(nil,L'actors.error.player_required') end return end
  options=table.Copy(options or {}) options.role='player' options.backend='source'
  return mmdhl.Spawn(p,id,options,done,progress)
 end
 -- The class sets its own health in Spawn; a chosen health replaces both values
 -- after it, as a spawn-menu entry's Health does.
 local function setHealth(ent,health) if health then ent:SetMaxHealth(health) ent:SetHealth(health) end end
 function mmdhl.SpawnActorNative(p,id,options,rig,done)
  local role=options.role local arms
  if role=='player' then
   local armOptions=table.Copy(options) armOptions.role='arms'
   local error armOptions,error=mmdhl.ActorOptions(armOptions) if not armOptions then if done then done(nil,error) end return end
   local err arms,err=mmdhl.DecodeRig(native.PrepareCarrier(id,util.TableToJSON(armOptions))) if not arms then if done then done(nil,err) end return end
   if not mmdhl.MountPackage(arms.gma) then if done then done(nil,L'actors.error.arms_mount_failed') end return end
  end
  if not mmdhl.ReadyActor(rig,arms) then if done then done(nil,L'carrier.error.mount_carrier') end return end
  local ent=role=='player' and p or ents.Create(role=='combine' and 'npc_combine_s' or 'npc_citizen')
  if not IsValid(ent) then if done then done(nil,L'actors.error.create_failed') end return end
  if role=='player' and hook.Run('MMDHLCanSetPlayerModel',p,id,rig)==false then if done then done(nil,L'actors.error.player_model_disallowed') end return end
  -- This is an explicit player-model selection, like player_manager's own
  -- selector. Player:SetModel can be replaced by a selector's force-model
  -- wrapper; publish the matching userinfo below so it agrees on respawn.
  if role=='player' then
   if not mmdhl.IsMMD(ent) then ent.MMDHLPreviousModel=ent:GetModel() end
   FindMetaTable('Entity').SetModel(ent,rig.model)
  else ent:SetModel(rig.model) end
  if role~='player' then
   ent:SetPos(Vector(unpack(options.position or {0,0,0}))) ent:SetAngles(Angle(unpack(options.angles or {0,0,0})))
   if role=='citizen' then ent:SetKeyValue('citizentype','4') end
   local weapon=mmdhl.NPCWeapon(p,role,options.weapon)
   if weapon~='none' then ent:SetKeyValue('additionalequipment',weapon) ent.Equipment=weapon end
   ent:Spawn() ent:Activate()
   setHealth(ent,mmdhl.NPCHealth(p,options.npcHealth))
   if role=='citizen' then
    ent:AddRelationship('player D_LI 99')
    for _,friendly in ipairs(player.GetAll()) do ent:AddEntityRelationship(friendly,D_LI,99) end
   end
  end
  local attached,err=mmdhl.AttachNative(ent,id,options,rig)
  if not attached then if role~='player' then ent:Remove() end if done then done(nil,err) end return end
  ent:SetNW2String('MMDHLRole',role)
  if options.bodygroups then mmdhl.ApplyBodygroupState(ent,options.bodygroups) end
  if role=='citizen' then friendlyCitizen(ent) end
  if role=='player' then
   p.MMDHLPlayerSelection={asset=id,options=table.Copy(options),rig=rig,arms=arms}
   -- A request without parts (another add-on's mmdhl.SetPlayerModel): the player's own choice, as for a selector's.
   if not options.bodygroups then mmdhl.AskPlayerParts(p,id) end
   p:SetNW2String('MMDHLArms',arms.key)
   p:SetupHands()
   local hands=p:GetHands() if IsValid(hands) then hands:SetModel(arms.model) hands:SetSkin(0) end
  elseif IsValid(p) then
   -- Sandbox's completion hook counts the NPC toward the player's limit. Our own
   -- PlayerSpawnedNPC handler is for spawn-menu entries and skips this entity.
   ent:SetCreator(p) ent.MMDHLNativeSpawn=true gamemode.Call('PlayerSpawnedNPC',p,ent) ent.MMDHLNativeSpawn=nil
   undo.Create(role=='citizen' and 'mmdhl.undo.citizen' or 'mmdhl.undo.combine') undo.AddEntity(ent) undo.SetPlayer(p) undo.Finish() p:AddCleanup('mmdhl',ent)
  end
  mmdhl.PublishActor(rig,arms,nil,true)
  if role=='player' then net.Start('mmdhl_player_selection') net.WriteString(rig.key) net.Send(p) end
  if mmdhl.NoteActorUse then mmdhl.NoteActorUse(id) end
  hook.Run('MMDHLActorCreated',ent,rig,options)
  if done then done(ent) end return ent
 end
 hook.Add('PlayerSpawnedNPC','MMDHL.AttachMenuNPC',function(p,ent)
  if ent.MMDHLNativeSpawn then return end -- already attached by SpawnActorNative
  local registration=mmdhl.actorRegistrations[ent:GetModel()] if not registration then return end
  local r=mmdhl.CompleteRig(registration.rig) if not r then return end
  local gender=r.animation and r.animation.profile:find('_male$') and 'male' or 'female'
  mmdhl.AttachNative(ent,r.asset,{role=r.role,rigManifest=r,scale=r.scale*.0254,gender=gender})
  -- Sandbox's NPC duplicator restores a pasted NPC's own health after this hook.
  setHealth(ent,mmdhl.NPCHealth(p))
  if r.role=='citizen' then friendlyCitizen(ent) end
  if mmdhl.NoteActorUse then mmdhl.NoteActorUse(r.asset) end
 end)
 hook.Add('PlayerSetHandsModel','MMDHL.PlayerHands',function(p,hands)
  local choice=p.MMDHLPlayerSelection
  if choice and p:GetModel()==choice.rig.model then hands:SetModel(choice.arms.model) hands:SetSkin(0) hands:SetBodyGroups('0000000') return true end
 end)
 hook.Add('PlayerSpawn','MMDHL.RestorePlayerChoice',function(p)
  timer.Simple(0,function()
   if not IsValid(p) then return end
   local c=p.MMDHLPlayerSelection if not c then mmdhl.AttachRegisteredPlayer(p) return end
   if p:GetInfo('cl_playermodel')~='mmd_'..c.rig.key:sub(1,16) or hook.Run('MMDHLCanSetPlayerModel',p,c.asset,c.rig)==false then mmdhl.ClearActorIdentity(p) return end
   p:SetModel(c.rig.model) mmdhl.AttachNative(p,c.asset,c.options) mmdhl.ApplyBodygroupState(p,c.options.bodygroups) p:SetNW2String('MMDHLRole','player') p:SetNW2String('MMDHLArms',c.arms.key) p:SetupHands()
  end)
 end)
 local function inherit(source,corpse)
  if not mmdhl.IsMMD(source) or not IsValid(corpse) then return end
  -- The engine has already created and posed its corpse. Do not SetModel,
  -- Spawn, alter velocities, replace the corpse or change cleanup ownership.
  corpse:SetNW2String('MMDHLAsset',mmdhl.GetAsset(source)) corpse:SetNW2String('MMDHLRig',source:GetNW2String('MMDHLRig')) corpse:SetNW2String('MMDHLRole','corpse') corpse:SetNW2Int('MMDHLGeneration',mmdhl.NewGeneration())
  mmdhl.NoteCarrier(corpse)
  corpse.MMDOptions=table.Copy(source.MMDOptions or {}) corpse:SetColor(source:GetColor()) corpse:SetMaterial(source:GetMaterial())
  mmdhl.ApplyMaterialState(corpse,mmdhl.CaptureMaterialState(source))
  for index,pose in pairs(source.MMDHLManual or {}) do mmdhl.SetManualBonePose(corpse,index-1,pose) end
  local values,scale=inheritedFace(source)
  corpse:SetFlexScale(scale) mmdhl.SetMorphWeights(corpse,values)
  corpse:SetNW2Entity('MMDHLFormerActor',source)
  corpse:SetNW2Int('MMDHLFormerGeneration',source:GetNW2Int('MMDHLGeneration',0))
 end
 hook.Add('CreateEntityRagdoll','MMDHL.NativeCorpse',inherit)
 -- A body that stands in for a living NPC is bound the same way (active.lua, ADR 0303).
 mmdhl.InheritCorpse=inherit
 -- EEER deliberately replaces a player's native corpse with an independent
 -- prop_ragdoll. It publishes the source after Spawn and does not re-emit
 -- CreateEntityRagdoll. Attach to that exact replacement after creation;
 -- never infer ownership from matching model names or create another corpse.
 hook.Add('OnEntityCreated','MMDHL.IndependentCorpse',function(corpse)
  if corpse:GetClass()~='prop_ragdoll' then return end
  timer.Simple(0,function()
   if not IsValid(corpse) or not corpse.RPE_IndependentPlayerCorpse then return end
   local source=corpse.RPE_SourceEnt
   if IsValid(source) and source:IsPlayer() and source:GetModel()==corpse:GetModel() and mmdhl.IsMMD(source) then
    if mmdhl.IsMMD(corpse) then
     -- The ordinary model-binding path may win this race. Still publish the
     -- exact source link, without overwriting EEER's copied death expression.
     corpse:SetNW2Entity('MMDHLFormerActor',source)
     corpse:SetNW2Int('MMDHLFormerGeneration',source:GetNW2Int('MMDHLGeneration',0))
    else inherit(source,corpse) end
   end
  end)
 end)
else
 local pendingSelection,previousSelection
 net.Receive('mmdhl_player_clear',function() pendingSelection=nil RunConsoleCommand('cl_playermodel',net.ReadString()) end)
 net.Receive('mmdhl_player_selection',function() pendingSelection=net.ReadString() previousSelection=nil end)
 -- This player's parts for their player model (GitHub issue 47, ADR 0438; bodygroups.lua's mmdhl.PlayerModelParts):
 -- the server asks when it attaches a character, and the client says again when the character's presets change while
 -- it is the player model. Only to a server that runs the Model Hotloader (it pools the message).
 local function sendParts(asset)
  if not isstring(asset) or asset=='' or util.NetworkStringToID('mmdhl_player_parts')==0 then return end
  -- (An answer is sent whatever happens: none means the authored look.)
  local ok,visible=pcall(function() return mmdhl.PlayerModelParts and mmdhl.PlayerModelParts(asset) or nil end)
  if not ok then visible=nil end
  local count=istable(visible) and math.min(#visible,512) or 0
  net.Start('mmdhl_player_parts') net.WriteString(asset) net.WriteUInt(count,10)
  for i=1,count do net.WriteBool(visible[i]==true) end
  net.SendToServer()
 end
 net.Receive('mmdhl_player_parts',function() sendParts(net.ReadString()) end)
 function mmdhl.PlayerPartsChanged(asset)
  local me=LocalPlayer()
  if IsValid(me) and mmdhl.IsMMD(me) and mmdhl.GetAsset(me)==asset and me:GetNW2String('MMDHLRole','')=='player' then sendParts(asset) end
 end
 net.Receive('mmdhl_workshop_selection',function()
  local old,key=net.ReadString(),net.ReadString()
  if GetConVar('cl_playermodel'):GetString()==old then previousSelection,pendingSelection=old,key end
 end)
 hook.Add('Think','MMDHL.SelectRegisteredPlayer',function()
  if not pendingSelection then return end
  if previousSelection and GetConVar('cl_playermodel'):GetString()~=previousSelection then
   previousSelection,pendingSelection=nil,nil return
  end
  local key='mmd_'..pendingSelection:sub(1,16)
  if player_manager.AllValidModels()[key] then
   RunConsoleCommand('cl_playermodel',key) previousSelection,pendingSelection=nil,nil
   -- Enhanced PlayerModel Selector owns its own hands/bodygroup refresh.
   if util.NetworkStringToID('lf_playermodel_update')~=0 then timer.Simple(.2,function() net.Start('lf_playermodel_update') net.SendToServer() end) end
  end
 end)
 -- The game's own server (single player, or the listen server this player hosts) runs in this
 -- process and shares its mounts: it mounts and loads a character right before its first use, so
 -- the entry is published from metadata here. A player on another server who has a character's files
 -- mounts the carrier now, before that server's first use of it can reach this client. One who has
 -- not is told of it and fetches nothing (ADR 0584): every guest had fetched every character the
 -- server had saved, 40 MB each and ten times that on the disk, seen or not. The character stands in the
 -- menus by name; the files come when they stand there (instances.lua) or a menu shows them.
 function mmdhl.HostsServer() return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost()) end
 -- What the server says of a character, checked as everything another computer sends: nil unless it is a brief as a saved
 -- carrier's (carrier.lua), of a carrier this module loads. absent: none of its files is here.
 local function noted(key,armsKey,text)
  local n=isstring(text) and #text<=4096 and util.JSONToTable(text) if not istable(n) then return nil end
  if n.role~='player' and n.role~='citizen' and n.role~='combine' then return nil end
  local function brief(k,model,role,generator)
   local r={brief=true,absent=true,key=k,asset=n.asset,model=model,role=role,version=n.version,generator=generator,
    name=isstring(n.name) and #n.name<=1024 and n.name or k:sub(1,12),scale=isnumber(n.scale) and n.scale or nil,animation=isstring(n.profile) and {profile=n.profile} or nil}
   return mmdhl.RigNamesItself(r) and mmdhl.IsLoadableRig(r) and r or nil
  end
  local rig=brief(key,n.model,n.role,n.generator) if not rig then return nil end
  if armsKey=='' then return rig end
  local arms=brief(armsKey,n.hands,'arms',n.handsGenerator) if not arms then return nil end
  return rig,arms
 end
 -- By a carrier's key: what makes the entries ready that name it.
 local awaited={}
 hook.Add('MMDHL.CharacterFetched','MMDHL.Actors',function(key) for _,ready in pairs(awaited[key] or {}) do if ready() then awaited[key]=nil return end end end)
 net.Receive('mmdhl_actor_registration',function()
  local key,armsKey=net.ReadString(),net.ReadString()
  local hosts=mmdhl.HostsServer()
  if hosts then
   local rig,arms=mmdhl.RigBrief(key),mmdhl.RigBrief(armsKey)
   if rig and (armsKey=='' or arms) and mmdhl.PublishActorEntry(rig,arms) then return end
  end
  local function ready()
   local rig,arms=mmdhl.LoadRig(key),mmdhl.LoadRig(armsKey)
   if not rig or (armsKey~='' and not arms) then return false end
   mmdhl.MountPackage('data/mmd_hotloader/rigs/'..key..'/carrier.gma') if arms then mmdhl.MountPackage('data/mmd_hotloader/rigs/'..armsKey..'/carrier.gma') end
   return mmdhl.RegisterActor(rig,arms)
  end
  if ready() then return end
  if hosts then
   if mmdhl.RequestSharedRig then mmdhl.RequestSharedRig(key,ready) if armsKey~='' then mmdhl.RequestSharedRig(armsKey,ready) end end
   return
  end
  local rig,arms=noted(key,armsKey,net.ReadString())
  if not rig then return end
  for _,k in ipairs({key,armsKey}) do if k~='' then awaited[k]=awaited[k] or {} awaited[k][key]=ready end end
  publish(rig,arms,true)
 end)
 -- The hands of the player model a guest wears themselves: nobody else's are ever drawn, so nobody else's are fetched.
 timer.Create('MMDHL.OwnHands',1,0,function()
  -- (The host has them all: there the timer ends itself.)
  if mmdhl.HostsServer() then timer.Remove('MMDHL.OwnHands') return end
  local me=LocalPlayer() if not mmdhl.RequestSharedRig or not IsValid(me) then return end
  local key=me:GetNW2String('MMDHLArms','')
  if key~='' and not mmdhl.InCache('rigs/'..key..'/carrier.gma') then mmdhl.RequestSharedRig(key,nil,me) end
 end)
 -- NPC and player-model list entries hold translated names; renew them before the spawn menu is
 -- rebuilt, without readying (loading) characters nobody uses.
 hook.Add('MMDHL.LanguageChanged','MMDHL.Actors',function() mmdhl.RepublishActors() end)
if CLIENT then hook.Add('MMDHL.NamesTranslated','MMDHL.Actors',function() mmdhl.RepublishActors() end) end
 hook.Add('CreateClientsideRagdoll','MMDHL.ClientCorpse',function(source,corpse)
  if not mmdhl.IsMMD(source) or not IsValid(corpse) then return end
  corpse.MMDHLLocalAsset=mmdhl.GetAsset(source) corpse.MMDHLLocalRigKey=source:GetNW2String('MMDHLRig') corpse.MMDHLLocalRig=mmdhl.GetRig(source) corpse.MMDHLCorpse=true
  if mmdhl.RegisterClientRagdoll then mmdhl.RegisterClientRagdoll(corpse) end
  corpse.MMDHLFormerGeneration=source:GetNW2Int('MMDHLGeneration',0)
  corpse.MMDHLFormerActor=source
  mmdhl.ApplyMaterialState(corpse,mmdhl.CaptureMaterialState(source))
  local values,scale=inheritedFace(source)
  corpse.MMDHLLocalMorphs=values
  for i,m in ipairs(mmdhl.GetMorphs(source)) do if m.native>=0 then corpse:SetFlexWeight(m.native,values[i]) end end
  corpse:SetFlexScale(scale) corpse:SetColor(source:GetColor()) corpse:SetMaterial(source:GetMaterial())
  if mmdhl.TransferPresentation then mmdhl.TransferPresentation(source,corpse) end
 end)
end
-- R13-A (ADR 0099): saved NPC and player-model characters load when they are first used.
-- A map publishes their NPC-tab and player-model entries from validated metadata; a character's
-- carrier is mounted and its model precached (which loads its textures) right before its first
-- real use. The most recently used characters stay ready at map start, as many as the computer's
-- memory profile keeps: native-loader/status.json, activation.memory.warm_characters and warm_mib
-- (the loader writes them; with neither, none is kept). Two server ConVars override them for tests.
local R=mmdhl.readiness or {}
mmdhl.readiness=R
local function validId(id) return isstring(id) and #id==64 and not id:find('[^0-9a-f]') end
local function validKey(key) return isstring(key) and (#key==32 or #key==64) and not key:find('[^0-9a-f]') end
-- DATA path of a rig's material archive (rig.materialGma is a game path under data/).
function R.ArchivePath(rig)
 local path=istable(rig) and isstring(rig.materialGma) and rig.materialGma:match('^data/(mmd_hotloader/.+%.gma)$')
 if path then return path end
 if istable(rig) and validId(rig.asset) then return 'mmd_hotloader/assets/'..rig.asset..'/materials-v5.gma' end
end
if CLIENT then
 local function iconPath(model) return 'spawnicons/'..model:gsub('%.mdl$','')..'.png' end
 -- A carrier has no visible mesh: the engine's icon of one is an empty 64x64 image (215 bytes in
 -- the field's cache), and drawing it loads the model and its textures.
 local BlankIcon=512
 -- How a menu shows a model's icon: 'model' (the engine draws it, as for any other model), 'image'
 -- (a real icon the engine cached earlier) or 'name' (the character's name from its metadata).
 function R.IconMode(model)
  if not isstring(model) or not mmdhl.IsCarrierModel or not mmdhl.IsCarrierModel(model) then return 'model' end
  local size=file.Size('materials/'..iconPath(model),'GAME')
  if isnumber(size) and size>BlankIcon then return 'image' end
  return 'name'
 end
 local function placeholder(icon,model,mode)
  if IsValid(icon.MMDHLPlaceholder) then icon.MMDHLPlaceholder:Remove() end
  local panel=vgui.Create(mode=='image' and 'DImage' or 'DLabel',icon)
  panel:Dock(FILL) panel:SetMouseInputEnabled(false) panel:SetKeyboardInputEnabled(false)
  if mode=='image' then panel:SetImage(iconPath(model))
  else
   local rig=mmdhl.RigBriefForModel(model)
   local name=rig and rig.name or model:match('([^/]+)%.mdl$') or model
   if rig and mmdhl.names and mmdhl.names.Both then name=mmdhl.names.Both(name,rig.asset) end
   panel:SetText(name) panel:SetWrap(true) panel:SetContentAlignment(5) panel:SetFont('DermaDefault')
   panel:SetTextColor(Color(235,240,248))
   panel.Paint=function(_,w,h) draw.RoundedBox(4,2,2,w-4,h-4,Color(52,64,82,230)) end
  end
  icon.MMDHLPlaceholder=panel
 end
 R.Placeholder=placeholder
 -- SpawnIcon (Sandbox's Player Model window, spawnlists, model pickers) draws an uncached icon by
 -- loading the model. A character's icon is its cached image or its name instead: the menu never
 -- loads the model of a character nobody uses.
 function R.InstallIcons()
  local icon=vgui and vgui.GetControlTable and vgui.GetControlTable('SpawnIcon')
  if not icon or icon.MMDHLLazyIcon then return end
  icon.MMDHLLazyIcon=true
  local setModel=icon.SetModel
  icon.SetModel=function(self,mdl,skin,bodygroups)
   local mode=R.IconMode(mdl)
   if mode=='model' then
    if IsValid(self.MMDHLPlaceholder) then self.MMDHLPlaceholder:Remove() end
    return setModel(self,mdl,skin,bodygroups)
   end
   -- What SpawnIcon.SetModel keeps, without ModelImage:SetModel, which loads the model.
   self:SetModelName(mdl) self:SetSkinID(skin or 0)
   if tostring(bodygroups):len()~=9 then bodygroups='000000000' end
   self.m_strBodyGroups=bodygroups
   self:SetTooltip(mdl)
   placeholder(self,mdl,mode)
  end
 end
 R.InstallIcons()
 timer.Simple(0,R.InstallIcons)
 hook.Add('InitPostEntity','MMDHL.LazyIcons',R.InstallIcons)
 -- A client-side model of a character (a model panel's preview, another addon's prop) is a real
 -- use: its carrier is mounted first, as the server mounts it before SetModel.
 if not mmdhl.LazyClientModels then
  mmdhl.LazyClientModels=true
  local function mounted(create)
   return function(model,...)
    if isstring(model) and mmdhl.IsCarrierModel and mmdhl.IsCarrierModel(model) and mmdhl.EnsureModel then
     -- (A server's character that is not on this computer: a menu shows them, so they are fetched.)
     local entry=mmdhl.actorRegistrations[model:lower()]
     if not (entry and entry.rig.absent) then mmdhl.EnsureModel(model)
     elseif mmdhl.ShowSharedRig and vgui.CursorVisible() then mmdhl.ShowSharedRig(entry.rig.key)
     elseif mmdhl.RequestSharedRig then mmdhl.RequestSharedRig(entry.rig.key) end
    end
    return create(model,...)
   end
  end
  for _,name in ipairs({'ClientsideModel','ClientsideRagdoll'}) do
   if isfunction(_G[name]) then _G[name]=mounted(_G[name]) end
  end
  if istable(ents) and isfunction(ents.CreateClientProp) then ents.CreateClientProp=mounted(ents.CreateClientProp) end
 end
 function R.Describe()
  local lazy,ready=0,0
  for _,entry in pairs(mmdhl.actorRegistrations or {}) do if entry.lazy then lazy=lazy+1 else ready=ready+1 end end
  return {realm='client',lazyEntries=lazy,readyEntries=ready,presented=table.Count(mmdhl.assets or {})}
 end
 return
end
-- Server: the budget, the record of use and the ready set.
local warmCharacters=CreateConVar('mmdhl_warm_characters','-1',FCVAR_NONE,
 'Saved characters kept ready at map start; -1 follows the memory profile in native-loader/status.json (for tests)',-1,256)
local warmMiB=CreateConVar('mmdhl_warm_mib','-1',FCVAR_NONE,
 'Most MiB of material archives kept ready at map start; -1 follows the memory profile (for tests)',-1,1048576)
local function whole(v) return isnumber(v) and v==v and v>=0 and v<math.huge and math.floor(v) or nil end
-- The loader's memory profile for this session, or nil: no file, no activation.memory.
function R.Profile()
 -- A disabled RTX install may leave the last session's profile on disk.
 if mmdhl.Standalone then return nil end
 local raw=file.Read('native-loader/status.json','DATA')
 local status=raw and util.JSONToTable(raw)
 local memory=istable(status) and istable(status.activation) and status.activation.memory
 return istable(memory) and memory or nil
end
-- How many characters stay ready, and how many MiB of their material archives at most.
function R.Budget()
 local memory=R.Profile()
 local characters,mib,source=0,math.huge,'none'
 if memory then
  local count=whole(memory.warm_characters)
  if count then characters=count mib=whole(memory.warm_mib) or math.huge source='status' end
 end
 if warmCharacters:GetInt()>=0 then characters=warmCharacters:GetInt() source=source=='status' and 'status+convar' or 'convar' end
 if warmMiB:GetInt()>=0 then mib=warmMiB:GetInt() if source=='none' then source='convar' elseif source=='status' then source='status+convar' end end
 return {characters=math.min(characters,256),mib=mib,source=source,profile=memory and memory.profile or nil}
end
-- Use times, newest first: mmd_hotloader/recent.json, [asset, unix time] pairs (GMod's JSON reader
-- turns number-like object keys into numbers, so ids are values).
local RecentFile,MaxRecent='mmd_hotloader/recent.json',512
local recent,recentRead={},false
local function loadRecent()
 if recentRead then return recent end
 recentRead=true
 local data=util.JSONToTable(file.Read(RecentFile,'DATA') or '')
 if istable(data) and data.version==1 and istable(data.uses) then
  for _,pair in ipairs(data.uses) do
   local time=istable(pair) and whole(pair[2])
   if istable(pair) and validId(pair[1]) and time and time>0 then recent[pair[1]]=math.max(recent[pair[1]] or 0,time) end
  end
 end
 return recent
end
local function saveRecent()
 local list={} for id,time in pairs(loadRecent()) do list[#list+1]={id,time} end
 table.sort(list,function(a,b) if a[2]~=b[2] then return a[2]>b[2] end return a[1]<b[1] end)
 for i=#list,MaxRecent+1,-1 do list[i]=nil end
 file.CreateDir('mmd_hotloader')
 file.Write(RecentFile,util.TableToJSON({version=1,uses=list}))
end
R.SaveRecent=saveRecent
-- A character was used: spawned (any role), given to an entity or a player, restored or pasted.
function R.Use(id)
 if not validId(id) then return end
 id=mmdhl.workshop and mmdhl.workshop.Replacement(id) or id
 local r=loadRecent() local now=os.time()
 if r[id]==now then return end
 r[id]=now
 timer.Create('MMDHL.RecentUse',2,1,saveRecent)
end
function R.ReplaceUse(old,id)
 local r=loadRecent()
 if r[old] then r[id]=math.max(r[id] or 0,r[old]) r[old]=nil saveRecent() end
end
function mmdhl.NoteActorUse(id) R.Use(id) end
hook.Add('ShutDown','MMDHL.RecentUse',function() if timer.Exists('MMDHL.RecentUse') then timer.Remove('MMDHL.RecentUse') saveRecent() end end)
hook.Add('MMDHL.AssetForgotten','MMDHL.RecentUse',function(id)
 local w=mmdhl.workshop
 if w and ((w.candidates and w.candidates[id]) or w.Replacement(id)) then return end
 local r=loadRecent() if r[id] then r[id]=nil timer.Create('MMDHL.RecentUse',2,1,saveRecent) end
end)
-- The last use of a character: its record, else (characters used before this record existed) the
-- time the native module last prepared one of its carriers (it rewrites names/rigs/<key>.json).
function R.LastUse(id,rigs)
 local time=loadRecent()[id] or 0
 for _,rig in ipairs(rigs or {}) do
  if istable(rig) and validKey(rig.key) then time=math.max(time,whole(file.Time('mmd_hotloader/names/rigs/'..rig.key:sub(1,16)..'.json','DATA')) or 0) end
 end
 return time
end
-- The characters to keep ready: newest use first, at most budget.characters of them and
-- budget.mib MiB of material archives in all (a character too large for what is left is passed
-- over for an older one that fits). A character never used is not kept.
function R.Choose(entries,budget)
 local byAsset,order={},{}
 for _,entry in ipairs(entries) do
  local id=entry.rig.asset local item=byAsset[id]
  if not item then
   local path=R.ArchivePath(entry.rig)
   item={id=id,rigs={},bytes=math.max(0,path and file.Size(path,'DATA') or 0)}
   byAsset[id]=item order[#order+1]=item
  end
  item.rigs[#item.rigs+1]=entry.rig
  if entry.arms then item.rigs[#item.rigs+1]=entry.arms end
 end
 for _,item in ipairs(order) do item.used=R.LastUse(item.id,item.rigs) item.rigs=nil end
 table.sort(order,function(a,b) if a.used~=b.used then return a.used>b.used end return a.id<b.id end)
 local chosen,count,total,limit={},0,0,budget.mib*1048576
 for _,item in ipairs(order) do
  if count>=budget.characters then break end
  if item.used>0 and total+item.bytes<=limit then chosen[item.id]=true count=count+1 total=total+item.bytes end
 end
 return chosen,total,order
end
-- When the chosen characters are made ready. A dedicated server has nobody waiting at a map's start and makes them
-- ready at once (ADR 0099). A game a player hosts (single-player, a listen server) makes none ready ahead (ADR 0326,
-- the user's choice of 2026-12-03). Making one ready loads its material archive's textures on the main thread, and
-- those archives hold uncompressed textures: in the user's game ten characters took 0.15-0.8 s each. Made ready while
-- the map ran (ADR 0238: one every 3 s after the host's catalog request) they froze the game every 3 s through its first
-- half-minute; made ready in the map's load they made every load seconds longer. There every saved character is
-- published from metadata and loads at its first use, as all the others do. R.Hosted() tells which game this is.
function R.Hosted() return not (isfunction(game.IsDedicated) and game.IsDedicated()) end
local function profileName(budget)
 return budget.profile and tostring(budget.profile) or (budget.source=='none' and 'absent' or budget.source)
end
-- Map start: every saved NPC and player-model entry is published; on a dedicated server the chosen ones are made ready
-- (mounted, precached) now, the others when first used. entries: {rig=,arms=} with loadable rigs.
function mmdhl.RestoreActors(entries)
 local budget=R.Budget()
 local hosted=R.Hosted()
 local chosen,bytes={},0
 if not hosted then chosen,bytes=R.Choose(entries,budget) end
 local ready,lazy,failed=0,0,0
 for _,entry in ipairs(entries) do
  if chosen[entry.rig.asset] then
   if mmdhl.RegisterActor(entry.rig,entry.arms) then ready=ready+1 else failed=failed+1 end
  elseif mmdhl.PublishActorEntry(entry.rig,entry.arms) then lazy=lazy+1
  else failed=failed+1 end
 end
 R.state={budget=budget,chosen=table.GetKeys(chosen),readyEntries=ready,lazyEntries=lazy,failed=failed,archiveBytes=bytes,hosted=hosted}
 if #entries>0 then
  local readyText=hosted and string.format('none made ready ahead in a game this computer hosts (memory profile %s)',profileName(budget))
   or string.format('%d entries ready (%d characters, %.1f GiB of material archives; memory profile %s)',ready,table.Count(chosen),bytes/1073741824,profileName(budget))
  MsgN(string.format('[Model Hotloader] Saved characters: %s, %d load when first used%s.',
   readyText,lazy,failed>0 and (', '..failed..' unavailable') or ''))
 end
 return R.state
end
-- A test (or the server's owner) changed the override: make newly chosen characters ready now, on a dedicated server
-- (a game a player hosts makes none ready ahead). Characters already loaded stay loaded until the map changes.
function R.Apply()
 if R.Hosted() then return end
 local entries,seen={},{}
 for _,entry in pairs(mmdhl.actorRegistrations or {}) do
  if not seen[entry.rig.key] then seen[entry.rig.key]=true entries[#entries+1]={rig=entry.rig,arms=entry.arms} end
 end
 local chosen=R.Choose(entries,R.Budget())
 for model,entry in pairs(mmdhl.actorRegistrations or {}) do
  if entry.lazy and chosen[entry.rig.asset] then mmdhl.PrepareRegisteredActor(model) end
 end
end
cvars.AddChangeCallback('mmdhl_warm_characters',function() R.Apply() end,'MMDHL.Readiness')
cvars.AddChangeCallback('mmdhl_warm_mib',function() R.Apply() end,'MMDHL.Readiness')
function R.Describe()
 local lazy,ready=0,0
 for _,entry in pairs(mmdhl.actorRegistrations or {}) do if entry.lazy then lazy=lazy+1 else ready=ready+1 end end
 local state=R.state or {}
 return {realm='server',budget=R.Budget(),chosen=state.chosen,lazyEntries=lazy,readyEntries=ready,
  restoredReady=state.readyEntries,restoredLazy=state.lazyEntries,failed=state.failed,archiveBytes=state.archiveBytes,
  hosted=state.hosted}
end
