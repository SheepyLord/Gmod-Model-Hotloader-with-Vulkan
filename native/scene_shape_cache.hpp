#pragma once
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <stdexcept>
#include <utility>
#include <vector>

namespace mmd {
struct SceneGeometry;

// Reserve space for the next immutable snapshot. This never limits the number
// of objects published. Before the first interest box all bodies are eligible.
class SceneFrameReservation {
public:
    size_t initial(size_t total, bool unrestricted) const {
        return std::min(total, unrestricted ? std::max(next, size_t{1024}) : next);
    }
    void record(size_t count, size_t capacity) {
        // Keep a large allocation only while needed. For ordinary scenes leave
        // room for growth and avoid shrinking between two bursts of activity.
        const auto wanted = count > 1024 ? capacity : std::clamp(count * 2, size_t{16}, size_t{1024});
        if (wanted >= next || next > 1024 || ++quieter >= 32) {
            next = wanted;
            quieter = 0;
        }
    }
private:
    size_t next = 1024;
    unsigned quieter = 0;
};

// The server checks every VPhysics object on every capture. Retain the same
// geometry by object identity, but keep the records together in the order
// first encountered. The next object is usually at the next row. Reordering,
// removals and duplicates fall back to a bucket lookup. Only indices cross a
// vector move. The engine pointers here are keys and are never dereferenced.
class SceneShapeCache {
public:
    struct Shape {
        uint64_t id;
        void* collide;
        float radius;
        std::shared_ptr<SceneGeometry> geometry;
    };

    void begin(size_t count) {
        used = 0;
        if (++generation == 0) {
            for (auto& row : rows) row.seen = 0;
            generation = 1;
        }
        if (rows.empty()) rows.reserve(std::min(count, size_t{1024}));
    }

    // Mark even a temporarily hidden object as present. The result is valid
    // until the next insertion, erasure or end of this capture.
    Shape* find(void* object) {
        if (rows.empty()) return nullptr;
        const auto i = used < rows.size() && rows[used].object == object ? used : link(object);
        if (i == NoRow) return nullptr;
        auto& row = rows[i];
        if (row.seen != generation) {
            row.seen = generation;
            ++used;
        }
        return &row.shape;
    }

    Shape* insert(void* object, Shape shape) {
        if (rows.size() >= heads.size() / 2) grow();
        if (link(object) != NoRow) throw std::logic_error("Duplicate scene shape");
        auto& head = heads[bucket(object)];
        rows.push_back({object, head, generation, std::move(shape)});
        head = uint32_t(rows.size() - 1);
        ++used;
        return &rows.back().shape;
    }

    void erase(void* object) {
        if (rows.empty()) return;
        auto& edge = link(object);
        const auto i = edge;
        if (i == NoRow) return;
        if (rows[i].seen == generation) --used;
        edge = rows[i].next;
        if (i != rows.size() - 1) {
            // Repair the incoming edge before moving the last record. It may
            // share the same bucket as the one that just left.
            link(rows.back().object) = i;
            rows[i] = std::move(rows.back());
        }
        rows.pop_back();
    }

    void finish() {
        if (used == rows.size()) return;
        if (used == 0) { clear(); return; }
        for (size_t i = 0; i < rows.size();) {
            if (rows[i].seen == generation) ++i;
            else erase(rows[i].object);
        }
    }

    void clear() {
        std::vector<Row>().swap(rows);
        std::vector<uint32_t>().swap(heads);
        used = 0;
    }
    size_t size() const { return rows.size(); }

private:
    // captureSecondaryScene accepts at most 100,000 objects. At most the old
    // and new sets coexist before finish, so even their union fits in uint32_t.
    static constexpr uint32_t NoRow = std::numeric_limits<uint32_t>::max();
    struct Row {
        void* object;
        uint32_t next;
        uint32_t seen;
        Shape shape;
    };
    std::vector<Row> rows;
    std::vector<uint32_t> heads;
    uint32_t generation = 0;
    size_t used = 0;

    size_t bucket(void* object) const {
        const auto mixed = reinterpret_cast<uintptr_t>(object) * 0x9e3779b97f4a7c15ULL;
        return (mixed >> 32) & (heads.size() - 1);
    }
    // The head or next index referring to the object, or the end of its chain.
    uint32_t& link(void* object) {
        auto* edge = &heads[bucket(object)];
        while (*edge != NoRow && rows[*edge].object != object) edge = &rows[*edge].next;
        return *edge;
    }
    void grow() {
        heads.assign(std::max(size_t{32}, heads.size() * 2), NoRow);
        for (uint32_t i = 0; i < rows.size(); ++i) {
            auto& head = heads[bucket(rows[i].object)];
            rows[i].next = head;
            head = i;
        }
    }
};
}
