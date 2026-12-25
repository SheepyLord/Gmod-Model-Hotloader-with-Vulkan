# 12. Standalone 2.4

The 2.4 port starts from the vanilla repository at `bed4582`, the matching secondary gravity, water, server settings and UI changes, and the [RTX source snapshot](https://github.com/SheepyLord/Gmod-Workshop-RTX-Remix/tree/e2dabe5b572f098c32b210fb3bece335178002bd/packages/model-hotloader). Earlier chapters document the original code and the 2.3 layouts. Use this chapter and [RELEASE.md](../docs/RELEASE.md) for the current distribution.

## Paths and invariants

- Keep authoring paths under `addon/lua/mmdhl`. The staged mount is `lua/mmdhl_vanilla/mmdhl`. The staging code prefixes literal `include` and `AddCSLuaFile` arguments. Test any dynamic path and register new class definitions in `standalone.lua`. Engine names, cache keys and save classes stay unchanged. The client and server both select the edition at autorun.
- The Windows core name is `mmdhl_vanilla`. The optional server module is `mmdhl_active` on both platforms. Do not reuse a Windows binary path owned by the RTX package. A dedicated server and public game load the runtime beside the executable. The beta and worker each need their own copy. Legacy Windows binaries are still tested through `mmdhl`.
- The shared character state machine is in `carrier.lua`. Visibility and handoffs involve `seen.lua`, `instances.lua` and `player_copies.lua`. `pictures.lua` coordinates preloading before the server creates a character. Verify both the new and old native APIs when changing startup or asset loading.
- `life*.lua` and `native/life*.cpp` layer motion over an instance. `active*.lua` and `sv_active.lua` drive a living body through the separately packaged [Rust bridge](../active/README.md). `anatomy*.lua` and `native/hands/` handle passive joints and finger contact. Test off states and empty maps. Preserve the guard on renderer-only damage and wetness effects.
- `library.lua` keeps brief rows and materializes full entries for older callers. `workshop.lua` paces discovery and imports. `workshop_updates.lua` migrates revisions. The source registry belongs outside the game cache, including tests. Set `MMDHL_SOURCES_DIR` to a fixture directory when running standalone test programs. Never read real player source paths to construct tests.
- The sound code in `addon/lua/mmdhl/sounds` uses `mmdhl.Sounds`. The voices' timing tables are public. The recordings and final Steam GMA must stay out of Git. The public GMA is the source for the Steam build.

## Checks and release

`test_character_scenarios.py` runs the imported LuaJIT scenarios via lupa. `test_standalone.py` exercises staging and all ownership combinations. `test_release_scan.py` exercises the archive scan gate. Also run CTest, Rust tests, the installer fixture, the release dry run and the game checks in the release guide. Use the package workflow for both platforms. A local build's hashes never replace the approved policy.
