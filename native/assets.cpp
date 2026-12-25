#include "jobs.hpp"
#include "runtime.hpp"
#include "rig.hpp"
#include "life.hpp"
#include "spring_bones.hpp"
#include "vrm.hpp"
#include "assets.hpp"
#include "humanoid_slots.hpp"
#include "cutout.hpp"
#include "import_error.hpp"
#include "dependency_scope.hpp"
#include "cache_png.hpp"
#include "file_access.hpp"
#include "pictures.hpp"
#ifdef _WIN32
#include <windows.h>
#include <bcrypt.h>
#include <wincodec.h>
#include <wrl/client.h>
#else
#include "posix.hpp"
#include "win_errors.hpp"
#include "dds.hpp"
#include <climits>
#include <cstring>
#include <ctime>
#include <fcntl.h>
#include <thread>
#include <unistd.h>
#include <sys/file.h>
#include <sys/syscall.h>
#endif
#include <fstream>
#include <system_error>
#include <algorithm>
#include <condition_variable>
#include <optional>
#include <cctype>
#include <cmath>
#include <set>
#include <map>
#include <stdexcept>
#include <sstream>
#include <cstdlib>
// Every format, for the importer (normalizeTexture, vrm.cpp); the game reads cache files with the
// PNG-only copy (cache_png.cpp). Zero-filled buffers here too: a truncated TGA in a model the player
// imports must not carry the worker's old heap into a cached PNG that shares send on (review finding 6).
#define STBI_MALLOC(size) std::calloc(1,size)
#define STBI_REALLOC(pointer,size) std::realloc(pointer,size)
#define STBI_FREE(pointer) std::free(pointer)
#define STB_IMAGE_IMPLEMENTATION
#include <stb_image.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#include <stb_image_write.h>
#define STB_IMAGE_RESIZE_IMPLEMENTATION
#define STB_IMAGE_RESIZE_STATIC
#include <stb_image_resize2.h>

namespace mmd {
#ifndef _WIN32
std::wstring wide(std::string_view s){return posix::wideFromUtf8(s,true);}
std::string utf8(std::wstring_view s){return posix::utf8FromWide(s,false);}
fs::path ioPath(const fs::path& path){return fs::absolute(path).lexically_normal();}
// A stream cannot say why it failed to open: ask the system the same question (missing,
// denied...) so the code and the report say what to do.
static uint32_t openError(const fs::path& io,bool writing){
 std::error_code ec;if(!writing&&fs::is_directory(io,ec))return ERROR_DIRECTORY;
 int fd=open(io.c_str(),writing?(O_WRONLY|O_CREAT|O_TRUNC|O_CLOEXEC):(O_RDONLY|O_CLOEXEC),0644);
 if(fd<0)return windowsError(errno);close(fd);if(writing)unlink(io.c_str());return 0;
}
#else
std::wstring wide(std::string_view s){if(s.empty())return {};int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),int(s.size()),nullptr,0);if(!n)throw std::runtime_error("Invalid UTF-8 path");std::wstring out(n,0);MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),int(s.size()),out.data(),n);return out;}
std::string utf8(std::wstring_view s){if(s.empty())return {};int n=WideCharToMultiByte(CP_UTF8,0,s.data(),int(s.size()),nullptr,0,nullptr,nullptr);std::string out(n,0);WideCharToMultiByte(CP_UTF8,0,s.data(),int(s.size()),out.data(),n,nullptr,nullptr);return out;}
// GMod's host executable need not opt in to Windows long paths. Cache identities
// plus an atomic-write suffix can exceed MAX_PATH even in an ordinary install.
// Normalize before adding the extended prefix (which disables Win32 dot folding).
fs::path ioPath(const fs::path& path){
 auto value=fs::absolute(path).lexically_normal().wstring();
 if(value.starts_with(L"\\\\?\\"))return value;
 if(value.starts_with(L"\\\\"))return L"\\\\?\\UNC\\"+value.substr(2);
 return L"\\\\?\\"+value;
}
// A stream cannot say why it failed to open: ask Windows the same question (missing,
// in use, denied...) so the code and the report say what to do.
static DWORD openError(const fs::path& io,bool writing){
 std::error_code ec;if(!writing&&fs::is_directory(io,ec))return ERROR_DIRECTORY;
 HANDLE h=CreateFileW(io.c_str(),writing?GENERIC_WRITE:GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,writing?CREATE_ALWAYS:OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
 if(h==INVALID_HANDLE_VALUE)return GetLastError();CloseHandle(h);if(writing)DeleteFileW(io.c_str());return 0;
}
#endif
// The sentences stay 2.2's: a missing texture's is a manifest warning, part of the asset's
// identity. Why it failed travels as the code and details.why, which a failure report adds.
#ifdef _WIN32
// Opens a file to read it. While another thread or process puts a new file in its place, the old one cannot be opened for a
// moment (a sharing violation, or access denied until its last reader has closed it): a few short tries wait for that,
// a quarter of a second in all. Deletion is shared, so that a reader does not hold up whoever replaces the file.
// One that stays denied is not being replaced. Its wait is the only one for ten seconds: a deletion reads every manifest of
// the cache, and with hundreds that this user may not read each would wait.
static HANDLE openToRead(const fs::path& io){
 static std::atomic<ULONGLONG> inVain{0};
 for(DWORD pause=1;;pause*=2){
  auto file=CreateFileW(io.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
  if(file!=INVALID_HANDLE_VALUE)return file;
  auto error=GetLastError();const auto attributes=GetFileAttributesW(io.c_str());
  if(attributes!=INVALID_FILE_ATTRIBUTES&&(attributes&FILE_ATTRIBUTE_DIRECTORY))error=ERROR_DIRECTORY;
  const bool denied=error==ERROR_ACCESS_DENIED||error==ERROR_DELETE_PENDING;const auto last=inVain.load();
  if(pause>128||(denied&&last&&GetTickCount64()-last<10000)||(!denied&&error!=ERROR_SHARING_VIOLATION&&error!=ERROR_LOCK_VIOLATION)){
   if(denied&&pause>128)inVain=GetTickCount64();
   SetLastError(error);return file;
  }
  Sleep(pause);
 }
}
#endif
// A concurrent importer can already see the final VTF name while the
// publishing MoveFileEx still holds delete access. An ifstream on Windows
// denies that access. Share the rename here and during both passes over
// large textures, and keep I/O failures distinct from bad header bytes.
uint64_t readMaterialFile(const fs::path& path,std::span<unsigned char> buffer,
                          const std::function<void(const unsigned char*,size_t)>& consume){
 if(buffer.empty()||buffer.size()>(size_t(1)<<26))throw std::invalid_argument("Invalid texture read buffer size");
 const auto io=ioPath(path);
#ifdef _WIN32
 const HANDLE file=openToRead(io);
 if(file==INVALID_HANDLE_VALUE){
  const auto error=GetLastError();
  fileFailure("Cannot read "+utf8(path.wstring()),path,error);
 }
 struct Close {HANDLE file;~Close(){CloseHandle(file);}} close{file};
 LARGE_INTEGER length{};
 if(!GetFileSizeEx(file,&length)||length.QuadPart<0)
  importFail("io.read","Cannot determine texture size",{{"path",utf8(path.wstring())}});
 const auto size=static_cast<uint64_t>(length.QuadPart);
#else
 std::ifstream in(io,std::ios::binary|std::ios::ate);
 if(!in)fileFailure("Cannot read "+utf8(path.wstring()),path,openError(io,false));
 const auto length=in.tellg();
 if(length<0||!in.seekg(0))importFail("io.read","Cannot determine texture size",{{"path",utf8(path.wstring())}});
 const auto size=static_cast<uint64_t>(length);
#endif
 uint64_t left=consume?size:std::min<uint64_t>(size,buffer.size());
 while(left){
  const auto count=static_cast<size_t>(std::min<uint64_t>(left,buffer.size()));
#ifdef _WIN32
  DWORD got=0;
  if(!ReadFile(file,buffer.data(),static_cast<DWORD>(count),&got,nullptr)){
   const auto error=GetLastError();
   fileFailure("Cannot read "+utf8(path.wstring()),path,error);
  }
  if(got!=count)
#else
  if(!in.read(reinterpret_cast<char*>(buffer.data()),std::streamsize(count)))
#endif
   importFail("io.device","Incomplete texture read",{{"path",utf8(path.wstring())}});
  if(consume)consume(buffer.data(),count);
  left-=count;
 }
 return size;
}
Bytes readFile(const fs::path& path){
 auto io=ioPath(path);auto name=utf8(path.wstring());
 auto cut=[&](uint64_t read,uint64_t size){importFail("io.device","Incomplete file read",{{"path",name},{"read",int64_t(read)},{"size",size},{"why","reading stopped after "+thousands(read)+" of "+thousands(size)+" bytes (the drive may have been disconnected)"}});};
#ifdef _WIN32
 const HANDLE file=openToRead(io);if(file==INVALID_HANDLE_VALUE)fileFailure("Cannot read "+name,path,GetLastError());
 struct Close {HANDLE file;~Close(){CloseHandle(file);}} close{file};
 LARGE_INTEGER length{};if(!GetFileSizeEx(file,&length)||length.QuadPart<0)importFail("io.read","Cannot determine file size",{{"path",name},{"why","its size cannot be determined"}});
 Bytes bytes(static_cast<size_t>(length.QuadPart));size_t done=0;
 while(done<bytes.size()){DWORD n=0;if(!ReadFile(file,bytes.data()+done,DWORD(std::min<size_t>(bytes.size()-done,size_t(1)<<26)),&n,nullptr)||!n)cut(done,bytes.size());done+=n;}
 return bytes;
#else
 // A shared filesystem can briefly expose the name, size and contents
 // of different generations during a rename. Retry only JSON metadata on
 // inconsistent reads. Asset data retains its single-read failure semantics.
 const bool metadata=io.extension()==".json";
 for(unsigned attempt=0;;attempt++){
  if(attempt)std::this_thread::sleep_for(std::chrono::milliseconds(1u<<(attempt-1)));
  const bool retry=metadata&&attempt<4;
  std::ifstream f(io,std::ios::binary|std::ios::ate);
  std::error_code error;
  if(!f){
   auto cause=openError(io,false);
   if(retry&&fs::is_regular_file(io,error))continue;
   fileFailure("Cannot read "+name,path,cause);
  }
  if(fs::is_directory(io,error))fileFailure("Cannot read "+name,path,ERROR_DIRECTORY);
  const auto size=f.tellg();
  if(size<=0&&retry)continue;
  if(size<0)importFail("io.read","Cannot determine file size",{{"path",name},{"why","its size cannot be determined"}});
  Bytes b(static_cast<size_t>(size));f.seekg(0);
  if(size&&!f.read(reinterpret_cast<char*>(b.data()),size)){
   if(retry)continue;
   cut(uint64_t(f.gcount()),uint64_t(size));
  }
  if(!metadata||(f.peek()==std::char_traits<char>::eof()&&!f.bad()))return b;
  if(!retry)importFail("io.read","File changed while reading",{{"path",name}});
 }
#endif
}
void writeAtomic(const fs::path& path,const std::function<void(std::ostream&)>& write,Commit commit){
 const bool once=commit==Commit::Once;if(std::error_code error;once&&fs::is_regular_file(ioPath(path),error))return;
#ifdef _WIN32
 auto output=ioPath(path);fs::create_directories(output.parent_path());auto tmp=output;tmp+=L".tmp."+std::to_wstring(GetCurrentProcessId())+L"."+std::to_wstring(GetCurrentThreadId());
#else
 using DWORD=uint32_t;
 auto output=ioPath(path);fs::create_directories(output.parent_path());auto tmp=output;tmp+=".tmp."+std::to_string(getpid())+"."+std::to_string(long(syscall(SYS_gettid)));
#endif
 // Data that stops short on a nearly full drive is a full disk; otherwise the open says why.
 // Writes fail as io.write (or io.disk_full): the cache, not the model file, is at fault.
 auto failed=[&](DWORD error){std::error_code ec;fs::remove(tmp,ec);auto space=fs::space(output.parent_path(),ec);if(!error&&!ec&&space.available<(64ull<<20))error=ERROR_DISK_FULL;
  fileFailure("Cannot write output file: "+utf8(path.wstring()),path,error,true);};
 {std::ofstream f(tmp,std::ios::binary|std::ios::trunc);
  if(!f)failed(openError(tmp,true));
  try{write(f);}catch(...){f.close();std::error_code ec;fs::remove(tmp,ec);throw;}
  if(!f.flush()){f.close();failed(0);}}
 #ifdef _WIN32
 for(int attempt=0;;attempt++){if(MoveFileExW(tmp.c_str(),output.c_str(),(once?0:MOVEFILE_REPLACE_EXISTING)|MOVEFILE_WRITE_THROUGH))break;auto error=GetLastError();
  if(once&&(error==ERROR_ALREADY_EXISTS||error==ERROR_FILE_EXISTS)){std::error_code ec;fs::remove(tmp,ec);break;}
  if(attempt>=99||(error!=ERROR_SHARING_VIOLATION&&error!=ERROR_ACCESS_DENIED)){std::error_code ec;fs::remove(tmp,ec);fileFailure("Cannot commit output file: "+utf8(path.wstring()),path,error,true);}Sleep(10);}
 #else
 // rename() replaces the target atomically even while it is open elsewhere.
 if(once){int error=posix::moveFileNoReplace(tmp,output);std::error_code ec;fs::remove(tmp,ec);if(error&&error!=EEXIST)fileFailure("Cannot commit output file: "+utf8(path.wstring()),path,windowsError(error),true);}
 else if(int error=posix::replaceFile(tmp,output)){std::error_code ec;fs::remove(tmp,ec);fileFailure("Cannot commit output file: "+utf8(path.wstring()),path,windowsError(error),true);}
 #endif
}
void writeAtomic(const fs::path& path,std::span<const unsigned char> b,Commit commit){writeAtomic(path,[&](std::ostream& f){f.write(reinterpret_cast<const char*>(b.data()),std::streamsize(b.size()));},commit);}
void writeJson(const fs::path& path,const Json& j,Commit commit){auto s=j.dump(2);writeAtomic(path,std::span(reinterpret_cast<const unsigned char*>(s.data()),s.size()),commit);}
Json readJson(const fs::path& p){auto b=readFile(p);return Json::parse(b.begin(),b.end());}
// With stop, the data goes in 16 MB steps and the hash ends between them once stop is set (the module closing): the
// close then waits for one step, not a whole model's hash (the native loader's code validation of 2026-12-01, H4).
std::string hash(std::span<const unsigned char> b,const std::atomic_bool* stop){
#ifndef _WIN32
 if(stop&&stop->load())throw std::runtime_error("Model loading stopped: the map is changing");
 auto digest=posix::sha256(b);std::string s;for(auto c:digest){s.push_back("0123456789abcdef"[c>>4]);s.push_back("0123456789abcdef"[c&15]);}return s;
#else
 BCRYPT_ALG_HANDLE alg=nullptr;BCRYPT_HASH_HANDLE state=nullptr;unsigned char digest[32];
 if(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)<0)throw std::runtime_error("SHA256 unavailable");
 auto status=BCryptCreateHash(alg,&state,nullptr,0,nullptr,0,0);bool stopped=false;
 const size_t step=stop?16ull<<20:128ull<<20;
 for(size_t at=0;status>=0&&at<b.size();){
  if(stop&&stop->load()){stopped=true;break;}
  auto count=ULONG(std::min<size_t>(b.size()-at,step));status=BCryptHashData(state,const_cast<unsigned char*>(b.data()+at),count,0);at+=count;
 }
 if(status>=0&&!stopped)status=BCryptFinishHash(state,digest,32,0);if(state)BCryptDestroyHash(state);BCryptCloseAlgorithmProvider(alg,0);
 if(stopped)throw std::runtime_error("Model loading stopped: the map is changing");
 if(status<0)throw std::runtime_error("SHA256 failed");std::string s;for(auto c:digest){s.push_back("0123456789abcdef"[c>>4]);s.push_back("0123456789abcdef"[c&15]);}return s;
#endif
}
// The cleanup queue (cleanup.json) is read, changed and written back by up to four asset checks at once, by imports in
// the worker process and by a deletion: one at a time, or a lost update put a kept model's files back on the queue for
// the next start to delete (the native loader's code validation of 2026-12-01, H3). As the picked-models store does:
// a named mutex on Windows, flock on <cache>/cleanup.json.lock elsewhere; past ten seconds it goes ahead unlocked.
namespace {
#ifdef _WIN32
struct CleanupQueueLock{
 HANDLE mutex=CreateMutexW(nullptr,FALSE,L"Local\\ModelHotloader-cleanup-queue");bool owned=false;
 explicit CleanupQueueLock(const fs::path&){if(mutex){auto r=WaitForSingleObject(mutex,10000);owned=r==WAIT_OBJECT_0||r==WAIT_ABANDONED;}}
 ~CleanupQueueLock(){if(owned)ReleaseMutex(mutex);if(mutex)CloseHandle(mutex);}
 CleanupQueueLock(const CleanupQueueLock&)=delete;CleanupQueueLock& operator=(const CleanupQueueLock&)=delete;
};
#else
struct CleanupQueueLock{
 int fd=-1;bool owned=false;
 explicit CleanupQueueLock(const fs::path& cache){
  auto file=cache/L"cleanup.json.lock";std::error_code error;fs::create_directories(cache,error);
  fd=open(file.c_str(),O_RDWR|O_CREAT|O_CLOEXEC,0600);if(fd<0)return;
  for(int attempt=0;attempt<1000;attempt++){if(flock(fd,LOCK_EX|LOCK_NB)==0){owned=true;break;}std::this_thread::sleep_for(std::chrono::milliseconds(10));}
 }
 ~CleanupQueueLock(){if(owned)flock(fd,LOCK_UN);if(fd>=0)close(fd);}
 CleanupQueueLock(const CleanupQueueLock&)=delete;CleanupQueueLock& operator=(const CleanupQueueLock&)=delete;
};
#endif
}
void retainCacheFiles(const fs::path& cache,const std::vector<fs::path>& paths){
 CleanupQueueLock lock(cache);
 std::error_code error;auto queue=cache/L"cleanup.json";if(!fs::exists(queue,error)&&!error)return;auto pending=readJson(queue);Json keep=Json::array();
 for(auto& item:pending){auto path=fs::path(wide(item.get<std::string>())).lexically_normal();bool retained=false;
  for(auto& root:paths){auto relative=path.lexically_relative(root);retained|=!relative.empty()&&!relative.is_absolute()&&*relative.begin()!=L"..";}if(!retained)keep.push_back(item);
 }
 if(keep.size()==pending.size())return;
 // The game's scripts read the list too, and one that is open cannot always be removed: an empty one says the same.
 if(keep.empty()&&fs::remove(queue,error))return;
 writeJson(queue,keep);
}
// The file is written once. It used to be written anew at every load, by the client and the server of a hosted game and by
// several asset checks at once: whoever read it while another one replaced it could not, and the whole load failed.
void registerShortName(const fs::path& cache,const std::string& kind,const std::string& id){
 static std::mutex names;std::lock_guard lock(names);
 auto path=cache/L"names"/wide(kind)/wide(id.substr(0,16)+".json");writeJson(path,{{"id",id}},Commit::Once);
 // Detect a shortened-identifier collision before mounting any conflicting data.
 if(readJson(path).value("id","")!=id)throw std::runtime_error("Cache identifier collision; no existing data was overwritten");
 retainCacheFiles(cache,{path.lexically_relative(cache)});
}
bool validId(std::string_view s){return s.size()==64&&std::all_of(s.begin(),s.end(),[](char c){return (c>='0'&&c<='9')||(c>='a'&&c<='f');});}
// Texels past 4096 on an edge cost four times the memory and import time, so larger
// textures are scaled down, keeping the ratio (runtime.hpp MaxTextureEdge). The import
// option fullTextures keeps them, up to FullTextureEdge.
static bool fitTexture(const unsigned char* pixels,int& width,int& height,Bytes& scaled,int edge=MaxTextureEdge){
    if(width<=edge&&height<=edge)return false;
    double factor=double(edge)/std::max(width,height);
    int w=std::clamp(int(std::lround(width*factor)),1,edge),h=std::clamp(int(std::lround(height*factor)),1,edge);
    scaled.resize(size_t(w)*h*4);
    if(!stbir_resize_uint8_srgb(pixels,width,height,0,scaled.data(),w,h,0,STBIR_RGBA))throw std::runtime_error("Cannot scale down a large texture");
    width=w;height=h;return true;
}
// A PMX or PMD texture: a path relative to the model. It is `refused` when it is drive- or
// root-relative, an alternate data stream or, through any link, a denied place, and (since
// R19, review MH-01) when it leaves the model's import root: its folder, the tex and
// textures folders near it, or the Workshop item it came in (dependency_scope.hpp,
// Reach::Local); `elsewhere` says it was only that. ".." inside the root still works, as
// in 2.2. The sentences are part of the asset's identity: an absolute path keeps 2.2's.
static fs::path resolveTexture(const DependencyScope& scope,std::string path,bool& refused,bool& elsewhere){
    elsewhere=false;
    std::replace(path.begin(),path.end(),'\\','/');auto p=fs::path(wide(path));
#ifdef _WIN32
    if(p.is_absolute())throw std::runtime_error("Texture uses an absolute path: "+path);
#else
    // Read as Windows reads it (the models come from Windows): a drive with a folder, or a
    // share, is absolute (2.2's sentence); a leading separator or a bare drive letter is
    // relative to the current drive or folder, and refused.
    bool drive=path.size()>=2&&std::isalpha(static_cast<unsigned char>(path[0]))&&path[1]==':';
    if((drive&&path.size()>=3&&path[2]=='/')||path.starts_with("//"))throw std::runtime_error("Texture uses an absolute path: "+path);
    if(drive||path.starts_with("/")){refused=true;return (scope.folder()/p.relative_path()).lexically_normal();}
#endif
    auto file=(scope.folder()/p).lexically_normal();std::error_code error;
#ifndef _WIN32
    file=posix::matchCase(file);  // the model's letter case, as Windows ignores it
#endif
    elsewhere=scope.outside(path);
    refused=elsewhere||scope.locate(path).empty()||(fs::is_regular_file(ioPath(file),error)&&!scope.allows(file));
    return file;
}
static std::string outsideTexture(std::string path){std::replace(path.begin(),path.end(),'\\','/');return "Texture in a protected location: "+path;}
// A downloaded model must not pull an unrelated picture from the computer into the cache,
// where sharing the model would send it along (review MH-01).
static std::string elsewhereTexture(std::string path){std::replace(path.begin(),path.end(),'\\','/');return "Texture outside the model's folder was not read: "+path;}
// full: keep textures past 4096 (the fullTextures option); `large` is set when one is kept.
static std::string normalizeTexture(const Bytes& bytes,const std::string& name,const fs::path& cache,bool& alpha,std::vector<std::string>& warnings,bool full,bool& large){
    int width=0,height=0,channels=0;
    if(bytes.size()>INT_MAX)throw std::runtime_error("Texture exceeds the decoder's signed 32-bit input format: "+name);
    Bytes decoded;unsigned char* pixels=nullptr;
    std::unique_ptr<unsigned char,decltype(&stbi_image_free)> guard(nullptr,stbi_image_free);
    if(bytes.size()>4&&!memcmp(bytes.data(),"DDS ",4)){
#ifndef _WIN32
        decoded=decodeDds(bytes,width,height);pixels=decoded.data();
#else
        HRESULT initialized=CoInitializeEx(nullptr,COINIT_MULTITHREADED);struct Apartment{HRESULT hr;~Apartment(){if(SUCCEEDED(hr))CoUninitialize();}} apartment{initialized};
        using Microsoft::WRL::ComPtr;ComPtr<IWICImagingFactory> factory;ComPtr<IWICStream> stream;ComPtr<IWICBitmapDecoder> decoder;ComPtr<IWICBitmapFrameDecode> frame;ComPtr<IWICFormatConverter> converter;
        auto ok=[](HRESULT hr){if(FAILED(hr))throw std::runtime_error("Unsupported DDS texture (Windows codec supports BC1, BC2 and BC3)");};
        ok(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory)));ok(factory->CreateStream(&stream));ok(stream->InitializeFromMemory(const_cast<BYTE*>(bytes.data()),DWORD(bytes.size())));ok(factory->CreateDecoderFromStream(stream.Get(),nullptr,WICDecodeMetadataCacheOnDemand,&decoder));ok(decoder->GetFrame(0,&frame));UINT w=0,h=0;ok(frame->GetSize(&w,&h));if(!w||!h||uint64_t(w)*h*4>UINT_MAX)throw std::runtime_error("DDS dimensions exceed the Windows decoder format");width=int(w);height=int(h);
        ok(factory->CreateFormatConverter(&converter));ok(converter->Initialize(frame.Get(),GUID_WICPixelFormat32bppRGBA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom));decoded.resize(size_t(w)*h*4);ok(converter->CopyPixels(nullptr,w*4,UINT(decoded.size()),decoded.data()));pixels=decoded.data();
#endif
    }else{
        if(!stbi_info_from_memory(bytes.data(),int(bytes.size()),&width,&height,&channels)||width<1||height<1)throw std::runtime_error("Unsupported texture: "+name);
        guard.reset(stbi_load_from_memory(bytes.data(),int(bytes.size()),&width,&height,&channels,4));pixels=guard.get();if(!pixels)throw std::runtime_error("Cannot decode texture: "+name);
    }
    for(size_t i=3;i<size_t(width)*height*4;i+=4)if(pixels[i]<255){alpha=true;break;}
    Bytes scaled;const int sourceWidth=width,sourceHeight=height;
    if(fitTexture(pixels,width,height,scaled,full?FullTextureEdge:MaxTextureEdge)){
        guard.reset();decoded=Bytes();pixels=scaled.data();
        warnings.push_back("Large texture "+name+" ("+std::to_string(sourceWidth)+" x "+std::to_string(sourceHeight)+") was scaled down to "+std::to_string(width)+" x "+std::to_string(height)+"; the game shows no more detail than that.");
    }else if(std::max(width,height)>MaxTextureEdge)warnings.push_back("Large texture "+name+" ("+std::to_string(width)+" x "+std::to_string(height)+") was kept at full size; memory use and loading time are higher.");
    else if(bytes.size()>(64ull<<20))warnings.push_back("Large texture "+name+" ("+std::to_string(width)+" x "+std::to_string(height)+"). Import continues; memory use and loading time may be high.");
    // Only possible with `full`: without it every texture now fits in 4096.
    if(std::max(width,height)>MaxTextureEdge)large=true;
    Bytes png;auto callback=[](void* context,void* p,int n){auto& b=*static_cast<Bytes*>(context);auto src=static_cast<unsigned char*>(p);b.insert(b.end(),src,src+n);};
    if(!stbi_write_png_to_func(callback,&png,width,height,4,pixels,width*4))throw std::runtime_error("Texture encoding failed");auto id=hash(png);writeAtomic(cache/L"textures"/wide(id+".png"),png,Commit::Once);return id;
}
// The size in a cached PNG's header (stb_image_write writes IHDR first), without decoding it.
static bool pngSize(const fs::path& path,int& width,int& height){
 unsigned char h[24]{};
 if(readMaterialFile(path,h)<sizeof(h)||std::memcmp(h,"\x89PNG\r\n\x1a\n",8)||std::memcmp(h+12,"IHDR",4))return false;
 auto be=[&](int at){return uint32_t(h[at])<<24|uint32_t(h[at+1])<<16|uint32_t(h[at+2])<<8|uint32_t(h[at+3]);};
 uint32_t w=be(16),v=be(20);if(!w||!v||w>INT_MAX||v>INT_MAX)return false;width=int(w);height=int(v);return true;
}
// An asset imported with fullTextures that kept a texture past 4096 (importAsset).
static bool fullTextures(const Json& manifest){auto it=manifest.find("fullTextures");return it!=manifest.end()&&*it==true;}
// A cached manifest as loadAsset trusts it: version 1 or 2, its own id, the content address over the
// rest (the id replaced by sourceHash), a valid texture size option. StartSharedMaterialBuild builds
// from it too, so a manifest a script wrote into the cache is refused there (review finding 9).
static void checkManifestIdentity(const Json& manifest,const std::string& id){
 if(!validId(id))throw std::runtime_error("Invalid asset ID");
 if(!manifest.is_object()||(manifest.value("version",0)!=1&&manifest.value("version",0)!=2)||manifest.value("id",std::string())!=id)throw std::runtime_error("Cache version or ID mismatch");
 auto identity=manifest;identity["id"]=manifest.at("sourceHash");auto encoded=identity.dump();if(hash(std::span(reinterpret_cast<const unsigned char*>(encoded.data()),encoded.size()))!=id)throw std::runtime_error("Cached manifest checksum mismatch");
 if(manifest.contains("fullTextures")&&manifest.at("fullTextures")!=true)throw std::runtime_error("Cached texture size option is invalid");
}
// The manifest's per-material lists, "materials" and "textures": arrays of objects of one length. Read
// through nlohmann's const operator[], a missing key or an index past the end was undefined (a read out
// of bounds: review finding 9), so both are checked before either is indexed.
static std::pair<const Json&,const Json&> materialLists(const Json& manifest){
 const auto& materials=manifest.at("materials");const auto& textures=manifest.at("textures");
 if(!materials.is_array()||!textures.is_array()||materials.size()!=textures.size())throw std::runtime_error("Cached material list mismatch");
 for(auto& m:materials)if(!m.is_object())throw std::runtime_error("Cached material list mismatch");
 for(auto& t:textures)if(!t.is_object())throw std::runtime_error("Cached material list mismatch");
 return {materials,textures};
}
// Source-readable derivatives allow normal IMaterial/VMT editor workflows.
void prepareSourceMaterials(const fs::path& cache,const std::string& id){
 if(!validId(id))throw std::runtime_error("Invalid asset ID");
 auto manifest=readJson(cache/L"assets"/wide(id)/L"manifest.json");checkManifestIdentity(manifest,id);prepareSourceMaterials(cache,id,manifest);
}
void prepareSourceMaterials(const fs::path& cache,const std::string& id,const Json& manifest,const std::function<void(double,size_t,size_t)>& progress){
 auto directory=cache/L"assets"/wide(id),package=directory/L"materials-v5.gma";
 const auto lists=materialLists(manifest);const Json& materials=lists.first;const Json& textures=lists.second;
 registerShortName(cache,"assets",id);
 std::vector<fs::path> retained={fs::path(L"assets")/wide(id)};
 for(auto& t:textures)for(auto kind:{"base","sphere","toon"}){auto h=t.value(kind,"");if(validId(h))for(auto ext:{".png",".vtf",".full.vtf"})retained.push_back(fs::path(L"textures")/wide(h+ext));}
 retainCacheFiles(cache,retained);if(fs::is_regular_file(package))return;
 const bool keepFull=fullTextures(manifest);
 // Textures stay on disk until the package streams them: a model with dozens of
 // 4096 textures never holds them all, plus a packed copy, in memory.
 std::map<std::string,GmaEntry> files;
 for(size_t i=0;i<materials.size();i++){
  if(progress)progress(.45*double(i)/double(materials.size()),i,materials.size());
  auto& material=materials.at(i);auto& texture=textures.at(i);std::string base=texture.value("base","");auto at=place("material",int64_t(i),material.value("name",""));
  std::string texturePath="models/debug/debugwhite";
  if(validId(base)){
   // A texture an asset keeps past 4096 has its own derivative and engine path: a cache
   // from before 2.2 may hold the same image, whose derivative is scaled to 4096.
   int pngWidth=0,pngHeight=0;const bool full=keepFull&&pngSize(cache/L"textures"/wide(base+".png"),pngWidth,pngHeight)&&std::max(pngWidth,pngHeight)>MaxTextureEdge;
   registerShortName(cache,"textures",base);texturePath=(full?"mmd/tf/":"mmd/t/")+base.substr(0,16);auto derivative=cache/L"textures"/wide(base+(full?".full.vtf":".vtf"));
   if(!fs::is_regular_file(derivative)){
    // Only a PNG, through the PNG-only decoder (cache_png.hpp, review finding 6).
    int width=0,height=0;DecodedPng decoded;
    try{auto png=readFile(cache/L"textures"/wide(base+".png"));decoded=decodeCachedPng(png,base.substr(0,16)+".png");width=decoded.width;height=decoded.height;}
    catch(const ImportError&){throw;}catch(const std::exception&){decoded=DecodedPng();}
    if(!decoded.pixels)importFail("texture.derivative","Cannot create the Source texture of "+placeText(at)+": its cached image "+base.substr(0,16)+".png cannot be decoded",{{"where",Json::array({at})},{"texture",base},{"path",utf8((cache/L"textures"/wide(base+".png")).wstring())}});
    // Caches from before 2.2 hold textures larger than 4096.
    Bytes scaled;const unsigned char* pixels=decoded.pixels.get();if(fitTexture(pixels,width,height,scaled,full?FullTextureEdge:MaxTextureEdge))pixels=scaled.data();
    if(width>65535||height>65535)importFail("texture.derivative","Cannot create the Source texture of "+placeText(at)+": its image is "+std::to_string(width)+" x "+std::to_string(height)+" pixels, more than the VTF format holds",{{"where",Json::array({at})},{"texture",base}});
    // Mip levels follow the 80-byte header smallest first; each level is a 2x2
    // box filter of the one above, built in place.
    std::vector<std::pair<int,int>> levels{{width,height}};while(levels.back().first>1||levels.back().second>1)levels.push_back({std::max(1,levels.back().first/2),std::max(1,levels.back().second/2)});
    std::vector<size_t> offsets(levels.size());size_t size=80;for(size_t k=levels.size();k-->0;){offsets[k]=size;size+=size_t(levels[k].first)*levels[k].second*4;}
    Bytes vtf(size,0);auto put=[&]<class T>(size_t at,T value){std::memcpy(vtf.data()+at,&value,sizeof(T));};
    std::memcpy(vtf.data(),"VTF",3);put(4,uint32_t(7));put(8,uint32_t(2));put(12,uint32_t(80));put(16,uint16_t(width));put(18,uint16_t(height));put(20,uint32_t(texture.value("alpha",false)?0x2000:0));put(24,uint16_t(1));put(32,.5f);put(36,.5f);put(40,.5f);put(48,1.f);put(52,uint32_t(0));put(57,int32_t(-1));put(63,uint16_t(1));
    vtf[56]=uint8_t(levels.size());std::memcpy(vtf.data()+offsets[0],pixels,size_t(width)*height*4);decoded.pixels.reset();scaled=Bytes();
    for(size_t k=1;k<levels.size();k++){auto [w,h]=levels[k-1];auto [nw,nh]=levels[k];const unsigned char* prior=vtf.data()+offsets[k-1];unsigned char* next=vtf.data()+offsets[k];
     for(int y=0;y<nh;y++)for(int x=0;x<nw;x++)for(int c=0;c<4;c++){unsigned sum=0;for(int yy=0;yy<2;yy++)for(int xx=0;xx<2;xx++)sum+=prior[(size_t(std::min(h-1,y*2+yy))*w+std::min(w-1,x*2+xx))*4+c];next[(size_t(y)*nw+x)*4+c]=uint8_t(sum/4);}}
    writeAtomic(derivative,vtf,Commit::Once);
   }
   std::string path="materials/"+texturePath+".vtf";
   if(!files.contains(path)){
    unsigned char header[80]{};const auto size=readMaterialFile(derivative,header);
    auto damaged=[&]{importFail("texture.derivative","The cached Source texture of "+placeText(at)+" is damaged ("+base.substr(0,16)+".vtf); delete it and import again",{{"where",Json::array({at})},{"texture",base},{"path",utf8(derivative.wstring())}});};
    if(size<sizeof(header)||std::memcmp(header,"VTF\0",4)!=0)damaged();
    uint16_t width=0,height=0;std::memcpy(&width,header+16,2);std::memcpy(&height,header+18,2);uint64_t count=uint64_t(width)*height*4;
    if(!width||!height||count>size-sizeof(header))damaged();
    files[path].file=derivative;
   }
  }
  std::ostringstream vmt;vmt<<"VertexLitGeneric\n{\n";
  auto value=[&](const char* key,const std::string& v){vmt<<'"'<<key<<"\" \""<<v<<"\"\n";};
  value("$basetexture",texturePath);value("$model","1");value("$vertexcolor","1");value("$nocull",material.value("twoSided",false)?"1":"0");
  value("$translucent","0");value("$vertexalpha","0");value("$alphatest","1");value("$alphatestreference",".5");value("$allowalphatocoverage","1");
  value("$bumpmap","mmdhl/scmi/normal");value("$lightwarptexture","mmdhl/scmi/lightwarptexture");value("$halflambert","0");value("$phong","1");value("$phongboost","24");value("$phongalbedotint","1");value("$phongexponenttexture","mmdhl/scmi/phong_exp");value("$phongfresnelranges","[0 0 1]");value("$rimlight","1");value("$rimlightexponent","2");value("$rimlightboost","2");vmt<<"}\n";
  auto text=vmt.str();files["materials/"+materialPath(id,i,material.value("name",""))+".vmt"].data=Bytes(text.begin(),text.end());
 }
 const size_t count=materials.size();
 if(!progress){writeGma(package,files,"Model Hotloader materials "+id,{},Commit::Once);return;}
 progress(.45,count,count);
 writeGma(package,files,"Model Hotloader materials "+id,[&](uint64_t done,uint64_t total){progress(.45+.55*double(done)/double(std::max<uint64_t>(1,total)),count,count);},Commit::Once);
}
Json openSourceRegistry(const fs::path& path,std::string& setAside){
    setAside.clear();std::error_code ec;if(!fs::exists(ioPath(path),ec))return Json::object();
    Json registry;bool damaged=false;
    try{registry=readJson(path);damaged=!registry.is_object();}catch(const Json::exception&){damaged=true;}
    if(!damaged)return registry;
    // Every other model's source path is in it: kept for repair, never written over.
#ifdef _WIN32
    SYSTEMTIME t{};GetSystemTime(&t);wchar_t stamp[32];swprintf_s(stamp,L"%04u%02u%02u-%02u%02u%02u",t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond);
    for(int n=0;;n++){
        auto name=path.filename().wstring()+L".damaged-"+stamp+(n?L"-"+std::to_wstring(n):std::wstring());
        if(MoveFileExW(ioPath(path).c_str(),ioPath(path.parent_path()/name).c_str(),MOVEFILE_WRITE_THROUGH)){setAside=utf8(name);return Json::object();}
        auto error=GetLastError();if((error!=ERROR_ALREADY_EXISTS&&error!=ERROR_FILE_EXISTS)||n>=99)fileFailure("Cannot set aside the damaged source registry "+utf8(path.wstring()),path,error,true);
    }
#else
    auto now=std::time(nullptr);std::tm t{};gmtime_r(&now,&t);char stamp[32];std::snprintf(stamp,sizeof(stamp),"%04d%02d%02d-%02d%02d%02d",t.tm_year+1900,t.tm_mon+1,t.tm_mday,t.tm_hour,t.tm_min,t.tm_sec);
    for(int n=0;;n++){
        auto name=path.filename().string()+".damaged-"+stamp+(n?"-"+std::to_string(n):std::string());
        int error=posix::moveFileNoReplace(ioPath(path),ioPath(path.parent_path()/name));if(!error){setAside=name;return Json::object();}
        if(error!=EEXIST||n>=99)fileFailure("Cannot set aside the damaged source registry "+utf8(path.wstring()),path,windowsError(error),true);
    }
#endif
}
// ---- where Reload's source registries live (assets.hpp sourceRegistryPath; review finding 18) ----
namespace {
fs::path sourcesRoot(){
#ifdef _WIN32
 wchar_t value[32768];auto n=GetEnvironmentVariableW(L"MMDHL_SOURCES_DIR",value,32768);
 if(n>0&&n<32768)return fs::path(std::wstring(value,n));
#else
 if(auto value=std::getenv("MMDHL_SOURCES_DIR");value&&*value)return fs::path(value);
#endif
 return fileAccessStore().parent_path()/L"sources";
}
const wchar_t* registryName(SourceRegistry which){return which==SourceRegistry::Characters?L"characters.json":L"props.json";}
// A file of `folder` named `name`, or name-1, name-2... when that is taken.
fs::path freeName(const fs::path& folder,const std::wstring& name){
 std::error_code error;for(int n=0;;n++){auto path=folder/(n?name+L"-"+std::to_wstring(n):name);if(!fs::exists(ioPath(path),error)||n>=999)return path;}
}
// The registry `old` (in the cache, from before) into `target`: entries `target` lacks join it, an
// unreadable one is kept beside it as <target>.damaged-<old's name>, and so are the copies set aside
// beside `old` (<old>.damaged-<time>); then the old files go.
void moveRegistry(const fs::path& old,const fs::path& target){
 std::error_code error;auto folder=old.parent_path();const auto prefix=old.filename().wstring()+L".damaged-";
 std::vector<fs::path> aside;
 for(auto& entry:fs::directory_iterator(ioPath(folder),error)){std::error_code e;auto name=entry.path().filename().wstring();if(name.starts_with(prefix)&&entry.is_regular_file(e))aside.push_back(folder/name);}
 const bool present=fs::is_regular_file(ioPath(old),error);
 if(!present&&aside.empty())return;
 fs::create_directories(ioPath(target.parent_path()));
 if(present){
  auto bytes=readFile(old);Json moved;bool readable=false;
  try{moved=Json::parse(bytes.begin(),bytes.end());readable=moved.is_object();}catch(const Json::exception&){}
  if(readable){
   // What the registry there holds wins: it is newer. A damaged one is set aside first.
   std::string setAside;auto merged=openSourceRegistry(target,setAside);
   for(auto& [id,entry]:moved.items())if(!merged.contains(id))merged[id]=entry;
   writeJson(target,merged);
  }else writeAtomic(freeName(target.parent_path(),target.filename().wstring()+L".damaged-moved"),bytes);
  fs::remove(ioPath(old));
 }
 for(auto& copy:aside){
  auto bytes=readFile(copy);writeAtomic(freeName(target.parent_path(),target.filename().wstring()+L".damaged-"+copy.filename().wstring().substr(prefix.size())),bytes);
  fs::remove(ioPath(copy));
 }
}
}
fs::path sourceRegistryFolder(const fs::path& cache){
 auto path=ioPath(cache).wstring();
#ifdef _WIN32
 // One spelling for the module and the worker: no \\?\ prefix, no trailing separator, lowercase.
 if(path.starts_with(L"\\\\?\\UNC\\"))path=L"\\\\"+path.substr(8);else if(path.starts_with(L"\\\\?\\"))path=path.substr(4);
 while(path.size()>3&&(path.back()==L'\\'||path.back()==L'/'))path.pop_back();
 if(!path.empty())CharLowerBuffW(path.data(),DWORD(path.size()));
#else
 while(path.size()>1&&path.back()==L'/')path.pop_back();
#endif
 auto text=utf8(path);auto digest=hash(std::span(reinterpret_cast<const unsigned char*>(text.data()),text.size()));
 return sourcesRoot()/wide(digest.substr(0,16));
}
void moveSourceRegistries(const fs::path& cache){
 auto folder=sourceRegistryFolder(cache);
 moveRegistry(cache/L"sources.local.json",folder/registryName(SourceRegistry::Characters));
 moveRegistry(cache/L"static"/L"sources.local.json",folder/registryName(SourceRegistry::Props));
}
fs::path sourceRegistryPath(const fs::path& cache,SourceRegistry which){
 auto folder=sourceRegistryFolder(cache);auto file=folder/registryName(which);
 // Best effort: a registry from before that cannot move now is read again (and moved) next time.
 try{moveRegistry(which==SourceRegistry::Characters?cache/L"sources.local.json":cache/L"static"/L"sources.local.json",file);}catch(...){}
 return file;
}
std::string sourceRegistryDisplay(const fs::path& file){
 auto relative=file.lexically_relative(sourcesRoot());
 if(relative.empty()||*relative.begin()==L"..")return utf8(file.filename().wstring());
#ifdef _WIN32
 return "%LOCALAPPDATA%\\ModelHotloader\\sources\\"+utf8(relative.wstring());
#else
 return "~/.local/share/ModelHotloader/sources/"+utf8(relative.generic_wstring());
#endif
}
std::string recordSource(const fs::path& cache,SourceRegistry which,const std::string& id,const Json& entry){
 std::string setAside;
 try{
  auto path=sourceRegistryPath(cache,which);auto registry=openSourceRegistry(path,setAside);registry[id]=entry;writeJson(path,registry);
  return setAside.empty()?std::string():sourceRegistryDisplay(path.parent_path()/wide(setAside));
 }catch(const std::exception&){
  // The registry is in the player's profile: its path stays out of the message a script reads.
  importFail("io.write","Cannot save the list of the files your models came from (for Reload)",{{"why","Model Hotloader's list in its application data folder cannot be written"}});
 }
}
Json importAsset(const fs::path& source,const fs::path& cache,const Json& options,const fs::path& progress,CharacterConversion* character){
    // Every step has a code (stageCode) the addon names in the player's language; the
    // texture step also says which material it is on, for a failure or a crash report.
    const auto filename=utf8(source.filename().wstring());
    auto report=[&](const char* stage,const char* code,float value,const std::string& detail={},size_t current=0,size_t total=0){setImportStage(code);if(progress.empty())return;
        Json status={{"state","running"},{"stage",stage},{"stageCode",code},{"progress",value},{"filename",filename}};if(!detail.empty())status.update({{"detail",detail},{"current",current},{"total",total}});writeJson(progress,status);};
    report("Reading the file","read",.02f);auto raw=readFile(source);
    // VRM avatars become a PMX in memory with their embedded textures; spring
    // bones and licence metadata travel in the manifest (and so in its identity).
    // A .vrm is always a GLB: one that does not read as an avatar is converted anyway, so the
    // converter says why (cut off, broken JSON, no VRM extension) instead of "rename it".
    const bool vrmSource=!character&&(isVrmData(raw)||(
#ifdef _WIN32
    !lstrcmpiW(source.extension().c_str(),L".vrm")
#else
    posix::equalsIgnoreCase(source.extension().wstring(),L".vrm")
#endif
    &&raw.size()>=4&&!std::memcmp(raw.data(),"glTF",4)));
    std::map<std::string,Bytes> embedded;Json vrm,conversion;std::vector<std::string> converted;
    if(vrmSource){report("Converting VRM avatar","convert_vrm",.05f);auto sourceSha=hash(raw);auto result=convertVrm(raw,utf8(source.stem().wstring()));raw=std::move(result.pmx);embedded=std::move(result.textures);vrm=std::move(result.vrm);vrm["sourceSha256"]=sourceSha;converted=std::move(result.warnings);}
    // Characters in other formats arrive converted by the worker the same way (character_import.cpp).
    if(character){report("Converting the character","convert_character",.05f);conversion=std::move(character->conversion);conversion["sourceSha256"]=hash(raw);raw=std::move(character->pmx);embedded=std::move(character->textures);converted=std::move(character->warnings);}
    const bool embeddedSource=vrmSource||character;
    if(!embeddedSource&&(raw.size()<4||(std::memcmp(raw.data(),"PMX ",4)&&std::memcmp(raw.data(),"Pmd",3))))notCharacterFile(raw,source);
    report("Parsing skeleton, materials and physics","parse",.06f);
    auto model=parse(raw);for(auto& warning:converted)model->warnings.push_back(warning);if(vrmSource){ImportScope scope("Reading the VRM spring bones","vrm");model->springs=SpringSetup::fromManifest(vrm,*model);}
    if(character){model->springs=SpringSetup::fromManifest(conversion,*model);auto map=conversion.value("boneMap",Json::object());for(auto& [key,value]:map.items())model->conversionBoneMap[key]=value.get<int>();}
    Json manifest=model->info();manifest["version"]=2;if(vrmSource)manifest["vrm"]=vrm;if(character)manifest["conversion"]=conversion;for(auto& material:manifest["materials"])material.erase("path");manifest["sourceHash"]=hash(raw);manifest["textures"]=Json::array();
    std::map<std::wstring,std::pair<std::string,bool>> prepared;const DependencyScope scope(source.parent_path(),true,DependencyScope::Reach::Local);
    // The fullTextures option keeps textures past 4096 at full size, up to FullTextureEdge.
    auto fullOption=options.find("fullTextures");const bool full=fullOption!=options.end()&&*fullOption==true;bool largeKept=false;
    for(size_t i=0;i<model->materials.size();i++){auto& material=model->materials[i];Json textures;bool alpha=false;
        auto image=material.base.substr(material.base.find_last_of("/\\")+1);
        report("Preparing textures","textures",.1f+.52f*float(i)/std::max<size_t>(1,model->materials.size()),"Material "+std::to_string(i+1)+" of "+std::to_string(model->materials.size())+(material.name.empty()?std::string():" “"+cleanText(material.name)+"”")+(image.empty()?std::string():": "+cleanText(image)),i+1,model->materials.size());
        for(auto entry:std::array<std::pair<const char*,std::string>,3>{{{"base",material.base},{"sphere",material.sphere},{"toon",material.toon}}}){
            std::string id;bool localAlpha=false;if(!entry.second.empty())try{
                if(embeddedSource){auto found=embedded.find(entry.second);if(found==embedded.end())throw std::runtime_error("Missing embedded VRM texture "+entry.second);
                    auto key=L"vrm:"+wide(entry.second);auto existing=prepared.find(key);if(existing!=prepared.end()){id=existing->second.first;localAlpha=existing->second.second;}else{id=normalizeTexture(found->second,entry.second,cache,localAlpha,model->warnings,full,largeKept);prepared[key]={id,localAlpha};}
                    textures[entry.first]=id;if(std::string(entry.first)=="base")alpha=localAlpha;continue;}
                bool refused=false,elsewhere=false;auto file=resolveTexture(scope,entry.second,refused,elsewhere);
                if((refused||!fs::exists(file))&&std::string(entry.first)=="toon"){
                    // MMD's shared ramps normally live beside the executable in Data: only a
                    // file of that name there, never a link out of it or a denied place.
                    auto data=source.parent_path().parent_path().parent_path()/L"Data";auto name=entry.second;std::replace(name.begin(),name.end(),'\\','/');auto candidate=data/fs::path(wide(name)).filename();
                    if(DependencyScope(data,false).allows(candidate)){file=candidate;refused=false;}
                    else if(entry.second.starts_with("toon")){textures[entry.first]="";continue;}
                }
                if(refused)throw std::runtime_error(elsewhere?elsewhereTexture(entry.second):outsideTexture(entry.second));
                auto key=file.wstring();auto existing=prepared.find(key);if(existing!=prepared.end()){id=existing->second.first;localAlpha=existing->second.second;}else{id=normalizeTexture(readFile(file),utf8(file.filename().wstring()),cache,localAlpha,model->warnings,full,largeKept);prepared[key]={id,localAlpha};}
            }catch(const std::exception& e){model->warnings.push_back(e.what());}
            textures[entry.first]=id;if(std::string(entry.first)=="base")alpha=localAlpha;
        }
        textures["alpha"]=alpha;manifest["textures"].push_back(textures);
    }
    report("Saving to the cache","cache",.62f);
    // Only an asset that kept a texture past 4096 says so (prepareSourceMaterials keeps it at
    // full size): a model whose textures all fit has the same identity with or without the option.
    if(largeKept)manifest["fullTextures"]=true;
    manifest["warnings"]=model->warnings;auto identity=manifest.dump();auto id=hash(std::span(reinterpret_cast<const unsigned char*>(identity.data()),identity.size()));manifest["id"]=id;
    // The library lists a model by its manifest: written last, once every other step worked, so a
    // failed import leaves nothing to list. What this import created before failing goes again.
    auto directory=cache/L"assets"/wide(id);std::error_code exists;const bool fresh=!fs::exists(ioPath(directory/L"manifest.json"),exists);
    std::string setAside;Json fit;
    try{
     writeAtomic(directory/L"model.bin",raw);
     model->id=id;report("Preparing Source materials","materials",.62f);
     // Each material may make its Source texture (a PNG decoded, its mip levels built), then the package is written.
     prepareSourceMaterials(cache,id,manifest,[&](double fraction,size_t done,size_t total){
      report("Preparing Source materials","materials",.62f+.32f*float(fraction),done<total?"Material "+std::to_string(done+1)+" of "+std::to_string(total):std::string("Writing the materials package"),done,total);});
     // A damaged registry (Reload's source paths) must not block every import: it is set aside and a new one starts.
     setAside=recordSource(cache,SourceRegistry::Characters,id,{{"source",utf8(fs::absolute(source).wstring())},{"options",options}});
     report("Fitting native collision anatomy","fit",.94f);fit=prepareModelFit(*model,cache);
     writeJson(directory/L"manifest.json",manifest);
    }catch(...){
     if(fresh){std::error_code ec;fs::remove(ioPath(directory/L"manifest.json"),ec);fs::remove(ioPath(directory/L"materials-v5.gma"),ec);fs::remove(ioPath(directory/L"model.bin"),ec);fs::remove(ioPath(directory),ec);}
     throw;
    }
    // The fit stays outside the manifest (and so outside the asset's identity). A failed
    // one carries its facts as errorDetails too, like any import failure (the Lua reads either).
    if(!fit.value("ok",true)&&!fit.contains("errorDetails"))fit["errorDetails"]={{"missing",fit.value("missing",Json::array())}};
    Json result={{"state","complete"},{"asset",id},{"info",manifest},{"fit",fit}};
    if(!setAside.empty())result["registryBackup"]=setAside;
    return result;
}
Json importConverted(const fs::path& source,const fs::path& cache,const Json& options,const fs::path& progress,CharacterConversion&& converted){return importAsset(source,cache,options,progress,&converted);}
// ---- the memory a load in this process may take (runtime.hpp LoadBudget; R19, review MH-04) ----
namespace {
std::mutex loadBudgetLock;uint64_t loadBudgetHeld=0;std::atomic<uint64_t> loadBudgetLimit{0};
uint64_t freeMemory(){
#ifdef _WIN32
 MEMORYSTATUSEX status{};status.dwLength=sizeof(status);if(!GlobalMemoryStatusEx(&status))return 0;return std::min<uint64_t>(status.ullAvailPhys,status.ullAvailVirtual);
#else
 long pages=sysconf(_SC_AVPHYS_PAGES),size=sysconf(_SC_PAGE_SIZE);return pages>0&&size>0?uint64_t(pages)*uint64_t(size):0;
#endif
}
uint64_t fileBytes(const fs::path& path){std::error_code error;auto size=fs::file_size(ioPath(path),error);return error?0:uint64_t(size);}
uint64_t times(uint64_t bytes,uint64_t factor){return bytes>UINT64_MAX/factor?UINT64_MAX:bytes*factor;}
}
LoadBudget::LoadBudget(uint64_t bytes,const std::string& what){
 std::lock_guard lock(loadBudgetLock);
 auto simulated=loadBudgetLimit.load();auto limit=simulated?simulated:freeMemory()/2;
 // Where the free memory cannot be read nothing is refused, as before.
 if(limit&&(bytes>limit||loadBudgetHeld>limit-bytes))
  // An import error coded "memory": an asset check refused for it is "busy", never "invalid" (H3, module.cpp).
  importFail("memory",what+" needs about "+thousands((bytes>>20)+1)+" MB of memory to load, more than this computer has free for loading now ("+thousands(limit>>20)+" MB); close other programs or remove other models first");
 loadBudgetHeld+=bytes;held=bytes;
}
LoadBudget::~LoadBudget(){std::lock_guard lock(loadBudgetLock);loadBudgetHeld-=held;}
void LoadBudget::simulateLimit(uint64_t bytes){loadBudgetLimit=bytes;}
bool transientCheckFailure(std::exception_ptr failure){
 try{std::rethrow_exception(failure);}
 catch(const ImportError& e){return e.code=="memory"||(e.code.starts_with("io.")&&e.code!="io.missing");}
 catch(const std::bad_alloc&){return true;}
 catch(const std::system_error& e){
  for(auto c:{std::errc::permission_denied,std::errc::device_or_resource_busy,std::errc::resource_unavailable_try_again,
              std::errc::no_space_on_device,std::errc::not_enough_memory,std::errc::io_error,std::errc::no_lock_available,
              std::errc::too_many_files_open,std::errc::too_many_files_open_in_system,std::errc::interrupted,std::errc::timed_out})
  {
   if(e.code()==c)return true;
#ifndef _WIN32
   // The runtime and the game modules have separate static libstdc++
   // instances. errno categories from the caller can have a different
   // address even when they describe the same POSIX error.
   const std::string_view category=e.code().category().name();
   if((category=="generic"||category=="system")&&e.code().value()==static_cast<int>(c))return true;
#endif
  }
  return false;
 }
 catch(...){return false;}
}
// The textures a manifest names, each once, and which parts show one whose alpha has to be looked at.
struct CachedTexture {std::string hash;std::vector<size_t> parts;int width=0,height=0;};
static std::vector<CachedTexture> cachedTextures(const Json& textures){
 std::vector<CachedTexture> out;std::map<std::string,size_t> at;
 for(size_t i=0;i<textures.size();i++)for(auto key:{"base","sphere","toon"}){
  const auto h=textures.at(i).value(key,std::string());if(h.empty())continue;
  if(!validId(h))throw std::runtime_error("Invalid cached texture reference");
  auto [it,fresh]=at.emplace(h,out.size());if(fresh)out.push_back({h,{},0,0});
  if(std::string_view(key)=="base"&&textures.at(i).value("alpha",false))out[it->second].parts.push_back(i);
 }
 return out;
}
// What the alpha of one part's texture says of it (loadAsset): the triangles a texture morph moves, and then the mask.
struct PartAlpha {std::vector<unsigned> moved;std::shared_ptr<const AlphaPassMask> mask;};
std::shared_ptr<Model> loadAsset(const fs::path& cache,const std::string& id,const std::atomic_bool* stop){
    // The module is closing (a map change, the game quitting): the load ends at its next
    // step, so the close waits only for the step already running (R19, review MH-06).
    auto stopped=[stop]{if(stop&&stop->load())throw std::runtime_error("Model loading stopped: the map is changing");};
    if(!validId(id))throw std::runtime_error("Invalid asset ID");auto directory=cache/L"assets"/wide(id);const auto manifest=readJson(directory/L"manifest.json");checkManifestIdentity(manifest,id);
    // One entry per material of the model in both lists (review finding 9: a model with no materials and
    // a manifest naming one made the Source materials read past an empty list).
    const auto lists=materialLists(manifest);const Json& textures=lists.second;
    stopped();
    // The textures are checked against their hashes beside the reading of the model.
    auto files=cachedTextures(textures);
    auto texturePath=[&](const std::string& h){return cache/L"textures"/wide(h+".png");};
    SideJobs checks(files.size(),[&](size_t i){
        stopped();auto& t=files[i];const auto path=texturePath(t.hash);LoadBudget file(fileBytes(path),"A texture of this model");
        const auto png=readFile(path);if(hash(png,stop)!=t.hash)throw std::runtime_error("Cached texture checksum mismatch");
        // A PNG only, through the PNG-only decoder (cache_png.hpp, review finding 6).
        if(!t.parts.empty()&&!pngHeader(png,t.width,t.height))throw std::runtime_error("Cannot inspect cached texture alpha");
    },sideHelpers());
    // The file, nanoem's objects and the model's own copies are all held at once: checked before any of it is read.
    // Refused while the textures hold some of the memory, it is asked for again when they are done.
    std::optional<LoadBudget> budget;const auto needed=times(fileBytes(directory/L"model.bin"),LoadBudget::LoadExpansion);
    try{budget.emplace(needed,"This model");}catch(const ImportError&){checks.finish();budget.emplace(needed,"This model");}
    auto raw=readFile(directory/L"model.bin");stopped();if(hash(raw,stop)!=manifest.at("sourceHash"))throw std::runtime_error("Cached model checksum mismatch");auto model=parse(raw);stopped();model->id=id;for(auto& warning:manifest.value("warnings",std::vector<std::string>{}))if(std::find(model->warnings.begin(),model->warnings.end(),warning)==model->warnings.end())model->warnings.push_back(warning);
    if(manifest.contains("vrm"))model->springs=SpringSetup::fromManifest(manifest["vrm"],*model);
    else if(manifest.contains("conversion")){
        auto& conversion=manifest["conversion"];model->springs=SpringSetup::fromManifest(conversion,*model);
        // The converter's bone assignment is the fitter's default for this asset; check it like any cached index.
        auto map=conversion.value("boneMap",Json::object());if(!map.is_object())throw std::runtime_error("Cached conversion map is invalid");
        for(auto& [key,value]:map.items()){if(!mappedSlotKey(key)||!value.is_number_integer()||value.get<int64_t>()<-1||value.get<int64_t>()>=int64_t(model->bones.size()))throw std::runtime_error("Cached conversion map is invalid");model->conversionBoneMap[key]=value.get<int>();}
    }
    if(textures.size()!=model->materials.size()||lists.first.size()!=model->materials.size())throw std::runtime_error("Cached material count mismatch");
    for(size_t i=0;i<model->materials.size();i++){auto& t=textures.at(i);auto& m=model->materials[i];m.base=t.value("base",std::string());m.sphere=t.value("sphere",std::string());m.toon=t.value("toon",std::string());m.alphaTexture=t.value("alpha",false);}
    checks.finish();
    // Cached manifests remain immutable. Classify their decoded base alpha at
    // load time so cutout hair writes depth, while authored sheer fabric/glass
    // still blends. Count meaningful coverage rather than empty atlas space.
    // The RTX Remix renderer (renderer.cpp) also needs what the materials' 0.5
    // alpha test removes, sampled where each triangle maps (corners, edge
    // midpoints and centre), not over the whole texture: atlases pad the regions
    // a part uses with transparent texels (Furina's socks: 7 % of an 8192 atlas
    // passes, 99 % where they map). A triangle with no passing sample is cut
    // away (cutoutTriangles 0), and alphaCoverage is the area-weighted passing
    // share of the part's remaining triangles, 0 when none remains. Near-empty
    // shells (a body copy that keeps only the gloves) then lose their empty
    // triangles instead of being drawn blended over the whole body.
    // A texture (UV) morph slides UVs across an atlas: Ruan Mei's stockings change
    // style by moving to another column, transparent at rest over the legs. Rest
    // UVs cannot decide for triangles a UV morph moves; they stay in, and the
    // renderer cuts them at each instance's current UVs with their texture's pass
    // mask (kept only for such parts) by the same rule (cutout.hpp). Coverage is
    // still measured at rest, over every triangle, exactly as before. Whether such
    // a part blends is decided once for all instances, so it also weighs the styles
    // its texture morphs show (uvMorphCoverage): one a morph makes opaque keeps the test.
    // Soft alpha: MMD blends every material, so partly transparent texels show partly
    // see-through there (a sheer ribbon's fill, a tulle skirt fading out to its hem,
    // lenses, blush) while the test draws them opaque or removes them. Triangles that
    // cover such a texel away from antialiased cutout edges anywhere in their UV
    // footprint (cutout.hpp softFootprint; softSamples for one smaller than a texel)
    // are listed in softTriangles at rest UVs and moved after their part's firm ones
    // (groupSoftTriangles); the renderer blends each of their texels once (Source after
    // alpha-testing their opaque core, RTX Remix instead of the test). Parts a UV morph
    // moves are left to the test.
    // One job for each texture with alpha. A job writes to its own parts and to the entries of their
    // triangles, which belong to no other part, so several can run at once.
    std::erase_if(files,[](const CachedTexture& t){return t.parts.empty();});
    const size_t triangles=model->indices.size()/3;
    if(!files.empty())model->cutoutTriangles.assign(triangles,1);
    std::vector<uint8_t> uvMoved;std::vector<std::vector<std::pair<unsigned,std::array<float,2>>>> uvMorphs;
    if(!files.empty())for(size_t m=0;m<model->morphs.size();m++)if(nanoemModelMorphGetType(model->morphs[m])==NANOEM_MODEL_MORPH_TYPE_TEXTURE){
        std::vector<std::pair<unsigned,std::array<float,2>>> offsets;
        for(const auto& o:model->uvOffsets[m])if(o.u!=0||o.v!=0){if(uvMoved.empty())uvMoved.assign(model->vertices.size(),0);uvMoved[o.vertex]=1;offsets.push_back({o.vertex,{o.u,o.v}});}
        if(!offsets.empty())uvMorphs.push_back(std::move(offsets));}
    // The materials archive holds the pixels of the PNG as they are: reading them there costs far less than decoding.
    // A picture of another size there was scaled down and is not the PNG's. A new model has no archive yet.
    const PlacedFile archive(directory/L"materials-v5.gma");const auto pictures=files.empty()?std::map<std::string,ArchivedPicture>{}:archivedPictures(archive);
    std::vector<uint8_t> softTriangles(files.empty()?0:triangles,0),solidTriangles(softTriangles);std::vector<PartAlpha> found(model->materials.size());
    SideJobs alpha(files.size(),[&](size_t job){
        stopped();const auto& texture=files[job];const int w=texture.width,h=texture.height;
        std::unique_ptr<unsigned char[]> archived;DecodedPng decoded;const unsigned char* pixels=nullptr;
        // The pixels and the masks made from them.
        LoadBudget held(times(uint64_t(w)*uint64_t(h),8),"A texture of this model");
        for(bool full:{false,true})if(auto it=pictures.find(archivedPath(texture.hash,full));!pixels&&it!=pictures.end()&&it->second.width==w&&it->second.height==h){archived=readPicture(archive,it->second);pixels=archived.get();}
        if(!pixels){
            const auto path=texturePath(texture.hash);LoadBudget file(fileBytes(path),"A texture of this model");
            const auto png=readFile(path);
            try{decoded=decodeCachedPng(png,texture.hash.substr(0,16)+".png");}catch(const std::exception&){throw std::runtime_error("Cannot inspect cached texture alpha");}
            if(decoded.width!=w||decoded.height!=h)throw std::runtime_error("Cannot inspect cached texture alpha");
            pixels=decoded.pixels.get();
        }
        size_t visible=0,soft=0;for(size_t k=3;k<size_t(w)*h*4;k+=4){auto a=pixels[k];visible+=a>8;soft+=a>8&&a<247;}
        auto mask=std::make_shared<const AlphaPassMask>(pixels,w,h);
        std::optional<SoftMask> softMask;if(soft)softMask.emplace(pixels,w,h);
        std::vector<std::array<float,2>> offset;
        // The sizes of the texture a triangle without a hole is judged by, and each texture's share of what one model may cost.
        const AlphaLevels sizes(*mask,pixels);uint64_t solidWork=CutWorkLimit-CutWorkLimit/files.size();
        for(auto index:texture.parts){
            auto& material=model->materials[index];material.translucentTexture=visible>0&&soft>visible/10;auto& part=found[index];
            material.alphaCoverage=partCoverage(*model,material,*mask,[&](unsigned v){return model->vertices[v].uv;},[&](size_t t,int hits){
                // At rest, also where a morph moves the texture: the draw keeps its alpha test either way.
                const auto* corner=&model->indices[t*3];
                if(hits==7&&neverCut(sizes,model->vertices[corner[0]].uv,model->vertices[corner[1]].uv,model->vertices[corner[2]].uv,solidWork))solidTriangles[t]=1;
                bool moved=!uvMoved.empty()&&(uvMoved[model->indices[t*3]]||uvMoved[model->indices[t*3+1]]||uvMoved[model->indices[t*3+2]]);
                if(moved)part.moved.push_back(unsigned(t));else if(!hits)model->cutoutTriangles[t]=0;});
            if(part.moved.empty()){
                double softArea=0,shownArea=0;
                for(size_t t=material.first;t+2<size_t(material.first)+material.count&&t+2<model->indices.size();t+=3){
                    const auto& a=model->vertices[model->indices[t]];const auto& b=model->vertices[model->indices[t+1]];const auto& d=model->vertices[model->indices[t+2]];
                    int shown=0,samples=softSamples(pixels,w,h,a.uv,b.uv,d.uv,&shown);
                    double weight=std::max(double((b.position-a.position).cross(d.position-a.position).length())*.5,1e-12);
                    softArea+=weight*samples/7;shownArea+=weight*shown/7;
                    if(!samples&&!(softMask&&softFootprint(*softMask,a.uv,b.uv,d.uv)))continue;
                    softTriangles[t/3]=1;material.softTriangles++;
                }
                material.softCoverage=shownArea>0?float(softArea/shownArea):0.f;
                continue;
            }
            material.dynamicCutout=true;part.mask=mask;
            // One texture morph at a time, at quarter steps (an atlas slide shows a style per step).
            if(offset.empty())offset.assign(model->vertices.size(),{0.f,0.f});
            for(auto& morph:uvMorphs){
                for(auto& [v,o]:morph){offset[v][0]+=o[0];offset[v][1]+=o[1];}
                bool moves=false;for(size_t k=material.first;!moves&&k<size_t(material.first)+material.count&&k<model->indices.size();k++){const auto& o=offset[model->indices[k]];moves=o[0]!=0||o[1]!=0;}
                if(moves)for(float weight:{.25f,.5f,.75f,1.f})material.uvMorphCoverage=std::max(material.uvMorphCoverage,partCoverage(*model,material,*mask,
                    [&](unsigned v){const auto& r=model->vertices[v].uv;return std::array<float,2>{r[0]+offset[v][0]*weight,r[1]+offset[v][1]*weight};},[](size_t,int){}));
                for(auto& [v,o]:morph)offset[v]={0.f,0.f};
            }
        }
    },sideHelpers());
    alpha.finish();
    bool anySoft=false;
    for(size_t i=0;i<found.size();i++){
        anySoft|=model->materials[i].softTriangles>0;model->uvCutoutTriangles.insert(model->uvCutoutTriangles.end(),found[i].moved.begin(),found[i].moved.end());
        if(found[i].mask){model->cutoutMasks.resize(model->materials.size());model->cutoutMasks[i]=found[i].mask;}
    }
    if(anySoft)model->softTriangles=std::move(softTriangles);
    if(std::find(solidTriangles.begin(),solidTriangles.end(),uint8_t(1))!=solidTriangles.end())model->solidTriangles=std::move(solidTriangles);
    std::sort(model->uvCutoutTriangles.begin(),model->uvCutoutTriangles.end());
    groupSoftTriangles(*model);
    for(auto soft:model->softTriangles)model->firmTriangles.push_back(soft?0:1);
    stopped();prepareSourceMaterials(cache,id);stopped();prepareModelFit(*model,cache);
    releaseParsedGeometry(*model); // the last to read the file's own vertices were the lines above
    return model;
}
std::string describeAsset(const Model& m){
    auto info=m.info();
    // Classified at load, so outside the manifest and the asset's identity.
    for(size_t i=0;i<m.materials.size()&&i<info["materials"].size();i++)info["materials"][i]["softTriangles"]=m.materials[i].softTriangles;
    // Each bone's rigid body, for the pose window (ADR 0376): 0 none, 1 one that follows the bone, 2 one the physics moves.
    // Here, not in Model::info(): an asset's identity is a hash of that manifest.
    const auto body=boneBodyKinds(m);
    for(size_t i=0;i<body.size()&&i<info["boneList"].size();i++)info["boneList"][i]["body"]=body[i];
    return info.dump();
}
// The pool can outlive the client module while a server still uses this runtime. Both the
// callback and the destruction of its captures must stay in the same binary as the pool.
void retireModel(std::shared_ptr<Model> model){
    enqueueBackground([model=std::move(model)]() mutable {model.reset();});
}
void trimModels(ModelPool& pool){
    constexpr size_t Small=32768,Characters=8,SmallVertices=262144;
    size_t characters=0,vertices=0;
    for(const auto& [id,model]:pool){const auto n=model->vertices.size();if(n<Small)vertices+=n;else ++characters;}
    auto dropped=std::make_shared<std::vector<std::shared_ptr<Model>>>();
    for(auto it=pool.begin();it!=pool.end()&&(characters>Characters||vertices>SmallVertices);) {
        const auto n=it->second->vertices.size();
        if(it->second.use_count()>1||(n<Small?vertices<=SmallVertices:characters<=Characters)){++it;continue;}
        if(n<Small)vertices-=n;else --characters;
        dropped->push_back(std::move(it->second));
        it=pool.erase(it);
    }
    if(!dropped->empty())enqueueBackground([dropped]{dropped->clear();});
}
void layOutVertices(const Model& model,bool hardware){
    InlinePhysicsScope alone;
    // What the client will draw from: the hardware plan, under RTX Remix the packed layout, or neither without AVX2 (Instance::streams).
    if(!hardware&&avx2FmaAvailable()){model.streamLayout();return;}
    model.skinLayout();
    if(hardware)model.gpuSkin();
}
std::shared_ptr<Model> prepareAsset(const fs::path& cache,const std::string& id,bool drawn,const std::atomic_bool* stop,bool hardware){
    auto model=loadAsset(cache,id,stop);
    model->described=describeAsset(*model);
    if(drawn&&!(stop&&stop->load())){layOutVertices(*model,hardware);life::faceOf(*model);}
    return model;
}
// The client and the server of a hosted game are two modules over this library, each with its own Lua and its own end. Here
// they meet: whoever comes second waits for the load of the first, or takes the model the other still holds. When
// the one that loads closes, the one that waits begins anew, so neither depends on the other.
namespace {
struct SharedLoad {std::weak_ptr<Model> model;bool loading=false;};
std::mutex sharedLock;std::condition_variable sharedDone;std::map<std::pair<fs::path,std::string>,SharedLoad> sharedLoads;
}
std::shared_ptr<Model> sharedAsset(const fs::path& cache,const std::string& id,bool drawn,const std::atomic_bool* stop,bool hardware){
    auto closing=[stop]{return stop&&stop->load();};
    const auto key=std::pair(cache,id);std::shared_ptr<Model> model;
    {std::unique_lock lock(sharedLock);
     std::erase_if(sharedLoads,[](const auto& entry){return !entry.second.loading&&entry.second.model.expired();});
     for(;;){
      auto& load=sharedLoads[key];
      if((model=load.model.lock()))break;
      if(!load.loading){load.loading=true;break;}
      sharedDone.wait_for(lock,std::chrono::milliseconds(20));
      if(closing())throw std::runtime_error("Model loading stopped: the map is changing");
     }}
    if(!model){
        auto over=[&](const std::shared_ptr<Model>& loaded){{std::lock_guard lock(sharedLock);auto& load=sharedLoads[key];load.loading=false;load.model=loaded;}sharedDone.notify_all();};
        try{model=loadAsset(cache,id,stop);model->described=describeAsset(*model);}catch(...){over({});throw;}
        over(model);
    }
    if(drawn&&!closing()){layOutVertices(*model,hardware);life::faceOf(*model);}
    // A pointer of the caller's own over the model: how many hold it is then what this realm alone holds (trimModels).
    return std::shared_ptr<Model>(model.get(),[model](Model*) mutable {model.reset();});
}
bool ReadAhead::done(const fs::path& path){
    if(seen.contains(path))return true;
    if(!reading||reading->path!=path) {
        drop();
        reading=std::make_shared<Reading>();reading->path=path;
        work=std::async(std::launch::async,[job=reading] {
            std::ifstream in(job->path,std::ios::binary);
            std::vector<char> part(size_t(1)<<18);
            while(in&&!job->stop)in.read(part.data(),std::streamsize(part.size()));
        });
    }
    if(work.wait_for(std::chrono::seconds(0))!=std::future_status::ready)return false;
    drop();seen.insert(path);return true;
}
// Waits for a quarter of a megabyte at most.
void ReadAhead::drop(){if(reading)reading->stop=true;if(work.valid())work.wait();work={};reading.reset();}
#ifdef _WIN32
static bool plainDirectory(const fs::path& path){auto attributes=GetFileAttributesW(path.c_str());return attributes!=INVALID_FILE_ATTRIBUTES&&(attributes&FILE_ATTRIBUTE_DIRECTORY)&&!(attributes&FILE_ATTRIBUTE_REPARSE_POINT);}
#else
static bool plainDirectory(const fs::path& path){return posix::plainDirectory(path);}
#endif
size_t sweepJobFolders(const fs::path& cache,std::chrono::hours age){
 std::error_code error;auto jobs=cache/L"jobs";if(!plainDirectory(jobs))return 0;auto cutoff=fs::file_time_type::clock::now()-age;size_t removed=0;
 for(auto& entry:fs::directory_iterator(jobs,error)){std::error_code e;auto time=entry.last_write_time(e);if(!e&&time<cutoff&&plainDirectory(entry.path())&&fs::remove_all(entry.path(),e)>0&&!e)removed++;}
 return removed;
}
// Only generated cache files are eligible. Resolve and check every path before
// deletion; never follow a junction/symlink out of the cache or touch sources.
Json deleteAssets(const fs::path& cache,const std::vector<std::string>& ids){
 std::set<std::string> selected(ids.begin(),ids.end()),textures,used;
 for(auto& id:selected)if(!validId(id))throw std::runtime_error("Invalid asset ID for deletion");
 auto root=fs::weakly_canonical(cache);std::set<fs::path> paths;
 auto checked=[&](const fs::path& relative){
  if(relative.empty()||relative.is_absolute())throw std::runtime_error("Invalid cache cleanup path");
  static const std::set<std::wstring> allowed={L"assets",L"textures",L"fits",L"rigs",L"library",L"fit_overrides",L"names",L"jobs"};
  if(!allowed.contains(relative.begin()->wstring()))throw std::runtime_error("Invalid cache cleanup directory");
  for(auto& part:relative)if(part==L"..")throw std::runtime_error("Cache cleanup cannot traverse parents");
  auto path=root/relative,resolved=fs::weakly_canonical(path);auto rel=resolved.lexically_relative(root);
  if(rel.empty()||rel.is_absolute()||*rel.begin()==L"..")throw std::runtime_error("Cache cleanup escaped its directory");
#ifdef _WIN32
  auto current=root;for(auto& part:relative){current/=part;auto attr=GetFileAttributesW(current.c_str());if(attr!=INVALID_FILE_ATTRIBUTES&&(attr&FILE_ATTRIBUTE_REPARSE_POINT))throw std::runtime_error("Cache cleanup will not follow a junction or symlink");}
#else
  auto current=root;for(auto& part:relative){current/=part;if(posix::isSymlink(current))throw std::runtime_error("Cache cleanup will not follow a junction or symlink");}
#endif
  return path;
 };
 std::function<void(fs::path)> collect=[&](fs::path relative){auto path=checked(relative);if(!fs::exists(path))return;paths.insert(relative);if(fs::is_directory(path))for(auto& e:fs::directory_iterator(path))collect(relative/e.path().filename());};
 // From the queue's read to its last write (H3, CleanupQueueLock above).
 CleanupQueueLock lock(cache);
 auto queue=cache/L"cleanup.json";
 if(fs::exists(queue))for(auto& entry:readJson(queue)){auto relative=fs::path(wide(entry.get<std::string>()));checked(relative);paths.insert(relative);}
 // One unreadable manifest must not block every deletion. Its textures are
 // unknown, so no texture is collected for it (a selected one may leak its own).
 // At a start nothing is selected, only what the last session could not delete is finished: no manifest, fit or rig matters then.
 size_t unreadable=0;
 if(!selected.empty()&&fs::exists(cache/L"assets"))for(auto& entry:fs::directory_iterator(cache/L"assets")){
  auto id=utf8(entry.path().filename().wstring());if(!validId(id)||!fs::exists(entry.path()/L"manifest.json"))continue;
  std::set<std::string> refs;
  try{auto manifest=readJson(entry.path()/L"manifest.json");
   for(auto& material:manifest.value("textures",Json::array()))for(auto key:{"base","sphere","toon"}){auto ref=material.value(key,"");if(validId(ref))refs.insert(ref);}
  }catch(const std::exception&){unreadable++;continue;}
  (selected.contains(id)?textures:used).insert(refs.begin(),refs.end());
 }
 for(auto& id:selected){collect(fs::path(L"assets")/wide(id));collect(fs::path(L"library")/wide(id+".json"));collect(fs::path(L"fit_overrides")/wide(id+".json"));collect(fs::path(L"names/assets")/wide(id.substr(0,16)+".json"));collect(fs::path(L"names/assets")/wide(id.substr(0,16)+"-materials-v5.gma"));}
 for(auto& id:textures)if(!used.contains(id)){for(auto ext:{".png",".vtf",".full.vtf",".png.share2"})collect(fs::path(L"textures")/wide(id+ext));collect(fs::path(L"names/textures")/wide(id.substr(0,16)+".json"));}
 for(auto dir:{L"fits",L"rigs",L"jobs"})if(!selected.empty()&&fs::exists(cache/dir))for(auto& entry:fs::directory_iterator(cache/dir)){
  auto path=entry.is_directory()?entry.path()/(std::wstring(dir)==L"rigs"?L"rig.json":L"status.json"):entry.path();if(path.extension()!=L".json"||!fs::exists(path))continue;
  Json metadata;try{metadata=readJson(path);}catch(...){continue;}auto asset=metadata.contains("fit")?metadata["fit"].value("asset",""):metadata.value("asset","");if(selected.contains(asset)){collect(fs::path(dir)/entry.path().filename());if(std::wstring(dir)==L"rigs"){collect(fs::path(L"names/rigs")/wide(metadata.value("key","").substr(0,16)+".json"));collect(fs::path(L"names/rigs")/wide(metadata.value("key","").substr(0,16)+"-carrier.gma"));}}
 }
 // Their source paths go from Reload's registry (outside the cache, sourceRegistryPath). One that cannot be
 // read or written blocks no deletion, and its error, which would name a folder of the player's profile, stays here.
 if(!selected.empty())try{auto registryPath=sourceRegistryPath(cache,SourceRegistry::Characters);std::error_code exists;
  if(fs::is_regular_file(ioPath(registryPath),exists)){auto registry=readJson(registryPath);if(registry.is_object()){for(auto& id:selected)registry.erase(id);writeJson(registryPath,registry);}}}catch(const std::exception&){}
 // Persist intent before touching mounted files. Windows may hold an archive
 // open until game exit; the next client startup finishes these exact paths.
 auto save=[&](const auto& entries){Json list=Json::array();for(auto& relative:entries)list.push_back(utf8(relative.generic_wstring()));writeJson(queue,list);};
 save(paths);std::vector<fs::path> ordered(paths.begin(),paths.end());std::sort(ordered.begin(),ordered.end(),[](auto& a,auto& b){return a.native().size()>b.native().size();});
 uint64_t bytes=0;size_t removed=0;std::vector<fs::path> pending;
 for(auto& relative:ordered){auto path=checked(relative);std::error_code ec;auto size=fs::is_regular_file(path,ec)?fs::file_size(path,ec):0;ec.clear();bool done=fs::remove(path,ec);if(ec)pending.push_back(relative);else if(done){bytes+=size;removed++;}}
 save(pending);if(std::error_code open;pending.empty())fs::remove(queue,open); // one the scripts have open stays, empty
 return {{"removedFiles",removed},{"removedBytes",bytes},{"pendingFiles",pending.size()},{"unreadableManifests",unreadable}};
}
} // namespace mmd
