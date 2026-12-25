// Under RTX Remix a character's vertices are skinned where they are uploaded (native/skin_stream.hpp) instead of all of them
// into its snapshot. Both ways must give the same bytes: every vertex of every draw, and the bounds.
// Usage: mmdhl_skin_stream_tests <model.pmx>... [--poses N] [--times N]
#include "runtime.hpp"
#include "secondary.hpp"
#include "skin_stream.hpp"
#include "skin_packet.hpp"
#include "vertex_upload.hpp"
#include "mesh_topology.hpp"
#include "cutout.hpp"
#include "jobs.hpp"
#include "life.hpp"
#include "rig.hpp"
#include <algorithm>
#include <chrono>
#include <cstring>
#include <iostream>
#include <map>
#include "wide_main.hpp"
using namespace mmd;
namespace {
using Clock=std::chrono::steady_clock;
double since(Clock::time_point t){return std::chrono::duration<double,std::milli>(Clock::now()-t).count();}
struct Random {uint32_t seed=1;float operator()(){seed=seed*1664525u+1013904223u;return float(seed>>8)/float(1u<<24);}unsigned below(unsigned n){return unsigned((*this)()*float(n))%n;}};
struct Aligned {
    std::vector<float> held;float* data=nullptr;
    explicit Aligned(size_t bytes):held(bytes/4+32,-7.f){data=reinterpret_cast<float*>((reinterpret_cast<uintptr_t>(held.data())+63)&~uintptr_t(63));}
};
bool drawn(const Model& m,const StreamSegment& segment,size_t triangle){
    if(segment.holes!=StreamSegment::Any&&(m.solidTriangles[triangle]!=0)!=(segment.holes==StreamSegment::Never))return false;
    if(!segment.own.empty()&&segment.own[triangle-segment.first/3]!=segment.wanted)return false;
    for(auto* mask:segment.masks)if(mask&&!mask[triangle])return false;return true;}
// Model::looks on a model of eight parts with one triangle each: which parts have one number, and that no weights part them.
int looksChecks(){
    int checks=0;auto check=[&](bool ok,const char* what){if(!ok)throw std::runtime_error(std::string("the numbers of the parts' looks: ")+what);++checks;};
    std::vector<unsigned char> b;auto raw=[&](const void* p,size_t n){auto* q=static_cast<const unsigned char*>(p);b.insert(b.end(),q,q+n);};
    auto word=[&](int v){raw(&v,4);};auto bytes=[&](std::initializer_list<int> v){for(int x:v)b.push_back(uint8_t(x));};auto real=[&](std::initializer_list<float> v){for(float x:v)raw(&x,4);};
    auto text=[&](const char* t){word(int(std::strlen(t)));raw(t,std::strlen(t));};
    raw("PMX ",4);real({2.f});bytes({8,1,0,4,4,4,4,4,4});for(int k=0;k<4;k++)text("looks");
    word(3);for(int k=0;k<3;k++){real({float(k==1),float(k==2),0, 0,0,-1, 0,0});bytes({0});word(0);real({1});}
    word(24);for(int k=0;k<24;k++)word(k%3);
    word(0);word(8);for(int k=0;k<8;k++){text("part");text("");real({k==7?.2f:.3f,.55f,.8f,1, .1f,.1f,.1f, 8, .15f,.15f,.15f});bytes({31});real({0,0,0,1, .4f});word(-1);word(-1);bytes({0,1,0});text("");word(3);}
    word(1);text("root");text("");real({0,0,0});word(-1);word(0);bytes({0x1e,0});real({0,1,0});
    // One entry of a material morph: the part (-1: every one), what it does (0 multiplies, 1 adds), opacity, size of the outline.
    struct Entry {int part,adds;float opacity,edge;};const std::vector<std::vector<Entry>> morphs{
        {{0,0,0,1},{1,0,0,1}},                  // hides 0 and 1
        {{2,0,0,1},{-1,1,.25f,0},{3,0,0,1}},    // 2 before every part changes, 3 after it
        {{4,0,1,3}},{{6,1,0,.5f}},              // an outline alone
        {{5,1,-.5f,0},{4,1,-.5f,0},{6,1,-.5f,0}}};
    word(int(morphs.size()));for(const auto& morph:morphs){text("morph");text("");bytes({1,8});word(int(morph.size()));for(const auto& e:morph){const float same=e.adds?0.f:1.f;word(e.part);bytes({e.adds});real({same,same,same,e.opacity});for(int k=0;k<11;k++)real({same});real({e.edge});for(int k=0;k<12;k++)real({same});}}
    word(0);word(0);word(0);
    auto model=parse(b);const auto& looks=model->looks;check(looks.size()==8,"one for each part");
    check(looks[0]==looks[1]&&looks[4]==looks[5]&&looks[5]==looks[6],"parts that always change together have two");
    for(auto [x,y]:{std::pair{0,2},{0,3},{0,4},{2,3},{2,4},{3,4},{7,0},{7,2},{7,3},{7,4}})check(looks[size_t(x)]!=looks[size_t(y)],"parts that can come to differ have one");
    World host;auto& p=host.get(host.create(model,{{"frozen",true}}));Random random;bool apart=false;check(p.morphWeights.size()==morphs.size(),"a morph is missing");
    for(int k=0;k<200;k++){for(auto& w:p.morphWeights)w=random()<.3f?0.f:random();p.poseDirty=true;p.publish(float(k)*.02f);const auto& now=p.snapshot->materials;check(now.size()==8,"a part is missing");
        for(size_t x=0;x<8;x++)for(size_t y=0;y<x;y++)if(looks[x]==looks[y])check(now[x].diffuse==now[y].diffuse&&now[x].alpha==now[y].alpha,"weights part two with one");apart|=now[2].alpha!=now[3].alpha;}
    check(apart,"the entry for every part between two others makes no difference");return checks;
}
// neverCut on small textures with a few holes, against every texel that filtering reads at many places of the triangle.
int neverCutChecks(){
    Random random;random.seed=77;int checks=0,solid=0;auto check=[&](bool ok,const char* name){if(!ok)throw std::runtime_error(name);++checks;};
    for(int round=0;round<400;round++){
        const int w=1+int(random.below(150)),h=1+int(random.below(60));std::vector<unsigned char> rgba(size_t(w)*size_t(h)*4,255);
        for(unsigned holes=round%4?random.below(1+unsigned(w*h)/40):0;holes;holes--)rgba[size_t(random.below(unsigned(w*h)))*4+3]=127;
        const AlphaPassMask mask(rgba.data(),w,h);
        for(int k=0;k<40;k++){
            const float reach=k%3?.15f:2.f,u=random()*3-1,v=random()*3-1;std::array<float,2> p[3];for(auto& q:p)q={u+(random()-.5f)*reach,v+(random()-.5f)*reach};if(k%11==0)p[2]=p[1];
            uint64_t work=0;const bool whole=neverCut(mask,p[0],p[1],p[2],work);solid+=whole;
            if(round%4==0){check(whole,"a texture without a hole may cut a triangle");continue;}
            if(!whole)continue;
            for(int s=0;s<=24;s++)for(int t=0;s+t<=24;t++){const float a=s/24.f,b=t/24.f,x=(p[0][0]*(1-a-b)+p[1][0]*a+p[2][0]*b)*w-.5f,y=(p[0][1]*(1-a-b)+p[1][1]*a+p[2][1]*b)*h-.5f;
                for(int d=0;d<4;d++){const long long i=(long long)std::floor(x)+(d&1),j=(long long)std::floor(y)+(d>>1);const size_t at=size_t(((j%h)+h)%h)*size_t(w)+size_t(((i%w)+w)%w);
                    if(rgba[at*4+3]<128)throw std::runtime_error("a triangle said to have no hole reads one");}}
            ++checks;
        }
        const float bad=INFINITY;uint64_t work=0;check(!neverCut(mask,{bad,0},{0,1},{1,0},work)&&!neverCut(mask,{3e30f,0},{0,1},{1,0},work),"a texture coordinate that is no number has no hole");
        // One hole anywhere stops a triangle that covers the whole texture.
        rgba[size_t(random.below(unsigned(w*h)))*4+3]=0;check(!neverCut(AlphaPassMask(rgba.data(),w,h),{0,0},{2,0},{0,2},work),"a hole was missed");
    }
    {std::vector<unsigned char> rgba(64*64*4,255);const AlphaPassMask mask(rgba.data(),64,64);uint64_t work=CutWorkLimit-10;check(!neverCut(mask,{0,0},{0,1e6f},{1,0},work)&&work<=CutWorkLimit+1,"the work has no limit");}
    check(solid>400,"hardly a triangle was found without a hole");
    // The smaller levels, against the plain rule that makes them, and a triangle without a hole at any of them.
    solid=0;int apart=0;
    for(int round=0;round<90;round++){
        const int w=round%5==0?1+int(random.below(90)):8<<random.below(7),h=round%5==0?1+int(random.below(90)):8<<random.below(7);std::vector<unsigned char> rgba(size_t(w)*size_t(h)*4,255);
        for(unsigned spot=random.below(4);spot;spot--){const int x=int(random.below(unsigned(w))),y=int(random.below(unsigned(h))),r=int(random.below(9));for(int j=-r;j<=r;j++)for(int i=-r;i<=r;i++)if(x+i>=0&&x+i<w&&y+j>=0&&y+j<h)rgba[(size_t(y+j)*size_t(w)+size_t(x+i))*4+3]=uint8_t(random.below(200));}
        const AlphaPassMask mask(rgba.data(),w,h);const AlphaLevels levels(mask,rgba.data());
        std::vector<std::vector<unsigned char>> plain(1);std::vector<std::array<int,2>> sizes{{w,h}};for(size_t k=3;k<rgba.size();k+=4)plain[0].push_back(rgba[k]);
        while(std::max(sizes.back()[0],sizes.back()[1])>8){const auto [pw,ph]=sizes.back();const int nw=std::max(1,pw/2),nh=std::max(1,ph/2);std::vector<unsigned char> next;
            for(int y=0;y<nh;y++)for(int x=0;x<nw;x++){unsigned sum=0;for(int yy=0;yy<2;yy++)for(int xx=0;xx<2;xx++)sum+=plain.back()[size_t(std::min(ph-1,y*2+yy))*size_t(pw)+size_t(std::min(pw-1,x*2+xx))];next.push_back(uint8_t(sum/4));}
            plain.push_back(std::move(next));sizes.push_back({nw,nh});}
        check(levels.smaller.size()+1==plain.size(),"a level is missing");
        for(size_t l=1;l<plain.size();l++){const auto& level=levels.smaller[l-1];bool same=level.width==sizes[l][0]&&level.height==sizes[l][1];for(size_t k=0;same&&k<plain[l].size();k++)same=((level.bits[k>>6]>>(k&63))&1)==(plain[l][k]>=128);check(same,"a smaller level differs");}
        // All levels in one mask: a texel passes when every lookup from inside it does at every level, a square when its texels do.
        const bool powers=(w&(w-1))==0&&(h&(h-1))==0;check(powers==(levels.every!=nullptr),"the mask of all levels is there for the wrong sizes");
        if(powers){bool same=true;std::vector<uint8_t> want(size_t(w)*size_t(h));
            for(int y=0;y<h;y++)for(int x=0;x<w;x++){bool all=plain[0][size_t(y)*size_t(w)+size_t(x)]>=128;
                for(size_t l=1;all&&l<plain.size();l++){const auto [lw,lh]=sizes[l];auto reads=[](int at,int full,int size,int out[2]){const int s=full/size;out[0]=out[1]=at/s;if(s>1)out[1]=(at/s+(at%s*2>=s?1:-1)+size)%size;};
                    int xs[2],ys[2];reads(x,w,lw,xs);reads(y,h,lh,ys);for(int i:xs)for(int j:ys)all&=plain[l][size_t(j)*size_t(lw)+size_t(i)]>=128;}
                want[size_t(y)*size_t(w)+size_t(x)]=all;same&=all==levels.every->at(x,y);}
            check(same,"the mask of all levels differs from the levels");check((w>=8&&h>=8)==(levels.squares!=nullptr),"the squares are missing");
            if(levels.squares)for(int y=0;y<h/8;y++)for(int x=0;x<w/8;x++){bool all=true;for(int k=0;k<64;k++)all&=want[size_t(y*8+k/8)*size_t(w)+size_t(x*8+k%8)]!=0;same&=all==levels.squares->at(x,y);}
            check(same,"a square differs from its texels");}
        for(int k=0;k<60;k++){
            const float reach=k%3?.1f:.5f,u=random()*2-.5f,v=random()*2-.5f;std::array<float,2> p[3];for(auto& q:p)q={u+(random()-.5f)*reach,v+(random()-.5f)*reach};uint64_t work=0;
            {uint64_t once=0;bool each=neverCut(mask,p[0],p[1],p[2],once);for(const auto& level:levels.smaller)each=each&&neverCut(level,p[0],p[1],p[2],once);apart+=each;}
            if(!neverCut(levels,p[0],p[1],p[2],work))continue;
            solid++;
            for(size_t l=0;l<plain.size();l++)for(int s=0;s<=12;s++)for(int t=0;s+t<=12;t++){const float a=s/12.f,b=t/12.f;const auto [lw,lh]=sizes[l];const float x=(p[0][0]*(1-a-b)+p[1][0]*a+p[2][0]*b)*lw-.5f,y=(p[0][1]*(1-a-b)+p[1][1]*a+p[2][1]*b)*lh-.5f;
                for(int d=0;d<4;d++){const long long i=(long long)std::floor(x)+(d&1),j=(long long)std::floor(y)+(d>>1);if(plain[l][size_t(((j%lh)+lh)%lh)*size_t(lw)+size_t(((i%lw)+lw)%lw)]<128)throw std::runtime_error("a triangle said to have no hole reads one at a smaller level");}}
            ++checks;
        }
    }
    check(solid>200,"hardly a triangle was found without a hole at every level");check(solid*10>apart*8,"the mask of all levels finds many fewer than each level by itself");return checks;
}
// The draws of these segments against the vertices of the eager snapshot, triangle by triangle.
size_t compare(const Model& m,const Snapshot& eager,const Snapshot& streamed,std::span<const StreamSegment> segments,unsigned limit,StreamScratch& scratch,const std::string& name){
    const auto& source=*streamed.source;const auto chunks=streamTopology(m,*source.stream,segments,limit,scratch);
    size_t chunk=0,corner=0,vertices=0;std::vector<std::unique_ptr<Aligned>> buffers;
    auto fail=[&](const char* what){throw std::runtime_error(name+": "+what);};
    for(const auto& c:chunks){
        if(c.indices.empty()||c.indices.size()>size_t(limit)*3||c.vertices>65535)fail("a draw breaks its limits");
        // In two parts, the later one first: threads may share a draw.
        buffers.push_back(std::make_unique<Aligned>(size_t(c.vertices)*StreamStride));const size_t half=c.runs.size()/2;streamVertices(source,c,half,c.runs.size(),buffers.back()->data);streamVertices(source,c,0,half,buffers.back()->data);
        if(buffers.back()->data[size_t(c.vertices)*9]!=-7.f)fail("a draw writes past its vertices");
        const auto ids=streamedVertices(*source.stream,c);if(ids.size()!=c.vertices)fail("a draw's vertex list has another length");
        for(auto i:c.indices)if(i>=c.vertices)fail("an index leaves its draw");
        for(auto b:c.bones)if(b>m.bones.size())fail("a draw names no bone");
        vertices+=c.vertices;
    }
    for(const auto& segment:segments)for(unsigned at=segment.first;at<segment.first+segment.count;at++){
        if(!drawn(m,segment,at/3)){at+=2;continue;}
        if(chunk<chunks.size()&&corner==chunks[chunk].indices.size()){chunk++;corner=0;}
        if(chunk>=chunks.size())fail("a triangle is missing");
        DrawVertex want=eager.vertices[m.indices[at]];
        if(segment.offset!=0){want.x=want.x+want.nx*segment.offset;want.y=want.y+want.ny*segment.offset;want.z=want.z+want.nz*segment.offset;}
        if(std::memcmp(&want,buffers[chunk]->data+size_t(chunks[chunk].indices[corner])*9,StreamStride))fail("a vertex differs");
        corner++;
    }
    if(!chunks.empty()&&(chunk!=chunks.size()-1||corner!=chunks[chunk].indices.size()))fail("a draw has more triangles than its parts");
    return vertices;
}
// The renderer's three buffers for each draw: only what has moved since a buffer was last written is written into it
// (changedRuns), and after any sequence of poses, expressions and textures each holds what one written whole would hold.
int ringChecks(const std::shared_ptr<Model>& model,const std::string& label){
    const auto& m=*model;int checks=0;auto check=[&](bool ok,const std::string& what){if(!ok)throw std::runtime_error(label+": "+what);++checks;};
    World host;host.streamedSkinning=true;auto& p=host.get(host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}}));p.secondary.reset();
    Random random;random.seed=unsigned(m.vertices.size())*3+1;std::vector<size_t> vertexMorphs,uvMorphs;
    for(size_t i=0;i<m.morphs.size();i++){if(!m.vertexOffsets[i].empty())vertexMorphs.push_back(i);if(!m.uvOffsets[i].empty())uvMorphs.push_back(i);}
    std::vector<StreamSegment> every;for(const auto& part:m.materials)every.push_back({part.first,part.count,0.f,{}});
    StreamScratch scratch;std::vector<StreamChunk> chunks=streamTopology(m,*m.streamLayout(),every,50000,scratch);
    for(auto& small:streamTopology(m,*m.streamLayout(),every,700,scratch))chunks.push_back(std::move(small));
    for(const auto& chunk:chunks)for(const auto& run:chunk.runs)if(run.group!=StreamRun::Scalars&&run.first/PageBlocks!=(run.first+run.count-1)/PageBlocks)throw std::runtime_error(label+": a run lies in two pages");
    struct Slot {std::vector<std::unique_ptr<Aligned>> buffers;std::vector<uint64_t> uploaded;};std::array<Slot,3> ring;
    auto write=[&](const Snapshot& s){
        auto& slot=ring[s.sequence%3];size_t written=0;
        for(size_t i=0;i<chunks.size();i++){
            const auto& chunk=chunks[i];StreamChange change;
            if(slot.buffers.size()<=i){slot.buffers.push_back(std::make_unique<Aligned>(size_t(chunk.vertices)*StreamStride));slot.uploaded.push_back(0);change={0,chunk.runs.size(),0,chunk.vertices};}
            else if(slot.uploaded[i]<s.sequence)change=changedRuns(s,*s.source->stream,chunk,slot.uploaded[i]);
            if(!change)continue;
            // Nothing outside what the change names is touched: a game's lock ends there.
            const Aligned before(size_t(chunk.vertices)*StreamStride);std::memcpy(before.data,slot.buffers[i]->data,size_t(chunk.vertices)*StreamStride);
            streamVertices(*s.source,chunk,change.first,change.last,slot.buffers[i]->data);
            const size_t from=size_t(change.vertex)*9,to=size_t(change.vertex+change.vertices)*9,end=size_t(chunk.vertices)*9;
            if(std::memcmp(before.data,slot.buffers[i]->data,from*4)||std::memcmp(before.data+to,slot.buffers[i]->data+to,(end-to)*4))throw std::runtime_error(label+": a partial upload writes outside its range");
            slot.uploaded[i]=s.sequence;written+=change.vertices;
        }
        return written;
    };
    auto holds=[&](const Snapshot& s,const char* what){
        const auto& slot=ring[s.sequence%3];bool same=true;
        for(size_t i=0;same&&i<chunks.size();i++){const Aligned whole(size_t(chunks[i].vertices)*StreamStride);streamVertices(*s.source,chunks[i],whole.data);same=!std::memcmp(whole.data,slot.buffers[i]->data,size_t(chunks[i].vertices)*StreamStride);}
        check(same,what);
    };
    auto turn=[&](size_t b,float much){btVector3 axis(random()*2-1,random()*2-1,random()*2-1);if(axis.length2()<1e-6f)axis={0,1,0};p.skin[b]=btTransform(btQuaternion(axis.normalized(),(random()*2-1)*much),btVector3(random()-.5f,random()-.5f,random()-.5f));};
    for(int pose=0;pose<90;pose++){
        const int kind=pose<6?0:int(random.below(9));
        if(kind==0)for(size_t b=0;b<p.skin.size();b++)turn(b,.6f);                         // every bone
        else if(kind==1)turn(random.below(unsigned(p.skin.size())),.3f);                    // one
        else if(kind<=4&&!vertexMorphs.empty()){p.morphWeights[vertexMorphs[random.below(unsigned(vertexMorphs.size()))]]=random()<.35f?0.f:random();}
        else if(kind==5&&!uvMorphs.empty())p.morphWeights[uvMorphs[random.below(unsigned(uvMorphs.size()))]]=random()<.35f?0.f:random();
        else if(kind==6)for(auto& w:p.morphWeights)w=0;                                     // the face at rest again
        else if(kind==7){p.requireCpuVertices();p.poseDirty=true;}                          // somebody reads the vertices
        // kind 8: nothing at all
        const auto before=p.snapshot?p.snapshot->sequence:0;p.poseDirty=true;p.publish(float(pose)*.01f);const auto& s=*p.snapshot;
        if(kind==7)check(s.source!=nullptr,"a character does not stream after a reader");
        if(s.sequence==before){check(kind!=0,"a pose in which every bone moved made no snapshot");continue;}
        write(s);holds(s,"a buffer written in part differs from one written whole");
    }
    // One expression that moves while the body rests: only the draws it touches are written, and of these only what lies
    // between its first and its last run. Draws of parts with one picture, as the renderer has them.
    std::map<std::string,std::vector<StreamSegment>> pictures;for(size_t k=0;k<m.materials.size();k++)pictures[m.materials[k].base+(m.materials[k].alpha<1?"?":"")].push_back(every[k]);
    chunks.clear();for(auto& [picture,segments]:pictures)for(auto& one:streamTopology(m,*m.streamLayout(),segments,50000,scratch))chunks.push_back(std::move(one));
    for(auto& slot:ring)slot=Slot{};size_t all=0;for(const auto& chunk:chunks)all+=chunk.vertices;
    auto show=[&]{p.poseDirty=true;p.publish(9);const size_t written=write(*p.snapshot);holds(*p.snapshot,"a buffer written for an expression differs from one written whole");return written;};
    auto settle=[&]{for(int k=0;k<4;k++){p.skin[0].setOrigin(p.skin[0].getOrigin()+btVector3(.25f,0,0));show();}for(auto& w:p.morphWeights)w=0;for(int k=0;k<4;k++){p.skin[0].setOrigin(p.skin[0].getOrigin()+btVector3(.25f,0,0));show();}};
    for(const char* name:{"\xe3\x81\xbe\xe3\x81\xb0\xe3\x81\x9f\xe3\x81\x8d" /* a blink */,"\xe3\x81\x82" /* the mouth's a */}){
        const auto it=std::find(m.morphNames.begin(),m.morphNames.end(),name);if(it==m.morphNames.end()||m.vertexOffsets[size_t(it-m.morphNames.begin())].empty())continue;
        settle();size_t written=0;constexpr int Steps=9;for(int k=1;k<=Steps;k++){p.morphWeights[size_t(it-m.morphNames.begin())]=float(k)/Steps;written+=show();}
        std::cout<<"  "<<(name[2]=='\xbe'?"a blink":"a mouth that opens")<<" writes "<<double(written)*100/double(all*Steps)<<" % of the "<<all<<" vertices of "<<chunks.size()<<" draws ("<<written/Steps*StreamStride/1024<<" KB a frame)\n";
        check(written<all*Steps,"an expression alone writes everything");
    }
    // The same with a life over it (life.hpp): its turns, its weights, its breath in the chest's matrices, while an animation
    // moves her or she lies still, somebody else changes her face, and the life goes and another comes.
    std::vector<btTransform> rest;if(p.sourceRig)for(auto& b:p.sourceRig->bones)rest.push_back(b.rest);
    auto live=[&](uint32_t seed){try{p.life=std::make_unique<life::InstanceLife>(p,seed);}catch(const std::exception&){p.life.reset();}};
    live(5);if(!p.life)return checks;
    for(auto& slot:ring)slot=Slot{};double time=20;uint64_t frame=1000;for(auto& w:p.morphWeights)w=0;
    for(int k=0;k<320;k++){
        if(p.life&&random()<.12f)p.life->setMood(life::Mood(random.below(life::MoodCount)),random());
        if(p.life&&random()<.08f){const btVector3 d(random()-.5f,random()-.5f,0);p.life->happen(life::Event(random.below(unsigned(life::Event::Count))),random(),&d,int(random.below(60))-1,int(random.below(256)));}
        if(!vertexMorphs.empty()&&random()<.06f)p.morphWeights[vertexMorphs[random.below(unsigned(vertexMorphs.size()))]]=random()<.35f?0.f:random();
        if(k==150&&p.life)p.life->leave();if(k==200){p.life.reset();p.poseDirty=true;}if(k==210)live(6);
        auto pose=rest;if(k%80<45){const btTransform moved(btQuaternion(btVector3(0,0,1),float(k)*.02f),btVector3(float(k)*.3f,0,0));for(auto& b:pose)b=moved*b;}
        time+=k%80<60?1/60.:.2;p.submitPresentationPose(pose,time,++frame);const bool lived=p.life&&p.life->step(p,life::shared());p.evaluate(true);if(lived)p.updateFace();
        const auto before=p.snapshot->sequence;p.publish(float(time));const auto& s=*p.snapshot;if(s.sequence==before||!s.source)continue;
        write(s);holds(s,"with a life over it a buffer written in part differs from one written whole");
    }
    p.life.reset();
    return checks;
}
}
int wmain(int argc,wchar_t** argv){try{
 std::vector<std::wstring> files;int poses=24,times=0;
 for(int i=1;i<argc;i++){std::wstring a=argv[i];if(a==L"--poses"&&i+1<argc)poses=std::stoi(argv[++i]);else if(a==L"--times"&&i+1<argc)times=std::stoi(argv[++i]);else files.push_back(a);}
 if(files.empty())throw std::runtime_error("Usage: mmdhl_skin_stream_tests <model.pmx>... [--poses N] [--times N]");
 int checks=0;auto check=[&](bool ok,const std::string& name){if(!ok)throw std::runtime_error(name);++checks;};
 checks+=neverCutChecks()+looksChecks();
 if(!avx2FmaAvailable()){std::cout<<"SKIP this processor has no AVX2 and FMA3: characters keep their eager snapshots\n";return 0;}
 for(const auto& file:files){
  auto model=parse(readFile(file));const auto& m=*model;const size_t n=m.vertices.size(),triangles=m.indices.size()/3;const std::string label=utf8(fs::path(file).filename().wstring());
  model->solidTriangles.resize(triangles);for(size_t t=0;t<triangles;t++)model->solidTriangles[t]=t%7<3||t%50>30;   // any will do
  const auto stream=m.streamLayout();const auto& layout=*stream;
  // The layout: every vertex once, a part's own together, whole blocks but for a group's last.
  {std::vector<unsigned> at(n,0);size_t partial=0;bool ordered=true;
   for(size_t k=0;k<layout.order.size();k++)if(layout.order[k]>=0)at[size_t(layout.order[k])]++;
   for(auto i:layout.scalar)at[i]++;
   check(std::all_of(at.begin(),at.end(),[](unsigned c){return c==1;}),label+": a vertex is not in the layout exactly once");
   for(size_t b=0;b<stream->blockLanes.size();b++){partial+=stream->blockLanes[b]<SkinLanes;for(unsigned lane=0;lane<SkinLanes;lane++)ordered&=(layout.order[b*SkinLanes+lane]>=0)==(lane<stream->blockLanes[b]);}
   check(ordered,label+": a block's vertices do not come first");
   // Either form can be made of the other, and both hold the same.
   check(!m.skin,label+": a session that streams keeps the other layout too");const auto again=m.skinLayout();auto fresh=parse(readFile(file));const auto first=fresh->skinLayout();const auto second=fresh->streamLayout();
   bool same=again->order==first->order&&again->sorted==first->sorted&&again->scalar==first->scalar&&again->chunks==first->chunks&&again->groups.size()==first->groups.size()&&again->identityBone==first->identityBone;
   for(auto part:{&Model::SkinLayout::px,&Model::SkinLayout::py,&Model::SkinLayout::pz,&Model::SkinLayout::nx,&Model::SkinLayout::ny,&Model::SkinLayout::nz,&Model::SkinLayout::tx,&Model::SkinLayout::ty,&Model::SkinLayout::tz,&Model::SkinLayout::w0,&Model::SkinLayout::w1,&Model::SkinLayout::w2,&Model::SkinLayout::w3})same&=(*again).*part==(*first).*part;
   check(same,label+": the layout made of the packed one differs");
   check(second->order==layout.order&&second->storage.size()==layout.storage.size()&&!std::memcmp(second->data,layout.data,(layout.storage.size()-16)*4),label+": the packed layout depends on what it is made of");
   std::cout<<label<<": "<<n<<" vertices, "<<triangles<<" triangles, "<<m.materials.size()<<" parts, "<<layout.groups.size()<<" groups, "<<stream->blockLanes.size()<<" blocks ("<<partial<<" not full), "<<layout.scalar.size()<<" SDEF/QDEF\n";}
  World eagerHost,streamHost;streamHost.streamedSkinning=true;
  const Json options={{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}};
  auto& e=eagerHost.get(eagerHost.create(model,options));auto& s=streamHost.get(streamHost.create(model,options));e.secondary.reset();s.secondary.reset();
  Random random;random.seed=unsigned(n)+7;std::vector<size_t> vertexMorphs,uvMorphs,materialMorphs;
  for(size_t i=0;i<m.morphs.size();i++){if(!m.vertexOffsets[i].empty())vertexMorphs.push_back(i);if(!m.uvOffsets[i].empty())uvMorphs.push_back(i);if(nanoemModelMorphGetType(m.morphs[i])==NANOEM_MODEL_MORPH_TYPE_MATERIAL)materialMorphs.push_back(i);}
  std::vector<uint8_t> half(triangles),third(triangles);for(size_t t=0;t<triangles;t++){half[t]=t%2==0;third[t]=random()<.3f;}
  std::vector<uint8_t> apart(m.materials.size(),0),common;   // the parts something has changed, and those that share a draw with all that look alike
  StreamScratch scratch;std::deque<std::shared_ptr<const Snapshot>> queued;size_t compared=0,evaluated=0,shown=0;
  for(int pose=0;pose<poses;pose++){
   const int kind=pose%8;const float now=float(pose)*.021f;
   // 0-1 every bone; 2 a few; 3 none; 4 a vertex morph changes; 5 a UV morph changes; 6 far from the origin, turned; 7 bones scaled.
   if(kind<=1||kind>=4){for(size_t b=0;b<s.skin.size();b++){btVector3 axis(random()*2-1,random()*2-1,random()*2-1);if(axis.length2()<1e-6f)axis={0,1,0};
     s.skin[b]=btTransform(btQuaternion(axis.normalized(),(random()*2-1)*.6f),btVector3(random()*2-1,random()*2-1,random()*2-1));}}
   else if(kind==2)for(size_t b=0;b<s.skin.size();b+=17)s.skin[b].setOrigin(btVector3(now,random(),0));
   if(kind==4)for(int k=0;k<3&&!vertexMorphs.empty();k++)s.morphWeights[vertexMorphs[random.below(unsigned(vertexMorphs.size()))]]=random()<.3f?0.f:random()*2-.5f;
   if(kind==5&&!uvMorphs.empty())s.morphWeights[uvMorphs[random.below(unsigned(uvMorphs.size()))]]=random()<.3f?0.f:random();
   if(kind==5&&!materialMorphs.empty())s.morphWeights[materialMorphs[random.below(unsigned(materialMorphs.size()))]]=random()<.5f?0.f:1.f;
   s.placement=kind==6?btTransform(btQuaternion(btVector3(0,0,1),random()*6),btVector3(300*random(),-300*random(),40*random())):btTransform::getIdentity();
   if(kind==7){s.manualScale.assign(m.bones.size(),btVector3(1,1,1));s.manualScale[random.below(unsigned(m.bones.size()))]=btVector3(1.5f,1.5f,1.5f);}else s.manualScale.clear();
   s.global=s.skin;e.skin=s.skin;e.global=s.global;e.morphWeights=s.morphWeights;e.placement=s.placement;e.manualScale=s.manualScale;
   e.poseDirty=s.poseDirty=true;e.publish(now);s.publish(now);
   const auto& a=*e.snapshot;const auto& b=*s.snapshot;const auto at=label+", pose "+std::to_string(pose);
   check(b.source&&b.vertices.empty()&&!a.source&&a.vertices.size()==n,at+": a snapshot was made the wrong way");
   if(n)check(!std::memcmp(&a.minimum,&b.minimum,12)&&!std::memcmp(&a.maximum,&b.maximum,12),at+": the bounds differ");
   evaluated+=s.streaming->bounds.evaluated;
   bool looks=a.materials.size()==b.materials.size();for(size_t i=0;looks&&i<a.materials.size();i++)looks=a.materials[i].diffuse==b.materials[i].diffuse&&a.materials[i].alpha==b.materials[i].alpha;
   check(looks,at+": the materials differ");
   // A part an expression has changed stays apart. None ever joins the draws the others share, and each leaves them once at most.
   {std::vector<uint8_t> now(m.materials.size(),0);bool right=!b.apart||b.apart->size()==apart.size(),joined=false;
    for(size_t i=0;right&&i<apart.size();i++){apart[i]|=a.materials[i].alpha!=m.materials[i].alpha||a.materials[i].diffuse!=m.materials[i].diffuse;right=apart[i]==(b.apart?(*b.apart)[i]:0);now[i]=a.materials[i].alpha>.0001f&&!apart[i];joined|=!common.empty()&&now[i]&&!common[i];}
    check(right,at+": the parts that changed are not kept apart");check(!joined,at+": a part joins a draw that was there");common=std::move(now);}
   // Parts with one number (Model::looks) never come to differ, whatever the expressions do.
   check(m.looks.size()==a.materials.size(),at+": a part has no number");
   {std::map<unsigned,size_t> first;bool alike=true;for(size_t i=0;i<m.looks.size();i++){const auto [it,added]=first.try_emplace(m.looks[i],i);const auto &x=a.materials[it->second],&y=a.materials[i];alike&=added||(x.diffuse==y.diffuse&&x.alpha==y.alpha);}check(alike,at+": an expression parts two materials with one number");}
   std::vector<DrawVertex> all;skinEverything(*b.source,m,all);bool same=all.size()==n;for(size_t i=0;same&&i<n;i++)same=!std::memcmp(&all[i],&a.vertices[i],StreamStride);
   check(same,at+": a vertex differs when all are made");
   for(size_t i=0;i<n;i+=97){const auto uv=skinnedUv(*b.source,unsigned(i));check(uv[0]==a.vertices[i].u&&uv[1]==a.vertices[i].v,at+": a UV differs");}
   {std::vector<unsigned> asked;for(int k=0;k<200;k++)asked.push_back(random()<.5f&&k?std::min(unsigned(n-1),asked.back()+1):random.below(unsigned(n)));
    std::vector<DrawVertex> got(asked.size());skinSome(*b.source,asked,got.data());bool right=true;for(size_t k=0;k<asked.size();k++)right&=!std::memcmp(&got[k],&all[asked[k]],StreamStride);check(right,at+": a vertex differs when some are made");}
   // A part with holes: its whole triangles, the torn ones, and what lies beneath some of these.
   for(size_t p=size_t(pose)%5;p<m.materials.size();p+=5){
    const auto& part=m.materials[p];if(!part.count)continue;std::vector<uint8_t> torn(part.count/3),under(part.count/3);
    for(size_t t=0;t<torn.size();t++){torn[t]=random()<.2f;under[t]=torn[t]?uint8_t(random.below(3)):uint8_t(0);}
    size_t kept=0;for(uint8_t wanted=0;wanted<2;wanted++){StreamSegment one{part.first,part.count,.25f,{}};one.own=torn;one.wanted=wanted;compared+=compare(m,a,b,{&one,1},50000,scratch,at+", part "+std::to_string(p)+", torn");for(const auto& chunk:streamTopology(m,layout,{&one,1},50000,scratch))kept+=chunk.indices.size();}
    check(kept==part.count,at+": the whole and the torn triangles of a part are not its triangles");
    StreamSegment beneath{part.first,part.count,0.f,{}};beneath.own=under;beneath.wanted=1;
    std::vector<uint32_t> group{0,1,2};auto fellows=[&](unsigned i)->std::span<const uint32_t>{return i%3==0&&n>2?std::span<const uint32_t>(group):std::span<const uint32_t>{};};
    for(const auto& chunk:streamTopology(m,layout,{&beneath,1},50000,scratch)){
     Aligned layer(size_t(chunk.vertices)*StreamStride);streamBeneath(*b.source,chunk,.4f,fellows,[&](unsigned i){return std::array<float,2>{float(i),-1.f};},layer.data);
     const auto ids=streamedVertices(layout,chunk);bool right=true;
     for(size_t k=0;k<ids.size();k++){const auto& v=a.vertices[ids[k]];btVector3 way(v.nx,v.ny,v.nz);if(!fellows(ids[k]).empty()){btVector3 sum(0,0,0);for(auto i:group)sum+=btVector3(a.vertices[i].nx,a.vertices[i].ny,a.vertices[i].nz);if(sum.length2()>.09f)way=sum.normalized();}
      const float want[9]={v.x+way.x()*-.4f,v.y+way.y()*-.4f,v.z+way.z()*-.4f,v.nx,v.ny,v.nz,0,float(ids[k]),-1.f};const float* got=layer.data+k*9;
      for(int q=0;q<9;q++)right&=q==6||want[q]==got[q];}
     check(right,at+": the layer beneath a hole lies elsewhere");}}
   // Draws: each part alone; every part in one; every third with offsets, masks and small draws.
   std::vector<StreamSegment> every,some;
   for(size_t p=0;p<m.materials.size();p++){const auto& part=m.materials[p];const StreamSegment segment{part.first,part.count,0.f,{}};every.push_back(segment);
    if(pose<4){const auto whole=compare(m,a,b,{&segment,1},6000,scratch,at+", part "+std::to_string(p));compared+=whole;checks++;
     // Its triangles with and without a hole, each in a draw: together the part.
     size_t apart=0;for(auto holes:{StreamSegment::Never,StreamSegment::Maybe}){auto half=segment;half.holes=holes;for(const auto& chunk:streamTopology(m,layout,{&half,1},6000,scratch))apart+=chunk.indices.size();compared+=compare(m,a,b,{&half,1},6000,scratch,at+", part "+std::to_string(p)+", split");}
     check(apart==part.count,at+": the two draws of a part are not its triangles");}
    if(p%3==size_t(pose%3))some.push_back({part.first,part.count,p%2?.0625f*float(p%5):0.f,{half.data(),p%4==1?third.data():nullptr,nullptr}});}
   compared+=compare(m,a,b,every,50000,scratch,at+", all parts in one");compared+=compare(m,a,b,every,1000+random.below(9000),scratch,at+", all parts in small draws");
   compared+=compare(m,a,b,some,1+random.below(3000),scratch,at+", some parts with masks and offsets");checks+=3;shown++;
   // Draws queued with older snapshots still see their own pose.
   queued.push_back(s.snapshot);if(queued.size()>3)queued.pop_front();
   if(pose%5==4&&!every.empty()){auto old=queued.front();std::vector<DrawVertex> before;skinEverything(*old->source,m,before);s.publish(now);std::vector<DrawVertex> after;skinEverything(*old->source,m,after);
    check(before.size()==after.size()&&!std::memcmp(before.data(),after.data(),before.size()*sizeof(DrawVertex)),at+": a queued snapshot changed");}
  }
  // The next character of the model starts with the parts apart that the ones before it have shown to change; one that is
  // already there is left alone.
  if(!materialMorphs.empty()){
   auto fresh=parse(readFile(file));World host;host.streamedSkinning=true;auto make=[&]()->Instance&{auto& p=host.get(host.create(fresh,options));p.secondary.reset();p.poseDirty=true;p.publish(1);return p;};
   auto &first=make(),&witness=make();check(!first.snapshot->apart&&!witness.snapshot->apart,label+": a part is kept apart before anything has changed it");
   for(auto k:materialMorphs)first.morphWeights[k]=1;
   first.poseDirty=true;first.publish(2);for(auto k:materialMorphs)first.morphWeights[k]=0;
   first.poseDirty=true;first.publish(3);const auto kept=first.snapshot->apart;size_t count=0;if(kept)for(auto v:*kept)count+=v;
   auto& next=make();check(count?next.snapshot->apart&&*next.snapshot->apart==*kept:!next.snapshot->apart,label+": a new character forgets what changes on its model");
   witness.poseDirty=true;witness.skin[0].setOrigin(btVector3(0,1,0));witness.publish(4);check(!witness.snapshot->apart,label+": one character's expression parts another's draws");
  }
  checks+=ringChecks(model,label);
  // Nothing changed: no new snapshot. A reader that wants every vertex gets them for one snapshot.
  // Whoever reads vertices gets them whatever was there before: no snapshot yet, one that streams, and one with vertices whose
  // pose has moved since (two calls in one frame with an expression between them).
  {World host;host.streamedSkinning=true;auto& p=host.get(host.create(model,options));p.secondary.reset();p.snapshot.reset();p.requireCpuVertices();check(p.snapshot&&!p.snapshot->source&&p.snapshot->vertices.size()==n,label+": the first reader of a new character gets no vertices");
   p.poseDirty=true;p.skin[0].setOrigin(btVector3(0,0,2));p.ensureSnapshot();check(p.snapshot->source&&p.snapshot->vertices.empty(),label+": a new character does not stream");
   for(int k=0;k<3;k++){p.poseDirty=true;p.skin[0].setOrigin(btVector3(0,0,float(3+k)));if(!p.morphWeights.empty())p.morphWeights[0]=.1f*float(k+1);p.requireCpuVertices();check(!p.snapshot->source&&p.snapshot->vertices.size()==n,label+": a reader gets no vertices after the pose has moved");}
   p.poseDirty=true;p.skin[0].setOrigin(btVector3(0,1,0));p.ensureSnapshot();check(p.snapshot->source&&p.snapshot->vertices.empty(),label+": a character does not stream again after a reader");}
  // One who only reads them leaves the character streaming, and gets the pose of the moment.
  {World host;host.streamedSkinning=true;auto& p=host.get(host.create(model,options));p.secondary.reset();p.poseDirty=true;p.skin[0].setOrigin(btVector3(0,0,2));
   const auto first=p.readVertices();const auto held=p.snapshot;check(held->source&&held->vertices.empty()&&first&&first->size()==n,label+": a reader stops a character from streaming");
   check(p.readVertices()==first&&p.snapshot==held,label+": a second reader of one pose gets another copy");
   std::vector<DrawVertex> every;skinEverything(*held->source,m,every);check(!std::memcmp(every.data(),first->data(),n*sizeof(DrawVertex)),label+": a reader gets other vertices than are drawn");
   p.poseDirty=true;p.skin[0].setOrigin(btVector3(0,5,2));const auto second=p.readVertices();check(second!=first&&p.snapshot->source,label+": a reader gets the pose before");
   p.owner->streamedSkinning=false;p.poseDirty=true;const auto third=p.readVertices();check(!p.snapshot->source&&third->data()==p.snapshot->vertices.data(),label+": a reader copies vertices that are there");}
  {s.poseDirty=true;s.publish(9);const auto held=s.snapshot->sequence;s.poseDirty=true;s.publish(9);check(s.snapshot->sequence==held,label+": an unchanged pose makes a new snapshot");
   s.requireCpuVertices();check(!s.snapshot->source&&s.snapshot->vertices.size()==n,label+": a reader gets no vertices");
   bool same=true;e.skin=s.skin;e.poseDirty=true;e.publish(9);for(size_t i=0;same&&i<n;i++)same=!std::memcmp(&s.snapshot->vertices[i],&e.snapshot->vertices[i],StreamStride);check(same,label+": a reader gets other vertices");
   s.poseDirty=true;s.skin[0].setOrigin(btVector3(0,0,1));s.publish(10);check(s.snapshot->source&&s.snapshot->vertices.empty(),label+": the next pose does not stream again");}
  // A loaded character lets go of what nanoem held of its vertices. Its poses, expressions and physics are the same without.
  {auto lean=parse(readFile(file));releaseParsedGeometry(*lean);nanoem_rsize_t left=0;nanoemModelGetAllVertexObjects(lean->source,&left);
   check((left==0)==lean->softBodies.empty(),label+": nanoem's vertices went from a model with soft bodies, or stayed with another");
   World host;auto& p=host.get(host.create(lean,options));p.secondary.reset();p.skin=e.skin;p.global=e.global;p.placement=e.placement;p.manualScale=e.manualScale;
   for(size_t i=0;i<p.morphWeights.size();i++)e.morphWeights[i]=p.morphWeights[i]=i%2?.5f:.25f;
   e.poseDirty=p.poseDirty=true;e.publish(11);p.publish(11);
   check(p.snapshot->vertices.size()==n&&!std::memcmp(p.snapshot->vertices.data(),e.snapshot->vertices.data(),n*sizeof(DrawVertex)),label+": a pose differs without nanoem's vertices");}
  std::cout<<"  "<<compared<<" streamed vertices compared, bounds from "<<evaluated*SkinLanes/std::max<size_t>(1,shown)<<" vertices a pose\n";
  if(times){
   // One thread: what the frame's threads do for a pose in which every bone moves.
   setWorkerCount(1);std::vector<StreamSegment> every;for(const auto& part:m.materials)every.push_back({part.first,part.count,0.f,{}});
   std::vector<std::vector<StreamChunk>> parts;for(const auto& segment:every)parts.push_back(streamTopology(m,*stream,{&segment,1},6000,scratch));const auto merged=streamTopology(m,*stream,every,50000,scratch);
   PartTopologyScratch old;std::vector<DrawChunk> chunks;for(const auto& part:m.materials)for(unsigned first=part.first;first<part.first+part.count;first+=18000)chunks.push_back(old.build(m,first,std::min(18000u,part.first+part.count-first),false,false,[](unsigned){return true;}));
   size_t most=0;for(auto& c:merged)most=std::max(most,size_t(c.vertices));for(auto& c:chunks)most=std::max(most,c.vertices.size());
   std::vector<std::unique_ptr<Aligned>> targets;for(int k=0;k<96;k++)targets.push_back(std::make_unique<Aligned>(most*StreamStride));
   std::vector<double> eagerPose,eagerFill,streamPose,streamParts,streamMerged;size_t next=0;auto target=[&]{return targets[next++%targets.size()]->data;};
   for(int k=0;k<times;k++){const float now=float(k)*.0131f;for(size_t b=0;b<s.skin.size();b++)s.skin[b]=btTransform(btQuaternion(btVector3(3,4,5).normalized(),float(b)*.0006f+now*.1f),btVector3(float(b)*.0001f+now,1.f,-1.f));e.skin=s.skin;
    e.poseDirty=s.poseDirty=true;auto t=Clock::now();e.publish(now);eagerPose.push_back(since(t));
    t=Clock::now();for(const auto& c:chunks){streamFixedVertices(target(),c.vertices,e.snapshot->vertices);_mm_sfence();}eagerFill.push_back(since(t));
    t=Clock::now();s.publish(now);streamPose.push_back(since(t));
    t=Clock::now();for(const auto& part:parts)for(const auto& c:part)streamVertices(*s.snapshot->source,c,target());streamParts.push_back(since(t));
    t=Clock::now();for(const auto& c:merged)streamVertices(*s.snapshot->source,c,target());streamMerged.push_back(since(t));}
   auto middle=[](std::vector<double>& v){std::sort(v.begin(),v.end());return v[v.size()/2];};size_t before=chunks.size(),after=0;for(auto& p:parts)after+=p.size();
   std::cout<<"  ms on one thread, median of "<<times<<": eager pose "<<middle(eagerPose)<<" + copy "<<middle(eagerFill)<<" ("<<before<<" draws); streamed pose "<<middle(streamPose)<<" + skin "<<middle(streamParts)<<" ("<<after<<" draws) or "<<middle(streamMerged)<<" ("<<merged.size()<<" draws)\n";
  }
 }
 shutdownJobs();std::cout<<checks<<" streamed skinning checks passed\n";return 0;
}catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";shutdownJobs();return 1;}}
