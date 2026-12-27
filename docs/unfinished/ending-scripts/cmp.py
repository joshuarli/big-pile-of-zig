import sys,json,collections,concurrent.futures as cf,itertools; import jobs as J
L='/home/user/w/life/'; T={"rust":L+"jx/rust",**{a:L+"bin/zxsh-"+a for a in sys.argv[2].split(",")}}
reps=int(sys.argv[3]); ks=[k for k in itertools.product(J.B,J.A,("later","earlier"),("top","kept"))]
todo=[(k,t) for k in ks for t in T for _ in range(reps)]
def one(q):
    k,t=q; s,ev,w,err=J.run(T[t],J.script(*k))
    i=ev.index("#") if "#" in ev else 0
    if s==2 and "err[" in err: return ("ref",err.split("\n")[0][:80])
    if s in(70,134,-6): return ("CRASH",s,err[:200])
    return (s,tuple(sorted(x for x in ev[:i] if x!="#")),tuple(x for x in ev[i:] if x!="#"),w>0)
res=collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
with cf.ThreadPoolExecutor(6) as ex:
    for q,r in zip(todo,ex.map(one,todo)): res[q[0]][q[1]][r]+=1
json.dump([[k,{t:[[list(map(str,a)),n] for a,n in c.items()] for t,c in v.items()}] for k,v in res.items()],open(sys.argv[1],"w"))
c=collections.Counter(); seen=collections.defaultdict(list)
for k,v in res.items():
    R=set(v["rust"])
    if any(r[0]=="ref" for r in R): c["rust refuses"]+=1; seen["rust refuses "+k[0]+str(R)[:90]].append(k); continue
    for t in T:
        if t=="rust": continue
        Z=set(v[t]); kind="same" if Z<=R else "refused" if any(z[0]=="ref" for z in Z) else "CRASH" if any(z[0]=="CRASH" for z in Z) else "WRONG 0" if any(z[0]==0 for z in Z) and not any(r[0]==0 for r in R) else "status" if {z[0] for z in Z}-{r[0] for r in R} else "extra" if any(set(z[2])-set(x for r in R for x in r[2]) for z in Z) else "missing/order"
        c[t,kind]+=1
        if kind not in("same",): seen[f"{t} {kind} {k[0]}"].append((k[1:],[*R][:2],[*Z][:2]))
for a,n in sorted(c.items(),key=str): print(n,a)
for a,x in sorted(seen.items()): print(len(x),a,x[0])
