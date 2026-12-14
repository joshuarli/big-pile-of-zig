import subprocess
from pathlib import Path
ref=Path('/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh')
cand=Path('/Users/josh/repos/big-pile-of-zig/.work/wt/z5-reliab/.work/tmp/revised2-debug/bin/zxsh')
root=Path('/Users/josh/repos/big-pile-of-zig/.work/tmp/review-hyphen-matrix')
root.mkdir(parents=True,exist_ok=True)
heads=['foo-bar','print-x','if-x','foo-','a-b-c']
tails=[
'', ' arg', ' "s"', ' 123', ' -1', ' -x', ' --flag',
' = 1', '=1', ' += 1', '+=1', ' + = 1', ' -= 1', ' *= 1', ' /= 1', ' %= 1',
'[0] = 1', '[0][1] = 1', '[1 + 2] = 1', '.x = 1', '.x-y = 1', '.x[0].y[1] = 2', '.x+=1', '.x + = 1',
' + 1', '+1', ' - 1', ' * 1', ' / 1', ' % 1', ' == 1', ' != 1', ' < 1', ' <= 1', ' > 1', ' >= 1', ' ?? 1', ' | 1', ' & 1',
' and true', ' or true', ' in x', ' not x', ' not in x', ' is X', ' as X', ' when true', ' unless true',
'(1)', ' (1)', '[0]', ' [0]', '.x', ' .x', '..x', '?.x', '++', ' ++', '++#c',
'.x arg', '.x-y arg', '.x.y arg', ' .x arg', '. x arg', ' . x arg', ' .x-y . z arg',
'.x + 1', '.x == 1', '.x and true', '.x or true', '.x in y', '.x not y', '.x not in y', '.x is X', '.x as X', '.x when true', '.x unless true', '.x -1', '.x - 1',
'.x arg when true', '.x arg unless false', ' .x when true', ' .x arg when true',
'; print 1', ' ; print 1', '   ',
]
forms={}
for h in heads:
 for i,t in enumerate(tails): forms[f'{h}-{i}']=h+t+'\n'
extra={
'brace-command':'{ foo-bar }\n','brace-expr':'{ foo-bar + 1 }\n','two-lines':'foo-bar\nprint 1\n',
'semi-increment':'foo-bar++; print 1\n','comment-increment':'foo-bar++ # c\n',
'field-keyword':'foo-bar.if = 1\n','member-keyword':'foo-bar.if arg\n','member-hyphen-keyword':'foo-bar.if-x arg\n',
'not-newline-in':'foo-bar not\nin x\n','dotted-not-newline-in':'foo-bar.x not\nin y\n',
}
forms.update(extra)
diffs=[]
for name,text in forms.items():
 path=root/(name+'.xsh')
 path.write_text(text)
 outs=[]
 for binary in (ref,cand):
  try:
   r=subprocess.run([binary,path],capture_output=True,timeout=3)
   outs.append((r.returncode,r.stdout,r.stderr))
  except subprocess.TimeoutExpired as e:
   outs.append(('timeout',e.stdout or b'',e.stderr or b''))
 if outs[0]!=outs[1]: diffs.append((name,text,outs))
print(f'{len(forms)-len(diffs)} of {len(forms)} matched; {len(diffs)} differ')
for name,text,outs in diffs:
 print('---',name,repr(text))
 print('ref',outs[0][0],outs[0][2].decode(errors='replace').splitlines()[:5])
 print('cand',outs[1][0],outs[1][2].decode(errors='replace').splitlines()[:5])
