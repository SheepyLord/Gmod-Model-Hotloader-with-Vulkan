"""Water levels for buoyancy (secondary_water.lua): W.Level finds the surface above a character's
lowest bone with util.PointContents, by halving the span or, under water, stepping up first.
UpdateSecondaryWater sends a character's level to the binary module at most four times a second
and only when it changed, samples nothing while the setting is off, clears the level once when
it is turned off, and leaves a binary module without SetSecondaryWater alone."""
from pathlib import Path
from lupa import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'addon/lua/mmdhl/secondary_water.lua').read_text(encoding='utf-8')

lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(r'''
mmdhl={}
istable=function(v) return type(v)=='table' end
hook={Add=function() end}
bit={band=function(a,b) return a & b end,bor=function(a,b) return a | b end}
CONTENTS_WATER=32 CONTENTS_SLIME=16 CONTENTS_SOLID=1
Vector=function(x,y,z) return {x=x,y=y,z=z} end
isfunction=function(v) return type(v)=='function' end isnumber=function(v) return type(v)=='number' end
SURFACE=50 PROBES=0 LIQUID=CONTENTS_WATER
util={PointContents=function(p) PROBES=PROBES+1 if SURFACE and p.z<=SURFACE then return LIQUID end return 0 end}
NOW=0 RealTime=function() return NOW end
SETTING='1' GetConVar=function(name) assert(name=='mmdhl_secondary_buoyancy') return {GetBool=function() return SETTING~='0' end} end
SENT={} mmdhl.native={SetSecondaryWater=function(handle,level) SENT[#SENT+1]={handle,level} return true end}
mmdhl.GetInstance=function() return 7 end
''')
lua.execute(SOURCE)
lua.execute(r'''
local W=mmdhl.secondaryWater
local function level() return W.Level(0,0,0,72,util.PointContents) end
assert(math.abs(level()-50)<=.125,'the surface between the lowest and highest bone')
PROBES=0 level() assert(PROBES<=12,'too many probes for a character standing in water: '..PROBES)
LIQUID=CONTENTS_SLIME assert(math.abs(level()-50)<=.125,'slime is a liquid too') LIQUID=CONTENTS_WATER
SURFACE=nil assert(level()==nil,'no water') SURFACE=-5 assert(level()==nil,'water below the lowest bone')
SURFACE=1000 assert(math.abs(level()-1000)<=.125,'deeper than the character: the surface above it')
SURFACE=100000 assert(level()>72+8192,'very deep water: a level above every body')
LIQUID=CONTENTS_SOLID SURFACE=50 assert(level()==nil,'solid contents are not water') LIQUID=CONTENTS_WATER
-- The character: bones at 2, 40 and 64 units (the bone-to-world matrices native_render.lua passes).
local function matrix(z) return {GetTranslation=function() return {z=z} end} end
local palette,ent={matrix(2),matrix(40),matrix(64)},{WorldSpaceCenter=function() return {x=0,y=0,z=32} end}
local function update(t) NOW=t mmdhl.UpdateSecondaryWater(ent,palette) end
update(0) assert(#SENT==1 and SENT[1][1]==7 and math.abs(SENT[1][2]-50)<=.125,'the level was not sent')
update(.1) assert(#SENT==1,'sampled again within a quarter second')
update(.3) assert(#SENT==1,'an unchanged level was sent again')
SURFACE=55 update(.6) assert(#SENT==2 and math.abs(SENT[2][2]-55)<=.125,'a new level was not sent')
SURFACE=nil update(.9) assert(#SENT==3 and SENT[3][2]==nil,'leaving the water did not clear the level')
update(1.2) assert(#SENT==3,'out of the water the clearing was sent again')
SURFACE=50 update(1.5) assert(#SENT==4,'entering the water again was not sent')
SETTING='0' PROBES=0 update(1.8) assert(#SENT==5 and SENT[5][2]==nil and PROBES==0,'turning buoyancy off did not clear the level, or sampled')
update(2.1) assert(#SENT==5 and PROBES==0,'something ran while the setting is off')
SETTING='1' update(2.4) assert(#SENT==6,'turning buoyancy on again did not send the level')
mmdhl.native.SetSecondaryWater=nil PROBES=0 update(3) assert(#SENT==6 and PROBES==0,'an older binary module got a level')
''')
print('PASS: water levels found with util.PointContents and sent four times a second at most, only when changed, nothing while off')
