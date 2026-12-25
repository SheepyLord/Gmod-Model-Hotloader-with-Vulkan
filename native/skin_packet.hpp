#pragma once
#include <immintrin.h>
#ifdef _MSC_VER
#define MMDHL_AVX2_TARGET
#else
#define MMDHL_AVX2_TARGET __attribute__((target("avx2,fma")))
#endif
namespace mmd {
// Eight vertices with the same bones, skinned at once with AVX2 and FMA3 (avx2FmaAvailable). A character's vertices are made
// in two places: all of them for a snapshot (model.cpp) and a draw's own where they are uploaded (skin_stream.cpp). The order
// of the multiplies, FMAs and influences decides the last bit of a coordinate, so both take it from here.
bool avx2FmaAvailable();
constexpr unsigned SkinLanes=8;
struct SkinPacket {__m256 x,y,z;};
// Transform a packet of positions or directions at a time. Keeping positions,
// normals and tangents live together in the influence loop exceeded AVX2's
// register file. The order of the multiplies, FMAs and influences is unchanged.
template<bool position>
static MMDHL_AVX2_TARGET inline __m256 weightedRow(__m256 sum,__m256 weight,const float* row,const SkinPacket& v){
    const auto z=_mm256_broadcast_ss(row+2);
    __m256 last;
    if constexpr(position)last=_mm256_fmadd_ps(z,v.z,_mm256_broadcast_ss(row+3));
    else last=_mm256_mul_ps(z,v.z);
    const auto yz=_mm256_fmadd_ps(_mm256_broadcast_ss(row+1),v.y,last);
    return _mm256_fmadd_ps(weight,_mm256_fmadd_ps(_mm256_broadcast_ss(row),v.x,yz),sum);
}
template<bool position>
static MMDHL_AVX2_TARGET inline SkinPacket skinPacket(const float* const* matrices,const float* const* weights,
                                                     int influences,unsigned offset,const SkinPacket& v){
    SkinPacket result{_mm256_setzero_ps(),_mm256_setzero_ps(),_mm256_setzero_ps()};
    for(int i=0;i<influences;++i){
        const float* row=matrices[i];const auto weight=_mm256_loadu_ps(weights[i]+offset);
        result.x=weightedRow<position>(result.x,weight,row,v);
        result.y=weightedRow<position>(result.y,weight,row+4,v);
        result.z=weightedRow<position>(result.z,weight,row+8,v);
    }
    return result;
}
// A skinned normal at unit length; one without a length takes `fallback` (the MMD up axis in Source space).
static MMDHL_AVX2_TARGET inline SkinPacket unitNormal(const SkinPacket& q,const SkinPacket& fallback){
    const __m256 tiny=_mm256_set1_ps(1e-12f),one=_mm256_set1_ps(1.f);
    const auto length=_mm256_fmadd_ps(q.x,q.x,_mm256_fmadd_ps(q.y,q.y,_mm256_mul_ps(q.z,q.z)));
    const auto valid=_mm256_cmp_ps(length,tiny,_CMP_GT_OQ);
    const auto inverse=_mm256_div_ps(one,_mm256_sqrt_ps(_mm256_max_ps(length,tiny)));
    return {_mm256_blendv_ps(fallback.x,_mm256_mul_ps(q.x,inverse),valid),_mm256_blendv_ps(fallback.y,_mm256_mul_ps(q.y,inverse),valid),
            _mm256_blendv_ps(fallback.z,_mm256_mul_ps(q.z,inverse),valid)};
}
// Turn four component vectors into eight per-vertex rows. Each AVX shuffle
// operates in two halves, so the first holds vertices 0 and 4, then 1 and 5.
struct VertexRows {__m128 row[SkinLanes];};
static MMDHL_AVX2_TARGET inline VertexRows transposeRows(__m256 a,__m256 b,__m256 c,__m256 d){
    const auto ab0=_mm256_unpacklo_ps(a,b),ab1=_mm256_unpackhi_ps(a,b);
    const auto cd0=_mm256_unpacklo_ps(c,d),cd1=_mm256_unpackhi_ps(c,d);
    const auto r04=_mm256_shuffle_ps(ab0,cd0,_MM_SHUFFLE(1,0,1,0));
    const auto r15=_mm256_shuffle_ps(ab0,cd0,_MM_SHUFFLE(3,2,3,2));
    const auto r26=_mm256_shuffle_ps(ab1,cd1,_MM_SHUFFLE(1,0,1,0));
    const auto r37=_mm256_shuffle_ps(ab1,cd1,_MM_SHUFFLE(3,2,3,2));
    return {{_mm256_castps256_ps128(r04),_mm256_castps256_ps128(r15),_mm256_castps256_ps128(r26),_mm256_castps256_ps128(r37),
             _mm256_extractf128_ps(r04,1),_mm256_extractf128_ps(r15,1),_mm256_extractf128_ps(r26,1),_mm256_extractf128_ps(r37,1)}};
}
}
