import collections
import pathlib
import subprocess

path = 'apps/zxsh/compat/progress/frontier.tsv'
before = subprocess.check_output(['git', 'show', 'HEAD:' + path], text=True)
after = pathlib.Path(path).read_text()
def rows(text):
    result = {}
    for line in text.splitlines():
        parts = line.split('\t')
        if len(parts) >= 2:
            result[parts[0]] = set(parts[2:])
    return result
old, new = rows(before), rows(after)
added = collections.defaultdict(list)
for name, labels in new.items():
    for label in sorted(labels - old.get(name, set())):
        added[label].append(name)
for label, paths in sorted(added.items()):
    print(f'{label}: {len(paths)} file(s): {", ".join(paths)}')
