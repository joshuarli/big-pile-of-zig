"""kill.py OUT REPS JOBS [-f FILTER] BUILD...: when is a command killed whose own cleanup takes time while a hook runs?
Each child says in the FIFO `events` when it starts, is told to stop and has cleaned up. The runner sends the signal when it has heard of all."""
import os,sys,select,signal,subprocess,tempfile,time,collections,concurrent.futures as cf,pathlib,json,re
EFF="[process, error, io, time, fs]"
def trap(ms): return "trap 'trap \"\" TERM INT; echo \"$1 told\" >events; sleep %.2f; echo \"$1 cleaned\" >events; exit 1' TERM INT; "%(ms/1000)
LOOP='echo "$1 starts" >events; while :; do sleep 0.2; done'
CHILD={"c0":trap(0)+LOOP,"c250":trap(250)+LOOP,"c500":trap(500)+LOOP,"c3000":trap(3000)+LOOP,
 "count":"trap 'echo \"$1 told\" >events' TERM INT; "+LOOP}
NOTE='proc note(line: Str) [fs, error] { p"events".write(line + "\\n")? }\nproc gone(n: Str) [fs] -> Bool { p"cleaned.{n}".exists() ?? false }\n'
WORK={ # code, children
 "run":('run ./c a',"a"),"text":('let t = run.text ./c a ?',"a"),"status":('let t = run.status ./c a',"a"),
 "stream":('for l in run.stream --text ./c a { note(l) }',"a"),
 "pipe":('run ./c a | run ./c b',"ab"),"spawn":('let s = spawn run ./c a ?; run ./c b',"ab"),"spawnsleep":('let s = spawn run ./c a ?; time.sleep(5s)',"a"),
 "wait":('let s = spawn run ./c a ?; let r = wait s',"a"),
 "map2":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| run ./c $n; n } |> collect()',"ab"),
 "map1":('let l = ["a"] |> par-map(jobs: 1) { |n| run ./c $n; n } |> collect()',"a"),
 "proc":('proc f() %s { run ./c a; note("never") }\nf()'%EFF,"a"),
 "within":('let w = within 20s { run ./c a; note("never") }',"a"),
 "limit":('let w = within 700ms { run ./c a; note("never") }',"a"),
 "defer":('proc f() %s { defer { note("fd") }; run ./c a; note("never") }\nlet t = try { f() }'%EFF,"a"),
}
HOOK={"none":None,"short":("",'note("hook")'),
 "h300":("",'note("hook"); time.sleep(300ms); note("hook ends")'),
 "h800":("",'note("hook"); time.sleep(800ms); note("hook ends")'),
 "cmd300":("",'note("hook"); run sleep 0.3; note("hook ends")'),
 "exit300":("",'note("hook"); time.sleep(300ms); note("hook ends"); exit 5'),
 "fail300":("",'note("hook"); time.sleep(300ms); note("hook ends"); let x = p"/nope/x".read_text()?'),
 "pc0":("--pre-cancel=0ms ",'note("hook"); time.sleep(300ms); note("hook ends")'),
 "pc5s":("--pre-cancel=5s ",'note("hook"); time.sleep(300ms); note("hook ends")'),
 "again":("",'note("hook"); time.sleep(800ms); note("hook ends")'),
 "againcmd":("",'note("hook"); run sleep 0.8; note("hook ends")'),
 "againlate":("",'note("hook"); time.sleep(300ms); note("hook ends")')}
def script(w,h):
    code,_=WORK[w]; hk=HOOK[h]; pre=''
    if hk: pre=f'on TERM {hk[0]}{EFF} {{ {hk[1]} }}\n'
    return NOTE.split('proc gone')[0]+pre+'errdefer { note("errdefer") }\ndefer { note("defer") }\n'+code+'\nnote("after")\n'
def run(tool,w,c,h):
    kids=WORK[w][1]
    with tempfile.TemporaryDirectory(prefix='kl') as d:
        os.mkfifo(d+'/events'); open(d+'/c','w').write('#!/bin/sh\n'+CHILD[c]+'\n'); os.chmod(d+'/c',0o755); open(d+'/s.xsh','w').write(script(w,h))
        fd=os.open(d+'/events',os.O_RDWR|os.O_NONBLOCK); buf=b''; ev=[]; mark='KL'+os.path.basename(d)
        with open(d+'/err','w') as e: p=subprocess.Popen([tool,'s.xsh'],cwd=d,stdin=subprocess.DEVNULL,stdout=e,stderr=e,env={**os.environ,'KLMARK':mark},start_new_session=True)
        t0=None; sent=0; sig_at=None; again_at=None; dead=None; start=time.monotonic()
        while True:
            now=time.monotonic()
            r,_,_=select.select([fd],[],[],0.005)
            if r:
                buf+=os.read(fd,65536)
                while b'\n' in buf:
                    l,buf=buf.split(b'\n',1); l=l.decode(); ev.append((l,time.monotonic()))
                    if l=='hook' and h in('again','againcmd','cmdslowagain'): again_at=time.monotonic()+0.35
                    if l=='hook ends' and h=='againlate': again_at=time.monotonic()+0.05
            if sent==0 and all(any(e[0]==k+' starts' for e in ev) for k in kids):
                if sig_at is None: sig_at=time.monotonic()+0.1
                elif now>=sig_at: os.kill(p.pid,signal.SIGTERM); sent=1; t0=now
            if again_at and now>=again_at:
                again_at=None
                if p.poll() is None: os.kill(p.pid,signal.SIGINT)
            if dead is None and p.poll() is not None: dead=now
            if dead and now>dead+0.1: break
            if now>start+12: p.kill(); p.wait(); ev.append(('HANG',now)); break
        left=[]
        for q in os.listdir('/proc'):
            if q.isdigit():
                try:
                    if ('KLMARK='+mark).encode() in open(f'/proc/{q}/environ','rb').read() and open(f'/proc/{q}/stat').read().rsplit(')',1)[1].split()[0]!='Z': left.append((int(q),open(f'/proc/{q}/cmdline').read().split('\0')[:3]))
                except OSError: pass
        for q,_ in left:
            try: os.kill(q,9)
            except OSError: pass
        os.close(fd); err=open(d+'/err').read()
        st=p.returncode; out=[e[0] for e in ev if not e[0].endswith(' starts')]
        times=[f"{e[0]}@{int((e[1]-(t0 or start))*1000)}" for e in ev if not e[0].endswith(' starts')]+([f"end@{int((dead-t0)*1000)}"] if dead and t0 else [])
        # words of different children, and children against the hook in threads, in any order
        key=(st,tuple(canon(out,kids)),bool(left))
        return key,times,err[:200],[' '.join(x[1]) for x in left]
def canon(out,kids):
    if len(kids)<2: return out
    res=[]; i=0
    while i<len(out):
        j=i
        while j<len(out) and out[j][:2] in('a ','b '): j+=1
        if j>i: res+=sorted(out[i:j]); i=j
        else: res.append(out[i]); i+=1
    return res
if __name__=='__main__':
    a=sys.argv[1:]; flt=None
    if '-f' in a: k=a.index('-f'); flt=re.compile(a[k+1]); del a[k:k+2]
    out,reps,jobs=a[0],int(a[1]),int(a[2]); builds=a[3:]
    cases=[(w,c,h) for w in WORK for c in CHILD for h in HOOK if not flt or flt.search(f'{w} {c} {h}')]
    todo=[(b,)+k for k in cases for b in builds for _ in range(reps)]
    import collections
    res=collections.defaultdict(list)
    with cf.ThreadPoolExecutor(jobs) as ex:
        for t,r in zip(todo,ex.map(lambda t:run(*t),todo)): res[t[1:],os.path.basename(t[0])].append(r)
    names=[os.path.basename(b) for b in builds]
    with open(out,'w') as f:
        for k in cases:
            for n in names:
                c=collections.Counter(r[0] for r in res[k,n])
                f.write(json.dumps([' '.join(k),n,[[list(x[1]),x[0],x[2],m] for x,m in c.most_common()],res[k,n][0][1],res[k,n][0][2],res[k,n][0][3]])+'\n')
