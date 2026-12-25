-- The companion makes this decision for the current start, before autorun.
-- A subscription, a disabled loader or yesterday's report is not an RTX session.
if type(NativeLoaderRTXStart)=='function' and NativeLoaderRTXStart() then return end
if mmdhl and mmdhl.Standalone then return end
mmdhl=mmdhl or {}
mmdhl.Standalone=true
if SERVER then
    AddCSLuaFile()
    AddCSLuaFile('mmdhl/client.lua')
    AddCSLuaFile('mmdhl/ui.lua')
    AddCSLuaFile('mmdhl/library.lua')
    AddCSLuaFile('mmdhl/entity_editor.lua')
    AddCSLuaFile('mmdhl/debug.lua')
    AddCSLuaFile('mmdhl/menu.lua')
    AddCSLuaFile('mmdhl/carrier.lua')
    AddCSLuaFile('mmdhl/bone_pose.lua')
    AddCSLuaFile('mmdhl/actors.lua')
    AddCSLuaFile('mmdhl/first_person.lua')
    AddCSLuaFile('mmdhl/sharing.lua')
    AddCSLuaFile('mmdhl/scene_sharing.lua')
    AddCSLuaFile('mmdhl/native_render.lua')
    AddCSLuaFile('mmdhl/faceposer.lua')
    AddCSLuaFile('mmdhl/native_tools.lua')
    AddCSLuaFile('mmdhl/materials.lua')
    AddCSLuaFile('mmdhl/settings.lua')
    AddCSLuaFile('mmdhl/performance.lua')
    AddCSLuaFile('mmdhl/physics_settings.lua')
    AddCSLuaFile('mmdhl/physics_lod.lua')
    AddCSLuaFile('mmdhl/secondary_water.lua')
    AddCSLuaFile('mmdhl/server_settings.lua')
    AddCSLuaFile('mmdhl/seen.lua')
    AddCSLuaFile('mmdhl/instances.lua')
    AddCSLuaFile('mmdhl/client_ragdolls.lua')
    AddCSLuaFile('mmdhl/player_copies.lua')
    AddCSLuaFile('mmdhl/persistence.lua')
    AddCSLuaFile('mmdhl/secondary_backend.lua')
    AddCSLuaFile('mmdhl/secondary_collision.lua')
    AddCSLuaFile('mmdhl/physics_reset.lua')
    AddCSLuaFile('mmdhl/collision_editor.lua')
    AddCSLuaFile('mmdhl/props/shared.lua')
    AddCSLuaFile('mmdhl/props/collision.lua')
    AddCSLuaFile('mmdhl/props/render.lua')
    AddCSLuaFile('mmdhl/props/library.lua')
    AddCSLuaFile('mmdhl/props/tool.lua')
    AddCSLuaFile('mmdhl/props/editor.lua')
    AddCSLuaFile('mmdhl/separator/shared.lua')
    AddCSLuaFile('mmdhl/separator/mesh.lua')
    AddCSLuaFile('mmdhl/separator/client.lua')
    AddCSLuaFile('mmdhl/separator/editor.lua')
    AddCSLuaFile('mmdhl/bodygroups.lua')
    AddCSLuaFile('mmdhl/names.lua')
    AddCSLuaFile('mmdhl/terms.lua')
    AddCSLuaFile('mmdhl/workshop.lua')
    AddCSLuaFile('mmdhl/workshop_updates.lua')
    AddCSLuaFile('mmdhl/workshop_export.lua')
    AddCSLuaFile('mmdhl/physics_editor.lua')
    AddCSLuaFile('mmdhl/physics_profile.lua')
    AddCSLuaFile('mmdhl/physics_editor_ui.lua')
    AddCSLuaFile('mmdhl/anatomy_model.lua')
    AddCSLuaFile('mmdhl/anatomy.lua')
    AddCSLuaFile('mmdhl/anatomy_ui.lua')
    AddCSLuaFile('mmdhl/hands.lua')
    AddCSLuaFile('mmdhl/damage.lua')
    AddCSLuaFile('mmdhl/damage_ui.lua')
    AddCSLuaFile('mmdhl/active_model.lua')
    AddCSLuaFile('mmdhl/active.lua')
    AddCSLuaFile('mmdhl/active_ui.lua')
    AddCSLuaFile('mmdhl/active_hands.lua')
    AddCSLuaFile('mmdhl/active_glide.lua')
    AddCSLuaFile('mmdhl/life_model.lua')
    AddCSLuaFile('mmdhl/life_body.lua') AddCSLuaFile('mmdhl/life_last.lua') AddCSLuaFile('mmdhl/life_drown.lua')
    AddCSLuaFile('mmdhl/life.lua')
    AddCSLuaFile('mmdhl/life_voice.lua')
    AddCSLuaFile('mmdhl/life_client.lua')
    AddCSLuaFile('mmdhl/life_ui.lua')
    AddCSLuaFile('mmdhl/bone_mapper.lua')
    AddCSLuaFile('mmdhl/bone_mapper_rules.lua')
    AddCSLuaFile('mmdhl/bone_mapper_ui.lua')
    AddCSLuaFile('mmdhl/file_access.lua')
    AddCSLuaFile('mmdhl/life_sound.lua')
    AddCSLuaFile('mmdhl/pictures.lua')
end
if SERVER then
    AddCSLuaFile('mmdhl/i18n.lua')
    AddCSLuaFile('mmdhl/installation.lua')
    AddCSLuaFile('mmdhl/installation_ui.lua')
    AddCSLuaFile('mmdhl/native_policy.lua')
    AddCSLuaFile('mmdhl/compatibility_policy.lua')
end
include('mmdhl/i18n.lua')
include('mmdhl/installation.lua')
if CLIENT then include('mmdhl/installation_ui.lua') include('mmdhl/menu.lua') end
if not mmdhl.CheckInstallation() then include('mmdhl/debug.lua') return end
local mountedPackages={}
-- What was seen in the game's files in this frame is still there. A spawn looks for the same two files a dozen times in one
-- frame, and each time the game goes through all its folders and archives, 1 to 11 ms.
local seen,seenAt,seenSince={},nil,0
local function visible(name)
    if seenAt~=RealTime() or SysTime()-seenSince>.05 then seen,seenAt,seenSince={},RealTime(),SysTime() end
    if not seen[name] and file.Exists(name,'GAME') then seen[name]=true end
    return seen[name]==true
end
function mmdhl.MountPackage(path,expected)
    local prefix='data/mmd_hotloader/'
    if not isstring(path) or path:sub(1,#prefix)~=prefix then return false end
    if expected~=nil and not isstring(expected) then return false end
    -- The engine can remove dynamic mounts across a listen-server/map change
    -- while this realm still remembers success. A live content probe, rather
    -- than a lifetime boolean, decides whether the old mount can be reused.
    local memo=mountedPackages[path]
    if memo and visible(memo) and (not expected or visible(expected)) then return true end
    mountedPackages[path]=nil
    -- In single player and on a listen server the server has already mounted the
    -- carrier in this process and the model is loaded. Mounting it again makes the
    -- game reload it: its server ragdolls briefly take models/error.mdl, and
    -- C_ServerRagdoll prints "models/error.mdl missing vcollide data".
    -- Saved characters now load at their first use (actors.lua), so the client
    -- (a model preview) may mount a carrier first: the server then finds the exact
    -- model it asked for, or the one of the rig it remembers, and mounts nothing.
    local key=path:match('^data/mmd_hotloader/rigs/(%x+)/carrier%.gma$')
    if key then
        local folder='models/mmd/'..key:sub(1,16)..'/'
        local known=mmdhl.rigs and mmdhl.rigs[key] or mmdhl.RigBrief and mmdhl.RigBrief(key)
        local exact=expected or (istable(known) and isstring(known.model) and known.model) or nil
        if exact and visible(exact) then mountedPackages[path]=exact return true end
        if CLIENT and not expected then
            local models=file.Find(folder..'*.mdl','GAME')
            if #models>0 then mountedPackages[path]=folder..models[1] return true end
        end
    end
    local mount,err=mmdhl.native.GetMountablePackage(path:sub(#prefix+1))
    if not mount then return false,err end
    local ok,files=game.MountGMA(mount)
    if ok and expected and not visible(expected) then return false end
    if ok then
        for _,name in ipairs(files or {}) do
            if isstring(name) and visible(name) then mountedPackages[path]=name break end
        end
    end
    return ok
end
-- The size of a file of the cache by its path there (no data/mmd_hotloader/), -1 when it is not there. file.Size opens
-- the file, and an antivirus reads what is opened: 4 to 7 ms for each. The natives only ask.
function mmdhl.CacheSize(path)
    local query=mmdhl.native and mmdhl.native.CacheFile
    if query then return (query(path)) or -1 end
    return file.Size('mmd_hotloader/'..path,'DATA') or -1
end
-- Whether a file of the cache is there. file.Exists opens it as well, 4 to 14 ms in the middle of a spawn.
function mmdhl.InCache(path) return mmdhl.CacheSize(path)>=0 end
-- The same with the time it was written last, for no more than the size alone. The time is for comparing with one this
-- function gave before: file.Time can differ from it by an hour (summer time).
function mmdhl.CacheFile(path)
    local query=mmdhl.native and mmdhl.native.CacheFile
    if query then local size,time=query(path) if not size then return -1 end return size,time end
    local name='mmd_hotloader/'..path
    local size=file.Size(name,'DATA') or -1
    if size<0 then return -1 end
    return size,file.Time(name,'DATA')
end
function mmdhl.Decode(value, err)
    if value == nil then return nil, err end
    if isstring(value) then
        -- Always the game's decoder. The natives' takes half its time, but reads a number's last bits more exactly, and
        -- a carrier's scale and mass go into the options a fit is known by: decoded in two ways it would be two fits.
        return util.JSONToTable(value)
    end
    return value
end
-- A carrier's manifest from the natives' text, or the table this realm still holds of it: 5 to 9 ms and a megabyte of
-- tables less for a repeated spawn. Nothing writes to a manifest (carrier.lua).
function mmdhl.DecodeRig(text, err)
    if not isstring(text) then return text, err end
    local key=text:match('"key":"(%x+)"') local kept=key and mmdhl.rigs and mmdhl.rigs[key]
    if not kept or #key~=32 or kept.key~=key then return util.JSONToTable(text) end
    kept.gma=kept.gma or 'data/mmd_hotloader/rigs/'..key..'/carrier.gma'
    return kept
end
include('mmdhl/pictures.lua')
if SERVER then include('mmdhl/server.lua') else include('mmdhl/client.lua') end
include('mmdhl/carrier.lua')
include('mmdhl/bone_pose.lua')
include('mmdhl/materials.lua')
include('mmdhl/actors.lua')
include('mmdhl/sharing.lua')
include('mmdhl/scene_sharing.lua')
include('mmdhl/props/shared.lua')
include('mmdhl/props/collision.lua')
if SERVER then include('mmdhl/props/server.lua') else include('mmdhl/props/render.lua') include('mmdhl/props/library.lua') include('mmdhl/props/tool.lua') include('mmdhl/props/editor.lua') end
-- The Mesh Separator (ADR 0232): pieces of models become props of the props library.
include('mmdhl/separator/shared.lua')
if SERVER then include('mmdhl/separator/server.lua') else include('mmdhl/separator/mesh.lua') include('mmdhl/separator/client.lua') include('mmdhl/separator/editor.lua') end
if CLIENT then include('mmdhl/first_person.lua') end
include('mmdhl/secondary_backend.lua')
include('mmdhl/secondary_collision.lua')
include('mmdhl/settings.lua')
include('mmdhl/server_settings.lua')
-- Nobody alive is ever invisible (ADR 0562): both realms.
include('mmdhl/seen.lua')
if CLIENT then include('mmdhl/instances.lua') end
if CLIENT then include('mmdhl/client_ragdolls.lua') end
if CLIENT then include('mmdhl/player_copies.lua') end
if CLIENT then include('mmdhl/performance.lua') end
include('mmdhl/physics_reset.lua')
if CLIENT then include('mmdhl/physics_settings.lua') end
if CLIENT then include('mmdhl/physics_lod.lua') end
if CLIENT then include('mmdhl/secondary_water.lua') end
include('mmdhl/faceposer.lua')
include('mmdhl/native_tools.lua')
include('mmdhl/persistence.lua')
include('mmdhl/collision_editor.lua')
include('mmdhl/physics_editor.lua')
-- Dynamic ragdoll collision joints (ADR 0295-0297, on by default since ADR 0530): nothing runs while
-- mmdhl_realistic_ragdoll is 0 or no Hotloader ragdoll is here; its settings (a sub-tab of the library's Physics &
-- Performance tab) are always there.
include('mmdhl/anatomy.lua')
include('mmdhl/hands.lua')
-- Bullet holes in imported characters (GitHub issue 41, on by default since ADR 0530): both realms, its settings tab on clients.
include('mmdhl/damage.lua')
if CLIENT then include('mmdhl/damage_ui.lua') end
if CLIENT then include('mmdhl/anatomy_ui.lua') end
include('mmdhl/active.lua')
if CLIENT then include('mmdhl/active_ui.lua') end
-- Life and feelings (ADR 0531): characters breathe, look, feel and speak; both realms, its settings tab on clients.
include('mmdhl/sounds/init.lua')
include('mmdhl/life.lua')
if CLIENT then include('mmdhl/life_ui.lua') end
if CLIENT then include('mmdhl/names.lua') include('mmdhl/terms.lua') end
-- Bodies that are heard, and the voices' table (ADR 0539): falls, sliding and steps by body part, clothing and ground (after life.lua).
include('mmdhl/life_sound.lua')
include('mmdhl/workshop.lua')
if CLIENT then include('mmdhl/workshop_export.lua') end
include('mmdhl/bone_mapper.lua')
include('mmdhl/file_access.lua')
include('mmdhl/debug.lua')
-- Engine Entity methods take precedence over SENT methods. Dispatch only this
-- class to its adapter; preserve the original behavior for every other entity.
do
    if not istable(mmdhl.entityAdaptersInstalled) then mmdhl.entityAdaptersInstalled={} end
    -- They are called for every bone of whatever is posed, the player's own body in every frame too. So an entity is asked
    -- for its class once a frame, not once a bone: that was 1,900 of the 22,000 calls into the engine in a frame of a
    -- fight. others holds the frame in which an entity last was of another class.
    local seen=mmdhl.adapterEntities or {frame=1,others=setmetatable({},{__mode='k'})}
    mmdhl.adapterEntities=seen
    local others=seen.others
    hook.Add('Think','MMDHL.EntityAdapters',function() seen.frame=seen.frame+1 end)
    local meta=FindMetaTable('Entity')
    for _,name in ipairs({'GetFlexNum','GetFlexName','GetFlexType','GetFlexBounds','HasFlexManipulatior','GetFlexScale','GetFlexWeight','SetFlexWeight','SetFlexScale','LookupBone','GetBoneCount','GetBoneName','GetBoneParent','GetBoneMatrix','GetBonePosition','GetManipulateBoneAngles','ManipulateBoneAngles','LookupAttachment','GetAttachment','SetEyeTarget'}) do
        if mmdhl.entityAdaptersInstalled[name] then continue end
        mmdhl.entityAdaptersInstalled[name]=true
        local original=meta[name]
        meta[name]=function(ent,...)
            if others[ent]~=seen.frame and IsValid(ent) then
                if ent:GetClass()=='mmdhl_ragdoll' then
                    local stored=scripted_ents.GetStored('mmdhl_ragdoll')
                    if stored and stored.t[name] then return stored.t[name](ent,...) end
                else others[ent]=seen.frame end
            end
            if original then return original(ent,...) end
        end
        -- Bulk capture can bypass our own adapter on ordinary carriers. A pose
        -- supplied by another add-on's GetBoneMatrix still goes through Lua.
        if name=='GetBoneMatrix' and isfunction(original) and debug.getinfo(original,'S').what=='C' then
            mmdhl.CarrierBoneMatrixMethod=meta[name]
        end
    end
end
