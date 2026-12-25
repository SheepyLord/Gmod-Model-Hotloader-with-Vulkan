-- The Dynamic Active Ragdoll beside Enhanced Entity Animation and Expression Response (EEER, Workshop 3667904171), on
-- a server that has it (ADR 0325). The server's, and only while the switch is on: active.lua includes this file,
-- keeps its wrappers in place and takes them away when the switch goes off. Where EEER is not, nothing here does
-- anything.
--
-- Take over only enrolled NPCs and their active bodies. Remove any existing
-- EEER controller before the physics driver saves masses and damping. Guard
-- the per-entity eligibility and write paths for their remaining lifetime.
local M=mmdhl.active if not (M and SERVER) then return end
local E=M.EEER or {} M.EEER=E

-- EEER's functions that start its support for a ragdoll, its body the first argument; the hook of its velocity
-- clamp; the table and function of its wound grab (a pull on a corpse's hands at each hit).
E.FUNCTIONS={'RPE_RegisterSpawnedRagdollSupport','RPE_ApplyRagdollPhysTable','RPE_StartDeathStiffController','RPE_RegisterRagdollCollisionFilter'}
E.CLAMP_EVENT,E.CLAMP_NAME='CreateEntityRagdoll','RPE_VelClamp_Register'
local held={} -- what is wrapped: name -> {EEER's own, the wrapper}

function E.Present() return isfunction(RPE_RegisterSpawnedRagdollSupport) and isfunction(RPE_ConfirmRagdollOrigin) end
local written=setmetatable({},{__mode='k'})
function E.Written(ent) return written[ent] end
-- EEER leases a waiting NPC's face for its expression and exposes its ragdoll reaction separately.
function E.FaceBusy(ent)
 if not IsValid(ent) then return false end
 local living=RPE_LIVING_FACE
 if living and living.leases and living.leases[ent] then return true end
 local rag=RPE_PASSIVE_REACTION and RPE_PASSIVE_REACTION.states
 return rag and rag[ent] and rag[ent].face~=nil or false
end
local claimed=setmetatable({},{__mode='k'})
local cleaning=setmetatable({},{__mode='k'})
local function owns(ent)
 if not IsValid(ent) or cleaning[ent] then return false end
 if ent:IsNPC() then
  return M.Characters and M.Characters()[ent]~=nil and (M.Setting('npcs',2)>0 or M.Waiting(ent))
 end
 if claimed[ent] then return true end
 local st=M.Driven and M.Driven()[ent]
 if st then return st.id~=nil or (st.phase=='down' and not st.rested and not st.dead and st.kind~='corpse') end
 return false
end
local function faceOwned(ent) return owns(ent) and M.Setting('face_eeer',0)==0 end
function E.Claim(ent)
 if not IsValid(ent) or not E.Present() then return end
 local token=RPE_ConfirmRagdollOrigin
 local exclusive=M.Setting('face_eeer',0)==0
 local previous=claimed[ent]
 local first=not previous or previous.token~=token
 if previous and previous.retryAt and CurTime()<previous.retryAt then return end
 if not first and previous.exclusive==exclusive and not previous.retryAt then return end
 cleaning[ent]=true
 local function clear()
  local i=ent:EntIndex()
  if ent:IsRagdoll() then
   -- Some controllers only exist in EEER's private state and have no flag on the ragdoll.
   if first and isfunction(RPE_ClearRagdollRuntimeSupport) then RPE_ClearRagdollRuntimeSupport(ent) end
  elseif ent:IsNPC() then
   local body=RPE_LIVING_BODY and RPE_LIVING_BODY.states and RPE_LIVING_BODY.states[i]
   if first and body and body.ent==ent then
    if body.wasActive and RPE_LIVING_BODY.reset then RPE_LIVING_BODY.reset(ent,body) end
    RPE_LIVING_BODY.states[i]=nil
   end
   if M.Setting('face_eeer',0)==0 then
    if RPE_LIVING_FACE and RPE_LIVING_FACE.leases and RPE_LIVING_FACE.leases[ent] and RPE_LIVING_FACE.release then
     RPE_LIVING_FACE.release(ent,'active ragdoll')
    end
    local eyes=EYE_TRACK_STATES and EYE_TRACK_STATES[ent]
    if eyes and isfunction(reset_eye_track) then reset_eye_track(ent,nil,eyes) EYE_TRACK_STATES[ent]=nil end
   end
  end
 end
 local ok,err=pcall(clear)
 cleaning[ent]=nil claimed[ent]={token=ok and token or nil,exclusive=exclusive,retryAt=not ok and CurTime()+5 or nil} written[ent]=nil
 if not exclusive and previous and previous.exclusive and ent:IsNPC() and isfunction(register_eye_track_entity) then register_eye_track_entity(ent) end
 if not ok then ErrorNoHalt('[Model Hotloader active] EEER handover: '..tostring(err)..'\n') end
end
function E.Release(ent)
 if not ent or not claimed[ent] then return end
 claimed[ent]=nil written[ent]=nil
 timer.Simple(0,function()
  if not IsValid(ent) or owns(ent) or (ent.GetNoDraw and ent:GetNoDraw()) then return end
  if ent:IsNPC() and ent:Health()>0 then
   if isfunction(register_eye_track_entity) then register_eye_track_entity(ent) end
   if RPE_LIVING_BODY and RPE_LIVING_BODY.register_entity then RPE_LIVING_BODY.register_entity(ent) end
  elseif ent:IsRagdoll() and isfunction(RPE_QueueSpawnedRagdollSupport) then
   RPE_QueueSpawnedRagdollSupport(ent,false)
  end
 end)
end
-- Keep each original function with the table that owns it. A reload can replace
-- the table or a single callback. Never restore over another add-on's replacement.
local guards={}
local function guard(t,name,blocked,id,fromEEER)
 if not istable(t) or not isfunction(t[name]) then return end
 local f=t[name] id=id or name
 if guards[id] and guards[id].wrapper==f then return end
 if fromEEER and not (debug.getinfo(f,'S').short_src or ''):find('ragdoll_pain_expression_transition_sv.lua',1,true) then return end
 local function wrapper(ent,...)
  if blocked(ent) then return false end
  return f(ent,...)
 end
 guards[id]={table=t,name=name,original=f,wrapper=wrapper} t[name]=wrapper
end
local damageNames={'RPE_Transition_Damage','RPE_Transition_RagdollDamage','GSL_Ragdoll_DEATH_EXPRESS'}
local function guardDamage(name)
 local hooks=hook.GetTable().EntityTakeDamage
 local f=hooks and hooks[name]
 if not isfunction(f) or (guards[name] and guards[name].wrapper==f) then return end
 local function wrapper(ent,...)
  if owns(ent) and (faceOwned(ent) or ent:IsRagdoll()) then return end
  return f(ent,...)
 end
 guards[name]={event='EntityTakeDamage',name=name,original=f,wrapper=wrapper}
 hook.Add('EntityTakeDamage',name,wrapper)
end
-- Wraps what is not wrapped yet (EEER may load after the switch goes on, and may define its functions again on a
-- reload). Returns whether EEER is there.
function E.Wrap()
 if not E.Present() then return false end
 for _,name in ipairs({'RPE_CanManageRagdollPersistentSupport','RPE_CanAffectRagdollWithoutBudget','RPE_ProcessBudgetAllowsEntity','RPE_QueueSpawnedRagdollSupport','RPE_ClearRagdollRuntimeSupport'}) do guard(_G,name,owns) end
 for _,name in ipairs({'can_affect','register_entity','on_damage','update'}) do guard(RPE_LIVING_BODY,name,owns,'body.'..name) end
 for _,name in ipairs({'acquire','allow_write'}) do guard(RPE_LIVING_FACE,name,faceOwned,'face.'..name) end
 guard(RPE_RANDOM_TWITCH,'apply_pulse',owns,'twitch.pulse')
 guard(RPE_MUSCLE_REFLEX,'apply',owns,'reflex.apply')
 guard(_G,'register_eye_track_entity',faceOwned,'eye.register',true)
 guard(_G,'reset_eye_track',faceOwned,'eye.reset',true)
 for _,name in ipairs(damageNames) do guardDamage(name) end
 for _,name in ipairs(E.FUNCTIONS) do
  local f=_G[name]
  if isfunction(f) and not (held[name] and held[name][2]==f) then
   local w=function(rag,...) if owns(rag) then return false end return f(rag,...) end
   held[name]={f,w} _G[name]=w
  end
 end
 -- EEER normally writes both the eye target and the eye bones in this function. For a
 -- living active body, pass its world aim to the same smoothed writer as the gun and look.
 local tracking=apply_eye_tracking
 if isfunction(tracking) and not (held.apply_eye_tracking and held.apply_eye_tracking[2]==tracking) then
  local where=debug.getinfo(tracking,'S')
  if where and (where.short_src or ''):find('ragdoll_pain_expression_transition_sv.lua',1,true) then
   local function gaze(ent,cache,state,now)
    if faceOwned(ent) then return end
    local st=M.Driven and M.Driven()[ent]
    local c=M.Characters and M.Characters()[ent]
    local living=c and not M.Waiting(ent) and ent:Health()>0
    if (not st and not living) or (st and (st.dead or st.kind=='corpse')) or M.Setting('face',1)==0 or M.Setting('eyes',1)==0 then
     if c and c.eyeControl then M.Face.ReleaseEyes(c.eyeControl) c.eyeControl=nil end
     return tracking(ent,cache,state,now)
    end
    local at=state.overrideLookPos and now<(state.overrideLookUntil or 0) and state.overrideLookPos
    if not at and IsValid(state.target) then at=state.target:EyePos() end
    if state.overrideControlActive then
     local id=ent:LookupAttachment('eyes')
     local att=id and id>0 and ent:GetAttachment(id)
     if att then
      local yaw=math.rad(20*math.Clamp(state.overrideControlL or 0,-1,1))
      local up=math.rad(15*math.Clamp(state.overrideControlU or 0,-1,1))
      at=LocalToWorld(Vector(128,128*math.tan(yaw),128*math.tan(up)/math.cos(yaw)),angle_zero,att.Pos,att.Ang)
     end
    end
    if living then
     -- The visible NPC and its stand-in share the same travel and speed limits. EEER still
     -- chooses who to look at. Its direct bone offsets can put a flat PMX iris behind the sclera.
     local eyes=c.eyeControl or {ent=ent,livingEyes=true,eeerOffset=isvector(state.eyeVec) and Vector(state.eyeVec) or nil}
     c.eyeControl=eyes eyes.updated=now eyes.externalAt=now
     local origin=ent:EyePos() local range=M.Setting('eye_range',900)
     if not isvector(at) or range<=0 or at:DistToSqr(origin)>range*range then at=nil end
     local face=c.hitFace
     local visitor=face and face.idleFace and M.Face.AttentionPoint(face)
     M.Face.Eyes(eyes,now,(face and M.Face.FocusPoint(face,now)) or visitor or M.Face.ExternalTarget(eyes,now,at,origin))
    else st.eeerGaze=at or nil st.eeerGazeAt=now end
   end
   held.apply_eye_tracking={tracking,gaze} apply_eye_tracking=gaze
  end
 end
 -- Remember custom flex names that EEER actually writes. A carrier may expose clothing
 -- controls beside its facial flexes; copying all its weights onto the body changes its outfit.
 local setter=RPE_SetExpressionFlex
 if isfunction(setter) and not (held.RPE_SetExpressionFlex and held.RPE_SetExpressionFlex[2]==setter) then
  local function note(ent,index,value,...)
   if faceOwned(ent) then return end
   local result=setter(ent,index,value,...)
   if IsValid(ent) and (owns(ent) or (M.Characters and M.Characters()[ent])) then
    written[ent]=written[ent] or {}
    local actual=ent.GetFlexWeight and ent:GetFlexWeight(index) or value or 0
    written[ent][index]=math.abs(actual)>.04 and CurTime() or nil
   end
   return result
  end
  held.RPE_SetExpressionFlex={setter,note} RPE_SetExpressionFlex=note
 end
 local grab=istable(RPE_WOUND_GRAB) and RPE_WOUND_GRAB.trigger
 if isfunction(grab) and not (held.grab and held.grab[2]==grab) then
  local w=function(rag,...) if owns(rag) then return end return grab(rag,...) end
  held.grab={grab,w} RPE_WOUND_GRAB.trigger=w
 end
 local hooks=hook.GetTable()[E.CLAMP_EVENT]
 local clamp=hooks and hooks[E.CLAMP_NAME]
 if isfunction(clamp) and not (held.clamp and held.clamp[2]==clamp) then
  local w=function(ent,rag,...) if owns(rag) then return end return clamp(ent,rag,...) end
  held.clamp={clamp,w} hook.Add(E.CLAMP_EVENT,E.CLAMP_NAME,w)
 end
 if M.Driven then for ent in pairs(M.Driven()) do if owns(ent) then E.Claim(ent) end end end
 if M.Characters then for ent in pairs(M.Characters()) do
  if owns(ent) then E.Claim(ent) else E.Release(ent) end
 end end
 return true
end
-- EEER's own functions back, where they are still the wrappers.
function E.Unwrap()
 for ent in pairs(claimed) do E.Release(ent) end
 for id,g in pairs(guards) do
  if g.event then
   local t=hook.GetTable()[g.event]
   if t and t[g.name]==g.wrapper then hook.Add(g.event,g.name,g.original) end
  elseif g.table[g.name]==g.wrapper then g.table[g.name]=g.original end
  guards[id]=nil
 end
 written=setmetatable({},{__mode='k'})
 for name,pair in pairs(held) do
  if name=='clamp' then
   local hooks=hook.GetTable()[E.CLAMP_EVENT]
   if hooks and hooks[E.CLAMP_NAME]==pair[2] then hook.Add(E.CLAMP_EVENT,E.CLAMP_NAME,pair[1]) end
  elseif name=='grab' then
   if istable(RPE_WOUND_GRAB) and RPE_WOUND_GRAB.trigger==pair[2] then RPE_WOUND_GRAB.trigger=pair[1] end
  elseif _G[name]==pair[2] then _G[name]=pair[1] end
  held[name]=nil
 end
end
function E.Wrapped() local n=0 for _ in pairs(held) do n=n+1 end return n end
-- A corpse the engine moves as it dies, before add-ons are told of it: EEER's own marks that its death motion, its
-- activity's continuation and its stiffness are done.
function E.Dying(rag)
 if not (E.Present() and IsValid(rag)) then return end
 rag.RPE_ActivityContinuationConsidered=true rag.RPE_DeathMotionConsidered=true rag.RPE_DeathStiffStarted=true
end
return E
