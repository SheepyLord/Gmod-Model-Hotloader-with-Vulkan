// Bullet damage on imported characters (damage.hpp).
#include "damage.hpp"
#include "hands/hands.hpp"
#include "rig.hpp"
#include "secondary.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <map>
#include <future>
#include <mutex>
#include <numeric>
#include <set>
#include <stdexcept>
#include <unordered_map>
#include <utility>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif

namespace mmd::damage {
namespace {

std::atomic<const MaskApi*> overridden{nullptr};

MaskApi resolve() {
    MaskApi api;
#ifdef _WIN32
    // The RTX Remix runtime the loader put in this process: its rtxmask_* exports (runtime patch 0152), API 1.
    HMODULE d3d9 = GetModuleHandleW(L"d3d9.dll");
    if (!d3d9) return api;
    auto find = [&](const char* name) { return reinterpret_cast<void*>(GetProcAddress(d3d9, name)); };
    api.version = reinterpret_cast<rtxmask_GetApiVersionFn>(find("rtxmask_GetApiVersion"));
    if (!api.version || api.version() != RTXMASK_API_VERSION) return MaskApi{};
    api.create = reinterpret_cast<rtxmask_CreateFn>(find("rtxmask_Create"));
    api.update = reinterpret_cast<rtxmask_UpdateRectFn>(find("rtxmask_UpdateRect"));
    api.destroy = reinterpret_cast<rtxmask_DestroyFn>(find("rtxmask_Destroy"));
    api.setForDraws = reinterpret_cast<rtxmask_SetForDrawsFn>(find("rtxmask_SetForDraws"));
    api.stats = reinterpret_cast<rtxmask_GetStatsFn>(find("rtxmask_GetStats"));
    if (!api.ready()) return MaskApi{};
#endif
    return api;
}

float smooth(float edge0, float edge1, float x) {
    if (edge1 <= edge0) return x < edge0 ? 0.f : 1.f;
    const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.f, 1.f);
    return t * t * (3.f - 2.f * t);
}

btVector3 position(const DrawVertex& v) { return {v.x, v.y, v.z}; }

btVector3 perpendicular(const btVector3& d) {
    btVector3 axis = std::abs(d.z()) < .9f ? btVector3(0, 0, 1) : btVector3(1, 0, 0);
    btVector3 u = axis.cross(d);
    return u / u.length();
}

// Across a shot, where the ragged edge of its hole begins.
btVector3 across(const Ray& ray) {
    const btVector3 side = ray.side - ray.direction * ray.side.dot(ray.direction);
    return side.length2() > 1e-6f ? side / side.length() : perpendicular(ray.direction);
}

// The segment [0, length] of a ray through a box grown by `grow`: whether they meet.
bool rayBox(const Ray& ray, const btVector3& lo, const btVector3& hi, float grow) {
    float t0 = 0, t1 = ray.length;
    for (int a = 0; a < 3; ++a) {
        const float o = ray.origin[a], d = ray.direction[a], l = lo[a] - grow, h = hi[a] + grow;
        if (std::abs(d) < 1e-12f) { if (o < l || o > h) return false; continue; }
        float n = (l - o) / d, f = (h - o) / d;
        if (n > f) std::swap(n, f);
        t0 = std::max(t0, n); t1 = std::min(t1, f);
        if (t0 > t1) return false;
    }
    return true;
}

// The point of a 2D triangle nearest to (px, py) as barycentric weights, and its squared distance (Ericson,
// Real-Time Collision Detection, 5.1.5).
float closestInTriangle(float px, float py, float ax, float ay, float bx, float by, float cx, float cy, float& w0, float& w1, float& w2) {
    auto dot = [](float x0, float y0, float x1, float y1) { return x0 * x1 + y0 * y1; };
    const float abx = bx - ax, aby = by - ay, acx = cx - ax, acy = cy - ay, apx = px - ax, apy = py - ay;
    auto result = [&](float a0, float a1, float a2) {
        w0 = a0; w1 = a1; w2 = a2;
        const float qx = ax * a0 + bx * a1 + cx * a2 - px, qy = ay * a0 + by * a1 + cy * a2 - py;
        return qx * qx + qy * qy;
    };
    const float d1 = dot(abx, aby, apx, apy), d2 = dot(acx, acy, apx, apy);
    if (d1 <= 0 && d2 <= 0) return result(1, 0, 0);
    const float bpx = px - bx, bpy = py - by, d3 = dot(abx, aby, bpx, bpy), d4 = dot(acx, acy, bpx, bpy);
    if (d3 >= 0 && d4 <= d3) return result(0, 1, 0);
    const float vc = d1 * d4 - d3 * d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) { const float t = d1 / (d1 - d3); return result(1 - t, t, 0); }
    const float cpx = px - cx, cpy = py - cy, d5 = dot(abx, aby, cpx, cpy), d6 = dot(acx, acy, cpx, cpy);
    if (d6 >= 0 && d5 <= d6) return result(0, 0, 1);
    const float vb = d5 * d2 - d1 * d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) { const float t = d2 / (d2 - d6); return result(1 - t, 0, t); }
    const float va = d3 * d6 - d5 * d4;
    if (va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0) { const float t = (d4 - d3) / ((d4 - d3) + (d5 - d6)); return result(0, 1 - t, t); }
    const float denom = 1.f / (va + vb + vc), t1 = vb * denom, t2 = vc * denom;
    return result(1 - t1 - t2, t1, t2);
}

// Moller-Trumbore, both windings: the distance along the ray, or a negative number.
float intersect(const Ray& ray, const btVector3& a, const btVector3& b, const btVector3& c) {
    const btVector3 e1 = b - a, e2 = c - a, p = ray.direction.cross(e2);
    const float det = e1.dot(p);
    if (std::abs(det) < 1e-12f) return -1;
    const float inv = 1.f / det;
    const btVector3 s = ray.origin - a;
    const float u = s.dot(p) * inv;
    if (u < 0 || u > 1) return -1;
    const btVector3 q = s.cross(e1);
    const float v = ray.direction.dot(q) * inv;
    if (v < 0 || u + v > 1) return -1;
    const float t = e2.dot(q) * inv;
    return t >= 0 && t <= ray.length ? t : -1;
}

btVector3 transformPoint(const std::array<float, 12>& m, const btVector3& p) {
    return {m[0] * p.x() + m[1] * p.y() + m[2] * p.z() + m[3], m[4] * p.x() + m[5] * p.y() + m[6] * p.z() + m[7],
            m[8] * p.x() + m[9] * p.y() + m[10] * p.z() + m[11]};
}

// The candidate triangles of a segment (grown by `grow`): every chunk whose posed box it meets; every triangle when
// exhaustive, or a chunk without a bone map.
template <typename Visit>
void candidates(const Surface& s, PosedChunks& posed, const Ray& segment, float grow, bool exhaustive, unsigned& chunksTested, Visit&& visit) {
    const ChunkIndex& index = posed.index;
    if (exhaustive || index.chunks.empty()) {
        for (uint32_t t = 0; t < s.triangleCount(); ++t) visit(t);
        return;
    }
    for (size_t c = 0; c < index.chunks.size(); ++c) {
        btVector3 lo, hi;
        if (posed.box(c, lo, hi) && !rayBox(segment, lo, hi, grow)) continue;
        chunksTested++;
        const auto& chunk = index.chunks[c];
        for (uint32_t i = chunk.first; i < chunk.first + chunk.count; ++i) visit(index.triangles[i]);
    }
}

std::string lowerAscii(std::string_view s) {
    std::string out(s);
    for (auto& c : out) if (c >= 'A' && c <= 'Z') c = char(c - 'A' + 'a');
    return out;
}

bool containsAny(const std::string& text, std::initializer_list<const char*> words) {
    for (const char* w : words) if (text.find(w) != std::string::npos) return true;
    return false;
}

struct ModelData {
    ChunkIndex index;
    BodyShape shape;                // the model at rest; it reads the model's own vertices
    Seams seams;
    std::vector<uint8_t> moved;     // per part: the hair and clothing physics move most of it
    std::vector<uint8_t> clothing;  // per part: whether the default rule lets it tear
    std::vector<uint8_t> hair;      // per part: named for hair
};

// The chunk index and part facts of a model, built once (on a worker thread when prepare() asks first).
std::shared_ptr<const ModelData> buildModelData(const Model& m) {
    auto out = std::make_shared<ModelData>();
    std::vector<btVector3> rest(m.vertices.size());
    std::vector<int> dominant(m.vertices.size(), -1);
    for (size_t i = 0; i < m.vertices.size(); ++i) {
        rest[i] = m.vertices[i].position;
        float best = 0;
        for (int k = 0; k < 4; ++k)
            if (m.vertices[i].bones[size_t(k)] >= 0 && m.vertices[i].weights[size_t(k)] > best) { best = m.vertices[i].weights[size_t(k)]; dominant[i] = m.vertices[i].bones[size_t(k)]; }
    }
    out->index = ChunkIndex::build(rest, m.indices, dominant);
    const auto movedBones = hands::physicsMovedBones(m);
    out->moved.assign(m.materials.size(), 0);
    for (size_t part = 0; part < m.materials.size(); ++part) {
        const auto& r = m.materials[part];
        size_t total = 0, moved = 0;
        for (size_t i = r.first; i + 2 < size_t(r.first) + r.count && i + 2 < m.indices.size(); i += 3) {
            int d = dominant[m.indices[i]];
            total++;
            if (d >= 0 && size_t(d) < movedBones.size() && movedBones[size_t(d)]) moved++;
        }
        out->moved[part] = total && moved * 2 >= total;
        out->clothing.push_back(tearableByDefault(r.name, out->moved[part] != 0));
        out->hair.push_back(namedHair(r.name));
    }
    if (m.vertices.empty()) return out;
    // A triangle swings when the physics moves two of its corners.
    std::vector<uint8_t> swinging(m.indices.size() / 3, 0);
    for (size_t t = 0; t < swinging.size(); ++t) {
        int count = 0;
        for (size_t k = 0; k < 3; ++k) {
            const unsigned vertex = m.indices[t * 3 + k];
            const int bone = vertex < dominant.size() ? dominant[vertex] : -1;
            count += bone >= 0 && size_t(bone) < movedBones.size() && movedBones[size_t(bone)];
        }
        swinging[t] = count >= 2;
    }
    out->shape = BodyShape(&m.vertices[0].position, &m.vertices[0].normal, sizeof(Vertex), m.vertices.size(), m.indices, std::move(swinging), bodyLine(m));
    out->seams = Seams(&m.vertices[0].position, &m.vertices[0].normal, sizeof(Vertex), m.vertices.size());
    return out;
}

struct CacheEntry {
    std::weak_ptr<const Model> model;
    std::shared_future<std::shared_ptr<const ModelData>> data;
};
std::mutex cacheMutex;
std::map<const Model*, CacheEntry> cache;

std::shared_future<std::shared_ptr<const ModelData>> modelDataFuture(const std::shared_ptr<Model>& model, bool async) {
    std::promise<std::shared_ptr<const ModelData>> made;
    std::shared_future<std::shared_ptr<const ModelData>> data;
    {
        std::lock_guard lock(cacheMutex);
        // A worker holds its model while it reads it, so an expired entry's work is all but done: dropping it hardly waits.
        for (auto it = cache.begin(); it != cache.end();) { if (it->second.model.expired()) it = cache.erase(it); else ++it; }
        auto found = cache.find(model.get());
        if (found != cache.end() && found->second.data.valid()) return found->second.data;
        if (async) {
            // The future keeps its function for as long as it lives, so that lets go of the model itself.
            data = std::async(std::launch::async, [keep = std::shared_ptr<const Model>(model)]() mutable {
                return buildModelData(*std::exchange(keep, nullptr)); }).share();
            cache[model.get()] = {model, data};
            return data;
        }
        data = made.get_future().share();
        cache[model.get()] = {model, data};
    }
    // Built here, outside the lock; a thread asking meanwhile waits on the same future.
    try {
        made.set_value(buildModelData(*model));
    } catch (...) {
        made.set_exception(std::current_exception());
        std::lock_guard lock(cacheMutex);
        cache.erase(model.get());
    }
    return data;
}

std::shared_ptr<const ModelData> modelData(const std::shared_ptr<Model>& model) { return modelDataFuture(model, false).get(); }

// The mask that darkens what is drawn inside something hollow that is no body: one for every character, made when the first
// needs it and destroyed with the last.
std::shared_ptr<const uint64_t> darkMask() {
    static std::weak_ptr<const uint64_t> shared;
    if (auto held = shared.lock()) return held;
    constexpr unsigned Size = 512;
    std::vector<uint8_t> pixels(size_t(Size) * Size * 4);
    for (size_t i = 0; i < pixels.size(); i += 4) { pixels[i] = 34; pixels[i + 1] = 30; pixels[i + 2] = 28; pixels[i + 3] = 255; }
    uint64_t mask = 0;
    const auto& api = maskApi();
    if (!api.create || api.create(Size, pixels.data(), Size * 4, &mask) != RTXMASK_OK || !mask) return nullptr;
    std::shared_ptr<const uint64_t> made(new uint64_t(mask), [](const uint64_t* one) {
        if (const auto& now = maskApi(); now.destroy) now.destroy(*one);
        delete one;
    });
    shared = made;
    return made;
}

std::atomic<int> chosenLining{int(Lining::Skin)};

uint32_t nextSeed() {
    static std::atomic<uint32_t> counter{0x9e3779b9u};
    return counter.fetch_add(0x6d2b79f5u) * 2654435761u + 1;
}

} // namespace

const MaskApi& maskApi() {
    if (const MaskApi* api = overridden.load()) return *api;
    static const MaskApi resolved = resolve();
    return resolved;
}

void overrideMaskApi(const MaskApi* api) { overridden.store(api); }

void setLining(Lining l) { chosenLining.store(int(l)); }
Lining lining() { return Lining(chosenLining.load()); }

void settle() {
    forgetSkins();
    std::map<const Model*, CacheEntry> old;
    { std::lock_guard lock(cacheMutex); old.swap(cache); }
}   // each waits for its worker here

Json runtimeStats() {
    const auto& api = maskApi();
    if (!api.stats) return nullptr;
    rtxmask_Stats s{};
    s.structSize = sizeof(s);
    if (api.stats(&s) != RTXMASK_OK) return nullptr;
    return {{"masksAlive", s.masksAlive}, {"bytesHeld", s.bytesHeld}, {"masksCreated", s.masksCreated}, {"masksDestroyed", s.masksDestroyed},
            {"rectsQueued", s.rectsQueued}, {"rectsWritten", s.rectsWritten}, {"drawsMasked", s.drawsMasked}, {"drawsBound", s.drawsBound},
            {"setsWithoutDraw", s.setsWithoutDraw}, {"staleDraws", s.staleDraws}, {"slotsReleased", s.slotsReleased},
            {"releasesPending", s.releasesPending}, {"deviceReady", s.deviceReady}};
}

void MaskImage::reset(unsigned s) {
    size = s;
    pixels.assign(size_t(s) * size_t(s) * 4, 255);
}

int Surface::partOf(size_t triangle) const {
    const size_t index = triangle * 3;
    // Parts are index ranges in order; the last range that starts at or before the triangle.
    auto it = std::upper_bound(parts.begin(), parts.end(), index, [](size_t i, const std::pair<unsigned, unsigned>& p) { return i < p.first; });
    if (it == parts.begin()) return -1;
    --it;
    return index < size_t(it->first) + it->second ? int(it - parts.begin()) : -1;
}

ChunkIndex ChunkIndex::build(std::span<const btVector3> rest, std::span<const unsigned> indices, std::span<const int> dominantBone, size_t chunkSize) {
    ChunkIndex out;
    const size_t triangles = indices.size() / 3;
    std::map<int, std::vector<uint32_t>> groups;
    btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo;
    for (size_t t = 0; t < triangles; ++t) {
        unsigned a = indices[t * 3];
        if (a >= rest.size() || indices[t * 3 + 1] >= rest.size() || indices[t * 3 + 2] >= rest.size()) continue;
        groups[a < dominantBone.size() ? dominantBone[a] : -1].push_back(uint32_t(t));
        for (int k = 0; k < 3; ++k) { lo.setMin(rest[indices[t * 3 + k]]); hi.setMax(rest[indices[t * 3 + k]]); }
    }
    out.pad = triangles ? (hi - lo).length() * .01f : 0.f;
    auto centre = [&](uint32_t t) { return (rest[indices[t * 3]] + rest[indices[t * 3 + 1]] + rest[indices[t * 3 + 2]]) / 3.f; };
    for (auto& [bone, list] : groups) {
        // Split at the median of the centres along the widest axis until a piece holds at most chunkSize.
        std::vector<std::pair<size_t, size_t>> work{{0, list.size()}};
        while (!work.empty()) {
            auto [first, last] = work.back(); work.pop_back();
            btVector3 clo(1e30f, 1e30f, 1e30f), chi = -clo;
            for (size_t i = first; i < last; ++i) { btVector3 c = centre(list[i]); clo.setMin(c); chi.setMax(c); }
            if (last - first <= chunkSize || (chi - clo).length2() < 1e-12f) {
                Chunk chunk;
                chunk.bone = bone;
                chunk.first = uint32_t(out.triangles.size());
                chunk.count = uint32_t(last - first);
                chunk.lo = btVector3(1e30f, 1e30f, 1e30f); chunk.hi = -chunk.lo;
                for (size_t i = first; i < last; ++i) {
                    out.triangles.push_back(list[i]);
                    for (int k = 0; k < 3; ++k) { chunk.lo.setMin(rest[indices[list[i] * 3 + k]]); chunk.hi.setMax(rest[indices[list[i] * 3 + k]]); }
                }
                out.chunks.push_back(chunk);
                continue;
            }
            const btVector3 size = chi - clo;
            const int axis = size.x() >= size.y() && size.x() >= size.z() ? 0 : size.y() >= size.z() ? 1 : 2;
            const size_t middle = first + (last - first) / 2;
            std::nth_element(list.begin() + std::ptrdiff_t(first), list.begin() + std::ptrdiff_t(middle), list.begin() + std::ptrdiff_t(last),
                             [&](uint32_t a, uint32_t b) { return centre(a)[axis] < centre(b)[axis]; });
            work.push_back({first, middle});
            work.push_back({middle, last});
        }
    }
    return out;
}

PosedChunks::PosedChunks(const ChunkIndex& i, BoneMap b) : index(i), bones(std::move(b)), boxes(i.chunks.size()) {}

bool PosedChunks::box(size_t c, btVector3& lo, btVector3& hi) {
    Box& b = boxes[c];
    if (!b.made) {
        b.made = true;
        const auto& chunk = index.chunks[c];
        auto [it, fresh] = maps.try_emplace(chunk.bone);
        if (fresh) it->second.first = bones && bones(chunk.bone, it->second.second.data());
        b.posed = it->second.first;
        if (b.posed) {
            const btVector3 pad = (chunk.hi - chunk.lo) * .2f + btVector3(1, 1, 1) * index.pad;
            b.lo = btVector3(1e30f, 1e30f, 1e30f); b.hi = -b.lo;
            for (int corner = 0; corner < 8; ++corner) {
                const btVector3 w = transformPoint(it->second.second, btVector3(corner & 1 ? chunk.hi.x() + pad.x() : chunk.lo.x() - pad.x(),
                                                                                corner & 2 ? chunk.hi.y() + pad.y() : chunk.lo.y() - pad.y(),
                                                                                corner & 4 ? chunk.hi.z() + pad.z() : chunk.lo.z() - pad.z()));
                b.lo.setMin(w); b.hi.setMax(w);
            }
        }
    }
    lo = b.lo; hi = b.hi;
    return b.posed;
}

HitResult firstHit(const Surface& s, const ChunkIndex& index, const BoneMap& bones, const Ray& ray, bool exhaustive) {
    PosedChunks posed(index, bones);
    return firstHit(s, posed, ray, exhaustive);
}

HitResult firstHit(const Surface& s, PosedChunks& posed, const Ray& ray, bool exhaustive) {
    HitResult r;
    float best = ray.length;
    candidates(s, posed, ray, 0.f, exhaustive, r.chunksTested, [&](uint32_t t) {
        if (!s.drawnTriangles.empty() && (t >= s.drawnTriangles.size() || !s.drawnTriangles[t])) return;
        const int part = s.partOf(t);
        if (part < 0 || (!s.visibleParts.empty() && !s.visibleParts[size_t(part)])) return;
        r.trianglesTested++;
        const unsigned ia = s.indices[t * 3], ib = s.indices[t * 3 + 1], ic = s.indices[t * 3 + 2];
        if (ia >= s.vertices.size() || ib >= s.vertices.size() || ic >= s.vertices.size()) return;
        const float hit = intersect(ray, position(s.vertices[ia]), position(s.vertices[ib]), position(s.vertices[ic]));
        if (hit < 0) return;
        if (hit <= best) { best = hit; r.hit = true; r.t = hit; r.triangle = int(t); r.part = part; }
        const bool tearable = s.tearableParts.empty() || s.tearableParts[size_t(part)];
        if (tearable && (!r.tear || hit < r.tearT)) { r.tear = true; r.tearT = hit; r.tearPart = part; }
    });
    if (r.hit) r.point = ray.origin + ray.direction * r.t;
    return r;
}

namespace {
// A triangle laid on its texture: how much of each corner a texel has goes evenly along a row and from row to row.
struct OnTexture {
    float ua = 0, va = 0, ub = 0, vb = 0, uc = 0, vc = 0;   // the corners, in texels
    float x0 = 0, x1 = -1, y0 = 0, y1 = -1;                 // the texels that may lie within the margin
    float area = 0, step[3] = {}, down[3] = {}, grown[3] = {};
    // margin: how far beside the triangle a texel's centre may lie. Empty (y1 < y0) for a triangle without an area or one
    // that goes over dozens of copies of its texture.
    OnTexture(const DrawVertex& a, const DrawVertex& b, const DrawVertex& c, float size, float margin) {
        ua = a.u * size; va = a.v * size; ub = b.u * size; vb = b.v * size; uc = c.u * size; vc = c.v * size;
        const float det = (ub - ua) * (vc - va) - (uc - ua) * (vb - va);
        area = std::abs(det) * .5f;
        if (!(area > 1e-6f) || !std::isfinite(det)) return;
        const float left = std::floor(std::min({ua, ub, uc}) - .5f - margin), right = std::ceil(std::max({ua, ub, uc}) - .5f + margin);
        const float top = std::floor(std::min({va, vb, vc}) - .5f - margin), bottom = std::ceil(std::max({va, vb, vc}) - .5f + margin);
        if (!(right - left <= size * 64 && bottom - top <= size * 64)) return;
        const float inv = 1.f / det;
        step[1] = (vc - va) * inv; step[2] = (va - vb) * inv; step[0] = -step[1] - step[2];
        down[1] = (ua - uc) * inv; down[2] = (ub - ua) * inv; down[0] = -down[1] - down[2];
        for (int k = 0; k < 3; ++k) grown[k] = 1e-4f + margin * std::sqrt(step[k] * step[k] + down[k] * down[k]);
        x0 = left; x1 = right; y0 = top; y1 = bottom;
    }
    // The texels of row y (from x0 on) no further out than the margin, and the corners' shares at the row's start.
    bool row(long long y, float first[3], long long& from, long long& to) const {
        const float px = x0 + .5f - ua, py = float(y) + .5f - va;
        first[1] = px * step[1] + py * down[1]; first[2] = px * step[2] + py * down[2]; first[0] = 1 - first[1] - first[2];
        float low = 0, high = x1 - x0;
        for (int k = 0; k < 3; ++k) {
            const float room = -grown[k] - first[k];
            if (step[k] > 1e-12f) low = std::max(low, room / step[k]);
            else if (step[k] < -1e-12f) high = std::min(high, room / step[k]);
            else if (room > 0) return false;
        }
        if (!(low <= high)) return false;
        from = (long long)std::ceil(low); to = (long long)std::floor(high);
        return from <= to;
    }
};
}

namespace {
// Sheets of the last shots (paint: what a shot asks of each texel of a part, and which of them the triangles near it cover),
// untouched again, kept for the next one. Main thread, as hits.
constexpr uint16_t Untouched = 0xffff;
struct Sheet { std::vector<uint16_t> texels; std::vector<uint8_t> own; };
std::vector<Sheet>& spareSheets() {
    static std::vector<Sheet> spare;
    return spare;
}
}

unsigned grainOf(const Surface& s, unsigned part, unsigned size) {
    if (!size || part >= s.parts.size()) return 1;
    // Per part of the surface: how often its texels can be halved before they are coarser than Fine.
    constexpr int Halvings = 3;
    const float fine = Fine * 512.f / float(size), dense = 1.f / (fine * fine);
    double share[Halvings + 1] = {}, whole = 0;
    const auto [first, count] = s.parts[part];
    for (size_t i = first; i + 2 < size_t(first) + count && i + 2 < s.indices.size(); i += 3) {
        const unsigned ia = s.indices[i], ib = s.indices[i + 1], ic = s.indices[i + 2];
        if (ia >= s.vertices.size() || ib >= s.vertices.size() || ic >= s.vertices.size()) continue;
        const DrawVertex& a = s.vertices[ia]; const DrawVertex& b = s.vertices[ib]; const DrawVertex& c = s.vertices[ic];
        const float area = (position(b) - position(a)).cross(position(c) - position(a)).length();
        const float texels = std::abs((b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v)) * float(size) * float(size);
        if (!(area > 0) || !std::isfinite(area) || !std::isfinite(texels)) continue;
        int halvings = 0;
        for (float needed = area * dense * 4; halvings < Halvings && texels >= needed; needed *= 4) halvings++;
        share[halvings] += area;
        whole += area;
    }
    // As coarse as all but a twentieth of it allows.
    int halvings = 0;
    for (double coarser = share[0]; halvings < Halvings && whole > 0 && coarser <= whole * .05; coarser += share[halvings]) halvings++;
    return 1u << halvings;
}

void cover(MaskImage& image, const Surface& s, unsigned part) {
    const unsigned size = image.size / image.coverStep();
    image.covered.assign(size_t(size) * size, 0);
    if (!size || part >= s.parts.size()) return;
    // A part that repeats its texture hundreds of times has long covered it all when this ends.
    long long budget = 256 << 20;
    const auto [first, count] = s.parts[part];
    for (size_t i = first; i + 2 < size_t(first) + count && i + 2 < s.indices.size() && budget > 0; i += 3) {
        const unsigned ia = s.indices[i], ib = s.indices[i + 1], ic = s.indices[i + 2];
        if (ia >= s.vertices.size() || ib >= s.vertices.size() || ic >= s.vertices.size()) continue;
        const OnTexture at(s.vertices[ia], s.vertices[ib], s.vertices[ic], float(size), 0);
        for (long long y = (long long)at.y0; y <= (long long)at.y1 && budget > 0; ++y) {
            float share[3];
            long long from, to;
            budget -= 16;   // a row takes its time, however short
            if (!at.row(y, share, from, to)) continue;
            budget -= to - from + 1;
            // The texture repeats: a row past its edge goes on at the other. Sizes are powers of two.
            uint8_t* row = &image.covered[size_t(unsigned(y) & (size - 1)) * size];
            for (long long x = (long long)at.x0 + from, left = to - from + 1; left > 0;) {
                const unsigned tx = unsigned(x) & (size - 1);
                const long long run = std::min<long long>(left, size - tx);
                std::memset(row + tx, 1, size_t(run));
                x += run; left -= run;
            }
        }
    }
}

namespace {
// Where a hit's cut runs along its ray and how far around it: from just before the first tearable surface (the fringe's
// reach) to the depth behind it or to where the body ends it, at least the hole's own size, so the rim of a hole in a
// curved sleeve is whole. Empty (s1 < s0) for a hit that cuts nothing.
struct Cut { float radius, fray, fringe, reach, behind, s0 = 0, s1 = -1; Ray segment; };
Cut cutOf(const Ray& ray, const Options& o, const HitResult& hit) {
    Cut c;
    c.radius = std::max(o.radius, .01f); c.fray = std::clamp(o.fray, 0.f, .9f); c.fringe = std::max(o.fringe, 0.f);
    const float widest = c.radius * (1 + c.fray);
    c.reach = widest + c.fringe;
    c.behind = std::max(std::max(o.depth, 0.f), widest);
    if (hit.ends >= 0) c.behind = std::min(c.behind, std::max(hit.ends, widest));
    if (!hit.tear || hit.tearT - hit.t > std::max(o.through, 0.f)) return c;
    c.s0 = std::max(0.f, hit.tearT - c.reach);
    c.s1 = std::min(ray.length, hit.tearT + c.behind);
    c.segment = {ray.origin + ray.direction * c.s0, ray.direction, std::max(c.s1 - c.s0, 0.f)};
    return c;
}
}

int ruleOf(const Options& o) {
    uint32_t hash = 2166136261u;
    auto mix = [&](uint32_t value) { for (int k = 0; k < 4; ++k, value >>= 8) hash = (hash ^ (value & 255)) * 16777619u; };
    mix(uint32_t(o.tearable));
    mix(uint32_t(std::lround(std::clamp(o.through, 0.f, 4096.f) * 256.f)));
    if (o.tearable == Tearable::Listed) for (unsigned part : std::set<unsigned>(o.parts.begin(), o.parts.end())) mix(part);
    return int((hash ^ (hash >> 15)) & 0x7fff);
}

void paint(const Surface& s, const ChunkIndex& index, const BoneMap& bones, const Ray& ray, const Options& o, HitResult& hit,
           const std::function<MaskImage&(unsigned part)>& masks) {
    PosedChunks posed(index, bones);
    paint(s, posed, ray, o, hit, masks);
}

void paint(const Surface& s, PosedChunks& posed, const Ray& ray, const Options& o, HitResult& hit, const std::function<MaskImage&(unsigned part)>& masks, bool raster) {
    const Cut cut = cutOf(ray, o, hit);
    if (cut.s1 < cut.s0) return;
    const float radius = cut.radius, fray = cut.fray, fringe = cut.fringe, reach = cut.reach, s0 = cut.s0, s1 = cut.s1;
    const float darkness = std::clamp(o.darkness, 0.f, 1.f);
    const Ray& segment = cut.segment;
    // The edge's pattern: three waves around the shot's axis, their phases from the seed.
    uint32_t seed = o.seed ? o.seed : nextSeed();
    auto random = [&]() { seed = seed * 1664525u + 1013904223u; return float(seed >> 8) / float(1u << 24); };
    const float twoPi = 6.2831853f;
    const float p1 = random() * twoPi, p2 = random() * twoPi, p3 = random() * twoPi;
    const btVector3 u = across(ray), v = ray.direction.cross(u);
    // The hole's radius on the side (x, y) across the shot, from a table made once a shot: a hole asks for a hundred
    // thousand. Its steps go evenly round the diamond |x| + |y| = 1, which takes no angle to find.
    constexpr int Steps = 256;   // a quarter
    std::array<float, Steps * 4 + 2> edges;
    for (int k = 0; k < int(edges.size()); ++k) {
        const int quarter = k / Steps;
        const float f = float(k % Steps) / Steps;
        const float x = quarter % 4 == 0 ? 1 - f : quarter % 4 == 1 ? -f : quarter % 4 == 2 ? f - 1 : f;
        const float y = quarter % 4 == 0 ? f : quarter % 4 == 1 ? 1 - f : quarter % 4 == 2 ? -f : f - 1;
        const float angle = std::atan2(y, x);
        edges[size_t(k)] = radius * (1 + fray * (.55f * std::sin(3 * angle + p1) + .3f * std::sin(5 * angle + p2) + .15f * std::sin(11 * angle + p3)));
    }
    auto edgeRadius = [&](float x, float y) {
        const float sum = std::abs(x) + std::abs(y);
        if (!(sum > 0)) return edges[0];
        const float f = y / sum;   // -1 to 1
        const float at = float(Steps) * (x >= 0 ? (y >= 0 ? f : 4 + f) : 2 - f);
        const int k = std::clamp(int(at), 0, Steps * 4);
        return edges[size_t(k)] + (edges[size_t(k) + 1] - edges[size_t(k)]) * (at - float(k));
    };
    struct Where { float along, x, y, square; };   // along the shot, across it, and its distance from the line squared
    auto where = [&](const btVector3& p) {
        const btVector3 d = p - ray.origin;
        const float x = d.dot(u), y = d.dot(v);
        return Where{d.dot(ray.direction), x, y, x * x + y * y};
    };
    // Nothing is cut or darkened past the widest edge and what lies around it; everything within the narrowest is gone.
    const float widest = radius * (1 + fray), narrowest = radius * (1 - fray);
    // Sample the same seeded frayed outline for the Source mesh. The original
    // resolution setting selects the contour detail without allocating a texture.
    std::shared_ptr<mesh::Brush> brush;
    std::map<unsigned,mesh::Stroke> strokes;
    size_t projected = 0;
    if (raster) {
        brush = std::make_shared<mesh::Brush>();
        const unsigned steps = o.maskSize >= 2048 ? 64u : o.maskSize >= 1024 ? 48u : 32u;
        brush->start = s0; brush->end = s1; brush->reach = reach;
        brush->core = narrowest * std::cos(twoPi / (2*steps));
        brush->setRim(fringe,darkness);
        for (unsigned i=0; i<steps; ++i) {
            const float angle = twoPi * float(i) / float(steps);
            const float x = std::cos(angle), y = i == steps/2 ? 0.f : std::sin(angle);
            brush->ring.push_back({x,y,edgeRadius(x,y)});
        }
        brush->ring.push_back(brush->ring.front());
    }
    auto byte = [](float v) { return uint8_t(v * 255.f + .5f); };
    auto ease = [](float t) { t = std::clamp(t, 0.f, 1.f); return t * t * (3.f - 2.f * t); };
    const uint8_t gone = fringe > 0 ? byte(darkness) : uint8_t(255);
    // What the shot asks of each texel, a part at a time side by side: its alpha and, above it, its shade; the lowest where
    // triangles share a texel, as they do where a texture repeats.
    // Beside: what the triangles ask of texels next to them that others of the part cover. A neighbour that is near the shot
    // answers for its own; where the texture's next piece belongs to another place of the body, its first texel goes with the
    // hole, or half of it would stay as a crumb along the edge. That place does not lose it: it is drawn without the mask.
    struct Beside { uint32_t at; uint16_t wish; };
    struct Asked { MaskImage* image = nullptr; Sheet sheet; std::vector<uint32_t> order, triangles; std::vector<Beside> beside; unsigned low = ~0u, high = 0; };
    const uint16_t emptied = uint16_t(gone << 8);
    std::map<unsigned, Asked> asked;
    unsigned chunks = 0;
    // At most this many texels a shot: past it triangles that repeat their texture over and over are only listed.
    long long budget = 4 << 20;
    candidates(s, posed, segment, reach, o.exhaustive, chunks, [&](uint32_t t) {
        if (!s.drawnTriangles.empty() && (t >= s.drawnTriangles.size() || !s.drawnTriangles[t])) return;
        const int part = s.partOf(t);
        if (part < 0 || (!s.visibleParts.empty() && !s.visibleParts[size_t(part)])) return;
        if (!s.tearableParts.empty() && !s.tearableParts[size_t(part)]) return;
        if (o.firstPartOnly && part != hit.tearPart) return;
        const unsigned ia = s.indices[t * 3], ib = s.indices[t * 3 + 1], ic = s.indices[t * 3 + 2];
        if (ia >= s.vertices.size() || ib >= s.vertices.size() || ic >= s.vertices.size()) return;
        const DrawVertex& va = s.vertices[ia]; const DrawVertex& vb = s.vertices[ib]; const DrawVertex& vc = s.vertices[ic];
        const btVector3 a = position(va), b = position(vb), c = position(vc);
        // The triangle's bounding sphere against the shot's cylinder.
        const btVector3 centre = (a + b + c) / 3.f;
        const float sphere = std::sqrt(std::max({(a - centre).length2(), (b - centre).length2(), (c - centre).length2()}));
        const Where middle = where(centre);
        if (middle.along < s0 - sphere || middle.along > s1 + sphere || middle.square > (reach + sphere) * (reach + sphere)) return;
        hit.trianglesTested++;
        const Where wa = where(a), wb = where(b), wc = where(c);
        if (raster) {
            if (projected >= mesh::Budget::MaxFaces) return;
            if (std::min({wa.along,wb.along,wc.along}) > s1 || std::max({wa.along,wb.along,wc.along}) < s0 ||
                std::min({wa.x,wb.x,wc.x}) > reach || std::max({wa.x,wb.x,wc.x}) < -reach ||
                std::min({wa.y,wb.y,wc.y}) > reach || std::max({wa.y,wb.y,wc.y}) < -reach) return;
            auto& stroke = strokes[unsigned(part)];
            stroke.brush = brush;
            auto point = [](const Where& w) { return mesh::Axis{w.x,w.y,w.along}; };
            stroke.faces.push_back({t,{point(wa),point(wb),point(wc)}});
            ++projected;
            return;
        }
        // Damaged when a corner, an edge's middle or the centre lies within the shot's reach, or a texel was painted.
        bool damaged = false;
        for (const Where& w : {wa, wb, wc, where((a + b) * .5f), where((b + c) * .5f), where((c + a) * .5f), middle})
            if (w.along >= s0 && w.along <= s1 && w.square <= reach * reach) { damaged = true; break; }
        auto [it, fresh] = asked.try_emplace(unsigned(part));
        Asked& ask = it->second;
        if (fresh) ask.image = &masks(unsigned(part));
        const MaskImage& image = *ask.image;
        const unsigned size = image.size;
        // Texels no triangle of the part covers (the gutters between UV islands) within a texel of this triangle take
        // its nearest point: bilinear filtering reads them at the island's edge, and a hole across a UV seam stays open.
        const unsigned coverStep = image.coverStep(), cells = size / coverStep;
        const bool dilate = !image.covered.empty() && image.covered.size() == size_t(cells) * cells;
        const float margin = dilate ? 1.f : 0.f;
        if (size > 0 && budget > 0) {
            const OnTexture at(va, vb, vc, float(size), margin);
            // The triangle's texel size in Source units: the cut's soft edge is at least most of a texel wide.
            const float soft = std::max(radius * .08f, std::sqrt((b - a).cross(c - a).length() * .5f / std::max(at.area, 1e-6f)) * .75f);
            const float beyond = widest + std::max(soft, fringe), deep = std::max(narrowest - soft, 0.f);
            const float steep = .5f / soft, spread = fringe > 0 ? 1.f / fringe : 0.f;
            if (ask.sheet.texels.empty()) {
                if (!spareSheets().empty()) { std::swap(ask.sheet, spareSheets().back()); spareSheets().pop_back(); }
                if (ask.sheet.texels.size() != size_t(size) * size) { ask.sheet.texels.assign(size_t(size) * size, Untouched); ask.sheet.own.assign(size_t(size) * size, 0); }
            }
            for (long long y = (long long)at.y0; y <= (long long)at.y1 && budget > 0; ++y) {
                float first[3];
                long long from, to;
                if (!at.row(y, first, from, to)) continue;
                budget -= to - from + 1;
                // A texel outside the texture is the one its wrapped coordinates name; sizes are powers of two.
                const unsigned line = unsigned(y) & (size - 1), row = line * size;
                ask.low = std::min(ask.low, line); ask.high = std::max(ask.high, line);
                for (long long n = from; n <= to; ++n) {
                    const uint32_t texel = row + (unsigned((long long)at.x0 + n) & (size - 1));
                    uint16_t& wish = ask.sheet.texels[texel];
                    // Nothing more to ask of it; a triangle not yet known to be damaged is still looked at.
                    if (damaged && wish == emptied) continue;
                    float w1 = first[1] + float(n) * at.step[1], w2 = first[2] + float(n) * at.step[2], w0 = 1 - w1 - w2;
                    bool others = false;
                    if (w0 >= -1e-4f && w1 >= -1e-4f && w2 >= -1e-4f) ask.sheet.own[texel] = 1;
                    else {
                        if (!dilate || ask.sheet.own[texel]) continue;
                        others = image.covered[size_t(line / coverStep) * cells + (texel - row) / coverStep] != 0;
                        float c0, c1, c2;
                        if (closestInTriangle(at.x0 + float(n) + .5f, float(y) + .5f, at.ua, at.va, at.ub, at.vb, at.uc, at.vc, c0, c1, c2) > margin * margin) continue;
                        w0 = c0; w1 = c1; w2 = c2;
                    }
                    // Where a texel lies about the shot goes evenly over the triangle: from its corners' places alone.
                    const float along = wa.along * w0 + wb.along * w1 + wc.along * w2;
                    const float beside = wa.x * w0 + wb.x * w1 + wc.x * w2, above = wa.y * w0 + wb.y * w1 + wc.y * w2, square = beside * beside + above * above;
                    if (along < s0 || along > s1 || square >= beyond * beyond) continue;
                    uint8_t alpha = 0, shade = gone;
                    if (square > deep * deep) {
                        const float radial = std::sqrt(square), edge = edgeRadius(beside, above);
                        const float left = ease((radial - edge + soft) * steep), light = fringe > 0 ? darkness + (1 - darkness) * ease((radial - edge) * spread) : 1.f;
                        alpha = byte(left); shade = byte(light);
                        if (alpha == 255 && shade == 255) continue;
                    }
                    if (others) { ask.beside.push_back({texel, uint16_t(alpha | shade << 8)}); continue; }
                    damaged = true;
                    if (wish == Untouched) ask.order.push_back(texel);
                    wish = uint16_t(std::min<unsigned>(wish & 255, alpha) | std::min<unsigned>(wish >> 8, shade) << 8);
                }
            }
        }
        if (damaged) { ask.triangles.push_back(t); hit.trianglesPainted++; }
    });
    for (auto& [part, stroke] : strokes) {
        PartHit p;
        p.part = part;
        p.stroke = std::move(stroke);
        hit.painted.push_back(std::move(p));
    }
    for (auto& [part, ask] : asked) {
        for (const Beside& b : ask.beside) {
            if (ask.sheet.own[b.at]) continue;
            uint16_t& wish = ask.sheet.texels[b.at];
            if (wish == Untouched) ask.order.push_back(b.at);
            wish = uint16_t(std::min<unsigned>(wish & 255, b.wish & 255) | std::min<unsigned>(wish >> 8, b.wish >> 8) << 8);
        }
        PartHit p;
        p.part = part;
        p.triangles = std::move(ask.triangles);
        p.stamp.reserve(ask.order.size());
        Rect rect{~0u, ~0u, 0, 0};
        for (const uint32_t at : ask.order) {
            const uint8_t alpha = uint8_t(ask.sheet.texels[at] & 255), shade = uint8_t(ask.sheet.texels[at] >> 8);
            ask.sheet.texels[at] = Untouched;
            p.stamp.push_back({at, alpha, shade});
            uint8_t* texel = &ask.image->pixels[size_t(at) * 4];
            if (alpha >= texel[3] && shade >= texel[0]) continue;
            texel[3] = std::min(texel[3], alpha);
            texel[0] = texel[1] = texel[2] = std::min(texel[0], shade);
            p.texels++;
            const unsigned x = at % ask.image->size, y = at / ask.image->size;
            rect.x0 = std::min(rect.x0, x); rect.y0 = std::min(rect.y0, y);
            rect.x1 = std::max(rect.x1, x + 1); rect.y1 = std::max(rect.y1, y + 1);
        }
        if (p.texels) p.rect = rect;
        if (!p.triangles.empty()) hit.painted.push_back(std::move(p));
        if (!ask.sheet.texels.empty() && spareSheets().size() < 4) {
            const size_t size = ask.image->size;
            if (ask.low <= ask.high) std::fill(ask.sheet.own.begin() + std::ptrdiff_t(ask.low * size), ask.sheet.own.begin() + std::ptrdiff_t((ask.high + 1) * size), uint8_t(0));
            spareSheets().push_back(std::move(ask.sheet));
        }
    }
    hit.chunksTested += chunks;
}

namespace {
// The words a part's name is read by, lower case, in the languages characters' names come in. Clothing and accessories:
constexpr const char* ClothingWords[] = {
    "cloth", "shirt", "skirt", "dress", "coat", "jacket", "suit", "pants", "pantie", "sock", "stocking", "tight",
    "glove", "shoe", "boot", "belt", "strap", "ribbon", "bow", "hat", "cap", "hood", "mask", "glass", "patch",
    "band", "collar", "cape", "cloak", "scarf", "armor", "armour", "accessor", "ornament", "jewel", "button",
    "sleeve", "wear", "lace", "legging", "necktie", "clip", "hairpin", "charm", "warmer", "heel", "ring", "chain",
    "metal", "\xe8\xa3\xa4" /* 裤 */, "\xe8\xa4\xb2" /* 褲 */, "\xe5\xb7\xbe" /* 巾 */,
    "\xe8\xb6\xb3\xe8\xa2\x8b" /* 足袋 */, "\xe9\xa6\x96\xe8\xbc\xaa" /* 首輪 */, "\xe8\x85\x95\xe8\xbc\xaa" /* 腕輪 */,
    "\xe6\x9c\x8d" /* 服 */, "\xe8\xa1\xa3" /* 衣 */, "\xe8\xa3\x85" /* 装 */, "\xe8\xa3\x9d" /* 裝 */,
    "\xe8\xa3\x99" /* 裙 */, "\xe8\xa2\x96" /* 袖 */, "\xe9\xa3\xbe" /* 飾 */, "\xe9\xa5\xb0" /* 饰 */,
    "\xe5\xb8\xbd" /* 帽 */, "\xe9\x9d\xb4" /* 靴 */, "\xe9\x9e\x8b" /* 鞋 */, "\xe8\xa2\x9c" /* 袜 */,
    "\xe8\xa5\xaa" /* 襪 */, "\xe6\x89\x8b\xe8\xa2\x8b" /* 手袋 */, "\xe9\x8e\xa7" /* 鎧 */, "\xe9\x93\xa0" /* 铠 */,
    "\xe7\x94\xb2" /* 甲 */, "\xe9\x8f\xa1" /* 鏡 */, "\xe9\x95\x9c" /* 镜 */, "\xe4\xbb\xae\xe9\x9d\xa2" /* 仮面 */,
    "\xe9\x9d\xa2\xe5\x85\xb7" /* 面具 */, "\xe5\xa5\x97" /* 套 */, "\xe5\xb8\xa6" /* 带 */, "\xe5\xb8\xb6" /* 帶 */,
    "\xe5\xb8\xaf" /* 帯 */, "\xe7\x8e\xaf" /* 环 */, "\xe7\x92\xb0" /* 環 */, "\xe9\x93\xbe" /* 链 */,
    "\xe9\x8f\x88" /* 鏈 */, "\xe5\x86\xa0" /* 冠 */, "\xe7\xbd\xa9" /* 罩 */, "\xe7\x9b\x94" /* 盔 */,
    "\xe7\xba\xb1" /* 纱 */, "\xe7\xb4\x97" /* 紗 */, "\xe7\xbb\xb3" /* 绳 */, "\xe7\xb9\xa9" /* 繩 */,
    "\xe7\xb8\x84" /* 縄 */, "\xe7\xb0\xaa" /* 簪 */, "\xe7\xae\x8d" /* 箍 */, "\xe8\xb4\xb4" /* 贴 */,
    "\xe8\xb2\xbc" /* 貼 */, "\xe6\x8a\xab" /* 披 */, "\xe8\xa2\x8d" /* 袍 */, "\xe9\xa2\x86" /* 领 */,
    "\xe9\xa0\x98" /* 領 */, "\xe6\x91\x86" /* 摆 */, "\xe6\x93\xba" /* 擺 */, "\xe5\xb8\x83" /* 布 */,
    "\xe6\x8a\xa4" /* 护 */, "\xe8\xad\xb7" /* 護 */, "\xe8\x8a\xb1\xe8\xbe\xb9" /* 花边 */,
    "\xe8\x8a\xb1\xe9\x82\x8a" /* 花邊 */, "\xe9\x87\x91\xe5\xb1\x9e" /* 金属 */, "\xe9\x87\x91\xe5\xb1\xac" /* 金屬 */,
    "\xe5\xae\x9d\xe7\x9f\xb3" /* 宝石 */, "\xe5\xaf\xb6\xe7\x9f\xb3" /* 寶石 */, "\xe9\xbd\xbf\xe8\xbd\xae" /* 齿轮 */,
    "\xe9\xbd\x92\xe8\xbc\xaa" /* 齒輪 */, "\xe6\x88\x92\xe6\x8c\x87" /* 戒指 */, "\xe8\x80\xb3\xe9\x92\x89" /* 耳钉 */,
    "\xe8\x80\xb3\xe9\x87\x98" /* 耳釘 */, "\xe8\x80\xb3\xe5\x9d\xa0" /* 耳坠 */, "\xe8\x80\xb3\xe5\xa2\x9c" /* 耳墜 */,
    "\xe8\x80\xb3\xe6\x9c\xba" /* 耳机 */, "\xe8\x80\xb3\xe6\xa9\x9f" /* 耳機 */, "\xe6\x89\x8b\xe6\x9c\xba" /* 手机 */,
    "\xe6\x89\x8b\xe6\xa9\x9f" /* 手機 */, "\xe6\x89\x8b\xe8\xa1\xa8" /* 手表 */, "\xe6\x89\x8b\xe9\x8c\xb6" /* 手錶 */,
    "\xe6\x89\x8b\xe9\x95\xaf" /* 手镯 */, "\xe6\x89\x8b\xe9\x90\xb2" /* 手鐲 */, "\xe5\x8f\x91\xe5\x9c\x88" /* 发圈 */,
    "\xe9\xab\xae\xe5\x9c\x88" /* 髮圈 */, "\xe6\x89\x8b\xe5\x9c\x88" /* 手圈 */, "\xe5\x8f\x91\xe5\xa4\xb9" /* 发夹 */,
    "\xe9\xab\xae\xe5\xa4\xbe" /* 髮夾 */, "\xe3\x83\xaa\xe3\x83\x9c\xe3\x83\xb3" /* リボン */,
    "\xe3\x82\xb9\xe3\x82\xab\xe3\x83\xbc\xe3\x83\x88" /* スカート */, "\xe3\x83\x99\xe3\x83\xab\xe3\x83\x88" /* ベルト */,
    "\xe3\x83\x95\xe3\x83\xaa\xe3\x83\xab" /* フリル */, "\xe3\x83\xac\xe3\x83\xbc\xe3\x82\xb9" /* レース */,
    "\xe3\x83\xaa\xe3\x83\xb3\xe3\x82\xb0" /* リング */, "\xe3\x83\x94\xe3\x83\xb3" /* ピン */,
    "\xe3\x83\x90\xe3\x83\xb3\xe3\x83\x89" /* バンド */, "\xec\x98\xb7" /* 옷 */};
// The face, the eyes, the hair, the skin and the nails:
constexpr const char* WholeWords[] = {
    "skin", "face", "facial", "emotion", "expression", "eye", "iris", "irisring", "pupil", "sclera", "cornea",
    "hair", "bangs", "fringe", "ahoge", "brow", "lash", "teeth", "tooth", "tongue", "mouth", "cheek", "nose",
    "blush", "nail", "\xe6\x8c\x87\xe7\x94\xb2" /* 指甲 */, "\xe8\xb6\xbe\xe7\x94\xb2" /* 趾甲 */,
    "\xe7\x88\xaa" /* 爪 */, "\xe8\x82\x8c" /* 肌 */, "\xe7\x9a\xae\xe8\x82\xa4" /* 皮肤 */,
    "\xe7\x9a\xae\xe8\x86\x9a" /* 皮膚 */, "\xe9\xa2\x9c" /* 颜 */, "\xe9\xa1\x8f" /* 顏 */, "\xe9\xa1\x94" /* 顔 */,
    "\xe8\x84\xb8" /* 脸 */, "\xe8\x87\x89" /* 臉 */, "\xe5\x98\xb4" /* 嘴 */, "\xe6\xad\xaf" /* 歯 */,
    "\xe9\xbd\xbf" /* 齿 */, "\xe9\xbd\x92" /* 齒 */, "\xe7\x89\x99" /* 牙 */, "\xe8\x88\x8c" /* 舌 */,
    "\xe8\x85\xae" /* 腮 */, "\xe9\xa0\xac" /* 頬 */, "\xe9\xa0\xb0" /* 頰 */, "\xe9\xa2\x8a" /* 颊 */,
    "\xe7\x9c\x89" /* 眉 */, "\xe7\x9d\xab" /* 睫 */, "\xe3\x81\xbe\xe3\x81\xa4" /* まつ */,
    "\xe3\x81\xbe\xe3\x81\xb6\xe3\x81\x9f" /* まぶた */, "\xe9\xbc\xbb" /* 鼻 */, "\xe8\x80\xb3" /* 耳 */,
    "\xe5\x94\x87" /* 唇 */, "\xe7\x9b\xae" /* 目 */, "\xe7\x9b\xae\xe7\x8e\xaf" /* 目环 */,
    "\xe7\x9b\xae\xe7\x92\xb0" /* 目環 */, "\xe7\x9c\xbc" /* 眼 */, "\xe7\x9e\xb3" /* 瞳 */,
    "\xe7\x9e\xb3\xe7\x8e\xaf" /* 瞳环 */, "\xe7\x9e\xb3\xe7\x92\xb0" /* 瞳環 */,
    "\xe3\x83\x8f\xe3\x82\xa4\xe3\x83\xa9\xe3\x82\xa4\xe3\x83\x88" /* ハイライト */, "\xe9\xab\xaa" /* 髪 */,
    "\xe5\x8f\x91" /* 发 */, "\xe9\xab\xae" /* 髮 */, "\xe5\x88\x98\xe6\xb5\xb7" /* 刘海 */,
    "\xe5\x8a\x89\xe6\xb5\xb7" /* 劉海 */, "\xe9\xac\x93" /* 鬓 */, "\xe9\xac\xa2" /* 鬢 */,
    "\xe3\x82\x82\xe3\x81\xbf\xe3\x81\x82\xe3\x81\x92" /* もみあげ */,
    "\xe3\x83\xa2\xe3\x83\x9f\xe3\x82\xa2\xe3\x82\xb2" /* モミアゲ */, "\xe3\x82\xa2\xe3\x83\x9b\xe6\xaf\x9b" /* アホ毛 */,
    "\xe8\xa1\xa8\xe6\x83\x85" /* 表情 */, "\xe7\x85\xa7\xe3\x82\x8c" /* 照れ */, "\xe8\xb5\xa4\xe9\x9d\xa2" /* 赤面 */,
    "\xe6\xb3\xaa" /* 泪 */, "\xe6\xb7\x9a" /* 淚 */, "\xe6\xb6\x99" /* 涙 */, "\xed\x94\xbc\xeb\xb6\x80" /* 피부 */,
    "\xec\x96\xbc\xea\xb5\xb4" /* 얼굴 */, "\xeb\x88\x88" /* 눈 */, "\xeb\xa8\xb8\xeb\xa6\xac" /* 머리 */};
// The rest of a body, and what is drawn on it:
constexpr const char* BodyWords[] = {
    "body", "torso", "head", "neck", "arm", "hand", "finger", "leg", "foot", "feet", "\xe8\xba\xab" /* 身 */,
    "\xe4\xbd\x93" /* 体 */, "\xe9\xab\x94" /* 體 */, "\xe8\xba\xaf" /* 躯 */, "\xe8\xbb\x80" /* 軀 */,
    "\xe6\x89\x8b" /* 手 */, "\xe8\x87\x82" /* 臂 */, "\xe8\x83\xb3\xe8\x86\x8a" /* 胳膊 */, "\xe8\xb6\xb3" /* 足 */,
    "\xe8\x84\x9a" /* 脚 */, "\xe8\x85\xb3" /* 腳 */, "\xe8\x85\xbf" /* 腿 */, "\xe8\x85\x95" /* 腕 */,
    "\xe6\x8c\x87" /* 指 */, "\xe9\xa6\x96" /* 首 */, "\xe5\xa4\xb4" /* 头 */, "\xe9\xa0\xad" /* 頭 */,
    "\xe8\x84\x91" /* 脑 */, "\xe8\x85\xa6" /* 腦 */, "\xe9\xa2\x9d" /* 额 */, "\xe9\xa1\x8d" /* 額 */,
    "\xe5\xb0\xbe" /* 尾 */, "\xe8\x84\x96" /* 脖 */, "\xe9\xa2\x88" /* 颈 */, "\xe9\xa0\xb8" /* 頸 */,
    "\xe5\x8f\xa3" /* 口 */, "\xe7\xba\xb9" /* 纹 */, "\xe7\xb4\x8b" /* 紋 */, "\xe7\x97\x95" /* 痕 */,
    "\xeb\xaa\xb8" /* 몸 */};
// Of a body when nothing else is in the name:
constexpr const char* BareWords[] = {"shy", "ear", "ears", "tear", "tears", "\xe9\x9d\xa2" /* 面 */,
                                          "\xe8\x83\xb8" /* 胸 */, "\xe8\x83\x8c" /* 背 */, "\xe8\x85\xb9" /* 腹 */,
                                          "\xe8\x82\x89" /* 肉 */, "\xe6\xb1\x97" /* 汗 */, "\xe7\x97\xa3" /* 痣 */,
                                          "\xe9\xab\x98\xe5\x85\x89" /* 高光 */};

// Where the last of these words ends in a name, or 0 without any.
size_t lastWord(const std::string& name, std::span<const char* const> words) {
    size_t last = 0;
    for (const char* word : words) if (const size_t at = name.rfind(word); at != std::string::npos) last = std::max(last, at + std::strlen(word));
    return last;
}
// Everything from an opening mark to its end blanked out.
void blank(std::string& name, std::string_view open, std::string_view end) {
    for (size_t from = 0; (from = name.find(open, from)) != std::string::npos;) {
        const size_t to = std::min(name.find(end, from), name.size() - end.size()) + end.size();
        std::fill(name.begin() + ptrdiff_t(from), name.begin() + ptrdiff_t(to), ' ');
    }
}
}

bool tearableByDefault(std::string_view name, bool physicsMoved) {
    const std::string full = lowerAscii(name);
    // A remark in brackets says nothing of the part ("BodySkin(Shoes)": the skin while the shoes are on).
    std::string n = full;
    blank(n, "(", ")");
    blank(n, "\xef\xbc\x88" /* （ */, "\xef\xbc\x89" /* ） */);
    auto lettersOf = [](const std::string& text) { std::string out; for (const char c : text) if ((c >= 'a' && c <= 'z') || (c & 0x80)) out += c; return out; };
    std::string letters = lettersOf(n);
    if (letters.empty()) { n = full; letters = lettersOf(n); }
    blank(n, "\xe5\x8f\x91\xe5\x85\x89" /* 发光, glowing: no hair */, "\xe5\x85\x89" /* 光 */);
    size_t clothing = lastWord(n, ClothingWords);
    const size_t whole = lastWord(n, WholeWords);
    // Short hair is no pair of shorts.
    if (n.find("hair") == std::string::npos) clothing = std::max(clothing, lastWord(n, std::array{"short"}));
    // With words of both, the last one says what the part is: a hairband and a face mask tear, the face and the hair of a
    // character in a swimsuit do not. What clothes an arm or a body is clothing whichever comes first.
    if (clothing) { if (clothing > whole) return true; }
    else if (!whole && !lastWord(n, BodyWords) && std::find(std::begin(BareWords), std::end(BareWords), letters) == std::end(BareWords)) return true;
    // A part named for the skin that the hair and clothing physics moves is cloth (a skirt named "body2").
    const bool skinOnly = containsAny(n, {"skin", "body", "\xe8\x82\x8c" /* 肌 */, "\xe4\xbd\x93" /* 体 */, "\xe9\xab\x94" /* 體 */});
    return physicsMoved && skinOnly && !containsAny(n, {"hair", "\xe9\xab\xaa" /* 髪 */, "face", "eye"});
}

bool namedHair(std::string_view name) {
    const std::string n = lowerAscii(name);
    return containsAny(n, {"hair", "bangs", "fringe", "ahoge", "ponytail", "\xe9\xab\xaa" /* 髪 */, "\xe5\x8f\x91" /* 发 */, "\xe9\xab\xae" /* 髮 */,
                           "\xe5\x88\x98\xe6\xb5\xb7" /* 刘海 */, "\xe5\x8a\x89\xe6\xb5\xb7" /* 劉海 */, "\xe9\xac\x93" /* 鬓 */, "\xe9\xac\xa2" /* 鬢 */,
                           "\xe3\x82\x82\xe3\x81\xbf\xe3\x81\x82\xe3\x81\x92" /* もみあげ */, "\xe3\x83\xa2\xe3\x83\x9f\xe3\x82\xa2\xe3\x82\xb2" /* モミアゲ */,
                           "\xe3\x82\xa2\xe3\x83\x9b\xe6\xaf\x9b" /* アホ毛 */, "\xeb\xa8\xb8\xeb\xa6\xac" /* 머리 */}) &&
           !containsAny(n, {"\xe5\x8f\x91\xe5\x85\x89" /* 发光, glowing */});
}

const DrawState::Part* DrawState::find(unsigned part) const {
    auto it = std::lower_bound(parts.begin(), parts.end(), part, [](const Part& p, unsigned v) { return p.part < v; });
    return it != parts.end() && it->part == part ? &*it : nullptr;
}

namespace {
// Where a bone's scale (Instance::bonePost, 3x4 rows in the world; empty without any) puts what the bone's map places.
void scaledBy(const std::vector<float>& scales, int bone, btMatrix3x3& rotation, btVector3& origin) {
    if (scales.size() < size_t(bone + 1) * 12) return;
    const float* a = &scales[size_t(bone) * 12];
    const btMatrix3x3 linear(a[0], a[1], a[2], a[4], a[5], a[6], a[8], a[9], a[10]);
    rotation = linear * rotation;
    origin = linear * origin + btVector3(a[3], a[7], a[11]);
}
}

InstanceView view(Instance& instance, const Options* options) {
    InstanceView out;
    out.vertices = instance.readVertices();
    out.snapshot = instance.snapshot;
    if (!out.snapshot || !out.vertices || out.vertices->size() != instance.model->vertices.size()) throw std::runtime_error("The character has no drawn vertices yet");
    const Model& m = *instance.model;
    auto data = modelData(instance.model);
    out.index = std::shared_ptr<const ChunkIndex>(data, &data->index);
    out.model = instance.model;
    auto& s = out.surface;
    s.vertices = *out.vertices;
    s.indices = m.indices;
    for (const auto& material : m.materials) { s.parts.push_back({material.first, material.count}); out.partNames.push_back(material.name); }
    // The triangles RTX Remix draws: the alpha test's cut, at the instance's current UVs where a UV morph moves them.
    if (instance.remixCutout && instance.remixCutout->keep.size() * 3 == m.indices.size()) { out.cut = instance.remixCutout; s.drawnTriangles = out.cut->keep; }
    else if (m.cutoutTriangles.size() * 3 == m.indices.size()) s.drawnTriangles = m.cutoutTriangles;
    s.visibleParts.assign(m.materials.size(), 1);
    for (size_t p = 0; p < m.materials.size(); ++p) {
        if (p < instance.materialVisible.size() && !instance.materialVisible[p]) s.visibleParts[p] = 0;
        if (p < out.snapshot->materials.size() && out.snapshot->materials[p].alpha <= .0001f) s.visibleParts[p] = 0;
    }
    out.moved = data->moved;
    out.clothing = data->clothing;
    s.passableParts = data->hair;
    if (data->shape.unit() > 0) {
        out.body = std::shared_ptr<const BodyShape>(data, &data->shape);
        out.seams = std::shared_ptr<const Seams>(data, &data->seams);
        out.person = data->shape.unit() * instance.scale / Inch;
    }
    out.turned = basis().determinant() < 0 ? -1.f : 1.f;
    if (options) setTearable(out, *options);
    // A bone's rest-to-world map (Source units), as the physical fingers make it (hands/system.cpp boneMap), and its scale.
    out.bones = [snapshot = out.snapshot, model = instance.model, placement = instance.placement, scale = instance.scale, scales = instance.bonePost](int bone, float map[12]) {
        if (bone < 0 || size_t(bone) >= snapshot->bones.size() || size_t(bone) >= model->bones.size()) return false;
        const btTransform& g = snapshot->bones[size_t(bone)];
        const btVector3 rest = model->bones[size_t(bone)].position;
        const btMatrix3x3 c = basis();
        const float unit = scale / Inch;
        btMatrix3x3 rotation = placement.getBasis() * c * g.getBasis() * unit;
        btVector3 origin = placement.getBasis() * (c * (g.getOrigin() - g.getBasis() * rest)) * unit + placement.getOrigin() / Inch;
        scaledBy(scales, bone, rotation, origin);
        for (int r = 0; r < 3; ++r) { map[r * 4] = rotation[r].x(); map[r * 4 + 1] = rotation[r].y(); map[r * 4 + 2] = rotation[r].z(); map[r * 4 + 3] = origin[r]; }
        return true;
    };
    return out;
}

Ray drawnShot(const Instance& instance, const Earlier& e, const Ray& otherwise) {
    const auto& carrier = instance.presentationBones;
    if (!instance.presentationDriven || e.bone < 0 || size_t(e.bone) >= carrier.size()) return otherwise;
    const btTransform& at = carrier[size_t(e.bone)];
    const btVector3 direction = at.getBasis() * e.direction;
    if (!(direction.length2() > 1e-12f)) return otherwise;
    Ray out = otherwise;
    out.direction = direction.normalized();
    out.origin = at * e.position - out.direction * e.back;
    return out;
}

void setTearable(InstanceView& v, const Options& o) {
    auto& s = v.surface;
    s.tearableParts.assign(s.parts.size(), 0);
    for (size_t p = 0; p < s.parts.size(); ++p) {
        switch (o.tearable) {
        case Tearable::Every: s.tearableParts[p] = 1; break;
        case Tearable::Listed: s.tearableParts[p] = std::find(o.parts.begin(), o.parts.end(), unsigned(p)) != o.parts.end(); break;
        default: s.tearableParts[p] = p < v.clothing.size() && v.clothing[p]; break;
        }
    }
}

void prepare(const std::shared_ptr<Model>& model) {
    if (!model) return;
    (void)modelDataFuture(model, true);
    (void)skinOf(model);
}

namespace {
// How far behind the cut's start the body ends it at the latest: at skin, at clothing that is itself the body, or where the
// shot leaves a body on its other side without having met either. A little further, as the rim of the hole lies deeper than
// its middle on a surface the shot meets at a slant; never as far as the other side. Negative where it meets no body within
// the depth. mesh: the drawn surface, or the one of an earlier pose.
float bodyEnds(const InstanceView& v, const Surface& mesh, PosedChunks& chunks, const Ray& ray, const Options& o, const HitResult& hit) {
    if (!hit.tear || !(o.depth > 0)) return -1;
    struct Pass { float t; uint32_t triangle; int part; float facing; btVector3 outside; };   // facing: 1 straight at the shot, below 0 away from it
    std::vector<Pass> passed;
    // From a little before the cut's start: a word's numbers are rounded.
    const float start = std::max(hit.tearT - .05f * v.person, 0.f), lining = BodyShape::Lining * v.person;
    // Past the depth, too: the body's other side can lie there, and a slanted hole must not reach it.
    const Ray line{ray.origin + ray.direction * start, ray.direction, std::min(ray.length - start, o.depth + BodyShape::Through * v.person)};
    unsigned tested = 0;
    const float sign = (v.body ? v.body->facing() : 1.f) * v.turned;
    candidates(mesh, chunks, line, 0.f, o.exhaustive, tested, [&](uint32_t t) {
        if (!mesh.drawnTriangles.empty() && (t >= mesh.drawnTriangles.size() || !mesh.drawnTriangles[t])) return;
        const int part = mesh.partOf(t);
        if (part < 0 || (!mesh.visibleParts.empty() && !mesh.visibleParts[size_t(part)])) return;
        const unsigned ia = mesh.indices[t * 3], ib = mesh.indices[t * 3 + 1], ic = mesh.indices[t * 3 + 2];
        if (ia >= mesh.vertices.size() || ib >= mesh.vertices.size() || ic >= mesh.vertices.size()) return;
        const btVector3 a = position(mesh.vertices[ia]), b = position(mesh.vertices[ib]), c = position(mesh.vertices[ic]);
        const float at = intersect(line, a, b, c);
        if (at < 0) return;
        const btVector3 outside = (b - a).cross(c - a) * sign;
        const float size = outside.length();
        passed.push_back({start + at, t, part, size > 0 ? -outside.dot(ray.direction) / size : 0.f, size > 0 ? outside / size : outside});
    });
    std::sort(passed.begin(), passed.end(), [](const Pass& a, const Pass& b) { return a.t < b.t || (a.t == b.t && a.triangle < b.triangle); });
    float last = hit.tearT, body = -1, wall = -1, slant = 1;
    btVector3 way(0, 0, 0);               // where the last layer's outside faces
    bool through = false, first = true;   // through: the last layer belongs to something closed that is no body, so its other side is one more layer
    for (const Pass& p : passed) {
        const bool cloth = mesh.tearableParts.empty() || mesh.tearableParts[size_t(p.part)];
        if (cloth && first) { slant = std::abs(p.facing); first = false; }
        if (body >= 0) {   // only the other side is still looked for
            if (p.facing < 0 && p.t > body + lining) { wall = p.t; break; }
            continue;
        }
        if (p.t > hit.tearT + o.depth) break;
        if (!cloth) {
            if (size_t(p.part) < mesh.passableParts.size() && mesh.passableParts[size_t(p.part)]) continue;
            body = p.t;
            continue;
        }
        if (!v.body) continue;   // nothing is known of what is a body: every layer within the depth
        if (p.facing > 0) {
            last = p.t;
            way = p.outside;
            const Beneath opens = v.body->beneath(v.surface, p.triangle);
            if (opens == Beneath::Hollow) body = p.t;
            through = opens == Beneath::Shell || opens == Beneath::Worn;
        } else if (p.t > last + lining && !through && !v.body->swings(p.triangle)) {
            // The layer's own lining, which a slanted shot reaches later: right behind it and turned straight the other way.
            // Where the shot leaves the body at its side the cloth is turned by less.
            if ((p.t - last) * -p.facing <= lining && p.outside.dot(way) < -.8f) continue;
            body = last;
            wall = p.t;
            break;
        }
    }
    if (body < 0) return -1;
    const float widest = std::max(o.radius, .01f) * (1 + std::clamp(o.fray, 0.f, .9f));
    const float steep = std::min(std::sqrt(std::max(1 - slant * slant, 0.f)) / std::max(slant, .05f), 2.5f);
    float ends = std::max(body - hit.tearT, 0.f) + widest * (steep + .5f);
    if (wall >= 0) ends = std::min(ends, std::max(wall - hit.tearT - lining * .5f, 0.f));
    return ends;
}
}

std::shared_ptr<const Posing> posing(Instance& instance) {
    if (!instance.presentationDriven || !instance.sourceRig || !instance.snapshot) return nullptr;
    const Rig& rig = *instance.sourceRig;
    const Model& m = *instance.model;
    const size_t n = m.bones.size();
    if (rig.bones.empty() || instance.presentationBones.size() != rig.bones.size() || instance.snapshot->bones.size() != n ||
        instance.sourceControl.size() < n || instance.manual.size() != n) return nullptr;
    auto out = std::make_shared<Posing>();
    out->model = instance.model;
    out->carrier = instance.presentationBones;
    for (const auto& bone : rig.bones) out->carrierParent.push_back(bone.parent);
    out->control = instance.sourceControl;
    out->swings.assign(n, 0);
    if (instance.secondary)
        for (size_t b = 0; b < n; ++b)
            if (instance.sourceControl[b] < 0 && instance.secondary->drives(b) && !instance.pinnedBone(b)) out->swings[b] = 1;
    out->bones = instance.snapshot->bones;
    out->manual = instance.manual;
    out->weights = instance.expandedMorphs();
    out->axes = instance.placement.getBasis() * basis();
    out->origin = instance.placement.getOrigin() / Inch;
    out->unit = instance.scale / Inch;
    out->root = rig.bones[0].mmd;
    out->scales = instance.bonePost;
    out->shifted = !instance.bonePost.empty() || std::any_of(out->weights.begin(), out->weights.end(), [](float w) { return w != 0; }) ||
                   (instance.secondary && instance.secondary->deformsSoft());
    // Used within the call that made it.
    out->drive = [&instance](std::span<const btTransform> carrier, std::vector<btTransform>& pose) { instance.drivePose(carrier, pose); };
    return out;
}

namespace {
// The vertices of the last posed trace, kept for the next one: a character has tens of thousands. Main thread, as hits.
std::vector<DrawVertex>& spareVertices() {
    static std::vector<DrawVertex> spare;
    return spare;
}

// The carrier's bones as they stood when the hit struck, placed by its root now. One the server did not know keeps the
// place it has now beside its parent.
std::vector<btTransform> standing(const Posing& p, const Earlier& e) {
    std::vector<btTransform> out(p.carrier.size());
    out[0] = p.carrier[0];
    for (size_t k = 1; k < out.size(); ++k) {
        if (e.knows(int(k))) { out[k] = out[0] * e.bones[k]; continue; }
        const int parent = k < p.carrierParent.size() ? p.carrierParent[k] : -1;
        const size_t on = parent >= 0 && size_t(parent) < k ? size_t(parent) : 0;
        out[k] = out[on] * p.carrier[on].inverseTimes(p.carrier[k]);
    }
    return out;
}

// The bone that moves a vertex most, or -1.
int strongest(const Vertex& v) {
    int bone = -1;
    float best = 0;
    for (int k = 0; k < 4; ++k) if (v.bones[size_t(k)] >= 0 && v.weights[size_t(k)] > best) { best = v.weights[size_t(k)]; bone = v.bones[size_t(k)]; }
    return bone;
}
// A weight that moves its vertex.
constexpr float Held = .002f;

// A vertex moved by the bones that have a place alone. What little a loose one holds of it goes to them: that bone can be
// anywhere by now.
Vertex without(const Vertex& v, const std::vector<uint8_t>& loose) {
    Vertex out = v;
    float left = 0;
    for (size_t j = 0; j < 4; ++j) {
        if (out.bones[j] >= 0 && size_t(out.bones[j]) < loose.size() && loose[size_t(out.bones[j])]) out.weights[j] = 0;
        left += out.weights[j];
    }
    if (!(left > 0)) return v;
    for (float& w : out.weights) w /= left;
    return out;
}

// Across a shot at a body, where the edge of its hole begins: a direction beside the body's root, the same whichever way
// the body has turned.
btVector3 acrossBody(const Posing& p, const btTransform& root, const btVector3& direction) {
    const btMatrix3x3 frame = p.axes * root.getBasis();
    return frame * perpendicular((frame.transpose() * direction).normalized());
}

// This game's word on a shot traced on the pose drawn now, as readCloth reads it: the shot, where its cut began, then the
// bones of its triangles' vertices, the ones that move most of them first. A part an earlier hole had already cut there
// counts too; one that could not be painted (`refused`) is not known. Empty when the numbers cannot hold it.
Json clothOf(const InstanceView& v, const Ray& ray, const Options& options, const HitResult& hit, bool refused) {
    const Posing& p = *v.posing;
    const Model& m = *p.model;
    Json out = Json::array();
    if (p.root < 0 || size_t(p.root) >= p.bones.size() || !(p.unit > 0)) return out;
    const btTransform& root = p.bones[size_t(p.root)];
    auto add = [&](int index, const btTransform& beside) {
        const btVector3 at = beside.getOrigin() * 256.f;
        const btQuaternion turn = beside.getRotation();
        if (!(std::max({std::abs(at.x()), std::abs(at.y()), std::abs(at.z())}) <= 32767.f)) return false;
        for (int n : {index, int(std::lround(at.x())), int(std::lround(at.y())), int(std::lround(at.z())), int(std::lround(turn.x() * 32767)), int(std::lround(turn.y() * 32767)),
                      int(std::lround(turn.z() * 32767)), int(std::lround(turn.w() * 32767))}) out.push_back(n);
        return true;
    };
    // The shot in model space, as a frame whose x axis it runs along and whose y axis its hole's edge begins at.
    const btMatrix3x3 toModel = p.axes.transpose();
    const btVector3 x = (toModel * ray.direction).normalized(), y = (toModel * across(ray)).normalized(), z = x.cross(y);
    const btTransform shot(btMatrix3x3(x.x(), y.x(), z.x(), x.y(), y.y(), z.y(), x.z(), y.z(), z.z()), toModel * (ray.origin - p.origin) / p.unit);
    if (!add(ClothShot, root.inverseTimes(shot))) return out;
    const Cut cut = cutOf(ray, options, hit);
    const bool began = cut.s1 >= cut.s0;
    const float scale = 256.f / p.unit, first = hit.hit ? hit.t * scale : 0.f, depth = began ? hit.tearT * scale : 0.f,
                reach = began ? std::ceil(cut.reach * scale) : 0.f, behind = began ? std::ceil(cut.behind * scale) : 0.f;
    if (!(std::max({first, depth, reach, behind}) <= 32767.f) || hit.tearPart > 32767) return Json::array();
    // 8: the body ended the cut, so a game set to cut deeper finds nothing more to look for.
    const bool ended = began && hit.ends >= 0 && hit.ends <= std::max(options.depth, 0.f);
    const int flags = (hit.hit ? 1 : 0) + (options.firstPartOnly ? 4 : 0) + (ended ? 8 : 0);
    for (int n : {ClothCut, int(std::lround(first)), int(std::lround(depth)), began ? hit.tearPart : -1, ruleOf(options), flags, int(reach), int(behind)}) out.push_back(n);
    std::vector<float> share(p.bones.size(), 0.f);
    for (const auto& part : hit.painted) {
        // Standalone strokes have no mask texels. Their impact bones still
        // belong in the shared save, or replay sees an empty, complete pose.
        if (part.stamp.empty() && part.stroke.faces.empty()) continue;
        for (uint32_t t : part.triangles) for (size_t k = 0; k < 3; ++k) {
            const unsigned i = v.surface.indices[size_t(t) * 3 + k];
            if (i >= m.vertices.size()) continue;
            const Vertex& r = m.vertices[i];
            for (size_t j = 0; j < 4; ++j) if (r.weights[j] > Held && r.bones[j] >= 0 && size_t(r.bones[j]) < share.size()) share[size_t(r.bones[j])] += r.weights[j];
        }
    }
    std::vector<std::pair<float, int>> ranked;
    for (size_t bone = 0; bone < share.size(); ++bone) if (share[bone] > 0) ranked.push_back({-share[bone], int(bone)});
    std::sort(ranked.begin(), ranked.end());
    bool all = !refused;
    for (const auto& [weight, bone] : ranked)
        if (out.size() >= MaxClothPerHit * 8 || !add(bone, root.inverseTimes(p.bones[size_t(bone)]))) all = false;
    if (all) out[8 + 5] = flags + 2;
    return out;
}
}

void readCloth(const Json& list, Earlier& e) {
    e.word.reset();
    // An empty Lua table is an empty object in JSON.
    if (list.empty() && (list.is_object() || list.is_array())) return;
    if (!list.is_array() || list.size() % 8 || list.size() < 16 || list.size() > MaxClothPerHit * 8) throw std::runtime_error("Invalid damage cloth");
    Earlier::Word word;
    for (size_t i = 0; i < list.size(); i += 8) {
        double n[8];
        for (size_t k = 0; k < 8; ++k) {
            n[k] = list.at(i + k).get<double>();
            if (!(std::abs(n[k]) <= (k ? 32767. : 65535.)) || n[k] != std::floor(n[k])) throw std::runtime_error("Invalid damage cloth");
        }
        // The shot first, then its cut, then bones only.
        if ((n[0] == ClothShot) != (i == 0) || (n[0] == ClothCut) != (i == 8)) throw std::runtime_error("Invalid damage cloth");
        if (i == 8) {
            const int flags = n[5] >= 0 && n[5] < 16 ? int(n[5]) : -1;
            if (n[1] < 0 || n[2] < 0 || n[3] < -1 || n[4] < 0 || flags < 0 || n[6] < 0 || n[7] < 0 || (n[3] >= 0 && !(flags & 1))) throw std::runtime_error("Invalid damage cloth");
            word.first = float(n[1]) / 256.f; word.depth = float(n[2]) / 256.f;
            word.part = int(n[3]); word.rule = int(n[4]);
            word.met = flags & 1; word.all = flags & 2; word.firstPartOnly = flags & 4; word.ended = flags & 8;
            word.reach = float(n[6]) / 256.f; word.behind = float(n[7]) / 256.f;
            continue;
        }
        const btQuaternion turn{float(n[4]), float(n[5]), float(n[6]), float(n[7])};
        if (n[0] < 0 || !(turn.length2() > 1e8f)) throw std::runtime_error("Invalid damage cloth");
        const btTransform beside(turn.normalized(), btVector3(float(n[1]), float(n[2]), float(n[3])) / 256.f);
        if (i == 0) word.shot = beside;
        else word.bones.push_back({int(n[0]), beside});
    }
    e.word = std::move(word);
}

PosedTrace::PosedTrace() { vertices.swap(spareVertices()); }
PosedTrace::~PosedTrace() { vertices.swap(spareVertices()); }

bool PosedTrace::pose(const InstanceView& v, const Earlier& e, const Options& options) {
    answered = false;
    const Posing* p = v.posing.get();
    if (!p || !p->model || !p->drive || p->carrier.empty()) return false;
    const Model& m = *p->model;
    const size_t n = m.bones.size();
    if (p->bones.size() != n || p->manual.size() != n || p->control.size() < n || p->swings.size() < n || p->root < 0 || size_t(p->root) >= n ||
        v.surface.vertices.size() != m.vertices.size()) return false;
    // A hit whose pose is not kept has the painting game's word alone.
    const bool placed = !e.bones.empty();
    if (placed ? e.bone < 0 || size_t(e.bone) >= p->carrier.size() || !e.knows(e.bone) : !e.word) return false;
    // The carrier as it stood (as it is now without a pose), and the shot on it.
    const auto carrier = standing(*p, e);
    ray = Ray{};
    ray.length = options.length;
    if (placed) {
        const btTransform& struck = carrier[size_t(e.bone)];
        const btVector3 direction = struck.getBasis() * e.direction;
        if (!(direction.length2() > 1e-12f)) return false;
        ray.direction = direction.normalized();
        ray.origin = struck * e.position - ray.direction * e.back;
    }
    // The model on it. The shot and the bones the painting game's word names are where that game had them. Without its word
    // a bone the physics moves takes the shape it has now beside its parent, or the one it has at rest (what the evaluation
    // gives without physics): the choice is made where its chain hangs from the body.
    std::vector<btTransform> source = p->bones;
    p->drive(carrier, source);
    const btTransform root = source[size_t(p->root)];
    ray.side = acrossBody(*p, root, ray.direction);
    std::vector<const btTransform*> named(n, nullptr);
    bool complete = false;
    if (e.word) {
        const btTransform shot = root * e.word->shot;
        ray.origin = p->world(shot.getOrigin());
        ray.direction = (p->axes * shot.getBasis().getColumn(0)).normalized();
        ray.side = p->axes * shot.getBasis().getColumn(1);
        for (const auto& [bone, beside] : e.word->bones) if (size_t(bone) < n) {
            named[size_t(bone)] = &beside;
            if (p->control[size_t(bone)] >= 0) source[size_t(bone)] = root * beside;
        }
        answered = e.word->rule == ruleOf(options);
        if (answered) {
            answer = HitResult{};
            answer.hit = e.word->met;
            answer.t = e.word->first * p->unit;
            answer.tear = e.word->part >= 0;
            answer.tearPart = e.word->part;
            answer.tearT = e.word->depth * p->unit;
            // It cut: the numbers' rounding does not put the cut out of the first surface's reach.
            if (answer.tear) answer.t = std::clamp(answer.t, answer.tearT - std::max(options.through, 0.f), answer.tearT);
            if (answer.tear && e.word->first == e.word->depth) answer.part = answer.tearPart;
            answer.point = ray.origin + ray.direction * answer.t;
            if (answer.tear && e.word->ended) answer.ends = e.word->behind * p->unit;
            // Every bone under this game's hole is named when that game listed all of them and its hole reached as far.
            const Cut mine = cutOf(ray, options, answer);
            const float step = p->unit / 256.f;
            complete = e.word->all && (!answer.tear || (mine.reach <= e.word->reach * p->unit + step && mine.behind <= e.word->behind * p->unit + step &&
                                                        (options.firstPartOnly || !e.word->firstPartOnly)));
        }
    }
    // Only what the word names has a place then: every triangle under the hole when it names them all, all there is to go by
    // without a pose.
    const bool only = complete || !placed;
    if (only && !complete && e.word->bones.empty()) return false;
    const btMatrix3x3 toModel = p->axes.transpose();
    const btVector3 downNow = toModel * btVector3(0, 0, -1);
    const btVector3 upThen = p->carrier[0].getBasis() * e.up;
    // Unless every bone under the hole is named, those that are not are as unknown as without a word.
    const bool oriented = !complete && upThen.length2() > .25f;
    const btVector3 downThen = oriented ? toModel * -upThen.normalized() : downNow;
    std::vector<uint8_t> rests(n, 0);
    PoseHooks hooks;
    hooks.driven = [&](size_t bone) { return bone < p->swings.size() && p->swings[bone] != 0; };
    hooks.physics = [&](size_t bone, btTransform& global, btTransform&, const btVector3&, const btTransform* parentGlobal) {
        if (named[bone]) { global = root * *named[bone]; return; }
        if (bone >= p->swings.size() || !p->swings[bone]) return;
        const int parent = m.bones[bone].parent;
        if (parent < 0 || !parentGlobal) return;
        const btTransform& now = p->bones[size_t(parent)];
        if (p->swings[size_t(parent)] && !named[size_t(parent)]) rests[bone] = rests[size_t(parent)];
        else if (oriented) {
            // Which way was down then, beside which way it is down now and at rest, in the frame it hangs from. The shape
            // it has now stays unless rest is clearly nearer: a body that hardly moved keeps its cloth.
            const btVector3 then = parentGlobal->getBasis().transpose() * downThen;
            rests[bone] = then.dot(btVector3(0, -1, 0)) > then.dot(now.getBasis().transpose() * downNow) + .03f;
        }
        if (!rests[bone]) global = *parentGlobal * now.inverseTimes(p->bones[bone]);
    };
    std::vector<btTransform> local, global, effective;
    evaluatePose(m, p->manual, p->weights, &p->control, &source, &hooks, local, global, after, effective, p->root);
    resting = size_t(std::count(rests.begin(), rests.end(), uint8_t(1)));
    before.resize(n);
    for (size_t b = 0; b < n; ++b) before[b] = p->bones[b] * btTransform(btQuaternion::getIdentity(), -m.bones[b].position);
    loose.assign(n, 0);
    if (only) for (size_t b = 0; b < n; ++b) loose[b] = !named[b];

    const auto stood = std::make_shared<const std::vector<btTransform>>(before), stands = std::make_shared<const std::vector<btTransform>>(after);
    chunks.emplace(*v.index, [stood, stands, posing = v.posing](int bone, float map[12]) {
        if (bone < 0 || size_t(bone) >= stands->size()) return false;
        const Posing& p = *posing;
        const btTransform& t = (*stands)[size_t(bone)];
        btMatrix3x3 rotation = p.axes * t.getBasis() * p.unit;
        btVector3 at = p.world(t.getOrigin());
        if (!p.scales.empty()) {
            // As its scale draws it now, and that turned with the bone to where it stood (as reach() turns its vertices).
            const btTransform& now = (*stood)[size_t(bone)];
            const btTransform back = t * now.inverse();
            rotation = p.axes * now.getBasis() * p.unit;
            at = p.world(now.getOrigin());
            scaledBy(p.scales, bone, rotation, at);
            rotation = p.axes * back.getBasis() * p.axes.transpose() * rotation;
            at = p.world(back * (p.axes.transpose() * (at - p.origin) / p.unit));
        }
        for (int r = 0; r < 3; ++r) { map[r * 4] = rotation[r].x(); map[r * 4 + 1] = rotation[r].y(); map[r * 4 + 2] = rotation[r].z(); map[r * 4 + 3] = at[r]; }
        return true;
    });
    view = &v;
    skinned = 0;
    surface = v.surface;
    vertices.resize(v.surface.vertices.size());
    surface.vertices = vertices;
    done.assign(vertices.size(), 0);
    drawn.clear();
    if (only) {
        if (v.surface.drawnTriangles.size() == v.surface.triangleCount()) drawn.assign(v.surface.drawnTriangles.begin(), v.surface.drawnTriangles.end());
        else drawn.assign(v.surface.triangleCount(), 1);
        surface.drawnTriangles = drawn;
    }
    return true;
}

void PosedTrace::reach(const Ray& along, float grow, bool exhaustive) {
    const Posing& p = *view->posing;
    const Model& m = *p.model;
    const Surface& now = view->surface;
    const btMatrix3x3 toModel = p.axes.transpose();
    unsigned tested = 0;
    candidates(now, *chunks, along, grow, exhaustive, tested, [&](uint32_t t) {
        if (!drawn.empty() && !drawn[t]) return;
        bool free = false;
        for (size_t k = 0; k < 3; ++k) {
            const unsigned i = now.indices[size_t(t) * 3 + k];
            if (i >= done.size()) return;
            const Vertex& rest = m.vertices[i];
            if (!done[i]) {
                // 1: stood; 2: on a bone that has no place then.
                done[i] = 1;
                bool partly = false;
                if (!drawn.empty()) for (size_t j = 0; j < 4; ++j)
                    if (rest.weights[j] > 0 && rest.bones[j] >= 0 && size_t(rest.bones[j]) < loose.size() && loose[size_t(rest.bones[j])]) {
                        partly = true;
                        if (rest.weights[j] > Held) done[i] = 2;
                    }
                if (done[i] == 1) {
                    DrawVertex d = now.vertices[i];
                    btVector3 at = p.world(skinPosition(partly ? without(rest, loose) : rest, after));
                    if (p.shifted) {
                        // What a morph or a bone's scale moves it by now goes with the bone that moves it most.
                        const btVector3 beside = position(d) - p.world(skinPosition(rest, before));
                        if (beside.length2() > 1e-6f)
                            if (const int bone = strongest(rest); bone >= 0 && size_t(bone) < after.size())
                                at += p.axes * (after[size_t(bone)].getBasis() * (before[size_t(bone)].getBasis().transpose() * (toModel * beside)));
                    }
                    d.x = at.x(); d.y = at.y(); d.z = at.z();
                    vertices[i] = d;
                    skinned++;
                }
            }
            free = free || done[i] == 2;
        }
        if (free) drawn[t] = 0;
    });
}

namespace {
// Main thread. Counted across every record: clearing a character drops its record, and a revision that came back with the
// next one's triangles would have them written into vertex buffers made for the old ones.
uint64_t nextRevision() {
    static uint64_t last = 0;
    return ++last;
}
}

InstanceDamage::~InstanceDamage() { clear(); }

void InstanceDamage::clear() {
    const auto& api = maskApi();
    for (auto& p : parts) if (p.mask && api.destroy) api.destroy(p.mask);
    parts.clear();
    shots.clear();
    shotBytes = 0;
    shown.clear();
    state.reset();
    darkness.reset();
    collect(true);
}

void InstanceDamage::collect(bool all) {
    const auto& api = maskApi();
    const auto now = std::chrono::steady_clock::now();
    for (auto it = retired.begin(); it != retired.end();) {
        if (all || std::chrono::duration<double>(now - it->at).count() >= RetireSeconds) {
            if (it->mask && api.destroy) api.destroy(it->mask);
            it = retired.erase(it);
        } else ++it;
    }
}

size_t InstanceDamage::bytes() const {
    size_t total = 0;
    for (const auto& p : parts) total += p.image.pixels.size() + p.image.covered.size() + (p.triangles ? p.triangles->size() : 0)
        + p.opens.size() + (p.layer ? p.layer->bytes() : 0);
    return total;
}

void InstanceDamage::look(const InstanceView& v, const HitResult& hit) {
    if (!v.body) return;
    const BodyShape& shape = *v.body;
    // Just beneath the cloth: a tenth of a person's units, so the hole's edge stands a little off the skin.
    inset = .12f * v.person;
    seams = v.seams;
    std::map<unsigned, std::vector<uint32_t>> asked;   // per part, by its own triangles
    for (const auto& p : hit.painted) {
        const uint32_t first = p.part < v.surface.parts.size() ? v.surface.parts[p.part].first / 3 : 0;
        for (const uint32_t t : p.triangles) if (t >= first) asked[p.part].push_back(t - first);
    }
    if (shown != v.surface.visibleParts) {
        // Other clothes on or off: what lay beneath may be gone, and the other way round.
        if (!shown.empty()) for (auto& p : parts) {
            if (p.opens.empty()) continue;
            std::fill(p.opens.begin(), p.opens.end(), uint8_t(Beneath::Unknown));
            p.revision = nextRevision();
            auto& all = asked[p.part];
            all.clear();
            for (uint32_t t = 0; t < p.triangles->size(); ++t) if ((*p.triangles)[t]) all.push_back(t);
        }
        shown = v.surface.visibleParts;
    }
    // Of a fine mesh one triangle in each place of under a unit answers for the others there that face the same way, or two
    // where the first has something beneath it: a hole must not be left open for a neighbour's sake.
    struct Place { uint8_t opens = uint8_t(Beneath::Unknown), count = 0; btVector3 at{0, 0, 0}, way{0, 0, 0}; std::vector<uint32_t> triangles; };
    // Hollow before Shell before something beneath before Open before Inside, whichever triangle said so.
    auto rank = [](uint8_t b) { return b == uint8_t(Beneath::Hollow) ? 5 : b == uint8_t(Beneath::Shell) ? 4 : b == uint8_t(Beneath::Body) || b == uint8_t(Beneath::Worn) ? 3 : b == uint8_t(Beneath::Open) ? 2 : b == uint8_t(Beneath::Inside) ? 1 : 0; };
    const float side = .8f * shape.unit();
    for (const auto& [part, triangles] : asked) {
        auto it = std::find_if(parts.begin(), parts.end(), [number = part](const Part& p) { return p.part == number; });
        if (it == parts.end() || !(side > 0)) continue;
        Part& p = *it;
        if (p.opens.empty()) p.opens.assign(p.triangles->size(), uint8_t(Beneath::Unknown));
        std::map<std::array<int, 4>, Place> places;
        for (const uint32_t t : triangles) {
            if (t >= p.opens.size() || p.opens[t] != uint8_t(Beneath::Unknown)) continue;
            const btVector3 at = shape.centre(p.first + t) / side, way = shape.outward(p.first + t);
            Place& place = places[{int(std::floor(at.x())), int(std::floor(at.y())), int(std::floor(at.z())), (way.x() > 0) + 2 * (way.y() > 0) + 4 * (way.z() > 0)}];
            if (place.triangles.empty()) { place.at = at; place.way = way.length2() > 0 ? way.normalized() : way; }
            place.triangles.push_back(t);
            if (place.count >= 2 || place.opens == uint8_t(Beneath::Hollow)) continue;
            const uint8_t opens = uint8_t(shape.beneath(v.surface, p.first + t));
            place.count++;
            if (rank(opens) > rank(place.opens)) place.opens = opens;
        }
        // What is decided is decided for a layer, the places of one piece of cloth beside each other: a coat and the shirt under
        // it are two, though one part may hold both, and a lining, which never has anything beneath, is none. Where a third of
        // it or more opens onto nothing all of it counts as hollow, or what is drawn beneath the hole would end in a saw's
        // edge. Where it is less, the body is still drawn in the places that open onto nothing and in those beside them, or one
        // would look past a strap on both its sides; a dark inside is not, or it would end in such an edge itself.
        std::vector<std::pair<const std::array<int, 4>*, Place*>> all;
        for (auto& [where, place] : places) {
            if (place.opens != uint8_t(Beneath::Inside)) all.push_back({&where, &place});
            else for (const uint32_t t : place.triangles) p.opens[t] = place.opens;
        }
        std::map<const Place*, size_t> numbered;
        for (size_t i = 0; i < all.size(); ++i) numbered[all[i].second] = i;
        std::vector<size_t> leader(all.size());
        std::iota(leader.begin(), leader.end(), size_t(0));
        auto lead = [&](size_t i) { while (leader[i] != i) i = leader[i] = leader[leader[i]]; return i; };
        std::vector<uint8_t> joined(all.size(), 0);   // the most hollow of what each is beside
        auto join = [&](size_t i, size_t k) {
            leader[lead(i)] = lead(k);
            for (const auto& [here, there] : {std::pair(i, k), std::pair(k, i)}) if (rank(all[there].second->opens) > rank(joined[here])) joined[here] = all[there].second->opens;
        };
        // Beside each other are triangles that share a corner, however large they are,
        std::unordered_map<unsigned, std::vector<size_t>> touching;
        for (size_t i = 0; i < all.size(); ++i) for (const uint32_t t : all[i].second->triangles) for (size_t k = 0; k < 3; ++k) {
            unsigned vertex = v.surface.indices[size_t(p.first + t) * 3 + k];
            if (v.seams) if (const auto fellows = v.seams->of(vertex); !fellows.empty()) vertex = *std::min_element(fellows.begin(), fellows.end());
            auto& here = touching[vertex];
            if (std::find(here.begin(), here.end(), i) != here.end()) continue;
            for (const size_t other : here) if (all[other].second->way.dot(all[i].second->way) >= .5f) join(i, other);
            here.push_back(i);
        }
        // and places close by in one surface.
        for (size_t i = 0; i < all.size(); ++i) {
            const auto& cell = *all[i].first;
            const Place& mine = *all[i].second;
            for (int x = -1; x <= 1; ++x) for (int y = -1; y <= 1; ++y) for (int z = -1; z <= 1; ++z) {
                const std::array<int, 4> beside{cell[0] + x, cell[1] + y, cell[2] + z, 0};
                for (auto it2 = places.lower_bound(beside); it2 != places.end() && it2->first[0] == beside[0] && it2->first[1] == beside[1] && it2->first[2] == beside[2]; ++it2) {
                    const Place& other = it2->second;
                    const btVector3 to = other.at - mine.at;   // in places
                    if (&other == &mine || other.opens == uint8_t(Beneath::Inside) || to.length2() > 1.6f * 1.6f || std::abs(to.dot(mine.way)) > .5f || other.way.dot(mine.way) < .5f) continue;
                    join(i, numbered[&other]);
                }
            }
        }
        struct Layer { double skin = 0, dark = 0, rest = 0; };
        std::map<size_t, Layer> layers;
        for (size_t i = 0; i < all.size(); ++i) {
            const Place& place = *all[i].second;
            double area = 0;
            for (const uint32_t t : place.triangles) area += shape.outward(p.first + t).length();
            Layer& layer = layers[lead(i)];
            (place.opens == uint8_t(Beneath::Hollow) ? layer.skin : place.opens == uint8_t(Beneath::Shell) ? layer.dark : layer.rest) += area;
        }
        for (size_t i = 0; i < all.size(); ++i) {
            Place& place = *all[i].second;
            const Layer& layer = layers[lead(i)];
            const bool empty = (layer.skin + layer.dark) * 3 >= layer.skin + layer.dark + layer.rest;
            // Whatever else lies in a hollow layer goes with it: over a strap, along a hem, where the line inward slips out
            // through the opening, and on the skirt of a coat, from where the physics swings it. What hangs free as a whole
            // stays as it is. One look for one layer: skin where a third of what is hollow or more is the body, else dark.
            const bool skin = layer.skin * 2 >= layer.dark;
            if (empty) place.opens = skin ? uint8_t(Beneath::Hollow) : uint8_t(Beneath::Shell);
            else if (skin && joined[i] == uint8_t(Beneath::Hollow)) place.opens = uint8_t(Beneath::Hollow);
            else if (place.opens == uint8_t(Beneath::Shell) || !skin) place.opens = uint8_t(Beneath::Worn);
            for (const uint32_t t : place.triangles) p.opens[t] = place.opens;
        }
    }
}

void InstanceDamage::publish() {
    if (parts.empty()) { state.reset(); return; }
    auto next = std::make_shared<DrawState>();
    const auto source=sourceModel.lock();
    for (const auto& p : parts) {
        if (!p.mask && !p.layer) continue;
        DrawState::Part out;
        out.part = p.part; out.mask = p.mask; out.revision = p.revision;
        // The render thread keeps the list it was given: each revision gets its own copy.
        const DrawState::Part* before = state ? state->find(p.part) : nullptr;
        const bool same = before && before->revision == p.revision && before->mask == p.mask;
        out.triangles = same ? before->triangles : std::make_shared<const std::vector<uint8_t>>(*p.triangles);
        if (same) out.beneath = before->beneath;
        else if (!p.opens.empty()) {
            std::vector<uint8_t> beneath(p.triangles->size(), 0);
            bool any = false;
            for (size_t t = 0; t < beneath.size() && t < p.opens.size(); ++t) {
                if (!(*p.triangles)[t]) continue;
                beneath[t] = p.opens[t] == uint8_t(Beneath::Hollow) ? DrawState::Skinned : p.opens[t] == uint8_t(Beneath::Shell) ? DrawState::Darkened : uint8_t(0);
                any |= beneath[t] != 0;
            }
            if (any) out.beneath = std::make_shared<const std::vector<uint8_t>>(std::move(beneath));
        }
        if (p.layer) {
            const std::span<const unsigned> indices=source?std::span<const unsigned>(source->indices):std::span<const unsigned>{};
            const std::span<const uint8_t> lining=out.beneath?std::span<const uint8_t>(*out.beneath):std::span<const uint8_t>{};
            out.geometry=same?before->geometry:std::make_shared<const mesh::Geometry>(*p.layer,indices,p.first,lining);
        }
        if (!raster && out.beneath && !darkness) darkness = darkMask();
        next->parts.push_back(std::move(out));
    }
    next->inset = inset;
    next->seams = seams;
    next->dark = darkness ? *darkness : 0;
    std::sort(next->parts.begin(), next->parts.end(), [](const DrawState::Part& a, const DrawState::Part& b) { return a.part < b.part; });
    state = std::move(next);
}

float InstanceDamage::probe(Instance& instance, const Ray& ray) {
    auto v = view(instance, nullptr);
    auto h = firstHit(v.surface, *v.index, v.bones, ray);
    return h.hit ? h.t : -1.f;
}

namespace {
void needMasks() {
    if (!maskApi().ready()) throw std::runtime_error("RTX Remix's damage masks are not available (they need its runtime with patch 0152)");
}
double since(std::chrono::steady_clock::time_point started) {
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
}
}

Json InstanceDamage::hit(Instance& instance, const Ray& ray, const Options& options, const Earlier* earlier) {
    const auto started = std::chrono::steady_clock::now();
    auto v = view(instance, &options);
    v.posing = posing(instance);
    Json out = hit(v, ray, options, earlier);
    out["ms"] = since(started);
    return out;
}

Json InstanceDamage::hit(const InstanceView& v, const Ray& ray, const Options& given, const Earlier* earlier) {
    if (!raster) needMasks();
    else sourceModel=v.model;
    collect(false);
    // The depth is a person's: layers lie as much further apart on a character as it is larger.
    Options options = given;
    if (v.person > 0) options.depth *= v.person;
    // An earlier hit first, on the character as it stood then: what it meets there is what it struck, cloth or skin.
    if (earlier) {
        PosedTrace posed;
        if (posed.pose(v, *earlier, options)) {
            Json out = apply(v, posed.ray, options, &posed);
            const bool struck = out.value("hit", false);
            if (struck || posed.told()) {
                out["posed"] = true;
                out["skinned"] = posed.skinned;
                out["resting"] = posed.resting;
                if (struck) publish();
                return out;
            }
        }
    }
    Ray shot = ray;
    if (v.posing && v.posing->root >= 0 && size_t(v.posing->root) < v.posing->bones.size())
        shot.side = acrossBody(*v.posing, v.posing->bones[size_t(v.posing->root)], ray.direction);
    Json out = apply(v, shot, options, nullptr);
    if (earlier) out["posed"] = false;
    // A miss changes nothing: the draws keep the state they have.
    if (out.value("hit", false)) publish();
    return out;
}

size_t InstanceDamage::Shot::bytes() const {
    size_t total = sizeof(Shot);
    for (const auto& s : stamps) {
        total += sizeof(Stamp) + s.texels.size() * sizeof(Texel) + s.triangles.size() * sizeof(uint32_t);
        if (s.stroke.brush) total += s.stroke.faces.capacity()*sizeof(mesh::Projected) + s.stroke.brush->ring.capacity()*sizeof(mesh::Brush::Edge);
    }
    return total;
}

// Retain the actual projected cuts or painted texels, not a reference to the current pose.
uint64_t InstanceDamage::remember(HitResult& hit) {
    if (std::none_of(hit.painted.begin(), hit.painted.end(), [](const PartHit& p) { return p.texels > 0 || !p.stroke.faces.empty(); })) return 0;
    Shot shot;
    shot.id = ++lastShot;
    for (auto& p : hit.painted) {
        auto part = std::find_if(parts.begin(), parts.end(), [&](const Part& q) { return q.part == p.part; });
        if (part == parts.end() || (p.stamp.empty() && p.triangles.empty())) continue;
        for (auto& t : p.triangles) t -= part->first;
        shot.stamps.push_back({p.part, part->image.size, std::move(p.stamp), std::move(p.triangles), std::move(p.stroke)});
    }
    shotBytes += shot.bytes();
    shots.push_back(std::move(shot));
    size_t forget = 0;
    while (forget + 1 < shots.size() && (shots.size() - forget > MaxShotsPerInstance || shotBytes > MaxShotBytesPerInstance)) shotBytes -= shots[forget++].bytes();
    shots.erase(shots.begin(), shots.begin() + ptrdiff_t(forget));
    return lastShot;
}

// A part's changed rectangle to the runtime; empty, or why not.
std::string InstanceDamage::upload(const Part& p, const Rect& rect) const {
    if (rect.empty()) return {};
    const unsigned size = p.image.size, grain = p.grain, width = rect.x1 - rect.x0, height = rect.y1 - rect.y0;
    const uint8_t* corner = &p.image.pixels[(size_t(rect.y0) * size + rect.x0) * 4];
    int r = RTXMASK_OK;
    if (grain == 1) r = maskApi().update(p.mask, rect.x0, rect.y0, width, height, corner, size * 4);
    else {
        // Each of the image's texels is a cell of grain x grain of the mask's.
        std::vector<uint32_t> cells(size_t(width) * grain * height * grain);
        for (unsigned y = 0; y < height; ++y) {
            uint32_t* row = &cells[size_t(y) * grain * width * grain];
            for (unsigned x = 0; x < width; ++x) {
                uint32_t texel;
                std::memcpy(&texel, corner + (size_t(y) * size + x) * 4, 4);
                std::fill_n(row + size_t(x) * grain, grain, texel);
            }
            for (unsigned k = 1; k < grain; ++k) std::memcpy(row + size_t(k) * width * grain, row, size_t(width) * grain * 4);
        }
        r = maskApi().update(p.mask, rect.x0 * grain, rect.y0 * grain, width * grain, height * grain, cells.data(), width * grain * 4);
    }
    return r == RTXMASK_OK ? std::string() : "the runtime refused a mask's update (" + std::to_string(r) + ")";
}

Json InstanceDamage::rebuild(const std::vector<uint64_t>& keep) {
    if (!raster) needMasks();
    const auto& api = maskApi();
    const auto started = std::chrono::steady_clock::now();
    collect(false);
    const std::set<uint64_t> wanted(keep.begin(), keep.end());
    // A hole whose shot was forgotten (remember) cannot be painted again. The masks stay, with every hole in them: they cost
    // the same however many they hold.
    if (size_t(std::count_if(shots.begin(), shots.end(), [&](const Shot& s) { return wanted.contains(s.id); })) < wanted.size())
        return {{"shots", shots.size()}, {"parts", parts.size()}, {"retired", retired.size()}, {"errors", Json::array()}, {"forgotten", true}, {"ms", since(started)}};
    std::erase_if(shots, [&](const Shot& s) { return !wanted.contains(s.id); });
    shotBytes = 0;
    for (const auto& s : shots) shotBytes += s.bytes();
    std::vector<Part> old = std::move(parts);
    parts.clear();
    parts.reserve(MaxPartsPerInstance);
    std::map<unsigned, Rect> touched;
    std::set<unsigned> refused;
    Json errors = Json::array();
    mesh::Budget budget;
    for (const auto& shot : shots) for (const auto& stamp : shot.stamps) {
        if (refused.contains(stamp.part)) continue;
        auto it = std::find_if(parts.begin(), parts.end(), [&](const Part& p) { return p.part == stamp.part; });
        if (it == parts.end()) {
            // The part whole again; which of its texels its triangles cover has not changed.
            auto before = std::find_if(old.begin(), old.end(), [&](const Part& p) { return p.part == stamp.part && p.image.size == stamp.size; });
            if (before == old.end()) { refused.insert(stamp.part); continue; }
            Part p;
            p.part = stamp.part;
            p.first = before->first;
            p.grain = before->grain;
            if (raster) p.layer = std::make_unique<mesh::Layer>();
            else if (int r = api.create(stamp.size * p.grain, nullptr, 0, &p.mask); r != RTXMASK_OK || !p.mask) {
                // The part keeps the mask it has, with every hole in it, until the next rebuild.
                refused.insert(stamp.part);
                errors.push_back("the runtime refused a mask (" + std::to_string(r) + ")");
                parts.push_back(std::move(*before));
                before->mask = 0;
                continue;
            }
            p.image.reset(stamp.size);
            p.image.covered = before->image.covered;
            p.triangles = std::make_shared<std::vector<uint8_t>>(before->triangles->size(), uint8_t(0));
            p.opens = before->opens;   // the holes that stay lie on triangles asked before
            p.revision = nextRevision();
            touched[p.part] = Rect{~0u, ~0u, 0, 0};
            parts.push_back(std::move(p));
            it = std::prev(parts.end());
        }
        if (it->image.size != stamp.size) continue;
        if (raster) {
            budget.work=0;
            const auto used=mesh::cut(*it->layer,stamp.stroke,budget);
            for (size_t i=0;i<used.size();++i) if (used[i]) {
                const auto t=stamp.stroke.faces[i].triangle;
                if (t>=it->first && t-it->first<it->triangles->size()) (*it->triangles)[t-it->first]=1;
            }
            continue;
        }
        Rect& rect = touched[stamp.part];
        for (const Texel& t : stamp.texels) {
            uint8_t* texel = &it->image.pixels[size_t(t.at) * 4];
            texel[3] = std::min(texel[3], t.alpha);
            for (int k = 0; k < 3; ++k) texel[k] = std::min(texel[k], t.shade);
            const unsigned x = t.at % stamp.size, y = t.at / stamp.size;
            rect.x0 = std::min(rect.x0, x); rect.y0 = std::min(rect.y0, y);
            rect.x1 = std::max(rect.x1, x + 1); rect.y1 = std::max(rect.y1, y + 1);
        }
        for (uint32_t t : stamp.triangles) if (t < it->triangles->size()) (*it->triangles)[t] = 1;
    }
    // Each part's touched rectangle goes to the runtime once.
    if (raster) {
        if (budget.full) errors.push_back("the character's bullet hole geometry limit was reached");
        std::erase_if(parts,[](const Part& p){return p.layer->faces.empty();});
    } else for (const auto& p : parts) if (auto why = upload(p, touched[p.part]); !why.empty()) errors.push_back(why);
    publish();
    // The old masks may still be named by draws already queued: destroyed a moment later.
    const auto now = std::chrono::steady_clock::now();
    for (const auto& p : old) if (p.mask) retired.push_back({p.mask, now});
    return {{"shots", shots.size()}, {"parts", parts.size()}, {"retired", retired.size()}, {"errors", errors}, {"ms", since(started)}};
}

void InstanceDamage::clip(const Surface& surface, HitResult& hit, std::string& failure) {
    mesh::Budget budget;
    for (const auto& p:parts) {
        budget.faces += p.layer->faces.size();
        budget.pieces += p.layer->pieces;
        budget.edges += p.layer->edges;
    }
    for (auto& h:hit.painted) {
        auto it=std::find_if(parts.begin(),parts.end(),[&](const Part& p){return h.part==p.part;});
        const bool fresh=it==parts.end();
        if (fresh && (parts.size()>=MaxPartsPerInstance || h.part>=surface.parts.size())) {
            failure="too many damaged parts on this character";
            continue;
        }
        const auto [start,count]=surface.parts[h.part];
        const uint32_t first=start/3, triangles=count/3;
        if (fresh && bytes()+size_t(triangles)*2>MaxBytesPerInstance) {
            failure="too much damage memory on this character";
            continue;
        }
        auto layer=fresh ? std::make_unique<mesh::Layer>() : nullptr;
        auto& editing=fresh ? *layer : *it->layer;
        auto& faces=h.stroke.faces;
        const auto used=mesh::cut(editing,h.stroke,budget);
        size_t kept=0;
        for (size_t i=0;i<faces.size();++i) if (used[i]) {
            h.triangles.push_back(faces[i].triangle);
            faces[kept++]=faces[i];
        }
        faces.resize(kept);
        if (faces.empty()) continue;
        hit.trianglesPainted += unsigned(faces.size());
        if (fresh) {
            Part p;
            p.part=h.part;
            p.first=first;
            p.layer=std::move(layer);
            p.triangles=std::make_shared<std::vector<uint8_t>>(triangles,0);
            parts.push_back(std::move(p));
        }
    }
    if (budget.full) failure="the character's bullet hole geometry limit was reached";
    std::erase_if(hit.painted,[](const PartHit& p){return p.triangles.empty();});
}

Json InstanceDamage::apply(const InstanceView& v, const Ray& ray, const Options& options, PosedTrace* posed) {
    const auto& api = maskApi();
    // Where the shot meets the mesh; its parts, triangles and UVs are the view's either way.
    const Surface& mesh = posed ? posed->surface : v.surface;
    std::optional<PosedChunks> drawnChunks;
    PosedChunks& chunks = posed ? *posed->chunks : drawnChunks.emplace(*v.index, v.bones);
    const auto started = std::chrono::steady_clock::now();
    const auto& partNames = v.partNames;
    auto partTriangles = [&](unsigned part) { return part < v.surface.parts.size() ? v.surface.parts[part].second / 3 : 0u; };
    auto partFirst = [&](unsigned part) { return part < v.surface.parts.size() ? v.surface.parts[part].first / 3 : 0u; };
    auto partName = [&](size_t part) { return part < partNames.size() ? partNames[part] : std::string(); };
    // A posed character stands where it is looked at: along the ray for the search, then around the cut.
    HitResult h;
    if (posed && posed->told()) h = posed->met();
    else {
        if (posed) posed->reach(ray, 0.f, options.exhaustive);
        h = firstHit(mesh, chunks, ray, options.exhaustive);
    }
    if (h.hit && h.tear && h.ends < 0 && !options.firstPartOnly) {
        if (posed) posed->reach({ray.origin + ray.direction * h.tearT, ray.direction, options.depth + BodyShape::Through * v.person}, 0.f, options.exhaustive);
        h.ends = bodyEnds(v, mesh, chunks, ray, options, h);
    }
    if (posed && h.hit)
        if (const Cut cut = cutOf(ray, options, h); cut.s1 >= cut.s0) posed->reach(cut.segment, cut.reach, options.exhaustive);
    Json out = {{"hit", h.hit}};
    if (h.hit) {
        const unsigned finest = options.maskSize >= 2048 ? 2048u : options.maskSize >= 1024 ? 1024u : 512u;
        std::string failure;
        std::vector<unsigned> made;   // masks this shot made: those it leaves untouched are released below
        paint(mesh, chunks, ray, options, h, [&](unsigned part) -> MaskImage& {
            for (auto& p : parts) if (p.part == part) return p.image;
            static MaskImage none;
            if (!failure.empty()) return none;
            if (parts.size() >= MaxPartsPerInstance) { failure = "too many damaged parts on this character"; return none; }
            Part p;
            p.part = part;
            // References to a part's image are kept while it is painted: the list never moves.
            if (parts.capacity() < MaxPartsPerInstance) parts.reserve(MaxPartsPerInstance);
            // As fine as asked for while there is room. A character with many torn parts, a renderer that is out of memory for masks or that does
            // not know a size gets the next smaller one, so that a hole is never missing for it.
            unsigned wanted = finest;
            for (;; wanted /= 2) {
                const bool least = wanted <= 512;
                if (bytes() + size_t(wanted) * wanted * 5 > MaxBytesPerInstance) { if (!least) continue; failure = "too much damage memory on this character"; return none; }
                const int r = api.create(wanted, nullptr, 0, &p.mask);
                if (r == RTXMASK_OK && p.mask) break;
                if (least || (r != RTXMASK_E_ARGUMENT && r != RTXMASK_E_LIMIT)) { failure = "the runtime refused a mask (" + std::to_string(r) + ")"; return none; }
            }
            p.first = partFirst(part);
            p.grain = grainOf(v.surface, part, wanted);
            p.image.reset(wanted / p.grain);
            cover(p.image, v.surface, part);
            p.triangles = std::make_shared<std::vector<uint8_t>>(partTriangles(part), uint8_t(0));
            parts.push_back(std::move(p));
            made.push_back(part);
            return parts.back().image;
        }, raster);
        if (raster) clip(mesh,h,failure);
        struct Done { const PartHit* hit; unsigned added; };
        std::vector<Done> done;
        for (const auto& ph : h.painted) {
            Part* p = nullptr;
            for (auto& candidate : parts) if (candidate.part == ph.part) p = &candidate;
            if (!p) continue;
            const unsigned first = partFirst(ph.part);
            unsigned added = 0;
            for (uint32_t t : ph.triangles) {
                if (t < first || t - first >= p->triangles->size()) continue;
                auto& flag = (*p->triangles)[t - first];
                if (!flag) { flag = 1; added++; }
            }
            if (added || raster) p->revision = nextRevision();
            if (!raster) if (auto why = upload(*p, ph.rect); !why.empty()) failure = why;
            done.push_back({&ph, added});
        }
        const auto asking = std::chrono::steady_clock::now();
        look(v, h);
        out["lookMs"] = since(asking);
        // A part near the shot that it neither cut nor reached keeps no mask (and stays on the plain draw).
        for (unsigned part : made) {
            auto it = std::find_if(parts.begin(), parts.end(), [&](const Part& p) { return p.part == part; });
            if (it == parts.end()) continue;
            const bool used = std::any_of(it->triangles->begin(), it->triangles->end(), [](uint8_t flag) { return flag != 0; });
            if (used) continue;
            if (api.destroy) api.destroy(it->mask);
            parts.erase(it);
        }
        Json painted = Json::array();
        for (const auto& d : done) {
            const PartHit& ph = *d.hit;
            const Part* p = nullptr;
            for (const auto& candidate : parts) if (candidate.part == ph.part) p = &candidate;
            if (!p) continue;
            unsigned damaged = 0;
            for (auto flag : *p->triangles) damaged += flag;
            painted.push_back({{"part", ph.part}, {"name", partName(ph.part)}, {"texels", ph.texels}, {"cutFaces", ph.stroke.faces.size()}, {"added", d.added},
                               {"damaged", damaged}, {"triangles", p->triangles->size()},
                               {"rect", {ph.rect.x0, ph.rect.y0, ph.rect.x1, ph.rect.y1}}, {"grain", p->grain}});
        }
        out["t"] = h.t;
        out["point"] = {h.point.x(), h.point.y(), h.point.z()};
        out["part"] = h.part;
        out["partName"] = h.part >= 0 ? partName(size_t(h.part)) : std::string();
        if (h.ends >= 0) out["ends"] = h.ends;
        out["tearable"] = h.part >= 0 && (v.surface.tearableParts.empty() || (size_t(h.part) < v.surface.tearableParts.size() && v.surface.tearableParts[size_t(h.part)]));
        if (h.tear && h.tearT - h.t <= std::max(options.through, 0.f)) { out["tearT"] = h.tearT; out["tearPart"] = h.tearPart; out["tearName"] = partName(size_t(h.tearPart)); }
        out["painted"] = painted;
        out["renderer"] = raster ? "mesh" : "remix";
        // Seen as it happens: this game's word on the shot, for whoever paints it later.
        if (!posed && v.posing) out["cloth"] = clothOf(v, ray, options, h, !failure.empty());
        if (const uint64_t id = remember(h)) out["shot"] = id;
        if (!failure.empty()) out["error"] = failure;
    } else if (!posed && v.posing) out["cloth"] = clothOf(v, ray, options, h, false);   // that it met nothing
    out["chunks"] = h.chunksTested;
    out["tested"] = h.trianglesTested;
    out["near"] = h.trianglesPainted;
    out["ms"] = since(started);
    return out;
}

Json InstanceDamage::info(const std::vector<std::string>& partNames) const {
    Json list = Json::array();
    for (const auto& p : parts) {
        unsigned damaged = 0, skin = 0, dark = 0;
        for (auto flag : *p.triangles) damaged += flag;
        for (size_t t = 0; t < p.opens.size(); ++t) if ((*p.triangles)[t]) { skin += p.opens[t] == uint8_t(Beneath::Hollow); dark += p.opens[t] == uint8_t(Beneath::Shell); }
        list.push_back({{"part", p.part}, {"name", p.part < partNames.size() ? partNames[p.part] : std::string()}, {"mask", p.mask},
                        {"size", p.image.size * p.grain}, {"grain", p.grain}, {"damaged", damaged}, {"triangles", p.triangles->size()}, {"revision", p.revision}, {"skin", skin}, {"dark", dark},
                        {"pieces", p.layer ? p.layer->pieces : 0}, {"renderer", raster ? "mesh" : "remix"}});
    }
    return {{"parts", list}, {"bytes", bytes()}, {"retired", retired.size()}, {"shots", shots.size()}, {"shotBytes", shotBytes}};
}

} // namespace mmd::damage
