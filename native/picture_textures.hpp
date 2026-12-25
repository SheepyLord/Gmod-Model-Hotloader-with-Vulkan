#pragma once
// Client only. A character's pictures, given to the game a strip at a time. Loading a texture itself, the game reads the
// whole file, changes its order of bytes and copies it twice in one call: 90 to 120 ms for one of 4096 x 4096. Here threads
// prepare the pixels (pictures.hpp PictureStrips) and the game's thread copies as much as a frame has room for.
//
// A picture is filled under a name nobody asks for and takes the one the character's materials ask for when it is whole, so
// none is ever seen half done. From then on it is a texture of the game like any other: the materials hold it, it goes when
// they go, and after a lost device or mat_reloadtextures it is read from the archive again.
#include "pictures.hpp"
namespace mmd {
class PictureFeed {
 struct Impl;std::unique_ptr<Impl> impl;
public:
 // The pictures of a cached character that the game has not loaded yet. Its archive must be there and mounted. Throws when
 // the running game is not laid out as this module knows it: the game then loads them its own way.
 PictureFeed(const fs::path& cache,const std::string& asset,const std::atomic_bool* stop);
 // One picture that is a file of its own, by the name a material asks for it. In a session in which no character's picture
 // has been given yet nothing is given: how the game holds one is learned from those.
 struct Filed {fs::path file;std::string texture;};
 PictureFeed(Filed picture,const std::atomic_bool* stop);
 // Gives up what is not whole. The others stay as long as a material holds them.
 ~PictureFeed();
 // Gives the game what is ready, for about so many seconds. True once nothing is left. With no seconds it only reads what the
 // archive holds, on a thread of its own: that needs no mount yet, and the file has been opened once when the game mounts it.
 bool step(double seconds);
 struct Progress {size_t given=0,all=0;double waited=0,spent=0,longest=0;}; // strips; seconds for the game's lock, in all, and of the longest call
 Progress progress()const;
 void measureFilled(); // measuring only: the game fills each texture itself first
};
// Waits until the game's render thread has done all it has. Every call that may make or load a material, a texture or a model
// waits for that by itself. After this one the next calls do not, until the frame is handed over; at the end of a frame, where
// the game would wait next, it costs nothing.
void settleDrawing();
// Before the module goes: no texture may ask it for its pixels any more.
void closePictureTextures();
}
