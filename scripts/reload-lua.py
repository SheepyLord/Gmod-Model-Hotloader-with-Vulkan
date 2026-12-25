"""Reload addon Lua in an owned test game; native/shader changes require restart."""
import hashlib,shutil,subprocess,tempfile
from stage_addon import stage
from gamectl import ROOT,read,atomic,execute
session=read(ROOT/'validation/session.json')
if not session:raise SystemExit('Start an owned test game first.')
# Single player can pause server Think while the owned window is unfocused.
subprocess.run(['powershell','-NoProfile','-File',str(ROOT/'scripts/game-focus.ps1')],check=True)
from pathlib import Path
game=Path(session['gameRoot'])/'garrysmod'
staged={str(Path(e['target'])):e for e in session.get('staged',[])}
# Use exactly the same private includes as the Workshop. Never copy into
# the RTX-managed add-on when it is also installed.
with tempfile.TemporaryDirectory(dir=ROOT/'validation') as folder:
 tree=Path(folder)
 shutil.copytree(ROOT/'addon/lua',tree/'lua')
 stage(tree)
 for source in (tree/'lua').rglob('*.lua'):
  relative=source.relative_to(tree);target=game/'addons/mmd_hotloader_vanilla'/relative
  target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,target)
  base=game/relative
  if str(base) in staged:
   shutil.copy2(source,base);staged[str(base)]['sha256']=hashlib.sha256(base.read_bytes()).hexdigest().upper()
atomic(ROOT/'validation/session.json',session)
for realm in ('server','client'):
 result=execute(realm,"""if not (mmdhl and mmdhl.Standalone) then error('A standalone session is required') end
 mmdhl.Standalone=nil
 include('autorun/mmdhl_vanilla.lua')
 local old=ENT local stored=scripted_ents.GetStored('mmdhl_ragdoll')
 if stored then
  ENT=stored.t
  for _,e in ipairs(ents.FindByClass('mmdhl_ragdoll')) do
   for k,v in pairs(ENT) do if isfunction(v) then e[k]=v end end
   e.MMDInfo=nil e.FingerIndex=nil
  end
 end
 ENT=old return true""")
 if not result['ok']:raise RuntimeError(result)
print('Lua reloaded; native instances preserved.')
