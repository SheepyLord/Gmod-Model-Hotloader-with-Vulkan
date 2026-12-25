// The portable XPRESS Huffman decoder (native/xpress_huffman.cpp) against Windows' own Compression API. A build
// without Windows reads packed models with it, and so does a Windows build that runs under Wine (ADR 0379).
//  - The model packages the addon ships (addon/data_static/mmdhl/files, MMDPACK2 files named by their SHA-256) were
//    packed on Windows. Each must unpack to its digest (unpackSharedFile) and block by block through the portable
//    decoder, and damaged copies must never pass.
//  - Streams written here by hand: every form of a match's length, matches over a 64 KiB block's end, a chunk stored
//    as it is, and what must be refused: a match before the output's start, a stream cut anywhere, sizes that lie.
//  - On Windows: data of many kinds packed by Windows, whole and damaged; every packed block goes through Windows' API;
//    and a second process whose runtime sees what Wine shows it (ntdll's wine_get_version, and a cabinet.dll whose
//    Compression API functions end the process). It opens what this process packed, and this one what it packed.
#include "runtime.hpp"
#include "release.hpp"
#include "sharing.hpp"
#include "test_platform.hpp"
#include "xpress_huffman.hpp"
#ifdef _WIN32
#include <compressapi.h>
#endif
#include <algorithm>
#include <cstring>
#include <fstream>
#include <initializer_list>
#include <iostream>
#include <random>
#include <stdexcept>
using namespace mmd;
namespace {
using View=std::span<const unsigned char>;
void check(bool value,const std::string& what){if(!value)throw std::runtime_error("FAIL "+what);}
Bytes load(const fs::path& p){std::ifstream f(p,std::ios::binary);if(!f)throw std::runtime_error("Cannot read "+p.string());return Bytes(std::istreambuf_iterator<char>(f),{});}
void save(const fs::path& p,const Bytes& b){std::ofstream f(p,std::ios::binary);f.write(reinterpret_cast<const char*>(b.data()),std::streamsize(b.size()));if(!f)throw std::runtime_error("Cannot write "+p.string());}
template<class F>bool refuses(F&& decode){try{decode();return false;}catch(const std::runtime_error&){return true;}}
template<class T>void put(Bytes& out,T value){auto p=reinterpret_cast<const unsigned char*>(&value);out.insert(out.end(),p,p+sizeof(value));}
struct Block {size_t at;uint32_t count,stored;bool raw;};
std::vector<Block> blocks(const Bytes& packet){
 std::vector<Block> out;
 for(size_t at=80;at+8<=packet.size();){uint32_t count,stored;std::memcpy(&count,packet.data()+at,4);std::memcpy(&stored,packet.data()+at+4,4);at+=8;
  out.push_back({at,count,stored&0x7fffffffu,(stored&0x80000000u)!=0});at+=stored&0x7fffffffu;}
 return out;
}
#ifdef _WIN32
// The runtime's import table: every slot that holds one function, or every function of one DLL, gets another address.
size_t replaceImports(const void* function,const char* dll,const void* with){
 auto module=reinterpret_cast<unsigned char*>(GetModuleHandleA(MMDHL_RUNTIME_FILE));check(module!=nullptr,"the runtime is not loaded");
 auto nt=reinterpret_cast<const IMAGE_NT_HEADERS*>(module+reinterpret_cast<const IMAGE_DOS_HEADER*>(module)->e_lfanew);size_t found=0;
 for(auto d=reinterpret_cast<const IMAGE_IMPORT_DESCRIPTOR*>(module+nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress);d->Name;d++){
  if(dll&&_stricmp(reinterpret_cast<const char*>(module+d->Name),dll))continue;
  for(auto slot=reinterpret_cast<const void**>(module+d->FirstThunk);*slot;slot++)if(dll||*slot==function){DWORD old;check(VirtualProtect(slot,sizeof(*slot),PAGE_READWRITE,&old)!=0,"the import table is not writable");*slot=with;VirtualProtect(slot,sizeof(*slot),old,&old);found++;}
 }
 return found;
}
size_t windowsReads=0,windowsWrites=0;
BOOL WINAPI countedDecompress(DECOMPRESSOR_HANDLE h,LPCVOID in,SIZE_T inSize,PVOID out,SIZE_T outSize,PSIZE_T written){windowsReads++;return Decompress(h,in,inSize,out,outSize,written);}
BOOL WINAPI countedCompress(COMPRESSOR_HANDLE h,LPCVOID in,SIZE_T inSize,PVOID out,SIZE_T outSize,PSIZE_T written){windowsWrites++;return Compress(h,in,inSize,out,outSize,written);}
#endif
// Every packed file of the folder. `api`: the runtime uses Windows' API, whose calls are counted.
void shipped(const fs::path& folder,[[maybe_unused]] bool api){
 int files=0,compressed=0;
 for(auto& entry:fs::directory_iterator(folder)){
  if(entry.path().extension()!=".dat")continue;
  auto packet=load(entry.path());auto name=entry.path().stem().string(),label=name.substr(0,12);
  check(packet.size()>=80&&!std::memcmp(packet.data(),"MMDPACK2",8),label+": not an MMDPACK2 file");
  uint64_t size=0;std::memcpy(&size,packet.data()+8,8);std::string digest(reinterpret_cast<const char*>(packet.data()+16),64);
  check(digest==name,label+": the file is named for another digest");
  auto list=blocks(packet);[[maybe_unused]] auto packed=std::count_if(list.begin(),list.end(),[](const Block& b){return !b.raw;});
#ifdef _WIN32
  windowsReads=0;
#endif
  auto whole=unpackSharedFile(packet,size,digest);size_t offset=0;
#ifdef _WIN32
  if(api)check(windowsReads==size_t(packed),label+": "+std::to_string(windowsReads)+" of "+std::to_string(packed)+" compressed blocks went through Windows' API");
#endif
  for(auto& b:list){
   if(!b.raw){compressed++;
    auto block=decodeCompressionApiBuffer(View(packet).subspan(b.at,b.stored),b.count);
    check(block.size()==b.count&&!std::memcmp(block.data(),whole.data()+offset,b.count),label+": the portable decoder differs");
    auto bad=packet;bad[b.at+b.stored/2]^=0x5a;check(refuses([&]{unpackSharedFile(bad,size,digest);}),label+": a damaged block was accepted");}
   offset+=b.count;
  }
  files++;
 }
 if(!files||!compressed)throw std::runtime_error("No compressed MMDPACK2 files in "+folder.string());
 std::cout<<"PASS "<<files<<" Windows-packed files unpacked ("<<compressed<<" compressed blocks; damaged copies refused)\n";
}
// One block as [MS-XCA] 2.2.4 lays it out: the 256 bytes of code lengths, two 16-bit words of bits, then the bytes a long
// match length adds. Its codes: 'A' is 0; symbol 256, the stream's end or a match of 3 at offset 1, is 10; a match at
// offset 1 whose length follows is 11.
Bytes stream(uint32_t bits,std::initializer_list<unsigned> length={}){
 Bytes s(256);s['A'/2]|=1<<4;s[256/2]|=2;s[271/2]|=2<<4;
 for(int shift:{16,24,0,8})s.push_back(uint8_t(bits>>shift));
 for(auto b:length)s.push_back(uint8_t(b));
 return s;
}
// Compress()'s buffer mode: its header (the check byte left 0: only Windows reads it), then each chunk after its length.
Bytes buffer(uint64_t size,uint64_t chunk,std::initializer_list<Bytes> chunks){
 Bytes b={0x0a,0x51,0xe5,0xc0,24,0,0,4};put(b,size);put(b,chunk);
 for(auto& c:chunks){put(b,uint32_t(c.size()));b.insert(b.end(),c.begin(),c.end());}
 return b;
}
void crafted(){
 auto as=[](size_t n){return Bytes(n,'A');};
 constexpr uint32_t OneMatch=0x70000000,TwoLiterals=0x20000000; // 'A', a long match, the end; 'A', 'A', the end
 struct Case {Bytes in;size_t size;const char* what;};
 auto two=stream(0x60000000,{255,0,0,0x6d,0x11,1,0}),last=stream(TwoLiterals);two.insert(two.end(),last.begin(),last.end());
 std::vector<Case> good={{stream(TwoLiterals),2,"two literals"},{stream(OneMatch,{5}),24,"a length in one byte"},{stream(OneMatch,{254}),273,"the longest length in one byte"},
  {stream(OneMatch,{255,15,0}),19,"the shortest length in two bytes"},{stream(OneMatch,{255,255,255}),65539,"the longest length in two bytes"},
  {stream(OneMatch,{255,0,0,0xa0,0x86,1,0}),100004,"a length in four bytes, over a block's end"},{two,70003,"a block after a match over a block's end"}};
 for(auto& c:good){
  check(decodeXpressHuffman(c.in,c.size)==as(c.size),std::string("a hand-written stream: ")+c.what);
  for(size_t cut=0;cut<c.in.size();cut++)check(refuses([&]{decodeXpressHuffman(View(c.in).first(cut),c.size);}),std::string("a stream cut short was accepted: ")+c.what+" at "+std::to_string(cut));
#ifdef _WIN32
  if(c.in.size()>=c.size)continue; // Windows reads only streams shorter than their data
  DECOMPRESSOR_HANDLE h=nullptr;check(CreateDecompressor(COMPRESS_ALGORITHM_XPRESS_HUFF|COMPRESS_RAW,nullptr,&h)!=0,"Windows' decompressor");Bytes out(c.size);SIZE_T written=0;
  bool ok=Decompress(h,c.in.data(),c.in.size(),out.data(),out.size(),&written)&&written==c.size&&out==as(c.size);CloseDecompressor(h);check(ok,std::string("Windows reads the hand-written stream otherwise: ")+c.what);
#endif
 }
 auto bad=[&](const Bytes& in,size_t size,const char* what){check(refuses([&]{decodeXpressHuffman(in,size);}),std::string("accepted: ")+what);};
 bad(stream(0xc0000000,{5}),24,"a match before the output's start");
 bad(stream(OneMatch,{5}),23,"a match past the recorded size");
 bad(stream(OneMatch,{5}),25,"a size the stream does not reach");
 bad(stream(OneMatch,{255,14,0}),18,"a two-byte length below its smallest");
 bad(stream(OneMatch,{255,0,0,14,0,0,0}),18,"a four-byte length below its smallest");
 bad(stream(OneMatch,{255,0,0,255,255,255,255}),1<<20,"a length of 4 GiB");
 auto table=stream(TwoLiterals);table['B'/2]|=1;bad(table,2,"more codes than fit");
 bad(Bytes(300),2,"a block without codes");bad({},1,"nothing");
 auto sparse=stream(0xc0000000);sparse[271/2]=0;bad(sparse,2,"a code no symbol has");
 // Chunks: one stream; streams of a chunk size; a chunk that did not shrink, stored as it is.
 auto one=stream(OneMatch,{254});check(decodeCompressionApiBuffer(buffer(273,273,{one}),273)==as(273),"a buffer of one chunk");
 check(decodeCompressionApiBuffer(buffer(546,273,{one,one}),546)==as(546),"a buffer of two chunks");
 Bytes noise(273);std::mt19937 random(7);for(auto& b:noise)b=uint8_t(random());auto mixed=as(273);mixed.insert(mixed.end(),noise.begin(),noise.end());
 check(decodeCompressionApiBuffer(buffer(273,273,{noise}),273)==noise,"a stored chunk");check(decodeCompressionApiBuffer(buffer(546,273,{one,noise}),546)==mixed,"a stored chunk after a compressed one");
 auto refused=[&](Bytes b,size_t size,const char* what){check(refuses([&]{decodeCompressionApiBuffer(b,size);}),std::string("accepted: ")+what);};
 auto fine=buffer(273,273,{one});auto change=[&](size_t at,unsigned char v){auto b=fine;b[at]=v;return b;};
 refused(fine,272,"a buffer that records another size");refused(change(0,0),273,"another signature");refused(change(4,23),273,"a header shorter than its fields");refused(change(5,255),273,"a header longer than the buffer");
 refused(change(7,3),273,"another algorithm");refused(buffer(273,0,{one}),273,"a chunk size of 0");refused(change(24,uint8_t(one.size()+1)),273,"a chunk longer than the buffer");refused(change(27,255),273,"a chunk of 4 GiB");
 auto trailing=fine;trailing.push_back(0);refused(trailing,273,"data after the last chunk");refused(buffer(546,273,{one}),546,"a missing chunk");
 for(size_t cut=0;cut<fine.size();cut++)check(refuses([&]{decodeCompressionApiBuffer(View(fine).first(cut),273);}),"a buffer cut at "+std::to_string(cut)+" was accepted");
 std::cout<<"PASS hand-written streams: match lengths, block ends, stored chunks, refusals\n";
}
Bytes sample(std::mt19937& random,size_t size){
 Bytes b(size);auto pick=[&](size_t n){return size_t(random())%n;};
 switch(pick(6)){
 case 0:break;
 case 1:{auto period=1+pick(70000);for(size_t i=0;i<size;i++)b[i]=i<period?uint8_t(random()):b[i-period];break;}
 case 2:{auto bits=1+pick(8);for(auto& v:b)v=uint8_t(random()&((1u<<bits)-1));break;}
 case 3:for(size_t i=0;i<size;){auto n=1+pick(90000);bool noise=pick(2)!=0;auto v=uint8_t(random());for(size_t k=0;k<n&&i<size;k++,i++)b[i]=noise?uint8_t(random()):v;}break;
 case 4:for(size_t i=0;i<size;){if(i>8&&pick(3)){auto offset=1+pick(std::min<size_t>(i,65535)),n=3+pick(pick(20)?40:3000);for(size_t k=0;k<n&&i<size;k++,i++)b[i]=b[i-offset];}else b[i++]=uint8_t(random());}break;
 default:for(size_t i=0;i<size;i++)b[i]=uint8_t(i*i/3000);
 }
 return b;
}
// Files both sides must open: many kinds and sizes, around the 64 KiB and 1 MiB blocks too.
std::vector<Bytes> samples(){
 std::mt19937 random(20261221);std::vector<Bytes> out;out.push_back({});
 for(size_t size:{1,2,300,65535,65536,65537,131072,1048575,1048576,1048577,3*1048576+91})for(int i=0;i<3;i++)out.push_back(sample(random,size));
 for(int i=0;i<60;i++)out.push_back(sample(random,1+random()%200000));
 return out;
}
#ifdef _WIN32
// Compress()'s own buffers, whole and damaged. What both decoders accept is the same data.
void windowsStreams(){
 COMPRESSOR_HANDLE c=nullptr;DECOMPRESSOR_HANDLE d=nullptr;check(CreateCompressor(COMPRESS_ALGORITHM_XPRESS_HUFF,nullptr,&c)&&CreateDecompressor(COMPRESS_ALGORITHM_XPRESS_HUFF,nullptr,&d),"Windows' Compression API");
 std::mt19937 random(9);int streams=0,storedChunks=0,damaged=0,both=0;
 for(auto& raw:samples()){
  if(raw.empty())continue;Bytes in(raw.size()+65536);SIZE_T written=0;check(Compress(c,raw.data(),raw.size(),in.data(),in.size(),&written)!=0,"Compress");in.resize(written);
  streams++;storedChunks+=in.size()==raw.size()+28;check(decodeCompressionApiBuffer(in,raw.size())==raw,"the portable decoder differs from Windows on "+std::to_string(raw.size())+" bytes");
  for(int i=0;i<12;i++){
   auto bad=in;switch(random()%4){case 0:bad.resize(random()%bad.size());break;case 1:bad[random()%bad.size()]=uint8_t(random());break;case 2:bad[28+random()%std::min<size_t>(256,bad.size()-28)]^=uint8_t(1u<<random()%8);break;default:bad[random()%bad.size()]^=uint8_t(1u<<random()%8);}
   damaged++;Bytes ours,theirs(raw.size());try{ours=decodeCompressionApiBuffer(bad,raw.size());}catch(const std::runtime_error&){continue;}
   if(Decompress(d,bad.data(),bad.size(),theirs.data(),theirs.size(),&written)&&written==raw.size()){both++;check(ours==theirs,"a damaged stream decodes to other bytes than on Windows");}
  }
 }
 CloseCompressor(c);CloseDecompressor(d);check(storedChunks>0&&both>0,"the samples hold no stored chunk or no harmless damage");
 std::cout<<"PASS "<<streams<<" streams Windows made ("<<storedChunks<<" stored) and "<<damaged<<" damaged copies ("<<both<<" that both accept, equal)\n";
}
// Wine's side of the runtime's questions: ntdll has the export, and calling a function cabinet.dll lacks ends the process.
const char* wineVersion(){return "11.0";}
FARPROC WINAPI wineProcAddress(HMODULE module,LPCSTR name){
 if(module==GetModuleHandleW(L"ntdll.dll")&&reinterpret_cast<uintptr_t>(name)>0xffff&&!std::strcmp(name,"wine_get_version"))return reinterpret_cast<FARPROC>(&wineVersion);
 return GetProcAddress(module,name);
}
constexpr DWORD WineStub=0x80000100; // EXCEPTION_WINE_STUB
void unimplemented(){RaiseException(WineStub,EXCEPTION_NONCONTINUABLE,0,nullptr);}
fs::path packetPath(const fs::path& folder,const char* side,size_t i){return folder/(side+std::to_string(i)+".dat");}
void writePackets(const fs::path& folder,const char* side){auto data=samples();for(size_t i=0;i<data.size();i++)save(packetPath(folder,side,i),packSharedBytes(data[i],hash(data[i])));}
// Every file of the other side opens here and holds the same bytes.
void readPackets(const fs::path& folder,const char* side,bool compressed){
 auto data=samples();size_t packed=0;
 for(size_t i=0;i<data.size();i++){auto packet=load(packetPath(folder,side,i));check(unpackSharedFile(packet,data[i].size(),hash(data[i]))==data[i],std::string("a file packed under ")+side+" opens with other bytes");for(auto& b:blocks(packet))packed+=!b.raw;}
 check(compressed==(packed>0),std::string("files packed under ")+side+(compressed?" hold no compressed block":" hold a compressed block"));
}
int underWine(const fs::path& files,const fs::path& exchange){
 check(replaceImports(reinterpret_cast<const void*>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"),"GetProcAddress")),nullptr,reinterpret_cast<const void*>(&wineProcAddress))>0,"the runtime does not import GetProcAddress");
 check(replaceImports(nullptr,"cabinet.dll",reinterpret_cast<const void*>(&unimplemented))>0,"the runtime does not import the Compression API");
 shipped(files,false);readPackets(exchange,"windows",true);writePackets(exchange,"wine");return 0;
}
void wine(const char* files){
 check(GetProcAddress(GetModuleHandleW(L"ntdll.dll"),"wine_get_version")==nullptr,"this Windows says that it is Wine");
 struct Folder {fs::path path=fs::temp_directory_path()/("mmdhl-xpress-test-"+std::to_string(processId()));~Folder(){std::error_code ec;fs::remove_all(path,ec);}} exchange;fs::create_directories(exchange.path);
 windowsWrites=0;writePackets(exchange.path,"windows");size_t whole=0;for(auto& data:samples())whole+=(data.size()+SharedBlockSize-1)/SharedBlockSize;
 check(windowsWrites==whole,"not every block was packed by Windows' API");
 wchar_t self[32768];GetModuleFileNameW(nullptr,self,DWORD(std::size(self)));std::wstring command=L"\""+std::wstring(self)+L"\" --wine \""+fs::path(files).wstring()+L"\" \""+exchange.path.wstring()+L"\"";
 STARTUPINFOW start{};start.cb=sizeof(start);PROCESS_INFORMATION process{};std::cout.flush();
 check(CreateProcessW(nullptr,command.data(),nullptr,nullptr,TRUE,0,nullptr,nullptr,&start,&process)!=0,"cannot start the second process");
 WaitForSingleObject(process.hProcess,INFINITE);DWORD code=1;GetExitCodeProcess(process.hProcess,&code);CloseHandle(process.hThread);CloseHandle(process.hProcess);
 check(code!=WineStub,"under Wine the runtime calls a Compression API function, which ends the game");check(code==0,"the second process failed");
 readPackets(exchange.path,"wine",false);std::cout<<"PASS under Wine's conditions no Compression API call; files packed on each side open on the other\n";
}
#endif
}
int main(int argc,char** argv){try{
#ifdef _WIN32
 if(argc==4&&!std::strcmp(argv[1],"--wine"))return underWine(argv[2],argv[3]);
#endif
 if(argc!=2){std::cerr<<"usage: mmdhl_xpress_tests <folder of MMDPACK2 .dat files>\n";return 2;}
#ifdef _WIN32
 check(replaceImports(reinterpret_cast<const void*>(GetProcAddress(GetModuleHandleW(L"cabinet.dll"),"Decompress")),nullptr,reinterpret_cast<const void*>(&countedDecompress))==1&&
  replaceImports(reinterpret_cast<const void*>(GetProcAddress(GetModuleHandleW(L"cabinet.dll"),"Compress")),nullptr,reinterpret_cast<const void*>(&countedCompress))==1,"the runtime does not import Windows' Compress and Decompress");
#endif
 shipped(argv[1],true);crafted();
#ifdef _WIN32
 windowsStreams();wine(argv[1]);
#endif
 return 0;
}catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
