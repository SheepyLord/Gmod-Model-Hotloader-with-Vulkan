// Physical fingers: the map reader (native/hands/map.cpp) and the triangle BVH (native/hands/bvh.cpp).
// Synthetic maps only, generated here by a builder adapted from glass/native/tests/fixture.h; no game file is read.
// A plain main(): every failed check is printed, and the exit code is 0 only when all of them pass.
#include "hands/bvh.hpp"
#include "hands/map.hpp"
#include "hands/system.hpp"
#include "jobs.hpp"
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <limits>
#include <numbers>
#include <span>
#include <stdexcept>
#include <stop_token>
#include <string>
#include <thread>
#include <utility>
#include <vector>
// system.hpp brings windows.h, which takes these words.
#undef near
#undef far
#undef small

using namespace mmd::hands;

namespace {
int failures = 0;
long long checks = 0;
void report(bool ok, const char* what, const char* file, int line) {
  ++checks;
  if (ok) return;
  ++failures;
  std::printf("FAIL %s:%d: %s\n", file, line, what);
  std::fflush(stdout);
}
#define CHECK(...) report(static_cast<bool>(__VA_ARGS__), #__VA_ARGS__, __FILE__, __LINE__)

using Buffer = std::vector<std::uint8_t>;
using F3 = std::array<float, 3>;
using Triangle = std::array<float, 9>;
constexpr std::uint32_t MiB = 1024 * 1024;
constexpr std::uint32_t kLzmaMagic = 0x414d5a4c;
double msSince(std::chrono::steady_clock::time_point t) {
  return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t).count();
}
std::uint32_t n32(std::size_t v) { return static_cast<std::uint32_t>(v); }

// Raw LZMA1 (lc=3, lp=0, pb=2, 64 KiB dictionary, end marker) from Python's lzma encoder (FORMAT_RAW, FILTER_LZMA1)
// of: the room's version-1 world leaf (32 bytes, every field zero but numleafbrushes = 9 at offset 26); the room's
// sprp v11 payload (428 bytes, fixture::sprpPayload of room()'s models and props); and a 20-byte game-lump directory
// with one v11 sprp entry naming 428 bytes at absolute offset 16384.
const std::vector<std::uint8_t> kPackedLeaf{0x00, 0x00, 0x6e, 0x0c, 0x51, 0x54, 0x25, 0xef,
                                            0xce, 0xff, 0xff, 0xfd, 0xf0, 0x10, 0x00};
const std::vector<std::uint8_t> kPackedProps{
  0x00, 0x01, 0x00, 0x38, 0xa6, 0xac, 0x2e, 0x05, 0xb2, 0xb2, 0xc8, 0x85, 0xb1, 0xef, 0x28, 0xfb, 0xd1, 0x7d, 0x60,
  0xbe, 0x64, 0x1e, 0x7a, 0x5e, 0xb2, 0x69, 0x7c, 0xfd, 0xbf, 0xcb, 0x28, 0xdd, 0xff, 0xa5, 0x07, 0x82, 0x2d, 0x4a,
  0xf3, 0xae, 0xf2, 0x4c, 0xa2, 0x1f, 0x8f, 0x42, 0x30, 0xd4, 0x08, 0x5b, 0xf5, 0x02, 0x85, 0x24, 0xef, 0x38, 0xc1,
  0x57, 0x2f, 0xef, 0x3f, 0x62, 0x3d, 0x9a, 0x3c, 0x71, 0xad, 0x12, 0x44, 0xd6, 0x13, 0x18, 0x98, 0xf6, 0x7b, 0x0e,
  0x7f, 0x5b, 0x62, 0x28, 0xaf, 0xc8, 0xb8, 0xae, 0xb1, 0x95, 0x07, 0xcd, 0xff, 0xfe, 0xd7, 0x78, 0x00};
const std::vector<std::uint8_t> kPackedGameDirectory{0x00, 0x00, 0x80, 0x3c, 0x8a, 0xb6, 0x73, 0xab, 0x62, 0xc7,
                                                     0x07, 0x16, 0x3d, 0x5a, 0xfc, 0x31, 0x67, 0x1d, 0xbd, 0xd8,
                                                     0x8e, 0xef, 0xff, 0xff, 0x2e, 0x50, 0x00, 0x00};

// ---------------------------------------------------------------------------------------------------------------
// Synthetic BSPs (adapted from glass/native/tests/fixture.h)
namespace fixture {
void u32(Buffer& b, std::size_t at, std::uint32_t v) {
  if (b.size() < at + 4) b.resize(at + 4);
  for (unsigned i = 0; i < 4; ++i) b[at + i] = static_cast<std::uint8_t>(v >> (8 * i));
}
void u16(Buffer& b, std::size_t at, unsigned v) {
  if (b.size() < at + 2) b.resize(at + 2);
  b[at] = static_cast<std::uint8_t>(v);
  b[at + 1] = static_cast<std::uint8_t>(v >> 8);
}
void f32(Buffer& b, std::size_t at, float v) { u32(b, at, std::bit_cast<std::uint32_t>(v)); }
void vec(Buffer& b, std::size_t at, F3 v) {
  f32(b, at, v[0]);
  f32(b, at + 4, v[1]);
  f32(b, at + 8, v[2]);
}
std::uint32_t readU32(const Buffer& b, std::size_t at) {
  return std::uint32_t(b.at(at)) | (std::uint32_t(b.at(at + 1)) << 8) | (std::uint32_t(b.at(at + 2)) << 16) |
    (std::uint32_t(b.at(at + 3)) << 24);
}
// collectMap over a whole file in memory; a read outside the file is a test failure, not a MapError.
Buffer compact(const Buffer& file) {
  return collectMap(file.size(), [&](std::size_t at, std::span<std::uint8_t> out) {
    if (at > file.size() || out.size() > file.size() - at) throw std::logic_error("fixture read outside BSP");
    std::copy_n(file.data() + at, out.size(), out.data());
  });
}

struct Plane {
  F3 n;
  float d;
};
struct Brush {
  std::vector<Plane> planes;
  std::uint32_t contents = 1;
};
Brush box(F3 lo, F3 hi, std::uint32_t contents = 1) {
  return {{{{1, 0, 0}, hi[0]}, {{-1, 0, 0}, -lo[0]}, {{0, 1, 0}, hi[1]}, {{0, -1, 0}, -lo[1]}, {{0, 0, 1}, hi[2]},
           {{0, 0, -1}, -lo[2]}},
          contents};
}
// x from 300 to 400, y from -100 to 100, above z0; its slope rises 75 units from x=300 to x=400. The x=300 side
// meets the slope and the bottom in one edge, so it makes no face: 5 faces, 8 triangles, volume 750,000.
Brush wedge(float z0) {
  return {{{{1, 0, 0}, 400}, {{-1, 0, 0}, -300}, {{0, 1, 0}, 100}, {{0, -1, 0}, 100}, {{0, 0, -1}, -z0},
           {{-.6f, 0, .8f}, -180 + .8f * z0}},
          1};
}
// An upright prism of `sides` faces around (cx, cy), apothem r, from z0 to z1.
Brush prism(float cx, float cy, float r, unsigned sides, float z0, float z1) {
  Brush b;
  for (unsigned k = 0; k < sides; ++k) {
    const double a = 2 * std::numbers::pi * k / sides;
    const float nx = static_cast<float>(std::cos(a)), ny = static_cast<float>(std::sin(a));
    b.planes.push_back({{nx, ny, 0}, static_cast<float>(r + double(nx) * cx + double(ny) * cy)});
  }
  b.planes.push_back({{0, 0, 1}, z1});
  b.planes.push_back({{0, 0, -1}, -z0});
  return b;
}
// A cube of half-size h around c, turned by pitch then yaw: none of its planes is axial.
Brush turnedCube(F3 c, float h, double yawDegrees, double pitchDegrees) {
  const double yaw = yawDegrees * std::numbers::pi / 180, pitch = pitchDegrees * std::numbers::pi / 180;
  Brush b;
  for (int axis = 0; axis < 3; ++axis)
    for (const double sign : {1.0, -1.0}) {
      double v[3]{};
      v[axis] = sign;
      const double x1 = v[0] * std::cos(pitch) + v[2] * std::sin(pitch), z1 = -v[0] * std::sin(pitch) + v[2] * std::cos(pitch);
      const double x2 = x1 * std::cos(yaw) - v[1] * std::sin(yaw), y2 = x1 * std::sin(yaw) + v[1] * std::cos(yaw);
      const F3 n{static_cast<float>(x2), static_cast<float>(y2), static_cast<float>(z1)};
      b.planes.push_back({n, static_cast<float>(double(n[0]) * c[0] + double(n[1]) * c[1] + double(n[2]) * c[2] + h)});
    }
  return b;
}
struct Disp {
  std::array<F3, 4> corners{{{200, 200, 1}, {240, 200, 1}, {240, 240, 1}, {200, 240, 1}}}; // the face's vertex order
  F3 start{200, 200, 1};
  F3 normal{0, 0, 1}; // the face's plane
  float distance = 1;
  std::uint8_t side = 0; // 1: the face lies on its plane's back
  unsigned power = 2;
  std::uint32_t contents = 1;
  unsigned copies = 1;               // dispinfo records naming this face and its vertex and tag ranges
  std::vector<std::uint16_t> tags; // per triangle; the rest are SURFACE (1)
};
struct Prop {
  unsigned model;
  F3 origin, angles;
  std::uint8_t solid;
  std::int32_t skin;
  float scale;
};
std::size_t propStride(unsigned version) {
  static constexpr unsigned strides[]{56, 60, 64, 68, 68, 72, 76, 80}; // versions 4-11
  return strides[version - 4];
}
Buffer sprpPayload(const std::vector<std::string>& models, const std::vector<Prop>& props, unsigned version) {
  const auto stride = propStride(version);
  Buffer p(4 + models.size() * 128);
  u32(p, 0, n32(models.size()));
  for (std::size_t m = 0; m < models.size(); ++m) std::memcpy(p.data() + 4 + m * 128, models[m].data(), models[m].size());
  std::size_t cursor = p.size();
  u32(p, cursor, 0); // leaves
  u32(p, cursor + 4, n32(props.size()));
  cursor += 8;
  p.resize(cursor + props.size() * stride);
  for (std::size_t i = 0; i < props.size(); ++i) {
    const auto at = cursor + i * stride;
    const auto& prop = props[i];
    vec(p, at, prop.origin);
    vec(p, at + 12, prop.angles);
    u16(p, at + 24, prop.model);
    p[at + 30] = prop.solid;
    u32(p, at + 32, std::bit_cast<std::uint32_t>(prop.skin));
    if (version == 11) f32(p, at + 76, prop.scale);
  }
  return p;
}
struct Spec {
  unsigned version = 20;
  bool swapped = false; // Left 4 Dead 2's directory order (version 21)
  std::vector<Brush> brushes;
  std::vector<Disp> displacements;
  std::vector<std::string> models;
  std::vector<Prop> props;
  unsigned propVersion = 11;
};
// The lumps in index order after the header; the game lump's first sprp entry gets its absolute offset if asked.
Buffer assembleLayout(std::array<Buffer, 64> l, unsigned version, bool swapped, bool patchProps) {
  Buffer file(1036);
  u32(file, 0, 0x50534256);
  u32(file, 4, version);
  for (unsigned i = 0; i < 64; ++i) {
    const std::size_t at = 8 + std::size_t(i) * 16;
    const auto offset = n32(file.size());
    u32(file, at + (swapped ? 4 : 0), offset);
    u32(file, at + (swapped ? 8 : 4), n32(l[i].size()));
    u32(file, at + (swapped ? 0 : 8), i == 10 && version != 19 ? 1 : 0);
    if (i == 35 && patchProps && l[35].size() >= 20) u32(l[35], 12, offset + 20);
    file.insert(file.end(), l[i].begin(), l[i].end());
  }
  return file;
}
Buffer assemble(const std::array<Buffer, 64>& l) { return assembleLayout(l, 20, false, false); }
Buffer build(const Spec& s) {
  std::array<Buffer, 64> l;
  for (const auto& brush : s.brushes) {
    const auto index = l[18].size() / 12, first = l[19].size() / 8;
    u32(l[18], index * 12, n32(first));
    u32(l[18], index * 12 + 4, n32(brush.planes.size()));
    u32(l[18], index * 12 + 8, brush.contents);
    for (const auto& p : brush.planes) {
      const auto n = l[1].size() / 20;
      vec(l[1], n * 20, p.n);
      f32(l[1], n * 20 + 12, p.d);
      u32(l[1], n * 20 + 16, 0);
      const auto side = l[19].size();
      l[19].resize(side + 8);
      u16(l[19], side, n32(n));
    }
    u16(l[17], l[17].size(), n32(index));
  }
  // One world leaf holds every brush; the world model's head node is that leaf and its faces are the displacements'.
  l[10].resize(s.version == 19 ? 56 : 32);
  u16(l[10], 26, n32(s.brushes.size()));
  l[14].resize(48);
  u32(l[14], 36, 0xffffffffu);
  u32(l[14], 44, n32(s.displacements.size()));
  std::uint32_t vertexStart = 0, triStart = 0;
  for (std::size_t k = 0; k < s.displacements.size(); ++k) {
    const auto& d = s.displacements[k];
    const auto plane = l[1].size() / 20;
    vec(l[1], plane * 20, d.normal);
    f32(l[1], plane * 20 + 12, d.distance);
    u32(l[1], plane * 20 + 16, 0);
    const auto face = k * 56;
    l[7].resize(face + 56);
    u16(l[7], face, n32(plane));
    l[7][face + 2] = d.side;
    u32(l[7], face + 4, n32(k * 4));
    u16(l[7], face + 8, 4);
    u16(l[7], face + 12, n32(k));
    for (unsigned i = 0; i < 4; ++i) {
      const auto e = k * 4 + i;
      vec(l[3], e * 12, d.corners[i]);
      u16(l[12], e * 4, n32(e));
      u16(l[12], e * 4 + 2, n32(k * 4 + (i + 1) % 4));
      u32(l[13], e * 4, n32(e));
    }
    const unsigned side = (1u << d.power) + 1, vertices = side * side, tris = (side - 1) * (side - 1) * 2;
    for (unsigned copy = 0; copy < d.copies; ++copy) {
      const auto at = l[26].size();
      l[26].resize(at + 176);
      vec(l[26], at, d.start);
      u32(l[26], at + 12, vertexStart);
      u32(l[26], at + 16, triStart);
      u32(l[26], at + 20, d.power);
      u32(l[26], at + 32, d.contents);
      u16(l[26], at + 36, n32(k));
    }
    // Every grid point is lifted along +z by a quarter unit per column: the surface rises towards corner 3.
    for (unsigned i = 0; i < vertices; ++i) {
      const auto at = (std::size_t(vertexStart) + i) * 20;
      vec(l[33], at, {0, 0, 1});
      f32(l[33], at + 12, float(i % side) * .25f);
      u32(l[33], at + 16, 0);
    }
    for (unsigned t = 0; t < tris; ++t) u16(l[48], (std::size_t(triStart) + t) * 2, t < d.tags.size() ? d.tags[t] : 1u);
    vertexStart += vertices;
    triStart += tris;
  }
  if (!s.models.empty() || !s.props.empty()) {
    const auto payload = sprpPayload(s.models, s.props, s.propVersion);
    l[35].resize(20);
    u32(l[35], 0, 1);
    u32(l[35], 4, 0x73707270);
    u16(l[35], 8, 0);
    u16(l[35], 10, s.propVersion);
    u32(l[35], 16, n32(payload.size()));
    l[35].insert(l[35].end(), payload.begin(), payload.end());
  }
  l[0] = {'{', '}', '\n'}; // entity bytes make the version-21 directory order unambiguous
  return assembleLayout(l, s.version, s.swapped, true);
}
// Nine brushes, seven of them solid: the floor, four walls, a wedge and an octagonal prism (96 triangles); a player
// clip and a water volume that are not solid. One power-2 displacement (32 triangles), two static props.
Spec room(unsigned version = 20, bool swapped = false) {
  Spec s;
  s.version = version;
  s.swapped = swapped;
  s.brushes = {box({-1024, -1024, -64}, {1024, 1024, 0}),
               box({-1056, -1056, 0}, {-1024, 1056, 512}),
               box({1024, -1056, 0}, {1056, 1056, 512}),
               box({-1024, -1056, 0}, {1024, -1024, 512}),
               box({-1024, 1024, 0}, {1024, 1056, 512}),
               box({-512, -512, 0}, {-500, -500, 10}, 0x10000), // player clip: not in MASK_SOLID_BRUSHONLY
               box({-256, -256, 0}, {-128, -128, 160}, 0x20),   // water: fingers pass through it
               wedge(16),
               prism(-500, 500, 64, 8, 16, 144)};
  s.displacements = {Disp{}};
  s.models = {"models/fixture/block.mdl", "models/fixture/plant.mdl"};
  s.props = {{0, {0, 500, 32}, {0, 30, 0}, 6, 2, 1.5f}, {1, {-100, 250.5f, 8}, {-10, 270, 5}, 0, 0, 1}};
  return s;
}
constexpr unsigned kRoomBrushTriangles = 12 + 4 * 12 + 8 + 28, kRoomDisplacementTriangles = 32;
// Every directory layout the reader takes: versions 19-21, and Left 4 Dead 2's order of version 21.
constexpr std::pair<unsigned, bool> kLayouts[]{{19, false}, {20, false}, {21, false}, {21, true}};
std::uint32_t negative(std::uint32_t leaf) { return 0xffffffffu - leaf; } // a child or head node naming leaf `leaf`
// glass R19: one solid brush of the given planes, referenced `refs` times by each of `leaves` world leaves that share
// one range of the leaf-brush lump, reached through a chain of nodes.
std::array<Buffer, 64> sharedLeaves(unsigned leaves, unsigned refs, const std::vector<Plane>& planes) {
  std::array<Buffer, 64> l;
  for (std::size_t i = 0; i < planes.size(); ++i) {
    vec(l[1], i * 20, planes[i].n);
    f32(l[1], i * 20 + 12, planes[i].d);
    u32(l[1], i * 20 + 16, 0);
    l[19].resize((i + 1) * 8);
    u16(l[19], i * 8, n32(i));
  }
  u32(l[18], 0, 0);
  u32(l[18], 4, n32(planes.size()));
  u32(l[18], 8, 1);
  l[17].resize(std::size_t(refs) * 2); // every reference names brush 0
  l[10].resize(std::size_t(leaves) * 32);
  for (unsigned i = 0; i < leaves; ++i) u16(l[10], std::size_t(i) * 32 + 26, refs);
  l[5].resize(std::size_t(leaves - 1) * 32);
  for (unsigned j = 0; j + 1 < leaves; ++j) {
    u32(l[5], std::size_t(j) * 32 + 4, j + 2 < leaves ? j + 1 : negative(leaves - 1));
    u32(l[5], std::size_t(j) * 32 + 8, negative(j));
  }
  l[14].resize(48);
  u32(l[14], 36, leaves > 1 ? 0 : negative(0));
  return l;
}
std::vector<Plane> boxPlanes() {
  return {{{1, 0, 0}, 64}, {{-1, 0, 0}, 64}, {{0, 1, 0}, 64}, {{0, -1, 0}, 64}, {{0, 0, 1}, 0}, {{0, 0, -1}, 64}};
}
// A 62-sided prism with caps: 64 sides, 124 points, 244 triangles.
std::vector<Plane> heavyPlanes() {
  std::vector<Plane> p{{{0, 0, 1}, 64}, {{0, 0, -1}, 64}};
  for (unsigned i = 0; i < 62; ++i) {
    const double a = i * 2 * std::numbers::pi / 62;
    p.push_back({{static_cast<float>(std::cos(a)), static_cast<float>(std::sin(a)), 0}, 128});
  }
  return p;
}
// `count` brushes sharing one set of sides, all in one world leaf.
Buffer sharedBrushes(unsigned count, const std::vector<Plane>& planes) {
  auto l = sharedLeaves(1, count, planes);
  l[18].clear();
  for (unsigned b = 0; b < count; ++b) {
    u32(l[18], std::size_t(b) * 12, 0);
    u32(l[18], std::size_t(b) * 12 + 4, n32(planes.size()));
    u32(l[18], std::size_t(b) * 12 + 8, 1);
  }
  for (unsigned b = 0; b < count; ++b) u16(l[17], std::size_t(b) * 2, b);
  return assemble(l);
}
// glass R19: an LZMA header declaring `declared` bytes over sixteen undecodable bytes (the first byte of a range-coded
// stream must be zero), so the decoder fails after its buffer was allocated.
Buffer undecodable(std::uint32_t declared) {
  Buffer lump(17);
  u32(lump, 0, kLzmaMagic);
  u32(lump, 4, declared);
  u32(lump, 8, 16);
  lump[12] = 0x5d;
  u32(lump, 13, 65536);
  lump.resize(33, 0xff);
  return lump;
}
// glass R19: `slices` collision lumps (1, 3, 5, ...) all cover one zero region of `region` bytes; lump 48 is an
// undecodable LZMA lump declaring `declared` bytes. The reader charges lumps in index order.
Buffer collisionBudget(unsigned slices, std::uint32_t region, std::uint32_t declared) {
  static constexpr unsigned order[]{1, 3, 5, 7, 10, 12, 13, 14, 17, 18, 19, 26, 33, 35};
  Buffer file(1036 + std::size_t(region));
  u32(file, 0, 0x50534256);
  u32(file, 4, 20);
  for (unsigned i = 0; i < slices; ++i) {
    const auto at = 8 + std::size_t(order[i]) * 16;
    u32(file, at, 1036);
    u32(file, at + 4, region);
  }
  const auto at = n32(file.size());
  const auto lump = undecodable(declared);
  file.insert(file.end(), lump.begin(), lump.end());
  u32(file, 8 + 48 * 16, at);
  u32(file, 8 + 48 * 16 + 4, n32(lump.size()));
  return file;
}
// glass R19: a one-brush world whose six displacement lumps (unread: there is no displacement) cover one zero region
// of `region` bytes, and one compressed sprp entry declaring `declared` bytes.
Buffer propBudget(std::uint32_t region, std::uint32_t declared) {
  auto l = sharedLeaves(1, 1, boxPlanes());
  l[35].resize(20);
  u32(l[35], 0, 1);
  u32(l[35], 4, 0x73707270);
  u16(l[35], 8, 1);
  u16(l[35], 10, 11);
  auto file = assemble(l);
  const auto blob = n32(file.size());
  const auto lump = undecodable(declared);
  file.insert(file.end(), lump.begin(), lump.end());
  const auto directory = readU32(file, 8 + 35 * 16);
  u32(file, directory + 12, blob);
  u32(file, directory + 16, n32(lump.size()));
  const auto start = n32(file.size());
  file.resize(file.size() + region);
  for (const unsigned i : {3u, 7u, 12u, 13u, 33u, 48u}) {
    u32(file, 8 + std::size_t(i) * 16, start);
    u32(file, 8 + std::size_t(i) * 16 + 4, region);
  }
  return file;
}
// glass R19: `entries` game-lump directory entries that all name one sprp v4 payload of `records` solid props.
Buffer aliasedProps(unsigned entries, unsigned records) {
  auto l = sharedLeaves(1, 1, boxPlanes());
  Buffer payload(140 + std::size_t(records) * 56);
  u32(payload, 0, 1);
  const char model[] = "models/fixture/block.mdl";
  std::memcpy(payload.data() + 4, model, sizeof(model));
  u32(payload, 136, records);
  for (unsigned p = 0; p < records; ++p) payload[140 + std::size_t(p) * 56 + 30] = 6;
  l[35].resize(4 + std::size_t(entries) * 16);
  u32(l[35], 0, entries);
  for (unsigned e = 0; e < entries; ++e) {
    u32(l[35], 4 + std::size_t(e) * 16, 0x73707270);
    u16(l[35], 4 + std::size_t(e) * 16 + 6, 4);
    u32(l[35], 4 + std::size_t(e) * 16 + 12, n32(payload.size()));
  }
  const auto at = n32(l[35].size());
  l[35].insert(l[35].end(), payload.begin(), payload.end());
  auto file = assemble(l);
  const auto lump = readU32(file, 8 + 35 * 16);
  for (unsigned e = 0; e < entries; ++e) u32(file, lump + 4 + std::size_t(e) * 16 + 8, lump + at);
  return file;
}
// The room (version 20) with its world leaf moved into an LZMA lump at the end of the file.
Buffer packedLeafRoom() {
  auto file = build(room());
  Buffer lump(17);
  u32(lump, 0, kLzmaMagic);
  u32(lump, 4, 32);
  u32(lump, 8, n32(kPackedLeaf.size()));
  lump[12] = 0x5d;
  u32(lump, 13, 65536);
  lump.insert(lump.end(), kPackedLeaf.begin(), kPackedLeaf.end());
  const auto offset = n32(file.size());
  u32(file, 8 + 10 * 16, offset);
  u32(file, 12 + 10 * 16, n32(lump.size()));
  u32(file, 20 + 10 * 16, 32);
  file.insert(file.end(), lump.begin(), lump.end());
  return file;
}
// The room (version 20) with its sprp payload LZMA-compressed at the end of the file; the directory gives the packed
// or the original length (Source variants store either).
Buffer packedPropsRoom(bool originalLength) {
  auto file = build(room());
  const auto directory = readU32(file, 8 + 35 * 16), at = n32(file.size());
  Buffer compressed(17);
  u32(compressed, 0, kLzmaMagic);
  u32(compressed, 4, 428);
  u32(compressed, 8, n32(kPackedProps.size()));
  compressed[12] = 0x5d;
  u32(compressed, 13, 65536);
  compressed.insert(compressed.end(), kPackedProps.begin(), kPackedProps.end());
  file.insert(file.end(), compressed.begin(), compressed.end());
  u16(file, directory + 8, 1);
  u32(file, directory + 12, at);
  u32(file, directory + 16, originalLength ? 428 : n32(compressed.size()));
  return file;
}
// The room (version 20) with an LZMA-compressed game directory whose sprp entry names the payload at absolute offset
// 16384, past everything else.
Buffer packedDirectoryRoom() {
  auto file = build(room());
  const auto dir = readU32(file, 8 + 35 * 16), prop = readU32(file, dir + 12);
  const Buffer payload(file.begin() + prop, file.begin() + prop + 428);
  u32(file, dir, kLzmaMagic);
  u32(file, dir + 4, 20);
  u32(file, dir + 8, n32(kPackedGameDirectory.size()));
  file[dir + 12] = 0x5d;
  u32(file, dir + 13, 65536);
  std::copy(kPackedGameDirectory.begin(), kPackedGameDirectory.end(), file.begin() + dir + 17);
  u32(file, 12 + 35 * 16, n32(kPackedGameDirectory.size() + 17));
  u32(file, 20 + 35 * 16, 20);
  if (file.size() > 16384) throw std::logic_error("the room outgrew the compressed directory's payload offset");
  file.resize(16384);
  file.insert(file.end(), payload.begin(), payload.end());
  return file;
}
}

// ---------------------------------------------------------------------------------------------------------------
// Geometry helpers
struct D3 {
  double x = 0, y = 0, z = 0;
  D3 operator+(D3 b) const { return {x + b.x, y + b.y, z + b.z}; }
  D3 operator-(D3 b) const { return {x - b.x, y - b.y, z - b.z}; }
  D3 operator*(double s) const { return {x * s, y * s, z * s}; }
  double dot(D3 b) const { return x * b.x + y * b.y + z * b.z; }
  D3 cross(D3 b) const { return {y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x}; }
  double length() const { return std::sqrt(dot(*this)); }
};
D3 corner(const Triangle& t, int i) { return {t[3 * i], t[3 * i + 1], t[3 * i + 2]}; }
D3 twiceArea(const Triangle& t) { return (corner(t, 1) - corner(t, 0)).cross(corner(t, 2) - corner(t, 0)); }
D3 unitNormal(const Triangle& t) {
  const auto n = twiceArea(t);
  return n * (1 / n.length());
}
D3 centroid(const Triangle& t) { return (corner(t, 0) + corner(t, 1) + corner(t, 2)) * (1.0 / 3); }
bool insideBox(D3 p, F3 lo, F3 hi, double margin) {
  return p.x >= lo[0] - margin && p.x <= hi[0] + margin && p.y >= lo[1] - margin && p.y <= hi[1] + margin &&
    p.z >= lo[2] - margin && p.z <= hi[2] + margin;
}
bool sameProps(const std::vector<MapStaticProp>& a, const std::vector<MapStaticProp>& b) {
  if (a.size() != b.size()) return false;
  for (std::size_t i = 0; i < a.size(); ++i) {
    const auto& p = a[i];
    const auto& q = b[i];
    if (p.model != q.model || std::memcmp(p.origin, q.origin, sizeof p.origin) || std::memcmp(p.angles, q.angles, sizeof p.angles) ||
        p.scale != q.scale || p.solid != q.solid || p.skin != q.skin)
      return false;
  }
  return true;
}
bool sameGeometry(const MapGeometry& a, const MapGeometry& b) {
  return a.triangles.size() == b.triangles.size() &&
    (a.triangles.empty() || !std::memcmp(a.triangles.data(), b.triangles.data(), a.triangles.size() * sizeof(Triangle))) &&
    a.kinds == b.kinds && sameProps(a.props, b.props) && a.brushes == b.brushes && a.skippedBrushes == b.skippedBrushes &&
    a.displacements == b.displacements;
}
std::size_t countKind(const MapGeometry& m, std::uint8_t kind) {
  return static_cast<std::size_t>(std::count(m.kinds.begin(), m.kinds.end(), kind));
}
// The MapError a parse ends with, or "" when it succeeds; any other exception reaches the test runner.
std::string refusal(const Buffer& file, std::stop_token stop = {}) {
  try {
    (void)readMap(file, std::move(stop));
  } catch (const MapError& e) {
    return e.what();
  }
  return "";
}
template <class F> std::string refusalOf(F&& f) {
  try {
    f();
  } catch (const MapError& e) {
    return e.what();
  }
  return "";
}
// A brush's surface, oriented outwards and closed, holds its volume: the divergence theorem over its triangles.
double volumeOf(const std::vector<Triangle>& triangles, D3 centre) {
  double six = 0;
  for (const auto& t : triangles) six += (corner(t, 0) - centre).dot((corner(t, 1) - centre).cross(corner(t, 2) - centre));
  return six / 6;
}

// ---------------------------------------------------------------------------------------------------------------
// Map tests
void roomCountsAndKinds() {
  for (const auto& [version, swapped] : fixture::kLayouts) {
    const auto map = readMap(fixture::build(fixture::room(version, swapped)));
    CHECK(map.brushes == 7);
    CHECK(map.skippedBrushes == 0);
    CHECK(map.displacements == 1);
    CHECK(map.triangles.size() == fixture::kRoomBrushTriangles + fixture::kRoomDisplacementTriangles);
    CHECK(map.kinds.size() == map.triangles.size());
    CHECK(countKind(map, kMapBrushFace) == fixture::kRoomBrushTriangles);
    CHECK(countKind(map, kMapDisplacement) == fixture::kRoomDisplacementTriangles);
    // Brush faces first, then displacements.
    bool ordered = true;
    for (std::size_t i = 0; i < map.kinds.size(); ++i)
      ordered = ordered && map.kinds[i] == (i < fixture::kRoomBrushTriangles ? kMapBrushFace : kMapDisplacement);
    CHECK(ordered);
    CHECK(map.props.size() == 2);
    // Every corner is finite and inside the map's limits.
    bool bounded = true;
    for (const auto& t : map.triangles)
      for (const float v : t) bounded = bounded && std::isfinite(v) && std::abs(v) <= kMapCoordinateLimit;
    CHECK(bounded);
    // Seven closed, outward-wound solids: the triangles hold exactly the solids' volume and their vector areas cancel.
    std::vector<Triangle> brushTriangles(map.triangles.begin(), map.triangles.begin() + fixture::kRoomBrushTriangles);
    const double prism = 8 * 64.0 * 64.0 * std::tan(std::numbers::pi / 8) * 128;
    const double expected = 2048.0 * 2048 * 64 + 2 * 32.0 * 2112 * 512 + 2 * 2048.0 * 32 * 512 + 750000 + prism;
    CHECK(std::abs(volumeOf(brushTriangles, {}) - expected) < expected * 1e-6);
    D3 sum;
    for (const auto& t : brushTriangles) sum = sum + twiceArea(t);
    CHECK(sum.length() < 1e-3 * 2048 * 2048);
  }
}

// Four solids apart from each other (a box, the wedge, the octagonal prism and a turned cube), so each triangle
// belongs to the one solid whose bounds hold all its corners.
struct Part {
  const char* name;
  F3 lo, hi;  // bounds, a little generous for the turned solids
  D3 inside;  // a point strictly inside
  double volume;
  std::size_t triangles;
};
void brushFacesPointOutAndCover() {
  fixture::Spec s;
  s.brushes = {fixture::box({-300, -300, -50}, {-100, -150, 70}), fixture::wedge(16),
               fixture::prism(-500, 500, 64, 8, 16, 144), fixture::turnedCube({0, -600, 100}, 40, 30, 20)};
  const double octagon = 8 * 64.0 * 64.0 * std::tan(std::numbers::pi / 8);
  const Part parts[]{{"box", {-300, -300, -50}, {-100, -150, 70}, {-200, -225, 10}, 200.0 * 150 * 120, 12},
                     {"wedge", {300, -100, 16}, {400, 100, 91}, {1100.0 / 3, 0, 41}, 750000, 8},
                     {"prism", {-570, 430, 16}, {-430, 570, 144}, {-500, 500, 80}, octagon * 128, 28},
                     {"turned cube", {-70, -670, 30}, {70, -530, 170}, {0, -600, 100}, 80.0 * 80 * 80, 12}};
  const auto map = readMap(fixture::build(s));
  CHECK(map.brushes == 4);
  CHECK(map.skippedBrushes == 0);
  CHECK(map.displacements == 0);
  CHECK(map.triangles.size() == 12 + 8 + 28 + 12);
  CHECK(countKind(map, kMapBrushFace) == map.triangles.size());
  std::vector<Triangle> owned[4];
  bool unique = true, outwards = true;
  for (const auto& t : map.triangles) {
    int owner = -1, owners = 0;
    for (int p = 0; p < 4; ++p)
      if (insideBox(corner(t, 0), parts[p].lo, parts[p].hi, .01) && insideBox(corner(t, 1), parts[p].lo, parts[p].hi, .01) &&
          insideBox(corner(t, 2), parts[p].lo, parts[p].hi, .01)) {
        owner = p;
        ++owners;
      }
    unique = unique && owners == 1;
    if (owner < 0) continue;
    owned[owner].push_back(t);
    // The face's normal points away from its solid's inside.
    outwards = outwards && unitNormal(t).dot(centroid(t) - parts[owner].inside) > 1e-3;
  }
  CHECK(unique);
  CHECK(outwards);
  for (int p = 0; p < 4; ++p) {
    CHECK(owned[p].size() == parts[p].triangles);
    // Closed (the vector areas cancel) and outward-wound (the divergence theorem gives the solid's volume).
    D3 sum;
    double area = 0;
    for (const auto& t : owned[p]) {
      sum = sum + twiceArea(t);
      area += twiceArea(t).length();
    }
    CHECK(sum.length() < 1e-6 * area);
    const double volume = volumeOf(owned[p], parts[p].inside);
    if (!(std::abs(volume - parts[p].volume) < parts[p].volume * 1e-5))
      std::printf("  %s: volume %.3f, expected %.3f\n", parts[p].name, volume, parts[p].volume);
    CHECK(std::abs(volume - parts[p].volume) < parts[p].volume * 1e-5);
  }
  // The box's faces cover exactly its six sides: each side's triangles lie on it, face its way and sum to its area.
  struct Side {
    int axis;
    float sign, at;
    double area;
  };
  const Side sides[]{{0, 1, -100, 150.0 * 120}, {0, -1, -300, 150.0 * 120}, {1, 1, -150, 200.0 * 120},
                     {1, -1, -300, 200.0 * 120}, {2, 1, 70, 200.0 * 150},  {2, -1, -50, 200.0 * 150}};
  double covered[6]{};
  bool onSides = true;
  for (const auto& t : owned[0]) {
    const auto n = unitNormal(t);
    const double c[3]{n.x, n.y, n.z};
    bool found = false;
    for (int k = 0; k < 6; ++k) {
      if (std::abs(c[sides[k].axis] - sides[k].sign) > 1e-9) continue;
      found = true;
      covered[k] += twiceArea(t).length() / 2;
      for (int i = 0; i < 3; ++i) onSides = onSides && t[3 * i + sides[k].axis] == sides[k].at;
    }
    onSides = onSides && found;
  }
  CHECK(onSides);
  for (int k = 0; k < 6; ++k) CHECK(std::abs(covered[k] - sides[k].area) < 1e-6);
}

// One brush's triangles as a closed, outward-wound solid: their vector areas cancel, the divergence theorem gives its
// volume and every normal points away from a point inside.
bool closedSolid(const std::vector<Triangle>& triangles, D3 inside, double volume, double tolerance) {
  D3 sum;
  double area = 0;
  bool outwards = !triangles.empty();
  for (const auto& t : triangles) {
    sum = sum + twiceArea(t);
    area += twiceArea(t).length();
    outwards = outwards && unitNormal(t).dot(centroid(t) - inside) > 0;
  }
  const double v = volumeOf(triangles, inside);
  if (!(std::abs(v - volume) < volume * tolerance)) std::printf("  volume %.6f, expected %.6f\n", v, volume);
  return outwards && sum.length() < 1e-6 * area && std::abs(v - volume) < volume * tolerance;
}
void brushEdgeCases() {
  const auto one = [](const fixture::Brush& brush) {
    fixture::Spec s;
    s.brushes = {brush};
    return readMap(fixture::build(s));
  };
  const float r2 = 1 / std::sqrt(2.f), r3 = 1 / std::sqrt(3.f);
  // Bevel planes, which compiled maps add to brushes for box traces: one touching an edge, one a corner. They clip
  // nothing and make no face.
  auto brush = fixture::box({0, 0, 0}, {10, 10, 10});
  brush.planes.push_back({{r2, r2, 0}, 20 * r2});
  brush.planes.push_back({{r3, r3, r3}, 30 * r3});
  auto map = one(brush);
  CHECK(map.brushes == 1);
  CHECK(map.triangles.size() == 12);
  CHECK(closedSolid(map.triangles, {5, 5, 5}, 1000, 1e-6));
  // A corner cut off by less than the merge distance: its three points are one, the cut makes no face, and the solid
  // stays closed.
  brush = fixture::box({0, 0, 0}, {10, 10, 10});
  brush.planes.push_back({{r3, r3, r3}, (30 - .0005f) * r3});
  map = one(brush);
  CHECK(map.brushes == 1);
  CHECK(map.triangles.size() == 12);
  CHECK(closedSolid(map.triangles, {5, 5, 5}, 1000, 1e-4));
  // The same corner cut off by a unit: a triangle of its own.
  brush = fixture::box({0, 0, 0}, {10, 10, 10});
  brush.planes.push_back({{r3, r3, r3}, 29 * r3});
  map = one(brush);
  CHECK(map.triangles.size() == 3 * 3 + 2 * 3 + 1); // three pentagons, three squares, the cut
  CHECK(closedSolid(map.triangles, {5, 5, 5}, 1000 - 1.0 / 6, 1e-6));
  // An oblique side twice: one face. Normalized in floats as the reader does, this normal's squared length is
  // 0.99999994, so a dot-product test for "the same plane" (n.n' > 1 - 1e-9) would keep both.
  const F3 oblique{0.5344162583351135f, 0.5471588373184204f, 0.6442176699638367f};
  const float reach = 10 * (oblique[0] + oblique[1] + oblique[2]) - 1;
  brush = fixture::box({0, 0, 0}, {10, 10, 10});
  brush.planes.push_back({oblique, reach});
  brush.planes.push_back({oblique, reach});
  map = one(brush);
  CHECK(map.triangles.size() == 16);
  CHECK(closedSolid(map.triangles, {5, 5, 5}, 1000 - 1 / (6.0 * oblique[0] * oblique[1] * oblique[2]), 1e-5));
  // Near the edge of a Source map, where floats are coarser, and at the reader's coordinate limit.
  map = one(fixture::turnedCube({16000, -16000, 16000}, 40, 30, 20));
  CHECK(map.triangles.size() == 12);
  CHECK(closedSolid(map.triangles, {16000, -16000, 16000}, 512000, 1e-4));
  map = one(fixture::prism(-16000, 16000, 64, 8, -16300, -16172));
  CHECK(map.triangles.size() == 28);
  CHECK(closedSolid(map.triangles, {-16000, 16000, -16236}, 8 * 64.0 * 64.0 * std::tan(std::numbers::pi / 8) * 128, 1e-4));
  map = one(fixture::box({130000, -131072, 130000}, {131072, -130000, 131072}));
  CHECK(map.triangles.size() == 12);
  CHECK(closedSolid(map.triangles, {130536, -130536, 130536}, 1072.0 * 1072 * 1072, 1e-9));
  // Past the limit the brush is skipped, as the glass reader skips it.
  map = one(fixture::box({130000, 0, 0}, {131080, 10, 10}));
  CHECK(map.brushes == 0);
  CHECK(map.skippedBrushes == 1);
  // A brush a few thousandths of a unit across is a hull whose faces are all slivers: skipped, nothing drawn.
  map = one(fixture::box({-.002f, -.002f, -.002f}, {.002f, .002f, .002f}));
  CHECK(map.brushes == 0);
  CHECK(map.skippedBrushes == 1);
  CHECK(map.triangles.empty());
}

void displacementWinding() {
  const auto normals = [](const MapGeometry& map, bool up) {
    bool ok = countKind(map, kMapDisplacement) > 0;
    for (std::size_t i = 0; i < map.triangles.size(); ++i)
      if (map.kinds[i] == kMapDisplacement) ok = ok && (up ? unitNormal(map.triangles[i]).z > .99 : unitNormal(map.triangles[i]).z < -.99);
    return ok;
  };
  const auto has = [](const MapGeometry& map, D3 p) {
    for (std::size_t i = 0; i < map.triangles.size(); ++i)
      if (map.kinds[i] == kMapDisplacement)
        for (int c = 0; c < 3; ++c)
          if ((corner(map.triangles[i], c) - p).length() < .001) return true;
    return false;
  };
  auto s = fixture::room();
  auto map = readMap(fixture::build(s));
  CHECK(countKind(map, kMapDisplacement) == 32);
  CHECK(normals(map, true)); // the face's plane is +z: the triangles face up
  // glass: the fast (column) index walks towards corner 3, so the surface rises along +y here, not +x.
  CHECK(has(map, {200, 210, 1.25}));
  CHECK(!has(map, {210, 200, 1.25}));
  bool within = true;
  for (std::size_t i = 0; i < map.triangles.size(); ++i)
    if (map.kinds[i] == kMapDisplacement)
      for (int c = 0; c < 3; ++c) within = within && insideBox(corner(map.triangles[i], c), {200, 200, 1}, {240, 240, 2}, 1e-4);
  CHECK(within);
  // The face on its plane's back: the triangles face down.
  s.displacements[0].side = 1;
  map = readMap(fixture::build(s));
  CHECK(countKind(map, kMapDisplacement) == 32);
  CHECK(normals(map, false));
  // A plane facing down with the face on its back is a face facing up.
  s.displacements[0].normal = {0, 0, -1};
  s.displacements[0].distance = -1;
  map = readMap(fixture::build(s));
  CHECK(normals(map, true));
  // The quad's corners in the other order (clockwise from above) on the same upward face: still up, and the grid's
  // columns now run along +x.
  s = fixture::room();
  s.displacements[0].corners = {{{200, 200, 1}, {200, 240, 1}, {240, 240, 1}, {240, 200, 1}}};
  map = readMap(fixture::build(s));
  CHECK(countKind(map, kMapDisplacement) == 32);
  CHECK(normals(map, true));
  CHECK(has(map, {210, 200, 1.25}));
  CHECK(!has(map, {200, 210, 1.25}));
  // A face record whose plane stands on edge to its quad (the glass fixture's): the glass reader's order is kept.
  s = fixture::room();
  s.displacements[0].normal = {1, 0, 0};
  s.displacements[0].distance = 1024;
  map = readMap(fixture::build(s));
  CHECK(normals(map, true));
  // A hole stays a hole; ordinary tags need no SURFACE bit.
  s = fixture::room();
  s.displacements[0].tags = {1u << 5};
  CHECK(countKind(readMap(fixture::build(s)), kMapDisplacement) == 31);
  s.displacements[0].tags = {0, 2, 6, 0, 2, 6};
  CHECK(countKind(readMap(fixture::build(s)), kMapDisplacement) == 32);
  // A displacement that is not solid is not read.
  s = fixture::room();
  s.displacements[0].contents = 0x20;
  map = readMap(fixture::build(s));
  CHECK(map.displacements == 0);
  CHECK(countKind(map, kMapDisplacement) == 0);
  // Powers 3 and 4: 128 and 512 triangles; power 5 is refused.
  for (const auto& [power, triangles] : {std::pair{3u, 128u}, std::pair{4u, 512u}}) {
    s = fixture::room();
    s.displacements[0].power = power;
    map = readMap(fixture::build(s));
    CHECK(countKind(map, kMapDisplacement) == triangles);
    CHECK(normals(map, true));
  }
  s = fixture::room();
  s.displacements[0].power = 5;
  CHECK(refusal(fixture::build(s)) == "unsupported displacement power");
  // A face record naming a plane past the plane lump.
  auto file = fixture::build(fixture::room());
  const auto faces = fixture::readU32(file, 8 + 7 * 16);
  fixture::u16(file, faces, 0xffff);
  CHECK(refusal(file) == "displacement face plane index");
}

void staticProps() {
  const auto map = readMap(fixture::build(fixture::room()));
  if (map.props.size() == 2) {
    const auto& a = map.props[0];
    CHECK(a.model == "models/fixture/block.mdl");
    CHECK(a.origin[0] == 0 && a.origin[1] == 500 && a.origin[2] == 32);
    CHECK(a.angles[0] == 0 && a.angles[1] == 30 && a.angles[2] == 0);
    CHECK(a.scale == 1.5f);
    CHECK(a.solid == 6);
    CHECK(a.skin == 2);
    const auto& b = map.props[1];
    CHECK(b.model == "models/fixture/plant.mdl");
    CHECK(b.origin[0] == -100 && b.origin[1] == 250.5f && b.origin[2] == 8);
    CHECK(b.angles[0] == -10 && b.angles[1] == 270 && b.angles[2] == 5);
    CHECK(b.scale == 1);
    CHECK(b.solid == 0); // not solid, still returned
    CHECK(b.skin == 0);
  } else {
    CHECK(map.props.size() == 2);
  }
  // Versions without a scale give 1; every version has the skin.
  for (const unsigned version : {4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u}) {
    auto s = fixture::room();
    s.propVersion = version;
    s.props[1].skin = 7;
    const auto m = readMap(fixture::build(s));
    CHECK(m.props.size() == 2);
    if (m.props.size() != 2) continue;
    CHECK(m.props[0].scale == (version == 11 ? 1.5f : 1.f));
    CHECK(m.props[0].skin == 2);
    CHECK(m.props[1].skin == 7);
    CHECK(m.props[0].solid == 6);
    CHECK(m.props[1].solid == 0);
    CHECK(m.props[1].origin[1] == 250.5f);
  }
  // A map without a game lump has no props.
  auto s = fixture::room();
  s.models.clear();
  s.props.clear();
  CHECK(readMap(fixture::build(s)).props.empty());
  // Unsafe names, a model index past the dictionary and a scale out of range refuse the map, as in the glass reader.
  for (const char* name : {"models/../secret.mdl", "materials/fixture/block.mdl", "models/fixture\\block.mdl", "models/a.vmt"}) {
    s = fixture::room();
    s.models[0] = name;
    CHECK(refusal(fixture::build(s)) == "unsafe static-prop model name");
  }
  s = fixture::room();
  s.props[1].model = 2;
  CHECK(refusal(fixture::build(s)) == "static-prop model index");
  s = fixture::room();
  s.props[0].scale = 17;
  CHECK(refusal(fixture::build(s)) == "static-prop scale limit");
}

void lzmaLumps() {
  const auto plain = readMap(fixture::build(fixture::room()));
  auto file = fixture::packedLeafRoom();
  CHECK(sameGeometry(readMap(file), plain));
  CHECK(sameGeometry(readMap(fixture::compact(file)), plain));
  // The leaf really is read through LZMA: a dictionary over 64 MiB, a declared size other than the directory's and a
  // truncated stream are refused.
  const auto at = fixture::readU32(file, 8 + 10 * 16);
  auto bad = file;
  fixture::u32(bad, at + 13, 128 * MiB);
  CHECK(refusal(bad) == "BSP LZMA property/dictionary limit");
  CHECK(!refusalOf([&] { (void)fixture::compact(bad); }).empty());
  bad = file;
  fixture::u32(bad, 20 + 10 * 16, 33);
  CHECK(refusal(bad) == "BSP LZMA size limit/mismatch");
  bad = file;
  bad.pop_back();
  CHECK(!refusal(bad).empty());
  // An LZMA lump whose directory entry declares an expansion but whose bytes are not LZMA.
  bad = fixture::build(fixture::room());
  fixture::u32(bad, 20 + 18 * 16, 1234);
  CHECK(refusal(bad) == "BSP collision lump has unsupported compression");
  // A compressed sprp payload, with either length in its directory entry.
  for (const bool original : {false, true}) {
    const auto packed = fixture::packedPropsRoom(original);
    const auto map = readMap(packed);
    CHECK(sameProps(map.props, plain.props));
    CHECK(sameGeometry(readMap(fixture::compact(packed)), plain));
  }
  // A compressed game directory naming its payload by absolute offset.
  const auto directory = fixture::packedDirectoryRoom();
  CHECK(sameProps(readMap(directory).props, plain.props));
  CHECK(sameGeometry(readMap(fixture::compact(directory)), plain));
}

void collectEqualsWholeFile() {
  for (const auto& [version, swapped] : fixture::kLayouts) {
    const auto file = fixture::build(fixture::room(version, swapped));
    const auto whole = readMap(file);
    const auto collected = fixture::compact(file);
    CHECK(collected.size() <= file.size());
    CHECK(sameGeometry(readMap(collected), whole));
    // The compact image is an ordinary VBSP: collecting it again gives the same image.
    CHECK(fixture::compact(collected) == collected);
  }
  // glass: collision beyond a 300 MiB pakfile, read without touching the pakfile. The virtual file has the header and
  // the room after a hole with no backing storage; any read of the hole fails the test.
  constexpr std::uint32_t gap = 300 * MiB;
  for (const auto& [version, swapped] : fixture::kLayouts) {
    auto room = fixture::build(fixture::room(version, swapped));
    const auto whole = readMap(room);
    const std::size_t off = 8 + (swapped ? 4 : 0);
    const auto dir = fixture::readU32(room, off + 35 * 16);
    fixture::u32(room, dir + 12, fixture::readU32(room, dir + 12) + gap);
    for (std::size_t i = 0; i < 64; ++i) fixture::u32(room, off + i * 16, fixture::readU32(room, off + i * 16) + gap);
    fixture::u32(room, off + 40 * 16, 1036);
    fixture::u32(room, off + 40 * 16 + 4, gap);
    std::size_t read = 0;
    const auto collected = collectMap(room.size() + gap, [&](std::size_t at, std::span<std::uint8_t> out) {
      if (at == 0 && out.size() == 1036) std::copy_n(room.data(), out.size(), out.data());
      else {
        if (at < 1036 + std::size_t(gap) || at - gap > room.size() || out.size() > room.size() - (at - gap))
          throw std::logic_error("read outside the collision ranges");
        std::copy_n(room.data() + (at - gap), out.size(), out.data());
      }
      read += out.size();
    });
    CHECK(read < 2 * room.size());
    CHECK(sameGeometry(readMap(collected), whole));
  }
  // glass: unused data inside a large game lump is not read. A second, unrelated game entry covers a 300 MiB tail.
  auto room = fixture::build(fixture::room());
  const auto plain = readMap(room);
  const auto dir = fixture::readU32(room, 8 + 35 * 16);
  const auto prop = fixture::readU32(room, dir + 12), length = fixture::readU32(room, dir + 16);
  const Buffer payload(room.begin() + prop, room.begin() + prop + length);
  room.insert(room.end(), payload.begin(), payload.end());
  fixture::u32(room, dir, 2);
  fixture::u32(room, dir + 12, n32(room.size() - length));
  // The game lump grows to hold the second entry's 16 bytes in place of the first payload's start; the second entry
  // is a 'dprp' naming the tail.
  fixture::u32(room, dir + 20, 0x64707270);
  fixture::u32(room, dir + 28, n32(room.size()));
  fixture::u32(room, dir + 32, gap);
  fixture::u32(room, 12 + 35 * 16, n32(room.size()) + gap - dir);
  const auto collected = collectMap(room.size() + gap, [&](std::size_t at, std::span<std::uint8_t> out) {
    if (at > room.size() || out.size() > room.size() - at) throw std::logic_error("read unused game-lump payload");
    std::copy_n(room.data() + at, out.size(), out.data());
  });
  CHECK(sameProps(readMap(collected).props, plain.props));
}

void budgets() {
  // The triangle budget: 7,812 power-4 displacements (512 triangles each) and a box fit in 4,000,000; one more does
  // not.
  {
    fixture::Spec s;
    s.brushes = {fixture::box({-64, -64, -64}, {64, 64, 0})};
    fixture::Disp d;
    d.power = 4;
    d.copies = 7812;
    s.displacements = {d};
    const auto start = std::chrono::steady_clock::now();
    const auto map = readMap(fixture::build(s));
    std::printf("  7,812 power-4 displacements: %zu triangles in %.0f ms\n", map.triangles.size(), msSince(start));
    CHECK(map.triangles.size() == 12 + 7812u * 512);
    CHECK(map.displacements == 7812);
    s.displacements[0].copies = 7813;
    CHECK(refusal(fixture::build(s)) == "map triangle limit");
    // Exactly at the budget: one more power-4 displacement with 268 holes brings 3,999,756 to 4,000,000, which
    // passes; with 267 holes, 4,000,001 do not.
    s.displacements[0].copies = 7812;
    fixture::Disp last;
    last.power = 4;
    last.tags.assign(512, 1);
    for (unsigned t = 0; t < 268; ++t) last.tags[t] = 1u << 5;
    s.displacements.push_back(last);
    CHECK(readMap(fixture::build(s)).triangles.size() == kMaxMapTriangles);
    s.displacements[1].tags[267] = 1;
    CHECK(refusal(fixture::build(s)) == "map triangle limit");
  }
  // Accepted brushes stop at 32,768 (the glass reader's static-body budget).
  CHECK(readMap(fixture::sharedBrushes(32768, fixture::boxPlanes())).brushes == 32768);
  CHECK(refusal(fixture::sharedBrushes(32769, fixture::boxPlanes())) == "BSP brush geometry limit");
  // A brush lump of more records than the reader accepts.
  {
    auto l = fixture::sharedLeaves(1, 1, fixture::boxPlanes());
    l[18].resize((262144 + 1) * 12);
    CHECK(refusal(fixture::assemble(l)) == "bad BSP record count/stride");
    l[18].resize(262144 * 12 + 5);
    CHECK(refusal(fixture::assemble(l)) == "bad BSP record count/stride");
  }
  // glass R19: the leaf walk's work budget for shared leaf-brush ranges. 128 leaves x 65,535 shared references are
  // 8,388,480 visits, inside the 8,388,608 budget; one more leaf crosses it.
  CHECK(readMap(fixture::assemble(fixture::sharedLeaves(128, 65535, fixture::boxPlanes()))).brushes == 1);
  CHECK(refusal(fixture::assemble(fixture::sharedLeaves(129, 65535, fixture::boxPlanes()))) ==
        "BSP leaf brush reference work limit");
  // glass R19: the static-prop record cap holds across aliased sprp entries.
  CHECK(readMap(fixture::aliasedProps(1, 32768)).props.size() == 32768);
  CHECK(readMap(fixture::aliasedProps(2, 16384)).props.size() == 32768);
  CHECK(refusal(fixture::aliasedProps(2, 16385)) == "static-prop count");
  CHECK(refusal(fixture::aliasedProps(128, 32768)) == "static-prop count");
  // glass R19 GL-01: a lump's declared expansion is charged before inflating. 8 x 31 MiB of collision slices leave
  // exactly 8 MiB of the 256 MiB budget.
  CHECK(refusal(fixture::collisionBudget(8, 31 * MiB, 8 * MiB)) == "corrupt BSP LZMA");
  CHECK(refusal(fixture::collisionBudget(8, 31 * MiB, 8 * MiB + 1)) == "expanded BSP collision data limit");
  CHECK(refusal(fixture::collisionBudget(8, 31 * MiB, 128 * MiB)) == "expanded BSP collision data limit");
  CHECK(refusal(fixture::collisionBudget(9, 31 * MiB, MiB)) == "expanded BSP collision data limit");
  // ... and an inflated sprp payload counts against the same budget.
  CHECK(refusal(fixture::propBudget(41 * MiB, 8 * MiB)) == "corrupt BSP LZMA");
  CHECK(refusal(fixture::propBudget(41 * MiB, 16 * MiB)) == "expanded BSP collision data limit");
  CHECK(refusal(fixture::propBudget(MiB, 16 * MiB)) == "corrupt BSP LZMA");
  CHECK(refusalOf([&] { (void)fixture::compact(fixture::propBudget(41 * MiB, 16 * MiB)); }) == "expanded BSP collision data limit");
  // glass R19: collectMap refuses excessive stored and declared sizes before reading any payload. Only the directory
  // and LZMA prefixes may be read; the proposed ranges have no backing data at all.
  {
    Buffer header(1036);
    fixture::u32(header, 0, 0x50534256);
    fixture::u32(header, 4, 20);
    const auto refuse = [&](const Buffer& prefix) {
      return refusalOf([&] {
        (void)collectMap(1036 + std::size_t(300) * MiB, [&](std::size_t at, std::span<std::uint8_t> out) {
          if (!at && out.size() == header.size()) std::copy(header.begin(), header.end(), out.begin());
          else if (out.size() <= 17 && out.size() <= prefix.size()) std::copy_n(prefix.data(), out.size(), out.data());
          else throw std::logic_error("bulk read before the budget check");
        });
      });
    };
    for (const unsigned i : {1u, 3u}) {
      fixture::u32(header, 8 + i * 16, 1036);
      fixture::u32(header, 12 + i * 16, 129 * MiB);
    }
    CHECK(refuse(Buffer(17)) == "BSP stored collision data exceeds 256 MiB");
    const auto packed = fixture::undecodable(128 * MiB);
    for (const unsigned i : {1u, 3u, 5u}) {
      fixture::u32(header, 8 + i * 16, 1036);
      fixture::u32(header, 12 + i * 16, n32(packed.size()));
    }
    CHECK(refuse(packed) == "expanded BSP collision data limit");
    fixture::u32(header, 8 + 40 * 16, 0xfffffff0u);
    fixture::u32(header, 12 + 40 * 16, 64);
    CHECK(refuse(packed) == "BSP range outside file/lump"); // skipped lumps still need valid directory bounds
  }
}

void malformedInput() {
  const auto room = fixture::build(fixture::room());
  CHECK(refusal({}) == "invalid VBSP header");
  auto file = room;
  file.resize(100);
  CHECK(refusal(file) == "invalid VBSP header");
  file = room;
  file.resize(1035);
  CHECK(refusal(file) == "invalid VBSP header");
  file = room;
  fixture::u32(file, 0, 0x12345678);
  CHECK(refusal(file) == "invalid VBSP header");
  for (const std::uint32_t version : {0u, 18u, 22u, 99u}) {
    file = room;
    fixture::u32(file, 4, version);
    CHECK(refusal(file) == "unsupported BSP version (expected 19-21)");
  }
  file = room; // a lump past the end
  fixture::u32(file, 8 + 18 * 16, 0xfffffff0u);
  CHECK(refusal(file) == "BSP range outside file/lump");
  file = room; // a lump running past the end
  fixture::u32(file, 12 + 18 * 16, n32(room.size()));
  CHECK(refusal(file) == "BSP range outside file/lump");
  file = room; // a lump inside the header
  fixture::u32(file, 8 + 18 * 16, 100);
  CHECK(refusal(file) == "BSP lump overlaps header");
  file = room; // a lump that is not a whole number of records
  fixture::u32(file, 12 + 18 * 16, fixture::readU32(file, 12 + 18 * 16) - 1);
  CHECK(refusal(file) == "bad BSP record count/stride");
  file = room; // a plane that is not a number
  fixture::u32(file, fixture::readU32(file, 8 + 1 * 16), 0x7fc00000u);
  CHECK(refusal(file) == "nonfinite BSP number");
  file = room; // a version-2 leaf lump
  fixture::u32(file, 16 + 10 * 16, 2);
  CHECK(refusal(file) == "unsupported BSP leaf version");
  file = room; // no world model
  fixture::u32(file, 12 + 14 * 16, 0);
  CHECK(refusal(file) == "bad BSP record count/stride" || refusal(file) == "BSP has no world model");
  file = room; // a game-lump entry of an unknown sprp version
  fixture::u16(file, fixture::readU32(file, 8 + 35 * 16) + 10, 12);
  CHECK(refusal(file) == "unsupported static-prop game lump");
  // The same parse through collectMap refuses the same files.
  file = room;
  file.resize(100);
  CHECK(refusalOf([&] { (void)fixture::compact(file); }) == "BSP range outside file/lump");
  file = room;
  fixture::u32(file, 4, 99);
  CHECK(refusalOf([&] { (void)fixture::compact(file); }) == "unsupported BSP version (expected 19-21)");
  file = room;
  fixture::u32(file, 8 + 18 * 16, 0xfffffff0u);
  CHECK(refusalOf([&] { (void)fixture::compact(file); }) == "BSP range outside file/lump");

  // A brush that cannot become a hull is skipped and counted, not the map: three sides, an open brush (a box without
  // its top), a plane past the coordinate limit.
  auto s = fixture::room();
  s.brushes[0].planes.resize(3);
  auto map = readMap(fixture::build(s));
  CHECK(map.brushes == 6);
  CHECK(map.skippedBrushes == 1);
  CHECK(map.triangles.size() == fixture::kRoomBrushTriangles - 12 + fixture::kRoomDisplacementTriangles);
  s = fixture::room();
  s.brushes[0].planes.erase(s.brushes[0].planes.begin() + 4);
  map = readMap(fixture::build(s));
  CHECK(map.brushes == 6);
  CHECK(map.skippedBrushes == 1);
  s = fixture::room();
  s.brushes[0].planes[0].d = 140000;
  map = readMap(fixture::build(s));
  CHECK(map.skippedBrushes == 1);
  // World nodes never pull in a brush belonging only to an entity model: the world leaf names one brush.
  file = room;
  fixture::u16(file, fixture::readU32(file, 8 + 10 * 16) + 26, 1);
  map = readMap(file);
  CHECK(map.brushes == 1);
  CHECK(countKind(map, kMapBrushFace) == 12);
  // A repeated side adds no second face.
  s = fixture::room();
  s.brushes[0].planes.push_back(s.brushes[0].planes[2]);
  map = readMap(fixture::build(s));
  CHECK(map.brushes == 7);
  CHECK(countKind(map, kMapBrushFace) == fixture::kRoomBrushTriangles);

  // glass: a deterministic damaged-fixture sweep. Each flipped bit gives either a MapError or a map that keeps every
  // promise; no other exception, no crash.
  std::uint32_t rng = 78394;
  unsigned refused = 0, read = 0;
  for (unsigned i = 0; i < 4096; ++i) {
    file = room;
    rng = rng * 1664525 + 1013904223;
    const auto offset = std::size_t(rng) % file.size();
    file[offset] ^= static_cast<std::uint8_t>(1u << (rng % 8));
    try {
      map = readMap(file);
      ++read;
      bool ok = map.kinds.size() == map.triangles.size();
      for (std::size_t t = 0; t < map.triangles.size(); ++t) {
        ok = ok && (map.kinds[t] == kMapBrushFace || map.kinds[t] == kMapDisplacement);
        for (const float v : map.triangles[t]) ok = ok && std::isfinite(v) && std::abs(v) <= kMapCoordinateLimit;
        ok = ok && twiceArea(map.triangles[t]).length() > 0;
      }
      for (const auto& p : map.props) ok = ok && p.scale > 0 && p.scale <= 16 && p.model.starts_with("models/");
      CHECK(ok);
    } catch (const MapError&) {
      ++refused;
    }
  }
  std::printf("  damaged sweep: %u read, %u refused\n", read, refused);
}

void stopRequests() {
  std::stop_source stopped;
  stopped.request_stop();
  const auto room = fixture::build(fixture::room());
  CHECK(refusal(room, stopped.get_token()) == "map import cancelled");
  CHECK(refusalOf([&] { (void)readMap(room, stopped.get_token()); }) == "map import cancelled");
  CHECK(readMap(room, std::stop_source().get_token()).brushes == 7);
  CHECK(readMap(room, {}).brushes == 7);
  // 2,000 shared 64-sided brushes read in full, then 7,000 stopped part-way: the reader stops at the next brush.
  {
    const auto start = std::chrono::steady_clock::now();
    const auto map = readMap(fixture::sharedBrushes(2000, fixture::heavyPlanes()));
    std::printf("  2,000 64-sided brushes: %zu triangles in %.0f ms\n", map.triangles.size(), msSince(start));
    CHECK(map.brushes == 2000);
    CHECK(map.triangles.size() == 2000u * 244);
  }
  const auto heavy = fixture::sharedBrushes(7000, fixture::heavyPlanes());
  std::stop_source source;
  std::string error = "not finished";
  std::chrono::steady_clock::time_point ended;
  std::thread worker([&] {
    error = refusal(heavy, source.get_token());
    ended = std::chrono::steady_clock::now();
  });
  std::this_thread::sleep_for(std::chrono::milliseconds(20)); // the whole import takes several hundred
  const auto requested = std::chrono::steady_clock::now();
  source.request_stop();
  worker.join();
  const double waited = std::chrono::duration<double, std::milli>(ended - requested).count();
  std::printf("  7,000 64-sided brushes stopped part-way: %.1f ms after the request (%s)\n", waited, error.c_str());
  CHECK(error == "map import cancelled");
  CHECK(waited < 500);
}

// ---------------------------------------------------------------------------------------------------------------
// BVH tests
struct Rng {
  std::uint64_t state;
  std::uint32_t next() {
    state = state * 6364136223846793005ull + 1442695040888963407ull;
    return static_cast<std::uint32_t>(state >> 32);
  }
  float uniform() { return float(next() >> 8) * (1.0f / 16777216.0f); }
  float range(float a, float b) { return a + (b - a) * uniform(); }
  float logRange(float a, float b) { return std::exp(range(std::log(a), std::log(b))); }
};
// A triangle's bounds as the query defines them (the per-axis minimum and maximum of its corners); a triangle with a
// coordinate that is not finite is never an answer.
struct Bounds {
  float lo[3], hi[3];
  bool finite;
};
Bounds boundsOf(const Triangle& t) {
  Bounds b{};
  b.finite = std::all_of(t.begin(), t.end(), [](float v) { return std::isfinite(v); });
  for (int k = 0; k < 3; ++k) {
    b.lo[k] = std::min({t[k], t[3 + k], t[6 + k]});
    b.hi[k] = std::max({t[k], t[3 + k], t[6 + k]});
  }
  return b;
}
std::vector<Bounds> boundsOf(const std::vector<Triangle>& triangles) {
  std::vector<Bounds> out;
  out.reserve(triangles.size());
  for (const auto& t : triangles) out.push_back(boundsOf(t));
  return out;
}
std::vector<std::uint32_t> bruteForce(const std::vector<Bounds>& bounds, const float lo[3], const float hi[3]) {
  std::vector<std::uint32_t> out;
  for (std::size_t i = 0; i < bounds.size(); ++i) {
    const auto& b = bounds[i];
    if (b.finite && b.lo[0] <= hi[0] && b.hi[0] >= lo[0] && b.lo[1] <= hi[1] && b.hi[1] >= lo[1] && b.lo[2] <= hi[2] &&
        b.hi[2] >= lo[2])
      out.push_back(static_cast<std::uint32_t>(i));
  }
  return out;
}
// The query's answer, sorted, equals brute force (which is in index order) and holds no index twice.
bool queryMatches(const TriangleBvh& bvh, const std::vector<Bounds>& bounds, const float lo[3], const float hi[3]) {
  std::vector<std::uint32_t> got;
  bvh.query(lo, hi, got);
  std::sort(got.begin(), got.end());
  return std::adjacent_find(got.begin(), got.end()) == got.end() && got == bruteForce(bounds, lo, hi);
}
bool queryMatches(const TriangleBvh& bvh, const std::vector<Triangle>& triangles, const float lo[3], const float hi[3]) {
  return queryMatches(bvh, boundsOf(triangles), lo, hi);
}
Triangle randomTriangle(Rng& rng, float spread, float smallest, float largest) {
  const float cx = rng.range(-spread, spread), cy = rng.range(-spread, spread), cz = rng.range(-spread, spread);
  const float size = rng.logRange(smallest, largest);
  Triangle t{};
  for (int c = 0; c < 3; ++c) {
    t[3 * c] = cx + rng.range(-size, size);
    t[3 * c + 1] = cy + rng.range(-size, size);
    t[3 * c + 2] = cz + rng.range(-size, size);
  }
  return t;
}
void randomBox(Rng& rng, float spread, float smallest, float largest, float lo[3], float hi[3]) {
  for (int k = 0; k < 3; ++k) {
    const float c = rng.range(-spread, spread), h = rng.logRange(smallest, largest);
    lo[k] = c - h;
    hi[k] = c + h;
  }
}

void bvhEmptyAndSingle() {
  const float everywhere[2][3]{{-1e30f, -1e30f, -1e30f}, {1e30f, 1e30f, 1e30f}};
  float lo[3], hi[3];
  TriangleBvh never;
  CHECK(never.size() == 0);
  never.bounds(lo, hi);
  CHECK(lo[0] == 0 && lo[1] == 0 && lo[2] == 0 && hi[0] == 0 && hi[1] == 0 && hi[2] == 0);
  std::vector<std::uint32_t> out{77};
  never.query(everywhere[0], everywhere[1], out);
  CHECK(out == std::vector<std::uint32_t>{77});
  TriangleBvh empty;
  empty.build({});
  CHECK(empty.size() == 0);
  empty.query(everywhere[0], everywhere[1], out);
  CHECK(out.size() == 1);
  empty.bounds(lo, hi);
  CHECK(lo[0] == 0 && hi[2] == 0);
  bool threw = false;
  try {
    (void)empty.triangle(0);
  } catch (const std::out_of_range&) {
    threw = true;
  }
  CHECK(threw);

  const Triangle one{1, 2, 3, 4, -5, 6, -7, 8, 9};
  TriangleBvh single;
  single.build({one});
  CHECK(single.size() == 1);
  CHECK(single.triangle(0) == one);
  single.bounds(lo, hi);
  CHECK(lo[0] == -7 && lo[1] == -5 && lo[2] == 3 && hi[0] == 4 && hi[1] == 8 && hi[2] == 9);
  const auto hits = [&](F3 a, F3 b) {
    std::vector<std::uint32_t> got;
    single.query(a.data(), b.data(), got);
    return got;
  };
  CHECK(hits({-100, -100, -100}, {100, 100, 100}) == std::vector<std::uint32_t>{0});
  CHECK(hits({4, 8, 9}, {5, 9, 10}) == std::vector<std::uint32_t>{0});       // touching a corner of its bounds
  CHECK(hits({-8, -6, 2}, {-7, -5, 3}) == std::vector<std::uint32_t>{0});    // touching the other corner
  CHECK(hits({4.0001f, 0, 0}, {5, 1, 5}).empty());                           // just past its bounds
  CHECK(hits({0, 0, 9.0001f}, {1, 1, 10}).empty());
  CHECK(hits({0, 0, 5}, {0, 0, 5}) == std::vector<std::uint32_t>{0});       // a point inside its bounds
  CHECK(hits({0, 0, 0}, {0, 0, 0}).empty());                                 // below them (z from 3 to 9)
  // An inverted box answers as brute force does: a hit when the bounds span the gap, none otherwise.
  CHECK(hits({2, 2, 7}, {-2, -2, 5}) == std::vector<std::uint32_t>{0});
  CHECK(hits({5, 5, 5}, {-5, -5, -5}).empty());
  CHECK(queryMatches(single, std::vector<Triangle>{one}, F3{2, 2, 7}.data(), F3{-2, -2, 5}.data()));
  CHECK(queryMatches(single, std::vector<Triangle>{one}, F3{5, 5, 5}.data(), F3{-5, -5, -5}.data()));
}

void bvhRandomAgainstBruteForce() {
  Rng rng{12345};
  std::vector<Triangle> triangles;
  for (unsigned i = 0; i < 20000; ++i) triangles.push_back(randomTriangle(rng, 1000, .01f, 200));
  // Degenerate ones: a point, a segment, and huge triangles spanning everything.
  triangles.push_back({5, 5, 5, 5, 5, 5, 5, 5, 5});
  triangles.push_back({0, 0, 0, 10, 0, 0, 20, 0, 0});
  triangles.push_back({-5000, -5000, 0, 5000, -5000, 0, 0, 5000, 0});
  triangles.push_back({0, 0, -5000, 0, 1, 5000, 1, 0, 0});
  TriangleBvh bvh;
  const auto start = std::chrono::steady_clock::now();
  bvh.build(triangles);
  const double built = msSince(start);
  CHECK(bvh.size() == triangles.size());
  const auto bounds = boundsOf(triangles);
  bool all = true;
  for (unsigned q = 0; q < 1000; ++q) {
    float lo[3], hi[3];
    randomBox(rng, 1100, .05f, 400, lo, hi);
    all = all && queryMatches(bvh, bounds, lo, hi);
  }
  CHECK(all);
  // Points, everything and nothing.
  for (unsigned q = 0; q < 200; ++q) {
    const auto& t = triangles[rng.next() % triangles.size()];
    const float p[3]{t[0], t[1], t[2]};
    all = all && queryMatches(bvh, bounds, p, p);
  }
  CHECK(all);
  const float big[2][3]{{-1e9f, -1e9f, -1e9f}, {1e9f, 1e9f, 1e9f}};
  std::vector<std::uint32_t> got;
  bvh.query(big[0], big[1], got);
  CHECK(got.size() == triangles.size());
  const float far[2][3]{{1e6f, 1e6f, 1e6f}, {2e6f, 2e6f, 2e6f}};
  got.clear();
  bvh.query(far[0], far[1], got);
  CHECK(got.empty());
  // bounds() holds every triangle and is tight.
  float lo[3], hi[3];
  bvh.bounds(lo, hi);
  bool tight = true;
  for (int k = 0; k < 3; ++k) {
    float l = std::numeric_limits<float>::infinity(), h = -l;
    for (const auto& t : triangles) {
      const auto b = boundsOf(t);
      l = std::min(l, b.lo[k]);
      h = std::max(h, b.hi[k]);
    }
    tight = tight && lo[k] == l && hi[k] == h;
  }
  CHECK(tight);
  // Every triangle is reachable by its own bounds, and triangle() gives it back unchanged.
  bool reachable = true;
  for (std::uint32_t i = 0; i < triangles.size(); i += 7) {
    const auto b = boundsOf(triangles[i]);
    got.clear();
    bvh.query(b.lo, b.hi, got);
    reachable = reachable && std::find(got.begin(), got.end(), i) != got.end() && bvh.triangle(i) == triangles[i];
  }
  CHECK(reachable);
  // Deterministic: the same triangles give the same answers in the same order.
  TriangleBvh again;
  again.build(triangles);
  bool same = true;
  for (unsigned q = 0; q < 100; ++q) {
    float a[3], b[3];
    randomBox(rng, 1100, .05f, 400, a, b);
    std::vector<std::uint32_t> x, y;
    bvh.query(a, b, x);
    again.query(a, b, y);
    same = same && x == y;
  }
  CHECK(same);
  std::printf("  20,004 random triangles built in %.1f ms\n", built);
}

void bvhDegenerateInput() {
  // 1,000 copies of one triangle: every centre coincides, and the tree still halves.
  const Triangle t{0, 0, 0, 1, 0, 0, 0, 1, 0};
  std::vector<Triangle> same(1000, t);
  TriangleBvh bvh;
  bvh.build(same);
  std::vector<std::uint32_t> got;
  const float lo[3]{.5f, .5f, 0}, hi[3]{.6f, .6f, 0};
  bvh.query(lo, hi, got);
  CHECK(got.size() == 1000);
  CHECK(queryMatches(bvh, same, lo, hi));
  // Triangles with a coordinate that is not finite are kept, never returned and outside bounds().
  const float nan = std::numeric_limits<float>::quiet_NaN(), inf = std::numeric_limits<float>::infinity();
  std::vector<Triangle> mixed{{nan, 0, 0, 1, 0, 0, 0, 1, 0}, t, {0, 0, 0, inf, 0, 0, 0, 1, 0}, {2, 2, 2, 3, 2, 2, 2, 3, 2}};
  bvh.build(mixed);
  CHECK(bvh.size() == 4);
  got.clear();
  const float all[2][3]{{-inf, -inf, -inf}, {inf, inf, inf}};
  bvh.query(all[0], all[1], got);
  std::sort(got.begin(), got.end());
  CHECK(got == (std::vector<std::uint32_t>{1, 3}));
  float blo[3], bhi[3];
  bvh.bounds(blo, bhi);
  CHECK(blo[0] == 0 && blo[2] == 0 && bhi[0] == 3 && bhi[2] == 2);
  CHECK(std::isnan(bvh.triangle(0)[0]));
  // Only non-finite triangles: nothing to query.
  bvh.build({{nan, nan, nan, nan, nan, nan, nan, nan, nan}});
  CHECK(bvh.size() == 1);
  got.clear();
  bvh.query(all[0], all[1], got);
  CHECK(got.empty());
  bvh.bounds(blo, bhi);
  CHECK(blo[0] == 0 && bhi[0] == 0);
  // A query box that is not a number finds nothing, as brute force says.
  bvh.build(same);
  got.clear();
  const float nanBox[3]{nan, nan, nan};
  bvh.query(nanBox, hi, got);
  CHECK(got.empty());
  // A build replaces the previous triangles.
  bvh.build({{10, 10, 10, 11, 10, 10, 10, 11, 10}});
  CHECK(bvh.size() == 1);
  got.clear();
  bvh.query(lo, hi, got);
  CHECK(got.empty());
}

void bvhMillions() {
  Rng rng{987654321};
  constexpr unsigned count = 2000000;
  std::vector<Triangle> triangles;
  triangles.reserve(count);
  for (unsigned i = 0; i < count; ++i) triangles.push_back(randomTriangle(rng, 2000, .5f, 40));
  TriangleBvh bvh;
  // The builds are compared in the processor time of this thread: beside other programs it waits for its turn, and a clock
  // on the wall would count that too.
  double cpu = mmd::threadCpuMs();
  bvh.build(triangles);
  const double built = mmd::threadCpuMs() - cpu;
  auto start = std::chrono::steady_clock::now();
  CHECK(bvh.size() == count);
  // Finger-sized and room-sized boxes against brute force.
  const auto bounds = boundsOf(triangles);
  bool all = true;
  std::size_t found = 0;
  start = std::chrono::steady_clock::now();
  for (unsigned q = 0; q < 200; ++q) {
    float lo[3], hi[3];
    randomBox(rng, 2000, 10, 300, lo, hi);
    std::vector<std::uint32_t> got;
    bvh.query(lo, hi, got);
    found += got.size();
    std::sort(got.begin(), got.end());
    all = all && std::adjacent_find(got.begin(), got.end()) == got.end() && got == bruteForce(bounds, lo, hi);
  }
  CHECK(all);
  CHECK(found > 200 * 20); // dense enough that the comparison means something
  // Query time alone, for small boxes.
  std::size_t small = 0;
  start = std::chrono::steady_clock::now();
  std::vector<std::uint32_t> got;
  for (unsigned q = 0; q < 100000; ++q) {
    float lo[3], hi[3];
    randomBox(rng, 2000, 1, 8, lo, hi);
    got.clear();
    bvh.query(lo, hi, got);
    small += got.size();
  }
  const double queried = msSince(start);
  std::printf("  2,000,000 triangles: built in %.0f ms; 200 boxes matched brute force (%zu hits); 100,000 "
              "finger-sized queries in %.0f ms (%zu hits)\n",
              built, found, queried, small);
  // A quarter of the triangles builds in about a quarter of the time: n log n gives a ratio near 4.4, a quadratic
  // build 16.
  std::vector<Triangle> quarter(triangles.begin(), triangles.begin() + count / 4);
  cpu = mmd::threadCpuMs();
  bvh.build(std::move(quarter));
  const double quarterBuilt = mmd::threadCpuMs() - cpu;
  std::printf("  500,000 triangles: built in %.0f ms (ratio %.2f)\n", quarterBuilt, built / quarterBuilt);
  CHECK(built < 8 * quarterBuilt + 50);
  CHECK(built < 20000);
}

void bvhOverTheRoom() {
  const auto map = readMap(fixture::build(fixture::room()));
  TriangleBvh bvh;
  bvh.build(map.triangles);
  CHECK(bvh.size() == map.triangles.size());
  // Above the displacement: only its triangles.
  const float lo[3]{205, 205, .5f}, hi[3]{235, 235, 3};
  std::vector<std::uint32_t> got;
  bvh.query(lo, hi, got);
  CHECK(!got.empty());
  bool displacement = true;
  for (const auto i : got) displacement = displacement && map.kinds[i] == kMapDisplacement;
  CHECK(displacement);
  CHECK(queryMatches(bvh, map.triangles, lo, hi));
  // A box on the floor's top face finds the floor's top triangles.
  const float flo[3]{-10, -10, -1}, fhi[3]{10, 10, 1};
  got.clear();
  bvh.query(flo, fhi, got);
  bool floor = !got.empty();
  for (const auto i : got) floor = floor && map.kinds[i] == kMapBrushFace;
  CHECK(floor);
  CHECK(queryMatches(bvh, map.triangles, flo, fhi));
  float blo[3], bhi[3];
  bvh.bounds(blo, bhi);
  CHECK(blo[0] == -1056 && blo[1] == -1056 && blo[2] == -64 && bhi[0] == 1056 && bhi[1] == 1056 && bhi[2] == 512);
}

// The game's way in: a worker reads the map and builds its tree, and says how it ended.
void preparedOnAWorker() {
  auto& state = shared();
  const auto finished = [&] {
    for (int i = 0; i < 5000 && state.mapState.load() == 1; ++i) std::this_thread::sleep_for(std::chrono::milliseconds(1));
    return state.mapState.load();
  };
  const auto bytes = fixture::build(fixture::room(fixture::kLayouts[0].first, fixture::kLayouts[0].second));
  const auto plain = readMap(bytes);
  state.mapState = 1;
  prepareMap(bytes);
  CHECK(finished() == 2);
  const auto map = std::atomic_load(&state.map);
  CHECK(map && map->bvh.size() == plain.triangles.size() && map->geometry.props.size() == plain.props.size());
  state.mapState = 1;
  prepareMap({1, 2, 3});
  CHECK(finished() == 3);
  CHECK(!state.mapError.empty());
  std::atomic_store(&state.map, std::shared_ptr<const MapData>());
  state.mapState = 0;
}

struct Test {
  const char* name;
  void (*run)();
};
}

int main() {
  const Test tests[]{{"room counts and kinds", roomCountsAndKinds},
                     {"brush faces point out and cover their brush", brushFacesPointOutAndCover},
                     {"brush edge cases", brushEdgeCases},
                     {"displacement winding", displacementWinding},
                     {"static props", staticProps},
                     {"LZMA lumps", lzmaLumps},
                     {"collectMap equals the whole file", collectEqualsWholeFile},
                     {"budgets", budgets},
                     {"malformed input", malformedInput},
                     {"stop requests", stopRequests},
                     {"prepared on a worker", preparedOnAWorker},
                     {"BVH empty and single", bvhEmptyAndSingle},
                     {"BVH random against brute force", bvhRandomAgainstBruteForce},
                     {"BVH degenerate input", bvhDegenerateInput},
                     {"BVH millions", bvhMillions},
                     {"BVH over the room", bvhOverTheRoom}};
  for (const auto& test : tests) {
    const auto before = failures;
    const auto start = std::chrono::steady_clock::now();
    try {
      test.run();
    } catch (const std::exception& e) {
      ++failures;
      std::printf("FAIL %s: unexpected exception: %s\n", test.name, e.what());
    } catch (...) {
      ++failures;
      std::printf("FAIL %s: unexpected exception\n", test.name);
    }
    std::printf("%s %s (%.0f ms)\n", failures == before ? "ok  " : "FAIL", test.name, msSince(start));
    std::fflush(stdout);
  }
  std::printf("%lld checks, %d failed\n", checks, failures);
  return failures ? 1 : 0;
}
