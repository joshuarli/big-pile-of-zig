#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

export_root="$PWD/zig-out/export"
work="$PWD/.work/tmp/consumer-isolated"
rm -rf "$work"
mkdir -p "$work/packages" "$work/consumer/src"

python3 scripts/export.py
cp -R "$export_root" "$work/first-export"
python3 scripts/export.py
diff -r "$work/first-export" "$export_root"
rm -rf "$work/first-export"

for pkg in aho-corasick stdx bencode pg; do
    cp -R "$export_root/$pkg" "$work/packages/$pkg"
done

cat > "$work/consumer/build.zig.zon" <<'EOF'
.{
    .name = .consumer,
    .version = "0.0.0",
    .fingerprint = 0x705b37273fa2c0d0,
    .minimum_zig_version = "0.17.1",
    .dependencies = .{
        .aho_corasick = .{ .path = "../packages/aho-corasick" },
        .bencode = .{ .path = "../packages/bencode" },
        .pg = .{ .path = "../packages/pg" },
        .stdx = .{ .path = "../packages/stdx" },
    },
    .paths = .{ "build.zig", "build.zig.zon", "src" },
}
EOF

cat > "$work/consumer/build.zig" <<'EOF'
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };
    const exe = b.addExecutable(.{
        .name = "consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "aho-corasick", .module = b.dependency("aho_corasick", args).module("aho-corasick") },
                .{ .name = "bencode", .module = b.dependency("bencode", args).module("bencode") },
                .{ .name = "pg", .module = b.dependency("pg", args).module("pg") },
                .{ .name = "stdx", .module = b.dependency("stdx", args).module("stdx") },
            },
        }),
    });
    b.installArtifact(exe);
}
EOF

cat > "$work/consumer/src/main.zig" <<'EOF'
const std = @import("std");
const ac = @import("aho-corasick");
const bencode = @import("bencode");
const pg = @import("pg");
const stdx = @import("stdx");

pub fn main() void {
    const automaton = ac.Automaton;
    const reader = bencode.Reader;
    const frame = pg.frame.Decoder;
    _ = stdx.base32.encode;
    std.debug.print("{s} {s} {s} {s}\n", .{
        @typeName(automaton), @typeName(reader), @typeName(frame), "stdx",
    });
}
EOF

echo "== external consumer build =="
(cd "$work/consumer" && "$repo/zig" build)

echo "== acquisition checks =="
if rg -n '\.\./\.\.' "$work/packages" --glob 'build.zig.zon'; then
    echo "consumer-check: generated packages escape their own root" >&2
    exit 1
fi
if find "$work/packages" -type d \( -name toolchain -o -name libs -o -name tests -o -name bench \) | rg .; then
    echo "consumer-check: development payload present in export" >&2
    exit 1
fi
if find "$work/packages" -type f \( -name '*.tar.xz' -o -name 'zig' \) | rg .; then
    echo "consumer-check: compiler payload present in export" >&2
    exit 1
fi

size=$(du -sk "$work/packages")
total=$(printf '%s\n' "$size" | cut -f1)
files=$(rg --files --hidden --no-ignore "$work/packages")
count=$(printf '%s\n' "$files" | wc -l)
printf 'consumer-check: PASS; acquired %d files, %s KiB\n' "$count" "$total"
