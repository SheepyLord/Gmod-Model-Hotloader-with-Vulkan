-- Bullet holes in imported characters (GitHub issue 41 of the RTX package): shots tear holes in a Model Hotloader
-- character's clothing. On by default since ADR 0530. Both realms: the server sends each hit on a carrier to the
-- clients that see it, as a point and a direction on the bone it hit. Each client renders the same hit as a mesh
-- cut in vanilla or a per-part mask in Remix. The server keeps each character's last hits for later players, corpses,
-- duplicates and saves. While the switch is off none of it runs: no hook, no timer, no message (D.SetActive in each
-- realm). Settings: damage_ui.lua (the library's Physics & Performance tab).
mmdhl=mmdhl or {}
mmdhl.damage=mmdhl.damage or {}
local D=mmdhl.damage
D.active,D.watching=nil,nil -- (read again by a developer: its hooks are put in place anew)
D.NET='MMDHL.Damage'
D.NET_CLEAR='MMDHL.DamageClear'
D.NET_STATE='MMDHL.DamageState'
-- The server's settings (replicated; its host changes them): {console variable, default, min, max, help}.
D.SETTINGS={
 {'mmdhl_damage','1',0,1,'Bullet holes in imported characters: 1 lets shots tear holes in Model Hotloader characters\' clothing, 0 leaves everybody whole'},
 {'mmdhl_damage_ragdolls','1',0,1,'Bullet holes: ragdolls take them'},
 {'mmdhl_damage_npcs','1',0,1,'Bullet holes: NPCs take them'},
 {'mmdhl_damage_players','1',0,1,'Bullet holes: players take them'},
 {'mmdhl_damage_corpses','1',0,1,'Bullet holes: corpses the server keeps take them'},
 {'mmdhl_damage_blasts','1',0,1,'Bullet holes: explosions tear holes too'},
}
-- Each player's own: how holes look on their screen.
D.CLIENT_SETTINGS={
 {'mmdhl_damage_show','1',0,1,'Bullet holes: 1 shows them on this computer'},
 {'mmdhl_damage_size','100',25,300,'Bullet holes: hole size, percent of the size a hit\'s damage gives'},
 {'mmdhl_damage_fray','25',0,90,'Bullet holes: how ragged a hole\'s edge is, percent'},
 {'mmdhl_damage_through','1',0,1,'Bullet holes: 1 lets a shot tear the clothing under the first layer it hits too'},
 {'mmdhl_damage_depth','12',1,40,'Bullet holes: how far under the first layer a shot still tears clothing, in units on a character of ordinary size; the body ends it sooner'},
 {'mmdhl_damage_beneath','0',0,2,'Bullet holes: what shows where a model has no body under its clothing: 0 its own skin, 1 a dark inside, 2 nothing'},
 {'mmdhl_damage_parts','0',0,2,'Bullet holes: which parts tear: 0 clothing and accessories, 1 every part, 2 each character\'s own choice'},
 {'mmdhl_damage_holes','64',8,512,'Bullet holes: holes per character; past it the oldest go'},
 {'mmdhl_damage_resolution','0',0,2048,'Bullet hole edge detail in vanilla and mask resolution in RTX Remix. 0 selects automatic, 512 low, 1024 medium, 2048 high.'},
}
for _,d in ipairs(D.SETTINGS) do CreateConVar(d[1],d[2],FCVAR_REPLICATED,d[5],d[3],d[4]) end
if CLIENT then for _,d in ipairs(D.CLIENT_SETTINGS) do CreateClientConVar(d[1],d[2],false,false,d[5],d[3],d[4]) end end
local function on(name) local c=GetConVar(name) return c~=nil and c:GetBool() end
-- The game keeps every archived variable's value, changed or not, so a better default would never reach anyone who ran an
-- earlier one. None of these is archived: what somebody changed is kept here, in a small file for each realm, until it is
-- back at its default. (So the switch needed no move when its default went from 0 to 1, ADR 0530: no file holds a 0, a 1
-- kept from before is what the default is now and is let go of, and an "off" from now on is kept.)
local function keepChanges(settings,path)
 local changed=util.JSONToTable(file.Read(path,'DATA') or '') or {}
 for _,d in ipairs(settings) do
  local name,default,value=d[1],tonumber(d[2]),tonumber(changed[d[1]])
  if value and value~=default then GetConVar(name):SetString(tostring(math.Clamp(value,d[3],d[4]))) else changed[name]=nil end
  cvars.AddChangeCallback(name,function(_,_,new)
   new=tonumber(new)
   if new==default then new=nil end
   if changed[name]==new then return end
   changed[name]=new
   if next(changed)==nil then file.Delete(path) else file.CreateDir('mmd_hotloader') file.Write(path,util.TableToJSON(changed)) end
  end,'MMDHL.DamageKept')
 end
end
if SERVER then keepChanges(D.SETTINGS,'mmd_hotloader/damage_server.json') end
if CLIENT then keepChanges(D.CLIENT_SETTINGS,'mmd_hotloader/damage_client.json') end
D.KIND_BULLET,D.KIND_BLAST=0,1
-- How far before a hit's point the shot is traced from on the client: a bullet's point lies on the carrier's hull, near
-- the drawn cloth; a blast's on a bone inside the body.
D.BACK={[0]=12,[1]=40}
-- A character's last LOG_SIZE hits stay on the server: a client asks for them when it gets an instance for the character
-- (a player who joined, or whose game let the character go out of sight and back), its corpse takes them, and duplicates
-- and saves keep them (the entity modifier MODIFIER).
D.NET_LOG='MMDHL.DamageLog'
D.MODIFIER='MMDHLDamage'
D.LOG_SIZE=64
-- A log also holds the poses its hits were made in, so a game that paints them later finds the cloth where it hung then,
-- whatever the body has done since: at most POSE_BONES bones each. A pose is a list of whole numbers, never changed once
-- made: the world's up in the frame of the carrier's root (bone 0) times 1000, then for each other bone the server knew its
-- index, its place beside the root (32 a unit) and its turn (65536 a full one).
D.POSE_BONES=128
-- And what the server never sees, as hair and clothing physics runs on each game: the word of a game that painted the hit
-- as it happened. The natives give it with the hit, rows of eight whole numbers (damage.hpp, readCloth): the shot, how deep
-- its cut began and how far its hole reached (or that it cut nothing), then each bone under the hole where it was. The game
-- keeps it for its own repaints, and the host's game tells its server, which passes it on with the log. The server takes no
-- other player's word for it. At most CLOTH_BONES rows a hit.
D.NET_CLOTH='MMDHL.DamageCloth'
D.CLOTH_SHOT,D.CLOTH_CUT=65535,65534
D.CLOTH_BONES=126
-- The poses and words that go with one log, in bytes: a message holds 64 KB.
D.LOG_ROOM=49152
-- Poses and words never change once made: their bytes, two a number, are put together once however many games they go to.
local packed=setmetatable({},{__mode='k'})
local function two(v) v=v%65536 return string.char(math.floor(v/256),v%256) end
local function whole(s,at,signed) local a,b=string.byte(s,at,at+1) local v=a*256+b return signed and v>32767 and v-65536 or v end
function D.PackPose(pose)
 if packed[pose] then return packed[pose] end
 local out={two(pose[1]),two(pose[2]),two(pose[3])}
 for i=4,#pose,7 do
  out[#out+1]=string.char(pose[i])
  for k=1,6 do out[#out+1]=two(pose[i+k]) end
 end
 packed[pose]=table.concat(out)
 return packed[pose]
end
function D.UnpackPose(s)
 local out={whole(s,1,true),whole(s,3,true),whole(s,5,true)}
 for at=7,#s,13 do
  out[#out+1]=string.byte(s,at)
  for k=0,5 do out[#out+1]=whole(s,at+1+k*2,k<3) end
 end
 return out
end
function D.PackCloth(cloth)
 if packed[cloth] then return packed[cloth] end
 local out={}
 for i,v in ipairs(cloth) do out[i]=two(v) end
 packed[cloth]=table.concat(out)
 return packed[cloth]
end
function D.UnpackCloth(s)
 local out={}
 for i=1,#s/2 do out[i]=whole(s,i*2-1,i%8~=1) end
 return out
end
function D.WriteCloth(cloth) local s=cloth and D.PackCloth(cloth) or '' net.WriteUInt(#s/16,7) if s~='' then net.WriteData(s,#s) end end
-- A word, or nil for none.
function D.ReadCloth() local rows=net.ReadUInt(7) return rows>0 and D.UnpackCloth(net.ReadData(rows*16)) or nil end
-- A hit's word from a message or a copy, or nil: the shot first, then its cut, then bones, every number checked.
function D.CleanCloth(cloth)
 if not istable(cloth) or #cloth%8~=0 or #cloth/8>D.CLOTH_BONES or cloth[1]~=D.CLOTH_SHOT or cloth[9]~=D.CLOTH_CUT then return nil end
 local out={}
 for i=1,#cloth do
  local v,bone=cloth[i],i%8==1
  if type(v)~='number' or v~=math.floor(v) or v>(bone and 65535 or 32767) or v<(bone and 0 or -32767) then return nil end
  out[i]=v
 end
 return out
end
-- Whether a word names every bone under its hole (the natives' flag): it finds the hole without the pose.
function D.SaysAll(cloth) return cloth~=nil and math.floor(cloth[14]/2)%2==1 end
-- A hit on the network: its bone, the point and the direction in the bone's frame, the damage, the kind, the seed of its
-- edge and its serial (the server's count, by which a client knows the hits it already has; no server lives to run out).
function D.WriteHit(h)
 net.WriteUInt(h.bone,8)
 net.WriteVector(h.pos)
 net.WriteNormal(h.dir)
 net.WriteUInt(h.damage,10)
 net.WriteUInt(h.kind,2)
 net.WriteUInt(h.seed,16)
 net.WriteUInt(h.serial,32)
end
function D.ReadHit()
 return {bone=net.ReadUInt(8),pos=net.ReadVector(),dir=net.ReadNormal(),damage=net.ReadUInt(10),kind=net.ReadUInt(2),seed=net.ReadUInt(16),serial=net.ReadUInt(32)}
end
-- What goes with a log's hits, the newest first, in LOG_ROOM bytes: their words, by the hit's place, and then the poses of
-- those whose word does not say all, each once, with each pose's place in the list.
function D.Carried(hits)
 local room,words,poses,place=D.LOG_ROOM,{},{},{}
 local function fits(bytes) if bytes>room then return false end room=room-bytes return true end
 for i=#hits,1,-1 do local c=hits[i].cloth if c and fits(#c*2) then words[i]=c end end
 for i=#hits,1,-1 do
  local p=hits[i].pose
  if p and not place[p] and not D.SaysAll(words[i]) and fits(6+(#p-3)/7*13) then poses[#poses+1]=p place[p]=#poses end
 end
 return words,poses,place
end
-- A log's message: the log's number, the serial it is told up to, whether these are all of its hits, then the poses and the
-- hits.
function D.WriteLog(log,hits,all)
 local words,poses,place=D.Carried(hits)
 net.WriteUInt(log.id,32) net.WriteUInt(hits[#hits].serial,32) net.WriteBool(all)
 net.WriteUInt(#poses,7)
 for _,p in ipairs(poses) do local s=D.PackPose(p) net.WriteUInt((#p-3)/7,7) net.WriteData(s,#s) end
 net.WriteUInt(#hits,7)
 for i,h in ipairs(hits) do D.WriteHit(h) net.WriteUInt(h.pose and place[h.pose] or 0,7) D.WriteCloth(words[i]) end
end
function D.ReadLog()
 local log,poses={id=net.ReadUInt(32),upto=net.ReadUInt(32),all=net.ReadBool(),hits={}},{}
 for i=1,net.ReadUInt(7) do poses[i]=D.UnpackPose(net.ReadData(6+net.ReadUInt(7)*13)) end
 for i=1,net.ReadUInt(7) do
  local h=D.ReadHit()
  h.pose=poses[net.ReadUInt(7)] h.cloth=D.ReadCloth()
  log.hits[i]=h
 end
 return log
end

if SERVER then
 for _,name in ipairs({D.NET,D.NET_CLEAR,D.NET_STATE,D.NET_LOG,D.NET_CLOTH}) do util.AddNetworkString(name) end
 local corpses=setmetatable({},{__mode='k'}) -- the ragdolls the game made of a carrier that died
 -- What a Model Hotloader carrier is to the settings ('ragdolls', 'npcs', 'players', 'corpses'), or nil.
 function D.Kind(ent)
  if not IsValid(ent) or not mmdhl.IsMMD or not mmdhl.IsMMD(ent) then return nil end
  if ent:IsPlayer() then return 'players' end
  if ent:IsNPC() or (ent.IsNextBot and ent:IsNextBot()) then return 'npcs' end
  if corpses[ent] then return 'corpses' end
  local class=ent:GetClass()
  if class=='prop_ragdoll' or class=='mmdhl_ragdoll' then return 'ragdolls' end
  return nil
 end
 -- Whether shots tear holes in this entity now.
 function D.Takes(ent)
  if not on('mmdhl_damage') then return false end
  local kind=D.Kind(ent)
  return kind~=nil and on('mmdhl_damage_'..kind)
 end
 -- At most RATE hits a second per entity, BURST at once (a shotgun's pellets).
 D.RATE,D.BURST=30,30
 local budget,asking,clearing=setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'})
 local function take(store,key,rate,burst)
  local now=CurTime() local b=store[key]
  if not b then b={tokens=burst,at=now} store[key]=b end
  b.tokens=math.min(burst,b.tokens+(now-b.at)*rate) b.at=now
  if b.tokens<1 then return false end
  b.tokens=b.tokens-1 return true
 end
 function D.Allow(ent) return take(budget,ent,D.RATE,D.BURST) end
 -- A player's game asks for a character's log when it gets an instance for it: at most ASK_RATE a second, ASK_BURST at
 -- once (its client asks 16 a second at most).
 D.ASK_RATE,D.ASK_BURST=20,64
 -- The bones the server has set up (index, position, angles for each): one it has not (it sets up those its hitboxes and
 -- physics need) reads as the entity itself.
 function D.Bones(ent)
  local out,at={},ent:GetPos()
  for i=0,math.min(ent:GetBoneCount() or 0,D.POSE_BONES)-1 do
   local pos,ang=ent:GetBonePosition(i)
   -- A ragdoll's root is where the entity is.
   if pos and (pos:DistToSqr(at)>1e-4 or (i==0 and ent:IsRagdoll())) then out[#out+1]={i,pos,ang} end
  end
  return out
 end
 -- The bone a trace hit: a ragdoll's physics bone, an animated model's hitbox, else the nearest bone to the point.
 function D.NearestBone(ent,pos)
  local best,bestDistance=0,math.huge
  for _,b in ipairs(D.Bones(ent)) do local d=b[2]:DistToSqr(pos) if d<bestDistance then best,bestDistance=b[1],d end end
  return best
 end
 local function round(v) return math.floor(v+.5) end
 local function turn(a) return round((a%360)*65536/360)%65536 end
 -- The pose a body has now, or nil where the server does not know its root.
 function D.Pose(ent)
  local bones=D.Bones(ent)
  local root=bones[1]
  if not root or root[1]~=0 then return nil end
  local up=WorldToLocal(Vector(0,0,1),angle_zero,vector_origin,root[3])
  local out={round(up.x*1000),round(up.y*1000),round(up.z*1000)}
  for i=2,#bones do
   local pos,ang=WorldToLocal(bones[i][2],bones[i][3],root[2],root[3])
   local x,y,z=round(pos.x*32),round(pos.y*32),round(pos.z*32)
   -- A giant's limbs are further than a pose can say: its hits are traced on the pose they meet.
   if math.max(math.abs(x),math.abs(y),math.abs(z))>32767 then return nil end
   local n=#out
   out[n+1],out[n+2],out[n+3],out[n+4]=bones[i][1],x,y,z
   out[n+5],out[n+6],out[n+7]=turn(ang.p),turn(ang.y),turn(ang.r)
  end
  return out
 end
 -- Whether two poses are one to a hole: each bone within three quarters of a unit and four degrees.
 function D.SamePose(a,b)
  if a==b then return true end
  if #a~=#b then return false end
  for k=1,3 do if math.abs(a[k]-b[k])>70 then return false end end
  for i=4,#a,7 do
   if a[i]~=b[i] then return false end
   for k=1,3 do if math.abs(a[i+k]-b[i+k])>24 then return false end end
   for k=4,6 do local d=math.abs(a[i+k]-b[i+k]) if math.min(d,65536-d)>728 then return false end end
  end
  return true
 end
 -- A body is read once a tick, for all of a shot's pellets.
 local posed=setmetatable({},{__mode='k'})
 local function poseNow(ent,bone)
  local tick,p=engine.TickCount(),posed[ent]
  if not p or p.tick~=tick then p={tick=tick,pose=D.Pose(ent)} posed[ent]=p end
  if not p.pose or bone==0 then return p.pose end
  for i=4,#p.pose,7 do if p.pose[i]==bone then return p.pose end end
  return nil
 end
 function D.HitBone(ent,tr)
  local class=ent:GetClass()
  if (class=='prop_ragdoll' or class=='mmdhl_ragdoll') and tr.PhysicsBone and ent.TranslatePhysBoneToBone then
   local bone=ent:TranslatePhysBoneToBone(tr.PhysicsBone)
   if bone and bone>=0 then return bone end
  end
  if tr.HitBox and tr.HitBox>=0 and ent.GetHitBoxBone then
   local bone=ent:GetHitBoxBone(tr.HitBox,ent:GetHitboxSet() or 0)
   if bone and bone>=0 then return bone end
  end
  return D.NearestBone(ent,tr.HitPos)
 end
 -- A hit as its bone sees it: the point and the direction in the bone's frame, so each client finds it on its own pose.
 local serial=0
 function D.Message(ent,bone,pos,dir)
  local bonePos,boneAng=ent:GetBonePosition(bone)
  if not bonePos then return nil end
  local localPos=WorldToLocal(pos,angle_zero,bonePos,boneAng)
  local localDir=WorldToLocal(dir,angle_zero,vector_origin,boneAng)
  localDir:Normalize()
  return {bone=bone,pos=localPos,dir=localDir,pose=poseNow(ent,bone)}
 end
 local function nextSerial() serial=serial%4294967295+1 return serial end
 -- Each entity's last hits, {asset=, id=, hits={...}}: a table of its own, not a field of the entity, which the duplicator
 -- would copy by reference into the entity's copies. Its number is new whenever its past changes, so a game that has it up
 -- to a serial is sent only what came after.
 local logs,numbered=setmetatable({},{__mode='k'}),0
 local bySerial=setmetatable({},{__mode='v'}) -- serial -> the hit, while a log holds it (its corpse's holds the same one)
 -- An entity's log, until it carries another character. (A player's ragdoll carries none on the server: each game gives it
 -- the player's.)
 function D.Log(ent)
  local log,asset=logs[ent],mmdhl.GetAsset(ent) or ''
  if log and asset~='' and log.asset~=asset then logs[ent]=nil return nil end
  return log
 end
 -- Duplicates and saves keep the log, stored when the entity is copied (as carrier.lua stores the character's state). An
 -- NPC copied and pasted in one session gets the function with the other's fields, which does for it too.
 local tracked,chained=setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'})
 local function track(ent)
  local previous=ent.PreEntityCopy
  if tracked[ent] or chained[previous or false] then return end
  local function store(e,...) if previous then previous(e,...) end D.StoreLog(e) end
  ent.PreEntityCopy=store
  tracked[ent],chained[store]=true,true
 end
 local function setLog(ent,asset,hits) numbered=numbered+1 logs[ent]={asset=asset,id=numbered,hits=hits} track(ent) end
 -- Everyone whose game has the character: the engine sends it to all who may see its bounds, which can reach into a
 -- player's sight where the point that was hit does not. Asked once a tick, for all of an explosion's holes.
 local watching=setmetatable({},{__mode='k'})
 local function viewers(ent,where)
  local tick,w=engine.TickCount(),watching[ent]
  if not w or w.tick~=tick then
   w={tick=tick} watching[ent]=w
   for _,ply in ipairs(player.GetHumans()) do
    local eyes=ply:GetViewEntity()
    if (IsValid(eyes) and eyes or ply):TestPVS(ent) then w[#w+1]=ply end
   end
  end
  local to=RecipientFilter()
  to:AddPVS(where)
  for _,ply in ipairs(w) do to:AddPlayer(ply) end
  return to
 end
 function D.Send(ent,hit,damage,kind,where)
  local id=nextSerial()
  local h={bone=hit.bone,pos=hit.pos,dir=hit.dir,damage=math.Clamp(math.floor((damage or 0)+.5),0,1023),kind=kind,seed=(id-1)%65535+1,serial=id,pose=hit.pose}
  if not D.Log(ent) then setLog(ent,mmdhl.GetAsset(ent) or '',{}) end
  local hits=logs[ent].hits
  -- A body that has not moved since its last hit shares that one's pose.
  local last=hits[#hits]
  if h.pose and last and last.pose and D.SamePose(last.pose,h.pose) then h.pose=last.pose end
  hits[#hits+1]=h
  bySerial[id]=h
  if #hits>D.LOG_SIZE then table.remove(hits,1) end
  net.Start(D.NET)
   net.WriteEntity(ent)
   D.WriteHit(h)
  net.Send(viewers(ent,where))
  hook.Run('MMDHL.DamageSent',ent,hit,damage,kind)
 end
 -- Logs go to a player as fast as their connection takes them: LOG_WINDOW bytes at once, or one log that is longer, and
 -- more as their game says that one arrived. On a slow connection a few hundred KB at once would hold up whatever else the
 -- server tells that player.
 D.LOG_WINDOW=16384
 local owed=setmetatable({},{__mode='k'}) -- player -> {list={entity,...}, want={[entity]={id=,upto=}}, out={bytes,...}, bytes=}
 local function serve(ply,o)
  while o.list[1]~=nil and (o.bytes==0 or o.bytes<D.LOG_WINDOW) do
   local ent=table.remove(o.list,1)
   local want,log=o.want[ent],IsValid(ent) and D.Log(ent)
   o.want[ent]=nil
   if log then
    -- Only what this game has not had of it, if it has this one.
    local all=want.id~=log.id
    local hits={} for _,h in ipairs(log.hits) do if all or h.serial>want.upto then hits[#hits+1]=h end end
    if hits[1] then
     net.Start(D.NET_LOG)
      net.WriteEntity(ent)
      D.WriteLog(log,hits,all)
      o.out[#o.out+1]=net.BytesWritten() o.bytes=o.bytes+o.out[#o.out]
     net.Send(ply)
    end
   end
  end
 end
 -- From a player's game: true, a log arrived; false, a character it has a new instance for, the log it has of it and up to
 -- which serial.
 net.Receive(D.NET_LOG,function(_,ply)
  if not IsValid(ply) then return end
  local o=owed[ply]
  if net.ReadBool() then
   if o and o.out[1] then o.bytes=o.bytes-table.remove(o.out,1) serve(ply,o) end
   return
  end
  if not on('mmdhl_damage') or not take(asking,ply,D.ASK_RATE,D.ASK_BURST) then return end
  local ent=net.ReadEntity()
  if not IsValid(ent) or not D.Log(ent) then return end
  if not o then o={list={},want={},out={},bytes=0} owed[ply]=o end
  if not o.want[ent] then o.list[#o.list+1]=ent end
  o.want[ent]={id=net.ReadUInt(32),upto=net.ReadUInt(32)}
  serve(ply,o)
 end)
 -- The host's game says where the cloth under a hole hung when it painted it. The host is the server's own player, so
 -- its word is the server's; anyone else's would go into what other players see.
 net.Receive(D.NET_CLOTH,function(_,ply)
  if not IsValid(ply) or not ply:IsListenServerHost() then return end
  local h=bySerial[net.ReadUInt(32)]
  local cloth=D.CleanCloth(D.ReadCloth())
  if h and cloth and not h.cloth then h.cloth=cloth end
 end)
 -- A corpse, a player's ragdoll, a body that stands in for a character or gives it back: the same hits (with their
 -- serials, which the games that saw them already have) beside those it took itself, the newest LOG_SIZE in order.
 function D.CopyLog(from,to)
  if not IsValid(from) or not IsValid(to) or to==from then return end -- a body that was removed while it stood in gives nothing back
  local log=D.Log(from)
  if not log or #log.hits==0 then return end
  local hits,have={},{}
  local function add(list) for _,h in ipairs(list) do if not have[h.serial] then have[h.serial]=true hits[#hits+1]=h end end end
  add(log.hits)
  local own=D.Log(to)
  if own and own.asset==log.asset then add(own.hits) end
  table.sort(hits,function(a,b) return a.serial<b.serial end)
  while #hits>D.LOG_SIZE do table.remove(hits,1) end
  setLog(to,log.asset,hits)
 end
 function D.StoreLog(ent)
  if not duplicator then return end
  duplicator.ClearEntityModifier(ent,D.MODIFIER)
  local log=D.Log(ent)
  if not log or #log.hits==0 then return end
  local list={}
  local words,poses,place=D.Carried(log.hits)
  for i,h in ipairs(log.hits) do list[i]={h.bone,h.pos.x,h.pos.y,h.pos.z,h.dir.x,h.dir.y,h.dir.z,h.damage,h.kind,h.seed,h.pose and place[h.pose] or 0,words[i]} end
  duplicator.StoreEntityModifier(ent,D.MODIFIER,{version=2,asset=log.asset,hits=list,poses=poses})
 end
 local function number(v,lo,hi,integer)
  if type(v)~='number' or v~=v or v<lo or v>hi or (integer and v~=math.floor(v)) then return nil end
  return v
 end
 -- A stored pose, or nil: every number checked, the bones in order.
 function D.CleanPose(p)
  if not istable(p) then return nil end
  local n,out,last=#p,{},0
  if n<3 or (n-3)%7~=0 or (n-3)/7>=D.POSE_BONES then return nil end
  for k=1,3 do out[k]=number(p[k],-1000,1000,true) if not out[k] then return nil end end
  for i=4,n,7 do
   out[i]=number(p[i],last+1,D.POSE_BONES-1,true)
   if not out[i] then return nil end
   last=out[i]
   for k=1,3 do out[i+k]=number(p[i+k],-32767,32767,true) if not out[i+k] then return nil end end
   for k=4,6 do out[i+k]=number(p[i+k],0,65535,true) if not out[i+k] then return nil end end
  end
  return out
 end
 -- A stored log as the server keeps it, or nil. Every value is checked (a dupe file can come from anyone); the hits get
 -- new serials (each game counts from the start) and keep their seeds, so the holes look as they did. Version 1 has no
 -- poses.
 function D.CleanLog(data)
  if not istable(data) or (data.version~=1 and data.version~=2) or not istable(data.hits) or not isstring(data.asset) or #data.asset~=64 or data.asset:find('[^0-9a-f]') then return nil end
  local poses={}
  if data.version==2 and istable(data.poses) then for i=1,D.LOG_SIZE do poses[i]=D.CleanPose(data.poses[i]) or false end end
  local hits,count={},#data.hits
  for i=math.max(1,count-D.LOG_SIZE+1),count do
   local h=data.hits[i]
   if istable(h) then
    local bone,damage,kind,seed=number(h[1],0,255,true),number(h[8],0,1023,true),number(h[9],0,3,true),number(h[10],0,65535,true)
    local px,py,pz=number(h[2],-1024,1024),number(h[3],-1024,1024),number(h[4],-1024,1024)
    local dx,dy,dz=number(h[5],-2,2),number(h[6],-2,2),number(h[7],-2,2)
    if bone and damage and kind and seed and px and py and pz and dx and dy and dz then
     local dir=Vector(dx,dy,dz)
     if dir:LengthSqr()>.25 then
      dir:Normalize()
      hits[#hits+1]={bone=bone,pos=Vector(px,py,pz),dir=dir,damage=damage,kind=kind,seed=seed,serial=nextSerial(),pose=poses[number(h[11],1,D.LOG_SIZE,true) or 0] or nil,cloth=D.CleanCloth(h[12])}
     end
    end
   end
  end
  return #hits>0 and {asset=data.asset,hits=hits} or nil
 end
 if duplicator then
  duplicator.RegisterEntityModifier(D.MODIFIER,function(_,ent,data)
   if not IsValid(ent) then return end
   local log=D.CleanLog(data)
   if log then setLog(ent,log.asset,log.hits) end
  end)
 end
 -- A player whom others cannot hurt keeps their clothing too, on a server where others could shoot at it.
 local function spared(ent,attacker)
  if not ent:IsPlayer() or game.SinglePlayer() then return false end
  return ent:HasGodMode() or gamemode.Call('PlayerShouldTakeDamage',ent,IsValid(attacker) and attacker or NULL)==false
 end
 -- A bullet with its own trace (FireBullets: players, NPCs and most weapon bases), each pellet on its own.
 local struck=setmetatable({},{__mode='k'}) -- entity -> the tick such a bullet last met it in
 local function fired(shooter,data)
  local tr=istable(data) and data.Trace
  local ent=tr and tr.Entity
  if not IsValid(ent) or not D.Takes(ent) then return end
  struck[ent]=engine.TickCount()
  local dir=tr.Normal
  if not dir or dir:IsZero() or spared(ent,IsValid(data.Attacker) and data.Attacker or shooter) or not D.Allow(ent) then return end
  local damage=tonumber(data.Damage) or 0
  if damage<=0 then
   local id=game.GetAmmoID(data.AmmoType or '')
   if id and id>0 then damage=(IsValid(shooter) and shooter:IsPlayer()) and game.GetAmmoPlayerDamage(id) or game.GetAmmoNPCDamage(id) end
  end
  if damage<=0 then damage=10 end
  local hit=D.Message(ent,D.HitBone(ent,tr),tr.HitPos,dir)
  if hit then D.Send(ent,hit,damage,D.KIND_BULLET,tr.HitPos) end
 end
 -- Who has the hole of damage an entity takes: itself, but for a character a body stands in for (active.lua). The body has
 -- its own hits and passes their damage on, so the character's would be the same ones again; the one that had it taken came
 -- before there was a body, whose it is.
 local stands=setmetatable({},{__mode='k'}) -- character -> {body=, tick= when it was taken}
 local function bearer(ent)
  if not ent:GetNW2Bool('MMDHLActiveTaken',false) then return ent end
  local s=stands[ent]
  return s and s.tick==engine.TickCount() and IsValid(s.body) and s.body or nil
 end
 -- An explosion: holes on the side that faces it, toward random bones.
 local function blast(ent,to,info)
  local origin=info:GetReportedPosition()
  if origin:IsZero() then origin=info:GetDamagePosition() end
  if origin:IsZero() then return end
  local damage=info:GetDamage()
  local bones=D.Bones(ent)
  if #bones<1 then return end
  local count=math.Clamp(math.floor(damage/25),1,6)
  for _=1,count do
   if not D.Allow(to) then return end
   local bone=bones[math.random(#bones)]
   local at=bone[2]
   local dir=at-origin
   if dir:LengthSqr()>1 then
    local hit=D.Message(ent,bone[1],at,dir:GetNormalized())
    if hit then D.Send(to,hit,damage/count,D.KIND_BLAST,at) end
   end
  end
 end
 -- Explosions, and bullet damage that came another way (a weapon base's own bullets), when no traced bullet met the entity
 -- in its tick.
 local function hurt(ent,info)
  if not D.Takes(ent) then return end
  local explosion=info:IsExplosionDamage()
  if explosion then if not on('mmdhl_damage_blasts') then return end
  elseif not info:IsBulletDamage() or struck[ent]==engine.TickCount() then return end
  local to=bearer(ent)
  if not to or spared(ent,info:GetAttacker()) then return end
  if explosion then blast(ent,to,info) return end
  local pos,force=info:GetDamagePosition(),info:GetDamageForce()
  if pos:IsZero() or force:IsZero() then return end
  local hit=D.Message(ent,D.NearestBone(ent,pos),pos,force:GetNormalized())
  if not hit then return end
  local tick,damage=engine.TickCount(),info:GetDamage()
  -- A weapon that deals its damage before its bullet is traced: wait for that one.
  timer.Simple(0,function()
   if not IsValid(to) or struck[ent]==tick or not D.Allow(to) then return end
   D.Send(to,hit,damage,D.KIND_BULLET,pos)
  end)
 end
 -- A Model Hotloader NPC's or player's ragdoll left on the server is a corpse to the settings, and keeps the holes.
 local function died(owner,ragdoll)
  if IsValid(owner) and IsValid(ragdoll) and mmdhl.IsMMD and mmdhl.IsMMD(owner) then corpses[ragdoll]=true D.CopyLog(owner,ragdoll) end
 end
 -- The clear for everyone: one character's holes, or with nil every hit up to now. A game that has the character out of
 -- sight keeps what it painted until told.
 local function tell(ent,ply)
  net.Start(D.NET_CLEAR) net.WriteBool(ent==nil)
  if ent then net.WriteEntity(ent) else net.WriteUInt(serial,32) end
  if ply then net.Send(ply) else net.Broadcast() end
 end
 function D.ClearFor(ent)
  if not IsValid(ent) then return end
  logs[ent]=nil
  tell(ent)
  hook.Run('MMDHL.DamageCleared',ent)
 end
 -- Whether a player may clear a character now: one that has hits, a few a second.
 function D.MayClear(ply,ent) local log=D.Log(ent) return log~=nil and #log.hits>0 and take(clearing,ply,2,5) end
 -- "Clear all holes" of a player's settings: in a game they host every log goes, for everyone; another player's own screen
 -- is cleared of the hits up to now, also of those it has not heard of.
 net.Receive(D.NET_CLEAR,function(_,ply)
  if not IsValid(ply) or not take(clearing,ply,2,5) then return end
  if not ply:IsListenServerHost() then tell(nil,ply) return end
  for ent in pairs(logs) do logs[ent]=nil end
  tell(nil)
 end)
 -- What the game is watched for, while the switch is on.
 local watched={PostEntityFireBullets=fired,EntityTakeDamage=hurt,CreateEntityRagdoll=died,
  -- A body that stands in for a living character (active.lua) has its holes and takes more; the character has them all when
  -- it is given back.
  MMDHLActiveTaken=function(npc,body) stands[npc]={body=body,tick=engine.TickCount()} D.CopyLog(npc,body) end,
  MMDHLActiveReturned=function(npc) D.CopyLog(npc:GetNW2Entity('MMDHLFormerActor'),npc) end,
  -- A player's ragdoll keeps their holes; their next life starts without them.
  PostPlayerDeath=function(ply)
   local ragdoll=ply.GetRagdollEntity and ply:GetRagdollEntity()
   if IsValid(ragdoll) then D.CopyLog(ply,ragdoll) end
  end,
  PlayerSpawn=function(ply) if D.Log(ply) then D.ClearFor(ply) end end}
 function D.SetActive(active)
  if active==(D.active==true) then return end
  D.active=active
  for event,fn in pairs(watched) do if active then hook.Add(event,'MMDHL.Damage',fn) else hook.Remove(event,'MMDHL.Damage') end end
  -- Nobody counted the players' lives meanwhile: each goes on without holes.
  if active then for _,ply in ipairs(player.GetAll()) do logs[ply]=nil end end
 end
 -- A replicated value runs no change callback on a client: the server tells them.
 cvars.AddChangeCallback('mmdhl_damage',function(_,_,value)
  local active=(tonumber(value) or 0)~=0
  if active==(D.active==true) then return end
  D.SetActive(active)
  net.Start(D.NET_STATE) net.WriteBool(active) net.Broadcast()
 end,'MMDHL.Damage')
 D.SetActive(on('mmdhl_damage'))
end

if CLIENT then
 local native=mmdhl.native
 -- What this game knows of an instance, gone with it: ent (who draws it), list (the natives' numbers of the shots that made
 -- its holes), set and order (the server's serials of its newest SEEN hits, so a log adds the rest), live and log (hits still
 -- to paint: as they happened, and a log's) and prepared (its model's chunk index was asked for).
 local made={}
 local had=setmetatable({},{__mode='k'}) -- entity -> {asset=, id=, upto=, hits=}: its log as far as the server has told it
 local synced=setmetatable({},{__mode='k'}) -- entity -> the instance its log was asked for
 local cloths,clothOrder={},{} -- serial -> the cloth under a hole this game painted as it happened, the newest CLOTHS
 local mended=0 -- the serial up to which this player cleared every hole
 D.CLOTHS=2048
 D.SEEN=D.LOG_SIZE*2
 D.ASKS_PER_TICK=8   -- logs asked for every half second, at most (the server answers 20 a second)
 function D.Available()
  return native~=nil and isfunction(native.DamageHit) and isfunction(native.DamageAvailable) and native.DamageAvailable()
 end
 function D.UsingMesh()
  if native and isfunction(native.DamageRenderer) then return native.DamageRenderer()=='mesh' end
  return mmdhl.Standalone==true and not D.Available()
 end
 function D.Showing() return D.Available() and on('mmdhl_damage_show') end
 local function int(name,fallback) local c=GetConVar(name) return c and c:GetInt() or fallback end
 -- What lies beneath a hole where the model has nothing: the natives draw it, for every character at once.
 local function beneath() if D.active and native~=nil and isfunction(native.DamageBeneath) then native.DamageBeneath(int('mmdhl_damage_beneath',0)) end end
 cvars.AddChangeCallback('mmdhl_damage_beneath',beneath,'MMDHL.DamageBeneath')
 local function record(instance,ent)
  local r=made[instance]
  if not r then r={list={},set={},order={},live={},log={}} made[instance]=r end
  if ent then r.ent=ent end
  return r
 end
 -- A player's own choice of the parts that tear, per character (its asset id), kept in the data folder.
 local chosen={}
 local function partsFile(asset) return 'mmd_hotloader/damage_parts/'..asset..'.json' end
 local function validAsset(asset) return isstring(asset) and #asset==64 and not asset:find('[^a-f0-9]') end
 function D.ChosenParts(asset)
  if not validAsset(asset) then return nil end
  if chosen[asset]==nil then
   local list=util.JSONToTable(file.Read(partsFile(asset),'DATA') or '')
   chosen[asset]=istable(list) and list or false
  end
  return chosen[asset] or nil
 end
 function D.SaveParts(asset,list)
  if not validAsset(asset) then return false end
  if list==nil then file.Delete(partsFile(asset)) chosen[asset]=false return true end
  file.CreateDir('mmd_hotloader/damage_parts')
  file.Write(partsFile(asset),util.TableToJSON(list))
  chosen[asset]=list
  return true
 end
 -- How fine holes are when the player leaves it to us (0): what goes with their graphics preset. Remix tells Lua nothing of the
 -- one it uses, so: the one chosen on the tab's page Remix settings on this map, or replayed from there; else the one Remix's own
 -- files hold (its menu saves to user.conf, which wins over rtx.conf; read, never written). Low is 3 and Ultra 0. One that says
 -- nothing of how much there is to spend (Custom, Automatic, none): the loader's performance tier.
 -- Looked at when a hole is made, twenty seconds apart at most, and read again only when a file has changed. A part keeps the
 -- size it began with, so nothing is painted anew.
 local PRESETS={[0]=2048,[1]=1024,[2]=1024,[3]=512}
 local TAB='nativeloader_remix_graphics_preset'
 local fit={next=0}
 local function changed(name) return file.Time(name,'BASE_PATH') or 0 end
 local function saved(name)
  local size=file.Size(name,'BASE_PATH') or 0
  if size<=0 or size>1048576 then return nil end
  local value
  for found in ('\n'..(file.Read(name,'BASE_PATH') or '')):gmatch('\n[ \t]*rtx%.graphicsPreset[ \t]*=[ \t]*(%d+)') do value=tonumber(found) end
  return value
 end
 cvars.AddChangeCallback(TAB,function(_,_,value) fit={next=0,picked=tonumber(value),since=changed('user.conf')} end,'MMDHL.DamageResolution')
 function D.Fitting()
  -- A previous RTX session can leave its settings and status report on disk.
  -- A vanilla start has its own default. Preserve explicit choices across starts.
  if D.UsingMesh() then return 1024 end
  if fit.size and RealTime()<fit.next then return fit.size end
  fit.next=RealTime()+20
  local user,rtx=changed('user.conf'),changed('rtx.conf')
  if fit.size and user==fit.user and rtx==fit.rtx then return fit.size end
  if fit.picked and user~=fit.since then fit.picked=nil end
  local again,tab=GetConVar('nativeloader_remix_reapply'),GetConVar(TAB)
  local preset=fit.picked or again and tab and again:GetBool() and tonumber(tab:GetString()) or saved('user.conf') or saved('rtx.conf')
  local size=PRESETS[preset]
  if not size then
   if fit.low==nil then
    local status=util.JSONToTable(file.Read('native-loader/status.json','DATA') or '')
    local tier=istable(status) and istable(status.activation) and status.activation.performance_tier
    fit.low=istable(tier) and tier.tier=='low'
   end
   size=fit.low and 512 or 1024
  end
  fit.size,fit.user,fit.rtx=size,user,rtx
  return size
 end
 function D.Resolution()
  local wanted=int('mmdhl_damage_resolution',0)
  if wanted<=0 then wanted=D.Fitting() end
  return wanted>=2048 and 2048 or wanted>=1024 and 1024 or 512
 end
 -- The natives' options for a hit, from this player's settings. A stronger hit makes a wider hole, up to MOST_DAMAGE: the
 -- time a hole takes grows with its area, and a copy from anywhere may hold hits of a thousand.
 D.MOST_DAMAGE=180
 function D.Options(ent,hit)
  local size=int('mmdhl_damage_size',100)/100
  local radius=math.Clamp(.5*math.sqrt(math.Clamp(hit.damage,1,D.MOST_DAMAGE)/5)*size,.2,6)
  -- The shot is traced as far behind the hit as its cut may go.
  local back,depth=D.BACK[hit.kind] or 12,int('mmdhl_damage_depth',12)
  local o={radius=radius,fray=int('mmdhl_damage_fray',25)/100,fringe=radius*.6,depth=depth,firstPartOnly=not on('mmdhl_damage_through'),
   maskSize=D.Resolution(),seed=hit.seed,length=back+math.max(back+8,depth+12)}
  local mode=int('mmdhl_damage_parts',0)
  if mode==1 then o.tearable='every'
  elseif mode==2 then
   local parts=D.ChosenParts(mmdhl.GetAsset(ent))
   if parts then o.tearable='listed' o.parts=parts end
  end
  return o
 end
 -- A hit's shot in the world, from its bone on this screen's pose.
 function D.Ray(ent,hit)
  if ent.SetupBones then ent:SetupBones() end
  local bonePos,boneAng=ent:GetBonePosition(hit.bone)
  if not bonePos then return nil end
  local pos=LocalToWorld(hit.pos,angle_zero,bonePos,boneAng)
  local dir=LocalToWorld(hit.dir,angle_zero,vector_origin,boneAng)
  dir:Normalize()
  return pos-dir*(D.BACK[hit.kind] or 12),dir
 end
 -- Every entity that can draw an instance: carriers, corpses only this game has, copies of players.
 local function characters() return mmdhl.Entities and mmdhl.Entities() or {} end
 local function find(test)
  for _,ent in ipairs(characters()) do if IsValid(ent) and test(ent) then return ent end end
  return nil
 end
 -- The entity that draws an instance now, or nil: an NPC's or a player's passes to its corpse (TransferPresentation).
 local function holder(instance,hint)
  if IsValid(hint) and mmdhl.GetInstance(hint)==instance then return hint end
  return find(function(ent) return mmdhl.IsMMD(ent) and mmdhl.GetInstance(ent)==instance end)
 end
 -- The corpse that took an NPC's or a player's instance, or nil.
 function D.Corpse(ent)
  if not IsValid(ent) or not ent.MMDHLTransferredGeneration then return nil end
  return find(function(e)
   return e~=ent and mmdhl.GetInstance(e)~=0 and (e.MMDHLFormerActor==ent or (e.GetNW2Entity~=nil and e:GetNW2Entity('MMDHLFormerActor')==ent))
  end)
 end
 -- The hits an instance has had, by the server's serial: a log adds only the others.
 local function mark(instance,serial,ent)
  if not serial then return end
  local r=record(instance,ent)
  if r.set[serial] then return end
  r.set[serial]=true r.order[#r.order+1]=serial
  if #r.order>D.SEEN then r.set[table.remove(r.order,1)]=nil end
 end
 function D.Seen(instance,serial) local r=made[instance] return serial~=nil and r~=nil and r.set[serial]==true end
 -- Keeps the newest holes of a character: the natives put them, as they were painted, into new masks and swap those in
 -- at once.
 function D.Rebuild(instance,keep)
  local r=made[instance]
  if not r then return end
  while #r.list>keep do table.remove(r.list,1) end
  local raw,err=native.DamageRebuild(instance,util.TableToJSON(r.list))
  -- The old masks go once the draws that may name them have run.
  timer.Simple(.75,function() if native.DamageCollect then pcall(native.DamageCollect,instance) end end)
  return raw and util.JSONToTable(raw) or nil,err
 end
 -- A log's pose for the natives: which way was up, and each bone's place beside the root as a matrix's rows. Made once.
 local texts=setmetatable({},{__mode='k'})
 function D.PoseText(pose)
  if texts[pose] then return texts[pose] end
  local bones={}
  for i=4,#pose,7 do
   local m=Matrix()
   m:SetTranslation(Vector(pose[i+1]/32,pose[i+2]/32,pose[i+3]/32))
   m:SetAngles(Angle(pose[i+4]*360/65536,pose[i+5]*360/65536,pose[i+6]*360/65536))
   local rows,row=m:ToTable(),{pose[i]}
   for r=1,3 do for c=1,4 do row[#row+1]=rows[r][c] end end
   bones[#bones+1]=row
  end
  texts[pose]=util.TableToJSON({up={pose[1]/1000,pose[2]/1000,pose[3]/1000},bones=bones})
  return texts[pose]
 end
 -- Where the cloth under a hole hung, kept from the moment it was painted; the host's game tells its server.
 local function remember(serial,cloth)
  cloth=D.CleanCloth(cloth)
  if not cloth then return end
  if cloths[serial]==nil then clothOrder[#clothOrder+1]=serial end
  cloths[serial]=cloth
  if #clothOrder>D.CLOTHS then cloths[table.remove(clothOrder,1)]=nil end
  local ply=LocalPlayer()
  if IsValid(ply) and ply:IsListenServerHost() then
   net.Start(D.NET_CLOTH) net.WriteUInt(serial,32) D.WriteCloth(cloth) net.SendToServer()
  end
 end
 -- Paints a hit: one the server sends as it happens (live) on the pose drawn now, one of a log on the body as it stood then.
 function D.Apply(ent,hit,live)
  if not D.Showing() or not IsValid(ent) then return nil end
  local instance=mmdhl.GetInstance(ent)
  if not instance or instance==0 then
   -- An NPC or a player that gave its instance to its corpse: the hit (often the one that killed it) lands there.
   local corpse=D.Corpse(ent)
   if corpse then return D.Apply(corpse,hit,live) end
   -- One still loading: its log brings the hit once it has an instance.
   return nil
  end
  if D.Seen(instance,hit.serial) then return nil end
  local origin,dir=D.Ray(ent,hit)
  if not origin then return nil end
  local options,pose=D.Options(ent,hit),nil
  -- The natives take the shot from its bone as the pose they draw has it, which can be behind this moment's (a character
  -- out of view is posed ten times a second); the ray above is for a character that has shown no pose yet.
  options.at={hit.bone,hit.pos.x,hit.pos.y,hit.pos.z,hit.dir.x,hit.dir.y,hit.dir.z,D.BACK[hit.kind] or 12}
  if not live then
   -- This game's own word first: the hole is then the one it had. A word that names every bone under the hole finds it
   -- without the pose, which an older hit of a log comes without.
   options.cloth,pose=cloths[hit.serial] or hit.cloth,hit.pose and D.PoseText(hit.pose) or nil
  end
  local raw,err=native.DamageHit(instance,origin,dir,util.TableToJSON(options),pose)
  if not raw then return nil,err end
  local result=util.JSONToTable(raw)
  -- One the runtime had no room for is not had: the next log brings it again.
  if not (result and result.error) then mark(instance,hit.serial,ent) end
  -- Only what was seen as it happened says how the cloth hung then.
  if live then remember(hit.serial,result and result.cloth) end
  -- Only a hit that cut cloth or painted texels has a number. A hit on skin or excluded clothing is not
  -- kept, so it neither counts against the holes per character nor offers a clear.
  if result and result.shot then
   local r=record(instance,ent)
   r.list[#r.list+1]=result.shot
   local limit=int('mmdhl_damage_holes',64)
   if #r.list>limit then D.Rebuild(instance,math.max(1,math.floor(limit*.75))) end
  end
  hook.Run('MMDHL.DamageHit',ent,result)
  return result
 end
 -- Hits as they happen are painted at once, up to LIVE_BUDGET seconds of a frame: an explosion beside a crowd sends sixty in
 -- one tick. The others wait for the next frames, the characters in turn, each with no more than the holes it may have: past
 -- them the oldest would go anyway. A log's hits wait the same way, for REPLAY_BUDGET seconds a frame, after every hit that
 -- happens meanwhile: a player who joins a game full of holes sees them without a hitch.
 D.LIVE_BUDGET,D.REPLAY_BUDGET=.004,.002
 local frame,spent=-1,0 -- seconds of this frame's budget used
 local function budget() if frame~=FrameNumber() then frame,spent=FrameNumber(),0 end return spent end
 local turns={live={},log={}} -- the instances with hits to paint
 local function paint(kind)
  local instance=table.remove(turns[kind],1)
  local r=made[instance]
  if not r or not r[kind][1] then return end -- cleared, or gone, meanwhile
  local started=SysTime()
  local ent=holder(instance,r.ent)
  if ent then
   r.ent=ent
   D.Apply(ent,table.remove(r[kind],1),kind=='live')
   if r[kind][1] then table.insert(turns[kind],instance) end
  else
   -- Nobody draws it any more: what waits for it goes with it.
   made[instance]=nil
  end
  spent=spent+SysTime()-started
 end
 local function step()
  while turns.live[1] and budget()<D.LIVE_BUDGET do paint('live') end
  while turns.log[1] and budget()<D.REPLAY_BUDGET do paint('log') end
  if not turns.live[1] and not turns.log[1] then hook.Remove('Think','MMDHL.DamageReplay') end
 end
 local function wait(kind,instance,ent,hit)
  local hits=record(instance,ent)[kind]
  if not hits[1] then table.insert(turns[kind],instance) end
  hits[#hits+1]=hit
  if #hits>int('mmdhl_damage_holes',64) then table.remove(hits,1) end
  hook.Add('Think','MMDHL.DamageReplay',step)
 end
 net.Receive(D.NET,function()
  local ent=net.ReadEntity()
  local hit=D.ReadHit()
  if not D.active or not IsValid(ent) or not D.Showing() then return end
  -- One still loading gets the hit with its log.
  local target=mmdhl.GetInstance(ent)~=0 and ent or D.Corpse(ent)
  if not target then return end
  wait('live',mmdhl.GetInstance(target),target,hit)
  if #turns.live==1 and #made[turns.live[1]].live==1 and budget()<D.LIVE_BUDGET then paint('live') end
 end)
 -- A log's hits that an instance has not had, the newest up to the holes per character, oldest first.
 function D.Replay(ent,hits)
  if not IsValid(ent) or not D.Showing() then return 0 end
  local instance=mmdhl.GetInstance(ent)
  if not instance or instance==0 then return 0 end
  local queued=0
  for i=math.max(1,#hits-int('mmdhl_damage_holes',64)+1),#hits do
   if hits[i].serial>mended and not D.Seen(instance,hits[i].serial) then wait('log',instance,ent,hits[i]) queued=queued+1 end
  end
  return queued
 end
 net.Receive(D.NET_LOG,function()
  local ent=net.ReadEntity()
  local log=D.ReadLog()
  -- The server may send the next.
  net.Start(D.NET_LOG) net.WriteBool(true) net.SendToServer()
  if not D.active or not IsValid(ent) then return end
  local mine=had[ent]
  if log.all or not mine then mine={asset=mmdhl.GetAsset(ent),id=log.id,hits={}} had[ent]=mine end
  mine.upto=log.upto
  for _,h in ipairs(log.hits) do mine.hits[#mine.hits+1]=h end
  while #mine.hits>D.LOG_SIZE do table.remove(mine.hits,1) end
  D.Replay(ent,log.hits)
 end)
 -- One character's holes gone, or every character's with nil. (On this screen: a log can bring them back.)
 function D.Clear(ent)
  local cleared,done=0,{}
  local function clear(instance)
   if done[instance] or not (native and native.DamageClear) then return end
   done[instance]=true
   local ok,torn=pcall(native.DamageClear,instance)
   if ok and torn then cleared=cleared+1 end
   local r=made[instance]
   if r then r.list,r.live,r.log={},{},{} end
  end
  -- (By whose the instance is now, not by whose it was at the last look: a corpse has taken the player's over, and their next
  -- life begins whole.)
  for instance in pairs(made) do
   if ent==nil or (IsValid(ent) and mmdhl.GetInstance(ent)==instance) then clear(instance) end
  end
  if ent==nil then
   -- Holes the test commands made have no record here.
   for _,e in ipairs(characters()) do if IsValid(e) and mmdhl.IsMMD(e) and mmdhl.GetInstance(e)~=0 then clear(mmdhl.GetInstance(e)) end end
  elseif IsValid(ent) and mmdhl.GetInstance(ent)~=0 then
   clear(mmdhl.GetInstance(ent))
  end
  return cleared
 end
 local function forget(entity) if entity then had[entity]=nil else for e in pairs(had) do had[e]=nil end end end
 net.Receive(D.NET_CLEAR,function()
  -- Every hit up to a serial, or one character's.
  if net.ReadBool() then mended=net.ReadUInt(32) forget() D.Clear() return end
  local ent=net.ReadEntity()
  if IsValid(ent) then forget(ent) D.Clear(ent) end
 end)
 -- Every character's holes gone for good: on this computer, and for everyone in a game this player hosts, copies and saves
 -- made from now on too. The server says up to which serial.
 function D.ClearAll()
  local cleared=D.Clear()
  if util.NetworkStringToID(D.NET_CLEAR)~=0 then net.Start(D.NET_CLEAR) net.SendToServer() end
  return cleared
 end
 function D.Holes(ent) local r=IsValid(ent) and made[mmdhl.GetInstance(ent)] return r and #r.list or 0 end
 function D.HasHoles(ent) return D.Holes(ent)>0 end
 -- mmdhl_damage_clear: the settings' "Clear all holes".
 concommand.Add('mmdhl_damage_clear',function() MsgN('mmdhl_damage_clear: '..D.ClearAll()..' characters cleared') end)
 -- Every half second, while the switch is on: what is known of characters that are gone, and for characters that appeared
 -- their log and the chunk index (built on a worker thread, so their first hit does not wait for it).
 local function watch()
  for instance,r in pairs(made) do
   local ent=holder(instance,r.ent)
   if ent then r.ent=ent else made[instance]=nil end
  end
  if not D.Showing() then return end
  local asked=0
  for _,ent in ipairs(characters()) do
   local instance=IsValid(ent) and mmdhl.IsMMD(ent) and mmdhl.GetInstance(ent)
   if instance and instance~=0 then
    local r=record(instance,ent)
    if native.DamagePrepare and not r.prepared then r.prepared=true pcall(native.DamagePrepare,instance) end
    -- A character this game has a new instance for (it joined, or let the character go out of sight): the log it has of it,
    -- and what the server has beside that.
    if synced[ent]~=instance and ent:EntIndex()>0 and asked<D.ASKS_PER_TICK then
     synced[ent]=instance asked=asked+1
     if had[ent] and had[ent].asset~=mmdhl.GetAsset(ent) then forget(ent) end
     local mine=had[ent]
     if mine then D.Replay(ent,mine.hits) end
     net.Start(D.NET_LOG) net.WriteBool(false) net.WriteEntity(ent) net.WriteUInt(mine and mine.id or 0,32) net.WriteUInt(mine and mine.upto or 0,32) net.SendToServer()
    end
   end
  end
 end
 -- It looks only while a character is here (carrier.lua, ADR 0529), and once more when the last one has gone.
 local function rest()
  local wanted=D.active==true and mmdhl.AnyCharacter()
  if wanted==(D.watching==true) then return end
  D.watching=wanted
  if wanted then timer.Create('MMDHL.Damage',.5,0,watch) return end
  timer.Remove('MMDHL.Damage')
  -- (Not when the switch went off: that has let go of everything, and a look would count as asked for what is asked for anew.)
  if D.active then watch() end
 end
 local function askAgain() for ent in pairs(synced) do synced[ent]=nil end end
 -- The switch: on, every character's log is asked for; off, every character is whole and nothing is left running.
 function D.SetActive(active)
  if active==(D.active==true) then return end
  D.active=active
  if active then
   beneath()
   hook.Add('MMDHLCharacterAppeared','MMDHL.Damage',rest) hook.Add('MMDHLCharacterGone','MMDHL.Damage',rest)
   -- A character that comes back into sight is asked for again.
   hook.Add('NotifyShouldTransmit','MMDHL.Damage',function(ent,transmitting) if transmitting then synced[ent]=nil end end)
  else
   hook.Remove('MMDHLCharacterAppeared','MMDHL.Damage') hook.Remove('MMDHLCharacterGone','MMDHL.Damage')
   hook.Remove('NotifyShouldTransmit','MMDHL.Damage') hook.Remove('Think','MMDHL.DamageReplay')
   D.Clear() forget() askAgain()
   for instance in pairs(made) do made[instance]=nil end turns.live,turns.log={}, {}
  end
  rest()
 end
 -- Holes off on this computer: every character whole. On again: every character's log asked for and painted again.
 cvars.AddChangeCallback('mmdhl_damage_show',function(_,_,value)
  if tonumber(value)==1 then
   askAgain()
   for _,r in pairs(made) do r.set,r.order={},{} end
  else
   D.Clear()
  end
 end,'MMDHL.Damage')
 -- A replicated value runs no change callback on a client: the server says so, and the value is read once the client has it.
 net.Receive(D.NET_STATE,function() D.SetActive(net.ReadBool()) end)
 hook.Add('InitPostEntity','MMDHL.Damage',function() hook.Remove('InitPostEntity','MMDHL.Damage') D.SetActive(on('mmdhl_damage')) end)
 if IsValid(LocalPlayer()) then D.SetActive(on('mmdhl_damage')) end
end

-- The right-click menu: clear a character's holes (for everyone who sees it), and a player's own choice of its parts.
properties.Add('mmdhl_damage_clear',{
 MenuLabel='#mmdhl.damage.clear_menu',Order=606,MenuIcon='icon16/cut_red.png',
 Filter=function(_,ent,ply)
  if not (mmdhl.IsMMD and mmdhl.IsMMD(ent)) then return false end
  if CLIENT and not D.HasHoles(ent) then return false end
  return gamemode.Call('CanProperty',ply,'mmdhl_damage_clear',ent)~=false
 end,
 Action=function(self,ent)
  -- A corpse only this game has: no other shows its holes, and the server cannot be told of it.
  if ent:EntIndex()<0 then D.Clear(ent) return end
  self:MsgStart() net.WriteEntity(ent) self:MsgEnd()
 end,
 Receive=function(self,_,ply)
  local ent=net.ReadEntity()
  if not IsValid(ent) or not IsValid(ply) or not D.MayClear(ply,ent) or not self:Filter(ent,ply) then return end
  -- A player is no target to the game's own menu: the same reach.
  local near=properties.CanBeTargeted(ent,ply)
  if ent:IsPlayer() then near=ent:WorldSpaceCenter():Distance(ply:GetShootPos())<=ent:BoundingRadius()+1024 end
  if near then D.ClearFor(ent) end
 end
})
properties.Add('mmdhl_damage_parts',{
 MenuLabel='#mmdhl.damage.parts_menu',Order=607,MenuIcon='icon16/cut.png',
 Filter=function(_,ent) return CLIENT and mmdhl.IsMMD and mmdhl.IsMMD(ent) and on('mmdhl_damage') and D.Showing() and mmdhl.GetInstance(ent)~=0 or false end,
 Action=function(_,ent) if D.OpenParts then D.OpenParts(ent) end end
})

if CLIENT then
 -- Test commands (off): mmdhl_damage_test 1 lets them run. mmdhl_damage_shoot [radius] [depth] [fray] [tearable]
 -- shoots along your view at the nearest imported character before the world; mmdhl_damage_stats writes the counters.
 -- Each writes its whole result to data/mmdhl_damage_test/ (the console cuts long lines).
 local native=mmdhl.native
 local test=CreateClientConVar('mmdhl_damage_test','0',false,false,'Bullet holes test commands: mmdhl_damage_shoot and mmdhl_damage_stats')
 local folder='mmdhl_damage_test'
 local function allowed(command)
  if not test:GetBool() then MsgN(command..': set mmdhl_damage_test 1 first') return false end
  if not D.Available() then MsgN(command..': '..mmdhl.L('damage.needs_native')) return false end
  return true
 end
 local function record(name,text) file.CreateDir(folder) file.Write(folder..'/'..name..'.json',text or 'null') end
 local function characters()
  local list={}
  for _,ent in ipairs(ents.GetAll()) do
   if IsValid(ent) and mmdhl.IsMMD(ent) then
    local instance=mmdhl.GetInstance(ent)
    if instance and instance~=0 then list[#list+1]={ent=ent,instance=instance} end
   end
  end
  return list
 end
 concommand.Add('mmdhl_damage_shoot',function(ply,_,args)
  if not allowed('mmdhl_damage_shoot') or not IsValid(ply) then return end
  local origin,dir,length=ply:EyePos(),ply:GetAimVector(),8192
  local trace=util.TraceLine({start=origin,endpos=origin+dir*length,mask=MASK_SHOT,filter=function(ent) return ent~=ply and not mmdhl.IsMMD(ent) end})
  local limit=trace.Hit and trace.Fraction*length or length
  local best
  for _,c in ipairs(characters()) do
   local t=native.DamageProbe(c.instance,origin,dir,limit)
   if t and (not best or t<best.t) then best={ent=c.ent,instance=c.instance,t=t} end
  end
  if not best then MsgN('mmdhl_damage_shoot: no imported character on this line') record('shoot',util.TableToJSON({hit=false})) return end
  local options={radius=tonumber(args[1]) or 1,depth=tonumber(args[2]) or int('mmdhl_damage_depth',12),fray=tonumber(args[3]) or .25,tearable=args[4]=='every' and 'every' or 'clothing',length=limit+1}
  local result,err=native.DamageHit(best.instance,origin,dir,util.TableToJSON(options))
  if not result then MsgN('mmdhl_damage_shoot: '..tostring(err)) return end
  record('shoot',result)
  local r=util.JSONToTable(result) or {}
  local painted,faces=0,0
  for _,p in ipairs(r.painted or {}) do painted=painted+(p.texels or 0) faces=faces+(p.cutFaces or 0) end
  MsgN(string.format('mmdhl_damage_shoot: %s at %.1f units, part %s "%s", cut from part %s; %d parts, %d faces, %d texels; %.2f ms',
   tostring(best.ent),r.t or -1,tostring(r.part),tostring(r.partName or ''),tostring(r.tearPart or 'none'),#(r.painted or {}),faces,painted,r.ms or 0))
 end)
 concommand.Add('mmdhl_damage_stats',function()
  if not allowed('mmdhl_damage_stats') then return end
  local runtime=util.JSONToTable(native.DamageStats() or 'null')
  local render=util.JSONToTable(native.RenderStats() or '{}') or {}
  local parts={}
  for _,c in ipairs(characters()) do
   local info=util.JSONToTable(native.DamageInfo(c.instance) or '{}')
   if info and info.parts and #info.parts>0 then parts[#parts+1]={entity=tostring(c.ent),instance=c.instance,holes=D.Holes(c.ent),parts=info.parts,bytes=info.bytes,retired=info.retired} end
  end
  record('stats',util.TableToJSON({runtime=runtime,render=render.damage,characters=parts}))
  if D.UsingMesh() and render.damage then
   MsgN(string.format('mmdhl_damage_stats: %d mesh draws, %d replacement triangles, %d lining draws',render.damage.meshDraws or 0,render.damage.meshTriangles or 0,render.damage.liningDraws or 0))
  elseif runtime then
   MsgN(string.format('mmdhl_damage_stats: %d masks, %d draws masked, %d bound, %d sets without a draw, %d stale',runtime.masksAlive or 0,runtime.drawsMasked or 0,runtime.drawsBound or 0,runtime.setsWithoutDraw or 0,runtime.staleDraws or 0))
  end
 end)
end
