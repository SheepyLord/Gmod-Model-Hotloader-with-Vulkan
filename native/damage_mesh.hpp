// Standalone bullet holes. Clip a face once in the coordinate system of the shot.
// Retain the surviving triangles as weights on the original corners so animation,
// morphs and physics move the tear with the cloth, even with repeated or missing UVs.
#pragma once
#include <array>
#include <cstdint>
#include <cstddef>
#include <map>
#include <memory>
#include <span>
#include <vector>

namespace mmd::damage::mesh {

struct Point { float b, c; }; // weights (1-b-c, b, c)
struct Piece {
    std::array<Point, 3> corners;
    uint8_t shade = 0; // 0 original material, 1..7 darker toward the opening
};
struct Axis { float x, y, along; };
struct Projected {
    uint32_t triangle; // global, in the model's original index order
    std::array<Axis, 3> corners;
};
struct Brush {
    struct Edge { float x, y, radius; };
    std::vector<Edge> ring;
    float start = 0, end = 0, reach = 0, core = 0;
    struct Band { float width; uint8_t shade; };
    std::array<Band,4> rim{}; // narrowest to widest
    void setRim(float fringe,float darkness);
};

// The client stores this with the shot. Replaying the newest hits must use the
// original pose, even after the limit or a client setting changes.
struct Stroke {
    std::shared_ptr<const Brush> brush;
    std::vector<Projected> faces;
};
struct Face {
    bool open = false;
    std::vector<Piece> pieces;
    std::shared_ptr<const struct Contours> contours;
};
struct Layer {
    std::map<uint32_t, Face> faces;
    size_t pieces = 0, edges = 0;
    size_t bytes() const;
};
// Compact, immutable lists. The render thread never reads the editable faces.
struct Geometry {
    struct Triangle { uint32_t id; std::array<Point, 3> corners; };
    std::array<std::vector<Triangle>, 8> cloth;
    std::vector<uint32_t> affected, open, vertices;
    Geometry(const Layer&,std::span<const unsigned> indices,uint32_t first,std::span<const uint8_t> lining);
};
// Bound both retained data and the work spent on an overlapping burst. A face
// beyond a limit keeps its previous cut, never a partial triangulation.
struct Budget {
    static constexpr size_t MaxFaces = 65536, MaxPieces = 196608, MaxPerFace = 4096;
    size_t faces = 0, pieces = 0, edges = 0, work = 0;
    bool full = false;
};
std::vector<uint8_t> cut(Layer&, const Stroke&, Budget&);

} // namespace mmd::damage::mesh
