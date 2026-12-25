// The colour of a character's own skin, for the layer beneath a hole where the model has nothing (damage.hpp Skin): a small
// even patch on the texture of a part named for the skin, else for the face, found once a model on a worker thread.
#include "cache_png.hpp"
#include "damage.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <future>
#include <map>
#include <mutex>
#include <span>
#include <stdexcept>
#include <string>
#include <utility>

namespace mmd::damage {
namespace {
std::string small(std::string_view s) {
    std::string out(s);
    for (char& c : out) if (c >= 'A' && c <= 'Z') c = char(c - 'A' + 'a');
    return out;
}
bool has(const std::string& name, std::initializer_list<const char*> words) {
    return std::any_of(words.begin(), words.end(), [&](const char* w) { return name.find(w) != std::string::npos; });
}
// How surely a part's texture shows skin: 3 named for the skin, 2 for the face, 1 for the body, 0 not.
int skinNamed(const std::string& part) {
    const std::string n = small(part);
    // What lies on a face or in it, and its painted shadows, have colours of their own.
    if (has(n, {"eye", "brow", "lash", "mouth", "teeth", "tooth", "tongue", "blush", "shadow", "hair", "nail", "iris", "pupil", "tear", "mask",
                "\xe7\x9b\xae" /* 目 */, "\xe7\x9c\xbc" /* 眼 */, "\xe7\x9e\xb3" /* 瞳 */, "\xe7\x9c\x89" /* 眉 */, "\xe7\x9d\xab" /* 睫 */,
                "\xe5\x8f\xa3" /* 口 */, "\xe5\x98\xb4" /* 嘴 */, "\xe6\xad\xaf" /* 歯 */, "\xe9\xbd\xbf" /* 齿 */, "\xe9\xbd\x92" /* 齒 */,
                "\xe7\x89\x99" /* 牙 */, "\xe8\x88\x8c" /* 舌 */, "\xe5\xbd\xb1" /* 影 */, "\xe8\xa1\xa8\xe6\x83\x85" /* 表情 */,
                "\xe7\x85\xa7\xe3\x82\x8c" /* 照れ */, "\xe8\xb5\xa4\xe9\x9d\xa2" /* 赤面 */, "\xe6\xb6\x99" /* 涙 */, "\xe6\xb3\xaa" /* 泪 */,
                "\xe6\xb7\x9a" /* 淚 */, "\xe9\xab\xaa" /* 髪 */, "\xe5\x8f\x91" /* 发 */, "\xe9\xab\xae" /* 髮 */, "\xe7\x94\xb2" /* 甲 */,
                "\xe9\x9d\xa2\xe5\x85\xb7" /* 面具 */, "\xe4\xbb\xae\xe9\x9d\xa2" /* 仮面 */})) return 0;
    if (has(n, {"skin", "\xe8\x82\x8c" /* 肌 */, "\xe7\x9a\xae\xe8\x82\xa4" /* 皮肤 */, "\xe7\x9a\xae\xe8\x86\x9a" /* 皮膚 */,
                "\xe7\xb4\xa0\xe4\xbd\x93" /* 素体 */, "\xed\x94\xbc\xeb\xb6\x80" /* 피부 */})) return 3;
    if (has(n, {"face", "\xe8\x84\xb8" /* 脸 */, "\xe8\x87\x89" /* 臉 */, "\xe9\xa2\x9c" /* 颜 */, "\xe9\xa1\x8f" /* 顏 */, "\xe9\xa1\x94" /* 顔 */,
                "\xec\x96\xbc\xea\xb5\xb4" /* 얼굴 */})) return 2;
    if (has(n, {"body", "\xe8\xba\xab\xe4\xbd\x93" /* 身体 */, "\xe8\xba\xab\xe9\xab\x94" /* 身體 */, "\xe4\xbd\x93" /* 体 */, "\xe9\xab\x94" /* 體 */})) return 1;
    return 0;
}

struct Texels {
    DecodedPng image;
    const unsigned char* at(int x, int y) const {
        x = ((x % image.width) + image.width) % image.width;
        y = ((y % image.height) + image.height) % image.height;
        return image.pixels.get() + (size_t(y) * size_t(image.width) + size_t(x)) * 4;
    }
};
// The mean colour of a square of texels, and how far the furthest of them is from it; false where some is not solid.
bool square(const Texels& t, float u, float v, int half, std::array<float, 3>& mean, float& uneven) {
    const int cx = int(std::floor(u * float(t.image.width))), cy = int(std::floor(v * float(t.image.height)));
    double sum[3] = {};
    for (int y = -half; y <= half; ++y) for (int x = -half; x <= half; ++x) {
        const unsigned char* p = t.at(cx + x, cy + y);
        if (p[3] < 200) return false;
        for (int k = 0; k < 3; ++k) sum[k] += p[k];
    }
    const double count = double(half * 2 + 1) * double(half * 2 + 1);
    for (int k = 0; k < 3; ++k) mean[size_t(k)] = float(sum[k] / count);
    uneven = 0;
    for (int y = -half; y <= half; ++y) for (int x = -half; x <= half; ++x) {
        const unsigned char* p = t.at(cx + x, cy + y);
        for (int k = 0; k < 3; ++k) uneven = std::max(uneven, std::abs(float(p[k]) - mean[size_t(k)]));
    }
    return true;
}

// Skin has the colours of people's skin, light or dark: red before green before blue, and not grey. A name can lie: tights are
// painted on many a "lower body skin".
bool likeSkin(const std::array<uint8_t, 3>& c) {
    const int r = c[0], g = c[1], b = c[2];
    return r + 6 >= g && g + 12 >= b && (r - b >= 10 || r >= 215);
}

struct Place { float u, v, area; };
// The patch on one part's texture: false when that cannot be read. u and v are a place on the part either way.
bool patchOn(const std::vector<Place>& places, const std::string& texture, const fs::path& folder, Skin& out) {
    const Place* widest = &places[0];
    for (const auto& place : places) if (place.area > widest->area) widest = &place;
    out.u = widest->u; out.v = widest->v; out.du = out.dv = 1.f / 2048; out.measured = false;
    if (folder.empty() || texture.empty()) return false;
    try {
        const auto png = readFile(folder / (texture + ".png"));
        Texels texels;
        int width = 0, height = 0;
        if (!pngHeader(png, width, height)) return false;
        LoadBudget budget(uint64_t(width) * uint64_t(height) * 4, "A character's skin");
        texels.image = decodeCachedPng(png, "skin");
        // The colour most of the part has: the middle one of each channel.
        std::array<std::vector<float>, 3> channels;
        for (const auto& place : places) {
            std::array<float, 3> mean; float uneven;
            if (square(texels, place.u, place.v, 1, mean, uneven)) for (size_t k = 0; k < 3; ++k) channels[k].push_back(mean[k]);
        }
        if (channels[0].size() < 8) return false;
        std::array<float, 3> usual;
        for (size_t k = 0; k < 3; ++k) { auto& c = channels[k]; std::nth_element(c.begin(), c.begin() + std::ptrdiff_t(c.size() / 2), c.end()); usual[k] = c[c.size() / 2]; }
        // The most even square of that colour.
        const int half = std::clamp(std::min(width, height) / 256, 2, 8);
        float least = 1e30f;
        for (const auto& place : places) {
            std::array<float, 3> mean; float uneven;
            if (!square(texels, place.u, place.v, half, mean, uneven)) continue;
            float cost = uneven * uneven * .5f;
            for (size_t k = 0; k < 3; ++k) cost += (mean[k] - usual[k]) * (mean[k] - usual[k]);
            if (cost >= least) continue;
            least = cost;
            out.u = place.u; out.v = place.v;
            for (size_t k = 0; k < 3; ++k) out.colour[k] = uint8_t(std::lround(mean[k]));
            out.measured = true;
        }
        if (out.measured) { out.du = (float(half) - .5f) / float(width); out.dv = (float(half) - .5f) / float(height); }
    } catch (const std::exception&) {}   // no texture, or no room for it
    return out.measured;
}

Skin findSkin(const Model& m, const fs::path& folder) {
    Skin out;
    btVector3 lo(1e30f, 1e30f, 1e30f), hi = -lo;
    for (const auto& v : m.vertices) if (std::isfinite(v.position.length2())) { lo.setMin(v.position); hi.setMax(v.position); }
    const btVector3 size = hi - lo;
    const float widest = std::max({size.x(), size.y(), size.z()});
    if (!(widest > 0) || !std::isfinite(widest)) return out;
    out.middle = (lo + hi) * .5f;
    out.scale = 2.f / widest;
    auto areaOf = [&](size_t t) {
        const unsigned a = m.indices[t * 3], b = m.indices[t * 3 + 1], c = m.indices[t * 3 + 2];
        if (a >= m.vertices.size() || b >= m.vertices.size() || c >= m.vertices.size()) return 0.f;
        const float area = (m.vertices[b].position - m.vertices[a].position).cross(m.vertices[c].position - m.vertices[a].position).length();
        return std::isfinite(area) ? area : 0.f;
    };
    auto triangles = [&](const Material& r) { return std::pair<size_t, size_t>{r.first / 3, std::min((size_t(r.first) + r.count) / 3, m.indices.size() / 3)}; };
    struct Candidate { int part, named; double area; };
    std::vector<Candidate> candidates;
    for (size_t p = 0; p < m.materials.size(); ++p) {
        const auto& r = m.materials[p];
        const int named = skinNamed(r.name);
        if (!named || !(r.alpha > .0001f) || tearableByDefault(r.name, false)) continue;
        double area = 0;
        const auto [first, last] = triangles(r);
        for (size_t t = first; t < last; ++t) area += areaOf(t);
        if (area > 0) candidates.push_back({int(p), named, area});
    }
    std::sort(candidates.begin(), candidates.end(), [](const Candidate& a, const Candidate& b) {
        return a.named != b.named ? a.named > b.named : a.area != b.area ? a.area > b.area : a.part < b.part; });
    // The first whose texture shows something like skin; a character that has none of that colour keeps its own.
    Skin fallback;
    int tried = 0;
    for (const auto& candidate : candidates) {
        // Places all over the part, as many on each piece of its surface as its size asks.
        std::vector<Place> places;
        const double step = candidate.area / 1200;
        double along = 0, next = step * .5;
        const auto [first, last] = triangles(m.materials[size_t(candidate.part)]);
        for (size_t t = first; t < last; ++t) {
            const float area = areaOf(t);
            along += area;
            if (!(along >= next)) continue;
            next = std::max(next + step, along);
            const auto &a = m.vertices[m.indices[t * 3]].uv, &b = m.vertices[m.indices[t * 3 + 1]].uv, &c = m.vertices[m.indices[t * 3 + 2]].uv;
            const Place place{(a[0] + b[0] + c[0]) / 3, (a[1] + b[1] + c[1]) / 3, area};
            if (std::isfinite(place.u) && std::isfinite(place.v) && std::abs(place.u) < 4096 && std::abs(place.v) < 4096) places.push_back(place);
        }
        if (places.empty()) continue;
        Skin found = out;
        found.part = candidate.part;
        if (patchOn(places, m.materials[size_t(candidate.part)].base, folder, found) && likeSkin(found.colour)) return found;
        if (fallback.part < 0 || (found.measured && !fallback.measured)) fallback = found;
        if (++tried >= 4) break;
    }
    return fallback;
}

struct Found { std::weak_ptr<const Model> model; std::shared_future<std::shared_ptr<const Skin>> skin; };
std::mutex skinMutex;
std::map<const Model*, Found> skins;
fs::path skinFolder;
}

std::array<float, 2> Skin::at(const btVector3& rest) const {
    // Two slanted directions, so no wall of a body stands edge-on to both.
    const btVector3 p = (rest - middle) * scale;
    return {u + du * std::clamp((p.x() + .37f * p.z()) * .7f, -1.f, 1.f), v + dv * std::clamp((p.y() + .53f * p.z()) * .6f, -1.f, 1.f)};
}

void setTextureFolder(const fs::path& folder) { std::lock_guard lock(skinMutex); skinFolder = folder; }

std::shared_ptr<const Skin> skinOf(const std::shared_ptr<Model>& model) {
    if (!model) return nullptr;
    std::lock_guard lock(skinMutex);
    for (auto it = skins.begin(); it != skins.end();) { if (it->second.model.expired()) it = skins.erase(it); else ++it; }
    auto& found = skins[model.get()];
    if (!found.skin.valid()) {
        found.model = model;
        found.skin = std::async(std::launch::async, [keep = std::shared_ptr<const Model>(model), folder = skinFolder]() mutable {
            const auto held = std::exchange(keep, nullptr);
            return std::shared_ptr<const Skin>(std::make_shared<Skin>(findSkin(*held, folder))); }).share();
    }
    return found.skin.wait_for(std::chrono::seconds(0)) == std::future_status::ready ? found.skin.get() : nullptr;
}

void forgetSkins() {
    std::map<const Model*, Found> old;
    { std::lock_guard lock(skinMutex); old.swap(skins); }
}   // each waits for its worker here
}
