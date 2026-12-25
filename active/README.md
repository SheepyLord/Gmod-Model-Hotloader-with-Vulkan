# Active ragdolls

The server uses `gmsv_mmdhl_active_win64.dll` or `gmsv_mmdhl_active_linux64.dll` for balance, reactions and recovery. The Rust bridge receives joint transforms from the host's physics simulation. It returns targets for the next simulation step. The game remains responsible for collisions and ownership.

## Source and license

The bridge and tests come from the [RTX project at e2dabe5b5](https://github.com/SheepyLord/Gmod-Workshop-RTX-Remix/tree/e2dabe5b572f098c32b210fb3bece335178002bd/delirium/native). This repository adds Linux symbol lookup, keeps the Linux module resident for worker threads, and uses an independent filename on each platform.

The bridge source is MIT. The linked module is **GPL-3.0-only**. See the [license](nldelirium-LICENSE.txt) and [notice](nldelirium-NOTICE.txt). The other components communicate with this module through Garry's Mod Lua. Their licenses are listed in [THIRD_PARTY.md](../THIRD_PARTY.md).

[engine.json](engine.json) pins the [Delirium Physics engine](https://github.com/ronokopl/delirium-physics-no-game/tree/7d291653a478a7730caa2648997ac5417813a2cc), the source paths, every edit to the engine and the Rust toolchain. The build exports those paths from the pinned revision, checks each edit's context and extracts the stand-in get-up motions. [Cargo.lock](Cargo.lock) pins the remaining crates. No external game content is required.

## Rebuild from a release tag

Use Python 3.12, Git and Cargo. On Windows, open the x64 VS 2022 developer shell with the Windows SDK. Install the Rust version in `engine.json`.

```powershell
$version = (Get-Content active/engine.json -Raw | ConvertFrom-Json).toolchain
rustup toolchain install $version --profile minimal
$env:RUSTUP_TOOLCHAIN = $version
python scripts/build-active.py --test --bin build/bin/Release
```

The Linux build uses the pinned Rust archives and verifies their SHA-256 hashes before installing them under `vendor/`. Run this in the [release container](../docs/RELEASE.md) from the repository root.

```sh
/opt/python/cp312-cp312/bin/python3 scripts/build-active.py --test --bin build-linux64/bin
```

The script stages the engine and crate beside each other under the platform build directory. It runs Cargo with `--locked`, checks the two Lua module entry points and verifies that the Linux worker code stays resident. Pass `--active` when producing the final native manifest so it includes the module. The drop-in packager ships the matching license and notice.
