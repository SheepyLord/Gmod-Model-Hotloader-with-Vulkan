#include "compatibility.hpp"
#include "installation.hpp"
#include <windows.h>
#include <cstring>
#include <iostream>
#include <stdexcept>
using namespace mmd;
static void check(bool value){if(!value)throw std::runtime_error("Installation validation assertion failed");}
// Code of this executable for fake vtables (vtableLength counts entries of a named module).
static int __declspec(noinline) ownSlot(){return 7;}
int main(int argc,char** argv){try{
 if(argc>=3&&std::string(argv[1])=="--installation-test"){
  if(GetEnvironmentVariableW(L"MMDHL_TEST_WORKER_TIMEOUT",nullptr,0))Sleep(15000);
  return 37;
 }
 wchar_t own[32768];GetModuleFileNameW(nullptr,own,32768);auto b=readFile(own);
 auto original=peEvidence(b);auto header=b;auto nt=*reinterpret_cast<uint32_t*>(header.data()+0x3c);header[nt+8]^=1;
 check(hash(header)!=hash(b));check(matchesEvidence(original,peEvidence(header)));
 auto pe=reinterpret_cast<IMAGE_NT_HEADERS64*>(b.data()+nt);
 auto sections=IMAGE_FIRST_SECTION(pe);
 auto changed=b;changed[sections[0].PointerToRawData]^=1;check(!matchesEvidence(original,peEvidence(changed)));
 // Rebase the on-disk image: every DIR64 pointer moves with ImageBase. Evidence
 // must remain equal, whereas changing a relocation target must not be masked.
 auto rebased=b;auto out=reinterpret_cast<IMAGE_NT_HEADERS64*>(rebased.data()+nt);uint64_t delta=0x10000000;out->OptionalHeader.ImageBase+=delta;
 auto offset=[&](uint32_t rva){for(unsigned i=0;i<pe->FileHeader.NumberOfSections;i++){auto& s=sections[i];if(rva>=s.VirtualAddress&&rva<s.VirtualAddress+s.SizeOfRawData)return s.PointerToRawData+rva-s.VirtualAddress;}throw std::runtime_error("Fixture RVA");};
 auto d=pe->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_BASERELOC];size_t at=offset(d.VirtualAddress),end=at+d.Size;size_t first=0;
 while(at<end){auto block=reinterpret_cast<IMAGE_BASE_RELOCATION*>(b.data()+at);for(size_t p=at+8;p<at+block->SizeOfBlock;p+=2){auto item=*reinterpret_cast<uint16_t*>(b.data()+p);if((item>>12)==10){auto location=offset(block->VirtualAddress+(item&4095));*reinterpret_cast<uint64_t*>(rebased.data()+location)+=delta;if(!first)first=location;}}at+=block->SizeOfBlock;}
 check(matchesEvidence(original,peEvidence(rebased)));check(first!=0);rebased[first]^=1;check(!matchesEvidence(original,peEvidence(rebased)));
 bool rejected=false;try{peEvidence(Bytes(10));}catch(...){rejected=true;}check(rejected);
 rejected=false;try{configureCompatibility({{"schema",1},{"family","other"},{"libraries",Json::array()}});}catch(...){rejected=true;}check(rejected);
 // installation.lua offers a newer policy again without what a binary rejects: a rejected
 // policy must leave none configured, and the same policy configures on every later map.
 auto profile=[](const char* name){return Json{{"name",name},{"sha256",std::string(64,'0')},{"evidence",{{"format",1},{"imageSize",4096},{"sections",Json::array({{{"name",".text"}}})}}}};};
 rejected=false;try{configureCompatibility({{"schema",1},{"family","source-win64-v1"},{"libraries",Json::array({profile("datacache.dll")})}});}catch(...){rejected=true;}check(rejected);
 Json none={{"schema",1},{"family","source-win64-v1"},{"libraries",Json::array()}};
 check(configureCompatibility(none).value("configured",false));check(configureCompatibility(none).value("configured",false));
 rejected=false;try{configureCompatibility({{"schema",1},{"family","source-win64-v1"},{"libraries",Json::array({profile("client.dll")})}});}catch(const std::exception& e){rejected=std::string(e.what()).find("restart")!=std::string::npos;}check(rejected);
 check(runtimeIdentity()["installApi"]==1);
 // Paths for a server this game does not host (review finding 18): inside the game folder relative to it, the
 // installation check's loaded and expected files marked so that they still compare; anything else its file name.
 {
  fs::path root=L"R:\\fixture\\game";
  check(gameRelativePath(root,"R:\\fixture\\game\\garrysmod\\lua\\bin\\gmcl_mmdhl_win64.dll",true)=="<game>\\garrysmod\\lua\\bin\\gmcl_mmdhl_win64.dll");
  check(gameRelativePath(root,"r:\\FIXTURE\\game\\bin\\gmpublish.exe",false)=="bin\\gmpublish.exe");
  check(gameRelativePath(root,"\\\\?\\R:\\fixture\\game\\garrysmod\\data\\x.gma",false)=="garrysmod\\data\\x.gma");
  check(gameRelativePath(root,"T:\\fixture\\Downloads\\model.pmx",false)=="model.pmx");
  check(gameRelativePath(root,"R:\\fixture\\game_PoC\\garrysmod\\x.dll",true)=="x.dll");
  auto identity=gameRelativeIdentity(root,{{"path","R:\\fixture\\game\\garrysmod\\lua\\bin\\mmdhl_runtime_win64.dll"},{"expectedPath","R:\\fixture\\game\\bin\\win64\\mmdhl_runtime_win64.dll"},{"sha256","x"}});
  check(identity["path"]=="<game>\\garrysmod\\lua\\bin\\mmdhl_runtime_win64.dll"&&identity["expectedPath"]=="<game>\\bin\\win64\\mmdhl_runtime_win64.dll"&&identity["sha256"]=="x");
  // A job's result loses the player's folders in every text, its files keep their names.
  auto scrubbed=withoutFolders({{"source","T:\\fixture\\Models\\model.pmx"},{"error","Cannot read T:\\fixture\\Models\\tex\\a.png"},{"list",{"T:/fixture/Models/b.png"}}},{fs::path(L"T:\\fixture\\Models")});
  check(scrubbed["source"]=="model.pmx"&&scrubbed["error"]=="Cannot read tex\\a.png"&&scrubbed["list"][0]=="b.png"&&!namesAbsolutePath(scrubbed["error"].get<std::string>()));
  check(namesAbsolutePath("Cannot read C:\\x")&&!namesAbsolutePath("The export failed"));
 }
 // vtableLength: a vtable's entries run to its last one that is code of the library; an entry another
 // module hooked (code elsewhere) inside it does not end it, data does. An early hook used to make
 // the default branch's 147-entry table look shorter, and its unshifted slots were called.
 {
  auto module=fs::path(own).filename().wstring();void* hook=reinterpret_cast<void*>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"),"GetTickCount64"));check(hook!=nullptr);
  // Adjacent slots still require independent targets and a fresh check on each call.
  {
   auto target=reinterpret_cast<void*>(&ownSlot);
   void* slots[]={target,target};
   struct {void** vtable;} subject{slots};
   auto valid=[&]{
    try{requireOwnedSlots(&subject,module.c_str(),{0,1});return true;}
    catch(const std::runtime_error&){return false;}
   };
   check(valid());
   slots[1]=hook;check(!valid()); // executable but owned by another image
   static int data=0;
   slots[1]=&data;check(!valid()); // owned by this image but not executable
   slots[1]=target;check(valid());
   SYSTEM_INFO info{};GetSystemInfo(&info);const size_t page=info.dwPageSize;
   auto pages=static_cast<unsigned char*>(VirtualAlloc(nullptr,page*2,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));
   check(pages!=nullptr);
   struct FreePages{void* p;~FreePages(){VirtualFree(p,0,MEM_RELEASE);}} cleanup{pages};
   subject.vtable=reinterpret_cast<void**>(pages+page-sizeof(void*));
   subject.vtable[0]=subject.vtable[1]=target;
   check(valid());
   DWORD old=0;
   check(VirtualProtect(pages+page,page,PAGE_NOACCESS,&old)!=0);
   check(!valid()); // the second slot is exactly at the end of the first region
   check(VirtualProtect(pages+page,page,PAGE_READONLY,&old)!=0);
   check(valid());
   // A slot is seen changing at once, back and forth.
   for(int i=0;i<1000;i++){subject.vtable=slots;slots[0]=target;slots[1]=i%3==1?hook:i%3==2?static_cast<void*>(&data):target;check(valid()==(i%3==0));}
   // A pointer across the border of two pages: both have to be open.
   auto across=reinterpret_cast<void**>(pages+page-3);DWORD was=0;
   check(VirtualProtect(pages+page,page,PAGE_READWRITE,&was)!=0);std::memcpy(across,&target,sizeof target);subject.vtable=across;
   {auto one=[&]{try{requireOwnedSlots(&subject,module.c_str(),{0});return true;}catch(const std::runtime_error&){return false;}};
    check(one());check(VirtualProtect(pages+page,page,PAGE_NOACCESS,&was)!=0);check(!one());check(VirtualProtect(pages+page,page,PAGE_READWRITE|PAGE_GUARD,&was)!=0);check(!one());
    check(VirtualProtect(pages+page,page,PAGE_READWRITE,&was)!=0);check(one());
    // A page nobody has touched yet is in no working set, and a freed one is gone.
    auto fresh=static_cast<void**>(VirtualAlloc(nullptr,page,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));check(fresh!=nullptr);subject.vtable=fresh;check(!one());fresh[0]=target;check(one());
    check(VirtualFree(fresh,0,MEM_RELEASE)!=0);check(!one());}
  }
  auto measure=[&](size_t count,std::initializer_list<size_t> hooked,size_t compiled,bool& known){
   std::vector<void*> table(count,reinterpret_cast<void*>(&ownSlot));for(auto i:hooked)table[i]=hook;table.push_back(nullptr);
   struct {void* const* vtable;} object{table.data()};
   auto length=vtableLength(&object,module.c_str());known=true;try{appSystemShift(&object,module.c_str(),compiled);}catch(const std::exception&){known=false;}
   return length;};
  bool known=false;
  check(measure(147,{3},151,known)==147&&known&&appSystemShifts()[utf8(module)]["slotShift"]==4);
  check(measure(151,{0,150},151,known)==150&&!known);
  check(measure(151,{40},151,known)==151&&known&&appSystemShifts()[utf8(module)]["slotShift"]==0);
  check(measure(148,{},151,known)==148&&!known&&measure(0,{},151,known)==0&&!known);
  check(measure(160,{},151,known)==160&&known);
  std::vector<void*> broken={reinterpret_cast<void*>(&ownSlot),nullptr,reinterpret_cast<void*>(&ownSlot)};struct {void* const* vtable;} object{broken.data()};
  check(vtableLength(&object,module.c_str())==1);
 }
 if(argc==2)std::cout<<peEvidence(readFile(wide(argv[1]))).dump()<<'\n';
 else {
  auto base=fs::current_path();auto fixture=base/("installation-worker-fixture-"+std::to_string(GetCurrentProcessId()));
  check(fixture.is_absolute()&&fixture.parent_path()==base&&!fs::exists(fixture));fs::create_directory(fixture);
  struct Clean{fs::path dir,base;~Clean(){SetEnvironmentVariableW(L"MMDHL_TEST_WORKER_TIMEOUT",nullptr);if(dir.parent_path()==base&&dir.filename().wstring().starts_with(L"installation-worker-fixture-")){std::error_code error;fs::remove_all(dir,error);}}} cleanup{fixture,base};
  rejected=false;try{probeWorker(fixture,false);}catch(const std::exception& e){rejected=std::string(e.what()).find("startup failed")!=std::string::npos;}check(rejected);
  fs::copy_file(own,fixture/MMDHL_WORKER_FILE);
  // A missing imported runtime must report child startup failure, not hang.
  rejected=false;try{probeWorker(fixture,false);}catch(...){rejected=true;}check(rejected);
  fs::copy_file(wide(runtimeIdentity()["path"].get<std::string>()),fixture/MMDHL_RUNTIME_FILE);
  rejected=false;try{probeWorker(fixture,false);}catch(const std::exception& e){rejected=std::string(e.what()).find("exit 37")!=std::string::npos;}check(rejected);
  SetEnvironmentVariableW(L"MMDHL_TEST_WORKER_TIMEOUT",L"1");
  rejected=false;try{probeWorker(fixture,false);}catch(const std::exception& e){rejected=std::string(e.what()).find("timed out")!=std::string::npos;}check(rejected);
  std::cout<<"PASS: PE/ABI evidence, native identity, missing worker/runtime, child failure and bounded worker timeout\n";
 }
 return 0;
}catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}}
