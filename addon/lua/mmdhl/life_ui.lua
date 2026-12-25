-- Life and feelings: the settings (life.lua), a sub-tab of the Model Hotloader library's Physics & Performance tab and a section
-- of the Utilities Characters page, the same rows on both through physics_settings.lua's mmdhl.SettingsTab and
-- mmdhl.SettingsForm; and the right-click menu of a character. First what one wants to play with: the character in front of
-- you with her voice, her temper and buttons to try. Then how they feel and how loud they are. The rest is folded away.
-- What the server decides only its host changes; everyone else sees it greyed. Nothing here runs while the page is closed.
local L=mmdhl.L
local Life=mmdhl.life
if not Life then return end
local K=Life.model
local function host() return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost()) end
local function enable(p,on)
 p:SetEnabled(on)
 for _,child in ipairs(p.GetChildren and p:GetChildren() or {}) do enable(child,on) end
end
local function serverRow(p)
 local think=p.Think
 p.Think=function(self)
  if think then think(self) end
  local on=host()
  if self.MMDHLHost~=on then self.MMDHLHost=on enable(self,on) self:SetAlpha(on and 255 or 120) end
 end
 return p
end
local function slider(ui,name,label,min,max,hint)
 local p=ui.number(label,min,max,0,hint) p:SetConVar(name) p:SetDefaultValue(tonumber(Life.DEFAULTS[name])) return p
end
-- A list of choices: {label, value}; get() gives the value it stands at (nil and a text: nothing to choose), set(value) is
-- called when somebody picks one.
local function choice(ui,label,hint,choices,get,set)
 local box=ui.combo(label,hint)
 for _,c in ipairs(choices) do box:AddChoice(c[1],c[2]) end
 box.OnSelect=function(self,_,_,value) if not self.MMDHLFilling then set(value) end end
 local think=box.Think
 box.Think=function(self)
  if think then think(self) end
  if (self.nextUpdate or 0)>RealTime() or self:IsMenuOpen() then return end self.nextUpdate=RealTime()+.2
  local value,empty=get()
  if self.MMDHLShown~=value or self.MMDHLEmpty~=empty then
   self.MMDHLShown,self.MMDHLEmpty=value,empty
   local text=empty or ''
   for _,c in ipairs(choices) do if c[2]==value then text=c[1] end end
   self.MMDHLFilling=true self:SetValue(text) self.MMDHLFilling=nil
   enable(self,empty==nil) self:SetAlpha(empty==nil and 255 or 130)
  end
 end
 return box
end
-- Is the add-on "Sound Muffler Extended" here? (The sounds' part moves its hook to the end once a map: then it is in no list of hooks.)
local function muffler()
 if not GetConVar('mmdhl_sounds_muffler_last') then return false end
 for name in pairs(hook.GetTable().EntityEmitSound or {}) do if isstring(name) and name:find('SMEMuffler$') then return true end end
 for _,addon in ipairs(engine.GetAddons() or {}) do if tostring(addon.wsid)=='3529402381' and addon.mounted then return true end end
 return false
end
-- Several small buttons in one row: a button's own row, with its face taken off.
local function buttons(ui,list)
 local row=ui.action('',function() end)
 row:SetText('') row.Paint=function() end row:SetCursor('arrow')
 local made={}
 for i,b in ipairs(list) do
  local p=row:Add('DButton') p:SetText(b[1]) p:SetFont(row:GetFont() or 'DermaDefault') p:SetTooltip(b[3] or '') p.DoClick=b[2] made[i]=p
  -- (On the library's tab as flat as its other buttons.)
  if not ui.form then
   p:SetTextColor(Color(31,43,58))
   p.Paint=function(self,w,h) draw.RoundedBox(4,0,0,w,h,self:IsDown() and Color(178,205,232) or self:IsHovered() and Color(207,223,240) or Color(225,234,243)) end
  end
 end
 row.PerformLayout=function(_,w,h)
  local gap=math.max(4,math.floor(h*.16)) local each=(w-gap*(#made-1))/#made
  for i,p in ipairs(made) do p:SetPos(math.floor((i-1)*(each+gap)),0) p:SetSize(math.floor(each),h) end
 end
 return row,made
end
local function temperName(id) return L('life.temper.'..id) end -- i18n-keys: life.temper.balanced life.temper.cheerful life.temper.gentle life.temper.shy life.temper.brave life.temper.cool life.temper.sleepy
local function tempers() local list={} for _,t in ipairs(K.TEMPERS) do list[#list+1]={temperName(t.id),t.id} end return list end
local function voices()
 local list={{L'life.voice.none','none'}}
 for _,v in ipairs(Life.voice and Life.voice.Names() or {}) do
  -- (A voice's description says more than a list can show: its first words.)
  local style=isstring(v.style) and v.style:match('^[^:]+') or ''
  list[#list+1]={style~='' and (v.name..'  ·  '..style) or v.name,v.id}
 end
 return list
end
-- What the character in front of the player is now: her entity, temper and voice by their ids.
local function before()
 local ent=Life.Aimed and Life.Aimed()
 if not IsValid(ent) then return nil end
 local r=Life.here[ent] local v=Life.voice and Life.voice.Names()[r.voiceAt or 0]
 return ent,K.TEMPERS[r.temper or 1] and K.TEMPERS[r.temper or 1].id,v and v.id or 'none'
end
local function nameOf(ent)
 local asset=mmdhl.GetAsset(ent)
 local entry=mmdhl.library and mmdhl.library.Row and mmdhl.library.Row(asset)
 return entry and (mmdhl.names and mmdhl.names.EntryName('character',entry) or entry.name) or L'life.this.unnamed'
end
local function ask(what,value) local ent=before() if ent then Life.Ask(ent,what,value) end end
local function chooseVoice(ent,id) Life.Ask(ent,'voice',id) if Life.voice and Life.voice.Sample then Life.voice.Sample(ent,id) end end
local function restore()
 for _,d in ipairs(Life.CLIENT_SETTINGS) do RunConsoleCommand(d[1],d[2]) end
 if host() then
  for _,d in ipairs(Life.SETTINGS) do if d[1]~='mmdhl_life' then RunConsoleCommand(d[1],d[2]) end end
  -- (The Dynamic Active Ragdoll's, shown on this page.)
  local push=GetConVar('mmdhl_active_ragdoll_push') if push then RunConsoleCommand(push:GetName(),push:GetDefault()) end
  if muffler() then RunConsoleCommand('mmdhl_sounds_muffler_last',GetConVar('mmdhl_sounds_muffler_last'):GetDefault()) end
 end
end
local function rows(ui)
 if not ui.form then ui.text(L'life.title',true) end
 ui.text(L'life.intro')
 local status=ui.status()
 status.Think=function(p)
  if (p.nextUpdate or 0)>RealTime() then return end p.nextUpdate=RealTime()+.5
  local text,good
  if not Life.active then text=L'life.status.off'
  elseif not Life.Available() then text=L'life.status.unavailable'
  else local c=Life.Count() good=true text=c.alive>0 and L('life.status.alive',{count=c.alive,ms=string.format('%.2f',c.ms)}) or L'life.status.none' end
  if not host() then text=text..'  ·  '..L'physics_editor.anatomy.host_only' end
  if p:GetText()~=text then p:SetText(text) end
  p:SetTextColor(good and Color(36,120,64) or ui.muted)
 end
 serverRow(ui.check('mmdhl_life',L'life.enable',L'life.enable.tooltip'))
 -- The character in front of you.
 ui.text(L'life.this',true)
 local who=ui.status()
 who.Think=function(p)
  if (p.nextUpdate or 0)>RealTime() then return end p.nextUpdate=RealTime()+.3
  local ent=before() local text=ent and (ent==LocalPlayer() and L('life.this.you',{name=nameOf(ent)}) or nameOf(ent)) or L'life.this.nobody'
  if p:GetText()~=text then p:SetText(text) end p:SetTextColor(ent and Color(31,80,140) or ui.muted)
 end
 choice(ui,L'life.voice',L'life.voice.tooltip',voices(),function() local ent,_,v=before() if not ent then return nil,'' end return v end,function(id) local ent=before() if ent then chooseVoice(ent,id) end end)
 choice(ui,L'life.temper',L'life.temper.tooltip',tempers(),function() local ent,t=before() if not ent then return nil,'' end return t end,function(id) ask('temper',id) end)
 local try=buttons(ui,{{L'life.try.greet',function() ask'greet' end},{L'life.try.startle',function() ask'startle' end},{L'life.try.hurt',function() ask'hurt' end},{L'life.try.calm',function() ask'calm' end},{L'life.try.photo',function() ask'photo' end}})
 try:SetTooltip(L'life.try.tooltip')
 -- How they feel.
 ui.text(L'life.feel',true)
 serverRow(slider(ui,'mmdhl_life_feeling',L'life.feeling',0,150,L'life.feeling.tooltip'))
 serverRow(slider(ui,'mmdhl_life_lasting',L'life.lasting',25,300,L'life.lasting.tooltip'))
 serverRow(slider(ui,'mmdhl_life_lively',L'life.lively',0,150,L'life.lively.tooltip'))
 slider(ui,'mmdhl_life_breath',L'life.breath',0,200,L'life.breath.tooltip')
 serverRow(ui.check('mmdhl_life_muscles',L'life.muscles',L'life.muscles.tooltip'))
 -- (The Dynamic Active Ragdoll's setting, for every ragdoll somebody stands on.)
 local push=GetConVar('mmdhl_active_ragdoll_push')
 if push then
  local p=ui.number(L'life.push',0,push:GetMax() or 100,0,L'life.push.tooltip') p:SetConVar('mmdhl_active_ragdoll_push') p:SetDefaultValue(tonumber(push:GetDefault()) or 100) serverRow(p)
 end
 serverRow(ui.check('mmdhl_life_guns',L'life.guns',L'life.guns.tooltip'))
 serverRow(choice(ui,L'life.ragdoll_state',L'life.ragdoll_state.tooltip',{{L'life.state.awake',0},{L'life.state.asleep',1},{L'life.state.lifeless',2}},
  function() return math.floor(Life.Number('ragdoll_state')) end,function(v) RunConsoleCommand('mmdhl_life_ragdoll_state',tostring(v)) end))
 -- Whoever is killed, in the order it happens: they hold on, lie there without a will, and the dead answer what is done to them.
 ui.text(L'life.after',true)
 serverRow(slider(ui,'mmdhl_life_dying',L'life.dying',0,180,L'life.dying.tooltip'))
 serverRow(slider(ui,'mmdhl_life_out',L'life.out',0,120,L'life.out.tooltip'))
 serverRow(slider(ui,'mmdhl_life_twitch',L'life.twitch',0,150,L'life.twitch.tooltip'))
 serverRow(slider(ui,'mmdhl_life_reactions',L'life.reactions',0,200,L'life.reactions.tooltip'))
 serverRow(ui.check('mmdhl_life_run_on',L'life.run_on'))
 serverRow(ui.check('mmdhl_life_headshot',L'life.headshot',L'life.headshot.tooltip'))
 serverRow(slider(ui,'mmdhl_life_mortal',L'life.mortal',0,300,L'life.mortal.tooltip'))
 -- Whose face is under water.
 ui.text(L'life.water',true)
 serverRow(ui.check('mmdhl_life_drown',L'life.drown',L'life.drown.tooltip'))
 serverRow(slider(ui,'mmdhl_life_drown_hold',L'life.drown_hold',5,60,L'life.drown_hold.tooltip'))
 serverRow(slider(ui,'mmdhl_life_drown_back',L'life.drown_back',0,120,L'life.drown_back.tooltip'))
 -- How loud they are.
 ui.text(L'life.sound',true)
 slider(ui,'mmdhl_life_voice',L'life.voice_volume',0,100,L'life.voice_volume.tooltip')
 slider(ui,'mmdhl_life_breath_sound',L'life.breath_volume',0,100,L'life.breath_volume.tooltip')
 slider(ui,'mmdhl_life_body_volume',L'life.body_volume',0,150,L'life.body_volume.tooltip')
 if muffler() then serverRow(ui.check('mmdhl_sounds_muffler_last',L'life.muffler',L'life.muffler.tooltip')) end
 ui.advanced(L'life.more')
 ui.text(L'life.who')
 serverRow(ui.check('mmdhl_life_npcs',L'life.npcs',L'life.who.tooltip')) serverRow(ui.check('mmdhl_life_ragdolls',L'life.ragdolls',L'life.who.tooltip'))
 serverRow(ui.check('mmdhl_life_players',L'life.players',L'life.who.tooltip')) serverRow(ui.check('mmdhl_life_corpses',L'life.corpses',L'life.corpses.tooltip'))
 serverRow(ui.check('mmdhl_life_body_sounds',L'life.body_sounds',L'life.body_sounds.tooltip'))
 serverRow(slider(ui,'mmdhl_life_weight',L'life.weight',50,300,L'life.weight.tooltip'))
 serverRow(slider(ui,'mmdhl_life_float',L'life.float',0,200,L'life.float.tooltip'))
 ui.text(L'life.here')
 ui.check('mmdhl_life_show',L'life.show',L'life.show.tooltip') ui.check('mmdhl_life_gaze',L'life.gaze') ui.check('mmdhl_life_hands',L'life.hands') ui.check('mmdhl_life_lips',L'life.lips')
 slider(ui,'mmdhl_life_resting',L'life.resting',0,32,L'life.resting.tooltip')
 ui.main()
 ui.action(L'life.restore',restore)
 ui.text(L'life.restore.help')
end
function mmdhl.BuildLifeSettings(parent,s,fonts,styleChoices)
 local ui=mmdhl.SettingsTab(parent,s,fonts,styleChoices)
 rows(ui)
 return ui.root
end
function mmdhl.BuildLifeSettingsForm(form) rows(mmdhl.SettingsForm(form)) end

-- The right-click menu -------------------------------------------------------------------------------------------------------------
local function fill(menu,ent)
 local r=Life.here[ent] if not r then return end
 local function item(label,icon,what) menu:AddOption(label,function() Life.Ask(ent,what) end):SetIcon('icon16/'..icon..'.png') end
 item(L'life.try.greet','emoticon_smile','greet') item(L'life.try.startle','emoticon_surprised','startle') item(L'life.try.calm','heart','calm')
 if ent:IsRagdoll() and not (mmdhl.CharacterKind and mmdhl.CharacterKind(ent)=='corpse') then
  menu:AddSpacer()
  if not r.who or r.who==0 or r.state=='dead' or r.state=='dying' or r.state=='going' then item(L'life.menu.alive','heart_add','awake')
  else
   if r.state=='asleep' or r.state=='out' then item(L'life.menu.wake','weather_sun','awake') else item(L'life.menu.sleep','weather_cloudy','sleep') end
   item(L'life.menu.lifeless','heart_delete','lifeless')
  end
 end
 menu:AddSpacer()
 local v,parent=menu:AddSubMenu(L'life.voice') parent:SetIcon('icon16/sound.png')
 local now=Life.voice and Life.voice.Names()[r.voiceAt or 0] now=now and now.id or 'none'
 v:SetMaxHeight(ScrH()*.6)
 for _,c in ipairs(voices()) do v:AddOption(c[1],function() chooseVoice(ent,c[2]) end):SetChecked(c[2]==now) end
 local t,tp=menu:AddSubMenu(L'life.temper') tp:SetIcon('icon16/user_comment.png')
 for i,c in ipairs(tempers()) do t:AddOption(c[1],function() Life.Ask(ent,'temper',c[2]) end):SetChecked(i==(r.temper or 1)) end
 -- What her falls sound like (life_sound.lua).
 local body=mmdhl.bodySound
 if body and body.SkinOf and body.SetSkin then
  -- (Kept on this computer: what one hears.)
  local skin=body.SkinOf(ent)
  local b,bp=menu:AddSubMenu(L'life.menu.falls') bp:SetIcon('icon16/user_suit.png')
  for _,c in ipairs({{L'life.menu.clothed','clothed'},{L'life.menu.bare','bare'}}) do b:AddOption(c[1],function() body.SetSkin(mmdhl.GetAsset(ent),c[2]) end):SetChecked(c[2]==skin) end
 end
end
properties.Add('mmdhl_life',{
 MenuLabel='#mmdhl.life.menu',Order=605,MenuIcon='icon16/heart.png',
 Filter=function(_,ent,ply)
  if not Life.active or not (mmdhl.IsMMD and mmdhl.IsMMD(ent)) or not Life.here[ent] or ent:EntIndex()<0 then return false end
  return gamemode.Call('CanProperty',ply,'mmdhl_life',ent)~=false
 end,
 MenuOpen=function(_,option,ent) fill(option:AddSubMenu(),ent) end,
 Action=function() end
})
