from pathlib import Path
p=Path('apps/zxsh/parity/selection.tsv')
s=p.read_text()
a=s.index('<<<<<<< HEAD\n')
base=s.index('|||||||',a)
split=s.index('=======\n',base)
end=s.index('>>>>>>>',split)
assert not s[s.index('\n',base)+1:split].strip()
merged=s[:a]+s[a+len('<<<<<<< HEAD\n'):base]+s[split+len('=======\n'):end]+s[s.index('\n',end)+1:]
ids=[row.split('\t')[0] for row in merged.splitlines() if row and not row.startswith('#')]
assert len(ids)==len(set(ids))
p.write_text(merged)
