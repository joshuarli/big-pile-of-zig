import sys,json,collections,concurrent.futures as cf,itertools,jobs as J
from jobs import X,W,E
K='process.kill(process.current_pid()?, signal: "TERM")?'
W='f"{['+K+'].len()}"'
COMP={}
for n,src in {"list":"[1, 2, 3]","range":"range(1, 4)","text":'"123"',"chars":'["1", "2", "3"] |> map { |q| q }'}.items():
    first='i == 1' if n in("list","range") else 'i == "1"'
    if n=="chars": src='["1", "2", "3"]'; 
    COMP[n+" val"]=f'[if {first} {{ {W} }} else {{ val("c") }} for i in {src}]'
    COMP[n+" direct"]=f'[if {first} {{ {W} }} else {{ p"f1".read_text()? }} for i in {src}]'
    COMP[n+" unit"]=f'[p"events".write(if {first} {{ {W} + "\\n" }} else {{ "u\\n" }})? for i in {src}]'
    COMP[n+" guard"]=f'[val("c") for i in {src} if (if {first} {{ {W} }} else {{ "go" }}) != ""]'
    COMP[n+" nested"]=f'[[if {first} {{ {W} }} else {{ val("c") }} for j in {src}].len() for i in {src}]'
    COMP[n+" map"]=f'{{i: if {first} {{ {W} }} else {{ val("c") }} for i in {src}}}'
COMP["stream val"]=f'[val(s) for s in st()]'
COMP["range for"]=None
WHERE={"body":'let t = @\n%s'%X("on"),"proc":'proc f() %s {\ndefer { %s }\nlet t = @\n%s\n}\nf()\n%s'%(E,X("fd"),X("on"),X("on2")),
"kept":'proc f() %s -> Result[Unit] {\nlet t = @\n%s\nOk()\n}\nlet r = f()\nif r is Err(_) { %s }\n%s'%(E,X("on"),X("err"),X("on2")),
"try":'let r = try { let t = @\n%s }\n%s'%(X("on"),X("on2")),"within":'let r = within 9s { let t = @\n%s }\n%s'%(X("on"),X("on2")),
"loop":'for z in [1, 2] { let t = @\n%s }\n%s'%(X("on"),X("on2")),
"defer":'defer { let t = @\n%s }\n%s'%(X("on"),X("on2")),"defer in proc":'proc f() %s {\ndefer { let t = @\n%s }\n%s\n}\nf()\n%s'%(E,X("on"),X("on2"),X("on3")),
"errdefer":'proc f() %s -> Result[Unit] {\nerrdefer { let t = @\n%s }\nrun false\nOk()\n}\nlet r = f()\n%s'%(E,X("on"),X("on2")),
"call in defer":'proc f() %s {\nlet t = @\n%s\n}\ndefer { f()\n%s }\n%s'%(E,X("on"),X("on3"),X("on2")),
"job 1":'let l = ["a"] |> par-map(jobs: 1) { |n| let t = @\n%s\nn } |> collect()\n%s'%(X("on"),X("on2")),
"job 2":'let l = ["a", "b"] |> par-map(jobs: 2) { |n| if n == "a" { let t = @\n%s }\nn } |> collect()\n%s'%(X("on"),X("on2")),
"job 2 defer":'let l = ["a", "b"] |> par-map(jobs: 2) { |n| if n == "a" { defer { let t = @\n%s } }\nn } |> collect()\n%s'%(X("on"),X("on2")),
"argument":'let t = two(f"{@.len()}", val("x"))\n%s'%X("on"),
"return":'proc f() %s -> Int { @.len() }\nlet t = f()\n%s'%(E,X("on")),
}
HOOK={"none":"","hook":f'on term {E} {{ {X("hook")} }}\n',"exit0":f'on term {E} {{ {X("hook")}; exit 0 }}\n',"exit5":f'on term {E} {{ {X("hook")}; exit 5 }}\n'}
def script(c,w,h):
    return HOOK[h]+J.PRE+'errdefer { %s }\ndefer { %s }\n%s\n'%(X("ge"),X("gd"),X("in"))+WHERE[w].replace("@",COMP[c])+'\n'+X("end")+"\n"
if __name__=="__main__":
    L='/home/user/w/life/'; T={"rust":L+"jx/rust",**{a:L+"bin/zxsh-"+a for a in sys.argv[2].split(",")}}; reps=int(sys.argv[3])
    ks=[k for k in itertools.product(COMP,WHERE,HOOK) if COMP[k[0]]]
    todo=[(k,t) for k in ks for t in T for _ in range(reps)]
    def one(q):
        k,t=q; s,ev,w,err=J.run(T[t],script(*k),word=("nothing",))
        if s==2 and "err[" in err: return ("ref",err.split("\n")[0][:90])
        if s in(70,134,-6): return ("CRASH",s,err[:200])
        return (s,tuple(ev))
    res=collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    with cf.ThreadPoolExecutor(6) as ex:
        for q,r in zip(todo,ex.map(one,todo)): res[q[0]][q[1]][r]+=1
    c=collections.Counter(); seen=collections.defaultdict(list)
    for k,v in res.items():
        R=set(v["rust"])
        if any(r[0]=="ref" for r in R): c["rust refuses"]+=1; seen["rust refuses "+k[0]+" "+str(R)[:110]].append(k); continue
        for t in T:
            if t=="rust": continue
            Z=set(v[t])
            kind="same" if Z<=R else "refused" if any(z[0]=="ref" for z in Z) else "CRASH" if any(z[0]=="CRASH" for z in Z) else "WRONG 0" if any(z[0]==0 for z in Z) and not any(r[0]==0 for r in R) else "status" if {z[0] for z in Z}-{r[0] for r in R} else "words"
            c[t,kind]+=1
            if kind!="same": seen[f"{t} {kind} {k[0]} / {k[1]}"].append((k[2],[*R][:2],[*Z][:2]))
    for a,n in sorted(c.items(),key=str): print(n,a)
    for a,x in sorted(seen.items()): print(len(x),a,x[0])
