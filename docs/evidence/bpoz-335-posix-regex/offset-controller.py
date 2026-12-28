#!/usr/bin/env python3
"""Pinned XSH #1727 donor offset/word guards, independent GNU and finite model."""
import ctypes as c
from functools import lru_cache
from itertools import product
import hashlib
from pathlib import Path
import subprocess
import sys
from collections import defaultdict

root = Path(sys.argv[1])
lib = c.CDLL(None)
lib.setlocale.argtypes = c.c_int, c.c_char_p
lib.setlocale.restype = c.c_char_p
assert lib.setlocale(6, b'C') == b'C'
class Match(c.Structure):
    _fields_ = [('start', c.c_int), ('end', c.c_int)]
lib.regcomp.argtypes = c.c_void_p, c.c_char_p, c.c_int
lib.regexec.argtypes = c.c_void_p, c.c_char_p, c.c_size_t, c.POINTER(Match), c.c_int
lib.regfree.argtypes = (c.c_void_p,)

def gnu(pattern, text, flags, eflags, count, offset):
    buf = (c.c_int64 * 128)()
    rc = lib.regcomp(buf, pattern.encode(), flags)
    if rc:
        return 'c' + str(rc)
    try:
        slots = (Match * 4)()
        slots[0].start, slots[0].end = offset, len(text)
        # GNU REG_STARTEND supplies the full preceding byte and domain.
        # Neither candidate's private REG_AFTER nor its source is used.
        rc = lib.regexec(buf, text, count, slots, eflags | 4 | bool(offset))
        return 'r' + str(rc) + (''.join(f' {m.start}:{m.end}' for m in slots[:count])
                                 if not rc and not flags & 8 else '')
    finally:
        lib.regfree(buf)

def cat(*nodes): return ('cat', *nodes)
def alt(a, b): return ('or', a, b)
def rep(a, lo=0, hi=None): return ('rep', a, lo, hi)
def render(node):
    if isinstance(node, str): return node
    if node[0] == 'cat': return ''.join(map(render, node[1:]))
    if node[0] == 'or': return '(' + render(node[1]) + '|' + render(node[2]) + ')'
    return '(' + render(node[1]) + ')' + {
        (0,None): '*', (0,1): '?', (1,None): '+', (0,0): '{0}',
        (2,2): '{2}', (2,3): '{2,3}'
    }[node[2:]]

def model(node, text, flags, eflags, offset):
    newline = bool(flags & 4)
    def word(v): return v is not None and (65 <= v <= 90 or 97 <= v <= 122 or 48 <= v <= 57 or v == 95)
    @lru_cache(maxsize=None)
    def ends(n, p):
        before = text[p-1] if p else None
        after = text[p] if p < len(text) else None
        left, right = word(before), word(after)
        atoms = {r'\b': left != right, r'\B': left == right,
                 r'\<': not left and right, r'\>': left and not right,
                 '^': (p == 0 and not eflags & 1) or (newline and before == 10),
                 '$': (after is None and not eflags & 2) or (newline and after == 10)}
        if isinstance(n, str):
            if n in atoms: return {p} if atoms[n] else set()
            if n == '.': return {p+1} if after is not None and (not newline or after != 10) else set()
            if n == '[ab]':
                return {p+1} if after in (97,98) or (flags & 2 and after in (65,66)) else set()
            return {p+1} if after is not None and (
                bytes([after]).lower() == n.encode().lower() if flags & 2 else after == ord(n)) else set()
        if n[0] == 'or': return ends(n[1], p) | ends(n[2], p)
        if n[0] == 'cat':
            frontier = {p}
            for child in n[1:]:
                frontier = {q for q0 in frontier for q in ends(child, q0)}
            return frontier
        _, child, low, high = n
        frontier = {p}
        for _ in range(low):
            frontier = {q for q0 in frontier for q in ends(child, q0)}
        reach = set(frontier)
        if high is not None:
            for _ in range(high-low):
                frontier = {q for q0 in frontier for q in ends(child, q0)}
                reach.update(frontier)
            return reach
        while frontier:
            frontier = {q for q0 in frontier for q in ends(child, q0) if q not in reach}
            reach.update(frontier)
        return reach
    for p in range(offset, len(text)+1):
        reach = ends(node, p)
        if reach: return 'r0' if flags & 8 else f'r0 {p}:{max(reach)}'
    return 'r1'

patterns = [
 ('boundary', r'\b'), ('nonboundary', r'\B'), ('beginword', r'\<'), ('endword', r'\>'),
 ('optional-before', cat(rep(r'\b',0,1),'a')),
 ('optional-after', cat('a',rep(r'\b',0,1))),
 ('mandatory-after', cat('a',rep(r'\b',1,None))),
 ('nonboundary-before', cat(rep(r'\B',0,1),'a')),
 ('beginword-after', cat('a',rep(r'\<',0,1))),
 ('wordend-after', cat('a',rep(r'\>',0,1))),
 ('nullable-or-before', cat(alt(r'\b',rep('a')),'b')),
 ('nullable-or-after', cat('a',alt(r'\B',rep('b')))),
 ('nested-counted-word', cat(rep(alt(r'\b',rep('a',2,2)),2,3),'b')),
 ('counted-word-holes', cat(rep(cat(rep('b',0,0),alt(r'\B','a')),2,2),'a')),
 ('nested-mixed', cat(rep(alt(cat('^',r'\<'),cat(r'\>', '$')),0,1),'a')),
 ('newline-bol-wb', cat(rep(cat('^',r'\b'),0,1),'a')),
 ('newline-eol-wb', cat('a',rep(cat('$',r'\b'),0,1))),
 ('unanchored-counted', cat(rep(cat(rep('[ab]',2,2),'a'),0,1),'b')),
]
rows = []
for group, ast in patterns:
    pattern = render(ast)
    for size in range(4):
        for chars in product(b'a_ \n', repeat=size):
            text = bytes(chars)
            for offset in range(size + 1):
                for flags, eflags in [(1,0),(1,2),(5,0),(9,0)]:
                    rows.append((group, ast, pattern, text, flags, eflags, 1, offset, None))
    for text in (b'AB', b'a\x80b', b'\xffa', b'..a.', b'aaab', b' aab'):
        for offset in range(len(text)+1):
            for flags, eflags in [(1,0),(3,0),(5,1)]:
                rows.append((group, ast, pattern, text, flags, eflags, 1, offset, None))

# Explicit independent capture expectations only for unambiguous patterns.
# Some GNU subcapture policies differ (report rather than suppress).
captures = [
 (r'(\b)?a', b' a',1,0,1,'r0 1:2 1:1 -1:-1 -1:-1'),
 (r'(\b)?a', b'xa',1,0,1,'r0 1:2 -1:-1 -1:-1 -1:-1'),
 (r'(\B)?a', b'xa',1,0,1,'r0 1:2 1:1 -1:-1 -1:-1'),
 (r'(\B)?a', b' a',1,0,1,'r0 1:2 -1:-1 -1:-1 -1:-1'),
 (r'(\<)?a', b' a',1,0,1,'r0 1:2 1:1 -1:-1 -1:-1'),
 (r'(\<)?a', b'xa',1,0,1,'r0 1:2 -1:-1 -1:-1 -1:-1'),
 (r'a(\>)?', b'a ',1,0,0,'r0 0:1 1:1 -1:-1 -1:-1'),
 (r'a(\>)?', b'ab',1,0,0,'r0 0:1 -1:-1 -1:-1 -1:-1'),
 (r'a(\b)?', b'a ',1,0,0,'r0 0:1 1:1 -1:-1 -1:-1'),
 (r'a(\b)?', b'ab',1,0,0,'r0 0:1 -1:-1 -1:-1 -1:-1'),
 (r'a(\b)+', b'ab',1,0,0,'r1'),
 (r'a(\b)+', b'a ',1,0,0,'r0 0:1 1:1 -1:-1 -1:-1'),
 (r'\(\b\)\{0,1\}a\1', b' a',0,0,1,'r0 1:2 1:1 -1:-1 -1:-1'),
 (r'\(\b\)\{0,1\}a\1', b'xa',0,0,1,'r1'),
 (r'\b\(b*\)\1', b' one a_b..c',0,0,7,None),
 (r'\b\(b*\)\1', b' one a_b..c',0,0,10,None),
 (r'\b\(a\{2\}\)\1\b', b' aaaa ',0,0,1,None),
 (r'\B\(a\{2\}\)\1\b', b'xaaaa ',0,0,1,None),
]
for pattern,text,flags,eflags,offset,expected in captures:
    rows.append(('directed-capture-bre',None,pattern,text,flags,eflags,4,offset,expected))

def enc(data): return data.hex() or '-'
wire = ''.join(f'{f} {e} {n} {o} {enc(p.encode())} {enc(t)}\n'
               for _,_,p,t,f,e,n,o,_ in rows).encode()
results = {}
for arm in ('base-1727','counted-1727','combined-1727'):
    r = subprocess.run([root / (arm + '-offset-probe')], input=wire, capture_output=True,
                       check=True, timeout=50)
    results[arm] = r.stdout.decode().splitlines()
    assert len(results[arm]) == len(rows)
    print(arm, len(rows), hashlib.sha256(r.stdout).hexdigest())
expected = [gnu(p,t,f,e,n,o) for _,_,p,t,f,e,n,o,_ in rows]
counts = defaultdict(lambda: defaultdict(int))
examples = []
for i,(group,ast,p,t,f,e,n,o,w) in enumerate(rows):
    if ast is not None: w = model(ast,t,f,e,o)
    g = expected[i]; base, counted, combined = (results[arm][i] for arm in results)
    c = counts[group]; c['rows'] += 1
    c['old_gnu_diff'] += base != g
    c['counted_gnu_diff'] += counted != g
    c['combined_gnu_diff'] += combined != g
    if w is not None:
        c['model_gnu_disputed'] += w != g
        c['old_model_diff'] += base != w
        c['counted_model_diff'] += counted != w
        c['combined_model_diff'] += combined != w
        c['combined_model_regression'] += (counted == w and combined != w)
    if group == 'directed-capture-bre' or (w == g and combined != w and len(examples) < 20):
        examples.append((group,p,t.hex(),f,e,o,w,g,base,counted,combined))
print('input', len(rows), hashlib.sha256(wire).hexdigest())
print('gnu', hashlib.sha256(('\n'.join(expected)+'\n').encode()).hexdigest())
for group,c in counts.items(): print(group,dict(c))
for row in examples: print(repr(row))
