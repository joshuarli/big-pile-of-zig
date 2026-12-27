import json,sys,collections
d=collections.defaultdict(dict)
for l in open(sys.argv[1]):
    k,n,c,t,e,left=json.loads(l); d[k][n]=(c,t)
C=collections.defaultdict(list)
for k,v in d.items():
    R=v['rust'][0]; w=v['zxsh-w1'][0]
    if {(x[1],tuple(x[0])) for x in w}<={(x[1],tuple(x[0])) for x in R}: continue
    r,z=collections.Counter(R[0][0]),collections.Counter(w[0][0]); b=collections.Counter(v['zxsh-v1'][0][0][0])
    C[k.rsplit(' ',2)[0]+': '+("order" if r==z else f"extra {sorted((z-r).elements())} missing {sorted((r-z).elements())}")+("" if b==z else " | before "+f"extra {sorted((b-r).elements())} missing {sorted((r-b).elements())}")].append(' '.join(k.rsplit(' ',2)[1:]))
for q,k in sorted(C.items()): print(len(k),q,k[:4])
