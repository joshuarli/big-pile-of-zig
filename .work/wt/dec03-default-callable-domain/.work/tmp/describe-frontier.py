from pathlib import Path
import subprocess
f='apps/zxsh/compat/progress/frontier.tsv'
def table(s):
 return {line.split('\t')[0]:set(line.split('\t')[2:]) for line in s.splitlines() if line and not line.startswith('#')}
old=table(subprocess.check_output(['git','show','36f76cae:'+f],text=True))
new=table(Path(f).read_text())
for p in new:
 if len(new[p])>len(old[p]):
  print(p,'unmasked after',sorted(old[p]-new[p]),'new',sorted(new[p]-old[p]))
