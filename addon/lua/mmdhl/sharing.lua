-- Only approved data is shared. DLLs, Lua and arbitrary filesystem paths are
-- never part of this protocol. Lossless packets use a bounded sliding window.
-- Keep headroom below Source's reliable buffer for gameplay and other addons.
local CHUNK,WINDOW=48*1024,144*1024
local native=mmdhl.native
local L=mmdhl.L
local incoming,outgoing={},{}
local peerKey={} -- the remote server in a client realm
local serial=0
local sharedManifest -- server: memoized, rate-limited manifests
local matchesRequest,retryRequest -- client: the request an offer or refusal answers
local clock=SysTime or RealTime
local function releaseExport(state) if state and state.export then native.ReleaseSharedExport(state.export) state.export=nil end end
local function statistics(state,direction,finished,reason)
 local seconds=math.max(.001,clock()-state.startClock)
 return {protocol=2,asset=state.manifest.asset,started=state.startClock,sampledAt=clock(),direction=direction,finished=finished or false,error=mmdhl.Localize(reason),seconds=seconds,wireBytes=state.wireBytes or 0,rawBytes=state.rawBytes or 0,cachedBytes=state.cachedBytes or 0,generatedBytes=state.generatedBytes or 0,wireMiBps=(state.wireBytes or 0)/1048576/seconds,windowBytes=WINDOW,chunkBytes=CHUNK,phase=state.phase}
end
local function record(state,direction,finished,reason)
 local value=statistics(state,direction,finished,reason) mmdhl.lastTransfer=value
 mmdhl.transferHistory=mmdhl.transferHistory or {} local history=mmdhl.transferHistory history[#history+1]=value
 if #history>32 then table.remove(history,1) end
end
local function key(p) return SERVER and p or peerKey end
local function send(p) if SERVER then net.Send(p) else net.SendToServer() end end
local function message(p,command,token)
 net.Start('mmdhl_share') net.WriteString(command) net.WriteUInt(token or 0,32)
end
local function progress(text,fraction)
 if CLIENT then mmdhl.shareStatus={text=text,progress=fraction,time=RealTime()} hook.Run('MMDHL.ShareProgress',mmdhl.shareStatus) end
end
local function cancel(p,why,notify)
 local k=key(p) local state=incoming[k] or outgoing[k]
 local upload=CLIENT and outgoing[k] and outgoing[k].upload and outgoing[k].manifest.asset
 if incoming[k] and incoming[k].handle then native.CancelSharedFile(incoming[k].handle) end
 if incoming[k] and incoming[k].generating then native.ReleaseSharedExport(incoming[k].generating) end
 if state then record(state,incoming[k] and 'receive' or 'send',false,why) end
 releaseExport(outgoing[k])
 incoming[k]=nil outgoing[k]=nil
 if CLIENT then progress(why or L'share.cancelled',nil) if mmdhl.FinishShareRequest then mmdhl.FinishShareRequest(false,why) end end
 if upload then hook.Run('MMDHL.ShareUploadFailed',upload,why) end
 if notify and state then message(p,'cancel',state.token) net.WriteString(why or L'share.cancelled_short') send(p) end
end
local function offer(p,manifest,upload)
 local k=key(p) if outgoing[k] or incoming[k] then return false,L'share.error.busy' end
 manifest.transport=2
 local bytes=util.Compress(util.TableToJSON(manifest))
 if not bytes or #bytes>60000 then return false,L'share.error.manifest_too_large' end
 serial=(serial+1)%4294967295
 outgoing[k]={token=serial,manifest=manifest,time=RealTime(),started=RealTime(),startClock=clock(),upload=upload,wireBytes=0,rawBytes=0,phase='offered'}
 message(p,upload and 'upload' or 'offer',serial) net.WriteUInt(#bytes,16) net.WriteData(bytes,#bytes) send(p)
 return true
end
local nextFile
-- A character's material archive holds her pictures once more as the game wants them, 150 to 850 MB. Whoever fetches her makes it from the
-- pictures on their own computer, always the same: so the server names its size and no hash, for which it would have to read the
-- whole archive (its game stood still for 0.3 to 1.7 s at every character somebody asked for, ADR 0584). Only somebody who could not
-- make it gets it, and its hash with it.
local DERIVED='source_materials_v5'
-- (Read once for as long as the file is what it was, and for one player one new one in half a minute: whoever asks for it and takes it back,
-- over and over, or for one character after the other, does not hold the server's game up.)
local archives={}
local function archiveHash(p,asset,item)
 local size,time=mmdhl.CacheFile(item.path) time=time or 0
 local kept=archives[item.path]
 if kept and kept.size==size and kept.time==time and size==item.size then return kept.digest end
 local now=RealTime()
 if IsValid(p) then if now<(p.MMDHLArchiveAt or 0) then return nil,L'share.error.throttled' end p.MMDHLArchiveAt=now+30 end
 local whole=mmdhl.Decode(native.GetSharedManifest(asset,'[]',false))
 for _,other in ipairs(istable(whole) and whole.files or {}) do
  if other.path==item.path and other.size==item.size then archives[item.path]={size=size,time=time,digest=other.sha256} return other.sha256 end
 end
 return nil,L'share.error.model_unavailable'
end
local function requestFile(p,state,index)
 state.index=index state.phase='preparing' state.offset=0 state.wireSize=nil
 message(p,'file',state.token) net.WriteUInt(index,16) send(p)
end
local function finish(p,state)
 record(state,'receive',true)
 incoming[key(p)]=nil
 local static=state.manifest.kind=='static'
 if SERVER then
  -- An upload is done once the server has loaded and approved it. The uploader
  -- keeps its transfer until then; checking tells it to wait for the verdict.
  local asset,token=state.manifest.asset,state.token
  local function verdict(err) if not IsValid(p) then return end if err then message(p,'error',token) net.WriteString(err) else message(p,'done',token) end send(p) end
  message(p,'checking',token) send(p)
  if static then mmdhl.props.AcceptUpload(p,asset,function(ok,err) verdict(not ok and (err or L'share.error.invalid_prop') or nil) end) return end
  mmdhl.LoadAsset(asset,function(info,err)
   if not info then verdict(err or L'share.error.invalid_model')
   elseif not mmdhl.ApproveAsset(p,asset,info.name) then verdict(L'share.error.admin_publish_models')
   else verdict() end
  end)
 else
  message(p,'done',state.token) send(p)
  progress(static and L'share.progress.prop_verified' or L'share.progress.model_verified',1)
  if static then mmdhl.props.library.Refresh() mmdhl.props.RefreshRender(state.manifest.asset)
  elseif mmdhl.library then mmdhl.library.Relist() end
  mmdhl.FinishShareRequest(true)
 end
end
-- What is here already is read and hashed on this thread: so much of a frame, the rest in the next ones.
local CheckBudget=.004
nextFile=function(p,state)
 state.checking=nil
 if state.derivedFallback then finish(p,state) return end
 local files,began=state.manifest.files,clock()
 while state.index<=#files do
  if clock()-began>CheckBudget then state.checking=true state.time=RealTime() return end
  local item=files[state.index]
  local matches,err
  if item.sha256 then matches,err=native.SharedFileMatches(item.path,item.size,item.sha256) else matches=mmdhl.CacheSize(item.path)==item.size end
  if err then cancel(p,err,true) return end
  if matches then state.completed=state.completed+item.size state.cachedBytes=state.cachedBytes+item.size state.index=state.index+1
  elseif CLIENT and item.derive==DERIVED then state.derivedIndex=state.index state.index=state.index+1
  else requestFile(p,state,state.index) return end
 end
 if state.derivedIndex then
  local handle,err=native.StartSharedMaterialBuild(state.manifest.asset)
  if not handle then state.derivedFallback=true requestFile(p,state,state.derivedIndex) return end
  state.generating=handle state.phase='generating' progress(L'share.progress.preparing_materials',state.completed/math.max(1,state.total))
 else finish(p,state) end
end
local function accept(p,token,manifest)
 if not istable(manifest) or manifest.transport~=2 then return false,L'share.error.version_mismatch' end
 if manifest.version~=1 or not isstring(manifest.asset) or #manifest.asset~=64 or manifest.asset:find('[^a-f0-9]') or not istable(manifest.files) or #manifest.files>65535 then return false,L'share.error.invalid_manifest' end
 -- The file list is a list of records: anything else (a number, holes, extra keys) is refused
 -- before a field is read, and the transfer works on clean copies of them.
 local count=0 for _ in pairs(manifest.files) do count=count+1 end
 if count~=#manifest.files then return false,L'share.error.invalid_manifest' end
 local files={}
 for i=1,count do
  local item=manifest.files[i]
  if not istable(item) or (item.derive~=nil and not isstring(item.derive)) then return false,L'share.error.invalid_file_metadata' end
  files[i]={path=item.path,size=item.size,sha256=item.sha256,derive=item.derive}
 end
 manifest.files=files manifest.name=isstring(manifest.name) and manifest.name or manifest.asset:sub(1,12)
 if manifest.kind=='static' then
  local item=manifest.files[1]
  if #manifest.files~=1 or not istable(item) or item.path~='static/assets/'..manifest.asset..'.gmdl' or item.sha256~=manifest.asset or not isnumber(item.size) or item.size<24 or item.size>2147483648 or item.size%1~=0 or item.derive then return false,L'share.error.invalid_prop_manifest' end
  if SERVER and item.size>GetConVar('mmdhl_prop_max_package_mb'):GetInt()*1048576 then return false,L'share.error.prop_too_large' end
  local state={token=token,manifest=manifest,index=1,completed=0,total=item.size,time=RealTime(),started=RealTime(),startClock=clock(),wireBytes=0,rawBytes=0,cachedBytes=0}
  incoming[key(p)]=state nextFile(p,state) return true
 elseif manifest.kind~=nil then return false,L'share.error.unknown_kind' end
 local paths,total={},0
 for _,item in ipairs(manifest.files) do
  if not isstring(item.path) or paths[item.path] or not isnumber(item.size) or item.size<0 or item.size>4294967295 or item.size%1~=0 or not (item.sha256==nil and item.derive~=nil) and (not isstring(item.sha256) or #item.sha256~=64 or item.sha256:find('[^a-f0-9]')) then return false,L'share.error.invalid_file_metadata' end
  if item.derive and (SERVER or item.derive~=DERIVED or item.path~='assets/'..manifest.asset..'/materials-v5.gma') then return false,L'share.error.invalid_derived_metadata' end
  -- Uploads are raw imported assets; the server generates all carrier binaries.
  if SERVER and not (item.path=='assets/'..manifest.asset..'/manifest.json' or item.path=='assets/'..manifest.asset..'/model.bin' or item.path:match('^textures/[a-f0-9]+%.png$')) then return false,L'share.error.upload_contents' end
  paths[item.path]=true total=total+item.size
 end
 if not paths['assets/'..manifest.asset..'/manifest.json'] or not paths['assets/'..manifest.asset..'/model.bin'] then return false,L'share.error.no_model_data' end
 local state={token=token,manifest=manifest,index=1,completed=0,total=total,time=RealTime(),started=RealTime(),startClock=clock(),wireBytes=0,rawBytes=0,cachedBytes=0}
 incoming[key(p)]=state nextFile(p,state) return true
end
if SERVER then
 util.AddNetworkString('mmdhl_share') util.AddNetworkString('mmdhl_catalog') util.AddNetworkString('mmdhl_catalog_forget')
 -- approved.json: keep every well-formed approval of a damaged or partial file
 -- (props/server.lua keeps props here too) and a copy of the original beside it.
 local function loadApproved()
  local raw=file.Read('mmd_hotloader/approved.json','DATA') local data=raw and util.JSONToTable(raw)
  local out,damaged={version=1,assets={},rigs={},props={}},raw~=nil and not istable(data)
  local function id(v,n) return isstring(v) and #v==n and not v:find('[^a-f0-9]') end
  local function text(v) return v==nil or isstring(v) end
  local function count(v) return v==nil or (isnumber(v) and v>=0 and v<=4294967295 and v%1==0) end
  local valid={assets=function(k,e) return id(k,64) and text(e.name) end,
   rigs=function(k,e) return id(k,32) and id(e.asset,64) and isstring(e.role) and (e.arms==nil or id(e.arms,32)) end,
   props=function(k,e) return id(k,64) and text(e.name) and count(e.triangles) and count(e.bytes) end}
  if istable(data) then
   if data.version~=1 then damaged=true end
   for name,check in pairs(valid) do
    local list=data[name]
    if list~=nil and not istable(list) then damaged=true
    elseif list then for k,e in pairs(list) do if istable(e) and check(k,e) then out[name][k]=e else damaged=true end end end
   end
  end
  if damaged then file.CreateDir('mmd_hotloader') file.Write('mmd_hotloader/approved.invalid.json',raw) end
  return out
 end
 mmdhl.approved=loadApproved()
 local approved=mmdhl.approved
 -- Manifests hash every file they list on this thread. One is kept for as long as its files are what they were (size and
 -- time); a new one waits a second per player and at most four are made each second.
 local manifests,computed={},{}
 function mmdhl.InvalidateSharedManifests() for id in pairs(manifests) do manifests[id]=nil end end
 local function unchanged(memo)
  for i,item in ipairs(memo.manifest.files) do
   local size,time=mmdhl.CacheFile(item.path)
   if size~=item.size or (time or 0)~=memo.times[i] then return false end
  end
  return true
 end
 sharedManifest=function(p,id,build)
  local now,memo=RealTime(),manifests[id]
  if memo and unchanged(memo) then return memo.manifest end
  while computed[1] and computed[1]<=now-1 do table.remove(computed,1) end
  if now<(p.MMDHLManifestAt or 0) or #computed>=4 then return nil,L'share.error.throttled' end
  p.MMDHLManifestAt=now+1 computed[#computed+1]=now
  local manifest,err=build()
  if istable(manifest) and istable(manifest.files) then
   local times={} for i,item in ipairs(manifest.files) do times[i]=select(2,mmdhl.CacheFile(item.path)) or 0 end
   manifests[id]={manifest=manifest,times=times}
  end
  return manifest,err
 end
 -- The files of a character and of the carriers asked for: everything hashed but her material archive (DERIVED, above).
 function mmdhl.CharacterManifest(asset,rigs)
  local path='assets/'..asset..'/materials-v5.gma' local size=mmdhl.CacheSize(path)
  if not isnumber(size) or size<=0 then return nil,L'share.error.model_unavailable' end
  local manifest,err=mmdhl.Decode(native.GetSharedManifest(asset,util.TableToJSON(rigs),true))
  if not istable(manifest) or not istable(manifest.files) then return nil,err end
  manifest.files[#manifest.files+1]={path=path,size=size,derive=DERIVED}
  return manifest
 end
 -- Clients only add catalog entries; withdrawn approvals are sent separately.
 function mmdhl.SendCatalogWithdrawal(static,ids)
  if game.SinglePlayer() then return end
  for first=1,#ids,128 do
   net.Start('mmdhl_catalog_forget') net.WriteBool(static) net.WriteUInt(math.min(128,#ids-first+1),8)
   for i=first,math.min(first+127,#ids) do net.WriteString(ids[i]) end
   net.Broadcast()
  end
 end
 function mmdhl.CanUseAsset(p,id) return game.SinglePlayer() or approved.assets[id]~=nil end
 function mmdhl.CanEdit(p,ent,property)
  if not IsValid(p) or not mmdhl.IsMMD(ent) then return false end
  if ent:IsPlayer() and ent~=p and not p:IsAdmin() then return false end
  if hook.Run('MMDHLCanEdit',p,ent,property)==false then return false end
  return gamemode.Call('CanProperty',p,property or 'bodygroups',ent)~=false
 end
 -- Removing or replacing a character is its owner's business (R19, review L-02), as the
 -- static props' owns() decides: prop protection's owner (CPPI) or else its creator; a
 -- character nobody owns (a map's, a save's) stays with CanProperty. Admins may act on any.
 function mmdhl.OwnsEntity(p,ent)
  if not IsValid(p) or not IsValid(ent) then return false end
  if ent:IsPlayer() then return ent==p or p:IsAdmin() end
  local owner=ent.CPPIGetOwner and ent:CPPIGetOwner() or ent:GetCreator()
  return not IsValid(owner) or owner==p or p:IsAdmin()
 end
 local function save() file.CreateDir('mmd_hotloader') file.Write('mmd_hotloader/approved.json',util.TableToJSON(approved,true)) end
 function mmdhl.ForgetPublishedAssets(ids,keepRigs)
  for _,id in ipairs(ids) do
   approved.assets[id]=nil
   for key,entry in pairs(approved.rigs) do if entry.asset==id then
    if keepRigs then entry.workshopUpdate=true else approved.rigs[key]=nil end
   end end
   mmdhl.UnregisterAsset(id)
  end
  save() mmdhl.InvalidateSharedManifests() mmdhl.SendCatalogWithdrawal(false,ids)
 end
 -- Clean entries left by earlier deletions in single player or by a listen
 -- server's host, whose library is this cache. Dedicated servers own their
 -- published library independently of a client's local cache.
 if game.SinglePlayer() or not game.IsDedicated() then
  local missing={}
  for id in pairs(approved.assets) do if not mmdhl.InCache('assets/'..id..'/manifest.json') then missing[#missing+1]=id end end
  mmdhl.ForgetPublishedAssets(missing)
 end
 -- Sends what is approved; registers and saves nothing. An NPC or player model replaced
 -- by a newer generator's (mmdhl.NewerActor) stays on the server, out of clients' menus.
 util.AddNetworkString('mmdhl_workshop_selection')
 local function sendSelection(rig,p)
  local saved=approved.rigs[rig.key]
  if not saved or not saved.previousChoices then return end
  for _,who in ipairs(p and {p} or player.GetAll()) do
   local choice=who:GetInfo('cl_playermodel')
   if saved.previousChoices[choice] then
    who.MMDHLWorkshopChoice={from=choice,rig=rig}
    net.Start('mmdhl_workshop_selection') net.WriteString(choice) net.WriteString(rig.key) net.Send(who)
   end
  end
 end
 local function retired(id) return mmdhl.workshop and mmdhl.workshop.Replacement(id) end
 -- One name, for everybody or for one player. (Withdrawn or replaced meanwhile: not told.)
 local function announce(id,p)
  local entry=approved.assets[id] if not entry or retired(id) then return end
  net.Start('mmdhl_catalog') net.WriteString(id) net.WriteString(entry.name or id) if p then net.Send(p) else net.Broadcast() end
 end
 -- All of it for a player who has just joined. A guest is told some 8 kB every tenth of a second: the engine drops a player for whom 256 kB of
 -- reliable messages wait, and a host with some hundred saved characters has that much to tell (ADR 0584). The host's own client, which gets
 -- no briefs, is told everything at once, as it was.
 local AT_ONCE,EVERY=24,.1
 -- The public SendSharedCatalog() form broadcasts to everyone. Give it its
 -- own cancellation counter so it cannot interfere with one player's batches.
 local broadcast={}
 local function catalog(p)
  if p~=nil and not IsValid(p) then return end
  local recipient=p or broadcast
  local lines={}
  for id in pairs(approved.assets) do lines[#lines+1]=function() announce(id,p) end end
  for model,entry in pairs(mmdhl.actorRegistrations) do lines[#lines+1]=function()
   if mmdhl.actorRegistrations[model]==entry and not retired(entry.rig.asset) and not mmdhl.NewerActor(entry.rig) then mmdhl.SendActorRegistration(entry.rig,entry.arms,p) sendSelection(entry.rig,p) end
  end end
  local at,run=0,(recipient.MMDHLCatalogRun or 0)+1 recipient.MMDHLCatalogRun=run
  local portion=p and mmdhl.IsHost and mmdhl.IsHost(p) and #lines or AT_ONCE
  local function some()
   -- (Asked for again meanwhile: the later one goes on.)
   if (p and not IsValid(p)) or recipient.MMDHLCatalogRun~=run then return end
   for _=1,portion do at=at+1 if not lines[at] then return end lines[at]() end
   if lines[at+1] then timer.Simple(EVERY,some) end
  end
  some()
  if mmdhl.props and mmdhl.props.Catalog then mmdhl.props.Catalog(p) end
 end
 function mmdhl.ApproveAsset(p,id,name)
  if not game.SinglePlayer() and (not IsValid(p) or not p:IsAdmin()) then return false end
  approved.assets[id]={name=name,approvedBy=IsValid(p) and p:SteamID64() or 'console',approvedAt=os.time()}
  -- (Its carriers are told as they are made: PublishActor, MigrateWorkshopActors. Everybody was told everything again, for each model of a pack.)
  save() mmdhl.InvalidateSharedManifests() announce(id) return true
 end
 -- Models of a mounted Workshop package are approved by the server owner's choice of content.
 function mmdhl.ApproveWorkshopAsset(id,name,package)
  local entry=approved.assets[id]
  if entry and entry.approvedBy~='workshop' then return end
  if entry and entry.package==package then return end
  approved.assets[id]={name=name~='' and name or nil,approvedBy='workshop',package=package,approvedAt=os.time()}
  save() mmdhl.InvalidateSharedManifests() announce(id)
 end
 function mmdhl.PublishRig(rig,arms)
  if retired(rig.asset) then return end
  local new=false
  if not approved.assets[rig.asset] then if not game.SinglePlayer() then return end approved.assets[rig.asset]={name=rig.name,approvedBy='singleplayer',approvedAt=os.time()} new=true end
  -- Every spawn comes here twice, mostly with what is written already: the list is saved when something is new.
  local function put(key,entry)
   local old=approved.rigs[key]
   if old and old.asset==entry.asset and old.role==entry.role and old.arms==entry.arms and not old.workshopUpdate then return end
   approved.rigs[key]=entry new=true
  end
  local old=approved.rigs[rig.key]
  put(rig.key,{asset=rig.asset,role=rig.role,arms=arms and arms.key or (old and old.arms),previousChoices=old and old.previousChoices})
  if arms then put(arms.key,{asset=arms.asset,role='arms'}) end
  if new then save() end
 end
 mmdhl.SendSharedCatalog=catalog
 -- Arms previews (actors.lua) are served this session to whoever asks for them and never saved: each preview's rig
 -- had been written to approved.json and registered again at every map start (review finding 4). The newest 64 stay.
 mmdhl.previewRigs=mmdhl.previewRigs or {}
 function mmdhl.PublishPreviewRig(rig)
  if not istable(rig) or not isstring(rig.key) then return end
  mmdhl.previewRigs[rig.key]={asset=rig.asset,role='arms',at=SysTime()}
  local keys={} for key in pairs(mmdhl.previewRigs) do keys[#keys+1]=key end
  if #keys<=64 then return end
  table.sort(keys,function(a,b) return mmdhl.previewRigs[a].at<mmdhl.previewRigs[b].at end)
  for i=1,#keys-64 do mmdhl.previewRigs[keys[i]]=nil end
 end
 -- A saved rig's group: its model, role and voice. Of each group the newest 16 stay in approved.json and the newest 4
 -- are registered at a map's start (review finding 4: every size a client asked for had stayed, and each was
 -- registered at every map start); an arms rig stays while a kept rig names it.
 local KEEP_SAVED,KEEP_READY=16,4
 local function rigGroup(entry,rig)
  local profile=istable(rig) and istable(rig.animation) and rig.animation.profile
  return tostring(entry.asset)..'|'..tostring(entry.role)..'|'..(isstring(profile) and profile:find('_male$') and 'male' or 'female')
 end
 local function newestFirst(a,b) if a.time~=b.time then return a.time>b.time end return a.key<b.key end
 -- A saved rig's whole manifest. A map's start needs only briefs of them (mmdhl.RigBrief, carrier.lua): PruneRigs and
 -- the restoration decoded every saved rig there (298 of about 230 KB each took 1 s; ADR 0238, ADR 0515).
 local function readRig(key) return util.JSONToTable(file.Read('mmd_hotloader/rigs/'..key..'/rig.json','DATA') or '') end
 -- Rebuild the carrier for the new mesh. Its compiled model, material archive and rig key all
 -- depend on the asset. The old sidecars still describe exactly what a save or dupe captured.
 local pendingUpdates,updateQueue={},{}
 local revisedRigs={}
 local function carrierOptions(id,rig,role,parts)
  local options,err=mmdhl.ActorOptions({role=role,gender=rig.animation and rig.animation.profile:find('_male$') and 'male' or 'female',
   scaleMultiplier=rig.scaleMultiplier,mass=rig.mass,armsParts=parts,boneMap=mmdhl.SavedBoneMap(id)})
  if not options then return nil,err end
  if not options.scaleMultiplier then options.scale=rig.scale*.0254 end
  return util.TableToJSON(options)
 end
 -- A multiplayer save may name a carrier whose Workshop approval ended. Restore the corresponding
 -- approved mesh with those options, without granting access to the withdrawn asset.
 function mmdhl.WorkshopRestoreTarget(old)
  if mmdhl.CanUseAsset(nil,old) then return end
  local w=mmdhl.workshop local id=w and w.Replacement(old)
  if id and w.candidates and w.candidates[old]==id and w.provided[w.Key('character',id)] and mmdhl.CanUseAsset(nil,id) then return id end
 end
 function mmdhl.RestoreWorkshopCarrier(rig)
  local id=mmdhl.WorkshopRestoreTarget(rig.asset)
  if not id then return nil,L'persistence.error.asset_not_approved' end
  local key=revisedRigs[rig.key] local kept=key and (mmdhl.rigs[key] or readRig(key))
  if kept and kept.asset==id then return kept end
  local json,err=carrierOptions(id,rig,rig.role,rig.armsParts)
  if not json then return nil,err end
  local new,why=mmdhl.Decode(native.PrepareCarrier(id,json))
  if not new or new.asset~=id or not mmdhl.RememberRig(new) then return nil,why or L'persistence.error.carrier_outdated' end
  revisedRigs[rig.key]=new.key return new
 end
 local function rebuildCarrier(id,rig,role,parts)
  local json,err=carrierOptions(id,rig,role,parts)
  if not json then return nil,err end
  local deadline=SysTime()+30
  while true do
   local ready,why=native.RequestCarrierFit(id,json)
   if ready then return mmdhl.Decode(native.PrepareCarrier(id,json)) end
   if ready~=false or SysTime()>=deadline then return nil,why or 'carrier fit timed out' end
   coroutine.yield()
  end
 end
 local function replaceRig(old,id,key)
  local entry=approved.rigs[key] local rig=entry and readRig(key)
  if not rig or rig.asset~=old then return end
  local new,err=rebuildCarrier(id,rig,entry.role)
  local arms
  if new and entry.arms then
   local prior=readRig(entry.arms)
   if prior then arms,err=rebuildCarrier(id,prior,'arms',prior.armsParts) end
  end
  -- The package or the player's choice can change while a native fit is running.
  if retired(old)~=id or approved.rigs[key]~=entry or not mmdhl.CanUseAsset(nil,id) then return end
  if not new or (entry.arms and not arms) or not mmdhl.PublishActorEntry(new,arms) then
   ErrorNoHalt('[Model Hotloader workshop] Could not update '..entry.role..' '..key..': '..tostring(err or 'carrier unavailable')..'\n')
   return
  end
  mmdhl.PublishRig(new,arms)
  if entry.role=='player' then
   local saved=approved.rigs[new.key]
   saved.previousChoices=saved.previousChoices or {}
   for choice in pairs(entry.previousChoices or {}) do saved.previousChoices[choice]=true end
   saved.previousChoices['mmd_'..key:sub(1,16)]=true
  end
  approved.rigs[key]=nil
  if entry.arms then
   local used=false for _,other in pairs(approved.rigs) do if other.arms==entry.arms then used=true break end end
   if not used then approved.rigs[entry.arms]=nil end
  end
  save()
  revisedRigs[key]=new.key
  if arms then revisedRigs[entry.arms]=arms.key end
  mmdhl.UnregisterActor(rig.model)
  mmdhl.SendActorRegistration(new,arms) sendSelection(new)
 end
 -- Refit one previously published character at a time, only its saved actor roles. A failed
 -- fit leaves the original registration record on disk for the next scan.
 local function runUpdate()
  local job=updateQueue[1] if not job then return end
  local function finish(err)
   if err then ErrorNoHalt('[Model Hotloader workshop] '..tostring(err)..'\n') end
   pendingUpdates[job.old]=nil table.remove(updateQueue,1)
   if updateQueue[1] then timer.Simple(0,runUpdate) end
  end
  if retired(job.old)~=job.id or not mmdhl.CanUseAsset(nil,job.id) then finish() return end
  mmdhl.LoadAsset(job.id,function(info,err)
   if not info then finish(err) return end
   local worker=coroutine.create(function()
    for _,key in ipairs(job.keys) do
     if retired(job.old)~=job.id or not mmdhl.CanUseAsset(nil,job.id) then return end
     replaceRig(job.old,job.id,key) coroutine.yield()
    end
    mmdhl.SendCatalogWithdrawal(false,{job.old})
   end)
   local function step()
    local ok,why=coroutine.resume(worker)
    if not ok then finish(why)
    elseif coroutine.status(worker)=='dead' then finish()
    else timer.Simple(.05,step) end
   end
   step()
  end)
 end
 function mmdhl.MigrateWorkshopActors(old,id)
  mmdhl.readiness.ReplaceUse(old,id)
  if pendingUpdates[old] then return end
  local keys={}
  for key,entry in pairs(approved.rigs) do
   if entry.asset==old and (entry.role=='player' or entry.role=='citizen' or entry.role=='combine') then keys[#keys+1]=key end
  end
  if #keys==0 then return end
  pendingUpdates[old]=true updateQueue[#updateQueue+1]={old=old,id=id,keys=keys}
  if #updateQueue==1 then runUpdate() end
 end
 function mmdhl.PruneRigs()
  local groups,used,changed={},{},false
  for key,entry in pairs(approved.rigs) do
   if not istable(entry) or not isstring(entry.asset) or (not approved.assets[entry.asset] and not entry.workshopUpdate) then approved.rigs[key]=nil changed=true
   elseif entry.role~='arms' then
    local rig,time=mmdhl.RigBrief(key)
    if not istable(rig) then approved.rigs[key]=nil changed=true
    else local g=rigGroup(entry,rig) groups[g]=groups[g] or {} groups[g][#groups[g]+1]={key=key,time=time} end
   end
  end
  for _,list in pairs(groups) do
   table.sort(list,newestFirst)
   for i,item in ipairs(list) do
    if i>KEEP_SAVED then approved.rigs[item.key]=nil changed=true
    elseif approved.rigs[item.key].arms then used[approved.rigs[item.key].arms]=true end
   end
  end
  for key,entry in pairs(approved.rigs) do if entry.role=='arms' and not used[key] then approved.rigs[key]=nil changed=true end end
  return changed
 end
 hook.Add('InitPostEntity','MMDHL.RestorePublishedActors',function()
  if mmdhl.PruneRigs() then save() end
  local entries,groups={},{}
  for id,entry in pairs(approved.rigs) do if entry.role~='ragdoll' and entry.role~='arms' and approved.assets[entry.asset] then
   local r,time=mmdhl.RigBrief(id)
   local a=entry.arms and mmdhl.RigBrief(entry.arms) or nil
   if mmdhl.IsLoadableRig(r) and (not entry.arms or mmdhl.IsLoadableRig(a)) and mmdhl.InCache('rigs/'..id..'/carrier.gma') then
    local g=rigGroup(entry,r) groups[g]=groups[g] or {} groups[g][#groups[g]+1]={key=id,time=time,rig=r,arms=a}
   end
  end end
  for _,list in pairs(groups) do
   table.sort(list,newestFirst)
   for i=1,math.min(#list,KEEP_READY) do entries[#entries+1]={rig=list[i].rig,arms=list[i].arms} end
  end
  -- The player's own client reads the same briefs a moment later, for its menus.
  mmdhl.SaveRigIndex()
  -- Every map publishes each saved character; on a dedicated server the most recently used are made ready now and
  -- the others right before their first use; a game a player hosts readies each at its first use (mmdhl.readiness in
  -- actors.lua, ADR 0099, ADR 0326).
  if mmdhl.RestoreActors then mmdhl.RestoreActors(entries) return end
  for _,e in ipairs(entries) do
   mmdhl.MountPackage('data/mmd_hotloader/rigs/'..e.rig.key..'/carrier.gma') if e.arms then mmdhl.MountPackage('data/mmd_hotloader/rigs/'..e.arms.key..'/carrier.gma') end
   mmdhl.RegisterActor(e.rig,e.arms)
  end
 end)
else
 mmdhl.sharedAssets=mmdhl.sharedAssets or {}
 -- What is to be fetched, one at a time (ADR 0584). A server tells of every character it has saved, a hundred and more in some games: they are
 -- noted (actors.lua) and nothing is fetched for that. Somebody is fetched when they stand there, and whoever stands nearest comes first.
 local queue,requests={},{} local current local pause=0
 -- Whoever could not be fetched is not asked for again at every look at them: after 5 s, 15 s, 45 s and so on up to five minutes. One whose
 -- transfer the player has cancelled is left alone until he asks for them himself.
 local refused={}
 local stopped=false
 local GONE,PROPS=10,1000*1000
 local function name(request) return request.kind=='static' and 'prop:'..request.id or request.id end
 function mmdhl.FinishShareRequest(ok,err)
  local request=current current=nil
  if not request then return end
  requests[name(request)]=nil
  if request.kind~='static' then
   if ok then refused[request.id]=nil
   else
    local r=refused[request.id] or {n=0} refused[request.id]=r
    r.n=r.n+1 r.why=err r.at=RealTime() r.till=stopped and math.huge or RealTime()+math.min(5*3^(r.n-1),300)
   end
  end
  for _,cb in ipairs(request.callbacks) do cb(ok,err) end
  if ok and request.kind~='static' then hook.Run('MMDHL.CharacterFetched',request.id) end
 end
 -- How it goes with a carrier that is not on this computer: 'fetching' and how much of it is here, 'waiting', or 'refused' and why.
 function mmdhl.ShareOf(id)
  if current and current.id==id then local status=mmdhl.shareStatus return 'fetching',status and status.progress or 0 end
  local no=refused[id] if no and RealTime()<no.till then return 'refused',no.why end
  return 'waiting'
 end
 -- Whom next: what the player asked for himself, then whoever stands there, the nearest first, then the others in their order. Somebody
 -- who has gone out of sight meanwhile is not fetched: they ask again when they are back.
 local function choose(now)
  local best,rank
  for i=#queue,1,-1 do
   local r=queue[i]
   if r.seen and #r.callbacks==0 and not r.shown and now-r.seen>GONE then table.remove(queue,i) requests[name(r)]=nil
   else
    local at=r.kind=='static' and PROPS or (r.shown or #r.callbacks>0) and -1 or r.seen and r.far or math.huge
    if not best or at<=rank then best,rank=r,at end
   end
  end
  for i,r in ipairs(queue) do if r==best then table.remove(queue,i) break end end
  return best
 end
 -- The server has withdrawn a character: whatever was still to be fetched of them is not any more.
 local function withdraw(asset)
  for i=#queue,1,-1 do
   local r=queue[i]
   if r.kind~='static' and (r.id==asset or r.asset==asset) then
    table.remove(queue,i) requests[name(r)]=nil
    for _,cb in ipairs(r.callbacks) do cb(false,L'share.error.model_not_approved') end
   end
  end
  local state=incoming[peerKey]
  if state and state.manifest.asset==asset or not state and current and current.kind~='static' and (current.id==asset or current.asset==asset) then
   cancel(nil,L'share.error.model_not_approved',true)
  end
 end
 function mmdhl.RequestSharedProp(id,callback)
  if not isstring(id) or #id~=64 or id:find('[^a-f0-9]') then if callback then callback(false,L'share.error.invalid_prop_id') end return end
  if game.SinglePlayer() then if callback then callback(true) end return end
  local r=requests['prop:'..id]
  if not r then r={id=id,kind='static',callbacks={}} requests['prop:'..id]=r queue[#queue+1]=r end
  if callback then r.callbacks[#r.callbacks+1]=callback end
 end
 function mmdhl.PublishProp(id)
  if not IsValid(LocalPlayer()) or not LocalPlayer():IsAdmin() then return false,L'share.error.admin_share_props' end
  local manifest,err=mmdhl.Decode(native.PropSharedManifest(id)) if not manifest then return false,err end
  progress(L('share.progress.sharing',{name=manifest.name}),0) return offer(nil,manifest,true)
 end
 -- ent: who stands there and has nothing of this carrier to be drawn with. They ask at every look (instances.lua). callback: the player asked.
 function mmdhl.RequestSharedRig(id,callback,ent)
  if not isstring(id) or (#id~=32 and #id~=64) or id:find('[^a-f0-9]') then if callback then callback(false,L'share.error.invalid_asset_id') end return end
  if game.SinglePlayer() then if callback then callback(true) end return end
  local no=refused[id]
  if no then if callback then refused[id]=nil elseif RealTime()<no.till then return end end
  local r=requests[id]
  if not r then r={id=id,callbacks={}} requests[id]=r queue[#queue+1]=r end
  if callback then r.callbacks[#r.callbacks+1]=callback end
  local me=LocalPlayer()
  if IsValid(ent) and IsValid(me) then
   local now,far=RealTime(),ent==me and 0 or me:EyePos():DistToSqr(ent:GetPos())
   -- (Several can wear one carrier: the nearest of them counts.)
   if not r.farAt or now-r.farAt>.5 or far<r.far then r.far,r.farAt=far,now end
   r.seen=now r.asset=ent:GetNW2String('MMDHLAsset','')
  end
 end
 -- A menu shows a character that is not here (a model panel's preview): the player asks for them, also after Cancel. Whoever it showed before
 -- and is not under way yet makes room: a selector that makes a model of everybody it lists fetches the last one, not all.
 function mmdhl.ShowSharedRig(id)
  for i=#queue,1,-1 do
   local r=queue[i]
   if r.shown and r.id~=id then
    r.shown=nil if not r.seen and #r.callbacks==0 then table.remove(queue,i) requests[name(r)]=nil end
   end
  end
  local no=refused[id] if no and (no.till==math.huge or RealTime()-no.at>5) then refused[id]=nil end
  mmdhl.RequestSharedRig(id)
  if requests[id] then requests[id].shown=true end
 end
 function mmdhl.PublishAsset(id)
  if not IsValid(LocalPlayer()) or not LocalPlayer():IsAdmin() then return false,L'share.error.admin_publish_models' end
  local manifest,err=mmdhl.Decode(native.GetSharedManifest(id,'[]',true)) if not manifest then return false,err end
  progress(L('share.progress.publishing',{name=manifest.name}),0) return offer(nil,manifest,true)
 end
 function mmdhl.CancelSharedTransfer() stopped=true cancel(nil,L'share.cancelled',true) stopped=false end
 -- An offer answers the current request only when it carries what was asked
 -- for; any other is the late answer to a request cancelled before it arrived.
 matchesRequest=function(manifest)
  local request=current
  if not request or not istable(manifest) then return false end
  if request.kind=='static' then return manifest.kind=='static' and manifest.asset==request.id end
  if manifest.kind~=nil then return false end
  if #request.id==64 then return manifest.asset==request.id end
  if not istable(manifest.files) then return false end
  for _,item in ipairs(manifest.files) do if istable(item) and item.path=='rigs/'..request.id..'/rig.json' then return true end end
  return false
 end
 -- A request the server refused while busy or rate limited is asked again shortly.
 local transient={[mmdhl.I18n.Token('share.error.busy')]=true,[mmdhl.I18n.Token('share.error.throttled')]=true}
 retryRequest=function(reason)
  local request=current
  if not request or not transient[reason] or (request.retries or 0)>=10 then return false end
  -- (It is this player who waits a moment, whomever they ask for: nobody else is asked for meanwhile.)
  request.retries=(request.retries or 0)+1 pause=RealTime()+1 current=nil table.insert(queue,1,request)
  return true
 end
 hook.Add('Think','MMDHL.SharedQueue',function()
  if current and RealTime()-current.time>60 and not incoming[peerKey] then cancel(nil,L'share.error.no_package',true) end
  if current or incoming[peerKey] or outgoing[peerKey] or #queue==0 or RealTime()<pause then return end
  local request=choose(RealTime()) if not request then return end
  current=request current.time=RealTime()
  -- Said once: what the names without a body are.
  if request.seen and not mmdhl.fetchingTold then mmdhl.fetchingTold=true notification.AddLegacy(L'share.hint',NOTIFY_HINT,12) end
  message(nil,current.kind=='static' and 'request_prop' or 'request',0) net.WriteString(current.id) send() progress(current.kind=='static' and L'share.progress.requesting_prop' or L'share.progress.requesting_model',0)
 end)
 hook.Add('InitPostEntity','MMDHL.SharedCatalog',function() message(nil,'catalog',0) send() end)
 -- The server sends its catalog as one message per approved character, all at once: the library is built again once,
 -- on the next tick, not for every message (load-speedup round 2, ADR 0238). In single-player the library leaves the
 -- shared catalog out (library.lua), so it is not built again for it at all.
 local function catalogChanged()
  local library=mmdhl.library
  if not library or game.SinglePlayer() then return end
  if isfunction(library.RequestRefresh) then library.RequestRefresh() else library.Relist() end
 end
 net.Receive('mmdhl_catalog',function()
  local id,name=net.ReadString(),net.ReadString() if #id~=64 or id:find('[^a-f0-9]') then return end
  mmdhl.sharedAssets[id]={id=id,name=name,settings={},shared=true,info={vertices=0}}
  catalogChanged()
 end)
 -- Approvals the server withdrew (a Workshop package gone, a model forgotten).
 net.Receive('mmdhl_catalog_forget',function()
  local static,ids=net.ReadBool(),{}
  for i=1,net.ReadUInt(8) do ids[i]=net.ReadString() end
  if static then if mmdhl.props and mmdhl.props.library then mmdhl.props.library.Withdraw(ids) end return end
  for _,id in ipairs(ids) do mmdhl.sharedAssets[id]=nil withdraw(id) if mmdhl.UnregisterAsset then mmdhl.UnregisterAsset(id) end end
  catalogChanged()
 end)
end
net.Receive('mmdhl_share',function(_,p)
 local command,token=net.ReadString(),net.ReadUInt(32) local k=key(p)
 local function refuse(why) message(p,'error',0) net.WriteString(why) send(p) end
 if command=='catalog' and SERVER then
  if RealTime()>=(p.MMDHLCatalogAt or 0) then p.MMDHLCatalogAt=RealTime()+5 mmdhl.SendSharedCatalog(p) end
  -- The host's client asks from its InitPostEntity. It no longer starts anything else: a game a player hosts makes no
  -- saved character ready ahead (actors.lua, ADR 0326; ADR 0238 made them ready from this ask on).
  return
 end
 -- Requests are refused while this peer has a transfer, before any file is hashed.
 if command=='request' and SERVER then
  local id=net.ReadString() local asset,rigs=id,{}
  if #id==32 then local r=mmdhl.approved.rigs[id] or mmdhl.previewRigs and mmdhl.previewRigs[id] if not r then refuse(L'share.error.rig_not_published') return end asset=r.asset rigs={id} if r.arms then rigs[#rigs+1]=r.arms end end
  if not mmdhl.CanUseAsset(p,asset) then refuse(L'share.error.model_not_approved') return end
  if outgoing[k] or incoming[k] then refuse(L'share.error.busy') return end
  local manifest,err=sharedManifest(p,asset..':'..table.concat(rigs,','),function() return mmdhl.CharacterManifest(asset,rigs) end)
  if not manifest then refuse(err or L'share.error.model_unavailable') return end
  local ok,e=offer(p,manifest,false) if not ok then refuse(e) end return
 end
 if command=='request_prop' and SERVER then
  local id=net.ReadString() local P=mmdhl.props
  if not P.ValidID(id) or not P.CanUse(p,id) or not native.PropHas(id) then refuse(L'share.error.prop_not_shared') return end
  if outgoing[k] or incoming[k] then refuse(L'share.error.busy') return end
  local manifest,err=sharedManifest(p,'prop:'..id,function() return mmdhl.Decode(native.PropSharedManifest(id)) end)
  if not manifest then refuse(err or L'share.error.prop_unavailable') return end
  P.Load(id,function(info) if info and IsValid(p) then P.SendCollision(p,id) end end)
  local ok,e=offer(p,manifest,false) if not ok then refuse(e) end return
 end
 if command=='upload' or command=='offer' then
  if (SERVER and (command~='upload' or not IsValid(p) or not p:IsAdmin())) or (CLIENT and command~='offer') then return end
  if SERVER and incoming[k] then cancel(p,L'share.error.queue_busy',true) return end
  local size=net.ReadUInt(16) if size>60000 then return end
  local bytes=util.Decompress(net.ReadData(size) or '',16*1024*1024) local manifest=bytes and util.JSONToTable(bytes)
  -- Decline a late offer (its request was cancelled) without touching a transfer.
  if CLIENT and not matchesRequest(manifest) then message(p,'cancel',token) net.WriteString(L'share.cancelled_short') send(p) return end
  if incoming[k] then cancel(p,L'share.error.queue_busy',true) return end
  local ok,err=accept(p,token,manifest) if not ok then message(p,'error',token) net.WriteString(err) send(p) end return
 end
 if command=='file' then
  local state=outgoing[k] if not state or state.token~=token then return end
  local index=net.ReadUInt(16) local item=state.manifest.files[index]
  state.requested=state.requested or {}
  if not item or state.requested[index] or (state.wireSize and state.acked~=state.wireSize) then cancel(p,L'share.error.invalid_file_request',true) return end
  state.requested[index]=true
  releaseExport(state)
  -- (The archive that this one could not make: now it has to be read.)
  state.digest=nil
  if item.sha256==nil then
   local digest,why=archiveHash(p,state.manifest.asset,item) if not digest then cancel(p,why,true) return end
   state.digest=digest
  end
  local handle,err=native.StartSharedExport(item.path,item.size,item.sha256 or state.digest or '')
  if not handle then cancel(p,err,true) return end
  state.export=handle state.index=index state.sent=0 state.acked=0 state.wireSize=nil state.phase='packing' state.time=RealTime() return
 end
 if command=='fileinfo' then
  local state=incoming[k] if not state or state.token~=token then return end
  local index,size,digest=net.ReadUInt(16),net.ReadUInt(32),net.ReadString() local item=state.manifest.files[state.index]
  if item and not item.sha256 and isstring(digest) and #digest==64 and not digest:find('[^a-f0-9]') then item.sha256=digest end
  if index~=state.index or state.handle or not item or not item.sha256 or size<80 or size>item.size+80+8*math.ceil(item.size/1048576) then cancel(p,L'share.error.invalid_compressed_metadata',true) return end
  local handle,err=native.BeginSharedFile(item.path,item.size,item.sha256,size)
  if not handle then cancel(p,err,true) return end
  state.handle=handle state.wireSize=size state.offset=0 state.phase='receiving' state.time=RealTime() return
 end
 if command=='ack' then
  local state=outgoing[k] if not state or state.token~=token then return end
  local index,offset=net.ReadUInt(16),net.ReadUInt(32)
  if index~=state.index then return end
  if offset<state.acked or offset>state.sent then cancel(p,L'share.error.invalid_ack',true) return end
  state.acked=offset state.time=RealTime() return
 end
 if command=='chunk' then
  local state=incoming[k] if not state or state.token~=token then return end
  local index,offset,size=net.ReadUInt(16),net.ReadUInt(32),net.ReadUInt(16)
  if not state.handle or state.committing or index~=state.index or offset~=state.offset or size==0 or size>CHUNK or size>state.wireSize-offset then cancel(p,L'share.error.out_of_order',true) return end
  local bytes=net.ReadData(size)
  if not bytes or #bytes~=size then cancel(p,L'share.error.truncated_chunk',true) return end
  local ok,err=native.AppendSharedChunk(state.handle,offset,bytes)
  if not ok then cancel(p,err,true) return end
  state.offset=offset+size state.time=RealTime() state.wireBytes=state.wireBytes+size local item=state.manifest.files[index]
  message(p,'ack',token) net.WriteUInt(index,16) net.WriteUInt(state.offset,32) send(p)
  local seconds=math.max(.1,RealTime()-state.started)
  progress(L('share.progress.downloading',{name=state.manifest.name,speed=string.format('%.1f',state.wireBytes/1048576/seconds)}),math.min(1,(state.completed+item.size*state.offset/state.wireSize)/math.max(1,state.total)))
  if state.offset==state.wireSize then
   local started,reason=native.CommitSharedFile(state.handle) if not started then cancel(p,reason,true) return end
   state.committing=true state.phase='verifying' progress(L('share.progress.verifying',{name=state.manifest.name}),math.min(1,(state.completed+item.size)/math.max(1,state.total)))
  end return
 end
 if command=='checking' then
  local state=outgoing[k] if CLIENT and state and state.token==token and state.upload then state.phase='checking' state.time=RealTime() progress(L'share.progress.upload_verified',1) end return
 end
 if command=='done' then
  local state=outgoing[k] if state and state.token==token then record(state,'send',true) releaseExport(state) outgoing[k]=nil if CLIENT then progress(L('share.progress.upload_approved',{name=state.manifest.name}),1) end end return
 end
 if command=='cancel' or command=='error' then
  local state=incoming[k] or outgoing[k] local reason=net.ReadString()
  if (state and state.token==token) or (token==0 and not state) then
   if CLIENT and token==0 and retryRequest(reason) then return end
   cancel(p,mmdhl.Localize(reason),false)
  end
 end
end)
-- Compression/decompression runs off-thread. Only short reads, bounded net
-- messages and completion publication run on the engine thread.
hook.Add('Think','MMDHL.TransferPump',function()
 for k,state in pairs(outgoing) do
  local p=SERVER and k or nil
  if state.export then
   if not state.wireSize then
    local size,err=native.GetSharedExportSize(state.export)
    if err then cancel(p,err,true)
    elseif size and size>0 then
     state.wireSize=size state.phase='sending' state.rawBytes=state.rawBytes+state.manifest.files[state.index].size
     message(p,'fileinfo',state.token) net.WriteUInt(state.index,16) net.WriteUInt(size,32) net.WriteString(state.digest or '') send(p)
    end
   end
   if outgoing[k]==state and state.wireSize then
    for _=1,3 do
     local count=math.min(CHUNK,state.wireSize-state.sent)
     if count<=0 or state.sent-state.acked+count>WINDOW then break end
     local bytes,err=native.ReadSharedExport(state.export,state.sent,count)
     if not bytes then cancel(p,err,true) break end
     message(p,'chunk',state.token) net.WriteUInt(state.index,16) net.WriteUInt(state.sent,32) net.WriteUInt(#bytes,16) net.WriteData(bytes,#bytes) send(p)
     state.sent=state.sent+#bytes state.wireBytes=state.wireBytes+#bytes state.time=RealTime()
    end
    if CLIENT then progress(L('share.progress.publishing',{name=state.manifest.name}),math.min(1,state.sent/math.max(1,state.wireSize))) end
   end
  end
 end
 for k,state in pairs(incoming) do
  local p=SERVER and k or nil
  if state.checking then nextFile(p,state)
  elseif state.generating then
   -- (A slow computer needs minutes for an archive: nobody is late meanwhile. Given up after ten, should a build never end.)
   state.buildFrom=state.buildFrom or RealTime() if RealTime()-state.buildFrom<600 then state.time=RealTime() end
   local size,err=native.GetSharedExportSize(state.generating)
   if err or (size and size>0) then
    native.ReleaseSharedExport(state.generating) state.generating=nil
    local item=state.manifest.files[state.derivedIndex]
    local matches
    if err then matches=false elseif item.sha256 then matches=native.SharedFileMatches(item.path,item.size,item.sha256) else matches=mmdhl.CacheSize(item.path)==item.size end
    if matches then state.generatedBytes=item.size state.completed=state.completed+item.size finish(p,state)
    else state.derivedFallback=true requestFile(p,state,state.derivedIndex) end
   end
  elseif state.committing then
  local p=SERVER and k or nil
  local done,err=native.PollSharedCommit(state.handle)
  if err then cancel(p,err,true)
  elseif done then
   state.handle=nil state.committing=nil local item=state.manifest.files[state.index]
   state.completed=state.completed+item.size state.rawBytes=state.rawBytes+item.size state.index=state.index+1 state.time=RealTime() nextFile(p,state)
  end
 end end
end)
function mmdhl.GetTransferDiagnostics(p)
 local k=key(p) local state=incoming[k] or outgoing[k]
 return state and statistics(state,incoming[k] and 'receive' or 'send',false) or mmdhl.lastTransfer
end
if CLIENT then
 concommand.Add('mmdhl_share_cancel',mmdhl.CancelSharedTransfer)
 hook.Add('MMDHL.ShareProgress','MMDHL.ShareBanner',function(status)
  if not IsValid(mmdhl.shareBanner) then
   local panel=vgui.Create('DPanel') mmdhl.shareBanner=panel panel:SetSize(560,104)
   panel:ParentToHUD() panel:SetMouseInputEnabled(true)
   panel.Paint=function(self,w,h)
    local s=mmdhl.shareStatus or {} draw.RoundedBox(6,0,0,w,h,Color(23,35,50,238))
    draw.SimpleText(L'share.banner.title','DermaDefaultBold',14,12,color_white)
    draw.SimpleText(s.text or L'share.banner.waiting','DermaDefault',14,37,color_white)
    surface.SetDrawColor(57,73,91) surface.DrawRect(14,72,w-28,10)
    surface.SetDrawColor(67,164,244) surface.DrawRect(14,72,(w-28)*math.Clamp(s.progress or 0,0,1),10)
   end
   local cancel=vgui.Create('DButton',panel) cancel:SetText(L'common.cancel') cancel:SetSize(70,25) cancel:SetPos(476,7) cancel.DoClick=function() mmdhl.CancelSharedTransfer() panel:Remove() end
   panel.Think=function(self) self:SetPos(20,ScrH()-self:GetTall()-30) if RealTime()-(mmdhl.shareStatus.time or 0)>6 and not incoming[peerKey] and not outgoing[peerKey] then self:Remove() end end
  end
 end)
end
hook.Add('Think','MMDHL.TransferTimeout',function()
 for p,state in pairs(incoming) do if RealTime()-state.time>60 then cancel(SERVER and p or nil,L'share.error.timed_out',true) end end
 -- The server may load an upload for up to a minute before it answers.
 -- And a guest who has every file so far and asks for none makes the material archive: a little longer than he may take for it (above), or it was
 -- made twice at once.
 for p,state in pairs(outgoing) do
  local idle=SERVER and (not state.export or state.wireSize~=nil and state.acked==state.wireSize)
  if RealTime()-state.time>(idle and 620 or state.phase=='checking' and 180 or 60) then cancel(SERVER and p or nil,L'share.error.timed_out',true) end end
end)
if SERVER then hook.Add('PlayerDisconnected','MMDHL.TransferDisconnect',function(p) cancel(p,'Disconnected',false) end) end
