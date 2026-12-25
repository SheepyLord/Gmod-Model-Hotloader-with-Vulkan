#include "wet.hpp"
#include "damage.hpp"
#include "life.hpp"
#include "rig.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <map>
#include <mutex>
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace mmd::wet {
namespace {
std::atomic<const Api*> overridden{nullptr};
Api resolve() {
    Api api;
#ifdef _WIN32
    // The RTX Remix runtime the loader put in this process.
    HMODULE d3d9 = GetModuleHandleW(L"d3d9.dll");
    if (!d3d9) return api;
    auto find = [&](const char* name) { return reinterpret_cast<void*>(GetProcAddress(d3d9, name)); };
    api.version = reinterpret_cast<rtxwet_GetApiVersionFn>(find("rtxwet_GetApiVersion"));
    if (!api.version || api.version() < 1) return Api{};
    api.set = reinterpret_cast<rtxwet_SetFn>(find("rtxwet_Set"));
    api.forDraws = reinterpret_cast<rtxwet_SetForDrawsFn>(find("rtxwet_SetForDraws"));
    if (api.version() >= 2) api.zones = reinterpret_cast<rtxwet_SetZonesFn>(find("rtxwet_SetZones"));
    if (!api.ready()) return Api{};
#endif
    return api;
}
// The renderer's states, handed out from the first on (the water itself takes them from the last down).
std::mutex slotMutex;
std::array<bool, RTXWET_SLOTS> slotTaken{};
constexpr unsigned MostSlots = 96;
unsigned takeSlot() {
    std::lock_guard lock(slotMutex);
    for (unsigned i = 1; i <= MostSlots; ++i) if (!slotTaken[i]) { slotTaken[i] = true; return i; }
    return 0;                                                // so many are wet at once: this one stays dry to the eye
}
void giveSlot(unsigned slot) {
    if (!slot) return;
    if (const auto& a = api(); a.ready()) a.set(slot, nullptr);
    std::lock_guard lock(slotMutex);
    slotTaken[slot] = false;
}
std::string small(std::string_view s) { std::string out(s); for (char& c : out) if (c >= 'A' && c <= 'Z') c = char(c + 32); return out; }
bool has(const std::string& name, std::initializer_list<const char*> words) { return std::any_of(words.begin(), words.end(), [&](const char* w) { return name.find(w) != std::string::npos; }); }
}
const Api& api() {
    if (const Api* a = overridden.load()) return *a;
    static const Api resolved = resolve();
    return resolved;
}
void overrideApi(const Api* a) { overridden.store(a); }
Settings& settings() { static Settings all; return all; }
float Settings::amount(float wet) const { return shows() ? wet * std::pow(strength, 1.5f) : 0.f; }

Stuff stuffOf(std::string_view part) {
    // (A remark in brackets says nothing of the part: "Socks(NoShoes)".)
    std::string n = small(part);
    for (const auto& [open, end] : {std::pair<std::string_view, std::string_view>{"(", ")"}, {"（", "）"}}) for (size_t from; (from = n.find(open)) != std::string::npos && from > 0;) { const size_t to = n.find(end, from); n.erase(from, to == std::string::npos ? to : to + end.size() - from); }
    // In the eyes and the mouth, on the face as paint, and light.
    if (has(n, {"eye", "iris", "pupil", "sclera", "brow", "lash", "mouth", "teeth", "tooth", "tongue", "blush", "shadow", "tear", "highlight", "glow", "emiss", "light",
                "目", "眼", "瞳", "眉", "睫", "まつ", "口", "嘴", "歯", "齿", "齒", "牙", "舌", "影", "表情", "照れ", "赤面", "涙", "泪", "淚", "ハイライト", "高光", "光"})) return Stuff::Dry;
    // What one wears on the legs is cloth, whatever a shoe's or a leg's name is in its name; what hangs on it is not.
    if (has(n, {"sock", "stocking", "tights", "legging", "pantyhose", "siwa", "袜", "襪", "黑丝", "白丝", "黑絲", "白絲", "タイツ", "ストッキング", "靴下", "ソックス", "ニーソ", "レギンス"}) && !has(n, {"宝石", "寶石", "gem", "metal", "金属", "金屬", "扣", "饰", "飾", "shoe"})) return Stuff::Cloth;
    // Water runs off these.
    if (has(n, {"shoe", "boot", "heel", "glove", "手套", "手袋", "グローブ", "belt", "metal", "leather", "buckle", "button", "glass", "armor", "armour", "nail", "horn", "gem", "chain", "ring", "sword", "gun", "weapon", "latex", "plastic",
                "靴", "鞋", "ブーツ", "ヒール", "ベルト", "腰带", "腰帶", "皮带", "皮帶", "金属", "金屬", "革", "扣", "眼鏡", "眼镜", "铠", "鎧", "爪", "指甲", "角", "宝石", "寶石", "链", "鏈", "鎖", "武器", "剣", "剑", "劍", "枪", "槍", "銃"})) return Stuff::Hard;
    if (has(n, {"hair", "bangs", "fringe", "ahoge", "髪", "发", "髮", "刘海", "劉海", "tail", "尾"})) return Stuff::Hair;
    // What bullets tear is cloth (damage.hpp); the rest is she.
    if (damage::tearableByDefault(part, false)) return Stuff::Cloth;
    // A whole body in one part, without a word of skin: her clothes are painted on it.
    return has(n, {"body", "体", "體", "半身", "全身"}) && !has(n, {"skin", "肌", "肤", "膚", "nude", "naked", "裸", "素体"}) ? Stuff::Mixed : Stuff::Skin;
}
std::shared_ptr<const std::vector<Stuff>> stuffsOf(const std::shared_ptr<Model>& model) {
    struct Known { std::weak_ptr<Model> model; std::shared_ptr<const std::vector<Stuff>> stuffs; };
    static std::mutex mutex;
    static std::map<const Model*, Known> known;
    std::lock_guard lock(mutex);
    std::erase_if(known, [](const auto& e) { return e.second.model.expired(); });
    auto& one = known[model.get()];
    if (!one.stuffs) {
        auto made = std::make_shared<std::vector<Stuff>>();
        for (const auto& m : model->materials) made->push_back(stuffOf(m.name));
        one = {model, made};
    }
    return one.stuffs;
}

std::optional<Touch> touchNamed(std::string_view s) {
    constexpr std::string_view names[] = {"splash", "spray", "drip", "rain"}; static_assert(std::size(names) == size_t(Touch::Count));
    for (size_t i = 0; i < std::size(names); ++i) if (names[i] == s) return Touch(i);
    return std::nullopt;
}

// ---------------------------------------------------------------------------------------------------------------------------
// The body's twelve places

std::optional<Body> bodyOf(const Instance& p, const life::Anatomy* known) {
    if (!p.presentationDriven || !p.sourceRig || p.presentationBones.empty() || p.presentationBones.size() != p.sourceRig->bones.size()) return std::nullopt;
    const auto found = known ? nullptr : life::anatomyOf(p.model, p.sourceRig); const auto* anatomy = known ? known : found.get();
    if (!anatomy || !anatomy->bones.body() || anatomy->rest.size() != p.presentationBones.size()) return std::nullopt;
    const auto& a = *anatomy; const auto& b = a.bones; const auto& now = p.presentationBones; Body out; const float size = out.size = a.height / 65;
    // A direction the body has at rest, as this bone has turned it since.
    const auto turned = [&](int bone, const btVector3& rest) { return now[size_t(bone)].getBasis() * (a.rest[size_t(bone)].getBasis().transpose() * rest); };
    const auto at = [&](int bone) { return now[size_t(bone >= 0 ? bone : b.pelvis)].getOrigin(); };
    const auto put = [&](Place k, int bone, const btVector3& from, const btVector3& to, float radius) { out.parts[k] = {from, to, radius * size, now[size_t(bone >= 0 ? bone : b.pelvis)].getBasis()}; };
    const btVector3 waist = at(b.spine[2] >= 0 ? b.spine[2] : b.spine[3]);
    put(Hips, b.pelvis, at(b.pelvis) - turned(b.pelvis, a.up) * (5 * size), waist, 5.4f); put(Chest, b.spine[3], waist, at(b.neck), 5);
    put(Neck, b.neck, at(b.neck), at(b.head), 2.4f); put(Head, b.head, at(b.head) + turned(b.head, a.up) * size, at(b.head) + turned(b.head, a.up) * (7.5f * size), 4.2f);
    for (int s = 0; s < 2; ++s) {
        const btVector3 elbow = at(b.forearm[s]), wrist = at(b.hand[s]), fore = wrist - elbow, knee = at(b.calf[s]), foot = at(b.foot[s]);
        put(Place(UpperArmL + s), b.upperArm[s], at(b.upperArm[s]), elbow, 2);
        put(Place(ForearmL + s), b.forearm[s], elbow, wrist + (fore.length2() > 1e-4f ? fore.normalized() : fore) * (4.5f * size), 1.6f);
        put(Place(ThighL + s), b.thigh[s], at(b.thigh[s]), knee, 3.4f);
        put(Place(ShinL + s), b.calf[s], knee, b.foot[s] >= 0 ? foot - turned(b.foot[s], a.up) * (2.8f * size) : foot, 2.4f);
    }
    const btTransform head = now[size_t(b.head)] * a.rest[size_t(b.head)].inverse();
    for (int s = 0; s < 2; ++s) out.eye[s] = head * a.eyeRest[s];
    out.mouth = head * a.mouthRest; out.face = true;
    out.hips = btTransform(now[0].getBasis() * a.rest[0].getBasis().transpose(), now[0].getOrigin());
    for (const auto& k : out.parts) if (!std::isfinite(k.from.length2() + k.to.length2())) return std::nullopt;
    out.measure();
    return out;
}
float Body::Part::hangs() const { const btVector3 way = to - from; const float l = way.length(), lean = l > 1e-3f ? way.z() / l : 1.f; return radius * std::sqrt(std::max(0.f, 1 - lean * lean)); }
void Body::measure() {
    lowest = 1e30f; highest = -1e30f;
    for (const auto& k : parts) { const float h = k.hangs(), a = float(k.from.z()), b = float(k.to.z()); lowest = std::min(lowest, std::min(a, b) - h); highest = std::max(highest, std::max(a, b) + h); }
    highest += 1.5f * size;
}

// ---------------------------------------------------------------------------------------------------------------------------
// How wet each of them is

namespace {
constexpr float Whole = 1e6f;                                // a line above her
// From wet to dry, seconds: skin and hard things, cloth, hair. Runs stop after eight.
constexpr float Seconds[] = {30, 60, 90}, Runs = 8, Comes = .3f;
// What hangs low dries last, the water goes there.
constexpr float Slower[] = {1.05f, .95f, .85f, 1, .88f, .88f, .92f, .92f, 1, 1, 1.15f, 1.15f};
// The sides of a limb that are wet: so far around one direction, radians; half a turn is all of it. Two of them joined are the
// smallest that holds both, so nothing that is wet is forgotten when she turns over.
struct Cap { btVector3 way{0, 0, 1}; float spread = SIMD_PI; };
constexpr float All = SIMD_PI - .01f;
Cap joined(const Cap& a, const Cap& b) {
    if (a.spread >= All || b.spread >= All) return {a.way, SIMD_PI};
    const float apart = std::acos(std::clamp(float(a.way.dot(b.way)), -1.f, 1.f));
    if (a.spread >= apart + b.spread) return a;
    if (b.spread >= apart + a.spread) return b;
    const float spread = (apart + a.spread + b.spread) * .5f, more = spread - a.spread, s = std::sin(apart);
    if (spread >= All || s < 1e-3f) return {a.way, SIMD_PI};
    return {((a.way * std::sin(apart - more) + b.way * std::sin(more)) / s).normalized(), spread};
}
// As the renderer takes it: the direction, as long as it is that side alone. And back.
btVector3 sideOf(const Cap& c) { return c.way * std::clamp((SIMD_PI - c.spread) / SIMD_HALF_PI, 0.f, 1.f); }
Cap capOf(const btVector3& side) { const float l = side.length(); return l < .02f ? Cap{} : Cap{side / l, SIMD_PI - std::min(l, 1.f) * SIMD_HALF_PI}; }
}
InstanceWet::InstanceWet(const std::shared_ptr<Model>& model) : stuffs_(stuffsOf(model)) {
    static std::atomic<unsigned> count{0};
    seed_ = float(count++ % 977) * 1.618f; kinds_ = 1u << unsigned(Stuff::Skin);     // (her skin beneath a hole)
    for (const auto s : *stuffs_) kinds_ |= 1u << unsigned(s);
}
InstanceWet::~InstanceWet() { for (auto s : slots_) giveSlot(s); }
float InstanceWet::most(size_t place) const { float v = 0; for (const auto& m : wet_) v = std::max({v, m[place].now, m[place].to}); return v; }
float InstanceWet::wet(Stuff s, Place place) const { return wet_[paceOf(s)][place].now; }
bool InstanceWet::dry() const {
    if (below_ > 0) return false;
    if (!api().zones) return left_ <= 0;
    for (size_t p = 0; p < PlaceCount; ++p) if (most(p) > .02f) return false;
    for (const auto& d : drops_) if (d.place >= 0) return false;
    return true;
}
void InstanceWet::wets(size_t place, float amount, const Where& where, float flow, float comes) {
    if (!(amount > .004f)) return;
    amount = std::min(amount, 1.f);
    auto& s = at_[place]; const float old = most(place);
    if (old < .04f) { s.to = s.now = where; for (auto& m : wet_) m[place].drawn = 0; }
    else if (const float much = std::min(1.f, 1.5f * comes / old); much > .003f) {
        auto& to = s.to; to.begin += (std::min(to.begin, where.begin) - to.begin) * much; to.end += (std::max(to.end, where.end) - to.end) * much; to.side = to.side.lerp(sideOf(joined(capOf(to.side), capOf(where.side))), much);
    }
    for (auto& m : wet_) m[place].to = std::max(m[place].to, amount);
    s.flow = std::max(s.flow, flow * amount);
}
bool InstanceWet::under(float water, float amount) {
    bool any = false;
    for (size_t p = 0; p < PlaceCount; ++p) {
        const auto& k = body_.parts[p]; const float h0 = float(k.from.z()) - water, h1 = float(k.to.z()) - water;
        // A limb that lies is cut by the surface along its side, one that stands across its length: how far the skin hangs below the axis.
        const float hangs = k.hangs();
        if (std::min(h0, h1) >= hangs) continue;
        Where w; if (h0 >= hangs) w.begin = std::clamp((hangs - h0) / (h1 - h0), 0.f, 1.f); else if (h1 >= hangs) w.end = std::clamp((hangs - h0) / (h1 - h0), 0.f, 1.f);
        if (const float middle = h0 + (h1 - h0) * (w.begin + w.end) * .5f; hangs > .2f * k.radius && middle > -hangs) {
            const float in = (hangs - middle) / (2 * hangs);      // how much of its round is under
            if (in < .9f) w.side = k.frame.transpose() * btVector3(0, 0, -1) * std::clamp(1.1f - 1.2f * in, 0.f, 1.f);
        }
        // A place has one amount for all of it: what stands in the water is wet, the rest of what was damp stays as damp as it was.
        auto& s = at_[p]; const float old = most(p); if (time_ - s.stood > .3) s.base = old;
        s.stood = time_; const float here = w.end - w.begin, all = old < .04f ? here : std::max(s.to.end, w.end) - std::min(s.to.begin, w.begin);
        wets(p, std::max(old, all > .01f ? (amount * here + s.base * std::max(0.f, all - here)) / all : amount), w, 1); any = true;
    }
    return any;
}
void InstanceWet::splash(float amount, std::optional<float> height) {
    amount = std::clamp(amount, 0.f, 1.f);
    if (amount <= 0) { below_ = left_ = flow_ = 0; inside_ = false; wet_ = {}; at_ = {}; for (auto& d : drops_) d.place = -1; return; }
    if (!known_) return;
    if (height) { under(*height, amount); line_ = *height - body_.hips.getOrigin().z(); }
    else { for (size_t p = 0; p < PlaceCount; ++p) wets(p, amount, Where{}, .7f); line_ = Whole; }
    up_ = body_.hips.getBasis().transpose() * btVector3(0, 0, 1); left_ = std::max(left_, amount); flow_ = std::max(flow_, amount * .7f);
}
bool InstanceWet::touch(Touch kind, const btVector3& at, float reach, float top, float amount) {
    if (!known_ || !(amount > 0)) return false;
    amount = std::min(amount, 1.f); const float size = body_.size; bool any = false;
    // On top of what is there, up to a limit: two halves make three quarters.
    const auto more = [&](size_t p, float add, float limit) { const float old = most(p); return std::max(old, std::min(limit, 1 - (1 - old) * (1 - add))); };
    switch (kind) {
    case Touch::Splash: case Touch::Spray:
        // Its water stands over the place like a dome; what it reaches is wet on the side that faces it.
        reach = std::clamp(reach, 2.f, 500.f); top = std::clamp(top, 1.f, 500.f);
        for (size_t p = 0; p < PlaceCount; ++p) {
            const auto& k = body_.parts[p]; int first = -1, last = -1; float much = 0;
            for (int i = 0; i < 6; ++i) {
                btVector3 q = k.from.lerp(k.to, (float(i) + .5f) / 6) - at; const float high = q.z() - .6f * k.radius; q.setZ(0); const float d = q.length() / reach;
                if (d >= 1 || high > top * (1 - d) || high < -8 * size) continue;
                if (first < 0) first = i;
                last = i; much = std::max(much, 1 - .4f * d);
            }
            if (first < 0) continue;
            btVector3 way = at - (k.from + k.to) * .5f; way.setZ(0); const float l = way.length();
            Where w; w.begin = float(first) / 6; w.end = float(last + 1) / 6;
            if (l > k.radius) w.side = k.frame.transpose() * (way / l + btVector3(0, 0, .3f)).normalized() * .95f;
            const float comes = amount * much * (kind == Touch::Spray ? .5f : 1.f); wets(p, more(p, comes, 1), w, 1, comes); any = true;
        }
        break;
    case Touch::Rain: {
        if (!(at.length2() > 1e-4f)) return false;
        // Twice a second while it lasts: soaked in some twenty seconds, what looks up first.
        const btVector3 from = at.normalized();
        for (size_t p = 0; p < PlaceCount; ++p) {
            const auto& k = body_.parts[p]; const btVector3 way = k.to - k.from; const float l = way.length(), along = l > 1e-3f ? std::fabs(way.dot(from)) / l : 1.f;
            const float open = p == Head ? 1.f : p == Chest ? std::max(.6f, 1 - .7f * along) : 1 - .78f * along;
            Where w; w.side = k.frame.transpose() * from * std::clamp(1.05f - most(p), .25f, 1.f);
            const float comes = .035f * amount * open; wets(p, more(p, comes, std::min(1.f, .35f + .75f * open)), w, .5f, comes); any = true;
        }
        break;
    }
    case Touch::Drip: {
        // Onto the highest place below it.
        int on = -1; btVector3 skin(0, 0, 0); reach = std::clamp(reach, .5f, 8.f);
        for (size_t p = 0; p < PlaceCount; ++p) for (int i = 0; i < 6; ++i) {
            const auto& k = body_.parts[p]; const btVector3 q = k.from.lerp(k.to, (float(i) + .5f) / 6), d = q - at;
            if (std::hypot(d.x(), d.y()) < k.radius + .5f * reach && q.z() < at.z() + k.radius && (on < 0 || q.z() + k.radius > skin.z())) { on = int(p); skin = btVector3(at.x(), at.y(), q.z() + k.radius * .8f); }
        }
        if (on < 0) return false;
        const auto& k = body_.parts[size_t(on)]; const btVector3 place = k.frame.transpose() * (skin - k.from); Drop* best = nullptr; float least = 1e9f;
        for (auto& d : drops_) { if (d.place == on && (d.at - place).length() < d.radius + reach) { best = &d; least = -1; } float v = 0; for (const auto& m : d.wet) v = std::max(v, std::max(m.now, m.to)); if (d.place < 0) v = 0; if (v < least) { least = v; best = &d; } }
        if (least >= 0) { *best = Drop{}; best->place = on; best->at = place; }
        best->radius = std::min(std::max(best->radius, .8f * reach) + (least < 0 ? .1f * reach : 0.f), 4.f * size);
        for (auto& m : best->wet) m.to = std::min(1.f, std::max(m.now, m.to) + .8f * amount);
        any = true; break;
    }
    default: break;
    }
    if (any) { left_ = std::max(left_, .5f * amount); if (below_ <= 0 && !inside_ && left_ <= .5f * amount) { line_ = Whole; up_ = body_.hips.getBasis().transpose() * btVector3(0, 0, 1); } }
    return any;
}
void InstanceWet::seenFrom(const btVector3& eye) {
    // Each border a little further out than in, so that nobody who stands on it changes to and fro.
    const float d = away_ = known_ ? (body_.hips.getOrigin() - eye).length() : 0.f;
    if (far_ == 0 && d > 250) far_ = 1;
    if (far_ == 1) far_ = d < 220 ? 0 : d > 700 ? 2 : 1;
    if (far_ == 2 && d < 650) far_ = d < 220 ? 0 : 1;
}
void InstanceWet::step(const Body& body, float water, double time) {
    const float dt = time_ < 0 || !(time > time_) ? 0.f : float(std::min(time - time_, 900.));
    body_ = body; known_ = true; time_ = time;
    const btVector3 up = body_.hips.getBasis().transpose() * btVector3(0, 0, 1); const float dry = dt / std::max(settings().pace, .05f);
    if (std::isfinite(water) && body_.lowest < water) {
        // The line is exact while she stands in it; the places remember how far it came.
        line_ = water > body_.highest - 1 ? Whole : water - body_.hips.getOrigin().z();
        up_ = up; below_ = inside_ || below_ > 0 ? std::min(1.f, below_ + dt / .25f) : std::min(1.f, .05f + dt / .25f); flow_ = left_ = 1; inside_ = true;
        under(water, 1);
    } else {
        inside_ = false; below_ = std::max(0.f, below_ - dt / .5f); flow_ = std::max(0.f, flow_ - dry / Runs); left_ = std::max(0.f, left_ - dry / Seconds[InCloth]);
    }
    // Wet hair drips on what is below it.
    if (wet_[InHair][Head].now > .55f && at_[Head].flow > .05f && most(Chest) < .45f) {
        Where w; w.begin = .62f; w.side = body_.parts[Chest].frame.transpose() * btVector3(0, 0, 1) * .9f; wets(Chest, std::min(.45f, most(Chest) + .06f * dt + .005f), w, .5f, .06f * dt);
        for (size_t p : {size_t(UpperArmL), size_t(UpperArmR)}) if (most(p) < .35f) { Where a; a.end = .3f; a.side = body_.parts[p].frame.transpose() * btVector3(0, 0, 1) * .9f; wets(p, std::min(.35f, most(p) + .04f * dt + .005f), a, .5f, .04f * dt); }
    }
    const float goes = 1 - std::exp(-9 * dt), late = 1 - std::exp(-dt);
    const auto passes = [&](Amount& w, float seconds) {
        if (w.now < w.to) { w.now = std::min(w.to, w.now + dt / Comes); if (dt > 2) w.now = w.to = std::max(0.f, w.to - dry / seconds); }
        else w.now = w.to = std::max(0.f, w.now - dry / seconds);
    };
    for (size_t p = 0; p < PlaceCount; ++p) {
        auto& s = at_[p]; const float down = s.flow;
        for (size_t m = 0; m < PaceCount; ++m) {
            auto& w = wet_[m][p]; passes(w, Seconds[m] * Slower[p]);
            // Cloth and hair draw it up by a hand's breadth in a quarter of a minute.
            if (m != OnSkin && w.now > .5f) w.drawn = std::min(2 * body_.size, w.drawn + dt * (2 / 15.f) * body_.size);
        }
        s.flow = std::max(0.f, down - dry / Runs);
        s.now.begin += (s.to.begin - s.now.begin) * goes; s.now.end += (s.to.end - s.now.end) * goes; s.now.side = s.now.side.lerp(s.to.side, goes);
        // The way drops slide follows the world's down a second behind the bone, so that a trace does not swing with an arm.
        const btVector3 low = body_.parts[p].frame.transpose() * btVector3(0, 0, -1); if (!s.falls) { s.down = low; s.falls = true; }
        s.down = s.down.lerp(low, late); if (s.down.length2() > 1e-3f) s.down.normalize(); else s.down = low;
    }
    for (auto& d : drops_) if (d.place >= 0) { bool any = false; for (size_t m = 0; m < PaceCount; ++m) { passes(d.wet[m], Seconds[m] * .7f); any = any || d.wet[m].now > .02f || d.wet[m].to > .02f; } if (!any) d.place = -1; }
    publish();
}
void InstanceWet::publish() {
    const auto& a = api();
    if (!a.ready() || !known_) return;
    if (dry()) { for (auto& s : slots_) { giveSlot(s); s = 0; } return; }
    // A number for each kind she has, for as long as she is wet: another number would be another surface to the renderer.
    for (size_t k = 1; k < slots_.size(); ++k) if (!slots_[k] && kinds_ >> k & 1) slots_[k] = uint8_t(takeSlot());
    const auto& set = settings(); const btMatrix3x3& turned = body_.hips.getBasis(); const btVector3 up = turned * up_, f = turned * btVector3(0, -1, 0), &o = body_.hips.getOrigin();
    rtxwet_State s{};
    s.structSize = sizeof s; s.line = line_; s.below = set.amount(a.zones ? below_ : left_); s.above = 0; s.flow = set.amount(flow_); s.seed = seed_;
    const auto write = [](float (&to)[3], const btVector3& v) { for (int i = 0; i < 3; ++i) to[i] = v[i]; };
    write(s.origin, o); write(s.up, up); write(s.forward, f);
    const bool few = crowd_ || far_ == 2;
    struct Kind { Stuff stuff; uint32_t material; float porous, edge; bool limbs, face; };
    for (const Kind k : {Kind{Stuff::Skin, RTXWET_SKIN, 0, 1, true, true}, Kind{Stuff::Cloth, RTXWET_CLOTH, 1, 4, true, false}, Kind{Stuff::Hair, RTXWET_HAIR, 1, 4, false, false}, Kind{Stuff::Hard, RTXWET_HARD, 0, 1, true, false}, Kind{Stuff::Mixed, RTXWET_CLOTH, .5f, 2.5f, true, true}}) {
        const unsigned slot = slots_[size_t(k.stuff)]; if (!slot) continue;
        s.porous = k.porous; s.edge = k.edge * body_.size; s.edge = std::max(s.edge, .25f); s.material = k.material; a.set(slot, &s);
        if (!a.zones) continue;
        std::array<rtxwet_Zone, RTXWET_ZONES> zones{}; uint32_t count = 0; const auto& wet = wet_[paceOf(k.stuff)];
        for (size_t p = 0; p < PlaceCount; ++p) {
            if (!k.limbs && p > Head) break;               // hair hangs on the trunk
            if (k.limbs && few && (p == Neck || (p > Head && p < ThighL) || p > ThighR)) continue;
            const auto& b = body_.parts[p]; const auto& at = at_[p]; auto& z = zones[count++]; const float l = std::max((b.to - b.from).length(), .1f), drawn = wet[p].drawn / l;
            z.kind = RTXWET_ZONE_PART; write(z.from, b.from); write(z.to, b.to); z.radius = b.radius; z.amount = set.amount(wet[p].now); z.flow = at.flow;
            z.begin = at.now.begin > .01f ? std::max(0.f, at.now.begin - drawn) : 0.f; z.end = at.now.end < .99f ? std::min(1.f, at.now.end + drawn) : 1.f;
            write(z.side, b.frame * at.now.side); write(z.down, b.frame * at.down);
            if (few && p >= ThighL) {
                // A leg in one piece, from the hip to the sole: as wet as its wetter half, over what is wet of both.
                const size_t q = p + (ShinL - ThighL); const auto& shin = body_.parts[q]; const float all = l + std::max((shin.to - shin.from).length(), .1f), knee = l / all, low = set.amount(wet[q].now);
                write(z.to, shin.to); if (low < .02f) { z.begin *= knee; z.end *= knee; }
                else { const float begin = z.amount < .02f ? knee + at_[q].now.begin * (1 - knee) : z.begin * knee; z.begin = begin; z.end = knee + at_[q].now.end * (1 - knee); if (z.amount < low) { write(z.side, shin.frame * at_[q].now.side); z.flow = at_[q].flow; } z.amount = std::max(z.amount, low); }
            }
        }
        if (!few) for (const auto& d : drops_) if (d.place >= 0) {
            const auto& b = body_.parts[size_t(d.place)]; auto& z = zones[count++]; const btVector3 at = b.from + b.frame * d.at;
            z.kind = RTXWET_ZONE_SPOT; write(z.from, at); write(z.to, at); z.radius = d.radius; z.amount = set.amount(d.wet[paceOf(k.stuff)].now); z.flow = .5f * z.amount; z.end = 1; z.soft = std::max(.5f, .4f * d.radius); write(z.down, b.frame * at_[size_t(d.place)].down);
        }
        if (k.face && body_.face && !far_ && !few) {
            // Over the eyes with their brows and lashes, and over the mouth, no drop stands or runs.
            const float apart = std::max((body_.eye[0] - body_.eye[1]).length(), body_.size); auto& e = zones[count++]; e.kind = RTXWET_ZONE_FREE; write(e.from, body_.eye[0]); write(e.to, body_.eye[1]); e.radius = .55f * apart; e.end = 1;
            auto& m = zones[count++]; m.kind = RTXWET_ZONE_FREE; write(m.from, body_.mouth); write(m.to, body_.mouth); m.radius = .34f * apart; m.end = 1;
        }
        a.zones(slot, zones.data(), count, sizeof(rtxwet_Zone));
    }
}
Json InstanceWet::info() const {
    constexpr const char* names[] = {"hips", "chest", "neck", "head", "upper arm l", "upper arm r", "forearm l", "forearm r", "thigh l", "thigh r", "shin l", "shin r"}; static_assert(std::size(names) == PlaceCount);
    Json places = Json::object();
    for (size_t p = 0; p < PlaceCount; ++p) if (most(p) > 0) places[names[p]] = {{"skin", wet_[OnSkin][p].now}, {"cloth", wet_[InCloth][p].now}, {"hair", wet_[InHair][p].now}, {"begin", at_[p].now.begin}, {"end", at_[p].now.end}, {"side", at_[p].now.side.length()}, {"flow", at_[p].flow}};
    int drops = 0; for (const auto& d : drops_) drops += d.place >= 0;
    return {{"below", below_}, {"flow", flow_}, {"line", line_}, {"inside", inside_}, {"places", places}, {"drops", drops}, {"slots", slots_}, {"shown", api().ready()}, {"zones", api().zones != nullptr}};
}
} // namespace mmd::wet
