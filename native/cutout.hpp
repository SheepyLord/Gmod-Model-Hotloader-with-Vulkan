#pragma once
#include "runtime.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <emmintrin.h>
#include <memory>
#include <span>

namespace mmd {
// Both supported platforms are x86-64. Gather the alpha bytes of sixteen RGBA
// texels with SSE2. Only whole groups are read, even on an unaligned row.
inline __m128i alphaBytes16(const unsigned char* rgba){
 auto load=[](const unsigned char* p){return _mm_srli_epi32(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p)),24);};
 return _mm_packus_epi16(_mm_packs_epi32(load(rgba),load(rgba+16)),_mm_packs_epi32(load(rgba+32),load(rgba+48)));
}
// RTX Remix traces alpha-tested draws as opaque until it has baked their opacity
// micromaps, so its renderer leaves out the triangles the materials' 0.5 alpha
// test removes entirely (renderer.cpp). loadAsset cuts at rest UVs; triangles a
// UV morph moves are cut again at each instance's current UVs. Both use this
// rule, so the two can never disagree.
// One bit per texel: alpha 128 and above passes $alphatestreference .5.
struct AlphaPassMask {
 int width=0,height=0;std::vector<uint64_t> bits;
 AlphaPassMask(int w,int h,uint64_t all):width(w),height(h),bits((size_t(w)*size_t(h)+63)/64,all){}
 // From one byte of alpha a texel.
 AlphaPassMask(std::span<const uint8_t> alpha,int w,int h):width(w),height(h),bits((size_t(w)*size_t(h)+63)/64,0){
  const size_t n=size_t(w)*size_t(h);size_t i=0;
  for(;i+16<=n;i+=16)bits[i>>6]|=uint64_t(_mm_movemask_epi8(_mm_loadu_si128(reinterpret_cast<const __m128i*>(&alpha[i]))))<<(i&63);
  for(;i<n;++i)if(alpha[i]>=128)bits[i>>6]|=uint64_t(1)<<(i&63);
 }
 AlphaPassMask(const unsigned char* rgba,int w,int h):width(w),height(h),bits((size_t(w)*size_t(h)+63)/64,0){
  // The sign bits of the gathered bytes are exactly the alpha >= 128 test.
  const size_t n=size_t(w)*size_t(h);
  size_t i=0;
  for(;i+16<=n;i+=16)bits[i>>6]|=uint64_t(_mm_movemask_epi8(alphaBytes16(rgba+4*i)))<<(i&63);
  for(;i<n;++i)if(rgba[i*4+3]>=128)bits[i>>6]|=uint64_t(1)<<(i&63);
 }
 // UVs wrap. A non-finite UV (out-of-range morph sums) samples nothing.
 bool passes(float u,float v)const{
  if(!std::isfinite(u)||!std::isfinite(v))return false;
  if(!(u>=0&&u<1))u-=std::floor(u);if(!(v>=0&&v<1))v-=std::floor(v);int x=std::min(width-1,int(u*float(width))),y=std::min(height-1,int(v*float(height)));
  size_t i=size_t(y)*size_t(width)+size_t(x);return ((bits[i>>6]>>(i&63))&1)!=0;}
 // One texel of a mask whose sizes are powers of two; the texture repeats.
 bool at(long long x,long long y)const{const size_t i=size_t(y&(height-1))*size_t(width)+size_t(x&(width-1));return ((bits[i>>6]>>(i&63))&1)!=0;}
 // Whether the texels x0 to x1 of a row all pass; the texture repeats. work: words looked at.
 bool rowPasses(long long y,long long x0,long long x1,uint64_t& work)const{
  y=(y%height+height)%height;const size_t start=size_t(y)*size_t(width);
  auto range=[&](size_t from,size_t to){
   for(size_t i=from;i<to;++work){const size_t bit=i&63,n=std::min<size_t>(64-bit,to-i);const uint64_t wanted=(n==64?~uint64_t(0):(uint64_t(1)<<n)-1)<<bit;if((bits[i>>6]&wanted)!=wanted)return false;i+=n;}
   return true;};
  if(x1-x0+1>=width)return range(start,start+size_t(width));
  const long long a=(x0%width+width)%width,b=a+(x1-x0)+1;
  return b<=width?range(start+size_t(a),start+size_t(b)):range(start+size_t(a),start+size_t(width))&&range(start,start+size_t(b-width));}
};
// `work` counts the words looked at over a whole model: past CutWorkLimit every further triangle counts as one the test may
// take something from, so a model with texture coordinates that repeat a texture thousands of times loads no slower. Real
// characters need a few million.
constexpr uint64_t CutWorkLimit=100000000;
using TexelTriangle=std::array<std::array<double,2>,3>;
// Whether every texel passes whose centre lies less than `reach` from the triangle p, given in texels, in both directions.
inline bool texelsPass(const AlphaPassMask& mask,const TexelTriangle& p,double reach,uint64_t& work){
 const auto top=(long long)std::ceil(std::min({p[0][1],p[1][1],p[2][1]})-.5-reach),bottom=(long long)std::floor(std::max({p[0][1],p[1][1],p[2][1]})-.5+reach);
 for(long long y=top;y<=bottom;y++){
  if(++work>CutWorkLimit)return false;
  // How far the triangle reaches to both sides near this row.
  const double upper=double(y)+.5-reach,lower=double(y)+.5+reach;double from=INFINITY,to=-INFINITY;
  for(int e=0;e<3;e++){
   double x0=p[e][0],y0=p[e][1],x1=p[(e+1)%3][0],y1=p[(e+1)%3][1];if(y0>y1){std::swap(x0,x1);std::swap(y0,y1);}
   if(y1<upper||y0>lower)continue;
   auto at=[&](double v){return y1==y0?x0:x0+(x1-x0)*(v-y0)/(y1-y0);};
   const double u=y0<upper?at(upper):x0,v=y1>lower?at(lower):x1;from=std::min({from,u,v});to=std::max({to,u,v});
  }
  if(from<=to&&!mask.rowPasses(y,(long long)std::ceil(from-.5-reach),(long long)std::floor(to-.5+reach),work))return false;
 }
 return true;
}
// The triangle of UVs a, b and c in a mask's texels; false when one is no number or far out.
inline bool inTexels(const AlphaPassMask& mask,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c,TexelTriangle& p){
 const double w=mask.width,h=mask.height;p={{{a[0]*w,a[1]*h},{b[0]*w,b[1]*h},{c[0]*w,c[1]*h}}};
 for(auto& q:p)if(!std::isfinite(q[0])||!std::isfinite(q[1])||std::abs(q[0])>1e9||std::abs(q[1])>1e9)return false;
 return true;
}
// Whether the test takes nothing from a triangle mapped to UVs a, b and c at one size of the texture: every texel passes that a
// filtered lookup anywhere on it can read, which are those less than a texel from it (and a little more, for rounding).
inline bool neverCut(const AlphaPassMask& mask,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c,uint64_t& work){
 TexelTriangle p;return inTexels(mask,a,b,c,p)&&texelsPass(mask,p,1+1/16.,work);
}
// Passing samples of a triangle mapped to UVs a, b and c: its corners, edge
// midpoints and centre. Counting stops at `enough` (1: is anything left?).
inline int cutoutHits(const AlphaPassMask& mask,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c,int enough=7){
 int hits=0;
 for(auto [s,r,q]:{std::array<float,3>{1,0,0},{0,1,0},{0,0,1},{.5f,.5f,0},{0,.5f,.5f},{.5f,0,.5f},{1/3.f,1/3.f,1/3.f}})
  if((hits+=mask.passes(a[0]*s+b[0]*r+c[0]*q,a[1]*s+b[1]*r+c[1]*q))>=enough)break;
 return hits;
}
// The smaller levels of a texture's alpha as prepareSourceMaterials makes them (each texel the mean of four above it, rounded
// down), to the one whose longer side is 8 texels. At a distance the alpha test reads these: beside a cut-out edge a triangle
// can pass everywhere at the finest level and still have a hole in a coarser one.
struct AlphaLevels {
 const AlphaPassMask& finest;std::vector<AlphaPassMask> smaller;
 // All levels in one, for sizes that are powers of two (others have none). A texel of the finest level is set when it passes
 // and, at every smaller level, so does all that a lookup from inside it reads; a square when its 8 x 8 texels are.
 std::unique_ptr<AlphaPassMask> every,squares;double reach=1+1/16.;
 AlphaLevels(const AlphaPassMask& whole,const unsigned char* rgba):finest(whole){
  int w=whole.width,h=whole.height;std::vector<uint8_t> above,here,rows;
  while(std::max(w,h)>8){
   const int nw=std::max(1,w/2),nh=std::max(1,h/2);here.resize(size_t(nw)*size_t(nh));if(above.empty())rows.resize(size_t(w)*2);
   for(int y=0;y<nh;y++){
    const uint8_t* line[2];
    for(int k=0;k<2;k++){
     const size_t from=size_t(std::min(h-1,y*2+k))*size_t(w);
     if(!above.empty()){line[k]=&above[from];continue;}
     uint8_t* row=&rows[size_t(k)*size_t(w)];line[k]=row;int x=0;
     for(;x+16<=w;x+=16)_mm_storeu_si128(reinterpret_cast<__m128i*>(row+x),alphaBytes16(rgba+(from+size_t(x))*4));
     for(;x<w;x++)row[x]=rgba[(from+size_t(x))*4+3];
    }
    uint8_t* out=&here[size_t(y)*size_t(nw)];int x=0;
    const auto even=_mm_set1_epi16(255);
    for(;x+8<=nw&&x*2+16<=w;x+=8){
     const auto a=_mm_loadu_si128(reinterpret_cast<const __m128i*>(line[0]+x*2)),b=_mm_loadu_si128(reinterpret_cast<const __m128i*>(line[1]+x*2));
     const auto sum=_mm_add_epi16(_mm_add_epi16(_mm_and_si128(a,even),_mm_srli_epi16(a,8)),_mm_add_epi16(_mm_and_si128(b,even),_mm_srli_epi16(b,8)));
     _mm_storel_epi64(reinterpret_cast<__m128i*>(out+x),_mm_packus_epi16(_mm_srli_epi16(sum,2),_mm_setzero_si128()));
    }
    for(;x<nw;x++){const int l=std::min(w-1,x*2),r=std::min(w-1,x*2+1);out[x]=uint8_t((line[0][l]+line[0][r]+line[1][l]+line[1][r])/4);}
   }
   smaller.emplace_back(std::span<const uint8_t>(here),nw,nh);above.swap(here);w=nw;h=nh;
  }
  combine();
 }
private:
 // The 32 low bits of x at the even places.
 static uint64_t spread(uint64_t x){
  x&=0xffffffffull;x=(x|x<<16)&0x0000ffff0000ffffull;x=(x|x<<8)&0x00ff00ff00ff00ffull;x=(x|x<<4)&0x0f0f0f0f0f0f0f0full;x=(x|x<<2)&0x3333333333333333ull;return (x|x<<1)&0x5555555555555555ull;}
 void combine(){
  const auto power=[](int v){return v>0&&(v&(v-1))==0;};if(!power(finest.width)||!power(finest.height))return;
  // From the smallest level up: per texel of a level, whether every lookup from inside it passes at all smaller ones. Such a
  // texel is a quarter of one of the next level (a half where that is one texel wide or high), and a lookup from inside reads
  // that one, the one beyond the nearer side in each direction, and the one across the corner.
  const AlphaPassMask* below=nullptr;std::unique_ptr<AlphaPassMask> held;
  for(size_t l=smaller.size();l-->0;){
   const auto& m=smaller[l];const auto& to=l?smaller[l-1]:finest;const bool halfX=to.width>m.width,halfY=to.height>m.height;
   auto here=std::make_unique<AlphaPassMask>(to.width,to.height,uint64_t(0));std::vector<uint64_t> both;
   for(int y=0;y<to.height;y++){
    const int row=halfY?y>>1:y,beside=((halfY?y&1?row+1:row-1:row)+m.height)%m.height;
    if(!halfX||m.width<64){
     for(int x=0;x<to.width;x++){
      const int a=halfX?x>>1:x,b=halfX?x&1?a+1:a-1:a;
      if(m.at(a,row)&&m.at(b,row)&&m.at(a,beside)&&m.at(b,beside)&&(!below||below->at(a,row))){const size_t i=size_t(y)*size_t(to.width)+size_t(x);here->bits[i>>6]|=uint64_t(1)<<(i&63);}
     }
     continue;
    }
    // Rows are whole words from here on.
    const size_t n=size_t(m.width)/64;const uint64_t *p=&m.bits[size_t(row)*n],*q=&m.bits[size_t(beside)*n],*r=below?&below->bits[size_t(row)*n]:nullptr;uint64_t* out=&here->bits[size_t(y)*n*2];
    both.resize(n);for(size_t k=0;k<n;k++)both[k]=p[k]&q[k];
    for(size_t k=0;k<n;k++){
     const uint64_t v=both[k],rest=r?r[k]:~uint64_t(0),even=v&(v<<1|both[(k+n-1)%n]>>63)&rest,odd=v&(v>>1|both[(k+1)%n]<<63)&rest;
     out[k*2]=spread(even)|spread(odd)<<1;out[k*2+1]=spread(even>>32)|spread(odd>>32)<<1;
    }
   }
   held=std::move(here);below=held.get();
  }
  if(!held)held=std::make_unique<AlphaPassMask>(finest.width,finest.height,~uint64_t(0));
  for(size_t k=0;k<held->bits.size();k++)held->bits[k]&=finest.bits[k];
  every=std::move(held);
  // A lookup's place is rounded to a 256th of a texel of the level it reads: at the smallest level that is many of the finest.
  reach=std::max(reach,.5+double(uint64_t(1)<<smaller.size())/512);
  if(finest.width<8||finest.height<8)return;
  squares=std::make_unique<AlphaPassMask>(finest.width/8,finest.height/8,uint64_t(0));
  for(int y=0;y<squares->height;y++)for(int x=0;x<squares->width;x+=8){
   // Eight squares, or all of a narrow texture's.
   const int count=std::min(8,squares->width);uint64_t v=~uint64_t(0);
   for(int row=0;row<8;row++){const size_t i=size_t(y*8+row)*size_t(finest.width)+size_t(x)*8;v&=every->bits[i>>6]>>(i&63);}
   v&=v>>1;v&=v>>2;v&=v>>4;
   for(int k=0;k<count;k++)if(v>>(k*8)&1){const size_t i=size_t(y)*size_t(squares->width)+size_t(x+k);squares->bits[i>>6]|=uint64_t(1)<<(i&63);}
  }
 }
};
// neverCut at every level.
inline bool neverCut(const AlphaLevels& levels,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c,uint64_t& work){
 if(levels.every){
  TexelTriangle p;if(!inTexels(levels.finest,a,b,c,p))return false;
  // Its corners first, where most triangles with a hole show it; then the squares it touches, which hold every texel asked for.
  for(auto& q:p)if(!levels.every->at((long long)std::floor(q[0]),(long long)std::floor(q[1])))return false;
  if(levels.squares){auto s=p;for(auto& q:s){q[0]/=8;q[1]/=8;}if(texelsPass(*levels.squares,s,(3.5+levels.reach)/8,work))return true;}
  return texelsPass(*levels.every,p,levels.reach,work);
 }
 // The smallest first: it takes the least time and refuses the most.
 for(auto level=levels.smaller.rbegin();level!=levels.smaller.rend();++level)if(!neverCut(*level,a,b,c,work))return false;
 return neverCut(levels.finest,a,b,c,work);
}
// Soft alpha: what MMD shows partly see-through, as it blends every material, while
// the 0.5 test draws it opaque or removes it: a sheer ribbon's fill, a tulle skirt
// fading out to its hem, glasses lenses, blush or soft hair tips. A texel is soft when
// it is partly transparent (8 < alpha < 247) and not an antialiased cutout edge, that
// is not within two texels of both a clear (<= 8) and an opaque (>= 247) texel (the
// rule props/material_processing.cpp blends by). rgba: the decoded base texture, UVs wrap.
inline bool softTexel(const unsigned char* rgba,int width,int height,float u,float v){
 if(!std::isfinite(u)||!std::isfinite(v))return false;
 if(!(u>=0&&u<1))u-=std::floor(u);if(!(v>=0&&v<1))v-=std::floor(v);
 int x=std::min(width-1,int(u*float(width))),y=std::min(height-1,int(v*float(height)));
 auto alpha=[&](int px,int py){px=(px%width+width)%width;py=(py%height+height)%height;return rgba[(size_t(py)*size_t(width)+size_t(px))*4+3];};
 auto a=alpha(x,y);if(a<=8||a>=247)return false;
 bool clear=false,opaque=false;
 for(int dy=-2;dy<=2;dy++)for(int dx=-2;dx<=2;dx++){auto n=alpha(x+dx,y+dy);clear|=n<=8;opaque|=n>=247;}
 return !(clear&&opaque);
}
// One bit per soft texel of a texture (softTexel at every texel, in one pass).
struct SoftMask {
 int width=0,height=0;bool any=false;std::vector<uint64_t> bits;
 SoftMask(const unsigned char* rgba,int w,int h):width(w),height(h),bits((size_t(w)*size_t(h)+63)/64,0){
  if(w<=0||h<=0)return;
  // Bit 0 marks clear texels, bit 1 opaque ones and bit 7 the partly transparent
  // centre. Wrap two columns on each side once per row. Only the low two bits
  // spread to neighbouring columns. Keep the five rows needed by the centre.
  const size_t stride=w,rows=h;
  std::vector<uint8_t> scratch(6*stride+4);
  uint8_t* flags=scratch.data()+5*stride+2;
  std::array<uint8_t*,5> band;
  for(size_t r=0;r<band.size();++r)band[r]=scratch.data()+r*stride;
  auto get=[](const uint8_t* p){return _mm_loadu_si128(reinterpret_cast<const __m128i*>(p));};
  auto put=[](uint8_t* p,__m128i v){_mm_storeu_si128(reinterpret_cast<__m128i*>(p),v);};
  auto combine=[](__m128i a,__m128i b,__m128i c,__m128i d){
   return _mm_or_si128(_mm_or_si128(a,b),_mm_or_si128(c,d));
  };
  const auto both=_mm_set1_epi8(3);
  const auto clearLimit=_mm_set1_epi8(8),opaqueLimit=_mm_set1_epi8(static_cast<char>(247));
  const auto partialBit=_mm_set1_epi8(static_cast<char>(128));
  auto scan=[&](size_t y,uint8_t* out){
   const auto* row=rgba+4*y*stride;
   size_t x=0;
   for(;x+16<=stride;x+=16){
    auto alpha=alphaBytes16(row+4*x);
    auto clear=_mm_cmpeq_epi8(_mm_max_epu8(alpha,clearLimit),clearLimit);
    auto opaque=_mm_cmpeq_epi8(_mm_min_epu8(alpha,opaqueLimit),opaqueLimit);
    auto partial=_mm_andnot_si128(_mm_or_si128(clear,opaque),partialBit);
    auto hard=_mm_or_si128(_mm_and_si128(clear,_mm_set1_epi8(1)),_mm_and_si128(opaque,_mm_set1_epi8(2)));
    put(flags+x,_mm_or_si128(partial,hard));
   }
   for(;x<stride;++x){
    const auto a=row[4*x+3];
    flags[x]=uint8_t(a<=8?1:a>=247?2:128);
   }
   flags[-2]=flags[stride==1?0:stride-2];flags[-1]=flags[stride-1];
   flags[stride]=flags[0];flags[stride+1]=flags[stride==1?0:1];
   x=0;
   for(;x+16<=stride;x+=16){
    const auto* p=flags+x;
    auto sides=combine(get(p-2),get(p-1),get(p+1),get(p+2));
    put(out+x,_mm_or_si128(get(p),_mm_and_si128(sides,both)));
   }
   for(;x<stride;++x){
    const auto* p=flags+x;
    out[x]=uint8_t(p[0]|((p[-2]|p[-1]|p[1]|p[2])&3));
   }
  };
  // Start with rows -2, -1, 0 and 1. Adding two heights also wraps a one-row texture.
  for(size_t r=0;r<4;++r)scan((2*rows-2+r)%rows,band[r]);
  for(size_t y=0;y<rows;++y){
   scan((y+2)%rows,band[4]);
   size_t x=0;
   for(;x+16<=stride;x+=16){
    auto centre=get(band[2]+x);
    auto sides=combine(get(band[0]+x),get(band[1]+x),get(band[3]+x),get(band[4]+x));
    // Only a partly transparent centre contributes a bit. Having both kinds
    // of hard texel in the 5x5 neighbourhood cancels that bit.
    auto edge=_mm_cmpeq_epi8(_mm_and_si128(_mm_or_si128(centre,sides),both),both);
    auto soft=uint64_t(_mm_movemask_epi8(_mm_andnot_si128(edge,centre)));
    if(!soft)continue;
    // Rows share words when the width is not a multiple of 64.
    const size_t i=y*stride+x,shift=i&63;
    any=true;
    bits[i>>6]|=soft<<shift;
    if(shift>48)bits[(i>>6)+1]|=soft>>(64-shift);
   }
   for(;x<stride;++x){
    if(!(band[2][x]&128))continue;
    const auto around=band[0][x]|band[1][x]|band[2][x]|band[3][x]|band[4][x];
    const size_t i=y*stride+x;
    if((around&3)!=3){bits[i>>6]|=uint64_t(1)<<(i&63);any=true;}
   }
   std::rotate(band.begin(),band.begin()+1,band.end());
  }
 }
 // Any soft texel in row y (wrapped) from column x0 to x1-1 (wrapped; a span of a whole row or more is the row).
 bool span(long long y,long long x0,long long x1)const{
  if(x1<=x0)return false;y=(y%height+height)%height;
  auto range=[&](size_t from,size_t to){ // bits [from, to)
   for(size_t i=from;i<to;){size_t word=i>>6,bit=i&63,n=std::min<size_t>(64-bit,to-i);
    uint64_t m=(n==64?~uint64_t(0):((uint64_t(1)<<n)-1))<<bit;if(bits[word]&m)return true;i+=n;}
   return false;};
  size_t base=size_t(y)*size_t(width);
  if(x1-x0>=width)return range(base,base+size_t(width));
  long long a=(x0%width+width)%width,b=a+(x1-x0);
  return b<=width?range(base+size_t(a),base+size_t(b)):range(base+size_t(a),base+size_t(width))||range(base,base+size_t(b-width));
 }
};
// Whether a triangle mapped to UVs a, b and c covers a soft texel: any texel whose centre
// lies in it (edges included), scanned row by row. A triangle that maps over many copies
// of its texture covers all of it; one smaller than a texel covers no centre (softSamples
// still finds the texel it falls in).
inline bool softFootprint(const SoftMask& mask,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c){
 if(!mask.any)return false;
 const double w=mask.width,h=mask.height;const double p[3][2]={{a[0]*w,a[1]*h},{b[0]*w,b[1]*h},{c[0]*w,c[1]*h}};
 for(auto& q:p)if(!std::isfinite(q[0])||!std::isfinite(q[1]))return false;
 double top=std::min({p[0][1],p[1][1],p[2][1]}),bottom=std::max({p[0][1],p[1][1],p[2][1]});
 double left=std::min({p[0][0],p[1][0],p[2][0]}),right=std::max({p[0][0],p[1][0],p[2][0]});
 if((right-left)*(bottom-top)>4*w*h||bottom-top>64*h)return true;
 for(long long y=(long long)std::ceil(top-.5),last=(long long)std::floor(bottom-.5);y<=last;y++){
  double centre=double(y)+.5,from=INFINITY,to=-INFINITY;
  for(int e=0;e<3;e++){const double* s=p[e];const double* t=p[(e+1)%3];
   if(centre<std::min(s[1],t[1])||centre>std::max(s[1],t[1]))continue;
   if(s[1]==t[1]){from=std::min({from,s[0],t[0]});to=std::max({to,s[0],t[0]});continue;}
   double x=s[0]+(centre-s[1])*(t[0]-s[0])/(t[1]-s[1]);from=std::min(from,x);to=std::max(to,x);}
  if(from>to)continue;
  long long x0=(long long)std::ceil(from-.5),x1=(long long)std::floor(to-.5)+1;
  if(mask.span(y,x0,x1))return true;
 }
 return false;
}
// Soft samples of a triangle at the seven points cutoutHits uses (its share of soft
// texels, and the texel a triangle smaller than one falls in); visible (optional)
// receives how many of them show anything (alpha above 8).
inline int softSamples(const unsigned char* rgba,int width,int height,const std::array<float,2>& a,const std::array<float,2>& b,const std::array<float,2>& c,int* visible=nullptr){
 int soft=0,shown=0;
 for(auto [s,r,q]:{std::array<float,3>{1,0,0},{0,1,0},{0,0,1},{.5f,.5f,0},{0,.5f,.5f},{.5f,0,.5f},{1/3.f,1/3.f,1/3.f}}){
  float u=a[0]*s+b[0]*r+c[0]*q,v=a[1]*s+b[1]*r+c[1]*q;soft+=softTexel(rgba,width,height,u,v);
  if(visible&&std::isfinite(u)&&std::isfinite(v)){u-=std::floor(u);v-=std::floor(v);
   shown+=rgba[(size_t(std::min(height-1,int(v*float(height))))*size_t(width)+size_t(std::min(width-1,int(u*float(width)))))*4+3]>8;}
 }
 if(visible)*visible=shown;
 return soft;
}
// Material::alphaCoverage of a part with UVs uv(vertex): the area-weighted share
// (rest positions) of passing samples over its triangles that have any, 0 when
// none has, 1 without triangles. Each triangle's hits go to seen(triangle,hits).
template<class UV,class Seen> float partCoverage(const Model& model,const Material& m,const AlphaPassMask& mask,UV&& uv,Seen&& seen){
 double passing=0,total=0;size_t triangles=0;
 for(size_t t=m.first;t+2<size_t(m.first)+m.count&&t+2<model.indices.size();t+=3){
  const auto& a=model.vertices[model.indices[t]];const auto& b=model.vertices[model.indices[t+1]];const auto& d=model.vertices[model.indices[t+2]];
  double weight=std::max(double((b.position-a.position).cross(d.position-a.position).length())*.5,1e-12);int hits=cutoutHits(mask,uv(model.indices[t]),uv(model.indices[t+1]),uv(model.indices[t+2]));triangles++;seen(t/3,hits);
  if(hits){passing+=weight*hits/7;total+=weight;}
 }
 return total>0?float(passing/total):triangles?0.f:1.f;
}
// What RTX Remix draws of one instance at its current UVs. Immutable once made:
// draws queued for Source's render thread hold it.
struct RemixCutout {
 uint64_t revision=0;                       // content identity (the renderer rebuilds index lists on change)
 std::vector<uint8_t> keep;                 // per triangle: Model::cutoutTriangles, UV-morphed ones cut again
 std::vector<unsigned> kept;                // per part: triangles kept
 size_t keptTriangles=0,droppedTriangles=0; // of Model::uvCutoutTriangles
};
// uv(vertex): where the instance's UV morphs put it. Without them (known false)
// the static cut stays (kept counts it): no part is hidden.
template<class UV> RemixCutout cutRemixTriangles(const Model& model,bool known,UV&& at){
 RemixCutout out;out.keep=model.cutoutTriangles;out.kept.assign(model.materials.size(),0);
 const bool cut=out.keep.size()*3==model.indices.size();
 if(cut&&known){size_t part=0;
  for(auto t:model.uvCutoutTriangles){
   while(part<model.materials.size()&&size_t(model.materials[part].first)+model.materials[part].count<=size_t(t)*3)part++;
   if(part>=model.materials.size()||t>=out.keep.size())break;
   const AlphaPassMask* mask=part<model.cutoutMasks.size()?model.cutoutMasks[part].get():nullptr;if(!mask)continue;
   auto uv=[&](unsigned k){return at(model.indices[size_t(t)*3+k]);};
   bool hit=cutoutHits(*mask,uv(0),uv(1),uv(2),1)!=0;out.keep[t]=hit?1:0;(hit?out.keptTriangles:out.droppedTriangles)++;
  }}
 for(size_t p=0;p<model.materials.size();p++){const auto& m=model.materials[p];
  for(size_t k=m.first;k+2<size_t(m.first)+m.count&&k+2<model.indices.size();k+=3)out.kept[p]+=cut?out.keep[k/3]:1;}
 return out;
}
// With a snapshot's vertices; those that do not match the model are no use.
inline RemixCutout cutRemixTriangles(const Model& model,std::span<const DrawVertex> vertices){
 return cutRemixTriangles(model,vertices.size()==model.vertices.size(),[&](unsigned i){return std::array<float,2>{vertices[i].u,vertices[i].v};});
}
// RTX Remix skips a part's own generated material when nothing of it passes the
// alpha test: at rest UVs, or for a part a UV morph moves at the instance's
// current ones (cut: its RemixCutout; a part it does not count is drawn).
inline bool remixPartHidden(const Material& m,const RemixCutout* cut,size_t part){
 if(!m.alphaTexture)return false;
 return m.dynamicCutout?cut&&part<cut->kept.size()&&cut->kept[part]==0:m.alphaCoverage<=0;
}
// ... and blends it instead of alpha testing when its remaining triangles are
// mostly cut away. Decided once per model, as every instance shares the engine
// material: a part a UV morph moves blends only when every style it shows (at
// rest and per texture morph, Material::uvMorphCoverage) is sparse, so one a
// morph makes opaque keeps the test; one that never shows anything keeps it too.
inline bool remixPartBlends(const Material& m){
 if(!m.alphaTexture)return false;
 if(!m.dynamicCutout)return m.alphaCoverage<.5f;
 float densest=std::max(m.alphaCoverage,m.uvMorphCoverage);return densest>0&&densest<.5f;
}
// When prepareDraw recomputes an instance's cut (made: one exists; version: the
// uvVersion it was made at, at render frame madeFrame): at once when the UVs change
// after a quiet spell, and while they keep changing (VMD keys, a slider drag) at
// most every remixCutFrames frames, as a new cut rebuilds the part's index lists
// and buffers on the render thread; the last change is picked up once they settle.
constexpr uint64_t remixCutFrames=4;
// Within each part, its soft triangles after its firm ones, each group in authored order:
// a draw of one subset (Source's firm draw, core and blend) is then one index range per
// chunk instead of one per run (Lily's alpha part alternated about 150 times). The
// per-triangle data built so far follows: indices, the soft and cutout masks, overlap
// candidates and texture-morph cuts (dynamicCutout parts have no soft triangles).
inline void groupSoftTriangles(Model& m){
    const size_t n=m.indices.size()/3;
    if(m.softTriangles.size()!=n)return;
    std::vector<unsigned> order(n);for(unsigned t=0;t<n;t++)order[t]=t;
    bool moved=false;
    for(const auto& material:m.materials){
        if(!material.softTriangles)continue;
        std::stable_partition(order.begin()+material.first/3,order.begin()+(material.first+material.count)/3,[&](unsigned t){return !m.softTriangles[t];});
        moved=true;
    }
    if(!moved)return;
    std::vector<unsigned> where(n),indices(m.indices.size());
    for(unsigned k=0;k<n;k++){where[order[k]]=k;for(size_t c=0;c<3;c++)indices[size_t(k)*3+c]=m.indices[size_t(order[k])*3+c];}
    m.indices.swap(indices);
    auto permute=[&](std::vector<uint8_t>& list){if(list.size()!=n)return;std::vector<uint8_t> out(n);for(size_t k=0;k<n;k++)out[k]=list[order[k]];list.swap(out);};
    permute(m.softTriangles);permute(m.cutoutTriangles);permute(m.solidTriangles);
    for(auto& group:m.lightOverlaps)for(auto& t:group)t.primitive=where[t.primitive];
    for(auto& t:m.uvCutoutTriangles)t=where[t];
    std::sort(m.uvCutoutTriangles.begin(),m.uvCutoutTriangles.end());
}
inline bool remixCutDue(bool made,uint64_t version,uint64_t uvVersion,uint64_t frame,uint64_t madeFrame){
 return !made||(version!=uvVersion&&frame>=madeFrame+remixCutFrames);
}
} // namespace mmd
