import sys,os,select,signal,subprocess,tempfile,time,collections,concurrent.futures as cf,itertools,json
E="[process, error, io, time, fs]"
W='p"go.b".read_text()?'                       # waits for the runner's word
def X(k): return f'p"events".write("{k}\\n")?' # an effect without a statement of its own
PRE=f'''proc note(l: Str) {E} {{ p"events".write(l + "\\n")? }}
proc val(l: Str) {E} -> Str {{ p"events".write(l + "\\n")?; l }}
proc two(a: Str, b: Str) {E} -> Str {{ p"events".write("two\\n")?; a + b }}
proc wv() {E} -> Str {{ {W} }}
proc wn() {E} -> Str {{ let t = {W}; {X("wn")}; t }}
proc wd() {E} -> Str {{ defer {{ {X("wd-defer")} }}; {W} }}
proc un(t: Str) {E} {{ {X("un")} }}
stream st() {E} -> Stream[Str] {{ yield {W}; {X("st")}; yield "z" }}
pure add(a: Str, b: Str) -> Str {{ a + b }}
'''
B={ # what job b does once it has said "b in"
 "statements":f'let t = {W}\n{X("x1")}\n{X("x2")}',
 "list":f'let t = [{W}, val("x1"), val("x2")]\n{X("x3")}',
 "list direct":f'let t = [{W}, p"f1".read_text()?, "a"]\n{X("x3")}',
 "record":f'let t = {{a: {W}, b: val("x1")}}\n{X("x3")}',
 "args":f'let t = two({W}, val("x1"))\n{X("x3")}',
 "arg pure":f'let t = add({W}, "k")\n{X("x3")}',
 "nested":f'let t = two(two({W}, "a"), val("x1"))\n{X("x3")}',
 "plus":f'let t = {W} + val("x1") + val("x2")\n{X("x3")}',
 "text":f'let t = f"{{{W}}}{{val("x1")}}"\n{X("x3")}',
 "if":f'if {W} == "go" {{ {X("x1")} }}\n{X("x3")}',
 "if value":f'let t = if {W} == "go" {{ val("x1") }} else {{ "b" }}\n{X("x3")}',
 "if in sum":f'let t = "a" + (if {W} == "go" {{ val("x1") }} else {{ "b" }})\n{X("x3")}',
 "and":f'if {W} == "go" and val("x1") == "x1" {{ {X("x2")} }}\n{X("x3")}',
 "match":f'match {W} {{ "go" => {{ {X("x1")} }}, else => {{ {X("x2")} }} }}\n{X("x3")}',
 "match value":f'let t = match {W} {{ "go" => val("x1"), else => "b" }}\n{X("x3")}',
 "while":f'var i = 0\nwhile i < 2 {{ i += 1; let t = {W}; {X("x1")} }}\n{X("x3")}',
 "for":f'for i in [1, 2] {{ let t = {W}; {X("x1")} }}\n{X("x3")}',
 "for last":f'for i in [1, 2] {{ if i == 1 {{ let t = {W} }} else {{ {X("x1")} }} }}\n{X("x3")}',
 "comp":f'let t = [if i == 1 {{ {W} }} else {{ val("x1") }} for i in [1, 2, 3]]\n{X("x3")}',
 "comp unit":f'let t = [un(if i == 1 {{ {W} }} else {{ "k" }}) for i in [1, 2, 3]]\n{X("x3")}',
 "comp range":f'let t = [if i == 1 {{ {W} }} else {{ val("x1") }} for i in range(1, 4)]\n{X("x3")}',
 "comp range plain":f'let t = [if i == 1 {{ {W} }} else {{ "k" }} for i in range(1, 4)]\n{X("x3")}',
 "comp guard":f'let t = [val("x1") for i in [1, 2] if {W} == "go"]\n{X("x3")}',
 "comp call":f'let t = [val({W}) for i in [1]]\n{X("x3")}',
 "map":f'let t = [1, 2] |> map {{ |i| if i == 1 {{ {W} }} else {{ val("x1") }} }} |> collect()\n{X("x3")}',
 "each":f'[1, 2] |> each {{ |i| if i == 1 {{ let u = {W} }} else {{ {X("x1")} }} }}\n{X("x3")}',
 "where":f'let t = [1, 2] |> where {{ |i| {W} == "go" }} |> map {{ |i| val("x1") }} |> collect()\n{X("x3")}',
 "stream":f'for s in st() {{ {X("x1")} }}\n{X("x3")}',
 "stream collect":f'let t = st() |> collect()\n{X("x3")}',
 "call":f'let t = wv()\n{X("x3")}', "call note":f'let t = wn()\n{X("x3")}', "call defer":f'let t = wd()\n{X("x3")}',
 "call in args":f'let t = two(wv(), val("x1"))\n{X("x3")}',
 "run arg":f'let g = {W}\nrun ./say $g', "run arg direct":f'run ./say ${{{W}}}\n{X("x3")}',
 "try":f'let r = try {{ let t = {W}; {X("x1")} }}\n{X("x3")}', "retry":f'let r = retry [1ms] {{ let t = {W}; {X("x1")} }}\n{X("x3")}',
 "within":f'let r = within 9s {{ let t = {W}; {X("x1")} }}\n{X("x3")}',
 "defer":f'defer {{ {X("d1")}; {X("d2")} }}\nlet t = {W}\n{X("x3")}',
 "errdefer":f'errdefer {{ {X("d1")}; {X("d2")} }}\nlet t = {W}\n{X("x3")}',
 "in defer":f'defer {{ let t = {W}; {X("d1")}; {X("d2")} }}\n{X("x3")}',
 "in defer comp":f'defer {{ let t = [if i == 1 {{ {W} }} else {{ val("x1") }} for i in [1, 2, 3]] }}\n{X("x3")}',
 "in defer range":f'defer {{ let t = [if i == 1 {{ {W} }} else {{ val("x1") }} for i in range(1, 4)] }}\n{X("x3")}',
 "assert":f'assert {W} == "go"\n{X("x3")}', "assign":f'var t = "a"\nt = {W}\n{X("x3")}', "add assign":f'var t = "a"\nt += {W}\n{X("x3")}',
 "fails itself":f'let t = [{W}, p"none".read_text()?]\n{X("x3")}', "fault itself":f'let t = {W}.byte_len() / 0\n{X("x3")}',
 "map1":f'let t = [1, 2] |> par-map(jobs: 1) {{ |i| if i == 1 {{ {W} }} else {{ val("x1") }} }} |> collect()\n{X("x3")}',
 "last value":f'{W}', "last call":f'val({W})',
 "handler":f'let t = p"none".read_text() ?? {W}\n{X("x3")}',
}
A={"fail":"let u = p\"go.a\".read_text()?; run false","error":"let u = p\"go.a\".read_text()?; let v = p\"none\".read_text()?","fault":"let u = p\"go.a\".read_text()?; let v = 1 / (u.byte_len() - u.byte_len())","exit":"let u = p\"go.a\".read_text()?; exit 5"}
def script(b,a,order,where):
    items='["a", "b"]' if order=="later" else '["b", "a"]'
    body=B[b]; 
    if not b.startswith("last"): body+='\n"v"'
    job=f'let l = {items} |> par-map(jobs: 2) {{ |n|\nif n == "a" {{ {X("a in")}; {A[a]} }}\nif n == "b" {{ {X("b in")} }}\nif n == "a" {{ "v" }} else {{\n{body}\n}}\n}} |> collect()'
    if where=="kept": return PRE+f'proc g() {E} -> Result[Unit] {{\n{job}\n{X("g on")}\nOk()\n}}\nlet r = g()\nif r is Err(_) {{ {X("err")} }}\n{X("end")}\n'
    return PRE+f'{job}\n{X("end")}\n'
def run(tool,src,word=("b in","a in"),act="a"):
    with tempfile.TemporaryDirectory(prefix='jb',dir="/dev/shm") as d:
        for f in("events","go.a","go.b"): os.mkfifo(f"{d}/{f}")
        open(d+"/f1","w").write("1"); open(d+"/say","w").write('#!/bin/sh\necho "said $1" >events\n'); os.chmod(d+"/say",0o755); open(d+"/s.xsh","w").write(src)
        fd=os.open(d+"/events",os.O_RDWR|os.O_NONBLOCK); buf=b""; ev=[]
        p=subprocess.Popen([tool,"s.xsh"],cwd=d,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,errors="replace",start_new_session=True)
        t=time.monotonic(); acted=None; words=0; end=t+8; last=0
        def tell(k,s):
            try: f=os.open(f"{d}/go.{k}",os.O_WRONLY|os.O_NONBLOCK)
            except OSError: return False
            os.write(f,s); os.close(f); return True
        while True:
            if select.select([fd],[],[],0.004)[0]:
                buf+=os.read(fd,65536)
                while b"\n" in buf: l,buf=buf.split(b"\n",1); ev.append(l.decode())
            n=time.monotonic()
            if acted is None and all(w in ev for w in word) and n>t+0.05:
                if act=="a":
                    if tell("a",b"go"): acted=n
                else: os.kill(p.pid,getattr(signal,act)); acted=n
                ev.append("#")
            if acted and n>acted+0.15 and n>last+0.02:
                if tell("b",b"go"): last=n; words+=1
            if p.poll() is not None: break
            if n>end: os.killpg(p.pid,9); p.wait(); ev.append("HANG"); break
        time.sleep(0.03)
        try: 
            while True:
                r=os.read(fd,65536); buf+=r
        except BlockingIOError: pass
        ev+=[l.decode() for l in buf.split(b"\n") if l]
        os.close(fd); out,err=p.communicate()
        return p.returncode,ev,words,err
