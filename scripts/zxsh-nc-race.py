"""Reproduce xsh#251 under the fixture container's docker-default profile.

From the checkout: python3 scripts/zxsh-nc-race.py /path/to/zxsh /path/to/xsh
The pipe releases the client only after the server has sent and, for the
close-first control, closed. The socket pathname is not unlinked until both
processes have finished.
"""

import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile


def ordered_read(binary: Path, path: Path, close_first: bool) -> str:
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as server:
        server.settimeout(4)
        server.bind(str(path))
        with subprocess.Popen(
            [binary, Path(__file__).with_suffix('.xsh').resolve()],
            env=dict(os.environ, PEER=str(path)),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        ) as client:
            try:
                data, address = server.recvfrom(64)
                if data != b'request':
                    raise RuntimeError(f'unexpected request: {data!r}')
                server.connect(address)
                server.sendall(b'back\n')
                server.shutdown(socket.SHUT_RD)
                if close_first:
                    server.close()
                if not path.exists():
                    raise RuntimeError('listener pathname disappeared before the client read')
                stdout, stderr = client.communicate(b'!', timeout=4)
                if client.returncode != 0 or stderr:
                    raise RuntimeError(f'client exited {client.returncode}: {stderr!r}')
                return stdout.decode().strip()
            finally:
                if client.poll() is None:
                    client.kill()


def main() -> int:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    root = Path(__file__).resolve().parents[1] / '.work'
    root.mkdir(exist_ok=True)
    passed = True
    with tempfile.TemporaryDirectory(dir=root, prefix='') as scratch:
        for binary in map(Path, sys.argv[1:]):
            path = Path(scratch) / 'server'
            for close_first, expected in ((False, 'ok 5'), (True, 'error 13')):
                observed = ordered_read(binary.resolve(), path, close_first)
                passed &= observed == expected
                print(f'{binary.name} close_first={close_first}: {observed} (expected {expected})', flush=True)
                path.unlink()
    return 0 if passed else 1


if __name__ == '__main__':
    sys.exit(main())
