#pragma once
// A character with a face whose measures are known, as the bytes of a PMX file: a body of bones, hands with fingers, a head with
// two eyes (an iris before a white, behind an opening in the skin), lids, brows and a mouth that expressions move.
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

struct FaceFixture {
    // The measures, PMX units.
    float eyeX = .45f, eyeY = 17.5f, iris = .15f, irisZ = -.80f, whiteZ = -.77f, whiteBend = .25f, skinZ = -.90f, lever = .5f;
    float openWidth = .31f, openUp = .12f, openDown = .16f;      // the opening's half width, and its height above and below the iris's middle
    float brow = .12f, mouth = .10f, corner = .04f;              // how far the expressions go
    bool sidesSwapped = false, whiteApart = true;                // the names of the one-sided lids lie; the white has a part of its own
    enum class PainMouth { None, Lips, Single, WrongPanel, Outside, TooLarge } painMouth = PainMouth::None;
    struct Group { std::string name; std::vector<std::pair<int, float>> of; };
    std::vector<Group> groups;                                   // group expressions behind the others; of which group (-1: the first expression), how much

    std::vector<unsigned char> bytes() const {
        std::vector<unsigned char> out;
        auto raw = [&](const void* p, size_t n) { const auto* b = static_cast<const unsigned char*>(p); out.insert(out.end(), b, b + n); };
        auto f = [&](float v) { raw(&v, 4); }; auto i32 = [&](int32_t v) { raw(&v, 4); }; auto u16 = [&](uint16_t v) { raw(&v, 2); }; auto u8 = [&](uint8_t v) { out.push_back(v); };
        auto text = [&](const std::string& s) { i32(int32_t(s.size())); raw(s.data(), s.size()); };
        struct V { float x, y, z, nz; int bone; }; std::vector<V> v;
        struct Part { std::string name; std::vector<uint16_t> index; }; std::vector<Part> parts;
        struct Offset { int vertex; float x, y, z; }; struct Morph { std::string name; std::vector<Offset> by; }; std::vector<Morph> morphs;
        struct B { std::string name; float x, y, z; int parent; }; std::vector<B> bones;
        // ---- the body
        auto bone = [&](const std::string& n, float x, float y, float z, int parent) { bones.push_back({n, x, y, z, parent}); return int(bones.size()) - 1; };
        const int root = bone("センター", 0, 9, 0, -1), lower = bone("下半身", 0, 11, 0, root), upper = bone("上半身", 0, 11.2f, 0, root), chest = bone("上半身2", 0, 12.8f, 0, upper), neck = bone("首", 0, 15.4f, 0, chest), head = bone("頭", 0, 16.2f, 0, neck);
        int eyes[2];
        for (int s = 0; s < 2; ++s) {
            const float k = s ? -1.f : 1.f; const std::string side = s ? "右" : "左";
            const int shoulder = bone(side + "肩", k * .4f, 14.8f, 0, chest), arm = bone(side + "腕", k * 1.2f, 14.6f, 0, shoulder), elbow = bone(side + "ひじ", k * 3.1f, 13.2f, 0, arm), wrist = bone(side + "手首", k * 4.7f, 12.f, 0, elbow);
            const char* names[5] = {"親指", "人指", "中指", "薬指", "小指"}; const char* first[5] = {"０", "１", "１", "１", "１"}; const char* next[5] = {"１", "２", "２", "２", "２"}; const char* last[5] = {"２", "３", "３", "３", "３"};
            for (int j = 0; j < 5; ++j) {
                int p = wrist; const float z = -.35f + .2f * float(j), reach = j == 0 ? .2f : .75f;
                for (int l = 0; l < 3; ++l) p = bone(side + names[j] + (l == 0 ? first[j] : l == 1 ? next[j] : last[j]), k * (4.7f + (reach + .28f * float(l)) * .8f), 12.f - (reach + .28f * float(l)) * .6f, z, p);
            }
            const int leg = bone(side + "足", k * .8f, 10.4f, 0, lower), knee = bone(side + "ひざ", k * .8f, 5.8f, 0, leg); bone(side + "足首", k * .8f, 1.2f, .1f, knee);
            eyes[s] = bone(side + "目", k * eyeX, eyeY, irisZ + lever, head);
        }
        // A ribbon at the throat, loose, that lies on the chest; and one that hangs down her back.
        bone("リボン先", 0, 13.4f, -1.f, bone("リボン", 0, 14.4f, -.95f, neck)); bone("後ろ髪", 0, 13.4f, 1.1f, head);
        bone("花", 0, 13.4f, -.3f, chest);      // a flower on her breast: it lies on the cloth, but its bone is deeper
        // ---- shapes
        auto add = [&](float x, float y, float z, int b) { v.push_back({x, y, z, -1, b}); return int(v.size()) - 1; };
        auto part = [&](const std::string& n) -> Part& { for (auto& p : parts) if (p.name == n) return p; parts.push_back({n, {}}); return parts.back(); };
        auto triangle = [&](const std::string& n, int a, int b, int c) { auto& p = part(n); for (int k : {a, b, c}) p.index.push_back(uint16_t(k)); };
        auto morph = [&](const std::string& n) -> Morph& { for (auto& m : morphs) if (m.name == n) return m; morphs.push_back({n, {}}); return morphs.back(); };
        auto quad = [&](const std::string& n, float x, float y, float z, float w, float h, int b) { const int a = add(x - w, y - h, z, b); add(x + w, y - h, z, b); add(x + w, y + h, z, b); add(x - w, y + h, z, b); triangle(n, a, a + 1, a + 2); triangle(n, a, a + 2, a + 3); return a; };
        quad("服", 0, 13, -.6f, 1.2f, 1.4f, chest); const int feet = quad("服", 0, .2f, -.4f, .9f, .2f, root);
        for (int s = 0; s < 2; ++s) {
            const float k = s ? -1.f : 1.f, cx = k * eyeX; const std::string face = "顔", white = whiteApart ? "白目" : face;
            // the iris: a disc of rings
            const int rings = 6, round = 24; const int middle = add(cx, eyeY, irisZ, eyes[s]); int before = -1;
            for (int r = 1; r <= rings; ++r) {
                const int first = int(v.size()); for (int j = 0; j < round; ++j) { const float a = 6.2831853f * float(j) / float(round); add(cx + std::cos(a) * iris * float(r) / rings, eyeY + std::sin(a) * iris * float(r) / rings, irisZ, eyes[s]); }
                for (int j = 0; j < round; ++j) { const int n = (j + 1) % round; if (r == 1) triangle("瞳", middle, first + j, first + n); else { triangle("瞳", before + j, first + j, first + n); triangle("瞳", before + j, first + n, before + n); } }
                before = first;
            }
            // the white: a bowl whose sides come forward
            const int grid = 12, start = int(v.size());
            for (int y = 0; y <= grid; ++y) for (int x = 0; x <= grid; ++x) { const float u = (float(x) / grid - .5f) * 2.4f * openWidth, w = (float(y) / grid - .5f) * 2.4f * openWidth; add(cx + u, eyeY + w, whiteZ - whiteBend * u * u, head); }
            for (int y = 0; y < grid; ++y) for (int x = 0; x < grid; ++x) { const int a = start + y * (grid + 1) + x; triangle(white, a, a + 1, a + grid + 2); triangle(white, a, a + grid + 2, a + grid + 1); }
            // the skin with its opening, and the lids: the inner edge that closes
            const int ring = 32, inner = int(v.size());
            for (int j = 0; j < ring; ++j) { const float a = 6.2831853f * float(j) / ring; add(cx + std::cos(a) * openWidth, eyeY + (std::sin(a) > 0 ? openUp : openDown) * std::sin(a), skinZ, head); }
            const int outer = int(v.size()); for (int j = 0; j < ring; ++j) { const float a = 6.2831853f * float(j) / ring; add(cx + std::cos(a) * .44f, eyeY + std::sin(a) * .44f, skinZ + .02f, head); }
            for (int j = 0; j < ring; ++j) { const int n = (j + 1) % ring; triangle(face, inner + j, outer + j, outer + n); triangle(face, inner + j, outer + n, inner + n); }
            const std::string wink = (s == 0) != sidesSwapped ? "ウィンク２" : "ウィンク２右";
            for (int j = 0; j < ring; ++j) {
                const float a = 6.2831853f * float(j) / ring, c = std::sin(a), up = openUp * c, down = openDown * std::fabs(c);
                if (c > 1e-3f) { for (const std::string& n : {std::string("まばたき"), wink}) morph(n).by.push_back({inner + j, 0, -(up + down), -.01f}); morph("笑い").by.push_back({inner + j, 0, -(up + down) * .5f, -.01f}); }
                else if (c < -1e-3f) morph("笑い").by.push_back({inner + j, 0, (openUp + openDown) * .5f * -c, -.01f});
            }
            const int browAt = quad("眉", cx, eyeY + .42f, skinZ - .01f, .2f, .02f, head);
            for (int j = 0; j < 4; ++j) { morph("困る").by.push_back({browAt + j, 0, j == 0 || j == 3 ? brow * -k : brow * k, 0}); morph("怒り").by.push_back({browAt + j, 0, -brow, 0}); morph("下").by.push_back({browAt + j, 0, -brow * .5f, 0}); }
        }
        const int lips = quad("口", 0, eyeY - .75f, skinZ - .01f, .15f, .01f, head);
        for (int j = 0; j < 2; ++j) { morph("あ").by.push_back({lips + j, 0, -mouth, 0}); morph("い").by.push_back({lips + j, j ? .05f : -.05f, -mouth * .5f, 0}); morph("お").by.push_back({lips + j, j ? -.05f : .05f, -mouth, 0}); }
        for (int j = 0; j < 4; ++j) { morph("口角下げ").by.push_back({lips + j, 0, -corner, 0}); morph("口角上げ").by.push_back({lips + j, 0, corner, 0}); }
        for (int j = 0; j < 4; ++j) morph("上").by.push_back({feet + j, 0, .5f, 0});      // a height, by the name of a brow
        if (painMouth != PainMouth::None) {
            for (int j = 0; j < 2; ++j) {
                const int at = painMouth == PainMouth::Outside ? lips - 3 + j : lips + j;
                const float amount = painMouth == PainMouth::TooLarge ? 2.f : .065f;
                morph("痛み").by.push_back({at, 0, -amount, 0});
                if (painMouth != PainMouth::Single) morph("痛み2").by.push_back({at, 0, -amount * 1.6f, 0});
            }
        }
        morph("にこり");                                                                    // a name without a shape
        // ---- the file
        raw("PMX ", 4); f(2.0f); u8(8); for (uint8_t b : {1, 0, 2, 1, 1, 1, 1, 1}) u8(b);
        text("face"); text("face"); text(""); text("");
        i32(int32_t(v.size())); for (const auto& p : v) { f(p.x); f(p.y); f(p.z); f(0); f(0); f(p.nz); f(p.x * .1f + .5f); f(p.y * .1f); u8(0); u8(uint8_t(p.bone)); f(1); }
        int32_t count = 0; for (const auto& p : parts) count += int32_t(p.index.size());
        i32(count); for (const auto& p : parts) for (auto k : p.index) u16(k);
        i32(0);
        i32(int32_t(parts.size())); for (const auto& p : parts) { text(p.name); text(p.name); for (float c : {1.f, 1.f, 1.f, 1.f, 0.f, 0.f, 0.f, 5.f, .5f, .5f, .5f}) f(c); u8(1); for (float c : {0.f, 0.f, 0.f, 1.f, 1.f}) f(c); u8(255); u8(255); u8(0); u8(1); u8(0); text(""); i32(int32_t(p.index.size())); }
        i32(int32_t(bones.size())); for (const auto& b : bones) { text(b.name); text(b.name); f(b.x); f(b.y); f(b.z); u8(uint8_t(b.parent)); i32(0); u16(0x001a | (b.parent < 0 ? 0x0004 : 0)); f(0); f(.1f); f(0); }
        i32(int32_t(morphs.size() + groups.size())); for (const auto& m : morphs) { text(m.name); text(m.name); u8((m.name == "痛み" || m.name == "痛み2") && painMouth != PainMouth::WrongPanel ? 3 : 1); u8(1); i32(int32_t(m.by.size())); for (const auto& o : m.by) { u16(uint16_t(o.vertex)); f(o.x); f(o.y); f(o.z); } }
        for (const auto& g : groups) { text(g.name); text(g.name); u8(4); u8(0); i32(int32_t(g.of.size())); for (const auto& [k, w] : g.of) { u8(uint8_t(k < 0 ? 0 : int(morphs.size()) + k)); f(w); } }
        i32(0); i32(0); i32(0);
        return out;
    }
};
