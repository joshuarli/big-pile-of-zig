import hashlib
import json
import os
import platform
import subprocess
from dataclasses import dataclass
from pathlib import Path


DARWIN_REVISION = '2c92eebef38921a7177569b86d12e3c5a4bd7936'
LINUX = 'linux-x86-64-musl'
DARWIN = 'macos-arm64'
LINUX_TRIPLE = 'x86_64-unknown-linux-musl'
TARGET_HOSTS = {LINUX: ('Linux', 'x86_64'), DARWIN: ('Darwin', 'arm64')}


def check_linux_scratch(environment: object) -> None:
    run = environment.get('native_run') if isinstance(environment, dict) else None
    scratch = run.get('tmpdir') if isinstance(run, dict) else None
    if not isinstance(scratch, str) or not Path(scratch).is_absolute():
        raise ValueError('Linux reference requires an absolute environment.native_run.tmpdir')
    if Path(scratch).resolve().is_relative_to(Path('/tmp').resolve()):
        raise ValueError('Linux reference scratch must be outside /tmp')


@dataclass(frozen=True)
class NativeScope:
    compat: Path
    platform: str
    revision: str

    @property
    def historical(self) -> bool:
        return self.platform == DARWIN and self.revision == DARWIN_REVISION

    def require_host(self) -> None:
        host = (platform.system(), platform.machine())
        if host != TARGET_HOSTS[self.platform]:
            raise ValueError(f'{self.platform} requires a native {TARGET_HOSTS[self.platform]} host, got {host}')

    def require_record(self, record: dict) -> None:
        actual = record.get('platform', DARWIN if self.historical else None), record.get('revision')
        if actual != (self.platform, self.revision):
            raise ValueError(f'expected {self.platform} at {self.revision}, got {actual[0]} at {actual[1]}')

    def path(self, group: str, name: str) -> Path:
        root = self.compat / group
        return root / name if self.historical else root / self.platform / self.revision / name

    def load_inventory(self) -> Path:
        if self.historical:
            receipt = self.compat / 'reference' / 'macos-arm64.json'
        else:
            receipt = self.path('inventory', 'reference.json')
        record = json.loads(receipt.read_text(encoding='utf-8'))
        self.require_record(record)
        tests = self.path('inventory', 'tests.tsv')
        if not self.historical and record.get('tests_sha256') != sha256(tests):
            raise ValueError(f'{tests} does not match its native receipt')
        return tests

    def reference_tag(self) -> str:
        return 'zxsh-reference-' + sha256(self.path('inventory', 'reference.json'))


def sha256(path: Path) -> str:
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def verify_reference(scope: NativeScope, reference: Path) -> None:
    receipt = scope.path('inventory', 'reference.json')
    record = json.loads(receipt.read_text(encoding='utf-8'))
    scope.require_record(record)
    binaries = [reference.with_name('xsh'), reference.with_name('xsht')]
    if reference not in binaries:
        raise ValueError(f'expected xsh or xsht, got {reference}')
    if scope.platform == LINUX or record.get('xsh_test_helper_sha256') is not None:
        binaries.append(reference.with_name('xsh-test-helper'))
    for binary in binaries:
        key = binary.name.replace('-', '_') + '_sha256'
        if not isinstance(record.get(key), str):
            raise ValueError(f'{receipt} lacks {key}')
        if binary.is_symlink() or not binary.is_file() or record[key] != sha256(binary):
            raise ValueError(f'{binary} does not match the recorded native reference')


def host_platform() -> str:
    host = (platform.system(), platform.machine())
    for name, identity in TARGET_HOSTS.items():
        if host == identity:
            return name
    raise ValueError(f'no native outcome inventory for {host}')


def require_static_linux(binary: Path) -> None:
    headers = subprocess.run(['readelf', '-h', '-l', '-d', str(binary)], check=True, capture_output=True,
                             text=True, env={**os.environ, 'LC_ALL': 'C'}).stdout
    if ('Advanced Micro Devices X86-64' not in headers or
            any(line.strip().startswith('INTERP ') or '(NEEDED)' in line for line in headers.splitlines())):
        raise ValueError(f'{binary} is not a static x86-64 ELF')


def require_musl(binary: Path) -> None:
    require_static_linux(binary)
    symbols = subprocess.run(['nm', '-j', str(binary)], check=True, capture_output=True,
                             text=True, env={**os.environ, 'LC_ALL': 'C'}).stdout
    names = set(symbols.splitlines())
    if '__init_libc' not in names or '__libc_start_main_impl' in names:
        raise ValueError(f'{binary} does not have the musl startup symbols')


def reference_worktree(xsht: Path, scope: NativeScope) -> Path:
    scope.require_host()
    executable = xsht.resolve()
    worktree = Path(subprocess.check_output(
        ['git', '-C', str(executable.parent), 'rev-parse', '--show-toplevel'], text=True).strip())
    head = subprocess.check_output(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], text=True).strip()
    if head != scope.revision:
        raise ValueError(f'{worktree} is at {head}, not {scope.revision}')
    dirty = subprocess.check_output(
        ['git', '-C', str(worktree), 'status', '--porcelain', '--untracked-files=no'], text=True)
    if dirty:
        raise ValueError(f'{worktree} has local changes')
    if scope.platform == LINUX:
        wanted = worktree / 'target' / LINUX_TRIPLE / 'verification' / 'xsht'
        if executable != wanted:
            raise ValueError(f'expected the {LINUX_TRIPLE} verification artifact at {wanted}, got {executable}')
        for binary in (executable, executable.with_name('xsh')):
            require_musl(binary)
    return worktree
