"""Hair and clothing physics follow sv_gravity (physics_settings.lua): the scale of the authored
gravity is sv_gravity over the baseline that counts as 9.81 m/s2 (600 by default, or 800 or 515),
or a fixed value when overridden, times the multiplier; the defaults pass exactly 1, as before.
A binary module before 2.3.1 takes 0 to 4 only, 2.3.1 takes -16 to 16. sv_gravity is polled (a
replicated console variable runs no change callback on a client). Buoyancy reaches the binary
module only where it has it; with an older one, turning it on says why and turns it off again."""
from pathlib import Path
from lupa import LuaRuntime
from lua_i18n import attach

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'addon/lua/mmdhl/physics_settings.lua').read_text(encoding='utf-8')


def runtime(capabilities, buoyancy):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(r'''
mmdhl={CollideDefault=6}
math.Clamp=function(v,a,b) return math.max(a,math.min(b,v)) end math.Round=function(v) return math.floor(v+.5) end
isfunction=function(v) return type(v)=='function' end istable=function(v) return type(v)=='table' end
CONVARS={sv_gravity='600'}
local function convar(name) return {
 GetFloat=function() return tonumber(CONVARS[name]) or 0 end,GetInt=function() return math.floor(tonumber(CONVARS[name]) or 0) end,
 GetBool=function() return (tonumber(CONVARS[name]) or 0)~=0 end,GetString=function() return tostring(CONVARS[name]) end,
 SetString=function(_,v) CONVARS[name]=v end} end
CreateClientConVar=function(name,default) if CONVARS[name]==nil then CONVARS[name]=default end return convar(name) end
GetConVar=function(name) if CONVARS[name]==nil then return nil end return convar(name) end
CALLBACKS={} cvars={AddChangeCallback=function(name,fn,id) CALLBACKS[name..'|'..id]=fn end}
TIMERS={} timer={Create=function(name,delay,reps,fn) TIMERS[name]=fn end}
hook={Add=function() end}
RunConsoleCommand=function(name,value) CONVARS[name]=value end
NOTICES={} mmdhl.ShowNativeUpdateNeeded=function(feature,release) NOTICES[#NOTICES+1]={feature,release} end
mmdhl.Decode=function(v) return v end
TUNING={} BUOYANCY={}
mmdhl.native={GetWorkerCapabilities=function() return {maximum=32} end,
 SetSecondaryTuning=function(...) TUNING[#TUNING+1]={...} return true end,
 SetWorkers=function() return true end,SetSpringRelativeDamping=function() end}
''')
    lua.execute('mmdhl.native.GetCapabilities=function() return ' + capabilities + ' end')
    if buoyancy:
        lua.execute('mmdhl.native.SetSecondaryBuoyancy=function(...) BUOYANCY[#BUOYANCY+1]={...} return true end mmdhl.native.SetSecondaryWater=function() return true end')
    attach(lua)
    lua.execute(SOURCE)
    lua.execute(r'''
function APPLY() TIMERS['MMDHL.PhysicsSettings']() return TUNING[#TUNING] end
function SCALE() return mmdhl.SecondaryGravityScale() end
function NEAR(a,b) return math.abs(a-b)<1e-9 end
''')
    return lua


# 2.3.1: -16 to 16, buoyancy.
lua = runtime('{secondaryGravity=16,secondaryBuoyancy=1}', True)
lua.execute(r'''
local t=APPLY()
assert(t[1]==10 and t[2]==1 and t[3]==1 and t[4]==false and t[5]==1,'the defaults no longer pass the old tuning')
assert(math.type(t[2])~=nil and t[2]==1.0,'the default gravity scale is not exactly 1')
local b=BUOYANCY[#BUOYANCY] assert(b and b[1]==false and b[2]==1.2 and b[3]==2,'buoyancy defaults (off, 1.2, 2) not applied')
CONVARS.sv_gravity='800' assert(NEAR(SCALE(),800/600),'sv_gravity 800 with the 600 baseline')
CONVARS.mmdhl_secondary_gravity_baseline='800' assert(SCALE()==1,'sv_gravity 800 with the 800 baseline is Earth gravity')
CONVARS.mmdhl_secondary_gravity_baseline='515' CONVARS.sv_gravity='600' assert(NEAR(SCALE(),600/515),'sv_gravity 600 with the 515 baseline')
CONVARS.mmdhl_secondary_gravity='2' assert(NEAR(SCALE(),2*600/515),'the multiplier scales the sv_gravity gravity')
CONVARS.mmdhl_secondary_gravity='1' CONVARS.mmdhl_secondary_gravity_override='1' CONVARS.sv_gravity='1200'
assert(SCALE()==1,'a fixed 9.81 m/s2 is Earth gravity whatever sv_gravity is')
CONVARS.mmdhl_secondary_gravity_custom='4.905' assert(NEAR(SCALE(),.5),'a fixed gravity scales against 9.81')
CONVARS.mmdhl_secondary_gravity_custom='0' assert(SCALE()==0,'a fixed 0 is weightless')
CONVARS.mmdhl_secondary_gravity_override='0' CONVARS.mmdhl_secondary_gravity_baseline='600' CONVARS.mmdhl_secondary_gravity_custom='9.81'
CONVARS.sv_gravity='-600' local applied,requested=SCALE() assert(applied==-1 and requested==-1,'a negative sv_gravity reaches 2.3.1')
CONVARS.sv_gravity='60000' applied,requested=SCALE() assert(applied==16 and requested==100,'2.3.1 takes up to 16')
-- sv_gravity is polled: a change applies, an unchanged value does not.
CONVARS.sv_gravity='600' TIMERS['MMDHL.PhysicsSettings']=nil TIMERS['MMDHL.SecondaryGravity']()
assert(TIMERS['MMDHL.PhysicsSettings'],'the first poll did not apply')
TIMERS['MMDHL.PhysicsSettings']=nil TIMERS['MMDHL.SecondaryGravity']() assert(TIMERS['MMDHL.PhysicsSettings']==nil,'an unchanged sv_gravity applied again')
CONVARS.sv_gravity='300' TIMERS['MMDHL.SecondaryGravity']() assert(TIMERS['MMDHL.PhysicsSettings'],'a new sv_gravity was not applied')
assert(APPLY()[2]==.5,'sv_gravity 300 is half the gravity')
-- Buoyancy reaches the binary module; turning it on stays on.
CONVARS.mmdhl_secondary_buoyancy='1' CONVARS.mmdhl_secondary_buoyancy_strength='1.5' CONVARS.mmdhl_secondary_water_drag='4' APPLY()
b=BUOYANCY[#BUOYANCY] assert(b[1]==true and b[2]==1.5 and b[3]==4,'buoyancy settings not applied')
CALLBACKS['mmdhl_secondary_buoyancy|MMDHL.Buoyancy']('mmdhl_secondary_buoyancy','0','1')
assert(#NOTICES==0 and CONVARS.mmdhl_secondary_buoyancy=='1','buoyancy turned itself off with a binary module that has it')
''')
print('PASS: gravity follows sv_gravity over the 600, 800 or 515 baseline, a fixed value, the multiplier; defaults pass exactly 1; sv_gravity is polled')

# Before 2.3.1: 0 to 4, no buoyancy.
lua = runtime('{}', False)
lua.execute(r'''
assert(APPLY()[2]==1,'the default gravity scale is not exactly 1 with an older binary module')
CONVARS.sv_gravity='-600' local applied,requested=SCALE() assert(applied==0 and requested==-1,'an older binary module takes no negative gravity')
CONVARS.sv_gravity='6000' applied,requested=SCALE() assert(applied==4 and requested==10,'an older binary module takes up to 4')
CALLBACKS['mmdhl_secondary_buoyancy|MMDHL.Buoyancy']('mmdhl_secondary_buoyancy','0','1')
assert(#NOTICES==1 and NOTICES[1][1]==mmdhl.L'physics.buoyancy.feature' and NOTICES[1][2]=='2.4.0','no update notice for buoyancy')
assert(CONVARS.mmdhl_secondary_buoyancy=='0','buoyancy stayed on with a binary module that lacks it')
CALLBACKS['mmdhl_secondary_buoyancy|MMDHL.Buoyancy']('mmdhl_secondary_buoyancy','1','0') assert(#NOTICES==1,'turning buoyancy off showed the notice')
''')
print('PASS: an older binary module gets 0 to 4 times the gravity, and buoyancy says why it needs 2.4.0 and turns itself off')
