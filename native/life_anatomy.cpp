// What a model can do on its carrier (life.hpp Anatomy): its measured face (life_face.cpp), the joints of its fingers, the part of
// it that breathes.
#include "life.hpp"
#include "hands/hands.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <mutex>
#include <set>

namespace mmd::life {
namespace {

constexpr float Degree = SIMD_PI / 180.f;

int boneOf(const Rig& rig, const std::string& name) {
    for (size_t i = 0; i < rig.bones.size(); ++i) if (rig.bones[i].name == name) return int(i);
    return -1;
}
btVector3 unit(const btVector3& v, const btVector3& otherwise) { const float l = v.length(); return l > 1e-6f && std::isfinite(l) ? v / l : otherwise; }

// The finger joints of a hand, from the carrier's bones and the places of the PMX bones behind them. The axes are those of the
// physical fingers (hands/hand_model.cpp), and so are the angles of a hand at rest.
void findFingers(const Model& m, const Rig& rig, int side, const btMatrix3x3& bind, Anatomy& a) {
    auto& out = a.fingers[side];
    static constexpr float Rest[5][3] = {{16, 20, 16}, {49, 38, 21}, {58, 43, 21}, {44, 51, 19}, {30, 46, 25}};
    const std::string prefix = side == 0 ? "ValveBiped.Bip01_L_" : "ValveBiped.Bip01_R_";
    const int hand = boneOf(rig, prefix + "Hand");
    if (hand < 0) return;
    int bone[5][3];
    btVector3 at[5][3];
    bool there[5];
    for (int f = 0; f < 5; ++f) {
        there[f] = true;
        for (int j = 0; j < 3; ++j) {
            bone[f][j] = boneOf(rig, prefix + "Finger" + std::to_string(f) + (j ? std::to_string(j) : ""));
            const int p = bone[f][j] >= 0 ? rig.bones[size_t(bone[f][j])].mmd : -1;
            if (p < 0 || size_t(p) >= m.bones.size()) { there[f] = false; continue; }
            at[f][j] = bind * toSource(m.bones[size_t(p)].position);
        }
    }
    const int h = rig.bones[size_t(hand)].mmd;
    if (!there[1] || !there[2] || !there[4] || h < 0 || size_t(h) >= m.bones.size()) return;
    const btVector3 wrist = bind * toSource(m.bones[size_t(h)].position);
    const btVector3 across = unit(at[1][0] - at[4][0], {0, 0, 0}), along = unit(at[2][0] - wrist, {0, 0, 0});
    btVector3 palm = unit(along.cross(across), {0, 0, 0});
    if (palm.length2() < .5f) return;
    if (side == 1) palm = -palm;
    const btVector3 radial = unit(across - along * across.dot(along), across);
    a.palm[side] = palm; a.along[side] = along; a.palmWay[side] = std::clamp((at[2][0] - wrist).length() * rig.scale * .75f, 1.f, 6.f);
    for (int f = 0; f < 5; ++f) {
        if (!there[f]) continue;
        btVector3 before = unit(at[f][0] - wrist, along);
        for (int j = 0; j < 3; ++j) {
            const btVector3 way = j < 2 ? unit(at[f][j + 1] - at[f][j], before) : before;
            const btVector3 toward = unit(hands::flexesTowards(f, j, palm, radial, along), palm);
            FingerJoint joint;
            joint.bone = bone[f][j]; joint.finger = f; joint.link = j;
            joint.axis = unit(way.cross(toward), unit(way.cross(radial), {0, 0, 1}));
            joint.bind = std::atan2(before.cross(way).dot(joint.axis), before.dot(way));
            joint.rest = Rest[f][j] * Degree;
            // The thumb's base counts from the bind pose: from the wrist's joint to the thumb's first is no bone (read as one, it
            // turned some thumbs' bases 90 degrees back). A thumb modelled more bent than a relaxed one stays as it is.
            if (f == 0) joint.bind = j == 0 ? 0.f : std::min(joint.bind, joint.rest);
            joint.low = (f == 0 ? -15.f : j == 0 ? -12.f : 0.f) * Degree;
            joint.high = (f == 0 ? (j == 0 ? 40.f : 60.f) : j == 0 ? 82.f : j == 1 ? 98.f : 62.f) * Degree;
            out.push_back(joint);
            before = way;
        }
    }
}

} // namespace

std::shared_ptr<const Anatomy> buildAnatomy(const Model& m, const Rig& rig) {
    auto out = std::make_shared<Anatomy>();
    auto& a = *out;
    static_cast<Face&>(a) = *faceOf(m);
    for (const auto& b : rig.bones) { a.parent.push_back(b.parent); a.rest.push_back(b.rest); }
    auto& b = a.bones;
    auto biped = [&](const char* name) { return boneOf(rig, std::string("ValveBiped.Bip01_") + name); };
    b.pelvis = biped("Pelvis"); b.spine[0] = biped("Spine"); b.spine[1] = biped("Spine1"); b.spine[2] = biped("Spine2"); b.spine[3] = biped("Spine4");
    b.neck = biped("Neck1"); b.head = biped("Head1");
    for (int s = 0; s < 2; ++s) {
        const std::string side = s == 0 ? "L_" : "R_";
        auto limb = [&](const char* name) { return biped((side + name).c_str()); };
        b.clavicle[s] = limb("Clavicle"); b.upperArm[s] = limb("UpperArm"); b.forearm[s] = limb("Forearm"); b.hand[s] = limb("Hand");
        b.thigh[s] = limb("Thigh"); b.calf[s] = limb("Calf"); b.foot[s] = limb("Foot"); b.eye[s] = boneOf(rig, s == 0 ? "Eye_L" : "Eye_R");
    }
    if (!b.body()) return out;
    const auto at = [&](int bone) { return rig.bones[size_t(bone)].rest.getOrigin(); };
    a.up = btVector3(0, 0, 1);
    if (b.upperArm[0] >= 0 && b.upperArm[1] >= 0) {
        btVector3 left = at(b.upperArm[0]) - at(b.upperArm[1]);
        left.setZ(0); a.left = unit(left, a.left);
    }
    a.forward = a.left.cross(a.up);
    const auto bind = rigMeshBind(rig);
    auto place = [&](const btVector3& p) { return bind * (toSource(p) * rig.scale); };
    // The eyes: the middle of each iris, else where the carrier has its eyes, else in front of the head bone.
    for (int s = 0; s < 2; ++s) {
        // The bone window can name other bones than the model's own names say.
        const int bone = b.eye[s] >= 0 ? rig.bones[size_t(b.eye[s])].mmd : -1;
        if (bone != a.eye[s].bone) a.eye[s] = bone >= 0 ? measureEye(m, s, bone) : Eye{};
        a.eyeRest[s] = a.eye[s].there ? place(a.eye[s].middle) : b.eye[s] >= 0 ? at(b.eye[s]) : at(b.head) + a.up * 3.f + a.forward * 3.f + a.left * (s == 0 ? 1.2f : -1.2f);
    }
    a.eyes = (a.eyeRest[0] + a.eyeRest[1]) * .5f;
    // The mouth: where the vowels open it, if that is below the eyes and in the middle; else where a drawn face has it.
    const float apart = std::max((a.eyeRest[0] - a.eyeRest[1]).length(), 1.f); a.mouthRest = a.eyes - a.up * (.95f * apart) + a.forward * (.1f * apart);
    if (a.mouthThere) { const btVector3 m1 = place(a.mouth), d = m1 - a.eyes; const float low = -d.dot(a.up) / apart; if (low > .3f && low < 2.5f && std::fabs(d.dot(a.left)) < .5f * apart && std::fabs(d.dot(a.forward)) < 1.5f * apart) a.mouthRest = m1; }
    // Both eyes go equally far: one that stays behind squints.
    float side = 1, up = 1, down = 1;
    for (const auto& e : a.eye) { side = std::min({side, e.limit[Eye::Out], e.limit[Eye::In]}); up = std::min(up, e.limit[Eye::Up]); down = std::min(down, e.limit[Eye::Down]); }
    for (auto& e : a.eye) { e.limit = {side, side, up, down}; }
    a.yaw = side / .018f; a.raise = up / .018f; a.lower = down / .018f;
    a.height = std::clamp(a.eyes.z() - place(m.minimum).z(), 10.f, 1000.f);
    a.scale = rig.scale;
    a.lookMorphs = b.eye[0] < 0 && b.eye[1] < 0 && a.has(KeyLookL) && a.has(KeyLookR) && a.has(KeyLookU) && a.has(KeyLookD);
    if (a.lookMorphs) { a.yaw = 18; a.raise = 6; a.lower = 14; }
    for (int s = 0; s < 2; ++s) {
        findFingers(m, rig, s, bind.getBasis(), a);
        for (const auto& j : a.fingers[s]) a.fingerAxis[s].push_back((a.rest[size_t(j.bone)].getBasis().transpose() * j.axis).normalized());
    }
    // How far a turn of each bone reaches: to its farthest descendant and a hand's breadth on; a head's to the ends of short hair.
    a.lever.assign(a.rest.size(), 2 * a.height / 65);
    if (b.head >= 0) a.lever[size_t(b.head)] = 10 * a.height / 65;
    for (size_t i = 0; i < a.rest.size(); ++i) { const float own = a.lever[i]; int steps = 0; for (int p = a.parent[i]; p >= 0 && steps < 32; p = a.parent[size_t(p)], ++steps) a.lever[size_t(p)] = std::max(a.lever[size_t(p)], (a.rest[i].getOrigin() - a.rest[size_t(p)].getOrigin()).length() + own); }
    // What breathes: the ribs are the model bones behind the two upper spines, the belly those behind the lower one (which is all of
    // it where the upper ones have none), then the collarbones, the upper arms, and whatever hangs on any of them.
    std::vector<int> control(m.bones.size(), -1), part(m.bones.size(), -1), anchor(m.bones.size(), -1);
    for (size_t i = 0; i < rig.bones.size(); ++i) {
        if (rig.bones[i].mmd >= 0) control[size_t(rig.bones[i].mmd)] = int(i);
        for (int alias : rig.bones[i].aliases) if (alias >= 0 && size_t(alias) < control.size()) control[size_t(alias)] = int(i);
    }
    auto take = [&](int carrier, int which) { for (size_t i = 0; i < control.size(); ++i) if (carrier >= 0 && control[i] == carrier && part[i] < 0) { a.swell.push_back({int(i), uint8_t(which)}); part[i] = which; anchor[i] = int(i); } };
    take(b.spine[3], Anatomy::Ribs); take(b.spine[2], Anatomy::Ribs);
    const bool upper = !a.swell.empty();
    take(b.spine[1], upper ? Anatomy::Belly : Anatomy::Ribs); if (upper) take(b.spine[0], Anatomy::Belly);
    for (int s = 0; s < 2; ++s) { take(b.clavicle[s], Anatomy::CollarL + s); take(b.upperArm[s], Anatomy::ArmL + s); }
    for (auto i : m.order) {
        const int p = m.bones[i].parent;
        if (control[i] >= 0 || p < 0 || part[size_t(p)] < 0) continue;
        part[i] = part[size_t(p)]; anchor[i] = control[size_t(p)] >= 0 ? int(i) : anchor[size_t(p)];
        a.riders.push_back({int(i), uint8_t(part[i]), place(m.bones[size_t(anchor[i])].position)});
    }
    const float unit_ = a.height / 65, chestAt = at(b.spine[3]).dot(a.up); a.neckAt = std::clamp((at(b.neck).dot(a.up) - chestAt) / unit_, 2.f, 14.f);
    for (int k = 0; k < 2; ++k) { float low = 1e9f; for (const auto& s : a.swell) if (s.part == k) low = std::min(low, place(m.bones[size_t(s.bone)].position).dot(a.up) - chestAt); if (low < 1e8f && std::isfinite(low)) a.from[k] = std::clamp(low / unit_, -16.f, 2.f); }
    // Hair and ribbons: whatever loose hangs from the neck and the head.
    std::vector<uint8_t> hangs(m.bones.size(), 0);
    for (auto i : m.order) {
        const int p = m.bones[i].parent;
        if (control[i] >= 0) { hangs[i] = control[i] == b.neck || control[i] == b.head; continue; }
        if (p >= 0 && hangs[size_t(p)]) { hangs[i] = 1; a.drape.push_back(int(i)); }
    }
    // How far the skin is from where each of the two swells from (breathMaps): a breath goes as far on a slim one as in a coat. The
    // front along the middle of the body: what stands off beside it is not the breastbone.
    const float size = a.height / 65;
    const btVector3 from[2] = {at(b.spine[3]) - a.forward * (2.4f * size), (b.spine[1] >= 0 ? at(b.spine[1]) : at(b.pelvis)) - a.forward * (2 * size)};
    std::vector<float> ahead[2], aside[2];
    for (size_t i = 0, every = std::max<size_t>(3, m.vertices.size() / 9000); i < m.vertices.size(); i += every) {
        const auto& v = m.vertices[i]; int most = 0; for (int k = 1; k < 4; ++k) if (v.weights[k] > v.weights[most]) most = k;
        const int bone = v.bones[most]; if (bone < 0 || size_t(bone) >= part.size() || !(v.weights[most] > .5f) || part[size_t(bone)] < 0 || part[size_t(bone)] > Anatomy::Belly || control[size_t(bone)] < 0) continue;
        const int k = part[size_t(bone)]; const btVector3 d = (place(v.position) - from[k]) / size; const float out = std::fabs(d.dot(a.left)), on = d.dot(a.forward); if (!std::isfinite(out + on)) continue;
        aside[k].push_back(out); if (out < 2.2f && on > 2) ahead[k].push_back(on);
    }
    auto skin = [](std::vector<float>& v, size_t of, float usual, float least, float most) { if (v.size() < 24) return usual; const auto n = v.begin() + ptrdiff_t(v.size() * of / 100); std::nth_element(v.begin(), n, v.end()); return std::isfinite(*n) ? std::clamp(*n, least, most) : usual; };
    for (int k = 0; k < 2; ++k) { a.front[k] = skin(ahead[k], 50, a.front[k], 3.5f, 6.f); a.side[k] = skin(aside[k], 88, a.side[k], 3.f, 9.f); }
    // What hangs on the front of either lies on its cloth, though its root is deeper: it goes nearly as far as the skin does.
    for (auto& r : a.riders) if (r.part <= Anatomy::Belly) { const float on = (r.at - from[r.part]).dot(a.forward) / size; if (on > 1.3f && on < a.front[r.part]) r.at += a.forward * ((a.front[r.part] - on) * .7f * size); }
    return out;
}

std::shared_ptr<const Anatomy> anatomyOf(const std::shared_ptr<Model>& model, const std::shared_ptr<const Rig>& rig) {
    struct Known { std::weak_ptr<Model> model; std::shared_ptr<const Anatomy> anatomy; };
    static std::mutex mutex;
    static std::map<std::pair<const Model*, std::string>, Known> known;
    if (!model || !rig) return nullptr;
    const auto key = std::make_pair(static_cast<const Model*>(model.get()), rig->key);
    {
        std::lock_guard lock(mutex);
        for (auto it = known.begin(); it != known.end();) { if (it->second.model.expired()) it = known.erase(it); else ++it; }
        if (const auto it = known.find(key); it != known.end()) return it->second.anatomy;
    }
    auto made = buildAnatomy(*model, *rig);
    std::lock_guard lock(mutex);
    return known.insert_or_assign(key, Known{model, made}).first->second.anatomy;
}

} // namespace mmd::life
