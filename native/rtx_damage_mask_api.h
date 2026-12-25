/* SPDX-License-Identifier: MIT */
/* Damage masks (ADR 0443 of the GMod native loader project): d3d9.dll's rtxmask_* exports. A game names a mask for the
   draws its thread makes from then on. The ray tracer reads the mask at those surfaces' own texture coordinates: the
   mask's alpha multiplies the surface's opacity, the surface is cut where that alpha is below one half, and the mask's
   colour multiplies the albedo. The material, and the replacement material its albedo's hash finds, stay as they are.
   Plain C; the loader project keeps a byte-identical copy for the modules that call it. */
#ifndef RTXMASK_API_H
#define RTXMASK_API_H
#include <stdint.h>

#define RTXMASK_API_VERSION 1u
#define RTXMASK_SIZE_SMALL 512u            /* a mask is square: RTXMASK_SIZE_SMALL, _LARGE or _HUGE texels a side */
#define RTXMASK_SIZE_LARGE 1024u
#define RTXMASK_SIZE_HUGE 2048u            /* renderers before runtime patch 0197 answer RTXMASK_E_ARGUMENT to it */
#define RTXMASK_MAX_MASKS 512u             /* masks alive at once */
#define RTXMASK_MAX_BYTES (1024ull << 20)  /* video memory of all masks, their mip levels and destroyed ones not yet freed */

/* Results: RTXMASK_OK, or why the call did nothing. */
enum { RTXMASK_OK = 0, RTXMASK_E_ARGUMENT = 1, RTXMASK_E_NO_DEVICE = 2, RTXMASK_E_NOT_FOUND = 3, RTXMASK_E_LIMIT = 4,
       RTXMASK_E_MEMORY = 5 };

typedef struct rtxmask_Stats {
  uint32_t structSize;          /* sizeof(rtxmask_Stats) */
  uint32_t masksAlive;          /* masks created and not destroyed */
  uint64_t bytesHeld;           /* the video memory of the masks alive and of destroyed masks not yet freed */
  uint64_t masksCreated;        /* since the process started */
  uint64_t masksDestroyed;
  uint64_t rectsQueued;         /* rectangles given to rtxmask_UpdateRect */
  uint64_t rectsWritten;        /* rectangles written into the masks on the render thread */
  uint64_t drawsMasked;         /* draws that reached the ray tracer with a mask set on their thread */
  uint64_t drawsBound;          /* of those, draws whose mask the render thread bound to the surface */
  uint64_t setsWithoutDraw;     /* masks set and then cleared or replaced with no draw reaching the ray tracer between */
  uint64_t staleDraws;          /* draws whose mask was destroyed before the render thread reached them: drawn without it */
  uint64_t slotsReleased;       /* texture slots of destroyed masks freed once no surface used them */
  uint32_t releasesPending;     /* destroyed masks still held */
  uint32_t deviceReady;         /* 1 while the runtime's device can make masks */
} rtxmask_Stats;

#ifdef __cplusplus
extern "C" {
#endif
/* RTXMASK_API_VERSION. */
typedef uint32_t (*rtxmask_GetApiVersionFn)(void);
/* A new mask of size x size texels (RTXMASK_SIZE_*), RGBA8: red, green, blue and alpha bytes, rows rowPitch bytes apart
   (0: size * 4). pixels may be NULL for a mask that cuts and darkens nothing, every byte 255. The runtime copies the
   pixels before it returns. *outHandle is never 0 for a mask and 0 after a failure. */
typedef int (*rtxmask_CreateFn)(uint32_t size, const void* pixels, uint32_t rowPitch, uint64_t* outHandle);
/* Writes a width x height rectangle at (x, y) of a mask, in the layout rtxmask_Create takes. The render thread writes
   it before it next draws with the mask, or at the end of the frame. */
typedef int (*rtxmask_UpdateRectFn)(uint64_t handle, uint32_t x, uint32_t y, uint32_t width, uint32_t height,
                                    const void* pixels, uint32_t rowPitch);
/* Destroys a mask. Draws the render thread has not reached yet are drawn without it. */
typedef int (*rtxmask_DestroyFn)(uint64_t handle);
/* The mask for the draws the calling thread makes from now on, until the next call; 0 for none. A handle that names
   no mask clears it and returns RTXMASK_E_NOT_FOUND. */
typedef int (*rtxmask_SetForDrawsFn)(uint64_t handle);
/* RTXMASK_OK, or RTXMASK_E_ARGUMENT for a missing or older struct. */
typedef int (*rtxmask_GetStatsFn)(rtxmask_Stats* stats);
#ifdef __cplusplus
}
#endif
#endif
