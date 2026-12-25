// Physical fingers: a Source map (VBSP 19-21) read into triangles and static-prop placements (map.hpp).
//
// Adapted from glass/native/bsp.cpp, the broken-glass module of the RTX package (the RTX Remix loader repository's
// own MIT code, with its tests). Kept: the selective range collection (collectMap is collect_bsp_collision), the
// header checks with Left 4 Dead 2's directory order, LZMA lumps with their size charged to the budget before
// inflating, the world model's node/leaf walk with its work budget, MASK_SOLID_BRUSHONLY (no clips, no water), the
// double-precision hull clipping and the glass reader's rules for which brush becomes a hull, displacements of
// powers 2-4 with their holes, the sprp game lump of versions 4-11 with its record cap across entries, and every
// byte, record, point and coordinate budget (coordinates within +/-131072). Changed:
// - namespace mmd::hands, MapError in place of nl::glass::Error, camelCase names;
// - a solid world brush becomes its faces as triangles instead of a convex hull: for each of its planes, the hull
//   points lying on that plane, ordered around the plane normal and fanned, so each face is wound counter-clockwise
//   seen from outside; repeated planes, edges, points and slivers (under 1e-4 square units) make no face;
// - water volumes are not read (fingers are not stopped by water);
// - a displacement's triangles are wound with its face's normal side (the plane of its face record; the glass
//   reader built two-sided meshes and never looked);
// - every static prop is returned, solid or not, with its skin;
// - one budget of 4,000,000 triangles for the whole map. It replaces the glass reader's displacement limit (a third
//   of its 2,097,152-point budget, 699,050 triangles), which a terrain map with more than 1,365 power-4
//   displacements would pass; the hull-point budget for brushes stays.
#include "map.hpp"
#include "lzma/LzmaDec.h"
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstdlib>
#include <utility>

namespace mmd::hands {
namespace {
using Bytes = std::span<const std::uint8_t>;
using Buffer = std::vector<std::uint8_t>;

constexpr std::size_t kMaxRecords = 32768;             // static-prop records; accepted brushes (glass kMaxStaticBodies)
constexpr std::size_t kMaxHullPoints = 256;            // points of one brush's hull
constexpr std::size_t kMaxMapPoints = 2 * 1024 * 1024; // hull points of every brush together
constexpr std::size_t kMaxClipWork = 32 * 1024 * 1024; // sides squared, summed over the brushes clipped
// Compiled maps give each world leaf its own range of the leaf-brush lump, so a real map's walk visits at most that
// lump's 2,097,152 references once. Leaves sharing one crafted range could multiply it to 2^36 visits (glass R19).
constexpr std::size_t kMaxLeafBrushVisits = 4 * 2097152;
constexpr float kCoordinateLimit = kMapCoordinateLimit;
constexpr std::array<unsigned, 15> kCollisionLumps{1, 3, 5, 7, 10, 12, 13, 14, 17, 18, 19, 26, 33, 35, 48};
constexpr unsigned kGameLump = 35;
constexpr std::uint32_t kVbsp = 0x50534256, kSprp = 0x73707270, kLzmaMagic = 0x414d5a4c;
constexpr std::uint32_t kSolidContents = 0x400b; // MASK_SOLID_BRUSHONLY: solid, window, grate, moveable
constexpr unsigned kRemoveTag = 1u << 5;         // a displacement triangle tagged as a hole
// Hull points closer than kMergeDistance are one point (the glass reader's merge, compared squared). A merged point
// may lie that far off the planes of the points it stands for, so a face takes the hull points within 1.5 times it
// of its plane, plus a share of the coordinates' size for rounding far from the origin.
constexpr double kMergeDistance = 1e-3, kMergeDistanceSquared = 1e-6;
constexpr double kMinFaceArea = 1e-4;     // square units: smaller faces are slivers, edges or points
constexpr double kMinTriangleArea = 1e-6; // square units, once the corners are rounded to floats

void need(bool condition, const char* text) {
  if (!condition) throw MapError(text);
}
void range(std::size_t size, std::size_t at, std::size_t length) {
  need(at <= size && length <= size - at, "BSP range outside file/lump");
}
Bytes slice(Bytes b, std::size_t at, std::size_t size) {
  range(b.size(), at, size);
  return b.subspan(at, size);
}
std::uint32_t u32(Bytes b, std::size_t at) {
  const auto s = slice(b, at, 4);
  return std::uint32_t(s[0]) | (std::uint32_t(s[1]) << 8) | (std::uint32_t(s[2]) << 16) | (std::uint32_t(s[3]) << 24);
}
std::int32_t i32(Bytes b, std::size_t at) { return std::bit_cast<std::int32_t>(u32(b, at)); }
unsigned u16(Bytes b, std::size_t at) {
  const auto s = slice(b, at, 2);
  return s[0] | (unsigned(s[1]) << 8);
}
unsigned u8(Bytes b, std::size_t at) { return slice(b, at, 1)[0]; }

struct V3 {
  float x = 0, y = 0, z = 0;
  V3 operator+(V3 b) const { return {x + b.x, y + b.y, z + b.z}; }
  V3 operator-(V3 b) const { return {x - b.x, y - b.y, z - b.z}; }
  V3 operator*(float s) const { return {x * s, y * s, z * s}; }
  float dot(V3 b) const { return x * b.x + y * b.y + z * b.z; }
  V3 cross(V3 b) const { return {y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x}; }
  float length() const { return std::sqrt(dot(*this)); }
  bool valid(float bound = kCoordinateLimit) const {
    return std::isfinite(x) && std::isfinite(y) && std::isfinite(z) && std::abs(x) <= bound && std::abs(y) <= bound &&
      std::abs(z) <= bound;
  }
};
struct D3 {
  double x = 0, y = 0, z = 0;
  D3 operator+(D3 b) const { return {x + b.x, y + b.y, z + b.z}; }
  D3 operator-(D3 b) const { return {x - b.x, y - b.y, z - b.z}; }
  D3 operator*(double s) const { return {x * s, y * s, z * s}; }
  double dot(D3 b) const { return x * b.x + y * b.y + z * b.z; }
  D3 cross(D3 b) const { return {y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x}; }
};
D3 widen(V3 v) { return {v.x, v.y, v.z}; }
V3 narrow(D3 v) { return {static_cast<float>(v.x), static_cast<float>(v.y), static_cast<float>(v.z)}; }
// Source halfspaces: normal.dot(point) <= distance; the normal points out of the solid.
struct Plane {
  V3 normal;
  float distance = 0;
};

float f32(Bytes b, std::size_t at) {
  const auto v = std::bit_cast<float>(u32(b, at));
  need(std::isfinite(v), "nonfinite BSP number");
  return v;
}
V3 vec(Bytes b, std::size_t at) {
  const V3 v{f32(b, at), f32(b, at + 4), f32(b, at + 8)};
  need(v.valid(), "BSP vector out of bounds");
  return v;
}
std::size_t count(Bytes b, std::size_t stride, std::size_t limit) {
  need(b.size() % stride == 0 && b.size() / stride <= limit, "bad BSP record count/stride");
  return b.size() / stride;
}
void* lzmaAlloc(ISzAllocPtr, std::size_t n) { return std::malloc(n); }
void lzmaFree(ISzAllocPtr, void* p) { std::free(p); }
const ISzAlloc kLzmaAllocator{lzmaAlloc, lzmaFree};

struct Entry {
  std::uint32_t offset, length, version, expanded;
};
using Directory = std::array<Entry, 64>;
Directory directory(Bytes header, std::size_t fileSize) {
  need(header.size() >= kMapHeaderBytes && u32(header, 0) == kVbsp, "invalid VBSP header");
  const auto version = u32(header, 4);
  need(version >= 19 && version <= 21, "unsupported BSP version (expected 19-21)");
  // Left 4 Dead 2's version 21 stores each entry as version, offset, length; the entity lump's entry tells which.
  const bool swapped = version == 21 && u32(header, 8) < kMapHeaderBytes && u32(header, 12) >= kMapHeaderBytes;
  Directory entries{};
  for (std::size_t i = 0; i < entries.size(); ++i) {
    const auto at = 8 + i * 16;
    auto& e = entries[i];
    e = {u32(header, at + (swapped ? 4 : 0)), u32(header, at + (swapped ? 8 : 4)), u32(header, at + (swapped ? 0 : 8)),
         u32(header, at + 12)};
    need(!e.length || e.offset >= kMapHeaderBytes, "BSP lump overlaps header");
    range(fileSize, e.offset, e.length);
  }
  return entries;
}
void charge(std::size_t& used, std::size_t bytes, const char* message) {
  need(bytes <= kMaxMapBytes - used, message);
  used += bytes;
}
std::size_t lzmaSize(Bytes b, std::size_t length, std::size_t expected, std::size_t budget) {
  need(b.size() >= 17 && u32(b, 0) == kLzmaMagic, "invalid BSP LZMA header");
  const auto size = u32(b, 4), packed = u32(b, 8);
  need(size > 0 && size <= 128 * 1024 * 1024 && (!expected || expected == size) && packed == length - 17,
       "BSP LZMA size limit/mismatch");
  // The declared size is checked against what is left of the map's expansion budget before the output exists, so
  // the cap bounds the allocation itself, not only the total after it (glass GL-01, R19).
  need(size <= budget, "expanded BSP collision data limit");
  need(b[12] < 9 * 5 * 5 && u32(b, 13) <= 64 * 1024 * 1024, "BSP LZMA property/dictionary limit");
  return size;
}
Buffer decompress(Bytes b, std::size_t expected, std::size_t budget) {
  const auto size = lzmaSize(b, b.size(), expected, budget);
  const auto packed = u32(b, 8);
  Buffer out(size);
  SizeT dst = out.size(), src = packed;
  ELzmaStatus status = LZMA_STATUS_NOT_SPECIFIED;
  const auto result =
    LzmaDecode(out.data(), &dst, b.data() + 17, &src, b.data() + 12, 5, LZMA_FINISH_END, &status, &kLzmaAllocator);
  need(result == SZ_OK && dst == size && src == packed &&
         (status == LZMA_STATUS_FINISHED_WITH_MARK || status == LZMA_STATUS_MAYBE_FINISHED_WITHOUT_MARK),
       "corrupt BSP LZMA");
  return out;
}
std::size_t gameDirectorySize(Bytes prefix, std::size_t length) {
  const auto entries = u32(prefix, 0);
  need(entries <= 128 && 4 + std::size_t(entries) * 16 <= length, "BSP game-lump directory");
  return 4 + std::size_t(entries) * 16;
}
void checkPropEntry(unsigned flags, unsigned version) {
  need(version >= 4 && version <= 11 && !(flags & ~1u), "unsupported static-prop game lump");
}
std::size_t propPackedSize(Bytes header, std::size_t length) {
  const auto packed = std::size_t(u32(header, 8)) + 17;
  // Source variants store either the packed or the original length in the directory.
  need(length == packed || length == u32(header, 4), "compressed static-prop directory size mismatch");
  return packed;
}
void writeU32(Buffer& b, std::size_t at, std::uint32_t v) {
  for (unsigned i = 0; i < 4; ++i) b[at + i] = static_cast<std::uint8_t>(v >> (8 * i));
}

// Plans the compact image before allocating it: the validated ranges are read, then readMap decodes them. Only a
// compressed game directory is decoded early: its sprp entries name further ranges by absolute file offsets.
class CollisionFile {
public:
  CollisionFile(std::size_t fileSize, const MapReadAt& reader) : size(fileSize), readAt(reader) {}
  struct PropRange {
    std::size_t field, offset, length;
  };
  std::size_t size;
  const MapReadAt& readAt;
  std::size_t stored = 0, expanded = 0;
  std::vector<PropRange> props;
  Buffer propDirectory;

  Buffer read(std::size_t offset, std::size_t length) const {
    range(size, offset, length);
    Buffer bytes(length);
    if (length) readAt(offset, bytes);
    return bytes;
  }
  void store(std::size_t length) { charge(stored, length, "BSP stored collision data exceeds 256 MiB"); }
  void expand(std::size_t length) { charge(expanded, length, "expanded BSP collision data limit"); }
  std::size_t decodedSize(const Entry& e, Bytes prefix) const {
    if (prefix.size() >= 4 && u32(prefix, 0) == kLzmaMagic)
      return lzmaSize(prefix, e.length, e.expanded, kMaxMapBytes - expanded);
    need(!e.expanded, "BSP collision lump has unsupported compression");
    return e.length;
  }
  void planGame(const Entry& e) {
    const auto prefix = read(e.offset, std::min(e.length, 17u));
    if (prefix.empty()) {
      need(!e.expanded, "BSP collision lump has unsupported compression");
      return;
    }
    const auto decoded = decodedSize(e, prefix);
    Buffer dir;
    const bool compressed = prefix.size() >= 4 && u32(prefix, 0) == kLzmaMagic;
    if (compressed) {
      store(e.length);
      const auto bytes = decompress(read(e.offset, e.length), decoded, kMaxMapBytes - expanded);
      expand(bytes.size());
      const auto n = gameDirectorySize(bytes, bytes.size());
      dir.assign(bytes.begin(), bytes.begin() + static_cast<std::ptrdiff_t>(n));
    } else {
      dir = read(e.offset, gameDirectorySize(prefix, e.length));
    }
    propDirectory.resize(4);
    for (std::size_t at = 4; at < dir.size(); at += 16) {
      if (u32(dir, at) != kSprp) continue;
      const auto flags = u16(dir, at + 4);
      checkPropEntry(flags, u16(dir, at + 6));
      const auto offset = u32(dir, at + 8), length = u32(dir, at + 12);
      std::size_t bytes = length;
      if (flags & 1) {
        const auto header = read(offset, 17);
        bytes = propPackedSize(header, length);
        expand(lzmaSize(header, bytes, 0, kMaxMapBytes - expanded));
      }
      range(size, offset, bytes);
      store(bytes);
      expand(bytes); // the compact, uncompressed game lump contains these stored bytes
      props.push_back({propDirectory.size() + 8, offset, bytes});
      propDirectory.insert(propDirectory.end(), dir.begin() + static_cast<std::ptrdiff_t>(at),
                           dir.begin() + static_cast<std::ptrdiff_t>(at + 16));
    }
    writeU32(propDirectory, 0, static_cast<std::uint32_t>(props.size()));
    if (!compressed) {
      store(propDirectory.size());
      expand(propDirectory.size());
    }
  }
};

struct Lump {
  Bytes bytes;
  unsigned version = 0;
  Buffer owned;
};
class Reader {
public:
  Reader(Bytes input, std::stop_token token) : file(input), stop(std::move(token)) {
    live();
    need(file.size() <= kMapHeaderBytes + kMaxMapBytes, "BSP input size limit");
    const auto entries = directory(file, file.size());
    for (const unsigned i : kCollisionLumps) {
      live();
      const auto& e = entries[i];
      auto& l = lumps[i];
      l.version = e.version;
      l.bytes = slice(file, e.offset, e.length);
      if (e.length >= 4 && u32(l.bytes, 0) == kLzmaMagic) {
        l.owned = inflate(l.bytes, e.expanded);
        l.bytes = l.owned;
      } else {
        need(!e.expanded, "BSP collision lump has unsupported compression");
        charge(charged, l.bytes.size(), "expanded BSP collision data limit");
      }
    }
  }
  // Inflates within what is left of the budget; the check precedes the allocation (decompress).
  Buffer inflate(Bytes packed, std::size_t expected) {
    auto out = decompress(packed, expected, kMaxMapBytes - charged);
    charged += out.size();
    return out;
  }
  Bytes get(unsigned n) const { return lumps[n].bytes; }
  // A requested stop ends the import between bounded units of work.
  void live() const {
    if (stop.stop_requested()) throw MapError("map import cancelled");
  }

  Bytes file;
  std::array<Lump, 64> lumps;
  std::stop_token stop;
  // Bytes of collision data counted against kMaxMapBytes: each collision lump, whether a slice of the file or
  // inflated, plus every inflated static-prop game lump (glass GL-01, R19).
  std::size_t charged = 0;
};

void emit(MapGeometry& out, V3 a, V3 b, V3 c, std::uint8_t kind) {
  need(out.triangles.size() < kMaxMapTriangles, "map triangle limit");
  out.triangles.push_back({a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z});
  out.kinds.push_back(kind);
}

// The glass reader's hull rules (glass valid_hull), on the float points it would have kept.
bool validHull(const std::vector<V3>& p) {
  if (p.size() < 4 || p.size() > kMaxHullPoints) return false;
  for (auto v : p)
    if (!v.valid()) return false;
  // Find a line, a plane, then a point off that plane. Avoid O(n^4) degenerate input.
  const auto a = p.front();
  V3 line{}, normal{};
  for (auto v : p)
    if ((v - a).length() > line.length()) line = v - a;
  if (line.length() < .001f) return false;
  for (auto v : p)
    if (line.cross(v - a).length() > normal.length()) normal = line.cross(v - a);
  if (normal.length() < .00001f) return false;
  for (auto v : p)
    if (std::abs(normal.dot(v - a)) / normal.length() > .001f) return true;
  return false;
}
// The glass reader's brush_hull, keeping the double-precision points for the faces: a seed square on each plane
// clipped by every plane, points merged when closer than kMergeDistance. False when the glass reader refuses it.
bool brushHull(const std::vector<Plane>& planes, std::vector<D3>& vertices) {
  vertices.clear();
  if (planes.size() < 4 || planes.size() > 64) return false;
  std::vector<D3> poly, next; // reused: the same arithmetic as the glass reader, without an allocation per clip
  for (const auto& face : planes) {
    if (!face.normal.valid(1.01f) || !std::isfinite(face.distance) || std::abs(face.distance) > kCoordinateLimit ||
        face.normal.length() < .99f || face.normal.length() > 1.01f)
      return false;
    const auto n = widen(face.normal);
    const D3 axis = std::abs(n.z) < .8 ? D3{0, 0, 1} : D3{0, 1, 0};
    auto u = axis.cross(n);
    u = u * (1 / std::sqrt(u.dot(u)));
    const auto v = n.cross(u);
    const auto center = n * (face.distance / n.dot(n));
    const double extent = double(kCoordinateLimit) * 4;
    poly.assign({center + u * extent + v * extent, center - u * extent + v * extent, center - u * extent - v * extent,
                 center + u * extent - v * extent});
    for (const auto& clip : planes) {
      const auto cn = widen(clip.normal);
      next.clear();
      for (std::size_t i = 0; i < poly.size(); ++i) {
        const auto a = poly[i], b = poly[(i + 1) % poly.size()];
        const double da = cn.dot(a) - clip.distance, db = cn.dot(b) - clip.distance;
        const bool ina = da <= 1e-7, inb = db <= 1e-7;
        if (ina) next.push_back(a);
        if (ina != inb) next.push_back(a + (b - a) * std::clamp(da / (da - db), 0.0, 1.0));
      }
      poly.swap(next);
      if (poly.empty()) break;
    }
    for (auto p : poly) {
      if (std::abs(p.x) > kCoordinateLimit || std::abs(p.y) > kCoordinateLimit || std::abs(p.z) > kCoordinateLimit)
        return false;
      bool duplicate = false;
      for (auto q : vertices)
        if ((p - q).dot(p - q) < kMergeDistanceSquared) {
          duplicate = true;
          break;
        }
      if (!duplicate) {
        vertices.push_back(p);
        if (vertices.size() > kMaxHullPoints) return false;
      }
    }
  }
  std::vector<V3> hull;
  hull.reserve(vertices.size());
  for (auto p : vertices) hull.push_back(narrow(p));
  return validHull(hull);
}
// A brush's faces: for each plane, the hull points on it, ordered around its normal and fanned.
void emitFaces(const std::vector<Plane>& planes, const std::vector<D3>& hull, MapGeometry& out) {
  double scale = 1;
  for (const auto& v : hull) scale = std::max({scale, std::abs(v.x), std::abs(v.y), std::abs(v.z)});
  const double tolerance = 1.5 * kMergeDistance + scale * 1e-9;
  std::vector<std::pair<double, std::size_t>> ring;
  ring.reserve(hull.size());
  for (std::size_t i = 0; i < planes.size(); ++i) {
    const auto n = widen(planes[i].normal);
    const double d = planes[i].distance;
    // A side repeating an earlier side's plane adds no second face. (The normals' difference, not their dot product:
    // a float-normalized oblique normal is unit length only to about 1e-7.)
    bool repeated = false;
    for (std::size_t j = 0; j < i && !repeated; ++j) {
      const auto apart = n - widen(planes[j].normal);
      repeated = apart.dot(apart) < 1e-10 && std::abs(d - double(planes[j].distance)) <= tolerance;
    }
    if (repeated) continue;
    ring.clear();
    D3 centre;
    for (std::size_t k = 0; k < hull.size(); ++k)
      if (std::abs(n.dot(hull[k]) - d) <= tolerance) {
        ring.push_back({0.0, k});
        centre = centre + hull[k];
      }
    if (ring.size() < 3) continue; // a bevel plane touching an edge or a corner
    centre = centre * (1.0 / double(ring.size()));
    // (u, w, n) is right-handed, so increasing angles run counter-clockwise seen from outside, where n points.
    const D3 axis = std::abs(n.z) < .8 ? D3{0, 0, 1} : D3{0, 1, 0};
    auto u = axis.cross(n);
    u = u * (1 / std::sqrt(u.dot(u)));
    const auto w = n.cross(u);
    for (auto& [angle, index] : ring) {
      const auto q = hull[index] - centre;
      angle = std::atan2(q.dot(w), q.dot(u));
    }
    std::sort(ring.begin(), ring.end());
    const auto& a = hull[ring[0].second];
    double area = 0;
    for (std::size_t j = 1; j + 1 < ring.size(); ++j)
      area += (hull[ring[j].second] - a).cross(hull[ring[j + 1].second] - a).dot(n);
    if (area * .5 < kMinFaceArea) continue;
    const auto fa = narrow(a);
    for (std::size_t j = 1; j + 1 < ring.size(); ++j) {
      const auto fb = narrow(hull[ring[j].second]), fc = narrow(hull[ring[j + 1].second]);
      const auto side = (widen(fb) - widen(fa)).cross(widen(fc) - widen(fa));
      const double twice = std::sqrt(side.dot(side));
      // Rounded to floats, a triangle keeps an area and faces its plane's way; a sliver far from the origin may not.
      if (twice < 2 * kMinTriangleArea || side.dot(n) < .9 * twice * std::sqrt(n.dot(n))) continue;
      emit(out, fa, fb, fc, kMapBrushFace);
    }
  }
}

void readBrushes(Reader& r, MapGeometry& out) {
  const auto planes = r.get(1), sides = r.get(19), brushes = r.get(18), nodes = r.get(5), leaves = r.get(10),
             refs = r.get(17), models = r.get(14);
  const auto np = count(planes, 20, 1048576), ns = count(sides, 8, 1048576), nb = count(brushes, 12, 262144),
             nn = count(nodes, 32, 1048576);
  need(r.lumps[10].version <= 1, "unsupported BSP leaf version");
  const std::size_t leafStride = r.lumps[10].version == 0 ? 56 : 32;
  const auto nl = count(leaves, leafStride, 1048576), nr = count(refs, 2, 2097152);
  need(count(models, 48, 65536) > 0, "BSP has no world model");
  // Model 0's tree: every brush a world leaf references (entity brush models have trees of their own).
  std::vector<std::int32_t> stack{i32(models, 36)};
  std::vector<bool> seenNodes(nn), seenLeaves(nl), used(nb);
  std::size_t visits = 0;
  while (!stack.empty()) {
    r.live();
    const auto node = stack.back();
    stack.pop_back();
    if (node >= 0) {
      const auto index = static_cast<std::size_t>(node);
      need(index < nn, "BSP world node index");
      need(!seenNodes[index], "BSP world node cycle/shared child");
      seenNodes[index] = true;
      stack.push_back(i32(nodes, index * 32 + 4));
      stack.push_back(i32(nodes, index * 32 + 8));
    } else {
      const auto leaf = static_cast<std::size_t>(-std::int64_t(node) - 1);
      need(leaf < nl, "BSP world leaf index");
      if (seenLeaves[leaf]) continue;
      seenLeaves[leaf] = true;
      const auto first = u16(leaves, leaf * leafStride + 24), number = u16(leaves, leaf * leafStride + 26);
      need(first <= nr && number <= nr - first, "BSP leaf brush range");
      need(number <= kMaxLeafBrushVisits - visits, "BSP leaf brush reference work limit");
      visits += number;
      for (unsigned j = 0; j < number; ++j) {
        const auto index = u16(refs, (std::size_t(first) + j) * 2);
        need(index < nb, "BSP brush index");
        used[index] = true;
      }
    }
  }
  std::size_t total = 0, work = 0, hulls = 0;
  std::vector<Plane> p;
  std::vector<D3> hull;
  for (std::size_t b = 0; b < nb; ++b) {
    r.live();
    const auto contents = u32(brushes, b * 12 + 8);
    if (!used[b] || !(contents & kSolidContents)) continue;
    const auto first = u32(brushes, b * 12), number = u32(brushes, b * 12 + 4);
    need(first <= ns && number <= ns - first, "BSP brush side range");
    // A brush that cannot become a hull (too few or many sides, a bad plane, a sliver) is skipped: real maps carry a
    // few (gm_construct does), and one lost brush costs less than the whole world.
    if (number < 4 || number > 64) {
      ++out.skippedBrushes;
      continue;
    }
    work += std::size_t(number) * number;
    need(work <= kMaxClipWork, "BSP brush clipping work limit");
    p.clear();
    bool usable = true;
    for (std::size_t j = 0; j < number; ++j) {
      const auto index = u16(sides, (first + j) * 8);
      need(index < np, "BSP brush plane index");
      const auto n = vec(planes, std::size_t(index) * 20);
      const auto d = f32(planes, std::size_t(index) * 20 + 12), len = n.length();
      if (!(len > .99f && len < 1.01f && std::abs(d) <= kCoordinateLimit)) {
        usable = false;
        break;
      }
      p.push_back({n * (1 / len), d / len});
    }
    if (!usable || !brushHull(p, hull)) {
      ++out.skippedBrushes;
      continue;
    }
    total += hull.size();
    need(total <= kMaxMapPoints && hulls < kMaxRecords, "BSP brush geometry limit");
    ++hulls;
    // A hull whose faces are all slivers (a brush a few thousandths of a unit across) adds nothing: skipped too.
    const auto before = out.triangles.size();
    emitFaces(p, hull, out);
    if (out.triangles.size() > before) ++out.brushes;
    else ++out.skippedBrushes;
  }
}

void readDisplacements(Reader& r, MapGeometry& out) {
  const auto planes = r.get(1), infos = r.get(26), dv = r.get(33), faces = r.get(7), edges = r.get(12),
             se = r.get(13), vertices = r.get(3), models = r.get(14), tags = r.get(48);
  const auto ni = count(infos, 176, 65536);
  if (!ni) return;
  const auto np = count(planes, 20, 1048576), nv = count(dv, 20, 2097152), nf = count(faces, 56, 1048576),
             ne = count(edges, 4, 2097152), nse = count(se, 4, 4194304), nvert = count(vertices, 12, 2097152),
             nt = count(tags, 2, 4194304);
  const auto firstface = u32(models, 40), numfaces = u32(models, 44);
  need(firstface <= nf && numfaces <= nf - firstface, "BSP world face range");
  std::vector<V3> grid;
  for (std::size_t i = 0; i < ni; ++i) {
    r.live();
    const auto at = i * 176;
    if (!(u32(infos, at + 32) & kSolidContents)) continue;
    const auto face = u16(infos, at + 36);
    if (face < firstface || face - firstface >= numfaces) continue;
    const auto power = u32(infos, at + 20);
    need(power >= 2 && power <= 4, "unsupported displacement power");
    const unsigned side = (1u << power) + 1, size = side * side, tris = (side - 1) * (side - 1) * 2;
    const auto start = u32(infos, at + 12), tstart = u32(infos, at + 16);
    need(start <= nv && size <= nv - start && (!nt || (tstart <= nt && tris <= nt - tstart)),
         "BSP displacement vertex/tag range");
    const std::size_t record = std::size_t(face) * 56;
    need(face < nf && u16(faces, record + 8) == 4, "displacement requires quad face");
    const auto first = u32(faces, record + 4);
    need(first <= nse && 4 <= nse - first, "displacement surfedge range");
    std::array<V3, 4> quad;
    for (unsigned q = 0; q < 4; ++q) {
      const auto e = i32(se, (std::size_t(first) + q) * 4);
      const auto index = static_cast<std::size_t>(e < 0 ? -std::int64_t(e) : std::int64_t(e));
      need(index < ne, "displacement edge index");
      const auto v = u16(edges, index * 4 + (e < 0 ? 2 : 0));
      need(v < nvert, "displacement vertex index");
      quad[q] = vec(vertices, std::size_t(v) * 12);
    }
    // The face's normal side: its plane's normal, reversed when the face lies on the plane's back.
    const auto planeIndex = u16(faces, record);
    need(planeIndex < np, "displacement face plane index");
    auto normal = widen(vec(planes, std::size_t(planeIndex) * 20));
    if (u8(faces, record + 2)) normal = normal * -1;
    const auto origin = vec(infos, at);
    unsigned nearest = 0;
    for (unsigned q = 1; q < 4; ++q)
      if ((quad[q] - origin).length() < (quad[nearest] - origin).length()) nearest = q;
    need((quad[nearest] - origin).length() < 1, "displacement start position not a face corner");
    // The grid's columns run from the start corner towards corner nearest+3, its rows towards corner nearest+1. The
    // glass reader's order below winds every triangle against the cross product of those two directions; it is
    // reversed when that is the back of the face, and kept when the quad stands on edge to its plane.
    const auto p0 = widen(quad[nearest]), p1 = widen(quad[(nearest + 3) % 4]), p2 = widen(quad[(nearest + 2) % 4]),
               p3 = widen(quad[(nearest + 1) % 4]);
    const auto wound = (p2 - p0).cross(p3 - p1) * -1;
    const bool flip = wound.dot(normal) < -1e-3 * std::sqrt(wound.dot(wound) * normal.dot(normal));
    grid.assign(size, V3{});
    for (unsigned y = 0; y < side; ++y)
      for (unsigned x = 0; x < side; ++x) {
        const float u = float(x) / float(side - 1), v = float(y) / float(side - 1);
        // Source's fast (column) index walks 0 -> 3; rows walk 0 -> 1.
        const auto base = quad[nearest] * ((1 - u) * (1 - v)) + quad[(nearest + 3) % 4] * (u * (1 - v)) +
          quad[(nearest + 2) % 4] * (u * v) + quad[(nearest + 1) % 4] * ((1 - u) * v);
        const auto atv = (std::size_t(start) + std::size_t(y) * side + x) * 20;
        grid[y * side + x] = base + vec(dv, atv) * f32(dv, atv + 12);
        need(grid[y * side + x].valid(), "displacement position out of bounds");
      }
    unsigned tri = 0;
    auto add = [&](unsigned a, unsigned b, unsigned c) {
      // SURFACE is not set by all compilers (gm_construct has none). REMOVE is the hole flag.
      if (!nt || !(u16(tags, (std::size_t(tstart) + tri) * 2) & kRemoveTag)) {
        if ((grid[b] - grid[a]).cross(grid[c] - grid[a]).length() > 1e-5f) {
          if (flip) emit(out, grid[a], grid[c], grid[b], kMapDisplacement);
          else emit(out, grid[a], grid[b], grid[c], kMapDisplacement);
        }
      }
      ++tri;
    };
    for (unsigned y = 0; y + 1 < side; ++y)
      for (unsigned x = 0; x + 1 < side; ++x) {
        const unsigned a = y * side + x, b = a + 1, c = a + side, d = c + 1;
        if ((x + y) & 1) {
          add(a, c, b);
          add(b, c, d);
        } else {
          add(a, c, d);
          add(a, d, b);
        }
      }
    ++out.displacements;
  }
}

void readProps(Reader& r, MapGeometry& out) {
  const auto game = r.get(kGameLump);
  if (game.empty()) return;
  const auto directoryEnd = gameDirectorySize(game, game.size());
  // Real maps carry one 'sprp' entry. Up to 128 entries may alias one payload, so the record cap holds for all
  // entries together, not for each (glass R19).
  std::size_t records = 0;
  for (std::size_t at = 4; at < directoryEnd; at += 16) {
    r.live();
    if (u32(game, at) != kSprp) continue;
    const auto flags = u16(game, at + 4), version = u16(game, at + 6);
    checkPropEntry(flags, version);
    const auto offset = u32(game, at + 8), length = u32(game, at + 12);
    Bytes data;
    Buffer expanded;
    if (flags & 1) {
      const auto header = slice(r.file, offset, 17);
      const auto packed = propPackedSize(header, length);
      // Charged to the map's expansion budget like a collision lump (glass GL-01, R19).
      expanded = r.inflate(slice(r.file, offset, packed), 0);
      data = expanded;
    } else {
      data = slice(r.file, offset, length);
    }
    const auto models = u32(data, 0);
    need(models <= 4096, "static-prop model count");
    std::vector<std::string> names;
    names.reserve(models);
    for (std::size_t m = 0; m < models; ++m) {
      const auto name = slice(data, 4 + m * 128, 128);
      const auto end = std::find(name.begin(), name.end(), std::uint8_t(0));
      need(end != name.end(), "unterminated static-prop model name");
      std::string s;
      for (auto c = name.begin(); c != end; ++c) s.push_back(static_cast<char>(*c));
      need(s.size() > 11 && s.starts_with("models/") && s.ends_with(".mdl") && s.find("..") == s.npos &&
             s.find(':') == s.npos && s.find('\\') == s.npos,
           "unsafe static-prop model name");
      names.push_back(std::move(s));
    }
    auto cursor = 4 + std::size_t(models) * 128;
    const auto leaves = u32(data, cursor);
    cursor += 4;
    need(leaves <= 2097152, "static-prop leaf count");
    (void)slice(data, cursor, std::size_t(leaves) * 2);
    cursor += std::size_t(leaves) * 2;
    const auto props = u32(data, cursor);
    cursor += 4;
    need(props <= kMaxRecords - records, "static-prop count");
    records += props;
    if (!props) {
      need(cursor == data.size(), "unexpected empty static-prop payload");
      continue;
    }
    const auto stride = (data.size() - cursor) / props;
    need((data.size() - cursor) % props == 0 && stride >= 56 && stride <= 80 && stride % 4 == 0 &&
           (version != 11 || stride == 80),
         "unsupported static-prop record stride");
    for (std::size_t n = 0; n < props; ++n) {
      const auto pos = cursor + n * stride;
      const auto model = u16(data, pos + 24);
      need(model < names.size(), "static-prop model index");
      const auto origin = vec(data, pos), angles = vec(data, pos + 12);
      const float scale = version == 11 ? f32(data, pos + 76) : 1;
      need(scale > 0 && scale <= 16, "static-prop scale limit");
      // Every version 4-11 record holds origin, angles, model, first leaf, leaf count, solid, flags, then the skin.
      MapStaticProp prop;
      prop.model = names[model];
      prop.origin[0] = origin.x;
      prop.origin[1] = origin.y;
      prop.origin[2] = origin.z;
      prop.angles[0] = angles.x;
      prop.angles[1] = angles.y;
      prop.angles[2] = angles.z;
      prop.scale = scale;
      prop.solid = u8(data, pos + 30);
      prop.skin = i32(data, pos + 32);
      out.props.push_back(std::move(prop));
    }
  }
}
}

std::vector<std::uint8_t> collectMap(std::size_t fileSize, const MapReadAt& readAt) {
  CollisionFile file(fileSize, readAt);
  auto header = file.read(0, kMapHeaderBytes);
  const auto entries = directory(header, fileSize);
  std::size_t length = kMapHeaderBytes;
  for (const unsigned i : kCollisionLumps) {
    if (i == kGameLump) continue;
    const auto& e = entries[i];
    file.store(e.length);
    file.expand(file.decodedSize(e, file.read(e.offset, std::min(e.length, 17u))));
    length += e.length;
  }
  file.planGame(entries[kGameLump]);
  const auto gameStart = length;
  length += file.propDirectory.size();
  for (const auto& prop : file.props) length += prop.length;
  need(length - kMapHeaderBytes <= kMaxMapBytes, "BSP stored collision data exceeds 256 MiB");

  // Keep the version and map revision. Emit the ordinary directory order even for Left 4 Dead 2's version 21.
  std::fill(header.begin() + 8, header.begin() + 8 + 64 * 16, std::uint8_t(0));
  header.resize(length);
  auto output = std::span(header);
  std::size_t cursor = kMapHeaderBytes;
  auto entry = [&](unsigned i, std::size_t offset, std::size_t bytes, std::uint32_t expanded) {
    const std::size_t at = 8 + 16 * std::size_t(i);
    writeU32(header, at, static_cast<std::uint32_t>(offset));
    writeU32(header, at + 4, static_cast<std::uint32_t>(bytes));
    writeU32(header, at + 8, entries[i].version);
    writeU32(header, at + 12, expanded);
  };
  for (const unsigned i : kCollisionLumps) {
    if (i == kGameLump) continue;
    const auto& e = entries[i];
    entry(i, cursor, e.length, e.expanded);
    if (e.length) readAt(e.offset, output.subspan(cursor, e.length));
    cursor += e.length;
  }
  entry(kGameLump, gameStart, length - gameStart, 0);
  cursor += file.propDirectory.size();
  for (const auto& prop : file.props) {
    writeU32(file.propDirectory, prop.field, static_cast<std::uint32_t>(cursor));
    if (prop.length) readAt(prop.offset, output.subspan(cursor, prop.length));
    cursor += prop.length;
  }
  std::copy(file.propDirectory.begin(), file.propDirectory.end(),
            header.begin() + static_cast<std::ptrdiff_t>(gameStart));
  return header;
}

MapGeometry readMap(std::span<const std::uint8_t> bytes, std::stop_token stop) {
  Reader reader(bytes, std::move(stop));
  MapGeometry map;
  readBrushes(reader, map);
  readDisplacements(reader, map);
  readProps(reader, map);
  // Structural errors refuse the map; single brushes that cannot become a hull do not.
  return map;
}
}
