// The life layer without the game: a character of a cache folder (data/mmd_hotloader), its carrier's pose at rest or one that
// was recorded, a script of what Lua would say, and pictures of it. For whoever tunes the curves (native/life.cpp): a sheet of
// a hit takes a second instead of a session.
// Usage: mmdhl_life_film <cache> <asset id or its beginning> <script> <folder for the pictures> [--size W H] [--fps N] [--seed N]
//   [--pick n,n,...] (draw only these pictures; all of the time between them is lived all the same)
//   Script, one fact a line, `time what ...`:
//     0   body living            0   mood pain 0.6 fear 0.2      1.2 event hit 0.7 0 1 0 9     (direction x y z, bone)
//     2   look camera 0.8 0      2   look point 40 0 65 0.5 3    2   look nowhere              2   self 11 0.6 2
//     3   hands grip support     3   speak cry 0.9               3   setting feeling 120       3   temper timid 0.8
//     3   reach any 3 4 0.8 (a hand to that bone for so many seconds)
//     0   camera face 30 8 2     0   camera body 130 40 0        0   move walk                 5   end
//     0   lay back|face|left|right|up   (the picture turns with her: only the way down is another)
//     0   camera hand 9 -4 2 (her left one)
//   camera face: so many units in front of the eyes, to her left, above them; body: of the middle of the body.
//   pose <file>: carrier poses as the bench records them, [[time, 58 x (x y z  qx qy qz qw)], ...] in JSON, played in a loop.
// Pictures: frame_00000.png ...; numbers of every frame: life.csv.
// Usage: mmdhl_life_film --asleep <cache> <asset id or its beginning>
//   What one who lies and breathes, her hair asleep, uploads a second, from several distances (4K picture, 120 frames a second).
// Usage: mmdhl_life_film --survey <cache> <file.json> [every n-th [threads]]
//   What life_face.cpp measures on each character of a cache: its expressions and how far they go, its eyes and how far they
//   may turn, and how much of an iris is left for five looks, placed by those limits and turned by the angle alone.
#include "runtime.hpp"
#include "rig.hpp"
#include "life.hpp"
#include "secondary.hpp"
#include "skin_stream.hpp"
#include "cache_png.hpp"
#include "jobs.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <fstream>
#include <iostream>
#include <set>
#include <sstream>
#include <thread>
#include "wide_main.hpp"
#define STB_IMAGE_WRITE_STATIC
#define STB_IMAGE_WRITE_IMPLEMENTATION
#ifdef _MSC_VER
#pragma warning(push,0)
#endif
#include "../vendor/stb/stb_image_write.h"
#ifdef _MSC_VER
#pragma warning(pop)
#endif
using namespace mmd;
namespace {
struct Texture { DecodedPng png; bool there = false, alpha = false, blend = false; };   // as the game's material has it (the manifest)
int OnlyPart = -1;                                           // FILM_ONLY: draw this part alone
btVector3 Up(0, 0, 1);                                       // the picture's, turned with a body that lies
struct Camera { bool face = true; float ahead = 30, left = 8, above = 2, fov = 32; };
struct Line { double at = 0; std::vector<std::string> words; };
struct Picture {
    int w, h;
    std::vector<float> depth, colour;
    Picture(int x, int y) : w(x), h(y), depth(size_t(x) * size_t(y), 1e30f), colour(size_t(x) * size_t(y) * 3) {}
    void clear() { std::fill(depth.begin(), depth.end(), 1e30f); for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) for (int c = 0; c < 3; ++c) colour[(size_t(y) * size_t(w) + size_t(x)) * 3 + size_t(c)] = .34f + .16f * float(y) / float(h); }
    void write(const fs::path& path) const {
        std::vector<unsigned char> out(size_t(w) * size_t(h) * 3);
        for (size_t i = 0; i < out.size(); ++i) out[i] = static_cast<unsigned char>(std::clamp(colour[i], 0.f, 1.f) * 255.f + .5f);
        std::ofstream file(path, std::ios::binary);
        stbi_write_png_to_func([](void* to, void* data, int size) { static_cast<std::ofstream*>(to)->write(static_cast<const char*>(data), size); }, &file, w, h, 3, out.data(), w * 3);
    }
};
// The drawn vertices onto the picture: each part's texture, alpha tested at a half or blended, two lights and a little of the
// surface's own colour, as such faces are drawn.
void draw(Picture& to, const Instance& p, const std::vector<DrawVertex>& v, const std::vector<Texture>& textures, const btVector3& eye, const btVector3& at, float fov) {
    const btVector3 f = (at - eye).normalized(), r = f.cross(Up).normalized(), u = r.cross(f);
    const float zoom = float(to.h) * .5f / std::tan(fov * SIMD_PI / 360), cx = float(to.w) * .5f, cy = float(to.h) * .5f;
    struct Seen { float x, y, z; };
    std::vector<Seen> seen(v.size());
    parallelFor(v.size(), 8192, [&](size_t a, size_t b) { for (size_t i = a; i < b; ++i) { const btVector3 d = btVector3(v[i].x, v[i].y, v[i].z) - eye; const float z = d.dot(f); seen[i] = {cx + d.dot(r) / std::max(z, .01f) * zoom, cy - d.dot(u) / std::max(z, .01f) * zoom, z}; } });
    const btVector3 key = (f * -.8f + u * .5f + r * -.45f).normalized();
    const int bands = 32;
    const auto& m = *p.model;
    parallelFor(size_t(bands), 1, [&](size_t from, size_t till) {
        for (size_t band = from; band < till; ++band) {
            const int y0 = int(band) * to.h / bands, y1 = int(band + 1) * to.h / bands;
            for (int pass = 0; pass < 2; ++pass) for (size_t part = 0; part < m.materials.size(); ++part) {
                const auto& mat = p.snapshot->materials[part]; const auto& tex = textures[part];
                if (mat.alpha <= .001f || (part < p.materialVisible.size() && !p.materialVisible[part]) || (OnlyPart >= 0 && int(part) != OnlyPart)) continue;
                const bool blend = mat.alpha < .98f || tex.blend;
                if (blend != (pass == 1)) continue;
                for (size_t t = mat.first; t + 2 < size_t(mat.first) + mat.count; t += 3) {
                    const unsigned i0 = m.indices[t], i1 = m.indices[t + 1], i2 = m.indices[t + 2];
                    const auto &a = seen[i0], &b = seen[i1], &c = seen[i2];
                    if (a.z < 1 || b.z < 1 || c.z < 1) continue;
                    const float ly = std::min({a.y, b.y, c.y}), hy = std::max({a.y, b.y, c.y});
                    if (hy < float(y0) || ly > float(y1)) continue;
                    const float lx = std::min({a.x, b.x, c.x}), hx = std::max({a.x, b.x, c.x});
                    if (hx < 0 || lx > float(to.w)) continue;
                    const float det = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y);
                    if (std::fabs(det) < 1e-9f || (!mat.twoSided && det < 0)) continue;
                    for (int y = std::max(y0, int(ly)); y <= std::min(y1 - 1, int(hy) + 1); ++y) for (int x = std::max(0, int(lx)); x <= std::min(to.w - 1, int(hx) + 1); ++x) {
                        const float px = float(x) + .5f, py = float(y) + .5f, l0 = ((b.y - c.y) * (px - c.x) + (c.x - b.x) * (py - c.y)) / det, l1 = ((c.y - a.y) * (px - c.x) + (a.x - c.x) * (py - c.y)) / det, l2 = 1 - l0 - l1;
                        if (l0 < 0 || l1 < 0 || l2 < 0) continue;
                        const float iz = l0 / a.z + l1 / b.z + l2 / c.z, z = 1 / iz; auto& d = to.depth[size_t(y) * size_t(to.w) + size_t(x)];
                        if (z >= d + (blend ? .02f : 0.f)) continue;
                        auto lerp = [&](float q0, float q1, float q2) { return (q0 * l0 / a.z + q1 * l1 / b.z + q2 * l2 / c.z) * z; };
                        float rgba[4] = {1, 1, 1, 1};
                        if (tex.there) {
                            const float tu = lerp(v[i0].u, v[i1].u, v[i2].u), tv = lerp(v[i0].v, v[i1].v, v[i2].v);
                            const int w = tex.png.width, h = tex.png.height; const float sx = (tu - std::floor(tu)) * float(w) - .5f, sy = (tv - std::floor(tv)) * float(h) - .5f; const int ix = int(std::floor(sx)), iy = int(std::floor(sy)); const float fx = sx - float(ix), fy = sy - float(iy);
                            for (float& q : rgba) q = 0;
                            for (int k = 0; k < 4; ++k) { const int qx = ((ix + (k & 1)) % w + w) % w, qy = ((iy + (k >> 1)) % h + h) % h; const float weight = (k & 1 ? fx : 1 - fx) * (k >> 1 ? fy : 1 - fy); const auto* q = tex.png.pixels.get() + (size_t(qy) * size_t(w) + size_t(qx)) * 4; for (int e = 0; e < 4; ++e) rgba[e] += weight * float(q[e]) / 255; }
                        }
                        const float alpha = (tex.alpha ? rgba[3] : 1.f) * std::min(1.f, mat.alpha);
                        if (alpha < (blend ? .02f : .5f)) continue;
                        btVector3 n(lerp(v[i0].nx, v[i1].nx, v[i2].nx), lerp(v[i0].ny, v[i1].ny, v[i2].ny), lerp(v[i0].nz, v[i1].nz, v[i2].nz));
                        if (n.length2() > 1e-8f) n.normalize();
                        if (n.dot(f) > 0) n = -n;
                        const float light = .74f + .30f * std::max(0.f, n.dot(key)), mixed = blend ? alpha : 1.f;
                        float* out = &to.colour[(size_t(y) * size_t(to.w) + size_t(x)) * 3];
                        for (int e = 0; e < 3; ++e) out[e] = out[e] * (1 - mixed) + std::min(1.f, rgba[e] * std::min(1.f, float(mat.diffuse[e]) * .6f + .45f)) * light * mixed;
                        if (!blend || alpha > .9f) d = z;
                    }
                }
            }
        }
    });
}
float number(const std::vector<std::string>& w, size_t i, float otherwise) { return i < w.size() ? std::stof(w[i]) : otherwise; }
// The renderer's own way with a character's vertices, without it: three buffers in turn, each brought up to date where it changed.
int asleep(const fs::path& cache, std::string id) {
    if (id.size() < 64) for (const auto& d : fs::directory_iterator(cache / "assets")) if (const auto name = utf8(d.path().filename().wstring()); name.starts_with(id)) { id = name; break; }
    const auto m = loadAsset(cache, id); std::map<std::string, std::vector<StreamSegment>> pictures; StreamScratch scratch; std::vector<StreamChunk> chunks;
    for (size_t k = 0; k < m->materials.size(); ++k) { const auto& p = m->materials[k]; pictures[p.base + "|" + std::to_string(p.alpha) + (p.alpha < 1 ? std::to_string(k) : "")].push_back({p.first, p.count, 0.f, {}}); }
    for (auto& [n, s] : pictures) for (auto& c : streamTopology(*m, *m->streamLayout(), s, 50000, scratch)) chunks.push_back(std::move(c));
    for (float away : {40.f, 80.f, 130.f, 200.f, 400.f}) for (unsigned parts : {unsigned(life::PartBreath), life::partsOf(life::Body::Limp)}) {
        World host; host.streamedSkinning = true; auto& p = host.get(host.create(m, {{"backend", "source"}, {"presentationDriven", true}, {"secondaryCollision", 0}})); p.secondary.reset(); std::vector<btTransform> pose; for (const auto& b : p.sourceRig->bones) pose.push_back(b.rest);
        p.life = std::make_unique<life::InstanceLife>(p, 7); p.life->setBody(life::Body::Limp, parts, 0); auto& all = life::shared(); all = life::Frame{}; all.eyeKnown = true; all.pixels = 1876; all.eye = p.life->anatomy().eyes + p.life->anatomy().forward * away;
        double time = 1; uint64_t frame = 0; size_t written = 0, uploads = 0; struct Slot { std::vector<uint64_t> at; }; std::array<Slot, 3> ring;
        const auto show = [&] { time += 1 / 120.; p.submitPresentationPose(pose, time, ++frame); p.life->step(p, all); p.evaluate(true); p.poseDirty = true; const auto held = p.snapshot ? p.snapshot->sequence : 0; p.publish(time); if (p.snapshot->sequence == held) return;
            auto& slot = ring[p.snapshot->sequence % 3]; size_t now = 0; slot.at.resize(chunks.size(), 0); for (size_t i = 0; i < chunks.size(); ++i) { if (slot.at[i] && slot.at[i] >= p.snapshot->sequence) continue; const StreamChange c = slot.at[i] ? changedRuns(*p.snapshot, *p.snapshot->source->stream, chunks[i], slot.at[i]) : StreamChange{0, chunks[i].runs.size(), 0, chunks[i].vertices}; if (!c) continue; slot.at[i] = p.snapshot->sequence; now += c.vertices; } written += now; uploads += now > 0; };
        for (int k = 0; k < 1200; ++k) show(); written = uploads = 0; for (int k = 0; k < 3600; ++k) show();
        std::cout << "from " << away << " units, " << (parts == life::PartBreath ? "breath alone" : "all she does") << ": " << double(written) * StreamStride / 30 / 1048576 << " MB a second, in " << uploads / 30. << " pictures of 120\n";
    }
    return 0;
}
int survey(const fs::path& cache, const fs::path& out, size_t every, size_t threads) {
    std::vector<std::string> ids; for (const auto& d : fs::directory_iterator(cache / "assets")) ids.push_back(utf8(d.path().filename().wstring()));
    std::sort(ids.begin(), ids.end());
    std::vector<Json> rows(ids.size()); std::atomic<size_t> next{0}, bad{0};
    auto work = [&] {
        for (size_t i; (i = next.fetch_add(every)) < ids.size();) try {
            const auto m = loadAsset(cache, ids[i]); const auto began = std::chrono::steady_clock::now(); const auto f = life::faceOf(*m);
            Json row{{"id", ids[i]}, {"ms", std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count()}, {"vertices", m->vertices.size()}, {"iris", f->iris}, {"lid", f->lid}};
            for (size_t k = 0; k < life::KeyCount; ++k) row["keys"].push_back(f->morph[k] < 0 ? Json(nullptr) : Json{{"name", m->morphNames[size_t(f->morph[k])]}, {"travel", f->travel[k]}, {"closes", f->closes[k]}, {"material", f->material[k]}});
            for (int s = 0; s < 2; ++s) {
                const auto& e = f->eye[s]; Json eye{{"there", e.there}, {"measured", e.measured}, {"width", e.width}, {"height", e.height}, {"lever", e.lever}, {"limit", e.limit}, {"forward", e.forward}};
                const float side = s == 0 ? 1.f : -1.f; const float looks[5][2] = {{20 * side, 0}, {-20 * side, 0}, {0, 10}, {0, 15}, {0, -15}};
                for (const auto& l : looks) for (bool placed : {false, true}) { const auto c = life::checkEye(*m, s, l[0], l[1], placed); eye[placed ? "placed" : "turned"].push_back({c.rest, c.seen, c.cut, c.through}); }
                row["eyes"].push_back(eye);
            }
            rows[i] = std::move(row);
        } catch (const std::exception& e) { ++bad; std::cerr << ids[i] << ": " << e.what() << "\n"; }
    };
    std::vector<std::thread> pool; for (size_t i = 0; i < threads; ++i) pool.emplace_back(work);
    for (auto& t : pool) t.join();
    Json all = Json::array(); for (auto& row : rows) if (!row.is_null()) all.push_back(std::move(row));
    std::ofstream(out, std::ios::binary) << all.dump(); std::cout << all.size() << " characters, " << bad << " unreadable\n";
    return 0;
}
}
int wmain(int argc, wchar_t** argv) { try {
    if (argc >= 4 && std::wstring(argv[1]) == L"--asleep") { const int code = asleep(argv[2], utf8(std::wstring(argv[3]))); shutdownJobs(); return code; }
    if (argc >= 4 && std::wstring(argv[1]) == L"--survey") { const int code = survey(argv[2], argv[3], argc > 4 ? size_t(std::stoul(argv[4])) : 1, argc > 5 ? size_t(std::stoul(argv[5])) : 1); shutdownJobs(); return code; }
    std::set<int> picks; std::vector<std::wstring> plain; int width = 640, height = 720, fps = 30; uint32_t seed = 1;
    for (int i = 1; i < argc; ++i) { const std::wstring a = argv[i]; if (a == L"--size" && i + 2 < argc) { width = std::stoi(argv[i + 1]); height = std::stoi(argv[i + 2]); i += 2; } else if (a == L"--fps" && i + 1 < argc) fps = std::stoi(argv[++i]); else if (a == L"--seed" && i + 1 < argc) seed = uint32_t(std::stoul(argv[++i])); else if (a == L"--pick" && i + 1 < argc) { std::wistringstream list(argv[++i]); for (std::wstring one; std::getline(list, one, L',');) picks.insert(std::stoi(one)); } else plain.push_back(a); }
    setWorkerCount(3);
    if (plain.size() != 4) throw std::runtime_error("Usage: mmdhl_life_film <cache> <asset id> <script> <folder> [--size W H] [--fps N] [--seed N]");
    const fs::path cache = plain[0], folder = plain[3]; std::string id = utf8(plain[1]);
    if (id.size() < 64) for (const auto& d : fs::directory_iterator(cache / "assets")) if (const auto name = utf8(d.path().filename().wstring()); name.starts_with(id)) { id = name; break; }
    auto model = loadAsset(cache, id);
    Json manifest;
    for (const auto& d : fs::directory_iterator(cache / "rigs")) { const auto j = readJson(d.path() / "rig.json"); if (j.value("asset", "") == id) { manifest = j; break; } }
    const auto rig = std::make_shared<const Rig>(manifest.is_null() ? fitRig(*model, Json::object()) : rigFromManifest(manifest));
    std::vector<Texture> textures(model->materials.size()); std::map<std::string, size_t> first;
    parallelFor(textures.size(), 1, [&](size_t a, size_t b) { for (size_t i = a; i < b; ++i) { const auto& name = model->materials[i].base; if (!validId(name)) continue; try { textures[i].png = decodeCachedPng(readFile(cache / "textures" / (name + ".png")), name); textures[i].there = true; } catch (const std::exception& e) { std::cerr << "texture: " << e.what() << "\n"; } } });
    { const auto j = readJson(cache / "assets" / id / "manifest.json"); size_t i = 0; if (j.contains("materials")) for (const auto& m : j["materials"]) if (i < textures.size()) { textures[i].alpha = m.value("alphaTexture", false) || m.value("translucentTexture", false); textures[i].blend = m.value("translucentTexture", false); ++i; } }
    World host; host.streamedSkinning = true;
    auto& p = host.get(host.create(model, {{"backend", "source"}, {"presentationDriven", true}, {"secondaryCollision", 0}}, rig)); p.secondary.reset();
    const auto began = std::chrono::steady_clock::now();
    p.life = std::make_unique<life::InstanceLife>(p, seed);
    const auto& an = p.life->anatomy();
    std::cout << "anatomy " << std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count() << " ms; eyes turn " << an.yaw << " up " << an.raise << " down " << an.lower << (an.eye[0].measured && an.eye[1].measured ? "" : " (not measured)") << ", iris " << an.iris << ", lid " << an.lid << "; look morphs " << an.lookMorphs << "; chest " << an.swell.size() << " bones, " << an.riders.size() << " ride; fingers " << an.fingers[0].size() + an.fingers[1].size() << "\n";
    if (const char* only = std::getenv("FILM_ONLY")) OnlyPart = std::atoi(only);
    if (std::getenv("FILM_PARTS")) for (size_t i = 0; i < model->materials.size(); ++i) { const auto& m = model->materials[i]; std::cout << i << " " << m.name << " count " << m.count << " alpha " << m.alpha << " alphaTexture " << m.alphaTexture << " translucent " << m.translucentTexture << " coverage " << m.alphaCoverage << " soft " << m.softTriangles << " twoSided " << m.twoSided << " texture " << (textures[i].there ? std::to_string(textures[i].png.width) : "none") << "\n"; }
    std::vector<Line> script; { std::ifstream file{fs::path(plain[2])}; std::string text; while (std::getline(file, text)) { std::istringstream words(text); Line l; std::string w; if (!(words >> l.at)) continue; while (words >> w) l.words.push_back(w); if (!l.words.empty()) script.push_back(l); } }
    std::stable_sort(script.begin(), script.end(), [](const Line& a, const Line& b) { return a.at < b.at; });
    double end = 0; for (const auto& l : script) end = std::max(end, l.at);
    fs::create_directories(folder);
    // The arms down, as one who stands: the carrier's pose at rest holds them away from the body.
    std::vector<btTransform> stand; for (const auto& b : rig->bones) stand.push_back(b.rest);
    auto turn = [&](int bone, const btQuaternion& q) { const btVector3 o = stand[size_t(bone)].getOrigin(); std::vector<uint8_t> below(stand.size(), 0); below[size_t(bone)] = 1; for (size_t i = 0; i < stand.size(); ++i) { if (const int q2 = rig->bones[i].parent; q2 >= 0 && below[size_t(q2)]) below[i] = 1; if (below[i]) stand[i] = btTransform(q, o - quatRotate(q, o)) * stand[i]; } };
    for (int s = 0; s < 2; ++s) { const int arm = an.bones.upperArm[s], fore = an.bones.forearm[s]; if (arm < 0 || fore < 0) continue; const btVector3 d = (stand[size_t(fore)].getOrigin() - stand[size_t(arm)].getOrigin()).normalized(), down = (btVector3(0, 0, -1) + an.left * (s ? -.16f : .16f)).normalized(); turn(arm, shortestArcQuat(d, down)); }
    // Places on her skin for the numbers of a breath: on top of the left shoulder, the breastbone, the belly.
    int spots[3] = {-1, -1, -1};
    {
        const auto bind = rigMeshBind(*rig); const float size = an.height / 65; auto of = [&](int bone) { return bone >= 0 ? rig->bones[size_t(bone)].mmd : -2; };
        const btVector3 joint = an.rest[size_t(an.bones.upperArm[0])].getOrigin(), chest = an.rest[size_t(an.bones.spine[3])].getOrigin(), waist = an.rest[size_t(std::max(0, an.bones.spine[1]))].getOrigin(); float best[3] = {1e9f, -1e9f, -1e9f};
        for (size_t i = 0; i < model->vertices.size(); ++i) {
            const auto& v = model->vertices[i]; const btVector3 q = bind * (toSource(v.position) * rig->scale); float trunk = 0, arm = 0;
            for (int k = 0; k < 4; ++k) { if (v.bones[k] < 0) continue; for (int c : {an.bones.spine[1], an.bones.spine[2], an.bones.spine[3]}) if (v.bones[k] == of(c)) trunk += v.weights[k]; for (int c : {an.bones.clavicle[0], an.bones.upperArm[0]}) if (v.bones[k] == of(c)) arm += v.weights[k]; }
            const float side = std::fabs((q - chest).dot(an.left)) / size, up = (q - chest).dot(an.up) / size, low = (q - waist).dot(an.up) / size, ahead = q.dot(an.forward), near_ = (q - joint - an.up * (1.6f * size)).length();
            if (arm > .8f && near_ < best[0]) { best[0] = near_; spots[0] = int(i); }
            if (trunk > .9f && side < .8f && up > .5f && up < 3.5f && ahead > best[1]) { best[1] = ahead; spots[1] = int(i); }
            if (trunk > .6f && side < .8f && low > .3f && low < 2.4f && ahead > best[2]) { best[2] = ahead; spots[2] = int(i); }
        }
        std::cout << "places on the skin: shoulder " << spots[0] << ", breastbone " << spots[1] << ", belly " << spots[2] << "; a 65-unit body is " << size << " times as large\n";
        std::cout << "what breathes: " << an.swell.size() << " bones and " << an.riders.size() << " that ride; the ribs' skin " << an.front[0] << " ahead, " << an.side[0] << " aside; the belly's " << an.front[1] << ", " << an.side[1];
        for (int k = 0; k < 3; ++k) if (spots[k] >= 0) { const auto& v = model->vertices[size_t(spots[k])]; std::cout << "; " << (k == 0 ? "shoulder" : k == 1 ? "breastbone" : "belly") << " hangs on"; for (int i = 0; i < 4; ++i) if (v.bones[i] >= 0 && v.weights[i] > .01f) std::cout << " " << v.bones[i] << "=" << v.weights[i]; }
        std::cout << "; ribs"; for (const auto& b : an.swell) std::cout << " " << b.bone << ":" << int(b.part); std::cout << "\n";
    }
    std::vector<std::pair<double, std::vector<btTransform>>> recorded; bool walk = false, handSeen = false; btQuaternion laid = btQuaternion::getIdentity();
    Camera camera; size_t next = 0; Picture picture(width, height); std::ofstream csv(folder / "life.csv"); csv << "time,yaw,pitch,roll,eyeYaw,eyePitch,lids,mouth,breath,rate,ms,hips forward,hips left,hips up,neck forward,neck left,neck up,head forward,head left,head up,bent forward,bent left,turned left,shoulder up,shoulder left,breastbone forward,breastbone up,belly forward,elbow left,hand left,hand up\n";
    const int inner = std::max(1, 120 / fps); const double tick = 1.0 / (fps * inner); uint64_t frame = 0; double time = 1; double sum = 0, most = 0; size_t steps = 0, changed = 0;
    btVector3 eye(0, 0, 0), at(0, 0, 0);
    for (int shot = 0; time - 1 < end; ++shot) {
        for (int k = 0; k < inner; ++k, time += tick) {
            for (; next < script.size() && script[next].at <= time - 1 + 1e-6; ++next) {
                const auto& w = script[next].words; const auto& verb = w[0];
                if (verb == "body") p.life->setBody(life::bodyNamed(w.at(1)).value(), life::partsOf(life::bodyNamed(w[1]).value()), .3f);
                else if (verb == "mood") for (size_t i = 1; i + 1 < w.size(); i += 2) p.life->setMood(life::moodNamed(w[i]).value(), number(w, i + 1, 0));
                else if (verb == "temper") for (size_t i = 1; i + 1 < w.size(); i += 2) p.life->setTemper(life::temperNamed(w[i]).value(), number(w, i + 1, 0));
                else if (verb == "setting") life::shared().settings.set(w.at(1), number(w, 2, 0));
                else if (verb == "event") { const btVector3 d = an.forward * number(w, 3, 0) + an.left * number(w, 4, 0) + an.up * number(w, 5, 0); p.life->happen(life::eventNamed(w.at(1)).value(), number(w, 2, .5f), w.size() > 5 ? &d : nullptr, int(number(w, 6, -1)), int(number(w, 7, float(next % 250))), number(w, 8, 0), number(w, 9, 0)); }
                else if (verb == "look") {
                    life::InstanceLife::Look l;
                    if (w.at(1) == "camera") { l.kind = l.Entity; l.index = 1; l.interest = number(w, 2, .7f); l.seconds = number(w, 3, 0); }
                    else if (w[1] == "point") { l.kind = l.Point; l.point = btVector3(number(w, 2, 0), number(w, 3, 0), number(w, 4, 0)); l.interest = number(w, 5, .7f); l.seconds = number(w, 6, 0); }
                    p.life->setLook(l);
                } else if (verb == "self") { life::InstanceLife::Look l; l.kind = l.Self; l.index = int(number(w, 1, 11)); l.interest = number(w, 2, .6f); l.seconds = number(w, 3, 2); p.life->setLook(l); }
                else if (verb == "reach") p.life->reachFor(w.at(1) == "left" ? 0 : w[1] == "right" ? 1 : -1, int(number(w, 2, 3)), number(w, 3, 3), number(w, 4, .7f));
                else if (verb == "hands") p.life->setHands(life::gripNamed(w.at(1)).value(), life::gripNamed(w.at(2)).value());
                else if (verb == "speak") { std::string e; const float loud = number(w, 2, .8f), length = number(w, 3, .8f); for (int i = 0; i < int(30 * length); ++i) { const float t = float(i) / (30 * length); e += char(static_cast<unsigned char>(255 * loud * std::min(1.f, t * 9) * std::pow(1 - t, .7f) * (.8f + .2f * std::sin(t * 31)))); } p.life->speak(e, 30, uint32_t(next), life::voiceNamed(w.at(1)).value(), 0); }
                else if (verb == "lay") { const auto& way = w.at(1); laid = way == "back" ? btQuaternion(an.left, -SIMD_HALF_PI) : way == "face" ? btQuaternion(an.left, SIMD_HALF_PI) : way == "left" ? btQuaternion(an.forward, -SIMD_HALF_PI) : way == "right" ? btQuaternion(an.forward, SIMD_HALF_PI) : btQuaternion::getIdentity(); }
                else if (verb == "camera") { handSeen = w.at(1) == "hand"; camera.face = w[1] == "face"; camera.ahead = number(w, 2, camera.face ? 30.f : 130.f); camera.left = number(w, 3, 8); camera.above = number(w, 4, 2); camera.fov = number(w, 5, camera.face ? 32.f : 46.f); }
                else if (verb == "move") walk = w.at(1) == "walk";
                else if (verb == "pose") { const auto j = readJson(fs::path(plain[2]).parent_path() / wide(w.at(1))); recorded.clear(); for (const auto& row : j) { std::vector<btTransform> pose; for (size_t i = 1; i + 6 < row.size(); i += 7) { auto n = [&](size_t q) { return row[i + q].get<float>(); }; pose.emplace_back(btQuaternion(n(3), n(4), n(5), n(6)).normalized(), btVector3(n(0), n(1), n(2))); } recorded.emplace_back(row[0].get<double>(), std::move(pose)); } }
                else if (verb != "end") throw std::runtime_error("Unknown line: " + verb);
            }
            std::vector<btTransform> pose = stand;
            if (!recorded.empty()) { const double length = recorded.back().first - recorded.front().first, t = recorded.front().first + std::fmod(time, std::max(.01, length)); size_t i = 0; while (i + 1 < recorded.size() && recorded[i + 1].first <= t) ++i; pose = recorded[i].second; }
            if (walk) for (auto& b : pose) b.getOrigin() += btVector3(0, 0, .25f * float(std::sin(time * 11)));
            for (auto& b : pose) b = btTransform(laid * b.getRotation(), quatRotate(laid, b.getOrigin()));
            auto& all = life::shared(); all.eye = eye; all.eyeKnown = frame > 0; all.places = {{1, eye, true}}; all.pixels = float(height) * .5f / std::tan(camera.fov * SIMD_PI / 360);
            p.submitPresentationPose(pose, time, ++frame);
            changed += p.life->step(p, all); sum += p.life->cost(); most = std::max(most, steps > 60 ? p.life->cost() : 0); ++steps;
            if (p.life->failed()) throw std::runtime_error("the layer failed: " + p.life->info().at("error").get<std::string>());
            p.evaluate(false); p.evaluate(true); p.poseDirty = true; p.publish(time);
            const btTransform head = stand[size_t(an.bones.head)] * rig->bones[size_t(an.bones.head)].rest.inverse();
            const btVector3 face = recorded.empty() ? head * an.eyes : quatRotate(laid.inverse(), pose[size_t(an.bones.head)] * rig->bones[size_t(an.bones.head)].rest.inverse() * an.eyes), middle = quatRotate(laid.inverse(), pose[0].getOrigin()) + btVector3(0, 0, 4);
            at = camera.face ? face - btVector3(0, 0, .8f) : middle; eye = (camera.face ? face : middle) + an.forward * camera.ahead + an.left * camera.left + btVector3(0, 0, camera.above);
            if (handSeen && an.bones.hand[0] >= 0) { const btVector3 &h = stand[size_t(an.bones.hand[0])].getOrigin(), &e = stand[size_t(an.bones.forearm[0])].getOrigin(); at = h + (h - e).normalized() * 2.2f; eye = at + an.forward * camera.ahead + an.left * camera.left + btVector3(0, 0, camera.above); }
            at = quatRotate(laid, at); eye = quatRotate(laid, eye); Up = quatRotate(laid, btVector3(0, 0, 1));
        }
        if (!picks.empty() && !picks.contains(shot)) continue;
        const auto vertices = p.readVertices();
        if (shot == 0 && std::getenv("FILM_PARTS")) {
            size_t bad = 0; for (const auto& v : *vertices) bad += !(std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z));
            size_t zero = 0; for (const auto& v : *vertices) zero += v.x == 0 && v.y == 0 && v.z == 0;
            // Against the head's own way: what is weighted to the head alone lies where the head carries it, but for expressions.
            const btTransform carried = p.presentationBones[size_t(an.bones.head)] * rig->bones[size_t(an.bones.head)].rest.inverse(); const auto bind = rigMeshBind(*rig); float most = 0; size_t far_ = 0, of = 0;
            for (size_t i = 0; i < vertices->size(); ++i) { const auto& q = model->vertices[i]; if (q.weights[0] < .999f || q.bones[0] != rig->bones[size_t(an.bones.head)].mmd) continue; const auto& v = (*vertices)[i]; const float d = (btVector3(v.x, v.y, v.z) - carried * (bind * (toSource(q.position) * rig->scale))).length(); ++of; most = std::max(most, d); far_ += d > 2; }
            std::cout << zero << " at the origin, " << far_ << " of " << of << " of the head's more than 2 units off, the farthest " << most << "\n";
            std::cout << bad << " vertices are nowhere; the layer's weights:"; const auto& lived = p.livedMorphs(); for (size_t i = 0; i < lived.size(); ++i) if (lived[i] != 0) std::cout << " " << model->morphNames[i] << "=" << lived[i];
            std::cout << "\nexpressions:"; for (size_t k = 0; k < life::KeyCount; ++k) if (an.morph[k] >= 0) std::cout << " " << k << ":" << model->morphNames[size_t(an.morph[k])] << " travel " << an.travel[k] << (k < 6 ? " closes " + std::to_string(an.closes[k]) : std::string()) << ";"; std::cout << "\n";
        }
        picture.clear(); draw(picture, p, *vertices, textures, eye, at, camera.fov);
        char name[32]; std::snprintf(name, sizeof name, "frame_%05d.png", shot); picture.write(folder / name);
        const auto i = p.life->info(); auto n = [&](const char* k) { return i.at(k).get<double>(); };
        csv << time - 1 << ',' << n("yaw") << ',' << n("pitch") << ',' << n("roll") << ',' << n("eyeYaw") << ',' << n("eyePitch") << ',' << n("lids") << ',' << n("mouth") << ',' << n("breath") << ',' << n("rate") << ',' << n("ms");
        // Where hips, neck and head are from where she stands, and how the chest is turned: what a number of a blow comes to.
        for (int bone : {an.bones.pelvis, an.bones.neck, an.bones.head}) { const btVector3 d = p.presentationBones[size_t(bone)].getOrigin() - stand[size_t(bone)].getOrigin(); csv << ',' << d.dot(an.forward) << ',' << d.dot(an.left) << ',' << d.dot(an.up); }
        { const size_t c = size_t(an.bones.spine[3]); const btMatrix3x3 m = p.presentationBones[c].getBasis() * stand[c].getBasis().transpose(); const btVector3 up = m * an.up, l = m * an.left; csv << ',' << std::atan2(up.dot(an.forward), up.dot(an.up)) * SIMD_DEGS_PER_RAD << ',' << std::atan2(up.dot(an.left), up.dot(an.up)) * SIMD_DEGS_PER_RAD << ',' << std::atan2(-l.dot(an.forward), l.dot(an.left)) * SIMD_DEGS_PER_RAD; }
        // How far those places are from the hips, forward, left and up; the ends of a breath are the lowest and the highest of them.
        const auto place = [&](int spot) { return spot < 0 ? btVector3(0, 0, 0) : btVector3((*vertices)[size_t(spot)].x, (*vertices)[size_t(spot)].y, (*vertices)[size_t(spot)].z) - p.presentationBones[0].getOrigin(); };
        const auto joint = [&](int bone) { return bone < 0 ? btVector3(0, 0, 0) : p.presentationBones[size_t(bone)].getOrigin() - p.presentationBones[0].getOrigin(); };
        const btVector3 shoulder = place(spots[0]), breast = place(spots[1]), belly = place(spots[2]), elbow = joint(an.bones.forearm[0]), hand = joint(an.bones.hand[0]);
        csv << ',' << shoulder.dot(an.up) << ',' << shoulder.dot(an.left) << ',' << breast.dot(an.forward) << ',' << breast.dot(an.up) << ',' << belly.dot(an.forward) << ',' << elbow.dot(an.left) << ',' << hand.dot(an.left) << ',' << hand.dot(an.up) << "\n";
    }
    std::cout << changed * 100 / std::max<size_t>(1, steps) << " % of the steps change the face or the chest; " << steps << " steps, " << sum / double(std::max<size_t>(1, steps)) * 1000 << " us each, the longest " << most * 1000 << " us\n";
    shutdownJobs(); return 0;
} catch (const std::exception& e) { std::cerr << "FAIL " << e.what() << "\n"; shutdownJobs(); return 1; } }
