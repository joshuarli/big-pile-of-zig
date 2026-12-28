from pathlib import Path
import sys, subprocess, json
d=Path(sys.argv[1]); exec((d/'differential.py').read_text().split("groups = {}",1)[0])
rows=[
 ("(^)?a","a",1,0),("(^)?a","ba",1,0),("(^)?a","a",1,1),
 ("(^)?a","b\na",5,1),("(^)?a","b\na",1,0),
 ("a($)?","a",1,0),("a($)?","ab",1,0),("a($)?","a",1,2),
 ("a($)?","a\nb",5,2),("a($)?","a\nb",1,0),
 ("a(^)+","a",1,0),("\n(^)+","b\na",5,1),("\n(^)+","b\na",1,1),
 ("(^$|b*)a","a",1,0),("(^$|b*)a","bba",1,0),
 ("($|.*)^","ba",1,0),("$(^|.*)","ba",1,0),
 (r"(^)?a\1","a",1,0),(r"(^)?a\1","ba",1,0),
 (r"a($)?\1","a",1,0),(r"a($)?\1","ab",1,0),
]
def h(s): return s.encode().hex() or '-'
data=''.join(f'{f} {e} 4 {h(p)} {h(t)}\n' for p,t,f,e in rows).encode()
outputs=[subprocess.run([d/f'{name}-probe'],input=data,capture_output=True,check=True,timeout=10).stdout.decode().splitlines() for name in ['base','candidate-v2']]
for (p,t,f,e),a,b in zip(rows,*outputs):print(repr((p,t,f,e)),a,b,oracle(p,t,f,e,4),sep=" | ")
