"""Server settings from the spawn menu (server_settings.lua). The server applies a change only in
single player, for the listen server's host or a superadmin (hook MMDHLCanChangeServerSettings
decides otherwise), rounded and kept within the setting's range; anyone else gets a notice, and
unknown settings or values that are not numbers are ignored. On the client, building the controls
sends nothing, a slider asks for its value once it rests, the server's value shows again when the
server takes it, changes it, or refuses, and the controls are greyed out for other players."""
from pathlib import Path
from lupa import LuaRuntime
from lua_i18n import attach

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'addon/lua/mmdhl/server_settings.lua').read_text(encoding='utf-8')
COMMON = r'''
mmdhl={}
math.Clamp=function(v,a,b) return math.max(a,math.min(b,v)) end math.Round=function(v) return math.floor(v+.5) end
FCVAR_ARCHIVE=128 FCVAR_REPLICATED=8192
CONVARS={} CreateConVar=function(name,default,flags,help,min,max) if CONVARS[name]==nil then CONVARS[name]=default end end
GetConVar=function(name) if CONVARS[name]==nil then return nil end return {GetFloat=function() return tonumber(CONVARS[name]) end} end
IsValid=function(v) return v~=nil end
SINGLE=false game={SinglePlayer=function() return SINGLE end}
'''

# ---- the server ----
lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(COMMON + r'''
SERVER=true CLIENT=false
POOLED={} util={AddNetworkString=function(n) POOLED[n]=true end}
RECEIVERS={} SENT={} INBOX={}
net={Receive=function(n,fn) RECEIVERS[n]=fn end,ReadString=function() return table.remove(INBOX,1) end,
 Start=function(n) SENT[#SENT+1]={name=n} end,WriteString=function(s) SENT[#SENT].text=s end,Send=function(p) SENT[#SENT].to=p end}
HOOK=nil hook={Run=function(name,...) if name=='MMDHLCanChangeServerSettings' and HOOK then return HOOK(...) end end}
COMMANDS={} RunConsoleCommand=function(n,v) COMMANDS[#COMMANDS+1]={n,v} end
function PLAYER(host,super) return {IsListenServerHost=function() return host end,IsSuperAdmin=function() return super end} end
''')
attach(lua)
lua.execute(SOURCE)
lua.execute(r'''
local S=mmdhl.serverSettings
assert(POOLED.mmdhl_server_setting and RECEIVERS.mmdhl_server_setting,'the message is not pooled and received')
assert(S.Valid('mmdhl_prop_max_texture_dimension','99999')==16384 and S.Valid('mmdhl_prop_max_texture_dimension','0')==1,'texture limit range')
assert(S.Valid('mmdhl_prop_max_package_mb','300.6')==301 and S.Valid('mmdhl_physics_editor','5')==2 and S.Valid('mmdhl_physics_editor','-1')==0,'rounding and ranges')
assert(S.Valid('sv_cheats','1')==nil and S.Valid('mmdhl_prop_max_materials','many')==nil and S.Valid('mmdhl_prop_max_materials','1e999')==nil,'unknown settings or values accepted')
local function send(p,name,value) INBOX={name,value} RECEIVERS.mmdhl_server_setting(64,p) end
send(PLAYER(false,true),'mmdhl_prop_max_texture_dimension','20000')
assert(#COMMANDS==1 and COMMANDS[1][1]=='mmdhl_prop_max_texture_dimension' and COMMANDS[1][2]=='16384','a superadmin change was not applied within range')
local admin=PLAYER(false,false) send(admin,'mmdhl_prop_max_package_mb','512')
SERVER=false local refused=mmdhl.L'server_settings.error.not_allowed' SERVER=true
assert(#COMMANDS==1 and SENT[#SENT].name=='mmdhl_notice' and SENT[#SENT].to==admin and mmdhl.Localize(SENT[#SENT].text)==refused,'another player was not refused with a notice')
send(PLAYER(true,false),'mmdhl_physics_editor','0') assert(#COMMANDS==2 and COMMANDS[2][2]=='0','the listen server host was refused')
SINGLE=true send(PLAYER(false,false),'mmdhl_physics_editor_budget','50') SINGLE=false assert(#COMMANDS==3 and COMMANDS[3][2]=='50','single player was refused')
HOOK=function() return false end send(PLAYER(false,true),'mmdhl_physics_editor_cooldown','5') assert(#COMMANDS==3,'the hook did not refuse')
HOOK=function(p,name,value) return name=='mmdhl_physics_editor_cooldown' and value==5 end
send(PLAYER(false,false),'mmdhl_physics_editor_cooldown','5') assert(#COMMANDS==4 and COMMANDS[4][2]=='5','the hook did not allow') HOOK=nil
local replies=#SENT send(PLAYER(false,true),'sv_cheats','1') send(PLAYER(false,true),'mmdhl_prop_max_materials','lots')
assert(#COMMANDS==4 and #SENT==replies,'an unknown setting or a value that is not a number was answered')
''')
print('PASS: the server applies changes in range for single player, the host and superadmins (or as the hook decides) and refuses others with a notice')

# ---- the client ----
lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(COMMON + r'''
SERVER=false CLIENT=true
NOW=0 RealTime=function() return NOW end
TIMERS={} timer={Create=function(name,delay,reps,fn) TIMERS[name]=fn end}
NETS={} net={Start=function(n) NETS[#NETS+1]={name=n,strings={}} end,WriteString=function(s) local m=NETS[#NETS] m.strings[#m.strings+1]=s end,SendToServer=function() NETS[#NETS].sent=true end}
SUPER=true LocalPlayer=function() return {IsListenServerHost=function() return false end,IsSuperAdmin=function() return SUPER end} end
CONVARS={mmdhl_physics_editor='2',mmdhl_physics_editor_cooldown='3',mmdhl_physics_editor_budget='20'}
EDITING=false PANELS={}
local function control()
 local p={}
 function p:SetEnabled(on) self.enabled=on end function p:SetAlpha(a) self.alpha=a end
 PANELS[#PANELS+1]=p return p
end
UI={muted={}}
function UI.text(value) return {text=value,SetText=function(self,t) self.text=t end,GetText=function(self) return self.text end,SetTextColor=function() end} end
UI.status=function() return UI.text('') end
function UI.number(label,min,max)
 local p=control() p.value=0 p.label=label p.min=min p.max=max
 function p:SetValue(v) if self.value==v then return end self.value=v if self.OnValueChanged then self:OnValueChanged(v) end end
 function p:GetValue() return self.value end function p:IsEditing() return EDITING end
 return p
end
function UI.combo(label)
 local p=control() p.label=label p.choices={}
 function p:AddChoice(text,data) self.choices[#self.choices+1]={text,data} end function p:SetValue(t) self.text=t end
 function p:GetOptionTextByData(d) for _,c in ipairs(self.choices) do if c[2]==d then return c[1] end end return d end
 return p
end
''')
attach(lua)
lua.execute(SOURCE)
lua.execute(r'''
local S=mmdhl.serverSettings
S.Rows(UI)
assert(#PANELS==7 and #NETS==0,'building the controls sent something')
local editor,texture=PANELS[1],PANELS[4]
assert(editor.text==mmdhl.L'server_settings.physics_editor.everyone' and texture.value==4096 and texture.min==1 and texture.max==16384,'the controls do not show the server values')
texture:SetValue(8192.4) assert(#NETS==0,'a moving slider sent at once')
NOW=.4 TIMERS['MMDHL.ServerSetting.mmdhl_prop_max_texture_dimension']()
assert(#NETS==1 and NETS[1].sent and NETS[1].name=='mmdhl_server_setting' and NETS[1].strings[1]=='mmdhl_prop_max_texture_dimension' and NETS[1].strings[2]=='8192','the resting slider did not ask for its value')
CONVARS.mmdhl_prop_max_texture_dimension='8192' NOW=.8 texture:Think() assert(math.floor(texture.value)==8192 and #NETS==1,'the accepted value was not kept')
texture:SetValue(9000) NOW=1 TIMERS['MMDHL.ServerSetting.mmdhl_prop_max_texture_dimension']() assert(#NETS==2)
NOW=2 texture:Think() assert(texture.value==9000,'the slider returned before the server could answer')
NOW=2.6 texture:Think() assert(texture.value==8192 and #NETS==2,'a refused value stayed on the slider')
CONVARS.mmdhl_prop_max_texture_dimension='2048' EDITING=true texture:Think() assert(texture.value==8192,'the slider moved under the mouse')
EDITING=false texture:Think() assert(texture.value==2048 and #NETS==2,'a change on the server did not show, or was sent back')
SUPER=false texture:Think() editor:Think() assert(texture.enabled==false and editor.enabled==false,'the controls are not greyed out for other players')
SUPER=true texture:Think() assert(texture.enabled==true,'the controls stayed greyed out')
editor:OnSelect(2,mmdhl.L'server_settings.physics_editor.admins',1)
assert(#NETS==3 and NETS[3].strings[1]=='mmdhl_physics_editor' and NETS[3].strings[2]=='1','the permission choice was not sent')
''')
print('PASS: the controls show the server values, ask for changes once a slider rests, follow the server, and are greyed out for other players')
