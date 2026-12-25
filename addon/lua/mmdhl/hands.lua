-- Physical fingers for Model Hotloader ragdolls (P1 of docs/handover/physical-fingers-plan.md; the natives'
-- hands/system.hpp simulates them). Part of the Dynamic Ragdoll Collision Joint: its switch
-- mmdhl_realistic_ragdoll_physical_fingers (anatomy.lua's settings, the host's, off by default) and each player's own
-- quality, range and count.
--
-- Each client simulates the fingers of the nearest Model Hotloader ragdolls (4 within about 10 m by default) in the
-- natives: one-way chains under gravity and the hand's motion that rest on everything drawn near them (the map, the
-- entities this file reports, every Model Hotloader character including the ragdoll's own body) and push nothing.
-- Farther ragdolls keep anatomy.lua's relaxed fingers. A hand the Finger Poser or Edit Bones posed is held there; the
-- Dynamic Active Ragdoll's grip and fist states are held, its relaxed and limp states are the passive hand.
--
-- While the switch is off (or the joints are, or this player's quality is not physical) nothing here runs: no hook,
-- no timer, no native call; anatomy.lua's one-second sweep asks H.Refresh() whether that changed.
if SERVER then AddCSLuaFile() end
mmdhl.hands=mmdhl.hands or {}
local H=mmdhl.hands
H.SWITCH='mmdhl_realistic_ragdoll_physical_fingers'
H.QUALITY,H.RANGE,H.COUNT,H.VIEW='mmdhl_physical_fingers_quality','mmdhl_physical_fingers_range','mmdhl_physical_fingers_count','mmdhl_physical_fingers_view'
-- Spawns (server): a ragdoll spawned while the joints and the switch are on is built with palm-sized hands (the natives'
-- fitter ends each hand body at the knuckles: options.palmHands); its fingers are the split simulation's.
function H.SpawnOptions(options)
 if not (SERVER and istable(options)) then return options end
 local A=mmdhl.anatomy
 local switch=GetConVar(H.SWITCH)
 if not (A and A.active and switch and switch:GetBool()) then return options end
 local role=options.role
 if role~=nil and role~='ragdoll' then return options end
 options.palmHands=true
 return options
end
if SERVER then return end

local native=mmdhl.native
local function setting(name,default) local c=GetConVar(name) local v=c and tonumber(c:GetString()) return v or default end
H.running=false
local active={}              -- [ragdoll]=instance whose hands the natives simulate
local refused={}             -- [instance]=true: no hand could be built for it
local attempted={}           -- [mesh key]=true: asked of util.GetModelMeshes once
local view={}
H.REACH=16                   -- Source units around a hand where entities are reported
H.SCAN=.25                   -- seconds between choosing the ragdolls
H.MESH_GAP=.3                -- seconds between two models read for their meshes

function H.Holds(ent) return H.running and active[ent]~=nil end
function H.Active() return active end

-- The two modes for a ragdoll: 0 a pose another tool set is held (the default), 1 passive, 2 held. The Dynamic Active
-- Ragdoll names each hand's state in one number (active_model.lua, M.HandCode): relaxed (0) and limp (4) hands are
-- passive, a grip, a clench, a claw, spread and tense are held where active_hands.lua puts them.
local function modes(ent)
 local M=mmdhl.active
 if not (M and M.HandOf) then return 0,0 end
 local code=ent:GetNW2Int('MMDHLActiveHands',0)
 local function mode(side)
  local state=M.HandOf(code,side)
  if state==nil then return 0 end
  if state==M.HAND.relaxed or state==M.HAND.limp then return 1 end
  return 2
 end
 return mode(1),mode(-1)
end

local function release(ent,instance)
 if instance and instance>0 and isfunction(native.SetHands) then pcall(native.SetHands,instance,false) end
 active[ent]=nil
end
function H.ReleaseAll() for ent,instance in pairs(active) do release(ent,instance) end end

-- The ragdolls whose hands the natives simulate: the nearest within the player's range, at most the player's count.
local function choose()
 local range=math.Clamp(setting(H.RANGE,400),50,4000)
 local count=math.Clamp(math.floor(setting(H.COUNT,4)),1,16)
 local eye=EyePos()
 local list={}
 for _,ent in ipairs(mmdhl.Entities()) do
  if IsValid(ent) and ent:IsRagdoll() and not mmdhl.PresentationSuppressed(ent) then
   local d=eye:DistToSqr(ent:GetPos())
   if d<range*range then list[#list+1]={ent=ent,d=d} end
  end
 end
 table.sort(list,function(a,b) return a.d<b.d end)
 local keep={}
 for i=1,math.min(count,#list) do keep[list[i].ent]=true end
 for ent,instance in pairs(active) do if not (IsValid(ent) and keep[ent]) then release(ent,instance) end end
 for ent in pairs(keep) do
  local instance=tonumber(mmdhl.GetInstance(ent)) or 0
  if instance>0 and not refused[instance] then
   -- The character's drawn instance can change hands (instances.lua): the old one lets go.
   if active[ent] and active[ent]~=instance then release(ent,active[ent]) end
   if not active[ent] and mmdhl.anatomy and mmdhl.anatomy.LetFingers then mmdhl.anatomy.LetFingers(ent) end
   local left,right=modes(ent)
   local ok,usable=pcall(native.SetHands,instance,true,left,right,true,true)
   if ok and usable then active[ent]=instance
   else refused[instance]=true active[ent]=nil end
  end
 end
end

-- A model's bodygroups as util.GetModelMeshes takes them (as the Mesh Separator packs them).
local function bodyMask(ent)
 local mask,scale=0,1
 for i=0,(ent:GetNumBodyGroups() or 1)-1 do
  local count=math.max(ent:GetBodygroupCount(i) or 1,1)
  mask=mask+(ent:GetBodygroup(i) or 0)*scale scale=scale*count
 end
 return mask
end
-- What a hand may rest on besides the map and Model Hotloader characters: entities drawn near it (ADR 0245's rules
-- for what nobody sees, as the client can tell them).
local function drawn(e)
 if not IsValid(e) or e:IsWorld() or e:GetNoDraw() then return false end
 local model=e:GetModel()
 if not isstring(model) or model=='' or model:sub(1,1)=='*' or not model:lower():find('%.mdl$') then return false end
 local mode=e:GetRenderMode()
 if mode==RENDERMODE_NONE then return false end
 if mode~=RENDERMODE_NORMAL and e:GetColor().a==0 then return false end
 if (e:GetModelScale() or 1)<.01 then return false end
 if mmdhl.IsMMD and mmdhl.IsMMD(e) then return false end   -- the natives read characters themselves
 -- This player's own body and weapon in first person are not drawn.
 local me=LocalPlayer()
 if IsValid(me) and not me:ShouldDrawLocalPlayer() and (e==me or (e:IsWeapon() and e:GetOwner()==me)) then return false end
 return true
end
local function entityMatrix(e)
 local m=Matrix()
 m:SetTranslation(e:GetPos()) m:SetAngles(e:GetAngles())
 local s=e:GetModelScale() or 1
 if s~=1 then m:Scale(Vector(s,s,s)) end
 return m
end
local staticCache,staticAt={},0
-- Each frame: the entities near the hands, with the meshes the natives know.
local function report()
 local seen,list={},{}
 local now=RealTime()
 local refreshStatic=now>staticAt
 if refreshStatic then staticAt=now+.5 staticCache={} end
 for ent in pairs(active) do
  if IsValid(ent) then
   for _,side in ipairs({'L','R'}) do
    local bone=ent:LookupBone('ValveBiped.Bip01_'..side..'_Hand')
    local pos=bone and ent:GetBonePosition(bone)
    if pos then
     for _,e in ipairs(ents.FindInSphere(pos,H.REACH)) do
      if e~=ent and not seen[e] and drawn(e) then
       seen[e]=true
       local key=e:GetModel()..'|'..bodyMask(e)
       local entry={e:EntIndex()+1,key,entityMatrix(e)}
       if (e:GetBoneCount() or 0)>1 then
        if e.SetupBones then e:SetupBones() end
        local bones={}
        for b=0,e:GetBoneCount()-1 do bones[b+1]=e:GetBoneMatrix(b) or Matrix() end
        entry[4]=bones
       end
       list[#list+1]=entry
      end
     end
     if refreshStatic and isfunction(native.HandsStaticProps) then
      local ok,json=pcall(native.HandsStaticProps,pos.x,pos.y,pos.z,256)
      local props=ok and util.JSONToTable(json or '') or nil
      for _,p in ipairs(props or {}) do
       local k=p[1]..'@'..math.floor(p[2])..','..math.floor(p[3])..','..math.floor(p[4])
       if not staticCache[k] then
        local m=Matrix() m:SetTranslation(Vector(p[2],p[3],p[4])) m:SetAngles(Angle(p[5],p[6],p[7]))
        if (p[8] or 1)~=1 then m:Scale(Vector(p[8],p[8],p[8])) end
        staticCache[k]={1e9+(tonumber(util.CRC(k)) or 0)%1e8,p[1]..'|0',m}
       end
      end
     end
    end
   end
  end
 end
 for _,entry in pairs(staticCache) do list[#list+1]=entry end
 pcall(native.SetHandsProps,list)
end

-- RTX Remix sessions: a large util.GetModelMeshes result left to the garbage collector crashed the game once (the
-- Mesh Separator's settle, separator/client.lua): two incremental cycles before the next model is read.
local function settle()
 if not (mmdhl.UsesRemixPreview and mmdhl.UsesRemixPreview()) then return end
 local cycles,probe=0,setmetatable({{}},{__mode='v'})
 local deadline=SysTime()+.5
 while cycles<2 and SysTime()<deadline do
  collectgarbage('step',256)
  if not probe[1] then cycles=cycles+1 probe=setmetatable({{}},{__mode='v'}) end
 end
end
-- One model the natives asked for: its triangles in model space (Source's clockwise front faces turned
-- counter-clockwise), each triangle's dominant bone and each bone's bind matrix.
local function readMesh(key)
 local model,mask=key:match('^(.-)|(%d+)$')
 if not model then return end
 local meshes,binds=util.GetModelMeshes(model,0,tonumber(mask) or 0)
 if not istable(meshes) then return end
 local corners,bones={},{}
 for _,data in ipairs(meshes) do
  local tris=data.triangles
  if istable(tris) then
   for i=1,#tris-2,3 do
    local a,b,c=tris[i],tris[i+2],tris[i+1]
    for _,v in ipairs({a,b,c}) do local p=v.pos corners[#corners+1]=p.x corners[#corners+1]=p.y corners[#corners+1]=p.z end
    local best,bone=-1,0
    for _,w in ipairs(a.weights or {}) do if w.weight>best then best,bone=w.weight,w.bone end end
    bones[#bones+1]=bone
   end
  end
 end
 local bind={}
 if istable(binds) then
  local count=0 for b in pairs(binds) do if isnumber(b) and b+1>count then count=b+1 end end
  for b=0,count-1 do
   local m=binds[b] and binds[b].matrix
   local t=m and m:ToTable() or {{1,0,0,0},{0,1,0,0},{0,0,1,0}}
   for r=1,3 do for c=1,4 do bind[#bind+1]=t[r][c] end end
  end
 end
 local rigid=#bind<=12
 pcall(native.HandsSetMesh,key,corners,(not rigid) and bones or nil,(not rigid) and bind or nil)
end
local nextMesh=0
local function meshes()
 if RealTime()<nextMesh or not isfunction(native.HandsMissingMeshes) then return end
 local ok,json=pcall(native.HandsMissingMeshes)
 local list=ok and util.JSONToTable(json or '') or nil
 for _,key in ipairs(list or {}) do
  if not attempted[key] then
   attempted[key]=true
   nextMesh=RealTime()+H.MESH_GAP
   readMesh(key)
   settle()
   return
  end
 end
end

-- The map: its brushes, displacements and static props, read once a map through the BSP in GAME.
local mapLoaded
local function loadMap()
 local name=game.GetMap()
 if mapLoaded==name or not isfunction(native.HandsLoadMap) then return end
 mapLoaded=name
 local path='maps/'..name..'.bsp'
 local bsp=file.Open(path,'rb','GAME')
 if not bsp then return end
 local ok,err=pcall(native.HandsLoadMap,name,bsp:Size(),function(offset,length)
  bsp:Seek(offset)
  if bsp:Tell()==offset then return bsp:Read(length) end
 end)
 bsp:Close()
 if not ok then ErrorNoHalt('[Model Hotloader physical fingers] the map could not be read: '..tostring(err)..'\n') end
end

local nextScan,nextGravity=0,0
local function frame()
 local now=RealTime()
 if now>nextGravity then
  nextGravity=now+1
  local g=physenv.GetGravity()
  pcall(native.SetHandsEnvironment,g.x,g.y,g.z)
 end
 if now>nextScan then nextScan=now+H.SCAN choose() end
 report()
 meshes()
end

-- "Show hand shapes": each simulated hand's capsules, drawn after the HUD (as the bone tools' overlays are under RTX
-- Remix, ADR 0375).
local function drawView()
 if setting(H.VIEW,0)==0 then return end
 if not view.origin then return end
 cam.Start3D(view.origin,view.angles,view.fov)
 for ent,instance in pairs(active) do
  local ok,json=pcall(native.GetHandsInfo,instance)
  local info=ok and json and util.JSONToTable(json) or nil
  for _,side in ipairs({'left','right'}) do
   local h=info and info[side]
   for _,s in ipairs(h and h.segments or {}) do
    local a,b=Vector(s.a[1],s.a[2],s.a[3]),Vector(s.b[1],s.b[2],s.b[3])
    -- A segment touching something red; else by joint: knuckle amber, middle green, end blue.
    local color=(s.touching or 0)>0 and Color(255,60,60) or s.link==0 and Color(255,200,60) or s.link==1 and Color(80,220,120) or Color(90,160,255)
    render.DrawWireframeSphere(a,s.r0,8,6,color,false)
    render.DrawWireframeSphere(b,s.r1,8,6,color,false)
    render.DrawLine(a,b,color,false)
   end
  end
 end
 cam.End3D()
end

function H.Start()
 if H.running then return end
 H.running=true
 hook.Add('Think','MMDHL.PhysicalFingers',frame)
 hook.Add('RenderScene','MMDHL.PhysicalFingersView',function(origin,angles,fov) view.origin,view.angles,view.fov=origin,angles,fov end)
 hook.Add('PostDrawHUD','MMDHL.PhysicalFingersView',drawView)
 loadMap()
end
function H.Stop()
 if not H.running then return end
 H.running=false
 hook.Remove('Think','MMDHL.PhysicalFingers')
 hook.Remove('RenderScene','MMDHL.PhysicalFingersView')
 hook.Remove('PostDrawHUD','MMDHL.PhysicalFingersView')
 H.ReleaseAll()
 pcall(native.SetHandsProps,{})
end
-- Called by anatomy.lua's one-second sweep (and when the joints go on or off): runs while the joints, the switch and
-- this player's quality all say so.
function H.Refresh()
 local A=mmdhl.anatomy
 local switch=GetConVar(H.SWITCH)
 local on=A and A.active and switch and switch:GetBool() and setting(H.QUALITY,2)>=2 and isfunction(native.SetHands)
 if on then H.Start() else H.Stop() end
end
