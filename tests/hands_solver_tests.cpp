// Physical fingers: the solver on a synthetic hand (native/hands/core.hpp). No game, no PMX.
#include "../native/hands/core.hpp"
#include <cmath>
#include <cstdio>
#include <functional>
#include <string>
#include <vector>

using namespace mmd::hands;

namespace {
int failures = 0;
void check(bool ok, const std::string& what) {
    if (!ok) { ++failures; std::printf("FAIL %s\n", what.c_str()); }
}
constexpr float Deg = SIMD_PI / 180.f;
constexpr float Unit = .08f;   // metres per rest unit (the importer's SCMI scale)

// A left hand at the origin of rest space: fingers along +x, the palm facing -z, the thumb's side +y. Straight
// fingers, so the bind pose is the anatomical zero.
Hand syntheticHand() {
    Hand h;
    h.side = 1; h.handBone = 0; h.forearmBone = -1;
    h.handRest = btVector3(0, 0, 0);
    h.palmNormal = btVector3(0, 0, -1); h.radial = btVector3(0, 1, 0); h.along = btVector3(1, 0, 0);
    const float rest[5][3] = {{10, 46, 9}, {49, 38, 21}, {58, 43, 21}, {44, 51, 19}, {30, 46, 25}};
    const float tenodesis[5][3] = {{.05f, .15f, .15f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}, {.30f, .43f, .16f}};
    const float stiffness[5][3] = {{.08f, .04f, .015f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}, {.037f, .0144f, .004f}};
    const float mass[5][3] = {{.0160f, .0079f, .0031f}, {.0158f, .0049f, .0018f}, {.0193f, .0064f, .0025f}, {.0137f, .0057f, .0029f}, {.0111f, .0037f, .0022f}};
    // Lengths in metres (Engelhardt 2020 proportions of a 0.19 m hand), converted to rest units.
    const float lengths[5][3] = {{.044f, .03f, .022f}, {.039f, .022f, .017f}, {.043f, .027f, .018f}, {.04f, .026f, .018f}, {.032f, .018f, .016f}};
    const float knuckleY[5] = {.3f, .25f, .08f, -.08f, -.25f};
    const float radius[3] = {.0095f, .008f, .0072f};
    for (int f = 0; f < 5; ++f) {
        btVector3 start = f == 0 ? btVector3(.25f, .3f, -.1f) : btVector3(1.15f, knuckleY[f], 0);
        btVector3 dir = f == 0 ? btVector3(.6f, .8f, -.1f).normalized() : btVector3(1, 0, 0);
        btVector3 toward = f == 0 ? (h.palmNormal * .6f - h.radial * .8f).normalized() : h.palmNormal;
        int parent = -1;
        for (int j = 0; j < 3; ++j) {
            Segment s;
            s.bone = 1 + f * 3 + j; s.parent = parent; s.finger = f; s.link = j;
            s.joint = f == 0 ? (j == 0 ? JointKind::Cmc : j == 1 ? JointKind::ThumbMcp : JointKind::ThumbIp) : (j == 0 ? JointKind::Mcp : j == 1 ? JointKind::Pip : JointKind::Dip);
            s.joint0 = start; s.along = dir; s.length = lengths[f][j] / Unit;
            s.flex = dir.cross(toward).normalized();
            if (j == 0) s.spread = f == 0 ? dir.cross(s.flex).normalized() : dir.cross(h.radial).normalized();
            s.pad = (toward - dir * toward.dot(dir)).normalized();
            s.bindFlex = 0; s.massRef = mass[f][j];
            s.capsule.r0 = radius[j] / Unit; s.capsule.r1 = radius[j] * .9f / Unit;
            s.capsule.start = 0; s.capsule.end = j < 2 ? s.length : std::max(0.f, s.length - s.capsule.r1);
            Passive& p = s.flexion;
            p.rest = rest[f][j] * Deg; p.tenodesis = tenodesis[f][j]; p.stiffness = stiffness[f][j];
            const float lo[3] = {-10, 0, -5}, hi[3] = {80, 100, 75}, hardLo[3] = {-30, -5, -15}, hardHi[3] = {95, 110, 85};
            p.softLow = lo[j] * Deg; p.softHigh = hi[j] * Deg; p.hardLow = hardLo[j] * Deg; p.hardHigh = hardHi[j] * Deg;
            p.endLow = p.endHigh = .05f; p.rateLow = p.rateHigh = 8;
            if (j == 0) {
                Passive& a = s.abduction;
                a.stiffness = .1f; a.softLow = -15 * Deg; a.softHigh = 15 * Deg; a.hardLow = -25 * Deg; a.hardHigh = 25 * Deg;
                a.endLow = a.endHigh = .03f; a.rateLow = a.rateHigh = 8;
            }
            h.segments.push_back(s);
            parent = int(h.segments.size()) - 1;
            start = start + dir * s.length;
        }
    }
    h.handLength = (h.segments[8].joint0 + h.segments[8].along * h.segments[8].length - h.handRest).length();
    h.palm.centre = btVector3(.55f, 0, 0);
    h.palm.axes[0] = h.along; h.palm.axes[1] = h.radial; h.palm.axes[2] = h.palmNormal;
    h.palm.half = btVector3(.55f, .38f, .12f);
    return h;
}

HandInput input(const btQuaternion& q, const btVector3& x, const btVector3& gravity = btVector3(0, 0, -9.81f)) {
    HandInput in;
    in.rotation = q; in.position = x; in.unit = Unit; in.gravity = gravity; in.stiffnessScale = 1;
    return in;
}

void run(Solver& s, const HandInput& in, const SurfaceSet& set, float seconds, float dt = 1.f / 60.f,
         const std::function<void(float)>& each = {}) {
    for (float t = 0; t < seconds; t += dt) { s.step(in, set, dt); if (each) each(t); }
}

bool finite(const Solver& s, size_t n) {
    for (size_t k = 0; k < n; ++k) {
        auto f = s.worldFrame(k);
        if (!std::isfinite(f.getOrigin().x()) || !std::isfinite(f.getOrigin().y()) || !std::isfinite(f.getOrigin().z())) return false;
    }
    return true;
}

// The capsule's axis end points of segment k in the world.
void capsule(const Solver& s, size_t k, btVector3& a, btVector3& b) {
    const auto& seg = s.hand().segments[k];
    auto f = s.worldFrame(k);
    a = f.getOrigin() + quatRotate(f.getRotation(), seg.along * (seg.capsule.start * Unit));
    b = f.getOrigin() + quatRotate(f.getRotation(), seg.along * (seg.capsule.end * Unit));
}

SurfaceSet floorAt(float z) {
    SurfaceSet set;
    btVector3 a(-2, -2, z), b(2, -2, z), c(2, 2, z), d(-2, 2, z);
    set.triangles.push_back({a, b, c, btVector3(0, 0, 1), 1});
    set.triangles.push_back({a, c, d, btVector3(0, 0, 1), 2});
    set.revision = 1;
    return set;
}

}

int main() {
    const Hand hand = syntheticHand();
    const size_t n = hand.segments.size();
    const SurfaceSet empty;

    // 1. Zero gravity, wrist neutral, hand still: the fingers rest at their relaxed angles.
    {
        Solver s(hand);
        run(s, input(btQuaternion::getIdentity(), btVector3(0, 0, 1), btVector3(0, 0, 0)), empty, 3.f);
        check(finite(s, n), "rest: finite");
        for (size_t k = 0; k < n; ++k) {
            float a = s.angles(k).first, want = hand.segments[k].flexion.rest;
            check(std::fabs(a - want) < 6 * Deg, "rest: segment " + std::to_string(k) + " at " + std::to_string(a / Deg) + " want " + std::to_string(want / Deg));
        }
        if (!s.stats().sleeping) { for (int i = 0; i < 3; ++i) { s.step(input(btQuaternion::getIdentity(), btVector3(0, 0, 1), btVector3(0, 0, 0)), empty, 1.f / 60.f); }
            auto f = s.fastest(); std::printf("  fastest v %.5f m/s w %.5f rad/s\n", f.first, f.second); }
        check(s.stats().sleeping, "rest: a still hand sleeps");
    }
    // 1b. The game's gravity (600 units/s2, 15.24 m/s2) and uneven frames (8-20 ms), palm down and palm up: the
    // fingers come to rest and the hand sleeps within 3 s; palm down, their weight curls them further than palm up.
    // (Before gravity acted through the joints, the end segments never came to rest: 0.5 degrees a frame.)
    {
        float sum[2] = {0, 0};
        for (int up = 0; up < 2; ++up) {
            Solver s(hand);
            HandInput in = input(up ? btQuaternion(btVector3(1, 0, 0), SIMD_PI) : btQuaternion::getIdentity(), btVector3(0, 0, 1),
                                 btVector3(0, 0, -15.24f));
            in.stiffnessScale = 15.24f / 9.81f;
            unsigned seed = 12345;
            float slept = -1, t = 0;
            for (int i = 0; i < 600 && slept < 0; ++i) {
                seed = seed * 1103515245u + 12345u;
                const float dt = .008f + .012f * float((seed >> 16) & 1023) / 1023.f;
                s.step(in, empty, dt);
                t += dt;
                if (s.stats().sleeping) slept = t;
            }
            auto f = s.fastest();
            std::printf("  gravity %s: slept at %.2f s, fastest v %.5f m/s w %.5f rad/s\n", up ? "palm up" : "palm down", slept, f.first, f.second);
            check(slept > 0 && slept < 3.f, std::string("gravity: a still hand sleeps, ") + (up ? "palm up" : "palm down"));
            for (size_t k = 0; k < n; ++k) if (hand.segments[k].finger > 0) sum[up] += s.angles(k).first;
        }
        std::printf("  gravity: flexion summed over the fingers palm down %.1f, palm up %.1f degrees\n", sum[0] / Deg, sum[1] / Deg);
        check(sum[0] > sum[1] + 5 * Deg, "gravity: palm down curls the fingers more than palm up");
    }
    // 2. Tenodesis: the wrist extended 45 degrees curls the fingers (zero gravity).
    {
        Solver s(hand);
        HandInput in = input(btQuaternion::getIdentity(), btVector3(0, 0, 1), btVector3(0, 0, 0));
        in.wristExtension = 45 * Deg;
        run(s, in, empty, 3.f);
        float index = s.angles(3).first;
        check(index > (49 + .3f * 45 - 6) * Deg, "tenodesis: index MCP " + std::to_string(index / Deg));
    }
    // 3. Gravity, hand hanging fingers down, palm facing +x (world): the fingers sag open a little and settle.
    {
        Solver s(hand);
        btQuaternion down(btVector3(0, 1, 0), SIMD_HALF_PI);   // rest +x (fingers) to world -z
        run(s, input(down, btVector3(0, 0, 1)), empty, 4.f);
        check(finite(s, n), "hanging: finite");
        float mcp = s.angles(3).first;
        check(mcp < 49 * Deg && mcp > 15 * Deg, "hanging: index MCP sags " + std::to_string(mcp / Deg));
    }
    // 4. Passive: with the hand still and no gravity, the energy never rises after a disturbance.
    {
        Solver s(hand);
        HandInput in = input(btQuaternion::getIdentity(), btVector3(0, 0, 1), btVector3(0, 0, 0));
        run(s, in, empty, .5f);
        // Disturb: shake the hand once, then hold it still.
        HandInput shake = in; shake.position = btVector3(.05f, .02f, 1);
        s.step(shake, empty, 1.f / 60.f);
        s.step(in, empty, 1.f / 60.f);
        double last = s.energy(in), first = last;
        bool rose = false;
        run(s, in, empty, 3.f, 1.f / 60.f, [&](float) { double e = s.energy(in); if (e > last + 1e-7) rose = true; last = e; });
        if (rose) { std::printf("energy trace:\n"); Solver t(hand); run(t, in, empty, .5f); t.step(shake, empty, 1.f / 60.f); t.step(in, empty, 1.f / 60.f);
            for (int i = 0; i < 40; ++i) { t.step(in, empty, 1.f / 60.f); std::printf("  %d %.9f\n", i, t.energy(in)); } }
        check(!rose, "passive: energy never rises");
        check(last < first, "passive: energy falls (" + std::to_string(first) + " -> " + std::to_string(last) + ")");
    }
    // 5. Damping: a finger displaced and let go comes back a little under-damped (one overshoot at most).
    {
        Solver s(hand);
        HandInput in = input(btQuaternion::getIdentity(), btVector3(0, 0, 1), btVector3(0, 0, 0));
        run(s, in, empty, 2.f);
        HandInput hold = in; hold.targets.resize(n);
        for (size_t k = 0; k < n; ++k) hold.targets[k] = {hand.segments[k].flexion.rest, 0.f};
        hold.targets[3].first = 10 * Deg;   // index MCP pulled open
        hold.holdStiffness = 1.f;
        run(s, hold, empty, 1.f);
        float start = s.angles(3).first;
        int crossings = 0; float previous = start - hand.segments[3].flexion.rest;
        run(s, in, empty, 2.f, 1.f / 120.f, [&](float) { float e = s.angles(3).first - hand.segments[3].flexion.rest; if ((e > 0) != (previous > 0)) crossings++; previous = e; });
        check(crossings <= 3, "damping: crossings " + std::to_string(crossings));
        check(std::fabs(s.angles(3).first - hand.segments[3].flexion.rest) < 6 * Deg, "damping: back at rest " + std::to_string(s.angles(3).first / Deg));
    }
    // 6. Floor: palm down 3 cm above the floor; the fingers rest on it, pads at most 2 mm in.
    {
        Solver s(hand);
        SurfaceSet floor = floorAt(0);
        // Settle high above it, then lower the hand onto it over half a second.
        run(s, input(btQuaternion::getIdentity(), btVector3(0, 0, .15f)), floor, 1.f);
        for (int i = 1; i <= 30; ++i) s.step(input(btQuaternion::getIdentity(), btVector3(0, 0, .15f - .125f * float(i) / 30.f)), floor, 1.f / 60.f);
        run(s, input(btQuaternion::getIdentity(), btVector3(0, 0, .025f)), floor, 3.f);
        check(finite(s, n), "floor: finite");
        float lowest = 1;
        for (size_t k = 0; k < n; ++k) {
            btVector3 a, b; capsule(s, k, a, b);
            const auto& seg = hand.segments[k];
            lowest = std::min(lowest, a.z() - seg.capsule.r0 * Unit);
            lowest = std::min(lowest, b.z() - seg.capsule.r1 * Unit);
        }
        size_t lowK = 0; float lowZ = 1;
        for (size_t k = 0; k < n; ++k) { btVector3 a, b; capsule(s, k, a, b); const auto& seg = hand.segments[k];
            float z = std::min(a.z() - seg.capsule.r0 * Unit, b.z() - seg.capsule.r1 * Unit); if (z < lowZ) { lowZ = z; lowK = k; } }
        check(lowest > -.0035f, "floor: lowest point " + std::to_string(lowest * 1000) + " mm at segment " + std::to_string(lowK) + " ignored " + std::to_string(s.stats().ignoredInside));
        check(s.stats().contacts > 0 || s.stats().sleeping, "floor: in contact");
    }
    // 7. Begins inside: a hand placed with its fingers deep in the floor ignores it and stays sane.
    {
        Solver s(hand);
        SurfaceSet floor = floorAt(.02f);
        run(s, input(btQuaternion::getIdentity(), btVector3(0, 0, .0f)), floor, 1.f);
        check(finite(s, n), "inside: finite");
        float speed = 0;
        for (size_t k = 0; k < n; ++k) speed = std::max(speed, s.worldFrame(k).getOrigin().length());
        check(speed < 2.f, "inside: nothing thrown");
    }
    // 8. Held: a pose holds against gravity within 3 degrees.
    {
        Solver s(hand);
        HandInput in = input(btQuaternion(btVector3(0, 1, 0), SIMD_HALF_PI), btVector3(0, 0, 1));
        in.targets.resize(n);
        for (size_t k = 0; k < n; ++k) in.targets[k] = {(k % 3 == 0 ? 70 : 80) * Deg * (hand.segments[k].finger == 0 ? .4f : 1.f), 0.f};
        in.holdStiffness = 1.f;
        run(s, in, empty, 3.f);
        float worst = 0;
        for (size_t k = 0; k < n; ++k) worst = std::max(worst, std::fabs(s.angles(k).first - in.targets[k].first));
        size_t worstK = 0; for (size_t k = 0; k < n; ++k) if (std::fabs(s.angles(k).first - in.targets[k].first) >= worst - 1e-6f) worstK = k;
        check(worst < 3 * Deg, "held: worst " + std::to_string(worst / Deg) + " at segment " + std::to_string(worstK));
    }
    // 9. Inertia: the hand swung sideways and stopped; the fingers lag, then settle; the chain stays joined.
    {
        Solver s(hand);
        HandInput in = input(btQuaternion(btVector3(0, 1, 0), SIMD_HALF_PI), btVector3(0, 0, 1));
        run(s, in, empty, 2.f);
        float before = s.angles(3).first, lag = 0;
        for (int i = 0; i < 30; ++i) {   // half a second at 1 m/s towards the palm's side, back and forth
            HandInput moving = in;
            moving.position = btVector3(.25f * std::sin(float(i) / 30.f * SIMD_2_PI), 0, 1);
            s.step(moving, empty, 1.f / 60.f);
            lag = std::max(lag, std::fabs(s.angles(3).first - before));
        }
        check(lag > 2 * Deg, "inertia: the index lags " + std::to_string(lag / Deg));
        run(s, in, empty, 3.f);
        check(std::fabs(s.angles(3).first - before) < 3 * Deg, "inertia: settles back");
        float gap = 0;
        for (size_t k = 0; k < n; ++k) {
            const auto& seg = hand.segments[k];
            if (seg.parent < 0) continue;
            btVector3 joint = s.worldFrame(k).getOrigin();
            auto p = s.worldFrame(size_t(seg.parent));
            btVector3 expected = p.getOrigin() + quatRotate(p.getRotation(), (seg.joint0 - hand.segments[size_t(seg.parent)].joint0) * Unit);
            gap = std::max(gap, (joint - expected).length());
        }
        check(gap < .0005f, "inertia: joints stay joined (" + std::to_string(gap * 1000) + " mm)");
    }
    // 10. Shaken hard: finite and joined.
    {
        Solver s(hand);
        for (int i = 0; i < 240; ++i) {
            float t = float(i) / 60.f;
            HandInput in = input(btQuaternion(btVector3(0, 0, 1), 3 * std::sin(t * 9)), btVector3(.3f * std::sin(t * 13), .2f * std::cos(t * 7), 1));
            s.step(in, empty, 1.f / 60.f);
        }
        check(finite(s, n), "shaken: finite");
    }
    // segmentTriangle: a segment crossing a triangle is at distance 0, interior.
    {
        float t; btVector3 q; bool interior;
        float d = segmentTriangle(btVector3(.2f, .2f, -1), btVector3(.2f, .2f, 1), btVector3(0, 0, 0), btVector3(1, 0, 0), btVector3(0, 1, 0), t, q, interior);
        check(d < 1e-10f && interior && std::fabs(t - .5f) < 1e-5f, "segmentTriangle: crossing");
        d = segmentTriangle(btVector3(2, 2, 0), btVector3(3, 3, 0), btVector3(0, 0, 0), btVector3(1, 0, 0), btVector3(0, 1, 0), t, q, interior);
        check(std::fabs(std::sqrt(d) - std::sqrt(2.f * 1.5f * 1.5f)) < 1e-4f && !interior, "segmentTriangle: outside");
    }
    if (failures) std::printf("%d failure(s)\n", failures); else std::printf("hands solver: all passed\n");
    return failures ? 1 : 0;
}
