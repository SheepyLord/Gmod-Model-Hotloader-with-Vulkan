#ifdef _WIN32
#include <windows.h>
#else
#include "posix.hpp"
#include <dlfcn.h>
#include <sys/mman.h>
#endif
#include <materialsystem/imaterialsystem.h>
#include <materialsystem/imaterial.h>
#include <materialsystem/imaterialvar.h>
#include <materialsystem/itexture.h>
#include <materialsystem/imesh.h>
#include <icliententitylist.h>
#include <icliententity.h>
#include <vphysics_interface.h>
#include <engine/ivmodelinfo.h>
#include <studio.h>
#include "sdk_end.hpp"
#if !defined(_WIN32)&&!defined(OPENGL_SWAP_COLORS)
// Vertex colours and bone indices go in the Linux engine's byte order (CMakeLists.txt): built
// without it, hardware skinning exchanges each vertex's first and third bone (issue #15).
#error "Linux builds of the client module need OPENGL_SWAP_COLORS"
#endif
#include "runtime.hpp"
#include "renderer.hpp"
#include "damage.hpp"
#include "wet.hpp"
#include "presentation_matrix.hpp"
#include "validation_once.hpp"
#include "compatibility.hpp"
#include "rig_geometry.hpp"
#include "mesh_topology.hpp"
#include "vertex_upload.hpp"
#include "light_overlaps.hpp"
#include "cutout.hpp"
#include "gpu_topology.hpp"
#include "skin_stream.hpp"
#include "jobs.hpp"
#include <algorithm>
#include <cmath>
#include <span>
#include <stdexcept>
#include <unordered_set>
#include <map>
#include <tuple>
#include <chrono>
#include <functional>
#include <mutex>
#include <unordered_map>
// SDK mesh utility implementations are not shipped as an x64 static library.
void GenerateSequentialIndexBuffer(unsigned short* p,int n,int first){for(int i=0;i<n;i++)p[i]=static_cast<unsigned short>(first+i);}
void GenerateQuadIndexBuffer(unsigned short* p,int n,int first){const int order[]={0,1,2,0,2,3};for(int i=0;i<n;i++)p[i]=static_cast<unsigned short>(first+(i/6)*4+order[i%6]);}
void GeneratePolygonIndexBuffer(unsigned short* p,int n,int first){for(int i=0;i<n;i++)p[i]=static_cast<unsigned short>(first+(i%3==0?0:i/3+i%3));}
void GenerateLineStripIndexBuffer(unsigned short* p,int n,int first){for(int i=0;i<n;i++)p[i]=static_cast<unsigned short>(first+i/2+i%2);}
void GenerateLineLoopIndexBuffer(unsigned short* p,int n,int first){GenerateLineStripIndexBuffer(p,n,first);if(n)p[n-1]=static_cast<unsigned short>(first);}
namespace mmd {
static IVModelInfo* sourceModelInfo(){
    requireGameBinary(L"engine.dll");
#ifdef _WIN32
    auto engine=GetModuleHandleW(L"engine.dll");
    auto factory=engine?reinterpret_cast<void*(*)(const char*,int*)>(GetProcAddress(engine,"CreateInterface")):nullptr;
#else
    auto factory=reinterpret_cast<void*(*)(const char*,int*)>(gameInterfaceFactory(L"engine.dll"));
#endif
    auto info=factory?static_cast<IVModelInfo*>(factory(VMODELINFO_CLIENT_INTERFACE_VERSION,nullptr)):nullptr;
    if(!info)throw std::runtime_error("Source model information interface unavailable");
    return info;
}
std::string modelAnimationDiagnostics(const std::string& path){
    auto info=sourceModelInfo();
    auto model=info->GetModel(info->GetModelIndex(path.c_str()));
    if(!model)throw std::runtime_error("Model must be loaded before inspecting animations");
    auto header=info->GetStudiomodel(model);if(!header)throw std::runtime_error("Model has no studio header");
    unsigned short* list=nullptr;int count=info->GetAutoplayList(header,&list);Json ids=Json::array();
    if(count<0||count>4096)throw std::runtime_error("Invalid Source autoplay count");
    for(int i=0;i<count;i++)ids.push_back(list[i]);
    Json sequences=Json::array();
    for(int i=0;i<header->numlocalseq;i++){auto seq=header->pLocalSeqdesc(i);sequences.push_back({{"label",seq->pszLabel()},{"flags",seq->flags},{"rootWeight",seq->weight(0)}});}
    return Json({{"autoplay",ids},{"sequences",sequences}}).dump();
}
static IMaterialSystem* materials=nullptr;
// How many slots lower the running game has IMaterialSystem's methods (appSystemShift).
static size_t materialShift=0;
// Every IMaterialSystem call goes to the running layout's slot: the method's compiled
// slot (virtualSlot) less materialShift. Methods returning scalars only.
template<class R,class... A> static R callMaterials(size_t compiled,A... args){
    auto table=*reinterpret_cast<void* const* const*>(materials);
    return reinterpret_cast<R(*)(IMaterialSystem*,A...)>(table[compiled-materialShift])(materials,args...);
}
using MaterialLock=decltype(std::declval<IMaterialSystem*>()->Lock());
// Every IMaterialSystem method called by slot (callMaterials), at its compiled slot. initialize()
// checks that each, at the running layout, is still the material system's own code.
struct MaterialSlots {size_t renderContext,findMaterial,threadMode,lock,unlock;};
static const MaterialSlots& materialSlots(){
    static const MaterialSlots slots{virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->GetRenderContext();}),
        virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->FindMaterial("","",false,nullptr);}),
        virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->GetThreadMode();}),
        virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->Lock();}),
        virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->Unlock(MaterialLock());})};
    return slots;
}
static IMatRenderContext* renderContext(){return callMaterials<IMatRenderContext*>(materialSlots().renderContext);}
static IMaterial* sourceMaterial(const char* name,const char* group){
    return callMaterials<IMaterial*>(materialSlots().findMaterial,name,group,false,static_cast<const char*>(nullptr));
}
static bool remixFixedFunction=false;
static std::string status="not initialized";
struct CachedMesh {std::weak_ptr<const Snapshot> snapshot;uint64_t geometry=0;std::vector<IMesh*> meshes;size_t bytes=0;};
static std::map<std::tuple<const Snapshot*,unsigned,bool,VertexFormat_t>,CachedMesh> cache;
// Draw ranges derived from a mask are kept while its content is unchanged:
// recomputing them walked every triangle of every draw in every pass.
struct MaskedRanges {std::vector<CPrimList> ranges;unsigned dropped=0;};
struct LightMask {std::weak_ptr<const Snapshot> snapshot;uint64_t geometry=0;std::vector<uint8_t> triangles;std::map<std::tuple<const unsigned*,unsigned,unsigned,unsigned,TriangleSubset>,MaskedRanges> ranges;};
static std::map<std::pair<uint64_t,unsigned>,LightMask> lightMasks;
// Draw execution and the buffer caches belong to the thread that holds the
// hardware render context (the caller in mat_queue_mode 0, Source's render
// thread in queued mode); main-thread statistics readers take this lock too.
static std::recursive_mutex renderMutex;
// Counters are atomic: under Source's queued (multicore) material system the
// draws that update them run on its render thread while the main thread reads
// and resets them, so a frame's figures cover the render-thread work finished
// between two PrepareFrame calls. nativePrepareMs is the main thread's share.
static std::atomic<uint64_t> flashlightDuplicates{0};
static std::atomic<double> overlapMs{0};
static std::atomic<bool> lightOverlapGuard{true};
void setLightOverlapGuard(bool enabled){lightOverlapGuard=enabled;}
static std::atomic<bool> softAlpha{true};
void setSoftAlpha(bool enabled){softAlpha=enabled;}
int softAlphaPass(){return !softAlpha?0:remixFixedFunction?2:1;}
static std::atomic<uint64_t> cacheBuilds{0},cacheDraws{0},streamDraws{0},uploadedBytes{0};
static std::atomic<uint64_t> shadowDraws{0};
static std::atomic<double> nativeMs{0},uploadMs{0},drawMs{0},shadowMs{0},lockMs{0},fillMs{0},unlockMs{0},prepareMs{0};
static std::atomic<unsigned> frameBinds{0},frameDrawCalls{0},frameSpans{0},frameDirtySpans{0},frameQueued{0};
static std::map<VertexFormat_t,VertexFormat_t> observedFormats;
static Json observedLayouts=Json::object();
struct Measure {std::atomic<double>& result;bool enabled=true;std::chrono::steady_clock::time_point start=std::chrono::steady_clock::now();~Measure(){if(enabled)result.fetch_add(std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count(),std::memory_order_relaxed);}};
static std::atomic<unsigned> frameSkinBatches{0},frameBoneLoads{0};
// RTX Remix UV cuts: recomputed on the main thread only when an instance's UVs change;
// index lists built for them on the render thread.
// Bullet damage: draws of damaged parts' other triangles, of their damaged ones with the mask, and of the layers beneath these.
static std::atomic<uint64_t> damageIntactDraws{0},damageMaskedDraws{0},damageLiningDraws{0};
static std::atomic<uint64_t> damageMeshDraws{0},damageMeshTriangles{0};
static std::atomic<uint64_t> remixCutRecomputes{0},remixCutRevision{0},remixCutBuilds{0};static std::atomic<double> remixCutMs{0};
static uint64_t renderFrame=1;
uint64_t renderFrameNumber(){return renderFrame;}
// Draw counters of one render frame, taken from the live atomics by the thread
// that draws (see publishFrame).
static Json takeDrawCounters(){
    return Json({{"flashlightDuplicates",flashlightDuplicates.exchange(0)},{"overlapCheckMs",overlapMs.exchange(0)},{"nativeRenderMs",nativeMs.exchange(0)},{"uploadMs",uploadMs.exchange(0)},{"meshDrawMs",drawMs.exchange(0)},{"shadowMs",shadowMs.exchange(0)},{"vertexLockMs",lockMs.exchange(0)},{"vertexFillMs",fillMs.exchange(0)},{"vertexUnlockMs",unlockMs.exchange(0)},
        {"drawBinds",frameBinds.exchange(0)},{"drawCalls",frameDrawCalls.exchange(0)},{"spansTotal",frameSpans.exchange(0)},{"spansDirty",frameDirtySpans.exchange(0)},{"skinBatches",frameSkinBatches.exchange(0)},{"boneLoads",frameBoneLoads.exchange(0)}});
}
static std::mutex publishedMutex;static Json publishedCounters=Json::object();static bool countersOnRenderThread=false;
static bool submit(std::function<void()> work,bool draw);static bool recordsForRenderThread(IMatRenderContext* context);
// At the start of each frame (PrepareFrame) the previous frame's draw counters
// are published. In queued mode this runs as a call on the render thread, in
// order after the previous frame's draws, so the published figures are the
// last frame the render thread finished; otherwise they are taken right away.
void beginRenderFrame(){
    ++renderFrame;prepareMs=0;frameQueued=0;
    auto publish=[]{auto counters=takeDrawCounters();std::lock_guard lock(publishedMutex);publishedCounters=std::move(counters);};
    if(materials)countersOnRenderThread=submit(publish,false);else publish();
}
// Mode 0 reports this frame's draws so far; queued mode the last frame the
// render thread finished (its draws run after this frame's main-thread work).
std::string renderFrameStats(){
    Json out;
    if(countersOnRenderThread){std::lock_guard lock(publishedMutex);out=publishedCounters;}
    else out=Json({{"flashlightDuplicates",flashlightDuplicates.load()},{"overlapCheckMs",overlapMs.load()},{"nativeRenderMs",nativeMs.load()},{"uploadMs",uploadMs.load()},{"meshDrawMs",drawMs.load()},{"shadowMs",shadowMs.load()},{"vertexLockMs",lockMs.load()},{"vertexFillMs",fillMs.load()},{"vertexUnlockMs",unlockMs.load()},
        {"drawBinds",frameBinds.load()},{"drawCalls",frameDrawCalls.load()},{"spansTotal",frameSpans.load()},{"spansDirty",frameDirtySpans.load()},{"skinBatches",frameSkinBatches.load()},{"boneLoads",frameBoneLoads.load()}});
    out["nativePrepareMs"]=prepareMs.load();out["queuedDraws"]=frameQueued.load();out["renderThreadDraws"]=countersOnRenderThread?1:0;
    return out.dump();
}
static std::string shadowError;
// cut: under RTX Remix, the revision of the instance UV cut (RemixCutout) whose
// triangles the index lists hold; the key then names that instance (0: shared).
// damage: the damaged-triangle revision (damage.hpp) a damaged part's index lists hold, and the list they came from.
struct Topology: BatchedTopology {std::weak_ptr<Model> model;std::vector<std::vector<std::vector<unsigned>>> spanBones;uint64_t cut=0;std::weak_ptr<const RemixCutout> cutOwner;uint64_t damage=0;std::weak_ptr<const std::vector<uint8_t>> damageOwner;};
static std::map<std::tuple<const Model*,unsigned,uint64_t>,Topology> topology;
// Like topology, this scratch belongs to the thread holding renderMutex. It
// contains only indices, never references to a model, snapshot or mesh.
static PartTopologyScratch topologyScratch;
// Three buffers keep the CPU from modifying the geometry submitted in the
// preceding frames. Index data is immutable; only dirty vertex data is uploaded.
struct VertexSlot {uint64_t sequence=0;std::vector<IMesh*> meshes;size_t bytes=0;std::vector<std::vector<uint64_t>> spanUploaded;};
// layout: 0 builder, 1 common (64 bytes), 2 compressed (32), 3 fixed-function (36), 4 padded fixed-function (48).
struct LiveMesh {std::array<VertexSlot,3> slots;uint64_t lastSequence=0;int layout=0;uint64_t cut=0,damage=0;};
static std::map<std::tuple<uint64_t,unsigned,bool,VertexFormat_t>,LiveMesh> liveMeshes;
static std::atomic<bool> nativeVertexCache{false};
// Shared buffers use Source's compressed vertex (normal+tangent packed into 4 bytes,
// 32 instead of 64 bytes); the first buffer whose engine layout differs disables it.
static std::atomic<bool> compactVertices{true};static std::string compactFailure;
static std::atomic<uint64_t> liveUpdates{0},liveDraws{0};
void setNativeVertexCache(bool enabled){nativeVertexCache=enabled;}
void setCompactVertices(bool enabled){compactVertices=enabled;}
// Hardware skinning. Static buffers hold rest vertices with batch-local bone
// slots; they change only when morph weights change (partial rewrite, one of
// three buffers per rest version). Each batch loads its bone matrices, then draws.
struct SkinGeometry {std::weak_ptr<Model> model;std::shared_ptr<const GpuSkin> plan;SkinTopology topology;std::vector<unsigned> cpuParts;};
static std::map<std::pair<const Model*,unsigned>,SkinGeometry> skinGeometry;
struct SkinSlot {uint64_t restVersion=0;std::vector<IMesh*> meshes;size_t bytes=0;};
struct SkinMesh {std::array<SkinSlot,3> slots;uint64_t lastSequence=0;};
static std::map<std::pair<uint64_t,unsigned>,SkinMesh> skinMeshes;
static std::atomic<bool> gpuSkinning{true};
static std::atomic<uint64_t> skinBuilds{0},skinUpdates{0},skinDraws{0};
// RTX Remix: vertices skinned where they are uploaded (skin_stream.hpp), and parts that look alike drawn as one. Every draw
// costs the renderer a copy, an instance and several records, however few triangles it has. A draw may hold up to
// `streamedTriangles` triangles: the most Remix puts into the acceleration structure it shares between meshes
// (rtx.maxPrimsInMergedBLAS); a larger one would get a structure of its own, laid over the others.
static std::atomic<bool> streamedSkinning{true},mergedParts{true};static std::atomic<unsigned> streamedTriangles{50000};
void setStreamedSkinning(bool enabled){streamedSkinning=enabled;}
void setMergedParts(bool enabled,unsigned triangles){mergedParts=enabled;streamedTriangles=std::clamp(triangles,1u,1000000u);}
bool streamsVertices(){return streamedSkinning&&nativeVertexCache&&compactVertices&&fixedFunctionRenderer();}
static std::map<std::string,bool> skinShaders;
// The client requests its first asset before it necessarily has a render context. Only
// skip hardware plans if the fixed-function shaders are already known. The ordinary
// renderer's DX9 shaders take precedence when both libraries are present (initialize).
bool fixedFunctionRenderer(){
#ifdef _WIN32
    return materials?remixFixedFunction:!GetModuleHandleW(L"stdshader_dx9.dll")&&GetModuleHandleW(L"stdshader_dx6.dll");
#else
    return false;
#endif
}
void setGpuSkinning(bool enabled){
    // Under Remix addDrawItem would reject the very first hardware draw, leaving an
    // unused rest buffer on every character and publishing that pose twice.
    gpuSkinning=enabled;world().gpuSkinning=enabled&&!fixedFunctionRenderer();
    for(auto& [id,instance]:world().instances){instance->gpuBlocked=false;instance->gpuBlockReason.clear();instance->poseDirty=true;}
}
// Shaders known to take Source's SKINNING combo (the ones studio models draw with).
static bool skinCapable(IMaterial* material){
    static std::unordered_map<IMaterial*,bool> known;auto it=known.find(material);if(it!=known.end())return it->second;
    std::string shader=material->GetShaderName();bool capable=false;
    for(const char* name:{"VertexLitGeneric","UnlitGeneric","DepthWrite","ShadowBuild"})capable|=shader.rfind(name,0)==0;
    skinShaders[shader]=capable;known.emplace(material,capable);return capable;
}
static bool renderSuspended=false;
void setRenderSuspended(bool suspended){renderSuspended=suspended;}
// Engine materials resolved once per name. The held reference keeps each
// material alive for the session, so the pointer stays valid; Lua-created
// materials already live that long.
static std::unordered_map<std::string,IMaterial*> materialCache;
static void initialize();
static IMaterial* findMaterial(const std::string& name){
    auto it=materialCache.find(name);if(it!=materialCache.end())return it->second;
    // DrawInstance classifies override materials before its draw path runs, so a
    // module's first draw may arrive here before anything else resolved the
    // material system.
    initialize();
    auto material=sourceMaterial(name.c_str(),"Model textures");if(!material||material->IsErrorMaterial())throw std::runtime_error("Character model render material missing: "+name);
    material->IncrementReferenceCount();materialCache.emplace(name,material);return material;
}
// The Lua renderer's translucency test for override materials: Source keeps
// $translucent/$alphatest/$additive in the parsed flags, plus $alpha below one.
bool materialIsTranslucent(const std::string& name){
    auto material=findMaterial(name);
    if(material->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT)||material->GetMaterialVarFlag(MATERIAL_VAR_ALPHATEST)||material->GetMaterialVarFlag(MATERIAL_VAR_ADDITIVE))return true;
    bool found=false;auto alpha=material->FindVar("$alpha",&found,false);return found&&alpha->GetFloatValue()<1;
}
static bool submit(std::function<void()> work,bool draw);
static void pruneStreams(IMatRenderContext* context,bool all,uint64_t frame,const std::function<bool(uint64_t)>& alive);
static Json streamStats(size_t& bytes,size_t& buffers);
// Staleness is decided on the main thread from the live instances; the buffers
// are released on the thread that draws with them (queued after this frame's
// draws in queued mode).
void pruneRenderCache(bool all){
    if(!materials)return;
    std::unordered_map<uint64_t,uint64_t> sequences;for(auto& [id,owner]:world().instances)sequences[id]=owner->snapshot?owner->snapshot->sequence:0;
    const bool vertexCache=nativeVertexCache,skinning=gpuSkinning;
    submit([all,vertexCache,skinning,frame=renderFrame,streamed=streamsVertices(),sequences=std::move(sequences)]{
        CMatRenderContextPtr context(renderContext());
        pruneStreams(context,all||!streamed,frame,[&](uint64_t id){return sequences.contains(id);});
        auto stale=[&](uint64_t id,uint64_t lastSequence){auto owner=sequences.find(id);return owner==sequences.end()||owner->second>lastSequence+4;};
        for(auto it=lightMasks.begin();it!=lightMasks.end();)if(all||it->second.snapshot.expired())it=lightMasks.erase(it);else ++it;
        for(auto it=cache.begin();it!=cache.end();)if(all||it->second.snapshot.expired()){
            for(auto mesh:it->second.meshes)context->DestroyStaticMesh(mesh);it=cache.erase(it);
        }else ++it;
        for(auto it=topology.begin();it!=topology.end();)if(all||it->second.model.expired()||(it->second.cut&&it->second.cutOwner.expired())||(it->second.damage&&it->second.damageOwner.expired()))it=topology.erase(it);else ++it;
        if(topology.empty())topologyScratch={};
        for(auto it=liveMeshes.begin();it!=liveMeshes.end();){
            if(all||!vertexCache||stale(std::get<0>(it->first),it->second.lastSequence)){for(auto& slot:it->second.slots)for(auto mesh:slot.meshes)context->DestroyStaticMesh(mesh);it=liveMeshes.erase(it);}else ++it;
        }
        for(auto it=skinGeometry.begin();it!=skinGeometry.end();)if(all||it->second.model.expired())it=skinGeometry.erase(it);else ++it;
        for(auto it=skinMeshes.begin();it!=skinMeshes.end();){
            if(all||!skinning||stale(it->first.first,it->second.lastSequence)){for(auto& slot:it->second.slots)for(auto mesh:slot.meshes)context->DestroyStaticMesh(mesh);it=skinMeshes.erase(it);}else ++it;
        }
    },false);
}
static Json skinningStats(){
    size_t bytes=0,buffers=0;for(auto& [key,item]:skinMeshes)for(auto& slot:item.slots){bytes+=slot.bytes;buffers+=slot.meshes.size();}
    Json models=Json::array(),blocked=Json::array(),shaders=Json::object();unsigned skinned=0;
    for(auto& [key,g]:skinGeometry){auto m=g.model.lock();if(!m)continue;const auto& t=g.topology;
        models.push_back({{"model",m->name},{"view",key.second},{"batches",t.batches},{"materials",m->materials.size()},{"gpuTriangles",t.gpuTriangles},{"cpuTriangles",t.cpuTriangles},{"vertices",m->vertices.size()},{"bufferVertices",t.vertices},
            {"cpuVertices",g.plan->cpuVertices.size()},{"fourWeight",g.plan->fourWeight},{"droppedWeightToCpu",g.plan->droppedWeight}});}
    for(auto& [id,p]:world().instances){if(p->snapshot&&p->snapshot->gpu)skinned++;if(p->gpuBlocked)blocked.push_back({{"instance",id},{"reason",p->gpuBlockReason}});}
    for(auto& [name,capable]:skinShaders)shaders[name]=capable;
    return {{"enabled",gpuSkinning.load()},{"skinnedInstances",skinned},{"blocked",blocked},{"shaders",shaders},{"models",models},{"bytes",bytes},{"buffers",buffers},{"builds",skinBuilds.load()},{"updates",skinUpdates.load()},{"draws",skinDraws.load()}};
}
// Per instance with a UV-morphed alpha-tested part: its current cut under RTX
// Remix, and per such part the triangles drawn now (kept) of all it has.
// indexBuilds: index lists made from such cuts (each new cut rebuilds them).
static Json remixCutoutStats(){
    Json instances=Json::array();size_t parts=0;
    for(auto& [id,p]:world().instances){if(!p->remixCutout)continue;const auto& cut=*p->remixCutout;const auto& model=*p->model;Json list=Json::array();
        for(size_t k=0;k<model.materials.size()&&k<cut.kept.size();k++)if(model.materials[k].dynamicCutout){parts++;list.push_back({{"part",k},{"kept",cut.kept[k]},{"triangles",model.materials[k].count/3}});}
        instances.push_back({{"instance",id},{"uvVersion",p->remixCutoutVersion},{"revision",cut.revision},{"kept",cut.keptTriangles},{"dropped",cut.droppedTriangles},{"parts",list}});}
    return {{"dynamicParts",parts},{"recomputes",remixCutRecomputes.load()},{"recomputeMs",remixCutMs.load()},{"indexBuilds",remixCutBuilds.load()},{"instances",instances}};
}
static Json queueStats();
std::string rendererStats(){
    std::lock_guard lock(renderMutex);size_t bytes=0,buffers=0,indices=0;for(auto& [key,item]:cache){bytes+=item.bytes;buffers+=item.meshes.size();}for(auto& [key,item]:liveMeshes)for(auto& slot:item.slots){bytes+=slot.bytes;buffers+=slot.meshes.size();}for(auto& [key,item]:topology)for(auto& chunk:item.chunks)indices+=chunk.indices.size()*2;
    const auto streams=streamStats(bytes,buffers);
    return Json({{"gpuSkinning",skinningStats()},{"streams",streams},{"fixedFunctionRemix",remixFixedFunction},{"overlapLayerMode",remixFixedFunction?"geometry":"projection"},{"cachedBytes",bytes},{"cachedBuffers",buffers},{"builds",cacheBuilds.load()},{"draws",cacheDraws.load()},{"streamDrawsTotal",streamDraws.load()},{"uploadedBytesTotal",uploadedBytes.load()},{"topologyIndexBytes",indices},{"sourceShadowDraws",shadowDraws.load()},{"sourceShadowError",shadowError},{"nativeVertexCache",nativeVertexCache.load()},{"compactVertices",compactVertices&&compactFailure.empty()},{"compactFailure",compactFailure},{"vertexFormats",observedFormats},{"vertexLayouts",observedLayouts},{"liveUpdates",liveUpdates.load()},{"liveDraws",liveDraws.load()},{"renderQueue",queueStats()},{"remixCutout",remixCutoutStats()},{"damage",{{"masks",damage::maskApi().ready()},{"intactDraws",damageIntactDraws.load()},{"maskedDraws",damageMaskedDraws.load()},{"meshDraws",damageMeshDraws.load()},{"meshTriangles",damageMeshTriangles.load()},{"liningDraws",damageLiningDraws.load()}}}}).dump();
}
static void initialize(){
    static ValidationOnce validation;validation.check([]{
#ifdef _WIN32
    auto module=GetModuleHandleW(L"materialsystem.dll");if(!module)throw std::runtime_error("Material system not loaded");
    // Remix replaces the programmable shader family with its fixed-function
    // stdshader_dx6.dll. It intentionally does not load stdshader_dx9.dll.
    const auto shader=GetModuleHandleW(L"stdshader_dx9.dll")?L"stdshader_dx9.dll":L"stdshader_dx6.dll";
    remixFixedFunction=std::wstring_view(shader)==L"stdshader_dx6.dll";
    for(auto library:{L"materialsystem.dll",L"shaderapidx9.dll",shader}){
        requireGameBinary(library);
    }
    auto factory=reinterpret_cast<void*(*)(const char*,int*)>(GetProcAddress(module,"CreateInterface"));if(!factory)throw std::runtime_error("Material factory unavailable");
#else
    // Linux renders through ToGL (OpenGL) with the programmable shaders; there is no RTX Remix.
    auto factory=reinterpret_cast<void*(*)(const char*,int*)>(gameInterfaceFactory(L"materialsystem.dll"));if(!factory)throw std::runtime_error("Material system not loaded");
    remixFixedFunction=false;
    for(auto library:{L"materialsystem.dll",L"shaderapidx9.dll",L"stdshader_dx9.dll"})requireGameBinary(library);
#endif
    auto system=static_cast<IMaterialSystem*>(factory("VMaterialSystem080",nullptr));if(!system)throw std::runtime_error("VMaterialSystem080 unavailable");
    // An unknown layout throws here, and so does a slot to be called that another module took over.
    auto shift=appSystemShift(system,L"materialsystem.dll",MaterialSystemVtableLength);const auto& slots=materialSlots();
    requireOwnedSlots(system,L"materialsystem.dll",{slots.renderContext-shift,slots.findMaterial-shift,slots.threadMode-shift,slots.lock-shift,slots.unlock-shift});
    materials=system;materialShift=shift;status=materialShift?"VMaterialSystem080 (default-branch layout)/native dynamic mesh":"VMaterialSystem080/native dynamic mesh";
    });
}
IMaterialSystem* materialSystem(){initialize();return materials;}
void* materialSystemMethod(size_t compiled){
    initialize();if(compiled<materialShift)throw std::runtime_error("Unknown material system method");
    requireOwnedSlots(materials,L"materialsystem.dll",{compiled-materialShift});return (*reinterpret_cast<void***>(materials))[compiled-materialShift];
}
std::string rendererStatus(){std::lock_guard lock(renderMutex);return status;}
static std::array<LightDesc_t,4> lastSourceLights{};
static int lastSourceLightCount=0;
static Vector lastSourceLightOrigin(0,0,0);
std::string renderLightingState(){
    initialize();CMatRenderContextPtr context(renderContext());Vector eye;
    context->GetWorldSpaceCameraPosition(&eye);Json lights=Json::array();
    for(int i=0;i<lastSourceLightCount;i++){
        const auto& l=lastSourceLights[i];
        lights.push_back({{"type",int(l.m_Type)},{"color",{l.m_Color.x,l.m_Color.y,l.m_Color.z}},
            {"position",{l.m_Position.x,l.m_Position.y,l.m_Position.z}},
            {"direction",{l.m_Direction.x,l.m_Direction.y,l.m_Direction.z}},
            {"attenuation",{l.m_Attenuation0,l.m_Attenuation1,l.m_Attenuation2}}});
    }
    // Report our last complete lighting query, not shader internals that may
    // belong to another entity or have no bound material outside a draw call.
    return Json({{"flashlight",context->GetFlashlightMode()},{"camera",{eye.x,eye.y,eye.z}},
        {"sourceLightCount",lastSourceLightCount},{"sourceLightOrigin",{lastSourceLightOrigin.x,lastSourceLightOrigin.y,lastSourceLightOrigin.z}},{"lights",lights}}).dump();
}

static void* sourceModelRender(){
    // IVModelRender::SetupLighting sets Source's light cache, ambient cube,
    // local light descriptors and local cubemap for this model origin.
    static void* modelRender=nullptr;static ValidationOnce validation;
    validation.check([]{
#ifdef _WIN32
        auto dll=GetModuleHandleW(L"engine.dll");wchar_t path[32768];
        if(!dll||!GetModuleFileNameW(dll,path,32768))throw std::runtime_error("Source engine library unavailable");
        requireGameBinary(L"engine.dll");
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(GetProcAddress(dll,"CreateInterface"));
#else
        requireGameBinary(L"engine.dll");
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(gameInterfaceFactory(L"engine.dll"));
#endif
        if(!factory||!(modelRender=factory("VEngineModel016",nullptr)))throw std::runtime_error("Source model renderer unavailable");});
    requireOwnedSlots(modelRender,L"engine.dll",{abi::ModelRenderSetupLighting});
    return modelRender;
}
static IClientEntityList* sourceEntityList(){
    static IClientEntityList* entities=nullptr;static ValidationOnce validation;
    validation.check([]{
#ifdef _WIN32
        auto module=GetModuleHandleW(L"client.dll");wchar_t path[32768];
        if(!module||!GetModuleFileNameW(module,path,32768))throw std::runtime_error("Source client library unavailable");
        requireGameBinary(L"client.dll");
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(GetProcAddress(module,"CreateInterface"));
#else
        requireGameBinary(L"client.dll");
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(gameInterfaceFactory(L"client.dll"));
#endif
        if(!factory||!(entities=static_cast<IClientEntityList*>(factory("VClientEntityList003",nullptr))))throw std::runtime_error("Source entity list unavailable");});
    requireOwnedSlots(entities,L"client.dll",{abi::EntityListClientEntity,abi::EntityListClientEntityFromHandle});
    return entities;
}
void checkRenderer(){initialize();sourceModelRender();sourceEntityList();}
bool readSourceBoneCache(int entity, std::span<SourceBoneMatrix> out, float time) {
    if (entity <= 0 || entity >= SourceEntitySlots || out.empty() || out.size() > MAXSTUDIOBONES ||
        !std::isfinite(time)) return false;
    auto client = sourceEntityList()->GetClientEntity(entity);
    auto renderable = client ? client->GetClientRenderable() : nullptr;
    auto model = renderable ? renderable->GetModel() : nullptr;
    static IVModelInfo* info = sourceModelInfo();
    auto header = model ? info->GetStudiomodel(model) : nullptr;
    if (!header || header->numbones != int(out.size())) return false;

    // GLua just invalidated the cache and ran SetupBones, including the entity's
    // BuildBonePositions callbacks. A zero mask requests no additional bones.
    alignas(16) matrix3x4_t bones[MAXSTUDIOBONES];
    static_assert(sizeof(bones[0]) == sizeof(SourceBoneMatrix));
    std::memset(bones, 0, out.size_bytes());
    if (!renderable->SetupBones(bones, int(out.size()), 0, time)) return false;
    std::memcpy(out.data(), bones, out.size_bytes());
    return true;
}
bool sourceEntityOrigin(int entity, float origin[3]) {
    if (entity < 0 || entity >= SourceEntitySlots) return false;
    auto client = sourceEntityList()->GetClientEntity(entity);
    auto renderable = client ? client->GetClientRenderable() : nullptr;
    if (!renderable) return false;
    const Vector& at = renderable->GetRenderOrigin();
    if (!std::isfinite(at.x) || !std::isfinite(at.y) || !std::isfinite(at.z)) return false;
    origin[0] = at.x; origin[1] = at.y; origin[2] = at.z;
    return true;
}
void setupSourceLighting(float x,float y,float z){
    auto modelRender=sourceModelRender();Vector center(x,y,z);auto table=*reinterpret_cast<void***>(modelRender);reinterpret_cast<void(*)(void*,const Vector&)>(table[abi::ModelRenderSetupLighting])(modelRender,center);
    // SetupLighting is an old two-light convenience path, even on hardware
    // supporting four model lights. It discards the other lights instead of
    // folding them into ambient. gm_construct's ceiling spotlight is third.
    // Keep its ambient/cubemap setup, then supply the same complete light list
    // as studio models through IEngineTool::GetLightingConditions.
    static void* lightingTools=nullptr;static ValidationOnce validation;
    validation.check([]{
#ifdef _WIN32
        auto dll=GetModuleHandleW(L"engine.dll");
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(GetProcAddress(dll,"CreateInterface"));
        auto base=reinterpret_cast<uintptr_t>(dll);
#else
        auto factory=reinterpret_cast<void*(*)(const char*,int*)>(gameInterfaceFactory(L"engine.dll"));
        auto base=gameLibraryBase(L"engine.dll");
#endif
        lightingTools=factory?factory("VENGINETOOL003",nullptr):nullptr;
        if(!lightingTools)throw std::runtime_error("Source map-lighting interface unavailable");
        auto slots=*reinterpret_cast<void***>(lightingTools);
        // Source's pinned x64 interface has the inherited destructor at slot 0 (slots 0-1 on Linux).
        requireOwnedSlots(lightingTools,L"engine.dll",{abi::EngineToolLightingConditions});
        requireAbiRva(L"engine.dll","lighting",reinterpret_cast<uintptr_t>(slots[abi::EngineToolLightingConditions])-base);
    });
    static_assert(sizeof(LightDesc_t)==88);
    Vector ambient[6];LightDesc_t lights[4];std::memset(lights,0,sizeof(lights));
    auto slots=*reinterpret_cast<void***>(lightingTools);
    int count=reinterpret_cast<int(*)(void*,const Vector&,Vector*,int,LightDesc_t*)>(slots[abi::EngineToolLightingConditions])(lightingTools,center,ambient,4,lights);
    if(count<0||count>4)throw std::runtime_error("Invalid Source map-light count");
    initialize();CMatRenderContextPtr context(renderContext());
    for(int i=0;i<4;i++)context->SetLight(i,lights[i]);
    std::memcpy(lastSourceLights.data(),lights,sizeof(lights));lastSourceLightCount=count;lastSourceLightOrigin=center;
}
namespace {
// groups is shared: a draw reads its own while Lua, which its materials can run, may take the shadow away.
using ShadowGroups=std::vector<std::pair<std::string,std::vector<unsigned>>>;
struct SourceShadow {World* host;int entity;uint64_t instance;std::vector<std::string> materials;float alpha;std::shared_ptr<const ShadowGroups> groups;};
std::map<IClientRenderable*,SourceShadow> sourceShadows;
using ShadowSetup=matrix3x4_t*(*)(void*,IClientRenderable*,int,int,void*,matrix3x4_t*);
using ShadowDraw=void(*)(void*,IClientRenderable*,const void*,matrix3x4_t*);
ShadowSetup originalShadowSetup=nullptr;ShadowDraw originalShadowDraw=nullptr;void** shadowTable=nullptr;
matrix3x4_t* shadowSetup(void* self,IClientRenderable* renderable,int body,int skin,void* info,matrix3x4_t* custom){
    // The carrier intentionally has no studio mesh. Its shadow uses deformed
    // native vertices, so DrawModelShadowSetup's studio mesh requirement is skipped.
    if(sourceShadows.contains(renderable)){static matrix3x4_t identity(1,0,0,0,0,1,0,0,0,0,1,0);return &identity;}
    return originalShadowSetup(self,renderable,body,skin,info,custom);
}
void shadowDraw(void* self,IClientRenderable* renderable,const void* info,matrix3x4_t* custom);
#ifdef _WIN32
void writeShadowSlot(size_t slot,void* value){DWORD previous;if(!VirtualProtect(shadowTable+slot,sizeof(void*),PAGE_READWRITE,&previous))throw std::runtime_error("Cannot install Source shadow callback");InterlockedExchangePointer(shadowTable+slot,value);DWORD ignored;VirtualProtect(shadowTable+slot,sizeof(void*),previous,&ignored);}
#else
// The vtable lies in read-only relocated data: writable for the store, then as it was.
void writeShadowSlot(size_t slot,void* value){
    int previous=posix::protection(shadowTable+slot);if(previous<0||!posix::setProtection(shadowTable+slot,sizeof(void*),previous|PROT_WRITE))throw std::runtime_error("Cannot install Source shadow callback");
    __atomic_store_n(shadowTable+slot,value,__ATOMIC_SEQ_CST);posix::setProtection(shadowTable+slot,sizeof(void*),previous);
}
#endif
void installSourceShadows(){
    if(shadowTable)return;auto render=sourceModelRender();auto table=*reinterpret_cast<void***>(render);
    // Fail closed if another native module already replaced either callback.
#ifdef _WIN32
    auto engine=GetModuleHandleW(L"engine.dll");for(int slot:{12,13}){MEMORY_BASIC_INFORMATION memory{};VirtualQuery(table[slot],&memory,sizeof(memory));if(memory.AllocationBase!=engine)throw std::runtime_error("Source shadow interface was replaced by another module");}
#else
    for(auto slot:{abi::ModelRenderShadowSetup,abi::ModelRenderShadow})if(!gameLibraryCode(L"engine.dll",table[slot]))throw std::runtime_error("Source shadow interface was replaced by another module");
#endif
    originalShadowSetup=reinterpret_cast<ShadowSetup>(table[abi::ModelRenderShadowSetup]);originalShadowDraw=reinterpret_cast<ShadowDraw>(table[abi::ModelRenderShadow]);shadowTable=table;
    try{writeShadowSlot(abi::ModelRenderShadowSetup,reinterpret_cast<void*>(shadowSetup));writeShadowSlot(abi::ModelRenderShadow,reinterpret_cast<void*>(shadowDraw));}catch(...){shutdownSourceShadows();throw;}
}
}
void registerSourceShadow(int entity,uint64_t instance,const std::vector<std::string>& names,float alpha,void* corpsePhysics){
    if(!std::isfinite(alpha)||alpha<0||alpha>1)throw std::runtime_error("Invalid shadow alpha");
    auto& owner=world().get(instance);if(!owner.sourceRig||names.size()!=owner.model->materials.size())throw std::runtime_error("Source shadow mapping does not match model");
    // Only an index inside the engine's entity list reaches GetClientEntity (renderer.hpp sourceEntityIndex).
    if(!corpsePhysics&&(entity<0||entity>=SourceEntitySlots))throw std::runtime_error("Invalid Source entity index");
    auto entities=sourceEntityList();
    // Client-only corpses have EntIndex -1. Source CRagdoll::Init stores its
    // C_BaseEntity in every IPhysicsObject's game data. Use that supported
    // physics interface, not the undocumented extended Lua-interface vtable.
    auto client=corpsePhysics?static_cast<IClientEntity*>(static_cast<IPhysicsObject*>(corpsePhysics)->GetGameData()):entities->GetClientEntity(entity);
    if(!client)throw std::runtime_error("Source shadow entity not available");
#ifdef _WIN32
    MEMORY_BASIC_INFORMATION region{};
    if(!VirtualQuery(*reinterpret_cast<void***>(client),&region,sizeof(region))||region.AllocationBase!=GetModuleHandleW(L"client.dll"))throw std::runtime_error("Source shadow physics owner is not a client entity");
#else
    if(!posix::readable(client,sizeof(void*))||!gameLibraryImage(L"client.dll",*reinterpret_cast<void***>(client)))throw std::runtime_error("Source shadow physics owner is not a client entity");
#endif
    auto renderable=client->GetClientRenderable();
    initialize();
    for(auto& name:names){
        auto material=sourceMaterial(name.c_str(),"Model textures");bool found=false;auto original=material->FindVar("$translucent_material",&found,false);
        // CreateMaterial supplies strings, but ShadowBuild requires a typed
        // IMaterial reference. Leaving it as a string loses texture alpha and
        // emits one engine warning per draw, causing severe frame-time spikes.
        if(found&&original->GetType()!=MATERIAL_VAR_TYPE_MATERIAL){auto source=sourceMaterial(original->GetStringValue(),"Model textures");if(!source||source->IsErrorMaterial())throw std::runtime_error("Shadow source material unavailable");original->SetMaterialValue(source);}
    }
    ShadowGroups groups;
    for(size_t i=0;i<names.size();i++){auto group=std::find_if(groups.begin(),groups.end(),[&](const auto& g){return g.first==names[i];});if(group==groups.end()){groups.push_back({names[i],{}});group=groups.end()-1;}group->second.push_back(unsigned(i));}
    installSourceShadows();sourceShadows[renderable]=SourceShadow{&world(),entity,instance,names,alpha,std::make_shared<const ShadowGroups>(std::move(groups))};
}
void removeSourceShadow(int entity){for(auto i=sourceShadows.begin();i!=sourceShadows.end();)if(i->second.entity==entity)i=sourceShadows.erase(i);else ++i;if(sourceShadows.empty())shutdownSourceShadows();}
void shutdownSourceShadows(){
    sourceShadows.clear();if(!shadowTable)return;
    if(shadowTable[abi::ModelRenderShadowSetup]==reinterpret_cast<void*>(shadowSetup))writeShadowSlot(abi::ModelRenderShadowSetup,reinterpret_cast<void*>(originalShadowSetup));
    if(shadowTable[abi::ModelRenderShadow]==reinterpret_cast<void*>(shadowDraw))writeShadowSlot(abi::ModelRenderShadow,reinterpret_cast<void*>(originalShadowDraw));shadowTable=nullptr;
}
namespace {
// One native draw, captured on the calling (main) thread. In Source's queued
// (multicore) mode it runs later on the render thread while the main thread
// already prepares the next frame, so it reads only this: the immutable model
// and snapshot, the rest data (under its lock) and copied instance state.
// cutout: RTX Remix draws only the triangles the alpha test leaves (Model::cutoutTriangles,
// and remixCut for parts a UV morph moves). subset: the soft triangles alone, or all but them.
// Most items have just one part. Keep ranges into the job's own flat list so
// extending or moving the job cannot leave a pointer into reallocated storage.
struct DrawItem {size_t first=0,count=0;IMaterial* material=nullptr;bool perPartColor=true,cutout=false;TriangleSubset subset=TriangleSubset::All;};
struct DrawJob {
    uint64_t instance=0;std::shared_ptr<Model> model;std::shared_ptr<const Snapshot> snapshot;
    std::shared_ptr<GpuRest> rest;std::shared_ptr<const std::vector<uint8_t>> firstPerson;std::shared_ptr<const RemixCutout> remixCut;
    std::shared_ptr<const damage::DrawState> damage;wet::InstanceWet::Draws wet;
    // What is drawn beneath holes where the model has nothing: the character's skin, by the material of a part that shows
    // it, or, without one or as the player chose, the cloth itself pushed in and darkened.
    damage::Lining lining=damage::Lining::None;std::shared_ptr<const damage::Skin> skin;IMaterial* skinMaterial=nullptr;
    uint64_t frame=0;unsigned renderView=0;bool sourceRig=false,frozen=false,edges=false,shadow=false;
    float rigScale=1,alphaScale=1;btVector3 center{0,0,0};RenderTint tint;
    std::vector<DrawItem> items;std::vector<unsigned> partIds;
    std::span<const unsigned> parts(const DrawItem& item)const{return std::span<const unsigned>(partIds).subspan(item.first,item.count);}
};
// Failures and errors of draws that ran on the render thread, for the main thread.
std::mutex asyncMutex;std::string asyncError;std::vector<std::pair<uint64_t,std::string>> gpuFailures;
std::atomic<int64_t> outstandingCalls{0};std::atomic<uint64_t> queuedCallsTotal{0};
// Bumped when the module closes with calls still queued somewhere (see
// closeRenderQueue): calls of an earlier session no longer run their work.
std::atomic<uint64_t> callSession{0};
// ABI mirror of tier1's CFunctor: IRefCounted AddRef/Release, virtual
// destructor, operator() (vtable slot 3 under MSVC, 4 under GCC: both compilers lay
// this out exactly as they laid out the engine's CFunctor).
struct SourceFunctor {virtual int AddRef()=0;virtual int Release()=0;virtual ~SourceFunctor(){}virtual void operator()()=0;unsigned userId=0;};
// This module's vtable for RenderThreadCall, which tells its calls apart from
// Source's in a render queue.
std::atomic<const void*> renderCallTable{nullptr};
// One native call for the render thread. The queue runs operator() once and
// then drops the element without destroying or releasing it (Source resets its
// per-frame arenas), so the call frees itself when it has run. A draw may be
// dropped instead (discard) when the queue has to be emptied early.
class RenderThreadCall final:public SourceFunctor {
    std::function<void()> work;uint64_t session=callSession.load();
public:
    const bool draw;
    RenderThreadCall(std::function<void()> w,bool isDraw):work(std::move(w)),draw(isDraw){outstandingCalls++;renderCallTable=*reinterpret_cast<const void* const*>(this);}
    ~RenderThreadCall()override{outstandingCalls--;}
    int AddRef()override{return 1;}
    int Release()override{return 1;}
    // Called by Source's render thread; nothing may escape into it.
    void operator()()override{
        if(session==callSession.load()){std::lock_guard lock(renderMutex);
         try{work();}catch(const std::exception& e){std::lock_guard l(asyncMutex);asyncError=e.what();}catch(...){std::lock_guard l(asyncMutex);asyncError="Native render call failed";}}
        delete this;
    }
    void discard(){delete this;}
};
// What GMod's IMatRenderContext::GetCallQueue returns on the queued context
// (this+0x2B0): not tier1's virtual ICallQueue but the context's concrete call
// list, a singly linked list of {next, functor} elements followed by the bump
// allocator the elements come from (next pointer, 16 MB buffer). Source's own
// studiorender.dll appends to it inline exactly as appendCall does; the render
// thread runs each functor's operator() in order, then resets the list.
struct QueueElement {QueueElement* next;SourceFunctor* functor;};
struct SourceCallList {QueueElement* head;QueueElement* tail;uint8_t* next;uint8_t buffer[8];};
static_assert(offsetof(SourceCallList,next)==2*sizeof(void*)&&offsetof(SourceCallList,buffer)==3*sizeof(void*));
constexpr size_t CallListCapacity=0x1000000;
constexpr ptrdiff_t CallListOffset=abi::CallListOffset;
bool insideCallList(const SourceCallList* list,const void* p){auto b=static_cast<const uint8_t*>(p);return b>=list->buffer&&b<list->buffer+CallListCapacity;}
bool callListValid(const SourceCallList* list){
    return list->next&&list->next>=list->buffer&&list->next<=list->buffer+CallListCapacity&&(list->head==nullptr)==(list->tail==nullptr)
        &&(!list->head||(insideCallList(list,list->head)&&insideCallList(list,list->tail)));
}
void appendCall(SourceCallList* list,SourceFunctor* call){
    // Fail closed on anything but the layout the pinned builds have.
    if(!callListValid(list))throw std::runtime_error("Unexpected Source render queue layout");
    uint8_t* end=list->buffer+CallListCapacity;
    auto at=reinterpret_cast<uint8_t*>((reinterpret_cast<uintptr_t>(list->next)+7)&~uintptr_t(7));
    if(at+sizeof(QueueElement)>end)throw std::runtime_error("Source render queue is full");
    auto element=reinterpret_cast<QueueElement*>(at);list->next=at+sizeof(QueueElement);
    element->next=nullptr;element->functor=call;
    if(list->tail)list->tail->next=element;else list->head=element;
    list->tail=element;
}
// Unlinks this module's calls from a call list, in queue order; Source's own
// calls stay queued as they were. Elements stay in the list's arena, which
// Source resets when it runs the list.
std::vector<RenderThreadCall*> takeCalls(SourceCallList* list){
    std::vector<RenderThreadCall*> taken;auto table=renderCallTable.load();
    if(!table||!callListValid(list))return taken;
    QueueElement* previous=nullptr;size_t visited=0;
    for(auto element=list->head;element;){
        if(!insideCallList(list,element)||++visited>CallListCapacity/sizeof(QueueElement))break;
        auto next=element->next;
        if(element->functor&&*reinterpret_cast<const void* const*>(element->functor)==table){
            taken.push_back(static_cast<RenderThreadCall*>(element->functor));
            if(previous)previous->next=next;else list->head=next;
            if(list->tail==element)list->tail=previous;
        }else previous=element;
        element=next;
    }
    return taken;
}
}
static constexpr VertexFormat_t commonFormat=VERTEX_POSITION|VERTEX_NORMAL|VERTEX_COLOR|VERTEX_FORMAT_VERTEX_SHADER|VERTEX_USERDATA_SIZE(4)|(2ULL<<TEX_COORD_SIZE_BIT);
static constexpr VertexFormat_t fixedFormat=VERTEX_POSITION|VERTEX_NORMAL|VERTEX_COLOR|(2ULL<<TEX_COORD_SIZE_BIT);
// The calling thread gets the queued context (CMatQueuedRenderContext) on the
// main thread in multicore mode, the hardware context (CMatRenderContext)
// otherwise and on the render thread. They are told apart by their RTTI class,
// which holds across game builds; each class's vtable is remembered once seen.
static std::atomic<void*> queuedContextTable{nullptr},hardwareContextTable{nullptr};
static void* contextClass(IMatRenderContext* context){
    auto table=*reinterpret_cast<void**>(context);
    if(table==hardwareContextTable.load(std::memory_order_relaxed)||table==queuedContextTable.load(std::memory_order_relaxed))return table;
    auto name=rttiClass(context,L"materialsystem.dll");
#ifdef _WIN32
    if(name==".?AVCMatRenderContext@@")hardwareContextTable=table;
    else if(name==".?AVCMatQueuedRenderContext@@")queuedContextTable=table;
#else
    if(name=="17CMatRenderContext")hardwareContextTable=table;
    else if(name=="23CMatQueuedRenderContext")queuedContextTable=table;
#endif
    return table;
}
static bool recordsForRenderThread(IMatRenderContext* context){return contextClass(context)==queuedContextTable.load(std::memory_order_relaxed);}
static bool drawsDirectly(IMatRenderContext* context){return contextClass(context)==hardwareContextTable.load(std::memory_order_relaxed);}
// Source's queued material system hands the main thread a render context that
// records calls for its render thread. A native draw is recorded there as one
// call: it runs on the render thread, in order with the calls recorded before
// it (lighting, flashlight state, clip planes), where the thread's context is
// the hardware one, so buffers are created, filled and drawn directly as in
// mat_queue_mode 0. Otherwise the work runs now. Returns true when queued.
// A draw (draw=true) may be dropped when the queue is emptied early.
static bool submit(std::function<void()> work,bool draw){
    initialize();CMatRenderContextPtr context(renderContext());
    if(drawsDirectly(context)){std::lock_guard lock(renderMutex);work();return false;}
    if(!recordsForRenderThread(context))throw std::runtime_error("Unrecognized Source render context");
    auto list=reinterpret_cast<SourceCallList*>(context->GetCallQueue());
    if(reinterpret_cast<char*>(list)-reinterpret_cast<char*>(static_cast<IMatRenderContext*>(context))!=CallListOffset)throw std::runtime_error("Unexpected Source render queue");
    auto call=new RenderThreadCall(std::move(work),draw);
    try{appendCall(list,call);}catch(...){delete call;throw;}
    queuedCallsTotal++;frameQueued++;return true;
}
static Json queueStats(){
    Json out={{"outstandingCalls",outstandingCalls.load()},{"queuedCallsTotal",queuedCallsTotal.load()}};
    // The calling thread's context, as submit() classifies it.
#ifdef _WIN32
    if(materials){CMatRenderContextPtr context(renderContext());const auto base=reinterpret_cast<uintptr_t>(GetModuleHandleW(L"materialsystem.dll"));
#else
    if(materials){CMatRenderContextPtr context(renderContext());const auto base=gameLibraryBase(L"materialsystem.dll");
#endif
        out["threadMode"]=int(callMaterials<MaterialThreadMode_t>(materialSlots().threadMode));out["materialSlotShift"]=materialShift;out["contextVtableRva"]=reinterpret_cast<uintptr_t>(*reinterpret_cast<void**>(static_cast<IMatRenderContext*>(context)))-base;
        auto rva=[&](void* table){return table?reinterpret_cast<uintptr_t>(table)-base:0;};
        out["contextClass"]=rttiClass(static_cast<IMatRenderContext*>(context),L"materialsystem.dll");
        out["queuedContextRva"]=rva(queuedContextTable.load());out["hardwareContextRva"]=rva(hardwareContextTable.load());
        out["recordsForRenderThread"]=recordsForRenderThread(context);out["drawsDirectly"]=drawsDirectly(context);
        if(recordsForRenderThread(context)){
            auto list=reinterpret_cast<SourceCallList*>(context->GetCallQueue());out["callListOffset"]=reinterpret_cast<char*>(list)-reinterpret_cast<char*>(static_cast<IMatRenderContext*>(context));
            if(list)out["callListUsedBytes"]=list->next-list->buffer;
        }}
    return out;
}
// Leaves no call of this module queued for the render thread. Needed before
// anything a queued call uses goes away (worker pool, render buffers, this
// module). IMaterialSystem::Lock waits for the render thread to finish the
// calls handed to it (the previous frame) and makes the hardware context the
// calling thread's, but the frame the main thread is recording stays queued:
// Source runs it at the end of the frame, or when it leaves multicore mode, as
// disconnecting does after the client Lua state (and this module) is gone.
// So this module's calls are taken out of that queue and, while locked, run
// here in order; draws are dropped (the frame is incomplete), the rest (buffer
// releases, counters) runs.
void drainRenderQueue(){
    if(!materials||outstandingCalls.load()<=0)return;
    SourceCallList* list=nullptr;
    {CMatRenderContextPtr context(renderContext());
     if(recordsForRenderThread(context)){auto calls=reinterpret_cast<SourceCallList*>(context->GetCallQueue());
         if(reinterpret_cast<char*>(calls)-reinterpret_cast<char*>(static_cast<IMatRenderContext*>(context))==CallListOffset)list=calls;}}
    auto lock=callMaterials<MaterialLock>(materialSlots().lock);
    for(auto call:list?takeCalls(list):std::vector<RenderThreadCall*>{}){if(call->draw)call->discard();else (*call)();}
    callMaterials<void>(materialSlots().unlock,lock);
}
// Module close: drains the queue; should a call of this module still be queued
// where the drain cannot reach it, the module stays loaded until the process
// exits so that Source can still run the call, which then does nothing.
void closeRenderQueue(){
    drainRenderQueue();
    if(outstandingCalls.load()<=0)return;
#ifdef _WIN32
    callSession++;HMODULE self=nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_PIN,reinterpret_cast<LPCWSTR>(&closeRenderQueue),&self);
#else
    // RTLD_NODELETE pins this module: the game's dlclose leaves it mapped.
    callSession++;Dl_info info{};if(dladdr(reinterpret_cast<const void*>(&closeRenderQueue),&info)&&info.dli_fname)dlopen(info.dli_fname,RTLD_NOW|RTLD_NOLOAD|RTLD_NODELETE);
#endif
}
std::string takeAsyncRenderError(){std::lock_guard lock(asyncMutex);std::string error;error.swap(asyncError);return error;}
// A hardware-path failure reported by an earlier draw returns the instance to
// CPU skinning (the next snapshot deforms every vertex again).
static void applyGpuFailures(Instance& instance){
    std::string reason;
    {std::lock_guard lock(asyncMutex);if(gpuFailures.empty())return;
     for(auto it=gpuFailures.begin();it!=gpuFailures.end();)if(it->first==instance.id){reason=it->second;it=gpuFailures.erase(it);}else ++it;}
    if(reason.empty())return;instance.gpuBlocked=true;instance.gpuBlockReason=reason;instance.poseDirty=true;
}
// Main thread: the instance state every draw item of a job shares.
static bool prepareDraw(Instance& instance,DrawJob& job,bool edges,RenderTint tint){
    if(renderSuspended)return false;
    instance.lastDrawFrame=renderFrame;
    initialize();instance.ensureSnapshot();if(!instance.snapshot)return false;
    job.instance=instance.id;job.model=instance.model;job.snapshot=instance.snapshot;job.rest=instance.gpuRest;
    job.frame=renderFrame;job.renderView=instance.renderView;job.sourceRig=instance.sourceRig!=nullptr;job.frozen=instance.frozen;job.edges=edges;job.tint=tint;
    job.rigScale=instance.sourceRig?instance.sourceRig->scale:1.f;
    if(instance.renderView&&instance.sourceRig){
        if(!instance.firstPersonMask)instance.firstPersonMask=std::make_shared<const std::vector<uint8_t>>(firstPersonTriangles(*instance.model,*instance.sourceRig,false));
        job.firstPerson=instance.firstPersonMask;
    }
    job.center=instance.presentationBones.empty()?(instance.snapshot->minimum+instance.snapshot->maximum)*.5f:instance.presentationBones[0].getOrigin();
    // RTX Remix: triangles a UV morph moves are cut at this instance's current UVs,
    // again only when they change, and while they keep changing at most every few
    // frames (remixCutDue). An unchanged cut keeps its revision, so the render
    // thread keeps the index lists it built from it.
    if(remixFixedFunction&&!instance.model->uvCutoutTriangles.empty()){
        if(remixCutDue(instance.remixCutout!=nullptr,instance.remixCutoutVersion,instance.snapshot->uvVersion,renderFrame,instance.remixCutoutFrame)){
            Measure time{remixCutMs};const auto* source=instance.snapshot->source.get();
            auto cut=source?cutRemixTriangles(*instance.model,true,[&](unsigned i){return skinnedUv(*source,i);}):cutRemixTriangles(*instance.model,instance.snapshot->vertices);
            if(!instance.remixCutout||cut.keep!=instance.remixCutout->keep){cut.revision=++remixCutRevision;instance.remixCutout=std::make_shared<const RemixCutout>(std::move(cut));}
            instance.remixCutoutVersion=instance.snapshot->uvVersion;instance.remixCutoutFrame=renderFrame;remixCutRecomputes++;
        }
        job.remixCut=instance.remixCutout;
    }
    // Bullet damage: the parts with holes, their masks and damaged triangles (immutable, shared with queued draws).
    job.damage=instance.damage?instance.damage->drawState():nullptr;
    if(instance.wet)job.wet=instance.wet->draws();
    if(job.damage&&std::any_of(job.damage->parts.begin(),job.damage->parts.end(),[](const damage::DrawState::Part& p){return p.beneath!=nullptr;})){
        job.lining=damage::lining();
        if(job.lining==damage::Lining::Skin)if(auto skin=damage::skinOf(instance.model);skin&&skin->part>=0&&size_t(skin->part)<instance.colorNames.size()&&!instance.colorNames[size_t(skin->part)].empty())
            // A material the game has not made yet is made by the time the part is drawn; until then the hole is dark.
            try{job.skinMaterial=findMaterial(instance.colorNames[size_t(skin->part)]);job.skin=std::move(skin);}catch(const std::exception&){}
    }
    return true;
}
// Main thread: one material bind over the requested parts that are visible and
// not transparent. A material or pass the hardware path cannot cover returns
// the instance to CPU skinning here (the snapshot is re-published).
// RTX Remix traces alpha-tested draws as opaque for shadows (until opacity
// micromaps, which it bakes over tens of seconds and coarsely, catch up), so MMD
// overlay layers that raster alpha testing removes (hair highlight and shadow
// shells, stockings over legs) left what lies beneath them dark. For a part's
// own generated material (never an override): triangles with no texel at the
// 0.5 reference are not drawn, as raster shows nothing of them, and a layer
// left with none is skipped; one whose remaining triangles are mostly cut away
// is blended instead, which Remix renders without shadows and which matches the
// test for the binary alpha of such layers. Mostly opaque parts keep the test.
// Parts a UV morph moves (Material::dynamicCutout) are cut per instance at their
// current UVs instead and skipped only while nothing of them is left. Whether one
// blends is decided once per model over every style it shows, never by an
// instance's UVs: the engine material is shared by every instance (cutout.hpp).
static bool generatedMaterial(const Instance& instance,unsigned part,const std::string& name){
    return (part<instance.colorNames.size()&&instance.colorNames[part]==name)||(part<instance.depthNames.size()&&instance.depthNames[part]==name);
}
static void addDrawItem(Instance& instance,DrawJob& job,std::span<const unsigned> requested,const std::string& name,bool perPartColor,TriangleSubset subset=TriangleSubset::All){
    auto& model=*job.model;DrawItem item;item.first=job.partIds.size();item.perPartColor=perPartColor;
    // A model without soft triangles has nothing to split: Firm draws everything.
    item.subset=model.softTriangles.size()*3==model.indices.size()?subset:TriangleSubset::All;
    for(auto candidate:requested){if(candidate>=model.materials.size())throw std::runtime_error("Invalid material index");if(candidate<instance.materialVisible.size()&&!instance.materialVisible[candidate])continue;auto& m=job.snapshot->materials[candidate];if((job.edges&&!m.edge)||m.alpha<=.0001f)continue;
        if(remixFixedFunction&&remixPartHidden(model.materials[candidate],job.remixCut.get(),candidate)&&generatedMaterial(instance,candidate,name))continue;
        if(subset==TriangleSubset::Soft&&(item.subset!=subset||!model.materials[candidate].softTriangles))continue;
        job.partIds.push_back(candidate);}
    item.count=job.partIds.size()-item.first;
    if(!item.count)return;
    item.material=findMaterial(name);
    if(remixFixedFunction&&!item.material->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT)){
        bool cutAway=false;for(auto part:job.parts(item))cutAway|=remixPartBlends(model.materials[part])&&generatedMaterial(instance,part,name);
        if(cutAway){item.material->SetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT,true);item.material->RecomputeStateSnapshots();}
    }
    // Triangles the test removes entirely are not drawn under Remix: a near-empty
    // shell drawn blended over the body hid the body behind it (Furina's legs).
    if(remixFixedFunction&&!model.cutoutTriangles.empty()){
        item.cutout=true;for(auto part:job.parts(item))item.cutout&=generatedMaterial(instance,part,name);
    }
    // Streamed vertices have the fixed function's own layout. A material that wants another, or a pass that is not the colour
    // pass, takes a snapshot with every vertex instead. So does a character with a colour one sees through: merged, a fold of it
    // looked solid that was not with each part drawn alone, and it needs no speed. As long as something like that is drawn it
    // renews the block, so that a player's override does not make the character change over again and again; two seconds after
    // the last one it streams.
    if(!remixFixedFunction||!nativeVertexCache||job.edges||job.shadow||job.tint.a*job.alphaScale<1||item.material->GetVertexFormat()!=fixedFormat){
        instance.streamBlockedUntil=renderFrame+120;
        if(job.snapshot->source){instance.poseDirty=true;instance.ensureSnapshot();job.snapshot=instance.snapshot;if(!job.snapshot||job.snapshot->source){job.snapshot=nullptr;job.items.clear();return;}}
    }
    if(job.snapshot->gpu){
        const char* reason=remixFixedFunction?"fixed-function renderer":!nativeVertexCache?"vertex cache disabled":job.edges?"edge pass":
            ((item.material->GetVertexFormat()&~VERTEX_FORMAT_COMPRESSED)|commonFormat)!=commonFormat?"material vertex format":!skinCapable(item.material)?"shader without hardware skinning":nullptr;
        if(reason){instance.gpuBlocked=true;instance.gpuBlockReason=std::string(reason)+" ("+name+", "+item.material->GetShaderName()+")";instance.poseDirty=true;instance.ensureSnapshot();job.snapshot=instance.snapshot;if(!job.snapshot){job.items.clear();return;}}
    }
    job.items.push_back(std::move(item));
}
static void executeItem(const DrawJob& job,const DrawItem& draw,std::span<const unsigned> parts,int damagePass=-1);
static void executeStreamed(const DrawJob& job);
// Where the hardware context is current: the caller, or Source's render thread.
static void executeJob(const DrawJob& job){
    Measure measure{nativeMs};Measure shadowTime{shadowMs,job.shadow};
    if(job.snapshot->source){executeStreamed(job);return;}
    for(auto& item:job.items)executeItem(job,item,job.parts(item));
}
static void drawPrepared(Instance& instance,bool edges,RenderTint tint,bool shadow,float alphaScale,const std::function<void(DrawJob&)>& fill){
    // Finding and binding the materials can run Lua, which may remove the instance: it stays until this returns.
    DrawScope drawing;
    applyGpuFailures(instance);
    auto job=std::make_shared<DrawJob>();
    {Measure time{prepareMs};job->shadow=shadow;job->alphaScale=alphaScale;if(!prepareDraw(instance,*job,edges,tint))return;fill(*job);}
    if(job->items.empty()||!job->snapshot)return;
    if(!submit([job]{executeJob(*job);},true))applyGpuFailures(instance);
}
void drawNative(uint64_t id,unsigned part,const std::string& name,bool edges,RenderTint tint){
    drawInstanceNative(world().get(id),part,name,edges,tint);
}
void drawInstanceNative(Instance& instance,unsigned part,const std::string& name,bool edges,RenderTint tint){unsigned parts[]={part};drawInstanceNativeParts(instance,parts,name,edges,tint,true);}
// Parts are filtered for visibility and alpha; the first remaining part
// supplies the modulation for the whole bind.
void drawInstanceNativeParts(Instance& instance,std::span<const unsigned> requested,const std::string& name,bool edges,RenderTint tint,bool perPartColor){
    drawPrepared(instance,edges,tint,false,1.f,[&](DrawJob& job){addDrawItem(instance,job,requested,name,perPartColor);});
}
void drawInstanceNativeBatch(Instance& instance,std::span<const PartDraw> parts,RenderTint tint){
    drawPrepared(instance,false,tint,false,1.f,[&](DrawJob& job){
        job.items.reserve(parts.size());job.partIds.reserve(parts.size());
        for(auto& draw:parts){unsigned one[]={draw.part};addDrawItem(instance,job,one,draw.name,true,draw.subset);if(!job.snapshot)return;}
    });
}
namespace {
void shadowDraw(void* self,IClientRenderable* renderable,const void* info,matrix3x4_t* custom){
    auto at=sourceShadows.find(renderable);if(at==sourceShadows.end()){originalShadowDraw(self,renderable,info,custom);return;}
    if(renderSuspended)return;
    try{
        const auto& binding=at->second;WorldScope realm(binding.host);auto found=world().instances.find(binding.instance);if(found==world().instances.end())return;auto& instance=*found->second;
        if(binding.alpha<=0)return;
        const auto groups=binding.groups;
        // Parts sharing a shadow material draw in one bind; parts whose alpha
        // differs split into sub-groups. The depth-only pass has no order and
        // no per-part colour. The binding's alpha scales each bind where it runs.
        drawPrepared(instance,false,{},true,binding.alpha,[&](DrawJob& job){
            for(auto& [name,members]:*groups){
                std::vector<std::pair<int,unsigned>> keyed;keyed.reserve(members.size());
                for(auto part:members){float alpha=part<job.snapshot->materials.size()?job.snapshot->materials[part].alpha:1.f;keyed.push_back({int(std::lround(std::clamp(alpha,0.f,1.f)*255)),part});}
                std::sort(keyed.begin(),keyed.end());
                for(size_t i=0;i<keyed.size();){std::vector<unsigned> parts;size_t j=i;while(j<keyed.size()&&keyed[j].first==keyed[i].first)parts.push_back(keyed[j++].second);addDrawItem(instance,job,parts,name,false);if(!job.snapshot)return;i=j;}
            }
        });
        shadowDraws++;
    }catch(const std::exception& error){shadowError=error.what();}
}
}
namespace {
// Bullet damage: the runtime applies a part's mask to the draws this thread issues while the scope lasts
// (rtxmask_SetForDraws is per thread, and these draws run where the hardware context is current; see submit).
struct DamageMaskScope {
    rtxmask_SetForDrawsFn set=nullptr;
    explicit DamageMaskScope(uint64_t mask){if(!mask)return;auto& api=damage::maskApi();if(api.setForDraws&&api.setForDraws(mask)==RTXMASK_OK)set=api.setForDraws;}
    ~DamageMaskScope(){if(set)set(0);}
};
// How wet a character is, in the same way: the renderer's number for the state of what these draws show (wet.hpp).
struct WetScope {
    rtxwet_SetForDrawsFn set=nullptr;
    explicit WetScope(unsigned slot){if(!slot)return;auto& api=wet::api();if(api.ready()&&api.forDraws(slot)==RTXWET_OK)set=api.forDraws;}
    ~WetScope(){if(set)set(0);}
};
}
// damagePass: -1 a part as it is, or split when it has holes; 0 a damaged part's other triangles, drawn as they are;
// 1 its damaged triangles, drawn with its damage mask; 2 and 3 those of them with nothing beneath, once more a little
// further in: 2 where the clothing is the body (the character's skin), 3 inside something else that is closed (dark).
static void executeItem(const DrawJob& job,const DrawItem& draw,std::span<const unsigned> parts,int damagePass){
    const auto& snapshot=job.snapshot;const auto& model=*job.model;unsigned part=parts[0];
    if(remixFixedFunction&&parts.size()>1){
        for(auto single:parts){unsigned one[]={single};executeItem(job,draw,one);}return;
    }
    // Source batches shadow, depth and override materials. Isolate only the
    // parts with cuts and keep the other runs batched in their original order.
    if (job.damage && parts.size()>1) {
        size_t start=0;
        for (size_t i=0; i<parts.size(); ++i) if (job.damage->find(parts[i])) {
            if (i>start) executeItem(job,draw,parts.subspan(start,i-start));
            executeItem(job,draw,parts.subspan(i,1));
            start=i+1;
        }
        if (start) {
            if (start<parts.size()) executeItem(job,draw,parts.subspan(start));
            return;
        }
    }
    const damage::DrawState::Part* damagedPart=job.damage&&parts.size()==1?job.damage->find(part):nullptr;
    if(damagedPart&&damagePass<0){
        executeItem(job,draw,parts,0);executeItem(job,draw,parts,1);
        // Not beneath a part one sees through as it is: what lies beneath would show through the cloth beside the hole.
        if(damagedPart->beneath&&job.lining!=damage::Lining::None&&!job.edges&&!job.shadow&&(damagedPart->geometry||draw.subset!=TriangleSubset::Soft)&&!draw.material->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT)){
            executeItem(job,draw,parts,2);executeItem(job,draw,parts,3);
        }
        return;
    }
    if(!damagedPart)damagePass=-1;
    const bool beneath=damagePass>=2,skinned=damagePass==2&&job.skinMaterial;
    const auto* cutMesh=damagedPart ? damagedPart->geometry.get() : nullptr;
    if(beneath&&!skinned&&!cutMesh&&!job.damage->dark)return;
    // Keep the original model's vertex buffers and exclude the affected
    // triangles at draw time. Frozen and hardware-skinned jobs share them.
    std::span<const uint8_t> cut;
    if (cutMesh && damagePass==0) {
        cut=*damagedPart->triangles;
        damagePass=-1;
        ++damageIntactDraws;
    }
    auto engineMaterial=skinned?job.skinMaterial:draw.material;const bool edges=job.edges,perPartColor=draw.perPartColor;const auto& tint=job.tint;
    const std::span<const uint8_t> firstPerson=job.firstPerson?std::span<const uint8_t>(*job.firstPerson):std::span<const uint8_t>{};
    auto& material=snapshot->materials[part];
    float originalColor[3];engineMaterial->GetColorModulation(originalColor,originalColor+1,originalColor+2);float originalAlpha=engineMaterial->GetAlphaModulation();
    struct RestoreMaterial{IMaterial* material;float alpha;float r,g,b;~RestoreMaterial(){material->AlphaModulate(alpha);material->ColorModulate(r,g,b);}} restoreMaterial{engineMaterial,originalAlpha,originalColor[0],originalColor[1],originalColor[2]};
    // Lua render.SetColorModulation/SetBlend target studio rendering. These
    // immediate IMesh submissions need entity modulation on the bound material.
    const auto& tone=skinned?snapshot->materials[size_t(job.skin->part)]:material;
    if(job.sourceRig){engineMaterial->AlphaModulate((beneath?1.f:std::clamp(material.alpha,0.f,1.f))*originalAlpha*job.alphaScale*tint.a);if(perPartColor)engineMaterial->ColorModulate(tone.diffuse.x()*originalColor[0]*tint.r,tone.diffuse.y()*originalColor[1]*tint.g,tone.diffuse.z()*originalColor[2]*tint.b);else engineMaterial->ColorModulate(originalColor[0]*tint.r,originalColor[1]*tint.g,originalColor[2]*tint.b);}
    auto constant=[&](int reg,btVector3 value,float w){float values[]={value.x(),value.y(),value.z(),w};const char* axes[]={"x","y","z","w"};for(int k=0;k<4;k++){auto key="$c"+std::to_string(reg)+"_"+axes[k];bool found=false;auto var=engineMaterial->FindVar(key.c_str(),&found,false);if(found)var->SetFloatValue(values[k]);}};
    // These uniforms belong to the legacy screenspace_general shader. Source
    // model/depth/shadow shaders have none of them; avoid 17 name lookups and
    // temporary strings per material/pass on the native carrier path.
    if(!job.sourceRig){
        constant(0,material.diffuse,material.alpha);constant(1,material.ambient,float(material.sphereMode));constant(2,material.specular,material.power);constant(3,material.edgeColor,material.edgeAlpha);
        bool found=false;auto blend=engineMaterial->FindVar("$invviewprojmat",&found,false);if(found){VMatrix matrix;for(int r=0;r<4;r++)for(int c=0;c<4;c++)matrix[r][c]=r==c?1.f:0.f;for(int r=0;r<3;r++)for(int c=0;c<4;c++)matrix[r][c]=material.textureBlend[r][c];blend->SetMatrixValue(matrix);}
    }
    CMatRenderContextPtr context(renderContext());
    // Draws run where the hardware context is current (see submit). Vertices
    // written through the queued context would be copied into a bounded Source
    // arena, which detailed multi-model scenes exhaust.
    if(!drawsDirectly(context))throw std::runtime_error("Native character model draw reached a render context other than the hardware one");
    context->Bind(engineMaterial);frameBinds++;
    context->MatrixMode(MATERIAL_MODEL);context->PushMatrix();context->LoadIdentity();context->SetNumBoneWeights(0);
    struct RestoreMatrix{IMatRenderContext* context;~RestoreMatrix(){context->MatrixMode(MATERIAL_MODEL);context->PopMatrix();}} restore{context};
    struct RestoreProjection{
        IMatRenderContext* context;bool changed=false;
        ~RestoreProjection(){if(changed){context->MatrixMode(MATERIAL_PROJECTION);context->PopMatrix();context->MatrixMode(MATERIAL_MODEL);}}
    } restoreProjection{context};
    float layerSeparation=0;
    // Under RTX Remix a part's soft triangles (blended) sit where its own layer does.
    const bool softRemix=remixFixedFunction&&draw.subset==TriangleSubset::Soft;
    // On Source a part's soft triangles blend after their opaque core (the same triangles
    // alpha-tested at 247/255 in the opaque pass), a few depth steps behind it: they lose
    // to the core's own depth wherever it drew, so neither their colour nor their
    // flashlight passes land twice on its texels, and they still sit above the layers
    // the part lies on.
    const bool softBlend=!remixFixedFunction&&draw.subset==TriangleSubset::Soft&&engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT);
    const auto& layerRanks=remixFixedFunction?model.tracedLayerRanks:model.lightLayerRanks;
    const bool layered=!beneath&&lightOverlapGuard&&job.sourceRig&&perPartColor&&parts.size()==1&&part<layerRanks.size()&&
       layerRanks[part]&&(softRemix||softBlend||!engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT))&&
       !engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_ADDITIVE)&&!engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_IGNOREZ);
    if(layered||softBlend){
        // Break only known coplanar material ties, by a few depth-buffer units.
        // Use exactly the same projection in the base and flashlight passes:
        // the depth buffer then selects the top layer *per covered sample*.
        // Alpha-test holes retain the lower surface, with no stencil ownership
        // conflicts and no edits to world vertices, normals, UVs or physics.
        const unsigned layers=layerRanks.empty()?0:*std::max_element(layerRanks.begin(),layerRanks.end());
        const unsigned rank=layered?layerRanks[part]:0;
        if(remixFixedFunction){
            // Remix infers cameras from projection matrices. Raster depth bias
            // makes these layers look like a different camera and drops them.
            // Separate ONLY the render copies by a fraction of a Source unit
            // along their normals. The PMX, skinning and physics stay unchanged.
            layerSeparation=remixLayerSeparation(rank,layers);
        }else{
            VMatrix projection;context->GetMatrix(MATERIAL_PROJECTION,&projection);
            Vector camera;context->GetWorldSpaceCameraPosition(&camera);
            auto center=job.center;
            const float distance=std::max(8.f,(center-btVector3(camera.x,camera.y,camera.z)).length());
            // Skinning/Source angle quantization can separate copies by more than
            // one depth unit. Keep a small world-equivalent allowance, tapering
            // with distance, with only a floating-point precision floor.
            const float step=std::min(.025f,.15f/float(layers+1));
            const float unit=std::max(0x1p-23f,step*std::abs(projection[2][3])/(distance*distance));
            // The soft blend's push: 16 steps of a 24-bit depth buffer, under half a layer
            // step, so a ranked overlay's sheer texels stay above the layer below it.
            const float offset=float(rank)*unit-(softBlend?std::min(0x1p-20f,unit*.5f):0.f);
            for(int j=0;j<4;j++)projection[2][j]-=offset*projection[3][j];
            context->MatrixMode(MATERIAL_PROJECTION);context->PushMatrix();context->LoadMatrix(projection);
            context->MatrixMode(MATERIAL_MODEL);restoreProjection.changed=true;
        }
    }
    std::span<const uint8_t> lightMask;LightMask* maskEntry=nullptr;
    // The opaque pass and its additive lights must use the same owner. Leaving
    // both nearly coincident copies in the depth-writing pass can make a copy
    // we omit from the light pass win depth (dark triangles), or vice versa.
    // Match the current deformed positions AND cutout UV coverage; independent
    // morph surfaces and intentionally blended materials remain untouched.
    // Not under RTX Remix: it traces through what its opacity micromaps cut
    // from an upper layer (above, the layers are separated along their normals
    // instead), so a dropped lower layer left holes. Furina's legs vanished
    // under her stocking shell, which Remix renders transparent above the ankle.
    if(lightOverlapGuard&&!remixFixedFunction&&job.sourceRig&&!edges&&!model.lightOverlaps.empty()&&
       !engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT)&&!engineMaterial->GetMaterialVarFlag(MATERIAL_VAR_ADDITIVE)){
        auto& filter=lightMasks[{job.instance,job.renderView}];
        if(filter.snapshot.lock()!=snapshot||filter.geometry!=snapshot->geometry){
            Measure time{overlapMs};
            auto triangles=lightOverlapMask(model,*snapshot,std::max(.0005f,job.rigScale*.0001f),
                job.renderView?firstPerson:std::span<const uint8_t>{});
            if(triangles!=filter.triangles){filter.triangles=std::move(triangles);filter.ranges.clear();}
            filter.snapshot=snapshot;filter.geometry=snapshot->geometry;
        }
        lightMask=filter.triangles;maskEntry=&filter;
    }
    // Soft alpha: a draw covers a part's soft triangles alone (its soft-alpha copy, on
    // Source also its core) or all the others (its own material). Per-part index lists
    // filter them when built (one draw per chunk, as Remix needs); the shared paths mask
    // their ranges, by the overlap guard's owners as well in the opaque passes.
    const std::span<const uint8_t> subsetMask=draw.subset==TriangleSubset::Soft?std::span<const uint8_t>(model.softTriangles):
        draw.subset==TriangleSubset::Firm?std::span<const uint8_t>(model.firmTriangles):std::span<const uint8_t>{};
    std::span<const uint8_t> subsetKeep=subsetMask;
    auto drawRange=[&](IMesh* mesh,unsigned first,unsigned count,std::span<const unsigned> ids,unsigned implicitFirst=0){
        if(lightMask.empty()&&subsetKeep.empty()&&cut.empty()){mesh->Draw(int(first),int(count));frameDrawCalls++;return;}
        MaskedRanges computed;MaskedRanges* cached=nullptr;
        if(maskEntry&&cut.empty()){auto key=std::make_tuple(ids.empty()?nullptr:ids.data(),implicitFirst,first,count,subsetKeep.empty()?TriangleSubset::All:draw.subset);auto it=maskEntry->ranges.find(key);if(it!=maskEntry->ranges.end())cached=&it->second;else{cached=&maskEntry->ranges.emplace(key,MaskedRanges{}).first->second;cached->dropped=~0u;}}
        auto& result=cached?*cached:computed;
        if(!cached||result.dropped==~0u)result.dropped=keptRanges(result.ranges,first,count,ids,implicitFirst,lightMask,subsetKeep,cut,material.first/3);
        if(maskEntry&&context->GetFlashlightMode())flashlightDuplicates+=result.dropped;
        if(!result.ranges.empty()){mesh->Draw(result.ranges.data(),int(result.ranges.size()));frameDrawCalls+=unsigned(result.ranges.size());}
    };
    unsigned end=material.first+material.count;
    // A layer beneath a hole lies a little further in along the cloth's own normals; the skin's takes its colour from one
    // small patch of the skin's texture.
    // The two looks of a layer lie at depths of their own. RTX Remix takes geometry whose positions it knows for unchanged and
    // keeps its texture coordinates: on a character that stands still the look it saw first would stay when the other is drawn.
    const float layerDepth=beneath?job.damage->inset*(skinned?1.f:1.08f):0.f;
    auto writeVertex=[&](CMeshBuilder& builder,unsigned index,const DrawVertex& v,bool onlyFixed=false){float offset=beneath?-layerDepth:edges?v.edge*material.edgeSize*.025f:layerSeparation;
        btVector3 way(v.nx,v.ny,v.nz);
        // At a crease all vertices of one place go one way, the mean of theirs, or the layer would open there.
        if(beneath&&job.damage->seams)if(const auto fellows=job.damage->seams->of(index);!fellows.empty()){btVector3 sum(0,0,0);for(auto i:fellows)if(i<snapshot->vertices.size()){const auto& f=snapshot->vertices[i];sum+=btVector3(f.nx,f.ny,f.nz);}if(sum.length2()>.09f)way=sum.normalized();}
        builder.Position3f(v.x+way.x()*offset,v.y+way.y()*offset,v.z+way.z()*offset);builder.Normal3f(v.nx,v.ny,v.nz);builder.Color4ub(255,255,255,255);if(skinned){const auto uv=job.skin->at(model.vertices[index].position);builder.TexCoord2f(0,uv[0],uv[1]);}else builder.TexCoord2f(0,v.u,v.v);
        if(!onlyFixed){
            if(builder.m_VertexSize_TexCoord[1])builder.TexCoord4f(1,v.extra0,v.extra1,v.edge,edges?1.f:0.f);
            if(builder.m_VertexSize_TangentS)builder.TangentS3f(v.tx,v.ty,v.tz);
            if(builder.m_VertexSize_TangentT){auto b=btVector3(v.nx,v.ny,v.nz).cross(btVector3(v.tx,v.ty,v.tz))*v.tw;builder.TangentT3f(b.x(),b.y(),b.z());}
            if(builder.m_VertexSize_UserData){float tangent[]={v.tx,v.ty,v.tz,v.tw};builder.UserData(tangent);}
        }
        builder.AdvanceVertex();};
    auto vertex=[&](CMeshBuilder& builder,unsigned index,bool onlyFixed=false){writeVertex(builder,index,snapshot->vertices[index],onlyFixed);};
    if (cutMesh && damagePass>0) {
        // Only the small, irregular rim uses a dynamic mesh. Its material,
        // alpha test, lighting, depth bias and first-person filters match
        // the part around it. No per-character texture or VMT is installed.
        auto visible=[&](unsigned t) {
            return (firstPerson.empty()||firstPerson[t]) && (subsetMask.empty()||subsetMask[t]) &&
                   (lightMask.empty()||lightMask[t]);
        };
        auto emit=[&](const auto& list,auto keep,auto write) {
            std::array<size_t,1024> batch;
            for (size_t i=0; i<list.size();) {
                unsigned count=0;
                for (;i<list.size() && count<batch.size();++i) if (keep(list[i])) batch[count++]=i;
                if (!count) continue;
                IMesh* stream=context->GetDynamicMesh(true,nullptr,nullptr,engineMaterial);
                if (!stream) throw std::runtime_error("No dynamic mesh for bullet holes");
                CMeshBuilder builder;
                builder.Begin(stream,MATERIAL_TRIANGLES,int(count*3),int(count*3));
                for (unsigned n=0;n<count;++n) write(builder,list[batch[n]]);
                for (unsigned n=0;n<count;++n) for (unsigned k=0;k<3;++k) {
                    builder.Index(int(n*3+(edges?2-k:k))); builder.AdvanceIndex();
                }
                uploadedBytes+=size_t(count)*3*(builder.m_VertexSize_Position+2);
                builder.End();
                stream->Draw();
                ++frameDrawCalls;
                if (beneath) ++damageLiningDraws;
                else { ++damageMeshDraws; damageMeshTriangles+=count; }
            }
        };
        float color[3];
        engineMaterial->GetColorModulation(color,color+1,color+2);
        auto shade=[&](float r,float g,float b){
            engineMaterial->ColorModulate(color[0]*r,color[1]*g,color[2]*b);
            context->Bind(engineMaterial); ++frameBinds;
        };
        if (beneath) {
            // The inset layer is occluded by the cut edge in path tracing.
            // Allow less direct light into this recess on Source.
            if (skinned) shade(.72f,.72f,.72f);
            else shade(.13f,.115f,.11f);
            const uint8_t kind=damagePass==2?damage::DrawState::Skinned:damage::DrawState::Darkened;
            emit(cutMesh->open,[&](unsigned t){
                return visible(t)&&(*damagedPart->beneath)[t-material.first/3]==kind;
            },[&](CMeshBuilder& builder,unsigned t){
                for (unsigned k=0;k<3;++k) vertex(builder,model.indices[3*t+k]);
            });
        } else {
            for (unsigned band=0;band<cutMesh->cloth.size();++band) {
                const auto& list=cutMesh->cloth[band];
                if (list.empty()) continue;
                if (band && !job.shadow && !edges) {
                    const float factor=std::sqrt(1.f-float(band)/7.f);
                    shade(factor,factor,factor);
                }
                emit(list,[&](const auto& f){return visible(f.id);},[&](CMeshBuilder& builder,const auto& f){
                    const unsigned* ids=model.indices.data()+f.id*3;
                    const auto& verts=snapshot->vertices;
                    for (auto w:f.corners)
                        writeVertex(builder,ids[0],damage::interpolate(verts[ids[0]],verts[ids[1]],verts[ids[2]],w));
                });
            }
        }
        return;
    }
    bool cpuRemainder=false;
    if(snapshot->gpu&&damagePass>=1)return;
    if(snapshot->gpu)try{
        auto geometryKey=std::make_pair(&model,job.renderView);auto gi=skinGeometry.find(geometryKey);
        if(gi!=skinGeometry.end()&&gi->second.model.expired()){skinGeometry.erase(gi);gi=skinGeometry.end();}
        if(gi==skinGeometry.end()){
            SkinGeometry built;built.model=job.model;built.plan=model.gpuSkin();std::span<const uint8_t> view=job.renderView?firstPerson:std::span<const uint8_t>{};
            built.topology=skinTopology(model,*built.plan,view);built.cpuParts.assign(model.materials.size(),0);
            for(size_t p=0;p<model.materials.size();p++){auto& m=model.materials[p];for(unsigned first=m.first;first<m.first+m.count;first+=3)if(built.plan->cpuTriangle[first/3]&&(view.empty()||view[first/3]))built.cpuParts[p]++;}
            gi=skinGeometry.emplace(geometryKey,std::move(built)).first;
        }
        const auto& geometry=gi->second;const auto& skinned=geometry.topology;
        // Rest data is shared with the publishing thread; uploads hold its lock.
        auto& rest=*job.rest;
        auto checkRest=[&]{if(rest.positions.size()!=model.vertices.size()*3||rest.changed.size()!=model.vertices.size())throw std::runtime_error("Hardware skinning rest data is missing");};
        // Rest vertex: morphed MMD position, rest normal and tangent, current UVs,
        // two stored weights (the third is 1-w0-w1) and three batch-local slots
        // (BoneMatrix stores them in the engine's byte order; see the includes).
        constexpr VertexFormat_t skinFormat=commonFormat|VERTEX_BONE_INDEX|VERTEX_BONEWEIGHT(2);
        auto skinVertex=[&](CMeshBuilder& builder,const SkinChunk& chunk,size_t k){
            unsigned i=chunk.vertices[k];const float* p=&rest.positions[size_t(i)*3];const auto& v=model.vertices[i];const auto& d=snapshot->vertices[i];
            builder.Position3f(p[0],p[1],p[2]);builder.BoneWeight(0,chunk.weights[k][0]);builder.BoneWeight(1,chunk.weights[k][1]);
            for(int s=0;s<3;s++)builder.BoneMatrix(s,chunk.slots[k][s]);builder.BoneMatrix(3,0);
            builder.Normal3f(v.normal.x(),v.normal.y(),v.normal.z());builder.Color4ub(255,255,255,255);builder.TexCoord2f(0,d.u,d.v);
            auto t=i<model.tangents.size()?model.tangents[i]:btVector3(1,0,0);float tangent[4]={t.x(),t.y(),t.z(),d.tw};builder.UserData(tangent);builder.AdvanceVertex();
        };
        auto& item=skinMeshes[{job.instance,job.renderView}];item.lastSequence=snapshot->sequence;
        auto& slot=item.slots[snapshot->restVersion%item.slots.size()];
        if(slot.meshes.empty()){
            Measure time{uploadMs};std::lock_guard restLock(rest.mutex);checkRest();
            try{for(const auto& chunk:skinned.chunks){
                auto mesh=context->CreateStaticMesh(skinFormat,"Model textures",nullptr);if(!mesh)throw std::runtime_error("Cannot allocate skinned vertex buffer");slot.meshes.push_back(mesh);
                CMeshBuilder builder;builder.Begin(mesh,MATERIAL_TRIANGLES,int(chunk.vertices.size()),int(chunk.indices.size()));
                if(builder.m_NumBoneWeights!=2||!builder.m_pBoneMatrixIndex)throw std::runtime_error("Source did not provide a skinned vertex layout");
                for(size_t k=0;k<chunk.vertices.size();k++)skinVertex(builder,chunk,k);
                for(auto index:chunk.indices){builder.Index(index);builder.AdvanceIndex();}
                size_t bytes=chunk.vertices.size()*builder.m_ActualVertexSize+chunk.indices.size()*2;slot.bytes+=bytes;uploadedBytes+=bytes;builder.End();
            }}catch(...){for(auto mesh:slot.meshes)context->DestroyStaticMesh(mesh);slot=SkinSlot{};throw;}
            slot.restVersion=snapshot->restVersion;skinBuilds++;
        }else if(slot.restVersion!=snapshot->restVersion){
            Measure time{uploadMs};std::lock_guard restLock(rest.mutex);checkRest();
            // Rewrite the 8192-vertex spans holding a vertex whose rest data changed
            // after this buffer was last written; a run of such spans is one lock.
            constexpr size_t spanSize=8192;struct Run {size_t chunk,first,end;};std::vector<Run> runs;
            for(size_t c=0;c<skinned.chunks.size();c++){const auto& chunk=skinned.chunks[c];bool open=false;
                for(size_t first=0;first<chunk.vertices.size();first+=spanSize){size_t end=std::min(chunk.vertices.size(),first+spanSize);bool dirty=false;
                    for(size_t k=first;k<end&&!dirty;k++)dirty=rest.changed[chunk.vertices[k]]>slot.restVersion;
                    if(dirty){if(open)runs.back().end=end;else{runs.push_back({c,first,end});open=true;}}else open=false;}}
            for(auto& run:runs){const auto& chunk=skinned.chunks[run.chunk];CMeshBuilder builder;
                builder.BeginModify(slot.meshes[run.chunk],int(run.first),int(run.end-run.first),0,0);
                for(size_t k=run.first;k<run.end;k++)skinVertex(builder,chunk,k);
                uploadedBytes+=size_t(builder.m_ActualVertexSize)*(run.end-run.first);builder.EndModify();}
            slot.restVersion=snapshot->restVersion;skinUpdates++;
        }
        {Measure time{drawMs};
            // Source copies the model matrix into bone slot 0 when it commits the
            // skinning constants, so slot 0 is also loaded as the model matrix.
            context->MatrixMode(MATERIAL_MODEL);context->SetNumBoneWeights(3);
            // Leave the engine unskinned with an identity model matrix even if a draw throws.
            struct Unskin{IMatRenderContext* context;~Unskin(){context->SetNumBoneWeights(0);context->MatrixMode(MATERIAL_MODEL);context->LoadIdentity();}} unskin{context};
            for(auto drawn:parts)for(const auto& batch:skinned.parts[drawn]){
                const float* first=&snapshot->palette[size_t(batch.bones[0])*12];VMatrix modelMatrix;
                for(int r=0;r<3;r++)for(int c=0;c<4;c++)modelMatrix[r][c]=first[r*4+c];modelMatrix[3][0]=modelMatrix[3][1]=modelMatrix[3][2]=0;modelMatrix[3][3]=1;
                context->LoadMatrix(modelMatrix);
                for(size_t s=0;s<batch.bones.size();s++)context->LoadBoneMatrix(int(s),*reinterpret_cast<const matrix3x4_t*>(&snapshot->palette[size_t(batch.bones[s])*12]));
                frameBoneLoads+=unsigned(batch.bones.size());frameSkinBatches++;
                drawRange(slot.meshes[batch.chunk],batch.first,batch.count,skinned.chunks[batch.chunk].triangles);
            }
        }
        skinDraws++;status="Native hardware-skinned static buffers";
        // The parts' CPU-skinned triangles (SDEF/QDEF, heavy fourth weights) follow on the shared CPU path.
        for(auto drawn:parts)cpuRemainder|=geometry.cpuParts[drawn]!=0;
        if(!cpuRemainder)return;
    }catch(const std::exception& error){
        // A failed hardware path (allocation, unexpected layout) returns the
        // instance to CPU skinning at its next draw (applyGpuFailures) instead of
        // failing every frame; this draw skips the part.
        std::lock_guard lock(asyncMutex);if(gpuFailures.size()<256)gpuFailures.emplace_back(job.instance,std::string("hardware path failed: ")+error.what());return;
    }
    // RTX Remix: a part a UV morph moves draws index lists of this instance's cut
    // (prepareDraw), rebuilt when it changes, so every chunk stays one draw call
    // (splitting the shared lists into index ranges made hundreds of Ruan Mei's
    // stockings). Frozen instances draw such a part through the live buffers.
    const RemixCutout* dynamicCut=remixFixedFunction&&draw.cutout&&job.remixCut&&parts.size()==1&&model.materials[part].dynamicCutout&&job.remixCut->keep.size()*3==model.indices.size()?job.remixCut.get():nullptr;
    if(job.frozen&&!job.renderView&&!dynamicCut&&damagePass<0){for(auto frozenPart:parts){auto& frozenMaterial=snapshot->materials[frozenPart];unsigned frozenEnd=frozenMaterial.first+frozenMaterial.count;
        auto format=engineMaterial->GetVertexFormat()&~VERTEX_FORMAT_COMPRESSED;
        auto key=std::make_tuple(snapshot.get(),frozenPart|(layerSeparation>0?0x20000000u:0u),edges,format);auto it=cache.find(key);
        // Snapshot buffers are reused for later poses: the address alone does not identify the geometry.
        if(it!=cache.end()&&(it->second.snapshot.expired()||it->second.geometry!=snapshot->geometry)){for(auto mesh:it->second.meshes)context->DestroyStaticMesh(mesh);cache.erase(it);it=cache.end();}
        if(it==cache.end()){
            CachedMesh item;item.snapshot=snapshot;item.geometry=snapshot->geometry;
            try{for(unsigned first=frozenMaterial.first;first<frozenEnd;first+=54000){
                unsigned count=std::min(54000u,frozenEnd-first);
                auto chunk=topologyScratch.build(model,first,count,edges,false,[](unsigned){return true;});
                const auto& vertices=chunk.vertices;const auto& indices=chunk.indices;
                auto format=engineMaterial->GetVertexFormat()&~VERTEX_FORMAT_COMPRESSED;
                auto mesh=context->CreateStaticMesh(format,"Model textures",engineMaterial);if(!mesh)throw std::runtime_error("Cannot allocate frozen character model mesh");item.meshes.push_back(mesh);
                CMeshBuilder builder;builder.Begin(mesh,MATERIAL_TRIANGLES,int(vertices.size()),int(indices.size()));for(auto index:vertices)vertex(builder,index);for(auto index:indices){builder.Index(index);builder.AdvanceIndex();}builder.End();
                item.bytes+=vertices.size()*64+indices.size()*2;
            }}catch(...){for(auto mesh:item.meshes)context->DestroyStaticMesh(mesh);throw;}
            it=cache.emplace(key,std::move(item)).first;cacheBuilds++;
        }
        {Measure time{drawMs};for(size_t i=0;i<it->second.meshes.size();i++)drawRange(it->second.meshes[i],0,
            std::min(54000u,frozenMaterial.count-unsigned(i)*54000),{},frozenMaterial.first/3+unsigned(i)*18000);}cacheDraws++;}status="Native cached indexed mesh (frozen)";return;
    }
    auto requestedFormat=engineMaterial->GetVertexFormat()&~VERTEX_FORMAT_COMPRESSED;
    // Render-only layer positions are material-specific, even when two parts
    // share PMX vertex indices. Keep their upload buffers separate in Remix.
    bool batched=!remixFixedFunction&&job.sourceRig&&nativeVertexCache&&!edges&&(requestedFormat|commonFormat)==commonFormat;
    // Unbatched topologies are per part; draw them one at a time.
    if(!batched&&parts.size()>1){for(auto single:parts){unsigned one[]={single};executeItem(job,draw,one);}return;}
    unsigned cachePart=batched?std::numeric_limits<unsigned>::max():part;
    if(layerSeparation>0)cachePart|=0x20000000u;
    // Under hardware skinning this path draws only the CPU-skinned triangles.
    if(cpuRemainder)cachePart&=~0x10000000u;
    if(job.renderView)cachePart^=0x40000000u;
    // Remix: the triangles the alpha test removes entirely stay out of the index lists.
    const bool cutout=draw.cutout&&!batched&&model.cutoutTriangles.size()*3==model.indices.size();
    if(cutout)cachePart^=0x08000000u;
    const auto& keep=dynamicCut?dynamicCut->keep:model.cutoutTriangles;
    // Soft alpha: per-part index lists hold only the triangles this draw covers.
    const bool subsetFilter=!batched&&!subsetMask.empty();
    if(subsetFilter){cachePart^=draw.subset==TriangleSubset::Soft?0x04000000u:0x02000000u;subsetKeep={};}
    // Bullet damage: a damaged part's two passes have index lists of their own, per instance and revision.
    const std::vector<uint8_t>* damagedTriangles=damagePass<0?nullptr:beneath?damagedPart->beneath.get():damagedPart->triangles.get();
    const uint8_t damageWanted=damagePass==2?damage::DrawState::Skinned:damagePass==3?damage::DrawState::Darkened:uint8_t(damagePass==1);
    const uint64_t damageRevision=damagePass>=0?damagedPart->revision:0;
    // Buffers of their own for each, and for a layer in skin and in the dark: their texture coordinates differ, and those of a
    // character that stands still are not written again when the player chooses the other, or when the skin is found (nor read
    // again by RTX Remix: layerDepth).
    if(damagePass>=0){constexpr unsigned Passes[]={0x01000000u,0x01800000u,0x00800000u,0x00c00000u,0x00400000u};cachePart|=Passes[skinned?4:damagePass];}
    auto topologyKey=std::make_tuple(&model,cachePart,dynamicCut||damagePass>=0?job.instance:0);auto ti=topology.find(topologyKey);
    if(ti!=topology.end()&&(ti->second.model.expired()||ti->second.cut!=(dynamicCut?dynamicCut->revision:0)||ti->second.damage!=damageRevision)){topology.erase(ti);ti=topology.end();}
    if(ti==topology.end()){
        Topology item;item.model=job.model;if(dynamicCut){item.cut=dynamicCut->revision;item.cutOwner=job.remixCut;remixCutBuilds++;}
        if(damagePass>=0){item.damage=damageRevision;item.damageOwner=damagedPart->triangles;}
        std::vector<uint8_t> remainder;
        if(cpuRemainder){remainder=model.gpuSkin()->cpuTriangle;if(job.renderView&&!firstPerson.empty())for(size_t t=0;t<remainder.size();t++)remainder[t]&=firstPerson[t];}
        if(batched)static_cast<BatchedTopology&>(item)=batchTopology(model,cpuRemainder?std::span<const uint8_t>(remainder):job.renderView?firstPerson:std::span<const uint8_t>{});
        else for(unsigned first=material.first;first<end;first+=18000){
            auto chunk=topologyScratch.build(model,first,std::min(18000u,end-first),false,!remixFixedFunction,[&](unsigned triangle){
                if(job.renderView&&!firstPerson.empty()&&!firstPerson[triangle])return false;
                if(cutout&&!keep[triangle])return false;
                if(subsetFilter&&!subsetMask[triangle])return false;
                if(!damagedTriangles)return true;
                const size_t local=triangle-material.first/3;
                return local<damagedTriangles->size()&&(*damagedTriangles)[local]==damageWanted;
            });
            if(!chunk.indices.empty())item.chunks.push_back(std::move(chunk));
        }
        // Bones influencing each 8192-vertex span of a chunk, for partial uploads.
        for(auto& chunk:item.chunks){std::vector<std::vector<unsigned>> spans;
            for(size_t begin=0;begin<chunk.vertices.size();begin+=8192){
                const auto ids=std::span<const unsigned>(chunk.vertices).subspan(begin,std::min<size_t>(8192,chunk.vertices.size()-begin));
                spans.push_back(topologyScratch.spanBones(model,ids));
            }
            item.spanBones.push_back(std::move(spans));}
        ti=topology.emplace(topologyKey,std::move(item)).first;
    }
    // A damage pass with no triangles (none damaged yet, or all of them) draws nothing, and sets no mask.
    if(damagePass>=0&&ti->second.chunks.empty())return;
    if(damagePass==0)damageIntactDraws++;else if(damagePass==1)damageMaskedDraws++;else if(beneath)damageLiningDraws++;
    // The mask of this pass: the hole's, or the one that darkens the cloth drawn as its own inside.
    const uint64_t passMask=damagePass==1?damagedPart->mask:beneath&&!skinned?job.damage->dark:0;
    if(job.sourceRig&&nativeVertexCache){
        const auto declared=engineMaterial->GetVertexFormat();auto requested=declared&~VERTEX_FORMAT_COMPRESSED;
        // Shaders with a COMPRESSED_VERTS combo declare VERTEX_FORMAT_COMPRESSED (as
        // StudioRender requires); one that reads normals or tangents without it keeps
        // its whole instance on the uncompressed layout, so no model uploads both.
        static std::unordered_set<uint64_t> uncompressedInstances;
        if(!remixFixedFunction&&!(declared&VERTEX_FORMAT_COMPRESSED)&&((declared&(VERTEX_NORMAL|VERTEX_TANGENT_S|VERTEX_TANGENT_T))||UserDataSize(declared)>0))uncompressedInstances.insert(job.instance);
        // A material describes the attributes it consumes, not a separate copy
        // of the geometry. Share the common Source vertex layout across color,
        // flashlight, depth and projected-shadow shaders. Unusual user shaders
        // still get their own complete layout; no shader attributes are removed.
        VertexFormat_t format=requested|VERTEX_POSITION|VERTEX_NORMAL|VERTEX_COLOR|VERTEX_FORMAT_VERTEX_SHADER;
        format=(format&~USER_DATA_SIZE_MASK)|VERTEX_USERDATA_SIZE(std::max(4,UserDataSize(requested)));
        format=(format&~VERTEX_TEXCOORD_MASK(0))|VERTEX_TEXCOORD_SIZE(0,std::max(2,TexCoordSize(0,requested)));
        // Remix draws these parts independently. Its fixed-function material has
        // no tangent input, so the common layout's extra 28 bytes are never read.
        // Leave every other declaration and the displaced layers on their own paths.
        if(remixFixedFunction&&compactVertices&&declared==fixedFormat&&!edges&&!beneath&&layerSeparation==0)
            format=fixedFormat|VERTEX_FORMAT_USE_EXACT_FORMAT;
        // Materials sharing these buffers decode normals through the mesh-selected
        // COMPRESSED_VERTS combo; depth and shadow shaders read positions only.
        // The small CPU remainder of a hardware-skinned model is filled on the
        // render thread, where packing normals costs more than the bytes it saves.
        if(compactVertices&&compactFailure.empty()&&batched&&layerSeparation==0&&!edges&&format==commonFormat&&!cpuRemainder&&!uncompressedInstances.contains(job.instance))format|=VERTEX_FORMAT_COMPRESSED;
        observedFormats.try_emplace(declared,format);
        // The layout check runs on the render thread once per lock; filling only writes memory.
        auto describe=[&](CMeshBuilder& builder){
            const auto& d=static_cast<const VertexDesc_t&>(builder);
            const int stride=d.m_ActualVertexSize;
            const int normal=vertexFieldOffset(d.m_pPosition,d.m_pNormal,stride,d.m_VertexSize_Normal,
                                               (format&VERTEX_FORMAT_COMPRESSED)?4:12);
            const int color=vertexFieldOffset(d.m_pPosition,d.m_pColor,stride,d.m_VertexSize_Color,4);
            const int uv=vertexFieldOffset(d.m_pPosition,d.m_pTexCoord[0],stride,d.m_VertexSize_TexCoord[0],4*TexCoordSize(0,format));
            const int user=d.m_VertexSize_UserData?vertexFieldOffset(d.m_pPosition,d.m_pUserData,stride,d.m_VertexSize_UserData,4*UserDataSize(format)):0;
            static std::unordered_set<VertexFormat_t> described;
            if(described.insert(format).second&&!observedLayouts.contains(std::to_string(format)))observedLayouts[std::to_string(format)]={{"stride",stride},{"normal",normal},{"color",color},{"uv",uv},{"user",user}};
            bool aligned=reinterpret_cast<uintptr_t>(d.m_pPosition)%16==0;
            if(beneath)return 0;   // moved in, with texture coordinates of its own: written by the builder
            if(layerSeparation==0&&format==commonFormat&&!edges&&d.m_ActualVertexSize==64&&d.m_VertexSize_Position==64&&aligned
                &&normal==12&&color==24&&uv==28&&user==36)return 1;
            if(format==(fixedFormat|VERTEX_FORMAT_USE_EXACT_FORMAT)&&aligned&&d.m_ActualVertexSize==d.m_VertexSize_Position
                &&normal==12&&color==24&&uv==28&&!d.m_VertexSize_UserData&&!d.m_VertexSize_TangentS&&!d.m_VertexSize_TangentT)
                return d.m_ActualVertexSize==36?3:d.m_ActualVertexSize==48?4:0;
            if(format==(commonFormat|VERTEX_FORMAT_COMPRESSED)){
                // The UBYTE4 normal carries the tangent; the userdata element is
                // zero bytes wide (its pointer sits after the UV) and 28 pads to 32.
                if(layerSeparation==0&&!edges&&d.m_ActualVertexSize==32&&d.m_VertexSize_Position==32&&aligned
                   &&normal==12&&color==16&&uv==20)return 2;
                compactFailure="unexpected compressed layout: stride "+std::to_string(d.m_ActualVertexSize)+", position size "+std::to_string(d.m_VertexSize_Position)+", aligned "+std::to_string(aligned)
                    +", normal "+std::to_string(normal)+", colour "+std::to_string(color)+", uv "+std::to_string(uv)
                    +", user "+std::to_string(user)+"/"+std::to_string(d.m_VertexSize_UserData);
            }
            return 0;
        };
        // Builder writes for layouts we do not stream; a compressed buffer needs the packed normal/tangent.
        const bool compressed=(format&VERTEX_FORMAT_COMPRESSED)!=0;
        auto write=[&](CMeshBuilder& builder,unsigned index){
            if(!compressed){vertex(builder,index,format==(fixedFormat|VERTEX_FORMAT_USE_EXACT_FORMAT));return;}
            const auto& v=snapshot->vertices[index];float tangent[4]={v.tx,v.ty,v.tz,v.tw<0?-1.f:1.f};
            builder.Position3f(v.x,v.y,v.z);builder.CompressedNormal3f<VERTEX_COMPRESSION_ON>(v.nx,v.ny,v.nz);builder.Color4ub(255,255,255,255);builder.TexCoord2f(0,v.u,v.v);
            builder.CompressedUserData<VERTEX_COMPRESSION_ON>(tangent);builder.AdvanceVertex();
        };
        auto stream=[&](float* dst,std::span<const unsigned> ids,int layout){
            const auto& verts=snapshot->vertices;
            if(layout==3)streamFixedVertices(dst,ids,verts);
            else if(layout==4)for(size_t i=0;i<ids.size();i++)streamPaddedFixedVertex(dst+i*12,verts[ids[i]]);
            else if(layout==2)for(size_t i=0;i<ids.size();i++)streamCompactVertex(dst+i*8,verts[ids[i]]);
            else for(size_t i=0;i<ids.size();i++)streamSourceVertex(dst+i*16,verts[ids[i]]);
            _mm_sfence();
        };
        auto fillChunk=[&](CMeshBuilder& builder,const DrawChunk& chunk,int layout){
            if(layout){
                stream(builder.m_pPosition,chunk.vertices,layout);
                builder.AdvanceVertices(int(chunk.vertices.size()));
            }else for(auto index:chunk.vertices)write(builder,index);
        };
        auto& item=liveMeshes[{job.instance,cachePart,edges,format}];item.lastSequence=snapshot->sequence;
        // A new UV cut has new index lists: the buffers built from the old ones go.
        if(item.cut!=ti->second.cut||item.damage!=ti->second.damage){for(auto& old:item.slots){for(auto mesh:old.meshes)context->DestroyStaticMesh(mesh);old=VertexSlot{};}item.cut=ti->second.cut;item.damage=ti->second.damage;}
        auto& slot=item.slots[snapshot->sequence%item.slots.size()];
        if(slot.meshes.empty()){
            Measure time{uploadMs};
            try{for(const auto& chunk:ti->second.chunks){
                auto mesh=context->CreateStaticMesh(format,"Model textures",nullptr);if(!mesh)throw std::runtime_error("Cannot allocate native vertex buffer");slot.meshes.push_back(mesh);
                CMeshBuilder builder;if(compressed)builder.SetCompressionType(VERTEX_COMPRESSION_ON);{Measure time{lockMs};builder.Begin(mesh,MATERIAL_TRIANGLES,int(chunk.vertices.size()),int(chunk.indices.size()));}
                {Measure time{fillMs};int layout=describe(builder);item.layout=layout;fillChunk(builder,chunk,layout);}
                for(size_t k=0;k<chunk.indices.size();k++){builder.Index(chunk.indices[k/3*3+(edges?2-k%3:k%3)]);builder.AdvanceIndex();}
                size_t bytes=chunk.vertices.size()*builder.m_VertexSize_Position+chunk.indices.size()*2;slot.bytes+=bytes;uploadedBytes+=bytes;{Measure time{unlockMs};builder.End();}
            }}catch(...){for(auto mesh:slot.meshes)context->DestroyStaticMesh(mesh);slot=VertexSlot{};throw;}
            slot.spanUploaded.clear();for(auto& chunk:ti->second.chunks)slot.spanUploaded.push_back(std::vector<uint64_t>((chunk.vertices.size()+8191)/8192,snapshot->sequence));
            slot.sequence=snapshot->sequence;liveUpdates++;
        }else if(slot.sequence!=snapshot->sequence&&slot.meshes.size()==1&&slot.spanUploaded.size()==1&&
                 slot.spanUploaded.front().size()==1&&ti->second.spanBones.size()==1&&ti->second.spanBones.front().size()==1){
            // A typical Remix material is a single span of one chunk. Nothing
            // can run in parallel here. Keep its builder on the stack and skip
            // the run, builder and worker-span vectors on the render thread.
            auto& uploaded=slot.spanUploaded.front().front();
            frameSpans++;
            if(!item.layout||spanNeedsUpload(uploaded,*snapshot,ti->second.spanBones.front().front())){
                frameDirtySpans++;
                Measure total{uploadMs};
                const auto& chunk=ti->second.chunks.front();
                CMeshBuilder builder;
                if(compressed)builder.SetCompressionType(VERTEX_COMPRESSION_ON);
                {Measure measure{lockMs};builder.BeginModify(slot.meshes.front(),0,int(chunk.vertices.size()),0,0);}
                {Measure measure{fillMs};fillChunk(builder,chunk,describe(builder));}
                uploadedBytes+=size_t(builder.m_VertexSize_Position)*chunk.vertices.size();
                {Measure measure{unlockMs};builder.EndModify();}
                uploaded=snapshot->sequence;
            }
            slot.sequence=snapshot->sequence;liveUpdates++;
        }else if(slot.sequence!=snapshot->sequence){
            Measure time{uploadMs};
            // Only spans whose bones moved since this slot's last upload are
            // locked and streamed; a run of dirty spans is one lock. Layouts
            // other than the common one fall back to whole-chunk builder fills.
            constexpr size_t spanSize=8192;size_t chunkCount=slot.meshes.size();
            struct Run {size_t chunk,firstSpan,endSpan;};std::vector<Run> runs;
            if(slot.spanUploaded.size()!=chunkCount)slot.spanUploaded.assign(chunkCount,{});
            for(size_t i=0;i<chunkCount;i++){auto& chunk=ti->second.chunks[i];size_t spans=(chunk.vertices.size()+spanSize-1)/spanSize;auto& uploaded=slot.spanUploaded[i];if(uploaded.size()!=spans)uploaded.assign(spans,0);
                const std::vector<std::vector<unsigned>>* bones=i<ti->second.spanBones.size()?&ti->second.spanBones[i]:nullptr;bool open=false;
                for(size_t s=0;s<spans;s++){bool dirty=item.layout==0||!bones||s>=bones->size()||spanNeedsUpload(uploaded[s],*snapshot,(*bones)[s]);
                    frameSpans++;if(dirty){frameDirtySpans++;if(open)runs.back().endSpan=s+1;else{runs.push_back({i,s,s+1});open=true;}uploaded[s]=snapshot->sequence;}else open=false;}
            }
            auto runFirst=[&](const Run& run){return run.firstSpan*spanSize;};
            auto runCount=[&](const Run& run){return std::min(ti->second.chunks[run.chunk].vertices.size(),run.endSpan*spanSize)-run.firstSpan*spanSize;};
            std::vector<CMeshBuilder> builders(runs.size());
            {Measure time{lockMs};for(size_t r=0;r<runs.size();r++){
                if(compressed)builders[r].SetCompressionType(VERTEX_COMPRESSION_ON);
                builders[r].BeginModify(slot.meshes[runs[r].chunk],int(runFirst(runs[r])),int(runCount(runs[r])),0,0);
                // A modified lock must still match the layout observed at creation.
                // An unusual lock falls back to the engine's own builder.
                if(item.layout>=3&&describe(builders[r])!=item.layout)item.layout=0;
            }}
            {Measure time{fillMs};
                if(item.layout!=0){
                    struct Span {size_t run,begin,end;};std::vector<Span> spans;
                    for(size_t r=0;r<runs.size();r++){auto& run=runs[r];size_t limit=ti->second.chunks[run.chunk].vertices.size();for(size_t s=run.firstSpan;s<run.endSpan;s++)spans.push_back({r,s*spanSize,std::min(limit,(s+1)*spanSize)});}
                    parallelFor(spans.size(),1,[&](size_t a,size_t b){for(size_t s=a;s<b;s++){auto span=spans[s];auto& run=runs[span.run];auto& chunk=ti->second.chunks[run.chunk];const auto d=static_cast<const VertexDesc_t&>(builders[span.run]);size_t base=runFirst(run);
                        const size_t stride=d.m_VertexSize_Position/sizeof(float);
                        stream(d.m_pPosition+(span.begin-base)*stride,std::span<const unsigned>(chunk.vertices).subspan(span.begin,span.end-span.begin),item.layout);
                    }});
                    for(size_t r=0;r<runs.size();r++)builders[r].AdvanceVertices(int(runCount(runs[r])));
                }else for(size_t r=0;r<runs.size();r++){auto& run=runs[r];auto& chunk=ti->second.chunks[run.chunk];size_t first=runFirst(run),end=first+runCount(run);for(size_t k=first;k<end;k++)write(builders[r],chunk.vertices[k]);}
            }
            {Measure time{unlockMs};for(size_t r=0;r<runs.size();r++){uploadedBytes+=size_t(builders[r].m_VertexSize_Position)*runCount(runs[r]);builders[r].EndModify();}}
            slot.sequence=snapshot->sequence;liveUpdates++;
        }
        {Measure time{drawMs};DamageMaskScope mask(passMask);
            if(batched){
                // Adjacent index ranges of the listed parts merge into one draw.
                DrawRange pending{0,0,0};bool have=false;
                for(auto drawn:parts)for(auto& range:ti->second.parts[drawn]){
                    if(have&&range.chunk==pending.chunk&&range.first==pending.first+pending.count)pending.count+=range.count;
                    else{if(have)drawRange(slot.meshes[pending.chunk],pending.first,pending.count,ti->second.chunks[pending.chunk].triangles);pending=range;have=true;}
                }
                if(have)drawRange(slot.meshes[pending.chunk],pending.first,pending.count,ti->second.chunks[pending.chunk].triangles);
            }else for(size_t i=0;i<slot.meshes.size();i++)drawRange(slot.meshes[i],0,unsigned(ti->second.chunks[i].indices.size()),ti->second.chunks[i].triangles);
            // Every masked draw reaches the device before the mask is cleared.
            if(mask.set)context->Flush();
        }liveDraws++;status="Native shared triple-buffered vertex cache";return;
    }
    DamageMaskScope mask(passMask);
    for(const auto& chunk:ti->second.chunks){
        std::vector<unsigned short> filtered;
        std::span<const unsigned short> indices=chunk.indices;
        if(!lightMask.empty()||!cut.empty()){
            for(size_t k=0;k<chunk.indices.size();k+=3){
                const unsigned t=chunk.triangles[k/3];
                if (!cut.empty() && cut[t-material.first/3]) continue;
                if(!lightMask.empty()&&!lightMask[t]){if(maskEntry&&context->GetFlashlightMode())flashlightDuplicates++;continue;}
                filtered.insert(filtered.end(),chunk.indices.begin()+k,chunk.indices.begin()+k+3);
            }
            indices=filtered;
        }
        if(indices.empty())continue;
        auto mesh=context->GetDynamicMesh(true,nullptr,nullptr,engineMaterial);if(!mesh)throw std::runtime_error("Dynamic mesh unavailable");
        CMeshBuilder builder;builder.Begin(mesh,MATERIAL_TRIANGLES,int(chunk.vertices.size()),int(indices.size()));
        status="Native indexed stream; stride="+std::to_string(builder.m_VertexSize_Position)+" vertices="+std::to_string(chunk.vertices.size());
        for(auto index:chunk.vertices)vertex(builder,index);
        for(size_t k=0;k<indices.size();k++){builder.Index(indices[k/3*3+(edges?2-k%3:k%3)]);builder.AdvanceIndex();}
        uploadedBytes+=chunk.vertices.size()*builder.m_VertexSize_Position+chunk.indices.size()*2;streamDraws++;
        builder.End();mesh->Draw();context->Flush();
    }
}
// ---- RTX Remix: streamed draws ----
namespace {
// What a draw needs to know of one job item to tell whether it may join another: compared bit for bit with the last frame's.
struct StreamKey {
    IMaterial* material=nullptr;ITexture* texture=nullptr;
    float diffuse[3]{},alpha=0,own[4]{};    // the part's colour and opacity, and those the material has itself
    int flags=0,flags2=0;
    unsigned part=0;float offset=0;uint64_t cut=0,damage=0;   // the revision of the part's holes (0: none)
    uint8_t subset=0,cutout=0,alone=0,split=0;
    unsigned look=0;    // 0 as long as nothing has changed the part, then its number in Model::looks and one (Instance::apart)
    unsigned lining=0;  // what is drawn beneath those holes (damage::Lining, and 4 once its skin is there), one more than it (0: nothing)
    unsigned wet=0;     // the renderer's number for how wet it is (0: dry): of a shared draw's parts one is bound, and all have its number
    bool operator==(const StreamKey& o)const{return std::memcmp(this,&o,sizeof o)==0;}
    // Whether two items differ in nothing a draw's state holds, as far as this shows it (sameState has the rest).
    bool looksLike(const StreamKey& o)const{
        return !alone&&!o.alone&&look==o.look&&wet==o.wet&&texture==o.texture&&flags==o.flags&&flags2==o.flags2&&!std::memcmp(diffuse,o.diffuse,sizeof diffuse)&&alpha==o.alpha&&!std::memcmp(own,o.own,sizeof own);
    }
};
static_assert(sizeof(StreamKey)==96);
struct StreamTopology {std::weak_ptr<Model> model;std::vector<StreamChunk> chunks;};
// The vertex buffers of one frame in three, as VertexSlot: the renderer reads the buffers of the frames before.
struct StreamSlot {std::vector<IMesh*> meshes;std::vector<uint64_t> uploaded;size_t bytes=0;};
struct StreamUnit {std::shared_ptr<const StreamTopology> topology;std::array<StreamSlot,3> slots;};
using StreamSignature=std::vector<uint64_t>;
struct StreamGroup {
    std::vector<unsigned> items;StreamUnit* unit=nullptr;StreamSegment::Holes holes=StreamSegment::Any;
    // Of a part with holes: 0 its other triangles, 1 the torn ones, drawn with the mask, 2 and 3 what lies beneath these (executeItem).
    uint8_t pass=0;
    // The merged parts' materials take turns: they differ in their names alone, and what follows a character's materials by
    // name (its PBR, its texture categories) sees each of them drawn.
    unsigned bound(uint64_t frame)const{return items[frame%items.size()];}
};
// The draws made of one list of items (a pass of a character), while the list stays the same.
struct StreamPlan {std::vector<StreamKey> keys;std::vector<StreamGroup> groups;uint64_t frame=0;bool merged=false;unsigned triangles=0,view=0;size_t group=0,member=1;};
struct StreamInstance {std::map<StreamSignature,std::unique_ptr<StreamUnit>> units;std::vector<std::unique_ptr<StreamPlan>> plans;bool unplanned=false;};
std::unordered_map<uint64_t,StreamInstance> streamInstances;
std::map<StreamSignature,std::weak_ptr<const StreamTopology>> streamTopologies;
StreamScratch streamScratch;
std::atomic<uint64_t> streamPlansMade{0},streamMeshesMade{0},streamStateSplits{0};
void destroySlot(IMatRenderContext* context,StreamSlot& slot){for(auto mesh:slot.meshes)context->DestroyStaticMesh(mesh);slot=StreamSlot{};}
// Frees the buffers of the draws that are in no plan any more, after a plan went (unplanned).
void dropUnplanned(IMatRenderContext* context,StreamInstance& owner){
    owner.unplanned=false;
    std::unordered_set<const StreamUnit*> planned;for(const auto& plan:owner.plans)for(const auto& group:plan->groups)planned.insert(group.unit);
    for(auto unit=owner.units.begin();unit!=owner.units.end();){
        if(planned.contains(unit->second.get())){++unit;continue;}
        for(auto& slot:unit->second->slots)destroySlot(context,slot);unit=owner.units.erase(unit);
    }
}
// Every Source shader's variables begin with $flags, $flags_defined, $flags2, $flags_defined2, $color, $alpha, $basetexture.
// Looking them up by name for each part and frame would cost more than the draws they save. A place that held something else
// would only make two materials look different, or leave the difference to sameState.
struct SharedVariables {int flags=0,flags2=0;ITexture* texture=nullptr;};
SharedVariables sharedVariables(IMaterial* material){
    SharedVariables out;const int count=material->ShaderParamCount();auto all=material->GetShaderParams();if(!all||count<7)return out;
    if(all[0])out.flags=all[0]->GetIntValueFast();if(all[2])out.flags2=all[2]->GetIntValueFast();
    if(all[6]&&all[6]->GetType()==MATERIAL_VAR_TYPE_TEXTURE)out.texture=all[6]->GetTextureValue();
    return out;
}
// Whether two variables of one name have one value.
bool sameValue(IMaterialVar* p,IMaterialVar* q){
    const auto type=p->GetType();if(type!=q->GetType())return false;
    switch(type){
    case MATERIAL_VAR_TYPE_UNDEFINED:return true;
    case MATERIAL_VAR_TYPE_FLOAT:case MATERIAL_VAR_TYPE_INT:case MATERIAL_VAR_TYPE_VECTOR:
        return p->GetIntValueFast()==q->GetIntValueFast()&&p->VectorSizeFast()==q->VectorSizeFast()&&!std::memcmp(p->GetVecValueFast(),q->GetVecValueFast(),4*sizeof(float));
    case MATERIAL_VAR_TYPE_TEXTURE:return p->GetTextureValue()==q->GetTextureValue();
    case MATERIAL_VAR_TYPE_STRING:{auto s=p->GetStringValue(),t=q->GetStringValue();return s&&t&&!std::strcmp(s,t);}
    case MATERIAL_VAR_TYPE_MATRIX:return !std::memcmp(p->GetMatrixValue().Base(),q->GetMatrixValue().Base(),16*sizeof(float));
    case MATERIAL_VAR_TYPE_MATERIAL:return p->GetMaterialValue()==q->GetMaterialValue();
    default:return false;}
}
// Whether two materials give a draw the same state: one shader, and every variable it can read the same but the colour and
// the opacity, which a draw sets itself (StreamKey). On the thread that draws, where they have the values it will use.
bool sameState(IMaterial* a,IMaterial* b){
    if(a==b)return true;
    if(a->HasProxy()||b->HasProxy()||std::strcmp(a->GetShaderName(),b->GetShaderName())||a->GetVertexFormat()!=b->GetVertexFormat())return false;
    const int count=a->ShaderParamCount();auto x=a->GetShaderParams(),y=b->GetShaderParams();
    if(count!=b->ShaderParamCount()||!x||!y)return false;
    for(int i=0;i<count;i++){
        auto p=x[i],q=y[i];if(p==q)continue;if(!p||!q||p->GetNameAsSymbol()!=q->GetNameAsSymbol())return false;
        // Nearly all of some 200 variables are the same, so their names are asked only where one is not.
        if(sameValue(p,q))continue;
        if(const char* name=p->GetName();!name||(std::strcmp(name,"$color")&&std::strcmp(name,"$alpha")))return false;
    }
    return true;
}
StreamKey streamKey(const DrawJob& job,const DrawItem& item,unsigned part,unsigned layers){
    StreamKey key;const auto& model=*job.model;const auto& material=job.snapshot->materials[part];
    const auto shared=sharedVariables(item.material);key.material=item.material;key.texture=shared.texture;key.flags=shared.flags;key.flags2=shared.flags2;
    item.material->GetColorModulation(key.own,key.own+1,key.own+2);key.own[3]=item.material->GetAlphaModulation();
    if(item.perPartColor){key.diffuse[0]=material.diffuse.x();key.diffuse[1]=material.diffuse.y();key.diffuse[2]=material.diffuse.z();}else key.diffuse[0]=key.diffuse[1]=key.diffuse[2]=1;
    key.alpha=std::clamp(material.alpha,0.f,1.f);
    key.wet=job.wet.slot(part);key.part=part;key.look=job.snapshot->apart&&(*job.snapshot->apart)[part]?model.looks[part]+1:0;key.subset=uint8_t(item.subset);key.cutout=item.cutout&&model.cutoutTriangles.size()*3==model.indices.size();
    const bool blended=item.material->GetMaterialVarFlag(MATERIAL_VAR_TRANSLUCENT),added=item.material->GetMaterialVarFlag(MATERIAL_VAR_ADDITIVE),ahead=item.material->GetMaterialVarFlag(MATERIAL_VAR_IGNOREZ);
    // Coplanar layers lie a fraction of a unit apart, as executeItem has them.
    if(lightOverlapGuard&&item.perPartColor&&part<model.tracedLayerRanks.size()&&model.tracedLayerRanks[part]&&(item.subset==TriangleSubset::Soft||!blended)&&!added&&!ahead)
        key.offset=remixLayerSeparation(model.tracedLayerRanks[part],layers);
    if(key.cutout&&job.remixCut&&model.materials[part].dynamicCutout&&job.remixCut->keep.size()*3==model.indices.size())key.cut=job.remixCut->revision;
    // A part with holes: draws of its own, again when it is hit again. The other parts keep theirs.
    if(const auto* torn=job.damage&&item.count==1?job.damage->find(part):nullptr){
        key.damage=torn->revision;
        // Not beneath a part one sees through as it is: what lies beneath would show through the cloth beside the hole.
        if(torn->beneath&&job.lining!=damage::Lining::None&&item.subset!=TriangleSubset::Soft&&!blended)key.lining=1+unsigned(job.lining)+(job.skinMaterial?4u:0u);
    }
    // The order of what is blended, and a part whose list a UV morph changes, stay as they are.
    key.alone=blended||added||ahead||key.cut||key.damage||item.count!=1;
    // Both draws keep the alpha test, so an expression that moves the texture can make no wrong picture here: at worst a hole
    // turns up in the draw that had none, and the renderer's rays test that draw while it lasts.
    key.split=!(blended||added||ahead)&&item.count==1&&key.cutout&&(key.flags&MATERIAL_VAR_ALPHATEST)&&model.solidTriangles.size()*3==model.indices.size();
    return key;
}
StreamSignature signatureOf(const DrawJob& job,const StreamPlan& plan,const StreamGroup& group){
    StreamSignature out;out.reserve(4+group.items.size());
    out.push_back(reinterpret_cast<uintptr_t>(job.model.get()));out.push_back(uint64_t(plan.view)<<32|plan.triangles);
    // An instance's own UV cut and holes, and its first-person mask, which its rig decides, are not another's.
    const auto& front=plan.keys[group.items[0]];out.push_back(front.cut);out.push_back(front.damage);out.push_back(front.cut||front.damage||plan.view?job.instance:0);
    out.push_back(uint64_t(group.pass>=2?front.lining:0)<<16|uint64_t(group.pass)<<8|group.holes);
    for(auto i:group.items){const auto& key=plan.keys[i];uint32_t offset;std::memcpy(&offset,&key.offset,4);out.push_back(uint64_t(offset)<<32|uint64_t(key.cutout)<<30|uint64_t(key.subset)<<28|key.part);}
    return out;
}
std::shared_ptr<const StreamTopology> topologyFor(const DrawJob& job,const StreamPlan& plan,const StreamGroup& group,const StreamSignature& signature){
    auto& known=streamTopologies[signature];if(auto topology=known.lock();topology&&topology->model.lock()==job.model)return topology;
    const auto& model=*job.model;const uint8_t* view=plan.view&&job.firstPerson&&!job.firstPerson->empty()?job.firstPerson->data():nullptr;
    std::vector<StreamSegment> segments;
    for(auto i:group.items){const auto& key=plan.keys[i];const auto& material=model.materials[key.part];
        const auto& kept=key.cut?job.remixCut->keep:model.cutoutTriangles;const auto subset=TriangleSubset(key.subset);
        const uint8_t* covered=subset==TriangleSubset::Soft?model.softTriangles.data():subset==TriangleSubset::Firm?model.firmTriangles.data():nullptr;
        segments.push_back({material.first,material.count,group.pass>=2?0.f:key.offset,{view,key.cutout?kept.data():nullptr,covered},group.holes});
        if(!key.damage)continue;
        // The state may have moved on by the time a queued draw comes here; its own is in the job.
        const auto* torn=job.damage->find(key.part);const auto* own=group.pass>=2?torn->beneath.get():torn->triangles.get();
        if(!own||own->size()*3!=material.count)throw std::runtime_error("The holes of a part do not fit it");
        segments.back().own=*own;segments.back().wanted=group.pass==2?damage::DrawState::Skinned:group.pass==3?damage::DrawState::Darkened:group.pass;
    }
    auto topology=std::make_shared<StreamTopology>();topology->model=job.model;
    topology->chunks=streamTopology(model,*job.snapshot->source->stream,segments,plan.triangles,streamScratch);
    known=topology;return topology;
}
StreamPlan& planFor(IMatRenderContext* context,StreamInstance& owner,const DrawJob& job,const std::vector<StreamKey>& keys){
    const bool merged=mergedParts;const unsigned triangles=streamedTriangles;
    StreamPlan* plan=nullptr;
    for(auto& one:owner.plans)if(one->merged==merged&&one->triangles==triangles&&one->view==job.renderView&&one->keys==keys){plan=one.get();break;}
    // An addon can change a variable the keys do not hold. The material a merged draw is about to use is therefore compared in
    // full with the one its parts were merged by, every frame: what changed on one part never shows on the others. Eight more
    // are compared in turn, so that the part itself shows it within a few frames, from a draw of its own.
    if(plan){
        bool same=true;
        for(const auto& group:plan->groups){
            if(group.items.size()<2)continue;
            const auto first=group.items[0],turn=group.bound(job.frame);   // when it is the first one's turn, another shows whether that changed
            if(!(same=sameState(keys[first].material,keys[turn==first?group.items[1]:turn].material)))break;
        }
        for(size_t checked=0,passed=0;same&&checked<8&&passed<=plan->groups.size();){
            const auto& items=plan->groups[plan->group].items;
            if(plan->member>=items.size()){plan->group=(plan->group+1)%plan->groups.size();plan->member=1;passed++;continue;}
            same=sameState(keys[items[0]].material,keys[items[plan->member++]].material);checked++;
        }
        if(!same){streamStateSplits++;std::erase_if(owner.plans,[&](auto& one){return one.get()==plan;});plan=nullptr;owner.unplanned=true;}
    }
    if(plan)return *plan;
    streamPlansMade++;
    auto made=std::make_unique<StreamPlan>();made->merged=merged;made->triangles=triangles;made->view=job.renderView;made->keys=keys;
    auto place=[&](unsigned i,StreamSegment::Holes holes){
        StreamGroup* joined=nullptr;
        if(merged)for(auto& group:made->groups){const auto& first=keys[group.items[0]];if(group.holes==holes&&first.looksLike(keys[i])&&sameState(first.material,keys[i].material)){joined=&group;break;}}
        if(!joined){joined=&made->groups.emplace_back();joined->holes=holes;}joined->items.push_back(i);
    };
    // The triangles of an alpha-tested texture that the test takes nothing from are a draw of their own: the renderer traces it
    // as opaque, and can refit it when it moves. In one draw with those that may have a hole every ray had to test them all.
    for(unsigned i=0;i<keys.size();i++){
        if(merged&&keys[i].split){place(i,StreamSegment::Never);place(i,StreamSegment::Maybe);}else place(i,StreamSegment::Any);
        // The torn triangles right after the part's others, then what lies beneath them.
        if(keys[i].damage)for(uint8_t pass=1;pass<=(keys[i].lining?3:1);pass++){auto& torn=made->groups.emplace_back();torn.pass=pass;torn.items.push_back(i);}
    }
    for(auto& group:made->groups){
        const auto signature=signatureOf(job,*made,group);auto& unit=owner.units[signature];
        if(!unit){unit=std::make_unique<StreamUnit>();streamMeshesMade++;}
        if(!unit->topology||unit->topology->model.lock()!=job.model){for(auto& slot:unit->slots)destroySlot(context,slot);unit->topology=topologyFor(job,*made,group,signature);}
        group.unit=unit.get();
    }
    // The passes of a character, and a look it had a moment ago. A texture an expression moves can change its part's triangles
    // at every frame: the buffers of the looks before go here, not only when the cache is pruned. What this frame drew stays.
    made->frame=job.frame;auto* current=made.get();owner.plans.push_back(std::move(made));
    // A hole more: what the part looked like before never comes back.
    if(std::erase_if(owner.plans,[&](auto& one){
        return one.get()!=current&&one->frame!=job.frame&&std::any_of(one->keys.begin(),one->keys.end(),[&](const StreamKey& k){
            if(!k.damage)return false;const auto* now=job.damage?job.damage->find(k.part):nullptr;return !now||now->revision!=k.damage;});}))dropUnplanned(context,owner);
    if(owner.plans.size()>8){
        auto oldest=std::min_element(owner.plans.begin(),owner.plans.end(),[](auto& a,auto& b){return a->frame<b->frame;});
        if((*oldest)->frame!=job.frame){owner.plans.erase(oldest);dropUnplanned(context,owner);}
    }
    return *current;
}
// The stride of a locked buffer that holds position, normal, colour and one UV in this order and nothing else, or 0.
int plainStride(const VertexDesc_t& d){
    const int stride=d.m_ActualVertexSize;
    return stride==d.m_VertexSize_Position&&!d.m_VertexSize_UserData&&!d.m_VertexSize_TangentS&&!d.m_VertexSize_TangentT
        &&vertexFieldOffset(d.m_pPosition,d.m_pNormal,stride,d.m_VertexSize_Normal,12)==12&&vertexFieldOffset(d.m_pPosition,d.m_pColor,stride,d.m_VertexSize_Color,4)==24
        &&vertexFieldOffset(d.m_pPosition,d.m_pTexCoord[0],stride,d.m_VertexSize_TexCoord[0],8)==28?stride:0;
}
// Fills a buffer locked from the change's first vertex on with what its runs hold: directly where it has the layout the fixed
// function declares, else through the engine's builder.
void fillStream(CMeshBuilder& builder,const SkinSource& source,const StreamChunk& chunk,const StreamChange& change){
    const auto& d=static_cast<const VertexDesc_t&>(builder);const int stride=plainStride(d);
    // streamVertices counts from the buffer's beginning.
    auto start=[&](float* first){return reinterpret_cast<float*>(reinterpret_cast<uintptr_t>(first)-size_t(change.vertex)*StreamStride);};
    if(stride==int(StreamStride)){streamVertices(source,chunk,change.first,change.last,start(d.m_pPosition));builder.AdvanceVertices(int(change.vertices));return;}
    static std::vector<float> held;held.resize(size_t(change.vertices)*StreamStride/sizeof(float));const float* at=held.data();streamVertices(source,chunk,change.first,change.last,start(held.data()));
    // Some Source builds pad the same declaration to a multiple of 16 bytes.
    if(stride==48){
        float* out=d.m_pPosition;
        for(unsigned i=0;i<change.vertices;i++,at+=9,out+=12){std::memcpy(out,at,StreamStride);out[9]=out[10]=out[11]=0;}
        builder.AdvanceVertices(int(change.vertices));return;
    }
    for(unsigned i=0;i<change.vertices;i++,at+=9){builder.Position3f(at[0],at[1],at[2]);builder.Normal3f(at[3],at[4],at[5]);builder.Color4ub(255,255,255,255);builder.TexCoord2f(0,at[7],at[8]);builder.AdvanceVertex();}
}
// beneath: the draw's vertices are those of what lies beneath a hole (a whole buffer each time; there are few).
void uploadStream(IMatRenderContext* context,StreamUnit& unit,const Snapshot& snapshot,const std::function<void(const StreamChunk&,float*)>* beneath=nullptr){
    constexpr auto format=fixedFormat|VERTEX_FORMAT_USE_EXACT_FORMAT;
    auto& slot=unit.slots[snapshot.sequence%unit.slots.size()];const auto& chunks=unit.topology->chunks;
    auto fill=[&](CMeshBuilder& builder,const StreamChunk& chunk,const StreamChange& change){
        if(!beneath){fillStream(builder,*snapshot.source,chunk,change);return;}
        static std::vector<float> held;held.resize(size_t(chunk.vertices)*9);(*beneath)(chunk,held.data());const float* at=held.data();
        for(unsigned i=0;i<chunk.vertices;i++,at+=9){builder.Position3f(at[0],at[1],at[2]);builder.Normal3f(at[3],at[4],at[5]);builder.Color4ub(255,255,255,255);builder.TexCoord2f(0,at[7],at[8]);builder.AdvanceVertex();}
    };
    if(slot.meshes.empty()){
        Measure time{uploadMs};
        try{for(const auto& chunk:chunks){
            auto mesh=context->CreateStaticMesh(format,"Model textures",nullptr);if(!mesh)throw std::runtime_error("Cannot allocate native vertex buffer");slot.meshes.push_back(mesh);
            CMeshBuilder builder;{Measure time{lockMs};builder.Begin(mesh,MATERIAL_TRIANGLES,int(chunk.vertices),int(chunk.indices.size()));}
            {Measure time{fillMs};fill(builder,chunk,{0,chunk.runs.size(),0,chunk.vertices});}
            for(auto index:chunk.indices){builder.Index(index);builder.AdvanceIndex();}
            const size_t bytes=size_t(chunk.vertices)*builder.m_VertexSize_Position+chunk.indices.size()*2;slot.bytes+=bytes;uploadedBytes+=bytes;
            {Measure time{unlockMs};builder.End();}
            slot.uploaded.push_back(snapshot.sequence);
        }}catch(...){destroySlot(context,slot);throw;}
        liveUpdates++;return;
    }
    for(size_t i=0;i<chunks.size();i++){
        frameSpans++;if(slot.uploaded[i]>=snapshot.sequence)continue;
        const auto& chunk=chunks[i];
        const auto change=beneath?StreamChange{0,snapshot.geometry>slot.uploaded[i]?chunk.runs.size():0,0,chunk.vertices}:changedRuns(snapshot,*snapshot.source->stream,chunk,slot.uploaded[i]);
        if(!change)continue;
        frameDirtySpans++;Measure time{uploadMs};CMeshBuilder builder;
        {Measure time{lockMs};builder.BeginModify(slot.meshes[i],int(change.vertex),int(change.vertices),0,0);}
        {Measure time{fillMs};fill(builder,chunk,change);}
        uploadedBytes+=size_t(builder.m_VertexSize_Position)*change.vertices;
        {Measure time{unlockMs};builder.EndModify();}
        slot.uploaded[i]=snapshot.sequence;liveUpdates++;
    }
}
}
// A job of a character whose snapshot holds what its vertices are made from. Its items are grouped into draws (planFor); each
// draw's vertices are skinned into its buffer here and drawn with one bind.
static void executeStreamed(const DrawJob& job){
    CMatRenderContextPtr context(renderContext());
    if(!drawsDirectly(context))throw std::runtime_error("Native character model draw reached a render context other than the hardware one");
    const auto& model=*job.model;const unsigned layers=model.tracedLayerRanks.empty()?0:*std::max_element(model.tracedLayerRanks.begin(),model.tracedLayerRanks.end());
    static std::vector<StreamKey> keys;keys.clear();
    for(const auto& item:job.items)for(auto part:job.parts(item))keys.push_back(streamKey(job,item,part,layers));
    if(keys.empty())return;
    auto& owner=streamInstances[job.instance];auto& plan=planFor(context,owner,job,keys);plan.frame=job.frame;
    context->MatrixMode(MATERIAL_MODEL);context->PushMatrix();context->LoadIdentity();context->SetNumBoneWeights(0);
    struct RestoreMatrix{IMatRenderContext* context;~RestoreMatrix(){context->MatrixMode(MATERIAL_MODEL);context->PopMatrix();}} restore{context};
    for(const auto& group:plan.groups){
        const auto& chunks=group.unit->topology->chunks;if(chunks.empty())continue;
        const auto& key=plan.keys[group.bound(job.frame)];
        // What lies beneath a hole: the character's skin where the clothing is the body, in the material of a part that shows it;
        // inside something else that is closed, or as the player chose, the cloth itself in the dark.
        const bool beneath=group.pass>=2,skinned=group.pass==2&&job.skinMaterial;
        if(beneath&&!skinned&&!job.damage->dark)continue;
        auto* material=skinned?job.skinMaterial:key.material;
        float own[4]={key.own[0],key.own[1],key.own[2],key.own[3]},tone[3]={key.diffuse[0],key.diffuse[1],key.diffuse[2]};
        if(skinned){material->GetColorModulation(own,own+1,own+2);own[3]=material->GetAlphaModulation();const auto& skin=job.snapshot->materials[size_t(job.skin->part)].diffuse;for(int k=0;k<3;k++)tone[k]=skin[k];}
        struct RestoreMaterial{IMaterial* material;const float* own;~RestoreMaterial(){material->AlphaModulate(own[3]);material->ColorModulate(own[0],own[1],own[2]);}} restoreMaterial{material,own};
        const auto& tint=job.tint;
        material->AlphaModulate((beneath?1.f:key.alpha)*own[3]*job.alphaScale*tint.a);
        material->ColorModulate(tone[0]*own[0]*tint.r,tone[1]*own[1]*tint.g,tone[2]*own[2]*tint.b);
        context->Bind(material);frameBinds++;
        if(beneath){
            // The two looks lie at depths of their own (executeItem says why).
            const float depth=job.damage->inset*(skinned?1.f:1.08f);const auto& seams=job.damage->seams;const auto& source=*job.snapshot->source;
            const std::function<std::span<const uint32_t>(unsigned)> fellows=[&](unsigned i){return seams?seams->of(i):std::span<const uint32_t>{};};
            const std::function<std::array<float,2>(unsigned)> patch=[&](unsigned i){return job.skin->at(model.vertices[i].position);};
            const std::function<void(const StreamChunk&,float*)> fill=[&](const StreamChunk& chunk,float* out){streamBeneath(source,chunk,depth,fellows,skinned?patch:std::function<std::array<float,2>(unsigned)>{},out);};
            uploadStream(context,*group.unit,*job.snapshot,&fill);
        }else uploadStream(context,*group.unit,*job.snapshot);
        // The runtime applies the mask to the draws this thread issues meanwhile: they all reach it before the mask goes.
        const uint64_t passMask=group.pass==1?job.damage->find(key.part)->mask:beneath&&!skinned?job.damage->dark:0;
        if(group.pass==1)damageMaskedDraws++;else if(beneath)damageLiningDraws++;else if(key.damage)damageIntactDraws++;
        Measure time{drawMs};DamageMaskScope mask(passMask);WetScope wet(skinned?job.wet.skin():key.wet);const auto& slot=group.unit->slots[job.snapshot->sequence%group.unit->slots.size()];
        for(size_t i=0;i<chunks.size();i++){slot.meshes[i]->Draw(0,int(chunks[i].indices.size()));frameDrawCalls++;}
        if(mask.set||wet.set)context->Flush();
    }
    liveDraws++;status="Native streamed vertices";
}
// Buffers nothing has drawn for ten seconds or so go, and those of characters that are gone. A character out of view keeps its own:
// making them again cost a stutter each time it came back.
static void pruneStreams(IMatRenderContext* context,bool all,uint64_t frame,const std::function<bool(uint64_t)>& alive){
    constexpr uint64_t Kept=1200;bool dropped=false;
    for(auto it=streamInstances.begin();it!=streamInstances.end();){
        auto& owner=it->second;const bool gone=all||!alive(it->first);
        if(std::erase_if(owner.plans,[&](auto& plan){return gone||plan->frame+Kept<frame;}))owner.unplanned=true;
        if(owner.unplanned||gone){dropUnplanned(context,owner);dropped=true;}
        if(owner.units.empty())it=streamInstances.erase(it);else ++it;
    }
    if(!dropped)return;   // called every frame
    std::erase_if(streamTopologies,[](auto& entry){return entry.second.expired();});
    if(streamTopologies.empty())streamScratch={};
}
static Json streamStats(size_t& bytes,size_t& buffers){
    size_t units=0,plans=0,held=0,meshes=0,topologies=0,vertices=0,triangles=0;
    for(auto& [id,owner]:streamInstances){plans+=owner.plans.size();for(auto& [signature,unit]:owner.units){units++;for(auto& slot:unit->slots){held+=slot.bytes;meshes+=slot.meshes.size();}}}
    for(auto& [signature,weak]:streamTopologies)if(auto topology=weak.lock())for(auto& chunk:topology->chunks){topologies+=chunk.bytes();vertices+=chunk.vertices;triangles+=chunk.indices.size()/3;}
    bytes+=held;buffers+=meshes;
    return {{"enabled",streamsVertices()},{"merged",mergedParts.load()},{"triangles",streamedTriangles.load()},{"instances",streamInstances.size()},{"plans",plans},{"draws",units},{"buffers",meshes},{"bytes",held},
        {"listBytes",topologies},{"listVertices",vertices},{"listTriangles",triangles},{"plansMade",streamPlansMade.load()},{"meshesMade",streamMeshesMade.load()},{"stateSplits",streamStateSplits.load()}};
}
}
