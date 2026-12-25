// Physical fingers: a hand model built from a synthetic PMX skeleton and carrier rig (native/hands/hands.hpp).
#include "../native/hands/hands.hpp"
#include <cmath>
#include <cstdio>
#include <string>

using namespace mmd;

namespace {
int failures = 0;
void check(bool ok, const std::string& what) { if (!ok) { ++failures; std::printf("FAIL %s\n", what.c_str()); } }

// A character's arms in MMD axes (y up, the character faces -z, its left is +x): each arm along its side, the hands
// palm down, fingers pointing away from the body, the thumbs forward. Vertices sit on a ring round each phalanx.
struct Builder {
    Model m;
    Rig rig;
    int bone(const std::string& name, int parent, const btVector3& p) {
        Bone b; b.name = name; b.parent = parent; b.position = p;
        m.bones.push_back(b);
        m.order.push_back(unsigned(m.bones.size() - 1));
        return int(m.bones.size()) - 1;
    }
    void carrier(const std::string& name, int mmd) { RigBone r; r.name = name; r.mmd = mmd; rig.bones.push_back(r); }
    void ring(int b, const btVector3& from, const btVector3& to, float radius) {
        btVector3 d = (to - from).normalized();
        btVector3 u = std::fabs(d.y()) < .9f ? d.cross(btVector3(0, 1, 0)).normalized() : d.cross(btVector3(1, 0, 0)).normalized();
        btVector3 v = d.cross(u);
        for (int i = 0; i < 5; ++i) for (int k = 0; k < 8; ++k) {
            float a = float(k) * SIMD_2_PI / 8.f;
            Vertex vx; vx.position = from + (to - from) * (float(i) / 4.f) + (u * std::cos(a) + v * std::sin(a)) * radius;
            vx.bones = {b, -1, -1, -1}; vx.weights = {1, 0, 0, 0};
            m.vertices.push_back(vx);
        }
    }
    void arm(int side) {
        const char* s = side > 0 ? "L_" : "R_";
        const float x = float(side);
        int forearm = bone(std::string(side > 0 ? "left" : "right") + " elbow", -1, btVector3(x * 3, 14, 0));
        int hand = bone(std::string(side > 0 ? "left" : "right") + " wrist", forearm, btVector3(x * 6, 14, 0));
        carrier(std::string("ValveBiped.Bip01_") + s + "Forearm", forearm);
        carrier(std::string("ValveBiped.Bip01_") + s + "Hand", hand);
        // The palm: a slab of vertices the hand carries.
        for (int i = 0; i < 6; ++i) for (int j = 0; j < 5; ++j) for (int k = 0; k < 2; ++k) {
            Vertex v; v.position = btVector3(x * (6.05f + .15f * float(i)), 14.f + (k ? .15f : -.15f), -.4f + .2f * float(j));
            v.bones = {hand, -1, -1, -1}; v.weights = {1, 0, 0, 0};
            m.vertices.push_back(v);
        }
        const float zs[5] = {-.55f, -.3f, -.1f, .1f, .3f};
        const float lengths[5][3] = {{.5f, .4f, .3f}, {.5f, .3f, .22f}, {.55f, .34f, .24f}, {.5f, .32f, .22f}, {.4f, .25f, .2f}};
        for (int f = 0; f < 5; ++f) {
            btVector3 start = f == 0 ? btVector3(x * 6.2f, 13.95f, -.45f) : btVector3(x * 7.0f, 14.f, zs[f]);
            btVector3 dir = f == 0 ? btVector3(x * .6f, -.1f, -.8f).normalized() : btVector3(x, 0, 0);
            int parent = hand;
            for (int j = 0; j < 3; ++j) {
                std::string name = std::string("ValveBiped.Bip01_") + s + "Finger" + std::to_string(f) + (j ? std::to_string(j) : "");
                int b = bone(name, parent, start);
                carrier(name, b);
                btVector3 end = start + dir * lengths[f][j];
                ring(b, start, end, .07f);
                parent = b; start = end;
            }
            bone("tip", parent, start);   // a tip marker (人指先)
        }
    }
};
}

int main() {
    Builder b;
    b.arm(1);
    b.arm(-1);
    auto model = hands::buildHandModel(b.m, b.rig);
    for (int side = 0; side < 2; ++side) {
        const auto& h = model->hands[side];
        const std::string name = side == 0 ? "left" : "right";
        check(h.usable(), name + ": usable (" + h.problem + ")");
        if (!h.usable()) continue;
        check(h.segments.size() == 15, name + ": 15 segments, got " + std::to_string(h.segments.size()));
        // The palm faces down: Source's -z (MMD's -y).
        check(h.palmNormal.z() < -.9f, name + ": palm faces down");
        for (const auto& s : h.segments) {
            // A positive turn about the flexion axis moves the segment towards the palm.
            btVector3 bent = quatRotate(btQuaternion(s.flex, .2f), s.along);
            const btVector3 toward = s.finger == 0 ? (s.link == 0 ? h.palmNormal * .6f - h.radial * .8f : -h.radial).normalized() : h.palmNormal;
            check(bent.dot(toward) > s.along.dot(toward), name + ": flexion towards the palm, finger " + std::to_string(s.finger));
            // The thumb's two outer joints bend across the hand, towards the index finger, where its pad faces; not to the palm.
            if (s.finger == 0 && s.link > 0) {
                const btVector3 across = (-h.radial + s.along * s.along.dot(h.radial)).normalized();
                check(s.pad.dot(across) > .97f, name + ": the thumb's pad faces the index finger, link " + std::to_string(s.link) + " " + std::to_string(s.pad.dot(across)));
            }
            // Straight chains bind straight; the thumb's base counts from the bind pose, wherever the wrist's joint lies.
            check(std::fabs(s.bindFlex) < .05f, name + ": straight bind, finger " + std::to_string(s.finger) + " link " + std::to_string(s.link) + " " + std::to_string(s.bindFlex));
            // At rest no joint of a thumb is turned back from the pose it is modelled in.
            if (s.finger == 0) check(s.flexion.rest - s.bindFlex > .15f && s.flexion.softLow < s.flexion.rest - .3f, name + ": a relaxed thumb is bent, link " + std::to_string(s.link));
            const float r = (s.capsule.r0 + s.capsule.r1) * .5f;
            check(r > .055f && r < .085f, name + ": capsule radius " + std::to_string(r));
            check(s.length > .15f && s.length < .6f, name + ": length " + std::to_string(s.length));
        }
        // The distal length came from the tip marker.
        const auto& distal = h.segments[8];
        check(std::fabs(distal.length - .24f) < .01f, name + ": middle distal from its tip " + std::to_string(distal.length));
        check(h.palm.half.x() > .2f && h.palm.half.z() > .05f, name + ": palm box");
        check(h.ownBones.size() == b.m.bones.size(), name + ": own bones sized");
        check(h.ownBones[size_t(h.handBone)] == 1, name + ": the hand is its own");
        check(h.ownBones[size_t(h.segments[0].bone)] == 1, name + ": a finger is its own");
    }
    // The right hand's own bones are not the left's.
    check(model->hands[0].ownBones[size_t(model->hands[1].handBone)] == 0, "left: the right hand is a surface");
    check(model->physicsMoved.size() == b.m.bones.size(), "physics-moved sized");
    if (failures) std::printf("%d failure(s)\n", failures); else std::printf("hands model: all passed\n");
    return failures ? 1 : 0;
}
