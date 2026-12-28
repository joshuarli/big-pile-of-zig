"""Directed capture tags, newline flags, repetition, and nonempty backrefs."""
import pathlib
import sys
import subprocess
import json
d=pathlib.Path(sys.argv[1])
probe=d/sys.argv[2]
rows=[
  ("bol-taken","(^)?a","a",1,0,"r0 0:1 0:0 -1:-1 -1:-1"),
  ("bol-skip","(^)?a","ba",1,0,"r0 1:2 -1:-1 -1:-1 -1:-1"),
  ("bol-masked","(^)?a","a",1,1,"r0 0:1 -1:-1 -1:-1 -1:-1"),
  ("line-bol-taken","(^)?a","b\na",5,1,"r0 2:3 2:2 -1:-1 -1:-1"),
  ("line-bol-skip","(^)?a","b\na",1,0,"r0 2:3 -1:-1 -1:-1 -1:-1"),
  ("eol-taken","a($)?","a",1,0,"r0 0:1 1:1 -1:-1 -1:-1"),
  ("eol-skip","a($)?","ab",1,0,"r0 0:1 -1:-1 -1:-1 -1:-1"),
  ("eol-masked","a($)?","a",1,2,"r0 0:1 -1:-1 -1:-1 -1:-1"),
  ("line-eol-taken","a($)?","a\nb",5,2,"r0 0:1 1:1 -1:-1 -1:-1"),
  ("line-eol-skip","a($)?","a\nb",1,0,"r0 0:1 -1:-1 -1:-1 -1:-1"),
  ("two-participate","(^)?a($)?","a",1,0,"r0 0:1 0:0 1:1 -1:-1"),
  ("head-absent","(^)?a($)?","ba",1,0,"r0 1:2 -1:-1 2:2 -1:-1"),
  ("tail-absent","(^)?a($)?","ab",1,0,"r0 0:1 0:0 -1:-1 -1:-1"),
  ("both-absent","(^)?a($)?","bab",1,0,"r0 1:2 -1:-1 -1:-1 -1:-1"),
  ("plus-last-only","((^)?a)+","aa",1,0,"r0 0:2 1:2 -1:-1 -1:-1"),
  ("counted-last-only","((^)?a){2}","aa",1,0,"r0 0:2 1:2 -1:-1 -1:-1"),
  ("required-bol","a(^)+","a",1,0,"r1"),
  ("backref-taken",r"\(^\)\{0,1\}\(a\)b\2","aba",0,0,"r0 0:3 0:0 0:1 -1:-1"),
  ("backref-skips-anchor",r"\(^\)\{0,1\}\(a\)b\2","xaba",0,0,"r0 1:4 -1:-1 1:2 -1:-1"),
  ("backref-right-branch",r"\(^a\|b\)c\1","xbcb",0,0,"r0 1:4 1:2 -1:-1 -1:-1"),
]
def h(s):return s.encode().hex() or '-'
data=''.join(f'{f} {e} 4 {h(p)} {h(t)}\n' for _,p,t,f,e,_ in rows).encode()
out=subprocess.run([probe],capture_output=True,input=data,check=True,timeout=10).stdout.decode().splitlines()
assert len(rows)==len(out)
for (name,p,t,f,e,expected),actual in zip(rows,out):
    print(json.dumps(dict(name=name,pattern=p,text=t,flags=f,eflags=e,expected=expected,actual=actual,pass_=actual==expected)))
print(f"passed={sum(r[-1]==got for r,got in zip(rows,out))}/{len(rows)}")
