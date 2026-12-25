// The life of a character: breath, eyes that look and blink, a head that follows them, a face for what she feels, hands that
// are hands, a body that starts, leans and trembles. It lies over what is there (the game's animation, a ragdoll's pose, a
// dance, the expressions the server sets) and writes into none of it.
//
// Lua tells facts when they change (module.cpp, SetLife and what follows it); here they become motion. A character's frame has
// two halves. InstanceLife::step runs beside those of the others on the frame's workers: it reads the pose the game gave,
// works out what to add to it, and the weights of the expressions. InstanceLife::pose, on the game's thread, puts the turns it
// found onto the next pose, before the skin, the hair and the clothing see it, so all of them follow by themselves. One frame
// between the two is not seen, and nobody waits.
//
// Faces are given as travel: how far a brow or a lip is to go, in heights of the iris, which is as good as the same size on
// every character. How far each expression of a model goes at full weight, how much of the eye it closes and how far the eyes
// may turn is measured once on its mesh (Face), by the thread that loads it: the same weight is a whisper on one face and a
// mask on the next.
//
// No game headers: tests/life_tests.cpp and the offline film (tests/life_film.cpp) run it alone.
#pragma once
#include "runtime.hpp"
#include "rig.hpp"
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace mmd::life {

// What moves the body, and what the layer may use of it.
// (Out: alive, and nothing she does is hers any more: nobody looks out of her eyes, no hand goes anywhere.)
enum class Body : uint8_t { Living, Limp, Driven, Dead, Dance, Posed, Out, Count };
enum Part : unsigned { PartMood = 1, PartLids = 2, PartEyes = 4, PartHead = 8, PartChest = 16, PartBreath = 32, PartHands = 64, PartMouth = 128, PartShiver = 256, PartAll = 511 };
unsigned partsOf(Body);
// What she feels. The first twelve have a face each (life.cpp, Faces); the rest are how her body is.
enum Mood : uint8_t { Pain, Fear, Surprise, Strain, Effort, Sad, Relief, Joy, Curious, Tired, Anger, Shy, FeelingCount, Calm = FeelingCount, Awake, Breath, Shiver, Tears, Sweat, Blush, Fading, Held, MoodCount };
enum Temper : uint8_t { Lively, Timid, Tempo, TemperCount };
enum class Event : uint8_t { Hit, Startle, Miss, Land, Lift, Release, Cold, Air, Cough, Gasp, Sigh, Yawn, Sob, Laugh, Swallow, Nod, Shake, Tilt, Blink, Wink, Faint, Wake, Death, Effort, Drop, Press, Nerve, Stiff, Gulp, Count };
enum class Grip : uint8_t { Auto, Grip, Support, Fist, Spread, Rest, Limp, Leave, Count };
// How a mouth follows a sound: from its loudness alone (Cry, Grit, Breath, Speech), or by a track of shapes (Lips).
enum class Voice : uint8_t { Cry, Grit, Breath, Speech, Lips, Count };
// By the names Lua uses; nothing for another word.
std::optional<Body> bodyNamed(std::string_view);
std::optional<Mood> moodNamed(std::string_view);
std::optional<Temper> temperNamed(std::string_view);
std::optional<Event> eventNamed(std::string_view);
std::optional<Grip> gripNamed(std::string_view);
std::optional<Voice> voiceNamed(std::string_view);
std::string_view nameOf(Body);
std::string_view nameOf(Event);
std::string_view nameOf(Mood);

// The expressions of a model the layer moves.
enum Key : uint8_t {
    KeyBlink, KeyBlinkL, KeyBlinkR,                      // the lids shut
    KeySmile, KeySmileL, KeySmileR,                      // shut and smiling, half of it from below
    KeyPupil, KeyDull,                                   // small pupils; the light in the eyes gone
    KeyWorry, KeyWorryL, KeyWorryR, KeyAngry, KeyAngryL, KeyAngryR, KeyUp, KeyUpL, KeyUpR, KeyDown, KeyDownL, KeyDownR, KeyGlad,   // brows
    KeyA, KeyI, KeyU, KeyE, KeyO, KeyN, KeyPress, KeyTeeth, KeyCornerUp, KeyCornerUpL, KeyCornerUpR, KeyCornerDown, KeyCornerDownL, KeyCornerDownR, KeyPuff,   // mouth, full cheeks
    KeyTears, KeySweat, KeyBlush,
    KeyLookL, KeyLookR, KeyLookU, KeyLookD,              // a set of four that turns the eyes, for a model without eye bones
    KeyAche, KeyAcheOpen,                               // authored lip-only shapes, verified against the model's vowels
    KeyCount
};
// An eye, measured. How far its iris may go each way before too little of it shows, before the white cuts into it or it comes
// through a lid (shares of its own size), the distance from its bone to its surface, and how far it is drawn forward there to
// stay in front of the white. A drawn eye can hardly look up: its upper lid covers the iris already.
struct Eye {
    enum Way { Out, In, Up, Down };
    int bone = -1;                                           // of the model
    bool there = false, measured = false;                    // there: it has an iris of its own; measured: with the limits below
    float width = .29f, height = .31f, lever = 1;            // PMX units
    btVector3 middle{0, 0, 0};                               // of the iris, PMX
    std::array<float, 4> limit{.15f, .15f, .05f, .15f}, forward{};
};
// The face of a model, measured once on its mesh.
struct Face {
    std::array<int, KeyCount> morph;                         // -1: it has none
    std::array<float, KeyCount> travel{};                    // how far it goes at full weight, heights of the iris (a vowel: how far it opens)
    std::array<float, KeyCount> closes{};                    // how much of the eye it shuts at full weight
    std::array<bool, KeyCount> material{};                   // it changes a material, not the shape
    float iris = .31f, lid = .7f;                            // the iris's height, PMX units; how far the upper lid falls in a blink, heights of the iris
    Eye eye[2];
    btVector3 mouth{0, 0, 0};                                // PMX: the middle of what a vowel moves, at the lips
    bool mouthThere = false;
    bool has(Key k) const { return morph[k] >= 0; }
    Face() { morph.fill(-1); }
};
Face measureFace(const Model&);
Eye measureEye(const Model&, int side, int bone);
// Kept in the model; made by the first who asks (prepareAsset does, on the thread that loads it).
std::shared_ptr<const Face> faceOf(const Model&);

// What a face is asked to show, for its left and its right side. Brows and mouth in heights of the iris, lids as shares of a
// closed eye, the rest as weights.
enum Want : uint8_t { WantWorry, WantAngry, WantUp, WantDown, WantGlad, WantShut, WantSmile, WantPupil, WantA, WantI, WantU, WantE, WantO, WantN, WantPress, WantTeeth, WantCornerUp, WantCornerDown, WantPuff, WantAche, WantAcheOpen, WantCount };
struct Wants { std::array<float, WantCount> l{}, r{}; };

// What a player set for all characters (LifeSettings).
struct Settings {
    float on = 1, feeling = 1, idle = 1, breath = 1, gaze = 1, hands = 1, lips = 1, resting = 8, nearby = 1200, distant = 3500;
    // False for another word. Percentages come as percentages.
    bool set(std::string_view name, double value);
};
// What every character shares in one frame. The game's thread writes it between frames; the workers only read it.
struct Frame {
    Settings settings;
    btVector3 eye{0, 0, 0};                                  // the player's camera, Source units
    bool eyeKnown = false;
    float pixels = 0;                                        // how many of the picture's a unit covers at a distance of one; 0: not told
    // Where the entities are that somebody looks at, by index. eyes: a character's or the player's, known to the frame; else the
    // entity's origin, to which each who looks adds the way she was told with it.
    struct Place { int entity = -1; btVector3 at{0, 0, 0}; bool eyes = false; };
    std::vector<Place> places;
    const Place* place(int entity) const { for (const auto& p : places) if (p.entity == entity) return &p; return nullptr; }
};
Frame& shared();

// The carrier's bones by what they are; the same for every character, looked up by name all the same.
struct Bones {
    int pelvis = -1, spine[4] = {-1, -1, -1, -1}, neck = -1, head = -1;
    int clavicle[2] = {-1, -1}, upperArm[2] = {-1, -1}, forearm[2] = {-1, -1}, hand[2] = {-1, -1};
    int thigh[2] = {-1, -1}, calf[2] = {-1, -1}, foot[2] = {-1, -1}, eye[2] = {-1, -1};
    bool body() const { return pelvis >= 0 && head >= 0 && neck >= 0 && spine[3] >= 0; }
};
struct FingerJoint { int bone = -1, finger = 0, link = 0; btVector3 axis{0, 0, 1}; float bind = 0, rest = 0, low = 0, high = 0; };   // radians
// What one model on one carrier can do, made once.
struct Anatomy : Face {
    Bones bones;
    std::vector<int> parent;                                 // the carrier's
    std::vector<btTransform> rest;
    btVector3 forward{0, -1, 0}, left{1, 0, 0}, up{0, 0, 1}; // the body at rest, in the carrier's space
    float height = 65, scale = 1;                            // from the floor to the eyes there, Source units; Source units to a PMX unit
    btVector3 eyeRest[2] = {{0, 0, 0}, {0, 0, 0}};           // the middles of the irises
    btVector3 eyes{0, 0, 0};                                 // between them (without eyes: where they would be)
    btVector3 mouthRest{0, 0, 0};                            // (without one that opens: where it would be)
    float yaw = 8, raise = 3, lower = 8;                     // how far she looks with the eyes alone, degrees
    std::vector<FingerJoint> fingers[2];
    std::vector<btVector3> fingerAxis[2];                    // each joint's axis in the carrier bone's own axes
    // What a breath moves of the model beside the turns of the trunk: the ribs and the belly, which swell; the collarbones and the
    // upper arms, for one who lies; and what hangs on one of them and only rides along, as far as the place it hangs from goes.
    enum Breathes : uint8_t { Ribs, Belly, CollarL, CollarR, ArmL, ArmR, BreathParts };
    struct Breather { int bone; uint8_t part; };
    struct Rider { int bone; uint8_t part; btVector3 at; };  // at: that place at rest, in the carrier's space
    std::vector<Breather> swell;
    std::vector<Rider> riders;
    std::vector<int> drape;                                  // the loose bones that hang from the neck and the head: hair, a ribbon. Some of it lies on the chest
    float front[2] = {6, 5}, side[2] = {5, 4.5f};            // of ribs and belly: from where they swell from to the skin, units of a 65-unit body
    float from[2] = {-3.4f, -6}, neckAt = 7.8f;              // where the ribs and the belly begin and where the neck stands, over Spine4, the same units
    std::vector<float> lever;                                // from each carrier bone to the farthest thing that hangs on it, Source units
    btVector3 palm[2] = {{0, 0, 0}, {0, 0, 0}}, along[2] = {{0, 0, 0}, {0, 0, 0}};   // of each hand at rest: where the palm faces, where the fingers point (none: 0)
    float palmWay[2] = {3, 3};                               // from the wrist to the middle of the palm, Source units
    bool lookMorphs = false;                                 // no eye bones, but all four expressions that turn the eyes
};
std::shared_ptr<const Anatomy> buildAnatomy(const Model&, const Rig&);
// Kept while the model lives; built by the first who asks.
std::shared_ptr<const Anatomy> anatomyOf(const std::shared_ptr<Model>&, const std::shared_ptr<const Rig>&);
// Where an iris goes for a look so many degrees to her left and up: the turn of its bone (degrees), and what is left as a shift
// (PMX units: to her left, up, forward).
struct EyePlace { float yaw = 0, up = 0; btVector3 shift{0, 0, 0}; };
EyePlace placeEye(const Eye&, int side, float yaw, float up);
// For checks over a library: the share of the iris that shows at rest and with that look, the share the white cuts away and the
// share that comes through a lid, when the eye is placed by its limits (placed) or turned by the degrees themselves.
struct EyeCheck { bool there = false; float rest = 0, seen = 0, cut = 0, through = 0; };
EyeCheck checkEye(const Model&, int side, float yaw, float up, bool placed);

// A character's own.
class InstanceLife {
public:
    InstanceLife(const Instance&, uint32_t seed);
    InstanceLife(const InstanceLife&) = delete;
    InstanceLife& operator=(const InstanceLife&) = delete;

    // ---- What Lua says (the game's thread, between frames) ----
    void setSeed(uint32_t);
    void setBody(Body, unsigned parts, float seconds);
    void setMood(Mood m, float value) { if (want_[m] != value) quiet_ = false; want_[m] = value; if (m == Awake && value > .5f && body_ != Body::Dead) dying_ = false; }
    void setTemper(Temper t, float value) { temper_[t] = value; }
    struct Look {
        enum Kind : uint8_t { Nowhere, Point, Entity, Self } kind = Nowhere;
        btVector3 point{0, 0, 0};                            // the place, or from the entity's origin
        int index = -1;                                      // the entity, or the carrier's bone
        float interest = 0, seconds = 0;                     // seconds 0: until told otherwise
    };
    void setLook(const Look&);
    const Look& look() const { return look_; }
    // air, seconds: how much air a blow presses out of one who is not there any more (0 to 1), and for how long one hears it.
    void happen(Event kind, float strength, const btVector3* direction, int bone, int seed, float air = 0, float seconds = 0);
    // track: one byte a step. Loudness, or for Lips how far open (bits 0 to 3) and the shape (4 to 6: rest, a, i, u, e, o, shut,
    // teeth). age: how many seconds of it have been heard already.
    void speak(std::string track, float rate, uint32_t seed, Voice, float age);
    void hush() { track_.clear(); }
    void setHands(Grip left, Grip right) { grip_[0] = left; grip_[1] = right; }
    // A hand goes to the skin over a bone of her own (a wound), stays there and comes back. side: 0 left, 1 right, -1 the one
    // that is free and nearer. way: which way the place faces (forward, left, up of her body; of her head for the head); none: where
    // the last blow on it came from, else its front. False when none can: a weapon in it, out of reach, a body that is not hers.
    bool reachFor(int side, int bone, float seconds, float strength, const btVector3* way = nullptr);
    void letGo() { for (auto& r : reach_) r.left = 0; }
    void leave() { leaving_ = true; }                        // eases out; gone() says when
    void stay() { leaving_ = false; }
    bool gone() const { return leaving_ && presence_ <= 0 && reach_[0].share <= 0 && reach_[1].share <= 0; }
    bool failed() const { return !error_.empty(); }
    void fail(std::string why) { error_ = std::move(why); clear(); }
    // Whether this one may breathe while it lies still (LifeSettings "resting": the nearest ones).
    void allowRest(bool may) { mayRest_ = may; }
    bool moves() const { return parts_ != 0 && body_ != Body::Dead; }   // whether anything of her would move at rest
    bool resting() const { return still_ > .5f; }

    // ---- The frame ----
    // The game's thread: the pose the game gave, then the same with what the last step found.
    void see(std::span<const btTransform> animated, double time);
    void pose(std::vector<btTransform>& bones);
    // A worker: the next turns, breath and expressions. Returns whether something of what is drawn at once has changed: an
    // expression or the breath in the chest (the turns come with the next pose).
    bool step(const Instance&, const Frame&);
    // The expressions of the character, those of the layer joined to them.
    void face(std::vector<float>& weights) const;
    uint64_t faceVersion() const { return faceVersion_; }
    // The breath in a body that is drawn: calls bone(index, rows) with an affine map of the world (3x4 rows, Source units)
    // for every model bone that moves with it. False while there is none. (Made after the pose, so no hair wakes for it.)
    using Rows = std::array<float, 12>;
    template <class F> bool swell(F&& bone) const {
        if (!anatomy_ || !swellShown_.any()) return false;
        std::array<Rows, Anatomy::BreathParts> maps;
        const unsigned used = breathMaps(maps);
        for (const auto& b : anatomy_->swell) if (used >> b.part & 1) bone(b.bone, maps[b.part]);
        for (const auto& r : anatomy_->riders) if (used >> r.part & 1) bone(r.bone, coarse(ridden(maps[r.part], partNow_[r.part] * r.at)));
        return true;
    }
    // What hangs from the neck or the head and lies before the chest just now is pushed along, or the chest would come through it:
    // place(index) says where a bone is, bone(index, rows) as above. After swell().
    template <class P, class F> void drape(P&& place, F&& bone) const {
        if (!anatomy_ || !drapes_ || !swellShown_.any() || anatomy_->drape.empty()) return;
        std::array<Rows, Anatomy::BreathParts> maps; const unsigned used = breathMaps(maps); const Front front = chestFront();
        for (int b : anatomy_->drape) {
            btVector3 at; float ribs, belly; if (!front.holds(place(b), ribs, belly, at)) continue;
            Rows out{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0};
            for (const auto& [part, share] : {std::pair{size_t(Anatomy::Ribs), ribs}, std::pair{size_t(Anatomy::Belly), belly}}) if (used >> part & 1 && share > 0) { const Rows way = ridden(maps[part], at); for (size_t i = 3; i < 12; i += 4) out[i] += way[i] * share; }
            bone(b, coarse(out));
        }
    }
    const Anatomy& anatomy() const { return *anatomy_; }
    std::shared_ptr<const Anatomy> anatomyKept() const { return anatomy_; }
    btVector3 eyes() const { return eyesNow_; }              // where they are in the world now
    // Where her mouth is and which way it opens; false while nobody has posed her.
    bool mouth(btVector3& at, btVector3& way) const;
    bool seen() const { return !animated_.empty(); }

    // ---- Reading ----
    // Onsets are seconds from now. Durations exclude the rest after each stroke. Zero means unknown.
    struct Breathing { float rate = 0, depth = 0, inhale = 0, exhale = 0, inSeconds = 0, outSeconds = 0; };
    Breathing breathing() const;
    Json info() const;
    const std::array<float, KeyCount>& shown() const { return shown_; }
    double cost() const { return cost_; }                    // milliseconds of the last step

private:
    // Chance, the character's own.
    uint32_t rng_ = 1, seed_ = 0;
    float chance() { rng_ ^= rng_ << 13; rng_ ^= rng_ >> 17; rng_ ^= rng_ << 5; return float(rng_ >> 8) * (1.f / 16777216.f); }
    float chance(float lo, float hi) { return lo + (hi - lo) * chance(); }
    float bell();                                            // about 0, spread 1
    float span(float middle, float spread, float lo, float hi);   // times as people take them: many short ones, few long ones
    std::shared_ptr<const Anatomy> anatomy_;
    std::string error_;

    std::array<float, MoodCount> want_{}, mood_{};
    std::array<float, TemperCount> temper_{.5f, .5f, .5f}, nature_{};   // what was said, and the seed's own bit of each
    Body body_ = Body::Living;
    unsigned parts_ = PartAll;
    std::array<float, 9> share_{};                           // each part's, easing to parts_
    float shareRate_ = 4, presence_ = 0;
    // How much she still holds herself up: how she stands, carries herself and breathes goes in a quarter of a second when something else
    // takes her body (a blow gives it to the physics), and comes back as softly.
    float living_ = 1;
    float herself() const;
    bool leaving_ = false, fresh_ = true, mayRest_ = true;
    bool quiet_ = false;                                     // nothing of her will change until somebody says something new
    btVector3 quietHead_{0, 0, 1};                           // which way was up for her head when she came to lie so
    Look look_;
    Grip grip_[2] = {Grip::Auto, Grip::Auto};

    // The pose the game gave, and the time.
    std::vector<btTransform> animated_;
    double time_ = -1, stepped_ = -1;
    float still_ = 0, sinceShown_ = 0, distance_ = 0, clock_ = 0;
    float headPixels_ = 1000, irisPixels_ = 100;             // how large her head and an iris are in the picture
    btVector3 eyesNow_{0, 0, 0};
    btTransform headNow_ = btTransform::getIdentity();       // the head as it was given out last, from rest

    // What pose() adds: a turn in each bone's own axes, the pelvis's way, and what stays where the game put it.
    std::vector<btQuaternion> turn_;
    std::vector<uint8_t> turned_;
    bool anyTurn_ = false, plant_ = false, hold_[2] = {false, false};
    std::array<btTransform, Anatomy::BreathParts> partNow_;  // what breathes, as it was given out last, from rest
    btVector3 elbowNow_[2] = {{0, 0, 0}, {0, 0, 0}};
    void addTurn(int bone, const btQuaternion& world);       // on top of what the bone has already, in the world's axes
    btTransform corrected(int bone) const;                   // a bone's place with the turns above it (not a limb that is held)
    btVector3 shift_{0, 0, 0};                               // the pelvis, in its own axes
    btVector3 lift_{0, 0, 0};                                // the upper body on a breath: Spine2, in its own axes
    EyePlace eyePlace_[2];
    float eyeShare_ = 0, placedYaw_ = 1e3f, placedPitch_ = 0, placedApart_ = 0;
    // At rest a turn is given out only when it moves something by a third of a pixel: what was given out last.
    std::vector<btQuaternion> turnBefore_;
    std::vector<uint8_t> turnedBefore_;
    btVector3 shiftBefore_{0, 0, 0}, liftBefore_{0, 0, 0};
    bool anyBefore_ = false, plantBefore_ = false;
    float pace_ = 0;                                         // how fast anything moves at rest, pixels a second since a turn was given out last
    double turnAt_ = 0;                                      // when that was
    float turning_ = 0;                                      // how far the head still has to go, degrees
    float settled_ = 0;                                      // for how long nothing has been going on, near and free to move
    float shows(float pixels) const;
    btMatrix3x3 frame() const;                               // the body's frame: forward, left, up as columns

    struct Spring { float at = 0, speed = 0; void to(float goal, float pace, float dt); };
    // Breath: a row of strokes (from here to a volume in a time); when it runs out the next breath is drawn up.
    struct Stroke { float to = 0, seconds = 1; uint8_t shape = 0; bool in = false; };
    std::array<Stroke, 16> strokes_{};
    uint8_t strokeAt_ = 0, strokeCount_ = 0;
    float strokeTime_ = 0, volumeFrom_ = 0, volume_ = 0, exertion_ = 0, breathRate_ = 14, breathDepth_ = .5f, sighIn_ = 60, swallowIn_ = 40;
    void draw(std::initializer_list<Stroke>);                // instead of whatever was going on
    float visibleBreath() const;
    float hurtBreath() const;
    float arousal() const;
    void nextBreath();
    void breathe(float dt);
    // What one sees of it goes through the body, each part a little behind the last: the belly (air_), the ribs, the shoulders, then
    // the arms and the head. labour_: how hard she breathes, slowly; bellyPart_, lean_: what this breath has of the belly, and by how
    // much more it lifts the left shoulder.
    Spring air_;
    float ribs_ = 0, shoulders_ = 0, late_ = 0, lag_ = .08f, labour_ = 0, bellyPart_ = 1, bellyGoal_ = 1, lean_ = 0, leanGoal_ = 0;
    uint32_t breaths_ = 0;
    bool holding_ = false;                                   // she holds her breath
    Spring heldPitch_;                                       // and looks up to where the air is: her chin, degrees
    float pressed_ = 0;                                      // what lies or stands on her chest takes so much of a breath out of it
    void heave();                                            // the breath of one who holds herself up, as turns of the trunk and the arms
    // And as it is drawn after the pose: how far the breastbone and the belly go forward and the shoulders of one who lies go up,
    // units of a 65-unit body.
    struct Swell { float ribs = 0, belly = 0, rise = 0; bool any() const { return ribs != 0 || belly != 0 || rise != 0; } bool operator==(const Swell&) const = default; } swellShown_;
    float breathUnits() const;                               // how much higher the shoulders stand by the breath now, Source units
    float restShare_ = 1;                                    // of a breath, for one who lies: the nearest few have it
    bool drapes_ = false;                                    // whether what lies on the chest is moved with it (who lies far off keeps her hair asleep)
    // The space before the chest: how much of the ribs' way and of the belly's something there goes along with, fading at its borders.
    // (goes: the place whose way it goes along with, no further out than the skin.)
    struct Front { btVector3 from, f, l, u; float front, side[2], low[2], neck, size; bool holds(const btVector3& at, float& r, float& b, btVector3& goes) const; };
    Front chestFront() const;
    unsigned breathMaps(std::array<Rows, Anatomy::BreathParts>& maps) const;   // which are set, a bit each
    static Rows ridden(const Rows& map, const btVector3& place);               // moved by as much as that place, not swollen itself
    // Of one who lies, what rides along goes by steps nobody sees (grain_, a third of a pixel): what all but stands still is not sent anew.
    float grain_ = 0;
    Rows coarse(Rows m) const { if (grain_ > 0) for (size_t i = 3; i < 12; i += 4) m[i] = std::round(m[i] / grain_) * grain_; return m; }

    // Lids.
    float blinkIn_ = 1, blinkAt_ = -1, blinkAmount_ = 1, blinkPace_ = 1;
    bool blinkAgain_ = false;
    void blink(float amount = 1, float pace = 1) { if (blinkAt_ < 0) { blinkAt_ = 0; blinkAmount_ = amount; blinkPace_ = pace; } }
    float blinking(float dt);                                // how far shut this moment, 0 to 1

    // Gaze: whether she looks at it or away, the small jumps in between, the eyes' way, the head's after them.
    bool away_ = true, lookNew_ = false, eyesPosed_ = false;
    float turnIn_ = 0, smallIn_ = 0, lookFor_ = 0, headIn_ = 0, lost_ = 0;
    float baseYaw_ = 0, basePitch_ = 0;                      // away: where, degrees left and down, in the frame gaze() says
    btVector3 small_{0, 0, 0};                               // on it: from its middle, units left and up; away: degrees left and down
    float eyeYaw_ = 0, eyePitch_ = 0, jump_ = 1, jumpTime_ = 0, jumpYaw_ = 0, jumpPitch_ = 0, lidFollow_ = 0;
    btVector3 aim_{0, 0, 0};                                 // the place looked at this frame
    Spring headYaw_, headPitch_, headRoll_, chestYaw_;
    float goalYaw_ = 0, goalPitch_ = 0, goalChest_ = 0;
    void gaze(const Frame&, float dt, const btMatrix3x3& body);
    void eyes(float dt);

    // The body's springs: how a hit, a start, a blow bend it (an axis and its length in degrees, in the body's frame).
    enum Limb : uint8_t { LimbPelvis, LimbSpine, LimbSpine1, LimbSpine2, LimbNeck, LimbHead, LimbClavicleL, LimbClavicleR, LimbArmL, LimbArmR, LimbForearmL, LimbForearmR, LimbHandL, LimbHandR, LimbCount };
    struct Bend { btVector3 at{0, 0, 0}, speed{0, 0, 0}, goal{0, 0, 0}; };
    std::array<Bend, LimbCount> bends_{};
    Bend sink_;                                              // the pelvis's way, Source units of a 65-unit character
    float bendHold_ = 0;
    bool bent_ = false;
    int limbBone(int limb) const;
    void push(Limb, const btVector3& goal, const btVector3& kick);
    void sink(const btVector3& goal, const btVector3& kick);
    void flinch(float strength, const btVector3& direction, int bone);
    void bends(float dt, const btMatrix3x3& body);
    // Her weight, at ease: on one leg, then on the other, and never quite still.
    Spring weight_;
    float weightGoal_ = 0, weightIn_ = 2, moving_ = 0;       // moving_: 0 stands, 1 goes somewhere
    btVector3 foot_[2] = {{0, 0, 0}, {0, 0, 0}};             // where a foot stands: the game's own planting of feet makes some tremble
    bool footKnown_ = false;
    void stand(float dt, const btMatrix3x3& body);
    // How she carries herself with what she feels: forward, aside and turned in degrees, the shoulders up and forward, the hips down,
    // the forearms drawn in before her.
    std::array<float, 7> bearing_{};
    void carry(float dt, const btMatrix3x3& body);
    void tremble(float dt, const btMatrix3x3& body);

    // Things that happen to her, each with a clock of its own.
    struct Act { Event kind = Event::Count; float age = 0, length = 0, strength = 0, side = 1; uint8_t style = 0; };
    std::array<Act, 6> acts_{};
    uint8_t lastFace_ = 9;
    float shock_ = 0, cold_ = 0;                             // shakes after a hit or a start, and after cold water
    float actBlink_ = 0, actWink_[2] = {0, 0}, actYaw_ = 0, actPitch_ = 0, actRoll_ = 0, actSpread_ = 0;
    bool dying_ = false;
    float dead_ = 0, deadLids_ = 1, deadPart_ = 0;           // seconds since the last breath began to go; how the eyes stay
    void dies();                                             // draws how
    // Whoever is not there any more is flesh: the jaw hangs as gravity has it, and jaw, lids, cheeks and brows lie on soft springs, the eyes in
    // their sockets. A brief impulse leaves a quieter, slower relaxation. One envelope per person bounds the cost
    // and range of a burst. Moving a body with a tool does not start one.
    bool lifeless() const { return body_ == Body::Dead || (body_ != Body::Living && want_[Awake] < .2f); }
    float jaw_ = 0, gape_ = 0;                               // how far gravity opens her mouth, and how far it stands open in all, heights of the iris
    struct Swing { float at = 0, speed = 0, rest = 0; void step(float hertz, float damp, float dt); };
    enum Piece : uint8_t { Jaw, LidL, LidR, CheekL, CheekR, BrowL, BrowR, EyeLeft, EyeDown, PieceCount };
    std::array<Swing, PieceCount> flesh_{};                  // heights of the iris; lids: shares of a shut eye; eyes: degrees
    bool fleshMoves_ = false;
    struct Release {
        float age = -1, hold = 0, fade = 0, power = 0, side = 0, tail = 0;
        float mouth = 0, lid = 0, brow = 0, round = 0;
        Event cause = Event::Count;
    } release_;
    struct { float age = -1, length = 0, much = 0; } airOut_;  // what a blow presses out of her: the mouth opens for it, the chest goes down
    float lidsRest_ = 1, outLids_ = .65f;                    // how far her lids lie shut now, and how far for one who is out
    btVector3 glanced_{0, 0, 0}, glancedWas_{0, 0, 0};       // the eyes: left and down, degrees
    void strike(Event kind, float strength, const btVector3& way, int bone, float air, float seconds);
    float floorPressure() const;
    void slacken(float dt);
    // How much of the face comes from bracing and breathing on the ground, before hits and speech.
    float hurt_ = 0, wince_ = 0, breathOpen_ = 0;
    void hurtFace(Wants&, float dt);
    // A nerve that fires once more: some fingers of a hand, a lid, a corner of the mouth. After a shot in the head both hands
    // are drawn in, tremble and open again.
    struct Nerve {
        float age = -1, strength = 0;
        uint8_t fingers = 0;
        float lead = 0, span = .75f, ripple = 0;
        bool opens = false;
    } nerve_[2], lidNerve_, lipNerve_;
    void fingersReact(Event, float strength, int bone);
    float stiffAt_ = -1, stiffFor_ = 0;
    bool stirs() const { return nerve_[0].age >= 0 || nerve_[1].age >= 0 || lidNerve_.age >= 0 || lipNerve_.age >= 0 || stiffAt_ >= 0 || airOut_.age >= 0 || fleshMoves_; }
    Act& begin(Event, float strength, float length);
    void feel(Wants&, float dt);
    void acting(Wants&, float dt);
    void subtle(Wants&, float dt);                           // what is never still in a held face: brows, lips on a breath, tears
    float achingFor_ = 0, strainFor_ = 0;                    // tears and sweat come late, and go late
    bool tears_ = false, sweat_ = false;

    // The voice.
    std::string track_;
    float trackRate_ = 30, trackAt_ = 0, mouthOpen_ = 0;
    uint32_t speechSeed_ = 0;
    Voice voice_ = Voice::Cry;
    void lips(Wants&, float dt);

    // The face as it is drawn: the wants a little behind (flesh), then the weights this model needs for them.
    Wants worn_;
    std::array<float, KeyCount> shown_{};
    std::array<float, 3> busy_{}, taken_{};                  // lids, brows, mouth: whether somebody else moves them, and how far the layer has made way
    uint64_t faceVersion_;                                   // counted over all lives: no two faces have the same
    bool draw(const Instance&, const Wants&, float shut, float dt);

    // Hands.
    // The hand stays where it was laid, on the bone it lies on, and follows a better place slowly: hand from the bone, elbow in the
    // body's frame, and when that was last looked at.
    struct Reaching { int bone = -1; float left = 0, share = 0, strength = .5f; btVector3 way{0, 0, 0}; btTransform hand; btVector3 elbow{0, 0, 0}; double laid = -1; } reach_[2];
    int woundBone_ = -1;                                     // where the last blow landed, and which way that place faces (the body's frame)
    btVector3 woundFace_{1, 0, 0};
    struct Touch { btTransform hand; btVector3 elbow; bool there = false; };
    Touch touching(int side, const btTransform& bone, const btMatrix3x3& body, const btVector3& hips, const btVector3& neck) const;
    std::vector<float> joints_[2];
    float handShare_[2] = {0, 0};
    bool handPosed_[2] = {false, false};
    // The fingers' turn from where the game has them to their own rest, how long an animation has been moving them, and how far off
    // they are at most: every one of the game's animations leaves them the same few degrees off.
    std::vector<btQuaternion> fingerOff_[2];
    float fingersMove_[2] = {0, 0}, fingersOff_[2] = {0, 0}, fingersUsual_[2] = {45, 45};   // and as far as they usually are, degrees
    uint8_t poseCheck_ = 0;
    bool fingersKnown_ = false;                              // whether they were looked at since she came near
    float fidgetIn_ = 4, fidgetAt_ = -1;                     // now and then the fingers of one hand close a little and open again
    int fidgetHand_ = 0;
    void hands(float dt, bool others);

    double cost_ = 0;
    void clear();
    void missed(float seconds);                              // nobody saw her for so long: what has passed meanwhile is over
    void ease(float dt);
    float mood(Mood m) const { return mood_[m]; }
};

} // namespace mmd::life
