local native=mmdhl.native
local L=mmdhl.L
include('mmdhl/compat.lua')
util.AddNetworkString('mmdhl_action') util.AddNetworkString('mmdhl_notice')
util.AddNetworkString('mmdhl_spawn_status')
cleanup.Register('mmdhl')
local function notice(p,text) if IsValid(p) then net.Start('mmdhl_notice') net.WriteString(tostring(text)) net.Send(p) end end
-- A number a client sent, clamped to [low, high] on a grid of 1/per (NaN and infinities: nil). Nearby requests then
-- share one carrier instead of each making its own on disk (review finding 4).
local function quantized(value,per,low,high)
 value=tonumber(value)
 if not value or value~=value or value==math.huge or value==-math.huge then return nil end
 return math.min(high,math.max(low,math.floor(value*per+.5)/per))
end
mmdhl.QuantizedOption=quantized
-- One physics reset a second per player (review finding 20).
local function resetAllowed(p)
 if (p.MMDHLNextReset or 0)>CurTime() then return false end
 p.MMDHLNextReset=CurTime()+1 return true
end
local loading={}
local fitSequence=0
-- A map cleanup bumps this. Spawns still loading when it happens end with one
-- failure instead of creating entities (and undo entries) on the cleaned map.
mmdhl.cleanupGeneration=mmdhl.cleanupGeneration or 0
-- A character already seen on this map often has both the model and fit in memory. Check
-- each on the next tick, keeping the callbacks asynchronous. On a miss the worker is still
-- asked at most once per 50 ms. First appearances and multiplayer keep their usual timers.
local function poll(name,early,check)
 if early~=true or not game.SinglePlayer() then timer.Create(name,.05,0,check) return end
 local nextPoll
 timer.Create(name,.001,0,function()
  local now=CurTime()
  if nextPoll and now<nextPoll then return end
  nextPoll=now+.05
  check()
 end)
end
-- What a loaded model is described by: 5,000 values. Of those who wait for a model hardly one looks at them, so they are
-- decoded when somebody first does.
local function described(id)
 return setmetatable({},{__index=function(info,key)
  setmetatable(info,nil)
  for k,v in pairs(mmdhl.Decode(native.AssetInfo(id)) or {}) do info[k]=v end
  return info[key]
 end})
end
function mmdhl.LoadAsset(id,callback,early)
 local ok,err=native.RequestAsset(id) if not ok then callback(nil,err) return end
 if loading[id] then table.insert(loading[id],callback) return end
 loading[id]={callback} local started=SysTime()
 poll('mmdhl_asset_'..id,early,function()
  local info,e
  if native.AssetReady then info,e=native.AssetReady(id) info=info and described(id) or nil
  else info,e=mmdhl.Decode(native.AssetInfo(id)) end
  if info or e or SysTime()-started>60 then
   timer.Remove('mmdhl_asset_'..id) local callbacks=loading[id] loading[id]=nil
   for _,cb in ipairs(callbacks) do cb(info,e or (not info and L'server.error.asset_timeout')) end
  end
 end)
end
-- The model's saved collision corrections; physics_editor.lua replaces this with
-- the reader that also returns the saved mass and physics profile.
if not mmdhl.LoadSavedFit then
 function mmdhl.LoadSavedFit(id)
  local saved=util.JSONToTable(file.Read('mmd_hotloader/fit_overrides/'..id..'.json','DATA') or '')
  if not saved then return nil end
  if saved.version==3 and (saved.generator==14 or saved.generator==15 or saved.generator==18) then return {bodies=saved.bodies,scale=saved.scale,excludedMaterials=saved.excludedMaterials} end
  return nil,L'server.notice.old_fit_corrections'
 end
end
-- The bone window's pins for a model are server state in fit_overrides/<id>.json (saved
-- by admins): every new fit takes them from there, never from options an entity, a dupe
-- or a save carries. saved: the decoded file when the caller has read it (false: none).
function mmdhl.SavedBoneMap(id,saved)
 if not isstring(id) or #id~=64 or id:find('[^a-f0-9]') then return nil end
 if saved==nil then saved=util.JSONToTable(file.Read('mmd_hotloader/fit_overrides/'..id..'.json','DATA') or '') end
 if istable(saved) and istable(saved.boneMap) and next(saved.boneMap)~=nil then return saved.boneMap end
end
-- A spawn that waits for its fit and its pictures and is then made in parts. All about it is in one table that the functions
-- below are given and that is emptied at its end. LuaJIT keeps the first closures of a kind whose calls it has compiled until
-- the map ends, with all they reach, and a carrier's manifest is a megabyte of tables.
local function leave(job)
 local finish,failed=job.finish,job.failed
 timer.Remove(job.name) for key in pairs(job) do job[key]=nil end
 return finish,failed
end
local function ended(job)
 if not IsValid(job.p) then leave(job)(nil,L'server.error.player_disconnected') return true end
 if mmdhl.cleanupGeneration~=job.generation then leave(job)(nil,L'server.error.map_cleanup') return true end
end
-- What needs the game's thread once fit and pictures are there: the carrier's manifest, its files, and then the character.
local Parts={
 function(job)
  local rig,why=mmdhl.DecodeRig(native.PrepareCarrier(job.id,job.encoded))
  if rig then job.rig=rig return end
  local _,failed=leave(job) failed(why or L'server.error.native_ragdoll_failed')
 end,
 function(job) mmdhl.ReadyCarrier(job.rig) end,
 function(job)
  local p,id,opts,flags,rig=job.p,job.id,job.opts,job.flags,job.rig local finish,failed=leave(job)
  mmdhl.SpawnNative(p,id,opts,function(ent,reason)
   -- One that takes nobody's place may get its world a frame later on the clients (instances.lua): in a hosted game both would
   -- fall into this frame.
   if IsValid(ent) and not (flags and flags.replace) and not ent:IsPlayer() then ent:SetNW2Float('MMDHLFresh',CurTime()) end
   if IsValid(ent) then finish(ent) else failed(reason or L'server.error.native_ragdoll_failed') end
  end,flags,rig)
 end,
}
-- They do not add up to a frame that stands still: quick ones follow each other, after one that took its time the next frame
-- goes on. Behind a long frame the game runs several ticks in one, and RealTime tells them from the next frame's.
local PartTime=.002
local function make(job)
 if job.frame==RealTime() and SysTime()-job.rested<=.05 then return end
 job.frame=RealTime() local since=SysTime()
 repeat
  if ended(job) then return end
  local finish=job.finish job.part=(job.part or 0)+1
  local ok,e=xpcall(Parts[job.part],debug.traceback,job)
  if not ok then if job.name then leave(job) end ErrorNoHalt('[Model Hotloader spawn] '..mmdhl.Localize(e)..'\n') finish(nil,L('server.error.create_failed',{reason=e})) return end
 until not job.name or SysTime()-since>PartTime
 job.rested=job.name and SysTime()
end
local function look(job)
 if ended(job) then return end
 local ready,err=job.fitted
 if not ready then ready,err=native.RequestCarrierFit(job.id,job.encoded) end
 if ready==false and SysTime()-job.started<30 then return end
 job.fitted=ready
 if ready and not job.pictures() then return end -- pictures.lua
 if not ready then local _,failed=leave(job) if err then failed(err,true) else failed(L'server.error.fit_timeout') end return end
 make(job)
 if job.name then timer.Remove(job.name) timer.Create(job.name,.001,0,function() if job.name then make(job) end end) end
end
-- flags.replace: the ragdoll replaces an existing one (physics editor), which keeps its creator, undo and cleanup entries.
function mmdhl.Spawn(p,id,options,done,progress,flags)
 local available,why=mmdhl.FeatureAvailable('physics') if not available then if done then done(nil,mmdhl.ServerIssue('physics',why)) end return end
 options=mmdhl.WithSpawnDefaults(p,options)
 if not options.angles and options.position and IsValid(p) and options.role~='player' then
  options.angles={mmdhl.FacingPlayerAngles(p,Vector(unpack(options.position)),options.role or 'ragdoll'):Unpack()}
 end
 local completed,generation=false,mmdhl.cleanupGeneration
 local function finish(ent,err)
  if completed then return end completed=true
  if done then done(ent,err) elseif err then notice(p,err) end
 end
 local function cleaned() return mmdhl.cleanupGeneration~=generation end
 if not isstring(id) or #id~=64 or id:find('[^a-f0-9]') then finish(nil,L'server.error.invalid_model_id') return end
 -- The model's saved default (physics editor, collision editor) fills what the request leaves out.
 local savedPhysics,savedStyles=false,false
 if options.collisionOverrides==nil or options.physicsOverrides==nil or options.mass==nil then
  local saved,why=mmdhl.LoadSavedFit(id) if why then notice(p,why) end
  if saved then
   if options.collisionOverrides==nil and saved.bodies then
    options.collisionOverrides=saved.bodies options.collisionOverrideScale=saved.scale options.excludedMaterials=saved.excludedMaterials
    for _,o in pairs(saved.bodies) do if istable(o) and o.style~=nil and o.style~='fitted' then savedStyles=true end end
   end
   if options.physicsOverrides==nil and saved.physics then options.physicsOverrides=saved.physics options.physicsEditor=saved.editor and saved.editor.ui savedPhysics=true end
   if options.mass==nil and saved.mass then options.mass=saved.mass end
  end
 end
 -- Anatomical joint ranges (anatomy.lua, ADR 0299): the profile as it is while they are off.
 if mmdhl.anatomy and mmdhl.anatomy.SpawnPhysics then options.physicsOverrides=mmdhl.anatomy.SpawnPhysics(options) end
 -- Physical fingers (hands.lua): palm-sized hands for ragdolls spawned while they are on.
 if mmdhl.hands and mmdhl.hands.SpawnOptions then options=mmdhl.hands.SpawnOptions(options) end
 -- Bones assigned in the bone window (fitter pins; natives without them ignore the option),
 -- always the current ones: a respawn's copied options may carry older pins.
 options.boneMap=mmdhl.SavedBoneMap(id)
 if mmdhl.CanUseAsset and not mmdhl.CanUseAsset(p,id) then finish(nil,L'server.error.not_approved') return end
 if options.role=='combine' or options.hostile then options=mmdhl.HostileActorOptions(p,options) end
 local actorError options,actorError=mmdhl.ActorOptions(options) if not options then finish(nil,actorError) return end
 local known=game.SinglePlayer() and mmdhl.pictures.Ready(p,id)
 local pictures=mmdhl.pictures.Ask(p,id)
 mmdhl.LoadAsset(id,function(info,error)
  if cleaned() then finish(nil,L'server.error.map_cleanup') return end
  if not info then finish(nil,error) return end
  if not IsValid(p) then finish(nil,L'server.error.player_disconnected') return end
  if options.backend=='source' or (options.backend~='legacy' and GetConVar('mmdhl_native_carrier'):GetBool()) then
   if progress then progress(L'server.progress.preparing') end
   local function attempt(opts,retried)
    fitSequence=fitSequence+1
    -- A saved profile that no longer builds (an older module, a rejected shape) must not
    -- block the spawn: it is retried once without what the saved file added, and the player is told.
    -- fit: the native fitter's (English) reason. Only its verdicts on the skeleton (no bone
    -- for a body part, no height) reach players inside a token that says what it means; a
    -- rejected shape, mass or setting is said as it is. The physics editor (any flags,
    -- every operation) reads the raw reason itself.
    local function failed(reason,fit)
     if not retried and (savedPhysics or savedStyles) then
      local retry=table.Copy(opts)
      if savedPhysics then retry.physicsOverrides={} retry.physicsEditor=nil end
      if savedStyles then for _,o in pairs(retry.collisionOverrides or {}) do if istable(o) then o.style=nil end end end
      notice(p,L('physics_editor.notice.saved_failed',{reason=reason})) attempt(retry,true) return
     end
     local verdict=fit and not flags and tostring(reason):lower()
     verdict=verdict and (verdict:find('no bone',1,true) or verdict:find('landmark',1,true) or verdict:find('no height',1,true))
     finish(nil,verdict and L('server.error.fit_failed',{reason=reason}) or reason)
    end
    local job={name='mmdhl_fit_'..fitSequence,p=p,id=id,opts=opts,flags=flags,encoded=util.TableToJSON(opts),started=SysTime(),generation=generation,pictures=pictures,finish=finish,failed=failed}
    -- One that has been here before often has all of it at hand and goes on at once. Else it is looked at as usual.
    if known then look(job) end
    if job.name and not job.part then poll(job.name,false,function() if job.name then look(job) end end) end
   end
   attempt(options)

   return
  end
  local handle,err=native.CreateInstance(id,util.TableToJSON(options))
  if not handle then finish(nil,err) return end
  -- NULL near the networked-edict limit: the instance made for it goes again.
  local ent=ents.Create('mmdhl_ragdoll') if not IsValid(ent) then native.DestroyInstance(handle) finish(nil,L'server.error.native_ragdoll_failed') return end
  ent:SetAsset(id) ent:SetInstance(handle) ent:SetFrozen(options.frozen or false)
  ent.MMDOptions=table.Copy(options) ent:SetPos(Vector(unpack(options.position))) ent:Spawn() ent:SetCreator(p)
  gamemode.Call('PlayerSpawnedRagdoll',p,ent:GetModel(),ent)
  undo.Create('mmdhl.undo.ragdoll') undo.AddEntity(ent) undo.SetPlayer(p) undo.Finish()
  p:AddCleanup('mmdhl',ent) mmdhl.simulationEnabled=true
  finish(ent)
 end,known)
end
function mmdhl.EntityForInstance(id) for _,ent in ipairs(ents.FindByClass('mmdhl_ragdoll')) do if ent:GetInstance()==id then return ent end end end
net.Receive('mmdhl_action',function(_,p)
 local action=net.ReadString() local id=net.ReadString() local ent=Entity(net.ReadUInt(16)) local value=net.ReadString()
 if action=='spawn' then
  local settings=mmdhl.WithSpawnDefaults(p,util.JSONToTable(value) or {})
  local request=math.Clamp(math.floor(tonumber(settings.request) or 0),0,4294967295)
  local function reply(state,message,created)
   if not IsValid(p) then return end
   net.Start('mmdhl_spawn_status') net.WriteUInt(request,32) net.WriteString(state) net.WriteString(tostring(message or '')) net.WriteUInt(IsValid(created) and created:EntIndex() or 0,16) net.Send(p)
  end
  if not mmdhl.CanUseAsset(p,id) then reply('error',L'server.error.spawn_not_approved') return end
  if p.MMDHLSpawnPending then reply('error',L'server.error.spawn_pending') return end
  local role=({ragdoll=true,citizen=true,combine=true,player=true})[settings.role or 'ragdoll'] and (settings.role or 'ragdoll') or 'ragdoll'
  -- A player model makes a carrier on disk for each new size (review finding 4): on a server one every ten seconds
  -- per player (administrators: no wait), and the server's own rule is asked before any is made (the rig is nil here;
  -- it is asked again with the rig before the model is set).
  if role=='player' then
   if not game.SinglePlayer() and not p:IsAdmin() and (p.MMDHLNextPlayerModel or 0)>CurTime() then reply('error',L'server.error.spawn_pending') return end
   if hook.Run('MMDHLCanSetPlayerModel',p,id)==false then reply('error',L'actors.error.player_model_disallowed') return end
   p.MMDHLNextPlayerModel=CurTime()+10
  end
  local tr=p:GetEyeTrace()
  if role~='player' and (not tr.Hit or tr.HitSky or tr.StartSolid or tr.HitPos:DistToSqr(p:EyePos())>4096^2) then reply('error',L'server.error.spawn_aim') return end
  local pos=role=='player' and p:GetPos() or tr.HitPos+tr.HitNormal*3
  local weapon=mmdhl.NPCWeapon(p,role)
  if role~='player' and gamemode.Call(role=='ragdoll' and 'PlayerSpawnRagdoll' or 'PlayerSpawnNPC',p,role=='ragdoll' and id or mmdhl.ActorClass(role),weapon)==false then reply('error',L'server.error.spawn_forbidden') return end
  p.MMDHLSpawnPending=true reply('loading',L'server.progress.loading')
  mmdhl.Spawn(p,id,{role=role,weapon=weapon,gender=settings.gender,armsParts=settings.armsParts,bodygroups=mmdhl.CleanBodygroups(settings.bodygroups),position={pos.x,pos.y,pos.z},angles={mmdhl.FacingPlayerAngles(p,pos,role):Unpack()},backend='source',secondaryBackend=mmdhl.ValidSecondaryBackend(settings.secondaryBackend),frozen=settings.frozen==true,collisionFlags=mmdhl.ValidCollisionFlags(settings.collisionFlags) or mmdhl.CollideDefault,mass=role~='player' and quantized(settings.mass,1,1,500) or nil,scaleMultiplier=quantized(settings.scaleMultiplier,20,.1,4) or 1},function(created,err)
   if IsValid(p) then p.MMDHLSpawnPending=nil end
   reply(IsValid(created) and 'ready' or 'error',err or (role=='player' and L'server.spawned.player' or role=='ragdoll' and L'server.spawned.ragdoll' or L'server.spawned.npc'),created)
  end,function(message) reply('loading',message) end)
  return
 end
 if action=='bonemap' then if mmdhl.boneMapper and mmdhl.boneMapper.HandleSave then mmdhl.boneMapper.HandleSave(p,id,value) end return end
 if action=='bonemap_pins' then if mmdhl.boneMapper and mmdhl.boneMapper.HandleQuery then mmdhl.boneMapper.HandleQuery(p,id) end return end
 -- The pose window's PMX bone poses (bone_pose.lua, ADR 0376): Edit Bones' permission, not the bodygroups one.
 if (action=='bone' or action=='bone_reset') and IsValid(ent) and ent:GetClass()~='mmdhl_ragdoll' then if mmdhl.bonePose then mmdhl.bonePose.ServerAction(p,ent,action,value) end return end
 if not mmdhl.CanEdit(p,ent,'bodygroups') then return end
 -- Removing and replacing are checked as the remover property, and only the owner (or an
 -- admin) may do them (R19, review L-02): Sandbox allows bodygroups on anyone's entity.
 if (action=='remove' or action=='replace') and (not mmdhl.CanEdit(p,ent,'remover') or not mmdhl.OwnsEntity(p,ent)) then return end
 if IsValid(ent) and ent:GetClass()~='mmdhl_ragdoll' and mmdhl.IsMMD(ent) then
  local h=mmdhl.GetInstance(ent)
  if action=='freeze' and ent:GetClass()=='prop_ragdoll' then local motion=ent:GetPhysicsObjectNum(0):IsMotionEnabled() for i=0,17 do local b=ent:GetPhysicsObjectNum(i) b:EnableMotion(not motion) if not motion then b:Wake() end end
  elseif action=='reset' then if resetAllowed(p) then mmdhl.ResetPhysics(ent,p) end
  elseif action=='remove' then if ent:IsPlayer() then mmdhl.RemovePlayerModel(ent) else ent:Remove() end
  elseif action=='morph' then local data=util.JSONToTable(value) or {} mmdhl.SetMorphWeight(ent,tonumber(data.index) or 0,tonumber(data.weight) or 0)
  elseif action=='fit' and ent:GetClass()=='prop_ragdoll' then
   -- The collision editor's corrected copy: the physics editor's rules (who may, how often,
   -- which values, the pins, the saved file) apply to it too.
   local P=mmdhl.physics
   if P and P.CollisionFit then P.CollisionFit(p,ent,value,notice) end
  elseif action=='replace' and not ent:IsPlayer() then
   -- One replacement at a time per player and per character, under the spawn's own rules (review finding 3: a burst
   -- of replaces had queued one spawn each, without the gamemode's limits).
   if p.MMDHLSpawnPending or ent.MMDHLReplacing then notice(p,L'server.error.spawn_pending') return end
   local options=table.Copy(ent.MMDOptions or {}) options.backend='source' options.frozen=true
   local role=({ragdoll=true,citizen=true,combine=true})[options.role or 'ragdoll'] and (options.role or 'ragdoll') or 'ragdoll'
   options.role=role
   if gamemode.Call(role=='ragdoll' and 'PlayerSpawnRagdoll' or 'PlayerSpawnNPC',p,role=='ragdoll' and id or mmdhl.ActorClass(role),options.weapon)==false then notice(p,L'server.error.spawn_forbidden') return end
   p.MMDHLSpawnPending=true ent.MMDHLReplacing=true
   mmdhl.Spawn(p,id,options,function(replacement,err)
    if IsValid(p) then p.MMDHLSpawnPending=nil end
    if IsValid(ent) then ent.MMDHLReplacing=nil end
    if not IsValid(replacement) then notice(p,err) return end
    -- The character it replaces went meanwhile (removed, cleaned up): the replacement goes too.
    if not IsValid(ent) then replacement:Remove() return end
    ent:Remove()
   end)
  end return
 end
 if not IsValid(ent) or ent:GetClass()~='mmdhl_ragdoll' then return end
 local h=ent:GetInstance()
 if action=='freeze' then ent:SetFrozen(not ent:GetFrozen()) native.SetFrozen(h,ent:GetFrozen())
 elseif action=='reset' then if resetAllowed(p) then mmdhl.ResetPhysics(ent,p) end
 elseif action=='remove' then ent:Remove()
 elseif action=='morph' then local data=util.JSONToTable(value) or {} native.SetMorph(h,tonumber(data.index) or 0,tonumber(data.weight) or 0)
 elseif action=='bone' then local data=util.JSONToTable(value) or {} native.SetBonePose(h,tonumber(data.index) or 0,util.TableToJSON(data))
 elseif action=='replace' then
  -- mmdhl.Spawn checks approval for the Source-backend replacement above; this
  -- path creates its instance directly. A withdrawn model is not served to
  -- other players, who would see nothing.
  if not mmdhl.CanUseAsset(p,id) then notice(p,L'server.error.not_approved') return end
  -- One at a time (review finding 3): a burst had made an instance each and destroyed the same old one again.
  if ent.MMDHLReplacing then notice(p,L'server.error.spawn_pending') return end
  local options=table.Copy(ent.MMDOptions or {}) local bounds=mmdhl.Decode(native.GetBounds(h)) options.center=bounds and bounds.center options.frozen=ent:GetFrozen()
  ent.MMDHLReplacing=true
  mmdhl.LoadAsset(id,function(info,err)
   if not IsValid(ent) then return end
   ent.MMDHLReplacing=nil
   if not info then notice(p,err) return end
   local replacement,e=native.CreateInstance(id,util.TableToJSON(options))
   if not replacement then notice(p,e) return end
   local old=ent:GetInstance()
   ent:SetInstance(replacement) ent:SetAsset(id) ent.MMDOptions=options native.DestroyInstance(old)
   ent.MMDInfo=nil ent.MMDAngles=nil ent.MMDFlexWeights=nil ent.MMDEyeTarget=nil ent.MMDHeld=nil ent.FingerIndex=nil
  end)
 end
end)
hook.Add('Tick','MMDHL.Simulation',function()
 if not game.SinglePlayer() or not mmdhl.simulationEnabled then return end
 mmdhl.UpdatePhysgun()
 local report,err=mmdhl.Decode(native.CapturePhysics())
 if report then mmdhl.bridge=report local ignored; ignored,err=native.Step(engine.TickInterval(),physenv.GetGravity()) end
 if err then mmdhl.simulationError=err mmdhl.simulationEnabled=false ErrorNoHalt('[Model Hotloader] '..mmdhl.Localize(err)..'\n') end
end)
hook.Add('PostCleanupMap','MMDHL.Cleanup',function() mmdhl.cleanupGeneration=mmdhl.cleanupGeneration+1 native.Clear() mmdhl.simulationEnabled=false end)
-- Three finite numbers (a position or angles a dupe carries), else nil.
local function triple(t)
 if not istable(t) then return nil end
 local out={}
 for i=1,3 do local v=tonumber(t[i]) if not v or v~=v or v==math.huge or v==-math.huge then return nil end out[i]=v end
 return out
end
-- What a dupe or a save may set on a character: how it looks and where it is, never fitting, animation or physics
-- options (review finding 12: the factory passed whatever the paste carried to a full fit on the main thread). The
-- server's saved corrections and the actor setup come from mmdhl.Spawn, as for the spawn menu.
function mmdhl.DupeOptions(options)
 options=istable(options) and options or {}
 return {role='ragdoll',backend='source',gender=options.gender=='male' and 'male' or 'female',
  bodygroups=mmdhl.CleanBodygroups and mmdhl.CleanBodygroups(options.bodygroups) or nil,frozen=options.frozen==true,
  secondaryBackend=mmdhl.ValidSecondaryBackend and mmdhl.ValidSecondaryBackend(options.secondaryBackend) or nil,
  collisionFlags=mmdhl.ValidCollisionFlags and mmdhl.ValidCollisionFlags(options.collisionFlags) or mmdhl.CollideDefault,
  scaleMultiplier=quantized(options.scaleMultiplier,20,.1,4) or 1,mass=quantized(options.mass,1,1,500),
  position=triple(options.position),angles=triple(options.angles)}
end
duplicator.RegisterEntityClass('mmdhl_ragdoll',function(p,data)
 local entry=data.EntityMods and data.EntityMods.MMDHL if not entry then return end
 -- Both backends below create the character; a dupe or save may name a model whose approval was withdrawn since.
 if not mmdhl.CanUseAsset(p,entry.asset) then notice(p,L'persistence.error.model_not_approved') return end
 if not IsValid(p) or not isstring(entry.asset) then return end
 -- The gamemode's rules for a ragdoll (Sandbox's limit), as for a spawn.
 if gamemode.Call('PlayerSpawnRagdoll',p,entry.asset)==false then return end
 local options=mmdhl.DupeOptions(entry.options)
 if istable(entry.state) and entry.state.frozen~=nil then options.frozen=entry.state.frozen==true end
 if GetConVar('mmdhl_native_carrier'):GetBool() and mmdhl.SpawnNative then
  local oldCenter=entry.state and triple(entry.state.center) or options.position or {0,0,0}
  local offset=data.Pos-Vector(unpack(oldCenter)) options.position={((Vector(unpack(options.position or {0,0,0}))+offset)):Unpack()}
  -- The fit runs as for any spawn (asynchronously); the duplicator gets no entity back and the character arrives a
  -- moment later with its own undo entry.
  mmdhl.Spawn(p,entry.asset,options,function(ent,err)
   if not IsValid(ent) then if err then notice(p,err) end return end
   ent:SetFlexScale(tonumber(entry.flexScale) or 1)
   if istable(entry.state) then
    for i,pose in ipairs(istable(entry.state.manual) and entry.state.manual or {}) do if istable(pose) then native.SetBonePose(mmdhl.GetInstance(ent),i-1,util.TableToJSON(pose)) end end
    for i,weight in ipairs(istable(entry.state.morphs) and entry.state.morphs or {}) do
     weight=tonumber(weight) or 0
     mmdhl.SetMorphWeight(ent,i-1,entry.flexScale==0 and 0 or weight/(tonumber(entry.flexScale) or 1))
    end
   end
  end)
  return
 end
 options.center={data.Pos.x,data.Pos.y,data.Pos.z}
 local h,err=native.CreateInstance(entry.asset,util.TableToJSON(options)) if not h then notice(p,err) return end
 local ent=ents.Create('mmdhl_ragdoll') if not IsValid(ent) then native.DestroyInstance(h) notice(p,L'server.error.native_ragdoll_failed') return end
 ent:SetAsset(entry.asset) ent:SetInstance(h) ent:SetFrozen(options.frozen or false) ent.MMDOptions=options ent:SetPos(data.Pos) ent:Spawn() ent:SetCreator(p)
 if entry.state then native.SetState(h,util.TableToJSON(entry.state),data.Pos) ent:SetFrozen(entry.state.frozen or false) end
 ent.MMDAngles=entry.angles ent:SetNW2Float('MMDFlexScale',entry.flexScale or 1)
 p:AddCleanup('mmdhl',ent) mmdhl.simulationEnabled=true return ent
end,'Data')

util.AddNetworkString('mmdhl_forget_assets')
net.Receive('mmdhl_forget_assets',function(_,ply)
 -- Only the game's own server shares the client's cache: single player, or the
 -- listen server's host. Other players' deletions are their local copies.
 if not game.SinglePlayer() and not (IsValid(ply) and ply:IsListenServerHost()) then return end
 local ids=util.JSONToTable(net.ReadString()) if not istable(ids) then return end
 native.ForgetAssets(util.TableToJSON(ids))
 if mmdhl.ForgetPublishedAssets then mmdhl.ForgetPublishedAssets(ids) end
 for _,id in ipairs(ids) do if mmdhl.assets then mmdhl.assets[id]=nil end end
end)
