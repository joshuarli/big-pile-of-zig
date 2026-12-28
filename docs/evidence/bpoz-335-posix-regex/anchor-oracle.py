"""Independent bounded POSIX ERE whole-match oracle for nullable anchors."""
from functools import lru_cache
from itertools import product
import hashlib
import json
import pathlib
import subprocess
import sys

root = pathlib.Path(sys.argv[1])
fixture = (root/'differential.py').read_text()
exec(fixture.split('groups = {}', 1)[0])

def cat(*nodes):return ('cat',*nodes)
def either(left,right):return ('or',left,right)
def rep(child,lo=0,hi=None):return ('rep',child,lo,hi)
def render(e):
    if isinstance(e,str):return e
    if e[0]=='cat':return ''.join(map(render,e[1:]))
    if e[0]=='or':return '('+render(e[1])+'|'+render(e[2])+')'
    body='('+render(e[1])+')'
    suffix={(0,None):'*',(0,1):'?',(1,None):'+',(2,2):'{2}',(2,3):'{2,3}'}[e[2:]]
    return body+suffix

def match(e,s,flags,eflags):
    newlines=bool(flags & 4)
    @lru_cache(maxsize=None)
    def ends(node,pos):
        if node=='^':return {pos} if pos==0 and not eflags&1 or newlines and pos>0 and s[pos-1]=='\n' else set()
        if node=='$':return {pos} if pos==len(s) and not eflags&2 or newlines and pos<len(s) and s[pos]=='\n' else set()
        if node=='.':return {pos+1} if pos<len(s) and (not newlines or s[pos]!='\n') else set()
        if isinstance(node,str):return {pos+1} if pos<len(s) and s[pos]==node else set()
        if node[0]=='or':return ends(node[1],pos) | ends(node[2],pos)
        if node[0]=='cat':
            frontier={pos}
            for term in node[1:]:
                frontier={end for start in frontier for end in ends(term,start)}
            return frontier
        assert node[0]=='rep'
        _,inner,lower,upper=node
        frontier={pos}
        for _ in range(lower):
            frontier={end for start in frontier for end in ends(inner,start)}
        reach=set(frontier)
        if upper is not None:
            for _ in range(upper-lower):
                frontier={end for start in frontier for end in ends(inner,start)}
                reach.update(frontier)
            return reach
        while frontier:
            frontier={end for start in frontier for end in ends(inner,start) if end not in reach}
            reach.update(frontier)
        return reach
    for p in range(len(s)+1):
        frontier=ends(e,p)
        if frontier:
            return 'r0' if flags&8 else f'r0 {p}:{max(frontier)}'
    return 'r1'

bases=[
 ('optional-after-byte',cat('a',rep('^',0,1))),
 ('star-after-byte',cat('a',rep('^'))),
 ('strict-plus-after-byte',cat('a',rep('^',1,None))),
 ('optional-before-byte',cat(rep('$',0,1),'a')),
 ('star-before-byte',cat(rep('$'),'a')),
 ('mandatory-prefix',cat('^',rep('a'))),
 ('mandatory-suffix',cat(rep('a'),'$')),
 ('alternative-before-anchor',cat(either('$',rep('.')),'^')),
 ('alternative-after-anchor',cat('$',either('^',rep('.')))),
 ('anchor-conjunction',cat('^','$')),
 ('competing-empty-alternatives',cat(either(cat('^','$'),rep('b')),'a')),
 ('nested-star',cat('a',rep(either('^',rep('b'))),'a')),
 ('counted-anchor-branch',cat(rep(either('^','a'),2,2),'b')),
 ('counted-anchor-skipped',cat(rep(either('$',rep('a')),2,3),'b')),
 ('disjoint-contexts',cat('a',rep(either(cat('^','a'),cat('b','$'))),'a')),
 ('no-anchor-control',cat('a',rep(either('b',rep('.'))),'a')),
]
rows=[]
for group,ast in bases:
    p=render(ast)
    for n in range(5):
        for letters in product('ab\n',repeat=n):
            t=''.join(letters)
            for f,e in [(1,0),(1,1),(1,2),(5,0),(5,1),(5,2),(5,3),(13,3)]:
                rows.append((group,ast,p,t,f,e,1))

def enc(s): return s.encode().hex() or '-'
data=''.join(f'{f} {e} {n} {enc(p)} {enc(t)}\n' for _,_,p,t,f,e,n in rows).encode()
prog=root/'base-probe'
tre=subprocess.run([prog],input=data,capture_output=True,check=True,timeout=30).stdout.decode().splitlines()
gnu=[oracle(p,t,f,e,n) for _,_,p,t,f,e,n in rows]
own=[match(ast,t,f,e) for _,ast,_,t,f,e,_ in rows]
counts={}
assert len(tre)==len(gnu)==len(own)
for row,a,b,c in zip(rows,tre,gnu,own):
    group,ast,p,t,f,e,n=row
    count=counts.setdefault(group,{'total':0,'independent_disagrees_gnu':0,'donor_disagrees_independent':0,'samples':[]})
    count['total']+=1
    count['independent_disagrees_gnu']+=b!=c
    count['donor_disagrees_independent']+=a!=c
    if (b!=c or a!=c) and len(count['samples'])<3:
        count['samples'].append([p,t,f,e,a,b,c])

print('input_sha256', hashlib.sha256(data).hexdigest())
print('total',len(rows),'oracle_vs_gnu',sum(x!=y for x,y in zip(gnu,own)),'donor_vs_independent',sum(x!=y for x,y in zip(tre,own)))
print('gnu_agreed',sum(b == c for b,c in zip(gnu,own)),
      'donor_diffs_on_agreed',sum(b == c and a != b for a,b,c in zip(tre,gnu,own)))
for k,v in counts.items():print(k,json.dumps(v))
