import pathlib, random, hashlib, json, subprocess, sys
root = pathlib.Path(sys.argv[1])
fixture = (root/'differential.py').read_text()
exec(fixture.split('groups = {}', 1)[0])
rng = random.Random(271835)
groups = {}

def generate(depth):
    if depth==0 or rng.randrange(5)==0:
        token, possibilities = rng.choice([('a','a'),('b','b'),('c','c'),('.', 'abc'),('[ab]','ab'),('[^a]','bc')])
        return token, lambda: rng.choice(possibilities)
    child, draw = generate(depth - 1)
    other, another = generate(depth - 1)
    kind = rng.randrange(7)
    if kind == 0 or kind==6:
        return '(' + child + other + ')', lambda: draw() + another()
    if kind == 1:
        return '(' + child + '|' + other + ')', lambda: rng.choice([draw, another])()
    suffix, lo, hi = rng.choice([('?',0,1), ('*',0,3), ('+',1,3), ('{0}',0,0), ('{1}',1,1),
        ('{0,1}',0,1), ('{0,2}',0,2), ('{2}',2,2), ('{2,}',2,3), ('{1,3}',1,3), ('{3,4}',3,4)])
    return '(' + child + ')' + suffix, lambda: ''.join(draw() for _ in range(rng.randint(lo,hi)))

for _ in range(2200):
    child, draw=generate(3)
    # Force a terminal after the enclosing expansion to test the outgoing offset.
    p = '(' + child + 'x){2}y'
    s=draw()+'x'+draw()+'xy'
    if len(s)>100: continue
    groups.setdefault('constructive-accepted',[]).append((p,s,1,0,1))
    for change in ['delete','replace','insert','surround']:
        index=rng.randrange(len(s))
        if change=='delete': t=s[:index]+s[index+1:]
        if change=='replace': t=s[:index]+rng.choice('abcxy')+s[index+1:]
        if change=='insert': t=s[:index]+rng.choice('abcxy')+s[index:]
        if change=='surround': t='b'+s+'c'
        groups.setdefault('nearby-edits',[]).append((p,t,1,0,1))

zero=[('(a{0}b{2}){2}c','bbbbc'),('((a{0}b){0}c{2}){2}d','ccccd'),
      ('((a{0}b){0,2}c{2}){2}d','bccbbccd'),('((a{2}b{0})?c){2}d','aaccd'),
      ('((a{2}){0}b{2}){2}c','bbbbc'),('((a{2}bc){0}d.){2}x','dadbx'),
      ('(a{0}|b{2}){2}c','bbbbc'),('((a{2}){0}(b{2})?c){2}d','bbcc d'.replace(' ','')),
      ('((a{2}b{0}){2}c{0}){2}d','aaaaaaaad')]
for p,s in zero:
    for t in sorted({s}|{s[:i]+v+s[i+1:] for i in range(len(s)) for v in 'abcxd'}|
                    {s[:i]+s[i+1:] for i in range(len(s))}):
        groups.setdefault('zero-count-sibling-holes',[]).append((p,t,1,0,1))
def enc(s):return s.encode().hex() or '-'
for group, rows in groups.items():
    data=''.join(f'{f} {e} {n} {enc(p)} {enc(t)}\n' for p,t,f,e,n in rows).encode()
    old,new=[subprocess.run([root/f'{name}-probe'],input=data,check=True,capture_output=True,timeout=30).stdout.decode().splitlines() for name in ['base','candidate']]
    want=[oracle(*r) for r in rows]
    assert len(rows)==len(old)==len(new)==len(want)
    fixes, intro, oldnew = [], [], []
    for row,a,b,w in zip(rows,old,new,want):
        record=(row,a,b,w)
        if a!=w and b==w: fixes.append(record)
        if a==w and b!=w: intro.append(record)
        if a!=b and b!=w: oldnew.append(record)
    print(json.dumps(dict(group=group,total=len(rows), old_diffs=sum(a!=w for a,w in zip(old,want)), new_diffs=sum(b!=w for b,w in zip(new,want)),fixes=len(fixes),introduced=len(intro),newly_changed_but_wrong=len(oldnew),sample=(intro+oldnew)[:3],input_sha256=hashlib.sha256(data).hexdigest())),flush=True)
