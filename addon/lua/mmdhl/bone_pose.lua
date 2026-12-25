-- A character's own bones for posing (ADR 0376, GitHub issue 29). Source's bone tools (Edit Bones, Ragdoll Mover)
-- pose an entity's model bones, and a character's carrier has the 58 ValveBiped ones; its hair, clothing and
-- accessory bones exist only in each client's natives, moved there by the MMD physics. Each of those bones takes a
-- pose here: a turn, move and scale against its parent, kept on the character (networked, saved, duplicated) and
-- applied by the natives on every client. A posed bone's children follow it: a posed bone that the physics moves is
-- held out of it with the physics bones above and below it (the natives' pins). Shared: the API below, also for other add-ons; server: the pose window's messages; client:
-- the poses applied to the natives, the window ("Pose bones" in the context menu) and the chosen bone's axes.
--
-- API (index: the PMX bone's number from 0, as the natives count):
--   mmdhl.GetPoseBones(ent)                   every PMX bone: index, name, english, parent, body, driven
--   mmdhl.GetManualBonePose(ent,index)        its pose {translation, rotation, scale[, angles]}, or nil at rest
--   mmdhl.SetManualBonePose(ent,index,pose)   (server) set it; a pose at rest (or nil) clears it
--   mmdhl.ResetManualBonePoses(ent[,list])    (server) clear the listed bones, or all
--   mmdhl.GetPoseBoneMatrix(ent,index)        (client) the bone's world matrix as drawn, before its scale
--   hook MMDHL.ManualBonePose(ent,index,pose) (server) after a change; pose nil when cleared
local native=mmdhl.native
local L=mmdhl.L
local B={} mmdhl.bonePose=B
B.Rest='{"translation":[0,0,0],"rotation":[0,0,0,1],"scale":[1,1,1]}'
local function finite(v) return isnumber(v) and v==v and v>-math.huge and v<math.huge end
-- A pose as the natives take it, checked: translation (PMX units, up to 1000 each way), rotation (x y z w,
-- normalised), scale (0 to 100 on each axis, 1 when not given), and the window's three turns (degrees) when it set
-- them. Nil when anything is out of range.
function B.Clean(pose)
 if not istable(pose) then return end
 local p,q,s=pose.translation or {0,0,0},pose.rotation or {0,0,0,1},pose.scale or {1,1,1}
 if not (istable(p) and istable(q) and istable(s) and #p==3 and #q==4 and #s==3) then return end
 for i=1,3 do if not finite(p[i]) or math.abs(p[i])>1000 or not finite(s[i]) or s[i]<0 or s[i]>100 then return end end
 local length=0 for i=1,4 do if not finite(q[i]) then return end length=length+q[i]*q[i] end
 if length<1e-8 then return end length=math.sqrt(length)
 local clean={translation={p[1],p[2],p[3]},rotation={q[1]/length,q[2]/length,q[3]/length,q[4]/length},scale={s[1],s[2],s[3]}}
 local a=pose.angles
 if istable(a) and #a==3 and finite(a[1]) and finite(a[2]) and finite(a[3]) and math.abs(a[1])<=360 and math.abs(a[2])<=360 and math.abs(a[3])<=360 then clean.angles={a[1],a[2],a[3]} end
 return clean
end
-- Whether a clean pose leaves the bone at rest.
function B.IsRest(pose)
 if not pose then return true end
 local p,q,s=pose.translation,pose.rotation,pose.scale
 return math.abs(p[1])<1e-6 and math.abs(p[2])<1e-6 and math.abs(p[3])<1e-6 and math.abs(q[4])>=1-1e-9
  and math.abs(s[1]-1)<1e-5 and math.abs(s[2]-1)<1e-5 and math.abs(s[3]-1)<1e-5
end
-- Turns about X, then Y, then Z (degrees) as a rotation, and back: R = Rx(x) Ry(y) Rz(z).
local function turn(x,y,z,degrees) local h=math.rad(degrees)*.5 local s=math.sin(h) return {x*s,y*s,z*s,math.cos(h)} end
local function multiply(a,b)
 return {a[4]*b[1]+a[1]*b[4]+a[2]*b[3]-a[3]*b[2],a[4]*b[2]-a[1]*b[3]+a[2]*b[4]+a[3]*b[1],a[4]*b[3]+a[1]*b[2]-a[2]*b[1]+a[3]*b[4],a[4]*b[4]-a[1]*b[1]-a[2]*b[2]-a[3]*b[3]}
end
function B.RotationFromTurns(x,y,z) return multiply(multiply(turn(1,0,0,x),turn(0,1,0,y)),turn(0,0,1,z)) end
function B.TurnsFromRotation(q)
 local x,y,z,w=q[1],q[2],q[3],q[4]
 local r00,r01,r02=1-2*(y*y+z*z),2*(x*y-w*z),2*(x*z+w*y)
 local r12,r22=2*(y*z-w*x),1-2*(x*x+y*y)
 return math.deg(math.atan2(-r12,r22)),math.deg(math.asin(math.max(-1,math.min(1,r02)))),math.deg(math.atan2(-r01,r00))
end
-- The number of PMX bones of an asset, kept per asset (AssetInfo encodes the whole model).
B.boneCounts=B.boneCounts or {}
local function boneCount(ent)
 local asset=mmdhl.GetAsset(ent) if not isstring(asset) or asset=='' then return 0 end
 if not B.boneCounts[asset] then local info=mmdhl.Decode(native.AssetInfo(asset)) if not info then return 0 end B.boneCounts[asset]=tonumber(info.bones) or 0 end
 return B.boneCounts[asset]
end
B.BoneCount=boneCount
function mmdhl.GetPoseBones(ent)
 if not (IsValid(ent) and mmdhl.IsMMD(ent)) then return {} end
 local asset,rig=mmdhl.GetAsset(ent),mmdhl.GetRig(ent)
 local key=tostring(asset)..'/'..tostring(rig and rig.key or '')
 if ent.MMDHLPoseBonesKey==key and ent.MMDHLPoseBones then return ent.MMDHLPoseBones end
 local info=mmdhl.GetMetadata(ent).model local list={}
 if not (istable(info) and istable(info.boneList)) then return list end
 -- Bones the carrier drives (its bones' PMX bones and their aliases): Source's tools pose those.
 local driven={}
 for _,b in ipairs(rig and rig.bones or {}) do
  if isnumber(b.mmd) and b.mmd>=0 then driven[b.mmd]=true end
  for _,alias in ipairs(istable(b.mmdAliases) and b.mmdAliases or {}) do driven[alias]=true end
 end
 for i,b in ipairs(info.boneList) do list[i]={index=i-1,name=tostring(b.name or ''),english=tostring(b.english or ''),parent=tonumber(b.parent) or -1,body=tonumber(b.body),driven=driven[i-1]==true} end
 ent.MMDHLPoseBonesKey=key ent.MMDHLPoseBones=list
 return list
end
function mmdhl.GetManualBonePose(ent,index)
 if not (IsValid(ent) and isnumber(index)) then return end
 if SERVER then local pose=ent.MMDHLManual and ent.MMDHLManual[index+1] return pose and table.Copy(pose) or nil end
 local raw=ent:GetNW2String('MMDHLManual'..index,'')
 if raw=='' then return end
 return B.Clean(util.JSONToTable(raw))
end

if SERVER then
 local function publish(ent,index,clean)
  ent.MMDHLManual=ent.MMDHLManual or {}
  ent.MMDHLManual[index+1]=clean
  ent:SetNW2String('MMDHLManual'..index,clean and util.TableToJSON(clean) or '')
 end
 function mmdhl.SetManualBonePose(ent,index,pose)
  if not mmdhl.IsMMD(ent) or not isnumber(index) or index<0 or index%1~=0 or index>=boneCount(ent) then return false end
  local clean=pose~=nil and B.Clean(pose) or nil
  if pose~=nil and not clean then return false end
  if B.IsRest(clean) then clean=nil end
  publish(ent,index,clean)
  ent:SetNW2Int('MMDHLManualRevision',ent:GetNW2Int('MMDHLManualRevision',0)+1)
  hook.Run('MMDHL.ManualBonePose',ent,index,clean and table.Copy(clean) or nil)
  return true
 end
 function mmdhl.ResetManualBonePoses(ent,list)
  if not mmdhl.IsMMD(ent) then return false end
  local cleared={}
  if istable(list) then for _,i in ipairs(list) do if isnumber(i) and ent.MMDHLManual and ent.MMDHLManual[i+1] then cleared[#cleared+1]=i end end
  else for k in pairs(ent.MMDHLManual or {}) do if isnumber(k) then cleared[#cleared+1]=k-1 end end end
  if #cleared==0 then return true end
  for _,i in ipairs(cleared) do publish(ent,i,nil) end
  ent:SetNW2Int('MMDHLManualRevision',ent:GetNW2Int('MMDHLManualRevision',0)+1)
  for _,i in ipairs(cleared) do hook.Run('MMDHL.ManualBonePose',ent,i,nil) end
  return true
 end
 -- The pose window's messages (mmdhl_action 'bone' and 'bone_reset' on a character with a carrier): Edit Bones'
 -- permission (bonemanipulate) and at most 30 a second for each player, so a slider's stream keeps the pace.
 B.Rate=30
 function B.ServerAction(p,ent,action,value)
  if not (IsValid(p) and IsValid(ent) and mmdhl.IsMMD(ent)) or not mmdhl.CanEdit(p,ent,'bonemanipulate') then return false end
  local now=RealTime()
  local budget=math.min(B.Rate,(p.MMDHLBoneBudget or B.Rate)+(now-(p.MMDHLBoneBudgetAt or now))*B.Rate) p.MMDHLBoneBudgetAt=now
  if budget<1 then p.MMDHLBoneBudget=budget return false end
  p.MMDHLBoneBudget=budget-1
  local data=util.JSONToTable(value or '') if not istable(data) then return false end
  if action=='bone' then return mmdhl.SetManualBonePose(ent,tonumber(data.index) or -1,data) end
  if action=='bone_reset' then
   local list
   if istable(data.indices) then list={} for _,i in ipairs(data.indices) do if isnumber(i) then list[#list+1]=i end if #list>=4096 then break end end end
   return mmdhl.ResetManualBonePoses(ent,list)
  end
  return false
 end
 return
end

-- Client: the poses the server keeps, applied to this computer's instance of the character. Only a bone whose pose
-- changed goes to the natives (each call poses the character again), and a pose cleared on the server puts the bone
-- back at rest. `bones`: the asset's bone count.
function B.Apply(ent,source,instance,bones)
 local revision=source:GetNW2Int('MMDHLManualRevision',0)
 if ent.MMDHLManualApplied==revision then return end
 if ent.MMDHLManualApplied==nil then ent.MMDHLManualRaw={} end
 local seen=ent.MMDHLManualRaw or {} ent.MMDHLManualRaw=seen
 for i=0,(bones or 0)-1 do
  local raw=source:GetNW2String('MMDHLManual'..i,'')
  if raw~=(seen[i] or '') then
   native.SetBonePose(instance,i,raw~='' and raw or B.Rest)
   seen[i]=raw~='' and raw or nil
  end
 end
 ent.MMDHLManualApplied=revision
end
function mmdhl.GetPoseBoneMatrix(ent,index)
 if not (IsValid(ent) and isnumber(index)) or mmdhl.GetInstance(ent)<1 then return end
 local pose=mmdhl.Decode(native.GetBoneTransform(mmdhl.GetInstance(ent),index)) if not pose then return end
 local m=Matrix() m:SetTranslation(Vector(pose.position[1],pose.position[2],pose.position[3])) m:SetAngles(Angle(pose.angles[1],pose.angles[2],pose.angles[3]))
 return m
end
-- A bone's name in the list: its English name beside the original when the model has one.
function B.Label(bone)
 if bone.english~='' and bone.english~=bone.name then return bone.english..' ('..bone.name..')' end
 return bone.name~='' and bone.name or ('#'..bone.index)
end
-- The control bones of a bone list (MMD's 全ての親, センター, グルーブ...): nothing drives them, but bones the carrier
-- drives hang below them. Their pose cannot reach those children, so the window leaves them out (a set of indices).
function B.ControlBones(bones)
 local control={}
 for _,b in ipairs(bones) do
  if b.driven then
   local p,guard=bones[b.parent+1],0
   while p and guard<=#bones do if not p.driven then control[p.index]=true end p,guard=bones[p.parent+1],guard+1 end
  end
 end
 return control
end
if not vgui then return end

-- The window.
local function phrases() if language and language.Add then language.Add('mmdhl.bone_pose.menu',L'bone_pose.menu') end end
phrases() hook.Add('MMDHL.LanguageChanged','MMDHL.BonePosePhrases',phrases) hook.Add('InitPostEntity','MMDHL.BonePosePhrases',phrases)
function B.Poseable(ent)
 if not (IsValid(ent) and mmdhl.IsMMD(ent) and ent:GetClass()~='mmdhl_ragdoll' and mmdhl.GetRig(ent)) then return false end
 local bones=mmdhl.GetPoseBones(ent) local control=B.ControlBones(bones)
 for _,b in ipairs(bones) do if not b.driven and not control[b.index] then return true end end
 return false
end
properties.Add('mmdhl_bone_pose',{
 MenuLabel='#mmdhl.bone_pose.menu',Order=501,MenuIcon='icon16/vector_add.png',
 Filter=function(_,ent,ply) return B.Poseable(ent) and gamemode.Call('CanProperty',ply,'bonemanipulate',ent)~=false end,
 Action=function(_,ent) B.Open(ent) end
})
-- i18n-keys: bone_pose.move_x bone_pose.move_y bone_pose.move_z bone_pose.scale
-- i18n-keys: bone_pose.scale_x bone_pose.scale_y bone_pose.scale_z bone_pose.turn_x
-- i18n-keys: bone_pose.turn_y bone_pose.turn_z
local Fields={{'turn_x',-180,180,1},{'turn_y',-180,180,1},{'turn_z',-180,180,1},{'move_x',-5,5,2},{'move_y',-5,5,2},{'move_z',-5,5,2}}
-- A row's icon: posed (orange), moved by the physics (blue), other (white).
local function icon(bone,posed) return posed and 'icon16/bullet_orange.png' or bone.body==2 and 'icon16/bullet_blue.png' or 'icon16/bullet_white.png' end
-- The pose the sliders show, as the API takes it.
local function sliderPose(e)
 local v=function(key) return e.sliders[key]:GetValue() end
 local s=e.uniform:GetChecked() and {v'scale',v'scale',v'scale'} or {v'scale_x',v'scale_y',v'scale_z'}
 return {translation={v'move_x',v'move_y',v'move_z'},rotation=B.RotationFromTurns(v'turn_x',v'turn_y',v'turn_z'),scale=s,angles={v'turn_x',v'turn_y',v'turn_z'}}
end
-- The slider changes travel at most 20 times a second; the last one always goes.
local function queue(e)
 if e.loading or not e.selected then return end
 e.pending={index=e.selected.index,pose=sliderPose(e)}
 local node=e.nodes and e.nodes[e.selected.index] if IsValid(node) then node:SetIcon(icon(e.selected,not B.IsRest(B.Clean(e.pending.pose)))) end
 if timer.Exists('MMDHL.BonePoseSend') then return end
 local function send()
  if not e.pending or not IsValid(e.ent) then timer.Remove('MMDHL.BonePoseSend') return end
  local pose=e.pending.pose pose.index=e.pending.index e.pending=nil
  mmdhl.Action('bone','',e.ent,pose)
 end
 send() timer.Create('MMDHL.BonePoseSend',.05,0,function() if not e.pending then timer.Remove('MMDHL.BonePoseSend') return end send() end)
end
local function load(e,bone)
 e.selected=bone e.loading=true
 local pose=bone and mmdhl.GetManualBonePose(e.ent,bone.index)
 local a=pose and (pose.angles or {B.TurnsFromRotation(pose.rotation)}) or {0,0,0}
 local t=pose and pose.translation or {0,0,0} local s=pose and pose.scale or {1,1,1}
 local values={turn_x=a[1],turn_y=a[2],turn_z=a[3],move_x=t[1],move_y=t[2],move_z=t[3],scale=s[1],scale_x=s[1],scale_y=s[2],scale_z=s[3]}
 for key,slider in pairs(e.sliders) do slider:SetValue(values[key] or 0) slider:SetEnabled(bone~=nil) end
 local uniform=math.abs(s[1]-s[2])<1e-4 and math.abs(s[1]-s[3])<1e-4 e.uniform:SetChecked(uniform) e.layoutScale(uniform)
 e.name:SetText(bone and B.Label(bone) or L'bone_pose.none_selected')
 e.note:SetText(bone and bone.body==2 and L'bone_pose.physics_note' or '')
 for _,button in ipairs(e.boneButtons) do button:SetEnabled(bone~=nil) end
 e.loading=false
end
function B.Open(ent)
 if not B.Poseable(ent) then return end
 if IsValid(B.frame) then B.frame:Remove() end
 local UI=mmdhl.UI local s,f=UI.metrics()
 local e={ent=ent,sliders={},boneButtons={}} B.editor=e
 local entry=mmdhl.library and mmdhl.library.Row(mmdhl.GetAsset(ent))
 local name=entry and (mmdhl.names and mmdhl.names.EntryName('character',entry) or entry.name) or ''
 local frame=vgui.Create('DFrame') B.frame=frame e.frame=frame
 local w,h=s(440),math.min(s(820),ScrH()-s(80))
 frame:SetSize(w,h) frame:SetPos(ScrW()-w-s(24),(ScrH()-h)/2) frame:SetTitle(L('bone_pose.title',{name=name})) frame:SetSizable(false)
 frame:DockPadding(s(10),s(30),s(10),s(10)) frame:MakePopup() frame:SetKeyboardInputEnabled(true)
 frame.OnRemove=function() if B.editor==e then B.editor=nil end timer.Remove('MMDHL.BonePoseSend') end
 frame.Think=function(self) if not IsValid(ent) then self:Remove() end end
 local hint=frame:Add('DLabel') hint:Dock(TOP) hint:SetFont(f.Small) hint:SetWrap(true) hint:SetAutoStretchVertical(true) hint:SetText(L'bone_pose.hint') hint:DockMargin(0,0,0,s(6))
 local filter=frame:Add('DTextEntry') filter:Dock(TOP) filter:SetTall(s(24)) filter:SetFont(f.Body) filter:SetPlaceholderText(L'bone_pose.filter') filter:DockMargin(0,0,0,s(4))
 local bottom=frame:Add('DPanel') bottom:Dock(BOTTOM) bottom:SetPaintBackground(false) bottom:SetTall(s(400))
 local tree=frame:Add('DTree') tree:Dock(FILL)
 -- The tree: the bones this window poses under the bones Source drives that they hang from, shown for context.
 local bones=mmdhl.GetPoseBones(ent)
 local control,children,roots=B.ControlBones(bones),{},{}
 for _,b in ipairs(bones) do local p=bones[b.parent+1] if p and p~=b then children[p.index]=children[p.index] or {} table.insert(children[p.index],b) else roots[#roots+1]=b end end
 local function shown(b) return not b.driven and not control[b.index] end
 -- Parents before children, whatever their order in the model; a filter lists the matches flat.
 local function build(text)
  tree:Clear() text=string.lower(text or '')
  local nodes={} e.nodes=nodes
  local function matches(b) return text=='' or string.find(string.lower(B.Label(b)),text,1,true)~=nil end
  local function place(b)
   if text~='' then return tree end
   local p,guard=bones[b.parent+1],0
   while p and not p.driven and not shown(p) and guard<=#bones do p,guard=bones[p.parent+1],guard+1 end
   if not p then return tree end
   if p.driven then local key='d'..p.index nodes[key]=nodes[key] or tree:AddNode(B.Label(p),'icon16/lock.png') return nodes[key] end
   return nodes[p.index] or tree
  end
  local function visit(b,depth)
   if depth>#bones then return end
   if shown(b) and matches(b) then
    local node=place(b):AddNode(B.Label(b),icon(b,mmdhl.GetManualBonePose(ent,b.index)~=nil))
    node.MMDHLBone=b nodes[b.index]=node
    node.DoClick=function() load(e,b) end
   end
   for _,c in ipairs(children[b.index] or {}) do visit(c,depth+1) end
  end
  for _,r in ipairs(roots) do visit(r,0) end
 end
 build('') filter.OnChange=function(self) build(self:GetValue()) end
 local title=bottom:Add('DLabel') e.name=title title:Dock(TOP) title:SetFont(f.Strong) title:SetTall(s(22))
 local note=bottom:Add('DLabel') e.note=note note:Dock(TOP) note:SetFont(f.Small) note:SetWrap(true) note:SetTall(s(52)) note:SetContentAlignment(7)
 for _,field in ipairs(Fields) do
  local slider=bottom:Add('DNumSlider') slider:Dock(TOP) slider:SetTall(s(26)) slider:SetText(L('bone_pose.'..field[1])) slider:SetMinMax(field[2],field[3]) slider:SetDecimals(field[4]) slider:SetDefaultValue(0)
  slider.Label:SetFont(f.Body) slider.OnValueChanged=function() queue(e) end e.sliders[field[1]]=slider
 end
 local uniform=bottom:Add('DCheckBoxLabel') e.uniform=uniform uniform:Dock(TOP) uniform:SetText(L'bone_pose.scale_uniform') uniform:SetTextColor(UI.colors.ink) uniform.Label:SetFont(f.Body) uniform:DockMargin(0,s(4),0,s(2))
 for _,key in ipairs({'scale','scale_x','scale_y','scale_z'}) do
  local slider=bottom:Add('DNumSlider') slider:Dock(TOP) slider:SetTall(s(26)) slider:SetText(L('bone_pose.'..key)) slider:SetMinMax(0,4) slider:SetDecimals(2) slider:SetDefaultValue(1)
  slider.Label:SetFont(f.Body) slider.OnValueChanged=function() queue(e) end e.sliders[key]=slider
 end
 -- The lower part is as tall as what it shows: one scale slider or three.
 e.layoutScale=function(same)
  e.sliders.scale:SetVisible(same) for _,key in ipairs({'scale_x','scale_y','scale_z'}) do e.sliders[key]:SetVisible(not same) end
  bottom:SetTall(s(22+52+6*26+28+(same and 1 or 3)*26+34)) bottom:InvalidateLayout() frame:InvalidateLayout()
 end
 uniform.OnChange=function(_,same)
  if e.loading then return end
  if same then e.loading=true e.sliders.scale:SetValue(e.sliders.scale_x:GetValue()) e.loading=false
  else e.loading=true for _,key in ipairs({'scale_x','scale_y','scale_z'}) do e.sliders[key]:SetValue(e.sliders.scale:GetValue()) end e.loading=false end
  e.layoutScale(same) queue(e)
 end
 -- Reset: this bone, this bone and the bones below it, every bone.
 local function below(index) local out,seen={index},{[index]=true} local grew=true
  while grew do grew=false for _,b in ipairs(bones) do if not seen[b.index] and seen[b.parent] then seen[b.index]=true out[#out+1]=b.index grew=true end end end
  return out end
 -- The server's answer arrives with the next networked values: the rows and sliders are read again a moment later.
 local function reset(list)
  mmdhl.Action('bone_reset','',ent,list and {indices=list} or {all=true})
  timer.Simple(.3,function() if B.editor==e and IsValid(tree) then for index,node in pairs(e.nodes or {}) do if isnumber(index) and IsValid(node) then node:SetIcon(icon(node.MMDHLBone,mmdhl.GetManualBonePose(ent,index)~=nil)) end end load(e,e.selected) end end)
 end
 local row=bottom:Add('DPanel') row:Dock(TOP) row:SetTall(s(28)) row:SetPaintBackground(false) row:DockMargin(0,s(6),0,0)
 local one=UI.button(row,L'bone_pose.reset_bone',function() if e.selected then reset({e.selected.index}) end end,s(28),f.Body)
 local chain=UI.button(row,L'bone_pose.reset_below',function() if e.selected then reset(below(e.selected.index)) end end,s(28),f.Body)
 local all=UI.button(row,L'bone_pose.reset_all',function() reset(nil) end,s(28),f.Body,'danger')
 row.PerformLayout=function(_,rw) local gap=s(4) local third=(rw-2*gap)/3 one:SetPos(0,0) one:SetWide(third) chain:SetPos(third+gap,0) chain:SetWide(third) all:SetPos(2*(third+gap),0) all:SetWide(third) end
 e.boneButtons={one,chain}
 load(e,nil)
end
-- The chosen bone's axes over the picture (drawn after the HUD, as ADR 0375 draws the bone tools' overlays, so the
-- path tracer cannot hide them): X red, Y green, Z blue, its parent joined by a white line.
local view={}
hook.Add('RenderScene','MMDHL.BonePoseView',function(origin,angles,fov) view.origin,view.angles,view.fov=origin,angles,fov end)
hook.Add('PostDrawHUD','MMDHL.BonePoseAxes',function()
 local e=B.editor if not (e and e.selected and IsValid(e.ent) and view.origin) then return end
 local m=mmdhl.GetPoseBoneMatrix(e.ent,e.selected.index) if not m then return end
 local pos=m:GetTranslation() local size=math.max(2,(e.ent:GetModelRadius() or 40)*.06)
 cam.Start3D(view.origin,view.angles,view.fov)
  render.DrawLine(pos,pos+m:GetRight()*size,Color(230,60,60),false)
  render.DrawLine(pos,pos+m:GetUp()*size,Color(60,200,80),false)
  render.DrawLine(pos,pos+m:GetForward()*size,Color(70,120,240),false)
  local parent=e.selected.parent>=0 and mmdhl.GetPoseBoneMatrix(e.ent,e.selected.parent)
  if parent then render.DrawLine(parent:GetTranslation(),pos,color_white,false) end
 cam.End3D()
end)
