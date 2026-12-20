import runpy, cProfile, pstats, hashlib
module = runpy.run_path('scripts/zxsh-parity.py')
target = module['load_pins']()['target']
tree = module['TargetTree'].at(target)
paths = module['native_paths'](module['NativeScope'](module['APP'] / 'compat',module['LINUX'],target).load_inventory())
digest = hashlib.sha256()
sizes = 0
with cProfile.Profile() as profile:
    for path in paths:
        files = tree.native_files(path)
        sizes+=len(files)
        digest.update(repr((path,tuple(files))).encode())
print(len(paths),sizes,digest.hexdigest())
pstats.Stats(profile).strip_dirs().sort_stats('time').print_stats(12)
tree.readers.close()
