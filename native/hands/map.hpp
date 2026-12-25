#pragma once
// Physical fingers: the drawn world a ragdoll's finger chains collide with, read from a Source map (VBSP 19-21).
// Plain C++20: no engine call, no Lua, no file access; the caller supplies the bytes (map.cpp says what is read).
// Units are Source units (inches) on Source's world axes, exactly as stored in the map.
#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <span>
#include <stdexcept>
#include <stop_token>
#include <string>
#include <vector>

namespace mmd::hands {
inline constexpr std::size_t kMapHeaderBytes = 1036;            // the VBSP header and lump directory
inline constexpr std::size_t kMaxMapBytes = 256 * 1024 * 1024;  // collision data stored, and expanded, each
inline constexpr std::size_t kMaxMapTriangles = 4000000;        // brush faces and displacements together
inline constexpr float kMapCoordinateLimit = 131072;            // every corner lies within +/- this
inline constexpr std::uint8_t kMapBrushFace = 0, kMapDisplacement = 1; // MapGeometry::kinds

struct MapStaticProp {
  std::string model;   // "models/....mdl" as stored (forward slashes, no "..", ":" or "\")
  float origin[3]{};
  float angles[3]{};   // pitch, yaw, roll degrees
  float scale = 1;     // the uniform scale of sprp version 11; 1 in the versions without one
  unsigned solid = 0;  // as stored: 0 not solid, 2 bounding box, 6 VPhysics; every prop is returned
  int skin = 0;        // as stored (every supported version, 4-11, has it)
};
struct MapGeometry {
  // a, b, c corners. A brush face is wound counter-clockwise seen from outside the solid: (b-a)x(c-a) points out
  // of the brush along its plane normal. A displacement triangle is wound with its face's normal side. Brush faces
  // come first, brush by brush in brush-lump order, then displacements in dispinfo order.
  std::vector<std::array<float, 9>> triangles;
  std::vector<std::uint8_t> kinds;  // per triangle: kMapBrushFace (0) or kMapDisplacement (1)
  std::vector<MapStaticProp> props; // static props in game-lump order
  unsigned brushes = 0;         // solid world brushes turned into faces
  unsigned skippedBrushes = 0;  // solid world brushes that could not become a hull (the glass reader skips the same
                                // ones) or whose faces are all under 1e-4 square units
  unsigned displacements = 0;   // solid world displacements read (holes and all)
};
struct MapError : std::runtime_error { using std::runtime_error::runtime_error; };

// Must fill all of out or throw; whatever it throws reaches collectMap's caller unchanged.
using MapReadAt = std::function<void(std::size_t offset, std::span<std::uint8_t> out)>;
// Copies only the ranges readMap needs from a map of fileSize bytes (the header, the collision lumps and the
// static-prop game lump's payloads) into an ordinary VBSP image, at most 256 MiB beyond its header. Each range is
// checked against the file and the budgets before it is read; a bad or unsupported file throws MapError.
std::vector<std::uint8_t> collectMap(std::size_t fileSize, const MapReadAt& readAt);
// Reads a whole map or collectMap's image. A bad or unsupported file throws MapError; a brush that cannot become a
// hull is skipped and counted. A stop request throws MapError between bounded units of work (a lump, a tree node,
// a brush, a displacement, a static-prop entry; one LZMA lump decodes in a single call).
MapGeometry readMap(std::span<const std::uint8_t> bytes, std::stop_token stop = {});
}
