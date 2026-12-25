-- Nobody alive is ever invisible (ADR 0562). Two things keep that true:
--
--  * A character that has just been spawned waits until it is drawn (Seen.Hold): a model that the game has not loaded yet
--    takes up to two seconds to come, and a soldier walked about, fired and could not be seen all that while. The server
--    asks the players who could see it; until all of them have it on their screens, or for mmdhl_spawn_wait seconds at most,
--    it stands still, does nothing and nothing hits it.
--  * Whoever was put into a wall or under the floor is put where there is room (Seen.Right): the NPC tab sets a character before
--    what the player looks at and lets it drop, and a floor that is thin lets it through. It fell out of the world, alive.
--  * A small watch, four times a second. On the server: an NPC that we hid for a body (active.lua) while there is none any
--    more. On each client: whoever is alive, sent and not hidden by anybody, and has nothing of it drawn. Either is put right
--    at once and said on the console, once for each cause.
--
-- Nothing of this runs while no character is there: the server's timer lives as long as it has somebody to look after, the
-- client's look is part of what it does for the characters that are there (instances.lua).
mmdhl.seen=mmdhl.seen or {}
local S=mmdhl.seen
local MESSAGE='mmdhl_seen'
-- How long somebody may be unseen before it is put right, and how often that is looked at, seconds.
S.LEAST,S.EVERY=.2,.25
local told={}
local function say(ent,why)
 if told[why] then return end told[why]=true
 MsgN('[Model Hotloader] '..tostring(ent)..' was alive and not to be seen ('..why..'): put right.')
end
S.Say=say

if SERVER then
 util.AddNetworkString(MESSAGE)
 local wait=CreateConVar('mmdhl_spawn_wait','4',FCVAR_ARCHIVE,'How long a character that was just spawned waits at most until the players who could see it have it on their screens, seconds: it stands still meanwhile and nothing hits it (0: it does not wait)',0,10)
 local held,watched=S.held or {},S.watched or {} S.held,S.watched=held,watched
 -- The game's conditions "freeze" and "unfreeze" and its schedule for one that is.
 local FREEZE,THAW,FROZEN=67,68,73
 -- (Its schedules for one that is sent to a place, walking and running.)
 local SENT={[71]=true,[72]=true}
 -- How long the server looks after somebody that was spawned.
 S.YOUNG=10
 -- For how long after its spawn it is looked at whether it stands where one can stand.
 S.DROPS=2
 local tick
 local function begin() if not timer.Exists('MMDHL.Seen') then timer.Create('MMDHL.Seen',S.EVERY,0,tick) end end
 -- Looked after from now on: for some seconds, or for good (one whose body the engine has had).
 function S.Watch(npc,seconds)
  local till=seconds and CurTime()+seconds or math.huge
  watched[npc]=math.max(watched[npc] or 0,till) begin()
 end
 local function waiting(npc) local A=mmdhl.active return A~=nil and A.Waiting~=nil and A.Waiting(npc)==true end
 function S.Release(npc,why)
  local h=held[npc] if not h then return false end
  held[npc]=nil
  if not IsValid(npc) then return true end
  npc.MMDHLUnseen=nil
  npc:SetNotSolid(false) npc:SetMoveType(h.move) npc:ClearCondition(FREEZE)
  -- (Seen before its first thought it was never frozen, and a thaw it does not need stays with it.)
  local frozen=npc:GetCurrentSchedule()==FROZEN
  if h.hurt then npc:SetSaveValue('m_takedamage',h.hurt) end
  if frozen then npc:SetCondition(THAW) end if h.sent then npc:SetSchedule(h.sent) end
  S.last={why=why,after=CurTime()-h.at}
  return true
 end
 -- In the world's solid, or outside of the world. (Somewhat smaller than it is: one that touches a wall is not stuck in it.)
 local LOW,HIGH=Vector(-11,-11,0),Vector(11,11,60)
 -- (And only its middle, from the height of a step up: a stair's next step and a slope that reach into the corners of its box are no
 -- wall. With the whole box 44 of 48 characters spawned on stairs were put at their foot.)
 local CORE,THICK=Vector(-5,-5,18),Vector(5,5,60)
 local function buried(npc)
  if not util.IsInWorld(npc:WorldSpaceCenter()) then return true end
  local at=npc:GetPos()
  return util.TraceHull({start=at,endpos=at,mins=CORE,maxs=THICK,mask=MASK_SOLID_BRUSHONLY}).StartSolid
 end
 -- Room for it on a floor: over where it is, else from there toward the nearest player, a step of 24 inches at a time; only where
 -- that player sees it.
 function S.Place(npc)
  local at=npc:GetPos() local who,far=nil,4096^2
  for _,p in ipairs(player.GetHumans()) do local d=p:GetPos():DistToSqr(at) if d<far then who,far=p,d end end
  if not who then return nil end
  local eye,foot=who:EyePos(),who:GetPos()
  local dx,dy=foot.x-at.x,foot.y-at.y local d=math.max(math.sqrt(dx*dx+dy*dy),1)
  -- (From a little over its own place, from over the floor it may have come through, and from the height of the player's feet. Never
  -- where he cannot see it: under a hill of terrain there is room and a floor as well, and nobody would find it there.)
  for k=0,14 do
   local s=k*24 if s>math.max(d-40,0) and k>0 then break end
   for try=1,3 do
    local from=Vector(at.x+dx/d*s,at.y+dy/d*s,try==1 and at.z+20 or try==2 and at.z+92 or eye.z-58)
    local t=util.TraceHull({start=from,endpos=from-Vector(0,0,2048),mins=LOW,maxs=HIGH,mask=MASK_SOLID_BRUSHONLY})
    if not t.StartSolid and t.Hit and t.HitNormal.z>.6 then
     local to=t.HitPos+Vector(0,0,1)
     if util.TraceLine({start=eye,endpos=to+Vector(0,0,40),mask=MASK_SOLID_BRUSHONLY}).Fraction>=1 then return to end
    end
   end
  end
 end
 -- Set down by its middle, as the library's button does it, it stands in a slope or in a stair's next step with a corner of its box; the
 -- drop its own beginning makes then goes through a hill of terrain to whatever is under it (in the test game to a floor 700 inches
 -- below: alive, an enemy, and nobody ever saw it). So it is lifted until its box is free, and set on the ground as the game would.
 -- npc.MMDHLStood: where that was; within its first seconds it is not left far under it (the watch).
 local BOX=MASK_NPCSOLID_BRUSHONLY
 function S.Settle(npc)
  if npc:GetMoveType()~=MOVETYPE_STEP then return end
  local at,lo,hi=npc:GetPos(),npc:OBBMins(),npc:OBBMaxs()
  local up=0
  local t=util.TraceHull({start=at,endpos=at,mins=lo,maxs=hi,mask=BOX})
  while t.StartSolid and up<60 do
   up=up+6 t=util.TraceHull({start=at+Vector(0,0,up),endpos=at+Vector(0,0,up),mins=lo,maxs=hi,mask=BOX})
  end
  if t.StartSolid then
   -- (Beside a wall, a corner of its box in it: there it stood and could not go anywhere. A step off it, where nothing is between.)
   for r=6,18,6 do
    for k=0,7 do
     local a=k*math.pi/4 local to=at+Vector(math.cos(a)*r,math.sin(a)*r,2)
     if not util.TraceHull({start=to,endpos=to,mins=lo,maxs=hi,mask=BOX}).StartSolid and util.TraceLine({start=at+Vector(0,0,36),endpos=to+Vector(0,0,36),mask=BOX}).Fraction>=1 then
      t=util.TraceHull({start=to,endpos=to-Vector(0,0,60),mins=lo,maxs=hi,mask=BOX})
      if t.Hit and not t.StartSolid then to=t.HitPos+Vector(0,0,.5) npc:SetPos(to) npc.MMDHLStood=to end
      return
     end
    end
   end
   return
  end
  -- (Not onto the ceiling of a low place.)
  if up>0 and util.TraceLine({start=at+Vector(0,0,3),endpos=at+Vector(0,0,up+3),mask=BOX}).Fraction<1 then return end
  t=util.TraceHull({start=at+Vector(0,0,up),endpos=at-Vector(0,0,60),mins=lo,maxs=hi,mask=BOX})
  if not t.Hit or t.StartSolid then return end
  local to=t.HitPos+Vector(0,0,.5)
  if up>0 then npc:SetPos(to) end
  npc.MMDHLStood=to
 end
 -- Puts one right that is where nobody can see it. Returns whether it did.
 function S.Right(npc)
  local to
  local stood=npc.MMDHLStood
  if stood then
   -- (Dropped through what it stood on, and that is over it now: under a hill there is room and a floor, and nothing is wrong with it there
   -- but that. One that a lift has taken down, or that has jumped, has nothing over it.)
   local p=npc:GetPos()
   if p.z<stood.z-40 and (p.x-stood.x)^2+(p.y-stood.y)^2<48^2 and CurTime()-npc:GetCreationTime()<S.DROPS
    and util.TraceLine({start=stood+Vector(0,0,8),endpos=p+Vector(0,0,36),mask=MASK_SOLID_BRUSHONLY}).Fraction<1 then to=stood end
  end
  if not to then
   if not buried(npc) then return false end
   to=S.Place(npc) if not to then return false end
  end
  npc:SetPos(to) npc:SetVelocity(-npc:GetVelocity()) npc.MMDHLLostAt=nil
  say(npc,'put into a wall or under the floor')
  return true
 end
 -- Holds a character that was just spawned until those who could see it do.
 function S.Hold(npc)
  local most=wait:GetFloat()
  if most<=0 or held[npc] or not (IsValid(npc) and npc:IsNPC()) or npc:Health()<=0 or not npc:IsSolid() or npc:GetMoveType()==MOVETYPE_NONE or IsValid(npc:GetParent()) then return false end
  if npc:GetNoDraw() or waiting(npc) or npc:GetNW2Bool('MMDVMDNPCDancing',false) then return false end
  -- (A map's own scene has it, or somebody has sent it somewhere in the tick of its spawn: the one is left alone, the other goes there
  -- afterwards.)
  if npc:GetNPCState()==NPC_STATE_SCRIPT then return false end
  local ask,from={},{}
  -- (By the entity: asked for a place the game was wrong in 5 of 40, docs/RESEARCH.md.)
  -- (Only who can answer: a guest without the Model Hotloader never asks for its catalog, and every character stood still for the whole
  -- time with one of them near. ADR 0584.)
  for _,p in ipairs(player.GetHumans()) do if (game.SinglePlayer() or p.MMDHLCatalogAt) and p:TestPVS(npc) then ask[#ask+1]=p from[p]=true end end
  if not ask[1] then return false end
  local hurt=npc:GetInternalVariable('m_takedamage')
  held[npc]={at=CurTime(),till=CurTime()+most,from=from,left=#ask,move=npc:GetMoveType(),sent=SENT[npc:GetCurrentSchedule()] and npc:GetCurrentSchedule() or nil,hurt=isnumber(hurt) and hurt or nil}
  npc.MMDHLUnseen=true
  npc:SetNotSolid(true) npc:SetMoveType(MOVETYPE_NONE) npc:SetCondition(FREEZE)
  if held[npc].hurt then npc:SetSaveValue('m_takedamage',0) end
  net.Start(MESSAGE) net.WriteUInt(npc:EntIndex(),16) net.WriteUInt(npc:GetCreationID(),32) net.Send(ask)
  S.Watch(npc,S.YOUNG)
  return true
 end
 net.Receive(MESSAGE,function(_,p)
  -- (A player who says so of somebody he does not see ends that one's wait for himself; that is all he can do.)
  local npc=Entity(net.ReadUInt(16)) local h=held[npc]
  if not h or not h.from[p] then return end
  h.from[p]=nil h.left=h.left-1
  if h.left<=0 then S.Release(npc,'drawn') end
 end)
 tick=function()
  local now=CurTime()
  for npc,h in pairs(held) do
   if not IsValid(npc) then held[npc]=nil
   elseif now>=h.till then S.Release(npc,'waited')
   -- (Its own beginning can come after the freeze and undo it.)
   elseif npc:GetCurrentSchedule()~=FROZEN then npc:SetCondition(FREEZE) end
  end
  for npc,till in pairs(watched) do
   -- (Its own beginning, a tenth of a second after its spawn, lets it drop once more: through a floor, when it stood in somebody.)
   if IsValid(npc) and not waiting(npc) and CurTime()-npc:GetCreationTime()<S.DROPS then S.Right(npc) end
   if not IsValid(npc) or npc:Health()<=0 then watched[npc]=nil
   elseif waiting(npc) then
    npc.MMDHLUnseenAt=nil
    -- (It does nothing of its own while its body stands in for it, whatever has woken it.)
    if npc:GetCurrentSchedule()~=FROZEN then npc:ClearCondition(THAW) npc:SetCondition(FREEZE) end
   else
    -- (Falling where no world is.)
    if npc:GetMoveType()==MOVETYPE_STEP and npc:GetVelocity().z<-150 and not util.IsInWorld(npc:WorldSpaceCenter()) then
     if npc.MMDHLLostAt then S.Right(npc) else npc.MMDHLLostAt=now end
    else npc.MMDHLLostAt=nil end
    -- It is itself: hidden by us, or marked as if a body stood in for it, is wrong.
    local hidden=npc.MMDHLHidden and npc:GetNoDraw() or npc:GetNW2Bool('MMDHLActiveTaken',false)
    if hidden then
     npc.MMDHLUnseenAt=npc.MMDHLUnseenAt or now
     if now-npc.MMDHLUnseenAt>=S.LEAST then
      npc.MMDHLUnseenAt=nil npc.MMDHLHidden=nil
      npc:SetNoDraw(false) npc:DrawShadow(true) npc:SetNW2Bool('MMDHLActiveTaken',false)
      if not held[npc] then npc:SetNotSolid(false) if npc:GetMoveType()==MOVETYPE_NONE then npc:SetMoveType(MOVETYPE_STEP) end npc:SetCondition(THAW) end
      say(npc,'hidden for a body that is not there')
     end
    else
     npc.MMDHLUnseenAt=nil
     -- What the players are told of it is what is so.
     if npc:GetNW2Bool('MMDHLNoDraw',false)~=npc:GetNoDraw() then
      npc:SetNW2Bool('MMDHLNoDraw',npc:GetNoDraw())
      if not npc:GetNoDraw() then say(npc,'told as hidden, and it is not') end
     end
     if now>=till then watched[npc]=nil end
    end
   end
  end
  if next(held)==nil and next(watched)==nil then timer.Remove('MMDHL.Seen') end
 end
 S.Tick=tick
 -- From wherever it comes: the library, the NPC tab, a dupe, another add-on.
 hook.Add('MMDHLCharacterAppeared','MMDHL.Seen',function(ent,who)
  -- (After a quick load, F7 and F8: the game stores what is there, an NPC hidden for a body and the body, and nobody knows any more that the
  -- two belong together. The body goes, and the watch shows her again.)
  local active=mmdhl.active
  if ent.MMDHLStandsIn and who.kind~='npc' and not (active and active.Has and active.Has(ent)) then
   timer.Simple(0,function() if IsValid(ent) and not (active and active.Has and active.Has(ent)) then ent:Remove() end end)
   return
  end
  if who.kind~='npc' or waiting(ent) then return end
  if ent.MMDHLHidden then S.Watch(ent,S.YOUNG) return end
  if who.hidden then return end
  if CurTime()-ent:GetCreationTime()<1 and ent:GetNPCState()~=NPC_STATE_SCRIPT and not IsValid(ent:GetParent()) then S.Settle(ent) S.Right(ent) S.Watch(ent,S.YOUNG) end
  S.Hold(ent)
 end)
 return
end

-- Client ----------------------------------------------------------------------------------------------------------------
-- Whom the server asks about: {[index]={until when, creation id}}. Answered in the frame in which it is drawn.
local asked=S.asked or {} S.asked=asked
local function drawn(ent) return IsValid(ent) and ent.MMDHLClientInstance~=nil and IsValid(ent.MMDHLVisual) and not mmdhl.PresentationSuppressed(ent) end
S.Drawn=drawn
local function think()
 local now=RealTime()
 for index,till in pairs(asked) do
  -- (One whose files are still on their way here is not waited for: minutes, and everybody else sees them.)
  local ent=Entity(index)
  if drawn(ent) or IsValid(ent) and ent.MMDHLComing then
   asked[index]=nil
   net.Start(MESSAGE) net.WriteUInt(index,16) net.SendToServer()
  elseif now>=till then asked[index]=nil end
 end
 if next(asked)==nil then hook.Remove('Think','MMDHL.Seen') end
end
S.Think=think
net.Receive(MESSAGE,function()
 local index=net.ReadUInt(16)
 asked[index]=RealTime()+12
 hook.Add('Think','MMDHL.Seen',think)
end)

-- An add-on that saves frames hides, on the client and in its Think, whatever is on a list of its own and further than 447 inches from him when
-- the line from it to his belly meets the world: his eyes see it over a sill, a parapet, an edge of the ground (Draconic Base, DRC.AggressiveCulls); another one puts every entity on that list that has three or more materials and is no
-- NPC. An enemy is an NPC until it is hit, and then its body is a ragdoll: it was gone before his eyes until it had got up again, and
-- so was everybody who died there (ADR 0575). Whoever is ours is taken off the list, by the function that add-on has for it, which also shows
-- it once; nothing of theirs is changed, and whatever else is on the list stays there. Asked after every Think and before each picture is
-- prepared (instances.lua): the length of the list tells whether anybody has come on it. again: looked through in any case.
local keeps=CreateClientConVar('mmdhl_keep_drawn','1',true,false,'Characters are drawn at any distance: other add-ons that hide what is far off to save frames are told to leave them out. 0: those add-ons hide them like everything else')
local length=-1
function S.OffTheList(again)
 local list=DRC and DRC.AggressiveCulls
 if not istable(list) or not again and #list==length then return 0 end
 local n=0
 if keeps:GetBool() and isfunction(DRC.SetAggressiveCull) then
  for i=#list,1,-1 do
   local e=list[i]
   if IsValid(e) and mmdhl.IsMMD(e) then
    local ok,why=pcall(DRC.SetAggressiveCull,DRC,e,false)
    if not ok then if not told[why] then told[why]=true ErrorNoHalt('[Model Hotloader] a culling list that could not be asked: '..tostring(why)..'\n') end break end
    n=n+1
   end
  end
 end
 length=#list
 return n
end
-- Whether somebody else shows an NPC that a body stands in for.
local function standsIn(npc,entities)
 local to=npc.MMDHLTransferredTo
 if IsValid(to) and to.MMDHLClientInstance and not mmdhl.PresentationSuppressed(to) then return true end
 for _,e in ipairs(entities) do
  if e~=npc and e.MMDHLClientInstance and e:GetNW2Entity('MMDHLFormerActor')==npc and not mmdhl.PresentationSuppressed(e) then return true end
 end
 return false
end
-- One look at a living NPC, or the body that stands in for one, that is here.
local function look(ent,now,entities)
 -- (Not sent, or hidden by the server or by somebody here: nothing of it is to be seen. What a client is told of an NPC's
 -- health is not to be relied on; one that died is hidden or gone.)
 local shown=ent.MMDHLComing or ent:IsDormant() or ent:GetNoDraw() or ent:GetNW2Bool('MMDHLNoDraw',false) or ent.MMDHLClientInstance~=nil and ent.MMDHLNotTransmitting~=true
 local taken=not shown and ent:GetNW2Bool('MMDHLActiveTaken',false)
 if shown or taken and standsIn(ent,entities) then ent.MMDHLUnseenAt=nil return end
 ent.MMDHLUnseenAt=ent.MMDHLUnseenAt or now
 local since=now-ent.MMDHLUnseenAt
 if since<S.LEAST then return end
 -- What it says of itself. A model that is still loading is no fault: something stands there for it (instances.lua).
 local why=ent.MMDHLNotTransmitting==true and 'thought not to be sent' or taken and 'nobody stands in for it' or ent.MMDHLTransferredGeneration and 'its picture given away'
 if why or since>=3 then say(ent,why or ent.MMDHLAttachError or 'no picture of its own') end
 ent.MMDHLTransferredGeneration=nil ent.MMDHLTransferredTo=nil ent.MMDHLLent=nil ent.MMDHLUnshownSince=nil
 ent.MMDHLWaitsSince=nil ent.MMDHLNotTransmitting=nil ent.MMDHLHiddenSince=nil ent.MMDHLAwaySince=nil
 -- (Never put off for longer than its next try is due anyhow.)
 if (ent.MMDHLAttachAfter or 0)>now+.6 then ent.MMDHLAttachAfter=nil end
end
local nextLook=0
-- Called with everybody who is here, before each frame's picture is prepared (instances.lua).
function S.Look(entities)
 local now=RealTime()
 if now<nextLook then return end nextLook=now+S.EVERY
 S.OffTheList(true)
 for _,ent in ipairs(entities) do if ent:IsNPC() or ent:GetNW2String('MMDHLActiveKind','')=='npc' then look(ent,now,entities) end end
end
