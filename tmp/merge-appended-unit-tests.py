from pathlib import Path
p=Path('apps/zxsh/src/tests.zig')
s=p.read_text()
a=s.index('<<<<<<< HEAD\n'); b=s.index('||||||| ',a); c=s.index('=======\n',b); d=s.index('>>>>>>> ',c)
assert s[s.index('\n',b)+1:c]==''
assert s[s.index('\n',d)+1:].startswith('}\n')
p.write_text(s[:a]+s[a+len('<<<<<<< HEAD\n'):b]+'}\n\n'+s[c+8:d]+s[s.index('\n',d)+1:])
