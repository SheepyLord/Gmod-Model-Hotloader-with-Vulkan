#pragma once
#include "runtime.hpp"
#include <span>
namespace mmd {
// RTX Remix draws a character through Direct3D's fixed function, from vertices of 36 bytes: position, normal, colour and one
// UV. Such a character's vertices are not deformed into its snapshot. The snapshot holds what they are made from (the bone
// palette, the positions an expression moves, the UVs a texture morph moves), and the thread that draws skins each draw's own
// vertices straight into the vertex buffer it uploads: one pass, only over what is drawn, and no thread waits for another.
// What else wants the vertices: a shot reads a copy made beside the snapshot (Instance::readVertices), and the character goes on
// streaming; an editor or a probe asks for a snapshot with all of them (Instance::requireCpuVertices), made as before.
// Every value is computed as Instance::publish computes it, with the same steps (skin_packet.hpp): the bytes are the same.

// A model's vertices for that, in place of Model::SkinLayout and in its order: groups of vertices with the same bones, cut into
// blocks of eight. A block's numbers lie together, in the order they are read. Built once per model (Model::streamLayout).
struct StreamLayout {
    struct Group {int influences=0;std::array<int,4> bones{-1,-1,-1,-1};unsigned first=0,count=0;size_t data=0;};   // its blocks, and where the first lies
    std::vector<int> order,sorted;      // the vertex in each place (-1: none), and the place of each vertex (-1: in `scalar`)
    std::vector<Group> groups;
    std::vector<unsigned> scalar;       // SDEF and QDEF vertices, ascending
    unsigned identityBone=0;
    std::vector<unsigned> blockGroup;   // the group a block belongs to
    std::vector<uint8_t> blockLanes;    // how many of its eight vertices are there (the last block of a group can have fewer)
    // Rows of eight floats, aligned to 32 bytes: position x, y, z, normal x, y, z, a weight per influence (none for a single
    // one, whose weight is 1), u, v.
    std::vector<float> storage;float* data=nullptr;
    static constexpr unsigned rows(int influences){return 8u+(influences>1?unsigned(influences):0u);}
    const float* block(size_t b) const {const auto& g=groups[blockGroup[b]];return data+g.data+(b-g.first)*rows(g.influences)*8;}
    const float* uvs(size_t b) const {const auto& g=groups[blockGroup[b]];return data+g.data+((b-g.first+1)*rows(g.influences)-2)*8;}
    // For the exact bounds without skinning every vertex: per palette entry (the bones, then the identity) the box of the rest
    // positions it moves, as centre and half size (negative: none), and the groups it moves, moved[firstMoved[b]] to
    // moved[firstMoved[b+1]]. SDEF and QDEF vertices are in neither.
    std::vector<std::array<float,6>> boxes;
    std::vector<unsigned> firstMoved,moved;
    size_t bytes() const;
    StreamLayout()=default;
    StreamLayout(const StreamLayout&)=delete;
    StreamLayout& operator=(const StreamLayout&)=delete;
};
std::shared_ptr<const StreamLayout> buildStreamLayout(const Model&,const Model::SkinLayout&);
// The other form again, without sorting the vertices once more: for a reader that wants all of them.
void unpackStreamLayout(const Model&,const StreamLayout&,Model::SkinLayout&);

// Some blocks with other values than the layout's: `Rows` rows of eight (positions: x, y, z; UVs: u, v).
template<unsigned Rows> struct BlockValues {
    std::vector<int> slot;              // per block: its place in `data`, or -1
    std::vector<float> data;
    std::vector<unsigned> blocks;       // the blocks replaced, in the order they were
    const float* find(size_t block) const {return slot[block]<0?nullptr:&data[size_t(slot[block])*Rows*8];}
    void reset(size_t count){if(slot.size()!=count)slot.assign(count,-1);else for(auto b:blocks)slot[b]=-1;blocks.clear();data.clear();}
    // The block's values, copied from the layout's at its first use.
    float* edit(size_t block,const float* rest){
        if(slot[block]<0){slot[block]=int(blocks.size());blocks.push_back(unsigned(block));data.insert(data.end(),rest,rest+Rows*8);}
        return &data[size_t(slot[block])*Rows*8];
    }
};
using MovedPositions=BlockValues<3>;
using MovedUvs=BlockValues<2>;

// What a snapshot's vertices are made from (Snapshot::source). Immutable once published: draws queued for Source's render
// thread hold the snapshot.
struct SkinSource {
    std::shared_ptr<const StreamLayout> stream;
    std::shared_ptr<const MovedPositions> positions;    // null: the model's
    std::shared_ptr<const MovedUvs> uvs;
    std::vector<float> palette;                         // 12 floats per bone and for the identity: rest pose to Source's world
    std::vector<DrawVertex> scalar;                     // SDEF and QDEF vertices, deformed already (StreamLayout::scalar)
    btVector3 fallbackNormal{0,1,0};                    // for a normal without a length
};
// The smallest box around every vertex the source makes, SDEF and QDEF ones included: the very values the vertices have. A
// bone whose own box lies inside what is found so far cannot widen it, so few vertices are computed.
struct BoundsScratch {std::vector<float> world;std::vector<uint32_t> seen;uint32_t stamp=0;size_t evaluated=0;};
void skinBounds(const SkinSource&,btVector3& minimum,btVector3& maximum,BoundsScratch&);
// Every vertex of the model as publish() makes it, except its tangent and the fields the fixed function never reads.
void skinEverything(const SkinSource&,const Model&,std::vector<DrawVertex>& out);
// The same for some vertices of the model, in any order.
void skinSome(const SkinSource&,std::span<const unsigned> vertices,DrawVertex* out);
// The UV vertex `i` of the model has now.
std::array<float,2> skinnedUv(const SkinSource&,unsigned i);
// An expression moves few of a character's vertices, so what is uploaded again for it is asked by pages of blocks, in the
// layout's order: Snapshot::pageChanged holds the sequence at which an expression or a texture morph last moved one.
constexpr unsigned PageBlocks=32;
// What an instance keeps from pose to pose: the blocks its expression and its texture morphs replace, for the weights they
// were made with. A pose that changes them writes to another set, as queued draws may still read the last ones.
struct Streaming {
    std::shared_ptr<const StreamLayout> layout;
    std::vector<uint64_t> pageChanged;uint64_t pagesChanged=0,scalarsChanged=0;   // the snapshot's, for the next one
    std::vector<std::pair<unsigned,float>> vertexWeights;std::shared_ptr<const MovedPositions> positions;std::unordered_map<unsigned,btVector3> scalarMoves;
    uint64_t uvVersion=0;std::shared_ptr<const MovedUvs> uvs;std::unordered_map<unsigned,std::array<float,2>> scalarUvs;
    std::vector<std::shared_ptr<MovedPositions>> positionRing;std::vector<std::shared_ptr<MovedUvs>> uvRing;
    BoundsScratch bounds;
    template<class T> static std::shared_ptr<T> spare(std::vector<std::shared_ptr<T>>& ring){
        for(auto& one:ring)if(one.use_count()==1){std::atomic_thread_fence(std::memory_order_acquire);return one;}
        auto fresh=std::make_shared<T>();if(ring.size()<4)ring.push_back(fresh);return fresh;
    }
};

// One draw's vertices, run by run; its indices count them in that order.
struct StreamRun {
    static constexpr unsigned Scalars=~0u;
    unsigned group=0;       // of the blocks [first,first+count), all of one page; Scalars: SDEF and QDEF vertices, StreamChunk::scalars [first,first+count)
    unsigned first=0,count=0;
    unsigned mask=0;        // where the blocks' lanes are listed (StreamChunk::masks)
    unsigned vertex=0;      // the first vertex the run makes
    float offset=0;         // how far the vertices lie out along their normals (coplanar layers under RTX Remix)
};
struct StreamChunk {
    std::vector<unsigned short> indices;
    std::vector<StreamRun> runs;
    std::vector<uint8_t> masks;         // per block of the runs: which of its eight vertices the draw uses
    std::vector<unsigned> scalars;      // vertices of StreamLayout::scalar, by their place there
    std::vector<unsigned> bones;        // the palette entries that move any of its vertices, ascending
    unsigned vertices=0;
    size_t bytes() const {return indices.capacity()*2+runs.capacity()*sizeof(StreamRun)+masks.capacity()+(scalars.capacity()+bones.capacity())*4;}
};
// The triangles of one part a draw covers: indices [first,first+count), without those for which one of the masks (one byte per
// triangle of the model; null: none) is 0.
struct StreamSegment {
    unsigned first=0,count=0;float offset=0;std::array<const uint8_t*,3> masks{};
    enum Holes:uint8_t {Any,Never,Maybe} holes=Any;   // all triangles, those of Model::solidTriangles, or the others
    // Bullet damage: one byte per triangle of the segment (empty: none), and the value the drawn ones have.
    std::span<const uint8_t> own{};uint8_t wanted=0;
};
// Cuts the segments, in their order, into draws of at most `triangles` triangles and 65,535 vertices. A vertex two segments
// share is in the draw once for each. Triangles keep their order and winding.
struct StreamScratch {std::vector<unsigned> stamp,ids,corners,blocks,scalars;std::vector<unsigned short> local;std::vector<uint8_t> lanes;unsigned generation=0;};
std::vector<StreamChunk> streamTopology(const Model&,const StreamLayout&,std::span<const StreamSegment>,unsigned triangles,StreamScratch&);
constexpr unsigned StreamStride=36;
// Writes the vertices of the chunk's runs [first,last), 36 bytes each, to where they belong in its buffer `out`: every byte once,
// in ascending order, with ordinary stores (the renderer reads the buffer right after, so its lines had better stay in the
// caches), and reads none back.
void streamVertices(const SkinSource&,const StreamChunk&,size_t first,size_t last,float* out);
inline void streamVertices(const SkinSource& s,const StreamChunk& chunk,float* out){streamVertices(s,chunk,0,chunk.runs.size(),out);}
// What of a chunk differs between the snapshot and a buffer last written at the sequence `uploaded`: the runs [first,last), all
// between the first and the last that hold a moved vertex. Empty when none does; all of them when that is most of the chunk.
struct StreamChange {size_t first=0,last=0;unsigned vertex=0,vertices=0;explicit operator bool()const{return last>first;}};
StreamChange changedRuns(const Snapshot&,const StreamLayout&,const StreamChunk&,uint64_t uploaded);
// The vertices of a chunk in its order, as indices into the model.
std::vector<unsigned> streamedVertices(const StreamLayout&,const StreamChunk&);
// The vertices of a chunk of what lies beneath a hole (damage.hpp DrawState::beneath): `depth` further in than the cloth, along
// its normals, or, where several vertices share a place, along the mean of theirs (fellows(vertex): all of them, itself among
// them; empty: it is alone), or the layer would open there. uv(vertex), where given, instead of the vertex's own.
void streamBeneath(const SkinSource&,const StreamChunk&,float depth,const std::function<std::span<const uint32_t>(unsigned)>& fellows,
                   const std::function<std::array<float,2>(unsigned)>& uv,float* out);
}
