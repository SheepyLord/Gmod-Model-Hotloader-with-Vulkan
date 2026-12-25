#pragma once
// Physical fingers: building a character's hands from its PMX and carrier (hand_model.cpp); the solver is core.hpp.
#include "core.hpp"
#include "../runtime.hpp"
#include "../rig.hpp"
#include <memory>

namespace mmd::hands {
// Builds both hands from the model and its carrier's bone choice. Never throws for a hand it cannot
// build: that hand's `problem` says why.
std::shared_ptr<const HandModel> buildHandModel(const Model&, const Rig&);
// Per PMX bone: 1 when the hair and clothing physics move it (directly or through a parent), soft body parts excepted.
std::vector<uint8_t> physicsMovedBones(const Model&);
// Where a finger's segment goes as its joint flexes, from the hand's own three directions at rest: where the palm faces, the
// thumb's side, along the hand. The fingers close on the palm. The thumb's base (link 0) comes before the palm and across it; its
// two other joints bend across the hand, towards the index finger, for that is where the thumb's pad faces, not to the palm:
// measured on 881 thumbs of imported characters. (anatomy_model.lua A.FINGER_TOWARDS and A.THUMB_TOWARDS hold the same numbers.)
inline btVector3 flexesTowards(int finger, int link, const btVector3& palm, const btVector3& radial, const btVector3& along) {
    if (finger != 0) return palm;
    return link == 0 ? palm * .6f - radial * .8f : palm * .05f - radial * .98f + along * .18f;
}
}
