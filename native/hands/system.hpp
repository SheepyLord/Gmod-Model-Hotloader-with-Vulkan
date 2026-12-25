#pragma once
// Physical fingers in the runtime: each instance's hands, the surfaces near them, and the pose override that draws
// the result (hands.hpp builds the hands, core.hpp simulates them).
#include "hands.hpp"
#include "bvh.hpp"
#include "map.hpp"
#include <atomic>
#include <mutex>
#include <set>

namespace mmd::hands {

// Another entity's drawn mesh, cached by key: model space, Source inches, one dominant bone per triangle
// (-1 for a rigid model) and each bone's bind matrix (model space to the bone, util.GetModelMeshes' second value).
struct PropMesh {
    std::vector<std::array<float,9>> triangles;   // skinned models only (rigid ones are in the tree alone)
    std::vector<int> bones;
    std::vector<std::array<float,12>> bind;   // 3x4 rows
    TriangleBvh bvh;                           // every model, placed whole by its entity matrix
    float radius = 0;                          // of the model space bounds about the origin
};
// An entity near a hand this frame: its mesh and where it is drawn (3x4 rows, Source inches).
struct PropView {
    uint64_t key = 0;
    std::shared_ptr<const PropMesh> mesh;
    std::array<float,12> matrix{};
    std::vector<std::array<float,12>> bones;   // skinned models: each bone's world matrix
};
struct MapData {
    MapGeometry geometry;
    TriangleBvh bvh;
};

// What every hand of a realm shares: the map, entity meshes and the entities near hands. The main thread writes it
// between frames; the frame's hand steps only read it.
struct Shared {
    std::shared_ptr<const MapData> map;
    std::string mapName;
    std::atomic<int> mapState{0};               // 0 none, 1 loading, 2 ready, 3 failed
    std::string mapError;
    std::mutex mutex;                           // guards meshes, missing and the loading map
    std::unordered_map<std::string, std::shared_ptr<const PropMesh>> meshes;
    std::set<std::string> missing;
    std::vector<PropView> props;
    btVector3 gravity{0, 0, -15.24f};           // m/s2 (GMod's 600 in/s2)
};
Shared& shared();
// Reads a map (collectMap's bytes) and builds its tree on a worker; mapState, 1 when this is called, says 2 or 3 at its end.
void prepareMap(std::vector<uint8_t> bytes);
// What the hands cost the frames since it was last read (PrepareFrame adds to it; HandsFrameStats reads it).
struct FrameCost { std::atomic<int64_t> stepNs{0}, evaluateNs{0}, steps{0}, evaluations{0}, frames{0}; };
FrameCost& frameCost();

// A character as other hands see it during one frame (taken on the main thread before the hands step).
struct Peer {
    uint64_t id = 0;
    std::shared_ptr<Model> model;
    std::shared_ptr<const Snapshot> snapshot;
    std::vector<bool> visible;
    std::shared_ptr<const HandModel> hands;
    btTransform placement = btTransform::getIdentity();
    float scale = .08f;
    btVector3 lo{0,0,0}, hi{0,0,0};             // metres
};
std::vector<Peer> collectPeers(World&);

class InstanceHands {
public:
    explicit InstanceHands(Instance&);
    // 0 automatic (a pose another tool set is held), 1 passive (never held), 2 held.
    int mode[2] = {0, 0};
    bool lift = true;
    bool contacts = true;
    // One frame: returns whether the drawn pose changed (the caller evaluates the pose again).
    bool step(Instance&, const std::vector<Peer>&);
    // evaluatePose's hook: a finger bone's global transform from its parent's, or the hand bone lifted.
    bool overrideBone(size_t bone, btTransform& global, const btTransform* parentGlobal) const;
    Json info(const Instance&) const;
    bool usable() const;
private:
    std::shared_ptr<const HandModel> model_;
    std::unique_ptr<Solver> solvers_[2];
    std::vector<int> segmentOfBone_;           // per PMX bone: side * 256 + segment, or -1
    std::vector<btQuaternion> rotations_;      // per PMX bone: the drawn local rotation (MMD axes)
    std::vector<btVector3> restOffset_;        // per PMX bone: its rest position less its parent's (MMD)
    std::vector<int8_t> liftSide_;             // per PMX bone: the side whose lift moves it (hand bones), or -1
    btVector3 liftWorld_[2]{{0,0,0},{0,0,0}};  // metres
    btVector3 liftMmd_[2]{{0,0,0},{0,0,0}};    // instance space, PMX units
    bool active_[2] = {false, false};
    bool posed_[2] = {false, false};
    double lastTime_ = -1;
    btVector3 lastHand_[2] = {btVector3(0, 0, 0), btVector3(0, 0, 0)};
    btQuaternion lastRotation_[2] = {btQuaternion::getIdentity(), btQuaternion::getIdentity()};
    btVector3 reachLo_[2] = {btVector3(0, 0, 0), btVector3(0, 0, 0)}, reachHi_[2] = {btVector3(0, 0, 0), btVector3(0, 0, 0)};
    float gatherMs_[2] = {0, 0}, stepMs_[2] = {0, 0};
    uint64_t gatherStamp_[2] = {0, 0};          // what the surfaces were gathered from (step())
    btVector3 gatherHand_[2] = {btVector3(0, 0, 0), btVector3(0, 0, 0)};
    btQuaternion gatherRotation_[2] = {btQuaternion::getIdentity(), btQuaternion::getIdentity()};
    std::vector<uint32_t> palmNear_;
    SurfaceSet surfaces_[2];
    float wrist_[2] = {0, 0};
    float deepest_[2] = {0, 0};
};

} // namespace mmd::hands
