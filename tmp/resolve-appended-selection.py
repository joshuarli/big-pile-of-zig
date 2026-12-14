from pathlib import Path
import subprocess
p=Path('apps/zxsh/parity/selection.tsv')
base,ours,theirs=[subprocess.check_output(['git','show',f':{i}:{p}'],text=True).splitlines() for i in (1,2,3)]
assert set(base)<=set(theirs)
s=ours+[x for x in theirs if x not in set(ours) and x not in set(base)]
ids=[x.split('\t')[0] for x in s if x and not x.startswith('#')]
assert len(ids)==len(set(ids))
p.write_text('\n'.join(s)+'\n')
