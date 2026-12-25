"""The settings rows (physics_settings.lua, server_settings.lua) build in all three places: the
library's Physics & Performance tab, Q > Utilities > Character Models (every physics setting) and
Q > Utilities > Admin > External Models (the server's). Every row runs its Think once; every
console variable a row binds is one the addon creates; the gravity, buoyancy and server rows are
in each place they belong, and the Utilities form keeps the labels it always had."""
import re
from pathlib import Path
from lupa import LuaRuntime
from lua_i18n import attach

ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / 'addon/lua'
PHYSICS = (ADDON / 'mmdhl/physics_settings.lua').read_text(encoding='utf-8')
SETTINGS = (ADDON / 'mmdhl/server_settings.lua').read_text(encoding='utf-8')
CREATED = set()
for path in ADDON.rglob('*.lua'):
    text = path.read_text(encoding='utf-8', errors='replace')
    CREATED.update(re.findall(r"Create(?:Client)?ConVar\(\s*'([a-z0-9_]+)'", text))
    CREATED.update(re.findall(r"\{\s*'(mmdhl_[a-z0-9_]+)'\s*,\s*'", text))           # definition tables
    CREATED.update('mmdhl_lod_' + n for n in re.findall(r"\{'([a-z_]+)','[0-9.]+',[0-9.]+,[0-9.]+\}", (ADDON / 'mmdhl/physics_lod.lua').read_text(encoding='utf-8')))
    CREATED.update(re.findall(r"(mmdhl_prop_max_[a-z_]+)=\{", text))                 # the prop limits
# settings.lua creates the global settings from its table of names.
CREATED.update(re.findall(r"'(mmdhl_[a-z0-9_]+)'", re.search(r'local names=\{[^}]*\}', (ADDON / 'mmdhl/settings.lua').read_text(encoding='utf-8')).group(0)))
CREATED.add('sv_gravity')

lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(r'''
mmdhl={CollideDefault=6,CollisionTargets={{name='World',tooltip='',flag=1},{name='Objects',tooltip='',flag=4}},SecondaryBackends={{id='cpu_mt_v2',name='Multicore'}}}
SERVER=false CLIENT=true
math.Clamp=function(v,a,b) return math.max(a,math.min(b,v)) end math.Round=function(v) return math.floor(v+.5) end
isfunction=function(v) return type(v)=='function' end istable=function(v) return type(v)=='table' end IsValid=function(v) return v~=nil end
Color=function(r,g,b,a) return {r=r,g=g,b=b,a=a} end KEY_F8=99 FCVAR_ARCHIVE=128 FCVAR_REPLICATED=8192
NOW=0 RealTime=function() return NOW end FrameNumber=function() return 1 end
game={SinglePlayer=function() return false end}
LocalPlayer=function() return {IsListenServerHost=function() return false end,IsSuperAdmin=function() return true end} end
BOUND={} USED={}
local function convar(name) USED[name]=true return {GetFloat=function() return 1 end,GetInt=function() return 1 end,GetBool=function() return true end,GetString=function() return '1' end,SetString=function() end,SetInt=function() end} end
CreateClientConVar=function(name) return convar(name) end CreateConVar=function(name) return convar(name) end GetConVar=convar
cvars={AddChangeCallback=function() end} timer={Create=function() end} hook={Add=function() end} RunConsoleCommand=function() end
net={Start=function() end,WriteString=function() end,SendToServer=function() end}
mmdhl.Decode=function(v) return v end
mmdhl.native={GetWorkerCapabilities=function() return {maximum=32} end,GetCapabilities=function() return {secondaryGravity=16} end,
 SetSecondaryTuning=function() return true end,SetWorkers=function() return true end,SetSpringRelativeDamping=function() end,
 SetSecondaryBuoyancy=function() return true end,SetSecondaryWater=function() return true end}
mmdhl.BindGlobalChoice=function(combo,key) BOUND[#BOUND+1]=key end
mmdhl.BindCollisionCheckbox=function(box,flag) BOUND[#BOUND+1]='mmdhl_collide_with' end
mmdhl.PhysicsSettingDefaults={}
-- A panel that takes every method call. Rows keep what they show: texts, console variables, choices.
ALL={}
local Panel={}
function NEWPANEL(kind) local p=setmetatable({kind=kind,rows={},Label=nil},Panel) p.Label=setmetatable({kind='label'},Panel) ALL[#ALL+1]=p return p end
Panel.__index=function(self,key)
 if key=='TextArea' or key=='Header' then return nil end
 local method=rawget(Panel,key) if method then return method end
 if type(key)=='string' and key:match('^%u') and not key:match('^MMDHL') then return function() end end
end
function Panel:Add(kind) local p=NEWPANEL(kind) self.rows[#self.rows+1]=p return p end
function Panel:SetText(t) rawset(self,'shownText',t) end function Panel:GetText() return rawget(self,'shownText') or '' end
function Panel:SetValue(v) rawset(self,'shownValue',v) if rawget(self,'OnValueChanged') and not rawget(self,'syncing') then end end
function Panel:GetValue() return rawget(self,'shownValue') or 0 end
function Panel:SetConVar(name) BOUND[#BOUND+1]=name end
function Panel:AddChoice(text,data) local c=rawget(self,'choices') or {} c[#c+1]={text,data} rawset(self,'choices',c) end
function Panel:GetOptionTextByData(d) return tostring(d) end
function Panel:IsEditing() return false end
-- DForm methods (the Utilities tab), with their console variable arguments.
local function formRow(self,kind,label,name) local p=NEWPANEL(kind) rawset(p,'label',label) if name then BOUND[#BOUND+1]=name end self.rows[#self.rows+1]=p return p end
function Panel:Help(t) local p=formRow(self,'help',t) p:SetText(t) return p end
function Panel:CheckBox(label,name) return formRow(self,'check',label,name) end
function Panel:NumSlider(label,name) return formRow(self,'slider',label,name) end
function Panel:ComboBox(label,name) return formRow(self,'combo',label,name) end
function Panel:Button(label) return formRow(self,'button',label) end
function Panel:AddItem(p) self.rows[#self.rows+1]=p end
vgui={Create=function(kind) return NEWPANEL(kind) end}
''')
attach(lua)
lua.execute(PHYSICS)
lua.execute(SETTINGS)
lua.execute(r'''
-- Every label a place shows, for the checks below.
function LABELS(root)
 local out={} local function walk(p) for _,k in ipairs({'shownText','label'}) do local v=rawget(p,k) if type(v)=='string' then out[v]=true end end local c=rawget(p,'choices') if c then for _,x in ipairs(c) do out[x[1]]=true end end for _,r in ipairs(p.rows) do walk(r) end end
 walk(root) return out
end
function THINK() local n=0 for _,p in ipairs(ALL) do local think=rawget(p,'Think') if think then think(p) n=n+1 end end return n end
TAB=NEWPANEL('library') mmdhl.BuildPhysicsSettings(TAB,function(v) return v end,{Title='t',Small='s',Body='b',Strong='st'},function() end)
FORM=NEWPANEL('form') mmdhl.BuildPhysicsSettingsForm(FORM)
ADMIN=NEWPANEL('admin') mmdhl.serverSettings.Rows(mmdhl.SettingsForm(ADMIN))
THOUGHT=THINK() NOW=5 THINK()
''')
g = lua.globals()
assert g.THOUGHT > 10, f'only {g.THOUGHT} rows think'
bound = set(g.BOUND.values()) | set(k for k in g.USED.keys())
unknown = sorted(n for n in bound if n not in CREATED and n not in ('secondaryBackend',))
assert not unknown, f'rows bind console variables the addon does not create: {unknown}'
L = lambda key: g.mmdhl.L(key)
tab, form, admin = (set(k for k in g.LABELS(p).keys()) for p in (g.TAB, g.FORM, g.ADMIN))
physics = ['physics.gravity_baseline.label', 'physics.gravity_override.label', 'physics.gravity_custom.label', 'physics.gravity.label',
           'physics.buoyancy.label', 'physics.buoyancy_strength.label', 'physics.water_drag.label', 'lod.enabled.label', 'performance.workers.label', 'physics.restore_defaults']
server = ['server_settings.title', 'server_settings.physics_editor.label', 'server_settings.physics_editor.everyone', 'server_settings.prop_max_texture_dimension.label', 'server_settings.prop_max_materials.label']
for key in physics:
    assert L(key) in tab and L(key) in form, f'{key} missing from the tab or the Utilities form'
for key in server:
    assert L(key) in tab and L(key) in admin and L(key) not in form, f'{key} not on the tab and the Admin page only'
for key in ['ui.toolmenu.backend', 'ui.toolmenu.secondary_collision', 'ui.toolmenu.spawn_frozen', 'ui.toolmenu.debug_overlay', 'ui.toolmenu.debug_report']:
    assert L(key) in form, f'the Utilities form lost its own label {key}'
for value in ['600', '800', '515']:
    assert L('physics.gravity_baseline.' + value) in tab and L('physics.gravity_baseline.' + value) in form, 'a gravity baseline choice is missing'
print(f'PASS: the settings rows build on the tab, the Utilities form and the Admin page; {g.THOUGHT} rows think; every bound console variable exists')
