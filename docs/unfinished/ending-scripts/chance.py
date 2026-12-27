"""Do plain cases with par-map print the same on every run under load? usage: chance.py RUNS JOBS [ID-substring]"""
import collections,concurrent.futures as cf,json,os,re,shutil,subprocess,sys,tempfile,time
R=int(sys.argv[1]);J=int(sys.argv[2]);sub=sys.argv[3] if len(sys.argv)>3 else ''
W='/home/user/wfmt/apps/zxsh/parity/'
T={'rust':'/home/user/up/bin-pin/xsh','zxsh':'/home/user/wfmt/zig-out/bin/zxsh'}
cases=[]
for l in open(W+'selection.tsv'):
    if l.startswith('#') or not l.strip(): continue
    f=l.rstrip('\n').split('\t')
    if len(f)==3 and f[1].startswith('local:') and json.loads(f[2])==[] and sub in f[0]:
        p=W+f[1][6:]
        t=open(p).read()
        if re.search(r'par-map|spawn|poll|timeout|within',t) and not re.search(r'^\s*(use|import) ',t,re.M): cases.append((f[0],p))
print(len(cases),'cases')
def one(a):
    (i,p),k=a
    d=tempfile.mkdtemp(prefix='ch-',dir='/tmp/chw'); os.mkdir(d+'/t'); os.mkdir(d+'/w'); shutil.copy(p,d+'/w/c.xsh')
    try:
        r=subprocess.run([T[k],'c.xsh'],cwd=d+'/w',capture_output=True,text=True,errors='replace',stdin=subprocess.DEVNULL,timeout=60,env={'PATH':'/usr/bin:/bin','HOME':d+'/w','TMPDIR':d+'/t','LANG':'C.UTF-8'})
        o=(r.returncode,r.stdout.replace(d,'D'),r.stderr.replace(d,'D').replace(T[k],'XSH'))
    except subprocess.TimeoutExpired: o=('timeout','','')
    shutil.rmtree(d,ignore_errors=True)
    return i,k,o
os.makedirs('/tmp/chw',exist_ok=True)
S=collections.defaultdict(collections.Counter); t0=time.time()
with cf.ThreadPoolExecutor(J) as ex:
    for i,k,o in ex.map(one,[(c,k) for _ in range(R) for c in cases for k in T]): S[i,k][o]+=1
bad=0
for i,_ in cases:
    a,b=S[i,'rust'],S[i,'zxsh']
    if len(a)>1 or len(b)>1 or set(a)!=set(b):
        bad+=1; print('##',i)
        for k in T:
            for o,n in S[i,k].most_common(3): print('  ',k,n,repr(o)[:260])
print(bad,'vary or differ',round(time.time()-t0),'s')
