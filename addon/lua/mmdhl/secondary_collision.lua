local native=mmdhl.native
local L,lazy=mmdhl.L,mmdhl.I18n.Lazy
-- What hair and clothing collide with: one bit per checkbox of the physics
-- settings (mmdhl_collide_with), as Collide:: in the native module. Character
-- is the model's own body; the others come from the captured Source scene.
local Collide={world=1,character=2,objects=4,players=8,npcs=16}
mmdhl.Collide=Collide
mmdhl.CollideDefault=Collide.character+Collide.objects
mmdhl.CollideScene=Collide.world+Collide.objects+Collide.players+Collide.npcs
mmdhl.CollisionTargets={
 lazy({key='world',flag=Collide.world},{name=function() return L'physics.collide.world' end,tooltip=function() return L'physics.collide.world_tooltip' end}),
 lazy({key='character',flag=Collide.character},{name=function() return L'physics.collide.character' end,tooltip=function() return L'physics.collide.character_tooltip' end}),
 lazy({key='objects',flag=Collide.objects},{name=function() return L'physics.collide.objects' end,tooltip=function() return L'physics.collide.objects_tooltip' end}),
 lazy({key='players',flag=Collide.players},{name=function() return L'physics.collide.players' end,tooltip=function() return L'physics.collide.players_tooltip' end}),
 lazy({key='npcs',flag=Collide.npcs},{name=function() return L'physics.collide.npcs' end,tooltip=function() return L'physics.collide.npcs_tooltip' end})
}
function mmdhl.ValidCollisionFlags(flags)
 flags=tonumber(flags) if flags and flags==math.floor(flags) and flags>=0 and flags<=31 then return flags end
end
-- Native modules before 2.2 take a level: 0 the character only, 1 and the map, 2 and objects.
function mmdhl.CollisionLevel(flags)
 if bit.band(flags,Collide.objects)~=0 then return 2 end
 return bit.band(flags,Collide.world)~=0 and 1 or 0
end
-- The scene objects these flags need, as far as this machine's native module can
-- tell them apart: one before 2.2 cannot tag living players and NPCs.
function mmdhl.SceneKinds(flags)
 local kinds=bit.band(flags,mmdhl.CollideScene)
 if not native.SetSecondaryCollisionFlags then kinds=bit.band(kinds,Collide.world+Collide.objects) end
 return kinds
end
function mmdhl.GetCollisionFlags(ent)
 if CLIENT then
  if ent.MMDHLClientCollisionFlags~=nil then return ent.MMDHLClientCollisionFlags end
  if mmdhl.GetGlobalSettings then return mmdhl.GetGlobalSettings().collisionFlags end
 end
 return ent:GetNW2Int('MMDHLCollisionFlags',mmdhl.CollideDefault)
end
function mmdhl.SetCollisionFlags(ent,flags)
 flags=mmdhl.ValidCollisionFlags(flags) if not mmdhl.IsMMD(ent) or not flags then return false end
 local handle=mmdhl.GetInstance(ent)
 if handle>0 then
  local _,err if native.SetSecondaryCollisionFlags then _,err=native.SetSecondaryCollisionFlags(handle,flags) else _,err=native.SetSecondaryCollisionMode(handle,mmdhl.CollisionLevel(flags)) end
  if err then return false,err end
 end
 if CLIENT then ent.MMDHLClientCollisionFlags=flags return true end
 ent:SetNW2Int('MMDHLCollisionFlags',flags) ent.MMDOptions=ent.MMDOptions or {} ent.MMDOptions.collisionFlags=flags return true
end
if SERVER then
 -- Entities nobody can see. Other add-ons drive effects with them: Enhanced Death Animations
 -- (Workshop 3279383994) plays each death on a prop_dynamic whose model's only bodygroup is blank
 -- and moves the corpse after it; others hide a ragdoll or make it transparent. Their physics is
 -- still in VPhysics, so hair and clothing rested on something that is not there. The capture
 -- leaves them out while they are hidden; drawn again, they collide again at the next tick. The
 -- rule reads networked state only, so every client sees the same scene. A studio model's bodyparts:
 -- for each, the set of its submodels without a mesh (false: every submodel has one).
 local blankParts={}
 local function readBlankParts(f)
  local size=f:Size() if size<240 or f:Read(4)~='IDST' then return false end
  local version=f:ReadLong() if version<44 or version>49 then return false end
  f:Seek(232) local count,index=f:ReadLong(),f:ReadLong()
  if count<0 or count>255 or index<0 or index+count*16>size then return false end
  local parts,blank={},false
  for i=0,count-1 do
   f:Seek(index+i*16+4) local models=f:ReadLong() f:ReadLong() local first=index+i*16+f:ReadLong()
   if models<1 or models>255 or first<0 or first+models*148>size then return false end
   local empty={}
   -- mstudiomodel_t (148 bytes): nummeshes at 72, numvertices at 80.
   for m=0,models-1 do
    f:Seek(first+m*148+72) local meshes=f:ReadLong() f:Seek(first+m*148+80)
    if meshes<=0 or f:ReadLong()<=0 then empty[m]=true blank=true end
   end
   parts[i+1]=empty
  end
  -- No bodypart at all (an animation-only model) draws nothing either.
  return (blank or count==0) and parts
 end
 -- Read once per model path; every tick after that is a table lookup.
 local function modelBlankParts(path)
  local parts=blankParts[path]
  if parts==nil then
   parts=false
   if string.lower(string.sub(path,-4))=='.mdl' then
    local f=file.Open(path,'rb','GAME')
    if f then local ok,result=pcall(readBlankParts,f) f:Close() parts=ok and result or false end
   end
   blankParts[path]=parts
  end
  return parts
 end
 -- Whether a model entity draws no mesh with its current bodygroups.
 local function drawsNoMesh(ent,path)
  local parts=modelBlankParts(path) if not parts then return false end
  for i,empty in ipairs(parts) do if not empty[ent:GetBodygroup(i-1)] then return false end end
  return true
 end
 -- Whether the entity itself draws nothing.
 local function undrawn(ent)
  if ent:GetNoDraw() then return true end
  -- A character is drawn by this add-on, which follows its own no-draw flag and colour alpha.
  if mmdhl.IsMMD(ent) then return ent:GetNW2Bool('MMDHLNoDraw',false) or ent:GetColor().a==0 end
  local mode=ent:GetRenderMode()
  if mode==RENDERMODE_NONE then return true end
  -- Colour alpha draws through every render mode but the normal one.
  if mode~=RENDERMODE_NORMAL and ent:GetColor().a==0 then return true end
  local path=ent:GetModel()
  -- A scripted entity without a model may draw its own meshes (broken glass shards do).
  if not path or path=='' then return not ent:IsScripted() end
  -- A brush entity ('*1') has no studio model to read.
  if string.byte(path,1)==42 then return false end
  -- Only an animated model has a scale: another entity with a model (a sprite, whose model is its material)
  -- answers nothing and is drawn at its size.
  local scale=ent:GetModelScale()
  return (scale~=nil and scale<.01) or drawsNoMesh(ent,path)
 end
 local function hidden(ent)
  -- Not drawn itself, it stands in for something drawn (the VR hands' physics spheres).
  if ent.MMDHLSceneStandIn or ent:IsWorld() then return false end
  -- A bone follower is the hidden physics of an animated model: it is as visible as that model.
  if ent:GetClass()=='phys_bone_follower' then
   local owner=ent:GetOwner() if not IsValid(owner) or owner.MMDHLSceneStandIn then return false end ent=owner
  end
  if not undrawn(ent) then return false end
  -- A hidden ragdoll that wears drawn children (models bonemerged onto it) shows their look where its
  -- bodies are.
  for _,child in ipairs(ent:GetChildren()) do if IsValid(child) and not undrawn(child) then return false end end
  return true
 end
 mmdhl.SceneHidden=function(ent) return IsValid(ent) and hidden(ent) end
 -- That takes about ten questions to the engine, and an entity seldom appears or vanishes. So on most captures only its
 -- no-draw flag is asked for, the usual way to hide something. Everything else counts at every eighth to eleventh, not
 -- for all entities at the same one, and at once when the flag has changed or the entity is new here.
 local captures=0
 local answers,askAgain,flags=setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'})
 local function hiddenLately(ent)
  local due,flag=askAgain[ent],ent:GetNoDraw()
  if not due or captures>=due or flags[ent]~=flag then
   answers[ent],askAgain[ent],flags[ent]=hidden(ent),captures+8+ent:EntIndex()%4,flag
  end
  return answers[ent]
 end
 util.AddNetworkString('mmdhl_scene_active')
 local localDemand=true
 net.Receive('mmdhl_scene_active',function(_,ply) if game.SinglePlayer() then localDemand=net.ReadBool() end end)
 local active=false
 local spareClassified,spareSize=nil,0
 local function clearScene()
  native.CaptureSecondaryScene()
  active=false spareClassified,spareSize=nil,0
 end
 local function physicsBodies(ent)
  local count=ent:GetPhysicsObjectCount()
  if count==0 then ent.MMDSceneBodies=nil return end
  local first=ent:GetPhysicsObjectNum(0) local bodies=ent.MMDSceneBodies
  -- Short-circuit before equality: Source throws when comparing a deleted
  -- PhysObj. PhysicsInit replaces the array, so count/first detect rebuilding.
  if not bodies or #bodies~=count or not IsValid(bodies[1]) or not IsValid(first) or bodies[1]~=first then
   bodies={} for i=0,count-1 do local body=ent:GetPhysicsObjectNum(i) if IsValid(body) then bodies[i+1]=body end end
   ent.MMDSceneBodies=bodies
  end
  return bodies
 end
 -- Entities overlapping the scene consumers' regions (native.SceneInterest:
 -- each character's collision box, each remote subscriber's sphere), or every
 -- entity until one has registered. Objects outside every region are not
 -- captured, so their entities need no classification; a busy map is no
 -- longer scanned whole each tick. 64 units cover motion until the next tick.
 local function classifyNearby(classify)
  local regions=native.SceneInterest and native.SceneInterest()
  if not regions or #regions<6 then
   for _,ent in ipairs(ents.GetAll()) do classify(ent) end
   return
  end
  -- The classifier already deduplicates players, so it can handle overlapping
  -- boxes too. Do not build a second set and a copy of their union every tick.
  for i=1,#regions-5,6 do
   for _,ent in ipairs(ents.FindInBox(Vector(regions[i]-64,regions[i+1]-64,regions[i+2]-64),Vector(regions[i+3]+64,regions[i+4]+64,regions[i+5]+64))) do
    classify(ent)
   end
  end
 end
 -- Collision shapes the native capture left out because VPhysics could no longer read them (ADR 0337): one
 -- console line for each entity, once a map, so the add-on that leaves such shapes behind can be named.
 local reportedUnsupported={}
 local nextReport=0
 local function reportUnsupported(list)
  for _,entry in ipairs(list) do
   local ent=type(entry.owner)=='number' and entry.owner>0 and Entity(entry.owner) or NULL
   local p=type(entry.position)=='table' and entry.position or nil
   local pos=p and type(p[1])=='number' and type(p[2])=='number' and type(p[3])=='number' and Vector(p[1],p[2],p[3]) or nil
   if not IsValid(ent) and pos then
    local nearest=math.huge
    for _,candidate in ipairs(ents.FindInSphere(pos,32)) do
     local d=candidate:GetPos():DistToSqr(pos) if d<nearest then ent,nearest=candidate,d end
    end
   end
   local key=IsValid(ent) and 'e'..ent:EntIndex() or pos and string.format('%d %d %d',math.floor(pos.x),math.floor(pos.y),math.floor(pos.z)) or '?'
   if not reportedUnsupported[key] then
    reportedUnsupported[key]=true
    MsgN('[Model Hotloader scene] left out a collision shape VPhysics can no longer read: '..(IsValid(ent)
     and string.format('%s #%d %s',ent:GetClass(),ent:EntIndex(),ent:GetModel() or '') or 'at '..(pos and tostring(pos) or 'an unknown place')))
   end
  end
 end
 -- Hair and clothing read one scene a picture, the newest. A game that is behind makes up many ticks in one picture (at most
 -- half a second of them), and a capture in each made it later still: 1.5 ms a tick with twenty characters in a fight. So
 -- only the last ticks of such a picture collect: from one before the fewest that either of the two pictures before it had.
 -- The server's RealTime stands still while a picture makes up its ticks. A dedicated server's does not, nor has a game
 -- that keeps up more than two ticks a picture: there every tick collects.
 local picture,ticks,fewest,fewer=nil,0,0,0
 local function newestLater()
  local now=RealTime()
  if now~=picture then picture,ticks,fewest,fewer=now,0,math.min(ticks,fewer),ticks end
  ticks=ticks+1
  return ticks<fewest-1
 end
 hook.Add('Tick','MMDHL.SecondaryScene',function()
  -- A failed capture (the game's physics library refused by the binary's own checks) turned
  -- contacts off below; asking again every tick would only repeat its error and notice.
  if mmdhl.sceneError then return end
  local single=game.SinglePlayer()
  if single and not localDemand then
   if active then clearScene() end
   mmdhl.sceneDiagnostics={active=false,captureMs=0,objects=0} return
  end
  if newestLater() then return end
  captures=captures+1
  local wanted=false local owners={}
  for _,ent in ipairs(mmdhl.Entities()) do
   -- Animated actors need contacts even though they have no native physics
   -- object. Build owners once below; comparing cached, destroyed PhysObjs
   -- invokes Source's __eq on a NULL object during death/respawn.
   -- A remote client's collision choice is independent of the server's spawn
   -- defaults. Capture the shared scene while actors exist; each active client
   -- world culls/synchronizes only the contacts requested by its local mode.
   wanted=true
   local bodies=physicsBodies(ent) if bodies then owners[ent:EntIndex()]=bodies end
  end
  if not wanted then if active then clearScene() end return end
  -- Classify on the engine thread. Living players' and NPCs' bodies are tagged
  -- for the characters that collide with them; a native module before 2.2
  -- cannot tag them, so they are left out. Dead ragdolls are objects.
  local tagged=native.SetSecondaryCollisionFlags~=nil
  local excluded,players,npcs={},{},{} local living,hiddenCount=0,0
  -- Keep the set's storage, never the entities. A nested tick or an error during
  -- classification leaves no half-filled set for the next tick to inherit.
  local classified,size,peak=spareClassified or {},0,spareSize
  spareClassified,spareSize=nil,0
  local function classify(ent)
   if classified[ent] then return end classified[ent]=true size=size+1
   -- Bodies another add-on moves with a character's bones (the motion importer's dancing NPCs
   -- collide through bone followers): hair and clothing already collide with the body itself.
   -- And bodies of entities nobody can see (hidden above).
   local out=ent.MMDHLSceneExcluded
   local hide=not out and hiddenLately(ent)
   if out or hide then
    local bodies=physicsBodies(ent)
    if bodies and hide then hiddenCount=hiddenCount+1 end
    for _,body in pairs(bodies or {}) do if IsValid(body) then excluded[#excluded+1]=body end end
    return
   end
   -- In a listen-server process, VPhysics already publishes exact transforms.
   -- Remote clients also need an entity/bone owner for other moving objects.
   local isPlayer=ent:IsPlayer()
   local livingActor=(isPlayer and ent:Alive()) or ((ent:IsNPC() or ent:IsNextBot()) and ent:Health()>0)
   -- Exclusion is required in single-player too, including stock actors that
   -- never appear in the MMD entity list.
   -- In single player the list above already holds every character's bodies.
   -- Ordinary objects need neither a network owner nor an entity index.
   if single and not livingActor then return end
   local index=ent:EntIndex()
   local bodies=physicsBodies(ent) or owners[index]
   if bodies then owners[index]=bodies end
   if livingActor then
    living=living+1 local list=not tagged and excluded or isPlayer and players or npcs
    for _,body in pairs(bodies or {}) do if IsValid(body) then list[#list+1]=body end end
   end
  end
  -- Players are few and can outrun the region margin (noclip, vehicles, falls).
  for _,ent in ipairs(player.GetAll()) do classify(ent) end
  classifyNearby(classify)
  -- The first tick can see the whole map. Clearing a table still visits its empty
  -- buckets, so discard a large set when the next capture needs little of it.
  if peak<=math.max(128,size*4) then
   for ent in pairs(classified) do classified[ent]=nil end
   spareClassified,spareSize=classified,math.max(peak,size)
  end
  -- The report is for whoever looks for a fault, so it is asked for once a second. Newer natives write it only then, or when
  -- they left a shape out; older ones write it at every capture, and reading it took as long as a third of the capture.
  local due=CurTime()>=nextReport or CurTime()<nextReport-1 or not mmdhl.sceneDiagnostics
  active=true local value,err=native.CaptureSecondaryScene(owners,CurTime(),excluded,players,npcs,due)
  if err then
   mmdhl.sceneError=err ErrorNoHalt('[Model Hotloader scene] '..err..'\n')
   file.CreateDir('mmd_hotloader/diagnostics') file.Write('mmd_hotloader/diagnostics/secondary-scene-'..os.time()..'.json',util.TableToJSON({error=err,map=game.GetMap(),scene=mmdhl.sceneDiagnostics,time=CurTime()},true))
   net.Start('mmdhl_notice') net.WriteString(L('secondary.error.contacts_disabled',{reason=err})) net.Broadcast()
   for _,ent in ipairs(mmdhl.Entities()) do mmdhl.SetCollisionFlags(ent,Collide.character) end
  else
   local report=isstring(value) and value or nil
   local left=report and report:find('"unsupported":[{',1,true)
   if report and (left or due) then
    nextReport=CurTime()+1 mmdhl.sceneDiagnostics=mmdhl.Decode(report)
   elseif type(value)=='table' then
    mmdhl.sceneDiagnostics=value
   end
   if type(mmdhl.sceneDiagnostics)~='table' then mmdhl.sceneDiagnostics={} end
   mmdhl.sceneDiagnostics.livingEntities=living mmdhl.sceneDiagnostics.hiddenEntities=hiddenCount
   if left and type(mmdhl.sceneDiagnostics.unsupported)=='table' then reportUnsupported(mmdhl.sceneDiagnostics.unsupported) end
  end
 end)
 hook.Add('PostCleanupMap','MMDHL.SecondarySceneCleanup',clearScene)
end
if CLIENT then
 local nextCheck=0 local wasActive
 hook.Add('Think','MMDHL.LocalSceneDemand',function()
  if not game.SinglePlayer() or RealTime()<nextCheck then return end nextCheck=RealTime()+.25
  local quality=GetConVar('mmdhl_secondary_iterations') local active=false
  if quality and quality:GetInt()>0 then for _,ent in ipairs(mmdhl.Entities()) do
   local lod=ent.MMDPhysicsLOD
   if mmdhl.GetInstance(ent)>0 and bit.band(mmdhl.GetCollisionFlags(ent),mmdhl.CollideScene)~=0 and not (lod and lod.suspended) and not (mmdhl.HiddenFirstPerson and mmdhl.HiddenFirstPerson(ent)) then active=true break end
  end end
  if active~=wasActive then wasActive=active net.Start('mmdhl_scene_active') net.WriteBool(active) net.SendToServer() end
 end)
end
