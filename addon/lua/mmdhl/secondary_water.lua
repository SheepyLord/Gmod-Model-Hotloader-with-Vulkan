-- Hair and clothing that float in water (mmdhl_secondary_buoyancy), and characters that come out of
-- it wet (SetWet, with a renderer that shows it): the binary module needs the height of the water
-- surface around each character (SetSecondaryWater). Four times a second, while one of the two is
-- wanted, util.PointContents finds it above the character's lowest bone: by halving the span up to
-- the highest one, or, under water, stepping up until it is dry. Else nothing runs.
-- How wet a character looks and how long it stays so the player says on RTX Water's page, for things and
-- characters alike (rtx_water_wet, rtx_water_wet_seconds and the large switch rtx_water_effects). The
-- module is told here (WetSettings), a quarter of a second after a change at most. At 0 nobody gets wet.
-- Whom a splash or the rain reaches RTX Water finds out (its hook RTXWater_Touch); the module wets the side it
-- comes from (WetTouch).
local W={}
mmdhl.secondaryWater=W
local Interval=.25
local function liquid(contents) return bit.band(contents,bit.bor(CONTENTS_WATER,CONTENTS_SLIME))~=0 end
-- The surface height at (x, y) for a character from `bottom` to `top`, to an eighth of a unit,
-- or nil when its lowest point is out of the water. `contents(position)` is util.PointContents.
function W.Level(x,y,bottom,top,contents)
 local function wet(z) return liquid(contents(Vector(x,y,z))) end
 if not wet(bottom) then return nil end
 local low,high=bottom,math.max(top,bottom+1)
 if wet(high) then
  -- Deeper than the character is tall: up in doubling steps, at most 8192 units above it.
  local step=math.max(16,high-bottom)
  while wet(high) do
   if high-top>8192 then return high end
   low=high high=high+step step=step*2
  end
 end
 while high-low>.125 do
  local middle=(low+high)*.5
  if wet(middle) then low=middle else high=middle end
 end
 return (low+high)*.5
end
-- What the player wants: whether characters get wet, how much of it the module tells the renderer (0 to 1;
-- 1 where the renderer has the strength of the look itself), seconds until they are dry. As made where RTX
-- Water is not there to be asked.
function W.Wetness()
 local water=RTXWater
 if not (istable(water) and isfunction(water.WetAmount) and isfunction(water.WetSeconds)) then return true,1,90 end
 local share=math.Clamp(tonumber(water.WetAmount()) or 1,0,1)
 return share>0,share,math.Clamp(tonumber(water.WetSeconds()) or 90,5,600)
end
-- Once for all characters: tells the module what has changed, and whether anybody wants to know of water.
local function ask(native,now)
 W.askAt=now+Interval
 local on,share,seconds=W.Wetness()
 if on~=W.on or share~=W.share or seconds~=W.seconds then
  if isfunction(native.WetSettings) then native.WetSettings(on,share,seconds) end
  W.on,W.share,W.seconds=on,share,seconds
 end
 local setting=GetConVar('mmdhl_secondary_buoyancy')
 W.wanted=setting~=nil and setting:GetBool() or on and isfunction(native.SetWet) and native.SetWet()==true
end
-- ent.MMDHLWaterLevel: the height last sent, false for "no water", nil when nothing was sent.
function mmdhl.UpdateSecondaryWater(ent,palette)
 local native=mmdhl.native
 if not isfunction(native.SetSecondaryWater) then return end
 local now=RealTime()
 if now>=(W.askAt or 0) then ask(native,now) end
 if not W.wanted then
  if ent.MMDHLWaterLevel~=nil then
   local instance=mmdhl.GetInstance(ent)
   -- (A binary module from before WetSettings: whoever is wet is dried by hand.)
   if not W.on and not isfunction(native.WetSettings) and isfunction(native.SetWet) then native.SetWet(instance,0) end
   if native.SetSecondaryWater(instance,nil) then ent.MMDHLWaterLevel=nil end
  end
  return
 end
 if (ent.MMDHLWaterAt or 0)>now then return end
 ent.MMDHLWaterAt=now+Interval
 -- palette: the bone-to-world matrices native_render.lua gathered this frame.
 local bottom,top=math.huge,-math.huge
 for i=1,#palette do local z=palette[i]:GetTranslation().z if z<bottom then bottom=z end if z>top then top=z end end
 if bottom>top then return end
 local center=ent:WorldSpaceCenter()
 -- A little above the highest bone: the top of the head.
 local level=W.Level(center.x,center.y,bottom,top+8,util.PointContents)
 local old=ent.MMDHLWaterLevel
 if level==nil then if old==false then return end
 elseif isnumber(old) and math.abs(level-old)<.25 then return end
 if native.SetSecondaryWater(mmdhl.GetInstance(ent),level) then ent.MMDHLWaterLevel=level or false end
end
-- Water that lands on somebody: kind 'splash', 'spray', 'drip' or 'rain'; where it comes from and how wide and
-- high it flies (of rain the way it falls); how much of it lands there, 0 to 1.
hook.Add('RTXWater_Touch','MMDHL.Wet',function(ent,kind,x,y,z,reach,top,amount)
 local native=mmdhl.native
 if W.on==false or not isfunction(native.WetTouch) or not mmdhl.IsMMD(ent) then return end
 local instance=mmdhl.GetInstance(ent)
 if instance and instance>0 then native.WetTouch(instance,kind,x,y,z,reach,top,amount) end
end)
