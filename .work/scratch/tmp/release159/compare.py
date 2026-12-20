import sys,runpy,ctypes,json
from pathlib import Path
g=runpy.run_path("scripts/zxsh-fleet.py")
base=Path(__file__).resolve().parent
source=base/'source'
if len(sys.argv)>1:
 for name,key in [('stuff','STUFF'),('buildlib','BUILDLIB')]:
  g['stage'](Path.home()/'repos/laputa-systems'/name,g[key],source/name)
 sys.exit()
assert ctypes.CDLL(None).prctl(36,1,0,0,0)==0
rust=base.parent/'rust-dist-6aa5a740'
receipt=json.loads(Path('.work/tmp/zxsh-parity/receipts/20261220T150903Z-selection-3910451.json').read_bytes())
ref=g['production_tool'](rust/'target/x86_64-unknown-linux-musl/dist/xsh',json.loads((rust/'production.json').read_bytes()),receipt)
zx=base/'bin/zxsh'
assert g['digest'](zx)=='4b3f61dcb3019008969ba48d5832ab02551567ab485f6a3c8a17860d096ebdd4'
tools={'reference':ref,'candidate':dict(path=str(zx),sha256=g['digest'](zx),revision='9a0a858d627011bbd96df8a595be11d6c3b16256')}
run=base/'samples'
run.mkdir()
with (run/'samples.jsonl').open('x') as out:
 for case in (*g['WARM_CASES'],*g['CHECKS']):
  for i in range(6):
   for j in ([-2,-1,0] if case in g['WARM_CASES'] else [0]):
    pair=[]
    for role in list(tools)[::1 if (i+j)%2==0 else -1]:
     row=g['sample'](case,source,tools[role],run/f'{case}-{i}-{role}',j)
     print(json.dumps(dict(case=case,role=role,iteration=i,pair=j,**row)),file=out,flush=True)
     pair.append(g['comparable'](case,row))
     if case in g['WARM_CASES'] and role=='reference': g['check_cache'](row,j)
    if pair[0]!=pair[1]: raise ValueError((case,i,j,pair))
  print(case,'matched',flush=True)
