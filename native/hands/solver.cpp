// Physical fingers: the one-way chains of one hand (hands.hpp).
#include "core.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>

namespace mmd::hands {
namespace {

constexpr float MaxSubstep = 1.f / 240.f;   // at least 240 substeps a second (the plan)
constexpr int MaxSubsteps = 16;
constexpr float Margin = .002f;             // m: pairs closer than this are watched
constexpr float PadAllowance = .002f;       // m: a pad may sink 2 mm (Dzidek 2017; ContactOpt allows the same)
constexpr float BackAllowance = .0005f;     // m: the back of a finger, over bone
constexpr float ShallowInside = .004f;      // m: a pair first seen this far inside is pushed out ...
constexpr float PushOutSpeed = .05f;        // m/s: ... no faster than this
constexpr float StaticFriction = .6f, DynamicFriction = .5f;   // dry skin about 0.5 (Derler & Gerhardt 2012)
constexpr float SleepAfter = .5f;           // s of stillness
constexpr size_t MaxCandidates = 64;        // triangles a segment tests in a frame, the nearest
constexpr float MaxSpin = 60.f;             // rad/s, a guard against a bad step
constexpr float FingerOverlap = .9f;        // fingers of one hand may lie 10 % into each other (they touch at rest)
// Coupling elements (passive by construction): flexing the MCP moves the PIP's rest towards extension by about
// 0.3 degrees a degree (Li et al. 2006): half the PIP's stiffness acts through an element crossing both joints
// with ratio 0.6 (0.5 * 0.6 = 0.3). The oblique retinacular ligament carries up to about 30 % of the DIP's passive
// resistance (Ueba et al. 2011): that share ties the DIP's rest to the PIP's (ratio 0.7, an estimate).
constexpr float McpPipShare = .5f, McpPipRatio = .6f;
constexpr float PipDipShare = .3f, PipDipRatio = .7f;

btVector3 rotate(const btQuaternion& q, const btVector3& v) { return quatRotate(q, v); }

btQuaternion integrate(const btQuaternion& q, const btVector3& rotation) {
    btQuaternion d = btQuaternion(rotation.x(), rotation.y(), rotation.z(), 0) * q;
    btQuaternion r(q.x() + .5f * d.x(), q.y() + .5f * d.y(), q.z() + .5f * d.z(), q.w() + .5f * d.w());
    float l = r.length();
    return l > 1e-12f ? r / l : q;
}

// The rotation vector (axis times angle) of a unit quaternion, angle in [0, pi].
btVector3 rotationVector(const btQuaternion& q) {
    btVector3 v(q.x(), q.y(), q.z());
    float w = q.w();
    if (w < 0) { v = -v; w = -w; }
    float s = v.length();
    if (s < 1e-9f) return v * 2.f;
    return v * (2.f * std::atan2(s, w) / s);
}

// The rotation split into a twist about `axis` (unit, applied first) and the swing after it.
void swingTwist(const btQuaternion& q, const btVector3& axis, btQuaternion& swing, float& twist) {
    btVector3 v(q.x(), q.y(), q.z());
    btVector3 p = axis * axis.dot(v);
    btQuaternion t(p.x(), p.y(), p.z(), q.w());
    float l = t.length();
    if (l < 1e-9f) { t = btQuaternion::getIdentity(); twist = SIMD_PI; }
    else {
        t /= l;
        twist = 2.f * std::atan2(btVector3(t.x(), t.y(), t.z()).dot(axis), t.w());
        if (twist > SIMD_PI) twist -= SIMD_2_PI; else if (twist < -SIMD_PI) twist += SIMD_2_PI;
    }
    swing = q * t.inverse();
}

float clampf(float v, float lo, float hi) { return std::min(std::max(v, lo), hi); }

// Closest point on triangle (a, b, c) to p; interior when it falls inside the triangle's face region.
btVector3 pointTriangle(const btVector3& p, const btVector3& a, const btVector3& b, const btVector3& c, bool& interior) {
    // Ericson, Real-Time Collision Detection, 5.1.5.
    interior = false;
    btVector3 ab = b - a, ac = c - a, ap = p - a;
    float d1 = ab.dot(ap), d2 = ac.dot(ap);
    if (d1 <= 0 && d2 <= 0) return a;
    btVector3 bp = p - b;
    float d3 = ab.dot(bp), d4 = ac.dot(bp);
    if (d3 >= 0 && d4 <= d3) return b;
    float vc = d1 * d4 - d3 * d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) return a + ab * (d1 / (d1 - d3));
    btVector3 cp = p - c;
    float d5 = ab.dot(cp), d6 = ac.dot(cp);
    if (d6 >= 0 && d5 <= d6) return c;
    float vb = d5 * d2 - d1 * d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) return a + ac * (d2 / (d2 - d6));
    float va = d3 * d6 - d5 * d4;
    if (va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0) return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)));
    float denom = 1.f / (va + vb + vc);
    interior = true;
    return a + ab * (vb * denom) + ac * (vc * denom);
}

// Closest points of two segments (Ericson 5.1.9); returns the squared distance.
float segmentSegment(const btVector3& p1, const btVector3& q1, const btVector3& p2, const btVector3& q2, float& s, float& t,
                     btVector3& c1, btVector3& c2) {
    btVector3 d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2;
    float a = d1.dot(d1), e = d2.dot(d2), f = d2.dot(r);
    if (a <= 1e-12f && e <= 1e-12f) { s = t = 0; c1 = p1; c2 = p2; return (c1 - c2).length2(); }
    if (a <= 1e-12f) { s = 0; t = clampf(f / e, 0, 1); }
    else {
        float c = d1.dot(r);
        if (e <= 1e-12f) { t = 0; s = clampf(-c / a, 0, 1); }
        else {
            float b = d1.dot(d2), denom = a * e - b * b;
            s = denom != 0 ? clampf((b * f - c * e) / denom, 0, 1) : 0;
            t = (b * s + f) / e;
            if (t < 0) { t = 0; s = clampf(-c / a, 0, 1); }
            else if (t > 1) { t = 1; s = clampf((b - c) / a, 0, 1); }
        }
    }
    c1 = p1 + d1 * s; c2 = p2 + d2 * t;
    return (c1 - c2).length2();
}

} // namespace

float segmentTriangle(const btVector3& p0, const btVector3& p1, const btVector3& a, const btVector3& b, const btVector3& c,
                      float& onSegment, btVector3& onTriangle, bool& interior) {
    // A segment through the triangle: distance 0 at the crossing.
    btVector3 n = (b - a).cross(c - a);
    if (n.length2() > 1e-20f) {
        float s0 = n.dot(p0 - a), s1 = n.dot(p1 - a);
        if ((s0 <= 0 && s1 >= 0) || (s0 >= 0 && s1 <= 0)) {
            float t = s0 == s1 ? 0.f : s0 / (s0 - s1);
            btVector3 x = p0 + (p1 - p0) * t;
            bool inside = false;
            btVector3 q = pointTriangle(x, a, b, c, inside);
            if (inside && (q - x).length2() < 1e-12f) { onSegment = t; onTriangle = q; interior = true; return 0.f; }
        }
    }
    float best = BT_LARGE_FLOAT;
    auto consider = [&](float d, float s, const btVector3& q, bool in) { if (d < best) { best = d; onSegment = s; onTriangle = q; interior = in; } };
    bool in = false;
    btVector3 q = pointTriangle(p0, a, b, c, in); consider((q - p0).length2(), 0, q, in);
    q = pointTriangle(p1, a, b, c, in); consider((q - p1).length2(), 1, q, in);
    const btVector3* corners[3] = {&a, &b, &c};
    for (int e = 0; e < 3; ++e) {
        float s, t; btVector3 c1, c2;
        float d = segmentSegment(p0, p1, *corners[e], *corners[(e + 1) % 3], s, t, c1, c2);
        consider(d, s, c2, false);
    }
    return best;
}

std::pair<float,float> passiveMoment(const Passive& p, float theta, float rest) {
    float moment = -p.stiffness * (theta - rest), stiffness = p.stiffness;
    if (theta < p.softLow) {
        float scale = p.endLow / (std::exp(.1f * p.rateLow) - 1.f), e = std::exp(std::min(30.f, p.rateLow * (p.softLow - theta)));
        moment += scale * (e - 1.f); stiffness += scale * p.rateLow * e;
    }
    if (theta > p.softHigh) {
        float scale = p.endHigh / (std::exp(.1f * p.rateHigh) - 1.f), e = std::exp(std::min(30.f, p.rateHigh * (theta - p.softHigh)));
        moment -= scale * (e - 1.f); stiffness += scale * p.rateHigh * e;
    }
    return {moment, stiffness};
}

std::pair<float,float> Solver::jointAngles(const Segment& s, const btQuaternion& rel) {
    if (s.spread.length2() > .5f) {
        btQuaternion swing; float twist;
        swingTwist(rel, s.along, swing, twist);
        btVector3 r = rotationVector(swing);
        return {s.bindFlex + r.dot(s.flex), r.dot(s.spread)};
    }
    return {s.bindFlex + rotationVector(rel).dot(s.flex), 0.f};
}

Solver::Solver(const Hand& hand) : hand_(hand) {
    bodies_.resize(hand_.segments.size());
    candidates_.resize(hand_.segments.size());
    subtree_.resize(hand_.segments.size());
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        bodies_[k].com = s.joint0 + s.along * (s.length * .5f);
        // The segment and every segment below it (parents come first in the list).
        subtree_[k].push_back(k);
        for (size_t j = k + 1; j < bodies_.size(); ++j)
            for (int p = hand_.segments[j].parent; p >= 0; p = hand_.segments[size_t(p)].parent)
                if (size_t(p) == k) { subtree_[k].push_back(j); break; }
    }
    // The palm box meets only segments clear of it at the bind pose (as finger pairs touching at the bind pose
    // never meet): a thumb lying beside the palm is not pushed by it.
    palmTests_.assign(bodies_.size(), 0);
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        const auto& box = hand_.palm;
        if (s.link == 0 || box.half.length2() <= 0) continue;
        bool clear = true;
        for (int i = 0; i <= 4 && clear; ++i) {
            const float f = float(i) / 4.f;
            btVector3 x = s.joint0 + s.along * (s.capsule.start + (s.capsule.end - s.capsule.start) * f) - box.centre;
            btVector3 q(x.dot(box.axes[0]), x.dot(box.axes[1]), x.dot(box.axes[2]));
            btVector3 c(clampf(q.x(), -box.half.x(), box.half.x()), clampf(q.y(), -box.half.y(), box.half.y()), clampf(q.z(), -box.half.z(), box.half.z()));
            const float r = (s.capsule.r0 + (s.capsule.r1 - s.capsule.r0) * f) * 1.1f;
            if ((q - c).length() < r) clear = false;
        }
        palmTests_[k] = clear ? 1 : 0;
    }
    for (size_t k = 0; k < bodies_.size(); ++k)
        for (size_t j = 0; j < bodies_.size(); ++j) {
            const auto& a = hand_.segments[k];
            const auto& b = hand_.segments[j];
            if (a.finger != 0 || b.finger == 0 || a.link == 0 || b.link == 0) continue;
            float s, t; btVector3 c1, c2;
            float d = std::sqrt(segmentSegment(a.joint0 + a.along * a.capsule.start, a.joint0 + a.along * a.capsule.end,
                                               b.joint0 + b.along * b.capsule.start, b.joint0 + b.along * b.capsule.end, s, t, c1, c2));
            if (d > (std::max(a.capsule.r0, a.capsule.r1) + std::max(b.capsule.r0, b.capsule.r1)) * 1.1f) selfPairs_.emplace_back(k, j);
        }
}

float Solver::subtreeInertia(size_t k, const btVector3& n, const btVector3& p) const {
    float total = 0;
    for (size_t i : subtree_[k]) {
        const auto& b = bodies_[i];
        btVector3 local = quatRotate(b.q.inverse(), n);
        float a = local.dot(hand_.segments[i].along);
        total += b.transverse + (b.axial - b.transverse) * a * a + b.mass * (b.x - p).cross(n).length2();
    }
    return std::max(1e-12f, total);
}

void Solver::spinSubtree(size_t k, const btVector3& n, const btVector3& p, float dw) {
    for (size_t i : subtree_[k]) {
        auto& b = bodies_[i];
        b.w += n * dw;
        b.v += n.cross(b.x - p) * dw;
    }
}

void Solver::reset() { started_ = false; pairs_.clear(); }

btVector3 Solver::handPoint(const btVector3& rest) const { return handX_ + rotate(handQ_, (rest - hand_.handRest) * unit_); }

btVector3 Solver::worldPoint(size_t k, const btVector3& rest) const {
    const auto& b = bodies_[k];
    return b.x + rotate(b.q, (rest - b.com) * unit_);
}

btQuaternion Solver::parentRotation(size_t k) const {
    int p = hand_.segments[k].parent;
    return p < 0 ? handQ_ : bodies_[size_t(p)].q;
}

btQuaternion Solver::relative(size_t k) const { return (parentRotation(k).inverse() * bodies_[k].q).normalized(); }

btTransform Solver::worldFrame(size_t k) const { return btTransform(bodies_[k].q, worldPoint(k, hand_.segments[k].joint0)); }

std::pair<float,float> Solver::angles(size_t k) const { return jointAngles(hand_.segments[k], relative(k)); }

btVector3 Solver::invInertiaMul(size_t k, const btVector3& v) const {
    const auto& b = bodies_[k];
    const btVector3& axis = hand_.segments[k].along;
    btVector3 local = rotate(b.q.inverse(), v);
    float a = local.dot(axis);
    btVector3 out = local / std::max(1e-12f, b.transverse) + axis * (a / std::max(1e-12f, b.axial) - a / std::max(1e-12f, b.transverse));
    return rotate(b.q, out);
}

float Solver::invInertiaAlong(size_t k, const btVector3& axis) const { return axis.dot(invInertiaMul(k, axis)); }

float Solver::invMassAt(size_t k, const btVector3& point, const btVector3& n) const {
    const auto& b = bodies_[k];
    btVector3 rn = (point - b.x).cross(n);
    return 1.f / std::max(1e-9f, b.mass) + rn.dot(invInertiaMul(k, rn));
}

void Solver::applyAngular(size_t k, const btVector3& rotation) { bodies_[k].q = integrate(bodies_[k].q, rotation); }

// A positional impulse (kg m) at a point of body k: it moves the centre and turns the body (XPBD).
void Solver::applyPositional(size_t k, const btVector3& point, const btVector3& impulse) {
    auto& b = bodies_[k];
    btVector3 r = point - b.x;
    b.x += impulse / std::max(1e-9f, b.mass);
    applyAngular(k, invInertiaMul(k, r.cross(impulse)));
}

void Solver::place(const HandInput& in) {
    handQ_ = handQPrev_ = handQPrevSub_ = in.rotation;
    handX_ = handXPrev_ = in.position;
    // Start in the relaxed curl (no gravity, wrist as given), each segment turned from its bind about its own axis.
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        // From the pose drawn now (or the bind): a finger drawn outside a surface starts outside it.
        btQuaternion relative = k < in.initial.size() ? in.initial[k] : btQuaternion::getIdentity();
        bodies_[k].q = (parentRotation(k) * relative).normalized();
        btVector3 joint = s.parent < 0 ? handPoint(s.joint0) : worldPoint(size_t(s.parent), s.joint0);
        bodies_[k].x = joint + rotate(bodies_[k].q, (bodies_[k].com - s.joint0) * unit_);
        bodies_[k].v.setZero(); bodies_[k].w.setZero();
        bodies_[k].xPrev = bodies_[k].x; bodies_[k].qPrev = bodies_[k].q;
    }
    pairs_.clear();
    still_ = 0;
    started_ = true;
}

void Solver::solveJoints() {
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        const int p = s.parent;
        // Ball: the joint point of the segment on the joint point of its parent.
        btVector3 child = worldPoint(k, s.joint0), parent = p < 0 ? handPoint(s.joint0) : worldPoint(size_t(p), s.joint0);
        btVector3 d = parent - child;
        float c = d.length();
        if (c > 1e-9f) {
            btVector3 n = d / c;
            float wc = invMassAt(k, child, n), wp = p < 0 ? 0.f : invMassAt(size_t(p), parent, n);
            float lambda = c / (wc + wp);
            applyPositional(k, child, n * lambda);
            if (p >= 0) applyPositional(size_t(p), parent, -n * lambda);
        }
        // Angular: hinges keep their flexion axis on the parent's; two-axis joints keep no twist.
        btQuaternion pq = parentRotation(k);
        btVector3 correction;
        if (s.spread.length2() > .5f) {
            btQuaternion swing; float twist;
            swingTwist(pq.inverse() * bodies_[k].q, s.along, swing, twist);
            correction = rotate(bodies_[k].q, s.along) * -twist;
        } else {
            btVector3 a = rotate(bodies_[k].q, s.flex), b = rotate(pq, s.flex);
            correction = a.cross(b);
            float sine = correction.length();
            if (sine > 1e-9f) correction *= std::asin(std::min(1.f, sine)) / sine;
        }
        float angle = correction.length();
        if (angle > 1e-7f) {
            btVector3 n = correction / angle;
            float wc = invInertiaAlong(k, n), wp = p < 0 ? 0.f : invInertiaAlong(size_t(p), n);
            float lambda = angle / (wc + wp);
            applyAngular(k, invInertiaMul(k, n) * lambda);
            if (p >= 0) applyAngular(size_t(p), invInertiaMul(size_t(p), n) * -lambda);
        }
    }
}

void Solver::solveLimits() {
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        const int p = s.parent;
        auto [flexion, spread] = angles(k);
        btQuaternion pq = parentRotation(k);
        auto push = [&](const btVector3& axisRest, float excess) {
            btVector3 n = rotate(pq, axisRest);
            float wc = invInertiaAlong(k, n), wp = p < 0 ? 0.f : invInertiaAlong(size_t(p), n);
            float lambda = excess / (wc + wp);
            applyAngular(k, invInertiaMul(k, n) * lambda);
            if (p >= 0) applyAngular(size_t(p), invInertiaMul(size_t(p), n) * -lambda);
        };
        if (flexion < s.flexion.hardLow) push(s.flex, s.flexion.hardLow - flexion);
        else if (flexion > s.flexion.hardHigh) push(s.flex, s.flexion.hardHigh - flexion);
        if (s.spread.length2() > .5f) {
            // The collateral ligaments tighten as the MCP flexes: less spread (an estimate).
            float narrow = 1.f - .6f * clampf(flexion / SIMD_HALF_PI, 0, 1);
            float lo = s.abduction.hardLow * narrow, hi = s.abduction.hardHigh * narrow;
            if (spread < lo) push(s.spread, lo - spread);
            else if (spread > hi) push(s.spread, hi - spread);
        }
    }
}

void Solver::solveContacts(const SurfaceSet& set, float h) {
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        for (uint32_t index : candidates_[k]) {
            const Surface& t = set.triangles[index];
            btVector3 p0 = worldPoint(k, s.joint0 + s.along * s.capsule.start), p1 = worldPoint(k, s.joint0 + s.along * s.capsule.end);
            float along = 0; btVector3 onTriangle; bool interior = false;
            float d = std::sqrt(segmentTriangle(p0, p1, t.a, t.b, t.c, along, onTriangle, interior));
            float radius = (s.capsule.r0 + (s.capsule.r1 - s.capsule.r0) * along) * unit_;
            const uint64_t key = t.key * 31u + uint64_t(k);
            auto found = pairs_.find(key);
            if (d > radius + Margin) {
                if (found != pairs_.end()) pairs_.erase(found);   // apart again: watched afresh
                continue;
            }
            btVector3 axisPoint = p0 + (p1 - p0) * along;
            float front = (axisPoint - onTriangle).dot(t.normal);
            if (found == pairs_.end()) {
                // First seen: in front of the surface (an ordinary contact), behind it by little (pushed out
                // slowly), or deep inside (ignored until the two separate: the hand's hull may not match the
                // drawn hand, and a finger inside a mesh must not jump out through it).
                Pair pair;
                const bool behind = interior && front < 0;
                pair.inside = behind && radius - front > PadAllowance + ShallowInside;
                pair.pushOut = behind && !pair.inside;
                found = pairs_.emplace(key, pair).first;
            }
            Pair& pair = found->second;
            pair.seen = frame_;
            if (pair.inside) { stats_.ignoredInside++; continue; }
            if (pair.pushOut && front >= 0) pair.pushOut = false;
            btVector3 n; float signedDistance;
            if (interior) { n = t.normal; signedDistance = front; }
            else if (d > 1e-9f) { n = (axisPoint - onTriangle) / d; signedDistance = d; }
            else { n = t.normal; signedDistance = 0; }
            btVector3 padWorld = rotate(bodies_[k].q, s.pad);
            float allowance = BackAllowance + (PadAllowance - BackAllowance) * clampf(-padWorld.dot(n), 0, 1);
            float c = signedDistance - radius + allowance;
            if (c >= 0) continue;
            btVector3 point = axisPoint - n * radius;
            float depth = -c;
            if (pair.pushOut) depth = std::min(depth, PushOutSpeed * h);
            // Where the contact point was at the start of this substep, for static friction.
            const auto& b = bodies_[k];
            btVector3 previous = b.xPrev + rotate(b.qPrev * b.q.inverse(), point - b.x);
            applyPositional(k, point, n * (depth / invMassAt(k, point, n)));
            btVector3 slide = point - previous;
            slide -= n * slide.dot(n);
            float slideLength = slide.length();
            if (slideLength > 1e-9f && slideLength < StaticFriction * depth) {
                btVector3 dir = -slide / slideLength;
                applyPositional(k, point, dir * (slideLength / invMassAt(k, point, dir)));
            }
            contacts_.push_back({int(k), point, n, depth, t.key});
        }
    }
    // Finger on palm (the middle and distal segments against the palm box) and finger on finger (segments of
    // different fingers; they may lie a little into each other, as fingers at rest touch).
    const auto& box = hand_.palm;
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        if (s.link == 0 || !palmTests_[k]) continue;
        btVector3 p0 = worldPoint(k, s.joint0 + s.along * s.capsule.start), p1 = worldPoint(k, s.joint0 + s.along * s.capsule.end);
        if (box.half.length2() > 0) {
            for (int i = 0; i <= 4; ++i) {
                const float f = float(i) / 4.f;
                btVector3 x = p0 + (p1 - p0) * f;
                float r = (s.capsule.r0 + (s.capsule.r1 - s.capsule.r0) * f) * unit_;
                btVector3 local = rotate(handQ_.inverse(), x - handX_) / unit_ + hand_.handRest - box.centre;
                btVector3 q(local.dot(box.axes[0]), local.dot(box.axes[1]), local.dot(box.axes[2]));
                btVector3 out(std::fabs(q.x()) - box.half.x(), std::fabs(q.y()) - box.half.y(), std::fabs(q.z()) - box.half.z());
                float distance; btVector3 nLocal(0, 0, 0);
                if (out.x() > 0 || out.y() > 0 || out.z() > 0) {
                    btVector3 clamped(clampf(q.x(), -box.half.x(), box.half.x()), clampf(q.y(), -box.half.y(), box.half.y()), clampf(q.z(), -box.half.z(), box.half.z()));
                    btVector3 diff = q - clamped;
                    distance = diff.length() * unit_;
                    if (diff.length2() > 1e-12f) nLocal = diff.normalized();
                } else {
                    // Inside the box: out of its palm's side (the box's nearest face changed from one frame to the
                    // next for a thumb beside the palm, which then never came to rest, run 3).
                    distance = out.z() * unit_;
                    nLocal = btVector3(0, 0, 1);
                }
                // Only the palm's side pushes: fingers curl onto the palm, and the box's other faces stand for
                // nothing a finger meets.
                if (nLocal.z() < .7f) continue;
                if (nLocal.length2() < .5f || distance > r) continue;
                btVector3 n = rotate(handQ_, box.axes[0] * nLocal.x() + box.axes[1] * nLocal.y() + box.axes[2] * nLocal.z());
                btVector3 point = x - n * r;
                applyPositional(k, point, n * ((r - distance) / invMassAt(k, point, n)));
            }
        }
    }
    for (auto [k, j] : selfPairs_) {
        const auto& s = hand_.segments[k];
        btVector3 p0 = worldPoint(k, s.joint0 + s.along * s.capsule.start), p1 = worldPoint(k, s.joint0 + s.along * s.capsule.end);
        {
            const auto& o = hand_.segments[j];
            btVector3 q0 = worldPoint(j, o.joint0 + o.along * o.capsule.start), q1 = worldPoint(j, o.joint0 + o.along * o.capsule.end);
            float a, b; btVector3 c1, c2;
            float d = std::sqrt(segmentSegment(p0, p1, q0, q1, a, b, c1, c2));
            float r = ((s.capsule.r0 + (s.capsule.r1 - s.capsule.r0) * a) + (o.capsule.r0 + (o.capsule.r1 - o.capsule.r0) * b)) * unit_ * FingerOverlap;
            if (d >= r || d < 1e-9f) continue;
            btVector3 n = (c1 - c2) / d;
            float lambda = (r - d) / (invMassAt(k, c1, n) + invMassAt(j, c2, n));
            applyPositional(k, c1, n * lambda);
            applyPositional(j, c2, -n * lambda);
        }
    }
}

void Solver::passiveImpulses(const HandInput& in, float h, float scale) {
    // The hand's own spin this substep (kinematic): the joints damp motion relative to it.
    btQuaternion dq = handQ_ * handQPrevSub_.inverse();
    btVector3 handSpin(dq.x(), dq.y(), dq.z());
    if (dq.w() < 0) handSpin = -handSpin;
    handSpin *= 2.f / h;
    const bool held = in.targets.size() == bodies_.size() && in.holdStiffness > 0;
    std::vector<std::pair<float,float>> angle(bodies_.size());
    std::vector<float> rest(bodies_.size());
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        angle[k] = angles(k);
        rest[k] = clampf(s.flexion.rest + s.flexion.tenodesis * in.wristExtension, s.flexion.softLow, s.flexion.softHigh);
    }
    // One degree of freedom, implicit in its spring and damper: the segment and those below it turn about the
    // joint's axis (through the joint) as one rigid piece, the parent held, which is how the joint's own
    // coordinate moves (the off-diagonal inertia between joints is left out). Internal moments make no
    // generalised force on the joints above, so nothing is applied to the parent.
    // Gravity is a moment about each joint: the weight of the segment and those below it, explicit (it changes
    // slowly with the angle) beside the implicit spring and damper, so a joint rests where its tissue holds the
    // weight it carries.
    auto impulse = [&](size_t k, const btVector3& axisRest, float moment, float stiffness, float zeta) {
        const int p = hand_.segments[k].parent;
        btVector3 n = rotate(parentRotation(k), axisRest);
        btVector3 joint = worldPoint(k, hand_.segments[k].joint0);
        for (size_t i : subtree_[k]) moment += (bodies_[i].x - joint).cross(in.gravity * bodies_[i].mass).dot(n);
        float inertia = subtreeInertia(k, n, joint);
        btVector3 parentSpin = p < 0 ? handSpin : bodies_[size_t(p)].w;
        float relative = (bodies_[k].w - parentSpin).dot(n);
        float damping = 2.f * zeta * std::sqrt(std::max(0.f, stiffness) * inertia);
        float after = (inertia * relative + h * moment) / (inertia + h * damping + h * h * std::max(0.f, stiffness));
        spinSubtree(k, n, joint, after - relative);
    };
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        if (held) {
            float stiff = in.holdStiffness * scale;
            impulse(k, s.flex, -stiff * (angle[k].first - in.targets[k].first), stiff, 1.f);
            if (s.spread.length2() > .5f) impulse(k, s.spread, -stiff * (angle[k].second - in.targets[k].second), stiff, 1.f);
            continue;
        }
        // One-joint tissue (less the share that acts through a coupling element).
        Passive own = s.flexion;
        own.stiffness *= s.joint == JointKind::Pip ? 1.f - McpPipShare : s.joint == JointKind::Dip ? 1.f - PipDipShare : 1.f;
        auto [m, kk] = passiveMoment(own, angle[k].first, rest[k]);
        float moment = m * scale, stiffness = kk * scale;
        // Coupling elements, from the lower joint they cross ...
        if (s.joint == JointKind::Pip && s.parent >= 0) {
            size_t mcp = size_t(s.parent);
            float kx = McpPipShare * s.flexion.stiffness * scale;
            moment -= kx * ((angle[k].first - rest[k]) + McpPipRatio * (angle[mcp].first - rest[mcp]));
            stiffness += kx;
        }
        if (s.joint == JointKind::Dip && s.parent >= 0) {
            size_t pip = size_t(s.parent);
            float ko = PipDipShare * s.flexion.stiffness * scale;
            moment -= ko * ((angle[k].first - rest[k]) - PipDipRatio * (angle[pip].first - rest[pip]));
            stiffness += ko;
        }
        // ... and from the upper one (each element is the gradient of one potential).
        for (size_t c = 0; c < bodies_.size(); ++c) {
            const auto& child = hand_.segments[c];
            if (child.parent != int(k)) continue;
            if (child.joint == JointKind::Pip && s.joint == JointKind::Mcp) {
                float kx = McpPipShare * child.flexion.stiffness * scale;
                moment -= McpPipRatio * kx * ((angle[c].first - rest[c]) + McpPipRatio * (angle[k].first - rest[k]));
                stiffness += McpPipRatio * McpPipRatio * kx;
            }
            if (child.joint == JointKind::Dip && s.joint == JointKind::Pip) {
                float ko = PipDipShare * child.flexion.stiffness * scale;
                moment += PipDipRatio * ko * ((angle[c].first - rest[c]) - PipDipRatio * (angle[k].first - rest[k]));
                stiffness += PipDipRatio * PipDipRatio * ko;
            }
        }
        impulse(k, s.flex, moment, stiffness, s.flexion.zeta);
        if (s.spread.length2() > .5f) {
            Passive a = s.abduction;
            float narrow = 1.f - .6f * clampf(angle[k].first / SIMD_HALF_PI, 0, 1);
            a.softLow *= narrow; a.softHigh *= narrow;
            auto [ma, ka] = passiveMoment(a, angle[k].second, a.rest);
            impulse(k, s.spread, ma * scale, ka * scale, a.zeta);
        }
    }
    for (auto& b : bodies_) { float l = b.w.length(); if (l > MaxSpin) b.w *= MaxSpin / l; }
}

void Solver::substep(const HandInput& in, const SurfaceSet& set, float h, float blend, float scale) {
    handQPrevSub_ = handQ_;
    handQ_ = handQPrev_.slerp(in.rotation, blend).normalized();
    handX_ = handXPrev_.lerp(in.position, blend);
    // (Gravity acts through the joints, in passiveImpulses: as a velocity of each segment it was shared between
    // neighbouring segments by mass in the joints' projection while the moments were solved joint by joint, and the
    // light end segments never came to rest, 0.5 degrees a frame under the game's gravity.)
    for (auto& b : bodies_) {
        b.xPrev = b.x; b.qPrev = b.q;
        b.x += b.v * h;
        b.q = integrate(b.q, b.w * h);
    }
    // Two passes, each ending with the contacts: what is drawn never enters a surface, and the chain stays tight.
    for (int pass = 0; pass < 2; ++pass) {
        solveJoints();
        solveLimits();
        contacts_.clear();
        solveContacts(set, h);
    }
    for (auto& b : bodies_) {
        b.v = (b.x - b.xPrev) / h;
        btQuaternion dq = b.q * b.qPrev.inverse();
        btVector3 w(dq.x(), dq.y(), dq.z());
        if (dq.w() < 0) w = -w;
        b.w = w * (2.f / h);
    }
    // Contacts take the velocity into them and, by dynamic friction, some of the sliding.
    for (const auto& c : contacts_) {
        const size_t k = size_t(c.segment);
        auto& b = bodies_[k];
        btVector3 r = c.point - b.x;
        btVector3 v = b.v + b.w.cross(r);
        float vn = v.dot(c.normal);
        btVector3 dv(0, 0, 0);
        if (vn < 0) dv -= c.normal * vn;
        btVector3 vt = v - c.normal * vn;
        float vtl = vt.length();
        if (vtl > 1e-9f) dv -= vt / vtl * std::min(vtl, DynamicFriction * c.depth / h);
        float dl = dv.length();
        if (dl > 1e-12f) {
            btVector3 n = dv / dl;
            btVector3 impulse = n * (dl / invMassAt(k, c.point, n));
            b.v += impulse / std::max(1e-9f, b.mass);
            b.w += invInertiaMul(k, r.cross(impulse));
        }
    }
    passiveImpulses(in, h, scale);
}

void Solver::step(const HandInput& in, const SurfaceSet& set, double dt) {
    auto started = std::chrono::steady_clock::now();
    stats_ = {};
    frame_++;
    dt = std::clamp(dt, 0.0, .1);
    // Masses and inertias follow the hand's size (the instance's scale): a new scale starts over.
    if (std::fabs(in.unit - unit_) > 1e-4f * std::max(1e-4f, unit_)) started_ = false;
    if (!started_ || in.teleport) {
        unit_ = in.unit;
        const float length = std::max(1e-4f, hand_.handLength * unit_);
        const float ratio = length / ReferenceHandLength;
        for (size_t k = 0; k < bodies_.size(); ++k) {
            const auto& s = hand_.segments[k];
            auto& b = bodies_[k];
            b.mass = std::max(1e-5f, s.massRef * ratio * ratio * ratio);
            const float r = (s.capsule.r0 + s.capsule.r1) * .5f * unit_, l = s.length * unit_;
            b.axial = std::max(1e-10f, b.mass * r * r * .5f);
            b.transverse = std::max(1e-10f, b.mass * (3 * r * r + l * l) / 12.f);
        }
        place(in);
    }
    if (dt <= 0) return;
    // Sleep: for half a second the hand within 0.5 mm and 0.36 degrees of where its stillness began, its surroundings
    // unchanged and the fingers settled. (Measured from the start of the stillness, not frame to frame, so a hand the
    // game holds still to within its rounding sleeps, and a slow drift still wakes it.)
    const bool handNear = (in.position - stillX_).length() < 5e-4f && std::fabs(in.rotation.dot(stillQ_)) > .999995f;
    // Settled: the segments slow, or no joint's angle moved more than 0.06 degrees since the last frame (a thumb held
    // between a finger and its springs trembled below a tenth of a degree a frame and never counted as slow, run 5;
    // what is drawn changes only from 0.05 degrees).
    bool settled = true;
    for (const auto& b : bodies_) if (b.v.length() > .002f || b.w.length() > .05f) { settled = false; break; }
    {
        bool steady = lastAngles_.size() == bodies_.size();
        for (size_t k = 0; k < bodies_.size(); ++k) {
            auto a = angles(k);
            if (steady && (std::fabs(a.first - lastAngles_[k].first) > .001f || std::fabs(a.second - lastAngles_[k].second) > .001f)) steady = false;
            if (lastAngles_.size() == bodies_.size()) lastAngles_[k] = a;
        }
        if (lastAngles_.size() != bodies_.size()) { lastAngles_.resize(bodies_.size()); for (size_t k = 0; k < bodies_.size(); ++k) lastAngles_[k] = angles(k); }
        settled = settled || steady;
    }
    if (handNear && settled && set.revision == sceneRevision_) still_ += dt;
    else { still_ = 0; stillX_ = in.position; stillQ_ = in.rotation; }
    sceneRevision_ = set.revision;
    if (still_ > SleepAfter) { stats_.sleeping = true; return; }
    const float size = hand_.handLength * unit_ / ReferenceHandLength;
    const float scale = size * size * size * size * std::max(0.f, in.stiffnessScale);
    // Candidate surfaces per segment for this frame: the capsule's box now and where the hand takes it, grown by
    // its radius, the margin and the way it may travel.
    handQPrev_ = handQ_; handXPrev_ = handX_;
    const btQuaternion handTurn = (in.rotation * handQ_.inverse()).normalized();
    unsigned candidateCount = 0;
    // The set's triangles near any finger, once (each segment then searches those only): every finger's capsule now
    // and where the hand takes it, grown by the most a segment's box grows below.
    {
        btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo;
        float grow = 0;
        for (size_t k = 0; k < bodies_.size(); ++k) {
            const auto& s = hand_.segments[k];
            btVector3 a = worldPoint(k, s.joint0 + s.along * s.capsule.start), b = worldPoint(k, s.joint0 + s.along * s.capsule.end);
            for (const btVector3& p : {a, b, in.position + rotate(handTurn, a - handX_), in.position + rotate(handTurn, b - handX_)}) { lo.setMin(p); hi.setMax(p); }
            grow = std::max(grow, std::max(s.capsule.r0, s.capsule.r1) * unit_ + Margin + std::min(.03f, float(dt) * (bodies_[k].v.length() + .1f)));
        }
        lo -= btVector3(grow, grow, grow); hi += btVector3(grow, grow, grow);
        nearFingers_.clear();
        for (uint32_t i = 0; i < set.triangles.size(); ++i) {
            const auto& t = set.triangles[i];
            btVector3 tlo = t.a, thi = t.a;
            tlo.setMin(t.b); tlo.setMin(t.c); thi.setMax(t.b); thi.setMax(t.c);
            if (tlo.x() > hi.x() || thi.x() < lo.x() || tlo.y() > hi.y() || thi.y() < lo.y() || tlo.z() > hi.z() || thi.z() < lo.z()) continue;
            nearFingers_.push_back(i);
        }
    }
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        auto& list = candidates_[k];
        list.clear();
        btVector3 a = worldPoint(k, s.joint0 + s.along * s.capsule.start), b = worldPoint(k, s.joint0 + s.along * s.capsule.end);
        btVector3 a2 = in.position + rotate(handTurn, a - handX_), b2 = in.position + rotate(handTurn, b - handX_);
        btVector3 lo = a, hi = a;
        for (const auto* p : {&b, &a2, &b2}) { lo.setMin(*p); hi.setMax(*p); }
        // (The hand's own motion is in a2 and b2; a finger's swing within one frame is capped at 3 cm: at 10 frames a
        // second a growth of dt times 1 m/s took 10 cm of a body's triangles in every direction.)
        float grow = std::max(s.capsule.r0, s.capsule.r1) * unit_ + Margin + std::min(.03f, float(dt) * (bodies_[k].v.length() + .1f));
        lo -= btVector3(grow, grow, grow); hi += btVector3(grow, grow, grow);
        const btVector3 middle = (a + b) * .5f;
        nearness_.clear();
        for (uint32_t i : nearFingers_) {
            const auto& t = set.triangles[i];
            btVector3 tlo = t.a, thi = t.a;
            tlo.setMin(t.b); tlo.setMin(t.c); thi.setMax(t.b); thi.setMax(t.c);
            if (tlo.x() > hi.x() || thi.x() < lo.x() || tlo.y() > hi.y() || thi.y() < lo.y() || tlo.z() > hi.z() || thi.z() < lo.z()) continue;
            // How far the segment's middle is from the triangle's box: a large triangle near it counts as near.
            btVector3 q = middle; q.setMax(tlo); q.setMin(thi);
            nearness_.push_back({(q - middle).length2(), i});
        }
        // The nearest MaxCandidates only: a hand in a dense mesh (another character in a pile, PoC run 2: 9,000-27,000
        // candidates a hand, 20-50 ms a step) tests what it can reach first.
        if (nearness_.size() > MaxCandidates)
            std::nth_element(nearness_.begin(), nearness_.begin() + std::ptrdiff_t(MaxCandidates), nearness_.end());
        const size_t keep = std::min(nearness_.size(), MaxCandidates);
        for (size_t j = 0; j < keep; ++j) list.push_back(nearness_[j].second);
        candidateCount += unsigned(list.size());
    }
    stats_.candidates = candidateCount;
    // At least 240 substeps a second, at most 16 a frame; a slow frame (under 30 a second) takes 8, so that a slow
    // frame does not make the next one slower still.
    const int count = std::clamp(int(std::ceil(dt / MaxSubstep)), 1, dt > 1. / 30. ? MaxSubsteps / 2 : MaxSubsteps);
    const float h = float(dt) / float(count);
    for (int i = 1; i <= count; ++i) substep(in, set, h, float(i) / float(count), scale);
    stats_.substeps = unsigned(count);
    stats_.contacts = unsigned(contacts_.size());
    for (auto it = pairs_.begin(); it != pairs_.end();) { if (frame_ - it->second.seen > 120) it = pairs_.erase(it); else ++it; }
    stats_.ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
}

double Solver::energy(const HandInput& in) const {
    double e = 0;
    const float size = hand_.handLength * unit_ / ReferenceHandLength;
    const float scale = size * size * size * size * std::max(0.f, in.stiffnessScale);
    std::vector<std::pair<float,float>> angle(bodies_.size());
    std::vector<float> rest(bodies_.size());
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& s = hand_.segments[k];
        angle[k] = angles(k);
        rest[k] = clampf(s.flexion.rest + s.flexion.tenodesis * in.wristExtension, s.flexion.softLow, s.flexion.softHigh);
    }
    auto elastic = [&](const Passive& p, float theta, float r) {
        const int steps = 128;
        double integral = 0;
        for (int i = 0; i < steps; ++i) {
            float th = r + (theta - r) * (float(i) + .5f) / steps;
            integral -= passiveMoment(p, th, r).first * (theta - r) / steps;
        }
        return integral;
    };
    for (size_t k = 0; k < bodies_.size(); ++k) {
        const auto& b = bodies_[k];
        const auto& s = hand_.segments[k];
        e += .5 * b.mass * b.v.length2();
        btVector3 local = rotate(b.q.inverse(), b.w);
        float wa = local.dot(s.along);
        e += .5 * (b.axial * wa * wa + b.transverse * (local.length2() - wa * wa));
        e -= b.mass * in.gravity.dot(b.x);
        Passive own = s.flexion;
        own.stiffness *= s.joint == JointKind::Pip ? 1.f - McpPipShare : s.joint == JointKind::Dip ? 1.f - PipDipShare : 1.f;
        e += elastic(own, angle[k].first, rest[k]) * scale;
        if (s.spread.length2() > .5f) e += elastic(s.abduction, angle[k].second, s.abduction.rest) * scale;
        if (s.joint == JointKind::Pip && s.parent >= 0) {
            size_t mcp = size_t(s.parent);
            float x = (angle[k].first - rest[k]) + McpPipRatio * (angle[mcp].first - rest[mcp]);
            e += .5 * McpPipShare * s.flexion.stiffness * scale * x * x;
        }
        if (s.joint == JointKind::Dip && s.parent >= 0) {
            size_t pip = size_t(s.parent);
            float x = (angle[k].first - rest[k]) - PipDipRatio * (angle[pip].first - rest[pip]);
            e += .5 * PipDipShare * s.flexion.stiffness * scale * x * x;
        }
    }
    return e;
}

} // namespace mmd::hands
