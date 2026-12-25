"""Give the Workshop and loose development editions a private Lua search path.

The RTX package uses lua/autorun/mmdhl.lua and lua/mmdhl/. GMod resolves
identical archive paths before running any Lua, so a guard at that shared path
cannot select the correct files. The authoring paths stay stable for ports.
"""
from pathlib import Path
import argparse
import re
import shutil


def stage(tree):
    tree = Path(tree)
    lua = tree / 'lua'
    private = lua / 'mmdhl_vanilla'
    if not (lua / 'autorun/mmdhl.lua').is_file() or private.exists():
        raise ValueError('Expected a fresh copy of the Model Hotloader addon')
    private.mkdir()
    for name in ('mmdhl', 'entities', 'weapons'):
        (lua / name).rename(private / name)
    (lua / 'autorun/mmdhl.lua').rename(lua / 'autorun/mmdhl_vanilla.lua')
    for path in (tree / 'resource/localization').glob('*/mmdhl.properties'):
        path.rename(path.with_name('mmdhl_vanilla.properties'))
    for path in lua.rglob('*.lua'):
        # Keep the native policy record byte-for-byte. Only literal Lua search
        # paths change. Model IDs, save paths, material names and net IDs do not.
        data = path.read_bytes()
        text = re.sub(rb"""(\b(?:include|AddCSLuaFile)\(\s*['"])mmdhl/""", rb'\1mmdhl_vanilla/mmdhl/', data)
        if path.name == 'i18n.lua':
            text = text.replace(b'/mmdhl.properties', b'/mmdhl_vanilla.properties')
        if path.parent.name == 'autorun':
            text += b"\ninclude('mmdhl_vanilla/mmdhl/standalone.lua')\n"
        if text != data:
            path.write_bytes(text)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path, help='New folder under garrysmod/addons')
    args = parser.parse_args()
    shutil.copytree(Path(__file__).resolve().parents[1] / 'addon', args.destination)
    stage(args.destination)
