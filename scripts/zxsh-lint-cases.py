#!/usr/bin/env python3
"""Answers the cases of apps/zxsh/src/lint_cases.txt with an xsht.

usage: python3 -I scripts/zxsh-lint-cases.py [--update] XSHT

Prints each answer of XSHT that differs from the file and exits 1 if one does. With --update it
writes XSHT's answers into the file instead, for an XSHT built from the Rust version that ZXSH follows.
"""

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

CASES = Path(__file__).resolve().parent.parent / 'apps' / 'zxsh' / 'src' / 'lint_cases.txt'
COMMANDS = {'check': ['check'], 'lint': ['lint'], 'fix': ['lint', '--fix']}


def findings(output: str) -> list[str]:
    lines = output.split('\n')
    found = []
    for index, line in enumerate(lines[:-1]):
        header = re.match(r'(?:warn|err|note)\[(.*?)\]: ', line)
        place = re.search(r'(\d+:[^:]*)$', lines[index + 1])
        if header and place:
            found.append(f'{header[1]} {place[1]}')
    return sorted(found)


def answer(xsht: Path, script: str, heads: list[str]) -> list[str]:
    main, *modules = script.split('\n+++ ')
    files = {'case.xsh': main + '\n', **{m.split('\n', 1)[0]: m.split('\n', 1)[1] + '\n' for m in modules}}
    parts = []
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        for head in heads:
            if head == 'text':
                names = list(files)
                text = (root / names[0]).read_text() + ''.join(f'+++ {name}\n{(root / name).read_text()}' for name in names[1:])
                parts.append('text' if text == script + '\n' else 'text\n' + text.rstrip('\n'))
                continue
            for name, text in files.items():
                (root / name).write_text(text)
            command = head.split(' ')[0]
            run = subprocess.run([xsht, *COMMANDS[command], 'case.xsh'], cwd=root, capture_output=True, text=True, check=False)
            parts.append('\n'.join([f'{command} {run.returncode}', *findings(run.stdout + '\n' + run.stderr)]))
    return parts


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--update', action='store_true', help='write the answers')
    parser.add_argument('xsht', type=Path)
    options = parser.parse_args()
    xsht = options.xsht.resolve()
    cases = CASES.read_text(encoding='utf-8').removeprefix('=== ').rstrip('\n').split('\n=== ')
    written, differ = [], 0
    for case in cases:
        name, body = case.split('\n', 1)
        script, *old = body.split('\n--- ')
        new = answer(xsht, script, [part.split('\n', 1)[0] for part in old])
        for before, after in zip(old, new, strict=True):
            if before.rstrip('\n') != after:
                differ += 1
                print(f'=== {name}\n- {before}\n+ {after}')
        written.append('\n--- '.join([f'{name}\n{script}', *new]))
    if options.update:
        CASES.write_text('=== ' + '\n=== '.join(written) + '\n', encoding='utf-8')
    print(f'zxsh-lint-cases: {len(cases)} cases, {differ} answers differ')
    return int(differ != 0 and not options.update)


if __name__ == '__main__':
    sys.exit(main())
