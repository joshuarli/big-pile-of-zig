import subprocess,sys,itertools,re,os,tempfile,concurrent.futures as cf
R='/home/user/up/bin-pin/xsh'; Z='/home/user/wfmt/zig-out/bin/zxsh'
X='let x = "v"\nlet y = ["l", "m"]\nproc f(a: Str) -> Str { a }\n'
words=['??','a ??','?? b','a ?? b','"x"??','"x" ?? "y"','a??b','$x??','$x ?? $x','${x}??b','a???','a ??? b','a ???','??a','(x)??','(x) ?? b','@y ?? b','@y??','a ?? ?','a?? ?','a ??','r"q"?? b','a ?? "b" ?','??.','a??.b','a??[0]','?? ??','--x=??','--x=a??b','a ?? | b','(f("x") ?? "b")','a?b','a ?b','?a','a ?','a?','? a','$? ??','a,??','[??]','{??}','a ??b c?']
heads=['run /bin/echo {}','print {}','let t = run.text /bin/echo {}\nprint f"{t}"','let t = (run.text /bin/echo {}).trim()\nprint $t','print f"{run.text /bin/echo {}}"','let t = run.status /bin/echo {}\nprint f"{t is Ok(_)}"','let t = run.status /bin/echo {}\nprint "s"','for l in run.stream --text /bin/echo {} { print $l }','run /bin/echo {} | run cat','let t = run.text /bin/echo {} | run cat\nprint $t','if (run.text /bin/echo {}) is Ok(_) { print "ok" }','let h = spawn run /bin/echo {}\nlet _ = wait h ?','proc g() { run /bin/echo {} }\ng()','proc g() -> Str { run.text /bin/echo {} }\nprint (g())','let c = [run.text /bin/echo {}]\nprint $c[0]','match run.text /bin/echo {} { Ok(t) => print $t, Err(_) => print "err" }','retry [1ms] { run /bin/echo {} }','run /bin/echo {}; print "next"','eprint {}','cd /tmp { run /bin/echo {} }']
J=[X+h.replace('{}',w,1) if '{t}' not in h else X+h.replace('/bin/echo {}','/bin/echo '+w) for h in heads for w in words]
def run(t,s):
    with tempfile.NamedTemporaryFile('w',suffix='.xsh',delete=False,dir='/tmp/pbw') as f: f.write(s+'\n')
    try: r=subprocess.run([t,f.name],capture_output=True,text=True,timeout=20,stdin=subprocess.DEVNULL); return r.returncode,r.stdout,re.sub(r'executable.*\n','',r.stderr.replace(f.name,'F'))
    except subprocess.TimeoutExpired: return 'timeout','',''
    finally: os.unlink(f.name)
os.makedirs('/tmp/pbw',exist_ok=True)
Z=sys.argv[1] if len(sys.argv)>1 else Z
with cf.ThreadPoolExecutor(6) as e: res=list(e.map(lambda s:(run(R,s),run(Z,s)),J))
n={'same':0,'diag':0,'refused':0,'BAD':0}
for s,(a,b) in zip(J,res):
    if a==b: k='same'
    elif a[0]==b[0] and a[1]==b[1]: k='diag'
    elif 'zxsh.unsupported' in b[2] and b[0]==2: k='refused'
    else: k='BAD'
    n[k]+=1
    if k=='BAD' or (k=='refused' and '-r' in sys.argv and a[0]==0): print(k,repr(s[len(X):]),'\n    rust',a[0],repr(a[1])[:80],repr(a[2])[:110],'\n    zxsh',b[0],repr(b[1])[:80],repr(b[2])[:110])
print(n)
