// Bullet damage on imported characters (native/damage.cpp, GitHub issue 41 of the RTX package): the hit search on the
// chunk index, the per-texel brush, the gutters beside UV islands, the masks' uploads and the damaged-triangle sets, on
// made-up meshes only (a plane, a two-layer sleeve, mirrored UVs, a buckle that fills its texture, cloth that repeats it, a
// moving bone, a UV seam, a skinned body shot standing and painted lying down), with a stand-in for RTX Remix's mask exports. A plain main(): every failed check is printed, and the exit code is 0 only when all pass.
#include "damage.hpp"
#include "rig.hpp"
#include "secondary.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <numeric>
#include <set>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace mmd;
using namespace mmd::damage;

namespace {
int failures = 0;
long long checks = 0;
void report(bool ok, const char* what, const char* file, int line) {
    ++checks;
    if (ok) return;
    ++failures;
    std::printf("FAIL %s:%d: %s\n", file, line, what);
    std::fflush(stdout);
}
#define CHECK(...) report(static_cast<bool>(__VA_ARGS__), #__VA_ARGS__, __FILE__, __LINE__)

constexpr float Pi = 3.14159265f;
using UV = std::pair<float, float>;

// A made-up character: drawn vertices (Source units, current UVs), their rest positions and bones, parts as index ranges.
struct Mesh {
    std::vector<DrawVertex> vertices;
    std::vector<btVector3> rest;
    std::vector<int> bone;
    std::vector<unsigned> indices;
    std::vector<std::pair<unsigned, unsigned>> parts;
    std::vector<std::string> names;
    // A grid of nx by ny quads over pos(s, t) with uv(s, t), s and t in [0, 1]: a new part, or more of the last one.
    // posed maps a rest position to where it is drawn.
    template <typename P, typename U, typename Q>
    void posedGrid(const std::string& name, int nx, int ny, P pos, U uv, Q posed, int boneIndex = 0, bool samePart = false) {
        const unsigned base = unsigned(vertices.size()), first = unsigned(indices.size());
        for (int j = 0; j <= ny; ++j)
            for (int i = 0; i <= nx; ++i) {
                const float s = float(i) / float(nx), t = float(j) / float(ny);
                const btVector3 r = pos(s, t), p = posed(r);
                const UV w = uv(s, t);
                DrawVertex d;
                d.x = p.x(); d.y = p.y(); d.z = p.z(); d.u = w.first; d.v = w.second;
                vertices.push_back(d);
                rest.push_back(r);
                bone.push_back(boneIndex);
            }
        for (int j = 0; j < ny; ++j)
            for (int i = 0; i < nx; ++i) {
                const unsigned a = base + unsigned(j * (nx + 1) + i), b = a + 1, c = a + unsigned(nx + 1), d = c + 1;
                indices.insert(indices.end(), {a, b, d, a, d, c});
            }
        if (samePart && !parts.empty()) parts.back().second += unsigned(indices.size()) - first;
        else { parts.push_back({first, unsigned(indices.size()) - first}); names.push_back(name); }
    }
    template <typename P, typename U>
    void grid(const std::string& name, int nx, int ny, P pos, U uv, int boneIndex = 0, bool samePart = false) {
        posedGrid(name, nx, ny, pos, uv, [](const btVector3& r) { return r; }, boneIndex, samePart);
    }
    Surface surface() const {
        Surface s;
        s.vertices = vertices;
        s.indices = indices;
        s.parts = parts;
        return s;
    }
    ChunkIndex index() const { return ChunkIndex::build(rest, indices, bone); }
    unsigned triangles() const { return unsigned(indices.size() / 3); }
};

BoneMap identity() {
    return [](int, float m[12]) {
        const float id[12] = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0};
        std::memcpy(m, id, sizeof id);
        return true;
    };
}

Ray ray(btVector3 origin, btVector3 direction, float length = 4096.f) {
    return Ray{origin, direction / direction.length(), length};
}

const uint8_t* texelAt(const MaskImage& image, float u, float v) {
    const long long size = image.size;
    long long x = (long long)std::floor(u * float(size)), y = (long long)std::floor(v * float(size));
    x = ((x % size) + size) % size;
    y = ((y % size) + size) % size;
    return &image.pixels[(size_t(y) * size_t(size) + size_t(x)) * 4];
}
uint8_t alphaAt(const MaskImage& image, float u, float v) { return texelAt(image, u, v)[3]; }
uint8_t shadeAt(const MaskImage& image, float u, float v) { return texelAt(image, u, v)[0]; }

// Masks made on request, each with its coverage, as InstanceDamage makes them.
struct Masks {
    const Surface& surface;
    unsigned size = 512;
    std::map<unsigned, MaskImage> images;
    std::set<unsigned> asked;
    MaskImage& operator()(unsigned part) {
        asked.insert(part);
        auto [it, fresh] = images.try_emplace(part);
        if (fresh) { it->second.reset(size); cover(it->second, surface, part); }
        return it->second;
    }
    std::function<MaskImage&(unsigned)> fn() { return [this](unsigned part) -> MaskImage& { return (*this)(part); }; }
};

Options roundHole(float radius = 1.f) {
    Options o;
    o.radius = radius;
    o.fray = 0;
    o.fringe = .5f;
    o.darkness = .4f;
    o.depth = 2;
    o.seed = 7;
    return o;
}

// The plane x = 10, y and z from -10 to 10, facing the origin. Its UVs are stretched: u spans its 20 units along y, v
// only half the texture along z, so a texel is twice as tall on the cloth as it is wide.
void plane(Mesh& m, int n = 20, const std::string& name = "shirt") {
    m.grid(name, n, n, [](float s, float t) { return btVector3(10, -10 + 20 * s, -10 + 20 * t); },
           [](float s, float t) { return UV{s, .5f * t}; });
}
UV planeUV(float y, float z) { return {(y + 10) / 20, .5f * (z + 10) / 20}; }

void testPlane() {
    Mesh m;
    plane(m);
    Surface s = m.surface();
    ChunkIndex index = m.index();
    CHECK(!index.chunks.empty());
    size_t listed = 0;
    for (auto& c : index.chunks) listed += c.count;
    CHECK(listed == m.triangles());

    // A shot from the origin side meets the plane at x = 10.
    HitResult h = firstHit(s, index, identity(), ray({0, 1.3f, 2.7f}, {1, 0, 0}));
    CHECK(h.hit);
    CHECK(std::abs(h.t - 10) < 1e-3f);
    CHECK(h.part == 0);
    CHECK(h.tear && h.tearPart == 0 && std::abs(h.tearT - 10) < 1e-3f);
    CHECK((h.point - btVector3(10, 1.3f, 2.7f)).length() < 1e-3f);
    // From behind (both windings), beside it, and too short.
    CHECK(firstHit(s, index, identity(), ray({20, 0, 0}, {-1, 0, 0})).hit);
    CHECK(!firstHit(s, index, identity(), ray({0, 50, 0}, {1, 0, 0})).hit);
    CHECK(!firstHit(s, index, identity(), ray({0, 0, 0}, {1, 0, 0}, 5)).hit);

    Masks masks{s};
    paint(s, index, identity(), ray({0, 1.3f, 2.7f}, {1, 0, 0}), roundHole(), h, masks.fn());
    CHECK(h.painted.size() == 1);
    if (h.painted.size() != 1) return;
    const MaskImage& image = masks.images.at(0);
    auto [hu, hv] = planeUV(1.3f, 2.7f);
    CHECK(alphaAt(image, hu, hv) == 0);
    // Round on the cloth although its texels are not square: cut at 0.7 units along y and along z, whole at 1.4.
    const std::pair<float, float> cut[] = {{.7f, 0.f}, {-.7f, 0.f}, {0.f, .7f}, {0.f, -.7f}};
    const std::pair<float, float> whole[] = {{1.4f, 0.f}, {-1.4f, 0.f}, {0.f, 1.4f}, {0.f, -1.4f}};
    for (auto [dy, dz] : cut) {
        auto [u, v] = planeUV(1.3f + dy, 2.7f + dz);
        CHECK(alphaAt(image, u, v) < 128);
    }
    for (auto [dy, dz] : whole) {
        auto [u, v] = planeUV(1.3f + dy, 2.7f + dz);
        CHECK(alphaAt(image, u, v) == 255);
    }
    // The fringe darkens the cloth beside the hole, less with distance, and not beyond it.
    {
        auto [u1, v1] = planeUV(1.3f + 1.15f, 2.7f);
        auto [u2, v2] = planeUV(1.3f + 1.35f, 2.7f);
        auto [u3, v3] = planeUV(1.3f + 1.7f, 2.7f);
        CHECK(shadeAt(image, u1, v1) < shadeAt(image, u2, v2));
        CHECK(shadeAt(image, u2, v2) < 255);
        CHECK(shadeAt(image, u1, v1) >= uint8_t(.4f * 255) - 1);
        CHECK(shadeAt(image, u3, v3) == 255);
    }
    // The rectangle holds every changed texel and is tight.
    const Rect r = h.painted[0].rect;
    CHECK(!r.empty());
    bool outside = false, top = false, bottom = false, left = false, right = false;
    unsigned changed = 0;
    for (unsigned y = 0; y < image.size; ++y)
        for (unsigned x = 0; x < image.size; ++x) {
            const uint8_t* t = &image.pixels[(size_t(y) * image.size + x) * 4];
            if (t[0] == 255 && t[1] == 255 && t[2] == 255 && t[3] == 255) continue;
            changed++;
            if (x < r.x0 || x >= r.x1 || y < r.y0 || y >= r.y1) outside = true;
            top |= y == r.y0; bottom |= y + 1 == r.y1; left |= x == r.x0; right |= x + 1 == r.x1;
        }
    CHECK(!outside);
    CHECK(top && bottom && left && right);
    // Each texel counts, and is kept, once, though two triangles share the one on their edge.
    CHECK(h.painted[0].texels == changed && h.painted[0].stamp.size() == changed);
    CHECK(r.x1 - r.x0 < 128 && r.y1 - r.y0 < 128);
    // The triangles the shot touched are damaged, a far corner's are not.
    const auto& touched = h.painted[0].triangles;
    CHECK(!touched.empty());
    CHECK(std::find(touched.begin(), touched.end(), uint32_t(h.triangle)) != touched.end());
    CHECK(std::find(touched.begin(), touched.end(), 0u) == touched.end());
    CHECK(touched.size() < m.triangles() / 8);
    // A second shot on the same spot changes nothing more.
    HitResult again = firstHit(s, index, identity(), ray({0, 1.3f, 2.7f}, {1, 0, 0}));
    paint(s, index, identity(), ray({0, 1.3f, 2.7f}, {1, 0, 0}), roundHole(), again, masks.fn());
    CHECK(again.painted.size() == 1 && again.painted[0].texels == 0 && again.painted[0].rect.empty());
    CHECK(again.painted.size() == 1 && !again.painted[0].triangles.empty());
}

// A sleeve (r = 3, cloth) over an arm (r = 2.6, skin) along z, 12 units long; u goes round, v along.
void sleeve(Mesh& m) {
    auto cylinder = [](float r) { return [r](float s, float t) { const float a = 2 * Pi * s; return btVector3(r * std::cos(a), r * std::sin(a), -6 + 12 * t); }; };
    auto uv = [](float s, float t) { return UV{s, t}; };
    m.grid("Sleeve", 48, 12, cylinder(3), uv);
    m.grid("arm skin", 48, 12, cylinder(2.6f), uv);
}
UV cylinderUV(float angle, float z) {
    float s = angle / (2 * Pi);
    s -= std::floor(s);
    return {s, (z + 6) / 12};
}

void testSleeve() {
    Mesh m;
    sleeve(m);
    Surface s = m.surface();
    ChunkIndex index = m.index();
    // The default rule: the sleeve tears, the arm is skin.
    s.tearableParts = {uint8_t(tearableByDefault(m.names[0], false)), uint8_t(tearableByDefault(m.names[1], false))};
    CHECK(s.tearableParts[0] == 1 && s.tearableParts[1] == 0);
    const Ray shot = ray({-20, .4f, .3f}, {1, 0, 0});
    HitResult h = firstHit(s, index, identity(), shot);
    CHECK(h.hit && h.part == 0 && h.tear && h.tearPart == 0);
    CHECK(std::abs(h.t - 17.03f) < .05f);
    Masks masks{s};
    paint(s, index, identity(), shot, roundHole(), h, masks.fn());
    CHECK(masks.asked.count(1) == 0);  // the arm is never painted
    CHECK(masks.images.count(0) == 1);
    if (!masks.images.count(0)) return;
    const MaskImage& cloth = masks.images.at(0);
    auto [fu, fv] = cylinderUV(Pi - std::asin(.4f / 3), .3f);
    CHECK(alphaAt(cloth, fu, fv) == 0);
    // The far side of the sleeve, 6 units behind, keeps its cloth: the cut ends at the depth behind the first layer.
    auto [bu, bv] = cylinderUV(std::asin(.4f / 3), .3f);
    CHECK(alphaAt(cloth, bu, bv) == 255);
    for (const auto& p : h.painted) for (uint32_t t : p.triangles) CHECK(s.partOf(t) == 0);

    // Every part tearing: the arm under the sleeve, 0.4 units in, is cut too; its far side is not.
    Surface every = m.surface();
    every.tearableParts = {1, 1};
    HitResult e = firstHit(every, index, identity(), shot);
    Masks all{every};
    paint(every, index, identity(), shot, roundHole(), e, all.fn());
    CHECK(all.images.count(0) == 1 && all.images.count(1) == 1);
    if (all.images.count(1)) {
        auto [iu, iv] = cylinderUV(Pi - std::asin(.4f / 2.6f), .3f);
        CHECK(alphaAt(all.images.at(1), iu, iv) == 0);
        auto [ju, jv] = cylinderUV(std::asin(.4f / 2.6f), .3f);
        CHECK(alphaAt(all.images.at(1), ju, jv) == 255);
    }

    // With inner layers left whole, only the part the cut starts in is painted.
    HitResult f = firstHit(every, index, identity(), shot);
    Masks first{every};
    Options outer = roundHole();
    outer.firstPartOnly = true;
    paint(every, index, identity(), shot, outer, f, first.fn());
    CHECK(first.images.count(0) == 1 && first.asked.count(1) == 0);

    // A bare arm in front does not stop the shot: the shirt behind it tears where the line meets it.
    Mesh front;
    front.grid("skin", 4, 4, [](float s, float t) { return btVector3(9, -2 + 4 * s, -2 + 4 * t); }, [](float s, float t) { return UV{s, t}; });
    plane(front, 20, "shirt");
    Surface fs = front.surface();
    fs.tearableParts = {uint8_t(tearableByDefault("skin", false)), uint8_t(tearableByDefault("shirt", false))};
    ChunkIndex fi = front.index();
    const Ray through = ray({0, .5f, .5f}, {1, 0, 0});
    HitResult fh = firstHit(fs, fi, identity(), through);
    CHECK(fh.hit && fh.part == 0 && std::abs(fh.t - 9) < 1e-3f);
    CHECK(fh.tear && fh.tearPart == 1 && std::abs(fh.tearT - 10) < 1e-3f);
    Masks fm{fs};
    paint(fs, fi, identity(), through, roundHole(), fh, fm.fn());
    CHECK(fm.images.count(1) == 1 && fm.asked.count(0) == 0);
    if (fm.images.count(1)) {
        auto [u, v] = planeUV(.5f, .5f);
        CHECK(alphaAt(fm.images.at(1), u, v) == 0);
    }
    // ...but only within its reach through: a shirt 1 unit behind the arm is past a reach of half a unit.
    Options shallow = roundHole();
    shallow.through = .5f;
    HitResult sh = firstHit(fs, fi, identity(), through);
    Masks sm{fs};
    paint(fs, fi, identity(), through, shallow, sh, sm.fn());
    CHECK(sm.asked.empty() && sh.painted.empty());
}

// Two patches of one part side by side on the cloth (y from 2 to 10 and from -2 to -10), mapped mirrored onto the same
// texels, as many characters map their two sleeves.
void mirrored(Mesh& m) {
    auto uv = [](float s, float t) { return UV{s, t}; };
    m.grid("sleeves", 16, 16, [](float s, float t) { return btVector3(10, 2 + 8 * s, -4 + 8 * t); }, uv);
    m.grid("sleeves", 16, 16, [](float s, float t) { return btVector3(10, -2 - 8 * s, -4 + 8 * t); }, uv, 0, true);
}

// The stand-in for the runtime's exports: masks as byte arrays, every call counted.
struct Fake {
    uint64_t next = 100;
    std::map<uint64_t, std::vector<uint8_t>> masks;
    std::map<uint64_t, uint32_t> sizes;
    int creates = 0, updates = 0, destroys = 0, sets = 0;
    bool failCreate = false, huge = true;   // huge: a renderer that knows masks of 2048
    size_t room = ~size_t(0);               // for the texels of all masks, bytes
    std::vector<std::array<uint32_t, 4>> rects;
} fake;
int fakeCreate(uint32_t size, const void* pixels, uint32_t pitch, uint64_t* out) {
    *out = 0;
    if (fake.failCreate) return RTXMASK_E_LIMIT;
    if (size != RTXMASK_SIZE_SMALL && size != RTXMASK_SIZE_LARGE && (size != RTXMASK_SIZE_HUGE || !fake.huge)) return RTXMASK_E_ARGUMENT;
    size_t held = size_t(size) * size * 4;
    for (const auto& [handle, pixels_] : fake.masks) held += pixels_.size();
    if (held > fake.room) return RTXMASK_E_LIMIT;
    *out = ++fake.next;
    auto& mask = fake.masks[*out];
    mask.assign(size_t(size) * size * 4, 255);
    if (pixels) for (uint32_t row = 0; row < size; ++row)
        std::memcpy(&mask[size_t(row) * size * 4], static_cast<const uint8_t*>(pixels) + size_t(row) * (pitch ? pitch : size * 4), size_t(size) * 4);
    fake.sizes[*out] = size;
    fake.creates++;
    return RTXMASK_OK;
}
int fakeUpdate(uint64_t handle, uint32_t x, uint32_t y, uint32_t w, uint32_t h, const void* pixels, uint32_t pitch) {
    auto it = fake.masks.find(handle);
    if (it == fake.masks.end()) return RTXMASK_E_NOT_FOUND;
    const uint32_t size = fake.sizes[handle];
    if (!w || !h || x + w > size || y + h > size || pitch < w * 4) return RTXMASK_E_ARGUMENT;
    for (uint32_t r = 0; r < h; ++r)
        std::memcpy(&it->second[(size_t(y + r) * size + x) * 4], static_cast<const uint8_t*>(pixels) + size_t(r) * pitch, size_t(w) * 4);
    fake.updates++;
    fake.rects.push_back({x, y, w, h});
    return RTXMASK_OK;
}
int fakeDestroy(uint64_t handle) {
    if (!fake.masks.erase(handle)) return RTXMASK_E_NOT_FOUND;
    fake.destroys++;
    return RTXMASK_OK;
}
int fakeSet(uint64_t) { fake.sets++; return RTXMASK_OK; }
uint32_t fakeVersion() { return RTXMASK_API_VERSION; }
const MaskApi fakeApi{fakeVersion, fakeCreate, fakeUpdate, fakeDestroy, fakeSet, nullptr};

uint8_t fakeAlpha(uint64_t handle, float u, float v) {
    const uint32_t size = fake.sizes[handle];
    long long x = (long long)std::floor(u * float(size)), y = (long long)std::floor(v * float(size));
    x = ((x % size) + size) % size;
    y = ((y % size) + size) % size;
    return fake.masks[handle][(size_t(y) * size + size_t(x)) * 4 + 3];
}

InstanceView viewOf(const Mesh& m, const ChunkIndex& index) {
    InstanceView v;
    v.surface = m.surface();
    v.surface.tearableParts.assign(m.parts.size(), 1);
    v.index = std::make_shared<const ChunkIndex>(index);
    v.bones = identity();
    v.partNames = m.names;
    return v;
}

void testMirrored() {
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    mirrored(m);
    const unsigned leftTriangles = 16 * 16 * 2;
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    InstanceDamage d;
    Json r = d.hit(v, ray({0, 6, 0}, {1, 0, 0}), roundHole());
    CHECK(r.value("hit", false));
    CHECK(fake.creates == 1 && fake.updates == 1);
    auto state = d.drawState();
    CHECK(state && state->parts.size() == 1);
    if (!state || state->parts.size() != 1) { overrideMaskApi(nullptr); return; }
    const auto& part = state->parts[0];
    CHECK(part.part == 0 && part.mask == fake.next && part.revision > 0);
    CHECK(part.triangles && part.triangles->size() == m.triangles());
    // Only the left patch's triangles are damaged; the right one shares the cut texels and is drawn without the mask.
    unsigned left = 0, right = 0;
    for (unsigned t = 0; t < part.triangles->size(); ++t)
        if ((*part.triangles)[t]) (t < leftTriangles ? left : right)++;
    CHECK(left > 0 && right == 0);
    CHECK(fakeAlpha(part.mask, .5f, .5f) == 0);
    // The upload is the touched rectangle, not the mask.
    CHECK(fake.rects.size() == 1 && fake.rects[0][2] < 256 && fake.rects[0][3] < 256);

    // A shot on the right patch elsewhere: no new mask, a new revision, the right triangles near it join, and the left
    // patch's triangles over that spot's texels stay undamaged.
    const uint64_t firstRevision = part.revision;
    const auto firstList = part.triangles;
    Json r2 = d.hit(v, ray({0, -4, 2}, {1, 0, 0}), roundHole());
    CHECK(r2.value("hit", false));
    auto state2 = d.drawState();
    CHECK(fake.creates == 1 && fake.updates == 2);
    CHECK(state2 && state2 != state && state2->parts.size() == 1);
    if (!state2 || state2->parts.size() != 1) { overrideMaskApi(nullptr); return; }
    const auto& part2 = state2->parts[0];
    CHECK(part2.revision > firstRevision);
    CHECK(part2.triangles != firstList);
    unsigned right2 = 0, leftKept = 0;
    for (unsigned t = 0; t < part2.triangles->size(); ++t) {
        if (!(*part2.triangles)[t]) continue;
        if (t >= leftTriangles) right2++;
        else leftKept += (*firstList)[t] ? 1 : 0;
    }
    CHECK(right2 > 0 && leftKept == left);
    unsigned leftNow = 0;
    for (unsigned t = 0; t < leftTriangles; ++t) leftNow += (*part2.triangles)[t];
    CHECK(leftNow == left);
    // The earlier list is unchanged: a queued draw still holds it.
    unsigned firstCount = 0;
    for (auto f : *firstList) firstCount += f;
    CHECK(firstCount == left);
    // A miss changes nothing.
    Json miss = d.hit(v, ray({0, 50, 0}, {1, 0, 0}), roundHole());
    CHECK(!miss.value("hit", true));
    CHECK(d.drawState() == state2);
    Json info = d.info(m.names);
    CHECK(info["parts"].size() == 1 && info["parts"][0]["name"] == "sleeves");
    // Clearing frees the mask.
    d.clear();
    CHECK(fake.destroys == 1 && !d.drawState() && fake.masks.empty());

    // A mask the runtime refuses is reported, and nothing is drawn with it.
    fake.failCreate = true;
    InstanceDamage refused;
    Json bad = refused.hit(v, ray({0, 6, 0}, {1, 0, 0}), roundHole());
    CHECK(bad.contains("error"));
    CHECK(!refused.drawState());
    fake.failCreate = false;
    // An instance's masks go with it.
    {
        InstanceDamage scoped;
        scoped.hit(v, ray({0, 6, 0}, {1, 0, 0}), roundHole());
        CHECK(fake.masks.size() == 1);
    }
    CHECK(fake.masks.empty());
    // The standalone renderer opens the mesh without any runtime mask.
    const MaskApi none{};
    overrideMaskApi(&none);
    InstanceDamage standalone;
    const auto shot=standalone.hit(v,ray({0,6,0},{1,0,0}),roundHole());
    CHECK(shot.contains("shot") && shot.at("renderer")=="mesh");
    const auto piece=standalone.drawState()->find(0);
    CHECK(piece && piece->mask==0 && piece->geometry && !piece->geometry->open.empty());
    if (piece && piece->geometry)
        for (auto t : piece->geometry->affected) CHECK(t < 16*16*2); // UV-mirrored sleeve stays intact
    overrideMaskApi(nullptr);
}

// Sum the missing area using the very triangles the raster renderer consumes.
// A dark spot painted on intact cloth, a missing whole face, overlapping pieces
// or a reversed fan winding all fail these checks.
double missing(const Mesh& m, const DrawState::Part& p) {
    CHECK(p.geometry && !p.mask);
    if (!p.geometry) return 0;
    std::vector<double> covered(m.triangles());
    for (const auto& band:p.geometry->cloth) for (const auto& tri:band) {
        const auto& [a,b,c]=tri.corners;
        for (auto w:tri.corners) CHECK(w.b>=-1e-6 && w.c>=-1e-6 && w.b+w.c<=1.000001f);
        const double ratio=double(b.b-a.b)*(c.c-a.c)-double(b.c-a.c)*(c.b-a.b);
        CHECK(ratio>=-1e-8);
        covered.at(tri.id)+=ratio;
    }
    double area=0;
    for (const auto t:p.geometry->affected) {
        CHECK(covered.at(t)<=1.00001);
        const auto first=m.parts[p.part].first/3;
        CHECK(p.triangles->at(t-first)==1);
        const auto* ids=m.indices.data()+3*t;
        const auto a=m.rest[ids[0]],b=m.rest[ids[1]],c=m.rest[ids[2]];
        area+=(1.-covered[t])*.5*(b-a).cross(c-a).length();
    }
    return area;
}
void testMeshHoles() {
    const auto shot=ray({0,2,3},{1,0,0});
    // A hole wholly inside one large triangle, crossing a diagonal, and across many
    // small faces. Identical, degenerate UVs must not erase an unrelated face.
    for (int steps : {1,2,16,64}) for (unsigned detail:{512u,1024u,2048u}) {
        Mesh m;
        plane(m,steps);
        for (auto& v:m.vertices) v.u=v.v=0;
        auto view=viewOf(m,m.index());
        InstanceDamage d(false);
        auto options=roundHole();
        options.maskSize=detail;
        auto hit=d.hit(view,shot,options);
        CHECK(!hit.contains("error") && hit.contains("shot"));
        auto original=d.drawState();
        if (!original || !original->find(0)) { CHECK(false); continue; }
        const auto& part=*original->find(0);
        const double area=missing(m,part);
        CHECK(std::abs(area-Pi)<.03);
        CHECK(!part.geometry->cloth[0].empty() && !part.geometry->cloth[4].empty());
        // The next shot reuses some of the same faces. The queued draw must keep the old cut.
        auto second=d.hit(view,ray({0,3,3},{1,0,0}),options);
        InstanceDamage alone(false);
        alone.hit(view,ray({0,3,3},{1,0,0}),options);
        const auto expected=missing(m,*alone.drawState()->find(0));
        CHECK(second.contains("shot"));
        const auto both=d.drawState();
        CHECK(both->find(0)->revision!=part.revision);
        CHECK(std::abs(missing(m,*both->find(0))-(4*Pi/3+std::sqrt(.75)))<.05);
        CHECK(missing(m,part)==area);
        // Retention must restore the overlap to the surviving shot, without the old pose.
        for (auto& v:m.vertices) { v.x+=20; v.u+=.25f; }
        auto result=d.rebuild({second.at("shot").get<uint64_t>()});
        CHECK(result.at("errors").empty() && d.retiredMasks()==0);
        const double restored=missing(m,*d.drawState()->find(0));
        CHECK(std::abs(restored-expected)<.00001);
        CHECK(std::abs(restored-area)<.001);
        CHECK(d.rebuild({})["errors"].empty());
        CHECK(!d.drawState() && d.bytes()==0 && d.retiredMasks()==0);
        CHECK(missing(m,part)==area);
    }
    DrawVertex a,b,c;
    a.x=12; b.x=14; c.x=16; a.u=.125f; b.u=.25f; c.u=.5f;
    const auto corner=interpolate(a,b,c,{.25f,.5f});
    CHECK(corner.x==14.5f && corner.u==.34375f);
    Mesh m;plane(m,12);
    auto view=viewOf(m,m.index());
    view.surface.tearableParts[0]=0;
    InstanceDamage d(false);
    CHECK(!d.hit(view,shot,roundHole()).contains("shot") && !d.drawState());
    view.surface.tearableParts[0]=1;
    auto frayed=roundHole();
    frayed.fray=.8f;
    CHECK(d.hit(view,shot,frayed).contains("shot"));
    auto first=missing(m,*d.drawState()->find(0));
    CHECK(first>Pi && first<4);
    d.clear();
    CHECK(d.hit(view,shot,frayed).contains("shot"));
    CHECK(missing(m,*d.drawState()->find(0))==first);
    // Burst on a single coarse face, then drop the oldest overlapping hits.
    Mesh flat;plane(flat,1);
    auto large=viewOf(flat,flat.index());
    InstanceDamage burst(false);
    std::vector<uint64_t> recent;
    for (unsigned i=0;i<64;++i) {
        auto o=roundHole(.8f); o.fray=.35f; o.seed=17+i;
        auto r=burst.hit(large,ray({0,3.f+.05f*i,-2},{1,0,0}),o);
        if (r.contains("error")) { std::printf("burst reached a limit on shot %u\n",i); CHECK(false); break; }
        if (i>=56 && r.contains("shot")) recent.push_back(r["shot"].get<uint64_t>());
    }
    CHECK(recent.size()==8);
    CHECK(burst.rebuild(recent)["errors"].empty());
    if (auto state=burst.drawState()) CHECK(missing(flat,*state->find(0))>1.9);
}

void testGrazingAndLimits() {
    auto brush=std::make_shared<mesh::Brush>();
    brush->start=0;brush->end=2;brush->reach=1;brush->core=.99f;
    for (int i=0;i<32;++i) {
        const float angle=2*Pi*i/32;
        brush->ring.push_back({std::cos(angle),i==16?0.f:std::sin(angle),1});
    }
    brush->ring.push_back(brush->ring.front());
    // The shot is exactly parallel to this face. Its projection is a line,
    // crossing both sides of the hole, between the second corner's weights
    // .25 and .75. No inverse exists. Half the area must remain.
    mesh::Stroke grazing;
    grazing.brush=brush;
    grazing.faces.push_back({0,{mesh::Axis{-2,0,.2f},mesh::Axis{2,0,.2f},mesh::Axis{-2,0,1.8f}}});
    mesh::Budget b;
    mesh::Layer layer;
    CHECK(mesh::cut(layer,grazing,b).at(0));
    double kept=0;
    for (const auto& piece:layer.faces.at(0).pieces) {
        const auto& [a,p,q]=piece.corners;
        kept+=(p.b-a.b)*(q.c-a.c)-(p.c-a.c)*(q.b-a.b);
    }
    CHECK(std::abs(kept-.5)<1e-5);
    // Beyond the end of the ray the same projected outline cuts nothing.
    auto earlier=grazing;
    for (auto& p:earlier.faces[0].corners) p.along+=3;
    CHECK(!mesh::cut(layer,earlier,b).at(0));
    CHECK(b.faces==1 && b.pieces==layer.pieces && !b.full);
    // A cap never removes an original face without its replacement.
    mesh::Budget limited;
    limited.pieces=mesh::Budget::MaxPieces;
    mesh::Layer blank;
    CHECK(!mesh::cut(blank,grazing,limited).at(0) && limited.full);
    CHECK(blank.faces.empty() && !blank.pieces);
    const std::vector<unsigned> indices{2,0,1,2,1,3};
    const mesh::Geometry drawn(layer,indices,0,{});
    CHECK(drawn.vertices==std::vector<uint32_t>({0,1,2}));
    // With no cloth left there is nothing to skin, unless an inset layer
    // needs the corners. Queued draws still hold the earlier fragments.
    auto inside=grazing;
    for (auto& p:inside.faces[0].corners) p.x=0;
    CHECK(mesh::cut(layer,inside,b).at(0));
    CHECK(mesh::Geometry(layer,indices,0,{}).vertices.empty());
    const std::vector<uint8_t> lining{DrawState::Darkened};
    CHECK(mesh::Geometry(layer,indices,0,lining).vertices==drawn.vertices);
    CHECK(!drawn.cloth[0].empty());
}

void testUnusedMaskReleased() {
    // A second cloth part lies along the shot, 1.6 units from its line: its two big triangles come near enough to be
    // asked for a mask, but the hole and its fringe (1.5 units) never reach them. The mask it got is released.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    m.grid("cape", 1, 1, [](float s, float t) { return btVector3(5 + 10 * s, -5 + 10 * t, 1.6f); }, [](float s, float t) { return UV{s, t}; });
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    InstanceDamage d;
    Json r = d.hit(v, ray({0, 0, 0}, {1, 0, 0}), roundHole());
    CHECK(r.value("hit", false));
    CHECK(fake.creates == 2 && fake.destroys == 1 && fake.masks.size() == 1);
    auto state = d.drawState();
    CHECK(state && state->parts.size() == 1 && state->parts[0].part == 0);
    CHECK(r["painted"].size() == 1);
    overrideMaskApi(nullptr);
}

void testRefusedMask() {
    // The runtime has no room for another mask. A rebuild then leaves a part the one it has, with every hole in it; the next
    // one that gets a mask goes on from the shots it was to keep.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    InstanceDamage d;
    d.hit(v, ray({0, -5, 0}, {1, 0, 0}), roundHole());
    const uint64_t second = d.hit(v, ray({0, 5, 0}, {1, 0, 0}), roundHole()).value("shot", uint64_t(0));
    const auto before = d.drawState();
    CHECK(second > 0 && before && before->parts.size() == 1);
    if (!before || before->parts.size() != 1) { overrideMaskApi(nullptr); return; }
    auto [au, av] = planeUV(-5, 0);
    auto [bu, bv] = planeUV(5, 0);
    fake.failCreate = true;
    const Json r = d.rebuild({second});
    fake.failCreate = false;
    auto after = d.drawState();
    CHECK(!r["errors"].empty() && r.value("parts", 0u) == 1u && d.retiredMasks() == 0);
    CHECK(after && after->parts.size() == 1 && after->parts[0].mask == before->parts[0].mask && *after->parts[0].triangles == *before->parts[0].triangles);
    CHECK(fakeAlpha(before->parts[0].mask, au, av) == 0 && fakeAlpha(before->parts[0].mask, bu, bv) == 0);
    CHECK(d.rebuild({second})["errors"].empty());
    after = d.drawState();
    CHECK(after && after->parts.size() == 1 && after->parts[0].mask != before->parts[0].mask && d.retiredMasks() == 1);
    if (after && after->parts.size() == 1) CHECK(fakeAlpha(after->parts[0].mask, au, av) == 255 && fakeAlpha(after->parts[0].mask, bu, bv) == 0);
    overrideMaskApi(nullptr);
}

void testRevisionsNeverReturn() {
    // Holes cleared and shot again. The renderer keeps a damaged part's index lists and vertex buffers by instance, part and
    // revision: one that came back with other triangles would have those written into buffers made for the old ones.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    std::set<uint64_t> seen;
    for (int i = 0; i < 3; ++i) {
        InstanceDamage d;   // clearing a character drops its record, and its next hole makes another
        for (float y : {-5.f, 5.f}) {
            d.hit(v, ray({0, y + float(i), 0}, {1, 0, 0}), roundHole());
            auto state = d.drawState();
            CHECK(state && state->parts.size() == 1);
            if (state && !state->parts.empty()) CHECK(seen.insert(state->parts[0].revision).second);
            d.clear();
        }
    }
    CHECK(seen.size() == 6);
    overrideMaskApi(nullptr);
}

void testRebuild() {
    // Two holes, then a rebuild that keeps only the second shot: a new mask holds its hole alone, the old one is retired
    // until its moment has passed (draws already queued may still name it), and the rebuild uploads each part once.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    InstanceDamage d;
    const Ray a = ray({0, -5, 0}, {1, 0, 0}), b = ray({0, 5, 0}, {1, 0, 0});
    const uint64_t first = d.hit(v, a, roundHole()).value("shot", uint64_t(0)), second = d.hit(v, b, roundHole()).value("shot", uint64_t(0));
    CHECK(first > 0 && second > first);
    // A shot past the cloth paints nothing and is not remembered.
    CHECK(!d.hit(v, ray({0, 0, 0}, {-1, 0, 0}), roundHole()).contains("shot"));
    auto before = d.drawState();
    CHECK(before && before->parts.size() == 1 && fake.creates == 1 && fake.updates == 2);
    if (!before || before->parts.size() != 1) { overrideMaskApi(nullptr); return; }
    const uint64_t oldMask = before->parts[0].mask;
    auto [au, av] = planeUV(-5, 0);
    auto [bu, bv] = planeUV(5, 0);
    CHECK(fakeAlpha(oldMask, au, av) == 0 && fakeAlpha(oldMask, bu, bv) == 0);
    Json r = d.rebuild({second});
    CHECK(r.value("shots", 0u) == 1u && r["errors"].empty());
    auto after = d.drawState();
    CHECK(after && after->parts.size() == 1);
    if (!after || after->parts.size() != 1) { overrideMaskApi(nullptr); return; }
    const uint64_t newMask = after->parts[0].mask;
    CHECK(newMask != oldMask && fake.creates == 2 && fake.updates == 3);
    CHECK(fakeAlpha(newMask, au, av) == 255 && fakeAlpha(newMask, bu, bv) == 0);
    CHECK(after->parts[0].revision > before->parts[0].revision);
    // Only the kept hole's triangles are damaged.
    Surface s = m.surface();
    const int ta = firstHit(s, index, identity(), a).triangle, tb = firstHit(s, index, identity(), b).triangle;
    CHECK(ta >= 0 && tb >= 0);
    if (ta >= 0 && tb >= 0) CHECK((*after->parts[0].triangles)[size_t(ta)] == 0 && (*after->parts[0].triangles)[size_t(tb)] == 1);
    // Retired, then destroyed only when asked for all (the moment, half a second, has not passed).
    CHECK(fake.masks.count(oldMask) == 1 && d.retiredMasks() == 1);
    d.collect(false);
    CHECK(fake.masks.count(oldMask) == 1);
    CHECK(d.info({"shirt"}).value("retired", 0u) == 1u);
    d.collect(true);
    CHECK(fake.masks.count(oldMask) == 0 && d.retiredMasks() == 0);
    // An empty rebuild leaves no holes; clearing destroys what is retired too.
    d.rebuild({});
    CHECK(!d.drawState() && d.retiredMasks() == 1);
    CHECK(d.info({"shirt"}).value("shots", 1u) == 0u && d.info({"shirt"}).value("shotBytes", 1u) == 0u);
    d.clear();
    CHECK(fake.masks.empty() && d.retiredMasks() == 0);
    overrideMaskApi(nullptr);
}

void testMaskSizes() {
    // A hole is as fine as asked for where there is room and the renderer knows the size, and there in any case.
    Mesh m;
    for (int k = 0; k < 10; ++k) m.grid("cloth" + std::to_string(k), 4, 4, [=](float s, float t) { return btVector3(10, 40.f * float(k) + 30 * s, 30 * t); }, [](float s, float t) { return UV{s, t}; });
    const ChunkIndex index = m.index();
    const InstanceView v = viewOf(m, index);
    auto shoot = [&](InstanceDamage& d, int part, unsigned size, float beside = 0) { Options o = roundHole(.4f); o.maskSize = size; return d.hit(v, ray({0, 40.f * float(part) + 15 + beside, 15}, {1, 0, 0}), o); };
    auto sizes = [&](InstanceDamage& d) { std::vector<unsigned> out; if (const auto s = d.drawState()) for (const auto& p : s->parts) out.push_back(fake.sizes[p.mask]); return out; };
    overrideMaskApi(&fakeApi);
    struct Case { bool huge; size_t room; unsigned asked, given; };
    for (const Case& c : {Case{true, ~size_t(0), 2048, 2048}, Case{false, ~size_t(0), 2048, 1024}, Case{true, size_t(9) << 20, 2048, 1024}, Case{true, size_t(2) << 20, 2048, 512}, Case{true, ~size_t(0), 1024, 1024}, Case{false, ~size_t(0), 512, 512}, Case{true, ~size_t(0), 700, 512}, Case{true, ~size_t(0), 5000, 2048}}) {
        fake = Fake{}; fake.huge = c.huge; fake.room = c.room;
        InstanceDamage d;
        const Json r = shoot(d, 0, c.asked);
        CHECK(r.contains("shot") && !r.contains("failure") && sizes(d) == std::vector<unsigned>{c.given});
        CHECK(fakeAlpha(d.drawState()->parts[0].mask, .5f, .5f) == 0 && fakeAlpha(d.drawState()->parts[0].mask, .5f, .53f) == 255);
        // A part keeps the size it began with, whatever is asked for later: a second hole is in the same mask.
        shoot(d, 0, c.asked == 512 ? 2048 : 512, 5);
        CHECK(sizes(d) == std::vector<unsigned>{c.given} && fakeAlpha(d.drawState()->parts[0].mask, .5f + 5 / 30.f, .5f) == 0);
        // And another part takes the new one.
        shoot(d, 1, 512);
        CHECK(sizes(d).size() == 2 && sizes(d)[1] == 512u);
    }
    // Ten torn parts of the finest: the character has a limit of its own, and the last ones are smaller, not missing.
    fake = Fake{};
    InstanceDamage d;
    for (int k = 0; k < 10; ++k) CHECK(shoot(d, k, 2048).contains("shot"));
    const auto all = sizes(d);
    CHECK(all.size() == 10 && all.front() == 2048 && all.back() < 2048 && d.bytes() <= MaxBytesPerInstance);
    overrideMaskApi(nullptr);
}

void testFineTexture() {
    // A buckle of a unit and a half that fills its texture has texels ten times finer than a hole's edge needs: its holes
    // are painted in cells of eight by eight, and the mask it is drawn with is the same but for that.
    auto patch = [](Mesh& m, float across, float turns, float at, bool same = false) {
        m.grid("buckle", 16, 16, [=](float s, float t) { return btVector3(10, at + across * s, across * t); }, [=](float s, float t) { return UV{turns * s, turns * t}; }, 0, same);
    };
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh cloth, buckle, both, belt;
    plane(cloth);
    patch(buckle, 1.5f, 1, 0);
    patch(both, 20, 1, 0);          // cloth with a buckle in one part: its texels are the cloth's
    patch(both, 1.5f, 1, 30, true);
    patch(belt, 8, 6, 0);           // a belt whose texture repeats, a scrap of plain cloth sewn to it
    patch(belt, 1.5f, .05f, 30, true);
    CHECK(grainOf(cloth.surface(), 0, 512) == 1 && grainOf(cloth.surface(), 0, 1024) == 1);
    CHECK(grainOf(buckle.surface(), 0, 512) == 8 && grainOf(buckle.surface(), 0, 1024) == 8);
    CHECK(grainOf(both.surface(), 0, 512) == 1 && grainOf(belt.surface(), 0, 512) == 8);
    CHECK(grainOf(cloth.surface(), 7, 512) == 1);
    const ChunkIndex index = buckle.index();
    const InstanceView v = viewOf(buckle, index);
    for (unsigned size : {512u, 1024u, 2048u}) {
        InstanceDamage d;
        Options o = roundHole(.3f);
        o.fringe = .1f;
        o.maskSize = size;
        const Json r = d.hit(v, ray({0, .8f, .7f}, {1, 0, 0}), o);
        const auto state = d.drawState();
        CHECK(r.contains("shot") && r["painted"][0].value("grain", 0u) == 8u && state && state->parts.size() == 1);
        if (!state || state->parts.empty()) continue;
        const uint64_t mask = state->parts[0].mask;
        CHECK(fake.sizes[mask] == size && d.info({"buckle"})["parts"][0].value("size", 0u) == size);
        // Its copy in memory is that of the cells.
        CHECK(d.bytes() < size_t(size) * size / 8);
        for (const auto& rect : fake.rects) for (uint32_t n : rect) CHECK(n % 8 == 0);
        const auto& pixels = fake.masks[mask];
        size_t uneven = 0;
        for (unsigned y = 0; y < size; ++y) for (unsigned x = 0; x < size; ++x)
            uneven += std::memcmp(&pixels[(size_t(y) * size + x) * 4], &pixels[(size_t(y / 8 * 8) * size + x / 8 * 8) * 4], 4) != 0;
        CHECK(uneven == 0);
        for (float a = 0; a < 6.2f; a += .4f) {
            const float y = std::cos(a), z = std::sin(a);
            CHECK(fakeAlpha(mask, (.8f + .24f * y) / 1.5f, (.7f + .24f * z) / 1.5f) < 128);
            CHECK(fakeAlpha(mask, (.8f + .37f * y) / 1.5f, (.7f + .37f * z) / 1.5f) == 255);
        }
        // A rebuild puts the same cells into another mask.
        const auto painted = pixels;
        CHECK(d.rebuild({r.value("shot", uint64_t(0))})["errors"].empty());
        const auto again = d.drawState();
        CHECK(again && again->parts.size() == 1 && again->parts[0].mask != mask && fake.masks[again->parts[0].mask] == painted);
        fake.rects.clear();
    }
    overrideMaskApi(nullptr);
}

void testRepeatedTexture() {
    // Cloth that repeats its texture every half unit: a hole a unit wide takes all of it, once, and tears the triangles it
    // meets, a big one it only passes through the middle of too (its texels were all gone by then).
    auto tiled = [](float repeats) { return [=](float s, float t) { return UV{repeats * s, repeats * t}; }; };
    Mesh m;
    m.grid("cloth", 40, 40, [](float s, float t) { return btVector3(10, 20 * s, 20 * t); }, tiled(40));
    const uint32_t big = m.triangles();
    m.grid("cloth", 1, 1, [](float s, float t) { return btVector3(10.2f, 20 * s, 20 * t); }, tiled(40), 1, true);
    const ChunkIndex index = m.index();
    const Surface s = m.surface();
    const Ray shot = ray({0, 16.6f, 3.4f}, {1, 0, 0});
    HitResult h = firstHit(s, index, identity(), shot);
    Masks masks{s, 64};
    paint(s, index, identity(), shot, roundHole(), h, masks.fn());
    CHECK(h.painted.size() == 1);
    if (h.painted.size() != 1) return;
    const MaskImage& image = masks.images.at(0);
    size_t gone = 0;
    for (size_t i = 3; i < image.pixels.size(); i += 4) gone += image.pixels[i] == 0;
    if (gone != 64 * 64) std::printf("  a repeated texture: %zu of %d texels gone, %u changed, %zu kept\n", gone, 64 * 64, h.painted[0].texels, h.painted[0].stamp.size());
    CHECK(gone == 64 * 64 && h.painted[0].texels == 64 * 64 && h.painted[0].stamp.size() == 64 * 64);
    CHECK(std::count(h.painted[0].triangles.begin(), h.painted[0].triangles.end(), big) == 1);
    CHECK(std::count(h.painted[0].triangles.begin(), h.painted[0].triangles.end(), big + 1) == 0);

    // One that repeats it past all reason is not painted to its last copy; its triangles are still listed.
    Mesh plain, dense;
    plain.grid("cloth", 40, 40, [](float s, float t) { return btVector3(10, 20 * s, 20 * t); }, tiled(1));
    dense.grid("cloth", 40, 40, [](float s, float t) { return btVector3(10, 20 * s, 20 * t); }, tiled(400));
    std::vector<uint32_t> listed[2];
    for (const Mesh* mesh : {&plain, &dense}) {
        const Surface surface = mesh->surface();
        const ChunkIndex chunks = mesh->index();
        HitResult r = firstHit(surface, chunks, identity(), shot);
        Masks sheets{surface};
        paint(surface, chunks, identity(), shot, roundHole(3), r, sheets.fn());
        CHECK(r.painted.size() == 1 && r.painted[0].texels > 0);
        if (r.painted.size() == 1) listed[mesh == &dense] = r.painted[0].triangles;
    }
    std::sort(listed[0].begin(), listed[0].end());
    std::sort(listed[1].begin(), listed[1].end());
    CHECK(!listed[0].empty() && listed[0] == listed[1]);

    // Finding out what a part covers of its texture ends too: two thousand triangles, each over eighteen hundred copies, would
    // take a minute, and as many rows of slivers that pass between the texels' middles. The time allowed is a loaded machine's.
    Mesh lace, slivers;
    lace.grid("cloth", 25, 40, [](float s, float t) { return btVector3(10, 20 * s, 20 * t); }, [](float s, float t) { return UV{60 * 25 * s, 60 * 40 * t}; });
    slivers.grid("cloth", 400, 250, [](float s, float t) { return btVector3(10, 2 * s, 2 * t); }, [](float s, float t) { return UV{(.2f + .1f * s) / 512, 60 * 250 * t}; });
    for (const Mesh* mesh : {&lace, &slivers}) {
        const Surface surface = mesh->surface();
        MaskImage sheet;
        sheet.size = 512;
        const auto started = std::chrono::steady_clock::now();
        cover(sheet, surface, 0);
        CHECK(std::chrono::steady_clock::now() - started < std::chrono::seconds(12));
        CHECK(size_t(std::count(sheet.covered.begin(), sheet.covered.end(), uint8_t(1))) == (mesh == &lace ? size_t(512) * 512 : 0));
    }
}

void testRaggedEdge() {
    // A ragged hole's edge is three waves all the way round, and nothing else: no step, no part of it round or turned over.
    Mesh m;
    m.grid("shirt", 1, 1, [](float s, float t) { return btVector3(10, -4 + 8 * s, -4 + 8 * t); }, [](float s, float t) { return UV{s, t}; });
    const Surface s = m.surface();
    const ChunkIndex index = m.index();
    const Ray shot = ray({0, 0, 0}, {1, 0, 0});
    Options o = roundHole(2);
    o.fray = .25f;
    HitResult h = firstHit(s, index, identity(), shot);
    Masks masks{s, 1024};
    paint(s, index, identity(), shot, o, h, masks.fn());
    const MaskImage& image = masks.images.at(0);
    auto alpha = [&](double y, double z) {
        const double u = (y + 4) / 8 * 1024 - .5, v = (z + 4) / 8 * 1024 - .5;
        const int x0 = int(std::floor(u)), y0 = int(std::floor(v));
        const double fx = u - x0, fy = v - y0;
        auto at = [&](int x, int y) { return double(image.pixels[(size_t(y) * 1024 + size_t(x)) * 4 + 3]) / 255; };
        return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy) + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy;
    };
    constexpr int Sides = 720;
    std::vector<double> edge(Sides);
    double mean = 0;
    for (int k = 0; k < Sides; ++k) {
        const double a = 2 * 3.14159265358979 * k / Sides;
        while (edge[size_t(k)] < 3.5 && alpha(edge[size_t(k)] * std::cos(a), edge[size_t(k)] * std::sin(a)) < .5) edge[size_t(k)] += .002;
        mean += edge[size_t(k)] / Sides;
    }
    std::vector<double> rest = edge;
    for (const auto& [waves, share] : {std::pair{3, .55}, std::pair{5, .3}, std::pair{11, .15}}) {
        double c = 0, d = 0;
        for (int k = 0; k < Sides; ++k) { const double a = 2 * 3.14159265358979 * waves * k / Sides; c += edge[size_t(k)] * std::cos(a) * 2 / Sides; d += edge[size_t(k)] * std::sin(a) * 2 / Sides; }
        for (int k = 0; k < Sides; ++k) { const double a = 2 * 3.14159265358979 * waves * k / Sides; rest[size_t(k)] -= c * std::cos(a) + d * std::sin(a); }
        CHECK(std::abs(std::sqrt(c * c + d * d) - 2 * .25 * share) < .02);
    }
    double most = 0;
    for (const double r : rest) most = std::max(most, std::abs(r - mean));
    if (!(most < .03)) std::printf("  a ragged edge: up to %.3f units beside its waves\n", most);
    CHECK(std::abs(mean - 2) < .02 && most < .03);
}

void testForgottenShots() {
    // More holes than their record has room for: the first are forgotten, and a rebuild that is asked for one of them leaves
    // the masks as they are. Asked for those it still has, it does its work.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    InstanceDamage d;
    Options o = roundHole(5);
    o.maskSize = 1024;
    std::vector<uint64_t> ids;
    for (int i = 0; i < 32; ++i) ids.push_back(d.hit(v, ray({0, -5.f + .3f * float(i), 0}, {1, 0, 0}), o).value("shot", uint64_t(0)));
    const Json info = d.info(m.names);
    const size_t kept = info.value("shots", size_t(0));
    CHECK(kept > 4 && kept < 31 && info.value("shotBytes", size_t(0)) <= MaxShotBytesPerInstance);
    const auto before = d.drawState();
    const auto painted = fake.masks[before->parts[0].mask];
    const std::vector<uint64_t> newest(ids.end() - ptrdiff_t(kept), ids.end()), older(ids.end() - ptrdiff_t(kept) - 1, ids.end());
    const Json refused = d.rebuild(older);
    CHECK(refused.value("forgotten", false) && d.drawState() == before && d.retiredMasks() == 0 && fake.masks[before->parts[0].mask] == painted);
    CHECK(d.info(m.names).value("shots", size_t(0)) == kept);
    const Json done = d.rebuild({newest.begin() + 1, newest.end()});
    CHECK(!done.contains("forgotten") && done.value("shots", size_t(0)) == kept - 1 && d.drawState() != before);
    overrideMaskApi(nullptr);
}

void testStampsOverlap() {
    // Two holes that overlap: with the first gone, the second is whole again, texel for texel the one a clean plane
    // gets, though the first had already taken the texels they share.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Mesh m;
    plane(m, 20, "shirt");
    ChunkIndex index = m.index();
    InstanceView v = viewOf(m, index);
    Options o = roundHole(1.5f);
    o.fray = .3f;
    const Ray a = ray({0, -.8f, .3f}, {1, 0, 0}), b = ray({0, .4f, 0}, {1, 0, 0});
    InstanceDamage both, alone;
    both.hit(v, a, o);
    const uint64_t kept = both.hit(v, b, o).value("shot", uint64_t(0));
    alone.hit(v, b, o);
    CHECK(kept > 0);
    auto shared = both.drawState(), clean = alone.drawState();
    CHECK(shared && clean && fake.masks[shared->parts[0].mask] != fake.masks[clean->parts[0].mask]);
    both.rebuild({kept});
    auto after = both.drawState();
    CHECK(after && after->parts.size() == 1);
    if (after && clean && after->parts.size() == 1) {
        CHECK(fake.masks[after->parts[0].mask] == fake.masks[clean->parts[0].mask]);
        CHECK(*after->parts[0].triangles == *clean->parts[0].triangles);
    }
    // Later shots go on from there: the gutters' coverage came along.
    both.hit(v, a, o);
    alone.hit(v, a, o);
    CHECK(fake.masks[both.drawState()->parts[0].mask] == fake.masks[alone.drawState()->parts[0].mask]);
    overrideMaskApi(nullptr);
}

// A small body on a carrier of two bones (hip, chest), in PMX axes (y up): a shirt whose vertices blend from the hip's
// bone to the chest's (every other column with spherical weights), a sash on a bone that takes the chest's turn over, a
// skirt on two bones the physics moves, and bare legs inside it.
struct Body {
    std::shared_ptr<Model> model = std::make_shared<Model>();
    std::vector<std::string> names;
    std::vector<int> dominant;
    ChunkIndex index;
    const btMatrix3x3 axes = basis();
    const float unit = 2.f;
    const btVector3 origin{100, 50, 20};
    enum { Hip, Chest, Skirt, Hem, Sash, Bones };

    Body() {
        auto& m = *model;
        const btVector3 at[Bones] = {{0, 0, 0}, {0, 6, 0}, {0, 0, 0}, {0, -4, 0}, {0, 3, 0}};
        const int parent[Bones] = {-1, Hip, Hip, Skirt, Hip};
        for (int b = 0; b < Bones; ++b) { Bone bone; bone.position = at[b]; bone.parent = parent[b]; m.bones.push_back(bone); m.order.push_back(unsigned(b)); }
        m.bones[Sash].inherit = Chest;
        m.bones[Sash].coefficient = 1;
        m.bones[Sash].inheritRotation = true;
        tube("shirt", 3, 0, 10, [](Vertex& v) {
            const float w = std::clamp((v.position.y() - 2) / 7, 0.f, 1.f);
            v.bones = {Chest, Hip, -1, -1}; v.weights = {w, 1 - w, 0, 0};
            if (int(v.uv[0] * 48 + .5f) % 2) { v.type = NANOEM_MODEL_VERTEX_TYPE_SDEF; v.c = v.r0 = v.r1 = btVector3(0, 6, 0); }
        });
        tube("sash", 3.4f, 4, 6, [](Vertex& v) { v.bones = {Sash, -1, -1, -1}; v.weights = {1, 0, 0, 0}; });
        tube("skirt", 4, -8, 0, [](Vertex& v) { v.bones = {v.position.y() > -4 ? Skirt : Hem, -1, -1, -1}; v.weights = {1, 0, 0, 0}; });
        tube("body", 1.5f, -10, 0, [](Vertex& v) { v.bones = {Hip, -1, -1, -1}; v.weights = {1, 0, 0, 0}; });
        std::vector<btVector3> rest;
        for (const auto& v : m.vertices) { rest.push_back(v.position); dominant.push_back(v.weights[0] >= v.weights[1] ? v.bones[0] : v.bones[1]); }
        index = ChunkIndex::build(rest, m.indices, dominant);
    }
    template <typename Weigh> void tube(const char* name, float radius, float low, float high, Weigh weigh) {
        auto& m = *model;
        constexpr int nx = 48, ny = 16;
        const unsigned base = unsigned(m.vertices.size());
        for (int j = 0; j <= ny; ++j) for (int i = 0; i <= nx; ++i) {
            const float s = float(i) / nx, t = float(j) / ny, a = 2 * Pi * s;
            Vertex v;
            v.position = {radius * std::cos(a), low + (high - low) * t, radius * std::sin(a)};
            v.uv = {s, t};
            weigh(v);
            m.vertices.push_back(v);
        }
        Material part;
        part.name = name; part.first = unsigned(m.indices.size());
        for (int j = 0; j < ny; ++j) for (int i = 0; i < nx; ++i) {
            const unsigned a = base + unsigned(j * (nx + 1) + i), b = a + 1, c = a + unsigned(nx + 1), d = c + 1;
            m.indices.insert(m.indices.end(), {a, b, d, a, d, c});
        }
        part.count = unsigned(m.indices.size()) - part.first;
        m.materials.push_back(part);
        names.push_back(name);
    }
    btVector3 world(const btVector3& p) const { return axes * p * unit + origin; }

    // The body with its carrier's bones there (world), the skirt's two bones turned from rest, and the shirt pushed out by
    // a morph.
    struct Stand {
        std::vector<btTransform> carrier, bones, skin;
        std::vector<DrawVertex> drawn;
        InstanceView view;
    };
    std::shared_ptr<Stand> stand(const btTransform& hip, const btTransform& chest, const btQuaternion& skirt, const btQuaternion& hem, float push = 0) const {
        auto out = std::make_shared<Stand>();
        const auto& m = *model;
        out->carrier = {hip, chest};
        auto drive = [axes = axes, unit = unit, origin = origin](std::span<const btTransform> carrier, std::vector<btTransform>& pose) {
            for (size_t k = 0; k < 2; ++k)
                pose[k] = btTransform(axes.transpose() * carrier[k].getBasis() * axes, axes.transpose() * (carrier[k].getOrigin() - origin) / unit);
        };
        const std::vector<int> control = {0, 1, -1, -1, -1};
        const std::vector<btTransform> manual(Bones, btTransform::getIdentity());
        std::vector<btTransform> source = manual;
        drive(out->carrier, source);
        PoseHooks hooks;
        hooks.physics = [&](size_t bone, btTransform& global, btTransform&, const btVector3& rest, const btTransform* parent) {
            if ((bone == Skirt || bone == Hem) && parent) global = *parent * btTransform(bone == Skirt ? skirt : hem, rest);
        };
        std::vector<btTransform> local, effective;
        evaluatePose(m, manual, {}, &control, &source, &hooks, local, out->bones, out->skin, effective, Hip);
        for (const auto& v : m.vertices) {
            btVector3 p = skinPosition(v, out->skin);
            if (push != 0 && v.bones[0] == Chest) p += out->skin[v.weights[0] > .5f ? Chest : Hip].getBasis() * btVector3(v.position.x(), 0, v.position.z()) * (push / 3);
            p = world(p);
            DrawVertex d;
            d.x = p.x(); d.y = p.y(); d.z = p.z(); d.u = v.uv[0]; d.v = v.uv[1];
            out->drawn.push_back(d);
        }
        auto& view = out->view;
        view.surface.vertices = out->drawn;
        view.surface.indices = m.indices;
        for (const auto& part : m.materials) view.surface.parts.push_back({part.first, part.count});
        view.surface.tearableParts = {1, 1, 1, 0};
        view.partNames = names;
        view.index = std::make_shared<const ChunkIndex>(index);
        view.bones = [skin = out->skin, axes = axes, unit = unit, origin = origin](int bone, float map[12]) {
            if (bone < 0 || size_t(bone) >= skin.size()) return false;
            const btMatrix3x3 r = axes * skin[size_t(bone)].getBasis() * unit;
            const btVector3 o = axes * skin[size_t(bone)].getOrigin() * unit + origin;
            for (int i = 0; i < 3; ++i) { map[i * 4] = r[i].x(); map[i * 4 + 1] = r[i].y(); map[i * 4 + 2] = r[i].z(); map[i * 4 + 3] = o[i]; }
            return true;
        };
        auto posing = std::make_shared<Posing>();
        posing->model = model;
        posing->carrier = out->carrier;
        posing->carrierParent = {-1, 0};
        posing->control = control;
        posing->swings = {0, 0, 1, 1, 0};
        posing->bones = out->bones;
        posing->manual = manual;
        posing->axes = axes; posing->origin = origin; posing->unit = unit;
        posing->root = Hip;
        posing->shifted = push != 0;
        posing->drive = drive;
        view.posing = posing;
        return out;
    }
    btTransform upright(int bone) const { return btTransform(btQuaternion::getIdentity(), world(model->bones[size_t(bone)].position)); }
};
// What a server keeps of a shot at a body: the carrier's bones beside its root, which way was up, the hit on one bone.
Earlier kept(const Body::Stand& s, int bone, const btVector3& point, const btVector3& direction, float back = 12) {
    Earlier e;
    e.bones = {btTransform::getIdentity(), s.carrier[0].inverseTimes(s.carrier[1])};
    e.known = {1, 1};
    e.up = s.carrier[0].getBasis().transpose() * btVector3(0, 0, 1);
    const btTransform inverse = s.carrier[size_t(bone)].inverse();
    e.bone = bone;
    e.position = inverse * point;
    e.direction = inverse.getBasis() * (direction / direction.length());
    e.back = back;
    return e;
}
// The same hit as phase 4 traced it: on that bone where it is now.
Ray onBone(const Body::Stand& s, const Earlier& e, float length) {
    const btTransform& at = s.carrier[size_t(e.bone)];
    const btVector3 d = at.getBasis() * e.direction;
    return {at * e.position - d * e.back, d, length};
}
// How alike two parts' holes are: texels cut in both over texels cut in either (1 for the same hole, -1 for no hole).
float alike(const InstanceDamage& a, const InstanceDamage& b, unsigned part) {
    const auto sa = a.drawState(), sb = b.drawState();
    const auto* pa = sa ? sa->find(part) : nullptr;
    const auto* pb = sb ? sb->find(part) : nullptr;
    if (!pa || !pb) return -1;
    const auto& x = fake.masks[pa->mask];
    const auto& y = fake.masks[pb->mask];
    size_t both = 0, either = 0;
    for (size_t i = 3; i < x.size() && i < y.size(); i += 4) { const bool cx = x[i] < 128, cy = y[i] < 128; both += cx && cy; either += cx || cy; }
    return either ? float(both) / float(either) : -1;
}

void testEarlierPose() {
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    const Body body;
    const btQuaternion still = btQuaternion::getIdentity();
    const btTransform hip = body.upright(Body::Hip), chest = body.upright(Body::Chest);
    // Standing, the skirt hanging as at rest.
    const auto standing = body.stand(hip, chest, still, still);
    // On its back elsewhere, bent at the waist and turned, the skirt fallen to one side.
    const btTransform lying(btQuaternion(btVector3(1, 0, 0), Pi / 2) * btQuaternion(btVector3(0, 0, 1), .7f), btVector3(400, -90, 6));
    const btTransform bent = lying * hip.inverseTimes(chest) * btTransform(btQuaternion(btVector3(0, 1, 0), .9f) * btQuaternion(btVector3(1, 0, 0), .5f));
    const btQuaternion fallen(btVector3(0, 0, 1), 1.1f), limp(btVector3(1, 0, 0), .6f);
    const auto down = body.stand(lying, bent, fallen, limp);

    Options o = roundHole(1.2f);
    o.length = 40;
    // The same with a ragged edge, which must lie on the cloth the way it did whichever way the body has turned.
    Options ragged = o;
    ragged.fray = .7f;
    ragged.seed = 99;
    // A shot at the body standing, painted there; what the server keeps of it, painted on the body as it lies.
    struct Case { const char* what; unsigned part; int bone; btVector3 point, direction; };
    const btVector3 front = body.axes * btVector3(1, 0, 0), side = body.axes * btVector3(.8f, 0, .6f);
    const Case cases[] = {
        {"shirt between the bones", 0, Body::Hip, body.world({3, 7, 0}), -front},
        {"shirt, struck on the chest", 0, Body::Chest, body.world({3, 8, 0}), -front},
        {"sash, whose bone takes the chest's turn", 1, Body::Hip, body.world({3.4f, 5, 0}), -front},
        {"skirt, hanging then and fallen now", 2, Body::Hip, body.world({3.2f, -5, 2.4f}), -side},
    };
    for (const auto& c : cases) {
        const Earlier e = kept(*standing, c.bone, c.point, c.direction);
        InstanceDamage live, later, before;
        const Json shot = live.hit(standing->view, {c.point - c.direction * 12, c.direction, o.length}, o);
        // A complete saved hit omits the pose. Test the actual bytes of the
        // compact cloth record in both directions, including a swinging part.
        InstanceDamage vanilla(false), other(false), fromMask(false), fromMesh(true);
        auto geometry=vanilla.hit(standing->view,{c.point-c.direction*12,c.direction,o.length},o);
        CHECK(geometry.contains("shot") && geometry.at("cloth").size()>16);
        Earlier byMesh,byMask;
        readCloth(geometry.at("cloth"),byMesh);
        readCloth(shot.at("cloth"),byMask);
        const Ray miss{{0,0,0},{1,0,0},40};
        auto replayed=other.hit(down->view,miss,o,&byMesh);
        auto asMesh=fromMask.hit(down->view,miss,o,&byMask);
        auto asMask=fromMesh.hit(down->view,miss,o,&byMesh);
        CHECK(replayed.value("posed",false) && replayed.contains("shot"));
        CHECK(asMesh.value("posed",false) && asMesh.contains("shot"));
        CHECK(asMask.value("posed",false) && asMask.contains("shot"));
        CHECK(other.drawState() && other.drawState()->find(c.part) && !other.drawState()->find(c.part)->geometry->open.empty());
        CHECK(fromMask.drawState() && fromMask.drawState()->find(c.part) && !fromMask.drawState()->find(c.part)->geometry->open.empty());
        CHECK(alike(live,fromMesh,c.part)>.97f);
        const Json posed = later.hit(down->view, onBone(*down, e, o.length), o, &e);
        CHECK(shot.contains("shot") && posed.contains("shot"));
        CHECK(posed.value("posed", false));
        const float same = alike(live, later, c.part);
        if (!(same > .98f)) std::printf("  %s: %.3f alike\n", c.what, same);
        CHECK(same > .98f);
        CHECK(posed.value("resting", 0u) == 2u);   // the skirt's two bones: it hung as at rest
        InstanceDamage torn, tornLater;
        torn.hit(standing->view, {c.point - c.direction * 12, c.direction, o.length}, ragged);
        tornLater.hit(down->view, onBone(*down, e, o.length), ragged, &e);
        const float rough = alike(torn, tornLater, c.part);
        if (!(rough > .98f)) std::printf("  %s, ragged: %.3f alike\n", c.what, rough);
        CHECK(rough > .98f);
        // Traced from the bone on the body as it lies, the hole is elsewhere or missing.
        before.hit(down->view, onBone(*down, e, o.length), o);
        CHECK(alike(live, before, c.part) < .9f);
        // Only the vertices of the chunks near the shot were posed, and every triangle searched finds the same hole.
        CHECK(posed.value("skinned", size_t(0)) > 0 && posed.value("skinned", size_t(0)) * 2 < body.model->vertices.size());
        Options full = o;
        full.exhaustive = true;
        InstanceDamage every;
        CHECK(every.hit(down->view, onBone(*down, e, o.length), full, &e).value("skinned", size_t(0)) == body.model->vertices.size());
        CHECK(fake.masks[every.drawState()->find(c.part)->mask] == fake.masks[later.drawState()->find(c.part)->mask]);
        // A wide hole too, whose rim lies in chunks its line does not pass.
        Options wide = roundHole(4), wideFull = wide;
        wide.length = wideFull.length = 40;
        wideFull.exhaustive = true;
        // The vertices' memory is used again: another pose in it first, so none is right by luck.
        { PosedTrace other; CHECK(other.pose(standing->view, e, o)); other.reach(other.ray, 1, true); }
        InstanceDamage culled, all;
        culled.hit(down->view, onBone(*down, e, wide.length), wide, &e);
        all.hit(down->view, onBone(*down, e, wide.length), wideFull, &e);
        CHECK(culled.drawState() && all.drawState() && culled.drawState()->parts.size() == all.drawState()->parts.size());
        for (const auto& part : all.drawState()->parts)
            CHECK(culled.drawState()->find(part.part) && fake.masks[culled.drawState()->find(part.part)->mask] == fake.masks[part.mask]);
    }

    // Every vertex, not only those near one shot: beside the root, the lying body posed again stands where the standing
    // one was drawn, the shirt's morph included.
    {
        const auto pushed = body.stand(hip, chest, still, still, .4f), pushedDown = body.stand(lying, bent, fallen, limp, .4f);
        const Earlier e = kept(*pushed, Body::Hip, body.world({3, 7, 0}), -front);
        PosedTrace t;
        CHECK(t.pose(pushedDown->view, e, o) && !t.told());
        t.reach(t.ray, 1, true);
        CHECK(t.skinned == body.model->vertices.size() && t.resting == 2);
        const btTransform toThen = pushed->carrier[0] * pushedDown->carrier[0].inverse();
        float worst = 0;
        for (size_t i = 0; i < t.stood().size(); ++i) {
            const auto& d = pushed->drawn[i];
            worst = std::max(worst, (toThen * btVector3(t.stood()[i].x, t.stood()[i].y, t.stood()[i].z) - btVector3(d.x, d.y, d.z)).length());
        }
        if (!(worst < .01f)) std::printf("  worst vertex %.4f units off\n", worst);
        CHECK(worst < .01f);
        const btVector3 start = toThen * t.ray.origin;
        CHECK((start - (body.world({3, 7, 0}) + front * 12)).length() < 1e-2f);
    }

    // The same pose now as then (a body that lay where it was shot): the skirt keeps the shape it has.
    {
        const btVector3 hipDown = body.axes * (down->skin[Body::Hem].getBasis() * btVector3(0, 0, 1));
        const btVector3 on = body.world(down->skin[Body::Hem] * btVector3(0, -6, 4));
        const Earlier e = kept(*down, Body::Hip, on, -hipDown);
        InstanceDamage live, later;
        live.hit(down->view, {on + hipDown * 12, -hipDown, o.length}, o);
        const Json r = later.hit(down->view, onBone(*down, e, o.length), o, &e);
        CHECK(r.value("posed", false) && r.value("resting", 9u) == 0);
        CHECK(alike(live, later, 2) > .98f);
        // Without which way was up, the shape it has now too.
        Earlier unsaid = e;
        unsaid.up = {0, 0, 0};
        InstanceDamage again;
        CHECK(again.hit(down->view, onBone(*down, e, o.length), o, &unsaid).value("resting", 9u) == 0);
        CHECK(alike(live, again, 2) > .98f);
    }

    // Upright then and all but upright now, the skirt swung aside both times: it keeps the shape it has, though the
    // body stood nearer to rest then by a degree or two.
    {
        const btQuaternion swung(btVector3(0, 0, 1), .5f);
        const btTransform tilted = hip * btTransform(btQuaternion(btVector3(0, 1, 0), .04f));
        const auto then = body.stand(hip, chest, swung, still), now = body.stand(tilted, tilted * hip.inverseTimes(chest), swung, still);
        const btVector3 on = body.world(then->skin[Body::Skirt] * btVector3(0, -3, 4)), out = body.axes * (then->skin[Body::Skirt].getBasis() * btVector3(0, 0, 1));
        const Earlier e = kept(*then, Body::Hip, on, -out);
        InstanceDamage live, later;
        live.hit(then->view, {on + out * 12, -out, o.length}, o);
        const Json r = later.hit(now->view, onBone(*now, e, o.length), o, &e);
        CHECK(r.value("posed", false) && r.value("resting", 9u) == 0);
        CHECK(alike(live, later, 2) > .98f);
    }

    // A skirt caught in a shape it has neither now nor at rest: the hole's own game says where its bones were, and the
    // others find it there, through the numbers a result carries it in.
    {
        const auto wild = body.stand(hip, chest, btQuaternion(btVector3(1, 0, 0), -.8f), btQuaternion(btVector3(0, 0, 1), .7f));
        for (int bone : {int(Body::Skirt), int(Body::Hem)}) {
            const btTransform& at = wild->skin[size_t(bone)];
            const btVector3 on = body.world(at * btVector3(0, bone == Body::Skirt ? -2.5f : -6, 4)), out = body.axes * (at.getBasis() * btVector3(0, 0, 1));
            Earlier e = kept(*wild, Body::Hip, on, -out);
            InstanceDamage live, guessed, later;
            const Json shot = live.hit(wild->view, {on + out * 12, -out, o.length}, ragged);
            CHECK(shot["cloth"].is_array() && shot["cloth"].size() >= 24 && shot["cloth"].size() % 8 == 0);
            guessed.hit(down->view, onBone(*down, e, o.length), ragged, &e);
            CHECK(alike(live, guessed, 2) < .9f);
            readCloth(Json::parse(shot["cloth"].dump()), e);
            CHECK(e.word && e.word->all && e.word->bones.size() >= 1 && std::abs(e.word->bones[0].first - bone) <= 1);
            CHECK(e.word->part == 2 && std::abs(e.word->depth * body.unit - shot["tearT"].get<float>()) < .01f && e.word->rule == ruleOf(ragged));
            const Json r = later.hit(down->view, onBone(*down, e, o.length), ragged, &e);
            CHECK(r.value("posed", false) && !r.contains("cloth"));
            const float same = alike(live, later, 2);
            if (!(same > .97f)) std::printf("  wild skirt, bone %d: %.3f alike\n", bone, same);
            CHECK(same > .97f);
            // The edge begins where the shot's own frame says.
            PosedTrace t, turned;
            CHECK(t.pose(down->view, e, o));
            Earlier other = e;
            other.word->shot = e.word->shot * btTransform(btQuaternion(btVector3(1, 0, 0), Pi / 2));
            CHECK(turned.pose(down->view, other, o));
            CHECK(std::abs(t.ray.side.length() - 1) < 1e-3f && std::abs(t.ray.side.dot(t.ray.direction)) < 1e-3f);
            CHECK(std::abs(t.ray.side.dot(turned.ray.side)) < 1e-3f && (t.ray.direction - turned.ray.direction).length() < 1e-3f);
            // A second shot into the same hole cuts nothing more, and still says what lies under it.
            const Json twice = live.hit(wild->view, {on + out * 12, -out, o.length}, ragged);
            CHECK(!twice.contains("shot") && twice["cloth"] == shot["cloth"]);
            // A list that had no room for some bones: those are where the guess has them, not out of the shot's way.
            Earlier full = e;
            full.word->all = false;
            full.word->bones.clear();
            InstanceDamage most;
            CHECK(most.hit(down->view, onBone(*down, full, o.length), ragged, &full).value("posed", false));
            Earlier shorter = full;
            shorter.word->all = true;
            PosedTrace all, some;
            CHECK(all.pose(down->view, full, ragged) && some.pose(down->view, shorter, ragged) && all.told() && some.told());
            all.reach(all.ray, 1, true);
            some.reach(some.ray, 1, true);
            CHECK(all.skinned == body.model->vertices.size() && some.skinned < all.skinned);
        }
        // A hole in the shirt has none of the skirt's bones under it, and nothing else hangs in its way.
        Earlier e = kept(*wild, Body::Hip, body.world({3, 7, 0}), -front);
        InstanceDamage live, later;
        const Json shot = live.hit(wild->view, {body.world({3, 7, 0}) + front * 12, -front, o.length}, o);
        readCloth(shot["cloth"], e);
        CHECK(e.word && e.word->bones.size() == 2);
        for (const auto& [bone, beside] : e.word->bones) CHECK(bone == Body::Hip || bone == Body::Chest);
        later.hit(down->view, onBone(*down, e, o.length), o, &e);
        CHECK(alike(live, later, 0) > .98f);
        // The server's pose a little off what that game drew (an animation a moment apart), its point too: the hole is
        // still the one it painted, and would not be by the server's word alone.
        Earlier off = e;
        off.bones[1] = e.bones[1] * btTransform(btQuaternion(btVector3(0, 1, 0), .12f), btVector3(.8f, 0, 0));
        off.position += btVector3(0, 0, .5f);
        InstanceDamage told, alone;
        told.hit(down->view, onBone(*down, off, o.length), o, &off);
        off.word.reset();
        alone.hit(down->view, onBone(*down, off, o.length), o, &off);
        if (!(alike(live, told, 0) > .98f)) std::printf("  told %.3f, alone %.3f\n", alike(live, told, 0), alike(live, alone, 0));
        CHECK(alike(live, told, 0) > .98f && alike(live, alone, 0) < .9f);
    }

    // The other way round, shot as it lies and painted again on the body standing: the edge goes with the shot it is told.
    {
        const btTransform& at = down->skin[Body::Chest];
        const btVector3 on = body.world(at * btVector3(3, 8, 0)), out = body.axes * (at.getBasis() * btVector3(1, 0, 0));
        Earlier e = kept(*down, Body::Chest, on, -out);
        InstanceDamage live, later;
        readCloth(live.hit(down->view, {on + out * 12, -out, o.length}, ragged)["cloth"], e);
        later.hit(standing->view, onBone(*standing, e, o.length), ragged, &e);
        const float same = alike(live, later, 0);
        if (!(same > .97f)) std::printf("  shot lying: %.3f alike\n", same);
        CHECK(same > .97f);
    }

    // The skirt swung aside, a bare leg hit: no hole then, and none later in a skirt that hangs before it.
    {
        const auto aside = body.stand(hip, chest, btQuaternion(btVector3(0, 0, 1), -1.7f), still);
        const btVector3 leg = body.world({1.5f, -7, 0});
        Earlier e = kept(*aside, Body::Hip, leg, -front);
        InstanceDamage live, guessed, later;
        const Json shot = live.hit(aside->view, {leg + front * 12, -front, o.length}, o);
        CHECK(shot.value("hit", false) && !shot.contains("shot") && shot["cloth"].size() == 16 && shot["cloth"][0] == ClothShot && shot["cloth"][8] == ClothCut);
        CHECK(guessed.hit(down->view, onBone(*down, e, o.length), o, &e).contains("shot"));
        readCloth(shot["cloth"], e);
        CHECK(!later.hit(down->view, onBone(*down, e, o.length), o, &e).contains("shot") && !later.drawState());
        // The word names no bone, for nothing was cut: no triangle has a place in that pose, and none is searched.
        PosedTrace t;
        CHECK(t.pose(down->view, e, o) && t.told() && t.met().hit && !t.met().tear);
        t.reach(t.ray, 1, true);
        for (size_t part = 0; part < t.surface.parts.size(); ++part) {
            size_t searched = 0;
            for (unsigned i = 0; i < t.surface.parts[part].second / 3; ++i) searched += t.surface.drawnTriangles[t.surface.parts[part].first / 3 + i] != 0;
            CHECK(searched == 0);
        }
    }

    // The pose gone, as an older hit's is: the word alone finds the hole on the body as it lies, whatever else has moved.
    {
        const auto wild = body.stand(hip, chest, btQuaternion(btVector3(1, 0, 0), -.8f), btQuaternion(btVector3(0, 0, 1), .7f));
        const btTransform& hem = wild->skin[Body::Hem];
        const btVector3 low = body.world(hem * btVector3(0, -6, 4)), beside = body.axes * (hem.getBasis() * btVector3(0, 0, -1));
        const Ray nowhere{{0, 0, 0}, {0, 0, 1}, o.length};
        for (const Case& c : {cases[0], cases[1], cases[2], cases[3], Case{"skirt, in a shape of its own", 2, Body::Hip, low, beside}}) {
            Earlier e = kept(*wild, c.bone, c.point, c.direction), alone, none;
            InstanceDamage live, later, wider, crossed;
            readCloth(live.hit(wild->view, {c.point - c.direction * 12, c.direction, o.length}, ragged)["cloth"], e);
            alone.word = e.word;
            const Json r = later.hit(down->view, nowhere, ragged, &alone);
            const float same = alike(live, later, c.part);
            if (!(same > .97f)) std::printf("  %s, by the word alone: %.3f alike\n", c.what, same);
            CHECK(r.value("posed", false) && r.contains("shot") && same > .97f);
            // A hole of this game's that reaches further goes as far as the bones it names, and no part of it is guessed.
            Options larger = ragged;
            larger.radius *= 1.5f;
            const Json w = wider.hit(down->view, nowhere, larger, &alone);
            PosedTrace t;
            CHECK(w.value("posed", false) && w.contains("shot") && t.pose(down->view, alone, larger) && t.told());
            t.reach(t.ray, 1, true);
            size_t strange = 0, searched = 0;
            for (size_t i = 0; i < t.surface.drawnTriangles.size(); ++i) if (t.surface.drawnTriangles[i]) {
                searched++;
                for (size_t k = 0; k < 3; ++k) {
                    const Vertex& v = body.model->vertices[body.model->indices[i * 3 + k]];
                    for (size_t j = 0; j < 4; ++j) if (v.weights[j] > .002f && std::none_of(alone.word->bones.begin(), alone.word->bones.end(), [&](const auto& b) { return b.first == v.bones[j]; })) strange++;
                }
            }
            CHECK(searched > 0 && strange == 0);
            // One by another rule is searched for among them.
            alone.word->rule ^= 1;
            const Json other = crossed.hit(down->view, nowhere, ragged, &alone);
            CHECK(other.value("posed", false) && alike(live, crossed, c.part) > .9f);
            // Neither a pose nor a bone to go by: the drawn pose stands in, as it does without a word.
            alone.word->bones.clear();
            CHECK(!t.pose(down->view, alone, ragged) && !t.pose(down->view, none, ragged));
            InstanceDamage drawn;
            CHECK(!drawn.hit(down->view, onBone(*down, e, o.length), ragged, &alone).value("posed", true));
        }
        // What cut nothing, or met nothing, still does neither.
        const auto aside = body.stand(hip, chest, btQuaternion(btVector3(0, 0, 1), -1.7f), still);
        for (const btVector3& at : {body.world({1.5f, -7, 0}), body.world({2.4f, -6, 3.2f})}) {
            Earlier e = kept(*aside, Body::Hip, at, -front), alone;
            InstanceDamage live, later;
            readCloth(live.hit(aside->view, {at + front * 12, -front, o.length}, o)["cloth"], alone);
            const Json r = later.hit(down->view, onBone(*down, e, o.length), o, &alone);
            CHECK(r.value("posed", false) && !r.contains("shot") && !later.drawState());
        }
    }

    // Bones that hold little of a vertex are named too, but for a weight too small to see: without the pose such a bone can be
    // anywhere by now, and what it holds goes to the others.
    for (const float weight : {.0095f, .0019f}) {
        Body thin;
        for (auto& v : thin.model->vertices) if (v.bones[0] == Body::Skirt || v.bones[0] == Body::Hem) { v.bones = {v.bones[0], Body::Chest, Body::Sash, -1}; v.weights = {1 - 2 * weight, weight, weight, 0}; }
        const auto then = thin.stand(hip, chest, btQuaternion(btVector3(1, 0, 0), -.8f), btQuaternion(btVector3(0, 0, 1), .7f));
        const auto now = thin.stand(lying, bent * btTransform(btQuaternion::getIdentity(), btVector3(0, 600, 0)), fallen, limp);
        const btTransform& at = then->skin[Body::Hem];
        const btVector3 on = thin.world(at * btVector3(0, -6, 4)), out = thin.axes * (at.getBasis() * btVector3(0, 0, 1));
        InstanceDamage live, later;
        Earlier alone;
        readCloth(live.hit(then->view, {on + out * 12, -out, o.length}, o)["cloth"], alone);
        CHECK(alone.word && alone.word->all && alone.word->bones.size() == (weight > .005f ? 3u : 1u));
        later.hit(now->view, {{0, 0, 0}, {0, 0, 1}, o.length}, o, &alone);
        const float same = alike(live, later, 2);
        if (!(same > .97f)) std::printf("  weights of %.4f: %.3f alike\n", weight, same);
        CHECK(same > .97f);
    }

    // The cloth's very edge: the numbers a word carries are rounded, and the line that met the rim passes it by a hair's
    // breadth when it is traced again. The depth the first trace found finds every hole there.
    {
        const auto wild = body.stand(hip, chest, btQuaternion(btVector3(1, 0, 0), -.8f), btQuaternion(btVector3(0, 0, 1), .7f));
        const btTransform& at = wild->skin[Body::Hem];
        int met = 0, back = 0, slipped = 0;
        for (int k = 0; k < 64; ++k) {
            const float a = 2 * Pi * (float(k) + .5f) / 64;
            const btVector3 radial(std::cos(a), 0, std::sin(a));
            const btVector3 on = body.world(at * (radial * 4 + btVector3(0, -7.9995f, 0))), out = body.axes * (at.getBasis() * radial);
            InstanceDamage live, later, searched;
            const Json shot = live.hit(wild->view, {on + out * 12, -out, o.length}, ragged);
            if (!(std::abs(shot.value("tearT", 0.f) - 12) < .1f)) continue;   // another fold lay before it
            met++;
            Earlier e = kept(*wild, Body::Hip, on, -out);
            readCloth(shot["cloth"], e);
            later.hit(down->view, onBone(*down, e, o.length), ragged, &e);
            back += alike(live, later, 2) > .97f;
            e.word->rule ^= 1;   // a word that does not answer: the cut is looked for
            searched.hit(down->view, onBone(*down, e, o.length), ragged, &e);
            slipped += alike(live, searched, 2) < .5f;
        }
        if (back != met || slipped < 5) std::printf("  the rim: %d shots, %d back, %d slipped when searched\n", met, back, slipped);
        CHECK(met > 40 && back == met && slipped >= 5);
    }

    // A hole of this game's that reaches further than the painting game's did: the bones that game named are where it had
    // them, and cloth on others, which it never spoke of, is in the hole's way again. One as large, or smaller, keeps to it.
    {
        const auto wild = body.stand(hip, chest, btQuaternion(btVector3(1, 0, 0), -.8f), btQuaternion(btVector3(0, 0, 1), .7f));
        const btTransform& at = wild->skin[Body::Hem];
        const btVector3 on = body.world(at * btVector3(0, -6.9f, 4)), out = body.axes * (at.getBasis() * btVector3(0, 0, 1));
        Earlier e = kept(*wild, Body::Hip, on, -out);
        InstanceDamage live;
        readCloth(live.hit(wild->view, {on + out * 12, -out, o.length}, o)["cloth"], e);
        CHECK(e.word && e.word->all && e.word->bones.size() == 1 && e.word->bones[0].first == Body::Hem);
        auto searched = [&](const Options& with) {
            PosedTrace t;
            CHECK(t.pose(down->view, e, with) && t.told());
            t.reach(t.ray, 1, true);
            if (t.surface.drawnTriangles.empty()) return true;
            for (unsigned i = 0; i < t.surface.parts[2].second / 3; ++i) if (!t.surface.drawnTriangles[t.surface.parts[2].first / 3 + i]) return false;
            return true;
        };
        Options smaller = o, larger = o, darker = o, deeper = o, layers = o;
        smaller.radius *= .5f; larger.radius *= 3; darker.fringe = 4; deeper.depth = 9;
        CHECK(!searched(o) && !searched(smaller) && searched(larger) && searched(darker) && searched(deeper));
        e.word->firstPartOnly = true;
        layers.firstPartOnly = true;
        CHECK(searched(o) && !searched(layers));
        // The skirt's upper half, on its other bone, takes part in the larger hole.
        e.word->firstPartOnly = false;
        InstanceDamage wide, narrow;
        const Json w = wide.hit(down->view, onBone(*down, e, o.length), larger, &e);
        CHECK(w.contains("shot") && narrow.hit(down->view, onBone(*down, e, o.length), o, &e).contains("shot"));
        CHECK(alike(live, narrow, 2) > .97f);
    }

    // A word by another rule of what tears: a player who lets every part tear finds the leg's hole, where the painting game
    // cut nothing, with every piece of cloth in its place; one who does not finds none where that game had cut the leg.
    {
        const auto aside = body.stand(hip, chest, btQuaternion(btVector3(0, 0, 1), -1.7f), still);
        const btVector3 leg = body.world({1.5f, -7, 0});
        Options every = o;
        every.tearable = Tearable::Every;
        InstanceView then = aside->view, now = down->view;
        then.surface.tearableParts = now.surface.tearableParts = {1, 1, 1, 1};
        Earlier e = kept(*aside, Body::Hip, leg, -front), other = e;
        InstanceDamage plain, all, plainLater, allLater, crossed, back;
        readCloth(plain.hit(aside->view, {leg + front * 12, -front, o.length}, o)["cloth"], e);
        readCloth(all.hit(then, {leg + front * 12, -front, o.length}, every)["cloth"], other);
        CHECK(e.word && other.word && e.word->part == -1 && other.word->part == 3 && e.word->rule != other.word->rule);
        CHECK(!plainLater.hit(down->view, onBone(*down, e, o.length), o, &e).contains("shot"));
        allLater.hit(now, onBone(*down, other, o.length), every, &other);
        CHECK(alike(all, allLater, 3) > .98f);
        PosedTrace t;
        CHECK(t.pose(now, e, every) && !t.told());
        t.reach(t.ray, 1, true);
        CHECK(t.skinned == body.model->vertices.size());
        // The skirt hangs as at rest there, before the leg: that game never said how it hung.
        CHECK(crossed.hit(now, onBone(*down, e, o.length), every, &e).contains("shot"));
        const Json none = back.hit(aside->view, onBone(*aside, other, o.length), o, &other);
        CHECK(none.value("hit", false) && none.value("posed", false) && !none.contains("shot"));
    }

    // A shot that met nothing as it happened makes no hole later, where the server's word alone would make one.
    {
        const auto aside = body.stand(hip, chest, btQuaternion(btVector3(0, 0, 1), -1.7f), still);
        const btVector3 air = body.world({2.4f, -6, 3.2f});
        Earlier e = kept(*aside, Body::Hip, air, -front);
        InstanceDamage live, guessed, later;
        const Json shot = live.hit(aside->view, {air + front * 12, -front, o.length}, o);
        CHECK(!shot.value("hit", true) && shot["cloth"].size() == 16);
        CHECK(guessed.hit(down->view, onBone(*down, e, o.length), o, &e).contains("shot"));
        readCloth(shot["cloth"], e);
        const Json r = later.hit(down->view, onBone(*down, e, o.length), o, &e);
        CHECK(!r.value("hit", true) && r.value("posed", false) && !later.drawState());
    }

    // A part that could not be painted, the runtime having no room for its mask: what moves it is not known to the word.
    {
        fake.failCreate = true;
        InstanceDamage d;
        Earlier e;
        const Json shot = d.hit(standing->view, {body.world({3, 7, 0}) + front * 12, -front, o.length}, o);
        fake.failCreate = false;
        readCloth(shot["cloth"], e);
        CHECK(shot.contains("error") && !shot.contains("shot") && e.word && e.word->part == 0 && !e.word->all && e.word->bones.empty());
    }

    // A bone under the hole whose place the numbers cannot hold: the word says that not every bone is in it.
    {
        InstanceView strange = standing->view;
        auto apart = std::make_shared<Posing>(*strange.posing);
        apart->bones[Body::Chest].getOrigin() += btVector3(200, 0, 0);
        strange.posing = apart;
        const Ray at{body.world({3, 7, 0}) + front * 12, -front, o.length};
        Earlier whole, partly;
        InstanceDamage a, b;
        readCloth(a.hit(standing->view, at, o)["cloth"], whole);
        readCloth(b.hit(strange, at, o)["cloth"], partly);
        CHECK(whole.word && whole.word->all && whole.word->bones.size() == 2);
        CHECK(partly.word && !partly.word->all && partly.word->bones.size() == 1 && partly.word->bones[0].first == Body::Hip);
    }

    // The rule's number: the same for the same choice however it is listed, another for another choice.
    {
        Options a, b;
        a.tearable = b.tearable = Tearable::Listed;
        a.parts = {3, 1, 300}; b.parts = {300, 3, 1, 1};
        std::set<int> rules = {ruleOf(Options{}), ruleOf(a)};
        CHECK(ruleOf(a) == ruleOf(b) && ruleOf(Options{}) == ruleOf(o));
        b.parts = {300, 3};
        rules.insert(ruleOf(b));
        b.tearable = Tearable::Every;
        rules.insert(ruleOf(b));
        b.through = 2;
        rules.insert(ruleOf(b));
        CHECK(rules.size() == 5 && *rules.begin() >= 0 && *rules.rbegin() <= 32767);
    }

    // What a server or a copy may pass on is read strictly.
    {
        auto refused = [](const char* text) { Earlier e; try { readCloth(Json::parse(text), e); return false; } catch (const std::exception&) { return true; } };
        const std::string shot = "65535,0,0,0,0,0,0,32767", cut = "65534,256,512,2,7,3,64,128", bone = "3,0,0,0,0,0,0,32767";
        auto with = [&](const std::string& rows) { return refused(("[" + rows + "]").c_str()); };
        CHECK(!refused("[]") && !refused("{}") && !with(shot + "," + cut) && !with(shot + "," + cut + "," + bone));
        CHECK(refused("{\"a\":1}") && refused("7") && with(shot) && with(bone) && with(shot + "," + bone) && with(cut + "," + shot) && with(shot + "," + cut + "," + shot) && with(shot + "," + cut + "," + cut));
        for (const char* bad : {"3,0,0,0,0,0,0", "-1,0,0,0,0,0,0,32767", "3,.5,0,0,0,0,0,32767", "3,0,0,0,0,0,0,0", "3,0,0,40000,0,0,0,32767", "3,0,0,0,0,0,0,\"x\""}) CHECK(with(shot + "," + cut + "," + bad));
        for (const char* bad : {"65534,-1,512,2,7,3,64,128", "65534,256,-1,2,7,3,64,128", "65534,256,512,-2,7,3,64,128", "65534,256,512,2,-1,3,64,128", "65534,256,512,2,7,-1,64,128", "65534,256,512,2,7,8,64,128",
                                "65534,256,512,2,7,2,64,128", "65534,256,512,2,7,3,-1,128", "65534,256,512,2,7,3,64,-1"}) CHECK(with(shot + "," + std::string(bad)));
        std::string many = shot + "," + cut;
        for (size_t i = 2; i < MaxClothPerHit; ++i) many += "," + bone;
        CHECK(!with(many) && with(many + "," + bone));
        Earlier e;
        readCloth(Json::parse("[" + shot + "," + cut + "," + bone + "]"), e);
        CHECK(e.word && e.word->first == 1 && e.word->depth == 2 && e.word->part == 2 && e.word->rule == 7 && e.word->met && e.word->all && !e.word->firstPartOnly && e.word->reach == .25f && e.word->behind == .5f);
        CHECK(e.word->bones.size() == 1 && e.word->bones[0].first == 3);
        readCloth(Json::parse("[" + shot + ",65534,0,0,-1,7,4,0,0]"), e);
        CHECK(e.word && e.word->part == -1 && !e.word->met && !e.word->all && e.word->firstPartOnly && e.word->bones.empty());
        readCloth(Json::array(), e);
        CHECK(!e.word);
    }

    // A shot that struck bare skin then paints nothing, though on the lying body its line meets cloth.
    {
        const btVector3 below = body.world({1.5f, -9, 0});
        const Earlier e = kept(*standing, Body::Hip, below, -front);
        const Ray cloth{body.world(down->skin[Body::Chest] * btVector3(9, 8, 0)), body.axes * (down->skin[Body::Chest].getBasis() * btVector3(-1, 0, 0)), 40};
        InstanceDamage plain, later;
        CHECK(plain.hit(down->view, cloth, o).contains("shot"));
        const Json r = later.hit(down->view, cloth, o, &e);
        CHECK(r.value("hit", false) && r.value("posed", false) && !r.contains("shot") && !later.drawState());
    }

    // A bone the server did not know: it stands beside its parent as it does now. A hit on it cannot be posed, nor one on
    // a view without a carrier: then the ray on the pose drawn now stands in.
    {
        Earlier e = kept(*standing, Body::Hip, body.world({3.2f, -5, 2.4f}), -side);
        e.known[1] = 0;
        PosedTrace t;
        CHECK(t.pose(down->view, e, o));
        t.reach(t.ray, 2, true);
        const size_t collar = 48 * 16 + 5;   // the shirt's top row, all on the chest
        const auto& d = down->drawn[collar];
        CHECK((btVector3(t.stood()[collar].x, t.stood()[collar].y, t.stood()[collar].z) - btVector3(d.x, d.y, d.z)).length() < 1e-2f);
        e.bone = 1;
        CHECK(!t.pose(down->view, e, o));
        InstanceDamage later;
        const Ray cloth{body.world(down->skin[Body::Chest] * btVector3(9, 8, 0)), body.axes * (down->skin[Body::Chest].getBasis() * btVector3(-1, 0, 0)), 40};
        const Json r = later.hit(down->view, cloth, o, &e);
        CHECK(r.contains("shot") && !r.value("posed", true));
        InstanceView bare = down->view;
        bare.posing = nullptr;
        e.known[1] = 1;
        CHECK(!later.hit(bare, cloth, o, &e).value("posed", true));
    }

    // Holes painted on either body come back in a rebuild as they were, whatever pose it has by then.
    {
        const Earlier e = kept(*standing, Body::Hip, body.world({3, 7, 0}), -front);
        InstanceDamage later;
        const uint64_t id = later.hit(down->view, onBone(*down, e, o.length), o, &e).value("shot", uint64_t(0));
        const auto painted = fake.masks[later.drawState()->find(0)->mask];
        later.hit(standing->view, {body.world({-9, 3, 0}), front, 40}, o);
        CHECK(fake.masks[later.drawState()->find(0)->mask] != painted);
        later.rebuild({id});
        CHECK(fake.masks[later.drawState()->find(0)->mask] == painted);
    }
    overrideMaskApi(nullptr);
}

// A character as the game has it: a carrier that moves, fabric on bones the physics swings, the drawn mesh of its instance.
// A hit is told by its carrier bone, as a server tells it; painted as it happens, then again from its word and the pose the
// server kept, the body somewhere else by then.
void testRealCharacter(const char* fixture) {
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    const auto model = parse(readFile(fixture));
    World host;
    auto& p = host.get(host.create(model, {{"backend", "source"}, {"presentationDriven", true}, {"secondaryBackend", "cpu_mt_v2"}, {"secondaryCollision", 0}}));
    const auto& rig = *p.sourceRig;
    size_t fabric = 0;
    while (fabric < model->materials.size() && model->materials[fabric].name != "Fabric") fabric++;
    CHECK(fabric < model->materials.size());
    // Before its carrier has shown a pose the shot the game gives is all there is.
    Earlier none;
    none.bone = 0;
    const Ray given = ray({1, 2, 3}, {0, 1, 0}, 32);
    CHECK((drawnShot(p, none, given).origin - given.origin).length() == 0 && (drawnShot(p, none, given).direction - given.direction).length() == 0);
    int frame = 0;
    float size = 1;   // of the carrier's root, and so of all of it
    auto place = [&](int f) {
        const float t = float(f) / 60;
        return btTransform(btQuaternion(btVector3(0, 0, 1), 1.3f * std::sin(t * 2.1f)) * btQuaternion(btVector3(0, 1, 0), .8f * std::sin(t * 3.3f)), btVector3(400 + 60 * std::sin(t * 1.7f), -250, 80 + 15 * std::sin(t * 4)));
    };
    auto show = [&] {
        std::vector<btTransform> pose;
        for (const auto& bone : rig.bones) pose.push_back(place(frame) * bone.rest);
        ++frame;
        std::vector<btVector3> scales(rig.bones.size(), btVector3(1, 1, 1));
        scales[0] *= size;
        p.submitPresentationPose(pose, scales, frame / 60., uint64_t(frame));
        p.secondary->waitAsyncIdle();
        p.stepSource();
        p.ensureSnapshot();
    };
    for (int i = 0; i < 30; ++i) show();
    struct Told { Earlier hit; std::unique_ptr<InstanceDamage> live = std::make_unique<InstanceDamage>(); uint32_t seed = 0; };
    std::vector<Told> hits;
    Options o = roundHole(.8f);
    o.fray = .3f;
    o.length = 32;
    const auto& part = model->materials[fabric];
    int beside = 0;
    for (unsigned t = 0; t < part.count / 3; ++t) {
        for (int i = 0; i < 4; ++i) show();
        auto corner = [&](unsigned k) { const auto& v = p.snapshot->vertices[model->indices[part.first + t * 3 + k]]; return btVector3(v.x, v.y, v.z); };
        const btVector3 a = corner(0), b = corner(1), c = corner(2), on = a * .3f + b * .3f + c * .4f, across = (b - a).cross(c - a);
        if (across.length() < 1e-3f) continue;
        const btVector3 into = -across.normalized();
        // The server's word: its nearest bone, the hit beside it, the other bones, which way was up.
        Told told;
        Earlier& e = told.hit;
        const auto& carrier = p.presentationBones;
        e.bone = 0;
        for (size_t k = 1; k < carrier.size(); ++k) if ((carrier[k].getOrigin() - on).length2() < (carrier[size_t(e.bone)].getOrigin() - on).length2()) e.bone = int(k);
        for (const auto& bone : carrier) { e.bones.push_back(carrier[0].inverseTimes(bone)); e.known.push_back(1); }
        e.up = carrier[0].getBasis().transpose() * btVector3(0, 0, 1);
        e.position = carrier[size_t(e.bone)].inverse() * on;
        e.direction = carrier[size_t(e.bone)].getBasis().transpose() * into;
        o.seed = told.seed = 7 + t;
        // The game's own bones have gone on since the pose that is drawn: a shot from those lands beside the hole.
        const btTransform ahead = place(frame + 5) * place(frame - 1).inverse();
        const Ray late{ahead * (on - into * 12), ahead.getBasis() * into, o.length}, shot = drawnShot(p, e, late);
        CHECK((shot.origin - (on - into * 12)).length() < .02f && (shot.direction - into).length() < 1e-3f && shot.length == o.length);
        const Json r = told.live->hit(p, shot, o);
        CHECK(r.contains("shot") && r.contains("cloth") && std::abs(r.value("t", 0.f) - 12) < .02f);
        InstanceDamage aside;
        aside.hit(p, late, o);
        beside += !(alike(*told.live, aside, unsigned(fabric)) > .5f);
        readCloth(r["cloth"], e);
        CHECK(e.word && e.word->all && !e.word->bones.empty() && e.word->part == int(fabric));
        hits.push_back(std::move(told));
    }
    CHECK(hits.size() > 20 && beside > int(hits.size()) / 2);
    for (int i = 0; i < 45; ++i) show();
    float worst = 1;
    for (const auto& told : hits) {
        o.seed = told.seed;
        InstanceDamage later;
        const Json r = later.hit(p, drawnShot(p, told.hit, given), o, &told.hit);
        CHECK(r.value("posed", false) && r.contains("shot"));
        worst = std::min(worst, alike(*told.live, later, unsigned(fabric)));
        // And by the word alone.
        Earlier alone;
        alone.word = told.hit.word;
        InstanceDamage bare;
        CHECK(bare.hit(p, given, o, &alone).value("posed", false));
        worst = std::min(worst, alike(*told.live, bare, unsigned(fabric)));
    }
    if (!(worst > .95f)) std::printf("  a real character: %.3f alike at worst, %d of %zu shots beside their hole from the bones ahead\n", worst, beside, hits.size());
    CHECK(worst > .95f);
    // Drawn with a bone's scale: the boxes that sort out which triangles a shot can meet are scaled with them, for a shot at
    // the body as it stands and for one painted again.
    size = 2.5f;
    for (int i = 0; i < 40; ++i) show();
    CHECK(!p.bonePost.empty());
    // Each chunk's box holds what hangs on its bone alone, where it is drawn or stood.
    int held = 0, lost = 0;
    auto boxed = [&](PosedChunks& boxes, std::span<const DrawVertex> at, std::span<const uint8_t> drawn) {
        for (size_t c = 0; c < boxes.index.chunks.size(); ++c) {
            const auto& chunk = boxes.index.chunks[c];
            btVector3 lo, hi;
            if (!boxes.box(c, lo, hi)) continue;
            for (uint32_t i = 0; i < chunk.count * 3; ++i) {
                const uint32_t t = boxes.index.triangles[chunk.first + i / 3], n = model->indices[size_t(t) * 3 + i % 3];
                if (!drawn.empty() && !drawn[t]) continue;
                const Vertex& r = model->vertices[n];
                float own = 0;
                for (size_t j = 0; j < 4; ++j) own += r.bones[j] == chunk.bone ? r.weights[j] : 0;
                if (own < .999f) continue;
                const btVector3 q(at[n].x, at[n].y, at[n].z);
                held++;
                for (int axis = 0; axis < 3; ++axis) lost += q[axis] < lo[axis] - .01f || q[axis] > hi[axis] + .01f;
            }
        }
    };
    {
        const auto v = view(p, &o);
        PosedChunks boxes(*v.index, v.bones);
        boxed(boxes, v.surface.vertices, {});
        CHECK(held > 20 && lost == 0);
    }
    std::vector<Earlier> words;
    Options full = o;
    full.exhaustive = true;
    int same = 0, met = 0;
    for (unsigned t = 0; t < part.count / 3; ++t) {
        auto corner = [&](unsigned k) { const auto& v = p.snapshot->vertices[model->indices[part.first + t * 3 + k]]; return btVector3(v.x, v.y, v.z); };
        const btVector3 a = corner(0), b = corner(1), c = corner(2), on = (a + b + c) / 3, across = (b - a).cross(c - a);
        if (across.length() < 1e-3f) continue;
        InstanceDamage culled, all;
        const Ray shot{on + across.normalized() * 12, -across.normalized(), o.length};
        const Json r = culled.hit(p, shot, o);
        all.hit(p, shot, full);
        met += r.contains("shot");
        same += alike(culled, all, unsigned(fabric)) > .9999f;
        auto v = view(p, &o);
        v.posing = posing(p);
        Earlier alone;
        readCloth(r["cloth"], alone);
        PosedTrace trace;
        CHECK(trace.pose(v, alone, o));
        trace.reach(trace.ray, 1, false);
        const size_t some = trace.skinned;
        trace.reach(trace.ray, 1, true);
        CHECK(some > 0 && some <= trace.skinned);
        InstanceDamage again, whole;
        again.hit(p, given, o, &alone);
        whole.hit(p, given, full, &alone);
        CHECK(alike(culled, again, unsigned(fabric)) > .95f && alike(again, whole, unsigned(fabric)) > .9999f);
        words.push_back(alone);
    }
    CHECK(met > 20 && same == met);
    // And once she has moved on.
    for (int i = 0; i < 45; ++i) show();
    held = 0;
    for (const auto& word : words) {
        auto v = view(p, &o);
        v.posing = posing(p);
        PosedTrace trace;
        CHECK(trace.pose(v, word, o));
        trace.reach(trace.ray, 1, true);
        boxed(*trace.chunks, trace.stood(), trace.surface.drawnTriangles);
    }
    if (lost) std::printf("  a scaled character: %d of %d corners outside their boxes\n", lost, held);
    CHECK(held > 100 && lost == 0);
    overrideMaskApi(nullptr);
}

// A made-up person at rest, 70 units tall along y and standing at x = z = 0: tubes of clothing and skin round it, one inside
// the other, and sheets beside them. Rest and drawn places are one here.
struct Person {
    Mesh mesh;
    std::vector<btVector3> normals;
    std::vector<uint8_t> swinging, tears, shown, passed;
    std::vector<BodyShape::Segment> core{{btVector3(0, 0, 0), btVector3(0, 70, 0)}};
    ChunkIndex index;
    std::shared_ptr<const BodyShape> shape;

    // A tube round (x, z); its outside faces out, or in for a lining.
    void tube(const char* name, float radius, bool tearable, float low = 0, float high = 70, float x = 0, float z = 0, bool lining = false, bool swings = false, int fine = 1) {
        const size_t before = mesh.vertices.size(), first = mesh.triangles();
        const float turn = lining ? -2 * Pi : 2 * Pi;
        mesh.grid(name, 48 * fine, 35 * fine, [=](float s, float t) { return btVector3(x + radius * std::cos(turn * s), low + (high - low) * t, z + radius * std::sin(turn * s)); },
                  [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < mesh.vertices.size(); ++i) {
            const btVector3& r = mesh.rest[i];
            normals.push_back(btVector3(r.x() - x, 0, r.z() - z) / (lining ? -radius : radius));
        }
        add(first, tearable, swings);
    }
    // A sheet at this x, 16 wide, whose outside faces towards +x (or -x).
    void sheet(const char* name, float x, bool tearable, bool swings = false, bool back = false) {
        const size_t before = mesh.vertices.size(), first = mesh.triangles();
        const float turn = back ? -1.f : 1.f;
        mesh.grid(name, 16, 35, [=](float s, float t) { return btVector3(x, 70 * t, turn * (-8 + 16 * s)); }, [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < mesh.vertices.size(); ++i) normals.push_back({turn, 0, 0});
        add(first, tearable, swings);
    }
    void add(size_t first, bool tearable, bool swings) {
        swinging.resize(mesh.triangles(), 0);
        if (swings) std::fill(swinging.begin() + ptrdiff_t(first), swinging.end(), uint8_t(1));
        tears.push_back(tearable); shown.push_back(1); passed.push_back(0);
    }
    void finish() {
        index = mesh.index();
        shape = std::make_shared<const BodyShape>(mesh.rest.data(), normals.data(), sizeof(btVector3), mesh.rest.size(), mesh.indices, swinging, core);
    }
    Surface surface() const {
        Surface s = mesh.surface();
        s.tearableParts = tears; s.visibleParts = shown; s.passableParts = passed;
        return s;
    }
    InstanceView view() const {
        InstanceView v = viewOf(mesh, index);
        v.surface = surface();
        v.body = shape;
        return v;
    }
    // A wall 12 wide from one height to another, at x(y), whose outside faces towards +x (way 1) or -x (-1).
    template <class X> void wall(const char* name, float way, float low, float high, X x) {
        const size_t before = mesh.vertices.size(), first = mesh.triangles();
        mesh.grid(name, 48, std::max(int((high - low) * 4), 1), [=](float s, float t) { const float y = low + (high - low) * t; return btVector3(x(y), y, way * (-6 + 12 * s)); }, [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < mesh.vertices.size(); ++i) {
            const float y = mesh.rest[i].y(), slope = (x(y + .01f) - x(y - .01f)) / .02f;
            normals.push_back(btVector3(way, std::abs(slope) < 5 ? -way * slope : 0.f, 0).normalized());
        }
        add(first, true, false);
    }
    // The triangle of a part whose outside faces most this way, half way up and in the middle.
    uint32_t facing(unsigned part, const btVector3& way) const {
        uint32_t best = 0;
        float most = -1e30f;
        for (unsigned i = mesh.parts[part].first; i < mesh.parts[part].first + mesh.parts[part].second; i += 3) {
            const uint32_t t = i / 3;
            const btVector3 out = shape->outward(t);
            const btVector3 middle = shape->centre(t);
            const float score = out.dot(way) / out.length() - std::abs(middle.y() - 35) * .01f - middle.cross(way.normalized()).length() * .001f;
            if (score > most) { most = score; best = t; }
        }
        return best;
    }
    Beneath opens(unsigned part, const btVector3& way = {1, 0, 0}) const { return shape->beneath(surface(), facing(part, way)); }
};

void testBeneath() {
    {   // A coat is all there is of the body, whichever way one looks at it, but its lining faces the inside.
        Person p;
        p.tube("coat", 5, true);
        p.tube("coat lining", 5, true, 0, 70, 0, 0, true);
        p.finish();
        CHECK(std::abs(p.shape->unit() - 1) < .05f);
        for (const btVector3& way : {btVector3(1, 0, 0), btVector3(-1, 0, 0), btVector3(0, 0, 1), btVector3(.7f, 0, -.7f)}) {
            CHECK(p.opens(0, way) == Beneath::Hollow);
            CHECK(p.opens(1, way) == Beneath::Inside);
        }
        // Without its lining, too: the far side is met from its inside.
        p.shown[1] = 0;
        CHECK(p.opens(0) == Beneath::Hollow);
    }
    {   // Skin under it, or a shirt over nothing: the coat has something beneath it, the shirt nothing.
        Person p;
        p.tube("coat", 5, true);
        p.tube("skin", 4.4f, false);
        p.tube("shirt", 4.7f, true);
        p.finish();
        CHECK(p.opens(0) == Beneath::Body);
        CHECK(p.opens(2) == Beneath::Body);
        p.shown[1] = 0;   // the skin is not worn: only what is seen lies beneath
        CHECK(p.opens(0) == Beneath::Body);
        CHECK(p.opens(2) == Beneath::Hollow);
        p.shown[2] = 0;
        CHECK(p.opens(0) == Beneath::Hollow);
        // What the renderer leaves out of the skin is not there either.
        p.shown = {1, 1, 0};
        std::vector<uint8_t> drawn(p.mesh.triangles(), 1);
        for (unsigned t = p.mesh.parts[1].first / 3; t < (p.mesh.parts[1].first + p.mesh.parts[1].second) / 3; ++t) drawn[t] = 0;
        Surface s = p.surface();
        CHECK(p.shape->beneath(s, p.facing(0, {1, 0, 0})) == Beneath::Body);
        s.drawnTriangles = drawn;
        CHECK(p.shape->beneath(s, p.facing(0, {1, 0, 0})) == Beneath::Hollow);
    }
    {   // A flap over a lined coat over nothing: the coat with its lining is a thin sheet, as the body's other side is, but
        // it lies before the body's middle. The coat is the body, seen from the front and through its own lining's far side.
        Person p;
        p.tube("flap", 7, true);
        p.tube("coat", 5, true);
        p.tube("coat lining", 4.8f, true, 0, 70, 0, 0, true);
        p.finish();
        for (const btVector3& way : {btVector3(1, 0, 0), btVector3(0, 0, -1)}) {
            CHECK(p.opens(0, way) == Beneath::Body);
            CHECK(p.opens(1, way) == Beneath::Hollow);
            CHECK(p.opens(2, way) == Beneath::Inside);
        }
    }
    {   // A lined coat that stands two units off the skin: its own lining is no bag's wall, and the skin lies beneath it.
        // The same where the line of the body is not known.
        Person p;
        p.tube("coat", 5, true);
        p.tube("coat lining", 4.9f, true, 0, 70, 0, 0, true);
        p.tube("skin", 3, false);
        p.finish();
        CHECK(p.opens(0) == Beneath::Body);
        p.core.clear();
        p.finish();
        CHECK(p.opens(0) == Beneath::Body);
        p.shown[2] = 0;
        CHECK(p.opens(0) == Beneath::Hollow);
    }
    {   // A padded coat, whose inside lies an inch and a half behind its outside, over nothing is the body, and over skin has
        // the skin beneath it. Its inside never opens onto anything.
        for (const bool skin : {false, true}) {
            Person p;
            p.tube("coat", 5, true);
            p.tube("coat inside", 3.4f, true, 0, 70, 0, 0, true);
            if (skin) p.tube("skin", 2.8f, false);
            p.finish();
            CHECK(p.opens(0) == (skin ? Beneath::Worn : Beneath::Hollow));
            CHECK(p.opens(1) == Beneath::Inside);
        }
        // The finger of a glove is thinner than any lining, and still the body where a finger's bones run through it.
        Person p;
        p.tube("glove", .35f, true);
        p.finish();
        CHECK(p.opens(0) == Beneath::Hollow);
    }
    {   // Two layers of cloth in one place are cut together: neither lies beneath the other. Skin in the cloth's place is
        // there, whichever of the two lies a hair's breadth further out.
        Person p;
        p.tube("coat", 5, true);
        p.tube("print", 5.04f, true);
        p.finish();
        CHECK(p.opens(0) == Beneath::Hollow && p.opens(1) == Beneath::Hollow);
        for (const float radius : {4.96f, 5.04f}) {
            Person q;
            q.tube("stocking", 5, true);
            q.tube("leg", radius, false);
            q.finish();
            CHECK(q.opens(0) == Beneath::Body);
        }
    }
    {   // A flap of two sheets, close together or well apart, is worn over the coat behind it.
        for (const float inside : {7.6f, 6.f}) {
            Person p;
            p.tube("flap", 9, true);
            p.tube("flap inside", inside, true, 0, 70, 0, 0, true);
            p.tube("coat", 5, true);
            p.finish();
            CHECK(p.opens(0) == Beneath::Worn);
            CHECK(p.opens(1) == Beneath::Inside && p.opens(2) == Beneath::Hollow);
        }
    }
    {   // A collar's upper edge faces up, along the cloth. What lies beneath it is the neck, not the length of the collar.
        Person p;
        p.tube("collar", 5, true, 0, 60);
        p.tube("collar lining", 4.5f, true, 0, 60, 0, 0, true);
        const size_t before = p.mesh.vertices.size(), first = p.mesh.triangles();
        p.mesh.grid("edge", 48, 1, [](float s, float t) { const float r = 5 - .5f * t; return btVector3(r * std::cos(2 * Pi * s), 60, r * std::sin(2 * Pi * s)); }, [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < p.mesh.vertices.size(); ++i) p.normals.push_back({0, 1, 0});
        p.add(first, true, false);
        p.tube("neck", 4, false);
        p.finish();
        const uint32_t edge = p.mesh.parts[2].first / 3;
        CHECK(p.shape->outward(edge).normalized().y() > .99f && p.shape->beneath(p.surface(), edge) == Beneath::Body);
    }
    {   // The slanted under side of a hood. Straight in from it a line goes up through the hood and out over the shoulders,
        // which is the way through a body; towards the body it leaves the hood and comes to the coat it is worn over.
        for (const bool coat : {true, false}) {
            Person p;
            p.tube("coat", 5, true, 0, 34);
            p.tube("body", .2f, false, 0, 70, 0, 40);   // far aside: the person's height
            p.wall("hood", 1, 30, 34, [](float y) { return 12 - (y - 30) * .75f; });
            p.wall("hood, its other side", -1, 28, 50, [](float y) { return y > 34.4f ? 4.f : 7.f; });
            for (size_t i = 0; i < p.normals.size(); ++i) if (p.mesh.rest[i].x() > 8.9f && p.mesh.rest[i].z() < 7) p.normals[i] = btVector3(.8f, -.6f, 0);
            p.shown[0] = coat;
            p.finish();
            uint32_t middle = p.mesh.parts[2].first / 3;
            for (uint32_t t = middle; t < (p.mesh.parts[2].first + p.mesh.parts[2].second) / 3; ++t) if ((p.shape->centre(t) - btVector3(10.5f, 32, 0)).length2() < (p.shape->centre(middle) - btVector3(10.5f, 32, 0)).length2()) middle = t;
            CHECK(p.shape->beneath(p.surface(), middle) == (coat ? Beneath::Worn : Beneath::Hollow));
        }
    }
    {   // What the physics swings is no body, nor what is wider than any; a sheet with nothing behind it opens onto nothing,
        // and one whose back is turned to the outside is an inside, swinging or not.
        Person p;
        p.tube("skirt", 5, true, 0, 70, 0, 0, false, true);
        p.sheet("cape", -30, true);
        p.sheet("banner", 40, true);
        p.tube("skirt lining", 4.9f, true, 0, 70, 0, 0, true, true);
        p.finish();
        CHECK(p.opens(0) == Beneath::Open);
        CHECK(p.opens(1) == Beneath::Inside);
        CHECK(p.opens(2) == Beneath::Open);
        CHECK(p.opens(3) == Beneath::Inside);
        Person tent;
        tent.tube("tent", 14, true);
        tent.finish();
        CHECK(tent.opens(0) == Beneath::Open);
    }
    {   // A coat of a few large triangles with a strap behind the middle of one: it is the body beside the strap, and only a
        // shirt as wide as the triangle leaves nothing to show.
        for (const float width : {.5f, 6.f}) {
            Person p;
            const size_t before = p.mesh.vertices.size();
            p.mesh.grid("coat", 3, 14, [](float s, float t) { return btVector3(5, 70 * t, -6 + 12 * s); }, [](float s, float t) { return UV{s, t}; });
            for (size_t i = before; i < p.mesh.vertices.size(); ++i) p.normals.push_back({1, 0, 0});
            p.add(0, true, false);
            p.wall("coat, its back", -1, 0, 70, [](float) { return -5.f; });
            const btVector3 middle = (p.mesh.rest[p.mesh.indices[0]] + p.mesh.rest[p.mesh.indices[1]] + p.mesh.rest[p.mesh.indices[2]]) / 3.f;
            const size_t vertices = p.mesh.vertices.size(), first = p.mesh.triangles();
            p.mesh.grid("strap", 4, 4, [=](float s, float t) { return btVector3(4, middle.y() + width * (2 * t - 1), middle.z() + width * (2 * s - 1)); }, [](float s, float t) { return UV{s, t}; });
            for (size_t i = vertices; i < p.mesh.vertices.size(); ++i) p.normals.push_back({1, 0, 0});
            p.add(first, false, false);
            p.finish();
            CHECK(p.shape->beneath(p.surface(), 0) == (width < 1 ? Beneath::Hollow : Beneath::Body));
        }
    }
    {   // A cape hangs before a coat: the coat lies beneath it. A closed hood behind the back is worn over the coat, and without
        // one it is no body; where the line of the body is not known, everything closed is.
        Person p;
        p.tube("coat", 5, true);
        p.sheet("cape", 12, true);
        p.tube("hood", 1.5f, true, 50, 70, -9);
        p.finish();
        CHECK(p.opens(1) == Beneath::Body);
        CHECK(p.opens(2, {-1, 0, 0}) == Beneath::Worn);
        p.shown = {0, 0, 1};
        CHECK(p.opens(2, {-1, 0, 0}) == Beneath::Shell);
        p.shown = {1, 1, 1};
        p.core.clear();
        p.finish();
        CHECK(p.opens(2, {-1, 0, 0}) == Beneath::Hollow);
    }
    // A model whose corners turn the other way round than its normals say of the outside.
    Person turned;
    turned.tube("coat", 5, true);
    for (size_t i = 0; i < turned.mesh.indices.size(); i += 3) std::swap(turned.mesh.indices[i + 1], turned.mesh.indices[i + 2]);
    turned.finish();
    CHECK(turned.opens(0) == Beneath::Hollow);
    // No model at all.
    CHECK(BodyShape().beneath(turned.surface(), 0) == Beneath::Open && BodyShape().unit() == 0);
}

// How many of a hit's damaged triangles of a part lie on this side of the person (x above 0) and on the other.
std::pair<unsigned, unsigned> sides(const InstanceDamage& d, const Person& p, unsigned part) {
    std::pair<unsigned, unsigned> out{0, 0};
    const auto state = d.drawState();
    const auto* drawn = state ? state->find(part) : nullptr;
    if (!drawn) return out;
    for (uint32_t t = 0; t < drawn->triangles->size(); ++t)
        if ((*drawn->triangles)[t]) (p.shape->centre(p.mesh.parts[part].first / 3 + t).x() > 0 ? out.first : out.second)++;
    return out;
}

void testCutEndsAtTheBody() {
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    const Ray shot = ray({30, 35.3f, .4f}, {-1, 0, 0}, 60);
    Options deep = roundHole();
    deep.depth = 40;
    {   // Coat, shirt, skin: both layers tear on the side the shot comes from, and nothing on the other, however deep it may go.
        Person p;
        p.tube("coat", 5, true);
        p.tube("shirt", 4.5f, true);
        p.tube("skin", 4, false);
        p.finish();
        InstanceDamage d;
        const Json r = d.hit(p.view(), shot, deep);
        CHECK(sides(d, p, 0).first > 0 && sides(d, p, 0).second == 0);
        CHECK(sides(d, p, 1).first > 0 && sides(d, p, 1).second == 0);
        // It ends at the skin, a unit behind the coat, and half the hole's width past it for the rim.
        CHECK(std::abs(r.value("ends", -1.f) - 1.5f) < .1f);
        // Without the body's shape every layer within the depth went: this is what the shape is for.
        InstanceView blind = p.view();
        blind.body.reset();
        blind.surface.passableParts.assign(3, 1);
        InstanceDamage through;
        through.hit(blind, shot, deep);
        CHECK(sides(through, p, 0).second > 0 && sides(through, p, 1).second > 0);
        // A depth too small for the second layer leaves it whole.
        Options shallow = roundHole(.2f);
        shallow.fringe = 0; shallow.depth = .3f;
        InstanceDamage outer;
        outer.hit(p.view(), shot, shallow);
        CHECK(sides(outer, p, 0).first > 0 && sides(outer, p, 1) == std::make_pair(0u, 0u));
        shallow.depth = .8f;
        InstanceDamage both;
        both.hit(p.view(), shot, shallow);
        CHECK(sides(both, p, 1).first > 0);
    }
    for (const bool lined : {false, true}) {   // No skin: the shirt is the body, and the shot ends at it, lined or not (the lining of its far side faces the shot).
        Person p;
        p.tube("coat", 5, true);
        p.tube("shirt", 4.5f, true);
        if (lined) p.tube("shirt lining", 4.4f, true, 0, 70, 0, 0, true);
        p.finish();
        InstanceDamage d;
        const Json r = d.hit(p.view(), shot, deep);
        CHECK(sides(d, p, 0).first > 0 && sides(d, p, 0).second == 0 && sides(d, p, 1).first > 0 && sides(d, p, 1).second == 0);
        CHECK(std::abs(r.value("ends", -1.f) - 1.f) < .1f);
        if (lined) CHECK(sides(d, p, 2).first > 0 && sides(d, p, 2).second == 0);
    }
    {   // A flap of two sheets before the coat: a shot goes through both and into the coat, straight or at a slant.
        for (const float degrees : {0.f, 40.f}) {
            Person p;
            p.tube("flap", 9, true);
            p.tube("flap inside", 7.6f, true, 0, 70, 0, 0, true);
            p.tube("coat", 5, true);
            p.finish();
            const float a = degrees * Pi / 180;
            const btVector3 direction(-std::cos(a), -std::sin(a), 0);
            Options o = roundHole();
            o.depth = 12;
            InstanceDamage d;
            d.hit(p.view(), ray(btVector3(9, 40, .4f) - direction * 20, direction, 60), o);
            for (const unsigned part : {0u, 1u, 2u}) CHECK(sides(d, p, part).first > 0 && sides(d, p, part).second == 0);
        }
    }
    // A coat, its lining four fifths of an inch behind it, a shirt and skin: at a slant the shot is longer on its way to the
    // lining than any lining lies, and still goes on to the shirt.
    for (const float degrees : {0.f, 30.f, 50.f, 60.f}) {
        Person p;
        p.tube("coat", 5, true);
        p.tube("coat lining", 4.2f, true, 0, 70, 0, 0, true);
        p.tube("shirt", 3.9f, true);
        p.tube("skin", 3, false);
        p.finish();
        const float a = degrees * Pi / 180;
        const btVector3 direction(-std::cos(a), -std::sin(a), 0);
        InstanceDamage d;
        const Json r = d.hit(p.view(), ray(btVector3(5, 40, .4f) - direction * 20, direction, 60), deep);
        for (const unsigned part : {0u, 1u, 2u}) CHECK(sides(d, p, part).first > 0 && sides(d, p, part).second == 0);
        CHECK(r.value("ends", -1.f) > 2 / std::cos(a));
    }
    {   // A cape eight units before the coat, and hair between them.
        Person p;
        p.tube("coat", 5, true);
        p.tube("skin", 4, false);
        p.sheet("cape", 13, true, true);
        p.sheet("hair", 9, false, true);
        p.passed[3] = 1;
        p.finish();
        Options o = roundHole();
        o.depth = 4;
        InstanceDamage near1;
        near1.hit(p.view(), shot, o);
        CHECK(sides(near1, p, 2).first > 0 && sides(near1, p, 0).first == 0);
        o.depth = 12;
        InstanceDamage far1;
        far1.hit(p.view(), shot, o);
        CHECK(sides(far1, p, 2).first > 0 && sides(far1, p, 0).first > 0 && sides(far1, p, 0).second == 0);
        // The same depth on a character half as large again reaches as much further.
        o.depth = 6;
        InstanceView large = p.view();
        InstanceDamage ordinary, larger;
        ordinary.hit(large, shot, o);
        large.person = 1.5f;
        larger.hit(large, shot, o);
        CHECK(sides(ordinary, p, 0).first == 0 && sides(larger, p, 0).first > 0);
        // Something that is neither cloth that tears nor hair stops the shot.
        p.passed[3] = 0;
        o.depth = 12;
        InstanceDamage stopped;
        stopped.hit(p.view(), shot, o);
        CHECK(sides(stopped, p, 2).first > 0 && sides(stopped, p, 0).first == 0);
    }
    {   // A closed hood before the coat: the shot goes through both its sides and into the coat.
        Person p;
        p.tube("coat", 5, true);
        p.tube("skin", 4, false);
        p.tube("hood", 1.5f, true, 20, 50, 9);
        p.finish();
        InstanceDamage d;
        Options o = roundHole(.5f);
        o.depth = 12;
        d.hit(p.view(), shot, o);
        bool front = false, back = false;
        const auto* hood = d.drawState() ? d.drawState()->find(2) : nullptr;
        if (hood) for (uint32_t t = 0; t < hood->triangles->size(); ++t) if ((*hood->triangles)[t]) (p.shape->centre(p.mesh.parts[2].first / 3 + t).x() > 9 ? front : back) = true;
        CHECK(front && back && sides(d, p, 0).first > 0 && sides(d, p, 0).second == 0);
    }
    // A thin limb met at a slant: the hole is whole on the side it is met from and the other side keeps its cloth.
    for (const float degrees : {0.f, 25.f, 45.f, 55.f}) {
        Person p;
        p.tube("sleeve", 2, true);
        p.finish();
        const float a = degrees * Pi / 180;
        const btVector3 direction(-std::cos(a), std::sin(a), 0), at(2, 35, 0);
        InstanceDamage d;
        d.hit(p.view(), ray(at - direction * 20, direction, 60), deep);
        const auto state = d.drawState();
        const auto* sleeve = state ? state->find(0) : nullptr;
        CHECK(sleeve != nullptr);
        if (!sleeve) continue;
        unsigned open = 0, closed = 0, far1 = 0;
        for (int i = 0; i < 200; ++i) for (int j = 0; j < 200; ++j) {
            const float s = float(i) / 200, y = 28 + 14 * float(j) / 200, angle = 2 * Pi * s;
            const btVector3 q(2 * std::cos(angle), y, 2 * std::sin(angle)), to = q - at;
            const float off = (to - direction * to.dot(direction)).length();
            const bool towards = btVector3(std::cos(angle), 0, std::sin(angle)).dot(direction) < -.25f;
            const uint8_t alpha = fakeAlpha(sleeve->mask, s, y / 70);
            if (off < .8f && towards) (alpha < 128 ? open : closed)++;
            if (btVector3(std::cos(angle), 0, std::sin(angle)).dot(direction) > .35f) far1 += alpha < 128;
        }
        CHECK(open > 50 && closed == 0);
        CHECK(far1 == 0);
    }
    // One that goes past the limb's side is soon out again. There the hole may reach round the side it touches, but where the
    // shot leaves the cloth stays, with an arm in the sleeve or none.
    for (const bool arm : {false, true}) for (const float degrees : {50.f, 60.f, 65.f}) {
        Person p;
        p.tube("sleeve", 2, true);
        if (arm) p.tube("arm", 1, false);
        p.finish();
        const float a = degrees * Pi / 180, way = 4 * std::cos(a);
        const btVector3 direction(-std::cos(a), 0, std::sin(a)), at(2, 35, 0), out = at + direction * way;
        InstanceDamage d;
        d.hit(p.view(), ray(at - direction * 20, direction, 60), deep);
        const auto state = d.drawState();
        const auto* sleeve = state ? state->find(0) : nullptr;
        CHECK(sleeve != nullptr);
        if (!sleeve) continue;
        auto alpha = [&](const btVector3& q) { float around = std::atan2(q.z(), q.x()) / (2 * Pi); return fakeAlpha(sleeve->mask, around - std::floor(around), q.y() / 70); };
        CHECK(alpha(at) == 0 && alpha(out) == 255);
    }
    overrideMaskApi(nullptr);
}

void testLayerBeneath() {
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    auto count = [](const DrawState::Part* part, uint8_t value) { unsigned n = 0; if (part && part->beneath) for (const uint8_t b : *part->beneath) n += b == value; return n; };
    auto damaged = [](const DrawState::Part* part) { unsigned n = 0; if (part) for (const uint8_t b : *part->triangles) n += b; return n; };
    const Ray shot = ray({30, 35.3f, .4f}, {-1, 0, 0}, 60), other = ray({30, 50, .4f}, {-1, 0, 0}, 60);
    Options o = roundHole();
    o.depth = 12;
    {
        // Even if mask exports exist, an ordinary Source start explicitly
        // requests geometry. The outer coat opens onto the inner shirt.
        Person p;
        p.tube("coat",5,true);
        p.tube("shirt",4.5f,true);
        p.tube("skin",4,false);
        p.shown[2]=0;
        p.finish();
        InstanceDamage d(false);
        CHECK(d.hit(p.view(),shot,o).contains("shot"));
        auto state=d.drawState();
        CHECK(state && state->find(0) && state->find(1));
        if (state && state->find(0) && state->find(1)) {
            CHECK(!state->find(0)->beneath && state->find(0)->geometry);
            CHECK(count(state->find(1),DrawState::Skinned)>0 && !state->find(1)->geometry->open.empty());
            CHECK(!state->dark && fake.masks.empty());
        }
        d.clear();
        auto single=o;
        single.firstPartOnly=true;
        d.hit(p.view(),shot,single);
        CHECK(d.drawState() && d.drawState()->find(0) && !d.drawState()->find(1));
    }
    {   // The coat's hole shows the shirt, the shirt's the skin's colour: only the shirt gets a layer, under every triangle of its hole.
        Person p;
        p.tube("coat", 5, true);
        p.tube("shirt", 4.5f, true);
        p.tube("skin", 4, false);
        p.shown[2] = 0;
        p.finish();
        InstanceDamage d;
        const uint64_t first = d.hit(p.view(), shot, o).value("shot", uint64_t(0));
        auto state = d.drawState();
        CHECK(state && state->find(0) && !state->find(0)->beneath);
        CHECK(state && count(state->find(1), DrawState::Skinned) == damaged(state->find(1)) && damaged(state->find(1)) > 0);
        CHECK(state && std::abs(state->inset - .12f) < .01f && state->dark != 0 && fake.masks.contains(state->dark));
        CHECK(fake.masks.size() == 3);   // the two parts' and the one that darkens
        const auto beneath = state->find(1)->beneath;
        // A second hole adds its own triangles; the part's other lists stay as they were for draws under way.
        const uint64_t second = d.hit(p.view(), other, o).value("shot", uint64_t(0));
        state = d.drawState();
        const unsigned both = count(state->find(1), DrawState::Skinned);
        CHECK(both > std::accumulate(beneath->begin(), beneath->end(), 0u) && both == damaged(state->find(1)));
        // The first hole mended: its layer goes with it, the second's stays.
        CHECK(first > 0 && second > 0 && d.rebuild({second})["errors"].empty());
        state = d.drawState();
        CHECK(count(state->find(1), DrawState::Skinned) == damaged(state->find(1)) && count(state->find(1), DrawState::Skinned) < both && damaged(state->find(1)) > 0);
        const auto& kept = *state->find(1)->beneath;
        bool old = false;
        for (size_t t = 0; t < kept.size(); ++t) old |= kept[t] && (*beneath)[t];
        CHECK(!old);
        // The skin is worn after all: the next hole asks again, and no layer is left anywhere.
        p.shown[2] = 1;
        d.hit(p.view(), shot, o);
        state = d.drawState();
        CHECK(state && damaged(state->find(1)) > 0 && !state->find(1)->beneath);
        const Json info = d.info(p.mesh.names);
        CHECK(info["parts"][1]["skin"] == 0 && info["parts"][1]["damaged"].get<unsigned>() > 0);
        d.clear();
        CHECK(fake.masks.empty());
    }
    {   // A flap, a lined coat and skin: a hole through all of them shows the skin, and no layer hides it, not on the lining
        // either, which has nothing but clothing behind its back.
        Person p;
        p.tube("flap", 7, true);
        p.tube("coat", 5, true);
        p.tube("coat lining", 4.8f, true, 0, 70, 0, 0, true);
        p.tube("skin", 4, false);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        CHECK(state && damaged(state->find(0)) > 0 && damaged(state->find(1)) > 0 && damaged(state->find(2)) > 0);
        if (state) for (const auto& part : state->parts) CHECK(!part.beneath);
    }
    {   // A hood and a cape show what hangs behind them; inside a bag at the side, with nothing behind it, it is dark.
        Person p;
        p.tube("coat", 5, true);
        p.tube("skin", 4, false);
        p.tube("hood", 1.5f, true, 20, 50, 9);
        p.sheet("cape", 14, true, true);
        p.tube("bag", 1.5f, true, 20, 50, 9, 20);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        auto state = d.drawState();
        for (const unsigned part : {0u, 2u, 3u}) CHECK(state && damaged(state->find(part)) > 0 && !state->find(part)->beneath);
        const Ray aside = ray({30, 35.3f, 20.4f}, {-1, 0, 0}, 60);
        d.hit(p.view(), aside, o);
        state = d.drawState();
        const auto* bag = state ? state->find(4) : nullptr;
        CHECK(bag && count(bag, DrawState::Darkened) > 0 && count(bag, DrawState::Skinned) == 0);
        // One mask darkens for every character.
        InstanceDamage another;
        another.hit(p.view(), aside, o);
        CHECK(another.drawState() && another.drawState()->dark == state->dark);
        const uint64_t dark = state->dark;
        d.clear();
        CHECK(fake.masks.contains(dark));
        another.clear();
        CHECK(fake.masks.empty());
    }
    {   // A flap of two sheets over a coat that is the body: the hole shows the coat, and the coat's the skin.
        Person p;
        p.tube("flap", 9, true);
        p.tube("flap inside", 7.6f, true, 0, 70, 0, 0, true);
        p.tube("coat", 5, true);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        CHECK(state && damaged(state->find(0)) > 0 && !state->find(0)->beneath && damaged(state->find(1)) > 0 && !state->find(1)->beneath);
        CHECK(state && damaged(state->find(2)) > 0 && count(state->find(2), DrawState::Skinned) == damaged(state->find(2)));
    }
    // A bag that hangs before the coat and stands out over its collar. Its hole is dark all over or not at all: dark where a
    // third of it or more has nothing behind it, and elsewhere one sees the coat. Where a few of its places would show the
    // body, it is a bag all the same and shows no skin.
    for (const float height : {36.6f, 33.9f, 34.f}) {
        Person p;
        const bool body = height == 34.f;
        Options wide = roundHole(2);
        wide.depth = 12;
        p.tube("coat", 5, true, 0, 35.3f);
        p.wall("bag", 1, 0, 70, [](float) { return 10.5f; });
        p.wall("bag, its other side", -1, 0, 70, [=](float y) { return body && y > 36.2f ? 3.5f : 7.5f; });   // deep enough higher up to hold the body
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), ray({30, height, .1f}, {-1, 0, 0}, 60), wide);
        const auto state = d.drawState();
        const auto* bag = state ? state->find(1) : nullptr;
        const Surface seen = p.surface();
        const uint32_t first = p.mesh.parts[1].first / 3;
        std::array<unsigned, 7> answers{};
        unsigned torn = 0;
        if (bag) for (uint32_t t = 0; t < bag->triangles->size(); ++t) if ((*bag->triangles)[t]) { ++torn; ++answers[size_t(p.shape->beneath(seen, first + t))]; }
        CHECK(torn > 20 && answers[size_t(Beneath::Shell)] > 0 && answers[size_t(Beneath::Worn)] > 0 && (answers[size_t(Beneath::Hollow)] > 0) == body);
        CHECK(count(bag, DrawState::Skinned) == 0 && count(bag, DrawState::Darkened) == (height == 36.6f ? torn : 0));
        // Both its sides are torn, and the coat behind it.
        CHECK(damaged(state ? state->find(2) : nullptr) > 0 && damaged(state ? state->find(0) : nullptr) > 0);
    }
    {   // A ledge under a bag's wall, in one piece with it: they face different ways, so each is a layer of its own, the wall
        // dark and the ledge, through which one sees the coat, not.
        Person p;
        p.tube("coat", 5, true, 0, 35.2f);
        const size_t before = p.mesh.vertices.size(), first = p.mesh.triangles();
        const btVector3 edge(10.5f, 35.3f, 0), out(4, -1.45f, 0);
        p.mesh.grid("bag", 48, 160, [&](float s, float t) {
            const btVector3 at = t < .5f ? edge + btVector3(0, 40 * (.5f - t), 0) : edge + out * ((t - .5f) * 2);
            return btVector3(at.x(), at.y(), 6 - 12 * s); }, [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < p.mesh.vertices.size(); ++i) p.normals.push_back(p.mesh.rest[i].x() > 10.51f ? btVector3(.34f, .94f, 0) : btVector3(1, 0, 0));
        p.add(first, true, false);
        p.wall("bag, its other side", -1, 35.2f, 55, [](float) { return 7.5f; });
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), ray({30, 35.3f, .1f}, {-1, 0, 0}, 60), o);
        const auto state = d.drawState();
        const auto* bag = state ? state->find(1) : nullptr;
        unsigned wall = 0, ledge = 0, darkWall = 0, darkLedge = 0;
        if (bag) for (uint32_t t = 0; t < bag->triangles->size(); ++t) if ((*bag->triangles)[t]) {
            const bool above = p.shape->centre(uint32_t(first) + t).y() > 35.3f;
            (above ? wall : ledge)++;
            if (bag->beneath && (*bag->beneath)[t] == DrawState::Darkened) (above ? darkWall : darkLedge)++;
        }
        CHECK(wall > 0 && darkWall == wall && ledge > 0 && darkLedge == 0);
    }
    {   // A jacket and its lining in one piece, turned round at the hem and swinging from an inch above it. The lining is no
        // part of the jacket's layer: nearly half of that is the body, so all of it has the skin, down to the hem.
        Person p;
        const size_t before = p.mesh.vertices.size();
        std::vector<btVector3> facing;
        auto along = [](float t, btVector3* way) {   // down the outside, round the hem, up the inside
            if (t < .5f) { if (way) *way = {1, 0, 0}; return btVector3(5, 70 - 70 * t, 0); }
            if (t > .52f) { if (way) *way = {-1, 0, 0}; return btVector3(4.6f, 35 + (t - .52f) * 70, 0); }
            const float turn = (t - .5f) / .02f * Pi;
            if (way) *way = {std::cos(turn), -std::sin(turn), 0};
            return btVector3(4.8f + .2f * std::cos(turn), 35 - .2f * std::sin(turn), 0);
        };
        p.mesh.grid("jacket", 192, 300, [&](float s, float t) {
            btVector3 way;
            const btVector3 at = along(t, &way);
            const float a = -2 * Pi * s;
            facing.push_back({way.x() * std::cos(a), way.y(), way.x() * std::sin(a)});
            return btVector3(at.x() * std::cos(a), at.y(), at.x() * std::sin(a)); }, [](float s, float t) { return UV{s, t}; });
        p.normals = facing;
        CHECK(p.normals.size() == p.mesh.vertices.size() - before);
        p.add(0, true, false);
        p.finish();
        for (uint32_t t = 0; t < p.swinging.size(); ++t) p.swinging[t] = p.shape->centre(t).y() < 36;
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), ray({30, 35.5f, .4f}, {-1, 0, 0}, 60), o);
        const auto state = d.drawState();
        const auto* jacket = state ? state->find(0) : nullptr;
        const Surface seen = p.surface();
        unsigned outside = 0, covered = 0, inside = 0, body = 0;
        if (jacket) for (uint32_t t = 0; t < jacket->triangles->size(); ++t) if ((*jacket->triangles)[t]) {
            const Beneath opens = p.shape->beneath(seen, t);
            const bool lined = jacket->beneath && (*jacket->beneath)[t];
            if (p.shape->centre(t).y() < 35) continue;   // the hem itself
            if (opens == Beneath::Inside) inside += lined;
            else { ++outside; covered += lined; body += opens == Beneath::Hollow; }
        }
        CHECK(body * 3 > outside && body * 2 < outside);
        CHECK(outside > 0 && covered == outside && inside == 0);
    }
    {   // A strap round the empty body under the coat: a hole over it is lined from side to side, or one would look past the
        // strap. Under a shirt that goes on beneath the whole hole nothing is.
        Person p;
        p.tube("coat", 5, true, 0, 70, 0, 0, false, false, 4);
        p.tube("strap", 4.4f, false, 34.7f, 35.8f);
        p.tube("shirt", 4.4f, true, 0, 30);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        auto state = d.drawState();
        CHECK(p.shape->beneath(p.surface(), p.facing(0, {1, 0, 0})) == Beneath::Body);
        CHECK(state && damaged(state->find(0)) > 0 && count(state->find(0), DrawState::Skinned) == damaged(state->find(0)));
        InstanceDamage lower;
        lower.hit(p.view(), ray({30, 15, .4f}, {-1, 0, 0}, 60), o);
        state = lower.drawState();
        CHECK(state && damaged(state->find(0)) > 0 && !state->find(0)->beneath);
    }
    {   // A coat and its lining in one part, triangle on triangle: the coat's get the layer, the lining's none, which would
        // stick out of the coat.
        Person p;
        p.tube("coat", 5, true);
        const unsigned before = p.mesh.triangles();
        const size_t vertices = p.mesh.vertices.size();
        p.mesh.grid("coat", 48, 35, [](float s, float t) { return btVector3(5 * std::cos(2 * Pi * s), 70 * t, -5 * std::sin(2 * Pi * s)); }, [](float s, float t) { return UV{s, t}; }, 0, true);
        for (size_t i = vertices; i < p.mesh.vertices.size(); ++i) p.normals.push_back(btVector3(p.mesh.rest[i].x(), 0, p.mesh.rest[i].z()) / -5);
        p.swinging.resize(p.mesh.triangles(), 0);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        const auto* coat = state ? state->find(0) : nullptr;
        unsigned outside = 0, inside = 0, open = 0;
        if (coat && coat->beneath) for (size_t t = 0; t < coat->beneath->size(); ++t) {
            if (t < before) { outside += (*coat->beneath)[t] != 0; open += (*coat->triangles)[t]; }
            else inside += (*coat->beneath)[t] != 0;
        }
        CHECK(outside > 0 && outside == open && inside == 0 && damaged(coat) > open);
    }
    {   // A shirt ends halfway up under the coat. A hole at its edge is lined all over, not in a saw's edge along the shirt; and
        // so is the shirt's own.
        Person p;
        p.tube("coat", 5, true, 0, 70, 0, 0, false, false, 4);
        p.tube("shirt", 4.2f, true, 0, 35.2f, 0, 0, false, false, 4);
        p.finish();
        CHECK(p.shape->beneath(p.surface(), p.facing(0, {1, 0, 0})) == Beneath::Body);
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        auto state = d.drawState();
        for (const unsigned part : {0u, 1u}) CHECK(state && damaged(state->find(part)) > 0 && count(state->find(part), DrawState::Skinned) == damaged(state->find(part)));
        // Well below its edge the coat's hole shows the shirt.
        InstanceDamage lower;
        lower.hit(p.view(), ray({30, 20, .4f}, {-1, 0, 0}, 60), o);
        state = lower.drawState();
        CHECK(state && !state->find(0)->beneath && count(state->find(1), DrawState::Skinned) == damaged(state->find(1)));
    }
    // A long coat over nothing whose lower half the physics swings: a hole over the border has its layer all over, and one in
    // the swinging half alone none. Its lining, swinging too, never has any. The same on a mesh so coarse that the middles of
    // its triangles lie well apart.
    for (const int fine : {4, 1}) {
        Person p;
        p.tube("coat", 5, true, 0, 70, 0, 0, false, false, fine);
        p.tube("lining", 5, true, 0, 70, 0, 0, true, false, fine);
        p.finish();
        for (uint32_t t = 0; t < p.swinging.size(); ++t) p.swinging[t] = p.shape->centre(t).y() < 35.2f;
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        auto state = d.drawState();
        CHECK(state && damaged(state->find(0)) > 0 && count(state->find(0), DrawState::Skinned) == damaged(state->find(0)));
        CHECK(state && damaged(state->find(1)) > 0 && !state->find(1)->beneath);
        InstanceDamage lower;
        lower.hit(p.view(), ray({30, 20, .4f}, {-1, 0, 0}, 60), o);
        state = lower.drawState();
        CHECK(state && damaged(state->find(0)) > 0 && !state->find(0)->beneath && !state->find(1)->beneath);
    }
    {   // A short top over nothing. At its hem the way inward leads out below it, and there it opens onto nothing at all; the
        // hole over the hem has its layer to the edge.
        Person p;
        p.tube("top", 5, true, 35, 70, 0, 0, false, false, 4);
        for (size_t i = 0; i < p.normals.size(); ++i) if (p.mesh.rest[i].y() < 36.1f) p.normals[i] = (p.normals[i] + btVector3(0, .9f, 0)).normalized();
        p.tube("legs", 3, false, 0, 30);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        const auto* top = state ? state->find(0) : nullptr;
        unsigned open = 0;
        const Surface seen = p.surface();
        if (top) for (uint32_t t = 0; t < top->triangles->size(); ++t) if ((*top->triangles)[t]) open += p.shape->beneath(seen, t) == Beneath::Open;
        CHECK(open > 0);
        CHECK(top && damaged(top) > open && count(top, DrawState::Skinned) == damaged(top));
    }
    {   // A narrow gap in the shirt under the coat: the layer covers the gap and what lies beside it, and the shirt is seen
        // round it.
        Person p;
        p.tube("coat", 5, true, 0, 70, 0, 0, false, false, 4);
        p.tube("shirt", 4.4f, false, 0, 34.9f, 0, 0, false, false, 4);
        p.tube("shirt", 4.4f, false, 35.7f, 70, 0, 0, false, false, 4);
        p.finish();
        InstanceDamage d;
        Options wide = roundHole(2.5f);
        wide.depth = 12;
        d.hit(p.view(), shot, wide);
        const auto state = d.drawState();
        const auto* coat = state ? state->find(0) : nullptr;
        CHECK(coat && coat->beneath && count(coat, DrawState::Skinned) * 3 < damaged(coat) * 2);
        bool covered = true;
        if (coat && coat->beneath) for (uint32_t t = 0; t < coat->triangles->size(); ++t)
            if ((*coat->triangles)[t] && std::abs(p.shape->centre(t).y() - 35.3f) < .9f) covered &= (*coat->beneath)[t] != 0;
        CHECK(covered);
    }
    {   // Something closed that is no body below, and above has the body's line in it. One hole over both has one look, the
        // body's.
        Person p;
        p.wall("sleeve", 1, 0, 70, [](float) { return 10.5f; });
        p.wall("sleeve, its other side", -1, 0, 70, [](float) { return 7.5f; });
        p.core.push_back({btVector3(9, 37.3f, 0), btVector3(9, 60, 0)});
        p.finish();
        const Surface seen = p.surface();
        unsigned bag = 0, body = 0;
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        const auto* sleeve = state ? state->find(0) : nullptr;
        if (sleeve) for (uint32_t t = 0; t < sleeve->triangles->size(); ++t) if ((*sleeve->triangles)[t]) { const Beneath opens = p.shape->beneath(seen, t); bag += opens == Beneath::Shell; body += opens == Beneath::Hollow; }
        CHECK(bag > 0 && body > 0);
        CHECK(sleeve && count(sleeve, DrawState::Darkened) == 0 && count(sleeve, DrawState::Skinned) == damaged(sleeve));
    }
    {   // Coat and shirt are one part: two layers all the same. The coat's hole shows the shirt, the shirt's the skin's colour.
        Person p;
        p.tube("clothes", 5, true, 0, 70, 0, 0, false, false, 4);
        const unsigned before = p.mesh.triangles();
        const size_t vertices = p.mesh.vertices.size();
        p.mesh.grid("clothes", 192, 140, [](float s, float t) { return btVector3(4.2f * std::cos(2 * Pi * s), 70 * t, 4.2f * std::sin(2 * Pi * s)); }, [](float s, float t) { return UV{s, t}; }, 0, true);
        for (size_t i = vertices; i < p.mesh.vertices.size(); ++i) p.normals.push_back(btVector3(p.mesh.rest[i].x(), 0, p.mesh.rest[i].z()) / 4.2f);
        p.swinging.resize(p.mesh.triangles(), 0);
        p.finish();
        InstanceDamage d;
        d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        const auto* both = state ? state->find(0) : nullptr;
        unsigned coat = 0, shirt = 0, torn = 0;
        if (both && both->beneath) for (size_t t = 0; t < both->beneath->size(); ++t) { (t < before ? coat : shirt) += (*both->beneath)[t] != 0; torn += t >= before && (*both->triangles)[t]; }
        CHECK(coat == 0 && shirt > 0 && shirt == torn);
    }
    {   // A fine mesh, whose triangles are asked by the place, is lined under every one of its hole's.
        Person p;
        const size_t before = p.mesh.vertices.size();
        p.mesh.grid("fine", 480, 700, [](float s, float t) { return btVector3(5 * std::cos(2 * Pi * s), 70 * t, 5 * std::sin(2 * Pi * s)); }, [](float s, float t) { return UV{s, t}; });
        for (size_t i = before; i < p.mesh.vertices.size(); ++i) p.normals.push_back(btVector3(p.mesh.rest[i].x(), 0, p.mesh.rest[i].z()) / 5);
        p.add(0, true, false);
        p.finish();
        InstanceDamage d;
        const Json r = d.hit(p.view(), shot, o);
        const auto state = d.drawState();
        CHECK(state && damaged(state->find(0)) > 300 && count(state->find(0), DrawState::Skinned) == damaged(state->find(0)));
        CHECK(r.value("ms", 0.) < 200);
    }
    // Nothing is known of the body: no layer, as before.
    Person p;
    p.tube("coat", 5, true);
    p.finish();
    InstanceView blind = p.view();
    blind.body.reset();
    InstanceDamage d;
    d.hit(blind, shot, o);
    CHECK(d.drawState() && !d.drawState()->find(0)->beneath && d.drawState()->dark == 0 && fake.masks.size() == 1);
    d.clear();
    overrideMaskApi(nullptr);
    CHECK(lining() == Lining::Skin);
    setLining(Lining::Dark);
    CHECK(lining() == Lining::Dark);
    setLining(Lining::Skin);
}

void testWordEnded() {
    // A skirt over a leg: the shot meets the skirt, and the leg ends its cut. The word on it says so, and a game that is set
    // to cut far deeper paints the same hole by it, under the bones it names alone.
    fake = Fake{};
    overrideMaskApi(&fakeApi);
    Body body;
    std::vector<btVector3> normals;
    for (const auto& v : body.model->vertices) normals.push_back(btVector3(v.position.x(), 0, v.position.z()).normalized());
    std::vector<btVector3> rest;
    for (const auto& v : body.model->vertices) rest.push_back(v.position);
    std::vector<uint8_t> swings(body.model->indices.size() / 3, 0);
    const auto& skirt = body.model->materials[2];
    for (size_t t = skirt.first / 3; t < (skirt.first + skirt.count) / 3; ++t) swings[t] = 1;
    const auto shape = std::make_shared<const BodyShape>(rest.data(), normals.data(), sizeof(btVector3), rest.size(), body.model->indices, swings, std::vector<BodyShape::Segment>{});
    const auto standing = body.stand(body.upright(Body::Hip), body.upright(Body::Chest), btQuaternion::getIdentity(), btQuaternion::getIdentity());
    auto shaped = [&](const Body::Stand& s) {
        InstanceView v = s.view;
        v.body = shape;
        v.person = shape->unit() * body.unit;
        v.turned = basis().determinant() < 0 ? -1.f : 1.f;
        return v;
    };
    const btVector3 front = (body.axes * btVector3(0, 0, -1)).normalized(), at = body.world({0, -5, -4});
    Options o = roundHole(.8f);
    o.length = 60;
    o.depth = 5.5f / (shape->unit() * body.unit);   // a little past the leg, which lies 5 units behind the skirt
    InstanceDamage painter;
    const Json shot = painter.hit(shaped(*standing), {at + front * 12, -front, o.length}, o);
    CHECK(shot.value("tearPart", -1) == 2 && std::abs(shot.value("ends", -1.f) - (5 + .4f)) < .2f);
    Earlier e = kept(*standing, Body::Hip, at, -front);
    readCloth(shot["cloth"], e);
    CHECK(e.word && e.word->ended && e.word->all && e.word->behind * body.unit < 6);
    Options deep = o;
    deep.depth = 60;
    if (e.word) {
        const InstanceView now = shaped(*standing);
        // Only the triangles on the bones it names are looked at (the trace then has a list of its own) when the word covers
        // all this game would cut.
        auto chosen = [&] { PosedTrace t; CHECK(t.pose(now, e, deep) && t.told()); return !t.surface.drawnTriangles.empty(); };
        CHECK(chosen());
        InstanceDamage later;
        const Json again = later.hit(now, onBone(*standing, e, o.length), deep, &e);
        CHECK(again.value("posed", false) && alike(painter, later, 2) > .98f && later.drawState() && later.drawState()->parts.size() == painter.drawState()->parts.size());
        e.word->ended = false;
        CHECK(!chosen());
    }
    // A cut that stops short of the body does not claim it.
    o.depth = 2;
    InstanceDamage shallow;
    readCloth(shallow.hit(shaped(*standing), {at + front * 12, -front, o.length}, o)["cloth"], e);
    CHECK(e.word && !e.word->ended);
    // The numbers it comes in.
    const std::string first = "[65535,0,0,0,0,0,0,32767,65534,256,512,2,7,", last = ",64,128]";
    readCloth(Json::parse(first + "11" + last), e);
    CHECK(e.word && e.word->ended && e.word->met && e.word->all && !e.word->firstPartOnly);
    readCloth(Json::parse(first + "3" + last), e);
    CHECK(e.word && !e.word->ended);
    bool refused = false;
    try { readCloth(Json::parse(first + "16" + last), e); } catch (const std::exception&) { refused = true; }
    CHECK(refused);
    overrideMaskApi(nullptr);
}

// A PNG of these RGBA pixels, uncompressed.
std::vector<uint8_t> pngOf(uint32_t width, uint32_t height, const std::vector<uint8_t>& pixels) {
    std::vector<uint8_t> out{0x89, 'P', 'N', 'G', 13, 10, 26, 10};
    auto put32 = [](std::vector<uint8_t>& to, uint32_t v) { for (int k = 24; k >= 0; k -= 8) to.push_back(uint8_t(v >> k)); };
    auto chunk = [&](const char* type, const std::vector<uint8_t>& data) {
        put32(out, uint32_t(data.size()));
        std::vector<uint8_t> body(type, type + 4);
        body.insert(body.end(), data.begin(), data.end());
        uint32_t crc = ~0u;
        for (const uint8_t b : body) { crc ^= b; for (int k = 0; k < 8; ++k) crc = crc & 1 ? (crc >> 1) ^ 0xedb88320u : crc >> 1; }
        out.insert(out.end(), body.begin(), body.end());
        put32(out, ~crc);
    };
    std::vector<uint8_t> head;
    put32(head, width); put32(head, height);
    head.insert(head.end(), {8, 6, 0, 0, 0});
    chunk("IHDR", head);
    std::vector<uint8_t> raw;
    for (uint32_t y = 0; y < height; ++y) { raw.push_back(0); raw.insert(raw.end(), pixels.begin() + ptrdiff_t(size_t(y) * width * 4), pixels.begin() + ptrdiff_t(size_t(y + 1) * width * 4)); }
    std::vector<uint8_t> packed{0x78, 0x01};
    uint32_t a = 1, b = 0;
    for (const uint8_t v : raw) { a = (a + v) % 65521; b = (b + a) % 65521; }
    for (size_t from = 0; from < raw.size(); from += 65535) {
        const size_t n = std::min<size_t>(65535, raw.size() - from);
        packed.push_back(from + n >= raw.size());
        for (const size_t v : {n, 65535 - n}) { packed.push_back(uint8_t(v)); packed.push_back(uint8_t(v >> 8)); }
        packed.insert(packed.end(), raw.begin() + ptrdiff_t(from), raw.begin() + ptrdiff_t(from + n));
    }
    put32(packed, (b << 16) | a);
    chunk("IDAT", packed);
    chunk("IEND", {});
    return out;
}

void testSkin() {
    // A texture whose left half is skin, noisy but for one quiet corner, with something dark drawn on a part of it; the right
    // half is cloth.
    constexpr uint32_t Size = 256;
    std::vector<uint8_t> pixels(size_t(Size) * Size * 4);
    for (uint32_t y = 0; y < Size; ++y) for (uint32_t x = 0; x < Size; ++x) {
        uint8_t* p = &pixels[(size_t(y) * Size + x) * 4];
        const bool cloth = x >= Size / 2, dark = !cloth && y < 40, quiet = !cloth && y >= 200;
        const int noise = quiet ? 0 : int((x * 7 + y * 13) % 11) - 5;
        const int colour[3] = {cloth ? 30 : dark ? 60 : 236, cloth ? 40 : dark ? 30 : 200, cloth ? 160 : dark ? 30 : 180};
        for (int k = 0; k < 3; ++k) p[k] = uint8_t(std::clamp(colour[k] + noise, 0, 255));
        p[3] = 255;
    }
    const auto folder = fs::temp_directory_path() / "mmdhl-damage-skin";
    fs::create_directories(folder);
    const std::string texture(64, 'a');
    { const auto bytes = pngOf(Size, Size, pixels); std::ofstream(folder / (texture + ".png"), std::ios::binary).write(reinterpret_cast<const char*>(bytes.data()), std::streamsize(bytes.size())); }
    auto model = [&](std::vector<std::pair<const char*, UV>> parts) {   // each part's name and where its texture's strip begins, half as wide as the texture
        auto m = std::make_shared<Model>();
        int number = 0;
        for (const auto& [name, corner] : parts) {
            Material part;
            part.name = name; part.first = unsigned(m->indices.size()); part.base = texture;
            const unsigned base = unsigned(m->vertices.size());
            for (int j = 0; j <= 32; ++j) for (int i = 0; i <= 16; ++i) {
                Vertex v;
                const float a = 2 * Pi * float(i) / 16;
                v.position = {float(number) * 6 + 2 * std::cos(a), 20.f * float(j) / 32, 2 * std::sin(a)};
                v.uv = {corner.first + .5f * float(i) / 16, corner.second + float(j) / 32};
                m->vertices.push_back(v);
            }
            for (unsigned j = 0; j < 32; ++j) for (unsigned i = 0; i < 16; ++i) { const unsigned a = base + j * 17 + i, b = a + 1, c = a + 17, d = c + 1; m->indices.insert(m->indices.end(), {a, b, d, a, d, c}); }
            part.count = unsigned(m->indices.size()) - part.first;
            m->materials.push_back(part);
            ++number;
        }
        return m;
    };
    auto found = [](const std::shared_ptr<Model>& m) {
        std::shared_ptr<const Skin> skin;
        for (int i = 0; i < 1000 && !(skin = skinOf(m)); ++i) std::this_thread::sleep_for(std::chrono::milliseconds(5));
        return skin;
    };
    setTextureFolder(folder);
    {   // The part named for the skin, not the face nor its eyes, whichever is larger; its usual colour, in the quiet corner.
        auto m = model({{"shirt", {.5f, 0}}, {"face", {0, 0}}, {"\xe8\x82\x8c" /* 肌 */, {0, 0}}, {"eye", {0, 0}}});
        const auto skin = found(m);
        CHECK(skin && skin->part == 2 && skin->measured);
        if (skin && skin->measured) {
            CHECK(std::abs(skin->colour[0] - 236) < 4 && std::abs(skin->colour[1] - 200) < 4 && std::abs(skin->colour[2] - 180) < 4);
            std::set<std::pair<float, float>> places;
            bool all = true, spread = false;
            for (const auto& v : m->vertices) {
                const auto uv = skin->at(v.position);
                const uint32_t x = uint32_t(std::floor(uv[0] * Size)), y = uint32_t(std::floor(uv[1] * Size));
                all &= x < Size / 2 && y >= 200 && y < Size;
                places.insert({uv[0], uv[1]});
            }
            CHECK(all);   // every point of the model takes its colour in the quiet corner
            // ...and no triangle of it all in one place there: a surface needs directions along its texture.
            for (size_t t = 0; t + 2 < m->indices.size(); t += 3) {
                const auto a = skin->at(m->vertices[m->indices[t]].position), b = skin->at(m->vertices[m->indices[t + 1]].position), c = skin->at(m->vertices[m->indices[t + 2]].position);
                spread |= std::abs((b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])) > 0;
            }
            CHECK(spread && places.size() > m->vertices.size() / 3);
        }
        CHECK(skinOf(m) == skin);   // found once
    }
    {   // Without a part named for the skin the face shows it; without either there is none.
        const auto face = found(model({{"shirt", {.5f, 0}}, {"face shadow", {0, 0}}, {"face eyes", {0, 0}}, {"face", {0, 0}}}));
        CHECK(face && face->part == 3 && face->measured);
        const auto none = found(model({{"shirt", {.5f, 0}}, {"eye", {0, 0}}, {"hair", {0, 0}}}));
        CHECK(none && none->part == -1);
        // A mask that hides a face and a skin-tight suit are clothing.
        const auto suit = found(model({{"face mask", {.5f, 0}}, {"skin suit", {.5f, 0}}, {"face", {0, 0}}}));
        CHECK(suit && suit->part == 2);
    }
    {   // Tights painted on the part named for the skin: the face's colour, then. One who is blue all over stays blue.
        const auto tights = found(model({{"lower body skin", {.5f, 0}}, {"face", {0, 0}}}));
        CHECK(tights && tights->part == 1 && tights->measured);
        const auto blue = found(model({{"skin", {.5f, 0}}, {"face", {.5f, 0}}}));
        CHECK(blue && blue->part == 0 && blue->measured && std::abs(blue->colour[2] - 160) < 8);
    }
    {   // Its texture missing, or none known: a place on the part all the same.
        auto m = model({{"skin", {0, 0}}});
        m->materials[0].base = std::string(64, 'b');
        const auto lost = found(m);
        CHECK(lost && lost->part == 0 && !lost->measured && lost->u > 0 && lost->u < .5f);
        setTextureFolder({});
        const auto unknown = found(model({{"skin", {0, 0}}}));
        CHECK(unknown && unknown->part == 0 && !unknown->measured);
    }
    CHECK(!skinOf(nullptr));
    settle();
    std::error_code ignored;
    fs::remove_all(folder, ignored);
}

void testSeamBesideAnotherPiece() {
    // Cloth cut in two where a hole lies (y = 0): the left half ends on the texture where a piece from elsewhere on the body
    // begins, texel beside texel. That piece's first row goes with the hole, or half a texel of cloth would stay along the
    // edge; its second row does not, and none of its triangles counts as damaged: they are drawn without the mask.
    Mesh m;
    m.grid("shirt", 10, 20, [](float s, float t) { return btVector3(10, -10 + 10 * s, -10 + 20 * t); }, [](float s, float t) { return UV{.5f * s, .5f * t}; });
    const unsigned elsewhere = m.triangles();
    m.grid("shirt", 10, 20, [](float s, float t) { return btVector3(10, 30 + 10 * s, -10 + 20 * t); }, [](float s, float t) { return UV{.5f + .5f * s, .5f * t}; }, 0, true);
    const unsigned rest = m.triangles();
    m.grid("shirt", 10, 20, [](float s, float t) { return btVector3(10, 10 * s, -10 + 20 * t); }, [](float s, float t) { return UV{.5f * s, .5f + .5f * t}; }, 0, true);
    const Surface s = m.surface();
    const ChunkIndex index = m.index();
    Masks masks{s};
    HitResult h = firstHit(s, index, identity(), ray({0, 0, 0}, {1, 0, 0}));
    paint(s, index, identity(), ray({0, 0, 0}, {1, 0, 0}), roundHole(1.5f), h, masks.fn());
    const MaskImage& image = masks.images.at(0);
    unsigned beside = 0;
    for (float z = -1.2f; z <= 1.2f; z += .1f) {
        const float v = .5f * (z + 10) / 20;
        CHECK(alphaAt(image, .5f - .5f / 512, v) == 0);   // the cloth's own last texel before its edge
        beside += alphaAt(image, .5f + .5f / 512, v) == 0;
        CHECK(alphaAt(image, .5f + 1.5f / 512, v) == 255);
    }
    CHECK(beside >= 24);
    CHECK(alphaAt(image, .5f + .5f / 512, .5f * (4 + 10) / 20) == 255);   // away from the hole nothing of it goes
    CHECK(h.painted.size() == 1);
    if (h.painted.size() == 1) for (const uint32_t t : h.painted[0].triangles) CHECK(t < elsewhere || t >= rest);
    // Inside one piece nothing changes: a hole is as wide on a fine mesh as on two large triangles, texel by texel.
    auto painted = [](int n) {
        Mesh cloth;
        cloth.grid("shirt", n, n, [](float a, float b) { return btVector3(10, -10 + 20 * a, -10 + 20 * b); }, [](float a, float b) { return UV{.1f + .8f * a, .1f + .8f * b}; });
        const Surface one = cloth.surface();
        const ChunkIndex chunks = cloth.index();
        Masks images{one};
        HitResult hit = firstHit(one, chunks, identity(), ray({0, .37f, .61f}, {1, 0, 0}));
        paint(one, chunks, identity(), ray({0, .37f, .61f}, {1, 0, 0}), roundHole(2.f), hit, images.fn());
        return images.images.at(0).pixels;
    };
    const auto coarse = painted(1), fine = painted(37);
    int most = 0;
    for (size_t i = 0; i < coarse.size(); ++i) most = std::max(most, std::abs(int(coarse[i]) - int(fine[i])));
    CHECK(most <= 2);
    // A second hole after it on the same sheets of memory begins clean.
    CHECK(painted(37) == fine);
}

void testSeams() {
    // Three vertices in one place at a crease and one of a lining there, two that agree, and one alone.
    const btVector3 at[] = {{1, 2, 3}, {1, 2, 3}, {1, 2, 3}, {1, 2, 3}, {4, 5, 6}, {4, 5, 6}, {7, 8, 9}};
    const btVector3 way[] = {{0, 0, 1}, {0, .6f, .8f}, {0, -.6f, .8f}, {0, 0, -1}, {1, 0, 0}, {1, 0, 0}, {0, 1, 0}};
    const Seams seams(at, way, sizeof(btVector3), 7);
    auto of = [&](unsigned v) { const auto s = seams.of(v); return std::vector<uint32_t>(s.begin(), s.end()); };
    CHECK(of(0) == (std::vector<uint32_t>{0, 1, 2}) && of(1) == (std::vector<uint32_t>{0, 1, 2}) && of(2) == (std::vector<uint32_t>{0, 1, 2}));
    CHECK(of(3).empty() && of(4).empty() && of(5).empty() && of(6).empty() && of(7).empty() && of(~0u).empty());
    CHECK(Seams().of(0).empty() && Seams(at, way, sizeof(btVector3), 0).of(0).empty());
}

void testModelLetGo() {
    // The chunk index is made on a worker thread and kept beside the model, not the model by it: one nothing uses any more
    // goes, or no character shown while the holes are on would ever leave the memory.
    Body body;
    prepare(body.model);
    const std::weak_ptr<Model> gone = body.model;
    body.model.reset();
    for (int i = 0; i < 500 && !gone.expired(); ++i) std::this_thread::sleep_for(std::chrono::milliseconds(10));
    CHECK(gone.expired());
}

void testMovingBone() {
    // A cape skinned to bone 1, posed a quarter turn about z and 40 units along y from where it rests.
    auto pose = [](const btVector3& r) { return btVector3(-r.y(), r.x() + 40, r.z()); };
    Mesh m;
    m.posedGrid("cape", 40, 40, [](float s, float t) { return btVector3(10, -5 + 10 * s, -5 + 10 * t); }, [](float s, float t) { return UV{s, t}; }, pose, 1);
    Surface s = m.surface();
    ChunkIndex index = m.index();
    BoneMap posed = [](int bone, float m[12]) {
        if (bone != 1) return false;
        const float map[12] = {0, -1, 0, 0, 1, 0, 0, 40, 0, 0, 1, 0};
        std::memcpy(m, map, sizeof map);
        return true;
    };
    // The cape is drawn at y = 50 now: a shot there meets it through its posed chunks.
    const Ray atPose = ray({-1, 30, 2}, {0, 1, 0});
    HitResult h = firstHit(s, index, posed, atPose);
    CHECK(h.hit);
    CHECK((h.point - btVector3(-1, 50, 2)).length() < 1e-3f);
    CHECK(h.chunksTested > 0 && h.chunksTested * 4 < index.chunks.size());
    // Nothing is drawn where it rests.
    CHECK(!firstHit(s, index, posed, ray({0, 1, 2}, {1, 0, 0})).hit);
    // Boxes left at rest would miss it; every triangle tested finds it.
    CHECK(!firstHit(s, index, identity(), atPose).hit);
    CHECK(firstHit(s, index, identity(), atPose, true).hit);
    // And the hole lands where it was shot, in the cape's own texels.
    Masks masks{s};
    paint(s, index, posed, atPose, roundHole(), h, masks.fn());
    CHECK(masks.images.count(0) == 1);
    if (masks.images.count(0)) {
        // Rest (10, y, z) is drawn at (-y, 50, z): the point (-1, 50, 2) rests at y = 1, z = 2.
        CHECK(alphaAt(masks.images.at(0), (1 + 5) / 10.f, (2 + 5) / 10.f) == 0);
    }
}

void testSeamAndGutter() {
    // A shot at a sleeve's UV seam (angle 0, where u wraps from 1 to 0) cuts the texels on both sides of it.
    Mesh m;
    m.grid("Sleeve", 48, 12, [](float s, float t) { const float a = 2 * Pi * s; return btVector3(3 * std::cos(a), 3 * std::sin(a), -6 + 12 * t); },
           [](float s, float t) { return UV{s, t}; });
    Surface s = m.surface();
    ChunkIndex index = m.index();
    const Ray shot = ray({20, .2f, 0}, {-1, 0, 0});
    HitResult h = firstHit(s, index, identity(), shot);
    CHECK(h.hit);
    Masks masks{s};
    paint(s, index, identity(), shot, roundHole(), h, masks.fn());
    CHECK(masks.images.count(0) == 1);
    if (masks.images.count(0)) {
        const MaskImage& image = masks.images.at(0);
        CHECK(alphaAt(image, .5f / 512, .5f) == 0);
        CHECK(alphaAt(image, 1 - .5f / 512, .5f) == 0);
        CHECK(alphaAt(image, .99f, .5f) < 128);
        CHECK(alphaAt(image, .5f, .5f) == 255);
    }

    // An island that ends mid-texture: a hole across its edge also opens the gutter texel beside the edge, which
    // bilinear filtering reads there, and nothing further out.
    Mesh island;
    island.grid("skirt", 16, 16, [](float s, float t) { return btVector3(10, -8 + 16 * s, -8 + 16 * t); },
                [](float s, float t) { return UV{.2f + .4f * s, .2f + .4f * t}; });
    Surface is = island.surface();
    ChunkIndex ii = island.index();
    // The island's right edge, u = 0.6, is the cloth's y = 8: shoot it there.
    const Ray edgeShot = ray({0, 7.8f, 0}, {1, 0, 0});
    HitResult eh = firstHit(is, ii, identity(), edgeShot);
    CHECK(eh.hit);
    Masks im{is};
    paint(is, ii, identity(), edgeShot, roundHole(), eh, im.fn());
    CHECK(im.images.count(0) == 1);
    if (im.images.count(0)) {
        const MaskImage& image = im.images.at(0);
        // u = 0.6 is texel 307.2: the centres of texels up to 306 lie on the island, 307's is the gutter's.
        const size_t row = 204;              // v = 0.4, the cloth's z = 0
        auto alpha = [&](size_t x) { return image.pixels[(row * 512 + x) * 4 + 3]; };
        CHECK(image.covered[row * 512 + 306] == 1);
        CHECK(image.covered[row * 512 + 307] == 0);
        CHECK(alpha(306) == 0);
        CHECK(alpha(307) == 0);    // the gutter texel beside the edge
        CHECK(alpha(310) == 255);  // three texels out
    }
}

void testNames() {
    CHECK(tearableByDefault("Shirt", false));
    CHECK(tearableByDefault("Material12", false));
    CHECK(tearableByDefault("\xe6\x9c\x8d", false));                            // 服
    CHECK(tearableByDefault("\xe3\x82\xb9\xe3\x82\xab\xe3\x83\xbc\xe3\x83\x88", false));  // スカート
    CHECK(tearableByDefault("glasses", false));
    CHECK(tearableByDefault("hair ribbon", false));                              // an accessory on the hair
    CHECK(!tearableByDefault("skin", false));
    CHECK(!tearableByDefault("Face", false));
    CHECK(!tearableByDefault("eye_white", false));
    CHECK(!tearableByDefault("Hair_back", false));
    CHECK(!tearableByDefault("ShortHair", false) && !tearableByDefault("hair_short", false));
    CHECK(tearableByDefault("shorts", false) && tearableByDefault("Short_Pants", false));
    CHECK(!tearableByDefault("\xe9\xa1\x94", false));                            // 顔
    CHECK(!tearableByDefault("\xe9\xab\xaa", false));                            // 髪
    CHECK(!tearableByDefault("\xe8\x82\x8c", false));                            // 肌
    CHECK(!tearableByDefault("\xe7\x99\xbd\xe7\x9b\xae", false));                // 白目
    CHECK(!tearableByDefault("\xec\x96\xbc\xea\xb5\xb4", false));                // 얼굴
    CHECK(!tearableByDefault("arm skin", false));
    CHECK(!tearableByDefault("hand", false));
    CHECK(!tearableByDefault("\xe4\xbd\x93", false));                            // 体
    CHECK(tearableByDefault("\xe4\xbd\x93\xe6\x93\x8d\xe6\x9c\x8d", false));        // 体操服: clothing wins
    CHECK(tearableByDefault("armor", false));
    CHECK(tearableByDefault("necklace", false));
    // Names as imported characters have them: simplified Chinese faces, teeth and expressions stay whole; ornaments,
    // skirts, sleeves, socks, pants and head scarves tear.
    for (const char* body : {"\xe9\xa2\x9c", "\xe9\xa2\x9c""2", "\xe9\xbd\xbf", "\xe5\x8f\xa3\xe8\x88\x8c", "\xe7\x9d\xab\xe7\x9c\x89",
                             "\xe4\xbd\x93""1", "\xe5\x89\x8d\xe9\xab\xaa", "\xe9\xab\xae\xe5\xbd\xb1", "\xe5\xa4\xb4\xe5\x8f\x91",
                             "\xe8\xa1\xa8\xe6\x83\x85", "\xe7\x9a\xae\xe8\x82\xa4""1", "\xe8\x84\xb8", "\xe7\x9c\xbc\xe7\x99\xbd"})
        CHECK(!tearableByDefault(body, false));  // 颜 颜2 齿 口舌 睫眉 体1 前髪 髮影 头发 表情 皮肤1 脸 眼白
    for (const char* cloth : {"\xe5\xa4\xb4\xe9\xa5\xb0", "\xe8\xa2\x9c", "\xe8\xa3\xa4", "\xe8\xa3\x99\xe5\x86\x85""1", "\xe8\xa2\x96\xe5\xad\x90",
                              "\xe8\x84\x96\xe9\xa5\xb0", "\xe5\x8f\x91\xe9\xa5\xb0", "\xe5\xa4\xb4\xe5\xb7\xbe", "\xe8\xa1\xa3""2", "\xe9\x9e\x8b\xe5\xad\x90"})
        CHECK(tearableByDefault(cloth, false));  // 头饰 袜 裤 裙内1 袖子 脖饰 发饰 头巾 衣2 鞋子
    // With words of both, the last one names the part: nails, skin and faces of characters whose every part carries an
    // outfit's name stay whole; what is worn on a head, a hand or an ear tears.
    for (const char* whole : {"Cloth1-BodySkin", "Rin_Swimsuit_C_Face01_A__face", "Rin_Swimsuit_C_Pupil01_A__eye", "Rin_Swimsuit_C_Hair01_B__hair", "FingerNails", "Cloth_FingerNails",
                              "BodySkin(Shoes)", "ToeNails(NoShoes/Hide)", "Feet(Shoes)", "(Face)", "hair_fringe", "MI_Bangs", "IrisRing01", "Emotions2", "Shy", "Tears", "torso",
                              "\xe6\x8c\x87\xe7\x94\xb2", "\xe8\xb6\xbe\xe7\x94\xb2", "\xe6\x89\x8b\xe6\x8c\x87\xe7\x94\xb2", "\xe6\xb3\xb3\xe8\xa3\x85\xe9\xa2\x9c", "\xe9\x9d\xa2""2+", "\xe9\xa1\x8f", "\xe9\xbd\x92", "\xe8\xba\xab\xe9\xab\x94",
                              "\xe5\x90\x8e\xe8\x84\x91\xe5\x8b\xba", "\xe5\x88\x98\xe6\xb5\xb7", "\xe6\xb6\x99", "\xe8\x82\x8c\xef\xbc\x88\xe9\x9d\xb4\xef\xbc\x89", "\xe8\xa3\x99\xe5\xad\x90\xe8\x82\x8c", "\xe7\x9e\xb3\xe7\x8e\xaf"})
        CHECK(!tearableByDefault(whole, false));  // 指甲 趾甲 手指甲 泳装颜 面2+ 顏 齒 身體 后脑勺 刘海 涙 肌（靴） 裙子肌 瞳环
    for (const char* cloth : {"HairBand", "Hair_Clip", "FaceMask", "eyepatch", "Leg Ring", "ArmBand", "Body_Belt", "Body01_cloth", "hand armor", "Down_Hairpin", "NeckChain", "CatEars", "Weapon(Leg/Hide)", "Dress(Skin)",
                              "\xe6\x89\x8b\xe5\xa5\x97", "\xe8\x80\xb3\xe7\x8e\xaf", "\xe8\x85\xbf\xe7\x8e\xaf", "\xe6\x89\x8b\xe7\x94\xb2", "\xe5\x8f\x91\xe5\xb8\xa6", "\xe7\x9c\xbc\xe7\xbd\xa9", "\xe9\x9d\xa2\xe5\x85\xb7", "\xe8\xa2\x96\xe5\x8f\xa3",
                              "\xe6\x89\x8b\xe8\x87\x82\xe9\x87\x91\xe5\xb1\x9e", "\xe8\xa1\xa3\xe6\x9c\x8d\xe5\x8f\x91\xe5\x85\x89", "\xe5\x8f\x91\xe5\x85\x89", "\xe8\xa3\x99\xe9\x9d\xa2"})
        CHECK(tearableByDefault(cloth, false));  // 手套 耳环 腿环 手甲 发带 眼罩 面具 袖口 手臂金属 衣服发光 发光 裙面
    // A part named for the body that the hair and clothing physics moves is cloth; hair stays hair.
    CHECK(tearableByDefault("body2", true));
    CHECK(!tearableByDefault("hair", true));
    CHECK(!tearableByDefault("face", true));
    // A character's parts are asked once, with what moves them.
    Model m;
    m.bones.resize(1);
    for (const char* name : {"shirt", "face"}) { Material part; part.name = name; m.materials.push_back(part); }
    InstanceView v;
    v.clothing = {1, 0};
    v.surface.parts = {{0, 0}, {0, 0}};
    setTearable(v, Options{});
    CHECK(v.surface.tearableParts == std::vector<uint8_t>({1, 0}));
}
} // namespace

// mmdhl_damage_tests --sizes <model.bin> ...: what a hole costs on a real character at 512, 1024 and 2048: milliseconds without the renderer's
// part, the memory of the natives, and the video memory of the masks with their mip levels.
int measureSizes(int argc, char** argv) {
    static std::map<uint64_t, uint32_t> masks; static uint64_t next; static size_t sent;
    static const MaskApi counting{fakeVersion, [](uint32_t size, const void*, uint32_t, uint64_t* out) -> int { masks[*out = ++next] = size; return RTXMASK_OK; }, [](uint64_t, uint32_t, uint32_t, uint32_t w, uint32_t h, const void*, uint32_t) -> int { sent += size_t(w) * h * 4; return RTXMASK_OK; }, [](uint64_t handle) -> int { masks.erase(handle); return RTXMASK_OK; }, fakeSet, nullptr};
    overrideMaskApi(&counting);
    for (int m = 2; m < argc; ++m) for (unsigned size : {512u, 1024u, 2048u}) {
        World host; const auto model = parse(readFile(argv[m]));
        auto& p = host.get(host.create(model, {{"backend", "source"}, {"presentationDriven", true}, {"secondaryBackend", "cpu_mt_v2"}, {"secondaryCollision", 0}}));
        std::vector<btTransform> pose; for (const auto& bone : p.sourceRig->bones) pose.push_back(bone.rest);
        for (int f = 1; f <= 5; ++f) { p.submitPresentationPose(pose, f / 60., uint64_t(f)); p.secondary->waitAsyncIdle(); p.stepSource(); p.ensureSnapshot(); }
        masks.clear(); sent = 0; p.damage = std::make_unique<InstanceDamage>();
        std::vector<double> first, later; size_t parts = 0;
        for (int round = 0; round < 3; ++round) for (int k = 0; k < 24; ++k) {
            const float turn = float(k) * 2.4f + float(round) * .11f, height = 14 + 2 * float(k); const btVector3 way(-std::cos(turn), -std::sin(turn), 0);
            Options o = roundHole(.35f); o.fray = .35f; o.fringe = .3f; o.darkness = .55f; o.depth = 6; o.maskSize = size; o.seed = uint32_t(k + round * 100); o.length = 200;
            const Json r = p.damage->hit(p, Ray{btVector3(0, 0, height) - way * 60, way, 200}, o); if (!r.value("hit", false)) continue;
            const size_t now = masks.size(); (now > parts ? first : later).push_back(r.value("ms", 0.)); parts = now;
        }
        size_t video = 0; std::map<uint32_t, int> of; for (const auto& [handle, s] : masks) { video += size_t(s) * s * 16 / 3; of[s]++; }
        auto line = [](std::vector<double>& v) { std::sort(v.begin(), v.end()); return v.empty() ? std::string("none") : std::to_string(v[v.size() / 2]).substr(0, 5) + " (longest " + std::to_string(v.back()).substr(0, 5) + ", " + std::to_string(v.size()) + ")"; };
        std::printf("%u: a hole that needs a new mask %s ms, a further one %s ms; %zu torn parts (", size, line(first).c_str(), line(later).c_str(), parts);
        for (const auto& [s, n] : of) std::printf(" %d of %u", n, s);
        std::printf(" ), natives %.1f MB, video %.1f MB, sent %.1f MB in all\n", double(p.damage->bytes()) / 1048576, double(video) / 1048576, double(sent) / 1048576);
    }
    overrideMaskApi(nullptr);
    return 0;
}

int main(int argc, char** argv) {
    try {
        if (argc > 2 && std::string(argv[1]) == "--sizes") return measureSizes(argc, argv);
        if (argc < 2) throw std::runtime_error("usage: mmdhl_damage_tests <native-chain.pmx>");
        testPlane();
        testSleeve();
        testMirrored();
        testMeshHoles();
        testGrazingAndLimits();
        testUnusedMaskReleased();
        testRefusedMask();
        testRevisionsNeverReturn();
        testModelLetGo();
        testRebuild();
        testStampsOverlap();
        testForgottenShots();
        testMaskSizes();
        testFineTexture();
        testRepeatedTexture();
        testRaggedEdge();
        testEarlierPose();
        testMovingBone();
        testSeamAndGutter();
        testNames();
        testBeneath();
        testCutEndsAtTheBody();
        testLayerBeneath();
        testSeamBesideAnotherPiece();
        testSeams();
        testWordEnded();
        testSkin();
        testRealCharacter(argv[1]);
    } catch (const std::exception& e) {
        std::printf("FAIL: exception %s\n", e.what());
        ++failures;
    }
    std::printf("%lld checks, %d failed\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
