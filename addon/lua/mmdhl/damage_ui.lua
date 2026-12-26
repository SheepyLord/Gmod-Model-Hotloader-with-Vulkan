-- The bullet holes settings (damage.lua, GitHub issue 41): a sub-tab of the Model Hotloader library's Physics &
-- Performance tab and a section of the Utilities Characters page, the same rows on both through physics_settings.lua's
-- mmdhl.SettingsTab and mmdhl.SettingsForm; and the window of a character's own parts that tear (its right-click menu).
-- The server's settings (who takes holes, explosions) only the game's host changes; the look is each player's own.
local L=mmdhl.L
local D=mmdhl.damage
if not D then return end
local function host() return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost()) end
local defaults={}
for _,d in ipairs(D.SETTINGS) do defaults[d[1]]=d[2] end
for _,d in ipairs(D.CLIENT_SETTINGS) do defaults[d[1]]=d[2] end
local function enable(p,on)
 p:SetEnabled(on)
 for _,child in ipairs(p.GetChildren and p:GetChildren() or {}) do enable(child,on) end
end
-- A server setting's row: only the host changes it.
local function serverRow(p)
 local think=p.Think
 p.Think=function(self)
  if think then think(self) end
  local on=host()
  if self.MMDHLHost~=on then self.MMDHLHost=on enable(self,on) self:SetAlpha(on and 255 or 120) end
 end
 return p
end
local function slider(ui,cvar,label,min,max,hint)
 local p=ui.number(label,min,max,0,hint) p:SetConVar(cvar) p:SetDefaultValue(tonumber(defaults[cvar])) return p
end
-- A choice bound to a console variable: {label, value} pairs.
local function choice(ui,cvar,label,hint,choices)
 local box=ui.combo(label,hint)
 for _,c in ipairs(choices) do box:AddChoice(c[1],c[2]) end
 box.OnSelect=function(_,_,_,value) RunConsoleCommand(cvar,tostring(value)) end
 local think=box.Think
 box.Think=function(self)
  if think then think(self) end
  local c=GetConVar(cvar) local value=c and c:GetInt() or tonumber(defaults[cvar])
  if self.MMDHLShown~=value and not self:IsMenuOpen() then
   self.MMDHLShown=value
   for _,one in ipairs(choices) do if one[2]==value then self:SetValue(one[1]) end end
  end
 end
 return box
end
local function restore()
 for _,d in ipairs(D.CLIENT_SETTINGS) do RunConsoleCommand(d[1],d[2]) end
 if host() then for _,d in ipairs(D.SETTINGS) do if d[1]~='mmdhl_damage' then RunConsoleCommand(d[1],d[2]) end end end
end
local function rows(ui)
 if not ui.form then ui.text(L'damage.title',true) end
 ui.text(L'damage.intro')
 local status=ui.status()
 status.Think=function(p)
  if (p.nextUpdate or 0)>RealTime() then return end p.nextUpdate=RealTime()+.5
  local c=GetConVar('mmdhl_damage') local on=c and c:GetBool() or false
  local text=on and L'damage.status.on' or L'damage.status.off'
  if not D.Available() then text=L'damage.needs_native' end
  if not host() then text=text..'  ·  '..L'physics_editor.anatomy.host_only' end
  p:SetText(text)
  p:SetTextColor(on and D.Available() and Color(36,120,64) or ui.muted)
 end
 serverRow(ui.check('mmdhl_damage',L'damage.enable',L'damage.enable.tooltip'))
 ui.text(L'damage.targets',true)
 serverRow(ui.check('mmdhl_damage_ragdolls',L'damage.ragdolls',L'damage.targets.tooltip'))
 serverRow(ui.check('mmdhl_damage_npcs',L'damage.npcs',L'damage.targets.tooltip'))
 serverRow(ui.check('mmdhl_damage_players',L'damage.players',L'damage.targets.tooltip'))
 serverRow(ui.check('mmdhl_damage_corpses',L'damage.corpses',L'damage.corpses.tooltip'))
 serverRow(ui.check('mmdhl_damage_blasts',L'damage.blasts',L'damage.blasts.tooltip'))
 ui.text(L'damage.look',true)
 ui.check('mmdhl_damage_show',L'damage.show',L'damage.show.tooltip')
 slider(ui,'mmdhl_damage_size',L'damage.size',25,300,L'damage.size.tooltip')
 slider(ui,'mmdhl_damage_fray',L'damage.fray',0,90,L'damage.fray.tooltip')
 ui.check('mmdhl_damage_through',L'damage.through',L'damage.through.tooltip')
 -- How deep, while inner layers tear at all.
 local depth=slider(ui,'mmdhl_damage_depth',L'damage.depth',1,40,L'damage.depth.tooltip')
 local think=depth.Think
 depth.Think=function(self)
  if think then think(self) end
  local c=GetConVar('mmdhl_damage_through') local on=c==nil or c:GetBool()
  if self.MMDHLInner~=on then self.MMDHLInner=on enable(self,on) self:SetAlpha(on and 255 or 120) end
 end
 choice(ui,'mmdhl_damage_beneath',L'damage.beneath',L'damage.beneath.tooltip',
  {{L'damage.beneath.skin',0},{L'damage.beneath.dark',1},{L'damage.beneath.none',2}})
 ui.text(L'damage.beneath.help')
 choice(ui,'mmdhl_damage_parts',L'damage.parts',L'damage.parts.tooltip',
  {{L'damage.parts.clothing',0},{L'damage.parts.every',1},{L'damage.parts.own',2}})
 ui.text(L'damage.parts.help')
 slider(ui,'mmdhl_damage_holes',L'damage.holes',8,512,L'damage.holes.tooltip')
 if D.UsingMesh() then
  choice(ui,'mmdhl_damage_resolution',L'damage.edge_detail',L'damage.edge_detail.tooltip',
   {{L'damage.resolution.auto',0},{L'damage.edge_detail.low',512},{L'damage.edge_detail.medium',1024},{L'damage.edge_detail.high',2048}})
 else
  choice(ui,'mmdhl_damage_resolution',L'damage.resolution',L'damage.resolution.tooltip',
   {{L'damage.resolution.auto',0},{L'damage.resolution.512',512},{L'damage.resolution.1024',1024},{L'damage.resolution.2048',2048}})
 end
 ui.action(L'damage.clear_all',function() D.ClearAll() end)
 ui.text(L'damage.clear_all.help')
 ui.action(L'damage.restore',restore)
 ui.text(L'damage.restore.help')
end
function mmdhl.BuildDamageSettings(parent,s,fonts,styleChoices)
 local ui=mmdhl.SettingsTab(parent,s,fonts,styleChoices)
 rows(ui)
 return ui.root
end
function mmdhl.BuildDamageSettingsForm(form) rows(mmdhl.SettingsForm(form)) end

-- A character's own parts that tear: every part with its name, ticked as the player chose or as the default rule says.
function D.OpenParts(ent)
 local instance=IsValid(ent) and mmdhl.GetInstance(ent) or 0
 local asset=IsValid(ent) and mmdhl.GetAsset(ent) or nil
 if instance==0 or not asset then return end
 local raw=mmdhl.native.DamageParts and mmdhl.native.DamageParts(instance)
 local parts=raw and util.JSONToTable(raw,true)
 if not istable(parts) then return end
 local mine=D.ChosenParts(asset)
 local picked={}
 if mine then for _,p in ipairs(mine) do picked[p]=true end end
 local frame=vgui.Create('DFrame')
 frame:SetSize(math.min(ScrW()-40,460),math.min(ScrH()-80,620))
 frame:Center() frame:MakePopup()
 local entry=mmdhl.library and mmdhl.library.Row(asset)
 local name=entry and (mmdhl.names and mmdhl.names.EntryName('character',entry) or entry.name) or ''
 frame:SetTitle(L('damage.parts_window.title',{name=name}))
 local help=frame:Add('DLabel') help:Dock(TOP) help:SetWrap(true) help:SetAutoStretchVertical(true) help:SetText(L'damage.parts_window.help') help:DockMargin(4,4,4,8)
 local buttons=frame:Add('DPanel') buttons:Dock(BOTTOM) buttons:SetTall(30) buttons:SetPaintBackground(false) buttons:DockMargin(0,8,0,0)
 local list=frame:Add('DScrollPanel') list:Dock(FILL)
 local boxes={}
 for _,p in ipairs(parts) do
  local box=list:Add('DCheckBoxLabel') box:Dock(TOP) box:DockMargin(4,2,4,2)
  local label=p.name~='' and p.name or ('#'..(p.part+1))
  if p.tearable then label=label..'  ·  '..L'damage.parts_window.default_on' end
  box:SetText(label) box:SetDark(true)
  box:SetValue(mine and picked[p.part]==true or (not mine and p.tearable))
  boxes[#boxes+1]={box=box,part=p.part}
 end
 local save=buttons:Add('DButton') save:Dock(RIGHT) save:SetWide(120) save:SetText(L'damage.parts_window.save')
 save.DoClick=function()
  local list={}
  for _,b in ipairs(boxes) do if b.box:GetChecked() then list[#list+1]=b.part end end
  D.SaveParts(asset,list)
  frame:Close()
 end
 local default=buttons:Add('DButton') default:Dock(LEFT) default:SetWide(160) default:SetText(L'damage.parts_window.default')
 default.DoClick=function() D.SaveParts(asset,nil) frame:Close() end
end
