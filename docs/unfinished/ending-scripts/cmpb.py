import json,sys,collections
d=collections.defaultdict(dict)
for l in open(sys.argv[1]):
    k,n,c,t,e,left=json.loads(l); d[k][n]=(c,t,e,left)
c=collections.Counter(); show=[]
N=[a for a in sys.argv[2:] if a!='-a']
for k,v in d.items():
    R=v['rust'][0]; rs={(x[1],tuple(x[0]),x[2]) for x in R}
    q=[]
    for n in N:
        z=v[n][0]; zs={(x[1],tuple(x[0]),x[2]) for x in z}
        q.append("same" if zs<=rs else "WRONG0" if any(x[1]==0 for x in z) and not any(x[1]==0 for x in R) else "left" if any(x[2] for x in z) and not any(x[2] for x in R) else "status" if {x[1] for x in z}-{x[1] for x in R} else "words")
    c[tuple(q)]+=1
    if q[-1]!="same": show.append((tuple(q),k))
for a,b in c.most_common(): print(b,a)
for q,k in sorted(show):
    if q[0]=="same" or q[-1] in("WRONG0","left","status") or '-a' in sys.argv: print(q,k); [print("     ",n,v[k] if 0 else d[k][n][0][0][:3],d[k][n][1]) for n in ['rust',*N]]
