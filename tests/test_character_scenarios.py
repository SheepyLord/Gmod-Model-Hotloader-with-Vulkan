"""Run the imported character and Workshop regression scenarios in fresh LuaJIT states.

    python tests/test_character_scenarios.py [harness ...]
"""
from pathlib import Path
import re
import sys

from lupa.luajit21 import LuaRuntime, LuaError

HERE = Path(__file__).resolve().parent
SCENARIOS = HERE / 'scenarios'
LUA = HERE.parent / 'addon/lua/mmdhl'


def run(name, case, seed):
    lua = LuaRuntime(unpack_returned_tuples=True, encoding=None)
    arguments = [case, LUA.as_posix()]
    if name == 'life':
        arguments.append((SCENARIOS / 'life_stub.lua').as_posix())
    if name == 'workshop_install':
        arguments.reverse()
    if name == 'pictures':
        arguments = [(LUA / 'pictures.lua').as_posix(), case, (LUA / 'ui.lua').as_posix(), str(seed)]
    file = SCENARIOS / (name + '.lua')
    captured = []
    lua.globals()[b'arg'] = lua.table_from([v.encode() for v in arguments])
    lua.globals()[b'arg'][0] = file.as_posix().encode()
    lua.globals()[b'writeLine'] = lambda *parts: captured.append(b' '.join(parts))
    lua.execute(b"""function print(...) local a={...} for i=1,#a do a[i]=tostring(a[i]) end writeLine(unpack(a)) end
io.write=print""")
    lua.execute(file.read_bytes(), name=('@' + file.as_posix()).encode())
    assert any(b'PASS ' + case.encode() in line for line in captured), captured[-2:]


def main():
    failed = []
    count = 0
    names = sys.argv[1:] or [p.stem for p in sorted(SCENARIOS.glob('*.lua')) if not p.stem.endswith('_stub')]
    pattern = r"""(?:function (?:scenarios|S)\.(\w+)\(|scenario\s*==\s*['"]([a-zA-Z0-9_]+)['"])"""
    for name in names:
        text = (SCENARIOS / (name + '.lua')).read_text(encoding='utf8')
        cases = sorted({a or b for a, b in re.findall(pattern, text)})
        assert cases, name
        for case in cases:
            for seed in range(1, 9 if name == 'pictures' and case == 'random' else 2):
                count += 1
                try:
                    run(name, case, seed)
                except (LuaError, AssertionError) as exc:
                    print(f'FAIL {name}/{case} (seed {seed}): {exc}', flush=True)
                    failed.append(name + '/' + case)
        print(name, len(cases), 'scenarios', flush=True)
    print(count - len(failed), 'of', count, 'scenarios passed')
    if failed:
        raise SystemExit(', '.join(failed))


if __name__ == '__main__':
    main()
