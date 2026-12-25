-- The life layer beside the Workshop's Enhanced Entity Animation and Expression Response (EEER, item 3667904171): every
-- character the layer owns (Life.Owns) is left alone by it, everybody else stays its. An EEER that asks by itself says so with
-- the global RPE_ASKS_OWNER; for one that does not, this puts a question before the functions through which it touches an
-- entity. Server only, and nothing at all where EEER is not.
--
-- What concerns a player as a player stays EEER's: the death camera, the corpse of their own, steering it.
-- The first start beside EEER takes over, once, the few of its settings that have a like here and that somebody changed.
local Life=mmdhl.life
local E=Life.eeer or {} Life.eeer=E
local FILE='ragdoll_pain_expression_transition_sv.lua'
function E.Present() return isfunction(RPE_RegisterSpawnedRagdollSupport) and isfunction(RPE_ConfirmRagdollOrigin) end
function E.Asks() return (tonumber(RPE_ASKS_OWNER) or 0)>=1 end
local clearing=setmetatable({},{__mode='k'})
local function ours(ent) return not clearing[ent] and Life.Owns(ent) end
-- A function of EEER's own, not somebody's wrapper round it.
local function bare(f) local i=debug.getinfo(f,'S') local src=i and i.short_src or '' return src:find(FILE,1,true)~=nil or src:find('rpe/',1,true)~=nil end
-- id -> {wrapper=, table=, name=, original=} of what stands in EEER's place. The Dynamic Active Ragdoll has wrappers of its own
-- (active_eeer.lua) and renews them every two seconds; each goes round the other once, and that is enough.
local held={}
E.held=held
local function guard(t,name,id,answer,which)
 if not istable(t) or not isfunction(t[name]) then return end
 local f,h=t[name],held[id]
 if h and (h.wrapper==f or not bare(f)) then return end
 which=which or 1
 local function wrapper(a,b,...)
  local ent=a if which==2 then ent=b end
  if ours(ent) or which==3 and ours(b) then return answer end
  if name=='RPE_SetExpressionFlex' and E.Note then E.Note(ent,b,...) end
  return f(a,b,...)
 end
 held[id]={wrapper=wrapper,table=t,name=name,original=f}
 t[name]=wrapper
end
local HOOKS={{'EntityTakeDamage','RPE_Transition_Damage'},{'EntityTakeDamage','RPE_Transition_RagdollDamage'},{'EntityTakeDamage','GSL_Ragdoll_DEATH_EXPRESS'}}
local function guardHook(event,name)
 local list=hook.GetTable()[event] local f=list and list[name]
 if not isfunction(f) then return end
 local id=event..'/'..name local h=held[id]
 if h and (h.wrapper==f or not bare(f)) then return end
 local function wrapper(ent,...)
  if ours(ent) then
   -- (EEER makes sure here that a player leaves a ragdoll it can steer.)
   local own=RPE_PLAYER_RAGDOLL
   if ent:IsPlayer() and istable(own) and isfunction(own.enabled) and isfunction(own.configure) and own.enabled() then own.configure(ent) end
   return
  end
  return f(ent,...)
 end
 held[id]={wrapper=wrapper,event=event,name=name,original=f}
 hook.Add(event,name,wrapper)
end
function E.Wrap()
 if not E.Present() or E.Asks() then return false end
 for _,name in ipairs({'RPE_CanManageRagdollPersistentSupport','RPE_CanAffectRagdollWithoutBudget','RPE_ProcessBudgetAllowsEntity','RPE_QueueSpawnedRagdollSupport','RPE_RegisterSpawnedRagdollSupport',
  'RPE_ApplyRagdollPhysTable','RPE_ApplyRagdollBuoyancy','RPE_StartDeathStiffController','RPE_RegisterRagdollCollisionFilter','RPE_RegisterGripRagdoll','RPE_SetExpressionFlex','register_eye_track_entity','apply_eye_tracking'}) do guard(_G,name,name,false) end
 for _,name in ipairs({'can_affect','register_entity','on_damage','update'}) do guard(RPE_LIVING_BODY,name,'body.'..name,false) end
 for _,name in ipairs({'acquire','allow_write'}) do guard(RPE_LIVING_FACE,name,'face.'..name,false) end
 guard(RPE_RANDOM_TWITCH,'apply_pulse','twitch.pulse',false) guard(RPE_RANDOM_TWITCH,'register','twitch.register',false)
 guard(RPE_MUSCLE_REFLEX,'apply','reflex.apply',false) guard(RPE_MUSCLE_REFLEX,'register','reflex.register',false)
 guard(RPE_WOUND_GRAB,'trigger','grab.trigger',nil) guard(RPE_WOUND_GRAB,'schedule_constraint_clear','grab.clear',nil)
 guard(RPE_SOUND,'register_impact_ragdoll','sound.impact',false) guard(RPE_SOUND,'play_death','sound.death',nil,3)
 guard(RPE_HEADSHOT,'on_living_damage','head.living',false)
 -- (These two name who died first and the corpse second.)
 guard(RPE_ACTIVITY_CONTINUATION,'consider','activity.consider',false,3) guard(RPE_DEATH_MOTION,'consider','motion.consider',false,3)
 for _,h in ipairs(HOOKS) do guardHook(h[1],h[2]) end
 return true
end
function E.Unwrap()
 for id,h in pairs(held) do
  if h.event then local list=hook.GetTable()[h.event] if list and list[h.name]==h.wrapper then hook.Add(h.event,h.name,h.original) end
  elseif h.table[h.name]==h.wrapper then h.table[h.name]=h.original end
  held[id]=nil
 end
end
-- What EEER had on an entity before it was ours goes, once.
local function clear(ent)
 clearing[ent]=true
 local ok,err=pcall(function()
  if ent:IsRagdoll() then
   if isfunction(RPE_RestoreRagdollPhysTable) then RPE_RestoreRagdollPhysTable(ent) end
   if isfunction(RPE_ClearRagdollRuntimeSupport) then RPE_ClearRagdollRuntimeSupport(ent) end
  else
   local living=RPE_LIVING_BODY local i=ent:EntIndex()
   local st=istable(living) and istable(living.states) and living.states[i]
   if st and st.ent==ent then if st.wasActive and isfunction(living.reset) then living.reset(ent,st) end living.states[i]=nil end
   local face=RPE_LIVING_FACE
   if istable(face) and istable(face.leases) and face.leases[ent] and isfunction(face.release) then face.release(ent,'model hotloader') end
  end
  local eyes=istable(EYE_TRACK_STATES) and EYE_TRACK_STATES[ent]
  if eyes and isfunction(reset_eye_track) then reset_eye_track(ent,nil,eyes) EYE_TRACK_STATES[ent]=nil end
 end)
 clearing[ent]=nil
 if not ok then ErrorNoHalt('[Model Hotloader life] EEER: '..tostring(err)..'\n') end
end
-- Whether EEER has, or had, a ragdoll. (One it never served is not touched by our clearing either: EEER's own clean-up writes
-- its lift and a shape or two.)
local function touched(ent)
 if not ent:IsRagdoll() then return true end
 return ent.RPE_SpawnSupportRegistered==true or ent.RPE_PhysTableApplied~=nil or ent.RPE_CollisionManaged~=nil or istable(EYE_TRACK_STATES) and EYE_TRACK_STATES[ent]~=nil
end
-- The switch turned off and on again beside EEER: an expression EEER still holds on a ragdoll goes, and what was there before it
-- comes back. What somebody posed meanwhile, with whatever tool, is theirs and stays: so only what EEER's own setter wrote, and
-- nobody after it, is put back. (Fingers and eyes EEER lets go of itself.)
local before,wrote=setmetatable({},{__mode='k'}),setmetatable({},{__mode='k'})
-- What EEER's setter writes on one of ours that it may have at the moment: with the layer off (listen), or with the switch of her kind
-- off (the guard's own wrapper, which stays then).
function E.Note(ent,shape,value)
 if not (IsValid(ent) and isnumber(shape) and ent:IsRagdoll() and mmdhl.IsMMD(ent)) then return end
 local w=wrote[ent] if not w then w={} wrote[ent]=w end
 w[shape]=tonumber(value)
end
local listening
local function listen(on)
 if listening then if RPE_SetExpressionFlex==listening.wrapper then RPE_SetExpressionFlex=listening.original end listening=nil end
 if not on or not isfunction(RPE_SetExpressionFlex) then return end
 local f=RPE_SetExpressionFlex
 local function wrapper(ent,shape,value,...)
  E.Note(ent,shape,value)
  return f(ent,shape,value,...)
 end
 listening={wrapper=wrapper,original=f}
 RPE_SetExpressionFlex=wrapper
end
local function remember(ent)
 if not ent:IsRagdoll() then return end
 local kept={} for i=0,ent:GetFlexNum()-1 do local v=ent:GetFlexWeight(i) if v~=0 then kept[i]=v end end
 before[ent],wrote[ent]=kept,nil
end
-- Whose each shape is, before EEER clears; then what is to be there. {shape = weight}
local function faceOf(ent)
 local w,kept=wrote[ent],before[ent] wrote[ent],before[ent]=nil,nil
 if not w then return nil end
 local want={}
 for shape,value in pairs(w) do local now=ent:GetFlexWeight(shape) if value and math.abs(now-value)<.02 then want[shape]=kept and kept[shape] or 0 else want[shape]=now end end
 return want
end
local function back(ent)
 if not IsValid(ent) then return end
 if ent:IsRagdoll() then if isfunction(RPE_QueueSpawnedRagdollSupport) then RPE_QueueSpawnedRagdollSupport(ent,false) end return end
 if not (ent:IsNPC() or ent:IsPlayer()) then return end
 if isfunction(register_eye_track_entity) then register_eye_track_entity(ent) end
 if istable(RPE_LIVING_BODY) and isfunction(RPE_LIVING_BODY.register_entity) then RPE_LIVING_BODY.register_entity(ent) end
end
local function owned(ent,mine)
 if not E.Present() or E.Asks() or not IsValid(ent) then return end
 if mine then
  E.Wrap()
  local want=ent:IsRagdoll() and faceOf(ent) or nil
  if touched(ent) then clear(ent) end
  if want then for shape,value in pairs(want) do if math.abs(ent:GetFlexWeight(shape)-value)>1e-3 then ent:SetFlexWeight(shape,value) end end end
 else if Life.switching then remember(ent) end timer.Simple(0,function() back(ent) end) end
end

-- Settings somebody changed there: EEER's variable, its default, ours, and how the one becomes the other. -------------------------
E.TAKEN='mmd_hotloader/life_eeer.json'
E.LIKE={
 -- How well a ragdoll floats: its share of what the engine gives (EEER's own default lifts by 1.3).
 {'sv_rpe_ragdoll_phys_buoyancy',1.3,'mmdhl_life_float',function(v) return v*100 end},
 -- What a body weighs, against the 57 kg of its table.
 {'sv_rpe_ragdoll_phys_reference_mass',57,'mmdhl_life_weight',function(v) return v/57*100 end},
}
-- What comes after a deadly hit (since 24 December 2026; ADR 0564): whoever had switched one of these off there finds it off here.
E.LIKE_AFTER={
 {'sv_rpe_random_twitch_enable',1,'mmdhl_life_twitch',function(v) return v*100 end},
 {'sv_rpe_activity_continue_enable',1,'mmdhl_life_run_on',function(v) return v end},
 {'sv_rpe_headshot_enable',1,'mmdhl_life_headshot',function(v) return v end},
 {'sv_rpe_ragdoll_passive_hit_enable',1,'mmdhl_life_reactions',function(v) return v*100 end},
}
-- (The active ragdoll's own pair: how long pain is shown.)
E.LIKE_ACTIVE={{'mmdhl_active_ragdoll_pain_time',28,'mmdhl_life_lasting',function(v) return v/28*100 end}}
function E.TakeOver()
 -- (Done is each part once. EEER's own only when it is there: whoever switches it on later is asked then.)
 local done=util.JSONToTable(file.Read(E.TAKEN,'DATA') or '') if not istable(done) then done={} end
 local there=E.Present()
 if done.active and (done.eeer and done.after or not there) then return end
 local took=istable(done.took) and done.took or {}
 local function take(list)
  for _,l in ipairs(list) do
   local theirs,mine=GetConVar(l[1]),GetConVar(l[3])
   local v=theirs and tonumber(theirs:GetString())
   if v and mine and math.abs(v-l[2])>1e-3 and tonumber(mine:GetString())==tonumber(Life.DEFAULTS[l[3]]) then
    local to=math.Clamp(math.Round(l[4](v)),mine:GetMin() or 0,mine:GetMax() or 300)
    mine:SetString(tostring(to)) took[l[3]]=to
   end
  end
 end
 if there and not done.eeer then take(E.LIKE) end
 if there and not done.after then take(E.LIKE_AFTER) end
 if not done.active then take(E.LIKE_ACTIVE) end
 file.CreateDir('mmd_hotloader') file.Write(E.TAKEN,util.TableToJSON({version=1,active=true,eeer=done.eeer or there,after=done.after or there,took=took}))
 return took
end

hook.Add('EEERInjuryVoiceShouldPlay','MMDHL.Life',function(ent) if Life.Owns(ent) then return false end end)
local function start() E.TakeOver() if Life.active then E.Wrap() elseif E.Present() and not E.Asks() then listen(true) end end
hook.Add('InitPostEntity','MMDHL.LifeEEER',start)
hook.Add('OnReloaded','MMDHL.LifeEEER',function() if Life.active then E.Wrap() end end)
Life.parts[#Life.parts+1]={
 on=function()
  listen(false)
  hook.Add('MMDHLLifeOwns','MMDHL.LifeEEER',owned) E.Wrap()
  -- (Who is here already was told of before this could listen.)
  if Life.switching then for ent in pairs(Life.cast or {}) do owned(ent,true) end end
 end,
 off=function() hook.Remove('MMDHLLifeOwns','MMDHL.LifeEEER') E.Unwrap() if E.Present() and not E.Asks() then listen(true) end end}
