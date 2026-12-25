-- A body whose face is under water (ADR 0562 with the life layer's ADR 0565): how long she has air, when she gulps and whether she
-- comes back is the life layer's (life_drown.lua); what the Dynamic Active Ragdoll's bodies do meanwhile is here. The layer says how
-- it goes with the hook MMDHLDrown(ent, stage, x): 'hold' (she holds her breath), 'struggle' (x: how strong this wave is), 'gulp'
-- (unconscious), 'out' (her mouth is free), 'back' (she comes to), 'gone' (dead), nil (over).
--
--  * Lying in the shallows she pushes herself up until her mouth is out, and is on her feet as soon as she can.
--  * In deep water she swims (active_world.lua): at once, not after lying about for a while.
--  * Held under by the physics gun she fights at once and in waves, tired or not: both hands at what holds her, the legs kicking.
--  * After the gulp she hangs and drifts as she is; nobody gets up. Laid down out of the water she coughs with her whole trunk, and is
--    weak for a while.
local M=mmdhl.active if not (M and SERVER) then return end
local K=M.server
local U,V=M.Muscles,M.Moves
local Z={} M.Drown=Z
local min,max,sin,exp=math.min,math.max,math.sin,math.exp
local rand=math.Rand

-- How high she can push her chest up in the shallows, inches; how long she coughs and is weak when she comes back, seconds.
Z.PROPS,Z.COUGHS,Z.WEAK=17,{4.5,7},25

-- Whether she fights for air now, and how hard (0 to 1).
function Z.Fights(st)
 local u=st.drowns
 if not u or st.fainted then return nil end
 return u.stage=='struggle' and .7+.3*min(u.x or 0,1) or u.stage=='hold' and .62 or nil
end
function Z.Hear(ent,stage,x)
 local st=M.Driven()[ent] if not st or st.dead or st.kind=='corpse' then return end
 local now=CurTime()
 if stage==nil then st.drowns=nil return end
 local u=st.drowns if not u then u={} st.drowns=u end
 if u.stage~=stage then u.since=now K.say(st,'under water: %s',tostring(stage)) end
 u.stage,u.x=stage,tonumber(x) or 0
 if stage=='gulp' then
  -- She lets go: the game's ragdoll, drifting, or hanging in the beam as a thing.
  st.fainted=now st.getup=nil
  if st.id and not st.held and not st.drag and st.phase~='down' then K.down(st,now) end
 elseif stage=='back' then
  st.fainted=nil st.coughs=now st.coughsFor=rand(Z.COUGHS[1],Z.COUGHS[2]) st.weakTill=now+Z.WEAK
  if not st.held and st.phase=='down' then st.quietAt=nil K.stir(st,now,st.coughsFor+rand(.5,2)) end
 elseif stage=='gone' then
  st.fainted=st.fainted or now
  -- (The layer has decided: her character dies of it, by the hand that held her there.)
  local npc=st.npc
  if IsValid(npc) and npc:Health()>0 then
   local by=st.drag and st.drag.ply or st.stockHolder
   local d=DamageInfo() d:SetDamage(npc:Health()+100) d:SetDamageType(DMG_DROWN or 16384) d:SetAttacker(IsValid(by) and by or game.GetWorld()) d:SetInflictor(game.GetWorld()) d:SetDamagePosition(npc:GetPos())
   npc:TakeDamageInfo(d)
  end
 end
end

-- Unconscious, and nobody says any more how it goes with her (the life layer was switched off meanwhile): she comes to by herself.
Z.ALONE=6
function Z.Wakes(st,now)
 if now<(st.asksAt or 0) then return end st.asksAt=now+1
 local life,u=mmdhl.life,st.drowns
 local told=life and life.Drowning and life.Drowning(st.ent) or nil
 if told or u and u.stage=='gone' then st.aloneAt=nil return end
 st.aloneAt=st.aloneAt or now
 if now-st.aloneAt>=Z.ALONE then st.aloneAt=nil Z.Hear(st.ent,'back',0) st.drowns=nil end
end

-- On the ground: her mouth out of the water. Returns true when this step was hers.
function Z.FaceOut(st,o,now,dt,share)
 local fights=Z.Fights(st) if not fights then return false end
 if not U.Read(st,o) then return false end
 local joints=V.Joints(st.bind,st.rig)
 local head=o.p[3]
 local top=M.World.Surface(head[1],head[2],head[3])
 o.anchored=true o.trunk=0 o.plan=nil o.quiet=now o.press=nil
 local floor=M.World.GroundUnder(o.p[2][1],o.p[2][2],o.p[2][3],4) or o.ground or head[3]-3
 o.ground=floor
 M.Drive.Loosen(st,true)
 local able=fights*(.55+.45*share)
 -- As high as her mouth has to come, and a hand's breadth; as high as her arms are long at most.
 local want=min((top or head[3])-floor+5,Z.PROPS)
 local _,_,fz=U.Way(o,joints,2,1,0,0)
 U.Prop(o,want*(.6+.4*able),dt,st.bodies[2]:GetVelocity().z)
 for k=1,2 do
  local limb,l=V.LIMBS[k],o.limbs[k]
  local s=o.p[limb.a] local len=joints[limb.a].len+joints[limb.b].len
  local lx,ly=U.Way(o,joints,2,0,limb.side,0)
  l.flat=nil
  -- The hands on the ground beside her chest, and behind it when she lies on her back.
  local ax,ay=U.Way(o,joints,2,0,0,1)
  local back=fz>0 and -.05 or .35
  local kx,ky,kz=U.Way(o,joints,2,fz>0 and -.6 or .1,.8*limb.side,0)
  U.Aim(o,k,s[1]+lx*len*.3+ax*len*back,s[2]+ly*len*.3+ay*len*back,floor+1.4,kx,ky,kz,min(1,able+.2),9,dt,0)
 end
 for k=3,4 do U.LimbTo(o,joints,k,U.LIE[fz>0 and 'back' or 'front'].knee,.1*sin(now*7+k*2)*able,0,.08*sin(now*7+k*2)*able,.6*able,8,dt,0,.1) o.limbs[k].flat=nil end
 o.gaze='load' o.sees=o.sees or Vector() o.sees:SetUnpacked(head[1],head[2],(top or head[3])+60)
 U.Work(st,o,dt)
 -- Up and out of it as soon as there is a chance.
 st.floorFor=min(st.floorFor or 1e9,now-st.phaseAt+.7)
 return true
end
-- She comes to: coughs that draw her whole trunk together, each a little weaker, on her side or her front.
function Z.Cough(st,o,now,dt,share)
 local since=st.coughs and now-st.coughs if not since then return false end
 if since>(st.coughsFor or 5) then st.coughs=nil return false end
 st.floorFor=max(st.floorFor or 0,now-st.phaseAt+.5)
 if not U.Read(st,o) then return false end
 local joints=V.Joints(st.bind,st.rig)
 o.anchored=true o.plan=nil o.quiet=now
 if now>=(st.coughNext or 0) then
  -- In fits of two to four, a breath between them.
  st.coughLeft=(st.coughLeft or 0)-1
  if st.coughLeft<=0 then st.coughLeft=math.random(2,4) st.coughNext=now+rand(.8,1.5) else st.coughNext=now+rand(.32,.5) end
  st.coughAt=now st.coughSize=rand(.7,1)*(1-.5*since/(st.coughsFor or 5))
  M.Acts.Tell(st,'cough',st.coughSize)
 end
 local t=now-(st.coughAt or -9)
 local k=t<.3 and V.Swell(t/.3,.3)*(st.coughSize or 0) or 0
 o.trunk=.25+1.2*k o.curl=6+34*k
 M.Drive.Loosen(st,true)
 for i=1,2 do U.LimbTo(o,joints,i,U.LIE.side.gather,0,0,0,.3+.4*k,6,dt,0,.4) o.limbs[i].flat=nil end
 for i=3,4 do U.LimbTo(o,joints,i,U.LIE.side.knee,.1*k,0,.1*k,.25+.4*k,5,dt,0,.4) o.limbs[i].flat=nil end
 o.gaze=nil
 U.Work(st,o,dt)
 return true
end
return Z
