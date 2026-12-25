// The files of the cache that several threads and processes read and make at the same time: the client and the server of a
// hosted game load one character at the same moment, up to four asset checks run beside them, and imports in a process of
// their own. A load must not fail because another one is at the same file.
#include "runtime.hpp"
#include "assets.hpp"
#include "import_error.hpp"
#include "rig.hpp"
#include "sharing.hpp"
#include <atomic>
#include <chrono>
#include <fstream>
#include <iostream>
#include <thread>
#ifdef _WIN32
#include <windows.h>
#endif
using namespace mmd;
using namespace std::chrono_literals;
static int failed=0;
static void check(bool ok,const std::string& label){std::cout<<(ok?"PASS ":"FAIL ")<<label<<"\n";failed+=!ok;}
// Runs f on so many threads at once and gives what the first failure says.
template<class F> static std::string together(int threads,F&& f){
 std::mutex lock;std::string first;std::atomic<int> ready=0;std::vector<std::thread> all;
 for(int i=0;i<threads;i++)all.emplace_back([&,i]{ready++;while(ready<threads)std::this_thread::yield();try{f(i);}catch(const std::exception& e){std::lock_guard held(lock);if(first.empty())first=e.what();}});
 for(auto& t:all)t.join();return first;
}
template<class F> static std::string failure(F&& f){try{f();}catch(const std::exception& e){return e.what();}return {};}
static void report(const std::string& why,const std::string& label){if(!why.empty())std::cout<<"  "<<why<<"\n";check(why.empty(),label);}
int main(){
 const auto root=fs::absolute("test-output/shared-cache");fs::remove_all(root);
 try{
  const auto cache=root/"cache";auto import=[&](const char* file){return importAsset(fs::absolute(file),cache,Json::object()).at("asset").get<std::string>();};
  const auto id=import("tests/fixtures/native-cutout-ribbon.pmx"),other=import("tests/fixtures/textured21.pmx");
  report(together(4,[&](int){for(int i=0;i<60;i++)loadAsset(cache,id);}),"one character loaded by four threads again and again");
  report(together(4,[&](int n){for(int i=0;i<60;i++)loadAsset(cache,n%2?id:other);}),"two characters beside each other");

  // The short name is written once and left alone; another id under it is refused and nothing is overwritten.
  const auto name=cache/"names"/"assets"/(id.substr(0,16)+".json");const auto before=fs::last_write_time(name);const auto text=readFile(name);
  std::this_thread::sleep_for(30ms);registerShortName(cache,"assets",id);check(fs::last_write_time(name)==before&&readFile(name)==text,"a short name that is there is not written again");
  fs::remove(name);report(together(4,[&](int){registerShortName(cache,"assets",id);}),"a missing one is made by whoever comes first");check(readFile(name)==text,"with the same content");
  const auto stranger=id.substr(0,16)+std::string(48,'0');check(failure([&]{registerShortName(cache,"assets",stranger);}).find("collision")!=std::string::npos&&readFile(name)==text,"another id of the same short name is refused");

  // Somebody replaces a file all the time, as another process does: it can be read all the same.
  const auto busy=root/"busy.json";writeJson(busy,{{"n",0}});std::atomic_bool stop=false;std::string writer;
  std::thread replacing([&]{writer=failure([&]{for(int i=1;!stop;i++)writeJson(busy,{{"n",i}});});});
  report(together(3,[&](int){for(int i=0;i<1500;i++)readJson(busy).at("n").get<int>();}),"a file is read while it is replaced again and again");stop=true;replacing.join();report(writer,"and the readers do not hold up the one who replaces it");
  check(failure([&]{readFile(root/"nothing");}).find("Cannot read")!=std::string::npos,"a file that is not there is still named at once");
#ifdef _WIN32
  {// Held by a program that shares nothing for a moment: waited for. Held for good: said to be in use.
   auto hold=[&]{return CreateFileW(ioPath(busy).c_str(),GENERIC_READ,0,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);};
   auto held=hold();std::thread letting([&]{std::this_thread::sleep_for(60ms);CloseHandle(held);});report(failure([&]{readFile(busy);}),"a file in use for a moment is waited for");letting.join();
   held=hold();std::string code;const auto began=std::chrono::steady_clock::now();try{readFile(busy);}catch(const ImportError& e){code=e.code;}CloseHandle(held);
   check(code=="io.locked"&&std::chrono::steady_clock::now()-began<2s,"one in use for good is reported as such");}
  {// A cache this user may not read, forty files of it: one of them is waited for, not each. One in use for a moment still is.
   ACL nobody{};SECURITY_DESCRIPTOR shut{},open{};InitializeAcl(&nobody,sizeof nobody,ACL_REVISION);
   for(auto [d,list]:{std::pair{&shut,&nobody},std::pair{&open,static_cast<ACL*>(nullptr)}}){InitializeSecurityDescriptor(d,SECURITY_DESCRIPTOR_REVISION);SetSecurityDescriptorDacl(d,TRUE,list,FALSE);}
   std::vector<fs::path> files;for(int i=0;i<40;i++){files.push_back(root/("shut"+std::to_string(i)+".json"));writeJson(files.back(),{{"n",i}});SetFileSecurityW(files.back().c_str(),DACL_SECURITY_INFORMATION,&shut);}
   const auto began=std::chrono::steady_clock::now();int refused=0;for(auto& f:files)refused+=failure([&]{readFile(f);}).find("Cannot read")!=std::string::npos;
   const auto took=std::chrono::duration<double>(std::chrono::steady_clock::now()-began).count();check(refused==40&&took<2,"forty files nobody may read take one wait: "+std::to_string(took)+" s");
   auto held=CreateFileW(ioPath(busy).c_str(),GENERIC_READ,0,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);std::thread letting([&]{std::this_thread::sleep_for(60ms);CloseHandle(held);});
   report(failure([&]{readFile(busy);}),"and one in use for a moment is still waited for");letting.join();
   for(auto& f:files)SetFileSecurityW(f.c_str(),DACL_SECURITY_INFORMATION,&open);}
#endif
  // Files named by their content are made by several at once, and the first one stays: the game may have it open.
  {fs::remove(cache/"assets"/id/"materials-v5.gma");for(auto& f:fs::directory_iterator(cache/"textures"))if(f.path().extension()==".vtf")fs::remove(f.path());
   report(together(4,[&](int n){prepareSourceMaterials(cache,n%2?id:other);prepareSourceMaterials(cache,id);}),"the Source materials made by four threads");
   const auto archive=cache/"assets"/id/"materials-v5.gma";const auto made=readFile(archive);
#ifdef _WIN32
   // A file becomes visible before the rename handle from a concurrent
   // publisher closes. Model that window without modifying the VTF.
   const auto textures=readJson(cache/"assets"/id/"manifest.json").at("textures");
   const auto path=cache/"textures"/(textures.at(0).at("base").get<std::string>()+".vtf");
   auto publish=CreateFileW(ioPath(path).c_str(),DELETE,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,0,nullptr);
   check(publish!=INVALID_HANDLE_VALUE,"the fixture holds a rename handle to the first material");
   fs::remove(archive);
   auto shared=failure([&]{prepareSourceMaterials(cache,id);});
   if(publish!=INVALID_HANDLE_VALUE)CloseHandle(publish);
   report(shared,"the VTF header and both archive passes share a rename in progress");
   if(shared.empty())check(readFile(archive)==made,"the archive stays byte-identical during publication");
   // An exclusive lock is an I/O problem. A valid texture should never
   // be reported as damaged solely because it could not be opened.
   fs::remove(archive);
   auto lock=CreateFileW(ioPath(path).c_str(),GENERIC_READ,0,nullptr,OPEN_EXISTING,0,nullptr);
   check(lock!=INVALID_HANDLE_VALUE,"the fixture exclusively locks the texture");
   std::string code;
   try{prepareSourceMaterials(cache,id);}catch(const ImportError& e){code=e.code;}
   if(lock!=INVALID_HANDLE_VALUE)CloseHandle(lock);
   check(code=="io.locked"&&!fs::exists(archive),"a locked texture is busy, not corrupt, and publishes no archive");
   prepareSourceMaterials(cache,id);
   check(readFile(archive)==made,"an unlocked texture succeeds without reimport");
#endif
   auto once=root/"once.bin";writeAtomic(once,made,Commit::Once);const auto time=fs::last_write_time(once);std::this_thread::sleep_for(30ms);
   writeAtomic(once,Bytes(3,7),Commit::Once);check(readFile(once)==made&&fs::last_write_time(once)==time,"what is written once stays");
   size_t left=0;for(auto& f:fs::recursive_directory_iterator(cache))left+=f.path().filename().string().find(".tmp.")!=std::string::npos;check(left==0,"nothing half written is left behind");}
  {auto model=loadAsset(cache,import("tests/fixtures/native-cloth21.pmx"));auto rig=fitRig(*model,Json::object());const auto folder=cache/"rigs"/rig.key;
   report(together(3,[&](int){for(int i=0;i<6;i++){packageCarrier(cache,rig,{});readJson(folder/"rig.json");readFile(folder/"carrier.gma");}}),"one carrier packaged by three threads");
   const auto time=fs::last_write_time(folder/"carrier.gma");std::this_thread::sleep_for(30ms);packageCarrier(cache,rig,{});check(fs::last_write_time(folder/"carrier.gma")==time,"one that is there is not packaged again");
   fs::remove(folder/"carrier.gma");writeJson(folder/"rig.json",Json::object());packageCarrier(cache,rig,{});check(readJson(folder/"rig.json")==rig.manifest&&fs::exists(folder/"carrier.gma"),"a description without its archive is made anew");}
  // The list of files to delete: untouched when it holds nothing of ours, gone or empty when nothing is left on it.
  {const auto queue=cache/"cleanup.json";const std::string mine="assets/"+id,theirs="assets/"+std::string(64,'a');
   writeJson(queue,Json::array({theirs}));const auto time=fs::last_write_time(queue);std::this_thread::sleep_for(30ms);retainCacheFiles(cache,{fs::path("assets")/id});check(fs::last_write_time(queue)==time,"a list without our files is not written again");
   writeJson(queue,Json::array({mine,theirs}));report(together(4,[&](int){retainCacheFiles(cache,{fs::path("assets")/id});}),"our files taken off by four threads");check(readJson(queue)==Json::array({theirs}),"and only ours");
   writeJson(queue,Json::array({mine}));{std::ifstream script(queue);std::thread reading([&]{std::this_thread::sleep_for(60ms);script.close();});report(failure([&]{retainCacheFiles(cache,{fs::path("assets")/id});}),"the last one taken off while a script reads the list");reading.join();}
   std::error_code error;check(!fs::exists(queue,error)||readJson(queue).empty(),"nothing is left on it");}
#ifdef _WIN32
  // A cache whose path is too long for the game gets short names for its archives, from both realms at once. (The archive's
  // own path has 89 characters behind it; past 260 in all neither the game nor this function finds it.)
  {const auto length=root.native().size();check(length<150,"the test's folder leaves room");auto deep=root/std::string(160-length-1,'d');fs::create_directories(ioPath(deep));const auto distant=importAsset(fs::absolute("tests/fixtures/textured21.pmx"),deep,Json::object()).at("asset").get<std::string>();
   const std::string archive="assets/"+distant+"/materials-v5.gma";std::string first;std::atomic<int> same=0;
   for(int round=0;round<20;round++){std::error_code error;for(auto& f:fs::directory_iterator(ioPath(deep/"names"/"assets"),error))if(f.path().extension()==".gma")fs::remove(f.path(),error);
    const auto why=together(3,[&](int){auto path=mountablePackage(deep,archive);same+=path.find("names/assets/")!=std::string::npos;});if(first.empty())first=why;}
   report(first,"an archive's short name made by three threads");check(same==60,"and used by all of them");}
#endif
  fs::remove_all(ioPath(root));
 }catch(const std::exception& e){std::cout<<"FAIL "<<e.what()<<"\n";failed++;}
 std::cout<<(failed?"FAILED\n":"ALL PASSED\n");return failed?1:0;
}
