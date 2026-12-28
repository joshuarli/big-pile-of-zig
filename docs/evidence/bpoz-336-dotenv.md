# BPOZ-336: dotenv bounded-storage differential

- Baseline: `e5cf0eae5a22092e9033cd3f337409a6ecf9b39c`
- Source candidate: `f461fc6f9cec06f5fad74292511ec948fe1c6ca5`
- Candidate source blob: `0983570841cdeca36e46a0dd3d625e9e0748270c`
- Native Linux x86-64, musl, LLVM, ReleaseSafe, exact BPOZ Zig 0.17.1 stable payload verified via the pinned launcher. The extracted stable Zig payload tree digest is `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.

Only the storage primitives changed. Both parsers use
`std.ArrayList(Entry).initBuffer` and `std.ArrayList(u8).initBuffer`
for caller-provided entries and scratch; expansion uses the same bounded byte
list beneath its shell writer adapter. The parsers still own dialect grammar,
source cursor, borrowed value locations and error attribution. The pinned
`appendBounded` and `appendSliceBounded` routines check capacity before writes;
`Io.Writer.fixed` is not equivalent because a refused write may fill remaining
buffer space first. Ruby quote rewriting retains its up-front capacity check
and deliberately borrows an unused-capacity slice, then publishes the length
it wrote. This deletes 54 production lines, 43 net with two refusal tests.

## Result: 75/75 tests passed

- Exact candidate `zig fmt --check`: pass.
- One unfiltered ReleaseSafe invocation of `parity.zig`: 75/75 passed. That
  includes the independent differential test and both imported baseline and
  candidate dotenv/shell/expansion suites. Four fuzz tests were discovered
  by the default test runner; this receipt is not a timed fuzz campaign.
- The differential passed all 49,910 exact matched rows. Frozen test-source
  SHA-256: `dfe823578b7e08130dea2c116607cc71ec0e960b7588da0237f079da399d4bb1`.
- End-to-end focused compilation and test took 31.490s (28.241s user and
  3.336s sys), not an individual implementation or throughput benchmark.
- No cross-architecture, external consumer rebuild, compiler refresh, or
  hosted full-product qualification is claimed.

The fixture below schedules 49,910 exact matched rows: 27 semantic programs
and 128 deterministic irregular programs, two dialects, seven entry
capacities and 23 parser capacities, with varied expansion capacity. It
compares result/error, diagnostics, all input-owned output bytes, entry
slots before and after failure, and published slice backing and offsets.
Expansion compare includes partial publication on limited scratch without
weakening the fail-fast contract.

Place `dotenv.zig`, `shell.zig` and `shell/expand.zig` under sibling
`baseline/` and `candidate/` directories from the two snapshots and save
the harness as `parity.zig` alongside them. Use the pinned BPOZ launcher:

```sh
./zig fmt --check candidate/dotenv.zig
./zig test -fllvm -OReleaseSafe -target x86_64-linux-musl parity.zig
```

```zig
const std = @import("std");
const old = @import("baseline/dotenv.zig");
const new = @import("candidate/dotenv.zig");
const testing = std.testing;

const Env = struct {
    pub fn get(_: Env, name: []const u8) ?[]const u8 {
        if (std.mem.eql(u8, name, "VAR")) return "solar";
        if (std.mem.eql(u8, name, "EMPTY")) return "";
        if (std.mem.eql(u8, name, "LAST")) return "last-and-longer";
        return null;
    }
};

fn backing(s: []const u8, regions: [3][]const u8) [2]usize {
    if (s.len == 0) return .{ 0, 0 };
    for (regions, 0..) |r, i| {
        if (@intFromPtr(s.ptr) >= @intFromPtr(r.ptr) and s.len <= r.len) {
            const offset = @intFromPtr(s.ptr) - @intFromPtr(r.ptr);
            if (offset <= r.len - s.len) return .{ i + 1, offset };
        }
    }
    return .{ 4, 0 };
}

fn compareEntries(a: []const old.Entry, b: []const new.Entry, regions_a: [3][]const u8, regions_b: [3][]const u8) !void {
    try testing.expectEqual(a.len, b.len);
    for (a, b) |x, y| {
        try testing.expectEqualStrings(x.key, y.key);
        try testing.expectEqualStrings(x.value, y.value);
        try testing.expectEqualStrings(@tagName(x.quote), @tagName(y.quote));
        try testing.expectEqual(x.line, y.line);
        try testing.expectEqual(backing(x.key, regions_a), backing(y.key, regions_b));
        try testing.expectEqual(backing(x.value, regions_a), backing(y.value, regions_b));
    }
}

fn run(source: []const u8, ruby: bool, slots: usize, cap: usize, out_cap: usize) !void {
    var a: [6]old.Entry = @splat(.{ .key = "unused-key", .value = "unused-value", .line = 0, .quote = .bare });
    var b: [6]new.Entry = @splat(.{ .key = "unused-key", .value = "unused-value", .line = 0, .quote = .bare });
    var sa: [192]u8 = @splat(0xab);
    var sb: [192]u8 = @splat(0xab);
    var xa: [144]u8 = @splat(0xcd);
    var xb: [144]u8 = @splat(0xcd);
    var da: old.Diagnostics = .{ .offset = 9999, .line = 151, .column = 179, .problem = error.InvalidEscape };
    var db: new.Diagnostics = .{ .offset = 9999, .line = 151, .column = 179, .problem = error.InvalidEscape };
    const pa = old.parse(source, a[0..slots], sa[0..cap], .{ .dialect = if (ruby) .ruby else .strict, .diagnostics = &da });
    const pb = new.parse(source, b[0..slots], sb[0..cap], .{ .dialect = if (ruby) .ruby else .strict, .diagnostics = &db });
    const aa = [3][]const u8{ source, &sa, &xa };
    const bb = [3][]const u8{ source, &sb, &xb };
    try testing.expectEqualSlices(u8, &sa, &sb);
    try testing.expectEqual(da.offset, db.offset);
    try testing.expectEqual(da.line, db.line);
    try testing.expectEqual(da.column, db.column);
    try testing.expectEqualStrings(@errorName(da.problem), @errorName(db.problem));
    if (pa) |doc_a| {
        const doc_b = try pb;
        try compareEntries(doc_a.entries, doc_b.entries, aa, bb);
        try compareEntries(&a, &b, aa, bb);
        var env_a = doc_a;
        var env_b = doc_b;
        const ea = old.expand(&env_a, xa[0..out_cap], Env{});
        const eb = new.expand(&env_b, xb[0..out_cap], Env{});
        if (ea) |_| {
            try eb;
        } else |err_a| {
            if (eb) |_| return error.CandidateUnexpectedExpandSuccess else |err_b|
                try testing.expectEqualStrings(@errorName(err_a), @errorName(err_b));
        }
        try testing.expectEqualSlices(u8, &xa, &xb);
        try compareEntries(env_a.entries, env_b.entries, aa, bb);
    } else |erra| {
        if (pb) |_| return error.CandidateUnexpectedParseSuccess else |errb|
            try testing.expectEqualStrings(@errorName(erra), @errorName(errb));
        try compareEntries(&a, &b, aa, bb);
    }
}

const cases = [_][]const u8{
    "", "\n", "A=1\nB=2\nC=3", "A=\"abc\\n\"\n", "A='no\\n'\n",
    "A=\"x\\n\"\n", "A=\"literal dollar \\$VAR and $VAR\"\n",
    "A=\"a\\tb\\rc\\nd\\\\e\\\"f\"\n", "A=\"two\\q\"\n", "A=\"a\\",
    "A=\"multi\r\nline\"\nB=$A/x\nC=${LAST:-fallback}\nD=$MISSING\n",
    "A=\"abc\n\nq\"\r\nB=$VAR\n", "A=\"open\nunfinished\n",
    "A=1\rB=2\nC=\"before\r\nclosing\"\r\n", "A=$VAR\nB=$A-$LAST\n",
    "A=1\nB=\"quoted\"#bad", "A=\"quoted\" # good", "A.b=1\n",
    "A='a'\nA=b\nB=$A", "  # comment\nexport foo=\"ab\\rc\"\n",
    "A=\"\\n\\n\\n\\n\\n\\n\\n\\n\"", "A='raw\nliteral'\nB=A\n",
    "\xEF\xBB\xBFA=1\r\nB=Z\nC=\"x\\ny\"", "A=a # comment\nB=#bare\n",
    "A:3\nB: \"4\"\n", "A=$VAR\nB=${EMPTY:-x}/${UNKNOWN:-ok}",
    "A=\x00\nC=\"\xffé\"",
};
const cap_list = [_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16, 20, 24, 32, 48, 64, 96, 128, 192 };
const output_caps = [_]usize{ 0, 1, 2, 4, 6, 15, 32, 64, 144 };

fn check(source: []const u8) !void {
    for ([_]bool{ false, true }) |ruby| {
        for (0..7) |slots| {
            for (cap_list, 0..) |cap, i| {
                const out_cap = output_caps[(i + slots) % output_caps.len];
                run(source, ruby, slots, cap, out_cap) catch |err| {
                    std.debug.print("ruby={} entries={d} scratch={d} expand={d} input={any}\n", .{ ruby, slots, cap, out_cap, source });
                    return err;
                };
            }
        }
    }
}

test "both dotenv dialects preserve diagnostics, storage and expansion" {
    for (cases) |source| try check(source);
    const alphabet = "\n=\r# $:\t\\'\x22A_67BCR\u{00E9}";
    var s: u32 = 0xd07e0336;
    var buf: [48]u8 = undefined;
    for (0..128) |row| {
        for (&buf) |*b| {
            s = s *% 1664525 +% 1013904223;
            b.* = alphabet[(s >> 16) % alphabet.len];
        }
        try check(buf[0 .. 1 + (row % buf.len)]);
    }
}
```
