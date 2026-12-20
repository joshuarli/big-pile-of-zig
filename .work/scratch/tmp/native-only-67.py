from pathlib import Path
from importlib.util import module_from_spec, spec_from_file_location
from collections import Counter
import sys
spec = spec_from_file_location('parity', Path('scripts/zxsh-parity.py').resolve())
p = module_from_spec(spec)
sys.modules[spec.name] = p
spec.loader.exec_module(p)
scope = p.NativeScope(p.APP / 'compat', p.LINUX, '065c8f9889fd66af89a88f73cb46bd0fcc00a312')
scope.require_host()
expected = p.recorded_outcomes(scope.load_inventory())
baseline = set(scope.path('progress','passing.txt').read_text().splitlines())
tree = p.TargetTree.at(scope.revision)
root = Path('.work/tmp/n67').resolve()
root.mkdir()
p.check_native_socket_path(root)
tools = p.native_tools(Path('.work/tmp/zxsh-build-current/bin/zxsht').resolve(), root / 'tools')
for name, binary in tools.items():
    if name != 'xsh-test-helper':
        p.require_musl(binary)
    print(name, p.digest(binary))
focus = {'core/tests/test-gnu-rm.xsh','dev/tests/test-lifecycle.xsh'}
focus.update('tests/xsh/'+name+'.xsh' for name in 'assertions display-strings lexical-blocks record-constructors run-accept-cross-feature statement-value-contracts tooling-lint try-capture'.split())
counts = Counter()
p.print_fixture_tools(p.fixture_tools())
print('Candidate-only recorded outcomes. No live reference or nested comparison.')
for i,path in enumerate(sorted(expected,key=lambda f:(f not in focus,f))):
    files = tree.native_files(path)
    base = p.native_file_dir(root,path,path.replace('/','__'))
    case = p.Case('native/'+path,'xsh:'+path,[])
    extra = p.linked_fixture_tools(p.fixture_tools_needed(files,p.fixture_tools()),p.fixture_tools())
    events = base/'events.jsonl'
    obs = p.observe_tool(tools['xsht'], ['test','--keep-temp','--stop-on-unsupported','--events-jsonl',str(events),path],case,files,base/'work',p.NATIVE_TIMEOUT,tools={**tools,**extra})
    got = p.finished_cases(events)
    try:
        captures = p.completed_captures(base/'work'/'tmp',list(got.values())) if got else []
        refused = p.captured_preparation_refusals(captures or [])
    except (ValueError, OSError) as error:
        print('CAPTURE ERROR',path,error)
        captures, refused = None, set()
    if obs.problems or captures is None:
        print('PROBLEMS',path,obs.problems)
    for key,want in expected[path].items():
        actual = got.get(key,{}).get('outcome','absent')
        verdict = p.native_case_verdict(want,got.get(key),refused)
        counts[verdict] += 1
        if key in baseline:
            if verdict not in ('passed','skipped'):
                print('LOST',key,want,actual,verdict)
            elif path in focus:
                print('FOCUS',key,want,actual)
    print(i+1,path,counts)
