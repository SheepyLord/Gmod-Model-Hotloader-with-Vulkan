#include "runtime.hpp"
#include "hands/system.hpp"
#include "damage.hpp"
#include "wet.hpp"
#include "life.hpp"
#include "assets.hpp"
#include "installation.hpp"
#include "compatibility.hpp"
#include "renderer.hpp"
#include "picture_textures.hpp"
#include "presentation_matrix.hpp"
#include "rig_animation.hpp"
#include "sharing.hpp"
#include "packages.hpp"
#include "model_notes.hpp"
#include "humanoid_map.hpp"
#include "scene_share.hpp"
#include <fstream>
#include "bridge.hpp"
#include "secondary.hpp"
#include "compute_solver.hpp"
#include "vulkan_solver.hpp"
#include "ordered_dispatcher.hpp"
#if !defined(MMDHL_SERVER)&&defined(_WIN32)
#include "thread_sampler.hpp"
#endif
#include <GarrysMod/Lua/Interface.h>
#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
#else
#include "posix.hpp"
#include "release.hpp"
#include <dlfcn.h>
#include <unistd.h>
#endif
#include <future>
#include <map>
#include <stdexcept>
#include "jobs.hpp"
#include "prop_bindings.hpp"
#include "props/core.hpp"
#include "physics_profile.hpp"
#include "import_error.hpp"
#include "file_access.hpp"
#include "picked_models.hpp"
#include "lua_json.hpp"
namespace {
using namespace mmd;using Lua=GarrysMod::Lua::ILuaBase;
#ifdef MMDHL_SERVER
constexpr bool ServerRealm=true;
#else
constexpr bool ServerRealm=false;
#endif
// registry: a Reload or PropReload, whose source came from Reload's registry (assets.hpp sourceRegistryPath).
#ifdef _WIN32
struct Job{HANDLE process=nullptr,group=nullptr;fs::path dir;uint64_t started=0;Json result;std::string source,kind;bool picker=false,registry=false;};
#else
// The worker process (posix::Child: its own process group, killed with this thread).
struct Job{posix::Child child;bool process=false;fs::path dir;uint64_t started=0;Json result;std::string source,kind;bool picker=false,registry=false;};
static uint64_t GetTickCount64(){return posix::tickMs();}
static unsigned long GetCurrentProcessId(){return static_cast<unsigned long>(getpid());}
#endif
struct SharedTransfer{fs::path staging;std::string relative,digest;uint64_t size=0,rawSize=0,written=0;bool packed=false;std::atomic_bool canceled=false;std::ofstream stream;~SharedTransfer(){stream.close();std::error_code error;fs::remove(staging,error);}};
struct SharedExport{fs::path path;std::future<fs::path> preparing;bool discarded=false;};
struct PackageJob{std::shared_ptr<PackageProgress> progress;std::future<Json> future;Json result;bool finished=false;};
// finished: when a poll or a later start first saw the scan done (GetTickCount64).
struct AddonScan{std::future<Json> future;std::shared_ptr<std::atomic_bool> cancel;uint64_t finished=0;};
struct Context{ReadAhead pictures;
#ifndef MMDHL_SERVER
 std::unique_ptr<PictureFeed> feed;std::string fed; // FeedPictures, and the asset it is at
 std::unique_ptr<PictureFeed> filed;std::string filedAt; // FeedPictureFile, and the file it is at
#endif
 std::map<uint64_t,PackageJob> packages;std::map<uint64_t,AddonScan> addonScans;std::map<uint64_t,std::future<void>> assetChecks;std::map<std::string,std::future<std::shared_ptr<const Rig>>> rigs;fs::path root;SceneShare sceneShare;std::map<uint64_t,SharedExport> exports;std::map<uint64_t,std::future<bool>> commits;std::map<uint64_t,std::shared_ptr<SharedTransfer>> transfers;std::unique_ptr<World> runtime=std::make_unique<World>();fs::path bin,cache;uint64_t sequence=1;std::map<uint64_t,Job> jobs;std::map<std::string,std::shared_ptr<Model>> assets;std::map<std::string,std::future<std::shared_ptr<Model>>> loading;std::map<std::string,std::future<Rig>> fitting;std::map<std::string,Rig> fitted;PreviewQueue previews;std::unique_ptr<World> preview;std::map<uint64_t,std::unique_ptr<World>> editors;std::unique_ptr<FileAccess> files;std::unique_ptr<PickedModels> picked;
 // Set when the module closes: loads and checks still running stop at their next step, so the
 // close (a map change) waits only for the step each is in (R19, review MH-06).
 std::shared_ptr<std::atomic_bool> closing=std::make_shared<std::atomic_bool>(false);};
std::unique_ptr<Context> context;
// A Workshop package's install work (a file's commit, a model's asset check, which builds its Source materials and
// fit) runs below normal CPU priority, so the game's own threads come first while several models install side by side
// (ADR 0255). Only the CPU priority: Windows' background mode, which also lowers I/O and memory priority to very low,
// held a large model's check, a gigabyte written, to a tenth of its speed beside others. The pool thread gets its
// priority back when the work ends.
struct BackgroundWork{
#ifdef _WIN32
 int was=GetThreadPriority(GetCurrentThread());
 bool on=was!=THREAD_PRIORITY_ERROR_RETURN&&was>THREAD_PRIORITY_BELOW_NORMAL&&SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_BELOW_NORMAL)!=0;
 ~BackgroundWork(){if(on)SetThreadPriority(GetCurrentThread(),was);}
#else
 BackgroundWork(){}
#endif
};
std::future<Json> installationProbe;
void pruneSharedWork(){
 for(auto it=context->exports.begin();it!=context->exports.end();)if(it->second.discarded&&(!it->second.preparing.valid()||it->second.preparing.wait_for(std::chrono::seconds(0))==std::future_status::ready))it=context->exports.erase(it);else ++it;
 for(auto it=context->commits.begin();it!=context->commits.end();)if(!context->transfers.contains(it->first)&&(!it->second.valid()||it->second.wait_for(std::chrono::seconds(0))==std::future_status::ready))it=context->commits.erase(it);else ++it;
}
std::string stringArg(Lua* l,int i){if(!l->IsType(i,GarrysMod::Lua::Type::String))throw std::runtime_error("Expected string");unsigned n=0;auto s=l->GetString(i,&n);return {s,n};}
uint64_t number(Lua* l,int i){double v=l->GetNumber(i);if(!std::isfinite(v)||v<0||v>9007199254740991.||std::floor(v)!=v)throw std::runtime_error("Invalid handle/index");return uint64_t(v);}
Json json(Lua* l,int i){return l->IsType(i,GarrysMod::Lua::Type::String)?Json::parse(stringArg(l,i)):Json::object();}
void push(Lua* l,const Json& j){auto s=j.dump();l->PushString(s.data(),unsigned(s.size()));}
// As a table when one is asked for and every value is certain to be what util.JSONToTable would make of it, else as text.
// The value is kept here while it is pushed: an error of Lua's leaves this frame without its destructors (ADR 0454).
void pushTable(Lua* l,Json j){static Json held;held=std::move(j);if(lua_json::certain(held))lua_json::push(l,held);else push(l,held);held=nullptr;}
int failure(Lua* l,const std::exception& e){l->PushNil();l->PushString(e.what());return 2;}
// table[key] onto the stack, without metamethods: no Lua runs, so an instance looked up before is still there after it
// (the native loader's ADR 0454). A pose comes in a plain table.
void rawIndex(Lua* l,int table,double key){if(!l->IsType(table,GarrysMod::Lua::Type::Table))throw std::runtime_error("Expected a table");l->PushNumber(key);l->RawGet(table);}
btVector3 vector(Lua* l,int i){auto& v=l->GetVector(i);if(!std::isfinite(v.x)||!std::isfinite(v.y)||!std::isfinite(v.z))throw std::runtime_error("Invalid vector");return {v.x,v.y,v.z};}
#define FUNCTION(name) LUA_FUNCTION(name) { WorldScope realm(context?context->runtime.get():nullptr); try
#define END_FUNCTION catch(const std::exception& e){return failure(LUA,e);} }
void requireServer(){
#ifndef MMDHL_SERVER
throw std::runtime_error("Server realm owns simulation");
#endif
}
// ---- absolute paths and another server's scripts (review finding 18; installation.hpp) ----
// In single player and on a server this game hosts every script is the player's own, and gets paths as
// they are. Connected to any other server, every client script comes from that server: this process runs
// no server module then (localServerRealm counts the server realms in this process, which a remote
// server's scripts cannot change), and no absolute path (the Windows account name, the folders) goes to
// Lua: a path inside the game folder becomes relative to it, anything else its file name.
bool ownScripts(){return ServerRealm||localServerRealm();}
std::string fileName(const std::string& path){try{return utf8(fs::path(wide(path)).filename().wstring());}catch(...){return {};}}
std::string gameRelative(const std::string& text,bool marked){return gameRelativePath(context->root,text,marked);}
bool namesPath(const std::string& s){return namesAbsolutePath(s);}
// A job's folder (request and status) is only needed until its result reaches
// Lua; the newest results stay in memory for late polls. Never follow a junction.
#ifdef _WIN32
bool plainDirectory(const fs::path& path){auto attributes=GetFileAttributesW(path.c_str());return attributes!=INVALID_FILE_ATTRIBUTES&&(attributes&FILE_ATTRIBUTE_DIRECTORY)&&!(attributes&FILE_ATTRIBUTE_REPARSE_POINT);}
// Whether the job's worker is still running, and whether it has ended.
bool workerRunning(Job& j){return j.process&&WaitForSingleObject(j.process,0)==WAIT_TIMEOUT;}
bool workerFinished(Job& j){return WaitForSingleObject(j.process,0)==WAIT_OBJECT_0;}
#else
bool plainDirectory(const fs::path& path){return posix::plainDirectory(path);}
bool workerRunning(Job& j){return j.process&&j.child.running();}
bool workerFinished(Job& j){return j.process&&!j.child.running();}
#endif
void retireJob(Job& j){std::error_code error;if(plainDirectory(j.dir))fs::remove_all(j.dir,error);}
#ifndef MMDHL_SERVER
void pruneJobs(){std::vector<uint64_t> done;for(auto& [id,j]:context->jobs)if(!j.process&&!j.result.is_null())done.push_back(id);for(size_t i=0;i+16<done.size();i++)context->jobs.erase(done[i]);}
#endif
#ifndef MMDHL_SERVER
// The files the player chose in the picker (picked_models.hpp), read on first use.
PickedModels& picked(){if(!context->picked){fs::path store;try{store=pickedModelsStore();}catch(...){}context->picked=std::make_unique<PickedModels>(store);}return *context->picked;}
#endif
uint64_t launch(bool picker,const std::string& source,const Json& options){
#ifdef MMDHL_SERVER
    throw std::runtime_error("Imports must be started locally in the client realm");
#else
    for(auto& [id,j]:context->jobs)if(workerRunning(j))throw std::runtime_error("An import is already running");
    pruneJobs();
    // On a server this game does not host only a file the player picked, never a network
    // path; the request and status go into a private folder in %TEMP%\mmdhl-jobs, which
    // Lua cannot rewrite (picked_models.hpp, tested in file_access_tests.cpp).
    Job j;uint64_t id=context->sequence++;j.started=GetTickCount64();j.source=source;j.kind=options.value("kind",std::string());j.picker=picker;
    j.dir=prepareImportJob(picked(),localServerRealm(),picker,source,options);
#ifndef _WIN32
    auto exe=context->bin/MMDHL_WORKER_FILE;if(!fs::is_regular_file(exe))throw std::runtime_error("Import worker missing");
    // The cache folder goes on the command line, not in request.json (see below).
    std::vector<std::string> args{picker?"--pick":"--request",(picker?j.dir:j.dir/"request.json").string()};
    if(picker){if(options.value("kind",std::string())=="static")args.push_back("static");}else args.push_back(context->cache.string());
    try{j.child=posix::spawn(exe,args,context->bin);}catch(const std::exception&){throw std::runtime_error("Cannot start import worker");}
    j.process=true;context->jobs.emplace(id,std::move(j));return id;
#else
    auto exe=context->bin/MMDHL_WORKER_FILE;if(!fs::is_regular_file(exe))throw std::runtime_error("Import worker missing");
    auto quote=[](const fs::path& p){if(p.wstring().find(L'"')!=std::wstring::npos)throw std::runtime_error("Invalid path");return L"\""+p.wstring()+L"\"";};
    // The cache folder goes on the command line, not in request.json: any script can rewrite
    // that file in data/ before the worker reads it (and point the worker at another computer).
    auto cmd=quote(exe)+(picker?L" --pick ":L" --request ")+quote(picker?j.dir:j.dir/L"request.json")+(picker?(options.value("kind",std::string())=="static"?L" static":L""):L" "+quote(context->cache));
    j.group=CreateJobObjectW(nullptr,nullptr);JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;SetInformationJobObject(j.group,JobObjectExtendedLimitInformation,&limits,sizeof(limits));
    STARTUPINFOW start{};start.cb=sizeof(start);start.dwFlags=STARTF_USESHOWWINDOW;start.wShowWindow=SW_HIDE;PROCESS_INFORMATION process{};
    if(!CreateProcessW(exe.c_str(),cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW|CREATE_SUSPENDED,nullptr,context->bin.c_str(),&start,&process)){CloseHandle(j.group);throw std::runtime_error("Cannot start import worker");}
    if(!AssignProcessToJobObject(j.group,process.hProcess)){TerminateProcess(process.hProcess,1);CloseHandle(process.hThread);CloseHandle(process.hProcess);CloseHandle(j.group);throw std::runtime_error("Cannot isolate worker");}
    ResumeThread(process.hThread);CloseHandle(process.hThread);j.process=process.hProcess;context->jobs.emplace(id,std::move(j));return id;
#endif
#endif
}
static void forgetAssets(const std::vector<std::string>& ids){
 for(auto& id:ids){
  if(!validId(id))throw std::runtime_error("Invalid asset ID");
  for(auto& [handle,p]:world().instances)if(p->model->id==id)throw std::runtime_error("Remove the model from the map before deleting it");
  if(auto it=context->loading.find(id);it!=context->loading.end()){if(it->second.wait_for(std::chrono::seconds(0))!=std::future_status::ready)throw std::runtime_error("Model is still loading; retry deletion in a moment");context->loading.erase(it);}
  for(auto& [key,future]:context->fitting)if(key.starts_with(id))throw std::runtime_error("Model is still being fitted; retry deletion in a moment");
  if(context->previews.busy(id))throw std::runtime_error("Model is still being fitted; retry deletion in a moment");
 }
 for(auto& id:ids){
  context->assets.erase(id);
  for(auto it=context->fitted.begin();it!=context->fitted.end();)if(it->first.starts_with(id))it=context->fitted.erase(it);else ++it;
  forgetCarrierRigs(id);
  context->previews.forget(id);
 }
}
FUNCTION(ForgetAssets) {forgetAssets(json(LUA,1).get<std::vector<std::string>>());LUA->PushBool(true);return 1;} END_FUNCTION
#ifndef MMDHL_SERVER
FUNCTION(DeleteAssets) {
 auto ids=json(LUA,1).get<std::vector<std::string>>();
 pruneSharedWork();if(!ids.empty()&&(!context->exports.empty()||!context->transfers.empty()||!context->commits.empty()))throw std::runtime_error("Finish or cancel the model transfer before deleting models");
 for(auto& [id,job]:context->jobs)if(workerRunning(job))throw std::runtime_error("Finish or cancel the import before deleting models");
 // UI releases its preview first. Drop any remaining native-only preview owners.
 for(auto& id:ids){if(context->preview)for(auto& [handle,p]:context->preview->instances)if(p->model->id==id){retireWorld(std::move(context->preview));break;}
  for(auto it=context->editors.begin();it!=context->editors.end();){bool found=false;for(auto& [handle,p]:it->second->instances)found|=p->model->id==id;if(found){auto gone=std::move(it->second);it=context->editors.erase(it);retireWorld(std::move(gone));}else ++it;}}
 forgetAssets(ids);push(LUA,deleteAssets(context->cache,ids));return 1;
} END_FUNCTION
#endif
FUNCTION(GetInstallationInfo) {
 auto own=componentIdentity(
#ifdef MMDHL_SERVER
 "server",
#else
 "client",
#endif
 reinterpret_cast<const void*>(&GetInstallationInfo));
 own["release"]=MMDHL_RELEASE;own["build"]=MMDHL_BUILD_ID;
 auto runtime=runtimeIdentity();
 // Another server's scripts get the files relative to the game folder (ownScripts); the check still compares them.
 if(!ownScripts()){own=gameRelativeIdentity(context->root,own);runtime=gameRelativeIdentity(context->root,runtime);}
 push(LUA,{{"module",own},{"runtime",runtime}});return 1;
} END_FUNCTION
FUNCTION(ConfigureCompatibility) {push(LUA,configureCompatibility(json(LUA,1)));return 1;} END_FUNCTION
FUNCTION(CheckCompatibility) {push(LUA,checkCompatibility(
#ifdef MMDHL_SERVER
 true
#else
 false
#endif
 ));return 1;} END_FUNCTION
FUNCTION(StartInstallationProbe) {
 if(installationProbe.valid())throw std::runtime_error("Worker self-test already started");
 auto bin=context->bin;bool coacd=LUA->GetBool(1);
 installationProbe=std::async(std::launch::async,[bin,coacd]{return probeWorker(bin,coacd);});LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(PollInstallationProbe) {
 if(!installationProbe.valid()){LUA->PushNil();return 1;}
 if(installationProbe.wait_for(std::chrono::seconds(0))!=std::future_status::ready){push(LUA,{{"pending",true}});return 1;}
 // Another server's scripts: the worker's runtime relative to the game folder, and no message naming a path.
 Json result;try{result=installationProbe.get();}catch(const std::exception& e){if(ownScripts()||!namesPath(e.what()))throw;throw std::runtime_error("Worker self-test failed: its report could not be read");}
 if(!ownScripts()&&result.is_object()&&result.contains("runtime"))result["runtime"]=gameRelativeIdentity(context->root,result["runtime"]);
 push(LUA,result);return 1;
} END_FUNCTION
FUNCTION(GetCapabilities) {push(LUA,{{"api",ApiVersion},{"version",MMDHL_RELEASE},{"build",MMDHL_BUILD_ID},{"installApi",MMDHL_INSTALL_API},{"rigVersion",RigVersion},{"rigGenerator",RigGenerator},{"rigGeneratorMin",RigGeneratorMinLoadable},{"physicsEditor",PhysicsSchema},{"sharingVersion",2},{"workers",workerCount()},{"presentationClock","fixed60-interpolated"},{"bulletApiSIMD",false},{"secondaryBroadphaseDefault",secondaryBroadphaseDefault()},{"platform",MMDHL_PLATFORM},{"parser","nanoem"},{"physics","Bullet 3.25"},{"sharedProcessSnapshots",false},{"skinning",{"BDEF1","BDEF2","BDEF4","SDEF","QDEF"}},{"characterImport",{{"version",1},{"probeVersion",1},{"requestVersion",1},{"formats",{"fbx","glb","gltf","dae"}}}},{"boneMap",{{"version",1},{"fit",true}}},{"fullTextures",FullTextureEdge},{"propFullTextures",props::fullTextureLimits().textureDimension},{"secondaryGravity",Secondary::MaxGravityScale},{"secondaryBuoyancy",1}});return 1;} END_FUNCTION
FUNCTION(Browse) {auto kind=LUA->IsType(1,GarrysMod::Lua::Type::String)?stringArg(LUA,1):std::string();if(!kind.empty()&&kind!="static")throw std::runtime_error("Unknown import kind");LUA->PushNumber(double(launch(true,"",kind.empty()?Json::object():Json{{"kind",kind}})));return 1;} END_FUNCTION
// Save a part preset of a cached static prop (materials and/or region cut).
FUNCTION(PropDerive) {auto id=stringArg(LUA,1);if(!validId(id))throw std::runtime_error("Invalid prop ID");if(!fs::exists(context->cache/L"static"/L"assets"/wide(id+".gmdl")))throw std::runtime_error("The original prop is not in the local cache");auto options=json(LUA,2);options["kind"]="derive";options["parent"]=id;LUA->PushNumber(double(launch(false,"",options)));return 1;} END_FUNCTION
// An entry ({"source","options"}) of Reload's registry (outside the cache: assets.hpp sourceRegistryPath),
// or null. Nothing about the registry's own file reaches Lua: it is in the player's profile.
Json sourceEntry(SourceRegistry which,const std::string& id){
 Json registry;
 try{auto path=sourceRegistryPath(context->cache,which);std::error_code error;if(fs::is_regular_file(ioPath(path),error))registry=readJson(path);}catch(...){}
 if(!validId(id)||!registry.is_object()||!registry.contains(id))return Json();
 auto& entry=registry[id];if(!entry.is_object()||!entry.contains("source")||!entry["source"].is_string())return Json();
 return entry;
}
#ifndef MMDHL_SERVER
// Reload's source paths for the library's lists, {"<id>":{"source":...}} (characters or static props): the
// paths for the player's own scripts, only the file names for another server's (ownScripts).
FUNCTION(GetSourcePaths) {
 auto kind=stringArg(LUA,1);if(kind!="character"&&kind!="static")throw std::runtime_error("Unknown source kind");
 Json out=Json::object(),registry;
 try{auto path=sourceRegistryPath(context->cache,kind=="character"?SourceRegistry::Characters:SourceRegistry::Props);std::error_code error;if(fs::is_regular_file(ioPath(path),error))registry=readJson(path);}catch(...){}
 if(registry.is_object())for(auto& [id,entry]:registry.items()){
  if(!validId(id)||!entry.is_object()||!entry.contains("source")||!entry["source"].is_string())continue;
  auto source=entry["source"].get<std::string>();out[id]={{"source",ownScripts()?source:fileName(source)}};
 }
 push(LUA,out);return 1;
} END_FUNCTION
#endif
// Reimport a static prop from its recorded local source with new import options.
FUNCTION(PropReload) {auto id=stringArg(LUA,1);if(!validId(id))throw std::runtime_error("Invalid prop ID");auto entry=sourceEntry(SourceRegistry::Props,id);if(entry.is_null())throw std::runtime_error("Source path unavailable; import the file again");auto options=json(LUA,2);options["kind"]="static";
    // A .blend reimport keeps the objects chosen at import.
    auto previous=entry.value("options",Json::object());if(!options.contains("objects")&&previous.is_object()&&previous.contains("objects"))options["objects"]=previous["objects"];
    auto job=launch(false,entry.at("source"),options);context->jobs.at(job).registry=true;LUA->PushNumber(double(job));return 1;} END_FUNCTION
FUNCTION(BeginImport) {LUA->PushNumber(double(launch(false,stringArg(LUA,1),json(LUA,2))));return 1;} END_FUNCTION
// Reload replays the recorded options; the player's current import settings (optional
// JSON, argument 2) replace the recorded ones: textures at full size.
FUNCTION(Reload) {auto id=stringArg(LUA,1);auto entry=sourceEntry(SourceRegistry::Characters,id);if(entry.is_null())throw std::runtime_error("Source path unavailable; select the model again");auto options=entry.value("options",Json::object());
    if(LUA->IsType(2,GarrysMod::Lua::Type::String)){auto settings=json(LUA,2);auto full=settings.find("fullTextures");if(full!=settings.end()&&*full==true)options["fullTextures"]=true;else if(options.is_object())options.erase("fullTextures");}
    auto job=launch(false,entry.at("source"),options);context->jobs.at(job).registry=true;LUA->PushNumber(double(job));return 1;} END_FUNCTION
// The end of the worker's crash log (worker.cpp), read before the job folder goes.
std::string workerLog(const fs::path& dir){
 std::ifstream f(ioPath(dir/L"worker.log"),std::ios::binary|std::ios::ate);if(!f)return {};auto size=std::streamoff(f.tellg());auto start=std::max<std::streamoff>(0,size-4096);
 std::string text(size_t(size-start),'\0');f.seekg(start);f.read(text.data(),std::streamsize(text.size()));text.resize(size_t(f.gcount()));return text;
}
// A worker that ended without a final status crashed or was killed: keep the step it
// had reached and say why from its exit code (import_error.hpp).
Json finishedJob(Job& j,Json last,const std::string& readError){
 #ifdef _WIN32
 DWORD code=0;GetExitCodeProcess(j.process,&code);
 #else
 j.child.running();auto code=uint32_t(j.child.exitCode<0?1:j.child.exitCode);
 #endif
 auto result=finishedWorkerStatus(std::move(last),code,workerLog(j.dir),j.source,j.kind,readError);
 if(result.value("state","")=="failed"&&!result.contains("elapsed_ms"))result["elapsed_ms"]=GetTickCount64()-j.started;
 return result;
}
// What a poll shows the calling scripts: as it is to the player's own, without folders to another server's
// (withoutFolders; a picker's choice keeps its path, the server's import of it needs it).
Json jobForScripts(const Job& j,const Json& result){
 if(ownScripts())return result;
 std::vector<fs::path> folders{j.dir};if(j.registry)try{folders.push_back(fs::path(wide(j.source)).parent_path());}catch(...){}
 return withoutFolders(result,folders);
}
FUNCTION(PollJob) {auto it=context->jobs.find(number(LUA,1));if(it==context->jobs.end())throw std::runtime_error("Unknown job");auto& j=it->second;if(!j.result.is_null()){push(LUA,jobForScripts(j,j.result));return 1;}
    bool finished=workerFinished(j);Json result;std::string readError;try{result=readJson(j.dir/L"status.json");}catch(const std::exception& e){if(finished)readError=e.what();else result={{"state","running"},{"stage","Waiting for worker status"},{"progress",0}};}
    if(!finished&&GetTickCount64()-j.started>300000)result["warning"]="Import is taking longer than five minutes. You can keep waiting or cancel.";
#ifdef _WIN32
    if(finished){result=finishedJob(j,std::move(result),readError);j.result=result;CloseHandle(j.process);CloseHandle(j.group);j.process=j.group=nullptr;retireJob(j);
#else
    if(finished){result=finishedJob(j,std::move(result),readError);j.result=result;j.process=false;retireJob(j);
#endif
#ifndef MMDHL_SERVER
     // The picker's answer came through the job's private folder: the player chose this file.
     notePickedSource(picked(),j.picker,result);
#endif
    }
    else if(result.value("state","")!="running")result={{"state","running"},{"stage","Committing asset"},{"progress",.99}};
    push(LUA,jobForScripts(j,result));return 1;} END_FUNCTION
#ifdef _WIN32
FUNCTION(CancelJob) {auto it=context->jobs.find(number(LUA,1));if(it!=context->jobs.end()){auto& j=it->second;if(j.group){TerminateJobObject(j.group,1);CloseHandle(j.group);j.group=nullptr;}if(j.process){CloseHandle(j.process);j.process=nullptr;}
#else
FUNCTION(CancelJob) {auto it=context->jobs.find(number(LUA,1));if(it!=context->jobs.end()){auto& j=it->second;j.child.kill();j.process=false;
#endif
j.result={{"state","cancelled"}};retireJob(j);}LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(RequestAsset) {
    auto id=stringArg(LUA,1);
    if(!validId(id))throw std::runtime_error("Invalid asset ID");
    if(!fs::exists(context->cache/L"assets"/wide(id)/L"manifest.json"))throw std::runtime_error("Model was deleted; import it again");
    if(!context->assets.contains(id)&&!context->loading.contains(id)){
        auto cache=context->cache;
        // Capture the renderer choice here. The loading thread has no renderer or Lua state.
        bool hardware=false;
#ifndef MMDHL_SERVER
        hardware=!fixedFunctionRenderer();
#endif
        context->loading[id]=std::async(std::launch::async,[cache,id,hardware,closing=context->closing]{
            return sharedAsset(cache,id,!ServerRealm,closing.get(),hardware);
        });
    }
    LUA->PushBool(true);return 1;
} END_FUNCTION
std::shared_ptr<Model> asset(const std::string& id){if(context->assets.contains(id))return context->assets.at(id);auto it=context->loading.find(id);if(it!=context->loading.end()&&it->second.wait_for(std::chrono::seconds(0))==std::future_status::ready){auto pending=std::move(it->second);context->loading.erase(it);auto m=pending.get();context->assets[id]=m;trimModels(context->assets);return m;}return {};}
// AssetInfo(asset, table): what the interface shows of a model, as text or, with `table`, decoded. DecodeJSON(text): the
// same for any text; nil when util.JSONToTable has to do it.
FUNCTION(DecodeJSON) {
 static Json held;const char* text=LUA->CheckString(1);const auto size=size_t(LUA->ObjLen(1));held=Json::parse(text,text+size,nullptr,false);
 if(lua_json::certain(held))lua_json::push(LUA,held);else LUA->PushNil();held=nullptr;return 1;
} END_FUNCTION
FUNCTION(AssetInfo) {auto m=asset(stringArg(LUA,1));if(!m){LUA->PushNil();return 1;}if(m->described.empty())m->described=describeAsset(*m);
 if(LUA->GetBool(2)){pushTable(LUA,Json::parse(m->described));return 1;}
 LUA->PushString(m->described.data(),unsigned(m->described.size()));return 1;} END_FUNCTION
// AssetReady(asset): true once a requested model is at hand, false while it is being loaded or when nobody asked for it, nil
// and why when it cannot be loaded. For whoever needs no description of it, which AssetInfo gives as 200 KB of text.
FUNCTION(AssetReady) {LUA->PushBool(asset(stringArg(LUA,1))!=nullptr);return 1;} END_FUNCTION
#ifndef MMDHL_SERVER
// FeedPictures(asset, seconds): gives the game a character's pictures a strip at a time (picture_textures.hpp), for about so
// many seconds in this call. True when none is left, else false; then the strips given and all of them, and the seconds spent
// waiting for the game's lock, giving, and in the longest call. nil and why when
// it cannot be done: the game then loads them its own way. Its archive must be mounted. FeedPictures() ends what is going on
// and lets go of the pictures: call it when the character's materials hold them.
FUNCTION(FeedPictures) {
 if(!LUA->IsType(1,GarrysMod::Lua::Type::String)){context->feed.reset();context->fed.clear();return 0;}
 const auto id=stringArg(LUA,1);const double seconds=std::clamp(LUA->CheckNumber(2),0.,1.);
 if(context->fed!=id){context->feed.reset();context->fed.clear();context->feed=std::make_unique<PictureFeed>(context->cache,id,context->closing.get());context->fed=id;if(LUA->GetBool(3))context->feed->measureFilled();}
 bool over=false;try{over=context->feed->step(seconds);}catch(...){context->feed.reset();context->fed.clear();throw;}
 const auto p=context->feed->progress();LUA->PushBool(over);for(double v:{double(p.given),double(p.all),p.waited,p.spent,p.longest})LUA->PushNumber(v);return 6;
} END_FUNCTION
// SettleDrawing(): waits for the game's render thread once, so that the lookups after it do not each (picture_textures.hpp).
FUNCTION(SettleDrawing) {settleDrawing();return 0;} END_FUNCTION
// FeedPictureFile(path, seconds): the same for one texture that lies in the data folder by itself (path: there, with .vtf), which
// a material names "../data/<path without .vtf>". True when it is over, false while it goes on, nil and why when it cannot be
// done. FeedPictureFile() lets go of it: call it when a material holds it.
FUNCTION(FeedPictureFile) {
 if(!LUA->IsType(1,GarrysMod::Lua::Type::String)){context->filed.reset();context->filedAt.clear();return 0;}
 const auto path=stringArg(LUA,1);const double seconds=std::clamp(LUA->CheckNumber(2),0.,1.);
 const bool plain=path.size()>4&&path.size()<200&&path.ends_with(".vtf")&&path.front()!='/'&&path.find("..")==path.npos&&
  std::all_of(path.begin(),path.end(),[](char c){return (c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='/'||c=='_'||c=='-'||c=='.';});
 if(!plain)throw std::runtime_error("Not a texture of the data folder");
 if(context->filedAt!=path){context->filed.reset();context->filedAt.clear();context->filed=std::make_unique<PictureFeed>(PictureFeed::Filed{context->cache.parent_path()/wide(path),"../data/"+path.substr(0,path.size()-4)},context->closing.get());context->filedAt=path;}
 try{LUA->PushBool(context->filed->step(seconds));}catch(...){context->filed.reset();context->filedAt.clear();throw;}
 return 1;
} END_FUNCTION
// PicturesRead(asset): has the archive with a character's pictures read beside the game, so that its thread finds them in
// memory when it loads them (pictures.lua). False while that goes on.
FUNCTION(PicturesRead) {auto id=stringArg(LUA,1);if(!validId(id))throw std::runtime_error("Invalid asset ID");LUA->PushBool(context->pictures.done(context->cache/L"assets"/wide(id)/L"materials-v5.gma"));return 1;} END_FUNCTION
// A preview switched to another character mid-load. Take a completed request into the normal
// cache for any other user of that model without copying its full description through Lua.
// If a synchronous caller already loaded its own copy, only the worker's duplicate can go.
FUNCTION(CollectAssetLoad) {
 auto id=stringArg(LUA,1);if(!validId(id))throw std::runtime_error("Invalid asset ID");
 auto it=context->loading.find(id);
 if(it!=context->loading.end()&&it->second.wait_for(std::chrono::seconds(0))==std::future_status::ready){
  if(!context->assets.contains(id))asset(id);
  else{
   auto pending=std::move(it->second);context->loading.erase(it);
   retireModel(pending.get());
  }
 }
 LUA->PushBool(!context->loading.contains(id));return 1;
} END_FUNCTION
#endif
// A Workshop item's files all match their hashes; whether they make up the model the package
// names is checked as using it would: a character as loadAsset reads it (manifest version and
// identity, model and texture checksums, the model itself), a prop's bundle as decode reads it.
// Installing records an item, and a server approves it, only once this passed (workshop.lua).
FUNCTION(StartAssetCheck) {
 auto kind=stringArg(LUA,1),id=stringArg(LUA,2);if(!validId(id)||(kind!="character"&&kind!="static"))throw std::runtime_error("Invalid asset check");
 if(context->assetChecks.size()>=8)throw std::runtime_error("Earlier asset checks are still running or waiting to be polled");
 auto cache=context->cache;auto handle=context->sequence++;
 context->assetChecks.emplace(handle,std::async(std::launch::async,[cache,kind,id,closing=context->closing]{
  BackgroundWork background;
  if(kind=="character"){loadAsset(cache,id,closing.get());return;}
  if(closing->load())throw std::runtime_error("The check stopped: the map is changing");
  auto limits=props::fullTextureLimits();auto bundle=props::decode(props::readFile(cache/L"static"/L"assets"/wide(id+".gmdl"),limits.packageBytes),limits);if(bundle.id!=id)throw std::runtime_error("Prop SHA-256 mismatch");}));
 LUA->PushNumber(double(handle));return 1;
} END_FUNCTION
// false while the check runs, then true, or nil, why the files do not make up the model and "invalid"; or nil, why
// and "busy" when the check could not finish for a reason outside the model's files: a locked, full or failing disk,
// a file Windows would not let it open, not enough memory, or the map changing. workshop.lua deletes the manifest of
// an "invalid" model only; a "busy" one is tried again by a later scan (the native loader's code validation of
// 2026-12-01, H3: every error had counted as "invalid", so a player's model could be deleted for a locked file).
FUNCTION(PollAssetCheck) {
 auto it=context->assetChecks.find(number(LUA,1));if(it==context->assetChecks.end())throw std::runtime_error("Unknown asset check");
 if(it->second.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushBool(false);return 1;}
 auto check=std::move(it->second);context->assetChecks.erase(it);
 try{check.get();}catch(const std::exception& e){
  const bool busy=context->closing->load()||transientCheckFailure(std::current_exception());
  LUA->PushNil();LUA->PushString(e.what());LUA->PushString(busy?"busy":"invalid");return 3;
 }
 LUA->PushBool(true);return 1;
} END_FUNCTION
// The physics editor's exact preview, in both realms: the carrier a build with
// these options would produce (shapes, masses, overlaps, .phy text), without
// writing anything. A cached fit answers at once; a refit runs off-thread and
// reports "pending" until the editor's poll finds it done (PreviewQueue).
FUNCTION(PreviewCarrierFit) {
 auto id=stringArg(LUA,1);auto m=asset(id);if(!m){LUA->PushNil();LUA->PushString("Asset not loaded");return 2;}
 auto options=json(LUA,2);if(!options.is_object())throw std::runtime_error("Invalid preview options");
 if(options.value("role",std::string("ragdoll"))=="arms")options.erase("physicsOverrides");
 else if(options.contains("physicsOverrides")){
  auto canonical=canonicalPhysics(options["physicsOverrides"]);
  if(!canonical.errors.empty()){Json errors=Json::array();for(auto& e:canonical.errors)errors.push_back({{"code",e.code},{"path",e.path},{"detail",e.detail}});push(LUA,{{"status","error"},{"errors",errors}});return 1;}
  if(canonical.value.empty())options.erase("physicsOverrides");else options["physicsOverrides"]=canonical.value;
 }
 auto run=[m,options]{try{return previewCarrier(fitRig(*m,options));}catch(const std::exception& e){return Json{{"status","error"},{"errors",Json::array({{{"code","fit_failed"},{"path",""},{"detail",e.what()}}})}};}};
 if(cachedFitApplies(*m,options)){push(LUA,run());return 1;}
 push(LUA,context->previews.poll(id,carrierFitKey(id,options),run));return 1;
} END_FUNCTION
// The bone window: a loaded asset's skeleton (options.include ["skeleton"]), the
// automatic assignment, and the structural problems of options.values.
// The fitter's bone choice for a loaded asset with the pins of options.boneMap (both
// realms: the window and the server's save check). Bad pins are issues, not errors.
FUNCTION(GetBoneMapProposal) {auto m=asset(stringArg(LUA,1));if(!m)throw std::runtime_error("Load the asset before requesting a bone map");Json options;try{options=json(LUA,2);}catch(const Json::exception&){throw std::runtime_error("Invalid bone map options");}if(!options.is_object())throw std::runtime_error("Invalid bone map options");push(LUA,boneMapProposal(*m,options));return 1;} END_FUNCTION
FUNCTION(InspectBoneMap) {auto m=asset(stringArg(LUA,1));if(!m)throw std::runtime_error("Load the asset before requesting a bone map");Json options;try{options=json(LUA,2);}catch(const Json::exception&){throw std::runtime_error("Invalid bone map options");}if(!options.is_object())throw std::runtime_error("Invalid bone map options");push(LUA,inspectBoneMap(*m,options));return 1;} END_FUNCTION
FUNCTION(CreateInstance) {auto id=stringArg(LUA,1);auto m=asset(id);if(!m){m=sharedAsset(context->cache,id,false);context->assets[id]=m;}
 // rigKey: a carrier of the cache, which the natives read themselves (RequestRig), instead of its whole manifest.
 const auto options=json(LUA,2);auto rig=options.contains("rigKey")?carrierRig(context->cache,options.at("rigKey").get<std::string>()):std::shared_ptr<const Rig>{};
 LUA->PushNumber(double(world().create(m,options,std::move(rig))));return 1;} END_FUNCTION
// RequestRig(key): true once the carrier is at hand for CreateInstance's rigKey, false while its file is being read, nil and
// why when it cannot be used.
FUNCTION(RequestRig) {
 const auto key=stringArg(LUA,1);if(knownCarrierRig(context->cache,key)){LUA->PushBool(true);return 1;}
 auto it=context->rigs.find(key);
 if(it==context->rigs.end()){
  // One that is done and never asked for again, because its character went before, makes room for others.
  if(context->rigs.size()>=64)std::erase_if(context->rigs,[](auto& entry){return entry.second.wait_for(std::chrono::seconds(0))==std::future_status::ready;});
  if(context->rigs.size()<64)context->rigs[key]=std::async(std::launch::async,[cache=context->cache,key]{return carrierRig(cache,key);});
  LUA->PushBool(false);return 1;
 }
 if(it->second.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushBool(false);return 1;}
 auto done=std::move(it->second);context->rigs.erase(it);keepCarrierRig(done.get());LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(SubmitSourcePose) {requireServer();auto& p=world().get(number(LUA,1));if(!p.sourceRig)throw std::runtime_error("Instance has no Source carrier");
 auto read=[&](int table,size_t count){std::vector<btTransform> out;out.reserve(count);for(size_t i=0;i<count;i++){rawIndex(LUA,table,double(i*2+1));auto pos=vector(LUA,-1);LUA->Pop();rawIndex(LUA,table,double(i*2+2));auto a=LUA->GetAngle(-1);LUA->Pop();if(!std::isfinite(a.x)||!std::isfinite(a.y)||!std::isfinite(a.z))throw std::runtime_error("Invalid Source angle");btQuaternion q;q.setEulerZYX(a.y*SIMD_RADS_PER_DEG,a.x*SIMD_RADS_PER_DEG,a.z*SIMD_RADS_PER_DEG);out.emplace_back(q,pos);}return out;};
 auto physical=read(2,18),manual=read(3,p.sourceRig->bones.size());p.submitSourcePose(physical,manual,LUA->GetNumber(4),LUA->IsType(5,GarrysMod::Lua::Type::Bool)&&LUA->GetBool(5));LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(StepSources) {requireServer();std::vector<Instance*> pending;for(auto& [id,p]:world().instances)if(p->pendingSourceDelta>0&&p->sourceError.empty())pending.push_back(p.get());parallelFor(pending.size(),1,[&](size_t begin,size_t end){for(size_t i=begin;i<end;i++){auto p=pending[i];try{p->stepSource();}catch(const std::exception& e){p->sourceError=e.what();}}});Json errors=Json::array();for(auto p:pending)if(!p->sourceError.empty())errors.push_back({{"id",p->id},{"error",p->sourceError}});push(LUA,errors);return 1;} END_FUNCTION
// All of an instance's weights, checked before any is taken.
static void setMorphs(Instance& p,std::vector<float>& values){
 if(values.size()!=p.morphWeights.size())throw std::runtime_error("Morph state does not match model");
 for(float& value:values){if(!std::isfinite(value))throw std::runtime_error("Invalid morph weight");value=std::clamp(value,-2.f,2.f);}
 bool changed=false;for(size_t i=0;i<values.size();i++)if(p.morphWeights[i]!=values[i]){p.morphWeights[i]=values[i];changed=true;}
 if(changed)p.updateFace();
}
FUNCTION(SetMorphs) {auto& p=world().get(number(LUA,1));auto weights=json(LUA,2);if(!weights.is_array())throw std::runtime_error("Morph state does not match model");std::vector<float> values;for(auto& item:weights)values.push_back(item.get<float>());setMorphs(p,values);LUA->PushBool(true);return 1;} END_FUNCTION
// The same from the Lua table itself: a face that moves sends its weights every frame, and as text they are written and read each time.
FUNCTION(SetMorphWeights) {
 auto& p=world().get(number(LUA,1));std::vector<float> values;const size_t count=p.morphWeights.size();values.reserve(count);
 for(size_t i=1;i<=count+1;i++){
  rawIndex(LUA,2,double(i));const bool given=LUA->IsType(-1,GarrysMod::Lua::Type::Number);const float value=given?float(LUA->GetNumber(-1)):0.f;const bool end=LUA->IsType(-1,GarrysMod::Lua::Type::Nil);LUA->Pop();
  if(i>count?!end:!given)throw std::runtime_error("Morph state does not match model");if(given)values.push_back(value);
 }
 setMorphs(p,values);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(GetMaterialState) {auto& p=world().get(number(LUA,1));p.ensureSnapshot();Json alphas=Json::array();for(auto& m:p.snapshot->materials)alphas.push_back(m.alpha);push(LUA,alphas);return 1;} END_FUNCTION
FUNCTION(DestroyInstance) {world().remove(number(LUA,1));return 0;} END_FUNCTION
// Argument 4: the Collide:: kinds the subscriber asked for (all when absent).
FUNCTION(ExportSecondaryScene) {unsigned kinds=Collide::All;if(LUA->IsType(4,GarrysMod::Lua::Type::Number)){double v=LUA->GetNumber(4);if(v!=std::floor(v)||v<0||v>Collide::All)throw std::runtime_error("Invalid scene collision flags");kinds=unsigned(v);}
 push(LUA,context->sceneShare.describe(vector(LUA,1),float(LUA->GetNumber(2)),LUA->IsType(3,GarrysMod::Lua::Type::Number)?uint64_t(LUA->GetNumber(3)):0,kinds));return 1;} END_FUNCTION
FUNCTION(ReadSceneChunk) {auto b=context->sceneShare.chunk(stringArg(LUA,1),number(LUA,2),number(LUA,3));LUA->PushString(reinterpret_cast<const char*>(b.data()),unsigned(b.size()));return 1;} END_FUNCTION
FUNCTION(AcceptSceneGeometry) {auto b=stringArg(LUA,2);context->sceneShare.accept(stringArg(LUA,1),std::span(reinterpret_cast<const unsigned char*>(b.data()),b.size()));LUA->PushBool(true);return 1;} END_FUNCTION
// true, then the shapes the client should forget and ask for again when a frame names them (JSON).
FUNCTION(PublishRemoteScene) {auto forget=context->sceneShare.publish(world(),json(LUA,1));LUA->PushBool(true);push(LUA,forget);return 2;} END_FUNCTION
FUNCTION(ClearRemoteScene) {context->sceneShare.clear();world().externalScene.store({});return 0;} END_FUNCTION
FUNCTION(GetSharedManifest) {push(LUA,sharedManifest(context->cache,stringArg(LUA,1),json(LUA,2),LUA->GetBool(3)));return 1;} END_FUNCTION
FUNCTION(GetMountablePackage) {auto path=mountablePackage(context->cache,stringArg(LUA,1));LUA->PushString(path.c_str());return 1;} END_FUNCTION
FUNCTION(SharedFileMatches) {auto path=sharedPath(context->cache,stringArg(LUA,1));auto size=number(LUA,2);auto digest=stringArg(LUA,3);LUA->PushBool(fs::is_regular_file(path)&&fs::file_size(path)==size&&hash(readFile(path))==digest);return 1;} END_FUNCTION
// CacheFile(path): the size of a file of the cache and when it was written last, nil when it is not there. The game's
// file.Size opens the file for it (sharing.hpp cachedFile).
FUNCTION(CacheFile) {
 const auto file=cachedFile(context->cache,stringArg(LUA,1));if(!file){LUA->PushNil();return 1;}
 LUA->PushNumber(double(file->size));LUA->PushNumber(double(file->time));return 2;
} END_FUNCTION
FUNCTION(ReadSharedChunk) {auto path=sharedPath(context->cache,stringArg(LUA,1));auto offset=number(LUA,2),length=number(LUA,3);if(length>32768)throw std::runtime_error("Transfer chunk too large");std::ifstream stream(path,std::ios::binary);if(!stream)throw std::runtime_error("Shared file missing");stream.seekg(offset);std::string bytes(size_t(length),'\0');stream.read(bytes.data(),length);bytes.resize(size_t(stream.gcount()));LUA->PushString(bytes.data(),unsigned(bytes.size()));return 1;} END_FUNCTION
FUNCTION(StartSharedExport) {
 pruneSharedWork();if(context->exports.size()>=16)throw std::runtime_error("Model export queue is full");
 auto relative=stringArg(LUA,1),digest=stringArg(LUA,3);auto size=number(LUA,2);sharedPath(context->cache,relative);
 auto id=context->sequence++;SharedExport output;auto cache=context->cache;
 output.preparing=std::async(std::launch::async,[cache,relative,size,digest]{return packSharedFile(cache,relative,size,digest);});
 context->exports.emplace(id,std::move(output));LUA->PushNumber(double(id));return 1;
} END_FUNCTION
FUNCTION(StartSharedMaterialBuild) {
 pruneSharedWork();auto asset=stringArg(LUA,1);if(!validId(asset)||context->exports.size()>=16)throw std::runtime_error("Invalid asset or model preparation queue is full");
 auto cache=context->cache;auto id=context->sequence++;SharedExport output;
 output.preparing=std::async(std::launch::async,[cache,asset]{prepareSourceMaterials(cache,asset);return sharedPath(cache,"assets/"+asset+"/materials-v5.gma");});
 context->exports.emplace(id,std::move(output));LUA->PushNumber(double(id));return 1;
} END_FUNCTION
FUNCTION(GetSharedExportSize) {
 auto& e=context->exports.at(number(LUA,1));if(e.discarded)throw std::runtime_error("Model export was canceled");
 if(e.path.empty()){if(e.preparing.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushNumber(0);return 1;}e.path=e.preparing.get();}
 LUA->PushNumber(double(fs::file_size(e.path)));return 1;
} END_FUNCTION
FUNCTION(ReadSharedExport) {
 auto& e=context->exports.at(number(LUA,1));auto offset=number(LUA,2),length=number(LUA,3);
 if(e.discarded||e.path.empty()||!length||length>SharedChunkSize)throw std::runtime_error("Invalid shared chunk request");
 std::ifstream stream(e.path,std::ios::binary);if(!stream)throw std::runtime_error("Shared packet missing");stream.seekg(offset);
 std::string bytes(size_t(length),'\0');if(!stream.read(bytes.data(),length))throw std::runtime_error("Incomplete shared chunk");LUA->PushString(bytes.data(),unsigned(bytes.size()));return 1;
} END_FUNCTION
FUNCTION(ReleaseSharedExport) {auto it=context->exports.find(number(LUA,1));if(it!=context->exports.end())it->second.discarded=true;pruneSharedWork();return 0;} END_FUNCTION
FUNCTION(BeginSharedFile) {
 pruneSharedWork();auto relative=stringArg(LUA,1);sharedPath(context->cache,relative);auto size=number(LUA,2);auto digest=stringArg(LUA,3);
 bool packed=LUA->IsType(4,GarrysMod::Lua::Type::Number);auto wireSize=packed?number(LUA,4):size;
 if(!validId(digest)||size>UINT32_MAX||wireSize>UINT32_MAX||context->transfers.size()>=16||wireSize>size+80+8*((size+SharedBlockSize-1)/SharedBlockSize))throw std::runtime_error("Invalid transfer or transfer queue is full");
 // The packet is staged, then inflated in memory and written beside it.
 {std::error_code error;auto space=fs::space(context->cache,error);if(!error&&space.available<uint64_t(size)+wireSize+(512ull<<20))throw std::runtime_error("Not enough free disk space for this model transfer");}
 auto id=context->sequence++;auto t=std::make_shared<SharedTransfer>();t->relative=relative;t->rawSize=size;t->size=wireSize;t->digest=digest;t->packed=packed;
 t->staging=context->cache/L"sharing"/wide(std::to_string(GetCurrentProcessId())+"-"+std::to_string(id)+".part");fs::create_directories(t->staging.parent_path());t->stream.open(t->staging,std::ios::binary|std::ios::trunc);
 if(!t->stream)throw std::runtime_error("Cannot stage shared file");context->transfers.emplace(id,std::move(t));LUA->PushNumber(double(id));return 1;
} END_FUNCTION
FUNCTION(AppendSharedChunk) {
 auto id=number(LUA,1);auto& t=*context->transfers.at(id);auto offset=number(LUA,2);auto bytes=stringArg(LUA,3);
 if(context->commits.contains(id)||t.canceled||offset!=t.written||bytes.empty()||bytes.size()>SharedChunkSize||bytes.size()>t.size-t.written)throw std::runtime_error("Out-of-order or oversized transfer chunk");
 t.stream.write(bytes.data(),bytes.size());if(!t.stream)throw std::runtime_error("Cannot write shared file");t.written+=bytes.size();LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(CommitSharedFile) {
 auto id=number(LUA,1);auto t=context->transfers.at(id);if(t->written!=t->size||context->commits.contains(id))throw std::runtime_error("Incomplete or already committing transfer");t->stream.close();auto cache=context->cache;
 context->commits.emplace(id,std::async(std::launch::async,[t,cache]{
  BackgroundWork background;auto packet=readFile(t->staging);auto bytes=t->packed?unpackSharedFile(packet,t->rawSize,t->digest):std::move(packet);
  if(!t->packed&&hash(bytes)!=t->digest)throw std::runtime_error("Shared file failed SHA256 verification");
  validateSharedFile(t->relative,bytes);validatePropBundle(t->relative,bytes);if(t->canceled)return false;
  writeAtomic(sharedPath(cache,t->relative),bytes);return true;
 }));LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(PollSharedCommit) {
 auto id=number(LUA,1);auto& future=context->commits.at(id);if(future.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushBool(false);return 1;}
 if(!future.get())throw std::runtime_error("Model transfer was canceled");auto& t=*context->transfers.at(id);
 auto slash=t.relative.find('/'),last=t.relative.rfind('/');if(slash!=last&&(t.relative.ends_with("/rig.json")||t.relative.ends_with("/manifest.json")))registerShortName(context->cache,t.relative.substr(0,slash),t.relative.substr(slash+1,last-slash-1));
 context->commits.erase(id);context->transfers.erase(id);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(CancelSharedFile) {auto id=number(LUA,1);auto it=context->transfers.find(id);if(it!=context->transfers.end()){it->second->canceled=true;context->transfers.erase(it);}pruneSharedWork();return 0;} END_FUNCTION
// Workshop packages. Exports run off the engine thread; one at a time.
#ifndef MMDHL_SERVER
FUNCTION(StartPackageExport) {
 // A completed export counts as finished even if nobody polled it (its window closed).
 for(auto it=context->packages.begin();it!=context->packages.end();){
  if(it->second.finished){it=context->packages.erase(it);continue;}
  if(it->second.future.wait_for(std::chrono::seconds(0))!=std::future_status::ready)throw std::runtime_error("A model package export is already running");
  ++it;
 }
 auto spec=json(LUA,1);auto progress=std::make_shared<PackageProgress>();auto cache=context->cache;auto root=context->root;
 auto id=context->sequence++;PackageJob job;job.progress=progress;
 job.future=std::async(std::launch::async,[cache,root,spec,progress]{return exportPackage(cache,root,spec,*progress);});
 context->packages.emplace(id,std::move(job));LUA->PushNumber(double(id));return 1;
} END_FUNCTION
FUNCTION(PollPackageExport) {
 auto it=context->packages.find(number(LUA,1));if(it==context->packages.end())throw std::runtime_error("Unknown package export");auto& job=it->second;
 if(!job.finished){
  if(job.future.wait_for(std::chrono::seconds(0))!=std::future_status::ready){Json running;{std::lock_guard lock(job.progress->lock);running={{"state","running"},{"progress",job.progress->fraction.load()},{"stage",job.progress->stage}};}push(LUA,running);return 1;}
  try{job.result=job.future.get();job.result["state"]="complete";}catch(const std::exception& e){job.result={{"state",job.progress->cancel?"cancelled":"failed"},{"error",e.what()}};}
  job.finished=true;
 }
 // Another server's scripts: the export's files relative to the game folder (the gmpublish command then
 // runs from there), and no message naming a path.
 if(!ownScripts()){
  auto result=job.result;
  for(auto key:{"path","folder","gmpublish"})if(result.contains(key)&&result[key].is_string())result[key]=gameRelative(result[key].get<std::string>(),false);
  if(result.contains("error")&&result["error"].is_string()&&namesPath(result["error"].get<std::string>()))result["error"]="The export failed";
  push(LUA,result);return 1;
 }
 push(LUA,job.result);return 1;
} END_FUNCTION
// Readme, licence and embedded terms of a model file the player chose, before importing it.
// On a server this game does not host, only beside a file picked in this session.
FUNCTION(InspectModelNotes) {push(LUA,inspectModelNotesFor(picked(),localServerRealm(),stringArg(LUA,1)));return 1;} END_FUNCTION
FUNCTION(CancelPackageExport) {auto it=context->packages.find(number(LUA,1));if(it!=context->packages.end())it->second.progress->cancel=true;LUA->PushBool(true);return 1;} END_FUNCTION
// Shows an export in Explorer. Only plain file names inside data/mmd_hotloader/exports.
FUNCTION(RevealPackageExport) {
 auto name=stringArg(LUA,1);if(name.empty()||name.size()>128||name.find_first_of("/\\:*?\"<>|")!=std::string::npos||name.front()=='.'||!name.ends_with(".gma"))throw std::runtime_error("Invalid export name");
 auto path=context->root/L"garrysmod"/L"data"/L"mmd_hotloader"/L"exports"/wide(name);if(!fs::is_regular_file(ioPath(path)))throw std::runtime_error("The exported file no longer exists");
 #ifdef _WIN32
 auto arguments=L"/select,\""+path.wstring()+L"\"";
 LUA->PushBool(reinterpret_cast<intptr_t>(ShellExecuteW(nullptr,L"open",L"explorer.exe",arguments.c_str(),nullptr,SW_SHOWNORMAL))>32);return 1;
 #else
 // The desktop's file manager opens the exports folder (xdg-open cannot select a file).
 bool opened=false;try{auto child=posix::spawn("/usr/bin/xdg-open",{path.parent_path().string()},path.parent_path());opened=child.wait(5000)&&child.exitCode==0;}catch(...){}
 LUA->PushBool(opened);return 1;
 #endif
} END_FUNCTION
#endif
// Which mounted GMAs contain which package manifests (engine.GetAddons() file paths). Scans an
// addon starts and never polls must not pile up: two run at a time, eight wait at most, and a
// result nobody collected a minute after it was done is dropped.
FUNCTION(StartAddonPackageScan) {
 auto files=json(LUA,1);if(!files.is_array()||files.size()>100000)throw std::runtime_error("Invalid addon list");
 auto now=GetTickCount64();size_t running=0;
 for(auto it=context->addonScans.begin();it!=context->addonScans.end();){
  auto& scan=it->second;
  if(scan.future.wait_for(std::chrono::seconds(0))!=std::future_status::ready)running++;
  else if(!scan.finished)scan.finished=now;
  else if(now-scan.finished>60000){it=context->addonScans.erase(it);continue;}
  ++it;
 }
 if(running>=2||context->addonScans.size()>=8)throw std::runtime_error("Earlier addon scans are still running or waiting to be polled");
 auto root=context->root;auto id=context->sequence++;auto cancel=std::make_shared<std::atomic_bool>(false);
 context->addonScans.emplace(id,AddonScan{std::async(std::launch::async,[root,files,cancel]{return readAddonPackages(root,files,cancel.get());}),cancel});
 LUA->PushNumber(double(id));return 1;
} END_FUNCTION
FUNCTION(PollAddonPackageScan) {
 auto it=context->addonScans.find(number(LUA,1));if(it==context->addonScans.end())throw std::runtime_error("Unknown addon scan");
 if(it->second.future.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushBool(false);return 1;}
 auto result=it->second.future.get();context->addonScans.erase(it);push(LUA,result);return 1;
} END_FUNCTION
FUNCTION(RebindSourceEntity) {auto& p=world().get(number(LUA,1));if(p.secondary)p.secondary->waitAsyncIdle();p.handOver(number(LUA,2));LUA->PushBool(true);return 1;} END_FUNCTION
// Seven numbers (minimum xyz, maximum xyz, sequence) or nil: the per-frame render path decodes no JSON.
FUNCTION(GetBoundsValues) {auto& p=world().get(number(LUA,1));auto s=p.snapshot;if(!s){LUA->PushNil();return 1;}for(float v:{s->minimum.x(),s->minimum.y(),s->minimum.z(),s->maximum.x(),s->maximum.y(),s->maximum.z()})LUA->PushNumber(v);LUA->PushNumber(double(s->sequence));return 7;} END_FUNCTION
FUNCTION(GetBounds) {auto& p=world().get(number(LUA,1));auto s=p.snapshot;if(!s){LUA->PushNil();return 1;}auto a=s->minimum,b=s->maximum,c=(a+b)*.5f;push(LUA,{{"minimum",{a.x(),a.y(),a.z()}},{"maximum",{b.x(),b.y(),b.z()}},{"center",{c.x(),c.y(),c.z()}},{"sequence",s->sequence}});return 1;} END_FUNCTION
FUNCTION(GetState) {auto& p=world().get(number(LUA,1));p.ensureSnapshot();auto s=p.snapshot;auto c=(s->minimum+s->maximum)*.5f;Json j={{"center",{c.x(),c.y(),c.z()}},{"bodies",Json::array()},{"morphs",p.morphWeights},{"frozen",p.frozen}};
 j["manual"]=Json::array();for(size_t i=0;i<p.manual.size();i++){const auto& t=p.manual[i];auto v=t.getOrigin();auto q=t.getRotation();Json pose={{"translation",{v.x(),v.y(),v.z()}},{"rotation",{q.x(),q.y(),q.z(),q.w()}}};if(i<p.manualScale.size()&&scaledBone(p.manualScale[i])){auto s=p.manualScale[i];pose["scale"]={s.x(),s.y(),s.z()};}j["manual"].push_back(pose);}
 j["soft"]=Json::array();for(auto& soft:p.softBodies){Json nodes=Json::array();for(int n=0;n<soft.body->m_nodes.size();n++){auto v=soft.body->m_nodes[n].m_x/Inch;nodes.push_back({v.x(),v.y(),v.z()});}j["soft"].push_back(nodes);}
 for(auto& b:p.bodies){auto t=b->rigid->getWorldTransform();auto v=t.getOrigin()/Inch;auto q=t.getRotation();j["bodies"].push_back({{"position",{v.x(),v.y(),v.z()}},{"rotation",{q.x(),q.y(),q.z(),q.w()}}});}push(LUA,j);return 1;} END_FUNCTION
FUNCTION(SetState) {requireServer();auto& p=world().get(number(LUA,1));auto j=json(LUA,2);auto c=j.at("center").get<std::vector<float>>();if(c.size()!=3||j.at("bodies").size()!=p.bodies.size())throw std::runtime_error("State does not match rig");auto offset=vector(LUA,3)-btVector3(c[0],c[1],c[2]);
 for(float x:c)if(!std::isfinite(x))throw std::runtime_error("Invalid state center");
 auto manual=p.manual;auto manualScale=p.manualScale;if(j.contains("manual")){if(j["manual"].size()!=manual.size())throw std::runtime_error("Manual bone state does not match rig");for(size_t i=0;i<manual.size();i++){auto v=j["manual"][i].at("translation").get<std::vector<float>>(),q=j["manual"][i].at("rotation").get<std::vector<float>>();if(v.size()!=3||q.size()!=4)throw std::runtime_error("Invalid saved pose");for(float x:v)if(!std::isfinite(x))throw std::runtime_error("Invalid saved translation");for(float x:q)if(!std::isfinite(x))throw std::runtime_error("Invalid saved rotation");btQuaternion rot(q[0],q[1],q[2],q[3]);if(rot.length2()<1e-8f)throw std::runtime_error("Zero saved quaternion");manual[i]=btTransform(rot.normalized(),btVector3(v[0],v[1],v[2]));
  auto sc=j["manual"][i].value("scale",std::vector<float>{1,1,1});if(sc.size()!=3)throw std::runtime_error("Invalid saved scale");for(float x:sc)if(!std::isfinite(x)||x<0||x>100)throw std::runtime_error("Invalid saved scale");manualScale[i]=btVector3(sc[0],sc[1],sc[2]);}}
 std::vector<std::vector<btVector3>> softPos;if(j.contains("soft")){if(j["soft"].size()!=p.softBodies.size())throw std::runtime_error("Soft state does not match rig");for(size_t i=0;i<p.softBodies.size();i++){auto& nodes=j["soft"][i];if(nodes.size()!=p.softBodies[i].body->m_nodes.size())throw std::runtime_error("Soft node count mismatch");std::vector<btVector3> out;for(auto& entry:nodes){auto v=entry.get<std::vector<float>>();if(v.size()!=3)throw std::runtime_error("Invalid soft node");for(float x:v)if(!std::isfinite(x))throw std::runtime_error("Invalid soft coordinate");out.push_back((btVector3(v[0],v[1],v[2])+offset)*Inch);}softPos.push_back(std::move(out));}}
 std::vector<btTransform> poses;for(auto& b:j["bodies"]){auto v=b.at("position").get<std::vector<float>>(),q=b.at("rotation").get<std::vector<float>>();if(v.size()!=3||q.size()!=4)throw std::runtime_error("Invalid body state");for(float x:v)if(!std::isfinite(x))throw std::runtime_error("Invalid body position");for(float x:q)if(!std::isfinite(x))throw std::runtime_error("Invalid body rotation");auto rot=btQuaternion(q[0],q[1],q[2],q[3]);if(rot.length2()<1e-8f)throw std::runtime_error("Invalid quaternion");poses.emplace_back(rot.normalized(),(btVector3(v[0],v[1],v[2])+offset)*Inch);}
 p.manual=std::move(manual);p.manualScale=std::move(manualScale);p.manualVersion++;for(size_t i=0;i<poses.size();i++){p.bodies[i]->rigid->setWorldTransform(poses[i]);p.bodies[i]->rigid->setInterpolationWorldTransform(poses[i]);p.bodies[i]->rigid->setLinearVelocity({0,0,0});p.bodies[i]->rigid->setAngularVelocity({0,0,0});p.bodies[i]->rigid->clearForces();world().dynamics().updateSingleAabb(p.bodies[i]->rigid.get());}if(j.contains("morphs")){auto m=j["morphs"].get<std::vector<float>>();if(m.size()==p.morphWeights.size())for(size_t i=0;i<m.size();i++)if(std::isfinite(m[i]))p.morphWeights[i]=std::clamp(m[i],-2.f,2.f);}p.freeze(j.value("frozen",false));p.lastImpulseWeights=p.expandedMorphs();p.evaluate(true);p.beforeStep();for(size_t i=0;i<softPos.size();i++){auto& b=*p.softBodies[i].body;for(size_t n=0;n<softPos[i].size();n++){b.m_nodes[int(n)].m_x=b.m_nodes[int(n)].m_q=softPos[i][n];b.m_nodes[int(n)].m_v.setZero();}b.updateNormals();}p.publish(world().time);return 0;} END_FUNCTION
FUNCTION(GetSecondaryCapabilities) {push(LUA,{{"reference",true},{"cpu_mt",true},{"cpu_mt_v2",true},{"gpu_opencl",openclCapabilities()},{"gpu_vulkan",vulkanCapabilities()},{"sleep",Secondary::sleepPolicy()},{"tuning",Secondary::tuning()},{"buoyancy",Secondary::buoyancy()},{"workers",workerCount()},{"waitBudgetMs",Secondary::asyncWaitBudget()}});return 1;} END_FUNCTION
FUNCTION(GetSecondaryBackend) {auto& p=world().get(number(LUA,1));if(!p.secondary)throw std::runtime_error("This entity has no secondary physics");auto d=p.secondary->diagnostics(false);push(LUA,{{"requested",d["secondaryBackendRequested"]},{"effective",d["secondaryBackend"]},{"reason",d["secondaryBackendFallback"]},{"compute",d.value("compute",Json::object())}});return 1;} END_FUNCTION
FUNCTION(SetVulkanSolverOrdering) {auto order=stringArg(LUA,1);if(order!="colored"&&order!="ordered")throw std::runtime_error("Ordering must be colored or ordered");setVulkanColoring(order=="colored");LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetSecondaryBackend) {world().get(number(LUA,1)).setSecondaryBackend(stringArg(LUA,2));LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetSecondaryCollisionMode) {auto& p=world().get(number(LUA,1));if(!p.secondary)throw std::runtime_error("Secondary collision modes require a native ragdoll");p.secondary->setCollisionMode(int(number(LUA,2)));return 0;} END_FUNCTION
// Collide:: flags (2.2); SetSecondaryCollisionMode keeps the earlier levels.
FUNCTION(SetSecondaryCollisionFlags) {auto& p=world().get(number(LUA,1));if(!p.secondary)throw std::runtime_error("Secondary collision modes require a native ragdoll");double flags=number(LUA,2);if(flags!=std::floor(flags)||flags<0||flags>Collide::All)throw std::runtime_error("Invalid secondary collision flags");p.secondary->setCollisionFlags(unsigned(flags));return 0;} END_FUNCTION
FUNCTION(SetMaterialVisibility) {auto id=number(LUA,1);auto preview=context->editors.find(id);auto& p=preview==context->editors.end()?world().get(id):preview->second->get(id);auto state=json(LUA,2);auto visible=(state.is_array()?state:state.at("visible")).get<std::vector<bool>>();auto opaque=state.is_array()?std::vector<bool>(visible.size(),false):state.at("forceOpaque").get<std::vector<bool>>();p.setMaterialState(std::move(visible),std::move(opaque));return 0;} END_FUNCTION
FUNCTION(GetWorkerCapabilities) {push(LUA,{{"logicalThreads",availableThreadCount()},{"automatic",automaticWorkerCount(availableThreadCount())},{"maximum",maximumWorkerCount()},{"lanes",workerCount()},{"backgroundThreads",workerCount()-1}});return 1;} END_FUNCTION
FUNCTION(SetSecondaryQuality) {auto& p=world().get(number(LUA,1));if(!p.secondary)throw std::runtime_error("No secondary world");p.secondary->setQuality(int(number(LUA,2)),LUA->GetBool(3));push(LUA,p.secondary->qualityInfo());return 1;} END_FUNCTION
FUNCTION(GetDiagnostics) {if(LUA->IsType(1,GarrysMod::Lua::Type::Number))push(LUA,world().get(number(LUA,1)).diagnostics(!LUA->IsType(2,GarrysMod::Lua::Type::Bool)||LUA->GetBool(2)));else push(LUA,{{"instances",world().instances.size()},{"mirrors",world().mirrors.size()},{"time",world().time},{"tick",world().tick},{"stepMs",world().lastStepMs},{"droppedTime",world().dropped}});return 1;} END_FUNCTION
FUNCTION(Step) {requireServer();world().step(LUA->GetNumber(1),vector(LUA,2)*Inch,false);return 0;} END_FUNCTION
FUNCTION(ResetPhysics) {world().get(number(LUA,1)).reset();LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetFrozen) {requireServer();world().get(number(LUA,1)).freeze(LUA->GetBool(2));return 0;} END_FUNCTION
FUNCTION(SetMorph) {auto& p=world().get(number(LUA,1));size_t i=number(LUA,2);float v=float(LUA->GetNumber(3));if(i>=p.morphWeights.size()||!std::isfinite(v))throw std::runtime_error("Invalid morph");v=std::clamp(v,-2.f,2.f);if(p.morphWeights[i]!=v){p.morphWeights[i]=v;p.updateFace();}return 0;} END_FUNCTION
FUNCTION(SetBonePose) {auto& p=world().get(number(LUA,1));size_t i=number(LUA,2);if(i>=p.manual.size())throw std::runtime_error("Invalid bone");auto j=json(LUA,3);auto v=j.value("translation",std::vector<float>{0,0,0});auto q=j.value("rotation",std::vector<float>{0,0,0,1});if(v.size()!=3||q.size()!=4)throw std::runtime_error("Invalid pose");for(float x:v)if(!std::isfinite(x))throw std::runtime_error("Invalid pose translation");for(float x:q)if(!std::isfinite(x))throw std::runtime_error("Invalid pose rotation");if(btQuaternion(q[0],q[1],q[2],q[3]).length2()<1e-8f)throw std::runtime_error("Zero pose quaternion");
 // The bone's scale of its part (ADR 0376): 0 to 100 on each axis, 1 when not given.
 auto s=j.value("scale",std::vector<float>{1,1,1});if(s.size()!=3)throw std::runtime_error("Invalid pose scale");for(float x:s)if(!std::isfinite(x)||x<0||x>100)throw std::runtime_error("Invalid pose scale");
 p.setBonePose(i,btTransform(btQuaternion(q[0],q[1],q[2],q[3]).normalized(),btVector3(v[0],v[1],v[2])),btVector3(s[0],s[1],s[2]));return 0;} END_FUNCTION
FUNCTION(SetMirror) {requireServer();auto id=number(LUA,1);auto j=json(LUA,2);std::string buffer=LUA->IsType(3,GarrysMod::Lua::Type::String)?stringArg(LUA,3):std::string();if(buffer.size()%sizeof(float))throw std::runtime_error("Invalid collider buffer");world().setMirror(id,j,std::span(reinterpret_cast<const float*>(buffer.data()),buffer.size()/sizeof(float)));return 0;} END_FUNCTION
FUNCTION(RemoveMirror) {requireServer();world().removeMirror(number(LUA,1));return 0;} END_FUNCTION
FUNCTION(TakeImpulses) {requireServer();push(LUA,world().takeImpulses());return 1;} END_FUNCTION
FUNCTION(Raycast) {push(LUA,world().raycast(vector(LUA,1)*Inch,vector(LUA,2)*Inch,LUA->IsType(3,GarrysMod::Lua::Type::Number)?number(LUA,3):0,LUA->GetBool(4)));return 1;} END_FUNCTION
static btTransform toolTransform(Lua* LUA,int index){auto p=vector(LUA,index)*Inch,a=vector(LUA,index+1)*SIMD_RADS_PER_DEG;btQuaternion q;q.setEulerZYX(a.y(),a.x(),a.z());return btTransform(q,p);}
FUNCTION(BeginPhysgun) {requireServer();world().beginPhysgun(number(LUA,1),int(number(LUA,2)),toolTransform(LUA,3));return 0;} END_FUNCTION
FUNCTION(UpdatePhysgun) {requireServer();world().updatePhysgun(toolTransform(LUA,1));return 0;} END_FUNCTION
FUNCTION(GetBoneTransform) {auto& p=world().get(number(LUA,1));size_t i=number(LUA,2);if(i>=p.global.size())throw std::runtime_error("Invalid bone");auto t=p.placement*convert(p.global[i],p.scale);auto v=t.getOrigin()/Inch;float y,pitch,r;t.getBasis().getEulerZYX(y,pitch,r);push(LUA,{{"position",{v.x(),v.y(),v.z()}},{"angles",{pitch*SIMD_DEGS_PER_RAD,y*SIMD_DEGS_PER_RAD,r*SIMD_DEGS_PER_RAD}}});return 1;} END_FUNCTION
FUNCTION(GetMorphWeights) {push(LUA,world().get(number(LUA,1)).morphWeights);return 1;} END_FUNCTION
FUNCTION(BeginGrab) {requireServer();world().beginGrab(number(LUA,1),int(number(LUA,2)),vector(LUA,3)*Inch);return 0;} END_FUNCTION
FUNCTION(UpdateGrab) {requireServer();world().updateGrab(vector(LUA,1)*Inch);return 0;} END_FUNCTION
FUNCTION(EndGrab) {requireServer();world().endGrab();return 0;} END_FUNCTION
FUNCTION(Clear) {world().clear();return 0;} END_FUNCTION
#ifdef MMDHL_SERVER
FUNCTION(ReadAnimationModel) {auto bytes=stringArg(LUA,1);push(LUA,readAnimationModel(std::span(reinterpret_cast<const unsigned char*>(bytes.data()),bytes.size())));return 1;} END_FUNCTION
FUNCTION(RequestCarrierFit) {
 // Canonical physics first: equal profiles share one fit, and a stale fit is never reused.
 auto id=stringArg(LUA,1);auto options=normalizeCarrierOptions(json(LUA,2));auto key=carrierFitKey(id,options);if(context->fitted.contains(key)){LUA->PushBool(true);return 1;}
 auto m=asset(id);if(!m)throw std::runtime_error("Load the asset before requesting a fit");
 if(!context->fitting.contains(key)){context->fitting[key]=std::async(std::launch::async,[m,options,cache=context->cache]{auto rig=fitRig(*m,options);rememberCarrierRig(cache,rig);return rig;});LUA->PushBool(false);return 1;}
 auto& pending=context->fitting.at(key);if(pending.wait_for(std::chrono::seconds(0))!=std::future_status::ready){LUA->PushBool(false);return 1;}
 auto ready=std::move(pending);context->fitting.erase(key);if(context->fitted.size()>=16)context->fitted.erase(context->fitted.begin());context->fitted.emplace(key,ready.get());LUA->PushBool(true);return 1;
} END_FUNCTION
// PrepareCarrier(asset, options, table, kept): its manifest as text or, with `table`, decoded. One that Lua still has in the
// table `kept`, by its key, is given back as it is: a megabyte of new tables less for every repeated spawn.
FUNCTION(PrepareCarrier) {
 const bool decoded=LUA->GetBool(3);auto give=[&](Json j){if(decoded)pushTable(LUA,std::move(j));else push(LUA,j);};
 auto id=stringArg(LUA,1);auto options=normalizeCarrierOptions(json(LUA,2));auto key=carrierFitKey(id,options);auto m=asset(id);if(!m){m=sharedAsset(context->cache,id,false);context->assets[id]=m;}
 // The fit is read where it is kept: a copy of its manifest is eleven thousand small pieces, 2 to 3 ms each way.
 std::optional<Rig> made;if(!context->fitted.contains(key))made=fitRig(*m,options);const Rig& rig=made?*made:context->fitted.at(key);auto cached=context->cache/L"rigs"/wide(rig.key)/L"carrier.gma";
 if(fs::is_regular_file(cached)){registerShortName(context->cache,"rigs",rig.key);retainCacheFiles(context->cache,{fs::path(L"rigs")/wide(rig.key)});const auto archive="data/mmd_hotloader/rigs/"+rig.key+"/carrier.gma";
  if(decoded&&LUA->IsType(4,GarrysMod::Lua::Type::Table)){LUA->PushString(rig.key.c_str());LUA->RawGet(4);if(LUA->IsType(-1,GarrysMod::Lua::Type::Table)){LUA->PushString("gma");LUA->PushString(archive.c_str());LUA->RawSet(-3);return 1;}LUA->Pop();}
  if(decoded&&lua_json::certain(rig.manifest)){lua_json::push(LUA,rig.manifest);LUA->PushString("gma");LUA->PushString(archive.c_str());LUA->RawSet(-3);return 1;}
  auto result=rig.manifest;result["gma"]=archive;give(std::move(result));}else give(packageCarrier(context->cache,rig,carrierPhysics(rig)));return 1;
} END_FUNCTION

FUNCTION(ProbePhysics) {push(LUA,probePhysics());return 1;} END_FUNCTION
FUNCTION(ProbeCarrierCollisions) {push(LUA,probeCarrierCollisions(unsigned(number(LUA,1))));return 1;} END_FUNCTION
FUNCTION(CaptureSecondaryScene) {
 if(!LUA->IsType(1,GarrysMod::Lua::Type::Table)){clearSecondaryScene();return 0;}
 std::unordered_map<void*,uint64_t> owners;LUA->PushNil();while(LUA->Next(1)){
  auto id=number(LUA,-2);if(LUA->IsType(-1,GarrysMod::Lua::Type::Table)){LUA->PushNil();while(LUA->Next(-2)){if(auto object=LUA->GetUserType<void>(-1,GarrysMod::Lua::Type::PhysObj))owners[object]=(id<<16)|(number(LUA,-2)-1);LUA->Pop();}}
  LUA->Pop();
 }
 std::unordered_set<void*> excluded;
 if(LUA->IsType(3,GarrysMod::Lua::Type::Table)){LUA->PushNil();while(LUA->Next(3)){if(auto object=LUA->GetUserType<void>(-1,GarrysMod::Lua::Type::PhysObj))excluded.insert(object);LUA->Pop();}}
 // Living players' (4) and NPCs' (5) bodies: tagged, each world chooses (2.2).
 std::unordered_map<void*,uint8_t> actors;
 for(int index:{4,5})if(LUA->IsType(index,GarrysMod::Lua::Type::Table)){LUA->PushNil();while(LUA->Next(index)){if(auto object=LUA->GetUserType<void>(-1,GarrysMod::Lua::Type::PhysObj))actors[object]=index==4?SceneObject::LivingPlayer:SceneObject::LivingNpc;LUA->Pop();}}
 // The report is text the caller has to read: true instead when the sixth argument is false and no shape was left out.
 auto report=captureSecondaryScene(owners,LUA->GetNumber(2),excluded,actors,!LUA->IsType(6,GarrysMod::Lua::Type::Bool)||LUA->GetBool(6));
 if(report.is_null())LUA->PushBool(true);else push(LUA,report);return 1;
} END_FUNCTION
FUNCTION(CapturePhysics) {push(LUA,capturePhysics());return 1;} END_FUNCTION
// The scene consumers' regions as a flat list (6 numbers each: minimum, maximum);
// empty when none has registered yet.
FUNCTION(SceneInterest) {LUA->CreateTable();double k=1;for(auto& r:sceneInterest())for(float v:{r.lower.x(),r.lower.y(),r.lower.z(),r.upper.x(),r.upper.y(),r.upper.z()}){LUA->PushNumber(k++);LUA->PushNumber(v);LUA->SetTable(-3);}return 1;} END_FUNCTION
#endif
#ifndef MMDHL_SERVER
static void readPresentation(GarrysMod::Lua::ILuaBase* LUA,Instance& p,int table,double timestamp,uint64_t frame){
 if(!p.sourceRig)throw std::runtime_error("No Source rig");
 thread_local std::vector<btTransform> palette;palette.clear();palette.reserve(p.sourceRig->bones.size());
 for(size_t i=0;i<p.sourceRig->bones.size();i++){
  rawIndex(LUA,table,double(i*2+1));auto position=vector(LUA,-1);LUA->Pop();
  rawIndex(LUA,table,double(i*2+2));auto a=LUA->GetAngle(-1);LUA->Pop();
  if(!std::isfinite(a.x)||!std::isfinite(a.y)||!std::isfinite(a.z))throw std::runtime_error("Invalid presentation angle");
  btQuaternion q;q.setEulerZYX(a.y*SIMD_RADS_PER_DEG,a.x*SIMD_RADS_PER_DEG,a.z*SIMD_RADS_PER_DEG);palette.emplace_back(q,position);
 }
 p.submitPresentationPose(palette,timestamp,frame);
}
FUNCTION(SubmitPresentationPose) {readPresentation(LUA,world().get(number(LUA,1)),2,LUA->GetNumber(3),number(LUA,4));LUA->PushBool(true);return 1;} END_FUNCTION
// Bone-to-world matrices straight from Entity:GetBoneMatrix (Lua Matrix userdata, a
// row-major 4x4 VMatrix). Columns are normalised so bone scale, which the angle path
// dropped, does not reach the rotation.
// The ordinary indexed carrier has a Source renderable. Client-only copies
// and legacy entities keep their Lua bone adapters and copy corrections.
FUNCTION(CapturePresentationBones) {
 const auto id=number(LUA,1), frame=number(LUA,5);
 const int entity=sourceEntityIndex(number(LUA,2));
 const float time=float(LUA->GetNumber(4));
 auto& owner=world().get(id);
 owner.capturedBoneFrame.reset();
 if(!owner.presentationDriven || !owner.sourceRig || owner.sceneOwner!=uint64_t(entity) ||
    !LUA->IsType(3,GarrysMod::Lua::Type::Table)){LUA->PushBool(false);return 1;}
 std::array<SourceBoneMatrix,128> bones;
 const auto count=owner.sourceRig->bones.size();
 if(count>bones.size() || !readSourceBoneCache(entity,std::span(bones).first(count),time)){
  LUA->PushBool(false);return 1;
 }
 // An engine bone callback can enter Lua. Resolve the instance again after it.
 auto& p=world().get(id);
 if(!p.sourceRig || p.sourceRig->bones.size()!=count || p.sceneOwner!=uint64_t(entity)){
  LUA->PushBool(false);return 1;
 }
 // Each bone's scale too (ADR 0376). A bone scaled to nothing keeps its parent's rotation as at rest, else its own
 // last one: it carries the parts hanging from it, which it scales to nothing with it.
 const bool previous=p.capturedBones.size()==count;
 p.capturedBones.resize(count);p.capturedScales.resize(count);
 for(size_t i=0;i<count;i++){
  btQuaternion fallback;const btQuaternion* hint=nullptr;const int parent=p.sourceRig->bones[i].parent;
  if(parent>=0&&size_t(parent)<i){fallback=(p.capturedBones[size_t(parent)]*p.sourceRig->bones[size_t(parent)].rest.inverse()*p.sourceRig->bones[i].rest).getRotation();hint=&fallback;}
  else if(previous){fallback=p.capturedBones[i].getRotation();hint=&fallback;}
  auto bone=presentationBone(bones[i].m,hint);
  p.capturedBones[i]=bone.transform;p.capturedScales[i]=bone.scale;
  LUA->PushNumber(double(i+1));LUA->RawGet(3);
  auto matrix=LUA->GetUserType<LuaBoneMatrix>(-1,GarrysMod::Lua::Type::Matrix);
  if(!matrix){LUA->Pop();throw std::runtime_error("Missing capture matrix");}
  copyBoneMatrix(bones[i],*matrix);LUA->Pop();
 }
 p.capturedBoneFrame=frame;
 LUA->PushBool(true);return 1;
} END_FUNCTION
static void readPresentationMatrices(GarrysMod::Lua::ILuaBase* LUA,Instance& p,int table,double timestamp,uint64_t frame){
 if(!p.sourceRig)throw std::runtime_error("No Source rig");
 thread_local std::vector<btTransform> palette;palette.clear();palette.reserve(p.sourceRig->bones.size());
 thread_local std::vector<btVector3> scales;scales.clear();scales.reserve(p.sourceRig->bones.size());
 const bool previous=p.presentationBones.size()==p.sourceRig->bones.size();
 for(size_t i=0;i<p.sourceRig->bones.size();i++){
  rawIndex(LUA,table,double(i+1));auto matrix=LUA->GetUserType<LuaBoneMatrix>(-1,GarrysMod::Lua::Type::Matrix);
  if(!matrix){LUA->Pop();throw std::runtime_error("Presentation palette entry is not a matrix");}
  // As the capture reads them (CapturePresentationBones): rotation, position and scale.
  btQuaternion fallback;const btQuaternion* hint=nullptr;const int parent=p.sourceRig->bones[i].parent;
  if(parent>=0&&size_t(parent)<i){fallback=(palette[size_t(parent)]*p.sourceRig->bones[size_t(parent)].rest.inverse()*p.sourceRig->bones[i].rest).getRotation();hint=&fallback;}
  else if(previous){fallback=p.presentationBones[i].getRotation();hint=&fallback;}
  auto bone=presentationBone(matrix->m,hint);palette.push_back(bone.transform);scales.push_back(bone.scale);LUA->Pop();
 }
 p.submitPresentationPose(palette,scales,timestamp,frame);
}
FUNCTION(SubmitPresentationMatrixBatch) {
 double timestamp=LUA->GetNumber(2);auto frame=number(LUA,3);
 for(unsigned i=1;;i++){
  rawIndex(LUA,1,i);if(LUA->IsType(-1,GarrysMod::Lua::Type::Nil)){LUA->Pop();break;}
  int entry=LUA->Top();rawIndex(LUA,entry,1);auto& p=world().get(number(LUA,-1));LUA->Pop();
  rawIndex(LUA,entry,2);
  if(LUA->IsType(-1,GarrysMod::Lua::Type::Bool) && LUA->GetBool(-1)){
   if(p.capturedBoneFrame!=frame)throw std::runtime_error("No carrier bone capture for this frame");
   p.capturedBoneFrame.reset();p.submitPresentationPose(p.capturedBones,p.capturedScales,timestamp,frame);
  }else readPresentationMatrices(LUA,p,LUA->Top(),timestamp,frame);
  LUA->Pop(2);
 }
 LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(SubmitPresentationBatch) {
 double timestamp=LUA->GetNumber(2);auto frame=number(LUA,3);
 for(unsigned i=1;;i++){
  rawIndex(LUA,1,i);if(LUA->IsType(-1,GarrysMod::Lua::Type::Nil)){LUA->Pop();break;}
  int entry=LUA->Top();rawIndex(LUA,entry,1);auto& p=world().get(number(LUA,-1));LUA->Pop();
  rawIndex(LUA,entry,2);readPresentation(LUA,p,LUA->Top(),timestamp,frame);LUA->Pop(2);
 }
 LUA->PushBool(true);return 1;
} END_FUNCTION
// The animation jumps (a scene cut, loop or seek): the next presented poses within
// arg 2 seconds are carried across instead of simulated (Instance::markTeleport).
FUNCTION(MarkTeleport) {world().get(number(LUA,1)).markTeleport(LUA->GetNumber(2));LUA->PushBool(true);return 1;} END_FUNCTION
// Every vertex of an instance's present pose. Whoever reads them uses the model's vertex numbers, so there must be as many.
static const std::vector<DrawVertex>& posedVertices(Instance& p){
 p.requireCpuVertices();if(!p.snapshot||p.snapshot->vertices.size()!=p.model->vertices.size())throw std::runtime_error("The character has no pose yet");
 return p.snapshot->vertices;
}
FUNCTION(GetAlignmentProbe) {
 auto& p=world().get(number(LUA,1));p.ensureSnapshot();
 // The drawn vertex farthest from every presentation bone and the one nearest the world origin.
 // Partly weighted vertices the samples below skip still show: one left behind at the world
 // origin (issue #6) lies far beyond the model's height from the skeleton. Read as drawn, under
 // hardware skinning from the palette, before the samples force a CPU publish.
 Json farthest=nullptr,nearest=nullptr;const char* skinning=p.snapshot->gpu?"hardware":"cpu";
 {float spread=-1,closest=BT_LARGE_FLOAT;size_t farAt=0,nearAt=0;btVector3 farPos(0,0,0),nearPos(0,0,0);
  p.drawnVertices([&](size_t i,const btVector3& v){
   if(!p.presentationBones.empty()){float d=BT_LARGE_FLOAT;for(auto& bone:p.presentationBones)d=std::min(d,(bone.getOrigin()-v).length2());if(d>spread){spread=d;farAt=i;farPos=v;}}
   if(v.length2()<closest){closest=v.length2();nearAt=i;nearPos=v;}});
  if(spread>=0)farthest={{"index",farAt},{"distance",std::sqrt(spread)},{"position",{farPos.x(),farPos.y(),farPos.z()}},{"modelHeight",(p.model->maximum.y()-p.model->minimum.y())*p.scale/Inch}};
  if(closest<BT_LARGE_FLOAT)nearest={{"index",nearAt},{"distance",std::sqrt(closest)},{"position",{nearPos.x(),nearPos.y(),nearPos.z()}}};}
 posedVertices(p);Json bones=Json::array(),vertices=Json::array();
 if(p.sourceRig)for(size_t i=0;i<p.sourceRig->bones.size();i++){auto& b=p.sourceRig->bones[i];if(b.mmd<0)continue;auto t=p.placement*convert(p.snapshot->bones[b.mmd],p.scale);auto pos=t.getOrigin()/Inch;Json j={{"source",i},{"mmd",b.mmd},{"meshBone",{pos.x(),pos.y(),pos.z()}}};if(i<p.presentationBones.size()){auto v=p.presentationBones[i].getOrigin();j["sourceBone"]={v.x(),v.y(),v.z()};j["error"]=(pos-v).length();}
  // The bone's scale as presented (ADR 0376).
  if(i<p.presentationScales.size()){auto s=p.presentationScales[i];j["scale"]={s.x(),s.y(),s.z()};}bones.push_back(j);}
 // Scaled parts (ADR 0376): the expected place of a vertex includes its bone's part scale (Instance::bonePost).
 auto post=[&](int bone,const btVector3& v){if(bone<0||p.bonePost.size()<size_t(bone+1)*12)return v;const float* a=&p.bonePost[size_t(bone)*12];btVector3 out;for(int r=0;r<3;r++)out[r]=a[r*4]*v.x()+a[r*4+1]*v.y()+a[r*4+2]*v.z()+a[r*4+3];return out;};
 // Independent rigidly weighted vertices detect skinning/bind errors that a bone-only comparison misses.
 for(size_t i=0;i<p.model->vertices.size();i++){auto& v=p.model->vertices[i];if(v.weights[0]<.9999f||v.bones[0]<0||!p.sourceRig)continue;int b=p.sourceControl[v.bones[0]];if(b<0||size_t(b)>=p.presentationBones.size())continue;if(i%37!=0)continue;auto facing=rigMeshBind(*p.sourceRig);auto expected=post(v.bones[0],p.presentationBones[b]*p.sourceRig->bones[b].rest.inverse()*(facing*(toSource(v.position)*p.sourceRig->scale)));auto& d=p.snapshot->vertices[i];auto rendered=btVector3(d.x,d.y,d.z);vertices.push_back({{"index",i},{"sourceBone",b},{"expected",{expected.x(),expected.y(),expected.z()}},{"rendered",{d.x,d.y,d.z}},{"error",(expected-rendered).length()}});if(vertices.size()>=128)break;}
 Json pinned=Json::array();for(size_t i=0;i<p.pinned.size();i++)if(p.pinned[i])pinned.push_back(i);
 Json manualScaled=Json::array();for(size_t i=0;i<p.manualScale.size();i++)if(scaledBone(p.manualScale[i]))manualScaled.push_back(i);
 push(LUA,{{"frame",p.presentationFrame},{"time",p.sourceTimestamp},{"bones",bones},{"vertices",vertices},{"farthestVertex",farthest},{"nearestToOrigin",nearest},{"skinning",skinning},{"scaledParts",!p.bonePost.empty()},{"pinned",pinned},{"manualScaled",manualScaled}});return 1;
} END_FUNCTION
FUNCTION(GetModelAnimationDiagnostics) {auto value=modelAnimationDiagnostics(stringArg(LUA,1));LUA->PushString(value.c_str());return 1;} END_FUNCTION
FUNCTION(CreateEditorPreview) {auto m=asset(stringArg(LUA,1));if(!m)throw std::runtime_error("Asset not loaded");auto host=std::make_unique<World>();host->next=1000000000+context->sequence++;auto rig=json(LUA,2);auto id=host->create(m,{{"backend","source"},{"rigManifest",rig},{"frozen",true}});context->editors[id]=std::move(host);LUA->PushNumber(double(id));return 1;} END_FUNCTION
FUNCTION(GetEditorPreviewBounds) {auto id=number(LUA,1);auto it=context->editors.find(id);if(it==context->editors.end())throw std::runtime_error("Unknown editor preview");auto& p=it->second->get(id);const auto& all=posedVertices(p);btVector3 lo(BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT),hi=-lo;bool found=false;
 for(auto& part:p.snapshot->materials)if(part.alpha>.0001f)for(unsigned i=part.first;i<part.first+part.count;i++){auto& v=all[p.model->indices[i]];btVector3 pos(v.x,v.y,v.z);lo.setMin(pos);hi.setMax(pos);found=true;}
 if(!found){lo={-1,-1,-1};hi={1,1,1};}push(LUA,{{"minimum",{lo.x(),lo.y(),lo.z()}},{"maximum",{hi.x(),hi.y(),hi.z()}}});return 1;} END_FUNCTION
FUNCTION(DestroyEditorPreview) {if(auto it=context->editors.find(number(LUA,1));it!=context->editors.end()){auto gone=std::move(it->second);context->editors.erase(it);retireWorld(std::move(gone));}return 0;} END_FUNCTION
FUNCTION(DrawEditorPreview) {auto id=number(LUA,1);auto it=context->editors.find(id);if(it!=context->editors.end())drawInstanceNative(it->second->get(id),unsigned(number(LUA,2)),stringArg(LUA,3),false);return 0;} END_FUNCTION
FUNCTION(GetMaterialMesh) {
 auto m=asset(stringArg(LUA,1));if(!m)throw std::runtime_error("Asset not loaded");size_t index=number(LUA,2);if(index>=m->materials.size())throw std::runtime_error("Invalid material slot");float scale=float(LUA->GetNumber(3));if(!std::isfinite(scale)||scale<=0)throw std::runtime_error("Invalid mesh scale");
 auto& part=m->materials[index];Json vertices=Json::array(),indices=Json::array();std::map<unsigned,unsigned> seen;
 for(unsigned i=part.first;i<part.first+std::min(part.count,90000u);i++){auto vi=m->indices[i];auto [it,added]=seen.emplace(vi,unsigned(seen.size()));if(added){auto& v=m->vertices[vi];auto p=toSource(v.position)*scale,n=toSource(v.normal);vertices.push_back({p.x(),p.y(),p.z(),n.x(),n.y(),n.z(),v.uv[0],v.uv[1]});}indices.push_back(it->second);}
 push(LUA,{{"vertices",vertices},{"indices",indices}});return 1;
} END_FUNCTION
FUNCTION(GetMaterialPositions) {auto& p=world().get(number(LUA,1));auto index=number(LUA,2);if(index>=p.model->materials.size())throw std::runtime_error("Invalid material slot");const auto& all=posedVertices(p);Json out=Json::array();auto& part=p.model->materials[index];for(unsigned i=part.first;i<part.first+std::min(part.count,90000u);i++){auto& v=all[p.model->indices[i]];out.push_back({v.x,v.y,v.z});}push(LUA,out);return 1;} END_FUNCTION
// The mesh separator (props/mesh_prop.hpp). SeparatorMesh: the instance's visible parts as one mesh for selecting,
// as three values: a JSON string (posed, asset, parts: slot, name, public material, base texture hash, first triangle
// in this mesh and in the model, triangles), the positions (x y z of each vertex: the drawn world positions, or the
// rest positions at the instance's scale) and the corners (1-based vertex numbers, outward counter-clockwise like the
// static props) as Lua tables. Tables, not JSON: a character has up to millions of numbers, and GMod's JSON reader
// stops arrays at 15,000 entries unless told otherwise.
FUNCTION(SeparatorMesh) {
 auto& p=world().get(number(LUA,1));const bool posed=LUA->GetBool(2);const auto& model=*p.model;
 if(posed)posedVertices(p);
 const float unit=p.scale/Inch;
 // Everything that can fail first; the tables are filled afterwards.
 Json parts=Json::array();std::vector<size_t> slots;size_t triangles=0;
 for(size_t slot=0;slot<model.materials.size();slot++){
  const auto& mat=model.materials[slot];
  if(slot<p.materialVisible.size()&&!p.materialVisible[slot])continue;
  float alpha=p.snapshot&&slot<p.snapshot->materials.size()?p.snapshot->materials[slot].alpha:mat.alpha;if(alpha<=.0001f)continue;
  const size_t first=mat.first/3,count=mat.count/3;if(!count)continue;
  if(triangles+count>2000000)throw std::runtime_error("The model is too large to select from (over two million triangles)");
  parts.push_back({{"slot",slot},{"name",mat.name},{"path",materialPath(model.id,slot,mat.name)},{"base",mat.base},{"first",triangles},{"modelFirst",first},{"count",count}});
  slots.push_back(slot);triangles+=count;
 }
 std::vector<int64_t> remap(model.vertices.size(),-1);std::vector<uint32_t> order,corners;order.reserve(model.vertices.size());corners.reserve(triangles*3);
 for(auto slot:slots){
  const auto& mat=model.materials[slot];
  for(size_t t=mat.first/3;t<mat.first/3+mat.count/3;t++){
   // toSource is a reflection: the second and third corners swap for outward counter-clockwise.
   const uint32_t corner[3]={model.indices[t*3],model.indices[t*3+2],model.indices[t*3+1]};
   for(auto v:corner){if(remap[v]<0){remap[v]=int64_t(order.size());order.push_back(v);}corners.push_back(uint32_t(remap[v]));}
  }
 }
 Json meta={{"posed",posed},{"asset",model.id},{"parts",parts},{"vertices",order.size()},{"triangles",triangles}};
 auto text=meta.dump(-1,' ',false,Json::error_handler_t::replace);
 // Read before anything is pushed: a push can run Lua (the garbage collector's finalizers), which may remove the instance.
 std::vector<float> positions;positions.reserve(order.size()*3);
 for(auto v:order){
  btVector3 pos;if(posed){const auto& d=p.snapshot->vertices[v];pos={d.x,d.y,d.z};}else pos=toSource(model.vertices[v].position)*unit;
  for(float f:{float(pos.x()),float(pos.y()),float(pos.z())})positions.push_back(std::isfinite(f)?f:0.f);
 }
 LUA->PushString(text.c_str(),unsigned(text.size()));
 LUA->CreateTable();double key=1;
 for(float f:positions){LUA->PushNumber(key++);LUA->PushNumber(double(f));LUA->SetTable(-3);}
 LUA->CreateTable();key=1;
 for(auto c:corners){LUA->PushNumber(key++);LUA->PushNumber(double(c)+1);LUA->SetTable(-3);}
 return 3;
} END_FUNCTION
// PropFromMesh(request JSON[, instance]): starts the worker's "mesh" job. With an instance the piece is a character's:
// the request names its triangles (model triangle indices), the pose ("current": the drawn vertices; "rest": the
// model's at the instance's scale), the name and the collision; this fills in the vertices around their centre,
// normals, UVs and the materials (each part's texture by its content hash, its public material as source_material).
// Without one, Lua gave the whole piece (a vanilla model's, already around its centre). Returns the job and the
// centre (world, for the current pose) the vertices are relative to.
FUNCTION(PropFromMesh) {
 auto options=json(LUA,1);if(!options.is_object())throw std::runtime_error("Invalid piece");
 Json origin=Json::array({0.,0.,0.});
 if(LUA->IsType(2,GarrysMod::Lua::Type::Number)){
  auto& p=world().get(number(LUA,2));const auto& model=*p.model;
  auto pose=options.value("pose",std::string("current"));if(pose!="current"&&pose!="rest")throw std::runtime_error("Unknown pose");
  const auto& list=options.at("triangles");if(!list.is_array()||list.empty())throw std::runtime_error("Select at least one triangle");
  const size_t triangleCount=model.indices.size()/3;if(list.size()>triangleCount||list.size()>2000000)throw std::runtime_error("Too many triangles");
  const bool posed=pose=="current";
  if(posed)posedVertices(p);
  const float unit=p.scale/Inch;
  // The part of each triangle: the parts cover the indices in order.
  std::vector<size_t> starts;for(auto& m:model.materials)starts.push_back(m.first/3);
  auto slotOf=[&](size_t t){return size_t(std::upper_bound(starts.begin(),starts.end(),t)-starts.begin())-1;};
  std::vector<int64_t> remap(model.vertices.size(),-1);std::vector<btVector3> positions,normals;std::vector<std::array<float,2>> uvs;
  std::vector<uint32_t> corners;std::vector<size_t> triangleSlots;std::map<size_t,size_t> slotMaterial;Json materials=Json::array();
  std::vector<uint8_t> seen(triangleCount,0);
  for(auto& entry:list){
   double d=entry.is_number()?entry.get<double>():-1;if(!(d>=0)||d!=std::floor(d)||d>=double(triangleCount))throw std::runtime_error("Invalid triangle in the selection");
   const size_t t=size_t(d);if(seen[t])continue;seen[t]=1;
   const size_t slot=slotOf(t);
   if(!slotMaterial.contains(slot)){
    const auto& mat=model.materials[slot];slotMaterial[slot]=materials.size();
    auto c=[](float v){return std::clamp(std::isfinite(v)?v:0.f,0.f,1.f);};
    materials.push_back({{"name",mat.name},{"color",{c(mat.diffuse.x()),c(mat.diffuse.y()),c(mat.diffuse.z()),c(mat.alpha)}},{"two_sided",mat.twoSided},{"alpha_mode",mat.alpha<.999f?"blend":"opaque"},
     {"specular",{c(mat.specular.x()),c(mat.specular.y()),c(mat.specular.z())}},{"shininess",std::clamp(std::isfinite(mat.power)?mat.power:0.f,0.f,1000.f)},{"ambient",{c(mat.ambient.x()),c(mat.ambient.y()),c(mat.ambient.z())}},
     {"source_shading","pmx"},{"sphere_mode",std::clamp(mat.sphereMode,0,3)},{"base_texture",validId(mat.base)?mat.base:std::string()},{"source_material",materialPath(model.id,slot,mat.name)}});
   }
   triangleSlots.push_back(slotMaterial[slot]);
   const uint32_t corner[3]={model.indices[t*3],model.indices[t*3+2],model.indices[t*3+1]};
   for(auto v:corner){
    if(remap[v]<0){
     remap[v]=int64_t(positions.size());
     if(posed){const auto& dv=p.snapshot->vertices[v];positions.push_back({dv.x,dv.y,dv.z});normals.push_back({dv.nx,dv.ny,dv.nz});}
     else{positions.push_back(toSource(model.vertices[v].position)*unit);normals.push_back(toSource(model.vertices[v].normal));}
     uvs.push_back({model.vertices[v].uv[0],model.vertices[v].uv[1]});
    }
    corners.push_back(uint32_t(remap[v]));
   }
  }
  // Around the centre of its bounds: the fast hull refuses a piece far from its origin, and the prop spawns there.
  btVector3 lo(BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT),hi=-lo;for(auto& q:positions){lo.setMin(q);hi.setMax(q);}
  const btVector3 centre=(lo+hi)*.5f;origin=Json::array({centre.x(),centre.y(),centre.z()});
  Json vertices=Json::array();
  for(size_t i=0;i<positions.size();i++){auto q=positions[i]-centre;auto n=normals[i];for(float v:{q.x(),q.y(),q.z(),n.x(),n.y(),n.z(),uvs[i][0],uvs[i][1]})vertices.push_back(std::isfinite(v)?v:0.f);}
  options["vertices"]=std::move(vertices);options["indices"]=std::move(corners);options["triangle_materials"]=std::move(triangleSlots);options["materials"]=std::move(materials);
  options["separated_from"]={{"kind","character"},{"asset",model.id},{"pose",pose}};options.erase("triangles");
 }
 options["kind"]="mesh";
 LUA->PushNumber(double(launch(false,"",options)));push(LUA,origin);return 2;
} END_FUNCTION
FUNCTION(CreatePreview) {auto m=asset(stringArg(LUA,1));if(!m)throw std::runtime_error("Asset not loaded");retireWorld(std::exchange(context->preview,std::make_unique<World>()));auto options=json(LUA,2);options["center"]={0,0,0};options["frozen"]=true;auto id=context->preview->create(m,options);LUA->PushNumber(double(id));return 1;} END_FUNCTION
FUNCTION(ClearPreview) {retireWorld(std::move(context->preview));return 0;} END_FUNCTION
FUNCTION(DrawPreview) {if(context->preview)drawInstanceNative(context->preview->get(number(LUA,1)),unsigned(number(LUA,2)),stringArg(LUA,3),LUA->GetBool(4));return 0;} END_FUNCTION
FUNCTION(Draw) {RenderTint tint;if(LUA->IsType(5,GarrysMod::Lua::Type::Vector)){auto rgb=vector(LUA,5);tint.r=rgb.x();tint.g=rgb.y();tint.b=rgb.z();}if(LUA->IsType(6,GarrysMod::Lua::Type::Number))tint.a=float(LUA->GetNumber(6));for(float v:{tint.r,tint.g,tint.b,tint.a})if(!std::isfinite(v)||v<0||v>1)throw std::runtime_error("Invalid entity render tint");drawNative(number(LUA,1),unsigned(number(LUA,2)),stringArg(LUA,3),LUA->GetBool(4),tint);return 0;} END_FUNCTION
// Per-part engine material names for the native passes, registered once per asset. "soft"
// (optional, '' for a part without) names the blended copies that draw the soft triangles,
// "core" (optional, Source only) the copies alpha-tested at 247/255 that draw their opaque texels.
FUNCTION(SetInstanceMaterials) {auto& p=world().get(number(LUA,1));auto names=json(LUA,2);p.colorNames=names.value("color",std::vector<std::string>{});p.depthNames=names.value("depth",std::vector<std::string>{});p.softNames=names.value("soft",std::vector<std::string>{});p.coreNames=names.value("core",std::vector<std::string>{});if(p.colorNames.size()!=p.model->materials.size()||p.depthNames.size()!=p.model->materials.size()||(!p.softNames.empty()&&p.softNames.size()!=p.model->materials.size())||(!p.coreNames.empty()&&p.coreNames.size()!=p.model->materials.size()))throw std::runtime_error("Material names do not match the model");LUA->PushBool(true);return 1;} END_FUNCTION
// One call per entity and pass: (instance, translucent pass, depth pass, override JSON or nil, tint vector, alpha).
// Default parts belong to the opaque pass; override materials go to the pass their flags select, as the Lua loop did.
// A default part with soft triangles and a soft-alpha material blends those once
// (renderer.hpp softAlphaPass): on Source its opaque draw splits into its firm triangles
// and its soft ones' core, and the translucent pass blends the soft ones; under RTX Remix
// the opaque pass draws the firm ones and blends the soft ones.
FUNCTION(DrawInstance) {
 const bool translucent=LUA->GetBool(2),depth=LUA->GetBool(3);
 // A part's override material, and whether it is translucent. Reading a material can run Lua (its proxies), so all are
 // read before the instance and its names are. One that is missing stops the draw only if a drawn part uses it.
 struct Override{std::string name;bool translucent=false;std::exception_ptr missing;};
 std::unordered_map<unsigned,Override> overrides;
 if(LUA->IsType(4,GarrysMod::Lua::Type::String)){
  // items() is a proxy referencing its JSON owner. Iterating a temporary
  // destroyed that owner before the loop and corrupted restored submaterials.
  const auto values=json(LUA,4);
  for(const auto& [key,value]:values.items())overrides[unsigned(std::stoul(key))].name=value.get<std::string>();
  if(!depth)for(auto& [part,item]:overrides)try{item.translucent=materialIsTranslucent(item.name);}catch(...){item.missing=std::current_exception();}
 }
 RenderTint tint;if(LUA->IsType(5,GarrysMod::Lua::Type::Vector)){auto rgb=vector(LUA,5);tint.r=rgb.x();tint.g=rgb.y();tint.b=rgb.z();}if(LUA->IsType(6,GarrysMod::Lua::Type::Number))tint.a=float(LUA->GetNumber(6));
 for(float v:{tint.r,tint.g,tint.b,tint.a})if(!std::isfinite(v)||v<0||v>1)throw std::runtime_error("Invalid entity render tint");
 if(tint.a<=0)return 0;
 {
 DrawScope drawing;auto& p=world().get(number(LUA,1));
 struct ViewRestore{Instance& p;~ViewRestore(){p.renderView=0;}} restoreView{p};p.renderView=LUA->GetBool(7)?1:0;
 auto& names=depth?p.depthNames:p.colorNames;if(names.size()!=p.model->materials.size())throw std::runtime_error("Material names are not registered for this instance");
 const int softPass=depth||p.softNames.size()!=names.size()?0:softAlphaPass();
 std::vector<PartDraw> parts;parts.reserve(names.size());
 for(unsigned i=0;i<names.size();i++){
  if(i<p.materialVisible.size()&&!p.materialVisible[i])continue;
  const std::string* name=&names[i];
  if(!depth){bool translucentPart=false;auto o=overrides.find(i);if(o!=overrides.end()){if(o->second.missing)std::rethrow_exception(o->second.missing);name=&o->second.name;translucentPart=o->second.translucent;}
   else if(softPass&&!p.softNames[i].empty()&&p.model->materials[i].softTriangles){
    if(softPass==2){if(!translucent){parts.push_back({i,*name,TriangleSubset::Firm});parts.push_back({i,p.softNames[i],TriangleSubset::Soft});}continue;}
    if(translucent){parts.push_back({i,p.softNames[i],TriangleSubset::Soft});continue;}
    if(i<p.coreNames.size()&&!p.coreNames[i].empty()){parts.push_back({i,*name,TriangleSubset::Firm});parts.push_back({i,p.coreNames[i],TriangleSubset::Soft});continue;}
   }
   if(translucentPart!=translucent)continue;}
  parts.push_back({i,*name});
 }
 drawInstanceNativeBatch(p,parts,tint);
 }
 // An error raised by an earlier draw on Source's render thread (queued mode).
 if(auto error=takeAsyncRenderError();!error.empty()){LUA->PushNil();LUA->PushString(error.c_str());return 2;}
 return 0;
} END_FUNCTION
FUNCTION(RenderStatus) {LUA->PushString(rendererStatus().c_str());return 1;} END_FUNCTION
FUNCTION(CheckRenderer) {checkRenderer();LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(RenderStats) {LUA->PushString(rendererStats().c_str());return 1;} END_FUNCTION
FUNCTION(GetLightingState) {LUA->PushString(renderLightingState().c_str());return 1;} END_FUNCTION
FUNCTION(SetFlashlightOverlapGuard) {setLightOverlapGuard(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(SetSoftAlpha) {setSoftAlpha(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(RenderFrameStats) {LUA->PushString(renderFrameStats().c_str());return 1;} END_FUNCTION
FUNCTION(SetNativeVertexCache) {setNativeVertexCache(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(SetCompactVertices) {setCompactVertices(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(SetGpuSkinning) {setGpuSkinning(LUA->GetBool(1));return 0;} END_FUNCTION
// RTX Remix: vertices skinned where they are uploaded; parts that look alike drawn as one, in draws of at most so many triangles.
FUNCTION(SetStreamedSkinning) {setStreamedSkinning(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(SetMergedParts) {setMergedParts(LUA->GetBool(1),LUA->IsType(2,GarrysMod::Lua::Type::Number)?unsigned(number(LUA,2)):50000u);return 0;} END_FUNCTION
// Render frames since the instance was last drawn in any pass (color, depth, flashlight or shadow).
FUNCTION(SetPoseSmoothing) {world().poseSmoothing=LUA->GetBool(1);return 0;} END_FUNCTION
FUNCTION(GetDrawAge) {auto& p=world().get(number(LUA,1));LUA->PushNumber(p.lastDrawFrame?double(renderFrameNumber()-p.lastDrawFrame):1e9);return 1;} END_FUNCTION
// The presentation check runs on the game thread between frame jobs. A healthy instance
// needs no snapshot of its secondary world and no JSON report.
FUNCTION(HasSourceError) {LUA->PushBool(!world().get(number(LUA,1)).sourceError.empty());return 1;} END_FUNCTION
FUNCTION(SetupSourceLighting) {auto p=vector(LUA,1);setupSourceLighting(p.x(),p.y(),p.z());LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(RegisterSourceShadow) {
 auto instance=number(LUA,2);int key;void* physics=nullptr;
 if(LUA->IsType(1,GarrysMod::Lua::Type::PhysObj)){
  physics=LUA->GetUserType<void>(1,GarrysMod::Lua::Type::PhysObj);
  if(!physics||instance>1000000000)throw std::runtime_error("Source shadow physics object not available");key=int(1048576+instance);
 }else key=sourceEntityIndex(number(LUA,1));
 registerSourceShadow(key,instance,json(LUA,3).get<std::vector<std::string>>(),float(LUA->GetNumber(4)),physics);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(RemoveSourceShadow) {removeSourceShadow(int(number(LUA,1)));return 0;} END_FUNCTION
FUNCTION(SetSecondaryBroadphase) {setSecondaryBroadphaseDefault(stringArg(LUA,1));LUA->PushString(secondaryBroadphaseDefault().c_str());return 1;} END_FUNCTION
FUNCTION(SetWorkers) {for(auto& [id,p]:world().instances)if(p->secondary)p->secondary->waitAsyncIdle();drainRenderQueue();/* queued draws stream vertices on the pool */setWorkerCount(unsigned(number(LUA,1)));LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetSecondaryTuning) {double accuracy=LUA->GetNumber(1);if(!std::isfinite(accuracy)||accuracy<-1||accuracy>100||std::floor(accuracy)!=accuracy)throw std::runtime_error("Physics accuracy must be -1, 0, or 1–100");Secondary::setTuning(int(accuracy),float(LUA->GetNumber(2)),float(LUA->GetNumber(3)),LUA->GetBool(4),float(LUA->GetNumber(5)));LUA->PushBool(true);return 1;} END_FUNCTION
// The water surface around one character as a Source height, or none (no number): with
// SetSecondaryBuoyancy on, its hair and clothing float below that height.
FUNCTION(SetSecondaryWater) {auto& p=world().get(number(LUA,1));if(LUA->IsType(2,GarrysMod::Lua::Type::Number)){double height=LUA->GetNumber(2);if(!std::isfinite(height)||std::abs(height)>1e6)throw std::runtime_error("Invalid water height");p.waterHeight=float(height);}else p.waterHeight=std::numeric_limits<float>::quiet_NaN();LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetSecondaryBuoyancy) {Secondary::setBuoyancy(LUA->GetBool(1),float(LUA->GetNumber(2)),float(LUA->GetNumber(3)));LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(SetSecondaryWaitBudget) {Secondary::setAsyncWaitBudget(LUA->GetNumber(1));return 0;} END_FUNCTION
FUNCTION(SetSpringRelativeDamping) {setSpringRelativeDamping(LUA->GetBool(1));LUA->PushBool(springRelativeDamping());return 1;} END_FUNCTION
// Diagnostic A/B switch for the narrowphase mid-phase gate (harness only; the gate is exact).
FUNCTION(SetSecondaryMidphase) {setMidphaseGate(LUA->GetBool(1));LUA->PushBool(midphaseGate());return 1;} END_FUNCTION
FUNCTION(SetRenderSuspended) {setRenderSuspended(LUA->GetBool(1));return 0;} END_FUNCTION
FUNCTION(SetSecondarySleep) {Secondary::setSleepPolicy(LUA->GetBool(1),float(LUA->GetNumber(2)),float(LUA->GetNumber(3)),float(LUA->GetNumber(4)),LUA->IsType(5,GarrysMod::Lua::Type::Number)?float(LUA->GetNumber(5)):.02f);return 0;} END_FUNCTION
#ifndef MMDHL_SERVER
// Physical fingers (hands/system.hpp). SetHands(instance, on[, leftMode, rightMode, lift, contacts]): a carrier's hands
// simulated from the next frame (modes: 0 a pose another tool set is held, 1 passive, 2 held); off gives the bones
// back to the Source pose. Returns whether a hand could be built.
FUNCTION(SetHands) {
 auto& p=world().get(number(LUA,1));
 if(!LUA->GetBool(2)){p.hands.reset();p.poseDirty=true;LUA->PushBool(true);return 1;}
 if(!p.sourceRig)throw std::runtime_error("Not a carrier");
 if(!p.hands)p.hands=std::make_unique<hands::InstanceHands>(p);
 auto& h=*p.hands;
 for(int side=0;side<2;side++)if(LUA->IsType(3+side,GarrysMod::Lua::Type::Number))h.mode[side]=std::clamp(int(LUA->GetNumber(3+side)),0,2);
 if(LUA->IsType(5,GarrysMod::Lua::Type::Bool))h.lift=LUA->GetBool(5);
 if(LUA->IsType(6,GarrysMod::Lua::Type::Bool))h.contacts=LUA->GetBool(6);
 p.poseDirty=true;LUA->PushBool(h.usable());return 1;
} END_FUNCTION
FUNCTION(GetHandsInfo) {auto& p=world().get(number(LUA,1));if(!p.hands){LUA->PushNil();return 1;}push(LUA,p.hands->info(p));return 1;} END_FUNCTION
// The realm's gravity in Source units/s2 (physenv.GetGravity()).
FUNCTION(SetHandsEnvironment) {
 btVector3 g(float(LUA->GetNumber(1)),float(LUA->GetNumber(2)),float(LUA->GetNumber(3)));
 for(int k=0;k<3;k++)if(!std::isfinite(g[k])||std::fabs(g[k])>1e5f)throw std::runtime_error("Invalid gravity");
 hands::shared().gravity=g*Inch;return 0;
} END_FUNCTION
namespace {
std::array<float,12> rows(const LuaBoneMatrix& m){std::array<float,12> out{};for(int r=0;r<3;r++)for(int c=0;c<4;c++){float v=m.m[r][c];if(!std::isfinite(v)||std::fabs(v)>1e7f)throw std::runtime_error("Invalid matrix");out[size_t(r*4+c)]=v;}return out;}
std::vector<float> numbers(GarrysMod::Lua::ILuaBase* LUA,int table,size_t limit){
 if(!LUA->IsType(table,GarrysMod::Lua::Type::Table))return {};
 const int count=LUA->ObjLen(table);if(count<0||size_t(count)>limit)throw std::runtime_error("Too many values");
 std::vector<float> out;out.reserve(size_t(count));
 for(int i=1;i<=count;i++){LUA->PushNumber(double(i));LUA->RawGet(table);double v=LUA->GetNumber(-1);LUA->Pop();if(!std::isfinite(v)||std::fabs(v)>1e7)throw std::runtime_error("Invalid number");out.push_back(float(v));}
 return out;
}
}
// The entities near active hands this frame: {{key, mesh, matrix[, bones]}, ...}; a mesh not yet given is listed by
// HandsMissingMeshes and the entity is skipped until it is.
FUNCTION(SetHandsProps) {
 auto& sh=hands::shared();std::vector<hands::PropView> list;
 if(LUA->IsType(1,GarrysMod::Lua::Type::Table)){
  const int count=LUA->ObjLen(1);if(count<0||count>256)throw std::runtime_error("Too many entities");
  std::lock_guard lock(sh.mutex);
  for(int i=1;i<=count;i++){
   LUA->PushNumber(double(i));LUA->RawGet(1);const int entry=LUA->Top();
   hands::PropView v;
   LUA->PushNumber(1);LUA->RawGet(entry);v.key=number(LUA,-1);LUA->Pop();
   LUA->PushNumber(2);LUA->RawGet(entry);std::string mesh=stringArg(LUA,-1);LUA->Pop();
   LUA->PushNumber(3);LUA->RawGet(entry);auto matrix=LUA->GetUserType<LuaBoneMatrix>(-1,GarrysMod::Lua::Type::Matrix);if(!matrix)throw std::runtime_error("Expected a matrix");v.matrix=rows(*matrix);LUA->Pop();
   LUA->PushNumber(4);LUA->RawGet(entry);const int bones=LUA->Top();
   if(LUA->IsType(bones,GarrysMod::Lua::Type::Table)){const int n=LUA->ObjLen(bones);if(n<0||n>256)throw std::runtime_error("Too many bones");
    for(int b=1;b<=n;b++){LUA->PushNumber(double(b));LUA->RawGet(bones);auto m=LUA->GetUserType<LuaBoneMatrix>(-1,GarrysMod::Lua::Type::Matrix);if(!m)throw std::runtime_error("Expected a bone matrix");v.bones.push_back(rows(*m));LUA->Pop();}}
   LUA->Pop();LUA->Pop();
   if(auto it=sh.meshes.find(mesh);it!=sh.meshes.end())v.mesh=it->second;else{sh.missing.insert(mesh);continue;}
   list.push_back(std::move(v));
  }
 }
 sh.props=std::move(list);return 0;
} END_FUNCTION
FUNCTION(HandsMissingMeshes) {Json out=Json::array();{auto& sh=hands::shared();std::lock_guard lock(sh.mutex);for(auto& k:sh.missing)out.push_back(k);}push(LUA,out);return 1;} END_FUNCTION
// HandsSetMesh(key, corners, bones, bind): a model's triangles (9 numbers each, model space, Source units, wound so
// that their normal faces out), optionally each triangle's dominant bone and each bone's 3x4 bind matrix (12 numbers).
FUNCTION(HandsSetMesh) {
 std::string key=stringArg(LUA,1);if(key.empty()||key.size()>512)throw std::runtime_error("Invalid mesh key");
 auto corners=numbers(LUA,2,9*400000);if(corners.size()%9)throw std::runtime_error("Corners come in nines");
 auto bones=numbers(LUA,3,400000);auto bind=numbers(LUA,4,12*256);if(bind.size()%12)throw std::runtime_error("Bind matrices come in twelves");
 auto mesh=std::make_shared<hands::PropMesh>();
 mesh->triangles.resize(corners.size()/9);
 for(size_t t=0;t<mesh->triangles.size();t++){for(int k=0;k<9;k++){mesh->triangles[t][size_t(k)]=corners[t*9+size_t(k)];mesh->radius=std::max(mesh->radius,std::fabs(corners[t*9+size_t(k)]));}}
 mesh->radius*=1.7320508f;
 if(bones.size()==mesh->triangles.size()){mesh->bones.reserve(bones.size());for(float b:bones)mesh->bones.push_back(int(b));}
 for(size_t b=0;b+12<=bind.size();b+=12){std::array<float,12> m{};std::copy_n(&bind[b],12,m.begin());mesh->bind.push_back(m);}
 // Every model gets the tree: a skinned model reported without its bones is placed whole by its entity's matrix.
 mesh->bvh.build(mesh->triangles);
 if(mesh->bones.empty()){mesh->triangles.clear();mesh->triangles.shrink_to_fit();}
 auto& sh=hands::shared();std::lock_guard lock(sh.mutex);sh.meshes[key]=mesh;sh.missing.erase(key);
 if(sh.meshes.size()>512)sh.meshes.erase(sh.meshes.begin());
 return 0;
} END_FUNCTION
// HandsLoadMap(name, size, read(offset, length) -> bytes): the map's brushes, displacements and static props, read
// from the BSP through Lua (GAME path) and parsed on a worker. HandsMapState() says how far it is.
FUNCTION(HandsLoadMap) {
 auto& sh=hands::shared();
 std::string name=stringArg(LUA,1);const double size=LUA->GetNumber(2);
 if(!std::isfinite(size)||size<=0||size>4e9||std::floor(size)!=size||!LUA->IsType(3,GarrysMod::Lua::Type::Function))throw std::runtime_error("Expected a map name, size and reader");
 if(sh.mapState.load()==1)throw std::runtime_error("A map is loading");
 {std::lock_guard lock(sh.mutex);sh.mapName=name;sh.mapError.clear();}
 std::atomic_store(&sh.map,std::shared_ptr<const hands::MapData>());
 sh.mapState=1;
 std::vector<uint8_t> bytes;
 try{
  bytes=hands::collectMap(size_t(size),[&](size_t offset,std::span<uint8_t> out){
   while(!out.empty()){const size_t length=std::min<size_t>(out.size(),1024*1024);
    LUA->Push(3);LUA->PushNumber(double(offset));LUA->PushNumber(double(length));
    if(LUA->PCall(2,1,0)!=0||!LUA->IsType(-1,GarrysMod::Lua::Type::String))throw std::runtime_error("cannot read the map");
    unsigned received=0;const char* data=LUA->GetString(-1,&received);
    if(!data||received!=length){LUA->Pop();throw std::runtime_error("short map read");}
    std::memcpy(out.data(),data,length);LUA->Pop();offset+=length;out=out.subspan(length);}
  });
 }catch(const std::exception& e){std::lock_guard lock(sh.mutex);sh.mapError=e.what();sh.mapState=3;throw;}
 hands::prepareMap(std::move(bytes));
 LUA->PushBool(true);return 1;
} END_FUNCTION
// HandsFrameStats(): what the hands cost since the last call: their steps and the poses evaluated again for them
// (milliseconds of work summed over the workers), how many of each and the frames.
FUNCTION(HandsFrameStats) {
 auto& c=hands::frameCost();
 Json out={{"stepMs",double(c.stepNs.exchange(0))/1e6},{"evaluateMs",double(c.evaluateNs.exchange(0))/1e6},{"steps",c.steps.exchange(0)},{"evaluations",c.evaluations.exchange(0)},{"frames",c.frames.exchange(0)}};
 push(LUA,out);return 1;
} END_FUNCTION
FUNCTION(HandsMapState) {
 auto& sh=hands::shared();Json out={{"state",sh.mapState.load()}};
 {std::lock_guard lock(sh.mutex);out["name"]=sh.mapName;out["error"]=sh.mapError;}
 if(auto map=std::atomic_load(&sh.map)){out["triangles"]=map->bvh.size();out["props"]=map->geometry.props.size();out["brushes"]=map->geometry.brushes;}
 push(LUA,out);return 1;
} END_FUNCTION
// The static props the map holds within `radius` Source units of a point: {{model, x, y, z, pitch, yaw, roll, scale}, ...}.
FUNCTION(HandsStaticProps) {
 auto& sh=hands::shared();auto map=std::atomic_load(&sh.map);Json out=Json::array();
 if(map){const btVector3 c(float(LUA->GetNumber(1)),float(LUA->GetNumber(2)),float(LUA->GetNumber(3)));const float r=float(LUA->GetNumber(4));
  for(const auto& prop:map->geometry.props){btVector3 o(prop.origin[0],prop.origin[1],prop.origin[2]);if((o-c).length()>r)continue;
   out.push_back({prop.model,prop.origin[0],prop.origin[1],prop.origin[2],prop.angles[0],prop.angles[1],prop.angles[2],prop.scale,prop.skin});if(out.size()>=64)break;}}
 push(LUA,out);return 1;
} END_FUNCTION
#endif
// ---- The life layer (life.hpp; what each call means: LIFE.md beside Source.md) ----
#ifndef MMDHL_SERVER
namespace {
int lifePlayer=-1;                                           // the local player's entity index
struct LifeTotals {unsigned characters=0,resting=0;double ms=0;} lifeTotals;
Instance& lifeInstance(GarrysMod::Lua::ILuaBase* l,int i){auto& p=world().get(number(l,i));if(!p.life)throw std::runtime_error("The character has no life layer");return p;}
float finiteArg(GarrysMod::Lua::ILuaBase* l,int i,const char* what){
 const double v=l->IsType(i,GarrysMod::Lua::Type::Number)?l->GetNumber(i):std::numeric_limits<double>::quiet_NaN();if(!std::isfinite(v)||std::fabs(v)>1e9)throw std::runtime_error(std::string("Invalid ")+what);return float(v);
}
bool given(GarrysMod::Lua::ILuaBase* l,int i){return i<=l->Top()&&!l->IsType(i,GarrysMod::Lua::Type::Nil);}
btVector3 vectorArg(GarrysMod::Lua::ILuaBase* l,int i,const char* what){if(!l->IsType(i,GarrysMod::Lua::Type::Vector))throw std::runtime_error(std::string("Invalid ")+what);const auto v=vector(l,i);if(v.length2()>1e14f)throw std::runtime_error(std::string("Invalid ")+what);return v;}
int boneArg(GarrysMod::Lua::ILuaBase* l,int i){const float v=finiteArg(l,i,"bone");if(v<0||v>255||v!=std::floor(v))throw std::runtime_error("Invalid bone");return int(v);}
// name, value, name, value ... from argument `i` on: all read before any is used.
template<class Name,class Use> void lifePairs(GarrysMod::Lua::ILuaBase* l,int i,const char* what,Name&& named,Use&& use){
 const int n=l->Top()-i+1;if(n<=0||n%2||n>64)throw std::runtime_error(std::string(what)+" takes names and values");
 using Id=typename std::invoke_result_t<Name,std::string_view>::value_type;std::vector<std::pair<Id,double>> all;
 for(;i<l->Top();i+=2){const auto name=stringArg(l,i);const auto id=named(name);if(!id)throw std::runtime_error("Unknown name "+name.substr(0,40));if(!l->IsType(i+1,GarrysMod::Lua::Type::Number)||!std::isfinite(l->GetNumber(i+1)))throw std::runtime_error("Expected a number for "+name.substr(0,40));all.emplace_back(*id,l->GetNumber(i+1));}
 for(const auto& [id,value]:all)use(id,value);
}
void pushLifeHas(GarrysMod::Lua::ILuaBase* l,const life::Anatomy& a){
 using namespace life;l->CreateTable();
 auto flag=[&](const char* key,bool v){l->PushBool(v);l->SetField(-2,key);};auto word=[&](const char* key,const char* v){if(v)l->PushString(v);else l->PushBool(false);l->SetField(-2,key);};auto num=[&](const char* key,float v){l->PushNumber(v);l->SetField(-2,key);};
 const bool lids=a.has(KeyBlink)||a.has(KeyBlinkL);
 word("lids",a.has(KeyBlinkL)?"each":lids?"both":nullptr);flag("wide",lids);flag("low",lids);flag("happy",a.has(KeySmile));
 flag("worry",a.has(KeyWorry)||a.has(KeyWorryL));flag("angry",a.has(KeyAngry)||a.has(KeyAngryL));flag("up",a.has(KeyUp)||a.has(KeyUpL));flag("down",a.has(KeyDown)||a.has(KeyDownL));
 flag("a",a.has(KeyA));flag("i",a.has(KeyI));flag("u",a.has(KeyU));flag("e",a.has(KeyE));flag("o",a.has(KeyO));flag("grit",a.has(KeyTeeth)||a.has(KeyI));flag("smile",a.has(KeyCornerUp)||a.has(KeyCornerUpL));flag("frown",a.has(KeyCornerDown)||a.has(KeyCornerDownL));
 word("look",a.lookMorphs?"morphs":a.bones.eye[0]>=0||a.bones.eye[1]>=0?"bones":nullptr);num("yaw",a.yaw);num("raise",a.raise);num("lower",a.lower);flag("measured",a.eye[0].measured&&a.eye[1].measured);
 flag("fingers",!a.fingers[0].empty()||!a.fingers[1].empty());flag("chest",!a.swell.empty());
 for(auto [name,key]:{std::pair{"tears",KeyTears},{"sweat",KeySweat},{"blush",KeyBlush}})word(name,!a.has(key)?nullptr:a.material[key]?"look":"shape");
}
// Before the characters' workers: where the things are that somebody looks at, and who of those that lie still may breathe.
void prepareLives(){
 auto& frame=life::shared();frame.places.clear();lifeTotals.characters=lifeTotals.resting=0;std::vector<std::pair<float,life::InstanceLife*>> resting;
 for(auto& [id,p]:world().instances){
  if(!p->life)continue;
  if(p->life->gone()){p->life.reset();p->poseDirty=true;continue;}
  if(p->life->failed()||!p->life->seen())continue;
  lifeTotals.characters++;auto& own=*p->life;
  if(own.resting()&&own.moves()){lifeTotals.resting++;resting.emplace_back((own.eyes()-frame.eye).length2(),&own);}else own.allowRest(true);
  const auto& look=own.look();if(look.kind!=life::InstanceLife::Look::Entity||frame.place(look.index))continue;
  life::Frame::Place place;place.entity=look.index;bool found=false;
  if(look.index==lifePlayer&&frame.eyeKnown){place.at=frame.eye;place.eyes=found=true;}
  // Another character: her eyes, whether she has a life of her own or not.
  if(!found)for(auto& [other,q]:world().instances)if(q->sceneOwner==uint64_t(look.index)&&q->sourceRig&&q->presentationBones.size()>6&&q.get()!=p.get()){
   if(q->life&&q->life->seen())place.at=q->life->eyes();else place.at=q->presentationBones[6].getOrigin()+btVector3(0,0,3);place.eyes=found=true;break;}
  // (Another module may have changed the game's table: then this throws, and she looks at nothing.)
  float origin[3];if(!found)try{if(sourceEntityOrigin(look.index,origin)){place.at=btVector3(origin[0],origin[1],origin[2]);found=true;}}catch(const std::exception&){}
  if(found)frame.places.push_back(place);
 }
 std::sort(resting.begin(),resting.end(),[](const auto& a,const auto& b){return a.first<b.first;});
 for(size_t i=0;i<resting.size();i++)resting[i].second->allowRest(float(i)<frame.settings.resting);
}
}
// Who stands in water gets wet, who was in it dries (wet.hpp). Nothing with a renderer that cannot show it, or when the player
// wants none.
void prepareWet(){
 if(!wet::settings().shows()||!wet::api().ready())return;
 static std::vector<std::pair<float,wet::InstanceWet*>> crowd;crowd.clear();const auto& frame=life::shared();
 for(auto& [id,p]:world().instances){
  if(!p->wet){
   if(!std::isfinite(p->waterHeight)||!p->presentationDriven||p->presentationBones.empty())continue;
   float low=1e30f;for(const auto& b:p->presentationBones)low=std::min(low,float(b.getOrigin().z()));if(!(low-4<p->waterHeight))continue;
  }
  const auto body=wet::bodyOf(*p,p->wet?p->wet->anatomy.get():nullptr);if(!body)continue;
  if(!p->wet){if(!(body->lowest<p->waterHeight))continue;p->wet=std::make_unique<wet::InstanceWet>(p->model);p->wet->anatomy=life::anatomyOf(p->model,p->sourceRig);}
  if(frame.eyeKnown)p->wet->seenFrom(frame.eye);
  p->wet->step(*body,p->waterHeight,p->sourceTimestamp);
  if(p->wet->dry())p->wet.reset();else crowd.emplace_back(p->wet->rank(),p->wet.get());
 }
 std::sort(crowd.begin(),crowd.end(),[](const auto& a,const auto& b){return a.first<b.first;});
 for(size_t i=0;i<crowd.size();i++)crowd[i].second->crowded(i>=wet::InstanceWet::Full);
}
// Her wetness, made where there is none yet; nothing while nobody has posed her, or when nothing is shown.
wet::InstanceWet* wetOf(Instance& p){
 if(!wet::settings().shows()||!wet::api().ready())return nullptr;
 if(p.wet)return p.wet.get();
 const auto body=wet::bodyOf(p);if(!body)return nullptr;
 p.wet=std::make_unique<wet::InstanceWet>(p.model);p.wet->anatomy=life::anatomyOf(p.model,p.sourceRig);p.wet->step(*body,std::numeric_limits<float>::quiet_NaN(),p.sourceTimestamp);return p.wet.get();
}
FUNCTION(LifeVersion) {LUA->PushNumber(5);return 1;} END_FUNCTION
// Face Poser needs exactly what the client drew. Group morphs are still unexpanded here, or their children would
// count twice when pasted. Copy only mapped facial channels, before pushing anything that could run a finalizer.
FUNCTION(LifePose) {
 std::array<int,life::KeyCount> ids{};
 std::array<float,life::KeyCount> values{};
 size_t count=0;
 {
  const auto& p=world().get(number(LUA,1));
  if(!p.life||p.life->failed()){LUA->PushNil();return 1;}
  const auto& weights=p.livedMorphs();
  for(int i:p.life->anatomy().morph)if(i>=0&&size_t(i)<weights.size()&&std::isfinite(weights[size_t(i)])){
   ids[count]=i;values[count]=weights[size_t(i)];++count;
  }
 }
 LUA->CreateTable();
 for(size_t k=0;k<count;++k){LUA->PushNumber(ids[k]+1);LUA->PushNumber(values[k]);LUA->RawSet(-3);}
 return 1;
} END_FUNCTION
FUNCTION(SetLife) {
 auto& p=world().get(number(LUA,1));if(!LUA->IsType(2,GarrysMod::Lua::Type::Bool))throw std::runtime_error("Expected true or false");
 if(!LUA->GetBool(2)){if(p.life){if(p.life->failed())p.life.reset();else p.life->leave();p.poseDirty=true;}LUA->PushBool(true);return 1;}
 const double seed=LUA->IsType(3,GarrysMod::Lua::Type::Number)?LUA->GetNumber(3):-1;if(!(seed>=0&&seed<=2147483647)||seed!=std::floor(seed))throw std::runtime_error("Invalid seed");
 if(!p.presentationDriven)throw std::runtime_error("The character is not drawn from a pose");
 if(p.life&&p.life->failed())p.life.reset();
 if(p.life){p.life->stay();p.life->setSeed(uint32_t(seed));}else p.life=std::make_unique<life::InstanceLife>(p,uint32_t(seed));
 // Held while it is pushed: a push can run Lua (the collector's finalizers), which may take the character away.
 static std::shared_ptr<const life::Anatomy> held;held=p.life->anatomyKept();pushLifeHas(LUA,*held);return 1;
} END_FUNCTION
FUNCTION(LifeBody) {
 auto& p=lifeInstance(LUA,1);const auto name=stringArg(LUA,2);const auto body=life::bodyNamed(name);if(!body)throw std::runtime_error("Unknown body "+name.substr(0,40));
 unsigned parts=life::partsOf(*body);if(given(LUA,3)){const float v=finiteArg(LUA,3,"parts");if(v<0||v>float(life::PartAll)||v!=std::floor(v))throw std::runtime_error("Invalid parts");parts=unsigned(v);}
 float seconds=.3f;if(given(LUA,4)){seconds=finiteArg(LUA,4,"seconds");if(seconds<0)throw std::runtime_error("Invalid seconds");}
 p.life->setBody(*body,parts,seconds);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(LifeMood) {auto& p=lifeInstance(LUA,1);lifePairs(LUA,2,"LifeMood",life::moodNamed,[&](life::Mood m,double v){p.life->setMood(m,float(std::clamp(v,0.,1.)));});LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(LifeTemper) {auto& p=lifeInstance(LUA,1);lifePairs(LUA,2,"LifeTemper",life::temperNamed,[&](life::Temper t,double v){p.life->setTemper(t,float(std::clamp(v,0.,1.)));});LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(LifeGaze) {
 using namespace GarrysMod::Lua;auto& p=lifeInstance(LUA,1);life::InstanceLife::Look look;
 const bool nowhere=!given(LUA,2)||(LUA->IsType(2,Type::Bool)&&!LUA->GetBool(2));
 if(given(LUA,3)){look.interest=finiteArg(LUA,3,"interest");if(look.interest<-1||look.interest>1)throw std::runtime_error("Invalid interest");}else if(!nowhere)throw std::runtime_error("Invalid interest");
 if(given(LUA,4)){look.seconds=finiteArg(LUA,4,"seconds");if(look.seconds<0)throw std::runtime_error("Invalid seconds");}
 if(LUA->IsType(2,Type::Vector)){look.kind=life::InstanceLife::Look::Point;look.point=vectorArg(LUA,2,"place");}
 else if(LUA->IsType(2,Type::Number)){
  const float index=finiteArg(LUA,2,"entity index");if(index<0||index>=float(SourceEntitySlots)||index!=std::floor(index))throw std::runtime_error("Invalid entity index");
  look.kind=life::InstanceLife::Look::Entity;look.index=int(index);
  if(given(LUA,5))look.point=vectorArg(LUA,5,"offset");
 }else if(!nowhere)throw std::runtime_error("Expected a place or an entity index");
 p.life->setLook(look);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(LifeGazeSelf) {
 auto& p=lifeInstance(LUA,1);life::InstanceLife::Look look;look.kind=life::InstanceLife::Look::Self;look.index=boneArg(LUA,2);
 look.interest=finiteArg(LUA,3,"interest");if(look.interest<-1||look.interest>1)throw std::runtime_error("Invalid interest");if(given(LUA,4)){look.seconds=finiteArg(LUA,4,"seconds");if(look.seconds<0)throw std::runtime_error("Invalid seconds");}
 p.life->setLook(look);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(LifeEvent) {
 auto& p=lifeInstance(LUA,1);const auto name=stringArg(LUA,2);const auto kind=life::eventNamed(name);if(!kind)throw std::runtime_error("Unknown event "+name.substr(0,40));
 const float strength=finiteArg(LUA,3,"strength");btVector3 way(0,0,0);const bool directed=given(LUA,4);if(directed)way=vectorArg(LUA,4,"direction");
 const int bone=given(LUA,5)?boneArg(LUA,5):-1;int seed=-1;if(given(LUA,6)){const float v=finiteArg(LUA,6,"seed");if(v<0||v>255)throw std::runtime_error("Invalid seed");seed=int(v);}
 // How much air a blow presses out of one who is not there any more, and how long its sound is.
 float air=0,seconds=0;if(given(LUA,7)){air=finiteArg(LUA,7,"air");if(given(LUA,8))seconds=std::clamp(finiteArg(LUA,8,"seconds"),0.f,30.f);}
 p.life->happen(*kind,strength,directed?&way:nullptr,bone,seed,air,seconds);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(LifeSpeak) {
 auto& p=lifeInstance(LUA,1);if(!given(LUA,2)){p.life->hush();LUA->PushBool(true);return 1;}
 auto envelope=stringArg(LUA,2);if(envelope.empty()||envelope.size()>4096)throw std::runtime_error("Invalid envelope");
 const float rate=finiteArg(LUA,3,"rate");if(rate<5||rate>120)throw std::runtime_error("Invalid rate");
 const float seed=given(LUA,4)?finiteArg(LUA,4,"seed"):0.f;auto voice=life::Voice::Cry;if(given(LUA,5)){const auto name=stringArg(LUA,5);const auto v=life::voiceNamed(name);if(!v)throw std::runtime_error("Unknown sound "+name.substr(0,40));voice=*v;}
 float age=0;if(given(LUA,6)){age=finiteArg(LUA,6,"age");if(age<0||age>900)throw std::runtime_error("Invalid age");}
 p.life->speak(std::move(envelope),rate,uint32_t(int64_t(seed)),voice,age);LUA->PushBool(true);return 1;
} END_FUNCTION
FUNCTION(LifeHands) {
 auto& p=lifeInstance(LUA,1);life::Grip grips[2];
 for(int s=0;s<2;s++){
  if(!given(LUA,2+s)){grips[s]=life::Grip::Auto;continue;}if(LUA->IsType(2+s,GarrysMod::Lua::Type::Bool)){grips[s]=life::Grip::Leave;continue;}
  const auto name=stringArg(LUA,2+s);const auto grip=life::gripNamed(name);if(!grip)throw std::runtime_error("Unknown hand "+name.substr(0,40));grips[s]=*grip;}
 p.life->setHands(grips[0],grips[1]);LUA->PushBool(true);return 1;
} END_FUNCTION
// LifeReach(instance, hand, bone, seconds, strength[, way]): a hand goes to a wound; LifeReach(instance): it comes back.
FUNCTION(LifeReach) {
 auto& p=lifeInstance(LUA,1);if(!given(LUA,3)){p.life->letGo();LUA->PushBool(true);return 1;}
 int side=-1;if(given(LUA,2)){const auto name=stringArg(LUA,2);if(name!="left"&&name!="right")throw std::runtime_error("Unknown hand "+name.substr(0,40));side=name=="right";}
 const int bone=boneArg(LUA,3);const float seconds=given(LUA,4)?finiteArg(LUA,4,"seconds"):3.f,strength=given(LUA,5)?finiteArg(LUA,5,"strength"):.5f;if(seconds<0)throw std::runtime_error("Invalid seconds");
 btVector3 way(0,0,0);const bool told=given(LUA,6);if(told)way=vectorArg(LUA,6,"direction");
 LUA->PushBool(p.life->reachFor(side,bone,std::clamp(seconds,.3f,20.f),strength,told?&way:nullptr));return 1;
} END_FUNCTION
FUNCTION(LifeBreath) {const auto b=lifeInstance(LUA,1).life->breathing();LUA->PushNumber(b.rate);LUA->PushNumber(b.depth);LUA->PushNumber(b.inhale);LUA->PushNumber(b.exhale);LUA->PushNumber(b.inSeconds);LUA->PushNumber(b.outSeconds);return 6;} END_FUNCTION
// LifeMouth(instance): where her mouth is in the world and which way it opens, six numbers; nil while nobody has posed her.
FUNCTION(LifeMouth) {btVector3 at,way;if(!lifeInstance(LUA,1).life->mouth(at,way)){LUA->PushNil();return 1;}for(const auto* v:{&at,&way})for(int i=0;i<3;i++)LUA->PushNumber((*v)[i]);return 6;} END_FUNCTION
// LifeInfo(instance): what shows of her now, as a table; LifeInfo(): how many there are and what they cost.
FUNCTION(LifeInfo) {
 static Json held;static std::shared_ptr<const life::Anatomy> anatomy;
 if(!given(LUA,1)){held={{"characters",lifeTotals.characters},{"resting",lifeTotals.resting},{"ms",lifeTotals.ms}};lua_json::push(LUA,held);return 1;}
 {auto& p=lifeInstance(LUA,1);anatomy=p.life->anatomyKept();held=p.life->info();}
 lua_json::push(LUA,held);pushLifeHas(LUA,*anatomy);LUA->SetField(-2,"has");
 {const auto& p=world().get(number(LUA,1));if(p.wet)held=p.wet->info();else held=false;}
 lua_json::push(LUA,held);LUA->SetField(-2,"wet");return 1;
} END_FUNCTION
FUNCTION(LifeSettings) {
 lifePairs(LUA,1,"LifeSettings",[](std::string_view s)->std::optional<std::string>{life::Settings probe;if(!probe.set(s,1))return std::nullopt;return std::string(s);},[](const std::string& name,double v){life::shared().settings.set(name,v);});
 LUA->PushBool(true);return 1;
} END_FUNCTION
// WetSettings(on[, strength[, seconds]]): whether characters get wet at all, how wet they look (0 to 1) and how long they take to
// dry (5 to 600; 90 as made). At once: switched off, everybody is dry in this frame. WetSettings(): the three.
FUNCTION(WetSettings) {
 auto& all=wet::settings();if(!given(LUA,1)){LUA->PushBool(all.on);LUA->PushNumber(all.strength);LUA->PushNumber(all.pace*90);return 3;}
 if(!LUA->IsType(1,GarrysMod::Lua::Type::Bool))throw std::runtime_error("Expected true or false");
 auto to=all;to.on=LUA->GetBool(1);
 if(given(LUA,2)){to.strength=finiteArg(LUA,2,"strength");if(to.strength<0||to.strength>1)throw std::runtime_error("Invalid strength");}
 if(given(LUA,3)){const float seconds=finiteArg(LUA,3,"seconds");if(seconds<5||seconds>600)throw std::runtime_error("Invalid seconds");to.pace=seconds/90;}
 all=to;if(!all.shows())for(auto& [id,p]:world().instances)p->wet.reset();
 LUA->PushBool(true);return 1;
} END_FUNCTION
// SetWet(instance, amount[, height]): rain, a splash. False while the renderer cannot show it or the player wants none. SetWet():
// whether anybody gets wet.
FUNCTION(SetWet) {
 if(!given(LUA,1)){LUA->PushBool(wet::settings().shows()&&wet::api().ready());return 1;}
 auto& p=world().get(number(LUA,1));const float amount=finiteArg(LUA,2,"amount");std::optional<float> height;if(given(LUA,3))height=finiteArg(LUA,3,"height");
 if(!p.wet&&amount<=0){LUA->PushBool(wet::settings().shows()&&wet::api().ready());return 1;}
 auto* w=wetOf(p);if(w)w->splash(amount,height);LUA->PushBool(w!=nullptr);return 1;
} END_FUNCTION
// WetTouch(instance, kind, x, y, z, reach, top, amount): water that reaches her. "splash" and "spray": it falls around (x, y, z), so
// far across and so high over it; "drip": something drips on her there; "rain": (x, y, z) is the way it comes from. Whether any of it
// wetted her.
FUNCTION(WetTouch) {
 auto& p=world().get(number(LUA,1));const auto kind=wet::touchNamed(stringArg(LUA,2));if(!kind)throw std::runtime_error("Unknown touch");
 float v[6];for(int i=0;i<6;i++)v[i]=given(LUA,3+i)?finiteArg(LUA,3+i,"number"):0.f;
 if(!(v[5]>0)){LUA->PushBool(false);return 1;}
 auto* w=wetOf(p);const bool any=w&&w->touch(*kind,btVector3(v[0],v[1],v[2]),v[3],v[4],v[5]);
 if(w&&!any&&w->dry())p.wet.reset();
 LUA->PushBool(any);return 1;
} END_FUNCTION
// Where the player looks from, once a frame (native_render.lua), which entity the player is, and how many of the picture's
// pixels a unit covers at a distance of one.
FUNCTION(LifeView) {
 auto& frame=life::shared();frame.eyeKnown=false;const auto eye=vectorArg(LUA,1,"view");frame.eye=eye;frame.eyeKnown=true;
 lifePlayer=LUA->IsType(2,GarrysMod::Lua::Type::Number)?int(std::clamp(LUA->GetNumber(2),-1.,double(SourceEntitySlots))):-1;
 const float pixels=given(LUA,3)?finiteArg(LUA,3,"scale"):0.f;frame.pixels=std::clamp(pixels,0.f,1e6f);LUA->PushBool(true);return 1;
} END_FUNCTION
#endif
FUNCTION(PrepareFrame) {
 beginRenderFrame();auto start=std::chrono::steady_clock::now();std::vector<Instance*> pending;
 // Physical fingers: other characters as the hands see them this frame (immutable snapshots), only when some
 // instance has hands.
 std::vector<hands::Peer> peers;
 bool anyHands=false;for(auto& [id,p]:world().instances)if(p->hands&&p->hands->usable()){anyHands=true;break;}
 // Hands read other characters' vertices, so while there are any every snapshot has them.
 world().renderFrame=renderFrameNumber();world().streamedSkinning=streamsVertices();world().keepVertices=anyHands;
 if(anyHands){for(auto& [id,p]:world().instances)if(p->snapshot&&p->snapshot->source)p->requireCpuVertices();peers=hands::collectPeers(world());hands::frameCost().frames++;}
 // The copy a shot was answered from goes when nobody has asked for ten seconds or so.
 for(auto& [id,p]:world().instances)if(p->readMemory&&world().renderFrame>p->readFrame+600){p->readMemory.reset();p->readCopy.reset();}
 // A character that holds still changes over too when the way its vertices are made does (a switch, a hole that healed).
 for(auto& [id,p]:world().instances)if(p->snapshot&&bool(p->snapshot->source)!=p->streams())p->poseDirty=true;
 for(auto& [id,p]:world().instances)if(p->sourceError.empty()&&(!p->snapshot||p->poseDirty||(p->hands&&p->hands->usable())||(p->presentationDriven&&(p->pendingSourceDelta>0||p->presentationDirty))))pending.push_back(p.get());
 setSecondaryWorkload(unsigned(pending.size()));
 unsigned gpuDue=0;for(auto p:pending)if(p->secondary&&p->secondary->effectiveBackend=="gpu_opencl"&&p->secondary->accumulator+p->pendingSourceDelta+1e-8>=1./60)gpuDue++;setComputeBatchSize(gpuDue);
 // Lives: an error in one ends that layer and nothing else of the character.
 bool lives=false;for(auto& [id,p]:world().instances)if(p->life){lives=true;break;}
 // Whatever goes wrong in these two: the characters go on.
 try{if(lives)prepareLives();prepareWet();}catch(const std::exception&){life::shared().places.clear();}
 parallelFor(pending.size(),1,[&](size_t begin,size_t end){for(size_t i=begin;i<end;i++){auto p=pending[i];p->evaluateMs=p->deformMs=0;
  bool lived=false;
  if(p->life&&p->presentationDriven)try{lived=p->life->step(*p,life::shared());}catch(const std::exception& e){p->life->fail(e.what());lived=true;}
  try{if(p->presentationDriven)p->stepSource();if(lived)p->updateFace();
  // The hands step after the Source pose arrives; a changed drawn pose is evaluated again before publishing.
  if(p->hands&&p->hands->usable()){
   auto& cost=hands::frameCost();auto t0=std::chrono::steady_clock::now();
   const bool moved=p->hands->step(*p,peers);auto t1=std::chrono::steady_clock::now();
   cost.stepNs+=std::chrono::duration_cast<std::chrono::nanoseconds>(t1-t0).count();cost.steps++;
   if(moved){p->evaluate(true);p->poseDirty=true;cost.evaluateNs+=std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now()-t1).count();cost.evaluations++;}
  }
  p->ensureSnapshot();}catch(const std::exception& e){p->sourceError=e.what();}}});
 if(lives){double ms=0;for(auto p:pending)if(p->life)ms+=p->life->cost();lifeTotals.ms+=(ms-lifeTotals.ms)*.05;}else lifeTotals={};
 double physics=0,pose=0,deform=0,scene=0,lag=0;unsigned steps=0,asynchronous=0,sleeping=0,changed=0,full=0,idle=0,fullMorph=0,fullStatics=0,fullSoft=0,fullBuffer=0;
 for(auto p:pending){pose+=p->evaluateMs;deform+=p->deformMs;changed+=p->changedBones;full+=p->fullChange;fullMorph+=(p->fullChangeReasons&1)!=0;fullStatics+=(p->fullChangeReasons&2)!=0;fullSoft+=(p->fullChangeReasons&4)!=0;fullBuffer+=(p->fullChangeReasons&16)!=0;idle+=!p->poseDirty&&p->snapshot&&p->changedBones==0&&!p->fullChange;if(p->secondary){auto stats=p->secondary->frameStats();physics+=stats.physicsMs;scene+=stats.sceneMs;steps+=stats.steps;if(p->secondary->asynchronous()){asynchronous++;lag=std::max(lag,p->secondary->lagMs);sleeping+=p->secondary->sleepingBodies;}}}
 double elapsed=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();LUA->PushNumber(elapsed);
 // The profile is JSON for the HUD and probes; the ordinary frame asks for none.
 if(LUA->IsType(1,GarrysMod::Lua::Type::Bool)&&!LUA->GetBool(1))return 1;
 push(LUA,{{"prepareWallMs",elapsed},{"physicsWorkMs",physics},{"poseWorkMs",pose},{"deformWorkMs",deform},{"sceneWorkMs",scene},{"simulationSteps",steps},{"workers",workerCount()},{"asyncWorlds",asynchronous},{"asyncLagMs",lag},{"sleepingBodies",sleeping},{"changedBones",changed},{"fullChanges",full},{"fullMorph",fullMorph},{"fullStatics",fullStatics},{"fullSoft",fullSoft},{"fullBuffer",fullBuffer},{"idleInstances",idle}});return 2;
} END_FUNCTION
FUNCTION(PruneRenderCache) {pruneRenderCache(LUA->GetBool(1));return 0;} END_FUNCTION
// DamageRenderer() reports the current draw path. DamageHit(instance, origin, direction[, options JSON]) traces the
// ray and cuts faces or paints masks. It returns a JSON string (hit, t, point, part and its name, where the cut started,
// the parts painted with their texels, rectangle and damaged triangles, what was tested, ms). Options: radius, fray,
// fringe, darkness, depth, through, length (Source units), maskSize (512, 1024 or 2048), firstPartOnly, tearable ("clothing",
// "every", "listed" with parts), seed, exhaustive. DamageRebuild(instance, shots JSON): every hole replaced by the shots,
// each {origin, direction, options} (new masks swapped in at once, the old ones destroyed a moment later); a JSON string.
// DamageCollect(instance): destroys retired masks whose moment has passed. DamagePrepare(instance): the model's chunk
// index built on a worker thread before the first shot. DamageProbe(instance, origin, direction[, length]): the first
// drawn surface's distance along the ray, or nil. DamageClear(instance): the holes gone and the masks freed; whether
// there were any. DamageInfo(instance): its damaged parts. DamageStats(): the runtime's mask counters, or nil.
// DamageBeneath(mode): what is drawn beneath a hole where the model has nothing, on every character: 0 its own skin, 1 dark,
// 2 nothing.
static damage::Ray damageRay(GarrysMod::Lua::ILuaBase* l,int origin,int direction){
 damage::Ray ray;ray.origin=vector(l,origin);auto d=vector(l,direction);const float length=d.length();
 if(!(length>1e-6f))throw std::runtime_error("Invalid shot direction");ray.direction=d/length;return ray;
}
static damage::Options damageOptions(const Json& j){
 damage::Options o;if(!j.is_object())return o;
 auto value=[&](const char* key,float& out,double lo,double hi){if(!j.contains(key))return;double v=j.at(key).get<double>();if(!std::isfinite(v))throw std::runtime_error(std::string("Invalid damage option ")+key);out=float(std::clamp(v,lo,hi));};
 value("radius",o.radius,.05,32);value("fray",o.fray,0,.9);value("fringe",o.fringe,0,16);value("darkness",o.darkness,0,1);value("depth",o.depth,0,64);value("through",o.through,0,64);value("length",o.length,1,65536);
 if(j.contains("maskSize")){const double size=j.at("maskSize").get<double>();o.maskSize=size>=2048?2048u:size>=1024?1024u:512u;}
 if(j.contains("tearable")){auto t=j.at("tearable").get<std::string>();o.tearable=t=="every"?damage::Tearable::Every:t=="listed"?damage::Tearable::Listed:damage::Tearable::Clothing;}
 if(j.contains("parts"))for(auto& p:j.at("parts")){double v=p.get<double>();if(!std::isfinite(v)||v<0||v>1e6)throw std::runtime_error("Invalid damage part");o.parts.push_back(unsigned(v));}
 if(j.contains("seed"))o.seed=uint32_t(std::clamp(j.at("seed").get<double>(),0.,4294967295.));
 if(j.contains("exhaustive"))o.exhaustive=j.at("exhaustive").get<bool>();
 if(j.contains("firstPartOnly"))o.firstPartOnly=j.at("firstPartOnly").get<bool>();
 return o;
}
static btVector3 damageVector(const Json& j,const char* key){
 if(!j.contains(key)||!j.at(key).is_array()||j.at(key).size()!=3)throw std::runtime_error(std::string("Damage shot needs ")+key);
 btVector3 v;for(int k=0;k<3;k++){double x=j.at(key).at(size_t(k)).get<double>();if(!std::isfinite(x)||std::abs(x)>1e7)throw std::runtime_error("Invalid damage shot vector");v[k]=float(x);}
 return v;
}
// The pose an earlier hit was made in: {"up":[x,y,z],"bones":[[bone, a 3x4 matrix's rows],...]}, each carrier bone relative
// to the carrier's root, the matrix as VMatrix:ToTable() has it. The hits of one log share a few poses, so the last one
// parsed is kept with its text.
static damage::Earlier damagePose(const std::string& text){
 static std::string last;static damage::Earlier kept;
 if(!last.empty()&&text==last)return kept;
 if(text.size()>size_t(256)<<10)throw std::runtime_error("The damage pose is too large");
 const Json j=Json::parse(text);if(!j.is_object()||!j.contains("bones")||!j.at("bones").is_array()||j.at("bones").size()>256)throw std::runtime_error("Invalid damage pose");
 damage::Earlier out;
 if(j.contains("up")){auto up=damageVector(j,"up");if(up.length2()>.25f&&up.length2()<4.f)out.up=up.normalized();}
 for(auto& row:j.at("bones")){
  if(!row.is_array()||row.size()!=13)throw std::runtime_error("Invalid damage pose bone");
  const double index=row.at(0).get<double>();if(!(index>=0&&index<256)||index!=std::floor(index))throw std::runtime_error("Invalid damage pose bone");
  float rows[3][4];for(size_t k=0;k<12;k++){const double v=row.at(k+1).get<double>();if(!std::isfinite(v)||std::abs(v)>1e5)throw std::runtime_error("Invalid damage pose matrix");rows[k/4][k%4]=float(v);}
  const size_t bone=size_t(index);if(out.bones.size()<=bone){out.bones.resize(bone+1,btTransform::getIdentity());out.known.resize(bone+1,0);}
  out.bones[bone]=presentationBone(rows).transform;out.known[bone]=1;
 }
 last=text;kept=out;return out;
}
// The hit on a bone of that pose: "at":[bone, the point, the direction, how far before the point the shot starts].
static bool damageAt(const Json& options,damage::Earlier& out){
 if(!options.is_object()||!options.contains("at"))return false;
 const auto& at=options.at("at");if(!at.is_array()||at.size()!=8)throw std::runtime_error("Invalid damage hit");
 double v[8];for(size_t k=0;k<8;k++){v[k]=at.at(k).get<double>();if(!std::isfinite(v[k])||std::abs(v[k])>1e5)throw std::runtime_error("Invalid damage hit");}
 if(v[0]<0||v[0]>255||v[0]!=std::floor(v[0]))throw std::runtime_error("Invalid damage hit bone");
 out.bone=int(v[0]);out.position={float(v[1]),float(v[2]),float(v[3])};out.direction={float(v[4]),float(v[5]),float(v[6])};
 out.back=float(std::clamp(v[7],0.,4096.));
 // A word that does not read, in a copy from anywhere, is none: the hit still has its pose.
 out.word.reset();if(options.contains("cloth"))try{damage::readCloth(options.at("cloth"),out);}catch(const std::exception&){}
 return true;
}
// A leftover RTX installation or a Vulkan d3d9.dll is not an active RTX
// renderer. Only a fixed-function start uses the runtime's mask interface.
FUNCTION(DamageAvailable) {LUA->PushBool(!fixedFunctionRenderer()||damage::maskApi().ready());return 1;} END_FUNCTION
FUNCTION(DamageRenderer) {LUA->PushString(fixedFunctionRenderer()?"remix":"mesh");return 1;} END_FUNCTION
// DamageHit(instance, origin, direction, options[, pose]): a shot on the pose drawn now, from the bone options.at names as
// that pose has it (without options.at, or before any pose, the ray given), or, with a pose or options.cloth ("cloth" in the
// result of the hit painted as it happened), on the character as it stood then (the former stands in when that meets
// nothing).
FUNCTION(DamageHit) {
 auto& p=world().get(number(LUA,1));auto ray=damageRay(LUA,2,3);const Json given=json(LUA,4);auto options=damageOptions(given);ray.length=options.length;
 const bool pose=LUA->IsType(5,GarrysMod::Lua::Type::String);
 damage::Earlier earlier;if(pose)earlier=damagePose(stringArg(LUA,5));
 const bool placed=damageAt(given,earlier),then=placed&&(pose||earlier.word);if(placed)ray=damage::drawnShot(p,earlier,ray);
 if(!p.damage)p.damage=std::make_unique<damage::InstanceDamage>(fixedFunctionRenderer());
 push(LUA,p.damage->hit(p,ray,options,then?&earlier:nullptr));return 1;
} END_FUNCTION
FUNCTION(DamageProbe) {
 auto& p=world().get(number(LUA,1));auto ray=damageRay(LUA,2,3);
 if(LUA->IsType(4,GarrysMod::Lua::Type::Number)){double length=LUA->GetNumber(4);if(!std::isfinite(length)||length<=0)throw std::runtime_error("Invalid shot length");ray.length=float(std::min(length,65536.));}
 const float t=damage::InstanceDamage::probe(p,ray);if(t<0)LUA->PushNil();else LUA->PushNumber(t);return 1;
} END_FUNCTION
// DamageRebuild(instance, shots): only the holes of the named shots ("shot" in DamageHit's result) stay.
FUNCTION(DamageRebuild) {
 auto& p=world().get(number(LUA,1));auto list=json(LUA,2);
 // An empty Lua table is an empty object in JSON.
 if(!list.is_array()&&!(list.is_object()&&list.empty()))throw std::runtime_error("Damage shots must be a list");
 if(list.size()>4096)throw std::runtime_error("Too many damage shots");
 std::vector<uint64_t> keep;for(auto& one:list){const double id=one.get<double>();if(!(id>=1&&id<9007199254740992.))throw std::runtime_error("Invalid damage shot");keep.push_back(uint64_t(id));}
 if(!p.damage)p.damage=std::make_unique<damage::InstanceDamage>(fixedFunctionRenderer());
 push(LUA,p.damage->rebuild(keep));return 1;
} END_FUNCTION
FUNCTION(DamageCollect) {auto& p=world().get(number(LUA,1));if(p.damage)p.damage->collect(false);LUA->PushNumber(double(p.damage?p.damage->retiredMasks():0));return 1;} END_FUNCTION
// DamageParts(instance): each part's name and whether the default rule lets it tear (for a player's own choice).
FUNCTION(DamageParts) {
 Json out=Json::array();
 {
  auto v=damage::view(world().get(number(LUA,1)),nullptr);damage::setTearable(v,damage::Options{});
  for(size_t i=0;i<v.partNames.size();i++)out.push_back({{"part",i},{"name",v.partNames[i]},{"tearable",i<v.surface.tearableParts.size()&&v.surface.tearableParts[i]!=0},
   {"moved",i<v.moved.size()&&v.moved[i]!=0},{"visible",i<v.surface.visibleParts.size()&&v.surface.visibleParts[i]!=0}});
 }
 // Nothing of the character is held here: a push can run Lua, or end in an error that skips this frame (ADR 0454).
 push(LUA,out);return 1;
} END_FUNCTION
FUNCTION(DamageBeneath) {const double mode=LUA->CheckNumber(1);damage::setLining(mode==1?damage::Lining::Dark:mode==2?damage::Lining::None:damage::Lining::Skin);return 0;} END_FUNCTION
FUNCTION(DamagePrepare) {auto& p=world().get(number(LUA,1));damage::prepare(p.model);LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(DamageClear) {auto& p=world().get(number(LUA,1));const bool had=p.damage!=nullptr;p.damage.reset();LUA->PushBool(had);return 1;} END_FUNCTION
FUNCTION(DamageInfo) {
 auto& p=world().get(number(LUA,1));std::vector<std::string> names;for(auto& m:p.model->materials)names.push_back(m.name);
 push(LUA,p.damage?p.damage->info(names):Json{{"parts",Json::array()},{"bytes",0}});return 1;
} END_FUNCTION
FUNCTION(DamageStats) {auto stats=damage::runtimeStats();if(stats.is_null())LUA->PushNil();else push(LUA,stats);return 1;} END_FUNCTION
// Diagnostic sampling profiler of the calling (main) thread; see thread_sampler.hpp.
#ifdef _WIN32
MainThreadSampler mainThreadSampler;
#endif
// File access for other addons (file_access.hpp, docs/FILE_ACCESS.md), created on first
// use. A refusal returns nil, the English reason and its code for the Lua to localize.
FileAccess& files(){
 // On another server nothing is even set up: no store read, no known folders opened.
 if(!localServerRealm())throw FileAccessError("unavailable_remote","File access works only in single player and on a server this game hosts");
 #ifdef _WIN32
 if(!context->files){FileAccessConfig c;c.worker=context->bin/MMDHL_WORKER_FILE;
 #else
 if(!context->files){FileAccessConfig c;c.worker=context->bin/MMDHL_WORKER_FILE;
 #endif
c.store=fileAccessStore();c.policy=FilePolicy::system(context->root);context->files=std::make_unique<FileAccess>(std::move(c));}
 return *context->files;
}
#define END_FILE_FUNCTION catch(const FileAccessError& e){LUA->PushNil();LUA->PushString(e.what());LUA->PushString(e.code.c_str());return 3;}catch(const std::exception& e){return failure(LUA,e);} }
// The Lua file that asked (R19, review MH-02): the first Lua function on the stack outside
// Model Hotloader's own file access wrapper, as the VM recorded it (its chunk name), never
// what the caller passes. Remembered folders are keyed on it. Through lua_shared's own
// lua_getstack and lua_getinfo, which Lua cannot replace; empty when they cannot be found.
struct LuaDebugRecord{int event;const char* name;const char* namewhat;const char* what;const char* source;int currentline;int nups;int linedefined;int lastlinedefined;char short_src[60];int i_ci;};
std::string luaCaller(GarrysMod::Lua::ILuaBase* LUA){
 using GetStack=int(*)(lua_State*,int,LuaDebugRecord*);using GetInfo=int(*)(lua_State*,const char*,LuaDebugRecord*);
 static const auto api=[]{
#ifdef _WIN32
  auto library=GetModuleHandleW(L"lua_shared.dll");
  return std::pair<GetStack,GetInfo>{library?reinterpret_cast<GetStack>(GetProcAddress(library,"lua_getstack")):nullptr,library?reinterpret_cast<GetInfo>(GetProcAddress(library,"lua_getinfo")):nullptr};
#else
  return std::pair<GetStack,GetInfo>{reinterpret_cast<GetStack>(dlsym(RTLD_DEFAULT,"lua_getstack")),reinterpret_cast<GetInfo>(dlsym(RTLD_DEFAULT,"lua_getinfo"))};
#endif
 }();
 auto state=LUA->GetState();if(!api.first||!api.second||!state)return {};
 for(int level=1;level<64;level++){
  // Room to spare after the record: LuaJIT's lua_Debug is this size, a larger one stays harmless.
  struct{LuaDebugRecord record;char spare[256];} frame{};
  if(!api.first(state,level,&frame.record))break;
  if(!api.second(state,"S",&frame.record)||!frame.record.what||!frame.record.source)continue;
  std::string_view what=frame.record.what,source=frame.record.source;
  if(what!="Lua"&&what!="main")continue;
  if(source.ends_with("mmdhl/file_access.lua")||source.ends_with("/hook.lua"))continue;
  if(source.starts_with("@"))source.remove_prefix(1);
  return std::string(source.substr(0,160));
 }
 return {};
}
FUNCTION(FileAccessInfo) {if(!localServerRealm()){push(LUA,{{"version",1},{"available",false},{"reason","no_local_server"},{"local",false}});return 1;}push(LUA,files().info());return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessPick) {LUA->PushNumber(double(files().pick(json(LUA,1),luaCaller(LUA))));return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessRequest) {LUA->PushNumber(double(files().request(json(LUA,1),luaCaller(LUA))));return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessPoll) {push(LUA,files().poll(number(LUA,1)));return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessRead) {LUA->PushNumber(double(files().read(stringArg(LUA,1),json(LUA,2))));return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessPollRead) {auto r=files().pollRead(number(LUA,1));if(!r){LUA->PushBool(false);return 1;}LUA->PushString(r->data.data(),unsigned(r->data.size()));push(LUA,r->info);return 2;} END_FILE_FUNCTION
FUNCTION(FileAccessList) {LUA->PushNumber(double(files().list(stringArg(LUA,1),json(LUA,2))));return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessPollList) {auto r=files().pollList(number(LUA,1));if(!r){LUA->PushBool(false);return 1;}push(LUA,*r);return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessRelease) {files().release(stringArg(LUA,1));LUA->PushBool(true);return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessCancel) {files().cancel(number(LUA,1));LUA->PushBool(true);return 1;} END_FILE_FUNCTION
FUNCTION(FileAccessGrants) {push(LUA,files().grants());return 1;} END_FILE_FUNCTION
// false: revoked until the map changes, but the store could not be saved.
FUNCTION(FileAccessRevoke) {LUA->PushBool(files().revoke(stringArg(LUA,1)));return 1;} END_FILE_FUNCTION
// Off at once; on only after the player confirms in a native dialog (arg 2: its language).
FUNCTION(FileAccessSetEnabled) {if(!LUA->IsType(1,GarrysMod::Lua::Type::Bool))throw std::runtime_error("Expected true or false");push(LUA,files().setEnabled(LUA->GetBool(1),LUA->IsType(2,GarrysMod::Lua::Type::String)?stringArg(LUA,2):std::string("en")));return 1;} END_FILE_FUNCTION
#ifdef _WIN32
FUNCTION(StartMainThreadSampling) {double ms=LUA->GetNumber(1);if(!std::isfinite(ms)||ms<100||ms>60000)throw std::runtime_error("Sampling duration must be 100 to 60000 ms");mainThreadSampler.start(ms);LUA->PushBool(true);return 1;} END_FUNCTION
FUNCTION(ReadMainThreadSamples) {auto report=mainThreadSampler.report(context->bin.wstring());if(report.is_null()){LUA->PushNil();return 1;}push(LUA,report);return 1;} END_FUNCTION
#else
FUNCTION(StartMainThreadSampling) {throw std::runtime_error("Main thread sampling is available on Windows only");} END_FUNCTION
FUNCTION(ReadMainThreadSamples) {LUA->PushNil();return 1;} END_FUNCTION
#endif
#endif
}
GMOD_MODULE_OPEN(){
#ifdef _WIN32
    try {context=std::make_unique<Context>();wchar_t exe[32768];GetModuleFileNameW(nullptr,exe,32768);auto path=fs::path(exe).parent_path();auto root=path.filename()==L"win64"?path.parent_path().parent_path():path;
#else
    // Garry's Mod loads modules from <game>/garrysmod/lua/bin only: the game folder is three up.
    try {context=std::make_unique<Context>();auto root=posix::modulePath(reinterpret_cast<const void*>(&GetCapabilities)).parent_path().parent_path().parent_path().parent_path();
#endif
        context->root=root;context->bin=root/L"garrysmod"/L"lua"/L"bin";context->cache=ioPath(root/L"garrysmod"/L"data"/L"mmd_hotloader");fs::create_directories(context->cache);
#ifndef MMDHL_SERVER
        sweepJobFolders(context->cache,std::chrono::hours(24));try{sweepPrivateFolders(L"job-",std::chrono::hours(24),importJobsFolder());}catch(...){}
        damage::setTextureFolder(context->cache/L"textures");
        // Reload's registries from before leave garrysmod/data, which any server's scripts read (review finding 18).
        try{moveSourceRegistries(context->cache);}catch(...){}
#endif
        LUA->CreateTable();
#define REGISTER(name) LUA->PushCFunction(name);LUA->SetField(-2,#name)
        REGISTER(GetInstallationInfo);REGISTER(ConfigureCompatibility);REGISTER(CheckCompatibility);
#ifndef MMDHL_SERVER
        REGISTER(StartInstallationProbe);REGISTER(PollInstallationProbe);REGISTER(StartPackageExport);REGISTER(PollPackageExport);REGISTER(CancelPackageExport);REGISTER(RevealPackageExport);REGISTER(InspectModelNotes);REGISTER(GetSourcePaths);REGISTER(PicturesRead);
        // FeedPictures and FeedPictureFile are not registered: no game has shown yet that every texture they give is the one
        // the game loads. Without them Lua has the natives read the archive beside the game and the game load its pictures.
        REGISTER(SettleDrawing);
        REGISTER(CollectAssetLoad);
#endif
        REGISTER(GetMountablePackage);REGISTER(StartAddonPackageScan);REGISTER(PollAddonPackageScan);
        REGISTER(AssetReady);REGISTER(DecodeJSON);REGISTER(CacheFile);REGISTER(RequestRig);
        REGISTER(ExportSecondaryScene);REGISTER(ReadSceneChunk);REGISTER(AcceptSceneGeometry);REGISTER(PublishRemoteScene);REGISTER(ClearRemoteScene);REGISTER(StartSharedMaterialBuild);REGISTER(StartSharedExport);REGISTER(GetSharedExportSize);REGISTER(ReadSharedExport);REGISTER(ReleaseSharedExport);REGISTER(PollSharedCommit);REGISTER(GetSharedManifest);REGISTER(SharedFileMatches);REGISTER(ReadSharedChunk);REGISTER(BeginSharedFile);REGISTER(AppendSharedChunk);REGISTER(CommitSharedFile);REGISTER(CancelSharedFile);REGISTER(ForgetAssets);REGISTER(GetCapabilities);REGISTER(Browse);REGISTER(BeginImport);REGISTER(Reload);REGISTER(PollJob);REGISTER(CancelJob);REGISTER(RequestAsset);REGISTER(StartAssetCheck);REGISTER(PollAssetCheck);REGISTER(AssetInfo);REGISTER(InspectBoneMap);REGISTER(GetBoneMapProposal);REGISTER(PreviewCarrierFit);REGISTER(CreateInstance);REGISTER(DestroyInstance);REGISTER(GetDiagnostics);REGISTER(SetMaterialVisibility);REGISTER(SetSecondaryCollisionMode);REGISTER(SetSecondaryCollisionFlags);REGISTER(GetSecondaryCapabilities);REGISTER(GetSecondaryBackend);REGISTER(SetSecondaryBackend);REGISTER(SetVulkanSolverOrdering);REGISTER(Step);REGISTER(ResetPhysics);REGISTER(SetFrozen);REGISTER(SetMorph);REGISTER(SetBonePose);REGISTER(SetMirror);REGISTER(RemoveMirror);REGISTER(TakeImpulses);REGISTER(Raycast);REGISTER(BeginPhysgun);REGISTER(UpdatePhysgun);REGISTER(GetBoneTransform);REGISTER(GetMorphWeights);REGISTER(BeginGrab);REGISTER(UpdateGrab);REGISTER(EndGrab);REGISTER(Clear);
        REGISTER(RebindSourceEntity);REGISTER(GetBounds);REGISTER(GetBoundsValues);REGISTER(GetState);REGISTER(SetState);REGISTER(SubmitSourcePose);REGISTER(StepSources);REGISTER(SetMorphs);REGISTER(SetMorphWeights);REGISTER(GetMaterialState);
#ifdef MMDHL_SERVER
        REGISTER(ReadAnimationModel);REGISTER(ProbePhysics);REGISTER(ProbeCarrierCollisions);REGISTER(CapturePhysics);REGISTER(CaptureSecondaryScene);REGISTER(SceneInterest);REGISTER(PrepareCarrier);REGISTER(RequestCarrierFit);
#endif
#ifndef MMDHL_SERVER
        REGISTER(SetSecondaryTuning);REGISTER(SetSpringRelativeDamping);REGISTER(SetSecondaryWater);REGISTER(SetSecondaryBuoyancy);
        REGISTER(CapturePresentationBones);
        REGISTER(HasSourceError);
        REGISTER(GetModelAnimationDiagnostics);REGISTER(DeleteAssets);REGISTER(PropReload);REGISTER(PropDerive);REGISTER(SubmitPresentationPose);REGISTER(SubmitPresentationBatch);REGISTER(SubmitPresentationMatrixBatch);REGISTER(MarkTeleport);REGISTER(GetAlignmentProbe);REGISTER(Draw);REGISTER(RenderStatus);REGISTER(CheckRenderer);REGISTER(RenderStats);REGISTER(GetLightingState);REGISTER(SetFlashlightOverlapGuard);REGISTER(SetSoftAlpha);REGISTER(RenderFrameStats);REGISTER(SetNativeVertexCache);REGISTER(SetCompactVertices);REGISTER(SetGpuSkinning);REGISTER(SetStreamedSkinning);REGISTER(SetMergedParts);REGISTER(SetPoseSmoothing);REGISTER(GetDrawAge);REGISTER(SetupSourceLighting);REGISTER(RegisterSourceShadow);REGISTER(RemoveSourceShadow);REGISTER(SetWorkers);REGISTER(GetWorkerCapabilities);REGISTER(SetSecondaryQuality);REGISTER(SetSecondaryWaitBudget);REGISTER(SetSecondaryMidphase);REGISTER(SetSecondarySleep);REGISTER(SetRenderSuspended);REGISTER(SetInstanceMaterials);REGISTER(DrawInstance);REGISTER(SetSecondaryBroadphase);REGISTER(PrepareFrame);REGISTER(LifeVersion);REGISTER(SetLife);REGISTER(LifeBody);REGISTER(LifeMood);REGISTER(LifeTemper);REGISTER(LifeGaze);REGISTER(LifeGazeSelf);REGISTER(LifeEvent);REGISTER(LifeSpeak);REGISTER(LifeHands);REGISTER(LifeReach);REGISTER(LifeBreath);REGISTER(LifePose);REGISTER(LifeInfo);REGISTER(LifeSettings);REGISTER(LifeView);REGISTER(SetWet);REGISTER(WetSettings);REGISTER(WetTouch);REGISTER(LifeMouth);REGISTER(SetHands);REGISTER(GetHandsInfo);REGISTER(SetHandsEnvironment);REGISTER(SetHandsProps);REGISTER(HandsMissingMeshes);REGISTER(HandsSetMesh);REGISTER(HandsLoadMap);REGISTER(HandsMapState);REGISTER(HandsFrameStats);REGISTER(HandsStaticProps);REGISTER(PruneRenderCache);REGISTER(DamageAvailable);REGISTER(DamageRenderer);REGISTER(DamageHit);REGISTER(DamageProbe);REGISTER(DamageClear);REGISTER(DamageRebuild);REGISTER(DamageCollect);REGISTER(DamagePrepare);REGISTER(DamageBeneath);REGISTER(DamageParts);REGISTER(DamageInfo);REGISTER(DamageStats);REGISTER(StartMainThreadSampling);REGISTER(ReadMainThreadSamples);REGISTER(CreateEditorPreview);REGISTER(DestroyEditorPreview);REGISTER(GetEditorPreviewBounds);REGISTER(DrawEditorPreview);REGISTER(GetMaterialMesh);REGISTER(GetMaterialPositions);REGISTER(SeparatorMesh);REGISTER(PropFromMesh);REGISTER(CreatePreview);REGISTER(ClearPreview);REGISTER(DrawPreview);
        REGISTER(FileAccessInfo);REGISTER(FileAccessPick);REGISTER(FileAccessRequest);REGISTER(FileAccessPoll);REGISTER(FileAccessRead);REGISTER(FileAccessPollRead);REGISTER(FileAccessList);REGISTER(FileAccessPollList);REGISTER(FileAccessRelease);REGISTER(FileAccessCancel);REGISTER(FileAccessGrants);REGISTER(FileAccessRevoke);REGISTER(FileAccessSetEnabled);
#endif
#ifndef MMDHL_SERVER
        LUA->CreateTable();for(auto [name,part]:std::initializer_list<std::pair<const char*,unsigned>>{{"mood",life::PartMood},{"lids",life::PartLids},{"eyes",life::PartEyes},{"head",life::PartHead},{"chest",life::PartChest},{"breath",life::PartBreath},{"hands",life::PartHands},{"mouth",life::PartMouth},{"shiver",life::PartShiver},{"all",life::PartAll}}){LUA->PushNumber(part);LUA->SetField(-2,name);}
        LUA->SetField(-2,"LifeParts");LUA->PushBool(true);LUA->SetField(-2,"LifeReachWay");   // LifeReach takes the way a place faces
#endif
        registerPropFunctions(LUA,context->cache);
        // Counted only once nothing can fail any more: localServerRealm() decides whether file
        // access is offered, and nothing would release the count of a module that failed to open.
        acquireRuntimeRealm(ServerRealm);
        LUA->Push(-1);LUA->SetField(GarrysMod::Lua::INDEX_GLOBAL,"mmdhl_native");return 1;
    }catch(const std::exception& e){context.reset();LUA->ThrowError(e.what());return 0;}
}
GMOD_MODULE_CLOSE(){
shutdownProps();
#ifndef MMDHL_SERVER
// Queued calls run this module's code on Source's render thread: none may stay
// queued once the shadow hooks, the buffers and the module go away.
drainRenderQueue();shutdownSourceShadows();pruneRenderCache(true);closeRenderQueue();
// Workers that read a model for its holes end here, not while the library is unloaded.
damage::settle();
// The pictures still being given, and what the game's textures would ask this module for later.
if(context){*context->closing=true;context->feed.reset();context->filed.reset();}closePictureTextures();
#endif
if(context){
#ifdef MMDHL_SERVER
 // The bridge's mirrors live in this realm's world: clear them there, before it
 // goes away (an unscoped world() would create a fresh singleton after shutdown).
 {WorldScope realm(context->runtime.get());clearPhysicsBridge();}
#endif
 // Loads and checks still running stop at their next step: the futures below wait only for that.
 *context->closing=true;
 #ifdef _WIN32
 for(auto& [id,job]:context->packages)job.progress->cancel=true;for(auto& [id,scan]:context->addonScans)*scan.cancel=true;for(auto& [id,j]:context->jobs){if(j.group){TerminateJobObject(j.group,1);CloseHandle(j.group);}if(j.process)CloseHandle(j.process);}context.reset();
 #else
 for(auto& [id,job]:context->packages)job.progress->cancel=true;for(auto& [id,scan]:context->addonScans)*scan.cancel=true;for(auto& [id,j]:context->jobs)j.child.kill();context.reset();
 #endif
releaseRuntimeRealm(ServerRealm);}
return 0;}
