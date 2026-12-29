# BPOZ-17: post-reference ZXSH leaf lint qualification

Source candidate `bfb8db474cdc4ee0e4921d19fd021799d2567ad4` (tree `da2fa041823fed6b9ff8a3df9ac3813fed15be65`) on
`f95f0d4047e7d72aabe1813d836346b7701e498c`. All 22 original blobs
match the authorization bases of `b8c03aca` or `de2a51b7`; all
22 candidate blobs exactly match the selected prior reviewed leaf blobs.
The source diff is +139/-98, exclusive to those app leaves and disjoint
from the application source delta `4b885ddb..c693c4c1`. No production
pin, inventory, protected outcomes, catalog exemptions, SSH, process
control, or language core changed.

## Matched full-rule source lint

Same native linter binary SHA-256
`a7e8f5b2ad7b8a2374286c96cd8fc5446e776af1319522fe7bcf4a7f06c02ccb`;
same pinned Zig 0.17.1 standard library, payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
Run `NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose src`
from `apps/zxsh` in both arms. All rules on the app's own source,
not the complete root build-generated import graph. Keep path, rule
and message; ignore source line shifts when comparing the multisets.

| Finding | Removed | Added |
| --- | ---: | ---: |
| Z011 deprecated names | 92 | 0 |
| Z039 explicit grouping | 4 | 0 |
| Z012 visibility | 1 | 0 |
| Total | 97 | 0 |

Global diagnostics 2,463 to 2,366; both lint statuses 1 because debt
remains. Scope has 109 to 12 diagnostics; unchanged files have no
normalized diagnostic changes. Whole-file fmt classification matches
baseline (12 clean, 10 preexisting unformatted). No repair or
suppression of other diagnostics was attempted. Raw log SHA-256:

- baseline `4f7a6b0e70840deca22a9ab8ef52cd1aff6c5f4634ace837d64e1cb4e2d2a39a`
- candidate `1ac49b38630dd72dd7f49fa8d7872d104e45c8bfc6610a332fbf9fd4f3880ab3`

## Native leaf replay

Actual pinned Zig `./zig`, native x86-64 Linux musl Debug,
`-j1 --summary all`. The test build retained the original app's
exact build dependency definitions/options and replaced its executable
targets with a single test root whose imports remain authentic.
It built and passed **31/31** (build 16/16); standalone execution of
the same static ELF, no interpreter, from a new private directory with
seed `0xba17` also passed **31/31**. Coverage includes archive
stream bytes, bounded decompression, all codec roundtrips, DNS literal
and argument failures, scalar/UTF-8, CSV/TSV, MIME and regex boundaries,
native feature bounds and exact predecessor duration formatting over
ten inputs (including maximum i64). The ELF control verifies both
not-ELF input and truncated ELF, plus a regular synthetic ELF header.

The initial temporary graph omitted the import that materializes the
existing POSIX-regex libc shims; adding that same production module
import fixed the unresolved symbols. Provisional test-oracle failures
incorrectly classified ordinary non-ELF data and used a typed literal
instead of the actual predecessor formatting path. Corrected the
probe, not production code; the exact unmodified predecessor source
was used as the duration oracle. No full application binary, CI,
ARM64/macOS, performance, or catalog-debt closure claim.

SHA-256:
- native test ELF `43d8f9701abeb823710428883d29d0147e20b381c7fc8c597d898644c4b15a25`
- build log `04d9881b6973603ea46719c05b92cafb94fa5ea7b0b0a1ba0357883c0413c15c`
- standalone raw output `3d644d170b80c592030fa045adacaec94883ccaea894ce0dabe0bbb4d31c891b`

For reproduction, keep the exact predecessor host_system source blob
`d7658cb8df514383ea03a7b1f5b4a20b1415d77e` next to the candidate
as `apps/zxsh/src/bpoz17-original-host-system.zig`. In a private
checkout copy the test root below to `apps/zxsh/bpoz17-leaf.zig`.
Copy the app build file up to (excluding) its `const root = b.createModule`
declaration into `apps/zxsh/bpoz17-leaf-build.zig` and append:

```zig
    const test_mod = b.createModule(.{
        .root_source_file = b.path("bpoz17-leaf.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
        .link_libc = true,
    });
    b.step("test", "Run isolated lint leaf tests").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = test_mod })).step);
}
```

Run `./zig build --build-file apps/zxsh/bpoz17-leaf-build.zig
-Dtarget=x86_64-linux-musl -Doptimize=Debug -j1 --summary all test`
with private caches. Test root:

```zig
const std = @import("std");

comptime {
    _ = @import("posix-regex");
    _ = @import("src/archive_codec.zig");
    _ = @import("src/archive_create.zig");
    _ = @import("src/base_encoding.zig");
    _ = @import("src/compression.zig");
    _ = @import("src/host_accounts.zig");
    _ = @import("src/host_dns.zig");
    _ = @import("src/host_elf.zig");
    _ = @import("src/host_identity.zig");
    _ = @import("src/host_linux_modinfo.zig");
    _ = @import("src/host_mime.zig");
    _ = @import("src/host_stat.zig");
    _ = @import("src/host_system.zig");
    _ = @import("src/net_job.zig");
    _ = @import("src/regex_literal.zig");
    _ = @import("src/temp_root.zig");
    _ = @import("src/close_matches.zig");
    _ = @import("src/host_cpu.zig");
    _ = @import("src/host_csv.zig");
    _ = @import("src/host_scalar.zig");
    _ = @import("src/host_tui.zig");
    _ = @import("src/host_user_dirs.zig");
    _ = @import("src/table.zig");
 }

const accounts = @import("src/host_accounts.zig");
const close = @import("src/close_matches.zig");
const cpu = @import("src/host_cpu.zig");
const elf = @import("src/host_elf.zig");
const sys = @import("src/host_system.zig");

test "typed score and native feature bounds" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var matcher = try close.Matcher.init(arena, "abc", 0.0);
    try matcher.consider(arena, "abc");
    const scores: []const close.Scored = matcher.best(1);
    try std.testing.expectEqual(@as(usize, 1), scores.len);
    try std.testing.expectEqualStrings("abc", scores[0].text);
    var features: [6][]const u8 = undefined;
    const live = cpu.features(&features);
    try std.testing.expect(live.len <= features.len);
    for (live, 0..) |name, i| for (live[0..i]) |earlier| {
        try std.testing.expect(!std.mem.eql(u8, name, earlier));
    };
}

test "synthetic account delimiters and exact shadow field" {
    try std.testing.expect(accounts.validField("ordinary"));
    for ([_][]const u8{ "a:b", "a\nb", "a\rb", "a\x00b" }) |bad| {
        try std.testing.expect(!accounts.validField(bad));
    }
    try std.testing.expect(accounts.hasShadowEntry("alice:x:1\nalicia:x:2\n", "alice"));
    try std.testing.expect(!accounts.hasShadowEntry("alicia:x:2\n", "alice"));
}

test "native duration formatting and ordinary bad ELF identity" {
    const allocator = std.testing.allocator;
    const old_sys = @import("src/bpoz17-original-host-system.zig");
    for ([_]i64{ -1, 0, 59, 60, 61, 3599, 3600, 86399, 86400, std.math.maxInt(i64) }) |seconds| {
        const old = try old_sys.durationCompact(allocator, seconds);
        defer allocator.free(old);
        const new = try sys.durationCompact(allocator, seconds);
        defer allocator.free(new);
        try std.testing.expectEqualStrings(old, new);
    }
    try std.testing.expectEqualStrings("not-elf", (try elf.inspect(allocator, "not an elf")).info.kind);
    try std.testing.expectEqualStrings("truncated ELF ident", (try elf.inspect(allocator, "\x7fELF")).malformed);
    var state = std.heap.ArenaAllocator.init(allocator);
    defer state.deinit();
    var header: [64]u8 = @splat(0);
    header[0..4].* = "\x7fELF".*;
    header[4] = 2;
    header[5] = 1;
    header[16] = 2;
    header[18] = 62;
    header[48] = 1;
    const info = (try elf.inspect(state.allocator(), &header)).info;
    try std.testing.expectEqualStrings("x86_64", info.machine);
    try std.testing.expectEqualStrings("e_flags=0x1", info.flags.items[0]);
}
```
