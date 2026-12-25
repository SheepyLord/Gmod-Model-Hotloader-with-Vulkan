// A character and water (native/wet.hpp) with a renderer that only writes down what it is told: wet is where water was, up to
// its line while she stands in it, the side a splash came from, what looks up in the rain; skin dries before cloth and cloth before
// hair, evenly and without a step; a few of the renderer's states while she is wet, none before and none after; nothing on eyes and
// in the mouth. And a renderer of the first version, which knows only the line.
// Usage: mmdhl_wet_tests <model.pmx>
#include "runtime.hpp"
#include "rig.hpp"
#include "wet.hpp"
#include "jobs.hpp"
#include "secondary.hpp"
#include <chrono>
#include <cmath>
#include <iostream>
#include <map>
#include "wide_main.hpp"
using namespace mmd;
using namespace mmd::wet;
using Limbs = mmd::wet::Body;   // the model has a Body too
namespace {
int checks = 0;
void check(bool ok, const std::string& what) { if (!ok) throw std::runtime_error(what); ++checks; }
bool about(float a, float b, float e = 1e-3f) { return std::fabs(a - b) <= e; }
std::map<uint32_t, rtxwet_State> told; std::map<uint32_t, std::vector<rtxwet_Zone>> zoned; int bad = 0; uint32_t drawing = 0, answers = 2;
uint32_t version() { return answers; }
float length(const float (&v)[3]) { return std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]); }
int set(uint32_t slot, const rtxwet_State* s) {
    if (!slot || slot >= RTXWET_SLOTS) { ++bad; return RTXWET_E_ARGUMENT; }
    if (!s) { told.erase(slot); zoned.erase(slot); return RTXWET_OK; }
    const float all[] = {s->origin[0], s->origin[1], s->origin[2], s->forward[0], s->forward[1], s->forward[2], s->up[0], s->up[1], s->up[2], s->line, s->edge, s->below, s->above, s->flow, s->porous, s->seed};
    for (float v : all) if (!std::isfinite(v)) ++bad;
    for (float v : {s->below, s->above, s->flow, s->porous}) if (v < 0 || v > 1) ++bad;
    if (s->structSize != sizeof(rtxwet_State) || std::fabs(length(s->up) - 1) > 1e-3f || s->edge < .25f || s->material < RTXWET_SKIN || s->material > RTXWET_HARD) ++bad;
    told[slot] = *s; return RTXWET_OK;
}
int zones(uint32_t slot, const rtxwet_Zone* z, uint32_t count, uint32_t size) {
    if (!told.contains(slot) || count > RTXWET_ZONES || size != sizeof(rtxwet_Zone)) { ++bad; return RTXWET_E_ARGUMENT; }
    for (uint32_t i = 0; i < count; ++i) {
        const auto& q = z[i]; const float all[] = {q.from[0], q.from[1], q.from[2], q.to[0], q.to[1], q.to[2], q.radius, q.amount, q.flow, q.begin, q.end, q.soft, q.side[0], q.side[1], q.side[2], q.down[0], q.down[1], q.down[2]};
        for (float v : all) if (!std::isfinite(v)) ++bad;
        if (!(q.radius > 0) || q.amount < 0 || q.amount > 1 || q.flow < 0 || q.flow > 1 || q.begin < 0 || q.end > 1 || q.begin > q.end + 1e-4f || length(q.side) > 1.001f || q.kind > RTXWET_ZONE_FREE) ++bad;
    }
    zoned[slot].assign(z, z + count); return RTXWET_OK;
}
int forDraws(uint32_t slot) { drawing = slot; return RTXWET_OK; }
constexpr float None = std::numeric_limits<float>::quiet_NaN();
// A body of 65 units to the eyes that stands with its feet at a height, arms down; turned about its hips it lies.
Limbs stands(float floor_, const btQuaternion& q = btQuaternion::getIdentity(), const btVector3& at = btVector3(100, 200, 0)) {
    Limbs b; const btTransform to(q, at + btVector3(0, 0, floor_ + 40)); const btMatrix3x3 turned(q);
    const auto put = [&](Place p, const btVector3& from, const btVector3& till, float r) { b.parts[p] = {to * (from - btVector3(0, 0, 40)), to * (till - btVector3(0, 0, 40)), r, turned}; };
    put(Hips, {0, 0, 38}, {0, 0, 47}, 5.4f); put(Chest, {0, 0, 47}, {0, 0, 58}, 5); put(Neck, {0, 0, 58}, {0, 0, 62}, 2.4f); put(Head, {0, 0, 63}, {0, 0, 69}, 4.2f);
    for (int s = 0; s < 2; ++s) { const float x = s ? -1.f : 1.f; put(Place(UpperArmL + s), {6 * x, 0, 56}, {7 * x, 0, 46}, 2); put(Place(ForearmL + s), {7 * x, 0, 46}, {8 * x, 0, 32}, 1.6f); put(Place(ThighL + s), {3.5f * x, 0, 40}, {3.5f * x, 0, 21}, 3.4f); put(Place(ShinL + s), {3.5f * x, 0, 21}, {3.5f * x, 0, 0}, 2.4f); }
    b.eye[0] = to * btVector3(1.4f, -3, 25); b.eye[1] = to * btVector3(-1.4f, -3, 25); b.mouth = to * btVector3(0, -3, 22); b.face = true; b.hips = to;
    b.measure();
    return b;
}
const rtxwet_Zone& part(unsigned slot, Place p, int line = __builtin_LINE()) { const auto z = zoned.find(slot); if (z == zoned.end() || z->second.size() <= size_t(p) || z->second[p].kind != RTXWET_ZONE_PART) throw std::runtime_error("place " + std::to_string(p) + " of state " + std::to_string(slot) + " is not told (line " + std::to_string(line) + ")"); return z->second[p]; }
}
int wmain(int argc, wchar_t** argv) { try {
    if (argc != 2) throw std::runtime_error("Usage: mmdhl_wet_tests <model.pmx>");
    for (const char* n : {"髪", "Hair_front", "前髪", "刘海", "hair tail"}) check(stuffOf(n) == Stuff::Hair, std::string("hair is taken for something else: ") + n);
    for (const char* n : {"衣服", "skirt", "socks", "Socks(NoShoes/Hide)", "丝袜", "黑絲襪", "siwa", "靴下", "タイツ", "ニーソ", "白丝", "p1-socks"}) check(stuffOf(n) == Stuff::Cloth, std::string("cloth is taken for something else: ") + n);
    for (const char* n : {"靴", "Metal_01", "ベルト", "手套", "Gloves", "鞋子", "丝袜宝石", "Boots"}) check(stuffOf(n) == Stuff::Hard, std::string("water does not run off: ") + n);
    for (const char* n : {"肌", "face", "body skin", "BodySkin", "BodySkin(Shoes)", "下半身肌肤", "素体"}) check(stuffOf(n) == Stuff::Skin, std::string("skin is taken for something else: ") + n);
    for (const char* n : {"body", "体", "身体", "下半身", "Body01"}) check(stuffOf(n) == Stuff::Mixed, std::string("a whole body with its clothes is one or the other: ") + n);
    for (const char* n : {"白目", "Eye_L", "眉毛", "口内", "表情", "emission"}) check(stuffOf(n) == Stuff::Dry, std::string("an eye or a mouth gets wet: ") + n);
    auto model = parse(readFile(argv[1]));
    check(model->materials.size() >= 2, "the fixture has no two parts"); model->materials[0].name = "skin"; model->materials[1].name = "dress"; if (model->materials.size() > 2) model->materials[2].name = "hair";
    const Api none, api{version, set, forDraws, zones}, first{version, set, forDraws, nullptr};
    overrideApi(&none);
    { InstanceWet w(model); w.step(stands(0), 50, 1); check(w.slot(0) == 0 && told.empty(), "a renderer that shows no water is asked to"); }
    overrideApi(&api);
    // The real thing: the places of a carrier that stands as it was made.
    {
        World host; auto& p = host.get(host.create(parse(readFile(argv[1])), {{"backend", "source"}, {"presentationDriven", true}, {"secondaryCollision", 0}})); p.secondary.reset();
        std::vector<btTransform> pose; for (const auto& b : p.sourceRig->bones) pose.push_back(b.rest); check(!bodyOf(p), "a character nobody has posed has a body"); p.submitPresentationPose(pose, 1, 1);
        const auto b = bodyOf(p); check(b.has_value(), "a posed character has no body"); const auto& q = b->parts;
        check(q[ShinL].to.z() < q[ShinL].from.z() && q[ThighL].to.z() < q[ThighL].from.z() && about((q[ThighL].to - q[ShinL].from).length(), 0) && q[Hips].from.z() < q[Hips].to.z() && about((q[Hips].to - q[Chest].from).length(), 0) && q[Chest].to.z() < q[Head].from.z() && q[Head].to.z() > b->eye[0].z() && b->mouth.z() < b->eye[0].z() && b->mouth.z() > q[Neck].from.z() && b->lowest < b->highest, "the places of a body are not where they are");
        for (const auto& k : q) check(k.radius > 0 && std::fabs(k.frame.determinant() - 1) < 1e-3f, "a place has no size or no axes");
    }
    {
        InstanceWet w(model); w.step(stands(0), None, 1); check(w.dry() && told.empty() && w.slot(0) == 0, "dry land makes her wet");
        // In to the knees and a little above, and out again.
        double t = 1; for (int i = 0; i < 60; ++i) w.step(stands(0), 26, t += 1 / 60.);
        const unsigned skin = w.slot(0), cloth = w.slot(1);
        check(skin && cloth && skin != cloth && told.size() >= 2 && told.size() <= 5 && zoned.size() == told.size() && w.draws().slot(1) == cloth && w.draws().skin() == skin && w.draws().slot(999) == 0, "a wet character has not her states");
        check(told[skin].material == RTXWET_SKIN && told[cloth].material == RTXWET_CLOTH && about(told[cloth].line, -14) && about(told[cloth].below, 1) && about(told[cloth].up[2], 1) && told[cloth].above == 0, "standing in water she is not wet up to it");
        for (Place p : {ShinL, ShinR}) check(about(part(skin, p).amount, 1) && part(skin, p).begin < .01f && part(skin, p).end > .99f && length(part(skin, p).side) < .05f, "a shin under water is not wet all around");
        for (Place p : {ThighL, ThighR}) { const float at = part(skin, p).begin; check(about(part(skin, p).amount, 1) && at > .6f && at < .8f && part(skin, p).end > .99f, "a thigh is wet from " + std::to_string(at) + " on, not where the water stands"); }
        for (Place p : {Hips, Chest, Neck, Head, UpperArmL, ForearmR}) check(part(skin, p).amount == 0, "what the water never reached is wet");
        check(zoned[skin].size() == 14 && zoned[skin][12].kind == RTXWET_ZONE_FREE && zoned[skin][13].kind == RTXWET_ZONE_FREE && zoned[skin][12].radius > 1.2f && zoned[skin][12].radius < 2.2f && zoned[cloth].size() == 12, "drops may run over her eyes");
        // Out of it: the line goes within half a second, the places keep the water, and dry by what they are made of.
        const float held = part(cloth, ThighL).begin;
        for (int i = 0; i < 36; ++i) w.step(stands(0), None, t += 1 / 60.); check(told[skin].below == 0 && part(skin, ShinL).amount > .95f, "out of the water the line stays, or takes the water with it");
        float before[3] = {w.wet(Stuff::Skin, ShinL), w.wet(Stuff::Cloth, ShinL), 0}; double gone[3] = {0, 0, 0}, passed = .6; float mostStep = 0; bool order = true;
        for (; passed < 200 && !w.dry(); passed += .1) {
            w.step(stands(0), None, t += .1); const float now[3] = {w.wet(Stuff::Skin, ShinL), w.wet(Stuff::Cloth, ShinL), w.wet(Stuff::Hair, Head)};
            for (int k = 0; k < 2; ++k) { check(now[k] <= before[k] + 1e-6f, "she gets wetter by drying"); mostStep = std::max(mostStep, before[k] - now[k]); if (now[k] <= .02f && gone[k] == 0) gone[k] = passed; before[k] = now[k]; } order = order && now[0] <= now[1] + 1e-6f;
        }
        check(gone[0] > 24 && gone[0] < 45 && gone[1] > 50 && gone[1] < 80 && order && mostStep < .02f, "skin is dry after " + std::to_string(gone[0]) + " s, cloth after " + std::to_string(gone[1]) + ", in steps of " + std::to_string(mostStep));
        check(w.dry() && told.empty() && w.slot(1) == 0, "dry, she keeps a state"); (void)held;
    }
    {
        // Cloth draws the water up a little, skin does not.
        InstanceWet w(model); double t = 1; for (int i = 0; i < 60 * 14; ++i) w.step(stands(0), 26, t += 1 / 60.); const float up = part(w.slot(0), ThighL).begin - part(w.slot(1), ThighL).begin;
        check(up * 19 > 1.2f && up * 19 < 2.3f, "cloth draws water up by " + std::to_string(up * 19) + " units");
        // Lying in the shallows only the lower side is wet; turned over, both are.
        const btQuaternion back(btVector3(1, 0, 0), SIMD_HALF_PI), front(btVector3(1, 0, 0), -SIMD_HALF_PI);
        InstanceWet v(model); t = 1; for (int i = 0; i < 90; ++i) v.step(stands(-40, back), -1.5f, t += 1 / 60.);
        const auto& chest = part(v.slot(0), Chest); check(chest.amount > .95f && length(chest.side) > .3f && chest.side[2] < 0 && chest.begin < .01f && chest.end > .99f, "in the shallows she is not wet from below: side " + std::to_string(length(chest.side)));
        check(part(v.slot(0), Head).amount > .9f, "her head lies in the water and is dry");
        for (int i = 0; i < 90; ++i) v.step(stands(-40, front), -1.5f, t += 1 / 60.); check(v.slot(0) != 0, "turned over in the water she is dry"); check(length(part(v.slot(0), Chest).side) < .15f, "turned over in the water one side of her is forgotten: " + std::to_string(length(part(v.slot(0), Chest).side)));
    }
    {
        // Wholly under.
        InstanceWet w(model); w.step(stands(-100), 0, 1); w.step(stands(-100), 0, 1.5); check(told[w.slot(1)].line >= 1e5f, "under water the line cuts her"); for (int p = 0; p < PlaceCount; ++p) check(part(w.slot(0), Place(p)).amount > .99f && part(w.slot(0), Place(p)).begin == 0 && part(w.slot(0), Place(p)).end == 1, "under water a part of her stays dry");
        // Nobody looked at her for a while.
        w.step(stands(0), None, 30); check(w.wet(Stuff::Skin, Chest) < .1f && w.wet(Stuff::Hair, Head) > .6f, "she does not dry while nobody looks, or dries at once"); w.step(stands(0), None, 500); check(w.dry() && told.empty(), "she stays wet while nobody looks");
        // A clock that goes back and one that stands.
        InstanceWet u(model); for (int i = 0; i < 30; ++i) u.step(stands(0), 46, 50 + i / 30.); u.step(stands(0), None, 51); u.step(stands(0), None, 10); check(!u.dry() && u.wet(Stuff::Skin, ShinL) > .9f, "a clock that goes back dries her");
    }
    check(told.empty(), "a character that goes keeps its states");
    {
        // A splash from her left wets her left, as high as it goes; the far side stays dry.
        InstanceWet w(model); double t = 1; w.step(stands(0), None, t); check(!w.touch(Touch::Splash, {400, 200, 0}, 60, 40, 1) && w.dry(), "a splash far off wets her");
        check(w.touch(Touch::Splash, {130, 200, 0}, 60, 60, .9f), "a splash beside her does not reach her"); for (int i = 0; i < 30; ++i) w.step(stands(0), None, t += 1 / 60.);
        const unsigned skin = w.slot(0); const auto &shin = part(skin, ShinL), &chest = part(skin, Chest), &head = part(skin, Head);
        check(shin.amount > .5f && shin.side[0] > .7f && std::fabs(shin.side[1]) < .2f && shin.amount >= chest.amount && head.amount < .1f, "a splash from the left wets shin " + std::to_string(shin.amount) + ", chest " + std::to_string(chest.amount) + ", head " + std::to_string(head.amount) + ", side " + std::to_string(shin.side[0]));
        // She turns: the wet side goes with her.
        for (int i = 0; i < 30; ++i) w.step(stands(0, btQuaternion(btVector3(0, 0, 1), SIMD_PI)), None, t += 1 / 60.); check(part(skin, ShinL).side[0] < -.7f, "the wet side does not turn with her");
        // Comes within half a second, not at once.
        InstanceWet v(model); v.step(stands(0), None, 1); v.touch(Touch::Splash, {130, 200, 0}, 60, 60, 1); v.step(stands(0), None, 1 + 1 / 60.); const float at_once = v.wet(Stuff::Skin, ShinL); for (int i = 0; i < 27; ++i) v.step(stands(0), None, 1.02 + i / 60.); check(at_once < .1f && v.wet(Stuff::Skin, ShinL) > .6f, "water comes without a way: " + std::to_string(at_once));
    }
    {
        // Rain: what looks up, a little more with each call, and soaked after some twenty seconds.
        InstanceWet w(model); double t = 1; w.step(stands(0), None, t); const auto rains = [&](double seconds) { for (double s = 0; s < seconds; s += .5) { w.touch(Touch::Rain, {0, .1f, 1}, 0, 0, 1); for (int i = 0; i < 15; ++i) w.step(stands(0), None, t += 1 / 30.); } };
        rains(4); const float early = w.wet(Stuff::Cloth, Head), leg = w.wet(Stuff::Cloth, ShinL); check(early > .1f && early < .5f && leg < .6f * early && part(w.slot(1), Head).side[2] > .4f, "after four seconds of rain her head is " + std::to_string(early) + " wet, her shin " + std::to_string(leg));
        rains(24); check(w.wet(Stuff::Hair, Head) > .7f && w.wet(Stuff::Cloth, Chest) > .4f && w.wet(Stuff::Cloth, ShinL) < .7f, "after half a minute of rain she is " + std::to_string(w.wet(Stuff::Hair, Head)) + " wet");
        // Who has waded to the thighs and is then rained on, or splashed a little, is not soaked at once where she was dry; a wave does that.
        for (int how = 0; how < 3; ++how) {
            InstanceWet v(model); double at = 1; for (int i = 0; i < 40; ++i) v.step(stands(0), 30, at += .02); const float dry_ = part(v.slot(0), ThighL).begin; check(dry_ > .4f, "she has not waded to the thighs");
            if (how == 0) v.touch(Touch::Rain, {0, 0, 1}, 0, 0, .3f); else v.touch(Touch::Splash, {130, 200, 0}, 90, 90, how == 1 ? .1f : 1.f); for (int i = 0; i < 30; ++i) v.step(stands(0), None, at += .02);
            const float now = part(v.slot(0), ThighL).begin; check(how < 2 ? now > .75f * dry_ : now < .15f, "after " + std::string(how == 0 ? "a drop of rain" : how == 1 ? "a small splash" : "a wave") + " her thigh is wet from " + std::to_string(now) + " on, not from " + std::to_string(dry_));
        }
        // Half dry after a swim, a moment in a puddle to the ankle: the shin is as damp as it was but for its foot. Longer in it is no different.
        {
            InstanceWet v(model); double at = 1; for (int i = 0; i < 40; ++i) v.step(stands(-100), 0, at += .02); for (int i = 0; i < 350; ++i) v.step(stands(0), None, at += .1); const float damp = v.wet(Stuff::Cloth, ShinL); check(damp > .3f && damp < .6f, "after 35 s she is " + std::to_string(damp) + " wet");
            for (int i = 0; i < 60; ++i) v.step(stands(0), 3, at += .02); const float moment = v.wet(Stuff::Cloth, ShinL); for (int i = 0; i < 400; ++i) v.step(stands(0), 3, at += .02); const float longer = v.wet(Stuff::Cloth, ShinL);
            check(moment > damp && moment < damp + .3f && longer < damp + .35f, "a puddle to the ankle makes the whole shin " + std::to_string(moment) + ", then " + std::to_string(longer) + " wet, from " + std::to_string(damp));
        }
        // A drip on her head: one spot, on the place it fell on.
        InstanceWet v(model); v.step(stands(0), None, 1); check(!v.touch(Touch::Drip, {160, 200, 90}, 3, 0, 1), "a drip beside her wets her"); check(v.touch(Touch::Drip, {101, 200, 90}, 3, 0, 1), "a drip from above misses her"); for (int i = 0; i < 30; ++i) v.step(stands(0), None, 1 + i / 60.);
        int spots = 0; for (const auto& z : zoned[v.slot(0)]) if (z.kind == RTXWET_ZONE_SPOT) { ++spots; check(z.amount > .5f && z.from[2] > 60 && z.radius > 1 && z.radius < 5, "a drip is not where it fell"); } check(spots == 1 && v.wet(Stuff::Skin, Head) == 0, "a drip wets the whole of her");
        for (int i = 0; i < 40; ++i) v.touch(Touch::Drip, {float(i), 200, 90}, 3, 0, 1); v.step(stands(0), None, 2);
    }
    {
        // Far off she is told in fewer places, and a leg in one piece is wet where both halves were. No flicker on the border.
        InstanceWet w(model); double t = 1; for (int i = 0; i < 40; ++i) w.step(stands(0), 12, t += .02);
        const auto kinds = [&](unsigned slot, uint32_t kind) { size_t n = 0; for (const auto& z : zoned[slot]) n += z.kind == kind; return n; }; const unsigned skin = w.slot(0); const auto from = [&](float away) { w.seenFrom(btVector3(100 + away, 200, 40)); w.step(stands(0), 12, t += .001); };
        from(100); check(kinds(skin, RTXWET_ZONE_PART) == 12 && kinds(skin, RTXWET_ZONE_FREE) == 2, "near by she is not told in full"); from(260); check(kinds(skin, RTXWET_ZONE_PART) == 12 && kinds(skin, RTXWET_ZONE_FREE) == 0, "drops nobody sees are kept off her eyes"); from(230); check(kinds(skin, RTXWET_ZONE_FREE) == 0, "she flickers on the border"); from(210); check(kinds(skin, RTXWET_ZONE_FREE) == 2, "she does not come back");
        from(720); check(kinds(skin, RTXWET_ZONE_PART) == 5, "far off she is told in " + std::to_string(kinds(skin, RTXWET_ZONE_PART)) + " places"); { const auto& leg = zoned[skin][3]; check(about(leg.amount, 1) && about(leg.to[2], 0, .1f) && about(leg.from[2], 40, .1f) && leg.begin > .62f && leg.begin < .78f && leg.end > .99f, "a leg in one piece is wet from " + std::to_string(leg.begin) + " to " + std::to_string(leg.end)); }
        from(300); const float alone = w.rank(); w.crowded(true); from(300); check(kinds(skin, RTXWET_ZONE_PART) == 5 && kinds(skin, RTXWET_ZONE_FREE) == 0 && w.rank() > alone + 20, "in a crowd she is told in full"); w.crowded(false); from(300); check(kinds(skin, RTXWET_ZONE_PART) == 12, "out of the crowd she is not"); from(720);
        from(660); check(kinds(skin, RTXWET_ZONE_PART) == 5, "she flickers on the far border"); from(640); check(kinds(skin, RTXWET_ZONE_PART) == 12, "she does not come back whole");
    }
    {
        // What the player set: half as wet looks it, twice as long to dry takes it, and none is none.
        auto& setting = settings(); InstanceWet w(model); double t = 1; for (int i = 0; i < 40; ++i) w.step(stands(0), 26, t += .02); check(about(part(w.slot(1), ShinL).amount, 1), "as made she is not as wet as she is");
        setting.strength = .5f; w.step(stands(0), 26, t += .01); check(about(part(w.slot(1), ShinL).amount, .3536f, .002f), "half as wet looks as wet"); setting.strength = 1;
        const auto dries = [&](float pace) { setting.pace = pace; InstanceWet v(model); double at = 1; for (int i = 0; i < 20; ++i) v.step(stands(0), 26, at += .05); double passed = 0; while (!v.dry() && passed < 2000) { v.step(stands(0), None, at += .1); passed += .1; } setting.pace = 1; return passed; };
        const double usual = dries(1), slow = dries(2), quick = dries(.1f); check(slow > 1.9 * usual && slow < 2.1 * usual && quick < .2 * usual, "she dries in " + std::to_string(usual) + ", " + std::to_string(slow) + ", " + std::to_string(quick) + " s");
        setting.on = false; check(!setting.shows() && setting.amount(1) == 0, "switched off she is wet"); setting.on = true; setting.strength = 0; check(!setting.shows(), "no strength at all shows something"); setting = Settings{};
        w.splash(0, std::nullopt); w.step(stands(0), None, t += .01); check(w.dry() && w.slot(0) == 0, "nothing dries her at once");
        w.splash(.6f, std::nullopt); for (int i = 0; i < 40; ++i) w.step(stands(0), None, t += .01); check(w.wet(Stuff::Cloth, Head) > .55f && w.wet(Stuff::Cloth, ShinR) > .55f, "a hose wets a part of her"); w.splash(7, 20.f); w.step(stands(0), None, t += .5); check(w.wet(Stuff::Skin, ShinL) <= 1 && w.wet(Stuff::Skin, ShinL) > .95f, "more than wet");
    }
    {
        // Anything at all: every number stays one the renderer takes.
        uint32_t r = 99; const auto roll = [&](float lo, float hi) { r = r * 1664525u + 1013904223u; return lo + (hi - lo) * float(r >> 8) / float(1u << 24); }; InstanceWet w(model); double t = 1;
        for (int i = 0; i < 20000; ++i) {
            const btQuaternion q(btVector3(roll(-1, 1), roll(-1, 1), roll(-1, 1) + .001f).normalized(), roll(-3, 3)); w.step(stands(roll(-60, 30), q), roll(0, 1) < .4f ? roll(-80, 90) : None, t += roll(0, 1) < .01f ? roll(-5, 90) : roll(0, .1f));
            if (roll(0, 1) < .2f) w.touch(Touch(unsigned(roll(0, 3.99f))), {100 + roll(-60, 60), 200 + roll(-60, 60), roll(-30, 90)}, roll(-5, 900), roll(-5, 900), roll(-1, 3)); if (roll(0, 1) < .02f) w.splash(roll(0, 1.4f), roll(0, 1) < .5f ? std::nullopt : std::optional<float>(roll(-50, 90)));
        }
        check(bad == 0, std::to_string(bad) + " numbers the renderer would refuse");
        { InstanceWet v(model); double at = 1; const auto body = stands(0); const auto began = std::chrono::steady_clock::now(); for (int i = 0; i < 4000; ++i) v.step(body, 26, at += .008); std::cout << "a wet character takes " << std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - began).count() / 4000 << " us a frame\n"; }
    }
    check(told.empty() && zoned.empty(), "a character that goes keeps its states");
    {
        // More wet characters than states: the last ones stay dry to the eye, and get theirs when others are dry.
        std::vector<std::unique_ptr<InstanceWet>> many; for (int i = 0; i < 120; ++i) { many.push_back(std::make_unique<InstanceWet>(model)); many.back()->step(stands(0), 46, 1); }
        check(told.size() == 96 && many[119]->slot(1) == 0, "states are handed out twice"); many[0].reset(); many[119]->step(stands(0), 46, 1.1); check(many[119]->slot(1) != 0, "a state that came back is not used");
    }
    // The first version of the renderer: the line, and one amount for all of her.
    answers = 1; overrideApi(&first);
    {
        InstanceWet w(model); double t = 1; for (int i = 0; i < 60; ++i) w.step(stands(0), 26, t += 1 / 60.); const unsigned cloth = w.slot(1); check(cloth && about(told[cloth].line, -14) && about(told[cloth].below, 1) && zoned.empty(), "an older renderer is told of places");
        double passed = 0; while (!w.dry() && passed < 400) { w.step(stands(0), None, t += .1); passed += .1; check(w.dry() || told[cloth].line < 0, "an older renderer loses the line"); } check(passed > 40 && passed < 80 && told.empty(), "with an older renderer she dries in " + std::to_string(passed) + " s");
    }
    check(told.empty() && bad == 0, std::to_string(bad) + " calls the renderer would refuse"); overrideApi(nullptr);
    shutdownJobs(); std::cout << checks << " checks of wet characters passed\n"; return 0;
} catch (const std::exception& e) { std::cerr << "FAIL " << e.what() << "\n"; shutdownJobs(); return 1; } }
