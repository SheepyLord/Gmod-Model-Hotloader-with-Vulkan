"""Standalone Windows families, live RTX ownership, and the Workshop search paths."""
from copy import deepcopy
from pathlib import Path
import re
import shutil
import sys
import tempfile

from lupa import LuaRuntime
from lua_i18n import attach

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from compatibility_profiles import lua_policy
from native_manifest import PLATFORM_FILES, active_file
from stage_addon import stage

ADDON = ROOT / 'addon'
LUA = ADDON / 'lua'
policy = lua_policy(LUA / 'mmdhl/native_policy.lua')
legacy = policy['releases']['2.3.0']
# Use a fixture so these checks run before a new release is approved, too.
new = deepcopy(legacy)
new.update(release='9.0.0', build='cafebabecafe-20990101T010203Z')
new['files'] = {key: dict(name=name, size=1024 + i, sha256=str(i) * 64)
                for i, (key, name) in enumerate(dict(PLATFORM_FILES['win64'], active=active_file('win64')).items(), 1)}
policy['releases'][new['release']] = new
policy['approved'].append(new['release'])
policy['recommended'] = new['release']
assert {f['name'] for f in new['files'].values()}.isdisjoint({f['name'] for f in legacy['files'].values()})
lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute('unpack=table.unpack; mmdhl={}; util={}; function include() return {} end')
attach(lua)
lua.execute('L=mmdhl.L')
code = (LUA / 'mmdhl/installation.lua').read_text(encoding='utf8')
lua.execute(code[:code.index('local policy=include')])
data = lua.table_from(policy, recursive=True)


def installed(record):
    files = {'MOD/lua/bin/' + f['name']: f for f in record['files'].values()}
    rt = record['files']['runtime']
    files['BASE_PATH/bin/win64/' + rt['name']] = rt
    if record is new:
        files['BASE_PATH/' + rt['name']] = rt
    return files


def evaluate(disk, server=False, root=False, deployed=False):
    seen = []

    def lookup(path, scope, *_):
        key = scope + '/' + path
        seen.append(key)
        return (lua.table_from(disk[key]), None) if key in disk else (None, 'missing')

    env = lua.table_from(dict(server=server, windows=True, arch='x64', rootGame=root, rtxDeployed=deployed))
    s = lua.globals().mmdhl.EvaluateInstallation(data, lookup, env)
    return s, seen


for is_server in (False, True):
    role = 'server' if is_server else 'client'
    old, modern = installed(legacy), installed(new)
    for root_game in (True, False):
        for files in (modern, {**modern, **old}):
            for deployed in (False, True):
                status, probes = evaluate(files, is_server, root_game, deployed)
                assert status.moduleName == 'mmdhl_vanilla' and status.installed == new['release']
                assert len(status.issues) == 0 and status.update is None
                rt = new['files']['runtime']['name']
                assert status.files.runtime.relative == (rt if root_game else 'bin/win64/' + rt)
                assert not set(probes).intersection(old), 'the current installation must never borrow an RTX file'
    status, _ = evaluate(old, is_server)
    assert status.installed == '2.3.0' and status.moduleName == 'mmdhl' and status.update.recommended == new['release']
    status, probes = evaluate(old, is_server, deployed=True)
    assert status.moduleName == 'mmdhl_vanilla' and status.installed is None
    assert status.files[role].error == 'missing' and not set(probes).intersection(old)
    # A missing worker or runtime is a warning against this family even with a complete other copy.
    partial = {**old, **modern}
    del partial['BASE_PATH/' + new['files']['runtime']['name']]
    del partial['MOD/lua/bin/' + new['files']['runtime']['name']]
    status, _ = evaluate(partial, is_server, True, True)
    assert status.files.runtime.error == 'missing' and status.files.runtime.expected.name == new['files']['runtime']['name']
    assert status.features.core is True and status.issues[1].warning is True

scratch = ROOT / 'test-output'
scratch.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=scratch) as work:
    copy = Path(work)
    for name in ('lua', 'resource'):
        shutil.copytree(ADDON / name, copy / name)
    stage(copy)
    own = copy / 'lua/mmdhl_vanilla/mmdhl'
    assert (own / 'native_policy.lua').read_bytes() == (LUA / 'mmdhl/native_policy.lua').read_bytes()
    for f in (copy / 'lua').rglob('*.lua'):
        rel = f.relative_to(copy / 'lua')
        assert not (LUA / rel).exists(), 'a Lua path still shadows the RTX package: ' + str(rel)
        text = f.read_text(encoding='utf8')
        assert not re.search(r"""(?:include|AddCSLuaFile)\(\s*['"]mmdhl/""", text), rel
        for path in re.findall(r"""(?:include|AddCSLuaFile)\(\s*['"](mmdhl_vanilla/[^'"]+\.lua)['"]\)""", text):
            assert (copy / 'lua' / path).is_file(), path
    for lang in (copy / 'resource/localization').iterdir():
        assert (lang / 'mmdhl_vanilla.properties').exists() and not (lang / 'mmdhl.properties').exists()
    entry = (copy / 'lua/autorun/mmdhl_vanilla.lua').read_text(encoding='utf8')
    # The entry point makes this decision before any includes, sends, registrations or native calls.
    for server in (True, False):
        for active in (True, False, None):
            realm = LuaRuntime()
            realm.globals().SERVER = server
            realm.globals().CLIENT = not server
            if active is not None:
                realm.globals().state = active
                realm.execute('function NativeLoaderRTXStart() return state end')
            realm.execute('''local original={owner="RTX"}
if state then mmdhl=original end
count=0
function AddCSLuaFile() count=count+1 end
function include(path)
 assert(path:find("mmdhl_vanilla/",1,true)==1,path)
 count=count+1
 if path:find("installation.lua",1,true) then mmdhl.CheckInstallation=function() return false end end
end
function untouched() return original==mmdhl and not mmdhl.Standalone and count==0 end''')
            realm.execute(re.sub(r'\bcontinue\b', 'break', entry))
            if active:
                assert realm.globals().untouched()
            else:
                before = realm.globals().count
                assert before > 0 and realm.globals().mmdhl.Standalone
                realm.execute(re.sub(r'\bcontinue\b', 'break', entry))
                assert realm.globals().count == before
print('PASS: active RTX owns both realms, inactive RTX and clean starts use isolated paths, legacy installs keep working')
