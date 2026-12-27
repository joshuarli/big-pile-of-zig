import subprocess,itertools,os,re,tempfile,concurrent.futures as cf,collections
R='/home/user/up/bin-pin/xsh'; Z='/home/user/wfmt/zig-out/bin/zxsh'
V={'i1':'1','i2':'2','neg':'-1','f1':'1.0','fz':'0.0','fnz':'-0.0','nan':'(0.0 / 0.0)','inf':'(1.0 / 0.0)','s1':'"1"','se':'""','s2':'"a/b"','p1':'p"a/b"','p2':'p"a//b"','p3':'p"a/b/"','p4':'p"./a/b"','b1':'b"a"','d1':'1s','d2':'1000ms','t':'true','n':'null','l1':'[1, 2]','l2':'[2, 1]','le':'[]','lf':'[1.0]','r1':'{a: 1, b: 2}','r2':'{b: 2, a: 1}','r3':'{a: 1}','m1':'{"a": 1, "b": 2}','m2':'{"b": 2, "a": 1}','me':'{}','set1':'set.from([1, 2])','set2':'set.from([2, 1, 1])','ok':'"1".parse_int()','err':'"x".parse_int()','err2':'"y".parse_int()','rx':'r"a+".regex()?','cmd':'command.new("a")','st':'(run.status /bin/true)','e1':'Err("a")','o1':'Ok(1)','cap':'(run.capture /bin/echo a)','txt':'(run.text /bin/echo a)','now':'time.now()','cwd':'fs.cwd()?','env':'env.HOME','sp':'"a b".split(" ")','ln':'"a\\nb".lines()','fl':'"a b".fields()','rng':'[x for x in range(0, 2)]','dg':'hash.sha256("a")','ver':'"1.2".parse_float()','u':'"a".bytes()','meta':'p"/etc".metadata()?.is_dir'}
ops={'eq':'print f"{a == b} {a != b}"','lt':'print f"{a < b} {a >= b}"','in':'print f"{a in [b]} {[a] == [b]}"','disp':None}
J=[]
K=list(V)
for x,y in itertools.product(K,K):
    if K.index(y)<K.index(x): continue
    for o in('eq','lt','in'): J.append((f'{o} {x} {y}',f'let a = {V[x]}\nlet b = {V[y]}\n{ops[o]}\n'))
for x in K:
    for o in ['print f"{a}"','print $a','print a.to_json()?','print json.encode(a)?','print f"{a:>12}|{[a]}"','print f"{a is Ok(_)} {a is Err(_)}"','print f"{ {k: a} }"','let m = [a, a]\nprint f"{m.len()} {m |> unique() |> count()}"','print f"{[a, a] |> sort |> collect()}"','print debug(a)','print f"{a ?? 7}"','print f"{a:?}"','if a { print "y" } else { print "n" }','print f"{[a].contains(a)}"','for q in a { print $q }','print f"{a.len()}"','print f"{a + a}"','print f"{a * 2}"','run /bin/echo $a','print f"{a as Str}"','print f"{a as Int}"','print f"{a.to_str()}"','print f"{-a}"','print f"{not a}"','print f"{a % 2} {a / 2}"','print f"{a[0]}"']:
        J.append((f'{x}: {o}',f'let a = {V[x]}\n{o}\n'))
d='/tmp/pbw'; os.makedirs(d,exist_ok=True)
def run(t,s,i):
    p=f'{d}/q{i}{t[-4:]}.xsh'.replace('/q','/q',1).replace('//','/'); p=f"{d}/q{i}_{os.path.basename(t)}.xsh"; open(p,'w').write(s)
    try: r=subprocess.run([t,p],capture_output=True,text=True,errors='replace',timeout=20,stdin=subprocess.DEVNULL); return r.returncode,r.stdout,r.stderr[:200].replace(p,'F')
    except subprocess.TimeoutExpired: return 'T','',''
    finally: os.unlink(p)
with cf.ThreadPoolExecutor(4) as e: res=list(e.map(lambda a:(run(R,a[1][1],a[0]),run(Z,a[1][1],a[0])),enumerate(J)))
n=collections.Counter()
for (l,s),(a,b) in zip(J,res):
    if a[:2]==b[:2]: k='same'
    elif 'zxsh.unsupported' in b[2]: k='refused'
    else: k='BAD'
    n[k]+=1
    if k=='BAD': print(l.replace('\n',';'),'| rust',a[0],repr(a[1])[:70],repr(a[2])[:90],'| zxsh',b[0],repr(b[1])[:70],repr(b[2])[:90])
print(n)
