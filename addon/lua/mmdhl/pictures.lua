-- A character's pictures, loaded before the character stands there. The game loads every texture of a model in the one call
-- that makes the model known on the host (util.PrecacheModel in ReadyActor), and stood still for as long as that took: a
-- second and a half for a character with 420 MB of them. So the clients load them before, one a frame, while the model is
-- read and fitted anyway, and the spawn waits for the client of whoever asked for it, for a limited time. They are the
-- pictures the character is drawn with, so it looks the same.
-- One large picture was still a frame of 100 ms, of which the game reads the file and changes its order of bytes for the
-- most part. The natives do that on threads of their own and hand it the pixels in strips, some thousandths of a second
-- a frame (native.FeedPictures). Where they cannot (another build of the game), it goes on as before.
local P=mmdhl.pictures or {} mmdhl.pictures=P
local message='mmdhl_pictures'
local function digest(id) return isstring(id) and #id==64 and not id:find('[^a-f0-9]') end
P.Limit=6 -- seconds a character waits for them once everything else about it is ready

if SERVER then
 util.AddNetworkString(message)
 local asked,serial={},0
 local shown=setmetatable({},{__mode='k'}) -- by player: the models whose pictures his client has loaded on this map
 function P.Ready(p,id) return not IsValid(p) or (shown[p]~=nil and shown[p][id]==true) end
 -- Has every client load a model's pictures, for each of them would stand still. Answers with a function that says true
 -- once nobody has to wait any more: they are there for the player who asked, he has gone, or it has taken too long.
 function P.Ask(p,id)
  if not digest(id) or P.Ready(p,id) then return function() return true end end
  serial=serial%65535+1
  local number,row=serial,{p=p,id=id}
  asked[number]=row
  net.Start(message) net.WriteUInt(number,16) net.WriteString(id) net.Broadcast()
  local since
  return function()
   if row.done then return true end
   since=since or SysTime()
   if IsValid(p) and SysTime()-since<P.Limit then return false end
   if asked[number]==row then asked[number]=nil end
   return true
  end
 end
 net.Receive(message,function(_,p)
  local number=net.ReadUInt(16) local row=asked[number]
  if not row or row.p~=p then return end
  asked[number]=nil row.done=true
  shown[p]=shown[p] or {} shown[p][row.id]=true
 end)
 -- The NPC tab and the creator tool make their NPC in one call of the game's. A character whose pictures have not been
 -- loaded on this map comes a moment later, and where the player pointed when he clicked. Everything else is as it was.
 local waiting=0
 local function wrap()
  local original=Spawn_NPC
  if not isfunction(original) or P.wrapped==original then return end
  P.wrapped=function(p,name,weapon,tr,...)
   local data=isstring(name) and list.GetForEdit('NPC')[name]
   local entry=istable(data) and mmdhl.actorRegistrations and mmdhl.actorRegistrations[data.Model]
   local id=entry and entry.rig and entry.rig.asset
   if not id or not IsValid(p) or P.Ready(p,id) or waiting>=16 then return original(p,name,weapon,tr,...) end
   if not tr then
    local start=p:GetShootPos()
    tr=util.TraceLine({start=start,endpos=start+p:EyeAngles():Forward()*2048,filter={p,p:GetVehicle()}})
   end
   local ready=P.Ask(p,id)
   waiting=waiting+1 P.turn=(P.turn or 0)+1
   local key='mmdhl_pictures_'..P.turn
   timer.Create(key,.05,0,function()
    if not ready() then return end
    timer.Remove(key) waiting=waiting-1
    if IsValid(p) then original(p,name,weapon,tr) end
   end)
  end
  Spawn_NPC=P.wrapped
 end
 hook.Add('Initialize','MMDHL.Pictures',wrap)
 P.Wrap=wrap
 return
end

local native=mmdhl.native
local queue={}
local Read=10 -- seconds a disk has for a model's archive before the pictures are loaded all the same
-- Seconds a frame has for the strips of a picture: a fifth of what frames take, so that a character comes about as fast at
-- 30 frames a second as at 120, and no frame rate drops by more than a quarter meanwhile.
local function share() return math.Clamp(RealFrameTime()*.2,.0015,.008) end
local Most=8 -- a server can ask for as many models as it likes; more than this many at once are not loaded ahead
local seen={} -- the models whose pictures were loaded on this map, or could not be
local wish,owner -- the last preview requested and the panel asking for it
local current
-- RequestAsset leaves the whole loaded model in a future until somebody takes its result. Switching
-- previews used to drop the only consumer. Finish those requests without starting any textures, so
-- they join the normal bounded cache. Let a second preview start while the first model finishes.
local finishing={}
local function collect()
 local busy=0
 for id,till in pairs(finishing) do
  local waiting
  if native.CollectAssetLoad then waiting=native.CollectAssetLoad(id)==false
  else
   -- Older natives cannot distinguish a pending model from one already taken and evicted.
   local text,err=native.AssetInfo(id)
   waiting=not text and not err and RealTime()<till
  end
  if waiting then busy=busy+1 else finishing[id]=nil end
 end
 return busy
end
-- Gives the game what the natives have ready of a model's pictures.
local function feed(job)
 if not job.feeding then return end
 local over,why=native.FeedPictures(job.id,job.mounted and share() or 0)
 if over==false then return end
 job.feeding=nil job.fed=over==true job.refused=over==nil
 if over==nil and P.feedError~=why then P.feedError=why MsgN('[Model Hotloader] Pictures are loaded by the game itself: '..mmdhl.Localize(tostring(why))) end
end
-- What has been given is let go: the materials hold it by now. The rest of an abandoned one is given up.
local function endFeed(job) if job.feeding or job.fed then job.feeding,job.fed=nil,nil native.FeedPictures() end end
-- Before a step's lookups: the natives wait for the render thread once, and the clock of the step starts after that.
local function settle() if native.SettleDrawing then native.SettleDrawing() end end
-- One model's pictures. Runs a step a frame. A large one takes a frame of its own, small ones share one.
local function load(job)
 local id=job.id
 if not digest(id) or not mmdhl.InCache('assets/'..id..'/manifest.json') then return end
 local started,why=native.RequestAsset(id)
 if not started then return why end
 local till,info,err=RealTime()+60
 job.loading=till
 -- Only a committed spawn starts reading an existing archive during the fit. A preview
 -- can be abandoned at the next click. A new archive may still be under construction.
 local archive='mmd_hotloader/assets/'..id..'/materials-v5.gma'
 if job.number and mmdhl.InCache('assets/'..id..'/materials-v5.gma') then
  -- The natives open the archive first: its first opening took 20 ms, on the game's thread when the game mounted it.
  if native.FeedPictures then
   job.feeding=true feed(job)
   if job.feeding then coroutine.yield() coroutine.yield() job.mounted=mmdhl.MountPackage('data/'..archive) if not job.mounted then endFeed(job) end end
  end
  if not job.feeding and native.PicturesRead then native.PicturesRead(id) end
 end
 repeat
  coroutine.yield()
  feed(job)
  info,err=mmdhl.DescribeAsset(id)
 until info or err or RealTime()>till
 if not info and not err then return end
 job.loading=nil
 if err then return err end
 job.mounted=mmdhl.MountPackage('data/'..archive) if not job.mounted then return end
 if native.FeedPictures and not job.fed and not job.refused then job.feeding=true end
 till=RealTime()+Read
 while job.feeding do coroutine.yield() feed(job) if RealTime()>till then endFeed(job) end end
 -- Not given: the natives read the archive beside the game, so that only the game's own share is left for its thread.
 if not job.fed then repeat coroutine.yield() until not native.PicturesRead or native.PicturesRead(id) or RealTime()>till end
 coroutine.yield() settle() local began=SysTime()
 local function rest() if SysTime()-began>math.max(.002,share()) then coroutine.yield() settle() began=SysTime() end end
 for _,part in ipairs(info.materials or {}) do
  local material=isstring(part.path) and Material(part.path)
  if material and not material:IsError() then material:GetTexture('$basetexture') end
  rest()
 end
 -- What its first draw would make of them, for a character that is to come (native_render.lua).
 if job.number and mmdhl.ReadyMaterials then mmdhl.ReadyMaterials(id,info,rest) end
end
local function answer(number) net.Start(message) net.WriteUInt(number,16) net.SendToServer() end
local function step()
 -- A preview makes room for a character that is to come, and for the next preview. What it has loaded stays loaded.
 if owner and (owner~=mmdhl.previewOwner or not IsValid(owner) or not mmdhl.PanelVisible(owner)) then wish,owner=nil,nil end
 if current and not current.number and (queue[1] or current.id~=wish) then
  if queue[1] and queue[1].id==current.id then current.number=table.remove(queue,1).number
  else endFeed(current) finishing[current.id]=current.loading current=nil end
 end
 local busy=collect()
 local job=current or table.remove(queue,1) or busy<2 and wish and not seen[wish] and {id=wish}
 if not job then
  if busy==0 then hook.Remove('PostRender','MMDHL.Pictures') hook.Remove('Think','MMDHL.Pictures') end
  return
 end
 finishing[job.id]=nil
 current=job
 job.run=job.run or coroutine.create(load)
 local ok,why=coroutine.resume(job.run,job)
 if not ok then ErrorNoHalt('[Model Hotloader] '..tostring(why)..'\n') end
 if not ok or coroutine.status(job.run)=='dead' then
  endFeed(job) current=nil finishing[job.id]=job.loading
  if digest(job.id) then seen[job.id]=why or true end
  if job.number then answer(job.number) end
 end
end
-- All of it happens at the end of a frame. Whatever asks the game for a texture, a material or a model waits until its render
-- thread has done all it has: 15 ms and more in the middle of a frame, for each picture and each material of a step. At its
-- end the game waits for that anyway. While no frames are drawn, Think does it.
local drawn,worked=0
-- Once a frame, also where another addon or a headset draws a second view in it.
local function atFrameEnd() drawn=RealTime() if worked~=drawn then worked=drawn step() end end
local function between() if RealTime()-drawn>.25 then step() end end
local function begin() drawn=RealTime() hook.Add('PostRender','MMDHL.Pictures',atFrameEnd) hook.Add('Think','MMDHL.Pictures',between) end
-- Whether a model's pictures are there. Whoever wants to draw one asks every frame; from the first question on they are loaded.
function P.Loaded(id,panel)
 if seen[id] or not digest(id) then return true end
 owner=panel
 if wish~=id then wish=id begin() end
 return false
end
-- Only the job requests a model. A preview can otherwise start a worker on each selection, even
-- for one passed over before the next Think. A cache eviction since the last preview starts a fresh job.
function P.Preview(id)
 if not P.Loaded(id,mmdhl.previewOwner) then return end
 wish,owner=nil,nil
 local why=seen[id]
 if isstring(why) then seen[id]=nil return nil,why end
 local info,err=mmdhl.DescribeAsset(id)
 if not info and not err then seen[id]=nil end
 return info,err
end
net.Receive(message,function()
 local number,id=net.ReadUInt(16),net.ReadString()
 if #queue>=Most then answer(number) return end
 queue[#queue+1]={number=number,id=id}
 begin()
end)
