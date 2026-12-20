#!/usr/bin/env python3
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent

CASES = (
    ("bytes", 'io.write_stdout("A")?\nio.write_stdout_bytes(b"\\x00\\xff")?\nio.flush_stdout()?\n', "capture", (0, b'A\x00\xff', b'')),
    ("ordering", 'print "first"\nio.write_stdout("middle")?\nprint "last"\nio.flush_stdout()?\n', "capture", (0, b'first\nmiddlelast\n', b'')),
    ("large", 'io.write_stdout("' + 'a' * 100000 + '")?\nio.flush_stdout()?\n', "capture", (0, b'a' * 100000, b'')),
    ("empty", 'match io.flush_stdout() {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n', "closed", (0, b'', b'')),
    ("write", 'match io.write_stdout("' + 'a' * 100000 + '") {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n', "closed", (0, b'', b'')),
    ("flush", 'io.write_stdout("payload")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 9 { exit 41 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n', "closed", (41, b'', b'')),
    ("pipe", 'io.write_stdout("payload")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 32 { exit 42 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n', "pipe", (42, b'', b'')),
    ("print", 'print "payload"\n', "closed", (0, b'', b'')),
)


def run(binary: str, script: str, output: str) -> tuple[int, bytes, bytes]:
    if output == 'closed':
        result = subprocess.run([binary, script], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, preexec_fn=lambda: os.close(1), timeout=30)
        return result.returncode, b'', result.stderr
    if output == 'pipe':
        read_fd, write_fd = os.pipe()
        os.close(read_fd)
        try:
            result = subprocess.run([binary, script], stdout=write_fd, stderr=subprocess.PIPE, timeout=30)
        finally:
            os.close(write_fd)
        return result.returncode, b'', result.stderr
    result = subprocess.run([binary, script], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    return result.returncode, result.stdout, result.stderr


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--reference', required=True, type=lambda value: str(Path(value).resolve()))
    parser.add_argument('--candidate', required=True, type=lambda value: str(Path(value).resolve()))
    parser.add_argument('--echo-script', required=True, type=Path, help='unchanged core/echo.xsh in the pinned XSH checkout')
    args = parser.parse_args()
    scratch = ROOT / '.work' / 'tmp'
    scratch.mkdir(parents=True, exist_ok=True)
    failed = False
    with tempfile.TemporaryDirectory(dir=scratch, prefix='checked-output-') as directory:
        for name, source, output, expected in CASES:
            script = str(Path(directory) / (name + '.xsh'))
            Path(script).write_text(source)
            reference = run(args.reference, script, output)
            candidate = run(args.candidate, script, output)
            if reference != expected or candidate != reference:
                print(f'{name}: expected {expected!r}, reference {reference!r}, candidate {candidate!r}')
                failed = True
            else:
                print(f'{name}: matched')
    for output, expected in [('closed', (1, b'', b'echo: write error: Bad file descriptor\n')), ('pipe', (141, b'', b''))]:
        script = str(args.echo_script.resolve())
        reference = run(args.reference, script, output)
        candidate = run(args.candidate, script, output)
        if reference != expected or candidate != reference:
            print(f'echo-{output}: expected {expected!r}, reference {reference!r}, candidate {candidate!r}')
            failed = True
        else:
            print(f'echo-{output}: matched')
    expected = (1, b'', b'xsh: failed to write stdout: Broken pipe (os error 32)\n')
    for flag in ('--help', '-h', '--version', '-V'):
        reference = run(args.reference, flag, 'pipe')
        candidate = run(args.candidate, flag, 'pipe')
        if reference != expected or candidate != reference:
            print(f'{flag} broken pipe: reference {reference!r}, candidate {candidate!r}')
            failed = True
        else:
            print(f'{flag} broken pipe: matched')
    return int(failed)


if __name__ == '__main__':
    raise SystemExit(main())
