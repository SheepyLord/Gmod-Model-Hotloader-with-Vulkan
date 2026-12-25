// How a character is loaded in the game: its textures checked beside each other and their alpha read from the materials
// archive, one model for the client and the server of a hosted game, and the archive read ahead in a known order.
#include "runtime.hpp"
#include "assets.hpp"
#include "cutout.hpp"
#include "import_error.hpp"
#include "pictures.hpp"
#include "rig.hpp"
#include "sharing.hpp"
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <random>
#include <thread>
#include <fstream>
#ifdef _WIN32
#include <windows.h>
#endif
using namespace mmd;
using namespace std::chrono_literals;
static int failed=0;
static void check(bool ok,const char* label){std::cout<<(ok?"PASS ":"FAIL ")<<label<<"\n";failed+=!ok;}
static std::string import(const fs::path& cache,const char* file){return importAsset(fs::absolute(file),cache,Json::object()).at("asset").get<std::string>();}
static bool sameAlpha(const Model& a,const Model& b){
 bool same=a.indices==b.indices&&a.cutoutTriangles==b.cutoutTriangles&&a.uvCutoutTriangles==b.uvCutoutTriangles&&a.softTriangles==b.softTriangles&&a.firmTriangles==b.firmTriangles&&a.solidTriangles==b.solidTriangles&&
  a.cutoutMasks.size()==b.cutoutMasks.size()&&a.materials.size()==b.materials.size()&&a.warnings==b.warnings&&describeAsset(a)==describeAsset(b);
 for(size_t i=0;same&&i<a.cutoutMasks.size();i++)same=!a.cutoutMasks[i]==!b.cutoutMasks[i]&&(!a.cutoutMasks[i]||a.cutoutMasks[i]->bits==b.cutoutMasks[i]->bits);
 for(size_t i=0;same&&i<a.materials.size();i++){const auto& x=a.materials[i];const auto& y=b.materials[i];
  same=x.base==y.base&&x.alphaTexture==y.alphaTexture&&x.translucentTexture==y.translucentTexture&&x.dynamicCutout==y.dynamicCutout&&x.alphaCoverage==y.alphaCoverage&&x.uvMorphCoverage==y.uvMorphCoverage&&x.softTriangles==y.softTriangles&&x.softCoverage==y.softCoverage;}
 return same;
}
template<class F> static std::string failure(F&& f){try{f();}catch(const std::exception& e){return e.what();}return {};}
int main(){
 const auto root=fs::absolute("test-output/loading");fs::remove_all(root);
 try{
  // ---- alpha from the archive ----
  const auto cache=root/"alpha";bool same=true,drawn=false,marks=true;size_t whole=0;std::vector<std::string> ids;
  for(auto name:{"native-cutout-none","native-cutout-ribbon","native-cutout-edge","native-cutout-quarter","native-cutout-sheer","native-cutout-atlas","native-cutout-uvmorph","native-cutout-uvsoft","textured21"}){
   const auto id=import(cache,(std::string("tests/fixtures/")+name+".pmx").c_str());ids.push_back(id);const auto archive=cache/"assets"/id/"materials-v5.gma";
   auto from=loadAsset(cache,id);const auto kept=readFile(archive);fs::remove(archive);auto decoded=loadAsset(cache,id);
   same&=sameAlpha(*from,*decoded);drawn|=!from->softTriangles.empty();check(readFile(archive)==kept,"a missing archive is made again, byte for byte");
   // The triangles the alpha test takes nothing from: exactly those neverCut names, in every part with alpha.
   const PlacedFile file(archive);const auto pictures=archivedPictures(file);std::vector<uint8_t> wanted(from->indices.size()/3,0);
   for(auto& m:from->materials)if(m.alphaTexture&&!m.base.empty()){
    const auto& p=pictures.at(archivedPath(m.base,false));const auto pixels=readPicture(file,p);const AlphaPassMask mask(pixels.get(),p.width,p.height);const AlphaLevels sizes(mask,pixels.get());uint64_t work=0;
    for(size_t t=m.first/3;t<(m.first+m.count)/3;t++){auto uv=[&](size_t k){return from->vertices[from->indices[t*3+k]].uv;};wanted[t]=cutoutHits(mask,uv(0),uv(1),uv(2))==7&&neverCut(sizes,uv(0),uv(1),uv(2),work);whole+=wanted[t];}
   }
   marks&=from->solidTriangles.empty()?std::count(wanted.begin(),wanted.end(),uint8_t(1))==0:from->solidTriangles==wanted;
  }
  check(marks&&whole>0,"the triangles without a hole are marked, and no others");
  check(same&&drawn,"the alpha read from the archive says what the decoded PNG says, for every kind of cutout");
  // The archive decides alone what is looked at there: its pixels are what the game draws.
  {const auto id=ids[0];const auto archive=cache/"assets"/id/"materials-v5.gma";const auto kept=readFile(archive);const auto pictures=archivedPictures(PlacedFile(archive));
   auto model=loadAsset(cache,id);const auto it=pictures.find(archivedPath(model->materials[0].base,false));
   check(it!=pictures.end()&&it->second.end<=kept.size()&&it->second.pixels+uint64_t(it->second.width)*it->second.height*4==it->second.end,"a picture lies at the end of its file in the archive");
   auto vtf=readFile(cache/"textures"/(model->materials[0].base+".vtf"));const auto pixels=readPicture(PlacedFile(archive),it->second);const size_t bytes=size_t(it->second.width)*it->second.height*4;
   check(pixels&&vtf.size()>=bytes&&!std::memcmp(pixels.get(),vtf.data()+vtf.size()-bytes,bytes),"its pixels are those of the Source texture");
   auto other=kept;for(size_t k=3;k<bytes;k+=4)other[size_t(it->second.pixels)+k]=255;writeAtomic(archive,other);
   check(!model->softTriangles.empty()&&loadAsset(cache,id)->softTriangles.empty(),"an archive from elsewhere with other pixels changes what is blended and nothing else");
   // Another size there: a picture that was scaled down is not looked at.
   other=kept;const uint16_t half=uint16_t(it->second.width/2);std::memcpy(other.data()+size_t(it->second.end)-vtf.size()+16,&half,2);writeAtomic(archive,other);
   check(!archivedPictures(PlacedFile(archive)).contains(it->first)&&sameAlpha(*loadAsset(cache,id),*model),"a texture that is not laid out as written falls back to the PNG");
   writeAtomic(archive,kept);
   // Every truncated and a few thousand damaged heads: no picture outside the file, no crash.
   std::mt19937 random(7);bool inside=true;const auto damaged=cache/"damaged.gma";size_t head=std::min<size_t>(kept.size(),4096);
   auto look=[&](const Bytes& b){{std::ofstream out(damaged,std::ios::binary);out.write(reinterpret_cast<const char*>(b.data()),std::streamsize(b.size()));}for(auto& [name,p]:archivedPictures(PlacedFile(damaged)))inside&=p.width>0&&p.height>0&&p.end<=b.size()&&p.pixels<p.end&&p.end-p.pixels==uint64_t(p.width)*p.height*4;};
   for(size_t n=0;n<head;n+=17)look(Bytes(kept.begin(),kept.begin()+std::ptrdiff_t(n)));
   for(int i=0;i<1500;i++){auto b=kept;for(int k=0;k<1+i%4;k++)b[random()%head]=(unsigned char)(i%3?random():255);look(b);}
   check(inside,"a damaged archive names no picture outside itself");
   check(archivedPictures(PlacedFile(cache/"nothing.gma")).empty()&&!readPicture(PlacedFile(cache/"nothing.gma"),it->second),"an archive that is not there");}
  // ---- the checks beside each other keep what they checked ----
  {const auto id=ids[1];auto model=loadAsset(cache,id);const auto png=cache/"textures"/(model->materials[0].base+".png");const auto kept=readFile(png);
   auto bad=kept;bad.back()^=1;writeAtomic(png,bad);check(failure([&]{loadAsset(cache,id);})=="Cached texture checksum mismatch","a changed texture is refused");
   fs::remove(png);bool missing=false;try{loadAsset(cache,id);}catch(const ImportError& e){missing=e.code=="io.missing";}check(missing,"a missing texture is named as missing");writeAtomic(png,kept);
   check(sameAlpha(*loadAsset(cache,id),*model),"with its texture back the model loads again");
   std::atomic_bool stop=true;check(failure([&]{loadAsset(cache,id,&stop);}).find("stopped")!=std::string::npos,"a load ends when its module closes");}
  // ---- side jobs ----
  {std::vector<int> done(500,0);SideJobs jobs(done.size(),[&](size_t i){done[i]++;},3);jobs.finish();check(std::all_of(done.begin(),done.end(),[](int n){return n==1;}),"every job runs once");}
  {std::atomic<int> run=0;const auto why=failure([&]{SideJobs jobs(400,[&](size_t i){run++;if(i==3)throw std::runtime_error("three");std::this_thread::sleep_for(1ms);},2);jobs.finish();});
   check(why=="three"&&run<400,"a failure is thrown and keeps the rest from beginning");}
  {bool transient=false;try{SideJobs jobs(2,[&](size_t i){std::this_thread::sleep_for(20ms);if(i==0)throw std::runtime_error("broken");importFail("io.locked","in use");},1);jobs.finish();}catch(...){transient=transientCheckFailure(std::current_exception());}
   check(transient,"a locked file goes before a broken one: the model is looked at again, not deleted");}
  {std::atomic<int> beside=0;std::atomic<int> refused=0;std::vector<int> done(40,0);
   SideJobs jobs(done.size(),[&](size_t i){const int n=++beside;struct Leave{std::atomic<int>& b;~Leave(){--b;}} leave{beside};std::this_thread::sleep_for(1ms);if(n>1){refused++;importFail("memory","none left");}done[i]++;},3);
   jobs.finish();check(refused>0&&std::all_of(done.begin(),done.end(),[](int n){return n==1;}),"a job refused for want of memory runs again alone");}
  {std::atomic<int> run=0;{SideJobs jobs(1000,[&](size_t){run++;std::this_thread::sleep_for(1ms);},2);}check(run<100,"whoever leaves waits only for the jobs that have begun");}
  // ---- one model for both realms ----
  {const auto id=ids[0];std::shared_ptr<Model> client,server;
   std::thread a([&]{client=sharedAsset(cache,id,true,nullptr,false);}),b([&]{server=sharedAsset(cache,id,false);});a.join();b.join();
   const bool laidOut=client&&(avx2FmaAvailable()?client->stream!=nullptr:client->skin!=nullptr); // as RTX Remix has its vertices made
   check(laidOut&&client.get()==server.get()&&!client->described.empty(),"both realms get one model, laid out for the one that draws");
   check(client.use_count()==1&&server.use_count()==1,"each realm counts only its own holders");
   std::weak_ptr<Model> gone=client;auto* raw=client.get();client.reset();check(gone.expired()&&server->id==id,"one realm lets go, the other keeps it");
   client=sharedAsset(cache,id,true,nullptr,false);check(client.get()==raw,"and gets the same again while the other holds it");
   ModelPool pool;pool[id]=client;client.reset();for(int i=0;i<9;i++){auto m=std::make_shared<Model>();m->vertices.resize(60000);pool["person"+std::to_string(i)]=m;}
   const auto before=pool.size();trimModels(pool);check(pool.size()<before,"what the other realm holds does not keep this one's pool from being trimmed");
   client.reset();server.reset();pool.clear();std::this_thread::sleep_for(50ms);
   auto plain=loadAsset(cache,id);auto shared=sharedAsset(cache,id,false);check(sameAlpha(*plain,*shared)&&shared->described==describeAsset(*plain),"the shared model is the one a load gives");}
  // A realm that closes: who waits leaves at once, who takes over loads for itself, and an error is everybody's own.
  {const auto id=ids[4];std::atomic_bool closing=false;std::atomic<int> loaded=0,stopped=0;
   for(int round=0;round<12;round++){closing=false;
    std::thread a([&]{try{sharedAsset(cache,id,true,&closing,false);loaded++;}catch(const std::exception&){stopped++;}});
    std::shared_ptr<Model> kept;std::thread b([&]{kept=sharedAsset(cache,id,false);});
    if(round%2)std::this_thread::sleep_for(std::chrono::microseconds(round*150));closing=true;a.join();b.join();check(kept&&kept->id==id,"the other realm gets its model whenever this one closes");}
   std::cout<<loaded<<" loaded, "<<stopped<<" stopped\n";
   const auto png=cache/"textures"/(loadAsset(cache,id)->materials[0].base+".png");const auto good=readFile(png);auto bad=good;bad.back()^=1;writeAtomic(png,bad);std::atomic<int> refused=0;
   auto attempt=[&]{refused+=failure([&]{sharedAsset(cache,id,false);}).find("mismatch")!=std::string::npos;};std::thread a(attempt),b(attempt);a.join();b.join();check(refused==2,"a broken character is refused to both");
   writeAtomic(png,good);check(sharedAsset(cache,id,false)!=nullptr,"and loads once it is whole");}
  // ---- sizes without opening ----
  {const auto id=ids[2];const auto model="assets/"+id+"/model.bin";const auto path=cache/"assets"/id/"model.bin";
   auto size=[&](const std::string& name){const auto file=cachedFile(cache,name);return file?int64_t(file->size):int64_t(-1);};const auto length=int64_t(fs::file_size(path));
   check(size(model)==length,"the size of a cached file");
   check(size("assets/"+id+"/nothing.bin")==-1&&size("assets/"+id)==-1&&size("textures/none.png")==-1,"nothing for what is no file");
   {const auto now=std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch()).count();const auto fresh=cache/"textures"/"fresh.png";writeAtomic(fresh,Bytes(5,1));const auto at=cachedFile(cache,"textures/fresh.png");
    check(at&&at->size==5&&std::abs(at->time-now)<=60,"and when it was written");fs::last_write_time(fresh,fs::last_write_time(fresh)-std::chrono::hours(5));check(std::abs(cachedFile(cache,"textures/fresh.png")->time-at->time+5*3600)<=1,"to the second");}
   bool refused=true;for(auto name:{"","../secret.txt","assets/../../secret.txt","/etc/passwd","c:/windows/win.ini","assets\\x","ASSETS/x","assets/x\ny"})refused&=!failure([&]{cachedFile(cache,name);}).empty();
   check(refused,"no path out of the cache");
#ifdef _WIN32
   // Held by somebody who shares nothing, it cannot be opened, and its size is known all the same.
   auto held=CreateFileW(ioPath(path).c_str(),GENERIC_READ,0,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
   check(held!=INVALID_HANDLE_VALUE&&!std::ifstream(ioPath(path),std::ios::binary)&&size(model)==length,"the file is not opened for it");
   if(held!=INVALID_HANDLE_VALUE)CloseHandle(held);
#endif
  }
  // ---- pictures in strips ----
  {const auto archive=cache/"strips.gma";std::map<std::string,GmaEntry> files;std::mt19937 random(11);std::vector<std::pair<std::string,Bytes>> made;
   // Archives as prepareSourceMaterials writes them, with random pixels in every level.
   for(auto [w,h]:{std::pair{1,1},{2,2},{4,1},{1,64},{16,16},{64,256},{1024,512},{2048,2048},{4096,64}}){
    std::vector<std::pair<int,int>> levels{{w,h}};while(levels.back().first>1||levels.back().second>1)levels.push_back({std::max(1,levels.back().first/2),std::max(1,levels.back().second/2)});
    size_t size=80;for(auto [x,y]:levels)size+=size_t(x)*y*4;
    Bytes vtf(size,0);auto put=[&]<class T>(size_t at,T value){std::memcpy(vtf.data()+at,&value,sizeof(T));};
    std::memcpy(vtf.data(),"VTF",3);put(4,uint32_t(7));put(8,uint32_t(2));put(12,uint32_t(80));put(16,uint16_t(w));put(18,uint16_t(h));put(20,uint32_t(w==16?0x2000:0));put(24,uint16_t(1));put(52,uint32_t(0));put(57,int32_t(-1));put(63,uint16_t(1));vtf[56]=uint8_t(levels.size());
    for(size_t k=80;k<size;k++)vtf[k]=(unsigned char)random();
    char name[64];std::snprintf(name,sizeof name,"materials/mmd/t/%016x.vtf",unsigned(made.size()));files[name].data=vtf;made.push_back({name,vtf});}
   writeGma(archive,files,"strips");
   const auto pictures=archivedPictures(PlacedFile(archive));check(pictures.size()==made.size()&&pictures.at(made[4].first).flags==0x2000&&pictures.at(made[5].first).flags==0,"every picture is found, with its flags");
   for(bool opaque:{false,true}){
    std::vector<PictureStrips::Wanted> wanted;std::vector<Bytes> whole;for(auto& [name,vtf]:made){wanted.push_back({pictures.at(name),opaque});whole.push_back(Bytes(vtf.size()-80,0xcd));}
    bool good=true,ordered=true;size_t count=0,last=0;{PictureStrips strips(archive,wanted,3);const auto until=std::chrono::steady_clock::now()+20s;
     while(!strips.over()&&std::chrono::steady_clock::now()<until){auto strip=strips.take();if(!strip){std::this_thread::sleep_for(200us);continue;}
      count++;ordered&=strip->picture>=last;last=strip->picture;good&=strip->good;const auto& at=wanted[strip->picture].at;auto& out=whole[strip->picture];
      size_t begin=size_t(at.end-at.pixels);begin=out.size()-begin;
      for(size_t k=0;k<strip->levels.size();k++){const auto& level=strip->levels[k];if(k)begin-=size_t(level.width)*size_t(std::max(1,at.height>>k))*4;
       std::memcpy(out.data()+begin+size_t(level.top)*size_t(level.width)*4,strip->bytes.get()+level.at,size_t(level.width)*size_t(level.rows)*4);}
      strips.giveBack(std::move(*strip));}
     good&=strips.over()&&count==strips.strips();}
    bool same=true;for(size_t i=0;i<made.size();i++){const auto* from=made[i].second.data()+80;for(size_t k=0;k+3<whole[i].size();k+=4)same&=whole[i][k]==from[k+2]&&whole[i][k+1]==from[k+1]&&whole[i][k+2]==from[k]&&whole[i][k+3]==(opaque?0:from[k+3]);}
    check(good&&ordered&&count>made.size(),"all strips come, in the order of the pictures");
    check(same,opaque?"strips give every level in the game's order of bytes, without alpha":"strips give every level in the game's order of bytes");}
   // What a strip covers is what the game asks for: ComputeMipLevelSubRect as materialsystem.dll computes it.
   bool rows=true;PlacedFile file(archive);for(auto& [name,at]:pictures)for(int height=1;height<=at.height;height*=2)for(int top=0;top<at.height;top+=height){
    if(at.width*size_t(height)>1u<<20)continue;const auto strip=readStrip(file,at,false,top,height);
    for(int k=0;k<at.levels;k++){const float f=1.f/float(1<<k);const int y=int(float(top)*f),bottom=int(std::ceil(double(float(top+height)*f)));rows&=strip.levels[size_t(k)].top==y&&strip.levels[size_t(k)].top+strip.levels[size_t(k)].rows==bottom;}}
   check(rows,"a strip holds the rows the game asks for in every level");
   // Leaving in the middle waits for no more than what is being read; a cut file gives strips that say so.
   const auto big=pictures.at(made[7].first);const auto began=std::chrono::steady_clock::now();for(int i=0;i<30;i++){PictureStrips strips(archive,std::vector<PictureStrips::Wanted>(200,{big,false}),3);if(i%3==0)strips.take();}
   check(std::chrono::steady_clock::now()-began<5s,"a load given up ends at once");
   {const auto cut=cache/"cut.gma";auto bytes=readFile(archive);bytes.resize(bytes.size()/2);writeAtomic(cut,bytes);PictureStrips strips(cut,{{big,false}},1);bool bad=false;while(!strips.over()){if(auto strip=strips.take())bad|=!strip->good;else std::this_thread::sleep_for(1ms);}check(bad,"a strip that cannot be read says so");}
   auto odd=big;odd.width=2047;check(!PictureStrips::stripped(odd)&&!failure([&]{PictureStrips strips(archive,{{odd,false}},1);}).empty(),"an odd size is left to the game");}
  fs::remove_all(root);
 }catch(const std::exception& e){std::cout<<"FAIL "<<e.what()<<"\n";failed++;}
 std::cout<<(failed?"FAILED\n":"ALL PASSED\n");return failed?1:0;
}
