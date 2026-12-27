import json,collections,sys,re
r=[json.loads(l) for f in sys.argv[2:] for l in open(f)]; n=int(sys.argv[1]); g=collections.defaultdict(list)
for q in r:
    st='stream' if 'stream' in q[2] else ''
    g[q[0],q[1],str(q[3][0]),str(q[4][0]),st].append(q)
for k,v in sorted(g.items()):
    print('#####',k,len(v)); v.sort(key=lambda q:len(q[2].split())*1000+len(q[5]))
    for q in v[:n if not k[4] else 2]:
        print('--',q[2]); print('   rust',' '.join(q[3][1])); print('   zxsh',' '.join(q[4][1]), '|', re.sub(r'/dev/shm/\w+/','',q[4][2])[:130].replace('\n',' / '))
