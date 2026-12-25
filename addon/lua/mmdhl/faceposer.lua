-- Keep Sandbox in charge of selection, its ordinary flex controls and other add-ons' extensions.
-- Life runs only on the drawing client. Read it once on selection and use the same sample for the controls,
-- the clipboard and the server. Never expand a PMX group before copying it, or its children count twice.
local L=mmdhl.L
local READ,HELD='mmdhl_face_read','MMDHLFaceHeld'
local MAX_KEYS=64
local BASE='MMDHLFaceBase'
local function finite(v) return isnumber(v) and v==v and math.abs(v)<math.huge end
local function generation(ent) return ent:GetNW2Int('MMDHLGeneration',0) end
local function rigKey(ent) return ent:GetNW2String('MMDHLRig','') end
local function touched(ent)
 if mmdhl.life and mmdhl.life.Touched then mmdhl.life.Touched(ent) end
end
local function current(ent,record)
 return mmdhl.IsMMD(ent) and generation(ent)==record.generation and rigKey(ent)==record.rig
end
local function visible(ent)
 if not CLIENT or not mmdhl.native or not mmdhl.native.LifePose or ent:GetNW2Bool(HELD,false) then return end
 local instance=mmdhl.GetInstance(ent)
 if not instance or instance<=0 then return end
 local ok,face=pcall(mmdhl.native.LifePose,instance)
 if not ok or not istable(face) then return end
 -- The client sends Source weights multiplied by the flex scale to the renderer. Undo that multiplication here.
 local scale=ent:GetFlexScale()
 if not finite(scale) then return end
 -- At a small or zero scale even a fully open eye or a blink may not fit the slider.
 -- Give the captured channels unit scale in that case, preserving the scale of all other morphs.
 scale=math.max(1,scale)
 local values,count,morphs={},0,mmdhl.GetMorphs(ent)
 for i,v in pairs(face) do
  if not finite(i) or i<1 or i>65535 or not morphs[i] or not finite(v) then return end
  count=count+1
  if count>MAX_KEYS then return end
  if math.abs(v)>2*scale then return end
  values[i]=v/scale
 end
 if count>0 then return values,count end
end
local function named(ent,shown)
 local pose={}
 for i,m in ipairs(mmdhl.GetMorphs(ent)) do pose[m.name]=shown and shown[i] or mmdhl.GetMorphWeight(ent,m.mmd) end
 return pose
end
local function capture(ent) return named(ent,visible(ent)) end
local function sliders(ent,values)
 local panel,morphs=controlpanel.Get('faceposer'),mmdhl.GetMorphs(ent)
 local editing=IsValid(panel) and panel.MMDHLTarget==ent
 if editing then panel.MMDUpdating=true end
 for i,v in pairs(values) do
  local m=morphs[i]
  if m and m.native>=0 and m.native<96 then
   local lo,hi=ent:GetFlexBounds(m.native)
   RunConsoleCommand('faceposer_flex'..m.native,tostring(lo+(hi-lo)*v))
  elseif m and editing then
   local ctrl=panel.MMDOverflowControls and panel.MMDOverflowControls[m.mmd]
   if IsValid(ctrl) then ctrl:SetValue(v) end
  end
 end
 if editing then panel.MMDUpdating=false end
end
-- A damaged preset's non-numeric entries give a zero weight. Ignore names missing from the target rig.
local function apply(ent,pose)
 if not istable(pose) or not mmdhl.IsMMD(ent) then return false end
 local weights={}
 for i,m in ipairs(mmdhl.GetMorphs(ent)) do
  local v=pose[m.name]
  weights[i]=finite(v) and math.Clamp(v,-2,2) or 0
 end
 if mmdhl.SetMorphWeights(ent,weights)==false then return false end
 if CLIENT then sliders(ent,weights) end
 return true
end
mmdhl.CaptureMorphPose=capture
mmdhl.ApplyMorphPose=apply

-- A new body inherits the face that was underneath a snapshot. A client-only corpse may be created by any
-- viewer, including one who joined after the click. Keep that sparse baseline on the entity while it is held.
-- 64 indices, each with an optional round-trip decimal float, fit three 510-byte NW2 strings.
local function publish(ent,saved)
 local text=''
 if saved then
  local rows={tostring(saved.generation),string.format('%.9g',saved.scale),''}
  for i,v in pairs(saved.values) do rows[#rows+1]=v==0 and tostring(i) or i..'='..string.format('%.9g',v) end
  rows[3]=tostring(#rows-3)
  text=table.concat(rows,' ')
  if #text>1530 then return false end
 end
 for k=3,1,-1 do
  local key=BASE..k local piece=text:sub((k-1)*510+1,k*510)
  if piece~='' or ent:GetNW2String(key,'')~='' then ent:SetNW2String(key,piece) end
 end
 return true
end
function mmdhl.BeforeFace(ent)
 if SERVER then
  local saved=ent.MMDHLBeforeFace
  if saved and current(ent,saved) then return saved end
  return
 end
 if not ent:GetNW2Bool(HELD,false) then return end
 local text=ent:GetNW2String(BASE..1,'')..ent:GetNW2String(BASE..2,'')..ent:GetNW2String(BASE..3,'')
 if #text>1530 then return end
 local gen,scale,expected,rows=text:match('^(%d+) (%S+) (%d+) (.+)$')
 scale,expected=tonumber(scale),tonumber(expected)
 if tonumber(gen)~=generation(ent) or not finite(scale) or not expected or expected<1 or expected>MAX_KEYS then return end
 local values,count={},0
 for row in rows:gmatch('%S+') do
  local i,v=row:match('^(%d+)=(.+)$')
  if i then i,v=tonumber(i),tonumber(v) else i,v=tonumber(row),0 end
  count=count+1
  if count>MAX_KEYS or not i or i<1 or i>65535 or i%1~=0 or values[i] or not finite(v) or math.abs(v)>2 then return end
  values[i]=v
 end
 if count==expected then return {values=values,scale=scale} end
end

local function selecting(ply,ent)
 local tool=IsValid(ply) and ply.GetTool and ply:GetTool('faceposer')
 if tool and tool.FacePoserEntity and IsValid(tool:GetWeapon()) and tool:GetOwner()==ply and tool:FacePoserEntity()==ent then return tool end
end
-- A positive ticket is a single outstanding request. Zero is reserved for the panel's Resume button.
local function ask(ply,ent)
 if ent:GetNW2Int('MMDHLLifeWho',0)==0 or ent:GetNW2Bool(HELD,false) then return end
 local id=(ply.MMDHLFaceTicket or 0)%65535+1
 ply.MMDHLFaceTicket=id
 local request={ent=ent,id=id,rig=rigKey(ent),generation=generation(ent),scale=ent:GetFlexScale(),expires=CurTime()+1}
 ply.MMDHLReadFace=request
 net.Start(READ) net.WriteUInt(id,16) net.WriteEntity(ent) net.WriteUInt(request.generation,32) net.Send(ply)
end
local prediction,pending,stopWatching
if SERVER then
 util.AddNetworkString(READ)
 local function clear(ent)
  ent.MMDHLBeforeFace=nil
  ent:SetNW2Bool(HELD,false)
  publish(ent,nil)
 end
 -- Library reloads and model changes can reuse the same entity. Do not restore a previous rig into it.
 local function changed(ent)
  local saved=ent.MMDHLBeforeFace
  if saved and not current(ent,saved) then clear(ent) end
 end
 hook.Add('MMDHLCharacterChanged','MMDHL.FaceOverflow',changed)
 hook.Add('MMDHLCharacterAppeared','MMDHL.FaceOverflow',changed)
 local function resume(ply,ent,gen)
  local saved=IsValid(ent) and ent.MMDHLBeforeFace
  if not saved or saved.generation~=gen or not current(ent,saved) then return end
  local tool=selecting(ply,ent)
  if not tool or not mmdhl.CanEdit(ply,ent,'faceposer') then return end
  -- The tool replays its sliders every Think. Detach it before restoring the previous facial channels.
  tool:SetFacePoserEntity(NULL) ply.MMDHLReadFace=nil
  ent:SetFlexScale(saved.scale)
  for i,v in pairs(saved.values) do mmdhl.SetMorphWeight(ent,i-1,v) end
  clear(ent) touched(ent)
 end
 net.Receive(READ,function(bits,ply)
  if bits<16 or bits>23+MAX_KEYS*48 then return end
  local id=net.ReadUInt(16)
  if id==0 then
   if bits==48+MAX_EDICT_BITS then resume(ply,net.ReadEntity(),net.ReadUInt(32)) end
   return
  end
  local request=ply.MMDHLReadFace
  if not request or request.id~=id then return end
  ply.MMDHLReadFace=nil
  local ent=request.ent
  if bits<23 or CurTime()>request.expires or not current(ent,request) then return end
  if ent:GetNW2Bool(HELD,false) or ent:GetNW2Int('MMDHLLifeWho',0)==0 then return end
  local tool=selecting(ply,ent)
  if not tool or not mmdhl.CanEdit(ply,ent,'faceposer') then return end
  if not finite(request.scale) or ent:GetFlexScale()~=request.scale then return end
  local count=net.ReadUInt(7)
  if count<1 or count>MAX_KEYS or bits~=23+48*count then return end
  local morphs,old,values=mmdhl.GetMorphs(ent),{},{}
  for _=1,count do
   local i,v=net.ReadUInt(16),net.ReadFloat()
   if not morphs[i] or values[i] or not finite(v) or math.abs(v)>2 then return end
   old[i],values[i]=mmdhl.GetMorphWeight(ent,i-1),v
   if not finite(old[i]) or math.abs(old[i])>2 then return end
  end
  local saved={rig=request.rig,generation=request.generation,values=old,scale=request.scale}
  if not publish(ent,saved) then return end
  ent.MMDHLBeforeFace=saved
  if saved.scale<1 then ent:SetFlexScale(1) end
  ent:SetNW2Bool(HELD,true)
  for i,v in pairs(values) do mmdhl.SetMorphWeight(ent,i-1,v,morphs) end
  ply.MMDHLFaceCopy=named(ent,values) touched(ent)
  -- Let the client's new userinfo reach the server before stock Think reads the sliders again.
  tool.FaceTimer=CurTime()+1
  net.Start(READ) net.WriteUInt(id,16) net.Send(ply)
 end)
else
 -- Resolve the old scale once when a snapshot changes or enters view. No extra network reads on ordinary frames.
 local function remember(ent)
  if not IsValid(ent) then return end
  local saved=mmdhl.BeforeFace(ent)
  ent.MMDHLFaceScale=saved and saved.scale<1 and saved or nil
 end
 hook.Add('MMDHLCharacterAppeared','MMDHL.FaceOverflow',remember)
 hook.Add('MMDHLCharacterChanged','MMDHL.FaceOverflow',remember)
 local changedKeys={[HELD]=true,[BASE..1]=true,[BASE..2]=true,[BASE..3]=true}
 hook.Add('EntityNetworkedVarChanged','MMDHL.FaceOverflow',function(ent,key)
  if changedKeys[key] and IsValid(ent) and not ent.MMDHLFaceQueued then
   ent.MMDHLFaceQueued=true
   timer.Simple(0,function() if IsValid(ent) then ent.MMDHLFaceQueued=nil remember(ent) end end)
  end
 end)
 -- Sandbox can finish a batch of stored flex values after applying the live sliders.
 -- Repair only an observed live -> previous reversal during the initial command batch.
 -- The batch can span several frames. A drag, a typed edit or a new selection wins.
 local function watchSliders(sample)
  if stopWatching then stopWatching() end
  local ent=sample.ent
  local saved=mmdhl.BeforeFace(ent)
  if not saved or not cvars or not cvars.AddChangeCallback or not cvars.RemoveChangeCallback then return end
  local watched,rig={},mmdhl.GetMorphs(ent)
  local function changed(name,_,text)
   local row=watched[name] local v=tonumber(text)
   if not row or not v then return end
   if row.edited then return end
   if math.abs(row.target-v)<.000001 then
    row.applied,row.reset=true,false
   elseif row.applied then
    -- A slider or text edit can deliberately set the old value. Never replay over it.
    local manual=(input and input.IsMouseDown and input.IsMouseDown(MOUSE_LEFT)) or
        (vgui.GetKeyboardFocus and IsValid(vgui.GetKeyboardFocus()))
    row.reset=not manual and math.abs(row.original-v)<.000001
    row.edited=not row.reset
   end
  end
  for i,value in pairs(sample.face) do
   local m,old=rig[i],saved.values[i]
   if m and m.native>=0 and m.native<96 and old~=nil and math.abs(old-value)>.00001 then
    local lo,hi=ent:GetFlexBounds(m.native)
    local name='faceposer_flex'..m.native
    watched[name]={target=lo+(hi-lo)*value,original=lo+(hi-lo)*old}
    cvars.AddChangeCallback(name,changed,'MMDHL.LiveSlider')
   end
  end
  local function stop()
   for name in pairs(watched) do cvars.RemoveChangeCallback(name,'MMDHL.LiveSlider') end
   stopWatching=nil
  end
  stopWatching=stop
  timer.Simple(.25,function()
   if stopWatching~=stop then return end
   stop()
   if not current(ent,sample) or mmdhl.faceClipboard~=sample.pose or not ent:GetNW2Bool(HELD,false)
     or not selecting(LocalPlayer(),ent) or RealTime()>=sample.expires then return end
   for name,row in pairs(watched) do
    local v=row.reset and GetConVar(name)
    if v and math.abs(v:GetFloat()-row.original)<.000001 then RunConsoleCommand(name,tostring(row.target)) end
   end
  end)
 end
 -- Stock single player can queue console commands for all 96 sliders and send the new selection a
 -- frame later. Set ours last, only when the server accepted this exact sample and still selects it.
 local function confirmed(sample)
  if sample~=pending then return end
  if not current(sample.ent,sample) or RealTime()>=sample.expires then pending=nil return end
  local tool=selecting(LocalPlayer(),sample.ent)
  if not tool or not sample.ent:GetNW2Bool(HELD,false) then
   timer.Simple(.03,function() confirmed(sample) end)
   return
  end
  pending=nil
  local panel=controlpanel.Get('faceposer')
  -- Sandbox remembers only the entity. Its life setting or rig can change without a fresh selection.
  if IsValid(panel) and tool.RebuildControlPanel and (panel.MMDHLTarget~=sample.ent or panel.MMDHLGeneration~=sample.generation
    or not IsValid(panel.MMDHLResume)) then tool:RebuildControlPanel(sample.ent) end
  remember(sample.ent)
  if sample.scale<1 then RunConsoleCommand('faceposer_scale','1') end
  watchSliders(sample)
  sliders(sample.ent,sample.face)
  if IsValid(panel) and panel.MMDHLTarget==sample.ent and IsValid(panel.MMDHLResume) then panel.MMDHLResume:SetEnabled(true) end
  mmdhl.faceClipboard=sample.pose
 end
 net.Receive(READ,function(bits)
  if bits~=16 and bits~=48+MAX_EDICT_BITS then return end
  local id=net.ReadUInt(16)
  if bits==16 then
   local sample=pending
   if sample and sample.id==id then timer.Simple(0,function() confirmed(sample) end) end
   return
  end
  local ent,gen=net.ReadEntity(),net.ReadUInt(32)
  local cached=prediction prediction,pending=nil,nil
  if not mmdhl.IsMMD(ent) or generation(ent)~=gen then return end
  local face,count
  if cached and cached.ent==ent and current(ent,cached) and RealTime()-cached.at<.5 then face,count=cached.face,cached.count
  else face,count=visible(ent) end
  if not face then return end
  pending={id=id,ent=ent,rig=rigKey(ent),generation=gen,scale=ent:GetFlexScale(),face=face,pose=named(ent,face),expires=RealTime()+1}
  net.Start(READ) net.WriteUInt(id,16) net.WriteUInt(count,7)
  for i,v in pairs(face) do net.WriteUInt(i,16) net.WriteFloat(v) end
  net.SendToServer()
 end)
end

local function target(tr)
 local e=tr.Entity
 if IsValid(e) and e:GetClass()=='prop_effect' then return e.AttachedEntity end
 return e
end
local function wrap(tool)
 if not tool or tool.MMDHLOverflow then return end
 tool.MMDHLOverflow=true
 local right,left=tool.RightClick,tool.LeftClick
 if SERVER then
  tool.RightClick=function(self,tr,...)
   local ply,ent=self:GetOwner(),target(tr)
   ply.MMDHLReadFace,ply.MMDHLFaceCopy=nil,nil
   if mmdhl.IsMMD(ent) and not mmdhl.CanEdit(ply,ent,'faceposer') then return false end
   local result=right(self,tr,...)
   if result and mmdhl.IsMMD(ent) then ply.MMDHLFaceCopy=capture(ent) ask(ply,ent) end
   return result
  end
  tool.LeftClick=function(self,tr,...)
   local ply,ent=self:GetOwner(),target(tr)
   ply.MMDHLReadFace=nil
   if mmdhl.IsMMD(ent) and not mmdhl.CanEdit(ply,ent,'faceposer') then return false end
   local result=left(self,tr,...)
   local pose=ply.MMDHLFaceCopy
   if result and pose and mmdhl.IsMMD(ent) then
    for _,m in ipairs(mmdhl.GetMorphs(ent)) do
     if m.native<0 and pose[m.name]~=nil then mmdhl.SetMorphWeight(ent,m.mmd,pose[m.name]) end
    end
   end
   return result
  end
  return
 end
 tool.RightClick=function(self,tr,...)
  local ent=target(tr)
  if IsFirstTimePredicted() then
   if stopWatching then stopWatching() end
   prediction,pending=nil,nil
   if mmdhl.IsMMD(ent) then
    local face,count=visible(ent)
    if face then prediction={ent=ent,at=RealTime(),rig=rigKey(ent),generation=generation(ent),face=face,count=count} end
   end
  elseif prediction or pending or mmdhl.IsMMD(ent) and ent:GetNW2Bool(HELD,false) then
   -- A prediction replay calls Sandbox again, including every faceposer_flex command. Those commands
   -- can arrive after confirmation and undo the captured sliders when the server starts reading them.
   return true
  end
  return right(self,tr,...)
 end
 tool.LeftClick=function(self,tr,...)
  if IsFirstTimePredicted() then
   if stopWatching then stopWatching() end
   prediction,pending=nil,nil
  end
  return left(self,tr,...)
 end
 local build=tool.BuildCPanel
 tool.BuildCPanel=function(panel,ent,...)
  panel.MMDHLTarget=ent
  panel.MMDOverflowControls,panel.MMDOverflowCount,panel.MMDHLResume=nil,nil,nil
  if not mmdhl.IsMMD(ent) then return build(panel,ent,...) end
  local selection={rig=rigKey(ent),generation=generation(ent)}
  panel.MMDHLGeneration=selection.generation
  local function editing() return IsValid(panel) and panel.MMDHLTarget==ent and current(ent,selection) and selecting(LocalPlayer(),ent) end
  local function button(label,fn)
   local b=vgui.Create('DButton',panel)
   b:SetText(label)
   b.DoClick=function()
    if editing() then
     if stopWatching then stopWatching() end
     fn()
    end
   end
   panel:AddItem(b)
   return b
  end
  -- Keep the way back above the stock panel's presets and up to 96 sliders.
  local held=ent:GetNW2Bool(HELD,false)
  if held or ent:GetNW2Int('MMDHLLifeWho',0)~=0 and mmdhl.native and mmdhl.native.LifePose then
   panel.MMDHLResume=button(L'faceposer.resume',function()
    if not ent:GetNW2Bool(HELD,false) then return end
    net.Start(READ) net.WriteUInt(0,16) net.WriteEntity(ent) net.WriteUInt(selection.generation,32) net.SendToServer()
   end)
   panel.MMDHLResume:SetEnabled(held)
  end
  build(panel,ent,...)
  local rig=mmdhl.GetRig(ent) if not rig then return end
  -- Relabel native controls by their stable convar, not by guessed text.
  panel.MMDNativeControls={}
  local function relabel(root)
   for _,child in ipairs(root:GetChildren()) do
    if child.Label and child.Scratch then local convar=child.Scratch.m_strConVar local index=convar and tonumber(convar:match('^faceposer_flex(%d+)$'))
     if index then for _,m in ipairs(rig.morphs) do if m.native==index then child:SetText(m.displayName or m.name) if mmdhl.names then mmdhl.names.Bind(child,function(p) p:SetText((mmdhl.names.MorphLabel(m,rig.asset))) end) end child:SetTooltip(m.original) child.originalName=m.original.." "..m.name panel.MMDNativeControls[index]=child break end end end
    end
    relabel(child)
   end
  end
  relabel(panel)
  panel:Help(L'faceposer.help')
  button(L'faceposer.copy',function() mmdhl.faceClipboard=capture(ent) end)
  button(L'faceposer.paste',function() if mmdhl.faceClipboard then apply(ent,mmdhl.faceClipboard) end end)
  button(L'faceposer.reset',function() apply(ent,{}) end)
  local preset=vgui.Create('DTextEntry',panel) preset:SetPlaceholderText(L'faceposer.preset_name') panel:AddItem(preset)
  local function path() local name=preset:GetValue():gsub('[^%w_-]',''):sub(1,64) if name=='' then return end return 'mmd_hotloader/face_presets/'..name..'.json' end
  button(L'faceposer.save',function() local p=path() if p then file.CreateDir('mmd_hotloader/face_presets') file.Write(p,util.TableToJSON({version=1,morphs=capture(ent)},true)) end end)
  button(L'faceposer.load',function() local p=path() local saved=p and util.JSONToTable(file.Read(p,'DATA') or '')
   if istable(saved) and saved.version==1 and istable(saved.morphs) then apply(ent,saved.morphs) elseif saved~=nil then notification.AddLegacy(L'faceposer.preset_damaged',NOTIFY_ERROR,5) end end)
  local overflow=0 for _,m in ipairs(rig.morphs) do if m.native<0 then overflow=overflow+1 end end
  if overflow==0 then return end
  panel.MMDOverflowCount=overflow panel.MMDOverflowControls={}
  panel:Help(L('faceposer.overflow',{count=overflow}))
  local filter=panel:TextEntry(L'faceposer.search') filter:SetUpdateOnType(true)
  filter.OnValueChange=function(_,query) query=query:lower() for _,m in ipairs(rig.morphs) do local c=panel.MMDOverflowControls[m.mmd] if IsValid(c) then c:SetVisible(query=='' or ((mmdhl.names and mmdhl.names.MorphLabel(m,rig.asset) or m.displayName or m.name)..' '..m.original..' '..m.name):lower():find(query,1,true)~=nil) c:InvalidateParent() end end panel:InvalidateChildren() end
  for _,m in ipairs(rig.morphs) do if m.native<0 then
   local slider=vgui.Create('DNumSlider',panel) slider:SetText(m.displayName or m.name) if mmdhl.names then mmdhl.names.Bind(slider,function(p) p:SetText((mmdhl.names.MorphLabel(m,rig.asset))) end) end slider:SetTooltip(m.original) slider:SetMinMax(0,1) slider:SetDecimals(3) slider:SetValue(mmdhl.GetMorphWeight(ent,m.mmd) or 0)
   panel.MMDOverflowControls[m.mmd]=slider
   slider.OnValueChanged=function(_,value) if editing() and not panel.MMDUpdating then mmdhl.SetMorphWeight(ent,m.mmd,value) end end panel:AddItem(slider)
  end end
 end
end
-- Tools are copied into each SWEP. Register before that copy whenever possible, and cover a loaded gun too.
local function install()
 local stored=weapons.GetStored('gmod_tool')
 if stored and stored.Tool then wrap(stored.Tool.faceposer) end
 for _,ply in ipairs(player.GetAll()) do if ply.GetTool then wrap(ply:GetTool('faceposer')) end end
end
hook.Add('PreRegisterTOOL','MMDHL.FaceOverflow',function(tool,mode) if mode=='faceposer' then wrap(tool) end end)
hook.Add('InitPostEntity','MMDHL.FaceOverflow',install)
timer.Simple(0,install)
