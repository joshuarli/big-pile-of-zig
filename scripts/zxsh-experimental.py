"""Package or verify a digest-pinned, opt-in ZXSH distribution."""
import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile

TOOLS = ('zxsh', 'zxsht', 'xsh-test-helper')
TARGET = 'x86_64-linux-musl'
ROOT = Path(__file__).resolve().parents[1]


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def metadata(revision: str, pin: str, zig: str, files: dict[str, bytes]) -> dict:
    if not all(re.fullmatch('[0-9a-f]{40}', item) for item in (revision, pin)) or not isinstance(zig, str) or not zig:
        raise ValueError('invalid build provenance')
    if set(files) != set(TOOLS):
        raise ValueError('expected all three executables')
    for name, data in files.items():
        if data[:6] != b'\x7fELF\x02\x01' or data[18:20] != b'\x3e\x00':
            raise ValueError(f'{name}: expected an x86-64 Linux executable')
    return {
        'version': 'experimental-' + revision, 'xsh': pin, 'zig': zig,
        'target': TARGET, 'cpu': 'x86-64-v3+aes+pclmul+adx',
        'optimize': 'ReleaseSafe', 'native_tests': False,
        'sha256': {name: digest(files[name]) for name in TOOLS},
    }


def encode(info: dict) -> bytes:
    return (json.dumps(info, indent=2, sort_keys=True) + '\n').encode()


def archive(stream, info: dict, files: dict[str, bytes]) -> None:
    with gzip.GzipFile(filename='', mode='wb', fileobj=stream, mtime=0, compresslevel=1) as compressed:
        with tarfile.open(fileobj=compressed, mode='w|', format=tarfile.USTAR_FORMAT) as bundle:
            for name, data in [('manifest.json', encode(info)), *files.items()]:
                member = tarfile.TarInfo(name)
                member.mode = 0o755 if name in TOOLS else 0o644
                member.size = len(data)
                bundle.addfile(member, io.BytesIO(data))


def pack(args: argparse.Namespace) -> None:
    def git(*argv: str) -> str:
        return subprocess.check_output(['git', *argv], cwd=ROOT, text=True).strip()

    revision = git('rev-parse', 'HEAD')
    files = {name: path.read_bytes() for name, path in zip(TOOLS, args.tools, strict=True)}
    pin = json.loads((ROOT / 'apps/zxsh/compat/pins.json').read_bytes())['target']
    info = metadata(revision, pin, args.zig, files)
    args.output.mkdir(parents=True, exist_ok=True)
    dest = args.output / f'zxsh-{info["version"]}-{TARGET}.tar.gz'
    with tempfile.NamedTemporaryFile(dir=args.output, suffix='.tmp') as stream:
        archive(stream, info, files)
        stream.flush()
        if git('status', '--porcelain', '--untracked-files=all') or git('rev-parse', 'HEAD') != revision:
            raise ValueError('a clean, stable source checkout is required')
        stream.seek(0)
        sha = hashlib.file_digest(stream.file, 'sha256').hexdigest()
        try:
            os.link(stream.name, dest)
        except FileExistsError:
            if digest(dest.read_bytes()) != sha:
                raise ValueError(f'refusing to replace {dest}') from None
        print(sha, dest)


def verify(data: bytes, sha: str, revision: str, pin: str) -> dict[str, bytes]:
    if digest(data) != sha:
        raise ValueError('archive SHA-256 mismatch')
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as bundle:
        files = {}
        for member in bundle:
            if member.name not in ('manifest.json', *TOOLS) or member.type != tarfile.REGTYPE or member.name in files:
                raise ValueError('unexpected archive member')
            source = bundle.extractfile(member)
            if source is None:
                raise ValueError('missing member data')
            files[member.name] = source.read()
    manifest = files.pop('manifest.json')
    expected = metadata(revision, pin, json.loads(manifest)['zig'], files)
    if manifest != encode(expected):
        raise ValueError('manifest or tool digest mismatch')
    return files


def unpack(args: argparse.Namespace) -> None:
    files = verify(args.archive.read_bytes(), args.sha256, args.revision, args.xsh)
    args.output.mkdir(mode=0o700)
    for name in TOOLS:
        path = args.output / name
        with path.open('xb') as stream:
            stream.write(files[name])
            os.fchmod(stream.fileno(), 0o755)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True)
    build = commands.add_parser('pack', help='internal to ./zig build zxsh-experimental')
    build.add_argument('zig')
    build.add_argument('output', type=Path)
    build.add_argument('tools', nargs=len(TOOLS), type=Path)
    build.set_defaults(run=pack)
    install = commands.add_parser('unpack')
    install.add_argument('archive', type=Path)
    install.add_argument('output', type=Path)
    for key in ('sha256', 'revision', 'xsh'):
        install.add_argument('--' + key, required=True)
    install.set_defaults(run=unpack)
    args = parser.parse_args()
    try:
        args.run(args)
    except (ValueError, KeyError, TypeError, OSError, EOFError, tarfile.TarError, subprocess.CalledProcessError) as exc:
        sys.exit(f'zxsh-experimental: {exc}')


if __name__ == '__main__':
    main()
