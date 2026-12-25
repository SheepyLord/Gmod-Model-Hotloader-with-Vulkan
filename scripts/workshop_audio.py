"""Build the private Steam upload from a verified public addon.gma.

Run scripts/workshop_audio.py --archives <folder> --game-root <GarrysMod>.
The private input and output are never copied to addon/ or the tracked GMA.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PINS = json.loads((ROOT / 'scripts/workshop-audio.json').read_text(encoding='utf8'))
spec = importlib.util.spec_from_file_location('publisher', ROOT / 'scripts/publish-native-release.py')
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)


def recordings(archives):
    """Read only the approved character sounds. Skip the water and glass systems."""
    files = {}
    for name, record in PINS.items():
        path = archives / (name + '.gma')
        with path.open('rb') as f:
            if hashlib.file_digest(f, 'sha256').hexdigest() != record['sha256']:
                raise ValueError('Wrong sound archive: ' + name)
        clips = publisher.parse_gma(path)['files']
        if len(clips) != record['count']:
            raise ValueError('Wrong sound count: ' + name)
        for original, data in clips.items():
            if not re.fullmatch(r'sound/nlsounds/[a-z0-9_/]+\.wav', original) or data[:4] != b'RIFF' or data[8:12] != b'WAVE':
                raise ValueError('Unexpected clip ' + original)
            if name == 'things' and not original.startswith(('sound/nlsounds/t/body/', 'sound/nlsounds/t/step/',
                                                            'sound/nlsounds/t/water/body_', 'sound/nlsounds/t/water/fallback_')):
                continue
            target = original.replace('sound/nlsounds/', 'sound/mmdhl_vanilla/')
            if target in files:
                raise ValueError('Duplicate sound ' + original)
            files[target] = data
    return files


def build(base, archives, game, destination):
    addon = publisher.parse_gma(base)
    files = addon['files']
    if 'lua/autorun/mmdhl_vanilla.lua' not in files or any(p.startswith('sound/') for p in files):
        raise ValueError('Expected the public, silent standalone GMA')
    audio = recordings(archives)
    files.update(audio)
    files['data_static/mmdhl/recordings.txt'] = (ROOT / 'licenses/WORKSHOP-SOUNDS.md').read_bytes()
    destination.mkdir(exist_ok=True, parents=True)
    output = destination / 'model-hotloader-workshop.gma'
    with tempfile.TemporaryDirectory(dir=destination) as work:
        tree = Path(work) / 'addon'
        tree.mkdir()
        shutil.copyfile(ROOT / 'addon/addon.json', tree / 'addon.json')
        for name, data in files.items():
            member = PurePosixPath(name)
            if member.is_absolute() or '..' in member.parts or ':' in name or '\\' in name:
                raise ValueError('Unexpected addon path ' + name)
            path = tree / member
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_bytes(data)
        gma = Path(work) / 'workshop.gma'
        result = subprocess.run([publisher.game_tool(game, 'gmad.exe'), 'create', '-folder', tree, '-out', gma],
                                capture_output=True, text=True, errors='replace')
        if result.returncode or not gma.exists():
            raise RuntimeError((result.stdout + result.stderr)[-1500:])
        verified = publisher.parse_gma(gma)
        if verified['header'] != addon['header'] or verified['files'] != files:
            missing = set(files).difference(verified['files'])
            raise ValueError(f'Workshop header or content changed, {len(missing)} missing: {sorted(missing)[:4]}')
        gma.replace(output)
    print(f'{output.name}: {len(files)} entries, {len(audio)} recordings, {hashlib.sha256(output.read_bytes()).hexdigest()}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archives', type=Path, required=True)
    parser.add_argument('--game-root', type=Path, required=True)
    parser.add_argument('--base', type=Path, default=ROOT / 'addon.gma')
    args = parser.parse_args()
    build(args.base, args.archives, args.game_root, ROOT / 'build/workshop')
