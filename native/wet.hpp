// How wet a character is and where, for a renderer that can show it (rtx_wet_api.h, RTX Remix). Wet is where water was: up to its
// line while she stands in it, the legs that waded, the side a splash came from, what looks up in the rain, the lower side of one
// who lies in the shallows. The body is twelve places, a capsule along a bone each (a renderer of the first version knows only the
// line). What she is made of dries at its own pace: skin first, cloth, then hair. The water's height is the one her hair floats
// by (Instance::waterHeight); the rest Lua tells (WetTouch). The draws only carry the numbers of her states, one for each thing
// she is made of, so a wet character is drawn as fast as a dry one, and a dry one costs nothing.
#pragma once
#include "runtime.hpp"
#include "rtx_wet_api.h"
#include <memory>
#include <optional>
#include <string_view>
#include <vector>

namespace mmd::life { struct Anatomy; }
namespace mmd::wet {
// The renderer's functions; not ready with any other renderer. zones: from its second version on.
struct Api {
    rtxwet_GetApiVersionFn version = nullptr;
    rtxwet_SetFn set = nullptr;
    rtxwet_SetForDrawsFn forDraws = nullptr;
    rtxwet_SetZonesFn zones = nullptr;
    bool ready() const { return version && set && forDraws; }
};
const Api& api();
void overrideApi(const Api*);                                // tests
// What the player set for everybody (WetSettings): off, nobody gets wet and nothing is worked out; how wet they look, 0 to 1 (a
// renderer of the second version has a setting of its own for that, and gets 1); and how long they take to dry, times 90 s.
struct Settings {
    bool on = true;
    float strength = 1, pace = 1;
    bool shows() const { return on && strength > 0; }
    // What the renderer is told: its look is dark in full from an amount of .6 on, so half as wet is less than half of it.
    float amount(float wet) const;
};
Settings& settings();

// What a part of a character is made of, as water goes: nothing one sees (eyes, brows, the inside of a mouth, what glows), skin,
// cloth, hair, hard things (boots, belts, metal), or a body that is her skin and her clothes in one part.
enum class Stuff : uint8_t { Dry, Skin, Cloth, Hair, Hard, Mixed, Count };
Stuff stuffOf(std::string_view part);
// Every part's; made by the first who asks and kept while the model lives.
std::shared_ptr<const std::vector<Stuff>> stuffsOf(const std::shared_ptr<Model>&);

// The places, the same for all she is made of. from: the end nearer to the hips; frame: the bone's axes.
enum Place : uint8_t { Hips, Chest, Neck, Head, UpperArmL, UpperArmR, ForearmL, ForearmR, ThighL, ThighR, ShinL, ShinR, PlaceCount };
struct Body {
    struct Part {
        btVector3 from{0, 0, 0}, to{0, 0, 0}; float radius = 3; btMatrix3x3 frame = btMatrix3x3::getIdentity();
        float hangs() const;                                 // how far its skin hangs below its middle line: all of the radius on a limb that lies
    };
    std::array<Part, PlaceCount> parts;
    btVector3 eye[2] = {{0, 0, 0}, {0, 0, 0}}, mouth{0, 0, 0};
    bool face = false;                                       // whether these three are known
    btTransform hips = btTransform::getIdentity();           // where they are and how they have turned from rest
    float lowest = 0, highest = 0, size = 1;                 // of her skin; size: times a body of 65 units to the eyes
    void measure();                                          // these two, from the parts
};
// As the instance was posed last; nothing without a body. anatomy: hers, when it is at hand (else it is looked up).
std::optional<Body> bodyOf(const Instance&, const life::Anatomy* anatomy = nullptr);

// Water that reaches her: a splash that falls around a place, the spray of something dragged by, a drip from above, rain.
enum class Touch : uint8_t { Splash, Spray, Drip, Rain, Count };
std::optional<Touch> touchNamed(std::string_view);

class InstanceWet {
public:
    explicit InstanceWet(const std::shared_ptr<Model>&);
    ~InstanceWet();
    InstanceWet(const InstanceWet&) = delete;
    InstanceWet& operator=(const InstanceWet&) = delete;
    // Once a frame, before anything else; water: the height of its surface there, not a number without any; time: the game's.
    // She dries while nobody looks as well.
    void step(const Body&, float water, double time);
    // So much of it, all over or up to a height in the world; nothing dries her.
    void splash(float amount, std::optional<float> height);
    // at: the middle of a splash at the surface (reach: how far across, top: how high over it), where a drip falls, the way rain
    // comes from. Whether any of it wetted her.
    bool touch(Touch, const btVector3& at, float reach, float top, float amount);
    bool dry() const;
    // The renderer's number for a part's draws; 0 while it shows no water.
    unsigned slot(unsigned part) const { return part < stuffs_->size() ? slots_[size_t((*stuffs_)[part])] : 0; }
    // The same as something a queued draw can hold.
    struct Draws { std::array<uint8_t, size_t(Stuff::Count)> slots{}; std::shared_ptr<const std::vector<Stuff>> stuffs; unsigned slot(unsigned part) const { return stuffs && part < stuffs->size() ? slots[size_t((*stuffs)[part])] : 0; } unsigned skin() const { return slots[size_t(Stuff::Skin)]; } };
    Draws draws() const { return {slots_, stuffs_}; }
    // How wet a place is, 0 to 1, of what dries at its own pace; tests and LifeInfo.
    float wet(Stuff, Place) const;
    Json info() const;
    // Where the camera is, before step(); a character far off is told in fewer places. Nothing known: near.
    void seenFrom(const btVector3& eye);
    // The renderer holds so many places in all: of a crowd only the nearest are told in full (Full of them), whoever is stays it until
    // another is clearly nearer.
    static constexpr size_t Full = 5;
    void crowded(bool many) { crowd_ = many; }
    float rank() const { return away_ - (crowd_ ? 0.f : 40.f); }
    std::shared_ptr<const life::Anatomy> anatomy;            // kept here, so that nobody has to look it up in every frame
private:
    enum Pace : uint8_t { OnSkin, InCloth, InHair, PaceCount };
    static Pace paceOf(Stuff s) { return s == Stuff::Hair ? InHair : s == Stuff::Cloth || s == Stuff::Mixed ? InCloth : OnSkin; }
    // Where on a place: a stretch of it and a side (in the bone's axes; its length says how much that side alone), and which way
    // drops slide there, a second behind the bone.
    struct Where { float begin = 0, end = 1; btVector3 side{0, 0, 0}; };
    struct Spot {
        Where to, now; btVector3 down{0, 0, -1}; float flow = 0; bool falls = false;
        float base = 0; double stood = -1e9;                 // how wet it was when it began to stand in the water, and when it last did
    };
    struct Amount { float now = 0, to = 0, drawn = 0; };     // now goes to `to`, then dries; drawn: how far cloth and hair have drawn water up, units
    std::array<Spot, PlaceCount> at_;
    std::array<std::array<Amount, PlaceCount>, PaceCount> wet_;
    // Single wet spots on a place, where something dripped on her: in the bone's axes, from its `from`.
    struct Drop { int place = -1; btVector3 at{0, 0, 0}; float radius = 0; std::array<Amount, PaceCount> wet; };
    std::array<Drop, 2> drops_;
    std::shared_ptr<const std::vector<Stuff>> stuffs_;
    std::array<uint8_t, size_t(Stuff::Count)> slots_{};
    unsigned kinds_ = 0;                                     // which kinds she has parts of, a bit each: no number for the others
    Body body_;
    btVector3 up_{0, 0, 1};                                  // which way was up when the line was made, in the hips' own axes
    float line_ = 0, below_ = 0, flow_ = 0, seed_ = 0;       // the water's line itself: exact while she stands in it, then the places have it
    float left_ = 0;                                         // for a renderer without places: how wet she still is below the line
    double time_ = -1;
    bool known_ = false, inside_ = false;
    bool crowd_ = false;
    float away_ = 0;                                         // from the camera
    uint8_t far_ = 0;                                        // 1: no drop is drawn so far off; 2: five places do instead of twelve
    float most(size_t place) const;
    // amount: how wet the place is with it; comes: how much water that is. Little of it widens a wet stretch by little.
    void wets(size_t place, float amount, const Where&, float flow, float comes = 1);
    bool under(float water, float amount);                   // every place that is below that height
    void publish();
};
} // namespace mmd::wet
