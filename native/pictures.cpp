#include "pictures.hpp"
#include "assets.hpp"
#include "import_error.hpp"
#include "jobs.hpp"
#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include <algorithm>
#include <cstring>
#include <system_error>
namespace mmd {
#ifdef _WIN32
PlacedFile::PlacedFile(const fs::path& path):handle(CreateFileW(ioPath(path).c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr)){
 LARGE_INTEGER size{};if(open()&&GetFileSizeEx(handle,&size))bytes=uint64_t(size.QuadPart);
}
PlacedFile::~PlacedFile(){if(open())CloseHandle(handle);}
bool PlacedFile::open()const{return handle!=INVALID_HANDLE_VALUE;}
size_t PlacedFile::read(uint64_t at,void* to,size_t count)const{
 size_t done=0;
 while(open()&&done<count){
  OVERLAPPED place{};place.Offset=DWORD(at+done);place.OffsetHigh=DWORD((at+done)>>32);DWORD n=0;
  if(!ReadFile(handle,static_cast<char*>(to)+done,DWORD(std::min<size_t>(count-done,size_t(1)<<26)),&n,&place)||!n)break;
  done+=n;
 }
 return done;
}
#else
PlacedFile::PlacedFile(const fs::path& path):handle(::open(ioPath(path).c_str(),O_RDONLY|O_CLOEXEC)){
 struct stat info{};if(open()&&fstat(handle,&info)==0&&S_ISREG(info.st_mode))bytes=uint64_t(info.st_size);
}
PlacedFile::~PlacedFile(){if(open())close(handle);}
bool PlacedFile::open()const{return handle>=0;}
size_t PlacedFile::read(uint64_t at,void* to,size_t count)const{
 size_t done=0;
 while(open()&&done<count){auto n=pread(handle,static_cast<char*>(to)+done,std::min<size_t>(count-done,size_t(1)<<26),off_t(at+done));if(n<=0)break;done+=size_t(n);}
 return done;
}
#endif
namespace {
// The head of an archive, read from its beginning. Nothing past `limit` is looked at: the table of an archive is small.
struct Head {
 const PlacedFile& file;uint64_t limit,at=0,from=0;std::vector<char> part;bool good=true;
 template<class T> T value(){T v{};take(&v,sizeof v);return v;}
 void take(void* to,size_t n){
  if(!good||limit-at<n){good=false;return;}
  if(at+n>from+part.size()){from=at;part.resize(size_t(std::min<uint64_t>(std::max<uint64_t>(n,65536),limit-at)));part.resize(file.read(from,part.data(),part.size()));if(part.size()<n){good=false;return;}}
  std::memcpy(to,part.data()+(at-from),n);at+=n;
 }
 std::string text(size_t most){std::string s;for(char c;good;){take(&c,1);if(!good||!c)break;if(s.size()>=most){good=false;break;}s.push_back(c);}return s;}
};
// The bytes of an RGBA mip chain below its largest level, and the number of its levels.
std::pair<uint64_t,int> smallerLevels(int width,int height){
 uint64_t bytes=0;int levels=1;
 while(width>1||height>1){width=std::max(1,width/2);height=std::max(1,height/2);bytes+=uint64_t(width)*uint64_t(height)*4;levels++;}
 return {bytes,levels};
}
bool archivedTexture(std::string_view s){
 if(!s.ends_with(".vtf"))return false;s.remove_suffix(4);
 if(s.starts_with("materials/mmd/t/"))s.remove_prefix(16);else if(s.starts_with("materials/mmd/tf/"))s.remove_prefix(17);else return false;
 return s.size()==16&&std::all_of(s.begin(),s.end(),[](char c){return (c>='0'&&c<='9')||(c>='a'&&c<='f');});
}
bool refusedMemory(const std::exception_ptr& failure){
 try{std::rethrow_exception(failure);}catch(const ImportError& e){return e.code=="memory";}catch(const std::bad_alloc&){return true;}catch(...){return false;}
}
}
// The texture of `size` bytes that begins there, if it is laid out exactly as this module writes one.
static std::optional<ArchivedPicture> pictureAt(const PlacedFile& file,uint64_t begin,uint64_t size){
 unsigned char h[80];if(size<=80||file.read(begin,h,80)!=80)return {};
 auto get=[&]<class T>(size_t at,T v){std::memcpy(&v,h+at,sizeof v);return v;};
 const int width=get(16,uint16_t{}),height=get(18,uint16_t{});
 // VTF 7.2, a header of 80 bytes, RGBA8888, no small preview, one frame, one slice.
 if(std::memcmp(h,"VTF\0",4)||get(4,uint32_t{})!=7||get(8,uint32_t{})!=2||get(12,uint32_t{})!=80||!width||!height||get(24,uint16_t{})!=1||
    get(52,uint32_t{})!=0||get(57,int32_t{})!=-1||get(63,uint16_t{})!=1)return {};
 const auto [smaller,levels]=smallerLevels(width,height);
 if(h[56]!=levels||size!=80+smaller+uint64_t(width)*uint64_t(height)*4)return {};
 return ArchivedPicture{begin+80+smaller,begin+size,width,height,levels,get(20,uint32_t{})};
}
std::optional<ArchivedPicture> filedPicture(const PlacedFile& texture){return pictureAt(texture,0,texture.size());}
std::string archivedPath(std::string_view texture,bool full){return (full?"materials/mmd/tf/":"materials/mmd/t/")+std::string(texture.substr(0,16))+".vtf";}
std::map<std::string,ArchivedPicture> archivedPictures(const PlacedFile& archive,const std::atomic_bool* stop){
 constexpr uint64_t MostHead=16ull<<20;constexpr size_t MostFiles=65536;
 std::map<std::string,ArchivedPicture> out;const uint64_t size=archive.size();
 Head head{archive,std::min(size,MostHead)};
 char magic[4]{};head.take(magic,4);if(!head.good||std::memcmp(magic,"GMAD",4)||head.value<uint8_t>()!=3)return out;
 head.value<uint64_t>();head.value<uint64_t>();
 while(head.good&&!head.text(8192).empty()){} // the content it asks for
 head.text(8192);head.text(65536);head.text(8192);head.value<uint32_t>(); // title, description, author, version
 struct File {std::string name;uint64_t begin,size;};std::vector<File> files;uint64_t data=0;
 while(head.good&&head.value<uint32_t>()){
  auto name=head.text(1024);const auto bytes=head.value<uint64_t>();head.value<uint32_t>();
  if(!head.good||files.size()>=MostFiles||bytes>size||data>size-bytes)return out;
  files.push_back({std::move(name),data,bytes});data+=bytes;
 }
 if(!head.good||data>size-head.at)return out;
 for(auto& file:files){
  if(stop&&stop->load())return {};
  if(!archivedTexture(file.name))continue;
  if(const auto picture=pictureAt(archive,head.at+file.begin,file.size))out[file.name]=*picture;
 }
 return out;
}
std::unique_ptr<unsigned char[]> readPicture(const PlacedFile& archive,const ArchivedPicture& picture){
 const size_t bytes=size_t(picture.width)*size_t(picture.height)*4;
 std::unique_ptr<unsigned char[]> out(new unsigned char[bytes]); // not cleared: what is not read whole is not returned
 if(archive.read(picture.pixels,out.get(),bytes)!=bytes)out.reset();
 return out;
}
bool PictureStrips::stripped(const ArchivedPicture& p){
 auto power=[](int n){return n>0&&!(n&(n-1));};return power(p.width)&&power(p.height)&&p.levels==smallerLevels(p.width,p.height).second;
}
PictureStrip readStrip(const PlacedFile& archive,const ArchivedPicture& picture,bool opaque,int top,int rows,std::unique_ptr<unsigned char[]> memory,size_t size){
 PictureStrip strip;strip.top=top;strip.rows=rows;size_t needed=0;
 for(int k=0;k<picture.levels;k++){
  // The rows the game asks for (IVTFTexture::ComputeMipLevelSubRect): the first rounded down, the last up.
  const int first=top>>k,last=std::min(std::max(1,picture.height>>k),int((int64_t(top)+rows+(int64_t(1)<<k)-1)>>k));
  strip.levels.push_back({std::max(1,picture.width>>k),first,std::max(0,last-first),needed});needed+=size_t(strip.levels.back().width)*size_t(strip.levels.back().rows)*4;
 }
 if(size<needed||!memory){memory.reset(new unsigned char[needed]);size=needed;}
 strip.good=true;uint64_t begin=picture.pixels;
 for(int k=0;k<picture.levels;k++){
  const auto& level=strip.levels[size_t(k)];
  if(k)begin-=uint64_t(level.width)*uint64_t(std::max(1,picture.height>>k))*4;
  const size_t bytes=size_t(level.width)*size_t(level.rows)*4;
  strip.good&=archive.read(begin+uint64_t(level.top)*uint64_t(level.width)*4,memory.get()+level.at,bytes)==bytes;
 }
 const uint32_t kept=opaque?0x0000ff00u:0xff00ff00u;auto* pixels=reinterpret_cast<uint32_t*>(memory.get());
 for(size_t i=0,n=needed/4;i<n;i++){const uint32_t p=pixels[i];pixels[i]=(p&kept)|((p>>16)&0xffu)|((p&0xffu)<<16);}
 strip.bytes=std::move(memory);strip.size=size;return strip;
}
PictureStrips::PictureStrips(const fs::path& archive,std::vector<Wanted> pictures,unsigned threads,const std::atomic_bool* stop):file(archive),wanted(std::move(pictures)),closing(stop){
 for(size_t i=0;i<wanted.size();i++){
  const auto& p=wanted[i].at;if(!stripped(p))throw std::runtime_error("A picture of this size cannot be cut into strips");
  const int rows=int(std::clamp<size_t>(StripBytes/(size_t(p.width)*4),1,size_t(p.height)));int height=1;while(height*2<=rows)height*=2;
  for(int top=0;top<p.height;top+=height)plan.push_back({i,top,std::min(height,p.height-top)});
 }
 for(unsigned i=0;i<std::max(1u,threads);i++)try{workers.emplace_back([this]{
#ifdef _WIN32
  SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_BELOW_NORMAL);
#endif
  work();});}catch(const std::system_error&){if(workers.empty())throw;break;}
}
PictureStrips::~PictureStrips(){{std::lock_guard lock(guard);stopping=true;}room.notify_all();for(auto& t:workers)t.join();}
void PictureStrips::work(){
 for(;;){
  Place place;size_t at;std::pair<size_t,std::unique_ptr<unsigned char[]>> memory{0,nullptr};
  {std::unique_lock lock(guard);
   room.wait(lock,[&]{return stopping||next>=plan.size()||next<taken+MostAhead;});
   if(stopping||next>=plan.size())return;
   at=next++;place=plan[at];if(!spare.empty()){memory=std::move(spare.back());spare.pop_back();}}
  PictureStrip strip;
  if(!closing||!*closing)try{strip=readStrip(file,wanted[place.picture].at,wanted[place.picture].opaque,place.top,place.rows,std::move(memory.second),memory.first);}catch(const std::bad_alloc&){strip={};strip.top=place.top;strip.rows=place.rows;}
  strip.picture=place.picture;
  std::lock_guard lock(guard);ready.emplace(at,std::move(strip));
 }
}
std::optional<PictureStrip> PictureStrips::take(){
 std::optional<PictureStrip> out;
 {std::lock_guard lock(guard);auto it=ready.find(taken);if(it==ready.end())return out;out=std::move(it->second);ready.erase(it);taken++;}
 room.notify_one();return out;
}
void PictureStrips::giveBack(PictureStrip&& strip){if(!strip.bytes)return;std::lock_guard lock(guard);if(spare.size()<MostAhead)spare.emplace_back(strip.size,std::move(strip.bytes));}
std::optional<std::pair<size_t,bool>> PictureStrips::upcoming()const{
 std::lock_guard lock(guard);if(taken>=plan.size())return {};return std::pair{plan[taken].picture,plan[taken].top==0};
}
bool PictureStrips::over()const{std::lock_guard lock(guard);return taken>=plan.size();}
SideJobs::SideJobs(size_t n,std::function<void(size_t)> f,unsigned threads):count(n),work(std::move(f)),failures(n){
 for(unsigned i=0;i<threads&&i<n;i++)try{helpers.emplace_back([this]{
#ifdef _WIN32
  SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_BELOW_NORMAL);
#endif
  run();});}catch(const std::system_error&){break;} // no thread to spare: finish() does all of it
}
SideJobs::~SideJobs(){over=true;join();}
void SideJobs::join(){for(auto& t:helpers)t.join();helpers.clear();}
void SideJobs::run(){
 for(size_t i;!over&&(i=next.fetch_add(1))<count;)
  try{work(i);}catch(...){failures[i]=std::current_exception();if(!refusedMemory(failures[i]))over=true;}
}
void SideJobs::finish(){
 run();join();
 // Refused while others held memory beside it (runtime.hpp LoadBudget): now it has all there is.
 for(size_t i=0;!over&&i<count;i++)if(failures[i])try{work(i);failures[i]=nullptr;}catch(...){failures[i]=std::current_exception();over=true;}
 // A reason outside the model's files goes first: the model is then looked at again later instead of being taken for broken.
 std::exception_ptr first;
 for(auto& failure:failures)if(failure){if(transientCheckFailure(failure)){first=failure;break;}if(!first)first=failure;}
 if(first)std::rethrow_exception(first);
}
unsigned sideHelpers(){return std::clamp(availableThreadCount()/8u,1u,3u);}
}
