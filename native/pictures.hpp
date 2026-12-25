#pragma once
// A character's pictures as the game gets them: the uncompressed Source textures of its materials archive
// (materials-v5.gma, assets.cpp prepareSourceMaterials). The thread that loads a character reads their alpha there instead of
// decoding the PNGs once more, and the game loads them in the order in which a thread of its own reads the archive ahead.
#include "runtime.hpp"
#include <condition_variable>
#include <map>
#include <memory>
#include <optional>
#include <thread>
namespace mmd {
// A file read at given places in pieces as large as asked for. (The C++ library's streams read 4 KB at a time, which for
// an archive of a gigabyte is a quarter of a million calls.)
class PlacedFile {
#ifdef _WIN32
 void* handle;
#else
 int handle;
#endif
 uint64_t bytes=0;
public:
 explicit PlacedFile(const fs::path& path);
 ~PlacedFile();
 PlacedFile(const PlacedFile&)=delete;PlacedFile& operator=(const PlacedFile&)=delete;
 bool open()const;
 uint64_t size()const{return bytes;}
 // How many bytes were read: fewer than asked for at the end of the file or after a failure.
 size_t read(uint64_t at,void* to,size_t count)const;
};
// One picture of an archive: where its pixels at full size begin (width * height * 4 bytes, RGBA; the smaller levels lie
// before them, the smallest first) and where its file ends; levels: how many sizes it has; flags: its texture flags.
struct ArchivedPicture {uint64_t pixels=0,end=0;int width=0,height=0,levels=0;uint32_t flags=0;};
// By path in the archive ("materials/mmd/t/<16 digits>.vtf"). An archive can come from another server, so every number in it
// is checked against the size of the file, and a texture that is not laid out exactly as this module writes one is left
// out. Empty when the file is no such archive, or once `stop` is set.
std::map<std::string,ArchivedPicture> archivedPictures(const PlacedFile& archive,const std::atomic_bool* stop=nullptr);
// The same for a texture that is a file of its own, or nothing when it is laid out in another way.
std::optional<ArchivedPicture> filedPicture(const PlacedFile& texture);
// The pixels of one, or nothing when they cannot be read whole.
std::unique_ptr<unsigned char[]> readPicture(const PlacedFile& archive,const ArchivedPicture& picture);
// The path of a cached texture in the archives; full: one kept larger than 4096 (runtime.hpp MaxTextureEdge).
std::string archivedPath(std::string_view texture,bool full);

// Pictures as the game's texture memory holds them (blue, green, red, alpha), read from an archive by threads of low
// priority and cut into strips: the game's thread then only copies, and spreads a large picture over several frames.
// A strip is some rows of the full size and, of every smaller level, the rows they shrink to.
struct PictureStrip {
 struct Level {int width=0,top=0,rows=0;size_t at=0;}; // its rows and where their bytes begin
 size_t picture=0;int top=0,rows=0;std::vector<Level> levels;std::unique_ptr<unsigned char[]> bytes;size_t size=0;
 bool good=false; // false: the archive could not be read there
};
class PictureStrips {
public:
 // Sides that are powers of two only (stripped). opaque: the fourth byte of each pixel is left 0.
 struct Wanted {ArchivedPicture at;bool opaque=false;};
 static constexpr size_t StripBytes=size_t(4)<<20,MostAhead=8; // a strip's rows at full size; strips held at once
 static bool stripped(const ArchivedPicture& picture);
 PictureStrips(const fs::path& archive,std::vector<Wanted> pictures,unsigned threads,const std::atomic_bool* stop=nullptr);
 ~PictureStrips(); // waits for the strips being read, no longer
 size_t strips()const{return plan.size();}
 // The next strip in the order of the pictures; none while it is being read, and none once over().
 std::optional<PictureStrip> take();
 // The picture whose strip comes next, and whether it is its first one.
 std::optional<std::pair<size_t,bool>> upcoming()const;
 void giveBack(PictureStrip&& strip); // its memory serves another one
 bool over()const;
 PictureStrips(const PictureStrips&)=delete;PictureStrips& operator=(const PictureStrips&)=delete;
private:
 struct Place {size_t picture;int top,rows;};
 PlacedFile file;std::vector<Wanted> wanted;std::vector<Place> plan;const std::atomic_bool* closing;
 mutable std::mutex guard;std::condition_variable room;bool stopping=false;size_t next=0,taken=0;
 std::map<size_t,PictureStrip> ready;std::vector<std::pair<size_t,std::unique_ptr<unsigned char[]>>> spare;
 std::vector<std::thread> workers;
 void work();
 PictureStrip read(const Place& place);
};
// One strip read at once, on the caller's thread.
PictureStrip readStrip(const PlacedFile& archive,const ArchivedPicture& picture,bool opaque,int top,int rows,std::unique_ptr<unsigned char[]> memory={},size_t size=0);

// Jobs that a few other threads of low priority work off together with the thread that made them. They begin at once.
// finish() helps until none is left and then throws what one of them threw. After a failure none begins any more,
// except that a job refused for want of memory is tried once more when no other runs beside it. Whoever leaves
// without finish() waits only for the jobs that have begun.
class SideJobs {
 size_t count;std::function<void(size_t)> work;
 std::atomic<size_t> next{0};std::atomic_bool over{false};
 std::vector<std::exception_ptr> failures;
 std::vector<std::thread> helpers;
 void run();
 void join();
public:
 SideJobs(size_t count,std::function<void(size_t)> work,unsigned helpers);
 ~SideJobs();
 void finish();
 SideJobs(const SideJobs&)=delete;SideJobs& operator=(const SideJobs&)=delete;
};
// How many threads may help one load. Few: a map runs meanwhile, and the frame comes first (ADR 0255).
unsigned sideHelpers();
}
