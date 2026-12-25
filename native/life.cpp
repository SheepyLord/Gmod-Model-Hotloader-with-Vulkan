// The motion of a life (life.hpp). Every curve and number of it is in this file. The numbers for people (how long an eye
// jumps, how a breath is shared between in and out, when a lid begins to close after a blow, how long one looks another in the
// eye) are in docs/RESEARCH.md, "Life of the imported characters". Drawn faces do not take all of a person's motion well: a key
// pose comes fast and clear and is held, what moves in between is small, and eyes turn in half as much for what is near.
#include "life.hpp"
#include "hands/system.hpp"
#include <atomic>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <iterator>

namespace mmd::life {
namespace {

constexpr float Degree = SIMD_PI / 180.f, Turn = 2 * SIMD_PI;

float unit(float t) { return t < 0 ? 0.f : t > 1 ? 1.f : t; }
float smooth(float t) { t = unit(t); return t * t * (3 - 2 * t); }
float mix(float a, float b, float t) { return a + (b - a) * t; }
// The way to a goal that a time at a rate (1/s) leaves behind.
float approach(float x, float goal, float rate, float dt) { return goal + (x - goal) * std::exp(-rate * dt); }
// Up within `in`, held, down within `out`.
float pulse(float t, float in, float hold, float out) {
    if (t <= 0) return 0;
    if (t < in) return smooth(t / in);
    t -= in + hold;
    return t <= 0 ? 1.f : 1 - smooth(t / out);
}
uint32_t scramble(uint32_t x) { x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; return x ^ x >> 16; }
float dice(uint32_t seed, uint32_t which) { return float(scramble(seed * 2654435761u + which * 40503u + 1) >> 8) * (1.f / 16777216.f); }
// Wanders between -1 and 1, one new value a unit of t.
float wander(uint32_t seed, float t) {
    const float whole = std::floor(t), f = smooth(t - whole);
    const auto k = uint32_t(int32_t(whole));
    return 2 * mix(dice(seed, k), dice(seed, k + 1), f) - 1;
}
btQuaternion about(const btVector3& axis, float angle) { return angle == 0 ? btQuaternion::getIdentity() : btQuaternion(axis, angle); }
// A turn from its axis times its size in degrees.
btQuaternion turnOf(const btVector3& v) { const float l = v.length(); return l < 1e-5f ? btQuaternion::getIdentity() : btQuaternion(v / l, l * Degree); }
btQuaternion between(const btVector3& from, const btVector3& to) { return shortestArcQuat(from, to); }
btVector3 within(const btVector3& v, float most) { const float l = v.length(); return l <= most || l < 1e-6f ? v : v * (most / l); }
// Straight for small values, never beyond the cap.
btVector3 softly(const btVector3& v, float cap) { const float l = v.length(); return cap <= 0 || l < 1e-6f ? v : v * (cap * std::tanh(l / cap) / l); }
bool finite(const btVector3& v) { return std::isfinite(v.x()) && std::isfinite(v.y()) && std::isfinite(v.z()); }

template <class E, size_t N> std::optional<E> find(const std::string_view (&names)[N], std::string_view s) {
    for (size_t i = 0; i < N; ++i) if (names[i] == s) return E(i);
    return std::nullopt;
}
constexpr std::string_view BodyNames[] = {"living", "limp", "driven", "dead", "dance", "posed", "out"};
constexpr std::string_view MoodNames[] = {"pain", "fear", "surprise", "strain", "effort", "sad", "relief", "joy", "curious", "tired", "anger", "shy", "calm", "awake", "breath", "shiver", "tears", "sweat", "blush", "fading", "held"};
constexpr std::string_view TemperNames[] = {"lively", "timid", "tempo"};
constexpr std::string_view EventNames[] = {"hit", "startle", "miss", "land", "lift", "release", "cold", "air", "cough", "gasp", "sigh", "yawn", "sob", "laugh", "swallow", "nod", "shake", "tilt", "blink", "wink", "faint", "wake", "death", "effort", "drop", "press", "nerve", "stiff", "gulp"};
constexpr std::string_view GripNames[] = {"auto", "grip", "support", "fist", "spread", "rest", "limp", "leave"};
constexpr std::string_view VoiceNames[] = {"cry", "grit", "breath", "voice", "lips"};
static_assert(std::size(BodyNames) == size_t(Body::Count) && std::size(MoodNames) == MoodCount && std::size(TemperNames) == TemperCount &&
              std::size(EventNames) == size_t(Event::Count) && std::size(GripNames) == size_t(Grip::Count) && std::size(VoiceNames) == size_t(Voice::Count));
constexpr std::string_view KeyNames[] = {"blink", "blinkL", "blinkR", "smile", "smileL", "smileR", "pupil", "dull", "worry", "worryL", "worryR", "angry", "angryL", "angryR", "up", "upL", "upR", "down", "downL", "downR", "glad",
    "a", "i", "u", "e", "o", "n", "press", "teeth", "cornerUp", "cornerUpL", "cornerUpR", "cornerDown", "cornerDownL", "cornerDownR", "puff", "tears", "sweat", "blush", "lookL", "lookR", "lookU", "lookD", "ache", "acheOpen"};
static_assert(std::size(KeyNames) == KeyCount);

// The feelings and their faces at full strength, chosen from sheets of many characters: brows and mouth in heights of the iris,
// lids as shares of a closed eye, and how far the eyes sink (degrees). A drawn face has one worried brow, no nose and no cheeks:
// pain needs the lower lid under that brow, or it looks like sleep; a broad "i" is a grin until the corners of the mouth go
// down with it. Restrained on purpose: the strong moments are the things that happen (acting).
struct Feeling { std::array<float, WantCount> want{}; float down = 0; };
Feeling face(float down, std::initializer_list<std::pair<Want, float>> wants) { Feeling f; f.down = down; for (const auto& [w, v] : wants) f.want[w] = v; return f; }
const std::array<Feeling, FeelingCount>& feelings() {
    static const std::array<Feeling, FeelingCount> all{
        /* pain     */ face(5, {{WantWorry, .38f}, {WantShut, .14f}, {WantSmile, .26f}, {WantCornerDown, .16f}, {WantI, .10f}}),
        /* fear     */ face(0, {{WantWorry, .34f}, {WantUp, .12f}, {WantShut, -.14f}, {WantPupil, .22f}, {WantA, .11f}, {WantCornerDown, .10f}}),
        /* surprise */ face(0, {{WantUp, .34f}, {WantWorry, .06f}, {WantShut, -.16f}, {WantPupil, .10f}, {WantO, .24f}}),
        /* strain   */ face(3, {{WantAngry, .18f}, {WantWorry, .14f}, {WantShut, .28f}, {WantSmile, .20f}, {WantI, .20f}, {WantCornerDown, .16f}}),
        /* effort   */ face(-3, {{WantAngry, .24f}, {WantShut, .08f}, {WantSmile, .14f}, {WantPress, .12f}, {WantCornerDown, .08f}}),
        /* sad      */ face(9, {{WantWorry, .38f}, {WantShut, .14f}, {WantCornerDown, .15f}}),
        /* relief   */ face(2, {{WantWorry, .08f}, {WantUp, .06f}, {WantShut, .10f}, {WantSmile, .18f}, {WantCornerUp, .09f}, {WantA, .04f}}),
        /* joy      */ face(0, {{WantGlad, .16f}, {WantUp, .05f}, {WantSmile, .42f}, {WantCornerUp, .15f}, {WantA, .10f}}),
        /* curious  */ face(0, {{WantUp, .20f}, {WantShut, -.07f}, {WantCornerUp, .04f}}),
        /* tired    */ face(7, {{WantUp, .05f}, {WantShut, .46f}, {WantCornerDown, .03f}}),
        /* anger    */ face(0, {{WantAngry, .32f}, {WantDown, .06f}, {WantShut, .12f}, {WantCornerDown, .10f}, {WantPress, .07f}}),
        /* shy      */ face(6, {{WantWorry, .14f}, {WantShut, .10f}, {WantSmile, .10f}, {WantCornerUp, .06f}}),
    };
    return all;
}
// How fast a mood comes and how fast it goes (1/s): pain in a blink's time, sadness in a second, and away again much slower.
struct Pace { float up, down; };
constexpr Pace MoodPace[MoodCount] = {{16, .29f}, {8.3f, .4f}, {20, 1.7f}, {5, 1.25f}, {6.7f, 2}, {.83f, .17f}, {2, .4f}, {2.9f, .5f}, {4, .67f}, {.25f, .5f}, {5, .7f}, {3, .8f}, {.6f, 1.6f},
    {1.4f, 1.8f}, {1.2f, .08f}, {2, .5f}, {.35f, .1f}, {.4f, .12f}, {.9f, .35f}, {1.2f, .8f}, {6, 9}};

} // namespace

std::optional<Body> bodyNamed(std::string_view s) { return find<Body>(BodyNames, s); }
std::optional<Mood> moodNamed(std::string_view s) {
    if (s == "sadness") return Sad;
    if (s == "curiosity") return Curious;
    if (s == "sleepiness") return Tired;
    return find<Mood>(MoodNames, s);
}
std::optional<Temper> temperNamed(std::string_view s) { return find<Temper>(TemperNames, s); }
std::optional<Event> eventNamed(std::string_view s) { return find<Event>(EventNames, s); }
std::optional<Grip> gripNamed(std::string_view s) { return find<Grip>(GripNames, s); }
std::optional<Voice> voiceNamed(std::string_view s) { return find<Voice>(VoiceNames, s); }
std::string_view nameOf(Body b) { return BodyNames[size_t(b)]; }
std::string_view nameOf(Event e) { return e < Event::Count ? EventNames[size_t(e)] : std::string_view("nothing"); }
std::string_view nameOf(Mood m) { return MoodNames[size_t(m)]; }

unsigned partsOf(Body b) {
    switch (b) {
    case Body::Living: return PartAll;
    case Body::Limp: case Body::Driven: return PartAll & ~PartChest;
    case Body::Dead: return PartMood | PartLids | PartEyes | PartHands | PartBreath | PartMouth;   // (what a push or a nerve moves: she has nothing of her own)
    case Body::Out: return PartMood | PartLids | PartEyes | PartHands | PartBreath | PartMouth;
    case Body::Dance: return PartBreath;     // her face and her body are the motion's
    default: return 0;                       // what a hand has posed stands still
    }
}

bool Settings::set(std::string_view name, double v) {
    auto range = [&](float& out, double lo, double hi, double scale = 1) { out = float(std::clamp(v, lo, hi) * scale); return true; };
    if (name == "on") return range(on, 0, 1);
    if (name == "feeling") return range(feeling, 0, 150, .01);
    if (name == "idle") return range(idle, 0, 150, .01);
    if (name == "breath") return range(breath, 0, 200, .01);
    if (name == "gaze") return range(gaze, 0, 1);
    if (name == "hands") return range(hands, 0, 1);
    if (name == "lips") return range(lips, 0, 1);
    if (name == "resting") return range(resting, 0, 32);
    if (name == "near") return range(nearby, 100, 20000);
    if (name == "far") return range(distant, 100, 20000);
    return false;
}
Frame& shared() { static Frame f; return f; }

void InstanceLife::Spring::to(float goal, float pace, float dt) {
    // Critically damped, exact for any step: no overshoot, no trouble with a slow frame.
    const float x = at - goal, v = speed + pace * x, e = std::exp(-pace * dt);
    at = goal + (x + v * dt) * e;
    speed = (speed - pace * v * dt) * e;
}

namespace {
uint64_t nextFace() { static std::atomic<uint64_t> count{0}; return ++count; }
}
InstanceLife::InstanceLife(const Instance& instance, uint32_t seed) : faceVersion_(nextFace()) {
    if (!instance.sourceRig) throw std::runtime_error("Not a carrier");
    anatomy_ = anatomyOf(instance.model, instance.sourceRig);
    if (!anatomy_ || !anatomy_->bones.body()) throw std::runtime_error("The carrier has no body");
    want_[Awake] = mood_[Awake] = 1;
    turn_.assign(anatomy_->rest.size(), btQuaternion::getIdentity());
    turned_.assign(anatomy_->rest.size(), 0);
    turnBefore_ = turn_; turnedBefore_ = turned_;
    partNow_.fill(btTransform::getIdentity());
    for (int s = 0; s < 2; ++s) { joints_[s].resize(anatomy_->fingers[s].size()); fingerOff_[s].assign(anatomy_->fingers[s].size(), btQuaternion::getIdentity()); }
    setSeed(seed);
}
void InstanceLife::setSeed(uint32_t seed) {
    if (seed == seed_ && !fresh_) return;
    seed_ = seed; rng_ = scramble(seed + 77) | 1;
    for (uint32_t i = 0; i < TemperCount; ++i) nature_[i] = (dice(seed, 900 + i) - .5f) * .36f;
}
float InstanceLife::bell() { return (chance() + chance() + chance() - 1.5f) * 2; }
float InstanceLife::span(float middle, float spread, float lo, float hi) { return std::clamp(middle * std::exp(spread * bell()), lo, hi); }

void InstanceLife::setBody(Body body, unsigned parts, float seconds) {
    if (body == Body::Living || body == Body::Limp || body == Body::Driven || body == Body::Out) {
        if (body_ == Body::Dead || (body_ == Body::Out && body != Body::Out)) {
            // A recovery can arrive one packet after the wake gesture. Keep that new inhale
            // while clearing the previous body's pressure, nerve and impact targets.
            const bool waking = std::any_of(acts_.begin(), acts_.end(), [](const Act& a) { return a.kind == Event::Wake; });
            if (!waking) strokeCount_ = 0;
            dying_ = false; dead_ = 0; release_ = Release{}; airOut_.age = -1; pressed_ = 0;
            for (auto& a : acts_) if (a.kind == Event::Death || a.kind == Event::Faint || a.kind == Event::Press) a.kind = Event::Count;
            flesh_ = {}; fleshMoves_ = false; glanced_ = glancedWas_ = {0, 0, 0};
            nerve_[0] = nerve_[1] = lidNerve_ = lipNerve_ = Nerve{}; stiffAt_ = -1;
        }
    }
    if (body == Body::Out && body_ != Body::Out) { want_[Awake] = 0; outLids_ = .62f + .20f * dice(seed_, 54); deadPart_ = 1.5f + 2 * dice(seed_, 52); }
    body_ = body; parts_ = parts; shareRate_ = 1 / std::max(.02f, seconds); quiet_ = false;
}
void InstanceLife::setLook(const Look& look) {
    const bool same = look.kind == look_.kind && look.index == look_.index && (look.kind != Look::Point || (look.point - look_.point).length2() < 16);
    if (!same || (look.interest < 0) != (look_.interest < 0)) { lookNew_ = true; lost_ = 0; }
    look_ = look; lookFor_ = look.seconds;
}
void InstanceLife::speak(std::string track, float rate, uint32_t seed, Voice v, float age) {
    quiet_ = false; track_ = std::move(track); trackRate_ = rate; speechSeed_ = seed; voice_ = v; trackAt_ = age;
}
void InstanceLife::clear() {
    std::fill(turned_.begin(), turned_.end(), uint8_t(0));
    anyTurn_ = plant_ = hold_[0] = hold_[1] = false; eyeShare_ = 0; swellShown_ = Swell{}; shift_ = lift_ = {0, 0, 0};
    shown_.fill(0); worn_ = Wants{}; reach_[0] = reach_[1] = Reaching{}; faceVersion_ = nextFace();
}

// ---------------------------------------------------------------------------------------------------------------------------
// The pose

void InstanceLife::see(std::span<const btTransform> animated, double time) {
    if (!anatomy_ || animated.size() != anatomy_->rest.size()) return;
    // Still: nothing the game moves has moved, as far as an eye can tell. A few bones say so for all.
    if (animated_.size() == animated.size()) {
        const auto& b = anatomy_->bones; bool moved = false;
        for (int k : {b.pelvis, b.head, b.spine[3], b.hand[0], b.hand[1], b.foot[0], b.foot[1]}) {
            if (k < 0) continue;
            const auto &p = animated_[size_t(k)], &q = animated[size_t(k)];
            moved = moved || (p.getOrigin() - q.getOrigin()).length2() > 1e-4f || (p.getBasis().getColumn(0) - q.getBasis().getColumn(0)).length2() > 1e-6f;
        }
        still_ = moved ? 0.f : still_ + float(std::clamp(time - time_, 0., .5));
        if (const float dt = float(time - time_); dt > 1e-4f) {
            const btVector3 way = animated[size_t(b.pelvis)].getOrigin() - animated_[size_t(b.pelvis)].getOrigin(); const float speed = std::hypot(way.x(), way.y()) / dt;
            moving_ = approach(moving_, unit((speed - 6) / 18), speed > 12 ? 9.f : 2.5f, std::min(dt, .5f));
            // A foot that stands and jumps by less than half a unit goes there slowly; a real step is followed, a walk at once. What
            // carries her (a lift) moves both feet and the hips alike: the middle one of the three ways is its way.
            btVector3 carried(0, 0, 0);
            if (b.foot[0] >= 0 && b.foot[1] >= 0) {
                const btVector3 l = animated[size_t(b.foot[0])].getOrigin() - animated_[size_t(b.foot[0])].getOrigin(), r = animated[size_t(b.foot[1])].getOrigin() - animated_[size_t(b.foot[1])].getOrigin();
                for (int k = 0; k < 3; ++k) carried[k] = std::max(std::min(way[k], l[k]), std::min(std::max(way[k], l[k]), r[k]));
            }
            for (int s = 0; s < 2; ++s) if (const int k = b.foot[s]; k >= 0) {
                foot_[s] += carried; const btVector3& at = animated[size_t(k)].getOrigin(); const float off = (at - foot_[s]).length() * 65 / anatomy_->height;
                if (!footKnown_ || body_ != Body::Living || moving_ > .25f || off > 3 || dt > .5f) foot_[s] = at;
                else foot_[s] = foot_[s].lerp(at, 1 - std::exp(-mix(2.5f, 45.f, smooth((off - .55f) / .8f)) * dt));
            }
            footKnown_ = true;
        }
    }
    animated_.assign(animated.begin(), animated.end());
    time_ = time;
}
void InstanceLife::addTurn(int bone, const btQuaternion& world) {
    if (bone < 0) return;
    const btQuaternion b = animated_[size_t(bone)].getRotation();
    turn_[size_t(bone)] = ((b.inverse() * world * b) * turn_[size_t(bone)]).normalized();
    turned_[size_t(bone)] = 1; anyTurn_ = true;
}
btTransform InstanceLife::corrected(int bone) const {
    int chain[16]; int n = 0;
    for (int b = bone; b >= 0 && n < 16; b = anatomy_->parent[size_t(b)]) chain[n++] = b;
    btTransform w = btTransform::getIdentity();
    while (n-- > 0) {
        const auto& was = animated_[size_t(chain[n])];
        if (chain[n] == anatomy_->bones.pelvis) w.setOrigin(was.getBasis() * shift_);
        if (chain[n] == anatomy_->bones.spine[2]) w = w * btTransform(btQuaternion::getIdentity(), was.getBasis() * lift_);
        if (!turned_[size_t(chain[n])]) continue;
        const btQuaternion q = was.getRotation(), r = q * turn_[size_t(chain[n])] * q.inverse();
        w = w * btTransform(r, was.getOrigin() - quatRotate(r, was.getOrigin()));
    }
    return w * animated_[size_t(bone)];
}
namespace {
// Two bones of a limb, so that its end stays (at `stay`) while its root has moved: how each moves (from its old place to the
// new one). `way` is where the middle joint points when the limb is all but straight.
struct Reach { btTransform upper, lower, end; };
bool reach(const btVector3& root, const btVector3& joint, const btVector3& end, const btVector3& stay, const btVector3& to, const btVector3& way, Reach& out) {
    const btVector3 a = joint - root, b = end - joint, line = end - root;
    const float la = a.length(), lb = b.length(), was = line.length();
    if (la < .05f || lb < .05f || was < .05f) return false;
    btVector3 d = stay - to;
    float l = d.length();
    if (l < .05f) return false;
    d /= l; l = std::clamp(l, std::fabs(la - lb) + .02f, (la + lb) * .9995f);
    btVector3 pole = a - line * (a.dot(line) / (was * was));
    const btQuaternion q = between(line / was, d);
    // Straight, or nearly: the way it bends is what the caller says, more of it the straighter the limb is.
    pole += way * (la * .05f);
    pole = quatRotate(q, pole); pole -= d * pole.dot(d);
    if (pole.length2() < 1e-8f) return false;
    pole.normalize();
    const float x = (la * la + l * l - lb * lb) / (2 * l), y = std::sqrt(std::max(0.f, la * la - x * x));
    const btVector3 k = to + d * x + pole * y, e = to + d * l;
    const btQuaternion u = between(a / la, (k - to) / la), v = between(b / lb, (e - k) / lb);
    out.upper = btTransform(u, to - quatRotate(u, root));
    out.lower = btTransform(v, k - quatRotate(v, joint));
    out.end = btTransform(btQuaternion::getIdentity(), e - end);
    return true;
}
}
// Where a hand lies on the skin over a bone: the palm towards the body, the fingers across it, the elbow out and down.
namespace {
// How far the skin is from a bone, units of a 65-unit body, and how high above the bone's own place its middle lies.
struct Flesh { float radius, middle; };
// An arm goes round the trunk in front, not through it: a place that would lie in it comes forward as far as its skin.
btVector3 beforeTrunk(const btVector3& p, const btVector3& hips, const btVector3& neck, const btMatrix3x3& body, float size) {
    const btVector3 spine = neck - hips; const float along = (p - hips).dot(spine) / std::max(spine.length2(), 1e-3f);
    if (!(along > -.1f && along < 1.02f)) return p;
    const btVector3 r = p - (hips + spine * along); const float x = r.dot(body.getColumn(0)), y = std::fabs(r.dot(body.getColumn(1))) / (6.6f * size);
    if (y >= 1) return p;
    const float front = (mix(4.6f, 5.8f, unit(1 - std::fabs(along - .68f) / .35f)) * std::sqrt(1 - y * y) + 1.1f * unit((1 - y) * 4)) * size;
    // Softly at its flanks and its ends: a hand that lies there must not jump.
    return x < front ? p + body.getColumn(0) * ((front - x) * unit((1 - y) * 4) * unit((along + .1f) * 8) * unit((1.02f - along) * 8)) : p;
}
} // namespace
InstanceLife::Touch InstanceLife::touching(int side, const btTransform& bone, const btMatrix3x3& body, const btVector3& hips, const btVector3& neck) const {
    const auto& a = *anatomy_; const auto& b = a.bones; const auto& go = reach_[side]; Touch t;
    if (go.bone < 0 || size_t(go.bone) >= a.rest.size() || a.palm[side].length2() < .5f || b.hand[side] < 0) return t;
    const float size = a.height / 65, out = side ? -1.f : 1.f;
    auto is = [&](std::initializer_list<int> l) { return std::find(l.begin(), l.end(), go.bone) != l.end(); };
    const Flesh f = is({b.pelvis}) ? Flesh{5.4f, 1} : is({b.spine[0], b.spine[1]}) ? Flesh{4.6f, 1.5f} : is({b.spine[2]}) ? Flesh{4.8f, 1.5f} : is({b.spine[3], b.clavicle[0], b.clavicle[1]}) ? Flesh{5.f, 1} : is({b.neck}) ? Flesh{2.6f, 1} :
        is({b.head, b.eye[0], b.eye[1]}) ? Flesh{4.4f, 2.5f} : is({b.thigh[0], b.thigh[1]}) ? Flesh{3.7f, 5} : is({b.calf[0], b.calf[1]}) ? Flesh{2.7f, 5} : is({b.upperArm[0], b.upperArm[1]}) ? Flesh{2.2f, 5} : Flesh{1.8f, 4};
    // Which way the place faces: where the blow came from, as far as a hand gets there; else the front, a little to the hand's side.
    const btVector3 face = go.way.length2() > 0 ? go.way : go.bone == woundBone_ && woundFace_.x() > -.35f ? woundFace_ : btVector3(.9f, out * .35f, 0);
    const btMatrix3x3 turned = bone.getBasis() * a.rest[size_t(go.bone)].getBasis().transpose();
    // A hand at the head goes with the head, one at the trunk with the hips.
    const bool head = is({b.head, b.eye[0], b.eye[1]});
    const btMatrix3x3 own = head ? turned * btMatrix3x3(a.forward.x(), a.left.x(), a.up.x(), a.forward.y(), a.left.y(), a.up.y(), a.forward.z(), a.left.z(), a.up.z()) : body;
    int child = -1; for (size_t i = 0; i < a.parent.size() && child < 0; ++i) if (a.parent[i] == go.bone && int(i) != b.eye[0] && int(i) != b.eye[1]) child = int(i);
    btVector3 axis = child >= 0 ? turned * (a.rest[size_t(child)].getOrigin() - a.rest[size_t(go.bone)].getOrigin()) : turned * a.up;
    if (axis.length2() < 1e-4f) axis = turned * a.up;
    axis.normalize();
    btVector3 n = own * face; n -= axis * n.dot(axis);
    // A blow along the bone itself leaves no side of it: the front, the more so the less is left.
    if (const float l = n.length(); l < .5f) { btVector3 front = own * btVector3(.9f, out * .35f, 0); front -= axis * front.dot(axis); n += front * (1 - l * 2); }
    if (n.length2() < 1e-3f) return t;
    n.normalize();
    const btVector3 place = bone.getOrigin() + axis * (f.middle * size) + n * ((f.radius + .5f) * size);
    // Fingers across the body from the side the arm comes from, rising a little; at the side of the head they point up and back.
    btVector3 fingers = own * (head && std::fabs(face.y()) > std::fabs(face.x()) ? btVector3(-.4f, -out * .2f, .9f) : btVector3(.1f, -out, .35f)); fingers -= n * fingers.dot(n);
    if (fingers.length2() < 1e-3f) { fingers = own.getColumn(2) - n * n.dot(own.getColumn(2)); if (fingers.length2() < 1e-3f) return t; }
    fingers.normalize();
    // The place lies on this hand's own side of her, or on the other. A wrist that stays before the trunk: the hand reaches back.
    const float across = body.getColumn(1).dot(bone.getOrigin() - hips) * out;
    btVector3 wrist = place - fingers * a.palmWay[side];
    if (const btVector3 clear = head || go.bone == b.neck ? wrist : beforeTrunk(wrist, hips, neck, body, size), to = place - clear; (clear - wrist).length2() > 1e-4f && to.length2() > 1e-3f) {
        wrist = clear; const btVector3 flat = to - n * to.dot(n) + fingers * (.35f * to.length()); if (flat.length2() > 1e-4f) fingers = flat.normalized();
    }
    auto framed = [](const btVector3& along, const btVector3& palm) { const btVector3 x = along, z = (palm - along * palm.dot(along)).normalized(), y = z.cross(x); return btMatrix3x3(x.x(), y.x(), z.x(), x.y(), y.y(), z.y(), x.z(), y.z(), z.z()); };
    const btMatrix3x3 turn = framed(fingers, -n) * framed(a.along[side], a.palm[side]).transpose();
    t.hand = btTransform(turn * a.rest[size_t(b.hand[side])].getBasis(), wrist);
    // Across her: the elbow comes forward before the ribs. On her own side it stays there, a little back.
    t.elbow = body * (head || go.bone == b.neck ? btVector3(.45f, out * .75f, -.5f) : across < -2.5f * size ? btVector3(.85f, out * .4f, -.55f) : btVector3(-.25f, out * .75f, -.75f)); t.there = true;
    return t;
}
bool InstanceLife::reachFor(int side, int bone, float seconds, float strength, const btVector3* way) {
    const auto& a = *anatomy_; const auto& b = a.bones;
    if (failed() || body_ != Body::Living || bone < 0 || size_t(bone) >= a.rest.size() || animated_.size() != a.rest.size()) return false;
    const btMatrix3x3 body = frame(), in = body.transpose();
    const int arm = bone == b.upperArm[0] || bone == b.forearm[0] || bone == b.hand[0] || bone == b.clavicle[0] ? 0 : bone == b.upperArm[1] || bone == b.forearm[1] || bone == b.hand[1] || bone == b.clavicle[1] ? 1 : -1;
    const btVector3 facing = way && way->length2() > 1e-4f ? way->normalized() : btVector3(0, 0, 0);
    auto can = [&](int s) {
        if (s == arm || grip_[s] == Grip::Grip || grip_[s] == Grip::Support || grip_[s] == Grip::Leave || handPosed_[s] || b.upperArm[s] < 0 || b.forearm[s] < 0 || b.hand[s] < 0) return false;
        const auto kept = reach_[s]; reach_[s].bone = bone; reach_[s].way = facing; const auto t = touching(s, animated_[size_t(bone)], body, animated_[size_t(b.pelvis)].getOrigin(), animated_[size_t(b.neck)].getOrigin()); reach_[s] = kept;
        if (!t.there) return false;
        const btVector3 &root = animated_[size_t(b.upperArm[s])].getOrigin(), &joint = animated_[size_t(b.forearm[s])].getOrigin(), &end = animated_[size_t(b.hand[s])].getOrigin();
        return (t.hand.getOrigin() - root).length() < ((joint - root).length() + (end - joint).length()) * .99f;
    };
    if (side < 0) {
        const float y = (in * (animated_[size_t(bone)].getOrigin() - animated_[size_t(b.pelvis)].getOrigin())).y() + (facing.length2() > 0 ? facing.y() : bone == woundBone_ ? woundFace_.y() : 0.f) * 3;
        const int first = arm >= 0 ? 1 - arm : y > .2f ? 0 : y < -.2f ? 1 : dice(seed_, 77) < .5f ? 0 : 1;
        side = can(first) ? first : can(1 - first) ? 1 - first : -1;
        if (side < 0) return false;
    } else if (side > 1 || !can(side)) return false;
    reach_[1 - side].left = std::min(reach_[1 - side].left, .1f);
    auto& r = reach_[side]; if (r.share < .02f) { r.bone = bone; r.way = facing; r.laid = -1; } else if (r.bone != bone || (r.way - facing).length2() > .1f) return false;
    r.left = seconds; r.strength = unit(strength); quiet_ = false;
    return true;
}
void InstanceLife::pose(std::vector<btTransform>& bones) {
    const auto& a = *anatomy_; const auto& b = a.bones; const size_t n = bones.size();
    if (n != a.rest.size()) return;
    const bool reaching = reach_[0].share > 0 || reach_[1].share > 0;
    if ((presence_ > 0 && (anyTurn_ || eyeShare_ > 0)) || reaching) {
        static thread_local std::vector<btTransform> old, w;
        old = bones; w.assign(n, btTransform::getIdentity());
        std::array<uint8_t, 160> fixed{};
        const btMatrix3x3 body = frame();
        const auto stands = [&](int s) -> const btVector3& { return footKnown_ && body_ == Body::Living ? foot_[s] : old[size_t(b.foot[s])].getOrigin(); };
        for (size_t i = 0; i < n; ++i) {
            const int parent = a.parent[i];
            if (i >= fixed.size() || !fixed[i]) {
                if (parent >= 0) w[i] = w[size_t(parent)];
                if (int(i) == b.pelvis) w[i].setOrigin(w[i].getOrigin() + old[i].getBasis() * shift_);
                if (int(i) == b.spine[2]) w[i] = w[i] * btTransform(btQuaternion::getIdentity(), old[i].getBasis() * lift_);
                if (turned_[i]) {
                    const btQuaternion q = old[i].getRotation(), r = q * turn_[i] * q.inverse(); const auto& o = old[i].getOrigin();
                    w[i] = w[i] * btTransform(r, o - quatRotate(r, o));
                }
                // A leg is no longer than it is: hips that tilt or go aside come down until both feet reach their ground.
                if (int(i) == b.pelvis && plant_) for (int k = 0; k < 4; ++k) {
                    const int s = k & 1; if (b.thigh[s] < 0 || b.calf[s] < 0 || b.foot[s] < 0) continue;
                    const btVector3 &hip = old[size_t(b.thigh[s])].getOrigin(), &knee = old[size_t(b.calf[s])].getOrigin(), &foot = old[size_t(b.foot[s])].getOrigin();
                    const btVector3 d = stands(s) - w[i] * hip; const float most = std::max((foot - hip).length(), ((knee - hip).length() + (foot - knee).length()) * .998f), l = d.length();
                    if (l > most) w[i].setOrigin(w[i].getOrigin() + d * (1 - most / l));
                }
                for (int s = 0; s < 2; ++s) {
                    // The feet stay on their ground, a hand on what it holds.
                    const bool going = reach_[s].share > 0 && int(i) == b.upperArm[s];
                    const bool leg = plant_ && int(i) == b.thigh[s], arm = (hold_[s] || going) && int(i) == b.upperArm[s];
                    if (!leg && !arm) continue;
                    const int joint = leg ? b.calf[s] : b.forearm[s], end = leg ? b.foot[s] : b.hand[s];
                    if (joint < 0 || end < 0 || size_t(joint) <= i || size_t(end) <= i || size_t(end) >= fixed.size() || size_t(joint) >= fixed.size()) continue;
                    if (going) {
                        // From where the animation has the arm now to the wound, in a bow away from the body: the wrist and the elbow
                        // go their ways, and the bones follow.
                        auto& go = reach_[s]; const size_t at = size_t(go.bone); const btTransform wound = (at < i ? w[at] : w[size_t(b.pelvis)]) * old[at];
                        const btTransform upper = w[i] * old[i], lower = w[i] * old[size_t(joint)], hand = w[i] * old[size_t(end)];
                        const auto placed = [&](int bone) { return size_t(bone) < i ? (w[size_t(bone)] * old[size_t(bone)]).getOrigin() : (w[size_t(b.pelvis)] * old[size_t(bone)]).getOrigin(); };
                        auto t = touching(s, wound, body, placed(b.pelvis), placed(b.neck));
                        // (Once laid it is not given up for a frame that knows no place for it.)
                        if (t.there || go.laid >= 0) {
                            const btTransform there = t.there ? wound.inverse() * t.hand : go.hand; const btVector3 elbow = t.there ? body.transpose() * t.elbow : go.elbow;
                            if (go.laid < 0) { go.hand = there; go.elbow = elbow; }
                            else {
                                const float k = 1 - std::exp(-2.5f * float(std::clamp(time_ - go.laid, 0., .1))); const btQuaternion now = go.hand.getRotation(), to = there.getRotation();
                                go.hand = btTransform(now.slerp(to.dot(now) < 0 ? -to : to, k).normalized(), go.hand.getOrigin().lerp(there.getOrigin(), k)); go.elbow = go.elbow.lerp(elbow, k);
                            }
                            go.laid = time_; t.hand = wound * go.hand; t.elbow = body * go.elbow;
                            const float e = smooth(go.share), la = (lower.getOrigin() - upper.getOrigin()).length(), lb = (hand.getOrigin() - lower.getOrigin()).length();
                            const btVector3 root = upper.getOrigin(), goal = hand.getOrigin().lerp(t.hand.getOrigin(), e) + body.getColumn(0) * (std::sin(e * SIMD_PI) * 2.2f * a.height / 65);
                            const btVector3 clear = goal.lerp(beforeTrunk(goal, placed(b.pelvis), placed(b.neck), body, a.height / 65), go.bone == b.head || go.bone == b.neck ? 0.f : unit(e * 3));
                            btVector3 d = clear - root; const float l = std::clamp(d.length(), std::fabs(la - lb) + .05f, (la + lb) * .998f); d = d.length2() > 1e-6f ? d.normalized() : body.getColumn(2) * -1;
                            const btVector3 was = (hand.getOrigin() - root), bent = lower.getOrigin() - root; btVector3 pole = was.length2() > 1e-4f ? bent - was * (bent.dot(was) / was.length2()) : bent;
                            pole = pole.length2() > .01f ? pole.normalized() : t.elbow; pole = pole.lerp(t.elbow, e); pole -= d * pole.dot(d);
                            if (pole.length2() > 1e-5f && la > .05f && lb > .05f) {
                                pole.normalize();
                                const float x = (la * la + l * l - lb * lb) / (2 * l), y = std::sqrt(std::max(0.f, la * la - x * x)); const btVector3 k = root + d * x + pole * y, tip = root + d * l;
                                const btQuaternion u = between((lower.getOrigin() - root) / la, (k - root) / la), v = between((hand.getOrigin() - lower.getOrigin()) / lb, (tip - k) / lb);
                                const btQuaternion h = hand.getRotation().slerp(t.hand.getRotation().dot(hand.getRotation()) < 0 ? -t.hand.getRotation() : t.hand.getRotation(), e);
                                const btTransform base = w[i];
                                w[i] = btTransform(u, root - quatRotate(u, root)) * base; w[size_t(joint)] = btTransform(v, k - quatRotate(v, lower.getOrigin())) * base;
                                w[size_t(end)] = btTransform(h, tip) * old[size_t(end)].inverse(); fixed[size_t(joint)] = fixed[size_t(end)] = 1;
                                continue;
                            }
                        }
                        if (!hold_[s]) continue;
                    }
                    const btVector3 way = leg ? body.getColumn(0) : body.getColumn(2) * -.8f - body.getColumn(0) * .4f;
                    Reach r;
                    const btVector3 &at = old[size_t(end)].getOrigin();
                    if (!reach(old[i].getOrigin(), old[size_t(joint)].getOrigin(), at, leg ? stands(s) : at, (w[i] * old[i]).getOrigin(), way, r)) continue;
                    w[i] = r.upper; w[size_t(joint)] = r.lower; w[size_t(end)] = r.end;
                    fixed[size_t(joint)] = fixed[size_t(end)] = 1;
                }
            }
            bones[i] = w[i] * old[i];
        }
        if (eyeShare_ > 0) {
            const btTransform head = bones[size_t(b.head)] * a.rest[size_t(b.head)].inverse();
            for (int s = 0; s < 2; ++s) {
                const int e = b.eye[s];
                if (e < 0) continue;
                const auto& t = eyePlace_[s];
                btTransform to = a.rest[size_t(e)];
                to.setBasis(btMatrix3x3(about(a.up, t.yaw * Degree) * about(a.left, -t.up * Degree)) * to.getBasis());
                to.setOrigin(to.getOrigin() + (a.left * t.shift.x() + a.up * t.shift.y() + a.forward * t.shift.z()) * a.scale);
                to = head * to;
                auto& bone = bones[size_t(e)];
                if (eyeShare_ >= 1) bone = to;
                else bone = btTransform(bone.getRotation().slerp(to.getRotation(), eyeShare_), bone.getOrigin().lerp(to.getOrigin(), eyeShare_));
            }
        }
    }
    {
        // Always, not only while she breathes: the first step of a life, or of a breath that begins again, already draws one from here.
        const int of[Anatomy::BreathParts] = {b.spine[3], b.spine[1], b.clavicle[0], b.clavicle[1], b.upperArm[0], b.upperArm[1]};
        for (int i = 0; i < int(Anatomy::BreathParts); ++i) if (of[i] >= 0) partNow_[size_t(i)] = bones[size_t(of[i])] * a.rest[size_t(of[i])].inverse();
        for (int s = 0; s < 2; ++s) if (b.forearm[s] >= 0) elbowNow_[s] = bones[size_t(b.forearm[s])].getOrigin();
    }
    headNow_ = bones[size_t(b.head)] * a.rest[size_t(b.head)].inverse(); eyesNow_ = headNow_ * a.eyes;
}
bool InstanceLife::mouth(btVector3& at, btVector3& way) const {
    if (!anatomy_ || animated_.empty()) return false;
    at = headNow_ * anatomy_->mouthRest; way = headNow_.getBasis() * (anatomy_->forward - anatomy_->up * .15f).normalized();
    return true;
}
float InstanceLife::herself() const { return smooth(living_); }
btMatrix3x3 InstanceLife::frame() const {
    const auto& a = *anatomy_; const auto& b = a.bones;
    const btMatrix3x3 pelvis = animated_[size_t(b.pelvis)].getBasis() * a.rest[size_t(b.pelvis)].getBasis().transpose();
    btVector3 f = pelvis * a.forward, l = pelvis * a.left, u = pelvis * a.up;
    if (living_ > 0 && u.z() > .5f) {
        // Upright: the world's up, and the heading of the hips.
        f.setZ(0);
        if (f.length2() > .01f) { f.normalize(); u = btVector3(0, 0, 1); l = u.cross(f); }
    }
    return btMatrix3x3(f.x(), l.x(), u.x(), f.y(), l.y(), u.y(), f.z(), l.z(), u.z());
}

// ---------------------------------------------------------------------------------------------------------------------------
// Breath

// The breath slider and the nearby-body budget apply to the face as well as the chest.
float InstanceLife::visibleBreath() const {
    return unit(shared().settings.breath * share_[5] * smooth(restShare_)) * (distance_ <= shared().settings.distant ? 1.f : 0.f);
}
// A wounded character still taking deliberate breaths. Let the server's recovery curve through until
// the handoff, even though fading has already begun. The held breath under water always wins.
float InstanceLife::hurtBreath() const {
    if ((body_ != Body::Limp && body_ != Body::Driven) || dying_ || mood(Held) > .02f) return 0;
    const float hurt = smooth((mood(Pain) + .36f * mood(Sad) - .04f) / .35f);
    const float able = smooth((mood(Awake) - .15f) / .58f) * (1 - smooth((mood(Fading) - .46f) / .24f));
    return hurt * able * mood(Breath);
}
float InstanceLife::arousal() const {
    const float usual = (1 - .8f * unit(mood(Fading) * 1.6f)) * unit(std::max({mood(Breath), exertion_, .72f * mood(Fear), .45f * mood(Pain), .35f * mood(Strain), .6f * mood(Effort), .3f * mood(Surprise), .3f * mood(Anger), .4f * mood(Shiver), .35f * mood(Sad)}));
    return std::max(usual, hurtBreath());
}
void InstanceLife::draw(std::initializer_list<Stroke> list) {
    strokeAt_ = 0; strokeCount_ = 0; strokeTime_ = 0; volumeFrom_ = volume_;
    for (const auto& s : list) if (strokeCount_ < strokes_.size()) strokes_[strokeCount_++] = s;
}
void InstanceLife::nextBreath() {
    if (body_ == Body::Dead || dying_) { draw({{volume_, 1.f, 0, false}}); return; }
    const float a = arousal(), tempo = temper_[Tempo] + nature_[Tempo], awake = mood(Awake);
    float rate = mix(13.4f + 4 * tempo, 40.f, std::pow(a, .85f)) * mix(1.f, .84f, std::max(mood(Calm), mood(Tired) * .7f)) * mix(.8f, 1.f, awake);
    float depth = mix(.6f, 1.f, a) * mix(1.f, 1.2f, std::max(mood(Calm), .6f * mood(Tired)) * (1 - a)) * mix(1.f, .72f, mood(Fear));   // fear: quick, high and shallow
    // No two alike: each a little quicker or slower, deeper or shallower than the last, all of them wandering over a minute, more
    // of it in the belly or in the ribs, one shoulder a little ahead.
    ++breaths_; const float at_ease = 1 - .6f * a;
    rate = std::clamp(rate * (1 + .10f * at_ease * wander(seed_ + 71, float(breaths_) * .29f) + .05f * bell()), 5.f, 60.f);
    depth *= std::clamp(1 + .15f * at_ease * wander(seed_ + 72, float(breaths_) * .37f) + .07f * bell(), .6f, 1.4f);
    bellyGoal_ = 1 + at_ease * chance(-.25f, .3f); leanGoal_ = chance(-.14f, .14f);
    if (mood(Held) > .02f && awake > .3f) {
        // The air she has is all there is: the chest full and still. The longer it takes the more it wants out: the midriff jerks.
        holding_ = true; breathRate_ = 6; breathDepth_ = 1;
        const float wants = unit((mood(Held) - .55f) / .45f);
        if (volume_ < .85f) draw({{1.f, mix(.45f, .2f, mood(Held)), 0, true}, {.96f, .6f, 0, false}});
        else if (chance() < .9f * wants) draw({{.96f, chance(.5f, 1.5f) * mix(1.3f, .55f, wants), 0, false}, {.96f - .17f * wants, .07f, 0, false}, {1.f, .13f, 0, true}, {.95f, .22f, 0, false}});
        else draw({{chance(.93f, .98f), chance(.6f, 1.4f), 0, false}});
        return;
    }
    if (const float drive = hurtBreath(); drive > .08f) {
        // Quicker intake, a short catch and a longer release. Vary the crest and the pause independently.
        // A weak stroke merges back into the uneven shallow breaths below. Ordinary idle amplitude is untouched.
        const float effort = smooth((drive - .08f) / .85f);
        const float bpm = mix(mood(Fading) > .02f ? 21.f : 16.f, 37.f + 4.f * tempo, effort);
        const float period = 60 / std::clamp(bpm * (1 + .07f * bell()), 12.f, 47.f);
        const float pause = period * chance(.07f, .18f) * (1 - .58f * effort);
        const float catchFor = chance(.045f, .14f) * (.7f + .5f * effort);
        const float take = period * chance(.30f, .39f);
        const float let = period - take - pause - catchFor;
        breathRate_ = 60 / period;
        breathDepth_ = unit(mix(mood(Fading) > .02f ? .44f : .60f, 1.f, effort) * (1 + .065f * bell()));
        if (effort > .32f && chance() < .13f + .13f * mood(Sad)) {
            const float first = breathDepth_ * chance(.53f, .72f);
            draw({{first, take * .51f, 0, true}, {first - .025f, take * .18f, 0, false},
                  {breathDepth_, take * .31f, 0, true}, {breathDepth_ - .02f, catchFor, 0, false},
                  {.02f, let, 0, false}, {0, pause, 0, false}});
        } else {
            draw({{breathDepth_, take, 0, true}, {breathDepth_ - .02f, catchFor, 0, false},
                  {.02f, let, 0, false}, {0, pause, 0, false}});
        }
        return;
    }
    if (const float f = mood(Fading); f > .02f) {
        // Uneven with pauses, at last one small breath now and then.
        const float quick = unit(f / .3f), uneven = unit((f - .3f) / .3f), last = unit((f - .6f) / .4f);
        rate = mix(mix(rate, 27.f, quick), 17.f, uneven); depth = mix(mix(depth, .46f, quick), .38f, uneven) * mix(1.f, .62f, last) * std::clamp(1 + .22f * uneven * bell(), .5f, 1.5f);
        const float one = 60 / rate, rest = mix(uneven * chance(1.1f, 4.f), chance(4.6f, 7.6f), last);
        breathRate_ = 60 / (one + rest); breathDepth_ = unit(depth);
        draw({{breathDepth_, one * .42f, 0, true}, {0, one * .55f, 1, false}, {-.03f, std::max(.05f, rest), 0, false}});
        return;
    }
    const float period = 60 / rate;
    breathRate_ = rate; breathDepth_ = unit(depth);
    if (sighIn_ <= 0 && awake > .6f && a < .3f && mood(Strain) < .2f) {
        // Every minute or two, unasked: one breath of twice the volume.
        sighIn_ = chance(60.f, 170.f); begin(Event::Sigh, .3f, 3.6f);
        draw({{1.15f, 1.6f, 0, true}, {1.15f, .14f, 0, false}, {-.05f, 2.2f, 1, false}, {0, .9f, 0, false}});
        return;
    }
    if (const float s = mood(Strain); s > .4f && awake > .5f) {
        // An effort holds the breath and lets it go in a burst.
        draw({{.8f, .3f, 0, true}, {.72f, chance(.7f, 1.7f) * s, 0, false}, {.05f, .32f, 1, false}, {.6f, .3f, 0, true}, {.1f, .4f, 1, false}});
        return;
    }
    if (mood(Sad) > .7f && awake > .5f && chance() < .5f) {
        // Sobs: in by steps, out in one.
        draw({{.35f, .16f, 0, true}, {.3f, .12f, 0, false}, {.65f, .16f, 0, true}, {.58f, .12f, 0, false}, {.95f, .2f, 0, true}, {0, period * .5f, 1, false}, {0, .3f, 0, false}});
        return;
    }
    // In quicker than out, now and then held for a moment, then a rest with the air out. One who is out of breath has no time for either.
    const float in = period * mix(.35f, .47f, a), rest = period * .2f * unit(1 - a * 1.6f) * chance(.7f, 1.25f), full = a < .4f && awake > .5f && chance() < .3f ? chance(.08f, .3f) : 0.f;
    draw({{breathDepth_, in, 0, true}, {breathDepth_, std::max(.01f, full), 0, false}, {0, period - in - rest - full, uint8_t(a > .5f ? 0 : 1), false}, {0, std::max(.01f, rest), 0, false}});
}
void InstanceLife::breathe(float dt) {
    exertion_ = approach(exertion_, 0, 1 / 26.f, dt);
    sighIn_ -= dt;
    if (holding_ && mood(Held) > .4f) swallowIn_ = std::min(swallowIn_, chance(1.6f, 3.4f));
    if ((swallowIn_ -= dt) <= 0) { swallowIn_ = chance(35.f, 110.f); if (mood(Awake) > .7f && (arousal() < .35f || holding_) && track_.empty() && body_ != Body::Dead) begin(Event::Swallow, .5f, .7f); }
    if (!strokeCount_) nextBreath();
    if (const bool holds = mood(Held) > .02f && mood(Awake) > .3f && body_ != Body::Dead && !dying_; holds != holding_) { if (holds) nextBreath(); else { holding_ = false; draw({{.05f, .7f, 1, false}, {0, .1f, 0, false}}); } }
    float left = dt;
    for (int guard = 0; left > 0 && guard < 24; ++guard) {
        const auto& s = strokes_[strokeAt_];
        const float need = s.seconds - strokeTime_;
        if (left < need) { strokeTime_ += left; left = 0; }
        else { left -= std::max(need, 0.f); volume_ = volumeFrom_ = s.to; strokeTime_ = 0; if (++strokeAt_ >= strokeCount_) nextBreath(); }
    }
    const auto& s = strokes_[strokeAt_]; const float t = unit(strokeTime_ / std::max(.01f, s.seconds));
    // In: quick at first, then rounded. Out by itself: fast, then ever slower. None of them sets off with a jerk, or hair would tremble.
    auto sinks = [](float x) { return 1 - std::exp(-3.4f * x * x / (x + .12f)); };
    const float way = s.shape == 1 ? sinks(t) / sinks(1) : s.in ? smooth(std::pow(t, .85f)) : smooth(t);
    volume_ = mix(volumeFrom_, s.to, way);
    // Through the body: a part of the stroke's own time behind, so that a cough stays a cough.
    if (std::fabs(s.to - volumeFrom_) > .08f) lag_ = approach(lag_, std::clamp(.06f * s.seconds, .012f, .1f), 9, dt);
    labour_ = fresh_ ? arousal() : approach(labour_, arousal(), 2.2f, dt); bellyPart_ = approach(bellyPart_, bellyGoal_, 2.5f, dt); lean_ = approach(lean_, leanGoal_, 2.5f, dt);
    if (fresh_) { air_ = Spring{volume_, 0}; ribs_ = shoulders_ = late_ = volume_; }
    if (pressed_ > 0) lag_ = std::min(lag_, .03f);
    air_.to(volume_ - pressed_, 2 / lag_, dt); ribs_ = approach(ribs_, air_.at, 1 / lag_, dt); shoulders_ = approach(shoulders_, ribs_, 1 / lag_, dt); late_ = approach(late_, shoulders_, .7f / lag_, dt);
}
// How far a full breath goes (one at ease is .6 of it), by how hard she breathes. Units of a 65-unit body: the upper body up, the
// shoulders up on it, the breastbone and the belly forward; degrees: the back, the arms outward.
namespace {
struct Heave { float lift, collar, ribs, belly, back, out; };
Heave heaveOf(float labour) {
    // Most of the motion is local to the ribs and abdomen. A breath must not look like a shrug or spread the arms.
    static constexpr Heave ease{.095f, .12f, .36f, .30f, .55f, .32f}, hard{.21f, .32f, .63f, .38f, 1.25f, .68f};
    auto at = [&](float Heave::* m) { return mix(ease.*m, hard.*m, unit(labour)); };
    return {at(&Heave::lift), at(&Heave::collar), at(&Heave::ribs), at(&Heave::belly), at(&Heave::back), at(&Heave::out)};
}
}
// The small of the back gives and the chest opens over it; the upper body rises a little and the shoulders on it, a moment later;
// the arms hang from them, carried outward by the ribs; the head goes back with the chest at first and comes out level.
void InstanceLife::heave() {
    const auto& a = *anatomy_; const auto& b = a.bones;
    const float much = presence_ * share_[5] * shared().settings.breath * herself(), size = a.height / 65;
    if (much <= 0) return;
    const Heave h = heaveOf(labour_); const float ribs = ribs_ * much, up = shoulders_ * much, late = late_ * much, back = h.back * Degree;
    // In the chest's own axes: whoever aims or bends has it turned another way than the hips.
    const btMatrix3x3 chest = animated_[size_t(b.spine[3])].getBasis() * a.rest[size_t(b.spine[3])].getBasis().transpose();
    const btVector3 f = chest * a.forward, l = chest * a.left, u = chest * a.up;
    addTurn(b.spine[1], about(l, .3f * back * ribs)); addTurn(b.spine[2], about(l, -.5f * back * ribs)); addTurn(b.spine[3], about(l, -.8f * back * ribs));
    if (b.spine[2] >= 0) { lift_ = animated_[size_t(b.spine[2])].getBasis().transpose() * u * (h.lift * size * ribs); anyTurn_ = true; }
    for (int s = 0; s < 2; ++s) {
        if (b.clavicle[s] < 0 || b.upperArm[s] < 0) continue;
        const btVector3 joint = animated_[size_t(b.upperArm[s])].getOrigin(); const float side = s ? -1.f : 1.f, collar = std::max((joint - animated_[size_t(b.clavicle[s])].getOrigin()).length(), 1.5f * size);
        // As far as the shoulder is to rise, however long the collarbone is; softly up to what a shoulder does.
        const float rise = .095f * std::tanh(h.collar * size * up * (1 + side * lean_) / collar / .095f);
        const btQuaternion shrug = about(f, side * rise) * about(u, -side * .20f * rise);
        addTurn(b.clavicle[s], shrug);
        // The arm does not turn with it: it hangs, and as far as it hangs the ribs carry it outward.
        const btVector3 arm = b.forearm[s] >= 0 ? animated_[size_t(b.forearm[s])].getOrigin() - joint : u * -1; const float hangs = arm.length2() > 1e-4f ? unit(-arm.dot(u) / arm.length()) : 0.f, out = h.out * Degree * late * hangs * hangs;
        // Cancel the whole parent rotation, including its forward sweep, before adding the small rib movement.
        addTurn(b.upperArm[s], shrug.inverse() * about(f, side * out));
        if (b.forearm[s] >= 0) addTurn(b.forearm[s], about(f, -side * .5f * out));
    }
    addTurn(b.neck, about(l, .6f * back * late)); addTurn(b.head, about(l, (.4f * back - .65f * Degree * labour_) * late));
}
float InstanceLife::breathUnits() const {
    const Heave h = heaveOf(labour_); const float size = anatomy_->height / 65;
    return ((h.lift * ribs_ + h.collar * shoulders_) * presence_ * share_[5] * shared().settings.breath * herself() + swellShown_.rise) * size;
}
InstanceLife::Breathing InstanceLife::breathing() const {
    Breathing out{breathRate_, breathDepth_, -1, -1};
    float t = -strokeTime_, from = volumeFrom_;
    for (uint8_t i = strokeAt_; i < strokeCount_; ++i) {
        const auto& s = strokes_[i];
        if (i > strokeAt_ && s.in && out.inhale < 0) { out.inhale = t; out.inSeconds = s.seconds; }
        if (i > strokeAt_ && !s.in && s.to < from - .12f && out.exhale < 0) { out.exhale = t; out.outSeconds = s.seconds; }
        t += s.seconds; from = s.to;
    }
    if (holding_ || dying_ || body_ == Body::Dead) { out.inhale = out.exhale = 30; out.inSeconds = out.outSeconds = 0; return out; }     // nothing to be heard
    // Beyond what is drawn up already: the next breath like this one.
    const float period = 60 / std::max(4.f, breathRate_);
    if (out.inhale < 0) { out.inhale = std::max(0.f, t); out.inSeconds = std::min(1.55f, period * .36f); }
    if (out.exhale < 0) { out.exhale = out.inhale + period * .43f; out.outSeconds = std::min(2.f, period * .48f); }
    return out;
}
// What swells does so from a place at the back of the body: forward most, to the sides less, and the front of the ribs also comes
// up; what lies on the back all but stays there. The shoulders of one who lies are drawn up with the ribs: the collarbone along its length,
// the upper arm down to an elbow that stays where it lies.
unsigned InstanceLife::breathMaps(std::array<Rows, Anatomy::BreathParts>& maps) const {
    const auto& a = *anatomy_; const auto& b = a.bones; const float size = a.height / 65; unsigned used = 0;
    auto write = [&](size_t part, const btMatrix3x3& m, const btVector3& o) {
        for (int i = 0; i < 3; ++i) { maps[part][size_t(i * 4)] = m[i].x(); maps[part][size_t(i * 4 + 1)] = m[i].y(); maps[part][size_t(i * 4 + 2)] = m[i].z(); maps[part][size_t(i * 4 + 3)] = o[i]; }
        used |= 1u << part;
    };
    auto swells = [&](size_t part, int bone, float behind, float forward, float aside, float up) {
        const btTransform& now = partNow_[part]; const btMatrix3x3 r = now.getBasis(); const btVector3 f = r * a.forward, l = r * a.left, u = r * a.up;
        const btVector3 c = now * (a.rest[size_t(bone)].getOrigin() - a.forward * (behind * size)); const float all = .25f * forward, x = (forward - all) / a.front[part], y = aside / a.side[part], z = up / a.front[part];
        btMatrix3x3 m = btMatrix3x3::getIdentity();
        for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) m[i][j] += f[i] * f[j] * x + l[i] * l[j] * y + u[i] * f[j] * z;
        write(part, m, c - m * c + f * (all * size));
    };
    const auto& to = swellShown_;
    if (to.ribs != 0 && b.spine[3] >= 0) swells(Anatomy::Ribs, b.spine[3], 2.4f, to.ribs, .42f * to.ribs, mix(.5f, .2f, herself()) * to.ribs);
    if (to.belly != 0 && b.spine[1] >= 0) swells(Anatomy::Belly, b.spine[1], 2, to.belly, .25f * to.belly, 0);
    if (to.rise != 0) for (int s = 0; s < 2; ++s) {
        if (b.clavicle[s] < 0 || b.upperArm[s] < 0 || b.forearm[s] < 0) continue;
        const btVector3 root = partNow_[Anatomy::CollarL + s] * a.rest[size_t(b.clavicle[s])].getOrigin(), joint = partNow_[Anatomy::ArmL + s] * a.rest[size_t(b.upperArm[s])].getOrigin(), &elbow = elbowNow_[s];
        const btVector3 high = partNow_[Anatomy::Ribs].getBasis() * a.up * (to.rise * size), low = high * .35f;
        // Short bones or a folded elbow must not turn a small lift into a large shear of the sleeve.
        const float span2 = std::min((joint - root).length2(), (elbow - joint).length2());
        if (span2 < .01f) continue;
        const float gain = std::min(1.f, .04f * std::sqrt(span2) / std::max(.001f, high.length()));
        auto along = [&](size_t part, const btVector3& from, const btVector3& till, const btVector3& d0, const btVector3& d1) {
            const btVector3 way = till - from, d = (d1 - d0) * gain; const float l = way.length2(); if (l < .01f) return;
            btMatrix3x3 m = btMatrix3x3::getIdentity(); for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) m[i][j] += d[i] * way[j] / l;
            write(part, m, d0 * gain - d * (from.dot(way) / l));
        };
        along(size_t(Anatomy::CollarL + s), root, joint, low, high); along(size_t(Anatomy::ArmL + s), joint, elbow, high, btVector3(0, 0, 0));
    }
    return used;
}
InstanceLife::Front InstanceLife::chestFront() const {
    const auto& a = *anatomy_; const float size = a.height / 65; const btTransform& now = partNow_[Anatomy::Ribs]; const btMatrix3x3& r = now.getBasis();
    return {now * (a.rest[size_t(a.bones.spine[3])].getOrigin() - a.forward * (2.4f * size)), r * a.forward, r * a.left, r * a.up, a.front[0], {a.side[0], a.side[1]}, {a.from[0], a.from[1]}, a.neckAt, size};
}
bool InstanceLife::Front::holds(const btVector3& at, float& r, float& b, btVector3& goes) const {
    const btVector3 d = (at - from) / size; const float x = d.dot(f), y = std::fabs(d.dot(l)), z = d.dot(u);
    if (x < 1.3f || z < low[1] - 1.2f || z > neck + 1.3f || y > 1.4f * std::max(side[0], side[1])) return false;
    goes = at - f * (std::max(0.f, x - front) * size);
    // Whatever is ahead of the breastbone's middle, as the skin there goes: from the neck down to where the ribs begin with them, below that to
    // the waist with the belly.
    const auto beside = [&](float skin) { return 1 - smooth((y - .8f * skin) / (.6f * skin)); };
    const float ahead = smooth((x - 1.3f) / 1.4f), ribs = smooth((z - low[0] + 1.2f) / 2.4f);
    r = ahead * beside(side[0]) * ribs * (1 - smooth((z - neck - .1f) / 1.2f)); b = ahead * beside(side[1]) * (1 - ribs) * smooth((z - low[1] + 1.2f) / 2.4f);
    return r + b > .01f;
}
InstanceLife::Rows InstanceLife::ridden(const Rows& m, const btVector3& p) {
    Rows out{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0};
    for (size_t i = 0; i < 3; ++i) out[i * 4 + 3] = m[i * 4] * p.x() + m[i * 4 + 1] * p.y() + m[i * 4 + 2] * p.z() + m[i * 4 + 3] - p[int(i)];
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------------
// The body's springs

int InstanceLife::limbBone(int limb) const {
    const auto& b = anatomy_->bones;
    switch (limb) {
    case LimbPelvis: return b.pelvis; case LimbSpine: return b.spine[0]; case LimbSpine1: return b.spine[1]; case LimbSpine2: return b.spine[2];
    case LimbNeck: return b.neck; case LimbHead: return b.head; case LimbClavicleL: return b.clavicle[0]; case LimbClavicleR: return b.clavicle[1];
    case LimbArmL: return b.upperArm[0]; case LimbArmR: return b.upperArm[1]; case LimbForearmL: return b.forearm[0]; case LimbForearmR: return b.forearm[1];
    case LimbHandL: return b.hand[0]; case LimbHandR: return b.hand[1];
    default: return -1;
    }
}
namespace {
// EEER's hit lean (the same author's add-on): 30 ms to half of the goal, a quarter of overshoot at a tenth of a second.
constexpr float BendRate = 4.f * Turn, BendDamping = .42f, KickGain = .6f, BendHold = .1f, BendBack = 2.1f, Lever = 14.f;
// How far a limb goes at most, however many blows there are: the trunk as far as a back bends.
constexpr float BendCap[] = {11, 15, 18, 20, 18, 34, 22, 22, 46, 46, 42, 42, 30, 30};
}
void InstanceLife::push(Limb limb, const btVector3& goal, const btVector3& kick) {
    static_assert(std::size(BendCap) == LimbCount);
    auto& b = bends_[limb];
    b.goal = softly(b.goal + goal, BendCap[limb]); b.speed = softly(b.speed + kick * (BendRate * KickGain), BendCap[limb] * BendRate);
    bendHold_ = BendHold; bent_ = true;
}
void InstanceLife::sink(const btVector3& goal, const btVector3& kick) {
    sink_.goal = softly(sink_.goal + goal, 7.f); sink_.speed = softly(sink_.speed + kick * (BendRate * KickGain), 7 * BendRate);
    bendHold_ = BendHold; bent_ = true;
}
// A blow bends the body away from it, about the hips for one in the trunk, about the limb's own root for one in a limb; what
// is above lags behind, so the head whips. A leg that is struck gives way: the hips sink towards it over planted feet, and the
// knees bend by themselves.
void InstanceLife::flinch(float strength, const btVector3& direction, int bone) {
    if (animated_.empty()) return;
    if (bone < 0 || size_t(bone) >= animated_.size()) bone = -1;       // Lua names any of 256, a carrier has fewer
    const auto& b = anatomy_->bones;
    const float feeling = shared().settings.feeling;
    if (feeling <= 0) return;
    const btMatrix3x3 body = frame(), in = body.transpose();
    btVector3 d = in * direction;
    if (d.length2() < 1e-6f) d = btVector3(-1, chance(-.4f, .4f), 0);
    d.normalize(); woundBone_ = bone; woundFace_ = -d;
    auto at = [&](int k) { return k >= 0 ? in * (animated_[size_t(k)].getOrigin() - animated_[size_t(b.pelvis)].getOrigin()) : btVector3(0, 0, 0); };
    const float size = anatomy_->height / 65, mag = 42 * (.12f + .88f * std::pow(unit(strength), .7f)) * std::min(1.25f, feeling);
    auto is = [&](std::initializer_list<int> l) { return bone >= 0 && std::find(l.begin(), l.end(), bone) != l.end(); };
    // Where on the bone: not told, so somewhere on it.
    btVector3 hit = at(bone >= 0 ? bone : b.spine[2]) + btVector3(0, chance(-2.6f, 2.6f), chance(-2.f, 2.f)) * size;
    auto torque = [&](const btVector3& pivot, float least) { const btVector3 t = (hit - pivot).cross(d); const float l = t.length(); return l < 1e-4f ? btVector3(0, 0, 0) : t * (std::clamp(l / (Lever * size), least, 1.f) / l); };
    const btVector3 none(0, 0, 0), bend(0, 1, 0), lean(1, 0, 0), twist(0, 0, 1);
    if (body_ != Body::Living) {
        // The physics moves the rest of a ragdoll: only what the drawn head may add.
        const btVector3 w = torque(at(b.neck), .35f) * std::min(mag, 9.f);
        push(LimbHead, none, w * .5f);
        return;
    }
    if (is({b.neck, b.head, b.eye[0], b.eye[1]})) {
        const btVector3 w = torque(at(b.neck), .6f) * mag;
        push(LimbHead, w * .5f, w * .85f); push(LimbNeck, w * .3f, w * .42f); push(LimbSpine2, w * .2f, w * .16f); push(LimbSpine1, w * .14f, none); push(LimbSpine, w * .06f, none);
        push(LimbArmL, none, w * -.14f); push(LimbArmR, none, w * -.14f);
        sink(btVector3(d.x() * 1.7f, d.y() * 1.7f, -.8f) * (mag / 42), btVector3(d.x(), d.y(), 0) * (mag / 42));
    } else if (is({b.upperArm[0], b.forearm[0], b.hand[0], b.upperArm[1], b.forearm[1], b.hand[1]})) {
        const int s = is({b.upperArm[0], b.forearm[0], b.hand[0]}) ? 0 : 1;
        // The shoulder is thrown back with it, the trunk turns after it, the head follows late.
        const btVector3 w = torque(at(b.upperArm[s]), .5f) * mag, t = torque(none, .8f) * (mag * .62f);
        push(s ? LimbClavicleR : LimbClavicleL, w * .28f, w * .28f); push(s ? LimbArmR : LimbArmL, w * .6f, w * .78f);
        push(s ? LimbForearmR : LimbForearmL, w * .3f, w * -.25f); push(s ? LimbHandR : LimbHandL, w * .12f, w * -.2f);
        push(LimbPelvis, t * .12f, t * .1f); push(LimbSpine, t * .2f, t * .18f); push(LimbSpine1, t * .3f, t * .3f); push(LimbSpine2, t * .38f, t * .4f);
        push(LimbHead, twist * ((s ? -1.f : 1.f) * .1f * mag), t * -.55f); push(LimbNeck, none, t * -.25f); push(s ? LimbArmL : LimbArmR, none, t * -.3f);
        sink(btVector3(d.x() * 2.1f, d.y() * 2.1f, -1.f) * (mag / 42), btVector3(d.x(), d.y(), 0) * (1.1f * mag / 42));
    } else if (is({b.thigh[0], b.calf[0], b.foot[0], b.thigh[1], b.calf[1], b.foot[1]})) {
        const int s = is({b.thigh[0], b.calf[0], b.foot[0]}) ? 0 : 1;
        const float side = s ? -1.f : 1.f, k = mag / 30;
        sink(btVector3(.5f, side * 1.6f, -3.1f) * k, btVector3(0, side * .9f, -2.2f) * k);
        push(LimbPelvis, lean * (-side * .16f * mag), lean * (-side * .26f * mag));
        push(LimbSpine, bend * (.12f * mag) + lean * (side * .08f * mag), none); push(LimbSpine1, bend * (.15f * mag) + lean * (side * .06f * mag), none);
        push(LimbSpine2, bend * (.12f * mag), none); push(LimbHead, bend * (.1f * mag), bend * (-.16f * mag));
    } else if (is({b.pelvis, b.spine[0], b.spine[1]})) {
        // Into the belly: she folds over it.
        const btVector3 w = torque(none, .35f) * (mag * .5f); const float fold = mag * .95f;
        push(LimbPelvis, bend * (-.14f * fold), w * .1f); push(LimbSpine, bend * (.28f * fold), w * .3f); push(LimbSpine1, bend * (.36f * fold), w * .36f);
        push(LimbSpine2, bend * (.28f * fold), w * .3f); push(LimbNeck, bend * (.08f * fold), w * -.2f); push(LimbHead, bend * (.16f * fold), w * -.25f);
        push(LimbClavicleL, bend * (.1f * fold), none); push(LimbClavicleR, bend * (.1f * fold), none); push(LimbArmL, bend * (-.3f * fold), none); push(LimbArmR, bend * (-.3f * fold), none);
        sink(btVector3(d.x() * 1.6f - 1.f, d.y() * 1.6f, -1.9f) * (mag / 42), btVector3(d.x(), d.y(), 0) * (1.9f * mag / 42));
    } else {
        // One shoulder is always thrown back further than the other: a blow straight at the one who looks would else hide itself.
        btVector3 w = torque(none, .85f) * mag; const float turn = std::fabs(w.z()) > .05f * mag ? w.z() : (chance() < .5f ? -.05f : .05f) * mag;
        w.setZ(std::copysign(std::clamp(std::fabs(turn) * 2.2f, .28f * mag, .6f * mag), turn));
        push(LimbPelvis, w * .06f, w * .06f); push(LimbSpine, w * .2f, w * .2f); push(LimbSpine1, w * .3f, w * .3f); push(LimbSpine2, w * .34f, w * .34f);
        push(LimbNeck, w * .04f, w * -.32f); push(LimbHead, w * .04f, w * -.5f);
        const bool right = w.z() * (d.x() < 0 ? 1.f : -1.f) < 0;   // the shoulder that faces the shot recoils most
        push(right ? LimbClavicleR : LimbClavicleL, w * .22f, w * .22f); push(right ? LimbClavicleL : LimbClavicleR, w * .08f, w * .08f);
        // The arms stay behind and fly out.
        push(LimbArmL, lean * (.24f * mag), w * -.26f + lean * (.34f * mag)); push(LimbArmR, lean * (-.24f * mag), w * -.26f - lean * (.34f * mag));
        push(LimbForearmL, none, w * -.34f); push(LimbForearmR, none, w * -.34f); push(LimbHandL, none, w * -.3f); push(LimbHandR, none, w * -.3f);
        sink(btVector3(d.x() * 2.6f, d.y() * 2.6f, -2.1f) * (mag / 42), btVector3(d.x(), d.y(), -.6f) * (1.6f * mag / 42));
    }
}
void InstanceLife::bends(float dt, const btMatrix3x3& body) {
    if (!bent_) return;
    bendHold_ -= dt;
    const float back = bendHold_ < 0 ? std::exp(-BendBack * dt) : 1.f;
    const int steps = std::max(1, int(std::ceil(dt * 120))); const float h = dt / float(steps);
    bool moving = false;
    auto spring = [&](Bend& b, float rate, float damping) {
        const float k = rate * rate, c = 2 * damping * rate;
        b.goal *= back;
        for (int i = 0; i < steps; ++i) { b.speed += ((b.goal - b.at) * k - b.speed * c) * h; b.at += b.speed * h; }
        if (b.at.length2() + b.goal.length2() < 1e-4f && b.speed.length2() < 1e-2f) { b = Bend{}; return; }
        moving = true;
    };
    // The trunk is heavy: slower and all but without a bounce, or long hair flies over her head. Head and arms whip.
    for (int i = 0; i < LimbCount; ++i) if (auto& b = bends_[size_t(i)]; b.at.length2() + b.goal.length2() + b.speed.length2() > 0) { if (i <= LimbSpine2) spring(b, BendRate * .82f, .66f); else spring(b, BendRate, BendDamping); }
    if (sink_.at.length2() + sink_.goal.length2() + sink_.speed.length2() > 0) spring(sink_, BendRate * .82f, .8f);
    bent_ = moving;
    // The trunk and the limbs with the chest's share, head and neck also where only the head is hers: a body that has just fallen
    // to the physics keeps the head's whip and loses the lean, softly.
    const float trunk = presence_ * share_[4], head = std::max(trunk, presence_ * share_[3]);
    for (int i = 0; i < LimbCount; ++i) {
        const float share = i == LimbHead || i == LimbNeck ? head : trunk;
        if (share > 0 && bends_[size_t(i)].at.length2() > 1e-6f) addTurn(limbBone(i), turnOf(body * within(bends_[size_t(i)].at, 60) * share));
    }
    if (turned_[size_t(anatomy_->bones.pelvis)]) plant_ = true;     // hips that tilt take no feet with them
    if (trunk > 0 && sink_.at.length2() > 1e-6f) {
        const btVector3 way = body * within(sink_.at, 9) * (trunk * anatomy_->height / 65);
        shift_ += animated_[size_t(anatomy_->bones.pelvis)].getBasis().transpose() * way; plant_ = true; anyTurn_ = true;
    }
}

// A person who stands does it on one leg more than on the other, and changes over every ten seconds or so: the hips go aside over
// planted feet and tilt towards the free leg, whose knee gives; the shoulders tilt the other way, the head stays level. Not while
// she goes somewhere, sits or crouches; little with a weapon in her hands or when she is tense.
void InstanceLife::stand(float dt, const btMatrix3x3& body) {
    const auto& a = *anatomy_; const auto& b = a.bones; const auto& all = shared().settings;
    weightIn_ -= dt;
    if (weightIn_ <= 0) {
        const float now = weightGoal_, side = now != 0 ? (now > 0 ? 1.f : -1.f) : chance() < .5f ? 1.f : -1.f, dice_ = chance();
        weightGoal_ = dice_ < .62f || now == 0 ? -side * chance(.6f, 1.f) : dice_ < .82f ? chance(-.12f, .12f) : side * chance(.45f, 1.f);
        weightIn_ = span(10.f * mix(1.35f, .75f, unit(temper_[Lively] + nature_[Lively])), .4f, 5.f, 22.f);
    }
    weight_.to(weightGoal_, 2.5f, dt);
    if (b.foot[0] < 0 || b.foot[1] < 0 || b.thigh[0] < 0 || b.calf[0] < 0) return;
    const btVector3& hips = animated_[size_t(b.pelvis)].getOrigin(); const float floor_ = std::min(animated_[size_t(b.foot[0])].getOrigin().z(), animated_[size_t(b.foot[1])].getOrigin().z());
    const float usual = a.rest[size_t(b.pelvis)].getOrigin().z() - std::min(a.rest[size_t(b.foot[0])].getOrigin().z(), a.rest[size_t(b.foot[1])].getOrigin().z());
    const float upright = unit(((hips.z() - floor_) / std::max(usual, 1.f) - .78f) / .12f), tense = std::max({mood_[Fear], mood_[Strain], mood_[Anger] * .7f, shock_, mood_[Pain] * .6f});
    const bool armed = grip_[0] == Grip::Grip || grip_[1] == Grip::Grip || grip_[0] == Grip::Support || grip_[1] == Grip::Support;
    const float much = presence_ * share_[4] * herself() * std::min(1.3f, all.idle) * (1 - moving_) * upright * (armed ? .35f : 1.f) * (1 - .75f * unit(tense)) * smooth(mood_[Awake]);
    if (much < .02f) return;
    const float x = weight_.at + .10f * wander(seed_ + 81, clock_ * .37f), y = .22f * wander(seed_ + 82, clock_ * .29f), size = a.height / 65;
    const btVector3 f = body.getColumn(0), way = body * btVector3(y, x * 1.15f, -std::fabs(x) * .22f) * (much * size);
    shift_ += animated_[size_t(b.pelvis)].getBasis().transpose() * way; plant_ = true; anyTurn_ = true;
    const float d = x * much * Degree;
    addTurn(b.pelvis, about(f, 3.f * d)); addTurn(b.spine[1], about(f, -1.8f * d)); addTurn(b.spine[2], about(f, -1.7f * d)); addTurn(b.spine[3], about(f, -1.2f * d)); addTurn(b.neck, about(f, .9f * d)); addTurn(b.head, about(f, .8f * d));
}

// What she feels is in how she carries herself, seen from where no face is: bent over a pain, drawn back from what she fears, the
// shoulders down when she is tired or sad and up when she strains. It comes and goes slowly, over the feet that stay.
void InstanceLife::carry(float dt, const btMatrix3x3& body) {
    // forward, aside (to the side of the wound), turned (from whom she looks at), shoulders up, shoulders forward: degrees; hips
    // down; the forearms in, degrees
    static constexpr struct { Mood mood; float forward, aside, turned, up, front, down, in; } Bearings[] = {
        {Pain, 15, 8, 0, 4, 9, 2.6f, 20}, {Fear, -9, 0, 9, 12, 8, 1.8f, 34}, {Sad, 10, 0, 0, -8, 9, .5f, 0}, {Tired, 9, 3, 0, -10, 6, 1.f, 0}, {Joy, -5, 0, 0, 2, -7, 0, 6}, {Anger, 8, 0, 0, 4, -3, .7f, 10},
        {Strain, 8, 0, 0, 9, 5, 1.4f, 14}, {Effort, 6, 0, 0, 7, 3, .8f, 8}, {Curious, 7, 0, 0, 0, 0, 0, 0}, {Shy, 3, 0, 13, 7, 9, .5f, 26}, {Relief, 1, 0, 0, -6, 1, 0, 0}, {Surprise, -7, 0, 0, 8, 0, .5f, 16}, {Shiver, 8, 0, 0, 12, 12, 1.6f, 38}};
    const auto& a = *anatomy_; const auto& b = a.bones; const auto& all = shared().settings;
    std::array<float, 7> want{}; float sum = 0;
    const float wound = woundBone_ >= 0 && size_t(woundBone_) < animated_.size() ? std::clamp((body.transpose() * (animated_[size_t(woundBone_)].getOrigin() - animated_[size_t(b.pelvis)].getOrigin())).y() / (6 * a.height / 65), -1.f, 1.f) : 0.f;
    const float from = headYaw_.at > 6 ? -1.f : headYaw_.at < -6 ? 1.f : dice(seed_, 61) < .5f ? -1.f : 1.f;
    for (const auto& c : Bearings) {
        const float h = unit(mood_[c.mood]); if (h < .02f) continue;
        const float v = h * h * (3 - 2 * h); sum += v;
        const float add[7] = {c.forward, c.aside * (c.mood == Tired ? weight_.at : wound), c.turned * from, c.up, c.front, c.down, c.in};
        for (int i = 0; i < 7; ++i) want[size_t(i)] += add[i] * v;
    }
    const float much = std::min(1.3f, all.feeling) * smooth(mood_[Awake]) * (1 - .55f * moving_) / std::max(1.f, sum);
    float any = 0;
    for (int i = 0; i < 7; ++i) { auto& at = bearing_[size_t(i)]; const float to = want[size_t(i)] * much; at = fresh_ ? to : approach(at, to, std::fabs(to) > std::fabs(at) ? 3.2f : 1.7f, dt); any += std::fabs(at); }
    const float k = presence_ * share_[4] * herself();
    if (any < .15f || k <= 0) return;
    const btVector3 f = body.getColumn(0), l = body.getColumn(1), u = body.getColumn(2); const float d = k * Degree, forward = bearing_[0] * d, aside = -bearing_[1] * d, turned = bearing_[2] * d;
    // Bent in the back, not in the hips; the head stays nearer to level than what it sits on.
    addTurn(b.spine[0], about(l, .22f * forward) * about(f, .25f * aside)); addTurn(b.spine[1], about(l, .33f * forward) * about(f, .4f * aside) * about(u, .4f * turned)); addTurn(b.spine[2], about(l, .45f * forward) * about(f, .35f * aside) * about(u, .6f * turned));
    addTurn(b.neck, about(l, -.3f * forward) * about(f, -.4f * aside) * about(u, -.4f * turned)); addTurn(b.head, about(l, -.35f * forward) * about(f, -.35f * aside) * about(u, -.5f * turned));
    const float up = bearing_[3] * d, front = bearing_[4] * d;
    addTurn(b.clavicle[0], about(f, up) * about(u, -front)); addTurn(b.clavicle[1], about(f, -up) * about(u, front));
    // The forearms come up before the belly, from wherever the animation has them, unless there is something in the hands.
    if (bearing_[6] > .3f) for (int s = 0; s < 2; ++s) {
        if (b.forearm[s] < 0 || b.hand[s] < 0 || grip_[s] == Grip::Grip || grip_[s] == Grip::Support || grip_[s] == Grip::Leave || reach_[s].share > 0) continue;
        const btVector3 now = (animated_[size_t(b.hand[s])].getOrigin() - animated_[size_t(b.forearm[s])].getOrigin()).normalized(), to = (body * btVector3(.75f, s ? .55f : -.55f, .3f)).normalized();
        const btVector3 axis = now.cross(to); const float sine = axis.length(), open = std::atan2(sine, now.dot(to));
        if (sine > .05f) addTurn(b.forearm[s], about(axis / sine, std::min(bearing_[6] * d * (.85f + .3f * dice(seed_, uint32_t(63 + s))), open * .7f)));
    }
    if (bearing_[5] > .02f) { shift_ += animated_[size_t(b.pelvis)].getBasis().transpose() * u * (-bearing_[5] * k * a.height / 65); plant_ = true; anyTurn_ = true; }
}

// ---------------------------------------------------------------------------------------------------------------------------
// What happens to her

InstanceLife::Act& InstanceLife::begin(Event kind, float strength, float length) {
    // The one of its kind that still runs, a free one, else the one nearest its end.
    Act* best = nullptr; float left = 1e9f;
    for (auto& a : acts_) if (a.kind == kind) { best = &a; break; }
    if (!best) for (auto& a : acts_) { const float l = a.kind == Event::Count ? -1.f : a.length - a.age; if (l < left) { left = l; best = &a; } }
    *best = Act{kind, 0, length, strength, chance() < .5f ? -1.f : 1.f, 0};
    return *best;
}
void InstanceLife::happen(Event kind, float s, const btVector3* direction, int bone, int seed, float air, float seconds) {
    if (lifeless() && (kind == Event::Lift || kind == Event::Release || kind == Event::Drop)) return;
    const bool flesh = kind == Event::Hit || kind == Event::Land, nerves = kind == Event::Press || kind == Event::Nerve || kind == Event::Stiff;
    if (failed() || (body_ == Body::Dead && kind != Event::Death && !flesh && !nerves)) return;
    s = unit(s); quiet_ = false; settled_ = 0;
    if (seed >= 0) rng_ = scramble(uint32_t(seed) * 7919u + seed_ + uint32_t(kind) * 131u) | 1;
    const btVector3 way = direction ? *direction : btVector3(0, 0, 0);
    const btVector3 none(0, 0, 0);
    const bool living = body_ == Body::Living;
    if (!living && (kind == Event::Hit || kind == Event::Land || kind == Event::Faint || kind == Event::Death))
        fingersReact(kind, s, bone);
    // Nobody is there who could feel it.
    if (lifeless() && (flesh || kind == Event::Press)) { strike(kind, s, way, bone, unit(air), seconds); if (kind != Event::Press) return; }
    switch (kind) {
    case Event::Press: begin(kind, s, 1.25f); break;
    case Event::Nerve: {
        const auto& b = anatomy_->bones; const auto below = [&](int of) { for (int k = bone, n = 0; k >= 0 && size_t(k) < anatomy_->parent.size() && n < 8; k = anatomy_->parent[size_t(k)], ++n) if (k == of) return true; return false; };
        for (int q = 0; q < 2; ++q) {
            const bool hand = b.hand[q] >= 0 && below(b.hand[q]);
            if (!hand && (bone < 0 || bone != b.forearm[q])) continue;
            // One finger or two beside each other; from the forearm all of them a little.
            const int first = 1 + int(chance() * 3.99f);
            const uint8_t mask = uint8_t(hand ? 1u << first | (chance() < .6f ? 1u << std::min(4, first + 1) : 0u) : 0x1fu);
            nerve_[q] = Nerve{0, hand ? .14f + .86f * s : .10f + .40f * s, mask, .012f, chance(.70f, 1.2f), chance(-.035f, .035f)};
        }
        if (bone >= 0 && (bone == b.head || bone == b.neck)) { auto& n = chance() < .6f ? lidNerve_ : lipNerve_; if (n.age < 0) n = Nerve{0, .14f + .86f * s, uint8_t(chance() < .5f ? 1 : 2)}; }
        break;
    }
    case Event::Stiff: stiffAt_ = 0; stiffFor_ = std::max(.6f, 5 * s); break;
    case Event::Gulp:
        // The last one: the mouth opens under water, the chest shudders, and it is over.
        begin(kind, s, 1.5f); holding_ = false; shock_ = 0;
        draw({{1.05f, .13f, 0, true}, {.75f, .16f, 0, false}, {.98f, .15f, 0, true}, {.7f, .2f, 0, false}, {.8f, .14f, 0, true}, {.45f, .9f, 1, false}, {.4f, 1.5f, 0, false}});
        break;
    case Event::Hit: {
        // One performance for a volley; a later blow gets a face of its own.
        for (auto& a : acts_) if (a.kind == Event::Hit && a.age < .28f) { a.length = std::max(a.length, a.age + .8f + .7f * s); a.strength = std::min(1.f, std::max(a.strength, s) + .1f); shock_ = unit(shock_ + .15f * s); flinch(s * .6f, way, bone); return; }
        float w[4] = {.5f - .26f * s, .27f, .17f, .06f + .33f * s};
        if (lastFace_ < 4) w[lastFace_] *= .2f;
        float pick = chance() * (w[0] + w[1] + w[2] + w[3]);
        uint8_t style = 0;
        while (style < 3 && pick >= w[style]) pick -= w[style++];
        lastFace_ = style;
        const float length = living ? .95f + 1.1f * s : 1.9f + 1.5f * s + chance(.12f, .58f);
        auto& a = begin(kind, s, length + (style == 3 ? .25f : 0.f)); a.style = style;
        blinkAt_ = -1; shock_ = unit(shock_ + .3f + .5f * s); exertion_ = unit(exertion_ + .16f + .2f * s);
        // The breath stops, then comes in.
        draw({{std::max(.25f, volume_), .06f, 0, false}, {std::max(.2f, volume_), .22f + .35f * s, 0, false}, {.75f + .35f * s, .3f, 0, true}, {.05f, .7f, 1, false}});
        flinch(s, way, bone);
        turnIn_ = std::min(turnIn_, .3f);
        break;
    }
    case Event::Startle: case Event::Miss: {
        begin(kind, s, .75f + .6f * s);
        blinkAt_ = -1; blink(1, .8f); shock_ = unit(shock_ + .25f * s); exertion_ = unit(exertion_ + .12f * s);
        draw({{.85f, .2f, 0, true}, {.85f, .25f + .35f * s, 0, false}, {.05f, .9f, 1, false}});
        if (animated_.empty()) break;
        const btMatrix3x3 in = frame().transpose(); btVector3 d = in * way;
        if (d.length2() > 1e-6f) d.normalize();
        // Chin in, shoulders up, away from it, the knees a little.
        const float m = (living ? 1.f : .5f) * (.45f + .55f * s) * shared().settings.feeling * mix(.8f, 1.25f, temper_[Timid]);
        const btVector3 off = btVector3(0, 0, 1).cross(d) * (7 * m);
        push(LimbHead, btVector3(0, 5 * m, 0) + off * .5f, btVector3(0, 9 * m, 0) + off * .6f);
        if (!living) break;
        push(LimbNeck, btVector3(0, -2 * m, 0), none); push(LimbSpine2, btVector3(0, 3.5f * m, 0) + off * .35f, off * .4f); push(LimbSpine1, btVector3(0, 3 * m, 0) + off * .25f, off * .25f);
        push(LimbClavicleL, btVector3(13 * m, 0, 0), btVector3(12 * m, 0, 0)); push(LimbClavicleR, btVector3(-13 * m, 0, 0), btVector3(-12 * m, 0, 0));
        sink(btVector3(d.x() * .8f, d.y() * .8f, -1.5f) * m, btVector3(0, 0, -1.2f * m));
        break;
    }
    case Event::Land:
        begin(kind, s, living ? .7f + .7f * s : 1.2f + 1.4f * s);
        blinkAt_ = -1; shock_ = unit(shock_ + .35f * s); exertion_ = unit(exertion_ + .15f * s);
        draw({{-.12f, .1f, 1, false}, {-.12f, .25f + .6f * s, 0, false}, {.5f, .22f, 0, true}, {.35f, .12f, 0, false}, {.95f, .35f, 0, true}, {0, .8f, 1, false}});
        if (living) { sink(btVector3(0, 0, -2.6f * s), btVector3(0, 0, -3.f * s)); push(LimbSpine1, btVector3(0, 7 * s, 0), btVector3(0, 8 * s, 0)); push(LimbHead, btVector3(0, 3 * s, 0), btVector3(0, 8 * s, 0)); }
        else push(LimbHead, none, btVector3(chance(-4.f, 4.f), chance(-4.f, 4.f), 0) * s);
        break;
    case Event::Lift:
        begin(kind, s, 1.1f + .5f * s);
        draw({{.8f, .28f, 0, true}, {.78f, .3f + .4f * s, 0, false}, {.1f, .8f, 1, false}});
        if (living) { push(LimbClavicleL, btVector3(6 * s, 0, 0), none); push(LimbClavicleR, btVector3(-6 * s, 0, 0), none); }
        break;
    case Event::Release:
        begin(kind, s, 1.8f);
        draw({{std::max(volume_, .55f), .25f, 0, true}, {-.03f, 1.3f, 1, false}, {0, .5f, 0, false}});
        shock_ *= .5f; blink(1, 1.5f);
        if (living) { push(LimbClavicleL, btVector3(-3 * s, 0, 0), none); push(LimbClavicleR, btVector3(3 * s, 0, 0), none); push(LimbHead, btVector3(0, 3.5f * s, 0), none); }
        break;
    case Event::Cold:
        begin(kind, s, 1.6f);
        cold_ = std::max(cold_, 3 + 5 * s); shock_ = unit(shock_ + .3f * s);
        draw({{1.05f, .26f, 0, true}, {.95f, .3f, 0, false}, {1.1f, .14f, 0, true}, {.9f, .16f, 0, false}, {1.1f, .14f, 0, true}, {.2f, .5f, 1, false}});
        if (living) { push(LimbClavicleL, btVector3(11 * s, 0, 0), btVector3(9 * s, 0, 0)); push(LimbClavicleR, btVector3(-11 * s, 0, 0), btVector3(-9 * s, 0, 0)); }
        break;
    case Event::Air:
        begin(kind, s, 2.f); exertion_ = unit(exertion_ + .35f * s);
        draw({{1.25f, .55f, 0, true}, {.1f, .5f, 1, false}, {1.05f, .45f, 0, true}, {.05f, .6f, 1, false}});
        blinkAt_ = -1; blink(1, .9f); blinkAgain_ = true;
        if (s > .6f) begin(Event::Cough, s, 1.5f).age = -1.3f;
        break;
    case Event::Cough: begin(kind, s, 1.05f + .5f * s); draw({{.6f, .3f, 0, true}, {.2f, .1f, 1, false}, {.3f, .2f, 0, true}, {-.05f, .1f, 1, false}, {.3f, .25f, 0, true}, {0, .5f, 1, false}}); break;
    case Event::Gasp: begin(kind, s, .9f); draw({{.7f + .35f * s, .26f, 0, true}, {.65f + .35f * s, .25f, 0, false}, {.05f, .9f, 1, false}}); break;
    case Event::Sigh: begin(kind, s, 3.4f); sighIn_ = chance(70.f, 200.f); draw({{.8f + .4f * s, 1.25f, 0, true}, {.8f + .4f * s, .1f, 0, false}, {-.06f, 1.9f, 1, false}, {0, .8f, 0, false}}); break;
    case Event::Yawn: begin(kind, s, 4.8f); draw({{.7f, 1.2f, 0, true}, {1.3f, 1.2f, 0, true}, {1.3f, .5f, 0, false}, {-.05f, 1.6f, 1, false}, {0, 1.f, 0, false}}); break;
    case Event::Sob: begin(kind, s, 1.7f); draw({{.35f, .15f, 0, true}, {.3f, .1f, 0, false}, {.6f, .15f, 0, true}, {.55f, .1f, 0, false}, {.9f, .18f, 0, true}, {0, 1.f, 1, false}}); break;
    case Event::Laugh: begin(kind, s, 1.3f + 1.2f * s); draw({{.7f, .25f, 0, true}, {.45f, .12f, 1, false}, {.52f, .08f, 0, false}, {.32f, .12f, 1, false}, {.4f, .08f, 0, false}, {.2f, .12f, 1, false}, {.28f, .08f, 0, false}, {.05f, .3f, 1, false}, {.6f, .5f, 0, true}, {0, 1.f, 1, false}}); break;
    case Event::Swallow: begin(kind, s, .7f); break;
    case Event::Nod: begin(kind, s, .95f); break;
    case Event::Shake: begin(kind, s, 1.25f); break;
    case Event::Tilt: begin(kind, s, 1.7f); break;
    case Event::Blink: blink(1, mix(1.f, 1.6f, s)); break;
    case Event::Wink: begin(kind, s, .6f); break;
    case Event::Faint:
        // The server eases the awake channel across the handover. This cue is a catch and release of breath,
        // not an instruction to discard that fade (especially when this event precedes a mood update).
        begin(kind, s, 1.95f);
        draw({{std::max(.25f, volume_), .25f, 0, true}, {.36f, .32f, 0, true}, {-.03f, 1.8f, 1, false}, {0, .55f, 0, false}});
        break;
    case Event::Wake: setMood(Awake, 1); begin(kind, s, 2.4f); draw({{.9f, .7f, 0, true}, {.05f, 1.2f, 1, false}}); break;
    case Event::Death:
        want_[Awake] = 0; dying_ = true; begin(kind, s, 3.f); shock_ = 0; dies(); dead_ = 0;
        draw({{.35f, .5f, 0, true}, {.3f, .25f, 0, false}, {-.1f, 2.2f, 1, false}});
        break;
    case Event::Effort:
        // One short pull: the breath held, then let go.
        begin(kind, s, .6f + .5f * s); exertion_ = unit(exertion_ + .12f * s);
        draw({{.7f, .16f, 0, true}, {.72f, .25f + .3f * s, 0, false}, {.05f, .45f, 1, false}});
        break;
    case Event::Drop:
        begin(kind, s, 1.f); exertion_ = unit(exertion_ + .08f * s);
        draw({{.95f, .22f, 0, true}, {.95f, .5f, 0, false}, {.1f, .7f, 1, false}});
        break;
    default: break;
    }
}

// Nearly half of them shut their eyes, a third all but, the rest keep them half open; an open pair parts a little. Never wide, and
// not open at all in a face whose eyes cannot lose their light: they would look at one.
void InstanceLife::dies() {
    const float d = dice(seed_, 51), e = dice(seed_, 53); const bool dull = anatomy_->has(KeyDull);
    deadLids_ = !dull || d < .55f ? 1.f : d < .88f ? mix(.87f, .98f, e) : mix(.62f, .79f, e); deadPart_ = 1.5f + 2 * dice(seed_, 52);
}
void InstanceLife::Swing::step(float hertz, float damp, float dt) {
    const float w = 2 * SIMD_PI * hertz;
    for (float left = dt; left > 1e-6f;) { const float h = std::min(left, 1 / 240.f); speed += (w * w * (rest - at) - 2 * damp * w * speed) * h; at += speed * h; left -= h; }
}
// Use how far the face points into the floor, not a binary "face down" test. A head
// resting on one cheek still has room to turn and its other lid and brow are free.
float InstanceLife::floorPressure() const {
    const float down = -headNow_.getBasis()[2].dot(anatomy_->forward);
    return smooth((down - .26f) / .74f);
}
// A blow to whoever is not there any more. How much of it comes to the face goes by where it lands; the soft parts stay behind the
// bone, so they set off against it: the jaw drops, the lids part or fall, the cheek away from the blow swings out, the eyes roll.
void InstanceLife::strike(Event kind, float s, const btVector3& way, int bone, float air, float seconds) {
    const auto& b = anatomy_->bones; float power = .62f;
    for (int k = bone, n = 0; k >= 0 && size_t(k) < anatomy_->parent.size() && n < 32; k = anatomy_->parent[size_t(k)], ++n) {
        if (k == b.head || k == b.neck) { power = 1; break; }
        if (k == b.spine[2] || k == b.spine[3] || k == b.clavicle[0] || k == b.clavicle[1]) { power = .8f; break; }
        if (k == b.pelvis || k == b.spine[0] || k == b.spine[1]) { power = .62f; break; }
        if (k == b.hand[0] || k == b.hand[1] || k == b.foot[0] || k == b.foot[1]) { power = .15f; break; }
        if (k == b.forearm[0] || k == b.forearm[1] || k == b.calf[0] || k == b.calf[1]) { power = .22f; break; }
        if (k == b.upperArm[0] || k == b.upperArm[1] || k == b.thigh[0] || k == b.thigh[1]) { power = .36f; break; }
    }
    const float m = power * (.4f + .6f * s) * (kind == Event::Press ? .55f : 1.f) * unit(s * 12);
    if (m > .01f) {
        btVector3 d(0, 0, 0); if (way.length2() > 1e-6f) { const btVector3 v = headNow_.getBasis().transpose() * way.normalized(); d = btVector3(v.dot(anatomy_->forward), v.dot(anatomy_->left), v.dot(anatomy_->up)); }
        const auto kick = [&](Piece p, float v, float most) { auto& f = flesh_[p]; f.speed = std::clamp(f.speed + v, -most, most); };
        const auto stay = [&](Piece p, float by, float lo, float hi) { auto& f = flesh_[p]; f.rest = std::clamp(f.rest + by * std::min(1.f, .35f + m), lo, hi); };
        // On her face the floor holds the jaw.
        const float face = floorPressure(), side = std::fabs(d.y()) > .15f ? -std::copysign(1.f, d.y()) : chance() < .5f ? -1.f : 1.f;
        // Overlap a retained pose with the first recoil. Previously the spring had closed the jaw
        // again before the slower movement had even begun. A glancing contact cannot cancel a
        // stronger hit, and a volley keeps one directional pose instead of adding new ones.
        auto& r = release_;
        const bool upgrade = m > r.power && (kind == Event::Hit || (kind == Event::Land && r.cause == Event::Press));
        if (r.age < 0 || (upgrade && kind != r.cause) || (r.age > .34f && m >= .64f * r.tail)) {
            const float scale = kind == Event::Hit ? 1.f : kind == Event::Land ? .77f : .53f;
            const float hold = scale * (chance(1.45f, 2.25f) + 1.45f * m);
            const float fade = scale * (chance(2.15f, 3.05f) + .95f * m);
            const float bias = chance(-1.f, 1.f);
            r = {0, hold, fade, m, side, r.tail, .34f + .045f * bias, .315f - .035f * bias,
                 chance(.085f, .135f), chance(.18f, .49f), kind};
        } else if (m > r.power) {
            r.power = m;
        }
        kick(Jaw, m * chance(12.f, 17.f) * (1 + .20f * std::fabs(d.z())) * (1 - .85f * face), 22); stay(Jaw, chance(-.055f, .045f), -.06f, .06f);
        // Shut lids part; lids that stand open part further or fall.
        const bool fall = lidsRest_ < .9f && chance() < .40f;
        for (int q = 0; q < 2; ++q) { kick(q ? LidR : LidL, m * (fall ? 1.f : -1.f) * chance(17.f, 25.f), 28); stay(q ? LidR : LidL, chance(-.16f, .13f), -.24f, .14f); }
        // The cheek away from the blow goes out, the other in.
        kick(CheekL, m * (side > 0 ? 1.f : -.6f) * chance(8.f, 12.f), 14); kick(CheekR, m * (side > 0 ? -.6f : 1.f) * chance(8.f, 12.f), 14); stay(CheekL, chance(-.09f, .1f), -.08f, .13f); stay(CheekR, chance(-.09f, .1f), -.08f, .13f);
        const float lift = chance() < .6f ? 1.f : -.7f; kick(BrowL, m * lift * chance(5.f, 9.f), 9); kick(BrowR, m * lift * chance(5.f, 9.f), 9); stay(BrowL, chance(-.018f, .015f), -.026f, .022f); stay(BrowR, chance(-.018f, .015f), -.026f, .022f);
        // The eyes stay behind too, and rather up than down.
        const float roll = (chance() < .5f ? -1.f : 1.f) * chance(45.f, 95.f), up = chance(60.f, 120.f);
        kick(EyeLeft, m * (-d.y() * 170 + roll), 260); kick(EyeDown, m * (d.z() * 90 - up), 190); stay(EyeLeft, chance(-4.5f, 4.5f), -7, 7); stay(EyeDown, chance(-3.f, 2.5f), -5, 4);
        fleshMoves_ = true;
    }
    if (air > .01f) { const float lasts = std::clamp(seconds > 0 ? seconds : .3f + .5f * air, .1f, 2.5f); if (airOut_.age < 0 || airOut_.age > .12f || air > airOut_.much) airOut_ = {0, lasts, air}; fleshMoves_ = true; }
}
// The face of whoever is not there: slowly, and only as far as is quiet to look at.
void InstanceLife::slacken(float dt) {
    const auto& a = *anatomy_; const float gone = 1 - smooth(mood_[Awake]);
    if (airOut_.age >= 0 && (airOut_.age += dt) > airOut_.length + 1.4f) airOut_.age = -1;
    if (release_.age >= 0) {
        auto& r = release_;
        r.age += dt;
        const float hold = 1 - .11f * smooth((r.age - .22f) / r.hold);
        const float release = 1 - smooth((r.age - r.hold) / r.fade);
        const float target = r.power * hold * release;
        r.tail = approach(r.tail, target, target > r.tail ? 19.f : 9.f, dt);
        if (r.age >= r.hold + r.fade + .3f) r = Release{};
    }
    if (fleshMoves_) {
        //                                                  jaw   lids         cheeks       brows        eyes
        static constexpr float hertz[PieceCount] = {2.1f, 3.f, 3.2f, 4.3f, 4.6f, 3.1f, 3.f, 1.25f, 1.1f}, damp[PieceCount] = {.34f, .48f, .5f, .27f, .26f, .5f, .5f, .42f, .46f};
        static constexpr float most[PieceCount] = {.8f, .75f, .75f, .42f, .42f, .32f, .32f, 24, 18};      // (a whole volley moves them no further)
        static constexpr float unseen[PieceCount] = {.004f, .004f, .004f, .004f, .004f, .004f, .004f, .1f, .1f};
        // The held pose has its own clock. Retire the nine springs as soon as the fast
        // recoil is over so the slow release can use the existing resting update rate.
        bool moves = false;
        for (size_t p = 0; p < PieceCount; ++p) { auto& f = flesh_[p]; f.step(hertz[p], damp[p], dt); if (std::fabs(f.at) > most[p]) { f.at = std::copysign(most[p], f.at); f.speed = 0; } if (std::fabs(f.at - f.rest) > unseen[p] || std::fabs(f.speed) > unseen[p] * 12) moves = true; else { f.at = f.rest; f.speed = 0; } }
        fleshMoves_ = moves;
    }
    glanced_ = btVector3(flesh_[EyeLeft].at + 3.8f * release_.side * release_.tail, flesh_[EyeDown].at - 2.4f * release_.tail, 0);
    // (The eyes of one who is out follow nothing, and are not quite still.)
    if (body_ == Body::Out) glanced_ += btVector3(3.2f * wander(seed_ + 95, clock_ * .11f), 1.6f * wander(seed_ + 96, clock_ * .09f), 0);
    // The jaw hangs from an upright head, falls open on one that lies on its back, and is shut by the floor under a face.
    const btVector3 down = headNow_.getBasis().transpose() * btVector3(0, 0, -1);
    const float open = unit(.5f - .75f * down.dot(a.forward) - .35f * down.dot(a.up)), to = gone > 0 ? gone * open * (body_ == Body::Dead ? .135f : body_ == Body::Out ? .105f : .08f) : 0.f;
    jaw_ = fresh_ ? std::max(0.f, to) : approach(jaw_, std::max(0.f, to), to > jaw_ ? 1.6f : 2.6f, dt);
    for (auto* n : {&nerve_[0], &nerve_[1], &lidNerve_, &lipNerve_})
        if (n->age >= 0 && (n->age += dt) > n->lead + n->span + 4 * std::fabs(n->ripple) + .05f) n->age = -1;
    if (stiffAt_ >= 0 && (stiffAt_ += dt) > stiffFor_) stiffAt_ = -1;
}

// What she feels, in the face. Added up, two feelings make mush: each takes a share by its square of the strength of the
// strongest, so one alone is exactly its row, two equal ones are half of each, and opposites never both show in full.
void InstanceLife::feel(Wants& f, float dt) {
    const float k = shared().settings.feeling, awake = smooth(mood_[Awake]);
    const auto& rows = feelings();
    float most = 0, sum = 0;
    for (size_t i = 0; i < FeelingCount; ++i) { const float h = unit(mood_[i]); most = std::max(most, h); sum += h * h; }
    std::array<float, WantCount> v{}; float curious = 0;
    if (sum > 1e-6f) for (size_t i = 0; i < FeelingCount; ++i) {
        const float h = unit(mood_[i]), share = most * h * h / sum * k;
        if (share < .002f) continue;
        for (size_t w = 0; w < WantCount; ++w) v[w] += rows[i].want[w] * share;
        if (i == Curious) curious = share;
    }
    // At ease a face is not empty: the lids rest, the corners of the mouth are a hair up.
    const float ease = mood_[Calm] * (1 - unit(most * 1.5f)) * std::min(1.f, k);
    v[WantSmile] += .05f * ease; v[WantCornerUp] += .025f * ease;
    // Lids that hang for long look sleepy in every feeling but sleep.
    if (mood_[Tired] < .25f) v[WantShut] = std::min(v[WantShut], .36f);
    // No two sides are alike, and always the same ones on the same character.
    for (size_t w = 0; w < WantCount; ++w) {
        const bool sided = w <= WantDown || w == WantShut || w == WantCornerUp || w == WantCornerDown;
        float tilt = sided ? (dice(seed_, 31 + uint32_t(w)) - .5f) * .24f : 0.f;
        if (w == WantUp) tilt += (dice(seed_, 29) < .5f ? -.45f : .45f) * unit(curious * 1.5f);     // one brow goes up first
        f.l[w] = v[w] * (1 + tilt) * awake; f.r[w] = v[w] * (1 - tilt) * awake;
    }
    // She holds her breath: lips shut, cheeks full, the lids narrow. Then it wants out: the brows go up and together, the eyes open
    // wide and are squeezed shut in turn, the lips part and are pressed again.
    if (const float held = mood_[Held] * awake * std::min(1.f, k * 1.2f); held > .01f) {
        const float in = unit(held * 4), urge = smooth((mood_[Held] - .3f) / .5f), out = unit((mood_[Held] - .75f) / .25f) * unit(.3f + 1.3f * wander(seed_ + 91, clock_ * 2.6f)), shut = urge * unit(2.6f * wander(seed_ + 93, clock_ * .8f) - 1.1f);
        for (auto* s : {&f.l, &f.r}) {
            auto& w = *s; for (Want q : {WantA, WantI, WantU, WantE, WantO, WantN, WantCornerUp, WantTeeth}) w[q] *= 1 - in;
            w[WantPress] = std::max(w[WantPress], (.13f + .10f * urge) * in * (1 - out)); w[WantPuff] = .2f * in * (1 - .8f * out); w[WantO] += .10f * out * in; w[WantA] += .14f * out * in; w[WantCornerDown] = std::max(w[WantCornerDown], .14f * urge);
            w[WantWorry] = std::max(w[WantWorry], .46f * urge); w[WantUp] = std::max(w[WantUp], .18f * urge * (1 - shut)); w[WantPupil] = std::max(w[WantPupil], .25f * urge); w[WantSmile] = std::max(w[WantSmile], .85f * shut);
            w[WantShut] = mix(w[WantShut], mix(.24f, -.19f, urge) * (1 - shut), in);
        }
    }
    // She goes: the look sinks away under heavy lids, by halves, and the face lets go before she does.
    if (const float going = smooth((mood_[Fading] - .45f) / .5f); going > 0) for (auto* s : {&f.l, &f.r}) {
        for (size_t w = 0; w < WantCount; ++w) if (w != WantShut) (*s)[w] *= 1 - .55f * going;
        (*s)[WantShut] = std::max((*s)[WantShut], going * (.5f + .16f * wander(seed_ + 92, clock_ * .45f))); (*s)[WantA] += .035f * going * awake;
        (*s)[WantCornerDown] = std::max((*s)[WantCornerDown], .045f * going * awake);
    }
    // Not awake: the face lets go, and jaw and lids do as gravity has them.
    if (awake < 1) {
        const bool dead = body_ == Body::Dead; const float gone = 1 - awake, face = floorPressure();
        // How far they lie shut: for good or nearly, half for one who is out, always on her face. What a blow does to them comes on top.
        const float lie = mix(dead ? deadLids_ : body_ == Body::Out ? outLids_ + .04f * wander(seed_ + 97, clock_ * .13f) : 1.f, 1.f, face), least = dead ? (anatomy_->has(KeyDull) ? .56f : .97f) : body_ == Body::Out ? std::max(.56f, outLids_ - .07f) : .7f, parted = dead ? .42f : .46f;     // (never as open as eyes that see)
        lidsRest_ = fresh_ ? lie : approach(lidsRest_, lie, 1.8f, dt);
        // (The corners of the mouth go down with the jaw: many a mouth smiles when it only opens.)
        const float tail = release_.tail * gone;
        // Let air part the lips even when there is no intention to speak. Breath from a quiet
        // sleeper, a held breath and a fully settled body do not move the mouth this way.
        const float sigh = body_ == Body::Out && !dying_ && !holding_ ?
            unit(ribs_ * 2.3f) * visibleBreath() * gone * (1 - .72f * face) * (1 - .65f * smooth((mood(Fading) - .76f) / .24f)) : 0.f;
        const float carry = release_.mouth * tail * (1 - .62f * face);
        const float loose = (flesh_[Jaw].at - flesh_[Jaw].rest) * gone;
        const float jaw = std::clamp(jaw_ + flesh_[Jaw].rest * gone + std::max(loose, carry) + .083f * sigh, 0.f, .62f);
        const float air = airOut_.age < 0 ? 0.f : airOut_.much * pulse(airOut_.age, .05f, .55f * airOut_.length, .2f + .45f * airOut_.length);
        const float blown = (.1f + .4f * air) * std::min(1.f, 6 * air), more = std::max(0.f, blown - .7f * jaw); gape_ = jaw + more;     // (air finds a mouth open that the blow has opened)
        for (int q = 0; q < 2; ++q) {
            auto& w = q ? f.r : f.l; const auto& lid = flesh_[q ? LidR : LidL]; const float cheek = flesh_[q ? CheekR : CheekL].at * gone, brow = flesh_[q ? BrowR : BrowL].at * gone;
            const bool lead = (q ? -1.f : 1.f) == release_.side;
            const float round = anatomy_->has(KeyO) ? mix(.36f, release_.round, unit(1.5f * tail)) : 0.f;
            w[WantA] += jaw * (1 - round) + more * .55f; w[WantO] += jaw * round + more * .45f;
            w[WantPuff] += .1f * air * pulse(airOut_.age, .04f, .03f, .15f);
            w[WantCornerDown] += .045f * gone + .38f * std::max(0.f, cheek); w[WantCornerUp] = w[WantCornerUp] * awake + .28f * std::max(0.f, -cheek); w[WantUp] += std::max(0.f, brow); w[WantDown] += std::max(0.f, -brow);
            const float rest = std::clamp(lidsRest_ + lid.rest * (1 - face), std::min(least, lidsRest_), 1.f);
            const float after = tail * release_.lid * (lead ? 1.f : .72f) * (1 - .32f * face);
            // Let lids and brows settle at slightly different times. No tracking, crying or
            // repeated breathing is introduced by a hit on a passive body.
            const float kick = lid.at - lid.rest;
            const float rebound = smooth((release_.age - .075f) / .18f);
            const float shift = kick > 0 ? mix(kick, -after, rebound) : std::min(kick, -after) + .28f * std::max(kick, -after);
            w[WantShut] = mix(std::clamp(rest + shift, std::min(parted, rest), 1.f), w[WantShut], awake);
            w[WantDown] += tail * release_.brow * (lead ? 1.f : .68f) + .026f * sigh;
            w[WantCornerDown] += (.052f + .055f * face) * tail + .024f * sigh;
            w[WantPress] += .076f * face * tail;
            // The authored jaw has its own lip corners. Replace part of the open vowel as
            // the recoil settles so a flat drawn mouth cannot turn into a smile on release.
            if (tail > 0 && anatomy_->has(KeyAche) && anatomy_->has(KeyAcheOpen)) {
                const float part = .64f * smooth(tail / .52f);
                const float open = unit(.19f + 1.5f * jaw - .18f * face);
                w[WantA] *= 1 - part; w[WantO] *= 1 - part; w[WantPress] *= 1 - part;
                w[WantCornerDown] *= 1 - part;
                w[WantAche] += .23f * part * (1 - open);
                w[WantAcheOpen] += .285f * part * open;
            }
            w[WantShut] += .054f * sigh;
        }
    }
    if (lidNerve_.age >= 0) {
        const float e = pulse(lidNerve_.age, .08f, .065f, .22f) + .42f * pulse(lidNerve_.age - .36f, .07f, .04f, .21f);
        auto& w = lidNerve_.fingers & 1 ? f.l : f.r;
        w[WantShut] += (w[WantShut] > .75f ? -.22f : .23f) * e * lidNerve_.strength;
    }
    if (lipNerve_.age >= 0) {
        const float e = pulse(lipNerve_.age, .10f, .095f, .36f) * lipNerve_.strength;
        auto& w = lipNerve_.fingers & 1 ? f.l : f.r; w[WantCornerDown] += .095f * e; w[WantA] += .04f * e;
    }
}
// A character who has fallen draws in air through parted lips and braces on the way out. On a
// drawn face the brows can be hidden by hair. The eyelids, pupils and changing mouth must each
// carry the timing. Use the actual stroke rather than a sine wave or another random timer.
void InstanceLife::hurtFace(Wants& f, float dt) {
    const bool responsive = (body_ == Body::Limp || body_ == Body::Driven || body_ == Body::Out) && !dying_;
    const float awake = smooth(mood(Awake)), fading = mood(Fading);
    const float pain = mood(Pain), sad = mood(Sad), tired = mood(Tired);
    const float hurt = unit(std::max(pain + .38f * sad, .78f * sad + .34f * pain));
    const bool recovering = body_ == Body::Living && !dying_ && !fresh_ && hurt_ > 0;
    const float gain = (responsive || recovering) && mood(Held) <= .02f ? unit(shared().settings.feeling) : 0.f;
    const float on = responsive ? gain * smooth((hurt - .055f) / .40f) : 0.f;
    // Delay the release of the brows just beyond the look. There is still some tension in the
    // first involuntary breaths, never a look at the person holding a body that is no longer awake.
    const float trace = body_ == Body::Out ? .32f * smooth(22.f * mood(Awake)) * (1 - smooth((fading - .70f) / .24f)) : 0.f;
    const float strength = on * (.46f + .54f * hurt) * mix(trace, 1.f, awake);
    // On a nonfatal handoff the returning NPC keeps the last breath and eases out of the pose.
    hurt_ = fresh_ ? strength : approach(hurt_, strength, strength > hurt_ ? 6.f : 2.8f, dt);
    if (hurt_ < .002f || gain <= 0) { hurt_ = wince_ = breathOpen_ = 0; return; }
    const float show = visibleBreath();
    const float air = mix(.26f, unit(volume_), show), taking = strokes_[strokeAt_].in ? show : 0.f;
    const float braced = unit(.75f * pain + .55f * mood(Strain) - .20f * sad);
    const float peak = smooth((air - .42f) / .46f);
    // A sharper intake, an uneven catch, a different eye leading the next squint. The quieter
    // expression between breaths stays recognisably worried, even on rigs with only a common brow.
    const float open = unit(.18f + .60f * air + .24f * taking + .13f * mood(Fear));
    const float effort = unit(braced * (.28f + .72f * peak) + .23f * (1 - taking) * air);
    breathOpen_ = approach(breathOpen_, open, open > breathOpen_ ? 9.f : 4.5f, dt);
    wince_ = approach(wince_, effort, effort > wince_ ? 11.f : 4.5f, dt);
    const float turn = wander(seed_ + 191, clock_ * .43f);
    const float attention = !away_ && look_.interest > .45f ? awake * unit(look_.interest) : 0.f;
    const float fade = smooth((fading - .41f) / .29f);
    const float squeeze = unit(.12f + .35f * wince_ + .14f * braced - .12f * attention);
    const float shut = unit(.17f + .13f * tired + .26f * wince_ + .17f * fade - .16f * attention);
    const float amount = hurt_ * awake, mouth = amount * (.65f + .35f * pain);
    const bool authored = anatomy_->has(KeyAche) && anatomy_->has(KeyAcheOpen);
    for (int side = 0; side < 2; ++side) {
        auto& w = side ? f.r : f.l;
        const float tilt = (side ? -1.f : 1.f) * turn;
        w[WantWorry] = std::max(w[WantWorry], hurt_ * (.32f + .07f * sad + .045f * wince_ + .035f * tilt));
        w[WantDown] = std::max(w[WantDown], hurt_ * (.021f + .035f * wince_));
        w[WantAngry] *= 1 - .78f * hurt_;
        w[WantUp] *= 1 - .55f * hurt_;
        w[WantShut] = mix(w[WantShut], shut + tilt * (.038f + .06f * wince_), amount);
        w[WantSmile] = mix(w[WantSmile], squeeze, amount);
        w[WantPupil] = std::max(w[WantPupil], .16f * amount * peak);
        // Most "i" keys show a smile. The lip-only pain pair has its own corners, so crossfade
        // the complete mouth. Otherwise approximate it with measured, mostly open vowels.
        w[WantI] *= 1 - .95f * amount;
        w[WantCornerUp] *= 1 - hurt_;
        w[WantPress] *= 1 - .80f * amount;
        if (authored) {
            w[WantAche] += .24f * mouth * (1 - breathOpen_);
            w[WantAcheOpen] += .285f * mouth * breathOpen_;
            w[WantCornerDown] *= 1 - .90f * amount;
            w[WantA] *= 1 - amount; w[WantO] *= 1 - amount;
        } else {
            const float part = (.062f + .245f * breathOpen_) * mouth;
            const float round = anatomy_->has(KeyO) ? .21f + .17f * breathOpen_ : 0.f;
            w[WantA] = std::max(w[WantA], part * (1 - round));
            w[WantO] = std::max(w[WantO], part * round);
            w[WantCornerDown] = std::max(w[WantCornerDown], (.122f - .046f * breathOpen_) * hurt_);
        }
    }
}
// What is never quite still in a face that is held: all of it far below what one would call a movement.
void InstanceLife::subtle(Wants& f, float dt) {
    const float k = shared().settings.feeling, awake = smooth(mood_[Awake]);
    // Tears come after a long hurt, sweat after a long strain, and both go late. They are shapes that grow out of a point:
    // switched behind shut lids, never faded in.
    const float ache = std::max(mood_[Pain], mood_[Sad]) * std::min(1.f, k), pull = std::max(mood_[Strain], mood_[Effort]);
    achingFor_ = std::clamp(achingFor_ + (ache > .6f ? dt : -dt * .35f), 0.f, 12.f); strainFor_ = std::clamp(strainFor_ + (pull > .5f ? dt : -dt * .7f), 0.f, 24.f);
    const bool shut = blinkAt_ >= 0 || actBlink_ > .6f || awake < .2f;
    if (shut) {
        tears_ = mood_[Tears] > .5f || (!anatomy_->material[KeyTears] && (tears_ ? achingFor_ > 2 : achingFor_ > 10));
        sweat_ = mood_[Sweat] > .5f || (!anatomy_->material[KeySweat] && (sweat_ ? strainFor_ > 4 : strainFor_ > 20));
    }
    // Short of breath: the lips part on each one.
    const float a = arousal();
    if (a > .35f && awake > .5f) { const float v = visibleBreath() * (1 - hurt_) * (.03f + .055f * unit((a - .35f) / .6f)) * unit(.35f + volume_) * (strokes_[strokeAt_].in ? .8f : 1.f); f.l[WantA] += v; f.r[WantA] += v; }
    heldPitch_.to(8 * smooth((mood_[Held] - .3f) / .6f) * awake, 4.5f, dt); actPitch_ -= heldPitch_.at;
    if (headPixels_ < 90 || awake <= 0) return;
    const float idle = std::min(1.2f, shared().settings.idle);
    if (idle <= 0) return;
    const float w1 = 1 + .12f * idle * wander(seed_ + 61, clock_ * .9f), w2 = 1 + .12f * idle * wander(seed_ + 62, clock_ * .8f), m = 1 + .12f * idle * wander(seed_ + 63, clock_ * .7f);
    for (Want w : {WantWorry, WantAngry, WantUp, WantDown, WantGlad}) { f.l[w] *= w1; f.r[w] *= w2; }
    for (Want w : {WantCornerUp, WantCornerDown}) { f.l[w] *= m; f.r[w] *= m; }
    const float weep = unit((mood_[Sad] - .6f) / .4f) * k, strain = unit((mood_[Strain] - .4f) / .6f) * k;
    if (weep > 0) { const float v = .015f * weep * wander(seed_ + 64, clock_ * 12); f.l[WantCornerDown] += v; f.r[WantCornerDown] += v; }
    if (strain > 0) { const float v = .012f * strain * wander(seed_ + 65, clock_ * 19); for (auto* s : {&f.l, &f.r}) { (*s)[WantAngry] += v; (*s)[WantShut] += v; } }
}
// What the things that happened do to the face and the head, each by its own clock.
void InstanceLife::acting(Wants& f, float dt) {
    actBlink_ = actWink_[0] = actWink_[1] = actYaw_ = actPitch_ = actRoll_ = actSpread_ = 0;
    const float k = std::min(1.25f, shared().settings.feeling);
    float held = 0, wide = 0, low = 0, pupil = 0, pushed = 0;    // held: how much of the mood's own face a stronger one replaces; pushed: a mouth that is made to open
    // (Air that a blow presses out: the chest goes down with it and comes back by itself.)
    pressed_ = airOut_.age < 0 ? 0.f : (.2f + .6f * airOut_.much) * pulse(airOut_.age, .06f + .15f * airOut_.length, .04f, .6f + .5f * airOut_.length);
    Wants own;
    auto both = [&](Want w, float v, float side) { own.l[w] = std::max(own.l[w], v * (side > 0 ? 1.f : .8f)); own.r[w] = std::max(own.r[w], v * (side > 0 ? .8f : 1.f)); };
    auto one = [&](Want w, float v) { own.l[w] = std::max(own.l[w], v); own.r[w] = std::max(own.r[w], v); };
    for (auto& a : acts_) {
        if (a.kind == Event::Count) continue;
        a.age += dt;
        if (a.age >= a.length) { a.kind = Event::Count; continue; }
        if (a.age < 0) continue;
        const float t = a.age, s = a.strength, side = a.side;
        // In, held, and out over the last part.
        auto over = [&](float in, float outFrom, float out) { return smooth(t / in) * (1 - smooth((t - outFrom) / out)); };
        switch (a.kind) {
        case Event::Hit: {
            // Lids and brows lead by 40 to 80 ms; a clear pose, held, and left softly. The eyes open again first, and look.
            const float out = std::clamp(.38f * a.length, .55f, 1.5f), from = a.length - out;
            const float lid = over(.055f, from * .70f, out), brow = over(.07f, from, out);
            const float mouth = smooth((t - .04f) / .10f) * (1 - smooth((t - from) / out));
            const float down = body_ == Body::Living ? 0.f : 1.f;
            const float linger = down * (.24f + .32f * s);
            const float m = (.72f + .28f * s) * k, shut = std::min(1.f, m + .2f);
            held = std::max(held, brow);
            if (a.style == 0) {          // a wince: everything drawn together, the teeth just seen
                both(WantWorry, .42f * m * brow, side); one(WantI, .20f * m * mouth); both(WantCornerDown, .16f * m * mouth, side); one(WantSmile, .24f * m * lid);
                actBlink_ = std::max(actBlink_, pulse(t, .05f, .12f + .26f * s + linger, .3f + .24f * down) * shut); low = std::max(low, .16f * m * lid);
            } else if (a.style == 1) {   // teeth: braced against it
                both(WantAngry, .28f * m * brow, side); both(WantWorry, .16f * m * brow, -side); one(WantTeeth, .22f * m * mouth); both(WantCornerDown, .15f * m * mouth, side); one(WantSmile, .20f * m * lid);
                actBlink_ = std::max(actBlink_, .85f * pulse(t, .05f, .08f + .12f * s + .8f * linger, .26f + .22f * down) * shut); low = std::max(low, .24f * m * lid);
            } else if (a.style == 2) {   // a gasp: the eyes open before the lips round
                both(WantWorry, .22f * m * brow, side); both(WantUp, .24f * m * brow, side); one(WantO, .26f * m * mouth); both(WantCornerDown, .07f * m * mouth, side);
                actBlink_ = std::max(actBlink_, pulse(t, .045f, .02f, .11f)); wide = std::max(wide, .15f * m * (t < .15f ? 0.f : smooth((t - .15f) / .1f)) * (1 - smooth((t - from * .7f) / out))); pupil = std::max(pupil, .3f * m * brow);
            } else {                     // a cry
                const float open = mouth * (1 - .55f * smooth((t - from * .55f) / (from * .5f + .05f)));
                both(WantWorry, .42f * m * brow, side); one(WantA, .42f * m * open); both(WantCornerDown, .10f * m * mouth, side); one(WantSmile, .22f * m * lid);
                actBlink_ = std::max(actBlink_, pulse(t, .05f, .1f + .22f * s + linger, .42f + .22f * down) * shut); low = std::max(low, .26f * m * lid);
            }
            break;
        }
        case Event::Startle: case Event::Miss: {
            const float m = (.55f + .45f * s) * k, e = over(.08f, a.length - .5f, .5f), late = t < .09f ? 0.f : smooth((t - .09f) / .1f) * (1 - smooth((t - a.length + .55f) / .55f));
            held = std::max(held, e * .8f);
            both(WantUp, .34f * m * e, side); both(WantWorry, .10f * m * e, side); one(WantO, .17f * m * late); wide = std::max(wide, .16f * m * late); pupil = std::max(pupil, .2f * m * late);
            actSpread_ = std::max(actSpread_, pulse(t, .06f, .18f, .4f) * m);
            break;
        }
        case Event::Land: {
            const float m = (.6f + .4f * s) * k, e = over(.05f, a.length - .5f, .5f), late = t < .2f ? 0.f : smooth((t - .2f) / .1f) * (1 - smooth((t - a.length + .5f) / .5f));
            held = std::max(held, e);
            both(WantWorry, .36f * m * e, side); one(WantO, .16f * m * pulse(t, .05f, .1f, .25f)); one(WantI, .16f * m * late); both(WantCornerDown, .14f * m * e, side); one(WantSmile, .22f * m * e);
            actBlink_ = std::max(actBlink_, pulse(t, .05f, .1f + .15f * s, .4f) * std::min(1.f, m + .2f)); low = std::max(low, .14f * m * e);
            break;
        }
        case Event::Lift: {
            const float m = (.5f + .5f * s) * k, e = over(.12f, a.length - .7f, .7f);
            held = std::max(held, e * .6f);
            both(WantUp, .26f * m * e, side); both(WantWorry, .12f * m * e, side); one(WantO, .13f * m * e); wide = std::max(wide, .13f * m * e);
            break;
        }
        case Event::Drop: {
            const float m = (.5f + .5f * s) * k, e = over(.09f, a.length - .4f, .4f);
            held = std::max(held, e * .8f);
            both(WantUp, .28f * m * e, side); both(WantWorry, .2f * m * e, side); one(WantA, .2f * m * over(.12f, .45f, .4f)); wide = std::max(wide, .16f * m * e); actSpread_ = std::max(actSpread_, e * m);
            break;
        }
        case Event::Release: {
            const float e = over(.35f, 1.1f, .7f);
            both(WantCornerUp, .08f * e, side); both(WantUp, .05f * e, side); one(WantSmile, .16f * e); one(WantA, .06f * pulse(t, .4f, .3f, .7f)); low = std::max(low, .16f * pulse(t, .5f, .3f, .8f)); held = std::max(held, .4f * e);
            break;
        }
        case Event::Cold: {
            const float m = (.6f + .4f * s) * k, e = over(.08f, .9f, .7f);
            held = std::max(held, e * .8f);
            both(WantUp, .26f * m * e, side); both(WantWorry, .24f * m * e, side); one(WantO, .22f * m * over(.07f, .55f, .35f)); one(WantTeeth, .18f * m * pulse(t - .6f, .15f, .4f, .4f)); wide = std::max(wide, .15f * m * over(.1f, .6f, .5f));
            actSpread_ = std::max(actSpread_, pulse(t, .06f, .25f, .4f) * m);
            break;
        }
        case Event::Air: {
            const float e = over(.08f, 1.3f, .7f);
            one(WantA, .3f * (strokes_[strokeAt_].in ? 1.f : .45f) * e); both(WantWorry, .2f * e, side); held = std::max(held, .5f * e); actPitch_ -= 7 * pulse(t, .3f, .4f, .8f); low = std::max(low, .2f * e);
            break;
        }
        case Event::Cough: {
            // Two or three bursts, each a jerk of the head.
            const float every = .42f, at = std::fmod(t, every), n = std::floor(t / every), e = (n < (s > .5f ? 3 : 2) ? 1.f : 0.f) * pulse(at, .05f, .05f, .2f) * (1 - .22f * n), base = over(.08f, a.length - .3f, .3f);
            one(WantE, .18f * e); one(WantA, .08f * e); both(WantWorry, .22f * base, side); one(WantSmile, .2f * base); actBlink_ = std::max(actBlink_, .8f * e); actPitch_ += (s > .7f ? 13 : 8) * e * (.6f + .4f * s); held = std::max(held, .6f * base);
            if (s > .7f && body_ == Body::Living && e > .9f && !bent_) { push(LimbSpine2, btVector3(0, 5 * s, 0), btVector3(0, 9 * s, 0)); push(LimbSpine1, btVector3(0, 3 * s, 0), btVector3(0, 5 * s, 0)); }
            break;
        }
        case Event::Gasp: { const float e = over(.08f, .5f, .4f); one(WantO, .2f * e); both(WantUp, .2f * e, side); wide = std::max(wide, .12f * e); break; }
        case Event::Sigh: {
            const float in = pulse(t, 1.1f, .1f, .6f), e = pulse(t - 1.3f, .35f, .8f, .9f);
            both(WantUp, .06f * in, side); one(WantA, .07f * e); low = std::max(low, .26f * e); actPitch_ += -2.f * in + 3.f * e;
            break;
        }
        case Event::Yawn: {
            const float open = pulse(t, 1.6f, 1.1f, .8f), shut = pulse(t - .7f, 1.f, 1.2f, .9f);
            held = std::max(held, open);
            one(WantA, .40f * open); one(WantO, .06f * open); both(WantWorry, .16f * open, side); both(WantUp, .14f * pulse(t, 1.f, .5f, 1.f), side); one(WantSmile, .3f * shut); actBlink_ = std::max(actBlink_, shut); actPitch_ -= 7 * open; actRoll_ += 3 * side * open;
            break;
        }
        case Event::Sob: {
            const float e = over(.12f, 1.2f, .5f);
            both(WantWorry, .38f * e * k, side); both(WantCornerDown, .16f * e * k, side); one(WantE, .1f * e * k); one(WantSmile, .28f * e); low = std::max(low, .3f * e); actPitch_ += 4 * e + 2.5f * pulse(std::fmod(t, .25f), .06f, .02f, .12f) * (t < .6f); held = std::max(held, .7f * e);
            break;
        }
        case Event::Laugh: {
            const float e = over(.18f, a.length - .6f, .6f), beat = pulse(std::fmod(t, .2f), .05f, .03f, .1f) * (1 - smooth((t - a.length * .5f) / (a.length * .4f)));
            held = std::max(held, e);
            both(WantCornerUp, .15f * e, side); one(WantGlad, .14f * e); one(WantA, (.1f + .16f * beat) * e * (.6f + .4f * s)); one(WantSmile, (s > .45f ? .95f : .4f) * over(.15f, a.length - .7f, .4f)); actPitch_ += -3 * e + 1.6f * beat;
            break;
        }
        case Event::Press: {
            // Something stands on her: air goes out of the chest, and it comes back by itself.
            const float e = pulse(t, .15f, .06f, .8f); pressed_ = std::max(pressed_, .42f * s * e); pushed = std::max(pushed, .12f * s * pulse(t - .04f, .12f, .1f, .6f));
            break;
        }
        case Event::Gulp: {
            const float e = over(.09f, .9f, .6f); held = 1; one(WantA, .36f * e); one(WantO, .10f * e); both(WantWorry, .26f * e, side); both(WantUp, .3f * e, side); wide = std::max(wide, .24f * over(.06f, .55f, .3f)); actPitch_ -= 10 * over(.12f, .5f, .8f);
            if (t > .55f && want_[Awake] > 0) want_[Awake] = 0;     // and she is gone
            break;
        }
        case Event::Swallow: { const float e = pulse(t, .18f, .06f, .3f); one(WantPress, .05f * e); actPitch_ += 2.2f * e; low = std::max(low, .16f * e); break; }
        case Event::Effort: {
            const float m = (.55f + .45f * s) * k, e = over(.1f, a.length - .35f, .35f);
            held = std::max(held, .8f * e);
            both(WantAngry, .24f * m * e, side); one(WantSmile, .16f * m * e); one(WantPress, .14f * m * e); both(WantCornerDown, .08f * m * e, side); low = std::max(low, .16f * m * e);
            break;
        }
        case Event::Nod: actPitch_ += (9 * pulse(t, .16f, 0, .2f) + 6 * pulse(t - .4f, .15f, 0, .25f)) * (.6f + .5f * s); break;
        case Event::Shake: actYaw_ += 12 * (.6f + .5f * s) * std::sin(t * Turn * 1.9f) * smooth(t / .12f) * (1 - smooth((t - .75f) / .5f)); low = std::max(low, .24f * over(.1f, .8f, .4f)); break;
        case Event::Tilt: { const float e = over(.3f, 1.1f, .6f); actRoll_ += 11 * (.6f + .5f * s) * side * e; both(WantUp, .14f * e, side); break; }
        case Event::Wink: { const float e = pulse(t, .08f, .22f, .2f); const int i = side > 0 ? 0 : 1; actWink_[i] = std::max(actWink_[i], e); (i ? own.r : own.l)[WantCornerUp] = .12f * e; (i ? own.l : own.r)[WantCornerUp] = .05f * e; break; }
        case Event::Faint: {
            const float fade = smooth(mood_[Awake]);
            actBlink_ = std::max(actBlink_, fade * (.40f * pulse(t, .16f, .03f, .23f) + .73f * pulse(t - .46f, .34f, .15f, .85f)));
            one(WantA, .04f * pulse(t, .35f, .04f, .75f)); break;
        }
        case Event::Wake: {
            // The lids come up in three tries.
            const float shut = t < .7f ? 1 - .45f * pulse(t, .35f, .05f, .3f) : t < 1.5f ? 1 - .75f * pulse(t - .7f, .4f, .08f, .32f) : 1 - smooth((t - 1.5f) / .7f);
            actBlink_ = std::max(actBlink_, shut); both(WantWorry, .18f * over(.4f, 1.7f, .7f), side); held = std::max(held, .5f);
            break;
        }
        default: break;
        }
    }
    // Nobody makes a face who is not there.
    const float awake = smooth(mood_[Awake]), left = 1 - .75f * unit(held) * awake;
    wide *= awake; pupil *= awake;
    for (int side = 0; side < 2; ++side) {
        auto& v = side ? f.r : f.l; const auto& o = side ? own.r : own.l;
        for (size_t w = 0; w < WantCount; ++w) v[w] = std::max(v[w] * left, o[w] * awake);
        v[WantA] = std::max(v[WantA], v[WantA] * .5f + pushed);
        if (held > 0 && v[WantShut] < 0) v[WantShut] *= left;
        if (low > 0) v[WantShut] = std::max(v[WantShut], low);
        if (wide > 0) v[WantShut] = std::min(v[WantShut], mix(v[WantShut], -wide, unit(wide * 9)));
        v[WantPupil] = std::max(v[WantPupil], pupil);
    }
}

// ---------------------------------------------------------------------------------------------------------------------------
// Lids

float InstanceLife::blinking(float dt) {
    const float awake = mood_[Awake], tired = mood_[Tired], fear = mood_[Fear];
    blinkIn_ -= dt;
    if (blinkIn_ <= 0) {
        // So many a minute at ease, more in talk and pain, few for one who stares or aims; and never a beat.
        float rate = 17; auto toward = [&](float to, float much) { rate = mix(rate, to, unit(much)); };
        if (!track_.empty()) rate = 26;
        toward(22, mood_[Pain]); toward(20, mood_[Sad]); toward(12, tired); toward(8, std::max(fear, mood_[Anger] * .7f)); toward(7, away_ ? 0.f : (look_.interest - .8f) * 4);
        rate *= mix(.8f, 1.25f, unit(temper_[Tempo] + nature_[Tempo]));
        blinkIn_ = span(52 / rate, .55f, .5f, 14.f);
        if (awake > .5f) { blink(1, mix(1.f, 2.1f, tired) * chance(.92f, 1.12f)); blinkAgain_ = blinkAgain_ || chance() < .1f + .25f * fear; }
    }
    if (blinkAt_ < 0) return 0;
    blinkAt_ += dt;
    // Down fast, a moment shut, up slowly: 0.233 s, what viewers liked best on a drawn face, and always shut in between.
    const float down = .067f * blinkPace_, rest = .025f * blinkPace_ * blinkPace_, up = .141f * blinkPace_, t = blinkAt_;
    if (t < down) { const float x = t / down; return x * x * (3 - 2 * x) * blinkAmount_; }
    if (t < down + rest) return blinkAmount_;
    if (t < down + rest + up) { const float x = 1 - (t - down - rest) / up; return x * x * (1.6f - .6f * x) * blinkAmount_; }
    blinkAt_ = -1;
    if (blinkAgain_) { blinkAgain_ = false; blinkIn_ = std::min(blinkIn_, chance(.06f, .2f)); }
    return 0;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Eyes, head, chest

void InstanceLife::gaze(const Frame& all, float dt, const btMatrix3x3& body) {
    const auto& a = *anatomy_; const auto& b = a.bones;
    const float on = presence_ * all.settings.gaze, head = on * share_[3], awake = smooth(mood_[Awake]);
    const btTransform was = animated_[size_t(b.head)] * a.rest[size_t(b.head)].inverse();
    const btVector3 eyes = was * a.eyes;
    // Where that is, seen from the head as the game holds it: degrees to the left and down.
    auto seen = [&](const btVector3& p, float& yaw, float& pitch) {
        const btVector3 d = was.getBasis().transpose() * (p - eyes); const float f = d.dot(a.forward), l = d.dot(a.left), u = d.dot(a.up);
        yaw = std::atan2(l, f) / Degree; pitch = -std::atan2(u, std::sqrt(f * f + l * l)) / Degree;
    };
    const bool living = body_ == Body::Living;
    // The frame "elsewhere" is meant in: the chest's of one who stands, the head's own of one who lies.
    const btMatrix3x3 from = living ? body : was.getBasis() * btMatrix3x3(a.forward.x(), a.left.x(), a.up.x(), a.forward.y(), a.left.y(), a.up.y(), a.forward.z(), a.left.z(), a.up.z());
    auto elsewhere = [&](float yaw, float pitch) { const float y = yaw * Degree, p = pitch * Degree; return eyes + from * btVector3(std::cos(y) * std::cos(p), std::sin(y) * std::cos(p), -std::sin(p)) * 110; };
    if (look_.kind != Look::Nowhere && look_.seconds > 0 && (lookFor_ -= dt) <= 0) { look_ = Look{}; lookNew_ = true; }
    btVector3 target(0, 0, 0); bool sees = false;
    if (look_.kind == Look::Point) { target = look_.point; sees = true; }
    else if (look_.kind == Look::Entity) { if (const auto* p = all.place(look_.index)) { target = p->eyes ? p->at : p->at + look_.point; sees = true; } }
    else if (look_.kind == Look::Self && look_.index >= 0 && size_t(look_.index) < animated_.size()) { target = animated_[size_t(look_.index)].getOrigin(); sees = true; }
    if (sees && !(finite(target) && (target - eyes).length2() > 1)) sees = false;
    if (mood_[Fading] > .72f) sees = false;                  // the look loses its goal
    float yaw = 0, pitch = 0;
    if (sees) {
        seen(target, yaw, pitch);
        // Behind her: she tries, then lets it be until it comes round again.
        if (std::fabs(yaw) > (living ? 92.f : 60.f) || std::fabs(pitch) > 70) lost_ += dt;
        else if (std::fabs(yaw) < (living ? 78.f : 48.f)) { if (lost_ > .9f) lookNew_ = true; lost_ = 0; }
        if (lost_ > .9f) sees = false;
    }
    const float lively = unit(temper_[Lively] + nature_[Lively]), shy = unit(temper_[Timid] + nature_[Timid] - .5f + mood_[Shy]), fear = mood_[Fear], tired = mood_[Tired], interest = look_.interest;
    const float slow = mix(1.f, .45f, fear) * mix(1.f, 1.6f, std::max(tired, mood_[Calm] * .5f));
    turnIn_ -= dt; smallIn_ -= dt;
    bool jumped = false;
    if (lookNew_ || turnIn_ <= 0 || (!sees && !away_)) {
        const bool first = lookNew_ || (sees && away_);
        lookNew_ = false; jumped = true; smallIn_ = 0; small_ = {0, 0, 0};
        if (sees && interest >= 0) {
            // On it for some seconds, then away for less than one: to the side or down, seldom up. Nobody holds a look for ever;
            // who is stared at or afraid hardly lets go, who is shy lets go soon.
            if (first || interest > .97f) { away_ = false; turnIn_ = span(3.3f * mix(.55f, 1.8f, interest) * mix(1.f, .5f, shy), .45f, 1.2f, 9.f); }
            else {
                static constexpr float ways[5][2] = {{1, 0}, {-1, 0}, {0, 1}, {.7f, .6f}, {-.7f, .6f}};
                const auto& w = ways[std::min(4, int(chance() * 5))]; const float far_ = chance(8.f, 18.f) * mix(1.f, 1.4f, shy) * mix(1.f, 1.5f, fear);
                away_ = true; baseYaw_ = yaw + w[0] * far_; basePitch_ = pitch + w[1] * far_ * .8f + (chance() < .08f ? -8.f : 0.f); turnIn_ = span(.7f * mix(1.f, 1.8f, shy) * mix(1.f, .6f, fear), .4f, .3f, 2.2f);
            }
        } else if (sees) {
            // Avoided: elsewhere for most of the time, a glance back out of the corner of the eye.
            if (away_ && !first && chance() < (1 + interest) * .55f + .1f * lively) { away_ = false; turnIn_ = chance(.22f, .55f); }
            else { const float side = yaw > 0 ? -1.f : yaw < 0 ? 1.f : dice(seed_, 7) < .5f ? -1.f : 1.f; away_ = true; baseYaw_ = yaw + side * chance(26.f, 46.f); basePitch_ = pitch + chance(4.f, 15.f); turnIn_ = span(1.9f * slow, .5f, .7f, 4.5f); }
        } else {
            // Nothing in particular: mostly near where she faces, now and then something further off.
            const float wide = (chance() < .2f ? 26.f : 9.f) * mix(.7f, 1.3f, lively) * mix(1.f, 1.5f, fear) * (living ? 1.f : .6f);
            away_ = true; baseYaw_ = std::clamp(bell() * wide, -48.f, 48.f); basePitch_ = std::clamp(1 + bell() * wide * .35f, -12.f, 18.f); turnIn_ = span(mix(2.3f, 1.3f, lively) * slow, .55f, .4f, 7.f);
        }
    }
    if (smallIn_ <= 0) {
        // On a face: one eye, the other, now and then the mouth. On a thing or into the air: about its middle.
        smallIn_ = span(.55f * mix(1.f, 1.5f, tired), .6f, .18f, 2.5f);
        if (away_) small_ = btVector3(bell() * .8f, bell() * .6f, 0);
        else { const float place = chance(); small_ = btVector3(place < .4f ? 1.25f : place < .8f ? -1.25f : 0.f, place < .8f ? 0.f : -2.6f, 0) + btVector3(bell() * .25f, bell() * .25f, 0); if (look_.kind == Look::Self) small_ *= .4f; }
    }
    // What she feels draws the eyes down.
    float sink = 0; for (size_t i = 0; i < FeelingCount; ++i) sink += unit(mood_[i]) * feelings()[i].down;
    if (away_) aim_ = elsewhere(baseYaw_ + small_.x(), basePitch_ + small_.y() + std::clamp(sink, -4.f, 12.f) * (sees ? .4f : 1.f));
    else {
        // Offsets lie across the way she looks.
        const btVector3 d = (target - eyes).normalized(); btVector3 side = btVector3(0, 0, 1).cross(d);
        side = side.length2() > .01f ? side.normalized() : from.getColumn(1);
        aim_ = target + side * small_.x() + d.cross(side) * small_.y();
    }
    float y, p; seen(aim_, y, p);
    const float i = away_ ? .35f : std::fabs(interest), quick = std::max({fear, shock_, i > .85f ? .6f : 0.f});
    // The eyes take what they comfortably can, the head the rest; the more she cares the more the head faces it.
    const float keepY = a.yaw * mix(.82f, .22f, i), keepUp = a.raise * mix(.8f, .25f, i), keepDown = a.lower * mix(.7f, .2f, i);
    float hy = y - std::clamp(y, -keepY, keepY), hp = p - std::clamp(p, -keepUp, keepDown), chest = 0;
    const float mostY = living ? 36.f : 8.f, mostUp = living ? 20.f : 6.f, mostDown = living ? 24.f : 7.f;
    if (living && i > .5f && share_[4] > 0 && std::fabs(y) > 22) { chest = std::copysign(std::min(9.f, (std::fabs(y) - 22) * .24f), y); hy -= chest; }
    if (living) {
        // How far the animation has turned the head already.
        const btMatrix3x3 trunk = animated_[size_t(b.spine[3])].getBasis() * a.rest[size_t(b.spine[3])].getBasis().transpose();
        const btVector3 f = trunk.transpose() * (was.getBasis() * a.forward); const float turned = std::atan2(f.dot(a.left), f.dot(a.forward)) / Degree;
        hy = std::clamp(turned + hy, -62.f, 62.f) - turned;
    }
    hy = std::clamp(hy, -mostY, mostY); hp = std::clamp(hp, -mostUp, mostDown);
    if (jumped) headIn_ = chance(.03f, .06f);
    headIn_ -= dt;
    // A glance away from what she looks at is the eyes' alone; a head does not follow every little thing; and one that lies at
    // rest moves it seldom, so that its hair may sleep.
    const bool glance = away_ && sees && interest >= 0; const float slack = living ? 1.2f : 3.5f;
    float ran = dt;
    if (headIn_ <= 0 && !glance && (std::fabs(hy - goalYaw_) > slack || std::fabs(hp - goalPitch_) > slack || jumped)) {
        goalYaw_ = hy; goalPitch_ = hp; goalChest_ = chest;
        // One at rest is looked at 22 times a second: the way begins now, not when that was last.
        if (resting()) ran = std::min(dt, 1 / 120.f);
    }
    const float idle = all.settings.idle * mix(.6f, 1.3f, lively) * (living ? 1.f : 0.f) * (1 - .6f * mood_[Calm]);
    const float side = dice(seed_, 41) < .5f ? -1.f : 1.f, gone = 1 - awake;
    const float gy = (goalYaw_ + 1.1f * idle * wander(seed_ + 11, clock_ * .21f)) * awake;
    const float gp = (goalPitch_ + .8f * idle * wander(seed_ + 12, clock_ * .17f) + (living ? 1.f : .5f) * (5 * tired + 5 * mood_[Shy] + 6 * mood_[Sad] + 3 * mood_[Relief])) * awake + (living ? 14 * gone : 0.f);
    const float gr = ((living ? 7.f : 3.f) * mood_[Curious] * side + 1.2f * idle * wander(seed_ + 13, clock_ * .13f) - goalYaw_ * .1f + 2.5f * mood_[Shy] * side) * awake;
    const float pace = mix(8.5f, 15.f, quick) * mix(1.f, .55f, tired);
    headYaw_.to(gy, pace, ran); headPitch_.to(gp, pace, ran); headRoll_.to(gr, pace * .6f, ran); chestYaw_.to(goalChest_ * awake, pace * .5f, ran);
    turning_ = (std::fabs(gy - headYaw_.at) + std::fabs(gp - headPitch_.at) + std::fabs(gr - headRoll_.at)) * head;
    const float w = head * mix(.9f, 1.f, herself());
    const float ty = (headYaw_.at + actYaw_ * awake) * w, tp = (headPitch_.at + actPitch_ * awake) * w, tr = (headRoll_.at + actRoll_ * awake) * w;
    auto turn = [&](int bone, float yy, float pp, float rr) {
        if (bone < 0 || std::fabs(yy) + std::fabs(pp) + std::fabs(rr) < 1e-3f) return;
        const btMatrix3x3 m = animated_[size_t(bone)].getBasis() * a.rest[size_t(bone)].getBasis().transpose();
        addTurn(bone, about(m * a.up, yy * Degree) * about(m * a.left, pp * Degree) * about(m * a.forward, rr * Degree));
    };
    if (const float trunk = share_[4] * on * herself(); trunk > 0) { turn(b.spine[2], chestYaw_.at * .45f * trunk, 0, 0); turn(b.spine[3], chestYaw_.at * .55f * trunk, 0, 0); }
    turn(b.neck, ty * .38f, tp * .4f, tr * .35f); turn(b.head, ty * .62f, tp * .6f, tr * .65f);
}
void InstanceLife::eyes(float dt) {
    const auto& a = *anatomy_;
    const float on = presence_ * shared().settings.gaze * share_[2] * (eyesPosed_ ? 0.f : 1.f), awake = smooth(mood_[Awake]);
    lidFollow_ = 0;
    if (on <= 0 || (!a.lookMorphs && a.bones.eye[0] < 0 && a.bones.eye[1] < 0)) { eyeShare_ = 0; return; }
    // From the head as it will be drawn: the eyes stay on the place while the head moves under them.
    const btTransform head = corrected(a.bones.head) * a.rest[size_t(a.bones.head)].inverse();
    const btVector3 middle = head * a.eyes;
    btVector3 aim = aim_;
    const float least = 20 * a.height / 65;
    if (const float d = (aim - middle).length(); d < least && d > .01f) aim = middle + (aim - middle) * (least / d);
    float yaw[2], pitch[2];
    for (int s = 0; s < 2; ++s) {
        const btVector3 d = head.getBasis().transpose() * (aim - head * a.eyeRest[s]); const float x = d.dot(a.forward), l = d.dot(a.left), u = d.dot(a.up);
        yaw[s] = std::atan2(l, x) / Degree; pitch[s] = -std::atan2(u, std::sqrt(x * x + l * l)) / Degree;
    }
    float wy = (yaw[0] + yaw[1]) * .5f, wp = (pitch[0] + pitch[1]) * .5f;
    float in = std::clamp((yaw[1] - yaw[0]) * .5f, 0.f, 4.f) * .5f;            // half of what people turn them in: drawn eyes squint sooner
    if (std::fabs(wy) > 100) wy = std::copysign(a.yaw, wy);
    // As far as they go and a little: placeEye is soft at its limits.
    wy = std::clamp(wy, -1.5f * a.yaw, 1.5f * a.yaw); wp = std::clamp(wp, -1.5f * a.raise, 1.3f * a.lower);
    if (hurt_ > 0 && awake > 0) {
        // A glance at someone who comes close wins over the downward drift. The eyes lead a
        // squeeze by a fraction of a breath, then find their previous fixation again.
        const float guard = away_ ? 1.f : .22f;
        const float cast = hurt_ * guard * (.18f + .36f * wince_);
        wy *= 1 - .50f * cast;
        wp = mix(wp, .75f * a.lower, cast);
    }
    if (awake < 1) { wy *= awake; wp = mix(body_ == Body::Dead ? 0.f : body_ == Body::Out ? -a.raise * 1.4f : -a.raise * .5f, wp, awake); in *= awake; }
    // Whoever goes looks at nothing any more: the eyes drift. A blow rolls those of one who is not there.
    const float there = awake * (1 - smooth((mood_[Fading] - .62f) / .2f));
    eyeYaw_ -= glancedWas_.x(); eyePitch_ -= glancedWas_.y(); glancedWas_ = glanced_ * (1 - awake);
    const float off = std::hypot(wy - eyeYaw_, wp - eyePitch_);
    if (jump_ >= jumpTime_ && off > 1.6f && there > .3f) {
        // A jump: 21 ms and 2.2 for every degree. The larger it is, the surer a blink covers it.
        jump_ = 0; jumpTime_ = .021f + .0022f * off; jumpYaw_ = eyeYaw_; jumpPitch_ = eyePitch_;
        if (off >= 10 && blinkAt_ < 0 && chance() < .25f + .031f * (off - 10)) blink(1, 1);
    }
    if (jump_ < jumpTime_) { jump_ += dt; const float u = unit(jump_ / jumpTime_), e = u * u * u * (10 - 15 * u + 6 * u * u); eyeYaw_ = mix(jumpYaw_, wy, e); eyePitch_ = mix(jumpPitch_, wp, e); }
    else if (there > .3f) { eyeYaw_ = wy; eyePitch_ = wp; }
    else { const float slow = awake > .3f ? .5f : 1.2f; eyeYaw_ = approach(eyeYaw_, wy, slow, dt); eyePitch_ = approach(eyePitch_, wp, slow, dt); }
    eyeYaw_ += glancedWas_.x(); eyePitch_ += glancedWas_.y();
    if (a.lookMorphs) { eyeShare_ = 0; lidFollow_ = std::clamp(eyePitch_, -a.raise, a.lower) * .018f * (eyePitch_ > 0 ? .95f : .45f) / a.lid * on; return; }
    // The eyes of the dead part a little.
    const float part = body_ == Body::Dead ? deadPart_ * smooth(dead_ / 2.5f) : body_ == Body::Out ? (1.2f + deadPart_) * (1 - awake) : 0.f;
    float down = 0;
    // At rest an iris is moved when one could see it.
    const bool place = !resting() || eyeShare_ != on || (std::fabs(eyeYaw_ - placedYaw_) + std::fabs(eyePitch_ - placedPitch_) + std::fabs(part - in - placedApart_)) * .018f * irisPixels_ > .33f;
    if (place) { placedYaw_ = eyeYaw_; placedPitch_ = eyePitch_; placedApart_ = part - in; }
    for (int s = 0; s < 2; ++s) {
        const auto& e = a.eye[s];
        if (place) eyePlace_[s] = placeEye(e, s, eyeYaw_ + (s == 0 ? part - in : in - part), -eyePitch_);
        down -= .5f * (e.lever * std::sin(eyePlace_[s].up * Degree) + eyePlace_[s].shift.y()) / e.height;
    }
    // The lids go with them.
    lidFollow_ = down * (down > 0 ? .95f : .45f) / a.lid * on;
    eyeShare_ = on;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Shaking

void InstanceLife::tremble(float dt, const btMatrix3x3& body) {
    shock_ = approach(shock_, 0, 1.3f, dt); cold_ = std::max(0.f, cold_ - dt);
    const float k = shared().settings.feeling, awake = mood_[Awake];
    auto above = [](float v, float from) { return unit((v - from) / (1 - from)); };
    float much = std::max({mood_[Shiver], .55f * above(mood_[Fear], .35f), .4f * above(mood_[Strain], .35f), .4f * above(mood_[Pain], .55f), .45f * shock_, unit(cold_ / 3) * .7f}) * k * awake;
    much *= presence_ * share_[8];
    if (much < .02f) return;
    // In waves, six to twelve a minute; nine or ten beats a second.
    much *= .35f + .65f * smooth(.5f + .9f * wander(seed_ + 21, clock_ * .32f));
    const float t = clock_ * 19;
    const auto& b = anatomy_->bones; const bool living = body_ == Body::Living;
    auto shake = [&](int bone, uint32_t n, float degrees) {
        addTurn(bone, turnOf(body * btVector3(wander(seed_ + 300 + n, t), wander(seed_ + 340 + n, t * 1.07f), wander(seed_ + 380 + n, t * .93f)) * (degrees * much)));
    };
    shake(b.head, 1, .55f);
    if (living) { shake(b.spine[2], 2, .22f); shake(b.clavicle[0], 3, .55f); shake(b.clavicle[1], 4, .55f); }
    if (living || still_ < .5f) { shake(b.hand[0], 5, 1.5f); shake(b.hand[1], 6, 1.5f); }
}

// ---------------------------------------------------------------------------------------------------------------------------
// Lips

void InstanceLife::lips(Wants& f, float dt) {
    if (track_.empty()) { mouthOpen_ = 0; return; }
    trackAt_ += dt;
    const float x = trackAt_ * trackRate_;
    if (!(x < float(track_.size()))) { track_.clear(); return; }
    const size_t i = size_t(std::max(0.f, x)); const float w = x - float(i);
    auto byte = [&](size_t k) { return k < track_.size() ? static_cast<unsigned char>(track_[k]) : static_cast<unsigned char>(0); };
    const float on = share_[7] * shared().settings.lips * presence_;
    std::array<float, WantCount> v{};
    if (voice_ == Voice::Lips) {
        // Shapes, two steps ahead of what is heard (the lips are): they meet when the track says so, whatever comes before.
        const auto now = byte(i + 1), next = byte(i + 2); const float open = mix(float(now & 15), float(next & 15), w) / 15;
        const int shape = now >> 4 & 7, then = next >> 4 & 7;
        mouthOpen_ = shape == 6 ? 0.f : approach(mouthOpen_, open, open > mouthOpen_ ? 50.f : 34.f, dt);
        auto put = [&](int s, float share) {
            const float o = mouthOpen_ * share;
            switch (s) {
            case 1: v[WantA] += .54f * o; break;
            case 2: v[WantI] += .32f * o; v[WantA] += .05f * o; break;
            case 3: v[WantU] += .34f * o; break;
            case 4: v[WantE] += .42f * o; break;
            case 5: v[WantO] += .48f * o; break;
            case 7: v[WantI] += .24f * o; v[WantTeeth] += .10f * o; break;
            default: break;
            }
        };
        put(shape, 1 - w); put(then, w);
    } else {
        // From the loudness alone, a little ahead of it.
        auto at = [&](size_t k) { return float(byte(k)) / 255; };
        const float loud = mix(at(i + 1), at(i + 2), w);
        mouthOpen_ = approach(mouthOpen_, loud, loud > mouthOpen_ ? 40.f : 22.f, dt);
        const float o = mouthOpen_, open = std::pow(o, .8f), c = wander(speechSeed_ + 71, trackAt_ * 3.1f);
        switch (voice_) {
        case Voice::Cry:
            // Open vowels that change with the loudness and wander: never one shape held.
            v[WantA] = open * (.50f + .11f * c); v[WantE] = open * .18f * unit(.4f - c); v[WantO] = open * .20f * unit(.3f + c); v[WantI] = o * .08f * unit(1 - o * 1.5f);
            break;
        case Voice::Grit: v[WantTeeth] = .20f * unit(.45f + .5f * o) * unit(o * 6); v[WantCornerDown] = .12f * unit(o * 5); v[WantE] = open * .06f; break;
        case Voice::Breath: v[WantA] = open * .07f; v[WantO] = open * .03f; break;
        default: {
            // Speech: a new vowel seven times a second, held by the loudness.
            const float n = trackAt_ * 7; const auto k = uint32_t(n); const float u = smooth((n - float(k)) * 1.6f);
            static constexpr std::pair<Want, float> vowels[] = {{WantA, .50f}, {WantI, .27f}, {WantE, .36f}, {WantO, .42f}, {WantU, .28f}, {WantA, .42f}, {WantE, .32f}};
            auto say = [&](uint32_t j, float share) { const auto& [shape, size] = vowels[size_t(dice(speechSeed_, j) * 6.99f)]; v[shape] += size * open * share; };
            say(k, u); if (k) say(k - 1, 1 - u);
        }
        }
    }
    // The mouth is the sound's while there is one; what she feels keeps a third of it.
    const float keep = mix(1.f, voice_ == Voice::Breath ? .88f : .35f, unit(mouthOpen_ * 3) * on);
    for (auto* side : {&f.l, &f.r}) for (size_t key = WantA; key < WantCount; ++key) {
        // Quiet breathing must not erase the held expression. Explicit spoken shapes still take priority.
        const float weight = voice_ == Voice::Lips ? mix(1.f, key >= WantAche ? 0.f : .35f, on) : keep;
        (*side)[key] = (*side)[key] * weight + v[key] * on;
    }
}

// ---------------------------------------------------------------------------------------------------------------------------
// From wants to the weights of this model

bool InstanceLife::draw(const Instance& instance, const Wants& f, float blink, float dt) {
    const auto& a = *anatomy_;
    auto given = [&](Key k) { const int m = a.morph[k]; return m >= 0 && size_t(m) < instance.morphWeights.size() ? instance.morphWeights[size_t(m)] : 0.f; };
    // What somebody else shows on this face stays theirs: a dance, a tool, a server's own expressions. The layer comes back
    // when that has been still for a while.
    static constexpr std::array<Key, 6> lidKeys{KeyBlink, KeyBlinkL, KeyBlinkR, KeySmile, KeySmileL, KeySmileR};
    static constexpr std::array<Key, 13> browKeys{KeyWorry, KeyWorryL, KeyWorryR, KeyAngry, KeyAngryL, KeyAngryR, KeyUp, KeyUpL, KeyUpR, KeyDown, KeyDownL, KeyDownR, KeyGlad};
    static constexpr std::array<Key, 17> mouthKeys{KeyAche, KeyAcheOpen, KeyPuff, KeyA, KeyI, KeyU, KeyE, KeyO, KeyN, KeyPress, KeyTeeth, KeyCornerUp, KeyCornerUpL, KeyCornerUpR, KeyCornerDown, KeyCornerDownL, KeyCornerDownR};
    auto region = [&](size_t r, const auto& keys) {
        float v = 0; for (Key k : keys) v = std::max(v, std::fabs(given(k)));
        busy_[r] = v > .02f ? 1.5f : std::max(0.f, busy_[r] - dt); taken_[r] = fresh_ ? (busy_[r] > 0 ? 1.f : 0.f) : approach(taken_[r], busy_[r] > 0 ? 1.f : 0.f, busy_[r] > 0 ? 14.f : 5.f, dt);
        if (taken_[r] > .995f) taken_[r] = 1;
    };
    region(0, lidKeys); region(1, browKeys); region(2, mouthKeys);
    const float lids = (1 - taken_[0]) * presence_, brows = (1 - taken_[1]) * presence_, lips = (1 - taken_[2]) * presence_, lidsOn = lids * share_[1];
    // Brows and lips are flesh and lag a little behind what moves them; lids have a curve of their own.
    for (int s = 0; s < 2; ++s) { auto& w = s ? worn_.r : worn_.l; const auto& v = s ? f.r : f.l; for (size_t k = 0; k < WantCount; ++k) w[k] = fresh_ || k == WantShut || k == WantSmile ? v[k] : approach(w[k], v[k], k < WantShut ? 32.f : k == WantPupil ? 9.f : 38.f, dt); }
    std::array<float, KeyCount> w{};
    auto way = [&](Key k) { return std::max(a.travel[k], k >= KeyA && k <= KeyO ? .05f : .04f); };
    auto sided = [&](Want v, Key both, Key l, Key r, float share) {
        const float x = std::max(0.f, worn_.l[v]) * share, y = std::max(0.f, worn_.r[v]) * share;
        if (a.has(l)) {
            // What both sides share goes to the one for both, the rest to the side that has more: no step where they part.
            const float common = a.has(both) ? std::min(x, y) : 0.f;
            if (common > 0) w[both] += common / way(both);
            w[l] += (x - common) / way(l); w[r] += (y - common) / way(r);
        } else if (a.has(both)) w[both] += (x + y) * .5f / way(both);
    };
    auto one = [&](Want v, Key k, float share) { if (a.has(k)) w[k] += std::max(0.f, (worn_.l[v] + worn_.r[v]) * .5f) * share / way(k); };
    sided(WantWorry, KeyWorry, KeyWorryL, KeyWorryR, brows); sided(WantAngry, KeyAngry, KeyAngryL, KeyAngryR, brows); sided(WantUp, KeyUp, KeyUpL, KeyUpR, brows); sided(WantDown, KeyDown, KeyDownL, KeyDownR, brows);
    one(WantGlad, a.has(KeyGlad) ? KeyGlad : KeyUp, brows * (a.has(KeyGlad) ? 1.f : .5f));
    one(WantA, KeyA, lips); one(WantI, KeyI, lips); one(WantU, KeyU, lips); one(WantE, KeyE, lips); one(WantO, KeyO, lips); one(WantN, KeyN, lips);
    one(WantPress, a.has(KeyPress) ? KeyPress : KeyCornerDown, lips); one(WantTeeth, a.has(KeyTeeth) ? KeyTeeth : KeyI, lips); one(WantPuff, KeyPuff, lips);
    sided(WantCornerUp, KeyCornerUp, KeyCornerUpL, KeyCornerUpR, lips); sided(WantCornerDown, KeyCornerDown, KeyCornerDownL, KeyCornerDownR, lips);
    // Vowels, teeth and corners often move the very same vertices. Respect a single mouth's range, also on small
    // mouths whose authored corner key is a whole frown. Keep manual weights outside the automatic budget.
    one(WantAche, KeyAche, lips); one(WantAcheOpen, KeyAcheOpen, lips);
    static constexpr Key opening[]{KeyA, KeyI, KeyU, KeyE, KeyO, KeyN, KeyPress, KeyTeeth, KeyAche, KeyAcheOpen};
    float open = 0;
    for (Key k : opening) if (a.has(k)) open += w[k];
    const float alert = smooth(mood_[Awake]), limit = mix(.66f, 1.f, alert);
    if (open > limit) for (Key k : opening) w[k] *= limit / open;
    const float corner = mix(.19f, .73f, alert) * (1 - .56f * unit(open));
    for (const auto& pair : {std::pair{KeyCornerUp, KeyCornerDown}, std::pair{KeyCornerUpL, KeyCornerDownL}, std::pair{KeyCornerUpR, KeyCornerDownR}}) {
        const float net = w[pair.first] - w[pair.second];
        const float left = pair.first == KeyCornerUp ? corner : std::max(0.f, corner - w[KeyCornerUp] - w[KeyCornerDown]);
        w[pair.first] = std::clamp(net, 0.f, left); w[pair.second] = std::clamp(-net, 0.f, left);
    }
    w[KeyPupil] = std::max(0.f, worn_.l[WantPupil]) * lids;
    // The light goes out of the eyes; a look of a material at once, since every step of one would be another material.
    if (body_ == Body::Dead) w[KeyDull] = (a.material[KeyDull] ? (dead_ > 1.5f ? 1.f : 0.f) : smooth(dead_ / 3)) * presence_;
    const float awake = smooth(mood_[Awake]);
    w[KeyTears] = tears_ ? share_[0] * presence_ : 0.f; w[KeySweat] = sweat_ ? share_[0] * presence_ : 0.f;
    w[KeyBlush] = mood_[Blush] * share_[0] * presence_ * awake;
    // The lids in one budget: 1 is a closed eye, whatever closes it. What the face holds, what follows the eyes, then the blink
    // over both, along the mixture of the two ways to shut that the face has now: a smiling eye shuts as a smile, a plain one
    // flat, and the two never shut past each other.
    const float smiles = a.has(KeySmile) ? std::max(a.closes[KeySmile], .5f) : 0.f;
    const float there = unit(std::max(0.f, given(KeyBlink)) + std::max({0.f, given(KeyBlinkL), given(KeyBlinkR)}) + std::max(0.f, given(KeySmile)) * smiles);
    float lid[2] = {0, 0}, smiled[2] = {0, 0}, winks[2] = {0, 0};
    for (int s = 0; s < 2; ++s) {
        const auto& v = s ? worn_.r : worn_.l; const float shutNow = unit(blink) * lidsOn;
        float squeeze = smiles > 0 ? std::min(std::max(0.f, v[WantSmile]) * lids, 1 / smiles) : 0.f;
        // The further the lids are shut, the less they follow the eyes under them.
        float shut = v[WantShut] * lids + lidFollow_ * lidsOn * (1 - unit(v[WantShut])) + (smiles > 0 ? 0.f : std::max(0.f, v[WantSmile]) * lids * .6f);
        shut = std::clamp(shut, -.16f, std::max(0.f, 1 - squeeze * smiles - there));
        const float total = std::max(0.f, shut) + squeeze * smiles, left = std::max(0.f, 1 - total - there), part = total > .02f ? squeeze * smiles / total : 0.f;
        if (shut < 0) shut *= 1 - shutNow;
        shut += left * (1 - part) * shutNow; if (smiles > 0) squeeze += left * part * shutNow / smiles;
        if (const float wink = actWink_[s] * lidsOn; wink > 0) {
            // Shut the smiling way, on this side alone.
            const float all = std::max(0.f, 1 - there);
            if (a.has(s ? KeySmileR : KeySmileL)) { shut = mix(shut, 0.f, wink); squeeze *= 1 - wink; winks[s] = wink * all; } else { shut = mix(shut, all, wink); squeeze *= 1 - wink; }
        }
        lid[s] = shut; smiled[s] = squeeze;
    }
    // The smile that both sides have; what one has more of is its own lid's.
    const float smile = std::min(smiled[0], smiled[1]);
    if (a.has(KeySmile)) { w[KeySmile] = smile; for (int s = 0; s < 2; ++s) lid[s] += (smiled[s] - smile) * smiles; }
    for (int s = 0; s < 2; ++s) if (winks[s] > 0) { const Key k = s ? KeySmileR : KeySmileL; w[k] = std::max(0.f, std::min(winks[s], 1 - there - std::max(0.f, lid[s]) - smile * smiles)) / a.closes[k]; }
    if (a.has(KeyBlinkL)) { const float common = a.has(KeyBlink) ? std::min(lid[0], lid[1]) : 0.f; w[KeyBlink] = common; w[KeyBlinkL] = (lid[0] - common) / a.closes[KeyBlinkL]; w[KeyBlinkR] = (lid[1] - common) / a.closes[KeyBlinkR]; }
    else if (a.has(KeyBlink)) w[KeyBlink] = (lid[0] + lid[1]) * .5f;
    if (a.lookMorphs) {
        const float on = presence_ * shared().settings.gaze * share_[2];
        w[KeyLookL] = unit(eyeYaw_ / 22) * on; w[KeyLookR] = unit(-eyeYaw_ / 22) * on; w[KeyLookU] = unit(-eyePitch_ / 16) * on; w[KeyLookD] = unit(eyePitch_ / 16) * on;
    }
    // When all facial channels belong to a pose, even a held breath, the eyes and the passive jaw must leave it alone.
    if (!(parts_ & (PartMood | PartLids | PartMouth | PartEyes))) w.fill(0);
    // A weight is written when what it moves has gone about a third of a pixel: near by that is every frame of a blink and few
    // others, far off only what is held.
    bool changed = false, lidsMove = false;
    float previousOpen = 0;
    for (Key k : opening) previousOpen += shown_[k];
    bool mouthMoves = previousOpen > limit + .00001f;
    for (size_t i = 0; i < KeyCount; ++i) {
        const auto k = Key(i);
        if (!a.has(k)) continue;
        const bool lidKey = k <= KeySmileR, mouthKey = (k >= KeyA && k <= KeyPuff) || k == KeyAche || k == KeyAcheOpen;
        float& to = w[i];
        to = lidKey ? std::clamp(to, -.2f, 1.f) : unit(to);
        if (std::fabs(to) < .004f) to = 0; else if (!mouthKey && to > .996f) to = 1;
        const float d = std::fabs(to - shown_[i]);
        if (d == 0) continue;
        const float least = std::min(.34f, std::max(lidKey ? .008f : a.material[i] ? .06f : .01f, .33f / (std::max(a.travel[i], .1f) * irisPixels_)));
        if (d < least && to != 0 && to != 1) continue;
        if (lidKey) lidsMove = true;
        else if (mouthKey) mouthMoves = true;
        else { shown_[i] = to; changed = true; }
    }
    // Write each constrained region as a unit. Otherwise a released vowel can remain for
    // several frames alongside its replacement, especially at a distance or on a held pose.
    if (lidsMove) for (Key k : lidKeys) if (a.has(k)) shown_[k] = w[k];
    if (mouthMoves) for (Key k : mouthKeys) if (a.has(k)) shown_[k] = w[k];
    changed = changed || lidsMove || mouthMoves;
    if (changed) faceVersion_ = nextFace();
    return changed;
}
void InstanceLife::face(std::vector<float>& weights) const {
    if (!anatomy_) return;
    for (size_t i = 0; i < KeyCount; ++i) {
        const float v = shown_[i]; const int m = anatomy_->morph[i];
        if (v == 0 || m < 0 || size_t(m) >= weights.size()) continue;
        auto& w = weights[size_t(m)];
        w = v < 0 ? w + v : std::max(w, std::min(w + v, 1.f));
    }
}

// ---------------------------------------------------------------------------------------------------------------------------
// Hands

// Fallback for an unposed hand when neither the Source joint solver nor the physical finger controller
// owns it. The same event seed determines the leading side, timing and fingers without advancing the face RNG.
void InstanceLife::fingersReact(Event kind, float strength, int bone) {
    if (strength <= 0 || !anatomy_ || shared().settings.hands <= 0) return;
    const auto& b = anatomy_->bones;
    const bool relax = kind == Event::Faint || kind == Event::Death;
    int side = -1;
    for (int k = bone, depth = 0; !relax && k >= 0 && size_t(k) < anatomy_->parent.size() && depth < 12; ++depth, k = anatomy_->parent[size_t(k)]) {
        if (k == b.thigh[0] || k == b.thigh[1] || k == b.calf[0] || k == b.calf[1] || k == b.foot[0] || k == b.foot[1]) return;
        for (int j = 0; j < 2; ++j)
            if (k == b.hand[j] || k == b.forearm[j] || k == b.upperArm[j]) side = j;
        if (side >= 0) break;
    }
    const int lead = side >= 0 ? side : dice(rng_, 511) > .5f ? 1 : 0;
    for (int j = 0; j < 2; ++j) {
        if (anatomy_->fingers[j].empty() || (!relax && lead != j) || handPosed_[j]) continue;
        const uint32_t key = rng_ + uint32_t(j) * 111u;
        const float slow = dice(key, 512);
        const float gain = relax ? .25f + strength * .18f : strength * (side >= 0 ? .69f : .34f);
        auto& n = nerve_[j];
        if (!relax && n.age >= 0 && n.age < .17f && n.strength >= gain) continue;
        const uint8_t mask = relax ? 0x1f : dice(key, 514) < .45f ? 0x1c : 0x0e;
        n = Nerve{0, gain, mask, j == lead ? .03f : .17f, (relax ? 1.2f : .75f) + .63f * slow,
                  dice(key, 515) > .5f ? .044f : -.038f, relax};
    }
}

void InstanceLife::hands(float dt, bool others) {
    const auto& a = *anatomy_;
    const float on = presence_ * share_[6] * shared().settings.hands, k = shared().settings.feeling;
    if ((poseCheck_ & 7) == 1 || !fingersKnown_) for (int s = 0; s < 2; ++s) {
        // Most of the game's animations say nothing of the fingers: they stand the same 28 to 36 degrees off this model's own rest in
        // all of them, and are turned from there. Fingers that keep moving, or that are further off, are the animation's (whoever aims
        // has them round the gun, 68 to 96 degrees off), and off their rest in a body that does not move itself they were posed by a
        // tool: these stay as they are. (A living body's hand that a tool has posed: Lua says so.)
        auto& off = fingerOff_[s];
        float moved = 1, most = 1;
        for (size_t n = 0; n < a.fingers[s].size(); ++n) {
            const auto& j = a.fingers[s][n]; const int p = a.parent[size_t(j.bone)];
            if (p < 0) continue;
            const btQuaternion now = animated_[size_t(p)].getRotation().inverse() * animated_[size_t(j.bone)].getRotation(), rest = a.rest[size_t(p)].getRotation().inverse() * a.rest[size_t(j.bone)].getRotation();
            btQuaternion to = now.inverse() * rest; if (to.w() < 0) to = -to;
            moved = std::min(moved, std::fabs(to.dot(off[n]))); most = std::min(most, to.w()); off[n] = to;
        }
        fingersOff_[s] = 2 * std::acos(std::min(most, 1.f)) / Degree;
        fingersMove_[s] = !fingersKnown_ ? 0.f : moved < .99999f ? std::min(1.4f, fingersMove_[s] + .12f) : std::max(0.f, fingersMove_[s] - .06f);
        // (How far that is depends on the model's own rest; the least one has seen of her says it, within reason.)
        if (body_ == Body::Living && fingersMove_[s] <= 0) fingersUsual_[s] = std::clamp(fingersOff_[s], 30.f, fingersUsual_[s]);
        handPosed_[s] = body_ == Body::Living ? fingersMove_[s] > .55f || fingersOff_[s] > fingersUsual_[s] + (handPosed_[s] ? 16.f : 19.f) : most < .99994f;
    }
    fingersKnown_ = true;
    const float tense = unit(std::max({mood_[Pain] * k * 1.1f, mood_[Strain] * k * 1.3f, shock_ * 1.2f, mood_[Anger] * .8f, mood_[Shiver] * .8f})), awake = smooth(mood_[Awake]);
    const bool idle = distance_ < shared().settings.nearby * .6f && body_ == Body::Living;
    struct Curl { float finger[3], thumb[3], rate; };   // times the resting angle; the thumb in degrees (active_model.lua's thumbPose has the same); 1/s
    static constexpr Curl Press{{.35f, .62f, .5f}, {4, 10, 10}, 12};
    static constexpr Curl Rest{{1, 1, 1}, {12, 16, 12}, 7}, Holding{{1.25f, 1.65f, 1.4f}, {18, 25, 18}, 16}, Fist{{1.45f, 1.85f, 1.9f}, {24, 35, 24}, 20}, Spread{{-.12f, .05f, 0}, {-4, 4, 5}, 20},
        Limp{{.85f, .9f, .8f}, {12, 16, 13}, 5}, Tense{{1.1f, 1.27f, 1.35f}, {14, 20, 16}, 14}, Support{{.95f, 1.35f, 1.1f}, {12, 18, 12}, 14};
    if ((fidgetIn_ -= dt) <= 0) { fidgetIn_ = span(7, .5f, 2.5f, 20.f); fidgetAt_ = 0; fidgetHand_ = chance() < .5f ? 0 : 1; }
    if (fidgetAt_ >= 0 && (fidgetAt_ += dt) > 1.6f) fidgetAt_ = -1;
    const float fidget = fidgetAt_ < 0 || !idle ? 0.f : pulse(fidgetAt_, .35f, .25f, .8f) * std::min(1.f, shared().settings.idle);
    for (int s = 0; s < 2; ++s) {
        const bool leave = others || grip_[s] == Grip::Leave || handPosed_[s] || a.fingers[s].empty();
        handShare_[s] = std::min(approach(handShare_[s], leave ? 0.f : on, 9, dt), presence_);
        if ((leave || on <= 0) && handShare_[s] < .01f) handShare_[s] = 0;
        hold_[s] = living_ > 0 && (grip_[s] == Grip::Grip || grip_[s] == Grip::Support);
        if (handShare_[s] <= 0) continue;
        for (size_t n = 0; n < a.fingers[s].size(); ++n) {
            const auto& j = a.fingers[s][n]; auto& at = joints_[s][n];
            auto angle = [&](const Curl& c) { return j.finger == 0 ? c.thumb[j.link] * Degree : j.rest * c.finger[j.link]; };
            float to, rate;
            switch (grip_[s]) {
            case Grip::Grip:
                to = angle(Holding); rate = Holding.rate;
                // The forefinger along the trigger.
                if (j.finger == 1) to = (j.link == 0 ? 34.f : j.link == 1 ? 38.f : 14.f) * Degree;
                break;
            case Grip::Support: to = angle(Support); rate = Support.rate; break;
            case Grip::Fist: to = angle(Fist); rate = Fist.rate; break;
            case Grip::Spread: to = angle(Spread); rate = Spread.rate; break;
            case Grip::Rest: to = angle(Rest); rate = Rest.rate; break;
            case Grip::Limp: to = angle(Limp); rate = Limp.rate; break;
            default:
                to = mix(angle(Rest), angle(tense > .75f ? Fist : Tense), smooth(tense * (tense > .75f ? 1.f : 1.33f))); rate = mix(Rest.rate, 15.f, tense);
                if (actSpread_ > 0) { to = mix(to, angle(Spread), unit(actSpread_ * 1.2f)); rate = 24; }
                if (awake < 1) { to = mix(angle(Limp), to, awake); rate = mix(Limp.rate, rate, awake); }
                // No two fingers at rest are quite alike, and none is quite still.
                if (j.finger > 0) to *= 1 + .1f * (dice(seed_, uint32_t(60 + j.finger + s * 8)) - .5f) * 2;
                if (idle && j.link < 2) to += 4.2f * Degree / float(j.link + 1) * wander(seed_ + uint32_t(100 + s * 20 + j.finger * 3), clock_ * .41f) * awake * std::min(1.2f, shared().settings.idle);
                // One after the other, as fingers do.
                if (fidget > 0 && s == fidgetHand_) to += (j.finger == 0 ? 7.f : 15.f) * Degree * awake * pulse(fidgetAt_ - .06f * float(j.finger), .35f, .2f, .75f) * std::min(1.f, shared().settings.idle);
                break;
            }
            if (stiffAt_ >= 0) {
                // Drawn in, the thumb inside; a fine tremble that dies away; then they open.
                const float e = smooth(stiffAt_ / .25f) * (1 - smooth((stiffAt_ - .55f * stiffFor_) / (.45f * stiffFor_))); to = mix(to, angle(Fist) * 1.08f, e); rate = std::max(rate, 22.f);
                to += 3.2f * Degree * e * (1 - stiffAt_ / stiffFor_) * wander(seed_ + uint32_t(500 + s * 31 + int(n)), clock_ * 21);
            }
            if (const auto& fires = nerve_[s]; fires.age >= 0 && (fires.fingers >> j.finger & 1)
                && (grip_[s] == Grip::Auto || grip_[s] == Grip::Limp || grip_[s] == Grip::Rest)) {
                const float delay = fires.lead + .016f * float(j.link) + std::fabs(fires.ripple) * float(fires.ripple < 0 ? 4 - j.finger : j.finger);
                const float t = (fires.age - delay) / fires.span;
                const float move = fires.opens ? .31f * pulse(t, .085f, .03f, .14f) - .65f * pulse(t - .13f, .23f, .09f, .55f)
                                               : pulse(t, .135f, .06f, .805f);
                to += (j.finger == 0 ? 12.f : j.link == 0 ? 30.f : j.link == 1 ? 42.f : 26.f) * Degree * fires.strength * move;
                rate = 38;
            }
            // Flat on a wound, loose where it only rests.
            if (reach_[s].share > 0) { to = mix(to, mix(angle(Rest) * .75f, angle(Press), smooth(reach_[s].strength * 1.5f)), reach_[s].share); rate = std::max(rate, Press.rate * mix(.5f, 1.f, reach_[s].strength)); }
            to = std::clamp(to, j.low, j.high) - j.bind;
            at = fresh_ ? to : approach(at, to, rate, dt);
            // In the bone's own axes this turn is always about the same line.
            btQuaternion v = fingerOff_[s][n] * btQuaternion(a.fingerAxis[s][n], at);
            if (v.w() < 0) v = -v;
            if (const float share = handShare_[s]; share < 1) v = btQuaternion(v.x() * share, v.y() * share, v.z() * share, 1 + (v.w() - 1) * share).normalized();
            if (v.w() > .9999995f) continue;
            turn_[size_t(j.bone)] = (v * turn_[size_t(j.bone)]).normalized();
            turned_[size_t(j.bone)] = 1; anyTurn_ = true;
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------------
// The frame

void InstanceLife::ease(float dt) {
    const auto& set = shared().settings;
    for (size_t i = 0; i < MoodCount; ++i) {
        // Running normally leaves a long after-breath. A hurt body's own clock already includes that decay.
        const bool down = i == Breath && (body_ == Body::Out || ((body_ == Body::Limp || body_ == Body::Driven) &&
            (mood_[Pain] > .04f || mood_[Fading] > .02f)));
        const float rate = want_[i] > mood_[i] ? MoodPace[i].up : down ? .72f : MoodPace[i].down;
        mood_[i] = fresh_ ? want_[i] : approach(mood_[i], want_[i], rate, dt);
    }
    for (size_t i = 0; i < share_.size(); ++i) {
        const float to = parts_ >> i & 1 ? 1.f : 0.f, step = shareRate_ * dt;
        share_[i] = fresh_ ? to : share_[i] + std::clamp(to - share_[i], -step, step);
    }
    const float lives = body_ == Body::Living ? 1.f : 0.f; living_ = fresh_ ? lives : living_ + std::clamp(lives - living_, -4 * dt, 3 * dt);
    const float on = leaving_ || set.on <= 0 ? 0.f : 1.f;
    presence_ = fresh_ ? on : presence_ + std::clamp(on - presence_, -4 * dt, 4 * dt);
}
void InstanceLife::missed(float seconds) {
    mood_ = want_;
    for (auto& a : acts_) a.kind = Event::Count;
    for (auto& b : bends_) b = Bend{};
    sink_ = Bend{}; bent_ = false; shock_ = 0; cold_ = std::max(0.f, cold_ - seconds); exertion_ *= std::exp(-seconds / 26);
    if (!track_.empty()) trackAt_ += seconds;
    if (look_.seconds > 0) lookFor_ -= seconds;
    for (auto& r : reach_) { r.left -= seconds; if (r.left <= 0) r = Reaching{}; }
    if (dying_) dead_ += seconds;
    nerve_[0] = nerve_[1] = lidNerve_ = lipNerve_ = Nerve{}; stiffAt_ = -1; release_ = Release{}; for (auto& f : flesh_) { f.at = f.rest; f.speed = 0; } fleshMoves_ = false; airOut_.age = -1; pressed_ = 0;
    living_ = body_ == Body::Living ? 1.f : 0.f; restShare_ = mayRest_ || body_ == Body::Living ? 1.f : 0.f;
    blinkAt_ = -1; turnIn_ = smallIn_ = 0; still_ = 0;
}
// How far, in pixels, anything is from where it was given out last: a turn times its lever. (Beyond a few it stops counting.)
float InstanceLife::shows(float pixels) const {
    float most = ((shift_ - shiftBefore_).length() + (lift_ - liftBefore_).length()) * pixels;
    for (size_t i = 0; i < turn_.size() && most < 4; ++i) {
        if (!turned_[i] && !turnedBefore_[i]) continue;
        const btQuaternion &p = turn_[i], &q = turnBefore_[i]; float d = 0, e = 0;
        for (int k = 0; k < 4; ++k) { d += (p[k] - q[k]) * (p[k] - q[k]); e += (p[k] + q[k]) * (p[k] + q[k]); }
        most += 2 * std::sqrt(std::min(d, e)) * anatomy_->lever[i] * pixels;
    }
    return most;
}
bool InstanceLife::step(const Instance& instance, const Frame& all) {
    if (failed() || !anatomy_ || animated_.size() != anatomy_->rest.size() || time_ == stepped_) return false;
    const auto started = std::chrono::steady_clock::now();
    const auto& a = *anatomy_;
    const double passed = stepped_ < 0 ? 0 : time_ - stepped_;
    const float dt = passed < 0 || passed > 1 ? 0.f : float(std::min(passed, .1));
    for (const auto& t : animated_) if (!finite(t.getOrigin()) || !std::isfinite(t.getBasis().determinant())) return false;
    distance_ = all.eyeKnown ? (all.eye - eyesNow_).length() : 0.f;
    // Far away: the lids and what she feels, a few times a second, and no motion of the body.
    const bool close = distance_ <= all.settings.distant;
    if (!close && !fresh_ && passed >= 0 && passed < .12) return false;
    const float pixels = all.pixels > 0 && all.eyeKnown ? all.pixels / std::max(distance_, 1.f) : 100.f;
    headPixels_ = .14f * a.height * pixels; irisPixels_ = std::max(a.iris * a.scale * pixels, .1f);
    if (passed > 1 && !fresh_) missed(float(std::min(passed, 3600.)));
    // Nothing to do: switched off, posed, or dead for a while (until she is turned over: jaw and lids follow).
    if (lifeless() && presence_ > 0 && (headNow_.getBasis()[2] - quietHead_).length2() > .02f) { quiet_ = false; settled_ = 0; quietHead_ = headNow_.getBasis()[2]; }
    if (quiet_ && !leaving_ && (all.settings.on <= 0) == (presence_ <= 0)) { stepped_ = time_; cost_ = 0; return false; }
    // Who lies still has one clock for all she does, 22 times a second, unless something is just happening or one would see the
    // steps; beyond the nearest few nothing of her moves but the lids. Whatever moves is skinned, uploaded and traced anew.
    const bool rests = resting() && !fresh_, holds = rests && !mayRest_ && body_ != Body::Living && !leaving_ && all.settings.on > 0;
    if (rests && body_ != Body::Living && passed >= 0 && passed < 1 / 22. - 1e-3) {
        bool busy = pace_ > 27 || turning_ * Degree * a.lever[size_t(a.bones.head)] * pixels > 2 || blinkAt_ >= 0 || bent_ || stirs() || !track_.empty() || reach_[0].bone >= 0 || reach_[1].bone >= 0; for (const auto& one : acts_) busy = busy || one.kind != Event::Count;
        if (!busy) return false;
    }
    stepped_ = time_; clock_ += dt; if (clock_ > 7200) clock_ -= 7200;      // small enough for a float to count tremblings by
    if (body_ == Body::Dead) { want_[Awake] = 0; if (!dying_) { dying_ = true; dead_ = 9; dies(); } }
    if (dying_) dead_ += dt;
    // The new body may already be hurt. Its first breath needs the inherited mood, even if
    // it missed the impact event during the handoff from the NPC.
    ease(dt);
    if (fresh_) { blinkIn_ = chance(.4f, 4.f); sighIn_ = chance(25.f, 160.f); swallowIn_ = chance(8.f, 90.f); turnIn_ = 0; if (!strokeCount_) { volume_ = dying_ ? -.05f : chance(0.f, .4f); nextBreath(); } }   // (what happened to her before she was seen has drawn its own)
    if (rests && !holds) { turnBefore_ = turn_; turnedBefore_ = turned_; shiftBefore_ = shift_; liftBefore_ = lift_; anyBefore_ = anyTurn_; plantBefore_ = plant_; }
    if (!holds) {
        std::fill(turn_.begin(), turn_.end(), btQuaternion::getIdentity()); std::fill(turned_.begin(), turned_.end(), uint8_t(0));
        anyTurn_ = plant_ = false; hold_[0] = hold_[1] = false; shift_ = lift_ = {0, 0, 0};
    }
    if ((++poseCheck_ & 7) == 1 || fresh_) {
        // Eyes that a tool has turned are the tool's.
        const auto& b = a.bones; eyesPosed_ = false;
        for (int s = 0; s < 2; ++s) if (const int e = b.eye[s]; e >= 0) {
            const btQuaternion now = animated_[size_t(b.head)].getRotation().inverse() * animated_[size_t(e)].getRotation(), rest = a.rest[size_t(b.head)].getRotation().inverse() * a.rest[size_t(e)].getRotation();
            eyesPosed_ = eyesPosed_ || std::fabs(now.dot(rest)) < .99998f;
        }
    }
    for (int s = 0; s < 2; ++s) {
        // A hand on its way to a wound, or back. One that has got something to hold goes at once.
        auto& r = reach_[s]; if (r.bone < 0) continue;
        r.left -= dt;
        const bool stays = r.left > 0 && body_ == Body::Living && !leaving_ && grip_[s] != Grip::Grip && grip_[s] != Grip::Support && grip_[s] != Grip::Leave && mood_[Awake] > .5f;
        r.share = std::clamp(r.share + (stays ? dt / mix(1.f, .36f, r.strength) : -dt / (leaving_ ? .3f : .75f)), 0.f, 1.f);
        if (!stays && r.share <= 0) r.bone = -1;
    }
    const btMatrix3x3 body = frame();
    breathe(dt); slacken(dt);
    Wants f;
    feel(f, dt); hurtFace(f, dt); acting(f, dt); subtle(f, dt);
    for (auto* s : {&f.l, &f.r}) for (auto& v : *s) v *= share_[0];
    if (close && !holds) {
        bends(dt, body);
        if (living_ > 0) { heave(); stand(dt, body); carry(dt, body); }
        gaze(all, dt, body);
        tremble(dt, body);
        eyes(dt);
    } else if (!close) { eyeShare_ = 0; lidFollow_ = 0; fingersKnown_ = false; }
    else if (bent_) { for (auto& one : bends_) one = Bend{}; sink_ = Bend{}; bent_ = false; }     // not kept for when she may move again
    const float blinks = blinking(dt);
    lips(f, dt);
    if (close && !holds) hands(dt, instance.hands && instance.hands->usable());
    const float moved = rests && !holds ? shows(pixels) : 0.f;
    pace_ = moved / float(std::clamp(time_ - turnAt_, 1 / 240., 1.));
    // Who has nothing more to do is given out once more exactly, as she is to stay.
    settled_ = close && !holds ? settled_ + dt : 0.f; const bool last = settled_ > 3 && settled_ - dt <= 3;
    if (!rests || holds || moved >= .33f || last) turnAt_ = time_;
    else { turn_.swap(turnBefore_); turned_.swap(turnedBefore_); shift_ = shiftBefore_; lift_ = liftBefore_; anyTurn_ = anyBefore_; plant_ = plantBefore_; }
    // The chest and the belly: every frame while the body moves anyway; at rest only as often as an eye can tell, and only the nearest few.
    restShare_ += std::clamp((mayRest_ || !resting() || body_ == Body::Living ? 1.f : 0.f) - restShare_, -2.5f * dt, 2.5f * dt);
    const float air = close ? presence_ * share_[5] * all.settings.breath * smooth(restShare_) * (body_ == Body::Dance ? .5f : 1.f) : 0.f;
    // Of one who lies, the shoulders are seen from up close: further off than some four metres they lie still, and with them the arms, the
    // sleeves and whatever hangs there. And from three metres on eleven pictures of her breath a second look like twenty-two.
    const float away = resting() ? 1 - smooth((distance_ - 130) / 70) : 1.f; const double every = 1 / mix(22.f, 11.f, smooth((distance_ - 100) / 50)) - 1e-3;
    const Heave heavy = heaveOf(labour_);
    // Pressure is independent of the size of an ordinary breath. Keep the indentation of a real contact.
    const float press = std::min(pressed_, std::max(0.f, -ribs_));
    const Swell before = swellShown_, to = air > 0 ? Swell{(heavy.ribs * ribs_ - .32f * press) * air, heavy.belly * air_.at * bellyPart_ * air, body_ == Body::Dance ? 0.f : .40f * (heavy.lift + heavy.collar) * shoulders_ * air * (1 - herself()) * away} : Swell{};
    const float gap = std::max({std::fabs(to.ribs - before.ribs), std::fabs(to.belly - before.belly), std::fabs(to.rise - before.rise)});
    sinceShown_ += dt; drapes_ = !resting() || body_ == Body::Living || distance_ < (drapes_ ? 220.f : 180.f);
    if (!resting() || air <= 0 || gap > .16f || (sinceShown_ >= every && gap > std::clamp(.46f / pixels, .006f, .058f))) { swellShown_ = to; sinceShown_ = 0; grain_ = resting() && body_ != Body::Living ? std::clamp(.35f / pixels, .003f, .04f) : 0.f; }
    const bool changed = draw(instance, f, 1 - (1 - blinks) * (1 - unit(actBlink_)), dt) || !(swellShown_ == before);
    fresh_ = false;
    bool idle = !changed && track_.empty() && !bent_ && !stirs() && release_.age < 0; for (const auto& one : acts_) idle = idle && one.kind == Event::Count; for (const auto& r : reach_) idle = idle && r.bone < 0;
    if (!idle) settled_ = 0;
    quiet_ = idle && (presence_ <= 0 || (settled_ > 3 && (body_ == Body::Dead ? dead_ > 14 : parts_ == 0 && std::all_of(share_.begin(), share_.end(), [](float v) { return v <= 0; }))));
    cost_ = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
    return changed;
}
Json InstanceLife::info() const {
    Json moods = Json::object(), face = Json::object(), acts = Json::array();
    for (size_t i = 0; i < MoodCount; ++i) moods[std::string(MoodNames[i])] = mood_[i];
    for (size_t i = 0; i < KeyCount; ++i) if (shown_[i] != 0) face[std::string(KeyNames[i])] = shown_[i];
    for (const auto& a : acts_) if (a.kind != Event::Count) acts.push_back({{"kind", std::string(EventNames[size_t(a.kind)])}, {"age", a.age}, {"strength", a.strength}, {"style", a.style}});
    const float lids = std::max(0.f, shown_[KeyBlink] + std::max(shown_[KeyBlinkL], shown_[KeyBlinkR])) + shown_[KeySmile] * anatomy_->closes[KeySmile];
    return {{"moods", moods}, {"face", face}, {"acts", acts}, {"yaw", headYaw_.at}, {"pitch", headPitch_.at}, {"roll", headRoll_.at}, {"eyeYaw", eyeYaw_}, {"eyePitch", eyePitch_}, {"lids", lids}, {"mouth", mouthOpen_},
        {"breath", volume_}, {"rate", breathRate_}, {"depth", breathDepth_}, {"hurt", hurt_}, {"wince", wince_}, {"exertion", exertion_}, {"swell", ribs_ * presence_ * share_[5] * shared().settings.breath}, {"chest", swellShown_.ribs * anatomy_->height / 65}, {"belly", swellShown_.belly * anatomy_->height / 65}, {"shoulder", breathUnits()}, {"quiet", quiet_}, {"jaw", jaw_}, {"gape", gape_}, {"settling", release_.tail}, {"kind", std::string(nameOf(body_))}, {"parts", parts_}, {"target", int(look_.kind)}, {"away", away_}, {"presence", presence_},
        {"still", still_}, {"distance", distance_}, {"pixels", headPixels_}, {"ms", cost_}, {"error", error_},
        {"hands", {{"left", {{"share", handShare_[0]}, {"posed", handPosed_[0]}, {"off", fingersOff_[0]}, {"reach", reach_[0].share}}}, {"right", {{"share", handShare_[1]}, {"posed", handPosed_[1]}, {"off", fingersOff_[1]}, {"reach", reach_[1].share}}}}}};
}

} // namespace mmd::life
