"""Bounded independent glibc POSIX span differential; no product proof."""
import ctypes as c
import hashlib
import json
import pathlib
import random
import subprocess
import sys

root = pathlib.Path(sys.argv[1])
lib = c.CDLL(None)
class Match(c.Structure):
    _fields_ = [('start', c.c_int), ('end', c.c_int)]
lib.regcomp.argtypes = c.c_void_p, c.c_char_p, c.c_int
lib.regexec.argtypes = c.c_void_p, c.c_char_p, c.c_size_t, c.POINTER(Match), c.c_int
lib.regfree.argtypes = (c.c_void_p,)

def oracle(p, t, flags, eflags, count):
    buf = (c.c_int64 * 128)()
    result = lib.regcomp(buf, p.encode(), flags)
    if result:
        return 'c' + str(result)
    try:
        slots = (Match * 4)()
        result = lib.regexec(buf, t.encode(), count, slots, eflags)
        return 'r' + str(result) + (
            ''.join(f' {m.start}:{m.end}' for m in slots[:count])
            if not result and not flags & 8 else '')
    finally:
        lib.regfree(buf)

groups = {}
def add(group, pat, inp, flags=1, eflags=0, count=1):
    groups.setdefault(group, []).append((pat, inp, flags, eflags, count))

families = [('((a{2}b{2}){2}c){2}', 'aabbaabbcaabbaabbc'),
 ('((b{2})?.){2}.', 'abbb'), ('((ab{2})*x){2}.', 'abbxabbxy'),
 ('(([ab]{2})?.){2}.', 'ababab'), ('((a{2})?x){2}z', 'aaxaaxz'),
 ('((a{2})?b){2}c', 'aabaabc'), ('((a{2}b){2}c){2}d', 'aabaabcaabaabcd'),
 ('((a{2})+b){2}c', 'aaaabaaabc')]
for p,s in families:
    for t in sorted({s}|{s[:i]+v+s[i+1:] for i in range(len(s)) for v in 'abcx'}|
                    {s[:i]+s[i+1:] for i in range(len(s))}):
        add('systematic-substitution-and-deletion',p,t)

fixed = [('((b{2})?.){2}.','abbb'),
         ('((a{2}b{2}){2}c){2}','aabbaabbcaabbaacbc'),
         ('((ab{2})*x){2}.','abbxabxy'),
         ('((a{2}b){2}c){2}d','aabaabcaabaacd'),
         ('((a{2})+b){2}c','aaaabaaabc'),
         ('(b|a+)(ab|.)','baab')]
for p,t in fixed:
    add('focused',p,t)
    add('focused',p,t.upper(),3)
    add('no-capture',p,t,1,0,0)
    add('no-capture',p,t,9,0,4)
for p,t in [
    ('((b{2})?.){2}.','abbb'), ('((a{2})?b){2}c','aabaabc'),
    ('(b|a+)(ab|.)','baab'), ('(a{2})b','aab'),
    ('(([ab]{2})?.){2}.','abcbaa')]:
    add('selected-capture-controls',p,t,count=4)
for p,t in [('x(^)*','x'), ('($|.*)^','ba'), ('^a{2}$','aa'), ('^a{2}$','baa'),
            ('(a{2})?x$','x'), ('^((a{2})?b){2}$','aabaab'),
            ('^a{2}$','xx\naa\nxx'), ('(^a{2})?x','xaax')]:
    add('anchor-hold-and-controls',p,t)
    add('anchor-hold-and-controls',p,t,5)
    add('anchor-hold-and-controls',p,t,1,1)
for p in ['[','(','a{3,2}','a{','a{256}']:
    add('diagnostic-controls',p,'a')
for p,t in [(r'\(\(b\{2\}\)\{0,1\}.\)\{2\}.','abbb'),
            (r'\(a\{2\}\)b','aab'),
            (r'\(\(ab\{2\}\)\{0,1\}x\)\{2\}.','abbxabxy')]:
    add('bre-counts',p,t,0)

rng = random.Random(335718)
def atom(depth, nested):
    if not depth or rng.randrange(4)==0: return rng.choice(['a','b','c','.','[ab]','[^a]'])
    left=atom(depth-1,nested)
    k=rng.randrange(6)
    if k==0: return '(' + left + atom(depth-1,nested) + ')'
    if k==1: return '(' + left + '|' + atom(depth-1,nested) + ')'
    return '(' + left + ')' + rng.choice(['?','*','+','{2}','{1,3}','{2,}'] if nested else ['?','*','+'])
for nested,n in [(False,2500),(True,8500)]:
    group='seeded-nested-and-counted' if nested else 'seeded-uncounted-controls'
    for _ in range(n):
        pat=atom(3 if nested else 2,nested)
        inp=''.join(rng.choices('abc',k=rng.randrange(14)))
        add(group,pat,inp)

def enc(s):
    return s.encode().hex() or '-'
for group, rows in groups.items():
    positions={}
    data=''.join(f'{f} {e} {n} {enc(p)} {enc(t)}\n' for p,t,f,e,n in rows).encode()
    for name in ['base','candidate']:
        r=subprocess.run([root/f'{name}-probe'], input=data,capture_output=True,timeout=30)
        assert r.returncode==0,(name,group,r.returncode,r.stderr)
        positions[name]=r.stdout.decode().splitlines()
        assert len(positions[name])==len(rows),(name,group,len(positions[name]),len(rows))
    want=[oracle(*row) for row in rows]
    old,new=positions['base'],positions['candidate']
    fixes=sum(a!=w and b==w for a,b,w in zip(old,new,want))
    regress=sum(a==w and b!=w for a,b,w in zip(old,new,want))
    print(json.dumps(dict(group=group,total=len(rows),old_diffs=sum(a!=w for a,w in zip(old,want)),
                         new_diffs=sum(b!=w for b,w in zip(new,want)),fixes=fixes,regress=regress,
                         input_sha256=hashlib.sha256(data).hexdigest(),
                         old_sha256=hashlib.sha256(('\n'.join(old)+'\n').encode()).hexdigest(),
                         new_sha256=hashlib.sha256(('\n'.join(new)+'\n').encode()).hexdigest(),
                         oracle_sha256=hashlib.sha256(('\n'.join(want)+'\n').encode()).hexdigest())),flush=True)
    for i in [i for i in range(len(rows)) if old[i]==want[i] and new[i]!=want[i]][:8]:
        print('REGRESSION',repr(rows[i]),old[i],new[i],want[i],flush=True)
    if group in ('focused','anchor-hold-and-controls','selected-capture-controls','bre-counts'):
        for row,a,b,w in zip(rows,old,new,want):
            if a!=w or b!=w: print('WITNESS',repr(row),a,b,w,flush=True)
