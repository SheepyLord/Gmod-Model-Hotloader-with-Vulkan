-- The GMA keeps its class definitions outside the automatic searches for
-- entities, weapons and tools. Otherwise a disabled, still-mounted RTX copy
-- can shadow them by filename. Register the public names once, in the realm
-- that selected this edition. Saves, dupes and scripted tools keep their IDs.
local base='mmdhl_vanilla/'
if SERVER then
 AddCSLuaFile()
 AddCSLuaFile(base..'weapons/gmod_tool/stools/mmdhl_prop.lua')
 AddCSLuaFile(base..'weapons/gmod_tool/stools/mmdhl_separator.lua')
end
local function definition(kind,path,value)
 local old=_G[kind]
 _G[kind]=value
 local ok,why=pcall(include,base..path)
 _G[kind]=old
 if not ok then error(why,0) end
 return value
end

local function entity(name,path)
 local ent=definition('ENT',path,{ClassName=name,Folder=base..'entities/'..name})
 scripted_ents.Register(ent,name)
end
local entry=SERVER and '/init.lua' or '/cl_init.lua'
entity('mmdhl_prop','entities/mmdhl_prop'..entry)
entity('mmdhl_ragdoll','entities/mmdhl_ragdoll'..entry)
entity('mmdhl_attach_link','entities/mmdhl_attach_link.lua')
weapons.Register(definition('SWEP','weapons/weapon_mmdhl.lua',{
 Base='weapon_base',Primary={},Secondary={},ClassName='weapon_mmdhl'
}),'weapon_mmdhl')

-- Sandbox has no public constructor after it has loaded its tools. Its tools
-- share a prototype with Create(), the same one used during registration.
local function registerTools(weapon,name)
 if name~='gmod_tool' or not weapon or not istable(weapon.Tool) then return end
 local prototype
 for _,tool in pairs(weapon.Tool) do
  local t=istable(tool) and getmetatable(tool)
  if istable(t) and isfunction(t.Create) and isfunction(t.CreateConVars) then prototype=t break end
 end
 if not prototype then return end
 for _,mode in ipairs({'mmdhl_prop','mmdhl_separator'}) do
  if not weapon.Tool[mode] then
   local t=prototype:Create()
   t.Mode=mode
   definition('TOOL','weapons/gmod_tool/stools/'..mode..'.lua',t)
   t:CreateConVars()
   if hook.Run('PreRegisterTOOL',t,mode)~=false then weapon.Tool[mode]=t end
  end
 end
end
hook.Add('PreRegisterSWEP','MMDHL.StandaloneTools',registerTools)
registerTools(weapons.GetStored('gmod_tool'),'gmod_tool')
