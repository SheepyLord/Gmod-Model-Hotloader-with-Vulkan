-- The Dynamic Active Ragdoll settings (ADR 0303, ADR 0305, ADR 0307): a sub-tab of the Model Hotloader library's Physics & Performance
-- tab and a section of the Utilities Characters page, the same rows on both through physics_settings.lua's
-- mmdhl.SettingsTab and mmdhl.SettingsForm. Every setting is the server's (active.lua M.SETTINGS, replicated): only
-- the game's host changes them, everyone else sees them greyed.
local L=mmdhl.L
local M=mmdhl.active
if not (M and M.SETTINGS) then return end
local function host() return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsListenServerHost()) end
local defaults={}
for _,d in ipairs(M.SETTINGS) do defaults[d[1]]=d[2] end
-- A slider's knob and text box take input whatever the slider's own state: (dis)able them all.
local function enable(p,on)
 p:SetEnabled(on)
 for _,child in ipairs(p.GetChildren and p:GetChildren() or {}) do enable(child,on) end
end
-- A server setting's row: only the host changes it.
local function serverRow(p)
 local think=p.Think
 p.Think=function(self)
  if think then think(self) end
  local on=host()
  if self.MMDHLHost~=on then self.MMDHLHost=on enable(self,on) self:SetAlpha(on and 255 or 120) end
 end
 return p
end
local function slider(ui,cvar,label,min,max,decimals,hint)
 local p=ui.number(label,min,max,decimals,hint) p:SetConVar(cvar) p:SetDefaultValue(tonumber(defaults[cvar])) return p
end
-- A server setting with a few named values: choices {{text, value}}, shown as the server has it.
local function choice(ui,cvar,label,hint,choices)
 local p=serverRow(ui.combo(label,hint))
 for _,c in ipairs(choices) do p:AddChoice(c[1],c[2]) end
 p.OnSelect=function(_,_,_,value) if host() then RunConsoleCommand(cvar,tostring(value)) end end
 local think=p.Think
 p.Think=function(self)
  if think then think(self) end
  local c=GetConVar(cvar) local value=c and c:GetInt() or tonumber(defaults[cvar])
  if self.MMDHLShown~=value and not self:IsMenuOpen() then
   self.MMDHLShown=value
   for _,one in ipairs(choices) do if one[2]==value then self:SetValue(one[1]) end end
  end
 end
 return p
end
-- What the server says of the engine (active.lua's status): on, off, no module, or why it did not start.
local function statusText()
 local c=GetConVar('mmdhl_active_ragdoll') local wanted=c and c:GetBool() or false
 local said=GetGlobal2String('MMDHLActiveStatus','')
 if not wanted then return L'active.status.off',false end
 -- (On, and nobody there yet: nothing is loaded.)
 if said=='on' and not GetGlobal2Bool('MMDHLActiveAwake',false) then return L'active.status.starting',false end
 if said=='on' then return L'active.status.on',true end
 if said=='no_module' then return L'active.status.no_module',false end
 if said=='' or said=='off' then return L'active.status.starting',false end
 return L('active.status.error',{reason=said}),false
end
local faceLabels={
 behaviour={'Character behaviour'},
 attention={'Attention and posture'},
 expression_group={'Expressions and reactions'},
 attention_arc={'Side vision (degrees)','How far to either side a player can attract attention. A tracked player can move slightly beyond this angle.'},
 head_yaw={'Head turn (degrees)','Maximum head turn to either side.'},
 head_pitch={'Head tilt (degrees)','Maximum head tilt up or down.'},
 look_speed={'Head turn speed','Maximum head movement in degrees per second.'},
 body_follow={'Torso follow (%)','How much of a large sideways or vertical look the upper body follows.'},
 ground_writhe={'Ground writhe (%)','Strength of small limb movements while down. Zero lets the body rest.'},
 idle={'Idle expressions and movement','Blink, breathe and turn toward nearby players while at ease.'},
 hit_hold={'Hit expression hold','Extra seconds to hold the impact expression before it eases into soreness.'},
 pain_time={'Bullet pain recovery','Typical seconds a softer pained expression lasts after a bullet hit. Strong hits last longer.'},
 face_hit_style={'Hit expression','A hit briefly leads the face and blends back. Dynamic varies the expression by damage. Rapid hits strengthen the same reaction.'},
 hit_dynamic={'Dynamic'},
 hit_wince={'Wince'},
 hit_grit={'Grit teeth'},
 hit_gasp={'Gasp'},
 hit_shout={'Shout'},
 leg_self_collision={'Leg self-collision','Choose how the legs contact the character’s own body. Delirium handles these contacts during balance by default.'},
 leg_internal={'Delirium (internal)'},
 leg_source={'Source (model collision pairs)'},
 leg_off={'Off'},
 fatigue_delay={'Full resistance (seconds)','A held limb keeps full resistance for this long. Leg fatigue starts when the body is carried or a joint is frozen.'},
 fatigue_time={'Time to exhaustion (seconds)','Loaded limbs relax over this interval. Feet on the ground keep supporting the character. Zero disables fatigue.'},
 eye_horizontal={'Horizontal eye travel','Side-to-side gaze multiplier. 1.0 uses the original travel.'},
 eye_vertical={'Vertical eye travel','Up and down gaze multiplier. 1.0 uses the original travel.'},
 eye_moveback={'Eye move-back','Eye bone retreat in Source units on rigs without four authored gaze shapes. Models with all four use their own depth.'},
 eye_speed={'Gaze speed','Maximum eye movement in degrees per second.'},
 eye_hold={'Target hold (seconds)','Minimum time before another nearby player can take the current target’s place.'},
 gun_controls={'Hold Use and move the mouse to rotate. Right-click freezes the joint. Reload releases it.'},
 face={'Face corrections','Add a small expression while the active ragdoll reacts. Turning this off restores the underlying face and gaze.'},
 face_strength={'Overall expression strength','Scale all facial corrections. Zero restores the underlying expression.'},
 face_pain={'Pain','Strength of the expression after an injury.'},
 face_strain={'Strain','Strength of the expression while held by the physics gun.'},
 face_fear={'Fear','Strength of the expression when carried off the ground.'},
 face_effort={'Effort','Strength of the expression while getting up.'},
 face_dying={'Dying','Strength of the final expression before the face is released.'},
 eyes={'Track with the eyes','Let the eyes follow a nearby target during a reaction.'},
 eye_range={'Eye tracking range','Maximum distance to any eye target, in Source units.'},
 face_eeer={'Allow EEER facial animation','Optional facial animation from EEER between hits. Dynamic Active Ragdoll owns the face and gaze by default.'},
}
-- i18n-keys: active.attention active.attention_arc active.attention_arc.tooltip active.behaviour
-- i18n-keys: active.body_follow active.body_follow.tooltip active.expression_group active.eye_hold
-- i18n-keys: active.eye_hold.tooltip active.eye_horizontal active.eye_horizontal.tooltip active.eye_moveback
-- i18n-keys: active.eye_moveback.tooltip active.eye_range active.eye_range.tooltip active.eye_speed
-- i18n-keys: active.eye_speed.tooltip active.eye_vertical active.eye_vertical.tooltip active.eyes
-- i18n-keys: active.eyes.tooltip active.face active.face.tooltip active.face_dying
-- i18n-keys: active.face_dying.tooltip active.face_eeer active.face_eeer.tooltip active.face_effort
-- i18n-keys: active.face_effort.tooltip active.face_fear active.face_fear.tooltip active.face_hit_style
-- i18n-keys: active.face_hit_style.tooltip active.face_pain active.face_pain.tooltip active.face_strain
-- i18n-keys: active.face_strain.tooltip active.face_strength active.face_strength.tooltip active.fatigue_delay
-- i18n-keys: active.fatigue_delay.tooltip active.fatigue_time active.fatigue_time.tooltip active.ground_writhe
-- i18n-keys: active.ground_writhe.tooltip active.gun_controls active.head_pitch active.head_pitch.tooltip
-- i18n-keys: active.head_yaw active.head_yaw.tooltip active.hit_dynamic active.hit_gasp
-- i18n-keys: active.hit_grit active.hit_hold active.hit_hold.tooltip active.hit_shout
-- i18n-keys: active.hit_wince active.idle active.idle.tooltip active.leg_internal
-- i18n-keys: active.leg_off active.leg_self_collision active.leg_self_collision.tooltip active.leg_source
-- i18n-keys: active.look_speed active.look_speed.tooltip active.pain_time active.pain_time.tooltip
local function faceText(name,tooltip)
 local key='active.'..name..(tooltip and '.tooltip' or '')
 local value=L(key)
 if not value or value=='mmdhl.'..key or value==key then return faceLabels[name][tooltip and 2 or 1] end
 return value
end
local function rows(ui)
 if not ui.form then ui.text(L'active.title',true) end
 ui.text(L'active.intro')
 local status=ui.status()
 status.Think=function(p)
  if (p.nextUpdate or 0)>RealTime() then return end p.nextUpdate=RealTime()+.5
  local text,on=statusText()
  p:SetText(text..(host() and '' or '  ·  '..L'physics_editor.anatomy.host_only'))
  p:SetTextColor(on and Color(36,120,64) or ui.muted)
 end
 serverRow(ui.check('mmdhl_active_ragdoll',L'active.enable',L'active.enable.tooltip'))
 ui.text(L'active.living',true)
 choice(ui,'mmdhl_active_ragdoll_npcs',L'active.npcs',L'active.npcs.tooltip',{{L'active.npcs.every',2},{L'active.npcs.kill',1},{L'active.npcs.none',0}})
 serverRow(slider(ui,'mmdhl_active_ragdoll_min_damage',L'active.min_damage',0,100,0,L'active.min_damage.tooltip'))
 -- How it reacts (ADR 0307): by the weapon, the character and the moment, and to shots that only pass.
 serverRow(ui.check('mmdhl_active_ragdoll_variety',L'active.variety',L'active.variety.tooltip'))
 choice(ui,'mmdhl_active_ragdoll_near_miss',L'active.near_miss',L'active.near_miss.tooltip',
  {{L'active.near_miss.driven',1},{L'active.near_miss.all',2},{L'active.near_miss.none',0}})
 -- What a hit leaves (ADR 0310): a flinch for a light one, the time it stays unsteady, and the wounds that last.
 serverRow(slider(ui,'mmdhl_active_ragdoll_flinch',L'active.flinch',0,60,0,L'active.flinch.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_linger',L'active.linger',0,60,0,L'active.linger.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_knockdown',L'active.knockdown',0,95,0,L'active.knockdown.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_wounded',L'active.wounded',0,95,0,L'active.wounded.tooltip'))
 serverRow(ui.check('mmdhl_active_ragdoll_limbs',L'active.limbs',L'active.limbs.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_getup',L'active.getup',.5,30,1,L'active.getup.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_blend',L'active.blend',0,2,2,L'active.blend.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_corpse_time',L'active.corpse_time',0,600,0,L'active.corpse_time.tooltip'))
 -- The weapon it holds, whoever hit it, and its fingers (ADR 0307).
 ui.text(L'active.hands',true)
 choice(ui,'mmdhl_active_ragdoll_weapons',L'active.weapons',L'active.weapons.tooltip',
  {{L'active.weapons.size',1},{L'active.weapons.keep',0},{L'active.weapons.drop',2}})
 choice(ui,'mmdhl_active_ragdoll_aim',L'active.aim',L'active.aim.tooltip',
  {{L'active.aim.point',1},{L'active.aim.fire',2},{L'active.aim.look',0}})
 serverRow(ui.check('mmdhl_active_ragdoll_fingers',L'active.fingers',L'active.fingers.tooltip'))
 ui.advanced(faceText('behaviour'))
 ui.text(faceText('attention'),true)
 serverRow(ui.check('mmdhl_active_ragdoll_idle',faceText('idle'),faceText('idle',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_attention_arc',faceText('attention_arc'),30,165,0,faceText('attention_arc',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_head_yaw',faceText('head_yaw'),0,85,0,faceText('head_yaw',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_head_pitch',faceText('head_pitch'),0,55,0,faceText('head_pitch',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_look_speed',faceText('look_speed'),10,180,0,faceText('look_speed',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_body_follow',faceText('body_follow'),0,100,0,faceText('body_follow',true)))
 serverRow(ui.check('mmdhl_active_ragdoll_eyes',faceText('eyes'),faceText('eyes',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_range',faceText('eye_range'),0,4000,0,faceText('eye_range',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_horizontal',faceText('eye_horizontal'),0,2,2,faceText('eye_horizontal',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_vertical',faceText('eye_vertical'),0,2,2,faceText('eye_vertical',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_moveback',faceText('eye_moveback'),-0.25,1,2,faceText('eye_moveback',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_speed',faceText('eye_speed'),5,240,0,faceText('eye_speed',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_eye_hold',faceText('eye_hold'),0,8,2,faceText('eye_hold',true)))
 ui.text(faceText('expression_group'),true)
 serverRow(slider(ui,'mmdhl_active_ragdoll_ground_writhe',faceText('ground_writhe'),0,100,0,faceText('ground_writhe',true)))
 serverRow(ui.check('mmdhl_active_ragdoll_face',faceText('face'),faceText('face',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_strength',faceText('face_strength'),0,100,0,faceText('face_strength',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_hit_hold',faceText('hit_hold'),0,4,1,faceText('hit_hold',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_pain_time',faceText('pain_time'),0,45,1,faceText('pain_time',true)))
 choice(ui,'mmdhl_active_ragdoll_face_hit_style',faceText('face_hit_style'),faceText('face_hit_style',true),{
  {faceText('hit_dynamic'),0},{faceText('hit_wince'),1},{faceText('hit_grit'),2},{faceText('hit_gasp'),3},{faceText('hit_shout'),4}})
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_pain',faceText('face_pain'),0,100,0,faceText('face_pain',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_strain',faceText('face_strain'),0,100,0,faceText('face_strain',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_fear',faceText('face_fear'),0,100,0,faceText('face_fear',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_effort',faceText('face_effort'),0,100,0,faceText('face_effort',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_face_dying',faceText('face_dying'),0,100,0,faceText('face_dying',true)))
 serverRow(ui.check('mmdhl_active_ragdoll_face_eeer',faceText('face_eeer'),faceText('face_eeer',true)))
 ui.main()
 ui.text(L'active.ragdolls',true)
 ui.text(L'active.ragdolls.help')
 serverRow(slider(ui,'mmdhl_active_ragdoll_health',L'active.health',0,1000,0,L'active.health.tooltip'))
 ui.text(L'active.body',true)
 serverRow(slider(ui,'mmdhl_active_ragdoll_strength',L'active.strength',10,300,0,L'active.strength.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_force',L'active.force',0,300,0,L'active.force.tooltip'))
 serverRow(ui.check('mmdhl_active_ragdoll_headshots',L'active.headshots',L'active.headshots.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_max',L'active.max',1,16,0,L'active.max.tooltip'))
 -- (Each player's own, for every character: seen.lua.)
 if GetConVar('mmdhl_keep_drawn') then ui.check('mmdhl_keep_drawn',L'active.keep_drawn',L'active.keep_drawn.tooltip') end
 -- What touches a character: its body shapes, a player's run into it, the physics gun (ADR 0305).
 ui.text(L'active.contact',true)
 -- The game's own physics moves the body, and what it does in deep water (ADR 0310).
 serverRow(ui.check('mmdhl_active_ragdoll_drive',L'active.drive',L'active.drive.tooltip'))
 serverRow(ui.check('mmdhl_active_ragdoll_swim',L'active.swim',L'active.swim.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_shapes',L'active.shapes',0,32,0,L'active.shapes.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_shape_range',L'active.shape_range',100,10000,0,L'active.shape_range.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_touch',L'active.touch',0,200,0,L'active.touch.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_shove',L'active.shove',0,1000,0,L'active.shove.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_impact',L'active.impact',0,500,0,L'active.impact.tooltip'))
 choice(ui,'mmdhl_active_ragdoll_leg_self_collision',faceText('leg_self_collision'),faceText('leg_self_collision',true),{
  {faceText('leg_internal'),M.LEG_INTERNAL},{faceText('leg_source'),M.LEG_SOURCE},{faceText('leg_off'),M.LEG_OFF}})
 serverRow(ui.check('mmdhl_active_ragdoll_physgun',L'active.physgun',L'active.physgun.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_struggle',L'active.struggle',0,100,0,L'active.struggle.tooltip'))
 -- Somebody who stands on one of them, and those that hate the player (ADR 0563).
 serverRow(slider(ui,'mmdhl_active_ragdoll_push',L'active.push',0,100,0,L'active.push.tooltip'))
 serverRow(ui.check('mmdhl_active_ragdoll_hostile',L'active.hostile',L'active.hostile.tooltip'))
 ui.text(faceText('gun_controls'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_fatigue_delay',faceText('fatigue_delay'),0,60,1,faceText('fatigue_delay',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_fatigue_time',faceText('fatigue_time'),0,60,1,faceText('fatigue_time',true)))
 serverRow(slider(ui,'mmdhl_active_ragdoll_pull',L'active.pull',10,500,0,L'active.pull.tooltip'))
 -- The walls round a body, and the glass it may go through (ADR 0307).
 serverRow(ui.check('mmdhl_active_ragdoll_walls',L'active.walls',L'active.walls.tooltip'))
 serverRow(slider(ui,'mmdhl_active_ragdoll_glass',L'active.glass',0,500,0,L'active.glass.tooltip'))
 ui.advanced(L'active.more')
 serverRow(ui.check('mmdhl_active_ragdoll_step_limit',L'active.step_limit',L'active.step_limit.tooltip'))
 serverRow(ui.check('mmdhl_active_ragdoll_debug',L'active.debug',L'active.debug.tooltip'))
 ui.main()
 ui.action(L'active.restore',function()
  local drawn=GetConVar('mmdhl_keep_drawn') if drawn then RunConsoleCommand('mmdhl_keep_drawn',drawn:GetDefault()) end
  if not host() then return end
  for _,d in ipairs(M.SETTINGS) do RunConsoleCommand(d[1],d[2]) end
 end)
 ui.text(L'active.restore.help')
 ui.text(L'active.credit')
end
-- The library's Physics & Performance sub-tab (ui.lua builds it when it is first shown).
function mmdhl.BuildActiveSettings(parent,s,fonts,styleChoices)
 local ui=mmdhl.SettingsTab(parent,s,fonts,styleChoices)
 rows(ui)
 return ui.root
end
-- The section of the Utilities Characters page (ui.lua's PopulateToolMenu).
function mmdhl.BuildActiveSettingsForm(form) rows(mmdhl.SettingsForm(form)) end
