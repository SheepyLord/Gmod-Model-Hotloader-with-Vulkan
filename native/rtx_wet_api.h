/* SPDX-License-Identifier: MIT */
/* Wet surfaces: d3d9.dll's rtxwet_* exports. A game says how wet a thing is (rtxwet_Set, once a frame while it changes), where on it
   (rtxwet_SetZones), and which of its draws belong to it (rtxwet_SetForDraws, or rtxwet_SetBody for things the game itself draws). The ray
   tracer lays a clear film over them, with drops that stand and now and then run. Their colors stay. The draws, materials and textures stay as
   they are, so a wet thing costs no more on the way to the renderer than a dry one.
   Say how wet something is, not how strong it shall look: strength and "darker when wet" are the player's (rtx.gmod.wetStrength and
   rtx.gmod.wetDarkness) and the renderer's work.
   Plain C; the modules that call it keep a byte-identical copy.

   Version 2 adds the material and the zones, and changes nothing that version 1 calls do. An older renderer answers 1 to
   rtxwet_GetApiVersion: it takes the longer rtxwet_State and reads its own part, and has no rtxwet_SetZones. */
#ifndef RTXWET_API_H
#define RTXWET_API_H
#include <stdint.h>

#define RTXWET_API_VERSION 2u
#define RTXWET_SLOTS 128u /* slot 0 is dry and cannot be set; 1 to 127 are yours to hand out */
#define RTXWET_ZONES 16u  /* zones of one slot */

/* Results: RTXWET_OK, or why the call did nothing. */
enum { RTXWET_OK = 0, RTXWET_E_ARGUMENT = 1, RTXWET_E_NO_DEVICE = 2 };

/* What a slot is made of (version 2). Give skin, cloth and hair of one character a slot each: they dry at their own pace. */
enum {
  RTXWET_BY_POROUS = 0, /* as version 1: cloth from porous 0.5 on, hard below */
  RTXWET_SKIN = 1,      /* soft broad highlights, beads, now and then one that runs */
  RTXWET_CLOTH = 2,     /* a gentle satin; no beads, it drinks them */
  RTXWET_HAIR = 3,      /* strands of light, a few beads */
  RTXWET_HARD = 4,      /* leather, metal, plastic, varnish: gloss and the most beads */
  RTXWET_RAW = 5        /* wood, concrete, stone, paper: they soak, and get a little darker even where the player wants no darkness */
};

typedef struct rtxwet_State {
  uint32_t structSize;  /* sizeof(rtxwet_State) */
  float origin[3];      /* a point of the thing, its hips or its middle, in the world, now. The water's line hangs on it */
  float forward[3];     /* where it faces now (only its heading counts); 0,0,0: the world's axes */
  float up[3];          /* unit: the direction that was up when the water's line was made, turned with the thing since. 0,0,0: the world's up */
  float line;           /* units along `up` from `origin`: what lies below is under water, or has been. Large (1e6): all of it; -1e6: none */
  float edge;           /* units over which wet turns to dry at the line and at the ends of a zone, about 2 to 6 for cloth and hair, 1 for skin;
                           at least 0.25. The border is uneven by itself */
  float below;          /* 0 to 1: how wet it is below the line. 1 out of the water now, 0.5 damp, 0 dry */
  float above;          /* 0 to 1: how wet the rest is. With zones leave it 0: of line, rest and zones the wettest counts */
  float flow;           /* 0 to 1: how many drops still run, where no zone says it. 1 just out of the water, 0 after 10 seconds: then they sit */
  float porous;         /* 0 to 1: 0 skin, leather, metal, plastic, varnish: water lies on it. 1 cloth, hair, wood: it soaks */
  float seed;           /* any number, the same for the thing's whole life: no two look alike */
  uint32_t material;    /* version 2: one of the values above */
} rtxwet_State;

/* What an amount looks like, on every material: from 1 down to 0.9 the film is whole; then it opens in patches that shrink, and is gone at 0.25.
   Beads are there from 0.5 on in full, and the last go at 0.05. So let an amount fall evenly from 1 to 0 over the time the material needs to dry
   (for 90 seconds in all: skin and hard things 30, cloth 60, hair 90), and rise to 1 within 0.2 to 0.5 seconds as the water comes. */

/* A place that is wet in its own way (version 2): a capsule, or a ball. In the world, as it is now. */
enum {
  RTXWET_ZONE_PART = 0, /* a part of a body, around a bone: all parts of a slot share the body out between them, hair and skirts too, and their
                           amounts go over into each other. Give all of them, also the dry ones */
  RTXWET_ZONE_SPOT = 1, /* a wet spot, a splash or a hand that was dipped: it ends at its radius and says nothing about the rest. Works on
                           crates as on bodies, beside parts or alone */
  RTXWET_ZONE_FREE = 2  /* no drop stands or runs in here (eyes with lashes and brows, mouth); only from, to and radius count */
};

typedef struct rtxwet_Zone {
  uint32_t kind;
  float from[3];        /* the ends of its middle line: of a bone the joint nearer to the hips, */
  float to[3];          /* and the one farther out. The same point twice is a ball */
  float radius;         /* PART: about how far the skin is from the middle line; it only shares out, so it needs not be exact. Else: its size */
  float amount;         /* 0 to 1: how wet it is here */
  float flow;           /* 0 to 1: how many drops still run here */
  float begin, end;     /* the stretch that is wet, 0 at `from` to 1 at `to`: 0, 1 all of it; 0.4, 1 a thigh that stood in water up to there */
  float soft;           /* units over which it ends (the stretch, a spot's rim); 0: the state's `edge` */
  float side[3];        /* the side that is wet: what faces this direction, which you turn with the bone or the thing. Its length says how much only
                           that side: 0 all around, 1 that side alone. A splash from the left: to its left; rain: up */
  float down[3];        /* the way drops slide here: the world's down, but a second late in the bone's own frame, so that a trace does not swing with
                           an arm that runs. 0,0,0: the world's down */
  float spare;          /* 0 */
} rtxwet_Zone;

#ifdef __cplusplus
extern "C" {
#endif
/* RTXWET_API_VERSION of the renderer. Missing in older renderers: then nothing can be wet. */
typedef uint32_t (*rtxwet_GetApiVersionFn)(void);
/* How wet a slot is from now on. NULL dries it and forgets its zones. Any thread, copied; it counts for the next frame that is traced. A slot
   that was not set for a minute dries by itself, so set a wet thing's slot at least every few seconds. Numbers that are not finite refuse the
   call. */
typedef int (*rtxwet_SetFn)(uint32_t slot, const rtxwet_State* state);
/* Version 2. Where the slot's thing is wet: up to RTXWET_ZONES zones, `size` is sizeof(rtxwet_Zone). In each frame in which the thing moves,
   after rtxwet_Set. Their order means nothing, and one with the amount 0 is the same as none but for a PART. NULL or 0 zones: the state's line
   and rest alone, as in version 1. The renderer holds 384 zones in all; a slot that finds no room is wet by its line and by the mean of its
   zones. */
typedef int (*rtxwet_SetZonesFn)(uint32_t slot, const rtxwet_Zone* zones, uint32_t count, uint32_t size);
/* The slot of the draws the calling thread makes from now on, until the next call; 0 for none. As rtxmask_SetForDraws: call it on the
   thread that draws, and set it back to 0. */
typedef int (*rtxwet_SetForDrawsFn)(uint32_t slot);
/* For things the game draws itself (props, its own characters): every model drawn with its middle inside this ball and no larger than the
   ball gets the slot. Set it in each frame the thing moves; radius 0 forgets it. At most 32 at a time (the slot numbers are free). */
typedef int (*rtxwet_SetBodyFn)(uint32_t slot, const float center[3], float radius);
#ifdef __cplusplus
}
#endif
#endif
