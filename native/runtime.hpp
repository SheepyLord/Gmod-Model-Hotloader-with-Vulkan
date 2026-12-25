#pragma once
#include <atomic>
#include <btBulletDynamicsCommon.h>
#include <BulletSoftBody/btSoftRigidDynamicsWorld.h>
#include <nanoem.h>
#include <nlohmann/json.hpp>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <exception>
#include <functional>
#include <future>
#include <filesystem>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <unordered_map>
#include <vector>

namespace mmd {
using Json=nlohmann::json;
using Bytes=std::vector<unsigned char>;
namespace fs=std::filesystem;
#ifndef _WIN32
// Exceptions in flight on this thread. Each Linux binary links libstdc++ statically, and
// its std::uncaught_exceptions() sees only the throws and catches made in that binary, so
// every binary registers its own while it is loaded and ImportScope sums them.
void registerExceptionCounter(int(*counter)() noexcept,bool add);
int exceptionsInFlight();
namespace {
// One per source file (internal linkage: an inline variable would be one per process).
struct ExceptionCounterRegistration {
 ExceptionCounterRegistration(){registerExceptionCounter(&std::uncaught_exceptions,true);}
 ~ExceptionCounterRegistration(){registerExceptionCounter(&std::uncaught_exceptions,false);}
};
ExceptionCounterRegistration exceptionCounterRegistration;
}
#endif
fs::path ioPath(const fs::path& path);
// A whole number in [low, high] however the JSON stores it: GMod's util.TableToJSON
// writes Lua's integral numbers as 1.0, a C++ writer as 1. The bounds stay below 2^53.
inline std::optional<int64_t> wholeNumber(const Json& j,int64_t low,int64_t high){
    if(j.is_number_unsigned()){auto v=j.get<uint64_t>();if(v<=uint64_t(INT64_MAX)&&int64_t(v)>=low&&int64_t(v)<=high)return int64_t(v);return std::nullopt;}
    if(j.is_number_integer()){auto v=j.get<int64_t>();if(v>=low&&v<=high)return v;return std::nullopt;}
    if(j.is_number_float()){double v=j.get<double>();if(std::isfinite(v)&&v==std::floor(v)&&v>=double(low)&&v<=double(high))return int64_t(v);}
    return std::nullopt;
}
constexpr float Inch=.0254f;
constexpr float ScmiSourceUnitsPerPmx=.08f*40.457f;
float resolveSourceScale(const Json&,float height);
constexpr unsigned ApiVersion=1;
struct Vertex {
    // Geometry and weights together for the layout and mesh builders. The
    // original nanoem model keeps all four additional UV sets. This runtime
    // copy only consumes the first two components of the first set.
    btVector3 position{0,0,0},normal{0,1,0};
    std::array<int,4> bones{-1,-1,-1,-1};
    std::array<float,4> weights{};
    std::array<float,2> uv{},uv1{};
    float edge=1;
    int type=0;
    btVector3 c{0,0,0},r0{0,0,0},r1{0,0,0};
};
static_assert(sizeof(Vertex)<=144);
struct Bone {
    std::string name,english;
    int parent=-1,inherit=-1,stage=0;
    float coefficient=0;
    bool inheritRotation=false,inheritTranslation=false,localInherit=false,afterPhysics=false;
    btVector3 position{0,0,0},fixedAxis{0,0,0};
    const nanoem_model_bone_t* source=nullptr;
};
struct Material {
    std::string name,base,sphere,toon;
    unsigned first=0,count=0;
    btVector3 diffuse{1,1,1},ambient{.2f,.2f,.2f},specular{0,0,0},edgeColor{0,0,0};
    float alpha=1,power=1,edgeAlpha=1,edgeSize=1;
    // Share of the part's surface whose base texels pass the 0.5 alpha test,
    // sampled at its triangles' UVs (loadAsset; 1 without texture alpha), at rest.
    // uvMorphCoverage: for a dynamicCutout part, the highest it reaches with one
    // texture morph at a quarter, half, three quarters or full weight (0: none
    // shows anything). With the rest value it decides RTX Remix blending, once.
    float alphaCoverage=1,uvMorphCoverage=0;
    // Soft alpha (loadAsset, at rest; never for a dynamicCutout part): triangles that
    // cover authored partial alpha, which the 0.5 test draws opaque or removes
    // (Model::softTriangles), and the share of soft samples in the part's visible
    // sampled area. Not part of the cached manifest.
    unsigned softTriangles=0;float softCoverage=0;
    std::array<std::array<float,4>,3> textureBlend{{{1,1,1,1},{1,1,1,1},{1,1,1,1}}};
    int sphereMode=0,toonIndex=-1;
    bool twoSided=false,edge=false,shadow=true,alphaTexture=false,translucentTexture=false;
    // RTX Remix: a UV morph moves some of its alpha-tested triangles, so what the
    // test removes is decided per instance at its current UVs (cutout.hpp).
    bool dynamicCutout=false;
};
struct Rig;
struct SpringSetup;
struct AlphaPassMask;
struct RemixCutout;
struct StreamLayout;   // skin_stream.hpp
namespace life { struct Face; }   // life.hpp
struct SkinSource;
struct Streaming;
struct OverlapTriangle {unsigned primitive;std::array<unsigned,3> vertices;unsigned material;};
// Source hardware skinning (the path studio models use): three bones per
// vertex, 53 bone matrices per draw. Built once per model. Vertices the shaders
// cannot reproduce (SDEF/QDEF, or a fourth weight that visibly matters) keep
// CPU skinning together with every triangle that uses them.
struct GpuSkin {
    static constexpr unsigned MaxBones=53;
    // Largest position change allowed from dropping a fourth weight, in PMX units
    // (about 0.16 Source units at the default scale), under the test poses.
    static constexpr float MaxDropError=.05f;
    unsigned palette=0;                          // palette entries: bones plus the identity entry
    std::vector<uint8_t> cpuVertex,cpuTriangle;
    std::vector<std::array<unsigned,3>> bones;   // palette indices; unused slots repeat the first bone
    std::vector<std::array<float,3>> weights;    // renormalised to sum 1; unused slots are 0
    std::vector<unsigned> cpuVertices;           // deformed on the CPU: CPU triangles plus overlap-guard candidates
    std::vector<std::array<float,6>> boneBounds; // rest-space box per palette entry, widened by morph reach; min>max if unused
    std::vector<float> boneReach;                // largest summed vertex-morph offset per palette entry (the reach at weight 1)
    size_t fourWeight=0,droppedWeight=0;
};
struct Model {
    nanoem_unicode_string_factory_t* factory=nullptr;
    nanoem_model_t* source=nullptr;
    std::string name,id;
    // What Lua is told of it (AssetInfo), written once by the thread that loads it. Empty until then.
    std::string described;
    std::vector<Vertex> vertices;
    std::vector<btVector3> tangents;
    std::vector<float> tangentSigns;
    std::vector<unsigned> indices;
    // Candidate coincident surfaces; retained in the model and checked again
    // after deformation before additive lighting. No authored faces are deleted.
    std::vector<std::vector<OverlapTriangle>> lightOverlaps;
    std::vector<unsigned> lightLayerRanks;
    // The same for a ray tracer, which has no order of drawing: a lining and a two-sided cloth on one place, wound opposite ways, stand off
    // from each other too (buildLightOverlaps).
    std::vector<unsigned> tracedLayerRanks;
    // Back-face copies (backface_twins.hpp): each copy vertex and the vertex of the layer facing outside
    // whose skinning it took at load (follower, lead), ascending; per morph (by index), the offsets that
    // move each copy vertex with its lead; and what the load found (stacked: point sets of more triangles
    // than a lining layer has, left out; limited: too many pairs for a model's lining, nothing welded).
    std::vector<std::pair<unsigned,unsigned>> twinLeads;
    std::vector<std::vector<std::pair<unsigned,btVector3>>> twinMorphFixes;
    struct TwinReport {unsigned pairs=0,voted=0,named=0,undecided=0,followers=0,skins=0,morphFixes=0,stacked=0;bool limited=false;} twins;
    // Per triangle, 0 when the 0.5 alpha test removes every sampled texel of it
    // (loadAsset; empty: nothing measured). Only RTX Remix draws skip those.
    std::vector<uint8_t> cutoutTriangles;
    // Per triangle, 1 when that test takes nothing from it wherever it is seen (cutout.hpp neverCut; loadAsset, empty: no
    // alpha-tested triangle is known to be one). RTX Remix draws these apart from the others of their texture: a draw without
    // a hole is opaque to its rays, a single triangle that may have one makes them test every triangle of its draw.
    std::vector<uint8_t> solidTriangles;
    // Alpha-tested triangles a texture (UV) morph moves, ascending: they stay 1 in
    // cutoutTriangles and are cut at an instance's current UVs with the pass mask
    // of their part's texture (cutoutMasks, set only for Material::dynamicCutout parts).
    std::vector<unsigned> uvCutoutTriangles;
    std::vector<std::shared_ptr<const AlphaPassMask>> cutoutMasks;
    // Per triangle, 1 when its UV footprint covers authored partial alpha (cutout.hpp
    // softFootprint; sheer fabric, lenses, blush, soft hair tips), and firmTriangles
    // its complement. Empty when no part has any. A part's soft triangles are blended once
    // through the soft-alpha material Lua registers for it (Instance::softNames); on Source
    // their opaque texels are alpha-tested first through its core (Instance::coreNames).
    std::vector<uint8_t> softTriangles,firmTriangles;
    std::vector<Bone> bones;
    std::vector<unsigned> order;
    std::vector<Material> materials;
    std::vector<std::string> morphNames,warnings;
    std::vector<const nanoem_model_rigid_body_t*> bodies;
    std::vector<const nanoem_model_joint_t*> joints;
    struct JointReference { int a=-1,b=-1; bool valid=false; std::string reason; };
    std::vector<JointReference> jointReferences;
    std::vector<const nanoem_model_soft_body_t*> softBodies;
    std::vector<const nanoem_model_morph_t*> morphs;
    // By material: two have the same number when no expression can ever give them different colours or opacities. They have
    // the same in the file, and every material morph changes both the same way.
    std::vector<unsigned> looks;
    // What the vertex morphs and the texture (UV and UVA1) morphs move, by morph, in the file's order: the vertex and
    // its offset. A pose reads them at every change of an expression; nanoem holds each as an object of its own.
    struct VertexOffset {unsigned vertex;float x,y,z;};
    struct UvOffset {unsigned vertex;float u,v;};
    std::vector<std::vector<VertexOffset>> vertexOffsets;
    std::vector<std::vector<UvOffset>> uvOffsets;
    btVector3 minimum{0,0,0},maximum{0,0,0};
    std::shared_ptr<Rig> fittedRig;
    // Fits of the bone window's pins (options.boneMap alone) by the pins' JSON, made once
    // and rescaled like fittedRig (rig.cpp baseFit); fits run on worker threads too.
    mutable std::mutex fitMutex;
    mutable std::map<std::string,std::shared_ptr<const Rig>> pinnedFits;
    // VRM avatars: spring bones simulated natively in place of PMX rigid bodies.
    std::shared_ptr<const SpringSetup> springs;
    // Characters converted from other formats: their bone assignment (slot key ->
    // bone index or -1, manifest.conversion.boneMap). Empty for PMX, PMD and VRM.
    std::map<std::string,int> conversionBoneMap;
    // Vertices grouped by the part that uses them first, skinning type and bone set, padded to SIMD blocks; built once per
    // model. A part's vertices lie together, so a draw skins whole blocks (skin_stream.hpp).
    struct SkinLayout {
        struct Group {int influences=0;std::array<int,4> bones{-1,-1,-1,-1};unsigned first=0,count=0;};
        std::vector<int> order,sorted;
        std::vector<Group> groups;
        std::vector<unsigned> scalar;
        std::vector<std::pair<unsigned,unsigned>> chunks;
        std::vector<float> px,py,pz,nx,ny,nz,tx,ty,tz,w0,w1,w2,w3;
        unsigned identityBone=0;
    };
    mutable std::mutex skinMutex;
    mutable std::shared_ptr<const SkinLayout> skin;
    mutable std::mutex gpuMutex;
    mutable std::shared_ptr<const GpuSkin> gpu;
    mutable std::mutex streamMutex;
    mutable std::shared_ptr<const StreamLayout> stream;
    // The parts something has changed on any character of this model so far (Instance::apart): the next one starts with them.
    // Its expressions and eyes, measured once (life.hpp, faceOf).
    mutable std::mutex faceMutex;
    mutable std::shared_ptr<const life::Face> face;
    mutable std::mutex apartMutex;
    mutable std::shared_ptr<const std::vector<uint8_t>> apart;
    std::shared_ptr<const SkinLayout> skinLayout() const;
    std::shared_ptr<const StreamLayout> streamLayout() const;
    std::shared_ptr<const GpuSkin> gpuSkin() const;
    void invalidateSkinLayout();
    ~Model();
    std::string text(const nanoem_unicode_string_t*) const;
    Json info() const;
};
std::shared_ptr<Model> parse(std::span<const unsigned char>);
// Frees what nanoem holds of the vertices, the triangles and the vertex morphs once the model has them itself: about
// 300 bytes for each vertex. Not for a model with soft bodies, whose physics is made from those objects at every spawn.
// Nothing may ask nanoem for a vertex, an index or a vertex morph's offsets afterwards.
void releaseParsedGeometry(Model&);
btVector3 vec(const float*);
btQuaternion quat(const float*);
int boneIndex(const nanoem_model_bone_t*);
// Each bone's rigid body kind (ADR 0376): 0 none, 1 one that follows the bone, 2 one the physics moves.
std::vector<int> boneBodyKinds(const Model&);
int bodyIndex(const nanoem_model_rigid_body_t*);
int vertexIndex(const nanoem_model_vertex_t*);
btVector3 skinPosition(const Vertex&,const std::vector<btTransform>&);
btVector3 skinNormal(const Vertex&,const std::vector<btTransform>&);
struct SkinnedFrame { btVector3 position,normal,tangent; };
SkinnedFrame skinFrame(const Vertex&,const std::vector<btTransform>&,const btVector3& tangent);
// C converts MMD coordinates to Source Z-up; rotations are C R C^-1.
btVector3 toSource(const btVector3&);
btVector3 fromSource(const btVector3&);
btMatrix3x3 basis();
btTransform convert(const btTransform&,float scale);
std::wstring wide(std::string_view);
std::string utf8(std::wstring_view);
Bytes readFile(const fs::path&);
std::string readableName(std::string_view,size_t maxBytes=40);
std::string materialPath(const std::string& asset,size_t slot,std::string_view name);
void retainCacheFiles(const fs::path& cache,const std::vector<fs::path>& paths);
void registerShortName(const fs::path& cache,const std::string& kind,const std::string& id);
Json deleteAssets(const fs::path& cache,const std::vector<std::string>& ids);
// Removes import job folders untouched for `age` (left by a game that closed mid-import).
size_t sweepJobFolders(const fs::path& cache,std::chrono::hours age);
// CPU skinning's SIMD path needs AVX2, FMA3 and OS-saved YMM registers (XCR0 bits 1-2).
bool simdDeformSupported(bool avx2,bool fma,bool osxsave,uint64_t xcr0);
bool avx2FmaAvailable(); // whether this computer has that
// Once: for a file whose name fixes its content (it carries a hash). One that is there, or has come to be meanwhile, stays as
// it is: another thread or process may be reading it, and the game may have it open.
enum class Commit {Replace,Once};
void writeAtomic(const fs::path&,std::span<const unsigned char>,Commit commit=Commit::Replace);
// Streams the content through `write` into a temporary file, then replaces the target.
void writeAtomic(const fs::path&,const std::function<void(std::ostream&)>& write,Commit commit=Commit::Replace);
void writeJson(const fs::path&,const Json&,Commit commit=Commit::Replace);
Json readJson(const fs::path&);
// stop (optional): set when the module closes; the hash then ends between 16 MB steps with an error (H4).
std::string hash(std::span<const unsigned char>,const std::atomic_bool* stop=nullptr);
bool validId(std::string_view);
struct CharacterConversion;
// Longest texture edge a character import keeps: larger textures are scaled down to it,
// keeping the ratio. With the import option fullTextures, FullTextureEdge, the largest
// texture Direct3D 9 creates.
constexpr int MaxTextureEdge=4096,FullTextureEdge=16384;
// character: a model the worker converted from another format (assets.hpp).
Json importAsset(const fs::path& source,const fs::path& cache,const Json& options,const fs::path& progress={},CharacterConversion* character=nullptr);
// Loads a cached character in this process (R19, reviews MH-04 and MH-06): before its model
// and each texture are read, their sizes are checked against what loading may still take
// (LoadBudget); `stop`, when given and set (the module is closing), ends the load at its next
// step instead of reading and parsing the rest.
std::shared_ptr<Model> loadAsset(const fs::path& cache,const std::string& id,const std::atomic_bool* stop=nullptr);
// What Lua is told of a loaded model (AssetInfo): its manifest, each part's soft triangles and each bone's rigid body.
std::string describeAsset(const Model&);
// The renderer's layouts of a model's vertices, made without the frame's workers: the game's thread
// replaces those when a player sets their number (SetWorkers), and waits for no load. Fixed-function
// rendering uses the CPU layout only.
void layOutVertices(const Model&,bool hardware=true);
// loadAsset with everything that is made once for a model, for the thread that loads it: the description and, where the
// model is drawn, the layouts of its vertices. Made at first use, all of that fell into the frame in which a character
// first appeared.
std::shared_ptr<Model> prepareAsset(const fs::path& cache,const std::string& id,bool drawn,const std::atomic_bool* stop=nullptr,bool hardware=true);
// The same for a game that also runs the server: both realms get one model, loaded and checked once, instead of one each.
// Each gets a pointer of its own over it, so that each keeps and drops it by itself (ModelPool). The model must not change
// once it is loaded, except for its layouts, which are made behind their locks.
std::shared_ptr<Model> sharedAsset(const fs::path& cache,const std::string& id,bool drawn,const std::atomic_bool* stop=nullptr,bool hardware=true);
// Files read once by a thread of their own, so that the game finds them in memory when it needs them. One at a time: the
// next one ends the one before.
class ReadAhead {
 struct Reading {fs::path path;std::atomic_bool stop=false;};
 std::shared_ptr<Reading> reading;std::future<void> work;std::set<fs::path> seen;
 void drop();
public:
 // Begins to read the file, unless it is being read or was read before. True once that is over, or the file is not there.
 bool done(const fs::path&);
 ReadAhead()=default;
 ~ReadAhead(){drop();}
 ReadAhead(const ReadAhead&)=delete;
 ReadAhead& operator=(const ReadAhead&)=delete;
};
// The models at hand, by asset id. trimModels drops what nobody uses once there are more than eight characters, or once
// the small models have 262,144 vertices together: something small, like a thing a character holds, does not push out a
// character that would have to be read again. What is dropped is taken apart by the background threads.
using ModelPool=std::map<std::string,std::shared_ptr<Model>>;
void trimModels(ModelPool&);
// A duplicate left by a load that finished after a synchronous caller made the model ready.
void retireModel(std::shared_ptr<Model>);
// The memory a load in this process may take: half of the physical memory free when it
// starts, less what loads already running hold. A model is estimated at LoadExpansion times
// its file (the bytes, nanoem's objects, the model's own copies and what is derived from
// them), a texture at its file. A load that does not fit fails before it allocates.
struct LoadBudget {
 static constexpr uint64_t LoadExpansion=8;
 // Holds `bytes` of the budget until destroyed; throws, holding nothing, when they do not fit.
 LoadBudget(uint64_t bytes,const std::string& what);
 ~LoadBudget();
 LoadBudget(const LoadBudget&)=delete;LoadBudget& operator=(const LoadBudget&)=delete;
 // Tests only: what loading may take in all instead of the free memory (0: the free memory).
 static void simulateLimit(uint64_t bytes);
 uint64_t held=0;
};

// Bone hierarchy, bone morphs and IK for one pose. The render thread evaluates
// into the Instance arrays; an asynchronous secondary world evaluates its tick
// pose into private arrays, so neither thread touches the other's state.
struct PoseArrays {std::vector<btTransform> local,global,skin,effective;};
struct PoseHooks {
    std::function<void(size_t bone,btTransform& global,btTransform& effective,const btVector3& rest,const btTransform* parentGlobal)> physics;
    std::function<bool(size_t bone)> driven;
    // Physical fingers (hands/system.hpp): after the Source or physics pose, a finger bone takes its simulated
    // turn and a hand bone its drawn lift; returns whether it replaced the bone's global transform.
    std::function<bool(size_t bone,btTransform& global,const btTransform* parentGlobal)> override;
};
// Under Source control, the Source-driven bone each IK goal Source does not reach rides on as if
// attached at rest (the chain's effector, or its nearest driven ancestor); -1 for other bones,
// empty when no goal needs one.
std::vector<int> ikAnchors(const Model&,const std::vector<int>& sourceControl);
// sourceRoot: the model bone of the Source root (rig bone 0, the pelvis) under Source control;
// the bones Source does not reach (control roots above the pelvis) ride with it.
void evaluatePose(const Model&,const std::vector<btTransform>& manual,const std::vector<float>& weights,const std::vector<int>* sourceControl,const std::vector<btTransform>* sourcePose,const PoseHooks* hooks,std::vector<btTransform>& local,std::vector<btTransform>& global,std::vector<btTransform>& skin,std::vector<btTransform>& effective,int sourceRoot=-1);
// Exactly the verified Source model vertex (stride 64): position, normal,
// colour, one UV set and a four-float tangent in user data. The trailing
// bytes are padding for the engine and carry the edge/extra UV values the
// legacy shader path reads.
struct DrawVertex { float x=0,y=0,z=0,nx=0,ny=0,nz=0; uint32_t color=0xffffffffu; float u=0,v=0,tx=1,ty=0,tz=0,tw=1,edge=0,extra0=0,extra1=0; };
static_assert(sizeof(DrawVertex)==64&&offsetof(DrawVertex,nx)==12&&offsetof(DrawVertex,color)==24&&offsetof(DrawVertex,u)==28&&offsetof(DrawVertex,tx)==36);
struct Snapshot {
    // uvVersion: the instance's UV state these vertices carry (Instance::uvVersion).
    uint64_t sequence=0,staticsVersion=0,uvVersion=0;
    double time=0;
    bool materialsPristine=false;
    std::vector<DrawVertex> vertices;
    // Each reusable snapshot restores its own previous UV overrides before
    // applying new ones. Draws queued on another thread keep their snapshot.
    std::vector<unsigned> uvTouched;
    std::vector<btTransform> bones;
    std::vector<Material> materials;
    btVector3 minimum{0,0,0},maximum{0,0,0};
    // Change tracking for partial uploads: the publish sequence at which each
    // palette bone last moved, and at which every vertex last changed.
    std::vector<uint64_t> boneChanged;uint64_t allChanged=0;
    // The same for streamed vertices (skin_stream.hpp): when an expression or a texture morph last moved a page of them, the
    // latest of these, and when one last moved an SDEF or QDEF vertex.
    std::vector<uint64_t> pageChanged;uint64_t pagesChanged=0,scalarsChanged=0;
    // The publish sequence at which vertex data last changed. Snapshot buffers are
    // reused, so equal addresses do not mean equal geometry; equal revisions do.
    uint64_t geometry=0;
    // Hardware skinning: only GpuSkin::cpuVertices are deformed in `vertices`;
    // the renderer draws the rest from the instance's rest data and this
    // palette (12 floats per entry, rest MMD space to Source world).
    bool gpu=false;uint64_t restVersion=0;std::vector<float> palette;
    // RTX Remix: what the vertices are made from where they are drawn (skin_stream.hpp). `vertices` is empty then.
    std::shared_ptr<SkinSource> source;
    std::shared_ptr<const std::vector<uint8_t>> apart;   // Instance::apart, as it was at this pose
};
struct Body {
    std::unique_ptr<btCollisionShape> shape;
    std::unique_ptr<btRigidBody> rigid;
    btTransform offset=btTransform::getIdentity();
    btTransform initial=btTransform::getIdentity();
    int bone=-1,mode=0,group=0,mask=0xffff;
    bool core=false,generated=false;
    float mass=0;
};
struct Soft {
    std::unique_ptr<btSoftBody> body;
    std::vector<unsigned> vertexIndices,pins;
};
class World;
struct Rig;
class Secondary;
namespace hands { class InstanceHands; }
namespace damage { class InstanceDamage; }
namespace life { class InstanceLife; }
namespace wet { class InstanceWet; }
// Hardware-skinning rest data (morphed rest positions, 3 floats per vertex, and
// the rest version at which each vertex last changed). Shared with native draws
// that run on Source's render thread in queued mode: writers and the renderer's
// buffer uploads hold the mutex.
struct GpuRest {std::mutex mutex;std::vector<float> positions;std::vector<uint64_t> changed;};
struct Instance {
    uint64_t id=0;
    World* owner=nullptr;
    std::shared_ptr<Model> model;
    float scale=.08f;
    btTransform placement=btTransform::getIdentity();
    std::vector<btTransform> local,global,skin,manual;
    // Shared copies of the manual pose for asynchronous ticks; refreshed only when it changes.
    uint64_t manualVersion=1,manualSharedVersion=0;
    std::shared_ptr<const std::vector<btTransform>> manualShared;
    std::shared_ptr<const std::vector<btTransform>> shareManual();
    std::vector<btTransform> effectiveScratch;
    std::vector<btQuaternion> rotationPalette,dualPalette;
    // Unmorphed positions come from the model's shared layout. The first
    // vertex morph makes this instance's private copy in the same order.
    std::vector<float> morphX,morphY,morphZ,palette;
    std::vector<unsigned> morphTouched;
    std::vector<std::pair<unsigned,float>> vertexWeights;
    // Weights of the texture and UVA1 morphs the UV state holds (morph, weight), and
    // a version that changes only with them: held UV morphs cost nothing per publish.
    std::vector<std::pair<unsigned,float>> uvWeights;uint64_t uvVersion=0;
    std::shared_ptr<const Model::SkinLayout> morphLayout;
    std::vector<float> previousPalette;std::vector<uint64_t> boneChangedState;uint64_t allChangedState=0,geometryState=0;
    unsigned changedBones=0;bool fullChange=false;uint64_t idleFrames=0;unsigned fullChangeReasons=0;// 1 morph, 2 statics, 4 soft, 8 layout, 16 new buffer
    // Engine material names per part for the native colour and depth passes (set from Lua once per asset),
    // the blended copies that draw the parts' soft triangles and, outside RTX Remix, the opaque cores
    // that alpha-test those triangles at 247/255 first ('' for a part without; empty: none registered).
    std::vector<std::string> colorNames,depthNames,softNames,coreNames;
    std::unordered_map<int,btVector3> scalarMorph;
    uint64_t staticsVersion=1;
    mutable std::vector<float> cachedMorphInputs,cachedMorphWeights;
    double evaluateMs=0,deformMs=0;
    std::shared_ptr<const Rig> sourceRig; // one object for all of a carrier (rig.hpp carrierRig); nobody writes to it
    std::unique_ptr<Secondary> secondary;
    // Physical fingers (P1 of the RTX package's physical-fingers plan): set while Lua has this character's hands
    // simulated; the frame steps them before the pose is evaluated.
    std::unique_ptr<hands::InstanceHands> hands;
    // Bullet damage (damage.hpp, GitHub issue 41 of the RTX package): the holes shot into this character's parts, their
    // masks in RTX Remix's runtime (freed with it) and the triangles drawn with them.
    std::unique_ptr<damage::InstanceDamage> damage;
    // Breath, gaze, face and hands (life.hpp): set while Lua has given this character a life. The game's thread lays its turns
    // over each presented pose; the frame works out the next ones.
    std::unique_ptr<life::InstanceLife> life;
    // How wet it is (wet.hpp): set while it is, for a renderer that shows it.
    std::unique_ptr<wet::InstanceWet> wet;
    std::string secondaryBroadphase;
    std::string secondaryBackend="reference";
    std::vector<int> sourceControl;
    std::vector<btTransform> sourcePose;
    std::vector<btTransform> presentationBones;
    // Main thread only. Capture precedes each actor's Lua physics and water
    // decisions. The batch consumes this frame's transforms after all of them.
    std::vector<btTransform> capturedBones;
    std::vector<btVector3> capturedScales;
    std::optional<uint64_t> capturedBoneFrame;
    // Bone scale (ADR 0376). presentationScales: each Source bone's column lengths as last presented (empty when
    // none differs from 1). manualScale: each PMX bone's scale of its manual pose. bonePost: what the last publish
    // folded into the palette per PMX bone (12 floats, Source world; empty when nothing was scaled): a carrier
    // bone's scale about that bone along its axes, for the PMX bones it drives and those hanging from them up to the
    // next driven bone, after the scales of manually scaled PMX bones above, each about its own posed frame.
    std::vector<btVector3> presentationScales,manualScale;
    std::vector<float> bonePost;
    bool bonePostTransforms(std::vector<float>& out) const;
    // PMX bones a manual pose holds out of the hair and clothing physics (ADR 0376): a posed bone that a dynamic
    // body drives and the dynamic bones above it up to the first one that is not; their bodies follow the pose.
    std::vector<uint8_t> pinned;
    bool pinnedBone(size_t bone) const {return bone<pinned.size()&&pinned[bone];}
    bool updatePins();
    bool presentationDriven=false;
    uint64_t presentationFrame=0;
    bool presentationDirty=false;
    // Skeletons that only change at the server tick rate (bone poses networked
    // to the client) are interpolated one update interval behind: the last
    // distinct poses with their timestamps, the observed update and frame
    // intervals, and the delay in use (moved gradually, never a jump).
    struct PresentationSample{double time;std::vector<btTransform> bones;};
    std::deque<PresentationSample> presentationSamples;
    double presentationUpdateInterval=0,presentationFrameInterval=0,presentationDelay=0;
    std::vector<btTransform> presentationSmoothed;
    btVector3 presentationLastRoot{0,0,0};bool presentationHaveRoot=false;
    std::span<const btTransform> smoothPresentation(std::span<const btTransform> live,double timestamp,double frameDt,bool marked=false);
    double sourceTimestamp=-1;
    double pendingSourceDelta=0;
    bool sourceTeleport=false,sourceCarry=false;
    // A jump the animation announced (Lua MarkTeleport: a motion's scene cut, loop
    // or seek), usually far below the 128-unit teleport test and often split over
    // several frames by the animation's own blending. The window opens at the next
    // presented pose and lasts teleportMarkSeconds (negative: none pending); every
    // pose inside it is carried across, never simulated or smoothed over.
    double teleportMarkSeconds=-1,teleportMarkUntil=-1;
    void markTeleport(double seconds);
    // The height (Source units) of the water surface around the character, set by the
    // addon (SetSecondaryWater); NaN when it is not in water. waterPlane gives that
    // surface in simulation space: `normal` points out of the water, `offset` is
    // normal·point for any point on it. False without water.
    float waterHeight=std::numeric_limits<float>::quiet_NaN();
    bool waterPlane(btVector3& normal,float& offset) const;
    std::string sourceError;
    void stepSource();
    void submitSourcePose(std::span<const btTransform> physical,std::span<const btTransform> manipulation,double timestamp,bool defer=false);
    // Where a carrier pose (one transform per rig bone, Source world) puts the model bones it drives (model space).
    void drivePose(std::span<const btTransform> carrier,std::vector<btTransform>& pose) const;
    void submitPresentationPose(std::span<const btTransform> bones,double timestamp,uint64_t frame);
    // With each bone's scale (empty: all 1).
    void submitPresentationPose(std::span<const btTransform> bones,std::span<const btVector3> scales,double timestamp,uint64_t frame);
    std::vector<bool> materialVisible;
    // RTX Remix, by material (none yet: null): 1 once an expression or a tool has shown, hidden or tinted the part. Until then it
    // shares a draw with all that look like it, from then on only with those that always change with it (Model::looks). To the
    // renderer a draw with another list of triangles is another mesh, without the positions of the frame before: so a part that
    // appears never changes a draw that is there, and one that was visible leaves its draw once and never joins it again. A new
    // character starts with what earlier ones of its model have shown (Model::apart); those already there are left alone.
    std::shared_ptr<const std::vector<uint8_t>> apart;
    uint64_t sceneOwner=0;
    // Somebody else has her from now on: the body a server makes of one who is hit, a corpse, the NPC again. Such a body can be in the
    // client before its own pose is, and stands in its model's rest till then. Her last pose stays for that long, but never longer than
    // HandOver seconds after it was given; a real pose is never kept back, and nothing of this runs while nobody changes hands.
    static constexpr double HandOver=.15;
    void handOver(uint64_t owner);
    double handedAt=-1;                                      // when the last pose before that was given; -1: nobody took her
    uint64_t heldPoses=0;                                    // how many pictures of a rest were left out
    std::vector<bool> materialForceOpaque;
    // renderView marks the first-person colour view; its triangle mask is built
    // once and shared with queued draws.
    unsigned renderView=0;std::shared_ptr<const std::vector<uint8_t>> firstPersonMask;
    // RTX Remix: the cut at the UVs of remixCutoutVersion (a uvVersion), made on
    // the main thread at render frame remixCutoutFrame and shared with queued
    // draws (renderer.cpp).
    uint64_t remixCutoutVersion=0,remixCutoutFrame=0;std::shared_ptr<const RemixCutout> remixCutout;
    void setMaterialState(std::vector<bool> visible,std::vector<bool> forceOpaque);
    std::vector<float> morphWeights,lastImpulseWeights;
    const std::vector<float>& expandedMorphs() const;
    // morphWeights with what the life layer adds to them.
    const std::vector<float>& livedMorphs() const;
    mutable std::vector<float> livedBase,livedWeights;mutable uint64_t livedVersion=0;
    std::vector<int> drivers;
    std::vector<std::unique_ptr<Body>> bodies;
    std::vector<std::unique_ptr<btTypedConstraint>> joints;
    struct AnatomicalJoint { int bone,parent; btGeneric6DofConstraint* constraint; btVector3 lower,upper; };
    std::vector<AnatomicalJoint> anatomicalJoints;
    std::vector<Soft> softBodies;
    std::shared_ptr<const Snapshot> snapshot;
    std::shared_ptr<Snapshot> backSnapshot;
    std::vector<std::string> warnings;
    bool frozen=false,poseDirty=false;
    // Hardware skinning state: the rest data (see GpuRest) and its version.
    bool gpuBlocked=false,cpuRequest=false;std::string gpuBlockReason;
    // Render frame (renderer's counter) of the last draw in any pass, shadows included.
    uint64_t lastDrawFrame=0;
    std::shared_ptr<GpuRest> gpuRest=std::make_shared<GpuRest>();uint64_t gpuRestVersion=0;
    std::vector<float> gpuMorphWeights;std::vector<unsigned> gpuTouched;
    // RTX Remix: what is kept from pose to pose for vertices that are skinned where they are drawn (skin_stream.hpp). Not
    // before the render frame streamBlockedUntil: a draw could not take them (renderer.cpp).
    std::unique_ptr<Streaming> streaming;uint64_t streamBlockedUntil=0;
    bool streams() const;
    // Deform every vertex in the next publish (Lua position queries), then return to hardware or streamed skinning.
    // The present pose with all its vertices in the snapshot, for whoever reads them (a shot, a tool). Without this the next
    // snapshot, also the first of all, may be one that streams and has none.
    void requireCpuVertices(){if(!snapshot||poseDirty||snapshot->gpu||snapshot->source){cpuRequest=true;poseDirty=true;}ensureSnapshot();}
    // Every vertex of the present pose for one who only reads them, a shot. A snapshot that streams stays what it is, and so do
    // the character's draws: this is a copy beside it, with positions, normals and UVs, kept for the next reader of the pose.
    std::shared_ptr<const std::vector<DrawVertex>> readVertices();
    std::shared_ptr<const std::vector<DrawVertex>> readCopy;
    std::shared_ptr<std::vector<DrawVertex>> readMemory;uint64_t readFrame=0;   // what the copies are made in, and the frame that last asked
    // Every vertex of the parts the renderer draws, where the published snapshot draws it (Source
    // units): under hardware skinning from the rest data and the palette, as the vertex shader does.
    void drawnVertices(const std::function<void(size_t,const btVector3&)>& visit) const;
    Instance(World&,std::shared_ptr<Model>,uint64_t,const Json&,std::shared_ptr<const Rig> rig={});
    ~Instance();
    void evaluate(bool physics);
    void publish(double time);
    void publishStreamed(double time);
    // The bones' matrices for this pose, whether one is scaled (ADR 0376), and which moved since the last snapshot.
    bool makePalette();
    void stampBones(uint64_t sequence);
    void ensureSnapshot();
    void beforeStep();
    void buildPhysics(const Json&);
    // A secondary world is rebuilt beside the current one, which it replaces only once
    // complete: a failed rebuild keeps the working world, its backend and its flags.
    void reset();
    void setSecondaryBackend(const std::string&);
    void applyPose();
    void updatePose();
    // After a change of the expressions alone: most turn no bone, and then the skeleton is what it was.
    void updateFace();
    std::vector<std::pair<unsigned,float>> boneMorphs() const,evaluatedBoneMorphs;
    void setBonePose(size_t,const btTransform&);
    // With the bone's scale (the pose of the bone and of its part, ADR 0376).
    void setBonePose(size_t,const btTransform&,const btVector3& scale);
    void freeze(bool);
    Json diagnostics(bool detailed=true) const;
};
struct Mirror {
    uint64_t id=0;
    std::unique_ptr<btTriangleMesh> triangles;
    std::vector<std::unique_ptr<btCollisionShape>> children;
    std::unique_ptr<btCollisionShape> shape;
    std::unique_ptr<btRigidBody> body;
    btVector3 impulse{0,0,0},torque{0,0,0};
    btVector3 beforeLinear{0,0,0},beforeAngular{0,0,0};
    btMatrix3x3 beforeInertia=btMatrix3x3::getIdentity();
    uint64_t touched=0;
};
struct SceneFrame;
class World {
public:
    std::atomic<std::shared_ptr<const SceneFrame>> externalScene;
    struct Impl;
    std::unique_ptr<Impl> impl;
    std::unordered_map<uint64_t,std::unique_ptr<Instance>> instances;
    std::unordered_map<uint64_t,std::unique_ptr<Mirror>> mirrors;
    uint64_t next=1,tick=0;
    double accumulator=0,time=0,dropped=0,lastStepMs=0;
    // Set by the client renderer: carrier instances publish rest data plus a
    // bone palette and draw through Source hardware skinning.
    bool gpuSkinning=false;
    // Set by the client for each frame: whether carrier instances are drawn by RTX Remix from vertices skinned where they are
    // uploaded, and whether something reads every character's vertices this frame (physical fingers).
    bool streamedSkinning=false,keepVertices=false;uint64_t renderFrame=0;
    bool poseSmoothing=true; // interpolate stepped (tick-rate) skeletons one update behind
    World();
    ~World();
    btSoftRigidDynamicsWorld& dynamics();
    // rig: the carrier, when the caller has it; else the options describe it (rigManifest) or it is fitted.
    uint64_t create(std::shared_ptr<Model>,const Json&,std::shared_ptr<const Rig> rig={});
    Instance& get(uint64_t);
    void remove(uint64_t);
    void step(double seconds,const btVector3& gravity,bool publishSnapshots=true);
    void clear();
    void setMirror(uint64_t,const Json&,std::span<const float> geometry={});
    void removeMirror(uint64_t);
    Json takeImpulses();
    Json raycast(const btVector3&,const btVector3&,uint64_t instance=0,bool coreOnly=false);
    void beginGrab(uint64_t,int,const btVector3&);
    void updateGrab(const btVector3&);
    void endGrab();
    void beginPhysgun(uint64_t,int,const btTransform&);
    void updatePhysgun(const btTransform&);
    void drivePhysgun();
    void captureBefore();
    void captureAfter();
};
World& world();
// Lua realms have independent simulation ownership even in a listen server.
class WorldScope {
 World* previous;
public:
 explicit WorldScope(World*);
 ~WorldScope();
};
void shutdownWorld();
// While one of these lives, an instance or a world that is taken away on its thread is kept, and freed when the
// outermost one ends. Drawing can run Lua (a material's proxies are called at its first use and at every bind), and
// that Lua may remove the character being drawn or close its preview (the native loader's ADR 0454).
class DrawScope {
public:
 DrawScope();
 ~DrawScope();
 DrawScope(const DrawScope&)=delete;
 DrawScope& operator=(const DrawScope&)=delete;
};
// Frees a world of a preview or an editor: now, or when the draw that is running ends.
void retireWorld(std::unique_ptr<World> gone);
void acquireRuntimeRealm(bool server);void releaseRuntimeRealm(bool server);
// True while the server realm's module is loaded in this process (single player or listen host).
bool localServerRealm();
} // namespace mmd
