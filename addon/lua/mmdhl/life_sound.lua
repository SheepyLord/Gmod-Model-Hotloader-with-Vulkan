-- Bodies that are heard (ADR 0539): how a Model Hotloader character's body meets things (by the part of it, what it meets, how fast, skin or
-- cloth), slides over them, falls into water, and how it walks in heels or with bare feet. The method and the recordings come from
-- the author's own add-on EEER Body Impact Sounds, written anew here for these characters alone.
--
-- The server knows the contacts. It has one PhysicsCollide callback on each of these ragdolls (which also tells the life layer of a
-- hard landing), weighs what a tick brought and sends the few that count as one small message; it silences the game's own flesh thud
-- where one of them struck. Each player's game picks the take from the standalone Workshop recordings and plays it:
-- no file name travels, and who does not have the sounds hears none. A corpse that only one player's game has (the game's default for
-- a killed NPC) is weighed there in the same way. Without such a body there is no callback, hook or timer.
--
-- mmdhl.lifeVoices, at the end, is the voices' table that life_voice.lua asks.
mmdhl=mmdhl or {}
mmdhl.bodySound=mmdhl.bodySound or {}
local B=mmdhl.bodySound
local abs,floor,min,max,sqrt,clamp=math.abs,math.floor,math.min,math.max,math.sqrt,math.Clamp
B.NET_HIT,B.NET_SLIDE,B.NET_STEP,B.NET_SPLASH,B.NET_HERE='MMDHL.BodyHit','MMDHL.BodySlide','MMDHL.BodyStep','MMDHL.BodySplash','MMDHL.BodyHere'
B.MATERIALS={'concrete','tile','wood','metal','grate','glass','plastic','drywall','flesh','dirt','grass','gravel','sand','mud','water','snow','soft'}
B.MATERIAL_AT={} for i,m in ipairs(B.MATERIALS) do B.MATERIAL_AT[m]=i end
B.PARTS={'head','torso','arm','hand','leg','foot'}
-- A carrier's 18 bodies, in their order: what each is, and the limb it belongs to (a fall is heard once a limb).
B.PART={[0]=2,2,2,1,3,3,3,4,3,3,3,4,5,5,6,5,5,6}
B.LIMB={[0]=1,1,1,2,3,3,3,3,4,4,4,4,5,5,5,6,6,6}
B.THUD=70        -- units a second: the game's own flesh thud begins here
B.HEARD=90       -- ... and ours here
B.OWN=170        -- a limb against its own body
B.MEDIUM,B.HARD=170,330
local function setting(name,default)
 local Life=mmdhl.life
 if Life and Life.Number and Life.DEFAULTS and Life.DEFAULTS['mmdhl_life_'..name]~=nil then return Life.Number(name) end
 return default
end
-- What somebody chose before in the author's add-ons, for their carriers there: a voice (data/eeer_injury_voice) and skin or cloth
-- (data/eeer_body_impact). All sizes and copies of a character share their file's name: by it they are found, and of several the one that
-- was used last counts. Read once, when it is first asked for; those files are never written.
function B.Before(model)
 local all=B.before
 if not all then
  all={voice={},skin={},at={}} B.before=all
  local function each(path,take)
   local t=util.JSONToTable(file.Read(path,'DATA') or '')
   for name,v in pairs(istable(t) and t or {}) do
    local name=isstring(name) and name:lower():match('^models/mmd/%x+/([^/]+)%.mdl$')
    if name then take(name,v) end
   end
  end
  for _,path in ipairs({'eeer_injury_voice/assignments.json','eeer_injury_voice/overrides.json'}) do
   each(path,function(name,v)
    -- (What was chosen by hand has no time and wins.)
    local at=istable(v) and (tonumber(v.at) or 2^40) or nil
    if at and isstring(v.persona) and at>=(all.at[name] or 0) then all.voice[name],all.at[name]=v.persona,at end
   end)
  end
  each('eeer_body_impact/skin_models.json',function(name,v) if v=='bare' or v=='clothed' then all.skin[name]=v end end)
 end
 local name=isstring(model) and model:lower():match('([^/]+)%.mdl$')
 return name and all.voice[name] or nil,name and all.skin[name] or nil
end

-- What a surface is. The game's names and those of common add-ons; then a word in the name; then the kind the game gives it.
local SURFACES={
 concrete='concrete concrete_block rock boulder brick stone cavern_rock default asphalt player_control_clip no_decal friction_00 friction_10 friction_25',
 tile='tile porcelain pottery ice gmod_ice marble ceramic',
 wood='wood wood_lowdensity wood_box wood_crate wood_plank wood_solid wood_furniture wood_panel woodladder gm_ps_woodentire',
 metal='metal solidmetal metal_box metalpanel metal_bouncy slipperymetal metalvehicle metalvent combine_metal computer canister metal_barrel floating_metal_barrel metal_barrellight_hl metal_barrel_hl popcan paintcan weapon grenade gunship strider roller crowbar jalopy metal_seafloorcar gm_ps_metaltire phx_explosiveball phx_flakshell phx_ww2bomb gm_torpedo brass_bell_large brass_bell_medium brass_bell_small brass_bell_smallest frictionm_00 frictionm_10 frictionm_25',
 grate='metalgrate chainlink chain ladder',glass='glass glassbottle combine_glass',plastic='plastic plastic_box plastic_barrel plastic_barrel_buoyant plastic_barrel_verybuoyant item',
 drywall='plaster ceiling_tile',flesh='flesh bloodyflesh alienflesh armorflesh zombieflesh antlion hunter player watermelon',dirt='dirt floatingstandable',grass='grass foliage hay',
 gravel='gravel',sand='sand antlionsand quicksand',mud='mud slime slipperyslime',water='water wade puddle',snow='snow',
 soft='carpet cardboard paper papercup rubber rubbertire jeeptire jalopytire slidingrubbertire brakingrubbertire slidingrubbertire_front slidingrubbertire_rear slidingrubbertire_jalopyfront slidingrubbertire_jalopyrear phx_tire_normal phx_rubbertire phx_rubbertire2 gm_ps_soccerball',
}
local SILENT={default_silent=true,gmod_silent=true,gm_ps_egg=true}
local WORDS={'grate','grate','chainlink','grate','metal','metal','steel','metal','iron','metal','glass','glass','window','glass','wood','wood','plank','wood','tile','tile','marble','tile','ceramic','tile','porcelain','tile','concrete','concrete','asphalt','concrete',
 'rock','concrete','stone','concrete','brick','concrete','gravel','gravel','sand','sand','mud','mud','snow','snow','water','water','dirt','dirt','soil','dirt','grass','grass','foliage','grass','leaf','grass','flesh','flesh','plaster','drywall','drywall','drywall',
 'plastic','plastic','rubber','soft','carpet','soft','cloth','soft','fabric','soft','cardboard','soft','paper','soft','foam','soft','mattress','soft'}
local KINDS={[65]='flesh',[66]='flesh',[67]='concrete',[68]='dirt',[69]='plastic',[70]='flesh',[71]='grate',[72]='flesh',[73]='concrete',[74]='snow',[76]='plastic',[77]='metal',[78]='sand',[79]='grass',[80]='metal',[83]='water',[84]='tile',[85]='grass',[86]='metal',[87]='wood',[88]='concrete',[89]='glass',[90]='metal'}
local byName={} for material,names in pairs(SURFACES) do for name in names:gmatch('%S+') do byName[name]=material end end
function B.Surface(name,kind)
 name=string.lower(tostring(name or ''))
 if SILENT[name] then return nil end
 if byName[name] then return byName[name] end
 if name:sub(1,4)=='ice_' or name:sub(-4)=='_ice' then return 'tile' end
 if name~='' then for i=1,#WORDS,2 do if name:find(WORDS[i],1,true) then return WORDS[i+1] end end end
 return KINDS[tonumber(kind) or -1] or 'concrete'
end
-- By the number a contact carries: the material's place in B.MATERIALS, 0 for one that makes no sound, nil without a surface.
local known={}
function B.SurfaceAt(index)
 if not index or index<0 then return nil end
 local m=known[index]
 if m==nil then
  local name=util.GetSurfacePropName(index) or ''
  if name=='' then return nil end
  local data=util.GetSurfaceData and util.GetSurfaceData(index)
  m=B.MATERIAL_AT[B.Surface(name,data and data.material) or ''] or 0
  known[index]=m
 end
 return m
end
-- ... and by a look at the ground, where a contact does not say.
local look={mask=MASK_SOLID}
function B.Ground(from,to,filter)
 look.start,look.endpos,look.filter=from,to,filter
 local tr=util.TraceLine(look)
 if not tr or not tr.Hit then return nil end
 return B.MATERIAL_AT[B.Surface(util.GetSurfacePropName(tr.SurfaceProps or -1),tr.MatType) or ''] or 0,tr
end

local bodies={}      -- ragdoll -> its record
local row,turn={},0  -- the records in a row, for the sliding
B.bodies=bodies
B.count={contacts=0,sent=0,muted=0,slides=0,steps=0}
-- How a blow, a slide and a step go on from here: the server's half sends them, a player's game plays those of its own corpses.
local tell,tellSlide,tellStep
-- The sounds are there: else the game's own go on.
function B.Here() if B.here==nil then B.here=mmdhl.Sounds~=nil and mmdhl.Sounds.Lies and mmdhl.Sounds.Lies('bodies') or false end return B.here end
-- Whether falls, slides, steps and splashes are ours to make; the landings for the life layer and the game's speech do not ask this.
-- (A game that plays as a guest is told by the server when the setting changes: there it runs no callback. B.said is what it was told last.)
function B.Sounding() return B.Here() and (B.said==nil and setting('body_sounds',1)~=0 or B.said==true) end

-- Where our bodies struck in the last second, in turn: x, y, z, when. Two dozen places for each body, 64 at least.
B.PLACES=64
local places,placeAt,placedAt={},0,-10
for i=1,B.PLACES*4 do places[i]=-1e9 end
local function room(count)
 local want=min(1536,max(64,24*count))
 for i=B.PLACES*4+1,want*4 do places[i]=-1e9 end
 B.PLACES=max(B.PLACES,want)
end
local function mark(at,now)
 placeAt=placeAt%B.PLACES+1
 local p=(placeAt-1)*4
 places[p+1],places[p+2],places[p+3],places[p+4],placedAt=at.x,at.y,at.z,now,now
end
-- The game puts its thud where the body was that struck, one to three ticks later.
function B.StruckAt(at)
 local now=CurTime()
 if now-placedAt>1 then return false end
 local x,y,z,p=at.x,at.y,at.z,placeAt
 for _=1,B.PLACES do
  local q=(p-1)*4
  if now-places[q+4]>1 then return false end  -- (those before it are older still)
  if (x-places[q+1])^2+(y-places[q+2])^2+(z-places[q+3])^2<=1 then return true end
  p=p>1 and p-1 or B.PLACES
 end
 return false
end

-- What a tick brought ------------------------------------------------------------------------------------------------------
-- A contact's six numbers and things lie one after another in its body's list, used again every tick: body, speed, where, what
-- was met, its surface, against herself.
local STRIDE,MOST=6,16
local struck,strucks={},0
local flush,tread,tap
local function indexOf(st,phys)
 local index=phys.GetIndex and phys:GetIndex() or -1
 if index<0 then for i=0,17 do if st.phys[i]==phys then return i end end end
 return index
end
local function contact(ent,data)
 local v=data.Speed
 if v<B.THUD then                 -- nearly all of them end here
  if v>=B.TREAD and B.sounds then
   local st=bodies[ent]
   if st then if st.driven then tread(st,data) elseif v>=B.TAP then tap(st,data,v) end end
  end
  return
 end
 local st=bodies[ent] if not st then return end
 local ours=data.PhysObject
 if B.sounds then mark(ours:GetPos(),CurTime()) end
 if v<B.HEARD then return end
 local normal,own,other=data.HitNormal,data.OurOldVelocity,data.HitEntity
 local into=own:Dot(normal)
 local world=not IsValid(other)
 if not world and other~=ent then into=into-data.TheirOldVelocity:Dot(normal) end
 into=abs(into)
 if other==ent then if v<B.OWN then return end
 elseif into>=B.HEARD then
  local Life=mmdhl.life
  if Life and Life.Impact then Life.Impact(ent,ours,into,other) end
 end
 if not B.sounds then return end
 -- What glances off is heard too, a quarter as loud as what strikes.
 local speed=other==ent and v or into+.25*sqrt(max(0,own:LengthSqr()-into*into))
 if speed<B.HEARD then return end
 local n=st.n if n>=MOST then return end
 local index=indexOf(st,ours)
 if index<0 or index>17 then return end
 local q,l=n*STRIDE,st.list
 l[q+1],l[q+2],l[q+3],l[q+4],l[q+5],l[q+6]=index,speed,data.HitPos,other,data.TheirSurfaceProps,other==ent
 st.n=n+1
 if n==0 then
  strucks=strucks+1 struck[strucks]=st
  if strucks==1 then timer.Simple(0,flush) end
 end
end
B.Contact=contact
-- Somebody lies there and a hand slides off her side and drops, a heel comes down: far under a fall, and heard close by only. Hands,
-- arms and feet; one in B.TAPS seconds a body, looked at five times a second at most. (The game is silent there.)
B.TAP,B.TAPS,B.TAP_NEAR=45,.8,260
tap=function(st,data,v)
 local now=CurTime()
 if now<(st.tapAt or 0) or now-st.fellAt<.5 then return end
 st.tapAt=now+.2
 local other=data.HitEntity
 if other==st.ent then return end
 local index=indexOf(st,data.PhysObject)
 local part=B.PART[index] if part~=3 and part~=4 and part~=6 then return end
 local pos=data.HitPos
 if not B.EarWithin(pos,B.TAP_NEAR) or st.n>=MOST then return end
 st.tapAt=now+B.TAPS
 local q,l,n=st.n*STRIDE,st.list,st.n
 l[q+1],l[q+2],l[q+3],l[q+4],l[q+5],l[q+6]=index,v,pos,other,data.TheirSurfaceProps,false
 st.n=n+1
 if n==0 then strucks=strucks+1 struck[strucks]=st if strucks==1 then timer.Simple(0,flush) end end
end
-- What was met: the material's place, how loud against dry land (0 for silence), and whether it is under water.
local up=Vector(0,0,18)
local function met(ent,pos,other,surface)
 if bit.band(util.PointContents(pos),CONTENTS_WATER)~=0 then
  -- Into the shallows it splashes; well under the surface it is a dull bump.
  if bit.band(util.PointContents(pos+up),CONTENTS_WATER)==0 then return B.MATERIAL_AT.water,false end
  return B.MATERIAL_AT.soft,true
 end
 local valid=IsValid(other)
 if valid and (other:IsPlayer() or other:IsNPC() or other:IsNextBot()) then return B.MATERIAL_AT.flesh,false end
 local m=B.SurfaceAt(surface)
 if m==nil and not valid then m=B.Ground(pos+up*.4,pos-up*.4,ent) end
 -- (Another ragdoll: most models leave their surface at the default.)
 if valid and other:IsRagdoll() and (m==nil or m==B.MATERIAL_AT.concrete) then m=B.MATERIAL_AT.flesh end
 return m or B.MATERIAL_AT.concrete,false
end
B.Met=met
B.WEIGHT={.9,1,.65,.5,.85,.6}  -- by part: who is heard first of what landed together
B.AGAIN,B.BETWEEN=.1,.03       -- seconds: the same body again; anything of hers again, unless it is half as hard again
B.MOST_AT_ONCE=3
local chosen,used={},{}
flush=function()
 -- (Counted anew at once: were anything here to fail, the next tick begins again.)
 local now,all=CurTime(),strucks strucks=0
 for s=1,all do
  local st=struck[s] struck[s]=nil
  local l,n=st.list,st.n st.n=0
  if IsValid(st.ent) and bodies[st.ent]==st then
   local count=0
   for i=1,6 do used[i]=false end
   while count<B.MOST_AT_ONCE do
    local best,bestAt=0,nil
    for i=0,n-1 do
     local q=i*STRIDE local index=l[q+1]
     if index and not used[B.LIMB[index]] and now>=(st.nextOf[index] or 0) then
      local w=l[q+2]*B.WEIGHT[B.PART[index]]
      if w>best then best,bestAt=w,q end
     end
    end
    if not bestAt then break end
    local index,speed=l[bestAt+1],l[bestAt+2]
    used[B.LIMB[index]]=true
    if count==0 and now<st.nextAny and speed<st.last*1.5 then break end
    local m,under
    if l[bestAt+6] then m,under=B.MATERIAL_AT.flesh,false else m,under=met(st.ent,l[bestAt+3],l[bestAt+4],l[bestAt+5]) end
    if m>0 then
     if count==0 then st.nextAny,st.last=now+B.BETWEEN,speed end
     if speed>=B.THUD then st.fellAt=now end
     st.nextOf[index]=now+B.AGAIN
     count=count+1
     local c=chosen[count] or {} chosen[count]=c
     c.index,c.speed,c.pos,c.material,c.own,c.under=index,speed,l[bestAt+3],m,l[bestAt+6],under
    end
   end
   for i=1,n*STRIDE do l[i]=nil end
   if count>0 then
    B.count.contacts=B.count.contacts+n B.count.sent=B.count.sent+count
    tell(st.ent,count,chosen)
    for i=1,count do chosen[i].pos=nil end
   end
  else for i=1,n*STRIDE do l[i]=nil end end
 end
end

-- Sliding ------------------------------------------------------------------------------------------------------------------
-- Eight times a second for each body that moves near somebody, a few bodies a turn: the parts that slide (B.SLIDERS from the heaviest
-- on, until B.SLIDING of them do), what they lie on with how much of their weight, and the loudest of it as one loop.
B.SLIDE_FROM,B.SLIDE_FULL=28,240    -- units a second
B.SLIDE_NEAR=1500
B.SLIDERS={0,2,12,15,13,16,7,11,3,14,17}  -- hips, chest, thighs, shins, hands, head, feet
B.SLIDING=4
local EVERY,TURNS=.025,5
local power,fastest={},{}
local ears,earsAt,earCount={},-1,0
local function listeners(now)
 if now<earsAt then return end
 earsAt,earCount=now+.4,0
 if CLIENT then earCount=1 ears[1]=EyePos() B.sounds=B.Audible() return end
 for _,ply in ipairs(player.GetHumans()) do earCount=earCount+1 ears[earCount]=ply:EyePos() end
end
local function near(pos,within)
 within=within or B.SLIDE_NEAR
 for i=1,earCount do if ears[i]:DistToSqr(pos)<within*within then return true end end
 return false
end
function B.EarWithin(pos,within) listeners(CurTime()) return near(pos,within) end
-- loud: 0 to 1. It travels as its root, so that the low end keeps its steps.
local function slides(st,material,loud,speed,now)
 -- (What is heard goes on until it is all but gone; what nobody would hear does not begin. Close by a heel is heard that pushes over the floor.)
 if loud<((st.slide or 0)==0 and .3 or .2)*(st.close and .17 or 1) then loud=0 end
 local strength=clamp(floor(sqrt(loud)*31+.5),0,31) speed=clamp(floor(speed/16),0,31)
 if strength==0 then material=0 end
 if material==0 and (st.slide or 0)==0 then return end
 -- What has not changed is said again now and then: a loop that hears nothing goes quiet by itself.
 if material==st.slide and abs(strength-st.slideStrength)<2 and abs(speed-st.slideSpeed)<3 and now<st.slideAt then return end
 st.slide,st.slideStrength,st.slideSpeed,st.slideAt=material,strength,speed,now+.28
 B.count.slides=B.count.slides+1
 tellSlide(st.ent,material,strength,speed)
end
local gravity=600
-- What all of her weighs, looked at again every five seconds (a player may make her heavier).
local function weighs(st,now)
 if now>=(st.weighedAt or 0) then
  local all=0 for i=0,17 do local ph=st.phys[i] if IsValid(ph) then all=all+ph:GetMass() end end
  st.weight,st.weighedAt=max(all,1),now+5
 end
 return st.weight
end
local function slide(st,now)
 local hips=st.phys[0]
 if not B.sounds or not IsValid(hips) or hips:IsAsleep() or not near(hips:GetPos()) then slides(st,0,0,0,now) return end
 for m in pairs(power) do power[m],fastest[m]=nil,nil end
 st.close=near(hips:GetPos(),B.TAP_NEAR)
 local from=B.SLIDE_FROM*(st.close and .5 or 1)
 local least=(from*.5)^2
 local loudest,loud,found,lies=0,0,0,0
 for k=1,#B.SLIDERS do
  if found>=B.SLIDING then break end
  local i=B.SLIDERS[k] local ph=st.phys[i]
  if IsValid(ph) and ph:GetVelocity():LengthSqr()>=least then
   local mass,slid=ph:GetMass(),false
   for _,c in ipairs(ph:GetFrictionSnapshot() or {}) do
    local other=c.Other local valid=IsValid(other)
    local ent=valid and other:GetEntity() or nil
    local point,normal=c.ContactPoint,c.Normal
    if ent~=st.ent and point and normal then
     local vel=ph:GetVelocityAtPoint(point)
     if valid and other:IsMoveable() then vel=vel-other:GetVelocityAtPoint(point) end
     local into=vel:Dot(normal)
     local speed=sqrt(max(0,vel:LengthSqr()-into*into))
     -- (NormalForce: a part that lies on the floor reports about its own weight; 0 barely touches.)
     local force=tonumber(c.NormalForce)
     local load=force and min(force/max(mass*gravity,1e-3),3) or 1
     if speed>=from and load>=.05 then
      local m,under=met(st.ent,point,ent,c.MaterialOther)
      if m>0 and not under then
       local p=(power[m] or 0)+mass*load*speed lies=lies+mass*load
       power[m],fastest[m]=p,max(fastest[m] or 0,speed)
       slid=true
       if p>loud then loudest,loud=m,p end
      end
     end
    end
   end
   if slid then found=found+1 end
  end
 end
 if loudest==0 then slides(st,0,0,0,now) return end
 local all=0 for _,p in pairs(power) do all=all+p end
 slides(st,loudest,B.SlideLoud(lies/weighs(st,now),all/lies),fastest[loudest],now)
end
-- How loud, 0 to 1: by how much of her slides (two fifths of her weight is a body that is dragged; an arm or a heel alone is far under it) and
-- by how fast (flattened: a slow drag is some 9 dB under a fast one, not 19).
function B.SlideLoud(share,speed) return min(1,share/.42)^.65*min(1,speed/B.SLIDE_FULL)^.5 end
local function sliding()
 local n=#row if n==0 then return end
 local now=CurTime()
 listeners(now)
 gravity=max(1,abs(physenv.GetGravity().z))
 for _=1,math.ceil(n/TURNS) do
  turn=turn%n+1
  local st=row[turn]
  -- (A few bodies have their turn sooner than they need it.)
  if st and now>=st.lookAt and IsValid(st.ent) then st.lookAt=now+EVERY*TURNS-.005 slide(st,now) if st.look then st.look(st,now) end end
 end
end

-- Steps ------------------------------------------------------------------------------------------------------------------------
-- An NPC's own steps the game makes on each computer (below, in the client's half). A body that the active ragdolls' engine moves has none:
-- where one of its feet is set down, that is told.
B.TREAD,B.TREADS=22,.28   -- units a second; seconds between two steps of a foot
function tread(st,data)
 local index=indexOf(st,data.PhysObject)
 if index~=14 and index~=17 or data.HitEntity==st.ent then return end
 local now=CurTime()
 if now<(st.nextTread[index] or 0) or abs(data.HitNormal.z)<.6 then return end
 local m=B.SurfaceAt(data.TheirSurfaceProps) if not m or m==0 then return end
 st.nextTread[index]=now+B.TREADS
 B.count.steps=B.count.steps+1
 tellStep(st.ent,m,clamp((data.Speed-B.TREAD)/70,0,1),data.HitPos)
end


-- The game's own sounds, by their names (the answer for a name is kept).
local kinds,kindCount={},0
local function kindOf(name)
 local n=string.lower(name)
 if n:find('physics/',1,true) then
  if n:find('physics/body/body_medium_',1,true) or n:find('physics/flesh/flesh_',1,true) then
   if n:find('scrape',1,true) then return 'scrape' elseif n:find('impact',1,true) and not n:find('bullet',1,true) then return 'thud' end
  end
 elseif n:find('vo/npc/',1,true) or (n:find('npc/combine_soldier/',1,true) or n:find('npc/metropolice/',1,true)) and not n:find('gear',1,true) then return 'speech' end
 return false
end
local function kindFor(name)
 local kind=kinds[name]
 if kind==nil then
  if kindCount>=2048 then for k in pairs(kinds) do kinds[k]=nil end kindCount=0 end
  kind=kindOf(name) kinds[name]=kind kindCount=kindCount+1
 end
 return kind
end
-- Whether a thud or a scrape of the game's is one of our bodies'. Its flesh thud comes from the world, not from the ragdoll, at the place
-- its body had when it struck; only its scrape names her. (A flesh sound that names her is somebody's own: a kick, a punch.)
local function ours(d,kind)
 if IsValid(d.Entity) then return kind=='scrape' and bodies[d.Entity]~=nil end
 return kind=='thud' and d.Pos~=nil and B.StruckAt(d.Pos)
end

-- A body comes and goes: its record, its callback, its place in the row. True when it is one of ours, with a carrier's 18 bodies.
local function track(ent,who)
 if ent:GetPhysicsObjectCount()~=18 then return false end
 local st=bodies[ent]
 if st then st.driven=who.driven return true end
 st={ent=ent,driven=who.driven,phys={},list={},n=0,nextOf={},nextTread={},nextAny=0,last=0,fellAt=-1,slide=0,slideStrength=0,slideSpeed=0,slideAt=0,lookAt=0}
 for i=0,17 do st.phys[i]=ent:GetPhysicsObjectNum(i) end
 bodies[ent]=st row[#row+1]=st
 room(#row)
 st.callback=ent:AddCallback('PhysicsCollide',contact)
 return true
end
local function untrack(ent)
 local st=bodies[ent] if not st then return end
 bodies[ent]=nil
 if IsValid(ent) and st.callback then ent:RemoveCallback('PhysicsCollide',st.callback) end
 for i=#row,1,-1 do if row[i]==st then table.remove(row,i) end end
end
local function watchSlides(on)
 if not on then timer.Remove('MMDHL.BodySlide') elseif not timer.Exists('MMDHL.BodySlide') then timer.Create('MMDHL.BodySlide',EVERY,0,sliding) end
end

if SERVER then
 for _,name in ipairs({B.NET_HIT,B.NET_SLIDE,B.NET_STEP,B.NET_SPLASH,B.NET_HERE}) do util.AddNetworkString(name) end
 local actors={}      -- every NPC that is one of ours, also one that a body stands in for
 function tell(ent,count,chosen)
  net.Start(B.NET_HIT,true)
  net.WriteUInt(ent:EntIndex(),13) net.WriteUInt(count,2)
  for i=1,count do
   local c=chosen[i]
   net.WriteUInt(c.index,5) net.WriteUInt(c.material,5) net.WriteUInt(min(511,floor(c.speed/4)),9) net.WriteBool(c.own) net.WriteBool(c.under) net.WriteVector(c.pos)
  end
  net.SendPAS(ent:GetPos())
 end
 function tellSlide(ent,material,strength,speed)
  net.Start(B.NET_SLIDE,true)
  net.WriteUInt(ent:EntIndex(),13) net.WriteUInt(material,5) net.WriteUInt(strength,5) net.WriteUInt(speed,5)
  net.SendPAS(ent:GetPos())
 end
 function tellStep(ent,material,strength,at)
  net.Start(B.NET_STEP,true)
  net.WriteUInt(ent:EntIndex(),13) net.WriteUInt(material,5) net.WriteUInt(floor(strength*15+.5),4) net.WriteVector(at)
  net.SendPAS(at)
 end

 -- The game's own sounds --------------------------------------------------------------------------------------------------------
 -- The thud of a body of ours, and what a citizen or soldier of the game would say, cry and die with in her place while she has a voice
 -- of her own; the life layer hears that a line was said and answers in her way. A citizen's lines are files; what a soldier says, and its
 -- pain and death, are sentences: the hook gets those as 'invalid.wav' with a number and their name beside it.
 -- A guest who has not got the sounds (no RTX package) would hear nothing where the game's are silenced. So they stay for all as long as
 -- such a one plays here; each game that has the sounds says so once.
 local has=setmetatable({},{__mode='k'})
 local everybody,askedAt=true,-1
 net.Receive(B.NET_HERE,function(_,ply) if IsValid(ply) then has[ply]=true askedAt=-1 end end)
 function B.Everybody()
  if game.SinglePlayer() then return true end
  local now=CurTime()
  if now<askedAt then return everybody end
  everybody,askedAt=true,now+1
  for _,ply in ipairs(player.GetHumans()) do if not has[ply] and not ply:IsListenServerHost() then everybody=false break end end
  return everybody
 end
 -- Whether the life layer gives this one a voice of her own ('none' was chosen: then the game's lines stay).
 function B.Speaks(ent)
  local Life=mmdhl.life
  if not Life or Life.active~=true or #mmdhl.lifeVoices.List()==0 then return false end
  if not Life.Person then return true end
  -- (Somebody the layer does not know, or who has no voice, keeps the game's.)
  local p=Life.Person(ent)
  return p~=nil and p.voice~=nil and p.voice~='none'
 end
 local function emitted(d)
  local name=d.SoundName if not name then return end
  local kind=kindFor(name)
  local sentence=not kind and (tonumber(d.SentenceIndex) or -1)>=0
  if not kind and not sentence then return end
  local ent=d.Entity
  if sentence or kind=='speech' then
   if not IsValid(ent) or not actors[ent] or not B.Speaks(ent) or not B.Everybody() then return end
   local Life=mmdhl.life
   if Life.Line then Life.Line(ent,sentence and 'sentence' or name) end
   return false
  end
  if B.sounds and ours(d,kind) and B.Everybody() then B.count.muted=B.count.muted+1 return false end
 end

 -- Into the water -------------------------------------------------------------------------------------------------------------------
 -- The game lets a ragdoll fall into water without a sound. It says when the water rises on an entity; how fast she came is what
 -- her hips do then. (A game whose RTX Water hears each limb by itself leaves it out: B.Splash on the client.)
 local function wet(ent,old,new)
  local st=bodies[ent]
  if not st or old~=0 or new==0 then return end
  local hips=st.phys[0] if not IsValid(hips) then return end
  local now,v=CurTime(),hips:GetVelocity()
  if v.z>-60 or now<(st.splashAt or 0) then return end
  st.splashAt=now+.4
  -- The surface: from above her down to the first water.
  local at=hips:GetPos()
  look.mask,look.start,look.endpos,look.filter=MASK_WATER,at+Vector(0,0,96),at-Vector(0,0,48),ent
  local tr=util.TraceLine(look) look.mask=MASK_SOLID
  if tr and tr.Hit and not tr.StartSolid then at=tr.HitPos end
  net.Start(B.NET_SPLASH,true)
  net.WriteUInt(ent:EntIndex(),13) net.WriteUInt(min(255,floor(-v.z/5)),8) net.WriteVector(at)
  net.SendPAS(at)
 end

 -- Who is here --------------------------------------------------------------------------------------------------------------------
 local function hang()
  local any=next(bodies)~=nil
  if any or next(actors)~=nil then hook.Add('EntityEmitSound','MMDHL.BodySound',emitted) else hook.Remove('EntityEmitSound','MMDHL.BodySound') end
  local sounds=any and B.sounds
  if sounds then hook.Add('OnEntityWaterLevelChanged','MMDHL.BodySound',wet) else hook.Remove('OnEntityWaterLevelChanged','MMDHL.BodySound') end
  watchSlides(sounds)
 end
 local function drop(ent) untrack(ent) actors[ent]=nil end
 local function take(ent,who)
  if not B.on or not IsValid(ent) then return end
  local kind=who.kind
  if (kind=='ragdoll' or kind=='corpse' or kind=='body') and not who.hidden and ent:GetClass()=='prop_ragdoll' then track(ent,who)
  elseif kind=='npc' then actors[ent]=true
  else drop(ent) end
 end
 -- With the life layer the bodies are watched whatever is heard of them: she feels a landing, and the game's lines are not hers. The
 -- setting, or a missing archive, ends the sounds alone.
 function B.Wanted()
  local Life=mmdhl.life
  if Life then return Life.active~=false end
  return B.Sounding()
 end
 -- Begins or ends by the settings; whoever is here already is taken along.
 function B.Refresh()
  local on,sounds=B.Wanted(),B.Sounding()
  if on==(B.on==true) and sounds==(B.sounds==true) then return end
  local was=B.on==true
  if B.sounds~=nil and sounds~=B.sounds then net.Start(B.NET_HERE) net.WriteBool(sounds) net.Broadcast() end
  B.on,B.sounds=on,sounds
  if on and not was then for ent,who in pairs(mmdhl.Characters and mmdhl.Characters() or {}) do take(ent,who) end
  elseif was and not on then for ent in pairs(bodies) do drop(ent) end for ent in pairs(actors) do drop(ent) end end
  hang()
 end
 hook.Add('MMDHLCharacterAppeared','MMDHL.BodySound',function(ent,who) B.Refresh() take(ent,who) hang() end)
 hook.Add('MMDHLCharacterChanged','MMDHL.BodySound',function(ent,who) take(ent,who) hang() end)
 hook.Add('MMDHLCharacterGone','MMDHL.BodySound',function(ent) drop(ent) hang() end)
 cvars.AddChangeCallback('mmdhl_life_body_sounds',function() timer.Simple(0,B.Refresh) end,'MMDHL.BodySound')
 local Life=mmdhl.life
 if Life then
  Life.ImpactsComeFrom='sound'
  if Life.parts then Life.parts[#Life.parts+1]={on=function() B.Refresh() end,off=function() B.Refresh() end} end
 end
end

if CLIENT then
 hook.Add('InitPostEntity','MMDHL.BodySound',function()
  hook.Remove('InitPostEntity','MMDHL.BodySound')
  -- (A server without the Hotloader does not know the name.)
  if mmdhl.Sounds and mmdhl.Sounds.Open and mmdhl.Sounds.Open('bodies') and util.NetworkStringToID(B.NET_HERE)~=0 then net.Start(B.NET_HERE) net.SendToServer() end
 end)
 -- How loud each part is heard: its level in dB (how far), and what a hard landing of it weighs.
 B.LEVEL={76,78,73,69,75,72}
 B.TAKES={3,2,2}      -- of each part and ground: light, middle, hard
 local last={}
 local function sounds() return mmdhl.Sounds and mmdhl.Sounds.Open and mmdhl.Sounds.Open('bodies') and mmdhl.Sounds or nil end
 function B.Volume() return clamp(setting('body_volume',100)/100,0,1.5) end
 -- Skin or cloth of a part (head and hands are always bare in the recordings), by the character's own choice.
 function B.Bare(ent,part)
  if part==1 or part==4 then return false end
  return IsValid(ent) and B.SkinOf(ent)=='bare'
 end
 -- How loud a blow is, against its own recording: rises fast from the first touch and flattens towards a great fall. Set in the engine's
 -- own mix beside the game's thuds: a fall from the height of a room is as loud as theirs, a slip softer.
 function B.Loud(speed) return clamp(1-math.exp(-(speed/220)^1.3),.1,.95) end
 -- Under a landing of the heavy parts lies a low push of its own (the clips hold what the ground answers, this the weight): by the
 -- speed, and by the floor: stone answers short, earth dull, boards ring. One a landing: another only after B.PUSH seconds, or for a blow
 -- half as hard again.
 B.WEIGHTY={.45,1,0,0,.8,.8}
 B.FLOOR={concrete='hard',tile='hard',metal='hard',grate='hard',glass='hard',wood='hollow',plastic='hollow',drywall='hollow'}
 B.FLOORS={hard=.8,hollow=1,soft=.4}
 B.PUSH=.25
 local pushes=setmetatable({},{__mode='k'})
 local function push(S,index,ground,speed,part,pos)
  local weight=clamp((speed-90)/310,0,1)*part
  if weight<=0 then return end
  local now,p=RealTime(),pushes[index] if not p then p={at=-1,weight=0} pushes[index]=p end
  if now-p.at<B.PUSH and now>=p.at and weight<p.weight*1.5 then return end
  p.at,p.weight=now,weight
  local floor=B.FLOOR[ground] or 'soft'
  S.Play('body.weight_'..floor,pos,weight,nil,B.FLOORS[floor]*B.Volume())
 end
 -- What meets water RTX Water hears by itself, limb by limb, while it is on.
 local function waterSpeaks() local W=RTXWater and RTXWater.Sounds return W~=nil and (W.On==nil or W.On()==true) end
 -- (The first play of a clip reads it from the disk, up to a millisecond: two of them in a frame, then one that was heard before.)
 B.FRESH=2
 local known,strokes,fresh,freshAt={},{},0,-1
 function B.Hit(ent,index,material,speed,own,under,pos,first,entity)
  local S=sounds() if not S then return end
  local part=B.PART[index] local ground=B.MATERIALS[material] if not part or not ground then return end
  -- A small movement was audible to someone here. Check this particular listener, too.
  local tap=speed<B.THUD
  if tap and EyePos():DistToSqr(pos)>B.TAP_NEAR*B.TAP_NEAR then return end
  if ground=='water' and waterSpeaks() then return end
  local tier=speed>=B.HARD and 3 or speed>=B.MEDIUM and 2 or 1
  local key=(material*8+part)*4+tier
  local n=B.TAKES[tier] local take=math.random(n)
  if n>1 and take==last[key] then take=take%n+1 end
  local clips=string.format('mmdhl_vanilla/b/%s/%s/%s_%s_%%02d.wav',B.Bare(ent,part) and 'b' or 'c',ground,B.PARTS[part],tier==3 and 'hard' or tier==2 and 'medium' or 'soft')
  -- (The first two times: the takes the engine has been handed ahead.)
  local times=strokes[key] or 0 strokes[key]=times+1
  if times<2 and S.Known then for i=1,n do if i~=last[key] and S.Known(string.format(clips,i)) then take=i break end end end
  local path=string.format(clips,take)
  if not known[path] and S.Known and S.Known(path) then known[path]=true end
  local frame=FrameNumber() if frame~=freshAt then freshAt,fresh=frame,0 end
  if not known[path] and fresh>=B.FRESH then
   path=nil for i=1,n do if known[string.format(clips,i)] then take=i path=string.format(clips,i) break end end
   if not path then return end
  end
  last[key]=take
  local volume=B.Loud(speed)*B.Volume()
  if own then volume=volume*.5 end
  if under then volume=volume*.7 end
  local level,pitch=B.LEVEL[part]+(speed>600 and 4 or 0),(under and 84 or 100)+math.random(-4,4)
  if tap then
   -- A hand settling is light, a heel a little lower. Neither gets the weight under a fall.
   volume=volume*(.6+.4*clamp((speed-B.TAP)/(B.THUD-B.TAP),0,1))
   level,pitch=level-4,pitch+(part==4 and 4 or part==6 and -3 or 0)
  end
  local heard=S.Emit(path,pos,level,volume,pitch,CHAN_AUTO,under and S.DULL or 0)
  if heard and not known[path] then known[path]=true fresh=fresh+1 end
  if first and heard and not own and not under then push(S,entity or 0,ground,speed,B.WEIGHTY[part],pos) end
 end
 net.Receive(B.NET_HIT,function()
  local entity=net.ReadUInt(13) local ent=Entity(entity)
  for i=1,net.ReadUInt(2) do
   local index,material,speed,own,under,pos=net.ReadUInt(5),net.ReadUInt(5),net.ReadUInt(9)*4,net.ReadBool(),net.ReadBool(),net.ReadVector()
   B.Hit(ent,index,material,speed,own,under,pos,i==1,entity)
  end
 end)
 -- Sliding: one loop a body. It follows what is said (loud: 0 to 1), changes with the ground, goes quiet at a stop and ends by itself when
 -- nothing more is said (mmdhl.Sounds.FORGOTTEN).
 local loops=setmetatable({},{__mode='k'})
 function B.Slide(ent,material,loud,speed)
  if not IsValid(ent) then return end
  local l=loops[ent]
  if l and l.loop.gone then l=nil loops[ent]=nil end
  local ground=B.MATERIALS[material]
  if not ground or ground=='water' and waterSpeaks() then if l then l.loop:Set(0,l.loop.pitch,.2) end return end
  local S=sounds() if not S then return end
  if l and l.material~=material then l.loop:Stop(.15) l=nil loops[ent]=nil end
  if not l then
   local loop=S.Loop('slide.'..(B.Bare(ent,2) and 'b' or 'c')..'.'..ground,ent) if not loop then return end
   l={loop=loop,material=material} loops[ent]=l
  end
  l.loop:Set(loud*B.Volume(),90+22*min(speed/240,1.2),.12)
 end
 net.Receive(B.NET_SLIDE,function()
  local ent,material,loud,speed=Entity(net.ReadUInt(13)),net.ReadUInt(5),(net.ReadUInt(5)/31)^2,net.ReadUInt(5)*16
  B.Slide(ent,material,loud,speed)
 end)
 -- Into the water: the body, and a moment later what it threw up comes down again.
 function B.Splash(speed,at)
  if waterSpeaks() or not mmdhl.Sounds or not mmdhl.Sounds.Play then return end
  local strength=clamp((speed-60)/640,0,1)
  if mmdhl.Sounds.Play('water.body',at,strength,nil,B.Volume()) and strength>.15 then timer.Simple(.35+.3*strength,function() mmdhl.Sounds.Play('water.fallback',at,strength,nil,B.Volume()) end) end
 end
 net.Receive(B.NET_SPLASH,function() net.ReadUInt(13) local speed=net.ReadUInt(8)*5 B.Splash(speed,net.ReadVector()) end)
 -- Steps. The game makes an NPC's on each computer, by the ground, in stout shoes. Of somebody in heels or with bare feet they are
 -- exchanged here; the hook is there only while such a one is.
 local GROUNDS={concrete='concrete',tile='tile',wood='wood',woodpanel='wood',metal='metal',duct='metal',ladder='metal',metalgrate='grate',chainlink='grate',dirt='dirt',grass='grass',gravel='gravel',sand='sand',mud='mud',snow='snow',slosh='water',wade='water',rubber='soft'}
 local shod={}
 local grounds,groundCount={},0
 local function trodden(ent,ground,strength,at)
  local S=mmdhl.Sounds if not S or not S.Play then return nil end
  local name='step.'..(shod[ent] or B.Shoes(ent))..'.'..ground
  if not S.Has(name) then return nil end
  S.Play(name,at,strength,nil,B.Volume())
  return true
 end
 local function stepped(d)
  local name=d.SoundName
  local ground=grounds[name]
  if ground==nil then
   if groundCount>=2048 then for k in pairs(grounds) do grounds[k]=nil end groundCount=0 end
   local word=isstring(name) and name:lower():match('footsteps/(%a+)%d*%.wav$')
   ground=word and GROUNDS[word] or false grounds[name or '']=ground groundCount=groundCount+1
  end
  if not ground then return end
  local ent=d.Entity
  if not IsValid(ent) or not shod[ent] or B.Volume()<=0 then return end
  if trodden(ent,ground,clamp((ent:GetVelocity():Length()-50)/190,0,1),ent) then return false end
 end
 net.Receive(B.NET_STEP,function()
  local ent,material,strength,pos=Entity(net.ReadUInt(13)),net.ReadUInt(5),net.ReadUInt(4)/15,net.ReadVector()
  local ground=B.MATERIALS[material] if not ground then return end
  if not trodden(ent,ground,strength,pos) and mmdhl.Sounds and mmdhl.Sounds.Play then mmdhl.Sounds.Play('step.shoe.'..ground,pos,strength,nil,B.Volume()) end
 end)
 -- Corpses whose fall is this game's own affair. By the game's default a killed NPC leaves its body on each player's computer alone (its
 -- index is below zero), and a dead player's body, known to all, is moved by each game for itself. What such a one strikes is weighed here
 -- as the server weighs the others', and is heard at once; the thud, which the game makes here too, is silenced. Nobody else hears it from
 -- us: each player's game has its own.
 function tell(ent,count,chosen)
  for i=1,count do local c=chosen[i] B.Hit(ent,c.index,c.material,c.speed,c.own,c.under,c.pos,i==1,ent) end
 end
 function tellSlide(ent,material,strength,speed) B.Slide(ent,material,(strength/31)^2,speed*16) end
 function tellStep() end
 -- Into the water: nobody tells of it here, so it is looked at with the sliding, by the speed it had the time before.
 local function wet(st,now)
  local hips,level=st.phys[0],st.ent:WaterLevel() if not IsValid(hips) then return end
  if level>0 and st.level==0 and (st.fall or 0)>60 and now>=(st.splashAt or 0) then st.splashAt=now+.4 B.Splash(min(1275,st.fall),hips:GetPos()) end
  st.level,st.fall=level,-hips:GetVelocity().z
 end
 local function emitted(d)
  if next(shod)~=nil and stepped(d)==false then return false end
  if not B.sounds or next(bodies)==nil then return end
  local name=d.SoundName local kind=name and kindFor(name)
  if (kind=='thud' or kind=='scrape') and ours(d,kind) then B.count.muted=B.count.muted+1 return false end
 end
 local function hang()
  local corpses=next(bodies)~=nil
  watchSlides(corpses)
  if corpses or next(shod)~=nil then hook.Add('EntityEmitSound','MMDHL.BodySound',emitted) else hook.Remove('EntityEmitSound','MMDHL.BodySound') end
 end
 -- (Asked when one comes and, while one lies there, every 0.4 seconds with where the ear is.)
 function B.Audible() local Life=mmdhl.life return B.Sounding() and not (Life and Life.active==false) and sounds()~=nil end
 -- What is heard first of most falls is handed over to the engine ahead (mmdhl.Sounds.Ready): both feet at once on the ground under her (two takes,
 -- light, middle and hard), and the push that lies under a landing there. Once a ground.
 local under={}
 function B.Ahead(ent)
  local S=mmdhl.Sounds if not S or not S.Ready then return end
  local at=ent:GetPos() local ground=B.MATERIALS[B.Ground(at+up*2,at-up*8,ent) or 0]
  local skin=B.Bare(ent,2) and 'b' or 'c'
  if not ground or under[skin..ground] then return end
  under[skin..ground]=true
  local list={}
  for tier,name in ipairs({'soft','medium','hard'}) do
   local n=B.TAKES[tier] local take=math.random(n)
   for i=0,1 do list[#list+1]=string.format('mmdhl_vanilla/b/%s/%s/foot_%s_%02d.wav',skin,ground,name,(take-1+i)%n+1) end
  end
  S.Ready(list) S.Ready('body.weight_'..(B.FLOOR[ground] or 'soft'))
 end
 local function here(ent,who)
  local kind=who and who.kind=='npc' and not who.hidden and B.Audible() and B.Shoes(ent) or nil
  shod[ent]=kind~='shoe' and kind or nil
  if who and (who.kind=='npc' or who.kind=='ragdoll' or who.kind=='corpse' or who.kind=='body') and B.Audible() then B.Ahead(ent) end
  if who and who.kind=='corpse' and (ent:EntIndex()<0 or ent:GetClass()=='class C_HL2MPRagdoll') then
   B.sounds=B.Audible()
   if B.sounds and ent:IsRagdoll() and track(ent,who) then local st=bodies[ent] st.look,st.level=wet,ent:WaterLevel() end
  else untrack(ent) end
  hang()
 end
 -- The setting, or the life layer, changed: off leaves nothing behind, on takes along whoever is here.
 local function changed()
  B.sounds=B.Audible()
  if not B.sounds then
   for ent in pairs(shod) do shod[ent]=nil end
   for i=#row,1,-1 do untrack(row[i].ent) end
   for ent,l in pairs(loops) do l.loop:Stop(.2) loops[ent]=nil end
   hang()
   return
  end
  for ent,who in pairs(mmdhl.Characters and mmdhl.Characters() or {}) do if IsValid(ent) then here(ent,who) end end
 end
 net.Receive(B.NET_HERE,function() B.said=net.ReadBool() changed() end)
 if mmdhl.life and mmdhl.life.parts then local parts=mmdhl.life.parts parts[#parts+1]={on=changed,off=changed} end
 hook.Add('MMDHLCharacterAppeared','MMDHL.BodySound',here)
 hook.Add('MMDHLCharacterChanged','MMDHL.BodySound',here)
 hook.Add('MMDHLCharacterGone','MMDHL.BodySound',function(ent) here(ent,nil) end)
 -- What she has on her feet: 'heel' where the foot's own shape stands on one, 'bare' by choice, else 'shoe'.
 local shoes={}
 function B.Shoes(ent)
  if not IsValid(ent) then return 'shoe' end
  local rig=mmdhl.GetRig and mmdhl.GetRig(ent) if not rig then return 'shoe' end
  if B.SkinOf(ent)=='bare' then return 'bare' end
  local kind=shoes[rig.key]
  if kind==nil then
   local A=mmdhl.anatomy local heel=0
   if A and A.Heel and A.Frame then local ok,h=pcall(function() return A.Heel(rig,A.Frame(rig)) end) if ok then heel=tonumber(h) or 0 end end
   kind=heel>0 and 'heel' or 'shoe'
   shoes[rig.key]=kind
  end
  return kind
 end
 -- Skin or cloth, one choice a character, kept on this computer; until there is one, what was chosen in the author's add-on, else cloth.
 B.SKINS='mmd_hotloader/life_skins.json'
 local skins
 local function choices()
  if skins then return skins end
  skins={}
  local saved=util.JSONToTable(file.Read(B.SKINS,'DATA') or '')
  for asset,skin in pairs(istable(saved) and saved or {}) do if isstring(asset) and #asset==64 and (skin=='bare' or skin=='clothed') then skins[asset]=skin end end
  return skins
 end
 function B.Skin(asset) return choices()[asset] end
 local found=setmetatable({},{__mode='k'})
 function B.SkinOf(ent)
  local own=B.Skin(mmdhl.GetAsset and mmdhl.GetAsset(ent) or '') if own then return own end
  local model=ent:GetModel() local kept=found[ent]
  if kept==nil or kept.model~=model then local _,skin=B.Before(model) kept={model=model,skin=skin or 'clothed'} found[ent]=kept end
  return kept.skin
 end
 function B.SetSkin(asset,skin)
  if not isstring(asset) or #asset~=64 or skin~=nil and skin~='bare' and skin~='clothed' then return false end
  choices()[asset]=skin
  file.CreateDir('mmd_hotloader')
  if next(skins)==nil then file.Delete(B.SKINS) else file.Write(B.SKINS,util.TableToJSON(skins)) end
  for ent,who in pairs(mmdhl.Characters and mmdhl.Characters() or {}) do if IsValid(ent) and who.kind=='npc' then here(ent,who) end end
  return true
 end
end

-- The voices (life_voice.lua asks; the table is the sound add-on's). Empty without it.
do
 local none={}
 local function voices() return mmdhl.Sounds and mmdhl.Sounds.Voices end
 mmdhl.lifeVoices={
  List=function() local v=voices() return v and v.List() or none end,
  Clip=function(voice,moment,n) local v=voices() return v and v.Clip(voice,moment,n) or nil end,
  -- A number for Clip that goes through all takes of a moment before one comes again.
  Dice=function(voice,moment) local v=voices() return v and v.Dice(voice,moment) or math.random(0,4095) end,
  -- The voice somebody gave a character before (by a model of it), in the author's own voice add-on; nil without one.
  Before=function(model)
   local id=B.Before(model)
   for _,v in ipairs(id and mmdhl.lifeVoices.List() or none) do if v.id==id then return id end end
  end,
  -- Has the few of her clips that will be heard first handed over to the engine ahead (client). True once that is done.
  Ready=function(voice) local v=voices() return not v or not v.Ready or v.Ready(voice) end,
 }
 -- Air that is pushed out of somebody who does nothing any more (unconscious or dead): what strikes her chest, a foot on her, a fall. No voice in
 -- it: it is over as soon as the air is. how: 'hit', 'foot' or 'drop'; s: the blow, 0 to 1 (a pistol's bullet .45, a rifle's .55, buckshot .8 and
 -- more, a step .3); left: what her lungs hold, 0 to 1. Gives a moment of the voices (three weights each) and its loudness for the message, 0 to
 -- 1; nil when nobody would hear it. The same on every computer.
 -- Loudness three metres from her, the voices' slider as delivered (80 %): a pistol's bullet -32 LUFS, buckshot -27, the hardest blow -26; a step -38, a crate that stays -32; let fall
 -- from a hand's height -36, thrown -28. With half the air four decibels less, with a quarter seven.
 -- (moment, loudness at nothing and at the hardest, how it bends; from where a middle and a heavy one is heard)
 local PUSHED={hit={'puff',.2,1,1.23,.3,.7},foot={'sink',.3,1,1,.4,.7},drop={'slump',.15,.8,1.1,.35,.7}}
 function mmdhl.lifeVoices.Puff(how,s,left)
  s,left=clamp(tonumber(s) or 0,0,1),clamp(tonumber(left) or 1,0,1)
  local P=PUSHED[how] or PUSHED.hit
  if not (s>0 and left>=.08) then return nil end
  local loud=(P[2]+(P[3]-P[2])*s^P[4])*left^.6
  -- (life_voice.lua plays these at .12+.88 of what the message says, in fifteenths.)
  local said=(loud-.12)/.88
  if said<.034 then return nil end
  local heavy=s*left^.5
  return P[1]..(heavy>=P[6] and 3 or heavy>=P[5] and 2 or 1),min(1,said)
 end
 if CLIENT then
  -- Breath. life_voice.lua says who and when (the natives know when a chest begins to move); this is how it is heard. A sound on an entity
  -- lies at its feet, a metre and a half from whoever leans over her; breath comes from her mouth and is nobody's business from further away.
  -- Loudness is what one hears right at the mouth with the slider where it is delivered, against one's own running step (-41 LUFS):
  --   at ease: -55, all of it within 35 cm of her mouth, nothing past 60 cm;
  --   getting her breath back (wind 1; life_voice.lua lets it go within ten seconds): -39, at arm's length -45, at two metres -55, then nothing;
  --   hurt or dying: -45, nothing past a metre and a half; unconscious (hurt 2): two decibels less, through a slack mouth.
  local A={EASE=.04,WIND=.25,HURT=.12,EASE_REACH=31,WIND_REACH=130,HURT_REACH=84,LEVEL=54,DELIVERED=45,REST=1.5}
  mmdhl.lifeVoices.AIR=A
  local last,before,headOf={},{},setmetatable({},{__mode='k'})
  -- Where her mouth is: the head's bone and a little up it; without one, her eyes.
  function A.Mouth(ent)
   local h=headOf[ent] local model=ent:GetModel()
   if not h or h.model~=model then h={model=model,bone=ent:LookupBone('ValveBiped.Bip01_Head1') or false} headOf[ent]=h end
   local m=h.bone and ent:GetBoneMatrix(h.bone)
   return m and m:GetTranslation()+m:GetForward()*3 or ent:EyePos()
  end
  local function part(loud,reach,d) return loud*clamp((reach-d)/(reach*.4),0,1) end
  -- How loud a breath is, 0 to 1, d units from the mouth, before the engine takes its own for the distance.
  function A.Loud(wind,hurt,d) return max(part(A.EASE,A.EASE_REACH,d),part(A.WIND*wind,A.WIND_REACH,d),part(A.HURT*hurt,A.HURT_REACH,d)) end
  -- One stroke of a chest: way 'in' or 'out'; wind 0 (at ease) to 1 (has just run); hurt 0 to 1, 2 for somebody unconscious; depth 0 to 1; seconds the stroke lasts; at: her
  -- mouth, if the caller knows it. Gain follows the stage. True when it sounds.
  function mmdhl.lifeVoices.Breathe(ent,voice,way,wind,hurt,depth,seconds,at,gain)
   local v=voices() local slider=setting('breath_sound',A.DELIVERED)
   if not v or not v.Takes or slider<=0 or not IsValid(ent) then return false end
   local now=RealTime()
   -- The carrier can change from NPC to ragdoll in the middle of one breath. Only a different
   -- character waits the extra silence between speakers.
   local r=mmdhl.life and mmdhl.life.here and mmdhl.life.here[ent]
   local owner=r and r.instance or ent
   if A.who and now<A.till+(A.who==owner and -.05 or A.REST) then return false end
   local me=LocalPlayer()
   if ent==me and not me:ShouldDrawLocalPlayer() then return false end
   at=at or A.Mouth(ent)
   if bit.band(util.PointContents(at),CONTENTS_WATER)~=0 then return false end   -- nobody breathes there
   local gone=(hurt or 0)>1.5
   wind,hurt=clamp(wind or 0,0,1),gone and .8 or clamp(hurt or 0,0,1)
   local loud=A.Loud(wind,hurt,EyePos():Distance(at))*(.6+.4*clamp(depth or .5,0,1))*slider/A.DELIVERED*clamp(gain or 1,0,1)
   if loud<=.004 then return false end
   seconds=max(.2,seconds or 1)
   -- Account for the actual playback speed. A caught breath has room only for a short intake;
   -- a long pause after a stroke is silent. The shallow takes are reserved for a slack mouth.
   local pitch=clamp(floor((v.Throat and v.Throat(voice) or 1)*math.random(97,103)+.5),50,200)
   local short=seconds*pitch/100<.59
   local moment=way..(gone and '4' or short and '2' or hurt>.5 and '3' or wind>.12 and '2' or '1')
   local list=v.Takes(voice,moment) if not list or #list==0 then return false end
   -- A take as long as the stroke, not the one before, nor rather the one before that; the first times rather one that the engine has been handed.
   local n,known=#list,mmdhl.Sounds.Known
   local from,best,which=math.random(n),1e9,1
   for i=1,n do
    local k=(from+i)%n+1 local c=list[k]
    local fraction=c.seconds*100/(seconds*pitch)
    local off=abs(fraction-.85)+4*max(0,fraction-1)+(last[moment]==k and 9 or before[moment]==k and .3 or 0)+(known and not known(c.path) and .15 or 0)
    if off<best-.12 then best,which=off,k end
   end
   local clip=list[which]
   -- Fit a near miss at a small pitch cost. Leave a tiny catch silent if even that would ring
   -- across the following stroke. Do not consume the take on a miss.
   if clip.seconds*100>pitch*seconds then pitch=min(200,floor(pitch*1.10),math.ceil(clip.seconds*100/seconds)) end
   if clip.seconds*100/pitch>seconds+.045 then return false end
   before[moment],last[moment]=last[moment],which
   EmitSound(clip.path,at,0,CHAN_AUTO,min(1,loud*(.86+.28*math.random())),A.LEVEL,0,pitch,0)
   A.who,A.till=owner,now+clip.seconds*100/pitch
   return true
  end
 end
end
