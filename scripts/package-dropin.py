"""Stage the drop-in GarrysMod folders with the native files of one build.

With --renderer (the patched DXVK d3d9.dll recorded in native-release.json) two
packages are made: <name>-vulkan also installs DXVK as bin/win64/d3d9.dll, so
Garry's Mod renders through Vulkan and the Vulkan physics processor can share
its device; <name>-opengl-remix leaves Source's Direct3D 9 in place for PCs
where DXVK does not work or another d3d9.dll (RTX Remix, ReShade) must stay.
Without --renderer, one package named <name> holds the native files only.

A Linux build (native-release.json's platform linux64) puts every native file in
garrysmod/lua/bin (the runtime is found beside the modules, $ORIGIN). Garry's Mod
on Linux draws through ToGL (bin/linux64/libtogl_client.so: Direct3D 9 on OpenGL).
With --renderer (the renderer build folder, build-dxvk-linux64, recorded in
native-release.json) two packages are made: <name>-vulkan also replaces ToGL with
renderer/togl's libtogl_client.so and adds DXVK's libdxvk_d3d9.so, so the game
renders through Vulkan; <name>-opengl leaves the game's ToGL. Without --renderer,
one package named <name> holds the native files only.

Every package also carries the project's license and the notices of everything
built into the native files in GarrysMod/bin/win64/LICENSES (DXVK's in
DXVK-LICENSES beside it); packaging stops when they are incomplete. The source
the files are built from is published in the public repository (PUBLIC_REPOSITORY).

The Lua addon is not included: Workshop is its only distribution channel, and a
loose copy in garrysmod/addons would override the Workshop addon and its update
notices. The Workshop Lua runs these binaries whether it knows them or not: until
their native-release.json record (release, build, sizes and SHA-256) is added to
native_policy.lua, External Models shows a warning that it does not know them.
"""
import argparse, hashlib, json, os, pathlib, re, shutil, zipfile
from native_manifest import PLATFORM_FILES, active_file, linux_renderer_files

ROOT = pathlib.Path(__file__).resolve().parents[1]
NATIVE = tuple(PLATFORM_FILES['win64'].values())
RUNTIME = PLATFORM_FILES['win64']['runtime']
# DXVK's own license and those of the subprojects linked into d3d9.dll.
DXVK_LICENSES = {'dxvk.txt': 'LICENSE', 'dxbc-spirv.txt': 'subprojects/dxbc-spirv/LICENSE', 'libdisplay-info.txt': 'subprojects/libdisplay-info/LICENSE'}
# Project notices beside the dependency notices in licenses/ (THIRD_PARTY.md lists them).
PROJECT_NOTICES = {'Model-Hotloader-LICENSE.txt': 'LICENSE', 'THIRD_PARTY.md': 'THIRD_PARTY.md'}
# Where players download releases and read the source (the MPL-2.0 files of
# THIRD_PARTY.md included), and the Workshop addon these files belong to.
PUBLIC_REPOSITORY = 'https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan'
WORKSHOP = 'https://steamcommunity.com/sharedfiles/filedetails/?id=3810025467'
HEADER = '''Model Hotloader native files {release} (build {build}), Windows x64{variant}

These are the native files only. The addon itself comes from the Steam Workshop:
{workshop}
Keep it subscribed, and do not copy any addon folder into garrysmod\\addons,
which would override the Workshop version.

Newer releases: {repository}/releases
Source code: {repository}
'''
STEPS = '''
1. Close Garry's Mod. Use the default 64-bit game or the x86-64 beta.
2. Copy the GarrysMod folder in this archive onto your Garry's Mod folder, for
   example C:\\Program Files (x86)\\Steam\\steamapps\\common\\GarrysMod, and
   replace existing files. Its contents go into the game folder itself (the one
   that contains bin and garrysmod), NOT into the garrysmod folder inside it.
   It adds:
   - garrysmod\\lua\\bin: native modules, import worker, runtime and CoACD
   - garrysmod\\shaders\\fxc: character model shaders
   - {runtime}: runtime beside the main game and dedicated server
   - bin\\win64\\{runtime}: runtime beside the x86-64 beta{renderer_line}
   - bin\\win64\\LICENSES{dxvk_licenses}: license notices of Model Hotloader
     and the libraries built into these files
   Check that {runtime} is beside gmod_win64.exe and in bin\\win64.
3. If you also use the Workshop RTX Remix package, its Model Hotloader takes
   over on RTX starts. Keep this add-on subscribed and these files installed.
   Restart without RTX to return to this copy. Choose -opengl-remix when
   another renderer owns d3d9.dll.
4. Start Garry's Mod and open Q > External Models. Missing or mismatched files
   are reported there with repair instructions.{renderer_check}
   Files the Workshop addon does not know yet (a test build, a release newer
   than the addon) still run, with a warning there.

The Microsoft Visual C++ x64 Redistributable is required.
'''
VULKAN = '''
This package switches Garry's Mod to DXVK, which runs the game's Direct3D 9
renderer on Vulkan (every game session, not only Model Hotloader). It lowers
the GPU load and lets the Vulkan physics processor share the renderer's device.
It needs a graphics driver with Vulkan 1.3.

Use the -opengl-remix package instead if bin\\win64\\d3d9.dll already exists in your
Garry's Mod folder (RTX Remix, ReShade or another tool installed it): this
package would replace that file. To return to Direct3D 9 later, delete
bin\\win64\\d3d9.dll. Do the same if the game no longer starts or draws wrongly.

DXVK {dxvk} (github.com/doitsujin/dxvk; zlib license, its dxbc-spirv and
libdisplay-info parts MIT; see bin\\win64\\DXVK-LICENSES)
with Model Hotloader's patches:
{patches}
'''
NO_VULKAN = '''
This package leaves Garry's Mod on its own Direct3D 9 renderer. Use it when the
-vulkan package's DXVK renderer does not work on your PC, or when you keep
another d3d9.dll such as RTX Remix. If you installed the -vulkan package
before, delete bin\\win64\\d3d9.dll to return to Direct3D 9 (only when Q >
External Models shows "Renderer: DXVK (Vulkan)").
'''

LINUX_HEADER = '''Model Hotloader native files {release} (build {build}), Linux, {branch}

These are the native files only. The addon itself comes from the Steam Workshop:
{workshop}
Keep it subscribed, and do not copy any addon folder into garrysmod/addons,
which would override the Workshop version.

Newer releases: {repository}/releases
Source code: {repository}
'''
LINUX_STEPS = '''
1. Close Garry's Mod. {branch_step}
2. Copy the GarrysMod folder in this archive onto your Garry's Mod folder (Steam >
   Garry's Mod > Manage > Browse local files; usually
   ~/.local/share/Steam/steamapps/common/GarrysMod) and merge it with the folders
   there, replacing existing files. Its contents go into the game folder itself
   (the one that contains bin and garrysmod), NOT into the garrysmod folder inside it.
   It adds:
   - garrysmod/lua/bin: native modules, import worker and runtime{coacd_line}
   - garrysmod/shaders/fxc: character model shaders{renderer_line}
   - garrysmod/lua/bin/LICENSES: license notices of Model Hotloader and the
     libraries built into these files
   Check: <Garry's Mod folder>/garrysmod/lua/bin/{runtime} must exist afterwards.
3. If you also use the Workshop RTX Remix package, its Model Hotloader takes
   over on RTX starts. Keep this add-on subscribed and these files installed.
   Restart without RTX to return to this copy. Choose -opengl-remix when
   another renderer owns d3d9.dll.
4. Start Garry's Mod and open Q > External Models. Missing or mismatched files
   are reported there with repair instructions.{renderer_check}
   Files the Workshop addon does not know yet (a test build, a release newer
   than the addon) still run, with a warning there.

Choosing files to import opens zenity (part of the Steam Linux Runtime and of
most desktops) or, without it, kdialog.
The files need glibc 2.28 or newer, which every Steam Linux Runtime provides.
'''
LINUX_VULKAN = '''
This package switches Garry's Mod to Vulkan: it replaces bin/linux64/libtogl_client.so,
the game's layer that runs its Direct3D 9 renderer on OpenGL, with Model Hotloader's,
which runs it on DXVK (every game session, not only Model Hotloader). The Vulkan
physics processor can then share the renderer's device. It needs a graphics
driver with Vulkan 1.3.

To return to OpenGL, verify the game files in Steam (Garry's Mod > Properties >
Installed Files > Verify integrity of game files): that restores the game's own
libtogl_client.so. Do the same if the game no longer starts or draws wrongly. A
Garry's Mod update that replaces libtogl_client.so also returns the game to OpenGL;
copy this package again afterwards.

DXVK {dxvk} (github.com/doitsujin/dxvk; zlib license, its dxbc-spirv and
libdisplay-info parts MIT) with Model Hotloader's patches:
{patches}
libtogl_client.so keeps the interface of Valve's ToGL (MIT). Their notices are in
bin/linux64/DXVK-LICENSES.
'''
LINUX_NO_VULKAN = '''
This package leaves Garry's Mod on its own OpenGL renderer (ToGL). If you installed
the -vulkan package before, verify the game files in Steam (Garry's Mod >
Properties > Installed Files) to restore the game's libtogl_client.so (only when
Q > External Models shows "Renderer: DXVK (Vulkan)").
'''
LINUX_BRANCHES = {
    'linux64': ('64-bit (x86-64 branch)', 'It must be on the 64-bit branch (Steam > Garry\'s Mod >\n   Properties > Betas > x86-64): the default branch is 32-bit on Linux, which\n   Model Hotloader does not support.'),
}
# Notices of what only the Linux files contain: ICU (built into the runtime) and the OpenMP
# runtime that CoACD's wheel bundles.
LINUX_NOTICES = {'linux64': ('icu.txt', 'libgomp-GPL-3.0-with-GCC-exception.txt')}
# The Linux renderer's notices: DXVK's (as on Windows) and Valve's ToGL, whose interface
# libtogl_client.so keeps.
LINUX_RENDERER_NOTICES = {'togl.txt': ROOT/'licenses/linux/togl.txt'}

def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def openmp_files(native_dir):
    """CoACD's OpenMP runtime (libgomp-<hash>.so.1), which lib_coacd.so loads from beside it."""
    return sorted(p.name for p in native_dir.glob('libgomp*.so*'))

def stage_linux(output, name, release, native_dir, renderer=None, dxvk=ROOT/'vendor/dxvk-native'):
    platform = release['platform']
    folder = output/name
    archive = output/(name + '.zip')
    if folder.exists():
        shutil.rmtree(folder)
    archive.unlink(missing_ok=True)
    game = folder/'GarrysMod'
    lua_bin = game/'garrysmod/lua/bin'
    lua_bin.mkdir(parents=True)
    files = [entry['name'] for entry in release['files'].values()]
    if 'coacd' in release['files']:
        files += openmp_files(native_dir)
    for native in files:
        shutil.copyfile(native_dir/native, lua_bin/native)
        if not native.endswith('.json'):
            (lua_bin/native).chmod(0o755)
    # Named for the platform: both Linux packages can share a game folder.
    shutil.copyfile(native_dir/'native-release.json', lua_bin/f'mmdhl-native-release-{platform}.json')
    shaders = game/'garrysmod/shaders/fxc'
    shaders.mkdir(parents=True)
    for shader in sorted((ROOT/'addon/shaders/fxc').glob('mmdhl_*.vcs')):
        shutil.copyfile(shader, shaders/shader.name)
    notices = lua_bin/'LICENSES'
    notices.mkdir()
    if 'active' in release['files']:
        for notice in ('nldelirium-LICENSE.txt', 'nldelirium-NOTICE.txt'):
            shutil.copyfile(ROOT/'active'/notice, notices/notice)
    for notice, relative in PROJECT_NOTICES.items():
        shutil.copyfile(ROOT/relative, notices/notice)
    for notice in sorted((ROOT/'licenses').glob('*.txt')):
        shutil.copyfile(notice, notices/notice.name)
    for notice in LINUX_NOTICES[platform]:
        shutil.copyfile(ROOT/'licenses/linux'/notice, notices/notice)
    record = release.get('renderer') or {}
    if renderer:
        # The game loads ToGL from bin/linux64; the replacement loads DXVK from beside itself.
        engine = game/'bin/linux64'
        engine.mkdir(parents=True)
        shim, library = renderer
        for source, target in ((shim, 'libtogl_client.so'), (library, 'libdxvk_d3d9.so')):
            shutil.copyfile(source, engine/target)
            (engine/target).chmod(0o755)
        (engine/'DXVK-LICENSES').mkdir()
        for notice, relative in DXVK_LICENSES.items():
            shutil.copyfile(dxvk/relative, engine/'DXVK-LICENSES'/notice)
        for notice, source in LINUX_RENDERER_NOTICES.items():
            shutil.copyfile(source, engine/'DXVK-LICENSES'/notice)
    branch, step = LINUX_BRANCHES[platform]
    text = LINUX_HEADER.format(release=release['release'], build=release['build'], branch=branch, workshop=WORKSHOP, repository=PUBLIC_REPOSITORY)
    patches = '\n'.join('  - ' + patch for patch in record.get('patches', []))
    text += (LINUX_VULKAN.format(dxvk=record.get('dxvk', '?'), patches=patches) if renderer else LINUX_NO_VULKAN if record else '')
    text += LINUX_STEPS.format(branch_step=step, runtime=release['files']['runtime']['name'],
                               coacd_line=', and CoACD with\n     its OpenMP runtime' if 'coacd' in release['files'] else '',
                               renderer_line=('\n   - bin/linux64/libtogl_client.so and libdxvk_d3d9.so: the Vulkan renderer\n'
                                              '     (DXVK), and their notices in bin/linux64/DXVK-LICENSES') if renderer else '',
                               renderer_check='\n   Its first line also names the renderer: DXVK (Vulkan) or OpenGL.' if record else '')
    (folder/'INSTALL.txt').write_text(text, encoding='utf8', newline='\n')
    staged = sorted(f for f in folder.rglob('*') if f.is_file())
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for f in staged:
            # Keep the programs and libraries executable when unpacked.
            info = zipfile.ZipInfo.from_file(f, f.relative_to(folder).as_posix())
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(f, 'rb') as source:
                z.writestr(info, source.read(), compresslevel=6)
    return dict(name=name, folder=str(folder), archive=str(archive), files=len(staged), sha256=sha256(archive))

def stage(output, name, release, native_dir, renderer=None, dxvk=ROOT/'vendor/dxvk'):
    folder = output/name
    archive = output/(name + '.zip')
    if folder.exists():
        shutil.rmtree(folder)
    archive.unlink(missing_ok=True)
    game = folder/'GarrysMod'
    lua_bin = game/'garrysmod/lua/bin'
    lua_bin.mkdir(parents=True)
    for native in (entry['name'] for entry in release['files'].values()):
        shutil.copyfile(native_dir/native, lua_bin/native)
    shutil.copyfile(native_dir/'native-release.json', lua_bin/'mmdhl-vanilla-release.json')
    # The main game and srcds load their dependencies from the game root.
    # The x86-64 beta's executable is under bin/win64, the worker's in lua/bin.
    shutil.copyfile(native_dir/RUNTIME, game/RUNTIME)
    (game/'bin/win64').mkdir(parents=True)
    shutil.copyfile(native_dir/RUNTIME, game/'bin/win64'/RUNTIME)
    shaders = game/'garrysmod/shaders/fxc'
    shaders.mkdir(parents=True)
    for shader in sorted((ROOT/'addon/shaders/fxc').glob('mmdhl_*.vcs')):
        shutil.copyfile(shader, shaders/shader.name)
    record = release.get('renderer') or {}
    if renderer:
        shutil.copyfile(renderer, game/'bin/win64/d3d9.dll')
        (game/'bin/win64/DXVK-LICENSES').mkdir()
        for notice, relative in DXVK_LICENSES.items():
            shutil.copyfile(dxvk/relative, game/'bin/win64/DXVK-LICENSES'/notice)
    # Notices ride with the files they cover; the game loads nothing from them.
    notices = game/'bin/win64/LICENSES'
    notices.mkdir()
    if 'active' in release['files']:
        for notice in ('nldelirium-LICENSE.txt', 'nldelirium-NOTICE.txt'):
            shutil.copyfile(ROOT/'active'/notice, notices/notice)
    for notice, relative in PROJECT_NOTICES.items():
        shutil.copyfile(ROOT/relative, notices/notice)
    for notice in sorted((ROOT/'licenses').glob('*.txt')):
        shutil.copyfile(notice, notices/notice.name)
    text = HEADER.format(release=release['release'], build=release['build'], variant=', DXVK (Vulkan) renderer' if renderer else ', without the DXVK renderer',
                         workshop=WORKSHOP, repository=PUBLIC_REPOSITORY)
    patches = '\n'.join('  - ' + patch for patch in record.get('patches', []))
    text += (VULKAN.format(dxvk=record.get('dxvk', '?'), patches=patches) if renderer else NO_VULKAN if record else '')
    text += STEPS.format(runtime=RUNTIME, renderer_line='\n   - bin\\win64\\d3d9.dll: DXVK renderer' if renderer else '',
                         renderer_check='\n   Its first line also names the renderer: DXVK (Vulkan) or Direct3D 9.' if record else '',
                         dxvk_licenses=' and DXVK-LICENSES' if renderer else '')
    (folder/'INSTALL.txt').write_text(text, encoding='utf8', newline='\r\n')
    staged = sorted(f for f in folder.rglob('*') if f.is_file())
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for f in staged:
            z.write(f, f.relative_to(folder).as_posix())
    return dict(name=name, folder=str(folder), archive=str(archive), files=len(staged), sha256=sha256(archive))

def main():
    p = argparse.ArgumentParser()
    p.add_argument('--bin', type=pathlib.Path, default=ROOT/'build/bin/Release', help='Folder with the built native files and native-release.json')
    p.add_argument('--renderer', type=pathlib.Path, help='The patched DXVK d3d9.dll recorded in native-release.json; makes <name>-vulkan with it and <name>-opengl-remix without it. For Linux: the renderer build folder (build-dxvk-linux64); makes <name>-vulkan and <name>-opengl')
    p.add_argument('--dxvk-source', type=pathlib.Path, help='The DXVK checkout the renderer was built from (license files; default vendor/dxvk, for Linux vendor/dxvk-native)')
    p.add_argument('--output', type=pathlib.Path, default=ROOT/'dist')
    p.add_argument('--name', help='Folder and archive name (default Model-Hotloader-<release>-win64); --renderer adds -vulkan and -opengl-remix')
    args = p.parse_args()
    release = json.loads((args.bin/'native-release.json').read_text(encoding='utf8'))
    platform = release.get('platform', 'win64')
    if platform not in PLATFORM_FILES:
        raise ValueError(f'Unknown platform in native-release.json: {platform}')
    expected = dict(PLATFORM_FILES[platform])
    if 'active' in release['files']:
        expected['active'] = active_file(platform)
    if {key: f['name'] for key, f in release['files'].items()} != expected:
        raise ValueError('native-release.json must list exactly: ' + ', '.join(expected.values()))
    files = {entry['name']: entry for entry in release['files'].values()}
    if args.renderer and args.renderer.is_dir() != (platform != 'win64'):
        p.error('The Windows renderer is d3d9.dll; the Linux one is its build folder (build-dxvk-linux64)')
    dxvk_source = args.dxvk_source or ROOT/('vendor/dxvk' if platform == 'win64' else 'vendor/dxvk-native')
    if 'coacd' in release['files'] and platform != 'win64' and not openmp_files(args.bin):
        raise FileNotFoundError("CoACD's OpenMP runtime (libgomp*.so*) is missing beside lib_coacd.so; run scripts/bootstrap.py")
    for name, entry in files.items():
        path = args.bin/name
        if path.stat().st_size != entry['size'] or sha256(path) != entry['sha256']:
            raise ValueError(f'{name} does not match native-release.json; rebuild before packaging')
    renderer = args.renderer
    if args.renderer:
        record = release.get('renderer')
        if platform == 'win64':
            if not record or record.get('name') != 'd3d9.dll' or args.renderer.stat().st_size != record['size'] or sha256(args.renderer) != record['sha256']:
                raise ValueError('The renderer does not match native-release.json; run scripts/native_manifest.py --renderer first')
        else:
            renderer = linux_renderer_files(args.renderer)
            library = (record or {}).get('library') or {}
            if (not record or record.get('name') != 'libtogl_client.so' or renderer[0].stat().st_size != record['size'] or sha256(renderer[0]) != record['sha256']
                    or renderer[1].stat().st_size != library.get('size') or sha256(renderer[1]) != library.get('sha256')):
                raise ValueError('The renderer does not match native-release.json; run scripts/native_manifest.py --renderer first')
            if not all(source.is_file() for source in LINUX_RENDERER_NOTICES.values()):
                raise FileNotFoundError('The ToGL notice (licenses/linux/togl.txt) is missing')
        missing = [relative for relative in DXVK_LICENSES.values() if not (dxvk_source/relative).is_file()]
        if missing:
            raise FileNotFoundError('DXVK license files are missing (' + ', '.join(missing) + '); build the renderer with scripts/build-dxvk.ps1' + (' or scripts/build-dxvk-linux.sh' if platform != 'win64' else ''))
    name = args.name or f"Model-Hotloader-{release['release']}-{platform}"
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,109}', name):
        p.error('Invalid package name')
    if not any((ROOT/'licenses').glob('*.txt')) or not all((ROOT/relative).is_file() for relative in PROJECT_NOTICES.values()):
        raise FileNotFoundError('The license notices (LICENSE, THIRD_PARTY.md, licenses/) are missing')
    if platform != 'win64' and not all((ROOT/'licenses/linux'/notice).is_file() for notice in LINUX_NOTICES[platform]):
        raise FileNotFoundError('The Linux license notices (licenses/linux) are missing')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if platform != 'win64' and renderer:
        packages = [stage_linux(output, name + '-vulkan', release, args.bin, renderer, dxvk_source),
                    stage_linux(output, name + '-opengl', release, args.bin)]
    elif platform != 'win64':
        packages = [stage_linux(output, name, release, args.bin)]
    elif args.renderer:
        packages = [stage(output, name + '-vulkan', release, args.bin, args.renderer, dxvk_source),
                    stage(output, name + '-opengl-remix', release, args.bin)]
    else:
        packages = [stage(output, name, release, args.bin)]
    # The record to add to native_policy.lua's releases, verbatim, in the Actions job summary.
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a', encoding='utf8') as summary:
            where = ("under `releases` in `addon/lua/mmdhl/native_policy.lua` (set `url` to the GitHub release), or run scripts/update-native-policy.ps1"
                     if platform == 'win64' else f"in `addon/lua/mmdhl/native_policy.lua` as `releases[\"{release['release']}\"].platforms.{platform}` (set `url` to the GitHub release)")
            summary.write(f"### {name}\n\nPackages: {', '.join(item['name'] for item in packages)}. Add this record {where}:\n\n"
                          f"```json\n{json.dumps(release, indent=2)}\n```\n")
    print(json.dumps({'release': release['release'], 'build': release['build'], 'renderer': bool(args.renderer), 'packages': packages}, indent=2))

if __name__ == '__main__':
    main()
