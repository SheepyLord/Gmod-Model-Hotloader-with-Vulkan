# Model Hotloader for Garry's Mod

Import characters and props while the game is running. Open **Q → External Models** to turn a character into a ragdoll, NPC or player model, or place a static prop. You can use the normal game renderer or the optional Vulkan renderer.

[Workshop add-on](https://steamcommunity.com/sharedfiles/filedetails/?id=3810025467) · [Native downloads](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/releases/latest) · [What's new in 2.4.1](ReleaseNote.md) · [Preview video](https://www.youtube.com/watch?v=IvpritG_aKQ)

## Install and use

1. Subscribe to [Model Hotloader](https://steamcommunity.com/sharedfiles/filedetails/?id=3810025467) and close Garry's Mod.
2. Download **one** matching ZIP from [Releases](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/releases/latest). Windows uses the default 64-bit game or the x86-64 beta. Linux uses the x86-64 branch.
3. In Steam, choose **Garry's Mod → Manage → Browse local files**. Merge the contents of the ZIP's `GarrysMod` folder into this folder, where you see `bin` and `garrysmod`. Keep all files from the same build.
4. Start a map and open **Q → External Models**. The installation page identifies the renderer, missing files and available updates.

| Platform | ZIP ending | Choose it for |
| --- | --- | --- |
| Windows | `win64-opengl-remix.zip` | The game's Direct3D 9 renderer, RTX Remix, ReShade or another existing `d3d9.dll` |
| Windows | `win64-vulkan.zip` | DXVK on a Vulkan 1.3 driver. This installs `bin/win64/d3d9.dll` |
| Linux | `linux64-opengl.zip` | The game's OpenGL renderer |
| Linux | `linux64-vulkan.zip` | DXVK and the bundled ToGL replacement on a Vulkan 1.3 driver |

Windows needs the Microsoft Visual C++ x64 Redistributable. The ZIP places `mmdhl_vanilla_runtime_win64.dll` beside `gmod_win64.exe`, in `bin/win64` for the beta, and in `garrysmod/lua/bin` for the importer. A server needs the native package too. See [Linux setup](docs/LINUX.md) for the Linux paths and dependencies.

### If you also use RTX Remix

**Keep both subscriptions and the standalone 2.4.1 files.** Install the Windows `opengl-remix` package once. On a start with [RTX Remix for Garry's Mod](https://steamcommunity.com/sharedfiles/filedetails/?id=3829070317) active, its bundled Hotloader handles characters, tools and sounds. Disable RTX or remove the RTX package and restart. The standalone Hotloader resumes automatically, using the same models and settings.

If you only play with RTX, its package already supplies the Hotloader. If an older standalone installation was displaced by RTX, install the full standalone 2.4.1 ZIP once to get the separate files. Copying a loose add-on into `garrysmod/addons` can override Workshop updates.

**Upgrading from 2.3.0 with RTX.** If RTX says that `bin/win64/mmdhl_runtime_win64.dll` belongs to 2.3.0, close the game and make sure you have installed the complete 2.4.1 Windows `opengl-remix` ZIP. Move only that old DLL outside the game as a backup. Keep the new `mmdhl_vanilla` files and everything in `garrysmod/lua/bin` in place. Restart the game.

### Troubleshooting

- If a Windows Vulkan installation causes a startup or display problem, move only the `d3d9.dll` supplied by that ZIP out of `bin/win64`. Keep a renderer installed by another tool. On Linux, Steam's **Verify integrity of game files** restores the stock ToGL library.
- The Workshop add-on updates separately. Earlier modules can still run, and features that need newer files tell you when to update. A game update by itself appears in diagnostics. A missing file or failed engine check still produces an alert.
- The default physics backend uses multiple CPU cores. The experimental Vulkan backend can share the renderer's device with the DXVK download.

## Try the new controls

- Under **Physics & Performance → Life and Feelings**, choose a voice, change facial reactions or adjust breathing. Right-click a spawned ragdoll to bring it to life. The host can change movement and recovery under **Dynamic Active Ragdoll**.
- **Mesh Separator** lets you select part of a model in an editor and place it from **Static Props**. The original model stays intact.
- Face Poser captures the visible expression. **Resume live expressions** hands it back to the character.
- Under **Physics & Performance → Bullet holes**, choose which characters and clothing can tear. Shots and blasts work in vanilla, including Vulkan. [How bullet holes work across editions](docs/BULLET_HOLES.md).

<img width="3840" height="2160" alt="Model Hotloader in Garry’s Mod" src="https://github.com/user-attachments/assets/7d783459-ea74-42f5-a42b-1914ca347b0e" />

## Characters, physics and other formats

- **Import Character Models** reads PMX, PMD and VRM, and FBX, glTF/GLB and DAE characters with a skeleton. For those, and for any character whose bones the importer cannot match, the bone assignment window shows what was found and lets you assign the rest. [Guide](docs/CHARACTER_IMPORT.md).
- **Ragdoll physics…** (right-click a character ragdoll) edits its Source physics model: presets, collision shapes, joint limits, masses, damping, self-collision and every other `$collisionjoints` value, or copies them from an installed model. **Ragdoll physics for all spawns…** in the spawn menu's Character Models tab edits the physics every new spawn of a model gets. [Guide](docs/PHYSICS_EDITOR.md).
- Addon authors can let players hand files to their addon through `hook.Run('MMDHL.RequestUserFile', …)`, with the player's consent each time. [File access for other addons](docs/FILE_ACCESS.md).

## Model terms of use

Many MMD and VRM models are released only for making videos. Their terms often forbid using them in games or other software, sharing or re-uploading them, or showing them in sexual or violent content. The addon cannot check or enforce a model's terms, and importing a model gives you no right to use it: **you are responsible for following each model's terms, its author's wishes and the law.**

## Share models on the Workshop

Select imported models in the library and choose **Export as Workshop package…** to write a `.gma` (and a preview image) to `garrysmod/data/mmd_hotloader/exports`, then publish it with the `gmpublish` command the export window copies. Players who subscribe and have this addon get the models in the library's **Workshop** folder, labelled with the Workshop item they come from; deleted ones move to **Deleted Workshop models** until restored. A package can instead install as the player's own models (demo packs). Exporting needs a native release that includes package export; installing works with the current one. [How packages work](docs/WORKSHOP_PACKAGES.md).

## Build and verify

For a development build use Python 3.12, VS 2022 C++ Build Tools, the Windows SDK and CMake. The [release guide](docs/RELEASE.md) describes the Linux container, [active ragdoll module](active/README.md), installer checks, staging and Defender scans. The [package workflow](.github/workflows/package.yml) builds all four downloads.

```powershell
python -m pip install lupa==2.8
python scripts/check-i18n.py
python scripts/check-lua-tests.py
cmake -S . -B build -G "Visual Studio 17 2022" -A x64 "-DMMDHL_POLICY_OUTPUT=$PWD/build/native_policy.lua"
./scripts/build.ps1
ctest --test-dir build -C Release --output-on-failure
```

Use a dedicated test copy for interactive acceptance. The test tools write settings and development files into that copy. The commands below run in a test session you started.

```powershell
python scripts/prepare-acceptance.py
python scripts/test-carrier.py
python scripts/test-native-anatomy.py
python scripts/test-native-tools.py Xin
python scripts/test-library-ui.py
python scripts/test-native-extras.py
python scripts/test-compatibility.py imports
python scripts/test-compatibility.py materials
python scripts/test-compatibility.py eyes
python scripts/test-compatibility.py morphs
python scripts/test-secondary-scenes.py
python scripts/test-import-feedback.py
python scripts/test-native-stability.py Xin
python scripts/test-native-stability.py stress
python scripts/test-native-stability.py cycles
./scripts/game-stop.ps1
```

## Licenses

The project code is MIT with [third-party exceptions](THIRD_PARTY.md), including MPL-2.0 code. The separate active ragdoll module is GPL-3.0-only. The [Workshop recordings](licenses/WORKSHOP-SOUNDS.md) have their own terms. The public `addon.gma` and GitHub downloads exclude the recordings.
