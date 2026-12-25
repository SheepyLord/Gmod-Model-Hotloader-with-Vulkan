-- Integrate with Source entities and the existing Sandbox factories. Native
-- handles, render proxies and worker state never belong in a dupe/save.
local native=mmdhl.native
local L=mmdhl.L
local function carrierPath(path)
 return isstring(path) and path:lower():match('^models/mmd/[a-f0-9]+/[^/]+%.mdl$')~=nil
end
mmdhl.IsCarrierModel=carrierPath
local function available(rig)
 if not rig or not mmdhl.IsLoadableRig(rig) then return nil,L'persistence.error.carrier_outdated' end
 if SERVER and not mmdhl.CanUseAsset(nil,rig.asset) then
  if not mmdhl.RestoreWorkshopCarrier then return nil,L'persistence.error.asset_not_approved' end
  local new,err=mmdhl.RestoreWorkshopCarrier(rig) if not new then return nil,err end
  rig=new
 end
 if rig.materialGma and not mmdhl.MountPackage(rig.materialGma) then return nil,L'persistence.error.mount_materials' end
 if not mmdhl.MountPackage('data/mmd_hotloader/rigs/'..rig.key..'/carrier.gma',rig.model) then return nil,L'persistence.error.mount_carrier' end
 return rig
end
function mmdhl.EnsureModel(model)
 if not carrierPath(model) then return end
 return available(mmdhl.GetRigForModel(model:lower()))
end
if CLIENT then
 -- Model previews created by tools still get real metadata/material interfaces.
 -- Networked actors wait for the authoritative server identity in instances.lua.
 return
end

local function stateFrom(data)
 return istable(data) and istable(data.EntityMods) and data.EntityMods.MMDHLNative or nil
end
-- A saved or pasted state comes from a file anyone can edit. Its whole schema is checked, and
-- only a clean copy is used, before the entity is touched: a wrong type part way through would
-- leave it half rebound (attached, without its look).
local function finite(v) return isnumber(v) and v==v and v~=math.huge and v~=-math.huge end
local function whole(v,low,high) return finite(v) and v%1==0 and v>=low and v<=high end
local function text(v,bytes) return v==nil or (isstring(v) and #v<=bytes) end
local MaxIndex=1048576
-- Data only (text, finite numbers, booleans, vectors, angles and tables of them), bounded.
local function plainCopy(value,depth,budget)
 local kind=type(value)
 if kind=='string' or kind=='boolean' then return value end
 if kind=='number' then return finite(value) and value or nil end
 if isvector(value) then return finite(value.x) and finite(value.y) and finite(value.z) and Vector(value) or nil end
 if isangle(value) then return finite(value.p) and finite(value.y) and finite(value.r) and Angle(value) or nil end
 if kind~='table' or depth>8 then return nil end
 local out={}
 for k,v in pairs(value) do
  budget.n=budget.n+1 if budget.n>50000 or (not isstring(k) and not finite(k)) then return nil end
  local copy=plainCopy(v,depth+1,budget) if copy==nil then return nil end
  out[k]=copy
 end
 return out
end
function mmdhl.CleanNativeState(state)
 local invalid=L'persistence.error.invalid_state'
 if not istable(state) or not isstring(state.asset) or #state.asset~=64 or state.asset:find('[^0-9a-f]') then return nil,invalid end
 if not text(state.rigKey,64) or not text(state.model,260) or not text(state.eyeDriver,32) or (state.version~=nil and not finite(state.version)) then return nil,invalid end
 local out={version=state.version,asset=state.asset,rigKey=state.rigKey,model=state.model,eyeDriver=state.eyeDriver}
 if state.options~=nil then
  local options=istable(state.options) and plainCopy(state.options,1,{n=0})
  -- What binding itself reads from them (AttachNative, BindEntity) has its type.
  if not options or not text(options.secondaryBackend,32) or not text(options.role,32) or not text(options.gender,16) or (options.hostile~=nil and not isbool(options.hostile)) then return nil,invalid end
  out.options=options
 end
 -- Morph and bone counts have no import limit (PMX imports only warn past 16,384): these bounds
 -- only refuse what no model has.
 if state.morphs~=nil then
  if not istable(state.morphs) or #state.morphs>MaxIndex then return nil,invalid end
  local morphs={} for i,v in pairs(state.morphs) do if not whole(i,1,#state.morphs) or not finite(v) then return nil,invalid end morphs[i]=v end
  out.morphs=morphs
 end
 if state.scale~=nil then if not finite(state.scale) then return nil,invalid end out.scale=state.scale end
 if state.manual~=nil then
  if not istable(state.manual) then return nil,invalid end
  local manual,count={},0
  for i,pose in pairs(state.manual) do
   local index=tonumber(i) count=count+1
   local copy=istable(pose) and plainCopy(pose,1,{n=0})
   if count>MaxIndex or not whole(index,1,MaxIndex) or not copy then return nil,invalid end
   manual[index]=copy
  end
  out.manual=manual
 end
 if state.eyeTarget~=nil then
  local eye=state.eyeTarget if not isvector(eye) or not (finite(eye.x) and finite(eye.y) and finite(eye.z)) then return nil,invalid end
  out.eyeTarget=Vector(eye)
 end
 if state.eyeWorld~=nil then if not isbool(state.eyeWorld) then return nil,invalid end out.eyeWorld=state.eyeWorld end
 if state.materials~=nil then
  local m=state.materials
  if not istable(m) or (m.overrides~=nil and not istable(m.overrides)) or (m.groups~=nil and not istable(m.groups)) then return nil,invalid end
  local overrides,groups={},{}
  for k,v in pairs(m.overrides or {}) do if not (isstring(k) or finite(k)) or not isstring(v) or #v>260 then return nil,invalid end overrides[k]=v end
  for k,v in pairs(m.groups or {}) do if not (isstring(k) or finite(k)) or not whole(v,0,1) then return nil,invalid end groups[k]=v end
  out.materials={version=finite(m.version) and m.version or nil,overrides=overrides,groups=groups}
 end
 return out
end
local function optionsFor(rig,state)
 -- The manifest among saved options, 350 KB of tables, is replaced below: it is not copied for that.
 local given=state and state.options or {} local manifest=given.rigManifest given.rigManifest=nil
 local o=table.Copy(given) given.rigManifest=manifest
 o.backend='source' o.role=rig.role or 'ragdoll' o.scale=rig.scale*.0254 o.scaleMultiplier=nil o.height=nil
 o.mass=rig.mass o.rigManifest=rig
 return o
end
mmdhl.restoreVariants=mmdhl.restoreVariants or {}
local variants=mmdhl.restoreVariants
hook.Add('MMDHL.AssetForgotten','MMDHL.RestoreVariants',function(id)
 for key,rig in pairs(variants) do if rig.asset==id then variants[key]=nil end end
end)
local function rigForClass(rig,class,state)
 local role=class=='npc_citizen' and 'citizen' or class=='npc_combine_s' and 'combine'
 if not role or rig.role==role then return rig,optionsFor(rig,state) end
 -- A ragdoll carrier keeps the PMX bind facing -X (its packs are there for
 -- animation tools); an NPC needs its actor variant's Source reference facing
 -- and profile. Convert the model before the caller's NPC:Spawn(), retaining its real class.
 local gender=(state and state.options and state.options.gender) or
  (rig.animation and rig.animation.profile:find('_male$') and 'male') or 'female'
 local key=rig.key..':'..role..':'..gender
 local converted=variants[key]
 if converted and (not mmdhl.InCache('rigs/'..converted.key..'/rig.json') or not available(converted)) then variants[key]=nil converted=nil end
 local o=optionsFor(rig,state) o.role=role o.gender=gender o.rigManifest=nil
 -- A new fit takes the server's current bone pins, not those a save or dupe carries.
 o.boneMap=mmdhl.SavedBoneMap and mmdhl.SavedBoneMap(rig.asset) or nil
 if not converted then
  local err o,err=mmdhl.ActorOptions(o) if not o then return nil,err end
  local raw,e=native.PrepareCarrier(rig.asset,util.TableToJSON(o))
  -- A physics profile this server cannot build must not lose the character: keep its shapes, drop the rest.
  local P=mmdhl.physics
  if not raw and P and P.HasPhysicsEdits and P.HasPhysicsEdits(o) then
   o=P.WithoutPhysics(o) raw,e=native.PrepareCarrier(rig.asset,util.TableToJSON(o))
   if raw then MsgN('[Model Hotloader restore] '..mmdhl.Localize(L'physics_editor.notice.dupe_physics_dropped')) end
  end
  if not raw then return nil,e end
  converted=util.JSONToTable(raw)
  if not mmdhl.RememberRig(converted) then return nil,L'persistence.error.carrier_outdated' end
  local mounted,error=available(converted) if not mounted then return nil,error end
  variants[key]=converted
  mmdhl.RegisterActor(converted) mmdhl.PublishRig(converted)
 end
 o.rigManifest=converted
 return converted,o
end
function mmdhl.CaptureNativeState(ent)
 local rig=mmdhl.GetRig(ent) if not rig then return end
 local weights={} for i in ipairs(rig.morphs) do weights[i]=mmdhl.GetMorphWeight(ent,i-1) end
 local options=optionsFor(rig,{options=ent.MMDOptions})
 options.rigManifest=nil options.animationReference=nil options.position=nil options.angles=nil
 local eye=ent.MMDEyeTarget
 local worldTarget=not ent:IsRagdoll() and ent:GetClass()~='mmdhl_ragdoll'
 if worldTarget and eye and eye~=vector_origin then eye=ent:WorldToLocal(eye) end
 return {version=4,asset=rig.asset,rigKey=rig.key,model=rig.model,options=options,
  morphs=weights,scale=ent:GetFlexScale(),manual=table.Copy(ent.MMDHLManual or {}),
  eyeTarget=eye,eyeWorld=worldTarget,eyeDriver=ent.MMDHLEyeDriver,
  materials=mmdhl.CaptureMaterialState(ent)}
end
function mmdhl.StoreNativeState(ent)
 local state=mmdhl.CaptureNativeState(ent) if not state then return end
 -- StoreEntityModifier merges tables; clearing first is essential when a
 -- material override, hidden part, manual pose or eye target has been reset.
 duplicator.ClearEntityModifier(ent,'MMDHLNative')
 duplicator.StoreEntityModifier(ent,'MMDHLNative',state)
 return state
end
local function applyAppearance(ent,state)
 if not state then return end
 ent:SetFlexScale(state.scale or 1)
 if state.morphs then mmdhl.SetMorphWeights(ent,table.Copy(state.morphs)) end
 if state.materials then mmdhl.ApplyMaterialState(ent,state.materials) end
 if next(state.manual or {}) then
  local generation=ent:GetNW2Int('MMDHLGeneration',0)
  mmdhl.LoadAsset(mmdhl.GetAsset(ent),function(info)
   if not info or not IsValid(ent) or ent:GetNW2Int('MMDHLGeneration',0)~=generation then return end
   for i,pose in pairs(state.manual) do mmdhl.SetManualBonePose(ent,tonumber(i)-1,pose) end
   mmdhl.StoreNativeState(ent)
  end)
 end
 if state.eyeTarget then
  local eye=state.eyeTarget
  local world=not ent:IsRagdoll() and ent:GetClass()~='mmdhl_ragdoll'
  if eye~=vector_origin then
   if state.eyeWorld then eye=ent:LocalToWorld(eye) end
   if state.eyeWorld~=nil and state.eyeWorld~=world then
    local at=ent:GetAttachment(ent:LookupAttachment('eyes'))
    if at then
     if world then eye=LocalToWorld(eye,angle_zero,at.Pos,at.Ang)
     else eye=WorldToLocal(eye,angle_zero,at.Pos,at.Ang) end
    end
   end
  end
  if state.eyeDriver~='bones' then ent:SetEyeTarget(eye) else ent.MMDEyeTarget=eye ent.MMDHLEyeDriver='bones' end
 end
end
function mmdhl.BindEntity(ent,state)
 if not IsValid(ent) then return false end
 if state~=nil then local clean,why=mmdhl.CleanNativeState(state) if not clean then return false,why end state=clean end
 local rig,err=mmdhl.EnsureModel(ent:GetModel()) if not rig then return false,err end
 if rig.role=='arms' or ent:GetClass()=='gmod_hands' or ent:GetClass()=='viewmodel' then
  ent.MMDHLHands=true
  for _,key in ipairs({'MMDHLAsset','MMDHLRig','MMDHLRole'}) do ent:SetNW2String(key,'') end
  return true -- Native c_arms rendering; no world renderer or secondary world.
 end
 if state and state.asset~=rig.asset and not (mmdhl.WorkshopRestoreTarget and mmdhl.WorkshopRestoreTarget(state.asset)==rig.asset) then return false,L'persistence.error.appearance_mismatch' end
 if ent:GetNW2String('MMDHLRig','')~=rig.key then
  local result,error=mmdhl.AttachNative(ent,rig.asset,optionsFor(rig,state))
  if not result then return false,error end
 end
 ent:SetNW2Int('MMDHLNativeBodyCount',ent:GetPhysicsObjectCount())
 local role=ent:IsRagdoll() and 'ragdoll' or rig.role
 ent:SetNW2String('MMDHLRole',role or 'ragdoll')
 applyAppearance(ent,state)
 -- Restored hostile NPCs are ordinary citizens to the engine; re-apply their side.
 local hostile=(state and state.options and state.options.hostile) or (ent.MMDOptions and ent.MMDOptions.hostile)
 if hostile and ent:GetClass()=='npc_citizen' and not ent.MMDHLHostile and mmdhl.MakeHostileCitizen then mmdhl.MakeHostileCitizen(ent) end
 mmdhl.StoreNativeState(ent)
 return true
end

local function report(ent,err)
 if err and ent.MMDHLBindingError~=err then ent.MMDHLBindingError=err ErrorNoHalt('[Model Hotloader restore] '..mmdhl.Localize(tostring(err))..'\n') end
end
local binding=setmetatable({},{__mode='k'})
local function afterSpawn(ent,state)
 -- A spawn sets the model twice: once is enough, as long as nothing else is asked for in between.
 if state==nil and binding[ent] then return end
 binding[ent]=state==nil or nil
 timer.Simple(0,function()
  binding[ent]=nil
  -- (The hidden physics of a model that wears a character, 18 entities with its name, are no characters: mmdhl.IsMMD.)
  if not IsValid(ent) or ent:GetClass()=='phys_bone_follower' or not carrierPath(ent:GetModel()) then return end
  local ok,err=mmdhl.BindEntity(ent,state) if not ok then report(ent,err) end
 end)
end
-- Keep the server's no-draw intent even when a client addon changes its local
-- flag. Source stops transmitting no-draw entities; dormancy is also checked
-- clientside, so a stale proxy cannot continue drawing while it is absent.
-- Only the server (or a client-only entity's own client) records the intent: a
-- client addon's local hide, such as distance culling, must not look like it.
if not mmdhl.PersistentSetNoDraw then
 local meta=FindMetaTable('Entity') local original=meta.SetNoDraw
 mmdhl.PersistentSetNoDraw=original
 meta.SetNoDraw=function(ent,hidden,...)
  if (SERVER or ent:EntIndex()<0) and (carrierPath(ent:GetModel()) or mmdhl.IsMMD(ent)) then ent:SetNW2Bool('MMDHLNoDraw',hidden==true) end
  return original(ent,hidden,...)
 end
end
-- Bind model-only copies/replacements as well as explicit importer spawns.
-- Mount before SetModel: a late entity modifier cannot fix missing physics.
if not mmdhl.PersistentSetModel then
 local meta=FindMetaTable('Entity') local original=meta.SetModel
 mmdhl.PersistentSetModel=original
 meta.SetModel=function(ent,path,...)
  if not carrierPath(path) then return original(ent,path,...) end
  local rig,err=mmdhl.EnsureModel(path)
  if not rig then report(ent,err) return original(ent,path,...) end
  local converted,options=rigForClass(rig,ent:GetClass())
  if not converted then report(ent,options) return original(ent,path,...) end
  -- A saved NPC or player-model entry published from metadata (the NPC tab, the player's model,
  -- a save, a dupe, a tool) loads here, right before its first use (ADR 0099).
  if mmdhl.PrepareRegisteredActor and mmdhl.PrepareRegisteredActor(converted.model)==false then report(ent,L'persistence.error.mount_carrier') end
  if mmdhl.NoteActorUse then mmdhl.NoteActorUse(converted.asset) end
  local result=original(ent,converted.model,...)
  afterSpawn(ent)
  return result
 end
end
-- A gamemode precaches the player's model before SetModel (Sandbox's player class), and addons
-- check models with util.IsValidModel: a character published from metadata is mounted first.
if not mmdhl.PersistentModelChecks then
 mmdhl.PersistentModelChecks=true
 for _,name in ipairs({'PrecacheModel','IsValidModel'}) do
  local check=util[name]
  util[name]=function(path,...)
   if carrierPath(path) and mmdhl.EnsureModel then local rig=mmdhl.EnsureModel(path) if rig then path=rig.model end end
   return check(path,...)
  end
 end
end
hook.Add('OnEntityCreated','MMDHL.BindCachedModel',function(ent)
 afterSpawn(ent)
end)

if not mmdhl.PersistenceDuplicator then
 mmdhl.PersistenceDuplicator=true
 local copy,create,generic=duplicator.CopyEntTable,duplicator.CreateEntityFromTable,duplicator.DoGeneric
 duplicator.CopyEntTable=function(ent,...)
  local data=copy(ent,...)
  if data and mmdhl.IsMMD(ent) then
   local state=mmdhl.StoreNativeState(ent)
   data.EntityMods=data.EntityMods or {} data.EntityMods.MMDHLNative=table.Copy(state)
   for k in pairs(data) do
    if isstring(k) and (k:sub(1,5)=='MMDHL' or k=='MMDOptions' or k=='MMDPose' or k=='MMDManipulation' or k=='MMDMorphs') then data[k]=nil end
   end
  end
  return data
 end
 duplicator.CreateEntityFromTable=function(p,data,...)
  if carrierPath(data.Model) then
   local rig,err=mmdhl.EnsureModel(data.Model)
   if not rig then error(mmdhl.Localize(err)) end
   if not mmdhl.CanUseAsset(p,rig.asset) then error(mmdhl.Localize(L'persistence.error.model_not_approved')) end
   if rig.model~=data.Model:lower() then data=table.Copy(data) data.Model=rig.model end
  end
  return create(p,data,...)
 end
 duplicator.DoGeneric=function(ent,data,...)
  if not data or not carrierPath(data.Model) then return generic(ent,data,...) end
  -- A refused copy leaves nothing behind: the entity the duplicator made for it this tick,
  -- never spawned once the error ends its paste, goes first.
  local function refuse(why) if IsValid(ent) and ent:GetCreationTime()>=CurTime() then ent:Remove() end error(mmdhl.Localize(why)) end
  local rig,err=mmdhl.EnsureModel(data.Model) if not rig then refuse(err) end
  local state=stateFrom(data)
  if state~=nil then local clean,why=mmdhl.CleanNativeState(state) if not clean then refuse(why) end state=clean end
  local converted,options=rigForClass(rig,ent:GetClass(),state) if not converted then refuse(options) end
  local values=table.Copy(data) values.Model=converted.model
  if ent:GetModel()~=converted.model then ent:SetModel(converted.model) end
  if ent:GetNW2String('MMDHLRig','')~=converted.key then
   local bound,bindError=mmdhl.AttachNative(ent,converted.asset,options)
   if not bound then refuse(bindError) end
  end
  -- Attach before the normal loader writes bodygroups/submaterials, including
  -- overflow slots. Bone indices and local finger frames remain stable.
  local result=generic(ent,values,...)
  applyAppearance(ent,state)
  afterSpawn(ent,state)
  return result
 end
end
duplicator.RegisterEntityModifier('MMDHLNative',function(p,ent,state)
 if not IsValid(ent) then return end
 local clean,why=mmdhl.CleanNativeState(state) if not clean then report(ent,why) return end
 if not mmdhl.CanUseAsset(p,clean.asset) and not (mmdhl.WorkshopRestoreTarget and mmdhl.WorkshopRestoreTarget(clean.asset)) then return end
 local ok,err=mmdhl.BindEntity(ent,clean) if not ok then report(ent,err) end
end)
