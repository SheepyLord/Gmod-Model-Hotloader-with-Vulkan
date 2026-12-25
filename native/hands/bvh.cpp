// Physical fingers: the static triangle BVH (bvh.hpp).
#include "bvh.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <utility>

namespace mmd::hands {
namespace {
// Every split halves its range and a range of at most kLeafSize triangles is a leaf, so a tree over fewer than 2^32
// triangles is at most 31 levels deep. The query's stack holds one pending sibling per level, plus two children.
constexpr unsigned kStackDepth = 64;
struct Box {
  float lo[3], hi[3];
};
Box boxOf(const std::array<float, 9>& t) {
  Box b{};
  for (int k = 0; k < 3; ++k) {
    b.lo[k] = std::min(std::min(t[k], t[3 + k]), t[6 + k]);
    b.hi[k] = std::max(std::max(t[k], t[3 + k]), t[6 + k]);
  }
  return b;
}
bool overlaps(const float alo[3], const float ahi[3], const float blo[3], const float bhi[3]) {
  return alo[0] <= bhi[0] && ahi[0] >= blo[0] && alo[1] <= bhi[1] && ahi[1] >= blo[1] && alo[2] <= bhi[2] &&
    ahi[2] >= blo[2];
}
bool finite(const std::array<float, 9>& t) {
  for (const float v : t)
    if (!std::isfinite(v)) return false;
  return true;
}
// A queryable triangle while building: its bounds and index move together, so the splits read memory in order.
struct Item {
  Box box;
  std::uint32_t index;
};
float centre(const Item& item, int axis) { return .5f * item.box.lo[axis] + .5f * item.box.hi[axis]; }
}

void TriangleBvh::build(std::vector<std::array<float, 9>> triangles) {
  if (triangles.size() >= std::numeric_limits<std::uint32_t>::max())
    throw std::length_error("TriangleBvh: too many triangles");
  // Built aside and moved in at the end, so a failed build (out of memory) leaves the previous tree.
  std::vector<Item> items;
  {
    std::size_t queryable = 0;
    for (const auto& t : triangles) queryable += finite(t) ? 1 : 0;
    items.reserve(queryable);
  }
  for (std::size_t i = 0; i < triangles.size(); ++i)
    if (finite(triangles[i])) items.push_back({boxOf(triangles[i]), static_cast<std::uint32_t>(i)});
  std::vector<std::uint32_t> order(items.size());
  std::vector<Node> nodes;
  if (!items.empty()) {
    // A split range holds more than kLeafSize triangles and halves, so every leaf but a lone root holds at least
    // two: fewer nodes than triangles.
    nodes.reserve(items.size());
    struct Task {
      std::uint32_t node, begin, end;
    };
    std::vector<Task> tasks{{0, 0, static_cast<std::uint32_t>(items.size())}};
    nodes.push_back({});
    while (!tasks.empty()) {
      const auto task = tasks.back();
      tasks.pop_back();
      Node node{};
      float low[3], high[3]; // of the triangles' box centres
      for (int k = 0; k < 3; ++k) {
        node.lo[k] = low[k] = std::numeric_limits<float>::infinity();
        node.hi[k] = high[k] = -std::numeric_limits<float>::infinity();
      }
      for (auto i = task.begin; i < task.end; ++i)
        for (int k = 0; k < 3; ++k) {
          const auto& item = items[i];
          node.lo[k] = std::min(node.lo[k], item.box.lo[k]);
          node.hi[k] = std::max(node.hi[k], item.box.hi[k]);
          low[k] = std::min(low[k], centre(item, k));
          high[k] = std::max(high[k], centre(item, k));
        }
      const auto count = task.end - task.begin;
      if (count <= kLeafSize) {
        std::sort(items.begin() + task.begin, items.begin() + task.end,
                  [](const Item& a, const Item& b) { return a.index < b.index; });
        for (auto i = task.begin; i < task.end; ++i) order[i] = items[i].index;
        node.first = task.begin;
        node.count = count;
        nodes[task.node] = node;
        continue;
      }
      int axis = 0;
      for (int k = 1; k < 3; ++k)
        if (high[k] - low[k] > high[axis] - low[axis]) axis = k;
      // The median by box centre, ties by index: a strict total order, so each half is the same set of triangles
      // on every standard library, even when all the centres coincide.
      const auto mid = task.begin + count / 2;
      std::nth_element(items.begin() + task.begin, items.begin() + mid, items.begin() + task.end,
                       [axis](const Item& a, const Item& b) {
                         const float ca = centre(a, axis), cb = centre(b, axis);
                         return ca < cb || (ca == cb && a.index < b.index);
                       });
      node.first = static_cast<std::uint32_t>(nodes.size());
      node.count = 0;
      nodes[task.node] = node;
      nodes.push_back({});
      nodes.push_back({});
      tasks.push_back({node.first + 1, mid, task.end});
      tasks.push_back({node.first, task.begin, mid});
    }
  }
  triangles_ = std::move(triangles);
  order_ = std::move(order);
  nodes_ = std::move(nodes);
}

void TriangleBvh::query(const float lo[3], const float hi[3], std::vector<std::uint32_t>& out) const {
  if (nodes_.empty()) return;
  std::uint32_t stack[kStackDepth];
  unsigned top = 0;
  stack[top++] = 0;
  while (top) {
    const auto& node = nodes_[stack[--top]];
    // Node bounds are the exact minimum and maximum of their triangles' bounds, so no overlapping triangle is missed.
    if (!overlaps(node.lo, node.hi, lo, hi)) continue;
    if (node.count) {
      for (auto i = node.first, end = node.first + node.count; i < end; ++i) {
        const auto index = order_[i];
        const auto box = boxOf(triangles_[index]);
        if (overlaps(box.lo, box.hi, lo, hi)) out.push_back(index);
      }
    } else {
      stack[top++] = node.first + 1;
      stack[top++] = node.first;
    }
  }
}

const std::array<float, 9>& TriangleBvh::triangle(std::uint32_t index) const {
  if (index >= triangles_.size()) throw std::out_of_range("TriangleBvh::triangle index");
  return triangles_[index];
}

std::size_t TriangleBvh::size() const { return triangles_.size(); }

void TriangleBvh::bounds(float lo[3], float hi[3]) const {
  for (int k = 0; k < 3; ++k) {
    lo[k] = nodes_.empty() ? 0.f : nodes_[0].lo[k];
    hi[k] = nodes_.empty() ? 0.f : nodes_[0].hi[k];
  }
}
}
