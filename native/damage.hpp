// Both renderers trace the same hit on a posed character. Source clips just the
// triangles at the impact. RTX Remix applies an rtxmask to the affected faces.
// Neither path edits the part's material or the model shared by other instances.
#pragma once
#include "runtime.hpp"
#include "cutout.hpp"
#include "damage_body.hpp"
#include "damage_mesh.hpp"
#include "rtx_damage_mask_api.h"
#include <array>
#include <chrono>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

namespace mmd::damage {

// Interpolate after the three original vertices have been skinned. In
// particular the UVs come from this frame, not the pose in the saved hit.
inline DrawVertex interpolate(const DrawVertex& a,const DrawVertex& b,const DrawVertex& c,mesh::Point p) {
    const float wa=1-p.b-p.c;
    auto blend=[&](float x,float y,float z){return wa*x+p.b*y+p.c*z;};
    DrawVertex v;
    v.x=blend(a.x,b.x,c.x); v.y=blend(a.y,b.y,c.y); v.z=blend(a.z,b.z,c.z);
    v.u=blend(a.u,b.u,c.u); v.v=blend(a.v,b.v,c.v);
    v.nx=blend(a.nx,b.nx,c.nx); v.ny=blend(a.ny,b.ny,c.ny); v.nz=blend(a.nz,b.nz,c.nz);
    v.tx=blend(a.tx,b.tx,c.tx); v.ty=blend(a.ty,b.ty,c.ty); v.tz=blend(a.tz,b.tz,c.tz);
    v.tw=blend(a.tw,b.tw,c.tw)<0 ? -1.f : 1.f;
    v.edge=blend(a.edge,b.edge,c.edge);
    v.extra0=blend(a.extra0,b.extra0,c.extra0); v.extra1=blend(a.extra1,b.extra1,c.extra1);
    return v;
}

// The runtime's damage masks (rtx_damage_mask_api.h, a byte-identical copy of the runtime's), resolved once from the
// process's d3d9.dll; every member is null without them.
struct MaskApi {
    rtxmask_GetApiVersionFn version = nullptr;
    rtxmask_CreateFn create = nullptr;
    rtxmask_UpdateRectFn update = nullptr;
    rtxmask_DestroyFn destroy = nullptr;
    rtxmask_SetForDrawsFn setForDraws = nullptr;
    rtxmask_GetStatsFn stats = nullptr;
    bool ready() const { return create && update && destroy && setForDraws; }
};
const MaskApi& maskApi();
// Tests: a stand-in for the runtime; nullptr goes back to the runtime's.
void overrideMaskApi(const MaskApi* api);
// The runtime's mask counters (rtxmask_GetStats), or null without its masks.
Json runtimeStats();

// A hit made in an earlier pose, as the server's log keeps it: the carrier's bones relative to its root (carrier bone 0)
// when the shot struck (none: its pose is not kept, and the word stands alone), which of them the server knew, the world's
// up in the root's frame (zero: not said), and the hit on one of those bones, its shot traced from `back` units before the
// point.
struct Earlier {
    std::vector<btTransform> bones;
    std::vector<uint8_t> known;
    btVector3 up{0, 0, 0};
    int bone = -1;
    btVector3 position{0, 0, 0}, direction{1, 0, 0};
    float back = 12.f;
    // The word of a game that painted the hit as it happened, places beside the carrier root's model bone in model units:
    // the shot, along its x axis, its hole's edge from its y axis; whether it met a drawn surface, how far along it the
    // first lay and the cut began, in which part (-1: it cut nothing), by which rule (ruleOf); and the model's bones under
    // the hole as that game had them, its hole reaching so far around the shot and behind that surface, through that part
    // alone or every layer. When those are all of them, a bone that is not among them was not under a hole no larger.
    struct Word {
        btTransform shot = btTransform::getIdentity();
        float first = 0, depth = 0, reach = 0, behind = 0;
        int part = -1, rule = 0;
        bool met = false, all = true, firstPartOnly = false;
        bool ended = false;   // the body ended that game's cut, not its depth setting: a deeper one would have cut no more
        std::vector<std::pair<int, btTransform>> bones;
    };
    std::optional<Word> word;
    bool knows(int b) const { return b == 0 || (b > 0 && size_t(b) < bones.size() && size_t(b) < known.size() && known[size_t(b)]); }
};

// Which parts a shot may tear.
enum class Tearable : int { Clothing = 0, Every = 1, Listed = 2 };

struct Options {
    float radius = 1.f;        // the hole's radius at the surface, Source units
    float fray = .25f;         // 0-1: how ragged its edge is
    float fringe = .6f;        // darkened cloth around the hole, Source units beyond the radius
    float darkness = .4f;      // the fringe's albedo factor at the hole's edge
    float depth = 12.f;        // how far past the first tearable surface the shot cuts inner layers, for a character of a
                               // person's size (InstanceView::person); the body ends it sooner (HitResult::ends)
    float through = 8.f;       // how far behind the first drawn surface the first tearable one may lie (a bare arm in
                               // front of a shirt tears the shirt; a shot into a face leaves the back of the head alone)
    float length = 4096.f;     // the shot's length
    unsigned maskSize = 512;   // 512, 1024 or 2048 texels a side; a new mask is smaller where there is no room for it (InstanceDamage::apply)
    bool firstPartOnly = false; // only the part the cut starts in: no inner layers
    Tearable tearable = Tearable::Clothing;
    std::vector<unsigned> parts; // Tearable::Listed
    uint32_t seed = 0;         // the edge's pattern (0: a new one each shot)
    bool exhaustive = false;   // tests: every triangle, no chunk culling
};
// A number (0-32767) for what decides where a cut begins: which parts tear and how far behind the first surface. A game
// that goes by another rule than the one that painted a hit finds the hit's cut for itself.
int ruleOf(const Options&);

// A ray from origin along a unit direction. side: across it, where the ragged edge of its hole begins (zero: a direction
// of the world's). InstanceDamage takes one of the body's own, so the edge lies on the cloth as it did when the hole is
// painted again, whichever way the body has turned.
struct Ray { btVector3 origin{0, 0, 0}, direction{1, 0, 0}; float length = 4096.f; btVector3 side{0, 0, 0}; };

// The drawn mesh as the damage sees it, free of Instance (tests): vertices where they are drawn (Source units) with
// their current UVs; each part's first index and count; per triangle whether it is drawn (empty: all) and per part
// whether it is visible (empty: all).
struct Surface {
    std::span<const DrawVertex> vertices;
    std::span<const unsigned> indices;
    std::vector<std::pair<unsigned, unsigned>> parts;
    std::span<const uint8_t> drawnTriangles;
    std::vector<uint8_t> visibleParts;
    std::vector<uint8_t> tearableParts;
    std::vector<uint8_t> passableParts;   // per part: hair, which is neither clothing nor body: a cut goes on behind it (empty: none)
    size_t triangleCount() const { return indices.size() / 3; }
    int partOf(size_t triangle) const;
};

// A model's triangles in small chunks near each other at rest, each with its rest bounds and the bone that moves its
// first vertex most (the physical fingers' grouping, hands/system.cpp): posed with that bone's rest-to-world map,
// padded, a chunk's box holds its drawn triangles.
struct ChunkIndex {
    struct Chunk { btVector3 lo{0, 0, 0}, hi{0, 0, 0}; int bone = -1; uint32_t first = 0, count = 0; };
    std::vector<Chunk> chunks;
    std::vector<uint32_t> triangles;   // the chunks' triangles, each chunk's contiguous
    float pad = 0;                     // a hundredth of the model's size at rest: what morphs and blends move
    static ChunkIndex build(std::span<const btVector3> rest, std::span<const unsigned> indices, std::span<const int> dominantBone, size_t chunkSize = 64);
};
// A bone's rest-to-world map, 3x4 rows (a point's world position is map * (rest, 1)); false for no such bone.
using BoneMap = std::function<bool(int bone, float map[12])>;
// A chunk index under one pose: its chunks' boxes in the world, each made once however many searches a shot takes. The
// index outlives it.
class PosedChunks {
public:
    PosedChunks(const ChunkIndex&, BoneMap);
    const ChunkIndex& index;
    // A chunk's rest box grown by a fifth of its size (vertices blended with other bones near joints leave the bone's own
    // box a little) and by the model's small pad, through its bone's map; false without that map.
    bool box(size_t chunk, btVector3& lo, btVector3& hi);
private:
    struct Box { btVector3 lo{0, 0, 0}, hi{0, 0, 0}; bool made = false, posed = false; };
    BoneMap bones;
    std::map<int, std::pair<bool, std::array<float, 12>>> maps;
    std::vector<Box> boxes;
};

// One part's mask as a hit paints it: RGBA8, size x size, alpha the cloth left and colour its albedo factor; covered,
// when set (cover), marks the texels some triangle of the part maps to, so the brush also fills the gutters beside them.
struct MaskImage {
    unsigned size = 0;
    std::vector<uint8_t> pixels;
    std::vector<uint8_t> covered;   // in cells of coverStep texels a side, at most 512 cells: finer masks need no finer answer
    unsigned coverStep() const { return std::max(1u, size / 512u); }
    void reset(unsigned size);
};
struct Rect { unsigned x0 = 0, y0 = 0, x1 = 0, y1 = 0; bool empty() const { return x1 <= x0 || y1 <= y0; } };

// What one shot found and did. stamp: every texel the shot reached with the values it asked for, whether or not an
// earlier hole had already taken more, so the hole can be put into another mask without tracing the shot again.
struct Texel { uint32_t at = 0; uint8_t alpha = 255, shade = 255; };   // at: y * size + x
struct PartHit {
    unsigned part = 0, texels = 0;
    Rect rect;
    std::vector<uint32_t> triangles;
    std::vector<Texel> stamp;
    mesh::Stroke stroke;
};
struct HitResult {
    bool hit = false;
    float t = 0;                 // along the ray, to the first drawn surface of a visible part
    int part = -1, triangle = -1;
    btVector3 point{0, 0, 0};
    // The first drawn surface of a tearable part (the plan's "first tearable part the shot meets"): where the cut
    // starts. Hair or a bare arm in front does not stop it.
    bool tear = false;
    float tearT = 0;
    int tearPart = -1;
    // How far behind that the cut ends at the latest, because the body begins there; negative where the shot met none.
    float ends = -1;
    std::vector<PartHit> painted;
    unsigned chunksTested = 0, trianglesTested = 0, trianglesPainted = 0;
};

// The first drawn triangle of a visible part along the ray (both windings), and the first of a tearable one: the chunks
// whose posed boxes the ray passes (all chunks with options.exhaustive), then the triangles. The painted list stays
// empty.
HitResult firstHit(const Surface&, PosedChunks&, const Ray&, bool exhaustive = false);
HitResult firstHit(const Surface&, const ChunkIndex&, const BoneMap&, const Ray&, bool exhaustive = false);
// Paints a hit into the masks of the tearable parts within the shot's reach: every texel of a triangle near the shot
// takes its 3D point and is cut by its distance to the shot's line (the radius, with the fray), from the first tearable
// surface to the depth behind it or to where the body begins (HitResult::ends), at least the hole's own radius, so a curved
// sleeve's rim is whole; around the hole its
// albedo darkens over the fringe. Holes add up (the smaller alpha, the darker colour). masks(part) gives the part's image
// (made on first use). A triangle whose texels or corners lie within the shot's reach is listed in the part's damaged
// triangles. What it takes grows with the texels under the hole, not with how often a part repeats its texture: each texel
// is asked for once a shot, and past four million looked at only triangles are listed.
void paint(const Surface&, PosedChunks&, const Ray&, const Options&, HitResult& hit, const std::function<MaskImage&(unsigned part)>& masks, bool raster = false);
void paint(const Surface&, const ChunkIndex&, const BoneMap&, const Ray&, const Options&, HitResult& hit,
           const std::function<MaskImage&(unsigned part)>& masks);
// Marks the texels of an image that the part's triangles map to (MaskImage::covered). A part that repeats its texture past
// reason has covered all of it long before it ends, and is not followed to its last copy.
void cover(MaskImage&, const Surface&, unsigned part);
// How many of a mask's texels to a side one of its image's may stand for, 1 to 8: a belt buckle that fills its texture, or
// cloth that repeats it a hundred times, has far finer texels than a hole's edge needs, and a hole there would ask for
// millions of them. A cell stays within Fine units (half of it at 1024, a quarter at 2048) on all but a twentieth of the part's surface.
unsigned grainOf(const Surface&, unsigned part, unsigned size);
constexpr float Fine = .03f;

// The default rule for what tears (Tearable::Clothing): a part named for clothing or an accessory, or one not named
// for a body (in the languages characters' names come in). With words of both the last one names the part, but for a limb
// or a body in it, which is then what is clothed; remarks in brackets do not count. A skin-named part the physics moves is
// cloth.
bool tearableByDefault(std::string_view name, bool physicsMoved);
// Whether a part is named for hair.
bool namedHair(std::string_view name);

// What is drawn beneath a hole where the model has nothing (BodyShape), as this computer's player chose.
enum class Lining : int { Skin = 0, Dark = 1, None = 2 };
void setLining(Lining);
Lining lining();
// A model's own skin: a small patch of the texture of a part named for it, or for the face, in the colour most of that part
// has. The layer beneath a hole takes its colour there. part -1: the model names neither.
struct Skin {
    int part = -1;
    float u = 0, v = 0, du = 0, dv = 0;   // the patch's middle and half its sides
    std::array<uint8_t, 3> colour{};      // its colour, when its texture was read (measured)
    bool measured = false;
    btVector3 middle{0, 0, 0};            // of the model at rest, and what its length is to the patch's
    float scale = 0;
    // Where on the patch a point of the model at rest lies: the model is spread over it, so the layer has directions along
    // its texture as every surface needs, and all but one colour.
    std::array<float, 2> at(const btVector3& rest) const;
};
// Found on a worker thread; null until then. It asks for the work the first time.
std::shared_ptr<const Skin> skinOf(const std::shared_ptr<Model>&);
// Where the textures are (<hash>.png); without it the patch is chosen by the part's triangles alone.
void setTextureFolder(const fs::path&);
// The module closes: waits for the work prepare() and skinOf() began, which must not outlast this library.
void settle();
void forgetSkins();

// What the renderer needs (immutable, shared with draws on Source's render thread): per damaged part its mask and
// which of its triangles take it, with a revision of their own: it grows as triangles join and never returns, not for
// another record of the same character either, as the renderer keeps index lists and vertex buffers by it.
struct DrawState {
    struct Part {
        unsigned part = 0;
        uint64_t mask = 0;
        uint64_t revision = 0;
        std::shared_ptr<const std::vector<uint8_t>> triangles; // per triangle of the part: 1 when drawn with the mask
        // Per triangle of the part, what is drawn beneath it: 0 nothing, Skinned where the clothing is the body, Dark inside
        // something else that is closed (null: nothing beneath any). It changes with the revision.
        std::shared_ptr<const std::vector<uint8_t>> beneath;
        std::shared_ptr<const mesh::Geometry> geometry; // standalone only
    };
    static constexpr uint8_t Skinned = 1, Darkened = 2;
    std::vector<Part> parts;   // by part
    float inset = 0;           // how far beneath, Source units
    std::shared_ptr<const Seams> seams;   // the model's, so a layer does not open at a crease
    uint64_t dark = 0;         // a mask that darkens all it is drawn with, while something is Darkened
    const Part* find(unsigned part) const;
};

// An instance's damage: the masks in the runtime and their CPU copies, the damaged triangles.
class InstanceDamage {
public:
    explicit InstanceDamage(bool useMasks = maskApi().ready()) : raster(!useMasks) {}
    InstanceDamage(const InstanceDamage&) = delete;
    InstanceDamage& operator=(const InstanceDamage&) = delete;
    ~InstanceDamage();
    // Main thread. Clip the original faces or update the runtime's mask rectangles.
    // With an earlier hit, the shot is traced on the character as it
    // stood then; the ray, on the pose drawn now, is used only when that meets nothing or the view cannot be posed. A
    // shot that painted texels is remembered: "shot" in the result names it for rebuild().
    Json hit(Instance&, const Ray&, const Options&, const Earlier* earlier = nullptr);
    // The same on a view made by hand (tests).
    Json hit(const struct InstanceView&, const Ray&, const Options&, const Earlier* earlier = nullptr);
    // Main thread. Only the holes of the named shots stay (the oldest dropped past a limit): their texels are put into new
    // masks as they were painted, whatever the character has done since, uploaded and swapped in at once; the old masks
    // are retired, as draws already queued may still name them. The other shots are forgotten. Nothing changes when one of
    // the named was forgotten before ("forgotten" in the result).
    Json rebuild(const std::vector<uint64_t>& keep);
    // The first drawn surface's distance along the ray, or a negative number for none (picks the character a shot meets).
    static float probe(Instance&, const Ray&);
    // Destroys the retired masks older than RetireSeconds (all of them with all).
    void collect(bool all = false);
    size_t retiredMasks() const { return retired.size(); }
    void clear();
    std::shared_ptr<const DrawState> drawState() const { return state; }
    Json info(const std::vector<std::string>& partNames) const;
    size_t bytes() const;
private:
    struct Part {
        unsigned part = 0;
        uint32_t first = 0;              // its first triangle in the model
        uint64_t mask = 0;
        unsigned grain = 1;              // the mask's texels to a side of one of the image's
        MaskImage image;
        std::shared_ptr<std::vector<uint8_t>> triangles;
        std::vector<uint8_t> opens;      // per triangle: what it opens onto (Beneath), asked once it is damaged
        std::unique_ptr<mesh::Layer> layer;
        uint64_t revision = 0;
    };
    struct Retired { uint64_t mask = 0; std::chrono::steady_clock::time_point at; };
    // A shot that painted: per part the texels it asked for (in a mask of this size) and the triangles it damaged.
    struct Shot {
        struct Stamp {
            unsigned part = 0, size = 0;
            std::vector<Texel> texels;
            std::vector<uint32_t> triangles;
            mesh::Stroke stroke;
        };
        uint64_t id = 0;
        std::vector<Stamp> stamps;
        size_t bytes() const;
    };
    bool raster;
    std::weak_ptr<const Model> sourceModel;
    std::vector<Part> parts;
    std::vector<Retired> retired;
    std::vector<Shot> shots;           // oldest first
    size_t shotBytes = 0;
    uint64_t lastShot = 0;
    std::vector<uint8_t> shown;        // the visible parts when the triangles were last asked what they open onto
    float inset = 0;
    std::shared_ptr<const Seams> seams;
    std::shared_ptr<const uint64_t> darkness;   // the mask of DrawState::dark, one for all characters
    std::shared_ptr<const DrawState> state;
    void publish();
    void clip(const Surface&, HitResult&, std::string& failure);
    // Asks what the triangles a shot damaged open onto, those not asked before; all of every part again when other parts
    // are visible now.
    void look(const struct InstanceView&, const HitResult&);
    uint64_t remember(HitResult& hit);
    std::string upload(const Part&, const Rect&) const;
    // One shot's search and paint on the drawn mesh, or on the one a PosedTrace holds.
    Json apply(const struct InstanceView&, const Ray&, const Options&, class PosedTrace* posed);
};

// What a shot in an earlier pose needs of an instance beside its view: the carrier's bones where the drawn pose has them
// (world, Source units; bone 0 the root) and their parents, the model with its bones where they are now, which of them
// the carrier drives and which the hair and clothing physics moves, the instance's own pose, and model space's place in
// the world (axes * p * unit + origin). drive puts the model bones a carrier pose drives where it has them.
struct Posing {
    std::shared_ptr<const Model> model;
    std::vector<btTransform> carrier;
    std::vector<int> carrierParent, control;
    std::vector<uint8_t> swings;
    std::vector<btTransform> bones, manual;
    std::vector<float> weights;
    btMatrix3x3 axes = btMatrix3x3::getIdentity();
    btVector3 origin{0, 0, 0};
    float unit = 1.f;
    int root = -1;
    bool shifted = false;   // morphs, bone scales or soft bodies move some vertices beside their bones
    std::vector<float> scales;   // Instance::bonePost
    std::function<void(std::span<const btTransform> carrier, std::vector<btTransform>& pose)> drive;
    btVector3 world(const btVector3& p) const { return axes * p * unit + origin; }
};
// The surface, chunk index (cached per model) and bone map of an instance's published snapshot, and what keeps
// the surface's spans alive.
struct InstanceView {
    Surface surface;
    std::shared_ptr<const ChunkIndex> index;
    BoneMap bones;
    std::vector<std::string> partNames;
    std::vector<uint8_t> moved;          // per part: the hair and clothing physics moves most of it
    std::vector<uint8_t> clothing;       // per part: whether the default rule lets it tear
    std::shared_ptr<const Snapshot> snapshot;
    std::shared_ptr<const std::vector<DrawVertex>> vertices;   // Instance::readVertices, what surface.vertices names
    std::shared_ptr<const Model> model;
    std::shared_ptr<const RemixCutout> cut;
    std::shared_ptr<const Posing> posing;   // null: shots only on the pose drawn now
    std::shared_ptr<const BodyShape> body;  // the model at rest; null: every hole shows what is there
    std::shared_ptr<const Seams> seams;
    float person = 1;                       // one of a person's units (BodyShape) in Source units: 1 on an ordinary character
    float turned = 1;                       // -1 where drawing turns the order of a triangle's corners round
};
InstanceView view(Instance&, const Options*);
// A hit on a carrier bone (Earlier's bone, position, direction and back) as the pose drawn now has that bone. The game's
// own bones of this moment can be ahead of that pose: a character out of view is posed ten times a second, one posed over
// the network shown a moment behind. `otherwise` where the carrier has shown no pose yet.
Ray drawnShot(const Instance&, const Earlier&, const Ray& otherwise);
// Null for an instance without a Source carrier's presented pose.
std::shared_ptr<const Posing> posing(Instance&);
// Reads the word on an earlier hit as a hit's result gives it ("cloth"), rows of eight whole numbers: the shot
// (ClothShot), its cut (ClothCut: how far the first surface and the cut lie, the part, the rule, 1 when it met a surface
// plus 2 when every bone is listed plus 4 when only that part was cut, how far the hole reaches around and behind), then
// each bone; the shot and a bone by its index, its place beside the root and its turn (a quaternion, 32767 a whole).
// Lengths are 256 a model unit. An empty list says nothing. Throws on anything else.
constexpr int ClothShot = 65535, ClothCut = 65534;
void readCloth(const Json&, Earlier&);

// A character as it stood when an earlier hit struck, placed by its carrier's root now: the hit's shot, the bone maps for
// the chunk boxes, and a surface whose vertices are skinned to that pose where a search is about to look (reach). The
// model bones the carrier drives, and those that follow them, stand as the server had them. The bones the painting game's
// word names, and the shot, are where that game had them, and by the same rule of what tears its cut begins where that
// game found it (told, met): the line that finds it can pass the edge of the cloth or a fold by a hair's breadth when it
// is traced again. Triangles on bones not among all those under the hole were not cut then and are left out, so such a word
// needs no pose. A hit without that word, one by another rule, bones a list has no room for and a hole that reaches further
// than the painting game's did: the bones the hair and clothing physics moves, which the server never sees, then take one
// of the two shapes known, the one they have now or the one they have at rest, whichever hung under a gravity nearer to the
// hit's in the frame of the bone they hang from. Without a pose such a hit cuts only what its word names.
class PosedTrace {
public:
    Ray ray;
    Surface surface;
    std::optional<PosedChunks> chunks;
    size_t skinned = 0, resting = 0;     // vertices skinned; physics bones put at rest
    PosedTrace();
    ~PosedTrace();
    PosedTrace(const PosedTrace&) = delete;
    PosedTrace& operator=(const PosedTrace&) = delete;
    // False when the view cannot be posed, the pose does not hold the hit's bone, or there is neither a pose nor a word that
    // names what the shot met. The view outlives the trace.
    bool pose(const InstanceView&, const Earlier&, const Options&);
    // Whether the painting game's word says what the shot met by these options' rule, and what that was.
    bool told() const { return answered; }
    const HitResult& met() const { return answer; }
    // Stands the vertices of every triangle a search along the ray, grown by `grow`, may look at.
    void reach(const Ray&, float grow, bool exhaustive);
    const std::vector<DrawVertex>& stood() const { return vertices; }
private:
    const InstanceView* view = nullptr;
    bool answered = false;
    HitResult answer;
    std::vector<DrawVertex> vertices;
    std::vector<uint8_t> done, drawn, loose;   // per vertex; per triangle; per model bone: not under the hole
    std::vector<btTransform> before, after;    // each model bone's skinning transform now and then
};
// The parts a shot may tear, by the options' rule (Surface::tearableParts).
void setTearable(InstanceView&, const Options&);
// Starts building a model's chunk index on a worker thread, so its first shot does not wait for it.
void prepare(const std::shared_ptr<Model>&);
// How long a retired mask is kept before it is destroyed: longer than the frames a queued draw may lag.
constexpr double RetireSeconds = .5;

// The rows of a hit's word at most: its shot, its cut and the bones that move most of the hole.
constexpr size_t MaxClothPerHit = 126;
// Limits: parts with a mask per instance, and their CPU copies' bytes.
constexpr size_t MaxPartsPerInstance = 48;
constexpr size_t MaxBytesPerInstance = size_t(160) << 20;
// Shots remembered per instance, and their texels' bytes: past either, the oldest are forgotten (their holes stay, and
// rebuild() leaves the masks alone while it is asked for one of them).
constexpr size_t MaxShotsPerInstance = 1024;
constexpr size_t MaxShotBytesPerInstance = size_t(24) << 20;

} // namespace mmd::damage
