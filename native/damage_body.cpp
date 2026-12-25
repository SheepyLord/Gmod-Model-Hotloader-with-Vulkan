// What a hole in a character's clothing opens onto (damage_body.hpp).
#include "damage_body.hpp"
#include "damage.hpp"
#include "humanoid_slots.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <string>
#include <utility>

namespace mmd::damage {
namespace {
// Where a line meets a triangle, whichever side it comes from: the distance along its unit direction, or a negative number.
float meets(const btVector3& from, const btVector3& along, float length, const btVector3& a, const btVector3& b, const btVector3& c) {
    const btVector3 e1 = b - a, e2 = c - a, p = along.cross(e2);
    const float det = e1.dot(p);
    if (std::abs(det) < 1e-14f) return -1;
    const float inv = 1.f / det;
    const btVector3 s = from - a;
    const float u = s.dot(p) * inv;
    if (u < 0 || u > 1) return -1;
    const btVector3 q = s.cross(e1);
    const float v = along.dot(q) * inv;
    if (v < 0 || u + v > 1) return -1;
    const float t = e2.dot(q) * inv;
    return t >= 0 && t <= length ? t : -1;
}
// A line, with what its test against a box needs made once.
struct Line {
    float from[3], over[3];   // where it starts, and one over its direction
    float length;
    Line(const btVector3& start, const btVector3& along, float size) : length(size) {
        for (int a = 0; a < 3; ++a) { from[a] = start[a]; over[a] = 1.f / (std::abs(along[a]) < 1e-12f ? (along[a] < 0 ? -1e-12f : 1e-12f) : along[a]); }
    }
    bool passes(const float lo[3], const float hi[3]) const {
        float t0 = 0, t1 = length;
        for (int a = 0; a < 3; ++a) {
            const float n = (lo[a] - from[a]) * over[a], f = (hi[a] - from[a]) * over[a];
            t0 = std::max(t0, std::min(n, f)); t1 = std::min(t1, std::max(n, f));
        }
        return t0 <= t1;
    }
};
// The squared distance between two segments (Ericson, Real-Time Collision Detection, 5.1.9), and how far along the first one
// they are nearest, from 0 to 1.
float apart(const btVector3& p1, const btVector3& q1, const btVector3& p2, const btVector3& q2, float* along = nullptr) {
    const btVector3 d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2;
    const float a = d1.length2(), e = d2.length2(), f = d2.dot(r);
    float s = 0, t = 0;
    if (along) *along = 0;
    if (a <= 1e-12f && e <= 1e-12f) return r.length2();
    if (a <= 1e-12f) t = std::clamp(f / e, 0.f, 1.f);
    else {
        const float c = d1.dot(r);
        if (e <= 1e-12f) s = std::clamp(-c / a, 0.f, 1.f);
        else {
            const float b = d1.dot(d2), denom = a * e - b * b;
            s = denom > 1e-12f ? std::clamp((b * f - c * e) / denom, 0.f, 1.f) : 0.f;
            t = (b * s + f) / e;
            if (t < 0) { t = 0; s = std::clamp(-c / a, 0.f, 1.f); }
            else if (t > 1) { t = 1; s = std::clamp((b - c) / a, 0.f, 1.f); }
        }
    }
    if (along) *along = s;
    return (p1 + d1 * s - p2 - d2 * t).length2();
}
// A bone's name with its digits as ASCII ones and ASCII letters small, as names are compared.
std::string plain(const std::string& name) {
    std::string out;
    for (size_t i = 0; i < name.size(); ++i) {
        const auto c = static_cast<unsigned char>(name[i]);
        if (c == 0xef && i + 2 < name.size() && static_cast<unsigned char>(name[i + 1]) == 0xbc) {
            const auto digit = static_cast<unsigned char>(name[i + 2]);
            if (digit >= 0x90 && digit <= 0x99) { out += char('0' + (digit - 0x90)); i += 2; continue; }   // a full-width one
        }
        out += c >= 'A' && c <= 'Z' ? char(c - 'A' + 'a') : char(c);
    }
    return out;
}
}

std::vector<BodyShape::Segment> bodyLine(const Model& m) {
    std::map<std::string, int> byName;
    for (size_t i = 0; i < m.bones.size(); ++i) {
        byName.try_emplace(plain(m.bones[i].name), int(i));
        if (!m.bones[i].english.empty()) byName.try_emplace(plain(m.bones[i].english), int(i));
    }
    auto boneOf = [&](const SlotInfo& slot) {
        for (const char* name : {slot.mmdJp, slot.mmdEn}) if (auto it = byName.find(plain(name)); it != byName.end()) return it->second;
        return -1;
    };
    std::vector<BodyShape::Segment> out;
    bool spine = false, legs = false;
    for (const auto& slot : humanoidSlots()) {
        if (slot.convertOnly) continue;
        const int bone = boneOf(slot);
        if (bone < 0) continue;
        spine |= std::string_view(slot.id) == "spine";
        legs |= std::string_view(slot.family) == "calf";
        // To the nearest part it hangs from; the spine from the hips.
        int from = -1;
        for (const char* key : slot.anchors) if (key && from < 0) if (const SlotInfo* anchor = slotByKey(key)) from = boneOf(*anchor);
        if (from < 0 && std::string_view(slot.id) == "spine") if (const SlotInfo* hips = slotByKey("ValveBiped.Bip01_Pelvis")) from = boneOf(*hips);
        const btVector3 end = m.bones[size_t(bone)].position;
        out.push_back({from >= 0 ? m.bones[size_t(from)].position : end, end});
    }
    if (!spine || !legs) out.clear();
    return out;
}

Seams::Seams(const btVector3* positions, const btVector3* normals, size_t stride, size_t count) {
    auto at = [&](const btVector3* from, size_t i) -> const btVector3& { return *reinterpret_cast<const btVector3*>(reinterpret_cast<const char*>(from) + i * stride); };
    // By place, to a four thousandth of a model unit: an exporter writes the same point the same way every time.
    std::vector<std::pair<std::array<int64_t, 3>, uint32_t>> places;
    places.reserve(count);
    for (size_t i = 0; i < count; ++i) {
        const btVector3& p = at(positions, i);
        if (std::isfinite(p.length2()) && p.length2() < 1e12f) places.push_back({{std::llround(p.x() * 4096.), std::llround(p.y() * 4096.), std::llround(p.z() * 4096.)}, uint32_t(i)});
    }
    std::sort(places.begin(), places.end());
    std::vector<std::vector<uint32_t>> lists;
    std::vector<uint32_t> listOf(count, ~0u);
    for (size_t from = 0; from < places.size();) {
        size_t to = from + 1;
        while (to < places.size() && places[to].first == places[from].first) ++to;
        // A place of very many (a fan's tip) is left as it is.
        for (size_t i = from; to - from > 1 && to - from <= 64 && i < to; ++i) {
            const btVector3& mine = at(normals, places[i].second);
            std::vector<uint32_t> list;
            bool differ = false;
            for (size_t k = from; k < to; ++k) {
                const float same = at(normals, places[k].second).dot(mine);
                if (!(same > 0)) continue;
                list.push_back(places[k].second);
                differ |= same < .998f * std::sqrt(at(normals, places[k].second).length2() * mine.length2());
            }
            if (differ) { listOf[places[i].second] = uint32_t(lists.size()); lists.push_back(std::move(list)); }
        }
        from = to;
    }
    first.assign(count + 1, 0);
    for (size_t i = 0; i < count; ++i) {
        if (listOf[i] != ~0u) fellows.insert(fellows.end(), lists[listOf[i]].begin(), lists[listOf[i]].end());
        first[i + 1] = uint32_t(fellows.size());
    }
}

BodyShape::BodyShape(const btVector3* positions, const btVector3* normals, size_t stride, size_t count, std::span<const unsigned> indices,
                     std::vector<uint8_t> swinging, std::vector<Segment> core)
    : place(reinterpret_cast<const char*>(positions)), direction(reinterpret_cast<const char*>(normals)), step(stride), vertices(count),
      corners(indices), loose(std::move(swinging)), bones(std::move(core)) {
    // A person's height: all but the lowest and the highest hundredth of the vertices, so an antenna or a staff that reaches
    // past the body counts for little.
    std::vector<float> heights;
    heights.reserve(count / 4 + 1);
    for (size_t i = 0; i < count; i += 4) if (const float y = at(unsigned(i)).y(); std::isfinite(y)) heights.push_back(y);
    if (heights.size() > 1) {
        const size_t edge = heights.size() / 100;
        std::nth_element(heights.begin(), heights.begin() + std::ptrdiff_t(edge), heights.end());
        const float low = heights[edge];
        std::nth_element(heights.begin(), heights.begin() + std::ptrdiff_t(heights.size() - 1 - edge), heights.end());
        inch = std::max(heights[heights.size() - 1 - edge] - low, 0.f) / 70.f;
    }
    // Which winding shows the outside: the corners' order against the vertex normals, by area over the whole model.
    double agreement = 0;
    for (size_t t = 0; t * 3 + 2 < corners.size(); ++t) {
        const unsigned a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2];
        if (a >= count || b >= count || c >= count) continue;
        agreement += double((at(b) - at(a)).cross(at(c) - at(a)).dot(normal(a) + normal(b) + normal(c)));
    }
    front = agreement < 0 ? -1.f : 1.f;
    // A tree over the triangles: halves by their centres along the widest spread, eight to a leaf.
    std::vector<btVector3> centres(corners.size() / 3);
    for (uint32_t t = 0; t < centres.size(); ++t) {
        centres[t] = centre(t);
        if (corners[size_t(t) * 3] < count && corners[size_t(t) * 3 + 1] < count && corners[size_t(t) * 3 + 2] < count && std::isfinite(centres[t].length2())) order.push_back(t);
    }
    if (order.empty()) return;
    struct Work { size_t node, first, last; };
    nodes.push_back({});
    for (std::vector<Work> work{{0, 0, order.size()}}; !work.empty();) {
        const auto [node, first, last] = work.back(); work.pop_back();
        btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo, least = lo, most = hi;
        for (size_t i = first; i < last; ++i) {
            for (size_t k = 0; k < 3; ++k) { const btVector3& p = at(corners[size_t(order[i]) * 3 + k]); lo.setMin(p); hi.setMax(p); }
            least.setMin(centres[order[i]]); most.setMax(centres[order[i]]);
        }
        for (int k = 0; k < 3; ++k) { nodes[node].lo[k] = lo[k]; nodes[node].hi[k] = hi[k]; }
        if (last - first <= 8) { nodes[node].first = uint32_t(first); nodes[node].count = uint32_t(last - first); continue; }
        const btVector3 spread = most - least;
        const int axis = spread.x() >= spread.y() && spread.x() >= spread.z() ? 0 : spread.y() >= spread.z() ? 1 : 2;
        const size_t middle = first + (last - first) / 2;
        std::nth_element(order.begin() + std::ptrdiff_t(first), order.begin() + std::ptrdiff_t(middle), order.begin() + std::ptrdiff_t(last),
                         [&](uint32_t a, uint32_t b) { const float x = centres[a][axis], y = centres[b][axis]; return x < y || (x == y && a < b); });
        nodes[node].first = uint32_t(nodes.size());
        work.push_back({nodes.size(), first, middle});
        work.push_back({nodes.size() + 1, middle, last});
        nodes.push_back({}); nodes.push_back({});
    }
}

btVector3 BodyShape::outward(uint32_t t) const {
    if (size_t(t) * 3 + 2 >= corners.size()) return {0, 0, 0};
    const unsigned a = corners[size_t(t) * 3], b = corners[size_t(t) * 3 + 1], c = corners[size_t(t) * 3 + 2];
    if (a >= vertices || b >= vertices || c >= vertices) return {0, 0, 0};
    return (at(b) - at(a)).cross(at(c) - at(a)) * front;
}

btVector3 BodyShape::centre(uint32_t t) const {
    if (size_t(t) * 3 + 2 >= corners.size()) return {0, 0, 0};
    const unsigned a = corners[size_t(t) * 3], b = corners[size_t(t) * 3 + 1], c = corners[size_t(t) * 3 + 2];
    if (a >= vertices || b >= vertices || c >= vertices) return {0, 0, 0};
    return (at(a) + at(b) + at(c)) / 3.f;
}

// Whether a line from one wall of a closed shell to the other passes the body's own line, or as near as half its way.
bool BodyShape::holdsBody(const btVector3& from, const btVector3& to) const {
    if (bones.empty()) return true;
    const float reach = (to - from).length() * .5f + .5f * inch;
    return std::any_of(bones.begin(), bones.end(), [&](const Segment& s) { return apart(from, to, s[0], s[1]) <= reach * reach; });
}

// How far along a line the body's middle lies: where it comes nearest to the body's own line. Negative where that is not known.
float BodyShape::middleOf(const btVector3& from, const btVector3& along, float length) const {
    float best = 1e30f, at = -1;
    for (const Segment& s : bones) {
        float part = 0;
        if (const float distance = apart(from, from + along * length, s[0], s[1], &part); distance < best) { best = distance; at = part * length; }
    }
    return at;
}

// The way from a point to the nearest one of the body's line; zero where that is not known.
btVector3 BodyShape::toBody(const btVector3& from) const {
    float best = 1e30f;
    btVector3 way(0, 0, 0);
    for (const Segment& s : bones) {
        const btVector3 along = s[1] - s[0];
        const float size = along.length2(), part = size > 0 ? std::clamp((from - s[0]).dot(along) / size, 0.f, 1.f) : 0.f;
        const btVector3 to = s[0] + along * part - from;
        if (to.length2() < best) { best = to.length2(); way = to; }
    }
    return way;
}

Beneath BodyShape::look(const Surface& now, uint32_t self, const btVector3& middle, const btVector3& inward) const {
    // From a hair's breadth outside, so a layer in the same place is met whichever of the two lies on top.
    const float same = Same * inch, length = Through * inch;
    const btVector3 from = middle - inward * same;
    struct Pass { float t; bool leaves, cloth; };   // leaves: its outside faces the way the line goes
    std::vector<Pass> passed;
    const Line line(from, inward, length);
    // Halves end at eight triangles of at most four billion: no deeper than this.
    std::array<uint32_t, 64> open;
    size_t waiting = 0;
    open[waiting++] = 0;
    while (waiting) {
        const Node& node = nodes[open[--waiting]];
        if (!line.passes(node.lo, node.hi)) continue;
        if (!node.count) { open[waiting++] = node.first; open[waiting++] = node.first + 1; continue; }
        for (uint32_t i = node.first; i < node.first + node.count; ++i) {
            const uint32_t t = order[i];
            if (t == self || (!now.drawnTriangles.empty() && (t >= now.drawnTriangles.size() || !now.drawnTriangles[t]))) continue;
            const float hit = meets(from, inward, length, at(corners[size_t(t) * 3]), at(corners[size_t(t) * 3 + 1]), at(corners[size_t(t) * 3 + 2]));
            if (hit < 0) continue;
            const int part = now.partOf(t);
            if (part < 0 || (!now.visibleParts.empty() && !now.visibleParts[size_t(part)])) continue;
            passed.push_back({hit - same, outward(t).dot(inward) > 0, now.tearableParts.empty() || now.tearableParts[size_t(part)] != 0});
        }
    }
    std::sort(passed.begin(), passed.end(), [](const Pass& a, const Pass& b) { return a.t < b.t; });
    const float lining = Lining * inch, half = middleOf(middle, inward, length);
    auto closed = [&](float to) { return holdsBody(middle, middle + inward * to) ? Beneath::Hollow : Beneath::Shell; };
    float out = -1;   // where the line left something before the body's middle: a padded coat, a hood, a bag
    for (size_t i = 0; i < passed.size(); ++i) {
        const Pass& p = passed[i];
        if (p.leaves) {
            // The body's other side, however thin the limb; else the cloth's own inside, or the way out of something worn.
            const bool across = half >= 0 && p.t > half && closed(p.t) == Beneath::Hollow;
            if (p.t <= lining && !across) continue;
            if (out < 0 && p.t < half) { out = p.t; continue; }
            return closed(p.t);
        }
        if (p.cloth && p.t <= same) continue;   // cloth in the same place, which is cut along
        // The inside of the other side: a surface that faces the line with that side's outside right behind it. A lined coat
        // under this layer looks just so, but it comes before the body's middle, and the other side after it.
        if (p.t > lining && p.t > half)
            for (size_t k = i + 1; k < passed.size() && passed[k].t <= p.t + (half < 0 ? lining : Padding * inch); ++k) if (passed[k].leaves) return closed(p.t);
        // Another layer: at once, or out of something that is worn over it.
        return out < 0 ? Beneath::Body : Beneath::Worn;
    }
    return out < 0 ? Beneath::Open : closed(out);
}

Beneath BodyShape::beneath(const Surface& now, uint32_t t) const {
    if (!(inch > 0) || nodes.empty() || size_t(t) * 3 + 2 >= corners.size()) return Beneath::Open;
    const btVector3 side = outward(t);
    if (!(side.length2() > 0)) return Beneath::Open;
    const btVector3 a = at(corners[size_t(t) * 3]), b = at(corners[size_t(t) * 3 + 1]), c = at(corners[size_t(t) * 3 + 2]);
    // Along the shading normals where they agree with the corners' order: they follow the body's shape, not one facet.
    btVector3 inward = -(normal(corners[size_t(t) * 3]) + normal(corners[size_t(t) * 3 + 1]) + normal(corners[size_t(t) * 3 + 2]));
    if (!(inward.dot(side) < 0)) inward = -side;
    inward /= inward.length();
    const btVector3 centre = (a + b + c) / 3.f;
    // A lining, the inside of a collar: its back is turned to the outside, away from the body's line. What lies there is no
    // body, however many layers of clothing come before the open.
    const btVector3 body = toBody(centre);
    const btVector3 home = body.length() > Same * inch ? body / body.length() : inward;
    if (inward.dot(home) < -.25f) return Beneath::Inside;
    if (swings(t)) return Beneath::Open;
    // The edge of a hem or a cuff faces along the cloth: what lies beneath it is asked towards the body.
    if (inward.dot(home) < .5f) inward = home;
    Beneath answer = look(now, t, centre, inward);
    // A large triangle can reach over more than one thing: hollow when any of it is.
    const float wide = 2.f * inch;
    if (answer != Beneath::Hollow && std::max({(a - b).length2(), (b - c).length2(), (c - a).length2()}) > wide * wide)
        for (const btVector3& corner : {a, b, c}) {
            const Beneath there = look(now, t, centre + (corner - centre) * .6f, inward);
            if (there == Beneath::Hollow || there == Beneath::Shell) answer = there;
            if (there == Beneath::Hollow) break;
        }
    // At a fold or a seam the line can pass by what this is worn over and leave the body on its other side.
    if (answer == Beneath::Hollow && inward.dot(home) < .98f && look(now, t, centre, home) == Beneath::Worn) return Beneath::Worn;
    return answer;
}
}
