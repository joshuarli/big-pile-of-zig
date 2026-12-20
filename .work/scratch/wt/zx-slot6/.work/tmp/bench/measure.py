from pathlib import Path
import sys, os, time, subprocess, re, resource
root=Path.cwd()
common=root/'.work/tmp/bench'
roots=[root, root.parent/'zx-repomod-gate6']
mode,order,run=sys.argv[1:4]
filter=sys.argv[4] if len(sys.argv)>4 else 'a list fallback fixes'
tasks=[]
for slot,r in enumerate((roots if order=='AB' else reversed(roots)),1):
    cache=common/mode/f'slot-{slot}'
    temp=common/r.name/'tmp'
    temp.mkdir(parents=True,exist_ok=True)
    env=dict(os.environ,ZIG_GLOBAL_CACHE_DIR=str(common/r.name/'global'),TMPDIR=str(temp))
    if mode=='base':
        cmd=['./zig','build','--build-file','apps/zxsh/build.zig','-Dtarget=x86_64-linux-musl','-Dnative-tests=true','-j1','--summary','all','test-focused','-Dtest-filter='+filter,'--cache-dir',cache/'local','--prefix',r/'apps/zxsh/zig-out']
    else:
        cmd=[sys.executable,'-I','-c','import runpy,sys,pathlib,time; print("START",time.time(),flush=True); runpy.run_path(sys.argv[1])["build"](pathlib.Path.cwd(),pathlib.Path(sys.argv[2]),sys.argv[3])',root/'scripts/zxsh-build-cache.py',cache,filter]
    cmd=['flock',root.parent.parent/'tmp'/f'build-slot-{slot}',*cmd]
    log=common/f'{mode}-{run}-{order}-{slot}.log'
    tasks.append((cmd,r,env,log))
start=time.monotonic()
children=[]
for cmd,r,env,log in tasks:
    with log.open('w') as out:
        children.append(subprocess.Popen(cmd,cwd=r,env=env,stdout=out,stderr=out))
statuses=[p.wait() for p in children]
elapsed=time.monotonic()-start
usage=resource.getrusage(resource.RUSAGE_CHILDREN)
print(mode,order,run,'seconds',round(elapsed,2),'CPU',round(usage.ru_utime+usage.ru_stime,2),'maxrss',usage.ru_maxrss,'status',statuses)
for cmd,r,env,log in tasks:
    print(r.name,log.name,log.stat().st_mtime)
    text=log.read_text()
    print('\n'.join(line[:160] for line in text.splitlines() if re.search('Build Summary|run test|compile (exe|lib|test)|translate-c|error:',line) and 'reused' not in line)[:1100])
if any(statuses): sys.exit(1)
for *_,log in tasks:
    if 'run test 2 pass (2 total)' not in log.read_text(): sys.exit(f'No fresh test result in {log}')
