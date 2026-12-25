#pragma once
#include <cstdint>
#include <span>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
namespace mmd { void registerSourceShadow(int entity,uint64_t instance,const std::vector<std::string>& materials,float alpha,void* corpsePhysics=nullptr);void removeSourceShadow(int entity);void shutdownSourceShadows(); }
namespace mmd {
// A client entity index from Lua (EntIndex) as IClientEntityList::GetClientEntity takes it. The engine's
// list has NUM_ENT_ENTRIES (1 << 14) slots and refuses only negative indices (Source SDK 2013
// entitylist_base.h; the upper bound is a debug assertion), so a larger one read past it and called
// through what it found (review finding 26). Returns the index, or throws.
constexpr int SourceEntitySlots=1<<14;
inline int sourceEntityIndex(uint64_t value){if(value>=uint64_t(SourceEntitySlots))throw std::runtime_error("Invalid Source entity index");return int(value);}
}
namespace mmd {
struct Instance;
struct SourceBoneMatrix;
// Where an entity is drawn now (its origin, Source units); false when there is none by that index.
bool sourceEntityOrigin(int entity, float origin[3]);
bool readSourceBoneCache(int entity, std::span<SourceBoneMatrix> out, float time);
struct RenderTint {float r=1,g=1,b=1,a=1;};
void setupSourceLighting(float x,float y,float z);
void checkRenderer();
}
class IMaterialSystem;
namespace mmd {
// The game's material system, checked, and one of its methods by the slot it has in the headers this module is compiled with.
IMaterialSystem* materialSystem();
void* materialSystemMethod(size_t compiled);
void setNativeVertexCache(bool enabled);
void setCompactVertices(bool enabled);
bool fixedFunctionRenderer();
void setGpuSkinning(bool enabled);
// RTX Remix (skin_stream.hpp): vertices skinned where they are uploaded, and parts with the same texture and state drawn as
// one, in draws of at most this many triangles. streamsVertices: whether this session draws that way now.
void setStreamedSkinning(bool enabled);
void setMergedParts(bool enabled,unsigned triangles=50000);
bool streamsVertices();
uint64_t renderFrameNumber();
// Diagnostic: skip native colour and shadow drawing while set.
void setRenderSuspended(bool suspended);
void drawInstanceNative(Instance&,unsigned,const std::string&,bool,RenderTint tint={});
// Draws the listed parts of one instance with a single material bind.
void drawInstanceNativeParts(Instance&,std::span<const unsigned> parts,const std::string&,bool edges,RenderTint tint,bool perPartColor);
void drawNative(uint64_t instance,unsigned part,const std::string& material,bool edges,RenderTint tint={});
// Which triangles of a part one draw covers: all, only its soft ones (Model::softTriangles)
// or all but those (Model::firmTriangles, through the part's own material).
enum class TriangleSubset : uint8_t {All,Soft,Firm};
struct PartDraw {unsigned part=0;std::string name;TriangleSubset subset=TriangleSubset::All;};
// Draws each part with its own bind, as one render call.
void drawInstanceNativeBatch(Instance&,std::span<const PartDraw> parts,RenderTint tint);
// Soft alpha on (default) or off: whether parts with soft triangles and a registered
// soft-alpha material draw them blended, once. softAlphaPass says how: 0 not at all;
// 1 Source: in the opaque pass the part's own material draws its firm triangles and
// its core (alpha test at 247/255, no alpha-to-coverage) the soft ones, then the soft
// material blends those in the translucent pass a few depth steps behind, so it adds
// colour and flashlight only where the core drew nothing (a part without a core keeps
// its full alpha-tested draw); 2 RTX Remix: the opaque pass draws the firm triangles
// and blends the soft ones.
void setSoftAlpha(bool enabled);
int softAlphaPass();
// Under Source's queued (multicore) material system native draws run on its
// render thread. drainRenderQueue leaves no call of this module queued (before
// the worker pool or the render buffers go away): the render thread finishes
// the calls it has, and the frame being recorded loses its draws and runs the
// rest now. closeRenderQueue drains when the module closes. takeAsyncRenderError
// returns and clears the last error such a call raised.
void drainRenderQueue();
void closeRenderQueue();
std::string takeAsyncRenderError();
bool materialIsTranslucent(const std::string& material);
std::string rendererStatus();std::string rendererStats();void pruneRenderCache(bool all=false);
std::string renderLightingState();
void setLightOverlapGuard(bool enabled);
void beginRenderFrame();
std::string renderFrameStats();
std::string modelAnimationDiagnostics(const std::string& path);
}
