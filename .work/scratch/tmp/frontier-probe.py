import importlib.util, time, sys, subprocess, os
from pathlib import Path
r=Path.cwd()
s=importlib.util.spec_from_file_location("parity",r/"scripts/zxsh-parity.py")
p=importlib.util.module_from_spec(s)
s.loader.exec_module(p)
tree=p.TargetTree.at('065c8f9889fd66af89a88f73cb46bd0fcc00a312')
d=r/'.work/tmp'/('ft-'+sys.argv[1])
b=r/'.work/tmp/zxsh-build-current/bin'
start=time.monotonic()
if sys.argv[1]=='nested':
 print(p.gaps(b/'zxsht',tree,'tests/xsh/nested-machine-bounds.xsh',d))
else:
 path='core/tests/test-gnu-sort.xsh'
 p.stage(d,tree.native_files(path))
 for n in ['xsh','xsht']:
  (d/n).symlink_to(b/('z'+n))
 env=dict(PATH=f'{d}:{p.SYSTEM_PATH}',HOME=str(d),TMPDIR=str(d),LANG='C.UTF-8',LC_ALL='C.UTF-8')
 subprocess.run([b/'zxsht','test','--exact-id',path+'::test_gnu_sort_sort_buffer_size_log'],env=env,cwd=d,timeout=360)
print(time.monotonic()-start)
