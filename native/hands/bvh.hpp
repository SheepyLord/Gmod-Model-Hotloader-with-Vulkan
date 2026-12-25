#pragma once
// Physical fingers: a static bounding-volume hierarchy over triangles (a, b, c corners as 9 floats, any units), for
// box queries such as the drawn world near a finger chain (map.hpp). Plain C++20.
#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace mmd::hands {
class TriangleBvh {
public:
  static constexpr std::size_t kLeafSize = 4;
  // Takes ownership. Median splits on the axis where the triangles' box centres spread most, ties broken by index,
  // so the same triangles give the same tree on every standard library; O(n log n). A triangle with a non-finite
  // coordinate is kept (triangle(), size()) but never returned by query(), nor counted in bounds(). Throws
  // std::length_error from 2^32 - 1 triangles on (indices are 32-bit).
  void build(std::vector<std::array<float, 9>> triangles);
  // Appends every triangle index whose bounds (the per-axis minimum and maximum of its corners) overlap [lo, hi],
  // boundaries included, each once; out is not cleared. Exactly the brute-force answer. Safe from several threads
  // at once while nobody builds.
  void query(const float lo[3], const float hi[3], std::vector<std::uint32_t>& out) const;
  const std::array<float, 9>& triangle(std::uint32_t index) const; // throws std::out_of_range past size()
  std::size_t size() const;                                         // triangles given to build()
  void bounds(float lo[3], float hi[3]) const;                      // of every queryable triangle; zeros when none

private:
  struct Node {
    float lo[3], hi[3];
    std::uint32_t first; // a leaf's first position in order_; an inner node's left child (the right one follows it)
    std::uint32_t count; // a leaf's triangles; 0 for an inner node
  };
  std::vector<std::array<float, 9>> triangles_;
  std::vector<std::uint32_t> order_; // triangle indices, leaf by leaf
  std::vector<Node> nodes_;          // nodes_[0] is the root; empty when nothing is queryable
};
}
