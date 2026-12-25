// A face, measured on its mesh (life.hpp Face): which expressions a model has, by their names; how far each goes and how much
// of the eye it closes; how far each iris may go before it sinks into the white, leaves its opening or comes through a lid.
// Seen from the front all along: PMX looks along -z, its left at +x, up at +y.
#include "life.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <map>

namespace mmd::life {
namespace {

constexpr float Degree = SIMD_PI / 180.f, Far = 1e30f;
// The share of its width an iris moves for a degree a person looks aside: an eyeball of 12 mm, an iris of 11.7 mm.
constexpr float PerDegree = .018f;

// A morph's name as the table below has it: without spaces around it, ASCII small, wide digits and letters as ASCII, narrow
// katakana as the ordinary ones (their voicing marks joined).
std::string plain(std::string_view name) {
    std::vector<uint32_t> c;
    for (size_t i = 0; i < name.size();) {
        const auto b = static_cast<unsigned char>(name[i]);
        const int n = b < 0x80 ? 1 : b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : b >= 0xc0 ? 2 : 1;
        uint32_t v = n == 1 ? b : n == 2 ? b & 0x1fu : n == 3 ? b & 0x0fu : b & 0x07u;
        for (int k = 1; k < n && i + size_t(k) < name.size(); ++k) v = v << 6 | (static_cast<unsigned char>(name[i + size_t(k)]) & 0x3fu);
        i += size_t(n);
        if (v >= 0xff01 && v <= 0xff5e) v -= 0xfee0;
        if (v >= 'A' && v <= 'Z') v += 'a' - 'A';
        if (v == 0x3000) v = ' ';
        if (v >= 0xff66 && v <= 0xff9f) {
            // U+FF66 to U+FF9F: wo, small a i u e o ya yu yo tsu, the long mark, a to n, the two marks.
            static constexpr uint16_t wide[] = {0x30f2, 0x30a1, 0x30a3, 0x30a5, 0x30a7, 0x30a9, 0x30e3, 0x30e5, 0x30e7, 0x30c3, 0x30fc, 0x30a2, 0x30a4, 0x30a6, 0x30a8, 0x30aa,
                0x30ab, 0x30ad, 0x30af, 0x30b1, 0x30b3, 0x30b5, 0x30b7, 0x30b9, 0x30bb, 0x30bd, 0x30bf, 0x30c1, 0x30c4, 0x30c6, 0x30c8, 0x30ca, 0x30cb, 0x30cc, 0x30cd, 0x30ce,
                0x30cf, 0x30d2, 0x30d5, 0x30d8, 0x30db, 0x30de, 0x30df, 0x30e0, 0x30e1, 0x30e2, 0x30e4, 0x30e6, 0x30e8, 0x30e9, 0x30ea, 0x30eb, 0x30ec, 0x30ed, 0x30ef, 0x30f3};
            if (v == 0xff9e || v == 0xff9f) {
                if (!c.empty()) { if (v == 0xff9e && c.back() == 0x30a6) c.back() = 0x30f4; else c.back() += v == 0xff9e ? 1u : 2u; }
                continue;
            }
            v = wide[v - 0xff66];
        }
        c.push_back(v);
    }
    while (!c.empty() && c.back() == ' ') c.pop_back();
    size_t first = 0;
    while (first < c.size() && c[first] == ' ') ++first;
    std::string out;
    for (size_t i = first; i < c.size(); ++i) {
        const uint32_t v = c[i];
        if (v < 0x80) out += char(v);
        else if (v < 0x800) { out += char(0xc0 | v >> 6); out += char(0x80 | (v & 0x3f)); }
        else if (v < 0x10000) { out += char(0xe0 | v >> 12); out += char(0x80 | (v >> 6 & 0x3f)); out += char(0x80 | (v & 0x3f)); }
        else { out += char(0xf0 | v >> 18); out += char(0x80 | (v >> 12 & 0x3f)); out += char(0x80 | (v >> 6 & 0x3f)); out += char(0x80 | (v & 0x3f)); }
    }
    return out;
}

// Whole names only: a search by a part of a name finds flat feet for flat brows, and shapes that are no faces at all. The
// first name of a row that the model has is taken. usual: how far it goes on the median character, for one that cannot be
// measured (a bone turns the jaw).
struct Row { Key key; float usual; std::vector<const char*> names; };
const std::vector<Row>& table() {
    static const std::vector<Row> t{
        {KeyBlink, .7f, {"まばたき", "瞬き", "まばたき1", "blink", "eyeblink", "eye_blink", "eyes_closed", "fcl_eye_close", "闭眼", "閉眼", "眨眼"}},
        {KeyBlinkL, .7f, {"ウィンク2", "ウインク2", "ウィンク2左", "まばたき左", "blink_l", "blink_left", "blinkleft", "eyeblinkleft", "eyeblink_l", "fcl_eye_close_l", "左目閉じ"}},
        {KeyBlinkR, .7f, {"ウィンク2右", "ウインク2右", "まばたき右", "blink_r", "blink_right", "blinkright", "eyeblinkright", "eyeblink_r", "fcl_eye_close_r", "右目閉じ"}},
        {KeySmile, .7f, {"笑い", "笑い目", "笑い1", "eyes_smile", "fcl_eye_joy"}},
        {KeySmileL, .7f, {"ウィンク", "ウインク", "ウィンク左", "笑い左"}},
        {KeySmileR, .7f, {"ウィンク右", "ウインク右", "笑い右"}},
        {KeyPupil, .32f, {"瞳小", "瞳小1", "瞳孔小", "pupil_small"}},
        {KeyDull, .3f, {"ハイライト消", "光消", "ハイライト消し", "ハイライトoff", "高光消", "eyes_highlight_off", "fcl_eye_highlight_hide"}},
        {KeyWorry, .39f, {"困る", "困る1", "眉困る", "眉_困る", "brows_worry", "fcl_brw_sorrow"}},
        {KeyWorryL, .39f, {"困る左"}},
        {KeyWorryR, .39f, {"困る右"}},
        {KeyAngry, .46f, {"怒り", "怒り1", "眉怒り", "眉_怒り", "brows_angry", "fcl_brw_angry"}},
        {KeyAngryL, .46f, {"怒り左"}},
        {KeyAngryR, .46f, {"怒り右"}},
        {KeyUp, .39f, {"上", "眉上", "上1", "眉_上", "brows_up"}},
        {KeyUpL, .39f, {"上左"}},
        {KeyUpR, .39f, {"上右"}},
        {KeyDown, .35f, {"下", "眉下", "下1", "眉_下", "brows_down"}},
        {KeyDownL, .35f, {"下左"}},
        {KeyDownR, .35f, {"下右"}},
        {KeyGlad, .23f, {"にこり", "にこり1", "眉_喜", "fcl_brw_joy"}},
        {KeyA, .31f, {"あ", "あ1", "ア", "a", "aa", "mouth_a", "fcl_mth_a"}},
        {KeyI, .18f, {"い", "い1", "イ", "i", "ih", "mouth_i", "fcl_mth_i"}},
        {KeyU, .20f, {"う", "う1", "ウ", "u", "ou", "mouth_u", "fcl_mth_u"}},
        {KeyE, .25f, {"え", "え1", "エ", "e", "ee", "mouth_e", "fcl_mth_e"}},
        {KeyO, .39f, {"お", "お1", "オ", "o", "oh", "mouth_o", "fcl_mth_o"}},
        {KeyN, .1f, {"ん", "ん1", "mouth_n"}},
        {KeyPress, .16f, {"∧", "∧1", "へ", "むっ"}},
        {KeyTeeth, .2f, {"食いしばり", "歯食いしばり", "くいしばり", "歯くいしばり", "mouth_clench"}},
        {KeyCornerUp, .13f, {"口角上げ", "口角上げ1", "口角上", "mouth_corner_up", "mouth_smile", "にやり"}},
        {KeyCornerUpL, .13f, {"口角上げ左", "左口角上げ"}},
        {KeyCornerUpR, .13f, {"口角上げ右", "右口角上げ"}},
        {KeyCornerDown, .13f, {"口角下げ", "口角下げ1", "口角下がり", "口角下", "mouth_corner_down", "mouth_frown"}},
        {KeyCornerDownL, .13f, {"口角下げ左", "左口角下げ"}},
        {KeyCornerDownR, .13f, {"口角下げ右", "右口角下げ"}},
        {KeyPuff, .2f, {"ぷくー", "ぷく", "ぷくっ", "頬を膨", "頬膨らみ", "頬膨らまし", "m_puff", "puff", "cheek_puff", "cheekpuff", "鼓腮", "鼓脸"}},
        {KeyTears, .5f, {"涙", "涙1", "泪", "淚", "なみだ", "tears"}},
        {KeySweat, .5f, {"汗", "汗1", "face_sweat"}},
        {KeyBlush, .3f, {"照れ", "照れ1", "赤面", "頬染め", "脸红", "臉紅", "blush", "cheeks_blush"}},
        {KeyLookL, .3f, {"look_l", "look_left", "lookleft", "eyes_look_left", "fcl_eye_look_l"}},
        {KeyLookR, .3f, {"look_r", "look_right", "lookright", "eyes_look_right", "fcl_eye_look_r"}},
        {KeyLookU, .2f, {"look_u", "look_up", "lookup", "eyes_look_up"}},
        {KeyLookD, .2f, {"look_d", "look_down", "lookdown", "eyes_look_down"}},
        {KeyAche, .25f, {"痛み", "痛み1", "mouth_pain", "fcl_mth_sorrow"}},
        {KeyAcheOpen, .32f, {"痛み2", "mouth_pain_open"}},
    };
    return t;
}

// What an expression moves when it stands at full weight: its own offsets, or all of its group.
struct Shape {
    std::vector<btVector3> by;               // of every vertex; zero where untouched
    std::vector<unsigned> moved;             // the vertices that move
    std::vector<uint8_t> seen;
    bool material = false, bone = false, bad = false;
    // A group may name groups, and a crafted file names many of many: what one expression may ask for, and all of a model.
    static constexpr size_t MostWork = size_t(1) << 21, MostOfAll = size_t(1) << 24;
    size_t work = 0, all = 0;
    void clear(size_t n) { work = 0; if (by.size() != n) { by.assign(n, btVector3(0, 0, 0)); seen.assign(n, 0); } for (unsigned v : moved) { by[v] = btVector3(0, 0, 0); seen[v] = 0; } moved.clear(); material = bone = bad = false; }
    void add(const Model& m, int morph, float weight, int depth = 0) {
        if (bad) return;
        const size_t asks = 16 + (morph >= 0 && size_t(morph) < m.vertexOffsets.size() ? m.vertexOffsets[size_t(morph)].size() : 0); work += asks; all += asks;
        if (morph < 0 || size_t(morph) >= m.morphs.size() || depth > 8 || work > MostWork || all > MostOfAll) { bad = true; return; }
        const auto* s = m.morphs[size_t(morph)];
        switch (nanoemModelMorphGetType(s)) {
        case NANOEM_MODEL_MORPH_TYPE_VERTEX:
            if (size_t(morph) < m.vertexOffsets.size()) for (const auto& o : m.vertexOffsets[size_t(morph)]) {
                if (o.vertex >= by.size()) continue;
                if (!seen[o.vertex]) { seen[o.vertex] = 1; moved.push_back(o.vertex); }
                by[o.vertex] += btVector3(o.x, o.y, o.z) * weight;
            }
            break;
        case NANOEM_MODEL_MORPH_TYPE_GROUP: {
            nanoem_rsize_t n = 0;
            auto entries = nanoemModelMorphGetAllGroupMorphObjects(s, &n);
            for (nanoem_rsize_t k = 0; k < std::min<nanoem_rsize_t>(n, 256) && !bad; ++k) {
                const auto* child = nanoemModelMorphGroupGetMorphObject(entries[k]);
                if (child) add(m, nanoemModelObjectGetIndex(nanoemModelMorphGetModelObject(child)), weight * nanoemModelMorphGroupGetWeight(entries[k]), depth + 1);
            }
            break;
        }
        case NANOEM_MODEL_MORPH_TYPE_MATERIAL: material = true; break;
        case NANOEM_MODEL_MORPH_TYPE_BONE: bone = true; break;
        case NANOEM_MODEL_MORPH_TYPE_IMPULUSE: case NANOEM_MODEL_MORPH_TYPE_FLIP: bad = true; break;   // a push on the physics is no face
        default: break;
        }
    }
};

struct Names {
    std::array<int, KeyCount> morph;
    explicit Names(const Model& m) {
        morph.fill(-1);
        std::map<std::string, int> byName;
        for (size_t i = 0; i < m.morphNames.size(); ++i) byName.try_emplace(plain(m.morphNames[i]), int(i));
        for (const auto& row : table())
            for (const char* n : row.names)
                if (const auto it = byName.find(n); it != byName.end()) { morph[row.key] = it->second; break; }
    }
};
int boneNamed(const Model& m, std::initializer_list<const char*> names) {
    for (const char* n : names) for (size_t i = 0; i < m.bones.size(); ++i) if (m.bones[i].name == n || m.bones[i].english == n) return int(i);
    return -1;
}

// ---- Eyes ----

// The frontmost of some triangles around an eye. A cell keeps the plane of the triangle that lies in front at its middle, so
// that a place inside it gets the depth of that place.
class Surface {
public:
    static constexpr int Size = 120;
    void over(const btVector3& middle, float halfWidth, float halfHeight) {
        x0_ = middle.x() - halfWidth; y0_ = middle.y() - halfHeight; cx_ = 2 * halfWidth / Size; cy_ = 2 * halfHeight / Size;
        depth_.assign(size_t(Size) * Size, Far); plane_.assign(size_t(Size) * Size, -1); planes_.clear();
    }
    void add(const btVector3& a, const btVector3& b, const btVector3& c) {
        const float lx = std::min({a.x(), b.x(), c.x()}), hx = std::max({a.x(), b.x(), c.x()}), ly = std::min({a.y(), b.y(), c.y()}), hy = std::max({a.y(), b.y(), c.y()});
        if (hx < x0_ || hy < y0_ || lx > x0_ + cx_ * Size || ly > y0_ + cy_ * Size) return;
        const float det = (b.y() - c.y()) * (a.x() - c.x()) + (c.x() - b.x()) * (a.y() - c.y());
        if (std::fabs(det) < 1e-10f) return;
        int plane = -1;
        const int i0 = std::max(0, int((lx - x0_) / cx_)), i1 = std::min(Size - 1, int((hx - x0_) / cx_)), j0 = std::max(0, int((ly - y0_) / cy_)), j1 = std::min(Size - 1, int((hy - y0_) / cy_));
        for (int j = j0; j <= j1; ++j) for (int i = i0; i <= i1; ++i) {
            const float x = x0_ + (float(i) + .5f) * cx_, y = y0_ + (float(j) + .5f) * cy_;
            const float u = ((b.y() - c.y()) * (x - c.x()) + (c.x() - b.x()) * (y - c.y())) / det, v = ((c.y() - a.y()) * (x - c.x()) + (a.x() - c.x()) * (y - c.y())) / det;
            if (u < -1e-4f || v < -1e-4f || u + v > 1.0001f) continue;
            const float z = a.z() * u + b.z() * v + c.z() * (1 - u - v); const size_t k = size_t(j) * Size + size_t(i);
            if (z >= depth_[k]) continue;
            if (plane < 0) {
                plane = int(planes_.size());
                const float px = ((b.y() - c.y()) * (a.z() - c.z()) + (c.y() - a.y()) * (b.z() - c.z())) / det, py = ((c.x() - b.x()) * (a.z() - c.z()) + (a.x() - c.x()) * (b.z() - c.z())) / det;
                planes_.push_back({px, py, c.z() - px * c.x() - py * c.y()});
            }
            depth_[k] = z; plane_[k] = plane;
        }
    }
    float at(float x, float y) const {
        const int i = int(std::floor((x - x0_) / cx_)), j = int(std::floor((y - y0_) / cy_));
        if (i < 0 || j < 0 || i >= Size || j >= Size) return Far;
        const int p = plane_[size_t(j) * Size + size_t(i)];
        if (p < 0) return Far;
        const auto& q = planes_[size_t(p)];
        return q[0] * x + q[1] * y + q[2];
    }
    bool empty() const { return planes_.empty(); }
private:
    float x0_ = 0, y0_ = 0, cx_ = 1, cy_ = 1;
    std::vector<float> depth_;
    std::vector<int> plane_;
    std::vector<std::array<float, 3>> planes_;
};

// The parts a blink moves, vertex by vertex: the lids and lashes.
std::vector<uint8_t> lidsOf(const Model& m, const Names& names, Shape& shape) {
    std::vector<uint8_t> out(m.vertices.size(), 0);
    for (Key k : {KeyBlink, KeyBlinkL, KeyBlinkR, KeySmile}) {
        if (names.morph[k] < 0) continue;
        shape.clear(m.vertices.size()); shape.add(m, names.morph[k], 1);
        for (unsigned v : shape.moved) if (shape.by[v].length2() > 1e-10f) out[v] = 1;
    }
    return out;
}
bool whiteByName(std::string name) {
    for (char& c : name) if (c >= 'A' && c <= 'Z') c = char(c + 32);
    for (const char* n : {"白目", "目白", "眼白", "白眼", "eyewhite", "eye_white", "eye white", "sclera", "白膜", "しろめ"}) if (name.find(n) != std::string::npos) return true;
    return false;
}

// An eye with what lies around it.
struct Socket {
    Eye eye;
    struct Point { btVector3 at; float area; bool shown; unsigned link; };
    std::vector<Point> points;                               // all over the iris
    // The bones the iris hangs on: the eye itself, and on many a model one below it that takes a part of the turn back, so that
    // the iris goes aside without tilting into the white.
    struct Link { btVector3 rest; float turn; int above; };
    std::vector<Link> links;
    // Where the places of the iris go when the bone turns so far.
    template <class F> void turned(float yaw, float up, F&& each) const {
        std::array<btMatrix3x3, 8> basis; std::array<btVector3, 8> at;
        for (size_t i = 0; i < links.size(); ++i) {
            const auto& l = links[i];
            basis[i].setRotation(btQuaternion(btVector3(0, 1, 0), -yaw * l.turn * Degree) * btQuaternion(btVector3(1, 0, 0), up * l.turn * Degree));
            at[i] = l.above < 0 ? l.rest : at[size_t(l.above)] + basis[size_t(l.above)] * (l.rest - links[size_t(l.above)].rest);
        }
        for (const auto& p : points) each(p, at[p.link] + basis[p.link] * (p.at - links[p.link].rest));
    }
    Surface lids, white;
    float rest = 0;                                          // the share of it that shows at rest
    struct Seen { float shown = 0, cut = 0, through = 0; };
    // The iris turned about its bone and moved: what shows, what the white cuts away inside the opening, what comes through a lid.
    Seen look(float yaw, float up, const btVector3& shift) const {
        Seen s; float sum = 0;
        turned(yaw, up, [&](const Point& p, btVector3 q) {
            q += shift;
            const float l = lids.at(q.x(), q.y()), w = white.at(q.x(), q.y()); sum += p.area;
            if (q.z() <= std::min(l, w) + 1e-3f) s.shown += p.area;
            if (q.z() > w + 1e-3f && w < l) s.cut += p.area;
            if (l < Far * .5f && q.z() <= l && l < w - .004f && !p.shown) s.through += p.area;
        });
        if (sum > 0) { s.shown /= sum; s.cut /= sum; s.through /= sum; }
        return s;
    }
};
bool socketOf(const Model& m, int side, int bone, const std::vector<uint8_t>& lidMoves, Socket& out) {
    out.eye.bone = bone;
    if (bone < 0 || size_t(bone) >= m.bones.size()) return false;
    std::vector<uint8_t> below(m.bones.size(), 0);
    below[size_t(bone)] = 1;
    for (auto i : m.order) { const int p = m.bones[i].parent; if (p >= 0 && size_t(p) < below.size() && below[size_t(p)]) below[i] = 1; }
    std::vector<uint8_t> own(m.vertices.size(), 0);
    std::vector<unsigned> mine;
    for (size_t i = 0; i < m.vertices.size(); ++i) {
        const auto& v = m.vertices[i]; float w = 0;
        for (size_t k = 0; k < 4; ++k) if (const int b = v.bones[k]; b >= 0 && size_t(b) < below.size() && below[size_t(b)]) w += v.weights[k];
        if (w > .5f) { own[i] = 1; mine.push_back(unsigned(i)); }
    }
    if (mine.size() < 8 || mine.size() > 200000) return false;
    // The iris is the part that lies in front among those the bone moves: more hangs there on many a model, a gleam before it
    // and whole other eyes hidden behind the face. Its box without far outliers.
    std::vector<float> list;
    auto quantile = [&](float q) { const size_t k = std::min(list.size() - 1, size_t(q * float(list.size() - 1) + .5f)); std::nth_element(list.begin(), list.begin() + std::ptrdiff_t(k), list.end()); return list[k]; };
    struct Candidate { float area = 0, z = 0; }; std::vector<Candidate> candidates; float largest = 0;
    for (const auto& mat : m.materials) {
        Candidate c; const size_t end = std::min(m.indices.size(), size_t(mat.first) + mat.count);
        list.clear();
        if (mat.alpha > .05f) for (size_t t = mat.first; t + 2 < end; t += 3) {
            const unsigned i = m.indices[t], j = m.indices[t + 1], k = m.indices[t + 2];
            if (!own[i] || !own[j] || !own[k]) continue;
            const btVector3 p = m.vertices[i].position, q = m.vertices[j].position, r = m.vertices[k].position;
            c.area += std::fabs((q - p).cross(r - p).z()) * .5f; list.push_back((p.z() + q.z() + r.z()) / 3);
        }
        if (!list.empty()) c.z = quantile(.6f);
        candidates.push_back(c); largest = std::max(largest, c.area);
    }
    const Candidate* iris = nullptr;
    for (const auto& c : candidates) if (c.area > .2f * largest && c.area > 1e-4f && (!iris || c.z < iris->z)) iris = &c;
    if (!iris) return false;
    const float front = iris->z;
    std::vector<uint8_t> chosen(m.vertices.size(), 0);
    { const auto& mat = m.materials[size_t(iris - candidates.data())]; const size_t end = std::min(m.indices.size(), size_t(mat.first) + mat.count); for (size_t t = mat.first; t < end; ++t) if (const unsigned v = m.indices[t]; own[v] && m.vertices[v].position.z() <= front + .12f) chosen[v] = 1; }
    std::erase_if(mine, [&](unsigned v) { return !chosen[v]; });
    if (mine.size() < 8) return false;
    btVector3 lo, hi;
    for (int axis = 0; axis < 3; ++axis) {
        list.clear(); for (unsigned v : mine) list.push_back(m.vertices[v].position[axis]);
        lo[axis] = quantile(.03f); hi[axis] = quantile(.97f);
    }
    auto& eye = out.eye;
    eye.middle = (lo + hi) * .5f; eye.width = hi.x() - lo.x(); eye.height = hi.y() - lo.y();
    if (!(eye.width >= .05f) || !(eye.height >= .05f) || eye.width > 5 || eye.height > 5) return false;
    // How far each bone below the eye turns with it: a bone that inherits from the eye adds its share, or takes it back.
    std::vector<int> linkOf(m.bones.size(), -1);
    out.links.push_back({m.bones[size_t(bone)].position, 1, -1}); linkOf[size_t(bone)] = 0;
    for (auto i : m.order) {
        const auto& b = m.bones[i];
        if (int(i) == bone || !below[i] || b.parent < 0 || linkOf[size_t(b.parent)] < 0 || out.links.size() >= 8) continue;
        linkOf[i] = int(out.links.size()); out.links.push_back({b.position, std::clamp(out.links[size_t(linkOf[size_t(b.parent)])].turn + (b.inheritRotation && b.inherit == bone ? b.coefficient : 0.f), -2.f, 2.f), linkOf[size_t(b.parent)]});
    }
    auto linkAt = [&](unsigned v) { const auto& q = m.vertices[v]; size_t best = 0; for (size_t k = 1; k < 4; ++k) if (q.weights[k] > q.weights[best]) best = k; const int b = q.bones[best]; return b >= 0 && size_t(b) < linkOf.size() && linkOf[size_t(b)] >= 0 ? unsigned(linkOf[size_t(b)]) : 0u; };
    // Places all over it, each with the area it stands for.
    struct FaceAt { std::array<btVector3, 3> at; unsigned link; const btVector3& operator[](size_t k) const { return at[k]; } };
    std::vector<FaceAt> faces;
    for (size_t t = 0; t + 2 < m.indices.size(); t += 3) {
        const unsigned a = m.indices[t], b = m.indices[t + 1], c = m.indices[t + 2];
        if (!own[a] || !own[b] || !own[c]) continue;
        const btVector3 p = m.vertices[a].position, q = m.vertices[b].position, r = m.vertices[c].position, middle = (p + q + r) / 3.f;
        if (std::fabs((q - p).cross(r - p).z()) > 2e-9f && std::fabs(middle.x() - eye.middle.x()) < .65f * eye.width && std::fabs(middle.y() - eye.middle.y()) < .65f * eye.height && middle.z() <= front + .12f) faces.push_back({{p, q, r}, linkAt(a)});
    }
    if (faces.size() < 4) return false;
    while (faces.size() < 150) {
        std::vector<FaceAt> finer; finer.reserve(faces.size() * 4);
        for (const auto& f : faces) { const btVector3 a = (f[0] + f[1]) * .5f, b = (f[1] + f[2]) * .5f, c = (f[2] + f[0]) * .5f; finer.push_back({{f[0], a, c}, f.link}); finer.push_back({{a, f[1], b}, f.link}); finer.push_back({{c, b, f[2]}, f.link}); finer.push_back({{a, b, c}, f.link}); }
        faces = std::move(finer);
    }
    const size_t step = std::max<size_t>(1, faces.size() / 700);
    float area = 0;
    for (size_t i = 0; i < faces.size(); i += step) {
        const auto& f = faces[i]; const float s = std::fabs((f[1] - f[0]).cross(f[2] - f[0]).z()) * .5f; const btVector3 at = (f[0] + f[1] + f[2]) / 3.f;
        out.points.push_back({at, s, false, f.link}); area += s;
    }
    if (!(area > 0)) return false;
    // How far the iris goes aside for a turn of its bone.
    float way = 0; out.turned(10, 0, [&](const Socket::Point& p, const btVector3& q) { way += (q.x() - p.at.x()) * p.area; });
    eye.lever = std::max(1e-3f, std::fabs(way / area) / std::sin(10 * Degree)); eye.there = true;
    // The lids and the skin around them: the parts a blink moves. The white: by its name; on a face of one part, what lies
    // behind the iris in that part and does not move.
    out.lids.over(eye.middle, eye.width * 1.08f, eye.height * 1.08f); out.white.over(eye.middle, eye.width * 1.08f, eye.height * 1.08f);
    std::vector<unsigned> open;
    bool named = false;
    for (const auto& mat : m.materials) {
        if (mat.alpha <= .05f) continue;
        const bool white = whiteByName(mat.name); bool moves = false;
        const size_t end = std::min(m.indices.size(), size_t(mat.first) + mat.count);
        if (!white) for (size_t i = mat.first; i < end && !moves; ++i) moves = lidMoves[m.indices[i]];
        if (!white && !moves) continue;
        for (size_t t = mat.first; t + 2 < end; t += 3) {
            const unsigned a = m.indices[t], b = m.indices[t + 1], c = m.indices[t + 2];
            if (own[a] || own[b] || own[c]) continue;
            const btVector3 p = m.vertices[a].position, q = m.vertices[b].position, r = m.vertices[c].position, middle = (p + q + r) / 3.f;
            if (std::fabs(middle.x() - eye.middle.x()) > 2.2f * eye.width || std::fabs(middle.y() - eye.middle.y()) > 1.8f * eye.height || middle.z() > front + 1 || middle.z() < front - .6f) continue;
            if (white) { out.white.add(p, q, r); named = true; }
            else if (!lidMoves[a] && !lidMoves[b] && !lidMoves[c] && middle.z() > front + .01f && m.vertices[a].normal.z() + m.vertices[b].normal.z() + m.vertices[c].normal.z() < -.6f) open.push_back(unsigned(t));
            else out.lids.add(p, q, r);
        }
    }
    for (unsigned t : open) { const btVector3 p = m.vertices[m.indices[t]].position, q = m.vertices[m.indices[t + 1]].position, r = m.vertices[m.indices[t + 2]].position; if (named) out.lids.add(p, q, r); else out.white.add(p, q, r); }
    for (auto& p : out.points) p.shown = p.at.z() <= std::min(out.lids.at(p.at.x(), p.at.y()), out.white.at(p.at.x(), p.at.y())) + 1e-3f;
    out.rest = out.look(0, 0, {0, 0, 0}).shown;
    // An iris one hardly sees, or one with nothing around it, tells nothing of how far it may go.
    eye.measured = out.rest >= .15f && !(out.lids.empty() && out.white.empty());
    (void)side;
    return true;
}
// For each way the farthest place at which seven tenths of what shows at rest still show, no more than a thirtieth is cut by
// the white and as little comes through a lid; and how far forward the iris has to come for that.
void limitsOf(Socket& s, int side) {
    auto& eye = s.eye;
    if (!eye.measured) return;
    const float out = side == 0 ? 1.f : -1.f;
    const struct { Eye::Way way; float x, y, unit; } ways[] = {{Eye::Out, out, 0, eye.width}, {Eye::In, -out, 0, eye.width}, {Eye::Up, 0, 1, eye.height}, {Eye::Down, 0, -1, eye.height}};
    for (const auto& w : ways) {
        float best = 0, forward = 0;
        for (int k = 1; k <= 9; ++k) {
            const float way = float(k) * .05f * w.unit, angle = std::asin(std::min(.42f, way / eye.lever)) / Degree, rest = way - eye.lever * std::sin(angle * Degree);
            bool fits = false; Socket::Seen seen; float push = 0;
            for (float p : {0.f, .02f, .04f, .07f, .1f, .14f, .18f}) {
                seen = s.look(angle * w.x, angle * w.y, btVector3(w.x * rest, w.y * rest, -p * eye.width));
                if (seen.cut <= .03f && seen.through <= .03f) { fits = true; push = p; break; }
            }
            if (!fits || seen.shown < .7f * s.rest) break;
            best = float(k) * .05f; forward = push;
        }
        eye.limit[w.way] = best; eye.forward[w.way] = forward;
    }
}
const std::initializer_list<const char*> EyeNames[2] = {{"左目", "eye_l", "Eye_L", "left eye"}, {"右目", "eye_r", "Eye_R", "right eye"}};

} // namespace

Eye measureEye(const Model& m, int side, int bone) {
    Shape shape; const Names names(m); Socket s;
    if (socketOf(m, side, bone, lidsOf(m, names, shape), s)) limitsOf(s, side);
    return s.eye;
}
EyePlace placeEye(const Eye& eye, int side, float yaw, float up) {
    // Softly into the limit, and inside an oval: the corners of the eye hold less than its sides.
    auto soft = [](float v, float limit) { return limit > 1e-6f ? limit * std::tanh(v / limit) : 0.f; };
    const auto wx = (yaw > 0) == (side == 0) ? Eye::Out : Eye::In, wy = up > 0 ? Eye::Up : Eye::Down;
    float x = soft(PerDegree * std::fabs(yaw), eye.limit[wx]), y = soft(PerDegree * std::fabs(up), eye.limit[wy]);
    const float ex = eye.limit[wx] > 1e-6f ? x / eye.limit[wx] : 0, ey = eye.limit[wy] > 1e-6f ? y / eye.limit[wy] : 0, e = std::sqrt(ex * ex + ey * ey);
    if (e > 1) { x /= e; y /= e; }
    const float forward = std::min(.2f, eye.forward[wx] * std::min(1.f, ex) + eye.forward[wy] * std::min(1.f, ey));
    x = std::copysign(x * eye.width, yaw); y = std::copysign(y * eye.height, up);
    const float ax = std::asin(std::clamp(x / eye.lever, -.42f, .42f)), ay = std::asin(std::clamp(y / eye.lever, -.42f, .42f));
    return {ax / Degree, ay / Degree, btVector3(x - eye.lever * std::sin(ax), y - eye.lever * std::sin(ay), forward * eye.width)};
}
EyeCheck checkEye(const Model& m, int side, float yaw, float up, bool placed) {
    const auto face = faceOf(m); Shape shape; Socket s; EyeCheck out;
    if (!socketOf(m, side, face->eye[side].bone, lidsOf(m, Names(m), shape), s) || !s.eye.measured) return out;
    Socket::Seen seen;
    if (placed) { const auto p = placeEye(face->eye[side], side, yaw, up); seen = s.look(p.yaw, p.up, btVector3(p.shift.x(), p.shift.y(), -p.shift.z())); }
    else seen = s.look(yaw, up, btVector3(0, 0, 0));
    out.there = true; out.rest = s.rest; out.seen = seen.shown; out.cut = seen.cut; out.through = seen.through;
    return out;
}

Face measureFace(const Model& m) {
    Face f; const Names names(m); f.morph = names.morph;
    const size_t n = m.vertices.size();
    Shape shape;
    // The eyes first: an iris is the measure of everything else.
    const auto lidMoves = lidsOf(m, names, shape);
    float iris = 0; int irises = 0;
    for (int s = 0; s < 2; ++s) {
        Socket socket;
        if (socketOf(m, s, boneNamed(m, EyeNames[s]), lidMoves, socket)) { limitsOf(socket, s); iris += socket.eye.height; ++irises; }
        f.eye[s] = socket.eye;
    }
    // The lids: the upper one's fall and the lower one's rise at the middle of each eye when both are shut.
    std::vector<unsigned> upper[2], lower[2]; float opening[2] = {0, 0}, fall[2] = {0, 0}, centre[2] = {0, 0}, reach[2] = {0, 0};
    shape.clear(n);
    if (f.has(KeyBlink)) shape.add(m, f.morph[KeyBlink], 1);
    else if (f.has(KeyBlinkL) && f.has(KeyBlinkR)) { shape.add(m, f.morph[KeyBlinkL], 1); shape.add(m, f.morph[KeyBlinkR], 1); }
    for (int s = 0; s < 2; ++s) {
        auto mine = [&](unsigned v) { return (m.vertices[v].position.x() > 0) == (s == 0) && shape.by[v].length2() > 1e-10f; };
        float least = 0, lo = Far, hi = -Far;
        for (unsigned v : shape.moved) if (mine(v)) least = std::min(least, shape.by[v].y());
        if (!(least < -1e-4f)) continue;
        for (unsigned v : shape.moved) if (mine(v) && shape.by[v].y() < .3f * least) { const float x = m.vertices[v].position.x(); lo = std::min(lo, x); hi = std::max(hi, x); }
        if (!(hi - lo >= .05f)) continue;
        const float middle = (lo + hi) * .5f, near_ = .22f * (hi - lo); float down = 0, up = 0;
        auto inside = [&](unsigned v) { return mine(v) && std::fabs(m.vertices[v].position.x() - middle) < near_; };
        for (unsigned v : shape.moved) if (inside(v)) { down = std::min(down, shape.by[v].y()); up = std::max(up, shape.by[v].y()); }
        float falls = 0, rises = 0;
        for (unsigned v : shape.moved) if (inside(v)) {
            const float y = shape.by[v].y();
            if (y < .6f * down) { upper[s].push_back(v); falls -= y; }
            else if (y > .6f * std::max(up, 1e-6f) && y > 1e-4f) { lower[s].push_back(v); rises += y; }
        }
        if (upper[s].size() < 2) { upper[s].clear(); lower[s].clear(); continue; }
        centre[s] = middle; reach[s] = near_;
        fall[s] = falls / float(upper[s].size()); opening[s] = fall[s] + (lower[s].empty() ? 0.f : rises / float(lower[s].size()));
    }
    const int lids = (opening[0] > 0) + (opening[1] > 0);
    if (irises) f.iris = iris / float(irises); else if (lids) f.iris = (opening[0] + opening[1]) / float(lids) / .9f;
    if (!(f.iris > .02f)) f.iris = .31f;
    if (lids) f.lid = std::clamp((fall[0] + fall[1]) / float(lids) / f.iris, .2f, 1.6f);
    // What moves something below the neck as well is no expression of a face (a height, a dress).
    const int neck = boneNamed(m, {"首", "neck", "Neck"}); const float below = neck >= 0 ? m.bones[size_t(neck)].position.y() - .1f : -Far;
    struct Side { float left = 0, right = 0; bool known = false; }; std::array<Side, KeyCount> sides{};
    // A key named for a whole emotion may also move the eyes or hide geometry. Only accept a lip key
    // whose motion falls on this face's own vowel vertices. The extra mask is temporary and built once.
    std::vector<uint8_t> lips;
    if (f.has(KeyAche) || f.has(KeyAcheOpen)) lips.resize(n);
    for (const auto& row : table()) {
        const Key k = row.key; int& morph = f.morph[k];
        if (morph < 0) continue;
        shape.clear(n); shape.add(m, morph, 1);
        if (shape.bad) { morph = -1; continue; }
        float most = 0, low = 0, high = 0, sum = 0, under = 0; auto& side = sides[k];
        for (unsigned v : shape.moved) {
            const btVector3& d = shape.by[v]; const float l = d.length(); const btVector3& at = m.vertices[v].position;
            most = std::max(most, l); low = std::min(low, d.y()); high = std::max(high, d.y()); sum += l; (at.x() > 0 ? side.left : side.right) += l;
            if (at.y() < below) under += l;
        }
        if (sum > 0 && under > .05f * sum) { morph = -1; continue; }
        side.known = sum > 0; f.material[k] = shape.material && !(sum > 0);
        const bool vowel = k >= KeyA && k <= KeyO; const float way = (vowel ? high - low : most) / f.iris;
        // Some models move a large graphic from inside the head to display a comic sweat drop or tears.
        // Keep these available to Face Poser. Automatic expressions use small facial motions only.
        if ((k == KeyTears || k == KeySweat || k == KeyBlush) && most > 2.f * f.iris) { morph = -1; continue; }
        if (vowel && !lips.empty() && way > .02f && way < 1.6f) {
            for (unsigned v : shape.moved) if (shape.by[v].length2() > 1e-10f) lips[v] = 1;
        }
        if (k == KeyAche || k == KeyAcheOpen) {
            const auto* source = m.morphs[size_t(morph)];
            float onLips = 0;
            for (unsigned v : shape.moved) if (lips[v]) onLips += shape.by[v].length();
            if (nanoemModelMorphGetType(source) != NANOEM_MODEL_MORPH_TYPE_VERTEX ||
                nanoemModelMorphGetCategory(source) != NANOEM_MODEL_MORPH_CATEGORY_LIP ||
                !(sum > 0 && onLips >= .90f * sum && way > .04f && way < .95f)) { morph = -1; continue; }
        }
        if (vowel && !f.mouthThere && way > .02f && sum > 0) {
            // The mouth is where a vowel opens it: the middle of what moves, as far forward as the lips.
            btVector3 middle(0, 0, 0); std::vector<float> front;
            for (unsigned v : shape.moved) { const float l = shape.by[v].length(); const btVector3& at = m.vertices[v].position; middle += at * (l / sum); if (l > .3f * most && std::isfinite(at.z())) front.push_back(at.z()); }
            if (!front.empty()) { const auto n = front.begin() + ptrdiff_t(front.size() / 7); std::nth_element(front.begin(), n, front.end()); middle.setZ(*n); }
            f.mouth = middle; f.mouthThere = std::isfinite(middle.length2());
        }
        if (way > .02f) f.travel[k] = way;
        else if (shape.bone || shape.material || (k >= KeyTears && k <= KeyBlush) || k == KeyDull || k == KeyPupil || k >= KeyLookL) f.travel[k] = row.usual;
        else { morph = -1; continue; }     // a name without a shape
        if (k <= KeySmileR) {
            float shut = 0; int eyes = 0;
            for (int s = 0; s < 2; ++s) {
                if (!(opening[s] > 0)) continue;
                float down = 0, up = 0;
                for (unsigned v : upper[s]) down -= shape.by[v].y();
                for (unsigned v : lower[s]) up += shape.by[v].y();
                up = lower[s].empty() ? 0.f : up / float(lower[s].size());
                // Many a blink leaves the lower lid where it is: a smile's own rise there is then all that tells of it.
                float highest = 0, rise = 0; int rising = 0;
                auto mine = [&](unsigned v) { const auto& p = m.vertices[v].position; return (p.x() > 0) == (s == 0) && std::fabs(p.x() - centre[s]) < reach[s] && shape.by[v].y() > 1e-4f; };
                for (unsigned v : shape.moved) if (mine(v)) highest = std::max(highest, shape.by[v].y());
                for (unsigned v : shape.moved) if (mine(v) && shape.by[v].y() > .6f * highest) { rise += shape.by[v].y(); ++rising; }
                if (rising) up = std::max(up, rise / float(rising));
                const float c = (down / float(upper[s].size()) + up) / opening[s];
                if (k == KeyBlink || k == KeySmile || c > .3f) { shut += c; ++eyes; }
            }
            f.closes[k] = eyes ? std::clamp(shut / float(eyes), .2f, 1.4f) : 1.f;
        }
    }
    // Names lie about the side on one model in fourteen; the vertices do not. A shape for one side that moves both is none, and
    // one alone is of no use: the other side would have to do without.
    static constexpr std::array<std::pair<Key, Key>, 8> pairs{{{KeyBlinkL, KeyBlinkR}, {KeySmileL, KeySmileR}, {KeyWorryL, KeyWorryR}, {KeyAngryL, KeyAngryR}, {KeyUpL, KeyUpR}, {KeyDownL, KeyDownR}, {KeyCornerUpL, KeyCornerUpR}, {KeyCornerDownL, KeyCornerDownR}}};
    for (const auto& [l, r] : pairs) {
        auto sided = [&](Key k) { const auto& s = sides[k]; return f.has(k) && s.known && std::min(s.left, s.right) < .1f * (s.left + s.right); };
        if (!sided(l) || !sided(r) || (sides[l].left > sides[l].right) == (sides[r].left > sides[r].right)) { f.morph[l] = f.morph[r] = -1; continue; }
        if (sides[l].left < sides[l].right) { std::swap(f.morph[l], f.morph[r]); std::swap(f.travel[l], f.travel[r]); std::swap(f.closes[l], f.closes[r]); }
    }
    return f;
}
std::shared_ptr<const Face> faceOf(const Model& m) {
    std::lock_guard lock(m.faceMutex);
    if (!m.face) m.face = std::make_shared<const Face>(measureFace(m));
    return m.face;
}

} // namespace mmd::life
