#pragma once
// The solver and its data (no game or runtime types: the tests build it alone).
// Physical fingers (P1 of docs/handover/physical-fingers-plan.md in the RTX package's repository).
//
// Each hand of a Model Hotloader character is a set of one-way chains: rigid phalanges joined by
// anatomical joints, carried by the hand, which is kinematic (the ragdoll's own hand body moves it).
// They hang, swing and settle under gravity and the hand's motion, and rest on the triangles drawn
// near them, but push nothing: the game's physics never sees them.
//
// Integration: substepped XPBD in maximal coordinates (Macklin, Mueller & Chentanez 2016; "Small steps"
// Macklin et al. 2019; rigid bodies and joints after Mueller et al. 2020), one constraint iteration per
// substep. The joints' passive moments (relaxed tissue, no muscle activity) are applied as implicit
// angular impulses per degree of freedom, in turn, along each angle's own axis (the Dynamic Ragdoll
// Collision Joint's rule, ADR 0304: elastic elements only, so the hand can never make energy).
//
// Spaces and units:
// - Rest space: the PMX's rest pose converted to Source-oriented axes (toSource, a reflection of MMD's
//   axes) in PMX units. Every PMX bone's rest orientation is the identity, so a segment's rest frame is its
//   joint position with the rest axes. All geometry is converted before any cross product.
// - World: Source world axes in metres. A hand's world frame maps rest points p near the hand to
//   position + rotation * (p - handRest) * unit (unit: metres per PMX unit, the instance's scale).
// - Angles in radians, masses in kilograms, moments in N m.
#include <LinearMath/btQuaternion.h>
#include <LinearMath/btTransform.h>
#include <LinearMath/btVector3.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace mmd::hands {

constexpr int Fingers = 5;          // 0 thumb, 1 index, 2 middle, 3 ring, 4 little
constexpr int Links = 3;            // thumb: metacarpal, proximal, distal; others: proximal, middle, distal

enum class JointKind : uint8_t { Mcp, Pip, Dip, Cmc, ThumbMcp, ThumbIp };

// One degree of freedom's passive behaviour (all angles anatomical, relative to the anatomical zero).
struct Passive {
    float rest = 0;          // relaxed angle with the wrist neutral, no gravity
    float tenodesis = 0;     // added rest per radian of wrist extension (Su 2005)
    float stiffness = 0;     // central stiffness, N m/rad, for a hand of reference size
    float softLow = 0, softHigh = 0;   // where the exponential ends begin
    float endLow = 0, endHigh = 0;     // N m at 0.1 rad past each end, reference size
    float rateLow = 10, rateHigh = 10; // 1/rad
    float hardLow = 0, hardHigh = 0;   // hard limits (XPBD limits)
    float zeta = .6f;        // damping ratio (Tsakonas 2023)
};

struct Capsule {
    float start = 0, end = 0;   // along the segment from its joint, rest units
    float r0 = 0, r1 = 0;       // radius at each end, rest units
};

struct Segment {
    int bone = -1;           // PMX bone the segment drives
    int parent = -1;         // parent segment in Hand::segments; -1: the hand
    int finger = 0, link = 0;
    JointKind joint = JointKind::Pip;
    btVector3 joint0{0,0,0}; // rest position of the joint (rest space)
    btVector3 along{1,0,0};  // unit: towards the next joint or the tip
    btVector3 flex{0,0,1};   // unit: positive turn flexes (moves the segment towards the palm)
    btVector3 spread{0,0,0}; // unit for a two-axis joint (MCP of fingers 1-4, thumb CMC); zero otherwise
    btVector3 pad{0,0,-1};   // unit: from the bone towards the palmar skin
    float length = 0;        // joint to the segment's end, rest units
    float bindFlex = 0;      // anatomical flexion of the bind pose
    float massRef = 0;       // kg for a hand of reference length
    Capsule capsule;
    Passive flexion, abduction;  // abduction unused for one-axis joints
};

// The palm as an oriented box in rest space (for finger-on-palm contact and the drawn hand's lift).
struct PalmBox {
    btVector3 centre{0,0,0};
    btVector3 axes[3] = {{1,0,0},{0,1,0},{0,0,1}};  // along, radial, palm normal
    btVector3 half{0,0,0};
};

// A hand built from a character's PMX and its carrier's bone choice; shared by all instances of a model.
struct Hand {
    int side = 1;                 // 1 left, -1 right
    int handBone = -1;            // PMX bone the carrier's hand drives
    std::vector<int> handBones;   // it and its aliases (the leg-style D bones some rigs have)
    int forearmBone = -1;         // PMX bone the carrier's forearm drives
    btVector3 handRest{0,0,0};    // rest position of the hand bone
    btVector3 palmNormal{0,0,-1}, radial{0,1,0}, along{1,0,0};
    float handLength = 0;         // rest units: hand bone to the middle finger's tip
    std::vector<Segment> segments;   // parents first
    PalmBox palm;
    // PMX bones whose vertices the hand's own shapes stand for, or that sit next to the wrist: never
    // contact surfaces for this hand (the hand's subtree, the forearm and its other children).
    std::vector<uint8_t> ownBones;
    std::string problem;          // why the hand could not be built; empty when usable
    bool usable() const { return problem.empty() && !segments.empty(); }
};

struct HandModel {
    Hand hands[2];                // [0] left, [1] right
    // Per PMX bone: 1 when the hair and clothing physics move it (directly or through a parent):
    // fingers pass through what those bones carry (the user's choice, round 4).
    std::vector<uint8_t> physicsMoved;
};


// ---------------------------------------------------------------------------------------------
// Contact surfaces near a hand, gathered each frame (world metres).
struct Surface {
    btVector3 a, b, c;      // corners
    btVector3 normal;       // unit, the front side ((b-a)x(c-a) normalised): out of a solid or a body's skin
    uint64_t key = 0;       // stable across frames for the same triangle (source and index)
};
struct SurfaceSet {
    std::vector<Surface> triangles;
    uint64_t revision = 0;  // changes whenever the set's geometry may have changed
};

// ---------------------------------------------------------------------------------------------
// What drives a hand this frame.
struct HandInput {
    btQuaternion rotation = btQuaternion::getIdentity();   // world rotation of the hand's rest axes
    btVector3 position{0,0,0};                             // world position of the hand bone (metres)
    float unit = .08f;                                     // metres per PMX unit
    float wristExtension = 0;                              // radians, extension positive
    btVector3 gravity{0,0,-9.81f};                         // m/s2
    float stiffnessScale = 1;                              // the game's gravity against Earth's (moments follow it)
    // Held targets (a pose from the Finger Poser, Edit Bones or a hand state), per segment: flexion and
    // spread angles (anatomical). Empty: passive.
    std::vector<std::pair<float,float>> targets;
    float holdStiffness = 0;   // N m/rad for a reference hand while targets are held
    bool teleport = false;     // the hand jumped: restart from the pose drawn under it
    // Each segment's drawn rotation relative to its parent when the hand starts (or restarts); empty: the bind
    // pose. Starting from what is drawn keeps fingers from starting inside what they lie on.
    std::vector<btQuaternion> initial;
};

struct Contact {
    int segment = -1;          // -1: the palm
    btVector3 point, normal;
    float depth = 0;
    uint64_t key = 0;          // the surface's (Surface::key)
};

struct HandStats {
    unsigned substeps = 0, contacts = 0, candidates = 0, ignoredInside = 0;
    bool sleeping = false;
    double ms = 0;
};

// The simulation of one hand. Not thread-safe; each hand is stepped by one thread at a time.
class Solver {
public:
    explicit Solver(const Hand&);
    // Advances by dt seconds (clamped to 0.1 s; split into substeps of at most 1/240 s, at most 16).
    void step(const HandInput&, const SurfaceSet&, double dt);
    // Each segment's rotation relative to its parent (or the hand), in rest-space axes.
    btQuaternion relative(size_t segment) const;
    // World pose of a segment's joint frame (for the debug view).
    btTransform worldFrame(size_t segment) const;
    bool running() const { return started_; }
    // Anatomical angles of a segment's joint (flexion, spread).
    std::pair<float,float> angles(size_t segment) const;
    // The same for a relative rotation (rest-space axes) of that segment's joint.
    static std::pair<float,float> jointAngles(const Segment&, const btQuaternion& relative);
    const HandStats& stats() const { return stats_; }
    // The fastest segment's linear (m/s) and angular (rad/s) speed, for the tests and diagnostics.
    std::pair<float,float> fastest() const { float v = 0, w = 0; for (const auto& b : bodies_) { v = std::max(v, b.v.length()); w = std::max(w, b.w.length()); } return {v, w}; }
    const std::vector<Contact>& contacts() const { return contacts_; }
    void reset();             // back to the bind pose under the current hand at the next step
    const Hand& hand() const { return hand_; }
    // Mechanical energy of the segments (kinetic, gravitational, passive elastic), for the tests.
    double energy(const HandInput&) const;
private:
    struct Body {
        btVector3 x{0,0,0}, v{0,0,0};          // centre of mass (world)
        btQuaternion q = btQuaternion::getIdentity();
        btVector3 w{0,0,0};                    // angular velocity (world)
        btVector3 xPrev{0,0,0};
        btQuaternion qPrev = btQuaternion::getIdentity();
        float mass = 0;
        float axial = 0, transverse = 0;       // principal moments (kg m2): about the segment's axis, across it
        btVector3 com{0,0,0};                  // centre of mass in rest space
    };
    struct Pair { bool inside = false, pushOut = false; uint32_t seen = 0; };
    Hand hand_;
    std::vector<Body> bodies_;
    btQuaternion handQ_ = btQuaternion::getIdentity();
    btVector3 handX_{0,0,0};
    btQuaternion handQPrev_ = btQuaternion::getIdentity();
    btVector3 handXPrev_{0,0,0};
    btQuaternion handQPrevSub_ = btQuaternion::getIdentity();
    float unit_ = .08f;
    bool started_ = false;
    double still_ = 0;
    uint64_t sceneRevision_ = 0;
    std::vector<std::pair<float, uint32_t>> nearness_;   // scratch: candidates by distance
    std::vector<uint8_t> palmTests_;                     // per segment: meets the palm box
    std::vector<uint32_t> nearFingers_;                  // scratch: the set's triangles near any finger
    std::vector<std::pair<float,float>> lastAngles_;     // each joint's angles at the last frame (sleep)
    btVector3 stillX_{0,0,0};                // where the hand was when its stillness began
    btQuaternion stillQ_ = btQuaternion::getIdentity();
    uint32_t frame_ = 0;
    std::unordered_map<uint64_t, Pair> pairs_;
    std::vector<std::vector<uint32_t>> candidates_;
    std::vector<Contact> contacts_;
    HandStats stats_;
    void place(const HandInput&);
    void substep(const HandInput&, const SurfaceSet&, float h, float blend, float scale);
    btVector3 worldPoint(size_t body, const btVector3& rest) const;
    btVector3 handPoint(const btVector3& rest) const;
    btQuaternion parentRotation(size_t segment) const;
    float invMassAt(size_t body, const btVector3& point, const btVector3& n) const;
    float invInertiaAlong(size_t body, const btVector3& axis) const;
    btVector3 invInertiaMul(size_t body, const btVector3& v) const;   // world inverse inertia times v
    void applyPositional(size_t body, const btVector3& point, const btVector3& correction);
    void applyAngular(size_t body, const btVector3& rotation);
    void solveJoints();
    void solveLimits();
    void solveContacts(const SurfaceSet&, float h);
    void passiveImpulses(const HandInput&, float h, float scale);
    // Inertia (kg m2) of a segment and every segment below it about the axis n through point p.
    float subtreeInertia(size_t segment, const btVector3& n, const btVector3& p) const;
    // Turns a segment and every segment below it about the axis n through p by angular velocity dw.
    void spinSubtree(size_t segment, const btVector3& n, const btVector3& p, float dw);
    std::vector<std::vector<size_t>> subtree_;
    // Pairs of segments that may touch each other: the thumb's against the other fingers' (side by side, the
    // fingers lie against each other at rest), never a pair already touching in the bind pose.
    std::vector<std::pair<size_t,size_t>> selfPairs_;
};

// The passive moment of one degree of freedom at angle theta (N m, reference hand), and its stiffness
// (-dM/dtheta, never below the central stiffness). rest: the rest angle in use (tenodesis applied).
std::pair<float,float> passiveMoment(const Passive&, float theta, float rest);

// Closest points between the segment [p0, p1] and triangle (a, b, c). Returns the squared distance;
// onSegment in [0, 1]; interior: the triangle point is inside the triangle (not on an edge or corner).
float segmentTriangle(const btVector3& p0, const btVector3& p1, const btVector3& a, const btVector3& b,
                      const btVector3& c, float& onSegment, btVector3& onTriangle, bool& interior);

// Reference hand: hand length 0.19 m (wrist to the middle fingertip, Lee 2008's sample about 0.108 of
// the stature); masses scale with its cube, moments with its fourth power.
constexpr float ReferenceHandLength = .19f;

} // namespace mmd::hands
