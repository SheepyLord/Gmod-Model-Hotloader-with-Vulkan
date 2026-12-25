-- Workshop model packages. A package is a .gma exported from the library: a
-- manifest in data_static/mmdhl/packages/<id>.json and compressed cache files in
-- data_static/mmdhl/files/<sha256>.dat. Every realm that keeps a cache installs
-- the models of mounted packages with the verified shared-file transfer. Clients
-- label Workshop models, hide deleted ones until restored, and drop models whose
-- addon is no longer mounted. Packages marked "user" (demo models) are installed
-- once and then belong to the player like their own imports. A subscribed package
-- always provides its models: a model the player imported themselves is installed
-- again from the package and shown as its Workshop model, the player's settings
-- files kept aside (workshop/own) and put back if the package goes (R5).
local native=mmdhl.native
local L=mmdhl.L
local W=mmdhl.workshop or {}
mmdhl.workshop=W
include('mmdhl/workshop_updates.lua')
local PackageDir,FileDir='data_static/mmdhl/packages/','data_static/mmdhl/files/'
local StatePath='mmd_hotloader/workshop/state.json'
local Chunk=48*1024
local MaxPackageBytes=4*1048576
local ChunkBudget,VerifyBudget=.004,.003
-- A scan's share of a frame (the stutter round, 2026-12-03): its discovery and reconciliation look at every file of
-- every Workshop-provided model (a size and a time each, 2,000 and more in the user's game), which in one frame froze
-- the game for 0.24-10.7 s after a map's start, depending on how fast the disk answered. Paced, they yield once they
-- have used this much of a frame and go on in the next. The sizes are asked for without opening the files
-- (mmdhl.CacheSize): opened, one file used up a frame's share, and 10,000 took minutes.
local ScanBudget=.004
-- What a frame bears of it. A server that is behind runs several ticks in one frame, 48 after a map's load, and each of them
-- took these shares again: 200 ms in the frames that were late already.
-- (After a twentieth of a second they work in any case, should a game's RealTime ever stand still.)
local function onceAFrame(work)
 local at,ended=nil,0
 return function() if at~=RealTime() or SysTime()-ended>.05 then at=RealTime() work() ended=SysTime() end end
end
W.packages=W.packages or {}
W.origins=W.origins or {}
W.provided=W.provided or {}
W.failures=W.failures or {}
-- Models whose assembled files passed the native check this session (step), by key.
W.checked=W.checked or {}
local function hex(s,n) return isstring(s) and #s==n and not s:find('[^0-9a-f]') end
local function integer(v,low,high) return isnumber(v) and v%1==0 and v>=low and v<=high end
-- Keeps UTF-8 whole: never cut inside a multi-byte character.
local function clip(s,bytes)
 if #s<=bytes then return s end
 local cut=bytes while cut>0 and s:byte(cut+1)>=128 and s:byte(cut+1)<192 do cut=cut-1 end
 return s:sub(1,cut)
end
function W.CleanText(s,bytes,multiline)
 if not isstring(s) then return '' end
 if utf8.force then s=utf8.force(s) end
 s=s:gsub(multiline and '[%z\1-\8\11\12\14-\31\127]' or '[%z\1-\31\127]',multiline and '' or ' ')
 return clip(string.Trim(s),bytes)
end
function W.Key(kind,id) return (kind=='static' and 'static' or 'character')..':'..id end
local function split(key) return key:match('^(%a+):(%x+)$') end
-- The largest file a package may list, by kind (props as in sharing); nil: not allowed.
local function fileLimit(path)
 local id,name=path:match('^assets/(%x+)/([%w%.]+)$')
 if hex(id,64) then return name=='manifest.json' and 64*1048576 or name=='model.bin' and 1073741824 or nil end
 -- As native/packages.cpp: textures and props kept at full size (2.3.1) are larger.
 if hex(path:match('^textures/(%x+)%.png$'),64) then return 1073741824 end
 if hex(path:match('^static/assets/(%x+)%.gmdl$'),64) then return 2147483648 end
end
-- A package comes from any addon; nothing in it is trusted. Returns the package or nil and why.
function W.ValidatePackage(id,raw)
 if not hex(id,32) then return nil,'invalid package name' end
 if not isstring(raw) or #raw==0 or #raw>MaxPackageBytes then return nil,'package manifest missing or too large' end
 local p=util.JSONToTable(raw)
 if not istable(p) or p.format~='mmdhl-package' or p.version~=1 or p.id~=id then return nil,'not a model package of a supported version' end
 if p.install~='workshop' and p.install~='user' then return nil,'unknown install mode' end
 if not istable(p.items) or not istable(p.files) or #p.items==0 or #p.items>1000 then return nil,'package lists no models' end
 local package={id=id,install=p.install,title=W.CleanText(p.title,128),author=W.CleanText(p.author,128),description=W.CleanText(p.description,8000,true),
  created=integer(p.created,0,2^40) and p.created or 0,folder=W.CleanText(p.folder,80),items={},files={}}
 if package.title=='' then package.title=id:sub(1,8) end
 -- Every subscriber inflates and writes what a package declares: bound each file
 -- by its kind and by what its packed bytes can expand to, and the whole package.
 local total=0
 for path,f in pairs(p.files) do
  if not isstring(path) or not istable(f) or not integer(f.size,0,4294967295) or not hex(f.sha256,64) or not integer(f.packed,80,4294967295)
   or f.packed>f.size+80+8*math.ceil(f.size/1048576) then return nil,'invalid file entry' end
  local limit=fileLimit(path)
  if not limit then return nil,'package lists a forbidden file' end
  if f.size>limit then return nil,'file too large for its kind' end
  if f.size>math.max(1048576,f.packed*256) then return nil,'file expands too far beyond its packed size' end
  total=total+f.size
  package.files[path]={size=f.size,sha256=f.sha256,packed=f.packed}
 end
 if total>16*1073741824 then return nil,'package too large' end
 local seen={}
 for _,item in ipairs(p.items) do
  if not istable(item) or (item.kind~='character' and item.kind~='static') or not hex(item.asset,64) or not istable(item.files) then return nil,'invalid model entry' end
  local key=W.Key(item.kind,item.asset)
  if not seen[key] then
   seen[key]=true
   local files,found={},{}
   for _,path in ipairs(item.files) do
    if not isstring(path) or not package.files[path] or found[path] then return nil,'model lists an unknown file' end
    found[path]=true files[#files+1]=path
   end
   -- Only the raw imported data. Generated archives (which the game mounts) are rebuilt locally.
   if item.kind=='character' then
    local manifest,model='assets/'..item.asset..'/manifest.json','assets/'..item.asset..'/model.bin'
    if not found[manifest] or not found[model] then return nil,'character without model data' end
    for _,path in ipairs(files) do if path~=manifest and path~=model and not path:match('^textures/%x+%.png$') then return nil,'character lists a forbidden file' end end
   else
    local bundle='static/assets/'..item.asset..'.gmdl'
    if #files~=1 or files[1]~=bundle or package.files[bundle].sha256~=item.asset then return nil,'invalid static prop entry' end
   end
   for _,path in ipairs(files) do if path:match('^textures/') and package.files[path].sha256..'.png'~=path:match('([^/]+)$') then return nil,'texture does not match its hash' end end
   package.items[#package.items+1]={kind=item.kind,asset=item.asset,name=W.CleanText(item.name,100),files=files,settings=istable(item.settings) and item.settings or nil,
    key=item.key,source=item.source,arms=istable(item.arms) and item.arms or nil,fit=istable(item.fit) and item.fit or nil,terms=istable(item.terms) and item.terms or nil}
  end
 end
 return package
end
-- Per-model settings from a package, reduced to known keys and ranges.
function W.ItemSettings(item)
 local s=istable(item.settings) and item.settings or {}
 local out={name=item.name~='' and item.name or nil}
 if item.kind=='character' then
  local scale=istable(s.spawn) and tonumber(s.spawn.scaleMultiplier)
  if scale then out.spawn={scaleMultiplier=math.Clamp(scale,.1,4)} end
  local b=istable(s.bodygroups) and s.bodygroups
  if b and istable(b.presets) then
   local presets,count={},0
   for key,preset in pairs(b.presets) do
    local name=W.CleanText(tostring(key),64)
    if name~='' and istable(preset) and istable(preset.visible) and count<64 then
     local visible={}
     for index,v in pairs(preset.visible) do local i=tonumber(index) if i and i>=1 and i<=512 and i%1==0 then visible[i]=v==true end end
     presets[name]={visible=visible} count=count+1
    end
   end
   if count>0 then out.bodygroups={presets=presets,default=isstring(b.default) and presets[W.CleanText(b.default,64)] and W.CleanText(b.default,64) or nil} end
  end
 else
  local scale=istable(s.spawn) and tonumber(s.spawn.scale)
  if scale then out.spawn={scale=math.Clamp(scale,.05,20)} end
 end
 return out
end
function W.ItemArms(item)
 if item.kind~='character' or not istable(item.arms) then return nil end
 local out=mmdhl.CleanArmsParts(item.arms)
 return next(out)~=nil and out or nil
end
-- A model's saved fit (fit_overrides/<id>.json): collision corrections (bodies), the bone
-- window's pins (boneMap) and a physics default (mass, physics). Each part is optional:
-- pins are often saved alone, and new pins drop the corrections made for the old bones.
-- A part that is there must have its type, pins must name assignable parts with whole
-- bone numbers (the bone window's rules), and the fit must hold at least one part.
function W.ItemFit(item)
 local f=item.kind=='character' and istable(item.fit) and item.fit
 if not f or f.version~=3 or (f.generator~=14 and f.generator~=15 and f.generator~=18) or #util.TableToJSON(f)>512*1024 then return nil end
 for _,key in ipairs({'bodies','excludedMaterials','physics','editor'}) do if f[key]~=nil and not istable(f[key]) then return nil end end
 if f.mass~=nil and not isnumber(f.mass) then return nil end
 if f.boneMap~=nil then
  local BM=mmdhl.boneMapper
  if not (istable(BM) and isfunction(BM.CleanPins) and BM.CleanPins(f.boneMap)) then return nil end
  for _,bone in pairs(f.boneMap) do if not isnumber(bone) then return nil end end
 end
 local pinned=istable(f.boneMap) and next(f.boneMap)~=nil
 if not (f.bodies or pinned or f.physics or f.mass or (f.excludedMaterials and next(f.excludedMaterials)~=nil)) then return nil end
 return f
end
local function inCache(kind,id)
 if kind=='static' then return file.Exists('mmd_hotloader/static/assets/'..id..'.gmdl','DATA') end
 return file.Exists('mmd_hotloader/assets/'..id..'/manifest.json','DATA') and file.Exists('mmd_hotloader/assets/'..id..'/model.bin','DATA')
end
W.InCache=inCache
-- What a package says of a character's files that an update rewrites in place (ADR 0278): its manifest.json and
-- model.bin keep their paths from one build to the next, often their sizes too (vertices, weights, UVs or morphs
-- edited), while a texture is named by its own SHA-256 and a prop's bundle is its asset id, so a changed one of those
-- is a new file. An install record keeps these hashes; a package that lists others installs the model again.
local function sums(item,package)
 if not item or item.kind~='character' then return nil end
 local out={}
 for _,path in ipairs(item.files) do if path:match('^assets/') then out[path]=package.files[path].sha256 end end
 return out
end
local function sameSums(a,b)
 if not istable(a) or not istable(b) then return false end
 for path,sha in pairs(a) do if b[path]~=sha then return false end end
 for path in pairs(b) do if a[path]==nil then return false end end
 return true
end
local stateOnDisk=false
local function loadState()
 local s=util.JSONToTable(file.Read(StatePath,'DATA') or '',true,true)
 if not istable(s) or s.version~=1 or not istable(s.assets) then s={version=1,assets={}}
 else stateOnDisk=true end
 return s
end
W.state=W.state or loadState()
local SaveTimer='MMDHL.WorkshopSave'
local savedJournal=W.state.packJournal
local function saveState()
 timer.Remove(SaveTimer) file.CreateDir('mmd_hotloader/workshop')
 stateOnDisk=file.Write(StatePath,util.TableToJSON(W.state))==true
 if stateOnDisk then savedJournal=W.state.packJournal end
end
-- A record that may wait a moment (a model installed, files hashed again): one write for a burst of them. A record
-- lost to a crash costs only a check: an install without it is resumed, files without their times are hashed again.
local function saveStateSoon() if not timer.Exists(SaveTimer) then timer.Create(SaveTimer,1,1,saveState) end end
hook.Add('ShutDown','MMDHL.WorkshopSave',function() if timer.Exists(SaveTimer) then saveState() end end)
local function itemFor(package,kind,id) for _,item in ipairs(package and package.items or {}) do if item.kind==kind and item.asset==id then return item end end end
-- A pack can use one texture on hundreds of models. Share a successful metadata lookup only
-- within this resume of the scan. A yield or a new scan always asks the filesystem again.
local scanSizes,scanTimes
local function fileTime(path) return file.Time('mmd_hotloader/'..path,'DATA') end
local function sample(path,read,cache)
 if cache and path:sub(1,9)=='textures/' then
  local value=cache[path]
  if value==nil then
   value=read(path)
   if value and value>0 then cache[path]=value end
  end
  return value
 end
 return read(path)
end
-- Installed means every file the package lists. A model file arrives before its
-- textures, so an install that stopped part way (a failed texture, a closed
-- game) looks cached but has no completion record: it resumes on the next scan.
-- Files of a model this addon installed must also keep their sizes (verify hashes
-- those modified since); the player's own import of the model only needs every file.
local function complete(item,package,installed,pace)
 -- ValidatePackage requires both the model and its manifest (or the prop bundle) in this
 -- list. An installed model checks their sizes here, so no separate Exists calls are needed.
 if not item or (not installed and not inCache(item.kind,item.asset)) then return false end
 for _,path in ipairs(item.files) do
  if pace then pace() end
  if installed then if sample(path,mmdhl.CacheSize,pace and scanSizes)~=package.files[path].size then return false end
  elseif not file.Exists('mmd_hotloader/'..path,'DATA') then return false end
 end
 return true
end
-- The package a model is shown under: prefer one that installs as Workshop content.
local function provider(key)
 local list=W.provided[key] if not list then return end
 for _,id in ipairs(list) do if W.packages[id].install=='workshop' then return W.packages[id] end end
 return W.packages[list[1]]
end
function W.Origin(kind,id)
 local key=W.Key(kind,id) local rec=W.state.assets[key] local package=provider(key)
 if not package or not rec or not rec.installed or rec.adopted then return nil end
 local origin=W.origins[package.id] or {}
 return {package=package.id,title=origin.title or package.title,packageTitle=package.title,author=package.author,wsid=origin.wsid or '0',workshop=origin.workshop}
end
function W.IsHidden(kind,id)
 local rec=W.state.assets[W.Key(kind,id)]
 -- A replaced character stays listed on a server that offers it and not its replacement (H2, W.ServerKeepsOld).
 local replaced=rec~=nil and rec.replacement~=nil and not (kind=='character' and W.ServerKeepsOld and W.ServerKeepsOld(id))
 return (kind=='character' and W.waitingForInstall and W.waitingForInstall[id]) or (rec~=nil and (rec.hidden==true or replaced))
end
-- Deleted models whose package is still mounted, for the Deleted Workshop models view.
function W.Deleted(kind)
 local out={}
 for key,rec in pairs(W.state.assets) do
  local k,id=split(key)
  if rec.hidden and k==(kind=='static' and 'static' or 'character') and W.provided[key] then
   local package=provider(key) local item=itemFor(package,k,id) local origin=W.origins[package.id] or {}
   out[#out+1]={id=id,name=item and item.name~='' and item.name or rec.name or id:sub(1,12),title=origin.title or package.title,package=package.id,wsid=origin.wsid or '0',workshop=origin.workshop,author=package.author}
  end
 end
 table.sort(out,function(a,b) return a.name:lower()<b.name:lower() end)
 return out
end
W.revision=W.revision or 0
local function changed() W.revision=W.revision+1 hook.Run('MMDHL.WorkshopChanged') end
-- Installation, several models at once (ADR 0255). The main thread streams one file at a time from its package into
-- the native transfer, a bounded slice of each frame; the natives inflate, verify and write the files off the main
-- thread, a few at once; a model whose files are all in place has its asset check (off the main thread too), which
-- builds its Source materials and collision fit, the slow part. Models are taken ahead of their checks, so the next
-- ones' files arrive while earlier ones are checked, and checks run side by side on computers with the threads for
-- it. A file two models list (a shared texture) moves once: the other model waits for it and then finds it in place.
local queue,queued,active={}, {},{}
local streaming    -- the file read from its package now: {job,f,stream,handle,offset}
local commits={}   -- files the natives are writing: {job,f,handle}
local moving={}    -- path -> true while a file is streamed or written
local written={}   -- path -> {size,time}: written and verified this session, so a later model needs no hash of it
local checking=0   -- asset checks running
local MaxCommits=3
local MaxChecks=(function()
 local ok,caps=pcall(function() return native.GetWorkerCapabilities and mmdhl.Decode(native.GetWorkerCapabilities()) end)
 caps=ok and caps or nil
 local threads=istable(caps) and tonumber(caps.logicalThreads) or 4
 return math.Clamp(math.floor(threads/6),1,4)
end)()
local MaxActive=MaxChecks+2
W.installed=0
W.inUse={}   -- names of models updated in this install batch that the session had loaded before (ADR 0278)
local function progress(done)
 if SERVER then return end
 local total=W.installed+#queue+#active
 if done or total==0 then notification.Kill('MMDHL.Workshop') return end
 local first=active[1] local name=first and first.item.name~='' and first.item.name or ''
 notification.AddProgress('MMDHL.Workshop',L('workshop.installing',{done=W.installed,total=total,name=name}),total>0 and W.installed/total or nil)
end
function W.Busy() return #active>0 or #queue>0 end
-- changed: the index of a file known to differ; the ones before it were just verified.
local function enqueue(package,item,changed,checkAll)
 local key=W.Key(item.kind,item.asset)
 if queued[key] then return end
 local files={} for _,path in ipairs(item.files) do local f=package.files[path] files[#files+1]={path=path,size=f.size,sha256=f.sha256,packed=f.packed} end
 queued[key]=true queue[#queue+1]={key=key,package=package,item=item,files=files,origin=W.origins[package.id] or {},changed=changed,checkAll=checkAll}
end
-- The modification time of each file of a model when it was last known good:
-- installed, or hashed by verify. Only the realm that installs records them (a
-- dedicated server keeps records that hold nothing else). With the package the
-- files came from, also the hashes it lists for the files an update rewrites.
local function stamps(item)
 local out={} for _,path in ipairs(item.files) do out[path]=file.Time('mmd_hotloader/'..path,'DATA') end return out
end
local function remember(key,item,package)
 local rec=W.state.assets[key] or {} rec.times=stamps(item)
 if package then rec.sums=sums(item,package) rec.pending=nil rec.package=package.id end
 if package and SERVER then rec.installed=true W.RecordIdentity(rec,item) end
 W.state.assets[key]=rec saveStateSoon()
end
-- Once per session, installed files whose modification time changed since then
-- are hashed again, a few milliseconds of work per frame while nothing installs.
-- An unchanged cache costs no reads. A file that no longer matches clears the
-- completion record and installs the model again from that file. adopt: a record
-- from before ADR 0278 that another package installed; its manifest.json is hashed
-- too (it names the source model's hash), and if all match, the package's hashes
-- are recorded as the model's.
local checks,checked={},{}
local function verify(package,item,adopt,pace)
 local key=W.Key(item.kind,item.asset)
 if checked[key]==package.id then return end
 local rec=W.state.assets[key] local times=rec and rec.times or {} local files={}
 for index,path in ipairs(item.files) do
  if pace then pace() end
  if times[path]~=sample(path,fileTime,pace and scanTimes) or (adopt and path:match('^assets/%x+/manifest%.json$')) then files[#files+1]=index end
 end
 if #files==0 then checked[key]=package.id return end
 for _,check in ipairs(checks) do if check.key==key then if check.package~=package then check.package,check.item,check.files,check.at,check.adopt=package,item,files,1,adopt end return end end
 checks[#checks+1]={key=key,package=package,item=item,files=files,at=1,adopt=adopt}
end
-- An installed model whose package lists other hashes for its rewritten files, or whose update or repair a closed game
-- left part way (ADR 0278).
local function outdated(rec,item,package)
 if not rec then return false end
 if rec.pending then return true end
 return item.kind=='character' and rec.sums~=nil and not sameSums(rec.sums,sums(item,package))
end
-- An installed model that is up to date by its record: hashed again only where its files changed on disk. A record
-- from before ADR 0278 gets its hashes: from the package that installed it, without reading anything; from another
-- package, once its manifest.json matches this one's.
local function track(rec,item,package,pace)
 if item.kind=='character' and rec.sums==nil then
  if rec.package==package.id then rec.sums=sums(item,package) verify(package,item,nil,pace) return true end
  verify(package,item,true,pace) return false
 end
 verify(package,item,nil,pace) return false
end
hook.Add('Think','MMDHL.WorkshopVerify',onceAFrame(function()
 if not checks[1] or W.Busy() then return end
 local deadline=SysTime()+VerifyBudget
 while checks[1] and SysTime()<deadline do
  local check=checks[1] local index=check.files[check.at] local path=index and check.item.files[index]
  -- A later scan that no longer lists the model (package gone, model deleted) drops it.
  if W.packages[check.package.id]~=check.package then table.remove(checks,1)
  elseif not path then table.remove(checks,1) checked[check.key]=check.package.id remember(check.key,check.item,check.adopt and check.package or nil)
  else
   local f=check.package.files[path]
   local matches=native.SharedFileMatches(path,f.size,f.sha256)
   local changedIndex=index
   if matches and check.adopt and path:match('^assets/%x+/manifest%.json$') then
    -- loadAsset checked the installed model.bin against this sourceHash. An identical manifest
    -- vouches for that binary only if the incoming package declares the same digest.
    local manifest=util.JSONToTable(file.Read('mmd_hotloader/'..path,'DATA') or '')
    local model='assets/'..check.item.asset..'/model.bin'
    if not manifest or manifest.sourceHash~=check.package.files[model].sha256 then
     matches=false changedIndex=nil
    end
   end
   if matches then check.at=check.at+1
   else
    -- The install replaces this file and checks the ones after it; a game closed before it ends resumes it.
    table.remove(checks,1) checked[check.key]=check.package.id
    local rec=W.state.assets[check.key] if rec then rec.installed=nil rec.pending=true saveState() end
    enqueue(check.package,check.item,changedIndex,check.adopt) return
   end
  end
 end
end))
local function writeIfMissing(path,value)
 if file.Exists(path,'DATA') then return end
 file.CreateDir(string.GetPathFromFilename(path):sub(1,-2)) file.Write(path,util.TableToJSON(value,true))
end
-- A model the player imported themselves that a package takes over: the package's settings
-- replace the player's, whose file is kept once under workshop/own/<asset>/ (R5).
local OwnDir='mmd_hotloader/workshop/own/'
local function writeOver(path,value,asset)
 if file.Exists(path,'DATA') then
  local kept=OwnDir..asset..'/'..path:gsub('^mmd_hotloader/','')
  if not file.Exists(kept,'DATA') then
   -- A short write must never count as the player's saved copy. Only
   -- replace the live settings after verifying the backup in its final place.
   local previous=file.Read(path,'DATA')
   if previous==nil then return end
   local staged=kept..'.pending.json'
   file.CreateDir(string.GetPathFromFilename(kept):sub(1,-2))
   file.Write(staged,previous)
   if file.Read(staged,'DATA')~=previous then return end
   file.Rename(staged,kept)
   if file.Read(kept,'DATA')~=previous then return end
  elseif file.Read(kept,'DATA')==nil then
   return
  end
 end
 file.CreateDir(string.GetPathFromFilename(path):sub(1,-2)) file.Write(path,util.TableToJSON(value,true))
end
-- The package went: the player's own settings files come back, the model is theirs again.
local function restoreOwn(kind,asset)
 local names=kind=='static' and {'static/library/'..asset..'.json'} or {'library/'..asset..'.json','arms/'..asset..'.json','fit_overrides/'..asset..'.json'}
 for _,name in ipairs(names) do
  local kept=OwnDir..asset..'/'..name
  if file.Exists(kept,'DATA') then
   local previous=file.Read(kept,'DATA')
   if previous==nil then return false end
   local path='mmd_hotloader/'..name
   file.CreateDir(string.GetPathFromFilename(path):sub(1,-2))
   file.Write(path,previous)
   if file.Read(path,'DATA')~=previous then return false end
   file.Delete(kept)
  end
 end
 return true
end
W.RestoreOwn=restoreOwn
-- The libraries. A full rebuild reads every model's settings and rebuilds an open library window: in a library of
-- two hundred models, a hitch of a tenth of a second for each model a package installed. Installed models are added
-- on their own instead (library.Add), at most every RefreshEvery seconds while models install (the first at once),
-- the rest when the last one is in. A full rebuild (packages changed, a model loaded) runs .25 s after it is asked
-- for, once for a burst, and lists whatever was installed meanwhile.
local RefreshTimer,RefreshEvery='MMDHL.WorkshopRefresh',4
local refreshedAt,pendingFull=-math.huge,false
local added,addedProps={},false
local listing
local function refreshNow(commit)
 timer.Remove(RefreshTimer) pendingFull=false listing=nil refreshedAt=SysTime() added={} addedProps=false
 if commit then commit() elseif mmdhl.library then mmdhl.library.Relist() end
 if mmdhl.props and mmdhl.props.library then mmdhl.props.library.Refresh() end
end
local function flushLibraries()
 if pendingFull then return end
 timer.Remove(RefreshTimer) refreshedAt=SysTime()
 local ids,props=added,addedProps added,addedProps={},false
 if #ids>0 and mmdhl.library then mmdhl.library.Add(ids) end
 if props and mmdhl.props and mmdhl.props.library then mmdhl.props.library.Refresh() end
end
local function refreshLibraries(fromScan)
 if SERVER or pendingFull then return end
 pendingFull=true
 timer.Create(RefreshTimer,.25,1,function()
  local lib=mmdhl.library
  if fromScan and game.SinglePlayer() and lib and lib.PrepareWorkshopRefresh and lib.revision==1 and not W.Busy() then
   listing={library=lib,revision=W.revision}
  else refreshNow() end
 end)
end
local function listInstalled(item)
 if SERVER then return end
 if item.kind=='static' then addedProps=true
 else
  added[#added+1]=item.asset
  -- Its manifest decoded now, in this model's frame, not with the others' at the next update.
  if mmdhl.library and mmdhl.library.Prime then mmdhl.library.Prime(item.asset) end
 end
 if timer.Exists(RefreshTimer) then return end
 timer.Create(RefreshTimer,W.Busy() and math.max(.25,refreshedAt+RefreshEvery-SysTime()) or .25,1,flushLibraries)
end
local installedHandlers={}
function W.OnInstalled(handler) installedHandlers[#installedHandlers+1]=handler end
local function installed(job)
 local item,package=job.item,job.package
 if CLIENT then
  local settings=W.ItemSettings(item)
  local user=package.install=='user'
  if user and package.folder~='' and not package.folder:find('[/\\]') then settings.folder=package.folder end
  -- A takeover writes the package's settings over the player's (kept aside); otherwise only
  -- missing files are written, so a player's later changes stay.
  local taken=(W.state.assets[job.key] or {}).ownBefore
  local function put(path,value) if taken then writeOver(path,value,item.asset) else writeIfMissing(path,value) end end
  if item.kind=='static' then put('mmd_hotloader/static/library/'..item.asset..'.json',settings)
  else
   put('mmd_hotloader/library/'..item.asset..'.json',settings)
   local arms=W.ItemArms(item) if arms then put('mmd_hotloader/arms/'..item.asset..'.json',arms) end
   local fit=W.ItemFit(item) if fit then put('mmd_hotloader/fit_overrides/'..item.asset..'.json',fit) end
  end
  if mmdhl.terms and item.terms then mmdhl.terms.SaveFromPackage(item.kind,item.asset,item.terms,package.title) end
  local rec=W.state.assets[job.key] or {}
  rec.installed=true rec.installing=nil rec.adopted=user or rec.adopted or nil rec.hidden=nil rec.name=item.name rec.package=package.id rec.times=stamps(item)
  rec.sums=sums(item,package) rec.pending=nil
  W.RecordIdentity(rec,item)
  W.state.assets[job.key]=rec saveStateSoon()
  -- Loaded in this session before its new files were in place: what the session shows of it stays the old version
  -- until the game starts again (both realms keep a loaded model; ADR 0278).
  if job.loaded then W.inUse[#W.inUse+1]=item.name~='' and item.name or item.asset:sub(1,12) end
  listInstalled(item)
  -- A model deleted earlier this session can still be queued for disk cleanup,
  -- which hides it. Loading it (and building its Source materials) dequeues it.
  local pending=item.kind=='character' and util.JSONToTable(file.Read('mmd_hotloader/cleanup.json','DATA') or '')
  if istable(pending) and table.HasValue(pending,'assets/'..item.asset) then
   native.RequestAsset(item.asset)
   local name,tries='MMDHL.WorkshopLoad.'..item.asset,0
   timer.Create(name,.5,60,function()
    tries=tries+1 local info,err=native.AssetInfo(item.asset)
    if info or err or tries>=60 then timer.Remove(name) refreshLibraries() end
   end)
  end
 -- Only a dedicated server installs in the server realm; it also needs the
 -- package's saved collision and physics to use them for its spawns.
 else
  remember(job.key,item,package)
  local fit=item.kind=='character' and game.IsDedicated() and W.ItemFit(item) if fit then writeIfMissing('mmd_hotloader/fit_overrides/'..item.asset..'.json',fit) end
 end
 for _,handler in ipairs(installedHandlers) do handler(item,package) end
end
local function fail(job,err)
 err=mmdhl.Localize(tostring(err or '?'))
 W.failures[job.key]=err
 ErrorNoHalt('[Model Hotloader workshop] '..(job.item.name~='' and job.item.name or job.item.asset)..': '..err..'\n')
 if CLIENT then notification.AddLegacy(L('workshop.install_failed',{name=job.item.name~='' and job.item.name or job.item.asset:sub(1,12),error=err}),NOTIFY_ERROR,8) end
end
-- A model's transfers end with it: the file streaming for it and those the natives write for it.
local function release(job)
 if streaming and streaming.job==job then
  if streaming.stream then streaming.stream:Close() end
  native.CancelSharedFile(streaming.handle) moving[streaming.f.path]=nil streaming=nil
 end
 for i=#commits,1,-1 do
  local c=commits[i]
  if c.job==job then c.gone=true native.CancelSharedFile(c.handle) moving[c.f.path]=nil table.remove(commits,i) end
 end
end
local ended
local function finish(job,err)
 for i,other in ipairs(active) do if other==job then table.remove(active,i) break end end
 queued[job.key]=nil release(job) ended=true
 -- Files that make up no valid model are not left for the library to list: their manifest (a
 -- prop: its bundle) goes. Shared textures stay.
 if job.invalid then file.Delete(job.item.kind=='static' and 'mmd_hotloader/static/assets/'..job.item.asset..'.gmdl' or 'mmd_hotloader/assets/'..job.item.asset..'/manifest.json') end
 if err then fail(job,err) else W.failures[job.key]=nil W.installed=W.installed+1 installed(job) end
end
-- Whether a file a model lists is in place: written and verified this session (unchanged since), or on disk at its
-- size with its hash. The asset check reads every file again before the model counts as installed.
local function inPlace(f)
 local name='mmd_hotloader/'..f.path
 local w=written[f.path]
 -- A resize can land in the same filesystem timestamp as our last commit.
 -- Check the live size before trusting the session's verification.
 if mmdhl.CacheSize(f.path)~=f.size then return false end
 if w and w.sha256==f.sha256 and w.size==f.size and w.time==file.Time(name,'DATA') then return true end
 return native.SharedFileMatches(f.path,f.size,f.sha256)
end
-- One piece of main-thread work: a chunk of the file streaming now, or the next file a model needs. False when
-- there is nothing more to do this frame.
local function advance()
 local s=streaming
 if s then
  local f=s.f
  local bytes=s.stream:Read(math.min(Chunk,f.packed-s.offset))
  if not bytes or #bytes==0 then finish(s.job,L'workshop.error.file_size') return true end
  local ok,err=native.AppendSharedChunk(s.handle,s.offset,bytes)
  if not ok then finish(s.job,err) return true end
  s.offset=s.offset+#bytes
  if s.offset>=f.packed then
   s.stream:Close() s.stream=nil
   local started,reason=native.CommitSharedFile(s.handle)
   if not started then finish(s.job,reason) return true end
   commits[#commits+1]={job=s.job,f=f,handle=s.handle} streaming=nil
  end
  return true
 end
 if #commits>=MaxCommits then return false end
 -- The earliest model with a file to look at that is not moving for another model.
 local job,f
 for _,candidate in ipairs(active) do
  local nextFile=candidate.files[candidate.index]
  if nextFile and not moving[nextFile.path] then job,f=candidate,nextFile break end
 end
 if not job then return false end
 -- The file verify found changed is replaced at once; any other may be in place already.
 local replace=job.index==job.changed
 if not replace then
  local matches,err=inPlace(f)
  if err then finish(job,err) return true end
  if matches then job.index=job.index+1 return true end
 end
 local source=FileDir..f.sha256..'.dat'
 local stream=job.origin.pathId and job.origin.pathId~='GAME' and file.Open(source,'rb',job.origin.pathId) or nil
 stream=stream or file.Open(source,'rb','GAME')
 if not stream then finish(job,L'workshop.error.file_missing') return true end
 if stream:Size()~=f.packed then stream:Close() finish(job,L'workshop.error.file_size') return true end
 local handle,err=native.BeginSharedFile(f.path,f.size,f.sha256,f.packed)
 if not handle then stream:Close() finish(job,err) return true end
 streaming={job=job,f=f,stream=stream,handle=handle,offset=0} moving[f.path]=true
 job.index=job.index+1 job.moving=job.moving+1
 return true
end
-- The asset checks: polled, and started for models whose files are all in place. A check that failed while others
-- ran beside it runs once more alone (they held memory its load budget counts) before the model is refused.
local function checks()
 local list={unpack(active)}
 local alone=false
 for _,job in ipairs(list) do if job.alone then alone=true end end
 for _,job in ipairs(list) do
  if job.check then
   local valid,err,code=native.PollAssetCheck(job.check)
   if valid~=false then
    job.check=nil checking=checking-1
    if valid==true then W.checked[job.key]=true finish(job)
    elseif job.crowded and not job.alone then job.alone=true alone=true
    else job.invalid=code=='invalid' finish(job,L('workshop.error.invalid_model',{reason=mmdhl.Localize(tostring(err or '?'))})) end
   end
  elseif job.index>#job.files and job.moving==0 then
   -- Every file matches its hash. Together they must also make up the model the package
   -- names (natives after 2.3.0 load it as using it would) before it counts as installed.
   if not native.StartAssetCheck then finish(job)
   elseif (job.alone and checking==0) or (not alone and checking<MaxChecks) then
    local handle,err=native.StartAssetCheck(job.item.kind,job.item.asset)
    if not handle then finish(job,err)
    else
     for _,other in ipairs(active) do if other.check then other.crowded=true end end
     job.check,job.crowded,checking=handle,checking>0,checking+1
    end
   end
  end
 end
end
hook.Add('Think','MMDHL.WorkshopInstall',onceAFrame(function()
 -- Models are taken ahead of their checks. Each records itself before anything of it is written: a model left part
 -- way is then resumed by the next scan, not taken for the player's own import (W.Reconcile, R5).
 local taken,recorded=false,false
 while #active<MaxActive and queue[1] do
  local job=table.remove(queue,1)
  job.index,job.moving=job.checkAll and 1 or job.changed or 1,0
  active[#active+1]=job taken=true
  if CLIENT and not W.state.assets[job.key] then W.state.assets[job.key]={installing=true} recorded=true end
  -- Whether this session holds the model already, before any of its new files is written (an update, a repair, a
  -- takeover of the player's own import). The natives' check loads a model on its own and keeps nothing.
  if CLIENT and job.item.kind=='character' and native.AssetInfo then
   local ok,info=pcall(native.AssetInfo,job.item.asset) job.loaded=ok and info~=nil
  end
 end
 if recorded then saveState() end
 if taken then progress() end
 if not active[1] then return end
 ended=false
 -- Files the natives finished writing.
 for _,c in ipairs({unpack(commits)}) do
  if not c.gone then
   local done,err=native.PollSharedCommit(c.handle)
   if err then finish(c.job,err)
   elseif done then
    c.gone=true table.RemoveByValue(commits,c) moving[c.f.path]=nil c.job.moving=c.job.moving-1
    written[c.f.path]={sha256=c.f.sha256,size=c.f.size,time=file.Time('mmd_hotloader/'..c.f.path,'DATA')}
   end
  end
 end
 checks()
 local deadline=SysTime()+ChunkBudget
 while SysTime()<deadline and advance() do end
 -- A model whose last file just arrived starts its check this frame.
 checks()
 if not ended then return end
 if active[1] or queue[1] then progress() return end
 if CLIENT and W.installed>0 then notification.AddLegacy(L('workshop.installed',{count=W.installed}),NOTIFY_GENERIC,6) end
 if CLIENT and #W.inUse>0 then
  notification.AddLegacy(L('workshop.restart_to_update',{count=#W.inUse}),NOTIFY_HINT or 3,12)
  MsgN('[Model Hotloader workshop] Updated while loaded in this session, shown as updated after a restart: '..table.concat(W.inUse,', '))
  W.inUse={}
 end
 W.installed=0 progress(true)
 if timer.Exists(SaveTimer) then saveState() end
 flushLibraries()
 if W.AfterInstalls then W.AfterInstalls() end
end))
-- Discovery runs as a coroutine over a few frames: hundreds of addons may be mounted.
local scanning,rescan
local function discover(pace)
 local found={}
 for _,name in ipairs((file.Find(PackageDir..'*.json','GAME'))) do
  if pace then pace() end
  local id=name:match('^(%x+)%.json$')
  if id and #id==32 then
   local package,err=W.ValidatePackage(id,file.Read(PackageDir..name,'GAME'))
   if package then found[id]=package elseif not W.failures['package:'..id] then W.failures['package:'..id]=err ErrorNoHalt('[Model Hotloader workshop] Ignored package '..id..': '..tostring(err)..'\n') end
  end
 end
 local origins={}
 if next(found) then
  local addons=engine.GetAddons and engine.GetAddons() or {}
  local function assign(id,a,pathId)
   local wsid=tostring(a.wsid or '0')
   if origins[id] and origins[id].wsid~='0' and wsid~='0' and origins[id].wsid~=wsid then origins[id].ambiguous=true end
   if not origins[id] or (origins[id].wsid=='0' and wsid~='0') then origins[id]={pathId=pathId or a.title,title=a.title,wsid=wsid,workshop=wsid~='0'} end
  end
  -- An exported GMA carries the package title, and GMod mounts it under that
  -- title: an exact match unless the Workshop item was renamed since.
  local byTitle={}
  for _,a in ipairs(addons) do if a.mounted and isstring(a.title) and a.title~='' then byTitle[a.title]=byTitle[a.title] or {} table.insert(byTitle[a.title],a) end end
  for id,package in pairs(found) do
   if pace then pace() end
   local candidates=byTitle[package.title] or {} local a=candidates[1]
   if #candidates==1 and file.Exists(PackageDir..id..'.json',a.title) then assign(id,a) end
  end
  local missing={} for id in pairs(found) do if not origins[id] then missing[id]=true end end
  if next(missing) and native.StartAddonPackageScan then
   -- Renamed items: the native module reads the archive indexes off the main thread.
   local list,files={},{}
   for _,a in ipairs(addons) do if a.mounted and isstring(a.file) and a.file:lower():sub(-4)=='.gma' then list[#list+1]=a files[#files+1]=a.file end end
   local handle=native.StartAddonPackageScan(util.TableToJSON(files))
   local result=false
   while handle and result==false do coroutine.yield() result=native.PollAddonPackageScan(handle) end
   for i,ids in ipairs(util.JSONToTable(result or '') or {}) do
    for _,id in ipairs(istable(ids) and ids or {}) do
     if missing[id] and list[i] then assign(id,list[i],file.Exists(PackageDir..id..'.json',found[id].title) and found[id].title or 'GAME') end
    end
   end
  elseif next(missing) then
   -- Older native modules: search each addon, a couple of milliseconds per frame.
   local budget=SysTime()
   for _,a in ipairs(addons) do
    if a.mounted and isstring(a.title) and byTitle[a.title] and #byTitle[a.title]==1 then
     for _,name in ipairs((file.Find(PackageDir..'*.json',a.title))) do local id=name:sub(1,32) if found[id] then assign(id,a) end end
    end
    if SysTime()-budget>.002 then coroutine.yield() budget=SysTime() end
   end
  end
  for id,package in pairs(found) do
   if not origins[id] then origins[id]={pathId='GAME',title=package.title,wsid='0',workshop=file.Exists(PackageDir..id..'.json','WORKSHOP')} end
  end
  W.FindPackOwners(found,origins)
 end
 local provided={}
 for id,package in pairs(found) do for _,item in ipairs(package.items) do local key=W.Key(item.kind,item.asset) provided[key]=provided[key] or {} table.insert(provided[key],id) end end
 for _,list in pairs(provided) do table.sort(list) end
 W.packages,W.origins,W.provided=found,origins,provided
end
-- What the libraries show depends only on the mounted packages and their origins.
local function signature()
 local parts={}
 for key,list in pairs(W.provided) do parts[#parts+1]=key..'='..table.concat(list,',') end
 for id,o in pairs(W.origins) do parts[#parts+1]=id..'@'..tostring(o.title)..'#'..tostring(o.wsid)..'#'..tostring(o.owner) end
 table.sort(parts) return table.concat(parts,'\n')
end
-- Yields once the scan has used ScanBudget of this frame; the Think hook below resumes it next frame.
local function pacer()
 local started=SysTime()
 return function()
  if SysTime()-started>=ScanBudget then coroutine.yield() started=SysTime() end
 end
end
W.ScanBudget=ScanBudget
function W.Scan()
 if scanning or W.Busy() then rescan=true return end
 scanning=coroutine.create(function()
  local pace=pacer()
  discover(pace)
  local sig=signature() local fresh=sig~=(W.signature or '') W.signature=sig
  W.Reconcile(fresh,pace)
  if fresh then changed() end
 end)
end
hook.Add('Think','MMDHL.WorkshopScan',onceAFrame(function()
 -- The early listing used to read every model's settings, size and time in the timer's single frame.
 -- Share the scan's frame budget and keep the ordinary full refresh for concurrent changes.
 if listing then
  local lib=listing.library
  if lib~=mmdhl.library or lib.revision~=1 or W.revision~=listing.revision or lib.job or lib.deleting
   or W.Busy() or #added>0 or addedProps then return refreshNow() end
  local task=listing.task or coroutine.create(function() return lib.PrepareWorkshopRefresh(pacer()) end)
  listing.task=task
  local ok,commit=coroutine.resume(task)
  if not ok then ErrorNoHalt('[Model Hotloader workshop] '..tostring(commit)..'\n') return refreshNow() end
  if coroutine.status(task)=='dead' then refreshNow(commit) end
  return
 end
 if rescan and not scanning and not W.Busy() then rescan=nil W.Scan() end
 if not scanning then return end
 scanSizes,scanTimes={},{}
 local ok,err=coroutine.resume(scanning)
 scanSizes,scanTimes=nil,nil
 if not ok then ErrorNoHalt('[Model Hotloader workshop] '..tostring(err)..'\n') scanning=nil return end
 if coroutine.status(scanning)=='dead' then scanning=nil if rescan then rescan=nil W.Scan() end end
end))
-- Addons can be mounted while playing (subscriptions, server content); coalesce bursts.
if CLIENT then hook.Add('GameContentChanged','MMDHL.Workshop',function() timer.Create('MMDHL.WorkshopRescan',2,1,W.Scan) end) end
hook.Add('InitPostEntity','MMDHL.Workshop',function() timer.Simple(1,W.Scan) end)
if CLIENT then
 local function notifyHost()
  if not (game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost())) then return end
  timer.Create('MMDHL.WorkshopReady',1,1,function() net.Start('mmdhl_workshop_ready') net.SendToServer() end)
 end
 -- Models from packages that are gone, unless the player owns them (own imports, demo models).
 local removing
 local noRig={}
 local liveRetired={}
 local function removeOrphans()
  if removing or W.Busy() then return end
  if W.ApplyReplacements() then saveState() refreshNow() notifyHost() end
  local characters,props,used,checkRigs={},{},{},{}
  local removed=false
  liveRetired={}
  for _,ent in ipairs(mmdhl.Entities()) do
   local id=mmdhl.GetAsset(ent) used[id]=true
   if W.Replacement(id) then liveRetired[ent]=true noRig[id]=nil end
  end
  for _,ent in ipairs(ents.FindByClass('mmdhl_prop')) do if ent.GetAssetID then used[ent:GetAssetID()]=true end end
  for key,rec in pairs(W.state.assets) do
   local kind,id=split(key)
   -- A model this addon was updating or repairing when its package went is this addon's too (ADR 0278).
   if not W.provided[key] and (rec.installed or rec.pending) and not rec.adopted then
    -- A model the player had imported before a package took it over stays: theirs again.
    if rec.ownBefore then
     if restoreOwn(kind,id) then W.state.assets[key]=nil removed=true end
    elseif not inCache(kind,id) then if not rec.replacement then W.state.assets[key]=nil removed=true end
    elseif rec.replacement then
     if not used[id] then
      if noRig[id]==rec then characters[#characters+1]=id
      elseif not rec.saveRig or not file.Exists('mmd_hotloader/rigs/'..rec.saveRig..'/carrier.gma','DATA') then checkRigs[id]=rec end
     end
    elseif not (W.candidates and W.candidates[id]) and not used[id] then
     if kind=='static' then props[#props+1]=id else characters[#characters+1]=id end
    end
   elseif not W.provided[key] and not rec.installed and not rec.hidden and (rec.installing or rec.ownBefore) then
    -- An interrupted takeover can have saved settings before its last commit.
    if not rec.ownBefore or restoreOwn(kind,id) then W.state.assets[key]=nil removed=true end
   end
  end
  -- Discovery replaces the journal table when the loader's generation changes. All other
  -- changes either save at their source or request a delayed save. A clean scan writes nothing.
  if removed or not stateOnDisk or savedJournal~=W.state.packJournal or timer.Exists(SaveTimer)
   or not file.Exists(StatePath,'DATA') then saveState() end
  local function forget(kind,ids)
   for _,id in ipairs(ids) do
    local key=W.Key(kind,id) local rec=W.state.assets[key]
    if rec and rec.replacement then rec.times,rec.sums=nil,nil else W.state.assets[key]=nil end
    noRig[id]=nil
   end
   saveState()
  end
  local function run(lib,kind,ids,nextStep)
   if #ids==0 or not lib then nextStep() return end
   removing=true
   lib.Delete(ids,function(ok,message)
    removing=nil
    if ok then forget(kind,ids)
    elseif message==L'library.delete.busy' then timer.Create('MMDHL.WorkshopOrphans',1,1,removeOrphans)
    else ErrorNoHalt('[Model Hotloader workshop] '..tostring(message)..'\n') end
    nextStep()
   end,true)
  end
  run(mmdhl.library,'character',characters,function() run(mmdhl.props and mmdhl.props.library,'static',props,function()
   changed()
   W.CheckSaveRigs(checkRigs,function(missing)
    for id,rec in pairs(missing) do noRig[id]=rec end
    saveState() if next(missing) then removeOrphans() end
   end)
  end) end)
 end
 hook.Add('EntityRemoved','MMDHL.RetiredWorkshopCharacter',function(ent)
  if liveRetired[ent] then timer.Create('MMDHL.WorkshopOrphans',.25,1,removeOrphans) end
 end)
 -- pace (from a scan): yields when the scan has had its share of the frame; the models are taken from a list of the
 -- keys, so a model provided in between is left to the next scan rather than met half way through a walk of the table.
 function W.Reconcile(fresh,pace)
  local dirty=W.IndexReplacements()
  -- A scan that found other packages than the libraries list (the first scan of a map, a subscription) lists them
  -- now, once, before the checks below: those look at every file of every Workshop model, paced over as many frames
  -- as they need (ADR 0328), more than a minute in the user's game, and until they ended the libraries showed what
  -- they had listed at the map's start, before any package was known: no Workshop folder, no Workshop badges (ADR
  -- 0377). The checks change what the libraries show only where a model becomes the player's (adopted); then the
  -- libraries list again when they end. The models they queue for installing are listed as each one is in.
  local listed=pace~=nil and fresh~=false
  if listed then refreshLibraries(true) end
  local relist=false
  local keys={} for key in pairs(W.provided) do keys[#keys+1]=key end
  for _,key in ipairs(keys) do local list=W.provided[key] if list then
   if pace then pace() end
   local kind,id=split(key) local rec=W.state.assets[key] local package=provider(key) local item=itemFor(package,kind,id)
   local user=false for _,pid in ipairs(list) do if W.packages[pid].install=='user' then user=true end end
   if rec and rec.installed and user and not rec.adopted then rec.adopted=true dirty=true relist=true end
   if not (rec and rec.hidden) then
    -- A subscribed package always provides its models (the user, 2026-10-31): the player's own
    -- import of this model is installed again from the package, which overwrites it, and is then
    -- shown as the package's. Own means cached with no record of this addon's install: a record
    -- is an install being resumed or repaired. Demo ("user") packages leave the player's copy alone.
    if not user and package.install=='workshop' and (not rec or (rec.ownBefore and not rec.installed)) and inCache(kind,id) then
     rec=rec or {} rec.ownBefore=true W.state.assets[key]=rec dirty=true
     enqueue(package,item)
    elseif rec and (rec.pending or rec.installing) then
     -- An update or repair that a closed game left part way: resumed (ADR 0278).
     enqueue(package,item)
    elseif not complete(item,package,rec and rec.installed,pace) then
     -- A missing or resized file: not installed until the package repairs it.
     if rec and rec.installed then rec.pending=true dirty=true end
     enqueue(package,item)
    -- Only this addon's installs; a player's own import of the model is theirs. A demo model, once
    -- installed, is the player's too: repaired, never updated.
    elseif rec and rec.installed and rec.adopted then verify(package,item,nil,pace)
    elseif rec and rec.installed then
     -- A package that lists other hashes for the files an update rewrites in place (ADR 0278): the
     -- model is installed again, its unchanged files found in place. Sizes alone miss such an update.
     if outdated(rec,item,package) then rec.pending=true dirty=true enqueue(package,item)
     elseif track(rec,item,package,pace) then dirty=true end
    end
   end
  end end
  if dirty then saveState() end
  W.AfterInstalls=removeOrphans
  if not W.Busy() then removeOrphans() end
  -- Re-reading every manifest is costly; only when the packages changed, and after an early listing only when the
  -- checks changed what it shows.
  if listed then if relist then refreshLibraries() end
  elseif fresh~=false or dirty then refreshLibraries() end
 end
 -- Deleting a model a mounted package provides records the choice, so it is not
 -- installed again, and lists it under Deleted Workshop models for restoring.
 function W.Delete(kind,ids,done)
  kind=kind=='static' and 'static' or 'character'
  local lib=kind=='static' and mmdhl.props.library or mmdhl.library
  if W.Busy() then done(false,L'workshop.error.busy') return end
  local listed=lib.Rows and lib.Rows() or lib.entries
  local names={} for _,id in ipairs(ids) do local entry=listed[id] names[id]=entry and entry.name end
  lib.Delete(ids,function(ok,message)
   if ok then
    local tombstones=0
    for _,id in ipairs(ids) do
     local key=W.Key(kind,id)
     if W.provided[key] then local rec=W.state.assets[key] or {} rec.hidden=true rec.name=names[id] or rec.name W.state.assets[key]=rec tombstones=tombstones+1 end
    end
    if tombstones>0 then saveState() changed() message=message..' '..L('workshop.deleted_note',{count=tombstones}) end
   end
   done(ok,message)
  end)
 end
 function W.Provided(kind,id) return W.provided[W.Key(kind,id)]~=nil end
 function W.Restore(kind,ids)
  local count=0
  for _,id in ipairs(ids) do local rec=W.state.assets[W.Key(kind,id)] if rec and rec.hidden then rec.hidden=nil count=count+1 end end
  if count==0 then return false,L'workshop.error.nothing_to_restore' end
  saveState() W.Reconcile() changed()
  return true,L('workshop.restoring',{count=count})
 end
 -- Listen servers approve Workshop models once their host installed them.
 W.OnInstalled(function()
  if not game.SinglePlayer() then notifyHost() end
 end)
 -- An explicit later import of a retired copy belongs to the player.
 hook.Add('MMDHL.Imported','MMDHL.WorkshopOwn',function(id)
  if not W.provided[W.Key('character',id)] and W.state.assets[W.Key('character',id)] then
   W.state.assets[W.Key('character',id)]=nil noRig[id]=nil saveState() refreshLibraries() notifyHost()
  end
 end)
else
 util.AddNetworkString('mmdhl_workshop_ready')
 -- A dedicated server keeps its own cache; a listen server shares its host's.
 local installs=game.IsDedicated()
 local function migrateActors(approvedId)
  if installs and not approvedId and W.ApplyReplacements() then saveState() end
  for old,id in pairs(W.candidates or {}) do
   if (not approvedId or approvedId==id) and W.Replacement(old)==id and mmdhl.CanUseAsset(nil,id) then mmdhl.MigrateWorkshopActors(old,id) end
  end
 end
 function W.Reconcile(_,pace)
  if not installs then W.state=loadState() end
  local dirty=W.IndexReplacements()
  if game.SinglePlayer() then migrateActors() return end
  -- Paced as the client's (pace, from a scan), from a list of the keys.
  local keys={} for key in pairs(W.provided) do keys[#keys+1]=key end
  for _,key in ipairs(keys) do if W.provided[key] then
   if pace then pace() end
   local kind,id=split(key) local package=provider(key) local item=itemFor(package,kind,id)
   local rec=installs and W.state.assets[key] or nil
   -- A package that lists other hashes for the files an update rewrites, or an update a closed server left part
   -- way (ADR 0278): installed again before it is approved again.
   if rec and outdated(rec,item,package) then rec.pending=true dirty=true enqueue(package,item)
   elseif complete(item,package,installs,pace) then
    W.Approve(item,package)
    if installs then if rec then dirty=track(rec,item,package,pace) or dirty else verify(package,item,nil,pace) end end
   elseif installs then enqueue(package,item) end
  end end
  if installs and dirty then saveState() end
  migrateActors()
  W.ForgetMissing()
 end
 W.AfterInstalls=migrateActors
 local function approve(item,package)
  if item.kind=='static' then if mmdhl.props and mmdhl.props.ApproveWorkshop then mmdhl.props.ApproveWorkshop(item.asset,item.name,package.id) end
  elseif mmdhl.ApproveWorkshopAsset then mmdhl.ApproveWorkshopAsset(item.asset,item.name,package.id) end
  if item.kind=='character' then migrateActors(item.asset) end
 end
 -- A model is approved once its assembled files passed the native check: in this server's own
 -- install (step), or here for one installed earlier or, on a listen server, by the host's game.
 -- Checks run one at a time; a model approved before (or by an administrator) needs none.
 local approvals,approving,waiting={},nil,{}
 function W.Approve(item,package)
  local key=W.Key(item.kind,item.asset) local list=mmdhl.approved and (item.kind=='static' and mmdhl.approved.props or mmdhl.approved.assets) or {}
  local entry=list[item.asset]
  if entry and (entry.approvedBy~='workshop' or entry.package==package.id) then return end
  if W.checked[key] or not native.StartAssetCheck then approve(item,package) return end
  if waiting[key] then waiting[key].item,waiting[key].package=item,package return end
  waiting[key]={key=key,item=item,package=package} approvals[#approvals+1]=waiting[key]
 end
 hook.Add('Think','MMDHL.WorkshopApprove',function()
  if not approving then
   approving=table.remove(approvals,1) if not approving then return end
   local handle,err=native.StartAssetCheck(approving.item.kind,approving.item.asset)
   if not handle then waiting[approving.key]=nil ErrorNoHalt('[Model Hotloader workshop] '..approving.item.asset..': '..tostring(err)..'\n') approving=nil return end
   approving.handle=handle
  end
  local valid,err=native.PollAssetCheck(approving.handle)
  if valid==false then return end
  local done=approving approving=nil waiting[done.key]=nil
  if valid==true then W.checked[done.key]=true approve(done.item,done.package)
  else
   W.failures[done.key]=mmdhl.Localize(L('workshop.error.invalid_model',{reason=tostring(err or '?')}))
   ErrorNoHalt('[Model Hotloader workshop] '..(done.item.name~='' and done.item.name or done.item.asset)..': '..W.failures[done.key]..'\n')
  end
 end)
 W.OnInstalled(function(item,package)
  -- A repaired file must not be offered from a manifest made before.
  if mmdhl.InvalidateSharedManifests then mmdhl.InvalidateSharedManifests() end
  if not game.SinglePlayer() then W.Approve(item,package) end
 end)
 -- Approvals granted because a package was mounted end with the package.
 function W.ForgetMissing()
  local approved=mmdhl.approved or {}
  local characters,props,updating={},{},{}
  for id,entry in pairs(approved.assets or {}) do if entry.approvedBy=='workshop' and not W.provided[W.Key('character',id)] then
   local ids=W.candidates[id] and updating or characters ids[#ids+1]=id
  end end
  for id,entry in pairs(approved.props or {}) do if entry.approvedBy=='workshop' and not W.provided[W.Key('static',id)] then props[#props+1]=id end end
  if #characters>0 and mmdhl.ForgetPublishedAssets then mmdhl.ForgetPublishedAssets(characters) end
  if #updating>0 then mmdhl.ForgetPublishedAssets(updating,true) end
  if #props>0 and mmdhl.props and mmdhl.props.ForgetApproved then mmdhl.props.ForgetApproved(props) end
 end
 net.Receive('mmdhl_workshop_ready',function(_,p)
  if not IsValid(p) or not (game.SinglePlayer() or p:IsListenServerHost()) then return end
  timer.Create('MMDHL.WorkshopReadyScan',.25,1,W.Scan)
 end)
end
