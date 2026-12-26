# Model Hotloader 2.4.0 port review

25 December 2026. The comparison used standalone `bed4582` and [the RTX package's Alive 6 snapshot](https://github.com/SheepyLord/Gmod-Workshop-RTX-Remix/commit/e2dabe5b572f098c32b210fb3bece335178002bd). The RTX input index supplied a digest for every imported native and add-on source file. Renderer-specific features continue to check for their runtime.

## Findings addressed

| Finding | Change and check |
| --- | --- |
| An RTX install can retain, replace or archive files at the legacy Windows paths, even if its add-ons are inactive. Identical Lua paths can also shadow one another. | Use an independent Windows binary family, private mounted Lua paths and one live decision per realm. Preserve all public save classes, installed content and previous native approvals. Test both editions on one test copy. |
| The main Windows game could not load the runtime with only the beta and worker copies. | Put an identical runtime next to the game executable too. Check the actual loaded path and both package variants. |
| Updating the compatibility report could clear a warning about the separate physics binary. | Preserve native-file warnings across game checks. Keep a game update alone in diagnostics. Verify both mixed installations and the normal settings screen. |
| A file resized within one timestamp could pass an in-session Workshop cache check. An unavailable backup or a failed restore could lose a player's choices. | Compare the live size, verify the preserved settings and retain a failed restore for the next scan. Include the failed-write case in the Workshop regression tests. |
| Broadcasting a catalog without a recipient tried to access a missing player. | Maintain independent cancellation state for a broadcast and each joining player. Test both delivery paths. |
| Linux static toolchains can have distinct error-category objects in the runtime and its caller. Windows-backed Linux mounts can briefly report an inconsistent size while a metadata file is being replaced. | Classify POSIX errors by category and value across module boundaries. Retry inconsistent JSON reads with bounded backoff. Keep hard failures for persistent errors. The read/write test passed five consecutive runs on a shared mount. |
| The original Windows-only test assumed the private registry lived at a Windows display path. | Check platform-relative display paths and the actual backed-up bytes. Isolate all worker test registries from user data. |

## Local checks

The [first distribution build](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/actions/runs/51860638978) caught a Windows race while four workers generated Source materials. A new texture name can become visible before the publishing rename has released its handle. Holding that handle open reproduced the false damage warning on the same valid VTF. PNG and VTF headers and both archive passes now use a reader that permits the rename, reads the size from the same handle and reports actual I/O failures separately. The regression test also covers an exclusive lock, a retry after the lock is released and exact archive bytes.

An additional start on a clean public game copy with an empty cache loaded the sample. A second start brought a ragdoll to life, returned it to rest and used Mesh Separator to detach and place 73 selected triangles as a static prop. The standalone GMA test checked 40 voices and all 5,856 recordings. A separate LuaJIT test opened and closed the Linux solver in four successive Lua states.

| Check | Result |
| --- | --- |
| Windows x64 Release | 53 of 53 CTest checks, standalone validation and installer fixture passed |
| Linux x86-64 in the pinned manylinux container | 51 of 51 CTest checks and the ToGL export check passed. The highest required glibc version checked for the core, worker, solver and shim was 2.28 |
| Active ragdoll module | 26 Rust checks on each platform |
| Offline suite | 58 scripts including 331 LuaJIT scenarios. 2,523 phrases in seven languages with no localization errors or warnings |
| Windows public build 27128702 | Direct3D 9 and Vulkan. With the RTX distribution present, checked active RTX, the loader off switch, Remix off, removal of the configured RTX source and uninstallation. The original standalone files retained their hashes |
| Windows dev build 27327625 | Vulkan. Both realms, imported NPC and ragdoll, tools, voice list and character motion passed |
| Windows x86-64 beta copy 27102206 | The 2.4.0 package and the earlier 2.3.0 native download each spawned a character and a ragdoll. The old download received the update offer |

The test used a private mount helper for the real GMA on isolated, Workshop-disabled copies of the game. Each run checked the loaded modules, console and settings restoration. Local tests cover Windows gameplay and Linux builds and simulations. They do not establish live Linux gameplay or compatibility with every third-party server.

The elevated-floor simulation on Linux showed one short corrective movement in the fourth second. The test checks the correction separately, then requires five seconds under the original 0.5 joule rest limit. The Windows rest test is unchanged. This adjustment changes only the test.

## Distribution checks

The [Windows and Linux jobs](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/actions/runs/51865237888) built [2.4.0](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/releases/tag/2.4.0) at `d7be1a562e8e`. With the packaged workers, 24 imports on each platform, four at a time, produced one common model ID and byte-identical material archives. The highest glibc version needed by the shipped Linux binaries was 2.28.

Windows Defender passed all four ZIPs, the 160-entry public GMA, the 6,017-entry Steam GMA and every extracted folder. The four fresh GitHub downloads matched the published checksums. Defender passed those downloads and their extracted folders again. Both scans allowed ten minutes for a delayed verdict.

The test copies ran the published Windows files on the public, dev and x86-64 branches. With both editions present, the same character settings survived an RTX start, disabling the loader, turning Remix off, removing the configured RTX source and uninstalling the loader. A separate trial renamed a character in each edition. Both names carried over to the other edition.

The original dev test copy displayed a client database warning that was already present in its earlier logs. A fresh dev copy verified against all 2,861 files of build 27327625 passed without this warning.

Leaving the entire Windows 2.3.0 installation in place exposed a warning in the existing RTX edition. It checked `bin/win64/mmdhl_runtime_win64.dll` from 2.3.0 even though its own 2.3.1 runtime was loaded from `garrysmod/lua/bin`. Setting the old file aside cleared that warning. See the [upgrade instructions](../README.md#if-you-also-use-rtx-remix).

The public GMA and the GitHub downloads exclude the recordings. The [Workshop update](https://steamcommunity.com/sharedfiles/filedetails/changelog/3810025467) contains the same 160 public entries, the sound terms and 5,856 recordings. The tests resolved every configured voice choice and each of the 1,190 direct body sound paths.

See [the release procedure](RELEASE.md) for the build and verification steps.
