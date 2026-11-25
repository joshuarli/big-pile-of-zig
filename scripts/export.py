#!/usr/bin/env python3
"""Generate minimal consumer packages from the canonical monorepo sources."""

import json
import re
import shutil
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'zig-out' / 'export'

def parse_dependencies(zon_path: Path) -> dict[str, Path]:
    text = zon_path.read_text(encoding="utf-8")
    block = re.search(r'\.dependencies\s*=\s*\.\{(.*?)\n    \},', text, re.S)
    if '.dependencies = .{' not in text:
        return {}
    if not block:
        raise ValueError(f'cannot parse dependency block: {zon_path}')
    result = {}
    for match in re.finditer(r'\.([a-zA-Z_][\w_]*)\s*=\s*\.\{(.*?)\n        \},', block.group(1), re.S):
        key, body = match.group(1), match.group(2)
        if '.lazy' in body:
            continue
        path = re.search(r'\.path\s*=\s*"([^"]+)"', body)
        if not path:
            raise ValueError(f'dependency {key} is not a local path: {zon_path}')
        result[key] = Path(path.group(1)).resolve()
    return result

def export_fingerprint(zon_path: Path, name: str) -> int:
    match = re.search(
        r'^\s*\.fingerprint\s*=\s*(0x[0-9a-fA-F]+)\s*,',
        zon_path.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    if not match:
        raise ValueError(f'missing package fingerprint: {zon_path}')
    source_fingerprint = int(match.group(1), 16)
    return (zlib.crc32(name.encode()) << 32) | (source_fingerprint & 0xffffffff)

def module_names(build_path: Path) -> list[str]:
    text = build_path.read_text() if build_path.exists() else ''
    return re.findall(r'addModule\("([^"]+)"', text)

def exports_of(dep_root: Path) -> list[str]:
    names = module_names(dep_root / 'build.zig')
    return names or [dep_root.name.replace('-', '_')]

def module_imports(pkg_root: Path, deps: dict[str, Path]) -> list[tuple[str, str, str]]:
    sources = '\n'.join(p.read_text(encoding='utf-8') for p in (pkg_root / 'src').rglob('*.zig'))
    imports = []
    for key, dep_path in deps.items():
        candidates = {key, key.replace('_', '-')}
        candidates.update(exports_of(dep_path))
        found = next((c for c in sorted(candidates) if f'@import("{c}")' in sources), None)
        if found:
            imports.append((found, dep_path.name, exports_of(dep_path)[0]))
    return imports

WRAPPER = '''const std = @import("std");

pub fn build(b: *std.Build) void {{
    const target = b.standardTargetOptions(.{{}});
    const optimize = b.standardOptimizeOption(.{{}});
    const dep_args = .{{ .target = target, .optimize = optimize }};
{discard}    const mod = b.addModule("{module}", .{{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{{{imports}}},
    }});
    _ = mod;
}}
'''

ZON = '''.{{
    .name = .{name},
    .version = "0.0.0-integration",
    .fingerprint = 0x{fingerprint:016x},
    .minimum_zig_version = "0.17.1",
    .dependencies = .{{
{deps}    }},
    .paths = .{{
        "build.zig",
        "build.zig.zon",
        "src",
        "gen",
        "LICENSE",
        "LICENSE-APACHE",
        "LICENSE-ZIG",
        "LICENSE-UNICODE",
        "THIRD_PARTY.md",
        "README.md",
    }},
}}
'''

def main(out: Path = OUT) -> None:
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    packages = sorted(p for p in (ROOT / 'libs').iterdir() if (p / 'build.zig.zon').is_file())
    manifest = {}
    for pkg in packages:
        deps = parse_dependencies(pkg / 'build.zig.zon')
        dest = out / pkg.name
        dest.mkdir()
        shutil.copytree(pkg / 'src', dest / 'src')
        for name in ('gen', 'LICENSE', 'LICENSE-APACHE', 'LICENSE-ZIG', 'LICENSE-UNICODE', 'THIRD_PARTY.md', 'README.md'):
            src = pkg / name
            if src.is_dir():
                shutil.copytree(src, dest / name)
            elif src.is_file():
                shutil.copy2(src, dest / name)
        imports = module_imports(pkg, deps)
        import_lines = ', '.join(
            '.{{ .name = "{alias}", .module = b.dependency("{key}", dep_args).module("{module}") }}'.format(
                alias=alias, key=key.replace('-', '_'), module=module)
            for alias, key, module in imports)
        module = exports_of(pkg)[0]
        (dest / 'build.zig').write_text(WRAPPER.format(module=module, imports=import_lines, discard="" if imports else "    _ = dep_args;\n"))
        name_key = pkg.name.replace('-', '_')
        fingerprint = export_fingerprint(pkg / 'build.zig.zon', name_key)
        dep_lines = ''.join(
            '        .{key} = .{{ .path = "../{dep}" }},\n'.format(key=key.replace('-', '_'), dep=dep.name)
            for key, dep in sorted(deps.items()))
        (dest / 'build.zig.zon').write_text(ZON.format(
            name=name_key, fingerprint=fingerprint, deps=dep_lines))
        manifest[pkg.name] = {
            'module': module,
            'dependencies': sorted(dep.name for dep in deps.values()),
            'bytes': sum(f.stat().st_size for f in dest.rglob('*') if f.is_file()),
        }
    (out / 'manifest.json').write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    print(f'exported {len(packages)} packages to {out.relative_to(ROOT)}')

if __name__ == '__main__':
    main()
