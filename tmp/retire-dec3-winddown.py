from pathlib import Path
import subprocess as sp
def run(*args):return sp.run(args,text=True,capture_output=True)
root=Path.cwd(); base='f1085d41'
blocks=run('git','worktree','list','--porcelain').stdout.split('\n\n')
for block in blocks:
 fields=dict(x.split(' ',1) for x in block.splitlines() if ' ' in x)
 if 'worktree' not in fields:continue
 p=Path(fields['worktree']);h=fields['HEAD']
 if p.parent!=root/'.work/wt' or p.name=='dec3-language-proof':continue
 if not p.name.startswith(('dec3-','standards-gate-')):continue
 st=run('git','-C',str(p),'status','--porcelain','--ignored=matching').stdout
 if any(not x.startswith('!!') for x in st.splitlines()):print('DIRTY',p,flush=True);continue
 refs=run('git','for-each-ref','--contains',h,'--format=%(refname)','refs/remotes/origin').stdout
 if not refs:print('NO REMOTE',p,flush=True);continue
 retired=run('worktree-retire',str(p),'--into',base,'--discard-ignored')
 if retired.returncode==0:print('retired',p.name,flush=True);continue
 if 'not integrated into' not in retired.stderr+retired.stdout:print('KEPT',p.name,retired.stderr[:220],flush=True);continue
 b=fields.get('branch','').removeprefix('refs/heads/')
 if not b or run('git','rev-parse','--verify','refs/remotes/origin/'+b).stdout.strip()!=h:print('NEEDS PARK REF',p,flush=True);continue
 removed=run('git','worktree','remove',str(p))
 print('parked' if removed.returncode==0 else 'KEPT',p.name,removed.stderr[:240],flush=True)
