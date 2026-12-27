import itertools,subprocess,os,tempfile,concurrent.futures as cf,sys,collections
E="[process, error, io, time, env, fs]"
pre=f'''error E = Bad(m: Str)
proc badi() {E} -> Result[Int] {{ run false; Ok(1) }}
proc bade() {E} -> Result[Int, E] {{ Err(E.Bad(m: "x")) }}
proc clos() {E} -> Result[Int] {{ defer {{ run false }}; Ok(1) }}
proc plain() {E} -> Int {{ badi()? }}
proc good() {E} -> Result[Int] {{ Ok(4) }}
proc arg(n: Int = badi()?) {E} -> Int {{ n }}
proc argr(n: Int = badi()?) {E} -> Result[Int] {{ Ok(n) }}
proc argg(n: Int = good()?) {E} -> Int {{ print f"n {{n}}"; n }}
'''
D={ "?":"badi()?","E":"bade()?","closes":"clos()?","plain":"plain()","arg":"arg()","argr":"argr()?","argr n":"argr(n: badi()?)?","ok":"good()?","try":"if badi() is Err(_) { 1 } else { 2 }","is":"[badi() is Err(_)].len()",
 "sum":"good()? + badi()?","argg":"argg()","argg n":"argg(n: badi()?)","list":"[1, badi()?].len()","map":"([1, 2] |> map { |x| x + badi()? } |> collect()).len()","jobs":"([1, 2, 3, 4] |> par-map(jobs: 2) { |x| x + badi()? } |> collect()).len()","job1":"([1, 2, 3, 4] |> par-map(jobs: 1) { |x| x + badi()? } |> collect()).len()","job plain":"([1, 2] |> par-map(jobs: 2) { |x| x + plain() } |> collect()).len()","job arg":"([1, 2] |> par-map(jobs: 2) { |x| x + arg() } |> collect()).len()","job argr":"([1, 2] |> par-map(jobs: 2) { |x| x + argr()? } |> collect()).len()","comp":"[badi()? for x in [1, 2]].len()","str":'f"{badi()?}".len()',"idx":"[1][3]","if":"if badi()? == 1 { 1 } else { 2 }","or":"badi() ?? 5","par or":"badi()? + 1"}
R={"Int":("Int","n"),"Result":("Result[Int]","Ok(n)"),"E":("Result[Int, E]","Ok(n)"),"unsaid":(None,'print "n"')}
C={"let":"let r = d()","?":"let r = d()?","stmt":"d()","if":"if d() is Err(_) { print \"e\" }","try":"let t = try { let z = d() }\nif t is Err(_) { print \"te\" }","tryq":"let t = try { d()? }\nif t is Err(_) { print \"te\" }","defer":"defer { let z = d() }","retry":"let t = retry [1ms] { print \"at\"; let z = d() }\nif t is Err(_) { print \"te\" }","after":"let z = d(n: 1)\nlet y = badi()?","two":"let z = d(n: 1)\nlet y = d()","arg of":"let y = d(n: d())", "own":"let y = d(n: badi()?)","own arg":"let y = argg(n: d(n: badi()?))","jobs":"let y = [1, 2] |> par-map(jobs: 1) { |x| x + d() } |> collect()"}
F={"Result":("Result[Unit]","Ok()"),"Int":("Int","3"),"unsaid":(None,'print "fe"'),"E":("Result[Unit, E]","Ok()")}
ks=list(itertools.product(D,R,C,F))
def src(k):
    d,r,c,f=k; rt,rv=R[r]; ft,fv=F[f]
    a=lambda t:f" -> {t}" if t else ""
    return pre+f"proc d(n: Int = {D[d]}) {E}{a(rt)} {{\ndefer {{ print \"dd\" }}\n{rv}\n}}\nproc f() {E}{a(ft)} {{\ndefer {{ print \"fd\" }}\n{C[c]}\nprint \"on\"\n{fv}\n}}\nproc g() {E} -> Result[Int] {{\ndefer {{ print \"gd\" }}\nlet r = f()\nprint \"g on\"\nOk(1)\n}}\nlet r = g()\nif r is Err(_) {{ print \"ge\" }}\nprint \"end\"\n"
def one(b,s):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as t:
        p=t+"/s.xsh"; open(p,"w").write(s)
        try: r=subprocess.run([b,p],cwd=t,stdin=subprocess.DEVNULL,capture_output=True,text=True,timeout=30,errors="replace")
        except subprocess.TimeoutExpired: return "HANG","",""
        return r.returncode,r.stdout,r.stderr[:300]
if __name__=="__main__":
    B=sys.argv[1:]; c=collections.Counter(); ex1={}
    def job(k):
        s=src(k); a=one("/home/user/w/life/jx/rust",s)
        if a[0]==2 and "err[" in a[2] and not a[1]: return k,a,None
        return k,a,[one(b,s) for b in B]
    with cf.ThreadPoolExecutor(6) as ex:
        for k,a,z in ex.map(job,ks):
            if z is None: c["rust refuses"]+=1; ex1.setdefault(("rust",k[0],a[2].split("\n")[0][:90]),k); continue
            for b,y in zip(B,z):
                t="refused" if y[0]==2 and "unsupported" in y[2] else "same" if a[:2]==y[:2] else "WRONG 0" if y[0]==0!=a[0] else f"{a[0]}->{y[0]}"
                b=os.path.basename(b); c[b,t]+=1
                if t not in("same",): ex1.setdefault((b,t,k[0]),(k,a[:2],y))
    for k,v in sorted(c.items(),key=str): print(v,k)
    for k,v in ex1.items(): print(k,v)
