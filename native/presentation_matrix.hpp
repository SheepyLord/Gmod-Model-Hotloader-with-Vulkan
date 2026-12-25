#pragma once
#include <LinearMath/btTransform.h>
#include <cmath>
#include <cstring>
#include <stdexcept>

namespace mmd {
struct SourceBoneMatrix { float m[3][4]; };
struct LuaBoneMatrix { float m[4][4]; };

inline void copyBoneMatrix(const SourceBoneMatrix& source, LuaBoneMatrix& lua) {
    std::memcpy(lua.m, source.m, sizeof(source.m));
    lua.m[3][0] = lua.m[3][1] = lua.m[3][2] = 0;
    lua.m[3][3] = 1;
}

// A bone matrix as the presentation reads it (ADR 0286, ADR 0376): its rotation and position, and the length of
// each column, the scale ManipulateBoneScale sets along the bone's own axes. Both Source's bone-to-world matrix and
// GLua's VMatrix store these three rows in the same order.
// - A column of length 0 (a part scaled to nothing) takes its direction from the other two; with two or three gone
//   the rotation is `fallback` (else the identity).
// - A mirrored basis (a negative scale) is read as the rotation nearest `fallback` with the magnitudes: mirroring
//   is not carried.
// A basis with neither keeps exactly the rotation the presentation always read.
struct PresentationBone { btTransform transform; btVector3 scale{1, 1, 1}; };
inline PresentationBone presentationBone(const float m[][4], const btQuaternion* fallback = nullptr) {
    constexpr float Collapsed = 1e-6f;
    btVector3 axes[3];
    float length[3];
    int gone = -1, collapsed = 0;
    for (int c = 0; c < 3; ++c) {
        axes[c] = btVector3(m[0][c], m[1][c], m[2][c]);
        length[c] = axes[c].length();
        if (!std::isfinite(length[c]))
            throw std::runtime_error("Invalid presentation matrix");
        if (length[c] < Collapsed) { ++collapsed; gone = c; }
        else axes[c] /= length[c];
    }
    btVector3 origin(m[0][3], m[1][3], m[2][3]);
    if (!std::isfinite(origin.x()) || !std::isfinite(origin.y()) || !std::isfinite(origin.z()))
        throw std::runtime_error("Invalid presentation position");
    btVector3 scale(length[0], length[1], length[2]);
    btQuaternion rotation = fallback ? *fallback : btQuaternion::getIdentity();
    auto basisOf = [&](const btVector3& x, const btVector3& y, const btVector3& z) {
        return btMatrix3x3(x.x(), y.x(), z.x(), x.y(), y.y(), z.y(), x.z(), y.z(), z.z());
    };
    if (collapsed == 1) {
        // The two that remain, made orthonormal; the third completes a right-handed frame.
        const int a = (gone + 1) % 3, b = (gone + 2) % 3;
        btVector3 y = axes[b] - axes[a] * axes[a].dot(axes[b]);
        if (y.length2() < 1e-12f) collapsed = 2;
        else { axes[b] = y.normalized(); axes[gone] = axes[a].cross(axes[b]); }
    }
    if (collapsed >= 2) return {btTransform(rotation.normalized(), origin), scale};
    btMatrix3x3 basis = basisOf(axes[0], axes[1], axes[2]);
    if (basis.determinant() < 0) {
        // Flipping any one axis gives a rotation; keep the one nearest the fallback (else the first).
        float best = -1;
        for (int k = 0; k < 3; ++k) {
            btVector3 flipped[3] = {axes[0], axes[1], axes[2]};
            flipped[k] = -flipped[k];
            btQuaternion q;
            basisOf(flipped[0], flipped[1], flipped[2]).getRotation(q);
            const float closeness = fallback ? std::fabs(q.normalized().dot(fallback->normalized())) : float(k == 0);
            if (closeness > best) { best = closeness; rotation = q; }
        }
        return {btTransform(rotation.normalized(), origin), scale};
    }
    basis.getRotation(rotation);
    return {btTransform(rotation.normalized(), origin), scale};
}
// The rotation and position alone.
inline btTransform presentationTransform(const float m[][4]) { return presentationBone(m).transform; }
// Whether a scale differs from 1 on any axis (a bone the presentation scales).
inline bool scaledBone(const btVector3& s) {
    return std::fabs(s.x() - 1) > 1e-5f || std::fabs(s.y() - 1) > 1e-5f || std::fabs(s.z() - 1) > 1e-5f;
}
}
