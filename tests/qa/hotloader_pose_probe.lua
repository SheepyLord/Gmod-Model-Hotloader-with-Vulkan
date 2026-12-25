-- Run in the client realm of an existing character scene. Observe one normal
-- presentation, including the exact palette the LOD and water code just read.
assert(CLIENT and mmdhl and mmdhl.native.SubmitPresentationMatrixBatch,'A Model Hotloader client is required')
assert(not mmdhl.poseProbePending,'A pose probe is already waiting for a frame')
local prepare=mmdhl.PrepareNativePresentation
mmdhl.poseProbePending=true
mmdhl.PrepareNativePresentation=function()
 mmdhl.PrepareNativePresentation=prepare
 local meta,native=FindMetaTable('Entity'),mmdhl.native
 local setup,submit=meta.SetupBones,native.SubmitPresentationMatrixBatch
 local setups={}
 local result={frame=FrameNumber(),actors={}}
 meta.SetupBones=function(ent,...)
  local start=SysTime()
  local value=setup(ent,...)
  setups[ent]=(SysTime()-start)*1000
  return value
 end
 native.SubmitPresentationMatrixBatch=function(batch,time,frame)
  local actors={}
  for _,ent in ipairs(mmdhl.Entities()) do actors[mmdhl.GetInstance(ent)]=ent end
  for _,entry in ipairs(batch) do
   local ent=actors[entry[1]]
   local count=#mmdhl.GetRig(ent).bones
   local row={entity=ent:EntIndex(),bones=count,frame=ent.MMDPresentationFrame,
    path=entry[2]==true and 'native' or 'lua',setupMs=setups[ent],copy=ent.MMDHLCopyOf~=nil,
    differentBones=0,maxDifference=0}
   local reference,complete={},true
   local start=SysTime()
   for i=1,count do
    reference[i]=ent:GetBoneMatrix(i-1)
    if not reference[i] then complete=false end
   end
   row.luaReadMs=(SysTime()-start)*1000
   if row.copy and complete then
    for i=1,count do reference[i]=mmdhl.SaneBoneMatrix(reference[i],ent) end
    mmdhl.GatherCopyBones(ent,reference)
   end
   for i=1,count do
    local a,b=ent.MMDRenderPose[i],reference[i]
    local differs=not a or not b
    if a and b then
     for r=1,4 do for c=1,4 do
      local v,w=a:GetField(r,c),b:GetField(r,c)
      if v~=w then differs=true end
      if v==v and w==w then row.maxDifference=math.max(row.maxDifference,math.abs(v-w)) end
     end end
    end
    if differs then row.differentBones=row.differentBones+1 row.firstBone=row.firstBone or i-1 end
   end
   result.actors[#result.actors+1]=row
  end
  local ok,err=submit(batch,time,frame)
  result.submitted=not not ok result.error=err
  if ok then
   for i,entry in ipairs(batch) do
    local d=mmdhl.GetDiagnostics(actors[entry[1]],false)
    local row=result.actors[i]
    row.nativeFrame=d and d.presentationFrame
    row.current=row.nativeFrame==frame and d.sourceTimestamp==time
   end
  end
  return ok,err
 end
 local ok,err=xpcall(prepare,debug.traceback)
 meta.SetupBones=setup native.SubmitPresentationMatrixBatch=submit
 mmdhl.poseProbePending=nil
 if not ok then error(err,0) end
 mmdhl.poseProbeResult=result
 print('[Model Hotloader pose] '..util.TableToJSON(result))
end
return true
