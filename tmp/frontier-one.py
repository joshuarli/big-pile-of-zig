import importlib.util, sys, subprocess, pathlib, tempfile, time
spec = importlib.util.spec_from_file_location('zp', 'scripts/zxsh-parity.py')
zp = importlib.util.module_from_spec(spec); sys.modules['zp'] = zp; spec.loader.exec_module(zp)
path, tool = sys.argv[1], pathlib.Path(sys.argv[2]).resolve()
tree = zp.TargetTree.at(zp.load_pins()['target'])
wd = pathlib.Path(tempfile.mkdtemp(dir='.work/tmp')).resolve() / 'check'
zp.stage(wd, tree.native_files(path))
env = {'PATH': zp.SYSTEM_PATH, 'HOME': str(wd), 'TMPDIR': str(wd), 'LANG': 'C.UTF-8', 'LC_ALL': 'C.UTF-8'}
t = time.monotonic()
r = subprocess.run([str(tool), 'test', path], cwd=wd, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=1500)
out = r.stdout.decode('utf-8', 'replace').splitlines()
print('exit', r.returncode, 'seconds', round(time.monotonic() - t, 1))
for i, line in enumerate(out):
    if line.endswith('FAILED') or line.startswith('test result'):
        print('\n'.join(out[i:i + 8]))
