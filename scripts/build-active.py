"""Build the separate GPL-3.0-only active ragdoll module. See active/README.md."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
PIN = json.loads((ROOT / 'active/engine.json').read_text(encoding='utf8'))
WINDOWS = sys.platform == 'win32'


def read(p):
    return p.read_text(encoding='utf8')


def write(p, text):
    p.write_text(text, encoding='utf8', newline='\n')


def git(tree, *args):
    return subprocess.check_output(['git', '-c', 'safe.directory=' + tree.as_posix(), '-C', tree, *args], text=True).strip()


def checkout():
    tree = ROOT / 'vendor/active-engine'
    tree.mkdir(exist_ok=True, parents=True)
    if not (tree / '.git').is_dir():
        git(tree, 'init', '-q')
    commit = PIN['commit']
    if subprocess.run(['git', '-c', 'safe.directory=' + tree.as_posix(), '-C', tree, 'cat-file', '-e', commit + '^{commit}'], stderr=subprocess.DEVNULL).returncode:
        git(tree, 'fetch', '--no-tags', '--depth=1', PIN['repository'], commit)
    if git(tree, 'rev-parse', commit + '^{commit}') != commit:
        raise RuntimeError('Unexpected engine revision')
    return tree


def edit(tree, entry):
    path = tree / entry['file']
    text = read(path)
    if text.count(entry['from']) != entry.get('count', 1):
        raise RuntimeError('Engine context changed in ' + entry['file'])
    write(path, text.replace(entry['from'], entry['to']))


def prepare(work):
    tree = checkout()
    engine = work / 'upstream'
    # Export only the pinned source paths. Neither a dirty checkout nor changes
    # left behind by a prior build are allowed to supply engine files.
    if engine.exists():
        shutil.rmtree(engine)
    engine.mkdir()
    archive = subprocess.check_output(['git', '-c', 'safe.directory=' + tree.as_posix(), '-C', tree, 'archive', PIN['commit'], 'Cargo.toml', *PIN['paths']])
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        tar.extractall(engine, filter='data')
    if read(engine / 'LICENSE') != read(ROOT / 'active/nldelirium-LICENSE.txt'):
        raise RuntimeError('The license differs from the pinned engine')
    toml = engine / 'Cargo.toml'
    package = re.search(r'(?ms)^\[workspace\.package\]\n.*?(?=^\[|\Z)', read(toml))[0].strip()
    members = [p for p in PIN['paths'] if re.fullmatch('crates/[^/]+', p)]
    write(toml, f'[workspace]\nmembers = {json.dumps(members)}\nresolver = "3"\n\n{package}\n')

    zero = PIN['zero']
    edit(engine, {'file': zero['file'], 'from': zero['before'], 'to': zero['insert'] + zero['before']})
    for change in PIN['edits']:
        edit(engine, change)
    unwind = PIN['unwind']
    changed = 0
    for path in (engine / unwind['folder']).glob('*.rs'):
        text = read(path)
        if unwind['from'] in text:
            changed += text.count(unwind['from'])
            write(path, text.replace(unwind['from'], unwind['to']))
    if changed < unwind['least']:
        raise RuntimeError('Too few unwind-safe entry points')
    edit(engine, PIN['relay'])

    getup = PIN['getup']
    room = read(engine / getup['file'])

    def section(key):
        start = getup[key + '_from']
        if room.count(start) != 1:
            raise RuntimeError('Ambiguous get-up motion section ' + key)
        at = room.index(start)
        return room[at:room.index('\n' + getup[key + '_to'], at)]

    methods = []
    for name in getup['methods']:
        method, = re.findall(r'(?ms)^    pub fn ' + re.escape(name) + r'\(&self.*?^    }\n', room)
        methods.append(method)
    write(engine / getup['out'], '// GPL-3.0-only. Stand-in get-up clips from the pinned engine.\n'
          + section('clips') + '\n\nfn own_keys() -> (Vec<Key>, Vec<Key>) {\n'
          + section('keys') + '\n    (front.to_vec(), back.to_vec())\n}\n\nimpl Clips {\n'
          + '\n'.join(methods) + '}\n')

    crate = work / 'module'
    for sub in ('src', 'tests'):
        folder = crate / sub
        if folder.exists():
            shutil.rmtree(folder)
        shutil.copytree(ROOT / 'active' / sub, folder)
    for name in ('Cargo.toml', 'Cargo.lock'):
        shutil.copyfile(ROOT / 'active' / name, crate / name)
    return crate


def linux_rust():
    """Use the small pinned toolchain in the manylinux container, without rustup."""
    prefix = ROOT / 'vendor' / ('rust-' + PIN['toolchain'])
    for name in ('rustc', 'rust-std', 'cargo'):
        spec = PIN['linux'][name]
        marker = prefix / (name + '.sha256')
        if marker.is_file() and read(marker) == spec['sha256']:
            continue
        with urllib.request.urlopen(spec['url'], timeout=300) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != spec['sha256']:
            raise RuntimeError('Unexpected Rust archive for ' + name)
        with tempfile.TemporaryDirectory(dir=ROOT / 'vendor') as temp:
            with tarfile.open(fileobj=io.BytesIO(data), mode='r:xz') as archive:
                archive.extractall(temp, filter='data')
            folder, = Path(temp).iterdir()
            subprocess.run(['bash', 'install.sh', '--disable-ldconfig', '--prefix=' + str(prefix)], cwd=folder, check=True)
        write(marker, spec['sha256'])
    return prefix / 'bin'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bin', type=Path, required=True)
    parser.add_argument('--test', action='store_true')
    parser.add_argument('--jobs', type=int, default=min(6, os.cpu_count() or 2))
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error('--jobs must be positive')
    work = ROOT / ('build' if WINDOWS else 'build-linux64') / 'active'
    work.mkdir(exist_ok=True, parents=True)
    crate = prepare(work)
    env = dict(os.environ, CARGO_TARGET_DIR=str(work / 'target'))
    if not WINDOWS:
        env['PATH'] = str(linux_rust()) + os.pathsep + env['PATH']
    version = subprocess.check_output(['rustc', '--version'], env=env, text=True)
    if version.split()[1] != PIN['toolchain']:
        raise RuntimeError('Use Rust ' + PIN['toolchain'] + ' for this release, found ' + version)
    flags = ['--remap-path-prefix=' + str(work) + '=.',
             '--remap-path-prefix=' + str(Path.home()) + '=home']
    if WINDOWS:
        flags.append('-Ctarget-feature=+crt-static')
    else:
        # Worker threads outlive a Lua state. Keep their code resident.
        flags.extend(['-Clink-arg=-Wl,-z,nodelete', '-Cstrip=debuginfo'])
    env['CARGO_ENCODED_RUSTFLAGS'] = '\x1f'.join(flags)
    for action in (['build', 'test'] if args.test else ['build']):
        subprocess.run(['cargo', action, '--release', '--locked', '-j', str(args.jobs)], check=True, cwd=crate, env=env)
    binary = work / 'target/release' / ('nldelirium.dll' if WINDOWS else 'libnldelirium.so')
    if WINDOWS:
        listing = subprocess.check_output(['dumpbin', '/nologo', '/exports', '/dependents', binary], text=True, errors='replace')
        if re.search(r'(?im)^\s*(vcruntime|msvcp|ucrtbase)', listing):
            raise RuntimeError('Unexpected dependency on a Windows runtime DLL')
    else:
        listing = subprocess.check_output(['readelf', '-dWs', binary], text=True)
        if 'NODELETE' not in listing:
            raise RuntimeError('Linux must keep the solver loaded')
    for symbol in ('gmod13_open', 'gmod13_close'):
        if not re.search(r'\b' + symbol + r'\b', listing):
            raise RuntimeError('Missing export ' + symbol)
    target = args.bin / ('gmsv_mmdhl_active_' + ('win64' if WINDOWS else 'linux64') + '.dll')
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(binary, target)
    print(target.name, hashlib.sha256(target.read_bytes()).hexdigest())


if __name__ == '__main__':
    main()
