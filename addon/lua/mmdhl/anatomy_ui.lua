-- The Dynamic Ragdoll Collision Joint settings (ADR 0296, ADR 0297): a sub-tab of the Model Hotloader library's
-- Physics & Performance tab and a section of the Utilities Characters page, the same rows on both through
-- physics_settings.lua's mmdhl.SettingsTab and mmdhl.SettingsForm. The body settings are the server's (anatomy.lua A.SETTINGS, replicated): only the game's host
-- changes them, everyone else sees them greyed. The finger settings (A.CLIENT_SETTINGS) are each player's own. The
-- experimental finger settings (ADR 0436: fingers resting on surfaces, the physical fingers) are on a hidden tab of
-- their own: mmdhl.BuildExperimentalFingerSettings and mmdhl.BuildExperimentalFingerSettingsForm.
local L=mmdhl.L
local A=mmdhl.anatomy
if not A then return end
local function host() return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost()) end
local defaults={}
for _,d in ipairs(A.SETTINGS) do defaults[d[1]]=d[2] end
for _,d in ipairs(A.CLIENT_SETTINGS) do defaults[d[1]]=d[2] end
-- A slider's knob and text box take input whatever the slider's own state: (dis)able them all.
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
-- Restore Defaults of one tab: this player's settings shown there and, for the host, the server's (the main tab's or
-- the experimental tab's, A.EXPERIMENTAL); the on/off switch stays as it is.
local function restore(experimental)
 local function wanted(name) return (A.EXPERIMENTAL and A.EXPERIMENTAL[name] or false)==experimental end
 for _,d in ipairs(A.CLIENT_SETTINGS) do if wanted(d[1]) then RunConsoleCommand(d[1],d[2]) end end
 if host() then for _,d in ipairs(A.SETTINGS) do if wanted(d[1]) then RunConsoleCommand(d[1],d[2]) end end end
end
local function rows(ui)
 if not ui.form then ui.text(L'anatomy.title',true) end
 ui.text(L'anatomy.intro')
 local status=ui.status()
 status.Think=function(p)
  if (p.nextUpdate or 0)>RealTime() then return end p.nextUpdate=RealTime()+.5
  local c=GetConVar('mmdhl_realistic_ragdoll') local on=c and c:GetBool() or false
  p:SetText((on and L'anatomy.status.on' or L'anatomy.status.off')..(host() and '' or '  ·  '..L'physics_editor.anatomy.host_only'))
  p:SetTextColor(on and Color(36,120,64) or ui.muted)
 end
 serverRow(ui.check('mmdhl_realistic_ragdoll',L'anatomy.enable',L'anatomy.enable.tooltip'))
 ui.text(L'anatomy.body',true)
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_limpness',L'anatomy.limpness',0,100,L'anatomy.limpness.tooltip'))
 ui.text(L'anatomy.limpness.help')
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_stiffness',L'anatomy.stiffness',0,200,L'anatomy.stiffness.tooltip'))
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_damping',L'anatomy.damping',0,300,L'anatomy.damping.tooltip'))
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_coupling',L'anatomy.coupling',0,100,L'anatomy.coupling.tooltip'))
 serverRow(ui.check('mmdhl_realistic_ragdoll_weights',L'anatomy.weights',L'anatomy.weights.tooltip'))
 serverRow(ui.check('mmdhl_realistic_ragdoll_limits',L'anatomy.limits',L'anatomy.limits.tooltip'))
 serverRow(ui.check('mmdhl_realistic_ragdoll_sleep',L'anatomy.sleep',L'anatomy.sleep.tooltip'))
 ui.advanced(L'anatomy.parts')
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_legs',L'anatomy.legs',0,200,L'anatomy.parts.tooltip'))
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_arms',L'anatomy.arms',0,200,L'anatomy.parts.tooltip'))
 serverRow(slider(ui,'mmdhl_realistic_ragdoll_trunk',L'anatomy.trunk',0,200,L'anatomy.parts.tooltip'))
 ui.main()
 ui.text(L'anatomy.fingers',true)
 ui.check('mmdhl_realistic_ragdoll_fingers',L'anatomy.fingers.show',L'anatomy.fingers.tooltip')
 slider(ui,'mmdhl_realistic_ragdoll_finger_curl',L'anatomy.finger_curl',0,150,L'anatomy.finger_curl.tooltip')
 ui.action(L'anatomy.restore',function() restore(false) end)
 ui.text(L'anatomy.restore.help')
end
-- The experimental finger settings (ADR 0436, the user's request of 2026-12-20: still buggy, off by default): fingers
-- resting on surfaces and the physical fingers. A tab of their own, hidden unless anatomy.lua's A.ExperimentalShown.
local function experimentalRows(ui)
 if not ui.form then ui.text(L'anatomy.experimental.title',true) end
 ui.text(L'anatomy.experimental.intro')
 ui.check('mmdhl_realistic_ragdoll_finger_contact',L'anatomy.finger_contact',L'anatomy.finger_contact.tooltip')
 -- Physical fingers (hands.lua): the host's switch, then each player's own quality, range, count and shape view.
 ui.text(L'anatomy.physical.title',true)
 serverRow(ui.check('mmdhl_realistic_ragdoll_physical_fingers',L'anatomy.physical',L'anatomy.physical.tooltip'))
 ui.text(L'anatomy.physical.help')
 local quality=ui.combo(L'anatomy.physical_quality',L'anatomy.physical_quality.tooltip')
 local qualities={{L'anatomy.physical_quality.physical',2},{L'anatomy.physical_quality.relaxed',1}}
 for _,c in ipairs(qualities) do quality:AddChoice(c[1],c[2]) end
 quality.OnSelect=function(_,_,_,value) RunConsoleCommand('mmdhl_physical_fingers_quality',tostring(value)) end
 local think=quality.Think
 quality.Think=function(self)
  if think then think(self) end
  local c=GetConVar('mmdhl_physical_fingers_quality') local value=c and c:GetInt() or 2
  if self.MMDHLShown~=value and not self:IsMenuOpen() then
   self.MMDHLShown=value
   for _,one in ipairs(qualities) do if one[2]==value then self:SetValue(one[1]) end end
  end
 end
 slider(ui,'mmdhl_physical_fingers_range',L'anatomy.physical_range',50,4000,L'anatomy.physical_range.tooltip')
 slider(ui,'mmdhl_physical_fingers_count',L'anatomy.physical_count',1,16,L'anatomy.physical_count.tooltip')
 ui.check('mmdhl_physical_fingers_view',L'anatomy.physical_view',L'anatomy.physical_view.tooltip')
 ui.action(L'anatomy.restore',function() restore(true) end)
 ui.text(L'anatomy.experimental.restore.help')
end
-- The library's Physics & Performance sub-tab (ui.lua builds it when it is first shown).
function mmdhl.BuildAnatomySettings(parent,s,fonts,styleChoices)
 local ui=mmdhl.SettingsTab(parent,s,fonts,styleChoices)
 rows(ui)
 return ui.root
end
-- The section of the Utilities Characters page (ui.lua's PopulateToolMenu).
function mmdhl.BuildAnatomySettingsForm(form) rows(mmdhl.SettingsForm(form)) end
-- The hidden Experimental fingers sub-tab and its section on the Utilities page (ui.lua shows them while
-- mmdhl.ExperimentalFingersShown() says so).
function mmdhl.BuildExperimentalFingerSettings(parent,s,fonts,styleChoices)
 local ui=mmdhl.SettingsTab(parent,s,fonts,styleChoices)
 experimentalRows(ui)
 return ui.root
end
function mmdhl.BuildExperimentalFingerSettingsForm(form) experimentalRows(mmdhl.SettingsForm(form)) end
function mmdhl.ExperimentalFingersShown() return A.ExperimentalShown and A.ExperimentalShown() or false end
