from collections import defaultdict
from pathlib import Path
root = Path('apps/zxsh/compat')
progress = root / 'progress'
def rows(path):
    return [line for line in path.read_text().splitlines() if line and not line.startswith('#')]
passing = set(rows(progress / 'passing.txt'))
ids = defaultdict(set)
for line in rows(root / 'inventory/tests.tsv')[1:]:
    test_id = line.split('\t')[0]
    ids[test_id.split('::')[0]].add(test_id)
frontier = {row[0]: row[1:] for row in (line.split('\t') for line in rows(progress / 'frontier.tsv'))}
for count, negtotal, path, missing in sorted((int(frontier[p][0]), -len(ids[p]), p, len(ids[p] - passing)) for p in rows(progress / 'Z2.closing.txt') if ids[p] - passing)[:8]:
    print(count, -negtotal, missing, path, *frontier[path][1:])
