// Physical fingers in the runtime (system.hpp).
#include "system.hpp"
#include "../jobs.hpp"
#include "../rig.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <map>

namespace mmd::hands {
namespace {

constexpr float Degree = SIMD_PI / 180.f;
constexpr float LiftLimit = .03f;     // m: the drawn hand is lifted out of a mesh by at most 3 cm (the user, round 5)
constexpr float LiftEase = .12f;      // s
constexpr float PosedAbove = 1.5f * Degree;
constexpr float HoldStiffness = 1.f;  // N m/rad, reference hand: a held pose does not sag

// A character's triangles grouped by the dominant bone of their first vertex, with each group's rest bounds; and
// which triangles fingers ignore whatever hand touches them (hair and clothing the physics moves).
struct CharacterMesh {
    // A group's triangles in small pieces near each other at rest (at most ChunkSize), each with its rest bounds: a
    // large bone (a thigh, a skirt) is tested piece by piece instead of whole (PoC run 1: 17,000-23,000 of a
    // character's triangles beside a hand at 300-750 ms a step).
    struct Chunk { btVector3 lo{0,0,0}, hi{0,0,0}; uint32_t first = 0, count = 0; };
    struct Group { int bone = -1; btVector3 lo{0,0,0}, hi{0,0,0}; std::vector<uint32_t> triangles; std::vector<Chunk> chunks; };
    std::vector<Group> groups;
    std::vector<int> dominant;            // per vertex
    std::vector<uint16_t> material;       // per triangle
    std::vector<uint8_t> soft;            // per triangle: hair or clothing the physics moves
    float front = 1;                      // winding to the skin's outside, Source-oriented
};

std::mutex cacheMutex;
std::map<const Model*, std::pair<std::weak_ptr<const Model>, std::shared_ptr<const CharacterMesh>>> characterMeshes;
std::map<std::pair<const Model*, std::string>, std::pair<std::weak_ptr<const Model>, std::shared_ptr<const HandModel>>> handModels;

std::shared_ptr<const CharacterMesh> characterMesh(const std::shared_ptr<Model>& model) {
    std::lock_guard lock(cacheMutex);
    for (auto it = characterMeshes.begin(); it != characterMeshes.end();) { if (it->second.first.expired()) it = characterMeshes.erase(it); else ++it; }
    auto& slot = characterMeshes[model.get()];
    if (slot.second && !slot.first.expired()) return slot.second;
    const Model& m = *model;
    auto out = std::make_shared<CharacterMesh>();
    out->dominant.assign(m.vertices.size(), -1);
    for (size_t i = 0; i < m.vertices.size(); ++i) {
        float best = 0;
        for (int k = 0; k < 4; ++k) if (m.vertices[i].bones[size_t(k)] >= 0 && m.vertices[i].weights[size_t(k)] > best) { best = m.vertices[i].weights[size_t(k)]; out->dominant[i] = m.vertices[i].bones[size_t(k)]; }
    }
    const auto moved = physicsMovedBones(m);
    const size_t triangles = m.indices.size() / 3;
    out->material.assign(triangles, 0);
    out->soft.assign(triangles, 0);
    for (size_t part = 0; part < m.materials.size(); ++part) {
        const auto& r = m.materials[part];
        for (size_t t = r.first / 3; t < (size_t(r.first) + r.count) / 3 && t < triangles; ++t) out->material[t] = uint16_t(part);
    }
    std::map<int, size_t> groupOf;
    double agreement = 0;
    for (size_t t = 0; t < triangles; ++t) {
        unsigned a = m.indices[t * 3], b = m.indices[t * 3 + 1], c = m.indices[t * 3 + 2];
        if (a >= m.vertices.size() || b >= m.vertices.size() || c >= m.vertices.size()) continue;
        int softCount = 0;
        for (unsigned v : {a, b, c}) { int d = out->dominant[v]; if (d >= 0 && size_t(d) < moved.size() && moved[size_t(d)]) softCount++; }
        out->soft[t] = softCount >= 2;
        int bone = out->dominant[a];
        auto [it, fresh] = groupOf.try_emplace(bone, out->groups.size());
        if (fresh) { CharacterMesh::Group g; g.bone = bone; g.lo = m.vertices[a].position; g.hi = g.lo; out->groups.push_back(g); }
        auto& g = out->groups[it->second];
        for (unsigned v : {a, b, c}) { g.lo.setMin(m.vertices[v].position); g.hi.setMax(m.vertices[v].position); }
        g.triangles.push_back(uint32_t(t));
        // Which winding faces the skin's outside: the geometric normal against the vertex normals, in Source axes.
        btVector3 pa = toSource(m.vertices[a].position), pb = toSource(m.vertices[b].position), pc = toSource(m.vertices[c].position);
        btVector3 n = toSource(m.vertices[a].normal + m.vertices[b].normal + m.vertices[c].normal);
        agreement += double((pb - pa).cross(pc - pa).dot(n));
    }
    out->front = agreement < 0 ? -1.f : 1.f;
    // Each group's triangles split at the median of their centres along the widest axis until a piece holds at most
    // ChunkSize; the group's list is reordered piece by piece.
    constexpr size_t ChunkSize = 96;
    auto centre = [&](uint32_t t) { return (m.vertices[m.indices[t * 3]].position + m.vertices[m.indices[t * 3 + 1]].position + m.vertices[m.indices[t * 3 + 2]].position) / 3.f; };
    for (auto& g : out->groups) {
        std::vector<std::pair<size_t, size_t>> work{{0, g.triangles.size()}};
        while (!work.empty()) {
            auto [first, last] = work.back(); work.pop_back();
            btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo;
            for (size_t i = first; i < last; ++i) { btVector3 c = centre(g.triangles[i]); lo.setMin(c); hi.setMax(c); }
            if (last - first <= ChunkSize || (hi - lo).length2() < 1e-12f) {
                CharacterMesh::Chunk chunk; chunk.first = uint32_t(first); chunk.count = uint32_t(last - first);
                chunk.lo = btVector3(1e30f, 1e30f, 1e30f); chunk.hi = -chunk.lo;
                for (size_t i = first; i < last; ++i)
                    for (int k = 0; k < 3; ++k) { const btVector3& p = m.vertices[m.indices[g.triangles[i] * 3 + k]].position; chunk.lo.setMin(p); chunk.hi.setMax(p); }
                g.chunks.push_back(chunk);
                continue;
            }
            const btVector3 size = hi - lo;
            const int axis = size.x() >= size.y() && size.x() >= size.z() ? 0 : size.y() >= size.z() ? 1 : 2;
            const size_t middle = first + (last - first) / 2;
            std::nth_element(g.triangles.begin() + std::ptrdiff_t(first), g.triangles.begin() + std::ptrdiff_t(middle), g.triangles.begin() + std::ptrdiff_t(last),
                             [&](uint32_t a, uint32_t b) { return centre(a)[axis] < centre(b)[axis]; });
            work.push_back({first, middle}); work.push_back({middle, last});
        }
    }
    slot = {model, out};
    return out;
}

// A 3x4 affine map (rows) applied to a point.
btVector3 apply(const float* m, const btVector3& p) {
    return {m[0] * p.x() + m[1] * p.y() + m[2] * p.z() + m[3], m[4] * p.x() + m[5] * p.y() + m[6] * p.z() + m[7], m[8] * p.x() + m[9] * p.y() + m[10] * p.z() + m[11]};
}

// The rest-to-world map (Source inches) of a character's bone, as the renderer's palette has it.
void boneMap(const Peer& peer, size_t bone, float out[12]) {
    const auto& s = *peer.snapshot;
    if (s.gpu && s.palette.size() >= (bone + 1) * 12) { std::copy_n(&s.palette[bone * 12], 12, out); return; }
    const btTransform& g = bone < s.bones.size() ? s.bones[bone] : btTransform::getIdentity();
    const btVector3 position = bone < peer.model->bones.size() ? peer.model->bones[bone].position : btVector3(0, 0, 0);
    const btMatrix3x3 c = basis();
    const float unit = peer.scale / Inch;
    const btMatrix3x3 rotation = peer.placement.getBasis() * c * g.getBasis() * unit;
    const btVector3 origin = peer.placement.getBasis() * (c * (g.getOrigin() - g.getBasis() * position)) * unit + peer.placement.getOrigin() / Inch;
    for (int r = 0; r < 3; ++r) { out[r * 4] = rotation[r].x(); out[r * 4 + 1] = rotation[r].y(); out[r * 4 + 2] = rotation[r].z(); out[r * 4 + 3] = origin[r]; }
}

// Where a character's vertex is drawn (Source inches).
btVector3 drawnVertex(const Peer& peer, const GpuSkin* plan, size_t i) {
    const auto& s = *peer.snapshot;
    if (!s.gpu || !plan || (i < plan->cpuVertex.size() && plan->cpuVertex[i])) {
        if (i < s.vertices.size()) return {s.vertices[i].x, s.vertices[i].y, s.vertices[i].z};
        return {0, 0, 0};
    }
    btVector3 p(0, 0, 0);
    const btVector3& r = peer.model->vertices[i].position;
    for (int k = 0; k < 3; ++k) {
        float w = plan->weights[i][size_t(k)];
        if (w == 0) continue;
        size_t b = plan->bones[i][size_t(k)];
        if (s.palette.size() < (b + 1) * 12) continue;
        p += apply(&s.palette[b * 12], r) * w;
    }
    return p;
}

bool overlaps(const btVector3& lo1, const btVector3& hi1, const btVector3& lo2, const btVector3& hi2) {
    return lo1.x() <= hi2.x() && hi1.x() >= lo2.x() && lo1.y() <= hi2.y() && hi1.y() >= lo2.y() && lo1.z() <= hi2.z() && hi1.z() >= lo2.z();
}

void addTriangle(SurfaceSet& out, const btVector3& a, const btVector3& b, const btVector3& c, float sign, uint64_t key) {
    btVector3 n = (b - a).cross(c - a) * sign;
    float l = n.length();
    if (l < 1e-10f) return;
    out.triangles.push_back({a, b, c, n / l, key});
}

// Everything drawn within the box (metres) that a hand may touch: characters (the hand's own wrist and fingers, and
// hair and clothing, left out), the map, and the entities Lua reported near hands.
void gather(uint64_t self, const Hand& hand, const btVector3& lo, const btVector3& hi, const std::vector<Peer>& peers, SurfaceSet& out) {
    out.triangles.clear();
    const btVector3 loInch = lo / Inch, hiInch = hi / Inch;
    for (const auto& peer : peers) {
        if (!peer.snapshot || !overlaps(lo, hi, peer.lo, peer.hi)) continue;
        auto mesh = characterMesh(peer.model);
        const Model& m = *peer.model;
        std::shared_ptr<const GpuSkin> plan = peer.snapshot->gpu ? m.gpuSkin() : nullptr;
        for (const auto& g : mesh->groups) {
            if (g.bone < 0 || size_t(g.bone) >= m.bones.size()) continue;
            float map[12];
            boneMap(peer, size_t(g.bone), map);
            btVector3 glo(1e30f, 1e30f, 1e30f), ghi = -glo;
            // Grown by a tenth of its size: blended vertices near joints leave the bone's own box a little.
            btVector3 pad = (g.hi - g.lo) * .1f;
            for (int corner = 0; corner < 8; ++corner) {
                btVector3 p((corner & 1 ? g.hi : g.lo).x() + (corner & 1 ? pad.x() : -pad.x()),
                            (corner & 2 ? g.hi : g.lo).y() + (corner & 2 ? pad.y() : -pad.y()),
                            (corner & 4 ? g.hi : g.lo).z() + (corner & 4 ? pad.z() : -pad.z()));
                btVector3 w = apply(map, p);
                glo.setMin(w); ghi.setMax(w);
            }
            if (!overlaps(loInch, hiInch, glo, ghi)) continue;
            for (const auto& chunk : g.chunks) {
            if (g.chunks.size() > 1) {
                btVector3 clo(1e30f, 1e30f, 1e30f), chi = -clo;
                for (int corner = 0; corner < 8; ++corner) {
                    btVector3 p((corner & 1 ? chunk.hi : chunk.lo).x() + (corner & 1 ? pad.x() : -pad.x()),
                                (corner & 2 ? chunk.hi : chunk.lo).y() + (corner & 2 ? pad.y() : -pad.y()),
                                (corner & 4 ? chunk.hi : chunk.lo).z() + (corner & 4 ? pad.z() : -pad.z()));
                    btVector3 w = apply(map, p);
                    clo.setMin(w); chi.setMax(w);
                }
                if (!overlaps(loInch, hiInch, clo, chi)) continue;
            }
            for (uint32_t ci = chunk.first; ci < chunk.first + chunk.count; ++ci) {
                const uint32_t t = g.triangles[ci];
                if (mesh->soft[t]) continue;
                size_t part = mesh->material[t];
                if (part < peer.visible.size() && !peer.visible[part]) continue;
                if (part < peer.snapshot->materials.size() && peer.snapshot->materials[part].alpha <= .0001f) continue;
                unsigned ia = m.indices[t * 3], ib = m.indices[t * 3 + 1], ic = m.indices[t * 3 + 2];
                if (peer.id == self) {
                    bool own = false;
                    for (unsigned v : {ia, ib, ic}) { int d = mesh->dominant[v]; own = own || (d >= 0 && size_t(d) < hand.ownBones.size() && hand.ownBones[size_t(d)]); }
                    if (own) continue;
                }
                btVector3 a = drawnVertex(peer, plan.get(), ia), b = drawnVertex(peer, plan.get(), ib), c = drawnVertex(peer, plan.get(), ic);
                btVector3 tlo = a, thi = a; tlo.setMin(b); tlo.setMin(c); thi.setMax(b); thi.setMax(c);
                if (!overlaps(loInch, hiInch, tlo, thi)) continue;
                addTriangle(out, a * Inch, b * Inch, c * Inch, mesh->front, (uint64_t(3) << 62) | (uint64_t(peer.id & 0x3fffffff) << 32) | t);
            }
            }
        }
    }
    Shared& sh = shared();
    if (auto map = std::atomic_load(&sh.map)) {
        float qlo[3] = {loInch.x(), loInch.y(), loInch.z()}, qhi[3] = {hiInch.x(), hiInch.y(), hiInch.z()};
        std::vector<uint32_t> found;
        map->bvh.query(qlo, qhi, found);
        for (uint32_t i : found) {
            const auto& t = map->bvh.triangle(i);
            addTriangle(out, btVector3(t[0], t[1], t[2]) * Inch, btVector3(t[3], t[4], t[5]) * Inch, btVector3(t[6], t[7], t[8]) * Inch, 1.f, (uint64_t(1) << 62) | i);
        }
    }
    for (const auto& prop : sh.props) {
        if (!prop.mesh) continue;
        const auto& mesh = *prop.mesh;
        const float* m = prop.matrix.data();
        btVector3 centre(m[3], m[7], m[11]);
        float scale = std::sqrt(m[0] * m[0] + m[4] * m[4] + m[8] * m[8]);
        float reach = mesh.radius * std::max(1.f, scale);
        if (!prop.bones.empty()) reach *= 2.f;   // a posed body reaches further than its bind
        if (!overlaps(loInch, hiInch, centre - btVector3(reach, reach, reach), centre + btVector3(reach, reach, reach))) continue;
        const uint64_t base = (uint64_t(2) << 62) | ((prop.key & 0x3fffffffff) << 24);
        if (prop.bones.empty() || mesh.bones.empty()) {
            // The box into model space (the inverse of a rotation with uniform scale).
            btMatrix3x3 r(m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]);
            if (std::fabs(r.determinant()) < 1e-12f) continue;
            btMatrix3x3 inv = r.inverse();
            btVector3 mlo(1e30f, 1e30f, 1e30f), mhi = -mlo;
            for (int corner = 0; corner < 8; ++corner) {
                btVector3 p(corner & 1 ? hiInch.x() : loInch.x(), corner & 2 ? hiInch.y() : loInch.y(), corner & 4 ? hiInch.z() : loInch.z());
                btVector3 q = inv * (p - centre);
                mlo.setMin(q); mhi.setMax(q);
            }
            float qlo[3] = {mlo.x(), mlo.y(), mlo.z()}, qhi[3] = {mhi.x(), mhi.y(), mhi.z()};
            std::vector<uint32_t> found;
            mesh.bvh.query(qlo, qhi, found);
            for (uint32_t i : found) {
                const auto& t = mesh.bvh.triangle(i);
                addTriangle(out, apply(m, btVector3(t[0], t[1], t[2])) * Inch, apply(m, btVector3(t[3], t[4], t[5])) * Inch, apply(m, btVector3(t[6], t[7], t[8])) * Inch, 1.f, base | (i & 0xffffff));
            }
        } else {
            for (size_t i = 0; i < mesh.triangles.size(); ++i) {
                int b = i < mesh.bones.size() ? mesh.bones[i] : -1;
                if (b < 0 || size_t(b) >= prop.bones.size() || size_t(b) >= mesh.bind.size()) continue;
                // World = bone matrix * bind matrix.
                const float* w = prop.bones[size_t(b)].data();
                const float* k = mesh.bind[size_t(b)].data();
                float t2[12];
                for (int r = 0; r < 3; ++r) for (int c = 0; c < 4; ++c)
                    t2[r * 4 + c] = w[r * 4] * k[c] + w[r * 4 + 1] * k[4 + c] + w[r * 4 + 2] * k[8 + c] + (c == 3 ? w[r * 4 + 3] : 0.f);
                const auto& t = mesh.triangles[i];
                btVector3 a = apply(t2, btVector3(t[0], t[1], t[2])), bb = apply(t2, btVector3(t[3], t[4], t[5])), c = apply(t2, btVector3(t[6], t[7], t[8]));
                btVector3 tlo = a, thi = a; tlo.setMin(bb); tlo.setMin(c); thi.setMax(bb); thi.setMax(c);
                if (!overlaps(loInch, hiInch, tlo, thi)) continue;
                addTriangle(out, a * Inch, bb * Inch, c * Inch, 1.f, base | (i & 0xffffff));
            }
        }
    }
    // The set's revision: its geometry, to a tenth of a millimetre (a still scene lets a still hand sleep).
    uint64_t h = 1469598103934665603ull;
    auto mix = [&](float v) { h ^= uint64_t(int64_t(std::lround(v * 1e4f))); h *= 1099511628211ull; };
    for (const auto& t : out.triangles) { for (const btVector3* p : {&t.a, &t.b, &t.c}) { mix(p->x()); mix(p->y()); mix(p->z()); } }
    out.revision = h;
}

btQuaternion toQuaternion(const btMatrix3x3& m) { btQuaternion q; m.getRotation(q); return q.normalized(); }

// A relative rotation in MMD axes to Source-oriented rest axes and back (rotations conjugated by the basis).
btQuaternion mmdToSource(const btQuaternion& q) { const btMatrix3x3 c = basis(); return toQuaternion(c * btMatrix3x3(q) * c.transpose()); }
btQuaternion sourceToMmd(const btQuaternion& q) { const btMatrix3x3 c = basis(); return toQuaternion(c.transpose() * btMatrix3x3(q) * c); }

} // namespace

Shared& shared() { static Shared s; return s; }

// The player can leave the map while this waits or runs. The client module goes then, but not the pool, which a server
// shares: the job's code must lie here, beside the pool, never in a module (retireModel).
void prepareMap(std::vector<uint8_t> bytes) {
    enqueueBackground([bytes = std::move(bytes)] {
        auto& sh = shared();
        try {
            auto data = std::make_shared<MapData>();
            data->geometry = readMap(bytes);
            data->bvh.build(std::move(data->geometry.triangles)); data->geometry.triangles.clear();
            std::atomic_store(&sh.map, std::shared_ptr<const MapData>(data)); sh.mapState = 2;
        } catch (const std::exception& e) { std::lock_guard lock(sh.mutex); sh.mapError = e.what(); sh.mapState = 3; }
    });
}

FrameCost& frameCost() { static FrameCost c; return c; }

std::vector<Peer> collectPeers(World& w) {
    std::vector<Peer> out;
    for (auto& [id, p] : w.instances) {
        if (!p->snapshot || !p->sourceRig || !p->model) continue;
        Peer peer;
        peer.id = id; peer.model = p->model; peer.snapshot = p->snapshot; peer.visible = p->materialVisible;
        peer.placement = p->placement; peer.scale = p->scale;
        peer.lo = p->snapshot->minimum * Inch; peer.hi = p->snapshot->maximum * Inch;
        if (!(peer.lo.x() <= peer.hi.x())) continue;
        out.push_back(std::move(peer));
    }
    return out;
}

InstanceHands::InstanceHands(Instance& instance) {
    if (!instance.model || !instance.sourceRig) return;
    std::lock_guard lock(cacheMutex);
    for (auto it = handModels.begin(); it != handModels.end();) { if (it->second.first.expired()) it = handModels.erase(it); else ++it; }
    auto key = std::make_pair(static_cast<const Model*>(instance.model.get()), instance.sourceRig->key);
    auto& slot = handModels[key];
    if (!slot.second || slot.first.expired()) slot = {instance.model, buildHandModel(*instance.model, *instance.sourceRig)};
    model_ = slot.second;
    const Model& m = *instance.model;
    segmentOfBone_.assign(m.bones.size(), -1);
    rotations_.assign(m.bones.size(), btQuaternion::getIdentity());
    restOffset_.assign(m.bones.size(), btVector3(0, 0, 0));
    liftSide_.assign(m.bones.size(), -1);
    for (size_t b = 0; b < m.bones.size(); ++b) {
        int parent = m.bones[b].parent;
        restOffset_[b] = m.bones[b].position - (parent >= 0 && size_t(parent) < m.bones.size() ? m.bones[size_t(parent)].position : btVector3(0, 0, 0));
    }
    for (int side = 0; side < 2; ++side) {
        const Hand& h = model_->hands[side];
        if (!h.usable()) continue;
        solvers_[side] = std::make_unique<Solver>(h);
        // Where the hand's parts can be, in its palm box's axes (along, radial, palm normal) about the box's centre:
        // the palm box and the bind pose's segments, grown by the thickest segment and a centimetre, and towards the
        // palm by 0.6 and away from it by 0.3 of the longest finger (fingers curl that far, and bend back a little).
        {
            btVector3 rlo = -h.palm.half, rhi = h.palm.half;
            float longest = 0, thickest = 0;
            std::vector<float> fingerLength(5, 0.f);
            for (const auto& seg : h.segments) {
                for (float along : {0.f, seg.length}) {
                    btVector3 d = seg.joint0 + seg.along * along - h.palm.centre;
                    btVector3 local(d.dot(h.palm.axes[0]), d.dot(h.palm.axes[1]), d.dot(h.palm.axes[2]));
                    rlo.setMin(local); rhi.setMax(local);
                }
                if (seg.finger >= 0 && seg.finger < 5) fingerLength[size_t(seg.finger)] += seg.length;
                thickest = std::max(thickest, std::max(seg.capsule.r0, seg.capsule.r1));
            }
            for (float l : fingerLength) longest = std::max(longest, l);
            // (Rest units: the palm normal points out of the palm, so the palm's side is +z.)
            const float margin = thickest + .01f / std::max(1e-4f, instance.scale);
            rlo -= btVector3(margin, margin, margin + .3f * longest);
            rhi += btVector3(margin, margin, margin + .6f * longest);
            reachLo_[side] = rlo; reachHi_[side] = rhi;
        }
        for (size_t k = 0; k < h.segments.size(); ++k) segmentOfBone_[size_t(h.segments[k].bone)] = side * 256 + int(k);
        for (int b : h.handBones) if (b >= 0 && size_t(b) < m.bones.size()) liftSide_[size_t(b)] = int8_t(side);
    }
}

bool InstanceHands::usable() const { return model_ && (solvers_[0] || solvers_[1]); }

bool InstanceHands::step(Instance& instance, const std::vector<Peer>& peers) {
    if (!usable() || instance.sourcePose.size() != instance.model->bones.size()) return false;
    // Real time, not the Source pose's: a sleeping ragdoll's pose stops arriving while its fingers still swing.
    const double now = std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    double dt = lastTime_ < 0 ? 0.0 : now - lastTime_;
    bool restart = lastTime_ < 0 || dt > .5;   // the first step or a long pause: start from the drawn fingers
    if (restart) dt = 0;
    dt = std::min(dt, .1);
    lastTime_ = now;
    const Model& m = *instance.model;
    const btMatrix3x3 c = basis();
    const btMatrix3x3 placementBasis = instance.placement.getBasis();
    const Shared& sh = shared();
    const btVector3 gravity = sh.gravity;
    bool changed = false;
    for (int side = 0; side < 2; ++side) {
        Solver* solver = solvers_[side].get();
        if (!solver) continue;
        const Hand& hand = solver->hand();
        const btTransform& handPose = instance.sourcePose[size_t(hand.handBone)];
        HandInput in;
        in.rotation = toQuaternion(placementBasis * c * handPose.getBasis() * c.transpose());
        in.position = placementBasis * (c * handPose.getOrigin()) * instance.scale + instance.placement.getOrigin();
        in.unit = instance.scale;
        in.gravity = gravity;
        in.stiffnessScale = gravity.length() / 9.81f;
        // A hand that jumped (a teleport, a respawn, a dupe pasted) starts again from its drawn fingers.
        const btVector3 moved = active_[side] ? in.position - lastHand_[side] : btVector3(0, 0, 0);
        in.teleport = restart || !active_[side] || moved.length() > 1.f;
        lastHand_[side] = in.position;
        // The wrist: the hand's turn against the forearm, extension positive (away from the palm).
        if (hand.forearmBone >= 0 && size_t(hand.forearmBone) < instance.sourcePose.size()) {
            const btMatrix3x3 relative = c * (instance.sourcePose[size_t(hand.forearmBone)].getBasis().transpose() * handPose.getBasis()) * c.transpose();
            btVector3 d = relative * hand.along;
            wrist_[side] = std::atan2(-d.dot(hand.palmNormal), d.dot(hand.along));
            in.wristExtension = wrist_[side];
        }
        // The fingers as Source poses them (the bind, unless a tool or a hand state posed them).
        std::vector<btQuaternion> drawn(hand.segments.size());
        bool posed = false;
        std::vector<std::pair<float,float>> targets(hand.segments.size());
        for (size_t k = 0; k < hand.segments.size(); ++k) {
            const auto& seg = hand.segments[k];
            const btTransform& parent = seg.parent < 0 ? handPose : instance.sourcePose[size_t(hand.segments[size_t(seg.parent)].bone)];
            btQuaternion rel = mmdToSource(toQuaternion(parent.getBasis().transpose() * instance.sourcePose[size_t(seg.bone)].getBasis()));
            drawn[k] = rel;
            targets[k] = Solver::jointAngles(seg, rel);
            if (std::fabs(targets[k].first - seg.bindFlex) > PosedAbove || std::fabs(targets[k].second) > PosedAbove) posed = true;
        }
        posed_[side] = posed;
        const bool held = mode[side] == 2 || (mode[side] == 0 && posed);
        if (held) { in.targets = targets; in.holdStiffness = HoldStiffness; }
        in.initial = drawn;
        // Surfaces near the hand: a box fixed to the hand (its palm and everywhere its fingers reach, reachBox_),
        // at this frame's pose and the last one's, on a 1 cm grid: a still hand keeps the same box and the same
        // surfaces, so it can sleep (a box that followed the fingers changed with every small motion, run 2).
        btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo;
        auto corners = [&](const btVector3& position, const btQuaternion& rotation) {
            const PalmBox& box = hand.palm;
            for (int corner = 0; corner < 8; ++corner) {
                btVector3 local((corner & 1 ? reachHi_[side] : reachLo_[side]).x(), (corner & 2 ? reachHi_[side] : reachLo_[side]).y(), (corner & 4 ? reachHi_[side] : reachLo_[side]).z());
                btVector3 rest = box.centre + box.axes[0] * local.x() + box.axes[1] * local.y() + box.axes[2] * local.z();
                btVector3 p = position + quatRotate(rotation, (rest - hand.handRest) * instance.scale);
                lo.setMin(p); hi.setMax(p);
            }
        };
        corners(in.position, in.rotation);
        if (!in.teleport) corners(in.position - moved, lastRotation_[side]);
        lastRotation_[side] = in.rotation;
        for (int k = 0; k < 3; ++k) { lo[k] = std::floor(lo[k] / .01f) * .01f; hi[k] = std::ceil(hi[k] / .01f) * .01f; }
        const auto gatherStarted = std::chrono::steady_clock::now();
        // What could have changed near the hand: the characters whose bounds meet the box (each snapshot is a new
        // object when its pose changes), the map and the entities Lua reported. With these as they were and the hand
        // within 0.5 mm and 0.1 degrees of where it was gathered, the surfaces are the same: not gathered again (a
        // resting pile of characters cost every hand its gathering each frame, run 4).
        uint64_t stamp = 1469598103934665603ull;
        auto mix = [&](uint64_t v) { stamp ^= v; stamp *= 1099511628211ull; };
        for (const auto& peer : peers)
            if (peer.snapshot && overlaps(lo, hi, peer.lo, peer.hi)) { mix(peer.id); mix(uint64_t(reinterpret_cast<uintptr_t>(peer.snapshot.get()))); }
        mix(uint64_t(reinterpret_cast<uintptr_t>(std::atomic_load(&shared().map).get())));
        for (const auto& prop : shared().props) {
            mix(prop.key); mix(uint64_t(reinterpret_cast<uintptr_t>(prop.mesh.get())));
            for (float v : prop.matrix) mix(uint64_t(int64_t(std::lround(v * 100.f))));
            for (const auto& bone : prop.bones) for (float v : bone) mix(uint64_t(int64_t(std::lround(v * 100.f))));
        }
        mix(contacts ? 1 : 2);
        const bool sameScene = stamp == gatherStamp_[side] && (in.position - gatherHand_[side]).length() < 5e-4f
                               && std::fabs(in.rotation.dot(gatherRotation_[side])) > .9999996f && !in.teleport;
        if (!sameScene) {
            if (contacts) gather(instance.id, hand, lo, hi, peers, surfaces_[side]);
            else { surfaces_[side].triangles.clear(); surfaces_[side].revision = 0; }
            gatherStamp_[side] = stamp; gatherHand_[side] = in.position; gatherRotation_[side] = in.rotation;
        }
        gatherMs_[side] = float(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - gatherStarted).count());
        // The lift: a drawn palm inside a mesh comes out of it, at most 3 cm, eased; deeper, it stays.
        btVector3 target(0, 0, 0);
        deepest_[side] = 0;
        if (lift && !surfaces_[side].triangles.empty()) {
            const PalmBox& box = hand.palm;
            float best = 0; btVector3 bestNormal(0, 0, 0); bool beyond = false;
            // The triangles whose box meets the palm's (grown by twice the lift's limit): the lift's 18 points test
            // only those (every gathered triangle was 234,000 tests a frame beside a dense mesh).
            btVector3 plo(1e30f, 1e30f, 1e30f), phi = -plo;
            for (int corner = 0; corner < 8; ++corner) {
                btVector3 rest = box.centre + box.axes[0] * (corner & 1 ? box.half.x() : -box.half.x()) + box.axes[1] * (corner & 2 ? box.half.y() : -box.half.y())
                                 + box.axes[2] * (corner & 4 ? box.half.z() : -box.half.z());
                btVector3 p = in.position + quatRotate(in.rotation, (rest - hand.handRest) * instance.scale);
                plo.setMin(p); phi.setMax(p);
            }
            plo -= btVector3(2 * LiftLimit, 2 * LiftLimit, 2 * LiftLimit); phi += btVector3(2 * LiftLimit, 2 * LiftLimit, 2 * LiftLimit);
            palmNear_.clear();
            for (uint32_t i = 0; i < surfaces_[side].triangles.size(); ++i) {
                const auto& t = surfaces_[side].triangles[i];
                btVector3 tlo = t.a, thi = t.a; tlo.setMin(t.b); tlo.setMin(t.c); thi.setMax(t.b); thi.setMax(t.c);
                if (overlaps(plo, phi, tlo, thi)) palmNear_.push_back(i);
            }
            for (int face = -1; face <= 1; face += 2)
                for (int i = -1; i <= 1; ++i)
                    for (int j = -1; j <= 1; ++j) {
                        btVector3 restPoint = box.centre + box.axes[2] * (box.half.z() * float(face)) + box.axes[0] * (box.half.x() * .7f * float(i)) + box.axes[1] * (box.half.y() * .7f * float(j));
                        btVector3 p = in.position + quatRotate(in.rotation, (restPoint - hand.handRest) * instance.scale);
                        for (uint32_t index : palmNear_) {
                            const auto& t = surfaces_[side].triangles[index];
                            float along; btVector3 q; bool interior;
                            segmentTriangle(p, p, t.a, t.b, t.c, along, q, interior);
                            if (!interior) continue;
                            float s = (p - q).dot(t.normal);
                            if (s >= 0 || s < -.06f) continue;
                            if (-s > LiftLimit) { beyond = true; continue; }
                            if (-s > best) { best = -s; bestNormal = t.normal; }
                        }
                    }
            deepest_[side] = best;
            if (best > 0 && !beyond) target = bestNormal * (best + .0005f);
        }
        const float ease = dt > 0 ? std::min(1.f, float(dt) / LiftEase) : 1.f;
        liftWorld_[side] += (target - liftWorld_[side]) * ease;
        in.position += liftWorld_[side];
        const btVector3 mmd = c.transpose() * (placementBasis.transpose() * liftWorld_[side]) / instance.scale;
        if ((mmd - liftMmd_[side]).length2() > 1e-12f) changed = true;
        liftMmd_[side] = mmd;
        solver->step(in, surfaces_[side], dt);
        stepMs_[side] = float(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - gatherStarted).count());
        // The drawn local rotation of each finger bone (MMD axes).
        for (size_t k = 0; k < hand.segments.size(); ++k) {
            btQuaternion q = sourceToMmd(solver->relative(k));
            btQuaternion& old = rotations_[size_t(hand.segments[k].bone)];
            // (A change under 0.05 degrees draws nothing new: the pose is not evaluated again for it.)
            if (std::fabs(q.dot(old)) < .9999999f || !active_[side]) { changed = true; old = q; }
        }
        active_[side] = true;
    }
    (void)m;
    return changed;
}

bool InstanceHands::overrideBone(size_t bone, btTransform& global, const btTransform* parentGlobal) const {
    if (!model_ || bone >= segmentOfBone_.size()) return false;
    // The hand drawn out of what it sank into (the physics keeps its own hand where it is).
    if (int side = liftSide_[bone]; side >= 0) {
        if (!active_[side] || liftMmd_[side].length2() == 0) return false;
        global.getOrigin() += liftMmd_[side];
        return true;
    }
    const int code = segmentOfBone_[bone];
    if (code < 0 || !parentGlobal || !active_[code / 256]) return false;
    // A finger bone: its rest offset from its parent, turned by the solver's local rotation.
    global = *parentGlobal * btTransform(rotations_[bone], restOffset_[bone]);
    return true;
}

Json InstanceHands::info(const Instance& instance) const {
    Json out = Json::object();
    if (!model_) { out["usable"] = false; return out; }
    const char* names[2] = {"left", "right"};
    for (int side = 0; side < 2; ++side) {
        const Hand& hand = model_->hands[side];
        Json h = Json::object();
        h["problem"] = hand.problem;
        h["active"] = active_[side];
        h["posed"] = posed_[side];
        h["wrist"] = wrist_[side] / Degree;
        h["lift"] = liftWorld_[side].length();
        h["deepest"] = deepest_[side];
        h["surfaces"] = surfaces_[side].triangles.size();
        h["gatherMs"] = gatherMs_[side];
        h["stepMs"] = stepMs_[side];   // gathering, the lift and the solver
        // What the hand has near it and what its fingers touch now, by source: the map (1), entities (2) and
        // characters (3), the character's own body apart (a surface's key names its source, gather()).
        const uint64_t self = instance.id & 0x3fffffffull;
        auto source = [&](uint64_t key) { unsigned kind = unsigned(key >> 62); return kind == 3 && ((key >> 32) & 0x3fffffffull) == self ? 0u : kind; };
        {
            unsigned nearby[4] = {0, 0, 0, 0};   // (not "near": an empty macro of the Windows headers)
            for (const auto& t : surfaces_[side].triangles) nearby[source(t.key)]++;
            h["near"] = {{"own", nearby[0]}, {"map", nearby[1]}, {"entities", nearby[2]}, {"characters", nearby[3]}};
        }
        std::vector<unsigned> touching(hand.segments.size(), 0);
        if (const Solver* s = solvers_[side].get()) {
            unsigned kinds[4] = {0, 0, 0, 0};
            for (const auto& c : s->contacts()) {
                kinds[source(c.key)]++;
                if (c.segment >= 0 && size_t(c.segment) < touching.size()) touching[size_t(c.segment)]++;
            }
            h["touching"] = {{"own", kinds[0]}, {"map", kinds[1]}, {"entities", kinds[2]}, {"characters", kinds[3]}};
        }
        if (const Solver* s = solvers_[side].get()) {
            const auto& st = s->stats();
            h["stats"] = {{"substeps", st.substeps}, {"contacts", st.contacts}, {"candidates", st.candidates}, {"ignoredInside", st.ignoredInside}, {"sleeping", st.sleeping}, {"ms", st.ms}};
            Json segments = Json::array();
            for (size_t k = 0; k < hand.segments.size(); ++k) {
                const auto& seg = hand.segments[k];
                btTransform f = s->worldFrame(k);
                btVector3 a = f.getOrigin() + quatRotate(f.getRotation(), seg.along * (seg.capsule.start * instance.scale));
                btVector3 b = f.getOrigin() + quatRotate(f.getRotation(), seg.along * (seg.capsule.end * instance.scale));
                auto angles = s->angles(k);
                segments.push_back({{"bone", seg.bone}, {"finger", seg.finger}, {"link", seg.link},
                    {"a", {a.x() / Inch, a.y() / Inch, a.z() / Inch}}, {"b", {b.x() / Inch, b.y() / Inch, b.z() / Inch}},
                    {"r0", seg.capsule.r0 * instance.scale / Inch}, {"r1", seg.capsule.r1 * instance.scale / Inch},
                    {"flex", angles.first / Degree}, {"spread", angles.second / Degree}, {"touching", touching[k]}});
            }
            h["segments"] = segments;
        }
        out[names[side]] = h;
    }
    return out;
}

} // namespace mmd::hands
