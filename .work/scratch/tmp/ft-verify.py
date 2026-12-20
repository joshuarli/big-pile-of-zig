import importlib.util, sys, time
from pathlib import Path
root=Path.cwd()
spec=importlib.util.spec_from_file_location('parity',root/'scripts/zxsh-parity.py')
parity=importlib.util.module_from_spec(spec)
spec.loader.exec_module(parity)
tool=root/'.work/wt/closure-sort/.work/tmp/zxsh-build/bin/zxsht'
tree=parity.TargetTree.at('065c8f9889fd66af89a88f73cb46bd0fcc00a312')
path='core/tests/test-gnu-sort.xsh'
started=time.monotonic()
result=parity.gaps(tool,tree,path,root/'.work/tmp/ft-sort-ok')
print(path,result,time.monotonic()-started)
sys.exit(result!=([],[],True))
