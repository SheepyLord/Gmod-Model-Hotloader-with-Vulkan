# Standalone release procedure

Model Hotloader 2.4.1 has three distribution components. See the [2.4.0 port review](VALIDATION_240.md) and the [2.4.1 bullet hole checks](BULLET_HOLES.md).

| Component | Where it goes | What it contains |
| --- | --- | --- |
| Four native ZIPs | GitHub release | Windows or Linux core modules, worker, runtime, CoACD, active ragdoll module, notices and optional Vulkan renderer |
| `addon.gma` | Public repository | Workshop code, translations, existing demo content and approved native identities. No recordings |
| `model-hotloader-workshop.gma` | [Steam item 3810025467](https://steamcommunity.com/sharedfiles/filedetails/?id=3810025467) only | The same public entries, the recording terms and 5,856 character sounds |

## Which edition runs

The RTX distribution uses the historical Windows module names. The standalone Windows client and server now require `mmdhl_vanilla`. The game and import worker each find `mmdhl_vanilla_runtime_win64.dll` beside their executable. Both Windows ZIPs install that file at the game root, in `bin/win64` and in `garrysmod/lua/bin`. The worker, CoACD, active module and release record also have separate names. The installation check can still identify older builds. A disabled RTX deployment does not provide a standalone fallback.

Garry's Mod can resolve duplicate Lua paths before executing either add-on. [stage_addon.py](../scripts/stage_addon.py) moves the packaged Lua tree into `lua/mmdhl_vanilla/` and gives it an independent autorun and localization filename. It preserves the bytes of the native policy. The [entry point](../addon/lua/autorun/mmdhl.lua) yields when the companion reports an active RTX start. Otherwise [standalone.lua](../addon/lua/mmdhl/standalone.lua) registers the original entity, weapon and tool names from the private paths. Character IDs, library settings, saves, package IDs and duplicator classes stay shared. Changing editions requires a restart. No file swap or Steam subscription change is needed.

## Build and check

1. Set `project(VERSION)` and `MMDHL_RELEASE` in [CMakeLists.txt](../CMakeLists.txt). Keep all earlier approvals. Prepare the player-facing changelog in [ReleaseNote.md](../ReleaseNote.md).
2. Use a clean checkout. Run `python scripts/check-i18n.py` and `python scripts/check-lua-tests.py` with Python 3.12 and `lupa==2.8`. This includes the standalone selection checks and the [character scenarios](../tests/test_character_scenarios.py).
3. On Windows, build Release with VS 2022 and run CTest and the installer fixture. The CMake option `-DMMDHL_POLICY_OUTPUT=<build>/native_policy.lua` keeps development hashes out of the public policy. Build the [active module](../active/README.md), then build DXVK. Generate the release manifest with `--active --renderer build-dxvk/src/d3d9/d3d9.dll` and package both variants with [package-dropin.py](../scripts/package-dropin.py).
4. Run the Linux build in the pinned container. It builds and checks the core, renderer, ToGL exports and active module. Use a disposable source checkout because the container writes build files as root.

```bash
docker run --rm -v "$PWD:/src" -w /src quay.io/pypa/manylinux_2_28_x86_64:2026.10.09-1 scripts/build-linux.sh linux64
```

## Publish

Use a successful [Build drop-in package](../.github/workflows/package.yml) run for the intended commit on `main`. The [publisher](../scripts/publish-native-release.py) checks the run ID, release, commit, native hashes, executable-side runtimes, renderer variants, active-module notices, approval history and archive contents.

```powershell
python scripts/publish-native-release.py publish --dry-run --run $run --game-root $testCopy --notes $notes
$artifacts = "build/release-run-$run"
python scripts/workshop_audio.py --archives $privateArchives --base "$artifacts/addon.gma" --game-root $testCopy
```

The last command checks the five private input archives against [the sound inventory](../scripts/workshop-audio.json). It packages the character clips under `sound/mmdhl_vanilla/` and verifies every file against the public GMA or the approved recording. Keep the input archives and `build/workshop/` out of Git and the native ZIPs. See [recording terms](../licenses/WORKSHOP-SOUNDS.md).

Test the actual release files on the public, dev and x86-64 game copies. Check both realms, both renderers, an NPC, a ragdoll, the tools, the settings pages and the voice list. With both editions installed, verify RTX active, disabled, Remix off and RTX removed. Compare the standalone hashes after each run. Check a previous native download with the new Workshop code.

Run [Windows Defender verification](https://github.com/SheepyLord/Gmod-Workshop-RTX-Remix/blob/e2dabe5b572f098c32b210fb3bece335178002bd/tools/av_check.py.md) on the four prepared ZIPs, public GMA and private Workshop GMA, including each extracted tree. Run it from the RTX tools checkout with absolute input paths and `--copy --wait 600 --json <report>`. A detection or missing verdict stops the release. Store the report outside the download directory.

```powershell
python scripts/publish-native-release.py publish --run $run --game-root $testCopy --notes $notes --scan-report $report
```

The publisher compares the prepared archive hashes with the successful Defender results before creating the release. Its GitHub tag identifies the tested build commit. A following approval commit updates the public policy and GMA. Download the four published assets, compare their digests, repeat the scan, and mark the release latest after verification. Upload only the tested Workshop GMA to Steam, with the full changelog. Verify the Steam receipt and the subscribed download where available. Mirror distribution is a separate step.
