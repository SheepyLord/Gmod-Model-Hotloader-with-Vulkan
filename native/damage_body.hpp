// What a hole in a character's clothing opens onto (GitHub issue 41 of the RTX package; its ADR 0464). Many characters
// made for games have no body under their clothes: the clothing is the body. A hole there would look into an empty shell,
// or right through the character. The triangles this finds hollow get a layer of the character's own skin just beneath
// the hole (damage.hpp DrawState, renderer.cpp), and a shot's cut ends where the body begins.
#pragma once
#include "runtime.hpp"
#include <array>
#include <cstdint>
#include <span>
#include <vector>

namespace mmd::damage {
struct Surface;

// What lies behind the outside of a triangle while the character stands at rest.
enum class Beneath : uint8_t {
    Unknown = 0,
    Body = 1,     // another surface that faces it: skin, a shirt under a coat, the leg under a skirt
    Hollow = 2,   // nothing until the inside of the body's other side: this clothing is the body
    Shell = 3,    // the same in something that is no body and has nothing behind it: a bag at the side, a horn
    Open = 4,     // nothing at all: a ribbon, a skirt over the air
    Worn = 5,     // out of something and onto another layer: a hood on the back, a flap of two sheets, a padded coat. A shot goes
                  // through both its sides, and the hole shows that layer
    Inside = 6,   // a lining, a cape's inside: its back is turned to the outside, away from the body
};

// A model at rest, as far as that question goes. It reads the vertices and their indices where they are, so what holds them
// (the model) outlives it. Its triangles lie in a tree of their own, eight to a leaf: a hole asks for a hundred of them.
class BodyShape {
public:
    // Distances are in a person's units: 70 of them make the character's height, so about an inch on an ordinary person.
    static constexpr float Lining = 1.f;      // cloth and its own inside, or a layer printed on it, lie closer than this
    static constexpr float Padding = 2.5f;    // and those of a padded coat closer than this
    static constexpr float Through = 26.f;    // a body is no thicker than this; a tent or a wide skirt is
    static constexpr float Same = .1f;        // two layers no further apart are in one place
    using Segment = std::array<btVector3, 2>;
    BodyShape() = default;
    // positions and normals: the first vertex's, the next one stride bytes on. swinging: per triangle, 1 where the hair and
    // clothing physics moves it, which is no body (empty: none). core: the line of the body's bones (empty: unknown, and
    // everything closed is taken for the body).
    BodyShape(const btVector3* positions, const btVector3* normals, size_t stride, size_t count, std::span<const unsigned> indices,
              std::vector<uint8_t> swinging, std::vector<Segment> core);
    // Of the parts visible in `now`, by its drawn triangles. Layers of one place are cut together: a tearable one there does
    // not count as something beneath.
    Beneath beneath(const Surface& now, uint32_t triangle) const;
    // Model units to one of a person's; 0 for no shape.
    float unit() const { return inch; }
    bool swings(uint32_t triangle) const { return triangle < loose.size() && loose[triangle]; }
    // The way a triangle's outside faces, by its corners' order; not of unit length.
    btVector3 outward(uint32_t triangle) const;
    btVector3 centre(uint32_t triangle) const;
    // Which way the corners of a triangle turn when its outside is seen: 1 or -1, for the whole model.
    float facing() const { return front; }

private:
    struct Node { float lo[3] = {}, hi[3] = {}; uint32_t first = 0, count = 0; };   // a leaf's triangles in order; else its two children from first on
    const char* place = nullptr;
    const char* direction = nullptr;
    size_t step = 0, vertices = 0;
    std::span<const unsigned> corners;
    std::vector<uint8_t> loose;
    std::vector<Segment> bones;
    std::vector<uint32_t> order;
    std::vector<Node> nodes;
    float inch = 0, front = 1;
    const btVector3& at(unsigned vertex) const { return *reinterpret_cast<const btVector3*>(place + size_t(vertex) * step); }
    const btVector3& normal(unsigned vertex) const { return *reinterpret_cast<const btVector3*>(direction + size_t(vertex) * step); }
    Beneath look(const Surface&, uint32_t triangle, const btVector3& from, const btVector3& inward) const;
    bool holdsBody(const btVector3& from, const btVector3& to) const;
    float middleOf(const btVector3& from, const btVector3& along, float length) const;
    btVector3 toBody(const btVector3& from) const;
};

// The vertices of a model that lie in one place at rest and look different ways there: at a crease, a hem, where two parts
// meet. What is moved along its normals comes apart there unless all of a place go one way.
class Seams {
public:
    Seams() = default;
    Seams(const btVector3* positions, const btVector3* normals, size_t stride, size_t count);
    // Those that share a vertex's place and look the same half of the way round, itself among them; empty where all agree.
    std::span<const uint32_t> of(unsigned vertex) const {
        return size_t(vertex) + 1 < first.size() ? std::span<const uint32_t>(fellows).subspan(first[vertex], first[vertex + 1] - first[vertex]) : std::span<const uint32_t>{};
    }
private:
    std::vector<uint32_t> first, fellows;   // per vertex, where its fellows begin
};

// The line of a model's body: from hip to head, along the arms to the fingers and along the legs to the toes, between the
// bones an MMD skeleton names for them. Empty for a model without a spine and legs by those names.
std::vector<BodyShape::Segment> bodyLine(const Model&);
}
