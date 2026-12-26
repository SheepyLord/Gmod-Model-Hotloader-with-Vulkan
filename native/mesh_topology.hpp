#pragma once
#include "runtime.hpp"
#include <algorithm>
#include <limits>
#include <stdexcept>
namespace mmd {
struct DrawChunk {std::vector<unsigned> vertices;std::vector<unsigned short> indices;std::vector<unsigned> triangles;};
// The stamp is the last upload to *this* slot in the three-buffer ring.
inline bool spanNeedsUpload(uint64_t uploaded,const Snapshot& snapshot,const std::vector<unsigned>& bones){
    if(uploaded<snapshot.allChanged)return true;
    for(auto b:bones)if(b>=snapshot.boneChanged.size()||snapshot.boneChanged[b]>uploaded)return true;
    return false;
}
// Each index is already a validated offset into the model. Map it directly to
// this chunk's local index, retaining exactly the order of first use. An entry
// from a previous chunk is only a hint: its local index must name the original
// vertex in *this* chunk. That avoids clearing a whole model's table for each
// small accessory, or allocating a hash node for every distinct vertex.
struct PartTopologyScratch {
    std::vector<unsigned short> localVertex;
    std::vector<unsigned> localBone;

    // The renderer limits a chunk to 18,000 live or 54,000 frozen indices.
    // Only Source needs the model triangle numbers for later masked draws.
    template<class Keep>
    DrawChunk build(const Model& model,unsigned first,unsigned count,bool reverse,bool triangleIds,Keep keep){
        if(first%3||count%3||count>54000||first>model.indices.size()||count>model.indices.size()-first)
            throw std::runtime_error("Invalid character mesh range");
        if(localVertex.size()<model.vertices.size())localVertex.resize(model.vertices.size());
        DrawChunk chunk;
        for(unsigned at=first;at<first+count;at+=3){
            const unsigned triangle=at/3;
            if(!keep(triangle))continue;
            if(chunk.indices.empty()){
                chunk.indices.reserve(count);
                if(triangleIds)chunk.triangles.reserve(count/3);
            }
            if(triangleIds)chunk.triangles.push_back(triangle);
            for(unsigned j=0;j<3;++j){
                const unsigned id=model.indices[at+(reverse?2-j:j)];
                if(id>=model.vertices.size())throw std::runtime_error("Invalid character mesh vertex");
                auto& local=localVertex[id];
                if(local>=chunk.vertices.size()||chunk.vertices[local]!=id){
                    local=static_cast<unsigned short>(chunk.vertices.size());
                    chunk.vertices.push_back(id);
                }
                chunk.indices.push_back(local);
            }
        }
        // These lists can live for a whole session. A damage pass, for example,
        // may keep just one triangle out of thousands.
        chunk.vertices.shrink_to_fit();
        if(chunk.indices.size()<count){
            chunk.indices.shrink_to_fit();
            chunk.triangles.shrink_to_fit();
        }
        return chunk;
    }

    // Only first occurrences need sorting. A sleeve can have thousands of
    // weights pointing to the same few bones.
    std::vector<unsigned> spanBones(const Model& model,std::span<const unsigned> vertices){
        if(localBone.size()<model.bones.size())localBone.resize(model.bones.size());
        std::vector<unsigned> bones;
        for(auto id:vertices)for(int b:model.vertices.at(id).bones)if(b>=0){
            if(unsigned(b)>=model.bones.size())throw std::runtime_error("Invalid character mesh bone");
            auto& local=localBone[unsigned(b)];
            if(local>=bones.size()||bones[local]!=unsigned(b)){
                local=unsigned(bones.size());
                bones.push_back(unsigned(b));
            }
        }
        std::sort(bones.begin(),bones.end());
        return bones;
    }
};
struct DrawRange {unsigned chunk,first,count;};
struct BatchedTopology {
    std::vector<DrawChunk> chunks;
    std::vector<std::vector<DrawRange>> parts;
};
// Keep material ranges and triangle order exactly, while sharing vertex buffers
// between materials. Limits are below both the SDK vertex and 16-bit index bounds.
inline BatchedTopology batchTopology(const Model& model,std::span<const uint8_t> triangleMask={}) {
    BatchedTopology out;out.parts.resize(model.materials.size());
    std::unordered_map<unsigned,unsigned short> remap;
    for(size_t part=0;part<model.materials.size();part++){
        auto& m=model.materials[part];
        for(unsigned first=m.first;first<m.first+m.count;first+=3){
            if(!triangleMask.empty()&&!triangleMask[first/3])continue;
            if(out.chunks.empty()||out.chunks.back().vertices.size()+3>32760||out.chunks.back().indices.size()+3>60000){out.chunks.emplace_back();remap.clear();}
            auto& chunk=out.chunks.back();auto& ranges=out.parts[part];unsigned ci=unsigned(out.chunks.size()-1);
            chunk.triangles.push_back(first/3);
            if(ranges.empty()||ranges.back().chunk!=ci)ranges.push_back({ci,unsigned(chunk.indices.size()),0});
            for(unsigned k=0;k<3;k++){
                auto index=model.indices[first+k];auto [entry,added]=remap.emplace(index,static_cast<unsigned short>(chunk.vertices.size()));
                if(added)chunk.vertices.push_back(index);chunk.indices.push_back(entry->second);
            }
            ranges.back().count+=3;
        }
    }
    return out;
}
// The index ranges of [first,first+count) one masked draw keeps: triangles both masks keep
// (an empty mask keeps all), the overlap guard's owners and the draw's soft-alpha subset.
// ids maps the range's triangles to model triangles (empty: implicitFirst onward). Returns
// how many of the subset's triangles the owner mask dropped (lit by another copy).
template<class Range> unsigned keptRanges(std::vector<Range>& out,unsigned first,unsigned count,std::span<const unsigned> ids,unsigned implicitFirst,
                                          std::span<const uint8_t> owner,std::span<const uint8_t> subset,
                                          std::span<const uint8_t> cut={},unsigned partFirst=0){
    out.clear();unsigned dropped=0;int start=-1;
    for(unsigned at=first;at<first+count;at+=3){
        unsigned triangle=ids.empty()?implicitFirst+at/3:ids[at/3];
        const bool replaced=triangle>=partFirst&&triangle-partFirst<cut.size()&&cut[triangle-partFirst];
        bool wanted=!replaced&&(subset.empty()||subset[triangle]!=0),keep=wanted&&(owner.empty()||owner[triangle]!=0);
        if(keep&&start<0)start=int(at);
        if(!keep){if(wanted)dropped++;if(start>=0){out.emplace_back(start,int(at)-start);start=-1;}}
    }
    if(start>=0)out.emplace_back(start,int(first+count)-start);
    return dropped;
}
}
