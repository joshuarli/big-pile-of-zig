closing=[l.strip() for l in open('apps/zxsh/compat/progress/Z2.closing.txt') if l.strip() and not l.startswith('#')]
passing=set(l.strip() for l in open('apps/zxsh/compat/progress/passing.txt') if not l.startswith('#'))
fr={}
for l in open('apps/zxsh/compat/progress/frontier.tsv'):
    if l.startswith('#'): continue
    p=l.rstrip('\n').split('\t'); fr[p[0]]=p[1:]
import glob,os,csv
# test ids per file from inventory
import subprocess
inv=glob.glob('apps/zxsh/compat/inventory/*tests*.tsv')
ids={}
for f in inv:
    for l in open(f):
        p=l.rstrip('\n').split('\t')
        for c in p[:3]:
            if '::' in c: ids.setdefault(c.split('::')[0],set()).add(c); break
        else:
            if len(p)>1 and p[0].endswith('.xsh'): ids.setdefault(p[0],set()).add(p[0]+'::'+p[1])
print(inv)
for f in closing:
    t=ids.get(f,set()); m=[i for i in t if i not in passing]
    if m or f in fr:
        print(f,len(t),'missing',len(m),'|',' '.join(fr.get(f,[])))
