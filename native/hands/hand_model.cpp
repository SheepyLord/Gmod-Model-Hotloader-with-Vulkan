// Physical fingers: a character's hands from its PMX and its carrier's bone choice (hands.hpp).
//
// Every surveyed rig (the user's library, 289 characters, 2026-12-17) maps all 30 carrier finger bones
// from PMX bones, so the chains come from the carrier's choice: thumb metacarpal, proximal, distal
// (ValveBiped.Bip01_?_Finger0, 01, 02) and each finger's three phalanges (Finger1..4, 11..42).
// The shapes come from the mesh: each phalanx is a tapered capsule fitted to the vertices its bone
// carries (Unreal's physics-asset generator and Hoell et al. 2018 do the same).
#include "hands.hpp"
#include <algorithm>
#include <cmath>
#include <numeric>

namespace mmd::hands {
namespace {

constexpr float Degree = SIMD_PI / 180.f;

// Relaxed angles without gravity, degrees (thumb CMC, MCP, IP; fingers MCP, PIP, DIP): Lee 2008's pattern
// scaled to Su 2005's means (MCP 45, PIP 44.5, DIP 21.5), as the Dynamic Ragdoll Collision Joint uses
// (ADR 0298); the thumb's are estimates: a thumb that nobody holds lies beside the index finger, a little bent (ADR 0584).
constexpr float RestDegrees[Fingers][Links] = {{16, 20, 16}, {49, 38, 21}, {58, 43, 21}, {44, 51, 19}, {30, 46, 25}};
// Tenodesis, degrees of flexion per degree of wrist extension (Su 2005; the thumb's estimated).
constexpr float Tenodesis[Fingers][Links] = {{.05f, .06f, .05f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}};
// Central stiffness, N m/rad, reference hand: relaxed fingers released and fitted (Tsakonas et al. 2023,
// index MCP 0.0366, PIP 0.0144, DIP about 0.001-0.006; the other fingers alike). Thumb estimated.
constexpr float Stiffness[Fingers][Links] = {{.08f, .04f, .015f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}};
// Segment masses, kg (Binder-Markey & Murray 2017, Table 1).
constexpr float Mass[Fingers][Links] = {{.0160f, .0079f, .0031f}, {.0158f, .0049f, .0018f}, {.0193f, .0064f, .0025f}, {.0137f, .0057f, .0029f}, {.0111f, .0037f, .0022f}};
// Normal (soft) and hard ranges, degrees (AAOS, Eaton; as ADR 0295's lo/hi with room past them).
struct Range { float softLow, softHigh, hardLow, hardHigh; };
constexpr Range FingerRanges[Links] = {{-10, 80, -30, 95}, {0, 100, -5, 110}, {-5, 75, -15, 85}};
constexpr Range ThumbRanges[Links] = {{-10, 40, -15, 55}, {-5, 55, -10, 65}, {-5, 75, -10, 85}};
// End moments, N m at 0.1 rad past the soft end, and their rates (1/rad). MCP from Knutson et al. 2000's
// intrinsic exponents (0.068 and 0.092 per degree); the others estimated.
struct Ends { float low, rateLow, high, rateHigh; };
constexpr Ends FingerEnds[Links] = {{.05f, 3.9f, .06f, 5.3f}, {.05f, 8.f, .05f, 8.f}, {.03f, 8.f, .03f, 8.f}};
constexpr Ends ThumbEnds[Links] = {{.05f, 6.f, .05f, 6.f}, {.05f, 8.f, .05f, 8.f}, {.03f, 8.f, .03f, 8.f}};
// The last phalanx's length against the one before, when nothing marks its tip.
constexpr float DistalShare[Fingers] = {.8f, .75f, .75f, .75f, .75f};
// Radius against length per link when the mesh gives too few vertices (Qin 2010's index widths).
constexpr float RadiusShare[Links] = {.24f, .33f, .37f};

std::string lower(std::string s) { std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return char(std::tolower(c)); }); return s; }

const RigBone* rigBone(const Rig& rig, const std::string& name) {
    for (const auto& b : rig.bones) if (b.name == name) return &b;
    return nullptr;
}

float percentile(std::vector<float>& v, float p) {
    if (v.empty()) return 0;
    size_t k = std::min(v.size() - 1, size_t(p * float(v.size() - 1) + .5f));
    std::nth_element(v.begin(), v.begin() + std::ptrdiff_t(k), v.end());
    return v[k];
}

bool isAncestor(const Model& m, int ancestor, int bone, int depth = 64) {
    for (int b = bone >= 0 && size_t(bone) < m.bones.size() ? m.bones[size_t(bone)].parent : -1; b >= 0 && depth-- > 0;
         b = m.bones[size_t(b)].parent)
        if (b == ancestor) return true;
    return false;
}

btVector3 restPosition(const Model& m, int bone) { return toSource(m.bones[size_t(bone)].position); }

btVector3 safeNormal(const btVector3& v, const btVector3& fallback) {
    float l = v.length();
    return l > 1e-6f ? v / l : fallback;
}

// The dominant bone of each vertex (the largest weight), or -1.
std::vector<int> dominantBones(const Model& m) {
    std::vector<int> out(m.vertices.size(), -1);
    for (size_t i = 0; i < m.vertices.size(); ++i) {
        const auto& v = m.vertices[i];
        float best = 0;
        for (int k = 0; k < 4; ++k)
            if (v.bones[size_t(k)] >= 0 && v.weights[size_t(k)] > best) { best = v.weights[size_t(k)]; out[i] = v.bones[size_t(k)]; }
    }
    return out;
}

void buildHand(const Model& m, const Rig& rig, int side, const std::vector<int>& dominant, Hand& out) {
    out.side = side;
    const std::string prefix = std::string("ValveBiped.Bip01_") + (side > 0 ? "L_" : "R_");
    const RigBone* handRig = rigBone(rig, prefix + "Hand");
    const RigBone* forearmRig = rigBone(rig, prefix + "Forearm");
    if (!handRig || handRig->mmd < 0 || size_t(handRig->mmd) >= m.bones.size()) { out.problem = "no hand bone"; return; }
    out.handBone = handRig->mmd;
    out.forearmBone = forearmRig ? forearmRig->mmd : -1;
    out.handRest = restPosition(m, out.handBone);
    std::vector<int> handSet{out.handBone};
    for (int a : handRig->aliases) if (a >= 0 && size_t(a) < m.bones.size()) handSet.push_back(a);
    out.handBones = handSet;

    // Finger chains.
    int bones[Fingers][Links];
    for (int f = 0; f < Fingers; ++f)
        for (int j = 0; j < Links; ++j) {
            std::string name = prefix + "Finger" + std::to_string(f) + (j ? std::to_string(j) : "");
            const RigBone* b = rigBone(rig, name);
            bones[f][j] = b && b->mmd >= 0 && size_t(b->mmd) < m.bones.size() ? b->mmd : -1;
        }
    auto has = [&](int f) { for (int j = 0; j < Links; ++j) if (bones[f][j] < 0) return false; return true; };
    if (!has(1) || !has(2) || !has(4)) { out.problem = "the index, middle or little finger is missing"; return; }

    // The palm's side and the thumb's side, from where the fingers start (ported from anatomy_model.lua A.Palm):
    // across the knuckles from the little finger to the index, along the hand to the middle finger.
    const btVector3 index = restPosition(m, bones[1][0]), middle = restPosition(m, bones[2][0]), little = restPosition(m, bones[4][0]);
    btVector3 across = index - little, along = middle - out.handRest;
    if (across.length() < 1e-6f || along.length() < 1e-6f) { out.problem = "the knuckles sit on one point"; return; }
    across.normalize(); along.normalize();
    btVector3 palm = along.cross(across);
    if (palm.length() < 1e-6f) { out.problem = "the hand has no palm plane"; return; }
    palm.normalize();
    if (side < 0) palm = -palm;
    btVector3 radial = safeNormal(across - along * across.dot(along), across);
    out.palmNormal = palm; out.radial = radial; out.along = along;

    // Vertices each bone carries (dominant weight), in rest space.
    std::vector<std::vector<btVector3>> carried(m.bones.size());
    for (size_t i = 0; i < m.vertices.size(); ++i)
        if (int b = dominant[i]; b >= 0 && size_t(b) < m.bones.size()) carried[size_t(b)].push_back(toSource(m.vertices[i].position));
    // A segment's mesh: its bone's vertices and those of bones below it that are no segment (tips, nails, rings).
    std::vector<uint8_t> segmentBone(m.bones.size(), 0);
    for (int f = 0; f < Fingers; ++f) for (int j = 0; j < Links; ++j) if (bones[f][j] >= 0) segmentBone[size_t(bones[f][j])] = 1;
    auto meshOf = [&](int bone) {
        std::vector<btVector3> out(carried[size_t(bone)]);
        for (size_t b = 0; b < m.bones.size(); ++b)
            if (!segmentBone[b] && isAncestor(m, bone, int(b), 6)) {
                // Stop at a bone that hangs below another segment of the chain.
                bool below = false;
                for (int p = m.bones[b].parent; p >= 0 && p != bone; p = m.bones[size_t(p)].parent)
                    if (segmentBone[size_t(p)]) { below = true; break; }
                if (!below) out.insert(out.end(), carried[b].begin(), carried[b].end());
            }
        return out;
    };

    // The tip of a distal phalanx: a child bone marking it (人指先, a tip, an end bone), else the mesh.
    auto tipOf = [&](int distal, const btVector3& joint, const btVector3& direction, float previousLength, int finger) {
        btVector3 best = joint; float bestAhead = 0;
        for (size_t b = 0; b < m.bones.size(); ++b)
            if (m.bones[b].parent == distal) {
                float ahead = (restPosition(m, int(b)) - joint).dot(direction);
                if (ahead > bestAhead) { bestAhead = ahead; best = restPosition(m, int(b)); }
            }
        if (bestAhead > .2f * previousLength && bestAhead < 2.5f * previousLength) return best;
        std::vector<float> ahead;
        for (const auto& p : meshOf(distal)) { float t = (p - joint).dot(direction); if (t > 0) ahead.push_back(t); }
        if (ahead.size() >= 8) {
            float t = percentile(ahead, .98f);
            if (t > .2f * previousLength && t < 2.5f * previousLength) return joint + direction * t;
        }
        return joint + direction * previousLength * DistalShare[finger];
    };

    const float middleLength = [&] {
        btVector3 a = restPosition(m, bones[2][0]), b = restPosition(m, bones[2][1]), c = restPosition(m, bones[2][2]);
        return (b - a).length() + (c - b).length();
    }();
    for (int f = 0; f < Fingers; ++f) {
        if (!has(f)) continue;
        // The chain must hang together: each bone below the one before, the first below the hand.
        bool chained = isAncestor(m, bones[f][0], bones[f][1]) && isAncestor(m, bones[f][1], bones[f][2]);
        bool fromHand = false;
        for (int h : handSet) fromHand = fromHand || isAncestor(m, h, bones[f][0], 8);
        if (!chained || !fromHand) continue;
        btVector3 previousDirection = safeNormal(restPosition(m, bones[f][0]) - out.handRest, along);
        float previousLength = 0;
        int parentSegment = -1;
        for (int j = 0; j < Links; ++j) {
            Segment s;
            s.bone = bones[f][j];
            s.finger = f; s.link = j;
            s.parent = parentSegment;
            s.joint0 = restPosition(m, s.bone);
            btVector3 next = j + 1 < Links ? restPosition(m, bones[f][j + 1])
                                           : tipOf(s.bone, s.joint0, previousDirection, previousLength > 0 ? previousLength : middleLength * .3f, f);
            s.length = (next - s.joint0).length();
            if (s.length < 1e-4f) { s.length = previousLength * DistalShare[f]; next = s.joint0 + previousDirection * s.length; }
            s.along = safeNormal(next - s.joint0, previousDirection);
            const btVector3 toward = safeNormal(flexesTowards(f, j, palm, radial, along), palm);
            s.flex = safeNormal(s.along.cross(toward), safeNormal(s.along.cross(radial), btVector3(0, 0, 1)));
            btVector3 c = previousDirection.cross(s.along);
            s.bindFlex = std::atan2(c.dot(s.flex), previousDirection.dot(s.along));
            // The thumb's base counts from the bind pose (from the wrist's joint to the thumb's first is no bone, and where it
            // points says nothing of how the thumb stands), and a thumb modelled more bent than a relaxed one stays as it is.
            if (f == 0) s.bindFlex = j == 0 ? 0.f : std::min(s.bindFlex, RestDegrees[0][j] * Degree);
            if (j == 0) s.spread = f == 0 ? safeNormal(s.along.cross(s.flex), palm) : safeNormal(s.along.cross(radial), palm);
            s.pad = safeNormal(toward - s.along * toward.dot(s.along), palm);
            s.joint = f == 0 ? (j == 0 ? JointKind::Cmc : j == 1 ? JointKind::ThumbMcp : JointKind::ThumbIp)
                             : (j == 0 ? JointKind::Mcp : j == 1 ? JointKind::Pip : JointKind::Dip);
            s.massRef = Mass[f][j];
            // The capsule: radii from the segment's own vertices near each end (90th percentile of the
            // distance to the bone's axis), the end sphere stopping at the segment's end.
            std::vector<float> near0, near1;
            for (const auto& p : meshOf(s.bone)) {
                btVector3 d = p - s.joint0;
                float t = d.dot(s.along);
                if (t < -.2f * s.length || t > 1.3f * s.length) continue;
                float r = (d - s.along * t).length();
                if (t <= .4f * s.length) near0.push_back(r);
                if (t >= .6f * s.length) near1.push_back(r);
            }
            float fallback = RadiusShare[j] * s.length;
            float r0 = near0.size() >= 6 ? percentile(near0, .9f) : near1.size() >= 6 ? percentile(near1, .9f) : fallback;
            float r1 = near1.size() >= 6 ? percentile(near1, .9f) : r0;
            r0 = std::clamp(r0, .08f * s.length, .6f * s.length);
            r1 = std::clamp(r1, .08f * s.length, .6f * s.length);
            s.capsule.r0 = r0; s.capsule.r1 = r1;
            s.capsule.start = 0;
            s.capsule.end = j + 1 < Links ? s.length : std::max(0.f, s.length - r1);
            // Passive behaviour.
            const Range& range = f == 0 ? ThumbRanges[j] : FingerRanges[j];
            const Ends& ends = f == 0 ? ThumbEnds[j] : FingerEnds[j];
            Passive& p = s.flexion;
            p.rest = RestDegrees[f][j] * Degree;
            p.tenodesis = Tenodesis[f][j];
            p.stiffness = Stiffness[f][j];
            p.softLow = range.softLow * Degree; p.softHigh = range.softHigh * Degree;
            p.hardLow = range.hardLow * Degree; p.hardHigh = range.hardHigh * Degree;
            p.endLow = ends.low; p.rateLow = ends.rateLow; p.endHigh = ends.high; p.rateHigh = ends.rateHigh;
            if (j == 0) {
                // Spread about the bind (the relaxed spread is not published): Tsakonas 2023's MCP abduction stiffness
                // (about 0.1 N m/rad), 15 degrees each way before the ends (MyoHand's range), 25 hard.
                Passive& a = s.abduction;
                a.rest = 0; a.stiffness = f == 0 ? .08f : .1f;
                a.softLow = -15 * Degree; a.softHigh = 15 * Degree; a.hardLow = -25 * Degree; a.hardHigh = 25 * Degree;
                a.endLow = a.endHigh = .03f; a.rateLow = a.rateHigh = 8;
            }
            out.segments.push_back(s);
            parentSegment = int(out.segments.size()) - 1;
            previousDirection = s.along;
            previousLength = s.length;
        }
    }
    if (out.segments.size() < 9) { out.segments.clear(); out.problem = "fewer than three usable fingers"; return; }
    out.handLength = (out.segments.empty() ? 0.f : [&] {
        for (const auto& s : out.segments) if (s.finger == 2 && s.link == 2) return (s.joint0 + s.along * s.length - out.handRest).length();
        return middleLength * 2.f;
    }());

    // The palm: the hand bone's own vertices, as a box in the palm's frame (3rd to 97th percentile).
    std::vector<btVector3> palmPoints;
    for (int h : handSet) palmPoints.insert(palmPoints.end(), carried[size_t(h)].begin(), carried[size_t(h)].end());
    out.palm.axes[0] = along; out.palm.axes[1] = radial; out.palm.axes[2] = palm;
    if (palmPoints.size() >= 12) {
        btVector3 lo, hi;
        for (int a = 0; a < 3; ++a) {
            std::vector<float> c;
            c.reserve(palmPoints.size());
            for (const auto& p : palmPoints) c.push_back((p - out.handRest).dot(out.palm.axes[a]));
            lo[a] = percentile(c, .03f); hi[a] = percentile(c, .97f);
        }
        btVector3 mid = (lo + hi) * .5f;
        out.palm.centre = out.handRest + along * mid.x() + radial * mid.y() + palm * mid.z();
        out.palm.half = (hi - lo) * .5f;
    } else {
        float l = out.handLength > 0 ? out.handLength : middleLength * 2.f;
        out.palm.centre = out.handRest + along * (.25f * l);
        out.palm.half = btVector3(.22f * l, .2f * l, .08f * l);
    }

    // Bones whose vertices never count as a surface for this hand: the hand's subtree, the forearm and what
    // hangs from it (the wrist area).
    out.ownBones.assign(m.bones.size(), 0);
    for (size_t b = 0; b < m.bones.size(); ++b) {
        bool own = false;
        for (int h : handSet) own = own || int(b) == h || isAncestor(m, h, int(b));
        if (out.forearmBone >= 0) own = own || int(b) == out.forearmBone || isAncestor(m, out.forearmBone, int(b));
        out.ownBones[b] = own;
    }
}

} // namespace

std::shared_ptr<const HandModel> buildHandModel(const Model& m, const Rig& rig) {
    auto out = std::make_shared<HandModel>();
    const auto dominant = dominantBones(m);
    buildHand(m, rig, 1, dominant, out->hands[0]);
    buildHand(m, rig, -1, dominant, out->hands[1]);
    out->physicsMoved = physicsMovedBones(m);
    return out;
}

std::vector<uint8_t> physicsMovedBones(const Model& m) {
    // Bones the hair and clothing physics move, and everything below them. Fingers pass through those (the
    // user's choice); a body's own soft parts that the physics jiggles (a bust, a belly, a bottom) are skin,
    // which fingers rest on, so bones named for them stay surfaces.
    std::vector<uint8_t> moved(m.bones.size(), 0);
    std::vector<int> kinds = boneBodyKinds(m);
    static const char* const flesh[] = {"\xe4\xb9\xb3" /* 乳 */, "\xe3\x81\x8a\xe3\x81\xa3\xe3\x81\xb1\xe3\x81\x84" /* おっぱい */,
        "\xe8\x83\xb8" /* 胸 */, "\xe5\xb0\xbb" /* 尻 */, "\xe8\x85\xb9" /* 腹 */, "bust", "breast", "oppai", "boob", "chest",
        "butt", "belly", "hip_soft", "\xe3\x81\x8a\xe5\xb0\xbb" /* お尻 */};
    auto isFlesh = [&](size_t bone) {
        std::string a = lower(m.bones[bone].name), b = lower(m.bones[bone].english);
        for (const char* word : flesh) if (a.find(word) != std::string::npos || b.find(word) != std::string::npos) return true;
        return false;
    };
    for (unsigned i : m.order) {
        if (i >= m.bones.size()) continue;
        int parent = m.bones[i].parent;
        bool physics = i < kinds.size() && kinds[i] == 2 && !isFlesh(i);
        if (parent >= 0 && size_t(parent) < m.bones.size() && moved[size_t(parent)] && !isFlesh(i)) physics = true;
        moved[i] = physics;
    }
    return moved;
}

} // namespace mmd::hands
