import os
import shutil
import subprocess
import tarfile
from functools import partial
from http.server import HTTPServer, SimpleHTTPRequestHandler
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from zlib import crc32

import export

BRANCH_BUILD = """const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const stdx = b.dependency("stdx", .{ .target = target }).module("stdx");
    const mod = b.addModule("branch", .{ .root_source_file = b.path("src.zig"), .target = target });
    mod.addImport("stdx", stdx);
}
"""

CONSUMER_BUILD = """const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const mod = b.createModule(.{ .root_source_file = b.path("src.zig"), .target = target });
    const left = b.dependency("left", .{}).module("branch");
    const right = b.dependency("right", .{}).module("branch");
    mod.addImport("left", left);
    mod.addImport("right", right);
    const run = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    b.step("test", "Pass the shared UUID across the archive diamond").dependOn(&run.step);
}
"""


def write_package(
    root: Path,
    build: str,
    source: str,
    deps: dict[str, tuple[str, str]],
) -> None:
    root.mkdir()
    name = root.name
    fingerprint = (crc32(name.encode()) << 32) | 1
    entries = "\n".join(
        f'        .{dep} = .{{ .url = "{url}", .hash = "{digest}" }},'
        for dep, (url, digest) in deps.items()
    )
    (root / "build.zig.zon").write_text(
        f""".{{
    .name = .{name},
    .version = "0.0.0",
    .fingerprint = 0x{fingerprint:016x},
    .minimum_zig_version = "0.17.1",
    .dependencies = .{{
{entries}
    }},
    .paths = .{{ "build.zig", "build.zig.zon", "src.zig" }},
}}
""",
        encoding="utf-8",
    )
    (root / "build.zig").write_text(build, encoding="utf-8")
    (root / "src.zig").write_text(source, encoding="utf-8")


def stdx_archive_package(export_root: Path, work: Path) -> Path:
    archive_root = work / "archive-input" / "stdx"
    shutil.copytree(export_root / "stdx", archive_root, symlinks=False)
    zon = archive_root / "build.zig.zon"
    text = zon.read_text(encoding="utf-8")
    start = text.index("    .dependencies = .{\n")
    close = text.index("\n    },\n", start) + 1 + len("    },\n")
    dependency_block = text[start:close]
    dependency_keys = [line for line in dependency_block.splitlines() if line.startswith("        .")]
    if dependency_keys != ["        .testingx = .{"] or ".lazy = true" not in dependency_block:
        raise RuntimeError("stdx development dependency shape changed")
    zon.write_text(text[:start] + "    .dependencies = .{},\n" + text[close:], encoding="utf-8")
    return archive_root


def archive_package(root: Path, assets: Path, origin: str, hashes: Path) -> tuple[str, str]:
    archive = assets / f"{root.name}.tar.gz"
    with tarfile.open(archive, "w:gz") as output:
        for entry in sorted(root.iterdir()):
            output.add(entry, arcname=entry.name)
    result = subprocess.run(
        [export.ROOT / "zig", "fetch", "--pkg-dir", hashes, archive],
        check=True,
        text=True,
        stdout=subprocess.PIPE,
    )
    return f"{origin}/{archive.name}", result.stdout.strip()


def run_diamond(work: Path, assets: Path, origin: str) -> None:
    export_root = work / "export"
    export.main(export_root)
    hash_packages = work / "hash-packages"
    hash_packages.mkdir()
    common = archive_package(stdx_archive_package(export_root, work), assets, origin, hash_packages)
    branches = {
        "left": 'const Uuid = @import("stdx").Uuid;\npub fn make() Uuid { return Uuid.nil; }\n',
        "right": 'const Uuid = @import("stdx").Uuid;\npub fn accepts(value: Uuid) bool { return value.eql(Uuid.nil); }\n',
    }
    deps = {}
    for name, source in branches.items():
        write_package(work / name, BRANCH_BUILD, source, {"stdx": common})
        deps[name] = archive_package(work / name, assets, origin, hash_packages)

    consumer = work / "consumer"
    write_package(
        consumer,
        CONSUMER_BUILD,
        """const std = @import("std");
const left = @import("left");
const right = @import("right");

test "archive branches share the UUID type" {
    try std.testing.expect(right.accepts(left.make()));
}
""",
        deps,
    )
    pkg_dir = work / "consumer-packages"
    pkg_dir.mkdir()
    subprocess.run(
        [export.ROOT / "zig", "build", "test", "--summary", "all"],
        cwd=consumer,
        env={
            **os.environ,
            "ZIG_GLOBAL_CACHE_DIR": str(work / "consumer-cache"),
            "ZIG_LOCAL_PKG_DIR": str(pkg_dir),
        },
        check=True,
    )
    expected = {common[1], *(digest for _, digest in deps.values())}
    acquired = {entry.name for entry in pkg_dir.iterdir() if entry.is_dir()}
    if acquired != expected:
        raise RuntimeError(f"archive diamond acquired {sorted(acquired)}, expected {sorted(expected)}")
    print("archive-diamond-check: both branches use one acquired stdx package")


def main() -> None:
    scratch = export.ROOT / ".work" / "tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="archive-diamond.", dir=scratch) as name:
        work = Path(name)
        assets = work / "assets"
        assets.mkdir()
        handler = partial(SimpleHTTPRequestHandler, directory=assets)
        with HTTPServer(("127.0.0.1", 0), handler) as server:
            thread = Thread(target=server.serve_forever)
            thread.start()
            try:
                run_diamond(work, assets, f"http://127.0.0.1:{server.server_port}")
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    main()
