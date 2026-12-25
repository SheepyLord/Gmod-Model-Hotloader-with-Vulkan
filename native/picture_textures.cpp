#ifdef _WIN32
#include <windows.h>
#include <materialsystem/imaterialsystem.h>
#include <materialsystem/itexture.h>
#include <shaderapi/IShaderDevice.h>
#include <vtf/vtf.h>
#include "sdk_end.hpp"
#endif
#include "picture_textures.hpp"
#ifdef _WIN32
#include "compatibility.hpp"
#include "renderer.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <functional>
#include <thread>
namespace mmd {
namespace {
constexpr int SingleCopy=0x00040000; // TEXTUREFLAGS_SINGLECOPY: without it a texture made by name holds six copies
constexpr uint32_t Alpha=0x2000;     // TEXTUREFLAGS_EIGHTBITALPHA, the one flag the archives' textures have
constexpr const char* Private="~filling";

// Whether an object of the game is of that class, by the name the compiler left beside its function table.
bool isClass(const void* object,const wchar_t* library,const char* name){return rttiClass(object,library)==".?AV"+std::string(name)+"@@";}
using MaterialLock=decltype(std::declval<IMaterialSystem*>()->Lock());
template<class R,class... A> R material(size_t compiled,A... args){
 return reinterpret_cast<R(*)(IMaterialSystem*,A...)>(materialSystemMethod(compiled))(materialSystem(),args...);
}
struct Slots {size_t loaded,find,create,createFilled,context,lock,unlock;};
const Slots& slots(){
 static const Slots s{virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->IsTextureLoaded("");}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->FindTexture("","",false,0);}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->CreateProceduralTexture("","",1,1,IMAGE_FORMAT_BGRA8888,0);}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->CreateNamedTextureFromBitsEx("","",1,1,1,IMAGE_FORMAT_BGRA8888,0,nullptr,0);}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->GetRenderContext();}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->Lock();}),
  virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->Unlock(MaterialLock());})};
 return s;
}
// The game's lock: its render thread has done its work, and this thread may use the device. Held while strips are given, for
// every Download takes it itself and only the first one then waits. A thread that holds it draws to the device itself instead
// of queueing for the render thread, and the game says so by the context it gives it. Without that, nothing is touched.
class Locked {
 MaterialLock held;
public:
 Locked():held(material<MaterialLock>(slots().lock)){
  if(isClass(material<IMatRenderContext*>(slots().context),L"materialsystem.dll","CMatRenderContext"))return;
  material<void,MaterialLock>(slots().unlock,held);throw std::runtime_error("The game's lock is not held as this module knows it");
 }
 ~Locked(){material<void,MaterialLock>(slots().unlock,held);}
 Locked(const Locked&)=delete;Locked& operator=(const Locked&)=delete;
};
// For letting go of textures, which has to happen either way: the game deletes one at once, whatever its render thread does.
struct LockedIfItCan {std::optional<Locked> held;LockedIfItCan(){try{held.emplace();}catch(const std::exception&){}}};

// For the one call that makes a texture, the game's shader device tells this thread, and no other, that it is not drawing. The
// texture manager fills a texture made by name at once, for want of pixels with the checkered error picture: 16 million of
// them for a large one, and to the renderer that would be the picture. This way it only makes it. The device points to a copy
// of its function table meanwhile, in which IsUsingGraphics alone is another; nothing of the game is written over.
// The lock comes first: waiting for it, this thread may be given the render thread's work, which must hear the truth.
// Whichever way the call is left, the device has its own table again.
class NotDrawing {
 static inline std::atomic<DWORD> thread{0};static inline bool(*original)(const IShaderDevice*)=nullptr;
 static inline std::array<void*,64> table{}; // stays: another thread may be reading it as the device goes back to its own
 static bool answer(const IShaderDevice* d){return thread.load()!=GetCurrentThreadId()&&original(d);}
 IShaderDevice* device;void** before;
public:
 NotDrawing(const Locked&,IShaderDevice* d,size_t length,size_t slot):device(d),before(*reinterpret_cast<void***>(d)){
  std::copy(before-1,before+length,table.begin()); // with the entry before the first one, the class's name
  original=reinterpret_cast<bool(*)(const IShaderDevice*)>(before[slot]);table[slot+1]=reinterpret_cast<void*>(&answer);
  thread=GetCurrentThreadId();InterlockedExchangePointer(reinterpret_cast<void**>(device),table.data()+1);
 }
 ~NotDrawing(){InterlockedExchangePointer(reinterpret_cast<void**>(device),before);thread=0;}
 NotDrawing(const NotDrawing&)=delete;NotDrawing& operator=(const NotDrawing&)=delete;
};

// Where a texture's pixels come from: the strip at hand while it is filled, later the archive.
class Source;
std::mutex sourcesLock;std::map<std::string,Source*> sources; // by the texture's name; an entry goes with the texture
class Source final:public ITextureRegenerator {
public:
 std::string name;fs::path archive;ArchivedPicture picture;ImageFormat format=IMAGE_FORMAT_UNKNOWN;
 ITexture* texture=nullptr;const PictureStrip* strip=nullptr;bool given=false;
 bool opaque()const{return !(picture.flags&Alpha);}
 // Called by the game out of Download. Nothing may be thrown through it.
 void RegenerateTextureBits(ITexture*,IVTFTexture* to,Rect_t*) override {
  try{
   if(strip){given=copy(*to,*strip);return;}
   // The game wants all of it again: after the device was lost, or on mat_reloadtextures.
   const PlacedFile file(archive);const int rows=std::max(1,std::min(picture.height,256));bool good=true;
   for(int top=0;good&&top<picture.height;top+=rows){const auto part=readStrip(file,picture,opaque(),top,std::min(rows,picture.height-top));good=part.good&&copy(*to,part);}
   // The archive is gone or cannot be read: black, and not what the game's buffer held before, another picture perhaps.
   if(!good)for(int k=0;k<to->MipCount();k++){int width=0,height=0,depth=0;to->ComputeMipLevelDimensions(k,&width,&height,&depth);if(auto* rows=to->ImageData(0,0,k,0,0))std::memset(rows,0,size_t(to->RowSizeInBytes(k))*size_t(height));}
   given=good;
  }catch(const std::exception&){given=false;}
 }
 // The game's last word on it: the texture goes, or gets another source.
 void Release() override {{std::lock_guard lock(sourcesLock);auto it=sources.find(name);if(it!=sources.end()&&it->second==this)sources.erase(it);}delete this;}
private:
 bool copy(IVTFTexture& to,const PictureStrip& from)const{
  // With mat_picmip the game holds a smaller size than the file: its levels are the file's from a later one on.
  int skip=0;while(skip<picture.levels&&(std::max(1,picture.width>>skip)!=to.Width()||std::max(1,picture.height>>skip)!=to.Height()))skip++;
  if(!from.good||skip==picture.levels||to.Format()!=format||to.FrameCount()!=1||to.FaceCount()!=1||to.MipCount()>picture.levels-skip)return false;
  for(int k=0;k<to.MipCount();k++){
   const auto& level=from.levels[size_t(k+skip)];int width=0,height=0,depth=0;to.ComputeMipLevelDimensions(k,&width,&height,&depth);
   if(width!=level.width||level.top+level.rows>height||to.RowSizeInBytes(k)!=width*4)return false;
   auto* rows=to.ImageData(0,0,k,0,level.top);if(!rows)return false;
   std::memcpy(rows,from.bytes.get()+level.at,size_t(level.width)*size_t(level.rows)*4);
  }
  return true;
 }
};
}
struct PictureFeed::Impl {
 struct Picture {std::string name;Source* source=nullptr;ITexture* texture=nullptr;ArchivedPicture at;ImageFormat format;bool whole=false,skipped=false,ours=false;};
 IShaderDevice* device=nullptr;size_t deviceLength=0,deviceSlot=0;
 fs::path archive;std::vector<Picture> pictures;std::unique_ptr<PictureStrips> strips;double usual=0;Progress told;
 // The archive's table is read beside the game: some hundred small pieces all over a large file.
 bool asks; // may load one the game's own way to learn how it holds them
 std::thread reader;std::map<std::string,ArchivedPicture> table;std::atomic_bool tableRead{false},givenUp{false};bool ready=false;const std::atomic_bool* closing;
 bool filled=false; // measuring only: textures made with the game's own first filling

 void interfaces(){
  // The material system hands out the shader device it draws with; the DLL of that one does not. The method is one of the
  // first five, which every build has in the same place, so its slot is not shifted as those of materialSystemMethod are.
  const wchar_t* library=L"shaderapidx9.dll";requireGameBinary(library);
  const auto query=virtualSlot<IMaterialSystem>([](IMaterialSystem* m){m->QueryInterface("");});
  requireOwnedSlots(materialSystem(),L"materialsystem.dll",{query});
  device=static_cast<IShaderDevice*>(reinterpret_cast<void*(*)(IMaterialSystem*,const char*)>((*reinterpret_cast<void***>(materialSystem()))[query])(materialSystem(),SHADER_DEVICE_INTERFACE_VERSION));
  if(!isClass(device,library,"CShaderAPIDx8"))throw std::runtime_error("The game's shader device is not known here: "+rttiClass(device,library));
  deviceSlot=virtualSlot<IShaderDevice>([](IShaderDevice* d){d->IsUsingGraphics();});deviceLength=vtableLength(device,library);
  if(deviceSlot>=deviceLength||deviceLength+1>64)throw std::runtime_error("The game's shader device has another layout");
  requireOwnedSlots(device,library,{deviceSlot});
  if(!device->IsUsingGraphics())throw std::runtime_error("The game is not drawing");
 }
 static ITexture* checked(ITexture* texture){
  if(!texture)throw std::runtime_error("The game made no texture");
  const wchar_t* library=L"materialsystem.dll";
  if(!isClass(texture,library,"CTexture")||vtableLength(texture,library)!=TextureLength)throw std::runtime_error("The game's textures have another layout");
  return texture;
 }
 static constexpr size_t TextureLength=52; // CTexture's in the x86-64 build and in the default branches' (2026-12)
 ITexture* make(const Locked& locked,const std::string& name,int width,int height,ImageFormat format,uint32_t flags){
  if(filled&&width>4){
   int levels=1;for(int w=width,h=height;w>1||h>1;w=std::max(1,w/2),h=std::max(1,h/2))levels++;
   byte nothing[4]{};return checked(material<ITexture*>(slots().createFilled,name.c_str(),TEXTURE_GROUP_MODEL,width,height,levels,format,int(sizeof nothing),&nothing[0],int(flags)|SingleCopy));
  }
  ITexture* texture=nullptr;{const NotDrawing quiet(locked,device,deviceLength,deviceSlot);texture=material<ITexture*>(slots().create,name.c_str(),TEXTURE_GROUP_MODEL,width,height,format,int(flags)|SingleCopy);}
  return checked(texture);
 }
 static void drop(ITexture* texture){texture->SetTextureRegenerator(nullptr);texture->DecrementReferenceCount();texture->DeleteIfUnreferenced();}

 // The format in which the game holds a picture with alpha and one without, asked of a texture it loaded itself: the smallest.
 // Another one here would be another hash to the renderer, and a format with alpha another way of drawing.
 static inline ImageFormat formats[2]{IMAGE_FORMAT_UNKNOWN,IMAGE_FORMAT_UNKNOWN};
 ImageFormat format(const std::map<std::string,ArchivedPicture>& all,bool opaque){
  auto& known=formats[opaque?1:0];if(known!=IMAGE_FORMAT_UNKNOWN||!asks)return known;
  const std::string* smallest=nullptr;int64_t size=0;
  for(auto& [name,at]:all)if(opaque==!(at.flags&Alpha)&&(!smallest||int64_t(at.width)*at.height<size)){smallest=&name;size=int64_t(at.width)*at.height;}
  if(!smallest)return IMAGE_FORMAT_UNKNOWN;
  auto* texture=checked(material<ITexture*>(slots().find,smallest->c_str(),TEXTURE_GROUP_MODEL,false,0));
  if(texture->IsError()||texture->IsProcedural())throw std::runtime_error("The character's materials are not mounted");
  return known=texture->GetImageFormat();
 }

 Impl(const fs::path& cache,const std::string& asset,const std::atomic_bool* stop):asks(true),closing(stop){
  if(!validId(asset))throw std::runtime_error("Invalid asset ID");
  // By the names of the game: without materials/ and .vtf.
  read(cache/L"assets"/wide(asset)/L"materials-v5.gma",[this]{for(auto& [path,at]:archivedPictures(PlacedFile(archive),&givenUp))table[path.substr(10,path.size()-14)]=at;});
 }
 Impl(Filed picture,const std::atomic_bool* stop):asks(false),closing(stop){
  read(picture.file,[this,name=picture.texture]{if(const auto at=filedPicture(PlacedFile(archive)))table[name]=*at;});
 }
 void read(const fs::path& file,std::function<void()> pictures){
  interfaces();archive=file;
  reader=std::thread([this,pictures=std::move(pictures)]{
   SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_BELOW_NORMAL);
   try{pictures();}catch(const std::exception&){table.clear();} // empty: said on the game's thread
   tableRead=true;
  });
 }
 void begin(){
  reader.join();ready=true;const auto all=std::move(table);if(all.empty())throw std::runtime_error("The pictures cannot be read");
  // The largest first: the renderer looks for a picture's replacement once it is whole, and those are the ones that take long.
  std::vector<PictureStrips::Wanted> wanted;std::vector<const std::string*> order;for(auto& [name,at]:all)order.push_back(&name);
  std::stable_sort(order.begin(),order.end(),[&](auto* a,auto* b){const auto& x=all.at(*a);const auto& y=all.at(*b);return int64_t(x.width)*x.height>int64_t(y.width)*y.height;});
  const Locked locked;
  for(auto* name:order){
   const auto& at=all.at(*name);const bool opaque=!(at.flags&Alpha);
   if((at.flags&~Alpha)||!PictureStrips::stripped(at))continue; // not one of ours: the game loads it
   const auto held=format(all,opaque);if(held!=(opaque?IMAGE_FORMAT_BGRX8888:IMAGE_FORMAT_BGRA8888))continue;
   Picture picture;picture.name=*name;picture.at=at;picture.format=held;
   if(material<bool>(slots().loaded,picture.name.c_str())){
    // Loaded by the game, or filled here before. One that an earlier session of this module filled has lost its source.
    {std::lock_guard lock(sourcesLock);if(sources.contains(picture.name))continue;}
    auto* texture=checked(material<ITexture*>(slots().find,picture.name.c_str(),TEXTURE_GROUP_MODEL,false,0));
    if(!texture->IsProcedural())continue;
    texture->IncrementReferenceCount();picture.texture=texture;
   }else picture.ours=true;
   wanted.push_back({at,opaque});pictures.push_back(std::move(picture));
  }
  if(!wanted.empty())strips=std::make_unique<PictureStrips>(archive,std::move(wanted),sideHelpers(),closing);
 }
 ~Impl(){
  givenUp=true;if(reader.joinable())reader.join(); // one small read at most
  strips.reset();
  if(std::none_of(pictures.begin(),pictures.end(),[](auto& p){return p.texture!=nullptr;}))return;
  const LockedIfItCan locked;
  for(auto& p:pictures)if(p.texture){
   if(p.whole||!p.ours){p.texture->DecrementReferenceCount();p.texture->DeleteIfUnreferenced();}
   else drop(p.texture);
  }
 }
 void begin(const Locked& locked,Picture& p){
  auto source=std::make_unique<Source>();source->name=p.ours?p.name+Private:p.name;source->archive=archive;source->picture=p.at;source->format=p.format;
  if(p.ours)p.texture=make(locked,source->name,p.at.width,p.at.height,p.format,p.at.flags);
  source->texture=p.texture;p.source=source.get();
  {std::lock_guard lock(sourcesLock);sources[source->name]=p.source;}
  p.texture->SetTextureRegenerator(source.release());
 }
 // The game holds it in the size of the file. With another one (mat_picmip, which can change at any time) a strip's place
 // would be another: it is left to the game then.
 static bool sized(const Picture& p){return p.texture->GetActualWidth()==p.at.width&&p.texture->GetActualHeight()==p.at.height;}
 // The whole picture and an empty texture of the name the materials ask for change places.
 void publish(const Locked& locked,Picture& p){
  p.whole=true;if(!p.ours)return;
  if(material<bool>(slots().loaded,p.name.c_str())){auto* late=p.texture;p.texture=nullptr;p.source=nullptr;drop(late);return;} // the game was faster
  auto* named=make(locked,p.name,4,4,p.format,p.at.flags);auto* filled=p.texture;
  {std::lock_guard lock(sourcesLock);sources.erase(p.source->name);p.source->name=p.name;p.source->texture=named;sources[p.name]=p.source;}
  named->SwapContents(filled);p.texture=named;filled->DecrementReferenceCount();filled->DeleteIfUnreferenced();
 }
 void give(const Locked& locked,const PictureStrip& strip){
  auto& p=pictures[strip.picture];if(p.skipped)return;
  if(!p.source)begin(locked,p);
  const bool fits=sized(p);
  if(fits){
   Rect_t rect;rect.x=0;rect.y=strip.top;rect.width=p.at.width;rect.height=strip.rows;
   p.source->strip=&strip;p.source->given=false;p.texture->Download(&rect);p.source->strip=nullptr;
  }
  if(!fits||!p.source->given){
   // Not whole and never to be: the game loads it itself when a material asks.
   p.skipped=true;p.source=nullptr;auto* texture=p.texture;p.texture=nullptr;
   if(p.ours)drop(texture);else{texture->SetTextureRegenerator(nullptr);texture->DecrementReferenceCount();}
   return;
  }
  if(strip.top+strip.rows>=p.at.height)publish(locked,p);
 }
 // With the first strip of a large picture the whole of it gets its memory, 7 to 8 ms for 4096 x 4096: a frame of its own.
 static constexpr int64_t Large=int64_t(2048)*2048;
 bool step(double seconds){
  if(!ready){if(!tableRead||seconds<=0)return false;begin();return !strips;} // a frame of its own as well
  using Clock=std::chrono::steady_clock;const auto began=Clock::now();std::optional<Locked> locked;double waited=0;
  auto passed=[&]{return std::chrono::duration<double>(Clock::now()-began).count()-waited;};
  auto done=[&](bool over){const double all=passed();told.waited+=waited;told.spent+=all;told.longest=std::max(told.longest,all);return over;};
  while(strips&&!strips->over()){
   const auto next=strips->upcoming();const bool first=next&&next->second&&int64_t(pictures[next->first].at.width)*pictures[next->first].at.height>=Large;
   // One at least, then as many as fit by what the last ones took.
   if(locked&&(first||passed()+usual>seconds))return done(false);
   auto strip=strips->take();if(!strip)return done(false);
   if(!locked){const auto asked=Clock::now();locked.emplace();waited=std::chrono::duration<double>(Clock::now()-asked).count();}
   const double before=passed();give(*locked,*strip);told.given++;strips->giveBack(std::move(*strip));
   if(first)return done(strips->over());
   usual=std::max(usual*.9,passed()-before);
  }
  return done(true);
 }
};
PictureFeed::PictureFeed(const fs::path& cache,const std::string& asset,const std::atomic_bool* stop):impl(std::make_unique<Impl>(cache,asset,stop)){}
PictureFeed::PictureFeed(Filed picture,const std::atomic_bool* stop):impl(std::make_unique<Impl>(std::move(picture),stop)){}
PictureFeed::~PictureFeed()=default;
bool PictureFeed::step(double seconds){return impl->step(seconds);}
PictureFeed::Progress PictureFeed::progress()const{auto p=impl->told;p.all=impl->strips?impl->strips->strips():0;return p;}
void PictureFeed::measureFilled(){impl->filled=true;}
void settleDrawing(){const Locked locked;}
void closePictureTextures(){
 {std::lock_guard lock(sourcesLock);if(sources.empty())return;}
 // Under the game's lock no other thread fills a texture or lets go of one meanwhile.
 const LockedIfItCan locked;
 std::vector<ITexture*> held;{std::lock_guard lock(sourcesLock);for(auto& [name,source]:sources)held.push_back(source->texture);}
 for(auto* texture:held)texture->SetTextureRegenerator(nullptr); // calls Release, which takes it off the list
}
}
#else
namespace mmd {
// The game's OpenGL layer on Linux has not been looked at: its own way of loading them is left.
struct PictureFeed::Impl {};
PictureFeed::PictureFeed(const fs::path&,const std::string&,const std::atomic_bool*){throw std::runtime_error("Pictures are loaded by the game on this system");}
PictureFeed::PictureFeed(Filed,const std::atomic_bool*){throw std::runtime_error("Pictures are loaded by the game on this system");}
PictureFeed::~PictureFeed()=default;
bool PictureFeed::step(double){return true;}
PictureFeed::Progress PictureFeed::progress()const{return {};}
void PictureFeed::measureFilled(){}
void settleDrawing(){}
void closePictureTextures(){}
}
#endif
