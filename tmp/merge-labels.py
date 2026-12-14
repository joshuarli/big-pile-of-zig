import difflib
import re
import subprocess
from pathlib import Path
def merge(m):
    ours, base, theirs = m.groups()
    if not base:
        return ours + theirs
    def tokens(text):
        return re.findall(r'\s+|[.\w]+|[^\w\s.]',text)
    source=tokens(base)
    edits=[]
    for side in (ours,theirs):
        dest=tokens(side)
        for tag,i,j,k,l in difflib.SequenceMatcher(None,source,dest,autojunk=False).get_opcodes():
            if tag!='equal' and (i,j,dest[k:l]) not in edits:
                edits.append((i,j,dest[k:l]))
    pos=0
    out=[]
    for i,j,insert in sorted(edits,key=lambda e:(e[0],e[1])):
        if i<pos: raise ValueError('conflicting semantic edits')
        out+=source[pos:i]+insert
        pos=j
    return ''.join(out+source[pos:])
for name in subprocess.check_output(['git','diff','--name-only','--diff-filter=U'],text=True).splitlines():
    p=Path(name)
    p.write_text(re.sub(r'^<<<<<<< HEAD\n(.*?)^\|{7} [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n',merge,p.read_text(),flags=re.S|re.M))
