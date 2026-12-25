#include "jobs.hpp"
#include "skin_stream.hpp"
#include "skin_packet.hpp"
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <stdexcept>
namespace mmd {
std::shared_ptr<const StreamLayout> buildStreamLayout(const Model& m,const Model::SkinLayout& l){
    auto out=std::make_shared<StreamLayout>();const size_t blocks=l.order.size()/SkinLanes,entries=size_t(l.identityBone)+1;
    out->order=l.order;out->sorted=l.sorted;out->scalar=l.scalar;out->identityBone=l.identityBone;
    out->blockGroup.resize(blocks);out->blockLanes.resize(blocks);out->groups.reserve(l.groups.size());size_t floats=0;
    for(const auto& g:l.groups){
        const unsigned first=g.first/SkinLanes,count=g.count/SkinLanes;
        for(unsigned b=first;b<first+count;b++){
            uint8_t lanes=0;while(lanes<SkinLanes&&l.order[size_t(b)*SkinLanes+lanes]>=0)lanes++;
            out->blockGroup[b]=unsigned(out->groups.size());out->blockLanes[b]=lanes;
        }
        // A single weight that is not 1 (no file has one: parse() makes them add up) keeps its row, beside an empty one.
        bool whole=true;for(size_t k=g.first;k<size_t(g.first)+g.count;k++)whole&=l.order[k]<0||l.w0[k]==1;
        StreamLayout::Group group{g.influences,g.bones,first,count,floats};if(g.influences==1&&!whole){group.influences=2;group.bones[1]=group.bones[0];}
        out->groups.push_back(group);floats+=size_t(count)*StreamLayout::rows(group.influences)*8;
    }
    // Whole cache lines may be fetched ahead of the last block.
    out->storage.resize(floats+16);out->data=reinterpret_cast<float*>((reinterpret_cast<uintptr_t>(out->storage.data())+63)&~uintptr_t(63));
    const std::vector<float>* rows[]={&l.px,&l.py,&l.pz,&l.nx,&l.ny,&l.nz};const std::vector<float>* weights[]={&l.w0,&l.w1,&l.w2,&l.w3};
    std::vector<btVector3> lower(entries,btVector3(BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT)),upper(entries,btVector3(-BT_LARGE_FLOAT,-BT_LARGE_FLOAT,-BT_LARGE_FLOAT));
    std::vector<std::vector<unsigned>> moved(entries);
    for(unsigned g=0;g<out->groups.size();g++){
        const auto& group=out->groups[g];float* at=out->data+group.data;
        for(size_t k=size_t(group.first)*SkinLanes;k<size_t(group.first+group.count)*SkinLanes;k+=SkinLanes){
            for(auto* row:rows){std::memcpy(at,&(*row)[k],32);at+=8;}
            if(group.influences>1)for(int i=0;i<group.influences;i++){std::memcpy(at,&(*weights[i])[k],32);at+=8;}
            for(unsigned lane=0;lane<SkinLanes;lane++){const int v=l.order[k+lane];at[lane]=v>=0?m.vertices[size_t(v)].uv[0]:0.f;at[8+lane]=v>=0?m.vertices[size_t(v)].uv[1]:0.f;}
            at+=16;
        }
        for(int i=0;i<group.influences;i++){
            const size_t bone=size_t(group.bones[i]);if(moved[bone].empty()||moved[bone].back()!=g)moved[bone].push_back(g);
            for(size_t k=size_t(group.first)*SkinLanes;k<size_t(group.first+group.count)*SkinLanes;k++)if(l.order[k]>=0){
                const btVector3 p(l.px[k],l.py[k],l.pz[k]);lower[bone].setMin(p);upper[bone].setMax(p);}
        }
    }
    out->boxes.resize(entries);out->firstMoved.reserve(entries+1);
    for(size_t b=0;b<entries;b++){
        out->firstMoved.push_back(unsigned(out->moved.size()));out->moved.insert(out->moved.end(),moved[b].begin(),moved[b].end());
        if(moved[b].empty()){out->boxes[b]={0,0,0,-1,-1,-1};continue;}
        const auto c=(lower[b]+upper[b])*.5f,h=(upper[b]-lower[b])*.5f;out->boxes[b]={c.x(),c.y(),c.z(),h.x(),h.y(),h.z()};
    }
    out->firstMoved.push_back(unsigned(out->moved.size()));out->moved.shrink_to_fit();
    return out;
}
void unpackStreamLayout(const Model& m,const StreamLayout& s,Model::SkinLayout& out){
    const size_t n=s.order.size();out.order=s.order;out.sorted=s.sorted;out.scalar=s.scalar;out.identityBone=s.identityBone;
    std::vector<float>* rows[]={&out.px,&out.py,&out.pz,&out.nx,&out.ny,&out.nz};std::vector<float>* weights[]={&out.w0,&out.w1,&out.w2,&out.w3};
    for(auto* a:{&out.px,&out.py,&out.pz,&out.nx,&out.ny,&out.nz,&out.tx,&out.ty,&out.tz,&out.w0,&out.w1,&out.w2,&out.w3})a->assign(n,0.f);
    for(const auto& g:s.groups){
        const float* at=s.data+g.data;out.groups.push_back({g.influences,g.bones,g.first*SkinLanes,g.count*SkinLanes});
        for(size_t b=g.first;b<size_t(g.first)+g.count;b++){
            const size_t k=b*SkinLanes;
            for(auto* row:rows){std::memcpy(&(*row)[k],at,32);at+=8;}
            if(g.influences>1)for(int i=0;i<g.influences;i++){std::memcpy(&(*weights[i])[k],at,32);at+=8;}
            else for(unsigned lane=0;lane<s.blockLanes[b];lane++)out.w0[k+lane]=1;
            at+=16;
            for(unsigned lane=0;lane<s.blockLanes[b];lane++){const size_t v=size_t(s.order[k+lane]);const auto t=v<m.tangents.size()?m.tangents[v]:btVector3(1,0,0);out.tx[k+lane]=t.x();out.ty[k+lane]=t.y();out.tz[k+lane]=t.z();}
        }
    }
}
size_t StreamLayout::bytes() const {
    return (order.capacity()+sorted.capacity()+scalar.capacity()+blockGroup.capacity()+storage.capacity()+firstMoved.capacity()+moved.capacity())*4+blockLanes.capacity()+groups.capacity()*sizeof(Group)+boxes.capacity()*sizeof(boxes[0]);
}
namespace {
MMDHL_AVX2_TARGET inline SkinPacket loadPacket(const float* rows){return {_mm256_loadu_ps(rows),_mm256_loadu_ps(rows+8),_mm256_loadu_ps(rows+16)};}
MMDHL_AVX2_TARGET inline SkinPacket broadcast(const btVector3& v){return {_mm256_set1_ps(v.x()),_mm256_set1_ps(v.y()),_mm256_set1_ps(v.z())};}
// One bone moves the packet whole: skinPacket with a weight of 1. The added zero is that of its empty sum, which turns -0 into 0.
template<bool position> MMDHL_AVX2_TARGET inline __m256 rigidRow(const float* row,const SkinPacket& v){
    const auto z=_mm256_broadcast_ss(row+2);__m256 last;
    if constexpr(position)last=_mm256_fmadd_ps(z,v.z,_mm256_broadcast_ss(row+3));else last=_mm256_mul_ps(z,v.z);
    const auto yz=_mm256_fmadd_ps(_mm256_broadcast_ss(row+1),v.y,last);
    return _mm256_add_ps(_mm256_fmadd_ps(_mm256_broadcast_ss(row),v.x,yz),_mm256_setzero_ps());
}
// A group's matrices, and the skinning of its blocks from their packed rows.
struct GroupSkin {
    const float* matrices[4];int influences;unsigned stride;
    GroupSkin(const SkinSource& s,const StreamLayout::Group& g):influences(g.influences),stride(StreamLayout::rows(g.influences)*8){
        for(int k=0;k<4;k++)matrices[k]=&s.palette[size_t(g.bones[k]>=0?g.bones[k]:0)*12];
    }
    template<bool position> MMDHL_AVX2_TARGET SkinPacket operator()(const float* block,const SkinPacket& v) const {
        if(influences==1)return {rigidRow<position>(matrices[0],v),rigidRow<position>(matrices[0]+4,v),rigidRow<position>(matrices[0]+8,v)};
        const float* weights[4]={block+48,block+56,block+64,block+72};return skinPacket<position>(matrices,weights,influences,0,v);
    }
};
}
MMDHL_AVX2_TARGET void skinBounds(const SkinSource& s,btVector3& minimum,btVector3& maximum,BoundsScratch& scratch){
    const auto& l=*s.stream;const size_t entries=l.boxes.size();
    float lo[3]={BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT},hi[3]={-BT_LARGE_FLOAT,-BT_LARGE_FLOAT,-BT_LARGE_FLOAT};
    SkinPacket low{_mm256_set1_ps(BT_LARGE_FLOAT),_mm256_set1_ps(BT_LARGE_FLOAT),_mm256_set1_ps(BT_LARGE_FLOAT)};
    SkinPacket high{_mm256_set1_ps(-BT_LARGE_FLOAT),_mm256_set1_ps(-BT_LARGE_FLOAT),_mm256_set1_ps(-BT_LARGE_FLOAT)};
    scratch.evaluated=0;
    auto evaluate=[&](const GroupSkin& skin,const StreamLayout::Group& g,size_t first,size_t last) MMDHL_AVX2_TARGET {
        const float* at=l.data+g.data+(first-g.first)*skin.stride;
        for(size_t block=first;block<last;block++,at+=skin.stride){
            const float* moved=s.positions?s.positions->find(block):nullptr;
            auto p=skin.template operator()<true>(at,loadPacket(moved?moved:at));
            if(const int lanes=l.blockLanes[block];lanes<int(SkinLanes)){
                // The empty lanes of a group's last block repeat its first vertex.
                const auto pick=_mm256_setr_epi32(0,lanes>1?1:0,lanes>2?2:0,lanes>3?3:0,lanes>4?4:0,lanes>5?5:0,lanes>6?6:0,0);
                p={_mm256_permutevar8x32_ps(p.x,pick),_mm256_permutevar8x32_ps(p.y,pick),_mm256_permutevar8x32_ps(p.z,pick)};
            }
            // A coordinate that is not a number changes nothing, as in publish().
            low={_mm256_min_ps(p.x,low.x),_mm256_min_ps(p.y,low.y),_mm256_min_ps(p.z,low.z)};
            high={_mm256_max_ps(p.x,high.x),_mm256_max_ps(p.y,high.y),_mm256_max_ps(p.z,high.z)};
        }
        scratch.evaluated+=last-first;
    };
    auto reduce=[&]() MMDHL_AVX2_TARGET {
        const __m256* from[]={&low.x,&low.y,&low.z,&high.x,&high.y,&high.z};
        for(int a=0;a<3;a++){
            alignas(32) float x[8],y[8];_mm256_store_ps(x,*from[a]);_mm256_store_ps(y,*from[a+3]);
            for(int k=0;k<8;k++){if(x[k]<lo[a])lo[a]=x[k];if(y[k]>hi[a])hi[a]=y[k];}
        }
    };
    // What an expression moves lies outside the boxes, which are those of the rest positions.
    if(s.positions)for(auto block:s.positions->blocks){const auto& g=l.groups[l.blockGroup[block]];evaluate(GroupSkin(s,g),g,block,size_t(block)+1);}
    for(const auto& v:s.scalar){const float p[]={v.x,v.y,v.z};for(int a=0;a<3;a++){if(p[a]<lo[a])lo[a]=p[a];if(p[a]>hi[a])hi[a]=p[a];}}
    // A vertex lies between the places its bones alone would give it (its weights add up to one): inside the box around their
    // boxes. The margin is far above what rounding can add.
    scratch.world.resize(entries*6);
    unsigned seeds[6]={};float extreme[6]={BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT};bool any=false;
    for(size_t b=0;b<entries;b++){
        const auto& box=l.boxes[b];float* world=&scratch.world[b*6];if(box[3]<0)continue;any=true;
        const float* m=&s.palette[b*12];
        for(int a=0;a<3;a++){
            const float* row=m+a*4;
            const float centre=row[0]*box[0]+row[1]*box[1]+row[2]*box[2]+row[3],half=std::fabs(row[0])*box[3]+std::fabs(row[1])*box[4]+std::fabs(row[2])*box[5];
            const float reach=half+1e-5f*(std::fabs(centre)+half)+.01f;world[a]=centre-reach;world[a+3]=centre+reach;
            if(world[a]<extreme[a]){extreme[a]=world[a];seeds[a]=unsigned(b);}
            if(-world[a+3]<extreme[a+3]){extreme[a+3]=-world[a+3];seeds[a+3]=unsigned(b);}
        }
    }
    if(any){
        if(scratch.seen.size()!=l.groups.size()||++scratch.stamp==0){scratch.seen.assign(l.groups.size(),0);scratch.stamp=1;}
        auto bone=[&](size_t b) MMDHL_AVX2_TARGET {
            for(unsigned i=l.firstMoved[b];i<l.firstMoved[b+1];i++){
                const unsigned g=l.moved[i];if(scratch.seen[g]==scratch.stamp)continue;scratch.seen[g]=scratch.stamp;
                const auto& group=l.groups[g];evaluate(GroupSkin(s,group),group,group.first,size_t(group.first)+group.count);
            }
            reduce();
        };
        reduce();
        for(auto seed:seeds)if(l.boxes[seed][3]>=0)bone(seed);
        // Written so that a box that is not a number is looked at.
        for(size_t b=0;b<entries;b++)if(l.boxes[b][3]>=0){const float* w=&scratch.world[b*6];
            if(!(w[0]>=lo[0]&&w[1]>=lo[1]&&w[2]>=lo[2]&&w[3]<=hi[0]&&w[4]<=hi[1]&&w[5]<=hi[2]))bone(b);}
    }
    reduce();
    minimum=btVector3(lo[0],lo[1],lo[2]);maximum=btVector3(hi[0],hi[1],hi[2]);
}
MMDHL_AVX2_TARGET static void skinGroups(const SkinSource& s,size_t first,size_t last,std::vector<DrawVertex>& out){
    const auto& l=*s.stream;const auto fallback=broadcast(s.fallbackNormal);
    for(size_t i=first;i<last;i++){
        const auto& g=l.groups[i];const GroupSkin skin(s,g);const float* at=l.data+g.data;
        for(size_t block=g.first;block<size_t(g.first)+g.count;block++,at+=skin.stride){
            const float* moved=s.positions?s.positions->find(block):nullptr;
            const auto p=skin.template operator()<true>(at,loadPacket(moved?moved:at));const auto n=unitNormal(skin.template operator()<false>(at,loadPacket(at+24)),fallback);
            alignas(32) float v[6][8];_mm256_store_ps(v[0],p.x);_mm256_store_ps(v[1],p.y);_mm256_store_ps(v[2],p.z);_mm256_store_ps(v[3],n.x);_mm256_store_ps(v[4],n.y);_mm256_store_ps(v[5],n.z);
            const float* slid=s.uvs?s.uvs->find(block):nullptr;const float* uv=slid?slid:at+skin.stride-16;
            for(unsigned lane=0;lane<l.blockLanes[block];lane++){auto& d=out[size_t(l.order[block*SkinLanes+lane])];
                d.x=v[0][lane];d.y=v[1][lane];d.z=v[2][lane];d.nx=v[3][lane];d.ny=v[4][lane];d.nz=v[5][lane];d.u=uv[lane];d.v=uv[8+lane];}
        }
    }
}
void skinEverything(const SkinSource& s,const Model& model,std::vector<DrawVertex>& out){
    // No two groups have a vertex in common. (A buffer that has served before keeps what nobody writes: its defaults.)
    const auto& l=*s.stream;if(out.size()!=model.vertices.size())out.assign(model.vertices.size(),DrawVertex{});
    parallelFor(l.groups.size(),256,[&](size_t begin,size_t end){skinGroups(s,begin,end,out);});
    for(size_t k=0;k<l.scalar.size()&&k<s.scalar.size();k++)out[l.scalar[k]]=s.scalar[k];
}
MMDHL_AVX2_TARGET void skinSome(const SkinSource& s,std::span<const unsigned> vertices,DrawVertex* out){
    const auto& l=*s.stream;const auto fallback=broadcast(s.fallbackNormal);
    // Neighbours in the list mostly share a block.
    size_t made=~size_t(0);alignas(32) float v[6][8];const float* uv=nullptr;
    for(size_t k=0;k<vertices.size();k++){
        const int place=l.sorted[vertices[k]];auto& d=out[k];
        if(place<0){d=s.scalar[size_t(std::lower_bound(l.scalar.begin(),l.scalar.end(),vertices[k])-l.scalar.begin())];continue;}
        const size_t block=size_t(place)/SkinLanes,lane=size_t(place)%SkinLanes;
        if(block!=made){
            const auto& g=l.groups[l.blockGroup[block]];const GroupSkin skin(s,g);const float* at=l.block(block);const float* moved=s.positions?s.positions->find(block):nullptr;
            const auto p=skin.template operator()<true>(at,loadPacket(moved?moved:at));const auto n=unitNormal(skin.template operator()<false>(at,loadPacket(at+24)),fallback);
            _mm256_store_ps(v[0],p.x);_mm256_store_ps(v[1],p.y);_mm256_store_ps(v[2],p.z);_mm256_store_ps(v[3],n.x);_mm256_store_ps(v[4],n.y);_mm256_store_ps(v[5],n.z);
            const float* slid=s.uvs?s.uvs->find(block):nullptr;uv=slid?slid:at+skin.stride-16;made=block;
        }
        d=DrawVertex{};d.x=v[0][lane];d.y=v[1][lane];d.z=v[2][lane];d.nx=v[3][lane];d.ny=v[4][lane];d.nz=v[5][lane];d.u=uv[lane];d.v=uv[8+lane];
    }
}
std::array<float,2> skinnedUv(const SkinSource& s,unsigned i){
    const auto& l=*s.stream;const int place=l.sorted[i];
    if(place<0){const auto& v=s.scalar[size_t(std::lower_bound(l.scalar.begin(),l.scalar.end(),i)-l.scalar.begin())];return {v.u,v.v};}
    const size_t block=size_t(place)/SkinLanes,lane=size_t(place)%SkinLanes;const float* slid=s.uvs?s.uvs->find(block):nullptr;const float* uv=slid?slid:l.uvs(block);
    return {uv[lane],uv[8+lane]};
}
std::vector<StreamChunk> streamTopology(const Model& m,const StreamLayout& l,std::span<const StreamSegment> segments,unsigned triangles,StreamScratch& scratch){
    constexpr size_t Vertices=65535;   // the last index a 16-bit buffer can name without meaning a cut strip
    const size_t n=m.vertices.size(),blocks=l.order.size()/SkinLanes;
    if(!triangles)throw std::runtime_error("Invalid character draw size");
    if(scratch.stamp.size()<n){scratch.stamp.resize(n,0);scratch.local.resize(n);}
    if(scratch.lanes.size()<blocks)scratch.lanes.resize(blocks,0);
    std::vector<StreamChunk> out;StreamChunk chunk;unsigned held=0;
    std::vector<unsigned> bones;
    auto close=[&]{
        if(chunk.indices.empty()){chunk=StreamChunk{};held=0;return;}
        bones.clear();
        for(const auto& run:chunk.runs){
            if(run.group!=StreamRun::Scalars){const auto& g=l.groups[run.group];for(int i=0;i<g.influences;i++)bones.push_back(unsigned(g.bones[i]));}
            else for(unsigned k=run.first;k<run.first+run.count;k++)for(int b:m.vertices[l.scalar[chunk.scalars[k]]].bones)bones.push_back(b>=0&&unsigned(b)<l.identityBone?unsigned(b):l.identityBone);
        }
        std::sort(bones.begin(),bones.end());bones.erase(std::unique(bones.begin(),bones.end()),bones.end());
        chunk.bones=bones;chunk.indices.shrink_to_fit();chunk.runs.shrink_to_fit();chunk.masks.shrink_to_fit();chunk.scalars.shrink_to_fit();
        out.push_back(std::move(chunk));chunk=StreamChunk{};held=0;
    };
    for(const auto& segment:segments){
        if(segment.first%3||segment.count%3||segment.first>m.indices.size()||segment.count>m.indices.size()-segment.first||
           (segment.holes!=StreamSegment::Any&&m.solidTriangles.size()*3!=m.indices.size())||(!segment.own.empty()&&segment.own.size()*3!=segment.count))throw std::runtime_error("Invalid character mesh range");
        const unsigned end=segment.first+segment.count;
        for(unsigned at=segment.first;at<end;){
            if(++scratch.generation==0){std::fill(scratch.stamp.begin(),scratch.stamp.end(),0u);scratch.generation=1;}
            scratch.ids.clear();scratch.corners.clear();scratch.blocks.clear();scratch.scalars.clear();
            for(;at<end;at+=3){
                const size_t t=at/3;bool drawn=segment.holes==StreamSegment::Any||(m.solidTriangles[t]!=0)==(segment.holes==StreamSegment::Never);
                for(auto* mask:segment.masks)drawn&=!mask||mask[t]!=0;
                if(!segment.own.empty())drawn&=segment.own[t-segment.first/3]==segment.wanted;
                if(!drawn)continue;
                if(held==triangles)break;
                unsigned corner[3];size_t fresh=0;
                for(int k=0;k<3;k++){corner[k]=m.indices[size_t(at)+k];if(corner[k]>=n)throw std::runtime_error("Invalid character mesh vertex");fresh+=scratch.stamp[corner[k]]!=scratch.generation;}
                // Counts a corner a thin triangle names twice twice: at worst a draw ends two vertices early.
                if(chunk.vertices+scratch.ids.size()+fresh>Vertices)break;
                for(auto id:corner){if(scratch.stamp[id]!=scratch.generation){scratch.stamp[id]=scratch.generation;scratch.ids.push_back(id);}scratch.corners.push_back(id);}
                held++;
            }
            // The vertices in the layout's order, so that a run skins whole blocks.
            for(auto id:scratch.ids){
                const int place=l.sorted[id];
                if(place<0){scratch.scalars.push_back(unsigned(std::lower_bound(l.scalar.begin(),l.scalar.end(),id)-l.scalar.begin()));continue;}
                auto& lanes=scratch.lanes[size_t(place)/SkinLanes];if(!lanes)scratch.blocks.push_back(unsigned(place)/SkinLanes);
                lanes|=uint8_t(1u<<(unsigned(place)%SkinLanes));
            }
            std::sort(scratch.blocks.begin(),scratch.blocks.end());std::sort(scratch.scalars.begin(),scratch.scalars.end());
            bool open=false;
            for(auto block:scratch.blocks){
                const unsigned group=l.blockGroup[block];
                if(!open||chunk.runs.back().group!=group||chunk.runs.back().first+chunk.runs.back().count!=block||block%PageBlocks==0){chunk.runs.push_back({group,block,0,unsigned(chunk.masks.size()),chunk.vertices,segment.offset});open=true;}
                chunk.runs.back().count++;auto& lanes=scratch.lanes[block];chunk.masks.push_back(lanes);
                for(unsigned rest=lanes;rest;rest&=rest-1)scratch.local[size_t(l.order[size_t(block)*SkinLanes+std::countr_zero(rest)])]=static_cast<unsigned short>(chunk.vertices++);
                lanes=0;
            }
            if(!scratch.scalars.empty()){
                chunk.runs.push_back({StreamRun::Scalars,unsigned(chunk.scalars.size()),unsigned(scratch.scalars.size()),0,chunk.vertices,segment.offset});
                for(auto k:scratch.scalars){chunk.scalars.push_back(k);scratch.local[l.scalar[k]]=static_cast<unsigned short>(chunk.vertices++);}
            }
            for(auto id:scratch.corners)chunk.indices.push_back(scratch.local[id]);
            if(at<end)close();   // full
        }
    }
    close();
    return out;
}
MMDHL_AVX2_TARGET void streamVertices(const SkinSource& s,const StreamChunk& chunk,size_t firstRun,size_t lastRun,float* out){
    static_assert(StreamStride==9*sizeof(float)&&offsetof(DrawVertex,tx)==StreamStride);
    const auto& l=*s.stream;const auto fallback=broadcast(s.fallbackNormal);const auto white=_mm256_castsi256_ps(_mm256_set1_epi32(-1));
    if(firstRun>=lastRun)return;
    float* at=out+size_t(chunk.runs[firstRun].vertex)*9;
    for(size_t r=firstRun;r<lastRun;r++){
        const auto& run=chunk.runs[r];
        if(run.group==StreamRun::Scalars){
            for(unsigned k=run.first;k<run.first+run.count;k++,at+=9){
                DrawVertex v=s.scalar[chunk.scalars[k]];
                if(run.offset!=0){v.x=v.x+v.nx*run.offset;v.y=v.y+v.ny*run.offset;v.z=v.z+v.nz*run.offset;}
                std::memcpy(at,&v,StreamStride);
            }
            continue;
        }
        const auto& g=l.groups[run.group];const GroupSkin skin(s,g);const auto offset=_mm256_set1_ps(run.offset);
        const uint8_t* masks=&chunk.masks[run.mask];const float* from=l.data+g.data+size_t(run.first-g.first)*skin.stride;
        for(unsigned i=0;i<run.count;i++,from+=skin.stride){
            // Groups are short: the next ones are fetched while this one is computed.
            _mm_prefetch(reinterpret_cast<const char*>(from)+1536,_MM_HINT_T0);
            const size_t block=size_t(run.first)+i;const float* moved=s.positions?s.positions->find(block):nullptr;const float* slid=s.uvs?s.uvs->find(block):nullptr;
            auto p=skin.template operator()<true>(from,loadPacket(moved?moved:from));
            const auto n=unitNormal(skin.template operator()<false>(from,loadPacket(from+24)),fallback);
            if(run.offset!=0)p={_mm256_add_ps(p.x,_mm256_mul_ps(n.x,offset)),_mm256_add_ps(p.y,_mm256_mul_ps(n.y,offset)),_mm256_add_ps(p.z,_mm256_mul_ps(n.z,offset))};
            const float* uv=slid?slid:from+skin.stride-16;
            const auto front=transposeRows(p.x,p.y,p.z,n.x),back=transposeRows(n.y,n.z,white,_mm256_loadu_ps(uv));
            if(masks[i]==255)for(unsigned lane=0;lane<SkinLanes;lane++,at+=9){
                _mm_storeu_ps(at,front.row[lane]);_mm_storeu_ps(at+4,back.row[lane]);at[8]=uv[8+lane];
            }else for(unsigned rest=masks[i];rest;rest&=rest-1,at+=9){
                const int lane=std::countr_zero(rest);
                _mm_storeu_ps(at,front.row[lane]);_mm_storeu_ps(at+4,back.row[lane]);at[8]=uv[8+lane];
            }
        }
    }
}
StreamChange changedRuns(const Snapshot& s,const StreamLayout& l,const StreamChunk& chunk,uint64_t uploaded){
    const StreamChange all{0,chunk.runs.size(),0,chunk.vertices};
    if(uploaded<s.allChanged)return all;
    auto moved=[&](int bone){return bone<0||size_t(bone)>=s.boneChanged.size()||s.boneChanged[size_t(bone)]>uploaded;};
    size_t bones=0;for(auto b:chunk.bones)bones+=moved(int(b));
    if(bones&&bones==chunk.bones.size())return all;
    if(!bones&&s.pagesChanged<=uploaded&&s.scalarsChanged<=uploaded)return {};
    auto changed=[&](const StreamRun& run){
        if(run.group==StreamRun::Scalars)return bones||s.scalarsChanged>uploaded;   // few, and on several bones each
        const size_t page=run.first/PageBlocks;if(page>=s.pageChanged.size()||s.pageChanged[page]>uploaded)return true;
        const auto& g=l.groups[run.group];for(int i=0;i<g.influences;i++)if(moved(g.bones[size_t(i)]))return true;
        return false;
    };
    size_t first=0,last=chunk.runs.size();
    while(first<last&&!changed(chunk.runs[first]))first++;
    if(first==last)return {};
    while(!changed(chunk.runs[last-1]))last--;
    const unsigned from=chunk.runs[first].vertex,to=last<chunk.runs.size()?chunk.runs[last].vertex:chunk.vertices;
    // Nearly all of a buffer is written whole: the renderer then takes it over without a look at what it held.
    return (to-from)>chunk.vertices-chunk.vertices/4?all:StreamChange{first,last,from,to-from};
}
void streamBeneath(const SkinSource& s,const StreamChunk& chunk,float depth,const std::function<std::span<const uint32_t>(unsigned)>& fellows,
                   const std::function<std::array<float,2>(unsigned)>& uv,float* out){
    const auto ids=streamedVertices(*s.stream,chunk);
    std::vector<unsigned> asked=ids;std::vector<std::pair<size_t,size_t>> shared(ids.size());
    for(size_t k=0;k<ids.size();k++){
        const auto all=fellows?fellows(ids[k]):std::span<const uint32_t>{};shared[k]={asked.size(),0};
        for(auto i:all)if(size_t(i)<s.stream->sorted.size()){asked.push_back(i);shared[k].second++;}
    }
    std::vector<DrawVertex> made(asked.size());skinSome(s,asked,made.data());
    for(size_t k=0;k<ids.size();k++,out+=9){
        DrawVertex v=made[k];btVector3 way(v.nx,v.ny,v.nz);
        if(shared[k].second){btVector3 sum(0,0,0);for(size_t i=0;i<shared[k].second;i++){const auto& f=made[shared[k].first+i];sum+=btVector3(f.nx,f.ny,f.nz);}if(sum.length2()>.09f)way=sum.normalized();}
        v.x+=way.x()*-depth;v.y+=way.y()*-depth;v.z+=way.z()*-depth;
        if(uv){const auto at=uv(ids[k]);v.u=at[0];v.v=at[1];}
        std::memcpy(out,&v,StreamStride);
    }
}
std::vector<unsigned> streamedVertices(const StreamLayout& l,const StreamChunk& chunk){
    std::vector<unsigned> out;
    for(const auto& run:chunk.runs)for(unsigned i=0;i<run.count;i++){
        if(run.group==StreamRun::Scalars){out.push_back(l.scalar[chunk.scalars[run.first+i]]);continue;}
        for(unsigned rest=chunk.masks[run.mask+i];rest;rest&=rest-1)out.push_back(unsigned(l.order[size_t(run.first+i)*SkinLanes+std::countr_zero(rest)]));
    }
    return out;
}
}
